/// Decides whether playback resumes when a system audio interruption
/// (phone call, Siri, ...) ends.
///
/// iOS always reports the beginning of an interruption without a type, and may
/// stop the video player just before that report arrives. A stop that nobody
/// asked for therefore still counts as playing for [_osStopGrace].
class AudioInterruptionTracker {
  AudioInterruptionTracker({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const Duration _osStopGrace = Duration(seconds: 1);

  final DateTime Function() _clock;
  bool _active = false;
  bool _resume = false;
  bool _externalPlaying = false;
  bool _stopRequested = false;
  DateTime? _unrequestedStopAt;

  bool get isActive => _active;

  /// Records the playing / paused state of external (video) playback.
  void updateExternal({required bool playing}) {
    if (playing) {
      _stopRequested = false;
      _unrequestedStopAt = null;
    } else if (_externalPlaying && !_stopRequested) {
      _unrequestedStopAt = _clock();
    }
    _externalPlaying = playing;
  }

  bool get wasExternalPlaying {
    final stoppedAt = _unrequestedStopAt;
    return _externalPlaying ||
        (stoppedAt != null && _clock().difference(stoppedAt) <= _osStopGrace);
  }

  void begin({required bool wasPlaying}) {
    // A repeated begin must not forget that playback was running at first.
    _resume = wasPlaying || (_active && _resume);
    _active = true;
  }

  /// Returns whether playback should resume. [mayResume] is the system's hint.
  bool end({required bool mayResume}) {
    final resume = _resume && mayResume;
    _active = false;
    _resume = false;
    return resume;
  }

  /// An explicit play, pause or track change outranks the pending resume.
  void cancelResume() {
    _resume = false;
    _stopRequested = true;
    _unrequestedStopAt = null;
  }

  void reset() {
    _active = false;
    _resume = false;
    _externalPlaying = false;
    _stopRequested = false;
    _unrequestedStopAt = null;
  }
}
