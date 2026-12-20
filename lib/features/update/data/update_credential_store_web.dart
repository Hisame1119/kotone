import '../domain/update_models.dart';
import 'update_credential_store.dart';

/// Web 版は再デプロイで常に最新になるため、アップデート確認と
/// 認証情報の保存は行わない。
class _WebUpdateCredentialStore implements UpdateCredentialStore {
  @override
  Future<UpdateCredential?> load() async => null;

  @override
  Future<void> save(UpdateCredential credential) async {
    throw UnsupportedError('credential_storage_unsupported_on_web');
  }

  @override
  Future<void> clear() async {}
}

UpdateCredentialStore createPlatformUpdateCredentialStore() =>
    _WebUpdateCredentialStore();
