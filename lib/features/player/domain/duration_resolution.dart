import '../../ytm/domain/ytm_models.dart';

/// 確定尺の出所。優先順位はストリーム、記録 ms、記録の秒数、入口の秒数の順。
enum DurationSource { stream, recordMs, recordSeconds, entrySeconds, none }

/// 解決済みの確定尺（ms）と出所。
class ResolvedDuration {
  const ResolvedDuration({
    required this.durationMs,
    required this.source,
    this.recordValuesDisagree = false,
  });

  const ResolvedDuration.none()
    : durationMs = 0,
      source = DurationSource.none,
      recordValuesDisagree = false;

  final int durationMs;
  final DurationSource source;

  /// 記録の durationMs と track.durationSeconds が大きく食い違うか。
  final bool recordValuesDisagree;

  bool get hasDuration => durationMs > 0;

  /// 曲へ書き戻す秒数（確定尺が無ければ null）。
  int? get durationSeconds => hasDuration ? (durationMs / 1000).round() : null;

  /// 終了見張りで確定尺を超えた位置を許容する量（ms）。
  /// 秒丸め由来は長め、確定尺が無ければ超過判定自体を行わない。
  int? get overrunToleranceMs => switch (source) {
    DurationSource.stream || DurationSource.recordMs => 700,
    DurationSource.recordSeconds || DurationSource.entrySeconds => 1500,
    DurationSource.none => null,
  };
}

bool _positive(int? value) => value != null && value > 0;

/// 尺の解決を 1 か所へ集約する純粋関数。
///
/// 優先順位はストリーム尺、ダウンロード記録の durationMs、記録の
/// track.durationSeconds、入口曲の durationSeconds の順。入口の秒数は
/// [allowEntryFallback] が true のときだけ使う（記録がある曲では、入口の
/// 汚れた尺を正本化しないため false にする）。どれも無ければ尺なしを返し、
/// 推測で尺を作らない。
ResolvedDuration resolveDuration({
  int? streamDurationMs,
  int? recordDurationMs,
  int? recordDurationSeconds,
  int? entryDurationSeconds,
  bool allowEntryFallback = true,
}) {
  final disagree = _recordValuesDisagree(
    recordDurationMs,
    recordDurationSeconds,
  );
  if (_positive(streamDurationMs)) {
    return ResolvedDuration(
      durationMs: streamDurationMs!,
      source: DurationSource.stream,
      recordValuesDisagree: disagree,
    );
  }
  if (_positive(recordDurationMs)) {
    return ResolvedDuration(
      durationMs: recordDurationMs!,
      source: DurationSource.recordMs,
      recordValuesDisagree: disagree,
    );
  }
  if (_positive(recordDurationSeconds)) {
    return ResolvedDuration(
      durationMs: recordDurationSeconds! * 1000,
      source: DurationSource.recordSeconds,
      recordValuesDisagree: disagree,
    );
  }
  if (allowEntryFallback && _positive(entryDurationSeconds)) {
    return ResolvedDuration(
      durationMs: entryDurationSeconds! * 1000,
      source: DurationSource.entrySeconds,
      recordValuesDisagree: disagree,
    );
  }
  return ResolvedDuration(
    durationMs: 0,
    source: DurationSource.none,
    recordValuesDisagree: disagree,
  );
}

bool _recordValuesDisagree(int? recordDurationMs, int? recordDurationSeconds) {
  if (!_positive(recordDurationMs) || !_positive(recordDurationSeconds)) {
    return false;
  }
  final recordSecondsMs = recordDurationSeconds! * 1000;
  final diffMs = (recordDurationMs! - recordSecondsMs).abs();
  final ratio = recordDurationMs / recordSecondsMs;
  return diffMs > 5000 && (ratio < 0.85 || ratio > 1.15);
}

/// 確定尺を曲へ反映する。尺なしの場合は秒数を消す（入口の尺を残さない）。
YtmTrack applyResolvedDuration(YtmTrack track, ResolvedDuration resolved) {
  final seconds = resolved.durationSeconds;
  if (seconds == null) {
    return track.durationSeconds == null
        ? track
        : track.copyWith(clearDurationSeconds: true);
  }
  return track.durationSeconds == seconds
      ? track
      : track.copyWith(durationSeconds: seconds);
}

/// ダウンロード記録と照合できる曲だけ、尺を記録側の確定尺へ上書きする。
/// 記録に尺が無い曲と記録自体が無い曲はそのまま残す（正しい尺を落とさない）。
List<YtmTrack> applyRecordDurations(
  List<YtmTrack> tracks,
  Map<String, ResolvedDuration> recordDurationsById,
) {
  var changed = false;
  final next = <YtmTrack>[];
  for (final track in tracks) {
    final resolved = recordDurationsById[track.videoId];
    if (resolved == null || !resolved.hasDuration) {
      next.add(track);
      continue;
    }
    final updated = applyResolvedDuration(track, resolved);
    if (!identical(updated, track)) changed = true;
    next.add(updated);
  }
  return changed ? next : tracks;
}

/// 2 つの曲一覧が同じ内容か（掃除で変わったかの判定用）。
bool trackListsEqual(List<YtmTrack> a, List<YtmTrack> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
