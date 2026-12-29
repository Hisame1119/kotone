import 'dart:async';

import 'package:dio/dio.dart';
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
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_history_store.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

const _songA = YtmTrack(
  videoId: 'song_a',
  title: 'Song A',
  artist: 'Artist',
  durationSeconds: 180,
);
const _songB = YtmTrack(
  videoId: 'song_b',
  title: 'Song B',
  artist: 'Artist',
  durationSeconds: 200,
);
const _station1 = YtmTrack(
  videoId: 'station_1',
  title: 'Station One',
  artist: 'Channel One',
  liveKind: YtmLiveKind.station,
);
const _station2 = YtmTrack(
  videoId: 'station_2',
  title: 'Station Two',
  artist: 'Channel Two',
  liveKind: YtmLiveKind.station,
);
const _station3 = YtmTrack(
  videoId: 'station_3',
  title: 'Station Three',
  artist: 'Channel Three',
  liveKind: YtmLiveKind.station,
);
const _liveOther = YtmTrack(
  videoId: 'live_x',
  title: 'Live X',
  artist: 'Channel X',
  liveKind: YtmLiveKind.live,
);

/// 曲の再生とライブ音源の解決に必要なものだけを持つ偽クライアント。
class _FakeApi implements YtmApiClient, YtmLiveStreamApi {
  final List<String> liveResolveCalls = [];
  final List<String> songResolveCalls = [];
  final List<String> historyCalls = [];

