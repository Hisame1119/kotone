import '../../../core/app_message.dart';
import '../../lyrics/data/providers/lyrics_repository.dart';
import '../../ytm/domain/video_pairing_models.dart';
import '../../ytm/domain/ytm_models.dart';

/// リピート再生モード。
enum PlayerRepeatMode {
  off,
  all,
  one;

  PlayerRepeatMode next() {
    return switch (this) {
      PlayerRepeatMode.off => PlayerRepeatMode.all,
      PlayerRepeatMode.all => PlayerRepeatMode.one,
      PlayerRepeatMode.one => PlayerRepeatMode.off,
    };
  }
}

/// バックエンドの再生状態。
enum PlayerPlaybackStatus { idle, loading, playing, paused, completed, error }

/// バックエンド報告値と期待値（API メタデータ）から安全な総再生時間（ms）を決定する。
int reconcileDurationMs({required int expectedMs, required int reportedMs}) {
  if (reportedMs <= 0) {
    return expectedMs > 0 ? expectedMs : 0;
  }
  if (expectedMs <= 0) {
    return reportedMs;
  }
  final diffMs = (reportedMs - expectedMs).abs();
  final ratio = reportedMs / expectedMs;
  if (diffMs <= 5000 || (ratio >= 0.85 && ratio <= 1.15)) {
    return reportedMs;
  }
  return expectedMs;
}

/// Where the media of a partly loaded stream ends (ms), or null if the source
/// looks complete or cannot be judged (#221).
///
/// YouTube's fragmented MP4 declares the full length and also carries a length
/// per fragment. iOS reports the sum, so a complete source reports about twice
/// [declaredMs]. If loading broke off, the sum covers only the fragments that
/// arrived, and iOS plays the rest of the timeline as silence.
int? audibleEndMs({required int declaredMs, required int rawMs}) {
  const toleranceMs = 2000;
  if (declaredMs <= 0 ||
      rawMs <= declaredMs + toleranceMs ||
      rawMs >= declaredMs * 2 - toleranceMs) {
    return null;
  }
  return rawMs - declaredMs;
}

/// オーディオバックエンドが通知するスナップショット状態。
class AudioBackendState {
  const AudioBackendState({
    required this.status,
    required this.durationMs,
    this.rawDurationMs = 0,
    this.missingMediaFromMs,
    this.errorMessage,
  });

  final PlayerPlaybackStatus status;
  final int durationMs;

  /// Length as reported by the engine, for sources that [audibleEndMs] can
  /// judge. 0 for all others.
  final int rawDurationMs;

  /// Set when the engine ran out of media in the middle of the song: where the
  /// loaded media ends. Nothing is audible from there on (#221).
  final int? missingMediaFromMs;
  final AppMessage? errorMessage;
}

/// 再生キュー・周辺情報・ライブラリ状態を保持するルート状態。
class PlayerQueueState {
  const PlayerQueueState({
    this.queue = const [],
    this.currentIndex = -1,
    this.shuffle = false,
    this.repeatMode = PlayerRepeatMode.off,
    this.status = PlayerPlaybackStatus.idle,
    this.isLoadingStream = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.volume = 0.85,
    this.errorMessage,
    this.relatedShelves = const [],
    this.isLoadingRelated = false,
    this.lyricsOutcome,
    this.isLoadingLyrics = false,
    this.likedVideoIds = const {},
    this.currentTrackLikeCount,
    this.recentTracks = const [],
    this.localRecentTracks = const [],
    this.remoteHistoryIds = const {},
    this.searchHistory = const [],
    this.autoplayTracks = const [],
    this.sleepTimerEndsAt,
    this.sleepTimerAtTrackEnd = false,
    this.sleepTimerCancelNotice = 0,
    this.resumeCandidateDismissed = false,
    this.activeMediaMode = PlayerMediaMode.song,
    this.userPreferredVideoMode,
    this.currentPairing,
    this.isResolvingPairing = false,
    this.isUsingVideoBackend = false,
    this.isVideoSurfaceVisible = false,
  });

  final List<YtmTrack> queue;
  final int currentIndex;
  final bool shuffle;
  final PlayerRepeatMode repeatMode;
  final PlayerPlaybackStatus status;
  final bool isLoadingStream;
  final int positionMs;
  final int durationMs;
  final double volume;
  final AppMessage? errorMessage;
  final List<YtmShelf> relatedShelves;
  final bool isLoadingRelated;
  final LyricsFetchOutcome? lyricsOutcome;
  final bool isLoadingLyrics;
  final Set<String> likedVideoIds;

