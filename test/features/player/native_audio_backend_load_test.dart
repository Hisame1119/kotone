// The platform interfaces are only faked here; the app never uses them.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/player/data/fragmented_audio_playlist.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/missing_media_detector.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

const _track = YtmTrack(
  videoId: 'a',
  title: 'A',
  artist: 'X',
  durationSeconds: 180,
);
const _primary = 'https://r1.example.com/v?sig=SECRET';
const _fallback = 'https://r2.example.com/v?sig=SECRET';
const _playlist = 'data:application/vnd.apple.mpegurl;base64,U0VDUkVU';

/// Records what reaches the native player, in order. Like the real one, it is
/// created again after an error, starting from the load configuration.
class _Engine extends AudioPlayerPlatform {
  _Engine() : super('engine');

  /// The native `automaticallyWaitsToMinimizeStalling`.
  bool? waits;
  int created = 0;

  final events = StreamController<PlaybackEventMessage>.broadcast();
  final calls = <String>[];

  /// Errors for the next loads, by the start of the URI.
  final failing = <String>{};
  String failureText = 'Cannot open $_primary';
  Completer<void>? loadGate;
  Completer<void>? waitsGate;
  bool waitsFails = false;
  Duration buffered = const Duration(seconds: 180);

  static String name(String uri) => uri.startsWith('data:')
      ? 'packaged'
      : uri.startsWith(_primary)
      ? 'primary'
      : uri.startsWith(_fallback)
      ? 'fallback'
      : uri;

  /// The loads with the setting they ran with.
  List<String> get loads => [
    for (final call in calls)
      if (call.startsWith('load')) call,
  ];

  /// Fails the way the native player does during playback.
  void fail(String? message) =>
      emit(ProcessingStateMessage.idle, errorCode: 7, errorMessage: message);

  void emit(
    ProcessingStateMessage state, {
    Duration position = Duration.zero,
    int? errorCode,
    String? errorMessage,
  }) => events.add(
    PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: buffered,
      duration: const Duration(seconds: 180),
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
      errorCode: errorCode,
      errorMessage: errorMessage,
    ),
  );

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => events.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => const Stream.empty();

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final list = request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    final source = list.children.single as UriAudioSourceMessage;
    final loaded = name(source.uri);
    calls.add('load $loaded waits=$waits');
    emit(ProcessingStateMessage.loading);
    await loadGate?.future;
    if (failing.contains(loaded)) {
      throw PlatformException(code: '7', message: failureText);
    }
    emit(
      ProcessingStateMessage.ready,
      position: request.initialPosition ?? Duration.zero,
    );
    return LoadResponse(duration: const Duration(seconds: 180));
  }

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async {
    calls.add('waits start');
    await waitsGate?.future;
    if (waitsFails) throw PlatformException(code: '1');
    waits = request.enabled;
    return SetAutomaticallyWaitsToMinimizeStallingResponse();
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    calls.add('play');
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    calls.add('pause');
    return PauseResponse();
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    calls.add('speed');
    return SetSpeedResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async => SeekResponse();
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();
  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async => SetAndroidAudioAttributesResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async =>
      DisposeResponse();
}

class _JustAudio extends JustAudioPlatform {
  final engine = _Engine();

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    engine
      ..created += 1
      ..waits = request
          .audioLoadConfiguration!
          .darwinLoadControl!
          .automaticallyWaitsToMinimizeStalling;
    return engine;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();
}

class _Packager extends FragmentedAudioPackager {
  int calls = 0;
  FragmentedPlaylistFailure? failure;
  Completer<void>? gate;
  final tokens = <CancelToken>[];

  @override
  Future<String> package(
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    calls++;
    tokens.add(cancelToken);
    await gate?.future;
    final reason = failure;
    if (reason != null) throw FragmentedPlaylistException(reason);
    return _playlist;
  }
}

