import 'dart:io';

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

  test('全 35 種のアイコンバリエーション定義とプレビュー画像ファイルが存在する', () {
    expect(AppIconVariant.all.length, 35);
    for (final variant in AppIconVariant.all) {
      final file = File(variant.previewAssetPath);
      expect(
        file.existsSync(),
        isTrue,
        reason: 'Missing preview asset: ${variant.previewAssetPath}',
      );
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
      AppIconVariant.defaultVariant.previewAssetPath,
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

    expect(currentImageAsset(const Key('badge_live')), ocean.previewAssetPath);

    await container
        .read(appIconProvider.notifier)
        .selectVariant(AppIconVariant.defaultVariant);
    await tester.pumpAndSettle();

    expect(
      currentImageAsset(const Key('badge_live')),
      AppIconVariant.defaultVariant.previewAssetPath,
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
    expect((homeImg.image as AssetImage).assetName, violet.previewAssetPath);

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
    expect((aboutImg.image as AssetImage).assetName, violet.previewAssetPath);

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
    expect(
      (settingsImg.image as AssetImage).assetName,
      violet.previewAssetPath,
    );
  });
}
