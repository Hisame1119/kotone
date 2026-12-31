//! Quick-access pins in the app: the account scope, the stored pins, the
//! partial-observation merge from home and library answers, and sending the
//! feedback operations that are waiting. The rules themselves live in
//! `crate::quick_access`; this is the wiring to storage, answers and toasts.

use std::collections::{HashMap, HashSet};

use crate::backend::Req;
use crate::model::{Target, Track};
use crate::quick_access::{DesiredPin, Observed, PendingOp, PinEffect, PinItem, PinStore, SyncClass};

use super::{App, Page};

/// What the stateless menu widgets need of the pins, published each frame
/// like the hidden songs: whether the scope is settled, which keys are
/// pinned, whether the account is signed in, and which collections the
/// library holds (for Save to library).
#[derive(Clone, Default)]
pub struct PinMenuState {
    pub scope_ready: bool,
    pub pinned_keys: HashSet<String>,
    pub logged_in: bool,
    pub library_ids: HashSet<String>,
}

impl PinMenuState {
    pub fn id() -> egui::Id {
        egui::Id::unique("pin-menu-state")
    }
    pub fn get(ctx: &egui::Context) -> std::sync::Arc<Self> {
        ctx.data(|d| d.get_temp::<std::sync::Arc<Self>>(Self::id())).unwrap_or_default()
    }
}

/// Why a channels ask was sent. Only an explicit manual refresh is a new
/// trigger that may start a fresh bounded sequence once one ran out; the
/// Settings screen's periodic ask is automatic and never resets the
/// bound, however often it runs.
#[derive(Clone, Copy, Debug, PartialEq)]
enum ChannelsAskKind {
    /// The pin scope's own bounded retry, when one is due.
    Retry,
    /// An explicit manual refresh.
    Manual,
    /// Settings' periodic ask while it shows.
    Auto,
}

/// One channels ask on its way: which ask it is, the account epoch it was
/// sent in, when, why, and whether it counts toward the pin scope's
/// bounded retry (a Settings refresh while the scope is settled does not).
#[derive(Clone, Copy, Debug, PartialEq)]
struct ChannelsAsk {
    id: u64,
    epoch: u64,
    started: f64,
    kind: ChannelsAskKind,
    counts: bool,
}

/// Asking for the channels list to settle the pin scope, bounded: at most
/// four counted asks for one trigger (launch, sign-in, channel switch, a
/// manual refresh while unsettled), 2, 5 and 15 seconds apart, and never
/// two asks at once — the pin retry and Settings' own refresh share this
/// gate. An answer (or failure) is matched to its ask by id and epoch, so
/// a late one from an earlier trigger or account consumes nothing of the
/// current sequence. A successful answer that still names no scope is a
/// retry like a failure.
#[derive(Clone, Debug, Default)]
pub(super) struct ChannelsRetry {
    attempts: u8,
    due: Option<f64>,
    inflight: Option<ChannelsAsk>,
    next_id: u64,
}

impl ChannelsRetry {
    pub(super) fn starting(now: f64) -> Self {
        Self { attempts: 0, due: Some(now), inflight: None, next_id: 0 }
    }

    /// A new trigger: a fresh bounded sequence. An ask still on its way
    /// from before keeps the gate, but no longer counts.
    fn start(&mut self, now: f64) {
        self.attempts = 0;
        self.due = Some(now);
        if let Some(ask) = &mut self.inflight {
            // Demoted to an automatic ask: its answer settles the scope
            // if it names one, but touches nothing of the new sequence.
            ask.counts = false;
            ask.kind = ChannelsAskKind::Auto;
        }
    }

    /// The scope is settled (or signed out): no more counted asks. An ask
    /// on its way still holds the gate until it answers.
    fn stop(&mut self) {
        self.attempts = 0;
        self.due = None;
        if let Some(ask) = &mut self.inflight {
            ask.counts = false;
            ask.kind = ChannelsAskKind::Auto;
        }
    }

    fn schedule(&mut self, now: f64) {
        self.due = match self.attempts {
            1 => Some(now + 2.0),
            2 => Some(now + 5.0),
            3 => Some(now + 15.0),
            _ => None,
        };
    }

    /// The ask to send now, if one is due (or a refresh asks) and none is
    /// on its way. A manual refresh while the scope is unsettled counts
    /// toward the bound — starting a fresh sequence when the last one ran
    /// out — and while it is settled it does not. Settings' automatic ask
    /// never counts and never resets the bound or the wait: it shares the
    /// gate only.
    fn ask(&mut self, now: f64, epoch: u64, kind: ChannelsAskKind, scope_unsettled: bool) -> Option<u64> {
        if self.inflight.is_some() {
            return None;
        }
        let counts = match kind {
            ChannelsAskKind::Manual => {
                if scope_unsettled {
                    if self.due.is_none() && self.attempts >= 4 {
                        self.attempts = 0;
                    }
                    self.attempts += 1;
                    self.due = None;
                    true
                } else {
                    false
                }
            }
            ChannelsAskKind::Auto => false,
            ChannelsAskKind::Retry => {
                let due = self.due?;
                if now < due {
                    return None;
                }
                if self.attempts >= 4 {
                    self.due = None;
                    return None;
                }
                self.attempts += 1;
                self.due = None;
                true
            }
        };
        self.next_id += 1;
        let id = self.next_id;
        self.inflight = Some(ChannelsAsk { id, epoch, started: now, kind, counts });
        Some(id)
    }

    /// An ask that has waited ten seconds counts as failed, so the retry
    /// can go on; its late answer is then matched to no ask in flight.
    fn timeout(&mut self, now: f64) {
        if let Some(ask) = self.inflight
            && now - ask.started > 10.0
        {
            self.inflight = None;
            if ask.counts {
                self.schedule(now);
            }
        }
    }

    /// The ask `id` failed: only the ask in flight, in its epoch, counts.
    fn failed(&mut self, id: u64, epoch: u64, now: f64) {
        let Some(ask) = self.inflight.filter(|a| a.id == id && a.epoch == epoch) else { return };
        self.inflight = None;
        if ask.counts {
            self.schedule(now);
        }
    }

    /// The ask `id` answered. Settled: the sequence ends. Still no scope:
    /// a counted ask schedules the next, and an uncounted manual ask while
    /// unsettled becomes the first of a sequence. A late answer to an ask
    /// no longer in flight settles the scope if it names one (the caller
    /// has applied it) but consumes nothing otherwise.
    fn answered(&mut self, id: u64, epoch: u64, scope_settled: bool, now: f64) {
        let mine = self.inflight.filter(|a| a.id == id && a.epoch == epoch);
        if mine.is_some() {
            self.inflight = None;
        }
        if scope_settled {
            self.stop();
            return;
        }
        match mine {
            Some(ask) if ask.counts => self.schedule(now),
            Some(ask) if ask.kind == ChannelsAskKind::Manual => {
                // A manual refresh while unsettled, not counted when sent
                // only because the scope looked settled then.
                self.attempts = 1;
                self.schedule(now);
            }
            // An automatic ask, or a late answer: the sequence (its
            // attempts and its wait) is left exactly as it was.
            _ => {}
        }
    }
}

/// One feedback send on its way, identified by the account scope it was
/// sent for as well as its direction and key: the same key sent for two
/// scopes at once is two sends, and neither answer may consume the other.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
struct PinSend {
    scope: String,
    remove: bool,
    key: String,
}

