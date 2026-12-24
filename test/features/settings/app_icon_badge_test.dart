import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('全 72 種のアイコンバリエーション定義とプレビュー画像ファイルが存在する', () {
    expect(AppIconVariant.all.length, 72);
    expect(
      AppIconVariant.defaultVariant.inAppAssetPath,
      'assets/icons/in_app/ytm_sunset.png',
    );
    expect(
      AppIconBadge.fallbackAssetPath,
      AppIconVariant.defaultVariant.inAppAssetPath,
    );
    for (final variant in AppIconVariant.all) {
      final file = File(variant.previewAssetPath);
      expect(
        file.existsSync(),
        isTrue,
        reason: 'Missing preview asset: ${variant.previewAssetPath}',
      );
      final inApp = File(variant.inAppAssetPath);
      expect(
        inApp.existsSync(),
        isTrue,
        reason: 'Missing in-app asset: ${variant.inAppAssetPath}',
      );
    }
  });

  test('アプリ内表示用アイコンは背景が透過になっている', () async {
    for (final variant in AppIconVariant.all) {
      final bytes = await File(variant.inAppAssetPath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      // 四隅（背景）は完全透過。
      final width = frame.image.width;
      final height = frame.image.height;
      for (final (x, y) in [
        (0, 0),
        (width - 1, 0),
        (0, height - 1),
        (width - 1, height - 1),
      ]) {
        expect(
          data!.getUint8((y * width + x) * 4 + 3),
          0,
          reason: '${variant.inAppAssetPath} corner ($x, $y)',
        );
      }
      frame.image.dispose();
      codec.dispose();
    }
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
