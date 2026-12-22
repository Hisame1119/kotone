import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// ミックス（ラジオ）再生のアイコン。中央に再生の三角、左右に電波の
/// 波紋を2本ずつ描く。標準アイコンに同じ形が無いため自前で描画する。
///
/// [Icon] と同じく、[color] と [size] を省略すると [IconTheme] に従う。
class MixIcon extends StatelessWidget {
  const MixIcon({super.key, this.color, this.size});

  final Color? color;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final iconSize = size ?? theme.size ?? 24;
    var iconColor = color ?? theme.color ?? const Color(0xFF000000);
    final opacity = theme.opacity;
    if (color == null && opacity != null && opacity != 1) {
      iconColor = iconColor.withValues(alpha: iconColor.a * opacity);
    }
    return SizedBox.square(
      dimension: iconSize,
      child: CustomPaint(painter: MixIconPainter(color: iconColor)),
    );
  }
}

/// [MixIcon] の描画本体。24×24 の座標で描き、実寸へ拡大する。
class MixIconPainter extends CustomPainter {
  const MixIconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / 24;
    canvas.save();
    canvas.translate(
      (size.width - 24 * scale) / 2,
      (size.height - 24 * scale) / 2,
    );
    canvas.scale(scale);

    // 中央の再生三角（角を少し丸める）。
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final triangle = Path()
      ..moveTo(9.7, 8.6)
      ..lineTo(14.7, 12)
      ..lineTo(9.7, 15.4)
      ..close();
    canvas.drawPath(triangle, fill);
    canvas.drawPath(
      triangle,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round,
    );

    // 左右の波紋（内側と外側の2本）。中心は三角の見た目の重心に合わせる。
    const center = Offset(12, 12);
    const sweep = math.pi * 0.5;
    for (final radius in const [6.2, 9.6]) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      // 右側（0 度を中心に ±45 度）と左側（180 度を中心に ±45 度）。
      canvas.drawArc(rect, -sweep / 2, sweep, false, stroke);
      canvas.drawArc(rect, math.pi - sweep / 2, sweep, false, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MixIconPainter oldDelegate) => oldDelegate.color != color;
}
