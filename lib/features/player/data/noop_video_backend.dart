import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../domain/player_models.dart';
import 'video_backend.dart';

/// Safe no-op [VideoPlaybackBackend] for unsupported platforms (desktop / web).
class NoopVideoBackend implements VideoPlaybackBackend {
  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _surfaceNotifier = ValueNotifier<VideoSurfaceState>(
    const VideoSurfaceState(),
  );
  bool _disposed = false;

  @override
  bool get isSupported => false;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Stream<int> get positionMsStream => _positionController.stream;

  @override
  Stream<int> get bufferedPositionMsStream => const Stream.empty();

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  ValueListenable<VideoSurfaceState> get surfaceListenable => _surfaceNotifier;

  @override
  int get currentPositionMs => 0;

  @override
  int get currentBufferedPositionMs => 0;

  @override
  Future<void> setVideoSource({
    required String url,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
  }) async {
    throw UnsupportedError('Video playback is not supported on this platform.');
  }

  @override
  bool get handlesAudioFocus => false;

  @override
  Future<void> setReducedQuality(bool reduced) async {}

  @override
  Future<void> setPreferredMaxHeight(
    int? maxHeight, {
    bool applyNow = true,
  }) async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> resumeAfterForeground() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(int positionMs) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  int get loadId => 0;

  @override
  Future<void> stop() async {}

  @override
  Widget buildSurface({Key? key, BoxFit fit = BoxFit.contain}) =>
      SizedBox.shrink(key: key);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _surfaceNotifier.dispose();
    await _stateController.close();
    await _positionController.close();
    await _completedController.close();
  }
}
