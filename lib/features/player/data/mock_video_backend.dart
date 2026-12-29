import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../core/app_message.dart';
import '../domain/player_models.dart';
import 'video_backend.dart';

/// In-memory [VideoPlaybackBackend] for unit and widget tests.
class MockVideoBackend implements VideoPlaybackBackend {
  MockVideoBackend({this.supported = true});

  final bool supported;

  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _bufferedPositionController = StreamController<int>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _surfaceNotifier = ValueNotifier<VideoSurfaceState>(
    const VideoSurfaceState(),
  );

  PlayerPlaybackStatus _status = PlayerPlaybackStatus.idle;
  int _positionMs = 0;
  int _bufferedPositionMs = 0;
  int _durationMs = 0;
  double _volume = 0.85;
  double _speed = 1.0;
  String? _lastLoadedUrl;
  String? _lastFallbackUrl;
  Map<String, String> _lastHeaders = const {};
  bool _lastIsLive = false;
  bool _disposed = false;

  int _loadId = 0;

  @override
  int get loadId => _loadId;

  int setSourceCallCount = 0;
  int playCallCount = 0;
  int resumeAfterForegroundCallCount = 0;
  int pauseCallCount = 0;
  int stopCallCount = 0;
  int defaultDurationMs = 200000;
  bool failNextLoad = false;
  bool reducedQuality = false;
  int? preferredMaxHeight;
  int setPreferredMaxHeightCallCount = 0;
  bool? lastPreferredApplyNow;

  /// This many play() calls start nothing yet (the first frame is pending).
  int playStartFailuresRemaining = 0;

  /// Holds [setVideoSource] until completed (simulates a slow load). A load that
  /// is not wanted anymore stays held too, which is the hardest case.
  Completer<void>? loadGate;

  /// Holds the end of [stop] until completed (simulates a slow stop).
  Completer<void>? stopGate;

  /// Delays applied to successive seeks (simulates slow seeks).
  final List<Duration> seekDelays = [];
  int seekCallCount = 0;

  @override
  bool handlesAudioFocus = false;
  bool _silentlySuspendedByOs = false;

  String? get lastLoadedUrl => _lastLoadedUrl;
  String? get lastFallbackUrl => _lastFallbackUrl;
  Map<String, String> get lastHeaders => _lastHeaders;
  bool get lastIsLive => _lastIsLive;
  double get volume => _volume;
  double get speed => _speed;
  PlayerPlaybackStatus get status => _status;
  bool get isSilentlySuspendedByOs => _silentlySuspendedByOs;

  @override
  bool get isSupported => supported;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Stream<int> get positionMsStream => _positionController.stream;

  @override
  Stream<int> get bufferedPositionMsStream =>
      _bufferedPositionController.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  ValueListenable<VideoSurfaceState> get surfaceListenable => _surfaceNotifier;

  @override
  int get currentPositionMs => _positionMs;

  @override
  int get currentBufferedPositionMs => _bufferedPositionMs;

  @override
  Future<void> setVideoSource({
    required String url,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
  }) async {
    if (_disposed) return;
    setSourceCallCount++;
    final id = ++_loadId;
    final gate = loadGate;
    if (gate != null) await gate.future;
    // Like the real player: another load or a stop takes its place silently.
    if (_disposed || id != _loadId) return;
    if (failNextLoad) {
      failNextLoad = false;
      _surfaceNotifier.value = const VideoSurfaceState(hasError: true);
      _status = PlayerPlaybackStatus.error;
      _stateController.add(
        AudioBackendState(
          status: PlayerPlaybackStatus.error,
          durationMs: 0,
          errorMessage: const AppMessage(
            AppMessageKind.audioLoadOrPlaybackFailed,
          ),
        ),
      );
      throw const AppMessageException(
        AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
      );
    }
    _lastLoadedUrl = url;
    _lastFallbackUrl = fallbackUrl;
    _lastHeaders = headers;
    _lastIsLive = isLive;
    _positionMs = initialPositionMs < 0 ? 0 : initialPositionMs;
    _bufferedPositionMs = 0;
    _durationMs = isLive ? 0 : defaultDurationMs;
    _status = PlayerPlaybackStatus.paused;
    _surfaceNotifier.value = const VideoSurfaceState(
      isReady: true,
      aspectRatio: 16 / 9,
    );
    _emitState();
    _positionController.add(_positionMs);
    _bufferedPositionController.add(0);
  }

