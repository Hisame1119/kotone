import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/domain/stream_retry_policy.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playback_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

const _a = YtmTrack(
  videoId: 'a',
  title: 'A',
  artist: 'X',
  durationSeconds: 180,
);
const _b = YtmTrack(
  videoId: 'b',
  title: 'B',
  artist: 'X',
  durationSeconds: 200,
);

YtmStreamInfo _stream(String id, int n, {bool withFallback = false}) =>
    YtmStreamInfo(
      videoId: id,
      url: 'https://r1.googlevideo.com/videoplayback?id=$id&n=$n',
      fallbackUrl: withFallback
          ? 'https://r2.googlevideo.com/videoplayback?id=$id&n=$n'
          : null,
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: 180,
      expiresAt: DateTime.now().add(const Duration(hours: 6)),
    );

typedef _Call = ({String id, Duration at, bool premium});

/// Answers like the plain API: a stream, null, or an exception.
class _Api implements YtmApiClient {
  final List<_Call> calls = [];
  Duration Function() now = () => Duration.zero;

  /// Fails while this returns true.
  bool Function(String id, int n) fails = (_, _) => false;
  Object? error;

  /// Holds the answer back, ignoring cancellation.
  Completer<void>? gate;

  bool withFallback = false;

  int count(String id) => calls.where((c) => c.id == id).length;

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.cancel,
      );
    }
    calls.add((id: videoId, at: now(), premium: allowPremium));
    final n = count(videoId);
    final failed = fails(videoId, n);
    final pendingError = error;
    await gate?.future;
    if (!failed) return _stream(videoId, n, withFallback: withFallback);
    if (pendingError != null) throw pendingError;
    return null;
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
  }) async => null;

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// Reports the kind of failure, like the real client.
class _KindApi extends _Api implements YtmPlaybackStreamApi {
  YtmStreamFailure kind = YtmStreamFailure.transient;

  @override
  Future<YtmStreamAttempt> resolvePlaybackStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    final stream = await resolveAudioStream(
      videoId,
      cancelToken: cancelToken,
      track: track,
      allowPremium: allowPremium,
    );
    return stream == null
        ? YtmStreamAttempt.failed(kind)
        : YtmStreamAttempt.success(stream);
  }
}

class _VideoApi extends _Api implements YtmPairingApi, YtmVideoStreamApi {
  bool videoFails = false;
  int videoCalls = 0;

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async => const YtmTrackPairing.paired(
    songTrack: _a,
    videoTrack: YtmTrack(
      videoId: 'mv',
      title: 'A (MV)',
      artist: 'X',
      durationSeconds: 200,
      itemType: YtmItemType.video,
      musicVideoType: YtmMusicVideoType.omv,
    ),
    videoOffsetMs: 10000,
    fromOfficialCounterpart: true,
  );

  @override
  void clearPairingCache() {}

  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    videoCalls++;
    if (videoFails) return null;
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://video.example/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 1500000,
      durationSeconds: 200,
      durationMs: 200000,
      isHls: true,
      hasVideo: true,
    );
  }
}

/// Reports load failures through the state stream, like the native engine.
class _Engine extends MockAudioBackend {
  int loads = 0;
  int failLoads = 0;

  /// Loads that report an error and then recover through the fallback
  /// source inside the same setAudioSource call (#263).
  int recoverLoads = 0;
  final List<int> seeks = [];

  /// Length reported for the n-th load (0 = not reported).
  int Function(int load) rawFor = (_) => 0;
  int rawMs = 0;

  /// Sent along with the next state only.
  int? missingFromMs;

  @override
  Stream<AudioBackendState> get stateStream => super.stateStream.map(
    (s) => AudioBackendState(
      status: s.status,
      durationMs: s.durationMs,
      rawDurationMs: rawMs,
      missingMediaFromMs: _takeMissing(),
      errorMessage: s.errorMessage,
    ),
  );

