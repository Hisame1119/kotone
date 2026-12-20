import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/floating_glass_nav_bar.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/screens/ytm_webview_login_screen.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/data/settings_backup_service.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

/// 段階K最終受け入れ確認（計画§4要求1・受け入れ基準K2b完了）。
///
/// 言語ごとの翻訳・狭幅確認は app_l10n_test / arb_consistency_test /
/// locale_resolution_test / rtl_layout_test が担い、ここでは最終状態で
/// しか判定できない「19項目を実際にスクロールして全て選べる」
/// 「全言語で再起動保持・設定バックアップ往復」
/// 「ar のRTL一式」「textScaler 1.3 代表（de/ar/ja/en）」を固定する。

class _StubHomeShelvesNotifier extends YtmHomeShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StubExploreShelvesNotifier extends YtmExploreShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StubAccountLibraryNotifier extends YtmAccountLibraryNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StaticPlayerController extends PlayerController {
  @override
  PlayerQueueState build() {
    return const PlayerQueueState(
      queue: [
        YtmTrack(
          videoId: 'v_overflow',
          title: 'A Very Long English Track Title For Overflow Checking',
          artist: 'Overflow Test Artist With A Long Name',
          durationSeconds: 180,
        ),
      ],
      currentIndex: 0,
      durationMs: 180000,
    );
  }
}

class _StubAppIconService implements AppIconService {
  String? currentName;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<String?> getCurrentIconName() async => currentName;

  @override
  Future<void> setIconName(String? iconName) async {
    currentName = iconName;
  }
}

Widget _app({
  required Widget home,
  Locale? locale,
  double textScale = 1.0,
  List<dynamic> overrides = const [],
}) {
  return ProviderScope(
    overrides: [...overrides],
    child: Consumer(
      builder: (context, ref, _) {
        final appLocale = locale ?? ref.watch(appLocaleProvider).locale;
        return MaterialApp(
          locale: appLocale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: kAppLocalizationsDelegates,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.rose),
          darkTheme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
          themeMode: ThemeMode.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        );
      },
    ),
  );
}

