import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/update_models.dart';
import 'update_credential_store.dart';

class _SecureUpdateCredentialStore implements UpdateCredentialStore {
  _SecureUpdateCredentialStore()
    : _secureStorage = const FlutterSecureStorage(
        iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
      );

  static const String _storageKey = 'update_early_credential_v1';
  final FlutterSecureStorage _secureStorage;

  @override
  Future<UpdateCredential?> load() async {
    try {
      final raw = await _secureStorage.read(key: _storageKey);
      if (raw == null || raw.isEmpty) return null;
      return UpdateCredential.tryParse(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(UpdateCredential credential) async {
    await _secureStorage.write(
      key: _storageKey,
      value: jsonEncode(credential.toJson()),
    );
  }

  @override
  Future<void> clear() async {
    await _secureStorage.delete(key: _storageKey);
  }
}

UpdateCredentialStore createPlatformUpdateCredentialStore() =>
    _SecureUpdateCredentialStore();
