import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// Pure-Dart QR code widget rendered with [CustomPainter] on a high-contrast
/// white quiet-zone plate for reliable scanning from TV distance.
class TvQrCode extends StatelessWidget {
  const TvQrCode({super.key, required this.data, this.size = 220});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final qrImage = QrImage(qrCode);
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: CustomPaint(
        painter: _TvQrPainter(qrImage),
        size: Size.square(size - 28),
      ),
    );
  }
}

class _TvQrPainter extends CustomPainter {
  const _TvQrPainter(this.qrImage);

  final QrImage qrImage;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final moduleSize = size.shortestSide / count;
    final paint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;
    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (!qrImage.isDark(y, x)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            x * moduleSize,
            y * moduleSize,
            moduleSize + 0.25,
            moduleSize + 0.25,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TvQrPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage;
}
