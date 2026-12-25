import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/discord_presence_bridge.dart';
import '../../domain/discord_presence_models.dart';

/// Persists whether a Discord Rich Presence card may still be active on Discord
/// (write-ahead before `updatePresence`, cleared only after `clearPresence`
/// confirms success).
abstract class DiscordPresenceDirtyStore {
  Future<bool> readDirty();
  Future<void> writeDirty(bool dirty);
}

class SharedPreferencesDiscordPresenceDirtyStore
    implements DiscordPresenceDirtyStore {
  const SharedPreferencesDiscordPresenceDirtyStore();

  static const String prefKey = 'discord_presence_dirty_v1';

  @override
  Future<bool> readDirty() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(prefKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeDirty(bool dirty) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, dirty);
    } catch (_) {}
  }
}

/// User toggle for Android Discord Rich Presence (default OFF).
class DiscordPresenceSettingNotifier extends Notifier<bool> {
  static const String prefKey = 'discord_presence_enabled_v1';

  bool _userChanged = false;
  final Completer<void> _loaded = Completer<void>();

  void _markLoaded() {
    if (!_loaded.isCompleted) _loaded.complete();
  }

  Future<bool> isEnabledAfterLoad() async {
    await _loaded.future;
    return ref.mounted && state;
  }

  @override
  bool build() {
    unawaited(_loadPrefs());
    return false;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      final saved = prefs.getBool(prefKey);
      if (saved != null) {
        state = saved;
      } else if (forceOverwrite) {
        state = false;
      }
    } catch (_) {
    } finally {
      _markLoaded();
    }
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setEnabled(bool enabled) async {
    _userChanged = true;
    _markLoaded();
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {}
  }
}

final discordPresenceSettingProvider =
    NotifierProvider<DiscordPresenceSettingNotifier, bool>(
      DiscordPresenceSettingNotifier.new,
    );

final discordPresenceBridgeProvider = Provider<DiscordPresenceBridge>(
  (ref) => const MethodChannelDiscordPresenceBridge(),
);

final discordPresenceDirtyStoreProvider = Provider<DiscordPresenceDirtyStore>(
  (ref) => const SharedPreferencesDiscordPresenceDirtyStore(),
);

final discordPresenceAppIdProvider = Provider<String>(
  (ref) => DiscordPresenceConfig.defaultAppId,
);

final discordPresenceSdkBundledProvider = FutureProvider<bool>((ref) {
  final bridge = ref.watch(discordPresenceBridgeProvider);
  return bridge.isSdkBundled();
});

/// Single source of truth for whether Android direct Discord Presence is
/// available in this build (Android + bundled SDK + valid Application ID).
final discordPresenceAvailableProvider = Provider<bool>((ref) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  final appId = ref.watch(discordPresenceAppIdProvider);
  if (!DiscordPresenceConfig.isValidAppId(appId)) {
    return false;
  }
  return ref.watch(discordPresenceSdkBundledProvider).asData?.value ?? false;
});
