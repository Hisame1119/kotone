import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/domain/stream_prefetch_manager.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/audio_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playback_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

const _trackA = YtmTrack(
  videoId: 'vid_secret_a',
  title: 'SecretTitleAlpha',
  artist: 'ArtistOne',
  durationSeconds: 180,
);
const _trackB = YtmTrack(
  videoId: 'vid_secret_b',
  title: 'SecretTitleBeta',
  artist: 'ArtistTwo',
  durationSeconds: 200,
);
const _trackC = YtmTrack(
  videoId: 'vid_secret_c',
  title: 'SecretTitleGamma',
  artist: 'ArtistThree',
  durationSeconds: 210,
);

YtmStreamInfo _makeStream(
  String id,
  int seq, {
  required DateTime expiresAt,
  int? decipherMs,
  bool isHls = false,
}) => YtmStreamInfo(
  videoId: id,
  url: 'https://r1.googlevideo.com/videoplayback?id=$id&seq=$seq',
  mimeType: isHls ? 'application/vnd.apple.mpegurl' : 'audio/mp4',
  bitrate: 128000,
  durationSeconds: 180,
  expiresAt: expiresAt,
  isHls: isHls,
  decipherMs: decipherMs,
);

typedef _ResolveCall = ({String id, bool premium, CancelToken? token});

class _PrefetchTestApi implements YtmApiClient, YtmPlaybackStreamApi {
  _PrefetchTestApi(this.now);

  DateTime Function() now;
  final List<_ResolveCall> calls = [];
  final Map<String, Completer<void>> gates = {};
  final Map<String, int?> decipherMsById = {};
  Duration streamLifetime = const Duration(hours: 1);
  YtmStreamAttempt? Function(String id, int count)? customResult;

  int count(String id) => calls.where((c) => c.id == id).length;

  @override
  Future<YtmStreamAttempt> resolvePlaybackStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw DioException(
        requestOptions: RequestOptions(path: 'player'),
        type: DioExceptionType.cancel,
      );
    }
    calls.add((id: videoId, premium: allowPremium, token: cancelToken));
    final n = count(videoId);
    final gate = gates[videoId];
    if (gate != null && !gate.isCompleted) {
      await Future.any([
        gate.future,
        if (cancelToken != null) cancelToken.whenCancel,
      ]);
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: RequestOptions(path: 'player'),
          type: DioExceptionType.cancel,
        );
      }
    }
    final custom = customResult?.call(videoId, n);
    if (custom != null) return custom;
    return YtmStreamAttempt.success(
      _makeStream(
        videoId,
        n,
        expiresAt: now().add(streamLifetime),
        decipherMs: decipherMsById[videoId],
      ),
    );
  }

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    final attempt = await resolvePlaybackStream(
      videoId,
      cancelToken: cancelToken,
      track: track,
      allowPremium: allowPremium,
    );
    return attempt.stream;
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

class _ControllableEngine extends MockAudioBackend {
  int failLoads = 0;
  int loadCalls = 0;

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
    loadCalls++;
    if (failLoads > 0) {
      failLoads--;
      throw const AppMessageException(AppMessage.server('load failed'));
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
}

class _FakePowerService implements DevicePowerService {
  final _controller = StreamController<DevicePowerState>.broadcast();
  DevicePowerState _current = const DevicePowerState(
    charging: false,
    thermalLevel: ThermalLevel.nominal,
  );

  void emit(DevicePowerState next) {
    _current = next;
    _controller.add(next);
  }

  @override
  Future<DevicePowerState> currentState() async => _current;

  @override
  Stream<DevicePowerState> get states => _controller.stream;

