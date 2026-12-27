import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../lyrics/presentation/providers/lyrics_providers.dart';

/// 端末の発熱段階（プラットフォーム共通の正規化表現）。
///
/// iOS の `ProcessInfo.thermalState`（nominal / fair / serious / critical）と
/// Android の `PowerManager.getCurrentThermalStatus()`
/// （NONE / LIGHT / MODERATE / SEVERE / CRITICAL / EMERGENCY / SHUTDOWN）を
/// この 5 段階へ写す。Android の MODERATE は [fair]、SEVERE は [serious]、
/// CRITICAL 以上は [critical] とする。
enum ThermalLevel {
  unknown,
  nominal,
  fair,
  serious,
  critical;

  /// ネイティブ側から送られる整数コード（0=unknown … 4=critical）。
  static ThermalLevel fromCode(Object? code) {
    return switch (code) {
      1 => ThermalLevel.nominal,
      2 => ThermalLevel.fair,
      3 => ThermalLevel.serious,
      4 => ThermalLevel.critical,
      _ => ThermalLevel.unknown,
    };
  }

  bool get isHot =>
      this == ThermalLevel.serious || this == ThermalLevel.critical;

  bool get isCooled =>
      this == ThermalLevel.nominal || this == ThermalLevel.fair;
}

/// 充電状態と発熱段階のスナップショット。
///
/// [charging] が null の場合は検知できない環境（Web・デスクトップ・
/// ネイティブ未対応・取得失敗）を表し、自動省電力は働かない。
class DevicePowerState {
  const DevicePowerState({
    this.charging,
    this.thermalLevel = ThermalLevel.unknown,
  });

  static const DevicePowerState unknown = DevicePowerState();

  final bool? charging;
  final ThermalLevel thermalLevel;

