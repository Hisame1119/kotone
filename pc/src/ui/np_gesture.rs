//! Mouse left-drag and touch gestures for Now Playing:
//! - Swipe down on the player pane / artwork / handle to close Now Playing.
//! - Horizontal drag on the artwork to skip tracks with mobile `HorizontalTrackSwipe`
//!   physics (distance/velocity threshold, edge resistance, opacity fade, 130ms out + 240ms in,
//!   and `sheetSpring` bounce-back).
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
/// Visual damping while dragging downward to close.
pub const CLOSE_DAMPING: f32 = 0.65;

/// Mobile `HorizontalTrackSwipe` constants (`horizontal_track_swipe.dart` / `ui_motion.dart`).
pub const TRACK_DISTANCE_THRESHOLD: f32 = 36.0;
pub const TRACK_VELOCITY_THRESHOLD: f32 = 240.0;
pub const TRACK_TRAVEL: f32 = 72.0;
pub const TRACK_RESISTANCE: f32 = 0.35;
pub const TRACK_FADE_DISTANCE: f32 = 120.0;
pub const TRACK_OUT_SECS: f64 = 0.13;
pub const TRACK_IN_SECS: f64 = 0.24;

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

/// Apply resistance past `TRACK_TRAVEL` or when no adjacent track can be switched to.
pub fn apply_track_resistance(dx: f32, can_change: bool) -> f32 {
    if !can_change {
        return (dx * TRACK_RESISTANCE).clamp(-TRACK_TRAVEL * 0.6, TRACK_TRAVEL * 0.6);
    }
    if dx.abs() <= TRACK_TRAVEL {
        dx
    } else {
        dx.signum() * (TRACK_TRAVEL + (dx.abs() - TRACK_TRAVEL) * TRACK_RESISTANCE)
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

#[derive(Clone, Copy, Debug, Default)]
pub struct GestureOutput {
    pub sheet_offset_y: f32,
    pub art_offset_x: f32,
    pub art_alpha: f32,
    pub dragging: bool,
    pub animating: bool,
    pub close_now_playing: bool,
    pub trigger_track: Option<TrackDir>,
    pub art_clicked: bool,
}

#[derive(Clone, Debug, Default)]
enum Phase {
    #[default]
    Idle,
    Pending {
        origin: Pos2,
        on_art: bool,
        last_pos: Pos2,
        last_t: f64,
        vel: Vec2,
    },
    VerticalClose {
        origin_y: f32,
        offset_y: f32,
        last_y: f32,
        last_t: f64,
        vel_y: f32,
    },
    VerticalSpring {
        offset_y: f32,
        vel_y: f32,
        last_t: f64,
    },
    HorizontalTrack {
        origin_x: f32,
        dx: f32,
        last_x: f32,
        last_t: f64,
        vel_x: f32,
    },
    TrackOut {
        dir: TrackDir,
        start_dx: f32,
        target_dx: f32,
        start_t: f64,
    },
    TrackIn {
        start_dx: f32,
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
    pub avail: TrackAvailability,
}

impl NpGesture {
    /// Advance the gesture state machine by one frame.
    pub fn step(&mut self, inp: FrameInput) -> GestureOutput {
        let mut out = GestureOutput { art_alpha: 1.0, ..Default::default() };

        if inp.cancelled && matches!(self.phase, Phase::Pending { .. } | Phase::VerticalClose { .. } | Phase::HorizontalTrack { .. }) {
            self.phase = Phase::Idle;
            return out;
        }

        // Start a new potential gesture when idle or interrupting a settle spring.
        if inp.primary_pressed
            && let Some(pos) = inp.pointer_pos
            && (inp.can_start_close || inp.on_art)
            && !matches!(self.phase, Phase::TrackOut { .. })
        {
            self.phase = Phase::Pending { origin: pos, on_art: inp.on_art, last_pos: pos, last_t: inp.now, vel: Vec2::ZERO };
            return out;
        }

        match self.phase.clone() {
            Phase::Idle => {}
            Phase::Pending { origin, on_art, last_pos, last_t, mut vel } => {
                if inp.primary_released || !inp.primary_down {
                    self.phase = Phase::Idle;
                    if on_art {
                        let moved = inp.pointer_pos.map_or(0.0, |p| (p - origin).length());
                        if moved < LOCK_PX {
                            out.art_clicked = true;
                        }
                    }
                } else if let Some(pos) = inp.pointer_pos {
                    let dt = (inp.now - last_t) as f32;
                    if dt > 0.0005 {
                        vel = vel * 0.5 + ((pos - last_pos) / dt) * 0.5;
                    }
                    let delta = pos - origin;
                    if delta.length() >= LOCK_PX {
                        if on_art && delta.x.abs() >= delta.y.abs() {
                            let dir = if delta.x < 0.0 { TrackDir::Next } else { TrackDir::Previous };
                            let dx = apply_track_resistance(delta.x, will_change_track(inp.avail, dir));
                            self.phase = Phase::HorizontalTrack { origin_x: origin.x, dx, last_x: pos.x, last_t: inp.now, vel_x: vel.x };
                            out.art_offset_x = dx;
                            out.art_alpha = track_fade(dx);
                            out.dragging = true;
                        } else if delta.y > 0.0 && delta.y > delta.x.abs() && (inp.can_start_close || on_art) {
                            let off = delta.y * CLOSE_DAMPING;
                            self.phase = Phase::VerticalClose { origin_y: origin.y, offset_y: off, last_y: pos.y, last_t: inp.now, vel_y: vel.y };
                            out.sheet_offset_y = off;
                            out.dragging = true;
                        } else {
                            self.phase = Phase::Idle;
                        }
                    } else {
                        self.phase = Phase::Pending { origin, on_art, last_pos: pos, last_t: inp.now, vel };
                    }
                }
            }
            Phase::VerticalClose { origin_y, mut offset_y, last_y, last_t, mut vel_y } => {
                if let Some(pos) = inp.pointer_pos {
                    let dt = (inp.now - last_t) as f32;
                    if dt > 0.0005 {
                        vel_y = vel_y * 0.5 + ((pos.y - last_y) / dt) * 0.5;
                    }
                    let raw_dy = (pos.y - origin_y).max(0.0);
                    offset_y = raw_dy * CLOSE_DAMPING;
                    if inp.primary_down && !inp.primary_released {
                        self.phase = Phase::VerticalClose { origin_y, offset_y, last_y: pos.y, last_t: inp.now, vel_y };
                        out.sheet_offset_y = offset_y;
                        out.dragging = true;
                        return out;
                    }
                }
                let raw_dy = offset_y / CLOSE_DAMPING;
                if raw_dy >= CLOSE_DISTANCE || vel_y >= CLOSE_VELOCITY {
                    self.phase = Phase::Idle;
                    out.close_now_playing = true;
                } else if inp.anim_off || offset_y < SPRING_STOP_POS {
                    self.phase = Phase::Idle;
                } else {
                    self.phase = Phase::VerticalSpring { offset_y, vel_y: vel_y * CLOSE_DAMPING, last_t: inp.now };
                    out.sheet_offset_y = offset_y;
                    out.animating = true;
                }
            }
            Phase::VerticalSpring { mut offset_y, mut vel_y, last_t } => {
                if inp.anim_off {
                    self.phase = Phase::Idle;
                } else {
                    let dt = (inp.now - last_t) as f32;
                    let alive = step_spring(&mut offset_y, &mut vel_y, dt);
                    offset_y = offset_y.max(0.0);
                    if alive && offset_y >= SPRING_STOP_POS {
                        self.phase = Phase::VerticalSpring { offset_y, vel_y, last_t: inp.now };
                        out.sheet_offset_y = offset_y;
                        out.animating = true;
                    } else {
                        self.phase = Phase::Idle;
                    }
                }
            }
            Phase::HorizontalTrack { origin_x, mut dx, last_x, last_t, mut vel_x } => {
                let mut raw_dx = dx;
                if let Some(pos) = inp.pointer_pos {
                    let dt = (inp.now - last_t) as f32;
                    if dt > 0.0005 {
                        vel_x = vel_x * 0.5 + ((pos.x - last_x) / dt) * 0.5;
                    }
                    raw_dx = pos.x - origin_x;
                    let dir = if raw_dx < 0.0 { TrackDir::Next } else { TrackDir::Previous };
                    dx = apply_track_resistance(raw_dx, will_change_track(inp.avail, dir));
                    if inp.primary_down && !inp.primary_released {
                        self.phase = Phase::HorizontalTrack { origin_x, dx, last_x: pos.x, last_t: inp.now, vel_x };
                        out.art_offset_x = dx;
                        out.art_alpha = track_fade(dx);
                        out.dragging = true;
                        return out;
                    }
                }
                let dir = if raw_dx < 0.0 || (raw_dx == 0.0 && vel_x < 0.0) { TrackDir::Next } else { TrackDir::Previous };
                let crossed = raw_dx.abs() >= TRACK_DISTANCE_THRESHOLD
                    || (vel_x.abs() >= TRACK_VELOCITY_THRESHOLD && ((dir == TrackDir::Next && vel_x < 0.0) || (dir == TrackDir::Previous && vel_x > 0.0)));
                if crossed {
                    if will_change_track(inp.avail, dir) {
                        if inp.anim_off {
                            self.phase = Phase::Idle;
                            out.trigger_track = Some(dir);
                        } else {
                            let target_dx = if dir == TrackDir::Next { -TRACK_TRAVEL } else { TRACK_TRAVEL };
                            self.phase = Phase::TrackOut { dir, start_dx: dx, target_dx, start_t: inp.now };
                            out.art_offset_x = dx;
                            out.art_alpha = track_fade(dx);
                            out.animating = true;
                        }
                    } else {
                        // Past threshold on previous > 3s still rewinds to 0s, then bounces back.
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
            Phase::TrackOut { dir, start_dx, target_dx, start_t } => {
                let dur = TRACK_OUT_SECS * f64::from(theme::speed());
                let p = if inp.anim_off || dur <= 0.0 { 1.0 } else { ((inp.now - start_t) / dur).clamp(0.0, 1.0) as f32 };
                let cur = egui::lerp(start_dx..=target_dx, theme::ease_out(p));
                if p >= 1.0 {
                    out.trigger_track = Some(dir);
                    if inp.anim_off {
                        self.phase = Phase::Idle;
                    } else {
                        let in_start = -target_dx;
                        self.phase = Phase::TrackIn { start_dx: in_start, start_t: inp.now };
                        out.art_offset_x = in_start;
                        out.art_alpha = track_fade(in_start);
                        out.animating = true;
                    }
                } else {
                    out.art_offset_x = cur;
                    out.art_alpha = track_fade(cur);
                    out.animating = true;
                }
            }
            Phase::TrackIn { start_dx, start_t } => {
                let dur = TRACK_IN_SECS * f64::from(theme::speed());
                let p = if inp.anim_off || dur <= 0.0 { 1.0 } else { ((inp.now - start_t) / dur).clamp(0.0, 1.0) as f32 };
                let cur = egui::lerp(start_dx..=0.0, theme::ease_out(p));
                if p >= 1.0 {
                    self.phase = Phase::Idle;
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
    pub fullscreen: bool,
    pub excluded: Vec<Rect>,
    pub sheet_id: Id,
    pub cover_id: Option<Id>,
}

fn state_id() -> Id {
    Id::unique("np-gesture-state")
}

/// Read the latest rendered offsets before drawing Now Playing widgets.
pub fn current_offsets(ctx: &egui::Context) -> (f32, f32, f32) {
    let g = ctx.data(|d| d.get_temp::<NpGesture>(state_id())).unwrap_or_default();
    match g.phase {
        Phase::VerticalClose { offset_y, .. } | Phase::VerticalSpring { offset_y, .. } => (offset_y, 0.0, 1.0),
        Phase::HorizontalTrack { dx, .. } | Phase::TrackSpring { dx, .. } => (0.0, dx, track_fade(dx)),
        Phase::TrackOut { start_dx, .. } | Phase::TrackIn { start_dx, .. } => (0.0, start_dx, track_fade(start_dx)),
        _ => (0.0, 0.0, 1.0),
    }
}

/// Reset any in-flight gesture (e.g. while Now Playing is closed or animating open).
pub fn reset(ctx: &egui::Context) {
    ctx.data_mut(|d| d.remove_temp::<NpGesture>(state_id()));
}

fn classify_pointer(pos: Option<Pos2>, zones: &GestureZones, popup_open: bool) -> (bool, bool) {
    let in_titlebar = !zones.fullscreen && pos.is_some_and(|p| p.y < zones.sheet_rect.top() + super::titlebar::HEIGHT);
    let in_excluded = pos.is_some_and(|p| zones.excluded.iter().any(|r| r.contains(p)));
    let on_art = !popup_open && !in_titlebar && !in_excluded && pos.is_some_and(|p| zones.art_rect.contains(p));
    let can_start_close = !popup_open && !in_titlebar && !in_excluded && pos.is_some_and(|p| zones.sheet_rect.contains(p));
    (on_art, can_start_close)
}

/// Poll mouse/touch input on Now Playing, advance the state machine, and dispatch close / track changes.
pub fn poll(app: &mut super::App, ctx: &egui::Context, now: f64, zones: &GestureZones) -> GestureOutput {
    let popup_open = egui::Popup::is_any_open(ctx);
    let dragged_other = ctx.dragged_id().is_some_and(|id| id != zones.sheet_id && Some(id) != zones.cover_id);
    let (pos, pressed, down, released) = ctx.input(|i| {
        (i.pointer.latest_pos(), i.pointer.primary_pressed(), i.pointer.primary_down(), i.pointer.primary_released())
    });
    let (on_art, can_start_close) = classify_pointer(pos, zones, popup_open);
    let cancelled = popup_open || dragged_other || ctx.egui_wants_keyboard_input();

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
        avail: TrackAvailability::from_app(app),
    };

    let mut state = ctx.data(|d| d.get_temp::<NpGesture>(state_id())).unwrap_or_default();
    let out = state.step(inp);
    ctx.data_mut(|d| d.insert_temp(state_id(), state));

    if out.animating || out.dragging {
        ctx.request_repaint_after(std::time::Duration::from_millis(16));
    }
    if out.close_now_playing {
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
            avail: a,
        }
    }

    #[test]
    fn will_change_track_handles_repeat_one_and_3s_rewind() {
        // Repeat::One behaves like Repeat::Off for manual next/prev (per queue.rs:1383).
        assert!(will_change_track(avail(Repeat::One, 1.0, true, false, 3), TrackDir::Next));
        assert!(!will_change_track(avail(Repeat::One, 1.0, false, true, 3), TrackDir::Next));
        assert!(will_change_track(avail(Repeat::One, 1.0, false, true, 3), TrackDir::Previous));
        assert!(!will_change_track(avail(Repeat::One, 4.0, false, true, 3), TrackDir::Previous));
        // Repeat::All wraps when >= 2 tracks exist.
        assert!(will_change_track(avail(Repeat::All, 1.0, false, false, 2), TrackDir::Next));
        assert!(!will_change_track(avail(Repeat::All, 1.0, false, false, 1), TrackDir::Next));
        // Guest in a Jam never changes tracks.
        let mut g = avail(Repeat::All, 1.0, true, true, 5);
        g.guest = true;
        assert!(!will_change_track(g, TrackDir::Next));
        assert!(!will_change_track(g, TrackDir::Previous));
    }

    #[test]
    fn track_fade_matches_mobile_curve() {
        assert!((track_fade(0.0) - 1.0).abs() < 1e-5);
        assert!((track_fade(60.0) - (1.0 - 0.5 * 0.65)).abs() < 1e-5);
        assert!((track_fade(120.0) - 0.35).abs() < 1e-5);
        assert!((track_fade(240.0) - 0.35).abs() < 1e-5);
    }

    #[test]
    fn small_tap_on_artwork_clicks_without_swiping() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, true, true, 3);
        let p0 = pos2(200.0, 200.0);
        let out1 = g.step(FrameInput { pointer_pos: Some(p0), primary_pressed: true, primary_down: true, on_art: true, ..base_input(0.0, a) });
        assert!(!out1.art_clicked && !out1.dragging);
        let out2 = g.step(FrameInput { pointer_pos: Some(pos2(203.0, 202.0)), primary_down: true, on_art: true, ..base_input(0.05, a) });
        assert!(!out2.dragging);
        let out3 = g.step(FrameInput { pointer_pos: Some(pos2(203.0, 202.0)), primary_released: true, on_art: true, ..base_input(0.08, a) });
        assert!(out3.art_clicked);
        assert!(out3.trigger_track.is_none());
        assert!(!out3.close_now_playing);
    }

    #[test]
    fn vertical_swipe_past_80pt_closes_and_short_drag_springs_back() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, true, true, 3);
        // Drag down 90pt -> closes.
        g.step(FrameInput { pointer_pos: Some(pos2(100.0, 100.0)), primary_pressed: true, primary_down: true, ..base_input(0.0, a) });
        let mid = g.step(FrameInput { pointer_pos: Some(pos2(100.0, 190.0)), primary_down: true, ..base_input(0.2, a) });
        assert!(mid.dragging && (mid.sheet_offset_y - 90.0 * CLOSE_DAMPING).abs() < 0.5);
        let end = g.step(FrameInput { pointer_pos: Some(pos2(100.0, 190.0)), primary_released: true, ..base_input(0.25, a) });
        assert!(end.close_now_playing);

        // Short slow drag 30pt -> does not close, springs back to 0.
        g.step(FrameInput { pointer_pos: Some(pos2(100.0, 100.0)), primary_pressed: true, primary_down: true, ..base_input(1.0, a) });
        g.step(FrameInput { pointer_pos: Some(pos2(100.0, 130.0)), primary_down: true, ..base_input(1.4, a) });
        let rel = g.step(FrameInput { pointer_pos: Some(pos2(100.0, 130.0)), primary_released: true, ..base_input(1.6, a) });
        assert!(!rel.close_now_playing && rel.animating);
        let mut t = 1.6;
        let mut last = rel;
        for _ in 0..80 {
            t += 0.016;
            last = g.step(base_input(t, a));
        }
        assert!(!last.animating && last.sheet_offset_y == 0.0);
    }

    #[test]
    fn horizontal_artwork_swipe_triggers_out_then_in_and_switches_track() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, true, true, 3);
        g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_pressed: true, primary_down: true, on_art: true, ..base_input(0.0, a) });
        let drag = g.step(FrameInput { pointer_pos: Some(pos2(150.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.1, a) });
        assert!(drag.dragging && (drag.art_offset_x + 50.0).abs() < 0.5);
        // Release past 36pt -> starts 130ms out animation.
        let rel = g.step(FrameInput { pointer_pos: Some(pos2(150.0, 200.0)), primary_released: true, on_art: true, ..base_input(0.15, a) });
        assert!(rel.animating && rel.trigger_track.is_none());
        // After 130ms -> triggers Next and flips to opposite side (+72) for 240ms in.
        let out_done = g.step(base_input(0.29, a));
        assert_eq!(out_done.trigger_track, Some(TrackDir::Next));
        assert!((out_done.art_offset_x - TRACK_TRAVEL).abs() < 0.5 && out_done.animating);
        // After 240ms -> settled at 0.
        let in_done = g.step(base_input(0.55, a));
        assert!(!in_done.animating && in_done.art_offset_x == 0.0);
    }

    #[test]
    fn horizontal_swipe_at_queue_end_applies_resistance_and_springs_back() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, false, false, 1);
        g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_pressed: true, primary_down: true, on_art: true, ..base_input(0.0, a) });
        let drag = g.step(FrameInput { pointer_pos: Some(pos2(140.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.1, a) });
        // -60pt raw with 0.35 resistance = -21pt.
        assert!((drag.art_offset_x + 21.0).abs() < 0.5);
        let rel = g.step(FrameInput { pointer_pos: Some(pos2(140.0, 200.0)), primary_released: true, on_art: true, ..base_input(0.15, a) });
        assert!(rel.trigger_track.is_none() && rel.animating);
        let mut t = 0.15;
        let mut last = rel;
        for _ in 0..80 {
            t += 0.016;
            last = g.step(base_input(t, a));
        }
        assert!(!last.animating && last.art_offset_x == 0.0);
    }

    #[test]
    fn previous_swipe_past_3s_rewinds_and_springs_back_without_track_out() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 12.0, true, true, 3);
        g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_pressed: true, primary_down: true, on_art: true, ..base_input(0.0, a) });
        g.step(FrameInput { pointer_pos: Some(pos2(250.0, 200.0)), primary_down: true, on_art: true, ..base_input(0.1, a) });
        let rel = g.step(FrameInput { pointer_pos: Some(pos2(250.0, 200.0)), primary_released: true, on_art: true, ..base_input(0.15, a) });
        assert_eq!(rel.trigger_track, Some(TrackDir::Previous));
        assert!(rel.animating);
    }

    #[test]
    fn cancellation_aborts_in_progress_drag() {
        let mut g = NpGesture::default();
        let a = avail(Repeat::Off, 1.0, true, true, 3);
        g.step(FrameInput { pointer_pos: Some(pos2(200.0, 200.0)), primary_pressed: true, primary_down: true, on_art: true, ..base_input(0.0, a) });
        g.step(FrameInput { pointer_pos: Some(pos2(200.0, 240.0)), primary_down: true, on_art: true, ..base_input(0.1, a) });
        let c = g.step(FrameInput { pointer_pos: Some(pos2(200.0, 260.0)), primary_down: true, cancelled: true, ..base_input(0.15, a) });
        assert!(!c.dragging && c.sheet_offset_y == 0.0 && !c.close_now_playing);
    }

    #[test]
    fn excluded_control_overlapping_art_suppresses_on_art() {
        let art = Rect::from_min_size(pos2(50.0, 100.0), egui::vec2(260.0, 260.0));
        let seek_over_art = Rect::from_min_size(pos2(60.0, 340.0), egui::vec2(240.0, 20.0));
        let zones = GestureZones {
            sheet_rect: Rect::from_min_size(Pos2::ZERO, egui::vec2(400.0, 700.0)),
            art_rect: art,
            fullscreen: false,
            excluded: vec![seek_over_art],
            sheet_id: egui::Id::unique("s"),
            cover_id: None,
        };
        assert_eq!(classify_pointer(Some(pos2(180.0, 350.0)), &zones, false), (false, false));
        assert_eq!(classify_pointer(Some(pos2(180.0, 200.0)), &zones, false), (true, true));
    }
}
