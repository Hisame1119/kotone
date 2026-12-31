import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        defaultTargetPlatform,
        immutable,
        kIsWeb,
        visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../diagnostics/device_log.dart';

/// Current network path classification used for smart downloads.
enum NetworkStatus {
  /// Waiting for the platform to report the initial network path.
  checking,

  /// Connected over an unmetered network (standard Wi-Fi or wired Ethernet).
  unmetered,

  /// Connected over a metered network (cellular data or metered Wi-Fi such as
  /// personal hotspot / tethering).
  metered,

  /// No active network path.
  offline,

  /// Platform cannot classify network meteredness (web, desktop, or missing
  /// native channel). Smart download Wi-Fi restriction does not apply.
  unsupported;

  /// Parses the value emitted over the native event channel (Android string or
  /// structured iOS `NWPathMonitor` snapshot map). Returns null when unrecognized.
  static NetworkStatus? fromWireValue(Object? raw) {
    if (raw is Map<Object?, Object?>) {
      final sample = IosNetworkPathSample.fromWireMap(raw);
      return sample == null ? null : classifyIosNetworkPath(sample);
    }
    return switch (raw) {
      'unmetered' => NetworkStatus.unmetered,
      'metered' => NetworkStatus.metered,
      'offline' => NetworkStatus.offline,
      'unsupported' => NetworkStatus.unsupported,
      _ => null,
    };
  }
}

/// Non-sensitive snapshot of a single iOS `NWPathMonitor` path.
@immutable
class IosPathSnapshot {
  const IosPathSnapshot({
    this.satisfied = true,
    this.primary = 'none',
    this.wifi = false,
    this.cellular = false,
    this.wired = false,
    this.other = false,
    this.expensive = false,
    this.constrained = false,
  });

  final bool satisfied;
  final String primary;
  final bool wifi;
  final bool cellular;
  final bool wired;
  final bool other;
  final bool expensive;
  final bool constrained;

  static const Set<String> _validPrimaryTypes = {
    'wifi',
    'cellular',
    'wired',
    'other',
    'loopback',
    'none',
  };

  static IosPathSnapshot? fromWireMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final p = raw['primary'];
    if (p is! String || !_validPrimaryTypes.contains(p)) return null;
    bool? b(String k) => raw[k] is bool ? raw[k]! as bool : null;
    final sat = b('satisfied'), w = b('wifi'), c = b('cellular');
    final e = b('wired'),
        o = b('other'),
        exp = b('expensive'),
        con = b('constrained');
    if (sat == null ||
        w == null ||
        c == null ||
        e == null ||
        o == null ||
        exp == null ||
        con == null) {
      return null;
    }
    return IosPathSnapshot(
      satisfied: sat,
      primary: p,
      wifi: w,
      cellular: c,
      wired: e,
      other: o,
      expensive: exp,
      constrained: con,
    );
  }

  String toDiagnosticSummary() {
    final used = <String>[
      if (wifi) 'wifi',
      if (cellular) 'cellular',
      if (wired) 'wired',
      if (other) 'other',
    ];
    final useText = used.isEmpty ? 'none' : used.join('+');
    return '${satisfied ? 'ok' : 'down'}(pri=$primary use=$useText '
        'exp=${expensive ? 1 : 0} con=${constrained ? 1 : 0})';
  }
}

/// Combined non-sensitive snapshots from the default, physical (`.other`
/// prohibited), and Wi-Fi-only `NWPathMonitor` instances on iOS.
@immutable
class IosNetworkPathSample {
  const IosNetworkPathSample({
    required this.defaultPath,
    this.physicalPath,
    this.wifiPath,
  });

  final IosPathSnapshot defaultPath;
  final IosPathSnapshot? physicalPath;
  final IosPathSnapshot? wifiPath;

