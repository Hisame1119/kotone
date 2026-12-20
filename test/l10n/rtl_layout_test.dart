import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/floating_glass_nav_bar.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/auto_scroll_text.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

/// RTL レイアウトの確認（段階K2a基盤＋ar 翻訳）。
///
/// ar は実ロケールとして対応済みのため、生成物の supportedLocales と
/// 全 delegate をそのまま使う。表示文言に依存しない部品で、
/// レイアウト方向の反転と時間方向要素の非反転を確認する。

Widget _app(Widget home, {Locale locale = const Locale('ar')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: kAppLocalizationsDelegates,
    theme: buildYtmLightTheme(accent: AppAccentColorOption.rose),
    darkTheme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
    themeMode: ThemeMode.dark,
    home: home,
  );
}

void main() {
  group('RTL レイアウト', () {
    testWidgets('ar ロケールではレイアウト方向が右から左になる', (tester) async {
      TextDirection? direction;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              direction = Directionality.of(context);
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(direction, TextDirection.rtl);
      // 戻るボタン等の方向性アイコンは matchTextDirection で反転する。
      expect(Icons.arrow_back_ios_new_rounded.matchTextDirection, isTrue);
      expect(Icons.chevron_right_rounded.matchTextDirection, isTrue);
      expect(Icons.arrow_forward_rounded.matchTextDirection, isTrue);
    });

    testWidgets('シートヘッダーの leading / trailing が開始側・末尾側へ反転する', (tester) async {
      const leadingKey = Key('rtl_leading');
      const trailingKey = Key('rtl_trailing');
      Widget header() => const Scaffold(
        body: SheetHeaderBar(
          title: 'Title',
          leading: SizedBox(key: leadingKey, width: 36, height: 36),
          trailing: SizedBox(key: trailingKey, width: 36, height: 36),
        ),
      );

      await tester.pumpWidget(_app(header(), locale: const Locale('ja')));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(leadingKey)).dx,
        lessThan(tester.getCenter(find.byKey(trailingKey)).dx),
      );

      await tester.pumpWidget(_app(header()));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byKey(leadingKey)).dx,
        greaterThan(tester.getCenter(find.byKey(trailingKey)).dx),
      );
    });

    testWidgets('設定タイルのシェブロンが末尾側（RTL では左）に来る', (tester) async {
      await tester.pumpWidget(
        _app(
          const Scaffold(body: SettingsTile(title: 'Title', showChevron: true)),
        ),
      );
      await tester.pumpAndSettle();
      final chevron = find.byIcon(Icons.chevron_right_rounded);
      expect(chevron, findsOneWidget);
      // 画面幅 800 の左半分にあること（末尾側）。
      expect(tester.getCenter(chevron).dx, lessThan(200));
      // アイコン自体は matchTextDirection で反転する。
      expect(Icons.chevron_right_rounded.matchTextDirection, isTrue);
      expect(Icons.arrow_back_ios_new_rounded.matchTextDirection, isTrue);
    });

    testWidgets('ナビバーのタブ順と選択ピルが RTL で反転する', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: FloatingGlassNavBar(
                selectedIndex: 0,
                lowPowerMode: true,
                onSelectTab: (_) {},
                onExpand: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final homeCenter = tester.getCenter(
        find.byKey(const Key('nav_tab_home')),
      );
      final libraryCenter = tester.getCenter(
        find.byKey(const Key('nav_tab_library')),
      );
      // 先頭タブ（ホーム）が開始側＝右に来る。
      expect(homeCenter.dx, greaterThan(libraryCenter.dx));
      // 選択ピルもホームタブの位置に追従する。
      final pillCenter = tester.getCenter(
        find.descendant(
          of: find.byType(FloatingGlassNavBar),
          matching: find.byType(FractionallySizedBox),
        ),
      );
      expect(pillCenter.dx, closeTo(homeCenter.dx, 2));
    });

    testWidgets('シート内ページの戻るスワイプは開始側（RTL では右端）から効く', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  key: const Key('rtl_push_btn'),
                  onPressed: () => pushSheetPage(
                    context,
                    (_) => const Scaffold(body: Center(child: Text('page2'))),
                  ),
                  child: const Text('push'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('rtl_push_btn')));
      await tester.pumpAndSettle();
      expect(find.text('page2'), findsOneWidget);

      // 左端（末尾側）からのスワイプでは戻らない。
      await tester.dragFrom(const Offset(5, 300), const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(find.text('page2'), findsOneWidget);

      // 右端（開始側）から左へ引くと戻る。
      await tester.dragFrom(const Offset(795, 300), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('page2'), findsNothing);
    });

    testWidgets('タイトルロールは RTL で逆向きに流れる', (tester) async {
      const longText = 'とても長いタイトルで表示幅に収まらない曲名のテストです';
      await tester.pumpWidget(
        _app(
          const Scaffold(
            body: Align(
              alignment: AlignmentDirectional.topStart,
              child: SizedBox(
                width: 120,
                child: AutoScrollText(
                  text: longText,
                  style: TextStyle(fontSize: 20, height: 1.2),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text(longText), findsNWidgets(2));
      await tester.pump(const Duration(milliseconds: 2200));
      final transform = tester.widget<Transform>(
        find.descendant(
          of: find.byType(AutoScrollText),
          matching: find.byType(Transform),
        ),
      );
      // LTR では負方向、RTL では正方向へ流れる。
      expect(transform.transform.getTranslation().x, greaterThan(30));
    });

    testWidgets('再生時間表示は RTL でも経過が左・残りが右のまま', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: PlayerCapsuleScrubBar(
              progress: 0.25,
              isScrubbing: false,
              enabled: true,
              elapsedText: '1:23',
              remainingText: '-2:34',
              onScrubStart: (_) {},
              onScrubUpdate: (_) {},
              onScrubEnd: (_) {},
              onScrubCancel: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.text('1:23')).dx,
        lessThan(tester.getCenter(find.text('-2:34')).dx),
      );
    });

    testWidgets('再生操作の並びは RTL でも鏡映しにならない', (tester) async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: PlayerTransportControls(
              isPlaying: false,
              showLoading: false,
              shuffle: false,
              repeatMode: PlayerRepeatMode.off,
              onToggleShuffle: () {},
              onSkipPrevious: () {},
              onTogglePlayPause: () {},
              onSkipNext: () {},
              onCycleRepeatMode: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // シャッフル→前へ→再生→次へ→リピートの左から右の並びを固定する。
      final order = [
        Icons.shuffle_rounded,
        Icons.skip_previous_rounded,
        Icons.play_arrow_rounded,
        Icons.skip_next_rounded,
        Icons.repeat_rounded,
      ];
      final centers = [
        for (final icon in order) tester.getCenter(find.byIcon(icon)).dx,
      ];
      for (var i = 1; i < centers.length; i++) {
        expect(centers[i - 1], lessThan(centers[i]), reason: '$order の並び');
      }
      // アイコン自体も方向で反転しない（matchTextDirection 無効）。
      for (final icon in [
        ...order,
        Icons.pause_rounded,
        Icons.repeat_one_rounded,
      ]) {
        expect(icon.matchTextDirection, isFalse, reason: '$icon');
      }
    });
  });
}
