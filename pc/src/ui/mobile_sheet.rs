//! Frosted-glass bottom sheets for Compact (mobile) responsive mode, modeled on Kotone mobile's
//! `YtmMenuSheetFrame` and `showSpringBottomSheet`.

use egui::{Color32, Rect, Sense, Ui, Vec2, pos2, vec2};

use crate::model::{Target, Thumb, Track};
use crate::theme::{self, icon};

use super::{Action, App, LibTab, Page, widgets};

/// Active bottom sheet displayed in Compact (mobile) mode instead of desktop popups.
#[derive(Clone)]
pub enum MobileSheet {
    Song {
        track: Track,
        album: Option<String>,
        liked: bool,
        remove: Option<widgets::PlaylistRemove>,
        remove_history: bool,
        queued: Option<usize>,
    },
    Collection {
        id: String,
        title: String,
        subtitle: String,
        thumbs: Vec<Thumb>,
        is_album: bool,
        owned: bool,
        editable: bool,
        saved: bool,
    },
    Artist {
        id: String,
        name: String,
        thumbs: Vec<Thumb>,
    },
    Account,
    NowPlayingOptions {
        track: Track,
    },
    /// A home tile's own menu: pin first, then the tile's actions.
    Tile {
        card: crate::model::Card,
    },
    /// The lyrics source picker, a sub-page of the now-playing options.
    LyricSource {
        track: Track,
    },
    /// Lyrics settings, a sub-page of the now-playing options.
    LyricsSettings {
        track: Track,
    },
    /// A Home shelf heading's own menu: the shelf itself is the target,
    /// never a song or collection in it. `title` is the heading as shown
    /// (the full, un-elided string); `raw_title` is the shelf's title
    /// before display localisation, which is what hiding keys on, so the
    /// two are carried separately and never substituted for each other.
    Shelf {
        title: String,
        raw_title: String,
    },
}

impl MobileSheet {
    /// The variant's name, for the open/show log line. No titles or ids:
    /// the log only needs to say which kind of sheet opened.
    pub fn variant_name(&self) -> &'static str {
        match self {
            MobileSheet::Song { .. } => "song",
            MobileSheet::Collection { .. } => "collection",
            MobileSheet::Artist { .. } => "artist",
            MobileSheet::Account => "account",
            MobileSheet::NowPlayingOptions { .. } => "now-playing-options",
            MobileSheet::Tile { .. } => "tile",
            MobileSheet::LyricSource { .. } => "lyric-source",
            MobileSheet::LyricsSettings { .. } => "lyrics-settings",
            MobileSheet::Shelf { .. } => "shelf",
        }
    }

    /// The parent sheet a sub-page returns to, or `None` for a top-level sheet.
    pub(super) fn parent(&self) -> Option<Self> {
        match self {
            MobileSheet::LyricSource { track } | MobileSheet::LyricsSettings { track } => {
                Some(MobileSheet::NowPlayingOptions { track: track.clone() })
            }
            MobileSheet::Song { .. }
            | MobileSheet::Collection { .. }
            | MobileSheet::Artist { .. }
            | MobileSheet::Account
            | MobileSheet::NowPlayingOptions { .. }
            | MobileSheet::Tile { .. }
            | MobileSheet::Shelf { .. } => None,
        }
    }

    /// A shelf heading's sheet, from its shown title and its raw title.
    pub fn shelf(title: String, raw_title: String) -> Self {
        MobileSheet::Shelf { title, raw_title }
    }

    /// What hiding from this sheet hides: a shelf sheet hides its shelf
    /// (by raw title), and no other sheet hides anything.
    #[cfg(test)]
    pub fn shelf_hide_key(&self) -> Option<&str> {
        match self {
            MobileSheet::Shelf { raw_title, .. } => Some(raw_title),
            _ => None,
        }
    }
}

/// Apply 1:1 downward drag and 0.15 upward rubber-band resistance (matching Kotone mobile).
pub fn apply_sheet_drag(raw_dy: f32) -> f32 {
    if raw_dy >= 0.0 {
        raw_dy
    } else {
        raw_dy * 0.15
    }
}

/// Decide whether releasing a sheet drag dismisses it (`dy > 70pt` or downward flick `vy > 450pt/s`).
pub fn should_dismiss_sheet(drag_dy: f32, vel_y: f32) -> bool {
    drag_dy > 70.0 || vel_y > 450.0
}

/// How far down from a sheet's top edge a downward drag may start and still
/// close it: the whole header, not just the grabber. The settings sheet's
/// header is the 16pt grabber strip plus its 56pt header row; a common
/// sheet's is the 26pt inner offset, the 54pt header row, the 6pt item
/// spacing, the 6pt space and the 1pt divider under it. Both bands are
/// registered before the header's own buttons, so a click on a button still
/// lands on the button while a drag starting on it moves the sheet. Neither
/// band reaches the body below the header, so body scrolling never closes a
/// sheet.
pub const SETTINGS_SHEET_DRAG_BAND_H: f32 = 72.0;
pub const MOBILE_SHEET_DRAG_BAND_H: f32 = 93.0;

/// The drag band at the top of `sheet`, `band_h` tall.
pub fn sheet_drag_band(sheet: Rect, band_h: f32) -> Rect {
    Rect::from_min_size(sheet.min, vec2(sheet.width(), band_h.min(sheet.height())))
}

/// How long a sheet that was dragged short of dismissing takes to glide
/// back, in written seconds (the mobile app's 260ms return).
pub const SHEET_DRAG_RETURN_SECS: f64 = 0.26;

/// A sheet drag's offset while it glides back from `from` to rest: eased
/// out over `secs`, so it settles instead of snapping.
pub fn sheet_drag_return_y(from: f32, elapsed: f64, secs: f64) -> f32 {
    if secs <= 0.0 || elapsed >= secs {
        return 0.0;
    }
    from * (1.0 - theme::ease_out((elapsed / secs) as f32))
}

/// A sheet's drag offset, and the glide back to rest after a short drag.
#[derive(Clone, Copy, Default)]
pub struct SheetDragState {
    pub y: f32,
    return_from: Option<f32>,
    return_since: f64,
    /// The grab this drag started from: the offset then, and the pointer's
    /// y then. The offset follows the pointer from there, so a frame that
    /// bundles the pointer's arrival with its press cannot throw the sheet.
    grab: Option<(f32, f32)>,
}

impl SheetDragState {
    /// The offset to draw at `now`: the drag's own, or partway through the
    /// glide back. Grabbing the sheet again mid-glide starts from here, so
    /// it never jumps.
    pub fn current_y(&self, now: f64, return_secs: f64) -> f32 {
        match self.return_from {
            Some(from) => sheet_drag_return_y(from, now - self.return_since, return_secs),
            None => self.y,
        }
    }

    /// Whether the glide back is still running at `now`.
    pub fn returning(&self, now: f64, return_secs: f64) -> bool {
        self.return_from.is_some() && now - self.return_since < return_secs
    }

    /// Let go short of dismissing: glide back from `y` over the return time.
    pub fn begin_return(&mut self, y: f32, now: f64) {
        self.y = y;
        self.return_from = Some(y);
        self.return_since = now;
        self.grab = None;
    }

    /// The pointer is at `pos_y`, having pressed at `origin_y` while the
    /// sheet sat at `base_y` (mid-glide, that is where it was caught).
    pub fn drag_to(&mut self, base_y: f32, origin_y: f32, pos_y: f32) {
        let (base, origin) = *self.grab.get_or_insert((base_y, origin_y));
        self.hold(base + pos_y - origin);
    }

    /// Let go for good (dismissed): keep the offset for the slide out.
    pub fn release(&mut self) {
        self.grab = None;
    }

    /// The pointer has it again (or it never let go).
    pub fn hold(&mut self, y: f32) {
        self.y = y;
        self.return_from = None;
    }
}

fn quick_tile(ui: &mut Ui, width: f32, glyph: char, label: &str) -> bool {
    let (r, resp) = ui.allocate_exact_size(vec2(width, 60.0), Sense::click());
    let resp = widgets::named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
    let bg = if theme::light() {
        Color32::from_black_alpha(((0.06 + 0.06 * h) * 255.0) as u8)
    } else {
        Color32::from_white_alpha(((0.10 + 0.08 * h) * 255.0) as u8)
    };
    ui.painter().rect_filled(r, 14.0, bg);
    widgets::icon_at(ui, pos2(r.center().x, r.top() + 22.0), glyph, 22.0, theme::text());
    let g = widgets::galley(ui, label, theme::semibold(11.5), theme::text(), (width - 8.0).max(24.0));
    ui.painter().galley(pos2(r.center().x - g.size().x / 2.0, r.bottom() - g.size().y - 7.0), g, theme::text());
    resp.clicked()
}