/// The feedback sends on their way and the states asked for against them,
/// kept across scope switches and identified by scope throughout. A
/// switch clears neither: an answer that comes back for a scope no longer
/// on show is discarded by `answered` (its scope's stored desired state
/// stays in that scope's saved store for its next load), and returning to
/// a scope whose send is still on its way holds that key's desired-state
/// conversion and opposite send until the answer, so the opposite
/// operation can never be accepted ahead of the send it reverses. After a
/// restart there are no records here, and a loaded desired state converts
/// at once, as before.
#[derive(Clone, Debug, Default)]
pub(super) struct PinSendGate {
    sending: HashSet<PinSend>,
    desired: HashMap<(String, String), DesiredPin>,
}

impl PinSendGate {
    fn is_sending(&self, scope: &str, remove: bool, key: &str) -> bool {
        self.sending.contains(&PinSend { scope: scope.to_owned(), remove, key: key.to_owned() })
    }

    fn any_sending(&self, scope: &str, key: &str) -> bool {
        self.is_sending(scope, false, key) || self.is_sending(scope, true, key)
    }

    fn begin(&mut self, scope: &str, remove: bool, key: &str) {
        self.sending.insert(PinSend { scope: scope.to_owned(), remove, key: key.to_owned() });
    }

    fn set_desired(&mut self, scope: &str, key: &str, desired: DesiredPin) {
        self.desired.insert((scope.to_owned(), key.to_owned()), desired);
    }

    /// The send for `scope` answered. Exactly that scope's send and
    /// in-memory desired state are cleared — another scope's send of the
    /// same key is untouched. `apply` says the answer belongs to the
    /// store on show (that scope settled and loaded, signed in): only
    /// then is the desired state handed back to enforce. Otherwise the
    /// answer is discarded whole, and the desired state survives only in
    /// its own scope's saved store, to convert on that scope's next load
    /// now that no send is on its way.
    fn answered(&mut self, scope: &str, remove: bool, key: &str, apply: bool) -> (bool, Option<DesiredPin>) {
        self.sending.remove(&PinSend { scope: scope.to_owned(), remove, key: key.to_owned() });
        let desired = self.desired.remove(&(scope.to_owned(), key.to_owned()));
        (apply, apply.then_some(desired).flatten())
    }
}

/// Turn a loaded store's desired states into pending operations, holding
/// back the keys whose send for this scope is still on its way in this
/// process: those stay stored until that send answers, which enforces
/// them then, so no opposite operation is recorded or sent ahead of the
/// send it reverses. Keys with no send on its way — after a restart, or
/// once the answer was discarded under another scope — convert at once.
fn apply_desired_unheld(store: &mut PinStore, gate: &PinSendGate, scope: &str, now: u64) {
    let mut held = Vec::new();
    store.desired_ops.retain(|entry| {
        if gate.any_sending(scope, &entry.key) {
            held.push(entry.clone());
            false
        } else {
            true
        }
    });
    store.apply_desired_ops(now);
    for entry in held {
        store.set_desired(&entry.key, entry.desired);
    }
}

/// Whether pin sync may run at all: signed in, with the scope settled.
/// Signed out, pins are this device's only — no sync classification, no
/// pending records, no sends, no observation merges.
fn pin_sync_allowed(logged_in: bool, scope_ready: bool) -> bool {
    logged_in && scope_ready
}

/// The target a pending operation is sent to, when it carries its pin.
/// A record without one has nothing to send to and waits; every record
/// the toggle paths create now carries its pin, tombstones included.
fn pending_send_target(op: &PendingOp) -> Option<Target> {
    op.pin.as_ref().map(|pin| pin.to_card().target)
}

/// The signed-out store holds no pending operations: its pins are this
/// device's only, so records an older build (or a toggle before the
/// rule) left in it are dropped on load and on every save there, rather
/// than surviving to be sent under a later sign-in. Other scopes keep
/// theirs. Returns whether anything was dropped.
fn drop_signed_out_pending(scope: &str, store: &mut PinStore) -> bool {
    if scope != crate::quick_access::SIGNED_OUT_SCOPE {
        return false;
    }
    let pending = store.clear_pending_ops();
    let desired = store.clear_desired_ops();
    pending || desired
}

/// The keys of one answer's observations that must not merge: a pin
/// operation changed the key after the answer was issued, or a newer (or
/// the same) answer already merged for the key. The second half is what
/// keeps two answers arriving out of issue order from undoing each
/// other, in either direction.
fn stale_observation_keys(
    observed: &[Observed],
    seq: u64,
    op_seq: &std::collections::HashMap<String, u64>,
    merged_seq: &std::collections::HashMap<String, u64>,
) -> HashSet<String> {
    observed
        .iter()
        .map(|o| &o.item.key)
        .filter(|key| {
            op_seq.get(*key).is_some_and(|op| seq <= *op) || merged_seq.get(*key).is_some_and(|merged| seq <= *merged)
        })
        .cloned()
        .collect()
}

/// The pin scope a channels list settles, with the epoch it settles it in:
/// the scope of the channel in use and the list's own epoch, as a pair. No
/// list, no such channel, or no scope named: unsettled, and no epoch either
/// — an epoch without its scope would pair with whatever scope came next.
fn pin_scope_and_epoch(channels: Option<&crate::backend::Channels>) -> (Option<String>, Option<u64>) {
    let Some(channels) = channels else { return (None, None) };
    let scope = channels.list.iter().find(|ch| ch.page_id == channels.current).and_then(|ch| ch.scope.clone());
    let epoch = scope.as_ref().map(|_| channels.epoch);
    (scope, epoch)
}

impl App {
    /// The scope the pins on show belong to, once settled. `None` while
    /// signed in and the channels answer has not named one: nothing is
    /// shown, saved or sent then.
    pub(super) fn pin_scope_ready(&self) -> bool {
        self.pin_scope.is_some() && self.pin_loaded_scope == self.pin_scope
    }

    pub(super) fn pin_state_of(&self, key: &str) -> super::menu_model::PinState {
        if !self.pin_scope_ready() {
            super::menu_model::PinState::Disabled
        } else if self.pins.is_pinned(key) {
            super::menu_model::PinState::Pinned
        } else {
            super::menu_model::PinState::Unpinned
        }
    }

    /// Whether the song `video_id` is pinned on Quick access / Listen again.
    pub(super) fn is_pinned_song(&self, video_id: &str) -> bool {
        if self.pin_scope_ready() {
            self.pins.is_pinned(&format!("v:{video_id}"))
        } else {
            crate::ytm::pin_token_state(&Target::Song(Track { id: video_id.to_owned(), ..Default::default() })).pinned == Some(true)
        }
    }

    /// Settle on `scope` (or unsettle, with `None`), with the account
    /// `epoch` it was settled in kept as its pair for pin sends (see
    /// `pin_scope_epoch`): the previous scope's pins leave the screen at
    /// once and are never written under the new one; the new scope's are
    /// loaded from storage on the next frame.
    pub(super) fn set_pin_scope(&mut self, scope: Option<String>, epoch: Option<u64>) {
        if self.pin_scope == scope && (scope.is_none() || self.pin_loaded_scope == scope || self.pin_load_queue == scope) {
            // The same scope settled again — the same account and channel,
            // named by a newer answer: its epoch moves with it, and the
            // pins on show stay.
            self.pin_scope_epoch = epoch;
            return;
        }
        self.pin_scope = scope.clone();
        self.pin_scope_epoch = epoch;
        self.pins = PinStore::default();
        self.pin_loaded_scope = None;
        self.pin_load_queue = scope;
        self.pin_op_seq.clear();
        self.pin_merged_seq.clear();
        // Sends on their way and the states asked for against them are
        // kept, identified by scope: the previous scope's answer, when it
        // comes, is discarded against the new scope rather than applied
        // to it, and coming back before it answers holds the reversal
        // until it does (see `PinSendGate`).
        self.pin_observed_waiting.clear();
    }

