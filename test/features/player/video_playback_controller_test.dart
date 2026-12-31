import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/core/platform/web_runtime.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/cast/data/airplay_display_bridge.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/airplay_controller.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/video_surface_view.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_history_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_speed_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

class _FakeVideoYtmClient
    implements YtmApiClient, YtmPairingApi, YtmVideoStreamApi {
  final Map<String, YtmTrackPairing> pairings = {};
  final Map<String, Completer<YtmTrackPairing>> pairingCompleters = {};
  final Map<String, YtmStreamInfo?> videoStreams = {};
  final List<String> resolvedVideoIds = [];
  final List<String> resolvedAudioIds = [];
  Duration? audioExpiresIn;
  Duration? videoExpiresIn;
  final List<String> likedApiCalls = [];
  final List<String> historyStarts = [];
  final List<({double start, double end})> watchTimeReports = [];
  bool failVideoResolution = false;

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async {
    final gate = pairingCompleters[track.videoId];
    if (gate != null) {
      return gate.future;
    }
    return pairings[track.videoId] ??
        (track.isVideoTrack
            ? YtmTrackPairing.videoOnly(track)
            : YtmTrackPairing.songOnly(track));
  }

  @override
  void clearPairingCache() {}

  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    resolvedVideoIds.add(videoId);
    if (failVideoResolution) return null;
    if (videoStreams.containsKey(videoId)) return videoStreams[videoId];
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://video.example/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 1500000,
      durationSeconds: 200,
      durationMs: 200000,
      expiresAt: videoExpiresIn == null
          ? null
          : DateTime.now().add(videoExpiresIn!),
      isHls: true,
      hasVideo: true,
      videoWidth: 1280,
      videoHeight: 720,
    );
  }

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
    resolvedAudioIds.add(videoId);
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://audio.example/$videoId.m4a',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: 180,
      durationMs: 180000,
      expiresAt: audioExpiresIn == null
          ? null
          : DateTime.now().add(audioExpiresIn!),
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
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    historyStarts.add(videoId);
    return YtmPlaybackHistorySession(
      cpn: 'cpn_$videoId',
      credentials: YtmAuthCredentials(
        rawCookie: 'SAPISID=s',
        sapisid: 's',
        savedAt: DateTime.utc(2026, 12, 24),
      ),
      watchtimeUrl: 'https://music.youtube.com/api/stats/watchtime',
    );
  }

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async {
    watchTimeReports.add((start: startSeconds, end: endSeconds));
    return true;
  }

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {
    likedApiCalls.add('$videoId:$liked');
  }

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
}

class _RecordingLyricsProvider implements LyricsProvider {
  final List<String> queriedVideoIds = [];

  @override
  LyricsProviderType get type => LyricsProviderType.lrclib;

  @override
  String get displayName => 'Test LRCLIB';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    queriedVideoIds.add(query.videoId);
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      syncLevel: LyricsSyncLevel.line,
      lines: [
        LyricsLine(
          index: 0,
          startMs: 1000,
          endMs: 4000,
          text: 'Lyrics for ${query.videoId}',
          spans: const [],
        ),
      ],
      source: LyricsProviderType.lrclib,
    );
  }
}

class _SignedInAuthNotifier extends AuthController {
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

class _AlwaysOnHistoryNotifier extends PlaybackHistoryNotifier {
  @override
  bool build() => true;

