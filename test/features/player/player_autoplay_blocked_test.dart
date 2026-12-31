import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

/// Audio backend that simulates browser autoplay restriction (`NotAllowedError`)
/// on the first [play] attempt, matching `WebAudioBackend.play()`, and succeeds
/// once the user presses play.
class _AutoplayBlockingAudioBackend extends MockAudioBackend {
  _AutoplayBlockingAudioBackend() {
    _relaySub = super.stateStream.listen(_relay.add);
  }

  final _relay = StreamController<AudioBackendState>.broadcast();
  late final StreamSubscription<AudioBackendState> _relaySub;
  bool blockNextPlay = true;
  int playCalls = 0;

  @override
  Stream<AudioBackendState> get stateStream => _relay.stream;

  @override
  Future<void> play() async {
    playCalls++;
    if (blockNextPlay) {
      blockNextPlay = false;
      _relay.add(
        const AudioBackendState(
          status: PlayerPlaybackStatus.paused,
          durationMs: 210000,
          errorMessage: AppMessage(AppMessageKind.autoplayBlocked),
        ),
      );
      return;
    }
    await super.play();
  }

  @override
  Future<void> dispose() async {
    await _relaySub.cancel();
    await _relay.close();
    await super.dispose();
  }
}

class _SimpleApi implements YtmApiClient, YtmLiveStreamApi {
  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.com/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 210,
  );

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.com/live.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 128000,
    isLive: true,
  );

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
  }) => Stream.value(const []);

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => Stream.value(
    const YtmCollectionPage(header: YtmCollectionHeader(), items: []),
  );

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(name: '', shelves: []);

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
    overrideCredentials,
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
  }) async => const YtmLibraryPage(shelves: []);

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async => false;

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
}

class _EmptyLyricsRepository extends LyricsRepository {
  _EmptyLyricsRepository() : super(providers: const []);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('PlayerController settles to paused with autoplayBlocked, stops watchdog, and starts on play press', () {
    fakeAsync((async) {
      final backend = _AutoplayBlockingAudioBackend();
      final container = ProviderContainer(
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          ytmInnerTubeClientProvider.overrideWithValue(_SimpleApi()),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(_EmptyLyricsRepository()),
          onlineCheckerProvider.overrideWithValue(() async => true),
        ],
      );

      const track = YtmTrack(
        videoId: 'dQw4w9WgXcQ',
        title: 'Never Gonna Give You Up',
        artist: 'Rick Astley',
        durationSeconds: 210,
      );

      unawaited(
        container
            .read(playerControllerProvider.notifier)
            .playTrack(track, queue: const [track], startPositionMs: 90000),
      );
      async.elapse(const Duration(milliseconds: 200));

      final blocked = container.read(playerControllerProvider);
      expect(blocked.currentTrack?.videoId, 'dQw4w9WgXcQ');
      expect(blocked.status, PlayerPlaybackStatus.paused);
      expect(blocked.isLoadingStream, isFalse);
      expect(
        blocked.errorMessage,
        const AppMessage(AppMessageKind.autoplayBlocked),
      );
      expect(backend.playCalls, 1);

      // Watchdog must not keep retrying play() in the background.
      async.elapse(const Duration(seconds: 20));
      expect(backend.playCalls, 1);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.paused,
      );

      // Pressing play starts playback and clears the notice.
      unawaited(
        container.read(playerControllerProvider.notifier).togglePlayPause(),
      );
      async.elapse(const Duration(milliseconds: 100));

      final playing = container.read(playerControllerProvider);
      expect(backend.playCalls, 2);
      expect(playing.status, PlayerPlaybackStatus.playing);
      expect(playing.isLoadingStream, isFalse);
      expect(playing.errorMessage, isNull);

      container.dispose();
      backend.dispose();
    });
  });

  test('StationController settles to paused on autoplayBlocked and starts on play press', () async {
    final backend = _AutoplayBlockingAudioBackend();
    final container = ProviderContainer(
      overrides: [
        audioBackendProvider.overrideWithValue(backend),
        ytmInnerTubeClientProvider.overrideWithValue(_SimpleApi()),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        lyricsRepositoryProvider.overrideWithValue(_EmptyLyricsRepository()),
        onlineCheckerProvider.overrideWithValue(() async => true),
      ],
    );
    addTearDown(() {
      container.dispose();
      backend.dispose();
    });

    const live = YtmTrack(
      videoId: 'live1234567',
      title: 'Live Radio',
      artist: 'Channel',
      liveKind: YtmLiveKind.live,
    );

    await container.read(stationControllerProvider.notifier).openAndPlay(live);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final blocked = container.read(stationControllerProvider);
    expect(blocked.status, StationPlaybackStatus.paused);
    expect(
      blocked.errorMessage,
      const AppMessage(AppMessageKind.autoplayBlocked),
    );

    await container.read(stationControllerProvider.notifier).togglePlayPause();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final playing = container.read(stationControllerProvider);
    expect(playing.status, StationPlaybackStatus.playing);
    expect(playing.errorMessage, isNull);
  });
}
