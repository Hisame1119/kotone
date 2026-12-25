import 'package:flutter/foundation.dart' show immutable;

import '../../player/domain/player_models.dart';
import '../../player/presentation/providers/playback_owner_provider.dart';
import '../../ytm/domain/video_pairing_models.dart';
import '../../ytm/domain/ytm_models.dart';

/// Discord Rich Presence configuration resolved at build time.
abstract final class DiscordPresenceConfig {
  /// Public Kotone Discord Application ID (overridable via `--dart-define`).
  static const String defaultAppId = String.fromEnvironment(
    'KOTONE_DISCORD_APP_ID',
    defaultValue: '1585672125065199778',
  );

  /// Display name shown in "Listening to Kotone".
  static const String appDisplayName = 'Kotone';

  static final BigInt _maxUint64 = (BigInt.one << 64) - BigInt.one;
  static final RegExp _positiveDecimal = RegExp(r'^[1-9][0-9]*$');

  /// Validates that [raw] is a non-empty unsigned 64-bit decimal Snowflake ID.
  static bool isValidAppId(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty || !_positiveDecimal.hasMatch(trimmed)) {
      return false;
    }
    final parsed = BigInt.tryParse(trimmed);
    return parsed != null && parsed > BigInt.zero && parsed <= _maxUint64;
  }
}

/// Which activity field Discord prioritizes in the member list status text.
enum DiscordStatusDisplayType { name, details, state }

/// Immutable Discord Rich Presence payload for the Android direct route.
@immutable
class DiscordPresenceActivity {
  const DiscordPresenceActivity({
    required this.name,
    required this.details,
    required this.startTimestampMs,
    this.state,
    this.largeText,
    this.largeImageUrl,
    this.endTimestampMs,
    this.statusDisplayType = DiscordStatusDisplayType.details,
  });

  /// Matches PC (`pc/src/discord.rs:307-325`): ignore clock jitter under 2s.
  static const int timestampDriftToleranceMs = 2000;

  /// Discord text field limits (2..128 Unicode code points).
  static const int minFieldCodePoints = 2;
  static const int maxFieldCodePoints = 128;

  /// Discord drops external artwork URLs longer than 256 characters.
  static const int maxArtworkUrlLength = 256;

  final String name;
  final String details;
  final String? state;
  final String? largeText;
  final String? largeImageUrl;
  final int startTimestampMs;
  final int? endTimestampMs;
  final DiscordStatusDisplayType statusDisplayType;

  /// Normalizes a text field for Discord (2..128 code points, padded with
  /// Braille Pattern Blank when length is 1, matching `pc/src/discord.rs`).
  static String? normalizeField(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final runes = trimmed.runes.take(maxFieldCodePoints).toList();
    while (runes.length < minFieldCodePoints) {
      runes.add(0x2800);
    }
    return String.fromCharCodes(runes);
  }

  /// Accepts only HTTPS artwork URLs up to [maxArtworkUrlLength] characters.
  /// Local `file://` paths and non-HTTPS URLs are rejected.
  static String? sanitizeArtworkUrl(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty || trimmed.length > maxArtworkUrlLength) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty) {
      return null;
    }
    return trimmed;
  }

  /// Returns `true` when [other] represents the same displayed card within
  /// [timestampDriftToleranceMs].
  bool sameAs(DiscordPresenceActivity other) {
    if (name != other.name ||
        details != other.details ||
        state != other.state ||
        largeText != other.largeText ||
        largeImageUrl != other.largeImageUrl ||
        statusDisplayType != other.statusDisplayType) {
      return false;
    }
    if ((startTimestampMs - other.startTimestampMs).abs() >=
        timestampDriftToleranceMs) {
      return false;
    }
    final aEnd = endTimestampMs;
    final bEnd = other.endTimestampMs;
    if (aEnd == null || bEnd == null) {
      return aEnd == null && bEnd == null;
    }
    return (aEnd - bEnd).abs() < timestampDriftToleranceMs;
  }

  /// Serializes this activity for the Android `MethodChannel`.
  Map<String, Object?> toChannelMap(String appId) => <String, Object?>{
    'appId': appId.trim(),
    'name': name,
    'details': details,
    'state': state,
    'largeText': largeText,
    'largeImageUrl': largeImageUrl,
    'startTimestampMs': startTimestampMs,
    'endTimestampMs': endTimestampMs,
    'statusDisplayType': statusDisplayType.name,
  };
}

/// Pure mapper from playback state to [DiscordPresenceActivity].
abstract final class DiscordPresenceMapper {
  static DiscordPresenceActivity? fromPlayback({
    required bool available,
    required bool enabled,
    required PlaybackOwner playbackOwner,
    required PlayerQueueState playerState,
    required int canonicalPositionMs,
    required int nowEpochMs,
  }) {
    if (!available || !enabled) return null;
    if (playbackOwner != PlaybackOwner.song) return null;
    if (playerState.status != PlayerPlaybackStatus.playing) return null;

    final track = playerState.canonicalCurrentTrack;
    if (track == null) return null;

    final details = DiscordPresenceActivity.normalizeField(track.title);
    if (details == null) return null;

    final state = DiscordPresenceActivity.normalizeField(track.artist);
    final largeImageUrl = DiscordPresenceActivity.sanitizeArtworkUrl(
      track.artworkUrl,
    );
    // Discord hover text (`large_text`) is attached to `large_image`.
    final largeText = largeImageUrl != null
        ? DiscordPresenceActivity.normalizeField(track.album)
        : null;

    final durationMs = _resolveCanonicalDurationMs(playerState, track);
    final clampedPosMs = _clampPositionMs(canonicalPositionMs, durationMs);
    final startMs = nowEpochMs >= clampedPosMs ? nowEpochMs - clampedPosMs : 0;
    final endMs = durationMs > 0 ? startMs + durationMs : null;

    return DiscordPresenceActivity(
      name: DiscordPresenceConfig.appDisplayName,
      details: details,
      state: state,
      largeText: largeText,
      largeImageUrl: largeImageUrl,
      startTimestampMs: startMs,
      endTimestampMs: endMs,
      statusDisplayType: DiscordStatusDisplayType.details,
    );
  }

  static int _resolveCanonicalDurationMs(
    PlayerQueueState playerState,
    YtmTrack track,
  ) {
    final trackDurationSec = track.durationSeconds;
    final trackDurationMs = (trackDurationSec != null && trackDurationSec > 0)
        ? trackDurationSec * 1000
        : 0;
    final pairing = playerState.currentPairing;
    if (playerState.isUsingVideoBackend &&
        pairing != null &&
        pairing.kind == YtmTrackMediaKind.paired) {
      return trackDurationMs > 0 ? trackDurationMs : playerState.durationMs;
    }
    if (playerState.durationMs > 0) {
      return playerState.durationMs;
    }
    return trackDurationMs;
  }

  static int _clampPositionMs(int positionMs, int durationMs) {
    if (positionMs <= 0) return 0;
    if (durationMs > 0 && positionMs > durationMs) return durationMs;
    return positionMs;
  }
}
