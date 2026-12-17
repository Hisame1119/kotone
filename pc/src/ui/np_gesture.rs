//! Mouse left-drag and touch gestures for Now Playing:
//! - Swipe down on the drag handle / player pane / artwork to dismiss Now Playing
//!   with continuous mobile-style reverse-hero progress (`dismiss_progress`).
//! - Horizontal PageView-style carousel drag on the artwork showing adjacent track covers
//!   side-by-side, using windowed velocity so slowly dragging out and returning to center
//!   never falsely skips or rewinds.
//!
//! Kept separate from [`super::bar_swipe`] so touch-only bar behavior and tests stay untouched.

use egui::{Id, Pos2, Rect, Vec2};

use super::Repeat;
use crate::theme;

/// Movement beyond this (points) locks an artwork press into a swipe instead of a play/pause click.
pub const LOCK_PX: f32 = 8.0;
/// Downward swipe distance (points) that closes Now Playing on release.
pub const CLOSE_DISTANCE: f32 = 80.0;
/// Downward swipe velocity (points/sec) that closes Now Playing on release.
pub const CLOSE_VELOCITY: f32 = 360.0;
/// Visual damping while dragging downward.
pub const CLOSE_DAMPING: f32 = 0.65;

/// Horizontal carousel commit rules (PageView physics):
/// Must cross `CAROUSEL_FRAC * page_stride` (capped at `CAROUSEL_MAX_DIST`), OR be a genuine
/// flick (`|vel| >= CAROUSEL_FLICK_VEL`) while still past `CAROUSEL_FLICK_MIN_DX` in the
/// same direction — returning near center never commits.
pub const CAROUSEL_FRAC: f32 = 0.35;
pub const CAROUSEL_MAX_DIST: f32 = 115.0;
pub const CAROUSEL_FLICK_VEL: f32 = 420.0;
pub const CAROUSEL_FLICK_MIN_DX: f32 = 28.0;
pub const CAROUSEL_COMMIT_SECS: f64 = 0.21;
pub const TRACK_RESISTANCE: f32 = 0.30;
pub const TRACK_FADE_DISTANCE: f32 = 120.0;

/// Rolling velocity window (seconds) so paused fingers / slow return to center decay to 0.
const VEL_WINDOW_SECS: f64 = 0.09;
const VEL_STALE_SECS: f64 = 0.075;

/// Mobile `AppMotion.sheetSpring` parameters.
const SPRING_MASS: f32 = 0.8;
const SPRING_STIFFNESS: f32 = 260.0;
const SPRING_DAMPING: f32 = 26.0;
const SPRING_STOP_POS: f32 = 0.5;
const SPRING_STOP_VEL: f32 = 5.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrackDir {
    Next,
    Previous,
}

#[derive(Clone, Copy)]
pub struct TrackAvailability {
    pub guest: bool,
    pub repeat: Repeat,
    pub position_secs: f64,
    pub has_next: bool,
    pub has_prev: bool,
    pub non_hidden_count: usize,
}

impl TrackAvailability {
    pub fn from_app(app: &super::App) -> Self {
        let non_hidden_count = app.queue.entries.iter().filter(|t| !app.hidden_tracks.contains(&t.track.id)).count();
        let has_next = app.queue.index.is_some_and(|idx| app.queue.entries[idx + 1..].iter().any(|t| !app.hidden_tracks.contains(&t.track.id)));
        let has_prev = app.queue.index.is_some_and(|idx| app.queue.entries[..idx].iter().any(|t| !app.hidden_tracks.contains(&t.track.id)));
        Self {
            guest: app.jam.guest(),
            repeat: app.queue.repeat,
            position_secs: app.audio.status.position().as_secs_f64(),
            has_next,
            has_prev,
            non_hidden_count,
        }
    }
}

