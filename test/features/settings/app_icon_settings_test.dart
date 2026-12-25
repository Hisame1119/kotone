import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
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

double _relativeLuminance(int r, int g, int b) {
  double lin(int c) {
    final s = c / 255.0;
    return s <= 0.03928
        ? s / 12.92
        : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
}

double _contrastRatioRgb((int, int, int) a, (int, int, int) b) {
  final la = _relativeLuminance(a.$1, a.$2, a.$3);
  final lb = _relativeLuminance(b.$1, b.$2, b.$3);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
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
        pureIosSakura.inAppWhiteAssetPath,
        'assets/icons/in_app_white/ytm_ios_sakura.png',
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
    test('Dart 72 種と iOS 26 .icon バンドル・pbxproj・Android Manifest・MainActivity・Flutter アセットが完全一致する', () {
      final nonDefault = AppIconVariant.all.where((v) => !v.isDefault).toList();
      expect(nonDefault.length, 71);
      final expectedNonDefaultIds = nonDefault.map((v) => v.id).toSet();
      final expectedAllIds = AppIconVariant.all.map((v) => v.id).toSet();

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

      // 3. iOS 26 .icon バンドル 73 種（AppIcon.icon + 全 72 種 kotone_*.icon）と pbxproj 同期
      const iosIconsDir = 'ios/Runner/Icons';
      final requiredBundles = <String>['AppIcon', ...expectedAllIds];
      for (final name in requiredBundles) {
        expect(
          File('$iosIconsDir/$name.icon/icon.json').existsSync(),
          isTrue,
          reason:
              'Missing iOS .icon manifest: $iosIconsDir/$name.icon/icon.json',
        );
        final assetsDir = Directory('$iosIconsDir/$name.icon/Assets');
        expect(
          assetsDir.existsSync() &&
              assetsDir.listSync().whereType<File>().isNotEmpty,
          isTrue,
          reason: 'Missing iOS .icon Assets: $iosIconsDir/$name.icon/Assets',
        );
      }
      // Assets.xcassets に重複 .appiconset が残っていないこと
      final legacySets = Directory('ios/Runner/Assets.xcassets')
          .listSync()
          .whereType<Directory>()
          .where((d) => d.path.endsWith('.appiconset'))
          .toList();
      expect(
        legacySets,
        isEmpty,
        reason: 'Duplicate .appiconset folders conflict with .icon bundles in Xcode 26',
      );

      // project.pbxproj に 73 件すべて folder.iconcomposer.icon として登録され、
      // 3 構成すべてに ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES 72 件が登録されていること
      final pbxText = File('ios/Runner.xcodeproj/project.pbxproj')
          .readAsStringSync();
      final iconComposerRefs = RegExp(
        r'lastKnownFileType = folder\.iconcomposer\.icon; path = ([A-Za-z0-9_]+)\.icon;',
      ).allMatches(pbxText).map((m) => m.group(1)!).toSet();
      expect(
        iconComposerRefs,
        equals(requiredBundles.toSet()),
        reason: 'Every .icon bundle must be registered with lastKnownFileType = folder.iconcomposer.icon',
      );
      final altBlocks = RegExp(
        r'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = \(([^)]*)\);',
      ).allMatches(pbxText).toList();
      expect(
        altBlocks.length,
        3,
        reason: 'All 3 Runner build configs (Debug/Release/Profile) must list alternate icons',
      );
      for (final match in altBlocks) {
        final listed = RegExp(r'kotone_[a-z0-9_]+')
            .allMatches(match.group(1)!)
            .map((m) => m.group(0)!)
            .toSet();
        expect(listed, equals(expectedAllIds));
      }

      // 4. Android Adaptive Icon day/night XML（本家準拠の白/暗背景維持）& Flutter assets
      const androidRes = 'android/app/src/main/res';
      expect(
        File('$androidRes/drawable/ic_launcher_bg_light.xml')
            .readAsStringSync(),
        contains('#FFFFFF'),
      );
      expect(
        File('$androidRes/drawable/ic_launcher_bg_dark.xml').readAsStringSync(),
        contains('#141418'),
      );
      for (final dir in ['mipmap-anydpi-v26', 'mipmap-night-anydpi-v26']) {
        final expectedBg = dir == 'mipmap-anydpi-v26'
            ? '@drawable/ic_launcher_bg_light'
            : '@drawable/ic_launcher_bg_dark';
        final defXml = File('$androidRes/$dir/ic_launcher.xml')
            .readAsStringSync();
        expect(defXml, contains(expectedBg));
        expect(
          File('$androidRes/$dir/ic_launcher_round.xml').existsSync(),
          isTrue,
        );
        for (final v in nonDefault) {
          final slug = '${v.style.assetKey}_${v.color.name}';
          final xml = File('$androidRes/$dir/ic_launcher_$slug.xml')
              .readAsStringSync();
          if (v.isDiscStyle) {
            expect(xml, contains(expectedBg));
            if (dir == 'mipmap-night-anydpi-v26' &&
                v.color == AppIconColor.mono) {
              expect(xml, contains('ic_launcher_${slug}_dark_foreground'));
            } else {
              expect(xml, contains('ic_launcher_${slug}_foreground'));
            }
          }
        }
      }
      expect(File('assets/branding/app_icon.png').existsSync(), isTrue);
      expect(File('assets/branding/app_icon_white.png').existsSync(), isTrue);
      for (final v in AppIconVariant.all) {
        expect(File(v.previewAssetPath).existsSync(), isTrue);
        expect(File(v.inAppAssetPath).existsSync(), isTrue);
        expect(File(v.inAppWhiteAssetPath).existsSync(), isTrue);
      }

      // 5. ytm_ios (iOS camouflage) .icon manifest & geometry matches official iOS 26 reference
      for (final color in AppIconColor.values) {
        final slug = 'kotone_ytm_ios_${color.name}';
        final manifest = jsonDecode(
          File('$iosIconsDir/$slug.icon/icon.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final fillSpecs = (manifest['fill-specializations'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(fillSpecs.first['value'], 'system-light');
        expect(
          fillSpecs.any(
            (s) => s['appearance'] == 'dark' && s['value'] == 'system-dark',
          ),
          isTrue,
          reason: '$slug must use system-dark background fill in dark mode',
        );
        final group =
            (manifest['groups'] as List<dynamic>).first as Map<String, dynamic>;
        expect(group['lighting'], 'individual');
        expect(group['specular'], isTrue);
        final layer =
            (group['layers'] as List<dynamic>).first as Map<String, dynamic>;
        expect(layer['glass'], isTrue);
        final layerFills = (layer['fill-specializations'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(
          layerFills.first['value'],
          isA<Map<String, dynamic>>().having(
            (m) => m.containsKey('solid'),
            'solid',
            isTrue,
          ),
        );
        expect(
          layerFills.any(
            (s) =>
                s['appearance'] == 'dark' &&
                s['value'] is Map &&
                (s['value'] as Map).containsKey('linear-gradient'),
          ),
          isTrue,
          reason: '$slug must define top-to-bottom dark depth gradient',
        );
        expect(
          layerFills.any(
            (s) =>
                s['appearance'] == 'tinted' &&
                s['value'] is Map &&
                (s['value'] as Map)['solid'] == 'extended-gray:1.00000,1.00000',
          ),
          isTrue,
          reason: '$slug must define full-white tinted layer fill',
        );
        final svg = File('$iosIconsDir/$slug.icon/Assets/disc.svg')
            .readAsStringSync();
        expect(svg, contains('A392,392'));
        expect(svg, contains('A246,246'));
        expect(svg, contains('A218,218'));
        expect(svg, contains('M440,626 L638,512 L440,398 Z'));
      }
    });

    test('Android ディスク系非 mono 前景は内側型抜き、mono ダーク前景は白内抜きでコントラスト >= 4.5:1', () async {
      Future<({int width, Uint8List rgba})> load(String path) async {
        final bytes = await File(path).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        final w = frame.image.width;
        final out = Uint8List.fromList(data!.buffer.asUint8List());
        frame.image.dispose();
        codec.dispose();
        return (width: w, rgba: out);
      }

      // Non-mono cutout foregrounds (ytm default, ytm_ios sunset, ytm_flat sunset)
      for (final path in [
        'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_foreground.png',
        'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_ytm_ios_sunset_foreground.png',
        'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_ytm_flat_sunset_foreground.png',
      ]) {
        final img = await load(path);
        final c = img.width ~/ 2;
        // Center of play triangle must be transparent alpha == 0
        expect(
          img.rgba[(c * img.width + c) * 4 + 3],
          0,
          reason: '$path center must be cutout transparent',
        );
      }

      // Mono dark foregrounds: white inner (alpha==255, luma>240) with >= 4.5:1 contrast vs disc
      for (final slug in ['ytm_mono', 'ytm_ios_mono', 'ytm_flat_mono']) {
        final path =
            'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_${slug}_dark_foreground.png';
        final img = await load(path);
        final c = img.width ~/ 2;
        final ci = (c * img.width + c) * 4;
        final innerRgb = (img.rgba[ci], img.rgba[ci + 1], img.rgba[ci + 2]);
        expect(img.rgba[ci + 3], 255, reason: '$path center must be opaque');
        expect(
          (0.299 * innerRgb.$1 + 0.587 * innerRgb.$2 + 0.114 * innerRgb.$3)
              .round(),
          greaterThan(240),
          reason: '$path center must be white',
        );
        // Disc body sample at top band (offset ~84px above center inside 208..224px disc)
        final dy = c - 80;
        final di = (dy * img.width + c) * 4;
        final discRgb = (img.rgba[di], img.rgba[di + 1], img.rgba[di + 2]);
        expect(img.rgba[di + 3], 255, reason: '$path disc body opaque');
        expect(
          _contrastRatioRgb(innerRgb, discRgb),
          greaterThanOrEqualTo(4.5),
          reason: '$path white inner vs dark mono disc must be >= 4.5:1',
        );
      }
    });
  });

  group('AppIconSettingsPage UI', () {
    testWidgets('全 6 デザイン × 12 色の選択とデフォルト復帰・ダーク時 mono 白内抜きが動作する', (
      tester,
    ) async {
      final fake = _FakeAppIconService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appIconServiceProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: buildYtmDarkTheme(accent: AppAccentColorOption.sunset),
            home: const Scaffold(body: AppIconSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_app_icon_page')), findsOneWidget);
      // 先頭に Candy (ytm) + Sunset が並び、透過 previews を参照する
      final sunsetTile = find.byKey(
        const Key('app_icon_option_kotone_ytm_sunset'),
      );
      expect(sunsetTile, findsOneWidget);
      final sunsetImg = tester.widget<Image>(
        find.descendant(of: sunsetTile, matching: find.byType(Image)).first,
      );
      expect(
        (sunsetImg.image as AssetImage).assetName,
        'assets/icons/previews/ytm_sunset.png',
      );

      // ダークテーマ時のディスク系 mono は白内抜き版を参照する
      final monoTile = find.byKey(const Key('app_icon_option_kotone_ytm_mono'));
      expect(monoTile, findsOneWidget);
      final monoImg = tester.widget<Image>(
        find.descendant(of: monoTile, matching: find.byType(Image)).first,
      );
      expect(
        (monoImg.image as AssetImage).assetName,
        'assets/icons/in_app_white/ytm_mono.png',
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

    testWidgets('先頭の選択肢はカード左端+12から並ぶ', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = _FakeAppIconService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appIconServiceProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: buildYtmDarkTheme(accent: AppAccentColorOption.sunset),
            home: const Scaffold(body: AppIconSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final first = find.byKey(const Key('app_icon_option_kotone_ytm_sunset'));
      expect(first, findsOneWidget);
      final card = tester.getRect(
        find.ancestor(of: first, matching: find.byType(SettingsGroup)),
      );
      expect(tester.getRect(first).left, closeTo(card.left + 12, 0.01));
      final cardMaterial = tester.getRect(
        find.ancestor(of: first, matching: find.byType(Material)).first,
      );
      expect(cardMaterial.width, closeTo(card.width, 0.01));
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