Future<void> _settle([int ms = 30]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final platform = _JustAudio();
  JustAudioPlatform.instance = platform;
  AudioServicePlatform.instance = NoOpAudioService();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    ..setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => null,
    )
    ..setMockMethodCallHandler(
      const MethodChannel('ytm_lyrics_ios/device_log'),
      (call) async => null,
    )
    ..setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => Directory.systemTemp.path,
    );

  late NativeAudioBackend backend;
  late _Packager packager;
  late List<AudioBackendState> states;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    DeviceLog.clearForTest();
    packager = _Packager();
    backend = NativeAudioBackend(packager: packager);
    states = [];
    backend.stateStream.listen(states.add);
  });
  tearDown(() async {
    // The handler and its player are shared, so leave them idle.
    platform.engine
      ..failing.clear()
      ..waitsFails = false
      ..buffered = const Duration(seconds: 180);
    await backend.stop();
    await backend.dispose();
    await _settle();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> load({
    String url = _primary,
    String? fallbackUrl = _fallback,
    bool isLive = false,
    bool eagerPlay = true,
  }) => backend.setAudioSource(
    url: url,
    track: _track,
    fallbackUrl: fallbackUrl,
    isLive: isLive,
    eagerPlay: eagerPlay,
  );

  /// Gets the engine running before the part under test.
  Future<_Engine> warmUp() async {
    await load(url: 'file:///tmp/old.m4a', fallbackUrl: null);
    await _settle();
    DeviceLog.clearForTest();
    states.clear();
    return platform.engine..calls.clear();
  }

  /// Completes once an active detector would have reported the position staying
  /// past [bufferedEnd].
  Future<void> overrunJudged(Duration bufferedEnd) async {
    final overrunMs =
        bufferedEnd.inMilliseconds + MissingMediaDetector.overrunMs;
    final held = Stopwatch();
    await for (final positionMs in backend.positionMsStream) {
      if (positionMs < overrunMs) continue;
      // Positions arrive here after the backend has judged them, so this one
      // may have been judged just before the hold time was over. The next one
      // is judged after it.
      if (held.elapsed >= MissingMediaDetector.holdTime) break;
      held.start();
    }
    await backend.positionMsStream.first;
  }

  void expectNoSecrets() {
    final shown = states
        .map((s) => s.errorMessage)
        .whereType<AppMessage>()
        .map((m) => '${m.detail}');
    for (final text in [...shown, DeviceLog.dump()]) {
      expect(text, isNot(contains('SECRET')));
      expect(text, isNot(contains('U0VDUkVU')));
      expect(text, isNot(contains('://')));
    }
  }

  test('a new player also waits for stalls with a packaged song', () async {
    final engine = platform.engine;
    // Idle: neither the first song nor one after stop() finds a player.
    final created = engine.created;
    engine.calls.clear();
    await load();
    expect(engine.created, created + 1);
    expect(engine.loads, ['load packaged waits=true']);
    expect(DeviceLog.dump(), contains('kind=packaged precise=na'));
    expectNoSecrets();
  });

  test('a new player does not wait with a downloaded song', () async {
    final engine = platform.engine..calls.clear();
    final created = engine.created;
    await load(url: 'file:///tmp/a.m4a');
    expect(engine.created, created + 1);
    expect(engine.loads, ['load file:///tmp/a.m4a waits=false']);
  });

  test('each kind of source sets the waiting again', () async {
    final engine = await warmUp();
    const manifest = 'https://e.com/a.m3u8';
    for (final (url, isLive, waits, loaded) in [
      (_primary, false, true, 'packaged'),
      ('file:///tmp/a.m4a', false, false, 'file:///tmp/a.m4a'),
      (manifest, false, true, manifest),
      (manifest, true, false, manifest),
      (_primary, true, false, 'primary'),
    ]) {
      engine.calls.clear();
      await load(url: url, isLive: isLive);
      expect(engine.loads, ['load $loaded waits=$waits']);
    }
    expect(packager.calls, 1);
  });

  test('Android is left as it was', () async {
    final engine = await warmUp();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await load();
    expect(engine.calls, isNot(contains('waits start')));
    expect(engine.loads.single, startsWith('load primary'));
    expect(packager.calls, 0);
  });

  test('without a playlist the stream is played directly', () async {
    final engine = await warmUp();
    packager.failure = FragmentedPlaylistFailure.timeout;
    await load();
    expect(engine.loads, ['load primary waits=false']);
    expect(DeviceLog.dump(), contains('packaging skipped reason=timeout'));
    expect(DeviceLog.dump(), contains('kind=http precise=true'));
  });

  test('failed loads fall back in order and set the waiting', () async {
    final engine = await warmUp();
    engine.failing.addAll(['packaged', 'primary']);
    await load();
    expect(engine.loads, [
      'load packaged waits=true',
      'load primary waits=false',
      'load fallback waits=false',
    ]);
    expect(states.last.status, isNot(PlayerPlaybackStatus.error));
    expect(DeviceLog.dump(), contains('kind=http precise=true'));
    expectNoSecrets();
  });

  test('a load that fails for good shows no URI', () async {
    final engine = await warmUp();
    engine.failing.addAll(['packaged', 'primary', 'fallback']);
    await load();
    await _settle();
    expect(states.last.status, PlayerPlaybackStatus.error);
    expect(states.last.errorMessage!.detail, contains('Cannot open'));
    expectNoSecrets();
  });

  test('a failure during playback goes on with the next source', () async {
    final engine = await warmUp();
    await load();
    engine.calls.clear();
    engine.fail('Lost $_playlist');
    await _settle();
    expect(engine.loads, ['load primary waits=false']);
    expect(DeviceLog.dump(), contains('kind=http precise=true'));

    engine.calls.clear();
    engine.failing.add('fallback');
    engine.fail('Lost $_primary');
    await _settle();
    expect(engine.loads, ['load fallback waits=false']);
    // Nothing is left, so the original error is shown.
    expect(states.last.status, PlayerPlaybackStatus.error);
    expect(states.last.errorMessage!.detail, 'Lost');
    expectNoSecrets();
  });

  test('a failure during playback keeps playing, or stays paused', () async {
    for (final pause in ['never', 'before', 'while loading']) {
      final engine = await warmUp();
      await load();
      await backend.play();
      if (pause == 'before') await backend.pause();
      engine.loadGate = Completer();
      engine.calls.clear();
      engine.fail(null);
      await _settle();
      if (pause == 'while loading') await backend.pause();
      engine.loadGate!.complete();
      engine.loadGate = null;
      await _settle();
      expect(engine.loads, ['load primary waits=false'], reason: pause);
      expect(
        states.last.status,
        pause == 'never'
            ? PlayerPlaybackStatus.playing
            : PlayerPlaybackStatus.paused,
        reason: pause,
      );
    }
  });

  test('an error without a further source shows no URI', () async {
    for (final (message, shown) in [
      ('Lost file:///var/SECRET', 'Lost'),
      (_playlist, null),
    ]) {
      final engine = await warmUp();
      engine.fail(message);
      await _settle();
      final error = states.firstWhere((s) => s.errorMessage != null);
      expect(error.status, PlayerPlaybackStatus.error);
      expect(error.errorMessage!.detail, shown);
      expect(
        error.errorMessage!.kind,
        shown == null
            ? AppMessageKind.nativePlaybackErrorCode
            : AppMessageKind.serverMessage,
      );
      expectNoSecrets();
    }
  });

  test('skipping while the playlist is made drops it', () async {
    final engine = await warmUp();
    packager.gate = Completer();
    final old = load();
    await _settle();
    await load(url: 'file:///tmp/next.m4a', fallbackUrl: null);
    expect(packager.tokens.single.isCancelled, isTrue);
    packager.gate!.complete();
    await old;
    expect(engine.loads, ['load file:///tmp/next.m4a waits=false']);
  });

  for (final path in ['first', 'load fallback', 'runtime fallback']) {
    group('while the waiting is being set ($path)', () {
      late _Engine engine;
      late Future<void> pending;
      late String source;

      setUp(() async {
        engine = await warmUp();
        final gate = Completer<void>();
        switch (path) {
          case 'first':
            source = 'packaged waits=true';
            engine.waitsGate = gate;
            pending = load();
          case 'load fallback':
            source = 'primary waits=false';
            engine.failing.add('packaged');
            engine.loadGate = Completer();
            pending = load();
            await _settle();
            engine.waitsGate = gate;
            engine.loadGate!.complete();
          default:
            source = 'primary waits=false';
            await load();
            engine.waitsGate = gate;
            engine.fail(null);
            pending = Future.value();
        }
        await _settle();
        expect(engine.waitsGate, gate);
        expect(engine.calls, contains('waits start'));
        engine.calls.clear();
      });

      void open() {
        engine.waitsGate!.complete();
        engine.waitsGate = null;
      }

      test('the source is handed over only afterwards', () async {
        open();
        await pending;
        await _settle();
        expect(engine.loads, ['load $source']);
      });

      // A new player (runtime fallback) gets it from the plugin.
      if (path != 'runtime fallback') {
        test('a failing setting does not stop the load', () async {
          engine.waitsFails = true;
          open();
          await pending;
          await _settle();
          engine.waitsFails = false;
          expect(engine.loads, hasLength(1));
        });
      }

      test('a stop hands nothing over', () async {
        final stopped = backend.stop();
        open();
        await Future.wait([pending, stopped]);
        await _settle();
        expect(engine.loads, isEmpty);
      });

      test('a pause still loads, but does not play', () async {
        await backend.pause();
        open();
        await pending;
        await _settle();
        expect(engine.loads, ['load $source']);
        expect(engine.calls, isNot(contains('play')));
        expect(states.last.status, PlayerPlaybackStatus.paused);
      });
    });
  }

  test('the kick waits for the load to settle', () async {
    final engine = await warmUp();
    engine.loadGate = Completer();
    final pending = load();
    await _settle();
    expect(engine.calls, contains('play'));
    // The engine claims to be ready before the load has settled.
    engine.emit(ProcessingStateMessage.ready);
    await _settle(700);
    expect(DeviceLog.dump(), isNot(contains('eagerKick')));
    expect(engine.calls, isNot(contains('speed')));
    engine.loadGate!.complete();
    engine.loadGate = null;
    await pending;
    await _settle();
    expect(DeviceLog.dump(), contains('eagerKick kind=ready'));
  });

  test('a pause during the load also stops the late kick', () async {
    final engine = await warmUp();
    engine.loadGate = Completer();
    final pending = load();
    await _settle();
    await backend.pause();
    engine.loadGate!.complete();
    engine.loadGate = null;
    await pending;
    await _settle();
    expect(DeviceLog.dump(), isNot(contains('eagerKick')));
  });

  test(
    'media missing in a packaged song is reported, not in a direct one',
    () async {
      final engine = await warmUp();
      for (final packaged in [true, false]) {
        packager.failure = packaged ? null : FragmentedPlaylistFailure.network;
        states.clear();
        engine.buffered = const Duration(seconds: 20);
        await load();
        await backend.play();
        // Listen before the position moves past the buffered end.
        final judged = packaged
            ? backend.stateStream.firstWhere(
                (s) => s.missingMediaFromMs != null,
              )
            : overrunJudged(engine.buffered);
        engine.emit(
          ProcessingStateMessage.ready,
          position: const Duration(seconds: 22),
        );
        await judged;
        expect(
          states.map((s) => s.missingMediaFromMs).nonNulls,
          packaged ? [20000] : isEmpty,
        );
      }
    },
  );
}
