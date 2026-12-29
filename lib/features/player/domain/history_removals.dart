import '../../ytm/domain/ytm_models.dart';
import 'recent_history_merge.dart';

/// One song the user removed from the history.
class HistoryRemoval {
  const HistoryRemoval({
    required this.videoId,
    required this.scope,
    this.completedAtMs,
    this.lateEntryUntilMs = 0,
  });

  final String videoId;

  /// Account the removal belongs to. It never applies to another one.
  final String scope;

  /// When the account history accepted the removal. Null while it is running.
  final int? completedAtMs;

  /// Until then an entry that shows up is the play that was just removed,
  /// reaching the account history late. 0 when it was not played recently.
  final int lateEntryUntilMs;
}

/// Songs removed from the history that a fetched account history may still
/// contain.
///
/// The account history keeps answering with a removed entry for some seconds
/// (4 to 11 when measured), and a play from just before the removal can be
/// added to it only afterwards.
class HistoryRemovals {
  /// How long a removed entry may still be answered.
  static const Duration settleTime = Duration(minutes: 1);

  final Map<(String, String), HistoryRemoval> _entries = {};

  /// Starts a removal. [playedAtMs] is the last play on this device.
  HistoryRemoval begin({
    required String scope,
    required String videoId,
    required int nowMs,
    int? playedAtMs,
  }) {
    final lateUntil = playedAtMs == null
        ? 0
        : playedAtMs + recentHistoryPendingWindow.inMilliseconds;
    return _entries[(scope, videoId)] = HistoryRemoval(
      videoId: videoId,
      scope: scope,
      lateEntryUntilMs: lateUntil > nowMs ? lateUntil : 0,
    );
  }

  /// Whether [removal] was neither undone by a new play nor started again.
  bool isCurrent(HistoryRemoval removal) =>
      identical(_entries[(removal.scope, removal.videoId)], removal);

  void complete(HistoryRemoval removal, int nowMs) {
    if (!isCurrent(removal)) return;
    _entries[(removal.scope, removal.videoId)] = HistoryRemoval(
      videoId: removal.videoId,
      scope: removal.scope,
      completedAtMs: nowMs,
      lateEntryUntilMs: removal.lateEntryUntilMs,
    );
  }

  void drop(HistoryRemoval removal) {
    if (isCurrent(removal)) _entries.remove((removal.scope, removal.videoId));
  }

  /// A new play on this device puts the song back into the history.
  bool dropVideo(String videoId) {
    final before = _entries.length;
    _entries.removeWhere((key, _) => key.$2 == videoId);
    return _entries.length != before;
  }

  void prune(int nowMs) {
    _entries.removeWhere(
      (_, r) =>
          r.completedAtMs != null &&
          nowMs >= r.completedAtMs! + settleTime.inMilliseconds &&
          nowMs >= r.lateEntryUntilMs,
    );
  }

  /// Splits an account history whose fetch began at [startedAtMs] into the
  /// songs to show and the late entries that have to be removed once more.
  ({List<YtmTrack> shown, List<String> late}) apply({
    required String scope,
    required List<YtmTrack> fetched,
    required int startedAtMs,
  }) {
    final shown = <YtmTrack>[];
    final late = <String>[];
    for (final track in fetched) {
      final removal = _entries[(scope, track.videoId)];
      if (removal == null) {
        shown.add(track);
        continue;
      }
      final completedAt = removal.completedAtMs;
      if (completedAt == null || startedAtMs < completedAt) continue;
      if (startedAtMs < removal.lateEntryUntilMs) {
        late.add(track.videoId);
        continue;
      }
      if (startedAtMs < completedAt + settleTime.inMilliseconds) continue;
      shown.add(track);
    }
    return (shown: shown, late: late);
  }

  List<Map<String, Object>> toJson() => [
    for (final r in _entries.values)
      if (r.completedAtMs != null)
        {
          'videoId': r.videoId,
          'scope': r.scope,
          'completedAt': r.completedAtMs!,
          'lateUntil': r.lateEntryUntilMs,
        },
  ];

  /// Adds saved removals. Ones made since the app started win.
  void restore(Object? json) {
    if (json is! List) return;
    for (final raw in json) {
      if (raw is! Map) continue;
      final videoId = raw['videoId'];
      final scope = raw['scope'];
      final completedAt = raw['completedAt'];
      final lateUntil = raw['lateUntil'];
      if (videoId is! String || scope is! String || completedAt is! int) {
        continue;
      }
      _entries.putIfAbsent(
        (scope, videoId),
        () => HistoryRemoval(
          videoId: videoId,
          scope: scope,
          completedAtMs: completedAt,
          lateEntryUntilMs: lateUntil is int ? lateUntil : 0,
        ),
      );
    }
  }
}

/// Puts [track] back into [current], behind the nearest song that preceded it
/// in [before]. Other changes made to [current] since then are kept.
List<YtmTrack> reinsertTrack({
  required List<YtmTrack> current,
  required List<YtmTrack> before,
  required YtmTrack track,
}) {
  if (current.any((t) => t.videoId == track.videoId)) return current;
  final preceding = {
    for (final t in before.takeWhile((t) => t.videoId != track.videoId))
      t.videoId,
  };
  final at = current.lastIndexWhere((t) => preceding.contains(t.videoId)) + 1;
  return List.unmodifiable([...current]..insert(at, track));
}
