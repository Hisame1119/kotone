//! The shared menu model: which entries a song, collection, artist, tile or
//! lyrics menu holds, in which order, and when each shows. The compact
//! bottom sheet and the desktop popup both draw from this one definition, so
//! the two surfaces cannot drift apart; only the drawing differs (sheet rows
//! and quick tiles against the desktop menu's rows). The entry sets are
//! pinned by the snapshot tests below.

use crate::theme::icon;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Surface {
    /// Compact: the frosted-glass bottom sheet.
    Sheet,
    /// Medium / Wide: the existing desktop popup menu.
    Desktop,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Song,
    Collection { is_album: bool },
    Artist,
    /// A home tile's own menu (compact only; a desktop card keeps the song or
    /// collection menu). Pin first, as the mobile app's tile menu has it.
    TileSong,
    TileCollection { is_album: bool },
    /// The lyrics section of the now-playing options.
    Lyrics,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum DownloadState {
    #[default]
    None,
    /// This song's own download is running: cancelling replaces the rest.
    Running,
    /// Downloaded here: show in folder and delete.
    Downloaded,
    /// A file plays it (its song version's), but it is not this song's own
    /// download to delete.
    FolderOnly,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum PinState {
    #[default]
    Unpinned,
    Pinned,
    /// The account scope is not settled yet: shown, but not usable, and
    /// nothing is saved or sent.
    Disabled,
}

/// Everything the entry set depends on, gathered by the caller.
#[derive(Clone, Copy, Debug, Default)]
pub struct Ctx {
    pub liked: bool,
    pub download: DownloadState,
    /// A collection run downloading this collection is running.
    pub run_running: bool,
    pub has_list_folder: bool,
    pub album: bool,
    pub artist: bool,
    pub remove_playlist: bool,
    pub remove_history: bool,
    pub queued: bool,
    /// In the library, when that is known; `None` leaves the entry out.
    pub saved: Option<bool>,
    pub logged_in: bool,
    pub owned: bool,
    pub editable: bool,
    pub pin: PinState,
    /// The playlist's sidebar place, where the desktop menu offers it.
    pub sidebar: Option<(bool, bool)>,
    pub hidden: bool,
    pub upload: bool,
    pub song_info: bool,
    pub share: bool,
    // Lyrics.
    pub has_source: bool,
    pub show_trans: bool,
    pub show_roman: bool,
    pub low_power: bool,
    pub custom_lyrics: bool,
    pub refreshing: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Id {
    Like,
    Dislike,
    Hide,
    AddPlaylist,
    RemovePlaylist,
    RemoveHistory,
    SaveLibrary,
    Pin,
    Share,
    CopyLink,
    Download,
    CancelDownload,
    ShowInFolder,
    DeleteDownload,
    CancelRun,
    Play,
    PlayNow,
    Shuffle,
    Mix,
    PlayNext,
    AddQueue,
    RemoveQueue,
    Radio,
    Open,
    GoAlbum,
    GoArtist,
    SongInfo,
    DeleteUpload,
    Edit,
    DeletePlaylist,
    SidebarPin,
    SidebarHide,
    LyricSource,
    Translation,
    Romanization,
    Timing,
    RefreshLyrics,
    LowPower,
    LyricsSettings,
    SearchLyrics,
    ResetLyrics,
}

impl Id {
    #[cfg(test)]
    pub fn as_str(self) -> &'static str {
        match self {
            Id::Like => "like",
            Id::Dislike => "dislike",
            Id::Hide => "hide",
            Id::AddPlaylist => "add-playlist",
            Id::RemovePlaylist => "remove-playlist",
            Id::RemoveHistory => "remove-history",
            Id::SaveLibrary => "save-library",
            Id::Pin => "pin",
            Id::Share => "share",
            Id::CopyLink => "copy-link",
            Id::Download => "download",
            Id::CancelDownload => "cancel-download",
            Id::ShowInFolder => "show-in-folder",
            Id::DeleteDownload => "delete-download",
            Id::CancelRun => "cancel-run",
            Id::Play => "play",
            Id::PlayNow => "play-now",
            Id::Shuffle => "shuffle",
            Id::Mix => "mix",
            Id::PlayNext => "play-next",
            Id::AddQueue => "add-queue",
            Id::RemoveQueue => "remove-queue",
            Id::Radio => "radio",
            Id::Open => "open",
            Id::GoAlbum => "go-album",
            Id::GoArtist => "go-artist",
            Id::SongInfo => "song-info",
            Id::DeleteUpload => "delete-upload",
            Id::Edit => "edit",
            Id::DeletePlaylist => "delete-playlist",
            Id::SidebarPin => "sidebar-pin",
            Id::SidebarHide => "sidebar-hide",
            Id::LyricSource => "lyric-source",
            Id::Translation => "translation",
            Id::Romanization => "romanization",
            Id::Timing => "timing",
            Id::RefreshLyrics => "refresh-lyrics",
            Id::LowPower => "low-power",
            Id::LyricsSettings => "lyrics-settings",
            Id::SearchLyrics => "search-lyrics",
            Id::ResetLyrics => "reset-lyrics",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Entry {
    pub id: Id,
    pub label_key: &'static str,
    pub icon: Option<char>,
    pub enabled: bool,
    /// The tile menu's pin: first and set apart.
    pub emphasized: bool,
    /// One of the sheet's quick tiles across the top.
    pub quick: bool,
    pub divider_before: bool,
    /// A switch row's state.
    pub checked: Option<bool>,
}

impl Entry {
    fn new(id: Id, label_key: &'static str, icon: Option<char>) -> Self {
        Self { id, label_key, icon, enabled: true, emphasized: false, quick: false, divider_before: false, checked: None }
    }
    fn quick(mut self) -> Self {
        self.quick = true;
        self
    }
    fn divider(mut self) -> Self {
        self.divider_before = true;
        self
    }
    fn switch(mut self, on: bool) -> Self {
        self.checked = Some(on);
        self
    }
}


impl Entry {
    /// The entry's label in the interface language.
    pub fn label(&self) -> &'static str {
        match self.label_key {
            "dialog-delete-upload" => crate::tr!("dialog-delete-upload"),
            "player-go-to-album" => crate::tr!("player-go-to-album"),
            "player-go-to-artist" => crate::tr!("player-go-to-artist"),
            "player-low-power" => crate::tr!("player-low-power"),
            "player-lyrics-settings" => crate::tr!("player-lyrics-settings"),
            "player-lyrics-source" => crate::tr!("player-lyrics-source"),
            "player-play-next" => crate::tr!("player-play-next"),
            "player-refresh-lyrics" => crate::tr!("player-refresh-lyrics"),
            "player-reset-lyrics" => crate::tr!("player-reset-lyrics"),
            "player-search-lyrics" => crate::tr!("player-search-lyrics"),
            "player-start-radio" => crate::tr!("player-start-radio"),
            "player-timing" => crate::tr!("player-timing"),
            "player-translation" => crate::tr!("player-translation"),
            "settings-download" => crate::tr!("settings-download"),
            "settings-open" => crate::tr!("settings-open"),
            "settings-romanization" => crate::tr!("settings-romanization"),
            "ui-add-playlist" => crate::tr!("ui-add-playlist"),
            "ui-add-queue" => crate::tr!("ui-add-queue"),
            "ui-album" => crate::tr!("ui-album"),
            "ui-artist" => crate::tr!("ui-artist"),
            "ui-cancel-download" => crate::tr!("ui-cancel-download"),
            "ui-copy-link" => crate::tr!("ui-copy-link"),
            "ui-delete" => crate::tr!("ui-delete"),
            "ui-dislike-song" => crate::tr!("ui-dislike-song"),
            "ui-edit" => crate::tr!("ui-edit"),
            "ui-hide-song" => crate::tr!("ui-hide-song"),
            "ui-like" => crate::tr!("ui-like"),
            "ui-like-song" => crate::tr!("ui-like-song"),
            "ui-play" => crate::tr!("ui-play"),
            "ui-play-mix" => crate::tr!("ui-play-mix"),
            "ui-radio" => crate::tr!("ui-radio"),
            "ui-remove-history" => crate::tr!("ui-remove-history"),
            "ui-remove-library" => crate::tr!("ui-remove-library"),
            "ui-remove-playlist" => crate::tr!("ui-remove-playlist"),
            "ui-remove-queue" => crate::tr!("ui-remove-queue"),
            "ui-save-library" => crate::tr!("ui-save-library"),
            "ui-share" => crate::tr!("ui-share"),
            "ui-shuffle" => crate::tr!("ui-shuffle"),
            "ui-shuffle-play" => crate::tr!("ui-shuffle-play"),
            "ui-song-info" => crate::tr!("ui-song-info"),
            "ui-unhide-song" => crate::tr!("ui-unhide-song"),
            "ui-unlike" => crate::tr!("ui-unlike"),
            "widget-cancel-download" => crate::tr!("widget-cancel-download"),
            "widget-delete-download" => crate::tr!("widget-delete-download"),
            "widget-hide-from-sidebar" => crate::tr!("widget-hide-from-sidebar"),
            "widget-pin-playlist" => crate::tr!("widget-pin-playlist"),
            "widget-pin-quick-access" => crate::tr!("widget-pin-quick-access"),
            "widget-show-in-folder" => crate::tr!("widget-show-in-folder"),
            "widget-show-in-sidebar" => crate::tr!("widget-show-in-sidebar"),
            "widget-unpin-playlist" => crate::tr!("widget-unpin-playlist"),
            "widget-unpin-quick-access" => crate::tr!("widget-unpin-quick-access"),
            _ => "",
        }
    }
}

fn pin_entry(ctx: &Ctx) -> Entry {
    let pinned = ctx.pin == PinState::Pinned;
    let mut e = Entry::new(
        Id::Pin,
        if pinned { "widget-unpin-quick-access" } else { "widget-pin-quick-access" },
        Some(if pinned { icon::PIN_OFF } else { icon::PIN }),
    );
    e.enabled = ctx.pin != PinState::Disabled;
    e
}

fn download_entries(ctx: &Ctx, out: &mut Vec<Entry>) {
    match ctx.download {
        DownloadState::Running => out.push(Entry::new(Id::CancelDownload, "widget-cancel-download", Some(icon::X))),
        DownloadState::Downloaded => {
            out.push(Entry::new(Id::ShowInFolder, "widget-show-in-folder", Some(icon::FOLDER_OPEN)));
            out.push(Entry::new(Id::DeleteDownload, "widget-delete-download", Some(icon::TRASH_2)));
        }
        DownloadState::FolderOnly => out.push(Entry::new(Id::ShowInFolder, "widget-show-in-folder", Some(icon::FOLDER_OPEN))),
        DownloadState::None => out.push(Entry::new(Id::Download, "settings-download", Some(icon::DOWNLOAD))),
    }
}

/// The entries of one menu. The sheet's song and now-playing headers carry
/// the like themselves, so the sheet sets leave it out except on a tile.
pub fn build(kind: Kind, surface: Surface, ctx: &Ctx) -> Vec<Entry> {
    let mut out: Vec<Entry> = Vec::new();
    match (kind, surface) {
        (Kind::Song, Surface::Desktop) => {
            out.push(Entry::new(Id::Like, if ctx.liked { "ui-unlike" } else { "ui-like-song" }, Some(icon::HEART)));
            out.push(Entry::new(Id::Dislike, "ui-dislike-song", Some(icon::THUMBS_DOWN)));
            out.push(Entry::new(Id::Hide, if ctx.hidden { "ui-unhide-song" } else { "ui-hide-song" }, Some(if ctx.hidden { icon::LIST_PLUS } else { icon::LIST_MINUS })));
            out.push(Entry::new(Id::AddPlaylist, "ui-add-playlist", Some(icon::LIST_PLUS)));
            if ctx.remove_playlist {
                out.push(Entry::new(Id::RemovePlaylist, "ui-remove-playlist", Some(icon::LIST_MINUS)));
            }
            if ctx.remove_history {
                out.push(Entry::new(Id::RemoveHistory, "ui-remove-history", Some(icon::TRASH_2)));
            }
            if let Some(saved) = ctx.saved {
                out.push(Entry::new(Id::SaveLibrary, if saved { "ui-remove-library" } else { "ui-save-library" }, Some(icon::LIBRARY)));
            }
            out.push(pin_entry(ctx));
            out.push(Entry::new(Id::CopyLink, "ui-copy-link", None));
            download_entries(ctx, &mut out);
            out.push(Entry::new(Id::PlayNext, "player-play-next", Some(icon::SKIP_FORWARD)).divider());
            if ctx.queued {
                out.push(Entry::new(Id::RemoveQueue, "ui-remove-queue", Some(icon::LIST_MINUS)));
            } else {
                out.push(Entry::new(Id::AddQueue, "ui-add-queue", Some(icon::LIST_MUSIC)));
            }
            out.push(Entry::new(Id::Radio, "player-start-radio", Some(icon::RADIO)));
            if ctx.album {
                out.push(Entry::new(Id::GoAlbum, "player-go-to-album", Some(icon::DISC_3)).divider());
            }
            if ctx.artist {
                let mut e = Entry::new(Id::GoArtist, "player-go-to-artist", Some(icon::USER));
                if !ctx.album {
                    e = e.divider();
                }
                out.push(e);
            }
            if ctx.song_info {
                out.push(Entry::new(Id::SongInfo, "ui-song-info", Some(icon::MUSIC)));
            }
            if ctx.upload {
                out.push(Entry::new(Id::DeleteUpload, "dialog-delete-upload", Some(icon::TRASH_2)).divider());
            }
        }
        (Kind::Song, Surface::Sheet) => {
            out.push(Entry::new(Id::PlayNext, "player-play-next", Some(icon::SKIP_FORWARD)).quick());
            out.push(Entry::new(Id::AddPlaylist, "ui-add-playlist", Some(icon::LIST_PLUS)).quick());
            out.push(Entry::new(Id::Share, "ui-share", Some(icon::LINK)).quick());
            out.push(Entry::new(Id::Radio, "ui-radio", Some(icon::RADIO)));
            out.push(Entry::new(Id::AddQueue, "ui-add-queue", Some(icon::LIST_MUSIC)));
            download_entries(ctx, &mut out);
            if ctx.album {
                out.push(Entry::new(Id::GoAlbum, "ui-album", Some(icon::DISC_3)));
            }
            if ctx.artist {
                out.push(Entry::new(Id::GoArtist, "ui-artist", Some(icon::USER)));
            }
            out.push(pin_entry(ctx));
            if ctx.remove_playlist {
                out.push(Entry::new(Id::RemovePlaylist, "ui-remove-playlist", Some(icon::LIST_MINUS)));
            }
            if ctx.remove_history {
                out.push(Entry::new(Id::RemoveHistory, "ui-remove-history", Some(icon::TRASH_2)));
            }
            if ctx.queued {
                out.push(Entry::new(Id::RemoveQueue, "ui-remove-queue", Some(icon::TRASH_2)));
            }
        }
        (Kind::Collection { .. }, Surface::Desktop) => {
            out.push(Entry::new(Id::Play, "ui-play", Some(icon::PLAY)));
            out.push(Entry::new(Id::Shuffle, "ui-shuffle-play", Some(icon::SHUFFLE)));
            out.push(Entry::new(Id::PlayNext, "player-play-next", Some(icon::SKIP_FORWARD)));
            out.push(Entry::new(Id::AddQueue, "ui-add-queue", Some(icon::LIST_MUSIC)));
            out.push(Entry::new(Id::Open, "settings-open", None));
            if let Some(saved) = ctx.saved {
                out.push(Entry::new(Id::SaveLibrary, if saved { "ui-remove-library" } else { "ui-save-library" }, Some(icon::LIBRARY)));
            }
            out.push(pin_entry(ctx));
            if ctx.run_running {
                out.push(Entry::new(Id::CancelRun, "ui-cancel-download", Some(icon::X)));
            } else {
                out.push(Entry::new(Id::Download, "settings-download", Some(icon::DOWNLOAD)));
            }
            if ctx.has_list_folder {
                out.push(Entry::new(Id::ShowInFolder, "widget-show-in-folder", Some(icon::FOLDER_OPEN)));
            }
            if ctx.editable {
                out.push(Entry::new(Id::Edit, "ui-edit", Some(icon::SETTINGS)));
            }
            if let Some((pinned, hidden)) = ctx.sidebar {
                out.push(Entry::new(
                    Id::SidebarPin,
                    if pinned { "widget-unpin-playlist" } else { "widget-pin-playlist" },
                    Some(if pinned { icon::PIN_OFF } else { icon::PIN }),
                ));
                out.push(Entry::new(Id::SidebarHide, if hidden { "widget-show-in-sidebar" } else { "widget-hide-from-sidebar" }, None));
            }
            if ctx.share {
                out.push(Entry::new(Id::CopyLink, "ui-copy-link", None).divider());
            }
        }
        (Kind::Collection { .. }, Surface::Sheet) => {
            out.push(Entry::new(Id::Shuffle, "ui-shuffle", Some(icon::SHUFFLE)).quick());
            out.push(Entry::new(Id::PlayNext, "player-play-next", Some(icon::SKIP_FORWARD)).quick());
            out.push(Entry::new(Id::Share, "ui-share", Some(icon::LINK)).quick());
            out.push(Entry::new(Id::AddQueue, "ui-add-queue", Some(icon::LIST_MUSIC)));
            if ctx.run_running {
                out.push(Entry::new(Id::CancelRun, "ui-cancel-download", Some(icon::X)));
            } else {
                out.push(Entry::new(Id::Download, "settings-download", Some(icon::DOWNLOAD)));
            }
            if ctx.logged_in {
                let saved = ctx.saved.unwrap_or(false);
                out.push(Entry::new(Id::SaveLibrary, if saved { "ui-remove-library" } else { "ui-save-library" }, Some(icon::LIBRARY)));
            }
            out.push(pin_entry(ctx));
            if ctx.editable {
                out.push(Entry::new(Id::Edit, "ui-edit", Some(icon::SETTINGS)));
            }
            if ctx.owned && ctx.editable {
                out.push(Entry::new(Id::DeletePlaylist, "ui-delete", Some(icon::TRASH_2)));
            }
        }
        (Kind::Artist, Surface::Desktop) => {
            out.push(Entry::new(Id::Play, "ui-play", Some(icon::PLAY)));
            out.push(Entry::new(Id::Shuffle, "ui-shuffle-play", Some(icon::SHUFFLE)));
            out.push(Entry::new(Id::Mix, "ui-play-mix", Some(icon::RADIO)));
            out.push(Entry::new(Id::Open, "settings-open", None));
            out.push(pin_entry(ctx));
            if ctx.share {
                out.push(Entry::new(Id::CopyLink, "ui-copy-link", None).divider());
            }
        }
        (Kind::Artist, Surface::Sheet) => {
            out.push(Entry::new(Id::Shuffle, "ui-shuffle", Some(icon::SHUFFLE)).quick());
            out.push(Entry::new(Id::Mix, "ui-play-mix", Some(icon::RADIO)).quick());
            out.push(Entry::new(Id::Share, "ui-share", Some(icon::LINK)).quick());
            out.push(Entry::new(Id::Open, "ui-artist", Some(icon::USER)));
            out.push(pin_entry(ctx));
        }
        (Kind::TileSong, _) => {
            let mut pin = pin_entry(ctx);
            pin.emphasized = true;
            out.push(pin);
            out.push(Entry::new(Id::PlayNow, "ui-play", Some(icon::PLAY)));
            out.push(Entry::new(Id::PlayNext, "player-play-next", Some(icon::SKIP_FORWARD)));
            out.push(Entry::new(Id::AddQueue, "ui-add-queue", Some(icon::LIST_MUSIC)));
            out.push(Entry::new(Id::Like, if ctx.liked { "ui-unlike" } else { "ui-like" }, Some(icon::HEART)));
            download_entries(ctx, &mut out);
        }
        (Kind::TileCollection { .. }, _) => {
            let mut pin = pin_entry(ctx);
            pin.emphasized = true;
            out.push(pin);
            out.push(Entry::new(Id::Open, "settings-open", Some(icon::DISC_3)));
        }
        (Kind::Lyrics, surface) => {
            if ctx.has_source {
                out.push(Entry::new(Id::LyricSource, "player-lyrics-source", None));
                out.push(Entry::new(Id::Translation, "player-translation", None).switch(ctx.show_trans));
                out.push(Entry::new(Id::Romanization, "settings-romanization", None).switch(ctx.show_roman));
                if surface == Surface::Desktop {
                    out.push(Entry::new(Id::Timing, "player-timing", None));
                }
            }
            let mut refresh = Entry::new(Id::RefreshLyrics, "player-refresh-lyrics", Some(icon::HISTORY));
            refresh.enabled = !ctx.refreshing;
            out.push(refresh);
            out.push(Entry::new(Id::LowPower, "player-low-power", Some(icon::SPARKLES)).switch(ctx.low_power));
            out.push(Entry::new(Id::LyricsSettings, "player-lyrics-settings", Some(icon::SETTINGS)));
            if surface == Surface::Desktop {
                out.push(Entry::new(Id::SearchLyrics, "player-search-lyrics", Some(icon::SEARCH)));
                if ctx.custom_lyrics {
                    out.push(Entry::new(Id::ResetLyrics, "player-reset-lyrics", None));
                }
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ids(kind: Kind, surface: Surface, ctx: &Ctx) -> Vec<&'static str> {
        build(kind, surface, ctx).iter().map(|e| e.id.as_str()).collect()
    }

    fn full() -> Ctx {
        Ctx {
            liked: true,
            download: DownloadState::Downloaded,
            run_running: false,
            has_list_folder: true,
            album: true,
            artist: true,
            remove_playlist: true,
            remove_history: false,
            queued: true,
            saved: Some(true),
            logged_in: true,
            owned: true,
            editable: true,
            pin: PinState::Pinned,
            sidebar: Some((true, false)),
            hidden: false,
            upload: false,
            song_info: true,
            share: true,
            has_source: true,
            show_trans: true,
            show_roman: false,
            low_power: false,
            custom_lyrics: true,
            refreshing: false,
        }
    }

    #[test]
    fn desktop_entry_sets() {
        let ctx = full();
        assert_eq!(
            ids(Kind::Song, Surface::Desktop, &ctx),
            ["like", "dislike", "hide", "add-playlist", "remove-playlist", "save-library", "pin", "copy-link", "show-in-folder", "delete-download", "play-next", "remove-queue", "radio", "go-album", "go-artist", "song-info"]
        );
        assert_eq!(
            ids(Kind::Collection { is_album: false }, Surface::Desktop, &ctx),
            ["play", "shuffle", "play-next", "add-queue", "open", "save-library", "pin", "download", "show-in-folder", "edit", "sidebar-pin", "sidebar-hide", "copy-link"]
        );
        assert_eq!(
            ids(Kind::Artist, Surface::Desktop, &ctx),
            ["play", "shuffle", "mix", "open", "pin", "copy-link"]
        );
        assert_eq!(
            ids(Kind::Lyrics, Surface::Desktop, &ctx),
            ["lyric-source", "translation", "romanization", "timing", "refresh-lyrics", "low-power", "lyrics-settings", "search-lyrics", "reset-lyrics"]
        );
    }

    #[test]
    fn sheet_entry_sets() {
        let ctx = full();
        assert_eq!(
            ids(Kind::Song, Surface::Sheet, &ctx),
            ["play-next", "add-playlist", "share", "radio", "add-queue", "show-in-folder", "delete-download", "go-album", "go-artist", "pin", "remove-playlist", "remove-queue"]
        );
        assert_eq!(
            ids(Kind::Collection { is_album: false }, Surface::Sheet, &ctx),
            ["shuffle", "play-next", "share", "add-queue", "download", "save-library", "pin", "edit", "delete-playlist"]
        );
        assert_eq!(ids(Kind::Artist, Surface::Sheet, &ctx), ["shuffle", "mix", "share", "open", "pin"]);
        assert_eq!(
            ids(Kind::Lyrics, Surface::Sheet, &ctx),
            ["lyric-source", "translation", "romanization", "refresh-lyrics", "low-power", "lyrics-settings"]
        );
    }

    #[test]
    fn tile_entry_sets_pin_first_and_emphasized() {
        let ctx = full();
        let song = build(Kind::TileSong, Surface::Sheet, &ctx);
        assert_eq!(
            song.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(),
            ["pin", "play-now", "play-next", "add-queue", "like", "show-in-folder", "delete-download"]
        );
        assert!(song[0].emphasized);
        let collection = build(Kind::TileCollection { is_album: true }, Surface::Sheet, &ctx);
        assert_eq!(collection.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(), ["pin", "open"]);
        assert!(collection[0].emphasized);
    }

    #[test]
    fn running_download_replaces_download_entries_with_cancel() {
        let mut ctx = full();
        ctx.download = DownloadState::Running;
        for (kind, surface) in [(Kind::Song, Surface::Desktop), (Kind::Song, Surface::Sheet), (Kind::TileSong, Surface::Sheet)] {
            let set = ids(kind, surface, &ctx);
            assert!(set.contains(&"cancel-download"), "{set:?}");
            assert!(!set.contains(&"download") && !set.contains(&"delete-download") && !set.contains(&"show-in-folder"), "{set:?}");
        }
        ctx.download = DownloadState::None;
        assert!(ids(Kind::Song, Surface::Desktop, &ctx).contains(&"download"));
        // A collection run offers its own cancel, apart from a song's.
        ctx.run_running = true;
        let set = ids(Kind::Collection { is_album: true }, Surface::Desktop, &ctx);
        assert!(set.contains(&"cancel-run") && !set.contains(&"download"));
    }

    #[test]
    fn unsettled_scope_shows_pin_disabled_everywhere() {
        let mut ctx = full();
        ctx.pin = PinState::Disabled;
        for (kind, surface) in [
            (Kind::Song, Surface::Desktop),
            (Kind::Song, Surface::Sheet),
            (Kind::Collection { is_album: true }, Surface::Desktop),
            (Kind::Collection { is_album: true }, Surface::Sheet),
            (Kind::Artist, Surface::Desktop),
            (Kind::Artist, Surface::Sheet),
            (Kind::TileSong, Surface::Sheet),
            (Kind::TileCollection { is_album: false }, Surface::Sheet),
        ] {
            let entries = build(kind, surface, &ctx);
            let pin = entries.iter().find(|e| e.id == Id::Pin).expect("pin entry is shown");
            assert!(!pin.enabled, "{kind:?} {surface:?}");
        }
    }

    #[test]
    fn no_automatic_grouping_entry_exists() {
        // The downloaded-songs grouping (playlist/album units) is deferred:
        // no menu offers it.
        let ctx = full();
        for kind in [Kind::Song, Kind::Collection { is_album: true }, Kind::Collection { is_album: false }, Kind::Artist, Kind::TileSong, Kind::TileCollection { is_album: true }, Kind::Lyrics] {
            for surface in [Surface::Sheet, Surface::Desktop] {
                for e in build(kind, surface, &ctx) {
                    assert!(!e.id.as_str().contains("group") && !e.label_key.contains("group"));
                }
            }
        }
    }
}

#[cfg(test)]
mod branch_tests {
    use super::*;

    fn has(kind: Kind, surface: Surface, ctx: &Ctx, id: &str) -> bool {
        build(kind, surface, ctx).iter().any(|e| e.id.as_str() == id)
    }

    #[test]
    fn saved_unknown_and_signed_out_branches() {
        let mut ctx = Ctx { logged_in: true, saved: None, ..Default::default() };
        // Desktop: unknown library state leaves the entry out.
        assert!(!has(Kind::Song, Surface::Desktop, &ctx, "save-library"));
        assert!(!has(Kind::Collection { is_album: true }, Surface::Desktop, &ctx, "save-library"));
        // Sheet collection: signed in, unknown reads as not saved.
        assert!(has(Kind::Collection { is_album: true }, Surface::Sheet, &ctx, "save-library"));
        // Signed out: no save entry on the sheet either.
        ctx.logged_in = false;
        assert!(!has(Kind::Collection { is_album: true }, Surface::Sheet, &ctx, "save-library"));
        // Known saved state shows it on both surfaces.
        ctx.logged_in = true;
        ctx.saved = Some(true);
        assert!(has(Kind::Song, Surface::Desktop, &ctx, "save-library"));
        assert!(has(Kind::Collection { is_album: false }, Surface::Sheet, &ctx, "save-library"));
    }

    #[test]
    fn running_branches_replace_download_entries() {
        let mut ctx = Ctx { run_running: true, ..Default::default() };
        for surface in [Surface::Desktop, Surface::Sheet] {
            assert!(has(Kind::Collection { is_album: true }, surface, &ctx, "cancel-run"));
            assert!(!has(Kind::Collection { is_album: true }, surface, &ctx, "download"));
        }
        ctx.run_running = false;
        ctx.download = DownloadState::Running;
        assert!(has(Kind::TileSong, Surface::Sheet, &ctx, "cancel-download"));
        assert!(!has(Kind::TileSong, Surface::Sheet, &ctx, "download"));
        // No collection-download deletion entry exists on any surface:
        // that operation is not approved, so no menu offers it.
        let ctx = Ctx { logged_in: true, saved: Some(true), has_list_folder: true, ..Default::default() };
        for kind in [Kind::Collection { is_album: true }, Kind::Collection { is_album: false }, Kind::TileCollection { is_album: true }] {
            for surface in [Surface::Desktop, Surface::Sheet] {
                assert!(!has(kind, surface, &ctx, "delete-downloads"), "{kind:?} {surface:?}");
            }
        }
    }

    #[test]
    fn remove_history_shown_only_when_allowed_on_both_surfaces() {
        let mut ctx = Ctx::default();
        for surface in [Surface::Desktop, Surface::Sheet] {
            assert!(!has(Kind::Song, surface, &ctx, "remove-history"), "{surface:?}");
        }
        ctx.remove_history = true;
        for surface in [Surface::Desktop, Surface::Sheet] {
            let entries = build(Kind::Song, surface, &ctx);
            let entry = entries.iter().find(|e| e.id == Id::RemoveHistory).expect("remove-history present");
            assert_eq!(entry.label_key, "ui-remove-history");
            assert!(entry.enabled);
        }
    }
}