    /// The scope of the channel in use, from the channels list in hand,
    /// with that list's epoch: the pair a pin send later carries. The list
    /// is either a channels answer (its epoch is the one it was listed in)
    /// or the same list re-pointed by a channel switch (its epoch is the
    /// switch's), so the epoch is always the one the scope was settled in,
    /// never one taken later.
    pub(super) fn pin_scope_from_channels(&mut self) {
        let (scope, epoch) = pin_scope_and_epoch(self.channels.as_ref());
        self.set_pin_scope(scope, epoch);
    }

    /// Ask for the channels list when the bounded retry says one is due.
    pub(super) fn pin_channels_tick(&mut self, now: f64) {
        if !self.logged_in {
            self.pin_channels.stop();
            return;
        }
        self.pin_channels.timeout(now);
        if self.pin_scope.is_some() {
            return;
        }
        let epoch = self.backend.api().epoch();
        if let Some(ask) = self.pin_channels.ask(now, epoch, ChannelsAskKind::Retry, true) {
            self.channels_asked = Some(now);
            self.backend.request(Req::Channels { ask });
        }
    }

    /// An explicit manual channels refresh, through the same gate: never
    /// a second ask while one is on its way. While the scope is unsettled
    /// it counts toward the bound, starting a fresh sequence when the
    /// last one ran out. No screen calls it yet — Settings' periodic ask
    /// is `request_channels_auto` — but the two stay distinct so an
    /// automatic ask can never act as a manual trigger.
    #[allow(dead_code)]
    pub(super) fn request_channels_manual(&mut self, now: f64) {
        self.request_channels(now, ChannelsAskKind::Manual);
    }

    /// Settings' periodic channels ask while it shows, through the same
    /// gate. Automatic, so it never resets the pin scope's bounded retry
    /// however often Settings is opened.
    pub(super) fn request_channels_auto(&mut self, now: f64) {
        self.request_channels(now, ChannelsAskKind::Auto);
    }

    fn request_channels(&mut self, now: f64, kind: ChannelsAskKind) {
        if !self.logged_in {
            return;
        }
        self.pin_channels.timeout(now);
        let epoch = self.backend.api().epoch();
        let unsettled = self.pin_scope.is_none();
        if let Some(ask) = self.pin_channels.ask(now, epoch, kind, unsettled) {
            self.channels_asked = Some(now);
            self.backend.request(Req::Channels { ask });
        }
    }

    /// The channels ask `ask` failed.
    pub(super) fn pin_channels_failed(&mut self, ask: u64, epoch: u64, now: f64) {
        self.pin_channels.failed(ask, epoch, now);
    }

    /// The channels ask `ask` answered and its scope is applied: settled,
    /// the retry ends; still no scope, it goes on within the bound.
    pub(super) fn pin_channels_answered(&mut self, ask: u64, epoch: u64, now: f64) {
        let settled = self.pin_scope.is_some();
        self.pin_channels.answered(ask, epoch, settled, now);
    }

    /// Start settling the scope for a sign-in (or at launch, signed in).
    pub(super) fn pin_channels_start(&mut self, now: f64) {
        self.pin_channels.start(now);
    }

    pub(super) fn pin_channels_stop(&mut self) {
        self.pin_channels.stop();
    }

    /// Load and save pins through eframe storage, once a frame has it. One
    /// write per change, of the whole versioned object.
    pub(super) fn pin_storage_tick(&mut self, storage: &mut dyn eframe::Storage) {
        if let Some(scope) = self.pin_load_queue.take()
            && self.pin_scope.as_deref() == Some(scope.as_str())
        {
            let raw = storage.get_string(&crate::quick_access::storage_key(&scope));
            let (store, corrupt) = PinStore::parse(raw.as_deref());
            if corrupt {
                // The pending operations in it are lost, not sent: say so
                // rather than treating the pins as synced.
                log::warn!("quick-access pins: the saved pins couldn't be read; starting empty for this scope");
                self.toast(crate::tr!("status-pin-cache-reset"));
            }
            let mut store = store;
            let cleaned = drop_signed_out_pending(&scope, &mut store);
            self.pins = store;
            self.pin_loaded_scope = Some(scope.clone());
            if cleaned {
                // Persist the cleaned store at once, so the dropped
                // records do not come back on the next load.
                if let Ok(json) = self.pins.to_json() {
                    self.pin_save_queue.retain(|(s, _)| *s != scope);
                    self.pin_save_queue.push((scope.clone(), json));
                }
            }
            if !self.pins.desired_ops.is_empty() {
                // Desired states whose sends never answered here (a
                // restart, or an answer discarded under another scope):
                // record them pending before any held observation merges,
                // so the last operation asked for is the one that sends.
                // A key whose send for this scope is still on its way in
                // this process (a switch away and back before it
                // answered) is held stored instead: its answer enforces
                // it, and the opposite operation never goes out ahead of
                // the send it reverses.
                let before = self.pins.clone();
                apply_desired_unheld(&mut self.pins, &self.pin_sends, &scope, crate::unix_secs());
                self.pin_queue_save(before);
            }
            let waiting = std::mem::take(&mut self.pin_observed_waiting);
            for (observed, seq) in waiting {
                self.pin_merge(observed, seq);
            }
            self.pin_send_pending();
            // The scope settled after home or the library already answered:
            // ask again so what they say about pins is observed now. Both
            // sources are asked again whether or not one of them left
            // observations waiting — the other's answer was dropped while
            // the scope was unsettled, and a held observation says nothing
            // about the source that never got held.
            if self.logged_in {
                if self.home.is_some() {
                    self.home_stale = true;
                    if self.page == Page::Home && !self.home_mood {
                        self.request_home(None);
                    }
                }
                if self.library.is_some() {
                    self.request_library();
                }
            }
        }
        for (scope, json) in std::mem::take(&mut self.pin_save_queue) {
            storage.set_string(&crate::quick_access::storage_key(&scope), json);
        }
    }

    /// Queue the current pins for saving under the settled scope. A store
    /// that will not serialize rolls back to `before` and says so; eframe's
    /// own write reports no failure to roll back from.
    fn pin_queue_save(&mut self, before: PinStore) -> bool {
        let Some(scope) = self.pin_scope.clone().filter(|_| self.pin_scope_ready()) else {
            self.pins = before;
            return false;
        };
        drop_signed_out_pending(&scope, &mut self.pins);
        match self.pins.to_json() {
            Ok(json) => {
                self.pin_save_queue.retain(|(s, _)| *s != scope);
                self.pin_save_queue.push((scope, json));
                true
            }
            Err(e) => {
                log::warn!("quick-access pins: couldn't save: {e}");
                self.pins = before;
                self.toast(crate::tr!("status-pin-sync-retry"));
                false
            }
        }
    }

    /// Note that `key` changed now, at the current home/library issue
    /// number: answers issued up to here cannot undo it, later ones can
    /// confirm it. Kept per key, so an older answer arriving after a
    /// newer one is still told apart.
    fn record_pin_op(&mut self, key: &str) {
        self.pin_op_seq.insert(key.to_owned(), self.backend.pin_fetch_seq());
    }

