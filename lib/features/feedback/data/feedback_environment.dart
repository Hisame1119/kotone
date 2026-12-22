import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../domain/feedback_models.dart';
import 'feedback_environment_stub.dart'
    if (dart.library.io) 'feedback_environment_io.dart';

/// 受け口の許可リストに合わせたプラットフォーム名。
String feedbackPlatformName({
  required bool isWeb,
  required TargetPlatform platform,
}) {
  if (isWeb) return 'other';
  return switch (platform) {
    TargetPlatform.iOS => 'ios',
    TargetPlatform.android => 'android',
    TargetPlatform.windows => 'windows',
    TargetPlatform.linux => 'linux',
    TargetPlatform.macOS => 'macos',
    TargetPlatform.fuchsia => 'other',
  };
}

/// 現在の環境情報。バージョン・ビルドは表示と送信で同じ値を使う。
FeedbackEnvironment currentFeedbackEnvironment(PackageInfo info) {
  return FeedbackEnvironment(
    appVersion: info.version,
    buildNumber: int.tryParse(info.buildNumber),
    platform: feedbackPlatformName(
      isWeb: kIsWeb,
      platform: defaultTargetPlatform,
    ),
    osVersion: feedbackOsVersion(),
  );
}
