import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 再生経路の診断行を記録する。
///
/// 直近の行をメモリに保持し（エラー表示の長押しでコピーできる）、iOS では
/// ネイティブ側の NSLog にも流す。曲名・videoId・URL・Cookie 等の識別情報や
/// 秘密情報は渡さないこと（経路名・状態・件数・時間のみ）。
class DeviceLog {
  DeviceLog._();

  static const int maxLines = 400;

  static const MethodChannel _channel = MethodChannel(
    'ytm_lyrics_ios/device_log',
  );

  static final ListQueue<String> _recent = ListQueue<String>();

  static bool get _nativeEnabled =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static void write(String tag, String message) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    final stamp = '${two(now.hour)}:${two(now.minute)}:${two(now.second)}.$ms';
    _recent.addLast('$stamp [$tag] $message');
    while (_recent.length > maxLines) {
      _recent.removeFirst();
    }
    if (!_nativeEnabled) return;
    _channel
        .invokeMethod<void>('log', '[$tag] $message')
        .catchError((Object _) {});
  }

  /// 直近の診断行（古い順）。
  static String dump() => _recent.join('\n');

  @visibleForTesting
  static void clearForTest() => _recent.clear();
}
