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

  group('nextAutoLowPower', () {
    test('充電中かつ serious 以上で入る', () {
      for (final level in [ThermalLevel.serious, ThermalLevel.critical]) {
        expect(
          nextAutoLowPower(
            current: false,
            enabled: true,
            power: _power(charging: true, level: level),
          ),
          isTrue,
        );
      }
    });

    test('充電中でも fair 以下では入らない', () {
      for (final level in [ThermalLevel.nominal, ThermalLevel.fair]) {
        expect(
          nextAutoLowPower(
            current: false,
            enabled: true,
            power: _power(charging: true, level: level),
          ),
          isFalse,
        );
      }
    });

    test('非充電では発熱していても入らない', () {
      expect(
        nextAutoLowPower(
          current: false,
          enabled: true,
          power: _power(charging: false, level: ThermalLevel.critical),
        ),
        isFalse,
      );
    });

    test('設定 OFF では入らない', () {
      expect(
        nextAutoLowPower(
          current: true,
          enabled: false,
          power: _power(charging: true, level: ThermalLevel.critical),
        ),
        isFalse,
      );
    });

    test('検知できない環境では働かない', () {
      expect(
        nextAutoLowPower(
          current: true,
          enabled: true,
          power: DevicePowerState.unknown,
        ),
        isFalse,
      );
      expect(
        nextAutoLowPower(
          current: true,
          enabled: true,
          power: _power(charging: true, level: ThermalLevel.unknown),
        ),
        isFalse,
      );
    });

    test('一度入ったら fair 以下へ下がるか充電終了まで維持する', () {
      // serious のまま維持。
      expect(
        nextAutoLowPower(
          current: true,
          enabled: true,
          power: _power(charging: true, level: ThermalLevel.serious),
        ),
        isTrue,
      );
      // fair まで下がったら切れる。
      expect(
        nextAutoLowPower(
          current: true,
          enabled: true,
          power: _power(charging: true, level: ThermalLevel.fair),
        ),
        isFalse,
      );
      // 充電が終わったら切れる。
      expect(
        nextAutoLowPower(
          current: true,
          enabled: true,
          power: _power(charging: false, level: ThermalLevel.serious),
        ),
        isFalse,
      );
    });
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
