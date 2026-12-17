//! Quick-access (home tile) pins: the account-scoped local store and the
//! partial-observation merge with the server's pin state.
//!
//! The server offers no complete pin set: home and library answers only say,
//! for the items they list, whether each is pinned (when its menu carries the
//! `KEEP` / `KEEP_OFF` feedback toggle). So an item's absence from an answer
//! means nothing, and only an item explicitly seen unpinned (toggle present,
//! not pinned) may be dropped. Pins whose feedback token was never seen are
//! local-only: they are never sent, never recorded as pending, and never
//! dropped by a merge. This mirrors the mobile app's pin handling.

use crate::model::{Card, Target, Thumb, Track};

pub const MAX_PINS: usize = 9;
pub const MAX_TILES: usize = 26;
pub const STORE_VERSION: u32 = 1;
pub const KEY_PREFIX: &str = "ytm_quick_access_pins_v1_";
pub const SIGNED_OUT_SCOPE: &str = "signed-out";

pub fn storage_key(scope: &str) -> String {
    format!("{KEY_PREFIX}{scope}")
}

/// How a pin relates to the server's pin state.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum SyncClass {
    /// A feedback token was seen for it: pin and unpin are sent to the server.
    Sync,
    /// No token: kept on this device only, outside every merge rule.
    Local,
    /// Loaded from an older store that did not record the class.
    #[default]
    Unknown,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PinKind {
    Song,
    Album,
    Playlist,
    Artist,
}

/// One pinned item, as stored. Feedback tokens are session-only and never
/// stored here.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct PinItem {
    /// Deduplication key: `v:<videoId>` for a song,
    /// `b:<browseId>:<title>` for a collection.
    pub key: String,
    pub kind: PinKind,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub video_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub browse_id: Option<String>,
    pub title: String,
    #[serde(default)]
    pub artist: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub thumb: Option<String>,
    /// Unix seconds when pinned (first observed, for server-side pins).
    #[serde(default)]
    pub pinned_at: u64,
    #[serde(default)]
    pub sync: SyncClass,
}

impl PinItem {
    pub fn from_card(c: &Card, pinned_at: u64, sync: SyncClass) -> Self {
        let (kind, video_id, browse_id, artist) = match &c.target {
            Target::Song(t) => (PinKind::Song, Some(t.id.clone()), None, t.artist_line()),
            Target::Album(id) => (PinKind::Album, None, Some(id.clone()), c.subtitle.clone()),
            Target::Playlist(id) => (PinKind::Playlist, None, Some(id.clone()), c.subtitle.clone()),
            Target::Artist(id) => (PinKind::Artist, None, Some(id.clone()), c.subtitle.clone()),
        };
        Self {
            key: dedup_key(&c.target, &c.title),
            kind,
            video_id,
            browse_id,
            title: c.title.clone(),
            artist,
            thumb: c.thumbs.first().map(|t| t.url.clone()),
            pinned_at,
            sync,
        }
    }

    pub fn from_track(t: &Track, pinned_at: u64, sync: SyncClass) -> Self {
        Self {
            key: format!("v:{}", t.id),
            kind: PinKind::Song,
            video_id: Some(t.id.clone()),
            browse_id: None,
            title: t.title.clone(),
            artist: t.artist_line(),
            thumb: t.thumbs.first().map(|x| x.url.clone()),
            pinned_at,
            sync,
        }
    }

    pub fn to_card(&self) -> Card {
        let thumbs: Vec<Thumb> = self.thumb.iter().map(|url| Thumb { url: url.clone(), width: 0, height: 0 }).collect();
        let target = match self.kind {
            PinKind::Song => Target::Song(Track {
                id: self.video_id.clone().unwrap_or_default(),
                title: self.title.clone(),
                artists: if self.artist.is_empty() {
                    Vec::new()
                } else {
                    vec![crate::model::Link { name: self.artist.clone(), id: None }]
                },
                thumbs: thumbs.clone(),
                ..Default::default()
            }),
            PinKind::Album => Target::Album(self.browse_id.clone().unwrap_or_default()),
            PinKind::Playlist => Target::Playlist(self.browse_id.clone().unwrap_or_default()),
            PinKind::Artist => Target::Artist(self.browse_id.clone().unwrap_or_default()),
        };
        Card {
            title: self.title.clone(),
            subtitle: self.artist.clone(),
            thumbs,
            target,
            round: self.kind == PinKind::Artist,
            links: Vec::new(),
            album: None,
        }
    }
}

/// The deduplication key of a target shown under `title` (the mobile app's:
/// songs by video id, collections by browse id and title).
pub fn dedup_key(target: &Target, title: &str) -> String {
    match target {
        Target::Song(t) => format!("v:{}", t.id),
        Target::Album(id) | Target::Playlist(id) | Target::Artist(id) => format!("b:{id}:{title}"),
    }
}

pub fn card_key(c: &Card) -> String {
    dedup_key(&c.target, &c.title)
}

/// A pin operation waiting to be sent to the server (offline, or its token
/// has not been seen again yet). A pending removal is a tombstone: the pin
/// stays hidden even while the server still lists it pinned.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct PendingOp {
    pub remove: bool,
    pub key: String,
    /// The pin itself: an addition's, and a removal's too, so a refused
    /// removal can be put back and its target is known after a restart.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pin: Option<PinItem>,
    #[serde(default)]
    pub at: u64,
    /// Where the pin sat when it was removed, so a refused removal puts it
    /// back in place rather than at the end.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub index: Option<usize>,
    /// The pin this addition pushed out by the cap, and where it sat, so a
    /// refused addition restores it too.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub evicted: Option<PinItem>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub evicted_index: Option<usize>,
}

impl PendingOp {
    fn new(remove: bool, key: String, pin: Option<PinItem>, at: u64) -> Self {
        Self { remove, key, pin, at, index: None, evicted: None, evicted_index: None }
    }
}

/// The sync class a new pin gets: only a pin feedback token in hand makes
/// it a sync pin. An unpin token alone cannot send the addition, so the
/// pin is this device's only and no pending operation is recorded for it.
pub fn add_sync_class(has_pin_token: bool) -> SyncClass {
    if has_pin_token { SyncClass::Sync } else { SyncClass::Local }
}

/// One account scope's pins, the keys positively confirmed pinned on the
/// server (the baseline), and the operations still to send. Stored as one
/// versioned JSON object under [`storage_key`], so the three never disagree.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct PinStore {
    pub version: u32,
    #[serde(default)]
    pub pins: Vec<PinItem>,
    /// `None`: never positively confirmed anything (first run, or migrated).
    /// Absence from the baseline never means unpinned either way.
    #[serde(default)]
    pub baseline: Option<Vec<String>>,
    #[serde(default)]
    pub pending_ops: Vec<PendingOp>,
    /// States asked for against sends still on their way, kept until
    /// those sends answer (or the next load, after a restart).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub desired_ops: Vec<StoredDesired>,
}

impl Default for PinStore {
    fn default() -> Self {
        Self { version: STORE_VERSION, pins: Vec::new(), baseline: None, pending_ops: Vec::new(), desired_ops: Vec::new() }
    }
}

impl PinStore {
    /// Parse a stored value. A bare array is the older format (pins without a
    /// sync class: `unknown`, no baseline). Anything unreadable is an empty
    /// store, flagged so the caller can say the pending operations were lost
    /// rather than treating them as sent.
    pub fn parse(raw: Option<&str>) -> (Self, bool) {
        let Some(raw) = raw.filter(|r| !r.trim().is_empty()) else {
            return (Self::default(), false);
        };
        if let Ok(mut store) = serde_json::from_str::<PinStore>(raw) {
            store.normalize();
            return (store, false);
        }
        if let Ok(pins) = serde_json::from_str::<Vec<PinItem>>(raw) {
            let mut store = PinStore { pins, ..Default::default() };
            for pin in &mut store.pins {
                pin.sync = SyncClass::Unknown;
            }
            store.normalize();
            return (store, false);
        }
        (Self::default(), true)
    }

    pub fn to_json(&self) -> Result<String, serde_json::Error> {
        serde_json::to_string(self)
    }

    fn normalize(&mut self) {
        self.version = STORE_VERSION;
        let mut seen = std::collections::HashSet::new();
        self.pins.retain(|p| !p.key.is_empty() && seen.insert(p.key.clone()));
        self.pins.truncate(MAX_PINS);
        if let Some(baseline) = &mut self.baseline {
            let mut seen = std::collections::HashSet::new();
            baseline.retain(|k| seen.insert(k.clone()));
        }
        let mut seen = std::collections::HashSet::new();
        self.pending_ops.retain(|op| seen.insert((op.remove, op.key.clone())));
        // One pending operation per key, never both directions: where a
        // stored store somehow holds both, the removal stands when the
        // server is confirmed to hold the pin (baseline), and otherwise
        // the two cancel out, as removing an unsent addition does.
        let both: Vec<String> = self
            .pending_ops
            .iter()
            .filter(|op| !op.remove && self.pending(true, &op.key))
            .map(|op| op.key.clone())
            .collect();
        for key in both {
            self.drop_pending(false, &key);
            if !self.baseline_contains(&key) {
                self.drop_pending(true, &key);
            }
        }
        let mut desired: Vec<StoredDesired> = Vec::new();
        for entry in std::mem::take(&mut self.desired_ops) {
            desired.retain(|e| e.key != entry.key);
            desired.push(entry);
        }
        self.desired_ops = desired;
    }

