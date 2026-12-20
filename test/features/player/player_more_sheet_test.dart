import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/player_more_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_speed_provider.dart';

Widget _app({required List<PlayerMoreSheetItem> items}) {
  return ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const Key('open_more'),
              onPressed: () => showPlayerMoreSheet(
                context,
                title: 'Midnight Velocity',
                subtitle: 'TestWave',
                itemsBuilder: (sheetContext, sheetRef) => items,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _pumpFrames(WidgetTester tester, {int count = 8}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('見出しは曲名＋アーティスト、閉じるボタンは見出し右', (tester) async {
    await tester.pumpWidget(
      _app(
        items: const [
          PlayerMoreSheetItem(
            key: Key('item_a'),
            icon: Icons.tune_rounded,
            label: '歌詞同期・表示設定',
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);

    expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
    expect(find.text('Midnight Velocity'), findsOneWidget);
    expect(find.text('TestWave'), findsOneWidget);
    expect(find.byKey(const Key('item_a')), findsOneWidget);
    final closeCenter = tester.getCenter(
      find.byKey(const Key('player_more_sheet_close')),
    );
    final titleCenter = tester.getCenter(find.text('Midnight Velocity'));
    expect(closeCenter.dx, greaterThan(titleCenter.dx));

    await tester.tap(find.byKey(const Key('player_more_sheet_close')));
    await _pumpFrames(tester);
    expect(find.byKey(const Key('player_more_sheet')), findsNothing);
  });

  testWidgets('遷移系項目はシートを閉じてから次を開く', (tester) async {
    var sheetOpenWhenCalled = true;
    await tester.pumpWidget(
      _app(
        items: [
          PlayerMoreSheetItem(
            key: const Key('item_speed'),
            icon: Icons.speed_rounded,
            label: '再生速度',
            trailingText: '1.25x',
            onTap: () {
              sheetOpenWhenCalled = find
                  .byKey(const Key('player_more_sheet'))
                  .evaluate()
                  .isNotEmpty;
            },
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);
    // 現在値が項目の右側に出る。
    expect(find.text('1.25x'), findsOneWidget);
    final valueCenter = tester.getCenter(find.text('1.25x'));
    final labelCenter = tester.getCenter(find.text('再生速度'));
    expect(valueCenter.dx, greaterThan(labelCenter.dx));

    await tester.tap(find.byKey(const Key('item_speed')));
    await _pumpFrames(tester);
    expect(find.byKey(const Key('player_more_sheet')), findsNothing);
    expect(sheetOpenWhenCalled, isFalse);
  });

  testWidgets('切り替え系項目はシートを開いたまま反映される', (tester) async {
    var toggled = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  key: const Key('open_more'),
                  onPressed: () => showPlayerMoreSheet(
                    context,
                    title: '曲名',
                    subtitle: 'アーティスト',
                    itemsBuilder: (sheetContext, sheetRef) {
                      final speed = sheetRef.watch(playbackSpeedProvider);
                      return [
                        PlayerMoreSheetItem(
                          key: const Key('item_toggle'),
                          icon: Icons.speed_rounded,
                          label: '再生速度',
                          trailingText: formatPlaybackSpeed('ja', speed),
                          closeOnTap: false,
                          onTap: () {
                            toggled = true;
                            return sheetRef
                                .read(playbackSpeedProvider.notifier)
                                .setSpeed(1.5);
                          },
                        ),
                      ];
                    },
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);
    expect(find.text('1.0x'), findsOneWidget);

    await tester.tap(find.byKey(const Key('item_toggle')));
    await _pumpFrames(tester);
    expect(toggled, isTrue);
    expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
    expect(find.text('1.5x'), findsOneWidget);
  });

  testWidgets('無効な項目は押せない', (tester) async {
    var called = false;
    await tester.pumpWidget(
      _app(
        items: [
          PlayerMoreSheetItem(
            key: const Key('item_disabled'),
            icon: Icons.tune_rounded,
            label: '無効な項目',
            enabled: false,
            onTap: () => called = true,
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const Key('item_disabled')));
    await _pumpFrames(tester);
    expect(called, isFalse);
    expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
  });

  testWidgets('副題・トグル・選択チェック・無効の減光が出る', (tester) async {
    await tester.pumpWidget(
      _app(
        items: const [
          PlayerMoreSheetItem(
            key: Key('item_source'),
            icon: Icons.lyrics_rounded,
            label: '歌詞ソース',
            subtitle: 'Unison・単語同期',
            enabled: false,
          ),
          PlayerMoreSheetItem(
            key: Key('item_translation'),
            icon: Icons.translate_rounded,
            label: '対訳を表示',
            toggleValue: true,
            closeOnTap: false,
          ),
          PlayerMoreSheetItem(
            key: Key('item_provider'),
            icon: Icons.check_rounded,
            label: '自動',
            selected: true,
            closeOnTap: false,
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);

    expect(find.text('Unison・単語同期'), findsOneWidget);
    final toggle = tester.widget<Switch>(
      find.descendant(
        of: find.byKey(const Key('item_translation')),
        matching: find.byType(Switch),
      ),
    );
    expect(toggle.value, isTrue);
    expect(
      find.descendant(
        of: find.byKey(const Key('item_provider')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsWidgets,
    );
    // 無効項目はタイル自体が無効で、文字色が減光される
    final sourceTile = tester.widget<ListTile>(
      find.byKey(const Key('item_source')),
    );
    expect(sourceTile.enabled, isFalse);
    final sourceLabel = tester.widget<Text>(find.text('歌詞ソース'));
    final enabledLabel = tester.widget<Text>(find.text('対訳を表示'));
    expect(sourceLabel.style!.color!.a, lessThan(enabledLabel.style!.color!.a));
  });
}
