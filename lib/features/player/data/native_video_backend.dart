import 'dart:async';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../../../core/app_message.dart';
import '../../../core/diagnostics/device_log.dart';
import '../domain/buffered_position.dart';
import '../domain/player_models.dart';
import 'video_backend.dart';
import 'video_position_clock.dart';

/// Highest picture that still counts as reduced while the full-size video is
/// not visible on screen. The lowest variants may come with a lower audio
/// quality, so they are not chosen.
const int kReducedVideoMaxHeight = 360;

/// Maximum gap (ms) between adjacent video buffered ranges that are treated as
/// one contiguous buffered span, and boundary tolerance when matching
/// [positionMs] against a merged range.
const int kVideoBufferedRangeToleranceMs = kBufferedRangeToleranceMs;

/// Resolves the buffered playback position (ms) from [buffered] ranges.
/// See [resolveBufferedPositionMs] for the shared semantics.
int resolveVideoBufferedPositionMs(
  List<DurationRange> buffered, {
  required int positionMs,
  int durationMs = 0,
  bool isLive = false,
}) {
  return resolveBufferedPositionMs(
    [
      for (final range in buffered)
        (startMs: range.start.inMilliseconds, endMs: range.end.inMilliseconds),
    ],
    positionMs: positionMs,
    durationMs: durationMs,
    isLive: isLive,
  );
}

/// Resolves the effective maximum vertical resolution for [platform] given the
/// user's [preferredMaxHeight] and whether [reducedQuality] is active.
@visibleForTesting
int? resolveEffectiveVideoMaxHeight({
  required int? preferredMaxHeight,
  required bool reducedQuality,
  required TargetPlatform platform,
}) {
  if (platform == TargetPlatform.iOS) {
    if (reducedQuality) {
      return preferredMaxHeight == null
          ? kReducedVideoMaxHeight
          : math.min(preferredMaxHeight, kReducedVideoMaxHeight);
    }
    return preferredMaxHeight;
  }
  if (platform == TargetPlatform.android) {
    // On Android, layout-driven reduced quality is ignored so collapsing or
    // expanding the player never triggers a track reset.
    return preferredMaxHeight;
  }
  return null;
}

/// Picks the best matching [VideoTrack] for [maxHeight].
///
/// When [requireBitrate] is true (iOS), only tracks with a positive bitrate are
/// considered because AVFoundation applies selection via `preferredPeakBitRate`.
/// When no usable track is at or below [maxHeight], returns the lowest-height
/// usable track if [fallbackToLowest] is true, or `null` otherwise.
@visibleForTesting
VideoTrack? pickVideoTrackForMaxHeight(
  List<VideoTrack> tracks, {
  required int maxHeight,
  required bool requireBitrate,
  required bool fallbackToLowest,
}) {
  VideoTrack? bestWithinCap;
  VideoTrack? lowestOverall;
  for (final track in tracks) {
    final height = track.height ?? 0;
    final bitrate = track.bitrate ?? 0;
    if (height <= 0) continue;
    if (requireBitrate && bitrate <= 0) continue;

    if (height <= maxHeight) {
      if (bestWithinCap == null ||
          height > bestWithinCap.height! ||
          (height == bestWithinCap.height &&
              bitrate > (bestWithinCap.bitrate ?? 0))) {
        bestWithinCap = track;
      }
    }

    if (fallbackToLowest) {
      if (lowestOverall == null ||
          height < lowestOverall.height! ||
          (height == lowestOverall.height &&
              bitrate > (lowestOverall.bitrate ?? 0))) {
        lowestOverall = track;
      }
    }
  }
  return bestWithinCap ?? (fallbackToLowest ? lowestOverall : null);
}

/// The sharpest variant that is at most [maxHeight] high and has a bitrate to
/// limit the stream to, or null when there is none.
@visibleForTesting
VideoTrack? pickReducedVideoTrack(
  List<VideoTrack> tracks, {
  required int maxHeight,
}) => pickVideoTrackForMaxHeight(
  tracks,
  maxHeight: maxHeight,
  requireBitrate: true,
  fallbackToLowest: false,
);