  static IosNetworkPathSample? fromWireMap(Object? raw) {
    if (raw is! Map<Object?, Object?> || raw['kind'] != 'ios_path') return null;
    final def = IosPathSnapshot.fromWireMap(raw['default']);
    if (def == null) return null;
    final rawPhy = raw['physical'], rawWifi = raw['wifi'];
    final phy = rawPhy == null ? null : IosPathSnapshot.fromWireMap(rawPhy);
    final wifi = rawWifi == null ? null : IosPathSnapshot.fromWireMap(rawWifi);
    if ((rawPhy != null && phy == null) || (rawWifi != null && wifi == null)) {
      return null;
    }
    return IosNetworkPathSample(
      defaultPath: def,
      physicalPath: phy,
      wifiPath: wifi,
    );
  }

  String toDiagnosticDetail() =>
      'def=${defaultPath.toDiagnosticSummary()} '
      'phy=${physicalPath?.toDiagnosticSummary() ?? 'missing'} '
      'wifi=${wifiPath?.toDiagnosticSummary() ?? 'missing'}';
}

/// Classifies an iOS multi-monitor `NWPath` snapshot into [NetworkStatus].
/// Low Data Mode (`constrained`) is intentionally ignored.
NetworkStatus classifyIosNetworkPath(IosNetworkPathSample sample) {
  final def = sample.defaultPath;
  final phy = sample.physicalPath;
  final wifi = sample.wifiPath;

  if (!def.satisfied) return NetworkStatus.offline;
  if (def.primary == 'cellular') return NetworkStatus.metered;

  NetworkStatus byExpensive(bool expensive) =>
      expensive ? NetworkStatus.metered : NetworkStatus.unmetered;

  NetworkStatus classifyWifi(bool fallbackExpensive) => byExpensive(
    (wifi != null && wifi.satisfied) ? wifi.expensive : fallbackExpensive,
  );

  if (phy != null && phy.satisfied) {
    return switch (phy.primary) {
      'wired' => byExpensive(phy.expensive),
      'cellular' => NetworkStatus.metered,
      'wifi' => classifyWifi(phy.expensive),
      _ =>
        phy.cellular
            ? NetworkStatus.metered
            : phy.wired
            ? byExpensive(phy.expensive)
            : phy.wifi
            ? classifyWifi(phy.expensive)
            : byExpensive(phy.expensive),
    };
  }

  if (wifi != null && wifi.satisfied) {
    return (wifi.expensive || def.cellular)
        ? NetworkStatus.metered
        : NetworkStatus.unmetered;
  }
  if ((def.primary == 'wired' || def.wired) &&
      !def.cellular &&
      !def.expensive) {
    return NetworkStatus.unmetered;
  }
  return NetworkStatus.metered;
}

/// Source of platform network status updates (replaceable in tests).
abstract class NetworkStatusService {
  NetworkStatus get initialStatus;

  Stream<NetworkStatus> get states;
}

class FixedNetworkStatusService implements NetworkStatusService {
  const FixedNetworkStatusService(this.initialStatus);

  @override
  final NetworkStatus initialStatus;

  @override
  Stream<NetworkStatus> get states => const Stream<NetworkStatus>.empty();
}

/// EventChannel-backed implementation for iOS (`NWPathMonitor`) and Android
/// (`ConnectivityManager.registerDefaultNetworkCallback`).
class MethodChannelNetworkStatusService implements NetworkStatusService {
  const MethodChannelNetworkStatusService();

  static const String _channelName = 'ytm_lyrics_ios/network_status_events';
  static const StandardMethodCodec _codec = StandardMethodCodec();
  static const MethodChannel _channel = MethodChannel(_channelName, _codec);

