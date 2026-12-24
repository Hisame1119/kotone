import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/widgets/app_icon_badge.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';

class _FakeAppIconService implements AppIconService {
  String? currentName;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<String?> getCurrentIconName() async => currentName;

  @override
  Future<void> setIconName(String? iconName) async {
    currentName = iconName;
  }
}

Future<({int width, int height, Uint8List rgba})> _decodeRgba(
  String path,
) async {
  final bytes = await File(path).readAsBytes();
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final width = frame.image.width;
  final height = frame.image.height;
  final copy = Uint8List.fromList(data!.buffer.asUint8List());
  frame.image.dispose();
  codec.dispose();
  return (width: width, height: height, rgba: copy);
}

int _alphaAt(Uint8List rgba, int width, int x, int y) =>
    rgba[(y * width + x) * 4 + 3];

int _lumaAt(Uint8List rgba, int width, int x, int y) {
  final i = (y * width + x) * 4;
  return (0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2]).round();
}

double _ringRadius1024(AppIconStyle style) => switch (style) {
  AppIconStyle.ytm => 202.5,
  AppIconStyle.ytmIos => 232.0,
  AppIconStyle.ytmFlat => 228.0,
  _ => 0.0,
};

List<(int, int)> _ringSamplePoints(int size, AppIconStyle style) {
  final r = _ringRadius1024(style) / 1024.0 * size;
  final c = size / 2.0;
  return [
    for (var deg = 0; deg < 360; deg += 30)
      (
        (c + r * math.cos(deg * math.pi / 180.0)).round(),
        (c + r * math.sin(deg * math.pi / 180.0)).round(),
      ),
  ];
}

List<(int, int)> _triangleSamplePoints(int size) {
  // 9 interior points strictly inside the play triangle (x in ~465..555, y in ~480..544 on 1024)
  const pts1024 = [
    (512, 512),
    (472, 472),
    (472, 512),
    (472, 552),
    (496, 488),
    (496, 536),
    (528, 502),
    (528, 522),
    (552, 512),
  ];
  return [
    for (final (x, y) in pts1024)
      ((x / 1024.0 * size).round(), (y / 1024.0 * size).round()),
  ];
}

