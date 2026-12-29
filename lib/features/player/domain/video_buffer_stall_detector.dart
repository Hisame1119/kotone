import 'player_models.dart';

/// What a video was doing when it was found stuck.
typedef VideoBufferStall = ({int positionMs, int bufferedMs, int stallMs});

/// Notices that a video stopped at the end of its buffer (#397).
///
/// When the next segment cannot be loaded, iOS stops there without an error: it
/// keeps buffering, keeps "playing" at the same position, or pauses by itself.
/// Asked regularly while playback is wanted, this tells a stop from a wait.
class VideoBufferStallDetector {
  /// The last part of a video is left to the regular end detection.
  static const int tailMs = 3000;

  /// Closer than this to the end of the buffer counts as having reached it.
  static const int bufferToleranceMs = 2000;

  /// The position moves less than this only when it stands still. The clock
  /// between two real positions fills in up to 300 ms, once.
  static const int positionAdvanceMs = 250;
  static const int bufferAdvanceMs = 500;

  /// Buffering is normal on a slow network, so it gets more time.
  static const Duration bufferingHold = Duration(seconds: 8);
  static const Duration frozenHold = Duration(seconds: 4);

  Duration? _since;
  int _positionMs = 0;
  int _bufferedMs = 0;

  /// Forgets the running measurement (seek, pause, new video).
  void reset() => _since = null;

  /// Returns the stall once it lasted long enough, and starts over.
  VideoBufferStall? check({
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int bufferedMs,
    required int durationMs,
    required Duration now,
  }) {
    final hold = switch (status) {
      PlayerPlaybackStatus.loading => bufferingHold,
      PlayerPlaybackStatus.playing || PlayerPlaybackStatus.paused => frozenHold,
      _ => null,
    };
    final atBufferEnd = bufferedMs > 0
        ? bufferedMs - positionMs <= bufferToleranceMs
        // Outside of everything loaded. At 0 nothing has been loaded yet.
        : positionMs > 0;
    if (hold == null ||
        !atBufferEnd ||
        durationMs <= 0 ||
        positionMs >= durationMs - tailMs) {
      reset();
      return null;
    }
    final since = _since;
    if (since == null ||
        (positionMs - _positionMs).abs() >= positionAdvanceMs ||
        (bufferedMs - _bufferedMs >= bufferAdvanceMs &&
            bufferedMs > positionMs)) {
      _since = now;
      _positionMs = positionMs;
      _bufferedMs = bufferedMs;
      return null;
    }
    final lasted = now - since;
    if (lasted < hold) return null;
    reset();
    return (
      positionMs: positionMs,
      bufferedMs: bufferedMs,
      stallMs: lasted.inMilliseconds,
    );
  }
}
