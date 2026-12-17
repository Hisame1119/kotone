//! Frosted-glass bottom sheets for Compact (mobile) responsive mode, modeled on Kotone mobile's
//! `YtmMenuSheetFrame` and `showSpringBottomSheet`.

use egui::{Color32, Rect, Sense, Ui, Vec2, pos2, vec2};

use crate::model::{Target, Thumb, Track};
use crate::theme::{self, icon};

use super::{Action, App, LibTab, NpTab, Page, widgets};

/// Active bottom sheet displayed in Compact (mobile) mode instead of desktop popups.
#[derive(Clone)]
pub enum MobileSheet {
    Song {
        track: Track,
        album: Option<String>,
        liked: bool,
        remove: Option<widgets::PlaylistRemove>,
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
        show_comments: bool,
    },
    /// A home tile's own menu: pin first, then the tile's actions.
    Tile {
        card: crate::model::Card,
    },
    /// The lyrics source picker, a sub-page of the now-playing options.
    LyricSource {
        track: Track,
        show_comments: bool,
    },
    /// Lyrics settings, a sub-page of the now-playing options.
    LyricsSettings {
        track: Track,
        show_comments: bool,
    },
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

/// A sheet switch row; the whole row toggles.
fn sheet_switch_row(ui: &mut Ui, label: &str, on: &mut bool) {
    let w = ui.available_width().max(120.0);
    let (r, resp) = ui.allocate_exact_size(vec2(w, 44.0), Sense::click());
    let resp = widgets::named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    if resp.clicked() {
        *on = !*on;
    }
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.01 {
        ui.painter().rect_filled(r, 10.0, theme::glass(0.08 * h));
    }
    let g = widgets::galley(ui, label, theme::regular(14.0), theme::text(), (w - 76.0).max(40.0));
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
        // The click that opened it must not close it through the scrim.
        ctx.data_mut(|d| d.insert_temp(egui::Id::unique("mobile-sheet-opened-at"), ctx.input(|i| i.time)));
    }
    let open = app.mobile_sheet.is_some();
    ctx.data_mut(|d| d.insert_temp(egui::Id::unique("mobile-sheet-open"), open));

    let anim_id = egui::Id::unique("mobile-sheet-anim");
    let drag_id = egui::Id::unique("mobile-sheet-drag-y");
    let last_id = egui::Id::unique("mobile-sheet-last");
    if let Some(sheet) = &app.mobile_sheet {
        ctx.data_mut(|d| d.insert_temp(last_id, sheet.clone()));
    }
    let t = theme::ease_out(ctx.animate_bool_with_time(anim_id, open, 0.24 * theme::speed()));
    if t <= 0.005 {
        ctx.data_mut(|d| {
            d.insert_temp(drag_id, 0.0f32);
            d.remove::<MobileSheet>(last_id);
        });
        return;
    }
    let Some(sheet) = app.mobile_sheet.clone().or_else(|| ctx.data(|d| d.get_temp::<MobileSheet>(last_id))) else {
        return;
    };

    if open && ctx.input(|i| i.key_pressed(egui::Key::Escape)) {
        app.mobile_sheet = None;
    }

