import '../../ytm/domain/ytm_models.dart';

/// 公式履歴へまだ反映されていないとみなす直近の再生の幅。
const Duration recentHistoryPendingWindow = Duration(minutes: 15);

/// 「最近再生した曲」に表示する最大件数。
const int maxMergedRecentTracks = 50;

/// 端末内の再生履歴と YouTube Music の公式履歴をまとめる。
///
/// - [remote] が null（未ログイン・未取得・取得不可）なら端末内の履歴だけ。
/// - 起点は「公式履歴に含まれる端末内の曲のうち、端末内の再生時刻が
///   一番新しいもの」。それより後にこの端末で再生した曲は未反映分として
///   先頭に重ねる（他の端末で同じ曲を後から再生していても順序が崩れない）。
/// - 直近 [pendingWindow] 以内の端末内の再生も、公式で古い位置にあっても
///   先頭に重ねる（公式への反映遅れの吸収）。
/// - 先頭に重ねる曲は再生時刻の新しい順。重複は先に出た方を残す。
List<YtmTrack> mergeRecentTracks({
  required List<YtmTrack> local,
  required Map<String, int> playedAtMs,
  required List<YtmTrack>? remote,
  required int nowMs,
  Duration pendingWindow = recentHistoryPendingWindow,
  int limit = maxMergedRecentTracks,
}) {
  if (remote == null) {
    return local.take(limit).toList(growable: false);
  }
  final remoteIds = {for (final t in remote) t.videoId};
  int? anchorMs;
  for (final t in local) {
    if (!remoteIds.contains(t.videoId)) continue;
    final at = playedAtMs[t.videoId] ?? 0;
    if (anchorMs == null || at > anchorMs) anchorMs = at;
  }
  final windowStart = nowMs - pendingWindow.inMilliseconds;
  final pending = <({YtmTrack track, int at, int order})>[];
  for (var i = 0; i < local.length; i++) {
    final track = local[i];
    final at = playedAtMs[track.videoId] ?? 0;
    final afterAnchor = anchorMs != null && at > anchorMs;
    final recent = at > 0 && at >= windowStart;
    if (afterAnchor || recent) {
      pending.add((track: track, at: at, order: i));
    }
  }
  pending.sort((a, b) {
    final byTime = b.at.compareTo(a.at);
    return byTime != 0 ? byTime : a.order.compareTo(b.order);
  });

  final seen = <String>{};
  final merged = <YtmTrack>[];
  for (final track in [for (final p in pending) p.track, ...remote]) {
    if (!seen.add(track.videoId)) continue;
    merged.add(track);
    if (merged.length >= limit) break;
  }
  return List.unmodifiable(merged);
}