    /// Pin or unpin one item, from any menu. With no settled scope nothing
    /// happens at all (the entry is disabled then besides). Signed out,
    /// the pin is this device's only: local classification, no pending
    /// record, nothing sent, whatever tokens or classes say.
    pub(super) fn toggle_pin(&mut self, item: PinItem, target: Target) {
        if !self.pin_scope_ready() {
            return;
        }
        let Some(scope) = self.pin_scope.clone() else { return };
        let now = crate::unix_secs();
        let key = item.key.clone();
        let tokens = if self.logged_in {
            crate::ytm::pin_token_state(&target)
        } else {
            crate::ytm::PinTokenState::default()
        };
        let before = self.pins.clone();
        // The pin as the desired state keeps it, with the class the
        // toggle decided: removing an addition the baseline did not
        // confirm yet drops the pending addition, the only other copy,
        // so the desired state must carry the pin itself for the
        // tombstone recorded when the send answers to have a target.
        let (mut change, pinning, local_only, desired_item) = if self.pins.is_pinned(&key) {
            let existing = self.pins.pins.iter().find(|p| p.key == key).cloned();
            let class = existing.as_ref().map(|p| p.sync);
            let local_only = !self.logged_in
                || class == Some(SyncClass::Local)
                || (class == Some(SyncClass::Unknown) && !tokens.has_unpin_token);
            let desired_item = existing.or_else(|| {
                let mut item = item;
                item.sync = class.unwrap_or(SyncClass::Local);
                Some(item)
            });
            (self.pins.remove(&key, tokens.has_unpin_token, now), false, local_only, desired_item)
        } else {
            // Only a pin token makes it a sync pin: an unpin token alone
            // cannot send the addition, so it stays this device's only
            // and no pending operation is recorded.
            let class = crate::quick_access::add_sync_class(self.logged_in && tokens.has_pin_token);
            let mut item = item;
            item.sync = class;
            item.pinned_at = now;
            let desired_item = Some(item.clone());
            (self.pins.add(item, tokens.has_pin_token, now), true, class == SyncClass::Local, desired_item)
        };
        if !self.logged_in {
            // Signed out: no pending record and nothing sent, even where
            // a stored sync pin's removal or a cap eviction would have
            // recorded one. The signed-out store's pending operations
            // are always empty, other keys' included.
            self.pins.clear_pending_ops();
            self.pins.clear_desired_ops();
            change.effects.clear();
        }
        // Toggled against a send still on its way: remember the last
        // state asked for, with the pin itself, so its answer records
        // and sends the opposite operation instead of settling on the
        // sent one, and a failure does not discard it. It is kept in
        // the store too, saved with the toggle, so a restart before the
        // answer does not lose it either. Undoing an addition also
        // keeps the pin it had pushed out, so a refusal can still put
        // that pin back; a pin pushed out by this toggle while its own
        // addition is on its way gets the same treatment, without an
        // evicted copy, since this toggle superseded its place.
        let mut desired_entries: Vec<(String, DesiredPin)> = Vec::new();
        if self.logged_in {
            if let Some(evicted) = &change.evicted
                && self.pin_sends.is_sending(&scope, false, evicted)
            {
                let want = DesiredPin::new(false, before.pins.iter().find(|p| &p.key == evicted).cloned());
                desired_entries.push((evicted.clone(), want));
            }
            if self.pin_sends.any_sending(&scope, &key) {
                let mut want = DesiredPin::new(pinning, desired_item);
                if !pinning
                    && let Some(op) = before.pending_ops.iter().find(|op| !op.remove && op.key == key)
                {
                    want.evicted = op.evicted.clone();
                    want.evicted_index = op.evicted_index;
                }
                desired_entries.push((key.clone(), want));
            }
        }
        for (entry_key, want) in &desired_entries {
            self.pins.set_desired(entry_key, want.clone());
        }
        if !self.pin_queue_save(before) {
            return;
        }
        self.record_pin_op(&key);
        if let Some(evicted) = &change.evicted {
            self.record_pin_op(evicted);
        }
        for (entry_key, want) in desired_entries {
            self.pin_sends.set_desired(&scope, &entry_key, want);
        }
        for effect in change.effects {
            self.pin_send_effect(effect);
        }
        self.toast(match (pinning, local_only) {
            (true, true) => crate::tr!("status-pinned-local"),
            (true, false) => crate::tr!("status-pinned-quick-access"),
            (false, true) => crate::tr!("status-unpinned-local"),
            (false, false) => crate::tr!("status-unpinned-quick-access"),
        });
    }

    /// Send one feedback operation, when its token is in hand. Returns
    /// whether it went out; one already on its way is not sent twice.
    fn pin_send_effect(&mut self, effect: PinEffect) -> bool {
        if !pin_sync_allowed(self.logged_in, self.pin_scope_ready()) {
            return false;
        }
        let (remove, key) = match &effect {
            PinEffect::SendPin { key } => (false, key.clone()),
            PinEffect::SendUnpin { key } => (true, key.clone()),
        };
        let Some(scope) = self.pin_scope.clone() else { return false };
        // The epoch this scope was settled in, sent with it as a pair: a
        // scope with no epoch (signed out, or not settled from an answer)
        // sends nothing.
        let Some(epoch) = self.pin_scope_epoch else { return false };
        if self.pin_sends.is_sending(&scope, remove, &key) {
            return true;
        }
        // The opposite operation for this scope is still on its way: this
        // one waits for its answer, so the two never race on the server.
        // The answer handler hands it back to send then. Another scope's
        // send of the same key holds nothing here.
        if self.pin_sends.is_sending(&scope, !remove, &key) {
            return false;
        }
        let Some(op) = self.pins.pending_ops.iter().find(|op| op.remove == remove && op.key == key).cloned() else {
            return false;
        };
        let Some(target) = pending_send_target(&op) else { return false };
        let tokens = crate::ytm::pin_token_state(&target);
        if (remove && !tokens.has_unpin_token) || (!remove && !tokens.has_pin_token) {
            return false;
        }
        self.pin_sends.begin(&scope, remove, &key);
        self.backend.request(Req::SpeedDial { target, pin: !remove, key, scope, epoch });
        true
    }

    /// Send every waiting operation whose token has been seen since, oldest
    /// first: after an answer that may have carried tokens, after loading,
    /// and when the connection comes back.
    pub(super) fn pin_send_pending(&mut self) {
        self.pin_send_pending_except(None);
    }

    /// As `pin_send_pending`, leaving one key's record for the next sync
    /// opportunity: the key whose send just failed in the same direction
    /// as its record, which a refusal must not retry on the spot and a
    /// transient failure retries later, not in a loop.
    fn pin_send_pending_except(&mut self, except: Option<&str>) {
        if !pin_sync_allowed(self.logged_in, self.pin_scope_ready()) {
            return;
        }
        let pending = self.pins.pending_ops.clone();
        let ops = self.pins.sendable(|key, remove| {
            if except == Some(key) {
                return false;
            }
            let Some(op) = pending.iter().find(|op| op.remove == remove && op.key == key) else {
                return false;
            };
            let Some(target) = pending_send_target(op) else { return false };
            let tokens = crate::ytm::pin_token_state(&target);
            if remove { tokens.has_unpin_token } else { tokens.has_pin_token }
        });
        for op in ops {
            let effect = if op.remove { PinEffect::SendUnpin { key: op.key } } else { PinEffect::SendPin { key: op.key } };
            self.pin_send_effect(effect);
        }
    }