/// Find the adjacent track (`Next` or `Previous`) in the queue for carousel artwork preview,
/// respecting hidden tracks and `Repeat::All` wraparound.
pub fn adjacent_track(app: &super::App, dir: TrackDir) -> Option<crate::model::Track> {
    if app.jam.guest() {
        return None;
    }
    let idx = app.queue.index?;
    let entries = &app.queue.entries;
    let visible = |e: &super::queue::Entry| !app.hidden_tracks.contains(&e.track.id);
    match dir {
        TrackDir::Next => {
            if let Some(e) = entries.get(idx + 1..)?.iter().find(|e| visible(e)) {
                return Some(e.track.clone());
            }
            if app.queue.repeat == Repeat::All {
                return entries[..idx].iter().find(|e| visible(e)).map(|e| e.track.clone());
            }
            None
        }
        TrackDir::Previous => {
            if app.audio.status.position().as_secs_f64() > 3.0 {
                return None;
            }
            if let Some(e) = entries[..idx].iter().rev().find(|e| visible(e)) {
                return Some(e.track.clone());
            }
            if app.queue.repeat == Repeat::All {
                return entries.get(idx + 1..)?.iter().rev().find(|e| visible(e)).map(|e| e.track.clone());
            }
            None
        }
    }
}

/// Whether triggering `dir` will actually switch to another track (`Repeat::One` still advances
/// on manual next/prev per `queue.rs`, while `prev()` past 3s rewinds the current track).
pub fn will_change_track(avail: TrackAvailability, dir: TrackDir) -> bool {
    if avail.guest {
        return false;
    }
    match dir {
        TrackDir::Next => match avail.repeat {
            Repeat::All => avail.non_hidden_count >= 2,
            Repeat::Off | Repeat::One => avail.has_next,
        },
        TrackDir::Previous => {
            if avail.position_secs > 3.0 {
                return false;
            }
            match avail.repeat {
                Repeat::All => avail.non_hidden_count >= 2,
                Repeat::Off | Repeat::One => avail.has_prev,
            }
        }
    }
}

/// Opacity curve matching mobile `TrackSwipeShift`: `(1.0 - (|dx| / 120) * 0.65).clamp(0.35, 1.0)`.
pub fn track_fade(dx: f32) -> f32 {
    (1.0 - (dx.abs() / TRACK_FADE_DISTANCE) * 0.65).clamp(0.35, 1.0)
}

/// Apply resistance past `page_stride` or when no adjacent track can be switched to.
pub fn apply_carousel_resistance(dx: f32, page_stride: f32, can_change: bool) -> f32 {
    let limit = page_stride.max(120.0);
    if !can_change {
        return (dx * TRACK_RESISTANCE).clamp(-limit * 0.28, limit * 0.28);
    }
    if dx.abs() <= limit {
        dx
    } else {
        dx.signum() * (limit + (dx.abs() - limit) * TRACK_RESISTANCE)
    }
}

/// Fixed-substep damped harmonic oscillator matching `AppMotion.sheetSpring`.
pub fn step_spring(pos: &mut f32, vel: &mut f32, dt: f32) -> bool {
    let total = dt.clamp(0.0, 0.05);
    if total <= 0.0 {
        return pos.abs() >= SPRING_STOP_POS || vel.abs() >= SPRING_STOP_VEL;
    }
    let sub_dt = 1.0 / 240.0;
    let steps = (total / sub_dt).ceil().max(1.0) as usize;
    let h = total / steps as f32;
    for _ in 0..steps {
        let acc = (-SPRING_STIFFNESS * *pos - SPRING_DAMPING * *vel) / SPRING_MASS;
        *vel += acc * h;
        *pos += *vel * h;
    }
    if pos.abs() < SPRING_STOP_POS && vel.abs() < SPRING_STOP_VEL {
        *pos = 0.0;
        *vel = 0.0;
        false
    } else {
        true
    }
}

/// Rolling sample buffer for accurate release velocity (decays cleanly to 0 when held still).
#[derive(Clone, Debug, Default)]
struct VelTracker {
    samples: Vec<(f64, Pos2)>,
}

impl VelTracker {
    fn reset(&mut self, t: f64, pos: Pos2) {
        self.samples.clear();
        self.samples.push((t, pos));
    }

    fn push(&mut self, t: f64, pos: Pos2) {
        if self.samples.last().is_some_and(|&(lt, lp)| (t - lt).abs() < 1e-6 && lp == pos) {
            return;
        }
        self.samples.push((t, pos));
        let cutoff = t - VEL_WINDOW_SECS;
        while self.samples.len() > 2 && self.samples[0].0 < cutoff {
            self.samples.remove(0);
        }
        if self.samples.len() > 12 {
            let drain = self.samples.len() - 12;
            self.samples.drain(0..drain);
        }
    }

