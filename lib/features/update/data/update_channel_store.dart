import 'package:shared_preferences/shared_preferences.dart';

import '../domain/update_models.dart';
import 'update_credential_store.dart';

/// 受け取り方の選択を記憶する SharedPreferences キー。
const String updateChannelKey = 'update_channel_v1';

/// 受け取り方の選択と、早めの受け取り方で使う認証情報の保存先。
///
/// 選択そのものは通常の設定値として SharedPreferences に置き、
/// 認証情報だけを secure storage 側へ分ける。
class UpdateChannelStore {
  UpdateChannelStore({UpdateCredentialStore? credentialStore})
    : _credentialStore = credentialStore ?? createUpdateCredentialStore();

  final UpdateCredentialStore _credentialStore;

  /// 保存済みの受け取り方。未保存・不正な値では通常を返す。
  Future<UpdateChannel> loadChannel() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(updateChannelKey) == UpdateChannel.early.name
          ? UpdateChannel.early
          : UpdateChannel.standard;
    } catch (_) {
      return UpdateChannel.standard;
    }
  }

  Future<void> saveChannel(UpdateChannel channel) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(updateChannelKey, channel.name);
  }

  Future<UpdateCredential?> loadCredential() => _credentialStore.load();

  Future<void> saveCredential(UpdateCredential credential) =>
      _credentialStore.save(credential);

  Future<void> clearCredential() => _credentialStore.clear();
}
