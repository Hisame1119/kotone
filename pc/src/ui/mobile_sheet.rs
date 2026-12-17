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
    let w = ui.available_width().max(120.0);
    let (r, resp) = ui.allocate_exact_size(vec2(w, 44.0), Sense::click());
    let resp = widgets::named(resp, label).on_hover_cursor(egui::CursorIcon::PointingHand);
    let h = theme::anim_bool(ui.ctx(), resp.id.with("h"), resp.hovered(), 0.12);
    if h > 0.01 {
        ui.painter().rect_filled(r, 10.0, theme::glass(0.08 * h));
    }
    widgets::icon_at(ui, pos2(r.left() + 20.0, r.center().y), glyph, 18.0, theme::text_dim());
    let g = widgets::galley(ui, label, theme::regular(14.0), theme::text(), (w - 52.0).max(40.0));
    ui.painter().galley(pos2(r.left() + 44.0, r.center().y - g.size().y / 2.0), g, theme::text());
    resp.clicked()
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

/// Render the active [`MobileSheet`] over the entire window (below `Order::Foreground` window buttons).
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
            MobileSheet::Collection { id, is_album, saved, .. } => {
                let target = if *is_album { Target::Album(id.clone()) } else { Target::Playlist(id.clone()) };
                *saved = app.library.as_ref().is_some_and(|l| {
                    let cards = if *is_album { &l.albums } else { &l.playlists };
                    cards.iter().any(|c| c.target == target)
                });
            }
            _ => {}
        }
        app.mobile_sheet = Some(sheet);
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

    let layer = egui::LayerId::new(egui::Order::Middle, egui::Id::unique("mobile-bottom-sheet"));
    egui::Area::new(layer.id)
        .order(layer.order)
        .constrain(false)
        .fixed_pos(screen.min)
        .interactable(open)
        .show(ctx, |ui| {
            ctx.move_to_top(ui.layer_id());
            ui.set_clip_rect(screen);

            // Background scrim (keeps the 56pt titlebar / window buttons unobstructed).
            let scrim_resp = ui.interact(scrim_rect, ui.scope_id().with("ms-scrim"), Sense::click());
            ui.painter().rect_filled(scrim_rect, 0.0, theme::shade(scrim_alpha));
            if scrim_resp.clicked() {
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
                MobileSheet::NowPlayingOptions { .. } => 460.0,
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
            let glass = look.app.glass.bar.or(look.app.glass.menu).filter(|_| crate::shader::glass_ready() && !theme::light());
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
                    let (closed, toggled_like) = header(&mut body, &track.thumbs, false, &track.title, &track.artist_line(), Some((&track, liked)));
                    if closed {
                        close_now = true;
                    }
                    if let Some(new_liked) = toggled_like {
                        app.actions.push(Action::Like(track.clone(), new_liked));
                        close_now = true;
                    }
                    let qgap = 10.0;
                    let qw = ((body.available_width() - qgap * 2.0) / 3.0).max(60.0);
                    body.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = qgap;
                        if quick_tile(ui, qw, icon::SKIP_FORWARD, crate::tr!("player-play-next")) {
                            app.actions.push(Action::PlayNext(track.clone()));
                            close_now = true;
                        }
                        if quick_tile(ui, qw, icon::LIST_PLUS, crate::tr!("ui-add-playlist")) {
                            app.actions.push(Action::AddToPlaylist(vec![track.clone()]));
                            close_now = true;
                        }
                        if quick_tile(ui, qw, icon::LINK, crate::tr!("ui-share")) {
                            app.actions.push(Action::Share(Target::Song(track.clone())));
                            close_now = true;
                        }
                    });
                    body.add_space(10.0);
                    egui::ScrollArea::vertical().id_salt("ms-song-list").auto_shrink(false).show(&mut body, |ui| {
                        if sheet_row(ui, icon::RADIO, crate::tr!("ui-radio")) {
                            app.actions.push(Action::Radio(track.clone()));
                            close_now = true;
                        }
                        if sheet_row(ui, icon::LIST_MUSIC, crate::tr!("ui-add-queue")) {
                            app.actions.push(Action::Enqueue(track.clone()));
                            close_now = true;
                        }
                        match crate::downloads::file_for(&track) {
                            Some(path) => {
                                if sheet_row(ui, icon::FOLDER_OPEN, crate::tr!("widget-show-in-folder")) {
                                    crate::downloads::show_file(&path);
                                    close_now = true;
                                }
                                if crate::downloads::path(&track.id).is_some() && sheet_row(ui, icon::TRASH_2, crate::tr!("widget-delete-download")) {
                                    app.actions.push(Action::DeleteDownload(track.clone()));
                                    close_now = true;
                                }
                            }
                            None => {
                                if sheet_row(ui, icon::DOWNLOAD, crate::tr!("settings-download")) {
                                    app.actions.push(Action::Download(track.clone()));
                                    close_now = true;
                                }
                            }
                        }
                        if let Some(a) = &track.album
                            && let Some(aid) = &a.id
                            && album.as_deref() != Some(aid.as_str())
                            && sheet_row(ui, icon::DISC_3, crate::tr!("ui-album"))
                        {
                            app.actions.push(Action::Go(Page::Album(aid.clone())));
                            close_now = true;
                        }
                        if let Some(a) = track.artists.iter().find(|a| a.id.is_some())
                            && let Some(aid) = &a.id
                            && sheet_row(ui, icon::USER, crate::tr!("ui-artist"))
                        {
                            app.actions.push(Action::Go(Page::Artist(aid.clone())));
                            close_now = true;
                        }
                        if let Some(rem) = &remove
                            && sheet_row(ui, icon::LIST_MINUS, crate::tr!("ui-remove-playlist"))
                        {
                            app.actions.push(match rem {
                                widgets::PlaylistRemove::PageRow(i) => Action::RemoveFromPlaylist(vec![*i]),
                                widgets::PlaylistRemove::Queued(r) => Action::RemoveQueuedFromPlaylist(r.clone()),
                            });
                            close_now = true;
                        }
                        if let Some(qi) = queued
                            && sheet_row(ui, icon::TRASH_2, crate::tr!("ui-remove-queue"))
                        {
                            app.actions.push(Action::QueueRemove(qi));
                            close_now = true;
                        }
                    });
                }
                MobileSheet::Collection { id, title, subtitle, thumbs, is_album, owned, editable, saved } => {
                    let target = if is_album { Target::Album(id.clone()) } else { Target::Playlist(id.clone()) };
                    let (closed, _) = header(&mut body, &thumbs, false, &title, &subtitle, None);
                    if closed {
                        close_now = true;
                    }
                    let qgap = 10.0;
                    let qw = ((body.available_width() - qgap * 2.0) / 3.0).max(60.0);
                    body.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = qgap;
                        if quick_tile(ui, qw, icon::SHUFFLE, crate::tr!("ui-shuffle")) {
                            app.actions.push(Action::PlayCollection(target.clone(), true));
                            close_now = true;
                        }
                        if quick_tile(ui, qw, icon::SKIP_FORWARD, crate::tr!("player-play-next")) {
                            app.actions.push(Action::QueueCollection(target.clone(), true));
                            close_now = true;
                        }
                        if quick_tile(ui, qw, icon::LINK, crate::tr!("ui-share")) {
                            app.actions.push(Action::Share(target.clone()));
                            close_now = true;
                        }
                    });
                    body.add_space(10.0);
                    egui::ScrollArea::vertical().id_salt("ms-col-list").auto_shrink(false).show(&mut body, |ui| {
                        if sheet_row(ui, icon::LIST_MUSIC, crate::tr!("ui-add-queue")) {
                            app.actions.push(Action::QueueCollection(target.clone(), false));
                            close_now = true;
                        }
                        if app.logged_in && sheet_row(ui, icon::LIBRARY, if saved { crate::tr!("ui-remove-library") } else { crate::tr!("ui-save-library") }) {
                            app.actions.push(Action::SaveToLibrary(target.clone(), !saved));
                            close_now = true;
                        }
                        if editable && sheet_row(ui, icon::SETTINGS, crate::tr!("ui-edit")) {
                            app.actions.push(Action::EditPlaylist);
                            close_now = true;
                        }
                        if owned && editable && sheet_row(ui, icon::TRASH_2, crate::tr!("ui-delete")) {
                            app.actions.push(Action::DeletePlaylist);
                            close_now = true;
                        }
                    });
                }
                MobileSheet::Artist { id, name, thumbs } => {
                    let target = Target::Artist(id.clone());
                    let (closed, _) = header(&mut body, &thumbs, true, &name, crate::tr!("ui-artist"), None);
                    if closed {
                        close_now = true;
                    }
                    let qgap = 10.0;
                    let qw = ((body.available_width() - qgap) / 2.0).max(80.0);
                    body.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = qgap;
                        if quick_tile(ui, qw, icon::PLAY, crate::tr!("ui-play")) {
                            app.actions.push(Action::Go(Page::Artist(id.clone())));
                            close_now = true;
                        }
                        if quick_tile(ui, qw, icon::LINK, crate::tr!("ui-share")) {
                            app.actions.push(Action::Share(target.clone()));
                            close_now = true;
                        }
                    });
                    body.add_space(10.0);
                    egui::ScrollArea::vertical().id_salt("ms-artist-list").auto_shrink(false).show(&mut body, |ui| {
                        if sheet_row(ui, icon::USER, crate::tr!("ui-artist")) {
                            app.actions.push(Action::Go(Page::Artist(id.clone())));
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
                    egui::ScrollArea::vertical().id_salt("ms-np-list").auto_shrink(false).show(&mut body, |ui| {
                        if show_comments && sheet_row(ui, icon::USERS, crate::tr!("player-comments")) {
                            app.compact_np_tab = NpTab::Comments;
                            super::nowplaying::open_compact_sheet_half(ctx);
                            close_now = true;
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
                        match crate::downloads::file_for(&track) {
                            Some(path) => {
                                if sheet_row(ui, icon::FOLDER_OPEN, crate::tr!("widget-show-in-folder")) {
                                    crate::downloads::show_file(&path);
                                    close_now = true;
                                }
                            }
                            None => {
                                if sheet_row(ui, icon::DOWNLOAD, crate::tr!("settings-download")) {
                                    app.actions.push(Action::Download(track.clone()));
                                    close_now = true;
                                }
                            }
                        }
                        if sheet_row(ui, icon::SETTINGS, crate::tr!("settings-title")) {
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
