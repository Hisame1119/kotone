import '../../ytm/domain/ytm_models.dart';

/// 公式履歴へまだ反映されていないとみなす直近の再生の幅。
const Duration recentHistoryPendingWindow = Duration(minutes: 15);

/// 「最近再生した曲」に表示する最大件数。
const int maxMergedRecentTracks = 50;

/// 端末内の再生履歴と YouTube Music の公式履歴をまとめる。
///
/// - [remote] が null（未ログイン・未取得・取得不可）なら端末内の履歴だけ。
/// - 公式履歴を取り始めた時刻 [remoteFetchedAtMs] より後にこの端末で再生した
///   曲は、取得した履歴にまだ入っていないので先頭に重ねる。
/// - それより前の再生で公式履歴にある曲は、公式の並びに任せる（他の端末で
///   後から再生した曲より上に来ないように）。
/// - それより前の再生で公式履歴に無い曲は、直近 [pendingWindow] 以内なら
///   反映待ちとして先頭に重ね、それより古ければ表示しない（別の ID で
///   公式に載った曲が先頭に居座らないように）。
/// - 先頭に重ねる曲は再生時刻の新しい順。重複は先に出た方を残す。
///
/// With [recordingEnabled] off, plays on this device never reach the official
/// history, so all of [local] (already newest first) goes before it.
List<YtmTrack> mergeRecentTracks({
  required List<YtmTrack> local,
  required Map<String, int> playedAtMs,
  required List<YtmTrack>? remote,
  required int nowMs,
  int? remoteFetchedAtMs,
  bool recordingEnabled = true,
  Duration pendingWindow = recentHistoryPendingWindow,
  int limit = maxMergedRecentTracks,
}) {
  if (remote == null) {
    return local.take(limit).toList(growable: false);
  }
  if (!recordingEnabled) return _joinUnique([...local, ...remote], limit);
  final remoteIds = {for (final t in remote) t.videoId};
  final windowStart = nowMs - pendingWindow.inMilliseconds;
  final pending = <({YtmTrack track, int at, int order})>[];
  for (var i = 0; i < local.length; i++) {
    final track = local[i];
    final at = playedAtMs[track.videoId] ?? 0;
    if (at <= 0) continue;
    final afterFetch = remoteFetchedAtMs != null && at > remoteFetchedAtMs;
    final awaitingReflection =
        !remoteIds.contains(track.videoId) && at >= windowStart;
    if (afterFetch || awaitingReflection) {
      pending.add((track: track, at: at, order: i));
    }
  }
  pending.sort((a, b) {
    final byTime = b.at.compareTo(a.at);
    return byTime != 0 ? byTime : a.order.compareTo(b.order);
  });

  return _joinUnique([for (final p in pending) p.track, ...remote], limit);
}

/// Keeps the first entry of each song, up to [limit].
List<YtmTrack> _joinUnique(List<YtmTrack> tracks, int limit) {
  final seen = <String>{};
  final merged = <YtmTrack>[];
  for (final track in tracks) {
    if (!seen.add(track.videoId)) continue;
    merged.add(track);
    if (merged.length >= limit) break;
  }
  return List.unmodifiable(merged);
}