  Future<void> dispose() => _controller.close();
}

class _Harness {
  _Harness(this.tester) {
    api = _PrefetchTestApi(() => currentTime);
    container = ProviderContainer(
      overrides: [
        ytmInnerTubeClientProvider.overrideWithValue(api),
        audioBackendProvider.overrideWithValue(engine),
        videoBackendProvider.overrideWithValue(video),
        offlineMediaStoreProvider.overrideWithValue(store),
        onlineCheckerProvider.overrideWithValue(() async => online),
        devicePowerServiceProvider.overrideWithValue(powerService),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: const []),
        ),
      ],
    );
    player.clock = () => currentTime;
    player.monotonicNow = () => tester.binding.clock.now().difference(_start);
    player.prefetchTriggerDelay = const Duration(milliseconds: 200);
    player.prefetchDebounceDelay = const Duration(milliseconds: 100);
  }

  final WidgetTester tester;
  late final DateTime _start = tester.binding.clock.now();
  DateTime currentTime = DateTime.utc(2026, 12, 26, 10, 0, 0);
  bool online = true;
  late final _PrefetchTestApi api;
  final engine = _ControllableEngine();
  final video = MockVideoBackend();
  final store = InMemoryOfflineMediaStore();
  final powerService = _FakePowerService();
  late final ProviderContainer container;

  PlayerController get player =>
      container.read(playerControllerProvider.notifier);
  PlayerQueueState get state => container.read(playerControllerProvider);

  Future<void> pump([Duration time = const Duration(milliseconds: 100)]) async {
    const step = Duration(milliseconds: 50);
    for (var t = Duration.zero; t < time; t += step) {
      await tester.pump(step);
    }
  }

  Future<void> playAndConfirmProgress(
    List<YtmTrack> queue, {
    Duration waitAfter = const Duration(milliseconds: 350),
  }) async {
    unawaited(player.playQueue(queue));
    await pump(const Duration(milliseconds: 150));
    engine.simulatePosition(1000);
    await pump(waitAfter);
  }

  Future<void> dispose() async {
    container.dispose();
    await powerService.dispose();
    await engine.dispose();
    await video.dispose();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DeviceLog.clearForTest();
  });

  group('StreamPrefetchManager unit tests', () {
    test('caches fresh entries, evicts expired entries, and caps LRU at 6', () {
      var now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final manager = StreamPrefetchManager(clock: () => now);

      for (var i = 0; i < 7; i++) {
        manager.put(
          'v$i',
          _makeStream(
            'v$i',
            i,
            expiresAt: now.add(const Duration(minutes: 30)),
          ),
          allowPremium: true,
        );
      }
      expect(manager.cacheLength, StreamPrefetchManager.maxEntries);
      expect(manager.getFresh('v0', allowPremium: true), isNull);
      expect(manager.getFresh('v6', allowPremium: true), isNotNull);

      // Entry within 5-minute expiry margin is rejected and evicted.
      now = now.add(const Duration(minutes: 26));
      expect(manager.getFresh('v6', allowPremium: true), isNull);
    });

    test('promoted in-flight prefetch is isolated from background cancel '
        'but honours foreground cancel', () async {
      final now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final manager = StreamPrefetchManager(clock: () => now);
      CancelToken? capturedToken;
      final gate = Completer<YtmStreamAttempt?>();

      final started = manager.startPrefetch(
        videoId: 'b',
        allowPremium: true,
        resolve: (token) {
          capturedToken = token;
          return gate.future;
        },
      );
      expect(started, isTrue);
      expect(manager.hasActivePrefetch, isTrue);

      final fgCancel = Completer<void>();
      final lookup = manager.takeOrJoin(
        videoId: 'b',
        allowPremium: true,
        foregroundCancelled: fgCancel.future,
      );
      expect(lookup.isPromoted, isTrue);
      expect(manager.hasActivePrefetch, isFalse);

      // Background cancellation must NOT cancel the promoted foreground job.
      manager.cancelActive('low-power');
      expect(capturedToken!.isCancelled, isFalse);

      // Foreground cancellation DOES cancel the promoted job's token.
      fgCancel.complete();
      await Future<void>.microtask(() {});
      expect(capturedToken!.isCancelled, isTrue);

      gate.complete(null);
      expect(await lookup.promotedAttempt, isNull);
    });

    test('429 rate-limit cancels active prefetch and suppresses for 10m', () {
      var now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final manager = StreamPrefetchManager(clock: () => now);
      CancelToken? token;
      manager.startPrefetch(
        videoId: 'b',
        allowPremium: true,
        resolve: (t) {
          token = t;
          return Completer<YtmStreamAttempt?>().future;
        },
      );

      manager.recordRateLimited();
      expect(token!.isCancelled, isTrue);
      expect(manager.isRateLimited, isTrue);
      expect(
        manager.startPrefetch(
          videoId: 'c',
          allowPremium: true,
          resolve: (_) async => null,
        ),
        isFalse,
      );

      now = now.add(const Duration(minutes: 10));
      expect(manager.isRateLimited, isFalse);
      expect(
        manager.startPrefetch(
          videoId: 'c',
          allowPremium: true,
          resolve: (_) async => null,
        ),
        isTrue,
      );
    });
  });

  group('PlayerController next-track prefetch & latency logs', () {
    testWidgets('prefetches next track and serves cache hit on skip', (
      tester,
    ) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);

      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackA.videoId), 1);
      expect(h.api.count(_trackB.videoId), 1);

      DeviceLog.clearForTest();
      unawaited(h.player.skipToNext());
      await h.pump(const Duration(milliseconds: 150));

      expect(h.state.currentTrack?.videoId, _trackB.videoId);
      expect(h.state.isPlaying, isTrue);
      // Cache hit: no second network resolution for track B.
      expect(h.api.count(_trackB.videoId), 1);
      // The startup log waits for the position to advance (#263):
      // ready + playing alone is not first audio.
      expect(
        DeviceLog.dump(),
        isNot(contains('[perf] startup source=prefetch')),
      );
      h.engine.simulatePosition(1000);
      await h.pump(const Duration(milliseconds: 50));
      expect(DeviceLog.dump(), contains('[perf] startup source=prefetch'));
      expect(DeviceLog.dump(), contains('firstAudioPositionMs=1000'));
    });

    testWidgets('re-fetches when prefetched URL expires before transition', (
      tester,
    ) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);
      h.api.streamLifetime = const Duration(minutes: 10);

      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackB.videoId), 1);

      // Advance past expiry margin (10m lifetime, 5m margin -> expired at +6m).
      h.currentTime = h.currentTime.add(const Duration(minutes: 6));
      unawaited(h.player.skipToNext());
      await h.pump(const Duration(milliseconds: 150));

      expect(h.state.currentTrack?.videoId, _trackB.videoId);
      expect(h.api.count(_trackB.videoId), 2);
    });

    testWidgets('cancels in-flight prefetch on track change and skips '
        'downloaded tracks', (tester) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);

      final gateB = h.api.gates[_trackB.videoId] = Completer<void>();
      await h.playAndConfirmProgress(const [_trackA, _trackB, _trackC]);
      expect(h.api.count(_trackB.videoId), 1);
      final bToken = h.api.calls
          .firstWhere((c) => c.id == _trackB.videoId)
          .token;
      expect(bToken?.isCancelled, isFalse);

      // Jumping to track C cancels track B's in-flight prefetch immediately.
      unawaited(h.player.playTrack(_trackC, queue: const [_trackA, _trackC]));
      await h.pump(const Duration(milliseconds: 150));
      expect(bToken?.isCancelled, isTrue);
      gateB.complete();

      // Downloaded next track is never prefetched.
      await h.store.saveTrack(
        record: DownloadedTrackRecord(
          track: _trackB,
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
      );
      final beforeB = h.api.count(_trackB.videoId);
      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackB.videoId), beforeB);
    });

    testWidgets('suppresses prefetch under low-power, thermal hot, offline, '
        'repeat-one, and 429 cooldown', (tester) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);

      // Low-power mode suppresses prefetch.
      h.container.read(lyricsSettingsProvider.notifier).toggleLowPowerMode();
      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackB.videoId), 0);

      // Thermal hot cancels an in-flight prefetch and suppresses new ones.
      h.container.read(lyricsSettingsProvider.notifier).toggleLowPowerMode();
      final gateB = h.api.gates[_trackB.videoId] = Completer<void>();
      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackB.videoId), 1);
      final bToken = h.api.calls
          .firstWhere((c) => c.id == _trackB.videoId)
          .token;
      h.powerService.emit(
        const DevicePowerState(
          charging: false,
          thermalLevel: ThermalLevel.serious,
        ),
      );
      await h.pump(const Duration(milliseconds: 150));
      expect(bToken?.isCancelled, isTrue);
      gateB.complete();
      h.api.gates.remove(_trackB.videoId);

      // Cool down and verify offline skips prefetch.
      h.powerService.emit(
        const DevicePowerState(
          charging: false,
          thermalLevel: ThermalLevel.nominal,
        ),
      );
      h.online = false;
      await h.playAndConfirmProgress(const [_trackA, _trackC]);
      expect(h.api.count(_trackC.videoId), 0);

      // Repeat-one skips prefetch.
      h.online = true;
      h.player
        ..cycleRepeatMode() // all
        ..cycleRepeatMode(); // one
      await h.playAndConfirmProgress(const [_trackA, _trackC]);
      expect(h.api.count(_trackC.videoId), 0);
      h.player.cycleRepeatMode(); // off

      // 429 from prefetch activates 10-minute cooldown.
      h.api.customResult = (id, _) => id == _trackC.videoId
          ? const YtmStreamAttempt.failed(YtmStreamFailure.rateLimited)
          : null;
      await h.playAndConfirmProgress(const [_trackA, _trackC]);
      expect(h.api.count(_trackC.videoId), 1);
      expect(h.player.prefetchManagerForTest.isRateLimited, isTrue);

      h.api.customResult = null;
      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackB.videoId), 1); // no new call for B during 429

      // After 10 minutes, prefetch resumes.
      h.currentTime = h.currentTime.add(const Duration(minutes: 11));
      await h.playAndConfirmProgress(const [_trackA, _trackC]);
      expect(h.api.count(_trackC.videoId), 2);
    });

    testWidgets('coalesces in-flight prefetch on skip, survives background '
        'cancel, and handles retry / engine-error eviction', (tester) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);

      // Start prefetch of track B and hold it at a gate.
      final gateB = h.api.gates[_trackB.videoId] = Completer<void>();
      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackB.videoId), 1);

      // User skips to B while B prefetch is in flight -> promotes to foreground.
      DeviceLog.clearForTest();
      unawaited(h.player.skipToNext());
      await h.pump(const Duration(milliseconds: 50));

      // Low-power fires while promoted B is loading -> must NOT abort foreground!
      h.container.read(lyricsSettingsProvider.notifier).toggleLowPowerMode();
      await h.pump(const Duration(milliseconds: 50));

      gateB.complete();
      await h.pump(const Duration(milliseconds: 150));

      expect(h.state.currentTrack?.videoId, _trackB.videoId);
      expect(h.state.isPlaying, isTrue);
      expect(h.api.count(_trackB.videoId), 1);
      h.engine.simulatePosition(1000);
      await h.pump(const Duration(milliseconds: 50));
      expect(DeviceLog.dump(), contains('[perf] startup source=coalesced'));

      // Reset low-power and verify engine load error evicts cached B before retry.
      h.container.read(lyricsSettingsProvider.notifier).toggleLowPowerMode();
      h.api.gates.remove(_trackB.videoId);
      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      // B is cached from prior play; force 1 load failure on skip to B.
      final callsBefore = h.api.count(_trackB.videoId);
      h.engine.failLoads = 1;
      unawaited(h.player.skipToNext());
      await h.pump(const Duration(seconds: 2));
      expect(h.state.isPlaying, isTrue);
      // Evicted cache caused a fresh network fetch on retry.
      expect(h.api.count(_trackB.videoId), greaterThan(callsBefore));
    });

    testWidgets(
      'promoted prefetch cancellation on track switch and #171 retry on promoted failure',
      (tester) async {
        final h = _Harness(tester);
        addTearDown(h.dispose);

        // 1) Switching away from promoted B cancels B's token and plays C.
        final gateB = h.api.gates[_trackB.videoId] = Completer<void>();
        await h.playAndConfirmProgress(const [_trackA, _trackB, _trackC]);
        expect(h.api.count(_trackB.videoId), 1);
        final promotedToken = h.api.calls
            .firstWhere((c) => c.id == _trackB.videoId)
            .token;

        unawaited(h.player.skipToNext()); // promotes B to foreground
        await h.pump(const Duration(milliseconds: 50));
        expect(promotedToken?.isCancelled, isFalse);

        unawaited(h.player.playTrack(_trackC, queue: const [_trackA, _trackC]));
        await h.pump(const Duration(milliseconds: 150));
        expect(promotedToken?.isCancelled, isTrue);
        expect(h.state.currentTrack?.videoId, _trackC.videoId);
        expect(h.state.isPlaying, isTrue);
        gateB.complete();
        h.api.gates.remove(_trackB.videoId);

        // 2) Promoted B returning transient failure enters #171 retry cleanly
        // and succeeds on attempt 2 via fresh network call.
        final gateB2 = h.api.gates[_trackB.videoId] = Completer<void>();
        final bBase = h.api.count(_trackB.videoId);
        h.api.customResult = (id, n) => id == _trackB.videoId && n == bBase + 1
            ? const YtmStreamAttempt.failed(YtmStreamFailure.transient)
            : null;
        await h.playAndConfirmProgress(const [_trackA, _trackB]);
        expect(h.api.count(_trackB.videoId), bBase + 1);

        unawaited(h.player.skipToNext()); // promotes B
        await h.pump(const Duration(milliseconds: 50));
        gateB2.complete();
        h.api.gates.remove(_trackB.videoId);
        await h.pump(const Duration(seconds: 2));

        expect(h.state.currentTrack?.videoId, _trackB.videoId);
        expect(h.state.isPlaying, isTrue);
        expect(h.api.count(_trackB.videoId), bBase + 2);
      },
    );

    testWidgets('invalidates prefetch cache when audio quality changes', (
      tester,
    ) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);

      await h.playAndConfirmProgress(const [_trackA, _trackB]);
      expect(h.api.count(_trackB.videoId), 1);

      await h.container
          .read(audioQualityProvider.notifier)
          .setQuality(AudioQuality.normal);
      await h.pump(const Duration(milliseconds: 50));

      unawaited(h.player.skipToNext());
      await h.pump(const Duration(milliseconds: 150));
      // Scope changed -> prefetched high-quality entry evicted -> re-fetched.
      expect(h.api.count(_trackB.videoId), 2);
    });

    testWidgets('logs stage-by-stage startup (with decipherMs) and seek '
        'latency without leaking title, videoId, or URL', (tester) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);
      h.api.decipherMsById[_trackA.videoId] = 42;

      DeviceLog.clearForTest();
      await h.playAndConfirmProgress(const [_trackA], waitAfter: Duration.zero);
      await h.player.seekToMs(30000);
      await h.pump(const Duration(milliseconds: 50));

      final perfLines = DeviceLog.dump()
          .split('\n')
          .where((l) => l.contains('[perf]'))
          .toList();
      expect(
        perfLines.any(
          (l) =>
              l.contains('startup source=network') &&
              l.contains('resolveMs=') &&
              l.contains('decipherMs=42') &&
              l.contains('setSourceMs=') &&
              l.contains('firstAudioMs=') &&
              l.contains('isHls=false'),
        ),
        isTrue,
        reason: 'Expected startup perf log in:\n${perfLines.join('\n')}',
      );
      expect(
        perfLines.any(
          (l) => l.contains('seek kind=audio offline=false elapsedMs='),
        ),
        isTrue,
        reason: 'Expected seek perf log in:\n${perfLines.join('\n')}',
      );

      // Privacy invariant: no videoId, title, or URL in perf logs.
      final joined = perfLines.join('\n');
      expect(joined, isNot(contains(_trackA.videoId)));
      expect(joined, isNot(contains(_trackA.title)));
      expect(joined, isNot(contains('googlevideo.com')));

      // Anonymous stream (no decipherMs) logs decipherMs=-.
      DeviceLog.clearForTest();
      await h.playAndConfirmProgress(const [_trackB], waitAfter: Duration.zero);
      expect(DeviceLog.dump(), contains('decipherMs=-'));
    });

    testWidgets('startup log falls back after 3s when position never '
        'advances (#263)', (tester) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);

      DeviceLog.clearForTest();
      unawaited(h.player.playQueue(const [_trackA]));
      await h.pump(const Duration(milliseconds: 150));
      expect(h.state.isPlaying, isTrue);
      // No position progress: the log waits for first audio, then
      // the 3s fallback armed at the play() issuance emits it anyway.
      expect(DeviceLog.dump(), isNot(contains('[perf] startup')));
      await h.pump(const Duration(milliseconds: 3200));
      expect(DeviceLog.dump(), contains('[perf] startup source=network'));
      expect(DeviceLog.dump(), contains('firstAudioPositionMs=-1'));
    });

    testWidgets('startup log fallback does not fire after a pause '
        '(#263 audit)', (tester) async {
      final h = _Harness(tester);
      addTearDown(h.dispose);

      DeviceLog.clearForTest();
      unawaited(h.player.playQueue(const [_trackA]));
      await h.pump(const Duration(milliseconds: 150));
      expect(h.state.isPlaying, isTrue);
      // Pause before any position progress: the armed fallback is
      // cancelled, so no false stuck-start log appears after 3s.
      unawaited(h.player.togglePlayPause());
      await h.pump(const Duration(milliseconds: 150));
      expect(h.state.isPlaying, isFalse);
      await h.pump(const Duration(milliseconds: 3200));
      expect(DeviceLog.dump(), isNot(contains('[perf] startup')));
    });
  });
}