fn sheet_row(ui: &mut Ui, glyph: char, label: &str) -> bool {
    sheet_row_state(ui, glyph, label, true, false)
}

/// A sheet row; disabled rows are dimmed and take no click, and the tile
/// menu's pin is emphasized with a filled ground.
fn sheet_row_state(ui: &mut Ui, glyph: char, label: &str, enabled: bool, emphasized: bool) -> bool {
    let w = ui.available_width().max(120.0);
    let (r, resp) = ui.allocate_exact_size(vec2(w, 44.0), if enabled { Sense::click() } else { Sense::hover() });
    let resp = widgets::named(resp, label);
    let resp = if enabled { resp.on_hover_cursor(egui::CursorIcon::PointingHand) } else { resp };
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), enabled && resp.hovered(), 0.12);
    if emphasized {
        ui.painter().rect_filled(r, 12.0, theme::glass(0.14 + 0.06 * h));
    } else if h > 0.01 {
        ui.painter().rect_filled(r, 10.0, theme::glass(0.08 * h));
    }
    let ink = if enabled { theme::text() } else { theme::text_dim() };
    widgets::icon_at(ui, pos2(r.left() + 20.0, r.center().y), glyph, 18.0, theme::text_dim());
    let font = if emphasized { theme::semibold(14.0) } else { theme::regular(14.0) };
    let g = widgets::galley(ui, label, font, ink, (w - 52.0).max(40.0));
    ui.painter().galley(pos2(r.left() + 44.0, r.center().y - g.size().y / 2.0), g, ink);
    enabled && resp.clicked()
}

/// A sheet row with a value and a chevron: it opens a sub-page.
fn sheet_value_row(ui: &mut Ui, glyph: char, label: &str, value: &str) -> bool {
    let w = ui.available_width().max(120.0);
    let (r, resp) = ui.allocate_exact_size(vec2(w, 44.0), Sense::click());
    let resp = widgets::named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.01 {
        ui.painter().rect_filled(r, 10.0, theme::glass(0.08 * h));
    }
    widgets::icon_at(ui, pos2(r.left() + 20.0, r.center().y), glyph, 18.0, theme::text_dim());
    let g = widgets::galley(ui, label, theme::regular(14.0), theme::text(), (w * 0.5).max(40.0));
    ui.painter().galley(pos2(r.left() + 44.0, r.center().y - g.size().y / 2.0), g, theme::text());
    let v = widgets::galley(ui, value, theme::regular(13.0), theme::text_dim(), (w * 0.42).max(40.0));
    ui.painter().galley(pos2(r.right() - 34.0 - v.size().x, r.center().y - v.size().y / 2.0), v, theme::text_dim());
    widgets::icon_at(ui, pos2(r.right() - 18.0, r.center().y), icon::CHEVRON_RIGHT, 15.0, theme::text_dim());
    resp.clicked()
}

/// A sheet switch row; the whole row toggles. A label too long to end before the switch
/// wraps, and the row grows with it.
fn sheet_switch_row(ui: &mut Ui, label: &str, on: &mut bool) {
    let w = ui.available_width().max(120.0);
    let g = widgets::galley_wrapped_based(ui, label, theme::regular(14.0), theme::text(), (w - 76.0).max(40.0), usize::MAX, widgets::ui_base());
    let (r, resp) = ui.allocate_exact_size(vec2(w, 44.0_f32.max(g.size().y + 24.0)), Sense::click());
    let resp = widgets::named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    if resp.clicked() {
        *on = !*on;
    }
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.01 {
        ui.painter().rect_filled(r, 10.0, theme::glass(0.08 * h));
    }
    ui.painter().galley(pos2(r.left() + 16.0, r.center().y - g.size().y / 2.0), g, theme::text());
    let t = theme::anim_bool(ui.ctx(), resp.id.with("t"), *on, 0.16);
    let track = Rect::from_center_size(pos2(r.right() - 30.0, r.center().y), vec2(40.0, 23.0));
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    ui.painter().rect_filled(track, 12.0, theme::lerp_color(theme::glass(0.18 + 0.06 * h), accent, t));
    let knob = pos2(egui::lerp(track.left() + 12.0..=track.right() - 12.0, t), track.center().y);
    ui.painter().circle_filled(knob, 9.0, Color32::WHITE);
}

/// Queue a [`MobileSheet`] to open on the current frame (used by stateless widget helpers
/// like `widgets::track_row` and `widgets::card_sized` when in Compact mode).
pub fn open(ctx: &egui::Context, sheet: MobileSheet) {
    // Which kind of sheet a `...` opened, for telling the home `...`
    // reports apart next time; no title or id goes in the log.
    log::info!("mobile sheet open: variant={}", sheet.variant_name());
    ctx.data_mut(|d| d.insert_temp(egui::Id::unique("mobile-sheet-pending"), sheet));
}

/// Build the matching [`MobileSheet`] variant for a [`crate::model::Card`].
pub fn from_card(c: &crate::model::Card) -> MobileSheet {
    match &c.target {
        Target::Song(t) => MobileSheet::Song {
            track: t.clone(),
            album: c.album.clone(),
            liked: false,
            remove: None,
            remove_history: false,
            queued: None,
        },
        Target::Artist(id) => MobileSheet::Artist { id: id.clone(), name: c.title.clone(), thumbs: c.thumbs.clone() },
        Target::Album(id) => MobileSheet::Collection {
            id: id.clone(),
            is_album: true,
            title: c.title.clone(),
            subtitle: c.subtitle.clone(),
            thumbs: c.thumbs.clone(),
            owned: false,
            editable: false,
            saved: false,
        },
        Target::Playlist(id) => MobileSheet::Collection {
            id: id.clone(),
            is_album: false,
            title: c.title.clone(),
            subtitle: c.subtitle.clone(),
            thumbs: c.thumbs.clone(),
            owned: false,
            editable: false,
            saved: false,
        },
    }
}

/// Render the active [`MobileSheet`] over the entire window, on the rank-4
/// layer from `layers` (below the `Order::Foreground` window buttons).
/// Whether the sheet counts as open: only while Compact is the
/// destination display. Leaving Compact fades it out (it is not converted
/// into a PC menu), and reversing back before it lands brings it back.
pub(super) fn sheet_open(has_sheet: bool, dest_compact: bool) -> bool {
    has_sheet && dest_compact
}

/// Stamp when a sheet opened, so the opening click cannot close it
/// through the scrim. The time is read before `data_mut`: `ctx.input`
/// inside the `data_mut` closure re-enters the context write lock
/// and deadlocks the UI thread (the home `...` freeze, #21).
fn mark_sheet_opened(ctx: &egui::Context) {
    let opened_at = ctx.input(|i| i.time);
    ctx.data_mut(|d| d.insert_temp(egui::Id::unique("mobile-sheet-opened-at"), opened_at));
}

