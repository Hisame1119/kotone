import '../../ytm/data/ytm_playback_stream_api.dart';

/// Decides how long playback keeps re-acquiring a stream after a failure.
///
/// One instance covers one incident. The budget starts at the first failure,
/// and no attempt starts after it has run out. Times come from a monotonic
/// clock.
class StreamRetryPolicy {
  static const Duration budget = Duration(seconds: 30);

  /// Playback this long after a recovery ends the incident.
  static const Duration stablePlayback = Duration(seconds: 5);

  static const List<Duration> _delays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 3),
    Duration(seconds: 5),
  ];

  /// One "unavailable" answer can still be a temporary restriction.
  static const int _unavailableLimit = 2;

  Duration? _firstFailureAt;
  int _failures = 0;
  int _unavailableInARow = 0;

  int get failures => _failures;

  Duration elapsed(Duration now) => now - (_firstFailureAt ?? now);

  /// Records a failure at [now]. Returns the wait before the next attempt, or
  /// null to give up.
  Duration? onFailure(YtmStreamFailure kind, Duration now) {
    final start = _firstFailureAt ??= now;
    _failures++;
    _unavailableInARow = kind == YtmStreamFailure.unavailable
        ? _unavailableInARow + 1
        : 0;
    if (kind == YtmStreamFailure.rateLimited ||
        _unavailableInARow >= _unavailableLimit) {
      return null;
    }
    final delay = _delays[(_failures - 1).clamp(0, _delays.length - 1)];
    return now + delay - start < budget ? delay : null;
  }
}
