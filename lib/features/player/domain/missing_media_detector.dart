import 'native_audio_source_kind.dart';

/// Notices that segmented playback ran out of media in the middle of a song
/// (#221, #263).
///
/// When a segment cannot be loaded, iOS stops at the end of the loaded media
/// without reporting an error, while just_audio keeps moving the position by
/// the clock. A position that stays past the buffered end therefore means the
/// media is missing.
class MissingMediaDetector {
  static const int overrunMs = 1000;
  static const Duration holdTime = Duration(seconds: 2);

  /// The last part of a song is left to the regular end detection.
  static const int tailMs = 2000;

  int _generation = -1;
  bool _active = false;
  int _bufferedEndMs = 0;
  Duration? _overrunSince;

  /// Starts watching the source loaded for [generation]. Only segmented
  /// sources are judged; progressive ones are left to `audibleEndMs`.
  void start({
    required int generation,
    required NativeAudioSourceKind kind,
    required bool isLive,
    required int bufferedEndMs,
  }) {
    _generation = generation;
    _active = kind.isSegmented(isLive: isLive);
    _bufferedEndMs = bufferedEndMs;
    _overrunSince = null;
  }

  /// Stops watching (new load, fallback, stop).
  void stop() {
    _active = false;
    _overrunSince = null;
  }

  /// Forgets the running measurement (seek, pause, buffering).
  void resetMeasurement() => _overrunSince = null;

  void onBuffered(int bufferedEndMs) {
    if (bufferedEndMs == _bufferedEndMs) return;
    _bufferedEndMs = bufferedEndMs;
    _overrunSince = null;
  }

  /// Returns where the media ends once it is found missing, otherwise null.
  /// Reports at most once per [start].
  int? onPosition({
    required int generation,
    required int positionMs,
    required int durationMs,
    required bool readyAndPlaying,
    required Duration now,
  }) {
    if (!_active || generation != _generation) return null;
    if (!readyAndPlaying ||
        _bufferedEndMs <= 0 ||
        positionMs < _bufferedEndMs + overrunMs ||
        positionMs >= durationMs - tailMs) {
      _overrunSince = null;
      return null;
    }
    final since = _overrunSince ??= now;
    if (now - since < holdTime) return null;
    stop();
    return _bufferedEndMs;
  }
}