    fn velocity(&self, now: f64) -> Vec2 {
        let Some(&(last_t, last_pos)) = self.samples.last() else {
            return Vec2::ZERO;
        };
        if now - last_t > VEL_STALE_SECS {
            return Vec2::ZERO;
        }
        let cutoff = now - VEL_WINDOW_SECS;
        let first = self.samples.iter().find(|&&(t, _)| t >= cutoff).copied().unwrap_or(self.samples[0]);
        let dt = (last_t - first.0) as f32;
        if dt <= 0.004 {
            return Vec2::ZERO;
        }
        (last_pos - first.1) / dt
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct GestureOutput {
    pub sheet_offset_y: f32,
    pub dismiss_progress: f32,
    pub art_offset_x: f32,
    pub art_alpha: f32,
    pub dragging: bool,
    pub animating: bool,
    pub close_now_playing: bool,
    pub handle_clicked: bool,
    pub trigger_track: Option<TrackDir>,
    pub art_clicked: bool,
    pub open_drawer_up: bool,
}

#[derive(Clone, Debug, Default)]
enum Phase {
    #[default]
    Idle,
    Pending {
        origin: Pos2,
        on_art: bool,
        on_handle: bool,
        max_travel: f32,
        allow_up_drawer: bool,
        vel: VelTracker,
    },
    VerticalClose {
        origin_y: f32,
        raw_dy: f32,
        vel: VelTracker,
    },
    VerticalSpring {
        raw_dy: f32,
        vel_y: f32,
        last_t: f64,
    },
    HorizontalTrack {
        origin_x: f32,
        dx: f32,
        raw_dx: f32,
        page_stride: f32,
        vel: VelTracker,
    },
    CarouselCommit {
        dir: TrackDir,
        start_dx: f32,
        target_dx: f32,
        start_t: f64,
    },
    TrackSpring {
        dx: f32,
        vel_x: f32,
        last_t: f64,
    },
}

#[derive(Clone, Debug, Default)]
pub struct NpGesture {
    phase: Phase,
    last_screen_h: f32,
}

#[derive(Clone, Copy)]
pub struct FrameInput {
    pub now: f64,
    pub anim_off: bool,
    pub pointer_pos: Option<Pos2>,
    pub primary_pressed: bool,
    pub primary_down: bool,
    pub primary_released: bool,
    pub cancelled: bool,
    pub can_start_close: bool,
    pub on_art: bool,
    pub on_handle: bool,
    pub allow_up_drawer: bool,
    pub page_stride: f32,
    pub screen_h: f32,
    pub avail: TrackAvailability,
}

fn dismiss_from_dy(raw_dy: f32, screen_h: f32) -> f32 {
    (raw_dy.max(0.0) * 0.72 / screen_h.max(360.0)).clamp(0.0, 1.0)
}

/// Decide carousel commit direction on release: strictly requires either distance past
/// threshold OR fast flick in the same direction while still clearly away from center.
fn decide_carousel_dir(raw_dx: f32, vel_x: f32, page_stride: f32) -> Option<TrackDir> {
    let dist_thresh = (page_stride * CAROUSEL_FRAC).clamp(48.0, CAROUSEL_MAX_DIST);
    if raw_dx <= -dist_thresh || (vel_x <= -CAROUSEL_FLICK_VEL && raw_dx <= -CAROUSEL_FLICK_MIN_DX) {
        Some(TrackDir::Next)
    } else if raw_dx >= dist_thresh || (vel_x >= CAROUSEL_FLICK_VEL && raw_dx >= CAROUSEL_FLICK_MIN_DX) {
        Some(TrackDir::Previous)
    } else {
        None
    }
}

impl NpGesture {
    /// Advance the gesture state machine by one frame.
    pub fn step(&mut self, inp: FrameInput) -> GestureOutput {
        let mut out = GestureOutput { art_alpha: 1.0, ..Default::default() };
        let screen_h = inp.screen_h.max(360.0);
        self.last_screen_h = screen_h;
        let page_stride = inp.page_stride.max(160.0);

        if inp.cancelled && matches!(self.phase, Phase::Pending { .. } | Phase::VerticalClose { .. } | Phase::HorizontalTrack { .. }) {
            self.phase = Phase::Idle;
            return out;
        }

        // Start a new potential gesture when idle or interrupting a settle spring.
        if inp.primary_pressed
            && let Some(pos) = inp.pointer_pos
            && (inp.can_start_close || inp.on_art || inp.on_handle)
            && !matches!(self.phase, Phase::CarouselCommit { .. })
        {
            let mut vel = VelTracker::default();
            vel.reset(inp.now, pos);
            self.phase = Phase::Pending {
                origin: pos,
                on_art: inp.on_art,
                on_handle: inp.on_handle,
                max_travel: 0.0,
                allow_up_drawer: inp.allow_up_drawer,
                vel,
            };
            return out;
        }

        match self.phase.clone() {
            Phase::Idle => {}
            Phase::Pending { origin, on_art, on_handle, mut max_travel, allow_up_drawer, mut vel } => {
                if let Some(pos) = inp.pointer_pos {
                    max_travel = max_travel.max((pos - origin).length());
                }
                if inp.primary_released || !inp.primary_down {
                    self.phase = Phase::Idle;
                    if on_handle && max_travel < 6.0 {
                        out.handle_clicked = true;
                        out.close_now_playing = true;
                    } else if on_art && max_travel < LOCK_PX {
                        out.art_clicked = true;
                    }
                } else if let Some(pos) = inp.pointer_pos {
                    vel.push(inp.now, pos);
                    let delta = pos - origin;
                    if delta.length() >= LOCK_PX {
                        if on_art && delta.x.abs() >= delta.y.abs() {
                            let dir = if delta.x < 0.0 { TrackDir::Next } else { TrackDir::Previous };
                            let dx = apply_carousel_resistance(delta.x, page_stride, will_change_track(inp.avail, dir));
                            self.phase = Phase::HorizontalTrack { origin_x: origin.x, dx, raw_dx: delta.x, page_stride, vel };
                            out.art_offset_x = dx;
                            out.art_alpha = track_fade(dx);
                            out.dragging = true;
                        } else if delta.y > 0.0 && delta.y > delta.x.abs() && (inp.can_start_close || on_art) {
                            let raw_dy = delta.y.max(0.0);
                            self.phase = Phase::VerticalClose { origin_y: origin.y, raw_dy, vel };
                            out.sheet_offset_y = raw_dy * CLOSE_DAMPING;
                            out.dismiss_progress = dismiss_from_dy(raw_dy, screen_h);
                            out.dragging = true;
                        } else if delta.y < -LOCK_PX && (-delta.y) > delta.x.abs() && allow_up_drawer {
                            self.phase = Phase::Idle;
                            out.open_drawer_up = true;
                        } else {
                            self.phase = Phase::Idle;
                        }
                    } else {
                        self.phase = Phase::Pending { origin, on_art, on_handle, max_travel, allow_up_drawer, vel };
                    }
                }
            }
            Phase::VerticalClose { origin_y, mut raw_dy, mut vel } => {
                if let Some(pos) = inp.pointer_pos {
                    vel.push(inp.now, pos);
                    raw_dy = (pos.y - origin_y).max(0.0);
                    if inp.primary_down && !inp.primary_released {
                        self.phase = Phase::VerticalClose { origin_y, raw_dy, vel };
                        out.sheet_offset_y = raw_dy * CLOSE_DAMPING;
                        out.dismiss_progress = dismiss_from_dy(raw_dy, screen_h);
                        out.dragging = true;
                        return out;
                    }
                }
                let vel_y = vel.velocity(inp.now).y;
                let dismiss = dismiss_from_dy(raw_dy, screen_h);
                if raw_dy >= CLOSE_DISTANCE || dismiss >= 0.22 || (vel_y >= CLOSE_VELOCITY && raw_dy >= 24.0) {
                    self.phase = Phase::Idle;
                    out.dismiss_progress = dismiss;
                    out.close_now_playing = true;
                } else if inp.anim_off || raw_dy < SPRING_STOP_POS {
                    self.phase = Phase::Idle;
                } else {
                    self.phase = Phase::VerticalSpring { raw_dy, vel_y, last_t: inp.now };
                    out.sheet_offset_y = raw_dy * CLOSE_DAMPING;
                    out.dismiss_progress = dismiss;
                    out.animating = true;
                }
            }
            Phase::VerticalSpring { mut raw_dy, mut vel_y, last_t } => {
                if inp.anim_off {
                    self.phase = Phase::Idle;
                } else {
                    let dt = (inp.now - last_t) as f32;
                    let alive = step_spring(&mut raw_dy, &mut vel_y, dt);
                    raw_dy = raw_dy.max(0.0);
                    if alive && raw_dy >= SPRING_STOP_POS {
                        self.phase = Phase::VerticalSpring { raw_dy, vel_y, last_t: inp.now };
                        out.sheet_offset_y = raw_dy * CLOSE_DAMPING;
                        out.dismiss_progress = dismiss_from_dy(raw_dy, screen_h);
                        out.animating = true;
                    } else {
                        self.phase = Phase::Idle;
                    }
                }
            }
            Phase::HorizontalTrack { origin_x, mut dx, mut raw_dx, page_stride, mut vel } => {
                if let Some(pos) = inp.pointer_pos {
                    vel.push(inp.now, pos);
                    raw_dx = pos.x - origin_x;
                    let dir = if raw_dx < 0.0 { TrackDir::Next } else { TrackDir::Previous };
                    dx = apply_carousel_resistance(raw_dx, page_stride, will_change_track(inp.avail, dir));
                    if inp.primary_down && !inp.primary_released {
                        self.phase = Phase::HorizontalTrack { origin_x, dx, raw_dx, page_stride, vel };
                        out.art_offset_x = dx;
                        out.art_alpha = track_fade(dx);
                        out.dragging = true;
                        return out;
                    }
                }
                let vel_x = vel.velocity(inp.now).x;
                if let Some(dir) = decide_carousel_dir(raw_dx, vel_x, page_stride) {
                    if will_change_track(inp.avail, dir) {
                        if inp.anim_off {
                            self.phase = Phase::Idle;
                            out.trigger_track = Some(dir);
                        } else {
                            let target_dx = if dir == TrackDir::Next { -page_stride } else { page_stride };
                            self.phase = Phase::CarouselCommit { dir, start_dx: dx, target_dx, start_t: inp.now };
                            out.art_offset_x = dx;
                            out.art_alpha = track_fade(dx);
                            out.animating = true;
                        }
                    } else {
                        // Past strict threshold on previous > 3s rewinds to 0s, then springs back.
                        if dir == TrackDir::Previous && !inp.avail.guest && inp.avail.position_secs > 3.0 {
                            out.trigger_track = Some(TrackDir::Previous);
                        }
                        if inp.anim_off || dx.abs() < SPRING_STOP_POS {
                            self.phase = Phase::Idle;
                        } else {
                            self.phase = Phase::TrackSpring { dx, vel_x: vel_x * TRACK_RESISTANCE, last_t: inp.now };
                            out.art_offset_x = dx;
                            out.art_alpha = track_fade(dx);
                            out.animating = true;
                        }
                    }
                } else if inp.anim_off || dx.abs() < SPRING_STOP_POS {
                    self.phase = Phase::Idle;
                } else {
                    self.phase = Phase::TrackSpring { dx, vel_x, last_t: inp.now };
                    out.art_offset_x = dx;
                    out.art_alpha = track_fade(dx);
                    out.animating = true;
                }
            }
            Phase::CarouselCommit { dir, start_dx, target_dx, start_t } => {
                let dur = CAROUSEL_COMMIT_SECS * f64::from(theme::speed());
                let p = if inp.anim_off || dur <= 0.0 { 1.0 } else { ((inp.now - start_t) / dur).clamp(0.0, 1.0) as f32 };
                let cur = egui::lerp(start_dx..=target_dx, theme::ease_out(p));
                if p >= 1.0 {
                    // The incoming adjacent track is now centered at 0.0 -> swap track seamlessly.
                    self.phase = Phase::Idle;
                    out.trigger_track = Some(dir);
                    out.art_offset_x = 0.0;
                    out.art_alpha = 1.0;
                } else {
                    out.art_offset_x = cur;
                    out.art_alpha = track_fade(cur);
                    out.animating = true;
                }
            }
            Phase::TrackSpring { mut dx, mut vel_x, last_t } => {
                if inp.anim_off {
                    self.phase = Phase::Idle;
                } else {
                    let dt = (inp.now - last_t) as f32;
                    let alive = step_spring(&mut dx, &mut vel_x, dt);
                    if alive {
                        self.phase = Phase::TrackSpring { dx, vel_x, last_t: inp.now };
                        out.art_offset_x = dx;
                        out.art_alpha = track_fade(dx);
                        out.animating = true;
                    } else {
                        self.phase = Phase::Idle;
                    }
                }
            }
        }
        out
    }
}

/// Geometry passed into `poll` for priority-based drag conflict exclusion.
pub struct GestureZones {
    pub sheet_rect: Rect,
    pub art_rect: Rect,
    pub handle_rect: Rect,
    pub fullscreen: bool,
    pub allow_up_drawer: bool,
    pub excluded: Vec<Rect>,
    pub sheet_id: Id,
    pub cover_id: Option<Id>,
}

fn state_id() -> Id {
    Id::unique("np-gesture-state")
}

/// Current dismiss progress (`0.0` = open, `1.0` = fully dismissed) from an active vertical drag.
pub fn dismiss_progress(ctx: &egui::Context, screen_h: f32) -> f32 {
    let g = ctx.data(|d| d.get_temp::<NpGesture>(state_id())).unwrap_or_default();
    match g.phase {
        Phase::VerticalClose { raw_dy, .. } | Phase::VerticalSpring { raw_dy, .. } => dismiss_from_dy(raw_dy, screen_h),
        _ => 0.0,
    }
}

/// Read the latest rendered offsets `(dismiss_progress, art_offset_x, art_alpha)` before drawing Now Playing.
pub fn current_offsets(ctx: &egui::Context, screen_h: f32) -> (f32, f32, f32) {
    let g = ctx.data(|d| d.get_temp::<NpGesture>(state_id())).unwrap_or_default();
    match g.phase {
        Phase::VerticalClose { raw_dy, .. } | Phase::VerticalSpring { raw_dy, .. } => (dismiss_from_dy(raw_dy, screen_h), 0.0, 1.0),
        Phase::HorizontalTrack { dx, .. } | Phase::TrackSpring { dx, .. } => (0.0, dx, track_fade(dx)),
        Phase::CarouselCommit { start_dx, target_dx, start_t, .. } => {
            let now = ctx.input(|i| i.time);
            let dur = CAROUSEL_COMMIT_SECS * f64::from(theme::speed());
            let p = if theme::anim_off() || dur <= 0.0 { 1.0 } else { ((now - start_t) / dur).clamp(0.0, 1.0) as f32 };
            let cur = egui::lerp(start_dx..=target_dx, theme::ease_out(p));
            (0.0, cur, track_fade(cur))
        }
        _ => (0.0, 0.0, 1.0),
    }
}

/// Reset any in-flight gesture (e.g. while Now Playing is closed or animating open).
pub fn reset(ctx: &egui::Context) {
    ctx.data_mut(|d| d.remove_temp::<NpGesture>(state_id()));
}

/// Unified check for whether an egui popup or a mobile bottom sheet is open,
/// used to suppress Now Playing gestures and idle fade-out.
pub fn modal_or_popup_open(ctx: &egui::Context) -> bool {
    egui::Popup::is_any_open(ctx)
        || ctx.data(|d| d.get_temp::<bool>(Id::unique("mobile-sheet-open")).unwrap_or(false))
}

/// Whether the user is actively dragging Now Playing downward to dismiss it.
pub fn is_dragging_close(ctx: &egui::Context) -> bool {
    let g = ctx.data(|d| d.get_temp::<NpGesture>(state_id())).unwrap_or_default();
    matches!(g.phase, Phase::VerticalClose { .. } | Phase::VerticalSpring { .. })
}

fn classify_pointer(pos: Option<Pos2>, zones: &GestureZones, popup_open: bool) -> (bool, bool, bool) {
    let in_excluded = pos.is_some_and(|p| zones.excluded.iter().any(|r| r.contains(p)));
    let on_handle = !popup_open && !in_excluded && pos.is_some_and(|p| zones.handle_rect.contains(p));
    let in_titlebar = !on_handle && !zones.fullscreen && pos.is_some_and(|p| p.y < zones.sheet_rect.top() + super::titlebar::HEIGHT);
    let on_art = !popup_open && !in_titlebar && !in_excluded && pos.is_some_and(|p| zones.art_rect.contains(p));
    let can_start_close = on_handle || (!popup_open && !in_titlebar && !in_excluded && pos.is_some_and(|p| zones.sheet_rect.contains(p)));
    (on_art, on_handle, can_start_close)
}

/// Poll mouse/touch input on Now Playing, advance the state machine, and dispatch close / track changes.
pub fn poll(app: &mut super::App, ctx: &egui::Context, now: f64, zones: &GestureZones) -> GestureOutput {
    let popup_open = modal_or_popup_open(ctx);
    let dragged_other = ctx.dragged_id().is_some_and(|id| id != zones.sheet_id && Some(id) != zones.cover_id);
    let (pos, pressed, down, released) = ctx.input(|i| {
        (i.pointer.latest_pos(), i.pointer.primary_pressed(), i.pointer.primary_down(), i.pointer.primary_released())
    });
    let (on_art, on_handle, can_start_close) = classify_pointer(pos, zones, popup_open);
    if on_handle && !down {
        ctx.set_cursor_icon(egui::CursorIcon::PointingHand);
    }
    let cancelled = popup_open || dragged_other || ctx.egui_wants_keyboard_input();
    let page_stride = if zones.art_rect.is_positive() { zones.art_rect.width() + 24.0 } else { 320.0 };

    let inp = FrameInput {
        now,
        anim_off: theme::anim_off(),
        pointer_pos: pos,
        primary_pressed: pressed,
        primary_down: down,
        primary_released: released,
        cancelled,
        can_start_close,
        on_art,
        on_handle,
        allow_up_drawer: zones.allow_up_drawer,
        page_stride,
        screen_h: zones.sheet_rect.height().max(360.0),
        avail: TrackAvailability::from_app(app),
    };

    let mut state = ctx.data(|d| d.get_temp::<NpGesture>(state_id())).unwrap_or_default();
    let out = state.step(inp);
    ctx.data_mut(|d| d.insert_temp(state_id(), state));

    if out.animating || out.dragging {
        ctx.request_repaint_after(std::time::Duration::from_millis(16));
    }
    if out.close_now_playing {
        // Hand off the dragged progress into `NpTransitionState` so closing continues seamlessly
        // from where the user released instead of jumping back to 1.0.
        let remain = (1.0 - out.dismiss_progress).clamp(0.0, 1.0);
        super::nowplaying::handoff_transition(ctx, remain, 0.0, now);
        app.actions.push(super::Action::OpenNowPlaying(false));
    }
    match out.trigger_track {
        Some(TrackDir::Next) => app.next(),
        Some(TrackDir::Previous) => app.prev(),
        None => {}
    }
    out
}

#[cfg(test)]
mod tests {
    use egui::pos2;

    use super::*;

    fn avail(repeat: Repeat, pos: f64, has_next: bool, has_prev: bool, count: usize) -> TrackAvailability {
        TrackAvailability { guest: false, repeat, position_secs: pos, has_next, has_prev, non_hidden_count: count }
    }

    fn base_input(now: f64, a: TrackAvailability) -> FrameInput {
        FrameInput {
            now,
            anim_off: false,
            pointer_pos: None,
            primary_pressed: false,
            primary_down: false,
            primary_released: false,
            cancelled: false,
            can_start_close: true,
            on_art: false,
            on_handle: false,
            allow_up_drawer: false,
            page_stride: 300.0,
            screen_h: 800.0,
            avail: a,
        }
    }

    #[test]
    fn slow_drag_out_and_return_to_center_never_skips_or_rewinds() {
        let mut g = NpGesture::default();
        // Even with position > 3s and both prev/next available, returning to center must NEVER trigger!
        for pos_secs in [1.0, 15.0] {
            let a = avail(Repeat::Off, pos_secs, true, true, 5);
            // Drag left 80pt slowly, then drag back right to center (0pt), then release.
            g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_pressed: true, primary_down: true, on_art: true, ..base_input(0.0, a) });
            g.step(FrameInput { pointer_pos: Some(pos2(160.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.15, a) });
            g.step(FrameInput { pointer_pos: Some(pos2(120.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.30, a) });
            g.step(FrameInput { pointer_pos: Some(pos2(165.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.42, a) });
            g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.50, a) });
            let rel = g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_released: true, on_art: true, ..base_input(0.52, a) });
            assert_eq!(rel.trigger_track, None, "returning from left to center must not skip/rewind (pos={pos_secs})");