    pub fn is_pinned(&self, key: &str) -> bool {
        self.pins.iter().any(|p| p.key == key)
    }

    fn baseline_contains(&self, key: &str) -> bool {
        self.baseline.as_ref().is_some_and(|b| b.iter().any(|k| k == key))
    }

    fn baseline_add(&mut self, key: &str) {
        let baseline = self.baseline.get_or_insert_with(Vec::new);
        if !baseline.iter().any(|k| k == key) {
            baseline.push(key.to_owned());
        }
    }

    fn baseline_remove(&mut self, key: &str) {
        if let Some(baseline) = &mut self.baseline {
            baseline.retain(|k| k != key);
        }
    }

    fn pending(&self, remove: bool, key: &str) -> bool {
        self.pending_ops.iter().any(|op| op.remove == remove && op.key == key)
    }

    fn drop_pending(&mut self, remove: bool, key: &str) {
        self.pending_ops.retain(|op| !(op.remove == remove && op.key == key));
    }

    /// Drop every pending operation. The signed-out store holds none:
    /// its pins are this device's only, so a record left in it (from an
    /// older build, or a toggle before this rule) must not survive a
    /// load or a save there. Returns whether anything was dropped.
    pub fn clear_pending_ops(&mut self) -> bool {
        let had = !self.pending_ops.is_empty();
        self.pending_ops.clear();
        had
    }

    /// Drop every stored desired state, with the pending operations:
    /// the signed-out store holds neither.
    pub fn clear_desired_ops(&mut self) -> bool {
        let had = !self.desired_ops.is_empty();
        self.desired_ops.clear();
        had
    }

    /// Keep the last state asked for against a send on its way for
    /// `key`, replacing any earlier one for the same key.
    pub fn set_desired(&mut self, key: &str, desired: DesiredPin) {
        self.desired_ops.retain(|e| e.key != key);
        self.desired_ops.push(StoredDesired { key: key.to_owned(), desired });
    }

    /// Take the stored desired state for `key`, when its send answers.
    pub fn take_desired(&mut self, key: &str) -> Option<DesiredPin> {
        let at = self.desired_ops.iter().position(|e| e.key == key)?;
        Some(self.desired_ops.remove(at).desired)
    }

    fn record_pending(&mut self, op: PendingOp) {
        // One record per key, never both directions: recording one
        // direction replaces any record of the other for the same key.
        self.drop_pending(op.remove, &op.key.clone());
        self.drop_pending(!op.remove, &op.key.clone());
        self.pending_ops.push(op);
    }
}

/// What a pin operation asks the caller to send to the server. The caller
/// reports the outcome back through [`PinStore::send_accepted`] or
/// [`PinStore::send_failed`]; until then the operation is recorded pending,
/// so a restart does not lose it.
#[derive(Clone, Debug, PartialEq)]
pub enum PinEffect {
    SendPin { key: String },
    SendUnpin { key: String },
}

/// The last state the user asked for while a feedback send for the same
/// key was still on its way, with the pin itself. The item is what lets
/// the opposite operation recorded when that send answers carry its
/// target: removing an addition the baseline did not confirm yet drops
/// the pending addition (and with it the only copy of the pin), and a
/// merge may have trimmed a re-added pin from the row meanwhile, so the
/// row and the pending records cannot be relied on for it. `evicted`
/// is the pin the in-flight addition had pushed out by the cap, kept so
/// a refusal of that addition can still put it back even though the
/// user undid the addition meanwhile.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct DesiredPin {
    /// `true`: pinned, `false`: unpinned.
    pub pinned: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pin: Option<PinItem>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub evicted: Option<PinItem>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub evicted_index: Option<usize>,
}

/// A desired state kept in the store, so toggling against a send and
/// then restarting does not lose the last operation: on the next load
/// it is turned into the pending operation for that state, the send it
/// raced being of unknown outcome by then.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct StoredDesired {
    pub key: String,
    pub desired: DesiredPin,
}

impl DesiredPin {
    pub fn new(pinned: bool, pin: Option<PinItem>) -> Self {
        Self { pinned, pin, evicted: None, evicted_index: None }
    }
}

/// The outcome of adding or removing a pin locally.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct PinChange {
    pub effects: Vec<PinEffect>,
    /// The pin pushed out by the nine-pin cap, if any.
    pub evicted: Option<String>,
    /// A refused send was rolled back (`send_failed`).
    pub rolled_back: bool,
}

impl PinStore {
    /// Add `pin` (its sync class already decided from token availability).
    /// `has_token`: a pin feedback token is in hand now. Adding over a
    /// tombstone cancels the pending removal; when the server already holds
    /// the pin (baseline) and its removal was never sent, nothing is sent.
    pub fn add(&mut self, mut pin: PinItem, has_token: bool, now: u64) -> PinChange {
        let mut change = PinChange::default();
        let key = pin.key.clone();
        if self.is_pinned(&key) {
            return change;
        }
        let was_tombstoned = self.pending(true, &key);
        if was_tombstoned {
            self.drop_pending(true, &key);
        }
        // The cap counts every class together; the oldest pin goes first.
        let mut evicted_pin: Option<(PinItem, usize)> = None;
        if self.pins.len() >= MAX_PINS {
            let oldest = self
                .pins
                .iter()
                .enumerate()
                .min_by_key(|(i, p)| (p.pinned_at, *i))
                .map(|(i, _)| i)
                .unwrap_or(0);
            let evicted = self.pins.remove(oldest);
            change.evicted = Some(evicted.key.clone());
            change.effects.extend(self.removal_effects(&evicted, oldest, now));
            evicted_pin = Some((evicted, oldest));
        }
        if pin.pinned_at == 0 {
            pin.pinned_at = now;
        }
        let class = pin.sync;
        self.pins.push(pin.clone());
        match class {
            SyncClass::Sync if has_token => {
                if was_tombstoned && self.baseline_contains(&key) {
                    // Still pinned on the server; the removal never went out.
                } else {
                    let mut op = PendingOp::new(false, key.clone(), Some(pin), now);
                    if let Some((evicted, at)) = evicted_pin.take() {
                        op.evicted = Some(evicted);
                        op.evicted_index = Some(at);
                    }
                    self.record_pending(op);
                    change.effects.push(PinEffect::SendPin { key });
                }
            }
            SyncClass::Sync => {
                // Sync class but no token in hand (a re-add after restart):
                // wait for one rather than sending nothing and forgetting.
                if !(was_tombstoned && self.baseline_contains(&key)) {
                    let mut op = PendingOp::new(false, key, Some(pin), now);
                    if let Some((evicted, at)) = evicted_pin.take() {
                        op.evicted = Some(evicted);
                        op.evicted_index = Some(at);
                    }
                    self.record_pending(op);
                }
            }
            SyncClass::Local | SyncClass::Unknown => {}
        }
        change
    }

    /// Remove the pin `key`. `has_token`: an unpin feedback token is in hand.
    pub fn remove(&mut self, key: &str, has_token: bool, now: u64) -> PinChange {
        let mut change = PinChange::default();
        let Some(at) = self.pins.iter().position(|p| p.key == key) else {
            return change;
        };
        let pin = self.pins.remove(at);
        match pin.sync {
            SyncClass::Sync => {
                if self.pending(false, key) && !self.baseline_contains(key) {
                    // Its addition never reached the server: cancelling the
                    // pending addition is the whole removal.
                    self.drop_pending(false, key);
                } else {
                    // The server is confirmed to hold it (baseline), even
                    // with an addition still pending: the pending addition
                    // goes and the tombstone stands, so the removal is
                    // still sent. One pending operation per key.
                    let mut op = PendingOp::new(true, key.to_owned(), Some(pin), now);
                    op.index = Some(at);
                    self.record_pending(op);
                    if has_token {
                        change.effects.push(PinEffect::SendUnpin { key: key.to_owned() });
                    }
                }
            }
            SyncClass::Unknown => {
                // It may be pinned on the server: with a token, tell it; the
                // tombstone keeps it hidden until the removal lands. Without
                // one, local removal only (a later pinned observation may
                // bring it back as a sync pin).
                if has_token {
                    let mut op = PendingOp::new(true, key.to_owned(), Some(pin), now);
                    op.index = Some(at);
                    self.record_pending(op);
                    change.effects.push(PinEffect::SendUnpin { key: key.to_owned() });
                }
            }
            SyncClass::Local => {}
        }
        change
    }

