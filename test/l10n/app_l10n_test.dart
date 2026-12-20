import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/floating_glass_nav_bar.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/screens/ytm_webview_login_screen.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/widgets/update_check_host.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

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

Widget _localizedApp({
  required Widget home,
  Locale? locale,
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
          home: home,
        );
      },
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AppLocaleNotifier', () {
    test('既定値は system で、設定変更・永続化・再読込・不正値フォールバックが動作する', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(appLocaleProvider), AppLocaleOption.system);
      // 解決済みロケールの詳細ケースは locale_resolution_test で固定する。
      expect(
        AppLocaleOption.system.effectiveLocale(
          platformLocales: const [Locale('ja', 'JP')],
          supportedLocales: AppLocalizations.supportedLocales,
        ),
        const Locale('ja'),
      );
      expect(
        AppLocaleOption.en.effectiveLocale(
          platformLocales: const [Locale('ja', 'JP')],
          supportedLocales: AppLocalizations.supportedLocales,
        ),
        const Locale('en'),
      );

      await container
          .read(appLocaleProvider.notifier)
          .setLocaleOption(AppLocaleOption.en);
      expect(container.read(appLocaleProvider), AppLocaleOption.en);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppLocaleNotifier.prefKey), 'en');

      // 不正値を保存して reloadFromPrefs すると system にフォールバックする
      await prefs.setString(AppLocaleNotifier.prefKey, 'unknown_lang');
      await container.read(appLocaleProvider.notifier).reloadFromPrefs();
      expect(container.read(appLocaleProvider), AppLocaleOption.system);
    });
  });

  group('言語切替 UI と狭幅英語オーバーフロー回帰', () {
    testWidgets('一般設定から再起動なしで日本語と英語を即時切替できる', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
      tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);

      await tester.pumpWidget(
        _localizedApp(home: const Scaffold(body: GeneralSettingsPage())),
      );
      await tester.pumpAndSettle();

      expect(find.text('一般'), findsOneWidget);
      expect(find.text('表示言語'), findsOneWidget);
      expect(find.text('設定をエクスポート'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_en')));
      await tester.pumpAndSettle();

      // 選択ページ自体も英語表示に追従する
      expect(find.text('Language'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppLocaleNotifier.prefKey), 'en');

      await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
      await tester.pumpAndSettle();
      expect(find.text('General'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('Export settings'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_ja')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
      await tester.pumpAndSettle();
      expect(find.text('一般'), findsOneWidget);
    });

    testWidgets('狭幅（360×800）英語ロケールで設定各画面・ナビ・主要画面がオーバーフローしない', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('en'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under English locale',
        );
      }
    });

    testWidgets('狭幅（360×800）韓国語ロケールで設定トップ・一般設定・表示言語選択・ナビがオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pages = <({String name, Widget widget})>[
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
        (
          name: 'GeneralSettingsPage',
          widget: const Scaffold(body: GeneralSettingsPage()),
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
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(locale: const Locale('ko'), home: page.widget),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Korean locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）も韓国語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('ko'),
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('한국어'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Korean',
      );
    });
    testWidgets('狭幅（360×800）中国語（簡体）ロケールで設定トップ・一般設定・表示言語選択・ナビがオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pages = <({String name, Widget widget})>[
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
        (
          name: 'GeneralSettingsPage',
          widget: const Scaffold(body: GeneralSettingsPage()),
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
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(locale: const Locale('zh'), home: page.widget),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Overflow or exception in ${page.name} under Chinese (Simplified) locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）も中国語（簡体）で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('zh'),
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('简体中文'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Chinese (Simplified)',
      );
    });
    testWidgets('狭幅（360×800）中国語（繁体）ロケールで設定トップ・一般設定・表示言語選択・ナビがオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pages = <({String name, Widget widget})>[
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
        (
          name: 'GeneralSettingsPage',
          widget: const Scaffold(body: GeneralSettingsPage()),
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
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: 'Hant',
            ),
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Overflow or exception in ${page.name} under Chinese (Traditional) locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）も中国語（繁体）で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hant',
          ),
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('繁體中文'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Chinese (Traditional)',
      );
    });
    testWidgets('狭幅（360×800）アラビア語ロケールで設定トップ・一般設定・表示言語選択・ナビがオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pages = <({String name, Widget widget})>[
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
        (
          name: 'GeneralSettingsPage',
          widget: const Scaffold(body: GeneralSettingsPage()),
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
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(locale: const Locale('ar'), home: page.widget),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Arabic locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もアラビア語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('ar'),
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('العربية'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Arabic',
      );
    });

    testWidgets('狭幅（360×800）スペイン語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 長い言語の代表として、英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('es'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Spanish locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もスペイン語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('es'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Español'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Spanish',
      );
    });
    testWidgets('狭幅（360×800）ポルトガル語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 長い言語の代表として、英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('pt'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Overflow or exception in ${page.name} under Portuguese locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もポルトガル語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('pt'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Português'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Portuguese',
      );
    });
    testWidgets('狭幅（360×800）フランス語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 長い言語の代表として、英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('fr'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under French locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もフランス語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('fr'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Français'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under French',
      );
    });
    testWidgets('狭幅（360×800）ドイツ語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 複合語が長く長さの代表になるため、英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('de'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under German locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もドイツ語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('de'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Deutsch'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under German',
      );
    });
    testWidgets('狭幅（360×800）イタリア語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('it'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Italian locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もイタリア語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('it'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Italiano'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Italian',
      );
    });
    testWidgets('狭幅（360×800）ロシア語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('ru'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Russian locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もロシア語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('ru'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Русский'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Russian',
      );
    });
    testWidgets('狭幅（360×800）ウクライナ語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('uk'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Overflow or exception in ${page.name} under Ukrainian locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もウクライナ語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('uk'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Українська'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Ukrainian',
      );
    });
    testWidgets('狭幅（360×800）ヒンディー語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('hi'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Hindi locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もヒンディー語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('hi'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('हिन्दी'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Hindi',
      );
    });
    testWidgets('狭幅（360×800）インドネシア語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('id'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Overflow or exception in ${page.name} under Indonesian locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もインドネシア語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('id'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Bahasa Indonesia'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Indonesian',
      );
    });
    testWidgets('狭幅（360×800）タイ語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('th'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Thai locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もタイ語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('th'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('ไทย'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Thai',
      );
    });
    testWidgets('狭幅（360×800）ベトナム語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('vi'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason:
              'Overflow or exception in ${page.name} under Vietnamese locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もベトナム語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('vi'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Tiếng Việt'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Vietnamese',
      );
    });
    testWidgets('狭幅（360×800）トルコ語ロケールで設定各画面・ナビ・主要画面・表示言語選択がオーバーフローしない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 狭幅スモークに加え、長言語代表と同じ英語オーバーフロー対象画面一式で確認する。
      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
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
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('tr'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under Turkish locale',
        );
      }

      // 表示言語の選択ページ（一般設定から遷移）もトルコ語で確認する。
      await tester.pumpWidget(
        _localizedApp(
          locale: const Locale('tr'),
          overrides: [
            ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            ytmAccountLibraryProvider.overrideWith(
              _StubAccountLibraryNotifier.new,
            ),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerControllerProvider.overrideWith(_StaticPlayerController.new),
          ],
          home: const Scaffold(body: GeneralSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      expect(find.text('Türkçe'), findsOneWidget);
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception in language selection under Turkish',
      );
    });
  });

  group('UpdateCheckHost ロケール連動', () {
    setUp(() {
      UpdateCheckHost.resetCheckedForTest();
      UpdateCheckHost.enableCheckForTest();
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() => UpdateCheckHost.enableCheckForTest(enabled: false));

    testWidgets('OS が日本語でもアプリ内言語を英語にすると更新報告・リリースノートが英語になる', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      SharedPreferences.setMockInitialValues({
        lastSeenBuildKey: 37,
        AppLocaleNotifier.prefKey: 'en',
      });

      const feed = ChangelogFeed(
        format: 2,
        versions: [
          ChangelogVersionEntry(
            version: '0.2.1',
            buildNumber: 38,
            notes: BilingualReleaseNotes(
              ja: LocalizedReleaseNotes(newItems: ['日本語の新機能']),
              en: LocalizedReleaseNotes(newItems: ['English new feature']),
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            packageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'Kotone',
                packageName: 'io.github.hisame1119.ytm_lyrics',
                version: '0.2.1',
                buildNumber: '38',
                buildSignature: '',
              ),
            ),
            updateCheckerProvider.overrideWith(
              (ref) => UpdateChecker(
                dio: Dio(),
                fetcher: (_, _) async => const LatestVersion(
                  version: '0.2.2',
                  buildNumber: 39,
                  commitTitle: 'feat: next',
                ),
                changelogFetcher: () async => feed,
              ),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              final locale = ref.watch(appLocaleProvider).locale;
              return MaterialApp(
                locale: locale,
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: kAppLocalizationsDelegates,
                navigatorKey: ref.watch(rootNavigatorKeyProvider),
                home: const UpdateCheckHost(
                  child: Scaffold(body: Text('home')),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App updated'), findsOneWidget);
      expect(find.text('English new feature'), findsOneWidget);
      expect(find.text('日本語の新機能'), findsNothing);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    });

    testWidgets('OS が英語でもアプリ内言語を日本語にすると更新報告・リリースノートが日本語になる', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      SharedPreferences.setMockInitialValues({
        lastSeenBuildKey: 37,
        AppLocaleNotifier.prefKey: 'ja',
      });

      const feed = ChangelogFeed(
        format: 2,
        versions: [
          ChangelogVersionEntry(
            version: '0.2.1',
            buildNumber: 38,
            notes: BilingualReleaseNotes(
              ja: LocalizedReleaseNotes(newItems: ['日本語の新機能']),
              en: LocalizedReleaseNotes(newItems: ['English new feature']),
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            packageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'Kotone',
                packageName: 'io.github.hisame1119.ytm_lyrics',
                version: '0.2.1',
                buildNumber: '38',
                buildSignature: '',
              ),
            ),
            updateCheckerProvider.overrideWith(
              (ref) => UpdateChecker(
                dio: Dio(),
                fetcher: (_, _) async => null,
                changelogFetcher: () async => feed,
              ),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              final locale = ref.watch(appLocaleProvider).locale;
              return MaterialApp(
                locale: locale,
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: kAppLocalizationsDelegates,
                navigatorKey: ref.watch(rootNavigatorKeyProvider),
                home: const UpdateCheckHost(
                  child: Scaffold(body: Text('home')),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('アップデートしました'), findsOneWidget);
      expect(find.text('日本語の新機能'), findsOneWidget);
      expect(find.text('English new feature'), findsNothing);
    });
  });
}
