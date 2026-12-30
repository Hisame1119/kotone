import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_layout.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/orientation_policy_host.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_sheet.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/player_overlay_host.dart';
import 'package:ytm_lyrics_ios/features/player/data/video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/video_surface_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/fullscreen_video_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_unison_attribution_bar.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _TestVideoScreenApi
    implements YtmApiClient, YtmPairingApi, YtmVideoStreamApi, YtmPlaylistApi {
  _TestVideoScreenApi({
    this.songOnlyIds = const {},
    this.videoOnlyIds = const {},
    this.pairedVideoOffsetMs = 0,
  });

  final Set<String> songOnlyIds;
  final Set<String> videoOnlyIds;
  final int pairedVideoOffsetMs;
  Duration audioResolveDelay = Duration.zero;

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async {
    if (songOnlyIds.contains(track.videoId)) {
      return YtmTrackPairing.songOnly(track);
    }
    if (videoOnlyIds.contains(track.videoId) || track.isVideoTrack) {
      return YtmTrackPairing.videoOnly(track);
    }
    return YtmTrackPairing.paired(
      songTrack: track,
      videoTrack: track.copyWith(
        videoId: 'mv_${track.videoId}',
        itemType: YtmItemType.video,
        musicVideoType: YtmMusicVideoType.omv,
      ),
      videoOffsetMs: pairedVideoOffsetMs,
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
  }) async {
    if (audioResolveDelay > Duration.zero) {
      await Future<void>.delayed(audioResolveDelay);
    }
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://audio.example/$videoId.m4a',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: 180,
      durationMs: 180000,
    );
  }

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

class _ThrowingStopVideoBackend extends MockVideoBackend {
  bool throwOnStop = false;

  @override
  Future<void> stop() async {
    if (throwOnStop) {
      throw StateError('simulated stop error');
    }
    return super.stop();
  }
}

class _FlakyVisibilityPlayerController extends PlayerController {
  _FlakyVisibilityPlayerController({required this.failuresBeforeSuccess});

  int failuresBeforeSuccess;
  int callCount = 0;
  bool? lastAppliedVisible;

  @override
  Future<void> setVideoSurfaceVisible(bool visible) async {
    callCount++;
    if (failuresBeforeSuccess > 0) {
      failuresBeforeSuccess--;
      throw StateError('transient visibility failure');
    }
    lastAppliedVisible = visible;
    state = state.copyWith(isVideoSurfaceVisible: visible);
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

class _Harness {
  _Harness({
    required this.container,
    required this.audio,
    required this.video,
    required this.api,
  });

  final ProviderContainer container;
  final MockAudioBackend audio;
  final _ThrowingStopVideoBackend video;
  final _TestVideoScreenApi api;
}

Future<_Harness> _pumpPlayer(
  WidgetTester tester, {
  required Size size,
  required List<YtmTrack> queue,
  int initialIndex = 0,
  Set<String> songOnlyIds = const {},
  Set<String> videoOnlyIds = const {},
  int pairedVideoOffsetMs = 0,
  List<LyricsProvider> lyricsProviders = const [],
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  EdgeInsets viewPadding = EdgeInsets.zero,
  bool castOffered = false,
  bool wrapOrientationHost = false,
  bool overlayHost = false,
  bool lowPower = false,
  double overlayProgress = 1.0,
  bool tvMode = false,
}) async {
  _setViewport(tester, size);
  final audio = MockAudioBackend();
  final video = _ThrowingStopVideoBackend();
  addTearDown(() async {
    await audio.dispose();
    await video.dispose();
  });

  final api = _TestVideoScreenApi(
    songOnlyIds: songOnlyIds,
    videoOnlyIds: videoOnlyIds,
    pairedVideoOffsetMs: pairedVideoOffsetMs,
  );
  final container = ProviderContainer(
    overrides: [
      ytmInnerTubeClientProvider.overrideWithValue(api),
      audioBackendProvider.overrideWithValue(audio),
      videoBackendProvider.overrideWithValue(video),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      authControllerProvider.overrideWith(_SignedInAuth.new),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: lyricsProviders),
      ),
      if (lowPower) effectiveLowPowerProvider.overrideWithValue(true),
      if (tvMode) isTvModeProvider.overrideWithValue(true),
      if (castOffered) castOfferedProvider.overrideWithValue(true),
    ],
  );
  addTearDown(container.dispose);

  await container
      .read(playerControllerProvider.notifier)
      .playTrack(queue[initialIndex], queue: queue);