    /// The server-side consequence of a pin leaving by cap eviction: the same
    /// rules as a removal, except an `unknown` pin is only dropped locally.
    fn removal_effects(&mut self, pin: &PinItem, index: usize, now: u64) -> Vec<PinEffect> {
        match pin.sync {
            SyncClass::Sync if self.baseline_contains(&pin.key) => {
                let mut op = PendingOp::new(true, pin.key.clone(), Some(pin.clone()), now);
                op.index = Some(index);
                self.record_pending(op);
                vec![PinEffect::SendUnpin { key: pin.key.clone() }]
            }
            SyncClass::Sync => {
                self.drop_pending(false, &pin.key);
                Vec::new()
            }
            SyncClass::Local | SyncClass::Unknown => Vec::new(),
        }
    }

    /// The pin a desired state refers to: the item kept with it, else
    /// the row's, else the answered operation's.
    fn desired_item(&self, key: &str, desired: &DesiredPin, answered: Option<&PendingOp>) -> Option<PinItem> {
        desired
            .pin
            .clone()
            .or_else(|| self.pins.iter().find(|p| p.key == key).cloned())
            .or_else(|| answered.and_then(|op| op.pin.clone()))
    }

    /// Put `pin` in the row, keeping the cap: into a full row it takes
    /// the tail's place, as a merge over the cap trims the tail. A pin
    /// already there stays where it is, reclassified sync when the
    /// desired item is sync.
    fn insert_capped(&mut self, pin: PinItem) {
        if let Some(existing) = self.pins.iter_mut().find(|p| p.key == pin.key) {
            if pin.sync == SyncClass::Sync {
                existing.sync = SyncClass::Sync;
            }
            return;
        }
        let at = self.pins.len().min(MAX_PINS - 1);
        self.pins.insert(at, pin);
        self.pins.truncate(MAX_PINS);
    }

    /// Make the row match the last state asked for, whatever a merge did
    /// while the send was on its way: an observation may have revived a
    /// pin the user had taken away, or trimmed a re-added one past the
    /// cap. The desired state is final; the merge does not overrule it.
    fn enforce_desired_row(&mut self, key: &str, desired: &DesiredPin, item: Option<&PinItem>) {
        if desired.pinned {
            if let Some(item) = item {
                self.insert_capped(item.clone());
            }
        } else {
            self.pins.retain(|p| p.key != key);
        }
    }

    /// Whether the desired pinned state is this device's only: a
    /// local-only re-add stays local even when the removal it raced
    /// answers, unless the row's pin is sync meanwhile (a merge
    /// reclassified it), in which case the addition is sent like any
    /// sync pin's.
    fn desired_is_local(&self, key: &str, desired: &DesiredPin, item: Option<&PinItem>) -> bool {
        desired.pinned
            && item.is_some_and(|p| p.sync == SyncClass::Local)
            && !self.pins.iter().any(|p| p.key == key && p.sync == SyncClass::Sync)
    }

    /// Record the pending operation for `remove` on `key`, carrying
    /// `item` as its target, or fill the target into the record already
    /// there. Returns the effect handing it to the caller to send.
    fn record_opposite(&mut self, remove: bool, key: &str, item: Option<PinItem>, now: u64) -> PinEffect {
        if let Some(op) = self.pending_ops.iter_mut().find(|op| op.remove == remove && op.key == key) {
            if op.pin.is_none() {
                op.pin = item;
            }
        } else {
            let mut item = item;
            if let Some(pin) = &mut item {
                pin.sync = SyncClass::Sync;
            }
            self.record_pending(PendingOp::new(remove, key.to_owned(), item, now));
        }
        if remove {
            PinEffect::SendUnpin { key: key.to_owned() }
        } else {
            PinEffect::SendPin { key: key.to_owned() }
        }
    }

    /// Turn stored desired states into pending operations, on load:
    /// the sends they raced are of unknown outcome after a restart (or
    /// a scope switch away and back), so the last state asked for is
    /// recorded to send, with its target, and the row made to match it.
    /// A local-only desired pin records nothing, as ever.
    pub fn apply_desired_ops(&mut self, now: u64) -> Vec<PinEffect> {
        let mut effects = Vec::new();
        for entry in std::mem::take(&mut self.desired_ops) {
            let item = self.desired_item(&entry.key, &entry.desired, None);
            let local = self.desired_is_local(&entry.key, &entry.desired, item.as_ref());
            self.enforce_desired_row(&entry.key, &entry.desired, item.as_ref());
            if local {
                self.drop_pending(false, &entry.key);
                self.drop_pending(true, &entry.key);
            } else {
                effects.push(self.record_opposite(!entry.desired.pinned, &entry.key, item, now));
            }
        }
        effects
    }

    /// Put back the pin a refused addition had pushed out by the cap,
    /// where it sat, cancelling its pending removal; when the server no
    /// longer holds it, its re-addition is recorded and handed back.
    /// Returns whether it went back.
    fn restore_evicted(&mut self, evicted: PinItem, index: Option<usize>, now: u64, change: &mut PinChange) -> bool {
        if self.is_pinned(&evicted.key) {
            return false;
        }
        self.drop_pending(true, &evicted.key);
        let at = index.unwrap_or(self.pins.len()).min(MAX_PINS - 1).min(self.pins.len());
        let evicted_key = evicted.key.clone();
        let resend = evicted.sync == SyncClass::Sync && !self.baseline_contains(&evicted_key);
        self.pins.insert(at, evicted.clone());
        self.pins.truncate(MAX_PINS);
        if resend && self.is_pinned(&evicted_key) {
            self.record_pending(PendingOp::new(false, evicted_key.clone(), Some(evicted), now));
            change.effects.push(PinEffect::SendPin { key: evicted_key });
        }
        true
    }

    /// A feedback send was accepted: clear its pending record and move the
    /// baseline. Only accepted sends do this.
    ///
    /// `desired` is the last state the user asked for while this send was
    /// on its way, when they toggled against it meanwhile. It is final,
    /// and is enforced here whatever a merge did in the meantime (an
    /// observation reviving the pin, the cap trimming it from the row):
    /// the row is made to match it, and where it is the opposite of the
    /// send that just landed, the opposite operation is recorded with
    /// its target and handed back to send, so the last operation wins.
    /// An opposite pending record recorded meanwhile is kept (its target
    /// filled in if it had none) and handed back the same way. `None`
    /// (no toggle meanwhile) enforces nothing, so a pin a merge merely
    /// trimmed from the local row is not unpinned on the server by its
    /// addition landing.
    pub fn send_accepted(&mut self, remove: bool, key: &str, desired: Option<DesiredPin>, now: u64) -> PinChange {
        let mut change = PinChange::default();
        let accepted = self.pending_ops.iter().find(|op| op.remove == remove && op.key == key).cloned();
        self.drop_pending(remove, key);
        if remove {
            self.baseline_remove(key);
        } else {
            self.baseline_add(key);
        }
        let Some(desired) = desired else {
            if self.pending(!remove, key) {
                let item = accepted.and_then(|op| op.pin);
                change.effects.push(self.record_opposite(!remove, key, item, now));
            }
            return change;
        };
        let item = self.desired_item(key, &desired, accepted.as_ref());
        let local = self.desired_is_local(key, &desired, item.as_ref());
        self.enforce_desired_row(key, &desired, item.as_ref());
        if desired.pinned == remove {
            // Opposite of the send that landed: record and send it,
            // unless the re-add is this device's only.
            if local {
                self.drop_pending(!remove, key);
            } else {
                change.effects.push(self.record_opposite(!remove, key, item, now));
            }
        } else {
            // The same state the send landed in, asked for again after
            // toggling away and back: the row already matches it and
            // the server now holds it, so nothing more is sent and any
            // opposite record left over is stale.
            self.drop_pending(!remove, key);
        }
        change
    }