/// Minimal seam over `VideoPlayerController`'s video track API so
/// [VideoQualityCoordinator] can be tested deterministically without platform
/// channels.
@visibleForTesting
abstract interface class VideoTrackDriver {
  bool get isVideoTrackSupportAvailable;

  Future<List<VideoTrack>> getVideoTracks();

  Future<void> selectVideoTrack(VideoTrack? track);
}

class _ControllerTrackDriver implements VideoTrackDriver {
  _ControllerTrackDriver(this._controller);

  final VideoPlayerController _controller;

  @override
  bool get isVideoTrackSupportAvailable =>
      _controller.value.isInitialized &&
      _controller.isVideoTrackSupportAvailable();

  @override
  Future<List<VideoTrack>> getVideoTracks() => _controller.getVideoTracks();

  @override
  Future<void> selectVideoTrack(VideoTrack? track) =>
      _controller.selectVideoTrack(track);
}

/// Coordinates user-selected resolution caps and layout-driven reduced quality
/// across controller lifecycles without blocking playback or touching stale
/// controllers.
@visibleForTesting
class VideoQualityCoordinator {
  VideoQualityCoordinator({this.platformOverride, bool? isWeb})
    : _isWeb = isWeb ?? kIsWeb;

  final TargetPlatform? platformOverride;
  final bool _isWeb;

  int? _preferredMaxHeight;
  bool _reducedQuality = false;
  int _requestSeq = 0;
  int? _activeGeneration;
  VideoTrackDriver? _driver;

  TargetPlatform get _platform => platformOverride ?? defaultTargetPlatform;

  bool get _isSupportedPlatform =>
      !_isWeb &&
      (_platform == TargetPlatform.iOS || _platform == TargetPlatform.android);

  /// Current effective vertical cap (`null` means automatic selection).
  int? get effectiveMaxHeight => _isSupportedPlatform
      ? resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: _preferredMaxHeight,
          reducedQuality: _reducedQuality,
          platform: _platform,
        )
      : null;

  void setPreferredMaxHeight(int? maxHeight, {bool applyNow = true}) {
    final before = effectiveMaxHeight;
    _preferredMaxHeight = maxHeight;
    final after = effectiveMaxHeight;
    if (!applyNow) {
      // Invalidate any in-flight quality fetch so it cannot apply to the
      // previous controller before the upcoming setVideoSource runs.
      _requestSeq++;
      return;
    }
    if (before == after) return;
    unawaited(_applyQuality());
  }

  void setReducedQuality(bool reduced) {
    final before = effectiveMaxHeight;
    _reducedQuality = reduced;
    final after = effectiveMaxHeight;
    if (before == after) return;
    unawaited(_applyQuality());
  }

  void onSourceClearing() {
    _requestSeq++;
    _activeGeneration = null;
    _driver = null;
  }

  void onSourceAttached(int generation, VideoTrackDriver driver) {
    _activeGeneration = generation;
    _driver = driver;
    if (effectiveMaxHeight != null) {
      unawaited(_applyQuality());
    }
  }

  Future<void> _applyQuality() async {
    if (!_isSupportedPlatform) return;
    final driver = _driver;
    final generation = _activeGeneration;
    if (driver == null || generation == null) return;
    final request = ++_requestSeq;
    final targetMaxHeight = effectiveMaxHeight;
    final fallbackToLowest = _preferredMaxHeight != null;
    final requireBitrate = _platform == TargetPlatform.iOS;

    bool isCurrent() =>
        request == _requestSeq &&
        generation == _activeGeneration &&
        identical(driver, _driver);

    try {
      if (!driver.isVideoTrackSupportAvailable) return;
      if (targetMaxHeight == null) {
        await driver.selectVideoTrack(null);
        return;
      }

      final tracks = await driver.getVideoTracks();
      if (!isCurrent()) return;

      var usableCount = 0;
      for (final track in tracks) {
        final height = track.height ?? 0;
        final bitrate = track.bitrate ?? 0;
        if (height > 0 && (!requireBitrate || bitrate > 0)) {
          usableCount++;
        }
      }
      // Single-quality streams (e.g. MP4 fallback or single-variant HLS) have
      // nothing to switch between; skip to avoid an unnecessary track reset.
      if (usableCount <= 1) return;

      final choice = pickVideoTrackForMaxHeight(
        tracks,
        maxHeight: targetMaxHeight,
        requireBitrate: requireBitrate,
        fallbackToLowest: fallbackToLowest,
      );
      if (choice == null || !isCurrent()) return;
      await driver.selectVideoTrack(choice);
    } catch (e) {
      DeviceLog.write('video-backend', 'quality failed kind=${e.runtimeType}');
    }
  }
}

