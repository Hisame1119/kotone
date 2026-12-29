import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_video_backend.dart';

/// A player whose position only moves when the test says so.
class _FakePlatform extends VideoPlayerPlatform {
  final Map<int, StreamController<VideoEvent>> _events = {};
  final List<String> calls = [];
  int _nextId = 0;

  /// Players that never get ready.
  final Set<int> stuck = {};
  final List<int> disposed = [];

  /// Positions returned one by one; null fails the read. The last one repeats.
  List<int?> positions = [0];

  Duration duration = const Duration(minutes: 3);

  void emit(VideoEvent event) => _events[_nextId - 1]!.add(event);

  void emitPlaying(bool playing) => emit(
    VideoEvent(
      eventType: VideoEventType.isPlayingStateUpdate,
      isPlaying: playing,
    ),
  );

  int count(String name) => calls.where((c) => c.startsWith(name)).length;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    final events = StreamController<VideoEvent>();
    _events[id] = events;
    if (stuck.contains(id)) return id;
    events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: const Size(1920, 1080),
        duration: duration,
      ),
    );
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> play(int playerId) async => calls.add('play:$playerId');

  @override
  Future<void> pause(int playerId) async => calls.add('pause:$playerId');

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async =>
      calls.add('speed:$playerId');

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> dispose(int playerId) async => disposed.add(playerId);

  @override
  Future<Duration> getPosition(int playerId) async {
    final next = positions.length > 1 ? positions.removeAt(0) : positions.first;
    if (next == null) throw PlatformException(code: 'position');
    return Duration(milliseconds: next);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const policyChannel = MethodChannel('ytm_lyrics_ios/video_background');
  const sessionChannel = MethodChannel('com.ryanheise.audio_session');
  const avSessionChannel = MethodChannel('com.ryanheise.av_audio_session');

  late VideoPlayerPlatform original;
  late _FakePlatform platform;
  late List<String> channelCalls;

  setUp(() {
    original = VideoPlayerPlatform.instance;
    platform = _FakePlatform();
    VideoPlayerPlatform.instance = platform;
    channelCalls = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in [policyChannel, sessionChannel, avSessionChannel]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        channelCalls.add(call.method);
        return null;
      });
    }
  });

  tearDown(() {
    VideoPlayerPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in [policyChannel, sessionChannel, avSessionChannel]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  /// Runs [body] with a video that has started, and with the calls made while
  /// starting it forgotten.
  void withPlayingVideo(
    void Function(FakeAsync async, NativeVideoBackend backend) body, {
    bool isLive = true,
    TargetPlatform target = TargetPlatform.iOS,
  }) {
    debugDefaultTargetPlatformOverride = target;
    platform.calls.clear();
    fakeAsync((async) {
      final backend = NativeVideoBackend();
      unawaited(
        backend.setVideoSource(url: 'https://example.com/a', isLive: isLive),
      );
      async.flushMicrotasks();
      unawaited(backend.play());
      async.flushMicrotasks();
      expect(platform.count('play'), 1, reason: 'the video must have started');
      platform.calls.clear();
      channelCalls.clear();
      body(async, backend);
      unawaited(backend.dispose());
      async.flushMicrotasks();
    });
    debugDefaultTargetPlatformOverride = null;
  }

  void resume(FakeAsync async, NativeVideoBackend backend) {
    unawaited(backend.resumeAfterForeground());
    async.elapse(const Duration(seconds: 2));
  }

  /// Calls that act on the player or the session; reading stats does not.
  Iterable<String> touching() => channelCalls.where((c) => c != 'startStats');

  /// Every read, including the plugin's own polling, moves forward.
  List<int?> advancing() => [for (var i = 1; i <= 200; i++) i * 100];

  test('#296: a load nobody waits for anymore ends at once and leaves the '
      'next one alone', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final backend = NativeVideoBackend();
    addTearDown(backend.dispose);
    Future<void> load(String name) => backend.setVideoSource(
      url: 'https://live.invalid/$name.m3u8',
      isLive: true,
    );
    // Given up while the plugin is still creating it.
    platform.stuck.add(0);
    final first = load('a');
    final firstId = backend.loadId;
    await Future<void>.delayed(Duration.zero);
    final second = load('b');
    expect(backend.loadId, isNot(firstId));
    await Future.wait([first, second]).timeout(const Duration(seconds: 2));
    expect(platform.disposed, isEmpty, reason: 'the plugin is setting it up');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(platform.disposed, [0]);
    await backend.play();
    expect(platform.calls, contains('play:1'));

    // A stop ends a load as well.
    platform.stuck.add(2);
    final third = load('c');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await backend.stop();
    await third.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(Duration.zero);
    expect(platform.disposed, [0, 1, 2]);
  });

  group('#296: start stats', () {
    late Object? Function() answer;

    setUp(() {
      DeviceLog.clearForTest();
      answer = () => {
        'startupMs': 1234.6,
        'requests': 3.0,
        'observedBps': double.nan,
        'indicatedBps': -1.0,
        'uri': 'https://secret.example/a',
        'bytes': 'https://secret.example/b',
      };
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(policyChannel, (call) async {
            channelCalls.add(call.method);
            return call.method == 'startStats' ? answer() : null;
          });
    });

    int asked() => channelCalls.where((c) => c == 'startStats').length;
    List<String> logged() => [
      for (final line in DeviceLog.dump().split('\n'))
        if (line.contains('start stats')) line,
    ];
    void start(FakeAsync async) {
      platform.positions = advancing();
      platform.emitPlaying(true);
      async.flushMicrotasks();
    }

    test('are logged once per live load, known numbers only', () {
      withPlayingVideo((async, backend) {
        start(async);
        async.elapse(const Duration(milliseconds: 1900));
        expect(asked(), 0);
        async.elapse(const Duration(milliseconds: 200));
        platform.emitPlaying(false);
        async.flushMicrotasks();
        platform.emitPlaying(true);
        async.elapse(const Duration(seconds: 5));
        expect(asked(), 1);
      });
      expect(
        logged().single,
        endsWith('start stats startupMs=1235 requests=3'),
      );
      expect(DeviceLog.dump(), isNot(contains('secret.example')));
    });

    test('are dropped when the station changed meanwhile', () {
      withPlayingVideo((async, backend) {
        start(async);
        async.elapse(const Duration(seconds: 1));
        unawaited(backend.stop());
        async.elapse(const Duration(seconds: 5));
        expect(asked(), 0);
      });
      withPlayingVideo((async, backend) {
        answer = () {
          unawaited(backend.stop());
          return {'startupMs': 1.0};
        };
        start(async);
        async.elapse(const Duration(seconds: 3));
        expect(asked(), 1);
      });
      expect(logged(), isEmpty);
    });

    test('missing or failing stats leave playback alone', () {
      for (final reply in <Object? Function()>[
        () => null,
        () => throw PlatformException(code: 'none'),
      ]) {
        withPlayingVideo((async, backend) {
          answer = reply;
          start(async);
          async.elapse(const Duration(seconds: 3));
          expect(asked(), 1);
          expect(platform.calls, isEmpty);
        });
      }
      expect(logged(), isEmpty);
    });

    test('are left out for songs and on Android', () {
      withPlayingVideo(isLive: false, (async, backend) {
        start(async);
        async.elapse(const Duration(seconds: 3));
        expect(asked(), 0);
      });
      withPlayingVideo(target: TargetPlatform.android, (async, backend) {
        start(async);
        async.elapse(const Duration(seconds: 3));
        expect(asked(), 0);
      });
    });
  });

  for (final isLive in [true, false]) {
    final kind = isLive ? 'live' : 'normal';

    test('$kind video that keeps playing is left untouched on return', () {
      withPlayingVideo(isLive: isLive, (async, backend) {
        platform.positions = advancing();
        resume(async, backend);
        expect(platform.calls, isEmpty);
        expect(touching(), isEmpty);
      });
    });

    test('$kind video stopped silently by the OS resumes once', () {
      withPlayingVideo(isLive: isLive, (async, backend) {
        platform.positions = [5000];
        resume(async, backend);
        expect(platform.count('play'), 1);
        expect(channelCalls, contains('prepareForBackgroundPlayback'));
      });
    });

    test(
      '$kind video replaced during the check does not resume the old one',
      () {
        withPlayingVideo(isLive: isLive, (async, backend) {
          platform.positions = [5000];
          unawaited(backend.resumeAfterForeground());
          async.elapse(const Duration(milliseconds: 300));
          unawaited(
            backend.setVideoSource(
              url: 'https://example.com/b',
              isLive: isLive,
            ),
          );
          async.elapse(const Duration(seconds: 2));
          expect(platform.count('play'), 0);
        });
      },
    );
  }

  test('opening and closing Control Center twice leaves it untouched', () {
    withPlayingVideo((async, backend) {
      platform.positions = advancing();
      unawaited(backend.resumeAfterForeground());
      async.elapse(const Duration(milliseconds: 50));
      resume(async, backend);
      expect(platform.calls, isEmpty);
      expect(touching(), isEmpty);
    });
  });

  test('a stop the OS reported resumes without waiting', () {
    withPlayingVideo((async, backend) {
      platform.emitPlaying(false);
      async.flushMicrotasks();
      unawaited(backend.resumeAfterForeground());
      async.flushMicrotasks();
      expect(platform.count('play'), 1);
    });
  });

  test('a buffering video that does not move resumes', () {
    withPlayingVideo((async, backend) {
      platform.positions = [5000];
      platform.emit(VideoEvent(eventType: VideoEventType.bufferingStart));
      async.flushMicrotasks();
      resume(async, backend);
      expect(platform.count('play'), 1);
    });
  });

  test('a position that can never be read resumes', () {
    // The plugin polls the position too and lets a failure through.
    runZonedGuarded(() {
      withPlayingVideo((async, backend) {
        platform.positions = [null];
        resume(async, backend);
      });
    }, (error, _) => expect(error, isA<PlatformException>()));
    expect(platform.count('play'), 1);
  });

  test('one failed read is not taken for a stop', () {
    runZonedGuarded(() {
      withPlayingVideo((async, backend) {
        platform.positions = [null, null, null, ...advancing()];
        resume(async, backend);
      });
    }, (error, _) => expect(error, isA<PlatformException>()));
    expect(platform.calls, isEmpty);
  });

  test('one jump back of a live stream is not taken for a stop', () {
    withPlayingVideo((async, backend) {
      platform.positions = [9000, 9000, 9000, 4000, ...advancing().skip(41)];
      resume(async, backend);
      expect(platform.calls, isEmpty);
    });
  });

  test('a pause during the check is kept', () {
    withPlayingVideo((async, backend) {
      platform.positions = [5000];
      unawaited(backend.resumeAfterForeground());
      async.elapse(const Duration(milliseconds: 300));
      unawaited(backend.pause());
      async.elapse(const Duration(seconds: 2));
      expect(platform.count('play'), 0);
      expect(platform.count('pause'), 1);
    });
  });

  test('disposing or failing during the check does not resume', () {
    withPlayingVideo((async, backend) {
      platform.positions = [5000];
      unawaited(backend.resumeAfterForeground());
      async.elapse(const Duration(milliseconds: 300));
      unawaited(backend.dispose());
      async.elapse(const Duration(seconds: 2));
      expect(platform.count('play'), 0);
    });
    withPlayingVideo((async, backend) {
      platform.positions = [5000];
      unawaited(backend.resumeAfterForeground());
      async.elapse(const Duration(milliseconds: 300));
      platform._events[platform._nextId - 1]!.addError(
        PlatformException(code: 'failed', message: 'failed'),
      );
      async.elapse(const Duration(seconds: 2));
      expect(platform.count('play'), 0);
    });
  });

  test('a track that ends during the check does not start again', () {
    withPlayingVideo(isLive: false, (async, backend) {
      platform.positions = [5000];
      unawaited(backend.resumeAfterForeground());
      async.elapse(const Duration(milliseconds: 300));
      platform.positions = [platform.duration.inMilliseconds];
      platform.emit(VideoEvent(eventType: VideoEventType.completed));
      async.elapse(const Duration(seconds: 2));
      expect(platform.count('play'), 0);
    });
  });

  test('repeated returns resume a stopped video only once', () {
    // While the first one is still checking.
    withPlayingVideo((async, backend) {
      platform.positions = [5000];
      unawaited(backend.resumeAfterForeground());
      async.elapse(const Duration(milliseconds: 500));
      resume(async, backend);
      expect(platform.count('play'), 1);
    });
    // While the first one is already preparing to play.
    withPlayingVideo((async, backend) {
      platform.positions = [5000];
      final gate = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(policyChannel, (call) async {
            channelCalls.add(call.method);
            if (!gate.isCompleted) await gate.future;
            return null;
          });
      unawaited(backend.resumeAfterForeground());
      async.elapse(const Duration(milliseconds: 1200));
      expect(channelCalls, contains('prepareForBackgroundPlayback'));
      unawaited(backend.resumeAfterForeground());
      gate.complete();
      async.elapse(const Duration(seconds: 2));
      expect(platform.count('play'), 1);
    });
  });

  test('Android resumes at once without checking the position', () {
    withPlayingVideo(target: TargetPlatform.android, (async, backend) {
      platform.positions = advancing();
      unawaited(backend.resumeAfterForeground());
      async.flushMicrotasks();
      expect(platform.count('play'), 1);
      expect(touching(), isEmpty);
    });
  });
}