  /// Transient like count for the currently playing track (never persisted).
  final int? currentTrackLikeCount;

  /// 「最近再生した曲」の表示用（端末内の履歴と公式履歴をまとめたもの）。
  final List<YtmTrack> recentTracks;

  /// この端末で再生した曲（新しい順、端末に保存する分）。
  final List<YtmTrack> localRecentTracks;

  /// 取得済みの公式履歴に含まれる videoId（未取得・未ログインなら空）。
  final Set<String> remoteHistoryIds;
  final List<String> searchHistory;

  /// キューの後に自動再生する関連曲（キュー画面で薄く表示）。
  final List<YtmTrack> autoplayTracks;

  /// スリープタイマーの発火時刻（時間指定時）。
  final DateTime? sleepTimerEndsAt;

  /// スリープタイマーが「この曲の終了時」か。
  final bool sleepTimerAtTrackEnd;

  /// Goes up each time moving to another song or station cancelled "at end of
  /// this track", to tell the user once.
  final int sleepTimerCancelNotice;

  /// 「キューを閉じる」で再開候補を閉じたか。履歴自体は消さず、
  /// 次に曲を再生するまでミニプレイヤーの候補として出さない。
  final bool resumeCandidateDismissed;

  /// Logical media presentation mode for the current track.
  final PlayerMediaMode activeMediaMode;

  /// Session-scoped user preference (`true` = video, `false` = song, `null` = default).
  final bool? userPreferredVideoMode;

  /// Resolved song/video pairing for the current track.
  final YtmTrackPairing? currentPairing;

  /// Whether song/video pairing is currently being resolved.
  final bool isResolvingPairing;

  /// Whether [VideoPlaybackBackend] is currently driving playback.
  final bool isUsingVideoBackend;

  /// Whether a UI video surface is currently visible and eligible for video playback.
  final bool isVideoSurfaceVisible;

  bool get hasSleepTimer => sleepTimerEndsAt != null || sleepTimerAtTrackEnd;

  YtmTrack? get currentTrack =>
      (currentIndex >= 0 && currentIndex < queue.length)
      ? queue[currentIndex]
      : null;

  /// Canonical track identity (`ATV` song when paired, otherwise [currentTrack]).
  YtmTrack? get canonicalCurrentTrack =>
      currentPairing?.canonicalTrack ?? currentTrack;

  /// Whether the current track can switch between song/thumbnail and video mode.
  bool get canSwitchToVideo => currentPairing?.canSwitchToVideo ?? false;

  /// Whether per-track lyrics timing is split into song and video modes
  /// (paired tracks that have distinct song and video streams).
  bool get hasSeparateVideoLyricsTiming =>
      currentPairing?.kind == YtmTrackMediaKind.paired;

  /// Whether the video-specific per-track lyrics timing applies right now.
  ///
  /// True only for paired tracks while the video backend is actively playing
  /// (not during song mode, TV cast, offline audio fallback, or video-only
  /// tracks that keep one stream across thumbnail/video toggles).
  bool get usesVideoLyricsTiming =>
      hasSeparateVideoLyricsTiming && isUsingVideoBackend;

  /// Lyrics offset adjustment applied while playing a paired music video.
  int get activeVideoLyricsOffsetMs =>
      (isUsingVideoBackend && currentPairing != null)
      ? currentPairing!.lyricsOffsetAdjustmentMs(PlayerMediaMode.video)
      : 0;

  bool get isPlaying => status == PlayerPlaybackStatus.playing;

  /// 何も再生していない時にミニプレイヤーへ出す、最後に再生した曲。
  YtmTrack? get resumeCandidate =>
      currentTrack == null && !resumeCandidateDismissed
      ? recentTracks.firstOrNull
      : null;

  /// 候補が公式履歴から来た、この端末の最後の再生とは違う曲か。
  bool get resumeFromOtherDevice {
    final candidate = resumeCandidate;
    return candidate != null &&
        remoteHistoryIds.contains(candidate.videoId) &&
        localRecentTracks.firstOrNull?.videoId != candidate.videoId;
  }

  /// ミニプレイヤーを出すか（再生中の曲または候補がある）。
  bool get hasMiniPlayerContent =>
      currentTrack != null || resumeCandidate != null;

