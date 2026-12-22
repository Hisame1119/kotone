import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

Widget _app(Widget home) {
  return MaterialApp(
    locale: const Locale('ja'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: kAppLocalizationsDelegates,
    theme: buildYtmLightTheme(accent: AppAccentColorOption.rose),
    home: Scaffold(
      body: Align(alignment: Alignment.topCenter, child: home),
    ),
  );
}

void main() {
  group('SettingsTile の右端揃え', () {
    testWidgets('値の長さによらずシェブロンと値の右端が揃う', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingsTile(title: '値なし', showChevron: true),
              SettingsTile(
                title: '短い値',
                trailingText: '日本語',
                showChevron: true,
              ),
              SettingsTile(
                title: '長い値',
                trailingText: '高音質（Premium）',
                showChevron: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final chevrons = find.byIcon(Icons.chevron_right_rounded);
      expect(chevrons, findsNWidgets(3));
      final rights = [
        for (var i = 0; i < 3; i++) tester.getTopRight(chevrons.at(i)).dx,
      ];
      // 右余白 16 の位置で全行そろう。
      for (final right in rights) {
        expect(right, closeTo(390 - 16, 0.01));
      }
      // 値の右端はシェブロンの手前（間隔 6）でそろう。
      final shortValue = tester.getTopRight(find.text('日本語')).dx;
      final longValue = tester.getTopRight(find.text('高音質（Premium）')).dx;
      expect(shortValue, closeTo(longValue, 0.01));
      expect(shortValue, closeTo(rights[1] - 22 - 6, 0.01));
    });

    testWidgets('シェブロンなしで値とチェックが右端に揃う', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          const SettingsTile(
            title: '無効プロバイダ',
            trailingText: 'オフ',
            trailing: Icon(Icons.check_rounded, size: 20),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final checkRight = tester
          .getTopRight(find.byIcon(Icons.check_rounded))
          .dx;
      expect(checkRight, closeTo(390 - 16, 0.01));
      final valueRight = tester.getTopRight(find.text('オフ')).dx;
      expect(valueRight, closeTo(checkRight - 20, 0.01));
    });

    testWidgets('狭い幅と長い値でもシェブロンが押し出されない', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          const SettingsTile(
            title: '優先する歌詞対訳の言語',
            trailingText: 'とても長い値のテキストがここに入る場合',
            showChevron: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final chevronRight = tester
          .getTopRight(find.byIcon(Icons.chevron_right_rounded))
          .dx;
      expect(chevronRight, closeTo(320 - 16, 0.01));
    });
  });
}
