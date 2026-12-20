import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'online_status_stub.dart'
    if (dart.library.js_interop) 'online_status_web.dart'
    if (dart.library.io) 'online_status_io.dart';

/// オンラインかどうかを確認する関数。失敗・例外時は呼び出し側で
/// オフライン扱い（送信しない側）にする。
typedef OnlineChecker = Future<bool> Function();

/// オンライン判定部品。テストでは差し替えて制御する。
final onlineCheckerProvider = Provider<OnlineChecker>(
  (ref) => checkOnlineStatus,
);