    /// A feedback send failed. A transient failure keeps the pending
    /// record for the next sync opportunity; a refusal the server will
    /// not take on retry rolls the local change back: a refused addition
    /// goes, and the pin it pushed out by the cap comes back in its
    /// place (its own pending removal cancelled, and re-sent as an
    /// addition when the server no longer holds it); a refused removal
    /// puts the pin back where it sat. The cap is kept: restoring into
    /// a full row trims the tail locally, as a merge over the cap does.
    ///
    /// `desired`, when the user toggled against the send meanwhile, is
    /// final here too and is never discarded with the failure. Opposite
    /// to the failed send, it is recorded as a pending operation with
    /// its target and handed back to send (a refused addition still
    /// puts back the pin it pushed out). The same state as the failed
    /// send, asked for again after toggling away and back, is a later
    /// operation of the user's that this failure must not consume: the
    /// row is kept as asked and the operation stays recorded pending,
    /// with no effect handed back, so a refusal is not retried on the
    /// spot and a transient failure waits for the next sync opportunity.
    pub fn send_failed(&mut self, remove: bool, key: &str, refused: bool, desired: Option<DesiredPin>, now: u64) -> PinChange {
        let mut change = PinChange::default();
        let Some(desired) = desired else {
            if !refused {
                return change;
            }
            let op = self.pending_ops.iter().find(|op| op.remove == remove && op.key == key).cloned();
            self.drop_pending(remove, key);
            match (remove, op) {
                (false, Some(op)) => {
                    self.pins.retain(|p| p.key != key);
                    change.rolled_back = true;
                    if let Some(evicted) = op.evicted {
                        self.restore_evicted(evicted, op.evicted_index, now, &mut change);
                    }
                }
                (true, Some(op)) => match op.pin {
                    Some(pin) if !self.is_pinned(key) => {
                        let at = op.index.unwrap_or(self.pins.len()).min(MAX_PINS - 1).min(self.pins.len());
                        self.pins.insert(at, pin);
                        self.pins.truncate(MAX_PINS);
                        change.rolled_back = true;
                    }
                    Some(_) => change.rolled_back = true,
                    None => {}
                },
                _ => {}
            }
            return change;
        };
        let answered = self.pending_ops.iter().find(|op| op.remove == remove && op.key == key).cloned();
        let item = self.desired_item(key, &desired, answered.as_ref());
        let local = self.desired_is_local(key, &desired, item.as_ref());
        self.enforce_desired_row(key, &desired, item.as_ref());
        if desired.pinned == remove {
            // Opposite of the failed send: the failed direction's record
            // goes and the opposite is recorded with its target and
            // handed back to send, refusal and transient failure alike.
            self.drop_pending(remove, key);
            if local {
                self.drop_pending(!remove, key);
            } else {
                change.effects.push(self.record_opposite(!remove, key, item, now));
            }
            if refused && !remove {
                // The addition was refused: the pin it pushed out comes
                // back even though the user had already undone it.
                let evicted = desired
                    .evicted
                    .clone()
                    .map(|pin| (pin, desired.evicted_index))
                    .or_else(|| answered.and_then(|op| op.evicted.map(|pin| (pin, op.evicted_index))));
                if let Some((evicted, at)) = evicted
                    && self.restore_evicted(evicted, at, now, &mut change)
                {
                    change.rolled_back = true;
                }
            }
        } else {
            // The same state again, from a later operation: keep the row
            // as asked and the operation recorded, and hand nothing back
            // to send now.
            self.drop_pending(!remove, key);
            if local {
                self.drop_pending(remove, key);
            } else if self.pending(remove, key) {
                if let Some(op) = self.pending_ops.iter_mut().find(|op| op.remove == remove && op.key == key)
                    && op.pin.is_none()
                {
                    op.pin = item;
                }
            } else {
                let mut item = item;
                if let Some(pin) = &mut item {
                    pin.sync = SyncClass::Sync;
                }
                self.record_pending(PendingOp::new(remove, key.to_owned(), item, now));
            }
        }
        change
    }

    /// Pending operations that can be sent now, oldest first, given which
    /// keys have a token in hand. Local-only pins never appear here.
    pub fn sendable(&self, has_token: impl Fn(&str, bool) -> bool) -> Vec<PendingOp> {
        let mut ops: Vec<PendingOp> = self
            .pending_ops
            .iter()
            .filter(|op| has_token(&op.key, op.remove))
            .cloned()
            .collect();
        ops.sort_by_key(|op| op.at);
        ops
    }
}

/// One item as a home or library answer showed it: pinned, or explicitly
/// unpinned with its toggle present. Items without a toggle are not
/// observations at all and are not passed in.
#[derive(Clone, Debug)]
pub struct Observed {
    pub item: PinItem,
    pub pinned: bool,
}

impl PinStore {
    /// Merge one answer's observations. `stale_keys`: keys a pin operation
    /// changed after this answer was asked for; they are left out of the
    /// merge. Returns whether anything changed (and so wants saving).
    pub fn merge_observed(&mut self, observed: &[Observed], stale_keys: &std::collections::HashSet<String>, now: u64) -> bool {
        let before = self.clone();
        let pinned: Vec<&Observed> = observed.iter().filter(|o| o.pinned && !stale_keys.contains(&o.item.key)).collect();
        let unpinned: Vec<&Observed> = observed.iter().filter(|o| !o.pinned && !stale_keys.contains(&o.item.key)).collect();
        if pinned.is_empty() && unpinned.is_empty() {
            return false;
        }
        // Explicitly unpinned: the baseline drops the key whatever the
        // local row holds (absent, trimmed by an earlier merge, local-only,
        // or an unsent addition still to send). Sync and unknown pins go;
        // local-only pins and unsent additions stay, pending included. A
        // tombstone seen unpinned has landed.
        for o in &unpinned {
            let key = &o.item.key;
            self.baseline_remove(key);
            if self.pending(true, key) {
                self.drop_pending(true, key);
                continue;
            }
            if self.pending(false, key) {
                continue;
            }
            if let Some(at) = self.pins.iter().position(|p| &p.key == key)
                && self.pins[at].sync != SyncClass::Local
            {
                self.pins.remove(at);
            }
        }
        // Pinned: taken in (or reclassified) unless a tombstone hides it.
        // Observed order first, then the pins already here in stored order;
        // past the cap the tail is trimmed locally only, with no removal
        // recorded or sent.
        let mut merged: Vec<PinItem> = Vec::new();
        for o in &pinned {
            let key = &o.item.key;
            // The server positively holds it, tombstone or not: the
            // baseline says so. A tombstone still stops the pin showing
            // or being reclassified until its removal lands.
            self.baseline_add(key);
            if self.pending(true, key) {
                continue;
            }
            if self.pending(false, key) {
                self.drop_pending(false, key);
            }
            if merged.iter().any(|p: &PinItem| &p.key == key) {
                continue;
            }
            let mut item = match self.pins.iter().find(|p| &p.key == key) {
                Some(existing) => existing.clone(),
                None => {
                    let mut item = o.item.clone();
                    if item.pinned_at == 0 {
                        item.pinned_at = now;
                    }
                    item
                }
            };
            item.sync = SyncClass::Sync;
            if merged.len() < MAX_PINS {
                merged.push(item);
            }
        }
        for pin in &self.pins {
            if merged.len() >= MAX_PINS {
                break;
            }
            if !merged.iter().any(|p| p.key == pin.key) {
                merged.push(pin.clone());
            }
        }
        self.pins = merged;
        *self != before
    }
}

/// The tile row: pins first, then candidates in order, deduplicated, at most
/// [`MAX_TILES`] song tiles (the dice tile follows in the UI).
pub fn tile_cards(pins: &[PinItem], candidates: &[Card]) -> Vec<Card> {
    let mut out: Vec<Card> = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for pin in pins {
        if seen.insert(pin.key.clone()) {
            out.push(pin.to_card());
            if out.len() >= MAX_TILES {
                return out;
            }
        }
    }
    for card in candidates {
        if seen.insert(card_key(card)) {
            out.push(card.clone());
            if out.len() >= MAX_TILES {
                return out;
            }
        }
    }
    out
}