            // Drag right 80pt slowly, then return left to center, then release.
            g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_pressed: true, primary_down: true, on_art: true, ..base_input(1.0, a) });
            g.step(FrameInput { pointer_pos: Some(pos2(280.0, 200.0)), primary_down: true, on_art: true, ..base_input(1.3, a) });
            g.step(FrameInput { pointer_pos: Some(pos2(235.0, 200.0)), primary_down: true, on_art: true, ..base_input(1.42, a) });
            g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_down: true, on_art: true, ..base_input(1.50, a) });
            let rel = g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_released: true, on_art: true, ..base_input(1.52, a) });
            assert_eq!(rel.trigger_track, None, "returning from right to center must not skip/rewind (pos={pos_secs})");
        }
    }

    #[test]
    fn horizontal_carousel_commits_to_page_stride_then_switches_track() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, true, true, 3);
        g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_pressed: true, primary_down: true, on_art: true, ..base_input(0.0, a) });
        let drag = g.step(FrameInput { pointer_pos: Some(pos2(80.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.15, a) });
        assert!(drag.dragging && (drag.art_offset_x + 120.0).abs() < 0.5);
        // Release past 35% of 300pt (=105pt) -> starts carousel commit animation to -300pt.
        let rel = g.step(FrameInput { pointer_pos: Some(pos2(80.0, 200.0)), primary_released: true, on_art: true, ..base_input(0.20, a) });
        assert!(rel.animating && rel.trigger_track.is_none());
        // After commit duration -> triggers Next and resets cleanly to 0.0.
        let done = g.step(base_input(0.45, a));
        assert_eq!(done.trigger_track, Some(TrackDir::Next));
        assert!(!done.animating && done.art_offset_x == 0.0);
    }

    #[test]
    fn handle_accepts_close_swipe_even_near_top() {
        let handle = Rect::from_min_size(pos2(150.0, 36.0), egui::vec2(100.0, 22.0));
        let zones = GestureZones {
            sheet_rect: Rect::from_min_size(Pos2::ZERO, egui::vec2(400.0, 700.0)),
            art_rect: Rect::from_min_size(pos2(50.0, 100.0), egui::vec2(260.0, 260.0)),
            handle_rect: handle,
            fullscreen: false,
            allow_up_drawer: false,
            excluded: Vec::new(),
            sheet_id: egui::Id::unique("s"),
            cover_id: None,
        };
        assert_eq!(classify_pointer(Some(pos2(200.0, 44.0)), &zones, false), (false, true, true));
    }

    #[test]
    fn handle_click_closes_now_playing_without_drag() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, true, true, 3);
        g.step(FrameInput { pointer_pos: Some(pos2(200.0, 28.0)), primary_pressed: true, primary_down: true, on_handle: true, ..base_input(0.0, a) });
        let out = g.step(FrameInput { pointer_pos: Some(pos2(201.0, 29.0)), primary_released: true, on_handle: true, ..base_input(0.08, a) });
        assert!(out.handle_clicked && out.close_now_playing);
    }

    #[test]
    fn vertical_swipe_reports_continuous_dismiss_progress_and_closes() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, true, true, 3);
        g.step(FrameInput { pointer_pos: Some(pos2(100.0, 100.0)), primary_pressed: true, primary_down: true, ..base_input(0.0, a) });
        let mid = g.step(FrameInput { pointer_pos: Some(pos2(100.0, 220.0)), primary_down: true, ..base_input(0.2, a) });
        assert!(mid.dragging && mid.dismiss_progress > 0.1);
        let end = g.step(FrameInput { pointer_pos: Some(pos2(100.0, 220.0)), primary_released: true, ..base_input(0.25, a) });
        assert!(end.close_now_playing && end.dismiss_progress > 0.1);
    }
}
