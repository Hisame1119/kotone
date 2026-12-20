/// 判定できない環境ではオフライン扱い（送信しない側）に倒す。
Future<bool> checkOnlineStatus() async => false;
