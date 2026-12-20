import 'package:flutter_riverpod/flutter_riverpod.dart';

/// メタデータ補完（旧記録の durationMs 補完）で優先する曲 ID の受け渡し。
///
/// 最近再生（プレイヤー側）とピン止め（ピン側）がそれぞれ公開し、
/// ダウンロード側は読むだけにする。依存方向を一方向に保ち、循環を作らない。
class DurationBackfillPriorityNotifier
    extends Notifier<({List<String> recentIds, List<String> pinIds})> {
  @override
  ({List<String> recentIds, List<String> pinIds}) build() =>
      (recentIds: const [], pinIds: const []);

  void setRecentIds(List<String> ids) {
    if (_sameIds(state.recentIds, ids)) return;
    state = (recentIds: List.unmodifiable(ids), pinIds: state.pinIds);
  }

  void setPinIds(List<String> ids) {
    if (_sameIds(state.pinIds, ids)) return;
    state = (recentIds: state.recentIds, pinIds: List.unmodifiable(ids));
  }

  /// 優先順の曲 ID（最近再生の順、次にピンの順。重複は先に出た方）。
  List<String> get priorityIds {
    final seen = <String>{};
    return [
      for (final id in [...state.recentIds, ...state.pinIds])
        if (id.isNotEmpty && seen.add(id)) id,
    ];
  }

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

final durationBackfillPriorityProvider =
    NotifierProvider<
      DurationBackfillPriorityNotifier,
      ({List<String> recentIds, List<String> pinIds})
    >(DurationBackfillPriorityNotifier.new);

/// ダウンロード記録が変わったことの通知（補完・保存・削除・読み込み完了）。
///
/// 最近再生とピン止めの尺の掃除を再適用する契機に使う。ダウンロード
/// コントローラ自体を購読せずに済むよう、小さな番号だけを公開する。
class DownloadedRecordsRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final downloadedRecordsRevisionProvider =
    NotifierProvider<DownloadedRecordsRevisionNotifier, int>(
      DownloadedRecordsRevisionNotifier.new,
    );