  bool get isCurrentLiked {
    final canonical = canonicalCurrentTrack;
    if (canonical != null && likedVideoIds.contains(canonical.videoId)) {
      return true;
    }
    final track = currentTrack;
    return track != null && likedVideoIds.contains(track.videoId);
  }

  bool get hasNext =>
      queue.isNotEmpty &&
      (repeatMode != PlayerRepeatMode.off ||
          shuffle ||
          currentIndex + 1 < queue.length);

  bool get hasPrevious => queue.isNotEmpty;

  PlayerQueueState copyWith({
    List<YtmTrack>? queue,
    int? currentIndex,
    bool? shuffle,
    PlayerRepeatMode? repeatMode,
    PlayerPlaybackStatus? status,
    bool? isLoadingStream,
    int? positionMs,
    int? durationMs,
    double? volume,
    AppMessage? errorMessage,
    bool clearErrorMessage = false,
    List<YtmShelf>? relatedShelves,
    bool? isLoadingRelated,
    LyricsFetchOutcome? lyricsOutcome,
    bool clearLyricsOutcome = false,
    bool? isLoadingLyrics,
    Set<String>? likedVideoIds,
    int? currentTrackLikeCount,
    bool clearCurrentTrackLikeCount = false,
    List<YtmTrack>? recentTracks,
    List<YtmTrack>? localRecentTracks,
    Set<String>? remoteHistoryIds,
    List<String>? searchHistory,
    List<YtmTrack>? autoplayTracks,
    DateTime? sleepTimerEndsAt,
    bool clearSleepTimerEndsAt = false,
    bool? sleepTimerAtTrackEnd,
    int? sleepTimerCancelNotice,
    bool? resumeCandidateDismissed,
    PlayerMediaMode? activeMediaMode,
    bool? userPreferredVideoMode,
    bool clearUserPreferredVideoMode = false,
    YtmTrackPairing? currentPairing,
    bool clearCurrentPairing = false,
    bool? isResolvingPairing,
    bool? isUsingVideoBackend,
    bool? isVideoSurfaceVisible,
  }) {
    return PlayerQueueState(
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      shuffle: shuffle ?? this.shuffle,
      repeatMode: repeatMode ?? this.repeatMode,
      status: status ?? this.status,
      isLoadingStream: isLoadingStream ?? this.isLoadingStream,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      volume: volume ?? this.volume,
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      relatedShelves: relatedShelves ?? this.relatedShelves,
      isLoadingRelated: isLoadingRelated ?? this.isLoadingRelated,
      lyricsOutcome: clearLyricsOutcome
          ? null
          : (lyricsOutcome ?? this.lyricsOutcome),
      isLoadingLyrics: isLoadingLyrics ?? this.isLoadingLyrics,
      likedVideoIds: likedVideoIds ?? this.likedVideoIds,
      currentTrackLikeCount: clearCurrentTrackLikeCount
          ? null
          : (currentTrackLikeCount ?? this.currentTrackLikeCount),
      recentTracks: recentTracks ?? this.recentTracks,
      localRecentTracks: localRecentTracks ?? this.localRecentTracks,
      remoteHistoryIds: remoteHistoryIds ?? this.remoteHistoryIds,
      autoplayTracks: autoplayTracks ?? this.autoplayTracks,
      searchHistory: searchHistory ?? this.searchHistory,
      sleepTimerEndsAt: clearSleepTimerEndsAt
          ? null
          : (sleepTimerEndsAt ?? this.sleepTimerEndsAt),
      sleepTimerAtTrackEnd: sleepTimerAtTrackEnd ?? this.sleepTimerAtTrackEnd,
      sleepTimerCancelNotice:
          sleepTimerCancelNotice ?? this.sleepTimerCancelNotice,
      resumeCandidateDismissed:
          resumeCandidateDismissed ?? this.resumeCandidateDismissed,
      activeMediaMode: activeMediaMode ?? this.activeMediaMode,
      userPreferredVideoMode: clearUserPreferredVideoMode
          ? null
          : (userPreferredVideoMode ?? this.userPreferredVideoMode),
      currentPairing: clearCurrentPairing
          ? null
          : (currentPairing ?? this.currentPairing),
      isResolvingPairing: isResolvingPairing ?? this.isResolvingPairing,
      isUsingVideoBackend: isUsingVideoBackend ?? this.isUsingVideoBackend,
      isVideoSurfaceVisible:
          isVideoSurfaceVisible ?? this.isVideoSurfaceVisible,
    );
  }
}
