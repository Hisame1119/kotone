import 'update_credential_store_stub.dart'
    if (dart.library.js_interop) 'update_credential_store_web.dart'
    if (dart.library.io) 'update_credential_store_io.dart';

/// 旧版で保存された早期版の認証情報の後始末。
///
/// 早期版のパスワードは廃止済みで、新たに保存することはない。
/// 旧版が secure storage に残した認証情報を削除するためだけに残す。
abstract interface class LegacyCredentialCleaner {
  Future<void> clearLegacyCredential();
}

/// 実行環境に適した [LegacyCredentialCleaner] を生成する。
LegacyCredentialCleaner createLegacyCredentialCleaner() =>
    createPlatformLegacyCredentialCleaner();
