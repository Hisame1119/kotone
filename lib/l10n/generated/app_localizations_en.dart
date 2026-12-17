// ignore_for_file: deprecated_member_use

// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Kotone';

  @override
  String get commonClose => 'Close';

  @override
  String get commonBack => 'Back';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonSave => 'Save';

  @override
  String get commonDelete => 'Delete';

  @override
  String get commonClear => 'Clear';

  @override
  String get commonClearSearch => 'Clear';

  @override
  String get commonRetry => 'Retry';

  @override
  String get commonRefresh => 'Refresh';

  @override
  String get commonUpdate => 'Update';

  @override
  String get commonShowAll => 'Show all';

  @override
  String get commonCollapse => 'Collapse';

  @override
  String get commonMenu => 'Menu';

  @override
  String get commonShare => 'Share';

  @override
  String get commonCopy => 'Copy';

  @override
  String get commonDone => 'Done';

  @override
  String get commonOpen => 'Open';

  @override
  String get commonDetails => 'Details';

  @override
  String get commonLater => 'Later';

  @override
  String get commonApply => 'Apply';

  @override
  String get commonDownload => 'Download';

  @override
  String get commonPlay => 'Play';

  @override
  String get commonPause => 'Pause';

  @override
  String get commonNext => 'Next';

  @override
  String get commonPrevious => 'Previous';

  @override
  String get commonShuffle => 'Shuffle';

  @override
  String get commonPlayAll => 'Play all';

  @override
  String get commonOff => 'Off';

  @override
  String get commonOn => 'On';

  @override
  String get commonSystem => 'System';

  @override
  String get commonResetToDefault => 'Reset to default';

  @override
  String get navHome => 'Home';

  @override
  String get navSearch => 'Search';

  @override
  String get navLibrary => 'Library';

  @override
  String navExpandTab(String tab) {
    return 'Expand $tab tab';
  }

  @override
  String get accountTitle => 'Account';

  @override
  String get accountSettingsTooltip => 'Account & Settings';

  @override
  String get accountDownloads => 'Downloads';

  @override
  String accountDownloadsSummary(int count, String size) {
    return '$count songs · $size';
  }

  @override
  String get accountChangelog => 'Changelog';

  @override
  String get accountSettings => 'Settings';

  @override
  String get accountSignOut => 'Sign out';

  @override
  String get accountSignOutConfirm =>
      'Disconnect your YouTube Music account. Downloaded songs and app settings will be kept.';

  @override
  String get accountSignedInFallback => 'YouTube Music connected';

  @override
  String get accountPcServerLinked => 'PC server linked';

  @override
  String get accountSignInPrompt =>
      'Sign in to sync your library, liked songs and ratings with YouTube Music.';

  @override
  String get accountSignInGoogle => 'Sign in with Google';

  @override
  String get accountPasteCookie => 'Paste cookies';

  @override
  String get accountCookieSheetTitle => 'Sign in with Cookie header';

  @override
  String get accountCookieSheetHint =>
      'Paste the Cookie header (containing SAPISID or __Secure-3PAPISID) from a YouTube Music request. Stored only on this device.';

  @override
  String get accountSignIn => 'Sign in';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsGroupListening => 'Listening';

  @override
  String get settingsGroupLookAndApp => 'Appearance & App';

  @override
  String get settingsCatAudio => 'Playback & Audio';

  @override
  String get settingsCatLyrics => 'Lyrics & Translations';

  @override
  String get settingsCatDisplay => 'Appearance & Display';

  @override
  String get settingsCatStorage => 'Storage & Downloads';

  @override
  String get settingsCatGeneral => 'General & Connections';

  @override
  String get settingsCatAbout => 'About Kotone';

  @override
  String get settingsPlaybackSection => 'Playback';

  @override
  String get settingsAutoplayTitle => 'Autoplay';

  @override
  String get settingsAutoplaySubtitle =>
      'Keep playing similar songs when the queue ends.';

  @override
  String get settingsPlaybackSpeedTitle => 'Playback speed';

  @override
  String settingsPlaybackSpeedSubtitle(String speed) {
    return '$speed (resets to 1.0x on app restart)';
  }

  @override
  String get settingsPlaybackSpeedSessionNote =>
      'Resets to 1.0x each time the app opens';

  @override
  String get settingsPlaybackSpeedReset => 'Reset to 1.0x';

  @override
  String get settingsKeepScreenOnTitle =>
      'Keep the screen on while music plays';

  @override
  String get settingsKeepScreenOnSubtitle =>
      'Prevent the display from sleeping during playback.';

  @override
  String get settingsAudioQualitySection => 'Audio quality';

  @override
  String get settingsAudioQualityHigh => 'High quality (Premium)';

  @override
  String get settingsAudioQualityNormal => 'Normal';

  @override
  String get settingsAudioQualityFooterWeb =>
      'Web plays at normal quality. High quality is available in the mobile app with YouTube Premium.';

  @override
  String get settingsAudioQualityFooterNative =>
      'High quality streams up to ~256 kbps for Premium accounts and falls back to normal quality when unavailable.';

  @override
  String get settingsHistorySection => 'Playback history';

  @override
  String get settingsHistoryTitle => 'Record playback history';

  @override
  String get settingsHistoryFooter =>
      'Report signed-in playback to YouTube Music history (used for Recap). Offline playback of downloaded songs is not reported.';

  @override
  String get settingsContentSection => 'Content';

  @override
  String get settingsHideExplicitTitle => 'Hide explicit songs';

  @override
  String get settingsHideExplicitFooter =>
      'Leave songs marked E out of lists, search, the queue and autoplay. Currently playing songs finish and downloaded songs are kept.';

  @override
  String get settingsLyricsFetchSection => 'Lyrics sources';

  @override
  String get settingsLyricsProviderOrderTitle => 'Provider priority';

  @override
  String get settingsLyricsProviderOrderAllOff =>
      'All off (manual switch only)';

  @override
  String settingsLyricsProviderOrderSummary(
    int enabled,
    int total,
    String first,
  ) {
    return '$enabled/$total enabled · Top: $first';
  }

  @override
  String get settingsLyricsProviderOrderHeader =>
      'Drag to reorder · Toggle to enable or disable';

  @override
  String get settingsLyricsProviderOrderFooter =>
      'Higher providers take priority at the same sync level. Word-synced lyrics lock in first. Disabled providers can still be picked manually from the lyrics menu.';

  @override
  String get settingsLyricsProviderOrderReset => 'Reset default order';

  @override
  String get settingsLyricsTargetLangSection =>
      'Preferred translation language';

  @override
  String get settingsLyricsTargetLangFooter =>
      'Uses translations embedded in lyrics without machine translation (prefers the selected language when multiple exist).';

  @override
  String get settingsLyricsSubtextSection => 'Translation & Romanization';

  @override
  String get settingsLyricsShowTranslationTitle => 'Show translation';

  @override
  String get settingsLyricsShowTranslationSubtitle =>
      'Display translations included in lyrics data';

  @override
  String get settingsLyricsShowTranslitTitle => 'Show reading / romanization';

  @override
  String get settingsLyricsRomanOnlyTitle => 'Romanized lyrics only';

  @override
  String get settingsLyricsRomanOnlySubtitle =>
      'Replace original lines with romanization when available (falls back to original otherwise).';

  @override
  String get settingsLyricsAutoTranslitTitle =>
      'Auto romanization & transliteration';

  @override
  String get settingsLyricsAutoTranslitSubtitle =>
      'Generate Japanese kana readings and pronunciation guides automatically.';

  @override
  String get settingsLyricsAppearanceSection => 'Lyrics appearance';

  @override
  String get settingsLyricsFontSize => 'Font size';

  @override
  String get settingsLyricsFontWeight => 'Font weight';

  @override
  String get settingsLyricsSubtextSize => 'Translation & romanization size';

  @override
  String get settingsLyricsReset100 => 'Reset to 100%';

  @override
  String get settingsLyricsSyncSection => 'Lyrics sync';

  @override
  String get settingsLyricsGlobalOffsetTitle => 'Global timing offset';

  @override
  String get settingsLyricsGlobalOffsetFooter =>
      'Applied to all songs together with per-song offsets (+ delays lyrics, - advances lyrics).';

  @override
  String get settingsLyricsOffsetReset => 'Reset to 0';

  @override
  String get settingsAppearanceSection => 'Appearance';

  @override
  String get settingsAppearanceFooter =>
      'The fullscreen player and lyrics view stay dark for readability.';

  @override
  String get settingsThemeTitle => 'Theme';

  @override
  String get settingsThemeSystem => 'System';

  @override
  String get settingsThemeLight => 'Light';

  @override
  String get settingsThemeDark => 'Dark';

  @override
  String get settingsAccentColorTitle => 'Accent color';

  @override
  String get settingsAccentRose => 'Rose';

  @override
  String get settingsAccentSunset => 'Sunset';

  @override
  String get settingsAccentAmber => 'Amber';

  @override
  String get settingsAccentEmerald => 'Emerald';

  @override
  String get settingsAccentOcean => 'Ocean';

  @override
  String get settingsAccentViolet => 'Violet';

  @override
  String get settingsAccentMono => 'Monochrome';

  @override
  String get settingsAppIconTitle => 'App icon';

  @override
  String get settingsAppIconUnsupportedTitle =>
      'App icon switching is unavailable on this device';

  @override
  String get settingsAppIconUnsupportedSubtitle =>
      'Available in the iOS and Android apps.';

  @override
  String get settingsAppIconReset => 'Reset to default icon';

  @override
  String get settingsAppIconFooterAndroid =>
      'On Android, changing the icon may briefly close the app while the launcher updates.';

  @override
  String get settingsAppIconFooterIos =>
      'iOS will show a system confirmation dialog after changing the icon.';

  @override
  String get settingsLowPowerTitle => 'Low power mode';

  @override
  String get settingsLowPowerSubtitle =>
      'Reduce background blur and glow effects';

  @override
  String get settingsLandscapeTitle => 'Landscape layout';

  @override
  String settingsLandscapeSubtitle(String defaultState) {
    return 'Use the wide layout in landscape (device default: $defaultState)';
  }

  @override
  String get settingsPerfOverlayTitle =>
      'Frame timing overlay (FPS / UI / GPU)';

  @override
  String get settingsPerfOverlaySubtitle =>
      'Show rendering load over the last 30 frames at the top of the screen';

  @override
  String get settingsCacheSection => 'Local lyrics cache';

  @override
  String settingsCacheCount(int count) {
    return 'Cached: $count songs';
  }

  @override
  String get settingsCacheSubtitle =>
      'Keeps up to 60 songs (oldest replaced first)';

  @override
  String get settingsCacheCleared => 'Cleared lyrics and translation caches';

  @override
  String get settingsSmartDownloadsSection => 'Smart downloads';

  @override
  String get settingsSmartDownloadsFooter =>
      'Automatically save liked songs and playlists offline on launch. Manually downloaded songs are never removed automatically.';

  @override
  String get settingsSmartDownloadsRecentTitle => 'Recently played songs';

  @override
  String get settingsSmartDownloadsRecentSubtitle =>
      'Automatically download up to 20 recently played songs';

  @override
  String get settingsSmartDownloadsRefreshTitle => 'Refresh now';

  @override
  String get settingsSmartDownloadsRefreshing => 'Fetching candidates...';

  @override
  String get settingsSmartDownloadsRefreshSubtitle =>
      'Re-fetch and top up smart download candidates';

  @override
  String get settingsOfflineDownloadsSection => 'Offline downloads';

  @override
  String get settingsOfflineDownloadsFooter =>
      'Downloaded songs play even without an internet connection.';

  @override
  String settingsOfflineDownloadsCount(int count, String size) {
    return 'Saved: $count songs ($size)';
  }

  @override
  String get settingsClearAllDownloads => 'Delete all';

  @override
  String get settingsClearAllDownloadsTitle => 'Delete all downloads';

  @override
  String get settingsClearAllDownloadsMessage =>
      'Remove all offline songs from this device. This cannot be undone.';

  @override
  String get settingsGeneralSection => 'General';

  @override
  String get settingsGeneralFooter =>
      'Language changes apply immediately. Startup page applies on next launch.';

  @override
  String get settingsLanguageTitle => 'Language';

  @override
  String get settingsLanguageSystem => 'System';

  @override
  String get settingsLanguageJa => '日本語';

  @override
  String get settingsLanguageEn => 'English';

  @override
  String get settingsStartupTabTitle => 'Startup page';

  @override
  String get settingsBackupSection => 'Settings backup';

  @override
  String get settingsBackupFooter =>
      'Export display, playback and lyrics settings as JSON. Sign-in credentials, Unison private keys and caches are excluded.';

  @override
  String get settingsBackupExport => 'Export settings';

  @override
  String get settingsBackupImport => 'Import settings';

  @override
  String get settingsBackupExportTitle => 'Export settings';

  @override
  String get settingsBackupExportNotice =>
      'Sign-in credentials, Unison private keys, downloads and caches are not included.';

  @override
  String get settingsBackupImportTitle => 'Import settings';

  @override
  String get settingsBackupImportPrompt =>
      'Paste JSON (version: 1) exported from Kotone mobile settings.';

  @override
  String get settingsBackupImportAction => 'Review & import';

  @override
  String settingsBackupConfirmMessage(int count) {
    return 'Apply $count settings?';
  }

  @override
  String get settingsUnisonCurrentKeyId => 'Current Key ID';

  @override
  String get settingsUnisonKeyNotGenerated =>
      'Not generated yet (created automatically on first vote, request or export)';

  @override
  String get settingsUnisonExportId => 'Export ID';

  @override
  String get settingsUnisonImportId => 'Import ID';

  @override
  String get settingsUnisonRegistered => 'Registered on Unison';

  @override
  String get settingsUnisonLocalCreated => 'Created locally';

  @override
  String get settingsUpdateSection => 'Updates';

  @override
  String get settingsUpdateStandard => 'Standard';

  @override
  String get settingsUpdateEarly => 'Early access';

  @override
  String get settingsUpdateFooterStandard =>
      'Notify when a new stable version is published.';

  @override
  String get settingsUpdateFooterEarly =>
      'Enter the provided credentials to receive builds early. Falls back to standard updates if authentication fails.';

  @override
  String get settingsUpdateUsername => 'Username';

  @override
  String get settingsUpdatePassword => 'Password';

  @override
  String get settingsUpdatePasswordSaved => 'Saved';

  @override
  String get settingsUpdateClearCredential => 'Remove credentials';

  @override
  String get settingsLicensesSection => 'Licenses & Attribution';

  @override
  String get settingsLicensesFooter =>
      'Unison (top-priority lyrics source) is provided under the Unison Community License (personal, non-commercial, OSS only). Curator credits are shown at the bottom of the lyrics view.';

  @override
  String get settingsLicenseMit =>
      'Kotone is an open-source client developed under the MIT License.';

  @override
  String get settingsLicenseEjs =>
      'High-quality stream signature solving uses yt-dlp/ejs (Unlicense) with meriyah (ISC) and astring (MIT).';

  @override
  String get settingsOpenUnison => 'Open Unison';

  @override
  String get settingsDiagnosticsSection => 'Diagnostics';

  @override
  String get settingsCopyDiagnosticsTitle => 'Copy diagnostic log';

  @override
  String get settingsCopyDiagnosticsSubtitle =>
      'Copy recent playback and autoplay logs to the clipboard';

  @override
  String get settingsCopyDiagnosticsDone => 'Copied diagnostic log';

  @override
  String versionLineText(String version) {
    return 'Kotone Version $version (beta)';
  }

  @override
  String versionBuildLineText(String build) {
    return 'Build $build';
  }

  @override
  String get updateUpdatedTitle => 'App updated';

  @override
  String updateUpdatedMessage(String version) {
    return 'Updated to version $version (beta).';
  }

  @override
  String get updateAvailableTitle => 'Update available';

  @override
  String updateAvailableMessage(String version) {
    return 'Version $version (beta) is available.';
  }

  @override
  String get updateDontShowAgain => 'Don\'t show again for this version';

  @override
  String get homeMoodAll => 'All';

  @override
  String get homeMoodRelax => 'Relax';

  @override
  String get homeMoodWorkout => 'Workout';

  @override
  String get homeMoodFocus => 'Focus';

  @override
  String get homeMoodEnergize => 'Energize';

  @override
  String get homeMoodCommute => 'Commute';

  @override
  String get homeMoodSleep => 'Sleep';

  @override
  String homeMoodSpeedDial(String mood) {
    return '$mood Speed Dial';
  }

  @override
  String get homeRecentlyPlayed => 'Recently played';

  @override
  String get homeQuickAccess => 'Quick access';

  @override
  String get homeMoreToExplore => 'More to explore';

  @override
  String get homeLoadFailed => 'Couldn\'t load home feed';

  @override
  String get homeEmpty => 'Nothing to show yet';

  @override
  String get homeMoodEmpty => 'No matching songs found';

  @override
  String get homeRandomPlay => 'Play random';

  @override
  String get searchHint => 'Search artists, songs, albums';

  @override
  String get searchCloseTooltip => 'Close search';

  @override
  String get searchExecuteTooltip => 'Search';

  @override
  String get searchRecentTitle => 'Recent searches';

  @override
  String get searchClearAllTooltip => 'Clear all';

  @override
  String get searchRemoveHistoryTooltip => 'Remove from history';

  @override
  String get searchCategoriesTitle => 'Browse categories';

  @override
  String get searchExploreLoadFailed => 'Couldn\'t load explore shelves';

  @override
  String get searchNoResults => 'No results found';

  @override
  String get searchFilterAll => 'All';

  @override
  String get searchFilterSongs => 'Songs';

  @override
  String get searchFilterVideos => 'Videos';

  @override
  String get searchFilterAlbums => 'Albums';

  @override
  String get searchFilterArtists => 'Artists';

  @override
  String get searchFilterPlaylists => 'Playlists';

  @override
  String get libraryTitle => 'Library';

  @override
  String get libraryNewPlaylistTooltip => 'New playlist';

  @override
  String get libraryHistoryTooltip => 'History';

  @override
  String get libraryHistoryTitle => 'History';

  @override
  String get libraryHistoryEmpty =>
      'No playback history yet. Songs you play will appear here.';

  @override
  String get librarySortTooltip => 'Sort';

  @override
  String get librarySortRecent => 'Recent activity';

  @override
  String get librarySortAZ => 'A–Z';

  @override
  String get librarySortZA => 'Z–A';

  @override
  String get librarySwitchToList => 'Switch to list view';

  @override
  String get librarySwitchToGrid => 'Switch to grid view';

  @override
  String get libraryFilterDownloads => 'Downloads';

  @override
  String get libraryFilterPlaylists => 'Playlists';

  @override
  String get libraryFilterSongs => 'Songs';

  @override
  String get libraryFilterAlbums => 'Albums';

  @override
  String get libraryFilterArtists => 'Artists';

  @override
  String get libraryFilterProfiles => 'Profiles';

  @override
  String get librarySignInNotice =>
      'Sign in with Google to see your YouTube Music library.';

  @override
  String get libraryEmptyAll => 'Nothing in your library yet';

  @override
  String libraryEmptyFiltered(String filter) {
    return 'Nothing in $filter yet';
  }

  @override
  String get libraryDownloadsEmpty =>
      'Save songs offline from a song\'s menu or the player download button.';

  @override
  String get librarySmartDownloadsEnable => 'Turn on';

  @override
  String get librarySmartDownloadsBadgeHint =>
      'Smart downloads carry this icon';

  @override
  String get miniPlayerOtherDevice => 'Played on another device · ';

  @override
  String get playerNothingPlaying => 'Nothing is playing';

  @override
  String get playerTabUpNext => 'Up next';

  @override
  String get playerTabLyrics => 'Lyrics';

  @override
  String get playerTabRelated => 'Related';

  @override
  String get menuPlayNow => 'Play now';

  @override
  String get menuPlayNext => 'Play next';

  @override
  String get menuAddToQueue => 'Add to queue';

  @override
  String get menuAddToPlaylist => 'Add to playlist';

  @override
  String get menuRemoveFromPlaylist => 'Remove from playlist';

  @override
  String get menuStartMix => 'Start radio';

  @override
  String get menuLike => 'Like';

  @override
  String get menuUnlike => 'Remove like';

  @override
  String get menuDownload => 'Download';

  @override
  String get menuRemoveDownload => 'Remove download';

  @override
  String get menuCancelDownload => 'Cancel download';

  @override
  String get menuGoToAlbum => 'Go to album';

  @override
  String get menuGoToArtist => 'Go to artist';

  @override
  String get menuPinQuickAccess => 'Pin to Quick access';

  @override
  String get menuUnpin => 'Unpin';

  @override
  String get collectionAddSongs => 'Add songs';

  @override
  String get collectionSuggestions => 'Suggestions';

  @override
  String get collectionSuggestionsEmpty => 'No suggestions available';

  @override
  String get collectionEmpty => 'No songs found';

  @override
  String get artistSubscribe => 'Subscribe';

  @override
  String get artistSubscribed => 'Subscribed';

  @override
  String get artistRadio => 'Radio';

  @override
  String get artistLoadFailed => 'Couldn\'t load artist info';

  @override
  String artistUnsubscribeConfirm(String name) {
    return 'Unsubscribe from $name?';
  }

  @override
  String get artistUnsubscribeAction => 'Unsubscribe';

  @override
  String get playgroundTitle => 'Lyrics Playground';

  @override
  String get accountCookieMissing => 'SAPISID / __Secure-3PAPISID not found';

  @override
  String get accountSignInSuccess => 'Connected to your YouTube Music account';

  @override
  String get accountSignInFailed => 'Sign-in failed';

  @override
  String get settingsLyricsFontWeightDefault => 'Theme default';

  @override
  String get settingsLyricsFontWeightLight => 'Light';

  @override
  String get settingsLyricsFontWeightRegular => 'Regular';

  @override
  String get settingsLyricsFontWeightMedium => 'Medium';

  @override
  String get settingsLyricsFontWeightSemiBold => 'Semi-bold';

  @override
  String get settingsLyricsFontWeightBold => 'Bold';

  @override
  String get settingsLyricsFontWeightExtraBold => 'Extra bold';

  @override
  String settingsAppIconChangedAndroid(String name) {
    return 'App icon changed to \"$name\" (it may take a few seconds to update on your home screen)';
  }

  @override
  String settingsAppIconChangedIos(String name) {
    return 'App icon changed to \"$name\"';
  }

  @override
  String get settingsAppIconChangeFailed => 'Failed to change app icon';

  @override
  String get settingsDownloadsCleared => 'All offline downloads removed';

  @override
  String settingsDownloadsClearFailed(String error) {
    return 'Failed to remove offline downloads: $error';
  }

  @override
  String settingsSmartDownloadsSummary(
    int count,
    int sizeMb,
    String lastRefreshed,
  ) {
    return '$count songs (~$sizeMb MB) · Updated: $lastRefreshed';
  }

  @override
  String get settingsSmartLastRefreshedNever => 'Never';

  @override
  String get settingsSmartLastRefreshedJustNow => 'Just now';

  @override
  String settingsSmartLastRefreshedMinutesAgo(int minutes) {
    return '${minutes}m ago';
  }

  @override
  String settingsSmartLastRefreshedHoursAgo(int hours) {
    return '${hours}h ago';
  }

  @override
  String settingsSmartLastRefreshedDaysAgo(int days) {
    return '${days}d ago';
  }

  @override
  String get settingsBackupShareSubject => 'Kotone Settings Backup';

  @override
  String get settingsBackupCopied => 'Settings JSON copied to clipboard';

  @override
  String settingsBackupExportFailed(String error) {
    return 'Failed to export settings: $error';
  }

  @override
  String settingsBackupIgnoredKeysNote(int count) {
    return '\n($count unsupported keys will be ignored)';
  }

  @override
  String settingsBackupImported(int count) {
    return 'Imported $count settings';
  }

  @override
  String settingsBackupImportedWithWarning(int count, String warning) {
    return 'Applied $count settings (Note: $warning)';
  }

  @override
  String settingsBackupImportFailed(String error) {
    return 'Failed to import settings: $error';
  }

  @override
  String get settingsUnisonFooter =>
      'Anonymous ECDSA P-256 key pair used for Unison lyrics voting, requests, and issue reports. Compatible with the BetterLyrics browser extension via JSON.';

  @override
  String get settingsUnisonExportTitle => 'Export BetterLyrics / Unison ID';

  @override
  String get settingsUnisonExportWarning =>
      'This JSON is compatible with the BetterLyrics browser extension. It contains your private key—do not share it with others.';

  @override
  String get settingsUnisonExportCopied =>
      'Unison ID (JSON) copied to clipboard';

  @override
  String settingsUnisonExportFailed(String error) {
    return 'Failed to export Unison ID: $error';
  }

  @override
  String get settingsUnisonImportTitle => 'Import BetterLyrics / Unison ID';

  @override
  String get settingsUnisonImportPrompt =>
      'Paste Identity JSON (version: 1) exported from BetterLyrics or another device. Your current device ID will be overwritten.';

  @override
  String get settingsUnisonImportAction => 'Import';

  @override
  String settingsUnisonImported(String id) {
    return 'Imported Unison ID ($id)';
  }

  @override
  String settingsUnisonImportFailed(String error) {
    return 'Failed to import Unison ID: $error';
  }

  @override
  String get settingsUpdateMissingCredentials =>
      'Enter both username and password';

  @override
  String get settingsUpdateSaved => 'Saved';

  @override
  String get settingsUpdateSaveFailed => 'Couldn\'t save credentials';

  @override
  String get settingsUpdateDeleted => 'Deleted';

  @override
  String get lyricsProviderDescUnison => 'Word-synced · BetterLyrics community';

  @override
  String get lyricsProviderDescBetterLyrics =>
      'Apple / Musixmatch / Spotify TTML (shared server)';

  @override
  String get lyricsProviderDescAmll =>
      'Hand-crafted word-synced (CC0 · smaller catalog)';

  @override
  String get lyricsProviderDescBuaaa => 'Word-synced focused on Japanese songs';

  @override
  String get lyricsProviderDescLiriqo =>
      'Aggregated API incl. Apple Music (slower · fallback)';

  @override
  String get lyricsProviderDescLrchub => 'Word & line-synced (editable on web)';

  @override
  String get lyricsProviderDescLrclib => 'Line-synced LRC community';

  @override
  String get lyricsProviderDescNetease => 'Word-synced (YRC) / Line-synced';

  @override
  String get lyricsProviderDescKugou => 'Line-synced LRC';

  @override
  String get lyricsProviderDescYtmOfficial => 'YouTube Music official lyrics';

  @override
  String get lyricsProviderDescSample => 'Local sample';
}