pub fn show(app: &mut App, ctx: &egui::Context, screen: Rect) {
    let pending_id = egui::Id::unique("mobile-sheet-pending");
    let pending = ctx.data_mut(|d| {
        let s = d.get_temp::<MobileSheet>(pending_id);
        d.remove::<MobileSheet>(pending_id);
        s
    });
    if let Some(mut sheet) = pending {
        // Hydrate live app state (liked / saved) when opened from stateless widgets.
        match &mut sheet {
            MobileSheet::Song { track, liked, .. } => {
                *liked = app.liked.contains(&track.id);
            }
            MobileSheet::Collection { id, is_album, saved, editable, .. } => {
                // A playlist's Edit shows as the mobile app's does; whether it
                // is the account's own is settled when it opens.
                if !*is_album {
                    *editable = true;
                }
                let target = if *is_album { Target::Album(id.clone()) } else { Target::Playlist(id.clone()) };
                *saved = app.library.as_ref().is_some_and(|l| {
                    let cards = if *is_album { &l.albums } else { &l.playlists };
                    cards.iter().any(|c| c.target == target)
                });
            }
            _ => {}
        }
        app.mobile_sheet = Some(sheet);
        // A new sheet re-reads its download state and logs its first show.
        widgets::clear_held_download_state(ctx);
        ctx.data_mut(|d| d.remove::<String>(egui::Id::unique("mobile-sheet-show-logged")));
        // A sheet opening starts at rest, whatever the last one was dragged to.
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("mobile-sheet-drag-y"), SheetDragState::default()));
        // The click that opened it must not close it through the scrim.
        mark_sheet_opened(ctx);
    }
    let open = sheet_open(app.mobile_sheet.is_some(), app.compact_dest());
    ctx.data_mut(|d| d.insert_temp(egui::Id::unique("mobile-sheet-open"), open));
    // The switch has landed on the PC display: the sheet is gone for good.
    if !app.compact_dest() && app.compact_t() <= 0.001 {
        app.mobile_sheet = None;
    }

    let anim_id = egui::Id::unique("mobile-sheet-anim");
    let drag_id = egui::Id::unique("mobile-sheet-drag-y");
    let last_id = egui::Id::unique("mobile-sheet-last");
    if let Some(sheet) = &app.mobile_sheet {
        ctx.data_mut(|d| d.insert_temp(last_id, sheet.clone()));
    }
    let t = theme::ease_out(ctx.animate_bool_with_time(anim_id, open, 0.24 * theme::speed()));
    if t <= 0.005 {
        widgets::clear_held_download_state(ctx);
        ctx.data_mut(|d| {
            d.insert_temp(drag_id, SheetDragState::default());
            d.remove::<MobileSheet>(last_id);
            d.remove::<String>(egui::Id::unique("mobile-sheet-show-logged"));
        });
        return;
    }
    let Some(sheet) = app.mobile_sheet.clone().or_else(|| ctx.data(|d| d.get_temp::<MobileSheet>(last_id))) else {
        return;
    };

    let mut close_now = false;
    let now = ctx.input(|i| i.time);
    let return_secs = theme::secs(SHEET_DRAG_RETURN_SECS);
    let drag_state = ctx.data(|d| d.get_temp::<SheetDragState>(drag_id)).unwrap_or_default();
    let drag_y = drag_state.current_y(now, return_secs);
    if drag_state.returning(now, return_secs) {
        ctx.request_repaint();
    }
    let scrim_top = screen.top() + super::titlebar::HEIGHT;
    let scrim_rect = Rect::from_min_max(pos2(screen.left(), scrim_top), screen.max);
    let scrim_alpha = (0.56 * t * app.compact_t() * (1.0 - (drag_y / 320.0).clamp(0.0, 0.8))).clamp(0.0, 0.56);

    let layer = super::layers::mobile_bottom_sheet();
    egui::Area::new(layer.id)
        .order(layer.order)
        .constrain(false)
        .fixed_pos(screen.min)
        .interactable(open)
        .show(ctx, |ui| {
            ui.set_clip_rect(screen);

            // Background scrim (keeps the 56pt titlebar / window buttons unobstructed).
            let scrim_resp = ui.interact(scrim_rect, ui.scope_id().with("ms-scrim"), Sense::click());
            ui.painter().rect_filled(scrim_rect, 0.0, theme::shade(scrim_alpha));
            let opened_at = ctx.data(|d| d.get_temp::<f64>(egui::Id::unique("mobile-sheet-opened-at")).unwrap_or(0.0));
            if scrim_resp.clicked() && ctx.input(|i| i.time) - opened_at > 0.35 {
                close_now = true;
            }

            let margin = 10.0;
            let sheet_w = (screen.width() - margin * 2.0).clamp(240.0, 600.0);
            let max_h = ((screen.height() - super::titlebar::HEIGHT - 24.0) * 0.85).clamp(240.0, 620.0);
            let est_h: f32 = match &sheet {
                MobileSheet::Account => 320.0_f32,
                MobileSheet::Artist { .. } => 310.0,
                MobileSheet::Collection { .. } => 420.0,
                MobileSheet::Song { .. } => 480.0,
                MobileSheet::NowPlayingOptions { .. } => 560.0,
                MobileSheet::Tile { .. } => 420.0,
                MobileSheet::LyricSource { .. } => 420.0,
                MobileSheet::LyricsSettings { .. } => 460.0,
                MobileSheet::Shelf { .. } => 220.0,
            }
            .min(max_h);

            let slide_y = (est_h + 40.0) * (1.0 - t) + 48.0 * (1.0 - app.compact_t()) + apply_sheet_drag(drag_y);
            let sheet_r = Rect::from_min_size(
                pos2(screen.center().x - sheet_w / 2.0, screen.bottom() - margin - est_h + slide_y),
                vec2(sheet_w, est_h),
            );
            let radius = 24.0;

            let look = app.look();
            widgets::soft_shadow(ui, sheet_r.translate(vec2(0.0, 10.0)), radius, 28.0, 0.36 * t);
            // Low power mode: simple background, no frosted glass.
            let glass = look.app.glass.bar.or(look.app.glass.menu).filter(|_| crate::shader::glass_ready() && !theme::light() && !app.low_power_mode);
            if let Some(g) = glass {
                crate::shader::frost(ui.painter(), sheet_r, crate::shader::Frost { look: g, radius, opacity: t, fade: 0.0 });
            }
            // First show of this sheet (and of each sub-page it swaps to):
            // which variant, and whether frosted glass backed it.
            let logged_id = egui::Id::unique("mobile-sheet-show-logged");
            if ctx.data(|d| d.get_temp::<String>(logged_id)).as_deref() != Some(sheet.variant_name()) {
                log::info!("mobile sheet show: variant={} frost={}", sheet.variant_name(), glass.is_some());
                ctx.data_mut(|d| d.insert_temp(logged_id, sheet.variant_name().to_owned()));
            }
            let fill = if theme::light() {
                Color32::from_rgba_unmultiplied(248, 248, 252, if glass.is_some() { 226 } else { 246 })
            } else {
                Color32::from_rgba_unmultiplied(22, 22, 30, if glass.is_some() { 214 } else { 244 })
            };
            ui.painter().rect_filled(sheet_r, radius, fill);
            ui.painter().rect_stroke(sheet_r, radius, egui::Stroke::new(1.0, theme::glass(0.16)), egui::StrokeKind::Inside);

            // Swallow clicks inside the sheet so they never fall through to the scrim.
            let _sheet_bg = ui.interact(sheet_r, ui.scope_id().with("ms-bg"), Sense::click());

            let mut sui = ui.new_child(egui::UiBuilder::new().max_rect(sheet_r));
            sui.set_clip_rect(sheet_r.intersect(screen));
            sui.multiply_opacity(t * app.compact_t());

            // The whole header drags the sheet (1:1 downward, 0.15 upward
            // rubber-band), registered before the header's buttons so their
            // clicks still land on them.
            let handle_hit = sheet_drag_band(sheet_r, MOBILE_SHEET_DRAG_BAND_H);
            let hresp = sui.interact(handle_hit, sui.scope_id().with("ms-handle"), Sense::drag());
            let pill = Rect::from_center_size(pos2(sheet_r.center().x, sheet_r.top() + 12.0), vec2(38.0, 4.0));
            sui.painter().rect_filled(pill, 2.0, theme::glass(0.28));
            if hresp.dragged_by(egui::PointerButton::Primary) {
                let mut state = drag_state;
                let (origin_y, pos_y) = sui.input(|i| {
                    let pos = i.pointer.interact_pos().map_or(0.0, |p| p.y);
                    (i.pointer.press_origin().map_or(pos, |p| p.y), pos)
                });
                state.drag_to(drag_y, origin_y, pos_y);
                ctx.data_mut(|d| d.insert_temp(drag_id, state));
            } else if hresp.drag_stopped_by(egui::PointerButton::Primary) {
                let vy = sui.input(|i| i.pointer.velocity().y);
                if should_dismiss_sheet(drag_y, vy) {
                    // Keep the offset while it slides out; it resets once gone.
                    let mut state = drag_state;
                    state.release();
                    ctx.data_mut(|d| d.insert_temp(drag_id, state));
                    close_now = true;
                } else {
                    let mut state = drag_state;
                    state.begin_return(drag_y, now);
                    ctx.data_mut(|d| d.insert_temp(drag_id, state));
                    ctx.request_repaint();
                }
            }

            let inner = Rect::from_min_max(
                pos2(sheet_r.left() + 16.0, sheet_r.top() + 26.0),
                pos2(sheet_r.right() - 16.0, sheet_r.bottom() - 12.0),
            );
            let mut body = sui.new_child(egui::UiBuilder::new().max_rect(inner));
            body.set_clip_rect(inner.intersect(screen));

            let header = |ui: &mut Ui, thumbs: &[Thumb], circle: bool, title: &str, subtitle: &str, extra_like: Option<(&Track, bool)>| -> (bool, Option<bool>) {
                let mut closed = false;
                let mut toggled_like = None;
                let row_w = ui.available_width().max(120.0);
                let (hr, _) = ui.allocate_exact_size(vec2(row_w, 54.0), Sense::hover());
                let art_r = Rect::from_min_size(pos2(hr.left(), hr.center().y - 25.0), Vec2::splat(50.0));
                if !thumbs.is_empty() {
                    widgets::paint_cover_fill_rounded(ui, art_r, thumbs, if circle { 25.0 } else { 10.0 }, 1.0, 0.0);
                } else {
                    ui.painter().rect_filled(art_r, if circle { 25.0 } else { 10.0 }, theme::glass(0.10));
                    widgets::icon_at(ui, art_r.center(), if circle { icon::USER } else { icon::MUSIC }, 22.0, theme::text_dim());
                }
                let close_r = Rect::from_center_size(pos2(hr.right() - 17.0, hr.center().y), Vec2::splat(34.0));
                let mut text_right = close_r.left() - 6.0;
                if let Some((_t, liked)) = extra_like {
                    let lr = Rect::from_center_size(pos2(close_r.left() - 20.0, hr.center().y), Vec2::splat(34.0));
                    text_right = lr.left() - 6.0;
                    let mut lui = ui.new_child(egui::UiBuilder::new().max_rect(lr));
                    let resp = widgets::icon_button(&mut lui, icon::HEART, 19.0, if liked { crate::tr!("ui-unlike") } else { crate::tr!("ui-like") }, liked);
                    if resp.clicked() {
                        toggled_like = Some(!liked);
                    }
                }
                {
                    let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(close_r));
                    if widgets::icon_button(&mut cui, icon::X, 17.0, crate::tr!("ui-close"), false).clicked() {
                        closed = true;
                    }
                }
                let tx = art_r.right() + 12.0;
                let tw = (text_right - tx).max(40.0);
                let tg = widgets::galley(ui, title, theme::bold(15.0), theme::text(), tw);
                if subtitle.is_empty() {
                    ui.painter().galley(pos2(tx, hr.center().y - tg.size().y / 2.0), tg, theme::text());
                } else {
                    let sg = widgets::galley(ui, subtitle, theme::regular(12.5), theme::text_dim(), tw);
                    ui.painter().galley(pos2(tx, hr.center().y - tg.size().y - 1.0), tg, theme::text());
                    ui.painter().galley(pos2(tx, hr.center().y + 2.0), sg, theme::text_dim());
                }
                ui.add_space(6.0);
                let div = ui.allocate_exact_size(vec2(row_w, 1.0), Sense::hover()).0;
                ui.painter().rect_filled(div, 0.0, theme::glass(0.12));
                ui.add_space(10.0);
                (closed, toggled_like)
            };

            let parent = sheet.parent();
            match sheet {
                MobileSheet::Song { track, album, liked, remove, remove_history, queued } => {
                    use super::menu_model::{Ctx, Id, Kind, Surface, build};
                    let (closed, toggled_like) = header(&mut body, &track.thumbs, false, &track.title, &track.artist_line(), Some((&track, liked)));
                    if closed {
                        close_now = true;
                    }
                    if let Some(new_liked) = toggled_like {
                        app.actions.push(Action::Like(track.clone(), new_liked));
                        close_now = true;
                    }
                    let ctx = Ctx {
                        liked,
                        download: widgets::download_state_held(ctx, &track),
                        album: track.album.as_ref().and_then(|a| a.id.as_ref()).is_some_and(|aid| album.as_deref() != Some(aid.as_str())),
                        artist: track.artists.iter().any(|a| a.id.is_some()),
                        remove_playlist: remove.is_some(),
                        remove_history,
                        queued: queued.is_some(),
                        pin: app.pin_state_of(&format!("v:{}", track.id)),
                        ..Default::default()
                    };
                    let entries = build(Kind::Song, Surface::Sheet, &ctx);
                    let quick: Vec<_> = entries.iter().filter(|e| e.quick).collect();
                    let qgap = 10.0;
                    let qw = ((body.available_width() - qgap * (quick.len().saturating_sub(1)) as f32) / quick.len().max(1) as f32).max(60.0);
                    body.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = qgap;
                        for e in &quick {
                            if quick_tile(ui, qw, e.icon.unwrap_or(icon::MUSIC), e.label()) {
                                match e.id {
                                    Id::PlayNext => app.actions.push(Action::PlayNext(track.clone())),
                                    Id::AddPlaylist => app.actions.push(Action::AddToPlaylist(vec![track.clone()])),
                                    Id::Share => app.actions.push(Action::Share(Target::Song(track.clone()))),
                                    _ => {}
                                }
                                close_now = true;
                            }
                        }
                    });
                    body.add_space(10.0);
                    egui::ScrollArea::vertical().id_salt("ms-song-list").auto_shrink(false).show(&mut body, |ui| {
                        for e in entries.iter().filter(|e| !e.quick) {
                            if !sheet_row_state(ui, e.icon.unwrap_or(icon::MUSIC), e.label(), e.enabled, e.emphasized) {
                                continue;
                            }
                            match e.id {
                                Id::Radio => app.actions.push(Action::Radio(track.clone())),
                                Id::AddQueue => app.actions.push(Action::Enqueue(track.clone())),
                                Id::Download => app.actions.push(Action::Download(track.clone())),
                                Id::CancelDownload => app.actions.push(Action::CancelSongDownload(track.id.clone())),
                                Id::ShowInFolder => {
                                    if let Some(path) = crate::downloads::file_for(&track) {
                                        crate::downloads::show_file(&path);
                                    }
                                }
                                Id::DeleteDownload => app.actions.push(Action::DeleteDownload(track.clone())),
                                Id::GoAlbum => {
                                    if let Some(aid) = track.album.as_ref().and_then(|a| a.id.clone()) {
                                        app.actions.push(Action::Go(Page::Album(aid)));
                                    }
                                }
                                Id::GoArtist => {
                                    if let Some(aid) = track.artists.iter().find_map(|a| a.id.clone()) {
                                        app.actions.push(Action::Go(Page::Artist(aid)));
                                    }
                                }
                                Id::Pin => app.actions.push(Action::TogglePin(super::pins::pin_item_of_track(&track), Target::Song(track.clone()))),
                                Id::RemovePlaylist => {
                                    if let Some(rem) = &remove {
                                        app.actions.push(match rem {
                                            widgets::PlaylistRemove::PageRow(i) => Action::RemoveFromPlaylist(vec![*i]),
                                            widgets::PlaylistRemove::Queued(r) => Action::RemoveQueuedFromPlaylist(r.clone()),
                                        });
                                    }
                                }
                                Id::RemoveHistory => app.actions.push(Action::RemoveFromHistory(track.id.clone())),
                                Id::RemoveQueue => {
                                    if let Some(qi) = queued {
                                        app.actions.push(Action::QueueRemove(qi));
                                    }
                                }
                                _ => {}
                            }
                            close_now = true;
                        }
                    });
                }
                MobileSheet::Collection { id, title, subtitle, thumbs, is_album, owned, editable, saved } => {
                    use super::menu_model::{Ctx, Id, Kind, Surface, build};
                    let target = if is_album { Target::Album(id.clone()) } else { Target::Playlist(id.clone()) };
                    let (closed, _) = header(&mut body, &thumbs, false, &title, &subtitle, None);
                    if closed {
                        close_now = true;
                    }
                    let ctx = Ctx {
                        saved: Some(saved),
                        logged_in: app.logged_in,
                        owned,
                        editable,
                        pin: app.pin_state_of(&crate::quick_access::dedup_key(&target, &title)),
                        run_running: app.download_runs.iter().any(|r| r.key == id),
                        ..Default::default()
                    };
                    let entries = build(Kind::Collection { is_album }, Surface::Sheet, &ctx);
                    let quick: Vec<_> = entries.iter().filter(|e| e.quick).collect();
                    let qgap = 10.0;
                    let qw = ((body.available_width() - qgap * (quick.len().saturating_sub(1)) as f32) / quick.len().max(1) as f32).max(60.0);
                    body.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = qgap;
                        for e in &quick {
                            if quick_tile(ui, qw, e.icon.unwrap_or(icon::MUSIC), e.label()) {
                                match e.id {
                                    Id::Shuffle => app.actions.push(Action::PlayCollection(target.clone(), true)),
                                    Id::PlayNext => app.actions.push(Action::QueueCollection(target.clone(), true)),
                                    Id::Share => app.actions.push(Action::Share(target.clone())),
                                    _ => {}
                                }
                                close_now = true;
                            }
                        }
                    });
                    body.add_space(10.0);
                    egui::ScrollArea::vertical().id_salt("ms-col-list").auto_shrink(false).show(&mut body, |ui| {
                        for e in entries.iter().filter(|e| !e.quick) {
                            if !sheet_row_state(ui, e.icon.unwrap_or(icon::MUSIC), e.label(), e.enabled, e.emphasized) {
                                continue;
                            }
                            match e.id {
                                Id::AddQueue => app.actions.push(Action::QueueCollection(target.clone(), false)),
                                Id::Download => app.actions.push(Action::DownloadMany(Some(target.clone()), title.clone(), None)),
                                Id::CancelRun => app.actions.push(Action::CancelDownload(id.clone())),
                                Id::SaveLibrary => app.actions.push(Action::SaveToLibrary(target.clone(), !saved)),
                                Id::Pin => {
                                    let card = crate::model::Card { title: title.clone(), subtitle: subtitle.clone(), thumbs: thumbs.clone(), target: target.clone(), round: false, links: Vec::new(), album: None };
                                    app.actions.push(Action::TogglePin(super::pins::pin_item_of_card(&card), target.clone()));
                                }
                                Id::Edit => app.actions.push(Action::EditPlaylistTarget(id.clone())),
                                Id::DeletePlaylist => app.actions.push(Action::DeletePlaylist),
                                _ => {}
                            }
                            close_now = true;
                        }
                    });
                }
                MobileSheet::Artist { id, name, thumbs } => {
                    use super::menu_model::{Ctx, Id, Kind, Surface, build};
                    let target = Target::Artist(id.clone());
                    let (closed, _) = header(&mut body, &thumbs, true, &name, crate::tr!("ui-artist"), None);
                    if closed {
                        close_now = true;
                    }
                    let ctx = Ctx { pin: app.pin_state_of(&crate::quick_access::dedup_key(&target, &name)), ..Default::default() };
                    let entries = build(Kind::Artist, Surface::Sheet, &ctx);
                    let quick: Vec<_> = entries.iter().filter(|e| e.quick).collect();
                    let qgap = 10.0;
                    let qw = ((body.available_width() - qgap * (quick.len().saturating_sub(1)) as f32) / quick.len().max(1) as f32).max(60.0);
                    body.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = qgap;
                        for e in &quick {
                            if quick_tile(ui, qw, e.icon.unwrap_or(icon::MUSIC), e.label()) {
                                match e.id {
                                    Id::Shuffle => app.actions.push(Action::PlayCollection(target.clone(), true)),
                                    Id::Mix => app.actions.push(Action::ArtistMix(id.clone())),
                                    Id::Share => app.actions.push(Action::Share(target.clone())),
                                    _ => {}
                                }
                                close_now = true;
                            }
                        }
                    });
                    body.add_space(10.0);
                    egui::ScrollArea::vertical().id_salt("ms-artist-list").auto_shrink(false).show(&mut body, |ui| {
                        for e in entries.iter().filter(|e| !e.quick) {
                            if !sheet_row_state(ui, e.icon.unwrap_or(icon::MUSIC), e.label(), e.enabled, e.emphasized) {
                                continue;
                            }
                            match e.id {
                                Id::Open => app.actions.push(Action::Go(Page::Artist(id.clone()))),
                                Id::Pin => {
                                    let card = crate::model::Card { title: name.clone(), subtitle: String::new(), thumbs: thumbs.clone(), target: target.clone(), round: true, links: Vec::new(), album: None };
                                    app.actions.push(Action::TogglePin(super::pins::pin_item_of_card(&card), target.clone()));
                                }
                                _ => {}
                            }
                            close_now = true;
                        }
                    });
                }
                MobileSheet::Tile { card } => {
                    use super::menu_model::{Ctx, Id, Kind, Surface, build};
                    let round = matches!(card.target, Target::Artist(_));
                    let (closed, _) = header(&mut body, &card.thumbs, round, &card.title, &card.subtitle, None);
                    if closed {
                        close_now = true;
                    }
                    let (kind, ctx) = match &card.target {
                        Target::Song(t) => (
                            Kind::TileSong,
                            Ctx {
                                liked: app.liked.contains(&t.id),
                                download: widgets::download_state_held(ctx, t),
                                pin: app.pin_state_of(&crate::quick_access::card_key(&card)),
                                ..Default::default()
                            },
                        ),
                        Target::Album(_) => (Kind::TileCollection { is_album: true }, Ctx { pin: app.pin_state_of(&crate::quick_access::card_key(&card)), ..Default::default() }),
                        Target::Playlist(_) | Target::Artist(_) => {
                            (Kind::TileCollection { is_album: false }, Ctx { pin: app.pin_state_of(&crate::quick_access::card_key(&card)), ..Default::default() })
                        }
                    };
                    let entries = build(kind, Surface::Sheet, &ctx);
                    egui::ScrollArea::vertical().id_salt("ms-tile-list").auto_shrink(false).show(&mut body, |ui| {
                        for e in &entries {
                            if !sheet_row_state(ui, e.icon.unwrap_or(icon::MUSIC), e.label(), e.enabled, e.emphasized) {
                                continue;
                            }
                            match (&card.target, e.id) {
                                (_, Id::Pin) => app.actions.push(Action::TogglePin(super::pins::pin_item_of_card(&card), card.target.clone())),
                                (Target::Song(t), Id::PlayNow) => app.actions.push(Action::Open(Target::Song(t.clone()))),
                                (Target::Song(t), Id::PlayNext) => app.actions.push(Action::PlayNext(t.clone())),
                                (Target::Song(t), Id::AddQueue) => app.actions.push(Action::Enqueue(t.clone())),
                                (Target::Song(t), Id::Like) => app.actions.push(Action::Like(t.clone(), !ctx.liked)),
                                (Target::Song(t), Id::Download) => app.actions.push(Action::Download(t.clone())),
                                (Target::Song(t), Id::CancelDownload) => app.actions.push(Action::CancelSongDownload(t.id.clone())),
                                (Target::Song(t), Id::ShowInFolder) => {
                                    if let Some(path) = crate::downloads::file_for(t) {
                                        crate::downloads::show_file(&path);
                                    }
                                }
                                (Target::Song(t), Id::DeleteDownload) => app.actions.push(Action::DeleteDownload(t.clone())),
                                (_, Id::Open) => app.actions.push(Action::Open(card.target.clone())),
                                _ => {}
                            }
                            close_now = true;
                        }
                    });
                }
                MobileSheet::Account => {
                    let acc_name = app.account_name.as_deref().unwrap_or_else(|| crate::tr!("settings-account"));
                    let acc_sub = "";
                    let acc_thumbs: Vec<Thumb> = app.account_avatar.as_ref().map(|u| vec![Thumb { url: u.clone(), width: 0, height: 0 }]).unwrap_or_default();
                    let (closed, _) = header(&mut body, &acc_thumbs, true, acc_name, acc_sub, None);
                    if closed {
                        close_now = true;
                    }
                    egui::ScrollArea::vertical().id_salt("ms-account-list").auto_shrink(false).show(&mut body, |ui| {
                        if sheet_row(ui, icon::SETTINGS, crate::tr!("settings-title")) {
                            app.actions.push(Action::Go(Page::Settings));
                            close_now = true;
                        }
                        if sheet_row(ui, icon::DOWNLOAD, super::LibTab::Downloads.label()) {
                            app.actions.push(Action::Go(Page::Library(LibTab::Downloads)));
                            close_now = true;
                        }
                        if sheet_row(ui, icon::HISTORY, crate::tr!("nav-history")) {
                            app.actions.push(Action::Go(Page::Library(LibTab::History)));
                            close_now = true;
                        }
                        if app.logged_in {
                            if sheet_row(ui, icon::LOG_OUT, crate::tr!("settings-sign-out")) {
                                app.dialog = Some(super::Dialog::ConfirmSignOut);
                                close_now = true;
                            }
                        } else if sheet_row(ui, icon::CIRCLE_USER, crate::tr!("settings-sign-in")) {
                            app.start_sign_in(ctx);
                            close_now = true;
                        }
                    });
                }
                MobileSheet::NowPlayingOptions { track } => {
                    use super::menu_model::{Ctx, Id, Kind, Surface, build};
                    let liked = app.heard_liked();
                    let (closed, toggled_like) = header(&mut body, &track.thumbs, false, &track.title, &track.artist_line(), Some((&track, liked)));
                    if closed {
                        close_now = true;
                    }
                    if let Some(new_liked) = toggled_like {
                        if let Some(act) = app.heard_like_action(new_liked) {
                            app.actions.push(act);
                        }
                        close_now = true;
                    }
                    let qgap = 10.0;
                    let qw = ((body.available_width() - qgap * 2.0) / 3.0).max(60.0);
                    body.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = qgap;
                        if quick_tile(ui, qw, icon::LIST_PLUS, crate::tr!("ui-add-playlist")) {
                            app.actions.push(Action::AddToPlaylist(vec![track.clone()]));
                            close_now = true;
                        }
                        if quick_tile(ui, qw, icon::LINK, crate::tr!("ui-share")) {
                            app.actions.push(Action::Share(Target::Song(track.clone())));
                            close_now = true;
                        }
                        if quick_tile(ui, qw, icon::RADIO, crate::tr!("ui-radio")) {
                            app.actions.push(Action::Radio(track.clone()));
                            close_now = true;
                        }
                    });
                    body.add_space(10.0);
                    let lyric_ctx = Ctx {
                        has_source: app.lyrics.as_ref().is_some_and(|(_, set)| !set.sources.is_empty()),
                        show_trans: app.show_trans,
                        show_roman: app.show_roman,
                        low_power: app.low_power_mode,
                        custom_lyrics: app.lyrics_custom,
                        refreshing: app.lyrics_refreshing,
                        ..Default::default()
                    };
                    let lyric_entries = build(Kind::Lyrics, Surface::Sheet, &lyric_ctx);
                    let source_name = app.lyrics.as_ref().and_then(|(id, set)| app.lyric_prefs.choose(id, set)).map(|p| p.name()).unwrap_or("");
                    egui::ScrollArea::vertical().id_salt("ms-np-list").auto_shrink(false).show(&mut body, |ui| {
                        for e in &lyric_entries {
                            match e.id {
                                Id::LyricSource => {
                                    if sheet_value_row(ui, icon::MUSIC, e.label(), source_name) {
                                        app.mobile_sheet = Some(MobileSheet::LyricSource { track: track.clone() });
                                    }
                                }
                                Id::Translation => sheet_switch_row(ui, e.label(), &mut app.show_trans),
                                Id::Romanization => sheet_switch_row(ui, e.label(), &mut app.show_roman),
                                Id::LowPower => sheet_switch_row(ui, e.label(), &mut app.low_power_mode),
                                Id::RefreshLyrics => {
                                    if sheet_row_state(ui, e.icon.unwrap_or(icon::HISTORY), e.label(), e.enabled, false) {
                                        app.actions.push(Action::RefreshLyrics);
                                        close_now = true;
                                    }
                                }
                                Id::LyricsSettings if sheet_row(ui, e.icon.unwrap_or(icon::SETTINGS), e.label()) => {
                                    app.mobile_sheet = Some(MobileSheet::LyricsSettings { track: track.clone() });
                                }
                                _ => {}
                            }
                        }
                        if let Some(a) = &track.album
                            && let Some(aid) = &a.id
                            && sheet_row(ui, icon::DISC_3, crate::tr!("ui-album"))
                        {
                            app.np_open = false;
                            app.actions.push(Action::Go(Page::Album(aid.clone())));
                            close_now = true;
                        }
                        if let Some(a) = track.artists.iter().find(|a| a.id.is_some())
                            && let Some(aid) = &a.id
                            && sheet_row(ui, icon::USER, crate::tr!("ui-artist"))
                        {
                            app.np_open = false;
                            app.actions.push(Action::Go(Page::Artist(aid.clone())));
                            close_now = true;
                        }
                        match widgets::download_state_held(ctx, &track) {
                            super::menu_model::DownloadState::Running => {
                                if sheet_row(ui, icon::X, crate::tr!("widget-cancel-download")) {
                                    app.actions.push(Action::CancelSongDownload(track.id.clone()));
                                    close_now = true;
                                }
                            }
                            state @ (super::menu_model::DownloadState::Downloaded | super::menu_model::DownloadState::FolderOnly) => {
                                // The held state already says a file is there;
                                // resolving its path waits for the click, so
                                // showing the sheet does no per-frame file
                                // or lock work.
                                if sheet_row(ui, icon::FOLDER_OPEN, crate::tr!("widget-show-in-folder")) {
                                    if let Some(path) = crate::downloads::file_for(&track) {
                                        crate::downloads::show_file(&path);
                                    }
                                    close_now = true;
                                }
                                if state == super::menu_model::DownloadState::Downloaded && sheet_row(ui, icon::TRASH_2, crate::tr!("widget-delete-download")) {
                                    app.actions.push(Action::DeleteDownload(track.clone()));
                                    close_now = true;
                                }
                            }
                            super::menu_model::DownloadState::None => {
                                if sheet_row(ui, icon::DOWNLOAD, crate::tr!("settings-download")) {
                                    app.actions.push(Action::Download(track.clone()));
                                    close_now = true;
                                }
                            }
                        }
                        if sheet_row(ui, icon::PIN, if app.pin_state_of(&format!("v:{}", track.id)) == super::menu_model::PinState::Pinned { crate::tr!("widget-unpin-quick-access") } else { crate::tr!("widget-pin-quick-access") }) {
                            app.actions.push(Action::TogglePin(super::pins::pin_item_of_track(&track), Target::Song(track.clone())));
                            close_now = true;
                        }
                        if sheet_row(ui, icon::SETTINGS, crate::tr!("settings-title")) {
                            app.np_open = false;
                            app.actions.push(Action::Go(Page::Settings));
                            close_now = true;
                        }
                    });
                }
                MobileSheet::LyricSource { track } => {
                    let (closed, _) = header(&mut body, &track.thumbs, false, crate::tr!("player-lyrics-source"), &track.title, None);
                    if closed {
                        close_now = true;
                    }
                    if sheet_row(&mut body, icon::CHEVRON_LEFT, crate::tr!("nav-back")) {
                        app.mobile_sheet = parent.clone();
                    }
                    body.add_space(6.0);
                    let mut pick = None;
                    if let Some((id, set)) = app.lyrics.clone() {
                        let available = app.lyric_prefs.available(&set);
                        let shown = app.lyric_prefs.choose(&id, &set);
                        egui::ScrollArea::vertical().id_salt("ms-lyric-source").auto_shrink(false).show(&mut body, |ui| {
                            for p in &available {
                                let label = if Some(*p) == shown { format!("{} ✓", p.name()) } else { p.name().to_owned() };
                                if sheet_row(ui, icon::MUSIC, &label) {
                                    pick = Some((id.clone(), set.clone(), *p));
                                }
                            }
                        });
                    }
                    if let Some((id, set, p)) = pick {
                        app.lyric_prefs.pick(&id, &set, p);
                        crate::downloads::lyrics_picked(&id);
                        app.lyric_view.reset();
                        app.mobile_sheet = Some(MobileSheet::NowPlayingOptions { track: track.clone() });
                    }
                }
                MobileSheet::LyricsSettings { track } => {
                    let (closed, _) = header(&mut body, &track.thumbs, false, crate::tr!("player-lyrics-settings"), &track.title, None);
                    if closed {
                        close_now = true;
                    }
                    if sheet_row(&mut body, icon::CHEVRON_LEFT, crate::tr!("nav-back")) {
                        app.mobile_sheet = parent.clone();
                    }
                    body.add_space(6.0);
                    egui::ScrollArea::vertical().id_salt("ms-lyric-settings").auto_shrink(false).show(&mut body, |ui| {
                        let lang = crate::i18n::lyrics_name(&app.lyric_prefs.target).into_owned();
                        if sheet_value_row(ui, icon::USERS, crate::tr!("settings-translate-into"), &lang) {
                            app.settings_tab = super::pages::SettingsTab::Lyrics;
                            app.np_open = false;
                            app.actions.push(Action::Go(Page::Settings));
                            close_now = true;
                        }
                        sheet_switch_row(ui, crate::tr!("player-translation"), &mut app.show_trans);
                        sheet_switch_row(ui, crate::tr!("settings-romanization"), &mut app.show_roman);
                        sheet_switch_row(ui, crate::tr!("player-low-power"), &mut app.low_power_mode);
                        if sheet_row_state(ui, icon::HISTORY, crate::tr!("player-refresh-lyrics"), !app.lyrics_refreshing, false) {
                            app.actions.push(Action::RefreshLyrics);
                            close_now = true;
                        }
                        if sheet_value_row(ui, icon::LIST_MUSIC, crate::tr!("settings-lyrics-sources"), "") {
                            app.settings_tab = super::pages::SettingsTab::Lyrics;
                            app.np_open = false;
                            app.actions.push(Action::Go(Page::Settings));
                            close_now = true;
                        }
                    });
                }
                MobileSheet::Shelf { title, raw_title } => {
                    let (closed, _) = header(&mut body, &[], false, &title, "", None);
                    if closed {
                        close_now = true;
                    }
                    if sheet_row(&mut body, icon::X, crate::tr!("home-hide-section")) {
                        // The shelf itself, by its raw title: the same key
                        // the desktop heading menu hides by.
                        if !app.hidden_home.contains(&raw_title) {
                            app.hidden_home.push(raw_title.clone());
                        }
                        close_now = true;
                    }
                }
            }
        });

    if close_now {
        app.mobile_sheet = None;
        widgets::clear_held_download_state(ctx);
        ctx.data_mut(|d| d.remove::<String>(egui::Id::unique("mobile-sheet-show-logged")));
    }
}

