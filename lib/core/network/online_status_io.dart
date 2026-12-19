import 'dart:io';

/// 履歴送信先ホストの名前解決可否でオンラインを判定する。
/// 機内モード・圏外・DNS不通では false（送信しない側）。
/// 名前解決だけ成功して送信が失敗する場合は、記録が付かないだけ。
Future<bool> checkOnlineStatus() async {
  try {
    final result = await InternetAddress.lookup('music.youtube.com')
        .timeout(const Duration(seconds: 3));
    return result.isNotEmpty;
  } catch (_) {
    return false;
  }
}
