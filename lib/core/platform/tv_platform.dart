import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/painting.dart' show ImageCache;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Reduced decoded image cache limits for low-RAM Google TV / Android TV hosts
/// (often 1.5-2 GB RAM) to prevent ZRAM swap thrashing.
const int kTvImageCacheMaxBytes = 32 << 20;
const int kTvImageCacheMaxCount = 150;

/// Applies [kTvImageCacheMaxBytes] and [kTvImageCacheMaxCount] to [cache].
void configureTvImageCache(ImageCache cache) {
  cache.maximumSizeBytes = kTvImageCacheMaxBytes;
  cache.maximumSize = kTvImageCacheMaxCount;
}

/// Compile-time override to launch the TV UI shell on non-TV devices for
/// development and verification (`--dart-define=KOTONE_FORCE_TV_MODE=true`).
const bool kForceTvMode = bool.fromEnvironment(
  'KOTONE_FORCE_TV_MODE',
  defaultValue: false,
);

/// Platform bridge for Android TV / Google TV detection, deep links, and
/// in-app APK self-update installation.
abstract class TvPlatformService {
  Future<bool> isTv();

  Future<String> getDeviceName();

  Future<String?> takeInitialTvLoginLink();

  Stream<String> get tvLoginLinksStream;

  Future<String?> getUpdateCacheDir();

  Future<bool> canRequestPackageInstalls();

  Future<bool> openUnknownAppSourcesSettings();

  Future<bool> installApk(String path);
}

class MethodChannelTvPlatformService implements TvPlatformService {
  const MethodChannelTvPlatformService();

  static const MethodChannel _methodChannel = MethodChannel(
    'ytm_lyrics_ios/tv_platform',
  );
  static const EventChannel _linkEventChannel = EventChannel(
    'ytm_lyrics_ios/tv_login_links',
  );

  bool get _isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _isMobileNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  Future<bool> isTv() async {
    if (kForceTvMode) return true;
    if (!_isAndroidNative) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('isTv') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<String> getDeviceName() async {
    if (!_isMobileNative) return 'Google TV';
    try {
      final raw = await _methodChannel.invokeMethod<String>('getDeviceName');
      final cleaned = raw?.trim();
      if (cleaned != null && cleaned.isNotEmpty) {
        return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
      }
    } on PlatformException {
      // Fallback to a generic TV label when the platform cannot provide one.
    } on MissingPluginException {
      // No-op in tests or unsupported platforms.
    }
    return 'Google TV';
  }

  @override
  Future<String?> takeInitialTvLoginLink() async {
    if (!_isMobileNative) return null;
    try {
      final raw = await _methodChannel.invokeMethod<String>(
        'takeInitialTvLoginLink',
      );
      final cleaned = raw?.trim();
      return (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Stream<String> get tvLoginLinksStream {
    if (!_isMobileNative) return const Stream<String>.empty();
    return _linkEventChannel
        .receiveBroadcastStream()
        .where((event) => event is String && event.trim().isNotEmpty)
        .map((event) => (event as String).trim())
        .handleError((Object _) {});
  }

  @override
  Future<String?> getUpdateCacheDir() async {
    if (!_isAndroidNative) return null;
    try {
      final dir = await _methodChannel.invokeMethod<String>(
        'getUpdateCacheDir',
      );
      final cleaned = dir?.trim();
      return (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> canRequestPackageInstalls() async {
    if (!_isAndroidNative) return false;
    try {
      return await _methodChannel.invokeMethod<bool>(
            'canRequestPackageInstalls',
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openUnknownAppSourcesSettings() async {
    if (!_isAndroidNative) return false;
    try {
      return await _methodChannel.invokeMethod<bool>(
            'openUnknownAppSourcesSettings',
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> installApk(String path) async {
    if (!_isAndroidNative) return false;
    try {
      return await _methodChannel.invokeMethod<bool>(
            'installApk',
            <String, dynamic>{'path': path},
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Detects whether the current host is a Google TV / Android TV device once at
/// application startup.
Future<bool> detectIsTvDevice({
  TvPlatformService service = const MethodChannelTvPlatformService(),
}) async {
  if (kForceTvMode) return true;
  return service.isTv();
}

final tvPlatformServiceProvider = Provider<TvPlatformService>(
  (ref) => const MethodChannelTvPlatformService(),
);

/// Whether the app is running in Google TV / Android TV 10-foot UI mode.
/// Overridden in `main.dart` at startup and in widget/unit tests.
final isTvModeProvider = Provider<bool>((ref) => kForceTvMode);