/// Pick the dice tile's song: a random tile song that is not the one
/// playing, unless it is the only candidate. `roll` is a random index source
/// (taken modulo the candidate count).
pub fn dice_pick<'a>(tiles: &'a [Card], playing_id: Option<&str>, roll: usize) -> Option<&'a Track> {
    let songs: Vec<&Track> = tiles
        .iter()
        .filter_map(|c| match &c.target {
            Target::Song(t) => Some(t),
            _ => None,
        })
        .collect();
    if songs.is_empty() {
        return None;
    }
    let others: Vec<&Track> = songs.iter().copied().filter(|t| Some(t.id.as_str()) != playing_id).collect();
    let pool = if others.is_empty() { &songs } else { &others };
    Some(pool[roll % pool.len()])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pin(key: &str, class: SyncClass, at: u64) -> PinItem {
        PinItem {
            key: key.to_owned(),
            kind: PinKind::Song,
            video_id: Some(key.trim_start_matches("v:").to_owned()),
            browse_id: None,
            title: key.to_owned(),
            artist: String::new(),
            thumb: None,
            pinned_at: at,
            sync: class,
        }
    }

    fn store(pins: Vec<PinItem>) -> PinStore {
        PinStore { pins, ..Default::default() }
    }

    fn observed(key: &str, pinned: bool) -> Observed {
        Observed { item: pin(key, SyncClass::Sync, 0), pinned }
    }

    fn keys(store: &PinStore) -> Vec<&str> {
        store.pins.iter().map(|p| p.key.as_str()).collect()
    }

    #[test]
    fn dedup_keys_match_the_mobile_app() {
        let song = Target::Song(Track { id: "abc".into(), ..Default::default() });
        assert_eq!(dedup_key(&song, "T"), "v:abc");
        assert_eq!(dedup_key(&Target::Album("MPRE".into()), "T"), "b:MPRE:T");
        assert_eq!(dedup_key(&Target::Playlist("PL".into()), "T"), "b:PL:T");
        assert_eq!(storage_key("signed-out"), "ytm_quick_access_pins_v1_signed-out");
    }

    #[test]
    fn store_round_trips_and_legacy_arrays_are_unknown() {
        let mut s = store(vec![pin("v:a", SyncClass::Local, 3)]);
        s.baseline = Some(vec!["v:b".into()]);
        s.pending_ops.push(PendingOp::new(true, "v:c".into(), None, 4));
        let (back, corrupt) = PinStore::parse(Some(&s.to_json().unwrap()));
        assert!(!corrupt);
        assert_eq!(back, s);
        let legacy = serde_json::to_string(&vec![pin("v:a", SyncClass::Sync, 1)]).unwrap();
        let (back, corrupt) = PinStore::parse(Some(&legacy));
        assert!(!corrupt);
        assert_eq!(back.pins[0].sync, SyncClass::Unknown);
        assert_eq!(back.baseline, None);
        let (back, corrupt) = PinStore::parse(Some("{not json"));
        assert!(corrupt);
        assert!(back.pins.is_empty() && back.pending_ops.is_empty());
        let (back, corrupt) = PinStore::parse(None);
        assert!(!corrupt && back.pins.is_empty());
    }

    #[test]
    fn absence_never_removes_or_reclassifies() {
        let mut s = store(vec![pin("v:a", SyncClass::Sync, 1), pin("v:b", SyncClass::Local, 2)]);
        s.baseline = Some(vec!["v:a".into()]);
        let before = s.clone();
        assert!(!s.merge_observed(&[], &Default::default(), 10));
        assert_eq!(s, before);
        // An answer about other items leaves these alone, baseline included.
        assert!(s.merge_observed(&[observed("v:z", true)], &Default::default(), 10));
        assert_eq!(keys(&s), ["v:z", "v:a", "v:b"]);
        assert_eq!(s.baseline.as_deref(), Some(["v:a".to_owned(), "v:z".to_owned()].as_slice()));
    }

    #[test]
    fn observed_pinned_is_taken_in_first_and_reclassifies_without_sending() {
        let mut s = store(vec![pin("v:a", SyncClass::Local, 5), pin("v:b", SyncClass::Unknown, 6)]);
        assert!(s.merge_observed(&[observed("v:b", true), observed("v:c", true)], &Default::default(), 10));
        assert_eq!(keys(&s), ["v:b", "v:c", "v:a"]);
        assert_eq!(s.pins[0].sync, SyncClass::Sync);
        assert_eq!(s.pins[0].pinned_at, 6, "the original pin time is kept");
        assert_eq!(s.pins[1].pinned_at, 10, "first observation time");
        assert!(s.pending_ops.is_empty(), "reclassification sends nothing");
    }

    #[test]
    fn observed_unpinned_drops_sync_and_unknown_but_not_local_or_pending_adds() {
        let mut s = store(vec![
            pin("v:a", SyncClass::Sync, 1),
            pin("v:b", SyncClass::Unknown, 2),
            pin("v:c", SyncClass::Local, 3),
            pin("v:d", SyncClass::Sync, 4),
        ]);
        s.baseline = Some(vec!["v:a".into(), "v:b".into()]);
        s.pending_ops.push(PendingOp::new(false, "v:d".into(), Some(pin("v:d", SyncClass::Sync, 4)), 4));
        assert!(s.merge_observed(
            &[observed("v:a", false), observed("v:b", false), observed("v:c", false), observed("v:d", false)],
            &Default::default(),
            10
        ));
        assert_eq!(keys(&s), ["v:c", "v:d"]);
        assert_eq!(s.baseline.as_deref(), Some([].as_slice()));
        assert_eq!(s.pending_ops.len(), 1, "the unsent addition is still to send");
    }

    #[test]
    fn tombstone_hides_a_still_pinned_item_until_seen_unpinned() {
        let mut s = store(vec![pin("v:a", SyncClass::Sync, 1)]);
        s.baseline = Some(vec!["v:a".into()]);
        let change = s.remove("v:a", false, 10);
        assert!(change.effects.is_empty(), "no token in hand: nothing sent yet");
        assert!(s.pins.is_empty() && s.pending(true, "v:a"));
        // The server still lists it pinned: it stays hidden, unreclassified.
        s.merge_observed(&[observed("v:a", true)], &Default::default(), 11);
        assert!(s.pins.is_empty());
        assert!(s.pending(true, "v:a"));
        // Seen unpinned: the removal landed, the tombstone goes.
        s.merge_observed(&[observed("v:a", false)], &Default::default(), 12);
        assert!(!s.pending(true, "v:a"));
        assert!(!s.baseline_contains("v:a"));
    }

    #[test]
    fn pending_add_confirmed_by_observation_is_cleared() {
        let mut s = PinStore::default();
        let change = s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        assert_eq!(change.effects, [PinEffect::SendPin { key: "v:a".into() }]);
        assert!(s.pending(false, "v:a"));
        s.merge_observed(&[observed("v:a", true)], &Default::default(), 2);
        assert!(!s.pending(false, "v:a"));
        assert!(s.baseline_contains("v:a"));
    }

    #[test]
    fn local_pins_never_pend_and_survive_offline_rules() {
        let mut s = PinStore::default();
        let change = s.add(pin("v:a", SyncClass::Local, 1), false, 1);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        let change = s.remove("v:a", true, 2);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        // After a local removal, a fresh pinned observation revives it as sync.
        s.merge_observed(&[observed("v:a", true)], &Default::default(), 3);
        assert_eq!(keys(&s), ["v:a"]);
        assert_eq!(s.pins[0].sync, SyncClass::Sync);
        // But a stale answer (asked before the removal) does not.
        let mut s = PinStore::default();
        s.merge_observed(&[observed("v:a", true)], &["v:a".to_owned()].into_iter().collect(), 3);
        assert!(s.pins.is_empty());
    }

    #[test]
    fn readd_over_tombstone_follows_baseline_and_token() {
        // Baseline holds it and a token is in hand: already pinned server-side.
        let mut s = store(vec![pin("v:a", SyncClass::Sync, 1)]);
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", false, 2);
        let change = s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        assert_eq!(keys(&s), ["v:a"]);
        // Not in the baseline: the pin is sent.
        let mut s = store(vec![pin("v:a", SyncClass::Sync, 1)]);
        s.remove("v:a", true, 2);
        let change = s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        assert_eq!(change.effects, [PinEffect::SendPin { key: "v:a".into() }]);
        assert!(!s.pending(true, "v:a") && s.pending(false, "v:a"));
        // No token: local-only, tombstone cancelled, nothing sent.
        let mut s = store(vec![pin("v:a", SyncClass::Sync, 1)]);
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", false, 2);
        let change = s.add(pin("v:a", SyncClass::Local, 3), false, 3);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        assert_eq!(s.pins[0].sync, SyncClass::Local);
    }

    #[test]
    fn cap_evicts_oldest_with_class_rules() {
        let mut s = PinStore::default();
        for i in 0..MAX_PINS {
            s.add(pin(&format!("v:{i}"), SyncClass::Local, i as u64 + 1), false, i as u64 + 1);
        }
        let change = s.add(pin("v:new", SyncClass::Local, 99), false, 99);
        assert_eq!(change.evicted.as_deref(), Some("v:0"));
        assert_eq!(s.pins.len(), MAX_PINS);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty(), "a local eviction sends nothing");

        // A sync pin in the baseline is unpinned on the server too.
        let mut s = store((0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Sync, i as u64 + 1)).collect());
        s.baseline = Some(vec!["v:0".into()]);
        let change = s.add(pin("v:new", SyncClass::Local, 99), false, 99);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:0".into() }]);
        assert!(s.pending(true, "v:0"));

        // A sync pin only pending: its pending addition is cancelled.
        let mut s = store((0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Sync, i as u64 + 1)).collect());
        s.pending_ops.push(PendingOp::new(false, "v:0".into(), Some(pin("v:0", SyncClass::Sync, 1)), 1));
        let change = s.add(pin("v:new", SyncClass::Local, 99), false, 99);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());

        // An unknown pin is only dropped locally, even with a token around.
        let mut s = store((0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Unknown, i as u64 + 1)).collect());
        let change = s.add(pin("v:new", SyncClass::Local, 99), false, 99);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
    }

    #[test]
    fn merge_over_cap_trims_without_recording_removals() {
        let mut s = store((0..MAX_PINS).map(|i| pin(&format!("v:l{i}"), SyncClass::Local, i as u64 + 1)).collect());
        let obs: Vec<Observed> = (0..3).map(|i| observed(&format!("v:s{i}"), true)).collect();
        s.merge_observed(&obs, &Default::default(), 50);
        assert_eq!(s.pins.len(), MAX_PINS);
        assert_eq!(keys(&s)[..3], ["v:s0", "v:s1", "v:s2"]);
        assert!(s.pending_ops.is_empty(), "trimming is not an eviction: nothing is sent");
    }

    #[test]
    fn unknown_removal_sends_only_with_a_token() {
        let mut s = store(vec![pin("v:a", SyncClass::Unknown, 1)]);
        let change = s.remove("v:a", false, 2);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        let mut s = store(vec![pin("v:a", SyncClass::Unknown, 1)]);
        let change = s.remove("v:a", true, 2);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert!(s.pending(true, "v:a"));
    }

    #[test]
    fn send_outcomes_move_baseline_and_pending_only_when_accepted() {
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        assert!(!s.send_failed(false, "v:a", false, None, 2).rolled_back, "transient: kept for retry");
        assert!(s.pending(false, "v:a") && !s.baseline_contains("v:a"));
        s.send_accepted(false, "v:a", None, 2);
        assert!(!s.pending(false, "v:a") && s.baseline_contains("v:a"));
        s.remove("v:a", true, 3);
        assert!(s.baseline_contains("v:a"), "still confirmed until the removal lands");
        s.send_accepted(true, "v:a", None, 4);
        assert!(!s.pending(true, "v:a") && !s.baseline_contains("v:a"));
        // A refused addition rolls the pin back.
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        assert!(s.send_failed(false, "v:a", true, None, 2).rolled_back);
        assert!(s.pins.is_empty() && s.pending_ops.is_empty());
    }

    #[test]
    fn tiles_fill_pins_then_candidates_to_26_without_duplicates() {
        let pins = vec![pin("v:p", SyncClass::Local, 1)];
        let card = |id: &str| Card {
            title: id.to_owned(),
            subtitle: String::new(),
            thumbs: Vec::new(),
            target: Target::Song(Track { id: id.to_owned(), ..Default::default() }),
            round: false,
            links: Vec::new(),
            album: None,
        };
        let mut candidates: Vec<Card> = (0..40).map(|i| card(&format!("c{i}"))).collect();
        candidates.insert(0, card("p"));
        let tiles = tile_cards(&pins, &candidates);
        assert_eq!(tiles.len(), MAX_TILES);
        assert_eq!(card_key(&tiles[0]), "v:p");
        assert_eq!(tiles.iter().filter(|c| card_key(c) == "v:p").count(), 1);
        // Short supply: no blank tiles are invented.
        assert_eq!(tile_cards(&pins, &[card("x")]).len(), 2);
        assert!(tile_cards(&[], &[]).is_empty());
    }

    #[test]
    fn dice_avoids_the_playing_song_unless_alone() {
        let card = |id: &str| Card {
            title: id.to_owned(),
            subtitle: String::new(),
            thumbs: Vec::new(),
            target: Target::Song(Track { id: id.to_owned(), ..Default::default() }),
            round: false,
            links: Vec::new(),
            album: None,
        };
        let tiles = vec![card("a"), card("b")];
        for roll in 0..8 {
            assert_eq!(dice_pick(&tiles, Some("a"), roll).unwrap().id, "b");
        }
        assert_eq!(dice_pick(&tiles[..1], Some("a"), 0).unwrap().id, "a");
        assert!(dice_pick(&[], None, 0).is_none());
    }
}

