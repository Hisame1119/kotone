import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/app_layout.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/screens/station_screen.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_discovery.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_providers.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/screens/tv_login_sender_sheet.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_focus_theme.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_focusable.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_nav_rail.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_qr_code.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_unison_attribution_bar.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_update_dialog.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _tvStation1 = YtmTrack(
  videoId: 'tv_st_1',
  title: 'Midnight Jazz Station',
  artist: 'Kotone FM',
  liveKind: YtmLiveKind.station,
);
const _tvStation2 = YtmTrack(
  videoId: 'tv_st_2',
  title: 'City Pop Radio',
  artist: 'Tokyo Wave',
  liveKind: YtmLiveKind.station,
);
const _tvStation3 = YtmTrack(
  videoId: 'tv_st_3',
  title: 'Ambient Chill FM',
  artist: 'Night Sky',
  liveKind: YtmLiveKind.station,
);
const _tvSong = YtmTrack(
  videoId: 'tv_song_unison',
  title: 'Starlight Melody',
  artist: 'Luna',
  durationSeconds: 210,
);

class _FakeTvApi implements YtmApiClient, YtmLiveStreamApi {
  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://live.invalid/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 0,
      isHls: true,
      isLive: true,
    );
  }

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://song.invalid/$videoId',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: 210,
      expiresAt: DateTime.now().add(const Duration(hours: 6)),
    );
  }

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async => const [
    YtmShelf(title: 'Quick picks', items: [_tvSong]),
  ];

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async =>
      const [
        YtmShelf(title: 'Explore', items: [_tvSong]),
      ];

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [_tvSong];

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
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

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
  }) async => true;

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _UnisonLyricsProvider implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    return const LyricsDocument(
      videoId: 'tv_song_unison',
      title: 'Starlight Melody',
      artist: 'Luna',
      source: LyricsProviderType.unison,
      syncLevel: LyricsSyncLevel.line,
      lines: [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 5000,
          spans: [],
          text: 'First synced lyric line',
        ),
        LyricsLine(
          index: 1,
          startMs: 5000,
          endMs: 10000,
          spans: [],
          text: 'Second synced lyric line',
        ),
      ],
      attribution: LyricsAttribution(
        providerName: 'Unison',
        providerUrl: 'https://unison.betterlyrics.org/song/tv_song_unison',
        submitterDisplayName:
            'VeryLongSubmitterHandleForWrappingVerification_1234567890',
        unisonLyricsId: 1,
      ),
    );
  }
}

class _EmptyScanner extends TvLoginDiscoveryScanner {
  const _EmptyScanner();

  @override
  Future<List<DiscoveredTvLoginDevice>> scan({
    Duration timeout = const Duration(seconds: 2),
    int targetPort = kTvLoginDiscoveryPort,
    List<dynamic>? targets,
  }) async => const [];
}

class _StaticAuthController extends AuthController {
  _StaticAuthController(this._initial);

  final YtmAuthState _initial;

  @override
  YtmAuthState build() => _initial;
}

class _StaticLocaleNotifier extends AppLocaleNotifier {
  _StaticLocaleNotifier(this._option);

  final AppLocaleOption _option;

