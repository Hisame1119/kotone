import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

Widget _app(Widget home, {Locale locale = const Locale('ja')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: kAppLocalizationsDelegates,
    theme: buildYtmLightTheme(accent: AppAccentColorOption.rose),
    home: Scaffold(
      body: Padding(padding: const EdgeInsets.all(16), child: home),
    ),
  );
}

/// 描画された字形の矩形（全体座標）。全幅化した Text の箱ではなく字形で測る。
Rect _glyphRect(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  final text = tester.widget<Text>(finder).data!;
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
  );
  var rect = boxes.first.toRect();
  for (final box in boxes.skip(1)) {
    rect = rect.expandToInclude(box.toRect());
  }
  return rect.shift(paragraph.localToGlobal(Offset.zero));
}

void _setView(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('SettingsGroup の行の横配置', () {
    testWidgets('素のテキスト行はカード左端+16から始まり、全幅行はカード幅に一致する', (tester) async {
      _setView(tester);
      await tester.pumpWidget(
        _app(
          const SettingsGroup(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(
                  'バージョン 0.2.2',
                  key: Key('plain_text_row'),
                  style: TextStyle(fontSize: 13),
                ),
              ),
              SettingsTile(key: Key('full_width_row'), title: '行'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(find.byType(SettingsGroup));
      final plainRow = find.byKey(const Key('plain_text_row'));
      expect(tester.getRect(plainRow).left, closeTo(card.left + 16, 0.01));
      final glyph = _glyphRect(tester, plainRow);
      expect(glyph.left, closeTo(card.left + 16, 1.0));

      final tile = tester.getRect(find.byKey(const Key('full_width_row')));
      expect(tile.left, closeTo(card.left, 0.01));
      expect(tile.right, closeTo(card.right, 0.01));
    });

    testWidgets('素のテキスト行だけのグループでもカードは全幅になる', (tester) async {
      _setView(tester);
      await tester.pumpWidget(
        _app(
          const SettingsGroup(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(
                  '短い文',
                  key: Key('single_plain_text_row'),
                  style: TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const Key('single_plain_text_row')),
              matching: find.byType(Material),
            )
            .first,
      );
      // 画面幅390から外側の余白32を引いた幅いっぱいに広がる。
      expect(card.width, closeTo(390 - 32, 0.01));
      final glyph = _glyphRect(
        tester,
        find.byKey(const Key('single_plain_text_row')),
      );
      expect(glyph.left, closeTo(card.left + 16, 1.0));
    });

    testWidgets('余白12の Wrap はカード左端+12から並ぶ', (tester) async {
      _setView(tester);
      await tester.pumpWidget(
        _app(
          const SettingsGroup(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(12, 12, 12, 14),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 14,
                  children: [
                    SizedBox(key: Key('wrap_first'), width: 64, height: 64),
                    SizedBox(width: 64, height: 64),
                  ],
                ),
              ),
              SettingsTile(title: '行'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(find.byType(SettingsGroup));
      final first = tester.getRect(find.byKey(const Key('wrap_first')));
      expect(first.left, closeTo(card.left + 12, 0.01));
    });

    testWidgets('明示中央寄せのテキストは中央のまま', (tester) async {
      _setView(tester);
      await tester.pumpWidget(
        _app(
          const SettingsGroup(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(
                  '中央',
                  key: Key('centred_text_row'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13),
                ),
              ),
              SettingsTile(title: '行'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(find.byType(SettingsGroup));
      final glyph = _glyphRect(
        tester,
        find.byKey(const Key('centred_text_row')),
      );
      expect(glyph.center.dx, closeTo(card.center.dx, 0.01));
    });

    testWidgets('RTL では素のテキスト行が開始側（右）の余白にそろう', (tester) async {
      _setView(tester);
      await tester.pumpWidget(
        _app(
          const SettingsGroup(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(
                  'نص',
                  key: Key('plain_text_row_rtl'),
                  style: TextStyle(fontSize: 13),
                ),
              ),
              SettingsTile(title: 'صف'),
            ],
          ),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(find.byType(SettingsGroup));
      final glyph = _glyphRect(
        tester,
        find.byKey(const Key('plain_text_row_rtl')),
      );
      expect(glyph.right, closeTo(card.right - 16, 1.0));
    });
  });
}
