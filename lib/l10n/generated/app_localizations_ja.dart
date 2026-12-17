// ignore_for_file: deprecated_member_use

// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get appTitle => 'Kotone';

  @override
  String get commonClose => '閉じる';

  @override
  String get commonBack => '戻る';

  @override
  String get commonCancel => 'キャンセル';

  @override
  String get commonSave => '保存';

  @override
  String get commonDelete => '削除';

  @override
  String get commonClear => '消去';

  @override
  String get commonClearSearch => 'クリア';

  @override
  String get commonRetry => '再試行';

  @override
  String get commonRefresh => '再読み込み';

  @override
  String get commonUpdate => '更新';

  @override
  String get commonShowAll => 'すべて表示';

  @override
  String get commonCollapse => '折りたたむ';

  @override
  String get commonMenu => 'メニュー';

  @override
  String get commonShare => '共有';

  @override
  String get commonCopy => 'コピー';

  @override
  String get commonDone => '完了';

  @override
  String get commonOpen => '開く';

  @override
  String get commonDetails => '詳細';

  @override
  String get commonLater => 'あとで';

  @override
  String get commonApply => '適用する';

  @override
  String get commonDownload => 'ダウンロード';

  @override
  String get commonPlay => '再生';

  @override
  String get commonPause => '一時停止';

  @override
  String get commonNext => '次の曲';

  @override
  String get commonPrevious => '前の曲';

  @override
  String get commonShuffle => 'シャッフル再生';

  @override
  String get commonPlayAll => 'すべて再生';

  @override
  String get commonOff => 'オフ';

  @override
  String get commonOn => 'オン';

  @override
  String get commonSystem => 'システム';

  @override
  String get commonResetToDefault => '既定に戻す';

  @override
  String get navHome => 'ホーム';

  @override
  String get navSearch => '検索';

  @override
  String get navLibrary => 'ライブラリ';

  @override
  String navExpandTab(String tab) {
    return '$tabタブを展開';
  }

  @override
  String get accountTitle => 'アカウント';

  @override
  String get accountSettingsTooltip => '設定・アカウント';

  @override
  String get accountDownloads => 'ダウンロード';

  @override
  String accountDownloadsSummary(int count, String size) {
    return '$count 曲・$size';
  }

  @override
  String get accountChangelog => '更新履歴';

  @override
  String get accountSettings => '設定';

  @override
  String get accountSignOut => 'ログアウト';

  @override
  String get accountSignOutConfirm =>
      'YouTube Music アカウントとの連携を解除します。ダウンロード済みの曲と設定は残ります。';

  @override
  String get accountSignedInFallback => 'YouTube Music 連携済み';

  @override
  String get accountPcServerLinked => 'PC サーバ連携中';

  @override
  String get accountSignInPrompt =>
      'ログインするとライブラリ・いいね済み楽曲・高評価操作を YouTube Music と同期できます。';

  @override
  String get accountSignInGoogle => 'Google でログイン';

  @override
  String get accountPasteCookie => 'Cookie を貼り付け';

  @override
  String get accountCookieSheetTitle => 'Cookie ヘッダでサインイン';

  @override
  String get accountCookieSheetHint =>
      'YouTube Music のリクエストに含まれる Cookie 文字列（SAPISID または __Secure-3PAPISID を含む値）を貼り付けてください。端末内のみに保存されます。';

  @override
  String get accountSignIn => 'サインイン';

  @override
  String get settingsTitle => '設定';

  @override
  String get settingsGroupListening => 'リスニング';

  @override
  String get settingsGroupLookAndApp => '外観・アプリ';

  @override
  String get settingsCatAudio => '再生と音質';

  @override
  String get settingsCatLyrics => '歌詞と対訳';

  @override
  String get settingsCatDisplay => '外観と表示';

  @override
  String get settingsCatStorage => 'ストレージとダウンロード';

  @override
  String get settingsCatGeneral => '一般・連携';

  @override
  String get settingsCatAbout => 'Kotone について';

  @override
  String get settingsPlaybackSection => '再生';

  @override
  String get settingsAutoplayTitle => '自動再生';

  @override
  String get settingsAutoplaySubtitle => '再生キューが終わったら、似た曲を続けて再生します';

  @override
  String get settingsPlaybackSpeedTitle => '再生速度';

  @override
  String settingsPlaybackSpeedSubtitle(String speed) {
    return '$speed（アプリ起動ごとに 1.0x に戻ります）';
  }

  @override
  String get settingsPlaybackSpeedSessionNote => 'アプリを起動するたびに 1.0x に戻ります';

  @override
  String get settingsPlaybackSpeedReset => '1.0x に戻す';

  @override
  String get settingsKeepScreenOnTitle => '音楽の再生中は画面をオンに保つ';

  @override
  String get settingsKeepScreenOnSubtitle => '再生中に画面が自動でスリープしないようにします';

  @override
  String get settingsAudioQualitySection => '音質';

  @override
  String get settingsAudioQualityHigh => '高音質（Premium）';

  @override
  String get settingsAudioQualityNormal => '通常';

  @override
  String get settingsAudioQualityFooterWeb =>
      'Web 版は通常音質で再生します。高音質はアプリ版（Premium アカウント）で利用できます。';

  @override
  String get settingsAudioQualityFooterNative =>
      '高音質は Premium アカウントで約256kbps になります。取得できない場合は自動で通常音質に切り替わります。';

  @override
  String get settingsHistorySection => '再生履歴';

  @override
  String get settingsHistoryTitle => '再生履歴に記録';

  @override
  String get settingsHistoryFooter =>
      'ログイン中にアプリで再生した曲を、YouTube Music の再生履歴（Recap の集計対象）に記録します。ダウンロード済みの曲のオフライン再生は記録しません。';

  @override
  String get settingsContentSection => 'コンテンツ';

  @override
  String get settingsHideExplicitTitle => '露骨な表現を含む曲を非表示';

  @override
  String get settingsHideExplicitFooter =>
      'E マークの付いた曲を一覧、検索、再生キュー、自動再生から除外します。再生中の曲は最後まで流れます。ダウンロード済みの曲は除外されません。';

  @override
  String get settingsLyricsFetchSection => '歌詞の取得';

  @override
  String get settingsLyricsProviderOrderTitle => '歌詞の取得順序';

  @override
  String get settingsLyricsProviderOrderAllOff => 'すべてオフ（手動切替のみ）';

  @override
  String settingsLyricsProviderOrderSummary(
    int enabled,
    int total,
    String first,
  ) {
    return '$enabled/$total 件有効・先頭: $first';
  }

  @override
  String get settingsLyricsProviderOrderHeader => 'ドラッグで優先順を変更・スイッチでオン/オフ';

  @override
  String get settingsLyricsProviderOrderFooter =>
      '上にあるプロバイダほど優先されます（同じ同期精度の場合）。単語同期が見つかると確定します。オフにしたプロバイダは自動取得から除外されますが、歌詞画面の左上メニューから個別に選択できます。';

  @override
  String get settingsLyricsProviderOrderReset => '初期順序に戻す';

  @override
  String get settingsLyricsTargetLangSection => '優先する歌詞対訳の言語';

  @override
  String get settingsLyricsTargetLangFooter =>
      '自動翻訳は使わず、歌詞に付属する対訳を採用します（複数言語がある場合は選択言語を優先）。';

  @override
  String get settingsLyricsSubtextSection => '対訳・ローマ字';

  @override
  String get settingsLyricsShowTranslationTitle => '対訳を表示';

  @override
  String get settingsLyricsShowTranslationSubtitle => '歌詞データに付属する対訳を表示します';

  @override
  String get settingsLyricsShowTranslitTitle => '読み仮名・ローマ字を表示';

  @override
  String get settingsLyricsRomanOnlyTitle => 'ローマ字歌詞のみ表示';

  @override
  String get settingsLyricsRomanOnlySubtitle =>
      '原文の代わりにローマ字・読み仮名を表示します（データがない行は原文を表示）';

  @override
  String get settingsLyricsAutoTranslitTitle => '自動ローマ字・音訳を有効化';

  @override
  String get settingsLyricsAutoTranslitSubtitle => '日本語かな変換と外国語発音ガイドを補完します';

  @override
  String get settingsLyricsAppearanceSection => '歌詞の見た目';

  @override
  String get settingsLyricsFontSize => '文字サイズ';

  @override
  String get settingsLyricsFontWeight => '字の太さ';

  @override
  String get settingsLyricsSubtextSize => '訳・ローマ字の大きさ';

  @override
  String get settingsLyricsReset100 => '100% に戻す';

  @override
  String get settingsLyricsSyncSection => '歌詞の同期';

  @override
  String get settingsLyricsGlobalOffsetTitle => '全体のタイミング調整';

  @override
  String get settingsLyricsGlobalOffsetFooter =>
      'すべての曲に共通で適用するタイミング調整です。曲別の調整と合算されます（+ で遅く、- で早く）。';

  @override
  String get settingsLyricsOffsetReset => '0 に戻す';

  @override
  String get settingsAppearanceSection => '外観';

  @override
  String get settingsAppearanceFooter => '全画面プレイヤーと歌詞画面は視認性のためダーク表示を維持します。';

  @override
  String get settingsThemeTitle => 'テーマ';

  @override
  String get settingsThemeSystem => 'システム';

  @override
  String get settingsThemeLight => 'ライト';

  @override
  String get settingsThemeDark => 'ダーク';

  @override
  String get settingsAccentColorTitle => 'アクセントカラー';

  @override
  String get settingsAccentRose => 'ローズ';

  @override
  String get settingsAccentSunset => 'サンセット';

  @override
  String get settingsAccentAmber => 'アンバー';

  @override
  String get settingsAccentEmerald => 'エメラルド';

  @override
  String get settingsAccentOcean => 'オーシャン';

  @override
  String get settingsAccentViolet => 'バイオレット';

  @override
  String get settingsAccentMono => 'モノクロ';

  @override
  String get settingsAppIconTitle => 'アプリアイコン';

  @override
  String get settingsAppIconUnsupportedTitle => 'この端末ではアイコン変更を利用できません';

  @override
  String get settingsAppIconUnsupportedSubtitle =>
      'iOS または Android 端末のアプリから変更できます';

  @override
  String get settingsAppIconReset => 'デフォルトのアイコンに戻す';

  @override
  String get settingsAppIconFooterAndroid =>
      'Android の仕様上、アイコンを切り替えるとホーム画面の更新に伴いアプリが一時的に閉じることがあります。';

  @override
  String get settingsAppIconFooterIos => 'iOS では変更後にシステムの確認ダイアログが表示されます。';

  @override
  String get settingsLowPowerTitle => '省電力モード';

  @override
  String get settingsLowPowerSubtitle => '背景ぼかし・グロー演出を軽量化します';

  @override
  String get settingsLandscapeTitle => '横画面レイアウト';

  @override
  String settingsLandscapeSubtitle(String defaultState) {
    return '横向きのときにワイドレイアウトを使います（この端末の初期値: $defaultState）';
  }

  @override
  String get settingsPerfOverlayTitle => 'フレームタイミング計測（FPS / UI / GPU）';

  @override
  String get settingsPerfOverlaySubtitle => '画面上部に直近 30 フレームの描画負荷を表示します';

  @override
  String get settingsCacheSection => '端末内歌詞キャッシュ';

  @override
  String settingsCacheCount(int count) {
    return '保存済み: $count 曲';
  }

  @override
  String get settingsCacheSubtitle => '最大 60 曲を保持します（古いものから入れ替え）';

  @override
  String get settingsCacheCleared => '歌詞・翻訳キャッシュを消去しました';

  @override
  String get settingsSmartDownloadsSection => 'スマートダウンロード';

  @override
  String get settingsSmartDownloadsFooter =>
      'アプリ起動時にお気に入りの曲やプレイリストを自動でオフライン保存します。手動ダウンロードした曲は自動削除されません。';

  @override
  String get settingsSmartDownloadsRecentTitle => '最近再生した曲';

  @override
  String get settingsSmartDownloadsRecentSubtitle =>
      '最近再生した曲を最大 20 曲まで自動ダウンロードします';

  @override
  String get settingsSmartDownloadsRefreshTitle => '今すぐ更新';

  @override
  String get settingsSmartDownloadsRefreshing => '候補を取得中...';

  @override
  String get settingsSmartDownloadsRefreshSubtitle =>
      'スマートダウンロードの候補を再取得して補充します';

  @override
  String get settingsOfflineDownloadsSection => 'オフラインダウンロード';

  @override
  String get settingsOfflineDownloadsFooter => 'ダウンロードした曲は、通信がなくても再生できます。';

  @override
  String settingsOfflineDownloadsCount(int count, String size) {
    return '保存済み: $count 曲（$size）';
  }

  @override
  String get settingsClearAllDownloads => 'すべて削除';

  @override
  String get settingsClearAllDownloadsTitle => 'ダウンロードをすべて削除';

  @override
  String get settingsClearAllDownloadsMessage =>
      'オフライン保存した曲をすべて端末から削除します。この操作は取り消せません。';

  @override
  String get settingsGeneralSection => '一般';

  @override
  String get settingsGeneralFooter => '表示言語は即時反映されます。起動時のページは次回の起動から反映されます。';

  @override
  String get settingsLanguageTitle => '表示言語';

  @override
  String get settingsLanguageSystem => 'システム';

  @override
  String get settingsLanguageJa => '日本語';

  @override
  String get settingsLanguageEn => 'English';

  @override
  String get settingsStartupTabTitle => '起動時のページ';

  @override
  String get settingsBackupSection => '設定のバックアップ';

  @override
  String get settingsBackupFooter =>
      'アプリの表示・再生・歌詞などの設定を JSON 形式で書き出します。ログイン情報・Unison 秘密鍵・キャッシュは含まれません。';

  @override
  String get settingsBackupExport => '設定をエクスポート';

  @override
  String get settingsBackupImport => '設定をインポート';

  @override
  String get settingsBackupExportTitle => '設定のエクスポート';

  @override
  String get settingsBackupExportNotice =>
      'ログイン情報・Unison 秘密鍵・ダウンロードやキャッシュは含まれません。';

  @override
  String get settingsBackupImportTitle => '設定のインポート';

  @override
  String get settingsBackupImportPrompt =>
      'Kotone モバイル設定からエクスポートした JSON（version: 1）を貼り付けてください。';

  @override
  String get settingsBackupImportAction => '確認してインポート';

  @override
  String settingsBackupConfirmMessage(int count) {
    return '$count 件の設定を適用します。よろしいですか？';
  }

  @override
  String get settingsUnisonCurrentKeyId => '現在の Key ID';

  @override
  String get settingsUnisonKeyNotGenerated => '未生成（初回投票・リクエスト・エクスポート時に自動作成）';

  @override
  String get settingsUnisonExportId => 'ID をエクスポート';

  @override
  String get settingsUnisonImportId => 'ID をインポート';

  @override
  String get settingsUnisonRegistered => 'Unison 登録済み';

  @override
  String get settingsUnisonLocalCreated => 'ローカル作成済み';

  @override
  String get settingsUpdateSection => 'アップデート';

  @override
  String get settingsUpdateStandard => '通常';

  @override
  String get settingsUpdateEarly => '早めに受け取る';

  @override
  String get settingsUpdateFooterStandard => '新しいバージョンが公開されたときに通知します。';

  @override
  String get settingsUpdateFooterEarly =>
      '案内された認証情報を入力すると、新しいバージョンを早めに受け取れます。認証できない場合は通常の受け取り方で確認します。';

  @override
  String get settingsUpdateUsername => 'ユーザー名';

  @override
  String get settingsUpdatePassword => 'パスワード';

  @override
  String get settingsUpdatePasswordSaved => '保存済み';

  @override
  String get settingsUpdateClearCredential => '認証情報を削除';

  @override
  String get settingsLicensesSection => 'ライセンス・帰属表示';

  @override
  String get settingsLicensesFooter =>
      '最優先歌詞プロバイダとして利用する Unison には Unison Community License が適用されます（個人利用・非営利・OSS 限定）。歌詞表示画面の末尾に Unison および投稿キュレーターのクレジットを表示しています。';

  @override
  String get settingsLicenseMit =>
      'Kotone は MIT License の下で開発されているオープンソース・クライアントです。';

  @override
  String get settingsLicenseEjs =>
      '高音質再生の署名解読には yt-dlp/ejs の EJS ソルバー（Unlicense）を使用します。同梱ライブラリは meriyah（ISC License）および astring（MIT License）です。';

  @override
  String get settingsOpenUnison => 'Unison を開く';

  @override
  String get settingsDiagnosticsSection => '診断';

  @override
  String get settingsCopyDiagnosticsTitle => '診断ログをコピー';

  @override
  String get settingsCopyDiagnosticsSubtitle => '直近の再生・自動再生ログをクリップボードへコピーします';

  @override
  String get settingsCopyDiagnosticsDone => '診断ログをコピーしました';

  @override
  String versionLineText(String version) {
    return 'Kotone バージョン $version (beta)';
  }

  @override
  String versionBuildLineText(String build) {
    return 'ビルド $build';
  }

  @override
  String get updateUpdatedTitle => 'アップデートしました';

  @override
  String updateUpdatedMessage(String version) {
    return 'バージョン $version (beta) にアップデートしました。';
  }

  @override
  String get updateAvailableTitle => '新しいバージョンがあります';

  @override
  String updateAvailableMessage(String version) {
    return 'バージョン $version (beta) が公開されています。';
  }

  @override
  String get updateDontShowAgain => 'このバージョンでは二度と表示しない';

  @override
  String get homeMoodAll => 'すべて';

  @override
  String get homeMoodRelax => 'リラックス';

  @override
  String get homeMoodWorkout => 'ワークアウト';

  @override
  String get homeMoodFocus => '集中';

  @override
  String get homeMoodEnergize => 'エナジー';

  @override
  String get homeMoodCommute => '通勤・通学';

  @override
  String get homeMoodSleep => '睡眠';

  @override
  String homeMoodSpeedDial(String mood) {
    return '$mood のスピードダイヤル';
  }

  @override
  String get homeRecentlyPlayed => '最近再生した曲';

  @override
  String get homeQuickAccess => 'クイックアクセス';

  @override
  String get homeMoreToExplore => 'さらにチェック';

  @override
  String get homeLoadFailed => 'ホームフィードを読み込めませんでした';

  @override
  String get homeEmpty => '表示できるおすすめ項目がありません';

  @override
  String get homeMoodEmpty => '該当する楽曲が見つかりませんでした';

  @override
  String get homeRandomPlay => 'ランダム再生';

  @override
  String get searchHint => 'アーティスト、曲、アルバムを検索';

  @override
  String get searchCloseTooltip => '検索を閉じる';

  @override
  String get searchExecuteTooltip => '検索実行';

  @override
  String get searchRecentTitle => '最近の検索';

  @override
  String get searchClearAllTooltip => 'すべて削除';

  @override
  String get searchRemoveHistoryTooltip => '履歴から削除';

  @override
  String get searchCategoriesTitle => 'カテゴリから探す';

  @override
  String get searchExploreLoadFailed => 'おすすめ発見棚を読み込めませんでした';

  @override
  String get searchNoResults => '検索結果が見つかりませんでした';

  @override
  String get searchFilterAll => 'すべて';

  @override
  String get searchFilterSongs => '曲';

  @override
  String get searchFilterVideos => '動画';

  @override
  String get searchFilterAlbums => 'アルバム';

  @override
  String get searchFilterArtists => 'アーティスト';

  @override
  String get searchFilterPlaylists => 'プレイリスト';

  @override
  String get libraryTitle => 'ライブラリ';

  @override
  String get libraryNewPlaylistTooltip => '新しいプレイリスト';

  @override
  String get libraryHistoryTooltip => '履歴';

  @override
  String get libraryHistoryTitle => '履歴';

  @override
  String get libraryHistoryEmpty => 'まだ再生履歴がありません。曲を再生するとここに記録されます';

  @override
  String get librarySortTooltip => '並び替え';

  @override
  String get librarySortRecent => '最近のアクティビティ';

  @override
  String get librarySortAZ => 'A〜Z';

  @override
  String get librarySortZA => 'Z〜A';

  @override
  String get librarySwitchToList => 'リスト表示に切替';

  @override
  String get librarySwitchToGrid => 'グリッド表示に切替';

  @override
  String get libraryFilterDownloads => 'ダウンロード';

  @override
  String get libraryFilterPlaylists => 'プレイリスト';

  @override
  String get libraryFilterSongs => '曲';

  @override
  String get libraryFilterAlbums => 'アルバム';

  @override
  String get libraryFilterArtists => 'アーティスト';

  @override
  String get libraryFilterProfiles => 'プロフィール';

  @override
  String get librarySignInNotice =>
      'Google アカウントにログインすると、YouTube Music のライブラリが表示されます';

  @override
  String get libraryEmptyAll => 'ライブラリに表示できる項目がありません';

  @override
  String libraryEmptyFiltered(String filter) {
    return '$filterに表示できる項目がありません';
  }

  @override
  String get libraryDownloadsEmpty => '曲メニューやプレイヤーのダウンロードボタンからオフライン保存できます';

  @override
  String get librarySmartDownloadsEnable => 'オンにする';

  @override
  String get librarySmartDownloadsBadgeHint => 'スマートダウンロードにはこのアイコンが付きます';

  @override
  String get miniPlayerOtherDevice => '他の端末で再生 · ';

  @override
  String get playerNothingPlaying => '再生中の楽曲はありません';

  @override
  String get playerTabUpNext => '次の曲';

  @override
  String get playerTabLyrics => '歌詞';

  @override
  String get playerTabRelated => '関連';

  @override
  String get menuPlayNow => '今すぐ再生';

  @override
  String get menuPlayNext => '次に再生';

  @override
  String get menuAddToQueue => 'キューに追加';

  @override
  String get menuAddToPlaylist => 'プレイリストに追加';

  @override
  String get menuRemoveFromPlaylist => 'プレイリストから削除';

  @override
  String get menuStartMix => 'ミックスを再生';

  @override
  String get menuLike => 'いいね';

  @override
  String get menuUnlike => 'いいね解除';

  @override
  String get menuDownload => 'ダウンロード';

  @override
  String get menuRemoveDownload => 'ダウンロードを削除';

  @override
  String get menuCancelDownload => 'ダウンロードをキャンセル';

  @override
  String get menuGoToAlbum => 'アルバムに移動';

  @override
  String get menuGoToArtist => 'アーティストに移動';

  @override
  String get menuPinQuickAccess => 'クイックアクセスにピン止め';

  @override
  String get menuUnpin => 'ピン止めを解除';

  @override
  String get collectionAddSongs => '曲を追加';

  @override
  String get collectionSuggestions => 'おすすめ';

  @override
  String get collectionSuggestionsEmpty => 'おすすめはありません';

  @override
  String get collectionEmpty => '楽曲が見つかりませんでした';

  @override
  String get artistSubscribe => '登録';

  @override
  String get artistSubscribed => '登録済み';

  @override
  String get artistRadio => 'ミックス';

  @override
  String get artistLoadFailed => 'アーティスト情報を読み込めませんでした';

  @override
  String artistUnsubscribeConfirm(String name) {
    return '$name の登録を解除しますか？';
  }

  @override
  String get artistUnsubscribeAction => '登録解除';

  @override
  String get playgroundTitle => '歌詞プレイグラウンド';

  @override
  String get accountCookieMissing => 'SAPISID / __Secure-3PAPISID が見つかりません';

  @override
  String get accountSignInSuccess => 'YouTube Music アカウントと連携しました';

  @override
  String get accountSignInFailed => 'サインインに失敗しました';

  @override
  String get settingsLyricsFontWeightDefault => 'テーマの既定';

  @override
  String get settingsLyricsFontWeightLight => '細';

  @override
  String get settingsLyricsFontWeightRegular => '標準';

  @override
  String get settingsLyricsFontWeightMedium => '中';

  @override
  String get settingsLyricsFontWeightSemiBold => '中太';

  @override
  String get settingsLyricsFontWeightBold => '太字';

  @override
  String get settingsLyricsFontWeightExtraBold => '極太';

  @override
  String settingsAppIconChangedAndroid(String name) {
    return 'アプリアイコンを「$name」へ変更しました（ホーム画面の反映まで数秒かかる場合があります）';
  }

  @override
  String settingsAppIconChangedIos(String name) {
    return 'アプリアイコンを「$name」へ変更しました';
  }

  @override
  String get settingsAppIconChangeFailed => 'アイコンの変更に失敗しました';

  @override
  String get settingsDownloadsCleared => 'オフラインダウンロードをすべて削除しました';

  @override
  String settingsDownloadsClearFailed(String error) {
    return 'オフラインダウンロードの削除に失敗しました: $error';
  }

  @override
  String settingsSmartDownloadsSummary(
    int count,
    int sizeMb,
    String lastRefreshed,
  ) {
    return '$count 曲（約 $sizeMb MB）・最終更新: $lastRefreshed';
  }

  @override
  String get settingsSmartLastRefreshedNever => '未更新';

  @override
  String get settingsSmartLastRefreshedJustNow => 'たった今';

  @override
  String settingsSmartLastRefreshedMinutesAgo(int minutes) {
    return '$minutes 分前';
  }

  @override
  String settingsSmartLastRefreshedHoursAgo(int hours) {
    return '$hours 時間前';
  }

  @override
  String settingsSmartLastRefreshedDaysAgo(int days) {
    return '$days 日前';
  }

  @override
  String get settingsBackupShareSubject => 'Kotone 設定バックアップ';

  @override
  String get settingsBackupCopied => '設定 JSON をクリップボードにコピーしました';

  @override
  String settingsBackupExportFailed(String error) {
    return '設定のエクスポートに失敗しました: $error';
  }

  @override
  String settingsBackupIgnoredKeysNote(int count) {
    return '\n（未対応の $count 件のキーは無視されます）';
  }

  @override
  String settingsBackupImported(int count) {
    return '$count 件の設定をインポートしました';
  }

  @override
  String settingsBackupImportedWithWarning(int count, String warning) {
    return '$count 件を適用しました（注意: $warning）';
  }

  @override
  String settingsBackupImportFailed(String error) {
    return '設定のインポートに失敗しました: $error';
  }

  @override
  String get settingsUnisonFooter =>
      'Unison 歌詞への投票・歌詞リクエスト・問題報告に使う匿名 ECDSA P-256 鍵ペアです。BetterLyrics ブラウザ拡張と JSON 形式で相互に引き継げます。';

  @override
  String get settingsUnisonExportTitle => 'BetterLyrics / Unison ID エクスポート';

  @override
  String get settingsUnisonExportWarning =>
      'BetterLyrics ブラウザ拡張と互換性のある JSON です。秘密鍵が含まれるため、第三者には共有しないでください。';

  @override
  String get settingsUnisonExportCopied => 'Unison ID（JSON）をクリップボードにコピーしました';

  @override
  String settingsUnisonExportFailed(String error) {
    return 'Unison ID のエクスポートに失敗しました: $error';
  }

  @override
  String get settingsUnisonImportTitle => 'BetterLyrics / Unison ID インポート';

  @override
  String get settingsUnisonImportPrompt =>
      'BetterLyrics 拡張機能または別端末からエクスポートした Identity JSON（version: 1）を貼り付けてください。現在の端末 ID は上書きされます。';

  @override
  String get settingsUnisonImportAction => 'インポート';

  @override
  String settingsUnisonImported(String id) {
    return 'Unison ID（$id）をインポートしました';
  }

  @override
  String settingsUnisonImportFailed(String error) {
    return 'Unison ID のインポートに失敗しました: $error';
  }

  @override
  String get settingsUpdateMissingCredentials => 'ユーザー名とパスワードを入力してください';

  @override
  String get settingsUpdateSaved => '保存しました';

  @override
  String get settingsUpdateSaveFailed => '保存できませんでした';

  @override
  String get settingsUpdateDeleted => '削除しました';

  @override
  String get lyricsProviderDescUnison => '単語同期対応・BetterLyrics コミュニティ';

  @override
  String get lyricsProviderDescBetterLyrics =>
      'Apple / Musixmatch / Spotify 由来の TTML（共用サーバー）';

  @override
  String get lyricsProviderDescAmll => '有志が手で付けた単語同期（CC0・収録は少なめ）';

  @override
  String get lyricsProviderDescBuaaa => '日本語の曲が中心の単語同期';

  @override
  String get lyricsProviderDescLiriqo =>
      'Apple Music などを束ねた API（応答が遅め・最後の手段向き）';

  @override
  String get lyricsProviderDescLrchub => '単語・行同期対応（サイトで直接編集可）';

  @override
  String get lyricsProviderDescLrclib => '行同期 LRC コミュニティ';

  @override
  String get lyricsProviderDescNetease => '単語同期 (YRC) / 行同期';

  @override
  String get lyricsProviderDescKugou => '行同期 LRC';

  @override
  String get lyricsProviderDescYtmOfficial => 'YouTube Music 公式歌詞';

  @override
  String get lyricsProviderDescSample => 'ローカルサンプル';
}