  Widget home = Builder(
    builder: (context) => MediaQuery(
      data: MediaQueryData(
        size: MediaQuery.sizeOf(context),
        padding: viewPadding,
        viewPadding: viewPadding,
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(
        body: overlayHost
            ? const PlayerOverlayHost(
                location: '/home',
                child: SizedBox.expand(),
              )
            : FullScreenPlayerScreen(overlayProgress: overlayProgress),
      ),
    ),
  );
  if (wrapOrientationHost) {
    home = OrientationPolicyHost(child: home);
  }

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        theme: buildYtmDarkTheme(),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    ),
  );
  await _pumpFrames(tester, count: 16);
  return _Harness(container: container, audio: audio, video: video, api: api);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLayout.debugOverrideCanLockOrientation = null;
    AppLayout.debugOverrideDisplayShortSide = null;
  });

  const paired1 = YtmTrack(
    videoId: 'song_p1',
    title: 'Paired One',
    artist: 'Artist One',
    durationSeconds: 180,
    itemType: YtmItemType.song,
    musicVideoType: YtmMusicVideoType.atv,
  );
  const paired2 = YtmTrack(
    videoId: 'song_p2',
    title: 'Paired Two',
    artist: 'Artist Two',
    durationSeconds: 180,
    itemType: YtmItemType.song,
    musicVideoType: YtmMusicVideoType.atv,
  );
  const songOnly = YtmTrack(
    videoId: 'song_only_1',
    title: 'Audio Only Track',
    artist: 'Artist Three',
    durationSeconds: 180,
    itemType: YtmItemType.song,
    musicVideoType: YtmMusicVideoType.atv,
  );
  const videoOnly = YtmTrack(
    videoId: 'vid_only_1',
    title: 'Video Only Track',
    artist: 'Creator One',
    durationSeconds: 180,
    itemType: YtmItemType.video,
    musicVideoType: YtmMusicVideoType.ugc,
  );

  testWidgets(
    'A1: top header center shows Song|Video pill for paired/video-only tracks and hides it for song-only tracks',
    (tester) async {
      // Paired track starts in Song mode with pill visible and drag handle replaced.
      final harness = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [paired1, songOnly],
        songOnlyIds: const {'song_only_1'},
      );

      expect(find.byKey(const Key('player_media_mode_toggle')), findsOneWidget);
      expect(find.byKey(const Key('player_header_drag_handle')), findsNothing);
      expect(find.byKey(const Key('player_video_stage')), findsNothing);

      final songBtn = find.byKey(const Key('player_media_mode_song_btn'));
      final videoBtn = find.byKey(const Key('player_media_mode_video_btn'));
      expect(
        tester.getRect(songBtn).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(
        tester.getRect(videoBtn).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(
        tester.getRect(songBtn).width,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(
        tester.getRect(videoBtn).width,
        greaterThanOrEqualTo(kMinTapTarget),
      );

      // Icon-only segments inside a compact pill: no text labels, total
      // width well under the previous 220pt, semantics labels retained.
      expect(find.byIcon(Icons.headphones_rounded), findsOneWidget);
      expect(find.byIcon(Icons.smart_display_rounded), findsOneWidget);
      expect(find.text('Song'), findsNothing);
      expect(find.text('Video'), findsNothing);
      final toggleSize = tester.getSize(
        find.byKey(const Key('player_media_mode_toggle')),
      );
      expect(toggleSize.width, lessThanOrEqualTo(100));
      expect(toggleSize.height, greaterThanOrEqualTo(kMinTapTarget));

      final semanticsHandle = tester.ensureSemantics();
      final songSemantics = tester.getSemantics(songBtn);
      expect(songSemantics.label, 'Song');
      expect(songSemantics.flagsCollection.isButton, isTrue);
      expect(songSemantics.flagsCollection.isSelected, Tristate.isTrue);
      final videoSemantics = tester.getSemantics(videoBtn);
      expect(videoSemantics.label, 'Video');
      expect(videoSemantics.flagsCollection.isButton, isTrue);
      expect(videoSemantics.flagsCollection.isSelected, Tristate.isFalse);

      // Tap Video segment -> switches to video mode and displays 16:9 stage.
      await tester.tap(videoBtn);
      await _pumpFrames(tester, count: 16);
      expect(
        harness.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.video,
      );
      expect(find.byKey(const Key('player_video_stage')), findsOneWidget);
      expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);
      expect(
        tester.getSemantics(videoBtn).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(
        tester.getSemantics(songBtn).flagsCollection.isSelected,
        Tristate.isFalse,
      );

      // The full 44pt segment height is tappable, not just the 30pt
      // pill: tap 20pt above the song segment center (outside the pill
      // and track, inside the tap target) to switch back.
      await tester.tapAt(tester.getCenter(songBtn) + const Offset(0, -20));

      // Tap Song segment -> returns to square artwork.
      await _pumpFrames(tester, count: 16);
      expect(
        harness.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.song,
      );
      expect(find.byKey(const Key('player_video_stage')), findsNothing);

      // Advance to song-only track -> pill hidden and drag handle restored.
      await harness.container
          .read(playerControllerProvider.notifier)
          .skipToNext();
      await _pumpFrames(tester, count: 16);
      expect(find.byKey(const Key('player_media_mode_toggle')), findsNothing);
      expect(
        find.byKey(const Key('player_header_drag_handle')),
        findsOneWidget,
      );
      semanticsHandle.dispose();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A2: defaults (paired=Song, video-only=Video) and global preference persist across queue changes',
    (tester) async {
      final harness = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [paired1, paired2, songOnly, videoOnly],
        songOnlyIds: const {'song_only_1'},
        videoOnlyIds: const {'vid_only_1'},
      );
      final controller = harness.container.read(
        playerControllerProvider.notifier,
      );

      // Paired track starts in Song mode.
      expect(
        harness.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.song,
      );

      // Switch to Video via top header pill.
      await tester.tap(find.byKey(const Key('player_media_mode_video_btn')));
      await _pumpFrames(tester, count: 16);
      expect(
        harness.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.video,
      );

      // Next paired track preserves Video mode.
      await controller.skipToNext();
      await _pumpFrames(tester, count: 16);
      expect(
        harness.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.video,
      );
      expect(find.byKey(const Key('player_video_stage')), findsOneWidget);

      // Song-only track temporarily falls back to Song and hides toggle pill.
      await controller.skipToNext();
      await _pumpFrames(tester, count: 16);
      expect(
        harness.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.song,
      );
      expect(find.byKey(const Key('player_media_mode_toggle')), findsNothing);

      // Subsequent video-only track restores Video mode automatically.
      await controller.skipToNext();
      await _pumpFrames(tester, count: 16);
      expect(
        harness.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.video,
      );
      expect(find.byKey(const Key('player_media_mode_toggle')), findsOneWidget);
      expect(find.byKey(const Key('player_video_stage')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A3: peek and half-expanded 16:9 video screens preserve aspect ratio, swipe track change, no-op tap, and expand-only control',
    (tester) async {
      final harness = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [videoOnly, paired2],
        videoOnlyIds: const {'vid_only_1'},
      );

      // Video-only track starts in Video mode with 16:9 stage and expand icon.
      final peekStage = find.byKey(const Key('player_video_stage'));
      expect(peekStage, findsOneWidget);
      final peekRect = tester.getRect(peekStage);
      expect(peekRect.width / peekRect.height, closeTo(16 / 9, 0.02));
      expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);

      final expandBtn = find.byKey(const Key('player_video_expand_btn'));
      expect(expandBtn, findsOneWidget);
      final expandRect = tester.getRect(expandBtn);
      expect(expandRect.width, greaterThanOrEqualTo(kMinTapTarget));
      expect(expandRect.height, greaterThanOrEqualTo(kMinTapTarget));
      expect(peekRect.contains(expandRect.center), isTrue);

      // Fallback artwork displays when surface is not ready.
      harness.video.setSurfaceState(const VideoSurfaceState(isReady: false));
      await _pumpFrames(tester, count: 4);
      expect(find.byKey(const Key('mock_video_surface')), findsNothing);
      expect(
        find.descendant(of: peekStage, matching: find.byType(YtmArtwork)),
        findsOneWidget,
      );
      harness.video.setSurfaceState(
        const VideoSurfaceState(isReady: true, aspectRatio: 16 / 9),
      );
      await _pumpFrames(tester, count: 4);

      // Tapping the 16:9 video stage does nothing (playback continues).
      final wasPlaying = harness.container
          .read(playerControllerProvider)
          .isPlaying;
      await tester.tapAt(peekRect.center);
      await _pumpFrames(tester, count: 6);
      expect(
        harness.container.read(playerControllerProvider).isPlaying,
        wasPlaying,
      );

      // Left swipe on peek 16:9 screen moves to the next track.
      await tester.drag(peekStage, const Offset(-300, 0));
      await _pumpFrames(tester, count: 20);
      expect(
        harness.container.read(playerControllerProvider).currentTrack?.videoId,
        paired2.videoId,
      );

      // Switch paired2 to Video mode before testing half-expanded video hero.
      await tester.tap(find.byKey(const Key('player_media_mode_video_btn')));
      await _pumpFrames(tester, count: 16);

      // Open half-expanded lyrics sheet (video mode opens half directly).
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 20);
      final halfHero = find.byKey(const Key('queue_half_artwork_hero'));
      expect(halfHero, findsOneWidget);
      final halfRect = tester.getRect(halfHero);
      expect(halfRect.width / halfRect.height, closeTo(16 / 9, 0.02));
      expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);
      expect(
        find.descendant(
          of: halfHero,
          matching: find.byKey(const Key('player_video_expand_btn')),
        ),
        findsOneWidget,
      );
      // No title text overlay inside half video hero.
      expect(
        find.descendant(of: halfHero, matching: find.text(paired2.title)),
        findsNothing,
      );

      // Tapping half-expanded 16:9 video screen does NOT close the sheet.
      await tester.tapAt(halfRect.center);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('queue_half_artwork_hero')), findsOneWidget);

      // Right swipe on half-expanded 16:9 video screen returns to previous track.
      await tester.drag(halfHero, const Offset(220, 0));
      await _pumpFrames(tester, count: 20);
      expect(
        harness.container.read(playerControllerProvider).currentTrack?.videoId,
        videoOnly.videoId,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('A3 tight-height viewport keeps strict 16:9 in half expansion', (
    tester,
  ) async {
    await _pumpPlayer(
      tester,
      size: const Size(360, 500),
      queue: const [videoOnly],
      videoOnlyIds: const {'vid_only_1'},
      viewPadding: const EdgeInsets.only(top: 44, bottom: 20),
    );

    await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
    await _pumpFrames(tester, count: 20);
    final halfRect = tester.getRect(
      find.byKey(const Key('queue_half_artwork_hero')),
    );
    expect(halfRect.width / halfRect.height, closeTo(16 / 9, 0.02));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'A4: expand opens landscape fullscreen without stream reload, locks orientation & system UI, auto-exits on song-only, and restores portrait on exit',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AppLayout.debugOverrideCanLockOrientation = true;
      AppLayout.debugOverrideDisplayShortSide = 390;
      final platformCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            platformCalls.add(call);
            return null;
          });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final harness = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [videoOnly, paired2, songOnly],
        videoOnlyIds: const {'vid_only_1'},
        songOnlyIds: const {'song_only_1'},
        wrapOrientationHost: true,
      );

      final initialSourceLoads = harness.video.setSourceCallCount;
      expect(initialSourceLoads, greaterThanOrEqualTo(1));
      platformCalls.clear();

      // Enter fullscreen via expand icon.
      await tester.tap(find.byKey(const Key('player_video_expand_btn')));
      await _pumpFrames(tester, count: 16);

      expect(find.byType(FullscreenVideoScreen), findsOneWidget);
      expect(harness.container.read(videoFullscreenActiveProvider), isTrue);
      // Only fullscreen VideoSurfaceView should be active (single surface).
      expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);
      // Overlapping leases prevent any stream reload on enter.
      expect(harness.video.setSourceCallCount, initialSourceLoads);

      // OrientationPolicyHost locked landscape & FullscreenVideoScreen enabled immersiveSticky.
      final orientationCalls = platformCalls
          .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
          .toList();
      expect(orientationCalls, isNotEmpty);
      expect(orientationCalls.last.arguments, const [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      final uiModeCalls = platformCalls
          .where((c) => c.method == 'SystemChrome.setEnabledSystemUIMode')
          .toList();
      expect(uiModeCalls, isNotEmpty);
      expect(uiModeCalls.last.arguments, 'SystemUiMode.immersiveSticky');

      // Exit fullscreen via exit button -> returns to main player without reload.
      platformCalls.clear();
      await tester.tap(find.byKey(const Key('fullscreen_video_exit_btn')));
      await _pumpFrames(tester, count: 20);
      expect(find.byType(FullscreenVideoScreen), findsNothing);
      expect(harness.container.read(videoFullscreenActiveProvider), isFalse);
      expect(harness.video.setSourceCallCount, initialSourceLoads);

      // Orientation restored and manual overlays restored.
      final restoredOrientations = platformCalls
          .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
          .toList();
      expect(restoredOrientations, isNotEmpty);
      expect(restoredOrientations.last.arguments, const [
        'DeviceOrientation.portraitUp',
      ]);
      final restoredUiOverlays = platformCalls
          .where(
            (c) =>
                c.method == 'SystemChrome.setEnabledSystemUIOverlays' ||
                c.method == 'SystemChrome.setEnabledSystemUIMode',
          )
          .toList();
      expect(restoredUiOverlays, isNotEmpty);

      // Re-enter fullscreen, advance to paired2 (stays open), then songOnly (auto-exits).
      await tester.tap(find.byKey(const Key('player_video_expand_btn')));
      await _pumpFrames(tester, count: 16);
      expect(find.byType(FullscreenVideoScreen), findsOneWidget);

      await harness.container
          .read(playerControllerProvider.notifier)
          .skipToNext();
      await _pumpFrames(tester, count: 16);
      expect(find.byType(FullscreenVideoScreen), findsOneWidget);

      await harness.container
          .read(playerControllerProvider.notifier)
          .skipToNext();
      await _pumpFrames(tester, count: 20);
      expect(find.byType(FullscreenVideoScreen), findsNothing);
      expect(harness.container.read(videoFullscreenActiveProvider), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A5: full sheet, backgrounding, rapid races, stop error, and dispose keep audio continuity without stuck suppression',
    (tester) async {
      final harness = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [videoOnly, paired2],
        videoOnlyIds: const {'vid_only_1'},
      );
      final container = harness.container;

      expect(
        container.read(playerControllerProvider).isVideoSurfaceVisible,
        isTrue,
      );
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      final sheetLoads = harness.video.setSourceCallCount;
      final sheetStops = harness.video.stopCallCount;

      // Open lyrics half, then fling up to full (v >= 0.95) -> the same video stream keeps playing (#207).
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 18);
      await tester.fling(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
        const Offset(0, -320),
        1000,
      );
      await _pumpFrames(tester, count: 24);
      expect(
        container.read(playerControllerProvider).isVideoSurfaceVisible,
        isFalse,
      );
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );
      expect(
        container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.video,
      );

      // Close sheet back to peek -> still the same stream.
      await tester.fling(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
        const Offset(0, 320),
        1200,
      );
      await _pumpFrames(tester, count: 24);
      expect(
        container.read(playerControllerProvider).isVideoSurfaceVisible,
        isTrue,
      );
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      expect(harness.video.setSourceCallCount, sheetLoads);
      expect(harness.video.stopCallCount, sheetStops);

      // Background app -> the same video stream keeps playing (#193).
      final loads = harness.video.setSourceCallCount;
      final stops = harness.video.stopCallCount;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await _pumpFrames(tester, count: 12);
      expect(
        container.read(playerControllerProvider).isVideoSurfaceVisible,
        isTrue,
      );
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpFrames(tester, count: 12);
      expect(
        container.read(playerControllerProvider).isVideoSurfaceVisible,
        isTrue,
      );
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      expect(harness.video.setSourceCallCount, loads);
      expect(harness.video.stopCallCount, stops);

      // Rapid enter -> exit -> pause -> resume race converges to latest visibility.
      final lease = container.read(videoSurfaceLeaseProvider.notifier);
      lease.acquire(kFullscreenVideoLease);
      lease.release(kFullscreenVideoLease);
      lease.setAppResumed(false);
      lease.setAppResumed(true);
      lease.retrySync();
      await _pumpFrames(tester, count: 16);
      expect(
        container.read(playerControllerProvider).isVideoSurfaceVisible,
        isTrue,
      );
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      // Simulate stop() throwing + delayed audio resolve cancelled by rapid re-show:
      // backend event suppression must NOT remain stuck true.
      harness.video.throwOnStop = true;
      harness.api.audioResolveDelay = const Duration(milliseconds: 60);
      lease.release(kMainPlayerVideoLease);
      await tester.pump(const Duration(milliseconds: 20));
      harness.video.throwOnStop = false;
      harness.api.audioResolveDelay = Duration.zero;
      lease.acquire(kMainPlayerVideoLease);
      await _pumpFrames(tester, count: 20);
      expect(
        container.read(playerControllerProvider).isVideoSurfaceVisible,
        isTrue,
      );
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );
      // Verify backend events are still processed (not stuck suppressed).
      harness.video.simulatePosition(42000);
      await _pumpFrames(tester, count: 4);
      expect(container.read(playerPositionNotifierProvider).value, 42000);

      // Unmount FullScreenPlayerScreen -> releases lease without Riverpod dispose error.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 8);
      expect(
        container
            .read(videoSurfaceLeaseProvider)
            .leases
            .contains(kMainPlayerVideoLease),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'background round trip keeps the video in fullscreen and under the full sheet (#193, #207)',
    (tester) async {
      final harness = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [videoOnly],
        videoOnlyIds: const {'vid_only_1'},
      );
      final container = harness.container;
      bool usingVideo() =>
          container.read(playerControllerProvider).isUsingVideoBackend;
      Future<void> roundTrip() async {
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await _pumpFrames(tester, count: 4);
        }
      }

      await tester.tap(find.byKey(const Key('player_video_expand_btn')));
      await _pumpFrames(tester, count: 16);
      expect(find.byType(FullscreenVideoScreen), findsOneWidget);
      final loads = harness.video.setSourceCallCount;
      await roundTrip();
      expect(usingVideo(), isTrue);
      expect(harness.video.setSourceCallCount, loads);
      await tester.tap(find.byKey(const Key('fullscreen_video_exit_btn')));
      await _pumpFrames(tester, count: 20);

      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 18);
      await tester.fling(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
        const Offset(0, -320),
        1000,
      );
      await _pumpFrames(tester, count: 24);
      expect(usingVideo(), isTrue);
      await roundTrip();
      expect(usingVideo(), isTrue);
      expect(harness.video.setSourceCallCount, loads);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the header shows a set sleep timer and opens its sheet (#308)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final harness = await _pumpPlayer(
      tester,
      size: const Size(390, 844),
      queue: const [videoOnly],
      videoOnlyIds: const {'vid_only_1'},
    );
    final player = harness.container.read(playerControllerProvider.notifier);
    final button = find.byKey(const Key('player_sleep_timer_btn'));
    var now = DateTime(2026);
    player.clock = () => now;

    expect(find.byIcon(Icons.bedtime_rounded), findsNothing);
    player.setSleepTimer(const Duration(minutes: 10));
    await _pumpFrames(tester, count: 2);
    expect(tester.getSemantics(button).label, 'Sleep timer, 10 mins left');
    // The spoken time follows the clock without other changes.
    now = now.add(const Duration(minutes: 9, seconds: 15));
    await tester.pump(const Duration(minutes: 1));
    expect(tester.getSemantics(button).label, 'Sleep timer, 45 secs left');

    await tester.tap(button);
    await _pumpFrames(tester, count: 12);
    await tester.tap(find.byKey(const Key('sleep_timer_end_of_track')));
    await _pumpFrames(tester, count: 12);
    expect(
      tester.getSemantics(button).label,
      'Sleep timer, At end of this track',
    );
    player.clearSleepTimer();
    await _pumpFrames(tester, count: 2);
    expect(find.byIcon(Icons.bedtime_rounded), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets(
    'A6: layout holds at 360x640 narrow with CastButton, RTL (ar), textScale 1.3, and 915x412 wide fallback',
    (tester) async {
      // 360x640 + CastButton + RTL (ar) + textScale 1.3
      final narrow = await _pumpPlayer(
        tester,
        size: const Size(360, 640),
        queue: const [videoOnly],
        videoOnlyIds: const {'vid_only_1'},
        locale: const Locale('ar'),
        textScale: 1.3,
        castOffered: true,
      );
      expect(find.byKey(const Key('player_media_mode_toggle')), findsOneWidget);
      expect(find.byKey(const Key('player_video_stage')), findsOneWidget);
      final stageRect = tester.getRect(
        find.byKey(const Key('player_video_stage')),
      );
      expect(stageRect.width / stageRect.height, closeTo(16 / 9, 0.02));
      expect(tester.takeException(), isNull);

      // The narrowest header also has room for the sleep timer (#308).
      final timer = find.byKey(const Key('player_sleep_timer_btn'));
      expect(tester.getSize(timer).width, 0);
      final player = narrow.container.read(playerControllerProvider.notifier);
      player.setSleepTimer(const Duration(minutes: 10));
      await _pumpFrames(tester, count: 4);
      expect(tester.getSize(timer).width, greaterThanOrEqualTo(44));
      final timerRect = tester.getRect(timer);
      for (final key in const [
        'player_media_mode_toggle',
        'player_cast_btn',
        'player_more_btn',
      ]) {
        final other = tester.getRect(find.byKey(Key(key)));
        expect(timerRect.deflate(0.01).overlaps(other), isFalse, reason: key);
      }
      expect(tester.takeException(), isNull);
      player.clearSleepTimer();

      // 915x412 landscape wide fallback: pill & video screen hidden, drag handle kept.
      await _pumpPlayer(
        tester,
        size: const Size(915, 412),
        queue: const [videoOnly],
        videoOnlyIds: const {'vid_only_1'},
      );
      expect(find.byKey(const Key('player_media_mode_toggle')), findsNothing);
      expect(find.byKey(const Key('player_video_stage')), findsNothing);
      expect(
        find.byKey(const Key('player_header_drag_handle')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the mini-player shows the running video, in one place at a time (#207 A1, A9)',
    (tester) async {
      final harness = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [videoOnly],
        videoOnlyIds: const {'vid_only_1'},
        overlayHost: true,
      );
      final container = harness.container;
      final surface = find.byKey(const Key('mock_video_surface'));
      Finder within(Key key) =>
          find.descendant(of: find.byKey(key), matching: surface);
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );
      expect(within(const Key('mini_player_video')), findsOneWidget);

      final loads = harness.video.setSourceCallCount;
      final stops = harness.video.stopCallCount;
      final overlay = container.read(playerOverlayControllerProvider);
      var flying = false;
      Future<void> settle() async {
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(surface.evaluate().length, 1);
          flying |= within(const Key('flying_video')).evaluate().isNotEmpty;
        }
      }

      overlay.expand();
      await settle();
      expect(within(const Key('player_video_surface')), findsOneWidget);
      overlay.collapse();
      await settle();
      expect(within(const Key('mini_player_video')), findsOneWidget);
      expect(flying, isTrue);

      expect(harness.video.setSourceCallCount, loads);
      expect(harness.video.stopCallCount, stops);
      expect(harness.audio.status, isNot(PlayerPlaybackStatus.playing));

      // Collapsed, the player screen does not exist, yet the app state is
      // still followed and a stop by the OS is undone on return.
      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      harness.video.simulateStateOnly(PlayerPlaybackStatus.paused);
      await _pumpFrames(tester, count: 2);
      for (final state in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await _pumpFrames(tester, count: 4);
      expect(harness.video.status, PlayerPlaybackStatus.playing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('low-power mode keeps the cover in the mini-player (#207 A9)', (
    tester,
  ) async {
    final harness = await _pumpPlayer(
      tester,
      size: const Size(390, 844),
      queue: const [videoOnly],
      videoOnlyIds: const {'vid_only_1'},
      overlayHost: true,
      lowPower: true,
    );
    expect(
      harness.container.read(playerControllerProvider).isUsingVideoBackend,
      isTrue,
    );
    expect(find.byKey(const Key('mock_video_surface')), findsNothing);
  });

  test('A5 unit: VideoSurfaceLeaseNotifier auto-retries transient failure and recovers via retrySync after max retries', () async {
    // Transient 1-time failure auto-retries and converges without extra input.
    final transientController = _FlakyVisibilityPlayerController(
      failuresBeforeSuccess: 1,
    );
    final transientAudio = MockAudioBackend();
    final transientVideo = MockVideoBackend();
    final transientContainer = ProviderContainer(
      overrides: [
        audioBackendProvider.overrideWithValue(transientAudio),
        videoBackendProvider.overrideWithValue(transientVideo),
        ytmInnerTubeClientProvider.overrideWithValue(_TestVideoScreenApi()),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        playerControllerProvider.overrideWith(() => transientController),
      ],
    );
    addTearDown(() async {
      transientContainer.dispose();
      await transientAudio.dispose();
      await transientVideo.dispose();
    });

    final transientLease = transientContainer.read(
      videoSurfaceLeaseProvider.notifier,
    );
    transientLease.acquire(kMainPlayerVideoLease);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(transientController.callCount, 2);
    expect(transientController.lastAppliedVisible, isTrue);

    // Persistent failure stops after 2 attempts (no tight loop), then retrySync recovers.
    final persistentController = _FlakyVisibilityPlayerController(
      failuresBeforeSuccess: 2,
    );
    final persistentAudio = MockAudioBackend();
    final persistentVideo = MockVideoBackend();
    final persistentContainer = ProviderContainer(
      overrides: [
        audioBackendProvider.overrideWithValue(persistentAudio),
        videoBackendProvider.overrideWithValue(persistentVideo),
        ytmInnerTubeClientProvider.overrideWithValue(_TestVideoScreenApi()),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        playerControllerProvider.overrideWith(() => persistentController),
      ],
    );
    addTearDown(() async {
      persistentContainer.dispose();
      await persistentAudio.dispose();
      await persistentVideo.dispose();
    });

    final persistentLease = persistentContainer.read(
      videoSurfaceLeaseProvider.notifier,
    );
    persistentLease.acquire(kMainPlayerVideoLease);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(persistentController.callCount, 2);
    expect(persistentController.lastAppliedVisible, isNull);

    persistentLease.retrySync();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(persistentController.callCount, 3);
    expect(persistentController.lastAppliedVisible, isTrue);
  });

  testWidgets(
    'A4 (#210): player more menu shows video quality in video mode, updates provider/backend, hides in song mode, and keeps video frame clean',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const track = YtmTrack(
        videoId: 'song_quality_1',
        title: 'Quality Track',
        artist: 'Artist Q',
        durationSeconds: 180,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );
      final h = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [track],
      );

      // In song mode, the video quality menu item is hidden.
      expect(
        h.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.song,
      );
      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
      expect(find.byKey(const Key('player_more_video_quality')), findsNothing);
      await tester.tap(find.byKey(const Key('player_more_sheet_close')));
      await _pumpFrames(tester, count: 12);

      // Switch to video mode without blocking the fake-async clock on handoff polling.
      unawaited(
        h.container
            .read(playerControllerProvider.notifier)
            .setMediaMode(PlayerMediaMode.video),
      );
      await _pumpFrames(tester, count: 40);
      expect(
        h.container.read(playerControllerProvider).activeMediaMode,
        PlayerMediaMode.video,
      );

      // 16:9 video frame keeps only the expand button (no video quality overlay).
      expect(find.byKey(const Key('player_video_expand_btn')), findsOneWidget);
      expect(find.byKey(const Key('player_more_video_quality')), findsNothing);

      // Open more menu in video mode -> Video quality row is shown with "Auto".
      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester, count: 12);
      final qualityItem = find.byKey(const Key('player_more_video_quality'));
      expect(qualityItem, findsOneWidget);
      expect(find.text('Auto'), findsOneWidget);

      // Tap Video quality -> opens unified option sheet with 4 choices.
      await tester.tap(qualityItem);
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('video_quality_sheet')), findsOneWidget);
      expect(
        find.byKey(const Key('video_quality_option_auto')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('video_quality_option_low')), findsOneWidget);
      expect(
        find.byKey(const Key('video_quality_option_standard')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('video_quality_option_high')),
        findsOneWidget,
      );

      // Select Low (360p) -> updates provider and notifies video backend.
      await tester.tap(find.byKey(const Key('video_quality_option_low')));
      await _pumpFrames(tester, count: 12);
      expect(h.container.read(videoQualityProvider), VideoQuality.low);
      expect(h.video.preferredMaxHeight, 360);

      // Re-opening more menu reflects the updated label.
      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.text('Low (360p)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('player_more_sheet_close')));
      await _pumpFrames(tester, count: 12);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FullScreenPlayerScreen wires song/video per-track offsets to LyricsView and lyrics settings sheet (#392)',
    (tester) async {
      const track = YtmTrack(
        videoId: 'paired_timing_1',
        title: 'Timing Song',
        artist: 'Artist T',
        durationSeconds: 180,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );
      SharedPreferences.setMockInitialValues({
        'lyrics_offset_ms::${track.videoId}': 300,
        LyricsSettingsNotifier.globalOffsetMsKey: 200,
      });

      final h = await _pumpPlayer(
        tester,
        size: const Size(390, 844),
        queue: const [track],
        pairedVideoOffsetMs: 10000,
        lyricsProviders: const [_StaticLyricsProvider()],
      );

      Future<int> readLyricsViewOffset() async {
        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        await _pumpFrames(tester, count: 16);
        final offset = tester
            .widget<LyricsView>(find.byType(LyricsView))
            .offsetMs;
        await tester.fling(
          find.byKey(const Key('drawer_tab_lyrics_btn')),
          const Offset(0, 420),
          1200,
        );
        await _pumpFrames(tester, count: 20);
        return offset;
      }

      // Song mode: global (+200) + song (+300) = +500.
      expect(await readLyricsViewOffset(), 500);

      Future<void> openLyricsSettingsSheet() async {
        await tester.tap(find.byKey(const Key('player_more_btn')));
        await _pumpFrames(tester, count: 12);
        await tester.scrollUntilVisible(
          find.byKey(const Key('player_more_lyrics_settings')),
          120,
          scrollable: find.descendant(
            of: find.byKey(const Key('player_more_sheet')),
            matching: find.byType(Scrollable),
          ),
        );
        await _pumpFrames(tester, count: 6);
        await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
        await _pumpFrames(tester, count: 24);
        await tester.tap(find.byKey(const Key('lyrics_settings_timing_tile')));
        await _pumpFrames(tester, count: 45);
      }

      // The panel stays over the lyrics; close both to return to the player.
      Future<void> closeLyricsSettingsSheet() async {
        await tester.tapAt(const Offset(195, 60));
        await _pumpFrames(tester, count: 12);
        await tester.fling(
          find.byKey(const Key('drawer_tab_lyrics_btn')),
          const Offset(0, 420),
          1200,
        );
        await _pumpFrames(tester, count: 20);
      }

      // Open lyrics settings sheet in song mode.
      await openLyricsSettingsSheet();
      expect(
        tester.widget<Text>(find.byKey(const Key('lyrics_offset_mode'))).data,
        'Adjusting: Song',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('lyrics_offset_value'))).data,
        '+300 ms',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('lyrics_offset_total_summary')))
            .data,
        'Global +200 ms + this track +300 ms = total +500 ms',
      );
      await closeLyricsSettingsSheet();

      // Switch to video mode: inherits song (+300) + global (+200) + auto pairing (-10000) = -9500.
      unawaited(
        h.container
            .read(playerControllerProvider.notifier)
            .setMediaMode(PlayerMediaMode.video),
      );
      await _pumpFrames(tester, count: 40);
      // Fully buffered, so the standing test position is not taken for a
      // stalled video that falls back to audio (#397).
      h.video.simulateBufferedPosition(180000);
      expect(
        h.container.read(playerControllerProvider).usesVideoLyricsTiming,
        isTrue,
      );
      expect(await readLyricsViewOffset(), -9500);

      // Open lyrics settings sheet in video mode and adjust by +10 ms.
      await openLyricsSettingsSheet();
      expect(
        tester.widget<Text>(find.byKey(const Key('lyrics_offset_mode'))).data,
        'Adjusting: Video',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('lyrics_offset_value'))).data,
        '+300 ms',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('lyrics_offset_total_summary')))
            .data,
        'Global +200 ms + this video +300 ms = total +500 ms',
      );

      await tester.tap(find.byKey(const Key('lyrics_offset_plus10')));
      await _pumpFrames(tester, count: 8);
      expect(
        tester.widget<Text>(find.byKey(const Key('lyrics_offset_value'))).data,
        '+310 ms',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('lyrics_offset_ms::${track.videoId}'), 300);
      expect(prefs.getInt('lyrics_video_offset_ms::${track.videoId}'), 310);

      // LyricsView immediately receives the updated video offset (+200 + 310 - 10000 = -9490).
      await closeLyricsSettingsSheet();
      expect(await readLyricsViewOffset(), -9490);

      // Reset video offset to 0 explicitly; song offset stays +300.
      await openLyricsSettingsSheet();
      await tester.tap(find.byKey(const Key('lyrics_offset_reset')));
      await _pumpFrames(tester, count: 8);
      expect(
        tester.widget<Text>(find.byKey(const Key('lyrics_offset_value'))).data,
        '0 ms',
      );
      expect(prefs.getInt('lyrics_offset_ms::${track.videoId}'), 300);
      expect(prefs.getInt('lyrics_video_offset_ms::${track.videoId}'), 0);
      await closeLyricsSettingsSheet();
      expect(await readLyricsViewOffset(), -9800);

      // Switch back to song mode: song offset (+300) + global (+200) = +500.
      unawaited(
        h.container
            .read(playerControllerProvider.notifier)
            .setMediaMode(PlayerMediaMode.song),
      );
      await _pumpFrames(tester, count: 40);
      expect(
        h.container.read(playerControllerProvider).usesVideoLyricsTiming,
        isFalse,
      );
      expect(await readLyricsViewOffset(), 500);
      expect(tester.takeException(), isNull);
    },
  );

  group('lyrics timing panel (#330)', () {
    final panel = find.byKey(const Key('lyrics_timing_sheet'));
    final tile = find.byKey(const Key('lyrics_settings_timing_tile'));
    final lineTiles = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_SyncedLyricsLineTile',
    );

    int activeLine(WidgetTester tester) =>
        ((tester.widget(lineTiles.first) as dynamic).activeIndexListenable
                as ValueListenable<int>)
            .value;

    Rect activeLineRect(WidgetTester tester) => tester.getRect(
      find.byWidgetPredicate(
        (w) =>
            w.runtimeType.toString() == '_SyncedLyricsLineTile' &&
            (w as dynamic).lineIndex == activeLine(tester),
      ),
    );

    Future<void> openSettings(WidgetTester tester) async {
      // The player's button, or the sheet header's while the drawer is open.
      await tester.tap(
        find
            .byWidgetPredicate(
              (w) =>
                  w.key == const Key('player_more_btn') ||
                  w.key == const Key('queue_more_btn') ||
                  w.key == const Key('lyrics_more_btn'),
            )
            .hitTestable()
            .first,
      );
      await _pumpFrames(tester, count: 14);
      await tester.scrollUntilVisible(
        find.byKey(const Key('player_more_lyrics_settings')),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('player_more_sheet')),
          matching: find.byType(Scrollable),
        ),
      );
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
      await _pumpFrames(tester, count: 24);
    }

    Future<void> openPanel(WidgetTester tester) async {
      await openSettings(tester);
      await tester.ensureVisible(tile);
      await _pumpFrames(tester, count: 4);
      await tester.tap(tile);
      await _pumpFrames(tester, count: 90);
      expect(panel, findsOneWidget);
    }

    Future<_Harness> pumpPaused(
      WidgetTester tester,
      Size size, {
      Locale locale = const Locale('en'),
      double textScale = 1.0,
      bool tvMode = false,
    }) async {
      final h = await _pumpPlayer(
        tester,
        size: size,
        queue: const [paired1, paired2],
        lyricsProviders: [_TimedLyricsProvider()],
        viewPadding: const EdgeInsets.only(top: 24, bottom: 20),
        locale: locale,
        textScale: textScale,
        tvMode: tvMode,
      );
      final controller = h.container.read(playerControllerProvider.notifier);
      await controller.togglePlayPause();
      await controller.seekToMs(40500);
      await _pumpFrames(tester, count: 8);
      return h;
    }

    for (final (size, locale, scale) in const [
      (Size(360, 640), Locale('en'), 1.0),
      (Size(390, 844), Locale('en'), 1.0),
      (Size(915, 412), Locale('en'), 1.0),
      (Size(360, 640), Locale('ar'), 1.3),
      (Size(915, 412), Locale('ar'), 1.3),
    ]) {
      testWidgets('keeps the current line above the panel at '
          '${size.width}x${size.height} ${locale.languageCode} x$scale', (
        tester,
      ) async {
        await pumpPaused(tester, size, locale: locale, textScale: scale);
        // The landscape player overflows with large text before the panel is
        // opened (#332); only the panel is checked here.
        if (scale > 1.0) tester.takeException();
        await openPanel(tester);

        final before = activeLine(tester);
        for (var step = 0; step < 2; step++) {
          final view = tester.getRect(find.byType(LyricsView));
          final panelTop = tester.getRect(panel).top;
          final line = activeLineRect(tester);
          expect(line.top, greaterThanOrEqualTo(view.top));
          expect(line.bottom, lessThanOrEqualTo(panelTop));
          final lyrics = tester.widget<LyricsView>(find.byType(LyricsView));
          expect(lyrics.controlsBottomInset, 0);
          final fadeStart = computeLyricsFadeStops(
            height: view.height,
            effectiveBottomInset: lyrics.extraBottomInset,
          )[5];
          // The text itself sits inside the tile's bottom padding. Wrapped
          // large text may reach into the fade, never under the panel.
          if (scale == 1.0) {
            expect(
              line.bottom - 12,
              lessThanOrEqualTo(view.top + view.height * fadeStart + 1),
            );
          }
          if (step == 0) {
            // +2000 ms moves the paused lyrics to the next line at once.
            final context = tester.element(panel);
            await ProviderScope.containerOf(context)
                .read(lyricsSettingsProvider.notifier)
                .setOffsetMs(2000);
            await _pumpFrames(tester, count: 40);
            expect(activeLine(tester), before + 1);
          }
        }

        // Controls keep their tap size, and the background is not dimmed.
        for (final part in const ['minus10', 'plus10', 'reset']) {
          final box = tester.getSize(find.byKey(Key('lyrics_offset_$part')));
          expect(box.height, greaterThanOrEqualTo(kMinTapTarget));
          expect(box.width, greaterThanOrEqualTo(kMinTapTarget));
        }
        final dim = tester
            .widgetList<ColoredBox>(
              find.descendant(
                of: find.byWidgetPredicate(
                  (w) =>
                      w.runtimeType.toString() ==
                      '_SpringBottomSheetRouteContainer',
                ),
                matching: find.byType(ColoredBox),
              ),
            )
            .first;
        expect(dim.color.a, 0);

        await tester.tapAt(Offset(size.width / 2, 40));
        await _pumpFrames(tester, count: 24);
        expect(panel, findsNothing);
        final closed = tester.widget<LyricsView>(find.byType(LyricsView));
        expect(closed.extraBottomInset, 0);
        expect(closed.controlsBottomInset, greaterThan(0));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('opens the full lyrics from the queue and from half-expanded '
        'video lyrics, and closes with the system back', (tester) async {
      final h = await pumpPaused(tester, const Size(390, 844));
      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 50);
      expect(find.byType(LyricsView), findsNothing);
      await openPanel(tester);
      expect(find.byType(LyricsView), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 24);
      expect(panel, findsNothing);
      expect(find.byType(LyricsView), findsOneWidget);

      await tester.fling(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
        const Offset(0, 420),
        1200,
      );
      await _pumpFrames(tester, count: 40);
      unawaited(
        h.container
            .read(playerControllerProvider.notifier)
            .setMediaMode(PlayerMediaMode.video),
      );
      await _pumpFrames(tester, count: 40);
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 50);
      final halfTop = tester.getRect(find.byType(LyricsView)).top;
      await openPanel(tester);
      expect(
        tester.getRect(find.byType(LyricsView)).top,
        lessThan(halfTop - 100),
      );
      expect(
        tester.getRect(panel).top,
        greaterThan(activeLineRect(tester).bottom),
      );
      await tester.fling(panel, const Offset(0, 300), 1200);
      await _pumpFrames(tester, count: 24);
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'follows the next song and closes when it has no synced lyrics',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'lyrics_offset_ms::${paired2.videoId}': 700,
        });
        final h = await pumpPaused(tester, const Size(390, 844));
        final controller = h.container.read(playerControllerProvider.notifier);
        await openPanel(tester);
        await controller.skipToNext();
        await _pumpFrames(tester, count: 30);
        expect(panel, findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('lyrics_offset_value')))
              .data,
          '+700 ms',
        );

        await controller.playTrack(
          paired1.copyWith(videoId: 'plain_song'),
          queue: [paired1.copyWith(videoId: 'plain_song')],
        );
        await _pumpFrames(tester, count: 40);
        expect(panel, findsNothing);
        expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('keeps the lyrics when the screen is rotated', (tester) async {
      SharedPreferences.setMockInitialValues({
        LyricsSettingsNotifier.landscapeLayoutKey: true,
      });
      await pumpPaused(tester, const Size(390, 844));
      await openPanel(tester);
      for (final size in const [Size(844, 390), Size(390, 844)]) {
        tester.view.physicalSize = size;
        await _pumpFrames(tester, count: 60);
        expect(panel, findsOneWidget);
        expect(find.byType(LyricsView), findsOneWidget);
        final view = tester.getRect(find.byType(LyricsView));
        expect(view.top, lessThan(size.height / 2));
        expect(activeLineRect(tester).top, greaterThanOrEqualTo(view.top));
        expect(
          activeLineRect(tester).bottom,
          lessThanOrEqualTo(tester.getRect(panel).top),
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('the settings row is disabled without synced lyrics', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'lyrics_offset_ms::plain_song': -10000,
      });
      final handle = tester.ensureSemantics();
      await _pumpPlayer(
        tester,
        size: const Size(360, 640),
        queue: [paired1.copyWith(videoId: 'plain_song')],
        lyricsProviders: [_TimedLyricsProvider()],
        locale: const Locale('ar'),
        textScale: 1.3,
      );
      await openSettings(tester);
      final value = find.byKey(const Key('lyrics_settings_timing_value'));
      expect(tester.widget<Text>(value).data, '-10000 ms');
      expect(tester.widget<Text>(value).textDirection, TextDirection.ltr);
      expect(
        tester.getSemantics(tile).flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      await tester.tap(tile);
      await _pumpFrames(tester, count: 30);
      expect(panel, findsNothing);
      expect(tile, findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('lyrics_offset_ms::plain_song'), -10000);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('keeps the Unison credit above the panel on TV', (
      tester,
    ) async {
      final h = await pumpPaused(tester, const Size(960, 540), tvMode: true);
      await openPanel(tester);
      await h.container.read(lyricsSettingsProvider.notifier).setOffsetMs(2000);
      await _pumpFrames(tester, count: 40);
      final credit = tester.getRect(find.byType(TvUnisonAttributionBar));
      expect(credit.bottom, lessThanOrEqualTo(tester.getRect(panel).top));
      expect(activeLineRect(tester).bottom, lessThanOrEqualTo(credit.top));
      expect(tester.takeException(), isNull);
    });
  });
}

/// 60 lines of 2 seconds each with a translation; `plain_song` has no timing.
class _TimedLyricsProvider extends _StaticLyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async => LyricsDocument(
    videoId: query.videoId,
    title: query.title,
    artist: query.artist,
    syncLevel: query.videoId == 'plain_song'
        ? LyricsSyncLevel.plain
        : LyricsSyncLevel.line,
    lines: [
      for (var i = 0; i < 60; i++)
        LyricsLine(
          index: i,
          startMs: i * 2000,
          endMs: (i + 1) * 2000,
          text: 'Lyric line $i',
          translation: 'Translated $i',
          spans: const [],
        ),
    ],
    source: LyricsProviderType.unison,
    attribution: const LyricsAttribution(
      providerName: 'Unison',
      providerUrl: 'https://unison.betterlyrics.org',
      submitterDisplayName: 'TestCurator',
      unisonLyricsId: 1,
    ),
  );
}

class _StaticLyricsProvider implements LyricsProvider {
  const _StaticLyricsProvider();

  @override
  LyricsProviderType get type => LyricsProviderType.lrclib;

  @override
  String get displayName => 'LRCLIB';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async => LyricsDocument(
    videoId: query.videoId,
    title: query.title,
    artist: query.artist,
    syncLevel: LyricsSyncLevel.line,
    lines: const [
      LyricsLine(
        index: 0,
        startMs: 1000,
        endMs: 4000,
        text: 'Sample synced lyric line',
        spans: [],
      ),
    ],
    source: LyricsProviderType.lrclib,
  );
}
