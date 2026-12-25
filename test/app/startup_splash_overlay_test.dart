import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/app/startup_splash_overlay.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/auth/data/auth_credential_store.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/widgets/update_check_host.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

class _ControlledYtmClient implements YtmApiClient {
  _ControlledYtmClient({
    this.homeCompleter,
    this.exploreCompleter,
    this.libraryCompleter,
    this.libraryPageCompleter,
    this.libraryPageHandler,
    this.homeError,
  });

  final Completer<List<YtmShelf>>? homeCompleter;
  final Completer<List<YtmShelf>>? exploreCompleter;
  final Completer<List<YtmShelf>>? libraryCompleter;
  final Completer<YtmLibraryPage>? libraryPageCompleter;
  final Future<YtmLibraryPage> Function(int callIndex)? libraryPageHandler;
  final Object? homeError;

  int fetchHomeCalls = 0;
  int fetchExploreCalls = 0;
  int fetchLibraryCalls = 0;
  int fetchLibraryPageCalls = 0;

  static const YtmTrack sampleTrack = YtmTrack(
    videoId: 'splash_song_1',
    title: 'Splash Ready Song',
    artist: 'Kotone Artist',
    durationSeconds: 180,
  );

  static const List<YtmShelf> sampleHomeShelves = [
    YtmShelf(title: 'Splash Home Shelf', items: [sampleTrack]),
  ];

