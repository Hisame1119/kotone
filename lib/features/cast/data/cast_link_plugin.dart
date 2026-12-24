import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';

import '../../../core/diagnostics/device_log.dart';
import '../domain/cast_models.dart';
import 'cast_link.dart';

CastLink createPlatformCastLink() => PluginCastLink();

/// [CastLink] on top of `flutter_chrome_cast`.
class PluginCastLink implements CastLink {
  static bool _sdkReady = false;

  final _devices = StreamController<List<CastDevice>>.broadcast();
  final _states = StreamController<CastLinkState>.broadcast();
  final _messages = StreamController<Map<String, Object?>>.broadcast();
  final _subs = <StreamSubscription<Object?>>[];
  List<GoogleCastDevice> _found = const [];
  CastLinkState _state = CastLinkState.disconnected;
  bool _listening = false;

  @override
  Stream<List<CastDevice>> get devices => _devices.stream;

  @override
  Stream<CastLinkState> get stateChanges => _states.stream;

  @override
  CastLinkState get state => _state;

  @override
  Stream<Map<String, Object?>> get messages => _messages.stream;

  @override
  Future<bool> initialize() async {
    try {
      if (!_sdkReady) {
        // The SDK would otherwise log everything, addresses included.
        GoogleCastLogger.level = CastLogLevel.none;
        await GoogleCastContext.instance.setSharedInstanceWithOptions(
          Platform.isIOS
              ? IOSGoogleCastOptions(
                  GoogleCastDiscoveryCriteriaInitialize.initWithApplicationID(
                    castAppId,
                  ),
                  // The SDK then reconnects by itself on return.
                  suspendSessionsWhenBackgrounded: true,
                  startDiscoveryAfterFirstTapOnCastButton: false,
                )
              : GoogleCastOptionsAndroid(appId: castAppId),
        );
        _sdkReady = true;
      }
      if (!_listening) {
        _listening = true;
        _listen();
      }
      return await GoogleCastSessionManager.instance.addMessageChannel(
        castNamespace,
      );
    } catch (e) {
      DeviceLog.write('cast', 'init failed kind=${e.runtimeType}');
      return false;
    }
  }

  void _listen() {
    final session = GoogleCastSessionManager.instance;
    _subs
      ..add(
        GoogleCastDiscoveryManager.instance.devicesStream.listen((found) {
          _found = found;
          _devices.add([
            for (final d in found)
              CastDevice(id: d.deviceID, name: d.friendlyName),
          ]);
        }),
      )
      ..add(
        session.currentSessionStream.listen((_) {
          final next = switch (session.connectionState) {
            GoogleCastConnectState.connected => CastLinkState.connected,
            GoogleCastConnectState.connecting => CastLinkState.connecting,
            _ => CastLinkState.disconnected,
          };
          if (next == _state) return;
          _state = next;
          _states.add(next);
        }),
      )
      ..add(
        session.messageStream.listen((m) {
          if (m.namespace != castNamespace) return;
          try {
            final data = jsonDecode(m.message);
            if (data is Map<String, Object?> &&
                data['v'] == castProtocolVersion) {
              _messages.add(data);
            }
          } on FormatException {
            DeviceLog.write('cast', 'unreadable message');
          }
        }),
      );
  }

  @override
  Future<void> startDiscovery() =>
      GoogleCastDiscoveryManager.instance.startDiscovery();

  @override
  Future<void> stopDiscovery() =>
      GoogleCastDiscoveryManager.instance.stopDiscovery();

  @override
  Future<bool> connect(CastDevice device) async {
    for (final d in _found) {
      if (d.deviceID == device.id) {
        return GoogleCastSessionManager.instance.startSessionWithDevice(d);
      }
    }
    return false;
  }

  @override
  Future<void> disconnect({bool closeReceiver = true}) async {
    final session = GoogleCastSessionManager.instance;
    if (closeReceiver) {
      await session.endSessionAndStopCasting();
    } else {
      await session.endSession();
    }
  }

  @override
  Future<bool> send(Map<String, Object?> message) async {
    if (_state != CastLinkState.connected) return false;
    try {
      return await GoogleCastSessionManager.instance.sendMessage(
        castNamespace,
        jsonEncode({'v': castProtocolVersion, ...message}),
      );
    } catch (e) {
      DeviceLog.write('cast', 'send failed kind=${e.runtimeType}');
      return false;
    }
  }

  @override
  void dispose() {
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    unawaited(_devices.close());
    unawaited(_states.close());
    unawaited(_messages.close());
  }
}
