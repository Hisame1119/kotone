import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/auto_scroll_text.dart';

const _style = TextStyle(fontSize: 20, height: 1.2, letterSpacing: 0);
const _longText = 'とても長いタイトルで表示幅に収まらない曲名のテストです';

Widget _app(Widget child, {bool disableAnimations = false}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 120, child: child),
        ),
      ),
    ),
  );
}

double _offsetX(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find.descendant(
      of: find.byType(AutoScrollText),
      matching: find.byType(Transform),
    ),
  );
  return transform.transform.getTranslation().x;
}

double _textWidth(String text) {
  final painter = TextPainter(
    text: const TextSpan(text: _longText, style: _style),
    maxLines: 1,
    textDirection: TextDirection.ltr,
  )..layout();
  return painter.width;
}

void main() {
  testWidgets('収まるタイトルは静止表示する', (tester) async {
    await tester.pumpWidget(
      _app(const AutoScrollText(text: '短い曲名', style: _style)),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('短い曲名'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AutoScrollText),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    final text = tester.widget<Text>(find.text('短い曲名'));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('超えるタイトルは停止→40px/秒で無限ロールする', (tester) async {
    final period = _textWidth(_longText) + AutoScrollText.gap;
    expect(period, greaterThan(200));

    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style)),
    );
    await tester.pump();
    // 複製が 1 つだけ並ぶ（本文＋間隔＋複製）。
    expect(find.text(_longText), findsNWidgets(2));

    // 先頭で 1.2 秒止まる。
    await tester.pump(const Duration(milliseconds: 1100));
    expect(_offsetX(tester), closeTo(0, 0.5));

    // 40px/秒で流れる（1.2 秒停止のあと 1 秒で約 40px）。
    await tester.pump(const Duration(milliseconds: 1100));
    expect(_offsetX(tester), closeTo(-40, 3));

    // 末尾で止まらず、周期ぶん流れると継ぎ目なく先頭位置に戻る。
    final scrollMs = (period / AutoScrollText.scrollSpeed * 1000).round();
    final elapsedMs = 2200;
    await tester.pump(Duration(milliseconds: 1200 + scrollMs - elapsedMs));
    expect(_offsetX(tester), closeTo(0, 3));

    // そのまま次の周期も流れ続ける（先頭が右から再び入る）。
    await tester.pump(const Duration(milliseconds: 2200));
    expect(_offsetX(tester), closeTo(-40, 3));
  });

  testWidgets('曲が変わったら先頭位置にリセットする', (tester) async {
    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2200));
    expect(_offsetX(tester), lessThan(-30));

    const nextText = '次の曲もとても長いタイトルで表示幅に収まりません';
    await tester.pumpWidget(
      _app(const AutoScrollText(text: nextText, style: _style)),
    );
    await tester.pump();
    expect(_offsetX(tester), closeTo(0, 0.5));
  });

  testWidgets('低電力モードではスクロールせず省略表示にする', (tester) async {
    await tester.pumpWidget(
      _app(
        const AutoScrollText(
          text: _longText,
          style: _style,
          lowPowerMode: true,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(
      find.descendant(
        of: find.byType(AutoScrollText),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    final text = tester.widget<Text>(find.text(_longText));
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('OS のアニメーション無効ではスクロールせず省略表示にする', (tester) async {
    await tester.pumpWidget(
      _app(
        const AutoScrollText(text: _longText, style: _style),
        disableAnimations: true,
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(
      find.descendant(
        of: find.byType(AutoScrollText),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    final text = tester.widget<Text>(find.text(_longText));
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('読み上げ用に全文が semantics に出る', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style)),
    );
    await tester.pump();
    expect(find.bySemanticsLabel(_longText), findsOneWidget);
    handle.dispose();
  });

  testWidgets('一時停止中は止まり、再開は先頭停止から始まる', (tester) async {
    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2200));
    expect(_offsetX(tester), lessThan(-30));

    // 一時停止すると先頭へ戻って止まり、フレームが予約されなくなる。
    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style, paused: true)),
    );
    await tester.pump();
    expect(_offsetX(tester), closeTo(0, 0.5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(_offsetX(tester), closeTo(0, 0.5));
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 再開しても先頭停止 1.2 秒の満了時点ではまだ進まず、その後流れる。
    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(_offsetX(tester), closeTo(0, 0.5));
    await tester.pump(const Duration(milliseconds: 1033));
    // 速度が倍になっていない（約 40px/秒）。
    expect(_offsetX(tester), closeTo(-40, 3));
  });

  testWidgets('TickerMode 無効の間は止まり、有効に戻ると先頭から再開する', (tester) async {
    Widget app(bool enabled) => _app(
      TickerMode(
        enabled: enabled,
        child: const AutoScrollText(text: _longText, style: _style),
      ),
    );
    await tester.pumpWidget(app(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2200));
    expect(_offsetX(tester), lessThan(-30));

    await tester.pumpWidget(app(false));
    await tester.pump();
    expect(_offsetX(tester), closeTo(0, 0.5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(_offsetX(tester), closeTo(0, 0.5));
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(app(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(_offsetX(tester), closeTo(0, 0.5));
    await tester.pump(const Duration(milliseconds: 1033));
    expect(_offsetX(tester), closeTo(-40, 3));
  });

  testWidgets('不透明な画面に覆われている間は止まり、戻ると再開する', (tester) async {
    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2200));
    expect(_offsetX(tester), lessThan(-30));

    final navigator = Navigator.of(tester.element(find.byType(AutoScrollText)));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('cover')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    double coveredOffsetX() {
      final transform = tester.widget<Transform>(
        find.descendant(
          of: find.byType(AutoScrollText, skipOffstage: false),
          matching: find.byType(Transform, skipOffstage: false),
        ),
      );
      return transform.transform.getTranslation().x;
    }

    expect(coveredOffsetX(), closeTo(0, 0.5));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(coveredOffsetX(), closeTo(0, 0.5));
    expect(tester.binding.hasScheduledFrame, isFalse);

    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 2200));
    expect(_offsetX(tester), lessThan(-30));
    expect(_offsetX(tester), greaterThan(-60));
  });

  testWidgets('一時停止と低電力モードを同時に解除しても再開する', (tester) async {
    await tester.pumpWidget(
      _app(
        const AutoScrollText(
          text: _longText,
          style: _style,
          lowPowerMode: true,
          paused: true,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(
      _app(const AutoScrollText(text: _longText, style: _style)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2200));
    expect(_offsetX(tester), closeTo(-40, 3));
  });
}
