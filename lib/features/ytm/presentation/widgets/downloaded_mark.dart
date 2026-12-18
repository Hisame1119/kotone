import 'package:material_ui/material_ui.dart';

import '../../../downloads/domain/download_models.dart';

/// ダウンロード済みのまとまりの印の種類。
enum DownloadedMarkKind {
  /// スマートダウンロード（きらめき）。
  smart,

  /// 手動ダウンロード（チェック）。
  manual,

  /// 対象の記録は無いが、他のまとまり経由で全曲そろっている。
  complete,
}

/// まとまり単位のダウンロード済みの印。スマートはきらめき、手動は
/// チェックで区別する。曲単位の印はこれとは別に共通アイコンのまま。
class DownloadedMark extends StatelessWidget {
  const DownloadedMark({
    super.key,
    required this.kind,
    this.size = 16,
    this.color,
  });

  /// 保存の記録から印の種類を決める（記録が無ければ [DownloadedMarkKind.complete]）。
  factory DownloadedMark.forRecord(
    DownloadedCollectionRecord? record, {
    Key? key,
    double size = 16,
    Color? color,
  }) {
    return DownloadedMark(
      key: key,
      kind: record == null
          ? DownloadedMarkKind.complete
          : record.isSmart
          ? DownloadedMarkKind.smart
          : DownloadedMarkKind.manual,
      size: size,
      color: color,
    );
  }

  final DownloadedMarkKind kind;
  final double size;
  final Color? color;

  static IconData iconFor(DownloadedMarkKind kind) => switch (kind) {
    DownloadedMarkKind.smart => Icons.auto_awesome_outlined,
    DownloadedMarkKind.manual => Icons.check_circle_rounded,
    DownloadedMarkKind.complete => Icons.download_done_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return Icon(iconFor(kind), size: size, color: color);
  }
}