/// Mobile (iOS / Android) [VideoPlaybackBackend] backed by `video_player`.
class NativeVideoBackend implements VideoPlaybackBackend {
  static const MethodChannel _iosBackgroundChannel = MethodChannel(
    'ytm_lyrics_ios/video_background',
  );

  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _bufferedPositionController = StreamController<int>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _surfaceNotifier = ValueNotifier<VideoSurfaceState>(
    const VideoSurfaceState(),
  );

  VideoPlayerController? _controller;
  VoidCallback? _controllerListener;

  int _loadGeneration = 0;

  /// Ends the wait for the player that is being prepared.
  Completer<void>? _preparing;

  /// Bumped by play / pause so a late play never overrides a newer pause.
  int _playbackIntent = 0;

  /// Bumped by every return to the foreground, so only the latest may resume.
  int _resumeRequest = 0;
  int _positionMs = 0;
  int _bufferedPositionMs = 0;
  int _durationMs = 0;
  final _clock = VideoPositionClock();
  final _quality = VideoQualityCoordinator();

  /// Load whose start was already measured, and the measurement still due.
  int _measuredGeneration = -1;
  Timer? _startStatsTimer;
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
  Stream<int> get bufferedPositionMsStream =>
      _bufferedPositionController.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  ValueListenable<VideoSurfaceState> get surfaceListenable => _surfaceNotifier;

  /// The plugin refreshes its position every 100 ms only. Lyrics and stream
  /// handoffs need a finer one, so the time in between is filled in.
  @override
  int get currentPositionMs {
    final c = _controller;
    if (c != null && c.value.isInitialized) return _clock.positionMs;
    return _positionMs;
  }

  @override
  int get currentBufferedPositionMs => _bufferedPositionMs;

  @override
  int get loadId => _loadGeneration;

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
    _quality.onSourceClearing();
    _isLive = isLive;
    _completedEmitted = false;
    _positionMs = initialPositionMs < 0 ? 0 : initialPositionMs;
    _durationMs = 0;
    _emitBufferedPosition(0);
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
    _updateClock(value);
    _quality.onSourceAttached(generation, _ControllerTrackDriver(ready));
    final ratio = _safeAspectRatio(value);
    _setSurface(VideoSurfaceState(isReady: true, aspectRatio: ratio));
    _emitState(PlayerPlaybackStatus.paused, _durationMs);
    if (!_positionController.isClosed) {
      _positionController.add(_positionMs);
    }
    _emitBufferedPosition(
      resolveVideoBufferedPositionMs(
        value.buffered,
        positionMs: _positionMs,
        durationMs: _durationMs,
        isLive: isLive,
      ),
    );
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
      final initStopwatch = Stopwatch()..start();
      // A load nobody wants anymore must not compete with the next one.
      final abandoned = _preparing = Completer<void>();
      try {
        await Future.any([controller.initialize(), abandoned.future]);
      } finally {
        if (identical(_preparing, abandoned)) _preparing = null;
      }
      if (_disposed || generation != _loadGeneration) {
        DeviceLog.write(
          'video-backend',
          'init dropped live=$isLive '
              'afterMs=${initStopwatch.elapsedMilliseconds}',
        );
        unawaited(_discard(controller, initStopwatch.elapsed));
        return null;
      }
      DeviceLog.write(
        'video-backend',
        'init ok live=$isLive initMs=${initStopwatch.elapsedMilliseconds} '
            'sized=${!controller.value.size.isEmpty}',
      );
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