#[cfg(test)]
mod revise_tests {
    use super::*;

    fn pin(key: &str, class: SyncClass, at: u64) -> PinItem {
        PinItem {
            key: key.to_owned(),
            kind: PinKind::Song,
            video_id: Some(key.trim_start_matches("v:").to_owned()),
            browse_id: None,
            title: key.to_owned(),
            artist: String::new(),
            thumb: None,
            pinned_at: at,
            sync: class,
        }
    }

    fn keys(store: &PinStore) -> Vec<&str> {
        store.pins.iter().map(|p| p.key.as_str()).collect()
    }

    #[test]
    fn only_a_pin_token_makes_a_new_pin_sync() {
        // An unpin token alone cannot send the addition: local, no pending.
        assert_eq!(add_sync_class(true), SyncClass::Sync);
        assert_eq!(add_sync_class(false), SyncClass::Local);
        let mut s = PinStore::default();
        let class = add_sync_class(false);
        let change = s.add(pin("v:a", class, 1), false, 1);
        assert!(change.effects.is_empty());
        assert!(s.pending_ops.is_empty(), "a local pin records no pending operation");
        assert_eq!(s.pins[0].sync, SyncClass::Local);
    }

    #[test]
    fn removing_a_pending_addition_the_server_holds_keeps_only_the_tombstone() {
        // Baseline confirms the server holds it, and an addition is still
        // pending: removing drops the addition and records the removal.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.pending_ops.push(PendingOp::new(false, "v:a".into(), Some(pin("v:a", SyncClass::Sync, 1)), 1));
        let change = s.remove("v:a", true, 2);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert_eq!(s.pending_ops.len(), 1, "one pending operation per key");
        assert!(s.pending(true, "v:a") && !s.pending(false, "v:a"));
        // Without the baseline the two simply cancel.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.pending_ops.push(PendingOp::new(false, "v:a".into(), Some(pin("v:a", SyncClass::Sync, 1)), 1));
        let change = s.remove("v:a", true, 2);
        assert!(change.effects.is_empty());
        assert!(s.pending_ops.is_empty());
    }

    #[test]
    fn tombstone_readd_then_remove_keeps_one_pending_operation() {
        // Baseline: remove (tombstone), re-add (nothing sent), remove again
        // (tombstone stands, still one record).
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", false, 2);
        assert!(s.pending(true, "v:a"));
        let change = s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        let change = s.remove("v:a", true, 4);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert_eq!(s.pending_ops.len(), 1);
        assert!(s.pending(true, "v:a"));
        // No baseline: remove, re-add (pending addition), remove (cancels).
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.remove("v:a", true, 2);
        s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        assert!(s.pending(false, "v:a") && !s.pending(true, "v:a"));
        s.remove("v:a", true, 4);
        assert!(s.pending_ops.is_empty(), "the unsent addition and the removal cancel");
    }

    #[test]
    fn a_stored_store_with_both_directions_is_normalized_to_one() {
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.pending_ops.push(PendingOp::new(false, "v:a".into(), Some(pin("v:a", SyncClass::Sync, 1)), 1));
        s.pending_ops.push(PendingOp::new(true, "v:a".into(), Some(pin("v:a", SyncClass::Sync, 1)), 2));
        let (back, corrupt) = PinStore::parse(Some(&s.to_json().unwrap()));
        assert!(!corrupt);
        assert_eq!(back.pending_ops.len(), 1);
        assert!(back.pending(true, "v:a"), "the server holds it: the removal stands");
        // No baseline: they cancel.
        s.baseline = None;
        let (back, _) = PinStore::parse(Some(&s.to_json().unwrap()));
        assert!(back.pending_ops.is_empty());
    }

    #[test]
    fn a_refused_addition_restores_the_pin_it_pushed_out() {
        let mut s = PinStore {
            pins: (0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Sync, i as u64 + 1)).collect(),
            ..Default::default()
        };
        s.baseline = Some(vec!["v:0".into()]);
        let change = s.add(pin("v:new", SyncClass::Sync, 99), true, 99);
        assert_eq!(change.evicted.as_deref(), Some("v:0"));
        assert!(s.pending(true, "v:0") && s.pending(false, "v:new"));
        let change = s.send_failed(false, "v:new", true, None, 100);
        assert!(change.rolled_back);
        assert_eq!(keys(&s)[0], "v:0", "the pushed-out pin is back where it sat");
        assert!(!s.is_pinned("v:new"));
        assert!(s.pending_ops.is_empty(), "its pending removal is cancelled with the rollback");
        // When the pushed-out pin's removal was already accepted, the
        // rollback records its re-addition so it is sent again.
        let mut s = PinStore {
            pins: (0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Sync, i as u64 + 1)).collect(),
            ..Default::default()
        };
        s.baseline = Some(vec!["v:0".into()]);
        s.add(pin("v:new", SyncClass::Sync, 99), true, 99);
        s.send_accepted(true, "v:0", None, 100);
        let change = s.send_failed(false, "v:new", true, None, 100);
        assert!(change.rolled_back);
        assert_eq!(change.effects, [PinEffect::SendPin { key: "v:0".into() }]);
        assert!(s.pending(false, "v:0"));
    }

    #[test]
    fn a_refused_removal_restores_position_and_keeps_the_cap() {
        let mut s = PinStore {
            pins: vec![pin("v:a", SyncClass::Sync, 1), pin("v:b", SyncClass::Sync, 2), pin("v:c", SyncClass::Sync, 3)],
            ..Default::default()
        };
        s.baseline = Some(vec!["v:b".into()]);
        s.remove("v:b", true, 4);
        assert_eq!(keys(&s), ["v:a", "v:c"]);
        let change = s.send_failed(true, "v:b", true, None, 5);
        assert!(change.rolled_back);
        assert_eq!(keys(&s), ["v:a", "v:b", "v:c"], "back where it sat, not at the end");
        // Into a full row: the cap is kept and the tail is trimmed.
        let mut s = PinStore {
            pins: (0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Sync, i as u64 + 1)).collect(),
            ..Default::default()
        };
        s.baseline = Some(vec!["v:0".into()]);
        s.remove("v:0", true, 50);
        s.add(pin("v:new", SyncClass::Local, 51), false, 51);
        assert_eq!(s.pins.len(), MAX_PINS);
        let change = s.send_failed(true, "v:0", true, None, 52);
        assert!(change.rolled_back);
        assert_eq!(s.pins.len(), MAX_PINS);
        assert_eq!(keys(&s)[0], "v:0");
        assert!(!s.is_pinned("v:new"), "the tail is trimmed, as a merge over the cap trims");
    }
}

#[cfg(test)]
mod reaudit_tests {
    use super::*;

