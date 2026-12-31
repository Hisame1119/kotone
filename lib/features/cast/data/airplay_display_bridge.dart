import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../core/diagnostics/device_log.dart';

/// Current state of the iOS AirPlay external display and audio route.
@immutable
class AirPlayDisplayStatus {
  const AirPlayDisplayStatus({
    this.externalScreenShowing = false,
    this.airPlayAudioActive = false,
  });

  final bool externalScreenShowing;
  final bool airPlayAudioActive;

  factory AirPlayDisplayStatus.fromMap(Object? raw) {
    if (raw is! Map) return const AirPlayDisplayStatus();
    return AirPlayDisplayStatus(
      externalScreenShowing: raw['showing'] == true,
      airPlayAudioActive: raw['airPlayAudio'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AirPlayDisplayStatus &&
      other.externalScreenShowing == externalScreenShowing &&
      other.airPlayAudioActive == airPlayAudioActive;

  @override
  int get hashCode => Object.hash(externalScreenShowing, airPlayAudioActive);
}

/// Platform bridge between the phone UI and the iOS external display /
/// system AirPlay route picker.
abstract class AirPlayDisplayBridge {
  Stream<AirPlayDisplayStatus> get statusChanges;

  /// Enables external display handling on the native side and returns the
  /// current state.
  Future<AirPlayDisplayStatus> enable();

  Future<void> sendSong(Map<String, Object?> payload);

  Future<void> sendPosition(Map<String, Object?> payload);

  Future<void> openRoutePicker();

  void dispose();
}

/// Default iOS [MethodChannel] bridge. No-op outside iOS.
class MethodChannelAirPlayDisplayBridge implements AirPlayDisplayBridge {
  MethodChannelAirPlayDisplayBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'ytm_lyrics_ios/tv_display';

  final MethodChannel _channel;
  final _statusController = StreamController<AirPlayDisplayStatus>.broadcast();
  bool _handlerAttached = false;
  bool _disposed = false;

  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Stream<AirPlayDisplayStatus> get statusChanges => _statusController.stream;

  void _ensureHandler() {
    if (_handlerAttached || !_isIos) return;
    _handlerAttached = true;
    _channel.setMethodCallHandler(_onNativeCall);
  }

  Future<void> _onNativeCall(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'state':
        _statusController.add(AirPlayDisplayStatus.fromMap(call.arguments));
      case 'log':
        DeviceLog.write('airplay', '${call.arguments}');
    }
  }

  @override
  Future<AirPlayDisplayStatus> enable() async {
    if (!_isIos) return const AirPlayDisplayStatus();
    _ensureHandler();
    try {
      final raw = await _channel.invokeMethod<Object?>('enable');
      return AirPlayDisplayStatus.fromMap(raw);
    } catch (e) {
      DeviceLog.write('airplay', 'enable failed kind=${e.runtimeType}');
      return const AirPlayDisplayStatus();
    }
  }

  @override
  Future<void> sendSong(Map<String, Object?> payload) async {
    if (!_isIos) return;
    try {
      await _channel.invokeMethod<void>('song', jsonEncode(payload));
    } catch (e) {
      DeviceLog.write('airplay', 'song failed kind=${e.runtimeType}');
    }
  }

  @override
  Future<void> sendPosition(Map<String, Object?> payload) async {
    if (!_isIos) return;
    try {
      await _channel.invokeMethod<void>('position', payload);
    } catch (e) {
      DeviceLog.write('airplay', 'position failed kind=${e.runtimeType}');
    }
  }

  @override
  Future<void> openRoutePicker() async {
    if (!_isIos) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('openRoutePicker');
    } catch (e) {
      DeviceLog.write('airplay', 'picker failed kind=${e.runtimeType}');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_handlerAttached) {
      _channel.setMethodCallHandler(null);
      _handlerAttached = false;
    }
    unawaited(_statusController.close());
  }
}
