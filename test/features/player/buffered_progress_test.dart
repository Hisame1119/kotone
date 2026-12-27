import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/cast/data/cast_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/cast/data/routing_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/audio/local_audio_player.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/noop_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/web_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_history_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

class _FakeBufferedYtmClient
    implements YtmApiClient, YtmPairingApi, YtmVideoStreamApi {
  final Map<String, YtmTrackPairing> pairings = {};
  int? audioDurationMsOverride = 180000;
  int? audioDurationSecondsOverride = 180;

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async {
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
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://video.example/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 1500000,
      durationSeconds: 200,
      durationMs: 200000,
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
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://audio.example/$videoId.m4a',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: audioDurationSecondsOverride,
      durationMs: audioDurationMsOverride,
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
  }) async => null;

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async => true;

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}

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

class _EmptyLyricsProvider implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.lrclib;

  @override
  String get displayName => 'Empty';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async => null;
}

class _FakeLocalAudioPlayer implements LocalAudioPlayer {
  Completer<void>? loadGate;
  int playCalls = 0;
  final List<String> loadUrls = [];

  @override
  bool isSupported = true;
  @override
  bool isLoaded = false;
  @override
  bool isPlaying = false;
  @override
  int currentPositionMs = 0;
  @override
  List<({int startMs, int endMs})> bufferedRangesMs = const [];
  @override
  int durationMs = 180000;
  @override
  double volume = 1;
  @override
  AppMessage? lastErrorMessage;

  @override
  void Function(int durationMs)? onMetadataLoaded;
  @override
  void Function(ExtractedAudioMetadata metadata)? onAudioMetadataExtracted;
  @override
  void Function(bool isPlaying)? onPlaybackStateChanged;
  @override
  void Function()? onEnded;
  @override
  void Function(AppMessage message)? onError;

  @override
  Future<void> loadUrl(String url, {String? fallbackUrl}) async {
    loadUrls.add(url);
    final gate = loadGate;
    if (gate != null) await gate.future;
    isLoaded = true;
  }

  @override
  Future<bool> play() async {
    playCalls++;
    isPlaying = true;
    onPlaybackStateChanged?.call(true);
    return true;
  }

  @override
  void pause() {
    isPlaying = false;
    onPlaybackStateChanged?.call(false);
  }

  @override
  void seekToMs(int ms) => currentPositionMs = ms;
  @override
  void setLooping(bool looping) {}
  @override
  void setVolume(double volume) => this.volume = volume;
  @override
  void setPlaybackRate(double rate) {}
  @override
  void dispose() {}
}

class _SignedOutAuthNotifier extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState(isLoading: false);
}

class _OffHistoryNotifier extends PlaybackHistoryNotifier {
  @override
  bool build() => false;

  @override
  Future<bool> isEnabledAfterLoad() async => false;
}