/// What a menu's switch row has to keep to, for the sheet's and the desktop menu's.
#[cfg(test)]
pub(super) mod switch_row_checks {
    use egui::{Event, Modifiers, PointerButton, Pos2, RawInput, Shape};

    use super::*;

    type Row = fn(&mut Ui, &str, &mut bool);

    struct Drawn {
        row: Rect,
        label: Rect,
        track: Rect,
        rows: usize,
        cut: bool,
    }

    fn draw(ctx: &egui::Context, row: Row, width: f32, label: &str, on: &mut bool, events: Vec<Event>) -> Drawn {
        let screen = Rect::from_min_size(Pos2::ZERO, vec2(800.0, 600.0));
        let mut area = Rect::NOTHING;
        let mut out = ctx.run_ui(RawInput { screen_rect: Some(screen), events, ..Default::default() }, |ui| {
            let max = Rect::from_min_size(pos2(20.0, 20.0), vec2(width, 500.0));
            let mut ui = ui.new_child(egui::UiBuilder::new().max_rect(max));
            row(&mut ui, label, on);
            area = ui.min_rect();
        });
        out.textures_delta.clear();
        let mut texts = out.shapes.iter().filter_map(|s| if let Shape::Text(t) = &s.shape { Some(t) } else { None });
        let text = texts.next().expect("a label");
        assert!(texts.next().is_none(), "one label");
        // The row's hover ground is as wide as the row; the switch's track isn't.
        let track = out.shapes.iter().find_map(|s| match &s.shape {
            Shape::Rect(r) if r.rect.width() < 60.0 => Some(r.rect),
            _ => None,
        });
        Drawn {
            row: area,
            label: Rect::from_min_size(text.pos, text.galley.size()).union(text.visual_bounding_rect()),
            track: track.expect("a switch"),
            rows: text.galley.rows.len(),
            cut: widgets::is_elided(&text.galley, label),
        }
    }

