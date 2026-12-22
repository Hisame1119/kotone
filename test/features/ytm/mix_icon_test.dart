import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/mix_icon.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_menu_sheet.dart';

void main() {
  testWidgets('MixIcon は IconTheme の色と大きさに従う', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: IconTheme(
            data: IconThemeData(color: Color(0xFF112233), size: 30),
            child: MixIcon(),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(MixIcon)), const Size(30, 30));
    final paint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(MixIcon),
        matching: find.byType(CustomPaint),
      ),
    );
    expect((paint.painter! as MixIconPainter).color, const Color(0xFF112233));
  });

  testWidgets('明示した size と color が IconTheme より優先される', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: IconTheme(
            data: IconThemeData(color: Color(0xFF112233), size: 30),
            child: MixIcon(size: 22, color: Color(0xFFFF0000)),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(MixIcon)), const Size(22, 22));
    final paint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(MixIcon),
        matching: find.byType(CustomPaint),
      ),
    );
    expect((paint.painter! as MixIconPainter).color, const Color(0xFFFF0000));
  });

  testWidgets('ytmMenuActionIcon は iconWidget を優先し色と大きさを渡す', (tester) async {
    const withWidget = YtmMenuSheetAction<void>(
      icon: Icons.radio_rounded,
      iconWidget: MixIcon(),
      label: 'mix',
    );
    const plain = YtmMenuSheetAction<void>(
      icon: Icons.shuffle_rounded,
      label: 'shuffle',
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ytmMenuActionIcon(
              withWidget,
              color: const Color(0xFF00FF00),
              size: 26,
            ),
            ytmMenuActionIcon(plain, size: 26),
          ],
        ),
      ),
    );
    expect(find.byIcon(Icons.radio_rounded), findsNothing);
    expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
    expect(tester.getSize(find.byType(MixIcon)), const Size(26, 26));
    final paint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(MixIcon),
        matching: find.byType(CustomPaint),
      ),
    );
    expect((paint.painter! as MixIconPainter).color, const Color(0xFF00FF00));
  });
}