    let mut close_now = false;
    let drag_y = ctx.data(|d| d.get_temp::<f32>(drag_id)).unwrap_or(0.0);
    let scrim_top = screen.top() + super::titlebar::HEIGHT;
    let scrim_rect = Rect::from_min_max(pos2(screen.left(), scrim_top), screen.max);
    let scrim_alpha = (0.56 * t * (1.0 - (drag_y / 320.0).clamp(0.0, 0.8))).clamp(0.0, 0.56);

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
            }
            .min(max_h);

            let slide_y = (est_h + 40.0) * (1.0 - t) + apply_sheet_drag(drag_y);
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
            sui.multiply_opacity(t);

            // Top drag handle bar (1:1 downward drag dismiss + 0.15 upward rubber-band).
            let handle_hit = Rect::from_min_size(sheet_r.min, vec2(sheet_r.width(), 28.0));
            let hresp = sui.interact(handle_hit, sui.scope_id().with("ms-handle"), Sense::drag());
            let pill = Rect::from_center_size(pos2(sheet_r.center().x, sheet_r.top() + 12.0), vec2(38.0, 4.0));
            sui.painter().rect_filled(pill, 2.0, theme::glass(0.28));
            if hresp.dragged_by(egui::PointerButton::Primary) {
                let next = drag_y + sui.input(|i| i.pointer.delta().y);
                ctx.data_mut(|d| d.insert_temp(drag_id, next));
            } else if hresp.drag_stopped_by(egui::PointerButton::Primary) {
                let vy = sui.input(|i| i.pointer.velocity().y);
                if should_dismiss_sheet(drag_y, vy) {
                    close_now = true;
                }
                ctx.data_mut(|d| d.insert_temp(drag_id, 0.0f32));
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

            match sheet {
                MobileSheet::Song { track, album, liked, remove, queued } => {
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
                        download: widgets::download_state(ctx, &track),
                        album: track.album.as_ref().and_then(|a| a.id.as_ref()).is_some_and(|aid| album.as_deref() != Some(aid.as_str())),
                        artist: track.artists.iter().any(|a| a.id.is_some()),
                        remove_playlist: remove.is_some(),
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
                                download: widgets::download_state(ctx, t),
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
                MobileSheet::NowPlayingOptions { track, show_comments } => {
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
                        if show_comments && sheet_row(ui, icon::USERS, crate::tr!("player-comments")) {
                            app.compact_np_tab = NpTab::Comments;
                            super::nowplaying::open_compact_sheet_half(ctx);
                            close_now = true;
                        }
                        for e in &lyric_entries {
                            match e.id {
                                Id::LyricSource => {
                                    if sheet_value_row(ui, icon::MUSIC, e.label(), source_name) {
                                        app.mobile_sheet = Some(MobileSheet::LyricSource { track: track.clone(), show_comments });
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
                                    app.mobile_sheet = Some(MobileSheet::LyricsSettings { track: track.clone(), show_comments });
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
                        match widgets::download_state(ctx, &track) {
                            super::menu_model::DownloadState::Running => {
                                if sheet_row(ui, icon::X, crate::tr!("widget-cancel-download")) {
                                    app.actions.push(Action::CancelSongDownload(track.id.clone()));
                                    close_now = true;
                                }
                            }
                            super::menu_model::DownloadState::Downloaded | super::menu_model::DownloadState::FolderOnly => {
                                if let Some(path) = crate::downloads::file_for(&track)
                                    && sheet_row(ui, icon::FOLDER_OPEN, crate::tr!("widget-show-in-folder"))
                                {
                                    crate::downloads::show_file(&path);
                                    close_now = true;
                                }
                                if crate::downloads::path(&track.id).is_some() && sheet_row(ui, icon::TRASH_2, crate::tr!("widget-delete-download")) {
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
                MobileSheet::LyricSource { track, show_comments } => {
                    let (closed, _) = header(&mut body, &track.thumbs, false, crate::tr!("player-lyrics-source"), &track.title, None);
                    if closed {
                        close_now = true;
                    }
                    if sheet_row(&mut body, icon::CHEVRON_LEFT, crate::tr!("nav-back")) {
                        app.mobile_sheet = Some(MobileSheet::NowPlayingOptions { track: track.clone(), show_comments });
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
                        app.mobile_sheet = Some(MobileSheet::NowPlayingOptions { track: track.clone(), show_comments });
                    }
                }
                MobileSheet::LyricsSettings { track, show_comments } => {
                    let (closed, _) = header(&mut body, &track.thumbs, false, crate::tr!("player-lyrics-settings"), &track.title, None);
                    if closed {
                        close_now = true;
                    }
                    if sheet_row(&mut body, icon::CHEVRON_LEFT, crate::tr!("nav-back")) {
                        app.mobile_sheet = Some(MobileSheet::NowPlayingOptions { track: track.clone(), show_comments });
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
            }
        });

    if close_now {
        app.mobile_sheet = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sheet_drag_applies_1to1_downward_and_rubber_band_upward() {
        assert_eq!(apply_sheet_drag(50.0), 50.0);
        assert!((apply_sheet_drag(-100.0) - (-15.0)).abs() < 1e-4);
        assert!(!should_dismiss_sheet(40.0, 100.0));
        assert!(should_dismiss_sheet(75.0, 0.0));
        assert!(should_dismiss_sheet(20.0, 480.0));
    }
}