    fn pin(key: &str, class: SyncClass, at: u64) -> PinItem {
        PinItem {
            key: key.to_owned(),
            kind: PinKind::Song,
            video_id: Some(key.trim_start_matches("v:").to_owned()),
            browse_id: None,
            title: key.to_owned(),
            artist: String::new(),
            thumb: None,
            pinned_at: at,
            sync: class,
        }
    }

    fn observed(key: &str, pinned: bool) -> Observed {
        Observed { item: pin(key, SyncClass::Sync, 0), pinned }
    }

    #[test]
    fn observed_unpinned_drops_the_baseline_whatever_the_local_row_holds() {
        // Absent (never taken in, or trimmed by an earlier merge): the
        // baseline still drops it.
        let mut s = PinStore { baseline: Some(vec!["v:a".into(), "v:b".into()]), ..Default::default() };
        assert!(s.merge_observed(&[observed("v:a", false)], &Default::default(), 10));
        assert_eq!(s.baseline.as_deref(), Some(["v:b".to_owned()].as_slice()));
        // Local-only: the pin stays, the baseline drops.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Local, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        assert!(s.merge_observed(&[observed("v:a", false)], &Default::default(), 10));
        assert!(s.is_pinned("v:a"), "a local pin is outside the merge");
        assert!(!s.baseline_contains("v:a"));
        // An unsent addition: pin and pending stay, the baseline drops.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.pending_ops.push(PendingOp::new(false, "v:a".into(), Some(pin("v:a", SyncClass::Sync, 1)), 1));
        assert!(s.merge_observed(&[observed("v:a", false)], &Default::default(), 10));
        assert!(s.is_pinned("v:a") && s.pending(false, "v:a"), "the unsent addition is still to send");
        assert!(!s.baseline_contains("v:a"));
    }

    #[test]
    fn a_tombstone_seen_pinned_joins_the_baseline_but_stays_hidden() {
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.remove("v:a", true, 2);
        assert!(s.pending(true, "v:a") && !s.baseline_contains("v:a"));
        s.merge_observed(&[observed("v:a", true)], &Default::default(), 3);
        assert!(s.baseline_contains("v:a"), "the server positively holds it");
        assert!(s.pins.is_empty(), "the tombstone still stops it showing");
        assert!(s.pending(true, "v:a"), "and the removal is still to land");
    }

    #[test]
    fn an_accepted_addition_after_a_removal_records_the_tombstone() {
        // Addition sent, then removed before it landed: removing cancelled
        // the pending addition (the baseline did not confirm it), so the
        // acceptance itself must record the removal for the last
        // operation to win.
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        s.remove("v:a", true, 2);
        assert!(s.pins.is_empty() && s.pending_ops.is_empty());
        let change = s.send_accepted(false, "v:a", Some(DesiredPin::new(false, Some(pin("v:a", SyncClass::Sync, 1)))), 3);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert!(s.pending(true, "v:a"), "the tombstone is recorded");
        assert!(s.baseline_contains("v:a"), "the addition did land on the server");
        assert!(s.pins.is_empty());
        // Without a toggle meanwhile (a merge trimmed it from the row),
        // the landing addition records no removal.
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        s.pins.clear();
        let change = s.send_accepted(false, "v:a", None, 3);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        assert!(s.baseline_contains("v:a"));
    }

    #[test]
    fn an_accepted_removal_after_a_readd_records_the_addition() {
        // Removal sent, then re-added before it landed: re-adding over the
        // tombstone sent nothing (the baseline confirmed the server held
        // it), so the acceptance records the addition again.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", true, 2);
        let change = s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        let change = s.send_accepted(true, "v:a", Some(DesiredPin::new(true, Some(pin("v:a", SyncClass::Sync, 3)))), 4);
        assert_eq!(change.effects, [PinEffect::SendPin { key: "v:a".into() }]);
        assert!(s.pending(false, "v:a"), "the re-addition is recorded");
        assert!(!s.baseline_contains("v:a"), "the removal did land on the server");
        assert!(s.is_pinned("v:a"));
        // A local-only re-add stays local: nothing is recorded or sent.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", true, 2);
        s.add(pin("v:a", SyncClass::Local, 3), false, 3);
        let change = s.send_accepted(true, "v:a", Some(DesiredPin::new(true, Some(pin("v:a", SyncClass::Local, 3)))), 4);
        assert!(change.effects.is_empty() && s.pending_ops.is_empty());
        assert!(s.is_pinned("v:a"));
    }

    #[test]
    fn an_accepted_eviction_removal_after_a_restore_records_the_addition() {
        // The cap pushed the oldest pin out and its removal was sent; the
        // user put it back before the removal landed.
        let mut s = PinStore {
            pins: (0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Sync, i as u64 + 1)).collect(),
            ..Default::default()
        };
        s.baseline = Some(vec!["v:0".into()]);
        let change = s.add(pin("v:new", SyncClass::Local, 99), false, 99);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:0".into() }]);
        assert!(s.pending(true, "v:0") && !s.is_pinned("v:0"));
        // Restoring it pushes the next oldest out locally.
        s.add(pin("v:0", SyncClass::Sync, 100), true, 100);
        assert!(s.is_pinned("v:0") && s.pending_ops.is_empty());
        let change = s.send_accepted(true, "v:0", Some(DesiredPin::new(true, Some(pin("v:0", SyncClass::Sync, 100)))), 101);
        assert_eq!(change.effects, [PinEffect::SendPin { key: "v:0".into() }]);
        assert!(s.pending(false, "v:0"));
        assert!(!s.baseline_contains("v:0"));
        assert!(s.is_pinned("v:0") && s.pins.len() == MAX_PINS);
    }

    #[test]
    fn acceptance_keeps_an_opposite_pending_record_and_hands_it_back() {
        // Baseline confirmed, addition pending and sent, then removed: the
        // removal left a tombstone. The addition landing must not drop it.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.pending_ops.push(PendingOp::new(false, "v:a".into(), Some(pin("v:a", SyncClass::Sync, 1)), 1));
        s.remove("v:a", true, 2);
        assert!(s.pending(true, "v:a") && !s.pending(false, "v:a"));
        let change = s.send_accepted(false, "v:a", Some(DesiredPin::new(false, Some(pin("v:a", SyncClass::Sync, 1)))), 3);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert!(s.pending(true, "v:a"), "the tombstone stands");
        // No baseline, removal sent, then re-added: the re-addition left a
        // pending addition the removal landing must not drop.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.remove("v:a", true, 2);
        s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        assert!(s.pending(false, "v:a") && !s.pending(true, "v:a"));
        let change = s.send_accepted(true, "v:a", Some(DesiredPin::new(true, Some(pin("v:a", SyncClass::Sync, 3)))), 4);
        assert_eq!(change.effects, [PinEffect::SendPin { key: "v:a".into() }]);
        assert!(s.pending(false, "v:a"), "the pending addition stands");
        assert!(s.is_pinned("v:a"));
    }
}

#[cfg(test)]
mod rereaudit_tests {
    use super::*;

    fn pin(key: &str, class: SyncClass, at: u64) -> PinItem {
        PinItem {
            key: key.to_owned(),
            kind: PinKind::Song,
            video_id: Some(key.trim_start_matches("v:").to_owned()),
            browse_id: None,
            title: key.to_owned(),
            artist: String::new(),
            thumb: None,
            pinned_at: at,
            sync: class,
        }
    }

    fn observed(key: &str, pinned: bool) -> Observed {
        Observed { item: pin(key, SyncClass::Sync, 0), pinned }
    }

    fn desired(pinned: bool, key: &str, at: u64) -> DesiredPin {
        DesiredPin::new(pinned, Some(pin(key, SyncClass::Sync, at)))
    }

