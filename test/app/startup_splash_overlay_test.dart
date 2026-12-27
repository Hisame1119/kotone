import 'dart:async';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/app/startup_splash_overlay.dart';
import 'package:ytm_lyrics_ios/app/ui_motion.dart';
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
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/artwork_image_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';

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

class _FadingOutSplashController extends StartupSplashController {
  @override
  StartupSplashPhase build() {
    super.build();
    return StartupSplashPhase.fadingOut;
  }
}

/// Persists [mode] so the asynchronous preference load keeps the initial theme,
/// as it does in the real app where both come from the same stored value.
void _persistThemeMode(AppThemeModeOption mode) {
  SharedPreferences.setMockInitialValues({
    AppThemeModeNotifier.prefKey: mode.storageKey,
  });
}

ui.Image? _sharedTestImage;

class _CompletableArtworkImageProvider
    extends ImageProvider<_CompletableArtworkImageProvider> {
  const _CompletableArtworkImageProvider(this.url, this.completer);

  final String url;
  final Completer<void> completer;

  @override
  Future<_CompletableArtworkImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_CompletableArtworkImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _CompletableArtworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      completer.future.then((_) => ImageInfo(image: _sharedTestImage!.clone())),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _CompletableArtworkImageProvider && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

class _TestArtworkController {
  final Map<String, Completer<void>> _completers = <String, Completer<void>>{};

  Completer<void> completerFor(String url) =>
      _completers.putIfAbsent(url, Completer<void>.new);

  void complete(String url) {
    final c = completerFor(url);
    if (!c.isCompleted) c.complete();
  }

  void fail(String url) {
    final c = completerFor(url);
    if (!c.isCompleted) c.completeError(Exception('image load failed: $url'));
  }

  ImageProvider providerFor(String resolvedUrl) =>
      _CompletableArtworkImageProvider(resolvedUrl, completerFor(resolvedUrl));
}

void main() {
  setUpAll(() async {
    _sharedTestImage = await createTestImage(width: 4, height: 4);
  });

  tearDownAll(() {
    _sharedTestImage?.dispose();
    _sharedTestImage = null;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    UpdateCheckHost.resetCheckedForTest();
    UpdateCheckHost.enableCheckForTest(enabled: false);
    debugArtworkImageProviderBuilder = null;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    debugArtworkImageProviderBuilder = null;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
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
      'light theme settles on light scaffoldBg and dark mono disc icon uses white-inner asset',
      (tester) async {
        _persistThemeMode(AppThemeModeOption.light);
        final homeCompleter1 = Completer<List<YtmShelf>>();
        await tester.pumpWidget(
          _buildTestApp(
            client: _ControlledYtmClient(homeCompleter: homeCompleter1),
            initialThemeMode: AppThemeModeOption.light,
          ),
        );
        await tester.pump();
        await tester.pump(StartupSplashOverlay.fadeInDuration);

        final lightBg = tester.widget<ColoredBox>(
          find.byKey(const Key('startup_splash_background')),
        );
        expect(lightBg.color, const Color(0xFFF5F6FA));

        // Unmount cleanly without timer leak, then verify dark mono icon.
        _persistThemeMode(AppThemeModeOption.dark);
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

  group('StartupSplashOverlay intro: theme, single fade, reduced motion', () {
    const darkBg = Color(0xFF030306);
    const lightBg = Color(0xFFF5F6FA);
    const monoIcon = AppIconVariant(
      style: AppIconStyle.ytm,
      color: AppIconColor.mono,
    );
    final overlay = find.byKey(const Key('startup_splash_overlay'));

    setUp(() => _persistThemeMode(AppThemeModeOption.light));

    Color background(WidgetTester tester) => tester
        .widget<ColoredBox>(find.byKey(const Key('startup_splash_background')))
        .color;
    double iconOpacity(WidgetTester tester) => tester
        .widget<FadeTransition>(
          find.byKey(const Key('startup_splash_icon_fade')),
        )
        .opacity
        .value;
    double overlayOpacity(WidgetTester tester) => tester
        .widget<FadeTransition>(
          find
              .descendant(of: overlay, matching: find.byType(FadeTransition))
              .first,
        )
        .opacity
        .value;

    Widget withReducedMotion(Widget child, {required bool enabled}) =>
        MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 800),
            disableAnimations: enabled,
          ),
          child: child,
        );

    for (final (name, mode, osBrightness, isDark) in const [
      ('light', AppThemeModeOption.light, Brightness.dark, false),
      ('dark', AppThemeModeOption.dark, Brightness.light, true),
      (
        'system on OS light',
        AppThemeModeOption.system,
        Brightness.light,
        false,
      ),
      ('system on OS dark', AppThemeModeOption.system, Brightness.dark, true),
    ]) {
      testWidgets(
        '$name theme settles on its own background, icon asset and status bar',
        (tester) async {
          _persistThemeMode(mode);
          tester.platformDispatcher.platformBrightnessTestValue = osBrightness;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );

          for (final icon in const [AppIconVariant.defaultVariant, monoIcon]) {
            final homeCompleter = Completer<List<YtmShelf>>();
            await tester.pumpWidget(
              _buildTestApp(
                client: _ControlledYtmClient(homeCompleter: homeCompleter),
                initialThemeMode: mode,
                initialIcon: icon,
              ),
            );
            // The first frame always continues from the native launch color.
            expect(background(tester), darkBg);

            await tester.pump(StartupSplashOverlay.fadeInDuration);
            await tester.pump();

            expect(background(tester), isDark ? darkBg : lightBg);
            final iconFinder = find.byKey(const Key('startup_splash_icon'));
            expect(tester.element(iconFinder).kotoneTheme.isDark, isDark);
            final image = tester.widget<Image>(
              find.descendant(of: iconFinder, matching: find.byType(Image)),
            );
            expect(
              (image.image as AssetImage).assetName,
              icon.resolveInAppAssetPath(isDark: isDark),
            );
            expect(
              SystemChrome.latestStyle?.statusBarIconBrightness,
              isDark ? Brightness.light : Brightness.dark,
            );

            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
          }
        },
      );
    }

    testWidgets('fades in once, holds while loading, then fades out once', (
      tester,
    ) async {
      final homeCompleter = Completer<List<YtmShelf>>();
      await tester.pumpWidget(
        _buildTestApp(
          client: _ControlledYtmClient(homeCompleter: homeCompleter),
          initialThemeMode: AppThemeModeOption.light,
        ),
      );
      expect(iconOpacity(tester), 0.0);
      expect(background(tester), darkBg);
      expect(overlayOpacity(tester), 1.0);

      var previous = 0.0;
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(iconOpacity(tester), greaterThan(previous));
        expect(
          background(tester),
          Color.lerp(darkBg, lightBg, iconOpacity(tester)),
        );
        previous = iconOpacity(tester);
      }
      expect(previous, lessThan(1.0));
      await tester.pump(const Duration(milliseconds: 40));

      for (var i = 0; i < 20; i++) {
        expect(iconOpacity(tester), 1.0);
        expect(background(tester), lightBg);
        expect(overlayOpacity(tester), 1.0);
        await tester.pump(const Duration(milliseconds: 130));
      }

      homeCompleter.complete(_ControlledYtmClient.sampleHomeShelves);
      await tester.pump();
      await tester.pump();
      previous = overlayOpacity(tester);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(overlayOpacity(tester), lessThan(previous));
        expect(iconOpacity(tester), 1.0);
        previous = overlayOpacity(tester);
      }
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(overlay, findsNothing);
      expect(
        SystemChrome.latestStyle?.statusBarIconBrightness,
        Brightness.dark,
      );
    });

    testWidgets('dismissal during the fade-in freezes it and is not delayed', (
      tester,
    ) async {
      Widget app(bool reduceMotion) => withReducedMotion(
        _buildTestApp(
          client: _ControlledYtmClient(
            homeCompleter: Completer<List<YtmShelf>>(),
          ),
          initialThemeMode: AppThemeModeOption.light,
        ),
        enabled: reduceMotion,
      );
      await tester.pumpWidget(app(false));
      await tester.pump(const Duration(milliseconds: 40));

      ProviderScope.containerOf(tester.element(overlay))
          .read(startupSplashControllerProvider.notifier)
          .beginDismiss();
      await tester.pump();
      final frozenOpacity = iconOpacity(tester);
      final frozenBackground = background(tester);
      expect(frozenOpacity, inExclusiveRange(0.0, 1.0));

      await tester.pump(const Duration(milliseconds: 120));
      expect(overlayOpacity(tester), lessThan(1.0));
      expect(iconOpacity(tester), frozenOpacity);
      expect(background(tester), frozenBackground);

      // Turning on reduced motion now must not make the icon jump.
      await tester.pumpWidget(app(true));
      expect(iconOpacity(tester), frozenOpacity);
      expect(background(tester), frozenBackground);

      await tester.pump(const Duration(milliseconds: 130));
      await tester.pump();
      expect(overlay, findsNothing);
    });

    testWidgets('already dismissing on the first frame shows the final look', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            startupSplashControllerProvider.overrideWith(
              _FadingOutSplashController.new,
            ),
          ],
          child: MaterialApp(
            theme: buildYtmLightTheme(),
            home: const Stack(children: [StartupSplashOverlay()]),
          ),
        ),
      );
      expect(iconOpacity(tester), 1.0);
      expect(background(tester), lightBg);

      await tester.pump(const Duration(milliseconds: 120));
      expect(iconOpacity(tester), 1.0);
      expect(overlayOpacity(tester), lessThan(1.0));
      await tester.pump(const Duration(milliseconds: 130));
      await tester.pump();
      expect(overlay, findsNothing);
    });

    testWidgets('reduced motion skips the fade-in, also when enabled midway', (
      tester,
    ) async {
      Widget app(bool reduceMotion) => withReducedMotion(
        _buildTestApp(
          client: _ControlledYtmClient(
            homeCompleter: Completer<List<YtmShelf>>(),
          ),
          initialThemeMode: AppThemeModeOption.light,
        ),
        enabled: reduceMotion,
      );

      await tester.pumpWidget(app(true));
      expect(iconOpacity(tester), 1.0);
      expect(background(tester), lightBg);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.pumpWidget(app(false));
      await tester.pump(const Duration(milliseconds: 40));
      expect(iconOpacity(tester), lessThan(1.0));
      await tester.pumpWidget(app(true));
      expect(iconOpacity(tester), 1.0);
      expect(background(tester), lightBg);
    });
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

        // Resolve home shelves -> enters fadingOut on post-frame check (0 thumbnails).
        homeCompleter.complete(_ControlledYtmClient.sampleHomeShelves);
        await tester.pump();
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
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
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
        await tester.pump();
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
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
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
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump();

          expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
          expect(checker.checkCalls, 1);
          expect(find.byType(AlertDialog), findsOneWidget);
        },
      );
    },
  );

  group('StartupSplashOverlay #244: first-view thumbnail wait', () {
    List<YtmTrack> tracksWithArtwork(
      int count, {
      String prefix = 'https://example.test/thumb',
    }) {
      return [
        for (var i = 0; i < count; i++)
          YtmTrack(
            videoId: 'thumb_track_${prefix}_$i',
            title: 'Track $i',
            artist: 'Artist $i',
            artworkUrl: '$prefix/$i.jpg',
            durationSeconds: 180,
          ),
      ];
    }

    Widget buildThumbnailHarness({
      required List<String> visibleUrls,
      List<String> offscreenUrls = const [],
      required bool dataReady,
      Duration? switchSettleOverride,
      Duration? thumbnailTimeoutOverride,
      Duration? overallTimeoutOverride,
    }) {
      return ProviderScope(
        overrides: [
          startupSplashEnabledProvider.overrideWithValue(true),
          startupTabReadyProvider.overrideWithValue(dataReady),
          if (switchSettleOverride != null)
            startupSplashSwitchSettleProvider.overrideWithValue(
              switchSettleOverride,
            ),
          if (thumbnailTimeoutOverride != null)
            startupSplashThumbnailTimeoutProvider.overrideWithValue(
              thumbnailTimeoutOverride,
            ),
          if (overallTimeoutOverride != null)
            startupSplashTimeoutProvider.overrideWithValue(
              overallTimeoutOverride,
            ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final tracker = ref.watch(startupSplashThumbnailTrackerProvider);
            return MaterialApp(
              theme: buildYtmDarkTheme(),
              home: Stack(
                children: [
                  StartupSplashThumbnailScope(
                    tracker: tracker,
                    child: Scaffold(
                      body: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final url in visibleUrls)
                                  YtmArtwork(artworkUrl: url, size: 60),
                              ],
                            ),
                            if (offscreenUrls.isNotEmpty) ...[
                              const SizedBox(height: 2000),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final url in offscreenUrls)
                                    YtmArtwork(artworkUrl: url, size: 60),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const StartupSplashOverlay(),
                ],
              ),
            );
          },
        ),
      );
    }

    testWidgets(
      'A1: 10 visible thumbnails stay active at 7/10 (70%) and dismiss at 8/10 (80%)',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        final urls = [
          for (var i = 0; i < 10; i++) 'https://example.test/a1_10/$i.jpg',
        ];

        await tester.pumpWidget(
          buildThumbnailHarness(visibleUrls: urls, dataReady: true),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        // Settle 7 of 10 (70% < 80%) and advance past settle (230ms) + fade (240ms).
        for (var i = 0; i < 7; i++) {
          artworks.complete(urls[i]);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();

        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Settle 8th (80%) -> immediately begins fade-out and unmounts after 240ms.
        artworks.complete(urls[7]);
        await tester.pump();
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );

        await tester.pump(); // First tick of the fade-out.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A1: 15 visible thumbnails cap tracking at 12 (holds at 9/12, dismisses at 10/12)',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        final urls = [
          for (var i = 0; i < 15; i++) 'https://example.test/a1_15/$i.jpg',
        ];

        await tester.pumpWidget(
          buildThumbnailHarness(visibleUrls: urls, dataReady: true),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        // 9 of first 12 settled -> still active.
        for (var i = 0; i < 9; i++) {
          artworks.complete(urls[i]);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );

        // 10th of first 12 settled (ceil(12 * 0.8) = 10) -> dismisses.
        artworks.complete(urls[9]);
        await tester.pump();
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );

        await tester.pump(); // First tick of the fade-out.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A1: off-screen thumbnails are ignored when calculating first-view 80%',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        final visibleUrls = [
          for (var i = 0; i < 5; i++) 'https://example.test/vis/$i.jpg',
        ];
        final offscreenUrls = [
          for (var i = 0; i < 10; i++) 'https://example.test/off/$i.jpg',
        ];

        await tester.pumpWidget(
          buildThumbnailHarness(
            visibleUrls: visibleUrls,
            offscreenUrls: offscreenUrls,
            dataReady: true,
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        // 4 of 5 visible thumbnails settle while all 10 off-screen stay pending.
        for (var i = 0; i < 4; i++) {
          artworks.complete(visibleUrls[i]);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A1: pre-data pinned/recent settled thumbnails do not dismiss before post-data grid thumbnails load',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;

        // Pre-populate 10 recent tracks with artwork that resolves immediately.
        final recentTracks = tracksWithArtwork(
          10,
          prefix: 'https://example.test/recent',
        );
        for (final track in recentTracks) {
          artworks.complete(track.artworkUrl!);
        }

        // Post-data home grid has 9 fresh tracks with pending artwork.
        final gridTracks = tracksWithArtwork(
          9,
          prefix: 'https://example.test/grid',
        );
        final homeCompleter = Completer<List<YtmShelf>>();
        final client = _ControlledYtmClient(homeCompleter: homeCompleter);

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
            ],
            child: const YtmLyricsApp(),
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        // Seed recent tracks into PlayerController so _buildLoadingBody renders them.
        container.read(playerControllerProvider.notifier).state = container
            .read(playerControllerProvider)
            .copyWith(recentTracks: recentTracks);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Now resolve home shelves with the 9 pending grid tracks.
        homeCompleter.complete([
          YtmShelf(title: 'Listen Again', items: gridTracks),
        ]);
        await tester.pump();
        // Advance past SmoothContentSwitcher (220ms) + switch settle (230ms) + fade (240ms).
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();

        // Splash MUST still be active because the 9 grid thumbnails are pending.
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );
        expect(find.byKey(const Key('startup_splash_overlay')), findsOneWidget);

        // Now complete all 9 grid thumbnails -> splash dismisses cleanly.
        for (final track in gridTracks) {
          artworks.complete(track.artworkUrl!);
        }
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A2: stalled thumbnails force-dismiss 3 seconds after data readiness',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        final gridTracks = tracksWithArtwork(
          9,
          prefix: 'https://example.test/stalled',
        );
        final homeCompleter = Completer<List<YtmShelf>>();
        final client = _ControlledYtmClient(homeCompleter: homeCompleter);

        await tester.pumpWidget(_buildTestApp(client: client));
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        // Data resolves at t = 1.0s.
        await tester.pump(const Duration(seconds: 1));
        homeCompleter.complete([
          YtmShelf(title: 'Listen Again', items: gridTracks),
        ]);
        await tester.pump();
        await tester.pump();

        // Still active 2.9s after data readiness (t = 3.9s).
        await tester.pump(const Duration(milliseconds: 2900));
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );

        // At 3.0s after data readiness (t = 4.0s), thumbnail timeout fires.
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A2: slow data (8.5s) + stalled thumbnails still honors overall 10-second cap',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        final gridTracks = tracksWithArtwork(
          9,
          prefix: 'https://example.test/cap10',
        );
        final homeCompleter = Completer<List<YtmShelf>>();
        final client = _ControlledYtmClient(homeCompleter: homeCompleter);

        await tester.pumpWidget(_buildTestApp(client: client));
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        // Data arrives late at t = 8.5s.
        await tester.pump(const Duration(milliseconds: 8500));
        homeCompleter.complete([
          YtmShelf(title: 'Listen Again', items: gridTracks),
        ]);
        await tester.pump();
        await tester.pump();

        // Still active at t = 9.9s (1.4s after data).
        await tester.pump(const Duration(milliseconds: 1400));
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );

        // Overall 10.0s cap fires at t = 10.0s (does not extend to 11.5s).
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A4: failed thumbnail loads count as settled so broken URLs do not stall splash',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        final urls = [
          for (var i = 0; i < 10; i++) 'https://example.test/broken/$i.jpg',
        ];

        await tester.pumpWidget(
          buildThumbnailHarness(visibleUrls: urls, dataReady: true),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        // Fail 8 of 10 thumbnails -> counts as settled -> dismisses.
        for (var i = 0; i < 8; i++) {
          artworks.fail(urls[i]);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A4: URL change resets _reportedSplashSettled and ProviderScope dispose before post-frame throws no exception',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        const firstUrl = 'https://example.test/swap/first.jpg';
        const secondUrl = 'https://example.test/swap/second.jpg';

        final urlNotifier = ValueNotifier<String>(firstUrl);
        addTearDown(urlNotifier.dispose);

        final tracker = StartupSplashThumbnailTracker(initiallyTracking: true);
        addTearDown(tracker.stopTracking);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildYtmDarkTheme(),
            home: StartupSplashThumbnailScope(
              tracker: tracker,
              child: Scaffold(
                body: ValueListenableBuilder<String>(
                  valueListenable: urlNotifier,
                  builder: (_, url, _) => YtmArtwork(artworkUrl: url, size: 60),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // First URL completes -> threshold met (1/1).
        artworks.complete(firstUrl);
        await tester.pump();
        await tester.pump();
        expect(tracker.isThresholdMet, isTrue);

        // Swap to a new pending URL -> _reportedSplashSettled resets, so threshold is false.
        urlNotifier.value = secondUrl;
        await tester.pump();
        expect(tracker.isThresholdMet, isFalse);

        // Second URL completes -> threshold met again.
        artworks.complete(secondUrl);
        await tester.pump();
        await tester.pump();
        expect(tracker.isThresholdMet, isTrue);

        // Dispose ProviderScope right after dataReady/markSettled before post-frame runs.
        final readyNotifier = ValueNotifier<bool>(false);
        addTearDown(readyNotifier.dispose);
        final urls = ['https://example.test/dispose/0.jpg'];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              startupSplashEnabledProvider.overrideWithValue(true),
              startupTabReadyProvider.overrideWith((ref) {
                void listener() => ref.invalidateSelf();
                readyNotifier.addListener(listener);
                ref.onDispose(() => readyNotifier.removeListener(listener));
                return readyNotifier.value;
              }),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                final t = ref.watch(startupSplashThumbnailTrackerProvider);
                return MaterialApp(
                  theme: buildYtmDarkTheme(),
                  home: Stack(
                    children: [
                      StartupSplashThumbnailScope(
                        tracker: t,
                        child: Scaffold(
                          body: YtmArtwork(artworkUrl: urls[0], size: 60),
                        ),
                      ),
                      const StartupSplashOverlay(),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pump();

        // Trigger _onDataReady() (queues post-frame callback) and unmount before that frame runs.
        readyNotifier.value = true;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A1: switch-settle wait holds splash while outgoing settled thumbnails overlap incoming pending grid',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;

        final oldUrls = [
          for (var i = 0; i < 10; i++) 'https://example.test/old_settle/$i.jpg',
        ];
        final newUrls = [
          for (var i = 0; i < 9; i++) 'https://example.test/new_settle/$i.jpg',
        ];
        for (final url in oldUrls) {
          artworks.complete(url);
        }

        final readyNotifier = ValueNotifier<bool>(false);
        addTearDown(readyNotifier.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              startupSplashEnabledProvider.overrideWithValue(true),
              startupTabReadyProvider.overrideWith((ref) {
                void listener() => ref.invalidateSelf();
                readyNotifier.addListener(listener);
                ref.onDispose(() => readyNotifier.removeListener(listener));
                return readyNotifier.value;
              }),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                final tracker = ref.watch(
                  startupSplashThumbnailTrackerProvider,
                );
                return MaterialApp(
                  theme: buildYtmDarkTheme(),
                  home: Stack(
                    children: [
                      StartupSplashThumbnailScope(
                        tracker: tracker,
                        child: Scaffold(
                          body: ValueListenableBuilder<bool>(
                            valueListenable: readyNotifier,
                            builder: (_, ready, _) => SmoothContentSwitcher(
                              child: ready
                                  ? Wrap(
                                      key: const ValueKey('incoming_grid'),
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final url in newUrls)
                                          YtmArtwork(artworkUrl: url, size: 60),
                                      ],
                                    )
                                  : Wrap(
                                      key: const ValueKey('outgoing_loading'),
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final url in oldUrls)
                                          YtmArtwork(artworkUrl: url, size: 60),
                                      ],
                                    ),
                            ),
                          ),
                        ),
                      ),
                      const StartupSplashOverlay(),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        final tracker = container.read(startupSplashThumbnailTrackerProvider);
        await tester.pump();
        await tester.pump();
        // Pre-data outgoing thumbnails are 100% settled.
        expect(tracker.isThresholdMet, isTrue);

        // Data becomes ready: SmoothContentSwitcher keeps outgoing (10 settled)
        // mounted for 220ms alongside incoming (9 pending), so frame 0 has 10/12 >= 80%.
        readyNotifier.value = true;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Must remain active during the 280ms switch-settle grace window.
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );

        // Advance past SmoothContentSwitcher (220ms) + switch-settle (280ms):
        // outgoing thumbnails are unmounted and only 9 pending incoming remain.
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );

        // Once 8 of 9 incoming thumbnails settle (ceil(9 * 0.8) = 8), splash dismisses.
        for (var i = 0; i < 8; i++) {
          artworks.complete(newUrls[i]);
        }
        await tester.pump();
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A4: queued post-frame callbacks on disposed container and stopped tracker are safely ignored',
      (tester) async {
        // 1. Controller _onFirstPostFrameAfterDataReady ref.mounted guard:
        //    queue post-frame via _onDataReady() and dispose container before pump.
        final readyNotifier = ValueNotifier<bool>(false);
        addTearDown(readyNotifier.dispose);
        final container = ProviderContainer(
          overrides: [
            startupSplashEnabledProvider.overrideWithValue(true),
            startupTabReadyProvider.overrideWith((ref) {
              void listener() => ref.invalidateSelf();
              readyNotifier.addListener(listener);
              ref.onDispose(() => readyNotifier.removeListener(listener));
              return readyNotifier.value;
            }),
          ],
        );
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );

        // Synchronously triggers ref.listen -> _onDataReady() -> addPostFrameCallback.
        readyNotifier.value = true;
        container.read(startupTabReadyProvider);
        // Dispose BEFORE the scheduled post-frame callback executes.
        container.dispose();
        await tester.pump();
        expect(tester.takeException(), isNull);

        // 2. Tracker _scheduleNotify _isTracking guard:
        //    queue post-frame via markSettled() and stopTracking() before pump.
        final tracker = StartupSplashThumbnailTracker(initiallyTracking: true);
        var notifyCalls = 0;
        tracker.attachListener(() => notifyCalls++);
        BuildContext? capturedContext;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                capturedContext = context;
                return const SizedBox(width: 40, height: 40);
              },
            ),
          ),
        );
        final handle = tracker.register(
          url: 'https://example.test/stop_before_frame.jpg',
          contextGetter: () => capturedContext!,
        );
        expect(handle, isNotNull);

        // Synchronously queues addPostFrameCallback; stop before the frame runs.
        tracker.markSettled(handle!);
        tracker.stopTracking();
        await tester.pump();
        expect(notifyCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A1: duplicate visible URLs deduplicate before applying 80% threshold',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        const sharedUrl = 'https://example.test/dedup/shared.jpg';
        const pendingUrl = 'https://example.test/dedup/pending.jpg';

        // 4 widgets share sharedUrl and 1 widget has pendingUrl.
        // Without deduplication, settling sharedUrl would be 4/5 (80%) and dismiss.
        // With deduplication, unique URLs are 2 -> 1/2 (50% < 80%) -> must hold.
        await tester.pumpWidget(
          buildThumbnailHarness(
            visibleUrls: const [
              sharedUrl,
              sharedUrl,
              sharedUrl,
              sharedUrl,
              pendingUrl,
            ],
            dataReady: true,
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        artworks.complete(sharedUrl);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.active,
        );

        artworks.complete(pendingUrl);
        await tester.pump();
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );

        await tester.pump(); // First tick of the fade-out.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A1: 12-URL cap prioritizes visually top-to-bottom left-to-right thumbnails regardless of registration order',
      (tester) async {
        final artworks = _TestArtworkController();
        debugArtworkImageProviderBuilder = artworks.providerFor;
        final bottomPendingUrls = [
          for (var i = 0; i < 4; i++)
            'https://example.test/order/bottom_$i.jpg',
        ];
        final topSettledUrls = [
          for (var i = 0; i < 10; i++) 'https://example.test/order/top_$i.jpg',
        ];

        // Mount bottom widgets FIRST in tree order and top widgets AFTER them.
        // Without visual sorting, slots 0..11 would include all 4 bottom pending URLs
        // + only 8 top URLs (8/12 = 66% < 80%) and fail to dismiss.
        // With visual sorting, the 10 top URLs occupy slots 0..9 -> 10/12 (83%) -> dismisses.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              startupSplashEnabledProvider.overrideWithValue(true),
              startupTabReadyProvider.overrideWithValue(true),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                final tracker = ref.watch(
                  startupSplashThumbnailTrackerProvider,
                );
                return MaterialApp(
                  theme: buildYtmDarkTheme(),
                  home: Stack(
                    children: [
                      StartupSplashThumbnailScope(
                        tracker: tracker,
                        child: Scaffold(
                          body: Stack(
                            children: [
                              for (var i = 0; i < bottomPendingUrls.length; i++)
                                Positioned(
                                  top: 320,
                                  left: i * 70.0,
                                  child: YtmArtwork(
                                    artworkUrl: bottomPendingUrls[i],
                                    size: 60,
                                  ),
                                ),
                              for (var i = 0; i < topSettledUrls.length; i++)
                                Positioned(
                                  top: (i ~/ 5) * 70.0,
                                  left: (i % 5) * 70.0,
                                  child: YtmArtwork(
                                    artworkUrl: topSettledUrls[i],
                                    size: 60,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const StartupSplashOverlay(),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        await tester.pump();

        for (final url in topSettledUrls) {
          artworks.complete(url);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);
      },
    );

    testWidgets(
      'A3/A5: bundled assets/ artwork is excluded from tracking, disabled splash never registers, and dismissal stops tracking',
      (tester) async {
        // 1. Bundled assets/ artwork is skipped -> 0 tracked thumbnails -> immediate dismiss (no 280ms settle wait).
        await tester.pumpWidget(
          buildThumbnailHarness(
            visibleUrls: const [
              'assets/downloads/recently_played.png',
              'assets/downloads/download_mix.png',
            ],
            dataReady: true,
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('startup_splash_overlay'))),
        );
        final tracker = container.read(startupSplashThumbnailTrackerProvider);
        expect(tracker.hasVisibleThumbnails, isFalse);

        // First post-frame check sees 0 visible tracked thumbnails and begins fade-out immediately.
        await tester.pump();
        expect(
          container.read(startupSplashControllerProvider),
          StartupSplashPhase.fadingOut,
        );
        // stopTracking() ran on beginDismiss() -> isTracking is false and further register returns null.
        expect(tracker.isTracking, isFalse);
        expect(
          tracker.register(
            url: 'https://example.test/after_dismiss.jpg',
            contextGetter: () =>
                tester.element(find.byKey(const Key('startup_splash_overlay'))),
          ),
          isNull,
        );

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.byKey(const Key('startup_splash_overlay')), findsNothing);

        // 2. When splash is disabled, tracker starts inactive and never registers handles.
        final disabledContainer = ProviderContainer(
          overrides: [startupSplashEnabledProvider.overrideWithValue(false)],
        );
        addTearDown(disabledContainer.dispose);
        final disabledTracker = disabledContainer.read(
          startupSplashThumbnailTrackerProvider,
        );
        expect(disabledTracker.isTracking, isFalse);
        BuildContext? ctx;
        await tester.pumpWidget(
          MaterialApp(
            home: StartupSplashThumbnailScope(
              tracker: disabledTracker,
              child: Builder(
                builder: (context) {
                  ctx = context;
                  return const YtmArtwork(
                    artworkUrl: 'https://example.test/disabled.jpg',
                    size: 60,
                  );
                },
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          disabledTracker.register(
            url: 'https://example.test/disabled_direct.jpg',
            contextGetter: () => ctx!,
          ),
          isNull,
        );
        expect(disabledTracker.hasVisibleThumbnails, isFalse);
      },
    );
  });
}