  @override
  Future<void> setReducedQuality(bool reduced) async {
    reducedQuality = reduced;
  }

  @override
  Future<void> setPreferredMaxHeight(
    int? maxHeight, {
    bool applyNow = true,
  }) async {
    preferredMaxHeight = maxHeight;
    setPreferredMaxHeightCallCount++;
    lastPreferredApplyNow = applyNow;
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    playCallCount++;
    if (playStartFailuresRemaining > 0) {
      playStartFailuresRemaining--;
      return;
    }
    _silentlySuspendedByOs = false;
    _status = PlayerPlaybackStatus.playing;
    _emitState();
  }

  @override
  Future<void> resumeAfterForeground() async {
    if (_disposed) return;
    resumeAfterForegroundCallCount++;
    _silentlySuspendedByOs = false;
    if (_status != PlayerPlaybackStatus.completed &&
        _status != PlayerPlaybackStatus.error &&
        _status != PlayerPlaybackStatus.idle) {
      _status = PlayerPlaybackStatus.playing;
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    pauseCallCount++;
    _status = PlayerPlaybackStatus.paused;
    _emitState();
  }

  @override
  Future<void> seek(int positionMs) async {
    if (_disposed) return;
    seekCallCount++;
    if (seekDelays.isNotEmpty) {
      await Future<void>.delayed(seekDelays.removeAt(0));
    }
    if (_disposed) return;
    _positionMs = positionMs < 0 ? 0 : positionMs;
    _positionController.add(_positionMs);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (speed.isNaN || speed.isInfinite) return;
    _speed = speed.clamp(0.5, 2.0).toDouble();
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    stopCallCount++;
    _loadId++;
    _status = PlayerPlaybackStatus.idle;
    _positionMs = 0;
    _bufferedPositionMs = 0;
    _durationMs = 0;
    _surfaceNotifier.value = const VideoSurfaceState();
    _emitState();
    _positionController.add(0);
    _bufferedPositionController.add(0);
    await stopGate?.future;
  }

  @override
  Widget buildSurface({Key? key, BoxFit fit = BoxFit.contain}) {
    return SizedBox.expand(key: key ?? const Key('mock_video_surface'));
  }

  void setSurfaceState(VideoSurfaceState state) {
    if (_disposed) return;
    _surfaceNotifier.value = state;
  }

  void simulatePosition(int positionMs) {
    if (_disposed) return;
    _positionMs = positionMs;
    _positionController.add(_positionMs);
  }

  /// Simulates a buffered playback position update for tests.
  void simulateBufferedPosition(int positionMs) {
    if (_disposed) return;
    _bufferedPositionMs = positionMs < 0 ? 0 : positionMs;
    if (!_bufferedPositionController.isClosed) {
      _bufferedPositionController.add(_bufferedPositionMs);
    }
  }

  void simulateDuration(int durationMs) {
    if (_disposed) return;
    _durationMs = durationMs;
    _emitState();
  }

  void simulateStateOnly(PlayerPlaybackStatus status) {
    if (_disposed) return;
    _status = status;
    _emitState();
  }

  /// Simulates OS suspending the video pipeline while backgrounded without
  /// emitting a `paused` state event.
  void simulateSilentOsSuspend() {
    if (_disposed) return;
    _silentlySuspendedByOs = true;
  }

  void simulateError(AppMessage message) {
    if (_disposed) return;
    _status = PlayerPlaybackStatus.error;
    _surfaceNotifier.value = const VideoSurfaceState(hasError: true);
    _stateController.add(
      AudioBackendState(
        status: PlayerPlaybackStatus.error,
        durationMs: _durationMs,
        errorMessage: message,
      ),
    );
  }

  void simulateCompleted() {
    if (_disposed) return;
    _status = PlayerPlaybackStatus.completed;
    _emitState();
    _completedController.add(null);
  }

  void _emitState() {
    if (!_stateController.isClosed) {
      _stateController.add(
        AudioBackendState(status: _status, durationMs: _durationMs),
      );
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _surfaceNotifier.dispose();
    await _stateController.close();
    await _positionController.close();
    await _bufferedPositionController.close();
    await _completedController.close();
  }
}
