import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/app_message.dart';

/// PC 側 `serve_web.mjs` が管理する YouTube Music 認証セッション状態。
class WebServerAuthStatus {
  const WebServerAuthStatus({
    required this.available,
    required this.signedIn,
    this.accountName,
    this.accountHandle,
    this.avatarUrl,
    this.savedAt,
    this.pcLoginRunning = false,
    this.pcLoginStatus = 'idle',
    this.pcLoginMessage,
  });

  static const WebServerAuthStatus unavailable = WebServerAuthStatus(
    available: false,
    signedIn: false,
  );

  factory WebServerAuthStatus.fromJson(Map<String, dynamic> json) {
    final savedRaw = json['savedAt'] as String?;
    return WebServerAuthStatus(
      available: json['available'] as bool? ?? true,
      signedIn: json['signedIn'] as bool? ?? false,
      accountName: json['accountName'] as String?,
      accountHandle: json['accountHandle'] as String?,
      avatarUrl: json['avatarUrl'] as String?,
      savedAt: savedRaw != null ? DateTime.tryParse(savedRaw) : null,
      pcLoginRunning: json['pcLoginRunning'] as bool? ?? false,
      pcLoginStatus: json['pcLoginStatus'] as String? ?? 'idle',
      pcLoginMessage: _serverMessage(
        (json['pcLoginMessage'] as String?) ?? (json['error'] as String?),
      ),
    );
  }

  final bool available;
  final bool signedIn;
  final String? accountName;
  final String? accountHandle;
  final String? avatarUrl;
  final DateTime? savedAt;
  final bool pcLoginRunning;
  final String pcLoginStatus;
  final AppMessage? pcLoginMessage;
}

AppMessage? _serverMessage(String? message) {
  if (message == null || message.isEmpty) return null;
  return AppMessage.server(message);
}

/// Web 版実行時にローカルサーバ（`/api/auth/*`）と連携して
/// PC ブラウザ経由 Google ログイン・サーバ管理セッション共有を行うクライアント。
class WebServerAuthClient {
  WebServerAuthClient({required this._dio, bool? isWeb})
    : _isWeb = isWeb ?? kIsWeb;

  final Dio _dio;
  final bool _isWeb;

  bool get isEnabled => _isWeb;

  Future<WebServerAuthStatus> fetchSession({CancelToken? cancelToken}) async {
    if (!_isWeb) {
      return WebServerAuthStatus.unavailable;
    }
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/api/auth/session',
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data == null || data['available'] != true) {
        return WebServerAuthStatus.unavailable;
      }
      return WebServerAuthStatus.fromJson(data);
    } catch (_) {
      return WebServerAuthStatus.unavailable;
    }
  }

  Future<WebServerAuthStatus> startPcBrowserLogin({
    CancelToken? cancelToken,
  }) async {
    if (!_isWeb) {
      return WebServerAuthStatus.unavailable;
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/auth/pc-login',
        data: const <String, dynamic>{},
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data == null) {
        return const WebServerAuthStatus(
          available: true,
          signedIn: false,
          pcLoginStatus: 'error',
          pcLoginMessage: AppMessage(AppMessageKind.pcEmptyResponse),
        );
      }
      return WebServerAuthStatus.fromJson(data);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        final parsed = WebServerAuthStatus.fromJson(
          Map<String, dynamic>.from(data),
        );
        return WebServerAuthStatus(
          available: true,
          signedIn: parsed.signedIn,
          accountName: parsed.accountName,
          accountHandle: parsed.accountHandle,
          avatarUrl: parsed.avatarUrl,
          savedAt: parsed.savedAt,
          pcLoginRunning: parsed.pcLoginRunning,
          pcLoginStatus: 'error',
          pcLoginMessage:
              parsed.pcLoginMessage ??
              const AppMessage(AppMessageKind.pcBrowserLaunchFailed),
        );
      }
      return const WebServerAuthStatus(
        available: true,
        signedIn: false,
        pcLoginStatus: 'error',
        pcLoginMessage: AppMessage(AppMessageKind.pcServerCommunicationFailed),
      );
    } catch (_) {
      return const WebServerAuthStatus(
        available: true,
        signedIn: false,
        pcLoginStatus: 'error',
        pcLoginMessage: AppMessage(AppMessageKind.pcBrowserLoginStartFailed),
      );
    }
  }

  Future<WebServerAuthStatus> cancelPcBrowserLogin({
    CancelToken? cancelToken,
  }) async {
    if (!_isWeb) {
      return WebServerAuthStatus.unavailable;
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/auth/pc-login/cancel',
        data: const <String, dynamic>{},
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data == null) {
        return WebServerAuthStatus.unavailable;
      }
      return WebServerAuthStatus.fromJson(data);
    } catch (_) {
      return WebServerAuthStatus.unavailable;
    }
  }

  Future<WebServerAuthStatus> saveCookieToServer(
    String rawCookie, {
    CancelToken? cancelToken,
  }) async {
    if (!_isWeb) {
      return WebServerAuthStatus.unavailable;
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/auth/session',
        data: {'cookie': rawCookie},
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data == null) {
        return WebServerAuthStatus.unavailable;
      }
      return WebServerAuthStatus.fromJson(data);
    } catch (_) {
      return WebServerAuthStatus.unavailable;
    }
  }

  Future<void> clearServerSession({CancelToken? cancelToken}) async {
    if (!_isWeb) {
      return;
    }
    try {
      await _dio.delete<dynamic>('/api/auth/session', cancelToken: cancelToken);
    } catch (_) {}
  }
}
