import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../../../core/app_message.dart';
import '../../../core/diagnostics/device_log.dart';
import '../domain/player_models.dart';
import 'video_backend.dart';

/// Mobile (iOS / Android) [VideoPlaybackBackend] backed by `video_player`.
class NativeVideoBackend implements VideoPlaybackBackend {
  static const MethodChannel _iosBackgroundChannel = MethodChannel(
    'ytm_lyrics_ios/video_background',
  );

  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _surfaceNotifier = ValueNotifier<VideoSurfaceState>(
    const VideoSurfaceState(),
  );

  VideoPlayerController? _controller;
  VoidCallback? _controllerListener;

  int _loadGeneration = 0;

  /// Bumped by play / pause so a late play never overrides a newer pause.
  int _playbackIntent = 0;
  int _positionMs = 0;
  int _durationMs = 0;
  double _volume = 0.85;
  double _speed = 1.0;
  bool _isLive = false;
  bool _completedEmitted = false;
  bool _disposed = false;
  PlayerPlaybackStatus _lastEmittedStatus = PlayerPlaybackStatus.idle;
  int _lastEmittedDurationMs = 0;

  @override
  bool get isSupported => true;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Stream<int> get positionMsStream => _positionController.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  ValueListenable<VideoSurfaceState> get surfaceListenable => _surfaceNotifier;

  @override
  int get currentPositionMs {
    final c = _controller;
    if (c != null && c.value.isInitialized) {
      return c.value.position.inMilliseconds;
    }
    return _positionMs;
  }

  @override
  Future<void> setVideoSource({
    required String url,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
  }) async {
    if (_disposed) return;
    final generation = ++_loadGeneration;
    _isLive = isLive;
    _completedEmitted = false;
    _positionMs = initialPositionMs < 0 ? 0 : initialPositionMs;
    _durationMs = 0;
    _setSurface(const VideoSurfaceState());
    _emitState(PlayerPlaybackStatus.loading, 0);

    await _disposeActiveController();
    if (_disposed || generation != _loadGeneration) return;

    final primary = await _initializeController(
      url: url,
      headers: headers,
      initialPositionMs: initialPositionMs,
      isLive: isLive,
      generation: generation,
    );
    if (_disposed || generation != _loadGeneration) {
      await primary?.dispose();
      return;
    }

    VideoPlayerController? ready = primary;
    if (ready == null &&
        fallbackUrl != null &&
        fallbackUrl.isNotEmpty &&
        fallbackUrl != url) {
      DeviceLog.write('video-backend', 'primary load failed, trying fallback');
      ready = await _initializeController(
        url: fallbackUrl,
        headers: headers,
        initialPositionMs: initialPositionMs,
        isLive: isLive,
        generation: generation,
      );
      if (_disposed || generation != _loadGeneration) {
        await ready?.dispose();
        return;
      }
    }

    if (ready == null) {
      _setSurface(const VideoSurfaceState(hasError: true));
      _emitState(
        PlayerPlaybackStatus.error,
        0,
        errorMessage: const AppMessage(
          AppMessageKind.audioLoadOrPlaybackFailed,
        ),
      );
      throw const AppMessageException(
        AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
      );
    }

    _attachController(ready, generation);
    final value = ready.value;
    _durationMs = isLive ? 0 : value.duration.inMilliseconds;
    _positionMs = value.position.inMilliseconds;
    final ratio = _safeAspectRatio(value);
    _setSurface(VideoSurfaceState(isReady: true, aspectRatio: ratio));
    _emitState(PlayerPlaybackStatus.paused, _durationMs);
    if (!_positionController.isClosed) {
      _positionController.add(_positionMs);
    }
  }