    /// A pin feedback send answered. The last state asked for while it
    /// was on its way is handed to the store with the outcome, accepted
    /// or failed alike, so it is enforced and recorded rather than
    /// discarded with the answer.
    pub(super) fn on_pin_sent(&mut self, scope: String, key: String, pinned: bool, synced: bool, error: Option<String>, refused: bool) {
        // Only an answer for the scope on show, settled and loaded,
        // signed in, settles anything here. One for another scope (or
        // this scope not yet loaded, or signed out since) is discarded
        // whole: the store on show — its pins, baseline and pending
        // operations — is untouched, no opposite operation is sent from
        // it, and the answered scope's stored desired state stays in its
        // saved store for its next load. Either way exactly that scope's
        // send record is cleared, so a same-key send for the scope on
        // show is never consumed by it.
        let apply = pin_sync_allowed(self.logged_in, self.pin_scope_ready())
            && self.pin_scope.as_deref() == Some(scope.as_str());
        let (apply, desired) = self.pin_sends.answered(&scope, !pinned, &key, apply);
        if !apply {
            return;
        }
        let before = self.pins.clone();
        // The stored copy goes with the answer too; it is only for a
        // restart before the answer came.
        let stored = self.pins.take_desired(&key);
        let desired = desired.or(stored);
        if synced {
            // Toggled against meanwhile: the acceptance enforces the
            // last state asked for and records the opposite operation,
            // and it goes out now that this answer freed the key, so the
            // last operation wins.
            let change = self.pins.send_accepted(!pinned, &key, desired, crate::unix_secs());
            self.record_pin_op(&key);
            if self.pin_queue_save(before) {
                for effect in change.effects {
                    self.pin_send_effect(effect);
                }
                // The shelf is YouTube Music's to fill: ask again so the item
                // shows where it now belongs.
                if self.page == Page::Home && !self.home_mood {
                    self.request_home(None);
                } else {
                    self.home_stale = true;
                }
            }
            return;
        }
        if refused {
            // Put the local change back; sending again would not take.
            // A state asked for meanwhile is kept instead: opposite to
            // the refused send it is recorded and sent now, the same
            // state again stays recorded for the next sync opportunity.
            let change = self.pins.send_failed(!pinned, &key, true, desired, crate::unix_secs());
            self.record_pin_op(&key);
            if self.pins != before {
                self.pin_queue_save(before);
            }
            for effect in change.effects {
                self.pin_send_effect(effect);
            }
            self.toast(if change.rolled_back {
                crate::tr!("status-pin-refused")
            } else {
                crate::tr!("status-pin-refused-kept")
            });
        } else if error.is_some() {
            // A passing failure: the operation stays recorded for the
            // next sync opportunity, and the local change stands. A
            // state asked for meanwhile is recorded the same way, and
            // the opposite operation goes out now.
            let change = self.pins.send_failed(!pinned, &key, false, desired, crate::unix_secs());
            if self.pins != before {
                self.pin_queue_save(before);
            }
            for effect in change.effects {
                self.pin_send_effect(effect);
            }
            self.toast(crate::tr!("status-pin-sync-retry"));
        } else {
            // No token was in hand and nothing was sent: the pending
            // record waits for the token to be seen. A state asked for
            // meanwhile is still recorded, so the wait is for the last
            // operation, not the one that never went out.
            let change = self.pins.send_failed(!pinned, &key, false, desired, crate::unix_secs());
            if self.pins != before {
                self.pin_queue_save(before);
            }
            for effect in change.effects {
                self.pin_send_effect(effect);
            }
        }
        // An opposite operation recorded meanwhile was waiting on this
        // answer and can go now; a record in the failed direction waits
        // for the next sync opportunity instead of retrying on the spot.
        let retry_same = self.pins.pending_ops.iter().any(|op| op.key == key && op.remove == !pinned);
        self.pin_send_pending_except(retry_same.then_some(key.as_str()));
    }

    /// What a library answer says about pins: the items whose own menu
    /// carried the toggle, as that answer carried it. `seq` is the fetch's
    /// issue number.
    pub(super) fn pin_observe_cards(&mut self, observed: &[(crate::model::Card, bool)], seq: u64) {
        let observed: Vec<Observed> = observed
            .iter()
            .map(|(c, pinned)| Observed { item: PinItem::from_card(c, 0, SyncClass::Sync), pinned: *pinned })
            .collect();
        self.pin_observe(observed, seq);
    }

    pub(super) fn pin_observe_shelves(&mut self, shelves: &[crate::model::Shelf], seq: u64) {
        let observed: Vec<Observed> = shelves
            .iter()
            .flat_map(|shelf| shelf.pin_observed.iter())
            .map(|(c, pinned)| Observed { item: PinItem::from_card(c, 0, SyncClass::Sync), pinned: *pinned })
            .collect();
        self.pin_observe(observed, seq);
    }

    fn pin_observe(&mut self, observed: Vec<Observed>, seq: u64) {
        if !self.logged_in {
            // Signed out: no observation merges into the local pins, none
            // is held for later, and nothing is sent.
            return;
        }
        // One observation per key, the first the answer gave.
        let mut seen = HashSet::new();
        let observed: Vec<Observed> = observed.into_iter().filter(|o| seen.insert(o.item.key.clone())).collect();
        if observed.is_empty() {
            // Tokens may still have arrived with this answer.
            self.pin_send_pending();
            return;
        }
        if !self.pin_scope_ready() {
            // Held until the scope's pins are loaded; an unsettled scope
            // drops them with the scope change instead.
            if self.pin_scope.is_some() {
                self.pin_observed_waiting.push((observed, seq));
            }
            return;
        }
        self.pin_merge(observed, seq);
        self.pin_send_pending();
    }

    fn pin_merge(&mut self, observed: Vec<Observed>, seq: u64) {
        if !self.logged_in {
            return;
        }
        let before = self.pins.clone();
        // Keys changed by an operation made after this answer was issued,
        // and keys a newer answer already merged, are left out of its
        // merge; both records stay, so answers arriving out of issue
        // order — held ones included, which come through here too — are
        // still told apart.
        let stale = stale_observation_keys(&observed, seq, &self.pin_op_seq, &self.pin_merged_seq);
        for o in &observed {
            if !stale.contains(&o.item.key) {
                let merged = self.pin_merged_seq.entry(o.item.key.clone()).or_insert(0);
                *merged = (*merged).max(seq);
            }
        }
        if self.pins.merge_observed(&observed, &stale, crate::unix_secs()) {
            self.pin_queue_save(before);
        }
    }

    /// The tile row for compact Home: pins first, then the Listen again
    /// cards, then the rest of the home shelves in order, deduplicated to
    /// 26. With no settled scope, candidates only.
    pub(super) fn pin_tiles(&self, listen_again: &[crate::model::Card], candidates: &[crate::model::Card]) -> Vec<crate::model::Card> {
        let pins: &[PinItem] = if self.pin_scope_ready() { &self.pins.pins } else { &[] };
        let mut all: Vec<crate::model::Card> = listen_again.to_vec();
        all.extend(candidates.iter().cloned());
        crate::quick_access::tile_cards(pins, &all)
    }

