import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'update_credential_store.dart';

class _SecureLegacyCredentialCleaner implements LegacyCredentialCleaner {
  _SecureLegacyCredentialCleaner()
    : _storage = const FlutterSecureStorage(
        iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
      );

  final FlutterSecureStorage _storage;

  /// 旧版が認証情報を保存していたキー。
  static const String _legacyStorageKey = 'update_early_credential_v1';

  @override
  Future<void> clearLegacyCredential() async {
    try {
      await _storage.delete(key: _legacyStorageKey);
    } catch (_) {
      // 削除できなくても更新確認は妨げない。次回起動で再試行する。
    }
  }
}

LegacyCredentialCleaner createPlatformLegacyCredentialCleaner() =>
    _SecureLegacyCredentialCleaner();
