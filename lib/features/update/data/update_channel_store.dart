import 'package:shared_preferences/shared_preferences.dart';

import '../domain/update_models.dart';
import 'update_credential_store.dart';

/// 受け取り方の選択を記憶する SharedPreferences キー。
const String updateChannelKey = 'update_channel_v1';

/// 受け取り方の選択の保存先と、旧版の認証情報の後始末。
class UpdateChannelStore {
  UpdateChannelStore({LegacyCredentialCleaner? legacyCredentialCleaner})
    : _legacyCredentialCleaner =
          legacyCredentialCleaner ?? createLegacyCredentialCleaner();

  final LegacyCredentialCleaner _legacyCredentialCleaner;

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

  /// 旧版が保存した早期版の認証情報を削除する。
  ///
  /// 受け取り方の選択によらず呼ぶ。失敗しても例外は投げず、
  /// 次回起動で再試行する。
  Future<void> clearLegacyCredential() async {
    try {
      await _legacyCredentialCleaner.clearLegacyCredential();
    } catch (_) {}
  }
}
