import 'package:material_ui/material_ui.dart';

/// タップ領域の最小寸法（pt）。Apple HIG の 44×44pt に合わせる。
///
/// 見た目（アイコン・円・ピル）の大きさはこの値とは別に呼び出し側が決め、
/// タップ領域だけをこの値以上にする。40 や 34 の固定値を直接書かず、
/// この定数か [MinTapTarget] を使うこと。
const double kMinTapTarget = 44.0;

/// [IconButton] のタップ領域を [kMinTapTarget] 四方に固定する制約。
const BoxConstraints kMinTapTargetConstraints = BoxConstraints.tightFor(
  width: kMinTapTarget,
  height: kMinTapTarget,
);

/// 見た目は [child] の大きさのまま、タップ領域を最小 [kMinTapTarget] へ
/// 広げる包み部品。
///
/// タップは包んだ領域全体で受け、[child] は中央に置く。読み上げは
/// [semanticLabel] を指定したときだけボタンとして出す（[child] 側に
/// 読み上げがある場合は指定しない）。
class MinTapTarget extends StatelessWidget {
  const MinTapTarget({
    super.key,
    required this.child,
    required this.onTap,
    this.semanticLabel,
    this.selected,
    this.minWidth = kMinTapTarget,
    this.minHeight = kMinTapTarget,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final bool? selected;
  final double minWidth;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    Widget result = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth, minHeight: minHeight),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      ),
    );
    final label = semanticLabel;
    if (label != null) {
      result = Semantics(
        button: true,
        enabled: onTap != null,
        selected: selected,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: result,
      );
    }
    return result;
  }
}