  /// Far longer than the plugin takes to create a player and listen to it.
  static const Duration _pluginSetUp = Duration(milliseconds: 500);

  /// Disposes a player that was given up [age] after its start.
  ///
  /// Disposed before it listens to its player, the plugin would do so
  /// afterwards and never stop, so a very young one gets the time it needs.
  Future<void> _discard(VideoPlayerController controller, Duration age) async {
    if (age < _pluginSetUp) await Future<void>.delayed(_pluginSetUp - age);
    try {
      await controller.dispose();
    } catch (_) {}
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
    _updateClock(value);

    final ratio = _safeAspectRatio(value);
    if (!_surfaceNotifier.value.isReady ||
        (_surfaceNotifier.value.aspectRatio - ratio).abs() > 0.01) {
      _setSurface(VideoSurfaceState(isReady: true, aspectRatio: ratio));
    }

    if (!_positionController.isClosed) {
      _positionController.add(_clock.positionMs);
    }
    _emitBufferedPosition(
      resolveVideoBufferedPositionMs(
        value.buffered,
        positionMs: nextPositionMs,
        durationMs: nextDurationMs,
        isLive: _isLive,
      ),
    );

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
      if (nextStatus != _lastEmittedStatus) {
        DeviceLog.write(
          'video-backend',
          'status=${nextStatus.name} live=$_isLive '
              'playing=${value.isPlaying} buffering=${value.isBuffering}',
        );
      }
      _emitState(nextStatus, nextDurationMs);
    }
    if (nextStatus == PlayerPlaybackStatus.playing) _scheduleStartStats();
  }

  static const Duration _startStatsDelay = Duration(seconds: 2);
  static const List<String> _startStatsKeys = [
    'startupMs',
    'requests',
    'transferMs',
    'segmentMs',
    'bytes',
    'stalls',
    'indicatedBps',
    'observedBps',
  ];

  /// Logs once per live load how iOS spent the start (#296). The access log
  /// is not filled in right away, hence the delay.
  void _scheduleStartStats() {
    if (!_isLive || _measuredGeneration == _loadGeneration) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    final generation = _measuredGeneration = _loadGeneration;
    _startStatsTimer?.cancel();
    _startStatsTimer = Timer(_startStatsDelay, () async {
      if (_disposed || generation != _loadGeneration) return;
      try {
        final stats = await _iosBackgroundChannel
            .invokeMapMethod<String, Object?>('startStats');
        if (_disposed || generation != _loadGeneration || stats == null) return;
        // Known numbers only, so nothing about the stream can slip through.
        final parts = [
          for (final key in _startStatsKeys)
            if (stats[key] case final num value
                when value.isFinite && value >= 0)
              '$key=${value.round()}',
        ];
        if (parts.isEmpty) return;
        DeviceLog.write('video-backend', 'start stats ${parts.join(' ')}');
      } catch (_) {
        // A diagnostic only: playback does not depend on it.
      }
    });
  }

  /// Exposes [_onControllerTick] to unit tests so status-transition logging
  /// can be verified without platform channels.
  @visibleForTesting
  void handleControllerValueForTest(
    VideoPlayerValue value, {
    bool isLive = false,
  }) {
    _isLive = isLive;
    _onControllerTick(value);
  }

  void _updateClock(VideoPlayerValue value) {
    _clock.update(
      positionMs: value.position.inMilliseconds,
      advancing: value.isPlaying && !value.isBuffering && !value.hasError,
      speed: _isLive ? 1.0 : value.playbackSpeed,
      durationMs: _isLive ? 0 : value.duration.inMilliseconds,
    );
  }

  double _safeAspectRatio(VideoPlayerValue value) {
    final ratio = value.aspectRatio;
    if (ratio.isFinite && ratio > 0.1 && ratio < 10.0) {
      return ratio;
    }
    return 16 / 9;
  }

  @override
  Future<void> setReducedQuality(bool reduced) async {
    if (_disposed) return;
    _quality.setReducedQuality(reduced);
  }

  @override
  Future<void> setPreferredMaxHeight(
    int? maxHeight, {
    bool applyNow = true,
  }) async {
    if (_disposed) return;
    _quality.setPreferredMaxHeight(maxHeight, applyNow: applyNow);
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
    final request = ++_resumeRequest;
    final intent = _playbackIntent;
    final c = _controller;
    bool isCurrent() =>
        !_disposed &&
        request == _resumeRequest &&
        intent == _playbackIntent &&
        c != null &&
        identical(_controller, c) &&
        c.value.isInitialized &&
        !c.value.hasError &&
        !_completedEmitted;
    if (c == null || !isCurrent()) return;

    // Activating the session and calling play() again can break the sound of a
    // player that never stopped. ExoPlayer takes a repeated play() as a no-op.
    if (!handlesAudioFocus) {
      final advancing = await _isAdvancing(c, isCurrent);
      if (!isCurrent()) return;
      DeviceLog.write(
        'video-backend',
        'foreground resume advancing=$advancing live=$_isLive',
      );
      if (advancing) return;
    }

    await _prepareIosBackgroundPlayback();
    if (!isCurrent()) return;
    await _activateAudioSession();
    if (!isCurrent()) return;
    await c.play();
  }

  static const int _advanceProbeCount = 5;
  static const Duration _advanceProbeInterval = Duration(milliseconds: 200);

  /// Whether the position of [c] really moves. The OS can stop a video without
  /// reporting it, so `isPlaying` alone does not tell.
  ///
  /// Samples are compared with the one before, as a live stream may jump back
  /// once. A failed read is skipped and does not count as a stop.
  Future<bool> _isAdvancing(
    VideoPlayerController c,
    bool Function() isCurrent,
  ) async {
    if (!c.value.isPlaying) return false;
    var previous = await _readPosition(c);
    for (var i = 0; i < _advanceProbeCount; i++) {
      await Future<void>.delayed(_advanceProbeInterval);
      if (!isCurrent() || !c.value.isPlaying) return false;
      final position = await _readPosition(c);
      if (position == null) continue;
      if (previous != null && position > previous) return true;
      previous = position;
    }
    return false;
  }

  /// Asks the OS player, not the value cached by the plugin.
  Future<Duration?> _readPosition(VideoPlayerController c) async {
    try {
      return await c.position;
    } catch (_) {
      return null;
    }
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
    final seekStopwatch = Stopwatch()..start();
    await c.seekTo(Duration(milliseconds: safe));
    DeviceLog.write(
      'video-backend',
      'seek target=$safe seekMs=${seekStopwatch.elapsedMilliseconds}',
    );
    if (identical(_controller, c)) {
      _updateClock(c.value);
      _emitBufferedPosition(
        resolveVideoBufferedPositionMs(
          c.value.buffered,
          positionMs: safe,
          durationMs: _durationMs,
          isLive: _isLive,
        ),
      );
    }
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
    _quality.onSourceClearing();
    _completedEmitted = false;
    _positionMs = 0;
    _durationMs = 0;
    _emitBufferedPosition(0);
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
    _startStatsTimer?.cancel();
    _startStatsTimer = null;
    _preparing?.complete();
    _preparing = null;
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

  void _emitBufferedPosition(int nextMs) {
    final safe = nextMs < 0 ? 0 : nextMs;
    if (safe == _bufferedPositionMs) return;
    _bufferedPositionMs = safe;
    if (!_bufferedPositionController.isClosed) {
      _bufferedPositionController.add(safe);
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
    _quality.onSourceClearing();
    await _disposeActiveController();
    _surfaceNotifier.dispose();
    await _stateController.close();
    await _positionController.close();
    await _bufferedPositionController.close();
    await _completedController.close();
  }
}
