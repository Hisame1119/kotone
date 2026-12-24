import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _FakeAppIconService implements AppIconService {
  _FakeAppIconService({this.currentIconName});

  bool supported = true;
  String? currentIconName;
  final List<String?> setCalls = [];
  bool failNextSet = false;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<String?> getCurrentIconName() async => currentIconName;

  @override
  Future<void> setIconName(String? iconName) async {
    setCalls.add(iconName);
    if (failNextSet) {
      failNextSet = false;
      throw PlatformException(code: 'SET_ICON_FAILED', message: 'failed');
    }
    currentIconName = iconName;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AppIconVariant & AppIconNotifier', () {
    test('全 72 バリエーション（6 系統 × 12 色）の ID・デフォルト・互換名が整合する', () {
      expect(AppIconStyle.values.length, 6);
      expect(AppIconColor.values.length, 12);
      expect(AppIconVariant.all.length, 72);
      final ids = AppIconVariant.all.map((v) => v.id).toSet();
      expect(ids.length, 72);

      // 新デフォルトは Candy (ytm) + Sunset
      expect(
        AppIconVariant.defaultVariant,
        const AppIconVariant(
          style: AppIconStyle.ytm,
          color: AppIconColor.sunset,
        ),
      );
      expect(AppIconVariant.defaultVariant.isDefault, isTrue);
      expect(AppIconVariant.defaultVariant.nativeIconName, isNull);
      expect(AppIconVariant.all.where((v) => v.isDefault).length, 1);

      // 旧デフォルト current + rose は代替アイコンとして選択可能
      const classicRose = AppIconVariant(
        style: AppIconStyle.current,
        color: AppIconColor.rose,
      );
      expect(classicRose.isDefault, isFalse);
      expect(classicRose.id, 'kotone_current_rose');
      expect(classicRose.nativeIconName, 'kotone_current_rose');
      expect(AppIconVariant.fromNativeName('kotone_current_rose'), classicRose);

      // 新系統 ytm_ios と新色 sakura
      const pureIosSakura = AppIconVariant(
        style: AppIconStyle.ytmIos,
        color: AppIconColor.sakura,
      );
      expect(pureIosSakura.id, 'kotone_ytm_ios_sakura');
      expect(pureIosSakura.nativeIconName, 'kotone_ytm_ios_sakura');
      expect(
        pureIosSakura.previewAssetPath,
        'assets/icons/previews/ytm_ios_sakura.png',
      );
      expect(
        pureIosSakura.inAppAssetPath,
        'assets/icons/in_app/ytm_ios_sakura.png',
      );
      expect(
        AppIconVariant.fromNativeName('kotone_ytm_ios_sakura'),
        pureIosSakura,
      );

      // 旧版で kotone_ytm_sunset を選択していた端末は新デフォルトに解決される
      expect(
        AppIconVariant.fromNativeName('kotone_ytm_sunset'),
        AppIconVariant.defaultVariant,
      );
      expect(
        AppIconVariant.fromNativeName(null),
        AppIconVariant.defaultVariant,
      );
      expect(AppIconVariant.fromNativeName(''), AppIconVariant.defaultVariant);
    });

    test('初期読込でネイティブの現在アイコンを反映し、切替とデフォルト復帰ができる', () async {
      final fake = _FakeAppIconService(currentIconName: 'kotone_k3_violet');
      final container = ProviderContainer(
        overrides: [appIconServiceProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      container.read(appIconProvider);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(appIconProvider).isSupported, isTrue);
      expect(
        container.read(appIconProvider).currentVariant,
        const AppIconVariant(
          style: AppIconStyle.k3,
          color: AppIconColor.violet,
        ),
      );

      const next = AppIconVariant(
        style: AppIconStyle.ytmIos,
        color: AppIconColor.mint,
      );
      final ok = await container
          .read(appIconProvider.notifier)
          .selectVariant(next);
      expect(ok, isTrue);
      expect(fake.setCalls, ['kotone_ytm_ios_mint']);
      expect(container.read(appIconProvider).currentVariant, next);

      final resetOk = await container
          .read(appIconProvider.notifier)
          .selectVariant(AppIconVariant.defaultVariant);
      expect(resetOk, isTrue);
      expect(fake.setCalls.last, isNull);
      expect(
        container.read(appIconProvider).currentVariant,
        AppIconVariant.defaultVariant,
      );
    });

    test(
      'マイグレーション: 旧デフォルト未保存は Candy+Sunset、旧 kotone_ytm_sunset は新デフォルトへ解決される',
      () async {
        // 未設定端末（旧デフォルト利用中）→ 新デフォルト Candy + Sunset
        final defaultService = _FakeAppIconService(currentIconName: null);
        final c1 = ProviderContainer(
          overrides: [appIconServiceProvider.overrideWithValue(defaultService)],
        );
        addTearDown(c1.dispose);
        c1.read(appIconProvider);
        await Future<void>.delayed(Duration.zero);
        expect(
          c1.read(appIconProvider).currentVariant,
          AppIconVariant.defaultVariant,
        );

        // 旧版で kotone_ytm_sunset を選択していた端末 → 新デフォルトとして扱う
        final legacySunsetService = _FakeAppIconService(
          currentIconName: 'kotone_ytm_sunset',
        );
        final c2 = ProviderContainer(
          overrides: [
            appIconServiceProvider.overrideWithValue(legacySunsetService),
          ],
        );
        addTearDown(c2.dispose);
        c2.read(appIconProvider);
        await Future<void>.delayed(Duration.zero);
        expect(
          c2.read(appIconProvider).currentVariant,
          AppIconVariant.defaultVariant,
        );
      },
    );

    test('ネイティブ切替失敗時は現在のアイコンを維持してエラーを返す', () async {
      final fake = _FakeAppIconService()..failNextSet = true;
      final container = ProviderContainer(
        overrides: [appIconServiceProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      container.read(appIconProvider);
      await Future<void>.delayed(Duration.zero);

      const target = AppIconVariant(
        style: AppIconStyle.a,
        color: AppIconColor.mono,
      );
      final ok = await container
          .read(appIconProvider.notifier)
          .selectVariant(target);
      expect(ok, isFalse);
      expect(
        container.read(appIconProvider).currentVariant,
        AppIconVariant.defaultVariant,
      );
      expect(container.read(appIconProvider).errorMessage, isNotNull);
    });
  });

  group('Native & Asset Parity', () {
    test('Dart 非デフォルト 71 種と iOS / Android Manifest / MainActivity / Flutter アセットが完全一致する', () {
      final nonDefault = AppIconVariant.all.where((v) => !v.isDefault).toList();
      expect(nonDefault.length, 71);
      final expectedNonDefaultIds = nonDefault.map((v) => v.id).toSet();

      // 1. MainActivity.kt の ALTERNATE_ICON_ALIASES（非デフォルト 71 種、デフォルト重複禁止）
      final ktText = File(
        'android/app/src/main/kotlin/io/github/hisame1119/ytm_lyrics/MainActivity.kt',
      ).readAsStringSync();
      final ktMatches = RegExp(
        r'"(kotone_[a-z0-9_]+)"\s+to\s+"(\.IconAlias_[a-z0-9_]+)"',
      ).allMatches(ktText);
      final ktIds = <String>{};
      final ktAliases = <String>{};
      for (final m in ktMatches) {
        ktIds.add(m.group(1)!);
        ktAliases.add(m.group(2)!);
      }
      expect(ktIds, equals(expectedNonDefaultIds));
      expect(ktIds.contains('kotone_ytm_sunset'), isFalse);
      expect(
        ktText.contains('".IconAlias_ytm_sunset"'),
        isTrue,
        reason: 'LEGACY_DEFAULT_ALIASES must retain .IconAlias_ytm_sunset',
      );

      // 2. AndroidManifest.xml の activity-alias パリティ
      final manifestText = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(
        manifestText.contains('android:name=".MainActivityDefault"'),
        isTrue,
      );
      final manifestAliasMatches = RegExp(
        r'android:name="(\.IconAlias_[a-z0-9_]+)"',
      ).allMatches(manifestText);
      final manifestAliases = {
        for (final m in manifestAliasMatches) m.group(1)!,
      };
      expect(manifestAliases, equals({...ktAliases, '.IconAlias_ytm_sunset'}));

      // 3. iOS AppIcon + 非デフォルト 71 種 + 互換 1 種（kotone_ytm_sunset）
      const iosAssetsDir = 'ios/Runner/Assets.xcassets';
      final requiredIosSets = <String>[
        'AppIcon.appiconset',
        'kotone_ytm_sunset.appiconset',
        for (final v in nonDefault) '${v.id}.appiconset',
      ];
      for (final setName in requiredIosSets) {
        for (final fileName in [
          'Contents.json',
          'icon.png',
          'icon_dark.png',
          'icon_tinted.png',
        ]) {
          expect(
            File('$iosAssetsDir/$setName/$fileName').existsSync(),
            isTrue,
            reason: 'Missing iOS icon asset: $iosAssetsDir/$setName/$fileName',
          );
        }
      }

      // 4. Android Adaptive Icon day/night XML & Flutter assets
      const androidRes = 'android/app/src/main/res';
      for (final dir in ['mipmap-anydpi-v26', 'mipmap-night-anydpi-v26']) {
        expect(
          File('$androidRes/$dir/ic_launcher.xml').existsSync(),
          isTrue,
          reason: 'Missing $dir/ic_launcher.xml',
        );
        expect(
          File('$androidRes/$dir/ic_launcher_round.xml').existsSync(),
          isTrue,
          reason: 'Missing $dir/ic_launcher_round.xml',
        );
        for (final v in nonDefault) {
          final slug = '${v.style.assetKey}_${v.color.name}';
          expect(
            File('$androidRes/$dir/ic_launcher_$slug.xml').existsSync(),
            isTrue,
            reason: 'Missing $dir/ic_launcher_$slug.xml',
          );
        }
      }
      expect(File('assets/branding/app_icon.png').existsSync(), isTrue);
      for (final v in AppIconVariant.all) {
        expect(File(v.previewAssetPath).existsSync(), isTrue);
        expect(File(v.inAppAssetPath).existsSync(), isTrue);
      }
    });

    test(
      'iOS Clear/Tinted（Candy・純粋 iOS 風・Android 風）が白ディスク＋黒抜きリング＆三角の極性である',
      () async {
        final targets = [
          'ios/Runner/Assets.xcassets/AppIcon.appiconset/icon_tinted.png',
          'ios/Runner/Assets.xcassets/kotone_ytm_ios_sunset.appiconset/icon_tinted.png',
          'ios/Runner/Assets.xcassets/kotone_ytm_flat_sunset.appiconset/icon_tinted.png',
        ];

        for (final path in targets) {
          final bytes = await File(path).readAsBytes();
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final width = frame.image.width;
          int lumaAt(int x, int y) => data!.getUint8((y * width + x) * 4);

          // 四隅の背景は黒（< 15）
          expect(lumaAt(10, 10), lessThan(15), reason: '$path corner');
          // ディスク外周部（r=312）は高輝度白（> 200）
          expect(lumaAt(512, 200), greaterThan(200), reason: '$path disc top');
          expect(
            lumaAt(512, 824),
            greaterThan(200),
            reason: '$path disc bottom',
          );
          // 内円リング抜き部は黒（< 30）
          var ringMin = 255;
          for (var r = 190; r <= 250; r++) {
            final l = lumaAt(512, 512 - r);
            if (l < ringMin) ringMin = l;
          }
          expect(ringMin, lessThan(30), reason: '$path inner ring cutout');
          // 中央の再生三角抜き部は黒（< 30）
          expect(lumaAt(512, 512), lessThan(30), reason: '$path play triangle');

          frame.image.dispose();
          codec.dispose();
        }
      },
    );
  });

  group('AppIconSettingsPage UI', () {
    testWidgets('全 6 デザイン × 12 色の選択とデフォルト復帰が動作する', (tester) async {
      final fake = _FakeAppIconService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appIconServiceProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: Scaffold(body: AppIconSettingsPage())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_app_icon_page')), findsOneWidget);
      // 先頭に Candy (ytm) + Sunset が並ぶ
      expect(
        find.byKey(const Key('app_icon_option_kotone_ytm_sunset')),
        findsOneWidget,
      );
      // 純粋 iOS 風 + 新色も選択できる
      final pureIosSakura = find.byKey(
        const Key('app_icon_option_kotone_ytm_ios_sakura'),
      );
      await tester.dragUntilVisible(
        pureIosSakura,
        find.byType(Scrollable).first,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      await tester.tap(pureIosSakura);
      await tester.pumpAndSettle();
      expect(fake.setCalls, ['kotone_ytm_ios_sakura']);

      // 旧デフォルト current + rose も代替として選択可能
      final classicRose = find.byKey(
        const Key('app_icon_option_kotone_current_rose'),
      );
      await tester.dragUntilVisible(
        classicRose,
        find.byType(Scrollable).first,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      await tester.tap(classicRose);
      await tester.pumpAndSettle();
      expect(fake.setCalls, ['kotone_ytm_ios_sakura', 'kotone_current_rose']);

      // デフォルト復帰
      final resetFinder = find.byKey(const Key('settings_app_icon_reset_btn'));
      await tester.dragUntilVisible(
        resetFinder,
        find.byType(Scrollable).first,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      await tester.tap(resetFinder);
      await tester.pumpAndSettle();

      expect(fake.setCalls, [
        'kotone_ytm_ios_sakura',
        'kotone_current_rose',
        null,
      ]);
    });

    testWidgets('360pt 1.3x・RTL (ar)・横画面 (915x412) でオーバーフローしない', (
      tester,
    ) async {
      final scenarios = <(String, Size, Locale, double)>[
        ('360pt_1.3x_ja', const Size(360, 800), const Locale('ja'), 1.3),
        ('360pt_rtl_ar', const Size(360, 800), const Locale('ar'), 1.0),
        ('landscape_en', const Size(915, 412), const Locale('en'), 1.0),
      ];

      for (final (label, size, locale, scale) in scenarios) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _FakeAppIconService();
        for (final page in const [
          AppIconSettingsPage(),
          DisplaySettingsPage(),
        ]) {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appIconServiceProvider.overrideWithValue(fake)],
              child: MaterialApp(
                locale: locale,
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: kAppLocalizationsDelegates,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(body: page),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '$label ${page.runtimeType} overflowed',
          );
        }
      }
    });
  });
}
