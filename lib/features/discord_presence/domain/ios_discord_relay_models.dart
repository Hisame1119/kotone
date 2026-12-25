import 'package:flutter/foundation.dart' show immutable;

import 'discord_presence_models.dart';

/// Build-time and protocol configuration for iOS-to-PC Discord Presence relay.
abstract final class IosDiscordRelayConfig {
  /// Default production relay base URL (overridable via `--dart-define`).
  static const String defaultRelayUrl = String.fromEnvironment(
    'KOTONE_PRESENCE_RELAY_URL',
    defaultValue: 'https://kotone-presence.hisameria.com',
  );

  /// Unambiguous 32-character pairing code alphabet (matches `relay/` and `pc/`).
  static const String pairingAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// Periodic heartbeat interval while audio/video playback is active on iOS.
  static const Duration heartbeatInterval = Duration(seconds: 30);

  /// Validates that [raw] is an `https://` URL (or loopback `http://` for local dev).
  static bool isAllowedRelayUrl(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return true;
    if (scheme == 'http') {
      final host = uri.host.toLowerCase();
      return host == '127.0.0.1' || host == 'localhost' || host == '::1';
    }
    return false;
  }

  static String normalizedRelayUrl(String raw) {
    var s = raw.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}

/// Normalized 8-character pairing code split into 4-char `sessionCode` + 4-char `pin`.
@immutable
class IosDiscordPairingCode {
  const IosDiscordPairingCode({required this.sessionCode, required this.pin});

  final String sessionCode;
  final String pin;

  String get formatted => '$sessionCode-$pin';

  /// Strips whitespace and hyphens, uppercases, and validates 8 chars in [IosDiscordRelayConfig.pairingAlphabet].
  static IosDiscordPairingCode? tryParse(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\s-]+'), '').toUpperCase();
    if (cleaned.length != 8) return null;
    for (var i = 0; i < 8; i++) {
      if (!IosDiscordRelayConfig.pairingAlphabet.contains(cleaned[i])) {
        return null;
      }
    }
    return IosDiscordPairingCode(
      sessionCode: cleaned.substring(0, 4),
      pin: cleaned.substring(4, 8),
    );
  }
}

/// Parsed deep link from `kotone://app/discord-pair?c=XXXX-XXXX`.
///
/// Only carries the ephemeral pairing code; never auto-submits without explicit user tap.
@immutable
class IosDiscordPairDeepLink {
  const IosDiscordPairDeepLink({required this.code});

  final IosDiscordPairingCode code;

  static IosDiscordPairDeepLink? tryParse(String rawUri) {
    final uri = Uri.tryParse(rawUri.trim());
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() != 'kotone') return null;
    if (uri.host.toLowerCase() != 'app') return null;
    if (uri.path != '/discord-pair') return null;
    final rawCode = uri.queryParameters['c'];
    if (rawCode == null) return null;
    final parsed = IosDiscordPairingCode.tryParse(rawCode);
    if (parsed == null) return null;
    return IosDiscordPairDeepLink(code: parsed);
  }
}

final RegExp _uuidV4Pattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// Device-local pairing credentials stored in Keychain (excluded from settings backups).
@immutable
class IosDiscordPairingCredentials {
  const IosDiscordPairingCredentials({
    required this.pcHostId,
    required this.pairId,
    required this.phoneToken,
    required this.e2eeKeyBase64,
    this.lastSeq = 0,
  });

  final String pcHostId;
  final String pairId;
  final String phoneToken;
  final String e2eeKeyBase64;
  final int lastSeq;

  bool get isValid =>
      _uuidV4Pattern.hasMatch(pcHostId) &&
      _uuidV4Pattern.hasMatch(pairId) &&
      phoneToken.length >= 32 &&
      e2eeKeyBase64.length >= 43 &&
      lastSeq >= 0;

  IosDiscordPairingCredentials copyWith({int? lastSeq}) =>
      IosDiscordPairingCredentials(
        pcHostId: pcHostId,
        pairId: pairId,
        phoneToken: phoneToken,
        e2eeKeyBase64: e2eeKeyBase64,
        lastSeq: lastSeq ?? this.lastSeq,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'pc_host_id': pcHostId,
    'pair_id': pairId,
    'phone_token': phoneToken,
    'e2ee_key': e2eeKeyBase64,
    'last_seq': lastSeq,
  };

  static IosDiscordPairingCredentials? fromJson(Map<String, dynamic> json) {
    final pcHostId = json['pc_host_id'];
    final pairId = json['pair_id'];
    final phoneToken = json['phone_token'];
    final e2eeKey = json['e2ee_key'];
    final lastSeq = json['last_seq'];
    if (pcHostId is! String ||
        pairId is! String ||
        phoneToken is! String ||
        e2eeKey is! String) {
      return null;
    }
    final parsedSeq = lastSeq is int && lastSeq >= 0 ? lastSeq : 0;
    final creds = IosDiscordPairingCredentials(
      pcHostId: pcHostId,
      pairId: pairId,
      phoneToken: phoneToken,
      e2eeKeyBase64: e2eeKey,
      lastSeq: parsedSeq,
    );
    return creds.isValid ? creds : null;
  }
}

/// User-visible status shown in Settings > Connections > Discord on iOS.
enum IosDiscordShareStatus {
  unpaired,
  disabled,
  idle,
  sharing,
  pcOffline,
  error,
  revoked,
}

/// Plaintext payload encrypted into ChaCha20-Poly1305 before reaching the relay.
@immutable
class IosDiscordPresencePayload {
  const IosDiscordPresencePayload({
    required this.active,
    required this.title,
    required this.artist,
    this.album,
    this.artworkUrl,
    required this.positionMs,
    required this.durationMs,
  });

  final bool active;
  final String title;
  final String artist;
  final String? album;
  final String? artworkUrl;
  final int positionMs;
  final int durationMs;

  factory IosDiscordPresencePayload.fromActivity(
    DiscordPresenceActivity activity, {
    required int nowEpochMs,
  }) {
    final posMs = (nowEpochMs - activity.startTimestampMs).clamp(0, 86400000);
    final endMs = activity.endTimestampMs;
    final durMs = (endMs != null && endMs > activity.startTimestampMs)
        ? (endMs - activity.startTimestampMs)
        : 0;
    return IosDiscordPresencePayload(
      active: true,
      title: activity.details,
      artist: activity.state ?? '',
      album: activity.largeText,
      artworkUrl: activity.largeImageUrl,
      positionMs: posMs,
      durationMs: durMs,
    );
  }

  /// Matches `pc/src/ios_presence.rs` `DecryptedPresence` field order and names.
  Map<String, Object?> toWireJson() => <String, Object?>{
    'v': 1,
    'active': active,
    'title': title,
    'artist': artist,
    'album': album,
    'artwork_url': artworkUrl,
    'position_ms': positionMs < 0 ? 0 : positionMs,
    'duration_ms': durationMs < 0 ? 0 : durationMs,
  };
}
