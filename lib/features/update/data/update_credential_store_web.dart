import 'update_credential_store.dart';

/// Web では旧版も認証情報を保存していなかったため、後始末は不要。
class _NoopLegacyCredentialCleaner implements LegacyCredentialCleaner {
  @override
  Future<void> clearLegacyCredential() async {}
}

LegacyCredentialCleaner createPlatformLegacyCredentialCleaner() =>
    _NoopLegacyCredentialCleaner();
