import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/player_more_sheet.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_speed_provider.dart';

Widget _app({
  required List<PlayerMoreSheetItem> items,
  String title = 'Midnight Velocity',
  String? subtitle = 'TestWave',
  String? artworkUrl,
  bool titleOnlyHeader = false,
  Locale locale = const Locale('ja'),
  double textScale = 1.0,
}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: kAppLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const Key('open_more'),
              onPressed: () => showPlayerMoreSheet(
                context,
                title: title,
                subtitle: subtitle,
                artworkUrl: artworkUrl,
                titleOnlyHeader: titleOnlyHeader,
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

  testWidgets('タイトルのみの見出しは音符枠なし・左寄せ太字・区切り線1本・×44', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      _app(
        title: '歌詞提供元の選択',
        subtitle: null,
        titleOnlyHeader: true,
        items: [
          PlayerMoreSheetItem(
            key: const Key('item_auto'),
            icon: Icons.auto_awesome_rounded,
            label: '自動',
            selected: true,
            trailingText: 'オフ',
            closeOnTap: false,
            onTap: () => tapped = true,
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);

    expect(find.byType(YtmArtwork), findsNothing);
    expect(find.byType(Divider), findsOneWidget);
    final titleText = tester.widget<Text>(find.text('歌詞提供元の選択'));
    expect(titleText.style!.fontSize, 16);
    expect(titleText.style!.fontWeight, FontWeight.w700);
    expect(titleText.maxLines, 2);
    // タイトル左端は行アイコンの左端と一致する。
    final titleRect = tester.getRect(find.text('歌詞提供元の選択'));
    final iconRect = tester.getRect(find.byIcon(Icons.auto_awesome_rounded));
    expect(titleRect.left, closeTo(iconRect.left, 0.5));
    final closeRect = tester.getRect(
      find.byKey(const Key('player_more_sheet_close')),
    );
    expect(closeRect.width, closeTo(44, 0.5));
    expect(closeRect.height, closeTo(44, 0.5));
    expect(closeRect.center.dy, closeTo(titleRect.center.dy, 0.5));
    // 行は不変: チェックと「オフ」表示、押しても閉じない。
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('オフ'), findsOneWidget);
    await tester.tap(find.byKey(const Key('item_auto')));
    await _pumpFrames(tester);
    expect(tapped, isTrue);
    expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
    // × で閉じる。
    await tester.tap(find.byKey(const Key('player_more_sheet_close')));
    await _pumpFrames(tester);
    expect(find.byKey(const Key('player_more_sheet')), findsNothing);
  });

  testWidgets('アートワーク形は現行どおり枠・副題・×・区切り線1本', (tester) async {
    await tester.pumpWidget(
      _app(
        artworkUrl: 'https://example.com/art.jpg',
        items: const [
          PlayerMoreSheetItem(
            key: Key('item_a'),
            icon: Icons.tune_rounded,
            label: '設定',
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);
    expect(find.byType(YtmArtwork), findsOneWidget);
    expect(find.text('TestWave'), findsOneWidget);
    expect(find.byKey(const Key('player_more_sheet_close')), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets('選択シート形は開始側20・太字・区切り線1本・×なし', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ja'),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const Key('open_option'),
                onPressed: () => showLiquidGlassOptionSheet<String>(
                  context: context,
                  title: '並び替え',
                  options: const [
                    LiquidGlassOptionItem(
                      value: 'a',
                      label: '最近追加した順',
                      selected: true,
                    ),
                    LiquidGlassOptionItem(value: 'b', label: '名前順'),
                  ],
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open_option')));
    await _pumpFrames(tester);
    final titleText = tester.widget<Text>(find.text('並び替え'));
    expect(titleText.style!.fontSize, 16);
    expect(titleText.style!.fontWeight, FontWeight.w700);
    expect(find.byType(Divider), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    // シート左端からタイトルまで 20pt（浮遊シートの外余白を含む場合は差で見る）。
    final sheetRect = tester.getRect(find.byType(LiquidGlassSheetTitleHeader));
    final titleRect = tester.getRect(find.text('並び替え'));
    expect(titleRect.left - sheetRect.left, closeTo(20, 0.5));
  });

  for (final (locale, scale) in [
    (const Locale('ar'), 1.3),
    (const Locale('ja'), 1.3),
    (const Locale('ar'), 1.0),
  ]) {
    testWidgets('タイトルのみ見出しは幅360・${locale.languageCode}・文字拡大$scale・長タイトルで崩れない', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      const longTitle = 'とても長いタイトルのシート見出しで二行まで折り返して省略されることを確認する';
      await tester.pumpWidget(
        _app(
          title: longTitle,
          subtitle: null,
          titleOnlyHeader: true,
          locale: locale,
          textScale: scale,
          items: const [
            PlayerMoreSheetItem(
              key: Key('item_a'),
              icon: Icons.tune_rounded,
              label: '項目',
            ),
          ],
        ),
      );
      await tester.tap(find.byKey(const Key('open_more')));
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(Divider), findsOneWidget);
      final titleText = tester.widget<Text>(find.text(longTitle));
      expect(titleText.maxLines, 2);
      expect(titleText.overflow, TextOverflow.ellipsis);
      final titleRect = tester.getRect(find.text(longTitle));
      expect(titleRect.height, lessThanOrEqualTo(62 * scale));
      final closeRect = tester.getRect(
        find.byKey(const Key('player_more_sheet_close')),
      );
      expect(titleRect.overlaps(closeRect), isFalse);
      if (locale.languageCode == 'ar') {
        expect(titleRect.right, greaterThan(closeRect.right));
        expect(titleRect.left - closeRect.right, greaterThanOrEqualTo(8));
      } else {
        expect(closeRect.left - titleRect.right, greaterThanOrEqualTo(8));
      }
    });
  }

  testWidgets('タイトルのみシートは下スワイプと外タップでも閉じる', (tester) async {
    await tester.pumpWidget(
      _app(
        title: 'スリープタイマー',
        subtitle: null,
        titleOnlyHeader: true,
        items: const [
          PlayerMoreSheetItem(
            key: Key('item_5'),
            icon: Icons.timer_outlined,
            label: '5分',
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);
    expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('player_more_sheet')),
      const Offset(0, 400),
    );
    await _pumpFrames(tester, count: 12);
    expect(find.byKey(const Key('player_more_sheet')), findsNothing);

    await tester.tap(find.byKey(const Key('open_more')));
    await _pumpFrames(tester);
    expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await _pumpFrames(tester, count: 12);
    expect(find.byKey(const Key('player_more_sheet')), findsNothing);
  });
}