  @override
  Future<void> setAudioSource({
    required String url,
    required YtmTrack track,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
    bool keepExternalPlayback = false,
    bool eagerPlay = false,
  }) async {
    loads++;
    rawMs = rawFor(loads);
    if (failLoads > 0) {
      failLoads--;
      simulateError(const AppMessage.server('load failed'));
      return;
    }
    if (recoverLoads > 0) {
      recoverLoads--;
      simulateError(const AppMessage.server('primary failed'));
      await super.setAudioSource(
        url: fallbackUrl ?? url,
        track: track,
        headers: headers,
        initialPositionMs: initialPositionMs,
        fallbackUrl: fallbackUrl,
        isLive: isLive,
        keepExternalPlayback: keepExternalPlayback,
        eagerPlay: eagerPlay,
      );
      return;
    }
    await super.setAudioSource(
      url: url,
      track: track,
      headers: headers,
      initialPositionMs: initialPositionMs,
      fallbackUrl: fallbackUrl,
      isLive: isLive,
      keepExternalPlayback: keepExternalPlayback,
      eagerPlay: eagerPlay,
    );
  }

  int? _takeMissing() {
    final value = missingFromMs;
    missingFromMs = null;
    return value;
  }

  @override
  Future<void> seek(int positionMs) {
    seeks.add(positionMs);
    return super.seek(positionMs);
  }
}

class _Bench {
  _Bench(this.tester, this.api) {
    container = ProviderContainer(
      overrides: [
        ytmInnerTubeClientProvider.overrideWithValue(api),
        audioBackendProvider.overrideWithValue(engine),
        videoBackendProvider.overrideWithValue(video),
        offlineMediaStoreProvider.overrideWithValue(store),
        onlineCheckerProvider.overrideWithValue(() async => true),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: const []),
        ),
      ],
    );
    api.now = now;
    player.monotonicNow = now;
    container.listen(playerControllerProvider, (_, next) => seen.add(next));
  }

  final WidgetTester tester;
  final _Api api;
  final engine = _Engine();
  final video = MockVideoBackend();
  final store = InMemoryOfflineMediaStore();
  final List<PlayerQueueState> seen = [];
  late final ProviderContainer container;
  late final DateTime _start = tester.binding.clock.now();

  Duration now() => tester.binding.clock.now().difference(_start);

  PlayerController get player =>
      container.read(playerControllerProvider.notifier);
  PlayerQueueState get state => container.read(playerControllerProvider);

  Future<void> wait([Duration time = const Duration(milliseconds: 100)]) async {
    const step = Duration(milliseconds: 50);
    for (var t = Duration.zero; t < time; t += step) {
      await tester.pump(step);
    }
  }

  /// Like [wait], but the engine plays on whether or not it has any sound.
  Future<void> run(Duration time) async {
    const step = Duration(milliseconds: 50);
    for (var t = Duration.zero; t < time; t += step) {
      if (engine.status == PlayerPlaybackStatus.playing) {
        engine.simulatePosition(engine.currentPositionMs + step.inMilliseconds);
      }
      await tester.pump(step);
    }
  }

  Future<void> play([List<YtmTrack> queue = const [_a, _b]]) async {
    unawaited(player.playQueue(queue));
    await wait();
  }

  void fail() => engine.simulateError(const AppMessage.server('HTTP 403'));

  bool get sawError => seen.any(
    (s) => s.status == PlayerPlaybackStatus.error || s.errorMessage != null,
  );
}

void _retryTest(
  String name,
  Future<void> Function(_Bench t) body, {
  _Api Function()? api,
}) {
  testWidgets(name, (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bench = _Bench(tester, (api ?? _Api.new)());
    try {
      await body(bench);
    } finally {
      bench.container.dispose();
      await tester.pump(const Duration(seconds: 1));
    }
  });
}