    fn pending_op<'a>(s: &'a PinStore, remove: bool, key: &str) -> &'a PendingOp {
        s.pending_ops.iter().find(|op| op.remove == remove && op.key == key).unwrap()
    }

    #[test]
    fn a_tombstone_recorded_at_acceptance_carries_its_target() {
        // Addition sent, then removed before it landed: removing dropped
        // the pending addition, the only copy of the pin. The tombstone
        // the acceptance records must still carry the pin, or the UI has
        // no target to send the removal to.
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        s.remove("v:a", true, 2);
        assert!(s.pending_ops.is_empty());
        let change = s.send_accepted(false, "v:a", Some(desired(false, "v:a", 1)), 3);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert_eq!(pending_op(&s, true, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
        assert_eq!(s.sendable(|_, _| true).len(), 1, "the tombstone is a send target");
        // The same by cap eviction: the oldest pin's addition is still on
        // its way when a new pin pushes it out.
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        for i in 1..MAX_PINS {
            s.add(pin(&format!("v:{i}"), SyncClass::Local, i as u64 + 1), false, i as u64 + 1);
        }
        let change = s.add(pin("v:new", SyncClass::Local, 99), false, 99);
        assert_eq!(change.evicted.as_deref(), Some("v:a"));
        assert!(!s.is_pinned("v:a") && s.pending_ops.is_empty(), "its pending addition was dropped");
        let change = s.send_accepted(false, "v:a", Some(desired(false, "v:a", 1)), 100);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert_eq!(pending_op(&s, true, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
        assert_eq!(s.sendable(|_, _| true).len(), 1);
    }

    #[test]
    fn acceptance_enforces_the_desired_state_over_a_merge() {
        // Addition sent, removed meanwhile, then an observation of the
        // landed addition revives the pin in the row. The acceptance
        // must still take it away and record the tombstone.
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        s.remove("v:a", true, 2);
        s.merge_observed(&[observed("v:a", true)], &Default::default(), 3);
        assert!(s.is_pinned("v:a"), "the merge revived it");
        let change = s.send_accepted(false, "v:a", Some(desired(false, "v:a", 1)), 4);
        assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert!(!s.is_pinned("v:a"), "the last state asked for wins over the merge");
        assert_eq!(pending_op(&s, true, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
        // Removal sent, re-added meanwhile, then a merge over the cap
        // trims the re-added pin from the row. The acceptance must put
        // it back and record the addition.
        let mut s = PinStore {
            pins: std::iter::once(pin("v:a", SyncClass::Sync, 1))
                .chain((1..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Local, i as u64 + 1)))
                .collect(),
            ..Default::default()
        };
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", true, 10);
        s.add(pin("v:a", SyncClass::Sync, 11), true, 11);
        assert!(s.is_pinned("v:a") && s.pending_ops.is_empty());
        let obs: Vec<Observed> = (0..MAX_PINS).map(|i| observed(&format!("v:o{i}"), true)).collect();
        s.merge_observed(&obs, &Default::default(), 12);
        assert!(!s.is_pinned("v:a"), "the merge trimmed it past the cap");
        let change = s.send_accepted(true, "v:a", Some(desired(true, "v:a", 11)), 13);
        assert_eq!(change.effects, [PinEffect::SendPin { key: "v:a".into() }]);
        assert!(s.is_pinned("v:a"), "the last state asked for is restored");
        assert_eq!(s.pins.len(), MAX_PINS, "the cap is kept");
        assert_eq!(pending_op(&s, false, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
    }

    #[test]
    fn a_failed_send_keeps_the_opposite_desired_state() {
        // Addition sent, removed meanwhile, then the addition fails,
        // transiently or by refusal: the removal is recorded with its
        // target and handed back, not discarded with the failure.
        for refused in [false, true] {
            let mut s = PinStore::default();
            s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
            s.remove("v:a", true, 2);
            assert!(s.pending_ops.is_empty());
            let change = s.send_failed(false, "v:a", refused, Some(desired(false, "v:a", 1)), 3);
            assert_eq!(change.effects, [PinEffect::SendUnpin { key: "v:a".into() }], "refused={refused}");
            assert!(!s.is_pinned("v:a"));
            assert_eq!(pending_op(&s, true, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
            assert_eq!(s.sendable(|_, _| true).len(), 1);
        }
        // Removal sent, re-added meanwhile, then the removal fails: the
        // addition is recorded with its target and handed back.
        for refused in [false, true] {
            let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
            s.baseline = Some(vec!["v:a".into()]);
            s.remove("v:a", true, 2);
            s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
            assert!(s.pending_ops.is_empty());
            let change = s.send_failed(true, "v:a", refused, Some(desired(true, "v:a", 3)), 4);
            assert_eq!(change.effects, [PinEffect::SendPin { key: "v:a".into() }], "refused={refused}");
            assert!(s.is_pinned("v:a"));
            assert_eq!(pending_op(&s, false, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
        }
    }

    #[test]
    fn a_failed_send_does_not_consume_a_later_same_direction_operation() {
        // Removal sent, re-added, removed again: only the second
        // removal's tombstone is recorded. The first removal being
        // refused must not restore the pin over it or drop it; it stays
        // pending, unsent for now.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", true, 2);
        s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        s.remove("v:a", true, 4);
        assert!(s.pending(true, "v:a") && !s.is_pinned("v:a"));
        let change = s.send_failed(true, "v:a", true, Some(desired(false, "v:a", 3)), 5);
        assert!(!change.rolled_back && change.effects.is_empty(), "not consumed, not retried on the spot");
        assert!(!s.is_pinned("v:a"), "the second removal stands");
        assert_eq!(pending_op(&s, true, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
        assert!(s.baseline_contains("v:a"), "the server still holds it until the removal lands");
        // Addition sent, removed, re-added: the re-addition's pending
        // record is the later operation. The first addition being
        // refused must not roll the pin back over it.
        let mut s = PinStore::default();
        s.add(pin("v:a", SyncClass::Sync, 1), true, 1);
        s.remove("v:a", true, 2);
        s.add(pin("v:a", SyncClass::Sync, 3), true, 3);
        assert!(s.pending(false, "v:a") && s.is_pinned("v:a"));
        let change = s.send_failed(false, "v:a", true, Some(desired(true, "v:a", 3)), 4);
        assert!(!change.rolled_back && change.effects.is_empty());
        assert!(s.is_pinned("v:a"), "the re-addition stands");
        assert_eq!(pending_op(&s, false, "v:a").pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
    }

    #[test]
    fn a_refused_addition_undone_meanwhile_restores_the_pin_it_pushed_out() {
        // The addition pushed the oldest pin out and was then undone
        // before it answered; its refusal still puts the pushed-out pin
        // back, from the copy kept with the desired state.
        let mut s = PinStore {
            pins: (0..MAX_PINS).map(|i| pin(&format!("v:{i}"), SyncClass::Sync, i as u64 + 1)).collect(),
            ..Default::default()
        };
        s.baseline = Some(vec!["v:0".into()]);
        s.add(pin("v:new", SyncClass::Sync, 99), true, 99);
        assert!(!s.is_pinned("v:0") && s.pending(true, "v:0"));
        s.remove("v:new", true, 100);
        let mut want = desired(false, "v:new", 99);
        want.evicted = Some(pin("v:0", SyncClass::Sync, 1));
        want.evicted_index = Some(0);
        let change = s.send_failed(false, "v:new", true, Some(want), 101);
        assert!(change.rolled_back);
        assert!(s.is_pinned("v:0") && !s.is_pinned("v:new"));
        assert!(s.pending(true, "v:new"), "the removal is recorded with its target");
        assert!(!s.pending(true, "v:0"), "its pending removal is cancelled with the rollback");
    }

    #[test]
    fn clearing_pending_ops_empties_the_store() {
        // The signed-out store's rule, at the store level: every record
        // goes, pins and baseline stay.
        let mut s = PinStore { pins: vec![pin("v:a", SyncClass::Sync, 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.pending_ops.push(PendingOp::new(true, "v:a".into(), Some(pin("v:a", SyncClass::Sync, 1)), 2));
        s.pending_ops.push(PendingOp::new(false, "v:b".into(), Some(pin("v:b", SyncClass::Sync, 2)), 3));
        assert!(s.clear_pending_ops());
        assert!(s.pending_ops.is_empty() && s.is_pinned("v:a") && s.baseline_contains("v:a"));
        assert!(!s.clear_pending_ops(), "already empty");
    }
}

#[cfg(test)]
mod rereaudit_restart_tests {
    use super::*;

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
    fn a_desired_state_survives_a_restart_as_a_pending_operation() {
        // Addition sent, removed meanwhile, then the app restarts before
        // the answer: the stored desired state loads back and becomes
        // the tombstone, target included, instead of the removal being
        // lost to the next pinned observation.
        let mut s = PinStore::default();
        s.add(pin("v:a", 1), true, 1);
        s.remove("v:a", true, 2);
        s.set_desired("v:a", DesiredPin::new(false, Some(pin("v:a", 1))));
        let (mut back, corrupt) = PinStore::parse(Some(&s.to_json().unwrap()));
        assert!(!corrupt);
        assert_eq!(back.desired_ops.len(), 1);
        let effects = back.apply_desired_ops(3);
        assert_eq!(effects, [PinEffect::SendUnpin { key: "v:a".into() }]);
        assert!(back.desired_ops.is_empty() && !back.is_pinned("v:a"));
        let op = back.pending_ops.iter().find(|op| op.remove && op.key == "v:a").unwrap();
        assert_eq!(op.pin.as_ref().map(|p| p.key.as_str()), Some("v:a"));
        // Removal sent, re-added meanwhile, restart: the addition is
        // recorded pending and the pin stays.
        let mut s = PinStore { pins: vec![pin("v:a", 1)], ..Default::default() };
        s.baseline = Some(vec!["v:a".into()]);
        s.remove("v:a", true, 2);
        s.add(pin("v:a", 3), true, 3);
        s.set_desired("v:a", DesiredPin::new(true, Some(pin("v:a", 3))));
        let (mut back, _) = PinStore::parse(Some(&s.to_json().unwrap()));
        let effects = back.apply_desired_ops(4);
        assert_eq!(effects, [PinEffect::SendPin { key: "v:a".into() }]);
        assert!(back.is_pinned("v:a") && back.pending(false, "v:a"));
    }
}
