import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../domain/player_models.dart';
import 'video_backend_factory_stub.dart'
    if (dart.library.js_interop) 'video_backend_factory_web.dart'
    if (dart.library.io) 'video_backend_factory_io.dart';

/// Snapshot of the video surface readiness and geometry.
@immutable
class VideoSurfaceState {
  const VideoSurfaceState({
    this.isReady = false,
    this.aspectRatio = 16 / 9,
    this.hasError = false,
  });

  final bool isReady;
  final double aspectRatio;
  final bool hasError;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VideoSurfaceState &&
          isReady == other.isReady &&
          aspectRatio == other.aspectRatio &&
          hasError == other.hasError;

  @override
  int get hashCode => Object.hash(isReady, aspectRatio, hasError);
}

/// Platform-agnostic video playback backend interface.
abstract class VideoPlaybackBackend {
  /// Whether this platform backend can play video streams.
  bool get isSupported;

  Stream<AudioBackendState> get stateStream;

  Stream<int> get positionMsStream;

  /// Stream of buffered playback positions in milliseconds.
  Stream<int> get bufferedPositionMsStream;

  Stream<void> get completedStream;

  ValueListenable<VideoSurfaceState> get surfaceListenable;

  int get currentPositionMs;

  /// Latest buffered playback position in milliseconds (0 when unavailable).
  int get currentBufferedPositionMs;

  Future<void> setVideoSource({
    required String url,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
  });

  /// Changes with every [setVideoSource] and [stop], right when it is called.
  /// Whoever awaits a load sees by it whether the player still is about that
  /// load. A late [stop] would otherwise cancel the load of someone else.
  int get loadId;

  /// Whether the player pauses, ducks and resumes for other apps by itself
  /// (Android). A pause it makes in the background then means another app took
  /// over the sound, so the app must not take it back on return.
  bool get handlesAudioFocus;

  /// Prefers a lower resolution while nobody looks at the full-size video.
  /// Kept across [setVideoSource]. Ignored where changing the quality would
  /// interrupt playback (Android) or only one quality exists.
  Future<void> setReducedQuality(bool reduced);

  /// Sets the user's preferred maximum vertical resolution (`null` for auto).
  /// Kept across [setVideoSource]. Pass [applyNow] as `false` when updating
  /// before an immediate [setVideoSource] call so the previous controller is
  /// not touched.
  Future<void> setPreferredMaxHeight(int? maxHeight, {bool applyNow = true});

  Future<void> play();

  /// Resumes a video the OS stopped (even silently) while backgrounded,
  /// without seeking or reloading. A video that is still advancing is left
  /// untouched, so returning to the foreground never breaks the sound.
  Future<void> resumeAfterForeground();

  Future<void> pause();

  Future<void> seek(int positionMs);

  Future<void> setVolume(double volume);

  Future<void> setSpeed(double speed);

  Future<void> stop();

  Future<void> dispose();

  /// Builds the live video texture widget when ready.
  Widget buildSurface({Key? key, BoxFit fit = BoxFit.contain});
}

/// Creates the platform-appropriate [VideoPlaybackBackend].
VideoPlaybackBackend createVideoBackend() => createPlatformVideoBackend();
