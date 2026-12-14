import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';

void main() {
  testWidgets('重ねシートを素早く 2 回開いても 1 枚だけ積まれる', (tester) async {
    final navKey = GlobalKey<NavigatorState>();
    var opened = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: navKey,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  opened++;
                  showStackedSheet<void>(
                    context,
                    builder: (_) => const Text('stacked'),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.text('open'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('stacked'), findsOneWidget);

    // 1 回閉じたら元の画面に戻る（同じシートが残らない）
    navKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('stacked'), findsNothing);
    // 2 回目のタップは遷移中の画面に届かない（Navigator が遷移中の入力を止める）
    expect(opened, 1);
  });

  testWidgets('シート内の画面送り（ネスト Navigator）も連打で二重に積まれない', (tester) async {
    final nestedKey = GlobalKey<NavigatorState>();
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Navigator(
            key: nestedKey,
            onGenerateRoute: (_) => CupertinoPageRoute<void>(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () {
                    opened++;
                    Navigator.of(context).push(
                      CupertinoPageRoute<void>(
                        builder: (_) => const Center(child: Text('page')),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tap(find.text('open'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('open'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(opened, 1);
    nestedKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('page'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