Future<void> _pumpMicrotasks([int count = 8]) async {
  for (var i = 0; i < count; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<int> _countScheduledFrames(WidgetTester tester, int steps) async {
  var frames = 0;
  SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 16, microseconds: 700));
  }
  return frames;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AudioBufferedPositionTracker (A1, #263)', () {
    test('holds back stale events until armed, emits during load, re-arms on fallback, clamps live/negative, and cleans up on dispose', () async {
      final sourceStream = StreamController<Duration>.broadcast();
      final tracker = AudioBufferedPositionTracker();
      final emitted = <int>[];
      final sub = tracker.stream.listen(emitted.add);

      tracker.bind(sourceStream.stream);
      expect(sourceStream.hasListener, isTrue);

      // Before the source is issued (armLoad): stale events from the
      // previous track are ignored and currentMs stays 0.
      tracker.beginLoad(isLive: false);
      sourceStream.add(const Duration(seconds: 90));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 0);
      expect(emitted, isEmpty);

      // Once issued, buffered progress is emitted while the load is
      // still in flight (#263), and currentMs already reports it.
      tracker.armLoad();
      sourceStream.add(const Duration(seconds: 12));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 12000);
      expect(emitted, [12000]);

      // Load completes: initial buffered position is synced (no dup).
      tracker.markLoaded(const Duration(seconds: 12));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 12000);
      expect(emitted, [12000]);

      // Stream updates and duplicates.
      sourceStream.add(const Duration(seconds: 12));
      sourceStream.add(const Duration(seconds: 30));
      sourceStream.add(const Duration(milliseconds: -500));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 0);
      expect(emitted, [12000, 30000, 0]);

      // Fallback: beginLoad resets to 0 and holds back values from the
      // failed source until the fallback source is issued and re-armed.
      sourceStream.add(const Duration(seconds: 45));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 45000);
      tracker.beginLoad(isLive: false);
      expect(tracker.currentMs, 0);
      sourceStream.add(const Duration(seconds: 50));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 0);
      tracker.armLoad();
      sourceStream.add(const Duration(seconds: 8));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 8000);
      tracker.markLoaded(const Duration(seconds: 8));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 8000);

      // Live stream always reports 0, armed or loaded.
      tracker.beginLoad(isLive: true);
      tracker.armLoad();
      sourceStream.add(const Duration(seconds: 25));
      tracker.markLoaded(const Duration(seconds: 20));
      sourceStream.add(const Duration(seconds: 25));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 0);

      // Stop resets cleanly and holds back later events.
      tracker.beginLoad(isLive: false);
      tracker.armLoad();
      tracker.markLoaded(const Duration(seconds: 15));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 15000);
      tracker.reset();
      sourceStream.add(const Duration(seconds: 60));
      await _pumpMicrotasks();
      expect(tracker.currentMs, 0);

      // Dispose cancels subscription and closes stream.
      await tracker.dispose();
      await sub.cancel();
      expect(sourceStream.hasListener, isFalse);
      await sourceStream.close();
    });
  });

  group('Safe defaults & RoutingAudioBackend (A1, A2)', () {
    test('Cast and Noop backends default buffered position to 0', () async {
      final cast = CastAudioBackend((_) async => true);
      final noop = NoopVideoBackend();

      expect(cast.currentBufferedPositionMs, 0);
      expect(noop.currentBufferedPositionMs, 0);
      expect(await cast.bufferedPositionMsStream.isEmpty, isTrue);
      expect(await noop.bufferedPositionMsStream.isEmpty, isTrue);

      await cast.dispose();
      await noop.dispose();
    });

    test(
      'WebAudioBackend publishes real buffered position from player ranges',
      () async {
        final player = _FakeLocalAudioPlayer();
        final web = WebAudioBackend(player: player);
        final emitted = <int>[];
        final sub = web.bufferedPositionMsStream.listen(emitted.add);
        const track = YtmTrack(
          videoId: 'web_buf_01',
          title: 'Web Buffered',
          artist: 'Artist',
          durationSeconds: 180,
          itemType: YtmItemType.song,
          musicVideoType: YtmMusicVideoType.atv,
        );

        player.bufferedRangesMs = const [(startMs: 0, endMs: 60000)];
        await web.setAudioSource(url: 'https://example.com/a', track: track);
        await _pumpMicrotasks();
        expect(web.currentBufferedPositionMs, 60000);
        expect(emitted, [60000]);

        // Disjoint future range does not count while position is in a gap.
        player.currentPositionMs = 90000;
        player.bufferedRangesMs = const [
          (startMs: 0, endMs: 60000),
          (startMs: 120000, endMs: 180000),
        ];
        await web.seek(90000);
        await _pumpMicrotasks();
        expect(web.currentBufferedPositionMs, 0);
        expect(emitted, [60000, 0]);

        // Paused polling still publishes progress.
        player.currentPositionMs = 10000;
        player.bufferedRangesMs = const [(startMs: 0, endMs: 30000)];
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(web.currentBufferedPositionMs, 30000);

        // Track switch resets before the new source publishes.
        player.bufferedRangesMs = const [];
        await web.setAudioSource(url: 'https://example.com/b', track: track);
        await _pumpMicrotasks();
        expect(web.currentBufferedPositionMs, 0);

        // Live always reports 0.
        player.bufferedRangesMs = const [(startMs: 0, endMs: 60000)];
        await web.setAudioSource(
          url: 'https://example.com/live',
          track: track,
          isLive: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(web.currentBufferedPositionMs, 0);

        await sub.cancel();
        await web.dispose();
      },
    );

    test('WebAudioBackend keeps buffered value on completion and error, resets on stop', () async {
      final player = _FakeLocalAudioPlayer();
      final web = WebAudioBackend(player: player);
      const track = YtmTrack(
        videoId: 'web_buf_02',
        title: 'Web Buffered',
        artist: 'Artist',
        durationSeconds: 180,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );
      player.bufferedRangesMs = const [(startMs: 0, endMs: 180000)];
      await web.setAudioSource(url: 'https://example.com/a', track: track);
      await _pumpMicrotasks();
      expect(web.currentBufferedPositionMs, 180000);

      // Completion keeps the full value even if ranges clear.
      player.bufferedRangesMs = const [];
      player.onEnded?.call();
      await _pumpMicrotasks();
      expect(web.currentBufferedPositionMs, 180000);

      // Error keeps the last value and stops polling.
      player.bufferedRangesMs = const [(startMs: 0, endMs: 60000)];
      await web.setAudioSource(url: 'https://example.com/b', track: track);
      await _pumpMicrotasks();
      expect(web.currentBufferedPositionMs, 60000);
      player.onError?.call(
        const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
      );
      player.bufferedRangesMs = const [(startMs: 0, endMs: 120000)];
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(web.currentBufferedPositionMs, 60000);

      await web.stop();
      expect(web.currentBufferedPositionMs, 0);
      await web.dispose();
    });

    test(
      'RoutingAudioBackend forwards active side buffered position',
      () async {
        final phone = MockAudioBackend();
        final tv = CastAudioBackend((_) async => true);
        final routing = RoutingAudioBackend(phone, tv);
        final emitted = <int>[];
        final sub = routing.bufferedPositionMsStream.listen(emitted.add);

        phone.simulateBufferedPosition(25000);
        await _pumpMicrotasks();
        expect(routing.currentBufferedPositionMs, 25000);
        expect(emitted, [25000]);

        routing.select(useTv: true);
        expect(routing.currentBufferedPositionMs, 0);
        phone.simulateBufferedPosition(40000);
        await _pumpMicrotasks();
        // Phone events are ignored while TV is active.
        expect(emitted, [25000]);

        await sub.cancel();
        await routing.dispose();
      },
    );

    test(
      'cast ignores eagerPlay and drops a stale ended during load (#263)',
      () async {
        const trackOne = YtmTrack(
          videoId: 'cast_one',
          title: 'One',
          artist: 'Artist',
          durationSeconds: 180,
        );
        const trackTwo = YtmTrack(
          videoId: 'cast_two',
          title: 'Two',
          artist: 'Artist',
          durationSeconds: 150,
        );
        final sent = <Map<String, Object?>>[];
        Completer<bool>? gate;
        final cast = CastAudioBackend((message) async {
          sent.add(message);
          final pending = gate;
          if (pending != null) return pending.future;
          return true;
        });
        var completed = 0;
        final sub = cast.completedStream.listen((_) => completed++);
        String sentKey() =>
            (sent.last['item']! as Map<String, Object?>)['key']! as String;

        await cast.setAudioSource(
          url: 'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140&mime=audio%2Fmp4',
          track: trackOne,
        );
        final firstKey = sentKey();

        gate = Completer<bool>();
        final loading = cast.setAudioSource(
          url: 'https://rr1---sn-test.googlevideo.com/videoplayback?itag=141&mime=audio%2Fmp4',
          track: trackTwo,
          eagerPlay: true,
        );
        await _pumpMicrotasks();
        final secondKey = sentKey();
        // Eager play is ignored: the load is still sent paused.
        expect(sent.last['play'], isFalse);

        // The previous song ending late, and a repeat of the new key,
        // must not complete the song that is still loading.
        for (final staleKey in [firstKey, secondKey, '$secondKey#1']) {
          cast.handleMessage({
            'type': 'state',
            'key': staleKey,
            'status': 'ended',
            'pos': 180000,
            'dur': 180000,
          });
        }
        await _pumpMicrotasks();
        expect(completed, 0);

        gate.complete(true);
        gate = null;
        await loading;
        cast.handleMessage({
          'type': 'state',
          'key': secondKey,
          'status': 'ended',
          'pos': 150000,
          'dur': 150000,
        });
        await _pumpMicrotasks();
        expect(completed, 1);

        await sub.cancel();
        await cast.dispose();
      },
    );

    test(
      'web ignores eagerPlay and drops a stale ended during load (#263)',
      () async {
        const track = YtmTrack(
          videoId: 'web_one',
          title: 'One',
          artist: 'Artist',
          durationSeconds: 180,
        );
        final player = _FakeLocalAudioPlayer();
        final gate = Completer<void>();
        player.loadGate = gate;
        final web = WebAudioBackend(player: player);
        var completed = 0;
        final sub = web.completedStream.listen((_) => completed++);

        final loading = web.setAudioSource(
          url: 'https://audio.example/one.m4a',
          track: track,
          eagerPlay: true,
        );
        await _pumpMicrotasks();
        expect(player.loadUrls, ['https://audio.example/one.m4a']);
        expect(player.playCalls, 0);

        // The previous source ending late must not complete this load.
        player.onEnded?.call();
        await _pumpMicrotasks();
        expect(completed, 0);

        gate.complete();
        await loading;
        // Still no eager play: the caller calls play() after the load.
        expect(player.playCalls, 0);
        await web.play();
        expect(player.playCalls, 1);
        player.onEnded?.call();
        await _pumpMicrotasks();
        expect(completed, 1);

        await sub.cancel();
        await web.dispose();
      },
    );
  });

  group('Video buffered range resolution & NativeVideoBackend (A2)', () {
    test('resolveVideoBufferedPositionMs handles empty, live, merged, disjoint, unbuffered, and overflow ranges', () {
      expect(resolveVideoBufferedPositionMs(const [], positionMs: 10000), 0);
      expect(
        resolveVideoBufferedPositionMs(
          [
            DurationRange(
              const Duration(seconds: 0),
              const Duration(seconds: 40),
            ),
          ],
          positionMs: 10000,
          isLive: true,
        ),
        0,
      );

      // Merges overlapping and near-contiguous ranges (gap <= 500ms).
      final mergedRanges = [
        DurationRange(
          const Duration(milliseconds: 10200),
          const Duration(milliseconds: 25000),
        ),
        DurationRange(
          const Duration(milliseconds: 0),
          const Duration(milliseconds: 10000),
        ),
      ];
      expect(
        resolveVideoBufferedPositionMs(
          mergedRanges,
          positionMs: 5000,
          durationMs: 60000,
        ),
        25000,
      );

      // Disjoint ranges after seeking ahead.
      final disjointRanges = [
        DurationRange(const Duration(seconds: 0), const Duration(seconds: 30)),
        DurationRange(
          const Duration(seconds: 120),
          const Duration(seconds: 150),
        ),
      ];
      expect(
        resolveVideoBufferedPositionMs(
          disjointRanges,
          positionMs: 125000,
          durationMs: 200000,
        ),
        150000,
      );
      // Seeking into unbuffered gap returns 0.
      expect(
        resolveVideoBufferedPositionMs(
          disjointRanges,
          positionMs: 75000,
          durationMs: 200000,
        ),
        0,
      );

      // Clamps end exceeding durationMs.
      expect(
        resolveVideoBufferedPositionMs(
          [
            DurationRange(
              const Duration(seconds: 0),
              const Duration(seconds: 210),
            ),
          ],
          positionMs: 10000,
          durationMs: 200000,
        ),
        200000,
      );
    });

    test(
      'NativeVideoBackend emits deduplicated buffered positions and 0 for live',
      () async {
        final backend = NativeVideoBackend();
        final emitted = <int>[];
        final sub = backend.bufferedPositionMsStream.listen(emitted.add);

        backend.handleControllerValueForTest(
          VideoPlayerValue(
            duration: const Duration(seconds: 100),
            position: const Duration(seconds: 10),
            buffered: [
              DurationRange(
                const Duration(seconds: 0),
                const Duration(seconds: 40),
              ),
            ],
            isInitialized: true,
            isPlaying: true,
          ),
        );
        // Duplicate buffered value should not emit again.
        backend.handleControllerValueForTest(
          VideoPlayerValue(
            duration: const Duration(seconds: 100),
            position: const Duration(seconds: 12),
            buffered: [
              DurationRange(
                const Duration(seconds: 0),
                const Duration(seconds: 40),
              ),
            ],
            isInitialized: true,
            isPlaying: true,
          ),
        );
        // Live resets to 0.
        backend.handleControllerValueForTest(
          VideoPlayerValue(
            duration: const Duration(seconds: 100),
            position: const Duration(seconds: 12),
            buffered: [
              DurationRange(
                const Duration(seconds: 0),
                const Duration(seconds: 40),
              ),
            ],
            isInitialized: true,
            isPlaying: true,
          ),
          isLive: true,
        );
        await _pumpMicrotasks();

        expect(emitted, [40000, 0]);
        expect(backend.currentBufferedPositionMs, 0);

        await sub.cancel();
        await backend.dispose();
      },
    );
  });

  group('BufferedSyncPolicy & PlayerBufferedPositionNotifier (A3)', () {
    test(
      'interval policy distinguishes normal (250ms) and low-power (1000ms)',
      () {
        expect(
          BufferedSyncPolicy.intervalFor(lowPowerMode: false),
          const Duration(milliseconds: 250),
        );
        expect(
          BufferedSyncPolicy.intervalFor(lowPowerMode: true),
          const Duration(milliseconds: 1000),
        );
      },
    );

    test('throttles small increments and bypasses on reset, 100%, backward drop, and large jump', () {
      var now = 0;
      final notifier = PlayerBufferedPositionNotifier(nowMs: () => now);
      addTearDown(notifier.dispose);
      var count = 0;
      notifier.addListener(() => count++);

      // Small forward increment on first write passes (>= minDeltaMs).
      expect(notifier.update(1000, durationMs: 100000), isTrue);
      expect(notifier.value, 1000);

      // Within 250ms interval: throttled.
      now = 100;
      expect(notifier.update(1500, durationMs: 100000), isFalse);

      // Tiny delta (< 250ms) even after interval: throttled.
      now = 300;
      expect(notifier.update(1200, durationMs: 100000), isFalse);

      // Sufficient delta and interval: passes.
      expect(notifier.update(1500, durationMs: 100000), isTrue);
      expect(notifier.value, 1500);

      // Low-power interval (1000ms) throttles at +500ms, passes at +1000ms.
      notifier.minInterval = BufferedSyncPolicy.intervalFor(lowPowerMode: true);
      now = 800;
      expect(notifier.update(2500, durationMs: 100000), isFalse);
      now = 1350;
      expect(notifier.update(2500, durationMs: 100000), isTrue);
      expect(notifier.value, 2500);

      // Large jump (>= 5000ms) bypasses throttle immediately.
      now = 1400;
      expect(notifier.update(25000, durationMs: 100000), isTrue);
      expect(notifier.value, 25000);

      // Backward drop bypasses throttle immediately.
      now = 1410;
      expect(notifier.update(10000, durationMs: 100000), isTrue);
      expect(notifier.value, 10000);

      // Reaching durationMs (100%) and overflow clamp bypasses throttle.
      now = 1420;
      expect(notifier.update(120000, durationMs: 100000), isTrue);
      expect(notifier.value, 100000);

      // Reset to 0 (and negative clamp) bypasses throttle.
      now = 1430;
      expect(notifier.update(-10, durationMs: 100000), isTrue);
      expect(notifier.value, 0);

      // setImmediate updates without throttling.
      notifier.setImmediate(42000);
      expect(notifier.value, 42000);
      expect(count, 8);
    });
  });

  group('PlayerController buffered propagation & edge cases (A3, A4)', () {
    const songTrack = YtmTrack(
      videoId: 'buf_song_01',
      title: 'Buffered Song',
      artist: 'Artist',
      durationSeconds: 180,
      itemType: YtmItemType.song,
      musicVideoType: YtmMusicVideoType.atv,
    );
    const mvTrack = YtmTrack(
      videoId: 'buf_mv_01',
      title: 'Buffered Song (MV)',
      artist: 'Artist',
      durationSeconds: 200,
      itemType: YtmItemType.video,
      musicVideoType: YtmMusicVideoType.omv,
    );
    const unknownDurTrack = YtmTrack(
      videoId: 'buf_nodur_01',
      title: 'Unknown Duration Track',
      artist: 'Artist',
      itemType: YtmItemType.song,
    );
    const songTwo = YtmTrack(
      videoId: 'buf_song_02',
      title: 'Second Song',
      artist: 'Artist',
      durationSeconds: 150,
      itemType: YtmItemType.song,
    );

    late _FakeBufferedYtmClient api;
    late MockAudioBackend audioBackend;
    late MockVideoBackend videoBackend;
    late InMemoryOfflineMediaStore offlineStore;
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      api = _FakeBufferedYtmClient();
      audioBackend = MockAudioBackend();
      videoBackend = MockVideoBackend();
      offlineStore = InMemoryOfflineMediaStore();

      api.pairings[songTrack.videoId] = const YtmTrackPairing.paired(
        songTrack: songTrack,
        videoTrack: mvTrack,
        videoOffsetMs: 0,
        fromOfficialCounterpart: true,
      );

      container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(audioBackend),
          videoBackendProvider.overrideWithValue(videoBackend),
          offlineMediaStoreProvider.overrideWithValue(offlineStore),
          onlineCheckerProvider.overrideWithValue(() async => true),
          authControllerProvider.overrideWith(_SignedOutAuthNotifier.new),
          playbackHistoryProvider.overrideWith(_OffHistoryNotifier.new),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [_EmptyLyricsProvider()]),
          ),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await audioBackend.dispose();
      await videoBackend.dispose();
    });

    test('propagates audio buffered updates without rebuilding PlayerQueueState and preserves buffer during seek', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.playTrack(songTrack, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();

      var stateUpdates = 0;
      final sub = container.listen(
        playerControllerProvider,
        (_, _) => stateUpdates++,
      );
      addTearDown(sub.close);

      // Video backend buffered events are ignored while in audio mode.
      videoBackend.simulateBufferedPosition(90000);
      await _pumpMicrotasks();
      expect(container.read(playerBufferedPositionNotifierProvider).value, 0);

      audioBackend.simulateBufferedPosition(72000);
      await _pumpMicrotasks();
      expect(
        container.read(playerBufferedPositionNotifierProvider).value,
        72000,
      );
      // PlayerQueueState must not rebuild on buffered progress updates.
      expect(stateUpdates, 0);

      // Seeking within loaded track preserves buffered progress.
      await ctrl.seekToMs(30000);
      await _pumpMicrotasks();
      expect(
        container.read(playerBufferedPositionNotifierProvider).value,
        72000,
      );

      // Track switch resets buffered progress to 0.
      await ctrl.playTrack(songTwo, queue: const [songTrack, songTwo]);
      await _pumpMicrotasks();
      expect(container.read(playerBufferedPositionNotifierProvider).value, 0);
    });

    test('buffered updates move during acquisition load and eagerPlay is requested (#263)', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend.loadGate = gate;
      final playing = ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks(16);

      // Still loading, but the buffered bar already moves; state and
      // position remain suppressed until the load settles.
      expect(container.read(playerControllerProvider).isLoadingStream, isTrue);
      expect(audioBackend.lastEagerPlay, isTrue);
      audioBackend.simulateBufferedPosition(72000);
      audioBackend.simulatePosition(30000);
      await _pumpMicrotasks();
      expect(
        container.read(playerBufferedPositionNotifierProvider).value,
        72000,
      );
      expect(container.read(playerPositionNotifierProvider).value, 0);

      gate.complete();
      await playing;
      await _pumpMicrotasks();
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
    });

    test('eager playing during acquisition load clears the spinner '
        'before the load settles (#263)', () async {
      // The backend reaches playing during setAudioSource while
      // controller events are suppressed, and the play() after the
      // load is a no-op that emits nothing. The spinner must clear
      // at the first audio, not at the load settle, and position
      // updates must follow the audible start.
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend
        ..loadGate = gate
        ..playEagerlyDuringLoad = true;
      final playing = ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks(16);
      expect(audioBackend.lastEagerPlay, isTrue);
      expect(audioBackend.status, PlayerPlaybackStatus.playing);
      final duringLoad = container.read(playerControllerProvider);
      expect(duringLoad.status, PlayerPlaybackStatus.playing);
      expect(duringLoad.isLoadingStream, isFalse);
      audioBackend.simulatePosition(30000);
      await _pumpMicrotasks();
      expect(container.read(playerPositionNotifierProvider).value, 30000);

      gate.complete();
      await playing;
      await _pumpMicrotasks(16);
      final state = container.read(playerControllerProvider);
      expect(state.status, PlayerPlaybackStatus.playing);
      expect(state.isLoadingStream, isFalse);
      expect(state.isPlaying, isTrue);
    });

    test('eager playing during direct load clears the spinner '
        'before the load settles (#263)', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend
        ..loadGate = gate
        ..playEagerlyDuringLoad = true;
      final playing = ctrl.playTrack(
        songTrack,
        queue: const [songTrack],
        overrideStreamUrl: 'https://audio.example/direct.m4a',
      );
      await _pumpMicrotasks(16);
      expect(audioBackend.lastEagerPlay, isTrue);
      expect(audioBackend.status, PlayerPlaybackStatus.playing);
      final duringLoad = container.read(playerControllerProvider);
      expect(duringLoad.status, PlayerPlaybackStatus.playing);
      expect(duringLoad.isLoadingStream, isFalse);
      audioBackend.simulatePosition(30000);
      await _pumpMicrotasks();
      expect(container.read(playerPositionNotifierProvider).value, 30000);

      gate.complete();
      await playing;
      await _pumpMicrotasks(16);
      final state = container.read(playerControllerProvider);
      expect(state.status, PlayerPlaybackStatus.playing);
      expect(state.isLoadingStream, isFalse);
      expect(state.isPlaying, isTrue);
    });

    test('pause after eager surfacing stops position acceptance and '
        'playing does not re-arm it (#263)', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend
        ..loadGate = gate
        ..playEagerlyDuringLoad = true;
      final playing = ctrl.playTrack(
        songTrack,
        queue: const [songTrack],
        overrideStreamUrl: 'https://audio.example/direct.m4a',
      );
      await _pumpMicrotasks(16);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.playing,
      );
      audioBackend.simulatePosition(30000);
      await _pumpMicrotasks();
      expect(container.read(playerPositionNotifierProvider).value, 30000);

      audioBackend.simulatePauseRequest();
      await _pumpMicrotasks();
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.paused,
      );
      // A later playing event during the same load must not re-arm
      // position acceptance against the pause intent.
      audioBackend.simulateStateOnly(PlayerPlaybackStatus.playing);
      audioBackend.simulatePosition(60000);
      await _pumpMicrotasks();
      expect(container.read(playerPositionNotifierProvider).value, 30000);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.paused,
      );

      gate.complete();
      await playing;
      await _pumpMicrotasks(16);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.paused,
      );
      expect(container.read(playerControllerProvider).isPlaying, isFalse);
    });

    test('seek after eager surfacing blocks re-arming and a failed '
        'attempt returns to loading for the retry (#263)', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend
        ..loadGate = gate
        ..playEagerlyDuringLoad = true;
      final playing = ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks(16);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.playing,
      );

      await ctrl.seekToMs(60000);
      await _pumpMicrotasks();
      audioBackend.simulateStateOnly(PlayerPlaybackStatus.playing);
      audioBackend.simulatePosition(90000);
      await _pumpMicrotasks();
      expect(container.read(playerPositionNotifierProvider).value, 60000);

      audioBackend.simulateError(const AppMessage.server('load failed'));
      gate.complete();
      await _pumpMicrotasks(32);
      // The seek already cleared the surfaced generation; the retry
      // must still revert the surfaced playing UI to loading.
      final retrying = container.read(playerControllerProvider);
      expect(retrying.status, PlayerPlaybackStatus.loading);
      expect(retrying.isLoadingStream, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await playing;
      await _pumpMicrotasks(16);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
    });

    test('failed attempt after eager surfacing returns to loading '
        'for the retry (#263)', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend
        ..loadGate = gate
        ..playEagerlyDuringLoad = true;
      final playing = ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks(16);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.playing,
      );
      expect(container.read(playerControllerProvider).isLoadingStream, isFalse);

      audioBackend.simulateError(const AppMessage.server('load failed'));
      gate.complete();
      await _pumpMicrotasks(32);
      final retrying = container.read(playerControllerProvider);
      expect(retrying.status, PlayerPlaybackStatus.loading);
      expect(retrying.isLoadingStream, isTrue);
      audioBackend.simulatePosition(90000);
      await _pumpMicrotasks();
      expect(
        container.read(playerPositionNotifierProvider).value,
        isNot(90000),
      );

      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await playing;
      await _pumpMicrotasks(16);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
    });

    test('same-generation reacquisition rejects old-source positions '
        '(#263)', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      audioBackend.playEagerlyDuringLoad = true;
      await ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks(16);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
      audioBackend.simulatePosition(30000);
      await _pumpMicrotasks();
      expect(container.read(playerPositionNotifierProvider).value, 30000);

      // Engine failure re-acquires the same generation; while that
      // load is in flight, old-source positions must not leak in.
      final gate = Completer<void>();
      audioBackend
        ..loadGate = gate
        ..playEagerlyDuringLoad = false;
      audioBackend.simulateError(const AppMessage.server('HTTP 403'));
      await _pumpMicrotasks(32);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.loading,
      );
      audioBackend.simulatePosition(90000);
      await _pumpMicrotasks();
      expect(container.read(playerPositionNotifierProvider).value, 30000);

      gate.complete();
      await _pumpMicrotasks(32);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
    });

    test('offline direct load requests eagerPlay and a completion during load advances (#263)', () async {
      await offlineStore.saveTrack(
        record: DownloadedTrackRecord(
          track: songTrack,
          mimeType: 'audio/mp4',
          audioSizeBytes: 16,
          durationMs: 180000,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList(List<int>.filled(16, 1)),
      );
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend.loadGate = gate;
      final playing = ctrl.playTrack(
        songTrack,
        queue: const [songTrack, songTwo],
      );
      await _pumpMicrotasks(16);
      expect(audioBackend.lastEagerPlay, isTrue);

      // A very short track finishes before its load settles.
      audioBackend.simulateStateOnly(PlayerPlaybackStatus.completed);
      audioBackend.simulateCompleted();
      gate.complete();
      await playing;
      await _pumpMicrotasks(16);
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        songTwo.videoId,
      );
    });

    test(
      'explicit URL direct load moves the buffered bar during load (#263)',
      () async {
        final ctrl = container.read(playerControllerProvider.notifier);
        final gate = Completer<void>();
        audioBackend.loadGate = gate;
        final playing = ctrl.playTrack(
          songTrack,
          queue: const [songTrack],
          overrideStreamUrl: 'https://audio.example/direct.m4a',
        );
        await _pumpMicrotasks(16);

        expect(
          container.read(playerControllerProvider).isLoadingStream,
          isTrue,
        );
        expect(audioBackend.lastEagerPlay, isTrue);
        audioBackend.simulateBufferedPosition(72000);
        audioBackend.simulatePosition(30000);
        await _pumpMicrotasks();
        // The bar moves while loading; position stays suppressed.
        expect(
          container.read(playerBufferedPositionNotifierProvider).value,
          72000,
        );
        expect(container.read(playerPositionNotifierProvider).value, 0);

        gate.complete();
        await playing;
        await _pumpMicrotasks();
        expect(container.read(playerControllerProvider).isPlaying, isTrue);
      },
    );

    test(
      'OS pause during offline direct load wins over post-load play (#263)',
      () async {
        await offlineStore.saveTrack(
          record: DownloadedTrackRecord(
            track: songTrack,
            mimeType: 'audio/mp4',
            audioSizeBytes: 16,
            durationMs: 180000,
            downloadedAt: DateTime.utc(2026),
          ),
          audioBytes: Uint8List.fromList(List<int>.filled(16, 1)),
        );
        final ctrl = container.read(playerControllerProvider.notifier);
        final gate = Completer<void>();
        audioBackend.loadGate = gate;
        final playing = ctrl.playTrack(
          songTrack,
          queue: const [songTrack, songTwo],
        );
        await _pumpMicrotasks(16);
        expect(audioBackend.lastEagerPlay, isTrue);
        expect(audioBackend.remotePlayHandledExternally, isTrue);

        audioBackend.simulatePauseRequest();
        await _pumpMicrotasks();
        expect(
          container.read(playerControllerProvider).status,
          PlayerPlaybackStatus.paused,
        );
        expect(
          container.read(playerControllerProvider).isLoadingStream,
          isFalse,
        );

        gate.complete();
        await playing;
        await _pumpMicrotasks(16);
        final state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, songTrack.videoId);
        expect(state.status, PlayerPlaybackStatus.paused);
        expect(state.isPlaying, isFalse);
        expect(audioBackend.playCallCount, 0);
        expect(audioBackend.remotePlayHandledExternally, isFalse);

        // The loaded source can still be played afterwards.
        await ctrl.togglePlayPause();
        await _pumpMicrotasks();
        expect(container.read(playerControllerProvider).isPlaying, isTrue);
      },
    );

    test(
      'button pause during direct load wins over post-load play (#263)',
      () async {
        final ctrl = container.read(playerControllerProvider.notifier);
        var now = Duration.zero;
        ctrl.monotonicNow = () => now;
        final gate = Completer<void>();
        audioBackend.loadGate = gate;
        final playing = ctrl.playTrack(
          songTrack,
          queue: const [songTrack],
          overrideStreamUrl: 'https://audio.example/direct.m4a',
        );
        await _pumpMicrotasks(16);
        expect(audioBackend.lastEagerPlay, isTrue);

        // Past the repeated-press window, the button is a pause.
        now += const Duration(seconds: 2);
        await ctrl.togglePlayPause();
        await _pumpMicrotasks();
        expect(
          container.read(playerControllerProvider).status,
          PlayerPlaybackStatus.paused,
        );

        gate.complete();
        await playing;
        await _pumpMicrotasks(16);
        expect(
          container.read(playerControllerProvider).status,
          PlayerPlaybackStatus.paused,
        );
        expect(container.read(playerControllerProvider).isPlaying, isFalse);
        expect(audioBackend.playCallCount, 0);
      },
    );

    test('OS play during direct load clears the pause intent (#263)', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      final gate = Completer<void>();
      audioBackend.loadGate = gate;
      final playing = ctrl.playTrack(
        songTrack,
        queue: const [songTrack],
        overrideStreamUrl: 'https://audio.example/direct.m4a',
      );
      await _pumpMicrotasks(16);

      audioBackend.simulatePauseRequest();
      await _pumpMicrotasks();
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.paused,
      );

      audioBackend.simulateRemotePlayRequest();
      await _pumpMicrotasks();
      expect(container.read(playerControllerProvider).isLoadingStream, isTrue);

      gate.complete();
      await playing;
      await _pumpMicrotasks(16);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
      expect(audioBackend.playCallCount, 1);
    });

    test('re-syncs buffered position when duration resolves after initial buffer event', () async {
      api.audioDurationMsOverride = null;
      api.audioDurationSecondsOverride = null;
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.playTrack(unknownDurTrack, queue: const [unknownDurTrack]);
      await _pumpMicrotasks();

      // Force duration to 0 (unknown) and emit buffer before duration arrives.
      audioBackend.simulateDuration(0);
      await _pumpMicrotasks();
      audioBackend.simulateBufferedPosition(45000);
      await _pumpMicrotasks();

      // Now backend reports real duration: controller re-syncs currentBufferedPositionMs.
      audioBackend.simulateDuration(180000);
      await _pumpMicrotasks();
      expect(container.read(playerControllerProvider).durationMs, 180000);
      expect(
        container.read(playerBufferedPositionNotifierProvider).value,
        45000,
      );
    });

    test('switches to video mode, propagates video buffered progress, and resets on suspendForStation / closeQueue', () async {
      final ctrl = container.read(playerControllerProvider.notifier);
      await ctrl.setVideoSurfaceVisible(true);
      await ctrl.playTrack(songTrack, queue: const [songTrack]);
      await _pumpMicrotasks();

      await ctrl.setMediaMode(PlayerMediaMode.video);
      await _pumpMicrotasks(12);
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      // Audio events are ignored in video mode.
      audioBackend.simulateBufferedPosition(120000);
      await _pumpMicrotasks();
      expect(container.read(playerBufferedPositionNotifierProvider).value, 0);

      videoBackend.simulateBufferedPosition(80000);
      await _pumpMicrotasks();
      expect(
        container.read(playerBufferedPositionNotifierProvider).value,
        80000,
      );

      // Station suspension resets buffered progress to 0.
      await ctrl.suspendForStation();
      await _pumpMicrotasks();
      expect(container.read(playerBufferedPositionNotifierProvider).value, 0);

      // Closing queue also keeps buffered progress at 0.
      await ctrl.clearQueueAndStop();
      await _pumpMicrotasks();
      expect(container.read(playerBufferedPositionNotifierProvider).value, 0);
    });

    test(
      'downloaded offline audio track reflects 100% buffered progress',
      () async {
        await offlineStore.saveTrack(
          record: DownloadedTrackRecord(
            track: songTrack,
            mimeType: 'audio/mp4',
            audioSizeBytes: 16,
            durationMs: 180000,
            downloadedAt: DateTime.utc(2026),
          ),
          audioBytes: Uint8List.fromList(List<int>.filled(16, 1)),
        );

        final ctrl = container.read(playerControllerProvider.notifier);
        await ctrl.playTrack(songTrack, queue: const [songTrack]);
        await _pumpMicrotasks();

        expect(
          container.read(playerBufferedPositionNotifierProvider).value,
          180000,
        );
      },
    );

    test(
      'live track falls back to 0 even when backend emits buffered updates',
      () async {
        const liveTrack = YtmTrack(
          videoId: 'buf_live_01',
          title: 'Live Stream',
          artist: 'Channel',
          itemType: YtmItemType.song,
          liveKind: YtmLiveKind.live,
        );
        final ctrl = container.read(playerControllerProvider.notifier);
        await ctrl.playTrack(
          liveTrack,
          queue: const [liveTrack],
          routeLiveToStation: false,
        );
        await _pumpMicrotasks();

        audioBackend.simulateBufferedPosition(30000);
        await _pumpMicrotasks();
        expect(container.read(playerBufferedPositionNotifierProvider).value, 0);
      },
    );
  });

  group('PlayerCapsuleScrubBar widget tests (A3, A5)', () {
    Widget buildHarness({
      required double progress,
      required double bufferedProgress,
      bool isScrubbing = false,
      TextDirection textDirection = TextDirection.ltr,
      double width = 360,
      double textScale = 1.0,
    }) {
      return MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 640),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Directionality(
            textDirection: textDirection,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Center(
                child: SizedBox(
                  width: width - 32,
                  child: PlayerCapsuleScrubBar(
                    progress: progress,
                    bufferedProgress: bufferedProgress,
                    isScrubbing: isScrubbing,
                    enabled: true,
                    elapsedText: '1:00',
                    remainingText: '-2:00',
                    onScrubStart: (_) {},
                    onScrubUpdate: (_) {},
                    onScrubEnd: (_) {},
                    onScrubCancel: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
      'renders 0% hidden, 40% partial, 100% full, and clamps overflow/NaN',
      (tester) async {
        // 0% buffered: buffered bar is omitted.
        await tester.pumpWidget(
          buildHarness(progress: 0.2, bufferedProgress: 0),
        );
        expect(
          find.byKey(const Key('player_scrub_buffered_bar')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('player_scrub_progress_bar')),
          findsOneWidget,
        );

        // 40% buffered: buffered bar widthFactor == 0.4, painted behind played bar.
        await tester.pumpWidget(
          buildHarness(progress: 0.2, bufferedProgress: 0.4),
        );
        final partial = tester.widget<FractionallySizedBox>(
          find.byKey(const Key('player_scrub_buffered_bar')),
        );
        expect(partial.widthFactor, closeTo(0.4, 0.001));
        final partialRect = tester.getRect(
          find.byKey(const Key('player_scrub_buffered_bar')),
        );
        final playedRect = tester.getRect(
          find.byKey(const Key('player_scrub_progress_bar')),
        );
        expect(partialRect.left, closeTo(playedRect.left, 0.5));
        expect(partialRect.width, greaterThan(playedRect.width));

        // 100% buffered.
        await tester.pumpWidget(
          buildHarness(progress: 0.2, bufferedProgress: 1.0),
        );
        final full = tester.widget<FractionallySizedBox>(
          find.byKey(const Key('player_scrub_buffered_bar')),
        );
        expect(full.widthFactor, closeTo(1.0, 0.001));

        // Overflow (> 1.0) clamps to 1.0; negative and NaN clamp to 0 (hidden).
        await tester.pumpWidget(
          buildHarness(progress: 1.4, bufferedProgress: 1.8),
        );
        expect(
          tester
              .widget<FractionallySizedBox>(
                find.byKey(const Key('player_scrub_buffered_bar')),
              )
              .widthFactor,
          1.0,
        );
        expect(
          tester
              .widget<FractionallySizedBox>(
                find.byKey(const Key('player_scrub_progress_bar')),
              )
              .widthFactor,
          1.0,
        );

        await tester.pumpWidget(
          buildHarness(progress: -0.2, bufferedProgress: double.nan),
        );
        expect(
          find.byKey(const Key('player_scrub_buffered_bar')),
          findsNothing,
        );
        expect(
          tester
              .widget<FractionallySizedBox>(
                find.byKey(const Key('player_scrub_progress_bar')),
              )
              .widthFactor,
          0.0,
        );
      },
    );

    testWidgets(
      'while scrubbing, active fill follows drag while buffered bar retains actual buffered ratio',
      (tester) async {
        await tester.pumpWidget(
          buildHarness(
            progress: 0.75,
            bufferedProgress: 0.40,
            isScrubbing: true,
          ),
        );
        await tester.pumpAndSettle();

        final buffered = tester.widget<FractionallySizedBox>(
          find.byKey(const Key('player_scrub_buffered_bar')),
        );
        final progress = tester.widget<FractionallySizedBox>(
          find.byKey(const Key('player_scrub_progress_bar')),
        );
        expect(buffered.widthFactor, closeTo(0.40, 0.001));
        expect(progress.widthFactor, closeTo(0.75, 0.001));
      },
    );

    testWidgets(
      'stays LTR-anchored in RTL locales and fits 360pt with 1.3 text scale without overflow',
      (tester) async {
        await tester.pumpWidget(
          buildHarness(
            progress: 0.25,
            bufferedProgress: 0.60,
            textDirection: TextDirection.rtl,
            width: 360,
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        final barRect = tester.getRect(find.byType(PlayerCapsuleScrubBar));
        final bufferedRect = tester.getRect(
          find.byKey(const Key('player_scrub_buffered_bar')),
        );
        final progressRect = tester.getRect(
          find.byKey(const Key('player_scrub_progress_bar')),
        );

        // Anchored at physical left even under RTL.
        expect(bufferedRect.left, closeTo(barRect.left, 0.5));
        expect(progressRect.left, closeTo(barRect.left, 0.5));
        expect(bufferedRect.right, greaterThan(progressRect.right));
        expect(bufferedRect.right, lessThan(barRect.right));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'idle buffered bar schedules zero animation frames (low-power safe)',
      (tester) async {
        await tester.pumpWidget(
          buildHarness(progress: 0.25, bufferedProgress: 0.55),
        );
        await tester.pump();
        await tester.pump();
        final frames = await _countScheduledFrames(tester, 60);
        expect(frames, 0);
      },
    );
  });
}
