// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ja.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ja'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In ja, this message translates to:
  /// **'Kotone'**
  String get appTitle;

  /// No description provided for @commonClose.
  ///
  /// In ja, this message translates to:
  /// **'閉じる'**
  String get commonClose;

  /// No description provided for @commonBack.
  ///
  /// In ja, this message translates to:
  /// **'戻る'**
  String get commonBack;

  /// No description provided for @commonCancel.
  ///
  /// In ja, this message translates to:
  /// **'キャンセル'**
  String get commonCancel;

  /// No description provided for @commonSave.
  ///
  /// In ja, this message translates to:
  /// **'保存'**
  String get commonSave;

  /// No description provided for @commonDelete.
  ///
  /// In ja, this message translates to:
  /// **'削除'**
  String get commonDelete;

  /// No description provided for @commonClear.
  ///
  /// In ja, this message translates to:
  /// **'消去'**
  String get commonClear;

  /// No description provided for @commonClearSearch.
  ///
  /// In ja, this message translates to:
  /// **'クリア'**
  String get commonClearSearch;

  /// No description provided for @commonRetry.
  ///
  /// In ja, this message translates to:
  /// **'再試行'**
  String get commonRetry;

  /// No description provided for @commonRefresh.
  ///
  /// In ja, this message translates to:
  /// **'再読み込み'**
  String get commonRefresh;

  /// No description provided for @commonUpdate.
  ///
  /// In ja, this message translates to:
  /// **'更新'**
  String get commonUpdate;

  /// No description provided for @commonShowAll.
  ///
  /// In ja, this message translates to:
  /// **'すべて表示'**
  String get commonShowAll;

  /// No description provided for @commonCollapse.
  ///
  /// In ja, this message translates to:
  /// **'折りたたむ'**
  String get commonCollapse;

  /// No description provided for @commonMenu.
  ///
  /// In ja, this message translates to:
  /// **'メニュー'**
  String get commonMenu;

  /// No description provided for @commonShare.
  ///
  /// In ja, this message translates to:
  /// **'共有'**
  String get commonShare;

  /// No description provided for @commonCopy.
  ///
  /// In ja, this message translates to:
  /// **'コピー'**
  String get commonCopy;

  /// No description provided for @commonDone.
  ///
  /// In ja, this message translates to:
  /// **'完了'**
  String get commonDone;

  /// No description provided for @commonOpen.
  ///
  /// In ja, this message translates to:
  /// **'開く'**
  String get commonOpen;

  /// No description provided for @commonDetails.
  ///
  /// In ja, this message translates to:
  /// **'詳細'**
  String get commonDetails;

  /// No description provided for @commonLater.
  ///
  /// In ja, this message translates to:
  /// **'あとで'**
  String get commonLater;

  /// No description provided for @commonApply.
  ///
  /// In ja, this message translates to:
  /// **'適用する'**
  String get commonApply;

  /// No description provided for @commonDownload.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロード'**
  String get commonDownload;

  /// No description provided for @commonPlay.
  ///
  /// In ja, this message translates to:
  /// **'再生'**
  String get commonPlay;

  /// No description provided for @commonPause.
  ///
  /// In ja, this message translates to:
  /// **'一時停止'**
  String get commonPause;

  /// No description provided for @commonNext.
  ///
  /// In ja, this message translates to:
  /// **'次の曲'**
  String get commonNext;

  /// No description provided for @commonPrevious.
  ///
  /// In ja, this message translates to:
  /// **'前の曲'**
  String get commonPrevious;

  /// No description provided for @commonShuffle.
  ///
  /// In ja, this message translates to:
  /// **'シャッフル再生'**
  String get commonShuffle;

  /// No description provided for @commonPlayAll.
  ///
  /// In ja, this message translates to:
  /// **'すべて再生'**
  String get commonPlayAll;

  /// No description provided for @commonOff.
  ///
  /// In ja, this message translates to:
  /// **'オフ'**
  String get commonOff;

  /// No description provided for @commonOn.
  ///
  /// In ja, this message translates to:
  /// **'オン'**
  String get commonOn;

  /// No description provided for @commonSystem.
  ///
  /// In ja, this message translates to:
  /// **'システム'**
  String get commonSystem;

  /// No description provided for @commonResetToDefault.
  ///
  /// In ja, this message translates to:
  /// **'既定に戻す'**
  String get commonResetToDefault;

  /// No description provided for @navHome.
  ///
  /// In ja, this message translates to:
  /// **'ホーム'**
  String get navHome;

  /// No description provided for @navSearch.
  ///
  /// In ja, this message translates to:
  /// **'検索'**
  String get navSearch;

  /// No description provided for @navLibrary.
  ///
  /// In ja, this message translates to:
  /// **'ライブラリ'**
  String get navLibrary;

  /// No description provided for @navExpandTab.
  ///
  /// In ja, this message translates to:
  /// **'{tab}タブを展開'**
  String navExpandTab(String tab);

  /// No description provided for @accountTitle.
  ///
  /// In ja, this message translates to:
  /// **'アカウント'**
  String get accountTitle;

  /// No description provided for @accountSettingsTooltip.
  ///
  /// In ja, this message translates to:
  /// **'設定・アカウント'**
  String get accountSettingsTooltip;

  /// No description provided for @accountDownloads.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロード'**
  String get accountDownloads;

  /// No description provided for @accountDownloadsSummary.
  ///
  /// In ja, this message translates to:
  /// **'{count} 曲・{size}'**
  String accountDownloadsSummary(int count, String size);

  /// No description provided for @accountChangelog.
  ///
  /// In ja, this message translates to:
  /// **'更新履歴'**
  String get accountChangelog;

  /// No description provided for @accountSettings.
  ///
  /// In ja, this message translates to:
  /// **'設定'**
  String get accountSettings;

  /// No description provided for @accountSignOut.
  ///
  /// In ja, this message translates to:
  /// **'ログアウト'**
  String get accountSignOut;

  /// No description provided for @accountSignOutConfirm.
  ///
  /// In ja, this message translates to:
  /// **'YouTube Music アカウントとの連携を解除します。ダウンロード済みの曲と設定は残ります。'**
  String get accountSignOutConfirm;

  /// No description provided for @accountSignedInFallback.
  ///
  /// In ja, this message translates to:
  /// **'YouTube Music 連携済み'**
  String get accountSignedInFallback;

  /// No description provided for @accountPcServerLinked.
  ///
  /// In ja, this message translates to:
  /// **'PC サーバ連携中'**
  String get accountPcServerLinked;

  /// No description provided for @accountSignInPrompt.
  ///
  /// In ja, this message translates to:
  /// **'ログインするとライブラリ・いいね済み楽曲・高評価操作を YouTube Music と同期できます。'**
  String get accountSignInPrompt;

  /// No description provided for @accountSignInGoogle.
  ///
  /// In ja, this message translates to:
  /// **'Google でログイン'**
  String get accountSignInGoogle;

  /// No description provided for @accountPasteCookie.
  ///
  /// In ja, this message translates to:
  /// **'Cookie を貼り付け'**
  String get accountPasteCookie;

  /// No description provided for @accountCookieSheetTitle.
  ///
  /// In ja, this message translates to:
  /// **'Cookie ヘッダでサインイン'**
  String get accountCookieSheetTitle;

  /// No description provided for @accountCookieSheetHint.
  ///
  /// In ja, this message translates to:
  /// **'YouTube Music のリクエストに含まれる Cookie 文字列（SAPISID または __Secure-3PAPISID を含む値）を貼り付けてください。端末内のみに保存されます。'**
  String get accountCookieSheetHint;

  /// No description provided for @accountSignIn.
  ///
  /// In ja, this message translates to:
  /// **'サインイン'**
  String get accountSignIn;

  /// No description provided for @settingsTitle.
  ///
  /// In ja, this message translates to:
  /// **'設定'**
  String get settingsTitle;

  /// No description provided for @settingsGroupListening.
  ///
  /// In ja, this message translates to:
  /// **'リスニング'**
  String get settingsGroupListening;

  /// No description provided for @settingsGroupLookAndApp.
  ///
  /// In ja, this message translates to:
  /// **'外観・アプリ'**
  String get settingsGroupLookAndApp;

  /// No description provided for @settingsCatAudio.
  ///
  /// In ja, this message translates to:
  /// **'再生と音質'**
  String get settingsCatAudio;

  /// No description provided for @settingsCatLyrics.
  ///
  /// In ja, this message translates to:
  /// **'歌詞と対訳'**
  String get settingsCatLyrics;

  /// No description provided for @settingsCatDisplay.
  ///
  /// In ja, this message translates to:
  /// **'外観と表示'**
  String get settingsCatDisplay;

  /// No description provided for @settingsCatStorage.
  ///
  /// In ja, this message translates to:
  /// **'ストレージとダウンロード'**
  String get settingsCatStorage;

  /// No description provided for @settingsCatGeneral.
  ///
  /// In ja, this message translates to:
  /// **'一般・連携'**
  String get settingsCatGeneral;

  /// No description provided for @settingsCatAbout.
  ///
  /// In ja, this message translates to:
  /// **'Kotone について'**
  String get settingsCatAbout;

  /// No description provided for @settingsPlaybackSection.
  ///
  /// In ja, this message translates to:
  /// **'再生'**
  String get settingsPlaybackSection;

  /// No description provided for @settingsAutoplayTitle.
  ///
  /// In ja, this message translates to:
  /// **'自動再生'**
  String get settingsAutoplayTitle;

  /// No description provided for @settingsAutoplaySubtitle.
  ///
  /// In ja, this message translates to:
  /// **'再生キューが終わったら、似た曲を続けて再生します'**
  String get settingsAutoplaySubtitle;

  /// No description provided for @settingsPlaybackSpeedTitle.
  ///
  /// In ja, this message translates to:
  /// **'再生速度'**
  String get settingsPlaybackSpeedTitle;

  /// No description provided for @settingsPlaybackSpeedSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'{speed}（アプリ起動ごとに 1.0x に戻ります）'**
  String settingsPlaybackSpeedSubtitle(String speed);

  /// No description provided for @settingsPlaybackSpeedSessionNote.
  ///
  /// In ja, this message translates to:
  /// **'アプリを起動するたびに 1.0x に戻ります'**
  String get settingsPlaybackSpeedSessionNote;

  /// No description provided for @settingsPlaybackSpeedReset.
  ///
  /// In ja, this message translates to:
  /// **'1.0x に戻す'**
  String get settingsPlaybackSpeedReset;

  /// No description provided for @settingsKeepScreenOnTitle.
  ///
  /// In ja, this message translates to:
  /// **'音楽の再生中は画面をオンに保つ'**
  String get settingsKeepScreenOnTitle;

  /// No description provided for @settingsKeepScreenOnSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'再生中に画面が自動でスリープしないようにします'**
  String get settingsKeepScreenOnSubtitle;

  /// No description provided for @settingsAudioQualitySection.
  ///
  /// In ja, this message translates to:
  /// **'音質'**
  String get settingsAudioQualitySection;

  /// No description provided for @settingsAudioQualityHigh.
  ///
  /// In ja, this message translates to:
  /// **'高音質（Premium）'**
  String get settingsAudioQualityHigh;

  /// No description provided for @settingsAudioQualityNormal.
  ///
  /// In ja, this message translates to:
  /// **'通常'**
  String get settingsAudioQualityNormal;

  /// No description provided for @settingsAudioQualityFooterWeb.
  ///
  /// In ja, this message translates to:
  /// **'Web 版は通常音質で再生します。高音質はアプリ版（Premium アカウント）で利用できます。'**
  String get settingsAudioQualityFooterWeb;

  /// No description provided for @settingsAudioQualityFooterNative.
  ///
  /// In ja, this message translates to:
  /// **'高音質は Premium アカウントで約256kbps になります。取得できない場合は自動で通常音質に切り替わります。'**
  String get settingsAudioQualityFooterNative;

  /// No description provided for @settingsHistorySection.
  ///
  /// In ja, this message translates to:
  /// **'再生履歴'**
  String get settingsHistorySection;

  /// No description provided for @settingsHistoryTitle.
  ///
  /// In ja, this message translates to:
  /// **'再生履歴に記録'**
  String get settingsHistoryTitle;

  /// No description provided for @settingsHistoryFooter.
  ///
  /// In ja, this message translates to:
  /// **'ログイン中にアプリで再生した曲を、YouTube Music の再生履歴（Recap の集計対象）に記録します。ダウンロード済みの曲のオフライン再生は記録しません。'**
  String get settingsHistoryFooter;

  /// No description provided for @settingsContentSection.
  ///
  /// In ja, this message translates to:
  /// **'コンテンツ'**
  String get settingsContentSection;

  /// No description provided for @settingsHideExplicitTitle.
  ///
  /// In ja, this message translates to:
  /// **'露骨な表現を含む曲を非表示'**
  String get settingsHideExplicitTitle;

  /// No description provided for @settingsHideExplicitFooter.
  ///
  /// In ja, this message translates to:
  /// **'E マークの付いた曲を一覧、検索、再生キュー、自動再生から除外します。再生中の曲は最後まで流れます。ダウンロード済みの曲は除外されません。'**
  String get settingsHideExplicitFooter;

  /// No description provided for @settingsLyricsFetchSection.
  ///
  /// In ja, this message translates to:
  /// **'歌詞の取得'**
  String get settingsLyricsFetchSection;

  /// No description provided for @settingsLyricsProviderOrderTitle.
  ///
  /// In ja, this message translates to:
  /// **'歌詞の取得順序'**
  String get settingsLyricsProviderOrderTitle;

  /// No description provided for @settingsLyricsProviderOrderAllOff.
  ///
  /// In ja, this message translates to:
  /// **'すべてオフ（手動切替のみ）'**
  String get settingsLyricsProviderOrderAllOff;

  /// No description provided for @settingsLyricsProviderOrderSummary.
  ///
  /// In ja, this message translates to:
  /// **'{enabled}/{total} 件有効・先頭: {first}'**
  String settingsLyricsProviderOrderSummary(
    int enabled,
    int total,
    String first,
  );

  /// No description provided for @settingsLyricsProviderOrderHeader.
  ///
  /// In ja, this message translates to:
  /// **'ドラッグで優先順を変更・スイッチでオン/オフ'**
  String get settingsLyricsProviderOrderHeader;

  /// No description provided for @settingsLyricsProviderOrderFooter.
  ///
  /// In ja, this message translates to:
  /// **'上にあるプロバイダほど優先されます（同じ同期精度の場合）。単語同期が見つかると確定します。オフにしたプロバイダは自動取得から除外されますが、歌詞画面の左上メニューから個別に選択できます。'**
  String get settingsLyricsProviderOrderFooter;

  /// No description provided for @settingsLyricsProviderOrderReset.
  ///
  /// In ja, this message translates to:
  /// **'初期順序に戻す'**
  String get settingsLyricsProviderOrderReset;

  /// No description provided for @settingsLyricsTargetLangSection.
  ///
  /// In ja, this message translates to:
  /// **'優先する歌詞対訳の言語'**
  String get settingsLyricsTargetLangSection;

  /// No description provided for @settingsLyricsTargetLangFooter.
  ///
  /// In ja, this message translates to:
  /// **'自動翻訳は使わず、歌詞に付属する対訳を採用します（複数言語がある場合は選択言語を優先）。'**
  String get settingsLyricsTargetLangFooter;

  /// No description provided for @settingsLyricsSubtextSection.
  ///
  /// In ja, this message translates to:
  /// **'対訳・ローマ字'**
  String get settingsLyricsSubtextSection;

  /// No description provided for @settingsLyricsShowTranslationTitle.
  ///
  /// In ja, this message translates to:
  /// **'対訳を表示'**
  String get settingsLyricsShowTranslationTitle;

  /// No description provided for @settingsLyricsShowTranslationSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'歌詞データに付属する対訳を表示します'**
  String get settingsLyricsShowTranslationSubtitle;

  /// No description provided for @settingsLyricsShowTranslitTitle.
  ///
  /// In ja, this message translates to:
  /// **'読み仮名・ローマ字を表示'**
  String get settingsLyricsShowTranslitTitle;

  /// No description provided for @settingsLyricsRomanOnlyTitle.
  ///
  /// In ja, this message translates to:
  /// **'ローマ字歌詞のみ表示'**
  String get settingsLyricsRomanOnlyTitle;

  /// No description provided for @settingsLyricsRomanOnlySubtitle.
  ///
  /// In ja, this message translates to:
  /// **'原文の代わりにローマ字・読み仮名を表示します（データがない行は原文を表示）'**
  String get settingsLyricsRomanOnlySubtitle;

  /// No description provided for @settingsLyricsAutoTranslitTitle.
  ///
  /// In ja, this message translates to:
  /// **'自動ローマ字・音訳を有効化'**
  String get settingsLyricsAutoTranslitTitle;

  /// No description provided for @settingsLyricsAutoTranslitSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'日本語かな変換と外国語発音ガイドを補完します'**
  String get settingsLyricsAutoTranslitSubtitle;

  /// No description provided for @settingsLyricsAppearanceSection.
  ///
  /// In ja, this message translates to:
  /// **'歌詞の見た目'**
  String get settingsLyricsAppearanceSection;

  /// No description provided for @settingsLyricsFontSize.
  ///
  /// In ja, this message translates to:
  /// **'文字サイズ'**
  String get settingsLyricsFontSize;

  /// No description provided for @settingsLyricsFontWeight.
  ///
  /// In ja, this message translates to:
  /// **'字の太さ'**
  String get settingsLyricsFontWeight;

  /// No description provided for @settingsLyricsSubtextSize.
  ///
  /// In ja, this message translates to:
  /// **'訳・ローマ字の大きさ'**
  String get settingsLyricsSubtextSize;

  /// No description provided for @settingsLyricsReset100.
  ///
  /// In ja, this message translates to:
  /// **'100% に戻す'**
  String get settingsLyricsReset100;

  /// No description provided for @settingsLyricsSyncSection.
  ///
  /// In ja, this message translates to:
  /// **'歌詞の同期'**
  String get settingsLyricsSyncSection;

  /// No description provided for @settingsLyricsGlobalOffsetTitle.
  ///
  /// In ja, this message translates to:
  /// **'全体のタイミング調整'**
  String get settingsLyricsGlobalOffsetTitle;

  /// No description provided for @settingsLyricsGlobalOffsetFooter.
  ///
  /// In ja, this message translates to:
  /// **'すべての曲に共通で適用するタイミング調整です。曲別の調整と合算されます（+ で遅く、- で早く）。'**
  String get settingsLyricsGlobalOffsetFooter;

  /// No description provided for @settingsLyricsOffsetReset.
  ///
  /// In ja, this message translates to:
  /// **'0 に戻す'**
  String get settingsLyricsOffsetReset;

  /// No description provided for @settingsAppearanceSection.
  ///
  /// In ja, this message translates to:
  /// **'外観'**
  String get settingsAppearanceSection;

  /// No description provided for @settingsAppearanceFooter.
  ///
  /// In ja, this message translates to:
  /// **'全画面プレイヤーと歌詞画面は視認性のためダーク表示を維持します。'**
  String get settingsAppearanceFooter;

  /// No description provided for @settingsThemeTitle.
  ///
  /// In ja, this message translates to:
  /// **'テーマ'**
  String get settingsThemeTitle;

  /// No description provided for @settingsThemeSystem.
  ///
  /// In ja, this message translates to:
  /// **'システム'**
  String get settingsThemeSystem;

  /// No description provided for @settingsThemeLight.
  ///
  /// In ja, this message translates to:
  /// **'ライト'**
  String get settingsThemeLight;

  /// No description provided for @settingsThemeDark.
  ///
  /// In ja, this message translates to:
  /// **'ダーク'**
  String get settingsThemeDark;

  /// No description provided for @settingsAccentColorTitle.
  ///
  /// In ja, this message translates to:
  /// **'アクセントカラー'**
  String get settingsAccentColorTitle;

  /// No description provided for @settingsAccentRose.
  ///
  /// In ja, this message translates to:
  /// **'ローズ'**
  String get settingsAccentRose;

  /// No description provided for @settingsAccentSunset.
  ///
  /// In ja, this message translates to:
  /// **'サンセット'**
  String get settingsAccentSunset;

  /// No description provided for @settingsAccentAmber.
  ///
  /// In ja, this message translates to:
  /// **'アンバー'**
  String get settingsAccentAmber;

  /// No description provided for @settingsAccentEmerald.
  ///
  /// In ja, this message translates to:
  /// **'エメラルド'**
  String get settingsAccentEmerald;

  /// No description provided for @settingsAccentOcean.
  ///
  /// In ja, this message translates to:
  /// **'オーシャン'**
  String get settingsAccentOcean;

  /// No description provided for @settingsAccentViolet.
  ///
  /// In ja, this message translates to:
  /// **'バイオレット'**
  String get settingsAccentViolet;

  /// No description provided for @settingsAccentMono.
  ///
  /// In ja, this message translates to:
  /// **'モノクロ'**
  String get settingsAccentMono;

  /// No description provided for @settingsAppIconTitle.
  ///
  /// In ja, this message translates to:
  /// **'アプリアイコン'**
  String get settingsAppIconTitle;

  /// No description provided for @settingsAppIconUnsupportedTitle.
  ///
  /// In ja, this message translates to:
  /// **'この端末ではアイコン変更を利用できません'**
  String get settingsAppIconUnsupportedTitle;

  /// No description provided for @settingsAppIconUnsupportedSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'iOS または Android 端末のアプリから変更できます'**
  String get settingsAppIconUnsupportedSubtitle;

  /// No description provided for @settingsAppIconReset.
  ///
  /// In ja, this message translates to:
  /// **'デフォルトのアイコンに戻す'**
  String get settingsAppIconReset;

  /// No description provided for @settingsAppIconFooterAndroid.
  ///
  /// In ja, this message translates to:
  /// **'Android の仕様上、アイコンを切り替えるとホーム画面の更新に伴いアプリが一時的に閉じることがあります。'**
  String get settingsAppIconFooterAndroid;

  /// No description provided for @settingsAppIconFooterIos.
  ///
  /// In ja, this message translates to:
  /// **'iOS では変更後にシステムの確認ダイアログが表示されます。'**
  String get settingsAppIconFooterIos;

  /// No description provided for @settingsLowPowerTitle.
  ///
  /// In ja, this message translates to:
  /// **'省電力モード'**
  String get settingsLowPowerTitle;

  /// No description provided for @settingsLowPowerSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'背景ぼかし・グロー演出を軽量化します'**
  String get settingsLowPowerSubtitle;

  /// No description provided for @settingsLandscapeTitle.
  ///
  /// In ja, this message translates to:
  /// **'横画面レイアウト'**
  String get settingsLandscapeTitle;

  /// No description provided for @settingsLandscapeSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'横向きのときにワイドレイアウトを使います（この端末の初期値: {defaultState}）'**
  String settingsLandscapeSubtitle(String defaultState);

  /// No description provided for @settingsPerfOverlayTitle.
  ///
  /// In ja, this message translates to:
  /// **'フレームタイミング計測（FPS / UI / GPU）'**
  String get settingsPerfOverlayTitle;

  /// No description provided for @settingsPerfOverlaySubtitle.
  ///
  /// In ja, this message translates to:
  /// **'画面上部に直近 30 フレームの描画負荷を表示します'**
  String get settingsPerfOverlaySubtitle;

  /// No description provided for @settingsCacheSection.
  ///
  /// In ja, this message translates to:
  /// **'端末内歌詞キャッシュ'**
  String get settingsCacheSection;

  /// No description provided for @settingsCacheCount.
  ///
  /// In ja, this message translates to:
  /// **'保存済み: {count} 曲'**
  String settingsCacheCount(int count);

  /// No description provided for @settingsCacheSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'最大 60 曲を保持します（古いものから入れ替え）'**
  String get settingsCacheSubtitle;

  /// No description provided for @settingsCacheCleared.
  ///
  /// In ja, this message translates to:
  /// **'歌詞・翻訳キャッシュを消去しました'**
  String get settingsCacheCleared;

  /// No description provided for @settingsSmartDownloadsSection.
  ///
  /// In ja, this message translates to:
  /// **'スマートダウンロード'**
  String get settingsSmartDownloadsSection;

  /// No description provided for @settingsSmartDownloadsFooter.
  ///
  /// In ja, this message translates to:
  /// **'アプリ起動時にお気に入りの曲やプレイリストを自動でオフライン保存します。手動ダウンロードした曲は自動削除されません。'**
  String get settingsSmartDownloadsFooter;

  /// No description provided for @settingsSmartDownloadsRecentTitle.
  ///
  /// In ja, this message translates to:
  /// **'最近再生した曲'**
  String get settingsSmartDownloadsRecentTitle;

  /// No description provided for @settingsSmartDownloadsRecentSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'最近再生した曲を最大 20 曲まで自動ダウンロードします'**
  String get settingsSmartDownloadsRecentSubtitle;

  /// No description provided for @settingsSmartDownloadsRefreshTitle.
  ///
  /// In ja, this message translates to:
  /// **'今すぐ更新'**
  String get settingsSmartDownloadsRefreshTitle;

  /// No description provided for @settingsSmartDownloadsRefreshing.
  ///
  /// In ja, this message translates to:
  /// **'候補を取得中...'**
  String get settingsSmartDownloadsRefreshing;

  /// No description provided for @settingsSmartDownloadsRefreshSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'スマートダウンロードの候補を再取得して補充します'**
  String get settingsSmartDownloadsRefreshSubtitle;

  /// No description provided for @settingsOfflineDownloadsSection.
  ///
  /// In ja, this message translates to:
  /// **'オフラインダウンロード'**
  String get settingsOfflineDownloadsSection;

  /// No description provided for @settingsOfflineDownloadsFooter.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロードした曲は、通信がなくても再生できます。'**
  String get settingsOfflineDownloadsFooter;

  /// No description provided for @settingsOfflineDownloadsCount.
  ///
  /// In ja, this message translates to:
  /// **'保存済み: {count} 曲（{size}）'**
  String settingsOfflineDownloadsCount(int count, String size);

  /// No description provided for @settingsClearAllDownloads.
  ///
  /// In ja, this message translates to:
  /// **'すべて削除'**
  String get settingsClearAllDownloads;

  /// No description provided for @settingsClearAllDownloadsTitle.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロードをすべて削除'**
  String get settingsClearAllDownloadsTitle;

  /// No description provided for @settingsClearAllDownloadsMessage.
  ///
  /// In ja, this message translates to:
  /// **'オフライン保存した曲をすべて端末から削除します。この操作は取り消せません。'**
  String get settingsClearAllDownloadsMessage;

  /// No description provided for @settingsGeneralSection.
  ///
  /// In ja, this message translates to:
  /// **'一般'**
  String get settingsGeneralSection;

  /// No description provided for @settingsGeneralFooter.
  ///
  /// In ja, this message translates to:
  /// **'表示言語は即時反映されます。起動時のページは次回の起動から反映されます。'**
  String get settingsGeneralFooter;

  /// No description provided for @settingsLanguageTitle.
  ///
  /// In ja, this message translates to:
  /// **'表示言語'**
  String get settingsLanguageTitle;

  /// No description provided for @settingsLanguageSystem.
  ///
  /// In ja, this message translates to:
  /// **'システム'**
  String get settingsLanguageSystem;

  /// No description provided for @settingsLanguageJa.
  ///
  /// In ja, this message translates to:
  /// **'日本語'**
  String get settingsLanguageJa;

  /// No description provided for @settingsLanguageEn.
  ///
  /// In ja, this message translates to:
  /// **'English'**
  String get settingsLanguageEn;

  /// No description provided for @settingsStartupTabTitle.
  ///
  /// In ja, this message translates to:
  /// **'起動時のページ'**
  String get settingsStartupTabTitle;

  /// No description provided for @settingsBackupSection.
  ///
  /// In ja, this message translates to:
  /// **'設定のバックアップ'**
  String get settingsBackupSection;

  /// No description provided for @settingsBackupFooter.
  ///
  /// In ja, this message translates to:
  /// **'アプリの表示・再生・歌詞などの設定を JSON 形式で書き出します。ログイン情報・Unison 秘密鍵・キャッシュは含まれません。'**
  String get settingsBackupFooter;

  /// No description provided for @settingsBackupExport.
  ///
  /// In ja, this message translates to:
  /// **'設定をエクスポート'**
  String get settingsBackupExport;

  /// No description provided for @settingsBackupImport.
  ///
  /// In ja, this message translates to:
  /// **'設定をインポート'**
  String get settingsBackupImport;

  /// No description provided for @settingsBackupExportTitle.
  ///
  /// In ja, this message translates to:
  /// **'設定のエクスポート'**
  String get settingsBackupExportTitle;

  /// No description provided for @settingsBackupExportNotice.
  ///
  /// In ja, this message translates to:
  /// **'ログイン情報・Unison 秘密鍵・ダウンロードやキャッシュは含まれません。'**
  String get settingsBackupExportNotice;

  /// No description provided for @settingsBackupImportTitle.
  ///
  /// In ja, this message translates to:
  /// **'設定のインポート'**
  String get settingsBackupImportTitle;

  /// No description provided for @settingsBackupImportPrompt.
  ///
  /// In ja, this message translates to:
  /// **'Kotone モバイル設定からエクスポートした JSON（version: 1）を貼り付けてください。'**
  String get settingsBackupImportPrompt;

  /// No description provided for @settingsBackupImportAction.
  ///
  /// In ja, this message translates to:
  /// **'確認してインポート'**
  String get settingsBackupImportAction;

  /// No description provided for @settingsBackupConfirmMessage.
  ///
  /// In ja, this message translates to:
  /// **'{count} 件の設定を適用します。よろしいですか？'**
  String settingsBackupConfirmMessage(int count);

  /// No description provided for @settingsUnisonCurrentKeyId.
  ///
  /// In ja, this message translates to:
  /// **'現在の Key ID'**
  String get settingsUnisonCurrentKeyId;

  /// No description provided for @settingsUnisonKeyNotGenerated.
  ///
  /// In ja, this message translates to:
  /// **'未生成（初回投票・リクエスト・エクスポート時に自動作成）'**
  String get settingsUnisonKeyNotGenerated;

  /// No description provided for @settingsUnisonExportId.
  ///
  /// In ja, this message translates to:
  /// **'ID をエクスポート'**
  String get settingsUnisonExportId;

  /// No description provided for @settingsUnisonImportId.
  ///
  /// In ja, this message translates to:
  /// **'ID をインポート'**
  String get settingsUnisonImportId;

  /// No description provided for @settingsUnisonRegistered.
  ///
  /// In ja, this message translates to:
  /// **'Unison 登録済み'**
  String get settingsUnisonRegistered;

  /// No description provided for @settingsUnisonLocalCreated.
  ///
  /// In ja, this message translates to:
  /// **'ローカル作成済み'**
  String get settingsUnisonLocalCreated;

  /// No description provided for @settingsUpdateSection.
  ///
  /// In ja, this message translates to:
  /// **'アップデート'**
  String get settingsUpdateSection;

  /// No description provided for @settingsUpdateStandard.
  ///
  /// In ja, this message translates to:
  /// **'通常'**
  String get settingsUpdateStandard;

  /// No description provided for @settingsUpdateEarly.
  ///
  /// In ja, this message translates to:
  /// **'早めに受け取る'**
  String get settingsUpdateEarly;

  /// No description provided for @settingsUpdateFooterStandard.
  ///
  /// In ja, this message translates to:
  /// **'新しいバージョンが公開されたときに通知します。'**
  String get settingsUpdateFooterStandard;

  /// No description provided for @settingsUpdateFooterEarly.
  ///
  /// In ja, this message translates to:
  /// **'案内された認証情報を入力すると、新しいバージョンを早めに受け取れます。認証できない場合は通常の受け取り方で確認します。'**
  String get settingsUpdateFooterEarly;

  /// No description provided for @settingsUpdateUsername.
  ///
  /// In ja, this message translates to:
  /// **'ユーザー名'**
  String get settingsUpdateUsername;

  /// No description provided for @settingsUpdatePassword.
  ///
  /// In ja, this message translates to:
  /// **'パスワード'**
  String get settingsUpdatePassword;

  /// No description provided for @settingsUpdatePasswordSaved.
  ///
  /// In ja, this message translates to:
  /// **'保存済み'**
  String get settingsUpdatePasswordSaved;

  /// No description provided for @settingsUpdateClearCredential.
  ///
  /// In ja, this message translates to:
  /// **'認証情報を削除'**
  String get settingsUpdateClearCredential;

  /// No description provided for @settingsLicensesSection.
  ///
  /// In ja, this message translates to:
  /// **'ライセンス・帰属表示'**
  String get settingsLicensesSection;

  /// No description provided for @settingsLicensesFooter.
  ///
  /// In ja, this message translates to:
  /// **'最優先歌詞プロバイダとして利用する Unison には Unison Community License が適用されます（個人利用・非営利・OSS 限定）。歌詞表示画面の末尾に Unison および投稿キュレーターのクレジットを表示しています。'**
  String get settingsLicensesFooter;

  /// No description provided for @settingsLicenseMit.
  ///
  /// In ja, this message translates to:
  /// **'Kotone は MIT License の下で開発されているオープンソース・クライアントです。'**
  String get settingsLicenseMit;

  /// No description provided for @settingsLicenseEjs.
  ///
  /// In ja, this message translates to:
  /// **'高音質再生の署名解読には yt-dlp/ejs の EJS ソルバー（Unlicense）を使用します。同梱ライブラリは meriyah（ISC License）および astring（MIT License）です。'**
  String get settingsLicenseEjs;

  /// No description provided for @settingsOpenUnison.
  ///
  /// In ja, this message translates to:
  /// **'Unison を開く'**
  String get settingsOpenUnison;

  /// No description provided for @settingsDiagnosticsSection.
  ///
  /// In ja, this message translates to:
  /// **'診断'**
  String get settingsDiagnosticsSection;

  /// No description provided for @settingsCopyDiagnosticsTitle.
  ///
  /// In ja, this message translates to:
  /// **'診断ログをコピー'**
  String get settingsCopyDiagnosticsTitle;

  /// No description provided for @settingsCopyDiagnosticsSubtitle.
  ///
  /// In ja, this message translates to:
  /// **'直近の再生・自動再生ログをクリップボードへコピーします'**
  String get settingsCopyDiagnosticsSubtitle;

  /// No description provided for @settingsCopyDiagnosticsDone.
  ///
  /// In ja, this message translates to:
  /// **'診断ログをコピーしました'**
  String get settingsCopyDiagnosticsDone;

  /// No description provided for @versionLineText.
  ///
  /// In ja, this message translates to:
  /// **'Kotone バージョン {version} (beta)'**
  String versionLineText(String version);

  /// No description provided for @versionBuildLineText.
  ///
  /// In ja, this message translates to:
  /// **'ビルド {build}'**
  String versionBuildLineText(String build);

  /// No description provided for @updateUpdatedTitle.
  ///
  /// In ja, this message translates to:
  /// **'アップデートしました'**
  String get updateUpdatedTitle;

  /// No description provided for @updateUpdatedMessage.
  ///
  /// In ja, this message translates to:
  /// **'バージョン {version} (beta) にアップデートしました。'**
  String updateUpdatedMessage(String version);

  /// No description provided for @updateAvailableTitle.
  ///
  /// In ja, this message translates to:
  /// **'新しいバージョンがあります'**
  String get updateAvailableTitle;

  /// No description provided for @updateAvailableMessage.
  ///
  /// In ja, this message translates to:
  /// **'バージョン {version} (beta) が公開されています。'**
  String updateAvailableMessage(String version);

  /// No description provided for @updateDontShowAgain.
  ///
  /// In ja, this message translates to:
  /// **'このバージョンでは二度と表示しない'**
  String get updateDontShowAgain;

  /// No description provided for @homeMoodAll.
  ///
  /// In ja, this message translates to:
  /// **'すべて'**
  String get homeMoodAll;

  /// No description provided for @homeMoodRelax.
  ///
  /// In ja, this message translates to:
  /// **'リラックス'**
  String get homeMoodRelax;

  /// No description provided for @homeMoodWorkout.
  ///
  /// In ja, this message translates to:
  /// **'ワークアウト'**
  String get homeMoodWorkout;

  /// No description provided for @homeMoodFocus.
  ///
  /// In ja, this message translates to:
  /// **'集中'**
  String get homeMoodFocus;

  /// No description provided for @homeMoodEnergize.
  ///
  /// In ja, this message translates to:
  /// **'エナジー'**
  String get homeMoodEnergize;

  /// No description provided for @homeMoodCommute.
  ///
  /// In ja, this message translates to:
  /// **'通勤・通学'**
  String get homeMoodCommute;

  /// No description provided for @homeMoodSleep.
  ///
  /// In ja, this message translates to:
  /// **'睡眠'**
  String get homeMoodSleep;

  /// No description provided for @homeMoodSpeedDial.
  ///
  /// In ja, this message translates to:
  /// **'{mood} のスピードダイヤル'**
  String homeMoodSpeedDial(String mood);

  /// No description provided for @homeRecentlyPlayed.
  ///
  /// In ja, this message translates to:
  /// **'最近再生した曲'**
  String get homeRecentlyPlayed;

  /// No description provided for @homeQuickAccess.
  ///
  /// In ja, this message translates to:
  /// **'クイックアクセス'**
  String get homeQuickAccess;

  /// No description provided for @homeMoreToExplore.
  ///
  /// In ja, this message translates to:
  /// **'さらにチェック'**
  String get homeMoreToExplore;

  /// No description provided for @homeLoadFailed.
  ///
  /// In ja, this message translates to:
  /// **'ホームフィードを読み込めませんでした'**
  String get homeLoadFailed;

  /// No description provided for @homeEmpty.
  ///
  /// In ja, this message translates to:
  /// **'表示できるおすすめ項目がありません'**
  String get homeEmpty;

  /// No description provided for @homeMoodEmpty.
  ///
  /// In ja, this message translates to:
  /// **'該当する楽曲が見つかりませんでした'**
  String get homeMoodEmpty;

  /// No description provided for @homeRandomPlay.
  ///
  /// In ja, this message translates to:
  /// **'ランダム再生'**
  String get homeRandomPlay;

  /// No description provided for @searchHint.
  ///
  /// In ja, this message translates to:
  /// **'アーティスト、曲、アルバムを検索'**
  String get searchHint;

  /// No description provided for @searchCloseTooltip.
  ///
  /// In ja, this message translates to:
  /// **'検索を閉じる'**
  String get searchCloseTooltip;

  /// No description provided for @searchExecuteTooltip.
  ///
  /// In ja, this message translates to:
  /// **'検索実行'**
  String get searchExecuteTooltip;

  /// No description provided for @searchRecentTitle.
  ///
  /// In ja, this message translates to:
  /// **'最近の検索'**
  String get searchRecentTitle;

  /// No description provided for @searchClearAllTooltip.
  ///
  /// In ja, this message translates to:
  /// **'すべて削除'**
  String get searchClearAllTooltip;

  /// No description provided for @searchRemoveHistoryTooltip.
  ///
  /// In ja, this message translates to:
  /// **'履歴から削除'**
  String get searchRemoveHistoryTooltip;

  /// No description provided for @searchCategoriesTitle.
  ///
  /// In ja, this message translates to:
  /// **'カテゴリから探す'**
  String get searchCategoriesTitle;

  /// No description provided for @searchExploreLoadFailed.
  ///
  /// In ja, this message translates to:
  /// **'おすすめ発見棚を読み込めませんでした'**
  String get searchExploreLoadFailed;

  /// No description provided for @searchNoResults.
  ///
  /// In ja, this message translates to:
  /// **'検索結果が見つかりませんでした'**
  String get searchNoResults;

  /// No description provided for @searchFilterAll.
  ///
  /// In ja, this message translates to:
  /// **'すべて'**
  String get searchFilterAll;

  /// No description provided for @searchFilterSongs.
  ///
  /// In ja, this message translates to:
  /// **'曲'**
  String get searchFilterSongs;

  /// No description provided for @searchFilterVideos.
  ///
  /// In ja, this message translates to:
  /// **'動画'**
  String get searchFilterVideos;

  /// No description provided for @searchFilterAlbums.
  ///
  /// In ja, this message translates to:
  /// **'アルバム'**
  String get searchFilterAlbums;

  /// No description provided for @searchFilterArtists.
  ///
  /// In ja, this message translates to:
  /// **'アーティスト'**
  String get searchFilterArtists;

  /// No description provided for @searchFilterPlaylists.
  ///
  /// In ja, this message translates to:
  /// **'プレイリスト'**
  String get searchFilterPlaylists;

  /// No description provided for @libraryTitle.
  ///
  /// In ja, this message translates to:
  /// **'ライブラリ'**
  String get libraryTitle;

  /// No description provided for @libraryNewPlaylistTooltip.
  ///
  /// In ja, this message translates to:
  /// **'新しいプレイリスト'**
  String get libraryNewPlaylistTooltip;

  /// No description provided for @libraryHistoryTooltip.
  ///
  /// In ja, this message translates to:
  /// **'履歴'**
  String get libraryHistoryTooltip;

  /// No description provided for @libraryHistoryTitle.
  ///
  /// In ja, this message translates to:
  /// **'履歴'**
  String get libraryHistoryTitle;

  /// No description provided for @libraryHistoryEmpty.
  ///
  /// In ja, this message translates to:
  /// **'まだ再生履歴がありません。曲を再生するとここに記録されます'**
  String get libraryHistoryEmpty;

  /// No description provided for @librarySortTooltip.
  ///
  /// In ja, this message translates to:
  /// **'並び替え'**
  String get librarySortTooltip;

  /// No description provided for @librarySortRecent.
  ///
  /// In ja, this message translates to:
  /// **'最近のアクティビティ'**
  String get librarySortRecent;

  /// No description provided for @librarySortAZ.
  ///
  /// In ja, this message translates to:
  /// **'A〜Z'**
  String get librarySortAZ;

  /// No description provided for @librarySortZA.
  ///
  /// In ja, this message translates to:
  /// **'Z〜A'**
  String get librarySortZA;

  /// No description provided for @librarySwitchToList.
  ///
  /// In ja, this message translates to:
  /// **'リスト表示に切替'**
  String get librarySwitchToList;

  /// No description provided for @librarySwitchToGrid.
  ///
  /// In ja, this message translates to:
  /// **'グリッド表示に切替'**
  String get librarySwitchToGrid;

  /// No description provided for @libraryFilterDownloads.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロード'**
  String get libraryFilterDownloads;

  /// No description provided for @libraryFilterPlaylists.
  ///
  /// In ja, this message translates to:
  /// **'プレイリスト'**
  String get libraryFilterPlaylists;

  /// No description provided for @libraryFilterSongs.
  ///
  /// In ja, this message translates to:
  /// **'曲'**
  String get libraryFilterSongs;

  /// No description provided for @libraryFilterAlbums.
  ///
  /// In ja, this message translates to:
  /// **'アルバム'**
  String get libraryFilterAlbums;

  /// No description provided for @libraryFilterArtists.
  ///
  /// In ja, this message translates to:
  /// **'アーティスト'**
  String get libraryFilterArtists;

  /// No description provided for @libraryFilterProfiles.
  ///
  /// In ja, this message translates to:
  /// **'プロフィール'**
  String get libraryFilterProfiles;

  /// No description provided for @librarySignInNotice.
  ///
  /// In ja, this message translates to:
  /// **'Google アカウントにログインすると、YouTube Music のライブラリが表示されます'**
  String get librarySignInNotice;

  /// No description provided for @libraryEmptyAll.
  ///
  /// In ja, this message translates to:
  /// **'ライブラリに表示できる項目がありません'**
  String get libraryEmptyAll;

  /// No description provided for @libraryEmptyFiltered.
  ///
  /// In ja, this message translates to:
  /// **'{filter}に表示できる項目がありません'**
  String libraryEmptyFiltered(String filter);

  /// No description provided for @libraryDownloadsEmpty.
  ///
  /// In ja, this message translates to:
  /// **'曲メニューやプレイヤーのダウンロードボタンからオフライン保存できます'**
  String get libraryDownloadsEmpty;

  /// No description provided for @librarySmartDownloadsEnable.
  ///
  /// In ja, this message translates to:
  /// **'オンにする'**
  String get librarySmartDownloadsEnable;

  /// No description provided for @librarySmartDownloadsBadgeHint.
  ///
  /// In ja, this message translates to:
  /// **'スマートダウンロードにはこのアイコンが付きます'**
  String get librarySmartDownloadsBadgeHint;

  /// No description provided for @miniPlayerOtherDevice.
  ///
  /// In ja, this message translates to:
  /// **'他の端末で再生 · '**
  String get miniPlayerOtherDevice;

  /// No description provided for @playerNothingPlaying.
  ///
  /// In ja, this message translates to:
  /// **'再生中の楽曲はありません'**
  String get playerNothingPlaying;

  /// No description provided for @playerTabUpNext.
  ///
  /// In ja, this message translates to:
  /// **'次の曲'**
  String get playerTabUpNext;

  /// No description provided for @playerTabLyrics.
  ///
  /// In ja, this message translates to:
  /// **'歌詞'**
  String get playerTabLyrics;

  /// No description provided for @playerTabRelated.
  ///
  /// In ja, this message translates to:
  /// **'関連'**
  String get playerTabRelated;

  /// No description provided for @menuPlayNow.
  ///
  /// In ja, this message translates to:
  /// **'今すぐ再生'**
  String get menuPlayNow;

  /// No description provided for @menuPlayNext.
  ///
  /// In ja, this message translates to:
  /// **'次に再生'**
  String get menuPlayNext;

  /// No description provided for @menuAddToQueue.
  ///
  /// In ja, this message translates to:
  /// **'キューに追加'**
  String get menuAddToQueue;

  /// No description provided for @menuAddToPlaylist.
  ///
  /// In ja, this message translates to:
  /// **'プレイリストに追加'**
  String get menuAddToPlaylist;

  /// No description provided for @menuRemoveFromPlaylist.
  ///
  /// In ja, this message translates to:
  /// **'プレイリストから削除'**
  String get menuRemoveFromPlaylist;

  /// No description provided for @menuStartMix.
  ///
  /// In ja, this message translates to:
  /// **'ミックスを再生'**
  String get menuStartMix;

  /// No description provided for @menuLike.
  ///
  /// In ja, this message translates to:
  /// **'いいね'**
  String get menuLike;

  /// No description provided for @menuUnlike.
  ///
  /// In ja, this message translates to:
  /// **'いいね解除'**
  String get menuUnlike;

  /// No description provided for @menuDownload.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロード'**
  String get menuDownload;

  /// No description provided for @menuRemoveDownload.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロードを削除'**
  String get menuRemoveDownload;

  /// No description provided for @menuCancelDownload.
  ///
  /// In ja, this message translates to:
  /// **'ダウンロードをキャンセル'**
  String get menuCancelDownload;

  /// No description provided for @menuGoToAlbum.
  ///
  /// In ja, this message translates to:
  /// **'アルバムに移動'**
  String get menuGoToAlbum;

  /// No description provided for @menuGoToArtist.
  ///
  /// In ja, this message translates to:
  /// **'アーティストに移動'**
  String get menuGoToArtist;

  /// No description provided for @menuPinQuickAccess.
  ///
  /// In ja, this message translates to:
  /// **'クイックアクセスにピン止め'**
  String get menuPinQuickAccess;

  /// No description provided for @menuUnpin.
  ///
  /// In ja, this message translates to:
  /// **'ピン止めを解除'**
  String get menuUnpin;

  /// No description provided for @collectionAddSongs.
  ///
  /// In ja, this message translates to:
  /// **'曲を追加'**
  String get collectionAddSongs;

  /// No description provided for @collectionSuggestions.
  ///
  /// In ja, this message translates to:
  /// **'おすすめ'**
  String get collectionSuggestions;

  /// No description provided for @collectionSuggestionsEmpty.
  ///
  /// In ja, this message translates to:
  /// **'おすすめはありません'**
  String get collectionSuggestionsEmpty;

  /// No description provided for @collectionEmpty.
  ///
  /// In ja, this message translates to:
  /// **'楽曲が見つかりませんでした'**
  String get collectionEmpty;

  /// No description provided for @artistSubscribe.
  ///
  /// In ja, this message translates to:
  /// **'登録'**
  String get artistSubscribe;

  /// No description provided for @artistSubscribed.
  ///
  /// In ja, this message translates to:
  /// **'登録済み'**
  String get artistSubscribed;

  /// No description provided for @artistRadio.
  ///
  /// In ja, this message translates to:
  /// **'ミックス'**
  String get artistRadio;

  /// No description provided for @artistLoadFailed.
  ///
  /// In ja, this message translates to:
  /// **'アーティスト情報を読み込めませんでした'**
  String get artistLoadFailed;

  /// No description provided for @artistUnsubscribeConfirm.
  ///
  /// In ja, this message translates to:
  /// **'{name} の登録を解除しますか？'**
  String artistUnsubscribeConfirm(String name);

  /// No description provided for @artistUnsubscribeAction.
  ///
  /// In ja, this message translates to:
  /// **'登録解除'**
  String get artistUnsubscribeAction;

  /// No description provided for @playgroundTitle.
  ///
  /// In ja, this message translates to:
  /// **'歌詞プレイグラウンド'**
  String get playgroundTitle;

  /// No description provided for @accountCookieMissing.
  ///
  /// In ja, this message translates to:
  /// **'SAPISID / __Secure-3PAPISID が見つかりません'**
  String get accountCookieMissing;

  /// No description provided for @accountSignInSuccess.
  ///
  /// In ja, this message translates to:
  /// **'YouTube Music アカウントと連携しました'**
  String get accountSignInSuccess;

  /// No description provided for @accountSignInFailed.
  ///
  /// In ja, this message translates to:
  /// **'サインインに失敗しました'**
  String get accountSignInFailed;

  /// No description provided for @settingsLyricsFontWeightDefault.
  ///
  /// In ja, this message translates to:
  /// **'テーマの既定'**
  String get settingsLyricsFontWeightDefault;

  /// No description provided for @settingsLyricsFontWeightLight.
  ///
  /// In ja, this message translates to:
  /// **'細'**
  String get settingsLyricsFontWeightLight;

  /// No description provided for @settingsLyricsFontWeightRegular.
  ///
  /// In ja, this message translates to:
  /// **'標準'**
  String get settingsLyricsFontWeightRegular;

  /// No description provided for @settingsLyricsFontWeightMedium.
  ///
  /// In ja, this message translates to:
  /// **'中'**
  String get settingsLyricsFontWeightMedium;

  /// No description provided for @settingsLyricsFontWeightSemiBold.
  ///
  /// In ja, this message translates to:
  /// **'中太'**
  String get settingsLyricsFontWeightSemiBold;

  /// No description provided for @settingsLyricsFontWeightBold.
  ///
  /// In ja, this message translates to:
  /// **'太字'**
  String get settingsLyricsFontWeightBold;

  /// No description provided for @settingsLyricsFontWeightExtraBold.
  ///
  /// In ja, this message translates to:
  /// **'極太'**
  String get settingsLyricsFontWeightExtraBold;

  /// No description provided for @settingsAppIconChangedAndroid.
  ///
  /// In ja, this message translates to:
  /// **'アプリアイコンを「{name}」へ変更しました（ホーム画面の反映まで数秒かかる場合があります）'**
  String settingsAppIconChangedAndroid(String name);

  /// No description provided for @settingsAppIconChangedIos.
  ///
  /// In ja, this message translates to:
  /// **'アプリアイコンを「{name}」へ変更しました'**
  String settingsAppIconChangedIos(String name);

  /// No description provided for @settingsAppIconChangeFailed.
  ///
  /// In ja, this message translates to:
  /// **'アイコンの変更に失敗しました'**
  String get settingsAppIconChangeFailed;

  /// No description provided for @settingsDownloadsCleared.
  ///
  /// In ja, this message translates to:
  /// **'オフラインダウンロードをすべて削除しました'**
  String get settingsDownloadsCleared;

  /// No description provided for @settingsDownloadsClearFailed.
  ///
  /// In ja, this message translates to:
  /// **'オフラインダウンロードの削除に失敗しました: {error}'**
  String settingsDownloadsClearFailed(String error);

  /// No description provided for @settingsSmartDownloadsSummary.
  ///
  /// In ja, this message translates to:
  /// **'{count} 曲（約 {sizeMb} MB）・最終更新: {lastRefreshed}'**
  String settingsSmartDownloadsSummary(
    int count,
    int sizeMb,
    String lastRefreshed,
  );

  /// No description provided for @settingsSmartLastRefreshedNever.
  ///
  /// In ja, this message translates to:
  /// **'未更新'**
  String get settingsSmartLastRefreshedNever;

  /// No description provided for @settingsSmartLastRefreshedJustNow.
  ///
  /// In ja, this message translates to:
  /// **'たった今'**
  String get settingsSmartLastRefreshedJustNow;

  /// No description provided for @settingsSmartLastRefreshedMinutesAgo.
  ///
  /// In ja, this message translates to:
  /// **'{minutes} 分前'**
  String settingsSmartLastRefreshedMinutesAgo(int minutes);

  /// No description provided for @settingsSmartLastRefreshedHoursAgo.
  ///
  /// In ja, this message translates to:
  /// **'{hours} 時間前'**
  String settingsSmartLastRefreshedHoursAgo(int hours);

  /// No description provided for @settingsSmartLastRefreshedDaysAgo.
  ///
  /// In ja, this message translates to:
  /// **'{days} 日前'**
  String settingsSmartLastRefreshedDaysAgo(int days);

  /// No description provided for @settingsBackupShareSubject.
  ///
  /// In ja, this message translates to:
  /// **'Kotone 設定バックアップ'**
  String get settingsBackupShareSubject;

  /// No description provided for @settingsBackupCopied.
  ///
  /// In ja, this message translates to:
  /// **'設定 JSON をクリップボードにコピーしました'**
  String get settingsBackupCopied;

  /// No description provided for @settingsBackupExportFailed.
  ///
  /// In ja, this message translates to:
  /// **'設定のエクスポートに失敗しました: {error}'**
  String settingsBackupExportFailed(String error);

  /// No description provided for @settingsBackupIgnoredKeysNote.
  ///
  /// In ja, this message translates to:
  /// **'\n（未対応の {count} 件のキーは無視されます）'**
  String settingsBackupIgnoredKeysNote(int count);

  /// No description provided for @settingsBackupImported.
  ///
  /// In ja, this message translates to:
  /// **'{count} 件の設定をインポートしました'**
  String settingsBackupImported(int count);

  /// No description provided for @settingsBackupImportedWithWarning.
  ///
  /// In ja, this message translates to:
  /// **'{count} 件を適用しました（注意: {warning}）'**
  String settingsBackupImportedWithWarning(int count, String warning);

  /// No description provided for @settingsBackupImportFailed.
  ///
  /// In ja, this message translates to:
  /// **'設定のインポートに失敗しました: {error}'**
  String settingsBackupImportFailed(String error);

  /// No description provided for @settingsUnisonFooter.
  ///
  /// In ja, this message translates to:
  /// **'Unison 歌詞への投票・歌詞リクエスト・問題報告に使う匿名 ECDSA P-256 鍵ペアです。BetterLyrics ブラウザ拡張と JSON 形式で相互に引き継げます。'**
  String get settingsUnisonFooter;

  /// No description provided for @settingsUnisonExportTitle.
  ///
  /// In ja, this message translates to:
  /// **'BetterLyrics / Unison ID エクスポート'**
  String get settingsUnisonExportTitle;

  /// No description provided for @settingsUnisonExportWarning.
  ///
  /// In ja, this message translates to:
  /// **'BetterLyrics ブラウザ拡張と互換性のある JSON です。秘密鍵が含まれるため、第三者には共有しないでください。'**
  String get settingsUnisonExportWarning;

  /// No description provided for @settingsUnisonExportCopied.
  ///
  /// In ja, this message translates to:
  /// **'Unison ID（JSON）をクリップボードにコピーしました'**
  String get settingsUnisonExportCopied;

  /// No description provided for @settingsUnisonExportFailed.
  ///
  /// In ja, this message translates to:
  /// **'Unison ID のエクスポートに失敗しました: {error}'**
  String settingsUnisonExportFailed(String error);

  /// No description provided for @settingsUnisonImportTitle.
  ///
  /// In ja, this message translates to:
  /// **'BetterLyrics / Unison ID インポート'**
  String get settingsUnisonImportTitle;

  /// No description provided for @settingsUnisonImportPrompt.
  ///
  /// In ja, this message translates to:
  /// **'BetterLyrics 拡張機能または別端末からエクスポートした Identity JSON（version: 1）を貼り付けてください。現在の端末 ID は上書きされます。'**
  String get settingsUnisonImportPrompt;

  /// No description provided for @settingsUnisonImportAction.
  ///
  /// In ja, this message translates to:
  /// **'インポート'**
  String get settingsUnisonImportAction;

  /// No description provided for @settingsUnisonImported.
  ///
  /// In ja, this message translates to:
  /// **'Unison ID（{id}）をインポートしました'**
  String settingsUnisonImported(String id);

  /// No description provided for @settingsUnisonImportFailed.
  ///
  /// In ja, this message translates to:
  /// **'Unison ID のインポートに失敗しました: {error}'**
  String settingsUnisonImportFailed(String error);

  /// No description provided for @settingsUpdateMissingCredentials.
  ///
  /// In ja, this message translates to:
  /// **'ユーザー名とパスワードを入力してください'**
  String get settingsUpdateMissingCredentials;

  /// No description provided for @settingsUpdateSaved.
  ///
  /// In ja, this message translates to:
  /// **'保存しました'**
  String get settingsUpdateSaved;

  /// No description provided for @settingsUpdateSaveFailed.
  ///
  /// In ja, this message translates to:
  /// **'保存できませんでした'**
  String get settingsUpdateSaveFailed;

  /// No description provided for @settingsUpdateDeleted.
  ///
  /// In ja, this message translates to:
  /// **'削除しました'**
  String get settingsUpdateDeleted;

  /// No description provided for @lyricsProviderDescUnison.
  ///
  /// In ja, this message translates to:
  /// **'単語同期対応・BetterLyrics コミュニティ'**
  String get lyricsProviderDescUnison;

  /// No description provided for @lyricsProviderDescBetterLyrics.
  ///
  /// In ja, this message translates to:
  /// **'Apple / Musixmatch / Spotify 由来の TTML（共用サーバー）'**
  String get lyricsProviderDescBetterLyrics;

  /// No description provided for @lyricsProviderDescAmll.
  ///
  /// In ja, this message translates to:
  /// **'有志が手で付けた単語同期（CC0・収録は少なめ）'**
  String get lyricsProviderDescAmll;

  /// No description provided for @lyricsProviderDescBuaaa.
  ///
  /// In ja, this message translates to:
  /// **'日本語の曲が中心の単語同期'**
  String get lyricsProviderDescBuaaa;

  /// No description provided for @lyricsProviderDescLiriqo.
  ///
  /// In ja, this message translates to:
  /// **'Apple Music などを束ねた API（応答が遅め・最後の手段向き）'**
  String get lyricsProviderDescLiriqo;

  /// No description provided for @lyricsProviderDescLrchub.
  ///
  /// In ja, this message translates to:
  /// **'単語・行同期対応（サイトで直接編集可）'**
  String get lyricsProviderDescLrchub;

  /// No description provided for @lyricsProviderDescLrclib.
  ///
  /// In ja, this message translates to:
  /// **'行同期 LRC コミュニティ'**
  String get lyricsProviderDescLrclib;

  /// No description provided for @lyricsProviderDescNetease.
  ///
  /// In ja, this message translates to:
  /// **'単語同期 (YRC) / 行同期'**
  String get lyricsProviderDescNetease;

  /// No description provided for @lyricsProviderDescKugou.
  ///
  /// In ja, this message translates to:
  /// **'行同期 LRC'**
  String get lyricsProviderDescKugou;

  /// No description provided for @lyricsProviderDescYtmOfficial.
  ///
  /// In ja, this message translates to:
  /// **'YouTube Music 公式歌詞'**
  String get lyricsProviderDescYtmOfficial;

  /// No description provided for @lyricsProviderDescSample.
  ///
  /// In ja, this message translates to:
  /// **'ローカルサンプル'**
  String get lyricsProviderDescSample;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ja'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ja':
      return AppLocalizationsJa();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
