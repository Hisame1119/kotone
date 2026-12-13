import '../domain/update_models.dart';
import 'update_credential_store.dart';

class _InMemoryUpdateCredentialStore implements UpdateCredentialStore {
  UpdateCredential? _cached;

  @override
  Future<UpdateCredential?> load() async => _cached;

  @override
  Future<void> save(UpdateCredential credential) async {
    _cached = credential;
  }

  @override
  Future<void> clear() async {
    _cached = null;
  }
}

UpdateCredentialStore createPlatformUpdateCredentialStore() =>
    _InMemoryUpdateCredentialStore();