    /// `row`, `width` wide and `height` tall for a label of one line.
    pub fn check(row: Row, width: f32, height: f32) {
        let ctx = egui::Context::default();
        theme::install_fonts(&ctx, "", &[]);
        ctx.run_ui(RawInput::default(), |_| {}).textures_delta.clear();
        let fits = |label: &str| {
            let d = draw(&ctx, row, width, label, &mut false, vec![]);
            assert!(d.label.right() < d.track.left(), "{label:?} runs under its switch: {:?} {:?}", d.label, d.track);
            assert!(!d.cut, "{label:?} is cut short");
            assert!(d.row.contains_rect(d.label), "{label:?} leaves its row: {:?} {:?}", d.label, d.row);
            assert!((d.track.center().y - d.row.center().y).abs() < 1.0, "{label:?}: the switch is off the middle");
            d
        };

        let mut labels = crate::i18n::in_every_language("player-low-power", &[]);
        labels.extend(crate::i18n::in_every_language("settings-romanization", &[]));
        labels.extend(crate::i18n::in_every_language("player-translation", &[]));
        for language in crate::i18n::LANGUAGES {
            let name = crate::i18n::lyrics_name(language.lyrics);
            labels.extend(crate::i18n::in_every_language("player-translation-language", &[("language", name.as_ref())]));
        }
        for label in &labels {
            fits(label);
        }

        // Longer than any of them: Japanese, a word with no spaces, and right to left.
        for label in [
            "省電力モード（簡易背景・軽量アニメーション）と背景のぼかしの停止",
            "Energiesparmodusbenachrichtigungseinstellungenübersicht",
            "وضع توفير الطاقة مع خلفية بسيطة ورسوم متحركة خفيفة وبدون تمويه",
        ] {
            assert!(fits(label).rows > 1, "{label:?} wraps");
        }

        let short = fits("Short");
        assert_eq!((short.rows, short.row.height()), (1, height), "a label that fits keeps its row's height");

        // The whole of a taller row toggles, its last line too.
        let label = "Low power mode (simple background, light animation)";
        let tall = fits(label);
        assert!(tall.rows > 1 && tall.row.height() > height);
        let at = pos2(tall.row.left() + 20.0, tall.row.bottom() - 3.0);
        let button = |pressed| Event::PointerButton { pos: at, button: PointerButton::Primary, pressed, modifiers: Modifiers::NONE };
        let mut on = false;
        draw(&ctx, row, width, label, &mut on, vec![Event::PointerMoved(at)]);
        draw(&ctx, row, width, label, &mut on, vec![button(true)]);
        draw(&ctx, row, width, label, &mut on, vec![button(false)]);
        assert!(on, "a press on the last line toggles");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sub_sheets_return_to_now_playing_options_and_top_level_sheets_have_no_parent() {
        let track = Track { id: "vid1".into(), title: "Song".into(), ..Track::default() };
        for sub in [
            MobileSheet::LyricSource { track: track.clone() },
            MobileSheet::LyricsSettings { track: track.clone() },
        ] {
            match sub.parent() {
                Some(MobileSheet::NowPlayingOptions { track: parent_track }) => assert_eq!(parent_track.id, "vid1"),
                _ => panic!("expected NowPlayingOptions parent for {}", sub.variant_name()),
            }
        }
        for top in [
            MobileSheet::Song { track: track.clone(), album: None, liked: false, remove: None, remove_history: false, queued: None },
            MobileSheet::Collection {
                id: "PL1".into(),
                title: "P".into(),
                subtitle: String::new(),
                thumbs: vec![],
                is_album: false,
                owned: false,
                editable: false,
                saved: false,
            },
            MobileSheet::Artist { id: "UC1".into(), name: "A".into(), thumbs: vec![] },
            MobileSheet::Account,
            MobileSheet::NowPlayingOptions { track },
            MobileSheet::Tile {
                card: crate::model::Card {
                    title: "T".into(),
                    subtitle: String::new(),
                    thumbs: vec![],
                    target: Target::Playlist("PL1".into()),
                    round: false,
                    links: vec![],
                    album: None,
                },
            },
            MobileSheet::shelf("Home".into(), "Home".into()),
        ] {
            assert!(top.parent().is_none(), "top-level sheet {} must have no parent", top.variant_name());
        }
    }

    #[test]
    fn a_switch_rows_label_stays_clear_of_its_switch() {
        // A 360 pt window, less the sheet's margins (10) and its padding (16).
        switch_row_checks::check(sheet_switch_row, 360.0 - 2.0 * 10.0 - 2.0 * 16.0, 44.0);
    }

    #[test]
    fn shelf_sheet_carries_full_title_and_raw_hide_key_separately() {
        // The shown title is the full un-elided heading; the hide key is
        // the shelf's raw (pre-localisation) title. Substituting one for
        // the other would hide the wrong shelf or none at all.
        let sheet = MobileSheet::shelf("Listen again".to_owned(), "Listen again (raw)".to_owned());
        assert_eq!(sheet.variant_name(), "shelf");
        assert_eq!(sheet.shelf_hide_key(), Some("Listen again (raw)"));
        match &sheet {
            MobileSheet::Shelf { title, raw_title } => {
                assert_eq!(title, "Listen again");
                assert_eq!(raw_title, "Listen again (raw)");
            }
            _ => panic!("shelf sheet must stay a shelf sheet"),
        }
        // No other sheet hides a shelf.
        assert_eq!(MobileSheet::Account.shelf_hide_key(), None);
    }

    #[test]
    fn sheet_counts_open_only_toward_compact() {
        assert!(sheet_open(true, true));
        // Leaving Compact: fading out, not open, and not converted.
        assert!(!sheet_open(true, false));
        assert!(!sheet_open(false, true));
        assert!(!sheet_open(false, false));
    }

    #[test]
    fn sheet_drag_applies_1to1_downward_and_rubber_band_upward() {
        assert_eq!(apply_sheet_drag(50.0), 50.0);
        assert!((apply_sheet_drag(-100.0) - (-15.0)).abs() < 1e-4);
        assert!(!should_dismiss_sheet(40.0, 100.0));
        assert!(should_dismiss_sheet(75.0, 0.0));
        assert!(should_dismiss_sheet(20.0, 480.0));
        // A short, slow drag stays; a short flick still dismisses.
        assert!(!should_dismiss_sheet(70.0, 450.0));
        assert!(should_dismiss_sheet(10.0, 451.0));
    }

    #[test]
    fn sheet_drag_band_covers_the_header_buttons_but_not_the_body() {
        // Settings: grabber strip 16 + header row 56; the close and back
        // buttons sit at +28..+60 and +27..+61, inside the band, and the
        // body starts at the band's bottom edge.
        assert_eq!(SETTINGS_SHEET_DRAG_BAND_H, 16.0 + 56.0);
        const { assert!(SETTINGS_SHEET_DRAG_BAND_H >= 61.0) };
        // Common sheets: inner offset 26 + header row 54 + spacing 6 +
        // space 6 + divider 1; the close button (+36..+70) and the title
        // row (+26..+80) are inside, the quick tiles and lists below the
        // divider (from +93, content from +109) are not overlapped.
        assert_eq!(MOBILE_SHEET_DRAG_BAND_H, 26.0 + 54.0 + 6.0 + 6.0 + 1.0);
        const { assert!(MOBILE_SHEET_DRAG_BAND_H >= 80.0) };
        const { assert!(MOBILE_SHEET_DRAG_BAND_H <= 109.0) };
        let sheet = Rect::from_min_size(pos2(10.0, 100.0), vec2(400.0, 480.0));
        let band = sheet_drag_band(sheet, MOBILE_SHEET_DRAG_BAND_H);
        assert_eq!(band.min, sheet.min);
        assert_eq!(band.width(), sheet.width());
        assert_eq!(band.bottom(), sheet.top() + MOBILE_SHEET_DRAG_BAND_H);
        // A sheet shorter than the band keeps the band inside it.
        let short = Rect::from_min_size(pos2(0.0, 0.0), vec2(300.0, 50.0));
        assert_eq!(sheet_drag_band(short, MOBILE_SHEET_DRAG_BAND_H).height(), 50.0);
    }

    #[test]
    fn sheet_drag_return_glides_back_without_snapping() {
        assert_eq!(sheet_drag_return_y(60.0, 0.0, 0.26), 60.0);
        let mid = sheet_drag_return_y(60.0, 0.13, 0.26);
        assert!(mid > 0.0 && mid < 30.0, "eased out, past halfway by half time: {mid}");
        assert_eq!(sheet_drag_return_y(60.0, 0.26, 0.26), 0.0);
        assert_eq!(sheet_drag_return_y(60.0, 1.0, 0.26), 0.0);
        // Animations off: no glide at all.
        assert_eq!(sheet_drag_return_y(60.0, 0.0, 0.0), 0.0);
        // Grabbing again mid-glide continues from where it is drawn.
        let mut state = SheetDragState::default();
        state.begin_return(60.0, 10.0);
        assert!(state.returning(10.1, 0.26));
        assert!(!state.returning(10.3, 0.26));
        let grabbed = state.current_y(10.13, 0.26);
        state.hold(grabbed + 5.0);
        assert_eq!(state.current_y(10.13, 0.26), grabbed + 5.0);
        // The offset follows the pointer from its press origin, not the
        // frame's delta: arriving from far away in the press frame (a
        // bundled move) must not throw the sheet, and catching it
        // mid-glide keeps the caught offset as the base.
        let mut state = SheetDragState::default();
        state.drag_to(0.0, 522.0, 552.0);
        assert_eq!(state.y, 30.0);
        state.drag_to(30.0, 522.0, 567.0);
        assert_eq!(state.y, 45.0);
        state.begin_return(45.0, 20.0);
        let caught = state.current_y(20.13, 0.26);
        state.drag_to(caught, 600.0, 610.0);
        assert_eq!(state.y, caught + 10.0);
    }

    #[test]
    fn a_drag_from_a_header_button_does_not_click_it_but_a_tap_does() {
        use egui::{Event, Modifiers, PointerButton, RawInput};
        // The band is registered first (Sense::drag), the button after it
        // (Sense::click), as both sheets draw them.
        let ctx = egui::Context::default();
        let clicks = std::cell::Cell::new(0);
        let drags = std::cell::Cell::new(0);
        let mut time = 0.0;
        let mut frame = |events: Vec<Event>| {
            let raw = RawInput {
                screen_rect: Some(Rect::from_min_size(pos2(0.0, 0.0), vec2(400.0, 400.0))),
                time: Some(time),
                predicted_dt: 1.0 / 60.0,
                events,
                ..Default::default()
            };
            time += 1.0 / 60.0;
            let mut out = ctx.run_ui(raw, |ui| {
                let band = ui.interact(Rect::from_min_size(pos2(0.0, 0.0), vec2(400.0, 72.0)), egui::Id::unique("band-probe"), Sense::drag());
                if band.dragged() {
                    drags.set(drags.get() + 1);
                }
                let button = ui.interact(Rect::from_min_size(pos2(356.0, 28.0), Vec2::splat(32.0)), egui::Id::unique("close-probe"), Sense::click());
                if button.clicked() {
                    clicks.set(clicks.get() + 1);
                }
            });
            out.textures_delta.clear();
        };
        let button = |p, pressed| Event::PointerButton { pos: p, button: PointerButton::Primary, pressed, modifiers: Modifiers::NONE };
        frame(vec![]); // register the probe widgets
        // Drag down starting on the close button: the sheet follows, no click.
        frame(vec![Event::PointerMoved(pos2(372.0, 44.0)), button(pos2(372.0, 44.0), true)]);
        frame(vec![Event::PointerMoved(pos2(372.0, 84.0))]);
        frame(vec![Event::PointerMoved(pos2(372.0, 124.0))]);
        frame(vec![button(pos2(372.0, 124.0), false)]);
        assert!(drags.get() > 0, "the band must take the drag");
        assert_eq!(clicks.get(), 0, "the drag release must not click the button");
        // A plain tap on the button still clicks it.
        frame(vec![Event::PointerMoved(pos2(372.0, 44.0)), button(pos2(372.0, 44.0), true)]);
        frame(vec![button(pos2(372.0, 44.0), false)]);
        assert_eq!(clicks.get(), 1);
    }

    #[test]
    fn mark_sheet_opened_stamps_the_time_without_deadlocking() {
        // Regression for #21: reading `ctx.input` inside the `data_mut`
        // closure deadlocked on the context write lock, freezing the
        // app on every sheet opened through the pending queue.
        let ctx = egui::Context::default();
        let input = egui::RawInput { time: Some(12.5), ..Default::default() };
        let mut out = ctx.run_ui(input, |ui| {
            super::mark_sheet_opened(ui.ctx());
        });
        out.textures_delta.clear();
        let stamped = ctx.data(|d| d.get_temp::<f64>(egui::Id::unique("mobile-sheet-opened-at")));
        assert_eq!(stamped, Some(12.5));
    }
}
