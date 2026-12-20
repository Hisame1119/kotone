import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/app_message.dart';
import 'unison_crypto.dart';
import 'unison_identity_models.dart';
import 'unison_identity_store.dart';

class _IoUnisonIdentityStore implements UnisonIdentityStore {
  _IoUnisonIdentityStore()
    : _secureStorage = const FlutterSecureStorage(
        iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
      );

  static const String _identityKey = 'ytm_unison_identity_v1';
  static const String _registeredKey = 'ytm_unison_identity_registered_v1';

  final FlutterSecureStorage _secureStorage;

  bool get _useKeychain =>
      !Platform.environment.containsKey('FLUTTER_TEST') &&
      (Platform.isIOS || Platform.isAndroid || Platform.isMacOS);

  @override
  Future<UnisonKeyIdentity?> loadIdentity() async {
    final String? raw;
    if (_useKeychain) {
      raw = await _secureStorage.read(key: _identityKey);
    } else {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(_identityKey);
    }
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityStoredLoadFailed),
      );
    }
    if (decoded is! Map) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityStoredInvalid),
      );
    }
    final identity = UnisonKeyIdentity.fromStorageJson(
      Map<String, dynamic>.from(decoded),
    );
    if (!UnisonCrypto.isValidIdentity(identity)) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityStoredCorrupt),
      );
    }
    return identity;
  }

  @override
  Future<void> saveIdentity(UnisonKeyIdentity identity) async {
    final encoded = jsonEncode(identity.toStorageJson());
    if (_useKeychain) {
      await _secureStorage.write(key: _identityKey, value: encoded);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_identityKey, encoded);
  }

  @override
  Future<bool> isKeyRegistered() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_registeredKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setKeyRegistered(bool registered) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_registeredKey, registered);
    } catch (_) {}
  }
}

UnisonIdentityStore createPlatformUnisonIdentityStore() =>
    _IoUnisonIdentityStore();
