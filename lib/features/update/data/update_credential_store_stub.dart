import 'update_credential_store.dart';

class _NoopLegacyCredentialCleaner implements LegacyCredentialCleaner {
  @override
  Future<void> clearLegacyCredential() async {}
}

LegacyCredentialCleaner createPlatformLegacyCredentialCleaner() =>
    _NoopLegacyCredentialCleaner();
