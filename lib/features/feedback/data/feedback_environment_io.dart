import 'dart:io';

/// OS バージョン文字列（例: iOS のバージョン表記）。長さの切り詰めは
/// 送信内容の組み立て側で行う。
String feedbackOsVersion() {
  try {
    return Platform.operatingSystemVersion;
  } catch (_) {
    return '';
  }
}