  Future<VideoPlayerController?> _initializeController({
    required String url,
    required Map<String, String> headers,
    required int initialPositionMs,
    required bool isLive,
    required int generation,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final controller = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: headers,
      videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
    );
    try {
      await controller.initialize();
      if (_disposed || generation != _loadGeneration) {
        await controller.dispose();
        return null;
      }
      await _prepareIosBackgroundPlayback();
      if (_disposed || generation != _loadGeneration) {
        await controller.dispose();
        return null;
      }
      await controller.setVolume(_volume);
      if (!isLive && (_speed - 1.0).abs() > 0.001) {
        try {
          await controller.setPlaybackSpeed(_speed);
        } catch (_) {}
      }
      if (!isLive && initialPositionMs > 0) {
        final durMs = controller.value.duration.inMilliseconds;
        final clamped = durMs > 0
            ? initialPositionMs.clamp(0, durMs)
            : initialPositionMs;
        await controller.seekTo(Duration(milliseconds: clamped));
      }
      return controller;
    } catch (e) {
      DeviceLog.write('video-backend', 'init failed kind=${e.runtimeType}');
      try {
        await controller.dispose();
      } catch (_) {}
      return null;
    }
  }

  void _attachController(VideoPlayerController controller, int generation) {
    _controller = controller;
    void listener() {
      if (_disposed ||
          generation != _loadGeneration ||
          !identical(_controller, controller)) {
        return;
      }
      _onControllerTick(controller.value);
    }

    _controllerListener = listener;
    controller.addListener(listener);
  }

  void _onControllerTick(VideoPlayerValue value) {
    if (value.hasError) {
      _setSurface(
        VideoSurfaceState(
          isReady: false,
          aspectRatio: _safeAspectRatio(value),
          hasError: true,
        ),
      );
      _emitState(
        PlayerPlaybackStatus.error,
        _durationMs,
        errorMessage: const AppMessage(
          AppMessageKind.audioLoadOrPlaybackFailed,
        ),
      );
      return;
    }

    if (!value.isInitialized) return;

    final nextDurationMs = _isLive ? 0 : value.duration.inMilliseconds;
    final nextPositionMs = value.position.inMilliseconds;
    _durationMs = nextDurationMs;
    _positionMs = nextPositionMs;

    final ratio = _safeAspectRatio(value);
    if (!_surfaceNotifier.value.isReady ||
        (_surfaceNotifier.value.aspectRatio - ratio).abs() > 0.01) {
      _setSurface(VideoSurfaceState(isReady: true, aspectRatio: ratio));
    }

    if (!_positionController.isClosed) {
      _positionController.add(nextPositionMs);
    }

    final isCompleted =
        !_isLive &&
        value.duration > Duration.zero &&
        value.position >= value.duration &&
        !value.isPlaying;
    if (isCompleted) {
      if (!_completedEmitted) {
        _completedEmitted = true;
        _emitState(PlayerPlaybackStatus.completed, nextDurationMs);
        if (!_completedController.isClosed) {
          _completedController.add(null);
        }
      }
      return;
    }

    if (value.isPlaying && _completedEmitted) {
      _completedEmitted = false;
    }

    final nextStatus = value.isBuffering
        ? PlayerPlaybackStatus.loading
        : (value.isPlaying
              ? PlayerPlaybackStatus.playing
              : PlayerPlaybackStatus.paused);
    if (nextStatus != _lastEmittedStatus ||
        nextDurationMs != _lastEmittedDurationMs) {
      _emitState(nextStatus, nextDurationMs);
    }
  }

  double _safeAspectRatio(VideoPlayerValue value) {
    final ratio = value.aspectRatio;
    if (ratio.isFinite && ratio > 0.1 && ratio < 10.0) {
      return ratio;
    }
    return 16 / 9;
  }

  @override
  bool get handlesAudioFocus =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> play() async {
    final intent = ++_playbackIntent;
    final c = _controller;
    if (_disposed || c == null || !c.value.isInitialized) return;
    _completedEmitted = false;
    await _activateAudioSession();
    if (_disposed ||
        intent != _playbackIntent ||
        !identical(_controller, c) ||
        !c.value.isInitialized) {
      return;
    }
    await c.play();
  }

