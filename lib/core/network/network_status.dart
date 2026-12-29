import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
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

  /// Parses the string value emitted over the native event channel.
  /// Returns null when the value is unrecognized.
  static NetworkStatus? fromWireValue(Object? raw) {
    return switch (raw) {
      'unmetered' => NetworkStatus.unmetered,
      'metered' => NetworkStatus.metered,
      'offline' => NetworkStatus.offline,
      'unsupported' => NetworkStatus.unsupported,
      _ => null,
    };
  }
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

    void emitRaw(Object? raw) {
      if (controller.isClosed) return;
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