  bool get _isMobileNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  static bool _hasServicesBinding() {
    try {
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  NetworkStatus get initialStatus => _isMobileNative && _hasServicesBinding()
      ? NetworkStatus.checking
      : NetworkStatus.unsupported;

  @override
  Stream<NetworkStatus> get states {
    if (!_isMobileNative || !_hasServicesBinding()) {
      return const Stream<NetworkStatus>.empty();
    }
    late final StreamController<NetworkStatus> controller;
    var active = false;
    String? lastIosLog;

    void emitRaw(Object? raw) {
      if (controller.isClosed) return;
      if (raw is Map<Object?, Object?>) {
        final sample = IosNetworkPathSample.fromWireMap(raw);
        if (sample == null) {
          DeviceLog.write('network', 'network status unexpected value');
          controller.add(NetworkStatus.unsupported);
          return;
        }
        final status = classifyIosNetworkPath(sample);
        final logLine =
            'ios status=${status.name} ${sample.toDiagnosticDetail()}';
        if (logLine != lastIosLog) {
          lastIosLog = logLine;
          DeviceLog.write('network', logLine);
        }
        controller.add(status);
        return;
      }
      final parsed = NetworkStatus.fromWireValue(raw);
      if (parsed == null) {
        DeviceLog.write('network', 'network status unexpected value');
        controller.add(NetworkStatus.unsupported);
      } else {
        controller.add(parsed);
      }
    }

    Future<void> startListening() async {
      active = true;
      final messenger = ServicesBinding.instance.defaultBinaryMessenger;
      messenger.setMessageHandler(_channelName, (ByteData? reply) async {
        if (controller.isClosed) return null;
        if (reply == null) {
          unawaited(controller.close());
          return null;
        }
        try {
          emitRaw(_codec.decodeEnvelope(reply));
        } on PlatformException catch (e) {
          DeviceLog.write(
            'network',
            'network status channel error code=${e.code}',
          );
          if (!controller.isClosed) {
            controller.add(NetworkStatus.unsupported);
          }
        } catch (_) {
          DeviceLog.write('network', 'network status decode error');
          if (!controller.isClosed) {
            controller.add(NetworkStatus.unsupported);
          }
        }
        return null;
      });
      try {
        await _channel.invokeMethod<void>('listen');
      } on MissingPluginException {
        active = false;
        messenger.setMessageHandler(_channelName, null);
        DeviceLog.write('network', 'network status channel missing');
        if (!controller.isClosed) {
          controller.add(NetworkStatus.unsupported);
          unawaited(controller.close());
        }
      } on PlatformException catch (e) {
        active = false;
        messenger.setMessageHandler(_channelName, null);
        DeviceLog.write(
          'network',
          'network status channel error code=${e.code}',
        );
        if (!controller.isClosed) {
          controller.add(NetworkStatus.unsupported);
          unawaited(controller.close());
        }
      } catch (_) {
        active = false;
        messenger.setMessageHandler(_channelName, null);
        DeviceLog.write('network', 'network status channel unavailable');
        if (!controller.isClosed) {
          controller.add(NetworkStatus.unsupported);
          unawaited(controller.close());
        }
      }
    }

    Future<void> stopListening() async {
      if (!_hasServicesBinding()) return;
      ServicesBinding.instance.defaultBinaryMessenger.setMessageHandler(
        _channelName,
        null,
      );
      if (!active) return;
      active = false;
      try {
        await _channel.invokeMethod<void>('cancel');
      } catch (_) {}
    }

    controller = StreamController<NetworkStatus>(
      onListen: () => unawaited(startListening()),
      onCancel: () => unawaited(stopListening()),
    );
    return controller.stream;
  }
}

final networkStatusServiceProvider = Provider<NetworkStatusService>(
  (ref) => const MethodChannelNetworkStatusService(),
);

final networkStatusProvider =
    NotifierProvider<NetworkStatusNotifier, NetworkStatus>(
      NetworkStatusNotifier.new,
    );

/// Publishes the latest [NetworkStatus] from [networkStatusServiceProvider].
class NetworkStatusNotifier extends Notifier<NetworkStatus> {
  StreamSubscription<NetworkStatus>? _sub;

  @override
  NetworkStatus build() {
    final service = ref.watch(networkStatusServiceProvider);
    _sub?.cancel();
    _sub = service.states.listen(
      (next) {
        if (ref.mounted && next != state) {
          DeviceLog.write('network', 'status=${next.name}');
          state = next;
        }
      },
      onError: (Object _) {
        DeviceLog.write('network', 'network status stream error');
        if (ref.mounted && state != NetworkStatus.unsupported) {
          state = NetworkStatus.unsupported;
        }
      },
    );
    ref.onDispose(() => unawaited(_sub?.cancel()));
    return service.initialStatus;
  }

  @visibleForTesting
  void debugSetStatus(NetworkStatus next) => state = next;
}