  /// 次の何回のライブ音源解決を失敗（null）にするか。
  int liveResolveFailuresRemaining = 0;

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    liveResolveCalls.add(videoId);
    if (liveResolveFailuresRemaining > 0) {
      liveResolveFailuresRemaining--;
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
    songResolveCalls.add(videoId);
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
  }) async {
    historyCalls.add(videoId);
    return null;
  }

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

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late _FakeApi api;
  late MockAudioBackend backend;
  late ProviderContainer container;
  late List<YtmTrack> catalog;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _FakeApi();
    backend = MockAudioBackend();
    catalog = const [_station1, _station2, _station3];
    container = ProviderContainer(
      overrides: [
        onlineCheckerProvider.overrideWithValue(() async => true),
        ytmInnerTubeClientProvider.overrideWithValue(api),
        audioBackendProvider.overrideWithValue(backend),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: const []),
        ),
        stationCatalogProvider.overrideWith((ref) => catalog),
      ],
    );
    // 開く要求を受けたら、アプリ（PlayerOverlayHost）と同じくステーションで再生する。
    container.listen(stationOpenRequestProvider, (_, request) {
      if (request != null) {
        unawaited(
          container
              .read(stationControllerProvider.notifier)
              .openAndPlay(request.track),
        );
      }
    });
    container.read(stationControllerProvider);
  });

  tearDown(() => container.dispose());

  PlaybackOwner owner() => container.read(playbackOwnerProvider);
  StationState station() => container.read(stationControllerProvider);

  group('入口の振り分け（A2・A11）', () {
    test('ライブ配信を選ぶと、曲のキュー・状態は変わらずステーションで再生する', () async {
      final player = container.read(playerControllerProvider.notifier);
      await player.playQueue([_songA, _songB]);
      await _flush();
      final before = container.read(playerControllerProvider);
      expect(before.currentTrack?.videoId, 'song_a');

      await player.playTrack(_station2);
      await _flush();

      final after = container.read(playerControllerProvider);
      expect(after.queue.map((t) => t.videoId), ['song_a', 'song_b']);
      expect(after.currentTrack?.videoId, 'song_a');
      expect(after.isPlaying, isFalse);
      expect(owner(), PlaybackOwner.station);
      expect(station().loadedVideoId, 'station_2');
      expect(station().status, StationPlaybackStatus.playing);
      expect(backend.lastIsLive, isTrue);
      // Station/live loads never request eager play (#263).
      expect(backend.lastEagerPlay, isFalse);
      expect(api.liveResolveCalls, ['station_2']);
      expect(api.songResolveCalls, isNot(contains('station_2')));
    });

    test('キューの途中のライブは、次へでステーションへ回さない（現行どおり）', () async {
      final player = container.read(playerControllerProvider.notifier);
      // watch-next など内部で受け取ったキューにライブが入っている場合を再現する。
      await player.playTrack(
        _songA,
        queue: const [_songA, _liveOther],
        routeLiveToStation: false,
      );
      await _flush();
      await player.skipToNext();
      await _flush();

      expect(container.read(stationOpenRequestProvider), isNull);
      expect(owner(), PlaybackOwner.song);
      expect(container.read(playerControllerProvider).currentIndex, 1);
      expect(api.liveResolveCalls, isEmpty);
    });

    test('ステーション所有中の完了・次へ・前へ・一時停止要求で曲のキューは進まない', () async {
      final player = container.read(playerControllerProvider.notifier);
      await player.playQueue([_songA, _songB]);
      await _flush();
      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station1);
      await _flush();

      backend.simulateCompleted();
      backend.simulateSkipNextRequest();
      backend.simulateSkipPreviousRequest();
      backend.simulatePauseRequest();
      await _flush();

      final state = container.read(playerControllerProvider);
      expect(state.currentIndex, 0);
      expect(state.currentTrack?.videoId, 'song_a');
      expect(api.songResolveCalls, ['song_a']);
    });
  });

  group('曲のキューに入れない', () {
    test('一覧から全体を再生しても、ライブ配信はキューから除く', () async {
      final player = container.read(playerControllerProvider.notifier);
      await player.playQueue([_songA, _station1, _songB, _liveOther]);
      await _flush();
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b'],
      );
      expect(owner(), PlaybackOwner.song);
    });

    test('一覧でライブ配信を選んで全体再生すると、ステーションへ渡す', () async {
      final player = container.read(playerControllerProvider.notifier);
      await player.playQueue([_songA, _station2], initialIndex: 1);
      await _flush();
      expect(container.read(playerControllerProvider).queue, isEmpty);
      expect(station().loadedVideoId, 'station_2');
    });

    test('次に再生・キューに追加ではライブ配信を入れない', () async {
      final player = container.read(playerControllerProvider.notifier);
      await player.playQueue([_songA]);
      await _flush();
      player.enqueueNext(_station1);
      player.addToQueue(_station2);
      player.enqueueNextAll([_station3, _songB]);
      player.addAllToQueue([_liveOther]);
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b'],
      );
    });

    test('明示キューで渡されたライブ配信は入れない', () async {
      final player = container.read(playerControllerProvider.notifier);
      await player.playTrack(_songA, queue: const [_songA, _station1, _songB]);
      await _flush();
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b'],
      );
    });
  });

  group('曲への復帰（A3）', () {
    Future<void> playSongThenStation() async {
      final player = container.read(playerControllerProvider.notifier);
      await player.playQueue([_songA, _songB]);
      await _flush();
      backend.simulatePosition(42000);
      await _flush();
      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station1);
      await _flush();
      expect(backend.remotePlayHandledExternally, isTrue);
    }

    test('閉じて再生ボタンで、音源を決め直して保存位置から再生する', () async {
      await playSongThenStation();
      await container.read(stationControllerProvider.notifier).close();
      await _flush();
      expect(owner(), PlaybackOwner.song);
      // 読み直しまでは OS の再生要求を曲側へ回す。
      expect(backend.remotePlayHandledExternally, isTrue);

      await container.read(playerControllerProvider.notifier).togglePlayPause();
      await _flush();

      expect(backend.lastLoadedUrl, 'https://song.invalid/song_a');
      expect(backend.lastIsLive, isFalse);
      expect(backend.currentPositionMs, 42000);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b'],
      );
      expect(backend.remotePlayHandledExternally, isFalse);
    });

    test('閉じた後のロック画面の再生でも、ステーションではなく曲を再開する', () async {
      await playSongThenStation();
      await container.read(stationControllerProvider.notifier).close();
      await _flush();

      backend.simulateRemotePlayRequest();
      await _flush();

      expect(backend.lastLoadedUrl, 'https://song.invalid/song_a');
      expect(backend.currentPositionMs, 42000);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
    });

    test('読み直し前のシークは位置だけ覚え、再開時にその位置から再生する', () async {
      await playSongThenStation();
      await container.read(stationControllerProvider.notifier).close();
      await _flush();
      final loadsBefore = backend.lastLoadedUrl;

      await container.read(playerControllerProvider.notifier).seekToMs(90000);
      expect(backend.lastLoadedUrl, loadsBefore);
      expect(container.read(playerControllerProvider).positionMs, 90000);

      await container.read(playerControllerProvider.notifier).togglePlayPause();
      await _flush();
      expect(backend.lastLoadedUrl, 'https://song.invalid/song_a');
      expect(backend.currentPositionMs, 90000);
    });

    test('ステーション中に別の曲を選ぶと、ステーションは降りて曲を再生する', () async {
      await playSongThenStation();
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_songB, queue: const [_songB]);
      await _flush();

      expect(owner(), PlaybackOwner.song);
      expect(station().isActive, isFalse);
      expect(backend.lastLoadedUrl, 'https://song.invalid/song_b');
      expect(backend.remotePlayHandledExternally, isFalse);
    });
  });

  group('縦スワイプとロック画面（A5・A9）', () {
    test('再生ボタンを押す前は、スワイプしても再生しない', () async {
      final controller = container.read(stationControllerProvider.notifier);
      controller.onPageChanged(1);
      await Future<void>.delayed(
        StationController.settleDelay + const Duration(milliseconds: 100),
      );
      expect(api.liveResolveCalls, isEmpty);
      expect(station().index, 1);
    });

    test('再生後は、止まってから待ち時間の後に止まった位置だけ再生する', () async {
      final controller = container.read(stationControllerProvider.notifier);
      await controller.togglePlayPause();
      await _flush();
      expect(api.liveResolveCalls, ['station_1']);

      // Passed right away: a wait here could outlast the delay on a busy machine.
      controller.onPageChanged(1);
      controller.onPageChanged(2);
      await Future<void>.delayed(
        StationController.settleDelay + const Duration(milliseconds: 100),
      );

      expect(api.liveResolveCalls, ['station_1', 'station_3']);
      expect(station().loadedVideoId, 'station_3');
    });

    test('ロック画面の次へ・前へでステーションを切り替える', () async {
      final controller = container.read(stationControllerProvider.notifier);
      await controller.openAndPlay(_station1);
      await _flush();

      backend.simulateSkipNextRequest();
      await _flush();
      expect(station().loadedVideoId, 'station_2');

      backend.simulateSkipPreviousRequest();
      await _flush();
      expect(station().loadedVideoId, 'station_1');
    });

    test('ロック画面の次へ・前へは両端で循環し、操作の向きを残す（#288）', () async {
      final controller = container.read(stationControllerProvider.notifier);
      await controller.openAndPlay(_station1);
      await _flush();
      final count = station().items.length;

      backend.simulateSkipPreviousRequest();
      await _flush();
      expect(station().index, count - 1);
      expect(station().switchStep, -1);
      expect(station().loadedVideoId, station().items.last.videoId);

      backend.simulateSkipNextRequest();
      await _flush();
      expect(station().index, 0);
      expect(station().switchStep, 1);
      expect(station().loadedVideoId, 'station_1');

      // 向きの無い切り替えでは 0 に戻る。
      controller.onPageChanged(1);
      expect(station().switchStep, 0);
    });

    test('ステーション所有中のロック画面の再生は、ステーションを再開する', () async {
      final controller = container.read(stationControllerProvider.notifier);
      await controller.openAndPlay(_station1);
      await _flush();
      await controller.togglePlayPause();
      await _flush();
      expect(station().status, StationPlaybackStatus.paused);

      backend.simulateRemotePlayRequest();
      await _flush();
      expect(station().status, StationPlaybackStatus.playing);
      expect(backend.lastLoadedUrl, 'https://live.invalid/station_1.m3u8');
    });
  });

  group('一覧（A7）', () {
    test('固定 → ホーム → 履歴 → 検索の順で、重複とステーション以外を除く', () {
      const pinned = YtmTrack(
        videoId: 'p',
        title: 'P',
        artist: 'x',
        liveKind: YtmLiveKind.station,
      );
      final result = buildStationCatalog(
        pinned: const [pinned],
        home: const [_songA, _station1, pinned],
        history: const [_station2, _station1],
        search: const [_station3, _liveOther, _station2],
      );
      expect(result.map((t) => t.videoId), [
        'p',
        'station_1',
        'station_2',
        'station_3',
      ]);
    });

    test('一覧に無いものは先頭に一時項目として置き、次の一時項目と入れ替える', () async {
      final controller = container.read(stationControllerProvider.notifier);
      await controller.openAndPlay(_liveOther);
      await _flush();
      expect(station().items.first.videoId, 'live_x');
      expect(station().index, 0);

      // 縦スワイプしても一時項目は残る。
      controller.onPageChanged(2);
      expect(station().items.first.videoId, 'live_x');

      const another = YtmTrack(
        videoId: 'station_new',
        title: 'New',
        artist: 'x',
        liveKind: YtmLiveKind.station,
      );
      await controller.openAndPlay(another);
      await _flush();
      expect(station().items.map((t) => t.videoId), [
        'station_new',
        'station_1',
        'station_2',
        'station_3',
      ]);
    });

    test('一覧にあるものを開くと、その位置へ移る（一時項目にしない）', () async {
      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station3);
      await _flush();
      expect(station().temporary, isNull);
      expect(station().index, 2);
    });
  });

  group('履歴（A10）', () {
    test('音が出たら 1 回だけ記録し、一時停止→再開では記録し直さない', () async {
      final controller = container.read(stationControllerProvider.notifier);
      await controller.openAndPlay(_station1);
      await _flush();
      await controller.togglePlayPause();
      await controller.togglePlayPause();
      await _flush();

      expect(container.read(stationHistoryProvider).map((t) => t.videoId), [
        'station_1',
      ]);
      final recent = container.read(playerControllerProvider).recentTracks;
      expect(recent.where((t) => t.videoId == 'station_1'), hasLength(1));
    });

    test('ライブ配信はダウンロードできない（単曲・まとめて）', () async {
      final downloads = container.read(downloadControllerProvider.notifier);
      await downloads.downloadTrack(_station1);
      final added = await downloads.downloadTracks([_station2, _liveOther]);
      await _flush();
      expect(added, 0);
      final state = container.read(downloadControllerProvider);
      expect(state.taskFor('station_1'), isNull);
      expect(state.taskFor('station_2'), isNull);
      expect(state.taskFor('live_x'), isNull);
    });

    test('removing the playing station keeps it until another one is shown '
        '(#301)', () async {
      await const StationHistoryStore().save([_station1, _station2, _station3]);
      final fresh = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(backend),
          // Listed for nothing but the history.
          stationUnfilteredCatalogProvider.overrideWith(
            (ref) => ref.watch(stationHistoryProvider),
          ),
        ],
      );
      addTearDown(fresh.dispose);
      StationState station() => fresh.read(stationControllerProvider);
      List<String> items() => [for (final t in station().items) t.videoId];
      final controller = fresh.read(stationControllerProvider.notifier);
      await _flush();
      await controller.ensurePlayingCurrent();
      await controller.skip(1);
      await _flush();
      final playing = station().loadedVideoId!;
      expect(station().temporary, isNull);
      final before = items();
      final index = station().index;

      await fresh.read(stationHistoryProvider.notifier).remove(playing);
      await _flush();
      expect(items(), before);
      expect(station().index, index);
      expect(station().loadedVideoId, playing);
      expect(station().status, StationPlaybackStatus.playing);
      final saved = await const StationHistoryStore().load();
      expect(saved.map((t) => t.videoId), isNot(contains(playing)));

      await controller.skip(1);
      await _flush();
      expect(station().loadedVideoId, isNot(playing));
      expect(station().status, StationPlaybackStatus.playing);
      expect(items(), isNot(contains(playing)));
      expect(items(), hasLength(2));
    });

    test('a station removed right after the start stays removed', () async {
      await const StationHistoryStore().save([_station1, _station2]);
      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      await fresh.read(stationHistoryProvider.notifier).remove('station_1');
      expect(fresh.read(stationHistoryProvider).map((t) => t.videoId), [
        'station_2',
      ]);
    });

    test('ステーション以外のライブはステーション履歴に入れない', () async {
      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_liveOther);
      await _flush();
      expect(container.read(stationHistoryProvider), isEmpty);
    });
  });

  group('間欠的な失敗（#104）', () {
    late Duration originalRetryDelay;
    setUp(() {
      originalRetryDelay = StationController.resolveRetryDelay;
      StationController.resolveRetryDelay = Duration.zero;
    });
    tearDown(() => StationController.resolveRetryDelay = originalRetryDelay);

    test('音源の解決に 1 回失敗しても、自動で解決し直して再生する', () async {
      api.liveResolveFailuresRemaining = 1;
      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station1);
      await _flush();
      expect(api.liveResolveCalls, ['station_1', 'station_1']);
      expect(station().status, StationPlaybackStatus.playing);
      expect(station().errorMessage, isNull);
    });

    test('解決が続けて失敗したときだけ、失敗を表示する', () async {
      api.liveResolveFailuresRemaining = StationController.resolveAttempts;
      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station1);
      await _flush();
      expect(
        api.liveResolveCalls,
        hasLength(StationController.resolveAttempts),
      );
      expect(station().status, StationPlaybackStatus.error);

      // 再生ボタンでやり直すと、また解決して再生する。
      await container
          .read(stationControllerProvider.notifier)
          .togglePlayPause();
      await _flush();
      expect(station().status, StationPlaybackStatus.playing);
    });

    test('再生エラーは決まった回数まで解決し直し、超えたら失敗を表示する', () async {
      await container
          .read(stationControllerProvider.notifier)
          .openAndPlay(_station1);
      await _flush();
      expect(station().status, StationPlaybackStatus.playing);
      api.liveResolveCalls.clear();

      for (var i = 0; i < StationController.maxRecoveryAttempts; i++) {
        backend.simulateError(
          const AppMessage(AppMessageKind.streamUnavailable),
        );
        await _flush();
        expect(station().status, StationPlaybackStatus.playing, reason: '$i');
      }
      expect(
        api.liveResolveCalls,
        hasLength(StationController.maxRecoveryAttempts),
      );

      backend.simulateError(const AppMessage(AppMessageKind.streamUnavailable));
      await _flush();
      expect(station().status, StationPlaybackStatus.error);
    });
  });

  test('バックエンドの状態はステーション所有中だけ曲側へ反映しない', () async {
    final player = container.read(playerControllerProvider.notifier);
    await player.playQueue([_songA]);
    await _flush();
    await container
        .read(stationControllerProvider.notifier)
        .openAndPlay(_station1);
    await _flush();
    backend.simulateStateOnly(PlayerPlaybackStatus.playing);
    await _flush();
    expect(container.read(playerControllerProvider).isPlaying, isFalse);
  });
}
