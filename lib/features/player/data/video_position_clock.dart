/// Fills in the playback position between the coarse updates of the video
/// player, which reports it every 100 ms only.
class VideoPositionClock {
  VideoPositionClock({int Function()? nowMs}) : _nowMs = nowMs ?? _monotonicMs;

  static final Stopwatch _stopwatch = Stopwatch()..start();
  static int _monotonicMs() => _stopwatch.elapsedMilliseconds;

  /// Longest time filled in without a new report, so that a stream that stops
  /// silently does not keep counting.
  static const int maxAheadMs = 300;

  /// Reports this much behind the filled-in position are normal jitter. The
  /// position waits for them instead of stepping back.
  static const int jitterMs = 150;

  final int Function() _nowMs;
  int _basePositionMs = 0;
  int _baseAtMs = 0;
  int _reportedMs = -1;
  bool _advancing = false;
  double _speed = 1.0;
  int _durationMs = 0;
  int _floorMs = 0;

  void update({
    required int positionMs,
    required bool advancing,
    required double speed,
    required int durationMs,
  }) {
    final safeSpeed = speed.isFinite && speed > 0 ? speed : 1.0;
    // Other changes (buffering, volume) repeat the last reported position.
    // Counting restarts from it only when it is a new report.
    if (positionMs == _reportedMs &&
        advancing == _advancing &&
        safeSpeed == _speed) {
      _durationMs = durationMs;
      return;
    }
    final shown = this.positionMs;
    final continues = advancing && _advancing;
    _floorMs = continues && shown > positionMs && shown - positionMs <= jitterMs
        ? shown
        : 0;
    _reportedMs = positionMs;
    _basePositionMs = positionMs;
    _baseAtMs = _nowMs();
    _advancing = advancing;
    _speed = safeSpeed;
    _durationMs = durationMs;
  }

  int get positionMs {
    var result = _basePositionMs;
    if (_advancing) {
      final elapsed = (_nowMs() - _baseAtMs).clamp(0, maxAheadMs);
      result += (elapsed * _speed).round();
    }
    if (result < _floorMs) result = _floorMs;
    if (_durationMs > 0 && result > _durationMs) result = _durationMs;
    return result;
  }
}
