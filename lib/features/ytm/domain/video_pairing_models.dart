import 'ytm_models.dart';

/// Media classification of a playable track for song/video mode.
enum YtmTrackMediaKind { songOnly, paired, videoOnly }

/// Logical media presentation mode for the main player.
enum PlayerMediaMode { song, video }

/// Resolved song/video pairing for a playable track.
class YtmTrackPairing {
  const YtmTrackPairing._({
    required this.kind,
    required this.canonicalTrack,
    this.videoTrack,
    this.videoOffsetMs = 0,
    this.fromOfficialCounterpart = false,
  });

  /// Audio-only song with no matched official music video.
  const YtmTrackPairing.songOnly(YtmTrack songTrack)
    : this._(kind: YtmTrackMediaKind.songOnly, canonicalTrack: songTrack);

  /// Standalone video item without an audio-only song counterpart.
  const YtmTrackPairing.videoOnly(YtmTrack videoTrack)
    : this._(
        kind: YtmTrackMediaKind.videoOnly,
        canonicalTrack: videoTrack,
        videoTrack: videoTrack,
      );

  /// Song (`ATV`) paired with its official music video (`OMV`).
  ///
  /// [videoOffsetMs] is normalized to `videoPosMs - songPosMs`: positive when
  /// the music video has an intro before the song starts, negative when the
  /// video starts later than the song.
  const YtmTrackPairing.paired({
    required YtmTrack songTrack,
    required YtmTrack videoTrack,
    int videoOffsetMs = 0,
    bool fromOfficialCounterpart = false,
  }) : this._(
         kind: YtmTrackMediaKind.paired,
         canonicalTrack: songTrack,
         videoTrack: videoTrack,
         videoOffsetMs: videoOffsetMs,
         fromOfficialCounterpart: fromOfficialCounterpart,
       );

  final YtmTrackMediaKind kind;

  /// Canonical track used for queue identity, likes, history, and lyrics.
  final YtmTrack canonicalTrack;

  /// Track whose video stream is played in video mode (null for [songOnly]).
  final YtmTrack? videoTrack;

  /// Normalized offset `videoPosMs - songPosMs` (0 for non-paired or unknown).
  final int videoOffsetMs;

  /// Whether this pair came from InnerTube's official `counterpart` payload.
  final bool fromOfficialCounterpart;

  /// Whether the user can toggle between song/thumbnail and video mode.
  bool get canSwitchToVideo => kind != YtmTrackMediaKind.songOnly;

  /// Whether this track is a standalone video item (thumbnail <-> video toggle).
  bool get isVideoOnly => kind == YtmTrackMediaKind.videoOnly;

  /// Returns the videoId whose stream should play for [mode].
  String playbackVideoIdFor(PlayerMediaMode mode) {
    if (mode == PlayerMediaMode.video && videoTrack != null) {
      return videoTrack!.videoId;
    }
    return canonicalTrack.videoId;
  }

  /// Maps a canonical song timeline position to the paired video timeline.
  int toVideoPositionMs(int songPosMs, {int? maxDurationMs}) {
    final shifted = kind == YtmTrackMediaKind.paired
        ? songPosMs + videoOffsetMs
        : songPosMs;
    if (maxDurationMs != null && maxDurationMs > 0) {
      return shifted.clamp(0, maxDurationMs);
    }
    return shifted < 0 ? 0 : shifted;
  }

  /// Maps a paired video timeline position back to the canonical song timeline.
  int toSongPositionMs(int videoPosMs, {int? maxDurationMs}) {
    final shifted = kind == YtmTrackMediaKind.paired
        ? videoPosMs - videoOffsetMs
        : videoPosMs;
    if (maxDurationMs != null && maxDurationMs > 0) {
      return shifted.clamp(0, maxDurationMs);
    }
    return shifted < 0 ? 0 : shifted;
  }

  /// Additional lyrics offset applied while playing the paired music video.
  ///
  /// Lyrics evaluation uses `playbackPosMs + offsetMs`. When the video plays at
  /// `songPosMs + videoOffsetMs`, adding `-videoOffsetMs` aligns lyrics back to
  /// `songPosMs`.
  int lyricsOffsetAdjustmentMs(PlayerMediaMode mode) {
    if (mode == PlayerMediaMode.video && kind == YtmTrackMediaKind.paired) {
      return -videoOffsetMs;
    }
    return 0;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmTrackPairing &&
          kind == other.kind &&
          canonicalTrack == other.canonicalTrack &&
          videoTrack == other.videoTrack &&
          videoOffsetMs == other.videoOffsetMs &&
          fromOfficialCounterpart == other.fromOfficialCounterpart;

  @override
  int get hashCode => Object.hash(
    kind,
    canonicalTrack,
    videoTrack,
    videoOffsetMs,
    fromOfficialCounterpart,
  );
}

/// Resolves the logical [PlayerMediaMode] from [pairing] and the user's
/// session preference.
///
/// Defaults:
/// - Paired tracks start in [PlayerMediaMode.song] unless the user chose video.
/// - Video-only tracks start in [PlayerMediaMode.video] unless the user chose song.
/// - Song-only tracks are always [PlayerMediaMode.song].
PlayerMediaMode resolveActiveMediaMode(
  YtmTrackPairing? pairing,
  bool? userPreferredVideoMode, {
  required bool videoSupported,
  YtmTrack? fallbackTrack,
}) {
  // Environments without a video backend (the web edition) always stay in
  // song mode, including video-only tracks and a saved video preference.
  if (!videoSupported) return PlayerMediaMode.song;
  if (pairing != null) {
    return switch (pairing.kind) {
      YtmTrackMediaKind.songOnly => PlayerMediaMode.song,
      YtmTrackMediaKind.paired =>
        (userPreferredVideoMode ?? false)
            ? PlayerMediaMode.video
            : PlayerMediaMode.song,
      YtmTrackMediaKind.videoOnly =>
        (userPreferredVideoMode ?? true)
            ? PlayerMediaMode.video
            : PlayerMediaMode.song,
    };
  }
  if (fallbackTrack != null && fallbackTrack.isVideoTrack) {
    return (userPreferredVideoMode ?? true)
        ? PlayerMediaMode.video
        : PlayerMediaMode.song;
  }
  return PlayerMediaMode.song;
}
