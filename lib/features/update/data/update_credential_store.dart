import '../domain/update_models.dart';
import 'update_credential_store_stub.dart'
    if (dart.library.js_interop) 'update_credential_store_web.dart'
    if (dart.library.io) 'update_credential_store_io.dart';

/// 早めの受け取り方で使う認証情報の永続化先。
///
/// ネイティブでは secure storage（Keychain / Keystore 系）に保存する。
/// Web 版はアップデート確認自体が対象外のため保存しない。
abstract interface class UpdateCredentialStore {
  Future<UpdateCredential?> load();

  Future<void> save(UpdateCredential credential);

  Future<void> clear();
}

/// 実行環境に適した [UpdateCredentialStore] を生成する。
UpdateCredentialStore createUpdateCredentialStore() =>
    createPlatformUpdateCredentialStore();