List<(int, int)> _discBodySamplePoints(int size) {
  final r = 310.0 / 1024.0 * size;
  final c = size / 2.0;
  return [
    for (var deg = 0; deg < 360; deg += 45)
      (
        (c + r * math.cos(deg * math.pi / 180.0)).round(),
        (c + r * math.sin(deg * math.pi / 180.0)).round(),
      ),
  ];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('全 72 種の previews / in_app / in_app_white と branding 両版が存在する', () {
    expect(AppIconVariant.all.length, 72);
    expect(
      AppIconVariant.defaultVariant.inAppAssetPath,
      'assets/icons/in_app/ytm_sunset.png',
    );
    expect(
      AppIconVariant.defaultVariant.inAppWhiteAssetPath,
      'assets/icons/in_app_white/ytm_sunset.png',
    );
    expect(
      AppIconBadge.fallbackAssetPath,
      AppIconVariant.defaultVariant.inAppAssetPath,
    );
    expect(
      AppIconBadge.fallbackWhiteAssetPath,
      AppIconVariant.defaultVariant.inAppWhiteAssetPath,
    );
    expect(File('assets/branding/app_icon.png').existsSync(), isTrue);
    expect(File('assets/branding/app_icon_white.png').existsSync(), isTrue);

    for (final variant in AppIconVariant.all) {
      expect(
        File(variant.previewAssetPath).existsSync(),
        isTrue,
        reason: 'Missing preview asset: ${variant.previewAssetPath}',
      );
      expect(
        File(variant.inAppAssetPath).existsSync(),
        isTrue,
        reason: 'Missing in-app asset: ${variant.inAppAssetPath}',
      );
      expect(
        File(variant.inAppWhiteAssetPath).existsSync(),
        isTrue,
        reason: 'Missing in-app white asset: ${variant.inAppWhiteAssetPath}',
      );
    }
  });

  test(
    '全 72 種の previews / in_app / in_app_white と branding の四隅は完全透過（alpha == 0）',
    () async {
      final paths = <String>[
        'assets/branding/app_icon.png',
        'assets/branding/app_icon_white.png',
        for (final variant in AppIconVariant.all) ...[
          variant.previewAssetPath,
          variant.inAppAssetPath,
          variant.inAppWhiteAssetPath,
        ],
      ];
      for (final path in paths) {
        final img = await _decodeRgba(path);
        for (final (x, y) in [
          (0, 0),
          (img.width - 1, 0),
          (0, img.height - 1),
          (img.width - 1, img.height - 1),
        ]) {
          expect(
            _alphaAt(img.rgba, img.width, x, y),
            0,
            reason: '$path corner ($x, $y) must be transparent',
          );
        }
      }
    },
  );

  test('ディスク 3 系統（ytm / ytm_ios / ytm_flat）の cutout 版はリング 12 点・三角 9 点すべて完全透過、white_inner 版はすべて不透明白', () async {
    final discVariants = AppIconVariant.all
        .where((v) => v.isDiscStyle)
        .toList();
    expect(discVariants.length, 36);

    for (final variant in discVariants) {
      // cutout (in_app & previews)
      for (final path in [variant.inAppAssetPath, variant.previewAssetPath]) {
        final img = await _decodeRgba(path);
        for (final (x, y) in _ringSamplePoints(img.width, variant.style)) {
          expect(
            _alphaAt(img.rgba, img.width, x, y),
            0,
            reason: '$path ring ($x, $y) must be cutout alpha==0',
          );
        }
        for (final (x, y) in _triangleSamplePoints(img.width)) {
          expect(
            _alphaAt(img.rgba, img.width, x, y),
            0,
            reason: '$path triangle ($x, $y) must be cutout alpha==0',
          );
        }
        for (final (x, y) in _discBodySamplePoints(img.width)) {
          expect(
            _alphaAt(img.rgba, img.width, x, y),
            255,
            reason: '$path disc body ($x, $y) must be opaque',
          );
        }
      }

      // white_inner (in_app_white)
      final whiteImg = await _decodeRgba(variant.inAppWhiteAssetPath);
      for (final (x, y) in [
        ..._ringSamplePoints(whiteImg.width, variant.style),
        ..._triangleSamplePoints(whiteImg.width),
      ]) {
        expect(
          _alphaAt(whiteImg.rgba, whiteImg.width, x, y),
          255,
          reason: '${variant.inAppWhiteAssetPath} ($x, $y) must be opaque',
        );
        expect(
          _lumaAt(whiteImg.rgba, whiteImg.width, x, y),
          greaterThan(240),
          reason: '${variant.inAppWhiteAssetPath} ($x, $y) must be white',
        );
      }
    }

    // branding 両版も同一条件で検証
    final brandCutout = await _decodeRgba('assets/branding/app_icon.png');
    for (final (x, y) in [
      ..._ringSamplePoints(brandCutout.width, AppIconStyle.ytm),
      ..._triangleSamplePoints(brandCutout.width),
    ]) {
      expect(_alphaAt(brandCutout.rgba, brandCutout.width, x, y), 0);
    }
    final brandWhite = await _decodeRgba('assets/branding/app_icon_white.png');
    for (final (x, y) in [
      ..._ringSamplePoints(brandWhite.width, AppIconStyle.ytm),
      ..._triangleSamplePoints(brandWhite.width),
    ]) {
      expect(_alphaAt(brandWhite.rgba, brandWhite.width, x, y), 255);
      expect(
        _lumaAt(brandWhite.rgba, brandWhite.width, x, y),
        greaterThan(240),
      );
    }
  });

  testWidgets('AppIconBadge はライト/ダーク時の mono 保護と preferWhiteInner を正しく切り替える', (
    tester,
  ) async {
    const monoCandy = AppIconVariant(
      style: AppIconStyle.ytm,
      color: AppIconColor.mono,
    );
    const sunsetCandy = AppIconVariant.defaultVariant;

    String assetOf(Key key) {
      final img = tester.widget<Image>(
        find
            .descendant(of: find.byKey(key), matching: find.byType(Image))
            .first,
      );
      return (img.image as AssetImage).assetName;
    }

    // Light theme: mono uses cutout, preferWhiteInner uses white_inner
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildYtmLightTheme(accent: AppAccentColorOption.sunset),
          home: const Scaffold(
            body: Column(
              children: [
                AppIconBadge(
                  key: Key('mono_light'),
                  size: 32,
                  variantOverride: monoCandy,
                ),
                AppIconBadge(
                  key: Key('sunset_white_forced'),
                  size: 32,
                  variantOverride: sunsetCandy,
                  preferWhiteInner: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      assetOf(const Key('mono_light')),
      'assets/icons/in_app/ytm_mono.png',
    );
    expect(
      assetOf(const Key('sunset_white_forced')),
      'assets/icons/in_app_white/ytm_sunset.png',
    );

    // Dark theme: mono automatically switches to white_inner; sunset stays cutout
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildYtmDarkTheme(accent: AppAccentColorOption.sunset),
          home: const Scaffold(
            body: Column(
              children: [
                AppIconBadge(
                  key: Key('mono_dark'),
                  size: 32,
                  variantOverride: monoCandy,
                ),
                AppIconBadge(
                  key: Key('sunset_dark'),
                  size: 32,
                  variantOverride: sunsetCandy,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      assetOf(const Key('mono_dark')),
      'assets/icons/in_app_white/ytm_mono.png',
    );
    expect(
      assetOf(const Key('sunset_dark')),
      'assets/icons/in_app/ytm_sunset.png',
    );
  });

  testWidgets('AppIconBadge は選択アイコン変更に即時連動し、欠損パスでもクラッシュしない', (tester) async {
    final service = _FakeAppIconService();
    final container = ProviderContainer(
      overrides: [appIconServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                AppIconBadge(key: Key('badge_live'), size: 28),
                AppIconBadge(
                  key: Key('badge_missing'),
                  size: 28,
                  assetPathOverride: 'assets/icons/previews/does_not_exist.png',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    String currentImageAsset(Key key) {
      final img = tester.widget<Image>(
        find
            .descendant(of: find.byKey(key), matching: find.byType(Image))
            .first,
      );
      return (img.image as AssetImage).assetName;
    }

    expect(
      currentImageAsset(const Key('badge_live')),
      AppIconVariant.defaultVariant.inAppAssetPath,
    );

    const ocean = AppIconVariant(
      style: AppIconStyle.ytm,
      color: AppIconColor.ocean,
    );
    final ok = await container
        .read(appIconProvider.notifier)
        .selectVariant(ocean);
    expect(ok, isTrue);
    await tester.pumpAndSettle();

    expect(currentImageAsset(const Key('badge_live')), ocean.inAppAssetPath);

    await container
        .read(appIconProvider.notifier)
        .selectVariant(AppIconVariant.defaultVariant);
    await tester.pumpAndSettle();

    expect(
      currentImageAsset(const Key('badge_live')),
      AppIconVariant.defaultVariant.inAppAssetPath,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ホーム画面タイトル横・About・外観設定のアイコンが変更に即時連動する', (tester) async {
    final service = _FakeAppIconService();
    final container = ProviderContainer(
      overrides: [appIconServiceProvider.overrideWithValue(service)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('home_brand_app_icon')), findsOneWidget);

    const violet = AppIconVariant(
      style: AppIconStyle.k3,
      color: AppIconColor.violet,
    );
    await container.read(appIconProvider.notifier).selectVariant(violet);
    await tester.pump();

    final homeImg = tester.widget<Image>(
      find
          .descendant(
            of: find.byKey(const Key('home_brand_app_icon')),
            matching: find.byType(Image),
          )
          .first,
    );
    expect((homeImg.image as AssetImage).assetName, violet.inAppAssetPath);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AboutSettingsPage())),
      ),
    );
    await tester.pump();
    final aboutImg = tester.widget<Image>(
      find
          .descendant(
            of: find.byKey(const Key('about_brand_app_icon')),
            matching: find.byType(Image),
          )
          .first,
    );
    expect((aboutImg.image as AssetImage).assetName, violet.inAppAssetPath);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: DisplaySettingsPage())),
      ),
    );
    await tester.pump();
    final settingsImg = tester.widget<Image>(
      find
          .descendant(
            of: find.byKey(const Key('settings_app_icon_preview_badge')),
            matching: find.byType(Image),
          )
          .first,
    );
    expect((settingsImg.image as AssetImage).assetName, violet.inAppAssetPath);
  });
}
