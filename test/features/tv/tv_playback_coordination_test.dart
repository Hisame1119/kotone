import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

const _song1 = YtmTrack(
  videoId: 'tv_song_1',
  title: 'Night City',
  artist: 'Artist A',
  durationSeconds: 180,
);
const _station1 = YtmTrack(
  videoId: 'tv_station_1',
  title: 'Station One',
  artist: 'Radio A',
  liveKind: YtmLiveKind.station,
);
const _station2 = YtmTrack(
  videoId: 'tv_station_2',
  title: 'Station Two',
  artist: 'Radio B',
  liveKind: YtmLiveKind.station,
);
const _station3 = YtmTrack(
  videoId: 'tv_station_3',
  title: 'Station Three',
  artist: 'Radio C',
  liveKind: YtmLiveKind.station,
);

class _ControllableTvApi implements YtmApiClient, YtmLiveStreamApi {
  int liveFailuresRemaining = 0;
  final Map<String, Completer<YtmStreamInfo?>> pendingLiveResolvers = {};

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    final completer = pendingLiveResolvers.remove(videoId);
    if (completer != null) return completer.future;
    if (liveFailuresRemaining > 0) {
      liveFailuresRemaining--;
      return null;
    }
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
      durationSeconds: 180,
      expiresAt: DateTime.now().add(const Duration(hours: 6)),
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
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  late Duration savedRetryDelay;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    savedRetryDelay = StationController.resolveRetryDelay;
    StationController.resolveRetryDelay = const Duration(milliseconds: 10);
  });

  tearDown(() {
    StationController.resolveRetryDelay = savedRetryDelay;
  });

  ProviderContainer createContainer(_ControllableTvApi api) {
    final backend = MockAudioBackend();
    return ProviderContainer(
      overrides: [
        isTvModeProvider.overrideWithValue(true),
        onlineCheckerProvider.overrideWithValue(() async => true),
        ytmInnerTubeClientProvider.overrideWithValue(api),
        audioBackendProvider.overrideWithValue(backend),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: const []),
        ),
        stationCatalogProvider.overrideWith(
          (ref) => const [_station1, _station2, _station3],
        ),
      ],
    );
  }

  test(
    'song -> station -> song handoff transfers playbackOwner cleanly',
    () async {
      final api = _ControllableTvApi();
      final container = createContainer(api);
      addTearDown(container.dispose);

      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_song1, queue: const [_song1]);
      await _flush();
      expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);

      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station1);
      await _flush();
      expect(container.read(playbackOwnerProvider), PlaybackOwner.station);
      expect(container.read(stationControllerProvider).isPlaying, isTrue);
      expect(
        container.read(stationControllerProvider).loadedVideoId,
        'tv_station_1',
      );

      // Returning to song resumes song ownership and deactivates station.
      await container.read(playerControllerProvider.notifier).togglePlayPause();
      await _flush();
      expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(container.read(stationControllerProvider).isActive, isFalse);
    },
  );

  test(
    'rapid skip(1) drops stale generation and plays only final station',
    () async {
      final api = _ControllableTvApi();
      final slowFirst = Completer<YtmStreamInfo?>();
      api.pendingLiveResolvers['tv_station_2'] = slowFirst;
      final container = createContainer(api);
      addTearDown(container.dispose);

      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station1);
      await _flush();
      expect(
        container.read(stationControllerProvider).loadedVideoId,
        'tv_station_1',
      );

      // Rapid D-pad skip twice: station 1 -> 2 (slow) -> 3 (fast).
      container.read(stationControllerProvider.notifier).skip(1);
      container.read(stationControllerProvider.notifier).skip(1);
      await _flush();

      expect(container.read(stationControllerProvider).index, 2);
      expect(
        container.read(stationControllerProvider).loadedVideoId,
        'tv_station_3',
      );

      // Completing stale station 2 resolver must not overwrite station 3.
      slowFirst.complete(
        const YtmStreamInfo(
          videoId: 'tv_station_2',
          url: 'https://live.invalid/tv_station_2.m3u8',
          mimeType: 'application/vnd.apple.mpegurl',
          bitrate: 0,
          isHls: true,
          isLive: true,
        ),
      );
      await _flush();
      expect(
        container.read(stationControllerProvider).loadedVideoId,
        'tv_station_3',
      );
    },
  );

  test('station recovers after transient resolve failure and survives container disposal mid-resolve', () async {
    final api = _ControllableTvApi()..liveFailuresRemaining = 1;
    final container = createContainer(api);

    await container
        .read(stationControllerProvider.notifier)
        .openAndPlay(_station1);
    await _flush();
    expect(
      container.read(stationControllerProvider).status,
      StationPlaybackStatus.playing,
    );

    // Start a pending resolve, then dispose container before it resolves.
    final pending = Completer<YtmStreamInfo?>();
    api.pendingLiveResolvers['tv_station_2'] = pending;
    unawaited(
      container.read(stationControllerProvider.notifier).openAndPlay(_station2),
    );
    container.dispose();
    pending.complete(
      const YtmStreamInfo(
        videoId: 'tv_station_2',
        url: 'https://live.invalid/tv_station_2.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
        bitrate: 0,
        isHls: true,
        isLive: true,
      ),
    );
    await _flush();
  });
}
