import 'dart:convert';

import '../../../core/app_message.dart';

/// Google / YouTube Music 認証 Cookie とアカウント基本情報。
class YtmAuthCredentials {
  const YtmAuthCredentials({
    required this.rawCookie,
    required this.sapisid,
    required this.savedAt,
    this.accountName,
    this.accountHandle,
    this.avatarUrl,
    this.isServerManaged = false,
  });

  factory YtmAuthCredentials.fromJson(Map<String, dynamic> json) {
    return YtmAuthCredentials(
      rawCookie: (json['rawCookie'] as String? ?? '').trim(),
      sapisid: (json['sapisid'] as String? ?? '').trim(),
      accountName: json['accountName'] as String?,
      accountHandle: json['accountHandle'] as String?,
      avatarUrl: json['avatarUrl'] as String?,
      savedAt:
          DateTime.tryParse(json['savedAt'] as String? ?? '') ?? DateTime.now(),
      isServerManaged: json['isServerManaged'] as bool? ?? false,
    );
  }

  final String rawCookie;
  final String sapisid;
  final String? accountName;
  final String? accountHandle;
  final String? avatarUrl;
  final DateTime savedAt;
  final bool isServerManaged;

  bool get isValid =>
      isServerManaged || (rawCookie.isNotEmpty && sapisid.isNotEmpty);

  /// 生の Cookie 文字列（または `Cookie: ...` / JS JSON エスケープ文字列）から認証情報を抽出する。
  static YtmAuthCredentials? parseFromCookieHeader(
    String rawInput, {
    DateTime? now,
  }) {
    var normalized = rawInput.trim();
    if (normalized.isEmpty) {
      return null;
    }

    if (normalized.startsWith('"') && normalized.endsWith('"')) {
      try {
        final decoded = jsonDecode(normalized);
        if (decoded is String) {
          normalized = decoded.trim();
        }
      } catch (_) {
        normalized = normalized.substring(1, normalized.length - 1).trim();
      }
    }

    if (normalized.toLowerCase().startsWith('cookie:')) {
      normalized = normalized.substring('cookie:'.length).trim();
    }
    normalized = normalized.replaceAll(RegExp(r'[\r\n]+'), '; ').trim();

    if (normalized.isEmpty) {
      return null;
    }

    final cookieMap = <String, String>{};
    for (final part in normalized.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final eqIdx = trimmed.indexOf('=');
      if (eqIdx <= 0) continue;
      final key = trimmed.substring(0, eqIdx).trim();
      final val = trimmed.substring(eqIdx + 1).trim();
      if (key.isEmpty || val.isEmpty) continue;
      cookieMap[key] = val;
    }

    final sapisid =
        cookieMap['SAPISID'] ??
        cookieMap['__Secure-3PAPISID'] ??
        cookieMap['__Secure-1PAPISID'];
    if (sapisid == null || sapisid.isEmpty) {
      return null;
    }

    return YtmAuthCredentials(
      rawCookie: normalized,
      sapisid: sapisid,
      savedAt: now ?? DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'rawCookie': rawCookie,
      'sapisid': sapisid,
      'savedAt': savedAt.toUtc().toIso8601String(),
      if (accountName != null) 'accountName': accountName,
      if (accountHandle != null) 'accountHandle': accountHandle,
      if (avatarUrl != null) 'avatarUrl': avatarUrl,
      if (isServerManaged) 'isServerManaged': true,
    };
  }

  YtmAuthCredentials copyWith({
    String? rawCookie,
    String? sapisid,
    String? accountName,
    String? accountHandle,
    String? avatarUrl,
    DateTime? savedAt,
    bool? isServerManaged,
  }) {
    return YtmAuthCredentials(
      rawCookie: rawCookie ?? this.rawCookie,
      sapisid: sapisid ?? this.sapisid,
      accountName: accountName ?? this.accountName,
      accountHandle: accountHandle ?? this.accountHandle,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      savedAt: savedAt ?? this.savedAt,
      isServerManaged: isServerManaged ?? this.isServerManaged,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmAuthCredentials &&
          runtimeType == other.runtimeType &&
          rawCookie == other.rawCookie &&
          sapisid == other.sapisid &&
          accountName == other.accountName &&
          accountHandle == other.accountHandle &&
          avatarUrl == other.avatarUrl &&
          savedAt == other.savedAt &&
          isServerManaged == other.isServerManaged;

  @override
  int get hashCode => Object.hash(
    rawCookie,
    sapisid,
    accountName,
    accountHandle,
    avatarUrl,
    savedAt,
    isServerManaged,
  );
}

/// Google アカウント連携状態。
class YtmAuthState {
  const YtmAuthState({
    this.credentials,
    this.isLoading = false,
    this.errorMessage,
    this.feedRevision = 0,
  });

  final YtmAuthCredentials? credentials;
  final bool isLoading;
  final AppMessage? errorMessage;
  final int feedRevision;

  bool get isSignedIn => credentials?.isValid == true;

  /// アカウント別にフィードキャッシュを分離するための非秘密スコープ文字列。
  String get feedCacheScope {
    final creds = credentials;
    if (creds == null || !creds.isValid) {
      return 'guest';
    }
    if (creds.isServerManaged) {
      return 'server';
    }
    return 'cookie_${_digestScopeHex(creds.sapisid)}';
  }

  YtmAuthState copyWith({
    YtmAuthCredentials? credentials,
    bool clearCredentials = false,
    bool? isLoading,
    AppMessage? errorMessage,
    bool clearErrorMessage = false,
    int? feedRevision,
  }) {
    return YtmAuthState(
      credentials: clearCredentials ? null : (credentials ?? this.credentials),
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      feedRevision: feedRevision ?? this.feedRevision,
    );
  }
}

String _digestScopeHex(String input) {
  var h1 = 0x811c9dc5;
  var h2 = 0x00001505;
  for (final unit in input.codeUnits) {
    h1 = ((h1 * 33) ^ unit) & 0xffffffff;
    h2 = ((h2 * 65599) + unit) & 0xffffffff;
  }
  return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
}
