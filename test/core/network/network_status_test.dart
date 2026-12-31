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

  Map<Object?, Object?> toWire(IosPathSnapshot s) => <Object?, Object?>{
    'satisfied': s.satisfied,
    'primary': s.primary,
    'wifi': s.wifi,
    'cellular': s.cellular,
    'wired': s.wired,
    'other': s.other,
    'expensive': s.expensive,
    'constrained': s.constrained,
  };

  Map<Object?, Object?> iosPayload(
    IosPathSnapshot def,
    IosPathSnapshot phy,
    IosPathSnapshot wifi,
  ) => <Object?, Object?>{
    'kind': 'ios_path',
    'default': toWire(def),
    'physical': toWire(phy),
    'wifi': toWire(wifi),
  };

  const down = IosPathSnapshot(satisfied: false);
  const homeWifi = IosPathSnapshot(primary: 'wifi', wifi: true);
  const hotspotWifi = IosPathSnapshot(
    primary: 'wifi',
    wifi: true,
    expensive: true,
  );
  const cellular = IosPathSnapshot(
    primary: 'cellular',
    cellular: true,
    expensive: true,
  );
  const wired = IosPathSnapshot(primary: 'wired', wired: true);

  NetworkStatus classify(
    IosPathSnapshot def,
    IosPathSnapshot? phy,
    IosPathSnapshot? wifi,
  ) => classifyIosNetworkPath(
    IosNetworkPathSample(defaultPath: def, physicalPath: phy, wifiPath: wifi),
  );

  group('NetworkStatus.fromWireValue', () {
    test('parses known strings, ios_path maps, and rejects invalid input', () {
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
      const vpnDef = IosPathSnapshot(
        primary: 'other',
        other: true,
        expensive: true,
      );
      expect(
        NetworkStatus.fromWireValue(iosPayload(vpnDef, homeWifi, homeWifi)),
        NetworkStatus.unmetered,
      );
      expect(NetworkStatus.fromWireValue(<Object?, Object?>{}), isNull);
      expect(
        NetworkStatus.fromWireValue(<Object?, Object?>{
          'kind': 'ios_path',
          'default': <Object?, Object?>{'satisfied': true},
        }),
        isNull,
      );
      expect(
        NetworkStatus.fromWireValue(<Object?, Object?>{
          'kind': 'ios_path',
          'default': toWire(homeWifi),
          'physical': <Object?, Object?>{'satisfied': 'bad'},
        }),
        isNull,
      );
    });
  });

  group('classifyIosNetworkPath', () {
    test(
      'classifies Wi-Fi, wired, hotspot, cellular, VPN, skew, kill-switch',
      () {
        const lowDataWifi = IosPathSnapshot(
          primary: 'wifi',
          wifi: true,
          constrained: true,
        );
        const meteredWired = IosPathSnapshot(
          primary: 'wired',
          wired: true,
          wifi: true,
          expensive: true,
        );
        const vpnExp = IosPathSnapshot(
          primary: 'other',
          other: true,
          cellular: true,
          expensive: true,
        );
        const dualWifi = IosPathSnapshot(
          primary: 'wifi',
          wifi: true,
          cellular: true,
          expensive: true,
        );
        const dualCell = IosPathSnapshot(
          primary: 'cellular',
          wifi: true,
          cellular: true,
          expensive: true,
        );
        const vpnOnlyExp = IosPathSnapshot(
          primary: 'other',
          other: true,
          expensive: true,
        );
        const vpnOnlyCheap = IosPathSnapshot(primary: 'other', other: true);
        const vpnWired = IosPathSnapshot(
          primary: 'other',
          wired: true,
          other: true,
        );
        const simulator = IosPathSnapshot();

        expect(classify(homeWifi, homeWifi, homeWifi), NetworkStatus.unmetered);
        expect(
          classify(lowDataWifi, lowDataWifi, lowDataWifi),
          NetworkStatus.unmetered,
        );
        expect(classify(wired, wired, down), NetworkStatus.unmetered);
        // Metered wired tethering must not fall through to unmetered Wi-Fi.
        expect(
          classify(meteredWired, meteredWired, homeWifi),
          NetworkStatus.metered,
        );
        expect(
          classify(hotspotWifi, hotspotWifi, hotspotWifi),
          NetworkStatus.metered,
        );
        expect(classify(cellular, cellular, down), NetworkStatus.metered);
        // VPN over Wi-Fi / wired / Personal Hotspot / cellular
        expect(classify(vpnExp, homeWifi, homeWifi), NetworkStatus.unmetered);
        expect(classify(vpnExp, wired, down), NetworkStatus.unmetered);
        expect(
          classify(vpnExp, hotspotWifi, hotspotWifi),
          NetworkStatus.metered,
        );
        expect(classify(vpnExp, cellular, down), NetworkStatus.metered);
        // Dual-interface Wi-Fi+cellular and Wi-Fi->cellular monitor skew
        expect(classify(dualWifi, dualWifi, homeWifi), NetworkStatus.unmetered);
        expect(
          classify(dualWifi, dualWifi, hotspotWifi),
          NetworkStatus.metered,
        );
        expect(classify(dualCell, dualCell, homeWifi), NetworkStatus.metered);
        expect(classify(cellular, homeWifi, homeWifi), NetworkStatus.metered);
        // Opaque kill-switch VPN, offline, and simulator
        expect(classify(vpnOnlyExp, down, homeWifi), NetworkStatus.unmetered);
        expect(classify(vpnOnlyExp, down, hotspotWifi), NetworkStatus.metered);
        expect(classify(vpnExp, down, homeWifi), NetworkStatus.metered);
        expect(classify(vpnOnlyExp, down, down), NetworkStatus.metered);
        expect(classify(vpnOnlyCheap, down, down), NetworkStatus.metered);
        expect(classify(vpnWired, down, down), NetworkStatus.unmetered);
        expect(classify(down, homeWifi, homeWifi), NetworkStatus.offline);
        expect(classify(simulator, simulator, down), NetworkStatus.unmetered);
      },
    );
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

    test(
      'decodes ios_path codec maps, logs flags once, and handles transitions',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        DeviceLog.clearForTest();

        const channelName = 'ytm_lyrics_ios/network_status_events';
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const vpnWifiDef = IosPathSnapshot(
          primary: 'other',
          wifi: true,
          other: true,
          expensive: true,
        );
        final vpnWifi = iosPayload(vpnWifiDef, homeWifi, homeWifi);
        final cellEvent = iosPayload(cellular, cellular, down);
        final offlineEvent = iosPayload(down, down, down);

        messenger.setMockMethodCallHandler(const MethodChannel(channelName), (
          call,
        ) async {
          if (call.method == 'listen') {
            Future<void>.microtask(() {
              const codec = StandardMethodCodec();
              for (final payload in <Object?>[
                cellEvent,
                vpnWifi,
                vpnWifi, // duplicate should not add a second log line
                offlineEvent,
                vpnWifi,
                <Object?, Object?>{'kind': 'ios_path', 'default': 'bad'},
              ]) {
                messenger.handlePlatformMessage(
                  channelName,
                  codec.encodeSuccessEnvelope(payload),
                  (_) {},
                );
              }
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
        expect(await service.states.toList(), [
          NetworkStatus.metered,
          NetworkStatus.unmetered,
          NetworkStatus.unmetered,
          NetworkStatus.offline,
          NetworkStatus.unmetered,
          NetworkStatus.unsupported,
        ]);
        final lines = DeviceLog.dump().split('\n');
        final iosLines = lines.where((l) => l.contains('[network] ios '));
        expect(iosLines.length, 4);
        expect(
          DeviceLog.dump(),
          contains(
            'ios status=unmetered '
            'def=ok(pri=other use=wifi+other exp=1 con=0) '
            'phy=ok(pri=wifi use=wifi exp=0 con=0) '
            'wifi=ok(pri=wifi use=wifi exp=0 con=0)',
          ),
        );
        expect(DeviceLog.dump(), contains('network status unexpected value'));
      },
    );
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
