import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/unison_attribution_footer.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _TestHalfLyricsApi
    implements YtmApiClient, YtmPairingApi, YtmVideoStreamApi, YtmPlaylistApi {
  _TestHalfLyricsApi({this.pairAsVideoOnly = false});

  final bool pairAsVideoOnly;

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async {
    if (pairAsVideoOnly || track.isVideoTrack) {
      return YtmTrackPairing.videoOnly(track);
    }
    return YtmTrackPairing.paired(
      songTrack: track,
      videoTrack: track.copyWith(
        videoId: 'mv_${track.videoId}',
        itemType: YtmItemType.video,
        musicVideoType: YtmMusicVideoType.omv,
      ),
      videoOffsetMs: 0,
      fromOfficialCounterpart: true,
    );
  }

  @override
  void clearPairingCache() {}

  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://video.example/$videoId.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 1500000,
    durationSeconds: 180,
    durationMs: 180000,
    isHls: true,
    hasVideo: true,
    videoWidth: 1280,
    videoHeight: 720,
  );

  @override
  Future<YtmStreamInfo?> resolveLiveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://audio.example/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 180,
    durationMs: 180000,
  );

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(queue: []);

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => const Stream.empty();

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => const Stream.empty();

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(name: '');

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
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async => const YtmLibraryPage();

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async => true;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      const [];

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
  Future<List<YtmPlaylistOption>> fetchAddToPlaylistOptions(
    String videoId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<String> createPlaylist({
    required String title,
    String description = '',
    YtmPlaylistPrivacy privacy = YtmPlaylistPrivacy.private,
    List<String> videoIds = const [],
    CancelToken? cancelToken,
  }) async => 'PL_NEW';

  @override
  Future<String?> addToPlaylist(
    String playlistId,
    String videoId, {
    bool allowDuplicate = false,
    CancelToken? cancelToken,
  }) async => 'set_1';

  @override
  Future<void> removeFromPlaylist(
    String playlistId, {
    required String videoId,
    required String setVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> movePlaylistItem(
    String playlistId, {
    required String setVideoId,
    String? beforeSetVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> editPlaylistDetails(
    String playlistId, {
    String? title,
    String? description,
    YtmPlaylistPrivacy? privacy,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> deletePlaylist(
    String playlistId, {
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  }) async => const YtmPlaylistSuggestions(tracks: []);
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
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      syncLevel: LyricsSyncLevel.line,
      source: LyricsProviderType.unison,
      attribution: const LyricsAttribution(
        providerName: 'Unison',
        providerUrl: 'https://unison.example',
        unisonLyricsId: 42,
        submitterDisplayName: 'ContributorA',
      ),
      lines: [
        for (var i = 0; i < 16; i++)
          LyricsLine(
            index: i,
            startMs: i * 4000,
            endMs: (i + 1) * 4000,
            text: 'Line ${i + 1} of synced lyrics',
            spans: const [],
          ),
      ],
    );
  }
}

class _SignedInAuth extends AuthController {
  @override
  YtmAuthState build() => YtmAuthState(
    credentials: YtmAuthCredentials(
      rawCookie: 'SAPISID=test',
      sapisid: 'test',
      savedAt: DateTime.utc(2026, 12, 24),
    ),
    isLoading: false,
  );
}

class _SignedOutAuth extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState(isLoading: false);
}

Future<void> _pumpFrames(WidgetTester tester, {int count = 16}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 24));
  }
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<ProviderContainer> _pumpPlayerScreen(
  WidgetTester tester, {
  required Size size,
  required YtmTrack track,
  bool signedIn = true,
  bool videoOnly = false,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  EdgeInsets viewPadding = EdgeInsets.zero,
}) async {
  _setViewport(tester, size);
  final audio = MockAudioBackend();
  final video = MockVideoBackend();
  addTearDown(() async {
    await audio.dispose();
    await video.dispose();
  });

  final api = _TestHalfLyricsApi(pairAsVideoOnly: videoOnly);
  final container = ProviderContainer(
    overrides: [
      ytmInnerTubeClientProvider.overrideWithValue(api),
      audioBackendProvider.overrideWithValue(audio),
      videoBackendProvider.overrideWithValue(video),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      authControllerProvider.overrideWith(
        signedIn ? _SignedInAuth.new : _SignedOutAuth.new,
      ),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: [_UnisonLyricsProvider()]),
      ),
    ],
  );
  addTearDown(container.dispose);

  await container
      .read(playerControllerProvider.notifier)
      .playTrack(track, queue: [track]);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        theme: buildYtmDarkTheme(),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            padding: viewPadding,
            viewPadding: viewPadding,
            textScaler: TextScaler.linear(textScale),
          ),
          child: const Scaffold(body: FullScreenPlayerScreen()),
        ),
      ),
    ),
  );
  await _pumpFrames(tester, count: 16);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  const songTrack = YtmTrack(
    videoId: 'song_138_01',
    title: 'Half Sheet Song',
    artist: 'Artist One',
    durationSeconds: 180,
    itemType: YtmItemType.song,
    musicVideoType: YtmMusicVideoType.atv,
  );
  const videoTrack = YtmTrack(
    videoId: 'vid_138_001',
    title: 'Half Sheet Video',
    artist: 'Creator One',
    durationSeconds: 180,
    itemType: YtmItemType.video,
    musicVideoType: YtmMusicVideoType.ugc,
  );

  test('computeLyricsFadeStops stays strictly monotonic across heights and insets (A4)', () {
    for (final height in const [120.0, 240.0, 320.0, 644.0, 844.0]) {
      for (final inset in const [0.0, 24.0, 120.0, 340.0, 560.0, 900.0]) {
        final stops = computeLyricsFadeStops(
          height: height,
          effectiveBottomInset: inset,
        );
        expect(stops.length, 10);
        expect(stops.first, 0.0);
        expect(stops.last, 1.0);
        for (var i = 1; i < stops.length; i++) {
          expect(
            stops[i],
            greaterThan(stops[i - 1]),
            reason: 'height=$height inset=$inset index=$i stops=$stops',
          );
        }
      }
    }
  });

  testWidgets(
    'video mode lyrics button opens half, re-tap closes, and top-right row sits strictly above 16:9 area (A2, A5)',
    (tester) async {
      await _pumpPlayerScreen(
        tester,
        size: const Size(390, 844),
        track: videoTrack,
        videoOnly: true,
        viewPadding: const EdgeInsets.only(top: 44, bottom: 20),
      );

      // Peek: half top action row is absent.
      expect(find.byKey(const Key('half_top_action_row')), findsNothing);

      // Bottom lyrics button opens half-expanded in video mode.
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 20);

      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('queue_half_artwork_hero')), findsOneWidget);
      expect(find.byKey(const Key('half_top_action_row')), findsOneWidget);

      // Verify 16:9 media area sits strictly below top-right action row.
      final topActionsRect = tester.getRect(
        find.byKey(const Key('half_top_action_row')),
      );
      final mediaRect = tester.getRect(
        find.byKey(const Key('queue_half_artwork_hero')),
      );
      expect(topActionsRect.bottom, lessThanOrEqualTo(mediaRect.top + 0.5));
      expect(mediaRect.width / mediaRect.height, closeTo(16 / 9, 0.05));

      // Verify exact LTR order and 44pt minimum tap targets.
      final dlRect = tester.getRect(
        find.byKey(const Key('half_action_download_btn')),
      );
      final likeRect = tester.getRect(
        find.byKey(const Key('half_action_like_btn')),
      );
      final addRect = tester.getRect(
        find.byKey(const Key('half_action_add_to_playlist_btn')),
      );
      final moreRect = tester.getRect(
        find.byKey(const Key('half_action_more_btn')),
      );
      expect(dlRect.left, lessThan(likeRect.left));
      expect(likeRect.left, lessThan(addRect.left));
      expect(addRect.left, lessThan(moreRect.left));
      for (final rect in [dlRect, likeRect, addRect, moreRect]) {
        expect(rect.width, greaterThanOrEqualTo(kMinTapTarget));
        expect(rect.height, greaterThanOrEqualTo(kMinTapTarget));
      }

      // Sheet header more button and top-right more button do not overlap.
      final sheetMoreRect = tester.getRect(
        find.byKey(const Key('lyrics_more_btn')),
      );
      expect(moreRect.bottom, lessThan(sheetMoreRect.top));

      // Re-tapping active lyrics tab while half-expanded closes the sheet.
      await tester.tap(find.byKey(const Key('drawer_tab_lyrics_btn')));
      await _pumpFrames(tester, count: 20);
      expect(find.byType(LyricsView), findsNothing);
      expect(find.byKey(const Key('half_top_action_row')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'top-right action row triggers like and more sheet without closing half sheet; omits add-to-playlist when signed out (A5)',
    (tester) async {
      final container = await _pumpPlayerScreen(
        tester,
        size: const Size(390, 844),
        track: songTrack,
        signedIn: false,
      );

      // Open half queue, then switch to half lyrics.
      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 16);
      await tester.tap(find.byKey(const Key('drawer_tab_lyrics_btn')));
      await _pumpFrames(tester, count: 16);

      expect(find.byType(LyricsView), findsOneWidget);
      expect(
        find.byKey(const Key('half_action_add_to_playlist_btn')),
        findsNothing,
      );

      final dlRect = tester.getRect(
        find.byKey(const Key('half_action_download_btn')),
      );
      final likeRect = tester.getRect(
        find.byKey(const Key('half_action_like_btn')),
      );
      final moreRect = tester.getRect(
        find.byKey(const Key('half_action_more_btn')),
      );
      expect(dlRect.left, lessThan(likeRect.left));
      expect(likeRect.left, lessThan(moreRect.left));

      // Tap Like -> toggles like, sheet stays half-expanded.
      await tester.tap(find.byKey(const Key('half_action_like_btn')));
      await _pumpFrames(tester, count: 8);
      expect(container.read(playerControllerProvider).isCurrentLiked, isTrue);
      expect(find.byKey(const Key('half_top_action_row')), findsOneWidget);

      // Tap More -> opens unified player_more_sheet.
      await tester.tap(find.byKey(const Key('half_action_more_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'full lyrics downward swipe settles at half on deliberate release and closes on quick flick (A3)',
    (tester) async {
      await _pumpPlayerScreen(
        tester,
        size: const Size(390, 844),
        track: songTrack,
      );

      // Song mode opens lyrics full.
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 18);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
      expect(find.byKey(const Key('half_top_action_row')), findsNothing);

      final fullTop = tester
          .getRect(find.byKey(const Key('queue_sheet_container')))
          .top;

      // Deliberate slow drag down to near half (~300px down, pausing before release) settles at half.
      final handleStart = tester.getCenter(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
      );
      final gesture = await tester.startGesture(handleStart);
      for (var step = 0; step < 15; step++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.up();
      await _pumpFrames(tester, count: 24);

      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('queue_half_artwork_hero')), findsOneWidget);
      expect(find.byKey(const Key('half_top_action_row')), findsOneWidget);
      final halfTop = tester
          .getRect(find.byKey(const Key('queue_sheet_container')))
          .top;
      expect(halfTop, greaterThan(fullTop + 150));

      // Swipe up from half lyrics expands back to full.
      await tester.fling(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
        const Offset(0, -280),
        900,
      );
      await _pumpFrames(tester, count: 20);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);

      // Quick downward flick from full lyrics closes directly to peek.
      await tester.fling(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
        const Offset(0, 260),
        1200,
      );
      await _pumpFrames(tester, count: 24);
      expect(find.byType(LyricsView), findsNothing);
      expect(find.byKey(const Key('player_queue_peek_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'half-expanded LyricsView keeps sync-return button visible and reaches Unison attribution footer (A4)',
    (tester) async {
      await _pumpPlayerScreen(
        tester,
        size: const Size(390, 844),
        track: videoTrack,
        videoOnly: true,
      );

      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 20);
      expect(find.byType(LyricsView), findsOneWidget);

      // Scroll down inside the visible half lyrics area to reach Unison footer.
      for (var i = 0; i < 6; i++) {
        await tester.dragFrom(const Offset(195, 560), const Offset(0, -280));
        await _pumpFrames(tester, count: 6);
      }

      // Sync-return button must sit inside the visible screen height (<= 844).
      final syncReturn = find.byKey(const ValueKey('sync_return_btn'));
      expect(syncReturn, findsOneWidget);
      final syncRect = tester.getRect(syncReturn);
      expect(syncRect.bottom, lessThanOrEqualTo(844.0));
      expect(syncRect.top, greaterThan(300.0));

      // Unison attribution footer must be reachable within visible half viewport.
      final footer = find.byType(UnisonAttributionFooter);
      expect(footer, findsOneWidget);
      final footerRect = tester.getRect(footer);
      expect(footerRect.top, lessThan(844.0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'layout holds at 360x640 narrow, RTL (ar), textScale 1.3, and 915x412 landscape (A6)',
    (tester) async {
      // 360x640 + RTL (ar) + textScale 1.3
      await _pumpPlayerScreen(
        tester,
        size: const Size(360, 640),
        track: videoTrack,
        videoOnly: true,
        locale: const Locale('ar'),
        textScale: 1.3,
      );

      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 20);

      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('half_top_action_row')), findsOneWidget);
      // In RTL, the action row aligns to the left (top-end) and More is leftmost.
      final rowRect = tester.getRect(
        find.byKey(const Key('half_top_action_row')),
      );
      expect(rowRect.left, lessThan(100));
      final dlRect = tester.getRect(
        find.byKey(const Key('half_action_download_btn')),
      );
      final moreRect = tester.getRect(
        find.byKey(const Key('half_action_more_btn')),
      );
      expect(moreRect.left, lessThan(dlRect.left));
      expect(tester.takeException(), isNull);

      // Landscape 915x412 uses wide 2-stage layout without half top action row.
      await _pumpPlayerScreen(
        tester,
        size: const Size(915, 412),
        track: videoTrack,
        videoOnly: true,
      );
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 20);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('half_top_action_row')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
