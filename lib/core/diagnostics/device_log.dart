import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS 実機のシステムログ（os_log）へ診断行を出す。
///
/// リリースビルドの iOS では Dart の print がシステムログに出ないため、
/// ネイティブ側の NSLog を経由する。曲名・videoId・URL・Cookie 等の
/// 識別情報や秘密情報は渡さないこと（経路名・状態・件数・時間のみ）。
class DeviceLog {
  DeviceLog._();

  static const MethodChannel _channel = MethodChannel(
    'ytm_lyrics_ios/device_log',
  );

  static bool get _enabled =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static void write(String tag, String message) {
    if (!_enabled) return;
    _channel
        .invokeMethod<void>('log', '[$tag] $message')
        .catchError((Object _) {});
  }
}