    pub(super) fn pin_menu_state(&self) -> PinMenuState {
        PinMenuState {
            scope_ready: self.pin_scope_ready(),
            pinned_keys: if self.pin_scope_ready() {
                self.pins.pins.iter().map(|p| p.key.clone()).collect()
            } else {
                HashSet::new()
            },
            logged_in: self.logged_in,
            library_ids: self
                .library
                .as_ref()
                .map(|l| {
                    l.albums
                        .iter()
                        .chain(l.playlists.iter())
                        .filter_map(|c| match &c.target {
                            Target::Album(id) | Target::Playlist(id) => Some(id.clone()),
                            _ => None,
                        })
                        .collect()
                })
                .unwrap_or_default(),
        }
    }
}

/// A track as a pin item, for a song menu.
pub fn pin_item_of_track(t: &Track) -> PinItem {
    PinItem::from_track(t, 0, SyncClass::Local)
}

/// A card as a pin item, for a card or tile menu.
pub fn pin_item_of_card(c: &crate::model::Card) -> PinItem {
    PinItem::from_card(c, 0, SyncClass::Local)
}

#[cfg(test)]
mod tests {
    use super::{ChannelsAskKind, ChannelsRetry, pin_scope_and_epoch};

    #[test]
    fn a_settled_scope_carries_the_epoch_it_was_settled_in() {
        // The scope and its epoch settle as a pair from the channels list
        // in hand — a channels answer's epoch, or a switch's, re-pointed
        // onto the same list — so a pin send built later carries that
        // epoch, not whatever is current when it is sent.
        let channel = |page_id: Option<&str>, scope: Option<&str>| crate::ytm::Channel {
            name: String::new(),
            handle: None,
            has_channel: page_id.is_some(),
            page_id: page_id.map(str::to_owned),
            scope: scope.map(str::to_owned),
        };
        let channels = crate::backend::Channels {
            list: vec![channel(None, Some("scope-a")), channel(Some("page-b"), Some("scope-b"))],
            current: Some("page-b".into()),
            epoch: 7,
            ask: 1,
        };
        assert_eq!(pin_scope_and_epoch(Some(&channels)), (Some("scope-b".into()), Some(7)));
        // No scope named for the channel in use: unsettled, epoch and all.
        let channels = crate::backend::Channels { list: vec![channel(None, None)], current: None, epoch: 7, ask: 1 };
        assert_eq!(pin_scope_and_epoch(Some(&channels)), (None, None));
        // The channel in use is not in the list, and no list at all.
        let channels = crate::backend::Channels { list: vec![channel(None, Some("scope-a"))], current: Some("page-b".into()), epoch: 7, ask: 1 };
        assert_eq!(pin_scope_and_epoch(Some(&channels)), (None, None));
        assert_eq!(pin_scope_and_epoch(None), (None, None));
    }

    #[test]
    fn scope_retry_is_bounded_and_timed() {
        let mut r = ChannelsRetry::starting(0.0);
        let a1 = r.ask(0.0, 7, ChannelsAskKind::Retry, true).unwrap();
        assert!(r.ask(0.0, 7, ChannelsAskKind::Retry, true).is_none(), "never two at once");
        r.failed(a1, 7, 1.0);
        assert!(r.ask(2.9, 7, ChannelsAskKind::Retry, true).is_none(), "2 seconds after the failure");
        let a2 = r.ask(3.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a2, 7, 3.0);
        assert!(r.ask(7.9, 7, ChannelsAskKind::Retry, true).is_none(), "then 5");
        let a3 = r.ask(8.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a3, 7, 8.0);
        assert!(r.ask(22.9, 7, ChannelsAskKind::Retry, true).is_none(), "then 15");
        let a4 = r.ask(23.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a4, 7, 23.0);
        assert!(r.ask(100.0, 7, ChannelsAskKind::Retry, true).is_none(), "four asks and it stops");
    }

