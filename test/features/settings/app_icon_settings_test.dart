import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';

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
    test('全 35 バリエーションの ID とネイティブ名が一意かつ整合する', () {
      expect(AppIconVariant.all.length, 35);
      final ids = AppIconVariant.all.map((v) => v.id).toSet();
      expect(ids.length, 35);
      expect(AppIconVariant.defaultVariant.isDefault, isTrue);
      expect(AppIconVariant.defaultVariant.nativeIconName, isNull);

      const oceanA = AppIconVariant(
        style: AppIconStyle.a,
        color: AppIconColor.ocean,
      );
      expect(oceanA.id, 'kotone_a_ocean');
      expect(oceanA.nativeIconName, 'kotone_a_ocean');
      expect(AppIconVariant.fromNativeName('kotone_a_ocean'), oceanA);
      const flatRose = AppIconVariant(
        style: AppIconStyle.ytmFlat,
        color: AppIconColor.rose,
      );
      expect(flatRose.id, 'kotone_ytm_flat_rose');
      expect(
        flatRose.previewAssetPath,
        'assets/icons/previews/ytm_flat_rose.png',
      );
      expect(AppIconVariant.fromNativeName('kotone_ytm_flat_rose'), flatRose);
      expect(
        AppIconVariant.fromNativeName(null),
        AppIconVariant.defaultVariant,
      );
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
        style: AppIconStyle.ytm,
        color: AppIconColor.emerald,
      );
      final ok = await container
          .read(appIconProvider.notifier)
          .selectVariant(next);
      expect(ok, isTrue);
      expect(fake.setCalls, ['kotone_ytm_emerald']);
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

  group('AppIconSettingsPage UI', () {
    testWidgets('全 4 デザイン × 7 色の選択とデフォルト復帰が動作する', (tester) async {
      final fake = _FakeAppIconService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appIconServiceProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: Scaffold(body: AppIconSettingsPage())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_app_icon_page')), findsOneWidget);
      expect(
        find.byKey(const Key('app_icon_option_kotone_current_rose')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('app_icon_option_kotone_a_ocean')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('app_icon_option_kotone_a_ocean')));
      await tester.pumpAndSettle();

      expect(fake.setCalls, ['kotone_a_ocean']);

      final resetFinder = find.byKey(const Key('settings_app_icon_reset_btn'));
      await tester.dragUntilVisible(
        resetFinder,
        find.byType(Scrollable).first,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      await tester.tap(resetFinder);
      await tester.pumpAndSettle();

      expect(fake.setCalls, ['kotone_a_ocean', null]);
    });
  });
}
