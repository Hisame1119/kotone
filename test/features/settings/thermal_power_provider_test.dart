import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';

class _FakeDevicePowerService implements DevicePowerService {
  _FakeDevicePowerService(this.initial, {this.initialFuture});

  DevicePowerState initial;
  final Future<DevicePowerState>? initialFuture;
  final StreamController<DevicePowerState> controller =
      StreamController<DevicePowerState>.broadcast();

  @override
  Future<DevicePowerState> currentState() =>
      initialFuture ?? Future.value(initial);

  @override
  Stream<DevicePowerState> get states => controller.stream;
}

DevicePowerState _power({bool? charging, required ThermalLevel level}) =>
    DevicePowerState(charging: charging, thermalLevel: level);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('shouldAutoLowPower needs the setting on and a serious level', () {
    for (final level in ThermalLevel.values) {
      expect(
        shouldAutoLowPower(enabled: true, thermalLevel: level),
        level == ThermalLevel.serious || level == ThermalLevel.critical,
        reason: '$level',
      );
      expect(
        shouldAutoLowPower(enabled: false, thermalLevel: level),
        isFalse,
        reason: '$level with the setting off',
      );
    }
  });

  group('DevicePowerState.fromMap', () {
    test('ネイティブのマップを正規化する', () {
      expect(
        DevicePowerState.fromMap({'charging': true, 'thermalLevel': 3}),
        _power(charging: true, level: ThermalLevel.serious),
      );
      expect(
        DevicePowerState.fromMap({'thermalLevel': 1}),
        _power(charging: null, level: ThermalLevel.nominal),
      );
      expect(DevicePowerState.fromMap(null), DevicePowerState.unknown);
      expect(
        DevicePowerState.fromMap({'charging': 'yes', 'thermalLevel': 99}),
        DevicePowerState.unknown,
      );
    });
  });

  group('provider 配線', () {
    test('充電中の発熱で実効省電力になり、冷めたら戻る', () async {
      SharedPreferences.setMockInitialValues({});
      final service = _FakeDevicePowerService(
        _power(charging: true, level: ThermalLevel.nominal),
      );
      addTearDown(service.controller.close);
      final container = ProviderContainer(
        overrides: [devicePowerServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      expect(container.read(effectiveLowPowerProvider), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(effectiveLowPowerProvider), isFalse);

      service.controller.add(
        _power(charging: true, level: ThermalLevel.serious),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(thermalAutoLowPowerProvider), isTrue);
      expect(container.read(effectiveLowPowerProvider), isTrue);
      // 手動値は変わらない。
      expect(container.read(lyricsSettingsProvider).lowPowerMode, isFalse);

      service.controller.add(_power(charging: true, level: ThermalLevel.fair));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(effectiveLowPowerProvider), isFalse);
    });

    test('engages at serious or above whatever the charging state', () async {
      for (final charging in [true, false, null]) {
        for (final level in ThermalLevel.values) {
          SharedPreferences.setMockInitialValues({});
          final service = _FakeDevicePowerService(
            _power(charging: charging, level: level),
          );
          addTearDown(service.controller.close);
          final container = ProviderContainer(
            overrides: [devicePowerServiceProvider.overrideWithValue(service)],
          );
          addTearDown(container.dispose);

          container.read(effectiveLowPowerProvider);
          await Future<void>.delayed(Duration.zero);
          expect(
            container.read(effectiveLowPowerProvider),
            level.isHot,
            reason: 'charging: $charging, $level',
          );
        }
      }
    });

    test('plugging in or out does not toggle it until it cools down', () async {
      SharedPreferences.setMockInitialValues({});
      final service = _FakeDevicePowerService(
        _power(charging: false, level: ThermalLevel.nominal),
      );
      addTearDown(service.controller.close);
      final container = ProviderContainer(
        overrides: [devicePowerServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);
      final changes = <bool>[];
      container.listen(
        thermalAutoLowPowerProvider,
        (_, next) => changes.add(next),
      );
      await Future<void>.delayed(Duration.zero);

      for (final power in [
        _power(charging: false, level: ThermalLevel.serious),
        _power(charging: true, level: ThermalLevel.serious),
        _power(charging: null, level: ThermalLevel.critical),
        _power(charging: false, level: ThermalLevel.serious),
      ]) {
        service.controller.add(power);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(thermalAutoLowPowerProvider), isTrue);
      }
      expect(changes, [true]);

      service.controller.add(_power(charging: true, level: ThermalLevel.fair));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(thermalAutoLowPowerProvider), isFalse);
      expect(changes, [true, false]);
    });

    test('初期取得が遅れてもストリームの新しい状態を上書きしない', () async {
      SharedPreferences.setMockInitialValues({});
      final initialCompleter = Completer<DevicePowerState>();
      final service = _FakeDevicePowerService(
        DevicePowerState.unknown,
        initialFuture: initialCompleter.future,
      );
      addTearDown(service.controller.close);
      final container = ProviderContainer(
        overrides: [devicePowerServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      container.read(devicePowerStateProvider);
      service.controller.add(
        _power(charging: true, level: ThermalLevel.serious),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(thermalAutoLowPowerProvider), isTrue);

      // 古い初期状態が後から返っても巻き戻らない。
      initialCompleter.complete(
        _power(charging: true, level: ThermalLevel.nominal),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(devicePowerStateProvider).thermalLevel,
        ThermalLevel.serious,
      );
      expect(container.read(thermalAutoLowPowerProvider), isTrue);
    });

    test('自動省電力を OFF にすると発熱中でも働かない', () async {
      SharedPreferences.setMockInitialValues({
        AutoLowPowerSettingNotifier.prefKey: false,
      });
      final service = _FakeDevicePowerService(
        _power(charging: true, level: ThermalLevel.critical),
      );
      addTearDown(service.controller.close);
      final container = ProviderContainer(
        overrides: [devicePowerServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      container.read(autoLowPowerSettingProvider);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(autoLowPowerSettingProvider), isFalse);
      expect(container.read(effectiveLowPowerProvider), isFalse);
    });

    test('手動省電力は自動の状態によらず実効になる', () async {
      SharedPreferences.setMockInitialValues({
        LyricsSettingsNotifier.lowPowerKey: true,
      });
      final service = _FakeDevicePowerService(DevicePowerState.unknown);
      addTearDown(service.controller.close);
      final container = ProviderContainer(
        overrides: [devicePowerServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      container.read(lyricsSettingsProvider);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(effectiveLowPowerProvider), isTrue);
    });

    test('自動省電力設定は既定 ON で保存される', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(autoLowPowerSettingProvider), isTrue);
      await container
          .read(autoLowPowerSettingProvider.notifier)
          .setEnabled(false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AutoLowPowerSettingNotifier.prefKey), isFalse);
    });
  });
}
