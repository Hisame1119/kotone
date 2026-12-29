import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/network/network_status.dart';

class _FakeNetworkStatusService implements NetworkStatusService {
  _FakeNetworkStatusService(this.initialStatus);

  @override
  final NetworkStatus initialStatus;

  final StreamController<NetworkStatus> controller =
      StreamController<NetworkStatus>.broadcast();

  @override
  Stream<NetworkStatus> get states => controller.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NetworkStatus.fromWireValue', () {
    test('parses known wire values and rejects unknown values', () {
      expect(NetworkStatus.fromWireValue('unmetered'), NetworkStatus.unmetered);
      expect(NetworkStatus.fromWireValue('metered'), NetworkStatus.metered);
      expect(NetworkStatus.fromWireValue('offline'), NetworkStatus.offline);
      expect(
        NetworkStatus.fromWireValue('unsupported'),
        NetworkStatus.unsupported,
      );
      expect(NetworkStatus.fromWireValue('wifi'), isNull);
      expect(NetworkStatus.fromWireValue(null), isNull);
      expect(NetworkStatus.fromWireValue(42), isNull);
    });
  });

  group('MethodChannelNetworkStatusService', () {
    test('returns unsupported immediately on non-mobile platforms', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      const service = MethodChannelNetworkStatusService();
      expect(service.initialStatus, NetworkStatus.unsupported);
      expect(await service.states.toList(), isEmpty);
    });

    test(
      'starts checking on mobile and falls back to unsupported when missing',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        DeviceLog.clearForTest();
        const service = MethodChannelNetworkStatusService();
        expect(service.initialStatus, NetworkStatus.checking);
        final events = await service.states.toList();
        expect(events, [NetworkStatus.unsupported]);
        expect(DeviceLog.dump(), contains('[network]'));
      },
    );

    test('parses events emitted over the native event channel', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      const channelName = 'ytm_lyrics_ios/network_status_events';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel(channelName), (
        call,
      ) async {
        if (call.method == 'listen') {
          Future<void>.microtask(() {
            const codec = StandardMethodCodec();
            messenger.handlePlatformMessage(
              channelName,
              codec.encodeSuccessEnvelope('metered'),
              (_) {},
            );
            messenger.handlePlatformMessage(
              channelName,
              codec.encodeSuccessEnvelope('unmetered'),
              (_) {},
            );
            messenger.handlePlatformMessage(
              channelName,
              codec.encodeSuccessEnvelope('offline'),
              (_) {},
            );
            messenger.handlePlatformMessage(channelName, null, (_) {});
          });
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel(channelName),
          null,
        ),
      );

      const service = MethodChannelNetworkStatusService();
      expect(service.initialStatus, NetworkStatus.checking);
      expect(await service.states.toList(), [
        NetworkStatus.metered,
        NetworkStatus.unmetered,
        NetworkStatus.offline,
      ]);
    });
  });

  group('networkStatusProvider', () {
    test('updates on stream events and falls back on stream error', () async {
      final service = _FakeNetworkStatusService(NetworkStatus.checking);
      addTearDown(service.controller.close);
      final container = ProviderContainer(
        overrides: [networkStatusServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      expect(container.read(networkStatusProvider), NetworkStatus.checking);

      service.controller.add(NetworkStatus.metered);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(networkStatusProvider), NetworkStatus.metered);

      service.controller.add(NetworkStatus.unmetered);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(networkStatusProvider), NetworkStatus.unmetered);

      service.controller.addError(StateError('boom'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(networkStatusProvider), NetworkStatus.unsupported);
    });
  });
}