  @override
  Future<bool> isEnabledAfterLoad() async => true;
}

Future<void> _pumpMicrotasks([int count = 6]) async {
  for (var i = 0; i < count; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const songTrack = YtmTrack(
    videoId: 'atv_song_01',
    title: 'Dawn',
    artist: 'Artist One',
    durationSeconds: 180,
    itemType: YtmItemType.song,
    musicVideoType: YtmMusicVideoType.atv,
  );
  const mvTrack = YtmTrack(
    videoId: 'omv_video_1',
    title: 'Dawn (Official Music Video)',
    artist: 'Artist One',
    durationSeconds: 195,
    itemType: YtmItemType.video,
    musicVideoType: YtmMusicVideoType.omv,
  );
  const ugcTrack = YtmTrack(
    videoId: 'ugc_only_01',
    title: 'Live Clip',
    artist: 'Creator',
    durationSeconds: 150,
    itemType: YtmItemType.video,
    musicVideoType: YtmMusicVideoType.ugc,
  );
  const songTwo = YtmTrack(
    videoId: 'atv_song_02',
    title: 'Noon',
    artist: 'Artist Two',
    durationSeconds: 190,
    itemType: YtmItemType.song,
    musicVideoType: YtmMusicVideoType.atv,
  );
  const mvTwo = YtmTrack(
    videoId: 'omv_video_2',
    title: 'Noon (Official Video)',
    artist: 'Artist Two',
    durationSeconds: 200,
    itemType: YtmItemType.video,
    musicVideoType: YtmMusicVideoType.omv,
  );

  late _FakeVideoYtmClient api;
  late MockAudioBackend audioBackend;
  late MockVideoBackend videoBackend;
  late _RecordingLyricsProvider lyricsProvider;
  late ProviderContainer container;
  late bool isOnline;
  late InMemoryOfflineMediaStore offlineStore;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _FakeVideoYtmClient();
    audioBackend = MockAudioBackend();
    videoBackend = MockVideoBackend();
    lyricsProvider = _RecordingLyricsProvider();
    isOnline = true;
    offlineStore = InMemoryOfflineMediaStore();

    api.pairings[songTrack.videoId] = const YtmTrackPairing.paired(
      songTrack: songTrack,
      videoTrack: mvTrack,
      videoOffsetMs: 10000,
      fromOfficialCounterpart: true,
    );
    api.pairings[mvTrack.videoId] = api.pairings[songTrack.videoId]!;
    api.pairings[songTwo.videoId] = const YtmTrackPairing.paired(
      songTrack: songTwo,
      videoTrack: mvTwo,
      videoOffsetMs: 5000,
      fromOfficialCounterpart: true,
    );

    container = ProviderContainer(
      overrides: [
        ytmInnerTubeClientProvider.overrideWithValue(api),
        audioBackendProvider.overrideWithValue(audioBackend),
        videoBackendProvider.overrideWithValue(videoBackend),
        offlineMediaStoreProvider.overrideWithValue(offlineStore),
        onlineCheckerProvider.overrideWithValue(() async => isOnline),
        authControllerProvider.overrideWith(_SignedInAuthNotifier.new),
        playbackHistoryProvider.overrideWith(_AlwaysOnHistoryNotifier.new),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: [lyricsProvider]),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await audioBackend.dispose();
    await videoBackend.dispose();
  });

  test('web edition stays in song mode through setMediaMode and surface visibility', () async {
    debugIsWebOverride = true;
    addTearDown(() => debugIsWebOverride = null);
    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.playTrack(songTrack, queue: const [songTrack, songTwo]);
    await _pumpMicrotasks();

    var state = container.read(playerControllerProvider);
    expect(state.currentPairing?.kind, YtmTrackMediaKind.paired);
    expect(state.activeMediaMode, PlayerMediaMode.song);

    await ctrl.setMediaMode(PlayerMediaMode.video);
    await _pumpMicrotasks();
    state = container.read(playerControllerProvider);
    expect(state.activeMediaMode, PlayerMediaMode.song);
    expect(state.isUsingVideoBackend, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('player_prefer_video'), isNull);

    await ctrl.setVideoSurfaceVisible(true);
    await _pumpMicrotasks();
    state = container.read(playerControllerProvider);
    expect(state.activeMediaMode, PlayerMediaMode.song);
    expect(state.isUsingVideoBackend, isFalse);
  });

  test('paired song <-> video switches position with offset, updates lyrics offset, keeps single active backend, and propagates video events (A6, A7)', () async {
    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.setVideoSurfaceVisible(true);
    await ctrl.playTrack(songTrack, queue: const [songTrack, songTwo]);
    await _pumpMicrotasks();

    var state = container.read(playerControllerProvider);
    expect(state.currentPairing?.kind, YtmTrackMediaKind.paired);
    expect(state.activeMediaMode, PlayerMediaMode.song);
    expect(state.isUsingVideoBackend, isFalse);
    expect(state.activeVideoLyricsOffsetMs, 0);

    audioBackend.simulatePosition(20000);
    await _pumpMicrotasks();

    // Switch to video: song 20s + 10s intro offset => video 30s.
    await ctrl.setMediaMode(PlayerMediaMode.video);
    await _pumpMicrotasks();

    state = container.read(playerControllerProvider);
    expect(state.activeMediaMode, PlayerMediaMode.video);
    expect(state.isUsingVideoBackend, isTrue);
    expect(state.activeVideoLyricsOffsetMs, -10000);
    expect(audioBackend.status, PlayerPlaybackStatus.paused);
    expect(videoBackend.status, PlayerPlaybackStatus.playing);
    expect(videoBackend.currentPositionMs, 30000);

    // Inactive audio backend events must be ignored while video is active.
    audioBackend.simulatePosition(99000);
    await _pumpMicrotasks();
    expect(container.read(playerPositionNotifierProvider).value, 30000);

    // Active video backend position updates propagate and report watchtime in canonical song coordinates.
    videoBackend.simulatePosition(45000);
    await _pumpMicrotasks();
    expect(container.read(playerPositionNotifierProvider).value, 45000);
    expect(ctrl.currentPlaybackPositionMs, 45000);

    // Switch back to song: video 45s - 10s offset => song 35s.
    await ctrl.setMediaMode(PlayerMediaMode.song);
    await _pumpMicrotasks();

    state = container.read(playerControllerProvider);
    expect(state.activeMediaMode, PlayerMediaMode.song);
    expect(state.isUsingVideoBackend, isFalse);
    expect(state.activeVideoLyricsOffsetMs, 0);
    expect(videoBackend.status, PlayerPlaybackStatus.idle);
    expect(audioBackend.status, PlayerPlaybackStatus.playing);
    expect(audioBackend.currentPositionMs, 35000);

    // Watchtime segment from video playback (30s..45s video => 20s..35s canonical song).
    expect(
      api.watchTimeReports.any(
        (r) => (r.start - 20.0).abs() < 0.2 && (r.end - 35.0).abs() < 0.2,
      ),
      isTrue,
    );
  });

  group('start position (#159)', () {
    const episode = YtmTrack(
      videoId: 'episode_001',
      title: 'Episode',
      artist: 'Host',
      durationSeconds: 180,
      itemType: YtmItemType.video,
      musicVideoType: YtmMusicVideoType.podcastEpisode,
      episodeBrowseId: 'MPEDepisode_001',
    );

    test('carries over to video without an offset', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.setVideoSurfaceVisible(true);
      await ctrl.playTrack(ugcTrack, queue: const [ugcTrack]);
      await _pumpMicrotasks();
      await ctrl.setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks();
      await ctrl.playTrack(
        episode,
        queue: const [episode],
        startPositionMs: 40000,
      );
      await _pumpMicrotasks(12);
      final state = container.read(playerControllerProvider);
      expect(state.isUsingVideoBackend, isTrue);
      expect(state.currentPairing?.kind, YtmTrackMediaKind.videoOnly);
      expect(videoBackend.currentPositionMs, 40000);
    });

    test('watch time starts where playback resumed', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.playTrack(
        episode,
        queue: const [episode],
        startPositionMs: 40000,
      );
      await _pumpMicrotasks();
      // An episode is a video even while the player is collapsed (#207).
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );
      expect(videoBackend.currentPositionMs, 40000);
      videoBackend.simulatePosition(52000);
      await _pumpMicrotasks();
      await ctrl.togglePlayPause();
      await _pumpMicrotasks();
      expect(api.watchTimeReports, hasLength(1));
      expect(api.watchTimeReports.single.start, closeTo(40, 0.2));
      expect(api.watchTimeReports.single.end, closeTo(52, 0.2));
    });
  });

  test(
    'video completion advances queue through unified listener (A7)',
    () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.setVideoSurfaceVisible(true);
      await ctrl.playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();

      await ctrl.setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks();
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      videoBackend.simulateCompleted();
      await _pumpMicrotasks(12);

      final nextState = container.read(playerControllerProvider);
      expect(nextState.currentTrack?.videoId, songTwo.videoId);
      // Global user preference (video) stays active for next paired track.
      expect(nextState.activeMediaMode, PlayerMediaMode.video);
      expect(nextState.isUsingVideoBackend, isTrue);
    },
  );

  test('video-only track toggles video <-> thumbnail gaplessly without restarting video backend (A6)', () async {
    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.setVideoSurfaceVisible(true);
    await ctrl.playTrack(ugcTrack, queue: const [ugcTrack]);
    await _pumpMicrotasks();

    var state = container.read(playerControllerProvider);
    expect(state.currentPairing?.isVideoOnly, isTrue);
    expect(state.activeMediaMode, PlayerMediaMode.video);
    expect(state.isUsingVideoBackend, isTrue);
    final loadsBefore = videoBackend.setSourceCallCount;
    final stopsBefore = videoBackend.stopCallCount;

    await ctrl.setMediaMode(PlayerMediaMode.song);
    await _pumpMicrotasks();
    state = container.read(playerControllerProvider);
    expect(state.activeMediaMode, PlayerMediaMode.song);
    expect(state.isUsingVideoBackend, isTrue);
    expect(videoBackend.setSourceCallCount, loadsBefore);
    expect(videoBackend.stopCallCount, stopsBefore);

    await ctrl.setMediaMode(PlayerMediaMode.video);
    await _pumpMicrotasks();
    expect(
      container.read(playerControllerProvider).activeMediaMode,
      PlayerMediaMode.video,
    );
    expect(videoBackend.setSourceCallCount, loadsBefore);
  });

  test('MV-started paired track converges lyrics, likes, and history to canonical ATV ID (A6)', () async {
    final pairingGate = Completer<YtmTrackPairing>();
    api.pairingCompleters[mvTrack.videoId] = pairingGate;

    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.playTrack(mvTrack, queue: const [mvTrack]);
    await _pumpMicrotasks();

    // Initially OMV lyrics fetched; history waits for OMV pairing resolution.
    expect(lyricsProvider.queriedVideoIds, contains(mvTrack.videoId));
    expect(api.historyStarts, isEmpty);

    pairingGate.complete(api.pairings[songTrack.videoId]!);
    await _pumpMicrotasks(10);

    final state = container.read(playerControllerProvider);
    expect(state.canonicalCurrentTrack?.videoId, songTrack.videoId);
    // Lyrics reloaded against canonical ATV ID.
    expect(lyricsProvider.queriedVideoIds.last, songTrack.videoId);
    // History started once with canonical ATV ID.
    expect(api.historyStarts, [songTrack.videoId]);

    // Likes target canonical ATV ID even when called with MV track.
    await ctrl.toggleLike(mvTrack);
    await _pumpMicrotasks();
    expect(container.read(playerControllerProvider).isCurrentLiked, isTrue);
    expect(
      container.read(playerControllerProvider).likedVideoIds,
      contains(songTrack.videoId),
    );
    expect(api.likedApiCalls, ['${songTrack.videoId}:true']);
  });

  test(
    'video selected while hidden starts without waiting for the surface (A3)',
    () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      // Surface starts hidden (default false).
      await ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks();
      audioBackend.simulatePosition(15000);

      await ctrl.setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.activeMediaMode, PlayerMediaMode.video);
      expect(state.isUsingVideoBackend, isTrue);
      expect(videoBackend.currentPositionMs, 25000);
      expect(audioBackend.status, PlayerPlaybackStatus.paused);
    },
  );

  test('video resolution failure latches for current track without retry loop, next track still uses preference (A7)', () async {
    api.failVideoResolution = true;
    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.setVideoSurfaceVisible(true);
    await ctrl.playTrack(songTrack, queue: const [songTrack, songTwo]);
    await _pumpMicrotasks();

    await ctrl.setMediaMode(PlayerMediaMode.video);
    await _pumpMicrotasks();

    var state = container.read(playerControllerProvider);
    expect(state.isUsingVideoBackend, isFalse);
    expect(state.activeMediaMode, PlayerMediaMode.song);
    expect(state.userPreferredVideoMode, isTrue);
    final attemptsAfterFail = api.resolvedVideoIds.length;

    // Re-toggling surface visibility on same track must not auto-retry loop.
    await ctrl.setVideoSurfaceVisible(false);
    await ctrl.setVideoSurfaceVisible(true);
    await _pumpMicrotasks();
    expect(api.resolvedVideoIds.length, attemptsAfterFail);

    // Next track succeeds once video resolution recovers.
    api.failVideoResolution = false;
    await ctrl.skipToNext();
    await _pumpMicrotasks(10);
    state = container.read(playerControllerProvider);
    expect(state.currentTrack?.videoId, songTwo.videoId);
    expect(state.activeMediaMode, PlayerMediaMode.video);
    expect(state.isUsingVideoBackend, isTrue);
  });

  test('track switch clears previous pairing immediately and discards stale pairing results (A7)', () async {
    final staleGate = Completer<YtmTrackPairing>();
    api.pairingCompleters[songTrack.videoId] = staleGate;

    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.playTrack(songTrack, queue: const [songTrack, songTwo]);
    await _pumpMicrotasks();

    // Switch to songTwo before songTrack pairing completes.
    await ctrl.playTrack(songTwo, queue: const [songTrack, songTwo]);
    // Complete stale pairing for songTrack.
    staleGate.complete(api.pairings[songTrack.videoId]!);
    await _pumpMicrotasks(8);

    final state = container.read(playerControllerProvider);
    expect(state.currentTrack?.videoId, songTwo.videoId);
    expect(state.currentPairing?.canonicalTrack.videoId, songTwo.videoId);

    // clearQueueAndStop immediately clears pairing and stops video backend.
    await ctrl.clearQueueAndStop();
    final cleared = container.read(playerControllerProvider);
    expect(cleared.currentPairing, isNull);
    expect(cleared.isUsingVideoBackend, isFalse);
    expect(cleared.activeMediaMode, PlayerMediaMode.song);
  });

  test('suspendForStation, skipToPrevious, and playbackSpeed use active video backend (A7)', () async {
    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.setVideoSurfaceVisible(true);
    await ctrl.playTrack(songTrack, queue: const [songTrack, songTwo]);
    await _pumpMicrotasks();

    await ctrl.setMediaMode(PlayerMediaMode.video);
    await _pumpMicrotasks();

    // Playback speed propagates to both audio and video backends.
    await container.read(playbackSpeedProvider.notifier).setSpeed(1.5);
    expect(audioBackend.speed, 1.5);
    expect(videoBackend.speed, 1.5);

    // skipToPrevious > 3s restarts current track using video backend position.
    videoBackend.simulatePosition(25000);
    await ctrl.skipToPrevious();
    expect(videoBackend.currentPositionMs, 0);

    // suspendForStation converts video position back to canonical song coordinate.
    videoBackend.simulatePosition(35000);
    await ctrl.suspendForStation();
    final suspended = container.read(playerControllerProvider);
    expect(suspended.isUsingVideoBackend, isFalse);
    expect(suspended.positionMs, 25000);
    expect(videoBackend.status, PlayerPlaybackStatus.idle);
  });

  test('switchPlaybackTarget stops video backend, flushes canonical watchtime, and resumes audio at song position (A7)', () async {
    final ctrl = container.read(playerControllerProvider.notifier);
    await ctrl.setVideoSurfaceVisible(true);
    await ctrl.playTrack(songTrack, queue: const [songTrack]);
    await _pumpMicrotasks();

    audioBackend.simulatePosition(12000);
    await ctrl.setMediaMode(PlayerMediaMode.video);
    await _pumpMicrotasks();
    expect(
      container.read(playerControllerProvider).isUsingVideoBackend,
      isTrue,
    );

    videoBackend.simulatePosition(32000);
    await _pumpMicrotasks();

    var selected = false;
    await ctrl.switchPlaybackTarget(
      select: () {
        selected = true;
      },
      resume: false,
    );
    await _pumpMicrotasks();

    expect(selected, isTrue);
    final after = container.read(playerControllerProvider);
    expect(after.isUsingVideoBackend, isFalse);
    expect(after.positionMs, 22000);
    expect(videoBackend.status, PlayerPlaybackStatus.idle);
    expect(
      api.watchTimeReports.any(
        (r) => (r.start - 12.0).abs() < 0.2 && (r.end - 22.0).abs() < 0.2,
      ),
      isTrue,
    );
  });

  group('seamless surface and mode changes (#207)', () {
    PlayerQueueState read() => container.read(playerControllerProvider);
    PlayerController ctrl() =>
        container.read(playerControllerProvider.notifier);

    Future<void> startVideo() async {
      await ctrl().setVideoSurfaceVisible(true);
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      await ctrl().setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks();
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
    }

    test('hiding and showing the surface keeps the same stream (A1)', () async {
      await startVideo();
      videoBackend.simulatePosition(42000);
      final loads = videoBackend.setSourceCallCount;
      final stops = videoBackend.stopCallCount;
      final audioPlays = audioBackend.playCallCount;

      await ctrl().setVideoSurfaceVisible(false);
      await _pumpMicrotasks();
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
      await ctrl().setVideoSurfaceVisible(true);
      await _pumpMicrotasks();

      expect(videoBackend.setSourceCallCount, loads);
      expect(videoBackend.stopCallCount, stops);
      expect(audioBackend.playCallCount, audioPlays);
      expect(videoBackend.currentPositionMs, 42000);
    });

    test('a paused video stays paused when hidden and shown (A2)', () async {
      await startVideo();
      await ctrl().togglePlayPause();
      await _pumpMicrotasks();
      final plays = videoBackend.playCallCount;
      final audioPlays = audioBackend.playCallCount;
      await ctrl().setVideoSurfaceVisible(false);
      await ctrl().setVideoSurfaceVisible(true);
      await _pumpMicrotasks();
      expect(read().status, PlayerPlaybackStatus.paused);
      expect(read().isUsingVideoBackend, isTrue);
      expect(videoBackend.playCallCount, plays);
      expect(audioBackend.playCallCount, audioPlays);
    });

    test('song to video starts where the song has got to (A4)', () async {
      await ctrl().setVideoSurfaceVisible(true);
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      audioBackend.simulatePosition(15000);
      videoBackend.loadGate = Completer<void>();

      unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
      await _pumpMicrotasks();
      audioBackend.simulatePosition(18000);
      videoBackend.loadGate!.complete();
      await _pumpMicrotasks(20);

      expect(read().isUsingVideoBackend, isTrue);
      expect(videoBackend.currentPositionMs, 28000);
      expect(audioBackend.status, PlayerPlaybackStatus.paused);
    });

    /// Advances whichever mock is playing in real time and records whether both
    /// ever play together.
    bool Function() runClock() {
      var both = false;
      final timer = Timer.periodic(const Duration(milliseconds: 10), (_) {
        final audio = audioBackend.status == PlayerPlaybackStatus.playing;
        final video = videoBackend.status == PlayerPlaybackStatus.playing;
        if (audio && video) both = true;
        if (audio) {
          audioBackend.simulatePosition(audioBackend.currentPositionMs + 10);
        }
        if (video) {
          videoBackend.simulatePosition(videoBackend.currentPositionMs + 10);
        }
      });
      final subs = [
        for (final stream in [
          audioBackend.stateStream,
          videoBackend.stateStream,
        ])
          stream.listen((_) {
            if (audioBackend.status == PlayerPlaybackStatus.playing &&
                videoBackend.status == PlayerPlaybackStatus.playing) {
              both = true;
            }
          }),
      ];
      addTearDown(() {
        timer.cancel();
        for (final sub in subs) {
          unawaited(sub.cancel());
        }
      });
      return () => both;
    }

    void useLead(int ms) {
      PlayerController.handoffLead = Duration(milliseconds: ms);
      addTearDown(() => PlayerController.handoffLead = Duration.zero);
    }

    Future<void> ms(int value) =>
        Future<void>.delayed(Duration(milliseconds: value));

    int audioResolves() =>
        api.resolvedAudioIds.where((id) => id == songTrack.videoId).length;
    int videoResolves() =>
        api.resolvedVideoIds.where((id) => id == mvTrack.videoId).length;

    test(
      'both directions line up while the old stream plays (A4, A5)',
      () async {
        useLead(80);
        await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
        await _pumpMicrotasks();
        audioBackend.simulatePosition(15000);
        final bothPlayed = runClock();

        unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
        await ms(400);
        expect(read().isUsingVideoBackend, isTrue);
        expect(read().isPlaying, isTrue);
        expect(
          videoBackend.currentPositionMs -
              audioBackend.currentPositionMs -
              10000,
          greaterThan(0),
        );
        // The song stopped where the video took over, not where loading began.
        expect(audioBackend.currentPositionMs, greaterThanOrEqualTo(15080));

        audioBackend.loadGate = Completer<void>();
        final before = videoBackend.currentPositionMs;
        unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
        await ms(150);
        // Still loading: the video goes on and the button has already changed.
        expect(read().activeMediaMode, PlayerMediaMode.song);
        expect(read().isUsingVideoBackend, isTrue);
        expect(videoBackend.currentPositionMs, greaterThan(before));
        audioBackend.loadGate!.complete();
        await ms(400);
        expect(read().isUsingVideoBackend, isFalse);
        expect(read().isPlaying, isTrue);
        expect(videoBackend.status, PlayerPlaybackStatus.idle);
        expect(bothPlayed(), isFalse);
      },
    );

    test('the button changes at once in both directions (A6)', () async {
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      videoBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
      expect(read().activeMediaMode, PlayerMediaMode.video);
      videoBackend.loadGate!.complete();
      await _pumpMicrotasks(20);
      audioBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
      expect(read().activeMediaMode, PlayerMediaMode.song);
      audioBackend.loadGate!.complete();
      await _pumpMicrotasks(20);
    });

    test('a pause while loading stays paused after the change (A7)', () async {
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      videoBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
      await _pumpMicrotasks();
      await ctrl().togglePlayPause();
      videoBackend.loadGate!.complete();
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().status, PlayerPlaybackStatus.paused);
      expect(videoBackend.playCallCount, 0);

      // The other way round, with a remote pause.
      await ctrl().togglePlayPause();
      await _pumpMicrotasks();
      final audioPlays = audioBackend.playCallCount;
      audioBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
      await _pumpMicrotasks();
      audioBackend.simulatePauseRequest();
      await _pumpMicrotasks();
      audioBackend.loadGate!.complete();
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().status, PlayerPlaybackStatus.paused);
      expect(audioBackend.playCallCount, audioPlays);
    });

    for (final toVideo in [true, false]) {
      test('a pause before ${toVideo ? 'the video' : 'the song'} sounds is '
          'not taken for play (A7)', () async {
        if (toVideo) {
          await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
          await _pumpMicrotasks();
          videoBackend.playStartFailuresRemaining = 1;
        } else {
          await startVideo();
          audioBackend.playStartFailuresRemaining = 1;
        }
        await ctrl().setMediaMode(
          toVideo ? PlayerMediaMode.video : PlayerMediaMode.song,
        );
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, toVideo);
        expect(read().status, PlayerPlaybackStatus.loading);
        final videoPlays = videoBackend.playCallCount;
        final audioPlays = audioBackend.playCallCount;

        // A remote play asks for what is already on its way.
        if (toVideo) {
          audioBackend.simulateRemotePlayRequest();
          await _pumpMicrotasks();
          expect(read().status, PlayerPlaybackStatus.loading);
          expect(videoBackend.playCallCount, videoPlays);
        }

        await ctrl().togglePlayPause();
        await _pumpMicrotasks();
        expect(read().status, PlayerPlaybackStatus.paused);
        expect(videoBackend.playCallCount, videoPlays);
        expect(audioBackend.playCallCount, audioPlays);

        await ctrl().togglePlayPause();
        await _pumpMicrotasks();
        expect(read().isPlaying, isTrue);
      });
    }

    test('a seek while loading moves the meeting point (A7)', () async {
      await startVideo();
      audioBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
      await _pumpMicrotasks();
      await ctrl().seekToMs(90000);
      expect(videoBackend.currentPositionMs, 90000);
      audioBackend.loadGate!.complete();
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isFalse);
      expect(audioBackend.currentPositionMs, 80000);
    });

    test('pressing the other button again keeps the old stream (A7)', () async {
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      videoBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
      await _pumpMicrotasks();
      await ctrl().setMediaMode(PlayerMediaMode.song);
      videoBackend.loadGate!.complete();
      videoBackend.loadGate = null;
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().isPlaying, isTrue);
      expect(videoBackend.playCallCount, 0);

      await ctrl().setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isTrue);
      final stops = videoBackend.stopCallCount;
      final audioPlays = audioBackend.playCallCount;
      audioBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
      await _pumpMicrotasks();
      await ctrl().setMediaMode(PlayerMediaMode.video);
      audioBackend.loadGate!.complete();
      await _pumpMicrotasks(20);
      expect(read().activeMediaMode, PlayerMediaMode.video);
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
      expect(videoBackend.stopCallCount, stops);
      expect(audioBackend.playCallCount, audioPlays);
    });

    test('a skip while loading only plays the next track (A3, A7)', () async {
      await startVideo();
      audioBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
      await _pumpMicrotasks();
      unawaited(ctrl().skipToNext());
      await _pumpMicrotasks();
      audioBackend.loadGate!.complete();
      audioBackend.loadGate = null;
      await _pumpMicrotasks(30);
      expect(read().currentTrack?.videoId, songTwo.videoId);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().isPlaying, isTrue);
      expect(audioBackend.lastLoadedUrl, contains(songTwo.videoId));
      expect(videoBackend.status, PlayerPlaybackStatus.idle);
    });

    test('the end of the video while the song loads goes on (A7)', () async {
      await startVideo();
      audioBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
      await _pumpMicrotasks();
      videoBackend.simulateCompleted();
      await _pumpMicrotasks();
      audioBackend.loadGate!.complete();
      audioBackend.loadGate = null;
      await _pumpMicrotasks(30);
      expect(read().currentTrack?.videoId, songTwo.videoId);
      expect(read().isPlaying, isTrue);
    });

    test(
      'the lock screen stays with the video until the change (A8)',
      () async {
        await startVideo();
        audioBackend.loadGate = Completer<void>();
        unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
        await _pumpMicrotasks();
        audioBackend.loadGate!.complete();
        // Loading over the running video must not take the media session.
        expect(audioBackend.externalPlaybackActive, isTrue);
        audioBackend.simulateRemoteSeekRequest(50000);
        await _pumpMicrotasks(20);
        expect(audioBackend.lastKeepExternalPlayback, isTrue);
        // Preparing the song behind the video never requests eager
        // play (#263).
        expect(audioBackend.lastEagerPlay, isFalse);
        expect(audioBackend.externalPlaybackActive, isFalse);
        expect(audioBackend.currentPositionMs, 40000);
      },
    );

    test(
      'a stream that stands still is not waited for forever (A12)',
      () async {
        useLead(40);
        await startVideo();
        videoBackend.simulatePosition(60000);
        await _pumpMicrotasks();
        unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
        await ms(300);
        expect(read().isUsingVideoBackend, isTrue);
        await ms(1700);
        expect(read().isUsingVideoBackend, isFalse);
        expect(read().isPlaying, isTrue);
        expect(audioBackend.currentPositionMs, 50000);
      },
    );

    test('repeated toggles reuse the resolved streams (#264)', () async {
      await startVideo();
      final audioBaseline = audioResolves();
      expect(videoResolves(), 1);

      for (final mode in [
        PlayerMediaMode.song,
        PlayerMediaMode.video,
        PlayerMediaMode.song,
        PlayerMediaMode.video,
      ]) {
        await ctrl().setMediaMode(mode);
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, mode == PlayerMediaMode.video);
      }
      expect(audioResolves(), audioBaseline);
      expect(videoResolves(), 1);
    });

    test(
      'streams expiring before the track ends resolve again (#264)',
      () async {
        api.audioExpiresIn = const Duration(seconds: 90);
        api.videoExpiresIn = const Duration(seconds: 90);
        await startVideo();
        final audioBaseline = audioResolves();
        final videoBaseline = videoResolves();

        await ctrl().setMediaMode(PlayerMediaMode.song);
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, isFalse);
        expect(audioResolves(), audioBaseline + 1);

        await ctrl().setMediaMode(PlayerMediaMode.video);
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, isTrue);
        expect(videoResolves(), videoBaseline + 1);
      },
    );

    test(
      'a reused video stream that fails resolves once more (#264)',
      () async {
        await startVideo();
        await ctrl().setMediaMode(PlayerMediaMode.song);
        await _pumpMicrotasks(20);
        final videoResolves = api.resolvedVideoIds
            .where((id) => id == mvTrack.videoId)
            .length;

        videoBackend.failNextLoad = true;
        await ctrl().setMediaMode(PlayerMediaMode.video);
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, isTrue);
        expect(read().isPlaying, isTrue);
        expect(
          api.resolvedVideoIds.where((id) => id == mvTrack.videoId).length,
          videoResolves + 1,
        );
      },
    );

    test('a quality change while video plays resolves again (#264)', () async {
      await startVideo();
      await container
          .read(videoQualityProvider.notifier)
          .setQuality(VideoQuality.low);
      await _pumpMicrotasks(10);
      await ctrl().setMediaMode(PlayerMediaMode.song);
      await _pumpMicrotasks(20);
      await ctrl().setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isTrue);
      expect(videoResolves(), 2);

      await ctrl().setMediaMode(PlayerMediaMode.song);
      await _pumpMicrotasks(20);
      videoBackend.loadGate = Completer<void>();
      unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
      await _pumpMicrotasks();
      await container
          .read(videoQualityProvider.notifier)
          .setQuality(VideoQuality.standard);
      videoBackend.loadGate!.complete();
      videoBackend.loadGate = null;
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isTrue);
      await ctrl().setMediaMode(PlayerMediaMode.song);
      await _pumpMicrotasks(20);
      await ctrl().setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks(20);
      expect(videoResolves(), 3);
    });

    test(
      'a slow seek to video lines up without a long lead wait (#264)',
      () async {
        useLead(40);
        await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
        await _pumpMicrotasks();
        audioBackend.simulatePosition(15000);
        runClock();
        videoBackend.seekDelays.addAll([
          const Duration(milliseconds: 200),
          Duration.zero,
        ]);

        final started = DateTime.now();
        unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
        while (!read().isUsingVideoBackend &&
            DateTime.now().difference(started).inMilliseconds < 900) {
          await ms(10);
        }
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        expect(read().isUsingVideoBackend, isTrue);
        expect(elapsed, lessThan(650));
        final drift =
            videoBackend.currentPositionMs -
            audioBackend.currentPositionMs -
            10000;
        expect(drift.abs(), lessThanOrEqualTo(80));
      },
    );

    test(
      'a slower corrective seek to song does not seek again (#264)',
      () async {
        useLead(40);
        await startVideo();
        videoBackend.simulatePosition(60000);
        await _pumpMicrotasks();
        runClock();
        final seeks = audioBackend.seekCallCount;
        audioBackend.seekDelays.addAll([
          const Duration(milliseconds: 150),
          const Duration(milliseconds: 300),
        ]);

        final started = DateTime.now();
        unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
        while (read().isUsingVideoBackend &&
            DateTime.now().difference(started).inMilliseconds < 1200) {
          await ms(10);
        }
        final elapsed = DateTime.now().difference(started).inMilliseconds;
        expect(read().isUsingVideoBackend, isFalse);
        expect(elapsed, lessThan(800));
        expect(audioBackend.seekCallCount, seeks + 2);
        expect(audioBackend.currentPositionMs, inInclusiveRange(50150, 50750));
      },
    );

    test('a pause during the corrective seek stays paused (#264)', () async {
      useLead(40);
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      audioBackend.simulatePosition(15000);
      runClock();
      final seeks = videoBackend.seekCallCount;
      videoBackend.seekDelays.addAll([
        const Duration(milliseconds: 200),
        const Duration(milliseconds: 200),
      ]);

      unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
      for (var i = 0; i < 100 && videoBackend.seekCallCount < seeks + 2; i++) {
        audioBackend.simulatePosition(audioBackend.currentPositionMs + 500);
        await ms(20);
      }
      expect(videoBackend.seekCallCount, seeks + 2);
      await ctrl().togglePlayPause();
      await ms(700);
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().status, PlayerPlaybackStatus.paused);
      expect(videoBackend.playCallCount, 0);
    });

    test(
      'cancelling during the corrective seek keeps the cache (#264)',
      () async {
        useLead(40);
        await startVideo();
        await ctrl().setMediaMode(PlayerMediaMode.song);
        await _pumpMicrotasks(20);
        audioBackend.simulatePosition(15000);
        runClock();
        final seeks = videoBackend.seekCallCount;
        final videoPlays = videoBackend.playCallCount;
        videoBackend.seekDelays.addAll([
          const Duration(milliseconds: 200),
          const Duration(milliseconds: 200),
        ]);

        unawaited(ctrl().setMediaMode(PlayerMediaMode.video));
        for (
          var i = 0;
          i < 100 && videoBackend.seekCallCount < seeks + 2;
          i++
        ) {
          audioBackend.simulatePosition(audioBackend.currentPositionMs + 500);
          await ms(20);
        }
        expect(videoBackend.seekCallCount, seeks + 2);
        await ctrl().setMediaMode(PlayerMediaMode.song);
        await ms(600);
        expect(read().isUsingVideoBackend, isFalse);
        expect(read().isPlaying, isTrue);
        expect(videoBackend.playCallCount, videoPlays);

        await ctrl().setMediaMode(PlayerMediaMode.video);
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, isTrue);
        expect(
          api.resolvedVideoIds.where((id) => id == mvTrack.videoId).length,
          1,
        );
      },
    );

    test('a late error of the prepared song falls back (A13, A15)', () async {
      useLead(200);
      await startVideo();
      final loads = audioBackend.setSourceCallCount;
      unawaited(ctrl().setMediaMode(PlayerMediaMode.song));
      await ms(60);
      expect(read().isUsingVideoBackend, isTrue);
      audioBackend.simulateError(
        const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
      );
      await ms(100);
      // The failure ended the preparation; the normal acquisition loaded again.
      expect(audioBackend.setSourceCallCount, loads + 2);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().isPlaying, isTrue);
    });

    test('late events of the old stream change nothing (A13)', () async {
      await startVideo();
      await ctrl().setMediaMode(PlayerMediaMode.song);
      await _pumpMicrotasks(20);
      videoBackend
        ..simulateCompleted()
        ..simulateError(
          const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
        );
      await _pumpMicrotasks(20);
      expect(read().currentTrack?.videoId, songTrack.videoId);
      expect(read().isPlaying, isTrue);
      expect(read().errorMessage, isNull);
    });

    test('a failed video load keeps the song playing (A7)', () async {
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      final pauses = audioBackend.pauseCallCount;
      videoBackend.failNextLoad = true;
      await ctrl().setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().activeMediaMode, PlayerMediaMode.song);
      expect(read().isPlaying, isTrue);
      expect(audioBackend.pauseCallCount, pauses);
      // The choice itself is kept for the next track.
      expect(read().userPreferredVideoMode, isTrue);
    });

    for (final toVideo in [true, false]) {
      test('a station or cast takes over while loading '
          '${toVideo ? 'the video' : 'the song'} (A14)', () async {
        if (toVideo) {
          await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
          await _pumpMicrotasks();
        } else {
          await startVideo();
        }
        final videoGate = videoBackend.loadGate = Completer<void>();
        final audioGate = audioBackend.loadGate = Completer<void>();
        unawaited(
          ctrl().setMediaMode(
            toVideo ? PlayerMediaMode.video : PlayerMediaMode.song,
          ),
        );
        await _pumpMicrotasks();
        final videoPlays = videoBackend.playCallCount;
        final audioPlays = audioBackend.playCallCount;
        await ctrl().suspendForStation();
        videoGate.complete();
        audioGate.complete();
        await _pumpMicrotasks(20);
        expect(read().status, PlayerPlaybackStatus.paused);
        expect(read().isUsingVideoBackend, isFalse);
        expect(videoBackend.playCallCount, videoPlays);
        expect(audioBackend.playCallCount, audioPlays);
        expect(audioBackend.externalPlaybackActive, isFalse);
      });
    }

    test(
      'quality drops only while the full-size video is hidden (A10)',
      () async {
        await startVideo();
        expect(videoBackend.reducedQuality, isFalse);
        await ctrl().setVideoSurfaceVisible(false);
        expect(videoBackend.reducedQuality, isFalse);
        await ms(2100);
        expect(videoBackend.reducedQuality, isTrue);
        await ctrl().setVideoSurfaceVisible(true);
        expect(videoBackend.reducedQuality, isFalse);
      },
    );

    test('user video quality updates backend immediately, survives collapse/expand and track switch (#210)', () async {
      await startVideo();
      expect(videoBackend.preferredMaxHeight, isNull);
      expect(videoBackend.lastPreferredApplyNow, isFalse);

      // Changing quality mid-playback notifies the backend with applyNow: true.
      await container
          .read(videoQualityProvider.notifier)
          .setQuality(VideoQuality.standard);
      await _pumpMicrotasks(10);
      expect(videoBackend.preferredMaxHeight, 720);
      expect(videoBackend.lastPreferredApplyNow, isTrue);

      // Collapsing to mini-player and expanding keeps preferredMaxHeight intact.
      await ctrl().setVideoSurfaceVisible(false);
      await ms(2100);
      expect(videoBackend.reducedQuality, isTrue);
      expect(videoBackend.preferredMaxHeight, 720);
      await ctrl().setVideoSurfaceVisible(true);
      expect(videoBackend.reducedQuality, isFalse);
      expect(videoBackend.preferredMaxHeight, 720);

      // Track switch re-applies saved preference with applyNow: false before setVideoSource.
      await ctrl().playTrack(songTwo, queue: const [songTwo]);
      await _pumpMicrotasks(20);
      expect(videoBackend.preferredMaxHeight, 720);
      expect(videoBackend.lastPreferredApplyNow, isFalse);

      // Stream recovery also preserves preference with applyNow: false.
      videoBackend.simulateError(
        const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
      );
      await _pumpMicrotasks(20);
      expect(videoBackend.preferredMaxHeight, 720);
      expect(videoBackend.lastPreferredApplyNow, isFalse);
    });

    test(
      'the last mode is kept for new playbacks and restarts (A11)',
      () async {
        await startVideo();
        await ctrl().playTrack(songTwo, queue: const [songTwo]);
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, isTrue);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('player_prefer_video'), isTrue);

        container.invalidate(playerControllerProvider);
        read();
        await _pumpMicrotasks(20);
        expect(read().userPreferredVideoMode, isTrue);
        await ctrl().playTrack(songTrack, queue: const [songTrack]);
        await _pumpMicrotasks(20);
        expect(read().isUsingVideoBackend, isTrue);
        await ctrl().setMediaMode(PlayerMediaMode.song);
        await _pumpMicrotasks(20);
        expect(prefs.getBool('player_prefer_video'), isFalse);
      },
    );

    test('a video-only track hands its mode to the next track (A11)', () async {
      await ctrl().playTrack(ugcTrack, queue: const [ugcTrack, songTwo]);
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isTrue);
      await ctrl().skipToNext();
      await _pumpMicrotasks(20);
      expect(read().currentTrack?.videoId, songTwo.videoId);
      expect(read().isUsingVideoBackend, isTrue);
    });
  });

  group('a video that stops at the end of its buffer (#397)', () {
    PlayerQueueState read() => container.read(playerControllerProvider);
    PlayerController ctrl() =>
        container.read(playerControllerProvider.notifier);
    late Duration uptime;
    late DateTime wall;

    /// Lets [seconds] pass, with a check in each of them.
    void wait(int seconds) {
      for (var i = 0; i < seconds; i++) {
        uptime += const Duration(seconds: 1);
        wall = wall.add(const Duration(seconds: 1));
        ctrl().checkVideoStall();
      }
    }

    void getStuck(PlayerPlaybackStatus status, {int positionMs = 60000}) {
      videoBackend
        ..simulatePosition(positionMs)
        ..simulateBufferedPosition(positionMs + 300)
        ..simulateStateOnly(status);
    }

    Future<void> startVideo() async {
      uptime = Duration.zero;
      wall = DateTime(2026, 12, 30);
      ctrl()
        ..monotonicNow = (() => uptime)
        ..clock = (() => wall)
        ..videoStallCheckInterval = const Duration(days: 1);
      await ctrl().setVideoSurfaceVisible(true);
      await ctrl().playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      await ctrl().setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks();
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
      wait(1);
      DeviceLog.clearForTest();
    }

    for (final (status, seconds) in [
      (PlayerPlaybackStatus.playing, 4),
      (PlayerPlaybackStatus.paused, 4),
      (PlayerPlaybackStatus.loading, 8),
    ]) {
      test(
        'goes on from the same place when stuck in ${status.name}',
        () async {
          await startVideo();
          final loads = videoBackend.setSourceCallCount;
          getStuck(status);
          await _pumpMicrotasks();
          wait(seconds);
          await _pumpMicrotasks(12);
          expect(videoBackend.setSourceCallCount, loads);
          wait(1);
          await _pumpMicrotasks(12);
          expect(videoBackend.setSourceCallCount, loads + 1);
          expect(videoBackend.currentPositionMs, 60000);
          expect(read().isUsingVideoBackend, isTrue);
          expect(read().isPlaying, isTrue);
          expect(read().isLoadingStream, isFalse);

          final log = DeviceLog.dump();
          expect(log, contains('video buffer stall detected'));
          expect(log, contains('pos=60000 buffered=60300'));
          for (final secret in [mvTrack.videoId, songTrack.videoId, 'Dawn']) {
            expect(
              log.split('\n').where((l) => l.contains('stall detected')).single,
              isNot(contains(secret)),
            );
          }
        },
      );
    }

    test('the timer runs while the video is meant to play', () async {
      await startVideo();
      await ctrl().togglePlayPause();
      await _pumpMicrotasks();
      ctrl()
        ..videoStallCheckInterval = const Duration(milliseconds: 1)
        // Every look at the clock takes a while.
        ..monotonicNow = () => uptime += const Duration(milliseconds: 500);
      await ctrl().togglePlayPause();
      final loads = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.playing);
      for (
        var i = 0;
        i < 200 && videoBackend.setSourceCallCount == loads;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(videoBackend.setSourceCallCount, loads + 1);
    });

    test('a second stall goes on with the audio of the song', () async {
      await startVideo();
      getStuck(PlayerPlaybackStatus.playing);
      wait(5);
      await _pumpMicrotasks(12);
      final loads = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.playing, positionMs: 80000);
      wait(6);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().userPreferredVideoMode, isTrue);
      expect(read().isPlaying, isTrue);
      expect(audioBackend.currentPositionMs, 70000);

      // The next song starts with a clean count.
      await ctrl().skipToNext();
      await _pumpMicrotasks(12);
      expect(read().isUsingVideoBackend, isTrue);
      final next = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.playing);
      wait(6);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, next + 1);
      expect(read().isUsingVideoBackend, isTrue);
    });

    test('other recoveries do not use up the one of a stall', () async {
      await startVideo();
      videoBackend.simulateError(
        const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
      );
      await _pumpMicrotasks(12);
      expect(read().isPlaying, isTrue);
      final loads = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.playing);
      wait(6);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads + 1);
      expect(read().isUsingVideoBackend, isTrue);
    });

    test('pressing play while it is stuck does not switch this off', () async {
      await startVideo();
      final loads = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.loading);
      await _pumpMicrotasks();
      wait(3);
      videoBackend.playStartFailuresRemaining = 1;
      await ctrl().togglePlayPause();
      wait(6);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads + 1);
      expect(read().isPlaying, isTrue);
    });

    test('works in the background and after coming back', () async {
      await startVideo();
      ctrl().setAppForeground(false);
      var loads = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.playing);
      wait(6);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads + 1);
      expect(read().isPlaying, isTrue);

      // A new song, paused by the OS while away.
      ctrl().setAppForeground(true);
      await ctrl().skipToNext();
      await _pumpMicrotasks(12);
      ctrl().setAppForeground(false);
      getStuck(PlayerPlaybackStatus.paused);
      await _pumpMicrotasks();
      loads = videoBackend.setSourceCallCount;
      videoBackend.playStartFailuresRemaining = 1;
      ctrl().setAppForeground(true);
      wait(10);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads + 1);
      expect(read().isPlaying, isTrue);
    });

    test('the time the device slept does not count', () async {
      await startVideo();
      final loads = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.playing);
      wait(3);
      // Only the wall clock goes on in deep sleep.
      wall = wall.add(const Duration(minutes: 5));
      wait(4);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads);
    });

    final stops = <String, Future<void> Function()>{
      'a user pause': () => ctrl().togglePlayPause(),
      'a remote pause': () async => audioBackend.simulatePauseRequest(),
      'an interruption': () async =>
          audioBackend.simulateInterruptionPauseBegin(),
      'the sleep timer': () async {
        ctrl().setSleepTimer(const Duration(milliseconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      },
      'another app on Android': () async {
        videoBackend
          ..handlesAudioFocus = true
          ..simulateStateOnly(PlayerPlaybackStatus.paused);
      },
      'a seek': () => ctrl().seekToMs(60000),
      'the end': () async => videoBackend.simulatePosition(198000),
      'enough buffer': () async => videoBackend.simulateBufferedPosition(90000),
    };
    for (final MapEntry(key: name, value: stop) in stops.entries) {
      test('$name is not taken for a stall', () async {
        await startVideo();
        getStuck(PlayerPlaybackStatus.playing);
        await stop();
        await _pumpMicrotasks(12);
        final loads = videoBackend.setSourceCallCount;
        final plays = videoBackend.playCallCount + audioBackend.playCallCount;
        // The grace after a seek is only three seconds.
        wait(name == 'a seek' ? 5 : 20);
        await _pumpMicrotasks(12);
        expect(videoBackend.setSourceCallCount, loads);
        expect(videoBackend.playCallCount + audioBackend.playCallCount, plays);
      });
    }

    for (final videoFails in [false, true]) {
      final result = videoFails ? 'the audio' : 'the video';
      test('a pause while recovering keeps $result silent, play starts '
          'it', () async {
        await startVideo();
        getStuck(PlayerPlaybackStatus.playing);
        await _pumpMicrotasks();
        final gate = videoBackend.loadGate = Completer<void>();
        wait(5);
        await _pumpMicrotasks(12);
        expect(read().status, PlayerPlaybackStatus.loading);
        final plays = videoBackend.playCallCount + audioBackend.playCallCount;
        await ctrl().togglePlayPause();
        expect(read().status, PlayerPlaybackStatus.paused);
        expect(read().isLoadingStream, isFalse);

        if (videoFails) {
          gate.completeError(StateError('load'));
        } else {
          gate.complete();
        }
        videoBackend.loadGate = null;
        await _pumpMicrotasks(20);
        expect(videoBackend.playCallCount + audioBackend.playCallCount, plays);
        expect(read().isUsingVideoBackend, !videoFails);
        expect(read().status, PlayerPlaybackStatus.paused);
        expect(read().isLoadingStream, isFalse);

        wait(3);
        await ctrl().togglePlayPause();
        await _pumpMicrotasks(12);
        expect(read().isPlaying, isTrue);
      });
    }

    test('a paused recovery stays silent when the downloaded song does not '
        'load either', () async {
      await offlineStore.saveTrack(
        record: DownloadedTrackRecord(
          track: songTrack,
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          durationMs: 180000,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
      await startVideo();
      getStuck(PlayerPlaybackStatus.playing);
      await _pumpMicrotasks();
      final videoGate = videoBackend.loadGate = Completer<void>();
      wait(5);
      await _pumpMicrotasks(12);
      await ctrl().togglePlayPause();
      final audioGate = audioBackend.loadGate = Completer<void>();
      final loads = audioBackend.setSourceCallCount;
      final plays = audioBackend.playCallCount;
      videoGate.completeError(StateError('video'));
      await _pumpMicrotasks(20);
      expect(audioBackend.setSourceCallCount, loads + 1);
      audioBackend.loadGate = null;
      audioGate.completeError(StateError('file'));
      await _pumpMicrotasks(20);
      expect(audioBackend.setSourceCallCount, loads + 2);
      expect(audioBackend.playCallCount, plays);
      expect(read().isPlaying, isFalse);
    });

    test('pauseIfPlaying pauses active video recovery so AirPlay disconnect stays silent', () async {
      await startVideo();
      getStuck(PlayerPlaybackStatus.playing);
      await _pumpMicrotasks();
      final videoGate = videoBackend.loadGate = Completer<void>();
      wait(5);
      await _pumpMicrotasks(12);
      final plays = videoBackend.playCallCount + audioBackend.playCallCount;

      // Disconnecting AirPlay during active recovery calls pauseIfPlaying().
      await ctrl().pauseIfPlaying();
      expect(read().status, PlayerPlaybackStatus.paused);

      videoGate.complete();
      await _pumpMicrotasks(20);
      expect(videoBackend.playCallCount + audioBackend.playCallCount, plays);
      expect(read().isPlaying, isFalse);
    });

    test('AirPlayController sends video-mode lyrics offset (per-track video offset + pairing adjustment)', () async {
      final statusController =
          StreamController<AirPlayDisplayStatus>.broadcast();
      final sentPositions = <Map<String, Object?>>[];
      final bridge = _RecordingAirPlayBridge(
        statusController.stream,
        sentPositions,
      );
      final airPlayContainer = ProviderContainer(
        overrides: [
          audioBackendProvider.overrideWithValue(audioBackend),
          videoBackendProvider.overrideWithValue(videoBackend),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          ytmVideoStreamApiProvider.overrideWithValue(api),
          offlineMediaStoreProvider.overrideWithValue(offlineStore),
          tvCastEnabledProvider.overrideWithValue(true),
          airPlaySupportedProvider.overrideWithValue(true),
          airPlayDisplayBridgeProvider.overrideWithValue(bridge),
        ],
      );
      addTearDown(() async {
        await statusController.close();
        airPlayContainer.dispose();
      });

      airPlayContainer.read(airPlayControllerProvider);
      await _pumpMicrotasks();
      statusController.add(
        const AirPlayDisplayStatus(
          externalScreenShowing: true,
          airPlayAudioActive: true,
        ),
      );
      await _pumpMicrotasks();

      await airPlayContainer
          .read(playerControllerProvider.notifier)
          .playTrack(songTrack, queue: [songTrack]);
      await _pumpMicrotasks(10);
      await airPlayContainer
          .read(lyricsSettingsProvider.notifier)
          .setGlobalOffsetMs(100);
      await airPlayContainer
          .read(lyricsSettingsProvider.notifier)
          .setOffsetMs(50);
      await airPlayContainer
          .read(lyricsSettingsProvider.notifier)
          .setVideoOffsetMs(300);
      await _pumpMicrotasks();

      // Song mode uses global (100) + song offset (50) = 150.
      expect(sentPositions.last['offset'], 150);

      // Switch to paired video mode -> uses global (100) + video offset (300)
      // + activeVideoLyricsOffsetMs.
      await airPlayContainer
          .read(playerControllerProvider.notifier)
          .setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks(15);
      final playerState = airPlayContainer.read(playerControllerProvider);
      expect(playerState.usesVideoLyricsTiming, isTrue);
      final expectedVideoOffset = 400 + playerState.activeVideoLyricsOffsetMs;
      expect(sentPositions.last['offset'], expectedVideoOffset);

      // Updating video offset resends immediately.
      await airPlayContainer
          .read(lyricsSettingsProvider.notifier)
          .setVideoOffsetMs(450);
      await _pumpMicrotasks();
      expect(
        sentPositions.last['offset'],
        550 + playerState.activeVideoLyricsOffsetMs,
      );
    });

    test('a press while it gives way to the audio pauses the audio', () async {
      await startVideo();
      getStuck(PlayerPlaybackStatus.playing);
      await _pumpMicrotasks();
      final gate = videoBackend.loadGate = Completer<void>();
      wait(5);
      await _pumpMicrotasks(12);
      final stop = videoBackend.stopGate = Completer<void>();
      gate.completeError(StateError('video'));
      await _pumpMicrotasks(12);
      expect(read().isUsingVideoBackend, isTrue);
      final plays = videoBackend.playCallCount + audioBackend.playCallCount;
      await ctrl().togglePlayPause();
      stop.complete();
      await _pumpMicrotasks(20);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().status, PlayerPlaybackStatus.paused);
      expect(videoBackend.playCallCount + audioBackend.playCallCount, plays);
    });

    test('a live video is left alone', () async {
      api.videoStreams[mvTrack.videoId] = YtmStreamInfo(
        videoId: mvTrack.videoId,
        url: 'https://video.example/live.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
        bitrate: 1500000,
        durationSeconds: 200,
        durationMs: 200000,
        isHls: true,
        hasVideo: true,
        isLive: true,
      );
      await startVideo();
      final loads = videoBackend.setSourceCallCount;
      getStuck(PlayerPlaybackStatus.playing);
      wait(20);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads);
    });

    test('the sleep timer ending while recovering keeps it silent', () async {
      await startVideo();
      getStuck(PlayerPlaybackStatus.playing);
      final gate = videoBackend.loadGate = Completer<void>();
      wait(5);
      await _pumpMicrotasks(12);
      ctrl().setSleepTimer(const Duration(milliseconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(read().isLoadingStream, isFalse);
      final plays = videoBackend.playCallCount;
      gate.complete();
      await _pumpMicrotasks(12);
      expect(videoBackend.playCallCount, plays);
      expect(read().status, PlayerPlaybackStatus.paused);
      expect(read().isLoadingStream, isFalse);
    });

    test('pausing and playing again while recovering plays once ready; a '
        'remote play does not pause it', () async {
      await startVideo();
      getStuck(PlayerPlaybackStatus.playing);
      final gate = videoBackend.loadGate = Completer<void>();
      wait(5);
      await _pumpMicrotasks(12);
      await ctrl().togglePlayPause();
      wait(2);
      await ctrl().togglePlayPause();
      expect(read().status, PlayerPlaybackStatus.loading);
      audioBackend.simulateRemotePlayRequest();
      await _pumpMicrotasks();
      gate.complete();
      await _pumpMicrotasks(12);
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
    });

    test('playing an expired video again after a pause still works', () async {
      api.videoStreams[mvTrack.videoId] = YtmStreamInfo(
        videoId: mvTrack.videoId,
        url: 'https://video.example/old.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
        bitrate: 1500000,
        durationSeconds: 200,
        durationMs: 200000,
        isHls: true,
        hasVideo: true,
        expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      await startVideo();
      await ctrl().togglePlayPause();
      await _pumpMicrotasks();
      expect(read().status, PlayerPlaybackStatus.paused);
      api.videoStreams.remove(mvTrack.videoId);
      final loads = videoBackend.setSourceCallCount;
      await ctrl().togglePlayPause();
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads + 1);
      expect(read().isPlaying, isTrue);
    });

    test('a load that never ends gives way to the audio, and its late result '
        'is not used', () {
      fakeAsync((async) {
        unawaited(startVideo());
        async.elapse(const Duration(seconds: 1));
        expect(read().isUsingVideoBackend, isTrue);
        getStuck(PlayerPlaybackStatus.playing);
        final gate = videoBackend.loadGate = Completer<void>();
        wait(5);
        async.elapse(const Duration(seconds: 14));
        expect(read().isUsingVideoBackend, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(read().isUsingVideoBackend, isFalse);
        expect(read().isPlaying, isTrue);
        final plays = videoBackend.playCallCount;
        gate.complete();
        async.elapse(const Duration(seconds: 1));
        expect(videoBackend.playCallCount, plays);
        expect(read().isUsingVideoBackend, isFalse);
        expect(read().isPlaying, isTrue);
        container.dispose();
        async.flushMicrotasks();
      });
    });
  });

  group('background video playback (#193)', () {
    PlayerQueueState read() => container.read(playerControllerProvider);
    PlayerController ctrl() =>
        container.read(playerControllerProvider.notifier);

    Future<void> startVideo({
      List<YtmTrack> queue = const [songTrack, songTwo],
    }) async {
      await ctrl().setVideoSurfaceVisible(true);
      await ctrl().playTrack(queue.first, queue: queue);
      await _pumpMicrotasks();
      await ctrl().setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks();
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
    }

    /// Asserts that returning to the foreground starts nothing.
    Future<void> expectNoResume() async {
      final plays = videoBackend.playCallCount;
      final resumes = videoBackend.resumeAfterForegroundCallCount;
      final audioPlays = audioBackend.playCallCount;
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();
      expect(videoBackend.playCallCount, plays);
      expect(videoBackend.resumeAfterForegroundCallCount, resumes);
      expect(audioBackend.playCallCount, audioPlays);
    }

    test('keeps the same video stream across a round trip (A1, A2)', () async {
      await startVideo();
      videoBackend.simulatePosition(42000);
      await _pumpMicrotasks();
      final loads = videoBackend.setSourceCallCount;
      final stops = videoBackend.stopCallCount;
      final audioPlays = audioBackend.playCallCount;

      ctrl().setAppForeground(false);
      await _pumpMicrotasks();
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
      videoBackend.simulatePosition(52000);
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();

      expect(videoBackend.setSourceCallCount, loads);
      expect(videoBackend.stopCallCount, stops);
      expect(audioBackend.playCallCount, audioPlays);
      expect(videoBackend.currentPositionMs, 52000);
      expect(read().isPlaying, isTrue);
    });

    test('a paused video stays paused after a round trip (A3)', () async {
      await startVideo();
      await ctrl().togglePlayPause();
      await _pumpMicrotasks();
      ctrl().setAppForeground(false);
      await expectNoResume();
      expect(read().status, PlayerPlaybackStatus.paused);
    });

    test('resumes in place when the OS reported a pause (A5)', () async {
      await startVideo();
      videoBackend.simulatePosition(42000);
      ctrl().setAppForeground(false);
      videoBackend.simulateStateOnly(PlayerPlaybackStatus.paused);
      await _pumpMicrotasks();
      final loads = videoBackend.setSourceCallCount;
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);
      expect(videoBackend.currentPositionMs, 42000);
      expect(videoBackend.setSourceCallCount, loads);
    });

    test('resumes when the OS stopped the video silently (A5)', () async {
      await startVideo();
      ctrl().setAppForeground(false);
      videoBackend.simulateSilentOsSuspend();
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();
      expect(videoBackend.resumeAfterForegroundCallCount, 1);
      expect(videoBackend.isSilentlySuspendedByOs, isFalse);
    });

    test('a remote play restarts a silently stopped video (A5, A6)', () async {
      await startVideo();
      videoBackend.simulatePosition(42000);
      ctrl().setAppForeground(false);
      videoBackend.simulateSilentOsSuspend();
      final audioPlays = audioBackend.playCallCount;
      audioBackend.simulateRemotePlayRequest();
      await _pumpMicrotasks();
      expect(videoBackend.isSilentlySuspendedByOs, isFalse);
      expect(videoBackend.currentPositionMs, 42000);
      expect(audioBackend.playCallCount, audioPlays);
    });

    test('a seek in the background keeps the resume guard (A5)', () async {
      await startVideo();
      ctrl().setAppForeground(false);
      audioBackend.simulateRemoteSeekRequest(60000);
      await _pumpMicrotasks();
      videoBackend.simulateStateOnly(PlayerPlaybackStatus.paused);
      await _pumpMicrotasks();
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);
      expect(videoBackend.currentPositionMs, 60000);
    });

    test(
      'does not take the sound back when the player lost audio focus',
      () async {
        videoBackend.handlesAudioFocus = true;
        await startVideo();
        ctrl().setAppForeground(false);
        videoBackend.simulateStateOnly(PlayerPlaybackStatus.paused);
        await _pumpMicrotasks();
        await expectNoResume();
        expect(read().status, PlayerPlaybackStatus.paused);
      },
    );

    test('re-resolves an expired stream on return (A5)', () async {
      api.videoStreams[mvTrack.videoId] = YtmStreamInfo(
        videoId: mvTrack.videoId,
        url: 'https://video.example/old.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
        bitrate: 1500000,
        durationSeconds: 200,
        durationMs: 200000,
        isHls: true,
        hasVideo: true,
        expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      await startVideo();
      ctrl().setAppForeground(false);
      api.videoStreams.remove(mvTrack.videoId);
      final loads = videoBackend.setSourceCallCount;
      ctrl().setAppForeground(true);
      await _pumpMicrotasks(12);
      expect(videoBackend.setSourceCallCount, loads + 1);
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
    });

    final stops = <String, Future<void> Function()>{
      'a user pause': () => ctrl().togglePlayPause(),
      'a remote pause': () async => audioBackend.simulatePauseRequest(),
      'an interruption': () async =>
          audioBackend.simulateInterruptionPauseBegin(),
      'a timed sleep timer': () async {
        ctrl().setSleepTimer(const Duration(milliseconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      },
      'the sleep timer': () async {
        ctrl().setSleepTimerAtTrackEnd();
        videoBackend.simulateCompleted();
      },
      'the mode change': () => ctrl().setMediaMode(PlayerMediaMode.song),
    };
    for (final MapEntry(key: name, value: stop) in stops.entries) {
      test('$name in the background is not undone on return (A3)', () async {
        await startVideo();
        ctrl().setAppForeground(false);
        await stop();
        await _pumpMicrotasks(12);
        await expectNoResume();
      });
    }

    test('the end of the queue is not restarted on return', () async {
      await startVideo(queue: const [songTrack]);
      ctrl().setAppForeground(false);
      videoBackend.simulateCompleted();
      await _pumpMicrotasks(12);
      await expectNoResume();
      expect(read().isPlaying, isFalse);
      expect(
        audioBackend.lastExternalSync?.status,
        isNot(PlayerPlaybackStatus.playing),
      );
    });

    test('a remote play in the background arms the guard again (A5)', () async {
      await startVideo();
      ctrl().setAppForeground(false);
      audioBackend.simulatePauseRequest();
      await _pumpMicrotasks();
      expect(read().status, PlayerPlaybackStatus.paused);
      audioBackend.simulateRemotePlayRequest();
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);
      videoBackend.simulateStateOnly(PlayerPlaybackStatus.paused);
      await _pumpMicrotasks();
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);
    });

    test('repeat-one in the background keeps the guard (A4, A5)', () async {
      await startVideo(queue: const [songTrack]);
      ctrl().cycleRepeatMode();
      while (read().repeatMode != PlayerRepeatMode.one) {
        ctrl().cycleRepeatMode();
      }
      ctrl().setAppForeground(false);
      videoBackend.simulateCompleted();
      await _pumpMicrotasks(12);
      expect(read().isPlaying, isTrue);
      videoBackend.simulateStateOnly(PlayerPlaybackStatus.paused);
      await _pumpMicrotasks();
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);
    });

    test('the next track with a video stays on video (A4)', () async {
      await startVideo();
      ctrl().setAppForeground(false);
      videoBackend.simulateCompleted();
      await _pumpMicrotasks(12);
      expect(read().currentTrack?.videoId, songTwo.videoId);
      expect(read().isUsingVideoBackend, isTrue);
      expect(read().isPlaying, isTrue);
      expect(audioBackend.status, isNot(PlayerPlaybackStatus.playing));

      // The guard now belongs to the new track.
      videoBackend.simulateStateOnly(PlayerPlaybackStatus.paused);
      await _pumpMicrotasks();
      ctrl().setAppForeground(true);
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);
    });

    test('a next track without a video continues as audio (A4)', () async {
      const songOnly = YtmTrack(
        videoId: 'song_only_1',
        title: 'Audio only',
        artist: 'Artist',
        durationSeconds: 180,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );
      await startVideo(queue: const [songTrack, songOnly]);
      ctrl().setAppForeground(false);
      videoBackend.simulateCompleted();
      await _pumpMicrotasks(12);
      expect(read().currentTrack?.videoId, songOnly.videoId);
      expect(read().isUsingVideoBackend, isFalse);
      expect(read().userPreferredVideoMode, isTrue);
      expect(audioBackend.status, PlayerPlaybackStatus.playing);
      expect(audioBackend.externalPlaybackActive, isFalse);
      await expectNoResume();
    });

    test('song mode is not touched by a round trip (A4)', () async {
      await ctrl().setVideoSurfaceVisible(true);
      await ctrl().playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks();
      ctrl().setAppForeground(false);
      expect(audioBackend.status, PlayerPlaybackStatus.playing);
      await expectNoResume();
      expect(audioBackend.status, PlayerPlaybackStatus.playing);
      expect(audioBackend.externalSyncCallCount, 0);
    });

    test(
      'the media session follows the video from the handoff on (A6)',
      () async {
        await startVideo();
        // Synced as loading before the audio pause, then as playing.
        expect(
          audioBackend.externalSyncedStatuses.first,
          PlayerPlaybackStatus.loading,
        );
        expect(
          audioBackend.externalSyncedStatuses,
          isNot(contains(PlayerPlaybackStatus.paused)),
        );
        var sync = audioBackend.lastExternalSync!;
        expect(sync.track.videoId, songTrack.videoId);
        expect(sync.status, PlayerPlaybackStatus.playing);
        expect(sync.durationMs, 200000);

        await container.read(playbackSpeedProvider.notifier).setSpeed(1.5);
        await _pumpMicrotasks();
        sync = audioBackend.lastExternalSync!;
        expect(sync.speed, 1.5);

        await ctrl().setMediaMode(PlayerMediaMode.song);
        await _pumpMicrotasks();
        expect(audioBackend.externalPlaybackActive, isFalse);
      },
    );

    test('position updates are synced sparsely (A6)', () async {
      await startVideo();
      final base = videoBackend.currentPositionMs;
      final syncs = audioBackend.externalSyncCallCount;
      videoBackend.simulatePosition(base + 200);
      videoBackend.simulatePosition(base + 400);
      await _pumpMicrotasks();
      expect(audioBackend.externalSyncCallCount, syncs);
      videoBackend.simulatePosition(base + 30000);
      await _pumpMicrotasks();
      expect(audioBackend.externalSyncCallCount, syncs + 1);
      expect(audioBackend.lastExternalSync!.positionMs, base + 30000);
    });

    test('a failed sync is retried and does not stop playback (A6)', () async {
      audioBackend.throwOnExternalSync = true;
      await startVideo();
      expect(audioBackend.externalSyncCallCount, 0);
      audioBackend.throwOnExternalSync = false;
      videoBackend.simulatePosition(20000);
      await _pumpMicrotasks();
      expect(audioBackend.externalSyncCallCount, 1);
    });

    test('remote controls act on the video only (A6)', () async {
      await startVideo();
      final audioPlays = audioBackend.playCallCount;

      // A play while playing changes nothing.
      audioBackend.simulateRemotePlayRequest();
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);

      audioBackend.simulatePauseRequest();
      await _pumpMicrotasks();
      expect(videoBackend.status, PlayerPlaybackStatus.paused);
      expect(
        audioBackend.lastExternalSync!.status,
        PlayerPlaybackStatus.paused,
      );

      audioBackend.simulateRemotePlayRequest();
      await _pumpMicrotasks();
      expect(videoBackend.status, PlayerPlaybackStatus.playing);

      audioBackend.simulateRemoteSeekRequest(70000);
      await _pumpMicrotasks();
      expect(videoBackend.currentPositionMs, 70000);
      expect(audioBackend.lastExternalSync!.positionMs, 70000);

      expect(audioBackend.playCallCount, audioPlays);
      expect(audioBackend.status, PlayerPlaybackStatus.paused);
    });

    test('ducking lowers the video volume and restores it (A6)', () async {
      await startVideo();
      final volume = read().volume;
      audioBackend.simulateAudioDucking(true);
      await _pumpMicrotasks();
      expect(videoBackend.volume, closeTo(volume * 0.35, 0.001));
      audioBackend.simulateAudioDucking(false);
      await _pumpMicrotasks();
      expect(videoBackend.volume, closeTo(volume, 0.001));
    });

    test('an interruption resumes the video when it ends (A6)', () async {
      await startVideo();
      audioBackend.simulateInterruptionPauseBegin();
      await _pumpMicrotasks();
      expect(read().status, PlayerPlaybackStatus.paused);
      audioBackend.simulateInterruptionPauseEnd();
      await _pumpMicrotasks();
      expect(read().isPlaying, isTrue);
    });

    test(
      'an interruption that starts after the OS pause also resumes',
      () async {
        await startVideo();
        videoBackend.simulateStateOnly(PlayerPlaybackStatus.paused);
        await _pumpMicrotasks();
        audioBackend.simulateInterruptionPauseBegin();
        await _pumpMicrotasks();
        audioBackend.simulateInterruptionPauseEnd();
        await _pumpMicrotasks();
        expect(read().isPlaying, isTrue);
      },
    );

    test('a user pause during an interruption cancels its resume', () async {
      await startVideo();
      audioBackend.simulateInterruptionPauseBegin();
      await _pumpMicrotasks();
      await ctrl().togglePlayPause();
      await _pumpMicrotasks();
      await ctrl().togglePlayPause();
      await _pumpMicrotasks();
      audioBackend.simulateInterruptionPauseEnd();
      await _pumpMicrotasks();
      expect(read().status, PlayerPlaybackStatus.paused);
    });

    test(
      'a video error reaches the media session or falls back (A6)',
      () async {
        await startVideo();
        ctrl().setAppForeground(false);
        api.failVideoResolution = true;
        videoBackend.simulateError(
          const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
        );
        await _pumpMicrotasks(12);
        expect(read().isUsingVideoBackend, isFalse);
        expect(audioBackend.externalPlaybackActive, isFalse);
        expect(audioBackend.status, PlayerPlaybackStatus.playing);
        await expectNoResume();
      },
    );

    test('suspending for a station ends the session', () async {
      await startVideo();
      await ctrl().suspendForStation();
      expect(audioBackend.externalPlaybackActive, isFalse);
    });

    test('clearing the queue ends the session', () async {
      await startVideo();
      await ctrl().clearQueueAndStop();
      expect(audioBackend.externalPlaybackActive, isFalse);
      expect(read().isUsingVideoBackend, isFalse);
    });
  });

  testWidgets(
    'VideoSurfaceView switches between fallback and live surface (A8)',
    (tester) async {
      final mockBackend = MockVideoBackend();
      addTearDown(mockBackend.dispose);

      await tester.pumpWidget(
        ProviderScope(
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: 320,
              height: 180,
              child: VideoSurfaceView(
                backend: mockBackend,
                fallback: const Text('FallbackArt'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('FallbackArt'), findsOneWidget);
      expect(find.byKey(const Key('mock_video_surface')), findsNothing);

      mockBackend.setSurfaceState(
        const VideoSurfaceState(isReady: true, aspectRatio: 16 / 9),
      );
      await tester.pump();
      expect(find.text('FallbackArt'), findsNothing);
      expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);

      mockBackend.setSurfaceState(
        const VideoSurfaceState(isReady: false, hasError: true),
      );
      await tester.pump();
      expect(find.text('FallbackArt'), findsOneWidget);
      expect(find.byKey(const Key('mock_video_surface')), findsNothing);
    },
  );

  group('separate video lyrics timing (#392)', () {
    test('hasSeparateVideoLyricsTiming and usesVideoLyricsTiming follow paired video playback only', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.setVideoSurfaceVisible(true);

      // Paired track: split enabled; video timing active only on video backend.
      await ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks();
      var state = container.read(playerControllerProvider);
      expect(state.hasSeparateVideoLyricsTiming, isTrue);
      expect(state.usesVideoLyricsTiming, isFalse);

      await ctrl.setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks();
      state = container.read(playerControllerProvider);
      expect(state.hasSeparateVideoLyricsTiming, isTrue);
      expect(state.usesVideoLyricsTiming, isTrue);
      expect(state.activeVideoLyricsOffsetMs, -10000);

      // Suspending for a station (or cast handoff) stops video backend -> song timing.
      await ctrl.suspendForStation();
      await _pumpMicrotasks();
      state = container.read(playerControllerProvider);
      expect(state.hasSeparateVideoLyricsTiming, isTrue);
      expect(state.usesVideoLyricsTiming, isFalse);

      // Video-only track keeps one stream across thumbnail/video -> never splits.
      await ctrl.playTrack(ugcTrack, queue: const [ugcTrack]);
      await _pumpMicrotasks();
      state = container.read(playerControllerProvider);
      expect(state.currentPairing?.kind, YtmTrackMediaKind.videoOnly);
      expect(state.isUsingVideoBackend, isTrue);
      expect(state.hasSeparateVideoLyricsTiming, isFalse);
      expect(state.usesVideoLyricsTiming, isFalse);

      // Song-only track never splits.
      const songOnlyTrack = YtmTrack(
        videoId: 'song_only_01',
        title: 'Acoustic',
        artist: 'Artist Two',
        durationSeconds: 180,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );
      await ctrl.playTrack(songOnlyTrack, queue: const [songOnlyTrack]);
      await _pumpMicrotasks();
      state = container.read(playerControllerProvider);
      expect(state.currentPairing?.kind, YtmTrackMediaKind.songOnly);
      expect(state.hasSeparateVideoLyricsTiming, isFalse);
      expect(state.usesVideoLyricsTiming, isFalse);
    });

    test('paired track keeps canonical ATV key for song/video offsets across hide/unhide reloads', () async {
      SharedPreferences.setMockInitialValues({
        'lyrics_offset_ms::${songTrack.videoId}': 250,
        'lyrics_video_offset_ms::${songTrack.videoId}': -600,
      });
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.setVideoSurfaceVisible(true);

      // Start playback from the OMV track; pairing resolves to canonical ATV.
      await ctrl.playTrack(mvTrack, queue: const [mvTrack]);
      await _pumpMicrotasks(12);
      expect(
        container.read(playerControllerProvider).canonicalCurrentTrack?.videoId,
        songTrack.videoId,
      );
      expect(
        container.read(lyricsSettingsProvider).activeTrackKey,
        songTrack.videoId,
      );
      expect(container.read(lyricsSettingsProvider).offsetMs, 250);
      expect(container.read(lyricsSettingsProvider).videoOffsetMs, -600);

      // Hide current non-Unison lyrics, then restore via unhideAndRestoreLyrics.
      final hidden = await ctrl.hideCurrentNonUnisonLyrics();
      expect(hidden.hiddenEntry, isNotNull);
      final restored = await ctrl.unhideAndRestoreLyrics(hidden.hiddenEntry!);
      expect(restored, isTrue);
      await _pumpMicrotasks(8);

      expect(
        container.read(lyricsSettingsProvider).activeTrackKey,
        songTrack.videoId,
      );
      expect(container.read(lyricsSettingsProvider).offsetMs, 250);
      expect(container.read(lyricsSettingsProvider).videoOffsetMs, -600);

      // Same check for clearAllHiddenLyrics.
      final hidden2 = await ctrl.hideCurrentNonUnisonLyrics();
      expect(hidden2.hiddenEntry, isNotNull);
      await ctrl.clearAllHiddenLyrics();
      await _pumpMicrotasks(8);

      expect(
        container.read(lyricsSettingsProvider).activeTrackKey,
        songTrack.videoId,
      );
      expect(container.read(lyricsSettingsProvider).offsetMs, 250);
      expect(container.read(lyricsSettingsProvider).videoOffsetMs, -600);
    });
  });
}

class _RecordingAirPlayBridge implements AirPlayDisplayBridge {
  _RecordingAirPlayBridge(this._statusStream, this.sentPositions);

  final Stream<AirPlayDisplayStatus> _statusStream;
  final List<Map<String, Object?>> sentPositions;

  @override
  Stream<AirPlayDisplayStatus> get statusChanges => _statusStream;

  @override
  Future<AirPlayDisplayStatus> enable() async => const AirPlayDisplayStatus();

  @override
  Future<void> sendSong(Map<String, Object?> payload) async {}

  @override
  Future<void> sendPosition(Map<String, Object?> payload) async {
    sentPositions.add(Map<String, Object?>.from(payload));
  }

  @override
  Future<void> openRoutePicker() async {}

  @override
  void dispose() {}
}