  @override
  AppLocaleOption build() => _option;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppLayout.debugOverrideDisplayShortSide = 540.0;
    AppLayout.debugOverrideCanLockOrientation = true;
  });

  tearDown(() {
    AppLayout.debugOverrideDisplayShortSide = null;
    AppLayout.debugOverrideCanLockOrientation = null;
  });

  Future<ProviderContainer> pumpUnifiedTvApp(
    WidgetTester tester, {
    Size size = const Size(960, 540),
    AppLocaleOption localeOption = AppLocaleOption.en,
    double textScale = 1.0,
    YtmAuthState authState = const YtmAuthState(),
    MockAudioBackend? audioBackend,
    bool isTvMode = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;

    final container = ProviderContainer(
      overrides: [
        isTvModeProvider.overrideWithValue(isTvMode),
        onlineCheckerProvider.overrideWithValue(() async => true),
        ytmInnerTubeClientProvider.overrideWithValue(_FakeTvApi()),
        audioBackendProvider.overrideWithValue(
          audioBackend ?? MockAudioBackend(),
        ),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: [_UnisonLyricsProvider()]),
        ),
        stationCatalogProvider.overrideWith(
          (ref) => const [_tvStation1, _tvStation2, _tvStation3],
        ),
        authControllerProvider.overrideWith(
          () => _StaticAuthController(authState),
        ),
        appLocaleProvider.overrideWith(
          () => _StaticLocaleNotifier(localeOption),
        ),
        packageInfoProvider.overrideWith(
          (ref) async => PackageInfo(
            appName: 'Kotone',
            packageName: 'io.github.hisame1119.ytm_lyrics',
            version: '0.2.2',
            buildNumber: '400',
          ),
        ),
      ],
    );
    // Register container disposal BEFORE view reset (addTearDown runs LIFO) so
    // didChangeMetrics fires while the container is still alive.
    addTearDown(container.dispose);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const YtmLyricsApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));
    return container;
  }

  group('Unified Google TV Android UI shell (A1-A6)', () {
    testWidgets(
      'launches unified MaterialApp.router on /station in wide layout at 960x540 with collapsible rail and NavigationMode.directional',
      (tester) async {
        final container = await pumpUnifiedTvApp(
          tester,
          size: const Size(960, 540),
          localeOption: AppLocaleOption.ja,
        );
        // Even if saved landscapeLayout is false, TV stays wide (A2).
        container
            .read(lyricsSettingsProvider.notifier)
            .setLandscapeLayout(false);
        await tester.pump(const Duration(milliseconds: 80));

        expect(find.byKey(const Key('tv_unified_app_shell')), findsOneWidget);
        expect(find.byType(StationScreen), findsOneWidget);
        expect(find.byKey(const Key('tv_nav_rail')), findsOneWidget);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'tv_rail_station',
        );

        // Rail starts expanded (24 overscan + 216 = 240dp) with >= 44pt targets.
        final expandedBox = tester.getRect(
          find.byKey(const Key('tv_nav_rail')),
        );
        expect(
          expandedBox.width,
          closeTo(kTvOverscanHorizontal + kTvExpandedRailWidth, 1.0),
        );
        for (final element in find.byType(TvFocusable).evaluate()) {
          final box = element.renderObject! as RenderBox;
          expect(box.size.width, greaterThanOrEqualTo(kMinTapTarget));
          expect(box.size.height, greaterThanOrEqualTo(kMinTapTarget));
        }

        // TvInputHost sets NavigationMode.directional and overscan padding.
        final mq = MediaQuery.of(
          tester.element(find.byKey(const Key('tv_nav_rail'))),
        );
        expect(mq.navigationMode, NavigationMode.directional);
        expect(mq.padding.left, greaterThanOrEqualTo(kTvOverscanHorizontal));
        expect(mq.padding.top, greaterThanOrEqualTo(kTvOverscanVertical));

        // D-pad Right moves into StationScreen content and collapses rail to 64 + 24 = 88dp.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(container.read(tvNavRailExpandedProvider), isFalse);
        final collapsedBox = tester.getRect(
          find.byKey(const Key('tv_nav_rail')),
        );
        expect(
          collapsedBox.width,
          closeTo(kTvOverscanHorizontal + kTvCollapsedRailWidth, 1.0),
        );

        // Escape from content re-expands and focuses the side rail.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(container.read(tvNavRailExpandedProvider), isTrue);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'tv_rail_station',
        );

        // Escape on side rail opens showAppConfirmDialog exit dialog with Cancel autofocused (L4).
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const Key('tv_exit_confirm_btn')), findsOneWidget);
        final confirmIconOrText = find.descendant(
          of: find.byKey(const Key('tv_exit_confirm_btn')),
          matching: find.byType(Text),
        );
        final confirmFocused = Focus.of(tester.element(confirmIconOrText.first))
            .hasFocus;
        expect(confirmFocused, isFalse);
        expect(FocusManager.instance.primaryFocus, isNotNull);

        // Select activates autofocused Cancel and dismisses exit dialog safely.
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const Key('tv_exit_confirm_btn')), findsNothing);
      },
    );

    testWidgets(
      'StationScreen fixed prev/next and play/pause/retry controls work via D-pad and Back closes wide comment sheet before expanding rail',
      (tester) async {
        final container = await pumpUnifiedTvApp(
          tester,
          size: const Size(960, 540),
        );

        // Collapse rail into StationScreen.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const Key('station_refresh_btn')), findsOneWidget);
        expect(find.byKey(const Key('station_prev_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('station_tv_play_pause_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('station_next_btn')), findsOneWidget);

        // Toggle pause and resume via TV play/pause button (H1).
        await tester.tap(find.byKey(const Key('station_tv_play_pause_btn')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(container.read(stationControllerProvider).isPlaying, isFalse);
        await tester.tap(find.byKey(const Key('station_tv_play_pause_btn')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(container.read(stationControllerProvider).isPlaying, isTrue);

        // Focus station_next_btn and press Select twice -> station index advances 0 -> 1 -> 2
        // without losing focus even though PageView changes pages.
        final nextBtn = tester.widget<IconButton>(
          find.byKey(const Key('station_next_btn')),
        );
        nextBtn.focusNode!.requestFocus();
        await tester.pump();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(container.read(stationControllerProvider).index, 1);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'station_next_btn',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(container.read(stationControllerProvider).index, 2);
        // At last station next is disabled, so focus transfers to prev instead of dropping.
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'station_prev_btn',
        );

        // Open wide comments modal bottom sheet (shell navigator modal).
        await tester.tap(find.byKey(const Key('station_chat_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          container.read(shellNavigatorKeyProvider).currentState?.canPop(),
          isTrue,
        );

        // Escape closes the shell modal first WITHOUT expanding the rail.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          container.read(shellNavigatorKeyProvider).currentState?.canPop(),
          isFalse,
        );
        expect(container.read(tvNavRailExpandedProvider), isFalse);
      },
    );

    testWidgets(
      'switches tabs via D-pad, matches mini player rect & scrim visibility, expands full player with ExcludeFocus, scrubs +/-10s, opens lyrics drawer with Unison bar, and restores focus on Back',
      (tester) async {
        final backend = MockAudioBackend();
        final container = await pumpUnifiedTvApp(
          tester,
          size: const Size(960, 540),
          audioBackend: backend,
        );

        // Start playing a song with Unison lyrics.
        await container
            .read(playerControllerProvider.notifier)
            .playTrack(_tvSong, queue: const [_tvSong]);
        await tester.pump(const Duration(milliseconds: 180));

        // Down on rail -> Home, Select -> switches to Home and collapses rail.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 80));
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_rail_home');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.byKey(const Key('home_tv_refresh_btn')), findsOneWidget);
        expect(container.read(tvNavRailExpandedProvider), isFalse);

        // Mini player sits at safeBottom (14) + floatingNavBottomMargin (10) = 24 from bottom
        // and matches computeMiniContainerRect horizontally.
        final miniRect = tester.getRect(
          find.byKey(const Key('mini_player_active')),
        );
        final expectedMini = PlayerArtworkLayout.computeMiniContainerRect(
          viewportSize: const Size(960, 540),
          safePadding: const EdgeInsets.symmetric(
            horizontal: kTvOverscanHorizontal,
            vertical: kTvOverscanVertical,
          ),
          isMainTabRoute: false,
          navCollapsed: false,
          startInset: kTvOverscanHorizontal + kTvCollapsedRailWidth,
          endInset: kTvOverscanHorizontal,
          textDirection: TextDirection.ltr,
        );
        expect(miniRect.left, closeTo(expectedMini.left, 1.5));
        expect(miniRect.width, closeTo(expectedMini.width, 1.5));
        expect(miniRect.bottom, closeTo(expectedMini.bottom, 1.5));

        // Let HomeScreen's shelf transition settle before traversing via arrowDown.
        await tester.pump(const Duration(milliseconds: 400));

        // Navigate down from main content boundary via real arrowDown key events
        // until focus lands on the mini player, then verify arrowUp restores content focus (L7).
        for (var i = 0; i < 12; i++) {
          if (container.read(tvMiniPlayerFocusNodeProvider).hasFocus) break;
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(container.read(tvMiniPlayerFocusNodeProvider).hasFocus, isTrue);

        // Verify TvFocusSurface draws a foreground 3dp accent border when focused.
        final miniSurfaceBox = tester.widget<DecoratedBox>(
          find
              .descendant(
                of: find.byKey(const Key('overlay_mini_player')),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is DecoratedBox &&
                      w.position == DecorationPosition.foreground &&
                      w.decoration is BoxDecoration &&
                      (w.decoration as BoxDecoration).border != null,
                ),
              )
              .first,
        );
        final fgDeco = miniSurfaceBox.decoration as BoxDecoration;
        expect(fgDeco.border, isNotNull);

        // ArrowUp from mini player returns focus cleanly to the remembered content
        // node, and arrowDown returns right back to the mini player.
        final rememberedNode = container.read(tvMiniPlayerReturnFocusProvider);
        expect(rememberedNode, isNotNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump(const Duration(milliseconds: 80));
        expect(container.read(tvMiniPlayerFocusNodeProvider).hasFocus, isFalse);
        expect(FocusManager.instance.primaryFocus, same(rememberedNode));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 80));
        expect(container.read(tvMiniPlayerFocusNodeProvider).hasFocus, isTrue);

        // Activate mini player with Select -> expands FullScreenPlayerScreen.
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
        expect(
          container.read(playerOverlayControllerProvider).isExpanded,
          isTrue,
        );

        // Background fills full 960x540 viewport (no overscan framing/letterbox).
        final fullPlayerRect = tester.getRect(
          find.byKey(const Key('overlay_full_player')),
        );
        expect(fullPlayerRect, const Rect.fromLTWH(0, 0, 960, 540));

        // Scrub bar supports D-pad Left/Right +/-10s seek including key repeat (L5).
        final scrubGestureFinder = find.descendant(
          of: find.byKey(const Key('player_capsule_scrub_bar')),
          matching: find.byType(GestureDetector),
        );
        expect(scrubGestureFinder, findsWidgets);
        Focus.of(tester.element(scrubGestureFinder.first)).requestFocus();
        await tester.pump();
        await tester.pump();
        final beforePos = container.read(playerPositionNotifierProvider).value;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          container.read(playerPositionNotifierProvider).value,
          greaterThanOrEqualTo(beforePos + 19000),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump(const Duration(milliseconds: 80));

        // Open lyrics drawer via Lyrics button -> TV 1.25x fontScale + always-visible Unison bar.
        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(LyricsView), findsOneWidget);
        expect(
          find.byKey(const Key('tv_unison_attribution_bar')),
          findsOneWidget,
        );
        final lyricsWidget = tester.widget<LyricsView>(find.byType(LyricsView));
        expect(lyricsWidget.fontScale, closeTo(1.25, 0.01));

        // Escape #1 closes lyrics drawer (player stays expanded).
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(
          container.read(playerOverlayControllerProvider).isExpanded,
          isTrue,
        );

        // Escape #2 collapses full-screen player back to Home.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(
          container.read(playerOverlayControllerProvider).isExpanded,
          isFalse,
        );

        // Escape #3 expands rail while playing -> bottom scrim opacity becomes 0.0.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(container.read(tvNavRailExpandedProvider), isTrue);
        final scrimOpacity = tester.widget<AnimatedOpacity>(
          find.descendant(
            of: find.byKey(const Key('overlay_mini_scrim')),
            matching: find.byType(AnimatedOpacity),
          ),
        );
        expect(scrimOpacity.opacity, 0.0);

        // Pressing Left at the start edge of Library content always focuses the active tab's rail item (L6).
        container.read(appRouterProvider).go('/library');
        await tester.pump(const Duration(milliseconds: 200));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 120));
        expect(container.read(tvNavRailExpandedProvider), isFalse);
        for (var i = 0; i < 6; i++) {
          if (container.read(tvNavRailExpandedProvider)) break;
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pump(const Duration(milliseconds: 120));
        }
        expect(container.read(tvNavRailExpandedProvider), isTrue);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'tv_rail_library',
        );
      },
    );

    testWidgets(
      'TV rail Now Playing respects playbackOwnerProvider (M4), Search TextField keeps mid-text cursor on Left (M1), and YtmTrackTile more button is D-pad reachable (M3)',
      (tester) async {
        final backend = MockAudioBackend();
        final container = await pumpUnifiedTvApp(
          tester,
          size: const Size(960, 540),
          audioBackend: backend,
        );

        // Load a song, then start station so station owns playback while a paused song exists.
        await container
            .read(playerControllerProvider.notifier)
            .playTrack(_tvSong, queue: const [_tvSong]);
        await tester.pump(const Duration(milliseconds: 150));
        await container
            .read(stationControllerProvider.notifier)
            .ensurePlayingCurrent();
        await tester.pump(const Duration(milliseconds: 150));
        expect(container.read(playbackOwnerProvider), PlaybackOwner.station);

        // Move to Home so both station and song mini-players are mounted, then open rail.
        container.read(appRouterProvider).go('/home');
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const Key('station_mini_player')), findsOneWidget);
        expect(find.byKey(const Key('mini_player_active')), findsOneWidget);

        // Activate Now Playing on rail -> navigates to /station instead of expanding song player.
        await tester.tap(find.byKey(const Key('tv_rail_now_playing')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          container.read(playerOverlayControllerProvider).isExpanded,
          isFalse,
        );
        expect(find.byType(StationScreen), findsOneWidget);

        // Verify SearchScreen TextField keeps focus on arrowLeft when cursor is mid-text (M1).
        container.read(appRouterProvider).go('/search');
        await tester.pump(const Duration(milliseconds: 200));
        final textField = tester.widget<TextField>(
          find.byType(TextField).first,
        );
        textField.focusNode!.requestFocus();
        await tester.pump();
        textField.controller!.value = const TextEditingValue(
          text: 'hello',
          selection: TextSelection.collapsed(offset: 3),
        );
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump(const Duration(milliseconds: 80));
        expect(textField.focusNode!.hasFocus, isTrue);
        expect(container.read(tvNavRailExpandedProvider), isFalse);

        // Verify YtmTrackTile sibling more button is reachable via arrowRight on TV (M3).
        await tester.pumpWidget(
          ProviderScope(
            overrides: [isTvModeProvider.overrideWithValue(true)],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const TvInputHost(
                child: Scaffold(body: YtmTrackTile(track: _tvSong)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tileTitleFinder = find.text(_tvSong.title);
        expect(tileTitleFinder, findsOneWidget);
        Focus.of(tester.element(tileTitleFinder)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 80));
        final moreBtnFinder = find.byKey(
          Key('ytm_track_more_btn_${_tvSong.videoId}'),
        );
        expect(moreBtnFinder, findsOneWidget);
        final moreIconFinder = find.descendant(
          of: moreBtnFinder,
          matching: find.byIcon(Icons.more_vert_rounded),
        );
        expect(Focus.of(tester.element(moreIconFinder)).hasFocus, isTrue);

        // Verify YtmTrackTile with an interactive trailingWidget (e.g. playlist add button)
        // is also reachable via arrowRight and activated via Select on TV (Round 2 M3).
        var addedCount = 0;
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('tv_track_tile_trailing_scope'),
            overrides: [isTvModeProvider.overrideWithValue(true)],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: TvInputHost(
                child: Scaffold(
                  body: YtmTrackTile(
                    track: _tvSong,
                    trailingWidget: IconButton(
                      key: const Key('test_trailing_add_btn'),
                      icon: const Icon(Icons.add_rounded),
                      onPressed: () => addedCount++,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final trailingTileTitle = find.text(_tvSong.title);
        Focus.of(tester.element(trailingTileTitle)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 80));
        final addIconFinder = find.descendant(
          of: find.byKey(const Key('test_trailing_add_btn')),
          matching: find.byIcon(Icons.add_rounded),
        );
        expect(Focus.of(tester.element(addIconFinder)).hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 80));
        expect(addedCount, 1);
      },
    );

    testWidgets(
      'SearchScreen TextField exits cleanly on arrowDown and RTL (ar) + 1.3x holds without overflow',
      (tester) async {
        final container = await pumpUnifiedTvApp(
          tester,
          size: const Size(960, 540),
          localeOption: AppLocaleOption.ar,
          textScale: 1.3,
        );
        expect(tester.takeException(), isNull);

        // Switch to Search tab via router.
        container.read(appRouterProvider).go('/search');
        await tester.pump(const Duration(milliseconds: 180));
        expect(find.byType(SearchScreen), findsOneWidget);

        // Focus search TextField and press arrowDown -> focus escapes out of TextField.
        final textField = tester.widget<TextField>(
          find.byType(TextField).first,
        );
        textField.focusNode!.requestFocus();
        await tester.pump();
        expect(textField.focusNode!.hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 100));
        expect(textField.focusNode!.hasFocus, isFalse);

        // Navigate to sub-route /history -> horizontal overscan SafeArea applied.
        container.read(appRouterProvider).push(LibraryHistoryScreen.routePath);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(find.byKey(const Key('library_history_list')), findsOneWidget);
        final historyRect = tester.getRect(
          find.byKey(const Key('library_history_list')),
        );
        expect(historyRect.left, greaterThanOrEqualTo(kTvOverscanHorizontal));
        expect(
          960.0 - historyRect.right,
          greaterThanOrEqualTo(kTvOverscanHorizontal),
        );

        // Escape pops sub-route back to main shell.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(find.byKey(const Key('library_history_list')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('TV Settings integration & non-regression (A2, A7)', () {
    final signedInState = YtmAuthState(
      credentials: YtmAuthCredentials(
        rawCookie: 'SAPISID=test_val; SID=sid_val',
        sapisid: 'test_val',
        savedAt: DateTime(2026, 12, 25),
        accountName: 'Test User',
      ),
    );

    testWidgets(
      'TV DisplaySettingsPage hides landscape toggle, TV AccountPage shows phone login only when signed out, and AboutSettingsPage shows TV update check',
      (tester) async {
        // Signed-out TV AccountPage shows only phone login button.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(true),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(const YtmAuthState()),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AccountPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('account_tv_phone_login_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('account_sign_in_tv_tile')), findsNothing);

        // Signed-in TV AccountPage hides phone login button (no duplicate entry).
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('tv_account_signed_in_scope'),
            overrides: [
              isTvModeProvider.overrideWithValue(true),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(signedInState),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AccountPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('account_tv_phone_login_btn')),
          findsNothing,
        );

        // TV DisplaySettingsPage hides landscape layout switch.
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('tv_display_settings_scope'),
            overrides: [isTvModeProvider.overrideWithValue(true)],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: DisplaySettingsPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_landscape_layout_switch')),
          findsNothing,
        );

        // TV GeneralSettingsPage hides startup tab selector (L2).
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('tv_general_settings_scope'),
            overrides: [isTvModeProvider.overrideWithValue(true)],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: GeneralSettingsPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_startup_tab_tile')),
          findsNothing,
        );

        // TV AboutSettingsPage shows TV update check tile.
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('tv_about_settings_scope'),
            overrides: [
              isTvModeProvider.overrideWithValue(true),
              packageInfoProvider.overrideWith(
                (ref) async => PackageInfo(
                  appName: 'Kotone',
                  packageName: 'io.github.hisame1119.ytm_lyrics',
                  version: '0.2.2',
                  buildNumber: '400',
                ),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AboutSettingsPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_tv_check_update_tile')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Mobile AccountPage shows Sign in to TV only when signed in and AboutSettingsPage hides TV update check',
      (tester) async {
        // Signed out -> hidden.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(const YtmAuthState()),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AccountPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('account_sign_in_tv_tile')), findsNothing);
        expect(
          find.byKey(const Key('account_tv_phone_login_btn')),
          findsNothing,
        );

        // Signed in -> shown on mobile.
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('account_signed_in_scope'),
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(signedInState),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AccountPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('account_sign_in_tv_tile')),
          findsOneWidget,
        );

        // Mobile AboutSettingsPage hides TV check update tile.
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('mobile_about_settings_scope'),
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              packageInfoProvider.overrideWith(
                (ref) async => PackageInfo(
                  appName: 'Kotone',
                  packageName: 'io.github.hisame1119.ytm_lyrics',
                  version: '0.2.2',
                  buildNumber: '400',
                ),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AboutSettingsPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_tv_check_update_tile')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'TvLoginSenderSheet hides UDP nearby scan when broadcast discovery is unsupported (iOS)',
      (tester) async {
        debugLanBroadcastDiscoveryOverride = false;
        addTearDown(() => debugLanBroadcastDiscoveryOverride = null);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(signedInState),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: TvLoginSenderSheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('TVs on this network'), findsNothing);
        expect(find.textContaining('Scan the QR code'), findsOneWidget);
        expect(
          find.byKey(const Key('tv_login_sender_address_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('tv_login_sender_pin_field')),
          findsOneWidget,
        );
      },
    );

    for (final cfg in [
      (
        name: '360pt narrow',
        size: const Size(360, 640),
        locale: const Locale('en'),
        scale: 1.0,
      ),
      (
        name: 'RTL ar 1.3x',
        size: const Size(360, 640),
        locale: const Locale('ar'),
        scale: 1.3,
      ),
      (
        name: 'landscape 915x412',
        size: const Size(915, 412),
        locale: const Locale('ja'),
        scale: 1.3,
      ),
    ]) {
      testWidgets('TvLoginSenderSheet renders cleanly on ${cfg.name}', (
        tester,
      ) async {
        tester.view.physicalSize = cfg.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              tvLoginDiscoveryScannerProvider.overrideWithValue(
                const _EmptyScanner(),
              ),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(signedInState),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: cfg.locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(cfg.scale)),
                child: child!,
              ),
              home: const Scaffold(body: TvLoginSenderSheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('tv_login_sender_submit_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('TvUpdateDialog & TvUnisonAttributionBar responsive tests', () {
    testWidgets(
      'TvUpdateDialog metadataUnavailable shows QR and fixed download page action without raw URL strings',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [isTvModeProvider.overrideWithValue(true)],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(
                body: TvUpdateDialog(
                  latest: LatestVersion(
                    version: '0.2.3',
                    buildNumber: 400,
                    commitTitle: 'stable',
                    channel: UpdateChannel.standard,
                  ),
                  currentBuildNumber: 320,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TvQrCode), findsOneWidget);
        expect(find.text('Open download page'), findsOneWidget);
        expect(find.textContaining('https://'), findsNothing);
      },
    );

    testWidgets(
      'TvUnisonAttributionBar holds in RTL (ar) + 1.3x textScale with long submitter',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildYtmDarkTheme(),
            locale: const Locale('ar'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: kAppLocalizationsDelegates,
            home: const MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: Scaffold(
                body: SizedBox(
                  width: 420,
                  child: TvUnisonAttributionBar(
                    source: LyricsProviderType.unison,
                    videoId: 'abc123',
                    attribution: LyricsAttribution(
                      providerName: 'Unison',
                      providerUrl:
                          'https://unison.betterlyrics.org/song/abc123',
                      submitterDisplayName:
                          'LongSubmitterName_WithMixedRTL_1234567890',
                      unisonLyricsId: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('tv_unison_attribution_bar')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