List<({String name, Widget widget})> _fullPages() => [
  (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
  (name: 'SettingsTopPage', widget: const Scaffold(body: SettingsTopPage())),
  (
    name: 'AudioSettingsPage',
    widget: const Scaffold(body: AudioSettingsPage()),
  ),
  (
    name: 'LyricsSettingsPage',
    widget: const Scaffold(body: LyricsSettingsPage()),
  ),
  (
    name: 'DisplaySettingsPage',
    widget: const Scaffold(body: DisplaySettingsPage()),
  ),
  (
    name: 'GeneralSettingsPage',
    widget: const Scaffold(body: GeneralSettingsPage()),
  ),
  (
    name: 'DownloadsSettingsPage',
    widget: const Scaffold(body: DownloadsSettingsPage()),
  ),
  (
    name: 'ConnectionsSettingsPage',
    widget: const Scaffold(body: ConnectionsSettingsPage()),
  ),
  (
    name: 'FeedbackSettingsPage',
    widget: const Scaffold(body: FeedbackSettingsPage()),
  ),
  (
    name: 'AboutSettingsPage',
    widget: const Scaffold(body: AboutSettingsPage()),
  ),
  (
    name: 'FloatingGlassNavBar',
    widget: Scaffold(
      body: Center(
        child: FloatingGlassNavBar(
          selectedIndex: 0,
          lowPowerMode: true,
          onSelectTab: (_) {},
          onExpand: () {},
        ),
      ),
    ),
  ),
  (name: 'HomeScreen', widget: const HomeScreen()),
  (name: 'SearchScreen', widget: const SearchScreen()),
  (name: 'LibraryScreen', widget: const LibraryScreen()),
  (
    name: 'FullScreenPlayerScreen',
    widget: const FullScreenPlayerScreen(overlayProgress: 1.0),
  ),
  (
    name: 'YtmCollectionScreen',
    widget: const YtmCollectionScreen(
      args: YtmCollectionRouteArgs(
        title: 'A Very Long English Playlist Title For Overflow',
        browseId: '',
        subtitle: 'Overflow Test Artist',
      ),
    ),
  ),
  (name: 'YtmManualCookieLoginBody', widget: const YtmManualCookieLoginBody()),
];

List<dynamic> _pageOverrides() => [
  ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
  ytmExploreShelvesProvider.overrideWith(_StubExploreShelvesNotifier.new),
  ytmAccountLibraryProvider.overrideWith(_StubAccountLibraryNotifier.new),
  audioBackendProvider.overrideWithValue(MockAudioBackend()),
  playerControllerProvider.overrideWith(_StaticPlayerController.new),
];

void _narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('表示言語はシステム＋18言語の19項目で、並びと保存キーが計画どおり', () {
    expect(AppLocaleOption.values.length, 19);
    expect(AppLocaleOption.values.map((o) => o.storageKey).toList(), [
      'system',
      'ja',
      'en',
      'ko',
      'zh',
      'zh_Hant',
      'es',
      'pt',
      'fr',
      'de',
      'it',
      'ru',
      'uk',
      'ar',
      'hi',
      'id',
      'th',
      'vi',
      'tr',
    ]);
    // 自言語表記は system 以外すべて固定ラベルを持つ。
    for (final option in AppLocaleOption.values.skip(1)) {
      expect(option.nativeLabel, isNotNull, reason: option.storageKey);
      expect(option.nativeLabel!.trim(), isNotEmpty);
    }
  });

  testWidgets('表示言語の選択ページ19項目をスクロールして全てタップでき、即時反映と保存が効く', (tester) async {
    _narrow(tester);
    tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
    tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    await tester.pumpWidget(
      _app(home: const Scaffold(body: GeneralSettingsPage())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
    await tester.pumpAndSettle();

    for (final option in AppLocaleOption.values) {
      final finder = find.byKey(
        Key('settings_app_locale_${option.storageKey}'),
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget, reason: '選択項目が無い: ${option.storageKey}');
      if (option.nativeLabel != null) {
        expect(
          find.text(option.nativeLabel!),
          findsWidgets,
          reason: '自言語表記が無い: ${option.storageKey}',
        );
      }
      await tester.tap(finder);
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(AppLocaleNotifier.prefKey),
        option.storageKey,
        reason: '保存されていない: ${option.storageKey}',
      );
      expect(
        tester.takeException(),
        isNull,
        reason: '切替で例外: ${option.storageKey}',
      );
    }
  });

  test('全19項目で再起動後の保持（保存値からの再読込）が効く', () async {
    for (final option in AppLocaleOption.values) {
      SharedPreferences.setMockInitialValues({
        AppLocaleNotifier.prefKey: option.storageKey,
      });
      final container = ProviderContainer();
      // build() の非同期読み込み完了を待つ。
      container.read(appLocaleProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        container.read(appLocaleProvider),
        option,
        reason: '再読込できない: ${option.storageKey}',
      );
      container.dispose();
    }
  });

  test('全19項目で設定バックアップの export/import 往復が効く', () async {
    for (final option in AppLocaleOption.values) {
      SharedPreferences.setMockInitialValues({
        AppLocaleNotifier.prefKey: option.storageKey,
      });
      final exported = await SettingsBackupService.exportToJson();
      final decoded = jsonDecode(exported) as Map<String, dynamic>;
      final settings = decoded['settings'] as Map<String, dynamic>;
      expect(
        settings[AppLocaleNotifier.prefKey],
        option.storageKey,
        reason: 'export に言語が無い: ${option.storageKey}',
      );

      // 別言語の状態へ取り込んで、言語設定が往復することを見る。
      SharedPreferences.setMockInitialValues({
        AppLocaleNotifier.prefKey: option == AppLocaleOption.ja ? 'en' : 'ja',
      });
      final container = ProviderContainer(
        overrides: [
          appIconServiceProvider.overrideWithValue(_StubAppIconService()),
        ],
      );
      final parsed = SettingsBackupService.parseAndValidate(exported);
      await SettingsBackupService.applyBackup(parsed, container: container);
      expect(
        container.read(appLocaleProvider),
        option,
        reason: 'import で言語が戻らない: ${option.storageKey}',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppLocaleNotifier.prefKey), option.storageKey);
      container.dispose();
    }
  });

  testWidgets('狭幅（360×800）日本語ロケールで設定トップ・一般設定・表示言語選択・ナビがオーバーフローしない', (
    tester,
  ) async {
    _narrow(tester);
    for (final page in _fullPages().where(
      (p) => [
        'SettingsTopPage',
        'GeneralSettingsPage',
        'FloatingGlassNavBar',
      ].contains(p.name),
    )) {
      await tester.pumpWidget(
        _app(locale: const Locale('ja'), home: page.widget),
      );
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow in ${page.name} under Japanese locale',
      );
    }
    await tester.pumpWidget(
      _app(
        locale: const Locale('ja'),
        home: const Scaffold(body: GeneralSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
    await tester.pumpAndSettle();
    expect(find.text('日本語'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('狭幅（360×800）アラビア語RTLで英語対象17画面一式＋表示言語選択がオーバーフローしない', (
    tester,
  ) async {
    _narrow(tester);
    for (final page in _fullPages()) {
      await tester.pumpWidget(
        _app(
          locale: const Locale('ar'),
          overrides: _pageOverrides(),
          home: page.widget,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in ${page.name} under Arabic RTL',
      );
    }
    await tester.pumpWidget(
      _app(
        locale: const Locale('ar'),
        overrides: _pageOverrides(),
        home: const Scaffold(body: GeneralSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
    await tester.pumpAndSettle();
    expect(find.text('العربية'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  for (final locale in [
    const Locale('de'),
    const Locale('ar'),
    const Locale('ja'),
    const Locale('en'),
  ]) {
    testWidgets(
      '狭幅（360×800）textScaler 1.3 ${locale.languageCode} で設定トップ・一般設定・表示言語選択・ナビがオーバーフローしない',
      (tester) async {
        _narrow(tester);
        for (final page in _fullPages().where(
          (p) => [
            'SettingsTopPage',
            'GeneralSettingsPage',
            'FloatingGlassNavBar',
          ].contains(p.name),
        )) {
          await tester.pumpWidget(
            _app(locale: locale, textScale: 1.3, home: page.widget),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason:
                'Overflow in ${page.name} under ${locale.languageCode} '
                'at textScaler 1.3',
          );
        }
        await tester.pumpWidget(
          _app(
            locale: locale,
            textScale: 1.3,
            home: const Scaffold(body: GeneralSettingsPage()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Overflow in language selection under '
              '${locale.languageCode} at textScaler 1.3',
        );
      },
    );
  }
}