  factory DevicePowerState.fromMap(Object? raw) {
    if (raw is! Map) return unknown;
    final charging = raw['charging'];
    return DevicePowerState(
      charging: charging is bool ? charging : null,
      thermalLevel: ThermalLevel.fromCode(raw['thermalLevel']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DevicePowerState &&
      other.charging == charging &&
      other.thermalLevel == thermalLevel;

  @override
  int get hashCode => Object.hash(charging, thermalLevel);

  @override
  String toString() =>
      'DevicePowerState(charging: $charging, thermal: $thermalLevel)';
}

/// 自動省電力の入切判定（ヒステリシス付き）。
///
/// 入る条件は「充電中かつ発熱段階が serious 以上」。一度入ったら、
/// 充電が終わるか発熱段階が fair 以下へ下がるまで維持し、境界付近で
/// 入切を繰り返さない。検知できない（charging が null、または
/// thermalLevel が unknown）場合は現状維持ではなく安全側として切る
/// （常時対策は別途効いているため、誤って省電力に固定しない）。
bool nextAutoLowPower({
  required bool current,
  required bool enabled,
  required DevicePowerState power,
}) {
  if (!enabled) return false;
  final charging = power.charging;
  if (charging == null || power.thermalLevel == ThermalLevel.unknown) {
    return false;
  }
  if (!charging) return false;
  if (power.thermalLevel.isHot) return true;
  if (power.thermalLevel.isCooled) return false;
  return current;
}

/// 充電・発熱状態の取得元。
abstract class DevicePowerService {
  Future<DevicePowerState> currentState();
  Stream<DevicePowerState> get states;
}

/// MethodChannel / EventChannel 経由のネイティブ実装。
///
/// iOS は `UIDevice.batteryState` と `ProcessInfo.thermalState`、
/// Android はバッテリー Intent と `PowerManager` の thermal status を使う。
/// Web・デスクトップ・チャンネル未登録環境では [DevicePowerState.unknown]
/// を返し、自動省電力は働かない（常時対策のみ）。
class MethodChannelDevicePowerService implements DevicePowerService {
  const MethodChannelDevicePowerService();

  static const MethodChannel _methodChannel = MethodChannel(
    'ytm_lyrics_ios/device_power',
  );
  static const EventChannel _eventChannel = EventChannel(
    'ytm_lyrics_ios/device_power_events',
  );

  bool get _isMobileNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  Future<bool> _hasNativeChannel() async {
    if (!_isMobileNative) return false;
    try {
      await _methodChannel.invokeMethod<Object?>('getState');
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return true;
    } catch (_) {
      // Uninitialized binding in headless unit tests.
      return false;
    }
  }

  @override
  Future<DevicePowerState> currentState() async {
    if (!_isMobileNative) return DevicePowerState.unknown;
    try {
      final raw = await _methodChannel.invokeMethod<Object?>('getState');
      return DevicePowerState.fromMap(raw);
    } on PlatformException {
      return DevicePowerState.unknown;
    } on MissingPluginException {
      return DevicePowerState.unknown;
    } catch (_) {
      return DevicePowerState.unknown;
    }
  }

  @override
  Stream<DevicePowerState> get states async* {
    if (!await _hasNativeChannel()) return;
    yield* _eventChannel
        .receiveBroadcastStream()
        .map(DevicePowerState.fromMap)
        .handleError((Object _) {});
  }
}

final devicePowerServiceProvider = Provider<DevicePowerService>(
  (ref) => const MethodChannelDevicePowerService(),
);

/// 「充電中かつ発熱時に自動で省電力にする」設定（既定 ON）。
class AutoLowPowerSettingNotifier extends Notifier<bool> {
  static const String prefKey = 'thermal_auto_low_power_v1';

  bool _userChanged = false;

  @override
  bool build() {
    unawaited(_loadPrefs());
    return true;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      state = prefs.getBool(prefKey) ?? true;
    } catch (_) {}
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setEnabled(bool enabled) async {
    _userChanged = true;
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {}
  }
}

final autoLowPowerSettingProvider =
    NotifierProvider<AutoLowPowerSettingNotifier, bool>(
      AutoLowPowerSettingNotifier.new,
    );

/// 直近の充電・発熱状態（設定画面の状態表示用）。
final devicePowerStateProvider =
    NotifierProvider<DevicePowerStateNotifier, DevicePowerState>(
      DevicePowerStateNotifier.new,
    );

class DevicePowerStateNotifier extends Notifier<DevicePowerState> {
  StreamSubscription<DevicePowerState>? _sub;

  /// ストリームから新しい状態を受け取ったか。初期取得（currentState）が
  /// ストリームの新しい状態より遅れて返っても上書きしないための印。
  bool _streamReceived = false;

  @override
  DevicePowerState build() {
    final service = ref.watch(devicePowerServiceProvider);
    _sub?.cancel();
    _streamReceived = false;
    _sub = service.states.listen((next) {
      _streamReceived = true;
      if (ref.mounted && next != state) state = next;
    });
    ref.onDispose(() => unawaited(_sub?.cancel()));
    unawaited(
      service.currentState().then((initial) {
        if (ref.mounted && !_streamReceived && initial != state) {
          state = initial;
        }
      }),
    );
    return DevicePowerState.unknown;
  }

  @visibleForTesting
  void debugSetState(DevicePowerState next) => state = next;
}

/// 自動省電力が現在効いているか。
final thermalAutoLowPowerProvider =
    NotifierProvider<ThermalAutoLowPowerNotifier, bool>(
      ThermalAutoLowPowerNotifier.new,
    );

class ThermalAutoLowPowerNotifier extends Notifier<bool> {
  @override
  bool build() {
    final enabled = ref.watch(autoLowPowerSettingProvider);
    final power = ref.watch(devicePowerStateProvider);
    // build のたびに前回状態を起点に判定し、ヒステリシスを保つ。
    // 初回は state 未初期化のため false から始める。
    final current = _last ?? false;
    final next = nextAutoLowPower(
      current: current,
      enabled: enabled,
      power: power,
    );
    _last = next;
    return next;
  }

  bool? _last;
}

/// 発熱時の自動省電力だけで省電力になっているか（#95）。
///
/// 手動省電力が ON のときは利用者が自覚しているため false（表示しない）。
/// ミニプレイヤーの小さな表示に使う。
final thermalLowPowerIndicatorProvider = Provider<bool>((ref) {
  final manual = ref.watch(
    lyricsSettingsProvider.select((s) => s.lowPowerMode),
  );
  if (manual) return false;
  return ref.watch(thermalAutoLowPowerProvider);
});

/// 手動省電力と自動省電力を合わせた、描画側が参照する実効省電力。
///
/// 設定画面と…シートの切替は手動値（[LyricsSettingsState.lowPowerMode]）を
/// そのまま表示・操作し、描画側だけがこの実効値を見る。
final effectiveLowPowerProvider = Provider<bool>((ref) {
  final manual = ref.watch(
    lyricsSettingsProvider.select((s) => s.lowPowerMode),
  );
  if (manual) return true;
  return ref.watch(thermalAutoLowPowerProvider);
});
