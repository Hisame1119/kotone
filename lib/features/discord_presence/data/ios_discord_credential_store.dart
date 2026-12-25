import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/ios_discord_relay_models.dart';

/// Secure local storage for iOS-to-PC Discord pairing credentials.
///
/// Always stored in platform secure storage (iOS Keychain `first_unlock`),
/// never in `SharedPreferences` or `SettingsBackupService.allowedKeys`.
abstract class IosDiscordCredentialStore {
  Future<IosDiscordPairingCredentials?> load();
  Future<void> save(IosDiscordPairingCredentials credentials);
  Future<void> clear();
}

class SecureIosDiscordCredentialStore implements IosDiscordCredentialStore {
  SecureIosDiscordCredentialStore()
    : _secureStorage = const FlutterSecureStorage(
        iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
      );

  static const String _storageKey = 'ios_discord_pair_credentials_v1';
  final FlutterSecureStorage _secureStorage;

  @override
  Future<IosDiscordPairingCredentials?> load() async {
    if (kIsWeb) return null;
    try {
      final raw = await _secureStorage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return IosDiscordPairingCredentials.fromJson(
        Map<String, dynamic>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(IosDiscordPairingCredentials credentials) async {
    if (kIsWeb) return;
    final encoded = jsonEncode(credentials.toJson());
    await _secureStorage.write(key: _storageKey, value: encoded);
  }

  @override
  Future<void> clear() async {
    if (kIsWeb) return;
    await _secureStorage.delete(key: _storageKey);
  }
}

/// In-memory credential store for automated tests.
class InMemoryIosDiscordCredentialStore implements IosDiscordCredentialStore {
  InMemoryIosDiscordCredentialStore([this._credentials]);

  IosDiscordPairingCredentials? _credentials;

  @override
  Future<IosDiscordPairingCredentials?> load() async => _credentials;

  @override
  Future<void> save(IosDiscordPairingCredentials credentials) async {
    _credentials = credentials;
  }

  @override
  Future<void> clear() async {
    _credentials = null;
  }
}
