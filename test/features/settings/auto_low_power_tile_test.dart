import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _FixedDevicePowerService implements DevicePowerService {
  const _FixedDevicePowerService(this.power);

  final DevicePowerState power;

  @override
  Future<DevicePowerState> currentState() async => power;

  @override
  Stream<DevicePowerState> get states => const Stream.empty();
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  Future<void> expectSubtitle(
    WidgetTester tester,
    DevicePowerState power,
    String subtitle,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          devicePowerServiceProvider.overrideWithValue(
            _FixedDevicePowerService(power),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: buildYtmDarkTheme(),
          localizationsDelegates: kAppLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: DisplaySettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('settings_auto_low_power_switch'));
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(of: tile, matching: find.text(subtitle)),
      findsOneWidget,
      reason: '$power',
    );
  }

  testWidgets('an unknown charging state is not reported as unavailable', (
    tester,
  ) async {
    await expectSubtitle(
      tester,
      const DevicePowerState(thermalLevel: ThermalLevel.nominal),
      l10n.settingsAutoLowPowerSubtitle,
    );
    await expectSubtitle(
      tester,
      const DevicePowerState(thermalLevel: ThermalLevel.serious),
      l10n.settingsAutoLowPowerActiveSubtitle,
    );
  });

  testWidgets('an unknown thermal level is reported as unavailable', (
    tester,
  ) async {
    await expectSubtitle(
      tester,
      const DevicePowerState(charging: true),
      l10n.settingsAutoLowPowerUnsupportedSubtitle,
    );
  });
}