void main() {
  const s = Duration(seconds: 1);

  group('policy', () {
    test('spaces attempts and starts none after the budget', () {
      final policy = StreamRetryPolicy();
      var now = const Duration(minutes: 5);
      final start = now;
      final waits = <int>[];
      while (true) {
        final delay = policy.onFailure(YtmStreamFailure.transient, now);
        if (delay == null) break;
        waits.add(delay.inSeconds);
        now += delay;
        expect(now - start, lessThan(StreamRetryPolicy.budget));
      }
      expect(waits, [1, 2, 3, 5, 5, 5, 5]);
    });

    test('counts attempt time from the first failure', () {
      final policy = StreamRetryPolicy();
      expect(policy.onFailure(YtmStreamFailure.transient, s), isNotNull);
      expect(policy.onFailure(YtmStreamFailure.transient, s * 31), isNull);
    });

    test('stops at once on 429 and after two unavailable in a row', () {
      expect(
        StreamRetryPolicy().onFailure(YtmStreamFailure.rateLimited, s),
        isNull,
      );
      final policy = StreamRetryPolicy();
      expect(policy.onFailure(YtmStreamFailure.unavailable, s), isNotNull);
      expect(policy.onFailure(YtmStreamFailure.transient, s * 2), isNotNull);
      expect(policy.onFailure(YtmStreamFailure.unavailable, s * 3), isNotNull);
      expect(policy.onFailure(YtmStreamFailure.unavailable, s * 4), isNull);
    });
  });

  group('start position (#159)', () {
    Future<void> resume(_Bench t, [int ms = 90000]) async {
      unawaited(t.player.playTrack(_a, queue: [_a], startPositionMs: ms));
      await t.wait();
    }

    _retryTest('starts there and shows it while loading', (t) async {
      t.api.gate = Completer<void>();
      await resume(t);
      expect(t.state.status, PlayerPlaybackStatus.loading);
      expect(t.state.positionMs, 90000);
      expect(t.player.currentPlaybackPositionMs, 90000);
      t.api.gate!.complete();
      await t.wait();
      expect(t.state.isPlaying, isTrue);
      expect(t.engine.currentPositionMs, 90000);
      expect(t.state.queue, [_a]);
    });

    _retryTest('a position at or past the end starts over', (t) async {
      await resume(t, 180000);
      expect(t.engine.currentPositionMs, 0);
      await resume(t, -5);
      expect(t.engine.currentPositionMs, 0);
    });

    _retryTest('survives a failed first attempt', (t) async {
      t.api.fails = (_, n) => n == 1;
      await resume(t);
      expect(t.engine.loads, 0);
      await t.wait(s * 2);
      expect(t.api.count('a'), 2);
      expect(t.engine.currentPositionMs, 90000);
    });

    _retryTest('a seek while retrying wins', (t) async {
      t.api.fails = (_, n) => n == 1;
      await resume(t);
      unawaited(t.player.seekToMs(30000));
      await t.wait(s * 2);
      expect(t.engine.currentPositionMs, 30000);
    });

    _retryTest('an engine failure resumes from where it was', (t) async {
      await resume(t);
      t.fail();
      await t.wait(s * 3);
      expect(t.engine.loads, 2);
      expect(t.engine.currentPositionMs, 90000);
    });

    _retryTest('a downloaded track starts there too', (t) async {
      await t.store.saveTrack(
        record: DownloadedTrackRecord(
          track: _a,
          mimeType: 'audio/mp4',
          audioSizeBytes: 3,
          durationMs: 180000,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3]),
      );
      await resume(t);
      expect(t.api.calls, isEmpty);
      expect(t.engine.currentPositionMs, 90000);
    });

    _retryTest('the next play starts from the beginning', (t) async {
      await resume(t);
      unawaited(t.player.playTrack(_b, queue: [_b]));
      await t.wait();
      expect(t.engine.currentPositionMs, 0);
      expect(t.state.positionMs, 0);
    });
  });

  group('track start', () {
    _retryTest('empty results are retried until a stream arrives', (t) async {
      t.api.fails = (_, n) => n <= 3;
      await t.play();
      expect(t.state.status, PlayerPlaybackStatus.loading);
      await t.wait(s * 10);
      expect(t.api.count('a'), 4);
      expect(t.state.isPlaying, isTrue);
      expect(t.sawError, isFalse);
    });

    _retryTest('exceptions are retried too', (t) async {
      t.api
        ..fails = ((_, n) => n <= 2)
        ..error = DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.connectionError,
        );
      await t.play();
      await t.wait(s * 5);
      expect(t.state.isPlaying, isTrue);
      expect(t.sawError, isFalse);
    });

    _retryTest('auto-advance persists as well', (t) async {
      t.api.fails = (id, n) => id == 'b' && n <= 2;
      await t.play();
      t.engine.simulateCompleted();
      await t.wait(s * 5);
      expect(t.state.currentTrack?.videoId, 'b');
      expect(t.state.isPlaying, isTrue);
      expect(t.sawError, isFalse);
    });

    _retryTest('gives up after about 30 s, without skipping', (t) async {
      t.api.fails = (_, _) => true;
      await t.play();
      await t.wait(s * 25);
      expect(t.state.status, PlayerPlaybackStatus.loading);
      expect(t.state.isLoadingStream, isTrue);
      expect(t.sawError, isFalse);

      await t.wait(s * 60);
      expect(t.state.status, PlayerPlaybackStatus.error);
      expect(t.state.isLoadingStream, isFalse);
      expect(t.state.errorMessage?.kind, AppMessageKind.streamUnavailable);
      expect(t.state.currentTrack?.videoId, 'a');
      expect(t.api.count('b'), 0);
      expect(
        t.api.calls.last.at - t.api.calls.first.at,
        lessThan(StreamRetryPolicy.budget),
      );

      // Play tries again with the same persistence.
      final before = t.api.calls.length;
      t.api.fails = (_, n) => n < before + 4;
      unawaited(t.player.togglePlayPause());
      await t.wait(s * 10);
      expect(t.state.isPlaying, isTrue);
      expect(t.api.calls.length, before + 4);
      expect(t.api.calls.every((c) => c.premium), isTrue);
    });

    _retryTest('an engine load failure is retried', (t) async {
      t.engine.failLoads = 2;
      await t.play();
      await t.wait(s * 5);
      expect(t.engine.loads, 3);
      expect(t.state.isPlaying, isTrue);
      expect(t.sawError, isFalse);
      // The signed-in stream itself may be the problem.
      expect([for (final c in t.api.calls) c.premium], [true, false, false]);
    });

    _retryTest(
      'an error during fallback load that recovers does not re-acquire (#263)',
      (t) async {
        t.api.withFallback = true;
        t.engine.recoverLoads = 1;
        await t.play();
        await t.wait(s);
        expect(t.engine.loads, 1);
        expect(t.api.count('a'), 1);
        expect(t.state.isPlaying, isTrue);
        expect(t.sawError, isFalse);
        expect(t.engine.lastEagerPlay, isTrue);
      },
    );

    _retryTest(
      'a track completing during its load advances to the next (#263)',
      (t) async {
        final gate = Completer<void>();
        t.engine.loadGate = gate;
        await t.play();
        expect(t.state.isLoadingStream, isTrue);
        expect(t.engine.lastEagerPlay, isTrue);
        // The eagerly started short track finishes before the load settles.
        t.engine.simulateStateOnly(PlayerPlaybackStatus.completed);
        t.engine.simulateCompleted();
        gate.complete();
        await t.wait();
        expect(t.state.currentTrack?.videoId, 'b');
        expect(t.state.isPlaying, isTrue);
      },
    );

    _retryTest('normal playback takes one attempt', (t) async {
      await t.play();
      expect(t.state.isPlaying, isTrue);
      await t.wait(s * 40);
      expect(t.api.calls, hasLength(1));
      expect(t.engine.remotePlayHandledExternally, isFalse);
    });

    _retryTest('a downloaded track never touches the network', (t) async {
      await t.store.saveTrack(
        record: DownloadedTrackRecord(
          track: _a,
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
      t.api.fails = (_, _) => true;
      await t.play();
      await t.wait(s * 5);
      expect(t.state.isPlaying, isTrue);
      expect(t.api.calls, isEmpty);
    });
  });

  group('failure kinds', () {
    _retryTest('429 stops at once', (t) async {
      t.api
        ..fails = ((_, _) => true)
        ..error = DioException(
          requestOptions: RequestOptions(),
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: RequestOptions(), statusCode: 429),
        );
      await t.play();
      expect(t.state.status, PlayerPlaybackStatus.error);
      expect(t.state.errorMessage?.kind, AppMessageKind.rateLimited);
      await t.wait(s * 40);
      expect(t.api.calls, hasLength(1));
    });

    _retryTest('an unavailable track stops after two answers', (t) async {
      (t.api as _KindApi).kind = YtmStreamFailure.unavailable;
      t.api.fails = (_, _) => true;
      await t.play();
      expect(t.state.status, PlayerPlaybackStatus.loading);
      await t.wait(s * 2);
      expect(t.state.status, PlayerPlaybackStatus.error);
      expect(t.state.errorMessage?.kind, AppMessageKind.streamUnavailable);
      await t.wait(s * 40);
      expect(t.api.calls, hasLength(2));
    }, api: _KindApi.new);
  });

  group('mid-track', () {
    _retryTest('resumes at the same position, more than once', (t) async {
      await t.play();
      for (final position in [42000, 90000, 120000]) {
        t.engine.simulatePosition(position);
        await t.wait();
        final n = t.api.count('a');
        t.api.fails = (_, k) => k <= n + 2;
        t.fail();
        await t.wait();
        expect(t.state.status, PlayerPlaybackStatus.loading);
        expect(t.state.positionMs, position);
        await t.wait(s * 8);
        expect(t.state.isPlaying, isTrue);
        expect(t.engine.currentPositionMs, position);
        // Long enough to end the incident.
        await t.wait(s * 6);
      }
      expect(t.sawError, isFalse);
    });

    _retryTest('quick repeated failures share one budget', (t) async {
      await t.play();
      t.engine.simulatePosition(42000);
      await t.wait();
      final start = t.now();
      while (t.state.status != PlayerPlaybackStatus.error &&
          t.now() - start < s * 120) {
        if (t.state.isPlaying) t.fail();
        await t.wait(s);
      }
      expect(t.now() - start, lessThan(s * 35));
      expect(t.api.calls.length, lessThan(12));
      expect(t.state.positionMs, 42000);
    });

    _retryTest('a seek moves the resume position only', (t) async {
      await t.play();
      t.engine.simulatePosition(42000);
      await t.wait();
      t.api.fails = (_, n) => n <= 4;
      t.fail();
      await t.wait(s * 2);
      final calls = t.api.calls.length;
      unawaited(t.player.seekToMs(100000));
      await t.wait();
      expect(t.state.positionMs, 100000);
      expect(t.api.calls.length, calls);
      expect(t.engine.seeks, isEmpty);
      expect(t.player.currentPlaybackPositionMs, 100000);
      await t.wait(s * 10);
      expect(t.state.isPlaying, isTrue);
      expect(t.engine.currentPositionMs, 100000);
      expect(t.api.calls.length, 5);
    });
  });

  group('cancel', () {
    _retryTest('changing the track while waiting stops retries', (t) async {
      t.api.fails = (id, _) => id == 'a';
      await t.play();
      await t.wait(s * 2);
      final calls = t.api.count('a');
      unawaited(t.player.skipToNext());
      await t.wait();
      expect(t.state.currentTrack?.videoId, 'b');
      expect(t.state.isPlaying, isTrue);
      await t.wait(s * 40);
      expect(t.api.count('a'), calls);
      expect(t.sawError, isFalse);
    });

    _retryTest('a late failure does not reach the new track', (t) async {
      final gate = t.api.gate = Completer<void>();
      t.api
        ..fails = ((id, _) => id == 'a')
        ..error = StateError('late');
      await t.play();
      t.api.gate = null;
      unawaited(t.player.skipToNext());
      await t.wait();
      gate.complete();
      await t.wait(s * 40);
      expect(t.state.currentTrack?.videoId, 'b');
      expect(t.state.isPlaying, isTrue);
      expect(t.api.count('a'), 1);
      expect(t.sawError, isFalse);
    });

    _retryTest('an old recovery does not end the new one', (t) async {
      await t.play();
      final gate = t.api.gate = Completer<void>();
      t.fail();
      await t.wait();
      t.api
        ..gate = null
        ..fails = ((id, n) => id == 'b' && n <= 3);
      unawaited(t.player.skipToNext());
      await t.wait();
      gate.complete();
      await t.wait(s * 10);
      expect(t.state.currentTrack?.videoId, 'b');
      expect(t.state.isPlaying, isTrue);
      expect(t.api.count('b'), 4);
    });

    _retryTest('a station takes over and the song comes back', (t) async {
      await t.play();
      t.engine.simulatePosition(42000);
      await t.wait();
      t.api.fails = (_, _) => true;
      t.fail();
      await t.wait(s * 2);
      final calls = t.api.calls.length;
      unawaited(t.player.suspendForStation());
      await t.wait(s * 40);
      expect(t.api.calls.length, calls);
      expect(t.state.status, PlayerPlaybackStatus.paused);
      expect(t.state.positionMs, 42000);

      t.api.fails = (_, n) => n <= calls + 2;
      unawaited(t.player.togglePlayPause());
      await t.wait(s * 10);
      expect(t.state.isPlaying, isTrue);
      expect(t.engine.currentPositionMs, 42000);
      expect(t.engine.remotePlayHandledExternally, isFalse);
    });

    _retryTest('closing the queue stops retries', (t) async {
      t.api.fails = (_, _) => true;
      await t.play();
      unawaited(t.player.clearQueueAndStop());
      await t.wait(s * 40);
      expect(t.api.calls, hasLength(1));
      expect(t.state.status, PlayerPlaybackStatus.idle);
    });
  });

  group('pause and play', () {
    _retryTest('pause stops retries, play gets a new budget', (t) async {
      t.api.fails = (_, _) => true;
      await t.play();
      await t.wait(s * 20);
      unawaited(t.player.togglePlayPause());
      await t.wait();
      final calls = t.api.calls.length;
      expect(t.state.status, PlayerPlaybackStatus.paused);
      expect(t.state.isLoadingStream, isFalse);
      await t.wait(s * 40);
      expect(t.api.calls.length, calls);
      expect(t.state.status, PlayerPlaybackStatus.paused);

      unawaited(t.player.seekToMs(30000));
      unawaited(t.player.togglePlayPause());
      await t.wait(s * 20);
      expect(t.state.status, PlayerPlaybackStatus.loading);
      t.api.fails = (_, _) => false;
      await t.wait(s * 6);
      expect(t.state.isPlaying, isTrue);
      expect(t.engine.currentPositionMs, 30000);
      expect(t.sawError, isFalse);
    });

    _retryTest('repeated play presses are ignored', (t) async {
      t.api.fails = (_, _) => true;
      await t.play();
      unawaited(t.player.togglePlayPause());
      unawaited(t.player.togglePlayPause());
      await t.wait();
      expect(t.state.status, PlayerPlaybackStatus.loading);
      expect(t.api.calls, hasLength(1));
      await t.wait(s * 60);
      expect(t.state.status, PlayerPlaybackStatus.error);
    });

    _retryTest('system play is ignored while loading, system pause stops', (
      t,
    ) async {
      t.api.fails = (_, _) => true;
      await t.play();
      t.engine.simulateRemotePlayRequest();
      await t.wait();
      expect(t.state.status, PlayerPlaybackStatus.loading);
      expect(t.engine.status, isNot(PlayerPlaybackStatus.playing));
      expect(t.api.calls, hasLength(1));

      t.engine.simulatePauseRequest();
      await t.wait(s * 40);
      expect(t.api.calls, hasLength(1));
      expect(t.state.status, PlayerPlaybackStatus.paused);

      t.api.fails = (_, _) => false;
      t.engine.simulateRemotePlayRequest();
      await t.wait();
      expect(t.state.isPlaying, isTrue);
      expect(t.engine.remotePlayHandledExternally, isFalse);
    });

    _retryTest('the sleep timer stops retries', (t) async {
      t.api.fails = (_, _) => true;
      await t.play();
      t.player.setSleepTimer(s * 3);
      await t.wait(s * 4);
      final calls = t.api.calls.length;
      await t.wait(s * 40);
      expect(t.api.calls.length, calls);
      expect(t.state.status, PlayerPlaybackStatus.paused);
    });
  });

  group('video', () {
    Future<void> switchToVideo(_Bench t) async {
      await t.player.setVideoSurfaceVisible(true);
      await t.play(const [_a]);
      unawaited(t.player.setMediaMode(PlayerMediaMode.video));
      await t.wait();
      await t.wait();
      expect(t.state.isUsingVideoBackend, isTrue);
    }

    _retryTest('one failed recovery falls back to audio, which persists', (
      t,
    ) async {
      final api = t.api as _VideoApi;
      await switchToVideo(t);
      t.video.simulatePosition(50000);
      await t.wait();
      api.videoFails = true;
      final videoCalls = api.videoCalls;
      final n = api.count('a');
      api.fails = (_, k) => k <= n + 3;
      t.video.simulateError(const AppMessage.server('HTTP 403'));
      await t.wait(s * 10);
      expect(api.videoCalls, videoCalls + 1);
      expect(t.state.isUsingVideoBackend, isFalse);
      expect(t.state.isPlaying, isTrue);
      expect(t.engine.currentPositionMs, 40000);
    }, api: _VideoApi.new);

    _retryTest('switching to video stops the audio acquisition', (t) async {
      t.api.fails = (_, _) => true;
      await switchToVideo(t);
      expect(t.state.isPlaying, isTrue);
      // The position never moves here; without media ahead it would count as
      // stuck (#397).
      t.video.simulateBufferedPosition(100000);
      final calls = t.api.calls.length;
      await t.wait(s * 40);
      expect(t.api.calls.length, calls);
      expect(t.state.isPlaying, isTrue);
    }, api: _VideoApi.new);
  });

  group('missing segments (#263)', () {
    _retryTest('playback goes on from where the media ends', (t) async {
      unawaited(t.player.playTrack(_a, queue: [_a], startPositionMs: 60000));
      await t.wait();
      t.engine.simulatePosition(73000);
      t.engine.missingFromMs = 70000;
      await t.engine.play();
      await t.wait(s * 2);
      expect(t.engine.loads, 2);
      expect(t.engine.currentPositionMs, 70000);
      expect(t.state.isPlaying, isTrue);
      expect(t.sawError, isFalse);
      expect(t.api.calls.map((c) => c.premium), everyElement(isTrue));
    });

    _retryTest('nothing happens while paused', (t) async {
      await t.play();
      await t.player.togglePlayPause();
      t.engine.missingFromMs = 70000;
      t.engine.simulateStateOnly(PlayerPlaybackStatus.paused);
      await t.wait(s * 2);
      expect(t.engine.loads, 1);
      expect(t.state.status, PlayerPlaybackStatus.paused);
    });
  });

  group('partly loaded stream (#221)', () {
    // 180 s declared, seven fragments loaded: sound until 69845 ms.
    const partial = 180000 + 69845;
    const complete = 180000 * 2 - 46;

    Future<void> startAt(_Bench t, int ms) async {
      unawaited(t.player.playTrack(_a, queue: [_a, _b], startPositionMs: ms));
      await t.wait();
    }

    _retryTest('is acquired again where the sound ends', (t) async {
      t.engine.rawFor = (n) => n == 1 ? partial : complete;
      await startAt(t, 60000);
      await t.run(s * 9);
      expect(t.engine.loads, 1);
      await t.run(s * 2);
      expect(t.engine.loads, 2);
      expect(t.state.isPlaying, isTrue);
      expect(
        t.player.currentPlaybackPositionMs,
        inInclusiveRange(69345, 71500),
      );
      await t.run(s * 20);
      expect(t.engine.loads, 2);
      expect(t.player.currentPlaybackPositionMs, greaterThan(85000));
      expect(t.api.calls.map((c) => c.premium), everyElement(isTrue));
      expect(t.sawError, isFalse);
    });

    _retryTest('seeking back and replaying gets past the spot', (t) async {
      t.engine.rawFor = (n) => n == 1 ? partial : complete;
      await startAt(t, 60000);
      await t.player.seekToMs(55000);
      await t.run(s * 14);
      expect(t.engine.loads, 1);
      await t.run(s * 10);
      expect(t.engine.loads, 2);
      expect(t.player.currentPlaybackPositionMs, greaterThan(75000));
      expect(t.state.isPlaying, isTrue);
    });

    _retryTest('a seek beyond the sound resumes at its target', (t) async {
      t.engine.rawFor = (n) => n == 1 ? partial : complete;
      await startAt(t, 10000);
      await t.player.seekToMs(120000);
      await t.run(s);
      expect(t.engine.loads, 2);
      expect(t.state.isPlaying, isTrue);
      expect(
        t.player.currentPlaybackPositionMs,
        inInclusiveRange(120000, 121000),
      );
    });

    _retryTest('gives up with an error instead of playing silence', (t) async {
      t.engine.rawFor = (_) => partial;
      await startAt(t, 69000);
      await t.run(s * 20);
      expect(t.sawError, isFalse);
      expect(t.engine.loads, greaterThan(3));
      await t.run(s * 20);
      expect(t.state.status, PlayerPlaybackStatus.error);
      expect(t.engine.status, PlayerPlaybackStatus.paused);
      expect(t.api.calls.map((c) => c.premium), everyElement(isTrue));
      final loads = t.engine.loads;
      final position = t.player.currentPlaybackPositionMs;
      t.engine.simulatePosition(100000);
      await t.run(s * 5);
      expect(t.engine.loads, loads);
      expect(t.player.currentPlaybackPositionMs, position);

      // The next play tries again.
      t.engine.rawFor = (_) => complete;
      unawaited(t.player.togglePlayPause());
      await t.run(s * 5);
      expect(t.state.isPlaying, isTrue);
      expect(t.player.currentPlaybackPositionMs, greaterThan(position));
    });

    _retryTest('changing the track while recovering plays the new one', (
      t,
    ) async {
      t.engine.rawFor = (_) => partial;
      await startAt(t, 69000);
      await t.run(s * 2);
      t.engine.rawFor = (_) => complete;
      unawaited(t.player.skipToNext());
      await t.wait();
      final loads = t.engine.loads;
      await t.run(s * 40);
      expect(t.state.currentTrack?.videoId, 'b');
      expect(t.state.isPlaying, isTrue);
      expect(t.engine.loads, loads);
      expect(t.sawError, isFalse);
    });

    _retryTest('nothing happens while paused', (t) async {
      t.engine.rawFor = (_) => partial;
      await startAt(t, 10000);
      await t.player.togglePlayPause();
      await t.player.seekToMs(120000);
      await t.wait(s * 5);
      expect(t.engine.loads, 1);
      expect(t.state.status, PlayerPlaybackStatus.paused);
    });

    _retryTest('complete, unknown and growing sources are left alone', (
      t,
    ) async {
      for (final raw in [complete, 180000, 0]) {
        t.engine.rawFor = (_) => raw;
        await startAt(t, 60000);
        final loads = t.engine.loads;
        await t.run(s * 20);
        expect(t.engine.loads, loads, reason: '$raw');
      }
      t.engine.rawFor = (_) => partial;
      await startAt(t, 60000);
      final loads = t.engine.loads;
      // The remaining fragments arrive during playback.
      t.engine.rawMs = complete;
      await t.engine.play();
      await t.run(s * 20);
      expect(t.engine.loads, loads);
      expect(t.player.currentPlaybackPositionMs, greaterThan(75000));
    });
  });
}