    #[test]
    fn a_success_without_scope_retries_like_a_failure() {
        let mut r = ChannelsRetry::starting(0.0);
        let a1 = r.ask(0.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.answered(a1, 7, false, 1.0);
        assert!(r.ask(2.9, 7, ChannelsAskKind::Retry, true).is_none());
        let a2 = r.ask(3.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.answered(a2, 7, true, 4.0);
        assert!(r.ask(100.0, 7, ChannelsAskKind::Retry, true).is_none(), "settled: no more counted asks");
    }

    #[test]
    fn an_old_ask_consumes_nothing_of_a_new_sequence() {
        let mut r = ChannelsRetry::starting(0.0);
        let old = r.ask(0.0, 7, ChannelsAskKind::Retry, true).unwrap();
        // A channel switch starts a new sequence in a new epoch while the
        // old ask is still on its way: it holds the gate but does not count.
        r.start(1.0);
        assert!(r.ask(1.0, 8, ChannelsAskKind::Retry, true).is_none(), "the old ask is still in flight");
        r.failed(old, 7, 2.0);
        let a1 = r.ask(2.0, 8, ChannelsAskKind::Retry, true).unwrap();
        // The old ask's late failure again, and one in the wrong epoch:
        // neither touches the new ask.
        r.failed(old, 7, 2.5);
        r.failed(a1, 7, 2.5);
        assert!(r.ask(3.0, 8, ChannelsAskKind::Retry, true).is_none(), "the new ask is still in flight");
        r.failed(a1, 8, 3.0);
        assert!(r.ask(4.9, 8, ChannelsAskKind::Retry, true).is_none(), "first failure of the new sequence: 2 seconds");
        assert!(r.ask(5.0, 8, ChannelsAskKind::Retry, true).is_some());
    }

    #[test]
    fn manual_refresh_shares_the_gate_and_counts_while_unsettled() {
        let mut r = ChannelsRetry::starting(0.0);
        let a1 = r.ask(0.0, 7, ChannelsAskKind::Retry, true).unwrap();
        assert!(r.ask(0.5, 7, ChannelsAskKind::Manual, true).is_none(), "no second ask while one is in flight");
        r.failed(a1, 7, 1.0);
        // A manual refresh during the wait counts as the next attempt.
        let a2 = r.ask(1.5, 7, ChannelsAskKind::Manual, true).unwrap();
        r.answered(a2, 7, false, 2.0);
        assert!(r.ask(6.9, 7, ChannelsAskKind::Retry, true).is_none(), "second attempt failed to settle: 5 seconds");
        let a3 = r.ask(7.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a3, 7, 7.0);
        let a4 = r.ask(22.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a4, 7, 22.0);
        assert!(r.ask(100.0, 7, ChannelsAskKind::Retry, true).is_none(), "bound reached");
        // A manual refresh after that is a new trigger with its own bound.
        let m1 = r.ask(100.0, 7, ChannelsAskKind::Manual, true).unwrap();
        r.failed(m1, 7, 100.0);
        assert!(r.ask(101.9, 7, ChannelsAskKind::Retry, true).is_none());
        assert!(r.ask(102.0, 7, ChannelsAskKind::Retry, true).is_some());
        // While settled, a manual refresh does not count and does not
        // restart a sequence when it answers without a scope change.
        let mut r = ChannelsRetry::default();
        let m = r.ask(0.0, 7, ChannelsAskKind::Manual, false).unwrap();
        r.answered(m, 7, true, 1.0);
        assert!(r.ask(100.0, 7, ChannelsAskKind::Retry, true).is_none());
    }

    #[test]
    fn a_timed_out_ask_counts_as_failed_and_its_late_answer_is_ignored() {
        let mut r = ChannelsRetry::starting(0.0);
        let a1 = r.ask(0.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.timeout(10.5);
        assert!(r.ask(12.4, 7, ChannelsAskKind::Retry, true).is_none(), "2 seconds after the timeout");
        let a2 = r.ask(12.5, 7, ChannelsAskKind::Retry, true).unwrap();
        r.answered(a1, 7, false, 13.0);
        assert!(r.ask(14.0, 7, ChannelsAskKind::Retry, true).is_none(), "the late answer did not clear the new ask");
        r.failed(a2, 7, 14.0);
        assert!(r.ask(18.9, 7, ChannelsAskKind::Retry, true).is_none());
        assert!(r.ask(19.0, 7, ChannelsAskKind::Retry, true).is_some());
    }
}

#[cfg(test)]
mod reaudit_tests {
    use super::{pin_sync_allowed, stale_observation_keys, ChannelsAskKind, ChannelsRetry};
    use crate::quick_access::{Observed, PinItem, PinKind, SyncClass};
    use std::collections::HashMap;

    fn observed(key: &str, pinned: bool) -> Observed {
        Observed {
            item: PinItem {
                key: key.to_owned(),
                kind: PinKind::Song,
                video_id: Some(key.trim_start_matches("v:").to_owned()),
                browse_id: None,
                title: key.to_owned(),
                artist: String::new(),
                thumb: None,
                pinned_at: 0,
                sync: SyncClass::Sync,
            },
            pinned,
        }
    }

    /// Merge one answer the way `pin_merge` gates it, recording the
    /// per-key merged issue number for the keys that went through.
    fn gated(
        merged: &mut HashMap<String, u64>,
        op: &HashMap<String, u64>,
        seq: u64,
        pinned: bool,
    ) -> bool {
        let obs = [observed("v:a", pinned)];
        let stale = stale_observation_keys(&obs, seq, op, merged);
        if stale.contains("v:a") {
            return false;
        }
        merged.insert("v:a".to_owned(), seq);
        true
    }

    #[test]
    fn observations_arriving_out_of_order_never_undo_the_newer_one() {
        let op = HashMap::new();
        // Newer first (unpinned), then the older answer (pinned): the
        // older one is left out, so the pin is not revived.
        let mut merged = HashMap::new();
        assert!(gated(&mut merged, &op, 10, false));
        assert!(!gated(&mut merged, &op, 9, true), "older than the last merge for the key");
        assert!(!gated(&mut merged, &op, 10, true), "the same answer again");
        assert!(gated(&mut merged, &op, 11, true), "a newer answer still merges");
        // Older first, then newer: both merge, in issue order.
        let mut merged = HashMap::new();
        assert!(gated(&mut merged, &op, 9, true));
        assert!(gated(&mut merged, &op, 10, false));
        assert!(!gated(&mut merged, &op, 9, true));
        // The operation guard still applies on top, per key.
        let op = HashMap::from([("v:a".to_owned(), 12)]);
        let mut merged = HashMap::new();
        assert!(!gated(&mut merged, &op, 12, true), "issued before the operation");
        assert!(gated(&mut merged, &op, 13, true), "issued after it may confirm");
    }

    #[test]
    fn the_settings_auto_ask_never_resets_the_bound() {
        let mut r = ChannelsRetry::starting(0.0);
        // Run the bounded sequence out.
        let mut now = 0.0;
        for wait in [2.0, 5.0, 15.0] {
            let a = r.ask(now, 7, ChannelsAskKind::Retry, true).unwrap();
            r.failed(a, 7, now);
            now += wait;
        }
        let a4 = r.ask(now, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a4, 7, now);
        assert!(r.ask(now + 100.0, 7, ChannelsAskKind::Retry, true).is_none(), "bound reached");
        // Settings' periodic ask still goes out (it refreshes the channel
        // list), but failing or answering without a scope starts nothing:
        // the bound stands however often it runs.
        for t in [200.0, 260.0, 320.0] {
            let auto = r.ask(t, 7, ChannelsAskKind::Auto, true).unwrap();
            r.answered(auto, 7, false, t);
            assert!(r.ask(t, 7, ChannelsAskKind::Retry, true).is_none(), "auto at {t} reset nothing");
        }
        let auto = r.ask(400.0, 7, ChannelsAskKind::Auto, true).unwrap();
        r.failed(auto, 7, 400.0);
        assert!(r.ask(400.0, 7, ChannelsAskKind::Retry, true).is_none());
        // An explicit manual refresh is a new trigger, as before.
        let m = r.ask(400.0, 7, ChannelsAskKind::Manual, true).unwrap();
        r.failed(m, 7, 400.0);
        assert!(r.ask(401.9, 7, ChannelsAskKind::Retry, true).is_none());
        assert!(r.ask(402.0, 7, ChannelsAskKind::Retry, true).is_some());
    }

    #[test]
    fn the_settings_auto_ask_leaves_a_waiting_sequence_alone() {
        let mut r = ChannelsRetry::starting(0.0);
        let a1 = r.ask(0.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a1, 7, 1.0);
        // Auto during the 2-second wait: it goes out through the gate,
        // answers without a scope, and the wait and count are untouched.
        let auto = r.ask(1.5, 7, ChannelsAskKind::Auto, true).unwrap();
        r.answered(auto, 7, false, 1.6);
        assert!(r.ask(2.9, 7, ChannelsAskKind::Retry, true).is_none(), "the wait still ends at 3.0");
        let a2 = r.ask(3.0, 7, ChannelsAskKind::Retry, true).unwrap();
        r.failed(a2, 7, 3.0);
        assert!(r.ask(7.9, 7, ChannelsAskKind::Retry, true).is_none(), "still the second failure: 5 seconds");
        assert!(r.ask(8.0, 7, ChannelsAskKind::Retry, true).is_some());
        // Settled, the auto ask is Settings' ordinary refresh.
        let mut r = ChannelsRetry::default();
        let auto = r.ask(0.0, 7, ChannelsAskKind::Auto, false).unwrap();
        r.answered(auto, 7, true, 1.0);
        assert!(r.ask(100.0, 7, ChannelsAskKind::Retry, true).is_none());
    }

    #[test]
    fn pin_sync_runs_only_signed_in_with_a_settled_scope() {
        assert!(pin_sync_allowed(true, true));
        assert!(!pin_sync_allowed(false, true), "signed out: local pins only");
        assert!(!pin_sync_allowed(true, false), "scope unsettled: nothing saved or sent");
        assert!(!pin_sync_allowed(false, false));
    }
}

#[cfg(test)]
mod rereaudit_tests {
    use super::{drop_signed_out_pending, pending_send_target};
    use crate::model::Target;
    use crate::quick_access::{DesiredPin, PinEffect, PinItem, PinKind, PinStore, SyncClass};

    fn pin(key: &str, at: u64) -> PinItem {
        PinItem {
            key: key.to_owned(),
            kind: PinKind::Song,
            video_id: Some(key.trim_start_matches("v:").to_owned()),
            browse_id: None,
            title: key.to_owned(),
            artist: String::new(),
            thumb: None,
            pinned_at: at,
            sync: SyncClass::Sync,
        }
    }

    #[test]
    fn a_tombstone_from_an_undone_addition_is_a_send_target() {
        // The UI path: addition sent, removed before it landed, the
        // acceptance records the tombstone. It must carry the pin, or
        // `pin_send_effect` and `pin_send_pending` have no target to
        // send the removal to and it never goes out.
        let mut s = PinStore::default();
        s.add(pin("v:a", 1), true, 1);
        s.remove("v:a", true, 2);
        let change = s.send_accepted(false, "v:a", Some(DesiredPin::new(false, Some(pin("v:a", 1)))), 3);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        let op = s.pending_ops.iter().find(|op| op.remove && op.key == "v:a").unwrap();
        match pending_send_target(op) {
            Some(Target::Song(track)) => assert_eq!(track.id, "a"),
            other => panic!("the tombstone must carry its target, got {other:?}"),
        }
        // And it is what the pending sweep would pick up with a token.
        let sendable = s.sendable(|key, remove| {
            s.pending_ops
                .iter()
                .find(|op| op.remove == remove && op.key == key)
                .is_some_and(|op| pending_send_target(op).is_some())
        });
        assert_eq!(sendable.len(), 1);
    }

    #[test]
    fn the_signed_out_store_drops_every_pending_operation() {
        // An existing signed-out store with records in it: loading or
        // saving it drops them all, pins kept. An account scope keeps
        // its records.
        let mut s = PinStore { pins: vec![pin("v:a", 1)], ..Default::default() };
        s.add(pin("v:b", 2), true, 2);
        s.remove("v:a", true, 3);
        assert_eq!(s.pending_ops.len(), 2, "an addition and a tombstone");
        s.set_desired("v:b", DesiredPin::new(true, Some(pin("v:b", 2))));
        let mut account = s.clone();
        assert!(!drop_signed_out_pending("0123456789abcdef", &mut account));
        assert_eq!(account.pending_ops.len(), 2, "an account scope keeps its records");
        assert_eq!(account.desired_ops.len(), 1);
        assert!(drop_signed_out_pending(crate::quick_access::SIGNED_OUT_SCOPE, &mut s));
        assert!(s.pending_ops.is_empty(), "signed-out pending operations are always empty");
        assert!(s.desired_ops.is_empty(), "and no desired state waits there either");
        assert!(s.is_pinned("v:b"), "the pins themselves stay");
        assert!(!drop_signed_out_pending(crate::quick_access::SIGNED_OUT_SCOPE, &mut s), "already empty");
    }
}

#[cfg(test)]
mod scope_send_tests {
    use super::{apply_desired_unheld, PinSendGate};
    use crate::quick_access::{DesiredPin, PinEffect, PinItem, PinKind, PinStore, SyncClass};

    fn pin(key: &str, at: u64) -> PinItem {
        PinItem {
            key: key.to_owned(),
            kind: PinKind::Song,
            video_id: Some(key.trim_start_matches("v:").to_owned()),
            browse_id: None,
            title: key.to_owned(),
            artist: String::new(),
            thumb: None,
            pinned_at: at,
            sync: SyncClass::Sync,
        }
    }

    #[test]
    fn an_answer_for_another_scope_leaves_the_store_on_show_untouched() {
        // Scope A: an addition on its way, undone meanwhile, so the
        // desired state waits in memory and in A's saved store.
        let mut gate = PinSendGate::default();
        gate.begin("scope-a", false, "v:a");
        gate.set_desired("scope-a", "v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        let mut a_store = PinStore::default();
        a_store.add(pin("v:a", 1), true, 1);
        a_store.set_desired("v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        // Scope B on show meanwhile, with its own pin, baseline and a
        // pending operation for another key.
        let mut b_store = PinStore::default();
        b_store.add(pin("v:b", 1), true, 1);
        b_store.send_accepted(false, "v:b", None, 2);
        b_store.add(pin("v:c", 3), true, 3);
        let b_before = b_store.clone();
        // A's answer arrives under B: discarded whole. Nothing is
        // applied to B (the caller returns on `apply == false` before
        // touching the store), no desired state is handed back to send
        // an opposite operation from B, and A's stored desired state
        // stays in A's store for A's next load.
        let (apply, desired) = gate.answered("scope-a", false, "v:a", false);
        assert!(!apply, "another scope's answer settles nothing here");
        assert!(desired.is_none(), "no opposite operation is sent from the wrong scope");
        assert_eq!(b_store, b_before, "B's pins, baseline and pending operations are untouched");
        assert_eq!(b_store.baseline.as_deref(), Some(["v:b".to_owned()].as_slice()));
        assert_eq!(a_store.desired_ops.len(), 1, "A's stored desired state remains for A's next load");
        assert!(!gate.any_sending("scope-a", "v:a"), "A's send record is cleared, so A's next load may convert");
        assert!(gate.desired.is_empty(), "the in-memory copy goes with the discarded answer");
    }

    #[test]
    fn an_answer_consumes_only_its_own_scopes_send_of_the_same_key() {
        // The same key sent for both scopes at once, each toggled
        // against meanwhile.
        let mut gate = PinSendGate::default();
        gate.begin("scope-a", false, "v:a");
        gate.begin("scope-b", false, "v:a");
        gate.set_desired("scope-a", "v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        gate.set_desired("scope-b", "v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        // A's answer under B is discarded and consumes nothing of B's.
        let (apply, _) = gate.answered("scope-a", false, "v:a", false);
        assert!(!apply);
        assert!(gate.is_sending("scope-b", false, "v:a"), "B's send of the same key is still on its way");
        assert!(gate.desired.contains_key(&("scope-b".to_owned(), "v:a".to_owned())), "B's desired state stands");
        // B's own answer then applies with B's desired state.
        let (apply, desired) = gate.answered("scope-b", false, "v:a", true);
        assert!(apply);
        assert_eq!(desired, Some(DesiredPin::new(false, Some(pin("v:a", 1)))));
        assert!(!gate.any_sending("scope-b", "v:a"));
        assert!(gate.desired.is_empty());
    }

    #[test]
    fn returning_before_the_answer_holds_the_reversal_until_it_answers() {
        // A: an addition on its way, undone meanwhile. Switch to B and
        // back to A before the answer: loading A must not convert the
        // desired state or record the opposite operation ahead of the
        // send it reverses.
        let mut gate = PinSendGate::default();
        gate.begin("scope-a", false, "v:a");
        gate.set_desired("scope-a", "v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        let mut a_store = PinStore::default();
        a_store.add(pin("v:a", 1), true, 1);
        a_store.remove("v:a", true, 2);
        a_store.set_desired("v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        apply_desired_unheld(&mut a_store, &gate, "scope-a", 3);
        assert_eq!(a_store.desired_ops.len(), 1, "held stored while its send is on its way");
        assert!(
            !a_store.pending_ops.iter().any(|op| op.remove && op.key == "v:a"),
            "no opposite operation is recorded before the original answer"
        );
        // The answer, back under A, enforces the desired state and only
        // then records and hands back the opposite operation.
        let (apply, desired) = gate.answered("scope-a", false, "v:a", true);
        assert!(apply);
        a_store.take_desired("v:a");
        let change = a_store.send_accepted(false, "v:a", desired, 4);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert!(a_store.pending_ops.iter().any(|op| op.remove && op.key == "v:a"));
        assert!(!a_store.is_pinned("v:a"), "the undone addition is not revived");
    }

    #[test]
    fn with_no_send_on_its_way_a_loaded_desired_state_converts_at_once() {
        // A restart (or an answer discarded under another scope): no
        // send record exists, so loading converts the desired state to
        // its pending operation immediately, as before.
        let gate = PinSendGate::default();
        let mut a_store = PinStore::default();
        a_store.add(pin("v:a", 1), true, 1);
        a_store.remove("v:a", true, 2);
        a_store.set_desired("v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        apply_desired_unheld(&mut a_store, &gate, "scope-a", 3);
        assert!(a_store.desired_ops.is_empty(), "converted on load");
        assert!(
            a_store.pending_ops.iter().any(|op| op.remove && op.key == "v:a"),
            "the last state asked for is the pending operation"
        );
    }
}