  @override
  Future<void> resumeAfterForeground() async {
    final intent = _playbackIntent;
    final c = _controller;
    if (_disposed ||
        c == null ||
        !c.value.isInitialized ||
        c.value.hasError ||
        _completedEmitted) {
      return;
    }
    await _prepareIosBackgroundPlayback();
    await _activateAudioSession();
    if (_disposed ||
        intent != _playbackIntent ||
        !identical(_controller, c) ||
        !c.value.isInitialized ||
        c.value.hasError ||
        _completedEmitted) {
      return;
    }
    await c.play();
  }

  Future<void> _prepareIosBackgroundPlayback() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _iosBackgroundChannel.invokeMethod<void>(
        'prepareForBackgroundPlayback',
      );
    } catch (_) {
      // Ignore on unsupported environments and unit tests.
    }
  }

  /// Android is left out: ExoPlayer owns audio focus for video, and a second
  /// request from the same app would pause it.
  Future<void> _activateAudioSession() async {
    if (handlesAudioFocus) return;
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (_) {
      // Ignore if AudioSession is unavailable on the current platform.
    }
  }

  @override
  Future<void> pause() async {
    _playbackIntent++;
    final c = _controller;
    if (_disposed || c == null || !c.value.isInitialized) return;
    await c.pause();
  }

  @override
  Future<void> seek(int positionMs) async {
    final c = _controller;
    if (_disposed || c == null || !c.value.isInitialized || _isLive) return;
    final safe = positionMs < 0 ? 0 : positionMs;
    _completedEmitted = false;
    _positionMs = safe;
    await c.seekTo(Duration(milliseconds: safe));
    if (!_positionController.isClosed) {
      _positionController.add(safe);
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    final c = _controller;
    if (_disposed || c == null || !c.value.isInitialized) return;
    await c.setVolume(_volume);
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (speed.isNaN || speed.isInfinite) return;
    _speed = speed.clamp(0.5, 2.0).toDouble();
    final c = _controller;
    if (_disposed || c == null || !c.value.isInitialized || _isLive) return;
    try {
      await c.setPlaybackSpeed(_speed);
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _loadGeneration++;
    _completedEmitted = false;
    _positionMs = 0;
    _durationMs = 0;
    await _disposeActiveController();
    _setSurface(const VideoSurfaceState());
    _emitState(PlayerPlaybackStatus.idle, 0);
    if (!_positionController.isClosed) {
      _positionController.add(0);
    }
  }

  @override
  Widget buildSurface({Key? key, BoxFit fit = BoxFit.contain}) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return SizedBox.shrink(key: key);
    }
    final size = c.value.size;
    final width = size.width > 0 ? size.width : 16.0;
    final height = size.height > 0 ? size.height : 9.0;
    return ClipRect(
      key: key,
      child: FittedBox(
        fit: fit,
        child: SizedBox(width: width, height: height, child: VideoPlayer(c)),
      ),
    );
  }

  Future<void> _disposeActiveController() async {
    final c = _controller;
    final listener = _controllerListener;
    _controller = null;
    _controllerListener = null;
    if (c == null) return;
    if (listener != null) {
      c.removeListener(listener);
    }
    try {
      await c.dispose();
    } catch (_) {}
  }

  void _setSurface(VideoSurfaceState next) {
    if (!_disposed && _surfaceNotifier.value != next) {
      _surfaceNotifier.value = next;
    }
  }

  void _emitState(
    PlayerPlaybackStatus status,
    int durationMs, {
    AppMessage? errorMessage,
  }) {
    _lastEmittedStatus = status;
    _lastEmittedDurationMs = durationMs;
    if (!_stateController.isClosed) {
      _stateController.add(
        AudioBackendState(
          status: status,
          durationMs: durationMs,
          errorMessage: errorMessage,
        ),
      );
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _loadGeneration++;
    await _disposeActiveController();
    _surfaceNotifier.dispose();
    await _stateController.close();
    await _positionController.close();
    await _completedController.close();
  }
}
