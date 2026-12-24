import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../../../core/diagnostics/device_log.dart';
import '../domain/discord_presence_models.dart';

/// Platform bridge for Android direct Discord Rich Presence.
abstract class DiscordPresenceBridge {
  /// Returns `true` when the build bundles the native Discord Social SDK.
  Future<bool> isSdkBundled();

  /// Publishes [activity] to the local Discord app without account linking.
  /// Returns `true` when the native layer accepted the request.
  Future<bool> updatePresence({
    required String appId,
    required DiscordPresenceActivity activity,
  });

  /// Clears any active Discord Rich Presence card.
  /// Returns `true` when clearing succeeded (or nothing needed clearing).
  Future<bool> clearPresence();
}

/// Default `MethodChannel` implementation backed by Android `MainActivity`.
class MethodChannelDiscordPresenceBridge implements DiscordPresenceBridge {
  const MethodChannelDiscordPresenceBridge();

  static const MethodChannel _channel = MethodChannel(
    'ytm_lyrics_ios/discord_presence',
  );

  bool get _isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> isSdkBundled() async {
    if (!_isAndroidNative) return false;
    try {
      return await _channel.invokeMethod<bool>('isSdkBundled') ?? false;
    } on PlatformException catch (e) {
      DeviceLog.write('discord_presence', 'isSdkBundled error=${e.code}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> updatePresence({
    required String appId,
    required DiscordPresenceActivity activity,
  }) async {
    if (!_isAndroidNative) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'updatePresence',
            activity.toChannelMap(appId),
          ) ??
          false;
    } on PlatformException catch (e) {
      DeviceLog.write('discord_presence', 'updatePresence error=${e.code}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> clearPresence() async {
    if (!_isAndroidNative) return true;
    try {
      return await _channel.invokeMethod<bool>('clearPresence') ?? false;
    } on PlatformException catch (e) {
      DeviceLog.write('discord_presence', 'clearPresence error=${e.code}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
