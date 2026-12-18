//! Page bodies. Every page fades and slides in when navigated to.

use std::cell::RefCell;
use std::collections::HashSet;
use std::sync::atomic::Ordering;

use egui::{Align2, Color32, Rect, RichText, Sense, Ui, Vec2, pos2, vec2};

use super::arrive;
use super::widgets::{self, RowOpts, card, card_sized, chip, h_scroll, h_scroll_widths, named, paint_cover, pill, shelf_arrows, shelf_header, shelf_header_action, track_row};
use super::find::{ListFind, Sort};
use super::row_drag::{self, RowDrag};
use super::{Action, App, LibTab, Page, Selection};
use crate::backend::{ArtistReleaseLoad, Collection, PlaylistSort, SearchResults, SearchSection};
use crate::model::{Card, Link, ShelfKind, Target, Track};
use crate::theme::{self, icon};
use crate::ytm::{Scope, Spelling};

const CARD: f32 = 180.0;
const CARD_WIDE: f32 = 320.0;
const COMPACT_TILE_GAP: f32 = 8.0;
const COMPACT_TILE_TARGET: f32 = 150.0;
const COMPACT_TILE_MAX: f32 = 180.0;
const COMPACT_TILE_RADIUS: f32 = 10.0;

/// Compact Home geometry shared by the speed-dial tiles and the card shelves below
/// them, so both resize from the same virtual tile even when no speed dial is shown.
#[derive(Clone, Copy, Debug, PartialEq)]
struct CompactHomeLayout {
    avail_w: f32,
    columns: usize,
    tile: f32,
    grid_w: f32,
    shelf_side: f32,
}

fn compact_home_layout(avail_w: f32) -> CompactHomeLayout {
    let avail_w = if avail_w.is_finite() { avail_w.max(0.0) } else { 0.0 };
    let columns = (((avail_w + COMPACT_TILE_GAP) / (COMPACT_TILE_TARGET + COMPACT_TILE_GAP)).floor() as usize).max(3);
    let tile = ((avail_w - COMPACT_TILE_GAP * (columns - 1) as f32) / columns as f32).floor().clamp(0.0, COMPACT_TILE_MAX);
    let grid_w = tile * columns as f32 + COMPACT_TILE_GAP * (columns - 1) as f32;
    CompactHomeLayout { avail_w, columns, tile, grid_w, shelf_side: tile * 1.25 }
}

fn compact_speed_dial_pages(item_count: usize, columns: usize) -> usize {
    let total_slots = item_count.min(26) + 1; // +1 for the shuffle tile
    total_slots.div_ceil(columns.max(1) * 3).max(1)
}

fn compact_speed_dial_rows(total_slots: usize, columns: usize, pages: usize) -> usize {
    if pages > 1 { 3 } else { total_slots.div_ceil(columns.max(1)).clamp(1, 3) }
}

/// A Compact Home card shelf's picture size: square (a round artist card's diameter
/// included), or 16:9 for a widescreen video.
fn compact_card_size(c: &Card, widescreen: bool, shelf_side: f32) -> Vec2 {
    if !c.round && widescreen && matches!(&c.target, Target::Song(t) if t.has_video()) {
        vec2(shelf_side * 16.0 / 9.0, shelf_side)
    } else {
        Vec2::splat(shelf_side)
    }
}

/// The tile title scrim's vertical range and bottom alpha, as before; only the
/// drawing changes to the rounded picture wash.
fn compact_tile_scrim(tile: Rect) -> (egui::Rangef, f32) {
    (egui::Rangef::new(tile.top() + tile.height() * 0.48, tile.bottom()), 195.0 / 255.0)
}

/// The dice tile's three dots, as the phone draws them (`_DiceThreeDotsPainter`):
/// on the diagonal at 0.26 / 0.50 / 0.74 of the side, radius side x 0.105.
fn dice_dots(r: Rect) -> [(egui::Pos2, f32); 3] {
    let side = r.width().min(r.height());
    [0.26, 0.50, 0.74].map(|f| (pos2(r.left() + r.width() * f, r.top() + r.height() * f), side * 0.105))
}

/// The dice tile's face: the phone's radial gradient (centre at alignment
/// (0.75, -0.75), i.e. toward the top right) with the three dots on it.
/// No label, no shuffle icon. The gradient is a vertex-coloured grid
/// whose corners fade out at the tile's rounded corners.
fn paint_dice_tile(ui: &Ui, r: Rect) {
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    let (stops, dot) = if theme::light() {
        (
            [
                theme::lerp_color(theme::surface_fill(), accent, 0.16),
                theme::glass_panel(0.10),
                theme::surface_fill(),
            ],
            theme::with_alpha(theme::text(), 0.76),
        )
    } else {
        (
            [Color32::from_rgb(0x2B, 0x18, 0x22), Color32::from_rgb(0x14, 0x13, 0x1E), Color32::from_rgb(0x0A, 0x0A, 0x10)],
            Color32::from_rgb(0xD6, 0xD5, 0xEC),
        )
    };
    ui.painter().rect_filled(r, COMPACT_TILE_RADIUS, stops[2]);
    let center = pos2(r.left() + r.width() * 0.875, r.top() + r.height() * 0.125);
    let side = r.width().min(r.height()).max(1.0);
    const N: usize = 16;
    let mut mesh = egui::Mesh::default();
    for iy in 0..=N {
        for ix in 0..=N {
            let p = pos2(r.left() + r.width() * ix as f32 / N as f32, r.top() + r.height() * iy as f32 / N as f32);
            let t = (p.distance(center) / (side * 0.95)).clamp(0.0, 1.0);
            let c = if t < 0.5 { theme::lerp_color(stops[0], stops[1], t * 2.0) } else { theme::lerp_color(stops[1], stops[2], (t - 0.5) * 2.0) };
            // Fade the square grid out at the rounded corners.
            let q = vec2((p.x - r.center().x).abs() - (r.width() * 0.5 - COMPACT_TILE_RADIUS), (p.y - r.center().y).abs() - (r.height() * 0.5 - COMPACT_TILE_RADIUS));
            let d = q.x.max(q.y).max(0.0) + q.length().min(COMPACT_TILE_RADIUS) - COMPACT_TILE_RADIUS;
            let a = (1.0 - (d / 2.0).clamp(0.0, 1.0)).clamp(0.0, 1.0);
            mesh.colored_vertex(p, theme::with_alpha(c, a));
        }
    }
    for iy in 0..N {
        for ix in 0..N {
            let a = (iy * (N + 1) + ix) as u32;
            let b = a + 1;
            let c = a + (N + 1) as u32;
            mesh.add_triangle(a, b, c);
            mesh.add_triangle(b, c + 1, c);
        }
    }
    ui.painter().add(egui::Shape::mesh(mesh));
    for (c, radius) in dice_dots(r) {
        ui.painter().circle_filled(c, radius, dot);
    }
}

/// Compact artist page geometry: 14pt margins below the hero, the name
/// wrapping within them, and shelf cards at the Home shelf side for the
/// same content width. Non-Compact keeps the page's own margins and
/// `CARD` shelves, unchanged.
#[derive(Clone, Copy, Debug, PartialEq)]
struct CompactArtistGeom {
    pad: f32,
    content_w: f32,
    shelf_side: f32,
}

fn compact_artist_geom(w: f32, compact: bool) -> CompactArtistGeom {
    if compact {
        let content_w = (w - 28.0).max(0.0);
        CompactArtistGeom { pad: 14.0, content_w, shelf_side: compact_home_layout(content_w).shelf_side }
    } else {
        CompactArtistGeom { pad: 0.0, content_w: w, shelf_side: CARD }
    }
}

/// Compact tab-swipe (root tabs only): horizontal travel that locks the drag
/// to a tab swipe when it also beats the vertical travel by the ratio below.
/// The lock distance deliberately exceeds egui's default click distance
/// (`InputOptions::max_click_dist`, 6pt, not overridden by this app), so a
/// locked swipe's release is never delivered to the page as a click, while
/// the next ordinary tap still is. No separate click suppression is needed.
const TAB_SWIPE_AXIS_LOCK_PT: f32 = 12.0;
const TAB_SWIPE_AXIS_RATIO: f32 = 1.5;
/// Release travel, as a fraction of the page width, that confirms the switch.
const TAB_SWIPE_CONFIRM_FRACTION: f32 = 0.25;
/// Release speed (points/second, same direction as the travel) that confirms
/// the switch even under the distance fraction. Adjustable in 50pt/s steps
/// within 250..=1000 if the feel is off.
const TAB_SWIPE_FLICK_PT_PER_SEC: f32 = 500.0;
/// Furthest the page follows a drag past the first/last tab (rubber band).
const TAB_SWIPE_RUBBER_MAX_PT: f32 = 24.0;
/// Release speed is measured over this window before letting go.
const TAB_SWIPE_VELOCITY_WINDOW_SECS: f64 = 0.1;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum CompactDragAxis {
    #[default]
    Pending,
    Vertical,
    /// A nested horizontal region (or a sub-route) owns this drag.
    Yield,
    TabSwipe,
}

/// Axis lock for a Compact page drag. With a tab swipe allowed, a horizontal
/// lock needs `|dx| >= 12pt` and `|dx| > |dy| * 1.5`; a vertical lock keeps
/// the existing pseudo-swipe rule. Diagonal drags that satisfy neither stay
/// pending until one direction wins. Without a tab swipe (sub-route, nested
/// horizontal region, bottom chrome) the old behaviour is unchanged: past
/// 8pt the drag is vertical or yields.
fn compact_drag_axis(delta: Vec2, tab_swipe_allowed: bool) -> CompactDragAxis {
    if tab_swipe_allowed && delta.x.abs() >= TAB_SWIPE_AXIS_LOCK_PT && delta.x.abs() > delta.y.abs() * TAB_SWIPE_AXIS_RATIO {
        CompactDragAxis::TabSwipe
    } else if delta.length() > 8.0 && compact_vertical_lock(delta) {
        CompactDragAxis::Vertical
    } else if delta.length() > 8.0 && !tab_swipe_allowed {
        CompactDragAxis::Yield
    } else {
        CompactDragAxis::Pending
    }
}

/// Which root tab a released tab swipe lands on, if any. Dragging left goes to
/// the next tab, right to the previous; the ends never wrap. Confirmation is
/// distance (`|dx|` at least a quarter of the page width) or a same-direction
/// flick at the speed threshold with the axis already locked.
fn tab_swipe_target(current: usize, dx: f32, page_width: f32, vx: f32) -> Option<usize> {
    if dx == 0.0 || page_width <= 0.0 {
        return None;
    }
    let target = if dx < 0.0 { current.checked_add(1)? } else { current.checked_sub(1)? };
    if target > 2 {
        return None;
    }
    let by_distance = dx.abs() >= page_width * TAB_SWIPE_CONFIRM_FRACTION;
    let by_flick = dx.abs() >= TAB_SWIPE_AXIS_LOCK_PT && vx.abs() >= TAB_SWIPE_FLICK_PT_PER_SEC && vx.signum() == dx.signum();
    (by_distance || by_flick).then_some(target)
}

/// How far the page visually follows a tab drag: full travel towards a
/// neighbouring tab, resisted and capped at the ends. For a drag that
/// grabbed the page while a previous swipe was still settling (`base_dx`
/// is that grabbed visual offset, already
/// rubber-banded or mid-incoming when it was taken). The end cap must not
/// crush `base_dx`: at zero drag the page stays exactly where it was
/// grabbed, dragging further past the end only adds resisted travel up to
/// the larger of the rubber cap and the grabbed offset, and dragging back
/// follows in full. Without this, re-grabbing at an end snapped the page
/// from its settling offset down to the 24pt cap.
fn tab_swipe_display_dx_with_base(current: usize, base_dx: f32, drag_dx: f32) -> f32 {
    let raw = base_dx + drag_dx;
    let has_neighbour = (raw < 0.0 && current < 2) || (raw > 0.0 && current > 0);
    if raw == 0.0 || has_neighbour {
        return raw;
    }
    if base_dx != 0.0 && base_dx.signum() == raw.signum() {
        let followed = if drag_dx.signum() == raw.signum() {
            base_dx + drag_dx.signum() * (drag_dx.abs() * 0.4)
        } else {
            raw
        };
        let cap = TAB_SWIPE_RUBBER_MAX_PT.max(base_dx.abs());
        raw.signum() * followed.abs().min(cap)
    } else {
        // The drag crossed zero into the end direction: only the part past
        // zero is rubber-banded.
        raw.signum() * (raw.abs() * 0.4).min(TAB_SWIPE_RUBBER_MAX_PT)
    }
}

/// Release decision for a locked tab swipe: `(target tab, settle-from
/// offset, release-frame display offset)`. Confirmation uses only this
/// drag's own travel (`drag_dx`); `base_dx`, grabbed from a still-settling
/// swipe, is visual follow only and never counts towards the distance or
/// flick conditions, so re-grabbing a settling page and moving a little
/// cannot switch tabs.
///
/// On a confirmed switch the incoming tab is the page adjacent to where
/// the old page visually is at release (`visual_dx`, the base-inclusive
/// display offset), so it settles in from `visual_dx` shifted by one page
/// width against the drag direction, clamped to the incoming side's range
/// (`0..=page_width` dragging left, `-page_width..=0` dragging right):
/// dragging past a full page width lands it at 0, and a base grabbed far
/// towards the incoming side cannot push it past a full width out.
/// Otherwise the page settles back from where it visually is.
///
/// The release frame itself still draws the old page at `visual_dx`, not
/// at the settle-from offset: the incoming page only takes over (at its
/// settle offset, spatially continuous with the old page) from the next
/// frame. With animations off that next frame is already at rest, and the
/// release frame must not flash the old page back at full width either.
fn tab_swipe_release(current: usize, base_dx: f32, drag_dx: f32, page_width: f32, vx: f32) -> (Option<usize>, f32, f32) {
    let visual_dx = tab_swipe_display_dx_with_base(current, base_dx, drag_dx);
    match tab_swipe_target(current, drag_dx, page_width, vx) {
        Some(target) => {
            let raw = visual_dx - drag_dx.signum() * page_width;
            let settle_from = if drag_dx < 0.0 { raw.clamp(0.0, page_width) } else { raw.clamp(-page_width, 0.0) };
            (Some(target), settle_from, visual_dx)
        }
        None => (None, visual_dx, visual_dx),
    }
}

/// Whether a drag may take its origin from this frame: only the frame the
/// primary button went down, and only inside the region. A press that
/// started elsewhere (above the tile grid, outside the page, on chrome)
/// and drags into the region mid-drag never starts that region's drag:
/// the region it started in keeps owning the gesture.
fn drag_origin_on_press(primary_pressed: bool, pos: egui::Pos2, rect: Rect) -> Option<egui::Pos2> {
    (primary_pressed && rect.contains(pos)).then_some(pos)
}

/// Whether a press may start a tab swipe: root tabs only, outside nested
/// horizontal regions, and outside the top chrome (the glass top bar the
/// page runs under) and the bottom chrome (nav / mini player), whose
/// heights are the page insets.
fn tab_swipe_start_allowed(root_tab: Option<usize>, excluded: bool, pos: egui::Pos2, rect: Rect, insets: [f32; 2]) -> bool {
    root_tab.is_some() && !excluded && pos.y >= rect.top() + insets[0] && pos.y <= rect.bottom() - insets[1]
}

/// Horizontal release speed from pointer samples `(time, x)` in the window
/// before release. Too few samples to span half the window means no flick:
/// the speed is 0 rather than a whole-drag average.
fn tab_swipe_velocity(samples: &[(f64, f32)], release_time: f64, release_x: f32) -> f32 {
    let earliest = samples
        .iter()
        .filter(|(t, _)| *t >= release_time - TAB_SWIPE_VELOCITY_WINDOW_SECS && *t < release_time)
        .min_by(|a, b| a.0.total_cmp(&b.0));
    match earliest {
        Some(&(t, x)) if release_time - t >= TAB_SWIPE_VELOCITY_WINDOW_SECS / 2.0 => (release_x - x) / (release_time - t) as f32,
        _ => 0.0,
    }
}

/// The page offset while a released swipe settles back (or the incoming tab
/// settles in): eased from `from` to 0 over `duration`.
fn tab_swipe_settle_dx(from: f32, elapsed: f64, duration: f64) -> f32 {
    if duration <= 0.0 || elapsed >= duration {
        0.0
    } else {
        from * (1.0 - theme::ease_out((elapsed / duration).clamp(0.0, 1.0) as f32))
    }
}

/// State of one Compact page drag (vertical pseudo-swipe or tab swipe),
/// kept across frames in egui temp data.
#[derive(Clone, Debug, Default)]
struct CompactPageDrag {
    origin: Option<egui::Pos2>,
    axis: CompactDragAxis,
    start_scroll_y: f32,
    /// Root tab the drag started on; `None` on sub-routes.
    root_tab: Option<usize>,
    tab_swipe_allowed: bool,
    /// Page offset grabbed from a still-settling swipe, so re-grabbing the
    /// page mid-return does not jump.
    base_dx: f32,
    samples: Vec<(f64, f32)>,
    /// `(from_dx, start_time)` while the page settles after a release.
    settle: Option<(f32, f64)>,
}


pub fn page(app: &mut App, ui: &mut Ui, now: f64) {
    arrive::page(ui.ctx(), app.page_changed);
    // The structure on screen (#18): the source display's page fades and
    // slides out, the destination's in, switching at the fade-through
    // point. The source draws only — no clicks, no drag scrolling — and
    // the destination takes input from the switch on.
    let compact = app.compact_shown();
    let tier_source = app.tier_transitioning() && compact != app.compact_dest();
    if tier_source {
        ui.visuals_mut().disabled_alpha = 1.0;
        ui.disable();
    }
    let t = if theme::anim_off() { 1.0 } else { theme::ease_out(((now - app.page_changed) / theme::secs(if compact { 0.22 } else { 0.32 })) as f32) };
    let rise = if compact { 16.0 } else { app.look().app.page_rise_px } * (1.0 - t);
    if rise > 0.0 {
        ui.add_space(rise);
    }
    if t < 1.0 {
        // The fade-in finishes even when nothing else is drawing frames.
        ui.ctx().request_repaint();
    }
    ui.set_opacity((0.15 + 0.85 * t) * super::tier_page_alpha(app.tier_progress()));
    let page = app.page.clone();
    let insets = app.page_insets;
    let compact_bleed = compact && matches!(page, Page::Album(_) | Page::Playlist(_) | Page::Artist(_));
    if (page == Page::Home && app.look().app.scrollbar_home_hidden) || compact {
        let bar = &mut ui.spacing_mut().scroll;
        (bar.dormant_handle_opacity, bar.active_handle_opacity, bar.interact_handle_opacity) = (0.0, 0.0, 0.0);
    }
    // Each page (each album, each search) keeps its own scroll position.
    // A search's Show all too, so closing it goes back to where the results were.
    let area_salt = ("page", &page, app.search_all_shown());
    let mut area = egui::ScrollArea::vertical()
        .id_salt(area_salt)
        .auto_shrink(false);
    if compact {
        // Vertical cursor pseudo-swipe in Compact mode is handled below with an 8pt dead-zone,
        // `|dy| >= |dx| * 1.2` direction lock, inertia coasting, and pull-to-refresh so nested
        // horizontal strips and 3x3 speed-dial grids never conflict with vertical page scrolling.
        area = area.scroll_source(egui::scroll_area::ScrollSource {
            drag: egui::scroll_area::DragScroll::Never,
            mouse_wheel: true,
            scroll_bar: false,
        });
        // The page only ever scrolls vertically; pinning the horizontal offset
        // keeps a rightward tab-swipe follow from being cancelled by the
        // scroll area shifting to fit the translated content.
        area = area.horizontal_scroll_offset(0.0);
    }
    // At the window's right edge: clear of where it resizes the window.
    ui.spacing_mut().scroll.bar_outer_margin += super::titlebar::edge_inset();

    // Compact page drags: vertical pseudo-swipe + inertia coast + pull-to-refresh
    // (`raw pull >= 64pt` at top), and horizontal tab swipe between the root tabs.
    // The wheel, vertical drags, their inertia coast and a shelf's vertical
    // drag all drive the bottom-nav collapse/expand accumulation (the wheel
    // wins a frame they share, so nothing counts twice); keyboard arrows
    // and horizontal wheel input never switch tabs.
    let ptr_id = egui::Id::unique("compact-ptr-raw-dy");
    let vdrag_id = egui::Id::unique("compact-page-vdrag");
    let vcoast_id = egui::Id::unique("compact-page-vcoast");
    let vbounds_id = egui::Id::unique("compact-page-vbounds");
    let vanim_id = egui::Id::unique("compact-page-vanim");
    let mut ptr_raw_dy = if compact { ui.ctx().data(|d| d.get_temp::<f32>(ptr_id).unwrap_or(0.0)) } else { 0.0 };
    let mut held_scroll_y: Option<f32> = None;
    let mut upward_overscroll = false;
    let mut wheel_dy_for_nav = 0.0;
    // This frame's scroll movement came from a vertical drag or its
    // inertia coast (the shelf's own vertical drag marks itself in
    // `widgets`), so its `scroll_y` difference may feed the nav tracker.
    let mut drag_scroll_for_nav = false;
    let mut modal_open_for_nav = false;
    let prev_scroll_y = app.page_scroll_y;
    let mut tab_display_dx = 0.0;
    let mut tab_locked = false;
    let active_root_tab = match &page {
        Page::Home => Some(0),
        Page::Search(_) | Page::Explore | Page::NewReleases | Page::Mood(_) => Some(1),
        Page::Library(_) => Some(2),
        _ => None,
    };

    if compact && !tier_source {
        if !ui.ctx().input(|i| i.pointer.primary_down()) {
            widgets::set_nested_drag_active(ui.ctx(), false);
        }
        let modal_open = super::np_gesture::modal_or_popup_open(ui.ctx()) || app.settings_open || app.np_open;
        modal_open_for_nav = modal_open;
        let nested_drag = widgets::nested_drag_active(ui.ctx());
        let (last_rect, last_max_y) = ui
            .ctx()
            .data(|d| d.get_temp::<(Rect, f32)>(vbounds_id))
            .unwrap_or((ui.max_rect(), 0.0));
        let prev_y = app.page_scroll_y.clamp(0.0, last_max_y.max(0.0));
        let settle_duration = if theme::anim_off() { 0.0 } else { f64::from(0.24 * theme::speed()) };
        let mut st = ui
            .ctx()
            .data(|d| d.get_temp::<CompactPageDrag>(vdrag_id))
            .unwrap_or_default();
        // Where the page sits before this frame's input: a settling swipe's
        // remaining offset, which a new press can grab.
        let settle_dx_now = st.settle.map_or(0.0, |(from, since)| tab_swipe_settle_dx(from, now - since, settle_duration));
        if st.settle.is_some() && settle_dx_now == 0.0 {
            st.settle = None;
        }
        let (pressed, down, pos, latest_pos, vel_y) = ui.ctx().input(|i| {
            (i.pointer.primary_pressed(), i.pointer.primary_down(), i.pointer.interact_pos(), i.pointer.latest_pos(), i.pointer.velocity().y)
        });
        // On the frame a locked tab swipe is released, the old page is
        // still drawn at its pre-release visual offset; the settle (of the
        // incoming page, on a confirmed switch) only shows from the next
        // frame. See `tab_swipe_release`.
        let mut release_display_dx: Option<f32> = None;
        // Wheel travel counts for the nav only over the page itself: not over a
        // modal, the bottom chrome, or while a drag is in progress. Positive is
        // scrolling down; `smooth_scroll_delta` is positive scrolling up.
        let wheel_delta_y = ui.ctx().input(|i| i.smooth_scroll_delta.y);
        let wheel_area = Rect::from_min_max(
            pos2(last_rect.left(), last_rect.top() + insets[0]),
            pos2(last_rect.right(), (last_rect.bottom() - insets[1]).max(last_rect.top())),
        );
        if !modal_open && !down && latest_pos.is_some_and(|p| wheel_area.contains(p)) && wheel_delta_y.abs() > 0.5 {
            wheel_dy_for_nav = -wheel_delta_y;
            ui.ctx().data_mut(|d| d.remove::<f32>(vcoast_id));
            if prev_y <= 1.0 && wheel_delta_y > 4.0 {
                upward_overscroll = true;
            }
        }
        if modal_open || (nested_drag && st.axis != CompactDragAxis::TabSwipe) {
            // A nested horizontal region owns this drag (shelf, chips, tile
            // pager): the page neither scrolls nor switches tabs, and the drag
            // never chains into a tab switch at the region's end.
            if st.origin.is_some() && st.base_dx != 0.0 {
                st.settle = Some((st.base_dx, now));
            }
            st.origin = None;
            st.axis = CompactDragAxis::Pending;
            st.base_dx = 0.0;
            st.samples.clear();
            ptr_raw_dy = 0.0;
            ui.ctx().data_mut(|d| d.remove::<f32>(vcoast_id));
        } else if down {
            if let Some(p) = pos {
                if let Some(origin) = st.origin {
                    let d = p - origin;
                    if st.axis == CompactDragAxis::Pending {
                        st.axis = compact_drag_axis(d, st.tab_swipe_allowed);
                        if st.axis == CompactDragAxis::TabSwipe {
                            ui.ctx().data_mut(|d| d.remove::<f32>(vcoast_id));
                        }
                    }
                    st.samples.push((now, p.x));
                    st.samples.retain(|(t, _)| *t >= now - 0.2);
                    match st.axis {
                        CompactDragAxis::Vertical => {
                            drag_scroll_for_nav = true;
                            ui.ctx().data_mut(|d| d.remove::<f32>(vcoast_id));
                            if st.start_scroll_y <= 0.5 && d.y > 0.0 {
                                ptr_raw_dy = d.y.min(128.0);
                                if ptr_raw_dy > 16.0 {
                                    upward_overscroll = true;
                                }
                                held_scroll_y = Some(0.0);
                            } else {
                                ptr_raw_dy = 0.0;
                                held_scroll_y = Some((st.start_scroll_y - d.y).clamp(0.0, last_max_y.max(0.0)));
                            }
                        }
                        CompactDragAxis::TabSwipe => {
                            ptr_raw_dy = 0.0;
                            held_scroll_y = Some(st.start_scroll_y);
                            tab_locked = true;
                            ui.ctx().set_cursor_icon(egui::CursorIcon::Grabbing);
                        }
                        CompactDragAxis::Pending | CompactDragAxis::Yield => {}
                    }
                } else if let Some(origin) = drag_origin_on_press(pressed, p, last_rect) {
                    // Only the press frame itself may start a page drag: a
                    // press that began outside the page (or while a modal /
                    // nested region owned it) and drags in mid-gesture never
                    // starts one here.
                    // A tab swipe may only start on a root tab, outside nested
                    // horizontal regions and outside the top chrome (the glass
                    // top bar) and the bottom chrome (nav / mini player, whose
                    // own swipes live there). Seek bars and sliders sit in that
                    // chrome or in modal sheets, so they never start one either.
                    // Exclusion rects are stored at their resting place, so the
                    // press is tested against where the settling page visually
                    // is now, not where it will come to rest.
                    let excluded = widgets::compact_drag_excluded_at(ui.ctx(), p, settle_dx_now);
                    st = CompactPageDrag {
                        origin: Some(origin),
                        axis: CompactDragAxis::Pending,
                        start_scroll_y: prev_y,
                        root_tab: active_root_tab,
                        tab_swipe_allowed: tab_swipe_start_allowed(active_root_tab, excluded, p, last_rect, insets),
                        base_dx: settle_dx_now,
                        samples: vec![(now, p.x)],
                        settle: None,
                    };
                    ui.ctx().data_mut(|d| d.remove::<f32>(vcoast_id));
                }
            }
        } else {
            if st.origin.is_some() {
                match st.axis {
                    CompactDragAxis::Vertical => {
                        if compact_pull_refresh_triggered(ptr_raw_dy) {
                            app.refresh();
                        } else if vel_y.abs() > 24.0 && last_max_y > 1.0 {
                            let target = (prev_y - (vel_y * 0.28).clamp(-1800.0, 1800.0)).clamp(0.0, last_max_y);
                            ui.ctx().animate_value_with_time(vanim_id, prev_y, 0.0);
                            ui.ctx().data_mut(|d| d.insert_temp(vcoast_id, target));
                        }
                        if st.base_dx != 0.0 {
                            st.settle = Some((st.base_dx, now));
                        }
                    }
                    CompactDragAxis::TabSwipe => {
                        let release_x = latest_pos.map_or_else(|| st.samples.last().map_or(0.0, |s| s.1), |p| p.x);
                        let origin_x = st.origin.map_or(release_x, |o| o.x);
                        // Confirmation counts only this drag's travel; the
                        // grabbed settling offset (`base_dx`) is visual only.
                        let drag_dx = release_x - origin_x;
                        let vx = tab_swipe_velocity(&st.samples, now, release_x);
                        let page_width = last_rect.width();
                        let current = st.root_tab.unwrap_or(0);
                        let (target, settle_from, release_dx) = tab_swipe_release(current, st.base_dx, drag_dx, page_width, vx);
                        // This frame still shows the old page where the drag
                        // left it; the incoming page's settle starts next
                        // frame (already at rest with animations off).
                        release_display_dx = Some(release_dx);
                        if let Some(target) = target {
                            let target_page = match target {
                                0 => Page::Home,
                                1 => Page::Search(app.search_text.clone()),
                                _ => Page::Library(LibTab::Playlists),
                            };
                            app.actions.push(Action::Go(target_page));
                            // The next frame must come even when the settle
                            // starts at 0 or the release frame sits at 0.
                            ui.ctx().request_repaint();
                        }
                        st.settle = (settle_from != 0.0).then_some((settle_from, now));
                    }
                    CompactDragAxis::Pending | CompactDragAxis::Yield => {
                        if st.base_dx != 0.0 {
                            st.settle = Some((st.base_dx, now));
                        }
                    }
                }
                st.origin = None;
                st.axis = CompactDragAxis::Pending;
                st.base_dx = 0.0;
                st.samples.clear();
                ptr_raw_dy = 0.0;
            }
        }
        tab_display_dx = if let Some(dx) = release_display_dx {
            dx
        } else if tab_locked {
            let drag_dx = match (st.origin, pos) {
                (Some(origin), Some(p)) => p.x - origin.x,
                _ => 0.0,
            };
            tab_swipe_display_dx_with_base(st.root_tab.unwrap_or(0), st.base_dx, drag_dx)
        } else if st.origin.is_some() {
            st.base_dx
        } else {
            st.settle.map_or(0.0, |(from, since)| tab_swipe_settle_dx(from, now - since, settle_duration))
        };
        if st.settle.is_some() && tab_display_dx != 0.0 {
            ui.ctx().request_repaint();
        }
        widgets::set_compact_tab_swipe_offset(ui.ctx(), tab_display_dx);
        ui.ctx().data_mut(|d| {
            d.insert_temp(vdrag_id, st);
            d.insert_temp(ptr_id, ptr_raw_dy);
        });
        if let Some(y) = held_scroll_y {
            area = area.vertical_scroll_offset(y);
        } else if let Some(target) = ui.ctx().data(|d| d.get_temp::<f32>(vcoast_id)) {
            drag_scroll_for_nav = true;
            let v = ui.ctx().animate_value_with_time(vanim_id, target, 0.42 * theme::speed());
            area = area.vertical_scroll_offset(v);
            if (v - target).abs() < 0.5 {
                ui.ctx().data_mut(|d| d.remove::<f32>(vcoast_id));
            }
        }
    }

    // A header click's return to the top (#17): held at its offset each frame
    // until it arrives, unless the wheel or a drag on the page takes it back.
    // The wheel is this frame's own event, not the smooth delta still settling
    // from before the click, and a Compact drag or tab swipe already holding
    // the offset cancels it too.
    let mut scroll_top_arrived = false;
    let mut scroll_top_driving = false;
    if app.scroll_to_top.is_some() {
        let page_rect = ui.max_rect();
        let body = Rect::from_min_max(
            pos2(page_rect.left(), page_rect.top() + insets[0]),
            pos2(page_rect.right(), (page_rect.bottom() - insets[1]).max(page_rect.top())),
        );
        let cancel = held_scroll_y.is_some()
            || tab_locked
            || ui.ctx().input(|i| {
                let over_page = i.pointer.latest_pos().is_some_and(|p| body.contains(p));
                let wheel = i.events.iter().any(|e| matches!(e, egui::Event::MouseWheel { delta, .. } if delta.y != 0.0));
                let drag = i.pointer.primary_down()
                    && i.pointer.is_decidedly_dragging()
                    && i.pointer.press_origin().is_some_and(|p| body.contains(p));
                (wheel && over_page) || drag
            });
        if let Some((offset, arrived)) = app.scroll_to_top_step(now, cancel) {
            scroll_top_driving = true;
            area = area.vertical_scroll_offset(offset);
            scroll_top_arrived = arrived;
            if !arrived {
                ui.ctx().request_repaint();
            }
            // The return owns the offset: a Compact coast left over from before
            // the click would otherwise resume and fight it.
            ui.ctx().data_mut(|d| d.remove::<f32>(vcoast_id));
        }
    }

    // Dev hook: YTM_SCROLL=<px> pins the page scroll, for screenshots of lower sections.
    let dev_scroll_pin = super::dev_var("YTM_SCROLL").and_then(|v| v.parse::<f32>().ok());
    if let Some(y) = dev_scroll_pin {
        area = area.vertical_scroll_offset(y);
    }

    let out = area.show(ui, |ui| {
        if tab_display_dx.abs() > 0.01 {
            // The whole page follows the tab drag (or settles after it). The
            // child is translated but clipped to the viewport, so the page
            // slides under the chrome instead of pushing it.
            let viewport_clip = ui.clip_rect();
            let rect = ui.max_rect().translate(vec2(tab_display_dx, 0.0));
            ui.scope_builder(egui::UiBuilder::new().max_rect(rect), |ui| {
                ui.set_clip_rect(viewport_clip);
                page_body(app, ui, now, &page, insets, t, compact, compact_bleed, ptr_raw_dy);
            });
            return;
        }
        page_body(app, ui, now, &page, insets, t, compact, compact_bleed, ptr_raw_dy);
    });
    let scroll_y = out.state.clamped_offset().y;
    app.page_scrolled = scroll_y;
    app.page_scroll_y = scroll_y;

    if compact && !tier_source {
        let max_y = (out.content_size.y - out.inner_rect.height()).max(0.0);
        ui.ctx().data_mut(|d| d.insert_temp(vbounds_id, (out.inner_rect, max_y)));
        let prev_page_id = egui::Id::unique("compact-nav-prev-page");
        let prev_page = ui.ctx().data(|d| d.get_temp::<Page>(prev_page_id));
        let page_changed = prev_page.as_ref() != Some(&page);
        if page_changed {
            ui.ctx().data_mut(|d| {
                d.insert_temp(prev_page_id, page.clone());
                d.remove::<f32>(vcoast_id);
            });
        }
        let is_sub_route = active_root_tab.is_none();
        // Drag/coast scroll movement counts only when it really drove
        // this frame's offset: not under a modal, not while the header
        // return or a dev pin owns the offset, and not across a page
        // change (where the difference is another page's position).
        let drag_scroll = (drag_scroll_for_nav || widgets::shelf_vertical_scroll_active(ui.ctx(), now))
            && !modal_open_for_nav
            && !scroll_top_driving
            && dev_scroll_pin.is_none()
            && !page_changed;
        let dy = super::shell::nav_dy(wheel_dy_for_nav, scroll_y - prev_scroll_y, drag_scroll);
        app.mobile_nav_tracker.update(scroll_y, dy, upward_overscroll, page_changed, is_sub_route, active_root_tab);
        // Arriving at the top by a header click expands the nav, as reaching
        // it by scrolling up does; the return is not drag scroll, so it
        // says so itself, after the tracker.
        if scroll_top_arrived {
            app.mobile_nav_tracker.expand();
        }
    }

    // The selection bar rides the switch with the page: drawn only (no
    // input, no Escape) and faded with it in the source phase, instead of
    // vanishing at the flip and popping back at the switch point.
    selection_bar(app, ui.ctx(), &page, out.inner_rect, super::tier_page_alpha(app.tier_progress()), !tier_source);
    // Infinite scroll on home: fetch the next shelves when nearing the bottom.
    if page == Page::Home {
        let remaining = out.content_size.y - (out.state.clamped_offset().y + out.inner_rect.height());
        if let Some(h) = &mut app.home {
            // A failed fetch reports nothing (it's a quiet request): allow a retry later.
            if h.loading_more.is_some_and(|t| now - t > 20.0) {
                h.loading_more = None;
            }
            if remaining < 700.0 && h.loading_more.is_none()
                && let Some(token) = h.continuation.clone()
            {
                h.loading_more = Some(now);
                app.backend.request(crate::backend::Req::HomeMore(token, app.home_videos));
            }
        }
    }
}

/// The page content inside the scroll area, drawn at the scroll area's own
/// origin or translated sideways by a Compact tab swipe.
#[allow(clippy::too_many_arguments)]
fn page_body(app: &mut App, ui: &mut Ui, now: f64, page: &Page, insets: [f32; 2], t: f32, compact: bool, compact_bleed: bool, ptr_raw_dy: f32) {
    if !compact_bleed {
        let right_pad = if ui.available_width() < 600.0 { 12.0 } else { 20.0 };
        ui.set_max_width((ui.available_width() - right_pad).max(0.0));
        // Sections slide a little as the display switches (#18), settling
        // where they belong in the destination. The offset is nothing at
        // the flip and at the landing, so neither jumps.
        let tier_rise = super::tier_page_rise(app.tier_progress());
        ui.add_space(18.0 * (1.0 - t) + insets[0] + tier_rise);
    }
    if compact && ptr_raw_dy > 6.0 {
        let progress = (ptr_raw_dy / 64.0).clamp(0.0, 1.0);
        let h = (ptr_raw_dy * 0.55).min(46.0);
        let (pr, _) = ui.allocate_exact_size(vec2(ui.available_width(), h), Sense::hover());
        let c = pr.center();
        let col = theme::with_alpha(if progress >= 1.0 { app.accent_color() } else { theme::text_dim() }, progress);
        ui.painter().circle_stroke(c, 11.0, egui::Stroke::new(2.0, col));
        widgets::icon_at(ui, c, icon::HISTORY, 13.0, col);
    }
    // Choosing a match for a transferred song follows onto every page but the
    // transfer's own, so hunting the right version never looks like it lost the pick.
    if *page != Page::Transfer {
        super::transfer::pick_banner(app, ui);
    }
    match page {
        Page::Home => home(app, ui, now),
        Page::Explore => explore(app, ui, now),
        Page::NewReleases => new_releases(app, ui, now),
        Page::Mood(p) => mood(app, ui, p, now),
        Page::Search(q) => search(app, ui, q, now),
        Page::Album(id) | Page::Playlist(id) => collection(app, ui, id, now),
        Page::Artist(id) => artist(app, ui, id, now),
        Page::Library(tab) => library(app, ui, *tab, now),
        Page::Settings => {}
        Page::Transfer => super::transfer::page(app, ui, now),
        Page::Jam => super::jam::page(app, ui),
    }
    ui.add_space(40.0 + insets[1]);
}

/// What every song row needs from the app, gathered once per frame.
pub(super) struct Rows {
    current: widgets::PlayingSong,
    playing: bool,
    accent: Color32,
    now: f64,
    hide_explicit: bool,
    replays: bool,
    /// A match for a transferred song is being chosen: a song row picks its song.
    pub(super) transfer_pick: bool,
    /// Settings › Appearance › Artist column in song lists: on a wide list, the artists in a
    /// column of their own.
    pub(super) artist_column: bool,
}

impl Rows {
    pub(super) fn new(app: &App, now: f64) -> Self {
        Self {
            current: app.playing_song(),
            playing: app.audio.status.playing.load(Ordering::Relaxed),
            accent: app.accent_color(),
            now,
            hide_explicit: app.hide_explicit,
            replays: app.click_replays(),
            transfer_pick: app.xfer.picking.is_some(),
            artist_column: app.artist_column,
        }
    }

    /// What a song row's click does: plays, or picks its song while a transfer match is
    /// being chosen (that follows onto every page, its banner above).
    pub(super) fn play(&self, a: Action) -> Action {
        match super::actions::picked_track(&a) {
            Some(t) if self.transfer_pick => Action::TransferPick(t),
            _ => a,
        }
    }

    /// What a click on a song grid's row (Home, Explore, Related) does: starts its radio,
    /// or picks its song while a transfer match is being chosen, as a list's row does.
    pub(super) fn open_song(&self, t: Track) -> Action {
        if self.transfer_pick { Action::TransferPick(t) } else { Action::Open(Target::Song(t)) }
    }

    /// Rows a click doesn't play from as a list (the queue, Related): the song playing keeps its bars.
    pub(super) fn without_replay(mut self) -> Self {
        self.replays = false;
        self
    }

    /// `t` is listed: it isn't an explicit song while those are hidden.
    pub(super) fn shows(&self, t: &Track) -> bool {
        !(self.hide_explicit && t.explicit)
    }

    pub(super) fn opts(&self, liked: &HashSet<String>, t: &Track, number: Option<usize>, show_album: bool) -> RowOpts {
        RowOpts {
            number,
            show_album,
            plays_col: t.plays.is_some(),
            current: self.current.is(&t.id),
            playing: self.playing,
            accent: self.accent,
            time: self.now,
            liked: liked.contains(&t.id),
            added: None,
            pick: false,
            selected: None,
            remove: None,
            queue_remove: None,
            album_artists: false,
            replays: self.replays && self.current.is(&t.id),
            hidden: false,
            artist_col: false,
        }
    }
}

/// A page's data hasn't arrived: shimmering placeholders while it loads, a retry if the
/// request failed.
fn placeholder(app: &mut App, ui: &mut Ui, now: f64, rows: usize, card: f32) {
    if app.load_failed {
        // Offline: asked again quietly, less often the longer it lasts; reachable, it loads (#366).
        if app.offline {
            let mut next = *app.online_check.get_or_insert(now + app.online_wait);
            if now >= next {
                app.online_wait = (app.online_wait * 2.0).min(super::ONLINE_WAIT_MOST);
                next = now + app.online_wait;
                app.online_check = Some(next);
                app.backend.request(crate::backend::Req::Reachable);
            }
            ui.ctx().request_repaint_after(std::time::Duration::from_secs_f64((next - now).max(0.1)));
        }
        if app.offline {
            offline(app, ui);
            return;
        }
        ui.add_space(40.0);
        ui.add(egui::Label::new(RichText::new(crate::tr!("nav-load-failed")).color(theme::text_dim())).wrap());
        ui.add_space(12.0);
        if pill(ui, crate::tr!("ui-try-again"), None, false).clicked() {
            app.refresh();
        }
    } else {
        widgets::skeleton(ui, now, rows, card);
    }
}

/// A page that couldn't load because YouTube Music can't be reached: a centered block
/// that says so, with a retry and the way to the songs that still play. In the middle of
/// what's seen of the page, by the block's height last frame (it wraps with the width).
fn offline(app: &mut App, ui: &mut Ui) {
    let height_id = ui.scope_id().with("offline-height");
    let height = ui.ctx().data(|d| d.get_temp::<f32>(height_id)).unwrap_or(200.0);
    let room = ui.clip_rect().bottom() - app.page_insets[1] - ui.cursor().top();
    ui.add_space(((room - height) / 2.0).max(24.0));
    let top = ui.cursor().top();
    ui.vertical_centered(|ui| {
        let (rect, _) = ui.allocate_exact_size(vec2(56.0, 56.0), Sense::hover());
        super::vector::lucide(ui, super::vector::WIFI_OFF, rect.center(), 56.0, theme::text_dim());
        ui.add_space(18.0);
        let heading = if crate::proxy::in_use() { crate::tr!("nav-offline-proxy") } else { crate::tr!("nav-offline") };
        ui.label(RichText::new(heading).font(theme::bold(20.0)).color(theme::text()));
        ui.add_space(8.0);
        ui.add(egui::Label::new(RichText::new(super::offline_text(false)).color(theme::text_dim())).wrap());
    });
    ui.add_space(20.0);
    let (retry, downloads) = (crate::tr!("ui-try-again"), LibTab::Downloads.label());
    let gap = 8.0 + ui.spacing().item_spacing.x;
    let row = widgets::pill_width(ui, retry, None) + gap + widgets::pill_width(ui, downloads, Some(icon::DOWNLOAD));
    let bottom = ui.horizontal(|ui| {
        ui.add_space(((ui.available_width() - row) / 2.0).max(0.0));
        if pill(ui, retry, None, false).clicked() {
            app.refresh();
        }
        ui.add_space(8.0);
        if pill(ui, downloads, Some(icon::DOWNLOAD), false).clicked() {
            app.go(Page::Library(LibTab::Downloads));
        }
    }).response.rect.bottom();
    if (bottom - top - height).abs() > 0.5 {
        ui.ctx().data_mut(|d| d.insert_temp(height_id, bottom - top));
        ui.ctx().request_repaint();
    }
}

/// A page's main Play button. Shows Pause while this page's album / playlist / artist
/// is playing, and toggles instead of restarting when it's already loaded.
fn play_pill(ui: &mut Ui, acts: &mut Vec<Action>, target: &Target, start: impl FnOnce() -> Option<Action>) {
    let active = widgets::active_state(ui, target);
    let (label, glyph) = if active == Some(true) { (crate::tr!("ui-pause"), icon::PAUSE) } else { (crate::tr!("ui-play"), icon::PLAY) };
    // Under the button, placed once the button has said where it is.
    let shadow_at = ui.painter().add(egui::Shape::Noop);
    let resp = pill(ui, label, Some(glyph), true);
    if let Some([y, blur, a]) = crate::preset::active().app.header_play_shadow {
        let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
        let s = egui::epaint::Shadow { offset: [0, y as i8], blur: blur as u8, spread: 0, color: theme::with_alpha(accent, a) };
        ui.painter().set(shadow_at, s.as_shape(resp.rect, egui::CornerRadius::same((resp.rect.height() / 2.0) as u8)));
    }
    if resp.clicked() {
        if active.is_some() {
            acts.push(Action::TogglePlay);
        } else if let Some(action) = start() {
            acts.push(action);
        }
    }
}

/// A list's Play button: all of it from the top, in the order it's sorted on `page`.
fn play_all(find: &ListFind, page: &Page, tracks: &[Track]) -> Action {
    match find.sorted(page, tracks) {
        Some(order) => Action::PlayFound(order.iter().map(|&i| tracks[i].clone()).collect(), 0),
        None => Action::Play(tracks.to_vec(), 0),
    }
}

fn card_row(ui: &mut Ui, id: &str, title: &str, cards: &[Card], acts: &mut Vec<Action>) {
    release_card_row(ui, id, title, cards, acts, false);
}

fn card_row_sized(ui: &mut Ui, id: &str, title: &str, cards: &[Card], acts: &mut Vec<Action>, side: f32) {
    release_card_row_sized(ui, id, title, cards, acts, false, side);
}

/// [`card_row`] with Show all at the end of its heading: whether it was clicked.
fn card_row_show_all(ui: &mut Ui, id: &str, title: &str, cards: &[Card], acts: &mut Vec<Action>) -> bool {
    if cards.is_empty() {
        return false;
    }
    let g = arrive::group(ui, id);
    let ((l, r), all) = arrive::item(ui, g, 0, 10.0, |ui| shelf_header_action(ui, title, None, None, Some(shelf_arrows(ui, id, false)), Some(crate::tr!("nav-show-all")), None));
    let nudge = r as i32 - l as i32;
    h_scroll(ui, id, nudge, cards.len(), CARD, 18.0, |ui| {
        ui.spacing_mut().item_spacing.x = 18.0;
        for (i, c) in cards.iter().enumerate() {
            arrive::item(ui, g, 1 + i, 16.0, |ui| card(ui, c, CARD, false, None, acts));
        }
    });
    all
}

fn release_card_row(ui: &mut Ui, id: &str, title: &str, cards: &[Card], acts: &mut Vec<Action>, more: bool) -> bool {
    release_card_row_sized(ui, id, title, cards, acts, more, CARD)
}

fn release_card_row_sized(ui: &mut Ui, id: &str, title: &str, cards: &[Card], acts: &mut Vec<Action>, more: bool, side: f32) -> bool {
    if cards.is_empty() {
        return false;
    }
    let g = arrive::group(ui, id);
    let (l, r) = arrive::item(ui, g, 0, 10.0, |ui| shelf_header(ui, title, None, None, Some(shelf_arrows(ui, id, more))));
    let nudge = r as i32 - l as i32;
    h_scroll(ui, id, nudge, cards.len(), side, 18.0, |ui| {
        ui.spacing_mut().item_spacing.x = 18.0;
        for (i, c) in cards.iter().enumerate() {
            arrive::item(ui, g, 1 + i, 16.0, |ui| card(ui, c, side, false, None, acts));
        }
    }).1
}

/// Songs laid out in columns of `rows`, scrolling sideways (Quick picks). Clicking a
/// song starts its radio. Returns whether the arrows reached the end, where there can be
/// `more` to bring in.
#[allow(clippy::too_many_arguments)]
fn song_grid(ui: &mut Ui, rows_ctx: &Rows, liked: &HashSet<String>, acts: &mut Vec<Action>, id: &str, title: &str, strap: Option<&str>, tracks: &[Track], rows: usize, play_all: bool, more: bool, hide: Option<widgets::ShelfHide<'_>>) -> bool {
    let tracks: Vec<&Track> = tracks.iter().filter(|t| rows_ctx.shows(t)).collect();
    let g = arrive::group(ui, id);
    let action = (play_all && !tracks.is_empty()).then_some(crate::tr!("ui-play-all"));
    let ((l, r), play) = arrive::item(ui, g, 0, 10.0, |ui| shelf_header_action(ui, title, strap, None, Some(shelf_arrows(ui, id, more)), action, hide));
    if play {
        acts.push(Action::PlayAll(tracks.iter().copied().cloned().collect()));
    }
    let nudge = r as i32 - l as i32;
    // Columns of about 360 that fill the width exactly, as the shelf shows whole ones only.
    let avail = ui.available_width();
    let cols = ((avail + 16.0) / (360.0 + 16.0)).round().max(1.0);
    let col_w = ((avail + 16.0) / cols - 16.0).max(1.0);
    let mut picked = None;
    let (_, reached_end) = h_scroll(ui, id, nudge, tracks.len().div_ceil(rows.max(1)), col_w, 16.0, |ui| {
        ui.spacing_mut().item_spacing.x = 16.0;
        for (c, col) in tracks.chunks(rows.max(1)).enumerate() {
            ui.allocate_ui(vec2(col_w, rows as f32 * 60.0), |ui| {
                ui.set_width(col_w);
                ui.vertical(|ui| {
                    for (i, t) in col.iter().enumerate() {
                        let o = rows_ctx.opts(liked, t, None, false);
                        let resp = arrive::item(ui, g, 1 + c + i, 10.0, |ui| track_row(ui, t, &o, acts));
                        if widgets::row_activated(ui, &resp, rows_ctx.transfer_pick) {
                            picked = Some(c * rows + i);
                        }
                    }
                });
            });
        }
    });
    if let Some(i) = picked {
        acts.push(rows_ctx.open_song(Track::clone(tracks[i])));
    }
    reached_end
}

/// Where a song list lives: the page its selection belongs to, and whether it's your own
/// playlist (so songs can be taken out of it).
struct ListCtx<'a> {
    sel: &'a mut Selection,
    find: &'a ListFind,
    drag: &'a mut Option<RowDrag>,
    /// Rows can be dragged into another order.
    movable: bool,
    page: &'a Page,
    own: bool,
    /// The album the rows are of: rows by just its own artists leave their artist line
    /// out, and the rest link their credits through the album's own songs.
    album: Option<&'a Collection>,
}

/// A song is by the album's own artists (in any order), so its row needn't name them:
/// only features, compilations and the like show who's on each song. The same artist is
/// the same profile where both are linked, else the same name (in any case).
fn by_album_artists(song: &[Link], album: &[Link]) -> bool {
    let same = |a: &Link, b: &Link| match (&a.id, &b.id) {
        (Some(x), Some(y)) => x == y,
        _ => a.name.to_lowercase() == b.name.to_lowercase(),
    };
    !album.is_empty() && song.len() == album.len() && song.iter().all(|a| album.iter().any(|b| same(a, b)))
}

/// A row's artists: whether they're just the album's own (`album_artists`), and whether
/// they get a column of their own (`artist_col`). The column is for lists of many artists'
/// songs; an album's rows all keep them on the line under the title, features and
/// compilations too, the same on every row.
fn row_artists(song: &[Link], album: Option<&[Link]>, column: bool) -> (bool, bool) {
    (album.is_some_and(|a| by_album_artists(song, a)), column && album.is_none())
}

/// A long song list; only the rows on screen are built. Clicking one plays `tracks` from it,
/// or picks it while selecting: Ctrl-click picks one song, Shift-click a run of them.
#[allow(clippy::too_many_arguments)]
fn list(ui: &mut Ui, rows: &Rows, liked: &HashSet<String>, tracks: &[Track], show_album: bool, number: impl Fn(usize, &Track) -> Option<usize>, cx: ListCtx, acts: &mut Vec<Action>) {
    let ListCtx { sel, find, drag, movable, page, own, album } = cx;
    let shown = find.rows(page, tracks);
    let selecting = sel.on(page);
    let plays_col = tracks.iter().any(|t| t.plays.is_some());
    // Only the whole list in its own order has an order to change. Hidden explicit songs
    // aside: rows are dragged among the ones on show, then counted back in the whole list.
    let reordered = find.reordered(page);
    let movable = movable && !selecting && !find.searching(page) && !reordered;
    let n = shown.as_ref().map_or(tracks.len(), Vec::len);
    // Rows on show changing mid-drag (find typed into) make it another list: the drag ends.
    let (drag_list, top) = (egui::Id::unique(("list", page)).with(&shown), ui.cursor().top());
    let g = arrive::group(ui, ("list", page));
    widgets::visible_rows(ui, n, |ui, k| {
        let i = shown.as_ref().map_or(k, |s| s[k]);
        let t = &tracks[i];
        // Keyed on the song as well as the place: a song's open menu closes when the order
        // changes under it, instead of turning into another song's.
        ui.push_id(&t.id, |ui| {
            // Any song can be dragged onto a playlist in the sidebar.
            row_drag::grip(ui, drag, drag_list, k, t);
            let (album_artists, artist_col) = row_artists(&t.artists, album.map(|c| c.artists.as_slice()), rows.artist_column);
            let o = RowOpts {
                selected: selecting.then(|| sel.rows.contains(&i)),
                remove: own.then_some(widgets::PlaylistRemove::PageRow(i)),
                plays_col,
                album_artists,
                artist_col,
                ..rows.opts(liked, t, number(i, t), show_album)
            };
            let credit_video = album.map(|album| album.artist_credit_video(i, &t.id));
            let resp = arrive::item(ui, g, k, 10.0, |ui| widgets::track_row_with_artist_links(ui, t, &o, credit_video, acts));
            // A run of picks is of the rows on show, in their order on screen.
            let click = widgets::row_click(ui, &resp, rows.transfer_pick, selecting, sel.active);
            if sel.click(page, i, shown.as_deref(), click) {
                if let Some(s) = shown.as_ref().filter(|_| reordered || find.searching(page)) {
                    // What's on show plays, in its order. (Hidden explicit songs alone: the queue
                    // leaves those out.)
                    acts.push(rows.play(Action::PlayFound(s.iter().map(|&r| tracks[r].clone()).collect(), k)));
                } else {
                    acts.push(rows.play(Action::Play(tracks.to_vec(), i)));
                }
            }
        });
    });
    if !movable {
        row_drag::carry(ui, drag, drag_list);
    } else if let Some(d) = row_drag::feedback(ui, drag, drag_list, row_drag::Rows { top, first: 0, lowest: 0, end: n, accent: rows.accent, spaced: None }) {
        // Past the last row on show is the end of the whole list.
        let whole = |r: usize| shown.as_ref().map_or(r, |s| s.get(r).copied().unwrap_or(tracks.len()));
        acts.push(Action::PlaylistMove { from: whole(d.from), gap: whole(d.gap), id: d.id });
    }
}

/// The Sort button and the box that narrow a page's song list, against the right edge of
/// its row of buttons.
fn find_box_right(ui: &mut Ui, find: &mut ListFind, sel: &mut Selection, page: &Page, tracks: &[Track]) {
    find_tools(ui, find, sel, page, tracks, &[], false, false, &mut Vec::new(), true);
}

/// The Sort button, then the find box; `right`: against the right edge of the row. Your own
/// playlist (`saved` has its orders) gets YouTube Music's Sort, the rest the app's own;
/// `busy`: it can't be sorted for now; `sorting`: because a sort of it is under way.
#[allow(clippy::too_many_arguments)]
fn find_tools(ui: &mut Ui, find: &mut ListFind, sel: &mut Selection, page: &Page, tracks: &[Track], saved: &[PlaylistSort], busy: bool, sorting: bool, acts: &mut Vec<Action>, right: bool) {
    let layout = if right { egui::Layout::right_to_left(egui::Align::Center) } else { egui::Layout::left_to_right(egui::Align::Center) };
    // A row of its own height: on a line of its own (under the page's buttons) the rest of
    // the page's height would be taken, with the row centred in it.
    ui.allocate_ui_with_layout(vec2(ui.available_width(), 38.0), layout, |ui| {
        if right {
            find_field(ui, find, sel, page, tracks);
        }
        match page {
            Page::Playlist(id) if !saved.is_empty() => saved_sort_pill(ui, find, page, id, saved, busy, sorting, acts),
            _ => sort_pill(ui, find, page),
        }
        if !right {
            find_field(ui, find, sel, page, tracks);
        }
    });
}

/// What's looked for changing leaves no picks behind that can't be seen.
fn find_field(ui: &mut Ui, find: &mut ListFind, sel: &mut Selection, page: &Page, tracks: &[Track]) {
    if find.show(ui, page, tracks) && sel.page.as_ref() == Some(page) {
        sel.rows.clear();
        sel.anchor = None;
    }
}

/// The room [`sort_pill`] takes, at its widest.
const SORT_W: f32 = 175.0;

/// The orders `page`'s list can be shown in, its own order first. None for an album, which
/// keeps its track order.
fn sort_options(page: &Page) -> Vec<(Sort, &'static str)> {
    // Lists that come newest first can turn around. Loading YouTube Music's own sorts just to
    // look can't be used: past the first 100 songs its pages come back unsorted. (Your own
    // playlists use its menu instead, which saves the order: see `saved_sort_pill`.)
    let (own, newest_first) = match page {
        Page::Playlist(id) if id == super::LIKED_MUSIC => (crate::tr!("ui-recently-liked"), true),
        Page::Playlist(_) => (crate::tr!("ui-custom-order"), false),
        Page::Library(LibTab::Songs) => (crate::tr!("ui-recently-liked"), true),
        Page::Library(LibTab::Saved) => (crate::tr!("ui-recently-added"), true),
        Page::Library(LibTab::History) => (crate::tr!("ui-recently-played"), true),
        Page::Library(LibTab::Uploads) => (crate::tr!("ui-recently-added"), true),
        Page::Library(LibTab::Downloads) => (crate::tr!("ui-newest-first"), true),
        Page::Library(LibTab::Playlists | LibTab::Albums | LibTab::Artists | LibTab::Podcasts) => return vec![(Sort::Default, crate::tr!("ui-recent")), (Sort::Title, "A–Z"), (Sort::TitleDesc, "Z–A")],
        _ => return Vec::new(),
    };
    let mut options = vec![(Sort::Default, own)];
    if newest_first {
        options.push((Sort::Reversed, crate::tr!("ui-oldest-first")));
    }
    options.extend([(Sort::Title, crate::tr!("ui-title")), (Sort::Artist, crate::tr!("ui-artist")), (Sort::Album, crate::tr!("ui-album")), (Sort::Duration, crate::tr!("ui-duration"))]);
    options
}

/// A list's Sort button, with its orders in a menu. Away while the list is still coming in.
fn sort_pill(ui: &mut Ui, find: &mut ListFind, page: &Page) {
    let options = sort_options(page);
    if options.is_empty() || find.holding(page) {
        return;
    }
    let now = find.sort(page);
    let label = match options.iter().find(|(s, _)| *s == now && now != Sort::Default) {
        Some((_, name)) => tr!("ui-sort-by", name = *name),
        None => crate::tr!("ui-sort").to_owned(),
    };
    let resp = pill(ui, &label, None, false);
    widgets::menu_popup(&resp).show(|ui| {
        widgets::menu_body(ui, 190.0);
        for (s, name) in options {
            if widgets::menu_choice(ui, name, s == now) {
                find.set_sort(page, s);
            }
        }
    });
}

/// Your own playlist's Sort button: YouTube Music's orders, saved to the playlist as there,
/// which then loads again in the new order. Away while the list is still coming in.
#[allow(clippy::too_many_arguments)]
fn saved_sort_pill(ui: &mut Ui, find: &mut ListFind, page: &Page, id: &str, saved: &[PlaylistSort], busy: bool, sorting: bool, acts: &mut Vec<Action>) {
    if find.holding(page) {
        return;
    }
    // It comes in the order picked here: none of the app's own sorts on top.
    if find.sort(page) != Sort::Default {
        find.set_sort(page, Sort::Default);
    }
    // One sort at a time: what's ticked is stale until the playlist has loaded again.
    let label = match saved.iter().find(|s| s.on && !s.manual) {
        _ if sorting => crate::tr!("ui-sorting").to_owned(),
        Some(s) => tr!("ui-sort-by", name = s.name.as_str()),
        None => crate::tr!("ui-sort").to_owned(),
    };
    let resp = ui.add_enabled_ui(!busy, |ui| pill(ui, &label, None, false)).inner;
    widgets::menu_popup(&resp).show(|ui| {
        widgets::menu_body(ui, 190.0);
        for s in saved {
            if widgets::menu_choice(ui, &s.name, s.on) && !s.on {
                acts.push(Action::SortPlaylist(id.to_owned(), s.actions.clone()));
            }
        }
    });
}

/// A list page's "Select" button: turns select mode on and off.
fn select_pill(ui: &mut Ui, sel: &mut Selection, page: &Page) {
    let on = sel.on(page);
    if pill(ui, if on { crate::tr!("ui-done") } else { crate::tr!("ui-select") }, Some(icon::LIST_CHECKS), false).clicked() {
        if on { sel.clear() } else { sel.start(page) }
    }
}

/// The songs a page lists, and whether they're your own playlist's.
fn selectable<'a>(app: &'a App, page: &Page) -> Option<(&'a [Track], bool)> {
    match page {
        Page::Album(id) | Page::Playlist(id) => {
            app.opened(id).map(|o| &o.c).map(|c| (c.tracks.as_slice(), app.logged_in && c.owned && !c.is_album))
        }
        Page::Library(LibTab::Songs) => app.opened(super::LIKED_MUSIC).map(|o| (o.c.tracks.as_slice(), false)),
        Page::Library(LibTab::Saved) => app.opened(super::LIBRARY_SONGS).map(|o| (o.c.tracks.as_slice(), false)),
        Page::Library(LibTab::History) => app.history.as_deref().map(|h| (h, false)),
        Page::Library(LibTab::Uploads) => app.uploads.as_deref().map(|u| (u, false)),
        Page::Library(LibTab::Downloads) => app.downloads.as_deref().map(|d| (d, false)),
        _ => None,
    }
}

/// While selecting: a bar floating over the bottom of the page with what to do with the picks.
fn selection_bar(app: &mut App, ctx: &egui::Context, page: &Page, area: Rect, alpha: f32, interactive: bool) {
    if !app.selection.on(page) {
        return;
    }
    let Some((tracks, own)) = selectable(app, page) else { return };
    // With a list narrowed by find, "all" is what's on show.
    let shown = app.find.rows(page, tracks);
    let n = shown.as_ref().map_or(tracks.len(), Vec::len);
    // In the order on screen.
    let picked: Vec<Track> = match &shown {
        Some(s) => s.iter().filter(|i| app.selection.rows.contains(i)).map(|&i| tracks[i].clone()).collect(),
        None => app.selection.rows.iter().filter_map(|&i| tracks.get(i).cloned()).collect(),
    };
    let all = !picked.is_empty() && picked.len() == n;
    let all_liked = !picked.is_empty() && picked.iter().all(|t| app.liked.contains(&t.id));
    let unlike_target = all_liked.then(|| egui::Id::unique((page, picked.iter().map(|track| (&track.id, &track.stands_for)).collect::<Vec<_>>())));
    // Labelled buttons when there's room, icons with tooltips when the window is narrow.
    let wide = area.width() > 820.0;
    let button = |ui: &mut Ui, label: &str, glyph: char, primary: bool| {
        if wide { pill(ui, label, Some(glyph), primary) } else { widgets::icon_button(ui, glyph, 18.0, label, false) }
    };
    let mut acts = Vec::new();
    let mut toggle_all = false;
    let mut done = interactive && ctx.input(|i| i.key_pressed(egui::Key::Escape));
    egui::Area::new(egui::Id::unique("selection-bar"))
        .order(egui::Order::Foreground)
        .pivot(Align2::CENTER_BOTTOM)
        // Above a floating player bar the page runs under.
        .fixed_pos(pos2(area.center().x, area.bottom() - 18.0 - app.page_insets[1]))
        .interactable(interactive)
        .show(ctx, |ui| {
            ui.set_opacity(alpha.clamp(0.0, 1.0));
            if !interactive {
                ui.visuals_mut().disabled_alpha = 1.0;
                ui.disable();
            }
            egui::Frame::new()
                .fill(theme::menu_fill_solid())
                .corner_radius(ui.visuals().menu_corner_radius)
                .inner_margin(egui::Margin { left: 20, right: 10, top: 8, bottom: 8 })
                .shadow(egui::epaint::Shadow { offset: [0, 8], blur: 24, spread: 0, color: theme::shade(0.45) })
                .show(ui, |ui| {
                    ui.with_layout(egui::Layout::left_to_right(egui::Align::Center), |ui| {
                        ui.spacing_mut().item_spacing.x = 8.0;
                        let count = if picked.is_empty() { crate::tr!("ui-select-songs").to_owned() } else { tr!("ui-selected-count", count = picked.len()) };
                        ui.label(RichText::new(count).font(theme::semibold(14.0)).color(theme::text()));
                        ui.add_space(10.0);
                        if !picked.is_empty() {
                            if button(ui, crate::tr!("ui-add-playlist"), icon::LIST_PLUS, true).clicked() {
                                acts.push(Action::AddToPlaylist(picked.clone()));
                            }
                            if own && button(ui, crate::tr!("ui-remove-playlist"), icon::LIST_MINUS, false).clicked() {
                                acts.push(Action::RemoveFromPlaylist(app.selection.rows.iter().copied().collect()));
                            }
                            let rate = match unlike_target {
                                Some(target) => widgets::unlike_pill(ui, crate::tr!("ui-unlike"), wide, target),
                                None => button(ui, crate::tr!("ui-like"), icon::HEART, false).clicked(),
                            };
                            if rate {
                                acts.push(Action::LikeMany(picked.clone(), !all_liked));
                            }
                            if button(ui, crate::tr!("ui-add-queue"), icon::LIST_MUSIC, false).clicked() {
                                acts.extend(picked.iter().cloned().map(Action::Enqueue));
                            }
                            if !matches!(page, Page::Library(LibTab::Downloads)) && button(ui, crate::tr!("settings-download"), icon::DOWNLOAD, false).clicked() {
                                acts.push(Action::DownloadMany(None, String::new(), Some(picked.clone())));
                            }
                        }
                        toggle_all = button(ui, if all { crate::tr!("ui-select-none") } else { crate::tr!("ui-select-all") }, icon::LIST_CHECKS, false).clicked();
                        done |= widgets::icon_button(ui, icon::X, 18.0, crate::tr!("ui-done-selecting"), false).clicked();
                    });
                });
        });
    if toggle_all {
        let page = page.clone();
        app.selection.start(&page);
        if !all {
            app.selection.rows = shown.map_or_else(|| (0..n).collect(), |s| s.into_iter().collect());
        }
    }
    if done || !acts.is_empty() {
        app.selection.clear();
    }
    app.actions.extend(acts);
}

// ------------------------------------------------------------------ home

fn home(app: &mut App, ui: &mut Ui, now: f64) {
    let compact = app.compact_shown();
    // One geometry for the tiles, card shelves and skeletons on this page.
    // The shelf card size rides the display switch between the two
    // displays' sizes; the tile grid itself switches with the structure.
    let compact_layout = compact.then(|| compact_home_layout(ui.available_width()));
    let shelf_side = egui::lerp(CARD..=compact_home_layout(ui.available_width()).shelf_side, app.compact_t());
    if let Some(h) = &app.home
        && !h.chips.is_empty()
    {
        ui.add_space(6.0);
        let g = arrive::group(ui, "home-chips");
        if compact {
            widgets::h_scroll_touch(ui, "home-chips-h", |ui| {
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 8.0;
                    for (i, c) in h.chips.iter().enumerate() {
                        if arrive::item(ui, g, i, 6.0, |ui| chip(ui, browse_label(&c.title), c.selected)).clicked() {
                            let params = if c.selected { None } else { c.params.clone() };
                            app.actions.push(Action::HomeChip(params));
                        }
                    }
                });
            });
        } else {
            ui.horizontal_wrapped(|ui| {
                ui.spacing_mut().item_spacing = vec2(10.0, 10.0);
                for (i, c) in h.chips.iter().enumerate() {
                    if arrive::item(ui, g, i, 6.0, |ui| chip(ui, browse_label(&c.title), c.selected)).clicked() {
                        let params = if c.selected { None } else { c.params.clone() };
                        app.actions.push(Action::HomeChip(params));
                    }
                }
            });
        }
    }
    // A refresh keeps showing the current feed; the skeleton is only for an empty one.
    if app.home.as_ref().is_none_or(|h| app.home_loading && h.shelves.is_empty()) {
        placeholder(app, ui, now, 3, shelf_side);
        return;
    }
    let widescreen = app.home_videos && app.home_video_widescreen;
    let rows = Rows::new(app, now);
    let Some(h) = &app.home else { return };
    if h.shelves.is_empty() {
        ui.add_space(40.0);
        ui.label(RichText::new(crate::tr!("nav-empty")).color(theme::text_dim()));
    }
    let mut more_picks = None;
    let picks = crate::model::quick_picks(&h.shelves, app.locale.hl);
    // Tile candidates after Listen again: Quick picks first, then the other
    // home shelves in order (see `pin_tiles`).
    let track_card = |t: &Track| Card {
        title: t.title.clone(),
        subtitle: t.artist_line(),
        thumbs: t.thumbs.clone(),
        target: Target::Song(t.clone()),
        round: false,
        links: Vec::new(),
        album: t.album.as_ref().and_then(|a| a.id.clone()),
    };
    let mut tile_candidates: Vec<Card> = Vec::new();
    if compact {
        let shelf_cards = |s: &crate::model::Shelf, out: &mut Vec<Card>| match &s.kind {
            ShelfKind::Cards(cards) => out.extend(cards.iter().cloned()),
            ShelfKind::Songs { tracks, .. } => out.extend(tracks.iter().map(&track_card)),
        };
        if let Some(qi) = picks {
            shelf_cards(&h.shelves[qi], &mut tile_candidates);
        }
        for (i, s) in h.shelves.iter().enumerate() {
            if !s.speed_dial && Some(i) != picks {
                shelf_cards(s, &mut tile_candidates);
            }
        }
    }
    let pinned_keys: HashSet<String> = if app.pin_scope_ready() {
        app.pins.pins.iter().map(|p| p.key.clone()).collect()
    } else {
        HashSet::new()
    };
    // Pins with no Listen again shelf to sit in still show, at the top.
    if let Some(layout) = compact_layout
        && !app.home_mood
        && !pinned_keys.is_empty()
        && !h.shelves.iter().any(|s| s.speed_dial && !app.hidden_home.contains(&s.title))
    {
        let tiles = app.pin_tiles(&[], &tile_candidates);
        let playing = app.playing_id().map(str::to_owned);
        compact_speed_dial_3x3(ui, &mut app.actions, "home-tiles", crate::tr!("nav-listen-again"), None, None, &tiles, &pinned_keys, playing.as_deref(), layout, None);
    }
    // Each chip's feed scrolls on its own.
    let chip = h.chips.iter().find(|c| c.selected).map(|c| c.title.as_str());
    let mut hide_title = None;
    for (i, s) in h.shelves.iter().enumerate() {
        if app.hidden_home.contains(&s.title) {
            continue;
        }
        let mut hide = false;
        let id = format!("{:?}", ("home", i, &s.title, chip));
        let title = home_label(&s.title);
        match &s.kind {
            ShelfKind::Cards(cards) => {
                let cards: Vec<&Card> = cards.iter().filter(|c| !matches!(&c.target, Target::Song(t) if !rows.shows(t))).collect();
                if cards.is_empty() {
                    continue;
                }
                let (strap, thumb) = if s.own { (None, None) } else { (s.strapline.as_deref(), s.strap_thumb.as_deref()) };
                if s.speed_dial {
                    if let Some(layout) = compact_layout {
                        let listen: Vec<Card> = cards.iter().map(|c| (*c).clone()).collect();
                        let tiles = app.pin_tiles(&listen, &tile_candidates);
                        let playing = app.playing_id().map(str::to_owned);
                        compact_speed_dial_3x3(ui, &mut app.actions, &id, title, strap, thumb, &tiles, &pinned_keys, playing.as_deref(), layout, Some(widgets::ShelfHide { raw_title: &s.title, flag: &mut hide }));
                    } else {
                        speed_dial_shelf(ui, &app.liked, &mut app.actions, &id, title, strap, thumb, &cards, widescreen, Some(widgets::ShelfHide { raw_title: &s.title, flag: &mut hide }));
                    }
                } else {
                    cards_shelf(ui, &app.liked, &mut app.actions, &id, title, strap, thumb, &cards, widescreen, shelf_side, Some(widgets::ShelfHide { raw_title: &s.title, flag: &mut hide }));
                }
            }
            ShelfKind::Songs { tracks, rows: n, episodes } => {
                let more = picks == Some(i) && !h.picks_loading && !h.picks_expanded;
                if song_grid(ui, &rows, &app.liked, &mut app.actions, &id, title, s.strapline.as_deref(), tracks, *n, !*episodes, more, Some(widgets::ShelfHide { raw_title: &s.title, flag: &mut hide })) && more {
                    more_picks = tracks.last().map(|t| t.id.clone());
                }
            }
        }
        if hide {
            hide_title = Some(s.title.clone());
        }
    }
    if let Some(t) = hide_title {
        app.hidden_home.push(t);
    }
    let loading_more = h.loading_more.is_some();
    if let Some(seed) = more_picks
        && let Some(h) = &mut app.home
    {
        h.picks_loading = true;
        app.backend.request(crate::backend::Req::MoreQuickPicks(seed));
    }
    if loading_more {
        widgets::skeleton(ui, now, 1, shelf_side);
    }
}

/// A Home section's title as Home shows it.
fn home_label(title: &str) -> &str {
    match title {
        "Listen again" => tr!("nav-listen-again"),
        "Quick picks" => tr!("nav-quick-picks"),
        "Your mixes" => tr!("nav-your-mixes"),
        _ => browse_label(title),
    }
}

/// Card width for a shelf entry: 16:9 widescreen (`CARD_WIDE`) for videos when enabled,
/// otherwise square (`CARD`).
fn card_width(c: &Card, widescreen: bool) -> f32 {
    if widescreen && matches!(&c.target, Target::Song(t) if t.has_video()) { CARD_WIDE } else { CARD }
}

fn draw_card_row(ui: &mut Ui, liked: &HashSet<String>, acts: &mut Vec<Action>, g: Option<f64>, row: &[(usize, &Card, f32)], shelf_side: f32) {
    ui.spacing_mut().item_spacing.x = 18.0;
    for &(i, c, w) in row {
        let is_liked = matches!(&c.target, Target::Song(t) if liked.contains(&t.id));
        arrive::item(ui, g, 1 + i, 16.0, |ui| card_sized(ui, c, vec2(w, shelf_side), w > shelf_side, is_liked, None, acts));
    }
}

/// Cards scrolling sideways under a shelf's title. When `widescreen` is true, video
/// cards render in 16:9 alongside square cards, both `shelf_side` tall.
#[allow(clippy::too_many_arguments)]
fn cards_shelf(ui: &mut Ui, liked: &HashSet<String>, acts: &mut Vec<Action>, id: &str, title: &str, strap: Option<&str>, thumb: Option<&str>, cards: &[&Card], widescreen: bool, shelf_side: f32, hide: Option<widgets::ShelfHide<'_>>) {
    let g = arrive::group(ui, id);
    let (l, r) = arrive::item(ui, g, 0, 10.0, |ui| widgets::shelf_header_menu(ui, title, strap, thumb, Some(shelf_arrows(ui, id, false)), hide));
    let nudge = r as i32 - l as i32;
    let row: Vec<(usize, &Card, f32)> = cards.iter().enumerate().map(|(i, &c)| (i, c, compact_card_size(c, widescreen, shelf_side).x)).collect();
    let widths: Vec<f32> = row.iter().map(|(_, _, w)| *w).collect();
    h_scroll_widths(ui, id, nudge, &widths, 18.0, |ui| draw_card_row(ui, liked, acts, g, &row, shelf_side));
}

/// Compact speed-dial tile grid: at least 3 columns by 3 rows a page, more columns
/// as the width allows, 26 songs + 1 shuffle tile at most. Horizontal swipe paging
/// and dot indicators, as the mobile home screen's speed-dial section.
#[allow(clippy::too_many_arguments)]
fn compact_speed_dial_3x3(
    ui: &mut Ui,
    acts: &mut Vec<Action>,
    id: &str,
    title: &str,
    strap: Option<&str>,
    thumb: Option<&str>,
    cards: &[Card],
    pinned_keys: &HashSet<String>,
    playing_id: Option<&str>,
    layout: CompactHomeLayout,
    hide: Option<widgets::ShelfHide<'_>>,
) {
    let g = arrive::group(ui, id);
    let (_, history) = arrive::item(ui, g, 0, 10.0, |ui| {
        shelf_header_action(ui, title, strap, thumb, None, Some(crate::tr!("nav-history")), hide)
    });
    if history {
        acts.push(Action::Go(Page::Library(LibTab::History)));
    }
    let item_count = cards.len().min(26);
    // The dice tile follows the songs, when there is a song to pick.
    let has_dice = cards[..item_count].iter().any(|c| matches!(c.target, Target::Song(_)));
    let total_slots = item_count + usize::from(has_dice);
    let CompactHomeLayout { avail_w, columns, tile, grid_w, shelf_side: _ } = layout;
    let gap = COMPACT_TILE_GAP;
    let pages = if has_dice { compact_speed_dial_pages(item_count, columns) } else { total_slots.div_ceil(columns.max(1) * 3).max(1) };
    let page_id = egui::Id::unique(("compact-sd-page", id));
    let drag_id = egui::Id::unique(("compact-sd-drag", id));
    let stored_page = ui.ctx().data(|d| d.get_temp::<usize>(page_id).unwrap_or(0));
    let mut cur_page = stored_page.min(pages - 1);
    // A resize that adds columns can leave the stored page past the end; land on
    // the last page at once rather than animating in from off-screen.
    let page_clamped = stored_page != cur_page;
    if page_clamped {
        ui.ctx().data_mut(|d| d.insert_temp(page_id, cur_page));
    }
    let mut drag_x = ui.ctx().data(|d| d.get_temp::<f32>(drag_id).unwrap_or(0.0)).clamp(-grid_w * 0.65, grid_w * 0.65);

    let rows_on_page = compact_speed_dial_rows(total_slots, columns, pages);
    let grid_h = tile * rows_on_page as f32 + gap * (rows_on_page.saturating_sub(1)) as f32;

    // Use `Sense::hover()` so vertical drags over the 3x3 grid pass through to the enclosing page
    // ScrollArea (and when `pages == 1`, no dead drag area exists). Horizontal page swipes use
    // pointer-level axis lock (`|dx| >= |dy| * 1.2` past an 8pt dead-zone).
    let (box_r, _) = ui.allocate_exact_size(vec2(avail_w, grid_h), Sense::hover());
    if pages > 1 {
        // Tile paging owns horizontal drags here; they never chain into a
        // root-tab swipe at the last page.
        widgets::register_compact_drag_exclusion(ui.ctx(), box_r);
        let sd_st_id = drag_id.with("st");
        let mut st = ui
            .ctx()
            .data(|d| d.get_temp::<(Option<egui::Pos2>, u8)>(sd_st_id))
            .unwrap_or((None, 0));
        let modal_open = super::np_gesture::modal_or_popup_open(ui.ctx());
        let (pressed, down, pos) = ui.ctx().input(|i| (i.pointer.primary_pressed(), i.pointer.primary_down(), i.pointer.interact_pos()));
        if modal_open {
            if st.1 == 1 {
                widgets::set_nested_drag_active(ui.ctx(), false);
            }
            st = (None, 0);
            drag_x = 0.0;
        } else if down {
            if let Some(p) = pos {
                if let Some(origin) = st.0 {
                    let d = p - origin;
                    if st.1 == 0 && d.length() > 8.0 {
                        st.1 = if d.x.abs() >= d.y.abs() * 1.2 { 1 } else { 2 };
                    }
                    if st.1 == 1 {
                        widgets::set_nested_drag_active(ui.ctx(), true);
                        drag_x = d.x.clamp(-grid_w * 0.65, grid_w * 0.65);
                    }
                } else if let Some(origin) = drag_origin_on_press(pressed, p, box_r) {
                    // Only a press that started on the grid pages the tiles:
                    // dragging in from above (where a tab swipe owns the
                    // gesture) must not start tile paging mid-drag.
                    st = (Some(origin), 0);
                }
            }
        } else {
            if st.1 == 1 {
                widgets::set_nested_drag_active(ui.ctx(), false);
                if drag_x <= -42.0 && cur_page + 1 < pages {
                    cur_page += 1;
                } else if drag_x >= 42.0 && cur_page > 0 {
                    cur_page -= 1;
                }
                drag_x = 0.0;
            } else if drag_x.abs() > 0.1 {
                drag_x *= 0.7;
                ui.ctx().request_repaint();
            }
            st = (None, 0);
        }
        ui.ctx().data_mut(|d| {
            d.insert_temp(page_id, cur_page);
            d.insert_temp(drag_id, drag_x);
            d.insert_temp(sd_st_id, st);
        });
    }

    let anim_page = ui.ctx().animate_value_with_time(page_id.with("anim"), cur_page as f32, if page_clamped { 0.0 } else { 0.24 * theme::speed() });
    let stride = grid_w + 16.0;
    let origin_x = box_r.left() + (avail_w - grid_w) * 0.5;
    let clip_ui = ui.painter().with_clip_rect(box_r);
    let _ = clip_ui; // clipping applied via child Ui below
    let mut grid_ui = ui.new_child(egui::UiBuilder::new().max_rect(box_r));
    grid_ui.set_clip_rect(box_r);

    for p in 0..pages {
        let px = origin_x + (p as f32 - anim_page) * stride + drag_x;
        if px + grid_w < box_r.left() - 8.0 || px > box_r.right() + 8.0 {
            continue;
        }
        for slot in 0..columns * 3 {
            let idx = p * columns * 3 + slot;
            if idx >= total_slots {
                break;
            }
            let row = slot / columns;
            let col = slot % columns;
            let r = Rect::from_min_size(
                pos2(px + col as f32 * (tile + gap), box_r.top() + row as f32 * (tile + gap)),
                Vec2::splat(tile),
            );
            let is_shuffle = has_dice && idx == item_count;
            let resp = grid_ui
                .interact(r, grid_ui.scope_id().with(("sd-tile", id, idx)), Sense::click())
                .on_hover_cursor(egui::CursorIcon::PointingHand);
            if is_shuffle {
                // The phone's dice face: radial gradient and three dots,
                // no label or shuffle icon; the name lives on hover.
                let resp = named(resp, crate::tr!("ui-dice")).on_hover_text(crate::tr!("ui-dice"));
                paint_dice_tile(&grid_ui, r);
                grid_ui.painter().rect_stroke(r, COMPACT_TILE_RADIUS, egui::Stroke::new(1.0, theme::glass(0.18)), egui::StrokeKind::Inside);
                if resp.clicked() && drag_x.abs() < 8.0 {
                    // One of the shown songs, not the one playing, at once.
                    let roll = (grid_ui.ctx().input(|i| i.time) * 1000.0) as usize + grid_ui.ctx().cumulative_pass_nr() as usize;
                    if let Some(track) = crate::quick_access::dice_pick(&cards[..item_count], playing_id, roll) {
                        acts.push(Action::Play(vec![track.clone()], 0));
                    }
                }
            } else {
                let c = &cards[idx];
                widgets::paint_cover_fill_rounded(&grid_ui, r, &c.thumbs, COMPACT_TILE_RADIUS, 1.0, 0.0);
                // The same rounded outline as the cover, so no square black
                // corners are left outside the tile's bottom corners.
                let (scrim_ys, scrim_alpha) = compact_tile_scrim(r);
                super::shell::picture_wash(grid_ui.painter(), r, egui::CornerRadius::same(COMPACT_TILE_RADIUS as u8), COMPACT_TILE_RADIUS, scrim_ys, 0.0, scrim_alpha);
                let title_g = widgets::galley(&grid_ui, &c.title, theme::semibold(11.5), Color32::WHITE, (tile - 14.0).max(24.0));
                grid_ui.painter().galley(pos2(r.left() + 7.0, r.bottom() - title_g.size().y - 6.0), title_g, Color32::WHITE);
                // The pin badge, top-left, and the vertical … top-right: both
                // inside the tile's rounded corners, each hit only in its own
                // rect. The … opens the tile menu, as a right-click does.
                if pinned_keys.contains(&crate::quick_access::card_key(c)) {
                    let badge = pos2(r.left() + 15.0, r.top() + 15.0);
                    grid_ui.painter().circle_filled(badge, 11.0, theme::shade(0.62));
                    widgets::icon_at(&grid_ui, badge, icon::PIN, 12.0, Color32::WHITE);
                }
                let more_r = Rect::from_center_size(pos2(r.right() - 15.0, r.top() + 15.0), Vec2::splat(30.0));
                let more = grid_ui
                    .interact(more_r, grid_ui.scope_id().with(("sd-tile-more", id, idx)), Sense::click())
                    .on_hover_cursor(egui::CursorIcon::PointingHand);
                grid_ui.painter().circle_filled(more_r.center(), 11.0, theme::shade(0.45));
                widgets::icon_at(&grid_ui, more_r.center(), icon::ELLIPSIS_VERTICAL, 14.0, Color32::WHITE);
                let pointer = grid_ui.ctx().input(|i| i.pointer.interact_pos());
                // The tile's own response carries the click; the … rect
                // decides which menu it opens.
                if (more.clicked() || (resp.clicked() && pointer.is_some_and(|p| more_r.contains(p)))) && drag_x.abs() < 8.0 {
                    super::mobile_sheet::open(grid_ui.ctx(), super::mobile_sheet::MobileSheet::Tile { card: c.clone() });
                } else if resp.clicked() && drag_x.abs() < 8.0 && !pointer.is_some_and(|p| more_r.contains(p)) {
                    acts.push(Action::Open(c.target.clone()));
                } else if resp.secondary_clicked() {
                    super::mobile_sheet::open(grid_ui.ctx(), super::mobile_sheet::MobileSheet::Tile { card: c.clone() });
                }
            }
        }
    }

    if pages > 1 {
        ui.add_space(8.0);
        let (dots_r, _) = ui.allocate_exact_size(vec2(avail_w, 12.0), Sense::hover());
        let total_dots_w = (pages as f32) * 14.0;
        let mut dx = dots_r.center().x - total_dots_w * 0.5 + 7.0;
        for p in 0..pages {
            let active = p == cur_page;
            let dot_w = if active { 14.0 } else { 6.0 };
            let dr = Rect::from_center_size(pos2(dx, dots_r.center().y), vec2(dot_w, 6.0));
            let hit = Rect::from_center_size(pos2(dx, dots_r.center().y), vec2(18.0, 16.0));
            let resp = ui.interact(hit, ui.scope_id().with(("sd-dot", id, p)), Sense::click())
                .on_hover_cursor(egui::CursorIcon::PointingHand);
            ui.painter().rect_filled(dr, 3.0, if active { theme::text() } else { theme::glass(0.32) });
            if resp.clicked() {
                ui.ctx().data_mut(|d| d.insert_temp(page_id, p));
            }
            dx += 16.0;
        }
    }
    ui.add_space(10.0);
}

fn compact_vertical_lock(delta: Vec2) -> bool {
    delta.y.abs() >= delta.x.abs() * 1.2
}

fn compact_pull_refresh_triggered(raw_pull_dy: f32) -> bool {
    raw_pull_dy >= 64.0
}

/// The speed dial shelf: the same cards in two rows, so a page shows twice as many. Its
/// columns scroll sideways as one shelf, and its History opens Library › History. Its ⋮
/// hides the section like any other Home shelf. On a page too wide for two rows to reach
/// its edge the cards go in one row instead. With widescreen video cards on, a column
/// holds two videos or two square cards, so both rows share one scroll position and every
/// page stop is a whole column.
#[allow(clippy::too_many_arguments)]
fn speed_dial_shelf(ui: &mut Ui, liked: &HashSet<String>, acts: &mut Vec<Action>, id: &str, title: &str, strap: Option<&str>, thumb: Option<&str>, cards: &[&Card], widescreen: bool, hide: Option<widgets::ShelfHide<'_>>) {
    let g = arrive::group(ui, id);
    let ((l, r), history) = arrive::item(ui, g, 0, 10.0, |ui| {
        shelf_header_action(ui, title, strap, thumb, Some(shelf_arrows(ui, id, false)), Some(crate::tr!("nav-history")), hide)
    });
    if history {
        acts.push(Action::Go(Page::Library(LibTab::History)));
    }
    let nudge = r as i32 - l as i32;
    if !speed_dial_wide(cards, widescreen) {
        let rows = speed_dial_rows(cards.len(), widgets::shelf_visible(ui.available_width(), CARD, 18.0));
        h_scroll(ui, id, nudge, cards.len().div_ceil(rows), CARD, 18.0, |ui| {
            ui.spacing_mut().item_spacing.x = 18.0;
            for (col, stack) in cards.chunks(rows).enumerate() {
                ui.vertical(|ui| {
                    ui.set_width(CARD);
                    ui.spacing_mut().item_spacing.y = 18.0;
                    for (row, c) in stack.iter().enumerate() {
                        let is_liked = matches!(&c.target, Target::Song(t) if liked.contains(&t.id));
                        arrive::item(ui, g, 1 + col * rows + row, 16.0, |ui| card(ui, c, CARD, is_liked, None, acts));
                    }
                });
            }
        });
        return;
    }
    let columns = speed_dial_columns(cards, widescreen);
    let widths: Vec<f32> = columns.iter().map(|(w, _)| *w).collect();
    if !speed_dial_two_rows(&widths, ui.available_width(), 18.0) {
        let single: Vec<(usize, &Card, f32)> = cards.iter().enumerate().map(|(i, &c)| (i, c, card_width(c, widescreen))).collect();
        let widths: Vec<f32> = single.iter().map(|(_, _, w)| *w).collect();
        h_scroll_widths(ui, id, nudge, &widths, 18.0, |ui| draw_card_row(ui, liked, acts, g, &single, CARD));
        return;
    }
    h_scroll_widths(ui, id, nudge, &widths, 18.0, |ui| {
        ui.spacing_mut().item_spacing.x = 18.0;
        for (w, stack) in &columns {
            ui.vertical(|ui| {
                ui.set_width(*w);
                ui.spacing_mut().item_spacing.y = 18.0;
                for &i in stack {
                    let c = cards[i];
                    let is_liked = matches!(&c.target, Target::Song(t) if liked.contains(&t.id));
                    arrive::item(ui, g, 1 + i, 16.0, |ui| card_sized(ui, c, vec2(*w, CARD), *w > CARD, is_liked, None, acts));
                }
            });
        }
    });
}

/// The speed dial's rows: two, its columns of two cards (the last alone when the cards are
/// odd) paged whole, while those columns reach the page's edge. Where `visible` columns
/// would leave it short, one row, which does reach it or shows every card.
fn speed_dial_rows(cards: usize, visible: usize) -> usize {
    if cards.div_ceil(2) >= visible { 2 } else { 1 }
}

/// Whether the speed dial needs the widescreen layout: only with widescreen cards on and
/// a video among its cards. Otherwise it keeps its square columns.
fn speed_dial_wide(cards: &[&Card], widescreen: bool) -> bool {
    cards.iter().any(|c| card_width(c, widescreen) > CARD)
}

/// The widescreen speed dial's columns, as `(width, card indices)`: two videos stacked in
/// a wide column, two square cards in a square one, each column where its first card
/// falls. A card left without a partner of its shape goes in a column of its own at the
/// end, so no column mid-shelf has an empty half.
fn speed_dial_columns(cards: &[&Card], widescreen: bool) -> Vec<(f32, Vec<usize>)> {
    let mut columns: Vec<(f32, Vec<usize>)> = Vec::new();
    // The column waiting for a second card, square and wide.
    let mut open: [Option<usize>; 2] = [None, None];
    for (i, c) in cards.iter().enumerate() {
        let w = card_width(c, widescreen);
        let kind = usize::from(w > CARD);
        match open[kind].take() {
            Some(col) => columns[col].1.push(i),
            None => {
                open[kind] = Some(columns.len());
                columns.push((w, vec![i]));
            }
        }
    }
    let (pairs, lone): (Vec<_>, Vec<_>) = columns.into_iter().partition(|(_, stack)| stack.len() == 2);
    pairs.into_iter().chain(lone).collect()
}

/// Whether the widescreen speed dial's columns (`widths`) reach the page's edge (`full`
/// wide); on a wide page where two rows would end short, one row goes instead.
fn speed_dial_two_rows(widths: &[f32], full: f32, gap: f32) -> bool {
    let visible = widgets::shelf_visible(full, CARD, gap);
    let edge = visible as f32 * (CARD + gap) - gap;
    let row = if widths.is_empty() { 0.0 } else { widths.iter().sum::<f32>() + gap * (widths.len() - 1) as f32 };
    row + 1e-3 >= edge
}

// ------------------------------------------------------------------ explore

fn explore(app: &mut App, ui: &mut Ui, now: f64) {
    page_title(ui, crate::tr!("nav-explore"));
    if app.explore.is_none() {
        placeholder(app, ui, now, 2, CARD);
        return;
    }
    let rows = Rows::new(app, now);
    let Some(e) = &app.explore else { return };
    let new = if app.logged_in { crate::tr!("nav-new-releases-for-you") } else { crate::tr!("nav-new-releases") };
    // Show all where YouTube Music lists more than the row's pick of them.
    if e.new_all.len() > e.new_albums.len() {
        if card_row_show_all(ui, "ex-new", new, &e.new_albums, &mut app.actions) {
            app.actions.push(Action::Go(Page::NewReleases));
        }
    } else {
        card_row(ui, "ex-new", new, &e.new_albums, &mut app.actions);
    }
    if !e.top.is_empty() {
        song_grid(ui, &rows, &app.liked, &mut app.actions, "ex-top", crate::tr!("nav-top-songs"), None, &e.top, 4, true, false, None);
    }
    card_row(ui, "ex-charts", crate::tr!("nav-charts"), &e.charts, &mut app.actions);
    for g in &e.moods {
        mood_grid(ui, g, &mut app.actions);
    }
}

/// Explore's Show all for new releases: every new album and single YouTube Music lists,
/// in a grid.
fn new_releases(app: &mut App, ui: &mut Ui, now: f64) {
    page_title(ui, crate::tr!("nav-new-albums-singles"));
    if app.explore.is_none() {
        placeholder(app, ui, now, 3, CARD);
        return;
    }
    let Some(e) = &app.explore else { return };
    let acts = &mut app.actions;
    ui.add_space(14.0);
    let g = arrive::group(ui, "new-releases");
    ui.horizontal_wrapped(|ui| {
        ui.spacing_mut().item_spacing = vec2(20.0, 22.0);
        for (i, c) in e.new_all.iter().enumerate() {
            arrive::item(ui, g, i, 16.0, |ui| card(ui, c, CARD, false, None, acts));
        }
    });
}

/// Translate standard browse labels while keeping YouTube's titles and filter params intact.
pub(super) fn browse_label(title: &str) -> &str {
    match title {
        "Moods & genres" => tr!("nav-mood-genres"),
        "Podcasts" => tr!("nav-podcasts"),
        "Moods & moments" => tr!("mood-group-moments"),
        "Genres" => tr!("mood-group-genres"),
        "Autumn" => tr!("mood-autumn"),
        "Chill" => tr!("mood-chill"),
        "Commute" => tr!("mood-commute"),
        "Energize" => tr!("mood-energize"),
        "Feel good" => tr!("mood-feel-good"),
        "Focus" => tr!("mood-focus"),
        "Gaming" => tr!("mood-gaming"),
        "Party" => tr!("mood-party"),
        "Relax" => tr!("mood-relax"),
        "Romance" => tr!("mood-romance"),
        "Sad" => tr!("mood-sad"),
        "Sleep" => tr!("mood-sleep"),
        "Summer" => tr!("mood-summer"),
        "Winter" => tr!("mood-winter"),
        "Workout" => tr!("mood-workout"),
        "African" => tr!("genre-african"),
        "Arabic" => tr!("genre-arabic"),
        "Blues" => tr!("genre-blues"),
        "Bollywood & Indian" => tr!("genre-bollywood"),
        "Classical" => tr!("genre-classical"),
        "Country & Americana" => tr!("genre-country"),
        "Dance & electronic" => tr!("genre-dance"),
        "Decades" => tr!("genre-decades"),
        "Family" => tr!("genre-family"),
        "Folk & acoustic" => tr!("genre-folk"),
        "German hip-hop" => tr!("genre-german-hip-hop"),
        "German pop" => tr!("genre-german-pop"),
        "Hip-hop" => tr!("genre-hip-hop"),
        "Indie & alternative" => tr!("genre-indie"),
        "J-Pop" => tr!("genre-j-pop"),
        "Jazz" => tr!("genre-jazz"),
        "K-Pop" => tr!("genre-k-pop"),
        "Latin" => tr!("genre-latin"),
        "Mandopop & cantopop" => tr!("genre-mandopop"),
        "Metal" => tr!("genre-metal"),
        "Pop" => tr!("genre-pop"),
        "R&B & soul" => tr!("genre-rnb"),
        "Reggae & caribbean" => tr!("genre-reggae"),
        "Rock" => tr!("genre-rock"),
        "Schlager" => tr!("genre-schlager"),
        "Soundtracks & musicals" => tr!("genre-soundtracks"),
        "Throwback" => tr!("home-throwback"),
        "Song mixes" => tr!("home-song-mixes"),
        _ => title,
    }
}

/// A group of Moods & genres: its categories in as many columns as fit, each opening its page.
fn mood_grid(ui: &mut Ui, g: &crate::ytm::MoodGroup, acts: &mut Vec<Action>) {
    let arr = arrive::group(ui, ("moods", &g.title));
    arrive::item(ui, arr, 0, 10.0, |ui| shelf_header(ui, browse_label(&g.title), None, None, None));
    let gap = 14.0;
    let w = ui.available_width();
    let cols = ((w + gap) / (190.0 + gap)).floor().max(1.0);
    // A little under the exact share, so rounding never pushes the last one to a new line.
    let bw = ((w - gap * (cols - 1.0)) / cols - 0.5).max(60.0);
    ui.horizontal_wrapped(|ui| {
        ui.spacing_mut().item_spacing = vec2(gap, gap);
        for (i, m) in g.moods.iter().enumerate() {
            if arrive::item(ui, arr, 1 + i / 2, 10.0, |ui| mood_button(ui, m, bw)).clicked() {
                acts.push(Action::Go(Page::Mood(m.params.clone())));
            }
        }
    });
}

/// A category's button: its name, and the stripe of its own colour down the left edge.
fn mood_button(ui: &mut Ui, m: &crate::ytm::Mood, w: f32) -> egui::Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(w, 48.0), Sense::click());
    let title = browse_label(&m.title);
    let resp = named(resp, title).on_hover_cursor(egui::CursorIcon::PointingHand);
    if !ui.is_rect_visible(rect) {
        return resp;
    }
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.15);
    let radius = (crate::preset::active().chrome.radius * 0.4).clamp(4.0, 12.0) as u8;
    let p = ui.painter();
    p.rect_filled(rect, radius, theme::glass(0.08 + 0.06 * h));
    let [_, r, g, b] = m.color.to_be_bytes();
    let stripe = Rect::from_min_size(rect.min, vec2(6.0, rect.height()));
    p.rect_filled(stripe, egui::CornerRadius { nw: radius, sw: radius, ne: 0, se: 0 }, Color32::from_rgb(r, g, b));
    let font = theme::semibold(14.5);
    let y = rect.center().y - ui.fonts_mut(|f| f.row_height(&font)) / 2.0;
    widgets::text_at(ui, pos2(rect.left() + 20.0, y), title, font, theme::text(), w - 28.0);
    resp
}

/// A Moods & genres category: its shelves of playlists.
fn mood(app: &mut App, ui: &mut Ui, params: &str, now: f64) {
    let Some(m) = app.mood.as_ref().filter(|m| m.params == params) else {
        placeholder(app, ui, now, 3, CARD);
        return;
    };
    page_title(ui, browse_label(&m.title));
    let rows = Rows::new(app, now);
    for (i, s) in m.shelves.iter().enumerate() {
        let id = format!("{:?}", ("mood", i, &s.title, params));
        match &s.kind {
            ShelfKind::Cards(cards) => {
                let cards: Vec<&Card> = cards.iter().filter(|c| !matches!(&c.target, Target::Song(t) if !rows.shows(t))).collect();
                if !cards.is_empty() {
                    cards_shelf(ui, &app.liked, &mut app.actions, &id, &s.title, s.strapline.as_deref(), s.strap_thumb.as_deref(), &cards, false, CARD, None);
                }
            }
            ShelfKind::Songs { tracks, rows: n, episodes } => {
                song_grid(ui, &rows, &app.liked, &mut app.actions, &id, &s.title, s.strapline.as_deref(), tracks, *n, !*episodes, false, None);
            }
        }
    }
}

pub(super) fn page_title(ui: &mut Ui, title: &str) {
    ui.add_space(14.0);
    ui.label(RichText::new(title).font(theme::bold(34.0)).color(theme::text()));
}

// ------------------------------------------------------------------ search

fn search(app: &mut App, ui: &mut Ui, q: &str, now: f64) {
    let compact = app.compact_shown();
    if compact {
        ui.add_space(4.0);
        let avail_w = ui.available_width().max(180.0);
        let (bar_r, _) = ui.allocate_exact_size(vec2(avail_w, 42.0), Sense::hover());
        ui.painter().rect_filled(bar_r, 21.0, theme::glass(0.11));
        ui.painter().rect_stroke(bar_r, 21.0, egui::Stroke::new(1.0, theme::glass(0.16)), egui::StrokeKind::Inside);
        widgets::icon_at(ui, pos2(bar_r.left() + 18.0, bar_r.center().y), icon::SEARCH, 16.0, theme::text_dim());
        let clear_w = if app.search_text.is_empty() { 12.0 } else { 36.0 };
        let edit_r = Rect::from_min_max(pos2(bar_r.left() + 34.0, bar_r.top() + 5.0), pos2(bar_r.right() - clear_w, bar_r.bottom() - 5.0));
        let mut eui = ui.new_child(egui::UiBuilder::new().max_rect(edit_r).layout(egui::Layout::left_to_right(egui::Align::Center)));
        let resp = eui.add(
            egui::TextEdit::singleline(&mut app.search_text)
                .id(egui::Id::unique("compact-search-input"))
                .frame(egui::Frame::NONE)
                .hint_text(crate::tr!("nav-search-music"))
                .desired_width(edit_r.width()),
        );
        // Record this input's focus in the shared state, so a switch back
        // to PC knows the focus is here to hand over. A hand-over riding
        // the switch is taken only once Compact is the shown destination;
        // in the source phase this input draws only and consumes nothing.
        app.search_focused = resp.has_focus();
        if !app.tier_source() && app.search_refocus {
            resp.request_focus();
            app.search_refocus = false;
            app.search_focused = true;
        }
        if app.take_tier_search_refocus() {
            resp.request_focus();
            app.search_focused = true;
        }
        if !app.search_text.is_empty() {
            let cr = Rect::from_center_size(pos2(bar_r.right() - 20.0, bar_r.center().y), Vec2::splat(28.0));
            let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(cr));
            if !app.tier_source() && widgets::icon_button(&mut cui, icon::X, 15.0, crate::tr!("nav-clear-search"), false).clicked() {
                app.search_text.clear();
                app.search_refocus = true;
                if !q.is_empty() {
                    app.actions.push(Action::Go(Page::Search(String::new())));
                }
            }
        }
        if !app.tier_source() && (resp.lost_focus() || resp.has_focus()) && ui.ctx().input(|i| i.key_pressed(egui::Key::Enter)) {
            let trimmed = app.search_text.trim().to_owned();
            if !trimmed.is_empty() {
                app.actions.push(Action::Go(Page::Search(trimmed)));
            }
        }
        ui.add_space(6.0);
        if q.trim().is_empty() {
            // Mobile Search empty state: past searches + Explore shelves.
            let asked_id = egui::Id::unique("compact-search-explore-asked");
            if app.explore.is_none() && !app.load_failed && !ui.ctx().data(|d| d.get_temp::<bool>(asked_id).unwrap_or(false)) {
                ui.ctx().data_mut(|d| d.insert_temp(asked_id, true));
                app.backend.request(crate::backend::Req::Explore(app.preferred_artist_ids()));
            }
            if app.suggestions.0.is_empty() && !app.suggestions.1.is_empty() {
                widgets::h_scroll_touch(ui, "compact-recent-searches", |ui| {
                    ui.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = 8.0;
                        for s in app.suggestions.1.iter().take(10) {
                            if chip(ui, &s.text, false).clicked() {
                                app.search_text = s.text.clone();
                                app.actions.push(Action::Go(Page::Search(s.text.clone())));
                            }
                        }
                    });
                });
                ui.add_space(10.0);
            }
            explore(app, ui, now);
            return;
        }
    }
    // The pick banner draws above the page, in `page`; this page's rows pick for the match.
    let pick = app.xfer.picking.is_some();
    if let Some(section) = app.search_all_shown() {
        search_all(app, ui, q, section, pick, now);
        return;
    }
    if app.logged_in {
        scope_tabs(app, ui, q);
    }
    let scope = app.scope_for(q);
    if shown_results(&app.search, &app.scoped, q, scope).is_none() {
        placeholder(app, ui, now, 2, CARD);
        return;
    }
    let rows = Rows::new(app, now);
    // A song played from here starts its radio, as in YouTube Music, rather than the other
    // results queued after it; the one playing pauses or resumes.
    let current = app.playing_song();
    let play = |t: &Track| search_play(t, pick, &current);
    let Some(r) = shown_results(&app.search, &app.scoped, q, scope) else { return };
    // Songs, Videos and the shelves of YouTube Music's own picks open in full from their
    // Show all.
    let mut show_all: Option<SearchSection> = None;
    let acts = &mut app.actions;
    let liked = &app.liked;
    // Songs here can be dragged onto a playlist in the sidebar, but not into another order.
    let drag = &mut app.row_drag;
    let ids = |section: &str| egui::Id::unique(("search", section));
    // Each search's shelves scroll on their own: one scrolled for an earlier query
    // doesn't open scrolled here.
    let shelf = |name: &str| format!("s-{name}-{scope:?}-{q}");
    let tracks: Vec<&Track> = r.tracks.iter().filter(|t| rows.shows(t)).collect();
    let videos: Vec<&Track> = r.videos.iter().filter(|t| rows.shows(t)).collect();
    let episodes: Vec<&Track> = r.episodes.iter().filter(|t| rows.shows(t)).collect();
    // A list whose rows are all hidden (explicit ones, say) can still have more to show.
    let more = r.tracks_more.is_some() || r.videos_more.is_some();
    if !more && tracks.is_empty() && videos.is_empty() && r.artists.is_empty() && r.albums.is_empty() && r.playlists.is_empty() && r.community.is_empty() && r.podcasts.is_empty() && episodes.is_empty() {
        page_title(
            ui,
            match scope {
                Scope::Everywhere => crate::tr!("nav-no-results"),
                Scope::Library => crate::tr!("nav-no-library-results"),
                Scope::Uploads => crate::tr!("nav-no-upload-results"),
            },
        );
        return;
    }
    // The spelling the answer went by, as it says so.
    match &r.spelling {
        Some(Spelling::ShowingFor(words)) => {
            ui.add_space(6.0);
            ui.label(RichText::new(tr!("nav-showing-results-for", query = words.as_str())).font(theme::regular(14.0)).color(theme::text_dim()));
        }
        Some(Spelling::DidYouMean(words)) => {
            ui.add_space(6.0);
            let text = RichText::new(tr!("nav-did-you-mean", query = words.as_str())).font(theme::regular(14.0)).color(theme::text_dim());
            if ui.add(egui::Label::new(text).sense(Sense::click())).on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                acts.push(Action::Go(Page::Search(words.clone())));
            }
        }
        None => {}
    }
    ui.add_space(8.0);
    // YouTube Music's own Top result, unless it's a song or video that's hidden here.
    let hide_videos = app.hide_search_videos;
    let own_top = r.top.as_ref().filter(|c| match &c.target {
        Target::Song(t) => rows.shows(t) && !(hide_videos && t.video),
        _ => true,
    });
    // Without one (your library, your uploads): the first artist when the query names
    // one, otherwise the first song.
    let top_card = |ui: &mut Ui, acts: &mut Vec<Action>| {
        if let Some(top) = own_top {
            let liked_top = matches!(&top.target, Target::Song(t) if liked.contains(&t.id));
            top_result(ui, top, liked_top, pick, acts);
        } else if let Some(top) = r.artists.first().filter(|a| a.title.eq_ignore_ascii_case(q.trim())) {
            top_result(ui, top, false, false, acts);
        } else if let Some(t) = tracks.first().copied() {
            let c = Card {
                title: t.title.clone(),
                subtitle: format!("{} • {}", tr!("ui-song"), t.artist_line()),
                thumbs: t.thumbs.clone(),
                target: Target::Song(t.clone()),
                round: false,
                links: t.artists.clone(),
                album: None,
            };
            top_result(ui, &c, liked.contains(&t.id), pick, acts);
        }
    };
    let mut songs = |ui: &mut Ui, acts: &mut Vec<Action>| {
        ui.vertical(|ui| {
            ui.horizontal(|ui| {
                // The pill's height from the start, so the heading is centred beside it.
                if !pick && !tracks.is_empty() {
                    ui.set_min_height(38.0);
                }
                ui.label(RichText::new(crate::tr!("nav-songs")).font(theme::bold(24.0)));
                // A song played alone starts its radio; this plays the songs found, in order
                // (these and More songs), as a list does.
                if !pick && !tracks.is_empty() && pill(ui, crate::tr!("ui-play"), Some(icon::PLAY), true).clicked() {
                    acts.push(Action::PlayFound(tracks.iter().map(|&t| t.clone()).collect(), 0));
                }
                // Here when there's no More songs to put it on.
                if tracks.len() <= 4 && r.tracks_more.is_some() && show_all_pill(ui) {
                    show_all = Some(SearchSection::Songs);
                }
            });
            ui.add_space(8.0);
            let plays_col = tracks.iter().take(4).any(|t| t.plays.is_some());
            let g = arrive::group(ui, "search-songs");
            for (i, t) in tracks.iter().copied().take(4).enumerate() {
                // Its own scope, so a picked-up row dims alone.
                ui.push_id(i, |ui| {
                    row_drag::grip(ui, drag, ids("songs"), i, t);
                    let o = RowOpts { pick, plays_col, ..rows.opts(liked, t, None, false) };
                    let resp = arrive::item(ui, g, i, 10.0, |ui| track_row(ui, t, &o, acts));
                    if widgets::row_activated(ui, &resp, pick) {
                        acts.push(play(t));
                    }
                });
            }
            row_drag::carry(ui, drag, ids("songs"));
        });
    };
    // Songs beside it while there's room for their rows, else under it.
    if ui.available_width() >= TOP_RESULT_W + TOP_RESULT_GAP + SONGS_MIN_W {
        ui.horizontal_top(|ui| {
            top_card(ui, acts);
            ui.add_space(TOP_RESULT_GAP);
            songs(ui, acts);
        });
    } else {
        top_card(ui, acts);
        if !tracks.is_empty() || r.tracks_more.is_some() {
            ui.add_space(26.0);
            songs(ui, acts);
        }
    }
    if found_cards(ui, &shelf("artists"), crate::tr!("nav-artists"), &r.artists, &r.all_artists, acts) {
        show_all = Some(SearchSection::Artists);
    }
    if found_cards(ui, &shelf("albums"), crate::tr!("nav-albums"), &r.albums, &r.all_albums, acts) {
        show_all = Some(SearchSection::Albums);
    }
    if (!videos.is_empty() || r.videos_more.is_some()) && !app.hide_search_videos {
        ui.add_space(26.0);
        if search_heading(ui, crate::tr!("nav-videos"), videos.len() > VIDEOS_SHOWN || r.videos_more.is_some()) {
            show_all = Some(SearchSection::Videos);
        }
        ui.add_space(10.0);
        let plays_col = videos.iter().take(VIDEOS_SHOWN).any(|t| t.plays.is_some());
        for (i, t) in videos.iter().copied().take(VIDEOS_SHOWN).enumerate() {
            ui.push_id(("videos", i), |ui| {
                row_drag::grip(ui, drag, ids("videos"), i, t);
                let o = RowOpts { pick, plays_col, ..rows.opts(liked, t, None, false) };
                let resp = track_row(ui, t, &o, acts);
                if widgets::row_activated(ui, &resp, pick) {
                    acts.push(play(t));
                }
            });
        }
        row_drag::carry(ui, drag, ids("videos"));
    }
    if tracks.len() > 4 {
        ui.add_space(26.0);
        if search_heading(ui, crate::tr!("nav-more-songs"), r.tracks_more.is_some()) {
            show_all = Some(SearchSection::Songs);
        }
        ui.add_space(10.0);
        let plays_col = tracks.iter().skip(4).any(|t| t.plays.is_some());
        let g = arrive::group(ui, "search-more");
        for (i, t) in tracks.iter().copied().skip(4).enumerate() {
            ui.push_id(("more", i), |ui| {
                row_drag::grip(ui, drag, ids("more"), i, t);
                let o = RowOpts { pick, plays_col, ..rows.opts(liked, t, None, true) };
                let resp = arrive::item(ui, g, i, 10.0, |ui| track_row(ui, t, &o, acts));
                if widgets::row_activated(ui, &resp, pick) {
                    acts.push(play(t));
                }
            });
        }
        row_drag::carry(ui, drag, ids("more"));
    }
    if found_cards(ui, &shelf("pl"), crate::tr!("nav-playlists"), &r.playlists, &r.all_playlists, acts) {
        show_all = Some(SearchSection::Playlists);
    }
    card_row(ui, &shelf("community"), crate::tr!("nav-community-playlists"), &r.community, acts);
    card_row(ui, &shelf("podcasts"), crate::tr!("nav-podcasts"), &r.podcasts, acts);
    if !episodes.is_empty() {
        ui.add_space(26.0);
        ui.label(RichText::new(crate::tr!("nav-episodes")).font(theme::bold(24.0)));
        ui.add_space(10.0);
        for (i, t) in episodes.iter().copied().take(6).enumerate() {
            ui.push_id(("episodes", i), |ui| {
                row_drag::grip(ui, drag, ids("episodes"), i, t);
                let o = RowOpts { pick, ..rows.opts(liked, t, None, false) };
                let resp = track_row(ui, t, &o, acts);
                if widgets::row_activated(ui, &resp, pick) {
                    // An episode plays alone: a radio from it would queue songs after it.
                    acts.push(match play(t) {
                        Action::Open(Target::Song(t)) => Action::Play(vec![t], 0),
                        other => other,
                    });
                }
            });
        }
        row_drag::carry(ui, drag, ids("episodes"));
    }
    if show_all.is_some() {
        app.show_search_all(show_all);
    }
}

/// The videos the search page shows: Show all has the rest.
const VIDEOS_SHOWN: usize = 10;

/// What clicking a found song does: picking a transfer match picks it, the one playing
/// pauses or resumes, any other starts its radio.
fn search_play(t: &Track, pick: bool, current: &widgets::PlayingSong) -> Action {
    if pick {
        Action::TransferPick(t.clone())
    } else if current.is(&t.id) {
        Action::TogglePlay
    } else {
        Action::Open(Target::Song(t.clone()))
    }
}

fn show_all_pill(ui: &mut Ui) -> bool {
    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| pill(ui, crate::tr!("nav-show-all"), None, false).clicked()).inner
}

/// A search section's heading, with Show all at its end when there's more than it shows.
fn search_heading(ui: &mut Ui, title: &str, show_all: bool) -> bool {
    ui.horizontal(|ui| {
        ui.label(RichText::new(title).font(theme::bold(24.0)));
        show_all && show_all_pill(ui)
    })
    .inner
}

/// A search shelf of artists, albums or playlists. With `all` (every one found), `cards`
/// are the few YouTube Music's own answer ranked and the heading has a Show all: whether
/// it was clicked.
fn found_cards(ui: &mut Ui, id: &str, title: &str, cards: &[Card], all: &[Card], acts: &mut Vec<Action>) -> bool {
    if all.is_empty() || cards.is_empty() {
        card_row(ui, id, title, cards, acts);
        return false;
    }
    ui.add_space(26.0);
    let show_all = search_heading(ui, title, true);
    ui.add_space(12.0);
    let g = arrive::group(ui, id);
    h_scroll(ui, id, 0, cards.len(), CARD, 18.0, |ui| {
        ui.spacing_mut().item_spacing.x = 18.0;
        for (i, c) in cards.iter().enumerate() {
            arrive::item(ui, g, i, 16.0, |ui| card(ui, c, CARD, false, None, acts));
        }
    });
    show_all
}

/// A search's Show all for artists, albums or playlists: every one found, in a grid.
fn search_all_cards(app: &mut App, ui: &mut Ui, q: &str, scope: Scope, section: SearchSection) {
    let Some(r) = shown_results(&app.search, &app.scoped, q, scope) else { return };
    let (title, cards) = match section {
        SearchSection::Artists => (crate::tr!("nav-artists"), &r.all_artists),
        SearchSection::Albums => (crate::tr!("nav-albums"), &r.all_albums),
        SearchSection::Playlists => (crate::tr!("nav-playlists"), &r.all_playlists),
        SearchSection::Songs | SearchSection::Videos => return,
    };
    let acts = &mut app.actions;
    let mut close = false;
    ui.add_space(8.0);
    ui.horizontal(|ui| {
        ui.set_min_height(38.0);
        close = widgets::icon_button(ui, icon::CHEVRON_LEFT, 20.0, crate::tr!("nav-back"), false).clicked();
        ui.label(RichText::new(title).font(theme::bold(24.0)));
    });
    ui.add_space(14.0);
    let g = arrive::group(ui, ("search-all", section));
    ui.horizontal_wrapped(|ui| {
        ui.spacing_mut().item_spacing = vec2(20.0, 22.0);
        for (i, c) in cards.iter().enumerate() {
            arrive::item(ui, g, i, 16.0, |ui| card(ui, c, CARD, false, None, acts));
        }
    });
    if close {
        app.show_search_all(None);
    }
}

/// A search's Show all: every song or video found, the next page loading as the end of
/// the list comes near, until YouTube Music has no more.
fn search_all(app: &mut App, ui: &mut Ui, q: &str, section: SearchSection, pick: bool, now: f64) {
    let scope = app.scope_for(q);
    if shown_results(&app.search, &app.scoped, q, scope).is_none() {
        placeholder(app, ui, now, 2, CARD);
        return;
    }
    if matches!(section, SearchSection::Artists | SearchSection::Albums | SearchSection::Playlists) {
        search_all_cards(app, ui, q, scope, section);
        return;
    }
    let rows = Rows::new(app, now);
    let current = app.playing_song();
    let Some(r) = shown_results(&app.search, &app.scoped, q, scope) else { return };
    let (title, found, more, loading) = match section {
        SearchSection::Artists | SearchSection::Albums | SearchSection::Playlists => return,
        SearchSection::Songs => (crate::tr!("nav-songs"), &r.tracks, r.tracks_more.is_some(), r.tracks_more_loading),
        SearchSection::Videos => (crate::tr!("nav-videos"), &r.videos, r.videos_more.is_some(), r.videos_more_loading),
    };
    let found: Vec<&Track> = found.iter().filter(|t| rows.shows(t)).collect();
    let acts = &mut app.actions;
    let liked = &app.liked;
    let drag = &mut app.row_drag;
    let mut close = false;
    ui.add_space(8.0);
    ui.horizontal(|ui| {
        ui.set_min_height(38.0);
        if widgets::icon_button(ui, icon::CHEVRON_LEFT, 20.0, crate::tr!("nav-back"), false).clicked() {
            close = true;
        }
        ui.label(RichText::new(title).font(theme::bold(24.0)));
        if !pick && section == SearchSection::Songs && !found.is_empty() && pill(ui, crate::tr!("ui-play"), Some(icon::PLAY), true).clicked() {
            acts.push(Action::PlayFound(found.iter().map(|&t| t.clone()).collect(), 0));
        }
    });
    ui.add_space(10.0);
    let list = egui::Id::unique(("search-all", section));
    let plays_col = found.iter().any(|t| t.plays.is_some());
    let g = arrive::group(ui, ("search-all", section));
    for (i, t) in found.iter().copied().enumerate() {
        ui.push_id(i, |ui| {
            row_drag::grip(ui, drag, list, i, t);
            let o = RowOpts { pick, plays_col, ..rows.opts(liked, t, None, section == SearchSection::Songs) };
            let resp = arrive::item(ui, g, i, 10.0, |ui| track_row(ui, t, &o, acts));
            if widgets::row_activated(ui, &resp, pick) {
                acts.push(search_play(t, pick, &current));
            }
        });
    }
    row_drag::carry(ui, drag, list);
    // While there's another page, rows still to come end the list; the next page is
    // asked for once they're less than a screen away, one page at a time.
    let mut load = false;
    if more {
        let top = ui.cursor().top();
        widgets::skeleton_rows(ui, now, 2);
        let near = Rect::from_x_y_ranges(ui.max_rect().x_range(), top - 600.0..=ui.cursor().top());
        load = !loading && ui.is_rect_visible(near);
    }
    if close {
        app.show_search_all(None);
    } else if load {
        search_more(app, q, scope, section);
    }
}

/// Ask for the next page of a search's songs or videos, while there is one and none is
/// on its way.
fn search_more(app: &mut App, q: &str, scope: Scope, section: SearchSection) {
    // A blank query has no next page (and is never sent: it would draw a 400).
    if crate::backend::blank_query(q) {
        return;
    }
    // Only YouTube Music's own results come in pages.
    if scope != Scope::Everywhere {
        return;
    }
    let Some(r) = app.search.as_mut().filter(|r| r.query == q) else { return };
    let (more, loading) = match section {
        SearchSection::Songs => (&r.tracks_more, &mut r.tracks_more_loading),
        SearchSection::Videos => (&r.videos_more, &mut r.videos_more_loading),
        // These arrive whole.
        SearchSection::Artists | SearchSection::Albums | SearchSection::Playlists => return,
    };
    if let Some(token) = more.clone().filter(|_| !*loading) {
        *loading = true;
        app.backend.request(crate::backend::Req::SearchMore { query: q.to_owned(), scope, section, token });
    }
}

/// YT Music, Library and Uploads over a search's results, as on music.youtube.com: all of
/// YouTube Music, or only what's in your library or what you uploaded. Like the library's
/// tabs they swap in place, and the one shown refreshes.
fn scope_tabs(app: &mut App, ui: &mut Ui, q: &str) {
    let shown = app.scope_for(q);
    let compact = app.compact_shown();
    let mut picked = None;
    ui.add_space(6.0);
    let draw_chips = |ui: &mut Ui, picked: &mut Option<Scope>| {
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 10.0;
            for (scope, label) in [(Scope::Everywhere, "YT Music"), (Scope::Library, crate::tr!("nav-library")), (Scope::Uploads, crate::tr!("nav-uploads"))] {
                if chip(ui, label, scope == shown).clicked() {
                    *picked = Some(scope);
                }
            }
        });
    };
    if compact {
        widgets::h_scroll_touch(ui, "search-scope-chips", |ui| draw_chips(ui, &mut picked));
    } else {
        draw_chips(ui, &mut picked);
    }
    ui.add_space(6.0);
    match picked {
        Some(scope) if scope == shown => app.refresh(),
        Some(scope) => {
            app.search_scope = (q.to_owned(), scope);
            app.page_loaded();
        }
        None => {}
    }
}

/// The results of the search tab shown, once they're in.
fn shown_results<'a>(search: &'a Option<SearchResults>, scoped: &'a [SearchResults], q: &str, scope: Scope) -> Option<&'a SearchResults> {
    match scope {
        Scope::Everywhere => search.as_ref().filter(|r| r.query == q),
        _ => scoped.iter().find(|r| r.query == q && r.scope == scope),
    }
}

/// The Top result card's width, and the gap after it when Songs are beside it.
const TOP_RESULT_W: f32 = 420.0;
const TOP_RESULT_GAP: f32 = 24.0;
/// The narrowest Songs column shown beside Top result: below it, Songs go under it.
const SONGS_MIN_W: f32 = 320.0;

/// `pick`: choosing a transfer match, so clicking a song picks it.
fn top_result(ui: &mut Ui, c: &Card, liked: bool, pick: bool, acts: &mut Vec<Action>) {
    ui.vertical(|ui| {
        ui.label(RichText::new(crate::tr!("nav-top-result")).font(theme::bold(24.0)));
        ui.add_space(8.0);
        // Narrower in a window too narrow for it.
        let w = ui.available_width().clamp(260.0, TOP_RESULT_W);
        let (rect, resp) = ui.allocate_exact_size(vec2(w, 236.0), Sense::click());
        let resp = named(resp, &c.title).on_hover_cursor(egui::CursorIcon::PointingHand);
        let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), widgets::pointer_on(&resp), 0.2);
        ui.painter().rect_filled(rect, theme::corner(14.0), theme::glass(0.07 + 0.05 * h));
        let img = Rect::from_min_size(rect.min + vec2(20.0, 20.0), Vec2::splat(110.0));
        paint_cover(ui, img, &c.thumbs, if c.round { 55.0 } else { theme::card_radius() }, 1.0);
        let x = rect.left() + 20.0;
        widgets::text_at(ui, pos2(x, img.bottom() + 16.0), &c.title, theme::bold(26.0), theme::text(), rect.width() - 40.0);
        // The subtitle stops short of the play button, which sits on its line.
        widgets::linked_text(ui, pos2(x, img.bottom() + 52.0), &c.subtitle, &c.links, theme::regular(14.0), theme::text_dim(), rect.width() - 20.0 - 82.0, acts);
        // Floating play button
        let pc = rect.right_bottom() + vec2(-44.0, -44.0 + 6.0 * (1.0 - h));
        let pr = Rect::from_center_size(pc, Vec2::splat(52.0));
        let active = widgets::active_state(ui, &c.target);
        // A song's: Alt held over it plays a bit of its hook (hook_preview), bars on its cover.
        if let Target::Song(t) = &c.target
            && super::hook_preview::row(ui, t, widgets::pointer_on(&resp) && active.is_none())
        {
            ui.painter().rect_filled(img, theme::card_radius(), theme::shade(0.45));
            widgets::equalizer(ui, img.shrink(32.0), ui.input(|i| i.time), true, Color32::WHITE);
        }
        let playing = active == Some(true);
        let label = if playing { tr!("player-pause-item", title = c.title.as_str()) } else { tr!("player-play-item", title = c.title.as_str()) };
        let p = named(ui.interact(pr, resp.id.with("play"), Sense::click()), &label).on_hover_cursor(egui::CursorIcon::PointingHand);
        ui.painter().circle_filled(pc, 26.0, theme::with_alpha(Color32::WHITE, 0.4 + 0.6 * h));
        widgets::play_pause_glyph(ui, pc, 10.0, Color32::from_gray(15), playing);
        let behavior = if matches!(c.target, Target::Song(_)) { egui::PopupCloseBehavior::CloseOnClickOutside } else { egui::PopupCloseBehavior::CloseOnClick };
        // Right-click anywhere on the card opens its menu, even over the play button or a linked name.
        widgets::right_click_menu(&resp)
            .close_behavior(behavior)
            .show(|ui| widgets::card_menu_contents(ui, c, liked, None, acts));
        if p.clicked() {
            acts.push(match &c.target {
                _ if active.is_some() => Action::TogglePlay,
                Target::Song(t) => Action::Open(Target::Song(t.clone())),
                t => Action::PlayCollection(t.clone(), false),
            });
        } else if resp.clicked() {
            acts.push(match &c.target {
                Target::Song(t) if pick => Action::TransferPick(t.clone()),
                t => Action::Open(t.clone()),
            });
        }
    });
}

// ------------------------------------------------------------------ album / playlist

/// An album's, playlist's or artist's Radio button: its own mix, as YouTube Music's
/// Start mix plays, starting with its first song. Without one (Liked Music, uploads),
/// the first song's radio.
fn radio(first: &Track, mix: &Option<String>) -> Action {
    match mix {
        Some(mix) => Action::Mix(first.clone(), mix.clone()),
        None => Action::Radio(first.clone()),
    }
}

/// A collection's total length in its largest unit plus the next one down when
/// that is nonzero ("1 day, 3 hr"); smaller units are dropped, so seconds go
/// from an hour up and minutes from a day up.
fn collection_duration(seconds: u64) -> String {
    let days = seconds / 86_400;
    let hours = seconds / 3_600 % 24;
    let minutes = seconds / 60 % 60;
    let remaining_seconds = seconds % 60;
    if days > 0 {
        if hours > 0 { tr!("ui-duration-days-hours", days = days, hours = hours) } else { tr!("ui-duration-days", days = days) }
    } else if seconds >= 3_600 {
        if minutes > 0 { tr!("ui-duration-hours-minutes", hours = hours, minutes = minutes) } else { tr!("ui-duration-hours", hours = hours) }
    } else if seconds >= 60 {
        if remaining_seconds > 0 { tr!("ui-duration-minutes-seconds", minutes = seconds / 60, seconds = remaining_seconds) } else { tr!("ui-duration-minutes", minutes = seconds / 60) }
    } else {
        tr!("ui-duration-seconds", seconds = seconds)
    }
}

fn collection(app: &mut App, ui: &mut Ui, id: &str, now: f64) {
    if app.opened(id).is_none() {
        placeholder(app, ui, now, 1, 232.0);
        return;
    }
    let rows = Rows::new(app, now);
    let downloaded = all_downloaded(app, id);
    let run = app.download_runs.iter().find(|r| r.key == id).map(|r| (r.done, r.total, r.cancelled));
    // A playlist can be kept downloaded, signed in; an album doesn't change, so its Download is enough.
    let kept = app.lists.get(id).filter(|o| app.logged_in && !o.c.is_album).map(|_| app.wants_downloaded(id));
    let Some(o) = app.lists.get(id) else { return };
    // Sorted once all of it is here: until then it plays as it arrives.
    app.find.hold(&app.page, !o.complete);
    let (c, more) = (&o.c, app.receiving(id));
    // A sort of it is under way. None starts while it loads (what's ticked may be stale) or a
    // drag is still being saved (the load after the sort would wait for it).
    let sorting = app.sorting.contains_key(id);
    let busy = sorting || app.lists.loading(id) || app.lists.moving(id);
    // Kept in sync with a Spotify playlist: said by its title.
    let synced = if c.owned && !c.is_album { app.transfer.row_for_playlist(id, &app.backend.api()) } else { None };
    let mobile_collection = app.compact_shown();
    let acts = &mut app.actions;
    let tracks = &c.tracks;
    let is_album = c.is_album;
    let look = &crate::preset::active();
    // Under the art, fading out down the header: one more picture, already loaded for the cover.
    if !mobile_collection && let Some(a) = look.app.immersive_header {
        let top = ui.cursor().min;
        let band = Rect::from_min_max(pos2(ui.max_rect().left(), top.y), pos2(ui.max_rect().right(), top.y + 340.0));
        // On a pale page the picture stays faint: dark text goes over it.
        let shown = look.app.header_image_alpha.unwrap_or(a) * if theme::light() { 0.35 } else { 1.0 };
        widgets::paint_cover_fill(ui, band, &c.thumbs, theme::with_alpha(Color32::WHITE, shown));
        match look.app.header_gradient {
            Some([from, to]) => super::shell::smooth_vgradient(ui.painter(), band, theme::shade(from), theme::shade(to)),
            None => super::shell::smooth_vgradient(ui.painter(), band, Color32::TRANSPARENT, look.solid()),
        }
        // Feathered into the page at the top and both sides, so the picture has no hard edge.
        let (page, clear) = (look.solid(), Color32::TRANSPARENT);
        let edge = 90.0_f32.min(band.width() / 4.0);
        super::shell::smooth_vgradient(ui.painter(), band.with_max_y(band.top() + 70.0), page, clear);
        super::shell::smooth_hgradient(ui.painter(), band.with_max_x(band.left() + edge), page, clear);
        super::shell::smooth_hgradient(ui.painter(), band.with_min_x(band.right() - edge), clear, page);
    }
    if !mobile_collection {
        ui.add_space(18.0);
    }
    // Your own playlist's cover opens Edit playlist, where its picture changes too.
    let editable = app.logged_in && !is_album && c.owned && !matches!(id, "LM" | "SE");
    let preview = is_album && !c.thumbs.is_empty();
    if mobile_collection {
        // Kotone mobile `ytm_collection_screen.dart` layout:
        // Full-bleed aspect-preserving cover (`paint_cover_fill_rounded`) penetrating behind the
        // titlebar with top fadeout + bottom vignette + centered title/metadata + circular action bar.
        let full_w = ui.available_width();
        let target = if is_album { Target::Album(id.to_owned()) } else { Target::Playlist(id.to_owned()) };
        let hero_h = (full_w * 0.90).clamp(240.0, 360.0) + app.page_insets[0] * 0.5;
        let (hero_r, img_resp) = ui.allocate_exact_size(vec2(full_w, hero_h), if editable || preview { Sense::click() } else { Sense::hover() });
        let bg_solid = look.solid();
        if !c.thumbs.is_empty() {
            widgets::paint_cover_fill_rounded(ui, hero_r, &c.thumbs, 0.0, 1.0, -0.15);
            widgets::download_veil(ui, hero_r, 0.0, id);
            // Top fadeout penetrating cleanly through the titlebar region so window controls & back button stay legible.
            let top_grad = Rect::from_min_max(hero_r.min, pos2(hero_r.right(), hero_r.top() + hero_h * 0.38));
            let mid_grad = Rect::from_min_max(pos2(hero_r.left(), hero_r.top() + hero_h * 0.48), pos2(hero_r.right(), hero_r.top() + hero_h * 0.85));
            let bot_grad = Rect::from_min_max(pos2(hero_r.left(), hero_r.top() + hero_h * 0.85), hero_r.max);
            super::shell::smooth_vgradient(ui.painter(), top_grad, theme::with_alpha(bg_solid, 0.78), Color32::TRANSPARENT);
            super::shell::smooth_vgradient(ui.painter(), mid_grad, Color32::TRANSPARENT, theme::with_alpha(bg_solid, 0.80));
            super::shell::smooth_vgradient(ui.painter(), bot_grad, theme::with_alpha(bg_solid, 0.80), bg_solid);
            if editable {
                if img_resp.on_hover_cursor(egui::CursorIcon::PointingHand).clicked() {
                    acts.push(Action::EditPlaylist);
                }
            } else if preview && img_resp.on_hover_cursor(egui::CursorIcon::ZoomIn).clicked() {
                acts.push(Action::PreviewAlbumCover(c.thumbs.clone()));
            }
        }
        // Centered title overlaid near the bottom edge of the hero artwork.
        let avail_w = (full_w - 28.0).max(160.0);
        let title_font = theme::bold(23.0);
        let title_g = widgets::galley_wrapped(ui, &c.title, title_font, theme::text(), (avail_w - 12.0).max(120.0), 2);
        let title_pos = pos2(hero_r.center().x - title_g.size().x / 2.0, hero_r.bottom() - title_g.size().y - 8.0);
        ui.painter().galley(title_pos, title_g, theme::text());

        egui::Frame::new().inner_margin(egui::Margin::symmetric(14, 0)).show(ui, |ui| {
        ui.add_space(6.0);
        ui.vertical_centered(|ui| {
            // Centered clickable artists + kind + count/duration.
            let byline = c.byline();
            if !byline.is_empty() {
                let by_font = theme::semibold(14.0);
                let by_w = ui.painter().layout_no_wrap(byline.clone(), by_font.clone(), theme::text()).size().x.min(avail_w - 16.0);
                let (r, _) = ui.allocate_exact_size(vec2(by_w.max(20.0), 20.0), Sense::hover());
                widgets::linked_text(ui, r.min, &byline, &c.artists, by_font, theme::text(), r.width(), acts);
            }
            let kind = if is_album { tr!("ui-album") } else if c.is_show() { tr!("ui-podcast") } else { tr!("transfer-playlist") };
            let total_seconds: u64 = tracks.iter().filter_map(|t| t.duration).map(u64::from).sum();
            let meta_line = if total_seconds > 0 {
                format!("{kind} • {} • {}", c.item_count(tracks.len() as u64), collection_duration(total_seconds))
            } else {
                format!("{kind} • {}", c.item_count(tracks.len() as u64))
            };
            ui.label(RichText::new(meta_line).font(theme::regular(12.5)).color(theme::text_dim()));
            if let Some(d) = c.description.as_deref().filter(|d| !d.trim().is_empty()) {
                ui.add_space(4.0);
                let trimmed = d.trim();
                let (body, credit) = widgets::split_credit(trimmed);
                let g = widgets::galley_wrapped(ui, body, theme::regular(12.5), theme::text_dim(), (avail_w - 16.0).max(120.0), 2);
                ui.label(g.clone());
                if (widgets::is_elided(&g, body) || !credit.is_empty()) && more_link(ui, crate::tr!("player-more")) {
                    acts.push(Action::Description(c.title.clone(), trimmed.to_owned()));
                }
            }
        });

        ui.add_space(14.0);
        // Mobile circular action bar: left [Download] [Save] [More] ... right [Shuffle] [Big Play].
        let row_h = 56.0;
        let (bar_r, _) = ui.allocate_exact_size(vec2(avail_w, row_h), Sense::hover());
        let cy = bar_r.center().y;
        let circle_btn = |ui: &mut Ui, center: egui::Pos2, diam: f32, glyph: char, icon_sz: f32, bg: Color32, fg: Color32, label: &str, key: &str| -> egui::Response {
            let r = Rect::from_center_size(center, Vec2::splat(diam));
            let resp = widgets::named(ui.interact(r, ui.scope_id().with(("mob-col", key)), Sense::click()), label)
                .on_hover_text(label)
                .on_hover_cursor(egui::CursorIcon::PointingHand);
            let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
            let press = if resp.is_pointer_button_down_on() { 0.92 } else { 1.0 + 0.04 * h };
            ui.painter().circle_filled(center, (diam * 0.5) * press, bg);
            widgets::icon_at(ui, center, glyph, icon_sz, fg);
            resp
        };

        let mut lx = bar_r.left() + 25.0;
        // Download circular button
        if let Some((.., true)) = run {
            circle_btn(ui, pos2(lx, cy), 46.0, icon::X, 19.0, theme::glass(0.12), theme::text_dim(), crate::tr!("ui-stopping"), "dl-stop");
            lx += 56.0;
        } else if let Some((done, total, _)) = run {
            if circle_btn(ui, pos2(lx, cy), 46.0, icon::X, 19.0, theme::glass(0.16), theme::text(), &tr!("ui-download-progress", done = done, total = total), "dl-prog").clicked() {
                acts.push(Action::CancelDownload(id.to_owned()));
            }
            lx += 56.0;
        } else if downloaded {
            let green = Color32::from_rgb(0x4A, 0xDE, 0x80);
            circle_btn(ui, pos2(lx, cy), 46.0, icon::CHECK, 20.0, theme::glass(0.12), green, crate::tr!("ui-downloaded"), "dl-done");
            lx += 56.0;
        } else if !tracks.is_empty() {
            if circle_btn(ui, pos2(lx, cy), 46.0, icon::DOWNLOAD, 20.0, theme::glass(0.12), theme::text(), crate::tr!("settings-download"), "dl").clicked() {
                acts.push(Action::DownloadMany(Some(target.clone()), c.title.clone(), o.complete.then(|| tracks.clone())));
            }
            lx += 56.0;
        }
        // Save to library circular button (when applicable)
        let auto = matches!(id, "LM" | "SE");
        if app.logged_in && !auto {
            let saved = app.library.as_ref().is_some_and(|l| {
                let cards = if is_album { &l.albums } else { &l.playlists };
                cards.iter().any(|card| card.target == target)
            });
            let save_id = if is_album { c.save_id.clone() } else { (!c.owned).then(|| id.to_owned()) };
            if let Some(save_id) = save_id {
                let lbl = if saved { crate::tr!("ui-remove-library") } else { crate::tr!("ui-save-library") };
                if circle_btn(ui, pos2(lx, cy), 46.0, if saved { icon::CHECK } else { icon::LIST_PLUS }, 19.0, theme::glass(0.12), theme::text(), lbl, "save").clicked() {
                    acts.push(Action::SaveToLibrary(Target::Playlist(save_id), !saved));
                }
                lx += 56.0;
            }
        }
        // More ⋯ circular button opens frosted-glass MobileSheet::Collection
        let own = app.logged_in && !auto && !is_album && c.owned;
        let saved_now = app.library.as_ref().is_some_and(|l| {
            let cards = if is_album { &l.albums } else { &l.playlists };
            cards.iter().any(|card| card.target == target)
        });
        let more_resp = circle_btn(ui, pos2(lx, cy), 46.0, icon::ELLIPSIS_VERTICAL, 19.0, theme::glass(0.12), theme::text(), crate::tr!("ui-more-options"), "more");
        if more_resp.clicked() {
            super::mobile_sheet::open(
                ui.ctx(),
                super::mobile_sheet::MobileSheet::Collection {
                    id: id.to_owned(),
                    is_album,
                    title: c.title.clone(),
                    subtitle: c.byline(),
                    thumbs: c.thumbs.clone(),
                    owned: own,
                    editable,
                    saved: saved_now,
                },
            );
        }

        // Right: Shuffle (46pt) + Big Play (54pt)
        if !tracks.is_empty() {
            let play_cx = bar_r.right() - 29.0;
            let shuf_cx = play_cx - 60.0;
            if circle_btn(ui, pos2(shuf_cx, cy), 46.0, icon::SHUFFLE, 20.0, theme::glass(0.12), theme::text(), crate::tr!("ui-shuffle"), "shuffle").clicked() {
                acts.push(Action::Shuffle(tracks.clone()));
            }
            let active_playing = widgets::active_state(ui, &target) == Some(true);
            if circle_btn(
                ui,
                pos2(play_cx, cy),
                54.0,
                if active_playing { icon::PAUSE } else { icon::PLAY },
                24.0,
                theme::text(),
                theme::on_text(),
                if active_playing { crate::tr!("ui-pause") } else { crate::tr!("ui-play") },
                "play",
            ).clicked()
            {
                if widgets::active_state(ui, &target).is_some() {
                    acts.push(Action::TogglePlay);
                } else {
                    acts.push(Action::Play(tracks.clone(), 0));
                }
            }
        }
        ui.add_space(10.0);
        let div_r = ui.allocate_exact_size(vec2(avail_w, 1.0), Sense::hover()).0;
        ui.painter().hline(div_r.x_range(), div_r.center().y, egui::Stroke::new(1.0, theme::glass(0.10)));
        ui.add_space(8.0);
        });
    } else {
    ui.horizontal_top(|ui| {
        let (img, img_resp) = ui.allocate_exact_size(Vec2::splat(232.0), if editable || preview { Sense::click() } else { Sense::hover() });
        let img = if look.app.header_art_hover != 1.0 { Rect::from_center_size(img.center(), img.size() * (1.0 + (look.app.header_art_hover - 1.0) * theme::anim_bool(ui.ctx(), "header-art-h", img_resp.hovered(), 0.2))) } else { img };
        let [sy, sb, sa] = look.app.header_art_shadow.unwrap_or([0.0, 40.0, 0.5]);
        widgets::soft_shadow(ui, img.translate(vec2(0.0, sy)), 10.0, sb, sa);
        paint_cover(ui, img, &c.thumbs, theme::card_radius() + 2.0, 1.0);
        widgets::download_veil(ui, img, theme::card_radius() + 2.0, id);
        // Over the download's veil, so the pencil isn't split by it.
        if editable {
            let resp = widgets::named(img_resp, tr!("dialog-edit-playlist")).on_hover_cursor(egui::CursorIcon::PointingHand);
            let h = theme::anim_bool(ui.ctx(), resp.id.with("edit"), resp.hovered() || resp.has_focus(), 0.15);
            if h > 0.0 {
                ui.painter().rect_filled(img, theme::card_radius() + 2.0, theme::shade(0.45 * h));
                super::vector::pencil(ui, img.center(), 36.0, theme::with_alpha(Color32::WHITE, h));
            }
            if resp.clicked() {
                acts.push(Action::EditPlaylist);
            }
        } else if preview {
            let label = tr!("ui-preview-album-cover");
            let resp = widgets::named(img_resp, label).on_hover_cursor(egui::CursorIcon::ZoomIn);
            widgets::focus_ring(ui, &resp, img, theme::card_radius() + 2.0);
            if resp.on_hover_text(label).clicked() {
                acts.push(Action::PreviewAlbumCover(c.thumbs.clone()));
            }
        }
        ui.add_space(26.0);
        ui.vertical(|ui| {
            let full = ui.available_width();
            ui.add_space(24.0);
            ui.vertical(|ui| {
                ui.set_max_width(full.min(760.0));
                let kind = if is_album { tr!("ui-album") } else if c.is_show() { tr!("ui-podcast") } else { tr!("transfer-playlist") };
                match &synced {
                    Some(link) => {
                        ui.horizontal(|ui| {
                            ui.label(RichText::new(kind.to_uppercase()).font(theme::semibold(12.0)).color(theme::text_dim()));
                            ui.add_space(4.0);
                            super::transfer::synced_tag(&app.transfer, &app.backend, ui, link, acts);
                        });
                    }
                    None => {
                        ui.label(RichText::new(kind.to_uppercase()).font(theme::semibold(12.0)).color(theme::text_dim()));
                    }
                }
                ui.label(RichText::new(&c.title).font(theme::weighted(look.app.header_title_weight, look.app.header_title_px)).color(theme::text()));
                ui.add_space(2.0);
                let (r, _) = ui.allocate_exact_size(vec2(ui.available_width(), 20.0), Sense::hover());
                widgets::linked_text(ui, r.min, &c.byline(), &c.artists, theme::regular(15.0), theme::text_dim(), r.width(), acts);
                let total_seconds: u64 = tracks.iter().filter_map(|t| t.duration).map(u64::from).sum();
                if total_seconds > 0 {
                    ui.label(
                        RichText::new(format!("{} • {}", c.item_count(tracks.len() as u64), collection_duration(total_seconds))).font(theme::regular(13.5)).color(theme::text_faint()),
                    );
                }
                if let Some(d) = c.description.as_deref().filter(|d| !d.trim().is_empty()) {
                    ui.add_space(6.0);
                    let trimmed = d.trim();
                    // Without Wikipedia's credit line, which the dialog shows with its links.
                    let (body, credit) = widgets::split_credit(trimmed);
                    let g = widgets::galley_wrapped(ui, body, theme::regular(13.5), theme::text_dim(), ui.available_width(), 2);
                    ui.label(g.clone());
                    // The rest opens in a dialog: the header stays the same height.
                    if (widgets::is_elided(&g, body) || !credit.is_empty()) && more_link(ui, crate::tr!("player-more")) {
                        acts.push(Action::Description(c.title.clone(), trimmed.to_owned()));
                    }
                }
            });
            ui.add_space(16.0);
            // The most these buttons take (Save to library's the widest); below that, the
            // find box takes a line of its own.
            const BUTTONS_W: f32 = 820.0;
            let tools_w = super::find::BOX_W + if is_album { 0.0 } else { SORT_W };
            let beside = full >= BUTTONS_W + tools_w;
            let page = &app.page;
            let (selection, find) = (&mut app.selection, &mut app.find);
            ui.horizontal(|ui| {
                let width = if beside { full - tools_w - 16.0 } else { full };
                ui.allocate_ui_with_layout(vec2(width, 38.0), egui::Layout::left_to_right(egui::Align::Center).with_main_wrap(true), |ui| {
                    ui.spacing_mut().item_spacing = vec2(10.0, 10.0);
                    let target = if is_album { Target::Album(id.to_owned()) } else { Target::Playlist(id.to_owned()) };
                    play_pill(ui, acts, &target, || (!tracks.is_empty()).then(|| play_all(find, page, tracks)));
                    // Played partway and left for something else: on from the song it got
                    // to. Not from its first, which is Play's.
                    if !is_album
                        && widgets::active_state(ui, &target).is_none()
                        && let Some(i) = app.left_lists.at(id).and_then(|at| tracks.iter().position(|t| t.id == at)).filter(|&i| i > 0)
                        && pill(ui, crate::tr!("ui-resume"), Some(icon::HISTORY), false).on_hover_text(tr!("ui-resume-from", title = tracks[i].title.as_str())).clicked()
                    {
                        acts.push(Action::Play(tracks.clone(), i));
                    }
                    if pill(ui, crate::tr!("ui-shuffle"), Some(icon::SHUFFLE), false).clicked() && !tracks.is_empty() {
                        acts.push(Action::Shuffle(tracks.clone()));
                    }
                    if let Some(first) = tracks.first()
                        && pill(ui, crate::tr!("ui-radio"), Some(icon::RADIO), false).clicked() {
                            acts.push(radio(first, &c.mix));
                        }
                    if !tracks.is_empty() {
                        select_pill(ui, selection, page);
                    }
                    // Liked Music and Episodes for later are the account's own lists: they can't be
                    // saved, removed, edited or deleted.
                    let auto = matches!(id, "LM" | "SE");
                    if app.logged_in && !auto {
                        let saved = app.library.as_ref().is_some_and(|l| {
                            let cards = if is_album { &l.albums } else { &l.playlists };
                            cards.iter().any(|card| card.target == target)
                        });
                        // Saving only applies to someone else's playlist or an album.
                        let save_id = if is_album { c.save_id.clone() } else { (!c.owned).then(|| id.to_owned()) };
                        if let Some(save_id) = save_id
                            && pill(ui, if saved { crate::tr!("ui-remove-library") } else { crate::tr!("ui-save-library") }, None, false).clicked() {
                                acts.push(Action::SaveToLibrary(Target::Playlist(save_id), !saved));
                            }
                    }
                    if let Some((.., true)) = run {
                        // Cancelled: the songs on their way finish first.
                        pill(ui, crate::tr!("ui-stopping"), None, false);
                    } else if let Some((done, total, _)) = run {
                        if pill(ui, &tr!("ui-download-progress", done = done, total = total), Some(icon::X), false).on_hover_text(crate::tr!("ui-cancel-download")).clicked() {
                            acts.push(Action::CancelDownload(id.to_owned()));
                        }
                    } else if downloaded {
                        let tip = if c.is_show() { tr!("ui-all-episodes-downloaded") } else { tr!("ui-all-downloaded") };
                        pill(ui, crate::tr!("ui-downloaded"), Some(icon::CHECK), false).on_hover_text(tip);
                    } else if !tracks.is_empty() && pill(ui, crate::tr!("settings-download"), Some(icon::DOWNLOAD), false).clicked() {
                        // A whole list goes as it is; a partial one is fetched in full by the backend.
                        acts.push(Action::DownloadMany(Some(target.clone()), c.title.clone(), o.complete.then(|| tracks.clone())));
                    }
                    // Only your own playlists can be edited or deleted (mixes and others' playlists can't).
                    let own = app.logged_in && !auto && !is_album && c.owned;
                    // In the sidebar (a playlist in the library), or left out of it.
                    let in_sidebar = !is_album && app.library.as_ref().is_some_and(|l| l.playlists.iter().any(|card| card.target == target));
                    let hidden = in_sidebar.then(|| app.hidden.iter().any(|h| h == id));
                    let more = widgets::more_pill(ui, crate::tr!("ui-more-options"));
                    widgets::menu_popup(&more).show(|ui| {
                        widgets::menu_body(ui, 190.0);
                        if !tracks.is_empty() {
                            if widgets::menu_action(ui, Some(icon::SKIP_FORWARD), crate::tr!("player-play-next")) {
                                acts.push(Action::QueueCollection(target.clone(), true));
                            }
                            if widgets::menu_action(ui, Some(icon::LIST_MUSIC), crate::tr!("ui-add-queue")) {
                                acts.push(Action::QueueCollection(target.clone(), false));
                            }
                        }
                        if !is_album && !c.is_show() {
                            widgets::menu_submenu(ui, None, tr!("ui-export-playlist"), |ui| {
                                widgets::menu_body(ui, 170.0);
                                use crate::playlist_export::Format;
                                for (format, label) in [(Format::Csv, tr!("dialog-export-csv")), (Format::Json, tr!("dialog-export-json"))] {
                                    if widgets::menu_plain(ui, label) {
                                        acts.push(Action::ExportPlaylist { id: id.to_owned(), title: c.title.clone(), format });
                                    }
                                }
                            });
                        }
                        if super::actions::shareable(&target) && widgets::menu_action(ui, Some(icon::LINK), crate::tr!("ui-share")) {
                            acts.push(Action::Share(target.clone()));
                        }
                        if (crate::downloads::has_list_folder(id) || crate::downloads::any_listed(tracks))
                            && widgets::menu_action(ui, Some(icon::FOLDER_OPEN), tr!("widget-show-in-folder"))
                        {
                            crate::downloads::show_list(id, tracks);
                        }
                        if let Some(kept) = kept
                            && widgets::menu_action(ui, Some(if kept { icon::CHECK } else { icon::DOWNLOAD }), crate::tr!("ui-keep-downloaded"))
                        {
                            acts.push(Action::KeepDownloaded(id.to_owned(), !kept));
                        }
                        if let Some(hidden) = hidden
                            && widgets::menu_action(ui, None, if hidden { crate::tr!("widget-show-in-sidebar") } else { crate::tr!("widget-hide-from-sidebar") })
                        {
                            acts.push(Action::HideInSidebar(id.to_owned(), !hidden));
                        }
                        if own {
                            if widgets::menu_action(ui, Some(icon::SETTINGS), crate::tr!("ui-edit")) { acts.push(Action::EditPlaylist); }
                            if widgets::menu_action(ui, Some(icon::USERS), crate::tr!("ui-collaborate")) { acts.push(Action::Collaborate); }
                            if widgets::menu_action(ui, Some(icon::TRASH_2), crate::tr!("ui-delete")) { acts.push(Action::DeletePlaylist); }
                        }
                    });
                });
                if beside {
                    find_tools(ui, find, selection, page, tracks, &c.sorts, busy, sorting, acts, true);
                }
            });
            if !beside {
                ui.add_space(10.0);
                find_tools(ui, find, selection, page, tracks, &c.sorts, busy, sorting, acts, false);
            }
        });
    });
    }
    ui.add_space(if mobile_collection { 8.0 } else { 26.0 });
    let number = |i: usize, t: &Track| is_album.then(|| t.track_nr.map_or(i + 1, |n| n as usize));
    let own = app.logged_in && c.owned && !is_album;
    // Only with all of it here and no load that would bring the old order back.
    // And in the custom order, not one of YouTube Music's sorts.
    let suggest = own && o.complete && !matches!(id, "LM" | "SE");
    let movable = own && o.complete && !app.lists.loading(id) && !matches!(id, "LM" | "SE") && c.sorts.iter().all(|s| !s.on || s.manual);
    if mobile_collection {
        egui::Frame::new().inner_margin(egui::Margin::symmetric(14, 0)).show(ui, |ui| {
            list(ui, &rows, &app.liked, tracks, !is_album, number, ListCtx { sel: &mut app.selection, find: &app.find, drag: &mut app.row_drag, movable, page: &app.page, own, album: is_album.then_some(c) }, acts);
            if more {
                widgets::skeleton_rows(ui, now, 3);
            }
        });
    } else {
        list(ui, &rows, &app.liked, tracks, !is_album, number, ListCtx { sel: &mut app.selection, find: &app.find, drag: &mut app.row_drag, movable, page: &app.page, own, album: is_album.then_some(c) }, acts);
        if more {
            widgets::skeleton_rows(ui, now, 3);
        }
    }
    // Only your whole playlists: Liked Music and Episodes for later aren't ones to add to.
    if app.playlist_suggestions && suggest {
        super::suggested::section(app, ui, id, now);
    }
}

/// Whether every song of a fully loaded album or playlist is downloaded; worked out once
/// per list (its songs and the downloads folder) and kept until a download changes it.
fn all_downloaded(app: &mut App, id: &str) -> bool {
    use std::hash::{Hash, Hasher};
    let Some(o) = app.lists.get(id).filter(|o| o.complete) else { return false };
    // Not while it downloads: its files land one by one, and the run says how far it is.
    if app.download_runs.iter().any(|r| r.key == id) {
        return false;
    }
    let mut h = std::collections::hash_map::DefaultHasher::new();
    crate::downloads::folder().hash(&mut h);
    crate::downloads::looks().hash(&mut h);
    o.c.tracks.iter().for_each(|t| t.id.hash(&mut h));
    let seen = h.finish();
    if let Some(&(s, all)) = app.all_downloaded.get(id)
        && s == seen
    {
        return all;
    }
    let all = !o.c.tracks.is_empty() && crate::downloads::all_listed(&o.c.tracks);
    app.all_downloaded.insert(id.to_owned(), (seen, all));
    all
}

/// The cover of an album or playlist being downloaded, from its kept copy or its card.
fn run_thumbs<'a>(app: &'a App, key: &str) -> &'a [crate::model::Thumb] {
    if let Some(o) = app.opened(key) {
        return &o.c.thumbs;
    }
    let lib = app.library.iter().flat_map(|l| l.playlists.iter().chain(&l.albums));
    lib.chain(app.sidebar_cache.iter().flatten())
        .find(|c| matches!(&c.target, Target::Album(id) | Target::Playlist(id) if id == key))
        .map_or(&[], |c| &c.thumbs)
}

/// A download of many songs in Library › Downloads: its cover (veiled as it goes), its
/// name, how far it's got, and a button to cancel it. True when cancelled.
fn download_run(ui: &mut Ui, r: &crate::backend::DownloadRun, thumbs: &[crate::model::Thumb], width: f32) -> bool {
    let (rect, _) = ui.allocate_exact_size(vec2(width, 64.0), Sense::hover());
    let p = ui.painter();
    p.rect_filled(rect, theme::corner(10.0), theme::glass(0.04));
    let img = Rect::from_min_size(rect.min + vec2(10.0, 10.0), Vec2::splat(44.0));
    if r.title.is_empty() {
        p.rect_filled(img, theme::thumb_radius(), theme::glass_panel(0.07));
        widgets::icon_at(ui, img.center(), icon::DOWNLOAD, 20.0, theme::text_dim());
    } else {
        paint_cover(ui, img, thumbs, theme::thumb_radius(), 1.0);
        widgets::download_veil(ui, img, theme::thumb_radius(), &r.key);
    }
    let close = Rect::from_center_size(pos2(rect.right() - 26.0, rect.center().y), Vec2::splat(32.0));
    let x = img.right() + 14.0;
    let w = close.left() - 14.0 - x;
    let title = if r.title.is_empty() { crate::tr!("ui-selected-songs") } else { &r.title };
    widgets::text_at(ui, pos2(x, rect.top() + 11.0), title, theme::semibold(14.0), theme::text(), w);
    widgets::text_at(ui, pos2(x, rect.top() + 30.0), &if r.cancelled { crate::tr!("ui-stopping").to_owned() } else { tr!("ui-download-count-progress", done = r.done, total = r.total) }, theme::regular(12.5), theme::text_dim(), w);
    let bar = Rect::from_min_size(pos2(x, rect.bottom() - 12.0), vec2(w, 3.0));
    let f = theme::anim(ui.ctx(), ("download-run-bar", &r.key), r.done as f32 / r.total.max(1) as f32, 0.4);
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    p.rect_filled(bar, 1.5, theme::glass(0.1));
    p.rect_filled(Rect::from_min_size(bar.min, vec2(w * f, bar.height())), 1.5, accent);
    if r.cancelled {
        return false;
    }
    let mut child = ui.new_child(egui::UiBuilder::new().max_rect(close));
    widgets::icon_button(&mut child, icon::X, 16.0, crate::tr!("ui-cancel-download"), false).clicked()
}

// ------------------------------------------------------------------ artist

fn artist(app: &mut App, ui: &mut Ui, id: &str, now: f64) {
    if app.artist.as_ref().is_none_or(|a| a.id != id) {
        placeholder(app, ui, now, 2, CARD);
        return;
    }
    let rows = Rows::new(app, now);
    let accent = app.accent_color();
    let compact = app.compact_shown();
    let compact_t = app.compact_t();
    let top_inset = app.page_insets[0];
    let Some(a) = &mut app.artist else { return };
    let subscribing = app.subscriptions.busy();
    let acts = &mut app.actions;
    let drag = &mut app.row_drag;
    let top: Vec<&Track> = a.top.iter().filter(|t| rows.shows(t)).collect();
    // Videos stand in for Top songs on a channel with none shown (a user channel, a cover
    // artist), whose page would be empty without them; an artist's page has its songs.
    let videos: Vec<&Card> = if top.is_empty() {
        a.videos.iter().filter(|c| !matches!(&c.target, Target::Song(t) if !rows.shows(t))).collect()
    } else {
        Vec::new()
    };
    // Only a click needs an owned queue. Radio just needs the first playable song.
    let songs = || top.iter().copied().chain(videos.iter().filter_map(|c| match &c.target {
        Target::Song(t) => Some(t),
        _ => None,
    }));
    let queue = || songs().cloned().collect::<Vec<_>>();
    // An artist of your uploads: all your songs by them, as on the website.
    let uploaded = crate::ytm::uploaded(id);
    // Hero banner fading into the page.
    let w = ui.available_width();
    // The hero's height and corner ride the display switch.
    let hero_h = egui::lerp(
        (w * 0.34).clamp(240.0, 380.0)..=((w * 0.68).clamp(220.0, 320.0) + top_inset * 0.5),
        compact_t,
    );
    let (hero, _) = ui.allocate_exact_size(vec2(w, hero_h), Sense::hover());
    let hero_cr = egui::lerp(theme::corner(14.0)..=0.0, compact_t);
    if compact && !a.banner.is_empty() {
        widgets::paint_cover_fill_rounded(ui, hero, &a.banner, 0.0, 1.0, -0.15);
        let bg_solid = crate::preset::active().solid();
        let top_grad = Rect::from_min_max(hero.min, pos2(hero.right(), hero.top() + hero_h * 0.38));
        super::shell::smooth_vgradient(ui.painter(), top_grad, theme::with_alpha(bg_solid, 0.78), Color32::TRANSPARENT);
    } else if let Some(t) = a.banner.iter().max_by_key(|t| t.width) {
        let img_ratio = if t.height > 0 { t.width as f32 / t.height as f32 } else { 16.0 / 9.0 };
        // Cover-fit: crop the image's top band to the hero's aspect.
        let vis_h = (img_ratio / (w / hero_h)).min(1.0);
        let uv = Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, vis_h));
        ui.painter().rect_filled(hero, hero_cr, theme::glass_panel(0.07));
        widgets::paint_remote(ui, &t.url, hero, hero_cr, uv, Color32::WHITE);
    } else {
        ui.painter().rect_filled(hero, hero_cr, theme::with_alpha(accent, 0.25));
    }
    // The theme's darkening, fading in from 40 px above the middle; its top alpha reaches up
    // to the banner's top edge instead of starting there in a hard line.
    let [from, to] = crate::preset::active().app.header_gradient.unwrap_or([0.0, 0.85]).map(|a| a.clamp(0.0, 1.0));
    let wash = egui::Rangef::new(hero.center().y - 40.0, hero.bottom());
    super::shell::picture_wash(ui.painter(), hero, egui::CornerRadius::same(hero_cr as u8), hero_cr, wash, from, to);
    let base = hero.left_bottom() + vec2(egui::lerp(28.0..=16.0, compact_t), -30.0);
    // Behind the name and the subscriber count, at least as dark as the default darkening has
    // it, so they read on a pale picture whatever the theme's darkening leaves there. What
    // that takes on top of the theme's, wherever it's needed at all, only grows further down,
    // so a row just under the count (descenders and all) says how much: held from the name's
    // top down, fading in above it.
    let t = egui::remap_clamp(base.y - 10.0, wash.min..=wash.max, 0.0..=1.0);
    let scrim = 1.0 - (1.0 - 0.85 * t) / (1.0 - egui::lerp(from..=to, t)).max(1e-3);
    if scrim > 0.002 {
        super::shell::picture_wash(ui.painter(), hero, egui::CornerRadius::same(hero_cr as u8), hero_cr, egui::Rangef::new(base.y - 210.0, base.y - 110.0), 0.0, scrim);
    }
    let ageom = compact_artist_geom(w, compact);
    if compact {
        // The name wraps to at most two lines within the 14pt margins
        // instead of running off the hero at the minimum width.
        let name_g = widgets::galley_wrapped(ui, &a.name, theme::bold(34.0), Color32::WHITE, ageom.content_w, 2);
        let name_pos = pos2(base.x, base.y - 44.0 - name_g.size().y);
        ui.painter().galley(name_pos, name_g, Color32::WHITE);
    } else {
        ui.painter().text(base - vec2(0.0, 44.0), Align2::LEFT_BOTTOM, &a.name, theme::bold(egui::lerp(58.0..=34.0, compact_t)), Color32::WHITE);
    }
    let numbers: Vec<String> = [
        a.subscribers.map(|s| crate::tr!("status-subscribers", count = s, shown = crate::i18n::count(s))),
        a.monthly_audience.map(|m| crate::tr!("status-monthly-audience", count = m, shown = crate::i18n::count(m))),
    ]
    .into_iter()
    .flatten()
    .collect();
    if !numbers.is_empty() {
        if compact {
            let g = widgets::galley(ui, &numbers.join(" • "), theme::regular(14.0), theme::text_dim(), ageom.content_w);
            ui.painter().galley(pos2(base.x, base.y - 18.0 - g.size().y), g, theme::text_dim());
        } else {
            ui.painter().text(base - vec2(0.0, 18.0), Align2::LEFT_BOTTOM, numbers.join(" • "), theme::regular(14.0), theme::text_dim());
        }
    }
    // Below the hero, Compact keeps 14pt margins on both sides (the
    // bleed page otherwise runs flush to the window edge). The rest of
    // the page draws in a child inset by them; the parent cursor is
    // advanced past it at the end so scrolling measures the whole page.
    let mut compact_child = compact.then(|| {
        let rect = ui.max_rect();
        let top = ui.cursor().top();
        ui.new_child(
            egui::UiBuilder::new()
                .max_rect(Rect::from_min_max(pos2(rect.left() + ageom.pad, top), pos2(rect.right() - ageom.pad, rect.bottom())))
                .layout(egui::Layout::top_down(egui::Align::Min)),
        )
    });
    let parent_ui = ui;
    let ui = match &mut compact_child {
        Some(child) => child,
        None => &mut *parent_ui,
    };
    ui.add_space(if compact { 14.0 } else { 18.0 });
    let button_row = |ui: &mut Ui| {
        ui.spacing_mut().item_spacing.x = 10.0;
        let first = songs().next();
        play_pill(ui, acts, &Target::Artist(id.to_owned()), || {
            first.map(|_| Action::Play(queue(), 0))
        });
        if pill(ui, crate::tr!("ui-shuffle"), Some(icon::SHUFFLE), false).clicked() && first.is_some() {
            acts.push(Action::Shuffle(queue()));
        }
        if let Some(first) = first
            && pill(ui, crate::tr!("ui-radio"), Some(icon::RADIO), false).clicked() {
                acts.push(radio(first, &a.mix));
            }
        // Greyed out while a subscribe or unsubscribe runs: a click then wouldn't count.
        if a.channel_id.is_some()
            && ui.add_enabled_ui(!subscribing, |ui| pill(ui, if a.subscribed { crate::tr!("ui-subscribed") } else { crate::tr!("ui-subscribe") }, None, false)).inner.clicked()
        {
            acts.push(Action::Subscribe(!a.subscribed));
        }
    };
    // The button row wraps in Compact instead of running off the edge.
    if compact {
        ui.horizontal_wrapped(button_row);
    } else {
        ui.horizontal(button_row);
    }
    if !top.is_empty() {
        ui.add_space(26.0);
        ui.horizontal(|ui| {
            ui.label(RichText::new(if uploaded { crate::tr!("nav-songs") } else { crate::tr!("nav-top-songs") }).font(theme::bold(24.0)).color(theme::text()));
            if let Some(pl) = &a.top_playlist {
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if pill(ui, crate::tr!("nav-show-all"), None, false).clicked() {
                        acts.push(Action::Open(Target::Playlist(pl.clone())));
                    }
                });
            }
        });
        ui.add_space(12.0);
        let plays_col = top.iter().take(5).any(|t| t.plays.is_some());
        // They can be dragged onto a playlist in the sidebar.
        let list = egui::Id::unique(("artist-top", id));
        // Two columns on a wide page, in the themes that have them.
        let cols = crate::preset::active().app.top_songs_cols.clamp(1, 2) as usize;
        if cols == 2 && !uploaded && ui.available_width() >= 900.0 {
            let shown = top.len().min(8);
            ui.columns(2, |c| {
                for (i, t) in top.iter().enumerate().take(shown) {
                    c[i % 2].push_id(i, |ui| {
                        row_drag::grip(ui, drag, list, i, t);
                        let o = RowOpts { plays_col: false, ..rows.opts(&app.liked, t, None, true) };
                        let resp = track_row(ui, t, &o, acts);
                        if widgets::row_activated(ui, &resp, rows.transfer_pick) {
                            acts.push(rows.play(Action::Play(queue(), i)));
                        }
                    });
                }
            });
        } else {
        for (i, t) in top.iter().enumerate().take(if uploaded { top.len() } else { 5 }) {
            // Its own scope, so a picked-up row dims alone.
            ui.push_id(i, |ui| {
                row_drag::grip(ui, drag, list, i, t);
                let o = RowOpts { plays_col, ..rows.opts(&app.liked, t, None, true) };
                let resp = track_row(ui, t, &o, acts);
                if widgets::row_activated(ui, &resp, rows.transfer_pick) {
                    acts.push(rows.play(Action::Play(queue(), i)));
                }
            });
        }
        }
        row_drag::carry(ui, drag, list);
    }
    for (i, shelf) in a.releases.iter_mut().enumerate() {
        let row_id = format!("a-releases-{id}-{i}");
        let title = if shelf.title.is_empty() { crate::tr!("nav-albums-singles") } else { &shelf.title };
        let more = matches!(shelf.load, ArtistReleaseLoad::Ready(_));
        // The releases its button asked for come in at the shelf's far end, out of sight:
        // it glides to the first of them. Not those its arrow asked for, which is there.
        let asked_id = egui::Id::unique(("a-releases-asked", &row_id));
        if !matches!(shelf.load, ArtistReleaseLoad::Loading(_))
            && let Some(had) = ui.ctx().data_mut(|d| d.remove_temp::<usize>(asked_id))
            && shelf.cards.len() > had
        {
            widgets::shelf_reveal(ui.ctx(), &row_id, had);
        }
        let reached_end = release_card_row_sized(ui, &row_id, title, &shelf.cards, acts, more, ageom.shelf_side);
        let pressed = ui.push_id(&row_id, |ui| match shelf.load {
            ArtistReleaseLoad::Ready(_) => pill(ui, crate::tr!("nav-more-releases"), None, false).clicked(),
            ArtistReleaseLoad::Loading(_) => {
                ui.label(crate::tr!("ui-loading"));
                false
            }
            ArtistReleaseLoad::Failed(_) => pill(ui, crate::tr!("ui-try-again"), None, false).on_hover_text(crate::tr!("nav-load-failed")).clicked(),
            ArtistReleaseLoad::Exhausted => false,
        }).inner;
        let had = shelf.cards.len();
        if (pressed || (more && reached_end)) && let Some(source) = shelf.start() {
            if pressed {
                ui.ctx().data_mut(|d| d.insert_temp(asked_id, had));
            }
            app.backend.request(crate::backend::Req::ArtistReleases { id: a.id.clone(), asked: a.asked, shelf: i, source });
        }
    }
    if !videos.is_empty() {
        cards_shelf(ui, &app.liked, acts, &format!("a-videos-{id}"), crate::tr!("nav-videos"), None, None, &videos, false, ageom.shelf_side, None);
    }
    // Their songs you've saved, less those hidden as explicit.
    let library: Vec<&Card> = a.library.iter().filter(|c| !matches!(&c.target, Target::Song(t) if !rows.shows(t))).collect();
    if !library.is_empty() {
        cards_shelf(ui, &app.liked, acts, &format!("a-lib-{id}"), crate::tr!("nav-from-library"), None, None, &library, false, ageom.shelf_side, None);
        // The shelf's songs as one queue: the cards only play one each.
        let songs: Vec<Track> = library.iter().filter_map(|c| if let Target::Song(t) = &c.target { Some(t.clone()) } else { None }).collect();
        if !songs.is_empty() {
            ui.push_id(("a-lib-play", id), |ui| ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 10.0;
                if pill(ui, crate::tr!("ui-play"), Some(icon::PLAY), false).clicked() {
                    acts.push(Action::Play(songs.clone(), 0));
                }
                if pill(ui, crate::tr!("ui-shuffle"), Some(icon::SHUFFLE), false).clicked() {
                    acts.push(Action::Shuffle(songs));
                }
            }));
        }
    }
    card_row_sized(ui, &format!("a-pl-{id}"), crate::tr!("nav-featured-on"), &a.playlists, acts, ageom.shelf_side);
    card_row_sized(ui, &format!("a-sim-{id}"), crate::tr!("nav-similar-artists"), &a.similar, acts, ageom.shelf_side);
    if let Some(d) = a.description.as_deref().filter(|d| !d.trim().is_empty()) {
        shelf_header(ui, crate::tr!("settings-about"), None, None, None);
        // Wikipedia's credit is a line of its own under the text, so cutting the text
        // short doesn't cut its links.
        let (trimmed, credit) = widgets::split_credit(d.trim());
        let (font, width) = (theme::regular(14.5), ui.available_width().min(820.0));
        let g = widgets::galley_wrapped(ui, trimmed, font.clone(), theme::text_dim(), width, 8);
        if trimmed.is_empty() {
            // The credit alone.
        } else if !widgets::is_elided(&g, trimmed) {
            ui.add(egui::Label::new(g).selectable(true));
        } else {
            // It's the page's last part, so it opens where it is.
            let open_id = egui::Id::unique(("artist-about-open", id));
            let open = ui.data(|d| d.get_temp::<bool>(open_id)).unwrap_or(false);
            let g = if open { widgets::galley_wrapped(ui, trimmed, font, theme::text_dim(), width, usize::MAX) } else { g };
            ui.add(egui::Label::new(g).selectable(true));
            if more_link(ui, if open { crate::tr!("player-less") } else { crate::tr!("player-more") }) {
                ui.data_mut(|d| d.insert_temp(open_id, !open));
            }
        }
        widgets::credit_line(ui, &credit);
    }
    if let Some(child) = &compact_child {
        let child_rect = child.min_rect();
        parent_ui.advance_cursor_after_rect(child_rect);
    }
}

/// "More" (or "Less") under a description cut short, in the text's own size.
fn more_link(ui: &mut Ui, label: &str) -> bool {
    ui.add_space(4.0);
    let g = widgets::galley(ui, label, theme::semibold(13.5), theme::text(), f32::INFINITY);
    let (r, resp) = ui.allocate_exact_size(g.size(), Sense::click());
    let resp = named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    if resp.hovered() {
        ui.painter().hline(r.x_range(), r.bottom() - 1.0, egui::Stroke::new(1.0, theme::text()));
    }
    ui.painter().galley(r.min, g, theme::text());
    resp.clicked()
}

// ------------------------------------------------------------------ library

/// Tabs shown in the Library horizontal tab bar: Downloads promoted ahead of Uploads, History moved to the header icon.
pub(super) fn library_tabs(show_podcasts: bool) -> Vec<LibTab> {
    let mut tabs = vec![
        LibTab::Playlists,
        LibTab::Saved,
        LibTab::Songs,
        LibTab::Albums,
        LibTab::Artists,
        LibTab::Downloads,
    ];
    if show_podcasts {
        tabs.push(LibTab::Podcasts);
    }
    tabs.push(LibTab::Uploads);
    tabs
}

fn library(app: &mut App, ui: &mut Ui, tab: LibTab, now: f64) {
    let compact = app.compact_shown();
    ui.horizontal(|ui| {
        page_title(ui, tr!("nav-library"));
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            let active = tab == LibTab::History;
            let resp = widgets::icon_button(ui, icon::HISTORY, 19.0, tr!("nav-history"), active)
                .on_hover_text(tr!("nav-history"));
            if resp.clicked() {
                if active {
                    app.refresh();
                } else {
                    app.page = Page::Library(LibTab::History);
                    app.page_loaded();
                }
            }
        });
    });
    ui.add_space(12.0);
    let draw_lib_tabs = |ui: &mut Ui, app: &mut App| {
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 10.0;
            for t in library_tabs(app.show_podcasts) {
                if chip(ui, t.label(), tab == t).clicked() {
                    // Tabs swap in place (no history entry); the current one refreshes.
                    if tab == t {
                        app.refresh();
                    } else {
                        app.page = Page::Library(t);
                        app.page_loaded();
                    }
                }
            }
        });
    };
    if compact {
        widgets::h_scroll_touch(ui, "library-tabs", |ui| draw_lib_tabs(ui, app));
    } else {
        egui::ScrollArea::horizontal()
            .id_salt("library-tabs")
            .scroll_bar_visibility(egui::scroll_area::ScrollBarVisibility::AlwaysHidden)
            .show(ui, |ui| draw_lib_tabs(ui, app));
    }
    ui.add_space(12.0);
    // Downloads are on this computer; the rest is the account's.
    if !app.logged_in && tab != LibTab::Downloads {
        ui.add_space(10.0);
        widgets::note(ui, crate::tr!("nav-library-sign-in"), egui::TextStyle::Body.resolve(ui.style()), theme::text_dim());
        ui.add_space(12.0);
        if pill(ui, crate::tr!("settings-sign-in-with-google"), Some(icon::CIRCLE_USER), true).clicked() {
            app.start_sign_in(ui.ctx());
        }
        return;
    }
    // `side`: the pinned and the hidden, on Library › Playlists, where playlists are pinned or hidden.
    let grid = |ui: &mut Ui, cards: &[Card], order: &[usize], side: Option<(&[String], &[String])>, acts: &mut Vec<Action>| {
        let g = arrive::group(ui, "library-grid");
        let avail = ui.available_width();
        let (gap_x, card_w) = if avail < 440.0 {
            (12.0, ((avail - 12.0) / 2.0).clamp(130.0, CARD))
        } else {
            (20.0, CARD)
        };
        ui.horizontal_wrapped(|ui| {
            ui.spacing_mut().item_spacing = vec2(gap_x, 18.0);
            for (k, &i) in order.iter().enumerate() {
                let pin = side.map(|(pinned, hidden)| {
                    let has = |list: &[String]| matches!(&cards[i].target, Target::Playlist(id) if list.contains(id));
                    widgets::Side { pinned: has(pinned), hidden: has(hidden) }
                });
                arrive::item(ui, g, k, 16.0, |ui| card(ui, &cards[i], card_w, false, pin, acts));
            }
        });
    };
    let rows = Rows::new(app, now);
    let plain = |_: usize, _: &Track| None;
    match tab {
        LibTab::History => {
            if app.history.is_none() {
                placeholder(app, ui, now, 1, 48.0);
                return;
            }
            let Some(h) = &app.history else { return };
            ui.horizontal(|ui| find_box_right(ui, &mut app.find, &mut app.selection, &app.page, h));
            ui.add_space(8.0);
            list(ui, &rows, &app.liked, h, true, plain, ListCtx { sel: &mut app.selection, find: &app.find, drag: &mut app.row_drag, movable: false, page: &app.page, own: false, album: None }, &mut app.actions);
        }
        LibTab::Uploads => {
            ui.horizontal(|ui| {
                if pill(ui, crate::tr!("nav-upload-music"), Some(icon::UPLOAD), true).clicked() {
                    app.pick_uploads(ui.ctx());
                }
                if app.uploads.as_ref().is_some_and(|u| !u.is_empty()) {
                    if pill(ui, crate::tr!("ui-shuffle"), Some(icon::SHUFFLE), false).clicked() {
                        app.actions.push(Action::Shuffle(app.uploads.clone().unwrap_or_default()));
                    }
                    // Picked songs download together from the selection bar.
                    select_pill(ui, &mut app.selection, &app.page);
                }
                if let Some(up) = &app.uploads {
                    find_box_right(ui, &mut app.find, &mut app.selection, &app.page, up);
                }
            });
            ui.add_space(6.0);
            ui.label(RichText::new(crate::tr!("nav-upload-drop")).font(theme::regular(13.0)).color(theme::text_dim()));
            ui.add_space(12.0);
            if app.uploads.is_none() {
                placeholder(app, ui, now, 1, 48.0);
                return;
            }
            let Some(up) = &app.uploads else { return };
            if up.is_empty() {
                ui.add_space(20.0);
                ui.label(RichText::new(crate::tr!("nav-no-uploads")).color(theme::text_dim()));
            }
            list(ui, &rows, &app.liked, up, true, plain, ListCtx { sel: &mut app.selection, find: &app.find, drag: &mut app.row_drag, movable: false, page: &app.page, own: false, album: None }, &mut app.actions);
        }
        LibTab::Downloads => {
            if super::offline_playlists::draw(app, ui, &rows) {
                return;
            }
            let Some(songs) = &app.downloads else { return };
            ui.horizontal(|ui| {
                if !songs.is_empty() {
                    if pill(ui, crate::tr!("ui-play"), Some(icon::PLAY), true).clicked() {
                        app.actions.push(play_all(&app.find, &app.page, songs));
                    }
                    if pill(ui, crate::tr!("ui-shuffle"), Some(icon::SHUFFLE), false).clicked() {
                        app.actions.push(Action::Shuffle(songs.clone()));
                    }
                }
                if pill(ui, crate::tr!("nav-open-folder"), Some(icon::FOLDER_OPEN), false).clicked() {
                    crate::downloads::open_folder();
                }
                if !songs.is_empty() {
                    select_pill(ui, &mut app.selection, &app.page);
                    find_box_right(ui, &mut app.find, &mut app.selection, &app.page, songs);
                }
            });
            // Side by side, as many to a line as fit at 280 wide or more.
            let mut cancel = None;
            let (gap, full) = (8.0, ui.available_width());
            let cols = (((full + gap) / (280.0 + gap)).floor() as usize).max(1);
            let w = (full - gap * (cols - 1) as f32) / cols as f32;
            for line in app.download_runs.chunks(cols) {
                ui.add_space(8.0);
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = gap;
                    for r in line {
                        if download_run(ui, r, run_thumbs(app, &r.key), w) {
                            cancel = Some(r.key.clone());
                        }
                    }
                });
            }
            if let Some(key) = cancel {
                app.actions.push(Action::CancelDownload(key));
            }
            ui.add_space(6.0);
            ui.label(
                RichText::new(crate::tr!("nav-offline-downloads"))
                    .font(theme::regular(13.0))
                    .color(theme::text_dim()),
            );
            ui.add_space(12.0);
            if songs.is_empty() {
                ui.add_space(20.0);
                ui.label(RichText::new(crate::tr!("nav-no-downloads")).color(theme::text_dim()));
                return;
            }
            list(ui, &rows, &app.liked, songs, true, plain, ListCtx { sel: &mut app.selection, find: &app.find, drag: &mut app.row_drag, movable: false, page: &app.page, own: false, album: None }, &mut app.actions);
        }
        // Liked Music, and the songs saved to the library: kept like any playlist.
        LibTab::Songs | LibTab::Saved => {
            let id = if tab == LibTab::Songs { super::LIKED_MUSIC } else { super::LIBRARY_SONGS };
            if app.opened(id).is_none() {
                placeholder(app, ui, now, 1, 48.0);
                return;
            }
            let more = app.receiving(id);
            let Some(o) = app.lists.get(id) else { return };
            app.find.hold(&app.page, !o.complete);
            let liked = &o.c.tracks;
            if liked.is_empty() && o.complete {
                ui.add_space(20.0);
                ui.label(RichText::new(crate::tr!("nav-empty")).color(theme::text_dim()));
            }
            if !liked.is_empty() {
                ui.horizontal(|ui| {
                    if pill(ui, crate::tr!("ui-play"), Some(icon::PLAY), true).clicked() {
                        app.actions.push(play_all(&app.find, &app.page, liked));
                    }
                    if pill(ui, crate::tr!("ui-shuffle"), Some(icon::SHUFFLE), false).clicked() {
                        app.actions.push(Action::Shuffle(liked.clone()));
                    }
                    select_pill(ui, &mut app.selection, &app.page);
                    find_box_right(ui, &mut app.find, &mut app.selection, &app.page, liked);
                });
                ui.add_space(10.0);
            }
            list(ui, &rows, &app.liked, liked, true, plain, ListCtx { sel: &mut app.selection, find: &app.find, drag: &mut app.row_drag, movable: false, page: &app.page, own: false, album: None }, &mut app.actions);
            if more {
                widgets::skeleton_rows(ui, now, 3);
            }
        }
        _ => {
            if app.library.is_none() {
                placeholder(app, ui, now, 2, CARD);
                return;
            }
            let Some(lib) = &app.library else { return };
            let cards = match tab {
                LibTab::Playlists => &lib.playlists,
                LibTab::Albums => &lib.albums,
                LibTab::Artists => &lib.artists,
                LibTab::Podcasts => &lib.podcasts,
                LibTab::Songs | LibTab::Saved | LibTab::History | LibTab::Uploads | LibTab::Downloads => unreachable!(),
            };
            let page = &app.page;
            ui.horizontal(|ui| {
                if tab == LibTab::Playlists && pill(ui, crate::tr!("ui-new-playlist"), None, false).clicked() {
                    app.actions.push(Action::NewPlaylist(Vec::new()));
                }
                if !cards.is_empty() {
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if compact {
                            if library_view_toggle(ui, app.library_grid_view) {
                                app.library_grid_view = !app.library_grid_view;
                            }
                            ui.add_space(6.0);
                        }
                        sort_pill(ui, &mut app.find, page);
                    });
                }
            });
            ui.add_space(14.0);
            // A part that didn't load is empty only for now, so it gets no message.
            let failed = match tab {
                LibTab::Albums => lib.albums_failed,
                LibTab::Artists => lib.artists_failed,
                _ => false,
            };
            if tab != LibTab::Playlists && cards.is_empty() && !failed {
                ui.add_space(20.0);
                ui.label(RichText::new(crate::tr!("nav-empty")).color(theme::text_dim()));
            }
            let side = (tab == LibTab::Playlists).then_some((app.pinned.as_slice(), app.hidden.as_slice()));
            let order = super::collections::pinned_first(side.map_or(&[][..], |s| s.0), cards, app.find.cards(page, cards));
            if compact && !app.library_grid_view {
                compact_card_list(ui, cards, &order, &mut app.actions);
            } else {
                grid(ui, cards, &order, side, &mut app.actions);
            }
        }
    }
}

// ------------------------------------------------------------------ settings

/// Settings' categories, listed in groups down the side of its sheet.
#[derive(Clone, Copy, PartialEq, Eq, Default)]
pub(super) enum SettingsTab {
    Playback,
    Sound,
    Equalizer,
    Lyrics,
    Videos,
    Content,
    Themes,
    Appearance,
    Mini,
    AppIcon,
    #[default]
    Account,
    Connections,
    Discord,
    General,
    Downloads,
    Shortcuts,
    Advanced,
    About,
}

/// What a category's row shows beside its name: one of the icon font's glyphs, or a Lucide
/// outline the font hasn't got.
enum TabIcon {
    Glyph(char),
    Path(&'static str),
}

/// Lucide 0.460's outlines (ISC, as the icon font), as path data in its 24-unit box.
mod tab_icons {
    pub const SLIDERS: &str = "M4 21v-7M4 10V3M12 21v-9M12 8V3M20 21v-5M20 12V3M2 14h4M10 8h4M18 16h4";
    pub const CLAPPERBOARD: &str = "M20.2 6 3 11l-.9-2.4c-.3-1.1.3-2.2 1.3-2.5l13.5-4c1.1-.3 2.2.3 2.5 1.3ZM6.2 5.3l3.1 3.9M12.4 3.4l3.1 4M3 11h18v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z";
    pub const SHIELD: &str = "M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z";
    pub const PALETTE: &str = "M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2zM13 6.5a.5.5 0 1 0 1 0a.5.5 0 1 0-1 0M17 10.5a.5.5 0 1 0 1 0a.5.5 0 1 0-1 0M8 7.5a.5.5 0 1 0 1 0a.5.5 0 1 0-1 0M6 12.5a.5.5 0 1 0 1 0a.5.5 0 1 0-1 0";
    pub const PAINTBRUSH: &str = "M14.622 17.897l-10.68-2.913M18.376 2.622a1 1 0 1 1 3.002 3.002L17.36 9.643a.5.5 0 0 0 0 .707l.944.944a2.41 2.41 0 0 1 0 3.408l-.944.944a.5.5 0 0 1-.707 0L8.354 7.348a.5.5 0 0 1 0-.707l.944-.944a2.41 2.41 0 0 1 3.408 0l.944.944a.5.5 0 0 0 .707 0zM9 8c-1.804 2.71-3.97 3.46-6.583 3.948a.507.507 0 0 0-.302.819l7.32 8.883a1 1 0 0 0 1.185.204C12.735 20.405 16 16.792 16 15";
    pub const IMAGE: &str = "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zM7 9a2 2 0 1 0 4 0a2 2 0 1 0-4 0M21 15l-3.086-3.086a2 2 0 0 0-2.828 0L6 21";
    pub const GAMEPAD: &str = "M6 11h4M8 9v4M15 12h.01M18 10h.01M17.32 5H6.68a4 4 0 0 0-3.978 3.59c-.006.052-.01.101-.017.152C2.604 9.416 2 14.456 2 16a3 3 0 0 0 3 3c1 0 1.5-.5 2-1l1.414-1.414A2 2 0 0 1 9.828 16h4.344a2 2 0 0 1 1.414.586L17 18c.5.5 1 1 2 1a3 3 0 0 0 3-3c0-1.545-.604-6.584-.685-7.258-.007-.05-.011-.1-.017-.151A4 4 0 0 0 17.32 5z";
    pub const KEYBOARD: &str = "M10 8h.01M12 12h.01M14 8h.01M16 12h.01M18 8h.01M6 8h.01M7 16h10M8 12h.01M4 4h16a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z";
    pub const WRENCH: &str = "M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z";
    pub const INFO: &str = "M2 12a10 10 0 1 0 20 0a10 10 0 1 0-20 0M12 16v-4M12 8h.01";
}

impl SettingsTab {
    /// In the order they're listed.
    pub(super) const ALL: [Self; 18] = [
        Self::Playback,
        Self::Sound,
        Self::Equalizer,
        Self::Lyrics,
        Self::Videos,
        Self::Content,
        Self::Themes,
        Self::Appearance,
        Self::Mini,
        Self::AppIcon,
        Self::Account,
        Self::Connections,
        Self::Discord,
        Self::General,
        Self::Downloads,
        Self::Shortcuts,
        Self::Advanced,
        Self::About,
    ];

    /// The categories under their group's heading.
    fn groups() -> [(&'static str, &'static [Self]); 4] {
        use SettingsTab::*;
        [
            (tr!("settings-group-listening"), &[Playback, Sound, Equalizer, Lyrics, Videos, Content]),
            (tr!("settings-group-look"), &[Themes, Appearance, Mini, AppIcon]),
            (tr!("settings-group-accounts"), &[Account, Connections, Discord]),
            (tr!("settings-group-app"), &[General, Downloads, Shortcuts, Advanced, About]),
        ]
    }

    pub(super) fn label(self) -> &'static str {
        match self {
            Self::Playback => tr!("settings-playback"),
            Self::Sound => tr!("settings-sound"),
            Self::Equalizer => tr!("settings-equalizer"),
            Self::Lyrics => tr!("settings-lyrics"),
            Self::Videos => tr!("settings-music-videos"),
            Self::Content => tr!("settings-content-and-ratings"),
            Self::Themes => tr!("settings-themes"),
            Self::Appearance => tr!("settings-appearance"),
            Self::Mini => tr!("settings-mini-player"),
            Self::AppIcon => tr!("settings-app-icon"),
            Self::Account => tr!("settings-account"),
            Self::Connections => tr!("settings-connections"),
            // A name, as its own section has it.
            Self::Discord => "Discord",
            Self::General => tr!("settings-general"),
            Self::Downloads => tr!("settings-downloads"),
            Self::Shortcuts => tr!("settings-keyboard-shortcuts"),
            Self::Advanced => tr!("settings-advanced"),
            Self::About => tr!("settings-about"),
        }
    }

    fn icon(self) -> TabIcon {
        use TabIcon::{Glyph, Path};
        match self {
            Self::Playback => Glyph(icon::PLAY),
            Self::Sound => Glyph(icon::VOLUME_2),
            Self::Equalizer => Path(tab_icons::SLIDERS),
            Self::Lyrics => Glyph(icon::MIC_VOCAL),
            Self::Videos => Path(tab_icons::CLAPPERBOARD),
            Self::Content => Path(tab_icons::SHIELD),
            Self::Themes => Path(tab_icons::PALETTE),
            Self::Appearance => Path(tab_icons::PAINTBRUSH),
            Self::Mini => Glyph(icon::PICTURE_IN_PICTURE),
            Self::AppIcon => Path(tab_icons::IMAGE),
            Self::Account => Glyph(icon::CIRCLE_USER),
            Self::Connections => Glyph(icon::LINK),
            Self::Discord => Path(tab_icons::GAMEPAD),
            Self::General => Glyph(icon::SETTINGS),
            Self::Downloads => Glyph(icon::DOWNLOAD),
            Self::Shortcuts => Path(tab_icons::KEYBOARD),
            Self::Advanced => Path(tab_icons::WRENCH),
            Self::About => Path(tab_icons::INFO),
        }
    }

    fn paint_icon(self, ui: &Ui, center: egui::Pos2, size: f32, color: Color32) {
        match self.icon() {
            TabIcon::Glyph(g) => widgets::icon_at(ui, center, g, size, color),
            TabIcon::Path(d) => super::vector::lucide(ui, d, center, size, color),
        }
    }
}

/// What Settings' search box is looking for, for the frame being drawn. Only Settings
/// sets it, so the rows and cards other pages borrow stay as they are.
#[derive(Default)]
struct SettingsFilter {
    words: Vec<String>,
    /// The section and category being drawn, which count as part of each row's text.
    section: String,
    tab: &'static str,
    /// What's shown so far, in this section and on the whole page.
    in_section: usize,
    total: usize,
}

thread_local! {
    static FILTER: RefCell<SettingsFilter> = RefCell::default();
}

/// Every word is in `text` or the name of its section, as it's spelt there or in either
/// spelling. As spelt, so a word half typed ("colou") still finds "colours". `words` are
/// lowercase.
fn words_match(words: &[String], section: &str, text: &str) -> bool {
    words_in(words, section, text, false)
}

/// [`words_match`] for a theme's card. Its description is prose, which has a short word
/// inside a longer one often ("mini" in "Minimal"), so there a short word must be a
/// whole one.
fn theme_match(words: &[String], section: &str, text: &str) -> bool {
    words_in(words, section, text, true)
}

fn words_in(words: &[String], section: &str, text: &str, whole: bool) -> bool {
    let (section, text) = (section.to_lowercase(), text.to_lowercase());
    let (section_one, text_one) = (one_spelling(&section), one_spelling(&text));
    words.iter().enumerate().all(|(i, w)| {
        let (one, last) = (one_spelling(w), i + 1 == words.len());
        let found = |s: &&String, w: &str| if whole { word_in(s, w, last) } else { s.contains(w) };
        [&section, &text].iter().any(|s| found(s, w)) || [&section_one, &text_one].iter().any(|s| found(s, &one))
    })
}

/// Whether `w` is in `s`, a short word as a whole one there, or with an "s", unless it's
/// the `last` word, which may be half typed: then as the start of one.
fn word_in(s: &str, w: &str, last: bool) -> bool {
    if w.len() > 4 || !w.chars().all(|c| c.is_ascii_alphanumeric()) {
        return s.contains(w);
    }
    s.split(|c: char| !c.is_alphanumeric()).any(|t| if last { t.starts_with(w) } else { t == w || t.strip_suffix('s') == Some(w) })
}

/// British and American spellings as one, so "centred" finds "Centered" and "color"
/// finds "Colours".
fn one_spelling(s: &str) -> String {
    s.replace("centred", "centered").replace("centre", "center").replace("colour", "color")
}

pub(super) fn filtering() -> bool {
    FILTER.with_borrow(|f| !f.words.is_empty())
}

/// Whether what's looked for is in `text`, and it isn't counted as shown.
fn filter_hit(text: &str) -> bool {
    FILTER.with_borrow(|f| f.words.is_empty() || words_match(&f.words, &f.section, text))
}

/// Whether something described by `text` is shown. In a search it's counted, and set off
/// from what's above it, as the rows that would have gone between aren't there.
pub(super) fn filter_show(ui: &mut Ui, text: &str) -> bool {
    if !filtering() {
        return true;
    }
    if !filter_hit(text) {
        return false;
    }
    let first = FILTER.with_borrow_mut(|f| {
        f.in_section += 1;
        f.total += 1;
        f.in_section == 1
    });
    if !first {
        divider_line(ui);
    }
    true
}

/// A window narrower than this has Settings fill it, its categories a page of their own.
const SETTINGS_NARROW: f32 = 860.0;
/// The sheet's largest size, for a big monitor.
const SETTINGS_MAX: Vec2 = vec2(1180.0, 860.0);
const SETTINGS_NAV: f32 = 236.0;
const SETTINGS_HEAD: f32 = 56.0;
const SETTINGS_COLUMN: f32 = 760.0;
const SETTINGS_SEARCH_H: f32 = 34.0;
/// Written seconds for the narrow settings list <-> category transition
/// (about 270ms at the usual animation speed, like the other transitions).
const SETTINGS_NAV_SECS: f32 = 0.42;

/// Where the two narrow-settings screens sit at transition value `t`
/// (0 = category list, 1 = category page), as the mobile app's nested
/// Cupertino push draws them: the list parallaxes left by a third of the
/// width and darkens, the page slides in from the right over it with a
/// shadow on its left edge. Running `t` backwards is the pop.
#[derive(Clone, Copy, Debug, PartialEq)]
struct SettingsNavGeometry {
    list_dx: f32,
    page_dx: f32,
    /// Darkening over the list, 0..=1 alpha.
    list_dim: f32,
    /// The page's left-edge shadow, 0..=1 alpha; gone once it has landed.
    page_shadow: f32,
    /// The header's list title and category cluster: short slides with a
    /// fade, so the back button stays where it can be pressed throughout.
    list_title_dx: f32,
    list_title_alpha: f32,
    page_title_dx: f32,
    page_title_alpha: f32,
}

fn settings_nav_geometry(width: f32, t: f32) -> SettingsNavGeometry {
    let t = t.clamp(0.0, 1.0);
    SettingsNavGeometry {
        list_dx: -width / 3.0 * t,
        page_dx: width * (1.0 - t),
        list_dim: 0.28 * t,
        page_shadow: 0.30 * (1.0 - t),
        list_title_dx: -48.0 * t,
        list_title_alpha: 1.0 - t,
        page_title_dx: 64.0 * (1.0 - t),
        page_title_alpha: t,
    }
}

/// Whether the narrow settings transition snaps instead of animating: the
/// sheet is opening (a category opened directly must not slide in twice,
/// once with the sheet and once across it), the window has just become
/// narrow, or a search is filtering (search results are not a transition).
fn settings_nav_snap(was_open: bool, was_narrow: bool, filtering: bool, was_filtering: bool) -> bool {
    !was_open || !was_narrow || filtering || was_filtering
}

/// The drag-scroll source for a settings scroll area: Compact (the mobile
/// display) only, always on for the cursor as well as touch, wheel kept,
/// no scroll bar. `None` leaves egui's default, so Medium's narrow window
/// and Wide are unchanged.
fn settings_scroll_source(compact: bool) -> Option<egui::scroll_area::ScrollSource> {
    compact.then_some(egui::scroll_area::ScrollSource {
        drag: egui::scroll_area::DragScroll::Always,
        mouse_wheel: true,
        scroll_bar: false,
    })
}

fn settings_drag_scroll(area: egui::ScrollArea, compact: bool) -> egui::ScrollArea {
    match settings_scroll_source(compact) {
        Some(source) => area.scroll_source(source).scroll_bar_visibility(egui::scroll_area::ScrollBarVisibility::AlwaysHidden),
        None => area,
    }
}

/// The narrow settings screens' fixed scopes. A screen is drawn landed (the
/// sheet's own child) and mid-transition (a translated child beside the other
/// screen); with an automatic scope those are different `Ui`s, so every
/// descendant's automatic ID — the scroll areas' included — changed as the
/// transition landed and the scroll offset jumped back to the top. A fixed
/// scope per screen, the same landed and moving, keeps the IDs (and so the
/// offsets) continuous. The two scopes differ: sharing one would make the
/// list's and the page's automatic IDs collide while both are drawn.
const SETTINGS_LIST_SCOPE: &str = "settings-list-screen";
const SETTINGS_PAGE_SCOPE: &str = "settings-page-screen";

/// One settings screen's `Ui`: `rect` is where it is drawn (translated
/// mid-transition), `clip` the sheet area it may show in.
fn settings_screen_ui(ui: &mut Ui, rect: Rect, clip: Rect, scope: &'static str) -> Ui {
    let mut child = ui.new_child(egui::UiBuilder::new().max_rect(rect).scope_id(egui::Id::unique(scope)));
    child.set_clip_rect(clip.intersect(ui.clip_rect()));
    child
}

/// The category list's scroll area. Its ID hangs off the list screen's fixed
/// scope, so it is the same landed and mid-transition.
fn settings_nav_scroll_area(compact: bool) -> egui::ScrollArea {
    settings_drag_scroll(egui::ScrollArea::vertical().id_salt("settings-nav").auto_shrink(false), compact)
}

/// The category body's scroll area, one offset per category (`None` while a
/// search's results are showing). Its ID hangs off the page screen's fixed
/// scope, so it is the same landed and mid-transition.
fn settings_body_scroll_area(tab: Option<&'static str>, compact: bool) -> egui::ScrollArea {
    settings_drag_scroll(egui::ScrollArea::vertical().id_salt(("settings", tab)).auto_shrink(false), compact)
}

fn settings_nav_moving_id() -> egui::Id {
    egui::Id::unique("settings-nav-moving")
}

/// How much a settings control dims when disabled. While the narrow
/// transition moves, both screens are disabled so neither takes input, but
/// they are not greyed out: the slide and the list's darkening are the
/// transition's own look. A control disabled for its own reasons dims
/// again as soon as the transition lands.
fn settings_control_fade(ui: &Ui, disabled: f32) -> f32 {
    let moving = ui.ctx().data(|d| d.get_temp::<bool>(settings_nav_moving_id())).unwrap_or(false);
    if ui.is_enabled() || moving { 1.0 } else { disabled }
}

/// What the narrow settings sheet was doing last frame, for the transition.
#[derive(Clone, Copy, Default)]
struct SettingsNavState {
    was_open: bool,
    was_narrow: bool,
    was_page: bool,
    was_filtering: bool,
}

/// The sheet is gone: forget the drag and the transition, and stop reporting
/// a transition as moving. Closing mid-transition used to leave the moving
/// flag set, so a control disabled for its own reasons stayed undimmed
/// wherever it was next drawn.
fn settings_sheet_gone(ctx: &egui::Context, drag_id: egui::Id, nav_id: egui::Id) {
    ctx.data_mut(|d| {
        d.insert_temp(drag_id, super::mobile_sheet::SheetDragState::default());
        d.insert_temp(nav_id, SettingsNavState::default());
        d.insert_temp(settings_nav_moving_id(), false);
    });
}

/// The sheet's drag state for this frame. Reopening — including while the
/// sheet is still sliding out, before it is gone — starts at rest: a dismiss
/// drag's kept offset (or a return glide) must not carry into the reopened
/// sheet. While it stays open, or while it is closing, the state is kept, so
/// the slide out keeps its offset.
fn settings_sheet_drag_state(
    ctx: &egui::Context,
    drag_id: egui::Id,
    was_open: bool,
    open: bool,
) -> super::mobile_sheet::SheetDragState {
    if open && !was_open {
        let state = super::mobile_sheet::SheetDragState::default();
        ctx.data_mut(|d| d.insert_temp(drag_id, state));
        state
    } else {
        ctx.data(|d| d.get_temp::<super::mobile_sheet::SheetDragState>(drag_id)).unwrap_or_default()
    }
}

/// Toggle button for Compact Library view mode (2-column Tile Grid vs List rows).
fn library_view_toggle(ui: &mut Ui, grid_view: bool) -> bool {
    let (r, resp) = ui.allocate_exact_size(Vec2::splat(34.0), Sense::click());
    let resp = resp.on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.14);
    ui.painter().circle_filled(r.center(), 16.0, theme::glass(0.08 + 0.08 * h));
    let fg = theme::lerp_color(theme::text_dim(), theme::text(), h);
    let c = r.center();
    if grid_view {
        // Show 3-line list glyph (clicking switches to List view).
        let stroke = egui::Stroke::new(1.6, fg);
        for dy in [-4.5f32, 0.0, 4.5] {
            ui.painter().line_segment([pos2(c.x - 6.0, c.y + dy), pos2(c.x + 6.0, c.y + dy)], stroke);
        }
    } else {
        // Show 2x2 tile grid glyph (clicking switches to Grid view).
        for dx in [-4.5f32, 1.5] {
            for dy in [-4.5f32, 1.5] {
                ui.painter().rect_filled(Rect::from_min_size(pos2(c.x + dx, c.y + dy), Vec2::splat(4.0)), 1.0, fg);
            }
        }
    }
    resp.clicked()
}

/// Mobile Library list view (56pt rows with 48x48 cover + title + subtitle + vertical `⋮` sheet).
fn compact_card_list(ui: &mut Ui, cards: &[Card], order: &[usize], acts: &mut Vec<Action>) {
    let avail_w = ui.available_width().max(180.0);
    for (k, &i) in order.iter().enumerate() {
        let c = &cards[i];
        let (row_r, resp) = ui.allocate_exact_size(vec2(avail_w, 58.0), Sense::click());
        let resp = resp.on_hover_cursor(egui::CursorIcon::PointingHand);
        let h = theme::anim_bool(ui.ctx(), resp.id.with(("clib-h", k)), resp.hovered(), 0.12);
        if h > 0.005 {
            ui.painter().rect_filled(row_r, 8.0, theme::glass(0.08 * h));
        }
        let img = Rect::from_min_size(pos2(row_r.left() + 4.0, row_r.center().y - 24.0), Vec2::splat(48.0));
        let cr = if c.round { 24.0 } else { 6.0 };
        widgets::paint_cover_fill_rounded(ui, img, &c.thumbs, cr, 1.0, 0.0);
        let more_r = Rect::from_center_size(pos2(row_r.right() - 18.0, row_r.center().y), Vec2::splat(30.0));
        let tx = img.right() + 12.0;
        let tw = (more_r.left() - tx - 8.0).max(40.0);
        let tg = widgets::galley(ui, &c.title, theme::semibold(14.0), theme::text(), tw);
        let sg = widgets::galley(ui, &c.subtitle, theme::regular(12.5), theme::text_dim(), tw);
        let block_h = tg.size().y + if c.subtitle.is_empty() { 0.0 } else { 2.0 + sg.size().y };
        let ty = row_r.center().y - block_h * 0.5;
        ui.painter().galley(pos2(tx, ty), tg.clone(), theme::text());
        if !c.subtitle.is_empty() {
            ui.painter().galley(pos2(tx, ty + tg.size().y + 2.0), sg, theme::text_dim());
        }
        let more = widgets::more_button(ui, more_r, resp.id.with("more"), crate::tr!("ui-options"));
        if more.clicked() || resp.secondary_clicked() {
            super::mobile_sheet::open(ui.ctx(), super::mobile_sheet::from_card(c));
        } else if resp.clicked() {
            acts.push(Action::Open(c.target.clone()));
        }
    }
}

/// The sheet's rect in each display, and the one between them while the
/// display switches (#18): the PC sheet stops above the player bar, the
/// smartphone sheet runs edge to edge to the window's bottom.
fn settings_sheet_rect(screen: Rect, bar_h: f32, top_pc: f32, narrow_pc: bool, compact_t: f32) -> Rect {
    let region_pc = screen.with_max_y(screen.bottom() - bar_h);
    let sheet_pc = if narrow_pc {
        region_pc.with_min_y(region_pc.top() + top_pc)
    } else {
        let room = Rect::from_min_max(pos2(region_pc.left() + 32.0, region_pc.top() + top_pc), pos2(region_pc.right() - 32.0, region_pc.bottom() - 20.0));
        Rect::from_center_size(room.center(), room.size().min(SETTINGS_MAX))
    };
    let sheet_compact = screen.with_min_y(screen.top() + super::titlebar::HEIGHT + 8.0);
    super::tier_lerp_rect(sheet_pc, sheet_compact, compact_t.clamp(0.0, 1.0))
}

/// Settings, as a sheet over the app: its categories down the side and the one picked
/// beside them. `screen`: the whole window; `bar_h`: the PC player bar's
/// height the PC sheet stops above. Mid display-switch the sheet's rect,
/// corner radius and scrim ride `compact_t` between the two displays'
/// sheets, and its narrow/wide structure switches at the fade-through
/// point, the source structure drawing only until then.
pub(super) fn settings_sheet(app: &mut App, ctx: &egui::Context, screen: Rect, bar_h: f32, compact_full_height: bool) {
    // Faded linearly: eased, it would hang on screen most of the way out.
    let e = theme::anim_bool_linear(ctx, "settings-sheet", app.settings_open, 0.16);
    let drag_id = egui::Id::unique("settings-sheet-drag-y");
    let nav_id = egui::Id::unique("settings-nav-state");
    if e <= 0.001 {
        // Opened again, a narrow window starts at the list of categories.
        app.settings_page = false;
        settings_sheet_gone(ctx, drag_id, nav_id);
        // Gone: the remembered area must not keep owning the pointer, or
        // the page's wheel dies behind it (see `layers`).
        super::layers::retire_closed_overlay(ctx, super::layers::settings_sheet());
        return;
    }
    let words: Vec<String> = app.settings_query.to_lowercase().split_whitespace().map(str::to_owned).collect();
    FILTER.set(SettingsFilter { words, ..Default::default() });
    let compact_t = app.compact_t();
    let narrow_pc = screen.width() < SETTINGS_NARROW;
    // The structure on screen: narrow in Compact and in a narrow PC
    // window, wide otherwise, switching with the display at the
    // fade-through point.
    let narrow = narrow_pc || app.compact_shown();
    let narrow_dest = narrow_pc || compact_full_height;
    let tier_source = app.tier_transitioning() && narrow != narrow_dest;
    // Clear of the window's own buttons, which stay over it.
    let top_pc = if super::titlebar::custom() || cfg!(target_os = "macos") { 44.0 } else { 16.0 };
    let top = egui::lerp(top_pc..=(super::titlebar::HEIGHT + 8.0), compact_t);
    let now = ctx.input(|i| i.time);
    let return_secs = theme::secs(super::mobile_sheet::SHEET_DRAG_RETURN_SECS);
    // The narrow list <-> category transition. Compact and Medium's narrow
    // window share it; Wide's tabs do not move. A search's results replace
    // the list without one.
    let filtering_now = filtering();
    let nav_target = app.settings_page && !filtering_now;
    let nav_state = ctx.data(|d| d.get_temp::<SettingsNavState>(nav_id)).unwrap_or_default();
    // Reopening, even mid-slide-out, starts the sheet at rest.
    let drag_state = settings_sheet_drag_state(ctx, drag_id, nav_state.was_open, app.settings_open);
    // A drag offset left behind on leaving Compact rides out with the
    // switch instead of snapping the sheet up.
    let drag_y = drag_state.current_y(now, return_secs) * compact_t;
    if compact_t > 0.001 && drag_state.returning(now, return_secs) {
        ctx.request_repaint();
    }
    let nav_anim_id = egui::Id::unique("settings-nav-t");
    let nav_snap = settings_nav_snap(nav_state.was_open, nav_state.was_narrow, filtering_now, nav_state.was_filtering);
    if !nav_snap && nav_state.was_page != nav_target {
        // The search box gives up its focus as the transition starts, and
        // does not take it back when the list returns.
        ctx.memory_mut(|m| m.surrender_focus(egui::Id::unique("settings-search")));
    }
    let nav_t_raw = if narrow && !nav_snap {
        ctx.animate_bool_with_time(nav_anim_id, nav_target, SETTINGS_NAV_SECS * theme::speed())
    } else {
        ctx.animate_bool_with_time(nav_anim_id, nav_target, 0.0)
    };
    let nav_t = theme::ease_in_out(nav_t_raw);
    let nav_moving = narrow && !filtering_now && ((nav_target && nav_t_raw < 0.999) || (!nav_target && nav_t_raw > 0.001));
    ctx.data_mut(|d| d.insert_temp(settings_nav_moving_id(), nav_moving));
    ctx.data_mut(|d| {
        d.insert_temp(
            nav_id,
            SettingsNavState { was_open: app.settings_open, was_narrow: narrow, was_page: nav_target, was_filtering: filtering_now },
        );
    });
    let sheet = settings_sheet_rect(screen, bar_h, top_pc, narrow_pc, compact_t);
    let slide_y = (1.0 - theme::ease_out(e)) * egui::lerp(14.0..=sheet.height().min(420.0), compact_t)
        + super::mobile_sheet::apply_sheet_drag(drag_y);
    let sheet = sheet.translate(vec2(0.0, slide_y));
    // Over the queue, when it floats over the page too (`layers` rank 3).
    let layer = super::layers::settings_sheet();
    // The scrim's top edge rides the switch: the whole window on PC, below
    // the titlebar in Compact so its buttons stay undimmed.
    let scrim_top = screen.top() + super::titlebar::HEIGHT * compact_t;
    let scrim_full = Rect::from_min_max(pos2(screen.left(), scrim_top), screen.max);
    ctx.layer_painter(layer).rect_filled(scrim_full, 0.0, theme::shade(0.45 * e));
    // The search box's focus rides the switch too: taken away while the
    // source structure draws only, handed back to the destination's box.
    let search_id = egui::Id::unique("settings-search");
    let refocus_id = egui::Id::unique("settings-search-tier-refocus");
    if tier_source && ctx.memory(|m| m.focused()) == Some(search_id) {
        ctx.data_mut(|d| d.insert_temp(refocus_id, true));
    } else if !tier_source && ctx.data(|d| d.get_temp::<bool>(refocus_id).unwrap_or(false)) {
        ctx.data_mut(|d| d.insert_temp(refocus_id, false));
        ctx.memory_mut(|m| m.request_focus(search_id));
    }
    egui::Area::new(layer.id).order(layer.order).fixed_pos(screen.min).constrain(false).interactable(app.settings_open).show(ctx, |ui| {
        ui.set_clip_rect(screen);
        // The app shows through, dimmed, and a click on it closes Settings.
        // The clickable scrim stops above the player bar on PC (the bar
        // stays usable) and reaches the bottom in Compact, riding the
        // switch between the two.
        let scrim_rect = screen.with_max_y(egui::lerp((screen.bottom() - bar_h)..=screen.bottom(), compact_t));
        let scrim = ui.allocate_rect(scrim_rect, Sense::click());
        let drag_h = egui::lerp(top..=super::titlebar::HEIGHT, compact_t);
        let _ = super::titlebar::drag_area(ui, Rect::from_min_size(screen.min, vec2(screen.width(), drag_h)), "settings-scrim");
        ui.multiply_opacity(e);
        let frame = super::notes::surface();
        let [r, g, b, _] = frame.fill.to_srgba_unmultiplied();
        let sheet_fill = Color32::from_rgb(r, g, b);
        let radius_pc = if narrow_pc {
            egui::CornerRadius { nw: frame.corner_radius.nw, ne: frame.corner_radius.ne, sw: 0, se: 0 }
        } else {
            frame.corner_radius
        };
        let lerp_corner = |a: u8, b: u8| egui::lerp(f32::from(a)..=f32::from(b), compact_t).round() as u8;
        let radius = egui::CornerRadius {
            nw: lerp_corner(radius_pc.nw, 20),
            ne: lerp_corner(radius_pc.ne, 20),
            sw: lerp_corner(radius_pc.sw, 0),
            se: lerp_corner(radius_pc.se, 0),
        };
        let frame = frame.fill(sheet_fill).corner_radius(radius);
        ui.painter().add(if narrow { frame.shadow(egui::epaint::Shadow::NONE) } else { frame }.paint(sheet));
        // Clicks on the sheet are its own.
        ui.interact(sheet, ui.scope_id().with("sheet"), Sense::click());
        if tier_source {
            // The source structure draws only until the switch point.
            ui.visuals_mut().disabled_alpha = 1.0;
            ui.disable();
        }
        let line = egui::Stroke::new(1.0, theme::glass(0.07));
        if narrow {
            let mut header_top = sheet.top();
            if compact_t > 0.5 {
                // The whole header drags the sheet closed, registered before
                // the header's buttons so their clicks still land on them.
                // Medium's narrow window keeps the plain header: the drag is
                // the mobile display's alone.
                let handle_band = super::mobile_sheet::sheet_drag_band(sheet, super::mobile_sheet::SETTINGS_SHEET_DRAG_BAND_H);
                let pill_r = Rect::from_center_size(pos2(handle_band.center().x, handle_band.top() + 10.0), vec2(36.0, 4.0));
                ui.painter().rect_filled(pill_r, 2.0, theme::glass(0.32));
                let hresp = ui.interact(handle_band, ui.scope_id().with("settings-drag-handle"), Sense::drag());
                if compact_full_height && hresp.dragged_by(egui::PointerButton::Primary) {
                    let mut state = drag_state;
                    let (origin_y, pos_y) = ctx.input(|i| {
                        let pos = i.pointer.interact_pos().map_or(0.0, |p| p.y);
                        (i.pointer.press_origin().map_or(pos, |p| p.y), pos)
                    });
                    state.drag_to(drag_y, origin_y, pos_y);
                    ctx.data_mut(|d| d.insert_temp(drag_id, state));
                } else if compact_full_height && hresp.drag_stopped_by(egui::PointerButton::Primary) {
                    let vy = ctx.input(|i| i.pointer.velocity().y);
                    if super::mobile_sheet::should_dismiss_sheet(drag_y, vy) {
                        // Keep the offset while it slides out; it resets once gone.
                        let mut state = drag_state;
                        state.release();
                        ctx.data_mut(|d| d.insert_temp(drag_id, state));
                        app.settings_open = false;
                    } else {
                        let mut state = drag_state;
                        state.begin_return(drag_y, now);
                        ctx.data_mut(|d| d.insert_temp(drag_id, state));
                        ctx.request_repaint();
                    }
                }
                header_top += 16.0 * compact_t;
            }
            let header_rect = Rect::from_min_size(pos2(sheet.left(), header_top), vec2(sheet.width(), SETTINGS_HEAD));
            settings_header(app, ui, header_rect, true, nav_t, nav_moving);
            ui.painter().hline(sheet.x_range(), header_top + SETTINGS_HEAD, line);
            let below = sheet.with_min_y(header_top + SETTINGS_HEAD + 1.0);
            if filtering_now {
                let mut list = settings_screen_ui(ui, below, below, SETTINGS_LIST_SCOPE);
                settings_list_screen(app, &mut list, below, app.compact_shown(), true);
            } else if nav_t <= 0.001 {
                let mut list = settings_screen_ui(ui, below, below, SETTINGS_LIST_SCOPE);
                settings_list_screen(app, &mut list, below, app.compact_shown(), false);
            } else if nav_t >= 0.999 {
                let mut page = settings_screen_ui(ui, below, below, SETTINGS_PAGE_SCOPE);
                settings_body(app, &mut page, below, app.compact_shown());
            } else {
                // Both screens at once, neither taking input until it lands:
                // only the header's back and close answer meanwhile. The
                // category body is drawn once, so nothing it asks for (the
                // account, say) is asked twice.
                let geo = settings_nav_geometry(below.width(), nav_t);
                let list_rect = below.translate(vec2(geo.list_dx, 0.0));
                let mut list = settings_screen_ui(ui, list_rect, below, SETTINGS_LIST_SCOPE);
                list.visuals_mut().disabled_alpha = 1.0;
                list.disable();
                settings_list_screen(app, &mut list, list_rect, app.compact_shown(), false);
                ui.painter().rect_filled(below, 0.0, theme::shade(geo.list_dim));
                let page_rect = below.translate(vec2(geo.page_dx, 0.0));
                let shadow = Rect::from_min_max(pos2(page_rect.left() - 24.0, below.top()), pos2(page_rect.left(), below.bottom()));
                super::shell::hgradient(ui.painter(), shadow.intersect(below), Color32::TRANSPARENT, theme::shade(geo.page_shadow));
                ui.painter().rect_filled(page_rect.intersect(below), 0.0, sheet_fill);
                let mut page = settings_screen_ui(ui, page_rect, below, SETTINGS_PAGE_SCOPE);
                page.visuals_mut().disabled_alpha = 1.0;
                page.disable();
                settings_body(app, &mut page, page_rect, app.compact_shown());
            }
        } else {
            let nav = sheet.with_max_x(sheet.left() + SETTINGS_NAV);
            let rr = egui::CornerRadius { nw: radius.nw, sw: radius.sw, ne: 0, se: 0 };
            ui.painter().rect_filled(nav, rr, theme::glass(0.03));
            ui.painter().vline(nav.right(), nav.y_range(), line);
            let mut side = ui.new_child(egui::UiBuilder::new().max_rect(nav.shrink2(vec2(12.0, 14.0))).layout(egui::Layout::top_down(egui::Align::Min)));
            settings_search(app, &mut side);
            side.add_space(6.0);
            settings_nav(app, &mut side, false, false);
            let main = sheet.with_min_x(nav.right() + 1.0);
            settings_header(app, ui, Rect::from_min_size(main.min, vec2(main.width(), SETTINGS_HEAD)), false, 1.0, false);
            ui.painter().hline(main.x_range(), main.top() + SETTINGS_HEAD, line);
            let body_rect = main.with_min_y(main.top() + SETTINGS_HEAD + 1.0);
            let mut page = settings_screen_ui(ui, body_rect, body_rect, SETTINGS_PAGE_SCOPE);
            settings_body(app, &mut page, body_rect, false);
        }
        if scrim.clicked() {
            app.settings_open = false;
        }
    });
    ctx.data_mut(|d| d.insert_temp(settings_nav_moving_id(), false));
    FILTER.take();
}

/// The narrow list screen: the search box over the categories, or over the
/// search's results while filtering.
fn settings_list_screen(app: &mut App, ui: &mut Ui, below: Rect, compact: bool, filtering_now: bool) {
    let mut search = ui.new_child(egui::UiBuilder::new().max_rect(below.shrink2(vec2(16.0, 12.0))).layout(egui::Layout::top_down(egui::Align::Min)));
    search.set_clip_rect(below.intersect(ui.clip_rect()));
    settings_search(app, &mut search);
    let rest = below.with_min_y(search.min_rect().bottom() + 6.0);
    if filtering_now {
        settings_body(app, ui, rest, compact);
    } else {
        let mut nav = ui.new_child(egui::UiBuilder::new().max_rect(rest.shrink2(vec2(10.0, 0.0))));
        nav.set_clip_rect(below.intersect(ui.clip_rect()));
        settings_nav(app, &mut nav, true, compact);
    }
}

/// Above what's on show: where it is, and what closes it. A restart that settings changed
/// here are waiting on is a button in it, so nothing on the page moves for it.
fn settings_header(app: &mut App, ui: &mut Ui, rect: Rect, narrow: bool, nav_t: f32, nav_moving: bool) {
    let page = if filtering() { tr!("settings-search-results") } else { app.settings_tab.label() };
    if !narrow {
        let mut row = ui.new_child(egui::UiBuilder::new().max_rect(rect.shrink2(vec2(24.0, 0.0))).layout(egui::Layout::left_to_right(egui::Align::Center)));
        row.label(RichText::new(tr!("settings-title")).font(theme::regular(14.5)).color(theme::text_dim()));
        widgets::icon_at(&row, pos2(row.cursor().left() + 11.0, rect.center().y), icon::CHEVRON_RIGHT, 14.0, theme::text_faint());
        row.add_space(22.0);
        row.label(RichText::new(page).font(theme::semibold(14.5)).color(theme::text()));
        settings_header_right(app, &mut row, false);
        return;
    }
    // Narrow: the title and back button transition, the close button and
    // restart pill stay put. The back button's short slide keeps it
    // pressable all the way through, so a transition can be reversed
    // mid-flight without jumping.
    let geo = settings_nav_geometry(rect.width(), nav_t);
    let painter = ui.painter().with_clip_rect(rect.intersect(ui.clip_rect()));
    if geo.list_title_alpha > 0.001 {
        let title = widgets::galley(ui, tr!("settings-title"), theme::bold(19.0), theme::text(), rect.width() - 120.0);
        let at = pos2(rect.left() + 16.0 + geo.list_title_dx, rect.center().y - title.size().y / 2.0);
        painter.galley(at, title, theme::with_alpha(theme::text(), geo.list_title_alpha));
    }
    if nav_t > 0.001 {
        let back_rect = Rect::from_center_size(pos2(rect.left() + 27.0 + geo.page_title_dx, rect.center().y), Vec2::splat(34.0));
        let mut back = ui.new_child(egui::UiBuilder::new().max_rect(back_rect));
        back.set_clip_rect(rect.intersect(ui.clip_rect()));
        back.multiply_opacity(geo.page_title_alpha);
        if widgets::icon_button(&mut back, icon::CHEVRON_LEFT, 18.0, crate::tr!("nav-back"), false).clicked() {
            app.settings_page = false;
        }
        let title_x = back_rect.right() + 2.0;
        let title = widgets::galley(ui, page, theme::bold(17.0), theme::text(), (rect.right() - title_x - 96.0).max(40.0));
        let at = pos2(title_x, rect.center().y - title.size().y / 2.0);
        painter.galley(at, title, theme::with_alpha(theme::text(), geo.page_title_alpha));
    }
    let mut row = ui.new_child(egui::UiBuilder::new().max_rect(rect.shrink2(vec2(10.0, 0.0))));
    settings_header_right(app, &mut row, nav_moving);
}

/// The header's fixed right side: close, and the restart pill when a change
/// is waiting on one. While the narrow transition moves, only back and
/// close answer, so the pill waits (drawn as it is, not greyed).
fn settings_header_right(app: &mut App, row: &mut Ui, nav_moving: bool) {
    row.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
        if widgets::icon_button(ui, icon::X, 16.0, crate::tr!("ui-close"), false).clicked() {
            app.settings_open = false;
        }
        let why = restart_reasons(app);
        if !why.is_empty() {
            ui.add_space(6.0);
            let pill_resp = ui
                .scope(|ui| {
                    if nav_moving {
                        ui.visuals_mut().disabled_alpha = 1.0;
                        ui.disable();
                    }
                    pill(ui, tr!("settings-restart-to-apply"), None, true)
                })
                .inner;
            if pill_resp.on_hover_text(why.join("\n\n")).clicked() {
                app.restart(ui.ctx());
            }
        }
    });
}

/// What's been changed that only takes effect from the next start, as each one says it.
fn restart_reasons(app: &App) -> Vec<&'static str> {
    use super::mini;
    use crate::renderer::{self, Renderer};
    let dir = app.backend.data_dir();
    let opengl = renderer::active() == Renderer::OpenGl;
    let mut why = Vec::new();
    if crate::i18n::resolve(app.language.as_deref()) != crate::i18n::current() {
        why.push(tr!("settings-language-restart-desc"));
    }
    // A Wayland window can only be minimized, and can't bring itself back: from the next
    // start the app opens an X11 window instead while this is on.
    if app.close_to_tray && crate::wayland_window() {
        why.push(tr!("settings-close-to-tray-restart-desc"));
    }
    if cfg!(target_os = "linux") && super::titlebar::Choice::load(dir).own_here() != super::titlebar::custom() && std::env::var_os("YTM_NATIVE_TITLEBAR").is_none() {
        why.push(tr!("settings-title-bar-restart-desc"));
    }
    if app.wgpu_renderer != (renderer::active() == Renderer::Wgpu) {
        why.push(tr!("settings-renderer-restart-desc"));
    }
    #[cfg(windows)]
    if app.disable_rtss != crate::rtss::active() {
        why.push(tr!("settings-rtss-restart-desc"));
    }
    // The window type follows from the next start (Close to tray's covers it on).
    if crate::wayland_session() && app.mini_x11 == crate::wayland_window() && !app.close_to_tray {
        why.push(tr!("settings-keep-on-top-wayland-restart-desc"));
    }
    if opengl && mini::pill_saved(dir) != mini::pill_active() {
        why.push(tr!("settings-pill-mini-player-restart-desc"));
    }
    if opengl && crate::backdrop::supported() && crate::backdrop::load(dir) != crate::backdrop::active() {
        why.push(tr!("settings-window-material-restart-desc"));
    }
    if app.proxy_saved != *crate::proxy::active() {
        why.push(tr!("settings-proxy-restart-desc"));
    }
    why
}

/// The settings on show, in a column down the middle of `rect`; in a search, every one
/// that matches.
fn settings_body(app: &mut App, ui: &mut Ui, rect: Rect, compact: bool) {
    let mut area = settings_body_scroll_area(if filtering() { None } else { Some(app.settings_tab.label()) }, compact);
    // Dev hook: YTM_SCROLL=<px> pins the page scroll, for screenshots of lower sections.
    if let Some(y) = super::dev_var("YTM_SCROLL").and_then(|v| v.parse::<f32>().ok()) {
        area = area.vertical_scroll_offset(y);
    }
    let mut column = ui.new_child(egui::UiBuilder::new().max_rect(rect).layout(egui::Layout::top_down(egui::Align::Min)));
    column.set_clip_rect(rect.intersect(ui.clip_rect()));
    area.show_viewport(&mut column, |ui, viewport| {
        let w = ui.available_width();
        let col = (w - 48.0).clamp(0.0, SETTINGS_COLUMN);
        let side = ((w - col) / 2.0).min(127.0) as i8;
        egui::Frame::new().inner_margin(egui::Margin { left: side, right: side, top: 0, bottom: 0 }).show(ui, |ui| {
            ui.set_width(col);
            if filtering() {
                for tab in SettingsTab::ALL {
                    FILTER.with_borrow_mut(|f| f.tab = tab.label());
                    settings_tab(app, ui, tab);
                }
                if FILTER.with_borrow(|f| f.total == 0) {
                    // In the middle of the column, as the other empty pages, not a line in its corner.
                    ui.add_space(96.0);
                    ui.vertical_centered(|ui| {
                        let (r, _) = ui.allocate_exact_size(vec2(36.0, 36.0), Sense::hover());
                        widgets::icon_at(ui, r.center(), icon::SEARCH, 32.0, theme::text_faint());
                        ui.add_space(14.0);
                        ui.label(RichText::new(tr!("settings-no-match", query = app.settings_query.trim())).font(theme::semibold(16.0)).color(theme::text_dim()));
                    });
                }
            } else {
                FILTER.with_borrow_mut(|f| f.tab = app.settings_tab.label());
                settings_tab(app, ui, app.settings_tab);
            }
            ui.add_space(32.0);
        });
        // A search's results follow what's typed.
        if !filtering() {
            // The space the room's own spacing takes counts too: a short page doesn't scroll.
            let h = ui.min_rect().height() + ui.spacing().item_spacing.y;
            let room = settle_room(ui.ctx(), viewport.bottom() - h, (viewport.height() - h).max(0.0), h);
            if room > 0.0 {
                ui.add_space(room);
            }
        }
    });
}

/// Empty room under the settings, `h` tall now, when a section folds away (Discord's,
/// switched off) while scrolled down: while the page shrinks, all the room it takes to
/// stay where it's scrolled to (`needed`), so the section folds up under the pointer
/// rather than pull the page down; then less and less, so the page glides to its end.
/// `fill`: what only fills out a page shorter than the window, which moves nothing, so
/// it isn't part of the glide.
fn settle_room(ctx: &egui::Context, needed: f32, fill: f32, h: f32) -> f32 {
    #[derive(Clone, Copy, Default)]
    struct Settle {
        h: f32,
        /// The room that keeps the page where it was, past `fill`.
        scroll: f32,
        since: f64,
    }
    const SECS: f64 = 0.45;
    let id = egui::Id::unique("settings-settle");
    let now = ctx.input(|i| i.time);
    let mut s = ctx.data(|d| d.get_temp::<Settle>(id)).unwrap_or_default();
    let needed = needed.max(0.0);
    if h < s.h - 0.5 {
        s.scroll = (needed - fill).max(0.0);
        s.since = now;
    }
    s.h = h;
    ctx.data_mut(|d| d.insert_temp(id, s));
    let t = ((now - s.since) / theme::secs(SECS)) as f32;
    // Scrolling back up meanwhile gives it back sooner.
    let room = (fill + s.scroll * (1.0 - theme::ease_in_out(t.clamp(0.0, 1.0)))).min(needed);
    if t < 1.0 && s.scroll > 0.0 {
        ctx.request_repaint();
    }
    room
}

/// Picking a category ends a search: it's where you were looking to go.
fn settings_open(app: &mut App, tab: SettingsTab) {
    app.settings_tab = tab;
    app.settings_query.clear();
    app.settings_page = true;
}

fn settings_tab(app: &mut App, ui: &mut Ui, tab: SettingsTab) {
    match tab {
        SettingsTab::Playback => {
            settings_playback(app, ui);
            settings_tempo(app, ui);
        }
        SettingsTab::Sound => settings_sound(app, ui),
        SettingsTab::Equalizer => settings_equalizer(app, ui),
        SettingsTab::Lyrics => settings_lyrics(app, ui),
        SettingsTab::Videos => settings_videos(app, ui),
        SettingsTab::Content => settings_content(app, ui),
        SettingsTab::Themes => settings_themes(app, ui),
        SettingsTab::Appearance => settings_appearance(app, ui),
        SettingsTab::Mini => settings_mini(app, ui),
        SettingsTab::AppIcon => settings_app_icon(app, ui),
        SettingsTab::Account => settings_account(app, ui),
        SettingsTab::Connections => {
            settings_connections(app, ui);
            super::transfer::settings_section(app, ui);
        }
        SettingsTab::Discord => super::presence::settings(app, ui),
        SettingsTab::General => {
            settings_language(app, ui);
            settings_song_info(app, ui);
            settings_sharing(app, ui);
            settings_home(app, ui);
            settings_window(app, ui);
        }
        SettingsTab::Downloads => settings_downloads(app, ui),
        SettingsTab::Shortcuts => {
            settings_section(ui, tab.label(), None, None, |ui| {
                super::hotkeys::settings_rows(app, ui, &[crate::hotkeys::Cmd::OpenSettings]);
            });
            super::hotkeys::settings_section(app, ui);
            settings_shortcuts(ui);
        }
        SettingsTab::Advanced => {
            settings_advanced(app, ui);
            settings_section(ui, tr!("settings-network"), None, None, |ui| network(app, ui));
            // Last, as most apps keep it.
            settings_storage(app, ui);
        }
        SettingsTab::About => {
            settings_updates(app, ui);
            settings_about(app, ui);
            if !filtering() {
                settings_sign_off(app, ui);
            }
        }
    }
}

/// The categories under their groups' headings. `chevrons`: a narrow window's list, where
/// each one opens as a page of its own.
fn settings_nav(app: &mut App, ui: &mut Ui, chevrons: bool, compact: bool) {
    let accent = app.accent_color();
    let mut pick = None;
    settings_nav_scroll_area(compact).show(ui, |ui| {
        ui.spacing_mut().item_spacing.y = 2.0;
        for (i, (group, tabs)) in SettingsTab::groups().into_iter().enumerate() {
            let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), if i == 0 { 24.0 } else { 34.0 }), Sense::hover());
            ui.painter().text(pos2(rect.left() + 10.0, rect.bottom() - 7.0), Align2::LEFT_BOTTOM, group, theme::semibold(12.0), theme::text_faint());
            for &tab in tabs {
                let selected = !chevrons && !filtering() && tab == app.settings_tab;
                if settings_nav_row(ui, tab, selected, chevrons, accent).clicked() {
                    pick = Some(tab);
                }
            }
        }
        ui.add_space(10.0);
    });
    if let Some(t) = pick {
        settings_open(app, t);
    }
}

fn settings_nav_row(ui: &mut Ui, tab: SettingsTab, selected: bool, chevron: bool, accent: Color32) -> egui::Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), if chevron { 44.0 } else { 32.0 }), Sense::click());
    let resp = named(resp, tab.label()).on_hover_cursor(egui::CursorIcon::PointingHand);
    // Too long for the column, it ends in "…", in full on hover.
    let room = rect.width() - 40.0 - if chevron { 32.0 } else { 10.0 };
    let text = widgets::galley_based(ui, tab.label(), theme::semibold(13.5), Color32::PLACEHOLDER, room, widgets::ui_base());
    let resp = if widgets::is_elided(&text, tab.label()) { resp.on_hover_text(tab.label()) } else { resp };
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    let s = theme::anim_bool(ui.ctx(), resp.id.with("s"), selected, 0.15);
    if h + s > 0.0 {
        ui.painter().rect_filled(rect, theme::corner(8.0), theme::glass(0.05 * h + 0.09 * s));
    }
    let color = theme::lerp_color(theme::text_dim(), theme::text(), h.max(s));
    tab.paint_icon(ui, pos2(rect.left() + 20.0, rect.center().y), 16.0, theme::lerp_color(color, accent, s));
    ui.painter().galley(pos2(rect.left() + 40.0, rect.center().y - text.size().y / 2.0), text, color);
    if chevron {
        widgets::icon_at(ui, pos2(rect.right() - 16.0, rect.center().y), icon::CHEVRON_RIGHT, 15.0, theme::text_faint());
    }
    resp
}

fn settings_search(app: &mut App, ui: &mut Ui) {
    settings_search_box(&mut app.settings_query, ui);
}

/// The settings search box itself. While the narrow transition moves, the
/// list screen is disabled, and the box must stay inert with it: the global
/// keys below (`/` to focus, Esc to clear) and the clear button's refocus
/// used to answer anyway, so typing mid-transition landed in the query.
/// Returns the text field's response.
fn settings_search_box(query: &mut String, ui: &mut Ui) -> egui::Response {
    let enabled = ui.is_enabled();
    let (rect, field) = ui.allocate_exact_size(vec2(ui.available_width(), SETTINGS_SEARCH_H), Sense::click());
    let field = field.on_hover_cursor(egui::CursorIcon::Text);
    ui.painter().rect_filled(rect, theme::corner(9.0), theme::glass(0.07));
    widgets::icon_at(ui, pos2(rect.left() + 16.0, rect.center().y), icon::SEARCH, 14.0, theme::text_dim());
    let clearable = !query.is_empty();
    let end = rect.right() - if clearable { 32.0 } else { 34.0 };
    let inner = Rect::from_min_max(pos2(rect.left() + 31.0, rect.top() + 3.0), pos2(end, rect.bottom() - 3.0));
    let hint = tr!("settings-search-box");
    let edit = ui.put(
        inner,
        egui::TextEdit::singleline(query)
            .id(egui::Id::unique("settings-search"))
            .hint_text(widgets::ui_text(hint, egui::TextStyle::Body.resolve(ui.style()), theme::text_faint()))
            .font(theme::regular(13.5))
            .frame(egui::Frame::NONE)
            .align(Align2::LEFT_CENTER)
            .desired_width(inner.width()),
    ).accessible_name(hint);
    if clearable {
        let x = Rect::from_center_size(pos2(rect.right() - 17.0, rect.center().y), Vec2::splat(24.0));
        let resp = named(ui.interact(x, ui.scope_id().with("settings-clear"), Sense::click()), tr!("settings-clear")).on_hover_cursor(egui::CursorIcon::PointingHand);
        let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.15);
        if h > 0.0 {
            ui.painter().circle_filled(x.center(), 12.0, theme::glass(0.10 * h));
        }
        widgets::icon_at(ui, x.center(), icon::X, 13.0, theme::lerp_color(theme::text_dim(), theme::text(), h));
        if enabled && resp.clicked() {
            query.clear();
            edit.request_focus();
        }
    } else if !edit.has_focus() {
        // `/` goes to the search box, as on the web.
        let key = Rect::from_center_size(pos2(rect.right() - 17.0, rect.center().y), vec2(18.0, 18.0));
        ui.painter().rect_stroke(key, theme::corner(4.0), egui::Stroke::new(1.0, theme::glass(0.16)), egui::StrokeKind::Inside);
        ui.painter().text(key.center(), Align2::CENTER_CENTER, "/", theme::semibold(11.0), theme::text_faint());
    }
    if enabled && (field.clicked() || (!ui.ctx().egui_wants_keyboard_input() && ui.input(|i| i.key_pressed(egui::Key::Slash)))) {
        edit.request_focus();
    }
    // Esc takes the focus from a text box: it clears this one too.
    if enabled && edit.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Escape)) {
        query.clear();
    }
    edit
}


/// Settings › Account: signing in and out, and which channel to use.
fn settings_account(app: &mut App, ui: &mut Ui) {
    let busy = app.signing_in.load(Ordering::Relaxed);
    let (mut sign_in, mut sign_out) = (false, false);
    // Asked again now and then while Settings shows: a failed ask, or a channel made since.
    let now = ui.input(|i| i.time);
    if app.logged_in && app.channels_asked.is_none_or(|at| now - at > 60.0) {
        // Through the pin scope's gate: never a second ask in flight.
        // Automatic, not a manual refresh: it must not reset the pin
        // scope's bounded retry however often Settings shows.
        app.request_channels_auto(now);
    }
    settings_section(ui, tr!("settings-account"), None, None, |ui| {
        if app.logged_in {
            let name = app.account_name.clone().unwrap_or_else(|| "YouTube Music".to_owned());
            let desc = if cfg!(windows) { tr!("settings-signed-in-desc") } else { tr!("settings-signed-in-desc-system") };
            setting_row(ui, &name, Some(desc), |ui| {
                sign_out = pill(ui, tr!("settings-sign-out"), Some(icon::LOG_OUT), false).clicked();
            });
            // Also with one, when the one in use isn't it (a brand channel since deleted).
            if app.channels.as_ref().is_some_and(|c| c.list.len() > 1 || !c.list.iter().any(|l| l.page_id == c.current)) {
                divider(ui);
                setting_row(ui, tr!("settings-channel"), Some(tr!("settings-channel-desc")), |ui| {
                    channel_picker(app, ui);
                });
            }
        } else {
            setting_row(ui, tr!("settings-not-signed-in"), Some(tr!("settings-not-signed-in-desc")), |ui| {
                if busy {
                    widgets::loader(ui);
                } else {
                    sign_in = pill(ui, tr!("settings-sign-in-with-google"), Some(icon::CIRCLE_USER), true).clicked();
                }
            });
            divider(ui);
            setting_row(ui, tr!("settings-sign-in-with-cookies"), Some(tr!("settings-sign-in-with-cookies-desc")), |ui| {
                if pill(ui, tr!("settings-paste-cookies"), None, false).clicked() {
                    app.cookie_import_open = !app.cookie_import_open;
                }
            });
            if app.cookie_import_open {
                ui.add_space(4.0);
                if super::account::cookie_paste_box(
                    ui,
                    &mut app.cookie_input,
                    tr!("settings-cookie-instructions"),
                    tr!("settings-cookie-hint"),
                    "https://www.youtube.com/",
                    busy,
                ) {
                    let cookie = super::account::normalize_cookie_header(&app.cookie_input);
                    if !cookie.is_empty() {
                        app.backend.request(crate::backend::Req::SetCookie(cookie));
                        app.cookie_input.clear();
                        app.cookie_import_open = false;
                    }
                }
            }
        }
    });
    if busy && !filtering() {
        ui.add_space(6.0);
        widgets::note(ui, tr!("settings-sign-in-finish"), theme::regular(12.5), theme::text_dim());
    }
    if sign_in {
        app.start_sign_in(ui.ctx());
    }
    if sign_out {
        app.settle_now();
        app.backend.request(crate::backend::Req::Logout);
    }
}

fn channel_picker(app: &mut App, ui: &mut Ui) {
    let Some(crate::backend::Channels { list, current, epoch, .. }) = &app.channels else { return };
    // A brand channel often has the account's name: the handle, or "No channel" (as
    // YouTube's switcher says), tells them apart.
    let label = |c: &crate::ytm::Channel| match (&c.handle, c.has_channel) {
        (Some(h), _) => format!("{} ({h})", c.name),
        (None, false) => tr!("settings-no-channel", name = c.name.as_str()),
        (None, true) => c.name.clone(),
    };
    // The button is narrower: a handle alone is enough there.
    let shown = match list.iter().find(|c| c.page_id == *current) {
        Some(c) => c.handle.clone().unwrap_or_else(|| label(c)),
        None => tr!("settings-another-channel").to_owned(),
    };
    // A transfer would go on as the new channel.
    if app.transfer.running() {
        widgets::note(ui, tr!("settings-channel-not-during-transfer"), theme::regular(13.0), theme::text_dim());
        return;
    }
    let switching = app.switching_to.is_some();
    let btn = dropdown_button(ui, if switching { tr!("settings-switching") } else { &shown }, 220.0, tr!("settings-channel"));
    let mut pick = None;
    widgets::menu_popup(&btn).show(|ui| {
        widgets::menu_body(ui, 300.0);
        dropdown_list(ui, 320.0, |ui| {
            for c in list {
                if option_row(ui, &label(c), c.page_id == *current).clicked() {
                    pick = Some(c.clone());
                    ui.close();
                }
            }
        });
    });
    if let Some(c) = pick.filter(|c| c.page_id != *current && !switching) {
        app.switching_to = Some(label(&c));
        let epoch = *epoch;
        app.settle_now();
        app.backend.request(crate::backend::Req::SwitchChannel { page_id: c.page_id, epoch });
    }
}

/// Settings › Playback.
fn settings_playback(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-playback"), None, None, |ui| {
        setting_row(ui, tr!("settings-autoplay"), Some(tr!("settings-autoplay-desc")), |ui| {
            toggle(ui, &mut app.autoplay, tr!("settings-autoplay"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-pick-up-queue"), Some(tr!("settings-pick-up-queue-desc")), |ui| {
            toggle(ui, &mut app.pick_up_queue, tr!("settings-pick-up-queue"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-resume-on-open"), Some(tr!("settings-resume-on-open-desc")), |ui| {
            toggle(ui, &mut app.resume_on_open, tr!("settings-resume-on-open"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-shuffle-unplayed-albums"), Some(tr!("settings-shuffle-unplayed-albums-desc")), |ui| {
            toggle(ui, &mut app.shuffle_unplayed_albums, tr!("settings-shuffle-unplayed-albums"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-smart-shuffle"), Some(tr!("settings-smart-shuffle-desc")), |ui| {
            if toggle(ui, &mut app.smart_shuffle, tr!("settings-smart-shuffle")).changed() {
                if app.smart_shuffle {
                    app.smart_mix();
                } else {
                    app.queue.drop_mixed();
                }
            }
        });
        divider(ui);
        // Off (and shown off) while crossfade is on: songs overlap rather than chaining end to end.
        ui.add_enabled_ui(!app.crossfade, |ui| {
            setting_row(ui, tr!("settings-gapless-playback"), Some(tr!("settings-gapless-playback-desc")), |ui| {
                let mut on = !app.crossfade && app.gapless;
                if toggle(ui, &mut on, tr!("settings-gapless-playback")).changed() {
                    app.gapless = on;
                    app.set_gapless();
                }
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-crossfade-songs"), Some(tr!("settings-crossfade-songs-desc")), |ui| {
            if toggle(ui, &mut app.crossfade, tr!("settings-crossfade-songs")).changed() {
                app.set_crossfade();
            }
        });
        if app.crossfade {
            divider(ui);
            setting_row_wide(ui, tr!("settings-crossfade-length"), None, SLIDER_W, |ui| {
                if seconds_slider(ui, &mut app.crossfade_secs, 1..=super::CROSSFADE_MAX, tr!("settings-crossfade-length")).changed() {
                    app.set_crossfade();
                }
            });
            divider(ui);
            let title = tr!("settings-crossfade-style");
            setting_row(ui, title, Some(tr!("settings-crossfade-style-desc")), |ui| {
                let btn = dropdown_button(ui, app.crossfade_style.label(), 160.0, title);
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 160.0);
                    for style in crate::audio::CrossfadeStyle::ALL {
                        if option_row(ui, style.label(), style == app.crossfade_style).clicked() {
                            app.crossfade_style = style;
                            app.audio.set_crossfade_style(style);
                            ui.close();
                        }
                    }
                });
            });
            divider(ui);
            setting_row(ui, tr!("settings-crossfade-when-skipping"), Some(tr!("settings-crossfade-when-skipping-desc")), |ui| {
                toggle(ui, &mut app.crossfade_skips, tr!("settings-crossfade-when-skipping"));
            });
        }
        divider(ui);
        setting_row(ui, tr!("settings-skip-silence"), Some(tr!("settings-skip-silence-desc")), |ui| {
            if toggle(ui, &mut app.skip_silence, tr!("settings-skip-silence")).changed() {
                app.audio.set_skip_silence(app.skip_silence);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-keep-screen-on"), Some(tr!("settings-keep-screen-on-desc")), |ui| {
            toggle(ui, &mut app.keep_screen_on, tr!("settings-keep-screen-on"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-double-click-play"), Some(tr!("settings-double-click-play-desc")), |ui| {
            toggle(ui, &mut app.double_click_to_play, tr!("settings-double-click-play"));
        });
    });
}

/// Settings › Content & ratings: what's shown, and what a like or dislike does.
fn settings_content(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-content"), None, None, |ui| {
        setting_row(ui, tr!("settings-hide-explicit-songs"), Some(tr!("settings-hide-explicit-songs-desc")), |ui| {
            if toggle(ui, &mut app.hide_explicit, tr!("settings-hide-explicit-songs")).changed() {
                app.set_hide_explicit();
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-show-podcasts"), Some(tr!("settings-show-podcasts-desc")), |ui| {
            if toggle(ui, &mut app.show_podcasts, tr!("settings-show-podcasts")).changed() {
                app.set_show_podcasts();
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-playlist-suggestions"), Some(tr!("settings-playlist-suggestions-desc")), |ui| {
            toggle(ui, &mut app.playlist_suggestions, tr!("settings-playlist-suggestions"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-show-comments"), Some(tr!("settings-show-comments-desc")), |ui| {
            if toggle(ui, &mut app.show_comments, tr!("settings-show-comments")).changed() && !app.show_comments && app.np_tab == super::NpTab::Comments {
                app.np_tab = super::NpTab::Art;
            }
        });
        divider(ui);
        // Only with hiding on: it's off (and shown off) until then.
        ui.add_enabled_ui(app.hide_explicit, |ui| {
            setting_row(ui, tr!("settings-use-youtubes-restricted-mode"), Some(tr!("settings-use-youtubes-restricted-mode-desc")), |ui| {
                let mut on = app.hide_explicit && app.restricted_mode;
                if toggle(ui, &mut on, tr!("settings-use-youtubes-restricted-mode")).changed() {
                    app.restricted_mode = on;
                    app.set_hide_explicit();
                }
            });
        });
    });
    settings_section(ui, tr!("settings-song-ratings"), None, None, |ui| {
        let ratings = &mut app.rating_settings;
        for (i, (title, description, value)) in [
            (tr!("settings-ratings-player-button"), tr!("settings-ratings-player-button-desc"), &mut ratings.player_button),
            (tr!("settings-ratings-list-icons"), tr!("settings-ratings-list-icons-desc"), &mut ratings.list_icons),
            (tr!("settings-ratings-dim-disliked"), tr!("settings-ratings-dim-disliked-desc"), &mut ratings.dim_disliked),
            (tr!("settings-ratings-skip-disliked"), tr!("settings-ratings-skip-disliked-desc"), &mut ratings.skip_disliked),
            (tr!("settings-ratings-dislike-notices"), tr!("settings-ratings-dislike-notices-desc"), &mut ratings.dislike_notices),
            (tr!("settings-ratings-unlike-notices"), tr!("settings-ratings-unlike-notices-desc"), &mut ratings.unlike_notices),
            (tr!("settings-ratings-safe-likes"), tr!("settings-ratings-safe-likes-desc"), &mut ratings.confirm_unlike),
        ].into_iter().enumerate() {
            if i != 0 {
                divider(ui);
            }
            setting_row(ui, title, Some(description), |ui| {
                toggle(ui, value, title);
            });
        }
        divider(ui);
        setting_row(ui, tr!("settings-ratings-hold-to-remove"), None, |ui| {
            ui.add_enabled_ui(ratings.confirm_unlike, |ui| {
                use super::ratings::{DEFAULT_UNLIKE_MS, MAX_UNLIKE_MS, MIN_UNLIKE_MS};
                let font = egui::TextStyle::Body.resolve(ui.style());
                let width = ui.painter().layout_no_wrap("8888 ms".to_owned(), font, theme::text()).size().x;
                ui.add_sized(vec2(width, 26.0), egui::Label::new(format!("{:.0} ms", ratings.unlike_hold_ms)).halign(egui::Align::RIGHT));
                slider_track(ui, &mut ratings.unlike_hold_ms, (MIN_UNLIKE_MS, MAX_UNLIKE_MS, 50.0), Some(DEFAULT_UNLIKE_MS), 112.0, tr!("settings-ratings-hold-to-remove"));
            });
        });
    });
}

/// Settings › Sound.
fn settings_sound(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-sound"), None, None, |ui| {
        let desc = normalization_desc(app);
        setting_row(ui, tr!("settings-volume-normalization"), Some(&desc), |ui| {
            use crate::audio::Normalize;
            let btn = dropdown_button(ui, app.normalize.label(), 120.0, tr!("settings-volume-normalization"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 120.0);
                for level in Normalize::ALL {
                    if option_row(ui, level.label(), level == app.normalize).clicked() {
                        app.normalize = level;
                        app.audio.set_normalize(level);
                        ui.close();
                    }
                }
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-logarithmic-volume"), Some(tr!("settings-logarithmic-volume-desc")), |ui| {
            if toggle(ui, &mut app.log_volume, tr!("settings-logarithmic-volume")).changed() {
                app.audio.set_log_volume(app.log_volume);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-volume-step"), Some(tr!("settings-volume-step-desc")), |ui| {
            let pct = |s: u32| format!("{s}%");
            let btn = dropdown_button(ui, &pct(app.volume_step), 120.0, tr!("settings-volume-step"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 120.0);
                for step in super::volume_wheel::STEPS {
                    if option_row(ui, &pct(step), step == app.volume_step).clicked() {
                        app.volume_step = step;
                        ui.close();
                    }
                }
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-fade-when-pausing"), Some(tr!("settings-fade-when-pausing-desc")), |ui| {
            if toggle(ui, &mut app.pause_fade, tr!("settings-fade-when-pausing")).changed() {
                app.audio.set_pause_fade(app.pause_fade);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-high-quality-audio"), Some(tr!("settings-high-quality-audio-desc")), |ui| {
            if toggle(ui, &mut app.high_quality, tr!("settings-high-quality-audio")).changed() {
                app.backend.set_high_quality(app.high_quality);
            }
        });
        divider(ui);
        stereo_settings(app, ui);
        divider(ui);
        let desc = if cfg!(windows) { tr!("settings-output-device-desc") } else { tr!("settings-output-device-desc-system") };
        setting_row(ui, tr!("settings-output-device"), Some(desc), |ui| {
            play_on_picker(app, ui);
        });
        divider(ui);
        setting_row(ui, tr!("settings-pinned-devices"), Some(tr!("settings-pinned-devices-desc")), |ui| {
            pinned_device_picker(app, ui, Slot::A);
            ui.add_space(8.0);
            pinned_device_picker(app, ui, Slot::B);
        });
        divider(ui);
        let label = tr!("settings-local-network");
        setting_row(ui, label, Some(tr!("settings-local-network-desc")), |ui| {
            if toggle(ui, &mut app.local_network, label).changed() {
                app.set_local_network();
            }
        });
    });
}

/// Settings › Music videos.
fn settings_videos(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-music-videos"), None, None, |ui| {
        setting_row(ui, tr!("settings-songs-not-videos"), Some(tr!("settings-songs-not-videos-desc")), |ui| {
            toggle(ui, &mut app.play_songs, tr!("settings-songs-not-videos"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-show-music-videos"), Some(tr!("settings-show-music-videos-desc")), |ui| {
            let mut on = app.show_video;
            if toggle(ui, &mut on, tr!("settings-show-music-videos")).changed() {
                app.actions.push(Action::ToggleVideo);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-video-quality"), Some(tr!("settings-video-quality-desc")), |ui| {
            let label = |h: u32| format!("{h}p");
            let btn = dropdown_button(ui, &label(app.video_quality), 120.0, tr!("settings-video-quality"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 120.0);
                for h in super::VIDEO_QUALITIES {
                    if option_row(ui, &label(h), h == app.video_quality).clicked() {
                        super::nowplaying::set_video_quality(app, h);
                        ui.close();
                    }
                }
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-ambient-light"), Some(tr!("settings-ambient-light-desc")), |ui| {
            toggle(ui, &mut app.ambient_light, tr!("settings-ambient-light"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-animated-covers"), Some(tr!("settings-animated-covers-desc")), |ui| {
            toggle(ui, &mut app.animated_covers, tr!("settings-animated-covers"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-hide-videos-in-search"), Some(tr!("settings-hide-videos-in-search-desc")), |ui| {
            toggle(ui, &mut app.hide_search_videos, tr!("settings-hide-videos-in-search"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-home-music-videos"), Some(tr!("settings-home-music-videos-desc")), |ui| {
            if toggle(ui, &mut app.home_videos, tr!("settings-home-music-videos")).changed() {
                app.set_home_videos();
            }
        });
        divider(ui);
        ui.add_enabled_ui(app.home_videos, |ui| {
            setting_row(ui, tr!("settings-widescreen-home-videos"), Some(tr!("settings-widescreen-home-videos-desc")), |ui| {
                let mut on = app.home_videos && app.home_video_widescreen;
                if toggle(ui, &mut on, tr!("settings-widescreen-home-videos")).changed() {
                    app.home_video_widescreen = on;
                }
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-skip-non-music-parts"), Some(tr!("settings-skip-non-music-parts-desc")), |ui| {
            if toggle(ui, &mut app.sponsorblock, tr!("settings-skip-non-music-parts")).changed() {
                app.request_segments();
            }
        });
    });
}

/// Settings › Downloads.
fn settings_downloads(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-downloads"), None, Some(tr!("settings-downloads-note")), |ui| {
        let folder = crate::downloads::folder().display().to_string();
        setting_row(ui, tr!("settings-download-folder"), Some(&folder), |ui| {
            if pill(ui, tr!("settings-change"), None, false).clicked() {
                crate::downloads::pick_folder(ui.ctx());
            }
            ui.add_space(6.0);
            if pill(ui, tr!("settings-open"), Some(icon::FOLDER_OPEN), false).clicked() {
                crate::downloads::open_folder();
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-download-liked"), Some(tr!("settings-download-liked-desc")), |ui| {
            let mut on = app.download_liked;
            if toggle(ui, &mut on, tr!("settings-download-liked")).changed() {
                app.keep_downloaded(super::lists::LIKED_MUSIC, on);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-keep-downloaded-playlists"), Some(tr!("settings-keep-downloaded-playlists-desc")), |ui| {
            toggle(ui, &mut app.keep_downloaded_playlists, tr!("settings-keep-downloaded-playlists"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-kept-cleanup"), Some(tr!("settings-kept-cleanup-desc")), |ui| {
            let mut on = crate::downloads::cleanup();
            if toggle(ui, &mut on, tr!("settings-kept-cleanup")).changed() {
                crate::downloads::set_cleanup(on);
                // Off: what kept playlists downloaded is the listener's from now on.
                app.relist_kept();
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-folder-per-list"), Some(tr!("settings-folder-per-list-desc")), |ui| {
            let mut on = crate::downloads::per_list();
            if toggle(ui, &mut on, tr!("settings-folder-per-list")).changed() {
                crate::downloads::set_per_list(on);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-folder-per-artist"), Some(tr!("settings-folder-per-artist-desc")), |ui| {
            // Only albums in a folder of their own have one to put in an artist's.
            ui.add_enabled_ui(crate::downloads::per_list(), |ui| {
                let mut on = crate::downloads::per_artist();
                if toggle(ui, &mut on, tr!("settings-folder-per-artist")).changed() {
                    crate::downloads::set_per_artist(on);
                }
            });
        });
        divider(ui);
        use crate::downloads::FileLyrics;
        let label = |m: FileLyrics| match m {
            FileLyrics::Synced => tr!("settings-file-lyrics-synced"),
            FileLyrics::Plain => tr!("settings-file-lyrics-plain"),
            FileLyrics::Off => tr!("settings-file-lyrics-off"),
        };
        let mut pick = None;
        setting_row(ui, tr!("settings-file-lyrics"), Some(tr!("settings-file-lyrics-desc")), |ui| {
            let now = crate::downloads::file_lyrics();
            let btn = dropdown_button(ui, label(now), 160.0, tr!("settings-file-lyrics"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 160.0);
                for m in FileLyrics::ALL {
                    if option_row(ui, label(m), m == now).clicked() {
                        pick = Some(m);
                        ui.close();
                    }
                }
            });
        });
        if let Some(m) = pick {
            crate::downloads::set_file_lyrics(m);
        }
        divider(ui);
        use crate::downloads::FileFormat;
        let label = |f: FileFormat| match f {
            FileFormat::Aac => tr!("settings-file-format-aac"),
            FileFormat::Opus => tr!("settings-file-format-opus"),
            FileFormat::Mp3 => tr!("settings-file-format-mp3"),
        };
        let now = crate::downloads::format();
        // MP3 isn't YouTube's own: what that costs is said once it's picked.
        let desc = if now == FileFormat::Mp3 { tr!("settings-file-format-mp3-desc") } else { tr!("settings-file-format-desc") };
        setting_row(ui, tr!("settings-file-format"), Some(desc), |ui| {
            let btn = dropdown_button(ui, label(now), 160.0, tr!("settings-file-format"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 160.0);
                for f in FileFormat::ALL {
                    if option_row(ui, label(f), f == now).clicked() {
                        crate::downloads::set_format(f);
                        ui.close();
                    }
                }
            });
        });
        if now == FileFormat::Opus {
            divider(ui);
            let label = |only: bool| if only { tr!("settings-no-opus-skip") } else { tr!("settings-no-opus-aac") };
            let only = crate::downloads::opus_only();
            setting_row(ui, tr!("settings-no-opus"), Some(tr!("settings-no-opus-desc")), |ui| {
                let btn = dropdown_button(ui, label(only), 160.0, tr!("settings-no-opus"));
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 160.0);
                    for o in [false, true] {
                        if option_row(ui, label(o), o == only).clicked() {
                            crate::downloads::set_opus_only(o);
                            ui.close();
                        }
                    }
                });
            });
        }
    });
}

/// Settings › Storage: how much room the cache takes, and clearing it.
fn settings_storage(app: &mut App, ui: &mut Ui) {
    if let Some(freed) = app.storage.take_freed() {
        app.toast(tr!("settings-cache-cleared", size = crate::cache::size_text(freed)));
    }
    let now = ui.input(|i| i.time);
    let size = app.storage.size(ui.ctx(), app.backend.data_dir(), now);
    let clearing = app.storage.clearing();
    settings_section(ui, tr!("settings-storage"), None, None, |ui| {
        let desc = match size {
            _ if clearing => tr!("settings-clearing").to_owned(),
            Some(n) => crate::cache::size_text(n),
            None => tr!("settings-measuring").to_owned(),
        };
        setting_row(ui, tr!("settings-cache"), Some(&desc), |ui| {
            if pill(ui, tr!("settings-clear-cache"), None, false).clicked() && !clearing {
                app.dialog = Some(super::Dialog::ConfirmClearCache);
            }
        });
        divider(ui);
        let label = tr!("settings-audio-cache");
        setting_row(ui, label, Some(tr!("settings-audio-cache-desc")), |ui| {
            if toggle(ui, &mut app.audio_cache, label).changed() {
                app.apply_audio_cache();
            }
        });
        divider(ui);
        let gb = |g: u32| tr!("settings-size-gb", size = g.to_string());
        let used = match app.storage.audio_size() {
            _ if clearing => tr!("settings-clearing").to_owned(),
            Some(n) => tr!("settings-audio-cache-used", used = crate::cache::size_text(n), limit = gb(app.audio_cache_gb)),
            None => tr!("settings-measuring").to_owned(),
        };
        ui.add_enabled_ui(app.audio_cache, |ui| {
            setting_row(ui, tr!("settings-audio-cache-limit"), Some(&used), |ui| {
                let btn = dropdown_button(ui, &gb(app.audio_cache_gb), 120.0, tr!("settings-audio-cache-limit"));
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 120.0);
                    for g in crate::audio_cache::CAPS_GB {
                        if option_row(ui, &gb(g), g == app.audio_cache_gb).clicked() {
                            app.audio_cache_gb = g;
                            app.apply_audio_cache();
                            ui.close();
                        }
                    }
                });
            });
        });
    });
}

/// Settings › Lyrics: the better-lyrics extension's options.
fn settings_lyrics(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-lyrics"), None, None, |ui| {
        setting_row(ui, tr!("settings-romanization"), Some(tr!("settings-romanization-desc")), |ui| {
            toggle(ui, &mut app.show_roman, tr!("settings-romanization"));
        });
        if app.show_roman {
            divider(ui);
            setting_row(ui, tr!("settings-roman-only"), Some(tr!("settings-roman-only-desc")), |ui| {
                toggle(ui, &mut app.roman_only, tr!("settings-roman-only"));
            });
        }
        divider(ui);
        setting_row(ui, tr!("settings-translation"), Some(tr!("settings-translation-desc")), |ui| {
            toggle(ui, &mut app.show_trans, tr!("settings-translation"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-translate-into"), None, |ui| {
            let current = crate::i18n::lyrics_name(&app.lyric_prefs.target);
            if let Some(Some(code)) = language_picker(ui, &current, tr!("settings-translate-into"), Some(&app.lyric_prefs.target), None, |lang| lang.lyrics) {
                app.lyric_prefs.target = code.to_owned();
            }
        });
        divider(ui);
        let label = tr!("settings-skip-translation");
        setting_row(ui, label, Some(tr!("settings-skip-translation-desc")), |ui| {
            translation_exceptions(ui, label, &mut app.lyric_prefs);
        });
        divider(ui);
        // Another theme's lyrics (Spicy's, Apple Music's, …) under this theme's pages.
        setting_row(ui, tr!("settings-lyrics-look"), Some(tr!("settings-lyrics-look-desc")), |ui| {
            let theme_default = tr!("settings-theme-default");
            let now = app.lyric_prefs.look.as_deref().map_or(theme_default, |id| crate::preset::get(id).name.as_str());
            let btn = dropdown_button(ui, now, 210.0, tr!("settings-lyrics-look"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 260.0);
                dropdown_list(ui, 320.0, |ui| {
                    let looks = std::iter::once(None).chain(crate::preset::all().iter().map(Some));
                    for p in looks {
                        let id = p.map(|p| p.id.clone());
                        let checked = id == app.lyric_prefs.look;
                        let row = option_row(ui, p.map_or(theme_default, |p| p.name.as_str()), checked);
                        if checked && btn.clicked() {
                            row.scroll_to_me(Some(egui::Align::Center));
                        }
                        if row.clicked() {
                            app.lyric_prefs.look = id;
                            ui.close();
                        }
                    }
                });
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-text-size"), Some(tr!("settings-text-size-desc")), |ui| {
            percent_stepper(ui, &mut app.lyric_prefs.text_scale, super::lyric_prefs::TEXT_SCALE, tr!("settings-larger"), tr!("settings-smaller"));
        });
        divider(ui);
        use crate::preset::Weight;
        let weight_name = |w: Option<Weight>| match w {
            None => tr!("settings-theme-default"),
            Some(Weight::Light) => tr!("settings-weight-light"),
            Some(Weight::Regular) => tr!("settings-weight-regular"),
            Some(Weight::Medium) => tr!("settings-weight-medium"),
            Some(Weight::Semibold) => tr!("settings-weight-semibold"),
            Some(Weight::Bold) => tr!("settings-weight-bold"),
            Some(Weight::ExtraBold) => tr!("settings-weight-extra-bold"),
        };
        setting_row(ui, tr!("settings-line-weight"), Some(tr!("settings-line-weight-desc")), |ui| {
            let now = app.lyric_prefs.weight;
            let btn = dropdown_button(ui, weight_name(now), 160.0, tr!("settings-line-weight"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 160.0);
                for w in std::iter::once(None).chain(Weight::ALL.map(Some)) {
                    if option_row(ui, weight_name(w), w == now).clicked() {
                        app.lyric_prefs.weight = w;
                        ui.close();
                    }
                }
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-lyrics-font"), Some(tr!("settings-lyrics-font-desc")), |ui| {
            if let Some(name) = font_picker(ui, &theme::lyric_font_choice(), tr!("settings-lyrics-font"), tr!("settings-lyrics-font-app"), false) {
                theme::set_lyric_font_choice(&name);
                // Applied again next frame, which loads an installed font.
                app.chrome_applied = Some(String::new());
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-translation-size"), Some(tr!("settings-translation-size-desc")), |ui| {
            percent_stepper(ui, &mut app.lyric_prefs.deco_scale, super::lyric_prefs::DECO_SCALE, tr!("settings-larger"), tr!("settings-smaller"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-quick-line-changes"), Some(tr!("settings-quick-line-changes-desc")), |ui| {
            toggle(ui, &mut app.quick_lyric_scroll, tr!("settings-quick-line-changes"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-lyrics-full-frame-rate"), Some(tr!("settings-lyrics-full-frame-rate-desc")), |ui| {
            toggle(ui, &mut app.lyrics_full_rate, tr!("settings-lyrics-full-frame-rate"));
        });
    });
    settings_section(ui, tr!("settings-lyrics-timing"), None, None, |ui| {
        // Offsets: seconds taken off the lyrics clock, as the extension's dock sets them.
        for (i, (title, desc, which)) in [
            (tr!("settings-timing-offset"), tr!("settings-timing-offset-desc"), 0),
            (tr!("settings-word-synced-trim"), tr!("settings-word-synced-trim-desc"), 1),
            (tr!("settings-line-synced-trim"), tr!("settings-line-synced-trim-desc"), 2),
        ]
        .into_iter()
        .enumerate()
        {
            if i > 0 {
                divider(ui);
            }
            setting_row(ui, title, Some(desc), |ui| {
                let v = match which {
                    0 => &mut app.lyric_prefs.global_offset,
                    1 => &mut app.lyric_prefs.word_trim,
                    _ => &mut app.lyric_prefs.line_trim,
                };
                if ui.add(egui::Button::new("+").min_size(vec2(28.0, 26.0))).on_hover_text(tr!("settings-later")).clicked() {
                    *v = ((*v + 0.1) * 10.0).round() / 10.0;
                }
                ui.label(egui::RichText::new(format!("{:+.1} s", *v).replace("+0.0", "0.0")).font(theme::semibold(13.0)));
                if ui.add(egui::Button::new("−").min_size(vec2(28.0, 26.0))).on_hover_text(tr!("settings-earlier")).clicked() {
                    *v = ((*v - 0.1) * 10.0).round() / 10.0;
                }
            });
        }
    });
    settings_section(ui, tr!("settings-lyrics-sources"), None, None, |ui| {
        // Source order: the first enabled source with lyrics for a song is shown; the
        // lyrics toolbar can pick another for that song.
        let names = app.lyric_prefs.order.iter().map(|(p, _)| p.name()).collect::<Vec<_>>().join(" ");
        if !filter_show(ui, &format!("{} {names}", tr!("settings-lyrics-sources-note"))) {
            return;
        }
        ui.add_space(12.0);
        widgets::note(ui, tr!("settings-lyrics-sources-note"), theme::regular(12.5), theme::text_dim());
        ui.add_space(8.0);
        let n = app.lyric_prefs.order.len();
        let mut swap: Option<(usize, usize)> = None;
        let mut changed = false;
        let mut netease_enabled = false;
        for (i, entry) in app.lyric_prefs.order.iter_mut().enumerate() {
            let (p, on) = *entry;
            let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), 34.0), Sense::hover());
            let mut row = ui.new_child(egui::UiBuilder::new().max_rect(rect).layout(egui::Layout::left_to_right(egui::Align::Center)));
            let mut enabled = on;
            let toggle = toggle(&mut row, &mut enabled, p.name());
            let toggle = if p.is_netease() {
                toggle.on_hover_text(tr!("settings-netease-source-desc"))
            } else {
                toggle
            };
            if toggle.changed() {
                entry.1 = enabled;
                changed = true;
                netease_enabled |= p.is_netease() && enabled;
            }
            row.add_space(10.0);
            let kind = match p.sync() {
                crate::lyrics::SyncKind::Syllable => "syllable",
                crate::lyrics::SyncKind::Word => "word",
                crate::lyrics::SyncKind::Line => "line",
                crate::lyrics::SyncKind::Unsynced => "plain",
            };
            row.label(egui::RichText::new(p.name()).font(theme::semibold(13.5)).color(if on { theme::text() } else { theme::text_dim() }));
            row.label(egui::RichText::new(kind).font(theme::regular(12.0)).color(theme::text_dim()));
            row.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if ui.add_enabled(i + 1 < n, egui::Button::new("↓").min_size(vec2(28.0, 24.0))).on_hover_text(tr!("settings-lower")).clicked() {
                    swap = Some((i, i + 1));
                }
                if ui.add_enabled(i > 0, egui::Button::new("↑").min_size(vec2(28.0, 24.0))).on_hover_text(tr!("settings-higher")).clicked() {
                    swap = Some((i, i - 1));
                }
            });
        }
        if let Some((a, b)) = swap {
            app.lyric_prefs.order.swap(a, b);
            changed = true;
        }
        // Downloaded files' lyrics follow the new order the next time each song plays.
        if changed {
            app.lyric_prefs.share();
        }
        if netease_enabled && let Some(track) = app.playing_as().or_else(|| app.current()).cloned() {
            app.ask_lyrics_now(track);
        }
        ui.add_space(6.0);
    });
}

/// A setting that's a multiple of the theme's own value: + and − by `step` within
/// `min..=max`, shown as a percentage (100%: the theme's).
fn percent_stepper(ui: &mut Ui, v: &mut f32, (min, max, step): (f32, f32, f32), more: &str, less: &str) {
    // In hundredths, so steps land on exact values and 100% is exactly the theme's.
    let snap = |x: f32| (x * 100.0).round() / 100.0;
    if ui.add_enabled(*v < max - 0.001, egui::Button::new("+").min_size(vec2(28.0, 26.0))).on_hover_text(more).clicked() {
        *v = snap(*v + step).min(max);
    }
    ui.label(egui::RichText::new(format!("{:.0}%", *v * 100.0)).font(theme::semibold(13.0)));
    if ui.add_enabled(*v > min + 0.001, egui::Button::new("−").min_size(vec2(28.0, 26.0))).on_hover_text(less).clicked() {
        *v = snap(*v - step).max(min);
    }
}

/// Animation speed: [`percent_stepper`]'s steps, and one more past the fastest, Off (#446).
fn anim_speed_stepper(ui: &mut Ui, v: &mut f32) {
    let (min, max, step) = theme::ANIM_SPEED_RANGE;
    let snap = |x: f32| (x * 100.0).round() / 100.0;
    if ui.add_enabled(*v < theme::ANIM_OFF, egui::Button::new("+").min_size(vec2(28.0, 26.0))).on_hover_text(tr!("settings-faster")).clicked() {
        *v = if *v >= max - 0.001 { theme::ANIM_OFF } else { snap(*v + step).min(max) };
    }
    // After the click: + at 400% shows Off at once.
    let off = *v >= theme::ANIM_OFF;
    let shown = if off { tr!("ui-off").to_owned() } else { format!("{:.0}%", *v * 100.0) };
    ui.label(egui::RichText::new(shown).font(theme::semibold(13.0)));
    if ui.add_enabled(*v > min + 0.001, egui::Button::new("−").min_size(vec2(28.0, 26.0))).on_hover_text(tr!("settings-slower")).clicked() {
        *v = if off { max } else { snap(*v - step).max(min) };
    }
}

/// Settings › Themes: light or dark, the accent colour, and the themes to pick from.
fn settings_themes(app: &mut App, ui: &mut Ui) {
    let was_theme = app.theme_id.clone();
    settings_section(ui, tr!("settings-colours"), None, None, |ui| {
        let desc = if cfg!(windows) {
            tr!("settings-mode-desc-windows")
        } else {
            tr!("settings-mode-desc")
        };
        let mut pick = None;
        setting_row(ui, tr!("settings-mode"), Some(desc), |ui| {
            let btn = dropdown_button(ui, app.appearance.label(), 160.0, tr!("settings-mode"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 160.0);
                for a in theme::Appearance::ALL {
                    if option_row(ui, a.label(), a == app.appearance).clicked() {
                        pick = Some(a);
                        ui.close();
                    }
                }
            });
        });
        if let Some(a) = pick {
            app.appearance = a;
        }
        divider(ui);
        {
            use super::AccentSource;
            // System is offered where there's a system accent to follow (Windows).
            let has_system = theme::system_accent().is_some();
            let desc = if app.accent_source == AccentSource::File {
                tr!("settings-accent-desc-file").to_owned()
            } else if has_system {
                tr!("settings-accent-desc-windows").to_owned()
            } else {
                tr!("settings-accent-desc").to_owned()
            };
            setting_row(ui, tr!("settings-accent-colour"), Some(&desc), |ui| {
                let btn = dropdown_button(ui, app.accent_source.label(), 120.0, tr!("settings-accent-colour"));
                let mut pick = None;
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 120.0);
                    let current = app.accent_source;
                    // Custom starts from the colour showing now (before light pages deepen
                    // it, or it would be deepened twice).
                    let options = [AccentSource::Theme, AccentSource::System, AccentSource::File, AccentSource::Custom(app.base_accent())];
                    for o in options.into_iter().filter(|o| has_system || *o != AccentSource::System) {
                        let selected = std::mem::discriminant(&o) == std::mem::discriminant(&current);
                        if option_row(ui, o.label(), selected).clicked() {
                            pick = (!selected).then_some(o);
                            ui.close();
                        }
                    }
                });
                // Picking the file opens it, with a starter one written if there's none yet.
                let mut edit = pick == Some(AccentSource::File);
                if let Some(p) = pick {
                    if p == AccentSource::File
                        && let Err(e) = theme::ensure_theme_file(&app.theme_file(), app.base_accent())
                    {
                        log::warn!("theme file: couldn't write {}: {e}", app.theme_file().display());
                    }
                    app.accent_source = p;
                }
                if app.accent_source == AccentSource::File {
                    ui.add_space(8.0);
                    edit |= pill(ui, tr!("settings-edit-file"), None, false).clicked();
                }
                if edit {
                    let file = app.theme_file();
                    if let Err(e) = theme::ensure_theme_file(&file, app.base_accent()) {
                        log::warn!("theme file: couldn't write {}: {e}", file.display());
                    }
                    theme::open_in_editor(&file);
                }
                if let AccentSource::Custom(c) = &mut app.accent_source {
                    ui.add_space(8.0);
                    super::colorpick::button(ui, c, tr!("settings-custom-accent-colour"));
                }
            });
        }
        divider(ui);
        setting_row(ui, tr!("settings-accent-coloured-controls"), Some(tr!("settings-accent-coloured-controls-desc")), |ui| {
            toggle(ui, &mut app.accent_controls, tr!("settings-accent-coloured-controls"));
        });
    });

    // The installed ones first: they're the ones that were asked for.
    installed_themes(app, ui);
    let current = crate::preset::get(&app.theme_id).name.clone();
    // Not a card of rows, so it's narrowed here: to the themes that match.
    let shown: Vec<&crate::preset::Preset> = FILTER.with_borrow_mut(|f| {
        f.section = tr!("settings-themes").to_owned();
        crate::preset::all().iter().filter(|p| f.words.is_empty() || theme_match(&f.words, &f.section, &format!("{} {} {}", p.name, p.creators.join(" "), p.blurb))).collect()
    });
    if !shown.is_empty() {
        FILTER.with_borrow_mut(|f| f.total += shown.len());
        section_label(ui, tr!("settings-themes"), settings_value(Some(&current)).as_deref());
        if !filtering() {
            widgets::note(ui, tr!("settings-themes-note"), theme::regular(13.0), theme::text_dim());
            ui.add_space(12.0);
        }
        themes(app, ui, &shown);
    }
    community_themes(app, ui);
    if was_theme != app.theme_id {
        // The blur is baked into the art when it arrives: the same song needs it again.
        app.art_key = None;
        app.request_art();
    }
}

/// Settings › Appearance: the background, the window and the type.
fn settings_appearance(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-appearance"), None, None, |ui| {
        setting_row(ui, tr!("settings-always-show-seek-knob"), Some(tr!("settings-always-show-seek-knob-desc")), |ui| {
            toggle(ui, &mut app.seek_knob_always, tr!("settings-always-show-seek-knob"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-centered-search-bar"), Some(tr!("settings-centered-search-bar-desc")), |ui| {
            toggle(ui, &mut app.centered_search_bar, tr!("settings-centered-search-bar"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-artist-column"), Some(tr!("settings-artist-column-desc")), |ui| {
            toggle(ui, &mut app.artist_column, tr!("settings-artist-column"));
        });
        if crate::backdrop::supported() {
            divider(ui);
            settings_backdrop(app, ui);
        }
        divider(ui);
        setting_row(ui, tr!("settings-animated-background"), Some(tr!("settings-animated-background-desc")), |ui| {
            toggle(ui, &mut app.anim_bg, tr!("settings-animated-background"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-background-speed"), Some(tr!("settings-background-speed-desc")), |ui| {
            percent_stepper(ui, &mut app.bg_speed, super::shell::BG_SPEED, tr!("settings-faster"), tr!("settings-slower"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-background-brightness"), Some(tr!("settings-background-brightness-desc")), |ui| {
            percent_stepper(ui, &mut app.bg_brightness, super::shell::BG_BRIGHTNESS, tr!("settings-brighter"), tr!("settings-darker"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-flat-background"), Some(tr!("settings-flat-background-desc")), |ui| {
            toggle(ui, &mut app.flat_bg, tr!("settings-flat-background"));
            // Next to the toggle. Only a pick is kept, so the theme's colour follows light and dark.
            if app.flat_bg {
                ui.add_space(8.0);
                let was = super::shell::base_color(app);
                let mut c = was;
                super::colorpick::button(ui, &mut c, tr!("settings-flat-background-colour"));
                if c != was {
                    app.flat_color = Some(c);
                }
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-frosted-glass"), Some(tr!("settings-frosted-glass-desc")), |ui| {
            toggle(ui, &mut app.glass_on, tr!("settings-frosted-glass"));
        });
        // Where the app draws the title bar itself: Windows, and Linux where it's asked to.
        if super::titlebar::custom() {
            divider(ui);
            setting_row(ui, tr!("settings-classic-title-bar"), Some(tr!("settings-classic-title-bar-desc")), |ui| {
                toggle(ui, &mut app.classic_titlebar, tr!("settings-classic-title-bar"));
            });
        }
        divider(ui);
        setting_row(ui, tr!("settings-keep-mini-in-np"), Some(tr!("settings-keep-mini-in-np-desc")), |ui| {
            toggle(ui, &mut app.keep_mini_in_np, tr!("settings-keep-mini-in-np"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-pulse-with-the-music"), Some(tr!("settings-pulse-with-the-music-desc")), |ui| {
            toggle(ui, &mut app.reactive_bg, tr!("settings-pulse-with-the-music"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-visualizer"), Some(tr!("settings-visualizer-desc")), |ui| {
            if toggle(ui, &mut app.visualizer, tr!("settings-visualizer")).changed() {
                app.audio.set_spectrum(app.visualizer);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-dim-bright-covers"), Some(tr!("settings-dim-bright-covers-desc")), |ui| {
            toggle(ui, &mut app.dim_bright, tr!("settings-dim-bright-covers"));
        });
        divider(ui);
        setting_row(ui, tr!("settings-font"), Some(tr!("settings-font-desc")), |ui| {
            if let Some(name) = font_picker(ui, &theme::font_choice(), tr!("settings-font"), tr!("settings-themes-font"), true) {
                theme::set_font_choice(&name);
                // Applied again next frame. Not None: that's the first frame, which adds a texture loader.
                app.chrome_applied = Some(String::new());
            }
        });
        divider(ui);
        settings_zoom(ui);
        divider(ui);
        setting_row(ui, tr!("settings-animation-speed"), Some(tr!("settings-animation-speed-desc")), |ui| {
            anim_speed_stepper(ui, &mut app.anim_speed);
        });
        divider(ui);
        setting_row(ui, tr!("settings-smooth-scrolling"), Some(tr!("settings-smooth-scrolling-desc")), |ui| {
            toggle(ui, &mut app.smooth_scroll, tr!("settings-smooth-scrolling"));
        });
        if cfg!(target_os = "macos") {
            divider(ui);
            setting_row(ui, tr!("settings-rubber-band-scrolling"), Some(tr!("settings-rubber-band-scrolling-desc")), |ui| {
                toggle(ui, &mut app.rubber_band, tr!("settings-rubber-band-scrolling"));
            });
        }
    });
}

/// Settings › Appearance › Zoom: the size of everything, as Ctrl + plus / minus sets it.
fn settings_zoom(ui: &mut Ui) {
    const STEPS: [f32; 9] = [0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0];
    let pct = |z: f32| format!("{}%", (z * 100.0).round() as i32);
    let zoom = ui.ctx().zoom_factor();
    let mut pick = None;
    setting_row(ui, tr!("settings-zoom"), Some(tr!("settings-zoom-desc")), |ui| {
        let btn = dropdown_button(ui, &pct(zoom), 120.0, tr!("settings-zoom"));
        widgets::menu_popup(&btn).show(|ui| {
            widgets::menu_body(ui, 120.0);
            for z in STEPS {
                if option_row(ui, &pct(z), (z - zoom).abs() < 0.005).clicked() {
                    pick = Some(z);
                    ui.close();
                }
            }
        });
    });
    if let Some(z) = pick {
        ui.ctx().set_zoom_factor(z);
    }
}

/// Settings › General › Language: the app's own text. It changes from the next start.
fn settings_language(app: &mut App, ui: &mut Ui) {
    use crate::i18n;
    let system = tr!("settings-language-system", language = i18n::name(i18n::resolve(None)));
    settings_section(ui, tr!("settings-language"), None, None, |ui| {
        setting_row(ui, tr!("settings-language"), Some(tr!("settings-language-desc")), |ui| {
            let current = app.language.as_deref().map_or_else(|| system.clone(), i18n::name);
            if let Some(pick) = language_picker(ui, &current, tr!("settings-language"), app.language.as_deref(), Some(&system), |lang| lang.locale) {
                app.language = pick.map(str::to_owned);
            }
        });
    });
}

struct LyricsLanguage {
    code: &'static str,
    name: String,
    folded: String,
}

impl LyricsLanguage {
    fn new(code: &'static str, name: String) -> Self {
        Self { code, folded: super::find::fold(&name), name }
    }

    fn matches(&self, filter: &str) -> bool {
        self.code.starts_with(filter) || self.folded.contains(filter)
    }
}

/// Keep the menu open for several picks. The interface language changes only on restart.
fn translation_exceptions(ui: &mut Ui, label: &str, prefs: &mut super::lyric_prefs::Prefs) {
    static LANGUAGES: std::sync::OnceLock<Vec<LyricsLanguage>> = std::sync::OnceLock::new();
    let languages = LANGUAGES.get_or_init(|| {
        let mut names: Vec<_> = super::lyric_prefs::source_languages().map(|(code, key)| {
            // The song info picker distinguishes regions, but these choices cover all of them.
            let name = crate::i18n::content_language_name(key);
            LyricsLanguage::new(code, name.split(['(', '（']).next().unwrap_or(&name).trim().to_owned())
        }).collect();
        names.sort_by_cached_key(|lang| lang.name.to_lowercase());
        names
    });
    let selected = &mut prefs.skip_translation;
    let names = languages.iter().filter(|lang| selected.contains(lang.code)).map(|lang| lang.name.as_str()).collect::<Vec<_>>().join(", ");
    let button = dropdown_button(ui, if names.is_empty() { crate::tr!("ui-none") } else { &names }, 210.0, label);
    widgets::menu_popup(&button).close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside).show(|ui| {
        widgets::menu_body(ui, 260.0);
        let id = button.id.with("language-filter");
        let mut query = ui.data_mut(|d| d.get_temp::<String>(id)).unwrap_or_default();
        if button.clicked() {
            query.clear();
        }
        let hint = crate::tr!("settings-search");
        let search = ui.add(egui::TextEdit::singleline(&mut query)
            .hint_text(hint)
            .margin(egui::Margin::symmetric(10, 7))
            .desired_width(ui.available_width())).accessible_name(hint);
        if button.clicked() {
            search.request_focus();
        }
        let filter = super::find::fold(query.trim());
        dropdown_list(ui, 280.0, |ui| {
            // Otherwise a short result list can flip the popup below the button as you type.
            ui.set_min_height(280.0);
            let mut found = false;
            for lang in languages {
                if !lang.matches(&filter) {
                    continue;
                }
                found = true;
                if option_row(ui, &lang.name, selected.contains(lang.code)).clicked() {
                    if !selected.remove(lang.code) {
                        selected.insert(lang.code);
                    }
                    query.clear();
                    search.request_focus();
                }
            }
            if !found {
                ui.label(crate::tr!("nav-no-results"));
            }
        });
        ui.data_mut(|d| d.insert_temp(id, query));
    });
}

/// Both settings use identical language rows. Interface language also offers the system default.
fn language_picker(
    ui: &mut Ui,
    current: &str,
    label: &str,
    selected: Option<&str>,
    system: Option<&str>,
    code: impl Fn(&crate::i18n::Language) -> &'static str,
) -> Option<Option<&'static str>> {
    let button = dropdown_button(ui, current, 210.0, label);
    let mut pick = None;
    widgets::menu_popup(&button).show(|ui| {
        widgets::menu_body(ui, 260.0);
        dropdown_list(ui, 320.0, |ui| {
            if let Some(system) = system
                && option_row(ui, system, selected.is_none()).clicked()
            {
                pick = Some(None);
                ui.close();
            }
            for language in crate::i18n::LANGUAGES {
                let code = code(language);
                let checked = selected == Some(code);
                let row = option_row(ui, &crate::i18n::name(language.locale), checked);
                if checked && button.clicked() {
                    row.scroll_to_me(Some(egui::Align::Center));
                }
                if row.clicked() {
                    pick = Some(Some(code));
                    ui.close();
                }
            }
        });
    });
    pick
}

/// Settings › General › Song info: the language and country YouTube Music answers in,
/// for titles, names and shelves. Applies at once.
fn settings_song_info(app: &mut App, ui: &mut Ui) {
    use crate::locale::{self, COUNTRIES, LANGUAGES};
    let mut pick = app.locale;
    settings_section(ui, tr!("settings-song-info"), None, None, |ui| {
        setting_row(ui, tr!("settings-song-info-language"), Some(tr!("settings-song-info-language-desc")), |ui| {
            let current = locale::language(pick.hl).map_or_else(|| pick.hl.to_owned(), locale::language_label);
            let btn = dropdown_button(ui, &current, 210.0, tr!("settings-song-info-language"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 260.0);
                dropdown_list(ui, 320.0, |ui| {
                    for l in LANGUAGES {
                        if option_row(ui, &locale::language_label(l), l.0 == pick.hl).clicked() {
                            pick.hl = l.0;
                            ui.close();
                        }
                    }
                });
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-song-info-country"), Some(tr!("settings-song-info-country-desc")), |ui| {
            let current = crate::i18n::country_name(pick.gl);
            let btn = dropdown_button(ui, &current, 210.0, tr!("settings-song-info-country"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 260.0);
                dropdown_list(ui, 320.0, |ui| {
                    for c in COUNTRIES {
                        if option_row(ui, &crate::i18n::country_name(c.0), c.0 == pick.gl).clicked() {
                            pick.gl = c.0;
                            ui.close();
                        }
                    }
                });
            });
        });
    });
    if pick != app.locale {
        app.locale = pick;
        app.set_locale();
    }
}

/// Settings › General › Sharing: whether Copy link and Share hand out youtube.com links
/// rather than music.youtube.com ones. Applies at once.
fn settings_sharing(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-sharing"), None, None, |ui| {
        setting_row(ui, tr!("settings-youtube-links"), Some(tr!("settings-youtube-links-desc")), |ui| {
            toggle(ui, &mut app.youtube_links, tr!("settings-youtube-links"));
        });
    });
}

/// Settings › General › Home: the sections hidden from Home (each one's ⋮ › Hide this
/// section), each with a button that brings it back.
fn settings_home(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-hidden-home"), None, None, |ui| {
        if app.hidden_home.is_empty() {
            // As tall as a setting row, the line centered in it like a row's text.
            let text = tr!("settings-hidden-home-none");
            if !filter_show(ui, text) {
                return;
            }
            let w = ui.available_width();
            let base = widgets::ui_base();
            let g = widgets::galley_based(ui, text, theme::regular(13.0), theme::text_dim(), w, base);
            let (rect, _) = ui.allocate_exact_size(vec2(w, (g.size().y + 26.0).max(58.0)), Sense::hover());
            let x = if base.is_some() { rect.right() - g.size().x } else { rect.left() };
            ui.painter().galley(pos2(x, rect.center().y - g.size().y / 2.0), g, theme::text_dim());
            return;
        }
        let mut show = None;
        for (i, t) in app.hidden_home.iter().enumerate() {
            if i > 0 {
                divider(ui);
            }
            setting_row(ui, home_label(t), None, |ui| {
                if widgets::pill(ui, tr!("settings-hidden-home-show"), None, false).clicked() {
                    show = Some(i);
                }
            });
        }
        if let Some(i) = show {
            app.hidden_home.remove(i);
        }
    });
}

/// Settings › Window.
fn settings_window(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-window"), None, None, |ui| {
        setting_row(ui, tr!("settings-open-on"), Some(tr!("settings-open-on-desc")), |ui| {
            let current = super::start_page_label(&app.start_page);
            let btn = dropdown_button(ui, &current, 200.0, tr!("settings-open-on"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 200.0);
                for (_, page) in super::START_PAGES {
                    // Podcasts is a Library tab only with Settings › Playback › Show podcasts on.
                    if page == Page::Library(LibTab::Podcasts) && !app.show_podcasts && app.start_page != page {
                        continue;
                    }
                    if option_row(ui, &super::start_page_label(&page), page == app.start_page).clicked() {
                        app.start_page = page;
                        ui.close();
                    }
                }
            });
        });
        divider(ui);
        // Linux tray icons only open their menu on click.
        let how = if cfg!(target_os = "linux") {
            tr!("settings-close-to-tray-desc-linux")
        } else {
            tr!("settings-close-to-tray-desc")
        };
        setting_row(ui, tr!("settings-close-to-tray"), Some(how), |ui| {
            toggle(ui, &mut app.close_to_tray, tr!("settings-close-to-tray"));
        });
        if let Some(e) = &app.tray_error {
            ui.label(RichText::new(e).font(theme::regular(12.5)).color(theme::RED));
            ui.add_space(8.0);
        }
        // Linux tray icons can't tell a click from a menu request.
        if app.close_to_tray && !cfg!(target_os = "linux") {
            divider(ui);
            setting_row(ui, tr!("settings-tray-click-plays"), Some(tr!("settings-tray-click-plays-desc")), |ui| {
                toggle(ui, &mut app.tray_click_plays, tr!("settings-tray-click-plays"));
            });
        }
        if crate::autostart::supported() {
            use crate::autostart::Start;
            divider(ui);
            let label = |s: Start| match s {
                Start::Off => tr!("settings-autostart-off"),
                Start::Window => tr!("settings-autostart-window"),
                Start::Minimized => tr!("settings-autostart-minimized"),
                Start::Tray => tr!("settings-autostart-tray"),
            };
            setting_row(ui, tr!("settings-autostart"), Some(tr!("settings-autostart-desc")), |ui| {
                let btn = dropdown_button(ui, label(app.autostart), 200.0, tr!("settings-autostart"));
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 200.0);
                    for s in Start::ALL {
                        if option_row(ui, label(s), s == app.autostart).clicked() {
                            app.set_autostart(s);
                            ui.close();
                        }
                    }
                });
            });
            if let Some(e) = &app.autostart_error {
                ui.label(RichText::new(e).font(theme::regular(12.5)).color(theme::RED));
                ui.add_space(8.0);
            }
        }
        if crate::notify::SUPPORTED {
            divider(ui);
            let ok = crate::notify::available();
            let desc = if ok {
                tr!("settings-song-notifications-desc")
            } else {
                tr!("settings-song-notifications-unavailable")
            };
            ui.add_enabled_ui(ok, |ui| {
                setting_row(ui, tr!("settings-song-notifications"), Some(desc), |ui| {
                    toggle(ui, &mut app.song_notifications, tr!("settings-song-notifications"));
                });
            });
        }
        divider(ui);
        setting_row(ui, tr!("settings-media-controls"), Some(tr!("settings-media-controls-desc")), |ui| {
            if toggle(ui, &mut app.media_controls, tr!("settings-media-controls")).changed()
                && let Some(m) = &mut app.media
            {
                m.set_enabled(app.media_controls);
            }
        });
        divider(ui);
        setting_row(ui, tr!("settings-collapse-sidebar"), Some(tr!("settings-collapse-sidebar-desc")), |ui| {
            // What shows: a theme that starts as a rail turns the setting around.
            let mut collapsed = super::shell::is_rail(app);
            if toggle(ui, &mut collapsed, tr!("settings-collapse-sidebar")).changed() {
                app.sidebar_collapsed = !app.sidebar_collapsed;
            }
        });
    });
}

/// Settings › Advanced: how the window's drawn, which takes a restart.
fn settings_advanced(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-advanced"), None, None, |ui| {
        if cfg!(target_os = "linux") {
            use super::titlebar::Choice;
            let dir = app.backend.data_dir().to_owned();
            let saved = Choice::load(&dir);
            setting_row(ui, tr!("settings-title-bar"), Some(tr!("settings-title-bar-desc")), |ui| {
                let btn = dropdown_button(ui, saved.label(), 120.0, tr!("settings-title-bar"));
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 120.0);
                    for c in Choice::ALL {
                        if option_row(ui, c.label(), c == saved).clicked() {
                            if let Err(e) = c.save(&dir) {
                                log::warn!("title bar: couldn't save the setting: {e}");
                            }
                            ui.close();
                        }
                    }
                });
            });
            divider(ui);
        }
        let api = crate::renderer::api_name();
        let title = tr!("settings-draw-with", api = api);
        let desc = tr!("extra-renderer-desc", api = api);
        setting_row(ui, &title, Some(&desc), |ui| {
            if toggle(ui, &mut app.wgpu_renderer, &title).changed() {
                use crate::renderer::Renderer;
                let r = if app.wgpu_renderer { Renderer::Wgpu } else { Renderer::OpenGl };
                if let Err(e) = crate::renderer::save(app.backend.data_dir(), r) {
                    log::warn!("renderer: couldn't save the setting: {e}");
                }
            }
        });
        if cfg!(windows) {
            divider(ui);
            let title = tr!("settings-disable-rtss");
            let desc = tr!("settings-disable-rtss-desc");
            setting_row(ui, title, Some(desc), |ui| {
                if toggle(ui, &mut app.disable_rtss, title).changed()
                    && let Err(e) = crate::rtss::save(app.backend.data_dir(), app.disable_rtss)
                {
                    log::warn!("rtss: couldn't save the setting: {e}");
                }
            });
        }
        divider(ui);
        setting_row(ui, tr!("settings-settings-file"), Some(tr!("settings-settings-file-desc")), |ui| {
            if pill(ui, tr!("settings-import-settings"), None, false).clicked() {
                app.pick_settings_import(ui.ctx());
            }
            if pill(ui, tr!("settings-export-settings"), None, false).clicked() {
                app.pick_settings_export(ui.ctx());
            }
        });
    });
}

/// Settings › Mini player.
fn settings_mini(app: &mut App, ui: &mut Ui) {
    use super::mini;
    let dir = app.backend.data_dir().to_owned();
    let opengl = crate::renderer::active() == crate::renderer::Renderer::OpenGl;
    let desc = if opengl {
        tr!("settings-pill-mini-player-desc")
    } else {
        tr!("settings-pill-mini-player-desc-needs-opengl")
    };
    settings_section(ui, tr!("settings-mini-player"), None, None, |ui| {
        setting_row(ui, tr!("settings-auto-mini-player"), Some(tr!("settings-auto-mini-player-desc")), |ui| {
            toggle(ui, &mut app.auto_mini_on_focus_loss, tr!("settings-auto-mini-player"));
        });
        divider(ui);
        ui.add_enabled_ui(opengl, |ui| {
            setting_row(ui, tr!("settings-pill-mini-player"), Some(desc), |ui| {
                let mut on = opengl && mini::pill_saved(&dir);
                if toggle(ui, &mut on, tr!("settings-pill-mini-player")).changed()
                    && let Err(e) = mini::save_pill(&dir, on)
                {
                    log::warn!("mini player: couldn't save the style: {e}");
                }
            });
            divider(ui);
            setting_row(ui, tr!("settings-mini-autohide"), Some(tr!("settings-mini-autohide-desc")), |ui| {
                toggle(ui, &mut app.mini.lyrics_autohide, tr!("settings-mini-autohide"));
            });
            divider(ui);
            setting_row(ui, tr!("settings-mini-pill-extended"), Some(tr!("settings-mini-pill-extended-desc")), |ui| {
                toggle(ui, &mut app.mini.pill_extended, tr!("settings-mini-pill-extended"));
            });
            // The cover fills the card, which only Windows has.
            if mini::CARD {
                divider(ui);
                setting_row(ui, tr!("settings-mini-cover-bg"), Some(tr!("settings-mini-cover-bg-desc")), |ui| {
                    toggle(ui, &mut app.mini.cover_bg, tr!("settings-mini-cover-bg"));
                });
                if app.mini.cover_bg {
                    divider(ui);
                    setting_row_wide(ui, tr!("settings-mini-cover-blur"), None, SLIDER_W, |ui| {
                        step_slider(ui, &mut app.mini.cover_blur, (0.0, 10.0, 1.0), Some(0.0), |v| format!("{}", v.round() as u32), tr!("settings-mini-cover-blur"));
                    });
                    divider(ui);
                    setting_row_wide(ui, tr!("settings-mini-cover-opacity"), None, SLIDER_W, |ui| {
                        // Fills from the left like a level; a double-click still goes to 100%.
                        step_slider_home(ui, &mut app.mini.cover_opacity, (0.0, 100.0, 1.0), Some(0.0), Some(100.0), |v| format!("{}%", v.round() as u32), tr!("settings-mini-cover-opacity"));
                    });
                }
            }
            divider(ui);
            setting_row_wide(ui, tr!("settings-mini-pill-opacity"), Some(tr!("settings-mini-pill-opacity-desc")), SLIDER_W, |ui| {
                step_slider_home(ui, &mut app.mini.pill_opacity, (10.0, 100.0, 1.0), Some(10.0), Some(100.0), |v| format!("{}%", v.round() as u32), tr!("settings-mini-pill-opacity"));
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-keep-on-top"), Some(tr!("settings-keep-on-top-desc")), |ui| {
            let mut on = app.mini.pinned;
            if toggle(ui, &mut on, tr!("settings-keep-on-top")).changed() {
                app.mini.set_pinned(ui.ctx(), on);
            }
        });
        #[cfg(any(target_os = "macos", windows))]
        ui.add_enabled_ui(app.mini.pinned, |ui| {
            divider(ui);
            setting_row(ui, tr!("settings-mini-all-spaces"), Some(tr!("settings-mini-all-spaces-desc")), |ui| {
                toggle(ui, &mut app.mini.all_spaces, tr!("settings-mini-all-spaces"));
            });
        });
        divider(ui);
        setting_row(ui, tr!("settings-mini-swipe"), Some(tr!("settings-mini-swipe-desc")), |ui| {
            toggle(ui, &mut app.mini.swipe_to_corner, tr!("settings-mini-swipe"));
        });
        // winit can't keep a Wayland window above others; an X11 one (XWayland) can.
        if crate::wayland_session() {
            divider(ui);
            setting_row(ui, tr!("settings-keep-on-top-wayland"), Some(tr!("settings-keep-on-top-wayland-desc")), |ui| {
                toggle(ui, &mut app.mini_x11, tr!("settings-keep-on-top-wayland"));
            });
        }
    });
}

/// Settings › Appearance › Window material: Windows 11's Mica, Mica Alt or Acrylic.
fn settings_backdrop(app: &mut App, ui: &mut Ui) {
    use crate::backdrop::{self, Backdrop};
    let saved = backdrop::load(app.backend.data_dir());
    let opengl = crate::renderer::active() == crate::renderer::Renderer::OpenGl;
    let desc = if opengl { tr!("settings-window-material-desc") } else { tr!("settings-window-material-desc-needs-opengl") };
    let mut pick = None;
    ui.add_enabled_ui(opengl, |ui| {
        setting_row(ui, tr!("settings-window-material"), Some(desc), |ui| {
            let btn = dropdown_button(ui, saved.label(), 160.0, tr!("settings-window-material"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 160.0);
                for b in Backdrop::ALL {
                    if option_row(ui, b.label(), b == saved).clicked() {
                        pick = Some(b);
                        ui.close();
                    }
                }
            });
        });
    });
    if let Some(b) = pick
        && let Err(e) = backdrop::save(app.backend.data_dir(), b)
    {
        log::warn!("backdrop: couldn't save the setting: {e}");
    }
}

/// Settings › App icon.
fn settings_app_icon(app: &mut App, ui: &mut Ui) {
    // Linux desktops take the icon from the app's menu entry.
    let (what, more) = if cfg!(target_os = "linux") {
        (tr!("settings-app-icon-note-linux"), "")
    } else {
        (tr!("settings-app-icon-note"), tr!("settings-app-icon-note-taskbar"))
    };
    let stuck = if crate::appicon::desktop_shortcut_stuck() { format!(" {}", tr!("settings-app-icon-note-desktop")) } else { String::new() };
    let note = if more.is_empty() { format!("{what}{stuck}") } else { format!("{what} {more}{stuck}") };
    let current_name = crate::appicon::get(app.app_icon).name();
    settings_section(ui, tr!("settings-app-icon"), Some(&current_name), Some(&note), |ui| {
        if filter_show(ui, what) {
            ui.add_space(14.0);
            app_icons(app, ui);
            ui.add_space(14.0);
        }
        divider(ui);
        setting_row(ui, tr!("settings-preview"), Some(tr!("settings-preview-desc")), |ui| {
            icon_preview(ui, crate::appicon::get(app.app_icon));
        });
    });
}

/// Settings › Connections, above Discord's sections (`presence::settings`).
fn settings_connections(app: &mut App, ui: &mut Ui) {
    let mut remote_enabled = app.remote_enabled;
    settings_section(ui, tr!("settings-connections"), None, None, |ui| {
        setting_row(ui, tr!("settings-stream-deck"), Some(tr!("settings-stream-deck-desc")), |ui| {
            toggle(ui, &mut remote_enabled, tr!("settings-stream-deck"));
        });
        divider(ui);
        let busy = app.lastfm_busy.load(Ordering::Relaxed);
        let available = crate::lastfm::available();
        let desc = match &app.lastfm_user {
            Some(name) => tr!("settings-lastfm-connected", name = name.as_str()),
            None if !available => tr!("settings-lastfm-unavailable").to_owned(),
            None if busy => tr!("settings-lastfm-allow").to_owned(),
            None => tr!("settings-lastfm-desc").to_owned(),
        };
        let (mut connect, mut disconnect) = (false, false);
        setting_row(ui, "Last.fm", Some(&desc), |ui| {
            if app.lastfm_user.is_some() {
                disconnect = pill(ui, tr!("settings-disconnect"), None, false).clicked();
            } else if busy {
                widgets::loader(ui);
            } else if available {
                connect = pill(ui, tr!("settings-connect"), None, false).clicked();
            }
        });
        if connect {
            app.lastfm_sign_in();
        }
        if disconnect {
            app.lastfm_sign_out();
        }
        divider(ui);
        let busy = app.listenbrainz_busy.load(Ordering::Relaxed);
        let desc = match (&app.listenbrainz_user, crate::listenbrainz::server_host()) {
            (Some(name), Some(server)) => tr!("settings-listenbrainz-connected-server", name = name.as_str(), server = server),
            (Some(name), None) => tr!("settings-listenbrainz-connected", name = name.as_str()),
            (None, _) => tr!("settings-listenbrainz-desc").to_owned(),
        };
        let (mut connect, mut disconnect) = (false, false);
        let typed = !app.listenbrainz_token.trim().is_empty();
        setting_row(ui, "ListenBrainz", Some(&desc), |ui| {
            if app.listenbrainz_user.is_some() {
                disconnect = pill(ui, tr!("settings-disconnect"), None, false).clicked();
            } else if busy {
                widgets::loader(ui);
            } else {
                connect = pill(ui, tr!("settings-connect"), None, typed).clicked() && typed;
            }
        });
        // Shown with its row in a search.
        if app.listenbrainz_user.is_none() && filter_hit(&format!("ListenBrainz {desc}")) {
            let resp = super::text_field(ui, tr!("settings-user-token"), &mut app.listenbrainz_token, false, tr!("settings-listenbrainz-token-hint"));
            connect |= typed && !busy && resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter));
            ui.horizontal(|ui| {
                ui.hyperlink_to(widgets::ui_text(tr!("settings-listenbrainz-token-link"), theme::regular(12.5), if theme::light() { Color32::from_rgb(0, 102, 204) } else { Color32::from_rgb(62, 166, 255) }), "https://listenbrainz.org/settings/");
            });

            ui.add_space(12.0);
            let resp = super::text_field(ui, tr!("settings-listenbrainz-server"), &mut app.listenbrainz_server, false, tr!("settings-listenbrainz-server-hint"));
            connect |= typed && !busy && resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter));
            ui.add_space(12.0);
        }
        if connect {
            app.listenbrainz_connect();
        }
        if disconnect {
            app.listenbrainz_sign_out();
        }
    });
    app.remote_enabled = remote_enabled;
}

/// Settings › Updates.
fn settings_updates(app: &mut App, ui: &mut Ui) {
    let state = app.updater.as_ref().map(|u| u.state());
    let installed = super::updatable();
    let (mut check, mut restart, mut channel) = (false, false, None);
    settings_section(ui, tr!("settings-updates"), None, None, |ui| {
        use crate::update::State;
        let status = if !installed {
            tr!("settings-updates-dev-build").to_owned()
        } else {
            match &state {
                Some(State::Checking) => tr!("settings-checking-for-updates").to_owned(),
                Some(State::UpToDate) => tr!("settings-up-to-date", version = crate::update::current_version()),
                Some(State::Downloading { version, percent }) => tr!("settings-update-downloading", version = version.as_str(), percent = *percent),
                Some(State::Ready { version, .. }) => tr!("settings-update-ready", version = version.as_str()),
                Some(State::Available { version, .. }) => tr!("settings-update-available", version = version.as_str(), step = crate::update::package_step()),
                Some(State::RateLimited { until }) => {
                    let secs = until.saturating_duration_since(std::time::Instant::now()).as_secs();
                    tr!("settings-update-rate-limited", minutes = secs.div_ceil(60).max(1))
                }
                Some(State::Failed(e)) => tr!("settings-update-failed", error = e.to_string()),
                _ => tr!("settings-version", version = crate::update::current_version()),
            }
        };
        let auto_desc = if crate::update::packaged() {
            tr!("settings-automatic-updates-desc-packaged")
        } else {
            tr!("settings-automatic-updates-desc")
        };
        setting_row(ui, tr!("settings-automatic-updates"), Some(auto_desc), |ui| {
            ui.add_enabled_ui(installed, |ui| toggle(ui, &mut app.auto_update, tr!("settings-automatic-updates")));
        });
        divider(ui);
        // A Flatpak gets whichever version Flatpak gives it: there's no channel to pick.
        if !crate::update::flatpak() {
            let desc = tr!("extra-channel-release-desc");
            setting_row(ui, tr!("settings-update-channel"), Some(desc), |ui| {
                ui.add_enabled_ui(installed, |ui| {
                    let btn = dropdown_button(ui, if app.update_nightly { tr!("settings-nightly") } else { tr!("settings-stable") }, 140.0, tr!("settings-update-channel"));
                    widgets::menu_popup(&btn).show(|ui| {
                        widgets::menu_body(ui, 140.0);
                        for (label, nightly) in [(tr!("settings-stable"), false), (tr!("settings-nightly"), true)] {
                            if option_row(ui, label, nightly == app.update_nightly).clicked() {
                                channel = Some(nightly);
                                ui.close();
                            }
                        }
                    });
                });
            });
            divider(ui);
        }
        setting_row(ui, tr!("settings-status"), Some(&status), |ui| {
            if !installed {
                return;
            }
            match &state {
                Some(State::Ready { .. }) => restart = pill(ui, tr!("settings-restart-to-update"), Some(icon::SPARKLES), true).clicked(),
                // A Flatpak has nothing to download: Flatpak updates it.
                Some(State::Available { url, .. }) if !crate::update::flatpak() => {
                    if pill(ui, tr!("settings-download"), Some(icon::SPARKLES), true).clicked() {
                        ui.ctx().open_url(egui::OpenUrl::new_tab(url));
                    }
                }
                Some(State::Checking | State::Downloading { .. }) => {
                    widgets::loader(ui);
                }
                _ => check = pill(ui, tr!("settings-check-now"), None, false).clicked(),
            }
        });
        // The other kind of Linux install, still there beside this one.
        if let Some((kind, cmd)) = crate::update::other_copy() {
            divider(ui);
            setting_row(ui, tr!("settings-another-copy"), Some(&tr!("settings-another-copy-desc", kind = kind.to_string(), cmd = cmd.to_string())), |_| {});
        }
        // Release notes for the version that's ready, else the one running.
        let (notes_v, ready) = match &state {
            Some(State::Ready { version, .. } | State::Available { version, .. }) => (version.clone(), true),
            _ => (crate::update::current_version(), false),
        };
        if let Some(md) = app.updater.as_ref().and_then(|u| u.notes(&notes_v)).filter(|_| !filtering()) {
            divider(ui);
            let id = egui::Id::unique(("whats-new-open", &notes_v));
            let mut open = ui.data(|d| d.get_temp(id)).unwrap_or(ready);
            ui.add_space(12.0);
            let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 26.0), Sense::click());
            let resp = widgets::named(resp, tr!("settings-whats-new")).on_hover_cursor(egui::CursorIcon::PointingHand);
            widgets::icon_at(ui, pos2(rect.left() + 8.0, rect.center().y), if open { icon::CHEVRON_DOWN } else { icon::CHEVRON_RIGHT }, 16.0, theme::text());
            ui.painter().text(pos2(rect.left() + 24.0, rect.center().y), Align2::LEFT_CENTER, tr!("settings-whats-new-in", version = notes_v.to_string()), theme::semibold(14.0), theme::text());
            if resp.clicked() {
                open = !open;
                ui.data_mut(|d| d.insert_temp(id, open));
            }
            if open {
                ui.add_space(8.0);
                ui.horizontal(|ui| {
                    ui.add_space(24.0);
                    ui.vertical(|ui| {
                        crate::ui::notes::show(ui, &crate::ui::notes::parse(&md), 13.5);
                        ui.add_space(6.0);
                        crate::ui::notes::github_link(ui);
                    });
                });
            }
            ui.add_space(12.0);
        }
    });
    if let Some(nightly) = channel {
        app.set_update_nightly(nightly);
    }
    if check && let Some(u) = &app.updater {
        u.check();
    }
    if restart {
        app.restart_to_update(ui.ctx());
    }
}

/// The fixed in-window shortcuts, below the editable ones.
fn settings_shortcuts(ui: &mut Ui) {
    settings_section(ui, tr!("settings-other-keyboard-shortcuts"), None, None, |ui| {
        let keys: &[(&str, &[&str])] = &[
            (tr!("settings-play-pause"), &[tr!("settings-space")]),
            (tr!("settings-next-previous-song"), &[tr!("settings-ctrl"), "→ / ←"]),
            (tr!("settings-next-previous-song"), &[tr!("settings-shift"), "N / P"]),
            (tr!("settings-volume-up-down"), &[tr!("settings-ctrl"), "↑ / ↓"]),
            (tr!("settings-shortcut-seek"), &["← / →"]),
            (tr!("settings-shortcut-jump"), &["0 – 9"]),
            (tr!("settings-shortcut-like"), &["+"]),
            (tr!("settings-shortcut-command-palette"), &[tr!("settings-ctrl"), "K"]),
            (tr!("settings-search"), &[tr!("settings-ctrl"), "F"]),
            (tr!("settings-shortcut-find-in-list"), &[tr!("settings-ctrl"), tr!("settings-shift"), "F"]),
            (tr!("settings-shortcut-now-playing"), &["N"]),
            (tr!("settings-lyrics-and-now-playing"), &["L"]),
            (tr!("settings-shortcut-queue"), &["Q"]),
            (tr!("settings-shortcut-full-screen"), &["F / F11"]),
            (tr!("settings-shortcut-video-fill"), &["Z"]),
            (tr!("settings-mini-player-on-off"), &[tr!("settings-ctrl"), "M"]),
            (tr!("settings-back-forward"), &[tr!("settings-alt"), "← / →"]),
            (tr!("settings-shortcut-back-forward-mouse"), &[tr!("settings-side-buttons")]),
            (tr!("settings-refresh-the-page"), &[tr!("settings-f5-ctrl-r")]),
            (tr!("settings-zoom-in-out"), &[tr!("settings-ctrl"), "+ / −"]),
            (tr!("settings-shortcut-zoom-reset"), &[tr!("settings-ctrl"), "0"]),
            (tr!("settings-shortcut-leave"), &[tr!("settings-esc")]),
            (tr!("settings-shortcut-undo"), &[tr!("settings-ctrl"), "Z"]),
            (tr!("settings-shortcut-quit"), &[tr!("settings-ctrl"), "Q"]),
        ];
        for (i, (what, combo)) in keys.iter().enumerate() {
            if !filter_show(ui, &format!("{what} {}", combo.join(" "))) {
                continue;
            }
            if i > 0 {
                divider(ui);
            }
            let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), 44.0), Sense::hover());
            ui.painter().text(pos2(rect.left(), rect.center().y), Align2::LEFT_CENTER, *what, theme::regular(14.0), theme::text());
            let mut x = rect.right();
            for (j, k) in combo.iter().enumerate().rev() {
                x = keycap(ui, pos2(x, rect.center().y), k) - 6.0;
                if j > 0 {
                    let plus = ui.painter().text(pos2(x, rect.center().y), Align2::RIGHT_CENTER, "+", theme::regular(13.0), theme::text_dim());
                    x = plus.left() - 6.0;
                }
            }
        }
    });
}

/// Settings › About.
fn settings_about(app: &mut App, ui: &mut Ui) {
    settings_section(ui, tr!("settings-about"), None, None, |ui| {
        // Text can't be selected in the app: the version for a bug report is copied
        // with the button, or a double-click on the row.
        // The bare version, as the bug report's "ytm-rs version" field wants it.
        let version = crate::update::build_version();
        // The row only senses hover, so it's no extra Tab stop: the pill is the one for
        // the keyboard and screen readers.
        let (mut copy, mut on_pill) = (false, false);
        let row = setting_row_response(ui, &format!("Kotone {version}"), Some(tr!("settings-about-tagline")), 210.0, |ui| {
            let p = pill(ui, tr!("settings-copy"), Some(icon::COPY), false);
            (copy, on_pill) = (p.clicked(), p.contains_pointer());
        });
        let twice = row.filter(|r| r.contains_pointer() && !on_pill).is_some_and(|r| {
            r.on_hover_text(tr!("settings-copy-version-tip"));
            let (click, double, now) = ui.input(|i| {
                let p = &i.pointer;
                (p.primary_clicked(), p.button_double_clicked(egui::PointerButton::Primary), i.time)
            });
            let delay = ui.ctx().options(|o| o.input_options.max_double_click_delay);
            // Both clicks have to land on the row: a first click that closed a popup over it doesn't count.
            let id = egui::Id::unique("about-version-click");
            let last = ui.data_mut(|d| {
                let last = d.get_temp::<f64>(id);
                if click {
                    d.insert_temp(id, now);
                }
                last
            });
            click && double && last.is_some_and(|t| now - t <= delay)
        });
        if copy || twice {
            ui.ctx().copy_text(version);
            app.toast(tr!("settings-version-copied"));
        }
        divider(ui);
        setting_row(ui, tr!("settings-log-files"), Some(tr!("settings-log-files-desc")), |ui| {
            if pill(ui, tr!("settings-open"), Some(icon::FOLDER_OPEN), false).clicked() {
                crate::downloads::open_dir(&crate::data_dir());
            }
        });
        for (title, desc) in [
            (tr!("settings-about-license"), tr!("settings-about-license-credit")),
            (tr!("settings-lyrics"), tr!("settings-about-lyrics-sources")),
            (tr!("settings-themes"), tr!("settings-about-themes-credit")),
            (tr!("settings-background"), tr!("settings-about-background-credit")),
            (tr!("settings-fonts-and-icons"), tr!("settings-about-fonts-credit")),
        ] {
            divider(ui);
            setting_row(ui, title, Some(desc), |_| {});
        }
    });
}

/// The last thing on the page: the app icon, its name and its download count.
fn settings_sign_off(app: &mut App, ui: &mut Ui) {
    let downloads = app.updater.as_ref().and_then(|u| u.downloads());
    let text = match downloads {
        // The number for the language to pick its plural by; shown with its separators.
        Some(n) => tr!("settings-downloads-and-counting", count = n, shown = thousands(n)),
        None => tr!("settings-counting-downloads").to_owned(),
    };
    ui.add_space(40.0);
    let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), 96.0), Sense::hover());
    icon_at(ui, crate::appicon::get(app.app_icon), Rect::from_center_size(pos2(rect.center().x, rect.top() + 22.0), vec2(44.0, 44.0)));
    ui.painter().text(pos2(rect.center().x, rect.top() + 58.0), Align2::CENTER_CENTER, "Kotone", theme::bold(17.0), theme::text());
    ui.painter().text(pos2(rect.center().x, rect.top() + 82.0), Align2::CENTER_CENTER, text, theme::regular(13.0), theme::text_dim());
}

/// Settings › Network: the stream fallback, proxy, and connection test.
fn network(app: &mut App, ui: &mut Ui) {
    use crate::proxy::{self, Setting};
    const HIGHLIGHT_SECS: f64 = 3.0;
    let label = tr!("settings-backup-stream");
    setting_row(ui, label, Some(tr!("settings-backup-stream-desc")), |ui| {
        let response = toggle(ui, &mut app.backup_stream, label);
        let now = ui.input(|input| input.time);
        if std::mem::take(&mut app.reveal_backup_setting) {
            response.scroll_to_me(Some(egui::Align::Center));
            response.request_focus();
            app.backup_setting_highlight_until = now + HIGHLIGHT_SECS;
        }
        let remaining = app.backup_setting_highlight_until - now;
        if remaining > 0.0 {
            let elapsed = (HIGHLIGHT_SECS - remaining) as f32;
            let pulse = 0.5 + 0.5 * (elapsed * std::f32::consts::TAU).cos();
            let fade = (remaining / theme::secs(0.25)).min(1.0) as f32;
            let color = theme::with_alpha(app.accent_color(), (0.2 + 0.8 * pulse) * fade);
            let stroke = egui::Stroke::new(2.0, color);
            ui.painter().rect_stroke(response.rect.expand(4.0), response.rect.height() / 2.0 + 4.0, stroke, egui::StrokeKind::Outside);
            ui.ctx().request_repaint();
        }
        if response.changed() {
            app.backend.set_backup_stream(app.backup_stream);
        }
    });
    divider(ui);
    let same = |a: &Setting, b: &Setting| std::mem::discriminant(a) == std::mem::discriminant(b);
    let mut pick = None;
    setting_row(ui, tr!("settings-proxy"), Some(tr!("settings-proxy-desc")), |ui| {
        let btn = dropdown_button(ui, app.proxy_mode.label(), 220.0, tr!("settings-proxy"));
        widgets::menu_popup(&btn).show(|ui| {
            widgets::menu_body(ui, 220.0);
            for s in [Setting::System, Setting::Off, Setting::Custom(String::new())] {
                if option_row(ui, s.label(), same(&s, &app.proxy_mode)).clicked() {
                    pick = Some(s);
                    ui.close();
                }
            }
        });
    });
    if let Some(s) = pick {
        app.proxy_error = None;
        *app.proxy_test.lock().unwrap() = None;
        app.proxy_mode = s.clone();
        // System and Off take effect as picked; a custom address once it's saved.
        if !matches!(s, Setting::Custom(_)) {
            match proxy::save(app.backend.data_dir(), &s) {
                Ok(()) => app.proxy_saved = s,
                Err(e) => app.proxy_error = Some(format!("{e:#}")),
            }
        }
    }
    match &app.proxy_mode {
        Setting::System => {
            divider(ui);
            // Read from the registry: every couple of seconds, not every frame.
            let now = ui.input(|i| i.time);
            let id = egui::Id::unique("windows-proxy-desc");
            let cached = ui.data(|d| d.get_temp::<(f64, String)>(id)).filter(|(at, _)| now - at < 2.0);
            let desc = match cached {
                Some((_, desc)) => desc,
                None => {
                    let desc = match (proxy::system(), cfg!(windows)) {
                        (Some(p), true) => tr!("settings-proxy-windows-uses", proxy = proxy::redact(&p)),
                        (None, true) => tr!("settings-proxy-windows-none").to_owned(),
                        (Some(p), false) => tr!("settings-proxy-environment-sets", proxy = proxy::redact(&p)),
                        (None, false) => tr!("settings-proxy-environment-none").to_owned(),
                    };
                    ui.data_mut(|d| d.insert_temp(id, (now, desc.clone())));
                    desc
                }
            };
            setting_row(ui, if cfg!(windows) { tr!("settings-windows-proxy") } else { tr!("settings-system-proxy") }, Some(&desc), |_| {});
        }
        Setting::Custom(_) if !filter_hit(tr!("settings-proxy-address")) => {}
        Setting::Custom(_) => {
            divider(ui);
            ui.add_space(12.0);
            super::text_field(ui, tr!("settings-address"), &mut app.proxy_url, false, "http://127.0.0.1:8080 or socks5://user:pass@host:1080");
            ui.add_space(10.0);
            let custom = Setting::Custom(app.proxy_url.trim().to_owned());
            let saved = app.proxy_saved == custom;
            let mut save = false;
            ui.horizontal(|ui| {
                save = pill(ui, if saved { tr!("settings-saved") } else { tr!("settings-save") }, None, !saved).clicked() && !saved;
                ui.add_space(8.0);
                let note = if cfg!(windows) { tr!("settings-proxy-password-note") } else { tr!("settings-proxy-password-note-system") };
                widgets::note(ui, note, theme::regular(12.5), theme::text_dim());
            });
            if save {
                match proxy::save(app.backend.data_dir(), &custom) {
                    Ok(()) => {
                        app.proxy_saved = custom;
                        app.proxy_error = None;
                    }
                    Err(e) => app.proxy_error = Some(format!("{e:#}")),
                }
            }
            ui.add_space(12.0);
        }
        Setting::Off => {}
    }
    if let Some(e) = &app.proxy_error {
        ui.label(RichText::new(e).font(theme::regular(12.5)).color(theme::RED));
        ui.add_space(8.0);
    }
    divider(ui);
    let result = app.proxy_test.lock().unwrap().clone();
    let desc = match &result {
        Some(Some((_, msg))) => msg.clone(),
        Some(None) => tr!("settings-checking").to_owned(),
        None => tr!("settings-proxy-test-desc").to_owned(),
    };
    setting_row(ui, tr!("settings-test-connection"), Some(&desc), |ui| {
        if matches!(result, Some(None)) {
            widgets::loader(ui);
        } else if pill(ui, tr!("settings-test"), None, false).clicked() {
            let s = match &app.proxy_mode {
                Setting::Custom(_) => Setting::Custom(app.proxy_url.trim().to_owned()),
                other => other.clone(),
            };
            let (slot, b) = (app.proxy_test.clone(), app.backend.clone());
            *slot.lock().unwrap() = Some(None);
            app.backend.spawn(async move {
                let out = match proxy::test(&s).await {
                    Ok(t) => (true, tr!("settings-test-working", ms = t.as_millis() as u64)),
                    Err(e) => (false, tr!("settings-test-failed", error = format!("{e:#}"))),
                };
                *slot.lock().unwrap() = Some(Some(out));
                b.wake();
            });
        }
    });
}

/// The icon picker: grouped by Kotone's 5 icon design styles, 7 color tiles across.
fn app_icons(app: &mut App, ui: &mut Ui) {
    let gap = 10.0;
    let avail = ui.available_width();
    let cols = if avail + gap >= 7.0 * (74.0 + gap) { 7.0 } else if avail + gap >= 4.0 * (74.0 + gap) { 4.0 } else { 2.0 };
    let w = ((avail + gap) / cols - gap).floor();
    let mut picked = None;
    for (idx, style) in crate::appicon::Style::ALL.iter().enumerate() {
        if idx > 0 {
            ui.add_space(16.0);
        }
        ui.label(egui::RichText::new(style.label()).font(theme::semibold(14.0)).color(theme::text()));
        ui.add_space(2.0);
        ui.label(egui::RichText::new(style.desc()).font(theme::regular(12.0)).color(theme::text_dim()));
        ui.add_space(8.0);
        ui.scope(|ui| {
            ui.spacing_mut().item_spacing = vec2(gap, gap);
            ui.horizontal_wrapped(|ui| {
                for v in crate::appicon::ALL.iter().filter(|v| v.style == *style) {
                    if app_icon_tile(ui, v, w, app.app_icon == v.id, app.accent_color()).clicked() {
                        picked = Some(v.id);
                    }
                }
            });
        });
    }
    if let Some(id) = picked {
        app.set_app_icon(ui.ctx(), id);
    }
}

fn app_icon_tile(ui: &mut Ui, v: &crate::appicon::Variant, w: f32, selected: bool, accent: Color32) -> egui::Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(w, 96.0), Sense::click());
    let full_name = v.name();
    let resp = named(resp, &tr!("settings-app-icon-named", name = full_name.as_str())).on_hover_cursor(egui::CursorIcon::PointingHand);
    if !ui.is_rect_visible(rect) {
        return resp;
    }
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.15);
    let s = theme::anim_bool(ui.ctx(), resp.id.with("s"), selected, 0.2);
    let painter = ui.painter();
    painter.rect_filled(rect, theme::corner(12.0), theme::glass(0.03 + 0.04 * h).lerp_to_gamma(theme::with_alpha(accent, 0.14), s));
    let ring = theme::glass(0.06).lerp_to_gamma(accent, s);
    painter.rect_stroke(rect, theme::corner(12.0), egui::Stroke::new(2.0, ring), egui::StrokeKind::Inside);
    icon_at(ui, v, Rect::from_center_size(pos2(rect.center().x, rect.top() + 38.0), Vec2::splat(48.0)));
    let color_label = v.color_name();
    let font = theme::semibold(if w >= 86.0 { 12.0 } else { 11.0 });
    let label = widgets::galley(ui, color_label, font.clone(), theme::text(), w - 6.0);
    widgets::text_at(ui, pos2(rect.center().x - label.size().x / 2.0, rect.top() + 70.0), color_label, font, theme::text(), w - 6.0);
    resp
}

/// The chosen icon on a dark taskbar, as a running app (24 px) and in the tray (16 px).
fn icon_preview(ui: &mut Ui, v: &crate::appicon::Variant) {
    let (rect, _) = ui.allocate_exact_size(vec2(236.0, 48.0), Sense::hover());
    let rect = Rect::from_min_size(pos2(ui.max_rect().right() - 236.0, rect.top()), rect.size());
    let painter = ui.painter();
    painter.rect(rect, 10.0, Color32::from_rgb(28, 28, 28), egui::Stroke::new(1.0, Color32::from_white_alpha(18)), egui::StrokeKind::Inside);
    let mut x = rect.left() + 12.0;
    for c in [Color32::from_rgb(58, 123, 213), Color32::from_rgb(242, 179, 61)] {
        painter.rect_filled(Rect::from_center_size(pos2(x + 18.0, rect.center().y), Vec2::splat(20.0)), 4.0, c);
        x += 42.0;
    }
    let app = Rect::from_center_size(pos2(x + 20.0, rect.center().y), Vec2::splat(40.0));
    painter.rect_filled(app, theme::corner(6.0), Color32::from_white_alpha(18));
    icon_at(ui, v, Rect::from_center_size(app.center() - vec2(0.0, 3.0), Vec2::splat(24.0)));
    painter.rect_filled(Rect::from_center_size(pos2(app.center().x, app.bottom() - 5.0), vec2(14.0, 3.0)), 2.0, Color32::from_rgb(108, 180, 255));
    x = app.right() + 10.0;
    painter.vline(x, Rect::from_center_size(rect.center(), vec2(1.0, 24.0)).y_range(), egui::Stroke::new(1.0, Color32::from_white_alpha(30)));
    icon_at(ui, v, Rect::from_center_size(pos2(x + 20.0, rect.center().y), Vec2::splat(16.0)));
    painter.text(pos2(x + 38.0, rect.center().y), Align2::LEFT_CENTER, "9:41 PM", theme::regular(12.0), Color32::from_gray(230));
}

/// Paint `v` into `rect`, from the ICO entry that fits its size in physical pixels.
fn icon_at(ui: &Ui, v: &crate::appicon::Variant, rect: Rect) {
    let px = (rect.width() * ui.ctx().pixels_per_point()).ceil() as u32;
    // A texture per entry, not per size asked for: zooming mostly lands on the same entry.
    let w = v.entry_width(px);
    let key = egui::Id::unique(("app-icon", v.id, w));
    let tex = ui.ctx().data_mut(|d| d.get_temp::<egui::TextureHandle>(key)).or_else(|| {
        let img = v.pixels(px)?;
        let image = egui::ColorImage::from_rgba_unmultiplied([img.width() as usize, img.height() as usize], &img);
        let tex = ui.ctx().load_texture(format!("app-icon-{}-{w}", v.id), image, egui::TextureOptions::LINEAR);
        ui.ctx().data_mut(|d| d.insert_temp(key, tex.clone()));
        Some(tex)
    });
    if let Some(tex) = tex {
        ui.painter().image(tex.id(), rect, Rect::from_min_max(pos2(0.0, 0.0), pos2(1.0, 1.0)), Color32::WHITE);
    }
}

/// A font setting: its default, a bundled face, or one installed on this PC.
/// Returns the new choice ("" for `default`, the font it falls back to). `latin_only`
/// leaves out installed fonts without Latin letters.
fn font_picker(ui: &mut Ui, current: &str, label: &str, default: &str, latin_only: bool) -> Option<String> {
    let btn = dropdown_button(ui, if current.is_empty() { default } else { current }, 220.0, label);
    let just_opened = btn.clicked();
    let mut picked = None;
    widgets::menu_popup(&btn).show(|ui| {
        widgets::menu_body(ui, 220.0);
        dropdown_list(ui, 360.0, |ui| {
            let mut row = |ui: &mut Ui, label: &str, value: &str| {
                let on = current.eq_ignore_ascii_case(value);
                let r = option_row(ui, label, on);
                if on && just_opened {
                    r.scroll_to_me(Some(egui::Align::Center));
                }
                if r.clicked() {
                    picked = Some(value.to_owned());
                    ui.close();
                }
            };
            row(ui, default, "");
            for name in theme::BUNDLED_FONTS {
                row(ui, name, name);
            }
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.add_space(12.0);
                widgets::note(ui, tr!("settings-installed-on-this-pc"), theme::semibold(12.0), theme::text_faint());
            });
            ui.add_space(4.0);
            let ctx = ui.ctx().clone();
            match theme::installed_fonts(move || ctx.request_repaint()) {
                Some(fonts) => {
                    for f in fonts.iter().filter(|f| f.latin || !latin_only) {
                        row(ui, &f.name, &f.name);
                    }
                }
                None => {
                    ui.horizontal(|ui| {
                        ui.add_space(12.0);
                        widgets::note(ui, tr!("settings-looking-for-fonts"), theme::regular(13.0), theme::text_dim());
                    });
                }
            }
        });
    });
    picked.filter(|p| *p != current)
}

/// The output device that follows the system's choice. On Linux that's ALSA's default,
/// which plays through PipeWire or PulseAudio where they run.
fn system_default() -> &'static str {
    if cfg!(windows) { tr!("settings-windows-default") } else { tr!("settings-system-default") }
}

/// Where the music plays, by name: the sound card's or the speakers', saying so if
/// they're not there. Speakers are found in the background, so this is read afresh.
pub(super) fn destination_label(app: &App) -> String {
    use crate::destination::{self, Destination};
    match &app.destination {
        Destination::Local(None) => system_default().to_owned(),
        Destination::Local(Some(id)) => card_label(id, &app.destination_name, &app.output_devices).unwrap_or_else(|missing| missing),
        Destination::Remote { members, .. } => match destination::find_all(members) {
            Some(found) => found.iter().map(|r| r.name.as_str()).collect::<Vec<_>>().join(", "),
            None => not_connected(&app.destination_name),
        },
    }
}

/// A sound card by name: as `devices` lists it, or as `saved` while nothing could be
/// listed. `Err` is the name saying it isn't connected, as Play on shows it.
pub(super) fn card_label(id: &str, saved: &str, devices: &[crate::audio::OutputDevice]) -> Result<String, String> {
    match devices.iter().find(|d| d.id == id) {
        Some(d) => Ok(d.name.clone()),
        None if devices.is_empty() => Ok(saved.to_owned()),
        None => Err(not_connected(saved)),
    }
}

/// `name`, saying it isn't connected.
fn not_connected(name: &str) -> String {
    tr!("settings-not-connected", name = if name.is_empty() { "?" } else { name })
}

fn play_on_picker(app: &mut App, ui: &mut Ui) {
    let btn = dropdown_button(ui, &destination_label(app), 210.0, tr!("settings-output-device"));
    let popup = widgets::menu_popup(&btn);
    play_on_menu(app, btn.clicked(), popup, 340.0);
}

/// "Play on", in `popup` (`opened` this frame): this computer's sound cards, then speakers
/// on the network. For Settings › Playback and the player bar's button.
pub(super) fn play_on_menu(app: &mut App, opened: bool, popup: egui::Popup, width: f32) {
    use crate::destination::{self, Destination};
    // Listed when opened, so a device that just connected shows up. Only then: the player
    // bar draws this every frame, and listing asks the system each time.
    // When speakers began to be looked for, to say so for a while: they answer in seconds.
    let since = egui::Id::unique("play-on-looking");
    if opened {
        let card = match &app.destination {
            Destination::Local(id) => id.as_deref(),
            Destination::Remote { .. } => None,
        };
        app.output_devices = crate::audio::output_devices(card);
        destination::discover();
        // The time first: reading it inside `data_mut` would wait on the lock it holds.
        let now = popup.ctx().input(|i| i.time);
        popup.ctx().data_mut(|d| d.insert_temp(since, now));
    }
    let mut pick: Option<(Destination, String)> = None;
    // It stays open on a pick, to watch the speaker connect or pick again.
    popup.close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside).show(|ui| {
        // Speakers turn up as they answer, and connect a while after they're picked.
        ui.ctx().request_repaint_after(std::time::Duration::from_millis(250));
        app.speakers_wanted = Some(std::time::Instant::now());
        widgets::menu_body(ui, width);
        // As tall as what's in it: it scrolls only past what the window has room for.
        let room = ui.ctx().content_rect().height() - 140.0;
        dropdown_list(ui, room.max(200.0), |ui| {
            super::nowplaying::menu_caption(ui, tr!("settings-this-computer"));
            let speaker = Some(theme::icon::MONITOR_SPEAKER);
            // A sound card plays at once: nothing to watch, so the menu closes as it did.
            if option_row_marked(ui, system_default(), speaker, app.destination == Destination::Local(None)).clicked() {
                pick = Some((Destination::Local(None), String::new()));
                ui.close();
            }
            for d in &app.output_devices {
                if option_row_marked(ui, &d.name, speaker, app.destination == Destination::Local(Some(d.id.clone()))).clicked() {
                    pick = Some((Destination::Local(Some(d.id.clone())), d.name.clone()));
                    ui.close();
                }
            }
            widgets::menu_divider(ui);
            super::nowplaying::menu_caption(ui, tr!("settings-on-your-network"));
            // Speakers need the network looked over, which Windows' firewall asks about:
            // only once it's asked for. The menu stays open for them to turn up. It's the
            // setting in Settings › Playback, so it stays on: its switch turns it off here too.
            let hint = (!app.local_network).then(|| tr!("settings-local-network-hint"));
            if switch_row(ui, theme::icon::AIRPLAY, &mut app.local_network, tr!("settings-local-network"), hint).changed() {
                app.set_local_network();
                if app.local_network {
                    let now = ui.input(|i| i.time);
                    ui.data_mut(|d| d.insert_temp(since, now));
                }
            }
            if !app.local_network {
                return;
            }
            let found = destination::receivers();
            let state = app.audio.remote_state();
            for r in &found {
                if speaker_row(ui, r, app.destination.has(&r.id), &state).clicked() {
                    pick = Some((Destination::speaker(r), r.name.clone()));
                }
            }
            // Looking, for `LOOKING` after it's opened; then nothing, or that there's none.
            const LOOKING: f64 = 8.0;
            let now = ui.input(|i| i.time);
            let looking = ui.data(|d| d.get_temp::<f64>(since)).is_some_and(|t| now - t < LOOKING);
            let note = match (looking, found.is_empty()) {
                (true, true) => Some(tr!("settings-airplay-searching")),
                (true, false) => Some(tr!("settings-speakers-searching-more")),
                (false, true) => Some(tr!("settings-speakers-none")),
                (false, false) => None,
            };
            if let Some(note) = note {
                let (r, _) = ui.allocate_exact_size(vec2(ui.available_width(), 30.0), Sense::hover());
                if looking {
                    spinner(ui, pos2(r.left() + 20.0, r.center().y), 5.0, theme::text_faint());
                }
                widgets::text_at(ui, pos2(r.left() + 38.0, r.center().y - 8.0), note, theme::regular(13.0), theme::text_faint(), r.width() - 50.0);
            }
        });
    });
    if let Some((to, name)) = pick {
        app.set_destination(to, name);
    }
}

/// The sound cards a pin's picker offers: all but the one the other pin has, as two pins
/// on one card would switch nowhere.
fn pin_choices<'a>(devices: &'a [crate::audio::OutputDevice], other: Option<&super::Pin>) -> impl Iterator<Item = &'a crate::audio::OutputDevice> {
    let other = other.map(|(to, _)| to.clone());
    devices.iter().filter(move |d| other.as_ref().is_none_or(|o| *o != crate::destination::Destination::Local(Some(d.id.clone()))))
}

/// Which of the two pins a picker edits.
#[derive(Clone, Copy, PartialEq)]
enum Slot {
    A,
    B,
}

/// The picker for a pinned device (Settings > Playback): the sound cards alone, and
/// nothing pinned to unpin. The switch shortcut (Settings > Keyboard shortcuts) jumps
/// between the two pins.
fn pinned_device_picker(app: &mut App, ui: &mut Ui, slot: Slot) {
    use crate::destination::Destination;
    let (picked, other) = match slot {
        Slot::A => (&app.pinned_a, &app.pinned_b),
        Slot::B => (&app.pinned_b, &app.pinned_a),
    };
    let label = match slot {
        Slot::A => tr!("settings-pin-a"),
        Slot::B => tr!("settings-pin-b"),
    };
    let current = match picked {
        None => tr!("settings-pin-none").to_owned(),
        Some((Destination::Local(Some(id)), name)) => card_label(id, name, &app.pin_devices).unwrap_or_else(|missing| missing),
        Some((_, name)) => name.clone(),
    };
    let btn = dropdown_button(ui, &current, 160.0, label);
    if btn.clicked() {
        // Listed around this pin, so on Linux the way ALSA plays it is the one offered.
        let card = match picked {
            Some((Destination::Local(id), _)) => id.as_deref(),
            _ => None,
        };
        app.pin_devices = crate::audio::output_devices(card);
    }
    let mut pick: Option<Option<(Destination, String)>> = None;
    widgets::menu_popup(&btn).show(|ui| {
        widgets::menu_body(ui, 300.0);
        dropdown_list(ui, 300.0, |ui| {
            if option_row(ui, tr!("settings-pin-none"), picked.is_none()).clicked() {
                pick = Some(None);
                ui.close();
            }
            for d in pin_choices(&app.pin_devices, other.as_ref()) {
                let checked = picked.as_ref().is_some_and(|(cur, _)| *cur == Destination::Local(Some(d.id.clone())));
                if option_row(ui, &d.name, checked).clicked() {
                    pick = Some(Some((Destination::Local(Some(d.id.clone())), d.name.clone())));
                    ui.close();
                }
            }
        });
    });
    if let Some(pick) = pick {
        match slot {
            Slot::A => app.pinned_a = pick,
            Slot::B => app.pinned_b = pick,
        }
    }
}

/// A small circle going round, for something on its way.
fn spinner(ui: &Ui, center: egui::Pos2, radius: f32, color: egui::Color32) {
    let a = ui.input(|i| i.time) as f32 * 6.0;
    let points = (0..16).map(|i| {
        let t = a + i as f32 * 0.28;
        center + vec2(t.cos(), t.sin()) * radius
    });
    ui.painter().add(egui::Shape::line(points.collect(), egui::Stroke::new(1.5, color)));
    // Fifteen updates per second keep the spinner legible without extra layout work.
    ui.ctx().request_repaint_after(std::time::Duration::from_millis(66));
}

/// A speaker on the network in "Play on": its kind's icon, its name and kind, and on the
/// one picked a check, a spinner while it connects, or why it isn't playing under it.
fn speaker_row(ui: &mut Ui, r: &crate::destination::Receiver, selected: bool, state: &crate::audio::RemoteState) -> egui::Response {
    use crate::audio::RemoteState;
    let why = match state {
        RemoteState::Failed(why) if selected => Some(why.as_str()),
        _ => None,
    };
    let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), if why.is_some() { 52.0 } else { 34.0 }), Sense::click());
    let resp = widgets::named(resp, &r.name).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.0 || selected {
        ui.painter().rect_filled(rect, theme::menu_item_radius(), theme::glass(0.05 * selected as u8 as f32 + 0.08 * h));
    }
    let kind = r.best();
    let y = rect.top() + 17.0;
    let x = rect.left() + 38.0;
    widgets::icon_at(ui, pos2(rect.left() + 20.0, y), kind.icon(), 15.0, theme::text_dim());
    let label = ui.painter().layout_no_wrap(kind.label().to_owned(), theme::regular(12.0), theme::text_faint());
    // At the edge, leaving room for the check only on the row that has it.
    let label_x = rect.right() - if selected { 36.0 } else { 12.0 } - label.size().x;
    ui.painter().galley(pos2(label_x, y - label.size().y / 2.0), label, theme::text_faint());
    let font = if selected { theme::semibold(14.0) } else { theme::regular(14.0) };
    widgets::text_at_elided(ui, pos2(x, y - 9.0), &r.name, font, theme::text(), label_x - 10.0 - x);
    if selected {
        let mark = pos2(rect.right() - 16.0, y);
        if *state == RemoteState::Connecting {
            spinner(ui, mark, 6.0, theme::text());
        } else {
            widgets::icon_at(ui, mark, theme::icon::CHECK, 15.0, theme::text());
        }
    }
    if let Some(why) = why {
        widgets::text_at_elided(ui, pos2(x, y + 10.0), why, theme::regular(12.0), theme::text_dim(), rect.right() - 16.0 - x);
    }
    resp
}

/// A menu row with a switch at its end, and `hint` under its label: a click anywhere on it
/// turns `on` over. One control; the switch is only drawn, as in the lyrics menu's.
fn switch_row(ui: &mut Ui, mark: char, on: &mut bool, label: &str, hint: Option<&str>) -> egui::Response {
    // The label and hint wrap: in some languages they don't fit on one line beside the switch.
    let w = ui.available_width();
    let label_g = ui.painter().layout(label.to_owned(), theme::regular(14.0), theme::text(), w - 89.0);
    let hint_g = hint.map(|h| ui.painter().layout(h.to_owned(), theme::regular(12.0), theme::text_faint(), w - 50.0));
    let height = 16.0 + label_g.size().y + hint_g.as_ref().map_or(0.0, |g| 1.0 + g.size().y);
    let (rect, resp) = ui.allocate_exact_size(vec2(w, height.max(34.0)), Sense::click());
    let mut resp = resp.on_hover_cursor(egui::CursorIcon::PointingHand);
    if resp.clicked() {
        *on = !*on;
        resp.mark_changed();
    }
    let value = *on;
    resp.widget_info(|| egui::WidgetInfo::selected(egui::Role::CheckBox, ui.is_enabled(), value, label));
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.0 {
        ui.painter().rect_filled(rect, theme::menu_item_radius(), theme::glass(0.08 * h));
    }
    let t = theme::anim_bool(ui.ctx(), resp.id.with("t"), value, 0.16);
    let track = Rect::from_center_size(pos2(rect.right() - 27.0, rect.top() + 17.0), vec2(32.0, 18.0));
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    ui.painter().rect_filled(track, 9.0, theme::lerp_color(theme::glass(0.16 + 0.06 * h), accent, t));
    ui.painter().circle_filled(pos2(egui::lerp(track.left() + 9.0..=track.right() - 9.0, t), track.center().y), 7.0, Color32::WHITE);
    let x = rect.left() + 38.0;
    widgets::icon_at(ui, pos2(rect.left() + 20.0, rect.top() + 17.0), mark, 15.0, theme::text_dim());
    let label_h = label_g.size().y;
    ui.painter().galley(pos2(x, rect.top() + 8.0), label_g, theme::text());
    if let Some(g) = hint_g {
        ui.painter().galley(pos2(x, rect.top() + 9.0 + label_h), g, theme::text_faint());
    }
    resp
}

/// An equalizer preset's name (`eq::PRESETS`'), in the app's language.
fn eq_preset_label(name: &'static str) -> &'static str {
    eq_preset_message(name).unwrap_or(name)
}

fn eq_preset_message(name: &str) -> Option<&'static str> {
    Some(match name {
        "Flat" => tr!("settings-eq-flat"),
        "Bass boost" => tr!("settings-eq-bass-boost"),
        "Treble boost" => tr!("settings-eq-treble-boost"),
        "Vocal" => tr!("settings-eq-vocal"),
        "Rock" => tr!("settings-eq-rock"),
        "Pop" => tr!("settings-eq-pop"),
        "Electronic" => tr!("settings-eq-electronic"),
        "Acoustic" => tr!("settings-eq-acoustic"),
        "Classical" => tr!("settings-eq-classical"),
        "Late night" => tr!("settings-eq-late-night"),
        _ => return None,
    })
}

/// Settings › Playback › Equalizer.
fn settings_equalizer(app: &mut App, ui: &mut Ui) {
    use crate::audio::eq;
    settings_section(ui, tr!("settings-equalizer"), None, None, |ui| {
        setting_row(ui, tr!("settings-equalizer"), Some(tr!("settings-equalizer-desc")), |ui| {
            if toggle(ui, &mut app.eq_on, tr!("settings-equalizer")).changed() {
                app.set_eq();
            }
        });
        ui.add_enabled_ui(app.eq_on, |ui| {
            divider(ui);
            setting_row(ui, tr!("settings-preset"), None, |ui| {
                let btn = dropdown_button(ui, eq::preset_name(&app.eq_gains).map_or(tr!("settings-custom"), eq_preset_label), 180.0, tr!("settings-equalizer-preset"));
                let mut pick = None;
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 200.0);
                    dropdown_list(ui, 380.0, |ui| {
                        for (name, gains) in &eq::PRESETS {
                            if option_row(ui, eq_preset_label(name), app.eq_gains == *gains).clicked() {
                                pick = Some(*gains);
                                ui.close();
                            }
                        }
                    });
                });
                if let Some(g) = pick {
                    app.eq_gains = g;
                    app.set_eq();
                }
            });
            if filter_show(ui, tr!("settings-equalizer-search-words")) {
                divider(ui);
                if eq_bands(ui, &mut app.eq_gains) {
                    app.set_eq();
                }
            }
            divider(ui);
            setting_row(ui, tr!("settings-prevent-clipping"), Some(tr!("settings-prevent-clipping-desc")), |ui| {
                if toggle(ui, &mut app.eq_no_clip, tr!("settings-prevent-clipping")).changed() {
                    app.set_eq();
                }
            });
        });
    });
}

fn settings_tempo(app: &mut App, ui: &mut Ui) {
    let jam = app.jam.active();
    settings_section(ui, tr!("settings-playback-speed"), None, jam.then(tempo_in_jam), |ui| {
        setting_row(ui, tr!("settings-playback-speed"), Some(tr!("settings-playback-speed-desc")), |ui| {
            toggle(ui, &mut app.tempo_on, tr!("settings-playback-speed"));
        });
        ui.add_enabled_ui(app.tempo_on && !jam, |ui| {
            use crate::audio::tempo::{MAX_SPEED, MIN_SPEED};
            divider(ui);
            setting_row_wide(ui, tr!("settings-speed"), None, SLIDER_W, |ui| {
                step_slider(ui, &mut app.speed, (MIN_SPEED, MAX_SPEED, 0.05), Some(1.0), times, tr!("settings-speed"));
            });
            divider(ui);
            setting_row(ui, tr!("settings-keep-pitch"), Some(tr!("settings-keep-pitch-desc")), |ui| {
                toggle(ui, &mut app.keep_pitch, tr!("settings-keep-pitch"));
            });
            divider(ui);
            setting_row_wide(ui, tr!("settings-transpose"), Some(tr!("settings-transpose-desc")), SLIDER_W, |ui| {
                let mut v = app.transpose as f32;
                let max = crate::audio::tempo::MAX_SEMITONES as f32;
                step_slider(ui, &mut v, (-max, max, 1.0), Some(0.0), |v| semitones(v.round() as i32), tr!("settings-transpose"));
                app.transpose = v.round() as i32;
            });
            divider(ui);
            setting_row_wide(ui, tr!("settings-reverb"), Some(tr!("settings-reverb-desc")), SLIDER_W, |ui| {
                let mut v = app.reverb as f32;
                step_slider(ui, &mut v, (0.0, 100.0, 5.0), Some(0.0), |v| reverb_amount(v.round() as u8), tr!("settings-reverb"));
                app.reverb = v.round() as u8;
            });
            divider(ui);
            setting_row(ui, tr!("settings-reverb-room-size"), None, |ui| {
                let btn = dropdown_button(ui, app.reverb_room.label(), 120.0, tr!("settings-reverb-room-size"));
                widgets::menu_popup(&btn).show(|ui| {
                    widgets::menu_body(ui, 120.0);
                    for room in crate::audio::reverb::RoomSize::ALL {
                        if option_row(ui, room.label(), room == app.reverb_room).clicked() {
                            app.reverb_room = room;
                            ui.close();
                        }
                    }
                });
            });
        });
    });
}

pub(super) fn tempo_in_jam() -> &'static str {
    tr!("settings-playback-speed-jam-note")
}

/// A speed as it's shown: 1×, 1.5×, 1.25×.
pub(super) fn times(v: f32) -> String {
    format!("{}×", (v * 100.0).round() / 100.0)
}

/// A reverb amount as it's shown: Off, 40%.
pub(super) fn reverb_amount(n: u8) -> String {
    if n == 0 { tr!("ui-off").to_owned() } else { format!("{n}%") }
}

/// A transpose as it's shown: 0, +2, −3.
pub(super) fn semitones(n: i32) -> String {
    match n {
        0 => "0".to_owned(),
        n if n > 0 => format!("+{n}"),
        n => format!("\u{2212}{}", -n),
    }
}

/// The equalizer's bands as vertical sliders, over the curve they make together.
/// Drag or click to set one, or double-click for 0 dB.
/// True if one changed.
fn eq_bands(ui: &mut Ui, gains: &mut crate::audio::eq::Gains) -> bool {
    use crate::audio::eq::{BANDS, MAX_DB, response};
    const LABELS: [&str; 10] = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"];
    const NAMES: [&str; 10] = ["31 Hz", "62 Hz", "125 Hz", "250 Hz", "500 Hz", "1 kHz", "2 kHz", "4 kHz", "8 kHz", "16 kHz"];
    const GUTTER: f32 = 34.0;
    let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), 210.0), Sense::hover());
    let fade = settings_control_fade(ui, 0.45);
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    let p = ui.painter();
    let top = rect.top() + 26.0;
    let bottom = rect.bottom() - 30.0;
    let mid = (top + bottom) / 2.0;
    let y_of = |db: f32| mid - db / MAX_DB * (bottom - top) / 2.0;
    let col_w = (rect.width() - GUTTER) / BANDS.len() as f32;
    let x_of = |i: f32| rect.left() + GUTTER + col_w * (i + 0.5);
    for (db, text) in [(MAX_DB, "+12"), (0.0, "0"), (-MAX_DB, "−12")] {
        p.text(pos2(rect.left(), y_of(db)), Align2::LEFT_CENTER, text, theme::regular(11.5), theme::with_alpha(theme::text_dim(), fade));
    }
    p.line_segment([pos2(x_of(-0.5), mid), pos2(x_of(9.5), mid)], egui::Stroke::new(1.0, theme::glass(0.10 * fade)));
    // Bands are an octave apart, so evenly spaced columns sit on a log frequency axis.
    // The curve can go a little past ±12 between bands; it runs off the top rather than
    // flattening there and hiding it. It's drawn from the first band to the last: past
    // them it only shows the filters' tails, which the sliders don't set.
    let db_at = response(gains);
    let curve: Vec<egui::Pos2> = (0..=180)
        .map(|k| {
            let i = 9.0 * k as f32 / 180.0;
            pos2(x_of(i), y_of(db_at(BANDS[0] * 2f32.powf(i))))
        })
        .collect();
    ui.painter_at(rect).add(egui::Shape::line(curve, egui::Stroke::new(2.0, theme::with_alpha(accent, 0.55 * fade))));
    let mut changed = false;
    for (i, g) in gains.iter_mut().enumerate() {
        let x = x_of(i as f32);
        // Just the track and a knob's reach past its ends, so clicking a label doesn't
        // send the band to the bottom.
        let col = Rect::from_min_max(pos2(x - col_w / 2.0, top - 8.0), pos2(x + col_w / 2.0, bottom + 8.0));
        let mut resp = ui.interact(col, ui.scope_id().with(("eq-band", i)), Sense::click_and_drag());
        let name = NAMES[i];
        let old = *g;
        if resp.double_clicked() {
            *g = 0.0;
        } else if let Some(pos) = resp.interact_pointer_pos()
            && (resp.dragged() || resp.clicked())
        {
            *g = (((mid - pos.y) / ((bottom - top) / 2.0) * MAX_DB * 2.0).round() / 2.0).clamp(-MAX_DB, MAX_DB);
        }
        if *g != old {
            changed = true;
            resp.mark_changed();
        }
        let value = *g;
        resp.widget_info(|| egui::WidgetInfo::slider(ui.is_enabled(), value as f64, name));
        let resp = resp.on_hover_cursor(egui::CursorIcon::ResizeVertical);
        let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered() || resp.dragged() || resp.has_focus(), 0.12);
        let track = Rect::from_center_size(pos2(x, mid), vec2(4.0, bottom - top));
        p.rect_filled(track, 2.0, theme::glass(0.15 * fade));
        let knob = pos2(x, y_of(value));
        p.rect_filled(Rect::from_two_pos(pos2(x - 2.0, mid), pos2(x + 2.0, knob.y)), 2.0, theme::with_alpha(accent, fade));
        p.circle_filled(knob + vec2(0.0, 1.0), 7.0 + h, theme::shade(0.25 * fade));
        p.circle_filled(knob, 7.0 + h, theme::with_alpha(Color32::WHITE, fade));
        if h > 0.0 {
            let text = match value {
                0.0 => tr!("settings-0-db").to_owned(),
                v if v > 0.0 => format!("+{v} dB"),
                v => format!("−{} dB", -v),
            };
            p.text(pos2(x, rect.top() + 9.0), Align2::CENTER_CENTER, text, theme::semibold(12.0), theme::with_alpha(theme::text(), h * fade));
        }
        p.text(pos2(x, rect.bottom() - 12.0), Align2::CENTER_CENTER, LABELS[i], theme::regular(12.0), theme::with_alpha(theme::text_dim(), fade));
    }
    changed
}

/// Volume normalization's description: what the levels do, and what it does to the song playing.
fn normalization_desc(app: &App) -> String {
    use crate::audio::Normalize;
    let what = match app.normalize {
        Normalize::Off => return tr!("settings-normalization-off-desc").to_owned(),
        Normalize::Normal => tr!("settings-normalization-normal-desc"),
        Normalize::Quiet => tr!("settings-normalization-quiet-desc"),
    };
    match (app.current().is_some(), super::shell::normalization_note(app)) {
        (true, Some(note)) => format!("{what} {note}"),
        _ => what.to_owned(),
    }
}

/// Settings › Sound: crossfeed, mono and balance.
fn stereo_settings(app: &mut App, ui: &mut Ui) {
    use crate::audio::stereo::Crossfeed;
    let before = app.stereo;
    // Nothing for it to do on mono: it's off (and shown off) until then.
    ui.add_enabled_ui(!app.stereo.mono, |ui| {
        setting_row(ui, tr!("settings-headphone-crossfeed"), Some(tr!("settings-headphone-crossfeed-desc")), |ui| {
            let shown = if app.stereo.mono { Crossfeed::Off } else { app.stereo.crossfeed };
            let btn = dropdown_button(ui, shown.label(), 120.0, tr!("settings-headphone-crossfeed"));
            widgets::menu_popup(&btn).show(|ui| {
                widgets::menu_body(ui, 120.0);
                for c in Crossfeed::ALL {
                    if option_row(ui, c.label(), c == app.stereo.crossfeed).clicked() {
                        app.stereo.crossfeed = c;
                        ui.close();
                    }
                }
            });
        });
    });
    divider(ui);
    setting_row(ui, tr!("settings-mono-audio"), Some(tr!("settings-mono-audio-desc")), |ui| {
        toggle(ui, &mut app.stereo.mono, tr!("settings-mono-audio"));
    });
    divider(ui);
    setting_row_wide(ui, tr!("settings-balance"), Some(tr!("settings-balance-desc")), SLIDER_W, |ui| {
        let mut b = app.stereo.balance as f32;
        let side = |v: f32| match v {
            0.0 => tr!("settings-centre").to_owned(),
            v if v < 0.0 => format!("L {}", -v),
            v => format!("R {v}"),
        };
        if step_slider(ui, &mut b, (-100.0, 100.0, 5.0), Some(0.0), side, tr!("settings-balance")).changed() {
            app.stereo.balance = b as i8;
        }
    });
    if app.stereo != before {
        app.audio.set_stereo(app.stereo);
    }
}

/// A dropdown's closed state: the chosen value and a chevron on a glass pill.
pub(super) fn dropdown_button(ui: &mut Ui, value: &str, width: f32, name: &str) -> egui::Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(width, 36.0), Sense::click());
    let resp = widgets::named(resp, name).on_hover_cursor(egui::CursorIcon::PointingHand);
    let open = egui::Popup::is_id_open(ui.ctx(), egui::Popup::default_response_id(&resp));
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered() || open, 0.12);
    ui.painter().rect_filled(rect, theme::corner(10.0), theme::glass(0.08 + 0.05 * h));
    widgets::text_at(ui, pos2(rect.left() + 14.0, rect.center().y - 9.0), value, theme::regular(14.0), theme::text(), rect.width() - 44.0);
    let glyph = if open { theme::icon::CHEVRON_UP } else { theme::icon::CHEVRON_DOWN };
    widgets::icon_at(ui, pos2(rect.right() - 18.0, rect.center().y), glyph, 15.0, theme::lerp_color(theme::text_dim(), theme::text(), h));
    resp
}

/// A dropdown list that scrolls past `max_height`. While it does, rows stop short of a
/// thin scrollbar instead of running under it.
fn dropdown_list(ui: &mut Ui, max_height: f32, add: impl FnOnce(&mut Ui)) {
    let key = ui.scope_id().with("overflows");
    let overflows = ui.data(|d| d.get_temp::<bool>(key)).unwrap_or(false);
    let scroll = &mut ui.spacing_mut().scroll;
    scroll.bar_width = 6.0;
    let gutter = scroll.bar_width + scroll.bar_outer_margin + 2.0;
    let out = egui::ScrollArea::vertical().max_height(max_height).auto_shrink([false, true]).show(ui, |ui| {
        if overflows {
            ui.set_max_width(ui.available_width() - gutter);
        }
        add(ui);
    });
    ui.data_mut(|d| d.insert_temp(key, out.content_size.y > out.inner_rect.height() + 0.5));
}

/// A dropdown option: hover glass, and a check on the chosen one.
pub(super) fn option_row(ui: &mut Ui, label: &str, selected: bool) -> egui::Response {
    option_row_marked(ui, label, None, selected)
}

/// An option with an icon before it.
fn option_row_marked(ui: &mut Ui, label: &str, mark: Option<char>, selected: bool) -> egui::Response {
    let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 34.0), Sense::click());
    let resp = widgets::named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.0 || selected {
        ui.painter().rect_filled(rect, theme::menu_item_radius(), theme::glass(0.05 * selected as u8 as f32 + 0.08 * h));
    }
    let font = if selected { theme::semibold(14.0) } else { theme::regular(14.0) };
    let mut x = rect.left() + 12.0;
    if let Some(m) = mark {
        widgets::icon_at(ui, pos2(x + 8.0, rect.center().y), m, 15.0, theme::text_dim());
        x += 26.0;
    }
    widgets::text_at(ui, pos2(x, rect.center().y - 9.0), label, font, theme::text(), rect.right() - 32.0 - x);
    if selected {
        widgets::icon_at(ui, pos2(rect.right() - 16.0, rect.center().y), theme::icon::CHECK, 15.0, theme::text());
    }
    resp
}

/// 12345 -> "12,345".
pub(super) fn thousands(n: u64) -> String {
    let s = n.to_string();
    let mut out = String::new();
    for (i, c) in s.chars().enumerate() {
        if i > 0 && (s.len() - i).is_multiple_of(3) {
            out.push(',');
        }
        out.push(c);
    }
    out
}

/// Small heading above a settings card, with an optional value on the right.
pub(super) fn section_label(ui: &mut Ui, title: &str, value: Option<&str>) {
    ui.add_space(30.0);
    let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), 20.0), Sense::hover());
    section_heading(ui, rect, title, value);
    ui.add_space(10.0);
}

fn section_heading(ui: &Ui, rect: Rect, title: &str, value: Option<&str>) {
    ui.painter().text(pos2(rect.left() + 2.0, rect.center().y), Align2::LEFT_CENTER, title, theme::bold(17.0), theme::text());
    if let Some(v) = value {
        ui.painter().text(pos2(rect.right() - 2.0, rect.center().y), Align2::RIGHT_CENTER, v, theme::semibold(13.0), theme::text_dim());
    }
}

/// The value beside a section's heading: in a search, the category it's in.
fn settings_value(value: Option<&str>) -> Option<String> {
    FILTER.with_borrow(|f| if f.words.is_empty() { value.map(str::to_owned) } else { Some(f.tab.to_owned()) })
}

fn settings_frame() -> egui::Frame {
    egui::Frame::new()
        .fill(theme::glass_panel(0.06))
        .stroke(egui::Stroke::new(1.0, theme::glass_panel(0.05)))
        .corner_radius(theme::panel_radius())
        .inner_margin(egui::Margin::symmetric(20, 6))
}

pub(super) fn settings_card(ui: &mut Ui, body: impl FnOnce(&mut Ui)) {
    settings_frame().show(ui, |ui| {
        ui.set_width(ui.available_width());
        body(ui);
    });
}

/// A section of Settings: its heading, a line about it, and a card of rows. In a search
/// it shows only the rows that match, and nothing at all if none do.
pub(super) fn settings_section(ui: &mut Ui, title: &str, value: Option<&str>, note: Option<&str>, body: impl FnOnce(&mut Ui)) {
    if !filtering() {
        // The page's own name, above its first card, is already in the header.
        if FILTER.with_borrow(|f| f.tab == title) {
            ui.add_space(24.0);
        } else {
            section_label(ui, title, value);
        }
        if let Some(n) = note {
            widgets::note(ui, n, theme::regular(13.0), theme::text_dim());
            ui.add_space(12.0);
        }
        settings_card(ui, body);
        return;
    }
    FILTER.with_borrow_mut(|f| {
        f.section = title.to_owned();
        f.in_section = 0;
    });
    // In a child, for whether it had anything to show to decide if it takes up room.
    const HEADING: f32 = 60.0;
    let area = ui.available_rect_before_wrap();
    let mut child = ui.new_child(egui::UiBuilder::new().id_salt(("settings-section", title)).max_rect(area).layout(egui::Layout::top_down(egui::Align::Min)));
    child.add_space(HEADING);
    let mut card = settings_frame().begin(&mut child);
    let w = card.content_ui.available_width();
    card.content_ui.set_width(w);
    body(&mut card.content_ui);
    if FILTER.with_borrow(|f| f.in_section > 0) {
        card.end(&mut child);
        let heading = Rect::from_min_size(pos2(area.left(), area.top() + 30.0), vec2(area.width(), 20.0));
        section_heading(ui, heading, title, settings_value(value).as_deref().filter(|v| *v != title));
        ui.advance_cursor_after_rect(child.min_rect());
    }
}

/// A settings row: title and description on the left, the control on the right. A search
/// that doesn't find it leaves it out.
pub(super) fn setting_row(ui: &mut Ui, title: &str, desc: Option<&str>, control: impl FnOnce(&mut Ui)) {
    setting_row_wide(ui, title, desc, 210.0, control);
}

/// A settings row whose controls take `control_w` rather than one control's 210.
pub(super) fn setting_row_wide(ui: &mut Ui, title: &str, desc: Option<&str>, control_w: f32, control: impl FnOnce(&mut Ui)) {
    setting_row_response(ui, title, desc, control_w, control);
}

/// A settings row, and its hover response; `None` when a search leaves it out.
fn setting_row_response(ui: &mut Ui, title: &str, desc: Option<&str>, control_w: f32, control: impl FnOnce(&mut Ui)) -> Option<egui::Response> {
    if !filter_show(ui, &format!("{title} {}", desc.unwrap_or_default())) {
        return None;
    }
    let w = ui.available_width();
    // A control wider than its room (a long button label, in some languages) takes
    // more, as wide as it was last frame, so the text never runs under it.
    let drawn = ui.scope_id().with(("setting-control", title));
    let control_w = control_w.max(ui.data(|d| d.get_temp::<f32>(drawn)).unwrap_or(0.0));
    let text_w = (w - control_w - 20.0).max(200.0);
    let base = widgets::ui_base();
    let title_g = widgets::galley_based(ui, title, theme::semibold(14.5), theme::text(), text_w, base);
    // Up to three lines, and as many again for each line the description starts itself.
    let desc_g = desc.map(|d| widgets::galley_wrapped_based(ui, d, theme::regular(12.5), theme::text_dim(), text_w, 3 * (1 + d.matches('\n').count()), base));
    let text_h = title_g.size().y + desc_g.as_ref().map_or(0.0, |g| g.size().y + 3.0);
    let h = (text_h + 26.0).max(58.0);
    let (rect, row) = ui.allocate_exact_size(vec2(w, h), Sense::hover());
    let fade = settings_control_fade(ui, 0.45);
    let top = rect.center().y - text_h / 2.0;
    // In a right-to-left language, the text starts at the right of its column.
    let x = |g: &egui::Galley| if base.is_some() { rect.left() + text_w - g.size().x } else { rect.left() };
    let title_pos = pos2(x(&title_g), top);
    widgets::galley_tipped(ui, title_pos, title_g.clone(), theme::with_alpha(theme::text(), fade), title);
    if let (Some(d), Some(g)) = (desc, desc_g) {
        let desc_pos = pos2(x(&g), top + title_g.size().y + 3.0);
        widgets::galley_tipped(ui, desc_pos, g, theme::with_alpha(theme::text_dim(), fade), d);
    }
    let ctl = Rect::from_min_max(pos2(rect.left() + text_w + 20.0, rect.top()), rect.max);
    let mut cui = ui.new_child(egui::UiBuilder::new().max_rect(ctl).layout(egui::Layout::right_to_left(egui::Align::Center)));
    control(&mut cui);
    let used = cui.min_rect().width();
    if used > control_w + 0.5 {
        ui.data_mut(|d| d.insert_temp(drawn, used));
        ui.ctx().request_repaint();
    }
    Some(row)
}

pub(super) fn divider(ui: &mut Ui) {
    // A search has rows left out: each one it shows draws its own.
    if !filtering() {
        divider_line(ui);
    }
}

fn divider_line(ui: &mut Ui) {
    let (rect, _) = ui.allocate_exact_size(vec2(ui.available_width(), 1.0), Sense::hover());
    ui.painter().rect_filled(rect, 0.0, theme::glass_panel(0.07));
}

/// On/off switch tinted with the accent.
pub(super) fn toggle(ui: &mut Ui, on: &mut bool, name: &str) -> egui::Response {
    let tl = crate::preset::active().app.toggle_look;
    let [tw, th] = tl.size.unwrap_or([44.0, 26.0]);
    let (rect, mut resp) = ui.allocate_exact_size(vec2(tw, th), Sense::click());
    if resp.clicked() {
        *on = !*on;
        resp.mark_changed();
    }
    let value = *on;
    resp.widget_info(|| egui::WidgetInfo::selected(egui::Role::CheckBox, ui.is_enabled(), value, name));
    let resp = resp.on_hover_cursor(egui::CursorIcon::PointingHand);
    let t = theme::anim_bool(ui.ctx(), resp.id.with("t"), value, 0.16);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    let fade = settings_control_fade(ui, 0.4);
    let off = theme::glass(0.16 + 0.06 * h);
    let off = if tl.outline { Color32::TRANSPARENT } else { off };
    ui.painter().rect_filled(rect, th / 2.0, theme::with_alpha(theme::lerp_color(off, accent, t), fade));
    if tl.outline && t < 1.0 {
        let line = match tl.off_outline {
            Some([px, a]) => egui::Stroke::new(px, theme::with_alpha(if theme::light() { Color32::BLACK } else { Color32::WHITE }, a * (1.0 - t) * fade)),
            None => egui::Stroke::new(1.5, theme::with_alpha(theme::text_dim(), (1.0 - t) * fade)),
        };
        ui.painter().rect_stroke(rect, th / 2.0, line, egui::StrokeKind::Inside);
    }
    if tl.on_outline && t > 0.0 {
        ui.painter().rect_filled(rect, th / 2.0, theme::with_alpha(theme::shade(1.0), t * fade));
        ui.painter().rect_stroke(rect, th / 2.0, egui::Stroke::new(2.0, theme::with_alpha(Color32::WHITE, t * fade)), egui::StrokeKind::Inside);
    }
    let knob_r = tl.knob.unwrap_or(20.0) / 2.0;
    let knob = pos2(egui::lerp(rect.left() + th / 2.0..=rect.right() - th / 2.0, t), rect.center().y);
    ui.painter().circle_filled(knob + vec2(0.0, 1.0), knob_r, theme::shade(0.25 * fade));
    // On a pale accent a white knob would vanish into its track.
    let pale = accent.r() as u32 + accent.g() as u32 + accent.b() as u32 > 620 && !tl.on_outline;
    let on_knob = if pale { Color32::from_gray(24) } else { Color32::WHITE };
    ui.painter().circle_filled(knob, knob_r, theme::with_alpha(if tl.outline && t < 0.5 { theme::text_dim() } else if t < 0.5 { Color32::WHITE } else { on_knob }, fade));
    resp
}

/// Whole seconds on a track like the volume slider's, with the ends labelled and the
/// value beside it: click or drag to set (scrolling over it scrolls the page).
fn seconds_slider(ui: &mut Ui, v: &mut u32, range: std::ops::RangeInclusive<u32>, name: &str) -> egui::Response {
    let mut f = *v as f32;
    let resp = step_slider(ui, &mut f, (*range.start() as f32, *range.end() as f32, 1.0), None, |v| format!("{v} s"), name);
    *v = f as u32;
    resp
}

/// A slider over `lo..=hi` in steps of `step`, for a settings row: the value, then the
/// track between its ends. It fills from `from` (`lo` when none) to the knob.
fn step_slider(ui: &mut Ui, v: &mut f32, range: (f32, f32, f32), from: Option<f32>, text: impl Fn(f32) -> String, name: &str) -> egui::Response {
    step_slider_home(ui, v, range, from, from, text, name)
}

/// [`step_slider`] with the fill's start and the double-click's home apart.
fn step_slider_home(ui: &mut Ui, v: &mut f32, (lo, hi, step): (f32, f32, f32), fill_from: Option<f32>, home: Option<f32>, text: impl Fn(f32) -> String, name: &str) -> egui::Response {
    let label = |ui: &mut Ui, g: std::sync::Arc<egui::Galley>, w: Option<f32>, color: Color32| {
        let (rect, _) = ui.allocate_exact_size(vec2(w.unwrap_or(g.size().x), 26.0), Sense::hover());
        ui.painter().galley(pos2(rect.right() - g.size().x, rect.center().y - g.size().y / 2.0), g, color);
    };
    let end = |ui: &Ui, v: f32| widgets::galley(ui, &text(v), theme::regular(12.0), theme::text_dim(), 60.0);
    let (hi_g, lo_g) = (end(ui, hi), end(ui, lo));
    label(ui, widgets::galley(ui, &text(*v), theme::semibold(13.0), theme::text(), 60.0), Some(40.0), theme::text());
    ui.add_space(6.0);
    label(ui, hi_g, None, theme::text_dim());
    // Shorter where the row hasn't the room (a narrow window), not over its description.
    let width = (ui.available_width() - lo_g.size().x - 2.0 * ui.spacing().item_spacing.x).clamp(60.0, 170.0);
    let resp = slider_track_home(ui, v, (lo, hi, step), fill_from, home, width, name);
    label(ui, lo_g, None, theme::text_dim());
    resp
}

/// Room for a step slider in a settings row: its value, its ends and the track.
const SLIDER_W: f32 = 310.0;

/// Just the track and knob of a step slider, `width` wide.
pub(super) fn slider_track(ui: &mut Ui, v: &mut f32, range: (f32, f32, f32), from: Option<f32>, width: f32, name: &str) -> egui::Response {
    slider_track_home(ui, v, range, from, from, width, name)
}

/// [`slider_track`] with the fill's start and the double-click's home apart.
pub(super) fn slider_track_home(ui: &mut Ui, v: &mut f32, (lo, hi, step): (f32, f32, f32), fill_from: Option<f32>, home: Option<f32>, width: f32, name: &str) -> egui::Response {
    let (rect, mut resp) = ui.allocate_exact_size(vec2(width, 26.0), Sense::click_and_drag());
    let track = Rect::from_center_size(rect.center(), vec2(rect.width() - 16.0, 4.0));
    let old = *v;
    // Back home on a double-click, as the equalizer's bands go back to 0.
    if let Some(home) = home.filter(|_| resp.double_clicked()) {
        *v = home;
    } else if let Some(p) = resp.interact_pointer_pos()
        && (resp.dragged() || resp.clicked())
    {
        let t = ((p.x - track.left()) / track.width()).clamp(0.0, 1.0);
        *v = (((lo + t * (hi - lo)) / step).round() * step).clamp(lo, hi);
    }
    if *v != old {
        resp.mark_changed();
    }
    let value = *v;
    resp.widget_info(|| egui::WidgetInfo::slider(ui.is_enabled(), value as f64, name));
    let resp = resp.on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered() || resp.dragged(), 0.12);
    let accent = ui.ctx().data(|d| d.get_temp::<Color32>(egui::Id::unique("accent"))).unwrap_or(theme::RED);
    let x = |v: f32| egui::lerp(track.left()..=track.right(), (v - lo) / (hi - lo));
    let knob = pos2(x(value), track.center().y);
    let from = x(fill_from.unwrap_or(lo));
    ui.painter().rect_filled(track, 2.0, theme::glass(0.15));
    ui.painter().rect_filled(Rect::from_min_max(pos2(from.min(knob.x), track.min.y), pos2(from.max(knob.x), track.max.y)), 2.0, accent);
    ui.painter().circle_filled(knob + vec2(0.0, 1.0), 7.0 + h, theme::shade(0.25));
    ui.painter().circle_filled(knob, 7.0 + h, Color32::WHITE);
    resp
}

/// Draw a key cap whose right edge is at `right`; returns its left edge.
pub(super) fn keycap(ui: &Ui, right: egui::Pos2, key: &str) -> f32 {
    let g = widgets::galley(ui, key, theme::semibold(12.5), theme::text(), 200.0);
    let size = vec2((g.size().x + 18.0).max(30.0), 26.0);
    let rect = Rect::from_min_size(pos2(right.x - size.x, right.y - size.y / 2.0), size);
    ui.painter().rect_filled(rect, theme::corner(7.0), theme::glass(0.08));
    ui.painter().rect_stroke(rect, theme::corner(7.0), egui::Stroke::new(1.0, theme::glass(0.12)), egui::StrokeKind::Inside);
    ui.painter().rect_filled(Rect::from_min_max(pos2(rect.left() + 2.0, rect.bottom() - 2.0), pos2(rect.right() - 2.0, rect.bottom())), 2.0, theme::shade(0.25));
    ui.painter().galley(rect.center() - g.size() / 2.0, g, theme::text());
    rect.left()
}

/// Theme preset gallery: one card per preset with its cover, name and creators.
fn themes(app: &mut App, ui: &mut Ui, shown: &[&crate::preset::Preset]) {
    let mut picked = None;
    theme_grid(ui, |ui, w| {
        for p in shown {
            let selected = app.theme_id == p.id;
            if theme_card(ui, p, w, selected, app.accent_color()).clicked() {
                picked = Some(p.id.clone());
            }
        }
    });
    if let Some(id) = picked {
        app.theme_id = id;
    }
}

/// A grid of theme cards: `cards` adds them, each as wide as it's told.
fn theme_grid(ui: &mut Ui, cards: impl FnOnce(&mut Ui, f32)) {
    let avail = ui.available_width();
    let gap = 16.0;
    let cols = ((avail + gap) / (200.0 + gap)).floor().max(1.0);
    let w = ((avail + gap) / cols - gap).floor();
    ui.scope(|ui| {
        ui.spacing_mut().item_spacing = vec2(gap, gap + 4.0);
        ui.horizontal_wrapped(|ui| cards(ui, w));
    });
}

/// Settings › Themes: the themes installed on top of the app's own. A right-click on one
/// has Remove.
fn installed_themes(app: &mut App, ui: &mut Ui) {
    let shown: Vec<&crate::preset::Preset> = FILTER.with_borrow_mut(|f| {
        f.section = tr!("themes-installed").to_owned();
        crate::preset::installed().into_iter().filter(|p| f.words.is_empty() || theme_match(&f.words, &f.section, &format!("{} {} {}", p.name, p.creators.join(" "), p.blurb))).collect()
    });
    if shown.is_empty() {
        return;
    }
    FILTER.with_borrow_mut(|f| f.total += shown.len());
    section_label(ui, tr!("themes-installed"), settings_value(None).as_deref());
    ui.add_space(12.0);
    let (mut picked, mut removed) = (None, None);
    theme_grid(ui, |ui, w| {
        for p in &shown {
            let image = app.theme_image(&p.id);
            let by = if p.creators.is_empty() { String::new() } else { tr!("extra-theme-author", name = p.creators.join(", ")) };
            let tip = if p.source.is_empty() { String::new() } else { tr!("extra-theme-source", source = p.source.as_str()) };
            let card = ThemeCard { name: &p.name, by: &by, tip: &tip, art: ThemeArt::Remote(image.as_deref()) };
            let resp = theme_card_of(ui, card, w, app.theme_id == p.id, app.accent_color());
            if resp.clicked() {
                picked = Some(p.id.clone());
            }
            widgets::right_click_menu(&resp).show(|ui| {
                widgets::menu_body(ui, 170.0);
                if widgets::menu_action(ui, Some(icon::TRASH_2), tr!("themes-remove")) {
                    removed = Some(p.id.clone());
                }
            });
        }
    });
    if let Some(id) = picked {
        app.theme_id = id;
    }
    if let Some(id) = removed {
        app.remove_theme(&id);
    }
}

/// Settings › Themes: the most downloaded themes where they're shared, installed and
/// changed to with a click, then the way to the rest and to a theme in a file. Without
/// the list (not there yet, or not to be had) it's only those two. While the site has no
/// address, it's only the theme in a file, under the themes.
fn community_themes(app: &mut App, ui: &mut Ui) {
    let Some(gallery) = crate::themes_site::gallery_url() else {
        let import = FILTER.with_borrow_mut(|f| {
            f.section = tr!("settings-themes").to_owned();
            let import = f.words.is_empty() || words_match(&f.words, &f.section, tr!("themes-import"));
            f.total += usize::from(import);
            import
        });
        if import {
            ui.add_space(20.0);
            if pill(ui, tr!("themes-import"), Some(icon::FOLDER_OPEN), false).clicked() {
                app.pick_theme_file(ui.ctx());
            }
        }
        return;
    };
    let title = tr!("themes-top");
    // A search shows what's here already: it's the page itself that asks for the list.
    let cards = if filtering() { app.top_themes_known() } else { app.top_themes(ui.ctx()) };
    let (cards, browse, import) = FILTER.with_borrow_mut(|f| {
        f.section = title.to_owned();
        let cards: Vec<_> = cards.into_iter().filter(|c| f.words.is_empty() || theme_match(&f.words, &f.section, &format!("{} {}", c.name, c.owner))).collect();
        let button = |label: &str| f.words.is_empty() || words_match(&f.words, &f.section, label);
        (cards, button(tr!("themes-browse")), button(tr!("themes-import")))
    });
    if cards.is_empty() && !browse && !import {
        return;
    }
    FILTER.with_borrow_mut(|f| f.total += cards.len() + usize::from(browse) + usize::from(import));
    section_label(ui, title, settings_value(None).as_deref());
    ui.add_space(12.0);
    if !cards.is_empty() {
        let (mut picked, mut wanted) = (None, None);
        theme_grid(ui, |ui, w| {
            for c in &cards {
                let image = c.image.as_deref().and_then(crate::themes_site::image_url);
                let downloads = tr!("themes-downloads", count = c.downloads);
                let by = if c.owner.is_empty() { downloads } else { tr!("themes-by-and-downloads", name = c.owner.as_str(), downloads = downloads) };
                let card = ThemeCard { name: &c.name, by: &by, tip: "", art: ThemeArt::Remote(image.as_deref()) };
                if theme_card_of(ui, card, w, app.theme_id == c.slug, app.accent_color()).clicked() {
                    // One that's here already is only picked.
                    if crate::preset::is_installed(&c.slug) {
                        picked = Some(c.slug.clone());
                    } else {
                        wanted = Some(c.slug.clone());
                    }
                }
            }
        });
        if let Some(id) = picked {
            app.theme_id = id;
        }
        if let Some(slug) = wanted {
            app.install_theme(slug, false);
        }
        ui.add_space(16.0);
    }
    ui.horizontal(|ui| {
        if browse && pill(ui, tr!("themes-browse"), Some(icon::LINK), false).clicked() {
            ui.ctx().open_url(egui::OpenUrl::new_tab(gallery.clone()));
        }
        if import && pill(ui, tr!("themes-import"), Some(icon::FOLDER_OPEN), false).clicked() {
            app.pick_theme_file(ui.ctx());
        }
    });
}

/// What a theme's card says and shows.
struct ThemeCard<'a> {
    name: &'a str,
    /// The line under the name.
    by: &'a str,
    /// Said when pointed at, if anything.
    tip: &'a str,
    art: ThemeArt<'a>,
}

/// Where a card's picture is from.
enum ThemeArt<'a> {
    /// A built-in theme's own screenshot, by its id.
    Cover(&'a str),
    /// A picture where themes are shared, if the theme has one there.
    Remote(Option<&'a str>),
}

fn theme_card(ui: &mut Ui, p: &crate::preset::Preset, w: f32, selected: bool, accent: Color32) -> egui::Response {
    let by = if p.creators.is_empty() { tr!("extra-built-in").to_owned() } else { tr!("extra-theme-author", name = p.creators.join(", ")) };
    // Just where it comes from, on one small line: the card already has its name and maker.
    let tip = tr!("extra-theme-source", source = p.source.as_str());
    theme_card_of(ui, ThemeCard { name: &p.name, by: &by, tip: &tip, art: ThemeArt::Cover(&p.id) }, w, selected, accent)
}

fn theme_card_of(ui: &mut Ui, card: ThemeCard, w: f32, selected: bool, accent: Color32) -> egui::Response {
    let img_h = (w * 0.625).round();
    let (rect, resp) = ui.allocate_exact_size(vec2(w, img_h + 52.0), Sense::click());
    let resp = named(resp, &tr!("extra-theme-accessible-name", name = card.name)).on_hover_cursor(egui::CursorIcon::PointingHand);
    if !ui.is_rect_visible(rect) {
        return resp;
    }
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.15);
    let s = theme::anim_bool(ui.ctx(), resp.id.with("s"), selected, 0.2);
    let img = Rect::from_min_size(rect.min, vec2(w, img_h));
    let painter = ui.painter();
    painter.rect_filled(rect.expand(6.0), theme::corner(16.0), theme::glass(0.04 * h + 0.06 * s));
    let cover = if let ThemeArt::Cover(id) = card.art { crate::preset::cover(id).map(|bytes| (id, bytes)) } else { None };
    match cover {
        Some((id, bytes)) => {
            egui::Image::from_bytes(format!("bytes://theme-cover/{id}.jpg"), bytes)
                .corner_radius(theme::corner(10.0))
                .paint_at(ui, img);
        }
        None => {
            // The built-in look has no screenshot: a small abstract of it instead.
            painter.rect_filled(img, theme::corner(10.0), Color32::from_rgb(22, 18, 28));
            let c = img.center();
            painter.circle_filled(c - vec2(w * 0.18, 0.0), img_h * 0.42, theme::with_alpha(accent, 0.35));
            painter.circle_filled(c + vec2(w * 0.2, img_h * 0.1), img_h * 0.36, theme::with_alpha(Color32::from_rgb(110, 80, 200), 0.3));
            painter.rect_filled(Rect::from_center_size(c - vec2(w * 0.22, 0.0), Vec2::splat(img_h * 0.42)), 6.0, theme::glass_panel(0.25));
            for (i, len) in [0.34f32, 0.42, 0.28].iter().enumerate() {
                let y = c.y - img_h * 0.12 + i as f32 * img_h * 0.13;
                let a = if i == 1 { 0.9 } else { 0.35 };
                painter.rect_filled(Rect::from_min_size(pos2(c.x - w * 0.02, y), vec2(w * len, img_h * 0.07)), 4.0, theme::with_alpha(Color32::WHITE, a));
            }
            // Over it once it's loaded, cropped to the card: until then, or without one, the abstract.
            if let ThemeArt::Remote(Some(url)) = card.art
                && let Ok(egui::load::TexturePoll::Ready { texture }) = egui::Image::new(url).load_for_size(ui.ctx(), img.size())
            {
                let (have, want) = (texture.size.x / texture.size.y.max(1.0), img.width() / img.height());
                let part = if have > want { vec2(want / have, 1.0) } else { vec2(1.0, have / want.max(f32::EPSILON)) };
                let uv = Rect::from_center_size(pos2(0.5, 0.5), part);
                egui::Image::from_texture(texture).uv(uv).corner_radius(theme::corner(10.0)).paint_at(ui, img);
            }
        }
    }
    if h > 0.0 {
        painter.rect_filled(img, theme::corner(10.0), theme::glass(0.06 * h));
    }
    if s > 0.0 {
        painter.rect_stroke(img.expand(2.0), theme::corner(12.0), egui::Stroke::new(2.5, theme::with_alpha(Color32::WHITE, s)), egui::StrokeKind::Outside);
        let badge = pos2(img.right() - 18.0, img.top() + 18.0);
        painter.circle_filled(badge, 12.0 * s, Color32::WHITE);
        widgets::icon_at(ui, badge, icon::CHECK, 14.0 * s, Color32::from_gray(15));
    }
    let name_y = img.bottom() + 10.0;
    widgets::text_at(ui, pos2(rect.left() + 2.0, name_y), card.name, theme::semibold(14.5), theme::text(), w - 4.0);
    widgets::text_at(ui, pos2(rect.left() + 2.0, name_y + 20.0), card.by, theme::regular(12.0), theme::text_faint(), w - 4.0);
    if card.tip.is_empty() {
        return resp;
    }
    resp.on_hover_ui(|ui| {
        ui.add(egui::Label::new(egui::RichText::new(card.tip).font(theme::regular(12.0)).color(theme::text_dim())).extend());
    })
}

#[cfg(test)]
mod settings_search_tests {
    use super::*;

    #[test]
    fn settings_sheet_rect_rides_the_display_switch() {
        let screen = Rect::from_min_size(pos2(0.0, 0.0), vec2(1200.0, 840.0));
        // PC wide: centred, capped, stopping above the player bar.
        let pc = settings_sheet_rect(screen, 84.0, 44.0, false, 0.0);
        assert!(pc.bottom() <= 840.0 - 84.0 && pc.width() <= 1180.0);
        // Compact: edge to edge, to the window's bottom, under the titlebar.
        let compact = settings_sheet_rect(screen, 84.0, 44.0, false, 1.0);
        assert_eq!(compact.left(), 0.0);
        assert_eq!(compact.right(), 1200.0);
        assert_eq!(compact.bottom(), 840.0);
        assert_eq!(compact.top(), super::super::titlebar::HEIGHT + 8.0);
        // Between them, every edge is between the two displays' edges.
        let mid = settings_sheet_rect(screen, 84.0, 44.0, false, 0.5);
        assert!(mid.left() < pc.left() && mid.left() > compact.left());
        assert!(mid.bottom() > pc.bottom() && mid.bottom() < compact.bottom());
        // A narrow PC window's sheet already runs edge to edge above the
        // bar; only its bottom and top ride the switch.
        let narrow_screen = Rect::from_min_size(pos2(0.0, 0.0), vec2(700.0, 840.0));
        let narrow_pc = settings_sheet_rect(narrow_screen, 84.0, 44.0, true, 0.0);
        assert_eq!(narrow_pc.bottom(), 840.0 - 84.0);
        assert_eq!(settings_sheet_rect(narrow_screen, 84.0, 44.0, true, 1.0).bottom(), 840.0);
    }

    #[test]
    fn lyrics_language_search_ignores_accents_and_accepts_codes() {
        let ro = LyricsLanguage::new("ro", "Română".into());
        let de = LyricsLanguage::new("de", "Germană".into());
        assert!(ro.matches("romana"));
        assert!(ro.matches(&super::super::find::fold("MÂNĂ")));
        assert!(de.matches("germana"));
        assert!(de.matches("de"));
        assert!(de.matches(""));
        assert!(!de.matches("romana"));
    }

    fn words(q: &str) -> Vec<String> {
        q.to_lowercase().split_whitespace().map(str::to_owned).collect()
    }

    #[test]
    fn either_spelling_finds_the_search_bar_and_no_theme() {
        for q in ["centered", "centred", "centred search bar"] {
            assert!(words_match(&words(q), "Appearance", "Centered search bar"), "{q}");
            assert!(!crate::preset::all().iter().any(|p| words_match(&words(q), "Themes", &format!("{} {} {}", p.name, p.creators.join(" "), p.blurb))), "{q}");
        }
        assert!(words_match(&words("color"), "Appearance", "Accent colour"));
        // Half typed, as it's spelt there.
        assert!(words_match(&words("colou"), "Themes", "Album-art colours"));
    }

    /// "mini" isn't found inside "Minimal" in a theme's description, unless it's the word
    /// still being typed. A setting's name still has words inside others.
    #[test]
    fn a_short_word_is_a_whole_word_in_a_theme() {
        let q = words("pill mini player");
        assert!(words_match(&q, "Window", "Pill mini player"));
        assert!(!crate::preset::all().iter().any(|p| theme_match(&q, "Themes", &format!("{} {} {}", p.name, p.creators.join(" "), p.blurb))));
        assert!(theme_match(&words("pill mini"), "Themes", "Minimal dark skin with a pill player bar"));
        assert!(theme_match(&words("tab bar"), "Themes", "Tabs in the top bar"));
        assert!(!theme_match(&words("tab bar"), "Themes", "Table in the top bar"));
        assert!(words_match(&words("auto play"), "Playback", "Autoplay"));
        assert!(words_match(&words("fade length"), "Playback", "Crossfade length"));
        assert!(words_match(&words("速度"), "再生", "再生速度"));
    }

    #[test]
    fn every_word_has_to_be_there_in_any_case() {
        assert!(words_match(&words("Close TRAY"), "Window", "Close to tray"));
        assert!(!words_match(&words("close discord"), "Window", "Close to tray"));
    }

    #[test]
    fn a_section_s_name_counts_for_its_rows() {
        assert!(words_match(&words("network"), "Network", "Test connection"));
        assert!(words_match(&words("network test"), "Network", "Test connection"));
    }

    /// Whether `control` ran for a row, and how much room the section took, while
    /// searching for `q`.
    fn section_with_a_row(q: &str) -> (bool, f32) {
        let ctx = egui::Context::default();
        let (mut ran, mut height) = (false, 0.0);
        let raw = egui::RawInput { screen_rect: Some(Rect::from_min_size(egui::Pos2::ZERO, vec2(800.0, 600.0))), ..Default::default() };
        let mut output = ctx.run_ui(raw, |ui| {
            FILTER.set(SettingsFilter { words: words(q), ..Default::default() });
            let top = ui.cursor().top();
            settings_section(ui, "Window", None, None, |ui| {
                setting_row(ui, "Close to tray", Some("Keeps the music playing."), |_| ran = true);
            });
            height = ui.cursor().top() - top;
            FILTER.take();
        });
        output.textures_delta.clear();
        (ran, height)
    }

    #[test]
    fn a_section_with_nothing_found_takes_no_room() {
        let (ran, height) = section_with_a_row("discord");
        assert!(!ran);
        assert_eq!(height, 0.0);
    }

    #[test]
    fn a_section_with_a_match_shows_it() {
        let (ran, height) = section_with_a_row("music");
        assert!(ran);
        assert!(height > 60.0, "the heading and the row need room, got {height}");
    }

    #[test]
    fn rows_elsewhere_are_never_filtered() {
        // Jam and transfer use the same rows, with no search on their pages.
        assert!(!filtering());
        assert!(filter_hit("anything at all"));
    }
}

#[cfg(test)]
mod album_artist_tests {
    use super::{by_album_artists, row_artists};
    use crate::model::Link;

    fn names(n: &[&str]) -> Vec<Link> {
        n.iter().map(|n| Link { name: (*n).to_owned(), id: None }).collect()
    }

    /// A solo album's songs leave their artists out; a feature and a compilation's song
    /// name theirs. A duo's names in another order are still the album's.
    #[test]
    fn only_songs_by_others_than_the_album_artists_name_them() {
        let album = names(&["Lead"]);
        assert!(by_album_artists(&names(&["Lead"]), &album));
        assert!(!by_album_artists(&names(&["Lead", "Guest"]), &album));
        assert!(!by_album_artists(&names(&["Someone"]), &names(&["Various Artists"])));
        assert!(by_album_artists(&names(&["B", "A"]), &names(&["A", "B"])));
        assert!(!by_album_artists(&names(&["Lead"]), &[]));
        assert!(by_album_artists(&names(&["LEAD"]), &album));
        // Two artists of one name are told apart by their profiles.
        let linked = |id: &str| vec![Link { name: "Nova".to_owned(), id: Some(id.to_owned()) }];
        assert!(by_album_artists(&linked("UC_a"), &linked("UC_a")));
        assert!(!by_album_artists(&linked("UC_b"), &linked("UC_a")));
    }

    /// With the artist column on, an album's rows still have none, a feature's and a
    /// compilation's too; other lists get it.
    #[test]
    fn an_albums_rows_have_no_artist_column_even_when_it_is_on() {
        let album = names(&["Lead"]);
        assert_eq!(row_artists(&names(&["Lead"]), Some(&album), true), (true, false));
        assert_eq!(row_artists(&names(&["Lead", "Guest"]), Some(&album), true), (false, false));
        assert_eq!(row_artists(&names(&["Someone"]), Some(&names(&["Various Artists"])), true), (false, false));
        assert_eq!(row_artists(&names(&["Lead", "Guest"]), None, true), (false, true));
        assert_eq!(row_artists(&names(&["Lead", "Guest"]), None, false), (false, false));
    }
}

#[cfg(test)]
mod eq_preset_tests {
    #[test]
    fn every_equalizer_preset_has_a_message() {
        for (name, _) in &crate::audio::eq::PRESETS {
            assert!(super::eq_preset_message(name).is_some(), "{name}");
        }
    }
}

#[cfg(test)]
mod speed_dial_tests {
    use super::{CARD, CARD_WIDE, Card, Target, Track, speed_dial_columns, speed_dial_rows, speed_dial_two_rows, speed_dial_wide};

    fn item(video: bool) -> Card {
        Card { title: String::new(), subtitle: String::new(), thumbs: Vec::new(), target: Target::Song(Track { video, ..Default::default() }), round: false, links: Vec::new(), album: None }
    }

    fn shelf_width(columns: usize) -> f32 {
        columns as f32 * (CARD + 18.0) - 18.0
    }

    /// Two rows while their columns reach the page's edge, so the shelf pages by as many
    /// cards as two rows show.
    #[test]
    fn two_rows_where_their_columns_fill_the_page() {
        // The account's shelf has 17 cards: nine columns, the last holding one.
        assert_eq!(speed_dial_rows(17, 6), 2);
        assert_eq!(speed_dial_rows(17, 9), 2);
        assert_eq!(speed_dial_rows(20, 10), 2);
    }

    /// A wide page that two rows would leave empty at its end gets one row instead.
    #[test]
    fn one_row_where_two_would_end_short() {
        assert_eq!(speed_dial_rows(20, 11), 1);
        assert_eq!(speed_dial_rows(20, 12), 1);
        // Every card fits in one row.
        assert_eq!(speed_dial_rows(17, 20), 1);
        assert_eq!(speed_dial_rows(1, 6), 1);
    }

    /// With widescreen cards off, or no video in the shelf, the speed dial keeps its
    /// square columns, videos included.
    #[test]
    fn square_columns_unless_widescreen_has_a_video_to_show() {
        let (song, video) = (item(false), item(true));
        assert!(!speed_dial_wide(&[&song, &video, &video], false));
        assert!(!speed_dial_wide(&[&song, &song, &song], true));
        assert!(speed_dial_wide(&[&song, &video, &song], true));
    }

    /// Both rows sit in the same columns, so they scroll as one: one scroller, one offset,
    /// and every page stop is a column's start in the top row and the bottom row alike.
    #[test]
    fn widescreen_rows_share_their_columns() {
        let (song, video) = (item(false), item(true));
        let cards = [&song, &video, &song, &song, &video, &song, &song];
        let columns = speed_dial_columns(&cards, true);
        assert_eq!(columns, [(CARD, vec![0, 2]), (CARD_WIDE, vec![1, 4]), (CARD, vec![3, 5]), (CARD, vec![6])]);
        // Every card is in exactly one column, and every column holds the same shape.
        let mut all: Vec<usize> = columns.iter().flat_map(|(_, s)| s.clone()).collect();
        all.sort_unstable();
        assert_eq!(all, (0..cards.len()).collect::<Vec<_>>());
        for (w, stack) in &columns {
            assert!(stack.iter().all(|&i| super::card_width(cards[i], true) == *w));
        }

        // An unpaired video goes at the end rather than leaving a half-empty column mid-shelf.
        let one_video = [&video, &song, &song, &song, &song];
        assert_eq!(speed_dial_columns(&one_video, true), [(CARD, vec![1, 2]), (CARD, vec![3, 4]), (CARD_WIDE, vec![0])]);
    }

    /// The widescreen speed dial falls back to one row where two would end short.
    #[test]
    fn widescreen_two_rows_only_while_they_reach_the_edge() {
        let widths = [CARD, CARD_WIDE, CARD, CARD, CARD_WIDE, CARD];
        let row = widths.iter().sum::<f32>() + 18.0 * 5.0;
        assert!(speed_dial_two_rows(&widths, shelf_width(6), 18.0));
        assert!(speed_dial_two_rows(&widths, row, 18.0));
        assert!(!speed_dial_two_rows(&widths, shelf_width(9), 18.0));
        assert!(!speed_dial_two_rows(&[CARD_WIDE], shelf_width(6), 18.0));
    }
}

#[cfg(test)]
mod transfer_pick_tests {
    use super::*;

    fn rows(transfer_pick: bool) -> Rows {
        Rows { current: Default::default(), playing: false, accent: Color32::RED, now: 0.0, hide_explicit: false, replays: false, transfer_pick, artist_column: false }
    }

    /// While a transfer match is chosen, a song row picks its song; the header's Play,
    /// Resume and Radio pills don't go through rows, so they still play.
    #[test]
    fn only_a_song_row_picks_a_transfer_match() {
        let track = |id: &str| Track { id: id.into(), ..Track::default() };
        let list = vec![track("a"), track("b")];
        match rows(true).play(Action::Play(list.clone(), 1)) {
            Action::TransferPick(t) => assert_eq!(t.id, "b"),
            _ => panic!("a row picks"),
        }
        match rows(true).play(Action::PlayFound(list.clone(), 0)) {
            Action::TransferPick(t) => assert_eq!(t.id, "a"),
            _ => panic!("a found row picks"),
        }
        assert!(matches!(rows(false).play(Action::Play(list.clone(), 1)), Action::Play(_, 1)));
        assert!(matches!(rows(true).play(Action::Play(vec![], 0)), Action::Play(..)));
        // Not a row: an album's Play, Shuffle and a radio still play.
        assert!(matches!(rows(true).play(Action::PlayCollection(Target::Album("MPRE1".into()), false)), Action::PlayCollection(..)));
        assert!(matches!(rows(true).play(Action::Shuffle(list.clone())), Action::Shuffle(_)));
        assert!(matches!(rows(true).play(Action::Radio(track("a"))), Action::Radio(_)));
    }

    /// A Home or Explore song grid's row picks too, and otherwise starts the song's radio.
    #[test]
    fn a_song_grid_row_picks_a_transfer_match() {
        let t = Track { id: "c".into(), ..Track::default() };
        assert!(matches!(rows(true).open_song(t.clone()), Action::TransferPick(p) if p.id == "c"));
        assert!(matches!(rows(false).open_song(t), Action::Open(Target::Song(p)) if p.id == "c"));
    }
}

#[cfg(test)]
mod collection_duration_tests {
    use super::collection_duration;

    #[test]
    fn uses_seconds_and_minutes_below_an_hour() {
        assert_eq!(collection_duration(39), "39 sec");
        assert_eq!(collection_duration(60), "1 min");
        assert_eq!(collection_duration(256), "4 min, 16 sec");
    }

    #[test]
    fn uses_hours_and_minutes_without_seconds() {
        assert_eq!(collection_duration(3_600), "1 hr");
        assert_eq!(collection_duration(3_600 + 23 * 60 + 59), "1 hr, 23 min");
    }

    #[test]
    fn uses_days_and_hours_without_minutes() {
        assert_eq!(collection_duration(86_400), "1 day");
        assert_eq!(collection_duration(86_400 + 3 * 3_600 + 59 * 60 + 59), "1 day, 3 hr");
        assert_eq!(collection_duration(2 * 86_400 + 3_600), "2 days, 1 hr");
    }

    #[test]
    fn edges_stay_in_the_smaller_unit() {
        assert_eq!(collection_duration(0), "0 sec");
        assert_eq!(collection_duration(59), "59 sec");
        assert_eq!(collection_duration(3_599), "59 min, 59 sec");
        assert_eq!(collection_duration(86_399), "23 hr, 59 min");
        assert_eq!(collection_duration(86_400 + 5 * 60), "1 day");
    }
}

#[cfg(test)]
mod song_grid_tests {
    use std::collections::HashSet;

    use egui::{Color32, Event, Modifiers, PointerButton, Pos2, RawInput, Rect, pos2, vec2};

    use super::{Rows, song_grid};
    use crate::model::Track;
    use crate::ui::{Action, widgets::PlayingSong};

    fn rows(hide_explicit: bool) -> Rows {
        Rows {
            current: PlayingSong::default(),
            playing: false,
            accent: Color32::WHITE,
            now: 0.0,
            hide_explicit,
            replays: false,
            transfer_pick: false,
            artist_column: false,
        }
    }

    fn track(id: &str, explicit: bool) -> Track {
        Track { id: id.into(), title: id.into(), explicit, ..Track::default() }
    }

    fn play_all_center(ctx: &egui::Context, rows_ctx: &Rows, tracks: &[Track], play_all: bool) -> Option<Pos2> {
        let liked = HashSet::new();
        let mut acts = Vec::new();
        let raw = RawInput { screen_rect: Some(Rect::from_min_size(Pos2::ZERO, vec2(900.0, 400.0))), ..Default::default() };
        let mut out = ctx.run_ui(raw, |ui| {
            song_grid(ui, rows_ctx, &liked, &mut acts, "test-shelf", "Song mixes", None, tracks, 4, play_all, false, None);
        });
        out.textures_delta.clear();
        let label = crate::tr!("ui-play-all");
        out.platform_output.accesskit_update.as_ref().and_then(|u| {
            u.nodes.iter().find_map(|(_, node)| {
                (node.label() == Some(label)).then_some(node.bounds()?).map(|b| pos2((b.x0 as f32 + b.x1 as f32) * 0.5, (b.y0 as f32 + b.y1 as f32) * 0.5))
            })
        })
    }

    #[test]
    fn play_all_queues_only_visible_songs_and_skips_podcasts() {
        let ctx = egui::Context::default();
        ctx.enable_accesskit();
        let liked = HashSet::new();
        let tracks = [track("a", false), track("b", true), track("c", false)];
        let rows_ctx = rows(true);

        // First render finds the Play all pill; clicking it queues only the non-explicit songs.
        let center = play_all_center(&ctx, &rows_ctx, &tracks, true).expect("Play all button missing");
        let mut acts = Vec::new();
        for events in [
            vec![Event::PointerMoved(center), Event::PointerButton { pos: center, button: PointerButton::Primary, pressed: true, modifiers: Modifiers::NONE }],
            vec![Event::PointerButton { pos: center, button: PointerButton::Primary, pressed: false, modifiers: Modifiers::NONE }],
        ] {
            let raw = RawInput { screen_rect: Some(Rect::from_min_size(Pos2::ZERO, vec2(900.0, 400.0))), events, ..Default::default() };
            ctx.run_ui(raw, |ui| {
                song_grid(ui, &rows_ctx, &liked, &mut acts, "test-shelf", "Song mixes", None, &tracks, 4, true, false, None);
            }).textures_delta.clear();
        }
        assert_eq!(acts.len(), 1);
        match &acts[0] {
            Action::PlayAll(queued) => {
                let ids: Vec<&str> = queued.iter().map(|t| t.id.as_str()).collect();
                assert_eq!(ids, ["a", "c"]);
            }
            _ => panic!("expected PlayAll"),
        }

        // Podcast episode shelves and shelves with every track hidden don't show Play all.
        assert!(play_all_center(&ctx, &rows_ctx, &tracks, false).is_none());
        assert!(play_all_center(&ctx, &rows_ctx, &[track("b", true)], true).is_none());
    }
}

#[cfg(test)]
mod pinned_device_tests {
    use super::{card_label, pin_choices};
    use crate::audio::OutputDevice;
    use crate::destination::Destination;

    fn card(id: &str, name: &str) -> OutputDevice {
        OutputDevice { id: id.to_owned(), name: name.to_owned() }
    }

    /// A pinned card that's unplugged says so, as Play on does, rather than its name alone:
    /// the system's default plays in its place.
    #[test]
    fn a_card_not_listed_is_not_connected() {
        let listed = [card("a", "Desk Speakers"), card("b", "USB Headset")];
        assert_eq!(card_label("b", "Old name", &listed), Ok("USB Headset".to_owned()));
        let missing = card_label("c", "Studio Monitors", &listed).unwrap_err();
        assert!(missing.contains("Studio Monitors") && missing.contains("not connected"), "{missing}");
        assert!(card_label("c", "", &listed).unwrap_err().contains('?'));
        // Nothing listed (not looked yet, or the system wouldn't say): the saved name.
        assert_eq!(card_label("c", "Studio Monitors", &[]), Ok("Studio Monitors".to_owned()));
    }

    #[test]
    fn a_pin_picker_leaves_out_the_other_pins_card() {
        let listed = [card("a", "Desk Speakers"), card("b", "USB Headset"), card("c", "HDMI")];
        let ids = |other: Option<&super::super::Pin>| pin_choices(&listed, other).map(|d| d.id.as_str()).collect::<Vec<_>>();
        assert_eq!(ids(None), ["a", "b", "c"]);
        assert_eq!(ids(Some(&(Destination::Local(Some("b".into())), "USB Headset".into()))), ["a", "c"]);
        // A pin on something that isn't a listed card hides nothing.
        assert_eq!(ids(Some(&(Destination::Local(None), String::new()))), ["a", "b", "c"]);
    }

    #[test]
    fn library_tabs_promotes_downloads_and_excludes_history() {
        use super::super::LibTab;
        let without = super::library_tabs(false);
        assert_eq!(without, vec![LibTab::Playlists, LibTab::Saved, LibTab::Songs, LibTab::Albums, LibTab::Artists, LibTab::Downloads, LibTab::Uploads]);
        assert!(!without.contains(&LibTab::History));
        let with = super::library_tabs(true);
        assert_eq!(with, vec![LibTab::Playlists, LibTab::Saved, LibTab::Songs, LibTab::Albums, LibTab::Artists, LibTab::Downloads, LibTab::Podcasts, LibTab::Uploads]);
        assert!(!with.contains(&LibTab::History));
    }

    #[test]
    fn speed_dial_mobile_3x3_paging_caps_at_three_pages_with_shuffle_slot() {
        assert_eq!(super::compact_speed_dial_pages(0, 3), 1);
        assert_eq!(super::compact_speed_dial_pages(8, 3), 1); // 8 + shuffle = 9
        assert_eq!(super::compact_speed_dial_pages(9, 3), 2); // 9 + shuffle = 10 -> 2 pages
        assert_eq!(super::compact_speed_dial_pages(17, 3), 2); // 17 + shuffle = 18
        assert_eq!(super::compact_speed_dial_pages(18, 3), 3); // 18 + shuffle = 19 -> 3 pages
        assert_eq!(super::compact_speed_dial_pages(26, 3), 3); // 26 + shuffle = 27
        assert_eq!(super::compact_speed_dial_pages(40, 3), 3); // capped at 26 + shuffle = 27
    }

    #[test]
    fn dice_dots_sit_on_the_diagonal_at_the_phone_ratios() {
        let r = egui::Rect::from_min_size(egui::pos2(10.0, 20.0), egui::Vec2::splat(100.0));
        let dots = super::dice_dots(r);
        assert_eq!(dots[0].0, egui::pos2(36.0, 46.0));
        assert_eq!(dots[1].0, egui::pos2(60.0, 70.0));
        assert_eq!(dots[2].0, egui::pos2(84.0, 94.0));
        for (_, radius) in dots {
            assert!((radius - 10.5).abs() < 0.001);
        }
        // The ratios hold at another tile size.
        let small = super::dice_dots(egui::Rect::from_min_size(egui::pos2(0.0, 0.0), egui::Vec2::splat(40.0)));
        assert!((small[1].1 - 4.2).abs() < 0.001);
    }

    #[test]
    fn compact_artist_geom_keeps_margins_and_shelf_side_at_every_width() {
        for w in [360.0, 440.0, 600.0, 900.0] {
            let g = super::compact_artist_geom(w, true);
            assert_eq!(g.pad, 14.0);
            assert_eq!(g.content_w, w - 28.0);
            assert_eq!(g.shelf_side, super::compact_home_layout(g.content_w).shelf_side);
            assert!(g.shelf_side > 0.0 && g.shelf_side <= g.content_w);
        }
        // Non-Compact is unchanged: no added margin, CARD shelves.
        let g = super::compact_artist_geom(900.0, false);
        assert_eq!((g.pad, g.content_w, g.shelf_side), (0.0, 900.0, super::CARD));
    }

    #[test]
    fn compact_home_layout_caps_tiles_and_adds_columns_at_the_planned_boundaries() {
        // (available width, columns, tile side, grid width, shelf side)
        for (avail, columns, tile, grid, shelf) in [
            (328.0, 3, 104.0, 328.0, 130.0),
            (392.0, 3, 125.0, 391.0, 156.25),
            (623.0, 3, 180.0, 556.0, 225.0),
            (624.0, 4, 150.0, 624.0, 187.5),
            (743.0, 4, 179.0, 740.0, 223.75),
            (744.0, 4, 180.0, 744.0, 225.0),
            (781.0, 4, 180.0, 744.0, 225.0),
            (782.0, 5, 150.0, 782.0, 187.5),
            (931.0, 5, 179.0, 927.0, 223.75),
            (932.0, 5, 180.0, 932.0, 225.0),
            (939.0, 5, 180.0, 932.0, 225.0),
            (940.0, 6, 150.0, 940.0, 187.5),
            (986.0, 6, 157.0, 982.0, 196.25),
        ] {
            let layout = super::compact_home_layout(avail);
            assert_eq!((layout.columns, layout.tile, layout.grid_w, layout.shelf_side), (columns, tile, grid, shelf), "avail={avail}");
            assert_eq!(layout.shelf_side, layout.tile * 1.25, "avail={avail}");
        }
        for avail in (240..=1400).step_by(7) {
            let layout = super::compact_home_layout(avail as f32);
            assert!(layout.columns >= 3, "avail={avail}");
            assert!(layout.tile <= 180.0, "avail={avail} tile={}", layout.tile);
            assert!(layout.grid_w <= avail as f32, "avail={avail} grid={}", layout.grid_w);
            assert!(layout.shelf_side <= 225.0, "avail={avail} shelf={}", layout.shelf_side);
        }
    }

    #[test]
    fn compact_speed_dial_pages_follow_columns_without_growing_past_27_slots() {
        for (items, columns, pages) in [
            (0, 3, 1),
            (8, 3, 1),
            (9, 3, 2),
            (17, 3, 2),
            (18, 3, 3),
            (26, 3, 3),
            (40, 3, 3),
            (26, 4, 3),
            (26, 5, 2),
            (26, 6, 2),
            (26, 9, 1),
        ] {
            assert_eq!(super::compact_speed_dial_pages(items, columns), pages, "items={items} columns={columns}");
        }
        // Candidate shortage ends after the shuffle slot: no blank tiles are invented.
        assert_eq!(super::compact_speed_dial_rows(3, 4, 1), 1);
        assert_eq!(super::compact_speed_dial_rows(5, 4, 1), 2);
        assert_eq!(super::compact_speed_dial_rows(12, 4, 1), 3);
        assert_eq!(super::compact_speed_dial_rows(13, 4, 2), 3);
    }

    #[test]
    fn compact_home_card_sizes_keep_square_round_and_wide_shapes() {
        let song = super::Card { title: String::new(), subtitle: String::new(), thumbs: Vec::new(), target: super::Target::Song(super::Track::default()), round: false, links: Vec::new(), album: None };
        let video = super::Card { target: super::Target::Song(super::Track { video: true, ..Default::default() }), ..song.clone() };
        let artist = super::Card { round: true, ..video.clone() };
        assert_eq!(super::compact_card_size(&song, true, 148.75), egui::vec2(148.75, 148.75));
        assert_eq!(super::compact_card_size(&video, false, 187.5), egui::vec2(187.5, 187.5));
        assert_eq!(super::compact_card_size(&video, true, 225.0), egui::vec2(400.0, 225.0));
        assert_eq!(super::compact_card_size(&artist, true, 225.0), egui::vec2(225.0, 225.0));
    }

    #[test]
    fn compact_tile_scrim_keeps_its_start_and_bottom_alpha() {
        let tile = egui::Rect::from_min_size(egui::pos2(10.0, 20.0), egui::Vec2::splat(180.0));
        let (ys, alpha) = super::compact_tile_scrim(tile);
        assert!((ys.min - 106.4).abs() < 0.001 && ys.max == 200.0, "{ys:?}");
        assert_eq!(alpha, 195.0 / 255.0);
        assert_eq!(super::COMPACT_TILE_RADIUS, 10.0);
    }

    #[test]
    fn tab_swipe_axis_lock_needs_12pt_and_ratio_1_5() {
        use super::CompactDragAxis::*;
        // Just under the lock distance, however horizontal.
        assert_eq!(super::compact_drag_axis(egui::vec2(-11.9, 0.0), true), Pending);
        // Exactly 12pt with the ratio beaten locks.
        assert_eq!(super::compact_drag_axis(egui::vec2(-12.0, 7.9), true), TabSwipe);
        // 12pt but the ratio is not beaten (12 is not > 8 * 1.5): still pending.
        assert_eq!(super::compact_drag_axis(egui::vec2(-12.0, 8.0), true), Pending);
        // Vertical dominance locks vertical under the existing rule.
        assert_eq!(super::compact_drag_axis(egui::vec2(-10.0, 13.0), true), Vertical);
        // A diagonal satisfying neither stays pending.
        assert_eq!(super::compact_drag_axis(egui::vec2(-20.0, 15.0), true), Pending);
        // Without a tab swipe (sub-route / nested region) the old yield applies.
        assert_eq!(super::compact_drag_axis(egui::vec2(-20.0, 0.0), false), Yield);
        assert_eq!(super::compact_drag_axis(egui::vec2(0.0, 20.0), false), Vertical);
        assert_eq!(super::compact_drag_axis(egui::vec2(-5.0, 0.0), false), Pending);
    }

    #[test]
    fn tab_swipe_confirm_distance_flick_and_ends() {
        // Width 400: distance confirmation at exactly 100pt (25%).
        assert_eq!(super::tab_swipe_target(0, -99.9, 400.0, 0.0), None);
        assert_eq!(super::tab_swipe_target(0, -100.0, 400.0, 0.0), Some(1));
        assert_eq!(super::tab_swipe_target(1, 100.0, 400.0, 0.0), Some(0));
        assert_eq!(super::tab_swipe_target(1, -100.0, 400.0, 0.0), Some(2));
        // Flick: 499 does not confirm, 500 and 501 do, under the distance.
        assert_eq!(super::tab_swipe_target(0, -40.0, 400.0, -499.0), None);
        assert_eq!(super::tab_swipe_target(0, -40.0, 400.0, -500.0), Some(1));
        assert_eq!(super::tab_swipe_target(0, -40.0, 400.0, -501.0), Some(1));
        // Speed against the travel never flick-confirms, however fast.
        assert_eq!(super::tab_swipe_target(0, -40.0, 400.0, 900.0), None);
        assert_eq!(super::tab_swipe_target(2, 40.0, 400.0, -900.0), None);
        // A flick still needs the axis-lock travel.
        assert_eq!(super::tab_swipe_target(0, -11.9, 400.0, -900.0), None);
        // Ends never wrap, by distance or flick.
        assert_eq!(super::tab_swipe_target(0, 200.0, 400.0, 900.0), None);
        assert_eq!(super::tab_swipe_target(2, -200.0, 400.0, -900.0), None);
    }

    #[test]
    fn tab_swipe_rubber_band_caps_at_24pt_at_the_ends() {
        assert_eq!(super::tab_swipe_display_dx_with_base(0, 0.0, 10.0), 4.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(0, 0.0, 60.0), 24.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(0, 0.0, 400.0), 24.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(2, 0.0, -400.0), -24.0);
        // Towards a neighbour the page follows in full.
        assert_eq!(super::tab_swipe_display_dx_with_base(0, 0.0, -400.0), -400.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(1, 0.0, 400.0), 400.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(1, 0.0, -400.0), -400.0);
    }

    #[test]
    fn tab_swipe_velocity_uses_the_last_100ms_and_needs_samples() {
        // Steady -600pt/s over the window.
        let samples = [(0.90, 160.0), (0.95, 130.0)];
        assert!((super::tab_swipe_velocity(&samples, 1.0, 100.0) - -600.0).abs() < 0.1);
        // Movement before the window does not count.
        let samples = [(0.50, 400.0), (0.95, 130.0)];
        assert!((super::tab_swipe_velocity(&samples, 1.0, 100.0) - -600.0).abs() < 0.1);
        // No samples, or samples spanning under half the window: no flick.
        assert_eq!(super::tab_swipe_velocity(&[], 1.0, 100.0), 0.0);
        assert_eq!(super::tab_swipe_velocity(&[(0.99, 130.0)], 1.0, 100.0), 0.0);
        assert_eq!(super::tab_swipe_velocity(&[(0.97, 130.0)], 1.0, 100.0), 0.0);
        // Samples spanning under 50ms (half the window) are speed 0, so a
        // quick grab-and-release can only confirm by distance; exactly 50ms
        // of span is measured.
        assert_eq!(super::tab_swipe_velocity(&[(0.951, 130.0)], 1.0, 100.0), 0.0);
        assert!((super::tab_swipe_velocity(&[(0.95, 130.0)], 1.0, 100.0) - -600.0).abs() < 0.1);
        // Held still then released: speed near zero.
        let samples = [(0.90, 100.0), (0.95, 100.0)];
        assert_eq!(super::tab_swipe_velocity(&samples, 1.0, 100.0), 0.0);
    }

    #[test]
    fn tab_swipe_settle_eases_to_zero() {
        assert_eq!(super::tab_swipe_settle_dx(-80.0, 0.0, 0.24), -80.0);
        assert_eq!(super::tab_swipe_settle_dx(-80.0, 0.24, 0.24), 0.0);
        assert_eq!(super::tab_swipe_settle_dx(-80.0, 1.0, 0.24), 0.0);
        assert_eq!(super::tab_swipe_settle_dx(-80.0, 0.0, 0.0), 0.0);
        let mid = super::tab_swipe_settle_dx(-80.0, 0.12, 0.24);
        assert!(mid < 0.0 && mid > -80.0, "mid={mid}");
    }

    #[test]
    fn tab_swipe_regrab_during_settle_neither_confirms_nor_jumps() {
        // Grabbed mid-incoming at -300 on the middle tab, then dragged only
        // the 12pt axis lock: the grabbed offset must not confirm a switch.
        // It settles back from, and the release frame shows, the visual
        // offset -312.
        let (target, from, release_dx) = super::tab_swipe_release(1, -300.0, -12.0, 400.0, 0.0);
        assert_eq!(target, None);
        assert_eq!(from, -312.0);
        assert_eq!(release_dx, -312.0);
        // Same at an end: grabbed at the rubber band's 20pt, 12pt more
        // settles back from the 24pt cap, not from a crushed 12.8pt.
        let (target, from, release_dx) = super::tab_swipe_release(0, 20.0, 12.0, 400.0, 0.0);
        assert_eq!(target, None);
        assert_eq!(from, 24.0);
        assert_eq!(release_dx, 24.0);
        // Grabbed far out while the first tab was still settling in: a
        // small end-ward drag neither switches nor snaps to the cap.
        let (target, from, release_dx) = super::tab_swipe_release(0, 200.0, 12.0, 400.0, 0.0);
        assert_eq!(target, None);
        assert_eq!(from, 200.0);
        assert_eq!(release_dx, 200.0);
        // A flick-speed release after a 12pt re-grab still confirms by
        // flick, as any locked drag does; the base alone never does. The
        // old page visually sits at -312, so the incoming tab (adjacent to
        // it) settles in from -312 + 400 = 88, while the release frame
        // still shows the old page at -312.
        let (target, from, release_dx) = super::tab_swipe_release(1, -300.0, -12.0, 400.0, -600.0);
        assert_eq!(target, Some(2));
        assert_eq!(from, 88.0);
        assert_eq!(release_dx, -312.0);
        // Confirmation by this drag's own distance works whatever the base:
        // grabbed at +50 and dragged -100, the old page visually sits at
        // -50, so the incoming tab settles in from -50 + 400 = 350 (not
        // from the drag travel alone, 300), and the release frame still
        // shows the old page at -50.
        let (target, from, release_dx) = super::tab_swipe_release(0, 50.0, -100.0, 400.0, 0.0);
        assert_eq!(target, Some(1));
        assert_eq!(from, 350.0);
        assert_eq!(release_dx, -50.0);
    }

    #[test]
    fn tab_swipe_confirmed_settle_is_clamped_to_the_incoming_side() {
        // No grabbed base: the settle starts one page width from the
        // visual offset, and the release frame shows the visual offset.
        let (target, from, release_dx) = super::tab_swipe_release(0, 0.0, -100.0, 400.0, 0.0);
        assert_eq!((target, from, release_dx), (Some(1), 300.0, -100.0));
        // Dragged exactly a page width: the incoming tab is already home.
        let (target, from, release_dx) = super::tab_swipe_release(0, 0.0, -400.0, 400.0, 0.0);
        assert_eq!((target, from, release_dx), (Some(1), 0.0, -400.0));
        // Dragged past a page width: clamped to 0, never negative (the
        // incoming tab must not start past its resting place).
        let (target, from, release_dx) = super::tab_swipe_release(0, 0.0, -500.0, 400.0, 0.0);
        assert_eq!((target, from, release_dx), (Some(1), 0.0, -500.0));
        // Grabbed base brings the visual offset back to exactly 0 at
        // release: the incoming tab starts a full width out, the boundary
        // of the incoming range.
        let (target, from, release_dx) = super::tab_swipe_release(1, 12.0, -12.0, 400.0, -600.0);
        assert_eq!((target, from, release_dx), (Some(2), 400.0, 0.0));
        // Grabbed far towards the incoming side and flicked: clamped to a
        // full width out, never further.
        let (target, from, release_dx) = super::tab_swipe_release(1, 300.0, -12.0, 400.0, -600.0);
        assert_eq!((target, from, release_dx), (Some(2), 400.0, 288.0));
        // The mirror image dragging right: settle range -400..=0.
        let (target, from, release_dx) = super::tab_swipe_release(2, -50.0, 100.0, 400.0, 0.0);
        assert_eq!((target, from, release_dx), (Some(1), -350.0, 50.0));
        let (target, from, release_dx) = super::tab_swipe_release(1, 0.0, 400.0, 400.0, 0.0);
        assert_eq!((target, from, release_dx), (Some(0), 0.0, 400.0));
        let (target, from, release_dx) = super::tab_swipe_release(1, 0.0, 500.0, 400.0, 0.0);
        assert_eq!((target, from, release_dx), (Some(0), 0.0, 500.0));
        let (target, from, release_dx) = super::tab_swipe_release(1, -12.0, 12.0, 400.0, 600.0);
        assert_eq!((target, from, release_dx), (Some(0), -400.0, 0.0));
        let (target, from, release_dx) = super::tab_swipe_release(1, -300.0, 12.0, 400.0, 600.0);
        assert_eq!((target, from, release_dx), (Some(0), -400.0, -288.0));
    }

    #[test]
    fn drag_origin_is_taken_only_on_the_press_frame_inside_the_region() {
        // The call sites only consult this while no origin is held, exactly
        // as `step` does here; an origin, once taken, never moves.
        let step = |origin: Option<egui::Pos2>, pressed: bool, p: egui::Pos2, rect: egui::Rect| {
            origin.or_else(|| super::drag_origin_on_press(pressed, p, rect))
        };
        let page = egui::Rect::from_min_size(egui::pos2(0.0, 0.0), egui::vec2(420.0, 840.0));
        let tile = egui::Rect::from_min_size(egui::pos2(10.0, 200.0), egui::vec2(400.0, 300.0));

        // Press above the tile grid and drag horizontally into it: the
        // page (tab swipe) takes its origin at the press, the tile pager
        // never takes one, so the tile page cannot move or change and only
        // the tab swipe owns the gesture.
        let mut page_origin = step(None, true, egui::pos2(210.0, 150.0), page);
        let mut tile_origin = step(None, true, egui::pos2(210.0, 150.0), tile);
        for p in [egui::pos2(150.0, 300.0), egui::pos2(90.0, 300.0), egui::pos2(30.0, 300.0)] {
            page_origin = step(page_origin, false, p, page);
            tile_origin = step(tile_origin, false, p, tile);
        }
        assert_eq!(page_origin, Some(egui::pos2(210.0, 150.0)));
        assert_eq!(tile_origin, None);

        // Press outside the page and drag in: neither the page drag (so no
        // tab swipe) nor the tile pager starts mid-gesture.
        let mut page_origin = step(None, true, egui::pos2(-20.0, 400.0), page);
        let mut tile_origin = step(None, true, egui::pos2(-20.0, 400.0), tile);
        for p in [egui::pos2(100.0, 400.0), egui::pos2(200.0, 400.0)] {
            page_origin = step(page_origin, false, p, page);
            tile_origin = step(tile_origin, false, p, tile);
        }
        assert_eq!(page_origin, None);
        assert_eq!(tile_origin, None);

        // A press that started inside the tile grid takes the tile origin
        // on the press frame and keeps it while dragging.
        let mut tile_origin = step(None, true, egui::pos2(210.0, 300.0), tile);
        tile_origin = step(tile_origin, false, egui::pos2(120.0, 300.0), tile);
        assert_eq!(tile_origin, Some(egui::pos2(210.0, 300.0)));

        // Already down when the region is first seen (no press frame
        // inside it): no origin, however far inside the pointer is.
        assert_eq!(super::drag_origin_on_press(false, egui::pos2(210.0, 300.0), tile), None);
        assert_eq!(super::drag_origin_on_press(true, egui::pos2(210.0, 300.0), tile), Some(egui::pos2(210.0, 300.0)));
    }

    #[test]
    fn tab_swipe_display_with_base_is_continuous_at_the_ends() {
        // Zero drag keeps the grabbed offset exactly, at either end.
        assert_eq!(super::tab_swipe_display_dx_with_base(0, 20.0, 0.0), 20.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(2, -20.0, 0.0), -20.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(0, 200.0, 0.0), 200.0);
        // Dragging further past the end never moves the page backwards.
        let mut prev = super::tab_swipe_display_dx_with_base(0, 20.0, 0.0);
        for step in 1..=60 {
            let dx = super::tab_swipe_display_dx_with_base(0, 20.0, step as f32);
            assert!(dx >= prev && dx <= 24.0, "step={step} dx={dx} prev={prev}");
            prev = dx;
        }
        // Dragging back follows in full, and crossing zero into the end
        // direction rubber-bands only the part past zero.
        assert_eq!(super::tab_swipe_display_dx_with_base(0, 20.0, -5.0), 15.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(0, -50.0, 50.0), 0.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(0, -50.0, 80.0), 12.0);
        assert_eq!(super::tab_swipe_display_dx_with_base(2, -20.0, -12.0), -24.0);
    }

    #[test]
    fn tab_swipe_start_excludes_top_and_bottom_chrome() {
        let rect = egui::Rect::from_min_size(egui::pos2(0.0, 0.0), egui::vec2(420.0, 840.0));
        let insets = [90.0, 80.0];
        let at = |y: f32| super::tab_swipe_start_allowed(Some(0), false, egui::pos2(210.0, y), rect, insets);
        // On the glass top bar: no start. Just below it: start.
        assert!(!at(0.0));
        assert!(!at(89.9));
        assert!(at(90.0));
        // On the bottom chrome: no start. Just above it: start.
        assert!(at(760.0));
        assert!(!at(760.1));
        assert!(!at(839.0));
        // Sub-routes and nested horizontal regions never start one.
        assert!(!super::tab_swipe_start_allowed(None, false, egui::pos2(210.0, 400.0), rect, insets));
        assert!(!super::tab_swipe_start_allowed(Some(0), true, egui::pos2(210.0, 400.0), rect, insets));
    }

    #[test]
    fn tab_swipe_release_click_never_fires_and_the_next_tap_does() {
        use egui::{Event, Modifiers, PointerButton, RawInput, pos2, vec2};
        let ctx = egui::Context::default();
        // The guarantee rests on this ordering: a locked swipe has always
        // travelled further than egui allows a click to travel.
        assert!(
            super::TAB_SWIPE_AXIS_LOCK_PT > ctx.options(|o| o.input_options.max_click_dist),
            "axis lock must exceed egui's max_click_dist"
        );
        let clicks = std::cell::Cell::new(0);
        let mut time = 0.0;
        let mut frame = |events: Vec<Event>| {
            let raw = RawInput {
                screen_rect: Some(egui::Rect::from_min_size(pos2(0.0, 0.0), vec2(400.0, 400.0))),
                time: Some(time),
                predicted_dt: 1.0 / 60.0,
                events,
                ..Default::default()
            };
            time += 1.0 / 60.0;
            let mut out = ctx.run_ui(raw, |ui| {
                let resp = ui.interact(
                    egui::Rect::from_min_size(pos2(0.0, 0.0), vec2(400.0, 400.0)),
                    egui::Id::unique("tab-swipe-click-probe"),
                    egui::Sense::click(),
                );
                if resp.clicked() {
                    clicks.set(clicks.get() + 1);
                }
            });
            out.textures_delta.clear();
        };
        let button = |p, pressed| Event::PointerButton { pos: p, button: PointerButton::Primary, pressed, modifiers: Modifiers::NONE };
        frame(vec![]); // register the probe widget
        // A locked tab swipe: press, travel past the 12pt axis lock, release.
        frame(vec![Event::PointerMoved(pos2(200.0, 200.0)), button(pos2(200.0, 200.0), true)]);
        frame(vec![Event::PointerMoved(pos2(188.0, 200.0))]);
        frame(vec![Event::PointerMoved(pos2(160.0, 200.0))]);
        frame(vec![button(pos2(160.0, 200.0), false)]);
        assert_eq!(clicks.get(), 0, "the swipe release must not click the page");
        // The next ordinary tap clicks normally.
        frame(vec![Event::PointerMoved(pos2(200.0, 200.0)), button(pos2(200.0, 200.0), true)]);
        frame(vec![button(pos2(200.0, 200.0), false)]);
        assert_eq!(clicks.get(), 1, "the next tap must click");
    }

    #[test]
    fn compact_vertical_lock_and_pull_to_refresh_threshold() {
        assert!(super::compact_vertical_lock(egui::vec2(10.0, 12.0)));
        assert!(!super::compact_vertical_lock(egui::vec2(10.0, 11.9)));
        assert!(!super::compact_pull_refresh_triggered(63.9));
        assert!(super::compact_pull_refresh_triggered(64.0));
    }
    #[test]
    fn settings_nav_geometry_parallaxes_dims_and_shadows() {
        let at = |t| super::settings_nav_geometry(420.0, t);
        let start = at(0.0);
        assert_eq!(start.list_dx, 0.0);
        assert_eq!(start.page_dx, 420.0);
        assert_eq!(start.list_dim, 0.0);
        assert_eq!(start.list_title_alpha, 1.0);
        assert_eq!(start.page_title_alpha, 0.0);
        let mid = at(0.5);
        assert_eq!(mid.list_dx, -70.0);
        assert_eq!(mid.page_dx, 210.0);
        assert!(mid.list_dim > 0.0 && mid.list_dim < 0.28);
        assert!(mid.page_shadow > 0.0 && mid.page_shadow < 0.30);
        // The back button's slide is short: it stays inside the header and
        // pressable through the whole transition, in both directions.
        for t in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let g = at(t);
            assert!((0.0..=64.0).contains(&g.page_title_dx), "t={t}");
            assert!((-48.0..=0.0).contains(&g.list_title_dx), "t={t}");
        }
        let end = at(1.0);
        assert_eq!(end.list_dx, -140.0);
        assert_eq!(end.page_dx, 0.0);
        assert_eq!(end.page_shadow, 0.0);
        assert_eq!(end.page_title_alpha, 1.0);
        // Out-of-range values clamp instead of overshooting.
        assert_eq!(at(1.5), end);
        assert_eq!(at(-0.5), start);
    }

    #[test]
    fn settings_nav_snaps_on_open_narrowing_and_search() {
        // Opening (a category opened directly): snap, no double slide.
        assert!(super::settings_nav_snap(false, true, false, false));
        // Just became narrow: snap.
        assert!(super::settings_nav_snap(true, false, false, false));
        // Filtering, and leaving a search: snap.
        assert!(super::settings_nav_snap(true, true, true, false));
        assert!(super::settings_nav_snap(true, true, false, true));
        // List <-> category while open and narrow: animate.
        assert!(!super::settings_nav_snap(true, true, false, false));
    }

    #[test]
    fn settings_drag_scroll_is_compact_only() {
        let source = super::settings_scroll_source(true).expect("Compact drag-scrolls");
        assert_eq!(source.drag, egui::scroll_area::DragScroll::Always);
        assert!(source.mouse_wheel);
        assert!(!source.scroll_bar);
        // Medium's narrow window and Wide keep egui's default source.
        assert!(super::settings_scroll_source(false).is_none());
    }

    #[test]
    fn settings_cursor_drag_scrolls_without_stealing_child_controls() {
        use egui::{Event, Modifiers, PointerButton, RawInput, Rect, Sense, pos2, vec2};
        let ctx = egui::Context::default();
        let offset = std::cell::Cell::new(0.0f32);
        let row_clicks = std::cell::Cell::new(0);
        let slider = std::cell::Cell::new(10.0f32);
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
                let area = super::settings_drag_scroll(egui::ScrollArea::vertical().id_salt("settings-drag-probe").auto_shrink(false), true);
                let out = area.show(ui, |ui| {
                    let mut v = slider.get();
                    super::slider_track(ui, &mut v, (0.0, 100.0, 1.0), None, 300.0, "probe");
                    slider.set(v);
                    let (row, resp) = ui.allocate_exact_size(vec2(400.0, 44.0), Sense::click());
                    let _ = row;
                    if resp.clicked() {
                        row_clicks.set(row_clicks.get() + 1);
                    }
                    ui.allocate_space(vec2(400.0, 1200.0));
                });
                offset.set(out.state.clamped_offset().y);
            });
            out.textures_delta.clear();
        };
        let button = |p, pressed| Event::PointerButton { pos: p, button: PointerButton::Primary, pressed, modifiers: Modifiers::NONE };
        frame(vec![]); // register the probe widgets
        // Dragging the slider moves the slider, not the page.
        frame(vec![Event::PointerMoved(pos2(50.0, 13.0)), button(pos2(50.0, 13.0), true)]);
        frame(vec![Event::PointerMoved(pos2(250.0, 13.0))]);
        frame(vec![button(pos2(250.0, 13.0), false)]);
        assert!(slider.get() > 50.0, "slider took the drag: {}", slider.get());
        assert_eq!(offset.get(), 0.0, "the page did not scroll under the slider");
        // Dragging the body scrolls it, and the row under the press does
        // not click on release.
        frame(vec![Event::PointerMoved(pos2(200.0, 60.0)), button(pos2(200.0, 60.0), true)]);
        frame(vec![Event::PointerMoved(pos2(200.0, 10.0))]);
        frame(vec![Event::PointerMoved(pos2(200.0, -40.0))]);
        frame(vec![button(pos2(200.0, -40.0), false)]);
        assert!(offset.get() > 50.0, "cursor drag scrolled: {}", offset.get());
        assert_eq!(row_clicks.get(), 0, "the drag release must not click the row");
    }

    /// The list and the page keep their scroll offsets across the narrow
    /// transition: landed, moving (both drawn, disabled, translated), landed
    /// again, and back — including re-entering a page that was scrolled.
    /// The probes keep the production shape (fixed screen scope, then the
    /// search/nav or column child, then the production scroll area), which
    /// is where the IDs used to change.
    #[test]
    fn settings_scroll_offsets_survive_the_narrow_transition() {
        use egui::{RawInput, Rect, pos2, vec2};

        fn show_list(ui: &mut egui::Ui, below: Rect, dx: f32, moving: bool, seed: Option<f32>) -> f32 {
            let rect = below.translate(vec2(dx, 0.0));
            let mut screen = super::settings_screen_ui(ui, rect, below, super::SETTINGS_LIST_SCOPE);
            if moving {
                screen.visuals_mut().disabled_alpha = 1.0;
                screen.disable();
            }
            // `settings_list_screen`'s shape: the search child, then the nav child.
            let mut search = screen.new_child(
                egui::UiBuilder::new().max_rect(rect.shrink2(vec2(16.0, 12.0))).layout(egui::Layout::top_down(egui::Align::Min)),
            );
            search.set_clip_rect(below.intersect(screen.clip_rect()));
            search.allocate_space(vec2(300.0, super::SETTINGS_SEARCH_H));
            let rest = rect.with_min_y(search.min_rect().bottom() + 6.0);
            let mut nav = screen.new_child(egui::UiBuilder::new().max_rect(rest.shrink2(vec2(10.0, 0.0))));
            nav.set_clip_rect(below.intersect(screen.clip_rect()));
            let mut area = super::settings_nav_scroll_area(true);
            if let Some(y) = seed {
                area = area.vertical_scroll_offset(y);
            }
            area.show(&mut nav, |ui| {
                ui.allocate_space(vec2(300.0, 2000.0));
            })
            .state
            .clamped_offset()
            .y
        }

        fn show_page(ui: &mut egui::Ui, below: Rect, dx: f32, moving: bool, seed: Option<f32>) -> f32 {
            let rect = below.translate(vec2(dx, 0.0));
            let mut screen = super::settings_screen_ui(ui, rect, below, super::SETTINGS_PAGE_SCOPE);
            if moving {
                screen.visuals_mut().disabled_alpha = 1.0;
                screen.disable();
            }
            // `settings_body`'s shape: the column child, then the scroll area.
            let mut area = super::settings_body_scroll_area(Some("Playback"), true);
            if let Some(y) = seed {
                area = area.vertical_scroll_offset(y);
            }
            let mut column = screen.new_child(egui::UiBuilder::new().max_rect(rect).layout(egui::Layout::top_down(egui::Align::Min)));
            column.set_clip_rect(rect.intersect(screen.clip_rect()));
            area.show_viewport(&mut column, |ui, _viewport| {
                ui.allocate_space(vec2(300.0, 2000.0));
            })
            .state
            .clamped_offset()
            .y
        }

        let ctx = egui::Context::default();
        let below = Rect::from_min_max(pos2(0.0, 100.0), pos2(420.0, 700.0));
        let list_off = std::cell::Cell::new(0.0f32);
        let page_off = std::cell::Cell::new(0.0f32);
        let mut time = 0.0;
        // `mode`: the landed list, the landed page, or both moving at t = 0.5.
        let mut frame = |mode: &str, seed_list: Option<f32>, seed_page: Option<f32>| {
            let raw = RawInput {
                screen_rect: Some(Rect::from_min_size(pos2(0.0, 0.0), vec2(420.0, 700.0))),
                time: Some(time),
                predicted_dt: 1.0 / 60.0,
                ..Default::default()
            };
            time += 1.0 / 60.0;
            let mut out = ctx.run_ui(raw, |ui| match mode {
                "list" => list_off.set(show_list(ui, below, 0.0, false, seed_list)),
                "page" => page_off.set(show_page(ui, below, 0.0, false, seed_page)),
                _ => {
                    list_off.set(show_list(ui, below, -70.0, true, seed_list));
                    page_off.set(show_page(ui, below, 210.0, true, seed_page));
                }
            });
            out.textures_delta.clear();
        };

        // The list, scrolled, then the transition out and the page landing.
        frame("list", Some(300.0), None);
        assert_eq!(list_off.get(), 300.0, "the landed list is scrolled");
        frame("moving", None, None);
        assert_eq!(list_off.get(), 300.0, "the list keeps its offset mid-transition");
        frame("page", None, Some(500.0));
        assert_eq!(page_off.get(), 500.0, "the landed page is scrolled");
        frame("page", None, None);
        assert_eq!(page_off.get(), 500.0, "the page keeps its offset landed");
        // Back to the list: both offsets ride through the transition, the
        // list lands where it was, and re-entering finds the page as left.
        frame("moving", None, None);
        assert_eq!((list_off.get(), page_off.get()), (300.0, 500.0), "both keep their offsets mid-transition");
        frame("list", None, None);
        assert_eq!(list_off.get(), 300.0, "the list lands where it was scrolled to");
        frame("moving", None, None);
        assert_eq!((list_off.get(), page_off.get()), (300.0, 500.0), "re-entering keeps both offsets");
        frame("page", None, None);
        assert_eq!(page_off.get(), 500.0, "the page lands where it was scrolled to");
    }

    /// Mid-transition the list screen is disabled, and its search box with
    /// it: `/` and typing neither focus it nor change the query, Esc does
    /// not clear it, and the clear button does not answer. Enabled, all of
    /// them work as before.
    #[test]
    fn settings_search_keys_are_inert_while_the_screen_is_disabled() {
        use egui::{Event, Key, Modifiers, PointerButton, RawInput, Rect, pos2, vec2};

        let ctx = egui::Context::default();
        let query = std::cell::RefCell::new("abc".to_owned());
        let focused = std::cell::Cell::new(false);
        let clear_at = std::cell::Cell::new(pos2(0.0, 0.0));
        let mut time = 0.0;
        let mut frame = |enabled: bool, events: Vec<Event>| {
            let raw = RawInput {
                screen_rect: Some(Rect::from_min_size(pos2(0.0, 0.0), vec2(420.0, 200.0))),
                time: Some(time),
                predicted_dt: 1.0 / 60.0,
                events,
                ..Default::default()
            };
            time += 1.0 / 60.0;
            let mut out = ctx.run_ui(raw, |ui| {
                let rect = Rect::from_min_max(pos2(0.0, 0.0), pos2(420.0, 200.0));
                let mut screen = super::settings_screen_ui(ui, rect, rect, super::SETTINGS_LIST_SCOPE);
                if !enabled {
                    screen.visuals_mut().disabled_alpha = 1.0;
                    screen.disable();
                }
                let edit = super::settings_search_box(&mut query.borrow_mut(), &mut screen);
                focused.set(edit.has_focus());
                // The clear button sits at the box's right edge (420 wide here).
                clear_at.set(pos2(420.0 - 17.0, edit.rect.center().y));
            });
            out.textures_delta.clear();
        };
        let key = |k: Key| Event::Key { key: k, physical_key: None, pressed: true, repeat: false, modifiers: Modifiers::NONE };
        let button = |p, pressed| Event::PointerButton { pos: p, button: PointerButton::Primary, pressed, modifiers: Modifiers::NONE };

        frame(true, vec![]); // register the box
        // Moving: `/`, then typing, neither focuses nor changes the query.
        frame(false, vec![key(Key::Slash), Event::Text("x".to_owned())]);
        frame(false, vec![Event::Text("y".to_owned())]);
        assert_eq!(*query.borrow(), "abc", "typing mid-transition must not reach the query");
        assert!(!focused.get(), "`/` mid-transition must not focus the search box");
        // Moving: the clear button does not answer either.
        let at = clear_at.get();
        frame(false, vec![Event::PointerMoved(at)]);
        frame(false, vec![button(at, true), button(at, false)]);
        assert_eq!(*query.borrow(), "abc", "the clear button is inert mid-transition");
        assert!(!focused.get(), "the clear button must not refocus mid-transition");
        // Landed: `/` focuses and typing lands in the query.
        frame(true, vec![key(Key::Slash)]);
        frame(true, vec![Event::Text("x".to_owned())]);
        assert!(focused.get(), "`/` focuses the search box once landed");
        assert!(query.borrow().contains('x') && query.borrow().len() == 4, "typing lands once landed: {}", query.borrow());
        // Moving again: Esc does not clear the query.
        let before = query.borrow().clone();
        frame(false, vec![key(Key::Escape)]);
        assert_eq!(*query.borrow(), before, "Esc mid-transition must not clear the query");
        // Landed: the clear button clears and takes the focus back.
        let at = clear_at.get();
        frame(true, vec![Event::PointerMoved(at)]);
        frame(true, vec![button(at, true), button(at, false)]);
        assert_eq!(*query.borrow(), "", "the clear button clears once landed");
        frame(true, vec![]);
        assert!(focused.get(), "clearing takes the focus back once landed");
    }

    /// Closing mid-transition leaves nothing behind: reopening while the
    /// sheet still slides out starts at rest (a dismiss drag's kept offset
    /// and a return glide alike), and once gone the moving flag is cleared
    /// so a disabled control dims again.
    #[test]
    fn settings_sheet_close_and_reopen_clean_up_after_the_transition() {
        use super::super::mobile_sheet::SheetDragState;

        let ctx = egui::Context::default();
        let drag_id = egui::Id::unique("settings-sheet-drag-y");
        let nav_id = egui::Id::unique("settings-nav-state");
        let stored_y = |ctx: &egui::Context| {
            ctx.data(|d| d.get_temp::<SheetDragState>(drag_id)).unwrap_or_default().current_y(0.0, 0.26)
        };

        // A dismiss drag's offset is kept while the sheet slides out…
        let mut dismissed = SheetDragState::default();
        dismissed.hold(120.0);
        dismissed.release();
        ctx.data_mut(|d| d.insert_temp(drag_id, dismissed));
        let closing = super::settings_sheet_drag_state(&ctx, drag_id, true, false);
        assert_eq!(closing.current_y(0.0, 0.26), 120.0, "the slide out keeps its offset");
        // …but reopening mid-slide-out starts at rest, stored state included.
        let reopened = super::settings_sheet_drag_state(&ctx, drag_id, false, true);
        assert_eq!(reopened.current_y(0.0, 0.26), 0.0, "reopening mid-close starts at rest");
        assert_eq!(stored_y(&ctx), 0.0, "the stored drag is reset on reopen");
        // A return glide is likewise dropped on reopen.
        let mut gliding = SheetDragState::default();
        gliding.begin_return(80.0, 0.0);
        ctx.data_mut(|d| d.insert_temp(drag_id, gliding));
        let reopened = super::settings_sheet_drag_state(&ctx, drag_id, false, true);
        assert_eq!(reopened.current_y(0.0, 0.26), 0.0, "reopening drops the return glide");
        assert!(!reopened.returning(0.0, 0.26), "no glide runs after reopening");
        // Staying open keeps the drag as it is.
        let mut held = SheetDragState::default();
        held.hold(60.0);
        ctx.data_mut(|d| d.insert_temp(drag_id, held));
        let kept = super::settings_sheet_drag_state(&ctx, drag_id, true, true);
        assert_eq!(kept.current_y(0.0, 0.26), 60.0, "an open sheet keeps its drag");

        // While the transition moves, a disabled control is not dimmed;
        // once the sheet is gone, the flag is cleared and it dims again.
        let fade = std::cell::Cell::new(0.0f32);
        let run = |ctx: &egui::Context| {
            let raw = egui::RawInput {
                screen_rect: Some(egui::Rect::from_min_size(egui::pos2(0.0, 0.0), egui::vec2(200.0, 100.0))),
                ..Default::default()
            };
            let mut out = ctx.run_ui(raw, |ui| {
                ui.disable();
                fade.set(super::settings_control_fade(ui, 0.4));
            });
            out.textures_delta.clear();
        };
        ctx.data_mut(|d| d.insert_temp(super::settings_nav_moving_id(), true));
        run(&ctx);
        assert_eq!(fade.get(), 1.0, "mid-transition a disabled control is not dimmed");
        super::settings_sheet_gone(&ctx, drag_id, nav_id);
        assert!(
            !ctx.data(|d| d.get_temp::<bool>(super::settings_nav_moving_id())).unwrap_or(true),
            "closing mid-transition clears the moving flag"
        );
        assert_eq!(stored_y(&ctx), 0.0, "the drag is forgotten once gone");
        run(&ctx);
        assert_eq!(fade.get(), 0.4, "after closing, a disabled control dims again");
    }

}
