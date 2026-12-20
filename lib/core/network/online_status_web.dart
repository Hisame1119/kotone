import 'package:web/web.dart' as web;

/// Web版のオンライン判定。
Future<bool> checkOnlineStatus() async => web.window.navigator.onLine;