  static const List<YtmShelf> sampleExploreShelves = [
    YtmShelf(title: 'Splash Explore Shelf', items: [sampleTrack]),
  ];

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async {
    fetchHomeCalls++;
    if (homeError != null) throw homeError!;
    if (homeCompleter != null) return homeCompleter!.future;
    return sampleHomeShelves;
  }

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async {
    fetchExploreCalls++;
    if (exploreCompleter != null) return exploreCompleter!.future;
    return sampleExploreShelves;
  }

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    fetchLibraryCalls++;
    if (libraryCompleter != null) return libraryCompleter!.future;
    return const [];
  }

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async {
    fetchLibraryPageCalls++;
    if (libraryPageHandler != null) {
      return libraryPageHandler!(fetchLibraryPageCalls);
    }
    if (libraryPageCompleter != null) return libraryPageCompleter!.future;
    return const YtmLibraryPage(items: [], shelves: [], sortOptions: []);
  }

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(queue: []);

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async => false;

  @override
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield const [];
  }

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmAccountInfo?> fetchAccountInfo({
    YtmAuthCredentials? overrideCredentials,
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async => true;

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield const YtmCollectionPage(
      header: YtmCollectionHeader(),
      items: [],
      isComplete: true,
    );
  }

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(name: 'Test Artist');

  @override
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<void> setArtistSubscription(
    String channelId, {
    required bool subscribed,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => null;
}

class _DelayedAuthStore implements AuthCredentialStore {
  _DelayedAuthStore({this.loadCompleter});

  final Completer<YtmAuthCredentials?>? loadCompleter;

  @override
  Future<YtmAuthCredentials?> load() async {
    if (loadCompleter != null) return loadCompleter!.future;
    return null;
  }

  @override
  Future<void> save(YtmAuthCredentials creds) async {}

  @override
  Future<void> clear() async {}
}

class _FakeAppIconService implements AppIconService {
  _FakeAppIconService({this.currentIconName});

  final String? currentIconName;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<String?> getCurrentIconName() async => currentIconName;

  @override
  Future<void> setIconName(String? iconName) async {}
}

class _NoOpLyricsProvider implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'NoOp';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async => null;
}

class _NoOpTranslationService extends LyricsTranslationService {
  _NoOpTranslationService() : super(dio: Dio());
}

class _ArabicLocaleNotifier extends AppLocaleNotifier {
  @override
  AppLocaleOption build() => AppLocaleOption.ar;
}

class _FakeUpdateChecker extends UpdateChecker {
  _FakeUpdateChecker({this.latest}) : super(dio: Dio());

  final LatestVersion? latest;
  int checkCalls = 0;

  @override
  Future<int?> consumeUpdateReportPreviousBuild({
    required int currentBuildNumber,
  }) async => null;

  @override
  Future<LatestVersion?> check({
    required int currentBuildNumber,
    bool ignoreDismissed = false,
  }) async {
    checkCalls++;
    return latest;
  }

  @override
  Future<int?> fetchStableBuildNumber() async => null;

  @override
  Future<ChangelogFeed?> fetchChangelog() async => null;
}

Widget _buildTestApp({
  required _ControlledYtmClient client,
  _DelayedAuthStore? authStore,
  StartupTab initialTab = StartupTab.home,
  AppThemeModeOption initialThemeMode = AppThemeModeOption.dark,
  AppIconVariant initialIcon = AppIconVariant.defaultVariant,
  bool isTvMode = false,
  bool? splashEnabledOverride,
  Duration? splashTimeoutOverride,
  _FakeUpdateChecker? updateChecker,
}) {
  return ProviderScope(
    overrides: [
      ytmInnerTubeClientProvider.overrideWithValue(client),
      audioBackendProvider.overrideWithValue(MockAudioBackend()),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: [_NoOpLyricsProvider()]),
      ),
      lyricsTranslationServiceProvider.overrideWithValue(
        _NoOpTranslationService(),
      ),
      authCredentialStoreProvider.overrideWithValue(
        authStore ?? _DelayedAuthStore(),
      ),
      appIconServiceProvider.overrideWithValue(
        _FakeAppIconService(currentIconName: initialIcon.nativeIconName),
      ),
      initialStartupTabProvider.overrideWithValue(initialTab),
      initialThemeModeProvider.overrideWithValue(initialThemeMode),
      initialAppIconVariantProvider.overrideWithValue(initialIcon),
      isTvModeProvider.overrideWithValue(isTvMode),
      if (splashEnabledOverride != null)
        startupSplashEnabledProvider.overrideWithValue(splashEnabledOverride),
      if (splashTimeoutOverride != null)
        startupSplashTimeoutProvider.overrideWithValue(splashTimeoutOverride),
      if (updateChecker != null) ...[
        updateCheckerProvider.overrideWithValue(updateChecker),
        packageInfoProvider.overrideWith(
          (_) async => PackageInfo(
            appName: 'Kotone',
            packageName: 'io.github.hisame1119.ytm_lyrics',
            version: '0.2.2',
            buildNumber: '10',
          ),
        ),
      ],
    ],
    child: const YtmLyricsApp(),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    UpdateCheckHost.resetCheckedForTest();
    UpdateCheckHost.enableCheckForTest(enabled: false);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    UpdateCheckHost.resetCheckedForTest();
    UpdateCheckHost.enableCheckForTest(enabled: false);
  });

  group('StartupSplashOverlay A1: visual, theme, icon, blocking', () {
    testWidgets(
      'dark theme shows selected icon on dark scaffoldBg, blocks taps and semantics',
      (tester) async {
        final homeCompleter = Completer<List<YtmShelf>>();
        final client = _ControlledYtmClient(homeCompleter: homeCompleter);
        const selectedIcon = AppIconVariant(
          style: AppIconStyle.ytmIos,
          color: AppIconColor.ocean,
        );

        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _buildTestApp(
              client: client,
              initialThemeMode: AppThemeModeOption.dark,
              initialIcon: selectedIcon,
            ),
          );
          await tester.pump();

          expect(
            find.byKey(const Key('startup_splash_overlay')),
            findsOneWidget,
          );

          final bg = tester.widget<ColoredBox>(
            find.byKey(const Key('startup_splash_background')),
          );
          expect(bg.color, const Color(0xFF030306));

          final image = tester.widget<Image>(
            find.descendant(
              of: find.byKey(const Key('startup_splash_icon')),
              matching: find.byType(Image),
            ),
          );
          expect(
            (image.image as AssetImage).assetName,
            selectedIcon.inAppAssetPath,
          );
          expect(image.width, StartupSplashOverlay.iconSize);
          expect(image.height, StartupSplashOverlay.iconSize);

          // Underlying tabs must not receive taps while splash is active.
          final container = ProviderScope.containerOf(
            tester.element(find.byKey(const Key('startup_splash_overlay'))),
          );
          expect(
            container
                .read(appRouterProvider)
                .routeInformationProvider
                .value
                .uri
                .path,
            '/home',
          );
          await tester.tap(
            find.byKey(const Key('nav_tab_library')),
            warnIfMissed: false,
          );
          await tester.pump();
          expect(
            find.byKey(const Key('startup_splash_overlay')),
            findsOneWidget,
          );
          expect(
            container
                .read(appRouterProvider)
                .routeInformationProvider
                .value
                .uri
                .path,
            '/home',
          );

          // BlockSemantics hides underlying labels and exposes only 'Kotone'.
          expect(find.bySemanticsLabel('Kotone'), findsOneWidget);
          expect(find.bySemanticsLabel('ライブラリ'), findsNothing);
          expect(find.bySemanticsLabel('Library'), findsNothing);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'light theme uses light scaffoldBg and dark mono disc icon uses white-inner asset',
      (tester) async {
        final homeCompleter1 = Completer<List<YtmShelf>>();
        await tester.pumpWidget(
          _buildTestApp(
            client: _ControlledYtmClient(homeCompleter: homeCompleter1),
            initialThemeMode: AppThemeModeOption.light,
          ),
        );
        await tester.pump();

        final lightBg = tester.widget<ColoredBox>(
          find.byKey(const Key('startup_splash_background')),
        );
        expect(lightBg.color, const Color(0xFFF5F6FA));

        // Unmount cleanly without timer leak, then verify dark mono icon.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        const monoIcon = AppIconVariant(
          style: AppIconStyle.ytm,
          color: AppIconColor.mono,
        );
        final homeCompleter2 = Completer<List<YtmShelf>>();
        await tester.pumpWidget(
          _buildTestApp(
            client: _ControlledYtmClient(homeCompleter: homeCompleter2),
            initialThemeMode: AppThemeModeOption.dark,
            initialIcon: monoIcon,
          ),
        );
        await tester.pump();

        final monoImage = tester.widget<Image>(
          find.descendant(
            of: find.byKey(const Key('startup_splash_icon')),
            matching: find.byType(Image),
          ),
        );
        expect(
          (monoImage.image as AssetImage).assetName,
          monoIcon.inAppWhiteAssetPath,
        );
      },
    );

    testWidgets(
      'no overflow at 360pt width, RTL ar, text scale 1.3, and 915x412 landscape',
      (tester) async {
        for (final size in const [Size(360, 740), Size(915, 412)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final homeCompleter = Completer<List<YtmShelf>>();
          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.3),
              ),
              child: ProviderScope(
                overrides: [
                  ytmInnerTubeClientProvider.overrideWithValue(
                    _ControlledYtmClient(homeCompleter: homeCompleter),
                  ),
                  audioBackendProvider.overrideWithValue(MockAudioBackend()),
                  lyricsRepositoryProvider.overrideWithValue(
                    LyricsRepository(providers: [_NoOpLyricsProvider()]),
                  ),
                  lyricsTranslationServiceProvider.overrideWithValue(
                    _NoOpTranslationService(),
                  ),
                  authCredentialStoreProvider.overrideWithValue(
                    _DelayedAuthStore(),
                  ),
                  appIconServiceProvider.overrideWithValue(
                    _FakeAppIconService(),
                  ),
                  appLocaleProvider.overrideWith(_ArabicLocaleNotifier.new),
                ],
                child: const YtmLyricsApp(),
              ),
            ),
          );
          await tester.pump();

          final overlayFinder = find.byKey(const Key('startup_splash_overlay'));
          expect(overlayFinder, findsOneWidget);
          expect(
            Directionality.of(tester.element(overlayFinder)),
            TextDirection.rtl,
          );
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      },
    );
  });

  group('StartupSplashOverlay A2: readiness and fade dismissal', () {
    testWidgets(
      'holds until home feed loads, fades out (240ms) with hit pass-through, then unmounts',
      (tester) async {
        final homeCompleter = Completer<List<YtmShelf>>();
        final client = _ControlledYtmClient(homeCompleter: homeCompleter);

        await tester.pumpWidget(_buildTestApp(client: client));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Still held while home request is pending.
        await tester.pump(const Duration(seconds: 2));
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Resolve home shelves -> enters fadingOut immediately.
        homeCompleter.complete(_ControlledYtmClient.sampleHomeShelves);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));

        // During fade-out, overlay is still animating but ignores pointer events.
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);
        final ignorePointer = tester.widget<IgnorePointer>(
          find
              .descendant(
                of: find.byKey(const Key('startup_splash_overlay')),
                matching: find.byType(IgnorePointer),
              )
              .first,
        );
        expect(ignorePointer.ignoring, isTrue);

        // After fade duration (240ms), overlay is completely unmounted.
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
        expect(find.text('Splash Ready Song'), findsOneWidget);
      },
    );

    testWidgets(
      'holds until search explore feed loads when StartupTab.search is configured',
      (tester) async {
        final exploreCompleter = Completer<List<YtmShelf>>();
        final client = _ControlledYtmClient(
          homeCompleter: Completer<List<YtmShelf>>(), // home never completes
          exploreCompleter: exploreCompleter,
        );

        await tester.pumpWidget(
          _buildTestApp(client: client, initialTab: StartupTab.search),
        );
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        exploreCompleter.complete(_ControlledYtmClient.sampleExploreShelves);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
        expect(find.text('Splash Explore Shelf'), findsOneWidget);
      },
    );

    testWidgets(
      'StartupTab.library signed out waits for auth load then dismisses',
      (tester) async {
        final authCompleter = Completer<YtmAuthCredentials?>();
        final client = _ControlledYtmClient();

        await tester.pumpWidget(
          _buildTestApp(
            client: client,
            authStore: _DelayedAuthStore(loadCompleter: authCompleter),
            initialTab: StartupTab.library,
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Auth resolves signed out -> dismisses cleanly.
        authCompleter.complete(null);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'StartupTab.library with delayed auth, signed in, and empty cache waits for initial remote library load',
      (tester) async {
        final authCompleter = Completer<YtmAuthCredentials?>();
        final libraryCompleter = Completer<List<YtmShelf>>();
        final libraryPageCompleter = Completer<YtmLibraryPage>();
        final client = _ControlledYtmClient(
          libraryCompleter: libraryCompleter,
          libraryPageCompleter: libraryPageCompleter,
        );
        final creds = YtmAuthCredentials(
          rawCookie: 'SAPISID=test_sapisid_value',
          sapisid: 'test_sapisid_value',
          savedAt: DateTime.utc(2026, 12, 26),
          accountName: 'Test User',
        );

        await tester.pumpWidget(
          _buildTestApp(
            client: client,
            authStore: _DelayedAuthStore(loadCompleter: authCompleter),
            initialTab: StartupTab.library,
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Auth finishes after initial frame -> must NOT falsely dismiss yet.
        authCompleter.complete(creds);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Account library resolves empty -> still waiting for remote page fetch.
        libraryCompleter.complete(const []);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Initial remote page finishes -> now dismisses.
        libraryPageCompleter.complete(
          const YtmLibraryPage(items: [], shelves: [], sortOptions: []),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'StartupTab.library signed in with populated account library dismisses without waiting for remote page',
      (tester) async {
        final authCompleter = Completer<YtmAuthCredentials?>();
        final libraryCompleter = Completer<List<YtmShelf>>();
        final neverCompletingPage = Completer<YtmLibraryPage>();
        final client = _ControlledYtmClient(
          libraryCompleter: libraryCompleter,
          libraryPageCompleter: neverCompletingPage,
        );
        final creds = YtmAuthCredentials(
          rawCookie: 'SAPISID=test_sapisid_value',
          sapisid: 'test_sapisid_value',
          savedAt: DateTime.utc(2026, 12, 26),
          accountName: 'Test User',
        );

        await tester.pumpWidget(
          _buildTestApp(
            client: client,
            authStore: _DelayedAuthStore(loadCompleter: authCompleter),
            initialTab: StartupTab.library,
          ),
        );
        await tester.pump();
        authCompleter.complete(creds);
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        libraryCompleter.complete(const [
          YtmShelf(
            title: 'Saved Playlists',
            items: [_ControlledYtmClient.sampleTrack],
          ),
        ]);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'StartupTab.library signed in dismisses when initial remote page fetch fails',
      (tester) async {
        final authCompleter = Completer<YtmAuthCredentials?>();
        final libraryCompleter = Completer<List<YtmShelf>>();
        final pageCompleter = Completer<YtmLibraryPage>();
        final client = _ControlledYtmClient(
          libraryCompleter: libraryCompleter,
          libraryPageCompleter: pageCompleter,
        );
        final creds = YtmAuthCredentials(
          rawCookie: 'SAPISID=test_sapisid_value',
          sapisid: 'test_sapisid_value',
          savedAt: DateTime.utc(2026, 12, 26),
          accountName: 'Test User',
        );

        await tester.pumpWidget(
          _buildTestApp(
            client: client,
            authStore: _DelayedAuthStore(loadCompleter: authCompleter),
            initialTab: StartupTab.library,
          ),
        );
        await tester.pump();
        authCompleter.complete(creds);
        await tester.pump();
        libraryCompleter.complete(const []);
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        pageCompleter.completeError(Exception('remote library failed'));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'StartupTab.library holds splash during refetch when account library resolves after empty initial remote page',
      (tester) async {
        final authCompleter = Completer<YtmAuthCredentials?>();
        final libraryCompleter = Completer<List<YtmShelf>>();
        final firstPageCompleter = Completer<YtmLibraryPage>();
        final secondPageCompleter = Completer<YtmLibraryPage>();
        final client = _ControlledYtmClient(
          libraryCompleter: libraryCompleter,
          libraryPageHandler: (callIndex) {
            if (callIndex == 1) return firstPageCompleter.future;
            return secondPageCompleter.future;
          },
        );
        final creds = YtmAuthCredentials(
          rawCookie: 'SAPISID=test_sapisid_value',
          sapisid: 'test_sapisid_value',
          savedAt: DateTime.utc(2026, 12, 26),
          accountName: 'Test User',
        );

        await tester.pumpWidget(
          _buildTestApp(
            client: client,
            authStore: _DelayedAuthStore(loadCompleter: authCompleter),
            initialTab: StartupTab.library,
          ),
        );
        await tester.pump();
        authCompleter.complete(creds);
        await tester.pump();
        await tester.pump();
        expect(client.fetchLibraryPageCalls, 1);

        // First remote page completes empty before ytmAccountLibraryProvider resolves.
        firstPageCompleter.complete(
          const YtmLibraryPage(items: [], shelves: [], sortOptions: []),
        );
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Account library now resolves empty, triggering refetch (call #2).
        // Pump past the 240ms fade duration to prove splash stayed active (did not begin dismissing).
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        libraryCompleter.complete(const []);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(client.fetchLibraryPageCalls, 2);
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Refetch completes -> now splash dismisses cleanly.
        secondPageCompleter.complete(
          const YtmLibraryPage(items: [], shelves: [], sortOptions: []),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets('dismisses immediately when disableAnimations is enabled', (
      tester,
    ) async {
      final homeCompleter = Completer<List<YtmShelf>>();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            disableAnimations: true,
          ),
          child: _buildTestApp(
            client: _ControlledYtmClient(homeCompleter: homeCompleter),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

      homeCompleter.complete(_ControlledYtmClient.sampleHomeShelves);
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
    });

    testWidgets(
      'starting directly in fadingOut when already ready completes dismissal',
      (tester) async {
        final client = _ControlledYtmClient();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ytmInnerTubeClientProvider.overrideWithValue(client),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              lyricsRepositoryProvider.overrideWithValue(
                LyricsRepository(providers: [_NoOpLyricsProvider()]),
              ),
              lyricsTranslationServiceProvider.overrideWithValue(
                _NoOpTranslationService(),
              ),
              authCredentialStoreProvider.overrideWithValue(
                _DelayedAuthStore(),
              ),
              appIconServiceProvider.overrideWithValue(_FakeAppIconService()),
              startupTabReadyProvider.overrideWithValue(true),
            ],
            child: const YtmLyricsApp(),
          ),
        );
        // Starts directly in fadingOut, completes after 240ms.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );
  });

  group('StartupSplashOverlay A3: 10-second force-open and error handling', () {
    testWidgets(
      'force-opens after 10 seconds when startup feed never completes',
      (tester) async {
        final neverCompletes = Completer<List<YtmShelf>>();
        final client = _ControlledYtmClient(homeCompleter: neverCompletes);

        await tester.pumpWidget(_buildTestApp(client: client));
        await tester.pump();

        // Still active at 9.9 seconds.
        await tester.pump(const Duration(milliseconds: 9900));
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // At 10.0 seconds, timeout triggers fade-out.
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'dismisses immediately on startup feed Exception even while Riverpod 3.x is actively retrying',
      (tester) async {
        final client = _ControlledYtmClient(
          homeError: Exception('network unavailable'),
        );

        await tester.pumpWidget(_buildTestApp(client: client));
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Verify Riverpod 3.x default retry is genuinely active (isLoading && hasError).
        final homeAsync = container.read(ytmHomeShelvesProvider);
        expect(homeAsync.hasError, isTrue);
        expect(homeAsync.isLoading, isTrue);

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        // Dismissed well before the 10-second timeout despite Riverpod auto-retry.
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);

        // Drain any pending Riverpod retry timers on unmount.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('StartupSplashOverlay A4: warm resume never re-shows splash', () {
    testWidgets(
      'paused -> resumed lifecycle transition does not re-show dismissed splash',
      (tester) async {
        final client = _ControlledYtmClient();

        await tester.pumpWidget(_buildTestApp(client: client));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);

        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );
  });

  group(
    'StartupSplashOverlay A5: platform exclusion and existing startup behavior',
    () {
      testWidgets(
        'Windows desktop does not show splash and does not subscribe to startupTabReadyProvider',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
          try {
            var readyEvaluated = false;

            final container = ProviderContainer(
              overrides: [
                startupTabReadyProvider.overrideWith((ref) {
                  readyEvaluated = true;
                  return false;
                }),
              ],
            );
            addTearDown(container.dispose);

            expect(container.read(startupSplashEnabledProvider), isFalse);
            expect(
              container.read(startupSplashControllerProvider),
              StartupSplashPhase.dismissed,
            );
            expect(readyEvaluated, isFalse);
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );

      testWidgets(
        'TV mode does not show splash and does not subscribe to startupTabReadyProvider',
        (tester) async {
          var readyEvaluated = false;

          final container = ProviderContainer(
            overrides: [
              isTvModeProvider.overrideWithValue(true),
              startupTabReadyProvider.overrideWith((ref) {
                readyEvaluated = true;
                return false;
              }),
            ],
          );
          addTearDown(container.dispose);

          expect(container.read(startupSplashEnabledProvider), isFalse);
          expect(
            container.read(startupSplashControllerProvider),
            StartupSplashPhase.dismissed,
          );
          expect(readyEvaluated, isFalse);
        },
      );

      testWidgets(
        'UpdateCheckHost still runs on cold launch alongside StartupSplashOverlay',
        (tester) async {
          UpdateCheckHost.enableCheckForTest(enabled: true);
          final checker = _FakeUpdateChecker(
            latest: LatestVersion(
              version: '0.3.0',
              buildNumber: 20,
              channel: UpdateChannel.standard,
              commitTitle: 'Release 0.3.0',
            ),
          );
          final client = _ControlledYtmClient();

          await tester.pumpWidget(
            _buildTestApp(client: client, updateChecker: checker),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump();

          expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
          expect(checker.checkCalls, 1);
          expect(find.byType(AlertDialog), findsOneWidget);
        },
      );
    },
  );
}
