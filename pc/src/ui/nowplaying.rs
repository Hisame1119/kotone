//! Now-playing overlay: big art + synced lyrics / up next, over the full-strength
//! animated background. The lyrics themselves are drawn by `karaoke` (a port of the
//! better-lyrics renderer); this adds their toolbar and the plain-text fallback.

use std::time::{Duration, Instant};

use egui::{Color32, Rect, Sense, Ui, Vec2, pos2, vec2};

use super::widgets::{self, icon_button, menu_divider, named, text_at};
use super::{Action, App, NpTab, Sleep, karaoke};
use crate::lyrics::{Lyrics, Sync, SyncKind};
use crate::shader::Params;
use crate::theme::{self, icon};

/// A video's glow: its colours now, where they're easing to, and its picture.
pub(super) struct Glow {
    current: Vec<[f32; 3]>,
    target: Vec<[f32; 3]>,
    tex: egui::TextureHandle,
}

/// Now playing's layer (`layers` rank 3). The Desktop player bar keeps its
/// own layer just above it while it's up; the Compact chrome stays below it.
pub fn layer() -> egui::LayerId {
    super::layers::now_playing()
}

/// Target rect, corner radius, and texture pixel size recorded by Now playing's cover
/// so `cover.hero_transition` can fly the thumbnail smoothly between the bar and Now playing.
fn set_hero_target(ctx: &egui::Context, rect: Rect, radius: f32, px: u32) {
    ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-art-hero-rect"), (rect, radius, px)));
}

fn hero_target(ctx: &egui::Context) -> Option<(Rect, f32, u32)> {
    ctx.data(|d| d.get_temp::<(Rect, f32, u32)>(egui::Id::unique("np-art-hero-rect")))
}

/// Where the title sits, recorded by the integrated and Compact bodies so
/// a display switch can fly it with the artwork (#18).
fn set_title_rect(ctx: &egui::Context, rect: Rect) {
    ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-title-rect"), rect));
}

fn title_rect(ctx: &egui::Context) -> Option<Rect> {
    ctx.data(|d| d.get_temp::<Rect>(egui::Id::unique("np-title-rect")))
}

/// Where Now Playing's artwork and title sat last frame, tagged with the
/// conditions they belong to. Recorded fresh each frame the body draws
/// them; a classic body records no title, and a stage that draws no
/// artwork (Compact lyrics/drawer) records nothing, so stale rects from
/// another track, tab, or display mode can never be flown.
/// The conditions a recorded rect belongs to: same track, same display
/// mode (integrated vs classic), same tabs.
#[derive(Clone, PartialEq)]
struct TierTag {
    track_id: String,
    integrated: bool,
    np_tab: NpTab,
    compact_np_tab: NpTab,
}

#[derive(Clone)]
struct TierAnchors {
    art: Rect,
    radius: f32,
    title: Option<Rect>,
    tag: TierTag,
}

/// An artwork/title flight across a display switch (#18). `from_*` is
/// where the current leg started, `cur_*` where the flying elements are
/// now (so reversing mid-flight starts from there, not from the body's
/// rect), and `mid_*` the shown structure's place at the switch point,
/// where the second leg begins.
#[derive(Clone)]
struct TierFlight {
    from_art: Rect,
    from_radius: f32,
    from_title: Option<Rect>,
    cur_art: Rect,
    cur_radius: f32,
    cur_title: Option<Rect>,
    mid_art: Option<Rect>,
    mid_radius: f32,
    mid_title: Option<Rect>,
    leg_start: f32,
    tag: TierTag,
}

impl TierTag {
    fn new(app: &App, track_id: String) -> Self {
        Self {
            track_id,
            integrated: app.look().now_playing.integrated_controls,
            np_tab: app.np_tab,
            compact_np_tab: app.compact_np_tab,
        }
    }
}

/// How far along its leg a flight is: the source leg ends at the switch
/// point, the destination leg at the landing. A leg that starts at
/// `leg_start` (a flip, or a reversal) is at 0 there, so the flying
/// rect is exactly its starting rect and never jumps.
fn tier_flight_leg(leg_start: f32, progress: f32, source: bool) -> f32 {
    let end = if source { super::TIER_SWITCH } else { 1.0 };
    if end <= leg_start {
        return if progress >= end { 1.0 } else { 0.0 };
    }
    ((progress - leg_start) / (end - leg_start)).clamp(0.0, 1.0)
}

fn tier_flight_rect(from: Rect, to: Rect, leg_start: f32, progress: f32, source: bool) -> Rect {
    super::tier_lerp_rect(from, to, tier_flight_leg(leg_start, progress, source))
}

/// The display just flipped: start the artwork/title flight from where
/// they sit in the source display, or, reversing mid-flight, from where
/// the flight itself currently is. Called before the destination body
/// draws, so the recorded anchors are still the source's. Anything whose
/// track, display mode, or tab no longer matches is dropped instead of
/// flown.
pub(super) fn capture_tier_flip(app: &App, ctx: &egui::Context, new_progress: f32, was_transitioning: bool) {
    let track_id = app.current().map(|t| t.id.clone());
    let valid_now = app.np_open && app.shown_video().is_none();
    if was_transitioning {
        if let Some(mut flight) = ctx.data(|d| d.get_temp::<TierFlight>(egui::Id::unique("np-tier-flight")))
            && valid_now
            && let Some(id) = &track_id
            && flight.tag == TierTag::new(app, id.clone())
        {
            flight.from_art = flight.cur_art;
            flight.from_radius = flight.cur_radius;
            flight.from_title = flight.cur_title;
            flight.mid_art = None;
            flight.mid_title = None;
            flight.leg_start = new_progress;
            ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-tier-flight"), flight));
            return;
        }
        ctx.data_mut(|d| d.remove::<TierFlight>(egui::Id::unique("np-tier-flight")));
        return;
    }
    let anchors = ctx.data(|d| d.get_temp::<TierAnchors>(egui::Id::unique("np-tier-anchors")));
    if valid_now
        && let Some(id) = track_id
        && let Some(a) = anchors
        && a.tag == TierTag::new(app, id.clone())
    {
        let flight = TierFlight {
            from_art: a.art,
            from_radius: a.radius,
            from_title: a.title,
            cur_art: a.art,
            cur_radius: a.radius,
            cur_title: a.title,
            mid_art: None,
            mid_radius: a.radius,
            mid_title: None,
            leg_start: new_progress,
            tag: TierTag::new(app, id),
        };
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-tier-flight"), flight));
    } else {
        ctx.data_mut(|d| d.remove::<TierFlight>(egui::Id::unique("np-tier-flight")));
    }
}

/// Current downward-swipe dismiss progress (`0.0` = open, `1.0` = dismissed) so `mod.rs`
/// can reveal the underlying page and mini player bar in real time as the user drags down.
pub fn swipe_dismiss_progress(ctx: &egui::Context, screen_h: f32) -> f32 {
    super::np_gesture::dismiss_progress(ctx, screen_h)
}

/// Draw a PageView-style 3-card horizontal artwork carousel (`prev`, `current`, `next`)
/// matching Kotone mobile's `_buildSwipeableArtworkCarousel` (`scale = 1 - 0.08*delta`,
/// `opacity = 1 - 0.35*delta`), with smooth pause scale (`0.94`).
#[allow(clippy::too_many_arguments)]
fn paint_artwork_carousel(
    app: &mut App,
    ui: &mut Ui,
    clip_rect: Rect,
    art: Rect,
    radius: f32,
    px: u32,
    now: f64,
    track: &crate::model::Track,
    art_dx: f32,
    hero_active: bool,
    cursor_swipe: bool,
    controls_alpha: f32,
    scope_key: &'static str,
) -> Option<egui::Id> {
    if hero_active {
        return None;
    }
    let look = app.look();
    let cs = &look.cover;
    let cr = egui::CornerRadius::same(radius.min(255.0) as u8);
    let page_stride = art.width() + 24.0;
    let prev_track = (art_dx > 1.0).then(|| super::np_gesture::adjacent_track(app, super::np_gesture::TrackDir::Previous)).flatten();
    let next_track = (art_dx < -1.0).then(|| super::np_gesture::adjacent_track(app, super::np_gesture::TrackDir::Next)).flatten();
    let pause_scale = egui::lerp(0.94..=1.0, theme::anim_bool(ui.ctx(), (scope_key, "play-scale"), app.playing() || app.buffering, 0.24));

    let mut art_ui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique(scope_key)).max_rect(clip_rect));
    art_ui.set_clip_rect(clip_rect.intersect(ui.clip_rect()));

    // Paint adjacent prev/next covers when dragging horizontally.
    for (slot_offset, adj) in [(-page_stride, prev_track), (page_stride, next_track)] {
        let Some(adj_track) = adj else { continue };
        let cx = art.center().x + art_dx + slot_offset;
        let delta = ((cx - art.center().x).abs() / page_stride).clamp(0.0, 1.0);
        let scale = 1.0 - 0.08 * delta;
        let opacity = (1.0 - 0.35 * delta).clamp(0.0, 1.0);
        let card = Rect::from_center_size(pos2(cx, art.center().y), art.size() * scale);
        if !card.intersects(clip_rect) {
            continue;
        }
        let r = radius * scale;
        if cs.shadow > 0.0 {
            widgets::soft_shadow(&art_ui, card, r.min(255.0), cs.shadow_blur, cs.shadow.min(1.0) * opacity);
        }
        widgets::paint_cover_px(&art_ui, card, &adj_track.thumbs, r, opacity, px);
    }

    // Current track cover with carousel depth + pause scale.
    let delta = (art_dx.abs() / page_stride).clamp(0.0, 1.0);
    let scale = (1.0 - 0.08 * delta) * if art_dx.abs() < 1.0 { pause_scale } else { 1.0 };
    let opacity = (1.0 - 0.35 * delta).clamp(0.0, 1.0);
    let shifted_art = Rect::from_center_size(pos2(art.center().x + art_dx, art.center().y), art.size() * scale);
    let r = radius * scale;
    let cur_cr = egui::CornerRadius::same(r.min(255.0) as u8);
    if cs.shadow > 0.0 {
        if cs.shadow_offset != 0.0 {
            widgets::soft_shadow_placed(&art_ui, shifted_art.translate(vec2(0.0, cs.shadow_offset)), r.min(255.0), cs.shadow_blur, cs.shadow.min(1.0) * opacity);
        } else {
            widgets::soft_shadow(&art_ui, shifted_art, r.min(255.0), cs.shadow_blur, cs.shadow.min(1.0) * opacity);
        }
    }
    widgets::paint_cover_px(&art_ui, shifted_art, &track.thumbs, r, opacity, px);
    if let Some((tex, shown)) = cover_clip(app, art_ui.ctx(), track, px, now) {
        egui::Image::from_texture(&tex).corner_radius(cur_cr).tint(Color32::WHITE.gamma_multiply(shown * opacity)).paint_at(&art_ui, shifted_art);
    }
    if let Some([from, to]) = cs.overlay_gradient {
        super::shell::picture_wash(art_ui.painter(), shifted_art, cur_cr, r, shifted_art.y_range(), from * opacity, to * opacity);
    }
    let cover_sense = if cursor_swipe { Sense::click_and_drag() } else { Sense::click() };
    let cover_resp = named(art_ui.interact(art, art_ui.scope_id().with(("carousel-cover", &track.id)), cover_sense), if app.playing() { crate::tr!("ui-pause") } else { crate::tr!("ui-play") })
        .on_hover_cursor(egui::CursorIcon::PointingHand);
    let ch = theme::anim_bool(art_ui.ctx(), (scope_key, "cover-h", &track.id), cover_resp.hovered() && art_dx.abs() < 1.0 && controls_alpha > 0.2, 0.16);
    if ch > 0.0 {
        art_ui.painter().rect_filled(shifted_art, cr, theme::shade(cs.hover_dim * ch));
        art_ui.painter().circle_filled(shifted_art.center(), 30.0, theme::shade(0.55 * ch));
        widgets::icon_at(&art_ui, shifted_art.center(), if app.playing() || app.buffering { icon::PAUSE } else { icon::PLAY }, 28.0, theme::with_alpha(Color32::WHITE, ch));
    }
    if cover_resp.clicked() && (!cursor_swipe || ui.input(|i| !i.pointer.any_released())) {
        app.actions.push(Action::TogglePlay);
    }
    if cover_resp.hovered() {
        app.volume_wheel.pointed(art, None);
    }
    Some(cover_resp.id)
}

// ------------------------------------------------------------------ unified NP transition state

#[derive(Clone, Copy, Debug, PartialEq)]
enum NpTransPhase {
    Closed,
    DraggingOpen,
    DraggingClose,
    Animating { from: f32, to: f32, start_t: f64, dur: f64 },
    Open,
}

#[derive(Clone, Copy, Debug)]
struct NpTransitionState {
    progress: f32,
    phase: NpTransPhase,
    last_want_open: bool,
}

impl Default for NpTransitionState {
    fn default() -> Self {
        Self { progress: 0.0, phase: NpTransPhase::Closed, last_want_open: false }
    }
}

fn np_trans_id() -> egui::Id {
    egui::Id::unique("np-transition-state")
}

/// Peek current `(progress, is_animating_or_dragging)` without advancing phase.
pub(super) fn peek_transition(ctx: &egui::Context) -> (f32, bool) {
    let st = ctx.data(|d| d.get_temp::<NpTransitionState>(np_trans_id())).unwrap_or_default();
    let busy = matches!(st.phase, NpTransPhase::DraggingOpen | NpTransPhase::DraggingClose | NpTransPhase::Animating { .. });
    (st.progress, busy)
}

/// Drive Now Playing open progress (`0.0..=1.0`) directly during a mini-bar upward swipe.
pub(super) fn set_drag_open_progress(ctx: &egui::Context, p: f32) {
    let p = p.clamp(0.0, 1.0);
    ctx.data_mut(|d| {
        let st = d.get_temp_mut_or_default::<NpTransitionState>(np_trans_id());
        st.progress = p;
        st.phase = NpTransPhase::DraggingOpen;
    });
    ctx.request_repaint_after(std::time::Duration::from_millis(16));
}

/// Hand off from a finger-tracked drag into a smooth ease-out-cubic completion animation.
pub(super) fn handoff_transition(ctx: &egui::Context, from: f32, to: f32, now: f64) {
    let from = from.clamp(0.0, 1.0);
    let to = to.clamp(0.0, 1.0);
    let rem = (to - from).abs();
    let base_dur: f64 = if to > 0.5 { 0.26 } else { 0.24 };
    let dur = if theme::anim_off() { 0.0 } else { (base_dur * f64::from(rem.clamp(0.15, 1.0))) * f64::from(theme::speed()) };
    ctx.data_mut(|d| {
        let st = d.get_temp_mut_or_default::<NpTransitionState>(np_trans_id());
        st.progress = from;
        st.last_want_open = to > 0.5;
        st.phase = if dur <= 0.001 || rem <= 0.001 {
            st.progress = to;
            if to > 0.5 { NpTransPhase::Open } else { NpTransPhase::Closed }
        } else {
            NpTransPhase::Animating { from, to, start_t: now, dur }
        };
    });
    ctx.request_repaint_after(std::time::Duration::from_millis(16));
}

/// Advance and return `(progress, is_moving)` for Now Playing open/close transitions.
pub(super) fn transition_progress(ctx: &egui::Context, want_open: bool, dur_secs: f32, now: f64) -> (f32, bool) {
    let mut st = ctx.data(|d| d.get_temp::<NpTransitionState>(np_trans_id())).unwrap_or_default();
    let dragging_close = super::np_gesture::is_dragging_close(ctx);
    if dragging_close {
        let dismiss = super::np_gesture::dismiss_progress(ctx, ctx.content_rect().height().max(360.0));
        st.progress = (1.0 - dismiss).clamp(0.0, 1.0);
        st.phase = NpTransPhase::DraggingClose;
        st.last_want_open = want_open;
    } else if st.phase == NpTransPhase::DraggingOpen {
        // Driven by `compact_mini_bar` via `set_drag_open_progress` until release calls `handoff_transition`.
    } else {
        if st.phase == NpTransPhase::DraggingClose {
            // Dragging close ended without closing (sprung back to open).
            st.phase = if want_open { NpTransPhase::Open } else { NpTransPhase::Closed };
            st.progress = if want_open { 1.0 } else { 0.0 };
        }
        let target = if want_open { 1.0 } else { 0.0 };
        if want_open != st.last_want_open
            || (matches!(st.phase, NpTransPhase::Closed) && want_open)
            || (matches!(st.phase, NpTransPhase::Open) && !want_open)
        {
            st.last_want_open = want_open;
            let rem = (target - st.progress).abs();
            let base = f64::from(dur_secs.max(0.24));
            let dur = if theme::anim_off() { 0.0 } else { base * f64::from(rem.clamp(0.15, 1.0)) * f64::from(theme::speed()) };
            if dur <= 0.001 || rem <= 0.001 {
                st.progress = target;
                st.phase = if want_open { NpTransPhase::Open } else { NpTransPhase::Closed };
            } else {
                st.phase = NpTransPhase::Animating { from: st.progress, to: target, start_t: now, dur };
            }
        }
        if let NpTransPhase::Animating { from, to, start_t, dur } = st.phase {
            let p = if dur <= 0.001 { 1.0 } else { ((now - start_t) / dur).clamp(0.0, 1.0) as f32 };
            let eased = 1.0 - (1.0 - p).powi(3); // easeOutCubic matching Kotone mobile
            st.progress = egui::lerp(from..=to, eased);
            if p >= 1.0 {
                st.progress = to;
                st.phase = if to > 0.5 { NpTransPhase::Open } else { NpTransPhase::Closed };
            }
        }
    }
    let moving = matches!(st.phase, NpTransPhase::DraggingOpen | NpTransPhase::DraggingClose | NpTransPhase::Animating { .. });
    ctx.data_mut(|d| d.insert_temp(np_trans_id(), st));
    if moving {
        ctx.request_repaint_after(std::time::Duration::from_millis(16));
    }
    (st.progress, moving)
}

// ------------------------------------------------------------------ title roll (marquee, #33)

/// Whether the title should roll: starts when it overflows the view by
/// more than 4pt, stops when it fits with 4pt to spare, and keeps its
/// state in between so the boundary never flickers.
fn marquee_rolling(title_w: f32, view_w: f32, was_rolling: bool) -> bool {
    if title_w > view_w + 4.0 {
        true
    } else if title_w <= view_w - 4.0 {
        false
    } else {
        was_rolling
    }
}

/// Roll offset at `elapsed` seconds since the roll (re)started: 1.2s
/// stopped at the head, then 28pt/s, repeating every title width plus
/// the 48pt gap. `speed` is the animation-speed factor
/// (`theme::anim_speed()`: 1.0 at the default setting, so the roll runs
/// at the written 28pt/s; the theme's transition fraction
/// `theme::speed()` must not be folded in here).
fn marquee_offset(elapsed: f64, title_w: f32, speed: f32) -> f32 {
    if elapsed < 1.2 || title_w <= 0.0 {
        return 0.0;
    }
    let cycle = title_w + 48.0;
    (((elapsed - 1.2) * 28.0 * f64::from(speed.max(0.01))) % f64::from(cycle)) as f32
}

/// Height reserved for the title row: one line only while the title
/// actually rolls at the display width it is judged against (overflow
/// past the 4pt start margin); a title that merely overflows within
/// the margin wraps, so it reserves the wrapped height. Animation off
/// always reserves the wrapped height.
fn title_reserve_h(title_w: f32, view_w: f32, single_h: f32, wrapped_h: f32, anim_off: bool) -> f32 {
    if !anim_off && title_w > view_w + 4.0 { single_h } else { wrapped_h }
}

/// Height reserved when the same title row is drawn at two widths (the
/// integrated player's active width and its wider/narrower idle width):
/// the larger of the two judgements, each with the wrapped height
/// measured at its own width. Judging only the active width let a title
/// that fits (or rolls) there wrap to two lines at the idle width and
/// spill out of the one-line reservation; judging both keeps the
/// reserved height invariant across idle, as the layout requires.
fn title_reserve_h_both_widths(title_w: f32, active_w: f32, idle_w: f32, single_h: f32, wrapped_active_h: f32, wrapped_idle_h: f32, anim_off: bool) -> f32 {
    title_reserve_h(title_w, active_w, single_h, wrapped_active_h, anim_off).max(title_reserve_h(title_w, idle_w, single_h, wrapped_idle_h, anim_off))
}

/// How the title row paints at the width it is actually drawn at.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum TitlePaintMode {
    /// Fits: one static line.
    Static,
    /// Overflows past the start margin (or is kept rolling by the
    /// hysteresis): one rolling line.
    Roll,
    /// Overflows only within the 4pt start margin and the reservation
    /// holds the wrapped height: the caller wraps it.
    Wrap,
}

/// The paint decision must agree with the reservation: a margin
/// overflow wraps only when the wrapped height was reserved. When the
/// reservation is one line (the title rolls at one endpoint width and
/// fits at the other, so only the width in between is a margin
/// overflow), it keeps rolling through the margin instead of wrapping
/// out of the reservation mid-transition.
fn title_paint_mode(title_w: f32, view_w: f32, was_rolling: bool, wrap_reserved: bool, anim_off: bool) -> TitlePaintMode {
    if anim_off {
        return TitlePaintMode::Wrap;
    }
    if marquee_rolling(title_w, view_w, was_rolling) {
        TitlePaintMode::Roll
    } else if title_w > view_w {
        if wrap_reserved { TitlePaintMode::Wrap } else { TitlePaintMode::Roll }
    } else {
        TitlePaintMode::Static
    }
}

/// Whether a rolling title may ask for the next frame: never while
/// playback is paused or the window is hidden or minimised.
fn marquee_repaint(rolling: bool, playing: bool, hidden: bool) -> bool {
    rolling && playing && !hidden
}

#[derive(Clone, Debug)]
struct MarqueeState {
    track_id: String,
    start: f64,
    /// The title overflows and takes the one-line roll; kept while paused,
    /// as the width hysteresis goes by it.
    rolling: bool,
    /// The roll is advancing: rolling while playback runs.
    moving: bool,
}

/// Paint the main-player title in `rect` as one line, rolling forever
/// when it overflows (#33). Returns false when animation is off or a
/// margin overflow wraps into its reserved height (`wrap_reserved`),
/// so the caller falls back to the wrapped title. The phase survives
/// width/font changes; a song change or a fresh roll restarts at the
/// head stop. While paused the title stands still at its head on the same
/// one line, and resuming restarts at the head stop.
#[allow(clippy::too_many_arguments)]
fn paint_title_roll(ui: &Ui, rect: Rect, title: &str, font: egui::FontId, color: Color32, track_id: &str, now: f64, state_key: &str, playing: bool, hidden: bool, wrap_reserved: bool) -> bool {
    if theme::anim_off() {
        return false;
    }
    let g = ui.painter().layout_no_wrap(title.to_owned(), font, color);
    let title_w = g.size().x;
    let id = egui::Id::unique(state_key);
    let mut st = ui.ctx().data(|d| d.get_temp::<MarqueeState>(id)).unwrap_or(MarqueeState { track_id: track_id.to_owned(), start: now, rolling: false, moving: false });
    if st.track_id != track_id {
        st = MarqueeState { track_id: track_id.to_owned(), start: now, rolling: false, moving: false };
    }
    let mode = title_paint_mode(title_w, rect.width(), st.rolling, wrap_reserved, false);
    let rolling = mode == TitlePaintMode::Roll;
    let moving = rolling && playing;
    if moving && !st.moving {
        st.start = now;
    }
    st.rolling = rolling;
    st.moving = moving;
    ui.ctx().data_mut(|d| d.insert_temp(id, st.clone()));
    if mode == TitlePaintMode::Wrap {
        // Overflowing only within the 4pt start margin and the wrapped
        // height is reserved: a clipped static line would cut the title
        // off, so the caller wraps it instead.
        return false;
    }
    let painter = ui.painter().with_clip_rect(rect.intersect(ui.clip_rect()));
    if moving {
        let off = marquee_offset(now - st.start, title_w, theme::anim_speed());
        painter.galley(pos2(rect.left() - off, rect.top()), g.clone(), color);
        painter.galley(pos2(rect.left() - off + title_w + 48.0, rect.top()), g, color);
        let viewport_hidden = ui.ctx().input(|i| i.viewport().minimized == Some(true) || i.viewport().occluded == Some(true));
        if marquee_repaint(rolling, playing, hidden || viewport_hidden) {
            ui.ctx().request_repaint_after(std::time::Duration::from_millis(16));
        }
    } else {
        painter.galley(rect.min, g, color);
    }
    true
}

// ------------------------------------------------------------------ 3-stage Compact Queue Sheet spring

#[derive(Clone, Copy, Debug)]
struct SheetSpring {
    v: f32,
    vel: f32,
    target: f32,
    dragging: bool,
    start_stage: f32,
    last_t: f64,
}

impl Default for SheetSpring {
    fn default() -> Self {
        Self { v: 0.0, vel: 0.0, target: 0.0, dragging: false, start_stage: 0.0, last_t: 0.0 }
    }
}

fn sheet_spring_id() -> egui::Id {
    egui::Id::unique("cmp-queue-sheet-spring")
}

impl SheetSpring {
    fn step(&mut self, now: f64, anim_off: bool) -> bool {
        if self.dragging {
            self.last_t = now;
            return true;
        }
        let dt = if self.last_t > 0.0 { (now - self.last_t).clamp(0.001, 0.05) as f32 } else { 0.016 };
        self.last_t = now;
        if anim_off {
            self.v = self.target;
            self.vel = 0.0;
            return false;
        }
        // Critically-damped spring matching Flutter `AppMotion.queueSpring` (k=240, d=24, m=0.7).
        let k = 240.0 / 0.7;
        let d = 24.0 / 0.7;
        let sub = 2;
        let h = dt / sub as f32;
        for _ in 0..sub {
            let acc = -k * (self.v - self.target) - d * self.vel;
            self.vel += acc * h;
            self.v = (self.v + self.vel * h).clamp(0.0, 1.0);
        }
        if (self.v - self.target).abs() < 0.002 && self.vel.abs() < 0.01 {
            self.v = self.target;
            self.vel = 0.0;
            false
        } else {
            true
        }
    }
}

/// Map vertical pointer delta `dy` (downward positive) 1:1 onto piecewise `[0.0..0.5..1.0]` sheet progress.
fn apply_sheet_drag_dy(v: f32, dy: f32, peek_top: f32, half_top: f32, full_top: f32) -> f32 {
    let cur_y = if v <= 0.5 {
        egui::lerp(peek_top..=half_top, (v * 2.0).clamp(0.0, 1.0))
    } else {
        egui::lerp(half_top..=full_top, ((v - 0.5) * 2.0).clamp(0.0, 1.0))
    };
    let next_y = (cur_y + dy).clamp(full_top, peek_top);
    if next_y >= half_top {
        let span = (peek_top - half_top).max(1.0);
        0.5 * ((peek_top - next_y) / span).clamp(0.0, 1.0)
    } else {
        let span = (half_top - full_top).max(1.0);
        0.5 + 0.5 * ((half_top - next_y) / span).clamp(0.0, 1.0)
    }
}

/// Snap target stage (`0.0 = Peek`, `0.5 = Half`, `1.0 = Full`) based on start stage and velocity (`±240pt/s`).
fn snap_sheet_stage(v: f32, vel_y: f32, start_stage: f32) -> f32 {
    if start_stage < 0.25 {
        // Started from Peek
        if vel_y < -240.0 {
            if v > 0.62 { 1.0 } else { 0.5 }
        } else if v > 0.76 {
            1.0
        } else if v > 0.18 {
            0.5
        } else {
            0.0
        }
    } else if start_stage > 0.75 {
        // Started from Full
        if vel_y > 240.0 {
            if v < 0.38 { 0.0 } else { 0.5 }
        } else if v < 0.24 {
            0.0
        } else if v < 0.78 {
            0.5
        } else {
            1.0
        }
    } else {
        // Started from Half
        if vel_y < -240.0 || v > 0.72 {
            1.0
        } else if vel_y > 240.0 || v < 0.28 {
            0.0
        } else {
            0.5
        }
    }
}

/// Snap target for the lyrics sheet (#30): Full or Peek only, never Half.
/// A decisive flick (±240pt/s, the queue sheet's threshold) wins over
/// position; otherwise the nearer of Peek/Full wins.
fn snap_lyrics_sheet_stage(v: f32, vel_y: f32) -> f32 {
    if vel_y > 240.0 {
        0.0
    } else if vel_y < -240.0 || v >= 0.5 {
        1.0
    } else {
        0.0
    }
}

/// The snap target for whichever tab the sheet is showing: lyrics snap
/// Peek/Full only, the queue/related stages keep Half.
fn snap_compact_sheet(tab: NpTab, v: f32, vel_y: f32, start_stage: f32) -> f32 {
    if tab == NpTab::Lyrics {
        snap_lyrics_sheet_stage(v, vel_y)
    } else {
        snap_sheet_stage(v, vel_y, start_stage)
    }
}

/// Sheet tint strength (#30): the lyrics sheet is fully transparent
/// (tint, frost, border and scrim all zero, the player backdrop shows
/// through); every other tab is opaque. `opaque_t` is the animated
/// 0..1 blend toward opaque, so switching tabs fades the tint.
fn sheet_tint_alpha(tab: NpTab, opaque_t: f32, open_blend: f32, content_fade: f32) -> f32 {
    if tab == NpTab::Lyrics {
        // Transparent from the first frame of opening (Half included)
        // and all the way back down while closing: the blend only ever
        // brings the tint back for the other tabs.
        return 0.0;
    }
    opaque_t.clamp(0.0, 1.0) * open_blend.clamp(0.0, 1.0) * content_fade.clamp(0.0, 1.0)
}

/// One-shot queue-history reset (#30), held on `App` so every explicit
/// entry (tab row, quick row, lyrics toggle) can discard
/// it, not only the ones that happen to hold a context. Armed only once
/// a history-reset expansion (peek tap / peek drag / up-swipe) has its
/// snap decided at Half or above; consumed once by the Compact queue
/// draw, and discarded on a song change, an explicit open, or closing.
#[derive(Clone, Debug, Default)]
pub(super) struct CompactQueueReset {
    armed: Option<String>,
}

impl CompactQueueReset {
    pub(super) fn arm(&mut self, track_id: &str) {
        self.armed = Some(track_id.to_owned());
    }

    pub(super) fn clear(&mut self) {
        self.armed = None;
    }

    /// Consume the reset. Returns true exactly once, for the track it
    /// was armed on; a different track discards it.
    fn take(&mut self, track_id: &str) -> bool {
        self.armed.take().is_some_and(|id| id == track_id)
    }

    /// A song change before consumption discards the flag outright.
    fn discard_other(&mut self, track_id: &str) {
        if self.armed.as_deref().is_some_and(|id| id != track_id) {
            self.armed = None;
        }
    }
}

/// Whether the Compact queue draw may consume the history reset now:
/// only for the queue tab itself, not while the sheet is closing, and
/// only once the expansion is confirmed at Half or above (snap target
/// decided and the panel past its input threshold). Mid-expansion,
/// closing, and snapshot (old-panel) draws never consume it.
fn queue_reset_consume_ready(target: f32, sheet_v: f32, tab: NpTab, closing: bool) -> bool {
    tab == NpTab::UpNext && !closing && target >= 0.5 && sheet_v > 0.22
}

/// The tab the sheet draws: while it is closing, the tab it started
/// closing from, all the way down to Peek, even though the logical tab
/// already reset to Art (or the lyrics OFF already synced). At Peek the
/// logical tab shows again.
fn compact_display_tab(logical: NpTab, closing: Option<NpTab>, sheet_v: f32) -> NpTab {
    if sheet_v > 0.02 { closing.unwrap_or(logical) } else { logical }
}

/// Drop the tab-switch transition and the previous-tab record together:
/// on closing, on a display switch, and when Now Playing closes, so a
/// reopen never replays a stale old panel.
pub(super) fn clear_tab_transition(ctx: &egui::Context) {
    ctx.data_mut(|d| {
        d.remove::<TabTransition>(tab_transition_id());
        d.remove::<(NpTab, String)>(tab_prev_id());
    });
}

/// Whether the Compact queue/lyrics/related sheet is closed, open, or mid-drag.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) enum CompactSheetState {
    #[default]
    Closed,
    Open,
    Dragging,
}

fn compact_sheet_state_from(
    np_open: bool,
    compact_shown: bool,
    compact_dest: bool,
    dragging: bool,
    close_pending: bool,
    open_full_pending: bool,
    target: f32,
) -> CompactSheetState {
    if !np_open || !compact_shown || !compact_dest {
        return CompactSheetState::Closed;
    }
    if dragging {
        return CompactSheetState::Dragging;
    }
    if close_pending {
        return CompactSheetState::Closed;
    }
    if open_full_pending || target > 0.01 {
        return CompactSheetState::Open;
    }
    CompactSheetState::Closed
}

pub(super) fn compact_sheet_state(app: &App, ctx: &egui::Context) -> CompactSheetState {
    let spring = ctx.data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
    compact_sheet_state_from(
        app.np_open,
        app.compact_shown(),
        app.compact_dest(),
        spring.dragging,
        app.compact_sheet_close_pending,
        app.compact_sheet_open_full_pending,
        spring.target,
    )
}

/// Close the Compact sheet to Peek. Closing from lyrics is an explicit
/// lyrics OFF (synced, #24); from any other tab the PC tab is kept. The
/// tab being closed from is remembered for drawing until Peek, so the
/// content does not swap to the queue mid-close.
pub(super) fn close_compact_sheet(app: &mut App, ctx: &egui::Context) {
    app.compact_queue_reset.clear();
    app.compact_sheet_open_full_pending = false;
    clear_tab_transition(ctx);
    if matches!(app.compact_closing_tab, Some(tab) if tab != NpTab::Lyrics) && app.compact_np_tab == NpTab::Lyrics {
        // Already closing the displayed tab toward Peek after a PC-side
        // lyrics ON, with lyrics picked at Peek: finishing that close
        // keeps the lyrics reservation instead of turning lyrics off.
        set_compact_sheet_target(ctx, 0.0);
        return;
    }
    if app.compact_np_tab != NpTab::Art {
        app.compact_closing_tab = Some(app.compact_np_tab);
    }
    if app.compact_np_tab == NpTab::Lyrics {
        app.set_lyrics_explicit(false, false);
    } else {
        app.compact_np_tab = NpTab::Art;
    }
    set_compact_sheet_target(ctx, 0.0);
}

/// The sheet was grabbed back open while closing: the tab it was
/// closing from becomes the logical tab again (lyrics re-syncs ON).
/// This also covers a PC-side lyrics ON closing another tab's sheet:
/// grabbing that sheet back reopens the displayed tab, rather than
/// leaving the logical lyrics tab to surface at Half.
fn restore_closing_tab(app: &mut App) {
    if let Some(tab) = app.compact_closing_tab.take() {
        if tab == NpTab::Lyrics {
            if app.compact_np_tab != NpTab::Lyrics {
                app.set_lyrics_explicit(true, false);
            }
        } else {
            app.compact_np_tab = tab;
        }
    }
}

/// Sheet tab order for the switch animation direction (#31).
fn compact_tab_order(tab: NpTab) -> Option<i32> {
    match tab {
        NpTab::Lyrics => Some(0),
        NpTab::UpNext => Some(1),
        NpTab::Related => Some(2),
        NpTab::Art => None,
    }
}

/// Direction of a tab switch: +1 toward a right-hand tab (the new
/// content enters from the right), -1 toward a left-hand one, 0 when
/// either side is not a sheet tab.
fn tab_switch_dir(from: NpTab, to: NpTab) -> f32 {
    match (compact_tab_order(from), compact_tab_order(to)) {
        (Some(a), Some(b)) if b > a => 1.0,
        (Some(a), Some(b)) if b < a => -1.0,
        _ => 0.0,
    }
}

/// Slide distance for a tab switch: 12% of the sheet width, capped.
fn tab_switch_shift(sheet_w: f32) -> f32 {
    (sheet_w * 0.12).clamp(0.0, 48.0)
}

/// Offsets and alphas at eased progress `t`: the new panel enters from
/// `dir` side, the old one leaves the opposite way and fades.
fn tab_switch_geom(dir: f32, sheet_w: f32, t: f32) -> (f32, f32, f32, f32) {
    let shift = tab_switch_shift(sheet_w);
    let t = t.clamp(0.0, 1.0);
    (dir * shift * (1.0 - t), t, -dir * shift * t, 1.0 - t)
}

/// Re-pressing the selected sheet tab closes the sheet (#32).
fn tab_repress_closes(active: NpTab, pressed: NpTab) -> bool {
    active == pressed && compact_tab_order(pressed).is_some()
}

/// The lyrics panel as it stood when a tab switch started: the old
/// panel is drawn from these frozen values, without taking the lyrics
/// out of `App`, ticking the lyric clock, re-syncing the footer, or
/// starting a fetch.
#[derive(Clone)]
struct LyricsSnapshot {
    /// Frozen lyric time (synced lyrics); `None` for plain/empty.
    t: Option<f64>,
    now: f64,
    playing: bool,
    footer: karaoke::Footer,
    /// The lyrics were still loading when the switch started.
    loading: bool,
    /// The chosen lyrics as they stood, cloned once at switch start so
    /// the old panel never takes `app.lyrics` out; `None` is the
    /// no-lyrics empty state.
    chosen: Option<(String, Lyrics)>,
}

#[derive(Clone)]
struct TabTransition {
    from: NpTab,
    to: NpTab,
    start: f64,
    /// Eased progress already reached when a re-switch interrupted the
    /// previous transition, so the motion continues without a jump.
    phase0: f32,
    track_id: String,
    /// The old panel's saved scroll offset at switch start, handed to
    /// its transition-only scroll area so it neither jumps to the top
    /// nor disturbs the canonical scroll state.
    scroll: f32,
    /// Frozen lyrics values when the old panel is lyrics.
    lyrics: Option<LyricsSnapshot>,
}

fn tab_transition_id() -> egui::Id {
    egui::Id::unique("cmp-tab-transition")
}

fn tab_prev_id() -> egui::Id {
    egui::Id::unique("cmp-tab-prev")
}

fn panel_scroll_id(tab: NpTab) -> egui::Id {
    let n = match tab {
        NpTab::Lyrics => 0u8,
        NpTab::UpNext => 1,
        NpTab::Related => 2,
        NpTab::Art => 3,
    };
    egui::Id::unique(("cmp-panel-scroll", n))
}

/// Record a live Compact panel's scroll offset, for the next tab
/// switch's old-panel snapshot.
fn record_panel_scroll(ctx: &egui::Context, tab: NpTab, offset: f32) {
    ctx.data_mut(|d| d.insert_temp(panel_scroll_id(tab), offset));
}

fn recorded_panel_scroll(ctx: &egui::Context, tab: NpTab) -> f32 {
    ctx.data(|d| d.get_temp::<f32>(panel_scroll_id(tab))).unwrap_or(0.0)
}

/// The live lyrics panel's last drawn values, recorded each frame so a
/// tab switch can freeze the old panel exactly as it stood.
#[derive(Clone)]
struct LyricsLastDrawn {
    track_id: String,
    t: Option<f64>,
    now: f64,
    playing: bool,
    footer: karaoke::Footer,
}

fn lyrics_last_drawn_id() -> egui::Id {
    egui::Id::unique("cmp-lyrics-last-drawn")
}

fn record_lyrics_drawn(ctx: &egui::Context, drawn: LyricsLastDrawn) {
    ctx.data_mut(|d| d.insert_temp(lyrics_last_drawn_id(), drawn));
}

fn lyrics_last_drawn(ctx: &egui::Context, track_id: &str) -> Option<LyricsLastDrawn> {
    let drawn = ctx.data(|d| d.get_temp::<LyricsLastDrawn>(lyrics_last_drawn_id()))?;
    (drawn.track_id == track_id).then_some(drawn)
}

/// Freeze the lyrics panel for a tab switch starting now: the chosen
/// lyrics cloned once, the lyric time and footer exactly as last
/// drawn. Capturing is the only moment that may read live state; the
/// old panel then draws from this alone.
fn capture_lyrics_snapshot(app: &mut App, ctx: &egui::Context, track_id: &str, now: f64) -> LyricsSnapshot {
    let hide_break_only = app.lyric_prefs.style(app.look()).hide_instrumental_only;
    let (loading, chosen) = match app.lyrics.as_ref() {
        None => (true, None),
        Some((id, set)) => {
            let chosen = app
                .lyric_prefs
                .choose(id, set)
                .and_then(|p| set.get(p))
                .or_else(|| app.lyrics_custom.then(|| set.sources.first()).flatten())
                .filter(|l| !hide_break_only || !l.lines.iter().all(|x| x.instrumental))
                .map(|l| (id.clone(), l.clone()));
            (false, chosen)
        }
    };
    match lyrics_last_drawn(ctx, track_id) {
        Some(drawn) => LyricsSnapshot { t: drawn.t, now: drawn.now, playing: drawn.playing, footer: drawn.footer, loading, chosen },
        None => {
            let track_cur = app.current().cloned();
            let footer = footer_snapshot(app, ctx, track_cur.as_ref(), chosen.as_ref().map(|(_, l)| l));
            LyricsSnapshot { t: None, now, playing: app.playing(), footer, loading, chosen }
        }
    }
}

/// Vertical layout of the sheet below its top edge, by how far the
/// Half-to-Full leg has travelled (`full_t`): at Half the 26pt handle
/// band sits above the 36pt tab row with an 8pt gap to the body; at
/// Full the handle band overlaps the top of the 56pt mini player, the
/// tab row follows the mini player directly, and a divider line sits
/// between the tab row and the body. Returns
/// `(handle_offset, body_gap, divider_alpha)`.
fn sheet_below_top_geom(full_t: f32) -> (f32, f32, f32) {
    let t = full_t.clamp(0.0, 1.0);
    (26.0 * (1.0 - t), egui::lerp(8.0..=2.0, t), t)
}

/// Register the sheet's input block and its handle band, returning the
/// handle response. This runs before the full-stage mini player is
/// registered, and the clip covers the handle band as well as the
/// sheet: at Full the band overlaps the top of the 56pt mini player
/// above the sheet's top edge, so registering it afterwards (drag
/// only, clipped to the sheet) both stole the mini player's upper
/// clicks and never delivered a handle click. Registered first with
/// click-and-drag, the mini player's buttons and info part (registered
/// after it) win their own rects, a click elsewhere in the band is the
/// handle's, and a vertical drag from the band (or from a click-only
/// button in it) drags the sheet.
fn interact_sheet_handle(ui: &mut Ui, sheet_r: Rect, handle_r: Rect) -> egui::Response {
    let clip = sheet_r.union(handle_r).intersect(ui.clip_rect());
    let mut sui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("cmp-drw-sheet")).max_rect(clip));
    sui.set_clip_rect(clip);
    // The sheet takes input over its whole rect, transparent lyrics
    // included, so nothing reaches the player behind it (#30). The
    // mini player, tab row and panel register after this and win
    // their own rects.
    let _ = sui.interact(sheet_r, sui.scope_id().with("sh-block"), Sense::click());
    sui.interact(handle_r, sui.scope_id().with("sh-handle"), Sense::click_and_drag()).on_hover_cursor(egui::CursorIcon::PointingHand)
}

/// The three widgets a queue-sheet drag can start on. Each stage draws only
/// some of them: the player (Peek) stage draws the peek bar and returns
/// before the drawer widgets, the drawer (Half/Full) stage draws the morph
/// artwork and the sheet handle and returns before the peek bar, and the
/// lyrics stage draws none of them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum SheetDragWidget {
    PeekBar,
    MorphArt,
    SheetHandle,
}

/// Which of those widgets the current stage will actually interact this
/// frame, so a drag that crosses a stage boundary can tell whether the
/// widget it started on is still there to receive the pointer delta itself.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct SheetStageWidgets {
    peek_bar: bool,
    morph_art: bool,
    sheet_handle: bool,
}

fn sheet_stage_widgets(is_drawer: bool, is_lyrics: bool, hero_active: bool) -> SheetStageWidgets {
    SheetStageWidgets {
        // The peek bar's interact is in the player stage; a drag that
        // started on it keeps the controls awake (idle is suppressed while
        // a widget is being dragged), so stage membership is what decides.
        peek_bar: !is_drawer && !is_lyrics,
        morph_art: is_drawer && !hero_active,
        sheet_handle: is_drawer,
    }
}

impl SheetStageWidgets {
    fn contains(self, widget: SheetDragWidget) -> bool {
        match widget {
            SheetDragWidget::PeekBar => self.peek_bar,
            SheetDragWidget::MorphArt => self.morph_art,
            SheetDragWidget::SheetHandle => self.sheet_handle,
        }
    }
}

/// What a sheet drag in progress should do with this frame's pointer delta.
///
/// egui keeps the dragged widget's id after the widget leaves the screen
/// (a stage boundary crossing), so "the dragged id is one of ours" does not
/// mean its handler will run this frame. The delta must be applied exactly
/// once: by the start widget's own handler while that widget is on screen,
/// and by the supplement in `compact_integrated_body` only while it is not.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum SheetDragFollow {
    /// The start widget is on screen; its handler applies the delta.
    OwnWidget,
    /// The start widget is gone from this stage; apply the delta here.
    Supplement,
    /// The drag was aborted (Escape, which clears egui's dragged id while
    /// the pointer is still down): stop following and settle on a stage.
    Cancelled,
    /// Some other widget owns the drag; do not touch the sheet.
    Ignore,
}

/// What egui currently reports as the dragged widget, classified against
/// the sheet widgets: nothing (released, or aborted with Escape), some
/// other widget, or one of the sheet widgets.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum SheetDragged {
    None,
    Other,
    Sheet(SheetDragWidget),
}

fn sheet_drag_follow(dragged: SheetDragged, widgets: SheetStageWidgets, escape_pressed: bool) -> SheetDragFollow {
    match dragged {
        _ if escape_pressed => SheetDragFollow::Cancelled,
        SheetDragged::None => SheetDragFollow::Cancelled,
        SheetDragged::Other => SheetDragFollow::Ignore,
        SheetDragged::Sheet(widget) if widgets.contains(widget) => SheetDragFollow::OwnWidget,
        SheetDragged::Sheet(_) => SheetDragFollow::Supplement,
    }
}

fn open_compact_sheet_half(ctx: &egui::Context) {
    ctx.data_mut(|d| {
        let s = d.get_temp_mut_or_default::<SheetSpring>(sheet_spring_id());
        s.target = 0.5;
        s.dragging = false;
    });
    ctx.request_repaint_after(std::time::Duration::from_millis(16));
}

fn set_compact_sheet_target(ctx: &egui::Context, target: f32) {
    ctx.data_mut(|d| {
        let s = d.get_temp_mut_or_default::<SheetSpring>(sheet_spring_id());
        s.target = target.clamp(0.0, 1.0);
        s.dragging = false;
    });
    ctx.request_repaint_after(std::time::Duration::from_millis(16));
}

pub fn overlay(app: &mut App, ctx: &egui::Context, now: f64) {
    let look = app.look();
    let open = app.np_open && app.current().is_some();
    let (eff_t, _) = transition_progress(ctx, open, look.app.np_open_secs, now);
    let st_phase = ctx.data(|d| d.get_temp::<NpTransitionState>(np_trans_id())).unwrap_or_default().phase;
    let dragging_close = st_phase == NpTransPhase::DraggingClose;
    if eff_t <= 0.001 && st_phase == NpTransPhase::Closed {
        // Closed: nothing to decode for. It picks up from the music's place when opened.
        // No artwork/title rects survive closing, to be flown stale later.
        ctx.data_mut(|d| {
            d.remove::<TierAnchors>(egui::Id::unique("np-tier-anchors"));
            d.remove::<TierFlight>(egui::Id::unique("np-tier-flight"));
        });
        super::np_gesture::reset(ctx);
        reset_idle_state(ctx);
        // No tab-switch residual or pending history reset survives
        // closing; the sheet tab itself is remembered so a reopen
        // mid-close still draws what was closing, not the queue.
        clear_tab_transition(ctx);
        app.compact_queue_reset.clear();
        if app.compact_np_tab != NpTab::Art {
            app.compact_closing_tab = Some(app.compact_np_tab);
        }
        set_compact_sheet_target(ctx, 0.0);
        app.drop_cover_clip(now);
        if app.video.take().is_some() {
            app.video_frame = None;
            app.glow = None;
            app.restore_art();
        }
        return;
    }
    let screen = ctx.content_rect();
    let hide_bar = look.chrome.hide_bar_in_np;
    let video_only = app.fullscreen && app.video_full;
    let video_only = video_only.then(|| app.shown_video().cloned()).flatten();
    let hero_enabled = look.cover.hero_transition && video_only.is_none() && app.shown_video().is_none();
    let cursor_swipe = look.now_playing.cursor_swipe && video_only.is_none() && app.shown_video().is_none();
    let gesture_ready = eff_t >= 0.999 || dragging_close;
    if !cursor_swipe || !gesture_ready {
        super::np_gesture::reset(ctx);
    }
    let (_swipe_dismiss, art_dx, art_alpha) = if cursor_swipe && gesture_ready {
        super::np_gesture::current_offsets(ctx, screen.height())
    } else {
        (0.0, 0.0, 1.0)
    };
    let hero_active = hero_enabled && eff_t < 0.999;
    let dismiss_mode = !open || dragging_close;
    // Reverse-hero dismiss matches mobile `player_overlay_host.dart`:
    // backdrop fades out cleanly (`overlayFade = (1 - dismiss / 0.45)`) while elements below the
    // drag handle shift gently downward (`28pt`) and the artwork flies back via 2-stage FLIP.
    let dismiss = (1.0 - eff_t).clamp(0.0, 1.0);
    let sheet = if hero_enabled { screen } else { screen.translate(vec2(0.0, screen.height() * dismiss)) };
    let sheet_alpha = if hero_enabled { theme::ease_out((eff_t * 1.5).min(1.0)) } else { 1.0 };
    let content_fade = if hero_enabled {
        if dismiss_mode { (1.0 - dismiss / 0.45).clamp(0.0, 1.0) } else { ((eff_t - 0.18) / 0.82).clamp(0.0, 1.0) }
    } else {
        1.0
    };
    let content_rise = if hero_enabled { 28.0 * dismiss } else { 0.0 };
    let compact_tier = app.compact_dest();
    // The structure on screen (#18): the source display's body fades
    // through to the destination's at the switch point, while the
    // artwork and title fly between their places. The source draws only.
    let shown_compact = app.compact_shown();
    let tier_source = app.tier_transitioning() && shown_compact != compact_tier;
    let tier_alpha = super::tier_fade_through(app.tier_progress());
    // The artwork/title rects are this frame's only: cleared here, set by
    // whichever body draws them below. A body that draws no title
    // (classic) or no artwork (Compact lyrics/drawer stage) leaves them
    // absent, so nothing stale is recorded or flown.
    ctx.data_mut(|d| {
        d.remove::<(Rect, f32, u32)>(egui::Id::unique("np-art-hero-rect"));
        d.remove::<Rect>(egui::Id::unique("np-title-rect"));
    });
    // Its content, where it sits once the sheet is up: full height when fullscreen or when the
    // player bar tucks away, otherwise above the bar — riding the switch
    // between the two heights while the display changes.
    let content_h = if app.fullscreen || hide_bar {
        screen.height()
    } else {
        egui::lerp((screen.height() - app.bar_height())..=screen.height(), app.compact_t())
    };
    let rect = Rect::from_min_size(sheet.min, vec2(sheet.width(), content_h));
    egui::Area::new(layer().id)
        .order(layer().order)
        .fixed_pos(sheet.min)
        // Keep pointer capture alive during downward close-drag (`dragging_close`) while leaving
        // `compact_mini_bar` in control during upward open-drag (`DraggingOpen`).
        .interactable(gesture_ready)
        .show(ctx, |ui| {
            let shown = sheet.intersect(screen);
            ui.set_clip_rect(shown.intersect(ui.clip_rect()));
            if !app.fullscreen && !hero_enabled && eff_t < 1.0 {
                let band = Rect::from_min_max(pos2(sheet.left(), sheet.top() - 28.0), pos2(sheet.right(), sheet.top()));
                super::shell::vgradient(&ui.ctx().layer_painter(ui.layer_id()).with_clip_rect(screen), band, Color32::TRANSPARENT, theme::shade(0.3));
            }
            // Swallow input so the page underneath doesn't react.
            let sheet_id = ui.allocate_rect(shown, Sense::click_and_drag()).id;
            if let Some(video) = &video_only {
                video_fullscreen(app, ui, rect, video, now);
                return;
            }
            // Titlebar window drag strip, split cleanly around `np-handle-rect` so the drag handle
            // pill can live right inside the titlebar band without ever losing drags to window move.
            let top = Rect::from_min_size(rect.min, vec2(rect.width(), super::titlebar::HEIGHT));
            if !app.fullscreen {
                let saved_handle = ctx.data(|d| d.get_temp::<Rect>(egui::Id::unique("np-handle-rect")));
                if let Some(hr) = saved_handle.filter(|r| r.is_positive() && r.intersects(top)) {
                    let left_strip = Rect::from_min_max(top.min, pos2(hr.left().max(top.left()), top.bottom()));
                    let right_strip = Rect::from_min_max(pos2(hr.right().min(top.right()), top.top()), top.max);
                    if left_strip.width() > 4.0 {
                        let _ = super::titlebar::drag_area(ui, left_strip, "now-playing-l");
                    }
                    if right_strip.width() > 4.0 {
                        let _ = super::titlebar::drag_area(ui, right_strip, "now-playing-r");
                    }
                } else {
                    let _ = super::titlebar::drag_area(ui, top, "now-playing");
                }
            } else {
                let strip = ui.interact(top, egui::Id::unique("np-full-top"), Sense::CLICK);
                if strip.double_clicked() {
                    app.set_fullscreen(ctx, false);
                } else if strip.is_pointer_button_down_on() && ui.input(|i| i.pointer.is_decidedly_dragging()) {
                    app.set_fullscreen(ctx, false);
                    ctx.send_viewport_cmd(egui::ViewportCommand::StartDrag);
                }
            }
            let use_compact_np = look.now_playing.integrated_controls
                && app.shown_video().is_none()
                && (shown_compact || portrait_layout(ui.ctx(), rect));
            let integrated = look.now_playing.integrated_controls && app.shown_video().is_none() && !use_compact_np;
            let [pad_x, pad_y] = look.now_playing.fullscreen_padding.filter(|_| app.fullscreen).unwrap_or([32.0, 20.0]);
            let area = if integrated || use_compact_np { rect } else { rect.shrink2(vec2(pad_x, pad_y)) };
            let behind = if integrated || use_compact_np { None } else { behind_panel(app, ui.ctx(), area, now) };
            backdrop(app, ui, sheet, shown, now, behind, sheet_alpha);
            let mut gesture_zones: Option<super::np_gesture::GestureZones> = None;
            if integrated {
                let mut child = ui.new_child(egui::UiBuilder::new().max_rect(area));
                child.multiply_opacity(tier_alpha);
                if tier_source {
                    child.visuals_mut().disabled_alpha = 1.0;
                    child.disable();
                }
                // A display switch discards the Compact tab-switch
                // transition and previous-tab record, so returning to
                // Compact never replays a stale old panel.
                clear_tab_transition(ctx);
                gesture_zones = integrated_body(app, &mut child, now, hero_active, content_fade, content_rise, art_dx, art_alpha, sheet_id);
            } else if use_compact_np {
                let mut child = ui.new_child(egui::UiBuilder::new().max_rect(area));
                child.multiply_opacity(tier_alpha);
                if tier_source {
                    child.visuals_mut().disabled_alpha = 1.0;
                    child.disable();
                }
                gesture_zones = compact_integrated_body(app, &mut child, now, hero_active, content_fade, content_rise, art_dx, art_alpha, sheet_id);
            } else {
                ctx.data_mut(|d| d.remove::<Rect>(egui::Id::unique("np-handle-rect")));
                let mut child = ui.new_child(egui::UiBuilder::new().max_rect(area));
                child.multiply_opacity(content_fade * tier_alpha);
                if tier_source {
                    child.visuals_mut().disabled_alpha = 1.0;
                    child.disable();
                }
                clear_tab_transition(ctx);
                body(app, &mut child, now, hero_active);
            }
            // Exclusive swipe dispatch: when `cursor_swipe` is enabled, `np_gesture` handles
            // both mouse and touch (never calling `bar_swipe`); otherwise keep `bar_swipe`.
            if gesture_ready && !tier_source {
                if cursor_swipe {
                    let mut zones = gesture_zones.unwrap_or(super::np_gesture::GestureZones {
                        sheet_rect: rect,
                        art_rect: Rect::NOTHING,
                        handle_rect: Rect::NOTHING,
                        fullscreen: app.fullscreen,
                        allow_up_drawer: false,
                        excluded: Vec::new(),
                        sheet_id,
                        cover_id: None,
                    });
                    if !compact_tier
                        && let Some((mb_a, mb)) = ctx.data(|d| d.get_temp::<(f32, Rect)>(egui::Id::unique("np-hover-mini-rect")))
                        && mb_a > 0.05
                        && mb.is_positive()
                    {
                        zones.excluded.push(mb);
                    }
                    let out = super::np_gesture::poll(app, ctx, now, &zones);
                    if out.art_clicked {
                        app.actions.push(Action::TogglePlay);
                    }
                    if out.open_drawer_up {
                        if app.compact_np_tab == NpTab::Lyrics {
                            // Lyrics picked at Peek (a PC-side ON
                            // reservation or a display switch): the
                            // up-swipe opens the lyrics sheet to Full,
                            // it does not reset to the queue.
                            app.compact_closing_tab = None;
                            app.compact_queue_reset.clear();
                            app.compact_sheet_close_pending = false;
                            set_compact_sheet_target(ctx, 1.0);
                        } else {
                            app.compact_np_tab = NpTab::UpNext;
                            app.compact_closing_tab = None;
                            app.compact_sheet_close_pending = false;
                            if let Some(t) = app.current() {
                                let id = t.id.clone();
                                app.compact_queue_reset.arm(&id);
                            }
                            open_compact_sheet_half(ctx);
                        }
                    }
                } else {
                    super::bar_swipe::swipe(app, ctx, rect, "now-playing", Some(sheet_id));
                }
            }
        });
    // This frame's artwork/title anchors, tagged for a possible flip.
    // Only while fully open on a still picture; otherwise none, and any
    // flight in progress is invalidated below rather than flown stale.
    let anchors_valid = open && eff_t >= 0.92 && video_only.is_none() && app.shown_video().is_none() && !hero_active;
    if anchors_valid
        && let Some(track) = app.current()
        && let Some((art, radius, _)) = hero_target(ctx)
    {
        let anchors = TierAnchors {
            art,
            radius,
            title: title_rect(ctx),
            tag: TierTag::new(app, track.id.clone()),
        };
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-tier-anchors"), anchors));
    } else {
        ctx.data_mut(|d| d.remove::<TierAnchors>(egui::Id::unique("np-tier-anchors")));
    }
    // Controls-only mini bar (reusing `player_bar_mode(..., BarMode::NpOverlay)`):
    // Desktop Now Playing ONLY; never in settled Compact Now Playing even
    // when pinned. Mid-switch it fades with the PC structure and, while
    // that structure is the source, takes no input; heading back to PC it
    // is called with fade 0 through the Compact source phase so its
    // reveal state is ready to fade in from the switch point.
    // Kept up by the setting, the page's own bar is there instead (#379).
    if app.bar_pinned_in_np() {
        let bar = if compact_tier { (0.0f32, Rect::NOTHING) } else { (1.0, super::shell::floating_bar_rect(app, ctx, super::shell::floating_bar_slot(look, screen))) };
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-hover-mini-rect"), bar));
    } else if (!shown_compact || app.tier_transitioning()) && video_only.is_none() && look.now_playing.integrated_controls && eff_t >= 0.92 && st_phase == NpTransPhase::Open {
        let tier_fade = if shown_compact { 0.0 } else { tier_alpha };
        let (mb_a, mb_rect) = super::shell::np_mini_bar(app, ctx, screen, now, eff_t, tier_fade, !tier_source);
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-hover-mini-rect"), (mb_a, mb_rect)));
    } else {
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-hover-mini-rect"), (0.0f32, Rect::NOTHING)));
    }
    // The artwork and title flying between the two displays' places
    // while the rest of the body fades through (#18). Two legs meeting at
    // the switch point: to the shown structure's current place, then on
    // to the destination's, so the target's jump at the switch does not
    // jump the flight. Reversing mid-flight rebases the leg at the
    // flight's current rect (see `capture_tier_flip`).
    let mut flight_drawn = false;
    if app.tier_transitioning()
        && anchors_valid
        && let Some(track) = app.current().cloned()
        && let Some(mut flight) = ctx.data(|d| d.get_temp::<TierFlight>(egui::Id::unique("np-tier-flight")))
        && flight.tag == TierTag::new(app, track.id.clone())
        && let Some((to_art, to_r, _)) = hero_target(ctx)
    {
        let p = app.tier_progress();
        if tier_source {
            flight.mid_art = Some(to_art);
            flight.mid_radius = to_r;
            flight.mid_title = title_rect(ctx);
        } else if flight.leg_start < super::TIER_SWITCH {
            // Entering the destination leg: start it where the source leg
            // landed, at the switch point.
            if let Some(mid) = flight.mid_art {
                flight.from_art = mid;
                flight.from_radius = flight.mid_radius;
                flight.from_title = flight.mid_title;
            }
            flight.leg_start = super::TIER_SWITCH;
        }
        let leg = tier_flight_leg(flight.leg_start, p, tier_source);
        let cur = tier_flight_rect(flight.from_art, to_art, flight.leg_start, p, tier_source);
        let radius = egui::lerp(flight.from_radius..=to_r, leg);
        // No title flight unless both bodies record a title: classic
        // records none, so no stale integrated title can appear there.
        let title_cur = match (flight.from_title, title_rect(ctx)) {
            (Some(a), Some(b)) => Some(super::tier_lerp_rect(a, b, leg)),
            _ => None,
        };
        flight.cur_art = cur;
        flight.cur_radius = radius;
        flight.cur_title = title_cur;
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("np-tier-flight"), flight));
        // The flying pair's alpha complements the body's fade-through, so
        // where they overlap at either end they sum to one image instead
        // of doubling, and the flight alone carries the middle.
        let fly_alpha = 1.0 - tier_alpha;
        if fly_alpha > 0.02 {
            let fly_layer = super::layers::hero_cover();
            egui::Area::new(fly_layer.id)
                .order(fly_layer.order)
                .fixed_pos(screen.min)
                .interactable(false)
                .show(ctx, |ui| {
                    ui.set_clip_rect(screen);
                    ui.multiply_opacity(fly_alpha);
                    widgets::paint_cover_px(ui, cur, &track.thumbs, radius, 1.0, 256);
                    if let Some(title_cur) = title_cur.filter(|r| r.is_positive()) {
                        let size = (title_cur.height() * 0.82).clamp(12.0, 30.0);
                        let g = widgets::galley_wrapped(ui, &track.title, theme::bold(size), Color32::WHITE, title_cur.width().max(60.0), 2);
                        ui.painter().galley(title_cur.min, g, Color32::WHITE);
                    }
                });
        }
        flight_drawn = true;
    }
    if !flight_drawn {
        // Landed, or invalid (track/mode/tab/video changed, stage without
        // artwork): drop it so it can never fly stale on a later flip.
        ctx.data_mut(|d| d.remove::<TierFlight>(egui::Id::unique("np-tier-flight")));
    }
    // Shared-element hero thumbnail flying between the mini player bar and Now playing.
    // On dismiss (swipe down or close button), uses Kotone mobile's 2-stage FLIP curve:
    // 0..25% descends centered (1.0 -> 0.96 scale), 25..100% shrinks & flies directly into mini art.
    if hero_active
        && let Some(track) = app.current().cloned()
        && let Some((to_rect, to_r, to_px)) = hero_target(ctx)
    {
        let (from_rect, from_r) = super::shell::bar_art_rect(ctx).unwrap_or_else(|| {
            let small = Rect::from_center_size(to_rect.center(), to_rect.size() * 0.45);
            (small, to_r * 0.5)
        });
        let (cur, radius, hero_opacity) = if dismiss_mode {
            let dismiss = (1.0 - eff_t).clamp(0.0, 1.0);
            let center_y = egui::lerp(to_rect.center().y..=from_rect.center().y, dismiss);
            let phase2 = ((dismiss - 0.25) / 0.75).clamp(0.0, 1.0);
            let center_x = egui::lerp(to_rect.center().x..=from_rect.center().x, phase2);
            let side = if dismiss <= 0.25 {
                to_rect.width() * egui::lerp(1.0..=0.96, dismiss / 0.25)
            } else {
                egui::lerp((to_rect.width() * 0.96)..=from_rect.width(), phase2)
            };
            let r = egui::lerp(to_r..=from_r, phase2);
            let op = if dismiss <= 0.88 {
                egui::lerp(1.0..=0.9, dismiss / 0.88)
            } else {
                egui::lerp(0.9..=0.0, ((dismiss - 0.88) / 0.12).clamp(0.0, 1.0))
            };
            (Rect::from_center_size(pos2(center_x, center_y), Vec2::splat(side)), r, op)
        } else {
            let rect_cur = Rect::from_min_max(from_rect.min.lerp(to_rect.min, eff_t), from_rect.max.lerp(to_rect.max, eff_t));
            let r = egui::lerp(from_r..=to_r, eff_t);
            (rect_cur, r, 1.0)
        };
        // Just over now playing, asserted every frame by `layers::apply`.
        let hero_layer = super::layers::hero_cover();
        egui::Area::new(hero_layer.id)
            .order(hero_layer.order)
            .fixed_pos(screen.min)
            .interactable(false)
            .show(ctx, |ui| {
                ui.set_clip_rect(screen);
                let cs = &app.look().cover;
                let shadow_a = (cs.shadow * eff_t * hero_opacity).clamp(0.0, 1.0);
                if shadow_a > 0.01 {
                    if cs.shadow_offset != 0.0 {
                        widgets::soft_shadow_placed(ui, cur.translate(vec2(0.0, cs.shadow_offset * eff_t)), radius.min(255.0), cs.shadow_blur, shadow_a);
                    } else {
                        widgets::soft_shadow(ui, cur, radius.min(255.0), cs.shadow_blur, shadow_a);
                    }
                }
                ui.painter().rect_filled(cur, radius, Color32::from_gray(18).gamma_multiply(hero_opacity));
                widgets::paint_cover_px(ui, cur, &track.thumbs, radius, hero_opacity, 64);
                widgets::paint_cover_px(ui, cur, &track.thumbs, radius, hero_opacity, to_px);
            });
    }
}

/// A full-bleed cover behind the lyrics-only layout (reCover): it's there for the panel.
#[derive(Clone, Copy)]
struct BehindPanel {
    /// On a wide window it fills the height on the left, the panel beside it; else the whole window.
    beside: bool,
    /// How much of it shows: it leaves with the panel, for the cover on its own in the middle.
    vis: f32,
}

/// See [`BehindPanel`]; `None` for the other layouts, whose full-bleed cover always fills the window.
fn behind_panel(app: &App, ctx: &egui::Context, area: Rect, now: f64) -> Option<BehindPanel> {
    if app.look().cover.layout_in(app.fullscreen) != crate::preset::Layout::LyricsOnly {
        return None;
    }
    let track = app.current()?;
    // A video takes the middle instead of the cover.
    let vis = if app.shown_video().is_some() { 1.0 } else { 1.0 - panel_motion(app, ctx, &track.id, app.no_lyrics(), now).art_vis };
    let (_, content) = np_rects(area, app.fullscreen);
    Some(BehindPanel { beside: content_wide(ctx, content), vis })
}

/// Now playing's background laid out over `rect`, drawn only inside `clip`.
fn backdrop(app: &mut App, ui: &mut Ui, rect: Rect, clip: Rect, now: f64, behind: Option<BehindPanel>, sheet_alpha: f32) {
    use crate::preset::BgMode;
    let look = app.look();
    let b = &look.background;
    let ctx = ui.ctx().clone();
    let painter = ui.painter_at(clip);
    let art = matches!(b.mode, BgMode::Kawarp | BgMode::CoverStatic);
    // One colour: no cover, no gradient, no scrim. The visualizer still draws below.
    if app.flat_bg {
        painter.rect_filled(rect, 0.0, super::shell::base_color(app).gamma_multiply(sheet_alpha));
    }
    let themed = !app.flat_bg;
    // A video has the background.
    let on_video = (b.video_backdrop && app.video.as_ref().is_some_and(|(_, player)| player.is_some())).then_some(());
    let over = ((app.art_brightness - b.auto_dim_from) / (1.0 - b.auto_dim_from).max(0.01)).max(0.0);
    // Settings › Appearance › Background brightness goes on top of the theme's dimming.
    let auto_dim = (1.0 - on_video.and(b.video.auto_dim).unwrap_or(b.auto_dim) * over) * app.bg_brightness;
    let theme_fullscreen = b.fullscreen_fullbleed.filter(|_| app.fullscreen);
    let fullbleed_level = (theme_fullscreen.unwrap_or(b.np_dim) * app.bg_brightness).clamp(0.0, 1.0);
    // Then darker still where the art would show too bright for the white text over it,
    // unless the theme sets how bright its full-screen cover is (reCover: at full).
    let readable = if app.dim_bright && theme_fullscreen.is_none() { crate::art::readable_dim(app.art_brightness * shown_level(b, art, fullbleed_level, app.fullscreen, auto_dim)) } else { 1.0 };
    if themed && let (Some(layer), Some(bg)) = (b.layer, app.bg.as_ref()) {
        // The theme's still cover under everything, pulsing if it does.
        // On the background's clock, so Settings › Appearance › Background speed moves it too.
        let t = app.layer_time;
        let pulse = if layer.pulse_secs > 0.0 { (t as f32 * std::f32::consts::TAU / layer.pulse_secs).sin() * layer.pulse } else { 0.0 };
        let rotate = if layer.rotate_secs > 0.0 { (t / layer.rotate_secs as f64 % 1.0) as f32 * std::f32::consts::TAU } else { 0.0 };
        // Turning, it needs room for its corners.
        let room = if layer.rotate_secs > 0.0 { 1.45 } else { 1.0 };
        bg.paint(&painter, rect, Params { time: 0.0, blend: 1.0, intensity: 0.0, saturation: layer.saturate.unwrap_or(b.saturation), dim: (layer.opacity * layer.brightness.unwrap_or(1.0) * auto_dim).min(1.0) * readable, scale: (b.scale * room) + pulse, contrast: 1.0, dither: b.dither, rotate, alpha: sheet_alpha });
        if (layer.pulse_secs > 0.0 || layer.rotate_secs > 0.0) && app.playing() {
            ctx.request_repaint_after(std::time::Duration::from_millis(33));
        }
    }
    if themed && b.mode == BgMode::CoverFullbleed {
        painter.rect_filled(rect, 0.0, look.solid().gamma_multiply(sheet_alpha));
    } else if themed && let Some(bg) = app.bg.as_ref().filter(|_| art) {
        let blend = theme::ease_in_out(((now - app.art_changed - b.crossfade_delay as f64) / b.crossfade_secs.max(0.05) as f64) as f32);
        let level = if app.reactive_bg && app.playing() && b.mode != BgMode::CoverStatic { (app.audio.status.level() - b.beat_threshold).max(0.0) * b.reactive } else { 0.0 };
        // Over a layer the dim is the canvas's opacity (the theme's `opacity`): the
        // layer shows through instead of black, so only `auto_dim` darkens it.
        let (dim, alpha) = if b.layer.is_some() { (auto_dim.min(1.0) * readable, b.np_dim * sheet_alpha) } else { ((b.np_dim * auto_dim).min(1.0) * readable, sheet_alpha) };
        bg.paint(
            &painter,
            rect,
            Params {
                time: app.bg_time as f32,
                blend,
                intensity: if b.mode == BgMode::CoverStatic { 0.0 } else { b.intensity },
                saturation: on_video.and(b.video.saturation).unwrap_or(b.saturation),
                dim,
                scale: b.scale + level.min(0.5) * 0.12,
                contrast: b.np_contrast,
                dither: on_video.and(b.video.dither).unwrap_or(b.dither),
                rotate: 0.0,
                alpha,
            },
        );
    } else if themed && b.mode == BgMode::Solid {
        painter.rect_filled(rect, 0.0, crate::preset::colour(&look.app.np_solid).unwrap_or(look.solid()).gamma_multiply(sheet_alpha));
    } else if themed {
        painter.rect_filled(rect, 0.0, theme::lerp_color(theme::bg(), app.accent_color(), 0.25).gamma_multiply(sheet_alpha));
    }
    let shows = behind.map_or(1.0, |p| p.vis) * sheet_alpha;
    if themed && b.fullbleed(app.fullscreen) {
        // The cover itself fills the screen behind a scrim. With the lyrics-only
        // layout on a wide window it fills the height on the left instead and
        // fades out toward the lyrics (reCover).
        if let Some(track) = app.current() {
            let side_by_side = behind.is_some_and(|p| p.beside);
            let area = if side_by_side { Rect::from_min_size(rect.min, Vec2::splat(rect.height())) } else { rect };
            // Made even while it's hidden, so the buttons after it keep their ids (and focus).
            let mut child = ui.new_child(egui::UiBuilder::new().max_rect(area));
            child.set_clip_rect(area.intersect(clip));
            // Kept up while hidden too, so it doesn't replay an old song's crossfade when it's back.
            let fading = b.fullbleed_fade.then(|| fullbleed_fade(&child, &track.id, &track.thumbs, now, b.crossfade_delay as f64, b.crossfade_secs as f64)).flatten();
            if shows > 0.001 {
                let tint = Color32::from_gray((fullbleed_level * readable * 255.0) as u8).gamma_multiply(shows);
                // Over the theme's own background it fades away to show that; alone, into its flat colour.
                let mask = (side_by_side && b.mode != BgMode::CoverFullbleed).then_some(b.fade);
                match fading {
                    Some((old, k)) => {
                        paint_fullbleed(&child, area, &old, tint, mask);
                        paint_fullbleed(&child, area, &track.thumbs, tint.gamma_multiply(k), mask);
                    }
                    None => paint_fullbleed(&child, area, &track.thumbs, tint, mask),
                }
                if side_by_side && mask.is_none() {
                    let solid = look.solid();
                    let fade = Rect::from_min_max(pos2(area.left() + area.width() * b.fade[0], area.top()), pos2(area.left() + area.width() * b.fade[1], area.bottom()));
                    super::shell::hgradient(&painter, fade, Color32::TRANSPARENT, solid);
                    painter.rect_filled(Rect::from_min_max(pos2(fade.right(), area.top()), area.max), 0.0, solid);
                }
            }
        }
    }
    let k = (b.scrim / 0.3) * sheet_alpha;
    if themed && let Some([from, to]) = b.scrim_gradient {
        if b.scrim_across {
            super::shell::hgradient(&painter, rect, theme::shade(from * sheet_alpha), theme::shade(to * sheet_alpha));
        } else {
            super::shell::vgradient(&painter, rect, theme::shade(from * sheet_alpha), theme::shade(to * sheet_alpha));
        }
    } else if themed && k > 0.0 {
        super::shell::vgradient(&painter, rect, theme::shade((0.18 * k).min(0.95)), theme::shade((0.42 * k).min(0.95)));
    }
    if themed {
        for o in &b.overlays {
            super::shell::overlay_light(&painter, rect, o, app.accent_color());
        }
    }
    if themed && app.ambient_light && app.shown_video().is_some() {
        paint_glow(app, ui, rect, clip);
    }
    if app.visualizer && app.playing() && app.shown_video().is_none() {
        visualizer(app, &painter, rect);
        // The bars change every ~21 ms: 30 fps, like the animated layer, without drawing
        // Now playing at the screen's full rate.
        ctx.request_repaint_after(std::time::Duration::from_millis(33));
    }
}

/// Settings › Appearance › Visualizer: a bar per band along the bottom, in the accent
/// colour, faint enough for the lyrics and art over it.
fn visualizer(app: &App, painter: &egui::Painter, rect: Rect) {
    let bars = app.audio.status.spectrum();
    // On the content's bottom edge: the player bar covers the backdrop below it.
    let bottom = if app.fullscreen { rect.bottom() } else { rect.bottom() - app.bar_height() };
    let (gap, max_h) = (4.0, rect.height() * 0.22);
    let w = (rect.width() - gap * (bars.len() + 1) as f32) / bars.len() as f32;
    let color = theme::with_alpha(app.accent_color(), 0.35);
    for (i, v) in bars.iter().enumerate() {
        let h = (v * max_h).max(2.0);
        let x = rect.left() + gap + i as f32 * (w + gap);
        painter.rect_filled(Rect::from_min_max(pos2(x, bottom - h), pos2(x + w, bottom)), w.min(6.0) / 2.0, color);
    }
}

/// About how much of the art's own brightness now playing's background shows, after the
/// theme's dimming (`auto_dim` included) and scrim: `art`, the theme's background is
/// the art; `fullbleed_level`, the full-screen cover's brightness where there is one.
fn shown_level(b: &crate::preset::Background, art: bool, fullbleed_level: f32, fullscreen: bool, auto_dim: f32) -> f32 {
    // Without the art, what's under it is a flat colour (which covers any layer too).
    let mut level = match b.layer {
        _ if !art => 0.0,
        // Each as painted: no brighter than the art itself.
        None => (b.np_dim * auto_dim).min(1.0),
        // The art at `np_dim` over the layer.
        Some(l) => b.np_dim * auto_dim.min(1.0) + (1.0 - b.np_dim) * (l.opacity * l.brightness.unwrap_or(1.0) * auto_dim).min(1.0),
    };
    if b.fullbleed(fullscreen) {
        level = level.max(fullbleed_level);
    }
    // The scrim's darkening, on average across the screen.
    let k = b.scrim / 0.3;
    let scrim = match b.scrim_gradient {
        Some([from, to]) => (from + to) / 2.0,
        None if k > 0.0 => ((0.18 * k).min(0.95) + (0.42 * k).min(0.95)) / 2.0,
        None => 0.0,
    };
    level * (1.0 - scrim.clamp(0.0, 1.0))
}

/// A cover filling `area`. `mask`: it's whole up to the first fraction across and gone by
/// the second (`mask-image`), for what's under it to show through; `area` is then square.
fn paint_fullbleed(ui: &Ui, area: Rect, thumbs: &[crate::model::Thumb], tint: Color32, mask: Option<[f32; 2]>) {
    let Some([from, to]) = mask else { return widgets::paint_cover_fill(ui, area, thumbs, tint) };
    let want = (area.width() * ui.ctx().pixels_per_point()) as u32;
    let px = [360u32, 544, 720, 960, 1200].into_iter().find(|&s| s >= want).unwrap_or(1200);
    let Some(t) = crate::model::pick_thumb(thumbs, px) else { return };
    let url = crate::model::sized(&t.url, px);
    let Ok(egui::load::TexturePoll::Ready { texture }) = egui::Image::new(url).load_for_size(ui.ctx(), area.size()) else { return };
    let uv = t.square_uv();
    let mut mesh = egui::Mesh::with_texture(texture.id);
    for (i, (f, a)) in [(0.0f32, 1.0f32), (from, 1.0), (to, 0.0), (1.0, 0.0)].into_iter().enumerate() {
        let color = tint.gamma_multiply(a);
        let (x, u) = (area.left() + area.width() * f, uv.left() + uv.width() * f);
        mesh.vertices.push(egui::epaint::Vertex { pos: pos2(x, area.top()), uv: pos2(u, uv.top()), color });
        mesh.vertices.push(egui::epaint::Vertex { pos: pos2(x, area.bottom()), uv: pos2(u, uv.bottom()), color });
        if i > 0 {
            let n = i as u32 * 2;
            mesh.add_triangle(n - 2, n - 1, n);
            mesh.add_triangle(n - 1, n + 1, n);
        }
    }
    ui.painter().add(mesh);
}

/// Pure layout geometry for the integrated left player pane, keeping natural, balanced spacing
/// between the cover, title/artist, mode switches, seek bar, transport and volume at any window size.
#[derive(Clone, Copy, Debug)]
struct IntegratedLeftLayout {
    cover: Rect,
    controls_w: f32,
    title_y: f32,
    artist_y: f32,
    tabs_cy: f32,
    seek_cy: f32,
    time_y: f32,
    transport_cy: f32,
    volume_cy: f32,
    bottom_y: f32,
}

fn integrated_left_layout(body: Rect, max_cover: f32, title_h: f32, artist_h: f32) -> IntegratedLeftLayout {
    const GAP_ART_TITLE: f32 = 22.0;
    const GAP_TITLE_ARTIST: f32 = 5.0;
    const GAP_ARTIST_TABS: f32 = 14.0;
    const TABS_H: f32 = 34.0;
    const GAP_TABS_SEEK: f32 = 16.0;
    const SEEK_H: f32 = 18.0;
    const TIME_H: f32 = 16.0;
    const GAP_TIME_TRANSPORT: f32 = 10.0;
    const TRANSPORT_H: f32 = 56.0;
    const GAP_TRANSPORT_VOL: f32 = 14.0;
    const VOL_H: f32 = 24.0;

    let below_art = GAP_ART_TITLE
        + title_h
        + GAP_TITLE_ARTIST
        + artist_h
        + GAP_ARTIST_TABS
        + TABS_H
        + GAP_TABS_SEEK
        + SEEK_H
        + TIME_H
        + GAP_TIME_TRANSPORT
        + TRANSPORT_H
        + GAP_TRANSPORT_VOL
        + VOL_H;
    let max_w = (body.width() - 40.0).min(max_cover).max(140.0);
    let max_h = (body.height() - below_art - 16.0).max(140.0);
    let side = max_w.min(max_h).clamp(140.0, max_cover.max(140.0));
    let controls_w = side.max(300.0).min((body.width() - 32.0).max(200.0));

    let total_h = side + below_art;
    let y0 = (body.center().y - total_h / 2.0).max(body.top() + 4.0);
    let cover = Rect::from_center_size(pos2(body.center().x, y0 + side / 2.0), Vec2::splat(side));
    let title_y = cover.bottom() + GAP_ART_TITLE;
    let artist_y = title_y + title_h + GAP_TITLE_ARTIST;
    let tabs_cy = artist_y + artist_h + GAP_ARTIST_TABS + TABS_H / 2.0;
    let seek_cy = tabs_cy + TABS_H / 2.0 + GAP_TABS_SEEK + SEEK_H / 2.0;
    let time_y = seek_cy + SEEK_H / 2.0 + 2.0;
    let transport_cy = time_y + TIME_H + GAP_TIME_TRANSPORT + TRANSPORT_H / 2.0;
    let volume_cy = transport_cy + TRANSPORT_H / 2.0 + GAP_TRANSPORT_VOL + VOL_H / 2.0;
    let bottom_y = volume_cy + VOL_H / 2.0;

    IntegratedLeftLayout { cover, controls_w, title_y, artist_y, tabs_cy, seek_cy, time_y, transport_cy, volume_cy, bottom_y }
}

/// Responsive typography scale for Compact (mobile) Now Playing, stepping down smoothly
/// on narrower or shorter viewports (down to 320x480).
#[derive(Clone, Copy, Debug)]
struct CompactTypeScale {
    title: f32,
    artist: f32,
    time: f32,
    peek: f32,
}

fn compact_type_scale(w: f32, h: f32) -> CompactTypeScale {
    if w >= 420.0 && h >= 720.0 {
        CompactTypeScale { title: 21.0, artist: 14.0, time: 11.5, peek: 12.5 }
    } else if w >= 360.0 && h >= 600.0 {
        CompactTypeScale { title: 18.5, artist: 12.5, time: 11.0, peek: 12.0 }
    } else {
        CompactTypeScale { title: 16.0, artist: 11.5, time: 10.0, peek: 11.0 }
    }
}

/// Width reserved on the right of the Compact Now Playing title row for
/// `[Add to playlist] [Download] [Heart]` (3 × 32pt + 2 × 4pt gap + 8pt padding).
const COMPACT_RIGHT_ICONS_W: f32 = 112.0;

/// Width reserved on the right of the desktop integrated title row for
/// `[Add to playlist] [Download] [Heart]` (centres at right-92/-54/-16, the
/// widest button 36pt, plus a gap before the title).
const INTEGRATED_RIGHT_ICONS_W: f32 = 130.0;

/// Vertical 1-column layout for Compact Now Playing. Accepts the single-source `controls_w`
/// and the actual measured `title_h` / `artist_h` so every downstream row (`artist_y`,
/// `tabs_cy` [action row], `seek_cy`, `time_y`, `transport_cy`, `volume_cy`, `bottom_y`)
/// is guaranteed non-overlapping even when a long Japanese title wraps on a trailing "ー".
fn compact_player_layout(body: Rect, controls_w: f32, max_cover: f32, title_h: f32, artist_h: f32) -> IntegratedLeftLayout {
    let tight = body.height() < 430.0;
    let gap_art_title = if tight { 10.0 } else { 18.0 };
    let gap_title_artist = if tight { 4.0 } else { 5.0 };
    let gap_artist_action = if tight { 6.0 } else { 10.0 };
    let action_h = if tight { 30.0 } else { 36.0 };
    let gap_action_seek = if tight { 8.0 } else { 12.0 };
    let seek_h = 18.0;
    let time_h = 15.0;
    let gap_time_transport = if tight { 6.0 } else { 10.0 };
    let transport_h = if tight { 46.0 } else { 54.0 };
    let gap_transport_vol = if tight { 8.0 } else { 12.0 };
    let vol_h = 22.0;

    let below_art = gap_art_title
        + title_h
        + gap_title_artist
        + artist_h
        + gap_artist_action
        + action_h
        + gap_action_seek
        + seek_h
        + 2.0
        + time_h
        + gap_time_transport
        + transport_h
        + gap_transport_vol
        + vol_h;
    let min_art = 64.0;
    let max_w = (body.width() - 12.0).min(max_cover).max(min_art);
    let max_h = (body.height() - below_art - 6.0).max(min_art);
    let side = max_w.min(max_h).clamp(min_art, max_cover.max(min_art));

    let total_h = side + below_art;
    let y0 = (body.center().y - total_h / 2.0).max(body.top() + 2.0);
    let cover = Rect::from_center_size(pos2(body.center().x, y0 + side / 2.0), Vec2::splat(side));
    let title_y = cover.bottom() + gap_art_title;
    let artist_y = title_y + title_h + gap_title_artist;
    let tabs_cy = artist_y + artist_h + gap_artist_action + action_h / 2.0;
    let seek_cy = tabs_cy + action_h / 2.0 + gap_action_seek + seek_h / 2.0;
    let time_y = seek_cy + seek_h / 2.0 + 2.0;
    let transport_cy = time_y + time_h + gap_time_transport + transport_h / 2.0;
    let volume_cy = transport_cy + transport_h / 2.0 + gap_transport_vol + vol_h / 2.0;
    let bottom_y = volume_cy + vol_h / 2.0;

    IntegratedLeftLayout { cover, controls_w, title_y, artist_y, tabs_cy, seek_cy, time_y, transport_cy, volume_cy, bottom_y }
}

/// Geometry for Compact Now Playing's 3-stage Queue/Related sheet (`sheet_v ∈ [0.0..1.0]`,
/// Peek `0.0` / Half `0.5` / Full `1.0`, as on mobile).
///
/// One artwork image morphs through all three stages: the player artwork
/// square at Peek (`peek_art`, the measured layout rect, the single source
/// for the start), the full-width crop banner at Half, and a 40x40 thumb at
/// Full. Each leg interpolates the rect's corners, the corner radius and the
/// cover crop with the same normalised `t`, so nothing jumps or doubles.
/// Guarantees that the Half-stage scrub bar's center line sits strictly on
/// `morph_art.bottom()` regardless of window aspect ratio.
#[derive(Clone, Copy, Debug)]
struct HalfStageGeom {
    peek_sheet_top: f32,
    half_sheet_top: f32,
    full_sheet_top: f32,
    sheet_top: f32,
    // Landing rects and crop are read by the morph tests; drawing uses
    // `morph_art` alone, whose aspect carries the same crop.
    #[allow(dead_code)]
    half_art_r: Rect,
    full_art_r: Rect,
    morph_art: Rect,
    morph_radius: f32,
    /// Visible fraction of the square cover inside `morph_art` (`1.0` = the
    /// whole cover); interpolated by the rect's aspect, like `BoxFit.cover`.
    #[allow(dead_code)]
    morph_crop: Vec2,
    // The dock's Half landing is derived from `half_art_r`; these stay
    // for the morph geometry tests.
    #[allow(dead_code)]
    seek_rect: Rect,
    #[allow(dead_code)]
    transport_cy: f32,
    t_peek_to_half: f32,
    t_half_to_full: f32,
}

/// The fraction of a square cover that stays visible when it is cropped to
/// fill `rect` without stretching: the full width and a centred slice of the
/// height for a wide rect, and the other way round for a tall one.
fn cover_crop_fraction(rect: Rect) -> Vec2 {
    let aspect = rect.width() / rect.height().max(1.0);
    if aspect >= 1.0 { vec2(1.0, 1.0 / aspect) } else { vec2(aspect, 1.0) }
}

fn lerp_rect(from: Rect, to: Rect, t: f32) -> Rect {
    Rect::from_min_max(from.min.lerp(to.min, t), from.max.lerp(to.max, t))
}

fn compact_half_stage_geom(area: Rect, header_bottom: f32, peek_art: Rect, peek_radius: f32, sheet_v: f32) -> HalfStageGeom {
    compact_sheet_geom(area, header_bottom, peek_art, peek_radius, sheet_v, false)
}

/// Sheet geometry; for lyrics the artwork morphs straight from the
/// player square to the 40x40 mini-player thumb with no Half banner
/// (#30), while the sheet top follows the same piecewise path.
fn compact_sheet_geom(area: Rect, header_bottom: f32, peek_art: Rect, peek_radius: f32, sheet_v: f32, lyrics: bool) -> HalfStageGeom {
    let v = sheet_v.clamp(0.0, 1.0);
    let peek_sheet_top = (area.bottom() - 48.0).max(area.top() + 180.0);
    let half_controls_band_h = if area.height() < 700.0 { 68.0 } else { 78.0 };
    let half_sheet_top = (area.top() + (area.width() * 0.72).min(area.height() * 0.44) + half_controls_band_h)
        .clamp(area.top() + 210.0, (area.bottom() - 200.0).max(area.top() + 210.0));
    let full_sheet_top = (header_bottom + 54.0).min(half_sheet_top - 40.0).max(area.top() + 92.0);
    let sheet_top = if v <= 0.5 {
        egui::lerp(peek_sheet_top..=half_sheet_top, v * 2.0)
    } else {
        egui::lerp(half_sheet_top..=full_sheet_top, (v - 0.5) * 2.0)
    };
    let half_art_h = (half_sheet_top - area.top() - half_controls_band_h).max(116.0);
    let half_art_r = Rect::from_min_size(pos2(area.left(), area.top()), vec2(area.width(), half_art_h));
    let full_art_r = Rect::from_min_size(pos2(area.left() + 16.0, header_bottom + 6.0), Vec2::splat(40.0));
    let t_peek_to_half = (v * 2.0).clamp(0.0, 1.0);
    let t_half_to_full = ((v - 0.5) * 2.0).clamp(0.0, 1.0);
    let (morph_art, morph_radius) = if lyrics {
        (lerp_rect(peek_art, full_art_r, v), egui::lerp(peek_radius..=8.0, v))
    } else if v <= 0.5 {
        (lerp_rect(peek_art, half_art_r, t_peek_to_half), egui::lerp(peek_radius..=0.0, t_peek_to_half))
    } else {
        (lerp_rect(half_art_r, full_art_r, t_half_to_full), egui::lerp(0.0..=8.0, t_half_to_full))
    };
    let morph_crop = cover_crop_fraction(morph_art);
    // Center line of the scrub bar strictly pinned to `morph_art.bottom()` across every aspect ratio.
    let seek_rect = Rect::from_center_size(pos2(area.center().x, morph_art.bottom()), vec2(area.width(), 24.0));
    let transport_cy = ((morph_art.bottom() + 12.0) + (half_sheet_top - 4.0)) * 0.5;
    HalfStageGeom {
        peek_sheet_top,
        half_sheet_top,
        full_sheet_top,
        sheet_top,
        half_art_r,
        full_art_r,
        morph_art,
        morph_radius,
        morph_crop,
        seek_rect,
        transport_cy,
        t_peek_to_half,
        t_half_to_full,
    }
}

/// Idle-state visual geometry for the integrated Now Playing layout.
#[derive(Clone, Copy, Debug)]
struct IdleGeom {
    seek_rect: Rect,
    seek_interactive: bool,
    title_x: f32,
    title_max_w: f32,
    subtitle_x: f32,
    subtitle_max_w: f32,
    controls_alpha: f32,
    eased_t: f32,
}

/// Pure interpolation between active controls (`idle_t = 0.0`) and idle display (`idle_t = 1.0`):
/// - Controls fade out (`controls_alpha: 1 -> 0`)
/// - Seek bar morphs into a display-only hairline overlapping the artwork's inner bottom edge
/// - Title & artist are left-aligned at the controls' left edge and slide to `art.left()`
#[allow(clippy::too_many_arguments)]
fn integrated_idle_geom(
    art: Rect,
    radius: f32,
    controls_cx: f32,
    controls_w: f32,
    seek_cy: f32,
    _title_w_active: f32,
    _sub_w_active: f32,
    idle_t: f32,
    allow_title_widen: bool,
) -> IdleGeom {
    let clamped = idle_t.clamp(0.0, 1.0);
    let t = theme::ease_in_out(clamped);
    let idle_w = (art.width() - (radius * 1.4).max(20.0)).max(40.0);
    let idle_cy = art.bottom() - 10.0;
    let cur_cx = egui::lerp(controls_cx..=art.center().x, t);
    let cur_cy = egui::lerp(seek_cy..=idle_cy, t);
    let cur_w = egui::lerp(controls_w..=idle_w, t);
    let seek_rect = Rect::from_center_size(pos2(cur_cx, cur_cy), vec2(cur_w, 18.0));
    let active_title_max = if allow_title_widen { (controls_w - INTEGRATED_RIGHT_ICONS_W).max(120.0) } else { (controls_w - COMPACT_RIGHT_ICONS_W).max(96.0) };
    let title_max_w = if allow_title_widen {
        egui::lerp(active_title_max..=art.width().max(120.0), t)
    } else {
        active_title_max
    };
    let subtitle_max_w = egui::lerp(controls_w..=art.width().max(120.0), t);
    // Left-aligned like Compact, at the controls' left edge (the seek bar's left
    // end); idle slides from there to the artwork's left edge.
    let left_edge = controls_cx - controls_w / 2.0;
    let active_tx = left_edge;
    let active_sx = left_edge;
    IdleGeom {
        seek_rect,
        seek_interactive: clamped <= 0.85,
        title_x: egui::lerp(active_tx..=art.left(), t),
        title_max_w,
        subtitle_x: egui::lerp(active_sx..=art.left(), t),
        subtitle_max_w,
        controls_alpha: (1.0 - t).clamp(0.0, 1.0),
        eased_t: t,
    }
}

#[derive(Clone, Copy, Debug, Default)]
struct NpIdleState {
    last_active: f64,
    last_frame: f64,
    idle: bool,
    idle_t: f32,
    /// The idle lock (#34) held last step, to catch its release edge.
    was_force_idle: bool,
}

#[derive(Clone, Copy, Debug)]
struct IdleInput {
    now: f64,
    idle_secs: f32,
    playing: bool,
    anim_off: bool,
    dragging: bool,
    popup_open: bool,
    pointer_over_controls: bool,
    pointer_moved: bool,
    pointer_pressed: bool,
    pointer_released: bool,
    pointer_on_art: bool,
    scroll_or_key_or_touch: bool,
    /// "Always show the mini player" is on (#34): hold the idle look
    /// regardless of idle seconds, playback or popups.
    force_idle: bool,
}

#[derive(Clone, Copy, Debug, Default)]
struct IdleStep {
    idle_t: f32,
    /// Blind click outside artwork while idle: wakes controls and consumes the click.
    consume_wake_click: bool,
    /// Repaint wait in ms, or `None` when settled (zero CPU once fully idle).
    repaint_ms: Option<u64>,
}

const IDLE_FADE_OUT_SECS: f32 = 0.45;
const IDLE_WAKE_SECS: f32 = 0.20;

impl NpIdleState {
    fn new(now: f64) -> Self {
        Self { last_active: now, last_frame: now, idle: false, idle_t: 0.0, was_force_idle: false }
    }

    fn step(&mut self, inp: IdleInput) -> IdleStep {
        let dt = (inp.now - self.last_frame).clamp(0.0, 0.1) as f32;
        self.last_frame = inp.now;

        if inp.force_idle {
            // Held idle (#34): pointer activity never wakes it, and a
            // blind click outside the artwork is consumed. Counting
            // restarts from the release edge below. There at once, not
            // faded to: the controls it hides must never flash (#379).
            self.was_force_idle = true;
            self.idle = true;
            self.last_active = inp.now;
            self.idle_t = 1.0;
            let consume = inp.pointer_pressed && !inp.pointer_on_art;
            return IdleStep { idle_t: 1.0, consume_wake_click: consume, repaint_ms: None };
        }
        if self.was_force_idle {
            // Lock released (#34): wake first and count the idle time
            // afresh from here, even with no pointer activity at all;
            // otherwise the held idle would simply never lift.
            self.was_force_idle = false;
            self.idle = false;
            self.last_active = inp.now;
        }
        if inp.idle_secs <= 0.0 {
            self.idle = false;
            self.idle_t = 0.0;
            self.last_active = inp.now;
            return IdleStep::default();
        }

        let was_idle = self.idle;
        let was_hidden = self.idle_t > 0.85;
        let mut consume_wake_click = false;

        let activity = inp.pointer_moved || inp.pointer_pressed || inp.pointer_released || inp.scroll_or_key_or_touch;
        let suppressed = !inp.playing || inp.dragging || inp.popup_open || (!was_idle && inp.pointer_over_controls);

        if suppressed || activity {
            // Blind click without pointer movement while controls were hidden:
            // on artwork -> wake + let TogglePlay fire; outside artwork -> wake only (consume click).
            if was_hidden && inp.pointer_pressed && !inp.pointer_moved && !inp.pointer_on_art {
                consume_wake_click = true;
            }
            self.last_active = inp.now;
            self.idle = false;
        } else if inp.now - self.last_active >= f64::from(inp.idle_secs) {
            self.idle = true;
        }

        if inp.anim_off {
            self.idle_t = if self.idle { 1.0 } else { 0.0 };
        } else if self.idle {
            self.idle_t = (self.idle_t + dt / IDLE_FADE_OUT_SECS).min(1.0);
        } else {
            self.idle_t = (self.idle_t - dt / IDLE_WAKE_SECS).max(0.0);
        }

        let repaint_ms = if self.idle_t > 0.0 && self.idle_t < 1.0 {
            Some(16)
        } else if !self.idle && inp.playing {
            Some(250)
        } else {
            None
        };

        IdleStep { idle_t: self.idle_t, consume_wake_click, repaint_ms }
    }
}

fn idle_state_id() -> egui::Id {
    egui::Id::unique("np-integrated-idle-state")
}

fn reset_idle_state(ctx: &egui::Context) {
    ctx.data_mut(|d| d.remove_temp::<NpIdleState>(idle_state_id()));
}

#[allow(clippy::too_many_arguments)]
fn update_idle_state(
    ctx: &egui::Context,
    now: f64,
    idle_secs: f32,
    playing: bool,
    dragging: bool,
    art: Rect,
    controls_zones: &[Rect],
    force_idle: bool,
) -> IdleStep {
    let popup_open = super::np_gesture::modal_or_popup_open(ctx);
    let stirred = super::pointer_hide::stirred(ctx);
    let (pos, moved, pressed, released, scroll_key_touch) = ctx.input(|i| {
        let scroll = i.smooth_scroll_delta != Vec2::ZERO || i.events.iter().any(|e| matches!(e, egui::Event::MouseWheel { .. }));
        let key_or_touch = i.events.iter().any(|e| matches!(e, egui::Event::Key { .. } | egui::Event::Touch { .. } | egui::Event::Text(_)));
        (
            i.pointer.latest_pos(),
            i.pointer.delta() != Vec2::ZERO || stirred,
            i.pointer.primary_pressed() || i.pointer.secondary_pressed(),
            i.pointer.primary_released(),
            scroll || key_or_touch,
        )
    });
    let pointer_on_art = pos.is_some_and(|p| art.contains(p));
    let pointer_over_controls = pos.is_some_and(|p| controls_zones.iter().any(|r| r.contains(p)));
    let mut state = ctx.data(|d| d.get_temp::<NpIdleState>(idle_state_id())).unwrap_or_else(|| NpIdleState::new(now));
    let step = state.step(IdleInput {
        now,
        idle_secs,
        playing,
        anim_off: theme::anim_off(),
        dragging,
        popup_open,
        pointer_over_controls,
        pointer_moved: moved,
        pointer_pressed: pressed,
        pointer_released: released,
        pointer_on_art,
        scroll_or_key_or_touch: scroll_key_touch,
        force_idle,
    });
    ctx.data_mut(|d| d.insert_temp(idle_state_id(), state));
    if let Some(ms) = step.repaint_ms {
        ctx.request_repaint_after(std::time::Duration::from_millis(ms));
    }
    step
}

/// Display-only progress bar filling the bottom `thickness` points flush inside the artwork's
/// rounded bottom corners while controls are faded out (idle mode).
pub(super) fn paint_art_bottom_edge_seek(ui: &Ui, art: Rect, radius: f32, thickness: f32, (pos, total): (f32, f32), alpha: f32) {
    if alpha <= 0.01 || art.width() <= 2.0 || art.height() <= thickness {
        return;
    }
    let frac = if total > 0.0 { (pos / total).clamp(0.0, 1.0) } else { 0.0 };
    let r = radius.clamp(0.0, art.width().min(art.height()) * 0.5);
    let h = thickness.clamp(2.0, 8.0);
    let top_y = art.bottom() - h;
    let fill_x = art.left() + art.width() * frac;

    let corner_inset = |dist_from_bottom: f32| -> f32 {
        if r <= 0.5 || dist_from_bottom >= r {
            0.0
        } else {
            let dy = r - dist_from_bottom;
            (r - (r * r - dy * dy).max(0.0).sqrt()).max(0.0)
        }
    };

    // Build crisp anti-aliased horizontal bands inside the rounded bottom silhouette.
    const BANDS: usize = 8;
    let paint_clipped_strip = |x_start: f32, x_end: f32, color: Color32| {
        if x_end <= x_start + 0.25 {
            return;
        }
        let mut mesh = egui::Mesh::default();
        for i in 0..BANDS {
            let f0 = i as f32 / BANDS as f32;
            let f1 = (i + 1) as f32 / BANDS as f32;
            let y0 = egui::lerp(top_y..=art.bottom(), f0);
            let y1 = egui::lerp(top_y..=art.bottom(), f1);
            let in0 = corner_inset(art.bottom() - y0);
            let in1 = corner_inset(art.bottom() - y1);
            let l0 = (art.left() + in0).max(x_start);
            let r0 = (art.right() - in0).min(x_end);
            let l1 = (art.left() + in1).max(x_start);
            let r1 = (art.right() - in1).min(x_end);
            if r0 <= l0 && r1 <= l1 {
                continue;
            }
            let (l0, r0) = if r0 > l0 { (l0, r0) } else { (l1, r1) };
            let (l1, r1) = if r1 > l1 { (l1, r1) } else { (l0, r0) };
            let base = mesh.vertices.len() as u32;
            mesh.colored_vertex(pos2(l0, y0), color);
            mesh.colored_vertex(pos2(r0, y0), color);
            mesh.colored_vertex(pos2(l1, y1), color);
            mesh.colored_vertex(pos2(r1, y1), color);
            mesh.add_triangle(base, base + 1, base + 2);
            mesh.add_triangle(base + 1, base + 3, base + 2);
        }
        if !mesh.indices.is_empty() {
            ui.painter().add(egui::Shape::mesh(mesh));
        }
    };

    // Subtle dark backing + translucent track + bright white progress fill flush to bottom corners.
    paint_clipped_strip(art.left(), art.right(), theme::shade(0.42 * alpha));
    paint_clipped_strip(art.left(), art.right(), Color32::from_white_alpha((70.0 * alpha) as u8));
    if frac > 0.001 {
        paint_clipped_strip(art.left(), fill_x, Color32::from_white_alpha((242.0 * alpha) as u8));
    }
}

/// Split width for the desktop two-column integrated Now Playing layout:
/// always reserves at least `7/16` (43.75%) and up to `1/2` (50%) on the left so lyrics
/// never drift too far left on maximized ultrawide/FHD displays.
pub(super) fn desktop_np_left_width(area_w: f32) -> f32 {
    let min_left = (area_w * (7.0 / 16.0)).max(290.0);
    let max_left = (area_w * 0.50).max(min_left);
    (area_w * 0.46875).clamp(min_left, max_left)
}

/// The lyrics on screen, by the one selection every surface shares: the
/// listener's pick or first available source, else the custom lyrics.
/// Header votes, the footer and the panel all read this, so the vote can
/// never be for lyrics other than the ones shown.
fn chosen_lyrics(app: &App) -> Option<&Lyrics> {
    let (id, set) = app.lyrics.as_ref()?;
    app.lyric_prefs
        .choose(id, set)
        .and_then(|p| set.get(p))
        .or_else(|| app.lyrics_custom.then(|| set.sources.first()).flatten())
}

/// The credit a vote would act on: only when the lyrics on screen are
/// Unison's own. Custom lyrics are never a vote target, even when they were
/// picked from Unison, and a non-Unison source carrying a stale credit
/// field does not become one either.
fn vote_credit(custom: bool, chosen: Option<&Lyrics>) -> Option<crate::lyrics::UnisonCredit> {
    if custom {
        return None;
    }
    let chosen = chosen.filter(|l| l.provider.is_unison())?;
    chosen.unison.clone()
}

/// Currently displayed Unison credit (if the active track's chosen lyrics come from Unison).
fn active_unison_credit(app: &App) -> Option<crate::lyrics::UnisonCredit> {
    vote_credit(app.lyrics_custom, chosen_lyrics(app))
}

/// A Compact now-playing header icon (close chevron, `...`): white on the
/// dark backdrop, like the Unison votes beside it. The theme-coloured
/// `icon_button` is dark in a light theme and vanished against the
/// backdrop, so the classic drawer's `...` was there but invisible.
fn compact_header_icon(ui: &mut Ui, rect: Rect, glyph: char, size: f32, name: &str) -> egui::Response {
    let resp = named(ui.interact(rect, ui.scope_id().with(("cmp-hdr", name)), Sense::click()), name)
        .on_hover_text(name)
        .on_hover_cursor(egui::CursorIcon::PointingHand);
    if resp.hovered() {
        ui.painter().circle_filled(rect.center(), rect.width() / 2.0, theme::glass(0.12));
    }
    widgets::icon_at(ui, rect.center(), glyph, size, Color32::from_white_alpha(220));
    resp
}

/// Icon-only Unison upvote / downvote buttons, left of `[⋯]` (and `[Fullscreen]`).
fn paint_unison_header_votes(app: &mut App, ui: &mut Ui, up_r: Rect, down_r: Rect, interactive: bool, credit: &crate::lyrics::UnisonCredit) {
    let Some(lyrics_id) = credit.lyrics_id else { return };
    // A broken or unsavable identity: the icons stay, disabled, with the
    // reason as their tip; no vote is attempted under a substitute identity.
    let identity_error = app.unison.identity_error();
    let interactive = interactive && identity_error.is_none();
    app.unison.sync_vote_snapshot_if_needed(lyrics_id, ui.ctx().clone());
    let st = app.unison.vote_state(lyrics_id, credit.user_vote, credit.score, credit.vote_count);
    let up_on = st.user_vote == Some(1);
    let down_on = st.user_vote == Some(-1);
    let dim = if identity_error.is_some() { 90 } else { 195 };
    let up_col = if up_on && identity_error.is_none() { Color32::from_rgb(0x4A, 0xDE, 0x80) } else { Color32::from_white_alpha(dim) };
    let down_col = if down_on && identity_error.is_none() { Color32::from_rgb(0xF8, 0x71, 0x71) } else { Color32::from_white_alpha(dim) };

    if !interactive {
        if let Some(e) = &identity_error {
            let tip = format!("投票できません: {e}");
            let _ = named(ui.interact(up_r.union(down_r), ui.scope_id().with(("unison-hdr-disabled", lyrics_id)), Sense::hover()), &tip).on_hover_text(tip);
        }
        super::vector::lucide(ui, super::vector::THUMBS_UP, up_r.center(), 16.0, up_col);
        super::vector::lucide(ui, super::vector::THUMBS_DOWN, down_r.center(), 16.0, down_col);
        return;
    }

    let up_tip = if up_on {
        "高評価を取り消す".to_owned()
    } else if let Some(sc) = st.score {
        format!("Unison 歌詞を高評価 ({sc})")
    } else {
        "Unison 歌詞を高評価".to_owned()
    };
    let up_resp = named(ui.interact(up_r, ui.scope_id().with(("unison-hdr-up", lyrics_id)), Sense::click()), &up_tip)
        .on_hover_text(&up_tip)
        .on_hover_cursor(egui::CursorIcon::PointingHand);
    let uh = theme::anim_bool(ui.ctx(), up_resp.id.with("h"), up_resp.hovered(), 0.14);
    if up_on || uh > 0.01 {
        let fill = if up_on { Color32::from_rgba_unmultiplied(0x4A, 0xDE, 0x80, (44.0 + 18.0 * uh) as u8) } else { Color32::from_white_alpha((28.0 * uh) as u8) };
        ui.painter().circle_filled(up_r.center(), up_r.width().min(up_r.height()) * 0.48, fill);
    }
    super::vector::lucide(ui, super::vector::THUMBS_UP, up_r.center(), 16.0, if up_on { up_col } else { theme::lerp_color(up_col, Color32::WHITE, uh) });
    if up_resp.clicked() && !st.submitting {
        app.unison.toggle_vote(lyrics_id, 1, credit.user_vote, credit.score, credit.vote_count, ui.ctx().clone());
    }

    let down_tip = if down_on { "低評価を取り消す" } else { "Unison 歌詞を低評価" };
    let down_resp = named(ui.interact(down_r, ui.scope_id().with(("unison-hdr-down", lyrics_id)), Sense::click()), down_tip)
        .on_hover_text(down_tip)
        .on_hover_cursor(egui::CursorIcon::PointingHand);
    let dh = theme::anim_bool(ui.ctx(), down_resp.id.with("h"), down_resp.hovered(), 0.14);
    if down_on || dh > 0.01 {
        let fill = if down_on { Color32::from_rgba_unmultiplied(0xF8, 0x71, 0x71, (44.0 + 18.0 * dh) as u8) } else { Color32::from_white_alpha((28.0 * dh) as u8) };
        ui.painter().circle_filled(down_r.center(), down_r.width().min(down_r.height()) * 0.48, fill);
    }
    super::vector::lucide(ui, super::vector::THUMBS_DOWN, down_r.center(), 16.0, if down_on { down_col } else { theme::lerp_color(down_col, Color32::WHITE, dh) });
    if down_resp.clicked() && !st.submitting {
        app.unison.toggle_vote(lyrics_id, -1, credit.user_vote, credit.score, credit.vote_count, ui.ctx().clone());
    }
}

/// The lyrics-end footer as it stands this frame, for the synced view's
/// credits block and the plain/no-lyrics flow alike: attribution, licence,
/// and vote/report chips for the displayed Unison lyrics or the request
/// chip for lyrics Unison doesn't have. Custom lyrics get neither: they
/// are not a vote target and not overwritten by a request.
fn footer_snapshot(app: &mut App, ctx: &egui::Context, track: Option<&crate::model::Track>, lyrics: Option<&Lyrics>) -> karaoke::Footer {
    let is_unison = lyrics.is_some_and(|l| l.provider.is_unison());
    let credit = lyrics.and_then(|l| l.unison.as_ref());
    let vote = if is_unison && !app.lyrics_custom {
        credit.and_then(|c| {
            c.lyrics_id.map(|lid| {
                app.unison.sync_vote_snapshot_if_needed(lid, ctx.clone());
                let st = app.unison.vote_state(lid, c.user_vote, c.score, c.vote_count);
                karaoke::FooterVote { user_vote: st.user_vote, score: st.score, reported: st.reported, submitting: st.submitting }
            })
        })
    } else {
        None
    };
    let request = if !is_unison && !app.lyrics_custom {
        track.filter(|t| !t.id.trim().is_empty()).map(|t| {
            let rst = app.unison.request_state(&t.id);
            let label = if rst.submitting {
                "送信中...".to_owned()
            } else if rst.is_requested() {
                match rst.request_count {
                    Some(n) => format!("Unison にリクエスト済み ({n}件)"),
                    None => "Unison にリクエスト済み".to_owned(),
                }
            } else {
                "Unison に同期歌詞をリクエスト".to_owned()
            };
            karaoke::FooterRequest { label, active: rst.is_requested(), disabled: rst.submitting || rst.is_requested() }
        })
    } else {
        None
    };
    // The identity error belongs to the chips it blocks: with neither a
    // vote nor a request chip (custom lyrics, a missing lyrics id, no
    // track id) there is nothing to refuse, so no error row either.
    let identity_error = if vote.is_some() || request.is_some() { app.unison.identity_error() } else { None };
    karaoke::Footer {
        provider: lyrics.map(|l| l.provider.name().to_owned()).unwrap_or_else(|| "Unison".to_owned()),
        unison: is_unison,
        confidence: credit.and_then(|c| c.confidence.clone()).filter(|c| !c.trim().is_empty()),
        vote,
        request,
        identity_error,
    }
}

/// Runs a footer chip click: the view only reports it. Voting toggles
/// (the same direction again cancels); report opens the dialog; request
/// sends the lyrics request. A broken identity is refused inside the
/// client as well, so no path votes under a substitute.
fn run_footer_action(app: &mut App, ctx: &egui::Context, track: Option<&crate::model::Track>, lyrics: Option<&Lyrics>, action: karaoke::FooterAction) {
    use karaoke::FooterAction;
    let credit = lyrics.filter(|l| l.provider.is_unison() && !app.lyrics_custom).and_then(|l| l.unison.as_ref());
    match action {
        FooterAction::VoteUp | FooterAction::VoteDown => {
            if let Some(c) = credit
                && let Some(lid) = c.lyrics_id
            {
                app.unison.toggle_vote(lid, if action == FooterAction::VoteUp { 1 } else { -1 }, c.user_vote, c.score, c.vote_count, ctx.clone());
            }
        }
        FooterAction::Report => {
            if let Some(lid) = credit.and_then(|c| c.lyrics_id) {
                app.unison_report = Some((lid, crate::unison::ReportReason::BadSync, String::new()));
            }
        }
        FooterAction::Request => {
            if let Some(t) = track.filter(|t| !t.id.trim().is_empty()) {
                let thumb = t.thumbs.last().map(|th| th.url.clone());
                app.unison.request_lyrics(t.id.clone(), t.title.clone(), t.artist_line(), thumb, ctx.clone());
            }
        }
    }
}

/// The same footer in flow layout, for plain lyrics (inside their scroll,
/// no card frame) and the no-lyrics state (the request chip alone).
fn unison_footer(app: &mut App, ui: &mut Ui, track: Option<&crate::model::Track>, lyrics: Option<&Lyrics>) {
    let foot = footer_snapshot(app, ui.ctx(), track, lyrics);
    if let Some(t) = track {
        record_lyrics_drawn(ui.ctx(), LyricsLastDrawn { track_id: t.id.clone(), t: None, now: ui.input(|i| i.time), playing: app.playing(), footer: foot.clone() });
    }
    unison_footer_draw(app, ui, track, lyrics, &foot, true);
}

/// The flow footer drawn from a footer value already resolved: live
/// (`run` set) or the tab-switch old panel's frozen snapshot, which
/// neither re-syncs the footer nor runs a chip action.
fn unison_footer_draw(app: &mut App, ui: &mut Ui, track: Option<&crate::model::Track>, lyrics: Option<&Lyrics>, foot: &karaoke::Footer, run: bool) {
    let dim = |a: u8| Color32::from_white_alpha(a);
    if let Some(c) = lyrics.and_then(|l| l.unison.as_ref()).filter(|_| foot.unison) {
        unison_credit(ui, c);
    } else if lyrics.is_some() {
        ui.label(egui::RichText::new(format!("Lyrics provided by {}", foot.provider)).font(theme::regular(11.5)).color(dim(180)));
    }
    if let Some(conf) = &foot.confidence {
        ui.label(egui::RichText::new(format!("confidence: {}", conf.trim())).font(theme::regular(10.5)).color(dim(160)));
    }
    if foot.unison && lyrics.is_some() {
        ui.label(egui::RichText::new("Unison Community License（非営利・オープンソース向け無料提供）").font(theme::regular(10.5)).color(dim(138)));
    }
    if let Some(line) = foot.blocked_line() {
        ui.label(egui::RichText::new(line).font(theme::regular(11.5)).color(dim(205)));
    }
    let chips = foot.chips();
    if chips.is_empty() {
        return;
    }
    ui.add_space(8.0);
    let mut action = None;
    ui.horizontal_wrapped(|ui| {
        ui.spacing_mut().item_spacing = vec2(8.0, 6.0);
        for chip in &chips {
            let fg = if chip.active { chip.active_col } else { dim(215) };
            let fg = if chip.disabled { fg.gamma_multiply(0.55) } else { fg };
            let bg = if chip.active { chip.active_col.gamma_multiply(0.18) } else { dim(20) };
            let bd = if chip.active { chip.active_col.gamma_multiply(0.50) } else { dim(40) };
            let g = ui.painter().layout_no_wrap(chip.label.clone(), theme::semibold(11.5), fg);
            let size = vec2(14.0 + 6.0 + g.size().x + 20.0, karaoke::FOOTER_CHIP_H);
            let (r, resp) = ui.allocate_exact_size(size, if chip.disabled { Sense::hover() } else { Sense::click() });
            let resp = named(resp, &chip.label);
            let resp = if chip.disabled {
                match foot.blocked_line() {
                    Some(tip) => resp.on_hover_text(tip),
                    None => resp,
                }
            } else {
                resp.on_hover_cursor(egui::CursorIcon::PointingHand)
            };
            let h = if chip.disabled { 0.0 } else { theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14) };
            ui.painter().rect_filled(r, 14.0, if h > 0.0 { bg.gamma_multiply(1.0 + 0.35 * h) } else { bg });
            ui.painter().rect_stroke(r, 14.0, egui::Stroke::new(1.0, bd), egui::StrokeKind::Inside);
            super::vector::lucide(ui, chip.icon, pos2(r.left() + 16.0, r.center().y), 13.0, fg);
            ui.painter().galley(pos2(r.left() + 27.0, r.center().y - g.size().y / 2.0), g, fg);
            if !chip.disabled && resp.clicked() {
                action = Some(chip.action);
            }
        }
    });
    if run && let Some(action) = action {
        run_footer_action(app, ui.ctx(), track, lyrics, action);
    }
}

/// Gaps in the no-lyrics empty block (#35): message ->14-> search
/// ->8-> supplement (when present) ->8-> request chip; without a
/// supplement the search-to-chip gap is 16. Returns
/// (after_search, after_supplement).
fn empty_block_gaps(has_supplement: bool, has_chip: bool) -> (f32, f32) {
    match (has_supplement, has_chip) {
        (true, true) => (8.0, 8.0),
        (true, false) => (8.0, 0.0),
        (false, true) => (16.0, 0.0),
        (false, false) => (0.0, 0.0),
    }
}

/// Left edge that centres an item of `item_w` in `container`.
fn centered_left(container: Rect, item_w: f32) -> f32 {
    container.center().x - item_w / 2.0
}

/// The no-lyrics request chip and its supplement line, centred on the
/// same centre line as the message and search button (#35). Only the
/// empty state uses this; the lyrics-present footer is unchanged.
fn unison_empty_footer(app: &mut App, ui: &mut Ui, track: Option<&crate::model::Track>) {
    let foot = footer_snapshot(app, ui.ctx(), track, None);
    if let Some(t) = track {
        record_lyrics_drawn(ui.ctx(), LyricsLastDrawn { track_id: t.id.clone(), t: None, now: ui.input(|i| i.time), playing: app.playing(), footer: foot.clone() });
    }
    unison_empty_footer_draw(app, ui, track, &foot, true);
}

/// The empty-state footer from a resolved footer value; frozen
/// (`run` unset) for the tab-switch old panel.
fn unison_empty_footer_draw(app: &mut App, ui: &mut Ui, track: Option<&crate::model::Track>, foot: &karaoke::Footer, run: bool) {
    let dim = |a: u8| Color32::from_white_alpha(a);
    let supplement = foot.blocked_line().map(|s| s.to_owned());
    let chips = foot.chips();
    let (after_search, after_supplement) = empty_block_gaps(supplement.is_some(), !chips.is_empty());
    if after_search > 0.0 {
        ui.add_space(after_search);
    }
    if let Some(line) = &supplement {
        ui.label(egui::RichText::new(line).font(theme::regular(11.5)).color(dim(205)));
        if after_supplement > 0.0 {
            ui.add_space(after_supplement);
        }
    }
    let mut action = None;
    for chip in &chips {
        let fg = if chip.active { chip.active_col } else { dim(215) };
        let fg = if chip.disabled { fg.gamma_multiply(0.55) } else { fg };
        let bg = if chip.active { chip.active_col.gamma_multiply(0.18) } else { dim(20) };
        let bd = if chip.active { chip.active_col.gamma_multiply(0.50) } else { dim(40) };
        let g = ui.painter().layout_no_wrap(chip.label.clone(), theme::semibold(11.5), fg);
        let size = vec2(14.0 + 6.0 + g.size().x + 20.0, karaoke::FOOTER_CHIP_H);
        // Centre on the panel's centre line, whatever the chip state.
        let avail = ui.available_rect_before_wrap();
        let left = centered_left(avail, size.x);
        let r = Rect::from_min_size(pos2(left, avail.top()), size);
        let resp = ui.interact(r, ui.scope_id().with(("empty-chip", &chip.label)), if chip.disabled { Sense::hover() } else { Sense::click() });
        let resp = named(resp, &chip.label);
        let resp = if chip.disabled {
            match foot.blocked_line() {
                Some(tip) => resp.on_hover_text(tip),
                None => resp,
            }
        } else {
            resp.on_hover_cursor(egui::CursorIcon::PointingHand)
        };
        let h = if chip.disabled { 0.0 } else { theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14) };
        ui.painter().rect_filled(r, 14.0, if h > 0.0 { bg.gamma_multiply(1.0 + 0.35 * h) } else { bg });
        ui.painter().rect_stroke(r, 14.0, egui::Stroke::new(1.0, bd), egui::StrokeKind::Inside);
        super::vector::lucide(ui, chip.icon, pos2(r.left() + 16.0, r.center().y), 13.0, fg);
        ui.painter().galley(pos2(r.left() + 27.0, r.center().y - g.size().y / 2.0), g, fg);
        ui.allocate_exact_size(vec2(avail.width(), size.y), Sense::hover());
        if !chip.disabled && resp.clicked() {
            action = Some(chip.action);
        }
    }
    if run && let Some(action) = action {
        run_footer_action(app, ui.ctx(), track, None, action);
    }
}

/// Modal dialog for reporting an issue with Unison lyrics (5 standard Unison reason codes + optional details).
pub(super) fn unison_report_modal(app: &mut App, ctx: &egui::Context) {
    let Some((lyrics_id, mut reason, mut details)) = app.unison_report.clone() else { return };
    let mut keep_open = true;
    let mut submit = false;
    let screen = ctx.content_rect();
    egui::Area::new(egui::Id::unique("unison-report-modal-scrim"))
        .order(egui::Order::Foreground)
        .fixed_pos(screen.min)
        .show(ctx, |ui| {
            let scrim = ui.allocate_rect(screen, Sense::click());
            ui.painter().rect_filled(screen, 0.0, theme::shade(0.55));
            if scrim.clicked() {
                keep_open = false;
            }
        });
    egui::Window::new("歌詞の問題を報告")
        .id(egui::Id::unique("unison-report-modal"))
        .order(egui::Order::Foreground)
        .collapsible(false)
        .resizable(false)
        .anchor(egui::Align2::CENTER_CENTER, Vec2::ZERO)
        .fixed_size(vec2(340.0, 0.0))
        .show(ctx, |ui| {
            ui.label(egui::RichText::new("報告理由を選択してください").font(theme::regular(13.0)).color(theme::text_dim()));
            ui.add_space(8.0);
            for r in crate::unison::ReportReason::ALL {
                if ui.radio(reason == r, r.label_ja()).clicked() {
                    reason = r;
                }
            }
            ui.add_space(8.0);
            ui.label(egui::RichText::new("詳細（任意）").font(theme::regular(12.5)).color(theme::text_dim()));
            ui.add(egui::TextEdit::multiline(&mut details).desired_rows(2).desired_width(f32::INFINITY));
            ui.add_space(12.0);
            ui.horizontal(|ui| {
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.button("送信").clicked() {
                        submit = true;
                        keep_open = false;
                    }
                    if ui.button("キャンセル").clicked() {
                        keep_open = false;
                    }
                });
            });
        });
    if submit {
        app.unison.report_lyrics(lyrics_id, reason, (!details.trim().is_empty()).then_some(details), ctx.clone());
        app.unison_report = None;
    } else if keep_open {
        app.unison_report = Some((lyrics_id, reason, details));
    } else {
        app.unison_report = None;
    }
}

/// Two-column integrated Now Playing layout: left column with cover + full player controls
/// (title, download + heart, mode switches, seek bar, transport, volume) with idle fade-out,
/// and right column with uncluttered synced lyrics / Up next / Related.
#[allow(clippy::too_many_arguments)]
fn integrated_body(
    app: &mut App,
    ui: &mut Ui,
    now: f64,
    hero_active: bool,
    content_fade: f32,
    content_rise: f32,
    art_dx: f32,
    art_alpha: f32,
    sheet_id: egui::Id,
) -> Option<super::np_gesture::GestureZones> {
    let track = app.current().cloned()?;
    let heard = app.playing_track().cloned().unwrap_or_else(|| track.clone());
    let look = app.look();
    let area = ui.max_rect();
    let accent = app.accent_color();
    let notch = super::titlebar::notch_shown(ui.ctx());
    let cursor_swipe = look.now_playing.cursor_swipe;

    let top_pad = if notch { 40.0 } else if app.fullscreen { 18.0 } else { 14.0 };
    let left_w = desktop_np_left_width(area.width());
    let split_x = area.left() + left_w;
    let left_pane_split = Rect::from_min_max(area.min, pos2(split_x, area.bottom()));
    let right_pane = Rect::from_min_max(pos2(split_x, area.top()), area.max);

    // Allow unselected mode (`NpTab::Art`): smoothly glides the artwork column to the window center.
    let panel_open = app.np_tab != NpTab::Art;
    let last_tab_id = egui::Id::unique("np-int-last-right-tab");
    if panel_open {
        ui.ctx().data_mut(|d| d.insert_temp(last_tab_id, app.np_tab));
    }
    let panel_tab = if panel_open { app.np_tab } else { ui.ctx().data(|d| d.get_temp::<NpTab>(last_tab_id)).unwrap_or(NpTab::Lyrics) };
    let panel_p = ui.ctx().animate_bool_with_time(egui::Id::unique("np-int-panel-open"), panel_open, 0.42 * theme::speed());
    if panel_p > 0.0 && panel_p < 1.0 {
        ui.ctx().request_repaint();
    }
    let glide = panel_p * panel_p * (3.0 - 2.0 * panel_p);
    let centered_w = left_w.min(area.width() * 0.56).max(340.0).min(area.width());
    let centered_pane = Rect::from_center_size(area.center(), vec2(centered_w, area.height()));
    let left_pane = Rect::from_min_max(
        centered_pane.min.lerp(left_pane_split.min, glide),
        centered_pane.max.lerp(left_pane_split.max, glide),
    );

    let top_row_h = 34.0;
    let left_top = Rect::from_min_size(pos2(area.left() + 18.0, area.top() + top_pad), vec2(area.width() - 36.0, top_row_h));
    // Drag handle centered above the thumbnail (`left_pane.center().x`) near the titlebar band so
    // it never collides with right-pane lyrics/queue tabs, while `overlay` splits `drag_area` around it.
    let handle_x = left_pane.center().x;
    let handle_y = if app.fullscreen { area.top() + top_pad + 17.0 } else { (area.top() + super::titlebar::HEIGHT * 0.5).max(left_top.center().y) };
    let handle_rect = Rect::from_center_size(pos2(handle_x, handle_y), vec2(120.0, 26.0));
    ui.ctx().data_mut(|d| d.insert_temp(egui::Id::unique("np-handle-rect"), handle_rect));
    let header_band = left_top;
    let right_gap = super::titlebar::right_gap(ui.ctx(), header_band, 0.0);
    let top_right_end = area.right() - 18.0 - right_gap;
    let top_right_buttons = Rect::from_min_max(pos2(top_right_end - 160.0, header_band.top()), pos2(top_right_end, header_band.bottom()));

    let mini_bar_pad = if app.keep_mini_in_np { super::shell::NP_MINI_BAR_CLEARANCE } else { 18.0 };
    let left_body_top = left_top.bottom().max(handle_rect.bottom()) + 6.0;
    let left_body = Rect::from_min_max(pos2(left_pane.left() + 18.0, left_body_top), pos2(left_pane.right() - 18.0, left_pane.bottom() - mini_bar_pad));
    let title_px = look.now_playing.title_px.clamp(18.0, 26.0);
    let artist_px = look.now_playing.artist_px.clamp(13.0, 17.0);
    let title_font = theme::bold(title_px);
    let artist_font = theme::regular(artist_px);
    // #33: a rolling title reserves one line; a title overflowing only
    // within the 4pt start margin wraps and reserves the wrapped
    // height; animation off keeps the wrapped height. The title row is
    // drawn at the active width and, while idle, at the artwork width
    // (`integrated_idle_geom` interpolates between them), so the
    // judgement covers both widths, each with its own wrapped height:
    // a title that fits or rolls at the active width can still be a
    // margin overflow at the idle width and would wrap out of a
    // one-line reservation there. Both widths are decided by the
    // layout itself, so iterate the layout until the reserved height
    // and the widths it was judged at agree (the reserved height then
    // never changes with idle). If the two heights would alternate,
    // keep the wrapped height so nothing is clipped.
    let title_single = ui.painter().layout_no_wrap(track.title.clone(), title_font.clone(), Color32::WHITE);
    let mut title_roll_h = widgets::galley_wrapped(ui, &track.title, title_font.clone(), Color32::WHITE, (left_body.width() - 32.0 - INTEGRATED_RIGHT_ICONS_W).max(120.0), 2).size().y;
    let mut lay = integrated_left_layout(left_body, look.cover.max_px.unwrap_or(380.0), title_roll_h, artist_px * 1.4);
    let reserve_for = |lay: &IntegratedLeftLayout| {
        let active_w = (lay.controls_w - INTEGRATED_RIGHT_ICONS_W).max(120.0);
        let idle_w = lay.cover.width().max(120.0);
        let wrapped_active_h = widgets::galley_wrapped(ui, &track.title, title_font.clone(), Color32::WHITE, active_w, 2).size().y;
        let wrapped_idle_h = widgets::galley_wrapped(ui, &track.title, title_font.clone(), Color32::WHITE, idle_w, 2).size().y;
        title_reserve_h_both_widths(title_single.size().x, active_w, idle_w, title_single.size().y, wrapped_active_h, wrapped_idle_h, theme::anim_off())
    };
    for _ in 0..3 {
        let want_h = reserve_for(&lay);
        if (want_h - title_roll_h).abs() < 0.01 {
            break;
        }
        title_roll_h = want_h;
        lay = integrated_left_layout(left_body, look.cover.max_px.unwrap_or(380.0), title_roll_h, artist_px * 1.4);
    }
    {
        let want_h = reserve_for(&lay);
        if want_h > title_roll_h {
            title_roll_h = want_h;
            lay = integrated_left_layout(left_body, look.cover.max_px.unwrap_or(380.0), title_roll_h, artist_px * 1.4);
        }
    }

    let art = lay.cover;
    let side = art.width();
    let cs = &look.cover;
    let radius = cs.radius_pct.map_or(cs.radius, |p| p * side).clamp(0.0, side / 2.0);
    let px = (side * ui.ctx().pixels_per_point()) as u32;
    set_hero_target(ui.ctx(), art, radius, px);

    let cx = left_body.center().x;
    let left_x = cx - lay.controls_w / 2.0;
    let right_x = cx + lay.controls_w / 2.0;
    let controls_zone = Rect::from_min_max(pos2(left_x - 8.0, lay.title_y - 6.0), pos2(right_x + 8.0, lay.bottom_y + 12.0));
    let idle_dragging = ui.ctx().dragged_id().is_some() || art_dx.abs() > 0.5;
    // #34: with the mini player always shown, the integrated player
    // holds its idle look; exceptions (tabs, ..., close, votes,
    // fullscreen, artwork) stay usable below.
    let idle_lock = app.keep_mini_in_np && !app.window_hidden;
    // It holds while the artwork flies as well, or the controls would
    // show for as long as Now playing takes to open and close (#379).
    let idle_step = if idle_lock || (!hero_active && look.now_playing.integrated_idle_secs > 0.0) {
        update_idle_state(
            ui.ctx(),
            now,
            look.now_playing.integrated_idle_secs,
            app.playing(),
            idle_dragging,
            art,
            &[controls_zone, left_top, top_right_buttons],
            idle_lock,
        )
    } else {
        IdleStep::default()
    };

    let active_title_max = (lay.controls_w - INTEGRATED_RIGHT_ICONS_W).max(120.0);
    let title_g_active = widgets::galley_wrapped(ui, &track.title, title_font.clone(), Color32::WHITE, active_title_max, 2);
    let artist_line = track.artist_line();
    let subtitle = match track.album.as_ref().filter(|a| !a.name.trim().is_empty()) {
        Some(album) if !artist_line.is_empty() => format!("{artist_line} • {}", album.name),
        Some(album) => album.name.clone(),
        None => artist_line.clone(),
    };
    let sub_color = Color32::from_white_alpha(178);
    let sub_g_active = widgets::galley(ui, &subtitle, artist_font.clone(), sub_color, lay.controls_w);
    let geom = integrated_idle_geom(art, radius, cx, lay.controls_w, lay.seek_cy, title_g_active.size().x, sub_g_active.size().x, idle_step.idle_t, true);
    let interactive_controls = geom.seek_interactive && !idle_step.consume_wake_click;
    let ctl_opacity = content_fade * geom.controls_alpha;

    // Keep the top-right notch clean: left-to-right ([👍] -> [👎] for Unison) -> [⋯] -> [Fullscreen].
    // The notch allocates right to left, so the buttons below are allocated
    // in the reverse of that visual order (fullscreen first, upvote last);
    // allocating in visual order would mirror the column.
    let unison_credit_hdr = active_unison_credit(app).filter(|c| c.lyrics_id.is_some());
    if notch && app.np_open && !ui.is_sizing_pass() && (geom.controls_alpha > 0.02 || idle_lock) {
        use super::titlebar::{NOTCH_BUTTON, Side, notch_button, notch_ui};
        let (fs_glyph, fs_name) = if app.fullscreen { (icon::SHRINK, crate::tr!("player-exit-full-screen")) } else { (icon::EXPAND, crate::tr!("player-full-screen")) };
        let vote_extra = if unison_credit_hdr.is_some() { NOTCH_BUTTON.x * 2.0 + 8.0 } else { 0.0 };
        if let Some(mut n) = notch_ui(ui, Side::End, NOTCH_BUTTON.x * 2.0 + 4.0 + vote_extra) {
            n.multiply_opacity(if idle_lock { content_fade } else { ctl_opacity });
            if interactive_controls || idle_lock {
                if notch_button(&mut n, fs_glyph, 15.0, fs_name, false).clicked() {
                    let fs = !app.fullscreen;
                    app.set_fullscreen(ui.ctx(), fs);
                }
                n.add_space(4.0);
                options_menu(app, &mut n, &heard, true, true);
                if let Some(ref uc) = unison_credit_hdr {
                    n.add_space(4.0);
                    let (down_r, _) = n.allocate_exact_size(NOTCH_BUTTON, Sense::hover());
                    n.add_space(2.0);
                    let (up_r, _) = n.allocate_exact_size(NOTCH_BUTTON, Sense::hover());
                    paint_unison_header_votes(app, &mut n, up_r, down_r, true, uc);
                }
            }
        }
    }

    // ------------------------------------------------------------------ Top Header Row (Left close/handle + Right … -> Fullscreen)
    // Close / ... / votes / fullscreen are idle-lock exceptions (#34).
    let hdr_opacity = if idle_lock { content_fade } else { ctl_opacity };
    let hdr_interactive = interactive_controls || idle_lock;
    if hdr_opacity > 0.01 {
        let mut tui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-int-left-top")).max_rect(left_top.translate(vec2(0.0, content_rise * 0.5))));
        tui.multiply_opacity(hdr_opacity);
        let mac_gap = super::titlebar::left_gap(tui.ctx(), tui.max_rect(), 0.0);
        let close_r = Rect::from_center_size(pos2(left_top.left() + mac_gap + 17.0, left_top.center().y), Vec2::splat(34.0));
        if hdr_interactive {
            let mut close_ui = tui.new_child(egui::UiBuilder::new().max_rect(close_r));
            if icon_button(&mut close_ui, icon::CHEVRON_DOWN, 20.0, crate::tr!("ui-close-now-playing"), false).clicked() {
                app.np_open = false;
                if app.fullscreen {
                    app.set_fullscreen(ui.ctx(), false);
                }
            }
        } else {
            widgets::icon_at(&tui, close_r.center(), icon::CHEVRON_DOWN, 20.0, Color32::from_white_alpha(190));
        }

        let pill_r = Rect::from_center_size(pos2(handle_x, handle_y), vec2(38.0, 4.0));
        let mut handle_ui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-int-handle")).max_rect(handle_rect.translate(vec2(0.0, content_rise * 0.5))));
        handle_ui.multiply_opacity(hdr_opacity);
        if interactive_controls {
            let ph = theme::anim_bool(handle_ui.ctx(), handle_ui.scope_id().with("h"), handle_ui.rect_contains_pointer(handle_rect), 0.14);
            handle_ui.painter().rect_filled(pill_r.translate(vec2(0.0, content_rise * 0.5)), 2.0, Color32::from_white_alpha(((0.26 + 0.28 * ph) * 255.0) as u8));
        } else {
            handle_ui.painter().rect_filled(pill_r.translate(vec2(0.0, content_rise * 0.5)), 2.0, Color32::from_white_alpha(64));
        }

        // Top-right header buttons when not in notch mode: left-to-right ([👍] -> [👎]) -> […] -> [Fullscreen].
        if !notch {
            let mut rtop = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-int-right-top")).max_rect(top_right_buttons.translate(vec2(0.0, content_rise * 0.5))));
            rtop.multiply_opacity(hdr_opacity);
            let cy = top_right_buttons.center().y + content_rise * 0.5;
            let (opt_r, fs_r, vote_rs) = classic_header_rects(top_right_end, cy, unison_credit_hdr.is_some());
            let (fg, fname) = if app.fullscreen { (icon::SHRINK, crate::tr!("player-exit-full-screen")) } else { (icon::EXPAND, crate::tr!("player-full-screen")) };
            if hdr_interactive {
                let mut opt_ui = rtop.new_child(egui::UiBuilder::new().max_rect(opt_r));
                options_menu(app, &mut opt_ui, &heard, true, false);
                let mut fs_ui = rtop.new_child(egui::UiBuilder::new().max_rect(fs_r));
                if icon_button(&mut fs_ui, fg, 18.0, fname, false).clicked() {
                    let fs = !app.fullscreen;
                    app.set_fullscreen(ui.ctx(), fs);
                }
            } else {
                widgets::icon_at(&rtop, opt_r.center(), icon::ELLIPSIS_VERTICAL, 18.0, Color32::from_white_alpha(190));
                widgets::icon_at(&rtop, fs_r.center(), fg, 18.0, Color32::from_white_alpha(190));
            }
            if let (Some(uc), Some((up_r, down_r))) = (&unison_credit_hdr, vote_rs) {
                paint_unison_header_votes(app, &mut rtop, up_r, down_r, hdr_interactive, uc);
            }
        }
    }

    // ------------------------------------------------------------------ Artwork Carousel (PageView showing adjacent covers)
    let cover_id = paint_artwork_carousel(
        app,
        ui,
        left_pane,
        art,
        radius,
        px,
        now,
        &track,
        art_dx,
        hero_active,
        cursor_swipe,
        geom.controls_alpha,
        "np-int-art",
    );

    // ------------------------------------------------------------------ Controls & Title/Artist below artwork
    let times = song_times(app, &track);
    let dy = content_rise;
    let seek_rect_dy = geom.seek_rect.translate(vec2(0.0, dy));
    let mut excluded_rects = vec![top_right_buttons, seek_rect_dy];
    if panel_p > 0.15 {
        excluded_rects.push(right_pane);
    }
    {
        let ctl_rect = Rect::from_min_max(pos2(left_body.left(), art.top()), pos2(left_body.right(), lay.bottom_y + 16.0)).translate(vec2(0.0, dy));
        let mut cui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-int-controls")).max_rect(ctl_rect));
        if content_fade < 1.0 {
            cui.multiply_opacity(content_fade);
        }

        // 1. Title, left-aligned at the controls' left edge (slides to art.left() as idle_t -> 1.0).
        // Overflowing titles roll on one line (#33); animation off wraps.
        let title_g = widgets::galley_wrapped(&cui, &track.title, title_font.clone(), Color32::WHITE, geom.title_max_w, 2);
        let title_pos = pos2(geom.title_x, lay.title_y + dy);
        let title_rect = Rect::from_min_size(title_pos, vec2(geom.title_max_w, title_roll_h));
        set_title_rect(cui.ctx(), title_rect);
        if !paint_title_roll(&cui, title_rect, &track.title, title_font, Color32::WHITE, &track.id, now, "np-title-roll-int", app.playing(), app.window_hidden, title_roll_h > title_single.size().y + 0.01) {
            cui.painter().galley(title_pos, title_g.clone(), Color32::WHITE);
        }

        // Add to playlist + Download + Heart buttons, as in Compact: fade out
        // with controls_alpha. Add to playlist is always shown; signed out, the
        // action itself answers with the sign-in toast.
        if geom.controls_alpha > 0.01 {
            let mut btn_ui = cui.new_child(egui::UiBuilder::new().max_rect(ctl_rect));
            btn_ui.multiply_opacity(geom.controls_alpha);
            let title_cy = lay.title_y + dy + title_roll_h / 2.0;

            let pl_center = pos2(right_x - 92.0, title_cy);
            let pl_r = Rect::from_center_size(pl_center, Vec2::splat(34.0));
            if interactive_controls {
                excluded_rects.push(pl_r);
                let mut pl_child = btn_ui.new_child(egui::UiBuilder::new().max_rect(pl_r));
                if icon_button(&mut pl_child, icon::LIST_PLUS, 17.0, crate::tr!("ui-add-playlist"), false).clicked() {
                    app.actions.push(Action::AddToPlaylist(vec![heard.clone()]));
                }
            } else {
                widgets::icon_at(&btn_ui, pl_center, icon::LIST_PLUS, 17.0, Color32::from_white_alpha(200));
            }

            let dl_center = pos2(right_x - 54.0, title_cy);
            let dl_r = Rect::from_center_size(dl_center, Vec2::splat(34.0));
            let downloaded = crate::downloads::file_for(&heard);
            let dl_glyph = if downloaded.is_some() { icon::CHECK } else { icon::DOWNLOAD };
            let dl_label = if downloaded.is_some() { crate::tr!("widget-show-in-folder") } else { crate::tr!("settings-download") };
            if interactive_controls {
                excluded_rects.push(dl_r);
                let mut dl_child = btn_ui.new_child(egui::UiBuilder::new().max_rect(dl_r));
                if icon_button(&mut dl_child, dl_glyph, 17.0, dl_label, downloaded.is_some()).clicked() {
                    match downloaded {
                        Some(path) => crate::downloads::show_file(&path),
                        None => app.actions.push(Action::Download(heard.clone())),
                    }
                }
            } else {
                widgets::icon_at(&btn_ui, dl_center, dl_glyph, 17.0, Color32::from_white_alpha(200));
            }

            let liked = app.heard_liked();
            let heart_center = pos2(right_x - 16.0, title_cy);
            let lr = Rect::from_center_size(heart_center, Vec2::splat(36.0));
            if interactive_controls {
                excluded_rects.push(lr);
                let lresp = btn_ui.interact(lr, btn_ui.scope_id().with(("int-like", &heard.id, app.generation)), Sense::click());
                let like_name = if liked { crate::tr!("ui-unlike") } else { crate::tr!("ui-like") };
                let lresp = named(lresp, like_name).on_hover_cursor(egui::CursorIcon::PointingHand);
                let gesture = super::ratings::like_gesture(&btn_ui, &lresp, (), liked, None);
                let lresp = if gesture.hint { lresp } else { lresp.on_hover_text(like_name) };
                let lh = theme::anim_bool(btn_ui.ctx(), lresp.id.with("h"), lresp.hovered(), 0.15);
                let pop = theme::anim_bool(btn_ui.ctx(), ("int-liked", &heard.id), liked, 0.3);
                btn_ui.painter().circle_filled(heart_center, 18.0, theme::glass(0.10 * lh));
                let h_size = 20.0 * (1.0 + 0.08 * lh) * (1.0 + 0.22 * (pop * std::f32::consts::PI).sin());
                let idle_c = theme::lerp_color(Color32::from_white_alpha(200), Color32::WHITE, lh);
                let outline = theme::lerp_color(idle_c, theme::RED, pop);
                super::ratings::unlike_heart(&btn_ui, heart_center, h_size, pop, outline, theme::RED, gesture.progress);
                if gesture.hint {
                    super::ratings::unlike_hint(&btn_ui, &lresp);
                }
                if gesture.activate && let Some(action) = app.heard_like_action(!liked) {
                    app.actions.push(action);
                }
            } else {
                let pop = if liked { 1.0 } else { 0.0 };
                let outline = if liked { theme::RED } else { Color32::from_white_alpha(200) };
                super::ratings::unlike_heart(&btn_ui, heart_center, 20.0, pop, outline, theme::RED, 0.0);
            }
        }

        // 2. Artist • Album subtitle (slides smoothly to art.left() when idle).
        let sub_y = lay.artist_y + dy;
        let sub_x = geom.subtitle_x;
        let sub_max_w = geom.subtitle_max_w;
        if !interactive_controls {
            let sub_g = widgets::galley(&cui, &subtitle, artist_font, sub_color, sub_max_w);
            cui.painter().galley(pos2(sub_x, sub_y), sub_g, sub_color);
        } else if let Some(album) = track.album.as_ref().filter(|a| !a.name.trim().is_empty() && !artist_line.is_empty()) {
            let art_g = widgets::galley(&cui, &artist_line, artist_font.clone(), sub_color, sub_max_w);
            let sep_g = widgets::galley(&cui, " • ", artist_font.clone(), sub_color, 40.0);
            let room_album = (sub_max_w - art_g.size().x - sep_g.size().x).max(0.0);
            if room_album >= 40.0 {
                let alb_g = widgets::galley(&cui, &album.name, artist_font.clone(), sub_color, room_album);
                let total_w = art_g.size().x + sep_g.size().x + alb_g.size().x;
                let _ = total_w;
                let start_x = egui::lerp(left_x..=art.left(), geom.eased_t);
                widgets::linked_text(&cui, pos2(start_x, sub_y), &artist_line, &track.artists, artist_font.clone(), sub_color, art_g.size().x + 2.0, &mut app.actions);
                cui.painter().galley(pos2(start_x + art_g.size().x, sub_y), sep_g.clone(), sub_color);
                let ax = start_x + art_g.size().x + sep_g.size().x;
                let (ar, _) = widgets::text_at_elided(&cui, pos2(ax, sub_y), &album.name, artist_font, sub_color, room_album);
                if let Some(id) = &album.id {
                    let resp = named(cui.interact(ar, cui.scope_id().with("int-album"), Sense::click()), &album.name).on_hover_cursor(egui::CursorIcon::PointingHand);
                    if resp.hovered() {
                        cui.painter().hline(ar.x_range(), ar.bottom(), egui::Stroke::new(1.0, sub_color));
                    }
                    if resp.clicked() {
                        app.actions.push(Action::Open(crate::model::Target::Album(id.clone())));
                    }
                }
            } else {
                widgets::linked_text(&cui, pos2(sub_x, sub_y), &artist_line, &track.artists, artist_font, sub_color, sub_max_w, &mut app.actions);
            }
        } else {
            widgets::linked_text(&cui, pos2(sub_x, sub_y), &artist_line, &track.artists, artist_font, sub_color, sub_max_w, &mut app.actions);
        }

        // 3–6. Fade-out control cluster (Mode switches, Timestamps, Transport, Volume).
        if geom.controls_alpha > 0.01 || idle_lock {
            let mut fade_ui = cui.new_child(egui::UiBuilder::new().max_rect(ctl_rect));
            fade_ui.multiply_opacity(geom.controls_alpha);

            // 3. Mode switch buttons (Lyrics / Up Next / Related).
            // Clicking the active button deselects it (`NpTab::Art`) to center the artwork column.
            let active_tab = app.np_tab;
            let modes: [(NpTab, char, &str); 3] = [
                (NpTab::Lyrics, icon::MIC_VOCAL, crate::tr!("settings-lyrics")),
                (NpTab::UpNext, icon::LIST_MUSIC, crate::tr!("ui-up-next")),
                (NpTab::Related, icon::SPARKLES, crate::tr!("player-related")),
            ];
            // Mode tabs are idle-lock exceptions (#34): drawn at full
            // strength and usable while the rest fades.
            let mode_alpha = if idle_lock { 1.0 } else { geom.controls_alpha };
            let mode_interactive = interactive_controls || idle_lock;
            let mut mode_ui = cui.new_child(egui::UiBuilder::new().max_rect(ctl_rect));
            mode_ui.multiply_opacity(mode_alpha);
            let mode_step = 56.0;
            let start_mx = cx - ((modes.len() as f32 - 1.0) * mode_step) / 2.0;
            for (i, (tab, glyph, label)) in modes.into_iter().enumerate() {
                let c = pos2(start_mx + i as f32 * mode_step, lay.tabs_cy + dy);
                let r = Rect::from_center_size(c, vec2(40.0, 34.0));
                let on = active_tab == tab;
                if mode_interactive {
                    excluded_rects.push(r);
                    let resp = named(mode_ui.interact(r, mode_ui.scope_id().with(("int-mode", i)), Sense::click()), label).on_hover_text(label).on_hover_cursor(egui::CursorIcon::PointingHand);
                    let h = theme::anim_bool(mode_ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
                    let fill_a = if on { 0.18 + 0.06 * h } else { 0.08 * h };
                    if fill_a > 0.005 {
                        mode_ui.painter().rect_filled(r, 10.0, Color32::from_white_alpha((fill_a * 255.0) as u8));
                    }
                    widgets::focus_ring(&mode_ui, &resp, r, 10.0);
                    let fg = if on { Color32::WHITE } else { Color32::from_white_alpha(((0.58 + 0.34 * h) * 255.0) as u8) };
                    widgets::icon_at(&mode_ui, c, glyph, 18.0, fg);
                    if resp.clicked() {
                        if tab == NpTab::Lyrics {
                            let on = app.np_tab != NpTab::Lyrics;
                            app.set_lyrics_explicit(on, true);
                        } else {
                            app.np_tab = if app.np_tab == tab { NpTab::Art } else { tab };
                        }
                    }
                } else {
                    if on {
                        mode_ui.painter().rect_filled(r, 10.0, Color32::from_white_alpha(46));
                    }
                    widgets::icon_at(&mode_ui, c, glyph, 18.0, if on { Color32::WHITE } else { Color32::from_white_alpha(148) });
                }
            }

            // 4b. Timestamps directly underneath active seek bar.
            if times.1 > 0.0 {
                let font = theme::regular(11.5);
                let dim = Color32::from_white_alpha(165);
                widgets::time_at(&fade_ui, pos2(left_x, lay.time_y + dy), egui::Align2::LEFT_TOP, &super::fmt_time(times.0 as u32), font.clone(), dim);
                let end_text = super::fmt_end(times.0, times.1, app.time_left);
                let end_g = widgets::time_galley(&fade_ui, &end_text, font, dim);
                let end_pos = pos2(right_x - end_g.size().x, lay.time_y + dy);
                if interactive_controls {
                    let end_hit = Rect::from_min_size(pos2(right_x - 46.0, lay.time_y + dy - 2.0), vec2(46.0, end_g.size().y + 4.0));
                    excluded_rects.push(end_hit);
                    widgets::time_toggle(&fade_ui, end_hit, end_pos, end_g, [dim, Color32::WHITE], &mut app.time_left);
                } else {
                    fade_ui.painter().galley(end_pos, end_g, dim);
                }
            }

            // 5. Transport row: Shuffle | Prev | Big White Circular Play/Pause | Next | Repeat.
            let tcy = lay.transport_cy + dy;
            let dx_outer = (lay.controls_w * 0.44).clamp(112.0, 176.0);
            let dx_inner = (lay.controls_w * 0.22).clamp(58.0, 92.0);
            let (rep_glyph, rep_on) = match app.queue.repeat {
                super::Repeat::Off => (icon::REPEAT, false),
                super::Repeat::All => (icon::REPEAT, true),
                super::Repeat::One => (icon::REPEAT_1, true),
            };
            if interactive_controls {
                excluded_rects.push(Rect::from_min_max(pos2(left_x - 8.0, tcy - 30.0), pos2(right_x + 8.0, tcy + 30.0)));
            }
            let t_btn = |ui: &mut Ui, x: f32, glyph: char, sz: f32, key: &str, label: &str, active: bool| -> bool {
                let c = pos2(x, tcy);
                let r = Rect::from_center_size(c, Vec2::splat(sz + 20.0));
                if !interactive_controls {
                    let color = if active { Color32::WHITE } else { Color32::from_white_alpha(184) };
                    widgets::icon_at(ui, c, glyph, sz, color);
                    return false;
                }
                let resp = named(ui.interact(r, ui.scope_id().with(("int-ctl", key)), Sense::click()), label).on_hover_text(label).on_hover_cursor(egui::CursorIcon::PointingHand);
                let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
                if h > 0.0 {
                    ui.painter().circle_filled(c, (sz + 18.0) / 2.0, Color32::from_white_alpha((0.12 * h * 255.0) as u8));
                }
                widgets::focus_ring(ui, &resp, r, (sz + 18.0) / 2.0);
                let press = if resp.is_pointer_button_down_on() { 0.92 } else { 1.0 + 0.08 * h };
                let color = if active { Color32::WHITE } else { Color32::from_white_alpha(((0.72 + 0.28 * h) * 255.0) as u8) };
                widgets::icon_at(ui, c, glyph, sz * press, color);
                resp.clicked()
            };
            if t_btn(&mut fade_ui, cx - dx_outer, icon::SHUFFLE, 19.0, "shuffle", crate::tr!("ui-shuffle"), app.queue.shuffled()) {
                app.toggle_shuffle();
            }
            if app.queue.shuffled() {
                fade_ui.painter().circle_filled(pos2(cx - dx_outer, tcy + 18.0), 2.2, accent);
            }
            if t_btn(&mut fade_ui, cx - dx_inner, icon::SKIP_BACK, 24.0, "prev", crate::tr!("ui-previous"), true) {
                app.prev();
            }
            let play_c = pos2(cx, tcy);
            let play_r = Rect::from_center_size(play_c, Vec2::splat(56.0));
            let playing = app.playing();
            let (pscale, clicked_play) = if interactive_controls {
                let presp = named(fade_ui.interact(play_r, fade_ui.scope_id().with("int-play"), Sense::click()), if playing { crate::tr!("ui-pause") } else { crate::tr!("ui-play") }).on_hover_cursor(egui::CursorIcon::PointingHand);
                let ph = theme::anim_bool(fade_ui.ctx(), presp.id.with("h"), presp.hovered(), 0.14);
                let sc = if presp.is_pointer_button_down_on() { 0.93 } else { 1.0 + 0.06 * ph };
                (sc, presp.clicked())
            } else {
                (1.0, false)
            };
            fade_ui.painter().circle_filled(play_c, 27.0 * pscale, Color32::WHITE);
            let glyph_c = Color32::from_gray(16);
            let morph = theme::anim_bool(fade_ui.ctx(), "int-play-morph", playing || app.buffering, 0.18);
            if app.buffering {
                let a = now as f32 * 6.0;
                fade_ui.painter().add(egui::Shape::Path(egui::epaint::PathShape::line(
                    (0..20).map(|i| {
                        let ang = a + i as f32 * 0.22;
                        play_c + vec2(ang.cos(), ang.sin()) * 10.0
                    }).collect(),
                    egui::epaint::PathStroke::new(2.5, glyph_c),
                )));
                fade_ui.ctx().request_repaint_after(std::time::Duration::from_millis(33));
            } else if morph > 0.5 {
                widgets::pause_bars(&fade_ui, play_c, 9.5 * (2.0 * morph - 1.0).max(0.4), glyph_c);
            } else {
                widgets::play_triangle(&fade_ui, play_c, 10.5 * (1.0 - 2.0 * morph).max(0.4), glyph_c);
            }
            if clicked_play {
                app.toggle();
            }
            if t_btn(&mut fade_ui, cx + dx_inner, icon::SKIP_FORWARD, 24.0, "next", crate::tr!("ui-next"), true) {
                app.next();
            }
            if t_btn(&mut fade_ui, cx + dx_outer, rep_glyph, 19.0, "repeat", crate::tr!("ui-repeat"), rep_on) {
                app.queue.repeat = app.queue.repeat.next();
            }
            if rep_on {
                fade_ui.painter().circle_filled(pos2(cx + dx_outer, tcy + 18.0), 2.2, accent);
            }

            // 6. Volume row: low speaker — horizontal slider — high speaker.
            let vcy = lay.volume_cy + dy;
            let vol = app.audio.volume();
            let low_r = Rect::from_center_size(pos2(left_x + 12.0, vcy), Vec2::splat(26.0));
            let high_r = Rect::from_center_size(pos2(right_x - 12.0, vcy), Vec2::splat(26.0));
            let slider_r = Rect::from_min_max(pos2(low_r.right() + 8.0, vcy - 10.0), pos2(high_r.left() - 8.0, vcy + 10.0));
            if interactive_controls {
                excluded_rects.push(Rect::from_min_max(pos2(low_r.left(), vcy - 14.0), pos2(high_r.right(), vcy + 14.0)));
                let low_resp = named(fade_ui.interact(low_r, fade_ui.scope_id().with("int-vol-low"), Sense::click()), if vol > 0.0 { crate::tr!("ui-mute") } else { crate::tr!("ui-unmute") }).on_hover_cursor(egui::CursorIcon::PointingHand);
                widgets::icon_at(&fade_ui, low_r.center(), if vol == 0.0 { icon::VOLUME_X } else { icon::VOLUME_1 }, 15.0, if low_resp.hovered() { Color32::WHITE } else { Color32::from_white_alpha(165) });
                if low_resp.clicked() {
                    super::mini::toggle_mute(app, &fade_ui);
                }
                super::shell::volume_slider(app, &mut fade_ui, slider_r, "int-vol");
                let high_resp = named(fade_ui.interact(high_r, fade_ui.scope_id().with("int-vol-high"), Sense::click()), crate::tr!("ui-volume")).on_hover_cursor(egui::CursorIcon::PointingHand);
                widgets::icon_at(&fade_ui, high_r.center(), icon::VOLUME_2, 15.0, if high_resp.hovered() { Color32::WHITE } else { Color32::from_white_alpha(165) });
                if high_resp.clicked() {
                    app.audio.set_volume((vol + 0.1).clamp(0.0, 1.0));
                }
            } else {
                widgets::icon_at(&fade_ui, low_r.center(), if vol == 0.0 { icon::VOLUME_X } else { icon::VOLUME_1 }, 15.0, Color32::from_white_alpha(165));
                widgets::icon_at(&fade_ui, high_r.center(), icon::VOLUME_2, 15.0, Color32::from_white_alpha(165));
            }
        }

        // 4a. Seek bar: interactive while active, fading cleanly into the thumbnail's bottom
        // rounded edge (`4.5pt` flush fill inside the rounded corners) as controls fade out.
        if geom.controls_alpha > 0.02 {
            let mut seek_ui = cui.new_child(egui::UiBuilder::new().max_rect(ctl_rect));
            seek_ui.multiply_opacity(geom.controls_alpha);
            if interactive_controls {
                let seek_id = seek_ui.scope_id().with("np-int-seek");
                let active_seek_rect = Rect::from_center_size(pos2(cx, lay.seek_cy + dy), vec2(lay.controls_w, 18.0));
                seek_line(app, &mut seek_ui, active_seek_rect, seek_id, times, Color32::WHITE);
            }
        }
        let edge_alpha = ((geom.eased_t - 0.35) / 0.65).clamp(0.0, 1.0) * content_fade * art_alpha;
        if edge_alpha > 0.01 && !hero_active {
            paint_art_bottom_edge_seek(&cui, art.translate(vec2(art_dx, 0.0)), radius, 4.5, times, edge_alpha);
        }
    }

    // ------------------------------------------------------------------ Right Pane (slides/fades out when NpTab::Art)
    if panel_p > 0.005 {
        let right_top_y = if notch { right_pane.top() + top_pad } else { header_band.bottom() + 8.0 };
        let panel_slide_x = 48.0 * (1.0 - glide);
        let panel_bottom_pad = if app.keep_mini_in_np { super::shell::NP_MINI_BAR_CLEARANCE } else { 16.0 };
        let panel_r = Rect::from_min_max(pos2(right_pane.left() + 24.0, right_top_y), pos2(right_pane.right() - 24.0, right_pane.bottom() - panel_bottom_pad))
            .translate(vec2(panel_slide_x, content_rise));

        // Animated panel crossfade (Lyrics / Up Next / Related).
        for (tab, key) in [(NpTab::Lyrics, "np-int-tab-lyrics"), (NpTab::UpNext, "np-int-tab-upnext"), (NpTab::Related, "np-int-tab-related")] {
            let w = ui.ctx().animate_bool_with_time(egui::Id::unique(key), panel_tab == tab, 0.35 * theme::speed());
            if w > 0.0 && w < 1.0 {
                ui.ctx().request_repaint();
            }
            let vis = if panel_tab == tab { theme::ease_out((w - 0.25) / 0.75) } else { ((w - 0.35) / 0.65).clamp(0.0, 1.0) };
            if vis <= 0.001 {
                continue;
            }
            let rise = if panel_tab == tab { 14.0 * (1.0 - vis) } else { 0.0 };
            let r = panel_r.translate(vec2(0.0, rise));
            let mut rui = ui.new_child(egui::UiBuilder::new().max_rect(r));
            rui.set_clip_rect(panel_r.intersect(ui.clip_rect()));
            rui.multiply_opacity(content_fade * vis * glide);
            match tab {
                NpTab::Lyrics => lyrics_panel(app, &mut rui, r, now, false, true),
                NpTab::Related => { super::related::panel(app, &mut rui, now, None); },
                _ => { super::shell::queue_list(app, &mut rui, "np"); }
            }
        }
    }

    Some(super::np_gesture::GestureZones {
        sheet_rect: area,
        art_rect: art,
        handle_rect,
        fullscreen: app.fullscreen,
        allow_up_drawer: false,
        excluded: excluded_rects,
        sheet_id,
        cover_id,
    })
}

/// The queue sheet's playback dock (seek bar + transport, one unit) as
/// the sheet travels: Peek -> Half interpolates its centre Y from the
/// player stage's to the Half band's and scales it 1.0 -> 0.84 with no
/// fade and all five buttons; Half -> Full rises it 48pt while fading
/// out, as the Full header's play button fades in.
/// Returns `(centre_y, scale, alpha)`.
fn dock_geom(peek_center_y: f32, half_center_y: f32, sheet_v: f32) -> (f32, f32, f32) {
    let v = sheet_v.clamp(0.0, 1.0);
    if v <= 0.5 {
        let t = v * 2.0;
        (egui::lerp(peek_center_y..=half_center_y, t), egui::lerp(1.0..=0.84, t), 1.0)
    } else {
        let t = (v - 0.5) * 2.0;
        (half_center_y - 48.0 * t, 0.84, 1.0 - t)
    }
}

/// The Compact transport row, one drawing for the player stage and the
/// queue sheet's dock: shuffle / previous / play / next / repeat around
/// `(cx, cy)`, every offset and size multiplied by `scale` (the dock's
/// Peek -> Half shrink). Returns the row's rect for gesture exclusion.
#[allow(clippy::too_many_arguments)]
fn compact_transport(app: &mut App, ui: &mut Ui, cx: f32, cy: f32, scale: f32, interactive: bool, accent: Color32, controls_w: f32, play_rad: f32) -> Rect {
    let dx_outer = (controls_w * 0.43).clamp(88.0, 152.0) * scale;
    let dx_inner = (controls_w * 0.22).clamp(48.0, 82.0) * scale;
    let (rep_glyph, rep_on) = match app.queue.repeat {
        super::Repeat::Off => (icon::REPEAT, false),
        super::Repeat::All => (icon::REPEAT, true),
        super::Repeat::One => (icon::REPEAT_1, true),
    };
    let btn = |ui: &mut Ui, x: f32, glyph: char, sz: f32, key: &str, label: &str, active: bool| -> bool {
        let c = pos2(x, cy);
        let sz = sz * scale;
        let r = Rect::from_center_size(c, Vec2::splat(sz + 16.0 * scale));
        if !interactive {
            widgets::icon_at(ui, c, glyph, sz, if active { Color32::WHITE } else { Color32::from_white_alpha(180) });
            return false;
        }
        let resp = named(ui.interact(r, ui.scope_id().with(("cmp-ctl", key)), Sense::click()), label).on_hover_cursor(egui::CursorIcon::PointingHand);
        let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
        if h > 0.0 {
            ui.painter().circle_filled(c, (sz + 14.0 * scale) / 2.0, Color32::from_white_alpha((0.12 * h * 255.0) as u8));
        }
        widgets::icon_at(ui, c, glyph, sz, if active { Color32::WHITE } else { Color32::from_white_alpha(((0.72 + 0.28 * h) * 255.0) as u8) });
        resp.clicked()
    };
    if btn(ui, cx - dx_outer, icon::SHUFFLE, 17.5, "shuffle", crate::tr!("ui-shuffle"), app.queue.shuffled()) {
        app.toggle_shuffle();
    }
    if app.queue.shuffled() {
        ui.painter().circle_filled(pos2(cx - dx_outer, cy + 16.0 * scale), 2.0 * scale, accent);
    }
    if btn(ui, cx - dx_inner, icon::SKIP_BACK, 22.0, "prev", crate::tr!("ui-previous"), true) {
        app.prev();
    }
    let play_c = pos2(cx, cy);
    let play_r = Rect::from_center_size(play_c, Vec2::splat((play_rad * 2.0 + 4.0) * scale));
    let playing = app.playing();
    let clicked_play = if interactive {
        named(ui.interact(play_r, ui.scope_id().with("cmp-play"), Sense::click()), if playing { crate::tr!("ui-pause") } else { crate::tr!("ui-play") })
            .on_hover_cursor(egui::CursorIcon::PointingHand)
            .clicked()
    } else {
        false
    };
    ui.painter().circle_filled(play_c, play_rad * scale, Color32::WHITE);
    let glyph_c = Color32::from_gray(16);
    if playing || app.buffering {
        widgets::pause_bars(ui, play_c, 8.5 * scale, glyph_c);
    } else {
        widgets::play_triangle(ui, play_c, 9.5 * scale, glyph_c);
    }
    if clicked_play {
        app.toggle();
    }
    if btn(ui, cx + dx_inner, icon::SKIP_FORWARD, 22.0, "next", crate::tr!("ui-next"), true) {
        app.next();
    }
    if btn(ui, cx + dx_outer, rep_glyph, 17.5, "repeat", crate::tr!("ui-repeat"), rep_on) {
        app.queue.repeat = app.queue.repeat.next();
    }
    if rep_on {
        ui.painter().circle_filled(pos2(cx + dx_outer, cy + 16.0 * scale), 2.0 * scale, accent);
    }
    Rect::from_min_max(pos2(cx - dx_outer - 26.0 * scale, cy - 26.0 * scale), pos2(cx + dx_outer + 26.0 * scale, cy + 26.0 * scale))
}

/// The live Compact sheet panel, recording its scroll offset for a
/// later tab switch's old-panel snapshot. The queue history reset is
/// consumed only here, once the expansion is confirmed at Half or
/// above and the sheet is not closing.
#[allow(clippy::too_many_arguments)]
fn draw_compact_panel_live(app: &mut App, ui: &mut Ui, tab: NpTab, rect: Rect, now: f64, track_id: &str, spring_target: f32, sheet_v: f32, closing: bool) {
    match tab {
        NpTab::Lyrics => lyrics_panel(app, ui, rect, now, false, true),
        NpTab::Related => {
            let offset = super::related::panel(app, ui, now, None);
            record_panel_scroll(ui.ctx(), NpTab::Related, offset);
        }
        _ => {
            let reset = queue_reset_consume_ready(spring_target, sheet_v, tab, closing) && app.compact_queue_reset.take(track_id);
            let offset = super::shell::queue_list_reset(app, ui, "np", reset, None);
            record_panel_scroll(ui.ctx(), NpTab::UpNext, offset);
        }
    }
}

/// The tab-switch old panel, drawn only from its frozen snapshot:
/// saved scroll offset under a transition-only scroll id, frozen
/// lyrics time/footer, and no fetch, clock, footer-sync, or action
/// side effects.
fn draw_compact_panel_snapshot(app: &mut App, ui: &mut Ui, tr: &TabTransition, rect: Rect, now: f64) {
    match tr.from {
        NpTab::Lyrics => {
            if let Some(snap) = &tr.lyrics {
                lyrics_panel_snapshot(app, ui, rect, snap, tr.scroll);
            }
        }
        NpTab::Related => {
            super::related::panel(app, ui, now, Some(tr.scroll));
        }
        _ => {
            super::shell::queue_list_reset(app, ui, "np", false, Some(tr.scroll));
        }
    }
}

/// Mobile-faithful 1-column Now Playing layout modeled after Kotone mobile
/// (`full_screen_player_screen.dart`), active whenever responsive mode switches to Compact:
/// - Artwork stage: PageView 3-card artwork carousel, left-aligned title + download/heart,
///   mobile quick-action icon row, capsule seek bar, transport row, volume bar with stable
///   bottom clearance (`NP_MINI_BAR_CLEARANCE`) for the bottom mini-bar, and `"次に再生"` peek pill.
/// - 3-stage Queue/Related sheet (Peek -> Half full-bleed art + sheet -> Full mini header + sheet).
/// - Immersive Lyrics stage: 48x48 compact header + full karaoke lyrics + Unison footer card.
#[allow(clippy::too_many_arguments)]
fn compact_integrated_body(
    app: &mut App,
    ui: &mut Ui,
    now: f64,
    hero_active: bool,
    content_fade: f32,
    content_rise: f32,
    art_dx: f32,
    art_alpha: f32,
    sheet_id: egui::Id,
) -> Option<super::np_gesture::GestureZones> {
    let track = app.current().cloned()?;
    let heard = app.playing_track().cloned().unwrap_or_else(|| track.clone());
    let look = app.look();
    let area = ui.max_rect();
    let accent = app.accent_color();
    let notch = super::titlebar::notch_shown(ui.ctx());
    let cursor_swipe = look.now_playing.cursor_swipe;
    let unison_credit_hdr = active_unison_credit(app).filter(|c| c.lyrics_id.is_some());
    if std::mem::take(&mut app.compact_sheet_close_pending) {
        if app.compact_np_tab != NpTab::Art && app.compact_closing_tab.is_none() {
            app.compact_closing_tab = Some(app.compact_np_tab);
        }
        set_compact_sheet_target(ui.ctx(), 0.0);
    }
    if std::mem::take(&mut app.compact_sheet_open_full_pending) {
        app.compact_closing_tab = None;
        set_compact_sheet_target(ui.ctx(), 1.0);
    }
    app.compact_queue_reset.discard_other(&track.id);

    // Unified titlebar vertical rhythm matching Desktop (`titlebar::HEIGHT = 56pt`).
    let top_pad = if notch { 40.0 } else { 14.0 };
    let top_row_h = 34.0;
    let header_row = Rect::from_min_size(pos2(area.left() + 14.0, area.top() + top_pad), vec2((area.width() - 28.0).max(180.0), top_row_h));
    let right_gap = super::titlebar::right_gap(ui.ctx(), header_row, 0.0);
    let top_right_end = header_row.right() - right_gap;
    let has_votes = unison_credit_hdr.is_some();
    let top_right_w = if has_votes { 114.0 } else { 42.0 };
    let top_right_buttons = Rect::from_min_max(pos2(top_right_end - top_right_w, header_row.top()), pos2(top_right_end, header_row.bottom()));
    // Drag handle centered above thumbnail near the titlebar (`overlay` splits `drag_area`
    // around `np-handle-rect`). On ultra-narrow windows where `⋮` nears horizontal center,
    // tuck the handle just below the titlebar row so it never touches `⋮`.
    let base_handle_y = if app.fullscreen { header_row.center().y } else { (area.top() + super::titlebar::HEIGHT * 0.5).max(header_row.center().y) };
    let handle_y = if !notch && top_right_buttons.left() < area.center().x + 26.0 {
        header_row.bottom() + 4.0
    } else {
        base_handle_y
    };
    let handle_rect = Rect::from_center_size(pos2(area.center().x, handle_y), vec2(108.0, 24.0));
    ui.ctx().data_mut(|d| d.insert_temp(egui::Id::unique("np-handle-rect"), handle_rect));

    // Advance continuous 3-stage Queue/Related sheet spring (`0.0 = Peek`, `0.5 = Half`, `1.0 = Full`).
    let mut spring = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
    let spring_moving = spring.step(now, theme::anim_off());
    if spring_moving {
        ui.ctx().request_repaint_after(std::time::Duration::from_millis(16));
    }
    ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), spring));
    let mut sheet_v = spring.v;

    // Lyrics is a sheet tab like the queue (#30): the same spring opens
    // it, to Full only. At Peek with the lyrics tab picked (a PC-side ON
    // reservation, or a display switch) the player stage shows and the
    // sheet stays shut until the lyrics button or an up-swipe opens it.
    // Drawing follows the display tab: while closing, the tab it
    // started closing from, until Peek; the logical tab may already
    // be Art. At Peek the closing record and any tab-switch residual
    // are dropped, so a reopen starts clean.
    if sheet_v <= 0.02 {
        app.compact_closing_tab = None;
        clear_tab_transition(ui.ctx());
    }
    let active_tab = compact_display_tab(app.compact_np_tab, app.compact_closing_tab, sheet_v);
    let closing_sheet = app.compact_closing_tab.is_some() && sheet_v > 0.02;
    let is_lyrics_tab = active_tab == NpTab::Lyrics;
    let mut is_drawer = sheet_v > 0.02;
    let mut is_player = !is_drawer;

    let artist_line = track.artist_line();
    let subtitle = match track.album.as_ref().filter(|a| !a.name.trim().is_empty()) {
        Some(album) if !artist_line.is_empty() => format!("{artist_line} • {}", album.name),
        Some(album) => album.name.clone(),
        None => artist_line.clone(),
    };
    let sub_color = Color32::from_white_alpha(180);
    let times = song_times(app, &track);

    // Responsive type scale (steps down smoothly on narrower/shorter windows down to 320x480).
    let ts = compact_type_scale(area.width(), area.height());
    let title_font = theme::bold(ts.title);
    let artist_font = theme::regular(ts.artist);

    // Bottom peek bar space (drag handle + "次の曲" label); Compact NP NEVER renders the PC bottom mini-bar.
    let peek_bar_h = if area.height() < 540.0 { 36.0 } else { 48.0 };
    let body_top = header_row.bottom().max(handle_rect.bottom()) + 4.0;
    let body_rect = Rect::from_min_max(
        pos2(area.left() + 18.0, body_top),
        pos2(area.right() - 18.0, (area.bottom() - peek_bar_h - 6.0).max(body_top + 220.0)),
    );

    // Single Source of Truth: determine `controls_w` and `title_max_w` ONCE, measure actual
    // wrapped `title_g` and `sub_g`, and pass their real heights into `compact_player_layout`
    // so every downstream row shifts cleanly when a long title wraps (including trailing "ー").
    let controls_w = (body_rect.width() - 12.0).clamp(220.0, 380.0);
    let title_max_w = (controls_w - COMPACT_RIGHT_ICONS_W).max(96.0);
    let title_g = widgets::galley_wrapped(ui, &track.title, title_font.clone(), Color32::WHITE, title_max_w, 2);
    let sub_g = widgets::galley(ui, &subtitle, artist_font.clone(), sub_color, controls_w);
    let title_single = ui.painter().layout_no_wrap(track.title.clone(), title_font.clone(), Color32::WHITE);
    let title_roll_h = title_reserve_h(title_single.size().x, title_max_w, title_single.size().y, title_g.size().y, theme::anim_off());
    let lay = compact_player_layout(
        body_rect,
        controls_w,
        (body_rect.width() - 12.0).clamp(140.0, 356.0),
        title_roll_h,
        sub_g.size().y.max(ts.artist * 1.25),
    );
    let art = lay.cover;
    let side = art.width();
    let cs = &look.cover;
    let radius = cs.radius_pct.map_or(cs.radius, |p| p * side).clamp(0.0, side / 2.0);
    let px = (side * ui.ctx().pixels_per_point()) as u32;

    // A sheet drag that crosses a stage boundary changes which widget is on
    // screen (peek bar <-> sheet handle / morph artwork). egui keeps the
    // dragged id of the widget the drag started on even after that widget
    // leaves the screen, so the follow-up cannot key off the dragged id
    // alone: it supplements the pointer delta only while the start widget
    // is absent from the current stage (its own handler applies the delta
    // while it is present, so the delta is never applied twice), and it
    // stops following altogether when the drag was aborted with Escape
    // (egui clears the dragged id while the pointer is still down). See
    // `sheet_drag_follow`. Snap on release (or on abort) so a drag let go
    // mid-morph still settles on the nearest stage instead of freezing
    // between stages.
    if spring.dragging {
        let dragged = match ui.ctx().dragged_id() {
            None => SheetDragged::None,
            Some(id) if id == ui.scope_id().with("cmp-drw-art") => SheetDragged::Sheet(SheetDragWidget::MorphArt),
            Some(id) if id == egui::Id::unique("cmp-drw-sheet").with("sh-handle") => SheetDragged::Sheet(SheetDragWidget::SheetHandle),
            Some(id) if id == egui::Id::unique("np-cmp-peek").with("peek-bar") => SheetDragged::Sheet(SheetDragWidget::PeekBar),
            Some(_) => SheetDragged::Other,
        };
        let (down, released, dy, vy, escape) = ui.input(|i| {
            (
                i.pointer.primary_down(),
                i.pointer.primary_released(),
                i.pointer.delta().y,
                i.pointer.velocity().y,
                i.key_pressed(egui::Key::Escape),
            )
        });
        let follow = sheet_drag_follow(dragged, sheet_stage_widgets(is_drawer, false, hero_active), escape);
        if released {
            spring.dragging = false;
            spring.target = snap_compact_sheet(active_tab, spring.v, vy, spring.start_stage);
            if spring.target <= 0.01 {
                close_compact_sheet(app, ui.ctx());
            } else {
                restore_closing_tab(app);
                if spring.start_stage < 0.25 && app.compact_np_tab == NpTab::UpNext {
                    app.compact_queue_reset.arm(&track.id);
                }
            }
            ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), spring));
            ui.ctx().request_repaint();
        } else if follow == SheetDragFollow::Cancelled {
            // Aborted drag: do not keep following the still-down pointer.
            // Settle on the nearest stage from where the sheet is now.
            spring.dragging = false;
            spring.target = snap_compact_sheet(active_tab, spring.v, 0.0, spring.start_stage);
            if spring.target <= 0.01 {
                close_compact_sheet(app, ui.ctx());
            } else {
                restore_closing_tab(app);
                if spring.start_stage < 0.25 && app.compact_np_tab == NpTab::UpNext {
                    app.compact_queue_reset.arm(&track.id);
                }
            }
            ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), spring));
            ui.ctx().request_repaint();
        } else if down && dy != 0.0 && follow == SheetDragFollow::Supplement {
            let g = compact_sheet_geom(area, header_row.bottom(), art, radius, spring.v, is_lyrics_tab);
            spring.v = apply_sheet_drag_dy(spring.v, dy, g.peek_sheet_top, g.half_sheet_top, g.full_sheet_top);
            sheet_v = spring.v;
            is_drawer = sheet_v > 0.02;
            is_player = !is_drawer;
            ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), spring));
            ui.ctx().request_repaint();
        }
    }
    if is_player {
        set_hero_target(ui.ctx(), art, radius, px);
    }

    let cx = body_rect.center().x;
    let left_x = cx - controls_w / 2.0;
    let right_x = cx + controls_w / 2.0;
    let action_cy = lay.tabs_cy;
    let seek_cy = lay.seek_cy;
    let time_y = lay.time_y;
    let transport_cy = lay.transport_cy;
    let volume_cy = lay.volume_cy;
    let controls_zone = Rect::from_min_max(pos2(left_x - 6.0, lay.title_y - 6.0), pos2(right_x + 6.0, volume_cy + 18.0));

    let idle_dragging = ui.ctx().dragged_id().is_some() || art_dx.abs() > 0.5;
    let idle_step = if is_player && !hero_active && look.now_playing.integrated_idle_secs > 0.0 {
        update_idle_state(
            ui.ctx(),
            now,
            look.now_playing.integrated_idle_secs,
            app.playing(),
            idle_dragging,
            art,
            &[controls_zone, header_row, handle_rect],
            false,
        )
    } else {
        IdleStep::default()
    };

    // Compact disables idle title widening (`allow_title_widen = false`) so the measured wrap height stays invariant.
    let geom = integrated_idle_geom(art, radius, cx, controls_w, seek_cy, title_g.size().x, sub_g.size().x, idle_step.idle_t, false);
    let interactive_controls = !is_player || (geom.seek_interactive && !idle_step.consume_wake_click);
    let ctl_opacity = content_fade * if is_player { geom.controls_alpha } else { 1.0 };

    // Top-right notch controls: ([👍] -> [👎]) -> [⋯] — NO fullscreen button in Compact mode.
    // Allocated right to left, so in reverse visual order.
    if notch && app.np_open && !ui.is_sizing_pass() && ctl_opacity > 0.02 && !(is_drawer && sheet_v >= 0.75) {
        use super::titlebar::{NOTCH_BUTTON, Side, notch_button, notch_ui};
        let vote_extra = if unison_credit_hdr.is_some() { NOTCH_BUTTON.x * 2.0 + 6.0 } else { 0.0 };
        if let Some(mut n) = notch_ui(ui, Side::End, NOTCH_BUTTON.x + vote_extra) {
            n.multiply_opacity(ctl_opacity);
            if interactive_controls {
                if notch_button(&mut n, icon::ELLIPSIS_VERTICAL, 16.0, crate::tr!("ui-song-options"), false).clicked() {
                    app.mobile_sheet = Some(super::mobile_sheet::MobileSheet::NowPlayingOptions {
                        track: heard.clone(),
                    });
                }
                if let Some(ref uc) = unison_credit_hdr {
                    n.add_space(4.0);
                    let (down_r, _) = n.allocate_exact_size(NOTCH_BUTTON, Sense::hover());
                    n.add_space(2.0);
                    let (up_r, _) = n.allocate_exact_size(NOTCH_BUTTON, Sense::hover());
                    paint_unison_header_votes(app, &mut n, up_r, down_r, true, uc);
                }
            }
        }
    }

    let mut excluded_rects = vec![top_right_buttons];

    // ------------------------------------------------------------------ 3-Stage Queue / Related Sheet (Peek / Half / Full)
    if is_drawer {
        // The morph starts from the measured player artwork square (`art`),
        // so Peek -> Half -> Full is one image on one interpolation path.
        let g = compact_sheet_geom(area, header_row.bottom(), art, radius, sheet_v, is_lyrics_tab);
        let sheet_open_blend = g.t_peek_to_half;
        let full_t = g.t_half_to_full;

        // The player stage's meta and controls fade out under the morph as
        // the sheet leaves Peek (mobile's `metaFade = 1 - v / 0.22`), instead
        // of vanishing the frame the drawer takes over. Paint only: input
        // belongs to the morph artwork and the sheet above them.
        let meta_fade = (1.0 - sheet_v / 0.22).clamp(0.0, 1.0) * content_fade;
        if meta_fade > 0.02 && !hero_active {
            let mut mui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("cmp-drw-meta")).max_rect(area));
            mui.multiply_opacity(meta_fade);
            mui.painter().galley(pos2(left_x, lay.title_y), title_g.clone(), Color32::WHITE);
            mui.painter().galley(pos2(left_x, lay.artist_y), sub_g.clone(), sub_color);
            let qstep = (controls_w / 3.0).clamp(56.0, 108.0);
            for (i, glyph) in [icon::MIC_VOCAL, icon::LIST_MUSIC, icon::SPARKLES].into_iter().enumerate() {
                let c = pos2(cx + (i as f32 - 1.0) * qstep, action_cy);
                mui.painter().rect_filled(Rect::from_center_size(c, vec2(44.0, 32.0)), 11.0, Color32::from_white_alpha(20));
                widgets::icon_at(&mui, c, glyph, 17.5, Color32::from_white_alpha(200));
            }
            // The seek bar and transport are not part of this fade: the
            // dock below carries them from Peek to Half without fading.
            widgets::icon_at(&mui, pos2(left_x + 12.0, volume_cy), icon::VOLUME_1, 14.0, Color32::from_white_alpha(165));
            widgets::icon_at(&mui, pos2(right_x - 12.0, volume_cy), icon::VOLUME_2, 14.0, Color32::from_white_alpha(165));
        }

        // The one morphing cover: player square (Peek) -> full-width crop
        // banner (Half) -> 40x40 thumb (Full), aspect-preserved via
        // `paint_cover_fill_rounded` (its crop follows the rect's aspect, so
        // the crop interpolates with the same `t`). It is never faded in:
        // at Peek it is exactly where the carousel artwork was, and the
        // carousel itself is not drawn in this stage, so there is no double
        // image. Only the banner's top/bottom fades grow with the sheet.
        if !hero_active {
            widgets::paint_cover_fill_rounded(ui, g.morph_art, &track.thumbs, g.morph_radius, content_fade, 0.0);
            if full_t < 0.90 {
                let a = (1.0 - full_t) * content_fade * sheet_open_blend;
                let top_fade = Rect::from_min_max(g.morph_art.min, pos2(g.morph_art.right(), g.morph_art.top() + g.morph_art.height() * 0.36));
                super::shell::smooth_vgradient(ui.painter(), top_fade, theme::shade(0.55 * a), Color32::TRANSPARENT);
                let bot_h = 88.0_f32.min(g.morph_art.height() * 0.65);
                let bot_fade = Rect::from_min_max(pos2(g.morph_art.left(), g.morph_art.bottom() - bot_h), g.morph_art.max);
                super::shell::smooth_vgradient(ui.painter(), bot_fade, Color32::TRANSPARENT, theme::shade(0.78 * a));
            }
            let art_resp = ui.interact(g.morph_art, ui.scope_id().with("cmp-drw-art"), Sense::click_and_drag()).on_hover_cursor(egui::CursorIcon::PointingHand);
            if art_resp.drag_started_by(egui::PointerButton::Primary) {
                let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                sp.dragging = true;
                sp.start_stage = if sp.v >= 0.75 { 1.0 } else if sp.v >= 0.25 { 0.5 } else { 0.0 };
                ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
            } else if art_resp.dragged_by(egui::PointerButton::Primary) {
                let dy = ui.input(|i| i.pointer.delta().y);
                let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                sp.dragging = true;
                sp.v = apply_sheet_drag_dy(sp.v, dy, g.peek_sheet_top, g.half_sheet_top, g.full_sheet_top);
                ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
                ui.ctx().request_repaint();
            } else if art_resp.drag_stopped_by(egui::PointerButton::Primary) {
                let vy = ui.input(|i| i.pointer.velocity().y);
                let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                sp.dragging = false;
                sp.target = snap_compact_sheet(active_tab, sp.v, vy, sp.start_stage);
                ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
                if sp.target <= 0.01 {
                    close_compact_sheet(app, ui.ctx());
                } else {
                    restore_closing_tab(app);
                    if sp.start_stage < 0.25 && app.compact_np_tab == NpTab::UpNext {
                        app.compact_queue_reset.arm(&track.id);
                    }
                }
            } else if art_resp.clicked() {
                close_compact_sheet(app, ui.ctx());
            }
        }

        // Half-stage meta: title/artist cleanly above `morph_art.bottom() - 16`.
        // It arrives late in the Peek -> Half leg, once the player meta
        // above has faded and the banner has room for it (`meta_fade`'s
        // counterpart; the dock below does not fade with either).
        let half_ctl_a = (((sheet_v - 0.18) / 0.32).clamp(0.0, 1.0) * (1.0 - full_t * 1.65)).clamp(0.0, 1.0) * content_fade;
        if half_ctl_a > 0.02 && !is_lyrics_tab && g.morph_art.bottom() < g.half_sheet_top - 24.0 {
            let meta_w = (area.width() - 32.0).max(80.0);
            let tg = widgets::galley(ui, &track.title, theme::bold(15.5), Color32::WHITE, meta_w);
            let ag = widgets::galley(ui, &artist_line, theme::regular(12.5), sub_color, meta_w);
            let meta_bottom = g.morph_art.bottom() - 16.0;
            let ag_y = meta_bottom - ag.size().y;
            let tg_y = ag_y - tg.size().y - 2.0;
            let meta_c = theme::with_alpha(Color32::WHITE, half_ctl_a);
            let sub_c = theme::with_alpha(sub_color, half_ctl_a);
            ui.painter().galley(pos2(area.left() + 16.0, tg_y), tg, meta_c);
            ui.painter().galley(pos2(area.left() + 16.0, ag_y), ag, sub_c);
        }

        // The playback dock: seek bar and the five-button transport as
        // one unit travelling Peek -> Half (centre Y interpolated, scale
        // 1.0 -> 0.84, no fade, no button swap) and Half -> Full (48pt
        // rise while fading out). Its Half landing is the old Half band:
        // seek flush on the banner's bottom edge, transport below it.
        {
            let peek_center = (seek_cy + transport_cy) * 0.5;
            let half_seek_cy = g.half_art_r.bottom();
            let half_transport_cy = ((half_seek_cy + 12.0) + (g.half_sheet_top - 4.0)) * 0.5;
            let half_center = (half_seek_cy + half_transport_cy) * 0.5;
            let (dock_center, dock_scale, dock_alpha) = dock_geom(peek_center, half_center, sheet_v);
            let dock_a = dock_alpha * content_fade;
            if dock_a > 0.02 && !hero_active {
                let half_gap = (transport_cy - seek_cy) * 0.5 * dock_scale;
                let dock_seek_cy = dock_center - half_gap;
                let dock_transport_cy = dock_center + half_gap;
                let seek_w = egui::lerp(controls_w..=area.width(), g.t_peek_to_half);
                let dock_seek_r = Rect::from_center_size(pos2(area.center().x, dock_seek_cy), vec2(seek_w, 24.0));
                excluded_rects.push(dock_seek_r);
                let interactive = dock_alpha > 0.5;
                let mut dui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("cmp-drw-dock")).max_rect(area));
                dui.multiply_opacity(dock_a);
                if interactive {
                    let seek_id = dui.scope_id().with("cmp-dock-seek");
                    seek_line(app, &mut dui, dock_seek_r, seek_id, times, Color32::WHITE);
                } else if times.1 > 0.0 {
                    let frac = (times.0 / times.1).clamp(0.0, 1.0);
                    dui.painter().line_segment([pos2(dock_seek_r.left(), dock_seek_cy), pos2(dock_seek_r.right(), dock_seek_cy)], egui::Stroke::new(4.0, Color32::from_white_alpha(64)));
                    dui.painter().line_segment([pos2(dock_seek_r.left(), dock_seek_cy), pos2(dock_seek_r.left() + seek_w * frac, dock_seek_cy)], egui::Stroke::new(4.0, Color32::WHITE));
                }
                let play_rad = if body_rect.height() < 430.0 { 22.0 } else { 25.0 };
                let trans_r = compact_transport(app, &mut dui, area.center().x, dock_transport_cy, dock_scale, interactive, accent, controls_w, play_rad);
                excluded_rects.push(trans_r);
            }
        }

        // Sheet geometry and handle input, registered before the mini
        // player below so the mini player's buttons and info part win
        // the part of the handle band they overlap at Full (see
        // `interact_sheet_handle`). The sheet's painting and the handle
        // handler stay with the sheet section further down.
        let sheet_r = Rect::from_min_max(pos2(area.left(), g.sheet_top), area.max);
        excluded_rects.push(sheet_r);
        let (handle_offset, body_gap, divider_a) = sheet_below_top_geom(full_t);
        let mini_top = g.full_art_r.top() - 8.0;
        let sh_top = egui::lerp(sheet_r.top()..=mini_top, full_t);
        let sh_hit = Rect::from_min_size(pos2(sheet_r.left(), sh_top), vec2(sheet_r.width(), 26.0));
        excluded_rects.push(sh_hit);
        let sh_resp = interact_sheet_handle(ui, sheet_r, sh_hit);

        // Tab row geometry, computed before the mini player so its button
        // group can share the tab row's right edge; the tab row drawing
        // further down reuses this same rect.
        let tab_y = sheet_r.top() + handle_offset;
        let tab_row = Rect::from_min_size(pos2(sheet_r.left() + 14.0, tab_y), vec2((sheet_r.width() - 28.0).max(160.0), 36.0));

        // Full-stage top mini player, one part for every tab (#30): the
        // 40x40 thumb the artwork morphs into, semibold 14 title + 12
        // artist, and fixed right slots [vote up][vote down][...][play].
        // Votes show only on the lyrics tab; their slot stays reserved
        // so the other buttons never shift. A horizontal swipe skips
        // tracks, a vertical drag drags the sheet, a click closes it.
        // The row sits below the header, so it need not dodge the window
        // buttons like `top_right_end` does; its right edge matches the
        // tab row's close chevron instead (#178). In the classic title
        // bar form the container's top edge (46pt) overlaps the 56pt
        // window-button band by 10pt, but no interact rect is registered
        // in that strip: the button rects are centred on the thumb
        // (cy 74pt) and start at 57pt, below the band, and the window
        // buttons themselves are drawn last on the foreground layer
        // (`titlebar::window_buttons`), so they keep their input.
        let full_hdr_a = ((full_t - 0.45) / 0.55).clamp(0.0, 1.0) * content_fade;
        if full_hdr_a > 0.02 {
            let mini_r = Rect::from_min_max(
                pos2(area.left() + 14.0, g.full_art_r.top() - 8.0),
                pos2(tab_row.right(), g.full_art_r.bottom() + 8.0),
            );
            let mut hui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("cmp-full-mini")).max_rect(mini_r));
            hui.multiply_opacity(full_hdr_a);
            let cy = mini_r.center().y;
            let end = mini_r.right();
            let (opt_r, vote_rs, play_r) = compact_mini_player_rects(tab_row.right(), cy, has_votes);
            excluded_rects.push(opt_r);
            excluded_rects.push(play_r);
            if let Some((up_r, down_r)) = vote_rs {
                excluded_rects.push(up_r);
                excluded_rects.push(down_r);
            }
            if compact_header_icon(&mut hui, opt_r, icon::ELLIPSIS_VERTICAL, 18.0, crate::tr!("ui-song-options")).clicked() {
                app.mobile_sheet = Some(super::mobile_sheet::MobileSheet::NowPlayingOptions {
                    track: heard.clone(),
                });
            }
            if is_lyrics_tab
                && let (Some(uc), Some((up_r, down_r))) = (&unison_credit_hdr, vote_rs)
            {
                paint_unison_header_votes(app, &mut hui, up_r, down_r, true, uc);
            }
            let playing = app.playing();
            if compact_header_icon(&mut hui, play_r, if playing || app.buffering { icon::PAUSE } else { icon::PLAY }, 19.0, if playing { crate::tr!("ui-pause") } else { crate::tr!("ui-play") }).clicked() {
                app.toggle();
            }
            // Thumb + meta: swipe / drag / click, as the old lyrics bar.
            let swipe_id = egui::Id::unique("cmp-full-mini-swipe");
            let (swipe_dx, swipe_dy, swipe_axis) = ui.ctx().data(|d| d.get_temp::<(f32, f32, u8)>(swipe_id)).unwrap_or_default();
            let (visual_dx, visual_fade) = if swipe_axis == 1 { lyrics_swipe_visual(swipe_dx) } else { (0.0, 1.0) };
            let reserve = if has_votes { 152.0 } else { 80.0 };
            let info_r = Rect::from_min_max(g.full_art_r.min, pos2((end - reserve).max(g.full_art_r.right() + 40.0), g.full_art_r.bottom()));
            excluded_rects.push(info_r);
            let info_resp = hui.interact(info_r, hui.scope_id().with("cmp-full-mini-info"), Sense::click_and_drag()).on_hover_cursor(egui::CursorIcon::PointingHand);
            let tw = (info_r.right() - g.full_art_r.right() - 12.0).max(40.0);
            let title_c = Color32::WHITE.gamma_multiply(visual_fade);
            let sub_c = sub_color.gamma_multiply(visual_fade);
            let tg = widgets::galley(&hui, &track.title, theme::semibold(14.0), title_c, tw);
            let ag = widgets::galley(&hui, &artist_line, theme::regular(12.0), sub_c, tw);
            hui.painter().galley(pos2(g.full_art_r.right() + 10.0 + visual_dx, cy - 17.0), tg, title_c);
            hui.painter().galley(pos2(g.full_art_r.right() + 10.0 + visual_dx, cy + 2.0), ag, sub_c);
            if info_resp.drag_started_by(egui::PointerButton::Primary) {
                let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                sp.start_stage = if sp.v >= 0.75 { 1.0 } else if sp.v >= 0.25 { 0.5 } else { 0.0 };
                ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
            } else if info_resp.dragged_by(egui::PointerButton::Primary) {
                let d = hui.input(|i| i.pointer.delta());
                let (dx, dy, mut axis) = (swipe_dx + d.x, swipe_dy + d.y, swipe_axis);
                if axis == 0 {
                    axis = match lyrics_bar_axis(dx, dy) {
                        Some(true) => 1,
                        Some(false) => 2,
                        None => 0,
                    };
                }
                if axis == 2 {
                    let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                    sp.dragging = true;
                    sp.v = apply_sheet_drag_dy(sp.v, d.y, g.peek_sheet_top, g.half_sheet_top, g.full_sheet_top);
                    ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
                }
                ui.ctx().data_mut(|d| d.insert_temp(swipe_id, (dx, dy, axis)));
                ui.ctx().request_repaint();
            } else if info_resp.drag_stopped_by(egui::PointerButton::Primary) {
                let vel = hui.input(|i| i.pointer.velocity());
                ui.ctx().data_mut(|d| d.insert_temp(swipe_id, (0.0f32, 0.0f32, 0u8)));
                if swipe_axis == 1 {
                    match lyrics_swipe_commit(swipe_dx, vel.x) {
                        Some(true) => app.next(),
                        Some(false) => app.prev(),
                        None => {}
                    }
                } else if swipe_axis == 2 {
                    let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                    sp.dragging = false;
                    sp.target = snap_compact_sheet(active_tab, sp.v, vel.y, sp.start_stage);
                    ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
                    if sp.target <= 0.01 {
                        close_compact_sheet(app, ui.ctx());
                    } else {
                        restore_closing_tab(app);
                    }
                }
            } else if info_resp.clicked() {
                close_compact_sheet(app, ui.ctx());
            }
        }

        // Rounded frosted glass bottom sheet (Queue / Related).
        let sheet_cr = egui::CornerRadius { nw: 22, ne: 22, sw: 0, se: 0 };
        // Lyrics sheet is transparent (#30): tint/frost/border fade to
        // zero on the lyrics tab and back on the others.
        let opaque_t = theme::anim_bool(ui.ctx(), "cmp-sheet-opaque", !is_lyrics_tab, 0.24);
        let tint_a = sheet_tint_alpha(active_tab, opaque_t, sheet_open_blend, content_fade);
        if tint_a > 0.01 && sheet_v >= 0.45 && crate::shader::glass_ready() && !theme::light()
            && let Some(gl) = look.app.glass.bar.or(look.app.glass.menu)
        {
            crate::shader::frost(ui.painter(), sheet_r, crate::shader::Frost { look: gl, radius: 22.0, opacity: tint_a, fade: 0.0 });
        }
        if tint_a > 0.01 {
            ui.painter().rect_filled(sheet_r, sheet_cr, Color32::from_rgba_unmultiplied(20, 20, 26, (226.0 * tint_a) as u8));
            ui.painter().rect_stroke(sheet_r, sheet_cr, egui::Stroke::new(1.0, Color32::from_white_alpha((32.0 * tint_a) as u8)), egui::StrokeKind::Inside);
        }

        let mut sui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("cmp-drw-sheet")).max_rect(sheet_r));
        sui.set_clip_rect(sheet_r.intersect(ui.clip_rect()));
        sui.multiply_opacity(content_fade);

        // 1:1 finger-tracked draggable sheet handle (Peek <-> Half <-> Full),
        // registered above before the mini player. At Full the 26pt handle
        // band overlaps the top of the 56pt mini player, the 36pt tab row
        // follows the mini player directly, and a divider line separates it
        // from the body. A handle click closes the lyrics sheet and toggles
        // Half/Full for the other tabs.
        sui.painter().rect_filled(Rect::from_center_size(pos2(sheet_r.center().x, sh_top + 10.0), vec2(38.0, 4.0)), 2.0, Color32::from_white_alpha(96));
        if sh_resp.drag_started_by(egui::PointerButton::Primary) {
            let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
            sp.dragging = true;
            sp.start_stage = if sp.v >= 0.75 { 1.0 } else if sp.v >= 0.25 { 0.5 } else { 0.0 };
            ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
        } else if sh_resp.dragged_by(egui::PointerButton::Primary) {
            let dy = sui.input(|i| i.pointer.delta().y);
            let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
            sp.dragging = true;
            sp.v = apply_sheet_drag_dy(sp.v, dy, g.peek_sheet_top, g.half_sheet_top, g.full_sheet_top);
            ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
            ui.ctx().request_repaint();
        } else if sh_resp.drag_stopped_by(egui::PointerButton::Primary) {
            let vy = sui.input(|i| i.pointer.velocity().y);
            let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
            sp.dragging = false;
            sp.target = snap_compact_sheet(active_tab, sp.v, vy, sp.start_stage);
            ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
            if sp.target <= 0.01 {
                close_compact_sheet(app, ui.ctx());
            } else {
                restore_closing_tab(app);
                if sp.start_stage < 0.25 && app.compact_np_tab == NpTab::UpNext {
                    app.compact_queue_reset.arm(&track.id);
                }
            }
        } else if sh_resp.clicked() {
            if is_lyrics_tab {
                close_compact_sheet(app, ui.ctx());
            } else {
                app.compact_queue_reset.clear();
                restore_closing_tab(app);
                let next_target = if sheet_v >= 0.75 { 0.5 } else { 1.0 };
                set_compact_sheet_target(ui.ctx(), next_target);
            }
        }

        // Sheet top tab row (Kotone mobile exact order, icons only):
        // Left: [🎤 Lyrics] [≡ Up Next] [✨ Related]   ...   Right: [Expand/Collapse] [∨ Close]
        let mut tx = tab_row.left();
        let left_tabs = [
            (NpTab::Lyrics, icon::MIC_VOCAL, crate::tr!("settings-lyrics")),
            (NpTab::UpNext, icon::LIST_MUSIC, crate::tr!("ui-up-next")),
            (NpTab::Related, icon::SPARKLES, crate::tr!("player-related")),
        ];
        for (tab, glyph, label) in left_tabs {
            let on = active_tab == tab;
            let r = Rect::from_min_size(pos2(tx, tab_row.top() + 1.0), vec2(44.0, 34.0));
            tx = r.right() + 8.0;
            let resp = named(sui.interact(r, sui.scope_id().with(("drw-itab", label)), Sense::click()), label)
                .on_hover_text(label)
                .on_hover_cursor(egui::CursorIcon::PointingHand);
            let h = theme::anim_bool(sui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
            if on {
                sui.painter().rect_filled(r, 12.0, Color32::from_white_alpha(54));
            } else if h > 0.01 {
                sui.painter().rect_filled(r, 12.0, Color32::from_white_alpha((26.0 * h) as u8));
            }
            widgets::icon_at(&sui, r.center(), glyph, 18.0, if on { Color32::WHITE } else { Color32::from_white_alpha(((0.72 + 0.28 * h) * 255.0) as u8) });
            if resp.clicked() {
                app.compact_queue_reset.clear();
                if tab_repress_closes(active_tab, tab) && !closing_sheet {
                    close_compact_sheet(app, ui.ctx());
                } else if tab == active_tab && closing_sheet {
                    // Re-pressing the tab being closed from keeps closing.
                } else if tab == NpTab::Lyrics {
                    app.compact_closing_tab = None;
                    app.compact_sheet_close_pending = false;
                    app.set_lyrics_explicit(true, false);
                    set_compact_sheet_target(ui.ctx(), 1.0);
                } else {
                    let was_closing = closing_sheet;
                    app.compact_closing_tab = None;
                    app.compact_sheet_close_pending = false;
                    app.compact_sheet_open_full_pending = false;
                    app.compact_np_tab = tab;
                    if was_closing {
                        set_compact_sheet_target(ui.ctx(), 0.5);
                    }
                }
            }
        }
        // Right side: Expand/Collapse Half<->Full + Close chevron.
        let close_drw_r = Rect::from_center_size(pos2(tab_row.right() - 16.0, tab_row.center().y), Vec2::splat(32.0));
        let exp_drw_r = Rect::from_center_size(pos2(close_drw_r.left() - 22.0, tab_row.center().y), Vec2::splat(32.0));
        let is_full = sheet_v >= 0.75;
        // Lyrics has no expand button (Full only); the single close
        // chevron is the way down (#30).
        if !is_lyrics_tab {
            if named(sui.interact(exp_drw_r, sui.scope_id().with("drw-exp"), Sense::click()), if is_full { crate::tr!("player-less") } else { crate::tr!("player-more") }).on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                app.compact_queue_reset.clear();
                restore_closing_tab(app);
                set_compact_sheet_target(ui.ctx(), if is_full { 0.5 } else { 1.0 });
            }
            widgets::icon_at(&sui, exp_drw_r.center(), if is_full { icon::CHEVRON_DOWN } else { icon::CHEVRON_UP }, 17.0, Color32::from_white_alpha(195));
        }
        if named(sui.interact(close_drw_r, sui.scope_id().with("drw-cls"), Sense::click()), crate::tr!("ui-close")).on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
            close_compact_sheet(app, ui.ctx());
        }
        widgets::icon_at(&sui, close_drw_r.center(), icon::CHEVRON_DOWN, 18.0, Color32::from_white_alpha(195));

        if divider_a > 0.01 {
            let y = tab_row.bottom() + 0.5;
            sui.painter().line_segment([pos2(sheet_r.left(), y), pos2(sheet_r.right(), y)], egui::Stroke::new(1.0, Color32::from_white_alpha((36.0 * divider_a * content_fade) as u8)));
        }
        let list_r = Rect::from_min_max(pos2(sheet_r.left() + 12.0, tab_row.bottom() + body_gap), pos2(sheet_r.right() - 12.0, sheet_r.bottom() - 8.0));
        let mut lui = sui.new_child(egui::UiBuilder::new().max_rect(list_r));
        lui.set_clip_rect(list_r.intersect(sui.clip_rect()));
        if sheet_v <= 0.22 {
            // Mid-expansion only the handle and tab row take input.
            lui.disable();
            lui.visuals_mut().disabled_alpha = 1.0;
        }
        // Tab switch animation (#31): detect the switch here, where the
        // panel is drawn, so every entry gets
        // the same motion. The old panel is drawn underneath from the
        // snapshot frozen at switch start (saved scroll offset, frozen
        // lyrics time/footer, no fetch/clock/footer-sync/action side
        // effects), disabled and with its actions discarded; the new
        // panel takes input. Closing discards the transition and the
        // previous-tab record, so a reopen shows no residual panel.
        let spring_target = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).map_or(0.0, |sp| sp.target);
        let mut transition = ui.ctx().data(|d| d.get_temp::<TabTransition>(tab_transition_id()));
        if closing_sheet {
            clear_tab_transition(ui.ctx());
            transition = None;
        } else {
            let prev = ui.ctx().data(|d| d.get_temp::<(NpTab, String)>(tab_prev_id()));
            if let Some((prev_tab, prev_track)) = &prev
                && *prev_tab != active_tab
                && prev_track == &track.id
                && sheet_v > 0.22
                && !theme::anim_off()
                && tab_switch_dir(*prev_tab, active_tab) != 0.0
            {
                let phase0 = transition
                    .as_ref()
                    .filter(|t| t.to == *prev_tab && t.track_id == track.id)
                    .map(|t| {
                        let dur = 0.24 * theme::speed() as f64;
                        let raw = ((now - t.start) / dur.max(0.001)).clamp(0.0, 1.0) as f32;
                        t.phase0 + (1.0 - t.phase0) * theme::ease_out(raw)
                    })
                    .unwrap_or(0.0);
                let lyrics = (*prev_tab == NpTab::Lyrics).then(|| capture_lyrics_snapshot(app, ui.ctx(), &track.id, now));
                transition = Some(TabTransition {
                    from: *prev_tab,
                    to: active_tab,
                    start: now,
                    phase0,
                    track_id: track.id.clone(),
                    scroll: recorded_panel_scroll(ui.ctx(), *prev_tab),
                    lyrics,
                });
                ui.ctx().data_mut(|d| d.insert_temp(tab_transition_id(), transition.clone()));
            }
            ui.ctx().data_mut(|d| d.insert_temp(tab_prev_id(), (active_tab, track.id.clone())));
        }
        let mut drawn = false;
        if let Some(tr) = &transition {
            let dur = 0.24 * theme::speed() as f64;
            let raw = ((now - tr.start) / dur.max(0.001)).clamp(0.0, 1.0) as f32;
            if tr.to != active_tab || tr.track_id != track.id || sheet_v <= 0.22 || raw >= 1.0 {
                ui.ctx().data_mut(|d| d.remove::<TabTransition>(tab_transition_id()));
            } else {
                let t = tr.phase0 + (1.0 - tr.phase0) * theme::ease_out(raw);
                let dir = tab_switch_dir(tr.from, tr.to);
                let (new_dx, new_a, old_dx, old_a) = tab_switch_geom(dir, sheet_r.width(), t);
                // Old panel first (underneath), snapshot-only.
                let old_r = list_r.translate(vec2(old_dx, 0.0));
                let mut oui = sui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("cmp-tab-old")).max_rect(old_r));
                oui.set_clip_rect(list_r.intersect(sui.clip_rect()));
                oui.multiply_opacity(old_a);
                oui.disable();
                oui.visuals_mut().disabled_alpha = 1.0;
                let acts_before = app.actions.len();
                draw_compact_panel_snapshot(app, &mut oui, tr, old_r, now);
                app.actions.truncate(acts_before);
                // New panel on top, offset and fading in, taking input.
                let new_r = list_r.translate(vec2(new_dx, 0.0));
                lui.set_clip_rect(list_r.intersect(sui.clip_rect()));
                lui.multiply_opacity(new_a);
                draw_compact_panel_live(app, &mut lui, active_tab, new_r, now, &track.id, spring_target, sheet_v, closing_sheet);
                ui.ctx().request_repaint_after(std::time::Duration::from_millis(16));
                drawn = true;
            }
        }
        if !drawn {
            draw_compact_panel_live(app, &mut lui, active_tab, list_r, now, &track.id, spring_target, sheet_v, closing_sheet);
        }

        // Header controls last, over the morph artwork and the sheet (rank 4
        // in `layers`): the close chevron, and in the classic title bar the
        // `...` options and votes too. The notch forms already drew theirs
        // on the notch layer above; the classic form used to lose its `...`
        // entirely in the drawer. Same positions as the player stage, clear
        // of the classic window buttons by `top_right_end`.
        {
            let mut tui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("cmp-drw-top")).max_rect(header_row));
            // At Full these live in the unified mini player instead.
            tui.multiply_opacity(content_fade * (1.0 - full_hdr_a));
            if sheet_v >= 0.75 {
                tui.disable();
                tui.visuals_mut().disabled_alpha = 1.0;
            }
            let close_r = Rect::from_center_size(pos2(header_row.left() + 17.0, header_row.center().y), Vec2::splat(34.0));
            excluded_rects.push(close_r);
            if compact_header_icon(&mut tui, close_r, icon::CHEVRON_DOWN, 20.0, crate::tr!("ui-close-now-playing")).clicked() {
                close_compact_sheet(app, ui.ctx());
            }
            if !notch {
                let cy = header_row.center().y;
                let (opt_r, vote_rs) = compact_header_rects(top_right_end, cy, has_votes);
                excluded_rects.push(opt_r);

                if compact_header_icon(&mut tui, opt_r, icon::ELLIPSIS_VERTICAL, 18.0, crate::tr!("ui-song-options")).clicked() {
                    app.mobile_sheet = Some(super::mobile_sheet::MobileSheet::NowPlayingOptions {
                        track: heard.clone(),
                    });
                }
                if let (Some(uc), Some((up_r, down_r))) = (&unison_credit_hdr, vote_rs) {
                    excluded_rects.push(up_r);
                    excluded_rects.push(down_r);
                    paint_unison_header_votes(app, &mut tui, up_r, down_r, true, uc);
                }
            }
        }
        return Some(super::np_gesture::GestureZones {
            sheet_rect: area,
            art_rect: Rect::NOTHING,
            handle_rect,
            fullscreen: app.fullscreen,
            allow_up_drawer: false,
            excluded: excluded_rects,
            sheet_id,
            cover_id: None,
        });
    }

    // ------------------------------------------------------------------ Main Artwork Stage (Mobile Kotone layout)
    // 3-card PageView Artwork Carousel, under the header controls.
    let cover_id = paint_artwork_carousel(
        app,
        ui,
        area,
        art,
        radius,
        px,
        now,
        &track,
        art_dx,
        hero_active,
        cursor_swipe,
        geom.controls_alpha,
        "np-cmp-art",
    );

    // Header row: left `∨`, centered handle above thumbnail near titlebar, right ([👍] -> [👎]) -> `[⋯]`. No Fullscreen button.
    // Drawn after the carousel, so the classic form's `...` stays in front of
    // the artwork (rank 4 over rank 3 in `layers`); the notch form's lives
    // on the notch layer above both.
    if ctl_opacity > 0.01 {
        let mut tui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-cmp-top")).max_rect(header_row.translate(vec2(0.0, content_rise * 0.5))));
        tui.multiply_opacity(ctl_opacity);
        let mac_gap = super::titlebar::left_gap(tui.ctx(), tui.max_rect(), 0.0);
        let close_r = Rect::from_center_size(pos2(header_row.left() + mac_gap + 17.0, header_row.center().y), Vec2::splat(34.0));
        if interactive_controls {
            excluded_rects.push(close_r);

            if compact_header_icon(&mut tui, close_r, icon::CHEVRON_DOWN, 20.0, crate::tr!("ui-close-now-playing")).clicked() {
                app.np_open = false;
                if app.fullscreen {
                    app.set_fullscreen(ui.ctx(), false);
                }
            }
        } else {
            widgets::icon_at(&tui, close_r.center(), icon::CHEVRON_DOWN, 20.0, Color32::from_white_alpha(190));
        }

        let pill_r = Rect::from_center_size(pos2(area.center().x, handle_y), vec2(36.0, 4.0));
        let mut handle_ui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-cmp-handle")).max_rect(handle_rect.translate(vec2(0.0, content_rise * 0.5))));
        handle_ui.multiply_opacity(ctl_opacity);
        let ph = if interactive_controls {
            theme::anim_bool(handle_ui.ctx(), handle_ui.scope_id().with("h"), handle_ui.rect_contains_pointer(handle_rect), 0.14)
        } else {
            0.0
        };
        handle_ui.painter().rect_filled(pill_r.translate(vec2(0.0, content_rise * 0.5)), 2.0, Color32::from_white_alpha(((0.26 + 0.28 * ph) * 255.0) as u8));

        if !notch {
            let cy = header_row.center().y;
            let (opt_r, vote_rs) = compact_header_rects(top_right_end, cy, has_votes);
            if interactive_controls {

                if compact_header_icon(&mut tui, opt_r, icon::ELLIPSIS_VERTICAL, 18.0, crate::tr!("ui-song-options")).clicked() {
                    app.mobile_sheet = Some(super::mobile_sheet::MobileSheet::NowPlayingOptions {
                        track: heard.clone(),
                    });
                }
            } else {
                widgets::icon_at(&tui, opt_r.center(), icon::ELLIPSIS_VERTICAL, 18.0, Color32::from_white_alpha(190));
            }
            if let (Some(uc), Some((up_r, down_r))) = (&unison_credit_hdr, vote_rs) {
                paint_unison_header_votes(app, &mut tui, up_r, down_r, interactive_controls, uc);
            }
        }
    }

    let dy = content_rise;
    let active_seek_rect = Rect::from_center_size(pos2(cx, seek_cy + dy), vec2(controls_w, 18.0));
    excluded_rects.push(active_seek_rect);
    {
        let ctl_rect = Rect::from_min_max(pos2(body_rect.left(), art.top()), pos2(body_rect.right(), (volume_cy + 20.0).max(body_rect.bottom()))).translate(vec2(0.0, dy));
        let mut cui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-cmp-controls")).max_rect(ctl_rect));
        if content_fade < 1.0 {
            cui.multiply_opacity(content_fade);
        }

        // Left-aligned mobile track title (exact pre-measured galley — zero wrap discrepancy!).
        let title_x = egui::lerp(left_x..=art.left(), geom.eased_t);
        let title_rect = Rect::from_min_size(pos2(title_x, lay.title_y + dy), vec2(title_max_w, title_roll_h));
        set_title_rect(cui.ctx(), title_rect);
        if !paint_title_roll(&cui, title_rect, &track.title, title_font.clone(), Color32::WHITE, &track.id, now, "np-title-roll-cmp", app.playing(), app.window_hidden, title_roll_h > title_single.size().y + 0.01) {
            cui.painter().galley(pos2(title_x, lay.title_y + dy), title_g.clone(), Color32::WHITE);
        }

        // Title row right actions: [Add to Playlist] [Download] [Heart] (`COMPACT_RIGHT_ICONS_W = 112pt`).
        if geom.controls_alpha > 0.01 {
            let mut btn_ui = cui.new_child(egui::UiBuilder::new().max_rect(ctl_rect));
            btn_ui.multiply_opacity(geom.controls_alpha);
            let title_cy = lay.title_y + dy + title_roll_h / 2.0;

            let pl_center = pos2(right_x - 88.0, title_cy);
            let pl_r = Rect::from_center_size(pl_center, Vec2::splat(32.0));
            if interactive_controls {
                excluded_rects.push(pl_r);
                let mut pl_child = btn_ui.new_child(egui::UiBuilder::new().max_rect(pl_r));
                if icon_button(&mut pl_child, icon::LIST_PLUS, 17.0, crate::tr!("ui-add-playlist"), false).clicked() {
                    app.actions.push(Action::AddToPlaylist(vec![heard.clone()]));
                }
            } else {
                widgets::icon_at(&btn_ui, pl_center, icon::LIST_PLUS, 17.0, Color32::from_white_alpha(200));
            }

            let dl_center = pos2(right_x - 52.0, title_cy);
            let dl_r = Rect::from_center_size(dl_center, Vec2::splat(32.0));
            let downloaded = crate::downloads::file_for(&heard);
            let dl_glyph = if downloaded.is_some() { icon::CHECK } else { icon::DOWNLOAD };
            let dl_label = if downloaded.is_some() { crate::tr!("widget-show-in-folder") } else { crate::tr!("settings-download") };
            if interactive_controls {
                excluded_rects.push(dl_r);
                let mut dl_child = btn_ui.new_child(egui::UiBuilder::new().max_rect(dl_r));
                if icon_button(&mut dl_child, dl_glyph, 16.5, dl_label, downloaded.is_some()).clicked() {
                    match downloaded {
                        Some(path) => crate::downloads::show_file(&path),
                        None => app.actions.push(Action::Download(heard.clone())),
                    }
                }
            } else {
                widgets::icon_at(&btn_ui, dl_center, dl_glyph, 16.5, Color32::from_white_alpha(200));
            }

            let liked = app.heard_liked();
            let heart_center = pos2(right_x - 16.0, title_cy);
            let lr = Rect::from_center_size(heart_center, Vec2::splat(32.0));
            if interactive_controls {
                excluded_rects.push(lr);
                let lresp = btn_ui.interact(lr, btn_ui.scope_id().with(("cmp-like", &heard.id, app.generation)), Sense::click());
                let like_name = if liked { crate::tr!("ui-unlike") } else { crate::tr!("ui-like") };
                let lresp = named(lresp, like_name).on_hover_cursor(egui::CursorIcon::PointingHand);
                let gesture = super::ratings::like_gesture(&btn_ui, &lresp, (), liked, None);
                let pop = theme::anim_bool(btn_ui.ctx(), ("cmp-liked", &heard.id), liked, 0.3);
                let outline = theme::lerp_color(Color32::from_white_alpha(200), theme::RED, pop);
                super::ratings::unlike_heart(&btn_ui, heart_center, 18.5, pop, outline, theme::RED, gesture.progress);
                if gesture.activate && let Some(action) = app.heard_like_action(!liked) {
                    app.actions.push(action);
                }
            } else {
                let pop = if liked { 1.0 } else { 0.0 };
                super::ratings::unlike_heart(&btn_ui, heart_center, 18.5, pop, if liked { theme::RED } else { Color32::from_white_alpha(200) }, theme::RED, 0.0);
            }
        }

        // Left-aligned Artist • Album subtitle (always strictly below `title_y + title_g.size().y`).
        cui.painter().galley(pos2(title_x, lay.artist_y + dy), sub_g.clone(), sub_color);

        if geom.controls_alpha > 0.01 {
            let mut fade_ui = cui.new_child(egui::UiBuilder::new().max_rect(ctl_rect));
            fade_ui.multiply_opacity(geom.controls_alpha);

            // Central mobile tool icon row: [🎤 Lyrics] [≡ Up Next] [✨ Related] (evenly spaced).
            let acy = action_cy + dy;
            let quick_items = [
                (icon::MIC_VOCAL, crate::tr!("settings-lyrics"), 0u8),
                (icon::LIST_MUSIC, crate::tr!("ui-up-next"), 1u8),
                (icon::SPARKLES, crate::tr!("player-related"), 2u8),
            ];
            let qstep = (controls_w / quick_items.len() as f32).clamp(56.0, 108.0);
            let qx0 = cx - ((quick_items.len() as f32 - 1.0) * qstep) * 0.5;
            for (i, (glyph, label, kind)) in quick_items.into_iter().enumerate() {
                let c = pos2(qx0 + i as f32 * qstep, acy);
                let r = Rect::from_center_size(c, vec2(44.0, 32.0));
                // The lyrics button stays shown and lit while its tab is picked,
                // as on mobile; the others light in the sheet they open.
                let on = kind == 0 && app.compact_np_tab == NpTab::Lyrics;
                if interactive_controls {
                    excluded_rects.push(r);
                    let resp = named(fade_ui.interact(r, fade_ui.scope_id().with(("mob-q", i)), Sense::click()), label)
                        .on_hover_text(label)
                        .on_hover_cursor(egui::CursorIcon::PointingHand);
                    let h = theme::anim_bool(fade_ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
                    let fill = if on { 0.20 + 0.06 * h } else { 0.08 + 0.10 * h };
                    fade_ui.painter().rect_filled(r, 11.0, Color32::from_white_alpha((fill * 255.0) as u8));
                    let fg = if on { Color32::WHITE } else { Color32::from_white_alpha(((0.78 + 0.22 * h) * 255.0) as u8) };
                    widgets::icon_at(&fade_ui, c, glyph, 17.5, fg);
                    if resp.clicked() {
                        app.compact_queue_reset.clear();
                        app.compact_closing_tab = None;
                        app.compact_sheet_close_pending = false;
                        match kind {
                            0 => {
                                app.set_lyrics_explicit(true, false);
                                set_compact_sheet_target(ui.ctx(), 1.0);
                            }
                            1 => {
                                app.compact_sheet_open_full_pending = false;
                                app.compact_np_tab = NpTab::UpNext;
                                open_compact_sheet_half(ui.ctx());
                            }
                            2 => {
                                app.compact_sheet_open_full_pending = false;
                                app.compact_np_tab = NpTab::Related;
                                open_compact_sheet_half(ui.ctx());
                            }
                            _ => {}
                        }
                    }
                } else {
                    fade_ui.painter().rect_filled(r, 11.0, Color32::from_white_alpha(if on { 51 } else { 20 }));
                    widgets::icon_at(&fade_ui, c, glyph, 17.5, if on { Color32::WHITE } else { Color32::from_white_alpha(180) });
                }
            }

            // Timestamps directly underneath seek bar (responsive font size `ts.time`).
            if times.1 > 0.0 {
                let font = theme::regular(ts.time);
                let dim = Color32::from_white_alpha(165);
                widgets::time_at(&fade_ui, pos2(left_x, time_y + dy), egui::Align2::LEFT_TOP, &super::fmt_time(times.0 as u32), font.clone(), dim);
                let end_text = super::fmt_end(times.0, times.1, app.time_left);
                let end_g = widgets::time_galley(&fade_ui, &end_text, font, dim);
                let end_pos = pos2(right_x - end_g.size().x, time_y + dy);
                if interactive_controls {
                    let end_hit = Rect::from_min_size(pos2(right_x - 46.0, time_y + dy - 2.0), vec2(46.0, end_g.size().y + 4.0));
                    excluded_rects.push(end_hit);
                    widgets::time_toggle(&fade_ui, end_hit, end_pos, end_g, [dim, Color32::WHITE], &mut app.time_left);
                } else {
                    fade_ui.painter().galley(end_pos, end_g, dim);
                }
            }

            // Transport row: the same drawing the queue sheet's dock
            // carries away from here, at scale 1.
            let tcy = transport_cy + dy;
            if interactive_controls {
                excluded_rects.push(Rect::from_min_max(pos2(left_x - 6.0, tcy - 26.0), pos2(right_x + 6.0, tcy + 26.0)));
            }
            let play_rad = if body_rect.height() < 430.0 { 22.0 } else { 25.0 };
            compact_transport(app, &mut fade_ui, cx, tcy, 1.0, interactive_controls, accent, controls_w, play_rad);

            // Volume bar with clean clearance above the bottom "次の曲" drag handle bar.
            let vcy = volume_cy + dy;
            let vol = app.audio.volume();
            let low_r = Rect::from_center_size(pos2(left_x + 12.0, vcy), Vec2::splat(24.0));
            let high_r = Rect::from_center_size(pos2(right_x - 12.0, vcy), Vec2::splat(24.0));
            let slider_r = Rect::from_min_max(pos2(low_r.right() + 6.0, vcy - 10.0), pos2(high_r.left() - 6.0, vcy + 10.0));
            if interactive_controls {
                excluded_rects.push(Rect::from_min_max(pos2(low_r.left(), vcy - 14.0), pos2(high_r.right(), vcy + 14.0)));
                let low_resp = named(fade_ui.interact(low_r, fade_ui.scope_id().with("cmp-vol-low"), Sense::click()), if vol > 0.0 { crate::tr!("ui-mute") } else { crate::tr!("ui-unmute") }).on_hover_cursor(egui::CursorIcon::PointingHand);
                widgets::icon_at(&fade_ui, low_r.center(), if vol == 0.0 { icon::VOLUME_X } else { icon::VOLUME_1 }, 14.0, Color32::from_white_alpha(165));
                if low_resp.clicked() {
                    super::mini::toggle_mute(app, &fade_ui);
                }
                super::shell::volume_slider(app, &mut fade_ui, slider_r, "cmp-vol");
                let high_resp = named(fade_ui.interact(high_r, fade_ui.scope_id().with("cmp-vol-high"), Sense::click()), crate::tr!("ui-volume")).on_hover_cursor(egui::CursorIcon::PointingHand);
                widgets::icon_at(&fade_ui, high_r.center(), icon::VOLUME_2, 14.0, Color32::from_white_alpha(165));
                if high_resp.clicked() {
                    app.audio.set_volume((vol + 0.1).clamp(0.0, 1.0));
                }
            } else {
                widgets::icon_at(&fade_ui, low_r.center(), if vol == 0.0 { icon::VOLUME_X } else { icon::VOLUME_1 }, 14.0, Color32::from_white_alpha(165));
                widgets::icon_at(&fade_ui, high_r.center(), icon::VOLUME_2, 14.0, Color32::from_white_alpha(165));
            }
        }

        // Active seek bar fading out -> thumbnail rounded bottom-edge fill (`4.5pt`) fading in.
        if geom.controls_alpha > 0.02 {
            let mut seek_ui = cui.new_child(egui::UiBuilder::new().max_rect(ctl_rect));
            seek_ui.multiply_opacity(geom.controls_alpha);
            if interactive_controls {
                let seek_id = seek_ui.scope_id().with("np-cmp-seek");
                seek_line(app, &mut seek_ui, active_seek_rect, seek_id, times, Color32::WHITE);
            }
        }
        let edge_alpha = ((geom.eased_t - 0.35) / 0.65).clamp(0.0, 1.0) * content_fade * art_alpha;
        if edge_alpha > 0.01 && !hero_active {
            paint_art_bottom_edge_seek(&cui, art.translate(vec2(art_dx, 0.0)), radius, 4.5, times, edge_alpha);
        }
    }

    // Bottom peek bar: drag handle (`36x4`) + "次の曲" (`ui-up-next`) label directly underneath
    // (supports click AND 1:1 vertical finger-tracked drag to expand the 3-stage queue sheet).
    if ctl_opacity > 0.02 {
        let peek_r = Rect::from_min_max(pos2(area.left() + 24.0, area.bottom() - peek_bar_h), pos2(area.right() - 24.0, area.bottom() - 4.0));
        let mut pui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-cmp-peek")).max_rect(peek_r));
        pui.multiply_opacity(ctl_opacity);
        let label = crate::tr!("ui-up-next");
        let g = pui.painter().layout_no_wrap(label.to_owned(), theme::semibold(ts.peek), Color32::WHITE);
        let handle_pill = Rect::from_center_size(pos2(peek_r.center().x, peek_r.top() + 8.0), vec2(36.0, 4.0));
        let text_pos = pos2(peek_r.center().x - g.size().x / 2.0, handle_pill.bottom() + 6.0);
        if interactive_controls {
            excluded_rects.push(peek_r);
            let resp = named(pui.interact(peek_r, pui.scope_id().with("peek-bar"), Sense::click_and_drag()), label).on_hover_cursor(egui::CursorIcon::PointingHand);
            let h = theme::anim_bool(pui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
            pui.painter().rect_filled(handle_pill, 2.0, Color32::from_white_alpha(((0.22 + 0.20 * h) * 255.0) as u8));
            pui.painter().galley(text_pos, g, Color32::from_white_alpha(((0.78 + 0.22 * h) * 255.0) as u8));
            let half_geom = compact_half_stage_geom(area, header_row.bottom(), art, radius, 0.0);
            if resp.drag_started_by(egui::PointerButton::Primary) {
                let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                sp.dragging = true;
                sp.start_stage = 0.0;
                ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
                // Lyrics picked at Peek stays lyrics: dragging up opens
                // the lyrics sheet, not the queue.
                if app.compact_np_tab != NpTab::Lyrics {
                    app.compact_np_tab = NpTab::UpNext;
                }
            } else if resp.dragged_by(egui::PointerButton::Primary) {
                let dy = pui.input(|i| i.pointer.delta().y);
                let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                sp.dragging = true;
                sp.v = apply_sheet_drag_dy(sp.v, dy, half_geom.peek_sheet_top, half_geom.half_sheet_top, half_geom.full_sheet_top);
                ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
                ui.ctx().request_repaint();
            } else if resp.drag_stopped_by(egui::PointerButton::Primary) {
                let vy = pui.input(|i| i.pointer.velocity().y);
                let mut sp = ui.ctx().data(|d| d.get_temp::<SheetSpring>(sheet_spring_id())).unwrap_or_default();
                sp.dragging = false;
                sp.target = snap_compact_sheet(app.compact_np_tab, sp.v, vy, 0.0);
                ui.ctx().data_mut(|d| d.insert_temp(sheet_spring_id(), sp));
                if app.compact_np_tab == NpTab::Lyrics {
                    // Full, or back to Peek with the lyrics reservation
                    // kept (no explicit OFF).
                    app.compact_queue_reset.clear();
                    app.compact_sheet_close_pending = false;
                } else if sp.target <= 0.01 {
                    app.compact_np_tab = NpTab::Art;
                    app.compact_queue_reset.clear();
                } else {
                    app.compact_queue_reset.arm(&track.id);
                }
            } else if resp.clicked() {
                app.compact_closing_tab = None;
                app.compact_sheet_close_pending = false;
                app.compact_sheet_open_full_pending = false;
                app.compact_np_tab = NpTab::UpNext;
                app.compact_queue_reset.arm(&track.id);
                open_compact_sheet_half(ui.ctx());
            }
        } else {
            pui.painter().rect_filled(handle_pill, 2.0, Color32::from_white_alpha(56));
            pui.painter().galley(text_pos, g, Color32::from_white_alpha(190));
        }
    }

    Some(super::np_gesture::GestureZones {
        sheet_rect: area,
        art_rect: art,
        handle_rect,
        fullscreen: app.fullscreen,
        allow_up_drawer: true,
        excluded: excluded_rects,
        sheet_id,
        cover_id,
    })
}




/// The classic header's always-shown right column, left to right
/// `[up] -> [down] -> [⋯] -> [fullscreen]`, ending at `end`: the options,
/// fullscreen and vote rects. The four slots are the ones the column has
/// always occupied (same total width); only which button sits in which
/// slot changed, so the votes sit left of the options. Apart from the
/// hover extras, which slide out to the column's left edge, so the votes
/// never come and go with the pointer. Each rect is the button's own;
/// hover and focus stay inside it.
fn classic_header_rects(end: f32, cy: f32, has_votes: bool) -> (Rect, Rect, Option<(Rect, Rect)>) {
    let shift = if has_votes { 72.0 } else { 0.0 };
    // The slots, left to right, as they were: two 34pt then two 32pt.
    let slot0 = Rect::from_center_size(pos2(end - 55.0 - shift, cy), Vec2::splat(34.0));
    let slot1 = Rect::from_center_size(pos2(end - 17.0 - shift, cy), Vec2::splat(34.0));
    if has_votes {
        let slot2 = Rect::from_center_size(pos2(end - 53.0, cy), Vec2::splat(32.0));
        let slot3 = Rect::from_center_size(pos2(end - 17.0, cy), Vec2::splat(32.0));
        // [up] [down] [⋯] [fullscreen]
        (slot2, slot3, Some((slot0, slot1)))
    } else {
        (slot0, slot1, None)
    }
}

/// The Compact header's right column, left to right
/// `[up] -> [down] -> [⋯]` (no fullscreen), ending at `end`: the options
/// rect and the vote rects, in the slots the column has always occupied.
fn compact_header_rects(end: f32, cy: f32, has_votes: bool) -> (Rect, Option<(Rect, Rect)>) {
    let shift = if has_votes { 72.0 } else { 0.0 };
    let slot0 = Rect::from_center_size(pos2(end - 17.0 - shift, cy), Vec2::splat(34.0));
    if has_votes {
        let slot1 = Rect::from_center_size(pos2(end - 53.0, cy), Vec2::splat(32.0));
        let slot2 = Rect::from_center_size(pos2(end - 17.0, cy), Vec2::splat(32.0));
        // [up] [down] [⋯]
        (slot2, Some((slot0, slot1)))
    } else {
        (slot0, None)
    }
}

/// The full-sheet mini player's right column, left to right
/// `[up] -> [down] -> [...] -> [play]`, ending flush at `end` (the tab
/// row's right edge, #178): the options rect, the vote rects and the
/// play rect, in the slots the row has always occupied.
fn compact_mini_player_rects(end: f32, cy: f32, has_votes: bool) -> (Rect, Option<(Rect, Rect)>, Rect) {
    let (opt_r, vote_rs) = compact_header_rects(end - 38.0, cy, has_votes);
    let play_r = Rect::from_center_size(pos2(end - 17.0, cy), Vec2::splat(34.0));
    (opt_r, vote_rs, play_r)
}

/// Explicit lyrics ON/OFF, synced between the PC display's tab and the
/// Compact tab: ON puts both on Lyrics; OFF returns only the side(s)
/// showing Lyrics to Art and leaves another tab where it is. Implicit
/// resets and other-tab picks never come through here. Returns the two
/// tabs and whether the Compact sheet must close (a PC-side ON, so the
/// state does not change behind an open sheet).
pub(super) fn sync_lyrics_toggle(np_tab: NpTab, compact_np_tab: NpTab, on: bool, from_pc: bool) -> (NpTab, NpTab, bool) {
    if on {
        (NpTab::Lyrics, NpTab::Lyrics, from_pc)
    } else {
        let off = |tab: NpTab| if tab == NpTab::Lyrics { NpTab::Art } else { tab };
        (off(np_tab), off(compact_np_tab), false)
    }
}

/// The lyrics top bar's swipe axis, locked once the drag passes 8pt:
/// `Some(true)` horizontal (track skip), `Some(false)` vertical (the
/// downward lyrics dismiss), `None` not yet locked.
fn lyrics_bar_axis(dx: f32, dy: f32) -> Option<bool> {
    if dx.abs() < 8.0 && dy.abs() < 8.0 {
        None
    } else {
        Some(dx.abs() >= dy.abs())
    }
}

/// A horizontal lyrics-bar swipe on release: `Some(true)` next track
/// (swiped left), `Some(false)` previous (swiped right), `None` spring
/// back. Commits at 36pt of travel or 240pt/s of release velocity, the
/// Compact mini bar's thresholds.
fn lyrics_swipe_commit(dx: f32, vx: f32) -> Option<bool> {
    if dx <= -36.0 || (vx <= -240.0 && dx < 0.0) {
        Some(true)
    } else if dx >= 36.0 || (vx >= 240.0 && dx > 0.0) {
        Some(false)
    } else {
        None
    }
}

/// How far the lyrics bar's thumbnail and meta follow a horizontal
/// swipe (clamped to ±48pt) and how far they fade doing it; the button
/// column does not move.
fn lyrics_swipe_visual(dx: f32) -> (f32, f32) {
    let offset = dx.clamp(-48.0, 48.0);
    (offset, (1.0 - (offset.abs() / 110.0) * 0.65).clamp(0.35, 1.0))
}

/// The classic notch's always-shown column width for the same four buttons
/// (`[up] -> [down] -> [⋯] -> [fullscreen]`), so the notch grows to hold
/// them clear of the title instead of overlapping it.
fn classic_notch_column_w(has_votes: bool) -> f32 {
    use super::titlebar::NOTCH_BUTTON;
    if has_votes { NOTCH_BUTTON.x * 4.0 + 4.0 + 4.0 + 2.0 } else { NOTCH_BUTTON.x * 2.0 + 4.0 }
}

fn body(app: &mut App, ui: &mut Ui, now: f64, hero_active: bool) {
    let Some(track) = app.current().cloned() else { return };
    let look = app.look();
    let area = ui.max_rect();
    let video = app.shown_video().cloned();
    let video_mode = video.is_some();
    let (header, content) = np_rects(area, app.fullscreen);
    // Decided every frame, a video's too, so what it was is never one from before a resize.
    let wide = content_wide(ui.ctx(), content);
    let video_lyrics = video_mode && look.now_playing.video_lyrics && !app.no_lyrics() && wide;
    let no_lyrics = app.no_lyrics() || (video_mode && !video_lyrics);
    // In some themes full screen's header leaves until the pointer moves. It comes back at once, and for the keyboard too.
    let hide = look.now_playing.header_autohide && app.fullscreen;
    let moved_id = egui::Id::unique("np-pointer-moved");
    if hide {
        let moving = ui.input(|i| i.pointer.delta() != Vec2::ZERO || !i.events.is_empty());
        if moving {
            ui.ctx().data_mut(|d| d.insert_temp(moved_id, now));
        }
    }
    let quiet = hide && now - ui.ctx().data(|d| d.get_temp::<f64>(moved_id)).unwrap_or(now) > 2.5;
    let shown_header = theme::anim_bool(ui.ctx(), "np-header-shown", !quiet, 0.3);
    let header = header.translate(vec2(0.0, -(header.height() + 20.0) * (1.0 - shown_header)));
    if hide && !quiet {
        ui.ctx().request_repaint_after(std::time::Duration::from_millis(500));
    }
    if app.fullscreen && look.now_playing.fullscreen_progress_px > 0.0 {
        fullscreen_progress(app, ui, ui.ctx().content_rect(), look.now_playing.fullscreen_progress_px);
    }
    np_content(app, ui, content, &track, video.as_ref(), video_lyrics, no_lyrics, now, hero_active);
    // A song gets the switch too once its music video is found (or is playing). Songs, not
    // music videos, with videos off: no switch on a song, and no music video looked up for
    // it, unless this play already chose a side. A music video keeps its own: it's the only
    // way from its song back to the video, and the switch's choice for this play keeps it
    // there after Song.
    // A song standing in for a liked video is that video's too, as a music video is.
    let songs_only = app.play_songs && !app.show_video && track.stands_for.is_none();
    // Looked up only where the switch could show because of it, as before.
    let song_video_found = look.now_playing.show_video_switch
        && !app.jam.active()
        && !track.has_video()
        && !songs_only
        && app.video_choice().is_none()
        && app.playing_as().is_none()
        && app.song_video().is_some();
    let switch = look.now_playing.show_video_switch
        && super::playback::shows_video_switch(songs_only, app.video_choice(), track.has_video(), app.playing_as().is_some(), song_video_found, app.jam.active());
    if switch {
        song_video_switch(app, ui, header);
    }
    // Where the switch is, for the quality pill to keep clear of.
    let switch_at = switch.then(|| song_video_switch_at(app, ui, header).0);
    // Its actions (like, download, share…) are for what's heard: a song version
    // standing in for the music video.
    let heard = app.playing_track().cloned().unwrap_or_else(|| track.clone());
    let lyrics_menu = app.np_tab == NpTab::Lyrics && (!no_lyrics || app.lyrics.is_some());
    // With the app's own title bar these go in the notches. While now playing closes the
    // notch is the page's again (the account button): they don't come back to the header
    // meanwhile.
    if super::titlebar::notch_shown(ui.ctx()) {
        if app.np_open {
            notch_header(app, ui, &heard, lyrics_menu, no_lyrics, video_mode, switch_at);
        }
        return;
    }
    // Its own id: the covers and cards drawn before it come and go, which would shift its buttons' ids (and lose focus).
    let mut hui = ui.new_child(egui::UiBuilder::new().scope_id(egui::Id::unique("np-header")).max_rect(header).layout(egui::Layout::left_to_right(egui::Align::Center)));
    // macOS: past the traffic lights, which stay over now playing.
    let gap = super::titlebar::left_gap(hui.ctx(), hui.max_rect(), 0.0);
    if gap > 0.0 {
        hui.add_space(gap);
    }
    if icon_button(&mut hui, icon::CHEVRON_DOWN, 22.0, crate::tr!("ui-close-now-playing"), false).clicked() {
        app.np_open = false;
        if app.fullscreen {
            app.set_fullscreen(ui.ctx(), false);
        }
    }
    // The always-shown column: ([up] -> [down] for Unison) -> [⋯] ->
    // [fullscreen], at the header's right in every tier and in full screen.
    let unison_credit_hdr = active_unison_credit(app).filter(|c| c.lyrics_id.is_some());
    let end = header.right() - super::titlebar::right_gap(ui.ctx(), header, 0.0);
    let (opt_r, fs_r, vote_rs) = classic_header_rects(end, header.center().y, unison_credit_hdr.is_some());
    {
        let mut opt_ui = hui.new_child(egui::UiBuilder::new().max_rect(opt_r));
        options_menu(app, &mut opt_ui, &heard, lyrics_menu, false);
        let (g, name) = if app.fullscreen { (icon::SHRINK, crate::tr!("player-exit-full-screen")) } else { (icon::EXPAND, crate::tr!("player-full-screen")) };
        let mut fs_ui = hui.new_child(egui::UiBuilder::new().max_rect(fs_r));
        if icon_button(&mut fs_ui, g, 18.0, name, false).clicked() {
            let fs = !app.fullscreen;
            app.set_fullscreen(ui.ctx(), fs);
        }
        if let (Some(uc), Some((up_r, down_r))) = (&unison_credit_hdr, vote_rs) {
            paint_unison_header_votes(app, &mut hui, up_r, down_r, true, uc);
        }
    }
    // Lyrics, Up next and the rest slide out to the column's left when the
    // pointer comes near, and stay while one of them has keyboard focus.
    // Their full width and whether one has focus, from the last frame they showed.
    let id = egui::Id::unique("np-header-extras-state");
    let (full_w, focused) = ui.ctx().data(|d| d.get_temp::<(f32, bool)>(id)).unwrap_or((220.0, false));
    // The extras anchor at the column's left edge (the upvote when there
    // are votes), not at the options button inside the column.
    let column_left = vote_rs.map_or(opt_r.left(), |(up_r, _)| up_r.left());
    let near = Rect::from_min_max(pos2(column_left - full_w - 48.0, header.top()), pos2(end + 24.0, header.bottom() + 24.0));
    let hovered = ui.input(|i| i.pointer.hover_pos()).is_some_and(|p| near.contains(p));
    let t = theme::anim_bool(ui.ctx(), "np-header-extras", hovered || focused, 0.2);
    if t > 0.0 {
        let extras_r = Rect::from_min_max(pos2(column_left - 8.0 - full_w, header.top()), pos2(column_left - 8.0, header.bottom()));
        let mut eui = hui.new_child(egui::UiBuilder::new().max_rect(extras_r).layout(egui::Layout::right_to_left(egui::Align::Center)));
        let (w, focused) = header_extras(app, &mut eui, full_w, t, t, false, no_lyrics, video_mode, switch_at);
        ui.ctx().data_mut(|d| d.insert_temp(id, (w, focused)));
    } else {
        ui.ctx().data_mut(|d| d.insert_temp(id, (full_w, false)));
    }
}

/// Now playing's buttons in the notches: the close arrow in its own at the top left, the
/// ⋯ menu in the window buttons', and Lyrics, Up next and full screen sliding out beside
/// it when the pointer comes near.
#[allow(clippy::too_many_arguments)]
fn notch_header(app: &mut App, ui: &mut Ui, heard: &crate::model::Track, lyrics_menu: bool, no_lyrics: bool, video_mode: bool, switch_at: Option<Rect>) {
    use super::titlebar::{NOTCH_BUTTON, Side, notch_button, notch_ui};
    // Now playing's first pass only measures it and draws nothing: the notch would show
    // room for buttons that aren't there.
    if ui.is_sizing_pass() {
        return;
    }
    if let Some(mut n) = notch_ui(ui, Side::Start, NOTCH_BUTTON.x)
        && notch_button(&mut n, icon::CHEVRON_DOWN, 16.0, crate::tr!("ui-close-now-playing"), false).clicked()
    {
        app.np_open = false;
    }
    // Their full width, whether one has focus, and where the pointer brings them out, as
    // they were last frame.
    let state_id = egui::Id::unique("np-notch-extras");
    let (full_w, focused, near, menu_open, shown) = ui.ctx().data(|d| d.get_temp::<(f32, bool, Rect, bool, f32)>(state_id)).unwrap_or((220.0, false, Rect::NOTHING, false, 0.0));
    let hovered = ui.input(|i| i.pointer.hover_pos()).is_some_and(|p| near.contains(p));
    let want = hovered || focused || menu_open;
    // The notch makes room first and they fade in once it has; going, they fade out
    // first and then it closes up. Nothing shows half cut off by its edge.
    let t = theme::anim_bool(ui.ctx(), "np-notch-extras", want || shown > 0.0, 0.16);
    let shown = theme::anim_bool(ui.ctx(), "np-notch-extras-shown", want && t >= 1.0, 0.12);
    // The always-shown column (([up] -> [down] for Unison) -> [⋯] ->
    // [fullscreen]), a gap, and as much room as the notch has made for the
    // extras. The notch's width covers all four buttons, clear of the title.
    const GAP: f32 = 6.0;
    let unison_credit_hdr = active_unison_credit(app).filter(|c| c.lyrics_id.is_some());
    let column_w = classic_notch_column_w(unison_credit_hdr.is_some());
    let shown_w = if t > 0.0 { GAP + full_w * t } else { 0.0 };
    let Some(mut n) = notch_ui(ui, Side::End, column_w + shown_w) else { return };
    let slot = n.max_rect();
    // Right to left in the notch, so allocate in reverse visual order:
    // fullscreen, the ⋯ menu, down, up (leftmost). The menu's actions
    // (like, download, share…) are for what's heard: a song version
    // standing in for the music video.
    let (g, name) = if app.fullscreen { (icon::SHRINK, crate::tr!("player-exit-full-screen")) } else { (icon::EXPAND, crate::tr!("player-full-screen")) };
    if notch_button(&mut n, g, 15.0, name, false).clicked() {
        let fs = !app.fullscreen;
        app.set_fullscreen(ui.ctx(), fs);
    }
    n.add_space(4.0);
    let open = options_menu(app, &mut n, heard, lyrics_menu, true);
    if let Some(uc) = &unison_credit_hdr {
        n.add_space(4.0);
        let (down_r, _) = n.allocate_exact_size(NOTCH_BUTTON, Sense::hover());
        n.add_space(2.0);
        let (up_r, _) = n.allocate_exact_size(NOTCH_BUTTON, Sense::hover());
        paint_unison_header_votes(app, &mut n, up_r, down_r, true, uc);
    }
    // Around the column and all of them, out or not, and a little below the notch.
    let near = Rect::from_min_max(pos2(slot.right() - column_w - GAP - full_w - 16.0, slot.top() - 3.0), pos2(slot.right() + 4.0, slot.bottom() + 24.0));
    let (full_w, focused) = if t > 0.0 {
        n.add_space(GAP);
        header_extras(app, &mut n, full_w, t, shown, true, no_lyrics, video_mode, switch_at)
    } else {
        (full_w, false)
    };
    ui.ctx().data_mut(|d| d.insert_temp(state_id, (full_w, focused, near, open, shown)));
}

/// Lyrics, Up next and Related, sliding out `t` of their `full_w`
/// to the left of the always-shown column, `alpha` seen: `compact` in the window buttons' notch.
/// The quality pill is left out where it would touch the Song/Video switch at `switch_at`.
/// Their full width now, and whether one has keyboard focus.
#[allow(clippy::too_many_arguments)]
fn header_extras(app: &mut App, ui: &mut Ui, full_w: f32, t: f32, alpha: f32, compact: bool, no_lyrics: bool, video_mode: bool, switch_at: Option<Rect>) -> (f32, bool) {
    let h = if compact { super::titlebar::NOTCH_BUTTON.y } else { ui.max_rect().height() };
    let (slot, _) = ui.allocate_exact_size(vec2(full_w * t, h), Sense::hover());
    let mut eui = ui.new_child(
        egui::UiBuilder::new()
            .max_rect(Rect::from_min_max(pos2(slot.right() - full_w, slot.top()), slot.max))
            .layout(egui::Layout::right_to_left(egui::Align::Center)),
    );
    eui.set_clip_rect(slot.intersect(ui.clip_rect()));
    eui.multiply_opacity(alpha);
    let ui = &mut eui;
    if compact {
        ui.spacing_mut().item_spacing.x = 4.0;
    }
    let chip = |ui: &mut Ui, label: &str, on: bool| if compact { super::titlebar::notch_chip(ui, label, on) } else { widgets::default_chip(ui, label, on) };
    let mut focused = false;
    // Clicking the active chip again turns it off, leaving just the artwork. These look
    // the same in every theme.
    let rel = chip(ui, crate::tr!("player-related"), app.np_tab == NpTab::Related);
    if rel.clicked() {
        app.np_tab = if app.np_tab == NpTab::Related { NpTab::Art } else { NpTab::Related };
    }
    let up = chip(ui, crate::tr!("ui-up-next"), app.np_tab == NpTab::UpNext);
    if up.clicked() {
        app.np_tab = if app.np_tab == NpTab::UpNext { NpTab::Art } else { NpTab::UpNext };
    }
    // A song without lyrics: the chip is off and does nothing, but the choice stays
    // Lyrics so the next song that has them shows them.
    let lyr = ui.scope(|ui| {
        if no_lyrics {
            ui.disable();
            ui.multiply_opacity(0.45);
        }
        chip(ui, crate::tr!("settings-lyrics"), app.np_tab == NpTab::Lyrics && !no_lyrics).on_disabled_hover_text(if video_mode { crate::tr!("player-video-lyrics") } else { crate::tr!("player-no-lyrics") })
    });
    if lyr.inner.clicked() {
        let on = app.np_tab != NpTab::Lyrics;
        app.set_lyrics_explicit(on, true);
    }
    focused |= up.has_focus() || rel.has_focus() || lyr.inner.has_focus();
    // Leftmost, and quieter than the tabs: what the audio playing is. A click opens Song info.
    // Left out where the window is too narrow for it beside the Song/Video switch (Song
    // info's Audio row still says it). The layout is where everything ends up slid out,
    // so this doesn't change as they slide.
    let heard = app.playing_track().cloned();
    let space = if compact { 2.0 } else { 6.0 };
    if let Some(t) = heard
        && let Some(info) = app.stream_info_for(&t.id)
        && let Some(label) = info.short()
        && pill_fits(Rect::from_x_y_ranges((ui.cursor().right() - space - quality_pill_size(ui, &label, compact).x)..=ui.cursor().right() - space, ui.max_rect().y_range()), switch_at)
    {
        ui.add_space(space);
        let details = [info.full(), Some(info.origin_label())].into_iter().flatten().collect::<Vec<_>>().join("\n");
        let pill = quality_pill(ui, &label, compact).on_hover_text(format!("{details}\n{}", crate::tr!("ui-audio-more")));
        if pill.clicked() {
            app.actions.push(Action::SongInfo(t));
        }
        focused |= pill.has_focus();
    }
    (ui.min_rect().width(), focused)
}

/// Whether the quality pill at `pill` keeps a little clear of the Song/Video switch at `switch_at`.
fn pill_fits(pill: Rect, switch_at: Option<Rect>) -> bool {
    switch_at.is_none_or(|s| !pill.intersects(s.expand(8.0)))
}

fn quality_pill_font(compact: bool) -> (egui::FontId, f32) {
    if compact { (theme::regular(11.5), super::titlebar::NOTCH_BUTTON.y) } else { (theme::regular(12.5), 34.0) }
}

/// How big the quality pill with `label` is.
fn quality_pill_size(ui: &Ui, label: &str, compact: bool) -> Vec2 {
    let (font, h) = quality_pill_font(compact);
    let w = ui.painter().layout_no_wrap(label.to_owned(), font, Color32::PLACEHOLDER).size().x;
    vec2(w + if compact { 18.0 } else { 22.0 }, h)
}

/// The playing audio's codec and bitrate, as a quiet pill beside Now playing's tabs: dim
/// text, a faint outline, the tabs' height.
fn quality_pill(ui: &mut Ui, label: &str, compact: bool) -> egui::Response {
    let (font, _) = quality_pill_font(compact);
    let text = ui.painter().layout_no_wrap(label.to_owned(), font, Color32::PLACEHOLDER);
    let (rect, resp) = ui.allocate_exact_size(quality_pill_size(ui, label, compact), Sense::click());
    let resp = named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    let hov = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.15);
    let radius = rect.height() / 2.0;
    // Like the tabs: drawn for Now playing's dark backdrop, the notch's own in the notch.
    let (fill, line, fg) = if compact {
        (theme::glass(0.04 + 0.08 * hov), theme::glass(0.16), theme::lerp_color(theme::text_dim(), theme::text(), hov))
    } else {
        (Color32::from_white_alpha(((0.02 + 0.07 * hov) * 255.0) as u8), Color32::from_white_alpha(40), theme::lerp_color(theme::TEXT.gamma_multiply(0.62), theme::TEXT, hov))
    };
    ui.painter().rect_filled(rect, radius, fill);
    ui.painter().rect_stroke(rect, radius, egui::Stroke::new(1.0, line), egui::StrokeKind::Inside);
    widgets::focus_ring(ui, &resp, rect, radius);
    ui.painter().galley(rect.center() - text.size() / 2.0, text, fg);
    resp
}

/// Where now playing's side panel is in sliding in or out.
struct PanelMotion {
    /// The panel showing, or the one that was while the Art tab hides it.
    tab: NpTab,
    /// Linear 0..1 over the transition, 1 with the panel up; each part eases its own slice of it.
    p: f32,
    panel_vis: f32,
    /// The artwork alone (in the middle).
    art_vis: f32,
}

/// Whether the lyrics panel should be shown given the track's lyric state:
/// `loaded_lyrics` is `None` while lyrics are still fetching for the new track, in which
/// case we hold `prev_open` so switching between songs without lyrics stays centered
/// without flashing the loading spinner.
fn lyrics_panel_wanted(loaded_lyrics: Option<bool>, wait_done: bool, prev_open: bool) -> bool {
    match loaded_lyrics {
        Some(true) => true,
        Some(false) => !wait_done,
        None => prev_open,
    }
}

#[derive(Clone, Copy)]
struct PanelState {
    pass: u64,
    tab: NpTab,
    last_panel: NpTab,
    lyrics_open: bool,
    want: bool,
}

/// The side panel (lyrics / up next / related) slides in and out when toggled or when
/// switching between songs with and without lyrics. Called again in the same pass it gives
/// the same answer.
fn panel_motion(app: &App, ctx: &egui::Context, track_id: &str, no_lyrics: bool, now: f64) -> PanelMotion {
    let state_id = egui::Id::unique("np-panel-state");
    let pass = ctx.cumulative_pass_nr();
    let prev = ctx.data(|d| d.get_temp::<PanelState>(state_id));
    let state = match prev {
        Some(s) if s.pass == pass => s,
        prev => {
            let mut last_panel = prev.map_or(NpTab::Lyrics, |s| s.last_panel);
            if app.np_tab != NpTab::Art {
                last_panel = app.np_tab;
            }
            // Manually switching into Lyrics opens the panel even while lyrics are loading.
            let mut lyrics_open = prev.is_none_or(|s| s.lyrics_open);
            if app.np_tab == NpTab::Lyrics && prev.is_some_and(|s| s.tab != NpTab::Lyrics) {
                lyrics_open = true;
            }
            let want = match app.np_tab {
                NpTab::Art => false,
                NpTab::UpNext | NpTab::Related => true,
                NpTab::Lyrics => {
                    let loaded_lyrics = if no_lyrics {
                        Some(false)
                    } else if app.lyrics.is_some() {
                        Some(true)
                    } else {
                        None
                    };
                    let wait = app.look().now_playing.no_lyrics.center_after;
                    let wait_done = if loaded_lyrics == Some(false) && wait > 0.0 && lyrics_open {
                        // A while in its usual place, then smoothly over to the middle.
                        let since = ctx.memory_mut(|m| *m.data.get_temp_mut_or_insert_with(egui::Id::unique(("no-lyrics-wait", track_id)), || now));
                        if now - since < wait as f64 {
                            ctx.request_repaint_after(std::time::Duration::from_secs_f64(wait as f64 - (now - since) + 0.01));
                            false
                        } else {
                            true
                        }
                    } else {
                        true
                    };
                    let open = lyrics_panel_wanted(loaded_lyrics, wait_done, lyrics_open);
                    lyrics_open = open;
                    open
                }
            };
            let next = PanelState { pass, tab: app.np_tab, last_panel, lyrics_open, want };
            ctx.data_mut(|d| d.insert_temp(state_id, next));
            next
        }
    };
    let p = ctx.animate_bool_with_time(egui::Id::unique("np-panel"), state.want, 0.6 * theme::speed());
    if p > 0.0 && p < 1.0 {
        // Every frame while sliding, not the now-playing view's usual 30 fps.
        ctx.request_repaint();
    }
    // Whichever is leaving slides and fades out over the first 45%, then the other
    // comes in over the last 70%, both easing out, in either direction.
    let (panel_vis, art_vis) = if state.want {
        (theme::ease_out((p - 0.3) / 0.7), 1.0 - theme::ease_out(p / 0.45))
    } else {
        let q = 1.0 - p;
        (1.0 - theme::ease_out(q / 0.45), theme::ease_out((q - 0.3) / 0.7))
    };
    PanelMotion { tab: state.last_panel, p, panel_vis, art_vis }
}

/// What's under the header: the video, or the cover and the panel beside it.
#[allow(clippy::too_many_arguments)]
fn np_content(app: &mut App, ui: &mut Ui, content: Rect, track: &crate::model::Track, video: Option<&crate::model::Track>, video_lyrics: bool, no_lyrics: bool, now: f64, hero_active: bool) {
    use crate::preset::{Layout, Side};
    let look = app.look();
    let cs = &look.cover;
    let layout = cs.layout_in(app.fullscreen);
    let cover_side = cs.fullscreen.filter(|_| app.fullscreen).and_then(|f| f.side).unwrap_or(cs.side);
    if let Some(video) = video {
        // Lyrics beside the video, with the video keeping the rest of the view.
        if video_lyrics && app.np_tab == NpTab::Lyrics {
            let share = look.now_playing.video_panel_frac.map_or(0.63, |[win, full]| if app.fullscreen { full } else { win });
            let split = content.left() + content.width() * share;
            video_stage(app, ui, Rect::from_min_max(content.min, pos2(split - 24.0, content.bottom())), video);
            let r = Rect::from_min_max(pos2(split, content.top()), content.max);
            let mut rui = ui.new_child(egui::UiBuilder::new().max_rect(r));
            rui.set_clip_rect(r.intersect(ui.clip_rect()));
            lyrics_panel(app, &mut rui, r, now, false, false);
        } else {
            video_stage(app, ui, content, video);
        }
        return;
    }
    if app.video.take().is_some() {
        app.video_frame = None;
        app.glow = None;
        app.restore_art();
    }
    let PanelMotion { tab: panel_tab, p, panel_vis, art_vis } = panel_motion(app, ui.ctx(), &track.id, no_lyrics, now);
    let ppp = ui.ctx().pixels_per_point();
    let window_w = ui.ctx().content_rect().width();
    // The cover gliding between its two places (wide layouts): a gentle S-curve.
    let glide = p * p * (3.0 - 2.0 * p);
    let portrait = portrait_layout(ui.ctx(), content);
    let wide = content_wide(ui.ctx(), content);
    let narrow = !portrait && !wide;
    let corner = wide && layout == Layout::Corner;
    let fs_corner = wide && app.fullscreen && cs.fullscreen.is_some_and(|f| f.corner_layout);
    let lyrics_only = narrow || corner || fs_corner || layout == Layout::LyricsOnly;
    // reCover: the backdrop cover sits on the left, so the lyrics take the right side.
    let beside_cover = wide && layout == Layout::LyricsOnly && look.background.fullbleed(app.fullscreen);
    let centered = portrait || (lyrics_only && !beside_cover);
    let stacked_portrait = portrait && !lyrics_only;
    // Artwork alone: centered.
    let col_art = Rect::from_center_size(content.center(), vec2(content.width().min(content.height() * 0.9), content.height()));
    let np = &look.now_playing;
    // On its own with the theme's corner card, it keeps below (or above) the card.
    let col_alone = match np.shows_info_card(app.fullscreen).then(|| info_card_room(np, content)).filter(|c| c.right() > col_art.left()) {
        Some(c) if np.info_card_top => Rect::from_min_max(pos2(col_art.left(), c.bottom() + 16.0), col_art.max),
        Some(c) => Rect::from_min_max(col_art.min, pos2(col_art.right(), c.top() - 16.0)),
        None => col_art,
    };
    let slide = 72.0;
    let corner_h = (content.height() * 0.24).clamp(96.0, 190.0);
    // Where the card goes: the cover's column when there is one, else the corner of everything.
    let mut card_at = content;
    let right = if fs_corner {
        // A small cover at the bottom left with the title beside it, the lyrics on the right.
        let share = look.now_playing.fullscreen_panel_frac.unwrap_or(0.5);
        let split = content.right() - content.width() * share;
        // Nothing to go beside (the Art tab, no lyrics): the cover on its own, in the middle.
        if art_vis > 0.001 {
            let px = (art_side(cs, col_alone, app.fullscreen, window_w) * ppp) as u32;
            let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(content));
            cui.multiply_opacity(art_vis);
            cover_column(app, &mut cui, col_alone.translate(vec2(-slide * (1.0 - art_vis), 0.0)), track, no_lyrics, now, px, None, hero_active);
        }
        if art_vis < 0.999 {
            let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(content));
            cui.multiply_opacity(1.0 - art_vis);
            corner_block(app, &mut cui, Rect::from_min_max(pos2(content.left(), content.bottom() - corner_h), pos2(split - 24.0, content.bottom())), track);
        }
        Rect::from_min_max(pos2(split, content.top()), content.max)
    } else if corner {
        // A small cover in the corner, the title beside it, the lyrics over them.
        corner_block(app, ui, Rect::from_min_max(pos2(content.left(), content.bottom() - corner_h), content.max), track);
        Rect::from_min_max(content.min, pos2(content.right(), content.bottom() - corner_h - 12.0))
    } else if lyrics_only {
        // No cover column next to the panel: the artwork fades in from the left as the panel leaves.
        let px = (art_side(cs, col_alone, app.fullscreen, window_w) * ppp) as u32;
        if art_vis > 0.001 {
            let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(content));
            cui.multiply_opacity(art_vis);
            cover_column(app, &mut cui, col_alone.translate(vec2(-slide * (1.0 - art_vis), 0.0)), track, no_lyrics, now, px, None, hero_active);
        } else {
            // Hidden behind the lyrics: have it loaded for when they're turned off.
            widgets::preload_cover(ui.ctx(), &track.thumbs, px);
        }
        let full_panel = look.now_playing.fullscreen_panel_frac.filter(|_| app.fullscreen && !portrait);
        if let Some(f) = full_panel {
            let side = content.width() * (1.0 - f);
            if cover_side == Side::Right { Rect::from_min_max(content.min, pos2(content.right() - side, content.bottom())) } else { Rect::from_min_max(pos2(content.left() + side, content.top()), content.max) }
        } else if beside_cover { Rect::from_min_max(pos2(content.left() + content.width() * 0.46, content.top()), content.max) } else { content }
    } else if stacked_portrait {
        let (col_panel, side_panel, card_panel) = portrait_panel(look, content, app.fullscreen);
        let side_alone = art_side(cs, col_alone, app.fullscreen, window_w);
        let col = Rect::from_min_max(col_alone.min.lerp(col_panel.min, glide), col_alone.max.lerp(col_panel.max, glide));
        let side_now = egui::lerp(side_alone..=side_panel, glide);
        let px = (side_alone.max(side_panel) * ppp) as u32;
        cover_column(app, ui, col, track, no_lyrics, now, px, Some((side_now, glide)), hero_active);
        // The card goes with the cover: in the corner while it's on its own (which leaves the
        // card room), by it once stacked. It fades between the two rather than moving, or it
        // would cross the panel coming in.
        card_at = if glide < 0.5 { content } else { card_panel };
        Rect::from_min_max(pos2(content.left(), (col_panel.bottom() + 12.0).min(content.bottom())), content.max)
    } else {
        // Cover column, on the preset's side; it glides to the center as the panel leaves.
        let frac = match look.now_playing.panel_frac {
            Some([win, full]) => if app.fullscreen { full } else { win },
            None if layout == Layout::CoverHero => 0.5,
            None => 0.42,
        };
        // Tabs in a strip sit over the panel, so it starts below them.
        let col_w = content.width() * frac;
        let col_panel = if cover_side == Side::Right {
            Rect::from_min_size(pos2(content.right() - col_w, content.top()), vec2(col_w, content.height()))
        } else {
            Rect::from_min_size(content.min, vec2(col_w, content.height()))
        };
        let col = Rect::from_min_max(col_art.min.lerp(col_panel.min, glide), col_art.max.lerp(col_panel.max, glide));
        // One image size for the whole glide, the bigger of its two ends.
        let px = (art_side(cs, col_art, app.fullscreen, window_w).max(art_side(cs, col_panel, app.fullscreen, window_w)) * ppp) as u32;
        cover_column(app, ui, col, track, no_lyrics, now, px, None, hero_active);
        card_at = col;
        if cover_side == Side::Right {
            Rect::from_min_max(content.min, pos2(col_panel.left() - 28.0, content.bottom()))
        } else {
            Rect::from_min_max(pos2(col_panel.right() + 28.0, content.top()), content.max)
        }
    };
    // The theme's card for the song, in a corner of the cover's place (the cover then has no
    // title under it). It stays with the backdrop's cover too, so it's the one card through the transition.
    let card_vis = if stacked_portrait { (2.0 * glide - 1.0).abs() } else if fs_corner { art_vis } else if corner { 0.0 } else if beside_cover || !lyrics_only { 1.0 } else { art_vis };
    if np.shows_info_card(app.fullscreen) && card_vis > 0.001 {
        let mut card = ui.new_child(egui::UiBuilder::new().max_rect(card_at));
        card.multiply_opacity(card_vis);
        info_card(app, &mut card, card_at, track);
    }
    if panel_vis <= 0.001 {
        return;
    }
    let toward = if !lyrics_only && cover_side == Side::Right { -slide } else { slide };
    let shift = if stacked_portrait { vec2(0.0, slide) } else { vec2(toward, 0.0) };
    let rect = right.translate(shift * (1.0 - panel_vis));
    let inset = look.now_playing.fullscreen_panel_inset.filter(|_| app.fullscreen);
    let rect = inset.map_or(rect, |[top, bottom]| {
        let top = rect.top() + if stacked_portrait { top.max(0.0) } else { top };
        let bottom = (rect.bottom() - bottom).max(top);
        Rect::from_min_max(pos2(rect.left(), top), pos2(rect.right(), bottom))
    });
    // Switching between Lyrics, Up next and Related: the old one fades out over the first 55%,
    // the new one fades in and rises into place from a third of the way.
    for (tab, key) in [(NpTab::Lyrics, "np-tab-lyrics"), (NpTab::UpNext, "np-tab-upnext"), (NpTab::Related, "np-tab-related")] {
        let w = ui.ctx().animate_bool_with_time(egui::Id::unique(key), panel_tab == tab, 0.45 * theme::speed());
        if w > 0.0 && w < 1.0 {
            ui.ctx().request_repaint();
        }
        let vis = if panel_tab == tab {
            theme::ease_out((w - 0.35) / 0.65)
        } else {
            let x = ((w - 0.45) / 0.55).clamp(0.0, 1.0);
            x * x * (3.0 - 2.0 * x)
        };
        if vis <= 0.001 || (tab == NpTab::Lyrics && no_lyrics) {
            continue;
        }
        let rise = if panel_tab == tab { 18.0 * (1.0 - vis) } else { 0.0 };
        let r = rect.translate(vec2(0.0, rise));
        let mut rui = ui.new_child(egui::UiBuilder::new().max_rect(r));
        let mut clip = if inset.is_some() { ui.clip_rect() } else { content.intersect(ui.clip_rect()) };
        if stacked_portrait {
            clip = clip.with_min_y(clip.min.y.max(right.top()));
        }
        rui.set_clip_rect(clip);
        rui.multiply_opacity(panel_vis * vis);
        match tab {
            NpTab::Lyrics => lyrics_panel(app, &mut rui, r, now, centered, false),
            NpTab::Related => { super::related::panel(app, &mut rui, now, None); },
            _ => { super::shell::queue_list(app, &mut rui, "np"); }
        }
    }
}

/// While a fullbleed cover crossfades to the next: the one it's leaving, and how far along.
fn fullbleed_fade(ui: &Ui, id: &str, thumbs: &[crate::model::Thumb], now: f64, delay: f64, secs: f64) -> Option<(Vec<crate::model::Thumb>, f32)> {
    #[derive(Clone)]
    struct Fade {
        id: String,
        thumbs: Vec<crate::model::Thumb>,
        old: Vec<crate::model::Thumb>,
        at: f64,
    }
    let key = egui::Id::unique("fullbleed-fade");
    let mut f = ui.ctx().data(|d| d.get_temp::<Fade>(key)).unwrap_or(Fade { id: id.to_owned(), thumbs: thumbs.to_vec(), old: Vec::new(), at: f64::MIN });
    if f.id != id {
        f = Fade { id: id.to_owned(), thumbs: thumbs.to_vec(), old: f.thumbs, at: now };
        ui.ctx().data_mut(|d| d.insert_temp(key, f.clone()));
    } else if f.at == f64::MIN {
        ui.ctx().data_mut(|d| d.insert_temp(key, f.clone()));
    }
    let k = theme::ease_in_out(((now - f.at - delay) / secs.max(0.05)) as f32);
    if k >= 1.0 || f.old.is_empty() {
        return None;
    }
    ui.ctx().request_repaint_after(std::time::Duration::from_millis(33));
    Some((f.old, k))
}

/// A seek bar along the bottom of full screen, with the times on it.
fn fullscreen_progress(app: &mut App, ui: &mut Ui, screen: Rect, px: f32) {
    let status = app.audio.status.clone();
    let total = status.duration().map_or(0.0, |d| d.as_secs_f32());
    let pos = app.seek_drag.unwrap_or(status.position_smooth().as_secs_f32()).min(total.max(0.0));
    let r = Rect::from_min_max(pos2(screen.left(), screen.bottom() - px), screen.max);
    let resp = ui.interact(r, ui.scope_id().with("full-seek"), Sense::click());
    let resp = named(resp, crate::tr!("ui-seek")).on_hover_cursor(egui::CursorIcon::PointingHand);
    app.seek_wheel.hover(&resp);
    let bar_r = app.look().now_playing.fullscreen_progress_radius;
    ui.painter().rect_filled(r, bar_r, theme::with_alpha(Color32::WHITE, 0.12));
    if total > 0.0 {
        let filled = Rect::from_min_size(r.min, vec2(r.width() * pos / total, r.height()));
        ui.painter().rect_filled(filled, bar_r, theme::with_alpha(Color32::WHITE, 0.32));
        super::ab_loop::paint_loop(app, ui, r, total, pos, bar_r, Color32::WHITE);
        super::ab_loop::loop_menu(app, ui, &resp, r, total, pos);
        let font = theme::semibold((px * 0.55).clamp(10.0, 14.0));
        widgets::time_at(ui, pos2(r.left() + 12.0, r.center().y), egui::Align2::LEFT_CENTER, &super::fmt_time(pos as u32), font.clone(), Color32::WHITE);
        widgets::time_at(ui, pos2(r.right() - 12.0, r.center().y), egui::Align2::RIGHT_CENTER, &super::fmt_end(pos, total, app.time_left), font, Color32::WHITE);
        if resp.clicked()
            && let Some(p) = resp.interact_pointer_pos()
        {
            app.seek_drag = None;
            app.actions.push(Action::Seek(((p.x - r.left()) / r.width()).clamp(0.0, 1.0) * total));
        }
    }
}

/// Header and content rects inside `area`, shared by `behind_panel` and `body`.
fn np_rects(area: Rect, fullscreen: bool) -> (Rect, Rect) {
    let lift = if fullscreen { 0.0 } else { 20.0 - f32::from(super::titlebar::top_margin(20, 44.0)) };
    let header = Rect::from_min_size(area.min - vec2(0.0, lift), vec2(area.width(), 44.0));
    let content = Rect::from_min_max(pos2(area.left(), header.bottom() + 12.0), area.max);
    (header, content)
}

/// Whether the cover stacks over the panel in `content` (a portrait monitor, or a tall,
/// narrow window). It's kept across frames so a window resized near the line doesn't flip.
fn portrait_layout(ctx: &egui::Context, content: Rect) -> bool {
    let id = egui::Id::unique("np-portrait");
    let was = ctx.data(|d| d.get_temp::<bool>(id)).unwrap_or(false);
    let now = is_portrait(content.size(), was);
    if now != was {
        ctx.data_mut(|d| d.insert_temp(id, now));
    }
    now
}

/// The content's height to width from which it stacks, and below which it goes back side
/// by side. Half of a 16:9, 16:10 or 3:2 screen stays under 1.33 however large it is (about 1.2
/// at the usual sizes), so it stays side by side; a portrait monitor comes to about 1.7, a
/// 3:2 tablet stood up to 1.38, a third of a 1440p screen to 1.55.
const PORTRAIT_RATIO: [f32; 2] = [1.35, 1.3];

/// No least size: it's in points, and the smallest window (`MIN_SIZE`) this tall has room
/// for the cover and the panel.
fn is_portrait(content: Vec2, was: bool) -> bool {
    content.y >= content.x * PORTRAIT_RATIO[usize::from(was)]
}

/// The stacked layout's cover column at the top, the artwork's side, and where the theme's
/// card for the song goes: under the cover, or over it with `info_card_top`, at its left edge.
fn portrait_panel(look: &crate::preset::Preset, content: Rect, fullscreen: bool) -> (Rect, f32, Rect) {
    let np = &look.now_playing;
    let text_h = if !np.shows_info_card(fullscreen) && np.shows_title(fullscreen) {
        let [title_px, artist_px] = np.fullscreen_text_px.filter(|_| fullscreen).unwrap_or([np.title_px, np.artist_px]);
        match np.fullscreen_title_card.filter(|_| fullscreen).or(np.title_card) {
            Some(c) => title_px * 1.4 + artist_px * 1.5 + (c.pad * 2.0).max(22.0) + if c.attached { 0.0 } else { 11.0 },
            None => 22.0 + title_px * 1.4 + artist_px * 1.3,
        }
    } else {
        0.0
    };
    // The card has the title, so it takes the text's place (12 apart from the cover).
    let card_h = if np.shows_info_card(fullscreen) { info_card_room(np, content).height() + np.info_card_margin + 12.0 } else { 0.0 };
    let (above, below) = if np.info_card_top { (card_h, text_h) } else { (0.0, text_h + card_h) };
    let top_pad = (content.height() * 0.03).clamp(16.0, 48.0);
    // Up to about half the height, but the panel under it keeps 600 points at least: a few
    // lines even in a theme with large lyrics, in a window only just tall enough to stack.
    let column = (content.height() * 0.48).min(content.height() - 600.0);
    let max_h = (column - top_pad - above - below - 16.0).max(100.0);
    let cs = &look.cover;
    // The theme's limit, but not its steps by window width: here the cover has the whole width.
    let cap = (content.width() * 0.82).min(max_h).min(art_max_px(cs, fullscreen, None));
    let desired = (content.width() * 0.76).min(max_h) * cs.size.clamp(0.65, 1.3);
    let side = desired.min(cap).max(140.0_f32.min(cap));
    let col = Rect::from_min_size(content.min + vec2(0.0, top_pad + above), vec2(content.width(), side + below));
    let edge = (side / 2.0 + np.info_card_margin) * vec2(1.0, 0.0);
    let card = Rect::from_min_max(pos2(col.center().x, col.top() - above) - edge, pos2(col.center().x, col.bottom()) + edge);
    (col, side, card)
}

/// Room for lyrics beside something else.
fn content_wide(ctx: &egui::Context, area: Rect) -> bool {
    !portrait_layout(ctx, area) && area.width() >= 860.0
}

/// Upper pixel bound imposed by the theme on the artwork size; by the window's width
/// (`window_w`) when it has steps.
fn art_max_px(cs: &crate::preset::CoverStyle, fullscreen: bool, window_w: Option<f32>) -> f32 {
    let fs_max = cs.fullscreen.filter(|_| fullscreen).and_then(|f| f.max_px);
    let stepped = window_w.and_then(|w| cs.size_steps.iter().rev().find(|s| w >= s[0])).map(|s| s[1]);
    fs_max.or(stepped).or(if fullscreen && cs.fullscreen.is_some() { None } else { cs.max_px }).unwrap_or(f32::INFINITY)
}

/// Size of the artwork laid out in `col`.
fn art_side(cs: &crate::preset::CoverStyle, col: Rect, fullscreen: bool, window_w: f32) -> f32 {
    let fs = cs.fullscreen.filter(|_| fullscreen).unwrap_or_default();
    let width_frac = fs.width_frac;
    let side = match fs.size_vh.or(cs.size_vh) {
        // As much of the window's height as the theme asks: it may run past the column's
        // top and bottom, but not its sides, or a tall window puts it under the lyrics.
        Some(vh) => ((col.height() + 76.0) * vh).min(col.width()),
        None => (col.width() * 0.82 * cs.size.clamp(0.5, 1.35)).min(col.height() - 110.0).max(160.0),
    };
    let side = match width_frac {
        Some(f) => col.width() * f,
        None => side,
    };
    let side = match cs.max_frac.filter(|_| width_frac.is_none()) {
        Some(f) => side.min(col.width() * f),
        None => side,
    };
    side.min(art_max_px(cs, fullscreen, Some(window_w)))
}

/// The corner layout's cover and title.
fn corner_block(app: &mut App, ui: &mut Ui, r: Rect, track: &crate::model::Track) {
    let look = app.look();
    let side = r.height();
    let art = Rect::from_min_size(r.min, Vec2::splat(side));
    let radius = look.cover.radius_pct.map_or(look.cover.radius, |p| p * side);
    if look.cover.shadow > 0.0 {
        widgets::soft_shadow(ui, art, radius.min(255.0), look.cover.shadow_blur, look.cover.shadow.min(1.0));
    }
    widgets::paint_cover_px(ui, art, &track.thumbs, radius, 1.0, (side * ui.ctx().pixels_per_point()) as u32);
    let cover = named(ui.interact(art, ui.scope_id().with(("corner-cover", &track.id)), Sense::click()), if app.playing() { crate::tr!("ui-pause") } else { crate::tr!("ui-play") }).on_hover_cursor(egui::CursorIcon::PointingHand);
    if cover.clicked() {
        app.actions.push(Action::TogglePlay);
    }
    if cover.hovered() {
        app.volume_wheel.pointed(art, None);
    }
    let x = art.right() + 20.0;
    let w = (r.right() - x).max(40.0);
    let np = &look.now_playing;
    text_at(ui, pos2(x, r.bottom() - np.title_px - np.artist_px - 18.0), &track.title, theme::bold(np.title_px), Color32::WHITE, w);
    let line = track.artist_line();
    widgets::linked_text(ui, pos2(x, r.bottom() - np.artist_px - 8.0), &line, &track.artists, theme::regular(np.artist_px), theme::text_dim(), w, &mut app.actions);
}

/// The most room the theme's card takes in `content`: its text-only card is no wider or taller.
fn info_card_room(np: &crate::preset::NowPlayingStyle, content: Rect) -> Rect {
    let size = vec2((content.width() * 0.34).clamp(220.0, 420.0), 76.0);
    let m = np.info_card_margin;
    if np.info_card_top { Rect::from_min_size(content.min + vec2(m, m), size) } else { Rect::from_min_size(pos2(content.left() + m, content.bottom() - size.y - m), size) }
}

/// The corner card with the song, over a cover that fills the view.
fn info_card(app: &mut App, ui: &mut Ui, content: Rect, track: &crate::model::Track) {
    let np = &app.look().now_playing;
    let r = info_card_room(np, content);
    let [card_title, card_artist] = np.info_card_weights.unwrap_or([crate::preset::Weight::Semibold, crate::preset::Weight::Regular]);
    if np.info_card_text_only {
        let line = track.artist_line();
        let (title_px, artist_px) = (np.title_px.min(18.0), np.artist_px.min(14.0));
        let room = (content.width() * 0.34).clamp(220.0, 420.0) - 28.0;
        let title_w = widgets::galley(ui, &track.title, theme::weighted(card_title, title_px), Color32::WHITE, room).size().x;
        let artist_w = widgets::galley(ui, &line, theme::weighted(card_artist, artist_px), Color32::WHITE, room).size().x;
        let r = Rect::from_min_size(r.min, vec2(title_w.max(artist_w).min(room) + 28.0, title_px * 1.3 + artist_px * 1.3 + 30.0));
        if let Some(g) = app.look().app.glass.title_card {
            crate::shader::frost(ui.painter(), r, crate::shader::Frost { look: g, radius: np.info_card_look[1], opacity: 1.0, fade: 0.0 });
        }
        ui.painter().rect_filled(r, np.info_card_look[1], theme::shade(np.info_card_look[0]));
        let at = r.min + vec2(14.0, 14.0);
        if let Some([y, a]) = np.title_shadow {
            text_at(ui, at + vec2(0.0, y), &track.title, theme::weighted(card_title, title_px), theme::shade(a), room);
        }
        text_at(ui, at, &track.title, theme::weighted(card_title, title_px), Color32::WHITE, room);
        widgets::linked_text(ui, at + vec2(0.0, title_px * 1.3 + 2.0), &line, &track.artists, theme::weighted(card_artist, artist_px), theme::text_dim(), room, &mut app.actions);
        return;
    }
    if let Some(g) = app.look().app.glass.title_card {
        crate::shader::frost(ui.painter(), r, crate::shader::Frost { look: g, radius: np.info_card_look[1], opacity: 1.0, fade: 0.0 });
    }
    ui.painter().rect_filled(r, np.info_card_look[1], theme::shade(np.info_card_look[0]));
    let art = Rect::from_min_size(r.min + vec2(10.0, 10.0), Vec2::splat(56.0));
    widgets::paint_cover(ui, art, &track.thumbs, 8.0, 1.0);
    let w = (r.right() - art.right() - 24.0).max(20.0);
    if let Some([y, a]) = np.title_shadow {
        text_at(ui, pos2(art.right() + 12.0, r.top() + 14.0 + y), &track.title, theme::weighted(card_title, np.title_px.min(18.0)), theme::shade(a), w);
    }
    text_at(ui, pos2(art.right() + 12.0, r.top() + 14.0), &track.title, theme::weighted(card_title, np.title_px.min(18.0)), Color32::WHITE, w);
    let line = track.artist_line();
    widgets::linked_text(ui, pos2(art.right() + 12.0, r.top() + 40.0), &line, &track.artists, theme::weighted(card_artist, np.artist_px.min(14.0)), theme::text_dim(), w, &mut app.actions);
}

/// Since when the pointer has been still over full screen's cover.
fn cover_still_id() -> egui::Id {
    egui::Id::unique("np-cover-still-since")
}

/// Back to showing full screen's cover player, as if the pointer had just moved.
pub(super) fn wake_cover_player(ctx: &egui::Context) {
    ctx.data_mut(|d| d.remove::<f64>(cover_still_id()));
}

/// Full screen's cover as the player, while the pointer's on it: the seek bar, then
/// shuffle, previous, play, next and repeat along its bottom, and the volume up its right
/// edge, to drag, click or scroll, mute under it. A disc keeps them inside its circle. All
/// of it goes, the pointer with it, once the pointer has rested a moment away from them;
/// while paused it stays. Otherwise a hairline along the bottom shows how far in the song is.
#[allow(clippy::too_many_arguments)]
fn cover_player(app: &mut App, ui: &mut Ui, track: &crate::model::Track, art: Rect, hit: Rect, (cr, radius): (egui::CornerRadius, f32), round: bool, on_art: bool, now: f64) {
    let ctx = ui.ctx().clone();
    let side = art.width();
    let s = (side / 520.0).clamp(0.75, 1.2);
    let (c, r) = (art.center(), side / 2.0);
    // How far either side of the middle a line at `y` may reach: inside the disc on a round cover.
    let half_w = |y: f32, inset: f32| if round { (r * r - (y - c.y).powi(2)).max(0.0).sqrt() - inset } else { r - inset };
    let row_y = if round { c.y + r * 0.6 } else { art.bottom() - 44.0 * s };
    let seek_y = row_y - 50.0 * s;
    let label_y = seek_y - 16.0 * s;
    let seek_w = half_w(label_y, 30.0 * s);
    let seek_hit = Rect::from_center_size(pos2(c.x, seek_y), vec2(seek_w * 2.0, 24.0));
    // The volume, mute under it, kept clear of the song's length over the seek bar's end.
    let (vol_x, vol_top, vol_h) = if round { (c.x + r * 0.76, c.y - r * 0.4, r * 0.6) } else { (art.right() - 32.0 * s, c.y - side * 0.26, side * 0.38) };
    let mute_at = pos2(vol_x, (vol_top + vol_h + 22.0 * s).min(label_y - 32.0 * s));
    let bar = Rect::from_min_max(pos2(vol_x - 16.0 * s, vol_top), pos2(vol_x + 16.0 * s, mute_at.y - 22.0 * s));
    // A glyph's disc, `px` across: what `cover_glyph` answers on.
    let disc = |px: f32| px + 22.0;
    // Spread no wider than a disc's chord at the row.
    let gap = (66.0 * s).min(half_w(row_y, disc(20.0 * s) / 2.0 + 4.0) / 2.0);
    let row = Rect::from_center_size(pos2(c.x, row_y), vec2(gap * 4.0, 0.0)).expand(disc(36.0 * s) / 2.0 + 4.0);
    let vol_id = ui.scope_id().with("np-cover-volume");

    // Up while the pointer moves over the cover, and while it's on a control, dragging the
    // volume, a menu's open, or nothing's playing.
    let pointer = ui.input(|i| i.pointer.hover_pos());
    let over = on_art && ui.rect_contains_pointer(hit);
    let on_controls = pointer.is_some_and(|p| row.contains(p) || seek_hit.expand(8.0).contains(p) || bar.expand(8.0).contains(p) || p.distance(mute_at) < disc(17.0 * s) / 2.0 + 4.0);
    let dragging = ctx.is_being_dragged(vol_id) || app.seek_drag.is_some();
    // A held button counts, and a wheel turned for the volume, as for the pointer.
    let moved = super::pointer_hide::stirred(&ctx) || ui.input(|i| !i.events.is_empty());
    let since = match ctx.data(|d| d.get_temp::<f64>(cover_still_id())) {
        Some(t) if !moved => t,
        _ => {
            ctx.data_mut(|d| d.insert_temp(cover_still_id(), now));
            now
        }
    };
    let busy = on_controls || dragging || egui::Popup::is_any_open(&ctx) || !app.playing();
    if on_controls || dragging {
        // In full screen too, where the pointer otherwise goes once it's still.
        super::pointer_hide::keep(&ctx);
    }
    let quiet = !busy && now - since > super::pointer_hide::STILL_SECS;
    // Eased in and out, the dimming and the controls together.
    let shown = theme::anim_bool_soft(&ctx, "np-cover-player", (over || dragging) && !quiet, 0.4);
    if over && !quiet {
        // To see the pointer has been still long enough. Busy (paused, say), it never counts
        // as still: nothing to wait for, and a paused song would wake the window 4 times a second.
        if !busy {
            ctx.request_repaint_after(std::time::Duration::from_millis(250));
        }
    } else if over {
        ctx.set_cursor_icon(egui::CursorIcon::None);
    }

    // Dimmed just enough for the white controls: on a square cover from nothing at the top to
    // most at the row, a disc evenly.
    if shown > 0.01 {
        if round {
            ui.painter().circle_filled(c, r, theme::shade(0.22 * shown));
        } else {
            super::shell::picture_wash(ui.painter(), art, cr, radius, art.y_range(), 0.0, 0.42 * shown);
        }
    }
    // Always, how far into the song it is: a hairline along the cover's bottom that rises into
    // the seek bar as the controls come up, and settles back as they go. Not where the theme
    // has its own along the screen's bottom.
    let times = song_times(app, track);
    let morphing = shown < 0.99 && times.1 > 0.0 && app.look().now_playing.fullscreen_progress_px <= 0.0;
    if morphing {
        let rest_y = if round { c.y + r * 0.86 } else { art.bottom() - 12.0 * s };
        let rest_w = half_w(rest_y, radius.max(12.0 * s).min(r * 0.3));
        let y = egui::lerp(rest_y..=seek_y, shown);
        let w = egui::lerp(rest_w..=seek_w, shown);
        let thick = egui::lerp(2.0..=3.0, shown);
        let line = Rect::from_center_size(pos2(c.x, y), vec2(w * 2.0, thick));
        // Edged in dark at rest, to stay seen on a light cover; the seek bar's own track as it rises.
        ui.painter().rect_filled(line.expand(1.0), thick / 2.0 + 1.0, theme::shade(0.3 * (1.0 - shown)));
        ui.painter().rect_filled(line, thick / 2.0, theme::with_alpha(Color32::WHITE, 0.25 * shown));
        let filled = Rect::from_min_size(line.min, vec2(line.width() * times.0 / times.1, thick));
        ui.painter().rect_filled(filled, thick / 2.0, theme::with_alpha(Color32::WHITE, egui::lerp(0.9..=1.0, shown)));
    }
    if shown <= 0.01 {
        return;
    }
    let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(art));
    cui.multiply_opacity(shown);
    let ui = &mut cui;

    let playing = app.playing() || app.buffering;
    let (rep_glyph, rep_on) = match app.queue.repeat {
        super::Repeat::Off => (icon::REPEAT, false),
        super::Repeat::All => (icon::REPEAT, true),
        super::Repeat::One => (icon::REPEAT_1, true),
    };
    // The seek bar over the row, the time so far and the song's length above its ends.
    if times.1 > 0.0 {
        let font = theme::semibold(12.0 * s);
        let dim = theme::with_alpha(Color32::WHITE, 0.75);
        widgets::time_at(ui, pos2(seek_hit.left(), label_y), egui::Align2::LEFT_CENTER, &super::fmt_time(times.0 as u32), font.clone(), dim);
        widgets::time_at(ui, pos2(seek_hit.right(), label_y), egui::Align2::RIGHT_CENTER, &super::fmt_end(times.0, times.1, app.time_left), font, dim);
    }
    // Taking over from the rising hairline once it's arrived, in the same place and size.
    if !morphing {
        seek_line(app, ui, seek_hit, ui.scope_id().with("np-cover-seek"), times, Color32::WHITE);
    }

    let at = |k: f32| pos2(c.x + gap * k, row_y);
    if cover_glyph(ui, at(-2.0), icon::SHUFFLE, 20.0 * s, "shuffle", crate::tr!("ui-shuffle"), app.queue.shuffled()).clicked() {
        app.toggle_shuffle();
    }
    if cover_glyph(ui, at(-1.0), icon::SKIP_BACK, 26.0 * s, "prev", crate::tr!("ui-previous"), true).clicked() {
        app.prev();
    }
    if cover_glyph(ui, at(0.0), if playing { icon::PAUSE } else { icon::PLAY }, 36.0 * s, "play", if playing { crate::tr!("ui-pause") } else { crate::tr!("ui-play") }, true).clicked() {
        app.actions.push(Action::TogglePlay);
    }
    if cover_glyph(ui, at(1.0), icon::SKIP_FORWARD, 26.0 * s, "next", crate::tr!("ui-next"), true).clicked() {
        app.next();
    }
    if cover_glyph(ui, at(2.0), rep_glyph, 20.0 * s, "repeat", crate::tr!("ui-repeat"), rep_on).clicked() {
        app.queue.repeat = app.queue.repeat.next();
    }
    if rep_on {
        ui.painter().circle_filled(at(2.0) + vec2(0.0, 19.0 * s), 2.0, Color32::WHITE);
    }

    // The volume: a slim bar that widens inwards under the pointer, its outer edge staying
    // put, filled from the bottom.
    let vol = app.audio.volume();
    let vresp = ui.interact(bar, vol_id, Sense::click_and_drag()).on_hover_cursor(egui::CursorIcon::PointingHand);
    vresp.widget_info(|| egui::WidgetInfo::slider(true, vol as f64, crate::tr!("ui-volume")));
    let lit = theme::anim_bool(&ctx, vol_id.with("h"), vresp.hovered() || vresp.dragged(), 0.15);
    let w = (6.0 + 5.0 * lit) * s;
    let outer = vol_x + 3.0 * s;
    let track_r = Rect::from_min_max(pos2(outer - w, bar.top()), pos2(outer, bar.bottom()));
    ui.painter().rect_filled(track_r.expand(1.0), w / 2.0 + 1.0, theme::shade(0.2));
    ui.painter().rect_filled(track_r, w / 2.0, theme::with_alpha(Color32::WHITE, 0.28));
    let fill = Rect::from_min_max(pos2(track_r.left(), track_r.bottom() - track_r.height() * vol), track_r.max);
    ui.painter().rect_filled(fill, w / 2.0, Color32::WHITE);
    if lit > 0.0 {
        let y = fill.top().clamp(track_r.top() + 8.0, track_r.bottom() - 8.0);
        let pct = format!("{}%", (vol * 100.0).round());
        ui.painter().text(pos2(track_r.left() - 10.0 * s, y), egui::Align2::RIGHT_CENTER, pct, theme::semibold(12.0 * s), theme::with_alpha(Color32::WHITE, lit));
    }
    if let Some(p) = vresp.interact_pointer_pos()
        && (vresp.dragged() || vresp.clicked())
    {
        app.audio.set_volume(((track_r.bottom() - p.y) / track_r.height()).clamp(0.0, 1.0));
    }
    let vglyph = if vol == 0.0 { icon::VOLUME_X } else if vol < 0.5 { icon::VOLUME_1 } else { icon::VOLUME_2 };
    let mute = cover_glyph(ui, mute_at, vglyph, 17.0 * s, "mute", if vol > 0.0 { crate::tr!("ui-mute") } else { crate::tr!("ui-unmute") }, true);
    if mute.clicked() {
        super::mini::toggle_mute(app, ui);
    }
    if vresp.hovered() || mute.hovered() {
        let scroll = super::autoscroll::wheel_y(ui);
        if scroll != 0.0 {
            app.audio.set_volume((app.audio.volume() + scroll * app.volume_per_px()).clamp(0.0, 1.0));
        }
    }
}

/// A white glyph on full screen's cover, a soft disc behind it under the pointer. `on`:
/// fully white; off (as Repeat is), a little dimmer. `key` keeps its id while `name` changes.
fn cover_glyph(ui: &Ui, c: egui::Pos2, glyph: char, px: f32, key: &str, name: &str, on: bool) -> egui::Response {
    let d = px + 22.0;
    let rect = Rect::from_center_size(c, Vec2::splat(d));
    let resp = named(ui.interact(rect, ui.scope_id().with(("np-cover-player", key)), Sense::click()), name).on_hover_text(name).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.0 {
        ui.painter().circle_filled(c, d / 2.0, theme::with_alpha(Color32::WHITE, 0.14 * h));
    }
    widgets::focus_ring(ui, &resp, rect, d / 2.0);
    let press = if resp.is_pointer_button_down_on() { 0.9 } else { 1.0 + 0.08 * h };
    let a = if on { 1.0 } else { 0.6 + 0.4 * h };
    widgets::icon_at(ui, c, glyph, px * press, theme::with_alpha(Color32::WHITE, a));
    resp
}

/// Artwork with the title and artists under it, laid out in `col`. `px`: the size to
/// fetch the image at (fixed while the column animates). `stacked`: `(side, glide)` for
/// the stacked portrait layout.
#[allow(clippy::too_many_arguments)]
fn cover_column(app: &mut App, ui: &mut Ui, col: Rect, track: &crate::model::Track, no_lyrics: bool, now: f64, px: u32, stacked: Option<(f32, f32)>, hero_active: bool) {
    use crate::preset::Shape;
    let look = app.look();
    let cs = &look.cover;
    let np = &look.now_playing;
    let side = stacked.map_or_else(|| art_side(cs, col, app.fullscreen, ui.ctx().content_rect().width()), |(s, _)| s);
    let free = 1.0 - stacked.map_or(0.0, |(_, g)| g);
    // Opening now playing, the cover grows into place.
    let (np_p, _) = peek_transition(ui.ctx());
    let opened = if cs.open_scale < 1.0 || cs.open_slide != 0.0 || cs.open_fade { theme::anim_bool_timed(ui.ctx(), "np-cover-open", app.np_open || np_p > 0.01, cs.open_secs) } else { 1.0 };
    let mut opening = if cs.open_scale < 1.0 { egui::lerp(cs.open_scale..=1.0, opened) } else { 1.0 };
    let fs = cs.fullscreen.filter(|_| app.fullscreen).unwrap_or_default();
    // Leaving full screen, it settles from a little bigger.
    // Going full screen, it grows from a little smaller. One value both ways, read every
    // frame: one read only on arriving would already be at its end.
    let mut settling = 0.0;
    let mut settle_fade = 1.0f32;
    if let Some(f) = cs.fullscreen.filter(|f| f.enter.is_some() || f.leave.is_some()) {
        let (step, shift) = if app.fullscreen { (f.enter, f.enter_shift_vh) } else { (f.leave, f.leave_shift_vh) };
        let secs = step.map_or(0.0, |[_, s]| s).max(0.01);
        let full = ui.ctx().animate_bool_with_time(egui::Id::unique("np-cover-full"), app.fullscreen, secs / theme::anim_speed());
        let p = theme::ease_out(if app.fullscreen { full } else { 1.0 - full });
        if let Some([from, _]) = step {
            opening *= egui::lerp(from..=1.0, p);
            settling = shift * (1.0 - p);
            if f.settle_fade > 0.0 {
                settle_fade = (p / f.settle_fade).min(1.0);
            }
        }
    }
    let window_h = ui.ctx().content_rect().height();
    let [pad_x, pad_y] = fs.padding.unwrap_or(cs.padding);
    let shift = (vec2(cs.offset_vh[0], cs.offset_vh[1]) * window_h + vec2(pad_x, pad_y)) * free;
    let center_y = col.top() + side / 2.0 + (col.height() - side - 110.0).max(0.0) * 0.35 * free;
    let art = Rect::from_center_size(pos2(col.center().x, center_y), Vec2::splat(side)).translate(shift);
    let art = Rect::from_center_size(art.center(), art.size() * opening).translate(vec2(cs.open_slide * side * (1.0 - opened), settling * window_h));
    if cs.open_fade {
        ui.multiply_opacity(opened.clamp(0.0, 1.0));
    }
    if settle_fade < 1.0 {
        ui.multiply_opacity(settle_fade);
    }
    let round = cs.shape != Shape::Rounded && !fs.plain_shape;
    let radius = if round { side / 2.0 } else { fs.radius.or(fs.radius_pct.map(|p| p * side)).unwrap_or(cs.radius_pct.map_or(cs.radius, |p| p * side)).clamp(0.0, (side / 2.0).max(0.0)) };
    set_hero_target(ui.ctx(), art, radius, px);
    let top_only = cs.top_only || fs.top_only;
    let cr = if top_only && !round { egui::CornerRadius { nw: radius.min(255.0) as u8, ne: radius.min(255.0) as u8, sw: 0, se: 0 } } else { egui::CornerRadius::same(radius.min(255.0) as u8) };
    let shadow_a = fs.shadow.unwrap_or(cs.shadow);
    if !hero_active && shadow_a > 0.0 {
        // Corner radii stop at 255: a bigger disc's rounded-rectangle shadow shows as a square.
        // A theme with an offset has said where it goes; with none, the usual drop.
        if round && art.width() / 2.0 > 255.0 {
            widgets::disc_shadow(ui, art.center(), art.width() / 2.0, cs.shadow_blur, shadow_a.min(1.0));
        } else if cs.shadow_offset != 0.0 {
            widgets::soft_shadow_placed(ui, art.translate(vec2(0.0, cs.shadow_offset)), radius.min(255.0), cs.shadow_blur, shadow_a.min(1.0));
        } else {
            widgets::soft_shadow(ui, art, radius.min(255.0), cs.shadow_blur, shadow_a.min(1.0));
        }
    }
    if !hero_active {
        for [y, blur, a] in [cs.shadow2, cs.shadow3, cs.shadow4, cs.shadow5].into_iter().flatten() {
            widgets::soft_shadow_placed(ui, art.translate(vec2(0.0, y)), radius.min(255.0), blur, a);
        }
    }
    if cs.opacity < 1.0 {
        ui.multiply_opacity(cs.opacity);
    }
    let brightness = fs.brightness.unwrap_or(cs.brightness);
    let tint = Color32::from_gray((brightness.clamp(0.1, 1.0) * 255.0) as u8);
    if hero_active {
        // The flying hero layer draws the cover smoothly between the bar and this slot.
    } else if round {
        if cs.shape == Shape::Record && (app.playing() || cs.spin_when_paused) {
            // Real time since the last frame: egui's smoothed estimate makes uneven frames step.
            let last_id = egui::Id::unique("record-last-frame");
            let dt = (now - ui.ctx().data(|d| d.get_temp::<f64>(last_id)).unwrap_or(now)).clamp(0.0, 0.1);
            ui.ctx().data_mut(|d| d.insert_temp(last_id, now));
            app.record_angle = (app.record_angle + dt * std::f64::consts::TAU / cs.spin_secs.max(4.0) as f64) % std::f64::consts::TAU;
            // At the usual 30 fps a huge disc's edge visibly steps, and paused nothing would draw it at all.
            if !app.window_hidden {
                super::pace::repaint_after(ui.ctx(), std::time::Duration::from_millis(16));
            }
        }
        let angle = if cs.shape == Shape::Record { app.record_angle as f32 } else { 0.0 };
        widgets::paint_disc(ui, art.center(), side / 2.0, &track.thumbs, angle, tint, px);
        if cs.shape == Shape::Record && cs.record_details {
            // Vinyl: faint grooves and a spindle hole.
            let p = ui.painter();
            for i in 1..6 {
                p.circle_stroke(art.center(), side / 2.0 * (0.42 + i as f32 * 0.1), egui::Stroke::new(1.0, theme::shade(0.18)));
            }
            p.circle_filled(art.center(), side * 0.09, theme::shade(0.35));
            p.circle_filled(art.center(), side * 0.022, Color32::from_rgb(10, 10, 12));
        }
    } else {
        if top_only {
            widgets::paint_cover_corners(ui, art, &track.thumbs, cr, px);
        } else {
            widgets::paint_cover_px(ui, art, &track.thumbs, radius, 1.0, px);
        }
        // The animated cover over the still one, faded in once it's moving. Sized to the
        // cover as drawn: `px` is the biggest it may glide to, which can be twice that.
        let drawn = (side * ui.ctx().pixels_per_point()) as u32;
        if let Some((tex, shown)) = cover_clip(app, ui.ctx(), track, drawn, now) {
            egui::Image::from_texture(&tex).corner_radius(cr).tint(Color32::WHITE.gamma_multiply(shown)).paint_at(ui, art);
        }
        if brightness < 0.99 {
            ui.painter().rect_filled(art, cr, theme::shade(1.0 - brightness));
        }
        if let Some([from, to]) = cs.overlay_gradient {
            super::shell::picture_wash(ui.painter(), art, cr, radius, art.y_range(), from, to);
        }
    }
    if cs.opacity < 1.0 {
        ui.multiply_opacity(1.0 / cs.opacity.max(0.01));
    }
    if cs.outline[0] > 0.0 && !fs.no_outline {
        if round {
            ui.painter().circle_stroke(art.center(), art.width() / 2.0 - cs.outline[0] / 2.0, egui::Stroke::new(cs.outline[0], theme::with_alpha(Color32::WHITE, cs.outline[1])));
        } else {
            ui.painter().rect_stroke(art, cr, egui::Stroke::new(cs.outline[0], theme::with_alpha(Color32::WHITE, cs.outline[1])), egui::StrokeKind::Inside);
        }
    }
    // Below the header, whose buttons a tall cover would otherwise sit on top of; a disc only
    // answers on the disc, not in the corners of its square.
    let hit = art.with_min_y(art.top().max(col.top()));
    let cover = named(ui.interact(hit, ui.scope_id().with(("cover-playback", &track.id)), Sense::click()), if app.playing() { crate::tr!("ui-pause") } else { crate::tr!("ui-play") });
    let on_art = !round || ui.input(|i| i.pointer.hover_pos()).is_some_and(|p| p.distance(art.center()) <= art.width() / 2.0);
    let cover = if on_art { cover.on_hover_cursor(egui::CursorIcon::PointingHand) } else { cover };
    // Full screen has no player bar: the cover is the player there, its own buttons and dimming.
    let player = app.fullscreen && art.width() >= 280.0;
    let hover = theme::anim_bool(ui.ctx(), ("cover-playback-hover", &track.id), !player && cover.hovered() && on_art, 0.16);
    if hover > 0.0 {
        if round {
            ui.painter().circle_filled(art.center(), art.width() / 2.0, theme::shade(cs.hover_dim * hover));
        } else {
            ui.painter().rect_filled(art, cr, theme::shade(cs.hover_dim * hover));
        }
        if !np.cover_play_bare {
            ui.painter().circle_filled(art.center(), np.cover_play_px / 2.0, theme::shade(0.58 * hover));
        }
        let grown = if np.cover_play_hover != 1.0 && ui.rect_contains_pointer(Rect::from_center_size(art.center(), Vec2::splat(np.cover_play_px))) { np.cover_play_hover } else { 1.0 };
        widgets::icon_at(ui, art.center(), if app.playing() || app.buffering { icon::PAUSE } else { icon::PLAY }, np.cover_play_px * 0.49 * grown, theme::with_alpha(Color32::WHITE, hover));
    }
    if cover.clicked() && on_art { app.actions.push(Action::TogglePlay); }
    // The wheel over the cover sets the volume. Full screen's controls on it keep the pointer.
    if cover.hovered() && on_art {
        app.volume_wheel.pointed(hit, round.then(|| (art.center(), art.width() / 2.0)));
    }
    if player {
        cover_player(app, ui, track, art, hit, (cr, radius), round, on_art, now);
    }
    // Previous and next on the cover too, for themes that put the transport there. The bar still has them.
    let near_cover = ui.input(|i| i.pointer.hover_pos()).is_some_and(|p| art.contains(p));
    if !player && np.cover_progress && near_cover {
        let status = app.audio.status.clone();
        let total = status.duration().map_or(0.0, |d| d.as_secs_f32());
        let pos = app.seek_drag.unwrap_or(status.position_smooth().as_secs_f32()).min(total.max(0.0));
        let cap = Rect::from_center_size(pos2(art.center().x, art.bottom() - 34.0), vec2((art.width() - 40.0).max(120.0), 34.0));
        if let Some(g) = look.app.glass.tabs {
            crate::shader::frost(ui.painter(), cap, crate::shader::Frost { look: g, radius: 17.0, opacity: 1.0, fade: 0.0 });
        }
        ui.painter().rect_filled(cap, 17.0, theme::shade(0.4));
        let font = theme::semibold(12.0);
        widgets::time_at(ui, cap.left_center() + vec2(14.0, 0.0), egui::Align2::LEFT_CENTER, &super::fmt_time(pos as u32), font.clone(), Color32::WHITE);
        widgets::time_at(ui, cap.right_center() - vec2(14.0, 0.0), egui::Align2::RIGHT_CENTER, &super::fmt_end(pos, total, app.time_left), font, Color32::WHITE);
        let line = Rect::from_center_size(cap.center(), vec2((cap.width() - 110.0).max(40.0), 4.0));
        let seek = named(ui.interact(line.expand2(vec2(0.0, 10.0)), ui.scope_id().with("cover-seek"), Sense::click()), crate::tr!("ui-seek")).on_hover_cursor(egui::CursorIcon::PointingHand);
        app.seek_wheel.hover(&seek);
        ui.painter().rect_filled(line, 2.0, theme::with_alpha(Color32::WHITE, 0.25));
        if total > 0.0 {
            ui.painter().rect_filled(Rect::from_min_size(line.min, vec2(line.width() * pos / total, 4.0)), 2.0, Color32::WHITE);
            super::ab_loop::paint_loop(app, ui, line, total, pos, 2.0, Color32::WHITE);
            super::ab_loop::loop_menu(app, ui, &seek, line, total, pos);
            if seek.clicked()
                && let Some(p) = seek.interact_pointer_pos()
            {
                app.seek_drag = None;
                app.actions.push(Action::Seek(((p.x - line.left()) / line.width()).clamp(0.0, 1.0) * total));
            }
        }
    }
    let fs_buttons = np.fullscreen_cover_buttons.filter(|_| app.fullscreen);
    if !player && (np.cover_controls || fs_buttons.is_some()) && near_cover {
        let [btn_px, btn_a, btn_grow] = fs_buttons.unwrap_or(np.cover_buttons);
        let btn_px = btn_px.max(36.0);
        for (dx, glyph, name, next) in [(-74.0, icon::SKIP_BACK, crate::tr!("ui-previous"), false), (74.0, icon::SKIP_FORWARD, crate::tr!("ui-next"), true)] {
            let r = Rect::from_center_size(art.center() + vec2(dx, 0.0), Vec2::splat(btn_px));
            let resp = named(ui.interact(r, ui.scope_id().with(("cover-ctl", name)), Sense::click()), name).on_hover_text(name).on_hover_cursor(egui::CursorIcon::PointingHand);
            ui.painter().circle_filled(r.center(), btn_px / 2.0 * if resp.hovered() { btn_grow } else { 1.0 }, theme::shade(if resp.hovered() { (btn_a + 0.22).min(1.0) } else { btn_a }));
            widgets::icon_at(ui, r.center(), glyph, 20.0, Color32::WHITE);
            if resp.clicked() {
                if next {
                    app.next();
                } else {
                    app.prev();
                }
            }
        }
    }
    let [title_px, artist_px] = np.fullscreen_text_px.filter(|_| app.fullscreen).unwrap_or([np.title_px, np.artist_px]);
    let title_card = np.fullscreen_title_card.filter(|_| app.fullscreen).or(np.title_card);
    let pad = title_card.map_or(0.0, |c| c.pad);
    let w = side.min(col.width()).min(np.title_max_px.unwrap_or(f32::INFINITY)) - pad * 2.0;
    let joined = title_card.is_some_and(|c| c.attached);
    let title_y = art.bottom().min(col.bottom() - title_px - artist_px - 24.0) + if joined { pad.max(12.0) } else { 22.0 };
    let line = track.artist_line();
    // With the theme's card (`np_content` puts it in the corner), no title here.
    if !np.shows_info_card(app.fullscreen) && np.shows_title(app.fullscreen) {
        let (title_font, artist_font) = if np.title_lyric_font {
            (theme::lyric_font(&look.lyrics.font, np.title_weight, title_px), theme::lyric_font(&look.lyrics.font, np.artist_weight, artist_px))
        } else {
            (theme::weighted(np.fullscreen_title_weight.filter(|_| app.fullscreen).unwrap_or(np.title_weight), title_px), theme::weighted(np.artist_weight, artist_px))
        };
        // A card around the block, joined to the cover.
        if let Some(card) = title_card {
            let box_h = title_px * 1.4 + artist_px * 1.5 + (pad * 2.0).max(22.0);
            let r = Rect::from_min_size(pos2(art.left(), if card.attached { art.bottom() } else { title_y - 11.0 }), vec2(art.width(), box_h));
            let corners = if card.attached { egui::CornerRadius { nw: 0, ne: 0, sw: card.radius as u8, se: card.radius as u8 } } else { egui::CornerRadius::same(card.radius as u8) };
            if let Some([y, blur, a]) = card.shadow {
                widgets::soft_shadow(ui, r.translate(vec2(0.0, y)), card.radius, blur, a);
            }
            if let Some(g) = look.app.glass.title_card {
                crate::shader::frost(ui.painter(), r, crate::shader::Frost { look: g, radius: if card.attached { 0.0 } else { card.radius }, opacity: 1.0, fade: 0.0 });
            }
            ui.painter().rect_filled(r, corners, theme::with_alpha(Color32::WHITE, card.fill));
            if card.stroke > 0.0 {
                if card.dashed {
                    let c = egui::Stroke::new(1.0, theme::with_alpha(Color32::WHITE, card.stroke));
                    let p = |x: f32, y: f32| pos2(x, y);
                    let path = [p(r.left(), r.top()), p(r.right(), r.top()), p(r.right(), r.bottom()), p(r.left(), r.bottom()), p(r.left(), r.top())];
                    ui.painter().extend(egui::Shape::dashed_line(&path, c, 6.0, 4.0));
                } else {
                    ui.painter().rect_stroke(r, corners, egui::Stroke::new(1.0, theme::with_alpha(Color32::WHITE, card.stroke)), egui::StrokeKind::Inside);
                }
            }
        }
        // Laid out in the block's alignment.
        let at = |text: &str, font: egui::FontId, ui: &Ui| {
            let g = widgets::galley(ui, text, font, Color32::WHITE, w);
            match np.title_align {
                crate::preset::Align::Left => art.left() + pad,
                crate::preset::Align::Center => col.center().x - g.size().x / 2.0,
                crate::preset::Align::Right => art.right() - pad - g.size().x,
            }
        };
        let title_x = at(&track.title, title_font.clone(), ui);
        let artist_x = at(&line, artist_font.clone(), ui);
        if let Some([down, a]) = np.title_shadow {
            text_at(ui, pos2(title_x, title_y + down), &track.title, title_font.clone(), theme::shade(a), w);
        }
        if np.title_edge_fade > 0.0 {
            widgets::faded_text_at(ui, pos2(title_x, title_y), &track.title, title_font, theme::with_alpha(Color32::WHITE, np.title_alpha), w, np.title_edge_fade);
        } else {
            widgets::title_at(ui, pos2(title_x, title_y), &track.title, track.explicit, title_font, theme::with_alpha(Color32::WHITE, np.title_alpha), w);
        }
        // Each artist opens their own page (features included).
        widgets::linked_text(ui, pos2(artist_x, title_y + title_px * 1.4), &line, &track.artists, artist_font, theme::with_alpha(theme::text_dim(), np.artist_alpha), w, &mut app.actions);
    }
    if no_lyrics && app.np_tab == NpTab::Lyrics {
        // A brief note, faded out after a few seconds.
        let since = ui.ctx().memory_mut(|m| *m.data.get_temp_mut_or_insert_with(egui::Id::unique(("no-lyrics", &track.id)), || now));
        let nl = np.no_lyrics;
        let a = if nl.stays { 1.0 } else { (1.0 - ((now - since - 3.0) / theme::secs(1.0)) as f32).clamp(0.0, 1.0) };
        if a > 0.0 {
            let c = theme::with_alpha(theme::text_dim(), a * 0.8);
            let y = title_y + title_px * 1.4 + artist_px * 1.6;
            let message = if np.no_lyrics_text.is_empty() { crate::tr!("player-no-lyrics") } else { &np.no_lyrics_text };
            let y = if nl.icon {
                widgets::icon_at(ui, pos2(art.center().x, y + nl.rem * 14.0), icon::MUSIC, nl.rem * 24.0, c);
                y + nl.rem * 28.0
            } else {
                y
            };
            let size = (nl.rem * 10.0).max(12.0);
            let g = widgets::galley_wrapped(ui, message, theme::regular(size), c, col.width(), 3);
            let x = if nl.rem > 2.0 { col.center().x - g.size().x / 2.0 } else { art.left() };
            ui.painter().galley(pos2(x, y), g, c);
            // Frames only for the fade-out.
            let wait = (since + 3.0 - now).max(0.0);
            if !nl.stays {
                ui.ctx().request_repaint_after(std::time::Duration::from_secs_f64(if wait > 0.0 { wait } else { 0.033 }));
            }
        }
    }
}

/// Where the Song/Video switch goes: its own row, the header it's centered in.
fn song_video_switch_at(app: &App, ui: &Ui, header: Rect) -> (Rect, Rect) {
    let look = app.look().now_playing.switch;
    // In the bottom corner, in some themes, rather than in the middle of the header.
    let corner_x = if look.at_right { ui.max_rect().right() - 170.0 } else { ui.max_rect().left() };
    let header = if look.at_corner { Rect::from_min_size(pos2(corner_x, ui.max_rect().bottom() - header.height()), vec2(170.0, header.height())) } else { header };
    let header = header.translate(vec2(0.0, look.y_offset_full.filter(|_| app.fullscreen).unwrap_or(0.0)));
    (Rect::from_center_size(header.center(), vec2(170.0, header.height())), header)
}

/// Song or Video, in the middle of the header, as YouTube Music's own apps have it.
fn song_video_switch(app: &mut App, ui: &mut Ui, header: Rect) {
    let look = app.look().now_playing.switch;
    let (rect, header) = song_video_switch_at(app, ui, header);
    let mut row = ui.new_child(egui::UiBuilder::new().max_rect(rect).layout(egui::Layout::left_to_right(egui::Align::Center)));
    row.spacing_mut().item_spacing.x = 6.0;
    if look.back.is_some() || look.stroke > 0.0 {
        let back = Rect::from_center_size(header.center(), vec2(150.0, 42.0));
        let radius = look.radius.unwrap_or(21.0);
        if let Some(g) = app.look().app.glass.switch {
            crate::shader::frost(ui.painter(), back, crate::shader::Frost { look: g, radius, opacity: 1.0, fade: 0.0 });
        }
        if let Some([y, blur, a]) = look.shadow {
            widgets::soft_shadow(ui, back.translate(vec2(0.0, y)), radius, blur, a);
        }
        let base = if look.back_black { Color32::BLACK } else { Color32::WHITE };
        ui.painter().rect_filled(back, radius, theme::with_alpha(base, look.back.unwrap_or(0.0)));
        if look.stroke > 0.0 {
            ui.painter().rect_stroke(back, radius, egui::Stroke::new(1.0, theme::with_alpha(Color32::WHITE, look.stroke)), egui::StrokeKind::Inside);
        }
    }
    let picked = app.video_picked();
    if let Some(a) = look.selected {
        let cell = Rect::from_center_size(header.center() + vec2(if picked { 34.0 } else { -36.0 }, 0.0), vec2(68.0, 34.0));
        ui.painter().rect_filled(cell, look.radius.unwrap_or(17.0), theme::with_alpha(Color32::WHITE, a));
    }
    let (song, video) = if look.plain {
        // Plain words in the same places as the selected fill above.
        let word = |ui: &mut Ui, label: &str, x: f32, on: bool| {
            let r = Rect::from_center_size(header.center() + vec2(x, 0.0), vec2(68.0, 34.0));
            let resp = named(ui.interact(r, ui.scope_id().with(("av", label)), Sense::click()), label).on_hover_cursor(egui::CursorIcon::PointingHand);
            let c = if on || resp.hovered() { Color32::WHITE } else { theme::text_dim() };
            if !super::vector::paint(ui, &label.to_lowercase(), r.center(), 18.0, c) {
                ui.painter().text(r.center(), egui::Align2::CENTER_CENTER, label, theme::semibold(13.5), c);
            }
            widgets::focus_ring(ui, &resp, r, look.radius.unwrap_or(17.0));
            resp.clicked()
        };
        (word(ui, crate::tr!("ui-song"), -36.0, !picked), word(ui, crate::tr!("ui-video"), 34.0, picked))
    } else {
        (widgets::chip(&mut row, crate::tr!("ui-song"), !picked).clicked(), widgets::chip(&mut row, crate::tr!("ui-video"), picked).clicked())
    };
    if (song && picked) || (video && !picked) {
        // The switch is this play's choice: the "Show music videos" setting stays as it is.
        app.actions.push(Action::SongVideo(!picked));
    }
}

/// The video as the whole view, with Up next or Related beside it when that's open.
fn video_stage(app: &mut App, ui: &mut Ui, content: Rect, track: &crate::model::Track) {
    let frame = video_frame(app, ui.ctx(), track);
    // Up next or Related: beside the video, or under it when there's no room.
    let related = app.np_tab == NpTab::Related;
    let side = app.np_tab == NpTab::UpNext || related;
    let queue_w = if side && content.width() > 900.0 && !portrait_layout(ui.ctx(), content) { 360.0 } else { 0.0 };
    let queue_h = if side && queue_w == 0.0 { content.height() * 0.45 } else { 0.0 };
    let stage = Rect::from_min_max(content.min, pos2(content.right() - queue_w, content.bottom() - queue_h));
    let (w, h) = frame.as_ref().map_or((16.0, 9.0), |t| (t.size()[0] as f32, t.size()[1] as f32));
    let room_w = match app.look().now_playing.video_max_frac.filter(|_| app.fullscreen) {
        Some(f) => stage.width() * f,
        None => stage.width(),
    };
    let scale = (room_w / w.max(1.0)).min((stage.height() - 64.0).max(120.0) / h.max(1.0));
    let fit = vec2(w * scale, h * scale);
    // In the middle of what's left over, with the title under it (the 64 kept for it): a
    // window taller than the video is wide leaves room above and below, not all below.
    let top = stage.top() + ((stage.height() - 64.0 - fit.y) / 2.0).max(0.0);
    let picture = Rect::from_center_size(pos2(stage.center().x, top + fit.y / 2.0), fit);
    let look = app.look();
    let radius = egui::CornerRadius::same(look.now_playing.video_radius.unwrap_or(look.cover.radius_pct.map_or(look.cover.radius, |p| p * fit.y)).clamp(0.0, 255.0) as u8);
    match &frame {
        Some(tex) => {
            egui::Image::from_texture((tex.id(), fit)).corner_radius(radius).paint_at(ui, picture);
        }
        None => video_placeholder(ui, picture, track, radius.nw as f32),
    }
    let cover = named(ui.interact(picture, ui.scope_id().with(("video-playback", &track.id)), Sense::click()), if app.playing() { crate::tr!("ui-pause") } else { crate::tr!("ui-play") }).on_hover_cursor(egui::CursorIcon::PointingHand);
    let hover = theme::anim_bool(ui.ctx(), ("video-playback-hover", &track.id), cover.hovered(), 0.16);
    if hover > 0.0 {
        ui.painter().circle_filled(picture.center(), 38.0, theme::shade(0.58 * hover));
        widgets::icon_at(ui, picture.center(), if app.playing() || app.buffering { icon::PAUSE } else { icon::PLAY }, 37.0, theme::with_alpha(Color32::WHITE, hover));
    }
    if cover.double_clicked() {
        // The first of the two clicks paused it, or played it: back as it was.
        app.actions.push(Action::TogglePlay);
        app.set_video_fullscreen(ui.ctx(), true);
    } else if cover.clicked() {
        app.actions.push(Action::TogglePlay);
    }
    // Picture in picture at the video's top right while it's pointed at, full screen at
    // its bottom right.
    if ui.rect_contains_pointer(picture) || hover > 0.0 {
        let over = if ui.rect_contains_pointer(picture) { 1.0 } else { hover };
        let pip = pos2(picture.right() - 30.0, picture.top() + 30.0);
        if corner_button(ui, pip, icon::PICTURE_IN_PICTURE, &crate::tr!("player-with-shortcut", action = crate::tr!("player-pip"), key = "Ctrl+M"), over).clicked() {
            app.actions.push(Action::Mini(true));
        }
        let full = pos2(picture.right() - 30.0, picture.bottom() - 30.0);
        if corner_button(ui, full, icon::EXPAND, &crate::tr!("player-with-shortcut", action = crate::tr!("player-full-screen"), key = "F"), over).clicked() {
            app.set_video_fullscreen(ui.ctx(), true);
        }
    }
    let y = picture.bottom() + 12.0;
    let np = &look.now_playing;
    let (title_px, artist_px) = (np.title_px.min(22.0), np.artist_px.min(15.0));
    let line = track.artist_line();
    if np.shows_title(app.fullscreen) {
        let x_of = |text: &str, font: egui::FontId, ui: &Ui| match np.title_align {
            crate::preset::Align::Left => picture.left(),
            crate::preset::Align::Center => picture.center().x - widgets::galley(ui, text, font, Color32::WHITE, fit.x).size().x / 2.0,
            crate::preset::Align::Right => picture.right() - widgets::galley(ui, text, font, Color32::WHITE, fit.x).size().x,
        };
        let tx = x_of(&track.title, theme::bold(title_px), ui);
        let ax = x_of(&line, theme::regular(artist_px), ui);
        widgets::title_at(ui, pos2(tx, y), &track.title, track.explicit, theme::bold(title_px), Color32::WHITE, fit.x);
        widgets::linked_text(ui, pos2(ax, y + title_px * 1.4), &line, &track.artists, theme::regular(artist_px), theme::text_dim(), fit.x, &mut app.actions);
    }
    if look.now_playing.video_pill {
        video_line_pill(app, ui, picture);
    }
    if side {
        let r = if queue_w > 0.0 { Rect::from_min_max(pos2(stage.right() + 24.0, content.top()), content.max) } else { Rect::from_min_max(pos2(content.left(), stage.bottom() + 8.0), content.max) };
        let mut q = ui.new_child(egui::UiBuilder::new().max_rect(r));
        q.set_clip_rect(r.intersect(ui.clip_rect()));
        if related {
            let now = q.ctx().input(|i| i.time);
            super::related::panel(app, &mut q, now, None);
        } else {
            super::shell::queue_list(app, &mut q, "np");
        }
    }
}

/// A round button over the video, as bright as `shown` (the pointer's on the video).
fn corner_button(ui: &Ui, c: egui::Pos2, glyph: char, name: &str, shown: f32) -> egui::Response {
    let b = Rect::from_center_size(c, Vec2::splat(40.0));
    let resp = named(ui.interact(b, ui.scope_id().with(("video-corner", name)), Sense::click()), name).on_hover_text(name).on_hover_cursor(egui::CursorIcon::PointingHand);
    let shown = if resp.hovered() { 1.0 } else { shown };
    ui.painter().circle_filled(c, 20.0, theme::shade(if resp.hovered() { 0.75 } else { 0.5 } * shown));
    widgets::icon_at(ui, c, glyph, 18.0, theme::with_alpha(Color32::WHITE, shown));
    resp
}

/// Since when the pointer has been still over the full-screen video.
fn still_since_id() -> egui::Id {
    egui::Id::unique("video-full-still-since")
}

/// Going into the video's full screen: its controls come up at first.
pub(super) fn wake_video_controls(ctx: &egui::Context) {
    ctx.data_mut(|d| d.remove::<f64>(still_since_id()));
}

/// How far into `track` it's playing, a seek being dragged counted, and its length, in seconds.
fn song_times(app: &App, track: &crate::model::Track) -> (f32, f32) {
    let status = app.audio.status.clone();
    let total = status.duration().map(|d| d.as_secs_f32()).or(track.duration.map(|d| d as f32)).unwrap_or(0.0);
    (app.seek_drag.unwrap_or(status.position_smooth().as_secs_f32()).min(total.max(0.0)), total)
}

/// A seek bar on dark, its line through the middle of `hit`, filled in `fill`, thickening
/// with a knob and the time under the pointer above it while pointed at or dragged.
fn seek_line(app: &mut App, ui: &mut Ui, hit: Rect, id: egui::Id, (pos, total): (f32, f32), fill: Color32) -> egui::Response {
    let line_y = hit.center().y;
    let seek = ui.interact(hit, id, Sense::click_and_drag());
    let seek = if total > 0.0 { seek.on_hover_cursor(egui::CursorIcon::PointingHand) } else { seek };
    seek.widget_info(|| egui::WidgetInfo::slider(total > 0.0, pos as f64, crate::tr!("ui-seek")));
    app.seek_wheel.hover(&seek);
    let lit = theme::anim_bool(ui.ctx(), id.with("h"), seek.hovered() || seek.dragged(), 0.15);
    let thick = 3.0 + 2.0 * lit;
    let track_r = Rect::from_center_size(pos2(hit.center().x, line_y), vec2(hit.width(), thick));
    ui.painter().rect_filled(track_r, thick / 2.0, theme::with_alpha(Color32::WHITE, 0.25));
    let frac = if total > 0.0 { pos / total } else { 0.0 };
    let filled = Rect::from_min_size(track_r.min, vec2(track_r.width() * frac, thick));
    ui.painter().rect_filled(filled, thick / 2.0, fill);
    super::ab_loop::paint_loop(app, ui, track_r, total, pos, thick / 2.0, Color32::WHITE);
    super::ab_loop::loop_menu(app, ui, &seek, track_r, total, pos);
    if lit > 0.0 && total > 0.0 {
        ui.painter().circle_filled(pos2(filled.right(), line_y), 6.5 * lit, fill);
        if let Some(p) = seek.hover_pos() {
            let t = ((p.x - track_r.left()) / track_r.width()).clamp(0.0, 1.0) * total;
            let g = widgets::time_galley(ui, &super::fmt_time(t as u32), theme::semibold(12.0), Color32::WHITE);
            let tip = widgets::keep_in_window(ui, Rect::from_center_size(pos2(p.x, line_y - 22.0), g.size() + vec2(12.0, 6.0)));
            ui.painter().rect_filled(tip, theme::menu_radius() as f32, theme::shade(0.75));
            ui.painter().galley(tip.min + vec2(6.0, 3.0), g, Color32::WHITE);
        }
    }
    if total > 0.0
        && let Some(p) = seek.interact_pointer_pos()
    {
        let t = ((p.x - track_r.left()) / track_r.width()).clamp(0.0, 1.0) * total;
        // Dragged with the left button: a right-click held or moved a little is the menu's.
        if seek.dragged_by(egui::PointerButton::Primary) {
            app.seek_drag = Some(t);
        }
        if seek.drag_stopped_by(egui::PointerButton::Primary) || seek.clicked() {
            app.seek_drag = None;
            app.actions.push(Action::Seek(t));
        }
    }
    seek
}

/// Full screen with just the video, on black, as on YouTube: the song's title and the
/// controls come up while the pointer moves, and go, the pointer with them, once it has
/// been still a moment away from them. A click plays or pauses, a double-click leaves.
fn video_fullscreen(app: &mut App, ui: &mut Ui, rect: Rect, track: &crate::model::Track, now: f64) {
    let ctx = ui.ctx().clone();
    ui.painter().rect_filled(rect, 0.0, Color32::BLACK);
    let frame = video_frame(app, &ctx, track);
    let (w, h) = frame.as_ref().map_or((16.0, 9.0), |t| (t.size()[0] as f32, t.size()[1] as f32));
    // Not while typing: into the command palette, say.
    if !ctx.egui_wants_keyboard_input() && ui.input(|i| i.key_pressed(egui::Key::Z) && !i.modifiers.any()) {
        set_video_fill(app, !app.video_fill);
    }
    // Filling: the picture inside its own bars, as large as covers the screen, its edges cut.
    let content = if app.video_fill { app.video_content.unwrap_or(Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0))) } else { Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0)) };
    let (cw, ch) = ((w * content.width()).max(1.0), (h * content.height()).max(1.0));
    let scale = if app.video_fill { (rect.width() / cw).max(rect.height() / ch) } else { (rect.width() / cw).min(rect.height() / ch) };
    let uv = Rect::from_center_size(content.center(), vec2((rect.width() / scale / w).min(content.width()), (rect.height() / scale / h).min(content.height())));
    let picture = Rect::from_center_size(rect.center(), vec2(uv.width() * w * scale, uv.height() * h * scale));
    match &frame {
        Some(tex) => {
            ui.painter().image(tex.id(), picture, uv, Color32::WHITE);
        }
        None => video_placeholder(ui, picture, track, 0.0),
    }
    let stage = named(ui.interact(rect, ui.scope_id().with("video-full-stage"), Sense::click()), if app.playing() { crate::tr!("ui-pause") } else { crate::tr!("ui-play") });
    if stage.double_clicked() {
        // The first of the two clicks paused it, or played it: back as it was.
        app.actions.push(Action::TogglePlay);
        app.set_fullscreen(&ctx, false);
        return;
    } else if stage.clicked() {
        app.actions.push(Action::TogglePlay);
    }
    let bar_h = 104.0;
    let pointer = ui.input(|i| i.pointer.hover_pos());
    let on_controls = pointer.is_some_and(|p| p.y >= rect.bottom() - bar_h || p.y <= rect.top() + 88.0);
    // A held button counts, and a wheel turned for the volume, as for the pointer.
    let moved = super::pointer_hide::stirred(&ctx) || ui.input(|i| !i.events.is_empty());
    let since = ctx.data(|d| d.get_temp::<f64>(still_since_id()));
    let since = match since {
        Some(t) if !moved => t,
        _ => {
            ctx.data_mut(|d| d.insert_temp(still_since_id(), now));
            now
        }
    };
    let busy = on_controls || app.seek_drag.is_some() || egui::Popup::is_any_open(&ctx) || !app.playing();
    let quiet = !busy && now - since > super::pointer_hide::STILL_SECS;
    let shown = theme::anim_bool(&ctx, "video-full-controls", !quiet, 0.25);
    if !quiet && !busy {
        // To see the pointer has been still long enough. Busy (paused, say), it never counts
        // as still, so there's nothing to wait for.
        ctx.request_repaint_after(std::time::Duration::from_millis(250));
    }
    // Full screen hides the pointer once it's still, but not on the controls kept up for it.
    if on_controls {
        super::pointer_hide::keep(&ctx);
    }
    if shown <= 0.02 {
        return;
    }
    let painter = ui.painter();
    let top = Rect::from_min_size(rect.min, vec2(rect.width(), 120.0));
    super::shell::vgradient(painter, top, theme::shade(0.6 * shown), Color32::TRANSPARENT);
    let bottom = Rect::from_min_max(pos2(rect.left(), rect.bottom() - 160.0), rect.max);
    super::shell::vgradient(painter, bottom, Color32::TRANSPARENT, theme::shade(0.75 * shown));
    let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(rect));
    cui.multiply_opacity(shown);
    let ui = &mut cui;
    let unison_credit_hdr = active_unison_credit(app).filter(|c| c.lyrics_id.is_some());
    let text_w = rect.width() - 56.0 - if unison_credit_hdr.is_some() { 90.0 } else { 0.0 };
    widgets::title_at(ui, pos2(rect.left() + 28.0, rect.top() + 22.0), &track.title, track.explicit, theme::bold(20.0), Color32::WHITE, text_w);
    // Unison votes at the top right, with the rest of the controls.
    if let Some(uc) = &unison_credit_hdr {
        let cy = rect.top() + 36.0;
        let up_r = Rect::from_center_size(pos2(rect.right() - 81.0, cy), Vec2::splat(32.0));
        let down_r = Rect::from_center_size(pos2(rect.right() - 45.0, cy), Vec2::splat(32.0));
        paint_unison_header_votes(app, ui, up_r, down_r, shown > 0.5, uc);
    }
    let line = track.artist_line();
    widgets::linked_text(ui, pos2(rect.left() + 28.0, rect.top() + 50.0), &line, &track.artists, theme::regular(15.0), theme::text_dim(), text_w, &mut app.actions);

    let (pos, total) = song_times(app, track);
    let line_y = rect.bottom() - 66.0;
    let hit = Rect::from_min_max(pos2(rect.left() + 20.0, line_y - 8.0), pos2(rect.right() - 20.0, line_y + 8.0));
    let accent = app.accent_color();
    seek_line(app, ui, hit, ui.scope_id().with("video-full-seek"), (pos, total), accent);

    // The buttons under it: playing and the volume on the left, the rest on the right.
    let row = Rect::from_min_max(pos2(rect.left() + 12.0, line_y + 10.0), pos2(rect.right() - 12.0, rect.bottom() - 6.0));
    let mut left = ui.new_child(egui::UiBuilder::new().max_rect(row).layout(egui::Layout::left_to_right(egui::Align::Center)));
    left.spacing_mut().item_spacing.x = 2.0;
    if icon_button(&mut left, icon::SKIP_BACK, 20.0, crate::tr!("ui-previous"), false).clicked() {
        app.prev();
    }
    let playing = app.playing() || app.buffering;
    if icon_button(&mut left, if playing { icon::PAUSE } else { icon::PLAY }, 24.0, if playing { crate::tr!("ui-pause") } else { crate::tr!("ui-play") }, false).clicked() {
        app.actions.push(Action::TogglePlay);
    }
    if icon_button(&mut left, icon::SKIP_FORWARD, 20.0, crate::tr!("ui-next"), false).clicked() {
        app.next();
    }
    let vol = app.audio.volume();
    let vglyph = if vol == 0.0 { icon::VOLUME_X } else if vol < 0.5 { icon::VOLUME_1 } else { icon::VOLUME_2 };
    if icon_button(&mut left, vglyph, 19.0, if vol > 0.0 { crate::tr!("ui-mute") } else { crate::tr!("ui-unmute") }, false).clicked() {
        super::mini::toggle_mute(app, &left);
    }
    let (slider, _) = left.allocate_exact_size(vec2(90.0, 20.0), Sense::hover());
    super::shell::volume_slider(app, &mut left, slider, "video-full-vol");
    left.add_space(14.0);
    if total > 0.0 {
        let g = widgets::time_galley(&left, &super::fmt_running(pos, total, app.time_left), theme::regular(13.5), Color32::WHITE);
        // Room for the widest it gets (all the time left), so a second click doesn't land on
        // the video (pause).
        let w = widgets::time_galley(&left, &super::fmt_running(0.0, total, true), theme::regular(13.5), Color32::WHITE).size().x;
        let (r, _) = left.allocate_exact_size(vec2(w, g.size().y), Sense::hover());
        widgets::time_toggle(&left, r, r.min, g, [Color32::WHITE; 2], &mut app.time_left);
    }
    let mut right = ui.new_child(egui::UiBuilder::new().max_rect(row).layout(egui::Layout::right_to_left(egui::Align::Center)));
    right.spacing_mut().item_spacing.x = 2.0;
    if icon_button(&mut right, icon::SHRINK, 20.0, &crate::tr!("player-with-shortcut", action = crate::tr!("player-exit-full-screen"), key = crate::tr!("settings-esc")), false).clicked() {
        app.set_fullscreen(&ctx, false);
    }
    if icon_button(&mut right, icon::PICTURE_IN_PICTURE, 19.0, &crate::tr!("player-with-shortcut", action = crate::tr!("player-pip"), key = "Ctrl+M"), false).clicked() {
        app.actions.push(Action::Mini(true));
    }
    let fill_action = if app.video_fill { crate::tr!("player-fit-video") } else { crate::tr!("player-fill-video") };
    let fill_tip = crate::tr!("player-with-shortcut", action = fill_action, key = "Z");
    if icon_button(&mut right, icon::MAXIMIZE_2, 18.0, &fill_tip, app.video_fill).clicked() {
        set_video_fill(app, !app.video_fill);
    }
    right.add_space(6.0);
    // What it plays at: a video may not come as sharp as asked.
    let playing_at = app.video.as_ref().and_then(|(_, p)| p.as_ref()).map(crate::video::Player::height).filter(|&h| h > 0);
    quality_button(app, &mut right, playing_at);
}

/// Full screen fills the screen with the video, or fits it whole. Looks for its bars afresh.
fn set_video_fill(app: &mut App, on: bool) {
    app.video_fill = on;
    app.video_content = None;
    app.video_content_at = 0.0;
}

/// The video's quality, a menu of the others above it.
fn quality_button(app: &mut App, ui: &mut Ui, playing_at: Option<u32>) {
    let label = format!("{}p", playing_at.unwrap_or(app.video_quality));
    let g = widgets::galley(ui, &label, theme::semibold(13.0), Color32::WHITE, 80.0);
    let (rect, resp) = ui.allocate_exact_size(vec2(g.size().x + 44.0, 32.0), Sense::click());
    let resp = named(resp, crate::tr!("settings-video-quality")).on_hover_text(crate::tr!("settings-video-quality")).on_hover_cursor(egui::CursorIcon::PointingHand);
    let open = egui::Popup::is_id_open(ui.ctx(), egui::Popup::default_response_id(&resp));
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered() || open, 0.12);
    ui.painter().rect_filled(rect, theme::corner(16.0), theme::glass(0.10 + 0.08 * h));
    widgets::icon_at(ui, pos2(rect.left() + 17.0, rect.center().y), icon::SETTINGS, 15.0, Color32::WHITE);
    ui.painter().galley(pos2(rect.left() + 30.0, rect.center().y - g.size().y / 2.0), g, Color32::WHITE);
    widgets::focus_ring(ui, &resp, rect, 16.0);
    widgets::menu_popup(&resp).align(egui::RectAlign::TOP_END).show(|ui| {
        widgets::menu_body(ui, 170.0);
        quality_rows(app, ui);
    });
}

/// The video qualities to pick from, in a menu. Settings › Music videos has the same.
fn quality_rows(app: &mut App, ui: &mut Ui) {
    menu_caption(ui, crate::tr!("settings-video-quality"));
    for q in super::VIDEO_QUALITIES {
        if super::pages::option_row(ui, &format!("{q}p"), q == app.video_quality).clicked() {
            set_video_quality(app, q);
            ui.close();
        }
    }
}

/// While a video is on its way, or can't be shown: its own thumbnail in its place, the
/// whole 16:9 of it, sharp once YouTube's biggest one has loaded.
pub(super) fn video_placeholder(ui: &Ui, picture: Rect, track: &crate::model::Track, radius: f32) {
    ui.painter().rect_filled(picture, radius, Color32::BLACK);
    if let Some(t) = track.thumbs.iter().max_by_key(|t| t.width) {
        let ratio = t.width as f32 / t.height.max(1) as f32;
        // 16:9 inside a 4:3 frame, as the smaller ones are: the middle three quarters.
        let uv = if (1.2..1.6).contains(&ratio) { Rect::from_min_max(pos2(0.0, 0.125), pos2(1.0, 0.875)) } else { Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0)) };
        widgets::paint_remote(ui, &t.url, picture, radius, uv, Color32::WHITE);
        if let Some(big) = crate::model::ytimg_max(&t.url) {
            widgets::paint_when_ready(ui, &big, picture, radius, Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0)));
        }
    }
}

/// The line being sung over the bottom of the video, in a small frosted pill.
fn video_line_pill(app: &App, ui: &Ui, picture: Rect) {
    let Some((id, set)) = app.lyrics.as_ref() else { return };
    let Some(lyrics) = app.lyric_prefs.choose(id, set).and_then(|p| set.get(p)) else { return };
    // As the lyrics panel has it: what's audible, on the listener's timing.
    let pos = app.audio.status.position_smooth().as_secs_f64() - app.audio.status.lyric_latency().as_secs_f64();
    let t = ((pos - app.lyric_prefs.offset(id, lyrics.provider, lyrics.sync == Sync::Word)) * 1000.0) as i32;
    let pill = |size: Vec2| {
        let r = Rect::from_center_size(pos2(picture.center().x, picture.bottom() - 34.0), size + vec2(24.0, 12.0));
        if let Some(look) = app.look().app.glass.resume {
            crate::shader::frost(ui.painter(), r, crate::shader::Frost { look, radius: r.height() / 2.0, opacity: 1.0, fade: 0.0 });
        }
        ui.painter().rect_filled(r, r.height() / 2.0, theme::shade(0.45));
        r.center() - size / 2.0
    };
    if let Some((i, line)) = lyrics.lines.iter().enumerate().find(|(_, l)| !l.instrumental && l.start <= t && t < l.start + l.dur) {
        let text = if app.show_roman && app.roman_only {
            let extras = matching_extras(app.lyrics_extras.as_ref(), id, lyrics, &app.lyric_prefs.target);
            roman_for(line, extras, i).map(karaoke::Roman::text).unwrap_or(&line.text)
        } else {
            &line.text
        };
        let g = widgets::galley(ui, text, theme::semibold(15.0), Color32::WHITE, picture.width() - 64.0);
        ui.painter().galley(pill(g.size()), g, Color32::WHITE);
        return;
    }
    // After the last line, Unison's credit, as the lyrics panel has under it.
    let Some(c) = &lyrics.unison else { return };
    if !lyrics.lines.iter().rev().find(|l| !l.instrumental).is_some_and(|l| t >= l.end()) {
        return;
    }
    let parts = karaoke::unison_parts(c);
    let (color, dim) = (theme::with_alpha(Color32::WHITE, 0.85), theme::with_alpha(Color32::WHITE, 0.55));
    let parts: Vec<_> = parts.into_iter().map(|(text, url)| (widgets::galley(ui, &text, theme::regular(11.0), color, f32::INFINITY), url)).collect();
    let mut at = pill(vec2(parts.iter().map(|(g, _)| g.size().x).sum(), parts[0].0.size().y));
    for (n, (g, url)) in parts.into_iter().enumerate() {
        let r = Rect::from_min_size(at, g.size());
        at.x += g.size().x;
        let mut tint = dim;
        if let Some(url) = url {
            let resp = ui.interact(r, ui.scope_id().with(("pill-unison", n)), Sense::click());
            // Announced as the link it is, as the lyrics panel's are.
            resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Link, true, g.text()));
            if resp.hovered() {
                tint = color;
                ui.ctx().set_cursor_icon(egui::CursorIcon::PointingHand);
                ui.painter().hline(r.x_range(), r.bottom(), egui::Stroke::new(1.0, color));
            }
            if resp.clicked() {
                ui.ctx().open_url(egui::OpenUrl::new_tab(url));
            }
        }
        ui.painter().galley_with_override_text_color(r.min, g, tint);
    }
}

/// A new frame into a texture that's shown frame after frame. The same size, it's written
/// into the texture's storage; `set` would have the GPU driver make that anew for every
/// frame, which some keep the old storage of while frames in flight use it (#107, #324).
fn overwrite(tex: &mut egui::TextureHandle, image: egui::ColorImage) {
    if tex.size() == image.size {
        tex.set_partial([0, 0], image, egui::TextureOptions::LINEAR);
    } else {
        tex.set(image, egui::TextureOptions::LINEAR);
    }
}

/// The video's colours, eased toward the latest frame's, across all of Now playing.
fn paint_glow(app: &mut App, ui: &mut Ui, rect: Rect, clip: Rect) {
    let dim_bright = app.dim_bright;
    let Some(Glow { current, target, tex }) = &mut app.glow else { return };
    let k = (ui.input(|i| i.stable_dt) * 2.5).clamp(0.0, 1.0);
    for (c, t) in current.iter_mut().zip(target.iter()) {
        for i in 0..3 {
            c[i] += (t[i] - c[i]) * k;
        }
    }
    let [w, h] = crate::video::GLOW_SIZE;
    let pixels = current.iter().map(|c| Color32::from_rgb(c[0] as u8, c[1] as u8, c[2] as u8)).collect();
    overwrite(tex, egui::ColorImage { size: [w, h], source_size: vec2(w as f32, h as f32), pixels });
    // Bigger than the view, so its coarse edges stay out of sight.
    let full = rect.expand2(rect.size() * 0.08);
    let uv = Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0));
    let painter = ui.painter_at(clip);
    // Drawn at 150/255 under a quarter's shade; darker still for a bright picture.
    const LEVEL: f32 = 150.0 / 255.0 * 0.75;
    let readable = if dim_bright && !current.is_empty() {
        let luma = current.iter().map(|c| (0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]) / 255.0).sum::<f32>() / current.len() as f32;
        crate::art::readable_dim(luma * LEVEL)
    } else {
        1.0
    };
    painter.image(tex.id(), full, uv, Color32::from_gray((150.0 * readable) as u8));
    painter.rect_filled(rect, 0.0, theme::shade(0.25));
}

/// A song's animated cover: asked for, then playing once found.
pub(super) struct CoverClip {
    pub id: String,
    /// The cover's size the clip plays at, which picks its rendition.
    pub px: u32,
    /// The clip's playlist, once found.
    pub url: Option<String>,
    pub player: Option<crate::video::Loop>,
    frame: Option<(egui::TextureHandle, f64)>,
    /// Another size the cover has kept since (s), to play at once it has settled.
    resized: Option<(u32, f64)>,
}

impl CoverClip {
    /// A frame of it is up.
    pub fn showing(&self) -> bool {
        self.frame.is_some()
    }
}

/// The animated cover's latest frame, and how far it has faded in. Keeps the clip in step
/// with the song.
fn cover_clip(app: &mut App, ctx: &egui::Context, track: &crate::model::Track, px: u32, now: f64) -> Option<(egui::TextureHandle, f32)> {
    if !app.animated_covers {
        app.drop_cover_clip(now);
        return None;
    }
    if app.cover_clip.as_ref().is_none_or(|c| c.id != track.id) {
        app.cover_clip = Some(CoverClip { id: track.id.clone(), px: px.max(1), url: None, player: None, frame: None, resized: None });
        app.backend.request(crate::backend::Req::Canvas(track.clone()));
    }
    let playing = app.playing();
    let http = app.backend.http();
    let c = app.cover_clip.as_mut()?;
    // The window resized or went full screen: the clip again at the new size once it has
    // stayed there a moment (a resize passes through many), the last frame up meanwhile.
    let off = px.max(1) as f32 / c.px as f32;
    if c.url.is_some() && !(0.8..=1.25).contains(&off) {
        match c.resized {
            Some((seen, since)) if seen.abs_diff(px) * 10 <= seen => {
                if now - since > 0.5 && let Some(url) = c.url.clone() {
                    c.px = px.max(1);
                    c.player = Some(crate::video::Loop::start(url, http, c.px));
                    c.resized = None;
                } else {
                    ctx.request_repaint_after(std::time::Duration::from_millis(100));
                }
            }
            _ => c.resized = Some((px, now)),
        }
    } else {
        c.resized = None;
    }
    let player = c.player.as_mut().filter(|p| !p.failed())?;
    // The clip is what's on screen, and a song's single and album covers can differ: its
    // first frame sets the colours (kept for the song), crossfading from the still cover's.
    // They stay put while it plays: each theme decides whether its background moves.
    let mut recolour = false;
    if let Some(f) = player.take_due(now, playing) {
        if c.frame.is_none() {
            if app.clip_art.as_ref().is_none_or(|(id, _)| *id != c.id)
                && let Some(mut art) = crate::art::from_cover_frame(&f.image)
            {
                crate::art::soften(&mut art, crate::preset::active().background.blur_passes.saturating_sub(6));
                app.clip_art = Some((c.id.clone(), art));
            }
            recolour = app.clip_art.as_ref().is_some_and(|(id, _)| *id == c.id);
        }
        match &mut c.frame {
            Some((tex, _)) => overwrite(tex, f.image),
            None => c.frame = Some((ctx.load_texture("cover-clip", f.image, egui::TextureOptions::LINEAR), now)),
        }
    }
    let shown = c.frame.as_ref().map_or(0.0, |(_, at)| ((now - at) / theme::secs(0.32)).clamp(0.0, 1.0)) as f32;
    // Now playing runs at 30 fps while the music plays; paused, only the first frame and
    // its fade need drawing.
    if c.frame.is_none() {
        ctx.request_repaint_after(std::time::Duration::from_millis(100));
    } else if shown < 1.0 {
        super::pace::repaint_after(ctx, std::time::Duration::from_millis(16));
    }
    let out = c.frame.as_ref().map(|(tex, _)| (tex.clone(), shown));
    if recolour {
        app.show_cover_colours(now);
    }
    out
}

/// Play videos at most `height` tall, the one on show too: it carries on from where the
/// song is, at the new quality, once that has loaded.
pub(super) fn set_video_quality(app: &mut App, height: u32) {
    if app.video_quality == height {
        return;
    }
    app.video_quality = height;
    if let Some((id, player)) = &mut app.video {
        *player = None;
        app.backend.request(crate::backend::Req::VideoStream { video_id: id.clone(), max_height: height });
    }
}

/// The video's latest frame in a texture. Keeps the player, and the glow's colours, in
/// step with what's playing.
pub(super) fn video_frame(app: &mut App, ctx: &egui::Context, track: &crate::model::Track) -> Option<egui::TextureHandle> {
    // Nothing to show it on: `logic` has stopped the decoder and it stays stopped.
    if app.window_hidden || (app.mini.busy() && !super::mini::video_active()) {
        return None;
    }
    if app.video.as_ref().is_none_or(|(id, _)| *id != track.id) {
        app.video = Some((track.id.clone(), None));
        app.video_frame = None;
        app.video_content = None;
        app.glow = None;
        app.backend.request(crate::backend::Req::VideoStream { video_id: track.id.clone(), max_height: app.video_quality });
    }
    // On its way at another quality: the last picture stays up meanwhile.
    let Some(player) = app.video.as_ref()?.1.as_ref() else { return app.video_frame.clone() };
    if player.failed() {
        return None;
    }
    if let Some(frame) = player.take_due() {
        // The background following the picture, a few times a second.
        if app.look().background.video_backdrop && ctx.input(|i| i.time) - app.video_art_at > 0.25 {
            app.video_art_at = ctx.input(|i| i.time);
            if let (Some(bg), Some(mut art)) = (&app.bg, crate::art::from_frame(&frame.image)) {
                let v = crate::preset::active().background.video;
                // `from_frame` is about as soft as the art's usual six.
                crate::art::soften(&mut art, v.blur_passes.map_or(0, |n| n.saturating_sub(6)));
                if v.auto_dim.is_some() || app.dim_bright {
                    app.art_brightness = art.brightness;
                }
                bg.set_live(art);
            }
        }
        if app.ambient_light {
            let colors = crate::video::glow_colors(&frame.image);
            match &mut app.glow {
                Some(glow) => glow.target = colors,
                None => {
                    let [w, h] = crate::video::GLOW_SIZE;
                    let image = egui::ColorImage { size: [w, h], source_size: vec2(w as f32, h as f32), pixels: vec![Color32::BLACK; w * h] };
                    let tex = ctx.load_texture("video-glow", image, egui::TextureOptions::LINEAR);
                    app.glow = Some(Glow { current: colors.clone(), target: colors, tex });
                }
            }
        }
        // Where its own black bars are, for filling the screen: a few times a second, the
        // picture widening as brighter frames show more of it.
        let now = ctx.input(|i| i.time);
        if app.video_fill && app.video_full && now - app.video_content_at > 0.5 {
            app.video_content_at = now;
            if let Some(seen) = crate::video::content_uv(&frame.image) {
                app.video_content = Some(app.video_content.map_or(seen, |c| c.union(seen)));
            }
        }
        match &mut app.video_frame {
            Some(tex) => overwrite(tex, frame.image),
            None => app.video_frame = Some(ctx.load_texture("music-video", frame.image, egui::TextureOptions::LINEAR)),
        }
    }
    if app.playing() {
        super::pace::repaint_after(ctx, std::time::Duration::from_millis(16));
    } else if app.video_frame.is_none() {
        // Paused or still loading: the first frame shows when it's here, or after a seek.
        ctx.request_repaint_after(std::time::Duration::from_millis(100));
    }
    app.video_frame.clone()
}

// ------------------------------------------------------------------ lyrics

fn lyrics_panel(app: &mut App, ui: &mut Ui, rect: Rect, now: f64, centered: bool, empty_centered: bool) {
    // Lent out for the frame rather than cloned (the drawing needs `app` mutably).
    let Some((id, set)) = app.lyrics.take() else {
        ui.add_space(rect.height() * 0.35);
        ui.vertical_centered(|ui| {
            widgets::loader(ui);
            ui.label(egui::RichText::new(crate::tr!("player-loading-lyrics")).color(theme::text_dim()));
        });
        return;
    };
    let hide_break_only = app.lyric_prefs.style(app.look()).hide_instrumental_only;
    let mut open_search = false;
    let chosen = app
        .lyric_prefs
        .choose(&id, &set)
        .and_then(|p| set.get(p))
        .or_else(|| app.lyrics_custom.then(|| set.sources.first()).flatten())
        .filter(|l| !hide_break_only || !l.lines.iter().all(|x| x.instrumental));
    if let Some(lyrics) = chosen {
        let panel = Rect::from_min_max(rect.min, pos2(rect.right(), rect.bottom() - 4.0));
        if lyrics.sync == Sync::None {
            plain_lyrics(app, ui, panel, &id, lyrics, None);
        } else {
            synced(app, ui, panel, &id, lyrics, now, centered, None);
        }
    } else {
        ui.add_space(rect.height() * 0.4);
        ui.vertical_centered(|ui| {
            ui.label(egui::RichText::new(crate::tr!("player-no-lyrics")).font(theme::semibold(20.0)).color(theme::text_dim()));
            ui.add_space(14.0);
            if widgets::pill(ui, crate::tr!("player-search-lyrics"), Some(icon::SEARCH), false).clicked() {
                open_search = true;
            }
            let track_cur = app.current().cloned();
            if empty_centered {
                unison_empty_footer(app, ui, track_cur.as_ref());
            } else {
                ui.add_space(16.0);
                unison_footer(app, ui, track_cur.as_ref(), None);
            }
        });
    }
    app.lyrics = Some((id, set));
    if open_search {
        app.open_manual_lyrics_dialog();
    }
}

/// The tab-switch old lyrics panel (#31): drawn only from the values
/// frozen at switch start. It never takes `app.lyrics`, ticks the
/// lyric clock, re-syncs the footer, starts a fetch, or runs an
/// action; the caller also disables its input and discards actions.
fn lyrics_panel_snapshot(app: &mut App, ui: &mut Ui, rect: Rect, snap: &LyricsSnapshot, scroll: f32) {
    if snap.loading {
        ui.add_space(rect.height() * 0.35);
        ui.vertical_centered(|ui| {
            widgets::loader(ui);
            ui.label(egui::RichText::new(crate::tr!("player-loading-lyrics")).color(theme::text_dim()));
        });
        return;
    }
    if let Some((id, lyrics)) = &snap.chosen {
        let panel = Rect::from_min_max(rect.min, pos2(rect.right(), rect.bottom() - 4.0));
        if lyrics.sync == Sync::None {
            plain_lyrics(app, ui, panel, id, lyrics, Some((scroll, &snap.footer)));
        } else {
            synced(app, ui, panel, id, lyrics, snap.now, false, Some(snap));
        }
    } else {
        ui.add_space(rect.height() * 0.4);
        ui.vertical_centered(|ui| {
            ui.label(egui::RichText::new(crate::tr!("player-no-lyrics")).font(theme::semibold(20.0)).color(theme::text_dim()));
            ui.add_space(14.0);
            let _ = widgets::pill(ui, crate::tr!("player-search-lyrics"), Some(icon::SEARCH), false);
            let track_cur = app.current().cloned();
            unison_empty_footer_draw(app, ui, track_cur.as_ref(), &snap.footer, false);
        });
    }
}

fn matching_extras<'a>(
    extras: Option<&'a (String, String, String, crate::translate::Extras)>,
    id: &str,
    lyrics: &Lyrics,
    target: &str,
) -> Option<&'a crate::translate::Extras> {
    extras.filter(|(v, s, t, _)| v == id && s == lyrics.provider.key() && t == target).map(|(_, _, _, e)| e)
}

fn roman_for<'a>(line: &'a crate::lyrics::Line, extras: Option<&'a crate::translate::Extras>, i: usize) -> Option<karaoke::Roman<'a>> {
    if line.instrumental {
        return None;
    }
    let usable = |r: &&str| !r.trim().is_empty() && !r.trim().eq_ignore_ascii_case(line.text.trim());
    if let Some(r) = line.romanization.as_deref().filter(usable) {
        return Some(if line.timed_roman.is_empty() { karaoke::Roman::Text(r) } else { karaoke::Roman::Timed(&line.timed_roman, r) });
    }
    extras?.roman.get(i)?.as_deref().filter(usable).map(karaoke::Roman::Text)
}

/// Romanization and translation for each line, the way the extension picks them: what
/// the lyrics ship (Apple-style TTML) first, then Unison/Google.
pub(super) fn decorations<'a>(
    show_roman: bool,
    show_trans: bool,
    target: &'a str,
    extras: Option<&'a (String, String, String, crate::translate::Extras)>,
    id: &str,
    lyrics: &'a Lyrics,
) -> (Vec<Option<karaoke::Roman<'a>>>, Vec<Option<&'a str>>) {
    let extras = matching_extras(extras, id, lyrics, target);
    let same = |a: &str, b: &str| a.trim().eq_ignore_ascii_case(b.trim());
    let roman = lyrics
        .lines
        .iter()
        .enumerate()
        .map(|(i, l)| if show_roman { roman_for(l, extras, i) } else { None })
        .collect();
    let trans = lyrics
        .lines
        .iter()
        .enumerate()
        .map(|(i, l)| {
            if !show_trans || l.instrumental {
                return None;
            }
            let t = super::lyric_prefs::shipped_translation(l, target).or_else(|| extras?.trans.get(i)?.as_deref())?;
            (!same(t, &l.text)).then_some(t)
        })
        .collect();
    (roman, trans)
}

/// Feeds the romanization into a lyrics view's key, so the view is laid out again when
/// it arrives or is switched off.
pub(super) fn hash_roman(roman: &[Option<karaoke::Roman<'_>>], h: &mut impl std::hash::Hasher) {
    use std::hash::Hash;
    for r in roman {
        match r {
            Some(karaoke::Roman::Timed(_, s)) | Some(karaoke::Roman::Text(s)) => s.hash(h),
            None => 0u8.hash(h),
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn synced(app: &mut App, ui: &mut Ui, rect: Rect, id: &str, lyrics: &Lyrics, now: f64, narrow: bool, frozen: Option<&LyricsSnapshot>) {
    let style = app.lyric_prefs.style(app.look());
    let accent = app.accent_color();
    let centered = narrow;
    let track_cur = app.current().cloned();
    let (t, playing, now, footer) = match frozen {
        // Tab-switch old panel: the frozen time and footer, with no
        // clock tick and no footer re-sync.
        Some(snap) => (snap.t.unwrap_or(0.0), snap.playing, snap.now, snap.footer.clone()),
        None => {
            let playing = app.playing();
            // Audible position: the device plays what the player hands it a buffer later.
            let pos = app.audio.status.position_smooth().as_secs_f64() - app.audio.status.lyric_latency().as_secs_f64();
            let pos = app.lyric_clock.tick(pos, playing, now, app.audio.status.speed() as f64);
            let t = pos - app.lyric_prefs.offset(id, lyrics.provider, lyrics.sync == Sync::Word);
            // The footer lives in the lyrics' own credits block at their end.
            let footer = footer_snapshot(app, ui.ctx(), track_cur.as_ref(), Some(lyrics));
            record_lyrics_drawn(ui.ctx(), LyricsLastDrawn { track_id: id.to_owned(), t: Some(t), now, playing, footer: footer.clone() });
            (t, playing, now, footer)
        }
    };
    let translate = app.show_trans && !app.lyric_prefs.skips_translation(lyrics.language.as_deref());
    let (roman, trans) = decorations(app.show_roman, translate, &app.lyric_prefs.target, app.lyrics_extras.as_ref(), id, lyrics);
    let key = {
        use std::hash::{Hash, Hasher};
        let mut h = std::collections::hash_map::DefaultHasher::new();
        id.hash(&mut h);
        lyrics.provider.key().hash(&mut h);
        lyrics.unison.hash(&mut h);
        app.theme_id.hash(&mut h);
        // An installed theme replaced by a newer version keeps its id, not its place.
        std::ptr::from_ref(app.lyric_prefs.style(app.look())).hash(&mut h);
        app.roman_only.hash(&mut h);
        hash_roman(&roman, &mut h);
        trans.hash(&mut h);
        h.finish()
    };
    let own = karaoke::Own { scale: app.lyric_prefs.text_scale, weight: app.lyric_prefs.weight, deco_scale: app.lyric_prefs.deco_scale, size: None, anchor: None, padding: None, ink: None, follow: false, active_row: false };
    let fullscreen = app.fullscreen;
    let glass_chip = app.look().app.glass.instrumental;
    let quick_scroll = app.quick_lyric_scroll;
    let frame = karaoke::Frame { lyrics, key, roman, trans, roman_only: app.roman_only, t, playing, now, rect, style, accent, centered, own, fullscreen, glass_chip, quick_scroll, soft: false, copy_menu: true, footer: Some(footer) };
    // The view lives in `app`; the frame borrows `app` for decorations, so swap it out.
    let mut view = std::mem::take(&mut app.lyric_view);
    let out = if karaoke::dev_off("view") { karaoke::Out { seek: None, animating: true, user_scrolling: false, active_h: 0.0, copied: None, footer_action: None } } else { view.show(ui, frame) };
    app.lyric_view = view;
    if frozen.is_none() {
        copied_toast(app, out.copied);
    }
    if frozen.is_none()
        && let Some(action) = out.footer_action
    {
        run_footer_action(app, ui.ctx(), track_cur.as_ref(), Some(lyrics), action);
    }
    if frozen.is_none()
        && let Some(s) = out.seek
    {
        // The line's time on the player's clock: `t` above, the other way round.
        let at = s + app.lyric_prefs.offset(id, lyrics.provider, lyrics.sync == Sync::Word) + app.audio.status.lyric_latency().as_secs_f64();
        app.actions.push(Action::Seek(at.max(0.0) as f32));
    }
    if frozen.is_none() && out.animating && !app.window_hidden {
        if app.lyrics_full_rate {
            // As fast as the screen shows them: vsync, or `pace::frame`, sets the rate.
            app.full_rate_frame = true;
            ui.ctx().request_repaint();
        } else {
            // Smooth, without following a fast monitor: frame rate is the main CPU and GPU cost.
            super::pace::repaint_after(ui.ctx(), std::time::Duration::from_millis(16));
        }
    }
    // The extension's `.autoscroll-resume-button` (YouTube Music's rem is 10 px): a frosted
    // pill under the top edge in the lyrics font at 600, 1.75rem; padding .5rem 1rem;
    // white 5% fill, 1px white 10% border, radius 1rem, over a 5px backdrop blur (which
    // reads as about twice those on screen). It slides down from -3em to 2em as it fades
    // in, and its text glows on hover.
    let shown = theme::anim_bool(ui.ctx(), "lyr-resume", out.user_scrolling, 0.2);
    if shown > 0.0 {
        let font = theme::lyric_font(&style.font, crate::preset::Weight::Semibold, style.resume_text_px.unwrap_or(17.5));
        let g = widgets::galley(ui, crate::tr!("player-resume-autoscroll"), font, Color32::WHITE, rect.width() - 40.0);
        let size = g.size() + vec2(20.0, 10.0) + Vec2::splat(2.0);
        let em = 17.5;
        let y = rect.top() + 8.0 + egui::lerp(-3.0 * em..=0.5 * em, theme::ease_out(shown));
        let size = vec2(size.x, style.resume_height.unwrap_or(size.y));
        let r = match style.resume_fullscreen.filter(|_| fullscreen) {
            Some([left, down]) => {
                let y = egui::lerp(rect.top() - 3.0 * em..=rect.top() + down * rect.height(), theme::ease_out(shown));
                Rect::from_min_size(pos2((rect.left() + left).min(rect.right() - size.x), y), size)
            }
            None => Rect::from_min_size(pos2(rect.center().x - size.x / 2.0, y), size),
        };
        let resp = ui.interact(r, ui.scope_id().with("lyr-resume-btn"), if out.user_scrolling { Sense::click() } else { Sense::hover() });
        let resp = named(resp, crate::tr!("player-resume-autoscroll")).on_hover_cursor(egui::CursorIcon::PointingHand);
        let hover = theme::anim_bool(ui.ctx(), "lyr-resume-h", resp.hovered() && out.user_scrolling, 0.25);
        let p = ui.painter().with_clip_rect(rect.expand2(vec2(0.0, 4.0)));
        if let Some([sy, blur, a]) = style.resume_shadow {
            p.add(egui::epaint::Shadow { offset: [0, sy as i8], blur: blur as u8, spread: 0, color: theme::shade(a * shown) }.as_shape(r, egui::CornerRadius::same(style.resume_look[0].min(255.0) as u8)));
        }
        if let Some(g) = app.look().app.glass.resume {
            crate::shader::frost(&p, r, crate::shader::Frost { look: g, radius: style.resume_look[0], opacity: shown, fade: 0.0 });
        }
        let [res_r, res_fill, res_line] = style.resume_look;
        p.rect_filled(r, res_r, theme::with_alpha(if style.resume_black { Color32::BLACK } else { Color32::WHITE }, res_fill * shown));
        p.rect_stroke(r, res_r, egui::Stroke::new(1.0, theme::with_alpha(Color32::WHITE, res_line * shown)), egui::StrokeKind::Inside);
        let at = r.center() - g.size() / 2.0;
        if hover > 0.0
            && let Some((tex, glow_rect, uv)) = app.lyric_view.text_glow(ui.ctx(), g.clone(), at, 15.0)
        {
            // `text-shadow: 0 0 1.5rem var(--blyrics-glow-color)`: a real blur of the letters.
            let glow = crate::preset::paint(&style.glow_color, accent);
            p.image(tex, glow_rect, uv, theme::with_alpha(glow, hover * shown));
        }
        p.galley_with_override_text_color(at, g, theme::with_alpha(Color32::WHITE, shown));
        if frozen.is_none() && shown < 1.0 {
            ui.ctx().request_repaint();
        }
        if frozen.is_none() && resp.clicked() {
            app.lyric_view.resume();
        }
    }
}

fn plain_lyrics(app: &mut App, ui: &mut Ui, rect: Rect, id: &str, lyrics: &Lyrics, frozen: Option<(f32, &karaoke::Footer)>) {
    let mut child = ui.new_child(egui::UiBuilder::new().max_rect(rect));
    let mut copied = None;
    let area = match frozen {
        Some((offset, _)) => egui::ScrollArea::vertical().id_salt(("plain-lyrics", "snapshot")).auto_shrink(false).vertical_scroll_offset(offset),
        None => egui::ScrollArea::vertical().id_salt("plain-lyrics").auto_shrink(false),
    };
    let out = area.show(&mut child, |ui| {
        ui.label(egui::RichText::new(crate::tr!("player-lyrics-unsynced")).font(theme::regular(13.0)).color(theme::text_faint()));
        ui.add_space(14.0);
        {
            let extras = matching_extras(app.lyrics_extras.as_ref(), id, lyrics, &app.lyric_prefs.target);
            let style = app.lyric_prefs.style(app.look());
            let size = style.plain_size().min(rect.width() / 14.0).max(18.0);
            for (i, l) in lyrics.lines.iter().enumerate() {
                let weight = app.lyric_prefs.weight.unwrap_or(style.weight);
                let roman = if app.show_roman && app.roman_only { roman_for(l, extras, i) } else { None };
                let (text, font) = match roman.map(karaoke::Roman::text) {
                    Some(t) => (t, theme::lyric_font_for(&style.font, weight, size, t)),
                    None => (l.text.as_str(), theme::lyric_line_font_for(&style.font, weight, size, &l.text)),
                };
                let color = theme::with_alpha(Color32::WHITE, 0.85);
                let resp = if crate::bidi::has_rtl(text) {
                    // Wrapped in reading order, each row in display order; RTL lines start on the right.
                    let width = ui.available_width();
                    let g = super::widgets::galley_wrapped(ui, text, font, color, width, usize::MAX);
                    // Right-click only: no Tab stop, as there's nothing for a key to do.
                    let (r, resp) = ui.allocate_exact_size(vec2(width, g.size().y), Sense::CLICK);
                    let x = if crate::bidi::rtl_base(text) { r.right() - g.size().x } else { r.left() };
                    ui.painter().galley(pos2(x, r.top()), g, color);
                    resp
                } else {
                    ui.add(egui::Label::new(egui::RichText::new(text).font(font).color(color)).sense(Sense::CLICK))
                };
                copied = karaoke::copy_menu(&resp, lyrics, i).or(copied);
                ui.add_space(size * 0.25);
            }
        }
        ui.add_space(16.0);
        let track_cur = app.current().cloned();
        match frozen {
            Some((_, foot)) => unison_footer_draw(app, ui, track_cur.as_ref(), Some(lyrics), foot, false),
            None => unison_footer(app, ui, track_cur.as_ref(), Some(lyrics)),
        }
        ui.add_space(80.0);
    });
    if frozen.is_none() {
        record_panel_scroll(ui.ctx(), NpTab::Lyrics, out.state.unclamped_offset().y);
        copied_toast(app, copied);
    }
}

fn copied_toast(app: &mut App, copied: Option<karaoke::Copied>) {
    match copied {
        Some(karaoke::Copied::Line) => app.toast(crate::tr!("player-lyric-line-copied")),
        Some(karaoke::Copied::Lyrics) => app.toast(crate::tr!("player-lyrics-copied")),
        None => {}
    }
}

/// Unison's credit under its unsynced lyrics, as the synced view has it: "Lyrics from
/// Unison" linked to the song there, and who submitted them linked to their page.
fn unison_credit(ui: &mut Ui, c: &crate::lyrics::UnisonCredit) {
    let text = |t: String| egui::RichText::new(t).font(theme::regular(11.5)).color(theme::text_faint());
    ui.horizontal_wrapped(|ui| {
        ui.spacing_mut().item_spacing.x = 0.0;
        for (part, url) in karaoke::unison_parts(c) {
            match url {
                Some(url) => ui.add(egui::Hyperlink::from_label_and_url(text(part), url)),
                None => ui.label(text(part)),
            };
        }
    });
}

/// Sync-type colours from the extension's dock (syllable, word, line, unsynced).
pub(super) fn sync_color(k: SyncKind) -> Color32 {
    match k {
        SyncKind::Syllable => Color32::from_rgb(196, 160, 255),
        SyncKind::Word => Color32::from_rgb(130, 200, 255),
        SyncKind::Line => Color32::from_rgb(255, 205, 110),
        SyncKind::Unsynced => Color32::from_rgb(170, 170, 170),
    }
}

pub(super) fn sync_label(k: SyncKind) -> &'static str {
    match k {
        SyncKind::Syllable => crate::tr!("player-sync-syllable"),
        SyncKind::Word => crate::tr!("player-sync-word"),
        SyncKind::Line => crate::tr!("player-sync-line"),
        SyncKind::Unsynced => crate::tr!("player-sync-none"),
    }
}

/// Now playing's one options button, right of the chips: the song's actions, and with
/// lyrics showing, the source picker, translation and romanization toggles, and this
/// song's timing offset among them, so the header stays clean until you want them. A
/// round button, or one that fits the window buttons' notch (`compact`). Whether it's open.
fn options_menu(app: &mut App, ui: &mut Ui, track: &crate::model::Track, lyrics: bool, compact: bool) -> bool {
    let size = if compact { super::titlebar::NOTCH_BUTTON } else { vec2(34.0, 34.0) };
    let (rect, resp) = ui.allocate_exact_size(size, Sense::click());
    let resp = named(resp, crate::tr!("ui-options")).on_hover_cursor(egui::CursorIcon::PointingHand);
    let open = egui::Popup::is_id_open(ui.ctx(), egui::Popup::default_response_id(&resp));
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered() || open, 0.12);
    if compact {
        super::titlebar::notch_highlight(ui, rect, h, resp.is_pointer_button_down_on() || open);
        widgets::focus_ring(ui, &resp, rect, super::titlebar::button_radius());
    } else {
        ui.painter().circle_filled(rect.center(), 17.0, theme::glass(0.09 + 0.07 * h));
    }
    let (gap, dot) = if compact { (5.0, 1.5) } else { (6.0, 1.9) };
    for dx in [-gap, 0.0, gap] {
        ui.painter().circle_filled(rect.center() + vec2(dx, 0.0), dot, theme::with_alpha(Color32::WHITE, 0.75 + 0.25 * h));
    }
    widgets::menu_popup(&resp).close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside).show(|ui| {
        // Kept short: the song's first actions as icons, the lyrics sources behind one row.
        widgets::menu_body(ui, 256.0);
        heard_action_icons(app, ui, track);
        menu_divider(ui);
        if lyrics {
            lyric_options(app, ui);
            menu_divider(ui);
        }
        if app.shown_video().is_some() {
            quality_rows(app, ui);
            menu_divider(ui);
        }
        // Not in a jam: pausing would pause everyone in it.
        if !app.jam.active() {
            sleep_row(app, ui);
            menu_divider(ui);
        }
        widgets::song_actions_rest(ui, track, None, None, &mut app.actions);
    });
    open
}

/// The song's first actions as icons, for what's heard: its like goes to the song version
/// standing in for a music video too, as the player's heart does.
pub(super) fn heard_action_icons(app: &mut App, ui: &mut Ui, track: &crate::model::Track) {
    let liked = app.heard_liked();
    let asked = app.actions.len();
    widgets::song_action_icons(ui, track, liked, &mut app.actions);
    if let Some(index) = app.actions[asked..].iter().position(|action| matches!(action, Action::Like(..)))
        && let Some(rating) = app.heard_like_action(!liked)
    {
        app.actions[asked + index] = rating;
    }
}

/// The sleep timer on one row, with what's left on it; the choices open beside the menu.
pub(super) fn sleep_row(app: &mut App, ui: &mut Ui) {
    let minutes = |m: u64| crate::tr!("player-sleep-minutes", minutes = m);
    let left = match app.sleep {
        None => crate::tr!("player-sleep-off").to_owned(),
        Some(Sleep::SongEnd) => crate::tr!("player-sleep-song-end").to_owned(),
        Some(Sleep::At(at)) => minutes(at.saturating_duration_since(Instant::now()).as_secs().div_ceil(60)),
    };
    let mut pick = None;
    submenu_row(ui, crate::tr!("player-sleep-timer"), &left, None, None, true, |ui| {
        widgets::menu_body(ui, 200.0);
        if widgets::menu_choice(ui, crate::tr!("player-sleep-off"), app.sleep.is_none()) {
            pick = Some(None);
        }
        for m in [15, 30, 45, 60] {
            if widgets::menu_choice(ui, &minutes(m), false) {
                pick = Some(Some(Sleep::At(Instant::now() + Duration::from_secs(m * 60))));
            }
        }
        if widgets::menu_choice(ui, crate::tr!("player-sleep-song-end"), app.sleep == Some(Sleep::SongEnd)) {
            pick = Some(Some(Sleep::SongEnd));
        }
    });
    if let Some(sleep) = pick {
        app.set_sleep(sleep);
    }
}

fn lyric_options(app: &mut App, ui: &mut Ui) {
    use super::menu_model::{Ctx, Id, Kind, Surface, build};
    let ctx = Ctx {
        has_source: app.lyrics.as_ref().is_some_and(|(_, set)| !set.sources.is_empty()),
        show_trans: app.show_trans,
        show_roman: app.show_roman,
        low_power: app.low_power_mode,
        custom_lyrics: app.lyrics_custom,
        refreshing: app.lyrics_refreshing,
        ..Default::default()
    };
    for e in build(Kind::Lyrics, Surface::Desktop, &ctx) {
        match e.id {
            Id::LyricSource | Id::Translation | Id::Romanization | Id::Timing => {
                if let Some((id, set)) = app.lyrics.as_ref() {
                    let id = id.clone();
                    let available = app.lyric_prefs.available(set);
                    let shown = app
                        .lyric_prefs
                        .choose(&id, set)
                        .or_else(|| app.lyrics_custom.then(|| set.sources.first().map(|l| l.provider)).flatten());
                    if let Some(shown) = shown {
                        match e.id {
                            Id::LyricSource => {
                                let n = available.len();
                                let mut pick = None;
                                // One row, the source shown on it; the others open beside the menu.
                                // With only one, the row says so in its tip, so the label stays short.
                                let tip = (n <= 1).then(|| crate::tr!("player-only-lyrics-source"));
                                submenu_row(ui, crate::tr!("player-lyrics-source"), shown.name(), Some(sync_color(shown.sync())), tip, n > 1, |ui| {
                                    widgets::menu_body(ui, 300.0);
                                    for p in &available {
                                        if source_row(ui, p.name(), p.sync(), *p == shown) {
                                            pick = Some(*p);
                                            ui.close();
                                        }
                                    }
                                });
                                if let Some(p) = pick.filter(|p| *p != shown) {
                                    app.lyric_prefs.pick(&id, set, p);
                                    crate::downloads::lyrics_picked(&id);
                                    log::info!("lyrics: showing {} ({}/{}) by choice", p.key(), available.iter().position(|x| *x == p).map_or(0, |i| i + 1), n);
                                    app.lyric_view.reset();
                                }
                            }
                            Id::Translation => {
                                let name = crate::i18n::lyrics_name(&app.lyric_prefs.target);
                                let tip = crate::tr!("player-translation-language", language = name.as_ref());
                                switch_row(ui, &tip, &mut app.show_trans);
                            }
                            Id::Romanization => switch_row(ui, crate::tr!("settings-romanization"), &mut app.show_roman),
                            Id::Timing => {
                                // This song's timing for the shown source: ‹ +0.0s ›
                                let off = app.lyric_prefs.song_offset(&id, shown);
                                let (row, _) = ui.allocate_exact_size(vec2(ui.available_width(), ROW), Sense::hover());
                                ui.painter().text(pos2(row.left() + 12.0, row.center().y), egui::Align2::LEFT_CENTER, crate::tr!("player-timing"), theme::regular(14.0), theme::text());
                                let mut sub = ui.new_child(egui::UiBuilder::new().max_rect(row.shrink2(vec2(8.0, 0.0))).layout(egui::Layout::right_to_left(egui::Align::Center)));
                                sub.spacing_mut().item_spacing.x = 2.0;
                                if mini_icon(&mut sub, icon::CHEVRON_RIGHT, crate::tr!("player-lyrics-later"), true).clicked() {
                                    app.lyric_prefs.set_song_offset(&id, shown, off + 0.1);
                                }
                                let label = format!("{off:+.1}s").replace("+0.0", "0.0");
                                if mini_text(&mut sub, &label, false, crate::tr!("player-timing-reset")).double_clicked() {
                                    app.lyric_prefs.set_song_offset(&id, shown, 0.0);
                                }
                                if mini_icon(&mut sub, icon::CHEVRON_LEFT, crate::tr!("player-lyrics-earlier"), true).clicked() {
                                    app.lyric_prefs.set_song_offset(&id, shown, off - 0.1);
                                }
                            }
                            _ => {}
                        }
                    }
                }
            }
            Id::RefreshLyrics => {
                if e.enabled {
                    if widgets::menu_action(ui, e.icon, e.label()) {
                        app.actions.push(Action::RefreshLyrics);
                    }
                } else {
                    widgets::menu_disabled(ui, e.icon, e.label());
                }
            }
            Id::LowPower => switch_row(ui, e.label(), &mut app.low_power_mode),
            Id::LyricsSettings => {
                if widgets::menu_action(ui, e.icon, e.label()) {
                    app.settings_tab = super::pages::SettingsTab::Lyrics;
                    app.np_open = false;
                    app.actions.push(Action::Go(super::Page::Settings));
                }
            }
            Id::SearchLyrics => {
                if widgets::menu_action(ui, e.icon, e.label()) {
                    app.open_manual_lyrics_dialog();
                }
            }
            Id::ResetLyrics => {
                if widgets::menu_action(ui, None, crate::tr!("player-reset-lyrics"))
                    && let Some(track) = app.playing_track().cloned()
                {
                    app.lyrics = None;
                    app.lyrics_custom = false;
                    app.lyrics_extras = None;
                    app.extras_asked = None;
                    app.lyrics_extras_gen += 1;
                    app.lyric_view.reset();
                    // Its answer is the song's lyrics: not asked for again meanwhile.
                    app.lyrics_ask.asked_elsewhere(&track.id, std::time::Instant::now());
                    let edit = app.lyric_edits.begin(&track.id);
                    app.backend.request(crate::backend::Req::ClearCustomLyrics { track, edit });
                }
            }
            _ => {}
        }
    }
}

/// A row naming something and what it's at (`value`, after `dot` when there is one); when
/// `opens`, an arrow, and `contents` beside the menu on hover or click. The value keeps up
/// to half the row and the label what's left, each cut short (full text on hover) to fit.
fn submenu_row(ui: &mut Ui, label: &str, value: &str, dot: Option<Color32>, tip: Option<&str>, opens: bool, contents: impl FnOnce(&mut Ui)) {
    let (row, resp) = ui.allocate_exact_size(vec2(ui.available_width(), ROW), if opens { Sense::click() } else { Sense::hover() });
    let resp = named(resp, label);
    let open = egui::Popup::is_id_open(ui.ctx(), egui::containers::menu::SubMenu::id_from_widget_id(resp.id));
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), opens && (resp.hovered() || open), 0.12);
    if h > 0.0 {
        ui.painter().rect_filled(row, theme::menu_item_radius(), theme::glass(0.08 * h));
    }
    let arrow = if opens { 22.0 } else { 0.0 };
    let value_g = widgets::galley(ui, value, theme::regular(13.0), theme::text_dim(), row.width() * 0.5);
    let value_x = row.right() - 12.0 - arrow - value_g.size().x;
    let label_end = value_x - if dot.is_some() { 15.0 } else { 0.0 } - 8.0;
    let label_g = widgets::galley(ui, label, theme::regular(14.0), theme::text(), label_end - (row.left() + 12.0));
    let label_pos = pos2(row.left() + 12.0, row.center().y - label_g.size().y / 2.0);
    match tip {
        // Over the label only, so the value keeps its own tip; laid out like the app's text,
        // so right-to-left languages read in order.
        Some(t) => {
            ui.painter().galley(label_pos, label_g, theme::text());
            let area = Rect::from_x_y_ranges(row.left()..=label_end, row.y_range());
            ui.interact(area, resp.id.with("tip"), Sense::hover()).on_hover_ui(|ui| {
                ui.label(widgets::galley_based(ui, t, theme::regular(13.0), ui.visuals().text_color(), 600.0, widgets::ui_base()));
            });
        }
        None => widgets::galley_tipped(ui, label_pos, label_g, theme::text(), label),
    }
    if let Some(c) = dot {
        ui.painter().circle_filled(pos2(value_x - 9.0, row.center().y), 3.0, c);
    }
    let value_pos = pos2(value_x, row.center().y - value_g.size().y / 2.0);
    widgets::galley_tipped(ui, value_pos, value_g, theme::text_dim(), value);
    if opens {
        widgets::icon_at(ui, pos2(row.right() - 18.0, row.center().y), icon::CHEVRON_RIGHT, 14.0, theme::text_dim());
        egui::containers::menu::SubMenu::new().show(ui, &resp, contents);
    }
}

pub(super) fn menu_caption(ui: &mut Ui, text: &str) {
    let (r, _) = ui.allocate_exact_size(vec2(ui.available_width(), 26.0), Sense::hover());
    ui.painter().text(pos2(r.left() + 12.0, r.center().y + 2.0), egui::Align2::LEFT_CENTER, text.to_uppercase(), theme::semibold(11.0), theme::text_faint());
}

/// A lyrics source on one line: its sync type's dot, name and sync type, with a check
/// on the one shown.
fn source_row(ui: &mut Ui, name: &str, sync: SyncKind, current: bool) -> bool {
    let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), ROW), Sense::click());
    let resp = named(resp, &crate::tr!("player-lyrics-source-name", name = name)).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.0 || current {
        ui.painter().rect_filled(rect, theme::menu_item_radius(), theme::glass(0.05 * current as u8 as f32 + 0.08 * h));
    }
    ui.painter().circle_filled(pos2(rect.left() + 16.0, rect.center().y), 3.0, sync_color(sync));
    let kind = widgets::galley(ui, sync_label(sync), theme::regular(12.0), theme::text_faint(), 90.0);
    let kind_x = rect.right() - 34.0 - kind.size().x;
    ui.painter().galley(pos2(kind_x, rect.center().y - kind.size().y / 2.0), kind, theme::text_faint());
    let x = rect.left() + 30.0;
    text_at(ui, pos2(x, rect.center().y - 9.0), name, theme::regular(13.5), theme::text(), kind_x - x - 8.0);
    if current {
        widgets::icon_at(ui, pos2(rect.right() - 16.0, rect.center().y), icon::CHECK, 14.0, theme::text());
    }
    resp.clicked()
}

/// The height of the menu's lyrics rows.
const ROW: f32 = 32.0;

/// A label with an on/off switch; the whole row toggles. A label too long to end before
/// the switch wraps, and the row grows with it.
fn switch_row(ui: &mut Ui, label: &str, on: &mut bool) {
    let w = ui.available_width();
    // Less the space before the label (12), and the switch (32) with what's around it (8 + 11).
    let text = widgets::galley_wrapped_based(ui, label, theme::regular(14.0), theme::text(), w - 63.0, usize::MAX, widgets::ui_base());
    let (rect, resp) = ui.allocate_exact_size(vec2(w, ROW.max(text.size().y + 14.0)), Sense::click());
    let resp = named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    if resp.clicked() {
        *on = !*on;
    }
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.0 {
        ui.painter().rect_filled(rect, theme::menu_item_radius(), theme::glass(0.08 * h));
    }
    ui.painter().galley(pos2(rect.left() + 12.0, rect.center().y - text.size().y / 2.0), text, theme::text());
    let t = theme::anim_bool(ui.ctx(), resp.id.with("t"), *on, 0.16);
    let track = Rect::from_center_size(pos2(rect.right() - 27.0, rect.center().y), vec2(32.0, 18.0));
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    ui.painter().rect_filled(track, 9.0, theme::lerp_color(theme::glass(0.16 + 0.06 * h), accent, t));
    let knob = pos2(egui::lerp(track.left() + 9.0..=track.right() - 9.0, t), track.center().y);
    // On a pale accent a white knob would vanish into its track (as in Settings' toggles).
    let pale = accent.r() as u32 + accent.g() as u32 + accent.b() as u32 > 620;
    ui.painter().circle_filled(knob, 7.0, if pale && t >= 0.5 { Color32::from_gray(24) } else { Color32::WHITE });
}

/// A small icon button (24 × 24).
fn mini_icon(ui: &mut Ui, glyph: char, tip: &str, enabled: bool) -> egui::Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(22.0, 24.0), if enabled { Sense::click() } else { Sense::hover() });
    let resp = named(resp, tip).on_hover_text(tip);
    let resp = if enabled { resp.on_hover_cursor(egui::CursorIcon::PointingHand) } else { resp };
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered() && enabled, 0.12);
    if h > 0.0 {
        ui.painter().rect_filled(rect, theme::corner(7.0), theme::glass(0.12 * h));
    }
    let a = if enabled { 0.6 + 0.35 * h } else { 0.25 };
    widgets::icon_at(ui, rect.center(), glyph, 14.0, theme::with_alpha(Color32::WHITE, a));
    resp
}

/// A small text toggle or label (24 px tall), highlighted when `on`.
fn mini_text(ui: &mut Ui, text: &str, on: bool, tip: &str) -> egui::Response {
    let font = theme::semibold(12.0);
    let g = ui.fonts_mut(|f| f.layout_no_wrap(text.to_owned(), font, Color32::WHITE));
    let (rect, resp) = ui.allocate_exact_size(vec2(g.size().x + 12.0, 24.0), Sense::click());
    let resp = named(resp, tip).on_hover_text(tip).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    let gold = Color32::from_rgb(255, 214, 120);
    let fill = if on { theme::with_alpha(Color32::from_rgb(255, 196, 64), 0.16 + 0.06 * h) } else { theme::glass(0.12 * h) };
    if fill.a() > 0 {
        ui.painter().rect_filled(rect, theme::corner(7.0), fill);
    }
    let color = if on { gold } else { theme::with_alpha(Color32::WHITE, 0.6 + 0.35 * h) };
    ui.painter().galley_with_override_text_color(rect.center() - g.size() / 2.0, g, color);
    resp
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_menu_switch_rows_label_stays_clear_of_its_switch() {
        // As wide as `options_menu` opens it.
        crate::ui::mobile_sheet::switch_row_checks::check(super::switch_row, 256.0, super::ROW);
    }

    /// Reversing mid-flight starts the new leg at the flying rect itself:
    /// the position at the reversal instant is unchanged, in both legs.
    #[test]
    fn tier_flight_reversal_keeps_the_flying_position() {
        use egui::{pos2, vec2};
        let pc = egui::Rect::from_min_size(pos2(100.0, 80.0), vec2(300.0, 300.0));
        let compact = egui::Rect::from_min_size(pos2(40.0, 120.0), vec2(340.0, 340.0));
        // Destination leg, progress 0.7 heading for Compact, then reversed:
        // new progress 0.3, source phase, leg rebased at the flying rect.
        let mid = egui::Rect::from_min_size(pos2(70.0, 100.0), vec2(320.0, 320.0));
        let flying = super::tier_flight_rect(mid, compact, super::super::TIER_SWITCH, 0.7, false);
        let after = super::tier_flight_rect(flying, compact, 0.3, 0.3, true);
        assert_eq!(after, flying);
        // And it lands on the shown structure's rect at the switch point.
        assert_eq!(super::tier_flight_rect(flying, compact, 0.3, super::super::TIER_SWITCH, true), compact);
        // Source leg, progress 0.2 heading for Compact, then reversed:
        // new progress 0.8, destination phase straight away.
        let pc_now = egui::Rect::from_min_size(pos2(90.0, 80.0), vec2(290.0, 290.0));
        let flying = super::tier_flight_rect(pc, pc_now, 0.0, 0.2, true);
        let after = super::tier_flight_rect(flying, pc_now, 0.8, 0.8, false);
        assert_eq!(after, flying);
        assert_eq!(super::tier_flight_rect(flying, pc_now, 0.8, 1.0, false), pc_now);
        // A fresh leg is at its start rect, a finished leg at its target.
        assert_eq!(super::tier_flight_leg(0.0, 0.0, true), 0.0);
        assert_eq!(super::tier_flight_leg(0.0, super::super::TIER_SWITCH, true), 1.0);
        assert_eq!(super::tier_flight_leg(super::super::TIER_SWITCH, 1.0, false), 1.0);
    }

    /// A flight/anchor tag only matches the same track, display mode, and
    /// tabs; anything else is dropped rather than flown.
    #[test]
    fn tier_flight_tag_rejects_other_track_mode_and_tab() {
        use super::super::NpTab;
        let tag = super::TierTag { track_id: "a".into(), integrated: true, np_tab: NpTab::Art, compact_np_tab: NpTab::Art };
        assert!(tag == tag.clone());
        assert!(tag != super::TierTag { track_id: "b".into(), ..tag.clone() });
        // Classic (not integrated) never matches an integrated recording.
        assert!(tag != super::TierTag { integrated: false, ..tag.clone() });
        assert!(tag != super::TierTag { np_tab: NpTab::Lyrics, ..tag.clone() });
        assert!(tag != super::TierTag { compact_np_tab: NpTab::Lyrics, ..tag.clone() });
    }

    #[test]
    fn quality_pill_keeps_clear_of_the_song_video_switch() {
        use egui::{Rect, pos2, vec2};
        // A 64 px header `w` wide: the switch (170 px) in its middle, the tabs taking the
        // right 300 px, and a 110 px pill left of them.
        let at = |w: f32| {
            let header = Rect::from_min_size(pos2(0.0, 0.0), vec2(w, 64.0));
            let switch = Rect::from_center_size(header.center(), vec2(170.0, 64.0));
            let right = w - 300.0;
            (Rect::from_min_max(pos2(right - 110.0, 15.0), pos2(right, 49.0)), switch)
        };
        let (pill, switch) = at(700.0);
        assert!(!super::pill_fits(pill, Some(switch)), "narrow: hidden");
        let (pill, switch) = at(1400.0);
        assert!(super::pill_fits(pill, Some(switch)), "room: shown");
        // No switch: always room.
        let (pill, _) = at(700.0);
        assert!(super::pill_fits(pill, None));
    }

    /// The vote follows the lyrics on screen: Unison's own only, never
    /// custom lyrics, never a non-Unison source's stray credit.
    #[test]
    fn vote_credit_follows_the_displayed_lyrics() {
        use crate::lyrics::{Lyrics, Provider, Sync, UnisonCredit};
        let credit = UnisonCredit { video_id: "v".into(), submitter: None, lyrics_id: Some(7), score: None, vote_count: None, user_vote: None, confidence: None };
        let mk = |provider, unison| Lyrics { lines: vec![], sync: Sync::Line, provider, language: None, songwriters: vec![], unison };
        let unison = mk(Provider::UnisonSynced, Some(credit.clone()));
        assert_eq!(super::vote_credit(false, Some(&unison)).and_then(|c| c.lyrics_id), Some(7));
        assert!(super::vote_credit(true, Some(&unison)).is_none(), "custom lyrics are not a vote target");
        let other = mk(Provider::LrclibSynced, Some(credit));
        assert!(super::vote_credit(false, Some(&other)).is_none(), "a non-Unison source does not vote");
        assert!(super::vote_credit(false, None).is_none());
    }

    /// The classic header's always-shown column, left to right
    /// [up] -> [down] -> [⋯] -> [fullscreen], each button its own rect in
    /// the slots the column has always occupied; the notch width covers
    /// all four. The Compact column is [up] -> [down] -> [⋯].
    #[test]
    fn classic_header_column_order_and_notch_width() {
        let (opt, fs, votes) = super::classic_header_rects(1000.0, 32.0, true);
        let (up, down) = votes.unwrap();
        assert!(up.right() <= down.left() && down.right() <= opt.left() && opt.right() <= fs.left());
        // Same total span as before the reorder: leftmost slot's left edge
        // and the column's right end are unchanged.
        assert_eq!(up.left(), 1000.0 - 55.0 - 72.0 - 17.0);
        assert_eq!(fs.right(), 999.0);
        let (opt, fs, votes) = super::classic_header_rects(1000.0, 32.0, false);
        assert!(votes.is_none() && opt.right() <= fs.left() && fs.right() == 1000.0);
        assert!(super::classic_notch_column_w(true) > super::classic_notch_column_w(false) + 50.0);
        let (opt, votes) = super::compact_header_rects(1000.0, 32.0, true);
        let (up, down) = votes.unwrap();
        assert!(up.right() <= down.left() && down.right() <= opt.left());
        assert_eq!(opt.right(), 999.0);
        let (opt, votes) = super::compact_header_rects(1000.0, 32.0, false);
        assert!(votes.is_none() && opt.right() == 1000.0);
    }

    /// The full-sheet mini player's button group ends flush at the given
    /// right edge (the tab row's, #178), left to right
    /// [up] -> [down] -> [...] -> [play]. With votes present the slots
    /// are fixed, so hiding the votes on non-lyrics tabs moves nothing.
    #[test]
    fn compact_mini_player_buttons_end_at_tab_row_right_edge() {
        let (opt, votes, play) = super::compact_mini_player_rects(1000.0, 32.0, true);
        let (up, down) = votes.unwrap();
        assert!(up.right() <= down.left() && down.right() <= opt.left() && opt.right() <= play.left());
        assert_eq!((up.left(), down.left(), opt.left(), play.left()), (856.0, 893.0, 929.0, 966.0));
        assert_eq!(play.right(), 1000.0);
        let (opt, votes, play) = super::compact_mini_player_rects(1000.0, 32.0, false);
        assert!(votes.is_none() && opt.right() <= play.left());
        assert_eq!(play.right(), 1000.0);
    }

    /// In the classic title bar form the mini player's container top
    /// (46pt) overlaps the 56pt window-button band, but the buttons
    /// themselves must not: they are centred on the 40pt thumb whose
    /// top is the header bottom (48pt) + 6pt, so cy is 74pt and the
    /// tallest button (34pt) starts at 57pt, below the band (#178).
    #[test]
    fn compact_mini_player_buttons_stay_below_classic_titlebar() {
        let (opt, votes, play) = super::compact_mini_player_rects(1000.0, 74.0, true);
        let (up, down) = votes.unwrap();
        for r in [up, down, opt, play] {
            assert!(r.top() >= super::super::titlebar::HEIGHT, "{r:?}");
        }
        assert_eq!(play.top(), 57.0);
    }

    /// Explicit lyrics ON/OFF syncs both displays; OFF leaves another
    /// tab alone; only a PC-side ON closes the Compact sheet.
    #[test]
    fn lyrics_toggle_syncs_both_displays() {
        use super::NpTab::{Art, Lyrics, Related, UpNext};
        // ON from either side: both Lyrics.
        assert_eq!(super::sync_lyrics_toggle(Art, UpNext, true, true), (Lyrics, Lyrics, true));
        assert_eq!(super::sync_lyrics_toggle(Related, Art, true, false), (Lyrics, Lyrics, false));
        // OFF: only the Lyrics side returns to Art, the other tab stays.
        assert_eq!(super::sync_lyrics_toggle(Lyrics, UpNext, false, true), (Art, UpNext, false));
        assert_eq!(super::sync_lyrics_toggle(Related, Lyrics, false, false), (Related, Art, false));
        assert_eq!(super::sync_lyrics_toggle(Lyrics, Lyrics, false, false), (Art, Art, false));
    }

    /// The dock's Peek -> Half centre/scale interpolation with no fade,
    /// and its Half -> Full 48pt rise while fading out.
    #[test]
    fn dock_geom_interpolates_centre_and_scale_then_rises_and_fades() {
        let (cy, scale, alpha) = super::dock_geom(600.0, 300.0, 0.0);
        assert_eq!((cy, scale, alpha), (600.0, 1.0, 1.0));
        let (cy, scale, alpha) = super::dock_geom(600.0, 300.0, 0.25);
        assert_eq!(cy, 450.0);
        assert!((scale - 0.92).abs() < 0.001 && alpha == 1.0);
        let (cy, scale, alpha) = super::dock_geom(600.0, 300.0, 0.5);
        assert_eq!((cy, alpha), (300.0, 1.0));
        assert!((scale - 0.84).abs() < 0.001);
        let (cy, scale, alpha) = super::dock_geom(600.0, 300.0, 0.75);
        assert_eq!((cy, alpha), (276.0, 0.5));
        assert!((scale - 0.84).abs() < 0.001);
        let (cy, _, alpha) = super::dock_geom(600.0, 300.0, 1.0);
        assert_eq!((cy, alpha), (252.0, 0.0));
        // Reverse travel retraces the same path (no jump either way).
        assert_eq!(super::dock_geom(600.0, 300.0, 0.25), super::dock_geom(600.0, 300.0, 0.25));
    }

    /// The lyrics bar's axis lock, swipe commit thresholds and follow
    /// clamp/fade.
    #[test]
    fn lyrics_bar_swipe_axis_commit_and_visual() {
        assert_eq!(super::lyrics_bar_axis(4.0, 4.0), None);
        assert_eq!(super::lyrics_bar_axis(8.0, 3.0), Some(true));
        assert_eq!(super::lyrics_bar_axis(3.0, 20.0), Some(false));
        assert_eq!(super::lyrics_bar_axis(-20.0, 20.0), Some(true));
        assert_eq!(super::lyrics_swipe_commit(-36.0, 0.0), Some(true));
        assert_eq!(super::lyrics_swipe_commit(36.0, 0.0), Some(false));
        assert_eq!(super::lyrics_swipe_commit(-20.0, -240.0), Some(true));
        assert_eq!(super::lyrics_swipe_commit(20.0, 240.0), Some(false));
        assert_eq!(super::lyrics_swipe_commit(-35.0, -239.0), None);
        assert_eq!(super::lyrics_swipe_commit(0.0, 0.0), None);
        let (off, fade) = super::lyrics_swipe_visual(-80.0);
        assert_eq!(off, -48.0);
        assert!((0.35..1.0).contains(&fade));
        assert_eq!(super::lyrics_swipe_visual(0.0), (0.0, 1.0));
    }

    use super::{is_portrait, lyrics_panel_wanted, overwrite};
    use egui::{Vec2, vec2};

    /// Now playing's content in a window of `w`×`h` points: its padding, header and the
    /// player bar taken off. Snapped sizes leave out a 48-point taskbar.
    fn content(w: f32, h: f32) -> Vec2 {
        vec2(w - 64.0, h - 154.0)
    }

    #[test]
    fn half_a_landscape_screen_stays_side_by_side() {
        for (w, h) in [
            (960.0, 1032.0),  // 1080p
            (1280.0, 1392.0), // 1440p, and 4K at 150 %
            (1920.0, 2112.0), // 4K at 100 %
            (960.0, 1152.0),  // 1920×1200
            (1280.0, 1552.0), // 2560×1600
            (1128.0, 1456.0), // 3:2, 2256×1504
            (1920.0, 2512.0), // 3:2, 3840×2560 at 100 %
            (1536.0, 2000.0), // 3:2, 3840×2560 at 125 %
            (1720.0, 1392.0), // 3440×1440 ultrawide
            (1146.0, 1392.0), // a third of it
        ] {
            // Even coming from a taller window.
            assert!(!is_portrait(content(w, h), false) && !is_portrait(content(w, h), true), "{w}×{h}");
        }
    }

    #[test]
    fn portrait_monitors_and_tall_windows_stack() {
        for (w, h) in [
            (1080.0, 1872.0), // 1080×1920
            (864.0, 1488.0),  // 1080×1920 at 125 %
            (1440.0, 2512.0), // 1440×2560
            (1200.0, 1872.0), // 1200×1920
            (960.0, 1392.0),  // a 2880×1920 tablet stood up, at 200 %
            (960.0, 1659.0),  // 1440×2560 at 150 %
            (853.0, 1392.0),  // a third of a 1440p screen
        ] {
            assert!(is_portrait(content(w, h), false), "{w}×{h}");
        }
    }

    #[test]
    fn near_the_line_it_keeps_what_it_was() {
        let c = vec2(1000.0, 1320.0);
        assert!(is_portrait(c, true));
        assert!(!is_portrait(c, false));
    }

    /// A frame the texture's size is written into it; another size makes it anew.
    #[test]
    fn a_same_size_frame_overwrites_its_texture() {
        let ctx = egui::Context::default();
        let img = |w, h| egui::ColorImage::filled([w, h], egui::Color32::RED);
        let mut tex = ctx.load_texture("t", img(4, 4), egui::TextureOptions::LINEAR);
        let id = tex.id();
        let pos = |ctx: &egui::Context| {
            let mut delta = ctx.tex_manager().write().take_delta();
            let pos = delta.set.get(&id).and_then(|d| d.last()).map(|d| d.pos);
            delta.clear();
            pos
        };
        pos(&ctx);
        overwrite(&mut tex, img(4, 4));
        assert_eq!(pos(&ctx), Some(Some([0, 0])));
        overwrite(&mut tex, img(8, 4));
        assert_eq!(pos(&ctx), Some(None));
        assert_eq!(tex.size(), [8, 4]);
    }

    #[test]
    fn lyrics_panel_holds_state_while_loading_and_tracks_lyrics_availability() {
        // Switching between two songs without lyrics stays centered while loading.
        assert!(!lyrics_panel_wanted(None, true, false));
        assert!(!lyrics_panel_wanted(Some(false), true, false));
        // Once lyrics arrive, the panel opens.
        assert!(lyrics_panel_wanted(Some(true), true, false));
        // Switching away from a song with lyrics keeps the panel open while loading, then closes.
        assert!(lyrics_panel_wanted(None, true, true));
        assert!(lyrics_panel_wanted(Some(false), false, true));
        assert!(!lyrics_panel_wanted(Some(false), true, true));
    }

    #[test]
    fn integrated_left_layout_keeps_natural_spacing_without_overlap() {
        use egui::{Rect, pos2, vec2};
        for (w, h) in [(560.0, 960.0), (480.0, 640.0), (360.0, 560.0)] {
            let body = Rect::from_min_size(pos2(18.0, 80.0), vec2(w, h));
            let lay = super::integrated_left_layout(body, 380.0, 48.0, 20.0);
            // Natural gap between cover and title (no huge awkward void).
            let gap = lay.title_y - lay.cover.bottom();
            assert!((gap - 22.0).abs() < 0.01, "gap={gap} for {w}x{h}");
            // All elements strictly ordered top-to-bottom and inside body.
            assert!(lay.cover.top() >= body.top());
            assert!(lay.title_y < lay.artist_y);
            assert!(lay.artist_y < lay.tabs_cy);
            assert!(lay.tabs_cy < lay.seek_cy);
            assert!(lay.seek_cy < lay.time_y);
            assert!(lay.time_y < lay.transport_cy);
            assert!(lay.transport_cy < lay.volume_cy);
            assert!(lay.bottom_y <= body.bottom() + 2.0, "overflow at {w}x{h}: {} > {}", lay.bottom_y, body.bottom());
        }
    }

    #[test]
    fn integrated_idle_geom_moves_seek_to_inner_art_edge_and_left_aligns_title() {
        use egui::{Rect, pos2, vec2};
        let art = Rect::from_min_size(pos2(100.0, 80.0), vec2(320.0, 320.0));
        let cx = art.center().x;
        let g0 = super::integrated_idle_geom(art, 20.0, cx, 360.0, 520.0, 180.0, 140.0, 0.0, true);
        let g1 = super::integrated_idle_geom(art, 20.0, cx, 360.0, 520.0, 180.0, 140.0, 1.0, true);
        assert!(g0.seek_interactive && (g0.controls_alpha - 1.0).abs() < 1e-5);
        assert!((g0.seek_rect.center().y - 520.0).abs() < 0.01);
        // Active (non-idle) title and subtitle are left-aligned at the controls' left
        // edge (the seek bar's left end), like Compact; idle keeps that left edge.
        assert!((g0.title_x - (cx - 180.0)).abs() < 0.01, "title_x={}", g0.title_x);
        assert!((g0.subtitle_x - (cx - 180.0)).abs() < 0.01, "subtitle_x={}", g0.subtitle_x);
        // Three right-hand icons (add-to-playlist, download, heart) are reserved.
        assert!((g0.title_max_w - (360.0 - super::INTEGRATED_RIGHT_ICONS_W)).abs() < 0.01, "title_max_w={}", g0.title_max_w);
        assert!(!g1.seek_interactive && g1.controls_alpha == 0.0);
        assert!((g1.seek_rect.center().y - (art.bottom() - 10.0)).abs() < 0.01);
        assert!(g1.seek_rect.width() < art.width() && g1.seek_rect.left() > art.left() && g1.seek_rect.right() < art.right());
        assert!((g1.title_x - art.left()).abs() < 0.01);
        assert!((g1.subtitle_x - art.left()).abs() < 0.01);
    }

    #[test]
    fn idle_state_waits_3s_only_while_playing_and_handles_blind_clicks() {
        let mut s = super::NpIdleState::new(0.0);
        let base = |now: f64| super::IdleInput {
            now,
            idle_secs: 3.0,
            playing: true,
            anim_off: false,
            dragging: false,
            popup_open: false,
            pointer_over_controls: false,
            pointer_moved: false,
            pointer_pressed: false,
            pointer_released: false,
            pointer_on_art: false,
            scroll_or_key_or_touch: false,
            force_idle: false,
        };
        // Paused never enters idle, and resuming restarts the 3s countdown.
        let p = s.step(super::IdleInput { playing: false, ..base(5.0) });
        assert_eq!(p.idle_t, 0.0);
        assert!(p.repaint_ms.is_none());
        let r1 = s.step(base(7.5));
        assert_eq!(r1.idle_t, 0.0);
        assert_eq!(r1.repaint_ms, Some(250));
        // After 3.0s playing without input, fades out to 1.0 and stops scheduling repaints.
        let mut t = 8.05;
        let mut step = s.step(base(t));
        for _ in 0..40 {
            t += 0.02;
            step = s.step(base(t));
        }
        assert!((step.idle_t - 1.0).abs() < 1e-5);
        assert!(step.repaint_ms.is_none());
        // Blind click outside artwork wakes and consumes the click.
        let wake_out = s.step(super::IdleInput { pointer_pressed: true, pointer_on_art: false, ..base(t + 0.02) });
        assert!(wake_out.consume_wake_click);
        assert!(!s.idle);
        // Back to idle via anim_off; blind click on artwork wakes WITHOUT consuming click.
        s.step(super::IdleInput { anim_off: true, ..base(t + 5.0) });
        assert_eq!(s.idle_t, 1.0);
        let wake_art = s.step(super::IdleInput { pointer_pressed: true, pointer_on_art: true, ..base(t + 5.1) });
        assert!(!wake_art.consume_wake_click);
        assert!(!s.idle);
    }

    #[test]
    fn title_roll_hysteresis_and_offset() {
        assert!(super::marquee_rolling(205.0, 200.0, false));
        assert!(!super::marquee_rolling(204.0, 200.0, false));
        assert!(super::marquee_rolling(200.0, 200.0, true));
        assert!(!super::marquee_rolling(196.0, 200.0, true));
        assert_eq!(super::marquee_offset(0.5, 300.0, 1.0), 0.0);
        assert_eq!(super::marquee_offset(1.2, 300.0, 1.0), 0.0);
        assert_eq!(super::marquee_offset(2.2, 300.0, 1.0), 28.0);
        // One full cycle (title + 48 gap) returns to the head.
        let cycle_secs = 1.2 + 348.0 / 28.0;
        assert!(super::marquee_offset(cycle_secs, 300.0, 1.0) < 0.01);
        // The speed factor is the animation-speed setting alone: the
        // default factor 1.0 rolls at the written 28pt/s, factor 2.0
        // at 56pt/s (the theme transition fraction is not folded in).
        assert_eq!(super::marquee_offset(2.2, 300.0, 2.0), 56.0);
        // Reserved height follows the same judgement at the display
        // width: overflow within the 4pt margin wraps (wrapped height),
        // past it rolls (one line), animation off always wraps.
        assert_eq!(super::title_reserve_h(204.0, 200.0, 20.0, 44.0, false), 44.0);
        assert_eq!(super::title_reserve_h(205.0, 200.0, 20.0, 44.0, false), 20.0);
        assert_eq!(super::title_reserve_h(300.0, 200.0, 20.0, 44.0, true), 44.0);
        assert_eq!(super::title_reserve_h(180.0, 200.0, 20.0, 44.0, false), 44.0);
        // No repaint is requested while paused or hidden/minimised.
        assert!(super::marquee_repaint(true, true, false));
        assert!(!super::marquee_repaint(true, false, false));
        assert!(!super::marquee_repaint(true, true, true));
        assert!(!super::marquee_repaint(false, true, false));
    }

    /// Paused, a long title stands still at its head and asks for no frame;
    /// resuming, even after a long pause without frames, restarts at the head stop.
    #[test]
    fn title_roll_stands_still_while_paused() {
        use egui::{Color32, FontId, RawInput, Rect, pos2, vec2};
        let ctx = egui::Context::default();
        let rect = Rect::from_min_size(pos2(20.0, 10.0), vec2(100.0, 20.0));
        // The x of each title painted, and whether the frame asked for another one.
        let frame = |now: f64, playing: bool| -> (Vec<f32>, bool) {
            let input = RawInput { time: Some(now), ..Default::default() };
            let mut out = ctx.run_ui(input, |ui| {
                assert!(super::paint_title_roll(ui, rect, "A song title far too long for its room", FontId::proportional(14.0), Color32::WHITE, "song", now, "roll-test", playing, false, false));
            });
            out.textures_delta.clear();
            let xs = out.shapes.iter().filter_map(|s| if let egui::Shape::Text(t) = &s.shape { Some(t.pos.x) } else { None }).collect();
            (xs, out.viewport_output[&egui::ViewportId::ROOT].repaint_delay < std::time::Duration::from_secs(1))
        };
        // egui asks for frames of its own at first.
        for i in 0..5 {
            frame(f64::from(i) * 0.1, true);
        }
        let (xs, repaint) = frame(3.0, true);
        assert!(xs[0] < rect.left() && repaint, "{xs:?} {repaint}");
        for now in [3.1, 3.2, 5.0] {
            assert_eq!(frame(now, false), (vec![rect.left()], false), "paused at {now}");
        }
        let (xs, repaint) = frame(60.0, true);
        assert!(xs[0] == rect.left() && repaint, "{xs:?} {repaint}");
        assert!(frame(62.2, true).0[0] < rect.left());
    }

    /// The integrated title reservation covers the idle width as well
    /// as the active width, and the paint decision agrees with it at
    /// every width in between.
    #[test]
    fn title_reserve_covers_the_idle_width_and_paint_agrees() {
        use super::TitlePaintMode::{Roll, Static, Wrap};
        // Fits at the active width, margin overflow at the narrower
        // idle width: the wrapped height is reserved.
        assert_eq!(super::title_reserve_h_both_widths(143.0, 170.0, 140.0, 20.0, 20.0, 44.0, false), 44.0);
        // The same with the idle width wider: margin overflow there.
        assert_eq!(super::title_reserve_h_both_widths(323.0, 200.0, 320.0, 20.0, 44.0, 44.0, false), 44.0);
        // Exact margin boundary at either width wraps; just past it rolls.
        assert_eq!(super::title_reserve_h_both_widths(204.0, 200.0, 320.0, 20.0, 44.0, 20.0, false), 44.0);
        assert_eq!(super::title_reserve_h_both_widths(204.0, 320.0, 200.0, 20.0, 20.0, 44.0, false), 44.0);
        assert_eq!(super::title_reserve_h_both_widths(205.0, 200.0, 320.0, 20.0, 44.0, 20.0, false), 20.0);
        // Rolls at the active width and fits at the idle width: one
        // line is reserved, and the margin width in between keeps
        // rolling instead of wrapping out of the reservation.
        assert_eq!(super::title_paint_mode(205.0, 202.0, false, false, false), Roll);
        assert_eq!(super::title_paint_mode(205.0, 202.0, false, true, false), Wrap);
        // Animation off reserves the wrapped height of the narrower
        // width and always wraps.
        assert_eq!(super::title_reserve_h_both_widths(180.0, 200.0, 140.0, 20.0, 20.0, 44.0, true), 44.0);
        assert_eq!(super::title_paint_mode(180.0, 200.0, false, false, true), Wrap);
        // Fit, margin and roll boundaries at a single width, with the
        // rolling hysteresis kept.
        assert_eq!(super::title_paint_mode(200.0, 200.0, false, false, false), Static);
        assert_eq!(super::title_paint_mode(204.0, 200.0, false, true, false), Wrap);
        assert_eq!(super::title_paint_mode(205.0, 200.0, false, true, false), Roll);
        assert_eq!(super::title_paint_mode(200.0, 200.0, true, false, false), Roll);
        assert_eq!(super::title_paint_mode(196.0, 200.0, true, false, false), Static);
    }

    #[test]
    fn idle_lock_holds_idle_and_consumes_blind_clicks() {
        let mut s = super::NpIdleState::new(0.0);
        let base = |now: f64| super::IdleInput {
            now,
            idle_secs: 0.0,
            playing: false,
            anim_off: false,
            dragging: false,
            popup_open: true,
            pointer_over_controls: true,
            pointer_moved: true,
            pointer_pressed: false,
            pointer_released: false,
            pointer_on_art: false,
            scroll_or_key_or_touch: true,
            force_idle: true,
        };
        let mut t = 0.0;
        // From the very first frame, so the controls never flash (#379).
        let mut step = s.step(base(t));
        assert_eq!(step.idle_t, 1.0);
        assert!(step.repaint_ms.is_none());
        for _ in 0..40 {
            t += 0.02;
            step = s.step(base(t));
        }
        assert_eq!(step.idle_t, 1.0);
        assert!(s.idle);
        // Blind click outside the artwork is consumed, still idle.
        let click = s.step(super::IdleInput { pointer_pressed: true, pointer_moved: false, ..base(t + 0.02) });
        assert!(click.consume_wake_click);
        assert!(s.idle);
        // On the artwork it is not consumed (play/pause still fires).
        let art_click = s.step(super::IdleInput { pointer_pressed: true, pointer_moved: false, pointer_on_art: true, ..base(t + 0.04) });
        assert!(!art_click.consume_wake_click);
        // Releasing the lock wakes over the usual 0.20s.
        let mut wake = s.step(super::IdleInput { force_idle: false, idle_secs: 3.0, playing: true, pointer_moved: true, ..base(t + 0.06) });
        for i in 0..20 {
            wake = s.step(super::IdleInput { force_idle: false, idle_secs: 3.0, playing: true, pointer_moved: true, ..base(t + 0.08 + i as f64 * 0.02) });
        }
        assert_eq!(wake.idle_t, 0.0);
    }

    #[test]
    fn idle_lock_release_wakes_and_recounts_without_any_activity() {
        let mut s = super::NpIdleState::new(0.0);
        let locked = |now: f64| super::IdleInput {
            now,
            idle_secs: 3.0,
            playing: true,
            anim_off: false,
            dragging: false,
            popup_open: false,
            pointer_over_controls: false,
            pointer_moved: false,
            pointer_pressed: false,
            pointer_released: false,
            pointer_on_art: false,
            scroll_or_key_or_touch: false,
            force_idle: true,
        };
        let mut t = 0.0;
        for _ in 0..40 {
            t += 0.02;
            s.step(locked(t));
        }
        assert!(s.idle);
        // Release with no pointer activity at all: the release edge
        // wakes and the 3s countdown restarts from there.
        let release = t + 0.02;
        let mut step = s.step(super::IdleInput { force_idle: false, ..locked(release) });
        assert!(!s.idle);
        for i in 1..20 {
            step = s.step(super::IdleInput { force_idle: false, ..locked(release + i as f64 * 0.02) });
        }
        assert_eq!(step.idle_t, 0.0);
        assert!(!s.idle);
        // Still awake just before the fresh 3s elapse, idle after.
        s.step(super::IdleInput { force_idle: false, ..locked(release + 2.9) });
        assert!(!s.idle);
        let mut t2 = release + 3.05;
        step = s.step(super::IdleInput { force_idle: false, ..locked(t2) });
        for _ in 0..40 {
            t2 += 0.02;
            step = s.step(super::IdleInput { force_idle: false, ..locked(t2) });
        }
        assert!(s.idle);
        assert_eq!(step.idle_t, 1.0);
    }

    #[test]
    fn empty_block_gaps_and_centring() {
        assert_eq!(super::empty_block_gaps(true, true), (8.0, 8.0));
        assert_eq!(super::empty_block_gaps(false, true), (16.0, 0.0));
        assert_eq!(super::empty_block_gaps(true, false), (8.0, 0.0));
        assert_eq!(super::empty_block_gaps(false, false), (0.0, 0.0));
        let panel = egui::Rect::from_min_size(egui::pos2(100.0, 0.0), egui::vec2(400.0, 600.0));
        for w in [80.0, 200.0, 333.0] {
            let left = super::centered_left(panel, w);
            assert!((left + w / 2.0 - panel.center().x).abs() < 0.01);
        }
    }

    #[test]
    fn compact_player_layout_fits_inside_360x480_without_overflow_and_never_overlaps_wrapped_title() {
        use egui::{Rect, pos2, vec2};
        for &(w, h) in &[(320.0_f32, 480.0), (360.0, 480.0), (360.0, 640.0), (440.0, 840.0)] {
            let body = Rect::from_min_size(pos2(18.0, 64.0), vec2(w - 36.0, h - 116.0));
            let controls_w = (body.width() - 12.0).clamp(220.0, 380.0);
            let ts = super::compact_type_scale(w, h);
            // Simulate single-line AND 2-line wrapped Japanese title (e.g. trailing "ー" wrap).
            for &(title_h, artist_h) in &[(ts.title * 1.25, ts.artist * 1.25), (ts.title * 2.5, ts.artist * 1.3)] {
                let lay = super::compact_player_layout(body, controls_w, (body.width() - 12.0).clamp(140.0, 356.0), title_h, artist_h);
                let title_bottom = lay.title_y + title_h;
                let artist_bottom = lay.artist_y + artist_h;
                let action_top = lay.tabs_cy - 15.0;
                let seek_top = lay.seek_cy - 9.0;
                assert!(lay.cover.top() >= body.top());
                assert!(title_bottom < lay.artist_y, "title overlaps artist at {w}x{h}: {title_bottom} >= {}", lay.artist_y);
                assert!(artist_bottom < action_top, "artist overlaps action row at {w}x{h}: {artist_bottom} >= {action_top}");
                assert!(lay.tabs_cy + 15.0 < seek_top, "action row overlaps seek at {w}x{h}");
                assert!(lay.transport_cy > lay.time_y + 12.0);
                assert!(lay.volume_cy > lay.transport_cy + 18.0);
                assert!(lay.bottom_y <= body.bottom() + 2.0, "overflow at {w}x{h}: {} > {}", lay.bottom_y, body.bottom());
            }
        }
    }

    #[test]
    fn compact_half_stage_seek_bar_stays_flush_on_thumbnail_bottom_across_aspect_ratios() {
        use egui::{Rect, pos2, vec2};
        for &(w, h) in &[(440.0_f32, 840.0), (360.0, 640.0), (480.0, 520.0), (600.0, 500.0)] {
            let area = Rect::from_min_size(pos2(0.0, 0.0), vec2(w, h));
            let peek = Rect::from_min_size(pos2(32.0, 72.0), vec2(w - 64.0, w - 64.0));
            let g = super::compact_half_stage_geom(area, 56.0, peek, 16.0, 0.5);
            assert!(
                (g.seek_rect.center().y - g.morph_art.bottom()).abs() <= 0.5,
                "at {w}x{h}: seek center {} != art bottom {}",
                g.seek_rect.center().y,
                g.morph_art.bottom()
            );
            assert_eq!(g.morph_art.top(), area.top(), "Half banner must penetrate to window top");
        }
    }

    #[test]
    fn compact_queue_morph_lands_on_peek_half_and_full_rects() {
        use egui::{Rect, pos2, vec2};
        let area = Rect::from_min_size(pos2(0.0, 0.0), vec2(420.0, 840.0));
        // The measured player artwork square the morph starts from.
        let peek = Rect::from_min_size(pos2(32.0, 72.0), vec2(356.0, 356.0));
        let at = |v: f32| super::compact_half_stage_geom(area, 56.0, peek, 16.0, v);
        let close = |a: Rect, b: Rect| (a.min - b.min).length() < 0.01 && (a.max - b.max).length() < 0.01;

        // v = 0 (Peek): exactly the artwork square, whole cover, its radius.
        let g0 = at(0.0);
        assert!(close(g0.morph_art, peek), "peek morph {:?} != artwork {peek:?}", g0.morph_art);
        assert_eq!(g0.morph_crop, vec2(1.0, 1.0));
        assert_eq!(g0.morph_radius, 16.0);

        // v = 0.5 (Half): the full-width crop banner at the window top.
        let g_half = at(0.5);
        assert!(close(g_half.morph_art, g_half.half_art_r));
        assert_eq!(g_half.morph_art.left(), area.left());
        assert_eq!(g_half.morph_art.width(), area.width());
        assert_eq!(g_half.morph_art.top(), area.top());
        assert_eq!(g_half.morph_radius, 0.0);
        // Wide banner: full width of the cover, a centred slice of its height.
        assert_eq!(g_half.morph_crop.x, 1.0);
        assert!((g_half.morph_crop.y - g_half.morph_art.height() / g_half.morph_art.width()).abs() < 0.001);

        // v = 1 (Full): a 40x40 thumb, whole cover again.
        let g1 = at(1.0);
        assert!(close(g1.morph_art, g1.full_art_r));
        assert_eq!(g1.morph_art.size(), vec2(40.0, 40.0));
        assert_eq!(g1.morph_crop, vec2(1.0, 1.0));
        assert_eq!(g1.morph_radius, 8.0);

        // Midpoints are the plain rect interpolation of their leg, with the
        // crop and radius following the same t: no jump at the stage joins.
        let g_quarter = at(0.25);
        assert!(close(g_quarter.morph_art, super::lerp_rect(peek, g_quarter.half_art_r, 0.5)));
        assert_eq!(g_quarter.morph_radius, 8.0);
        assert!(g_quarter.morph_crop.y < 1.0 && g_quarter.morph_crop.y > g_half.morph_crop.y);
        let g_three_quarter = at(0.75);
        assert!(close(g_three_quarter.morph_art, super::lerp_rect(g_three_quarter.half_art_r, g_three_quarter.full_art_r, 0.5)));
        assert_eq!(g_three_quarter.morph_radius, 4.0);
        assert!(g_three_quarter.morph_crop.y > g_half.morph_crop.y && g_three_quarter.morph_crop.y <= 1.0);

        // Continuity across the whole travel: small v steps move the rect
        // by a bounded amount, in both directions (the same path reversed).
        let mut prev = at(0.0).morph_art;
        for i in 1..=40 {
            let cur = at(i as f32 / 40.0).morph_art;
            assert!((cur.min - prev.min).length() < 40.0, "morph jumps at step {i}: {prev:?} -> {cur:?}");
            assert!((cur.max - prev.max).length() < 40.0, "morph jumps at step {i}: {prev:?} -> {cur:?}");
            prev = cur;
        }
    }

    #[test]
    fn lyrics_sheet_snaps_only_to_peek_or_full_and_is_transparent() {
        use super::NpTab;
        // Position alone: nearer of Peek/Full, never Half.
        assert_eq!(super::snap_lyrics_sheet_stage(0.49, 0.0), 0.0);
        assert_eq!(super::snap_lyrics_sheet_stage(0.5, 0.0), 1.0);
        assert_eq!(super::snap_lyrics_sheet_stage(0.75, 0.0), 1.0);
        // A decisive flick wins over position, both ways.
        assert_eq!(super::snap_lyrics_sheet_stage(0.9, 300.0), 0.0);
        assert_eq!(super::snap_lyrics_sheet_stage(0.1, -300.0), 1.0);
        // The queue stages keep Half; lyrics never lands there.
        assert_eq!(super::snap_compact_sheet(NpTab::UpNext, 0.5, 0.0, 0.5), 0.5);
        for v in [0.0, 0.25, 0.5, 0.75, 1.0] {
            assert_ne!(super::snap_compact_sheet(NpTab::Lyrics, v, 0.0, 0.5), 0.5);
        }
        // Tint: lyrics is zero from the first opening frame (Half
        // included) and while closing, whatever the blend still holds;
        // the other tabs fade back in with the blend.
        assert_eq!(super::sheet_tint_alpha(NpTab::Lyrics, 0.0, 1.0, 1.0), 0.0);
        assert_eq!(super::sheet_tint_alpha(NpTab::Lyrics, 1.0, 0.5, 1.0), 0.0);
        assert_eq!(super::sheet_tint_alpha(NpTab::UpNext, 1.0, 1.0, 1.0), 1.0);
        assert_eq!(super::sheet_tint_alpha(NpTab::Related, 0.5, 1.0, 1.0), 0.5);
    }

    #[test]
    fn lyrics_morph_skips_the_half_banner_and_lands_on_the_mini_thumb() {
        use egui::{Rect, pos2, vec2};
        let area = Rect::from_min_size(pos2(0.0, 0.0), vec2(420.0, 840.0));
        let peek = Rect::from_min_size(pos2(32.0, 72.0), vec2(356.0, 356.0));
        let g_half = super::compact_sheet_geom(area, 56.0, peek, 16.0, 0.5, true);
        // Passing Half, the art is between square and thumb, not the
        // full-width banner the queue morph uses there.
        assert!(g_half.morph_art.width() < area.width());
        assert!(g_half.morph_art.width() > 40.0);
        let g_full = super::compact_sheet_geom(area, 56.0, peek, 16.0, 1.0, true);
        assert_eq!(g_full.morph_art.size(), vec2(40.0, 40.0));
        assert_eq!(g_full.morph_radius, 8.0);
        // Same sheet top path as the queue sheet at every stage.
        for v in [0.0, 0.5, 1.0] {
            assert_eq!(
                super::compact_sheet_geom(area, 56.0, peek, 16.0, v, true).sheet_top,
                super::compact_half_stage_geom(area, 56.0, peek, 16.0, v).sheet_top
            );
        }
    }

    #[test]
    fn queue_reset_is_one_shot_and_discarded_on_song_change() {
        use super::NpTab;
        let mut reset = super::CompactQueueReset::default();
        assert!(!reset.take("a"));
        reset.arm("a");
        assert!(reset.take("a"));
        assert!(!reset.take("a"));
        reset.arm("a");
        assert!(!reset.take("b"));
        assert!(!reset.take("a"));
        // A song change before consumption discards it outright, and an
        // explicit entry clears it.
        reset.arm("a");
        reset.discard_other("b");
        assert!(!reset.take("a"));
        reset.arm("a");
        reset.clear();
        assert!(!reset.take("a"));
        // Consumption waits for the Half-or-above expansion to be
        // confirmed, and never happens while closing or for other tabs.
        assert!(super::queue_reset_consume_ready(0.5, 0.3, NpTab::UpNext, false));
        assert!(super::queue_reset_consume_ready(1.0, 0.9, NpTab::UpNext, false));
        assert!(!super::queue_reset_consume_ready(0.0, 0.3, NpTab::UpNext, false));
        assert!(!super::queue_reset_consume_ready(0.5, 0.2, NpTab::UpNext, false));
        assert!(!super::queue_reset_consume_ready(0.5, 0.3, NpTab::UpNext, true));
        assert!(!super::queue_reset_consume_ready(0.5, 0.3, NpTab::Related, false));
        assert!(!super::queue_reset_consume_ready(0.5, 0.3, NpTab::Art, false));
    }

    #[test]
    fn closing_sheet_keeps_drawing_the_tab_it_started_closing_from() {
        use super::NpTab;
        // Logical tab already Art, closing from lyrics/queue: the
        // closing tab draws all the way down to Peek.
        assert_eq!(super::compact_display_tab(NpTab::Art, Some(NpTab::Lyrics), 0.9), NpTab::Lyrics);
        assert_eq!(super::compact_display_tab(NpTab::Art, Some(NpTab::Lyrics), 0.1), NpTab::Lyrics);
        assert_eq!(super::compact_display_tab(NpTab::Art, Some(NpTab::UpNext), 0.5), NpTab::UpNext);
        assert_eq!(super::compact_display_tab(NpTab::Art, Some(NpTab::Lyrics), 0.0), NpTab::Art);
        // Not closing: the logical tab, including lyrics at Peek.
        assert_eq!(super::compact_display_tab(NpTab::Lyrics, None, 0.0), NpTab::Lyrics);
        assert_eq!(super::compact_display_tab(NpTab::Related, None, 0.5), NpTab::Related);
    }

    #[test]
    fn tab_transition_and_previous_tab_are_discarded_together() {
        use super::NpTab;
        let ctx = egui::Context::default();
        ctx.data_mut(|d| {
            d.insert_temp(
                super::tab_transition_id(),
                super::TabTransition { from: NpTab::Lyrics, to: NpTab::UpNext, start: 0.0, phase0: 0.0, track_id: "a".into(), scroll: 120.0, lyrics: None },
            );
            d.insert_temp(super::tab_prev_id(), (NpTab::UpNext, "a".to_owned()));
        });
        super::clear_tab_transition(&ctx);
        assert!(ctx.data(|d| d.get_temp::<super::TabTransition>(super::tab_transition_id())).is_none());
        assert!(ctx.data(|d| d.get_temp::<(NpTab, String)>(super::tab_prev_id())).is_none());
    }

    #[test]
    fn full_sheet_geometry_overlaps_handle_and_dividers_the_tab_row() {
        // Half: 26pt handle band above the tab row, 8pt body gap, no divider.
        assert_eq!(super::sheet_below_top_geom(0.0), (26.0, 8.0, 0.0));
        // Full: handle band over the mini player (no offset), tab row
        // directly below it, divider shown, 2pt body gap.
        assert_eq!(super::sheet_below_top_geom(1.0), (0.0, 2.0, 1.0));
        let (offset, gap, divider) = super::sheet_below_top_geom(0.5);
        assert_eq!((offset, gap, divider), (13.0, 5.0, 0.5));
    }

    /// At Full the handle band overlaps the mini player's top: the
    /// mini player's buttons and info part keep their clicks, a click
    /// elsewhere in the band is the handle's, and a vertical drag from
    /// the band drags the sheet. Reproduced with a real egui Context,
    /// registering the handle through the production helper before
    /// click-only buttons and a click-and-drag info part, as the
    /// drawer does.
    #[test]
    fn full_sheet_handle_does_not_block_the_mini_player() {
        use egui::{Event, Modifiers, PointerButton, RawInput, Rect, Sense, pos2, vec2};
        // Full geometry: mini player 46..102, handle band 46..72 over
        // its top, sheet from 102 down, info part 54..94, buttons
        // centred at 74 so their upper halves sit in the band.
        let sheet_r = Rect::from_min_max(pos2(0.0, 102.0), pos2(400.0, 700.0));
        let handle_r = Rect::from_min_size(pos2(0.0, 46.0), vec2(400.0, 26.0));
        let info_r = Rect::from_min_max(pos2(16.0, 54.0), pos2(248.0, 94.0));
        let opt_r = Rect::from_center_size(pos2(345.0, 74.0), vec2(32.0, 32.0));
        let play_r = Rect::from_center_size(pos2(383.0, 74.0), vec2(34.0, 34.0));
        #[derive(Clone, Copy, Default, Debug)]
        struct Seen {
            handle_click: bool,
            handle_dragged: bool,
            handle_drag_stopped: bool,
            info_click: bool,
            info_dragged: bool,
            opt_click: bool,
            play_click: bool,
        }
        let run = |frames: Vec<Vec<Event>>| {
            let ctx = egui::Context::default();
            let seen = std::cell::Cell::new(Seen::default());
            for (i, events) in frames.into_iter().enumerate() {
                let raw = RawInput { screen_rect: Some(Rect::from_min_size(pos2(0.0, 0.0), vec2(400.0, 700.0))), time: Some(i as f64 * 0.05), events, ..Default::default() };
                ctx.run_ui(raw, |ui| {
                    let handle = super::interact_sheet_handle(ui, sheet_r, handle_r);
                    let opt = ui.interact(opt_r, egui::Id::unique("test-mini-opt"), Sense::click());
                    let play = ui.interact(play_r, egui::Id::unique("test-mini-play"), Sense::click());
                    let info = ui.interact(info_r, egui::Id::unique("test-mini-info"), Sense::click_and_drag());
                    let mut s = seen.get();
                    s.handle_click |= handle.clicked();
                    s.handle_dragged |= handle.dragged_by(PointerButton::Primary);
                    s.handle_drag_stopped |= handle.drag_stopped_by(PointerButton::Primary);
                    s.info_click |= info.clicked();
                    s.info_dragged |= info.dragged_by(PointerButton::Primary);
                    s.opt_click |= opt.clicked();
                    s.play_click |= play.clicked();
                    seen.set(s);
                })
                .textures_delta
                .clear();
            }
            seen.get()
        };
        let press = |pos, pressed| Event::PointerButton { pos, button: PointerButton::Primary, pressed, modifiers: Modifiers::NONE };
        let click_at = |pos| run(vec![vec![], vec![Event::PointerMoved(pos), press(pos, true)], vec![press(pos, false)], vec![]]);
        let drag_from = |pos: egui::Pos2| {
            run(vec![
                vec![],
                vec![Event::PointerMoved(pos), press(pos, true)],
                vec![Event::PointerMoved(pos + vec2(0.0, 16.0))],
                vec![Event::PointerMoved(pos + vec2(0.0, 40.0))],
                vec![press(pos + vec2(0.0, 40.0), false)],
                vec![],
            ])
        };
        // Button upper halves inside the band still click, and only them.
        let s = click_at(pos2(383.0, 60.0));
        assert!(s.play_click && !s.handle_click && !s.info_click && !s.opt_click, "{s:?}");
        let s = click_at(pos2(345.0, 60.0));
        assert!(s.opt_click && !s.handle_click && !s.info_click && !s.play_click, "{s:?}");
        // The info part's upper area inside the band still clicks.
        let s = click_at(pos2(100.0, 60.0));
        assert!(s.info_click && !s.handle_click && !s.play_click, "{s:?}");
        // A click in the band outside the mini player's rects (the strip
        // above the info part, and the gap before the buttons) is the
        // handle's: lyrics closes, the other tabs toggle Half/Full.
        for pos in [pos2(200.0, 50.0), pos2(270.0, 60.0)] {
            let s = click_at(pos);
            assert!(s.handle_click && !s.info_click && !s.play_click && !s.opt_click, "{pos:?} {s:?}");
        }
        // A vertical drag from the band drags the sheet, no click fires.
        let s = drag_from(pos2(200.0, 50.0));
        assert!(s.handle_dragged && s.handle_drag_stopped && !s.handle_click && !s.info_click, "{s:?}");
        // A vertical drag from a click-only button in the band also
        // drags the sheet instead of clicking the button.
        let s = drag_from(pos2(383.0, 60.0));
        assert!(s.handle_dragged && !s.play_click && !s.handle_click, "{s:?}");
        // A vertical drag from the info part is the info part's own
        // sheet drag, not the handle's.
        let s = drag_from(pos2(100.0, 60.0));
        assert!(s.info_dragged && !s.handle_dragged && !s.info_click && !s.handle_click, "{s:?}");
    }

    #[test]
    fn tab_switch_direction_shift_and_repress() {
        use super::NpTab;
        assert_eq!(super::tab_switch_dir(NpTab::Lyrics, NpTab::UpNext), 1.0);
        assert_eq!(super::tab_switch_dir(NpTab::Related, NpTab::Lyrics), -1.0);
        assert_eq!(super::tab_switch_dir(NpTab::Art, NpTab::UpNext), 0.0);
        assert_eq!(super::tab_switch_dir(NpTab::UpNext, NpTab::UpNext), 0.0);
        assert_eq!(super::tab_switch_shift(300.0), 36.0);
        assert_eq!(super::tab_switch_shift(800.0), 48.0);
        let (new_dx, new_a, old_dx, old_a) = super::tab_switch_geom(1.0, 400.0, 0.0);
        assert_eq!((new_dx, new_a, old_dx, old_a), (48.0, 0.0, 0.0, 1.0));
        let (new_dx, new_a, old_dx, old_a) = super::tab_switch_geom(1.0, 400.0, 1.0);
        assert_eq!((new_dx, new_a, old_dx, old_a), (0.0, 1.0, -48.0, 0.0));
        assert!(super::tab_repress_closes(NpTab::Lyrics, NpTab::Lyrics));
        assert!(super::tab_repress_closes(NpTab::Related, NpTab::Related));
        assert!(!super::tab_repress_closes(NpTab::UpNext, NpTab::Related));
        assert!(!super::tab_repress_closes(NpTab::Art, NpTab::Art));
    }

    #[test]
    fn compact_sheet_state_respects_display_drag_pending_and_target() {
        use super::{CompactSheetState, compact_sheet_state_from};
        // Outside Compact Now Playing (or mid-transition), always Closed so wide
        // Escape never touches a hidden sheet or toggles lyrics off.
        assert_eq!(compact_sheet_state_from(false, true, true, true, false, true, 1.0), CompactSheetState::Closed);
        assert_eq!(compact_sheet_state_from(true, false, true, true, false, true, 1.0), CompactSheetState::Closed);
        assert_eq!(compact_sheet_state_from(true, true, false, true, false, true, 1.0), CompactSheetState::Closed);
        // Active drag wins over pending flags and target.
        assert_eq!(compact_sheet_state_from(true, true, true, true, true, false, 0.0), CompactSheetState::Dragging);
        assert_eq!(compact_sheet_state_from(true, true, true, true, false, false, 0.5), CompactSheetState::Dragging);
        // Pending close counts as Closed; pending full-open counts as Open.
        assert_eq!(compact_sheet_state_from(true, true, true, false, true, false, 1.0), CompactSheetState::Closed);
        assert_eq!(compact_sheet_state_from(true, true, true, false, false, true, 0.0), CompactSheetState::Open);
        // Otherwise decided strictly by `target > 0.01`, ignoring in-flight `v`.
        assert_eq!(compact_sheet_state_from(true, true, true, false, false, false, 0.5), CompactSheetState::Open);
        assert_eq!(compact_sheet_state_from(true, true, true, false, false, false, 1.0), CompactSheetState::Open);
        assert_eq!(compact_sheet_state_from(true, true, true, false, false, false, 0.01), CompactSheetState::Closed);
        assert_eq!(compact_sheet_state_from(true, true, true, false, false, false, 0.0), CompactSheetState::Closed);
    }

    #[test]
    fn consumed_escape_still_cancels_active_sheet_drag() {
        use super::{SheetDragFollow, SheetDragWidget, SheetDragged, sheet_drag_follow, sheet_stage_widgets};
        use egui::{Event, Key, Modifiers, PointerButton, RawInput, Rect, Sense, pos2, vec2};
        let ctx = egui::Context::default();
        let handle_id = egui::Id::unique("cmp-drw-sheet").with("sh-handle");
        let handle_r = Rect::from_min_size(pos2(0.0, 200.0), vec2(360.0, 40.0));
        let mut time = 0.0;
        let press = |pos, pressed| Event::PointerButton { pos, button: PointerButton::Primary, pressed, modifiers: Modifiers::NONE };
        let mut run = |events: Vec<Event>, consume_first: bool| -> (Option<egui::Id>, bool) {
            let raw = RawInput {
                screen_rect: Some(Rect::from_min_size(pos2(0.0, 0.0), vec2(360.0, 640.0))),
                time: Some(time),
                predicted_dt: 1.0 / 60.0,
                events,
                ..Default::default()
            };
            time += 1.0 / 60.0;
            let mut dragged = None;
            let mut saw_esc = false;
            let mut out = ctx.run_ui(raw, |ui| {
                if consume_first {
                    super::super::actions::consume_escape(ui.ctx());
                }
                let _ = ui.interact(handle_r, handle_id, Sense::click_and_drag());
                dragged = ui.ctx().dragged_id();
                saw_esc = ui.input(|i| i.key_pressed(Key::Escape));
            });
            out.textures_delta.clear();
            (dragged, saw_esc)
        };
        // Start a real drag on the sheet handle.
        run(vec![], false);
        run(vec![Event::PointerMoved(pos2(180.0, 220.0)), press(pos2(180.0, 220.0), true)], false);
        let (dragged, _) = run(vec![Event::PointerMoved(pos2(180.0, 260.0))], false);
        assert_eq!(dragged, Some(handle_id), "drag must be active before Escape");

        // Press Escape while the pointer is still down; `shortcuts` consumes it
        // before `nowplaying` runs. egui has already cleared `dragged_id` at
        // frame start, so `sheet_drag_follow` still cancels the drag.
        let esc = Event::Key { key: Key::Escape, physical_key: None, pressed: true, repeat: false, modifiers: Modifiers::NONE };
        let (dragged_after, saw_esc_after) = run(vec![esc], true);
        assert!(!saw_esc_after, "Escape must be consumed");
        assert_eq!(dragged_after, None, "egui must have cleared dragged_id before shortcuts ran");
        let classified = match dragged_after {
            None => SheetDragged::None,
            Some(id) if id == handle_id => SheetDragged::Sheet(SheetDragWidget::SheetHandle),
            Some(_) => SheetDragged::Other,
        };
        assert_eq!(
            sheet_drag_follow(classified, sheet_stage_widgets(true, false, false), saw_esc_after),
            SheetDragFollow::Cancelled
        );
    }

    #[test]
    fn sheet_spring_maps_drag_and_snaps_between_peek_half_and_full() {
        let v1 = super::apply_sheet_drag_dy(0.0, -120.0, 790.0, 390.0, 110.0);
        assert!(v1 > 0.1 && v1 < 0.5);
        assert_eq!(super::snap_sheet_stage(0.25, 0.0, 0.0), 0.5);
        assert_eq!(super::snap_sheet_stage(0.5, -300.0, 0.5), 1.0);
        assert_eq!(super::snap_sheet_stage(0.5, 300.0, 0.5), 0.0);
        let mut s = super::SheetSpring { v: 0.0, target: 0.5, ..Default::default() };
        for i in 1..=80 {
            s.step(i as f64 * 0.016, false);
        }
        assert!((s.v - 0.5).abs() < 0.02);
    }

    #[test]
    fn sheet_drag_follow_supplements_only_when_the_start_widget_left_the_stage() {
        use super::{SheetDragFollow, SheetDragWidget, SheetDragged, sheet_drag_follow, sheet_stage_widgets};
        let player = sheet_stage_widgets(false, false, false);
        let drawer = sheet_stage_widgets(true, false, false);
        let drawer_hero = sheet_stage_widgets(true, false, true);
        let lyrics = sheet_stage_widgets(false, true, false);
        // Start widget on screen: its own handler applies the delta, so the
        // supplement must stay out (no double dy).
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::PeekBar), player, false), SheetDragFollow::OwnWidget);
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::MorphArt), drawer, false), SheetDragFollow::OwnWidget);
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::SheetHandle), drawer, false), SheetDragFollow::OwnWidget);
        // Start widget gone after crossing a stage boundary, while egui
        // still reports it as the dragged widget: supplement applies it.
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::PeekBar), drawer, false), SheetDragFollow::Supplement);
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::MorphArt), player, false), SheetDragFollow::Supplement);
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::SheetHandle), player, false), SheetDragFollow::Supplement);
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::PeekBar), lyrics, false), SheetDragFollow::Supplement);
        // The morph artwork is not interacted while the hero flight owns it.
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::MorphArt), drawer_hero, false), SheetDragFollow::Supplement);
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::SheetHandle), drawer_hero, false), SheetDragFollow::OwnWidget);
        // Escape aborts the drag: egui clears the dragged id while the
        // pointer is still down, and the sheet must stop following it.
        assert_eq!(sheet_drag_follow(SheetDragged::None, drawer, false), SheetDragFollow::Cancelled);
        assert_eq!(sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::SheetHandle), drawer, true), SheetDragFollow::Cancelled);
        // Another widget's drag never moves the sheet.
        assert_eq!(sheet_drag_follow(SheetDragged::Other, drawer, false), SheetDragFollow::Ignore);
    }

    #[test]
    fn sheet_drag_keeps_following_across_the_stage_boundary_in_both_directions() {
        use super::{SheetDragFollow, SheetDragWidget, SheetDragged, sheet_drag_follow, sheet_stage_widgets};
        // One frame of a drag, mirroring the real wiring: the start
        // widget's handler applies dy while it is on screen, the supplement
        // applies it while it is not, and nothing else applies it. Returns
        // how many times dy was applied (must be exactly once per frame).
        let frame = |v: f32, start: SheetDragWidget, dy: f32| -> (f32, usize) {
            let widgets = sheet_stage_widgets(v > 0.02, false, false);
            match sheet_drag_follow(SheetDragged::Sheet(start), widgets, false) {
                SheetDragFollow::OwnWidget | SheetDragFollow::Supplement => {
                    (super::apply_sheet_drag_dy(v, dy, 790.0, 390.0, 110.0), 1)
                }
                SheetDragFollow::Cancelled | SheetDragFollow::Ignore => (v, 0),
            }
        };
        // Peek bar dragged up: own handler until v crosses into the drawer
        // stage (peek bar leaves the screen), supplement after that, all
        // the way to Half without freezing at the boundary.
        let (mut v, mut applied, mut supplemented) = (0.0_f32, 0_usize, false);
        for _ in 0..40 {
            if sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::PeekBar), sheet_stage_widgets(v > 0.02, false, false), false)
                == SheetDragFollow::Supplement
            {
                supplemented = true;
            }
            let (next, n) = frame(v, SheetDragWidget::PeekBar, -20.0);
            assert!(next >= v, "upward drag froze or reversed at v={v}");
            v = next;
            applied += n;
            if v >= 0.5 {
                break;
            }
        }
        assert!(v >= 0.5, "peek drag never reached Half: v={v}");
        assert!(supplemented, "boundary crossing never handed over to the supplement");
        assert!(applied > 0);
        // Sheet handle dragged down from Half: own handler in the drawer
        // stage, supplement once v falls back into the player stage, all
        // the way to Peek.
        let (mut v, mut supplemented) = (0.5_f32, false);
        for _ in 0..40 {
            if sheet_drag_follow(SheetDragged::Sheet(SheetDragWidget::SheetHandle), sheet_stage_widgets(v > 0.02, false, false), false)
                == SheetDragFollow::Supplement
            {
                supplemented = true;
            }
            let (next, n) = frame(v, SheetDragWidget::SheetHandle, 15.0);
            assert_eq!(n, 1, "dy applied {n} times in one frame at v={v}");
            assert!(next <= v, "downward drag froze or reversed at v={v}");
            v = next;
            if v <= 0.0 {
                break;
            }
        }
        assert!(v <= 0.0, "handle drag never reached Peek: v={v}");
        assert!(supplemented, "boundary crossing never handed over to the supplement");
    }

    #[test]
    fn desktop_np_left_width_keeps_at_least_seven_sixteenths_on_wide_screens() {
        for &w in &[1024.0_f32, 1280.0, 1440.0, 1920.0, 2560.0] {
            let lw = super::desktop_np_left_width(w);
            let frac = lw / w;
            assert!(
                (7.0 / 16.0 - 1e-4..=0.5 + 1e-4).contains(&frac),
                "at width {w}: left_w={lw} (frac={frac:.4}) must stay in [7/16, 1/2]"
            );
        }
    }
}
