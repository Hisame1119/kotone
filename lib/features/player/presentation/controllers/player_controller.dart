import '../../../../core/app_message.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/network/online_status.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../cast/data/cast_audio_backend.dart';
import '../../../cast/domain/cast_models.dart';
import '../../../cast/presentation/cast_providers.dart';
import '../../../settings/presentation/providers/audio_quality_provider.dart';
import '../../../settings/presentation/providers/autoplay_provider.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../../settings/presentation/providers/playback_history_provider.dart';
import '../../../settings/presentation/providers/playback_speed_provider.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../settings/presentation/providers/video_quality_provider.dart';
import '../../../downloads/data/offline_media_store.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../downloads/presentation/providers/duration_backfill_providers.dart';
import '../../../lyrics/data/cache/hidden_lyrics_store.dart';
import '../../../lyrics/data/parsers/lyrics_parser_dispatcher.dart';
import '../../../lyrics/data/providers/lyrics_repository.dart';
import '../../../lyrics/domain/hidden_lyrics_models.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/audio/local_demo_loader.dart';
import '../../../lyrics/presentation/providers/hidden_lyrics_provider.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/providers/unison_community_provider.dart';
import '../../../translation/data/lyrics_translation_service.dart';
import '../../../ytm/data/ytm_feedback_api.dart';
import '../../../ytm/data/ytm_innertube_client.dart';
import '../../../ytm/data/ytm_playback_stream_api.dart';
import '../../../ytm/data/ytm_video_api.dart';
import '../../../ytm/domain/video_pairing_models.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/quick_access_hidden_provider.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../data/audio_backend.dart';
import '../../data/video_backend.dart';
import '../../domain/duration_resolution.dart';
import '../../domain/history_removals.dart';
import '../../domain/player_models.dart';
import '../../domain/video_buffer_stall_detector.dart';
import '../../domain/recent_history_merge.dart';
import '../../domain/stream_prefetch_manager.dart';
import '../../domain/stream_retry_policy.dart';
import '../providers/history_removed_ids_provider.dart';
import '../providers/playback_owner_provider.dart';
import '../providers/player_providers.dart';
import 'media_handoff.dart';

enum _LikeCountSource { none, subtitle, exact }

/// Outcome of hiding a lyrics submission/document and switching to a replacement.
class LyricsHideSwitchResult {
  const LyricsHideSwitchResult({
    this.hiddenEntry,
    this.switchedToUnisonVariant = false,
    this.hasLyrics = false,
    this.stale = false,
  });

  final HiddenLyricsEntry? hiddenEntry;
  final bool switchedToUnisonVariant;
  final bool hasLyrics;
  final bool stale;
}

/// Outcome of adding one or more tracks to the playback queue.
class QueueAddResult {
  const QueueAddResult({
    required this.addedCount,
    this.hiddenExplicit = false,
    this.startedPlayback = false,
  });

  /// Number of tracks actually added (or started when the queue was empty).
  final int addedCount;

  /// True only when at least one non-live playable track was provided and
  /// all of them were excluded by the "Hide explicit songs" setting.
  final bool hiddenExplicit;

  /// True when the queue was empty so playback started immediately.
  final bool startedPlayback;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueueAddResult &&
          other.addedCount == addedCount &&
          other.hiddenExplicit == hiddenExplicit &&
          other.startedPlayback == startedPlayback;

  @override
  int get hashCode => Object.hash(addedCount, hiddenExplicit, startedPlayback);

  @override
  String toString() =>
      'QueueAddResult(addedCount: $addedCount, '
      'hiddenExplicit: $hiddenExplicit, startedPlayback: $startedPlayback)';
}

/// One running stream acquisition, including the waits between attempts.
///
/// Whoever replaces or stops it cancels it, and every step checks that it is
/// still the current one, so late results never reach another track.
class _StreamAcquisition {
  _StreamAcquisition({
    required this.generation,
    required this.track,
    required this.positionMs,
    required this.autoPlay,
    required this.anonymousOnly,
    required this.resuming,
  });

  final int generation;
  final YtmTrack track;

  /// Where playback starts. Seeks during the acquisition move it.
  int positionMs;

  /// False keeps the track paused once loaded. Pressing play turns it on.
  bool autoPlay;

  /// After an engine failure the signed-in stream itself may be unplayable.
  bool anonymousOnly;

  /// Re-acquisition of a track that had already been started.
  final bool resuming;

  /// Set while the engine loads the source, to catch errors it only reports
  /// through its state stream.
  bool loading = false;
  AppMessage? engineError;

  /// Whether the running load has a fallback source. An error reported
  /// during such a load is only final if no playing/paused/completed
  /// state follows it: the fallback may have recovered (#263).
  bool hasFallbackLoad = false;

  /// The eagerly started source finished before its load settled (a very
  /// short track, #263). Backend events are suppressed during the load,
  /// so this is recorded here and acted on once the load returns instead
  /// of being swallowed.
  bool completedDuringLoad = false;

  /// A seek during the current attempt stops eager-playing surfacing
  /// from re-arming for that attempt (#263): position acceptance stays
  /// off until the load settles and the seek is applied. Reset at the
  /// start of each attempt.
  bool seekedDuringAttempt = false;

  final CancelToken token = CancelToken();
  final Completer<void> _cancelled = Completer<void>();

  Future<void> get cancelled => _cancelled.future;

  void cancel() {
    if (_cancelled.isCompleted) return;
    _cancelled.complete();
    token.cancel('acquisition cancelled');
  }
}

/// Why one attempt of an acquisition failed, and what to show if it was the
/// last one.
typedef _AttemptFailure = ({
  YtmStreamFailure kind,
  AppMessage message,
  bool engine,
});

/// Stage-by-stage startup timing snapshot for one playback generation (#229).
class _StartupTiming {
  _StartupTiming({
    required this.generation,
    required this.requestedAt,
    this.initialPositionMs = 0,
  });

  final int generation;
  final Duration requestedAt;

  /// Position playback was asked to start from; first audio is the
  /// position advancing past this, not past zero on a resume.
  final int initialPositionMs;
  StreamAcquisitionOrigin? origin;
  int resolveMs = 0;
  int? decipherMs;
  int setSourceMs = 0;
  bool isHls = false;
  bool logged = false;

  /// When the engine first reported ready + playing during the load
  /// (#263 follow-up). This is not proof of audible audio: on iOS
  /// the playing UI can precede the first sound by over a second
  /// while the position stays at the start (build 531).
  Duration? readyAt;

  /// When the playback position first advanced past 100ms (#263),
  /// the closest observable proxy for the first audible audio.
  /// [firstAudioPositionMs] records the position that proved it.
  Duration? firstAudioAt;
  int? firstAudioPositionMs;
}

/// A song source found while the video keeps playing. [stream] is null for a
/// downloaded file.
typedef _PreparedAudio = ({
  String url,
  String? fallbackUrl,
  YtmStreamInfo? stream,
  ResolvedDuration duration,
});

/// Explicit reason preventing automatic foreground video resume (A5 guard).
enum _BackgroundVideoResumeBlockReason {
  none,
  notPlayingAtBackground,
  userPaused,
  remoteOrNoisyPaused,
  interruptionPaused,
  sleepTimerPaused,
  trackCompleted,
  trackOrModeChanged,
  videoError,
  stationOrCastHandoff,
}

/// キュー制御、音声ストリーム解決・自動復帰、歌詞・関連曲連動を担うコントローラ。
class PlayerController extends Notifier<PlayerQueueState> {
  static const String _likedKey = 'ytm_liked_video_ids_v1';
  static const String _recentKey = 'ytm_recent_tracks_v1';
  static const String _historyRemovalsKey = 'ytm_history_removals_v1';
  static const String _recentPlayedAtKey = 'ytm_recent_played_at_v1';
  static const String _searchHistoryKey = 'ytm_search_history_v1';
  static const String _preferVideoKey = 'player_prefer_video';
  static const String _volumeKey = 'ytm_player_volume_v1';
  static const int _maxRecentTracks = 30;
  static const int _maxSearchHistory = 20;

  final Random _random = Random();

  late YtmApiClient _api;
  late AudioBackend _backend;
  late VideoPlaybackBackend _videoBackend;
  YtmPairingApi? _pairingApi;
  YtmVideoStreamApi? _videoStreamApi;
  late LyricsRepository _lyricsRepository;
  late LyricsTranslationService _translationService;
  late OfflineMediaStore _offlineStore;
  late HiddenLyricsStore _hiddenLyricsStore;

  StreamSubscription<AudioBackendState>? _stateSub;
  StreamSubscription<int>? _positionSub;
  StreamSubscription<int>? _bufferedPositionSub;
  StreamSubscription<void>? _completedSub;
  StreamSubscription<AudioBackendState>? _videoStateSub;
  StreamSubscription<int>? _videoPositionSub;
  StreamSubscription<int>? _videoBufferedPositionSub;
  StreamSubscription<void>? _videoCompletedSub;
  StreamSubscription<void>? _skipNextSub;
  StreamSubscription<void>? _skipPrevSub;
  StreamSubscription<void>? _pauseRequestedSub;
  StreamSubscription<void>? _playRequestedSub;
  StreamSubscription<int>? _seekRequestedSub;
  StreamSubscription<bool>? _audioDuckingSub;
  StreamSubscription<CastItemChange>? _castItemSub;

  static const Duration _externalSyncPositionInterval = Duration(seconds: 5);
  static const int _externalSyncPositionJumpMs = 1500;

  bool _isAppForeground = true;
  bool _backgroundVideoResumeEligible = false;
  _BackgroundVideoResumeBlockReason _backgroundVideoBlockReason =
      _BackgroundVideoResumeBlockReason.none;
  int _backgroundVideoGeneration = -1;
  int _backgroundVideoActionSerial = -1;
  bool _videoDucked = false;

  String? _lastExternalSyncTrackId;
  PlayerPlaybackStatus? _lastExternalSyncStatus;
  int _lastExternalSyncDurationMs = -1;
  double _lastExternalSyncSpeed = -1;
  int _lastExternalSyncPositionMs = -1;
  DateTime? _lastExternalSyncAt;

  /// TV 側の再生。キャスト機能が無効なビルドでは null。
  CastAudioBackend? _tv;

  /// 曲を TV で再生しているか（つなぎ直し中を含む）。
  bool get _casting => _tv != null && ref.read(playbackTargetProvider).isCast;

  /// ステーションへ再生エンジンを譲った後、曲の音源を読み直す必要があるか。
  /// 再生エンジンの音源はステーションへ差し替わっているため、次に再生する
  /// ときは音源を決め直して [_stationResumePositionMs] から再開する。
  bool _needsAudioReloadAfterStation = false;

  /// ステーションへ譲った時点の曲の位置（読み直し時の再開位置）。
  int _stationResumePositionMs = 0;

  /// 曲の音源の読み直し中か（二重に読み直さない）。
  bool _reloadingAfterStation = false;

  CancelToken? _activeCancelToken;
  CancelToken? _lyricsCancelToken;
  CancelToken? _pairingCancelToken;
  MediaHandoff? _handoff;
  Timer? _reducedQualityTimer;

  /// Playback generation whose exchanged stream was told to play but has not
  /// sounded yet. To the user it is still playing, so the button pauses it.
  int _startingAfterHandoffGeneration = -1;

  bool get _isStartingAfterHandoff =>
      _startingAfterHandoffGeneration == _playbackGeneration &&
      _awaitingInitialPlayback &&
      state.status == PlayerPlaybackStatus.loading;
  Completer<YtmTrackPairing?>? _pairingCompleter;
  int _pairingGeneration = -1;
  int _mediaSwitchGeneration = 0;
  int _videoFailedGeneration = -1;
  bool _usingVideoBackend = false;
  YtmTrackPairing? _activePairing;
  String? _lyricsTargetVideoId;
  YtmStreamInfo? _activeVideoStreamInfo;

  /// Kept resolved streams; a quality/account change marks one stale.
  bool _videoStreamStale = false;
  bool _audioStreamStale = false;
  int _videoSettingChanges = 0;
  int _audioSettingChanges = 0;
  int _playbackGeneration = 0;
  int _lyricsLoadSeq = 0;

  void _completePairingCompleter(YtmTrackPairing? pairing) {
    final completer = _pairingCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(pairing);
    }
  }

  /// Active backend playback position in milliseconds.
  ///
  /// While no source is loaded the engine still has the position of whatever
  /// it played before, so the position to start from is returned instead.
  int get currentPlaybackPositionMs => _usingVideoBackend
      ? _videoBackend.currentPositionMs
      : _acquisition?.positionMs ??
            (_needsStreamReacquire
                ? _unloadedPositionMs
                : _backend.currentPositionMs);

  /// Canonical song-timeline position (adjusting paired music video offsets).
  int get canonicalPlaybackPositionMs => _currentHistoryPositionMs();

  /// Canonical song-timeline position used for history watchtime reporting.
  int _currentHistoryPositionMs([int? rawPosMs]) {
    final raw = rawPosMs ?? currentPlaybackPositionMs;
    final pairing = _activePairing;
    if (_usingVideoBackend &&
        pairing != null &&
        pairing.kind == YtmTrackMediaKind.paired) {
      return pairing.toSongPositionMs(raw);
    }
    return raw < 0 ? 0 : raw;
  }

  double get _effectiveVideoVolume =>
      _videoDucked ? (state.volume * 0.35).clamp(0.0, 1.0) : state.volume;

  void _latchBackgroundVideoResume() {
    _backgroundVideoResumeEligible = true;
    _backgroundVideoBlockReason = _BackgroundVideoResumeBlockReason.none;
    _backgroundVideoGeneration = _playbackGeneration;
    _backgroundVideoActionSerial = _userPlaybackActionSerial;
  }

  void _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason reason) {
    _backgroundVideoResumeEligible = false;
    _backgroundVideoBlockReason = reason;
    _backgroundVideoGeneration = -1;
    _backgroundVideoActionSerial = -1;
  }

  void _resetExternalSyncCache() {
    _lastExternalSyncTrackId = null;
    _lastExternalSyncStatus = null;
    _lastExternalSyncDurationMs = -1;
    _lastExternalSyncSpeed = -1;
    _lastExternalSyncPositionMs = -1;
    _lastExternalSyncAt = null;
  }

  void _clearExternalMediaSession() {
    _resetExternalSyncCache();
    _videoDucked = false;
    _backend.clearExternalPlayback();
  }

  Future<void> _syncExternalMediaSession({
    bool force = false,
    YtmTrack? trackOverride,
    PlayerPlaybackStatus? statusOverride,
    int? positionMsOverride,
    int? durationMsOverride,
  }) async {
    if (!ref.mounted || _stationOwnsBackend || _casting) return;
    if (trackOverride == null && !state.isUsingVideoBackend) return;
    final track =
        trackOverride ?? state.canonicalCurrentTrack ?? state.currentTrack;
    if (track == null) return;

    final status = statusOverride ?? state.status;
    final posMs = (positionMsOverride ?? currentPlaybackPositionMs) < 0
        ? 0
        : (positionMsOverride ?? currentPlaybackPositionMs);
    final rawDurationMs = durationMsOverride ?? state.durationMs;
    final durationMs = rawDurationMs > 0 ? rawDurationMs : 0;
    final speed = ref.read(playbackSpeedProvider);
    final isLive = _activeVideoStreamInfo?.isLive ?? false;
    final now = clock();

    if (!force &&
        _lastExternalSyncTrackId == track.videoId &&
        _lastExternalSyncStatus == status &&
        _lastExternalSyncDurationMs == durationMs &&
        (_lastExternalSyncSpeed - speed).abs() < 0.001 &&
        _lastExternalSyncAt != null) {
      final elapsed = now.difference(_lastExternalSyncAt!);
      final expectedPosMs = status == PlayerPlaybackStatus.playing
          ? _lastExternalSyncPositionMs +
                (elapsed.inMilliseconds * speed).round()
          : _lastExternalSyncPositionMs;
      final driftMs = (posMs - expectedPosMs).abs();
      if (elapsed < _externalSyncPositionInterval &&
          driftMs < _externalSyncPositionJumpMs) {
        return;
      }
    }

    try {
      await _backend.syncExternalPlayback(
        track: track,
        status: status,
        positionMs: posMs,
        durationMs: durationMs,
        speed: speed,
        isLive: isLive,
      );
      if (!ref.mounted) return;
      _lastExternalSyncTrackId = track.videoId;
      _lastExternalSyncStatus = status;
      _lastExternalSyncDurationMs = durationMs;
      _lastExternalSyncSpeed = speed;
      _lastExternalSyncPositionMs = posMs;
      _lastExternalSyncAt = now;
    } catch (_) {
      // Keep the previous throttle cache unchanged so the next state,
      // position, seek, or foreground event automatically retries sync.
      DeviceLog.write('audio', 'external sync failed');
    }
  }

  /// Tracks foreground/background transitions without switching backends.
  ///
  /// When returning to the foreground, recovers playback if the OS suspended
  /// or paused the video backend despite the user intending continuous
  /// playback (A5), while strictly preserving explicit user, remote,
  /// interruption, sleep-timer, and end-of-track pauses (A3).
  void setAppForeground(bool foreground) {
    if (!ref.mounted || _isAppForeground == foreground) return;
    _isAppForeground = foreground;
    // The time asleep is no time the video stood still.
    _videoStall.reset();
    if (!foreground) {
      if (state.isUsingVideoBackend &&
          !_stationOwnsBackend &&
          !_casting &&
          (state.isPlaying || _awaitingInitialPlayback)) {
        _latchBackgroundVideoResume();
      } else {
        _blockBackgroundVideoResume(
          _BackgroundVideoResumeBlockReason.notPlayingAtBackground,
        );
      }
      return;
    }

    final eligible = _backgroundVideoResumeEligible;
    final blockReason = _backgroundVideoBlockReason;
    final gen = _backgroundVideoGeneration;
    final serial = _backgroundVideoActionSerial;
    _backgroundVideoResumeEligible = false;
    _backgroundVideoBlockReason = _BackgroundVideoResumeBlockReason.none;
    _backgroundVideoGeneration = -1;
    _backgroundVideoActionSerial = -1;

    if (!eligible ||
        blockReason != _BackgroundVideoResumeBlockReason.none ||
        gen != _playbackGeneration ||
        serial != _userPlaybackActionSerial ||
        !state.isUsingVideoBackend ||
        _stationOwnsBackend ||
        _casting ||
        state.currentTrack == null ||
        _completionHandledGeneration == _playbackGeneration) {
      return;
    }

    if (_activeOverrideUrl == null &&
        _activeVideoStreamInfo?.isExpired == true) {
      unawaited(_recoverVideoStream());
      return;
    }

    if (state.status == PlayerPlaybackStatus.paused) {
      if (_videoBackend.handlesAudioFocus) return;
      _awaitingInitialPlayback = true;
      unawaited(_playVideo());
    } else if (state.status == PlayerPlaybackStatus.playing ||
        state.status == PlayerPlaybackStatus.loading) {
      unawaited(_videoBackend.resumeAfterForeground());
    }
  }

  Future<void> _pauseVideoIfCurrent(int generation, int actionSerial) async {
    if (!ref.mounted ||
        generation != _playbackGeneration ||
        actionSerial != _userPlaybackActionSerial ||
        !state.isUsingVideoBackend) {
      return;
    }
    await _pauseVideo();
  }

  Future<void> _playActiveBackend() {
    _handoff?.wantsPlay = true;
    if (!state.isUsingVideoBackend) return _backend.play();
    if (!_isAppForeground) _latchBackgroundVideoResume();
    return _playVideo();
  }

  Future<void> _pauseActiveBackend() {
    _cancelStartupLogFallback();
    _handoff?.wantsPlay = false;
    if (_acquisition != null) return _pauseAcquisition();
    if (_isDirectLoadInFlight && _directLoadAutoPlay) {
      return _pauseDirectLoad();
    }
    return state.isUsingVideoBackend ? _pauseVideo() : _backend.pause();
  }

  /// The only way to start the video of a song: from here on it is meant to
  /// play, and is watched for stopping by itself (#397).
  Future<void> _playVideo() {
    if (!_videoPlaybackWanted) {
      _videoPlaybackWanted = true;
      _videoStall.reset();
    }
    _videoStallTimer ??= Timer.periodic(
      videoStallCheckInterval,
      (_) => checkVideoStall(),
    );
    return _videoBackend.play();
  }

  /// The only way to pause it.
  Future<void> _pauseVideo() {
    _dropVideoPlaybackIntent();
    return _videoBackend.pause();
  }

  void _dropVideoPlaybackIntent() {
    _videoPlaybackWanted = false;
    _stopVideoStallWatch();
  }

  /// Leaves alone whether the video is meant to play.
  void _stopVideoStallWatch() {
    _videoStallTimer?.cancel();
    _videoStallTimer = null;
    _videoStallCheckedAt = null;
    _videoStall.reset();
  }

  /// Looks once whether the video stopped at the end of its buffer, and gets it
  /// going again: first with a new stream, then with the audio of the song.
  @visibleForTesting
  void checkVideoStall() {
    if (!ref.mounted || !state.isUsingVideoBackend) {
      _dropVideoPlaybackIntent();
      return;
    }
    final now = monotonicNow();
    final wallNow = clock();
    final last = _videoStallCheckedAt;
    _videoStallCheckedAt = (now, wallNow);
    // In the background the timer, and with it one of the clocks, may sleep.
    final slept =
        last == null ||
        now - last.$1 > _videoStallMaxGap ||
        wallNow.difference(last.$2).abs() > _videoStallMaxGap;
    final seekAt = _lastUserSeekAt;
    if (slept ||
        !_videoPlaybackWanted ||
        !(state.currentTrack?.isPlayable ?? false) ||
        _stationOwnsBackend ||
        _casting ||
        _activeOverrideUrl != null ||
        _isSuppressingBackendEvents ||
        _recoveringStream ||
        _handoff != null ||
        _completionHandledGeneration == _playbackGeneration ||
        _backend.isAudioInterruptionActive ||
        // Another app took over the sound, which Android does not announce.
        (_videoBackend.handlesAudioFocus &&
            state.status == PlayerPlaybackStatus.paused) ||
        _activeVideoStreamInfo?.isLive == true ||
        (seekAt != null &&
            wallNow.difference(seekAt).abs() < _videoStallSeekGrace)) {
      _videoStall.reset();
      return;
    }
    final stall = _videoStall.check(
      // A play that has not shown any effect waits like a buffering one.
      status: _awaitingInitialPlayback
          ? PlayerPlaybackStatus.loading
          : state.status,
      positionMs: _videoBackend.currentPositionMs,
      bufferedMs: _videoBackend.currentBufferedPositionMs,
      durationMs: state.durationMs,
      now: now,
    );
    if (stall == null) return;
    _videoStallRecoveries++;
    DeviceLog.write(
      'player',
      'video buffer stall detected status=${state.status.name} '
          'pos=${stall.positionMs} buffered=${stall.bufferedMs} '
          'dur=${state.durationMs} stallMs=${stall.stallMs} '
          'attempt=$_videoStallRecoveries foreground=$_isAppForeground',
    );
    unawaited(
      _recoverVideoStream(
        afterStall: true,
        skipVideoRetry: _videoStallRecoveries > 1,
      ),
    );
  }

  Future<void> _seekActiveBackend(int positionMs) => state.isUsingVideoBackend
      ? _videoBackend.seek(positionMs)
      : _backend.seek(positionMs);

  CancelToken _resetLyricsCancelToken([String reason = 'superseded']) {
    _lyricsCancelToken?.cancel(reason);
    final token = CancelToken();
    _lyricsCancelToken = token;
    return token;
  }

  /// Monotonically incremented whenever a playback start/stop generation begins.
  int get playbackGeneration => _playbackGeneration;

  /// 再生履歴へ記録済みの再生世代（同じ再生の回復・再開で二重記録しない）。
  int _historyRecordedGeneration = -1;

  /// 記録中の再生の履歴セッション（再生時間の報告に使う）。
  Future<YtmPlaybackHistorySession?>? _historySession;

  /// オンライン確認で履歴記録を見送った再生世代。後からストリーミングへ
  /// 切り替わったら、その世代だけ記録判定をやり直す。
  int _historySkippedOfflineGeneration = -1;

  /// 記録試行の無効化エポック。記録オフ・ログアウト（[_dropHistorySession]）
  /// とリピート再生（[_restartHistoryForReplay]）でのみ進め、進行中の試行を
  /// 無効化する。曲送りでは進めない（確認中の旧曲の記録も送るため）。
  int _historyAttemptEpoch = 0;

  /// いま聴いている区間の開始位置（ms）。再生中でなければ null。
  int? _historySegmentStartMs;

  /// 直前に受け取った再生位置（ms）。アプリ外からの巻き戻しの検知に使う。
  int? _historyLastPositionMs;

  /// 再生中に聴いた区間を区切って報告する間隔（ms）。
  static const int _historyReportIntervalMs = 30000;

  /// Engine-failure recoveries of the current track. Limits video and TV only.
  int _streamRecoveryAttempts = 0;

  /// Latest known playback position in ms, updated on backend position events
  /// and discrete transitions without rewriting [PlayerQueueState] on every tick.
  int _lastKnownPositionMs = 0;
  int _expectedDurationMs = 0;

  void _setDiscretePositionMs(int positionMs) {
    final normalized = positionMs < 0 ? 0 : positionMs;
    _lastKnownPositionMs = normalized;
    ref.read(playerPositionNotifierProvider).setImmediate(normalized);
  }

  void _setBufferedPositionImmediate(int bufferedMs) {
    final normalized = bufferedMs < 0 ? 0 : bufferedMs;
    final durationMs = state.durationMs;
    final clamped = durationMs > 0 && normalized > durationMs
        ? durationMs
        : normalized;
    ref.read(playerBufferedPositionNotifierProvider).setImmediate(clamped);
  }

  void _syncBufferedPositionFromActiveBackend() {
    if (!ref.mounted || _stationOwnsBackend) return;
    final track = state.currentTrack;
    final durationMs = state.durationMs;
    if (track == null || track.isLiveStream || durationMs <= 0) {
      ref.read(playerBufferedPositionNotifierProvider).setImmediate(0);
      return;
    }
    if (!state.isUsingVideoBackend && _isPlayingOfflineTrack) {
      ref.read(playerBufferedPositionNotifierProvider).setImmediate(durationMs);
      return;
    }
    final current = state.isUsingVideoBackend
        ? _videoBackend.currentBufferedPositionMs
        : _backend.currentBufferedPositionMs;
    _setBufferedPositionImmediate(current);
  }

  /// Last [AudioBackendState.rawDurationMs] of the audio backend.
  int _rawAudioDurationMs = 0;

  /// Recovery starts this long before the media ends, so that nothing is
  /// skipped between two position updates.
  static const int _audibleEndMarginMs = 500;

  /// 現在の曲の確定尺と出所（終了見張りの許容・閾値は出所で決める）。
  ResolvedDuration _confirmedDuration = const ResolvedDuration.none();

  /// 利用者が最後にシークした時刻（内部シークでは null に戻す）。
  DateTime? _lastUserSeekAt;

  /// 利用者シークが完了した時刻（診断ログの無音起算用。内部シークでは null）。
  DateTime? _lastUserSeekCompletedAt;

  /// 最近再生の尺掃除の世代（古い掃除結果を捨てる）。
  int _recentCleanGeneration = 0;
  bool _suppressBackendEvents = false;
  int _mediaSwitchSuppressCount = 0;
  bool get _isSuppressingBackendEvents =>
      _suppressBackendEvents || _mediaSwitchSuppressCount > 0;
  bool _awaitingInitialPlayback = false;

  /// Playback generation of the offline/override load currently inside
  /// `setAudioSource`, or -1 (#263). Buffered updates and a completion
  /// reported for exactly this generation are accepted during the load
  /// even though backend events are otherwise suppressed. Once eager
  /// audio reaches playing, the UI leaves the loading state and
  /// position updates are accepted too (#263 follow-up); history and
  /// the remaining side effects still start when the load settles.
  int _directLoadGeneration = -1;
  bool _completedDuringDirectLoad = false;

  /// Whether the in-flight direct load was asked to autoplay. Mutable:
  /// pressing play during a non-autoplay direct load turns it on, like
  /// `_StreamAcquisition.autoPlay` (#263).
  bool _directLoadAutoPlay = false;

  /// Pause intent recorded while the direct load is in flight, tied to
  /// [_directLoadGeneration]: the play() after the load must not override
  /// a pause that landed during it (#263).
  bool _directLoadPauseRequested = false;

  /// Playing state reported by the backend while events were suppressed
  /// for the current load, with its playback generation (#263). An
  /// eager play can reach playing during `setAudioSource`; that state
  /// is dropped by suppression and the `play()` after the load is a
  /// no-op in the engine when already playing, so nothing would ever
  /// reconcile loading -> playing (history and prefetch included).
  /// The recorded state is replayed once suppression lifts. The UI
  /// itself no longer waits for that replay (#263 follow-up): the
  /// spinner clears and position updates are accepted as soon as the
  /// eager audio is audible, while history and other side effects
  /// still run once from the replay.
  (int, AudioBackendState)? _suppressedPlayingState;

  /// Generation whose eager playing state has been surfaced to the UI
  /// during its load, or -1 (#263 follow-up). Position updates are
  /// accepted while suppressed only for this generation, so a previous
  /// track's position never leaks into the new track.
  int _eagerPlayingSurfacedGeneration = -1;
  YtmStreamInfo? _activeStreamInfo;
  LyricsFetchOutcome? _rawLyricsOutcome;
  String? _activeOverrideUrl;
  String? _activeFallbackUrl;
  bool _isPlayingOfflineTrack = false;

  /// Running audio acquisition, if any.
  _StreamAcquisition? _acquisition;

  /// Retry state of the current incident. Outlives the acquisition until
  /// playback has been stable, so quick repeated failures share one budget.
  StreamRetryPolicy? _streamRetry;
  Timer? _stablePlaybackTimer;

  /// No usable source is loaded (paused while acquiring, or gave up). The next
  /// play acquires again from [_unloadedPositionMs]; until then the engine is
  /// not touched and its events are ignored.
  bool _needsStreamReacquire = false;
  bool _reacquireAnonymousOnly = false;
  int _unloadedPositionMs = 0;

  /// Track whose audio was last requested (may be the canonical one).
  YtmTrack? _audioTrack;

  /// Last time the user asked for playback, to ignore repeated presses.
  Duration? _lastPlayPressAt;
  static const Duration _repeatedPressWindow = Duration(seconds: 1);

  /// Identity of the running video re-acquisition.
  Object? _videoRecovery;
  bool get _recoveringStream => _acquisition != null || _videoRecovery != null;

  /// Whether the video of the song is meant to play right now, whatever the
  /// player reports.
  bool _videoPlaybackWanted = false;
  final _videoStall = VideoBufferStallDetector();
  Timer? _videoStallTimer;
  (Duration, DateTime)? _videoStallCheckedAt;

  /// Stalls of the current song. Counted apart from [_streamRecoveryAttempts],
  /// which other failures use up as well.
  int _videoStallRecoveries = 0;
  static const Duration _videoStallMaxGap = Duration(seconds: 3);
  static const Duration _videoStallSeekGrace = Duration(seconds: 3);

  @visibleForTesting
  Duration videoStallCheckInterval = const Duration(seconds: 1);

  static final Stopwatch _uptime = Stopwatch()..start();

  /// Monotonic time for retry budgets.
  @visibleForTesting
  Duration Function() monotonicNow = () => _uptime.elapsed;
  Timer? _playbackStartWatchdog;
  Timer? _sleepTimer;

  /// Counts the times the sleep timer ran out. A start notes it on entry and
  /// loads without playing when it changed while waiting (#308).
  int _sleepExpirySerial = 0;

  /// Forces the startup latency log when the position never advances
  /// (#263): a stuck start is exactly when the log is wanted, with
  /// `firstAudioPositionMs=-1` marking that no audio was observed.
  Timer? _startupLogFallbackTimer;

  /// 曲の終わりの見張り（iOS は終わり際へシークすると終了の合図を出さず、
  /// 再生中のまま止まることがあるため）。
  Timer? _endWatchTimer;
  int _endWatchLastPositionMs = -1;
  int _endWatchStallTicks = 0;

  /// 終了を処理した再生世代（合図と見張りで二重に次へ進まないため）。
  int _completionHandledGeneration = -1;

  /// 見張りで終了とみなすまでの、終わり際で止まっている時間（秒）。
  static const int _endWatchStallSeconds = 2;

  /// 確定尺が無いダウンロード済み曲が曲長より手前で止まったとみなすまでの
  /// 時間（秒）。シーク直後の読み込みと誤認しないよう長めに取る。
  static const int _offlineStallSeconds = 4;

  /// 確定尺があるダウンロード済み曲の位置停止を見張る時間（秒）。
  static const int _offlineConfirmedStallSeconds = 2;

  /// 利用者シーク後の猶予を過ぎてから位置停止を見張る時間（秒）。
  static const int _seekStallSeconds = 1;

  /// 利用者シーク後に停止判定を数えない猶予（確定尺のあるオフライン再生）。
  static const Duration _userSeekGrace = Duration(seconds: 1);

  /// 利用者シーク起因の停止として短い閾値を使う範囲。
  static const Duration _userSeekStallWindow = Duration(milliseconds: 2500);

  /// 「終わり際」とみなす残り時間（ms）。メタデータの秒丸め・実音声長差も含めて拾う。
  static const int _endWatchMarginMs = 3000;

  /// テスト用: 見張りの間隔。
  @visibleForTesting
  Duration endWatchInterval = const Duration(seconds: 1);
  int _playbackStartRetries = 0;

  /// 再生開始が OS 側で空振りしたときに、再生指示を再送するまでの間隔。
  @visibleForTesting
  Duration playbackStartWatchdogDelay = const Duration(seconds: 2);

  static const int _maxPlaybackStartRetries = 2;

  /// TV で再生が始まるのを待つ時間。
  static const Duration castStartTimeout = Duration(seconds: 20);
  List<YtmTrack>? _unshuffledQueue;

  /// Position in [_unshuffledQueue] of each item of the shuffled queue, or null
  /// for a song added while shuffled. It tells the copies of one song apart
  /// when shuffle is turned off. Every edit of the queue has to be repeated
  /// here ([_editShuffleOrigins]).
  List<int?>? _shuffleOrigins;
  bool _hasMutatedLikes = false;
  bool _hasMutatedRecent = false;
  bool _hasMutatedSearchHistory = false;
  bool _hasMutatedVolume = false;
  double _lastNonZeroVolume = 0.85;

  /// 端末内の各曲を最後に再生した時刻（ms since epoch）。
  Map<String, int> _recentPlayedAtMs = const {};

  /// 取得済みの公式再生履歴（未ログイン・未取得なら null）。
  List<YtmTrack>? _remoteHistory;

  /// [_remoteHistory] を取り始めた時刻（ms）。これより後の端末内の再生は
  /// 取得した履歴にまだ入っていない。
  int? _remoteHistoryFetchedAtMs;

  /// Songs removed from the history that a fetched one may still contain.
  final HistoryRemovals _historyRemovals = HistoryRemovals();
  Future<void> _persistedDataLoaded = Future.value();

  /// 公式履歴の取得世代（認証の切り替えで進め、古い結果を捨てる）。
  int _remoteHistoryGeneration = 0;
  CancelToken? _remoteHistoryToken;
  Future<void>? _remoteHistoryInFlight;
  DateTime? _lastRemoteHistoryAttempt;
  AppLifecycleListener? _lifecycleListener;

  /// 復帰時に公式履歴を取り直すまでの最短間隔（前回の試行から）。
  static const Duration _remoteHistoryResumeInterval = Duration(seconds: 30);

  /// 利用者が再生・頭出しを操作した回数（曲の終了後に自動再生へ移るのを
  /// 待つ間に、同じ曲を最初から再生し直したかの判定に使う）。
  int _userPlaybackActionSerial = 0;

  /// 自動再生の曲を取った種（キュー末尾の videoId）。
  String? _autoplaySeedId;

  /// 取得に失敗した種（同じ種での取り直しを、最後の曲の終了時まで控える）。
  String? _autoplayFailedSeed;
  CancelToken? _autoplayToken;
  Future<void>? _autoplayInFlight;
  int _autoplayGeneration = 0;

  /// キューの残りがこの曲数以下になったら自動再生の曲を取る。
  static const int _autoplayPrefetchRemaining = 2;
  static const int _maxAutoplayTracks = 25;

  _LikeCountSource _currentLikeCountSource = _LikeCountSource.none;
  int _currentLikeDelta = 0;
  bool _likeCountFetchCompletedNull = false;
  bool _likeCountFetchFailed = false;
  int? _watchNextSubtitleLikeCount;

  void _resetLikeCountState() {
    _currentLikeCountSource = _LikeCountSource.none;
    _currentLikeDelta = 0;
    _likeCountFetchCompletedNull = false;
    _likeCountFetchFailed = false;
    _watchNextSubtitleLikeCount = null;
  }

  bool _isCurrentLikeCountLoad(int generation, CancelToken cancelToken) =>
      ref.mounted &&
      generation == _playbackGeneration &&
      identical(cancelToken, _activeCancelToken) &&
      !cancelToken.isCancelled;

  void _applyLikeCount(int baseCount, {required _LikeCountSource source}) {
    if (baseCount < 0) return;
    _currentLikeCountSource = source;
    final adjusted = max(0, baseCount + _currentLikeDelta);
    if (state.currentTrackLikeCount != adjusted) {
      state = state.copyWith(currentTrackLikeCount: adjusted);
    }
  }

  /// テスト用の現在時刻。
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  late final StreamPrefetchManager _prefetch = StreamPrefetchManager(
    clock: () => clock(),
  );

  /// Delay after confirmed audio playback starts before prefetching next track.
  @visibleForTesting
  Duration prefetchTriggerDelay = const Duration(seconds: 3);

  /// Debounce delay when queue/repeat/shuffle/autoplay changes while playing.
  @visibleForTesting
  Duration prefetchDebounceDelay = const Duration(milliseconds: 500);

  @visibleForTesting
  StreamPrefetchManager get prefetchManagerForTest => _prefetch;

  Timer? _prefetchTimer;
  int _prefetchScheduleSeq = 0;
  bool _prefetchPlaybackConfirmed = false;
  _StartupTiming? _startupTiming;

  @override
  PlayerQueueState build() {
    _api = ref.watch(ytmInnerTubeClientProvider);
    _backend = ref.watch(audioBackendProvider);
    _videoBackend = ref.watch(videoBackendProvider);
    _pairingApi = ref.watch(ytmPairingApiProvider);
    _videoStreamApi = ref.watch(ytmVideoStreamApiProvider);
    _tv = ref.watch(castAudioBackendProvider);
    _lyricsRepository = ref.watch(lyricsRepositoryProvider);
    _translationService = ref.watch(lyricsTranslationServiceProvider);
    _offlineStore = ref.watch(offlineMediaStoreProvider);
    _hiddenLyricsStore = ref.watch(hiddenLyricsStoreProvider);

    _bindBackendListeners();
    _syncPrefetchScope();
    ref.listen(playbackOwnerProvider, (_, next) {
      _syncRemotePlayRouting();
      if (next == PlaybackOwner.station) {
        _cancelTrackEndSleepTimerForMove();
        _cancelPrefetch('station');
      }
    });
    ref.listen(playbackTargetProvider, (_, next) {
      if (next.isCast) {
        _cancelPrefetch('casting');
      }
    });
    ref.listen(effectiveLowPowerProvider, (_, lowPower) {
      if (lowPower) {
        _cancelPrefetch('low-power');
      } else if (ref.mounted &&
          state.status == PlayerPlaybackStatus.playing &&
          _prefetchPlaybackConfirmed) {
        _scheduleNextTrackPrefetch(delay: prefetchDebounceDelay);
      }
    });
    ref.listen(devicePowerStateProvider.select((s) => s.thermalLevel.isHot), (
      _,
      isHot,
    ) {
      if (isHot) {
        _cancelPrefetch('thermal-hot');
      } else if (ref.mounted &&
          state.status == PlayerPlaybackStatus.playing &&
          _prefetchPlaybackConfirmed) {
        _scheduleNextTrackPrefetch(delay: prefetchDebounceDelay);
      }
    });
    ref.listen(audioQualityProvider, (_, _) {
      _audioStreamStale = true;
      _audioSettingChanges++;
      _syncPrefetchScope();
      if (ref.mounted &&
          state.status == PlayerPlaybackStatus.playing &&
          _prefetchPlaybackConfirmed) {
        _scheduleNextTrackPrefetch(delay: prefetchDebounceDelay);
      }
    });
    unawaited(
      ref.read(audioQualityProvider.notifier).whenLoaded.then((_) {
        if (!ref.mounted) return;
        _syncPrefetchScope();
      }),
    );
    ref.listen(playbackSpeedProvider, (_, _) {
      if (ref.mounted && state.isUsingVideoBackend) {
        unawaited(_syncExternalMediaSession(force: true));
      }
    });
    ref.listen(videoQualityProvider, (_, next) {
      _videoStreamStale = true;
      _videoSettingChanges++;
      if (!ref.mounted || _stationOwnsBackend) return;
      unawaited(_videoBackend.setPreferredMaxHeight(next.maxHeight));
    });
    ref.onDispose(_disposeResources);
    _persistedDataLoaded = _loadPersistedData();
    ref.listen(authControllerProvider.select((s) => s.isSignedIn), (_, next) {
      if (!next) _dropHistorySession();
    });
    ref.listen(playbackHistoryProvider, (_, enabled) {
      if (!enabled) _dropHistorySession();
      // The order depends on the setting, and its saved value loads late.
      _applyMergedRecent();
    });
    ref.listen(autoplayProvider, (_, _) => _scheduleAutoplaySync());
    // ダウンロード記録の追加・削除・補完で、最近再生の尺を掃除し直す。
    ref.listen(downloadedRecordsRevisionProvider, (_, _) {
      scheduleMicrotask(() {
        if (ref.mounted) unawaited(_cleanRecentDurationsFromRecords());
      });
    });
    ref.listen(hideExplicitProvider, (_, hide) {
      if (hide && state.autoplayTracks.any((t) => t.isExplicit)) {
        state = state.copyWith(
          autoplayTracks: [
            for (final t in state.autoplayTracks)
              if (!t.isExplicit) t,
          ],
        );
      }
    });
    // キュー・再生位置・リピート・シャッフルが変わったら自動再生を見直す。
    listenSelf((prev, next) {
      _usingVideoBackend = next.isUsingVideoBackend;
      _activePairing = next.currentPairing;
      if (prev?.isUsingVideoBackend == true && !next.isUsingVideoBackend) {
        _clearExternalMediaSession();
      }
      if ((prev?.isUsingVideoBackend ?? false) != next.isUsingVideoBackend) {
        _syncRemotePlayRouting();
        if (next.isUsingVideoBackend) {
          _cancelPrefetch('video-mode');
        }
      }
      final queueOrModeChanged =
          prev == null ||
          !identical(prev.queue, next.queue) ||
          prev.currentIndex != next.currentIndex ||
          prev.repeatMode != next.repeatMode ||
          prev.shuffle != next.shuffle ||
          prev.isLoadingRelated != next.isLoadingRelated;
      final autoplayChanged =
          prev != null && !identical(prev.autoplayTracks, next.autoplayTracks);
      if (queueOrModeChanged) {
        _scheduleAutoplaySync();
      }
      if (prev?.status != next.status) {
        if (next.status == PlayerPlaybackStatus.playing &&
            !next.isUsingVideoBackend &&
            _prefetchPlaybackConfirmed) {
          _scheduleNextTrackPrefetch(delay: prefetchTriggerDelay);
        } else if (next.status != PlayerPlaybackStatus.playing &&
            next.status != PlayerPlaybackStatus.loading) {
          _cancelPrefetch('status-${next.status.name}');
        }
      } else if ((queueOrModeChanged || autoplayChanged) &&
          next.status == PlayerPlaybackStatus.playing &&
          !next.isUsingVideoBackend &&
          _prefetchPlaybackConfirmed) {
        _onPrefetchTargetMayHaveChanged();
      }
    });
    ref.listen(
      authControllerProvider.select(
        (s) => (loading: s.isLoading, scope: s.feedCacheScope),
      ),
      (prev, next) {
        if (prev != null && prev.scope != next.scope) {
          _videoStreamStale = true;
          _audioStreamStale = true;
          _videoSettingChanges++;
          _audioSettingChanges++;
          // ログアウト・アカウント切り替え: 前の認証の結果は使わない。
          _resetRemoteHistory();
          _syncPrefetchScope();
        }
        if (next.loading) return;
        if (prev == null || prev.loading || prev.scope != next.scope) {
          // build 中に状態を変えないよう次のマイクロタスクで取得する。
          scheduleMicrotask(() {
            if (ref.mounted) unawaited(refreshPlaybackHistory());
          });
        }
      },
      fireImmediately: true,
    );
    try {
      _lifecycleListener?.dispose();
      // The player screen is not built while the player is collapsed, so the
      // app state is followed here.
      _lifecycleListener = AppLifecycleListener(
        onResume: handleAppResumed,
        onStateChange: (next) =>
            setAppForeground(next == AppLifecycleState.resumed),
      );
    } catch (_) {
      // WidgetsBinding が無い環境（一部の単体テスト）では復帰を監視しない。
      _lifecycleListener = null;
    }

    return const PlayerQueueState();
  }

  void _bindBackendListeners() {
    _stateSub?.cancel();
    _positionSub?.cancel();
    _bufferedPositionSub?.cancel();
    _completedSub?.cancel();
    _videoStateSub?.cancel();
    _videoPositionSub?.cancel();
    _videoBufferedPositionSub?.cancel();
    _videoCompletedSub?.cancel();
    _skipNextSub?.cancel();
    _skipPrevSub?.cancel();
    _pauseRequestedSub?.cancel();
    _playRequestedSub?.cancel();
    _seekRequestedSub?.cancel();
    _audioDuckingSub?.cancel();
    _castItemSub?.cancel();
    _castItemSub = _tv?.itemChanges.listen(_followCastItem);

    _stateSub = _backend.stateStream.listen(
      (backendState) => _handleBackendState(backendState, fromVideo: false),
    );
    _videoStateSub = _videoBackend.stateStream.listen(
      (backendState) => _handleBackendState(backendState, fromVideo: true),
    );

    _positionSub = _backend.positionMsStream.listen(
      (posMs) => _handleBackendPosition(posMs, fromVideo: false),
    );
    _bufferedPositionSub = _backend.bufferedPositionMsStream.listen(
      (bufferedMs) =>
          _handleBackendBufferedPosition(bufferedMs, fromVideo: false),
    );
    _videoPositionSub = _videoBackend.positionMsStream.listen(
      (posMs) => _handleBackendPosition(posMs, fromVideo: true),
    );
    _videoBufferedPositionSub = _videoBackend.bufferedPositionMsStream.listen(
      (bufferedMs) =>
          _handleBackendBufferedPosition(bufferedMs, fromVideo: true),
    );

    _completedSub = _backend.completedStream.listen(
      (_) => _handleBackendCompleted(fromVideo: false),
    );
    _videoCompletedSub = _videoBackend.completedStream.listen(
      (_) => _handleBackendCompleted(fromVideo: true),
    );

    _skipNextSub = _backend.skipToNextRequestedStream.listen((_) {
      if (!ref.mounted || _stationOwnsBackend) return;
      unawaited(skipToNext());
    });

    _skipPrevSub = _backend.skipToPreviousRequestedStream.listen((_) {
      if (!ref.mounted || _stationOwnsBackend) return;
      unawaited(skipToPrevious());
    });

    _pauseRequestedSub = _backend.pauseRequestedStream.listen((_) {
      if (!ref.mounted || _stationOwnsBackend) return;
      // OS のメディア操作による一時停止は、再生開始の空振りと
      // 状態だけでは区別できないため、開始確認を取り消す。
      _awaitingInitialPlayback = false;
      _handoff?.wantsPlay = false;
      _playbackStartWatchdog?.cancel();
      _cancelStartupLogFallback();
      _stopEndWatch();
      if (state.isUsingVideoBackend) {
        final reason = _backend.isAudioInterruptionActive
            ? _BackgroundVideoResumeBlockReason.interruptionPaused
            : _BackgroundVideoResumeBlockReason.remoteOrNoisyPaused;
        _userPlaybackActionSerial++;
        _blockBackgroundVideoResume(reason);
        // A pause before the first frame produces no state change to follow.
        if (state.status == PlayerPlaybackStatus.loading) {
          state = state.copyWith(
            status: PlayerPlaybackStatus.paused,
            isLoadingStream: false,
          );
          unawaited(_syncExternalMediaSession(force: true));
        }
        unawaited(
          _pauseVideoIfCurrent(_playbackGeneration, _userPlaybackActionSerial),
        );
        return;
      }
      if (_acquisition?.autoPlay ?? false) {
        unawaited(_pauseAcquisition());
      } else if (_isDirectLoadInFlight && _directLoadAutoPlay) {
        // Direct (offline/override) load: record the pause intent so the
        // play() after the load does not override it (#263).
        unawaited(_pauseDirectLoad());
      }
    });

    // OS の再生要求は、曲の音源を読み直す必要があるとき、または動画バックエンド
    // 再生中（二重再生防止のため外部処理へ切替中）にここへ来る。
    _playRequestedSub = _backend.playRequestedStream.listen((_) {
      if (!ref.mounted || _stationOwnsBackend) return;
      if (state.isUsingVideoBackend) {
        if (state.isPlaying) {
          // The OS may have stopped the video without a state change. This
          // does nothing when the video is really playing.
          unawaited(_videoBackend.resumeAfterForeground());
        } else if (!_isStartingAfterHandoff &&
            // It goes on by itself; a toggle would pause it.
            !(_videoRecovery != null && _videoPlaybackWanted)) {
          unawaited(togglePlayPause());
        }
        return;
      }
      if (_isDirectLoadInFlight) {
        if (_directLoadPauseRequested || !_directLoadAutoPlay) {
          _resumeDirectLoad();
        }
        return;
      }
      final acquisition = _acquisition;
      if (acquisition != null) {
        if (!acquisition.autoPlay) _startWhenAcquired(acquisition);
        return;
      }
      if ((_needsAudioReloadAfterStation || _needsStreamReacquire) &&
          !state.isPlaying) {
        unawaited(togglePlayPause());
      }
    });

    _seekRequestedSub = _backend.seekRequestedStream.listen((positionMs) {
      if (!ref.mounted || _stationOwnsBackend || !state.isUsingVideoBackend) {
        return;
      }
      unawaited(seekToMs(positionMs));
    });

    _audioDuckingSub = _backend.audioDuckingStream.listen((ducked) {
      if (!ref.mounted || _stationOwnsBackend || !state.isUsingVideoBackend) {
        return;
      }
      _videoDucked = ducked;
      unawaited(_videoBackend.setVolume(_effectiveVideoVolume));
    });
  }

  void _handleBackendState(
    AudioBackendState backendState, {
    required bool fromVideo,
  }) {
    final isError = backendState.status == PlayerPlaybackStatus.error;
    final acquisition = _acquisition;
    if (!fromVideo) _rawAudioDurationMs = backendState.rawDurationMs;
    if (!fromVideo && (acquisition?.loading ?? false)) {
      if (isError) {
        acquisition!.engineError =
            backendState.errorMessage ??
            const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
      } else if (acquisition!.hasFallbackLoad &&
          (backendState.status == PlayerPlaybackStatus.playing ||
              backendState.status == PlayerPlaybackStatus.paused ||
              backendState.status == PlayerPlaybackStatus.completed)) {
        // The fallback source recovered after an error during the load;
        // do not re-acquire for the already-handled failure (#263).
        acquisition.engineError = null;
      }
      if (backendState.status == PlayerPlaybackStatus.completed) {
        acquisition.completedDuringLoad = true;
      }
    }
    if (!fromVideo &&
        backendState.status == PlayerPlaybackStatus.completed &&
        _directLoadGeneration >= 0 &&
        _directLoadGeneration == _playbackGeneration) {
      _completedDuringDirectLoad = true;
    }
    if (!fromVideo &&
        backendState.status == PlayerPlaybackStatus.playing &&
        _isSuppressingBackendEvents &&
        _mediaSwitchSuppressCount == 0 &&
        ((acquisition?.loading ?? false) &&
                acquisition!.generation == _playbackGeneration ||
            _directLoadGeneration >= 0 &&
                _directLoadGeneration == _playbackGeneration)) {
      // Only surface eager playing while playback is actually wanted
      // (#263): a pause during a direct load, a non-autoplay
      // acquisition, or a seek earlier in this attempt must not let a
      // later playing event re-arm position acceptance.
      final surfaceEagerPlaying =
          (acquisition?.loading ?? false) &&
              acquisition!.generation == _playbackGeneration
          ? acquisition.autoPlay && !acquisition.seekedDuringAttempt
          : _directLoadAutoPlay && !_directLoadPauseRequested;
      // Eager audio reached playing during the load; remember it so
      // the state can be reconciled once suppression lifts (#263).
      _suppressedPlayingState = (_playbackGeneration, backendState);
      // Surface it to the UI right away (#263 follow-up): the spinner
      // must clear when the first audio is audible, not when the load
      // future settles, and position updates are accepted from here
      // (see _handleBackendPosition). Side effects (history, end
      // watch, stable-playback tracking) still run once from the
      // replay after suppression lifts. A pause, seek or retry during
      // the load clears the surfaced generation again.
      if (surfaceEagerPlaying) {
        _eagerPlayingSurfacedGeneration = _playbackGeneration;
      }
      final timing = _startupTiming;
      if (surfaceEagerPlaying &&
          timing != null &&
          timing.generation == _playbackGeneration) {
        timing.readyAt ??= monotonicNow();
      }
      if (surfaceEagerPlaying &&
          ref.mounted &&
          !_stationOwnsBackend &&
          !state.isUsingVideoBackend &&
          (state.status == PlayerPlaybackStatus.loading ||
              state.isLoadingStream)) {
        state = state.copyWith(
          status: PlayerPlaybackStatus.playing,
          isLoadingStream: false,
          clearErrorMessage: true,
        );
      }
    }
    if (!ref.mounted ||
        _isSuppressingBackendEvents ||
        _stationOwnsBackend ||
        fromVideo != state.isUsingVideoBackend) {
      return;
    }
    if (isError && !fromVideo && _canReacquireAfterEngineError) {
      final failedId = _audioTrack?.videoId ?? state.currentTrack?.videoId;
      if (failedId != null && failedId.isNotEmpty) {
        _prefetch.invalidate(failedId);
      }
      // Stay in the loading state; the error is shown only after giving up.
      unawaited(
        _reacquireStream(
          anonymousOnly: true,
          engineError:
              backendState.errorMessage ??
              const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
        ),
      );
      return;
    }
    final missingFromMs = backendState.missingMediaFromMs;
    if (missingFromMs != null && !fromVideo) {
      if (state.status == PlayerPlaybackStatus.playing &&
          !_casting &&
          _canReacquireAfterEngineError) {
        DeviceLog.write(
          'player',
          'stream media missing bufferedEndMs=$missingFromMs',
        );
        _reacquireMissingMedia(missingFromMs);
      }
      return;
    }
    final handoff = _handoff;
    if (handoff != null) {
      if (isError && fromVideo && !handoff.toVideo) {
        // The song is about to take over anyway.
        handoff.activeFailed = true;
        return;
      }
      if (backendState.status == PlayerPlaybackStatus.playing) {
        handoff.wantsPlay = true;
      } else if (backendState.status == PlayerPlaybackStatus.completed ||
          (backendState.status == PlayerPlaybackStatus.paused &&
              !_awaitingInitialPlayback)) {
        handoff.wantsPlay = false;
      }
    }
    _trackStablePlayback(backendState.status);
    if (!fromVideo && backendState.status == PlayerPlaybackStatus.playing) {
      // The engine is actually playing: the stuck-start fallback may
      // arm from here (it re-arms after a transient pause, e.g. the
      // eager watchdog restart, cancelled it below).
      _logStartupLatencyIfPending(armFallback: true);
    } else if (!fromVideo &&
        backendState.status != PlayerPlaybackStatus.loading) {
      // Paused, completed, error or idle: no stuck start to log.
      _cancelStartupLogFallback();
    }
    final isAutoplayBlocked =
        !fromVideo &&
        backendState.status == PlayerPlaybackStatus.paused &&
        backendState.errorMessage?.kind == AppMessageKind.autoplayBlocked;
    if (isAutoplayBlocked) {
      _playbackStartWatchdog?.cancel();
    }
    if (backendState.status == PlayerPlaybackStatus.playing ||
        isError ||
        isAutoplayBlocked) {
      _awaitingInitialPlayback = false;
      _startingAfterHandoffGeneration = -1;
    }
    if (backendState.status == PlayerPlaybackStatus.playing) {
      _startEndWatch();
    } else if (backendState.status == PlayerPlaybackStatus.loading) {
      // iOS の just_audio は終わり際で位置が止まると 100ms で buffering
      // (loading) に切り替わるため、再生開始後に loading へ移った場合は
      // 見張りを止めずに維持する（一時停止からのシークや初回読込は除く）。
      if (_awaitingInitialPlayback || _recoveringStream) {
        _stopEndWatch();
      }
    } else {
      _stopEndWatch();
    }
    if (backendState.status == PlayerPlaybackStatus.playing) {
      _maybeRecordPlaybackHistory();
      if (_historySession != null) {
        _historySegmentStartMs ??= _currentHistoryPositionMs();
      }
    } else {
      _flushHistorySegment();
    }
    final keepInitialLoading =
        _awaitingInitialPlayback &&
        (backendState.status == PlayerPlaybackStatus.paused ||
            backendState.status == PlayerPlaybackStatus.idle);
    final effectiveStatus = keepInitialLoading
        ? PlayerPlaybackStatus.loading
        : backendState.status;
    final isLoading =
        keepInitialLoading ||
        backendState.status == PlayerPlaybackStatus.loading;
    final trackRoundedMs = (state.currentTrack?.durationSeconds ?? 0) * 1000;
    final isCoarseTrackPlaceholder =
        !fromVideo &&
        trackRoundedMs > 0 &&
        backendState.durationMs == trackRoundedMs &&
        _expectedDurationMs > 0 &&
        _expectedDurationMs != trackRoundedMs &&
        (_expectedDurationMs - trackRoundedMs).abs() < 1000;
    final reconciledDurationMs = isCoarseTrackPlaceholder
        ? _expectedDurationMs
        : reconcileDurationMs(
            expectedMs: _expectedDurationMs,
            reportedMs: backendState.durationMs,
          );

    if (isError && fromVideo) {
      _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason.videoError);
    }

    final prevDurationMs = state.durationMs;
    final nextDurationMs = reconciledDurationMs > 0
        ? reconciledDurationMs
        : state.durationMs;
    final nextErrorMessage = (isError || isAutoplayBlocked)
        ? backendState.errorMessage
        : null;
    final nextPositionMs = effectiveStatus == PlayerPlaybackStatus.playing
        ? state.positionMs
        : (currentPlaybackPositionMs > 0
              ? currentPlaybackPositionMs
              : _lastKnownPositionMs);

    if (state.status != effectiveStatus ||
        state.isLoadingStream != isLoading ||
        state.durationMs != nextDurationMs ||
        state.errorMessage != nextErrorMessage ||
        state.positionMs != nextPositionMs) {
      state = state.copyWith(
        status: effectiveStatus,
        isLoadingStream: isLoading,
        positionMs: nextPositionMs,
        durationMs: nextDurationMs,
        errorMessage: nextErrorMessage,
        clearErrorMessage: !isError && !isAutoplayBlocked,
      );
    }
    if (nextDurationMs > 0 && nextDurationMs != prevDurationMs) {
      _syncBufferedPositionFromActiveBackend();
    }

    if (fromVideo && state.isUsingVideoBackend) {
      unawaited(_syncExternalMediaSession(force: true));
    }

    // 完了イベントを取りこぼしても、状態が completed なら終了として扱う。
    // 次曲の読み込み中・再生開始前に届く前曲分の completed は捨てる
    // （完了イベント側と同じガード。二重処理は世代ガードで防ぐ）。
    if (backendState.status == PlayerPlaybackStatus.completed &&
        !_awaitingInitialPlayback &&
        state.currentTrack != null) {
      _onTrackCompleted(source: 'state');
    }

    if (isError &&
        fromVideo &&
        !_recoveringStream &&
        _activeOverrideUrl == null &&
        _streamRecoveryAttempts < 1 &&
        state.currentTrack != null) {
      unawaited(_recoverVideoStream());
    } else if (isError && fromVideo && !_recoveringStream) {
      _dropVideoPlaybackIntent();
    }
  }

  /// Replays a playing state recorded while backend events were
  /// suppressed for load [generation], once suppression has lifted
  /// (#263). Without this the controller stays in loading when the
  /// eager play already started audio during the load, because the
  /// `play()` after the load emits nothing when already playing.
  void _replaySuppressedPlayingState(int generation) {
    final recorded = _suppressedPlayingState;
    _suppressedPlayingState = null;
    if (recorded == null || recorded.$1 != generation) return;
    if (!ref.mounted ||
        generation != _playbackGeneration ||
        _isSuppressingBackendEvents ||
        state.isUsingVideoBackend) {
      return;
    }
    _handleBackendState(recorded.$2, fromVideo: false);
  }

  void _handleBackendPosition(int posMs, {required bool fromVideo}) {
    // While a load suppresses backend events, position is accepted
    // only after eager audio reached playing for the current
    // generation (#263 follow-up), so lyrics and the seek bar follow
    // the audible start instead of the load settle.
    final acceptDuringLoad =
        !fromVideo &&
        _mediaSwitchSuppressCount == 0 &&
        _eagerPlayingSurfacedGeneration >= 0 &&
        _eagerPlayingSurfacedGeneration == _playbackGeneration;
    if (!ref.mounted ||
        (_isSuppressingBackendEvents && !acceptDuringLoad) ||
        _stationOwnsBackend ||
        fromVideo != state.isUsingVideoBackend) {
      return;
    }
    _lastKnownPositionMs = posMs < 0 ? 0 : posMs;
    // First audible audio proxy (#263): the position advancing past
    // 100ms while playing, not the ready + playing state, which can
    // precede the first sound by over a second on iOS.
    if (!fromVideo && posMs > 100) {
      final timing = _startupTiming;
      if (timing != null &&
          timing.generation == _playbackGeneration &&
          timing.firstAudioAt == null &&
          posMs > timing.initialPositionMs + 100 &&
          (acceptDuringLoad || state.status == PlayerPlaybackStatus.playing)) {
        timing.firstAudioAt = monotonicNow();
        timing.firstAudioPositionMs = posMs;
        _logStartupLatencyIfPending();
      }
    }
    if (!fromVideo && _recoverFromMissingMedia(posMs)) return;
    if (!fromVideo &&
        !_prefetchPlaybackConfirmed &&
        state.status == PlayerPlaybackStatus.playing) {
      _prefetchPlaybackConfirmed = true;
      _scheduleNextTrackPrefetch(delay: prefetchTriggerDelay);
    }
    // Report watchtime segments in canonical song coordinates.
    final historyPos = _currentHistoryPositionMs(posMs);
    final segmentStart = _historySegmentStartMs;
    final lastPos = _historyLastPositionMs;
    _historyLastPositionMs = historyPos;
    if (segmentStart != null &&
        lastPos != null &&
        historyPos < lastPos - 1500) {
      _flushHistorySegment(endMs: lastPos);
      _historySegmentStartMs = historyPos;
    } else if (segmentStart != null &&
        historyPos - segmentStart >= _historyReportIntervalMs) {
      _flushHistorySegment(endMs: historyPos);
      _historySegmentStartMs = historyPos;
    }
    ref
        .read(playerPositionNotifierProvider)
        .update(posMs, fromBackendStream: true);
    if (fromVideo && state.isUsingVideoBackend) {
      unawaited(_syncExternalMediaSession(positionMsOverride: posMs));
    }
  }

  /// Whether a buffered update may be shown while backend events are
  /// suppressed for a load (#263): only for the current acquisition or
  /// direct (offline/override) load generation. State, position and
  /// completion stay suppressed; the backend tracker itself holds back
  /// values from the previous source until the new one is issued.
  bool get _acceptBufferedDuringLoad {
    if (_mediaSwitchSuppressCount > 0 || state.isUsingVideoBackend) {
      return false;
    }
    final acquisition = _acquisition;
    if (acquisition != null &&
        acquisition.loading &&
        acquisition.generation == _playbackGeneration) {
      return true;
    }
    return _directLoadGeneration >= 0 &&
        _directLoadGeneration == _playbackGeneration;
  }

  void _handleBackendBufferedPosition(
    int bufferedMs, {
    required bool fromVideo,
  }) {
    if (!ref.mounted ||
        _stationOwnsBackend ||
        fromVideo != state.isUsingVideoBackend ||
        (_isSuppressingBackendEvents &&
            (fromVideo || !_acceptBufferedDuringLoad))) {
      return;
    }
    final track = state.currentTrack;
    final durationMs = state.durationMs;
    if (track == null || track.isLiveStream || durationMs <= 0) {
      ref.read(playerBufferedPositionNotifierProvider).update(0);
      return;
    }
    if (!fromVideo && _isPlayingOfflineTrack) {
      ref
          .read(playerBufferedPositionNotifierProvider)
          .update(durationMs, durationMs: durationMs);
      return;
    }
    ref
        .read(playerBufferedPositionNotifierProvider)
        .update(bufferedMs, durationMs: durationMs);
  }

  /// Acquires the stream again when playback reaches the part of the timeline
  /// that never loaded, where the engine would go on in silence (#221).
  /// Returns whether it did.
  bool _recoverFromMissingMedia(int posMs) {
    if (state.status != PlayerPlaybackStatus.playing ||
        _confirmedDuration.source != DurationSource.stream ||
        _casting ||
        !_canReacquireAfterEngineError) {
      return false;
    }
    final endMs = audibleEndMs(
      declaredMs: _confirmedDuration.durationMs,
      rawMs: _rawAudioDurationMs,
    );
    if (endMs == null || posMs < endMs - _audibleEndMarginMs) return false;
    DeviceLog.write(
      'player',
      'stream media missing pos=$posMs audibleEndMs=$endMs '
          'rawMs=$_rawAudioDurationMs '
          'confirmedMs=${_confirmedDuration.durationMs}',
    );
    _reacquireMissingMedia(posMs);
    return true;
  }

  /// Acquires the stream again to go on from [positionMs].
  void _reacquireMissingMedia(int positionMs) {
    final failedId = _audioTrack?.videoId ?? state.currentTrack?.videoId;
    if (failedId != null && failedId.isNotEmpty) {
      _prefetch.invalidate(failedId);
    }
    // The old source keeps running until the new one is loaded: in the
    // background, iOS may suspend the app once its audio stops.
    unawaited(
      _reacquireStream(
        anonymousOnly: false,
        engineError: const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
        positionMs: positionMs,
      ),
    );
  }

  void _handleBackendCompleted({required bool fromVideo}) {
    if (!ref.mounted ||
        _isSuppressingBackendEvents ||
        _stationOwnsBackend ||
        fromVideo != state.isUsingVideoBackend) {
      return;
    }
    if (_awaitingInitialPlayback) return;
    _onTrackCompleted(source: 'event');
  }

  /// ステーションが再生エンジンを使っているか。
  bool get _stationOwnsBackend =>
      ref.read(playbackOwnerProvider) == PlaybackOwner.station;

  /// OS の再生要求を外部処理（所有者への振り分け）にするかを反映する。
  void _syncRemotePlayRouting() {
    if (!ref.mounted) return;
    _backend.setRemotePlayHandledExternally(
      _stationOwnsBackend ||
          _needsAudioReloadAfterStation ||
          _needsStreamReacquire ||
          _acquisition != null ||
          _isDirectLoadInFlight ||
          state.isUsingVideoBackend,
    );
  }

  /// Serializes ownership return from station back to song, awaiting station
  /// backend stop before starting song playback. Returns `false` if handoff
  /// fails closed or the controller is disposed.
  Future<bool> _takeBackendFromStation() async {
    _cancelAcquisition();
    final taken = await ref.read(playbackOwnerProvider.notifier).takeForSong();
    if (!taken || !ref.mounted) return false;
    _needsAudioReloadAfterStation = false;
    _syncRemotePlayRouting();
    return true;
  }

  /// ステーションへ再生エンジンを譲る。曲は一時停止し、位置・キュー・状態は
  /// 保持する。次に曲を再生するときは音源を決め直して、この位置から再開する。
  Future<void> suspendForStation() async {
    final hadTrack = state.currentTrack != null;
    final wasUsingVideo = state.isUsingVideoBackend;
    final rawPosition =
        currentPlaybackPositionMs > 0 && !_isSuppressingBackendEvents
        ? currentPlaybackPositionMs
        : _lastKnownPositionMs;
    final position =
        (wasUsingVideo &&
            state.currentPairing != null &&
            state.currentPairing!.kind == YtmTrackMediaKind.paired)
        ? state.currentPairing!.toSongPositionMs(rawPosition)
        : rawPosition;
    // 読み込み中の解決・開始確認・終了見張りを止める。
    final oldGeneration = _playbackGeneration;
    final generation = ++_playbackGeneration;
    if (_historyRecordedGeneration == oldGeneration) {
      // 同じ再生の再開では履歴を二重に記録しない。
      _historyRecordedGeneration = generation;
    }
    _mediaSwitchGeneration++;
    _cancelAcquisition();
    _cancelPrefetch('station');
    _prefetchPlaybackConfirmed = false;
    _activeCancelToken?.cancel('station');
    _activeCancelToken = null;
    _lyricsCancelToken?.cancel('station');
    _lyricsCancelToken = null;
    final wasLoadingVideo = _cancelHandoff();
    _playbackStartWatchdog?.cancel();
    _stopEndWatch();
    _awaitingInitialPlayback = false;
    _videoRecovery = null;
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(
      _BackgroundVideoResumeBlockReason.stationOrCastHandoff,
    );
    _flushHistorySegment(endMs: position);
    _mediaSwitchSuppressCount++;
    try {
      if (wasLoadingVideo) {
        try {
          await _videoBackend.stop();
        } catch (_) {}
      }
      if (wasUsingVideo) {
        try {
          await _pauseVideo();
        } catch (_) {}
        try {
          await _videoBackend.stop();
        } catch (_) {}
        _clearExternalMediaSession();
      } else if (state.isPlaying ||
          state.status == PlayerPlaybackStatus.loading) {
        try {
          await _backend.pause();
        } catch (_) {}
      }
    } finally {
      _mediaSwitchSuppressCount--;
    }
    if (!ref.mounted) return;
    _stationResumePositionMs = position;
    _needsAudioReloadAfterStation = hadTrack;
    _suppressBackendEvents = false;
    _setBufferedPositionImmediate(0);
    if (hadTrack) {
      _setDiscretePositionMs(position);
      state = state.copyWith(
        status: PlayerPlaybackStatus.paused,
        isLoadingStream: false,
        isUsingVideoBackend: false,
        positionMs: position,
        clearErrorMessage: true,
      );
    } else if (wasUsingVideo) {
      state = state.copyWith(isUsingVideoBackend: false);
    }
    _syncRemotePlayRouting();
  }

  /// ステーションが使った再生エンジンを曲へ戻した後、曲の音源を決め直して
  /// 保存位置から再生する。
  Future<void> _reloadAfterStation({int? expirySerial}) async {
    final track = state.canonicalCurrentTrack ?? state.currentTrack;
    if (track == null || _reloadingAfterStation) return;
    _reloadingAfterStation = true;
    final sleepSerial = expirySerial ?? _sleepExpirySerial;
    try {
      final taken = await ref
          .read(playbackOwnerProvider.notifier)
          .takeForSong();
      if (!taken || !ref.mounted) return;
      final generation = _playbackGeneration;
      final cancelToken = CancelToken();
      _activeCancelToken?.cancel('superseded');
      _activeCancelToken = cancelToken;
      _streamRecoveryAttempts = 0;
      _videoStallRecoveries = 0;
      _dropVideoPlaybackIntent();
      _suppressBackendEvents = true;
      _awaitingInitialPlayback = sleepSerial == _sleepExpirySerial;
      state = state.copyWith(
        status: PlayerPlaybackStatus.loading,
        isLoadingStream: true,
        isUsingVideoBackend: false,
        clearErrorMessage: true,
      );
      await _resolveAndStartAudio(
        generation: generation,
        track: track,
        overrideStreamUrl: _activeOverrideUrl,
        fallbackStreamUrl: _activeFallbackUrl,
        cancelToken: cancelToken,
        initialPositionMs: _stationResumePositionMs,
        sleepSerial: sleepSerial,
      );
      // Also when the sleep timer ran out meanwhile: the video loads paused, so
      // that the next play goes on with it instead of the audio only.
      if (ref.mounted &&
          generation == _playbackGeneration &&
          !_casting &&
          state.activeMediaMode == PlayerMediaMode.video &&
          state.currentPairing != null &&
          _videoFailedGeneration != generation) {
        unawaited(
          _switchToVideoBackend(
            generation: generation,
            pairing: state.currentPairing!,
            autoStart: true,
          ),
        );
      }
    } finally {
      _reloadingAfterStation = false;
    }
  }

  /// 再生先をスマホと TV の間で切り替える。位置とキューを保ち、新しい側で
  /// 音源を決め直す。[select] は、古い側を止めた後に呼ぶ。
  ///
  /// [resume] が false なら一時停止のままにし、次の再生で読み直す。
  Future<void> switchPlaybackTarget({
    required void Function() select,
    required bool resume,
  }) async {
    final sleepSerial = _sleepExpirySerial;
    if (_stationOwnsBackend) {
      // Complete station backend release and ownership handoff before
      // touching any shared backend or switching the routing target.
      final taken = await ref
          .read(playbackOwnerProvider.notifier)
          .takeForSong();
      if (!taken || !ref.mounted) return;
    } else {
      await suspendForStation();
      if (!ref.mounted) return;
    }
    _mediaSwitchSuppressCount++;
    try {
      try {
        await _videoBackend.stop();
      } catch (_) {}
      _clearExternalMediaSession();
      _backend.cancelPendingInterruptionResume();
      _blockBackgroundVideoResume(
        _BackgroundVideoResumeBlockReason.stationOrCastHandoff,
      );
      try {
        await _backend.stop();
      } catch (_) {
        // A disconnected TV backend cannot be stopped.
      }
      if (!ref.mounted) return;
      select();
    } finally {
      _mediaSwitchSuppressCount--;
    }
    if (!ref.mounted) return;
    _syncRemotePlayRouting();
    if (resume && state.currentTrack != null) {
      await _reloadAfterStation(expirySerial: sleepSerial);
    }
  }

  /// TV へ先に渡す曲。並びは曲が終わった時の進み方と同じ規則で決める。
  ///
  /// 1 曲リピートは TV 側で繰り返す（loop）。
  ({List<YtmTrack> tracks, bool loop}) castUpcoming(int max) {
    final queue = state.queue;
    final index = state.currentIndex;
    if (state.sleepTimerAtTrackEnd || index < 0 || index >= queue.length) {
      return (tracks: const [], loop: false);
    }
    if (state.repeatMode == PlayerRepeatMode.one) {
      return (tracks: const [], loop: true);
    }
    final hideExplicit = ref.read(hideExplicitProvider);
    final wraps = state.repeatMode == PlayerRepeatMode.all;
    final candidates = <YtmTrack>[
      ...queue.skip(index + 1),
      if (wraps)
        for (var round = 0; round * queue.length < max; round++) ...queue,
      if (!wraps && _autoplayEligible()) ...state.autoplayTracks,
    ].where((t) => !hideExplicit || !t.isExplicit);
    return (
      // TV が扱えない項目から先は、スマホがその項目を処理してから渡す。
      tracks: candidates
          .takeWhile((t) => t.isPlayable && !t.isLiveStream)
          .take(max)
          .toList(growable: false),
      loop: false,
    );
  }

  /// TV が自分で次の項目へ進んだ時に追従する。音源は TV がもう再生して
  /// いるため、読み込みはしない。
  void _followCastItem(CastItemChange change) {
    if (!ref.mounted || !_casting || _stationOwnsBackend) return;
    // 前の曲は、実際に受け取った最後の位置で閉じる。再生エンジンの位置は
    // もう新しい曲のものになっている。
    final lastPositionMs = _historyLastPositionMs;
    if (lastPositionMs == null) _historySegmentStartMs = null;
    _endHistorySession(endMs: lastPositionMs);
    _historyLastPositionMs = null;
    _playbackStartWatchdog?.cancel();
    _completionHandledGeneration = -1;
    _awaitingInitialPlayback = false;
    _cancelAcquisition();
    _cancelPrefetch('cast item');
    _prefetchPlaybackConfirmed = false;
    _videoRecovery = null;
    _suppressBackendEvents = false;
    _streamRecoveryAttempts = 0;
    _videoStallRecoveries = 0;
    _dropVideoPlaybackIntent();
    _lastUserSeekAt = null;
    _lastUserSeekCompletedAt = null;
    _setDiscretePositionMs(0);
    _setBufferedPositionImmediate(0);

    if (change.repeated) {
      _restartHistoryForReplay();
      state = state.copyWith(positionMs: 0, clearErrorMessage: true);
      return;
    }

    final videoId = change.item.track.videoId;
    bool matches(YtmTrack t) => t.videoId == videoId;
    var queue = state.queue;
    List<YtmTrack>? autoplayTracks;
    var index = queue.indexWhere(matches, state.currentIndex + 1);
    if (index < 0) index = queue.indexWhere(matches);
    if (index < 0) {
      final at = state.autoplayTracks.indexWhere(matches);
      if (at < 0) {
        // 渡した直後にキューから外された曲（この読み込みで渡した項目だけが
        // ここへ来る）。TV がそのまま流すと表示と食い違うため、いまの曲を
        // 基準に、キューの次へ 1 曲だけ進み直す。
        unawaited(skipToNext(fromCompletion: true));
        return;
      }
      queue = [...queue, ...state.autoplayTracks.take(at + 1)];
      index = queue.length - 1;
      autoplayTracks = state.autoplayTracks.skip(at + 1).toList();
      // 残りの候補を捨てないよう、種だけ新しい末尾へ進める。
      _autoplayGeneration++;
      _autoplayToken?.cancel('autoplay seed changed');
      _autoplayToken = null;
      _autoplayInFlight = null;
      _autoplaySeedId = videoId;
    }

    final generation = ++_playbackGeneration;
    _activeCancelToken?.cancel('superseded');
    _pairingCancelToken?.cancel('superseded');
    _cancelHandoff();
    _completePairingCompleter(null);
    _mediaSwitchGeneration++;
    _videoFailedGeneration = -1;
    _activeVideoStreamInfo = null;
    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;
    _isPlayingOfflineTrack = false;
    _activeOverrideUrl = null;
    _activeFallbackUrl = null;
    _activeStreamInfo = change.item.stream;
    if (change.item.stream != null) _audioStreamStale = false;
    _rawLyricsOutcome = null;
    _confirmedDuration = resolveDuration(
      streamDurationMs: change.item.stream?.effectiveDurationMs,
      entryDurationSeconds: queue[index].durationSeconds,
    );
    _expectedDurationMs = _confirmedDuration.durationMs;
    final track = applyResolvedDuration(queue[index], _confirmedDuration);
    _audioTrack = track;
    queue = [...queue]..[index] = track;
    _hasMutatedRecent = true;
    final recent = _prependRecentTrack(track);
    state = state.copyWith(
      queue: queue,
      currentIndex: index,
      autoplayTracks: autoplayTracks,
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      positionMs: 0,
      durationMs: _confirmedDuration.durationMs,
      clearErrorMessage: true,
      clearLyricsOutcome: true,
      isLoadingLyrics: true,
      relatedShelves: const [],
      isLoadingRelated: true,
      localRecentTracks: recent,
      recentTracks: _mergedRecent(recent),
      resumeCandidateDismissed: false,
      clearCurrentPairing: true,
      isResolvingPairing: false,
      isUsingVideoBackend: false,
      activeMediaMode: PlayerMediaMode.song,
    );
    unawaited(_saveRecentTracks());
    unawaited(
      _loadLyricsForTrack(
        generation: generation,
        loadSeq: ++_lyricsLoadSeq,
        track: track,
        cancelToken: _resetLyricsCancelToken(),
      ),
    );
    unawaited(
      _loadWatchNextAndRelated(
        generation: generation,
        track: track,
        preserveExplicitQueue: true,
        cancelToken: cancelToken,
      ),
    );
  }

  /// 再生に影響させずに、ライブ配信（ステーション）を端末内の最近再生へ入れる。
  void recordExternalRecent(YtmTrack track) {
    if (!track.isPlayable) return;
    _hasMutatedRecent = true;
    final updated = _prependRecentTrack(
      track.copyWith(clearDurationSeconds: true),
    );
    state = state.copyWith(
      localRecentTracks: updated,
      recentTracks: _mergedRecent(updated),
    );
    unawaited(_saveRecentTracks());
  }

  Future<void> _disposeResources() async {
    _cancelStartupLogFallback();
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    // 作り直し後の取得が中断済みの古い取得にまとめられないようにする。
    _remoteHistoryGeneration++;
    _remoteHistoryToken?.cancel('disposed');
    _remoteHistoryToken = null;
    _remoteHistoryInFlight = null;
    _autoplayGeneration++;
    _autoplayToken?.cancel('disposed');
    _autoplayToken = null;
    _autoplayInFlight = null;
    _endHistorySession();
    _sleepTimer?.cancel();
    _playbackStartWatchdog?.cancel();
    _stopEndWatch();
    _dropVideoPlaybackIntent();
    _acquisition?.cancel();
    _acquisition = null;
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    _prefetch.clear();
    _stablePlaybackTimer?.cancel();
    _activeCancelToken?.cancel('disposed');
    _lyricsCancelToken?.cancel('disposed');
    _pairingCancelToken?.cancel('disposed');
    _cancelHandoff();
    _reducedQualityTimer?.cancel();
    _completePairingCompleter(null);
    _clearExternalMediaSession();
    _backend.cancelPendingInterruptionResume();
    await _stateSub?.cancel();
    await _positionSub?.cancel();
    await _bufferedPositionSub?.cancel();
    await _completedSub?.cancel();
    await _videoStateSub?.cancel();
    await _videoPositionSub?.cancel();
    await _videoBufferedPositionSub?.cancel();
    await _videoCompletedSub?.cancel();
    await _skipNextSub?.cancel();
    await _skipPrevSub?.cancel();
    await _pauseRequestedSub?.cancel();
    await _playRequestedSub?.cancel();
    await _seekRequestedSub?.cancel();
    await _audioDuckingSub?.cancel();
    await _castItemSub?.cancel();
  }

  Future<void> _loadPersistedData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      List<String> liked;
      if (isWebRuntime) {
        liked = const <String>[];
        try {
          await prefs.remove(_likedKey);
        } catch (_) {}
      } else {
        liked = prefs.getStringList(_likedKey) ?? const <String>[];
      }
      final history =
          prefs.getStringList(_searchHistoryKey) ?? const <String>[];
      final savedVolume = prefs.getDouble(_volumeKey)?.clamp(0.0, 1.0);
      final preferVideo = prefs.getBool(_preferVideoKey);
      final rawRecent = prefs.getString(_recentKey);
      final playedAt = _decodePlayedAt(prefs.getString(_recentPlayedAtKey));
      _restoreHistoryRemovals(prefs.getString(_historyRemovalsKey));
      var recent = <YtmTrack>[];
      if (rawRecent != null && rawRecent.isNotEmpty) {
        final decoded = jsonDecode(rawRecent);
        if (decoded is List) {
          recent = [
            for (final item in decoded)
              if (item is Map)
                if (YtmTrack.fromJson(Map<String, dynamic>.from(item))
                    case final parsed when parsed.isPlayable)
                  parsed,
          ];
        }
      }

      if (!ref.mounted) return;
      final localRecent = state.localRecentTracks;
      final mergedRecent = _hasMutatedRecent
          ? [
              ...localRecent,
              for (final item in recent)
                if (!localRecent.any((e) => e.videoId == item.videoId)) item,
            ].take(_maxRecentTracks).toList(growable: false)
          : recent;
      // 読み込み中に再生した曲の時刻を優先する。
      _recentPlayedAtMs = _prunePlayedAt({
        ...playedAt,
        ..._recentPlayedAtMs,
      }, mergedRecent);
      final mergedHistory = _hasMutatedSearchHistory
          ? [
              ...state.searchHistory,
              for (final q in history)
                if (!state.searchHistory.contains(q)) q,
            ].take(_maxSearchHistory).toList(growable: false)
          : history;
      final resolvedVolume = (!_hasMutatedVolume && savedVolume != null)
          ? savedVolume
          : state.volume;
      if (!_hasMutatedVolume && savedVolume != null) {
        if (savedVolume > 0.01) {
          _lastNonZeroVolume = savedVolume;
        }
        unawaited(_backend.setVolume(savedVolume));
        unawaited(_videoBackend.setVolume(savedVolume));
      }
      state = state.copyWith(
        likedVideoIds: isWebRuntime
            ? const <String>{}
            : (_hasMutatedLikes ? state.likedVideoIds : liked.toSet()),
        searchHistory: mergedHistory,
        localRecentTracks: mergedRecent,
        recentTracks: _mergedRecent(mergedRecent),
        volume: resolvedVolume,
        userPreferredVideoMode: state.userPreferredVideoMode ?? preferVideo,
      );
      _publishRecentPriority(mergedRecent);
      unawaited(_cleanRecentDurationsFromRecords());
    } catch (_) {
      // 永続化ストレージが使えない環境ではメモリ状態のみで継続する
    }
  }

  Future<void> _saveLikes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_likedKey, state.likedVideoIds.toList());
    } catch (_) {}
  }

  Future<void> _saveRecentTracks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // 公式履歴の曲は保存しない（端末内の再生だけ）。
      final encoded = jsonEncode([
        for (final t in state.localRecentTracks) t.toJson(),
      ]);
      await prefs.setString(_recentKey, encoded);
      await prefs.setString(_recentPlayedAtKey, jsonEncode(_recentPlayedAtMs));
    } catch (_) {}
  }

  void _restoreHistoryRemovals(String? raw) {
    if (raw == null) return;
    try {
      _historyRemovals
        ..restore(jsonDecode(raw))
        ..prune(clock().millisecondsSinceEpoch);
    } catch (_) {
      // Unreadable: a removed song may show up once more.
    }
  }

  Future<void> _saveHistoryRemovals() async {
    try {
      _historyRemovals.prune(clock().millisecondsSinceEpoch);
      final encoded = jsonEncode(_historyRemovals.toJson());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_historyRemovalsKey, encoded);
    } catch (_) {}
  }

  Future<void> _saveSearchHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_searchHistoryKey, state.searchHistory);
    } catch (_) {}
  }

  /// Keeps song or video for the next track, new playbacks and restarts.
  void _rememberVideoPreference(bool video) {
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_preferVideoKey, video);
      } catch (_) {}
    }());
  }

  Future<void> _saveVolume(double volume) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_volumeKey, volume.clamp(0.0, 1.0));
    } catch (_) {}
  }

  /// 指定された楽曲（またはキュー全体）の再生を開始する。
  ///
  /// [startPositionMs] is a position in [track] itself, used to resume an
  /// episode. It is ignored when it is not before the known end.
  Future<void> playTrack(
    YtmTrack track, {
    int startPositionMs = 0,
    List<YtmTrack>? queue,
    String? overrideStreamUrl,
    String? fallbackStreamUrl,
    bool fetchWatchNextContext = true,
    bool routeLiveToStation = true,
  }) => _playTrack(
    track,
    startPositionMs: startPositionMs,
    queue: queue,
    overrideStreamUrl: overrideStreamUrl,
    fallbackStreamUrl: fallbackStreamUrl,
    fetchWatchNextContext: fetchWatchNextContext,
    routeLiveToStation: routeLiveToStation,
  );

  /// Shared playback entry point for [playTrack] and [playAutoplayIndex].
  ///
  /// When [autoplayPromoteTracks] is provided, the queue and remaining autoplay
  /// tracks are recomputed from the latest state right before committing, so
  /// queue/index/autoplay updates happen atomically after the offline record
  /// lookup completes.
  ///
  /// [queueIndex] is the position of [track] in [queue]. Moves within the queue
  /// must pass it: the queue may hold the same song more than once.
  ///
  /// [automatic] marks a change the user did not ask for, such as the end of
  /// the previous song.
  Future<void> _playTrack(
    YtmTrack track, {
    int startPositionMs = 0,
    List<YtmTrack>? queue,
    int? queueIndex,
    String? overrideStreamUrl,
    String? fallbackStreamUrl,
    bool fetchWatchNextContext = true,
    bool routeLiveToStation = true,
    List<YtmTrack>? autoplayPromoteTracks,
    bool automatic = false,
  }) async {
    if (!track.isPlayable && overrideStreamUrl == null) {
      return;
    }
    final sleepSerial = _sleepExpirySerial;
    // Taken together with [queue], before any wait. A new queue has none.
    final origins = _shuffleOrigins;
    final queueOrigins =
        queueIndex != null &&
            identical(queue, state.queue) &&
            origins?.length == queue?.length
        ? origins
        : null;
    // 画面から選ばれたライブ配信（ステーション・配信中ライブ）は、曲の
    // 状態・キューに触れずにステーション専用プレイヤーへ渡す。キュー内の
    // 遷移（次へ・前へ・自動再生）では渡さず、現行どおり扱う。
    if (routeLiveToStation && track.isLiveStream && overrideStreamUrl == null) {
      ref.read(stationOpenRequestProvider.notifier).request(track);
      return;
    }
    if (!await _takeBackendFromStation()) return;
    if (routeLiveToStation) _lastPlayPressAt = monotonicNow();

    _endHistorySession();
    _stopEndWatch();
    final generation = ++_playbackGeneration;
    _startupTiming = _StartupTiming(
      generation: generation,
      requestedAt: monotonicNow(),
      initialPositionMs: startPositionMs,
    );
    _cancelStartupLogFallback();
    _prefetchPlaybackConfirmed = false;
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    _prefetchScheduleSeq++;
    // Cancel any background prefetch for a different track immediately; a
    // matching in-flight prefetch is left intact for foreground promotion.
    if (_prefetch.activePrefetchVideoId != null &&
        _prefetch.activePrefetchVideoId != track.videoId) {
      _prefetch.cancelActive('track changed');
    }
    _activeCancelToken?.cancel('superseded');
    _pairingCancelToken?.cancel('superseded');
    _cancelHandoff();
    _completePairingCompleter(null);
    _mediaSwitchGeneration++;
    _videoFailedGeneration = -1;
    _activeVideoStreamInfo = null;
    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;
    // 記録の読み取りを待つ間も前曲の完了合図を二重に処理しない。
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = true;
    final wasUsingVideo = state.isUsingVideoBackend;
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(
      _BackgroundVideoResumeBlockReason.trackOrModeChanged,
    );
    if (wasUsingVideo) {
      try {
        await _videoBackend.stop();
      } catch (_) {}
      _clearExternalMediaSession();
      if (!ref.mounted || generation != _playbackGeneration) return;
    }

    // ダウンロード記録がある曲は、入口の尺ではなく記録側の確定尺を
    // 再生開始時点から使う。入口ごとに個別に補わず、どの入口から来ても
    // 同じ尺になるよう、ここ（再生の共通経路）で一本化する。
    DownloadedTrackRecord? knownRecord;
    var recordChecked = false;
    if (overrideStreamUrl == null && track.isPlayable) {
      recordChecked = true;
      try {
        knownRecord = await _offlineStore.getRecord(track.videoId);
      } catch (_) {
        knownRecord = null;
        recordChecked = false;
      }
      if (!ref.mounted || generation != _playbackGeneration) return;
    }
    final startResolved = knownRecord == null
        ? null
        : resolveDuration(
            recordDurationMs: knownRecord.durationMs,
            recordDurationSeconds: knownRecord.track.durationSeconds,
            entryDurationSeconds: track.durationSeconds,
            allowEntryFallback: false,
          );
    final startTrack = startResolved == null
        ? track
        : applyResolvedDuration(track, startResolved);
    if (startResolved != null) {
      _logResolvedDuration(startResolved);
    }

    _streamRecoveryAttempts = 0;
    _videoStallRecoveries = 0;
    _dropVideoPlaybackIntent();
    _videoRecovery = null;
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = sleepSerial == _sleepExpirySerial;
    _confirmedDuration =
        startResolved ??
        resolveDuration(entryDurationSeconds: track.durationSeconds);
    _expectedDurationMs = _confirmedDuration.durationMs;
    _lastUserSeekAt = null;
    _lastUserSeekCompletedAt = null;
    _activeStreamInfo = null;
    _rawLyricsOutcome = null;
    _activeOverrideUrl = overrideStreamUrl;
    _activeFallbackUrl = fallbackStreamUrl;
    final startMs =
        startPositionMs <= 0 ||
            (_expectedDurationMs > 0 && startPositionMs >= _expectedDurationMs)
        ? 0
        : startPositionMs;
    _setDiscretePositionMs(startMs);
    _setBufferedPositionImmediate(0);
    final wasPlaying = state.isPlaying;

    // Recompute promoted autoplay tracks against the latest queue so concurrent
    // queue edits (e.g. addToQueue / enqueueNext) during getRecord are kept.
    final List<YtmTrack>? resolvedQueue;
    if (autoplayPromoteTracks != null && autoplayPromoteTracks.isNotEmpty) {
      final baseQueue = state.queue;
      final target = autoplayPromoteTracks.last;
      final seenIds = {
        for (final t in baseQueue)
          if (t.videoId != target.videoId) t.videoId,
      };
      final moving = <YtmTrack>[
        for (var i = 0; i < autoplayPromoteTracks.length - 1; i++)
          if (autoplayPromoteTracks[i].videoId != target.videoId &&
              seenIds.add(autoplayPromoteTracks[i].videoId))
            autoplayPromoteTracks[i],
        target,
      ];
      resolvedQueue = [
        for (final t in baseQueue)
          if (t.videoId != target.videoId) t,
        ...moving,
      ];
    } else {
      resolvedQueue = queue;
    }

    // 再生できない項目と、画面から渡された明示キューのライブ配信は入れない
    // （キュー内の遷移で渡し直すキューのライブ配信は、そのまま保つ）。
    bool keepsInQueue(YtmTrack item) =>
        item.videoId == track.videoId ||
        (item.isPlayable && (!routeLiveToStation || !item.isLiveStream));
    final nextQueue = _buildInitialQueue(
      startTrack,
      explicitQueue: resolvedQueue == null
          ? null
          : [
              for (final item in resolvedQueue)
                if (keepsInQueue(item))
                  startResolved != null && item.videoId == track.videoId
                      ? applyResolvedDuration(item, startResolved)
                      : item,
            ],
    );
    // The same song may be in the queue more than once: use the given position,
    // then the very item that was picked, and the first copy only as a last
    // resort.
    final sourceIndex = resolvedQueue == null
        ? -1
        : queueIndex != null &&
              queueIndex >= 0 &&
              queueIndex < resolvedQueue.length &&
              resolvedQueue[queueIndex].videoId == track.videoId
        ? queueIndex
        : resolvedQueue.indexWhere((t) => identical(t, track));
    final nextIndex = resolvedQueue == null || sourceIndex < 0
        ? nextQueue.indexWhere((t) => t.videoId == track.videoId)
        : resolvedQueue.take(sourceIndex).where(keepsInQueue).length;

    // Derive remaining autoplay tracks from the latest state so candidates
    // fetched while awaiting getRecord are preserved, and cancel any stale
    // fetch tied to the previous seed.
    List<YtmTrack>? updatedAutoplayTracks;
    if (autoplayPromoteTracks != null) {
      final eligible =
          ref.read(autoplayProvider) &&
          state.repeatMode == PlayerRepeatMode.off &&
          !state.shuffle &&
          nextQueue.isNotEmpty;
      if (eligible) {
        final newSeed = nextQueue.last.videoId;
        if (_autoplaySeedId != newSeed) {
          _autoplayGeneration++;
          _autoplayToken?.cancel('autoplay seed changed');
          _autoplayToken = null;
          _autoplayInFlight = null;
          _autoplaySeedId = newSeed;
        }
        final consumedIds = {
          for (final t in autoplayPromoteTracks) t.videoId,
          for (final t in nextQueue) t.videoId,
        };
        final hideExplicit = ref.read(hideExplicitProvider);
        updatedAutoplayTracks = [
          for (final t in state.autoplayTracks)
            if (!consumedIds.contains(t.videoId) &&
                (!hideExplicit || !t.isExplicit))
              t,
        ];
      } else {
        _autoplayGeneration++;
        _autoplayToken?.cancel('autoplay ineligible');
        _autoplayToken = null;
        _autoplayInFlight = null;
        _autoplaySeedId = null;
        updatedAutoplayTracks = const [];
      }
    }

    _hasMutatedRecent = true;
    // 確定前は尺なしで最近再生へ入れ、確定後に更新する。記録で確定済み
    // ならその尺で入れる。入口の尺をそのまま保存しない。
    final updatedRecent = _prependRecentTrack(
      startResolved == null
          ? track.copyWith(clearDurationSeconds: true)
          : startTrack,
    );

    final willResolvePairing =
        overrideStreamUrl == null &&
        startTrack.isPlayable &&
        !startTrack.isLiveStream &&
        _pairingApi != null;
    if (willResolvePairing) {
      _pairingGeneration = generation;
      _pairingCompleter = Completer<YtmTrackPairing?>();
    } else {
      _pairingGeneration = -1;
      _pairingCompleter = null;
    }

    final previousId = state.currentTrack?.videoId;
    if (!automatic &&
        previousId != null &&
        previousId != track.videoId &&
        state.canonicalCurrentTrack?.videoId != track.videoId) {
      _cancelTrackEndSleepTimerForMove();
    }

    _resetLikeCountState();
    _shuffleOrigins =
        queueOrigins == null || resolvedQueue == null || !state.shuffle
        ? null
        : [
            for (var i = 0; i < resolvedQueue.length; i++)
              if (keepsInQueue(resolvedQueue[i])) queueOrigins[i],
          ];
    state = state.copyWith(
      queue: nextQueue,
      currentIndex: nextIndex >= 0 ? nextIndex : 0,
      autoplayTracks: updatedAutoplayTracks,
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      positionMs: startMs,
      durationMs: _confirmedDuration.durationMs,
      clearErrorMessage: true,
      clearLyricsOutcome: true,
      clearCurrentTrackLikeCount: true,
      isLoadingLyrics: true,
      relatedShelves: const [],
      isLoadingRelated:
          fetchWatchNextContext &&
          overrideStreamUrl == null &&
          track.isPlayable,
      localRecentTracks: updatedRecent,
      recentTracks: _mergedRecent(updatedRecent),
      resumeCandidateDismissed: false,
      clearCurrentPairing: true,
      isResolvingPairing: willResolvePairing,
      isUsingVideoBackend: false,
      activeMediaMode: resolveActiveMediaMode(
        null,
        state.userPreferredVideoMode,
        videoSupported: !isWebRuntime,
        fallbackTrack: startTrack,
      ),
    );
    unawaited(_saveRecentTracks());
    if (wasPlaying && !wasUsingVideo) {
      await _backend.pause();
      if (!ref.mounted || generation != _playbackGeneration) return;
    }

    final shouldFetchWatchNext =
        fetchWatchNextContext && overrideStreamUrl == null && track.isPlayable;

    await Future.wait([
      _resolveAndStartAudio(
        generation: generation,
        track: startTrack,
        overrideStreamUrl: overrideStreamUrl,
        fallbackStreamUrl: fallbackStreamUrl,
        cancelToken: cancelToken,
        knownRecord: knownRecord,
        recordChecked: recordChecked,
        initialPositionMs: startMs,
        sleepSerial: sleepSerial,
      ),
      _loadLyricsForTrack(
        generation: generation,
        loadSeq: ++_lyricsLoadSeq,
        track: startTrack,
        cancelToken: _resetLyricsCancelToken(),
      ),
      if (overrideStreamUrl == null && track.isPlayable)
        _loadTrackLikeCount(
          generation: generation,
          track: startTrack,
          cancelToken: cancelToken,
        ),
      if (shouldFetchWatchNext)
        _loadWatchNextAndRelated(
          generation: generation,
          track: startTrack,
          preserveExplicitQueue: resolvedQueue != null,
          cancelToken: cancelToken,
        )
      else if (willResolvePairing)
        _resolvePairingForTrack(
          generation: generation,
          track: startTrack,
          watchNext: null,
        ),
    ]);
  }

  /// ローカルバンドル済みデモ楽曲を全画面プレイヤーで再生する。
  Future<void> playLocalDemo(LoadedLocalDemo demo) async {
    final sleepSerial = _sleepExpirySerial;
    if (!await _takeBackendFromStation()) return;
    final track = YtmTrack(
      videoId: demo.manifest.videoId,
      title: demo.manifest.title,
      artist: demo.manifest.artist,
      artworkUrl: demo.manifest.coverPath,
    );

    final lyricsDoc = const LyricsParserDispatcher().parse(
      rawLyrics: demo.rawLyrics,
      query: track.toLyricsQuery(),
      source: LyricsProviderType.sample,
      formatHint: demo.manifest.format,
    );

    _endHistorySession();
    _stopEndWatch();
    final generation = ++_playbackGeneration;
    _cancelPrefetch('local demo');
    _prefetchPlaybackConfirmed = false;
    _activeCancelToken?.cancel('superseded');
    _pairingCancelToken?.cancel('superseded');
    _cancelHandoff();
    _completePairingCompleter(null);
    _mediaSwitchGeneration++;
    _videoFailedGeneration = -1;
    _activeVideoStreamInfo = null;
    _activeCancelToken = CancelToken();
    final demoLyricsLoadSeq = ++_lyricsLoadSeq;
    final demoLyricsToken = _resetLyricsCancelToken();
    _streamRecoveryAttempts = 0;
    _videoStallRecoveries = 0;
    _dropVideoPlaybackIntent();
    _videoRecovery = null;
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = sleepSerial == _sleepExpirySerial;
    _expectedDurationMs = 0;
    _confirmedDuration = const ResolvedDuration.none();
    _lastUserSeekAt = null;
    _lastUserSeekCompletedAt = null;
    _activeStreamInfo = null;
    _activeOverrideUrl = demo.manifest.audioPath;
    _activeFallbackUrl = demo.manifest.fallbackAudioPath;
    _setDiscretePositionMs(0);
    _setBufferedPositionImmediate(0);
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(
      _BackgroundVideoResumeBlockReason.trackOrModeChanged,
    );
    if (state.isUsingVideoBackend) {
      try {
        await _videoBackend.stop();
      } catch (_) {}
      _clearExternalMediaSession();
      if (!ref.mounted || generation != _playbackGeneration) return;
    } else if (state.isPlaying) {
      unawaited(_backend.pause());
    }

    final localOutcome = LyricsFetchOutcome(
      document: lyricsDoc,
      attemptedProviders: const ['LocalDemo'],
      fromCache: false,
    );
    _rawLyricsOutcome = localOutcome;
    _hasMutatedRecent = true;
    final localRecent = _prependRecentTrack(track);
    final initialOutcome = _resolveOutcomeTranslations(localOutcome);

    final previousId = state.currentTrack?.videoId;
    if (previousId != null && previousId != track.videoId) {
      _cancelTrackEndSleepTimerForMove();
    }

    _resetLikeCountState();
    _shuffleOrigins = null;
    state = state.copyWith(
      queue: [track],
      currentIndex: 0,
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      positionMs: 0,
      durationMs: lyricsDoc.totalDurationMs,
      clearErrorMessage: true,
      clearCurrentTrackLikeCount: true,
      lyricsOutcome: initialOutcome,
      isLoadingLyrics: false,
      relatedShelves: const [],
      isLoadingRelated: false,
      localRecentTracks: localRecent,
      recentTracks: _mergedRecent(localRecent),
      resumeCandidateDismissed: false,
      clearCurrentPairing: true,
      isResolvingPairing: false,
      isUsingVideoBackend: false,
      activeMediaMode: PlayerMediaMode.song,
    );
    unawaited(_saveRecentTracks());
    unawaited(
      ref
          .read(lyricsSettingsProvider.notifier)
          .loadOffsetForTrack(track.videoId),
    );
    unawaited(
      _applyLyricsEnhancement(
        generation: generation,
        loadSeq: demoLyricsLoadSeq,
        rawOutcome: localOutcome,
        cancelToken: demoLyricsToken,
      ),
    );

    await _resolveAndStartAudio(
      generation: generation,
      track: track,
      overrideStreamUrl: demo.manifest.audioPath,
      fallbackStreamUrl: demo.manifest.fallbackAudioPath,
      cancelToken: _activeCancelToken!,
      sleepSerial: sleepSerial,
    );
  }

  /// 指定されたキューを先頭または指定インデックスから再生する。
  Future<void> playQueue(List<YtmTrack> tracks, {int initialIndex = 0}) async {
    if (tracks.isEmpty) return;
    // 選んだ項目がライブ配信なら、曲のキューに触れずステーションへ渡す。
    final selectedIndex = initialIndex.clamp(0, tracks.length - 1);
    final selected = tracks[selectedIndex];
    if (selected.isPlayable && selected.isLiveStream) {
      await playTrack(selected);
      return;
    }
    // ライブ配信（ステーション）は曲のキューに入れない。
    final playable = [
      for (final t in tracks)
        if (t.isPlayable && !t.isLiveStream) t,
    ];
    if (playable.isEmpty) return;
    _unshuffledQueue = null;
    _shuffleOrigins = null;
    final safeIndex = selected.isPlayable
        ? tracks
              .take(selectedIndex)
              .where((t) => t.isPlayable && !t.isLiveStream)
              .length
        : 0;
    await _playTrack(
      playable[safeIndex],
      queue: playable,
      queueIndex: safeIndex,
    );
  }

  /// 「次に再生」として現在位置の直後に楽曲を挿入する。
  QueueAddResult enqueueNext(YtmTrack track) {
    if (!track.isPlayable || track.isLiveStream) {
      return const QueueAddResult(addedCount: 0);
    }
    if (ref.read(hideExplicitProvider) && track.isExplicit) {
      return const QueueAddResult(addedCount: 0, hiddenExplicit: true);
    }
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return const QueueAddResult(addedCount: 1, startedPlayback: true);
    }
    final nextQueue = [...state.queue];
    final insertAt = (state.currentIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insert(insertAt, track);
    _editShuffleOrigins((origins) => origins.insert(insertAt, null));
    state = state.copyWith(queue: nextQueue);
    return const QueueAddResult(addedCount: 1);
  }

  /// キュー末尾に楽曲を追加する。
  QueueAddResult addToQueue(YtmTrack track) {
    if (!track.isPlayable || track.isLiveStream) {
      return const QueueAddResult(addedCount: 0);
    }
    if (ref.read(hideExplicitProvider) && track.isExplicit) {
      return const QueueAddResult(addedCount: 0, hiddenExplicit: true);
    }
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return const QueueAddResult(addedCount: 1, startedPlayback: true);
    }
    _editShuffleOrigins((origins) => origins.add(null));
    state = state.copyWith(queue: [...state.queue, track]);
    return const QueueAddResult(addedCount: 1);
  }

  /// 「次に再生」として複数曲を、順番どおり現在位置の直後に挿入する。
  /// キューが空なら先頭から再生する。
  QueueAddResult enqueueNextAll(List<YtmTrack> tracks) {
    final hideExplicit = ref.read(hideExplicitProvider);
    final candidates = [
      for (final t in tracks)
        if (t.isPlayable && !t.isLiveStream) t,
    ];
    if (candidates.isEmpty) {
      return const QueueAddResult(addedCount: 0);
    }
    final playable = [
      for (final t in candidates)
        if (!hideExplicit || !t.isExplicit) t,
    ];
    if (playable.isEmpty) {
      return const QueueAddResult(addedCount: 0, hiddenExplicit: true);
    }
    if (state.queue.isEmpty) {
      unawaited(playQueue(playable));
      return QueueAddResult(addedCount: playable.length, startedPlayback: true);
    }
    final nextQueue = [...state.queue];
    final insertAt = (state.currentIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insertAll(insertAt, playable);
    _editShuffleOrigins(
      (origins) =>
          origins.insertAll(insertAt, List.filled(playable.length, null)),
    );
    state = state.copyWith(queue: nextQueue);
    return QueueAddResult(addedCount: playable.length);
  }

  /// キュー末尾に複数曲を順番どおり追加する。キューが空なら先頭から再生する。
  QueueAddResult addAllToQueue(List<YtmTrack> tracks) {
    final hideExplicit = ref.read(hideExplicitProvider);
    final candidates = [
      for (final t in tracks)
        if (t.isPlayable && !t.isLiveStream) t,
    ];
    if (candidates.isEmpty) {
      return const QueueAddResult(addedCount: 0);
    }
    final playable = [
      for (final t in candidates)
        if (!hideExplicit || !t.isExplicit) t,
    ];
    if (playable.isEmpty) {
      return const QueueAddResult(addedCount: 0, hiddenExplicit: true);
    }
    if (state.queue.isEmpty) {
      unawaited(playQueue(playable));
      return QueueAddResult(addedCount: playable.length, startedPlayback: true);
    }
    _editShuffleOrigins(
      (origins) => origins.addAll(List.filled(playable.length, null)),
    );
    state = state.copyWith(queue: [...state.queue, ...playable]);
    return QueueAddResult(addedCount: playable.length);
  }

  /// 現在再生中の楽曲より後のキューを削除する。
  void clearUpcomingQueue() {
    if (state.currentIndex < 0 ||
        state.currentIndex >= state.queue.length - 1) {
      return;
    }
    _editShuffleOrigins((origins) => origins.length = state.currentIndex + 1);
    state = state.copyWith(
      queue: state.queue.sublist(0, state.currentIndex + 1),
    );
  }

  /// Repeats an edit of the queue on [_shuffleOrigins]. Call it before the queue
  /// in [state] changes.
  void _editShuffleOrigins(void Function(List<int?> origins) edit) {
    final origins = _shuffleOrigins;
    if (origins == null) return;
    if (origins.length != state.queue.length) {
      _shuffleOrigins = null;
      return;
    }
    // A copy, because a song that is starting may hold the old list.
    final edited = [...origins];
    edit(edited);
    _shuffleOrigins = edited;
  }

  /// Moves a queue item from [from] to [to] (post-removal index) without
  /// interrupting playback or touching the unshuffled snapshot.
  void moveQueueItem(int from, int to) {
    final queue = state.queue;
    if (from < 0 ||
        from >= queue.length ||
        to < 0 ||
        to >= queue.length ||
        from == to) {
      return;
    }
    final nextQueue = [...queue];
    final moved = nextQueue.removeAt(from);
    nextQueue.insert(to, moved);
    _editShuffleOrigins(
      (origins) => origins.insert(to, origins.removeAt(from)),
    );

    var nextCurrentIndex = state.currentIndex;
    if (nextCurrentIndex == from) {
      nextCurrentIndex = to;
    } else if (from < nextCurrentIndex && nextCurrentIndex <= to) {
      nextCurrentIndex -= 1;
    } else if (to <= nextCurrentIndex && nextCurrentIndex < from) {
      nextCurrentIndex += 1;
    }

    state = state.copyWith(queue: nextQueue, currentIndex: nextCurrentIndex);
  }

  /// Removes a non-playing queue item at [index] when its [videoId] matches,
  /// without interrupting playback or touching the unshuffled snapshot.
  void removeFromQueue(int index, {required String videoId}) {
    final queue = state.queue;
    if (index < 0 || index >= queue.length) return;
    if (index == state.currentIndex) return;
    if (queue[index].videoId != videoId) return;

    final nextQueue = [...queue]..removeAt(index);
    _editShuffleOrigins((origins) => origins.removeAt(index));
    final nextCurrentIndex = index < state.currentIndex
        ? state.currentIndex - 1
        : state.currentIndex;
    state = state.copyWith(queue: nextQueue, currentIndex: nextCurrentIndex);
  }

  /// キュー内のインデックスを指定して再生する。
  Future<void> playQueueIndex(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    _lastPlayPressAt = monotonicNow();
    final target = state.queue[index];
    await _playTrack(
      target,
      queue: state.queue,
      queueIndex: index,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
    );
  }

  /// Pauses song playback at the current position when playing or loading.
  /// Does nothing when already paused, idle, or owned by a station.
  Future<void> pauseIfPlaying() async {
    if (_stationOwnsBackend) return;
    final acquisition = _acquisition;
    if (acquisition != null) {
      if (acquisition.autoPlay) {
        _userPlaybackActionSerial++;
        await _pauseAcquisition();
      }
      return;
    }
    if (_isDirectLoadInFlight) {
      if (!_directLoadPauseRequested && _directLoadAutoPlay) {
        _userPlaybackActionSerial++;
        await _pauseDirectLoad();
      }
      return;
    }
    if (_videoRecovery != null && state.isUsingVideoBackend) {
      if (_videoPlaybackWanted) {
        _userPlaybackActionSerial++;
        _awaitingInitialPlayback = false;
        _blockBackgroundVideoResume(
          _BackgroundVideoResumeBlockReason.userPaused,
        );
        await _pauseVideo();
        state = state.copyWith(
          status: PlayerPlaybackStatus.paused,
          isLoadingStream: false,
        );
        unawaited(_syncExternalMediaSession(force: true));
      }
      return;
    }
    if (_isStartingAfterHandoff) {
      _userPlaybackActionSerial++;
      _playbackStartWatchdog?.cancel();
      state = state.copyWith(
        status: PlayerPlaybackStatus.paused,
        isLoadingStream: false,
      );
      _awaitingInitialPlayback = false;
      _backend.cancelPendingInterruptionResume();
      _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason.userPaused);
      if (state.isUsingVideoBackend) {
        unawaited(_syncExternalMediaSession(force: true));
      }
      await _pauseActiveBackend();
      return;
    }
    if (state.isPlaying) {
      _userPlaybackActionSerial++;
      _awaitingInitialPlayback = false;
      _endStreamIncident();
      _stopEndWatch();
      _backend.cancelPendingInterruptionResume();
      _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason.userPaused);
      await _pauseActiveBackend();
    }
  }

  /// 再生・一時停止を切り替える（ストリーム期限切れ時は自動再解決）。
  Future<void> togglePlayPause() async {
    _userPlaybackActionSerial++;
    final acquisition = _acquisition;
    if (acquisition != null) {
      if (!acquisition.autoPlay) {
        _startWhenAcquired(acquisition);
        return;
      }
      // One button serves as play and pause. A press right after a play press
      // is a repeated play; any other press while loading is a pause.
      final pressedAt = _lastPlayPressAt;
      if (pressedAt != null &&
          monotonicNow() - pressedAt < _repeatedPressWindow) {
        return;
      }
      await _pauseAcquisition();
      return;
    }
    if (_isDirectLoadInFlight) {
      if (_directLoadPauseRequested || !_directLoadAutoPlay) {
        _resumeDirectLoad();
        return;
      }
      // Same repeated-press guard as the acquisition path: a press right
      // after the play press is a repeated play, not a pause.
      final pressedAt = _lastPlayPressAt;
      if (pressedAt != null &&
          monotonicNow() - pressedAt < _repeatedPressWindow) {
        return;
      }
      await _pauseDirectLoad();
      return;
    }
    if (_videoRecovery != null && state.isUsingVideoBackend) {
      if (_videoPlaybackWanted) {
        final pressedAt = _lastPlayPressAt;
        if (pressedAt != null &&
            monotonicNow() - pressedAt < _repeatedPressWindow) {
          return;
        }
        _awaitingInitialPlayback = false;
        _blockBackgroundVideoResume(
          _BackgroundVideoResumeBlockReason.userPaused,
        );
        await _pauseVideo();
        state = state.copyWith(
          status: PlayerPlaybackStatus.paused,
          isLoadingStream: false,
        );
      } else {
        // The recovery starts the video when it is ready.
        _lastPlayPressAt = monotonicNow();
        _videoPlaybackWanted = true;
        if (!_isAppForeground) _latchBackgroundVideoResume();
        state = state.copyWith(
          status: PlayerPlaybackStatus.loading,
          isLoadingStream: true,
        );
      }
      unawaited(_syncExternalMediaSession(force: true));
      return;
    }
    if (_isStartingAfterHandoff) {
      _playbackStartWatchdog?.cancel();
      // A pause before the first sound produces no state change to follow.
      state = state.copyWith(
        status: PlayerPlaybackStatus.paused,
        isLoadingStream: false,
      );
      _awaitingInitialPlayback = false;
      _backend.cancelPendingInterruptionResume();
      _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason.userPaused);
      if (state.isUsingVideoBackend) {
        unawaited(_syncExternalMediaSession(force: true));
      }
      await _pauseActiveBackend();
      return;
    }
    if (state.isPlaying) {
      _awaitingInitialPlayback = false;
      _endStreamIncident();
      _stopEndWatch();
      _backend.cancelPendingInterruptionResume();
      _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason.userPaused);
      await _pauseActiveBackend();
      return;
    }

    _lastPlayPressAt = monotonicNow();
    _endStreamIncident();
    _backend.cancelPendingInterruptionResume();

    if (state.status == PlayerPlaybackStatus.completed ||
        _completionHandledGeneration == _playbackGeneration) {
      _restartHistoryForReplay();
      await seekToMs(0, userSeek: false);
    }

    if (_casting && _tv!.takeFinishedWhileAway()) {
      // 離れている間に TV が渡した曲を使い切っていたら、続きの曲から始める。
      await skipToNext(fromCompletion: true);
      return;
    }

    // ステーションの後は再生エンジンの音源が差し替わっているため、音源を
    // 決め直して保存位置から再開する（期限切れの取り直しとは別経路）。
    if (_needsAudioReloadAfterStation && state.currentTrack != null) {
      await _reloadAfterStation();
      return;
    }
    // 再開する曲が無いままステーションの音源を鳴らさない。
    if (_stationOwnsBackend) return;

    if (_needsStreamReacquire && state.currentTrack != null) {
      await _reacquireStream(anonymousOnly: _reacquireAnonymousOnly);
      return;
    }

    final activeStreamExpired = state.isUsingVideoBackend
        ? (_activeVideoStreamInfo?.isExpired == true)
        : (_activeStreamInfo?.isExpired == true);
    if (_activeOverrideUrl == null &&
        (activeStreamExpired || state.status == PlayerPlaybackStatus.error) &&
        state.currentTrack != null) {
      if (state.isUsingVideoBackend) {
        _videoPlaybackWanted = true;
        await _recoverVideoStream();
        return;
      }
      // URL の期限切れだけなら同じ経路（Premium 含む）で取り直す。
      // 再生エラーからの回復のときだけ匿名経路に限定する。
      await _reacquireStream(
        anonymousOnly: state.status == PlayerPlaybackStatus.error,
      );
      return;
    }

    _awaitingInitialPlayback = true;
    await _playActiveBackend();
  }

  /// [userSeek] が false の内部シーク（頭出し・リピート等）では、終了見張りの
  /// シーク後猶予を適用せず、停止判定の数え直しだけを行う。
  Future<void> seekToMs(int positionMs, {bool userSeek = true}) async {
    _userPlaybackActionSerial++;
    // A seek does not change the intent to keep playing in the background.
    if (_backgroundVideoResumeEligible) {
      _backgroundVideoActionSerial = _userPlaybackActionSerial;
    }
    if (_needsAudioReloadAfterStation) {
      // 再生エンジンにはステーションの音源が入っているため触らない。
      // 位置だけ覚えて、次の再生で音源を決め直すときに使う。
      final clamped = positionMs < 0 ? 0 : positionMs;
      _stationResumePositionMs = clamped;
      _acquisition?.positionMs = clamped;
      _setDiscretePositionMs(clamped);
      _setBufferedPositionImmediate(0);
      state = state.copyWith(positionMs: clamped);
      return;
    }
    // 頭出し（1 曲リピート・終了後の再生し直し）では、終了の処理をやり直せる
    // ようにする。
    _completionHandledGeneration = -1;
    _endWatchStallTicks = 0;
    _endWatchLastPositionMs = -1;
    _videoStall.reset();
    _lastUserSeekAt = userSeek ? clock() : null;
    _lastUserSeekCompletedAt = null;
    // 曲の長さは実際の音声より少し長いことがあり、その外へ飛ぶと iOS は
    // 終了の合図を出さないため、終わりの 0.5 秒手前までにする。
    final maxMs = state.durationMs > 1500
        ? state.durationMs - 500
        : state.durationMs;
    final clamped = state.durationMs > 0
        ? positionMs.clamp(0, maxMs)
        : (positionMs < 0 ? 0 : positionMs);
    _setDiscretePositionMs(clamped);
    state = state.copyWith(positionMs: clamped);
    if (_acquisition != null || _needsStreamReacquire) {
      // No usable source is loaded. The acquisition starts from here instead.
      // Stop accepting eager position updates (#263 follow-up) so they
      // do not fight the seek target until the load settles and the
      // seek is applied.
      _eagerPlayingSurfacedGeneration = -1;
      if (_acquisition != null) _acquisition!.seekedDuringAttempt = true;
      _acquisition?.positionMs = clamped;
      _unloadedPositionMs = clamped;
      _setBufferedPositionImmediate(0);
      return;
    }
    // シークを跨いだ区間を 1 区間として報告しないよう、ここで区切る。
    final wasListening = _historySegmentStartMs != null;
    _flushHistorySegment();
    DeviceLog.write(
      'player',
      'seek target=$positionMs clamped=$clamped dur=${state.durationMs} '
          'confirmedMs=${_confirmedDuration.durationMs} '
          'source=${_confirmedDuration.source.name} '
          'offline=$_isPlayingOfflineTrack userSeek=$userSeek',
    );
    final seekStartedAt = _lastUserSeekAt;
    final seekPerfStart = monotonicNow();
    await _seekActiveBackend(clamped);
    final seekElapsedMs = max(
      0,
      (monotonicNow() - seekPerfStart).inMilliseconds,
    );
    DeviceLog.write(
      'perf',
      'seek kind=${state.isUsingVideoBackend ? 'video' : 'audio'} '
          'offline=$_isPlayingOfflineTrack elapsedMs=$seekElapsedMs',
    );
    if (userSeek && _lastUserSeekAt == seekStartedAt) {
      _lastUserSeekCompletedAt = clock();
    }
    if (ref.mounted && state.isUsingVideoBackend) {
      unawaited(
        _syncExternalMediaSession(force: true, positionMsOverride: clamped),
      );
    }
    if (wasListening && state.isPlaying && _historySession != null) {
      _historySegmentStartMs = _currentHistoryPositionMs(clamped);
    }
  }

  Future<void> setVolume(double volume, {bool persist = true}) async {
    final clamped = volume.clamp(0.0, 1.0);
    _hasMutatedVolume = true;
    if (clamped > 0.01) {
      _lastNonZeroVolume = clamped;
    }
    state = state.copyWith(volume: clamped);
    await _backend.setVolume(clamped);
    await _videoBackend.setVolume(_effectiveVideoVolume);
    if (persist) {
      unawaited(_saveVolume(clamped));
    }
  }

  Future<void> toggleMute() async {
    if (state.volume > 0.001) {
      _lastNonZeroVolume = state.volume;
      await setVolume(0.0);
    } else {
      final restore = _lastNonZeroVolume > 0.01 ? _lastNonZeroVolume : 0.85;
      await setVolume(restore);
    }
  }

  Future<void> skipToNext({bool fromCompletion = false}) async {
    if (state.queue.isEmpty) return;
    final sleepSerial = _sleepExpirySerial;

    if (fromCompletion && state.repeatMode == PlayerRepeatMode.one) {
      // seekToMs が終了処理済み世代を戻すため、直後に届く完了イベント／
      // completed 状態の再発行で二重に再開しないよう、再生開始確認中にする
      // （playing 状態で解除される）。
      _awaitingInitialPlayback = true;
      _restartHistoryForReplay();
      await seekToMs(0, userSeek: false);
      if (!ref.mounted) return;
      if (sleepSerial != _sleepExpirySerial) {
        _awaitingInitialPlayback = false;
        return;
      }
      await _playActiveBackend();
      if (ref.mounted && state.status == PlayerPlaybackStatus.playing) {
        _startEndWatch();
      }
      return;
    }

    // キューの最後: 自動再生がオンなら関連曲へ続ける（取得中なら待つ）。
    if (state.currentIndex >= state.queue.length - 1 && _autoplayEligible()) {
      final generation = _playbackGeneration;
      final userActionMark = _userPlaybackActionSerial;
      if (state.autoplayTracks.isEmpty) {
        _syncAutoplay(force: true);
        await _autoplayInFlight;
      }
      if (!ref.mounted || generation != _playbackGeneration) return;
      // The sleep timer ran out while waiting: stay here, paused.
      if (sleepSerial != _sleepExpirySerial) {
        _awaitingInitialPlayback = false;
        return;
      }
      // 待つ間に同じ曲を最初から再生し直していたら移らない。プレイヤーの
      // 状態は終了後も曲の長さの通知などで変わるため、利用者の操作で見る。
      if (fromCompletion && userActionMark != _userPlaybackActionSerial) {
        return;
      }
      if (state.autoplayTracks.isNotEmpty && _autoplayEligible()) {
        await _playAutoplayIndex(0, automatic: fromCompletion);
        return;
      }
    }

    final nextIndex = _resolveNextIndex(fromCompletion: fromCompletion);
    if (nextIndex == null) {
      _awaitingInitialPlayback = false;
      await _pauseActiveBackend();
      if (ref.mounted &&
          ref.read(hideExplicitProvider) &&
          state.queue.any((t) => t.isExplicit)) {
        state = state.copyWith(
          status: PlayerPlaybackStatus.paused,
          errorMessage: const AppMessage(AppMessageKind.explicitSkipped),
        );
      }
      return;
    }

    await _playTrack(
      state.queue[nextIndex],
      queue: state.queue,
      queueIndex: nextIndex,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
      automatic: fromCompletion,
    );
  }

  /// 手動の「次へ」で別の曲に切り替わるか（UI のスワイプ演出判定用・副作用なし）。
  ///
  /// 手動送りは末尾で先頭へ折り返すため、2 曲以上あれば必ず別の曲になる。
  /// 1 曲だけでも、自動再生の曲があればそこへ進む。
  bool get canSkipToNextTrack =>
      state.queue.length > 1 ||
      ((state.autoplayTracks.isNotEmpty || _autoplayInFlight != null) &&
          _autoplayEligible());

  /// 自動再生の [index] 番目までをキューの末尾へ移し、その曲を再生する。
  Future<void> playAutoplayIndex(int index) async {
    if (index < 0 || index >= state.autoplayTracks.length) return;
    _lastPlayPressAt = monotonicNow();
    await _playAutoplayIndex(index, automatic: false);
  }

  Future<void> _playAutoplayIndex(int index, {required bool automatic}) async {
    final auto = state.autoplayTracks;
    if (index < 0 || index >= auto.length) return;
    final promoteTracks = auto.sublist(0, index + 1);
    await _playTrack(
      promoteTracks.last,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
      autoplayPromoteTracks: promoteTracks,
      automatic: automatic,
    );
  }

  bool _autoplayEligible() =>
      ref.read(autoplayProvider) &&
      state.repeatMode == PlayerRepeatMode.off &&
      !state.shuffle &&
      state.queue.isNotEmpty;

  void _scheduleAutoplaySync() {
    scheduleMicrotask(() {
      if (ref.mounted) _syncAutoplay();
    });
  }

  void _clearAutoplay() {
    _autoplayGeneration++;
    _autoplayToken?.cancel('autoplay reset');
    _autoplayToken = null;
    _autoplayInFlight = null;
    _autoplaySeedId = null;
    if (state.autoplayTracks.isNotEmpty) {
      state = state.copyWith(autoplayTracks: const []);
    }
  }

  /// 自動再生の曲を見直す: 条件を満たさなければ捨て、種（キュー末尾）が
  /// 変わったら取り直し、残りが少なければ取得する。
  void _syncAutoplay({bool force = false}) {
    if (!_autoplayEligible()) {
      if (_autoplaySeedId != null ||
          state.autoplayTracks.isNotEmpty ||
          _autoplayInFlight != null) {
        _clearAutoplay();
      }
      return;
    }
    final seed = state.queue.last.videoId;
    if (_autoplaySeedId != null && _autoplaySeedId != seed) {
      _clearAutoplay();
    }
    final remaining = state.queue.length - 1 - state.currentIndex;
    if (remaining > _autoplayPrefetchRemaining) return;
    if (_autoplayInFlight != null) return;
    // 曲を選んだ直後は watch-next でキューが作り直されるので、それを待つ。
    if (!force && state.isLoadingRelated) return;
    if (!force && _autoplayFailedSeed == seed) return;
    if (state.autoplayTracks.length > _autoplayPrefetchRemaining) return;
    _autoplaySeedId = seed;
    _autoplayInFlight = _fetchAutoplay(seed);
  }

  Future<void> _fetchAutoplay(String seed) async {
    final generation = _autoplayGeneration;
    final token = CancelToken();
    _autoplayToken = token;
    try {
      // 保存値がオフなのに起動直後の初期値（オン）で送らないよう待つ。
      final enabled = await ref
          .read(autoplayProvider.notifier)
          .isEnabledAfterLoad();
      if (!ref.mounted || generation != _autoplayGeneration || !enabled) {
        return;
      }
      final result = await _api.fetchWatchNext(
        seed,
        playlistId: 'RDAMVM$seed',
        cancelToken: token,
      );
      if (!ref.mounted || generation != _autoplayGeneration) return;
      final exclude = {
        seed,
        ?state.currentTrack?.videoId,
        for (final t in state.queue) t.videoId,
        for (final t in state.autoplayTracks) t.videoId,
      };
      final hideExplicit = ref.read(hideExplicitProvider);
      final added = [
        for (final t in result.queue)
          if (t.isPlayable &&
              (!hideExplicit || !t.isExplicit) &&
              exclude.add(t.videoId))
            t,
      ];
      state = state.copyWith(
        autoplayTracks: [
          ...state.autoplayTracks,
          ...added,
        ].take(_maxAutoplayTracks).toList(growable: false),
      );
      // 新しい曲が無ければ、同じ種での取り直しを控える。
      _autoplayFailedSeed = added.isEmpty && state.autoplayTracks.isEmpty
          ? seed
          : null;
      DeviceLog.write('autoplay', 'fetched count=${added.length}');
    } catch (e) {
      if (generation != _autoplayGeneration ||
          (e is DioException && CancelToken.isCancel(e))) {
        return;
      }
      _autoplayFailedSeed = seed;
      final kind = e is DioException ? e.type.name : e.runtimeType.toString();
      DeviceLog.write('autoplay', 'fetch failed kind=$kind');
    } finally {
      if (generation == _autoplayGeneration) {
        _autoplayInFlight = null;
        if (identical(_autoplayToken, token)) _autoplayToken = null;
      }
    }
  }

  /// 手動の「前へ」が別の曲への切り替えになるか（頭出しになる場合は false）。
  bool get willSkipToPreviousTrack {
    if (state.queue.isEmpty) return false;
    if (_currentPositionForSkipMs() > 3000) return false;
    return _previousIndex() != state.currentIndex;
  }

  int _currentPositionForSkipMs() => currentPlaybackPositionMs > 0
      ? currentPlaybackPositionMs
      : _lastKnownPositionMs;

  int _previousIndex() {
    final prevIndex = state.currentIndex - 1;
    if (prevIndex >= 0) return prevIndex;
    return state.repeatMode == PlayerRepeatMode.all
        ? state.queue.length - 1
        : 0;
  }

  Future<void> skipToPrevious() async {
    if (state.queue.isEmpty) return;

    final currentPos = _currentPositionForSkipMs();
    if (currentPos > 3000) {
      await seekToMs(0, userSeek: false);
      return;
    }

    final prevIndex = _previousIndex();
    if (prevIndex == state.currentIndex && currentPos > 0) {
      await seekToMs(0, userSeek: false);
      return;
    }

    await _playTrack(
      state.queue[prevIndex],
      queue: state.queue,
      queueIndex: prevIndex,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
    );
  }

  void toggleShuffle() {
    final nextShuffle = !state.shuffle;
    final queue = state.queue;
    if (queue.length <= 1) {
      if (!nextShuffle) _unshuffledQueue = null;
      _shuffleOrigins = null;
      state = state.copyWith(shuffle: nextShuffle);
      return;
    }

    final currentIdx = state.currentIndex.clamp(0, queue.length - 1);

    if (nextShuffle) {
      _unshuffledQueue = List<YtmTrack>.from(queue);
      final order = <int>[
        currentIdx,
        ...[
          for (var i = 0; i < queue.length; i++)
            if (i != currentIdx) i,
        ]..shuffle(_random),
      ];
      _shuffleOrigins = [...order];
      state = state.copyWith(
        queue: [for (final i in order) queue[i]],
        currentIndex: 0,
        shuffle: true,
      );
    } else {
      final original = _unshuffledQueue;
      final origins = _shuffleOrigins;
      _unshuffledQueue = null;
      _shuffleOrigins = null;
      if (original != null && original.isNotEmpty) {
        final order = _unshuffledOrder(queue, original, origins);
        state = state.copyWith(
          queue: [for (final i in order) queue[i]],
          currentIndex: order.indexOf(currentIdx),
          shuffle: false,
        );
      } else {
        state = state.copyWith(shuffle: false);
      }
    }
  }

  /// Positions in the shuffled [queue], put back in the order of [original].
  ///
  /// An item goes back to its own place in [origins]. Items without a usable
  /// one (added while shuffled, or [origins] does not fit) take a free place of
  /// the same song, or go to the end.
  List<int> _unshuffledOrder(
    List<YtmTrack> queue,
    List<YtmTrack> original,
    List<int?>? origins,
  ) {
    final places = List<int?>.filled(original.length, null);
    final unplaced = <int>[];
    for (var i = 0; i < queue.length; i++) {
      final origin = origins?.length == queue.length ? origins![i] : null;
      if (origin != null &&
          origin >= 0 &&
          origin < original.length &&
          places[origin] == null &&
          original[origin].videoId == queue[i].videoId) {
        places[origin] = i;
      } else {
        unplaced.add(i);
      }
    }
    final freePlaces = <String, List<int>>{};
    for (var place = original.length - 1; place >= 0; place--) {
      if (places[place] != null) continue;
      freePlaces.putIfAbsent(original[place].videoId, () => []).add(place);
    }
    final rest = <int>[];
    for (final i in unplaced) {
      final free = freePlaces[queue[i].videoId];
      if (free == null || free.isEmpty) {
        rest.add(i);
      } else {
        places[free.removeLast()] = i;
      }
    }
    return [...places.nonNulls, ...rest];
  }

  void cycleRepeatMode() {
    state = state.copyWith(repeatMode: state.repeatMode.next());
  }

  /// スリープタイマーを時間指定で設定する（再選択で上書き）。
  /// 発火時は曲・ステーションのどちらでも止め、キューや再生位置は保持する。
  /// 曲送りやステーションへの移動では消えない（#308）。
  void setSleepTimer(Duration duration) {
    _sleepTimer?.cancel();
    final endsAt = clock().add(duration);
    state = state.copyWith(
      sleepTimerEndsAt: endsAt,
      sleepTimerAtTrackEnd: false,
    );
    _sleepTimer = Timer(duration, () {
      if (!ref.mounted) return;
      _sleepExpirySerial++;
      clearSleepTimer();
      // Also when the song owns the engine: a station may be about to take it.
      unawaited(ref.read(playbackOwnerProvider.notifier).pauseStation());
      _backend.cancelPendingInterruptionResume();
      _blockBackgroundVideoResume(
        _BackgroundVideoResumeBlockReason.sleepTimerPaused,
      );
      // The station stops the shared engine by itself.
      if (_stationOwnsBackend) return;
      _awaitingInitialPlayback = false;
      unawaited(_pauseActiveBackend());
      state = state.copyWith(
        status: PlayerPlaybackStatus.paused,
        // A video being recovered stays paused, so nothing is waited for.
        isLoadingStream: state.isUsingVideoBackend ? false : null,
      );
    });
  }

  /// スリープタイマーを「この曲の終了時」に設定する。
  void setSleepTimerAtTrackEnd() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(
      clearSleepTimerEndsAt: true,
      sleepTimerAtTrackEnd: true,
    );
  }

  /// Time left on the timed sleep timer, or null when none is set.
  Duration? get sleepTimerRemaining {
    final left = state.sleepTimerEndsAt?.difference(clock());
    return left == null || !left.isNegative ? left : Duration.zero;
  }

  /// The user moved to another song or station, so the end of the song that
  /// "at end of this track" waited for never comes. Tells them (#308).
  void _cancelTrackEndSleepTimerForMove() {
    if (!state.sleepTimerAtTrackEnd) return;
    clearSleepTimer();
    state = state.copyWith(
      sleepTimerCancelNotice: state.sleepTimerCancelNotice + 1,
    );
  }

  void clearSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (state.hasSleepTimer) {
      state = state.copyWith(
        clearSleepTimerEndsAt: true,
        sleepTimerAtTrackEnd: false,
      );
    }
  }

  /// 次に再生する内容と現在再生中のすべてをクリアする（キューを閉じる）。
  Future<void> clearQueueAndStop() async {
    _cancelStartupLogFallback();
    // A timed timer still has a station to stop.
    if (!_stationOwnsBackend || state.sleepTimerAtTrackEnd) clearSleepTimer();
    _stopEndWatch();
    _dropVideoPlaybackIntent();
    _endHistorySession();
    _playbackGeneration++;
    _mediaSwitchGeneration++;
    _videoFailedGeneration = -1;
    _activeVideoStreamInfo = null;
    _cancelAcquisition();
    _cancelPrefetch('queue cleared');
    _prefetchPlaybackConfirmed = false;
    _videoRecovery = null;
    _audioTrack = null;
    _activeCancelToken?.cancel('queue cleared');
    _lyricsCancelToken?.cancel('queue cleared');
    _pairingCancelToken?.cancel('queue cleared');
    _cancelHandoff();
    _completePairingCompleter(null);
    _lyricsLoadSeq++;
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = false;
    _confirmedDuration = const ResolvedDuration.none();
    _expectedDurationMs = 0;
    _lastUserSeekAt = null;
    _lastUserSeekCompletedAt = null;
    _unshuffledQueue = null;
    _shuffleOrigins = null;
    _autoplayGeneration++;
    _autoplayToken?.cancel('queue cleared');
    _resetLikeCountState();
    state = state.copyWith(
      queue: const [],
      currentIndex: -1,
      autoplayTracks: const [],
      relatedShelves: const [],
      isLoadingRelated: false,
      status: PlayerPlaybackStatus.idle,
      isLoadingStream: false,
      positionMs: 0,
      durationMs: 0,
      clearLyricsOutcome: true,
      isLoadingLyrics: false,
      clearErrorMessage: true,
      clearCurrentPairing: true,
      isResolvingPairing: false,
      isUsingVideoBackend: false,
      activeMediaMode: PlayerMediaMode.song,
      clearCurrentTrackLikeCount: true,
      // 履歴は残すが、閉じた直後に再開候補としてミニプレイヤーを
      // 復活させない。次に曲を再生したら通常の候補表示に戻る。
      resumeCandidateDismissed: true,
    );
    _setDiscretePositionMs(0);
    _setBufferedPositionImmediate(0);
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(
      _BackgroundVideoResumeBlockReason.trackOrModeChanged,
    );
    try {
      await _videoBackend.stop();
    } catch (_) {}
    _clearExternalMediaSession();
    try {
      await _backend.stop();
    } catch (_) {}
    _suppressBackendEvents = false;
  }

  Future<void> toggleLike(YtmTrack track) async {
    if (isWebRuntime || track.videoId.isEmpty) return;
    final canonical = state.canonicalCurrentTrack;
    final current = state.currentTrack;
    final isCurrentMatch =
        current != null &&
        (track.videoId == current.videoId ||
            (canonical != null && track.videoId == canonical.videoId));
    final targetId = (isCurrentMatch && canonical != null)
        ? canonical.videoId
        : track.videoId;
    _hasMutatedLikes = true;
    final nextLikes = Set<String>.from(state.likedVideoIds);
    final wasLiked =
        nextLikes.contains(targetId) ||
        (isCurrentMatch && nextLikes.contains(current.videoId));
    final nowLiked = !wasLiked;
    if (nowLiked) {
      nextLikes.add(targetId);
    } else {
      nextLikes.remove(targetId);
      if (isCurrentMatch) {
        nextLikes.remove(current.videoId);
      }
    }
    int? nextLikeCount;
    if (state.currentTrack?.videoId == track.videoId) {
      final delta = nowLiked ? 1 : -1;
      _currentLikeDelta += delta;
      final currentCount = state.currentTrackLikeCount;
      if (currentCount != null) {
        nextLikeCount = max(0, currentCount + delta);
      }
    }
    state = state.copyWith(
      likedVideoIds: nextLikes,
      currentTrackLikeCount: nextLikeCount,
    );
    await _saveLikes();

    if (ref.mounted && ref.read(authControllerProvider).isSignedIn) {
      unawaited(
        _api.setTrackLikeStatus(targetId, liked: nowLiked).catchError((_) {}),
      );
    }
  }

  /// アカウント側の「高く評価した音楽」に含まれる曲をローカルのいいね集合へ取り込む。
  ///
  /// YouTube Music 側で付けたいいねはローカル記録に無いため、LM 一覧の取得時に
  /// 和集合でマージする。リモートで外された曲を消すことはしない（取り込み専用）。
  void mergeRemoteLikedVideoIds(Iterable<String> videoIds) {
    if (isWebRuntime) return;
    final nextLikes = Set<String>.from(state.likedVideoIds);
    final sizeBefore = nextLikes.length;
    nextLikes.addAll(videoIds.where((id) => id.isNotEmpty));
    if (nextLikes.length == sizeBefore) return;
    _hasMutatedLikes = true;
    state = state.copyWith(likedVideoIds: nextLikes);
    unawaited(_saveLikes());
  }

  Future<void> addSearchQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _hasMutatedSearchHistory = true;
    final next = [
      trimmed,
      for (final existing in state.searchHistory)
        if (existing != trimmed) existing,
    ].take(_maxSearchHistory).toList(growable: false);
    state = state.copyWith(searchHistory: next);
    await _saveSearchHistory();
  }

  Future<void> removeSearchQuery(String query) async {
    _hasMutatedSearchHistory = true;
    final next = [
      for (final item in state.searchHistory)
        if (item != query) item,
    ];
    state = state.copyWith(searchHistory: next);
    await _saveSearchHistory();
  }

  Future<void> clearSearchHistory() async {
    _hasMutatedSearchHistory = true;
    state = state.copyWith(searchHistory: const []);
    await _saveSearchHistory();
  }

  /// 現在の楽曲の歌詞を指定プロバイダ（`null` なら優先順による自動取得）で再取得する。
  ///
  /// 特定プロバイダ指定時に歌詞が見つからなかった場合は、表示中の既存歌詞を
  /// 維持したまま `false` を返す。
  Future<bool> selectLyricsProvider(LyricsProviderType? providerType) async {
    final track = state.canonicalCurrentTrack;
    if (track == null || !track.isPlayable) return false;
    _lyricsTargetVideoId = track.videoId;
    final token = _resetLyricsCancelToken();
    final generation = _playbackGeneration;
    final loadSeq = ++_lyricsLoadSeq;
    final previousRaw = _rawLyricsOutcome;
    state = state.copyWith(isLoadingLyrics: true);

    try {
      final outcome = await _lyricsRepository.getLyrics(
        track.toLyricsQuery(),
        forceRefresh: true,
        preferredProvider: providerType,
        cancelToken: token,
      );
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return false;
      }

      final hasLyrics =
          outcome.document.syncLevel != LyricsSyncLevel.none &&
          outcome.document.lines.isNotEmpty;
      if (providerType != null && !hasLyrics && previousRaw != null) {
        state = state.copyWith(isLoadingLyrics: false);
        return false;
      }

      _rawLyricsOutcome = outcome;
      state = state.copyWith(
        lyricsOutcome: _resolveOutcomeTranslations(outcome),
        isLoadingLyrics: false,
      );
      unawaited(
        _applyLyricsEnhancement(
          generation: generation,
          loadSeq: loadSeq,
          rawOutcome: outcome,
          cancelToken: token,
        ),
      );
      return hasLyrics;
    } catch (_) {
      if (ref.mounted &&
          generation == _playbackGeneration &&
          loadSeq == _lyricsLoadSeq) {
        state = state.copyWith(isLoadingLyrics: false);
      }
      return false;
    }
  }

  Future<void> retryCurrentLyrics() async {
    final track = state.canonicalCurrentTrack;
    if (track == null || !track.isPlayable) return;
    _lyricsTargetVideoId = track.videoId;
    final token = _resetLyricsCancelToken();
    final generation = _playbackGeneration;
    final loadSeq = ++_lyricsLoadSeq;
    _rawLyricsOutcome = null;
    state = state.copyWith(isLoadingLyrics: true);

    try {
      final outcome = await _lyricsRepository.getLyrics(
        track.toLyricsQuery(),
        forceRefresh: true,
        cancelToken: token,
      );
      if (ref.mounted &&
          generation == _playbackGeneration &&
          loadSeq == _lyricsLoadSeq) {
        _rawLyricsOutcome = outcome;
        state = state.copyWith(
          lyricsOutcome: _resolveOutcomeTranslations(outcome),
          isLoadingLyrics: false,
        );
        unawaited(
          _applyLyricsEnhancement(
            generation: generation,
            loadSeq: loadSeq,
            rawOutcome: outcome,
            cancelToken: token,
          ),
        );
      }
    } catch (_) {
      if (ref.mounted &&
          generation == _playbackGeneration &&
          loadSeq == _lyricsLoadSeq) {
        state = state.copyWith(isLoadingLyrics: false);
      }
    }
  }

  LyricsFetchOutcome _emptyLyricsOutcome(LyricsQuery query) {
    return LyricsFetchOutcome(
      document: LyricsDocument(
        videoId: query.videoId,
        title: query.title,
        artist: query.artist,
        album: query.album,
        syncLevel: LyricsSyncLevel.none,
        lines: const [],
        source: LyricsProviderType.ytmOfficial,
      ),
      attemptedProviders: const [],
    );
  }

  /// Hides the downvoted Unison submission and switches immediately to the
  /// next non-hidden Unison variant, or falls back to automatic selection.
  Future<LyricsHideSwitchResult> switchAfterUnisonDownvote({
    required YtmTrack track,
    required int lyricsId,
    String? submitterDisplayName,
  }) async {
    final entry = await ref
        .read(hiddenLyricsProvider.notifier)
        .hideUnisonSubmission(
          track: track,
          lyricsId: lyricsId,
          submitterDisplayName: submitterDisplayName,
        );
    final query = track.toLyricsQuery();
    await _lyricsRepository.invalidateCacheForKey(query.storageKey);

    if (!ref.mounted) {
      return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
    }
    final activeTrack = state.currentTrack;
    if (activeTrack == null ||
        activeTrack.videoId.trim() != track.videoId.trim()) {
      return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
    }

    final generation = _playbackGeneration;
    final loadSeq = ++_lyricsLoadSeq;
    final token = _resetLyricsCancelToken();
    state = state.copyWith(isLoadingLyrics: true);

    try {
      final variantOutcome = await _lyricsRepository.fetchNextUnisonVariant(
        query,
        cancelToken: token,
      );
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
      }

      if (variantOutcome != null &&
          variantOutcome.document.syncLevel != LyricsSyncLevel.none &&
          variantOutcome.document.lines.isNotEmpty) {
        _rawLyricsOutcome = variantOutcome;
        state = state.copyWith(
          lyricsOutcome: _resolveOutcomeTranslations(variantOutcome),
          isLoadingLyrics: false,
        );
        unawaited(
          _applyLyricsEnhancement(
            generation: generation,
            loadSeq: loadSeq,
            rawOutcome: variantOutcome,
            cancelToken: token,
          ),
        );
        return LyricsHideSwitchResult(
          hiddenEntry: entry,
          switchedToUnisonVariant: true,
          hasLyrics: true,
        );
      }

      final fallbackOutcome = await _lyricsRepository.getLyrics(
        query,
        forceRefresh: true,
        cancelToken: token,
      );
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
      }
      _rawLyricsOutcome = fallbackOutcome;
      final hasLyrics =
          fallbackOutcome.document.syncLevel != LyricsSyncLevel.none &&
          fallbackOutcome.document.lines.isNotEmpty;
      state = state.copyWith(
        lyricsOutcome: _resolveOutcomeTranslations(fallbackOutcome),
        isLoadingLyrics: false,
      );
      unawaited(
        _applyLyricsEnhancement(
          generation: generation,
          loadSeq: loadSeq,
          rawOutcome: fallbackOutcome,
          cancelToken: token,
        ),
      );
      return LyricsHideSwitchResult(
        hiddenEntry: entry,
        switchedToUnisonVariant: false,
        hasLyrics: hasLyrics,
      );
    } catch (_) {
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
      }
      final noLyrics = _emptyLyricsOutcome(query);
      _rawLyricsOutcome = noLyrics;
      state = state.copyWith(lyricsOutcome: noLyrics, isLoadingLyrics: false);
      return LyricsHideSwitchResult(hiddenEntry: entry, hasLyrics: false);
    }
  }

  /// Hides the currently displayed non-Unison lyrics document locally and
  /// switches to the next available provider (or no-lyrics state).
  Future<LyricsHideSwitchResult> hideCurrentNonUnisonLyrics() async {
    final track = state.currentTrack;
    final rawDoc = _rawLyricsOutcome?.document ?? state.lyricsOutcome?.document;
    if (track == null ||
        !track.isPlayable ||
        rawDoc == null ||
        rawDoc.source == LyricsProviderType.unison ||
        rawDoc.source == LyricsProviderType.sample ||
        rawDoc.syncLevel == LyricsSyncLevel.none ||
        rawDoc.lines.isEmpty) {
      return const LyricsHideSwitchResult(stale: true);
    }

    final generation = _playbackGeneration;
    final entry = await ref
        .read(hiddenLyricsProvider.notifier)
        .hideProviderDocument(track: track, document: rawDoc);
    if (entry == null) {
      return const LyricsHideSwitchResult(stale: true);
    }

    final query = track.toLyricsQuery();
    await _lyricsRepository.invalidateCacheForKey(query.storageKey);

    if (!ref.mounted ||
        generation != _playbackGeneration ||
        state.currentTrack?.videoId.trim() != track.videoId.trim()) {
      return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
    }

    final loadSeq = ++_lyricsLoadSeq;
    final token = _resetLyricsCancelToken();
    state = state.copyWith(isLoadingLyrics: true);

    try {
      final outcome = await _lyricsRepository.getLyrics(
        query,
        forceRefresh: true,
        cancelToken: token,
      );
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
      }
      _rawLyricsOutcome = outcome;
      final hasLyrics =
          outcome.document.syncLevel != LyricsSyncLevel.none &&
          outcome.document.lines.isNotEmpty;
      state = state.copyWith(
        lyricsOutcome: _resolveOutcomeTranslations(outcome),
        isLoadingLyrics: false,
      );
      unawaited(
        _applyLyricsEnhancement(
          generation: generation,
          loadSeq: loadSeq,
          rawOutcome: outcome,
          cancelToken: token,
        ),
      );
      return LyricsHideSwitchResult(hiddenEntry: entry, hasLyrics: hasLyrics);
    } catch (_) {
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return LyricsHideSwitchResult(hiddenEntry: entry, stale: true);
      }
      final noLyrics = _emptyLyricsOutcome(query);
      _rawLyricsOutcome = noLyrics;
      state = state.copyWith(lyricsOutcome: noLyrics, isLoadingLyrics: false);
      return LyricsHideSwitchResult(hiddenEntry: entry, hasLyrics: false);
    }
  }

  /// Removes [entry] from the hidden store and reloads lyrics if it belongs
  /// to the currently playing track.
  ///
  /// When [cancelUnisonVote] is true for a Unison entry, attempts to remove the
  /// server downvote as well; a network error during vote cancellation never
  /// rolls back or blocks the local unhide.
  Future<bool> unhideAndRestoreLyrics(
    HiddenLyricsEntry entry, {
    bool cancelUnisonVote = false,
  }) async {
    final removed = await ref.read(hiddenLyricsProvider.notifier).unhide(entry);
    await _lyricsRepository.invalidateCacheForKey(entry.videoId);

    if (cancelUnisonVote &&
        entry.kind == HiddenLyricsKind.unisonSubmission &&
        entry.unisonLyricsId != null) {
      try {
        await ref
            .read(unisonCommunityProvider.notifier)
            .cancelDownvoteIfActive(lyricsId: entry.unisonLyricsId!);
      } catch (_) {}
    }

    if (!ref.mounted) return removed;
    final currentTrack = state.currentTrack;
    if (removed && currentTrack != null && currentTrack.isPlayable) {
      final currentKey = hiddenLyricsTrackKey(
        currentTrack.videoId,
        artist: currentTrack.artist,
        title: currentTrack.title,
      );
      if (currentKey == entry.videoId) {
        await _lyricsRepository.invalidateCacheForKey(
          currentTrack.toLyricsQuery().storageKey,
        );
        if (!ref.mounted) return removed;
        final generation = _playbackGeneration;
        final loadSeq = ++_lyricsLoadSeq;
        final token = _resetLyricsCancelToken();
        state = state.copyWith(isLoadingLyrics: true);
        await _loadLyricsForTrack(
          generation: generation,
          loadSeq: loadSeq,
          track: currentTrack,
          cancelToken: token,
          forceRefresh: true,
        );
      }
    }
    return removed;
  }

  /// Clears all hidden lyrics entries, invalidates affected caches, and
  /// reloads lyrics if the current track was affected.
  Future<void> clearAllHiddenLyrics() async {
    final affectedKeys = await ref
        .read(hiddenLyricsProvider.notifier)
        .clearAll();
    for (final key in affectedKeys) {
      await _lyricsRepository.invalidateCacheForKey(key);
    }
    if (!ref.mounted) return;
    final currentTrack = state.currentTrack;
    if (currentTrack == null || !currentTrack.isPlayable) return;
    final currentKey = hiddenLyricsTrackKey(
      currentTrack.videoId,
      artist: currentTrack.artist,
      title: currentTrack.title,
    );
    if (affectedKeys.contains(currentKey)) {
      await _lyricsRepository.invalidateCacheForKey(
        currentTrack.toLyricsQuery().storageKey,
      );
      if (!ref.mounted) return;
      final generation = _playbackGeneration;
      final loadSeq = ++_lyricsLoadSeq;
      final token = _resetLyricsCancelToken();
      state = state.copyWith(isLoadingLyrics: true);
      await _loadLyricsForTrack(
        generation: generation,
        loadSeq: loadSeq,
        track: currentTrack,
        cancelToken: token,
        forceRefresh: true,
      );
    }
  }

  /// 現在の歌詞に対して設定中の翻訳・ローマ字設定を再適用する。
  Future<void> refreshCurrentLyricsEnhancement() async {
    final raw = _rawLyricsOutcome ?? state.lyricsOutcome;
    if (raw == null) return;
    final token = _lyricsCancelToken ?? _activeCancelToken ?? CancelToken();
    await _applyLyricsEnhancement(
      generation: _playbackGeneration,
      loadSeq: _lyricsLoadSeq,
      rawOutcome: raw,
      cancelToken: token,
    );
  }

  /// 確定尺を期待値・表示尺・キュー内の同一曲の全項目・シャッフル副本・
  /// 端末内最近再生へ反映し、バックエンドへ渡す曲を返す。
  YtmTrack _applyConfirmedDuration(
    YtmTrack track,
    ResolvedDuration resolved, {
    bool keepDisplayWhenNone = false,
  }) {
    _confirmedDuration = resolved;
    _expectedDurationMs = resolved.durationMs;
    _logResolvedDuration(resolved);
    List<YtmTrack> fixAll(List<YtmTrack> tracks) => [
      for (final item in tracks)
        item.videoId == track.videoId
            ? applyResolvedDuration(item, resolved)
            : item,
    ];
    final nextQueue = fixAll(state.queue);
    final unshuffled = _unshuffledQueue;
    if (unshuffled != null) {
      _unshuffledQueue = fixAll(unshuffled);
    }
    final nextLocal = fixAll(state.localRecentTracks);
    final localChanged = !trackListsEqual(nextLocal, state.localRecentTracks);
    final prevDurationMs = state.durationMs;
    final nextDurationMs = resolved.hasDuration
        ? resolved.durationMs
        : (keepDisplayWhenNone ? state.durationMs : 0);
    state = state.copyWith(
      queue: nextQueue,
      localRecentTracks: nextLocal,
      recentTracks: _mergedRecent(nextLocal),
      durationMs: nextDurationMs,
    );
    if (nextDurationMs > 0 &&
        nextDurationMs != prevDurationMs &&
        !_isSuppressingBackendEvents) {
      _syncBufferedPositionFromActiveBackend();
    }
    if (localChanged) {
      unawaited(_saveRecentTracks());
    }
    return applyResolvedDuration(track, resolved);
  }

  /// 確定尺の出所を診断ログへ残す（曲名・URL は出さない）。
  void _logResolvedDuration(ResolvedDuration resolved) {
    DeviceLog.write(
      'player',
      'duration source=${resolved.source.name} ms=${resolved.durationMs} '
          'recordDisagree=${resolved.recordValuesDisagree}',
    );
  }

  /// ストリーミング解決の尺を、記録・入口との優先順位で確定して反映する。
  Future<YtmTrack> _applyStreamDuration(
    YtmTrack track,
    YtmStreamInfo streamInfo, {
    DownloadedTrackRecord? knownRecord,
    bool recordChecked = false,
    int? generation,
  }) async {
    var record = knownRecord;
    if (record == null && !recordChecked) {
      try {
        record = await _offlineStore.getRecord(track.videoId);
      } catch (_) {
        record = null;
      }
      // 読み取り中に別の曲へ移っていたら、古い曲の確定尺を反映しない
      if (!ref.mounted ||
          (generation != null && generation != _playbackGeneration)) {
        return track;
      }
    }
    return _applyConfirmedDuration(
      track,
      resolveDuration(
        streamDurationMs: streamInfo.effectiveDurationMs,
        recordDurationMs: record?.durationMs,
        recordDurationSeconds: record?.track.durationSeconds,
        entryDurationSeconds: track.durationSeconds,
        allowEntryFallback: record == null,
      ),
    );
  }

  ({String url, String? fallbackUrl}) _selectPlaybackUrls(
    YtmStreamInfo streamInfo, {
    String? explicitFallback,
  }) {
    if (_casting) {
      final source = CastSource.of(streamInfo);
      if (source == null) {
        throw const AppMessageException(
          AppMessage(AppMessageKind.castPlaybackFailed),
        );
      }
      return (url: source.url, fallbackUrl: source.fallback);
    }
    if (kIsWeb && streamInfo.hlsUrl != null && streamInfo.hlsUrl!.isNotEmpty) {
      return (
        url: YtmInnerTubeClient.resolveHlsPlaybackUrl(streamInfo.hlsUrl!),
        fallbackUrl:
            explicitFallback ??
            YtmInnerTubeClient.resolvePlaybackUrl(streamInfo.url),
      );
    }
    final streamFallback = streamInfo.fallbackUrl;
    return (
      url: YtmInnerTubeClient.resolvePlaybackUrl(streamInfo.url),
      fallbackUrl:
          explicitFallback ??
          (streamFallback != null &&
                  streamFallback.isNotEmpty &&
                  streamFallback != streamInfo.url
              ? YtmInnerTubeClient.resolvePlaybackUrl(streamFallback)
              : null),
    );
  }

  Future<void> _resolveAndStartAudio({
    required int generation,
    required YtmTrack track,
    required String? overrideStreamUrl,
    required String? fallbackStreamUrl,
    required CancelToken cancelToken,
    DownloadedTrackRecord? knownRecord,
    bool recordChecked = false,
    int initialPositionMs = 0,
    bool autoPlay = true,
    int? sleepSerial,
  }) async {
    final expirySerial = sleepSerial ?? _sleepExpirySerial;
    bool mayPlay() => autoPlay && expirySerial == _sleepExpirySerial;
    _cancelAcquisition();
    _audioTrack = track;
    try {
      String urlToPlay;
      var effectiveTrack = track;
      var effectiveFallback = fallbackStreamUrl;

      _isPlayingOfflineTrack = false;
      if (overrideStreamUrl != null && overrideStreamUrl.isNotEmpty) {
        urlToPlay = overrideStreamUrl;
        effectiveTrack = _applyConfirmedDuration(
          track,
          resolveDuration(entryDurationSeconds: track.durationSeconds),
          keepDisplayWhenNone: true,
        );
      } else {
        String? offlineUrl;
        try {
          // TV から端末内のファイルは読めない。
          offlineUrl = _casting
              ? null
              : await _offlineStore.resolvePlaybackUrl(track.videoId);
        } catch (_) {
          offlineUrl = null;
        }
        if (!ref.mounted || generation != _playbackGeneration) return;
        if (offlineUrl != null && offlineUrl.isNotEmpty) {
          urlToPlay = offlineUrl;
          effectiveFallback = null;
          _isPlayingOfflineTrack = true;
          // 音源差し替え前に必ず記録から確定尺を作る。旧記録で
          // durationMs が無くても track.durationSeconds を使う。記録が
          // ある曲では入口の尺へ戻さない。
          var record = knownRecord;
          if (record == null && !recordChecked) {
            try {
              record = await _offlineStore.getRecord(track.videoId);
            } catch (_) {
              record = null;
            }
          }
          if (!ref.mounted || generation != _playbackGeneration) return;
          effectiveTrack = _applyConfirmedDuration(
            track,
            resolveDuration(
              recordDurationMs: record?.durationMs,
              recordDurationSeconds: record?.track.durationSeconds,
              entryDurationSeconds: track.durationSeconds,
              allowEntryFallback: record == null,
            ),
          );
          // 永続モデル（queue / recentTracks）へ一時URLを混ぜず、ネイティブ通知用にのみ渡す
          String? offlineArt;
          try {
            offlineArt = await _offlineStore.resolveArtworkUrl(track.videoId);
          } catch (_) {
            offlineArt = null;
          }
          if (offlineArt != null && offlineArt.isNotEmpty) {
            effectiveTrack = effectiveTrack.copyWith(artworkUrl: offlineArt);
          }
        } else {
          if (cancelToken.isCancelled || state.isUsingVideoBackend) return;
          await _acquireStream(
            _StreamAcquisition(
              generation: generation,
              track: track,
              positionMs: initialPositionMs,
              autoPlay: mayPlay(),
              anonymousOnly: false,
              resuming: false,
            ),
            knownRecord: knownRecord,
            recordChecked: recordChecked,
          );
          return;
        }
      }

      if (!ref.mounted ||
          generation != _playbackGeneration ||
          cancelToken.isCancelled ||
          state.isUsingVideoBackend) {
        return;
      }
      _awaitingInitialPlayback = mayPlay();
      await _backend.setVolume(state.volume);
      final startsPlaying = mayPlay();
      _awaitingInitialPlayback = startsPlaying;
      final setSourceStart = monotonicNow();
      _directLoadGeneration = generation;
      _completedDuringDirectLoad = false;
      _eagerPlayingSurfacedGeneration = -1;
      _suppressedPlayingState = null;
      _directLoadAutoPlay = startsPlaying;
      _directLoadPauseRequested = false;
      // Route OS play requests here while the load is in flight, so a
      // resume after a pause during the load clears the pause intent
      // instead of playing behind the controller's back (#263).
      _syncRemotePlayRouting();
      await _backend.setAudioSource(
        url: urlToPlay,
        track: effectiveTrack,
        initialPositionMs: initialPositionMs,
        fallbackUrl: effectiveFallback,
        // Song-first autoplay starts as soon as the engine can play,
        // without waiting for the load to settle (#263). The play()
        // below still runs and re-asserts the intent.
        eagerPlay: startsPlaying,
      );
      final timing = _startupTiming;
      if (timing != null && timing.generation == generation) {
        timing
          ..origin = _isPlayingOfflineTrack
              ? StreamAcquisitionOrigin.offline
              : StreamAcquisitionOrigin.override
          ..resolveMs = 0
          ..decipherMs = null
          ..setSourceMs = max(
            0,
            (monotonicNow() - setSourceStart).inMilliseconds,
          )
          ..isHls = urlToPlay.toLowerCase().contains('.m3u8');
        // Log now if first audio already landed; the stuck-start
        // fallback arms only after the intent checks below, at the
        // play() issuance (see _attemptStream).
        _logStartupLatencyIfPending();
      }
      if (_needsAudioReloadAfterStation && generation == _playbackGeneration) {
        // 曲の音源を読み直せたので、OS の再生要求は再びバックエンドへ任せる。
        _needsAudioReloadAfterStation = false;
        _syncRemotePlayRouting();
      }
      // 音源差し替えが終わるまでイベント抑制を解かない。差し替え前の
      // pause 等で前曲の完了が再発行されても次曲の終了と誤認しない。
      if (generation == _playbackGeneration && !state.isUsingVideoBackend) {
        _suppressBackendEvents = false;
        _eagerPlayingSurfacedGeneration = -1;
        _syncBufferedPositionFromActiveBackend();
      }
      await Future<void>.microtask(() {});
      // Events of the load itself have passed by now; only then close
      // the direct-load window and read its completion and pause flags
      // (#263).
      final completedDuringLoad =
          _directLoadGeneration == generation && _completedDuringDirectLoad;
      final pauseRequested =
          _directLoadGeneration == generation && _directLoadPauseRequested;
      final effectiveAutoPlay = _directLoadGeneration == generation
          ? _directLoadAutoPlay
          : startsPlaying;
      if (_directLoadGeneration == generation) {
        _directLoadGeneration = -1;
        _directLoadAutoPlay = false;
        _directLoadPauseRequested = false;
        _syncRemotePlayRouting();
      }
      _completedDuringDirectLoad = false;
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          cancelToken.isCancelled ||
          state.isUsingVideoBackend ||
          _recoveringStream ||
          state.status == PlayerPlaybackStatus.error) {
        return;
      }
      if (pauseRequested && completedDuringLoad) {
        // Finished, then paused before the load settled: do not advance
        // to the next track against the pause intent (#263). The next
        // play press restarts this track from the completed state.
        _awaitingInitialPlayback = false;
        state = state.copyWith(
          status: PlayerPlaybackStatus.completed,
          isLoadingStream: false,
        );
        return;
      }
      if (!effectiveAutoPlay || pauseRequested) {
        _awaitingInitialPlayback = false;
        _cancelStartupLogFallback();
        state = state.copyWith(
          status: PlayerPlaybackStatus.paused,
          isLoadingStream: false,
        );
        return;
      }
      if (completedDuringLoad) {
        // The eagerly started track already finished during the load
        // (#263): advance instead of pressing play on a completed
        // source, which would swallow the completion.
        _awaitingInitialPlayback = false;
        state = state.copyWith(
          status: PlayerPlaybackStatus.completed,
          isLoadingStream: false,
        );
        _maybeRecordPlaybackHistory();
        _logStartupLatencyIfPending(force: true);
        _onTrackCompleted(source: 'event');
        return;
      }
      _playbackStartRetries = 0;
      _schedulePlaybackStartCheck(generation);
      // Playback is wanted and about to be issued: arm the
      // stuck-start fallback log from here (#263 audit).
      _logStartupLatencyIfPending(armFallback: true);
      // Reconcile an eager playing state dropped during the load;
      // the play() below emits nothing when already playing (#263).
      _replaySuppressedPlayingState(generation);
      await _backend.play();
    } catch (e) {
      var plays = autoPlay;
      if (generation == _playbackGeneration) {
        _suppressBackendEvents = false;
        _awaitingInitialPlayback = false;
        if (_directLoadGeneration == generation) {
          // Paused or resumed during the load.
          plays = _directLoadAutoPlay && !_directLoadPauseRequested;
          _directLoadGeneration = -1;
          _directLoadAutoPlay = false;
          _directLoadPauseRequested = false;
          _syncRemotePlayRouting();
        }
        _completedDuringDirectLoad = false;
        _eagerPlayingSurfacedGeneration = -1;
        _suppressedPlayingState = null;
      }
      if (!ref.mounted || generation != _playbackGeneration) return;
      if (_isPlayingOfflineTrack && !_recoveringStream) {
        unawaited(
          _reacquireStream(
            anonymousOnly: true,
            positionMs: initialPositionMs,
            autoPlay: plays && expirySerial == _sleepExpirySerial,
          ),
        );
        return;
      }
      state = state.copyWith(
        status: PlayerPlaybackStatus.error,
        isLoadingStream: false,
        errorMessage: e is AppMessageException
            ? e.message
            : const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
      );
    }
  }

  bool get _canReacquireAfterEngineError =>
      _acquisition == null &&
      _activeOverrideUrl == null &&
      (state.currentTrack?.isPlayable ?? false) &&
      // The TV recovers once per track; it reports its own failures.
      (!_casting || _streamRecoveryAttempts < 1);

  bool _isCurrentAcquisition(_StreamAcquisition acquisition) =>
      ref.mounted &&
      identical(_acquisition, acquisition) &&
      acquisition.generation == _playbackGeneration;

  /// Stops the running acquisition at once and forgets the incident. The caller
  /// decides what the player shows next.
  void _cancelAcquisition() {
    final acquisition = _acquisition;
    if (acquisition == null && !_needsStreamReacquire) {
      _endStreamIncident();
      return;
    }
    _acquisition = null;
    _needsStreamReacquire = false;
    _endStreamIncident();
    acquisition?.cancel();
    _syncRemotePlayRouting();
  }

  void _endStreamIncident() {
    _streamRetry = null;
    _stablePlaybackTimer?.cancel();
    _stablePlaybackTimer = null;
  }

  /// Ends the incident once playback has continued for a while.
  void _trackStablePlayback(PlayerPlaybackStatus status) {
    if (_streamRetry == null) return;
    if (status != PlayerPlaybackStatus.playing) {
      _stablePlaybackTimer?.cancel();
      _stablePlaybackTimer = null;
      return;
    }
    _stablePlaybackTimer ??= Timer(
      StreamRetryPolicy.stablePlayback,
      _endStreamIncident,
    );
  }

  /// Leaves the player without a usable source until the next play.
  void _leaveWithoutSource(_StreamAcquisition acquisition) {
    _cancelAcquisition();
    _playbackStartWatchdog?.cancel();
    _awaitingInitialPlayback = false;
    _reacquireAnonymousOnly = acquisition.anonymousOnly;
    _unloadedPositionMs = acquisition.positionMs;
    _lastKnownPositionMs = acquisition.positionMs < 0
        ? 0
        : acquisition.positionMs;
    _needsStreamReacquire = true;
    _suppressBackendEvents = true;
    _eagerPlayingSurfacedGeneration = -1;
    _syncRemotePlayRouting();
  }

  Future<void> _pauseAcquisition() async {
    _cancelStartupLogFallback();
    final acquisition = _acquisition;
    if (acquisition == null) return;
    DeviceLog.write('player', 'stream acquisition paused');
    _handoff?.wantsPlay = false;
    _leaveWithoutSource(acquisition);
    state = state.copyWith(
      status: PlayerPlaybackStatus.paused,
      isLoadingStream: false,
      clearErrorMessage: true,
    );
    await _backend.pause();
  }

  /// Whether an offline/override source is still loading for the current
  /// generation (#263). Pause and play presses during it act on the
  /// direct-load intent instead of the not-yet-loaded source.
  bool get _isDirectLoadInFlight =>
      _directLoadGeneration >= 0 &&
      _directLoadGeneration == _playbackGeneration &&
      !state.isUsingVideoBackend;

  /// Pause pressed (button, OS media control, sleep timer) while a direct
  /// load is in flight (#263): stop any eager audio now and record the
  /// intent so the play() after the load does not override it. The source
  /// itself keeps loading and stays loaded, unlike an acquisition pause.
  Future<void> _pauseDirectLoad() async {
    _cancelStartupLogFallback();
    if (!_isDirectLoadInFlight || !_directLoadAutoPlay) return;
    DeviceLog.write('player', 'direct load paused');
    _directLoadPauseRequested = true;
    _eagerPlayingSurfacedGeneration = -1;
    _awaitingInitialPlayback = false;
    _handoff?.wantsPlay = false;
    _playbackStartWatchdog?.cancel();
    _stopEndWatch();
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason.userPaused);
    state = state.copyWith(
      status: PlayerPlaybackStatus.paused,
      isLoadingStream: false,
      clearErrorMessage: true,
    );
    await _backend.pause();
  }

  /// Play pressed while a direct load is paused, or was not autoplay
  /// (#263): playback starts from the play() after the load settles.
  void _resumeDirectLoad() {
    _lastPlayPressAt = monotonicNow();
    _directLoadPauseRequested = false;
    _directLoadAutoPlay = true;
    _handoff?.wantsPlay = true;
    _awaitingInitialPlayback = true;
    state = state.copyWith(
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      clearErrorMessage: true,
    );
  }

  /// Play was pressed while the source of a paused track is being acquired.
  void _startWhenAcquired(_StreamAcquisition acquisition) {
    _lastPlayPressAt = monotonicNow();
    acquisition.autoPlay = true;
    _handoff?.wantsPlay = true;
    _awaitingInitialPlayback = true;
    state = state.copyWith(
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      clearErrorMessage: true,
    );
  }

  /// Acquires the current audio again and resumes at the same position, or at
  /// [positionMs] if given.
  ///
  /// [engineError] is set when playback failed by itself. The first such
  /// failure is retried at once, later ones of the same incident are spaced.
  /// [anonymousOnly] stays false if the stream itself was fine but did not load
  /// completely.
  Future<void> _reacquireStream({
    required bool anonymousOnly,
    AppMessage? engineError,
    int? positionMs,
    bool autoPlay = true,
  }) async {
    if (!ref.mounted) return;
    final track = _audioTrack ?? state.currentTrack;
    if (track == null || !track.isPlayable || _acquisition != null) {
      return;
    }
    _stopEndWatch();
    // 取り直しの無音時間を聴いた時間に含めない（再開後の playing で再開）。
    _flushHistorySegment();
    _isPlayingOfflineTrack = false;
    _streamRecoveryAttempts += 1;
    final resumeMs =
        positionMs ??
        (currentPlaybackPositionMs > 0
            ? currentPlaybackPositionMs
            : _lastKnownPositionMs);
    _setDiscretePositionMs(resumeMs);
    _setBufferedPositionImmediate(0);
    state = state.copyWith(
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      positionMs: resumeMs,
      clearErrorMessage: true,
    );
    final repeated = engineError != null && _streamRetry != null;
    if (engineError != null && !repeated) {
      _streamRetry = StreamRetryPolicy()
        ..onFailure(YtmStreamFailure.transient, monotonicNow());
    }
    await _acquireStream(
      _StreamAcquisition(
        generation: _playbackGeneration,
        track: track,
        positionMs: resumeMs,
        autoPlay: autoPlay,
        anonymousOnly: anonymousOnly,
        resuming: true,
      ),
      previousFailure: repeated
          ? (
              kind: YtmStreamFailure.transient,
              message: engineError,
              engine: anonymousOnly,
            )
          : null,
    );
  }

  /// Runs [acquisition] until it plays, is cancelled, or gives up.
  Future<void> _acquireStream(
    _StreamAcquisition acquisition, {
    _AttemptFailure? previousFailure,
    DownloadedTrackRecord? knownRecord,
    bool recordChecked = false,
  }) async {
    _acquisition = acquisition;
    _eagerPlayingSurfacedGeneration = -1;
    _prefetchPlaybackConfirmed = false;
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    _prefetchScheduleSeq++;
    _needsStreamReacquire = false;
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = acquisition.autoPlay;
    _stablePlaybackTimer?.cancel();
    _stablePlaybackTimer = null;
    _syncRemotePlayRouting();
    // A stream already handed to the TV is used for the first attempt only.
    var usePrepared = _casting && !acquisition.resuming;
    var attemptIndex = 0;
    var failure = previousFailure;
    while (true) {
      if (failure == null) {
        failure = await _attemptStream(
          acquisition,
          usePrepared: usePrepared,
          usePrefetch:
              attemptIndex == 0 &&
              !acquisition.resuming &&
              !acquisition.anonymousOnly &&
              !_casting,
          knownRecord: knownRecord,
          recordChecked: recordChecked,
        );
        usePrepared = false;
        attemptIndex++;
        if (failure == null || !_isCurrentAcquisition(acquisition)) return;
      }
      if (failure.engine) acquisition.anonymousOnly = true;
      if (!acquisition.autoPlay) {
        // Nobody is waiting for sound. The next play acquires again.
        _leaveWithoutSource(acquisition);
        state = state.copyWith(
          status: PlayerPlaybackStatus.paused,
          isLoadingStream: false,
        );
        return;
      }
      final now = monotonicNow();
      final retry = _streamRetry ??= StreamRetryPolicy();
      final castGaveUp =
          failure.engine && _casting && _streamRecoveryAttempts >= 1;
      final delay = castGaveUp ? null : retry.onFailure(failure.kind, now);
      DeviceLog.write(
        'player',
        'stream failed kind=${failure.kind.name} engine=${failure.engine} '
            'failures=${retry.failures} '
            'elapsedMs=${retry.elapsed(now).inMilliseconds} '
            'next=${delay == null ? 'give-up' : '${delay.inMilliseconds}ms'}',
      );
      if (delay == null) {
        _leaveWithoutSource(acquisition);
        state = state.copyWith(
          status: PlayerPlaybackStatus.error,
          isLoadingStream: false,
          errorMessage: failure.message,
        );
        // A partly loaded source may still be running in silence.
        unawaited(_backend.pause());
        return;
      }
      if (failure.engine) _streamRecoveryAttempts += 1;
      // Eager audio may have surfaced as playing before this attempt
      // failed (#263 follow-up): the retry is loading again, so the
      // spinner returns and position acceptance stops until the next
      // attempt reaches playing.
      _eagerPlayingSurfacedGeneration = -1;
      if (state.status != PlayerPlaybackStatus.loading ||
          !state.isLoadingStream) {
        state = state.copyWith(
          status: PlayerPlaybackStatus.loading,
          isLoadingStream: true,
        );
      }
      failure = null;
      final elapsed = Completer<void>();
      final wait = Timer(delay, elapsed.complete);
      await Future.any([elapsed.future, acquisition.cancelled]);
      wait.cancel();
      if (!_isCurrentAcquisition(acquisition)) return;
    }
  }

  /// One attempt: resolve, load, start. Returns null when it is playing, or
  /// when [acquisition] is no longer current.
  Future<_AttemptFailure?> _attemptStream(
    _StreamAcquisition acquisition, {
    required bool usePrepared,
    required bool usePrefetch,
    required DownloadedTrackRecord? knownRecord,
    required bool recordChecked,
  }) async {
    final track = acquisition.track;
    final generation = acquisition.generation;
    final allowPremium = !acquisition.anonymousOnly;
    final resolveStart = monotonicNow();
    var origin = StreamAcquisitionOrigin.network;
    acquisition.seekedDuringAttempt = false;
    try {
      var stream = usePrepared
          ? ref.read(castStreamCacheProvider).fresh(track.videoId)
          : null;
      if (stream == null) {
        _syncPrefetchScope();
        final lookup = _prefetch.takeOrJoin(
          videoId: track.videoId,
          allowPremium: allowPremium,
          foregroundCancelled: acquisition.cancelled,
          allowReuse: usePrefetch,
        );
        if (lookup.isHit) {
          stream = lookup.cachedStream;
          origin = StreamAcquisitionOrigin.prefetch;
        } else if (lookup.isPromoted) {
          origin = StreamAcquisitionOrigin.coalesced;
          final attempt = await lookup.promotedAttempt;
          if (attempt == null || !_isCurrentAcquisition(acquisition)) {
            return null;
          }
          stream = attempt.stream;
          if (stream == null) {
            if (attempt.failure == YtmStreamFailure.rateLimited) {
              _prefetch.recordRateLimited();
            }
            return (
              kind: attempt.failure!,
              message: _streamFailureMessage(attempt, acquisition.resuming),
              engine: false,
            );
          }
        } else {
          final attempt = await Future.any<YtmStreamAttempt?>([
            _resolvePlaybackStream(acquisition),
            acquisition.cancelled.then((_) => null),
          ]);
          if (attempt == null || !_isCurrentAcquisition(acquisition)) {
            return null;
          }
          stream = attempt.stream;
          if (stream == null) {
            if (attempt.failure == YtmStreamFailure.rateLimited) {
              _prefetch.recordRateLimited();
            }
            return (
              kind: attempt.failure!,
              message: _streamFailureMessage(attempt, acquisition.resuming),
              engine: false,
            );
          }
          if (_casting) {
            ref.read(castStreamCacheProvider).put(track.videoId, stream);
          } else {
            _prefetch.put(track.videoId, stream, allowPremium: allowPremium);
          }
        }
      }
      final resolveMs = max(0, (monotonicNow() - resolveStart).inMilliseconds);
      _activeStreamInfo = stream!;
      _audioStreamStale = false;
      final effectiveTrack = await _applyStreamDuration(
        track,
        stream,
        knownRecord: knownRecord,
        recordChecked: recordChecked,
        generation: generation,
      );
      if (!_isCurrentAcquisition(acquisition)) return null;
      final selected = _selectPlaybackUrls(
        stream,
        explicitFallback: _activeFallbackUrl,
      );
      await _backend.setVolume(state.volume);
      if (!_isCurrentAcquisition(acquisition)) return null;
      final startMs = acquisition.positionMs;
      acquisition
        ..engineError = null
        ..completedDuringLoad = false
        ..hasFallbackLoad = selected.fallbackUrl != null
        ..loading = true;
      _suppressedPlayingState = null;
      final setSourceStart = monotonicNow();
      await _backend.setAudioSource(
        url: selected.url,
        track: effectiveTrack,
        headers: stream.headers,
        initialPositionMs: startMs,
        fallbackUrl: selected.fallbackUrl,
        // Song-first autoplay starts as soon as the engine can play,
        // without waiting for the load to settle (#263). If play is only
        // pressed during the load (autoPlay was false when it started),
        // playback still starts from the play() after the load, as
        // before; the same applies to the runtime fallback inside the
        // backend. Cast and web backends ignore the flag.
        eagerPlay: acquisition.autoPlay,
      );
      final setSourceMs = max(
        0,
        (monotonicNow() - setSourceStart).inMilliseconds,
      );
      // Let events of the old source and of the load itself pass while they
      // are still ignored.
      await Future<void>.microtask(() {});
      acquisition.loading = false;
      if (!_isCurrentAcquisition(acquisition)) return null;
      final loadError = acquisition.engineError;
      if (loadError != null) {
        _prefetch.invalidate(track.videoId);
        return (
          kind: YtmStreamFailure.transient,
          message: loadError,
          engine: true,
        );
      }
      final timing = _startupTiming;
      if (timing != null && timing.generation == generation) {
        timing
          ..origin = origin
          ..resolveMs = resolveMs
          ..decipherMs = stream.decipherMs
          ..setSourceMs = setSourceMs
          ..isHls = stream.isHls;
        // Log now if first audio already landed. The stuck-start
        // fallback arms only after the autoPlay check below, at the
        // play() issuance, so a non-autoplay load never logs a false
        // stuck start (#263 audit).
        _logStartupLatencyIfPending();
      }
      if (!acquisition.completedDuringLoad &&
          acquisition.positionMs != startMs) {
        await _backend.seek(acquisition.positionMs);
        if (!_isCurrentAcquisition(acquisition)) return null;
      }
    } catch (e) {
      acquisition.loading = false;
      if (!_isCurrentAcquisition(acquisition)) return null;
      _prefetch.invalidate(track.videoId);
      return (
        kind: YtmStreamFailure.transient,
        message: e is AppMessageException
            ? e.message
            : const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed),
        engine: true,
      );
    }

    // The source is ready: hand control back to the engine.
    _acquisition = null;
    _suppressBackendEvents = false;
    _eagerPlayingSurfacedGeneration = -1;
    _syncBufferedPositionFromActiveBackend();
    // 曲の音源を読み直せたので、OS の再生要求は再びバックエンドへ任せる。
    _needsAudioReloadAfterStation = false;
    _syncRemotePlayRouting();
    if (!acquisition.autoPlay) {
      _cancelStartupLogFallback();
      state = state.copyWith(
        status: PlayerPlaybackStatus.paused,
        isLoadingStream: false,
      );
      return null;
    }
    if (acquisition.completedDuringLoad) {
      // The eagerly started track already finished during the load
      // (#263): advance instead of pressing play on a completed source,
      // which would swallow the completion.
      _awaitingInitialPlayback = false;
      state = state.copyWith(
        status: PlayerPlaybackStatus.completed,
        isLoadingStream: false,
      );
      _maybeRecordPlaybackHistory();
      _logStartupLatencyIfPending(force: true);
      _onTrackCompleted(source: 'event');
      return null;
    }
    _playbackStartRetries = 0;
    _schedulePlaybackStartCheck(generation);
    // Playback is wanted and about to be issued: arm the stuck-start
    // fallback log from here, so a position that never advances
    // (stuck buffering) still logs (#263 audit).
    _logStartupLatencyIfPending(armFallback: true);
    // Reconcile an eager playing state dropped during the load;
    // the play() below emits nothing when already playing (#263).
    _replaySuppressedPlayingState(generation);
    try {
      await _backend.play();
    } catch (_) {
      if (ref.mounted &&
          generation == _playbackGeneration &&
          _canReacquireAfterEngineError) {
        unawaited(
          _reacquireStream(
            anonymousOnly: true,
            engineError: const AppMessage(
              AppMessageKind.audioLoadOrPlaybackFailed,
            ),
          ),
        );
      }
    }
    return null;
  }

  Future<YtmStreamAttempt?> _resolvePlaybackStream(
    _StreamAcquisition acquisition,
  ) => _resolveTrackStream(
    acquisition.track,
    cancelToken: acquisition.token,
    allowPremium: !acquisition.anonymousOnly,
  );

  Future<YtmStreamAttempt?> _resolveTrackStream(
    YtmTrack track, {
    required CancelToken cancelToken,
    required bool allowPremium,
  }) async {
    final api = _api;
    try {
      if (api is YtmPlaybackStreamApi) {
        return await (api as YtmPlaybackStreamApi).resolvePlaybackStream(
          track.videoId,
          cancelToken: cancelToken,
          track: track,
          allowPremium: allowPremium,
        );
      }
      final stream = await api.resolveAudioStream(
        track.videoId,
        cancelToken: cancelToken,
        track: track,
        allowPremium: allowPremium,
      );
      return stream == null
          ? const YtmStreamAttempt.failed(YtmStreamFailure.transient)
          : YtmStreamAttempt.success(stream);
    } catch (e) {
      return YtmStreamAttempt.fromError(e);
    }
  }

  void _cancelStartupLogFallback() {
    _startupLogFallbackTimer?.cancel();
    _startupLogFallbackTimer = null;
  }

  /// Logs the startup latency once (#263). Unless [force] is set
  /// (the track completed during its load, or the fallback timer
  /// fired), the log waits until the position has actually advanced
  /// ([_StartupTiming.firstAudioAt]) and the load-stage fields are
  /// filled, so `firstAudioMs` measures the first audible audio
  /// instead of the earlier ready + playing state. `readyMs` keeps
  /// that earlier point visible for comparison.
  ///
  /// The 3s stuck-start fallback is armed only when [armFallback]
  /// is set, which callers do once playback is actually wanted and
  /// issued (the play() after the intent checks, or a playing state
  /// from the engine) — never at load settle before the
  /// autoPlay/pause intent is known, or a paused or non-autoplay
  /// load would log a false stuck start (#263 audit). Pause, stop
  /// and video switches cancel it, and the callback re-checks that
  /// playback is still wanted before forcing the log.
  void _logStartupLatencyIfPending({
    bool force = false,
    bool armFallback = false,
  }) {
    final timing = _startupTiming;
    if (timing == null ||
        timing.logged ||
        timing.generation != _playbackGeneration) {
      return;
    }
    if (!force && (timing.firstAudioAt == null || timing.origin == null)) {
      if (armFallback &&
          timing.origin != null &&
          _startupLogFallbackTimer == null) {
        final generation = timing.generation;
        _startupLogFallbackTimer = Timer(const Duration(seconds: 3), () {
          _startupLogFallbackTimer = null;
          if (!ref.mounted ||
              generation != _playbackGeneration ||
              _stationOwnsBackend ||
              state.isUsingVideoBackend ||
              !(state.status == PlayerPlaybackStatus.playing ||
                  _awaitingInitialPlayback)) {
            return;
          }
          _logStartupLatencyIfPending(force: true);
        });
      }
      return;
    }
    timing.logged = true;
    _cancelStartupLogFallback();
    final firstAudioMs = max(
      0,
      ((timing.firstAudioAt ?? monotonicNow()) - timing.requestedAt)
          .inMilliseconds,
    );
    final readyMs = timing.readyAt == null
        ? -1
        : max(0, (timing.readyAt! - timing.requestedAt).inMilliseconds);
    final decipher = timing.decipherMs?.toString() ?? '-';
    DeviceLog.write(
      'perf',
      'startup source=${(timing.origin ?? StreamAcquisitionOrigin.network).name} '
          'resolveMs=${timing.resolveMs} decipherMs=$decipher '
          'setSourceMs=${timing.setSourceMs} readyMs=$readyMs '
          'firstAudioMs=$firstAudioMs '
          'firstAudioPositionMs=${timing.firstAudioPositionMs ?? -1} '
          'isHls=${timing.isHls}',
    );
  }

  void _syncPrefetchScope() {
    if (!ref.mounted) return;
    final authScope = ref.read(authControllerProvider).feedCacheScope;
    final hq = ref.read(audioQualityProvider.notifier).isEffectivelyHighQuality;
    _prefetch.setScope('$authScope|hq=$hq');
  }

  void _cancelPrefetch(String reason) {
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    _prefetchScheduleSeq++;
    _prefetch.cancelActive(reason);
  }

  bool get _isPrefetchEnvironmentAllowed {
    if (!ref.mounted ||
        _casting ||
        _stationOwnsBackend ||
        state.isUsingVideoBackend ||
        state.status != PlayerPlaybackStatus.playing ||
        !_prefetchPlaybackConfirmed ||
        state.repeatMode == PlayerRepeatMode.one ||
        _prefetch.isRateLimited) {
      return false;
    }
    if (ref.read(effectiveLowPowerProvider)) return false;
    if (ref.read(devicePowerStateProvider).thermalLevel.isHot) return false;
    return true;
  }

  YtmTrack? _nextTrackForPrefetch() {
    if (!_isPrefetchEnvironmentAllowed || state.queue.isEmpty) return null;
    final currentId = state.currentTrack?.videoId;
    YtmTrack? candidate;
    if (state.currentIndex >= state.queue.length - 1 && _autoplayEligible()) {
      final hideExplicit = ref.read(hideExplicitProvider);
      for (final track in state.autoplayTracks) {
        if (track.isPlayable &&
            !track.isLiveStream &&
            (!hideExplicit || !track.isExplicit)) {
          candidate = track;
          break;
        }
      }
    } else {
      final nextIndex = _resolveNextIndex(fromCompletion: true);
      if (nextIndex != null && nextIndex < state.queue.length) {
        candidate = state.queue[nextIndex];
      }
    }
    if (candidate == null ||
        !candidate.isPlayable ||
        candidate.isLiveStream ||
        candidate.videoId == currentId) {
      return null;
    }
    return candidate;
  }

  void _onPrefetchTargetMayHaveChanged() {
    final next = _nextTrackForPrefetch();
    final activeId = _prefetch.activePrefetchVideoId;
    if (activeId != null && activeId != next?.videoId) {
      _prefetch.cancelActive('next track changed');
    }
    if (next == null) {
      _prefetchTimer?.cancel();
      _prefetchTimer = null;
      _prefetchScheduleSeq++;
      return;
    }
    _scheduleNextTrackPrefetch(delay: prefetchDebounceDelay);
  }

  void _scheduleNextTrackPrefetch({required Duration delay}) {
    if (!_isPrefetchEnvironmentAllowed) return;
    _prefetchTimer?.cancel();
    final seq = ++_prefetchScheduleSeq;
    final generation = _playbackGeneration;
    if (delay <= Duration.zero) {
      scheduleMicrotask(() {
        if (ref.mounted &&
            seq == _prefetchScheduleSeq &&
            generation == _playbackGeneration) {
          unawaited(
            _executeNextTrackPrefetch(generation: generation, seq: seq),
          );
        }
      });
      return;
    }
    _prefetchTimer = Timer(delay, () {
      _prefetchTimer = null;
      if (!ref.mounted ||
          seq != _prefetchScheduleSeq ||
          generation != _playbackGeneration) {
        return;
      }
      unawaited(_executeNextTrackPrefetch(generation: generation, seq: seq));
    });
  }

  bool _isPrefetchStillEligible(int generation, int seq, String targetId) {
    if (!ref.mounted ||
        generation != _playbackGeneration ||
        seq != _prefetchScheduleSeq) {
      return false;
    }
    final next = _nextTrackForPrefetch();
    return next != null && next.videoId == targetId;
  }

  Future<void> _executeNextTrackPrefetch({
    required int generation,
    required int seq,
  }) async {
    final candidate = _nextTrackForPrefetch();
    if (candidate == null) return;
    final targetId = candidate.videoId;
    _syncPrefetchScope();
    if (_prefetch.getFresh(targetId, allowPremium: true) != null) {
      if (_prefetch.activePrefetchVideoId != null &&
          _prefetch.activePrefetchVideoId != targetId) {
        _prefetch.cancelActive('target already cached');
      }
      return;
    }
    bool online;
    try {
      online = await ref.read(onlineCheckerProvider)();
    } catch (_) {
      online = false;
    }
    if (!online || !_isPrefetchStillEligible(generation, seq, targetId)) return;

    String? offlineUrl;
    try {
      offlineUrl = await _offlineStore.resolvePlaybackUrl(targetId);
    } catch (_) {
      offlineUrl = null;
    }
    if (offlineUrl != null && offlineUrl.isNotEmpty) return;
    if (!_isPrefetchStillEligible(generation, seq, targetId)) return;

    _prefetch.startPrefetch(
      videoId: targetId,
      allowPremium: true,
      resolve: (token) => _resolveTrackStream(
        candidate,
        cancelToken: token,
        allowPremium: true,
      ),
    );
  }

  AppMessage _streamFailureMessage(YtmStreamAttempt attempt, bool resuming) {
    if (attempt.failure == YtmStreamFailure.rateLimited) {
      return const AppMessage(AppMessageKind.rateLimited);
    }
    if (resuming) return const AppMessage(AppMessageKind.streamRefetchFailed);
    final error = attempt.error;
    if (error == null || attempt.failure == YtmStreamFailure.unavailable) {
      return const AppMessage(AppMessageKind.streamUnavailable);
    }
    if (error is AppMessageException) return error.message;
    if (error is! DioException) {
      return const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
    }
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError => const AppMessage(
        AppMessageKind.networkError,
      ),
      _ => const AppMessage(AppMessageKind.communicationError),
    };
  }

  /// 再生開始の確認を予約する。OS 側で再生開始が空振りすると
  /// 状態が loading のまま止まってしまうため、一定時間たっても
  /// 再生が始まっていなければ、再生指示を限られた回数だけ再送する。
  void _schedulePlaybackStartCheck(int generation) {
    _playbackStartWatchdog?.cancel();
    if (_casting) {
      // TV へは再送せず、再生が始まらなければ失敗として知らせる。
      _playbackStartWatchdog = Timer(castStartTimeout, () {
        if (!ref.mounted ||
            generation != _playbackGeneration ||
            !_awaitingInitialPlayback ||
            !_casting) {
          return;
        }
        _awaitingInitialPlayback = false;
        state = state.copyWith(
          status: PlayerPlaybackStatus.error,
          isLoadingStream: false,
          errorMessage: const AppMessage(AppMessageKind.castPlaybackFailed),
        );
      });
      return;
    }
    _playbackStartWatchdog = Timer(playbackStartWatchdogDelay, () {
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          _recoveringStream ||
          !_awaitingInitialPlayback ||
          state.status == PlayerPlaybackStatus.error ||
          _playbackStartRetries >= _maxPlaybackStartRetries) {
        return;
      }
      _playbackStartRetries++;
      unawaited(_playActiveBackend());
      _schedulePlaybackStartCheck(generation);
    });
  }

  /// 保存済みの歌詞を優先して 1 曲分の歌詞を取る。
  Future<LyricsFetchOutcome> _fetchLyrics(
    YtmTrack track, {
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    try {
      final stored = await _offlineStore.readLyrics(track.videoId);
      if (stored != null &&
          stored.document.syncLevel != LyricsSyncLevel.none &&
          stored.document.lines.isNotEmpty &&
          !await _hiddenLyricsStore.isHidden(stored.document)) {
        return stored;
      }
    } catch (_) {
      // 保存済みの歌詞が読めなければ取り直す。
    }
    return _lyricsRepository.getLyrics(
      track.toLyricsQuery(),
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
    );
  }

  /// TV へ先に渡す曲の歌詞。いまの曲の表示には影響しない。
  Future<LyricsFetchOutcome> fetchLyricsForCast(YtmTrack track) =>
      _fetchLyrics(track);

  Future<void> _loadLyricsForTrack({
    required int generation,
    required int loadSeq,
    required YtmTrack track,
    required CancelToken cancelToken,
    bool forceRefresh = false,
  }) async {
    _lyricsTargetVideoId = track.videoId;
    try {
      final offsetKey = (state.canonicalCurrentTrack ?? track).videoId;
      await ref
          .read(lyricsSettingsProvider.notifier)
          .loadOffsetForTrack(offsetKey);
      final outcome = await _fetchLyrics(
        track,
        forceRefresh: forceRefresh,
        cancelToken: cancelToken,
      );
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return;
      }
      _rawLyricsOutcome = outcome;
      state = state.copyWith(
        lyricsOutcome: _resolveOutcomeTranslations(outcome),
        isLoadingLyrics: false,
      );
      unawaited(
        _applyLyricsEnhancement(
          generation: generation,
          loadSeq: loadSeq,
          rawOutcome: outcome,
          cancelToken: cancelToken,
        ),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel ||
          !ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq) {
        return;
      }
      state = state.copyWith(isLoadingLyrics: false);
    } catch (_) {
      if (ref.mounted &&
          generation == _playbackGeneration &&
          loadSeq == _lyricsLoadSeq) {
        state = state.copyWith(isLoadingLyrics: false);
      }
    }
  }

  LyricsFetchOutcome _withDocument(
    LyricsFetchOutcome base,
    LyricsDocument document,
  ) {
    if (identical(base.document, document)) {
      return base;
    }
    return LyricsFetchOutcome(
      document: document,
      attemptedProviders: base.attemptedProviders,
      fromCache: base.fromCache,
    );
  }

  LyricsFetchOutcome _resolveOutcomeTranslations(LyricsFetchOutcome base) {
    final targetCode = ref.read(lyricsSettingsProvider).targetLanguage.code;
    final resolved = base.document.resolveEmbeddedTranslations(targetCode);
    return _withDocument(base, resolved);
  }

  Future<void> _applyLyricsEnhancement({
    required int generation,
    required int loadSeq,
    required LyricsFetchOutcome rawOutcome,
    required CancelToken cancelToken,
  }) async {
    if (!ref.mounted ||
        generation != _playbackGeneration ||
        loadSeq != _lyricsLoadSeq) {
      return;
    }
    final settings = ref.read(lyricsSettingsProvider);
    final resolvedDoc = rawOutcome.document.resolveEmbeddedTranslations(
      settings.targetLanguage.code,
    );
    final wantRomaji =
        settings.showTransliteration && settings.autoTransliterate;

    if (!wantRomaji) {
      if (state.lyricsOutcome?.document != resolvedDoc) {
        state = state.copyWith(
          lyricsOutcome: _withDocument(rawOutcome, resolvedDoc),
        );
      }
      return;
    }

    try {
      final enhancedDoc = await _translationService.enhanceDocument(
        resolvedDoc,
        targetLanguage: settings.targetLanguage,
        generateTranslation: false,
        generateTransliteration: true,
        cancelToken: cancelToken,
      );
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          loadSeq != _lyricsLoadSeq ||
          cancelToken.isCancelled) {
        return;
      }
      if (enhancedDoc != state.lyricsOutcome?.document) {
        state = state.copyWith(
          lyricsOutcome: _withDocument(rawOutcome, enhancedDoc),
        );
      }
    } catch (_) {
      // 音訳の補完失敗は元歌詞の表示を妨げない
      if (ref.mounted &&
          generation == _playbackGeneration &&
          loadSeq == _lyricsLoadSeq &&
          state.lyricsOutcome?.document != resolvedDoc) {
        state = state.copyWith(
          lyricsOutcome: _withDocument(rawOutcome, resolvedDoc),
        );
      }
    }
  }

  Future<void> _loadTrackLikeCount({
    required int generation,
    required YtmTrack track,
    required CancelToken cancelToken,
  }) async {
    if (!_isCurrentLikeCountLoad(generation, cancelToken)) return;
    final rawApi = _api;
    if (rawApi is! YtmTrackLikeCountApi) {
      _likeCountFetchCompletedNull = true;
      final fallback = _watchNextSubtitleLikeCount ?? track.likeCount;
      if (fallback != null &&
          fallback >= 0 &&
          _currentLikeCountSource == _LikeCountSource.none) {
        _applyLikeCount(fallback, source: _LikeCountSource.subtitle);
      }
      return;
    }
    final likeApi = rawApi as YtmTrackLikeCountApi;
    try {
      final count = await likeApi.fetchTrackLikeCount(
        track.videoId,
        cancelToken: cancelToken,
      );
      if (!_isCurrentLikeCountLoad(generation, cancelToken)) return;
      if (count != null && count >= 0) {
        _applyLikeCount(count, source: _LikeCountSource.exact);
      } else {
        _likeCountFetchCompletedNull = true;
        if (_currentLikeCountSource == _LikeCountSource.none) {
          final fallback = _watchNextSubtitleLikeCount ?? track.likeCount;
          if (fallback != null && fallback >= 0) {
            _applyLikeCount(fallback, source: _LikeCountSource.subtitle);
          }
        }
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel ||
          !_isCurrentLikeCountLoad(generation, cancelToken)) {
        return;
      }
      _likeCountFetchFailed = true;
      DeviceLog.write('like-count', 'failed kind=${e.type.name}');
    } catch (e) {
      if (!_isCurrentLikeCountLoad(generation, cancelToken)) return;
      _likeCountFetchFailed = true;
      DeviceLog.write('like-count', 'failed kind=${e.runtimeType}');
    }
  }

  Future<void> _loadWatchNextAndRelated({
    required int generation,
    required YtmTrack track,
    required bool preserveExplicitQueue,
    required CancelToken cancelToken,
  }) async {
    try {
      final watchNext = await _api.fetchWatchNext(
        track.videoId,
        playlistId: track.playlistId,
        cancelToken: cancelToken,
      );
      if (!ref.mounted || generation != _playbackGeneration) return;
      _enrichCurrentTrackRefs(watchNext.queue, track.videoId);
      unawaited(
        _resolvePairingForTrack(
          generation: generation,
          track: state.currentTrack ?? track,
          watchNext: watchNext,
        ),
      );
      if (_isCurrentLikeCountLoad(generation, cancelToken)) {
        final entityLikeCount = watchNext.likeCount;
        if (entityLikeCount != null &&
            entityLikeCount >= 0 &&
            _currentLikeCountSource != _LikeCountSource.exact) {
          _applyLikeCount(entityLikeCount, source: _LikeCountSource.exact);
        } else {
          final sourceLikeCount = watchNext.queue
              .where((t) => t.videoId == track.videoId)
              .firstOrNull
              ?.likeCount;
          if (sourceLikeCount != null && sourceLikeCount >= 0) {
            _watchNextSubtitleLikeCount = sourceLikeCount;
            if (_likeCountFetchCompletedNull &&
                !_likeCountFetchFailed &&
                _currentLikeCountSource == _LikeCountSource.none) {
              _applyLikeCount(
                sourceLikeCount,
                source: _LikeCountSource.subtitle,
              );
            }
          }
        }
      }

      if (!preserveExplicitQueue && watchNext.queue.isNotEmpty) {
        final activeTrack = state.currentTrack;
        final headTrack =
            (activeTrack != null && activeTrack.videoId == track.videoId)
            ? activeTrack
            : track;
        final merged = <YtmTrack>[
          headTrack,
          for (final item in watchNext.queue)
            if (item.videoId.isNotEmpty && item.videoId != track.videoId) item,
        ];
        _shuffleOrigins = null;
        state = state.copyWith(queue: merged, currentIndex: 0);
      }

      List<YtmShelf> relatedShelves = const [];
      final relatedId = watchNext.relatedBrowseId;
      if (relatedId != null && relatedId.isNotEmpty) {
        relatedShelves = await _api.fetchRelated(
          relatedId,
          cancelToken: cancelToken,
        );
      }
      if (relatedShelves.isEmpty &&
          ref.mounted &&
          generation == _playbackGeneration) {
        final query = '${track.artist} ${track.title}'.trim();
        if (query.isNotEmpty) {
          final fallbackTracks = await _api.search(
            query,
            filter: YtmSearchFilter.songs,
            cancelToken: cancelToken,
          );
          final filtered = [
            for (final t in fallbackTracks)
              if (t.isPlayable && t.videoId != track.videoId) t,
          ];
          if (filtered.isNotEmpty) {
            relatedShelves = [
              YtmShelf(
                title: '',
                items: filtered.take(15).toList(growable: false),
              ),
            ];
          }
        }
      }
      if (ref.mounted && generation == _playbackGeneration) {
        state = state.copyWith(
          relatedShelves: relatedShelves,
          isLoadingRelated: false,
        );
      }
    } catch (_) {
      if (ref.mounted && generation == _playbackGeneration) {
        state = state.copyWith(isLoadingRelated: false);
        unawaited(
          _resolvePairingForTrack(
            generation: generation,
            track: state.currentTrack ?? track,
            watchNext: null,
          ),
        );
      }
    }
  }

  /// Resolves song/video pairing for [track] and converges canonical identity.
  Future<void> _resolvePairingForTrack({
    required int generation,
    required YtmTrack track,
    required YtmWatchNextResult? watchNext,
  }) async {
    final pairingApi = _pairingApi;
    if (pairingApi == null || !track.isPlayable || track.isLiveStream) {
      if (generation == _pairingGeneration) {
        _completePairingCompleter(null);
      }
      if (ref.mounted && generation == _playbackGeneration) {
        state = state.copyWith(isResolvingPairing: false);
      }
      return;
    }

    _pairingCancelToken?.cancel('superseded');
    final token = CancelToken();
    _pairingCancelToken = token;

    YtmTrackPairing pairing;
    try {
      pairing = await pairingApi.resolveTrackPairing(
        track,
        watchNext: watchNext,
        hideExplicit: ref.read(hideExplicitProvider),
        cancelToken: token,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        if (generation == _pairingGeneration) _completePairingCompleter(null);
        return;
      }
      pairing = track.isVideoTrack
          ? YtmTrackPairing.videoOnly(track)
          : YtmTrackPairing.songOnly(track);
    } catch (_) {
      pairing = track.isVideoTrack
          ? YtmTrackPairing.videoOnly(track)
          : YtmTrackPairing.songOnly(track);
    }

    if (!ref.mounted ||
        generation != _playbackGeneration ||
        state.currentTrack?.videoId != track.videoId) {
      if (generation == _pairingGeneration) _completePairingCompleter(null);
      return;
    }

    if (generation == _pairingGeneration) {
      _completePairingCompleter(pairing);
    }

    final nextMode = resolveActiveMediaMode(
      pairing,
      state.userPreferredVideoMode,
      videoSupported: !isWebRuntime,
    );
    state = state.copyWith(
      currentPairing: pairing,
      isResolvingPairing: false,
      activeMediaMode: nextMode,
    );
    if (state.isUsingVideoBackend) {
      unawaited(_syncExternalMediaSession(force: true));
    }

    // When playback started from an OMV that resolves to an ATV counterpart,
    // reload lyrics & per-track offset against the canonical song identity.
    if (pairing.kind == YtmTrackMediaKind.paired &&
        pairing.canonicalTrack.videoId != track.videoId &&
        _lyricsTargetVideoId != pairing.canonicalTrack.videoId) {
      final loadSeq = ++_lyricsLoadSeq;
      _rawLyricsOutcome = null;
      state = state.copyWith(clearLyricsOutcome: true, isLoadingLyrics: true);
      unawaited(
        _loadLyricsForTrack(
          generation: generation,
          loadSeq: loadSeq,
          track: pairing.canonicalTrack,
          cancelToken: _resetLyricsCancelToken('canonical_pairing'),
        ),
      );
    }

    if (nextMode == PlayerMediaMode.video &&
        !state.isUsingVideoBackend &&
        !_casting &&
        _videoFailedGeneration != generation) {
      unawaited(
        _switchToVideoBackend(
          generation: generation,
          pairing: pairing,
          autoStart: true,
        ),
      );
    }
  }

  /// Switches the user's preferred media mode between song/thumbnail and video.
  Future<void> setMediaMode(PlayerMediaMode mode) async {
    if (!ref.mounted) return;
    // The web edition has no video backend; never enter or persist video mode.
    if (isWebRuntime && mode == PlayerMediaMode.video) return;
    final preferredVideo = mode == PlayerMediaMode.video;
    _rememberVideoPreference(preferredVideo);
    final pairing = state.currentPairing;
    final nextMode = resolveActiveMediaMode(
      pairing,
      preferredVideo,
      videoSupported: !isWebRuntime,
      fallbackTrack: state.currentTrack,
    );

    if (pairing == null || !pairing.canSwitchToVideo) {
      state = state.copyWith(
        userPreferredVideoMode: preferredVideo,
        activeMediaMode: nextMode,
      );
      return;
    }

    if (mode == PlayerMediaMode.video) {
      // Explicit retry clears any per-track video failure latch.
      _videoFailedGeneration = -1;
      state = state.copyWith(
        userPreferredVideoMode: true,
        activeMediaMode: nextMode,
      );
      final handoff = _handoff;
      if (handoff != null) {
        if (handoff.toVideo) return;
        if (!handoff.committing) {
          // The video never stopped playing.
          _cancelHandoff();
          return;
        }
        await handoff.done;
        if (!ref.mounted || state.activeMediaMode != PlayerMediaMode.video) {
          return;
        }
      }
      if (!state.isUsingVideoBackend && !_casting && !_stationOwnsBackend) {
        await _switchToVideoBackend(
          generation: _playbackGeneration,
          pairing: pairing,
          autoStart: false,
        );
      }
      return;
    }

    state = state.copyWith(
      userPreferredVideoMode: false,
      activeMediaMode: PlayerMediaMode.song,
    );
    final handoff = _handoff;
    if (handoff != null) {
      if (!handoff.toVideo) return;
      if (!handoff.committing) {
        // The song never stopped playing.
        _cancelHandoff();
        return;
      }
      await handoff.done;
      if (!ref.mounted || state.activeMediaMode != PlayerMediaMode.song) {
        return;
      }
    }
    // Standalone video items keep the same stream running (gapless toggle).
    if (pairing.isVideoOnly || _stationOwnsBackend) {
      return;
    }
    if (state.isUsingVideoBackend) {
      await _switchToAudioBackend(
        generation: _playbackGeneration,
        pairing: pairing,
      );
    }
  }

  /// Notifies the controller whether the full-size video is on screen.
  ///
  /// Hiding it (mini-player, full sheet) never changes the
  /// stream: only the picture quality is lowered where that is possible
  /// without a break. Showing it starts the video if the logical mode is
  /// [PlayerMediaMode.video] and the song stream is still the one playing.
  Future<void> setVideoSurfaceVisible(bool visible) async {
    if (!ref.mounted) return;
    if (state.isVideoSurfaceVisible != visible) {
      state = state.copyWith(isVideoSurfaceVisible: visible);
    }
    _syncVideoQuality();
    if (!visible || _stationOwnsBackend) return;

    final pairing = state.currentPairing;
    final logicalMode = resolveActiveMediaMode(
      pairing,
      state.userPreferredVideoMode,
      videoSupported: !isWebRuntime,
      fallbackTrack: state.currentTrack,
    );
    if (pairing != null &&
        logicalMode == PlayerMediaMode.video &&
        !state.isUsingVideoBackend &&
        _handoff == null &&
        !_casting &&
        state.currentTrack != null &&
        _videoFailedGeneration != _playbackGeneration) {
      if (state.activeMediaMode != PlayerMediaMode.video) {
        state = state.copyWith(activeMediaMode: PlayerMediaMode.video);
      }
      await _switchToVideoBackend(
        generation: _playbackGeneration,
        pairing: pairing,
        autoStart: true,
      );
    }
  }

  /// How long the full-size video must be hidden before its quality drops, so
  /// that opening and closing the player quickly changes nothing.
  static const Duration _reducedQualityDelay = Duration(seconds: 2);

  /// Applies the picture quality for the current visibility. The station sets
  /// its own while it owns the video backend.
  void _syncVideoQuality() {
    _reducedQualityTimer?.cancel();
    _reducedQualityTimer = null;
    // A video still loading gets its quality when it takes over.
    if (_stationOwnsBackend || !state.isUsingVideoBackend) return;
    if (state.isVideoSurfaceVisible) {
      unawaited(_videoBackend.setReducedQuality(false));
      return;
    }
    _reducedQualityTimer = Timer(_reducedQualityDelay, () {
      _reducedQualityTimer = null;
      if (!ref.mounted || _stationOwnsBackend || state.isVideoSurfaceVisible) {
        return;
      }
      unawaited(_videoBackend.setReducedQuality(true));
    });
  }

  /// How far ahead of the current position the other stream is lined up.
  /// Kept short so the switch lands promptly; a seek slower than this is
  /// corrected once in [_alignHandoff] instead of waited out.
  @visibleForTesting
  static Duration handoffLead = const Duration(milliseconds: 150);

  static const Duration _handoffPoll = Duration(milliseconds: 16);
  static const int _handoffStallMs = 1500;

  /// Position drift accepted at the switch without another seek.
  static const int _handoffDriftToleranceMs = 60;

  MediaHandoff _beginHandoff({required bool toVideo}) {
    _cancelHandoff();
    return _handoff = MediaHandoff(
      toVideo: toVideo,
      wantsPlay: state.isPlaying || _awaitingInitialPlayback,
    );
  }

  /// Drops a running handoff. Returns true when the video had been loading, so
  /// a caller about to hand the video backend to someone else can stop it.
  bool _cancelHandoff() {
    final handoff = _handoff;
    if (handoff == null) return false;
    _handoff = null;
    handoff.cancel();
    return handoff.toVideo;
  }

  void _closeHandoff(MediaHandoff handoff) {
    if (identical(_handoff, handoff)) _handoff = null;
    handoff.close();
  }

  bool _isCurrentHandoff(MediaHandoff handoff, int generation) =>
      ref.mounted &&
      identical(_handoff, handoff) &&
      generation == _playbackGeneration &&
      !handoff.cancelled;

  /// Stops a video that was loaded for a handoff nobody wants any more.
  Future<void> _releasePreparedVideo() async {
    if (!ref.mounted ||
        state.isUsingVideoBackend ||
        _stationOwnsBackend ||
        (_handoff?.toVideo ?? false)) {
      return;
    }
    try {
      await _videoBackend.stop();
    } catch (_) {}
  }

  /// Whether an earlier-resolved stream can be loaded again for this track.
  bool _canReuseStream(
    YtmStreamInfo? stream, {
    required String videoId,
    required bool stale,
    required int remainingMs,
  }) {
    if (stream == null || stale || stream.videoId != videoId) return false;
    if (stream.isLive || stream.url.isEmpty || stream.isExpired) {
      return false;
    }
    final expiresAt = stream.expiresAt;
    if (expiresAt == null || remainingMs <= 0) return true;
    return expiresAt.isAfter(
      DateTime.now().add(Duration(milliseconds: remainingMs + 60000)),
    );
  }

  /// Lines the loaded, paused stream up with the playing one. A seek slower
  /// than the lead is corrected once towards the predicted position.
  Future<bool> _alignHandoff(
    MediaHandoff handoff, {
    required int Function(int positionMs) toTarget,
    required Future<void> Function(int positionMs) seekTarget,
  }) async {
    final leadMs = handoffLead.inMilliseconds;

    Future<bool> seekTo(int activePositionMs) async {
      final target = toTarget(activePositionMs);
      if (target != handoff.preparedPositionMs) {
        final moved = await handoff.run(
          () => seekTarget(target),
          limit: MediaHandoff.loadTimeout,
        );
        if (!moved) return false;
        handoff.preparedPositionMs = target;
      }
      return handoff.drain();
    }

    while (true) {
      // Play, pause, seek and speed changes all start this over.
      final serial = _userPlaybackActionSerial;
      final playing = state.isPlaying && !handoff.activeFailed;
      final speed = ref.read(playbackSpeedProvider);
      bool changed() =>
          serial != _userPlaybackActionSerial ||
          playing != (state.isPlaying && !handoff.activeFailed) ||
          speed != ref.read(playbackSpeedProvider);

      if (!playing) {
        if (!await seekTo(currentPlaybackPositionMs)) return false;
        if (changed()) continue;
        return true;
      }

      final effectiveSpeed = speed > 0 ? speed : 1.0;
      final meetAt =
          currentPlaybackPositionMs + (leadMs * effectiveSpeed).round();
      final startedAt = monotonicNow();
      if (!await seekTo(meetAt)) return false;
      if (changed()) continue;
      final seekMs = (monotonicNow() - startedAt).inMilliseconds;
      final overshootMs = currentPlaybackPositionMs - meetAt;

      if (overshootMs > _handoffDriftToleranceMs) {
        // The seek took longer than the lead. Aim one corrective seek at
        // where the playing stream will be when a seek of the measured
        // length finishes, then switch without another lead wait.
        var predictedMeetAt =
            currentPlaybackPositionMs + (seekMs * effectiveSpeed).round();
        final durationMs = state.durationMs;
        if (durationMs > 0 && predictedMeetAt > durationMs) {
          predictedMeetAt = durationMs;
        }
        if (!await seekTo(predictedMeetAt)) return false;
        if (changed()) continue;
        // A corrective seek that finished early leaves the prepared stream
        // ahead; let the playing one catch up instead of jumping forwards.
        // One that finished late is accepted: another seek would only chase.
        final aheadMs =
            handoff.preparedPositionMs - toTarget(currentPlaybackPositionMs);
        if (aheadMs <= _handoffDriftToleranceMs) return true;
        final deadline =
            monotonicNow() +
            Duration(
              milliseconds:
                  (aheadMs / effectiveSpeed).round() + _handoffStallMs,
            );
        var restart = false;
        while (toTarget(currentPlaybackPositionMs) <
            handoff.preparedPositionMs) {
          if (monotonicNow() >= deadline) {
            return seekTo(currentPlaybackPositionMs);
          }
          if (!await handoff.pause(_handoffPoll)) return false;
          if (changed()) {
            restart = true;
            break;
          }
        }
        if (!restart) return true;
        continue;
      }

      final deadline =
          monotonicNow() + Duration(milliseconds: leadMs + _handoffStallMs);
      var restart = false;
      while (currentPlaybackPositionMs < meetAt) {
        if (monotonicNow() >= deadline) {
          // The playing stream is stuck; do not wait for it forever.
          return seekTo(currentPlaybackPositionMs);
        }
        if (!await handoff.pause(_handoffPoll)) return false;
        if (changed()) {
          restart = true;
          break;
        }
      }
      if (!restart) return true;
    }
  }

  Future<void> _switchToVideoBackend({
    required int generation,
    required YtmTrackPairing pairing,
    required bool autoStart,
  }) async {
    // The song startup log no longer applies once video takes over.
    _cancelStartupLogFallback();
    final videoApi = _videoStreamApi;
    if (!_videoBackend.isSupported ||
        videoApi == null ||
        _casting ||
        _stationOwnsBackend) {
      if (!autoStart && ref.mounted && generation == _playbackGeneration) {
        _failVideoSwitch(generation);
      }
      return;
    }

    // A reused stream that fails to load is dropped and resolved once more
    // within the same switch, so a stale URL costs one retry, not the switch.
    final retryFresh = await _attemptSwitchToVideoBackend(
      generation: generation,
      pairing: pairing,
      allowReuse: true,
    );
    // Only retry for the same switch (not after a cancel or track change).
    if (retryFresh &&
        ref.mounted &&
        generation == _playbackGeneration &&
        _handoff == null &&
        !_casting &&
        !_stationOwnsBackend &&
        state.activeMediaMode == PlayerMediaMode.video) {
      await _attemptSwitchToVideoBackend(
        generation: generation,
        pairing: pairing,
        allowReuse: false,
      );
    }
  }

  /// One video load attempt; true means retry with a fresh resolution.
  Future<bool> _attemptSwitchToVideoBackend({
    required int generation,
    required YtmTrackPairing pairing,
    required bool allowReuse,
  }) async {
    final videoApi = _videoStreamApi!;
    final settingChanges = _videoSettingChanges;
    final handoff = _beginHandoff(toVideo: true);
    var reused = false;
    YtmStreamInfo? attempted;
    try {
      // Offline downloaded songs stay on downloaded audio without waiting on network timeouts.
      if (_isPlayingOfflineTrack) {
        var online = false;
        await handoff.run(() async {
          online = await ref.read(onlineCheckerProvider)();
        });
        if (!_isCurrentHandoff(handoff, generation)) return false;
        if (!online) {
          _failVideoSwitch(generation);
          return false;
        }
      }

      final videoId = pairing.playbackVideoIdFor(PlayerMediaMode.video);
      YtmStreamInfo? stream;
      final cached = _activeVideoStreamInfo;
      if (allowReuse &&
          cached != null &&
          cached.hasVideo &&
          _canReuseStream(
            cached,
            videoId: videoId,
            stale: _videoStreamStale,
            remainingMs: state.durationMs - currentPlaybackPositionMs,
          )) {
        stream = cached;
        reused = true;
      } else {
        await handoff.run(() async {
          stream = await videoApi.resolveVideoStream(
            videoId,
            cancelToken: handoff.token,
          );
        });
      }
      attempted = stream;
      if (!_isCurrentHandoff(handoff, generation)) return false;
      final video = stream;
      if (handoff.hasEnded || video == null || !video.hasVideo) {
        _failVideoSwitch(generation);
        return false;
      }

      final maxDurationMs = video.effectiveDurationMs > 0
          ? video.effectiveDurationMs
          : null;
      int toTarget(int positionMs) =>
          pairing.toVideoPositionMs(positionMs, maxDurationMs: maxDurationMs);

      handoff.watchErrors(_videoBackend.stateStream);
      final loaded = await handoff.run(() async {
        final qualityNotifier = ref.read(videoQualityProvider.notifier);
        if (!qualityNotifier.isLoaded) {
          await qualityNotifier.whenLoaded;
        }
        if (handoff.hasEnded) return;
        await _videoBackend.setVolume(_effectiveVideoVolume);
        await _videoBackend.setSpeed(ref.read(playbackSpeedProvider));
        if (handoff.hasEnded) return;
        await _videoBackend.setPreferredMaxHeight(
          ref.read(videoQualityProvider).maxHeight,
          applyNow: false,
        );
        await _videoBackend.setReducedQuality(!state.isVideoSurfaceVisible);
        final startMs = toTarget(_positionForHandoff);
        handoff.preparedPositionMs = startMs;
        await _videoBackend.setVideoSource(
          url: video.url,
          headers: video.headers,
          initialPositionMs: startMs,
          fallbackUrl: video.fallbackUrl,
          isLive: video.isLive,
        );
      }, limit: MediaHandoff.loadTimeout);
      final ready =
          loaded &&
          await _alignHandoff(
            handoff,
            toTarget: toTarget,
            seekTarget: _videoBackend.seek,
          );
      if (!ready) {
        final failed = _isCurrentHandoff(handoff, generation);
        _closeHandoff(handoff);
        await _releasePreparedVideo();
        if (failed && reused && allowReuse) {
          if (identical(_activeVideoStreamInfo, attempted)) {
            _activeVideoStreamInfo = null;
          }
          return true;
        }
        if (failed) _failVideoSwitch(generation);
        return false;
      }
      await _commitToVideo(handoff, generation, pairing, video);
      // A setting change during the load must not be cleared by the commit.
      if (settingChanges != _videoSettingChanges) _videoStreamStale = true;
      return false;
    } finally {
      _closeHandoff(handoff);
    }
  }

  /// Position to start loading the other stream from.
  int get _positionForHandoff => currentPlaybackPositionMs > 0
      ? currentPlaybackPositionMs
      : _lastKnownPositionMs;

  /// Keeps this track on its audio stream.
  void _failVideoSwitch(int generation) {
    if (!ref.mounted || generation != _playbackGeneration) return;
    _videoFailedGeneration = generation;
    state = state.copyWith(
      isUsingVideoBackend: false,
      activeMediaMode: PlayerMediaMode.song,
    );
  }

  Future<void> _commitToVideo(
    MediaHandoff handoff,
    int generation,
    YtmTrackPairing pairing,
    YtmStreamInfo stream,
  ) async {
    handoff.committing = true;
    handoff.stopWatching();
    if (!_isCurrentHandoff(handoff, generation)) {
      _closeHandoff(handoff);
      return _releasePreparedVideo();
    }
    final videoPosMs = handoff.preparedPositionMs;
    final videoDurationMs = stream.effectiveDurationMs > 0
        ? stream.effectiveDurationMs
        : (pairing.videoTrack?.durationSeconds ?? 0) * 1000;
    _flushHistorySegment(endMs: _positionForHandoff);

    _mediaSwitchSuppressCount++;
    try {
      _activeVideoStreamInfo = stream;
      _videoStreamStale = false;
      // Mirror video state to the OS media session BEFORE pausing just_audio
      // so the lock screen never flashes a transient paused state or stale
      // audio position during the handoff.
      await _syncExternalMediaSession(
        force: true,
        trackOverride: pairing.canonicalTrack,
        statusOverride: handoff.wantsPlay
            ? PlayerPlaybackStatus.loading
            : PlayerPlaybackStatus.paused,
        positionMsOverride: videoPosMs,
        durationMsOverride: videoDurationMs > 0
            ? videoDurationMs
            : state.durationMs,
      );
      if (_isCurrentHandoff(handoff, generation)) {
        // Single-active-backend invariant: cancel any in-flight audio load and
        // pause audio before activating video.
        _activeCancelToken?.cancel('switched_to_video');
        if (_acquisition != null || _needsStreamReacquire) {
          _cancelAcquisition();
          _suppressBackendEvents = false;
        }
        try {
          await _backend.pause();
        } catch (_) {}
      }
      if (!_isCurrentHandoff(handoff, generation)) {
        // The song changed meanwhile; do not touch the new one.
        if (ref.mounted && !_stationOwnsBackend) _clearExternalMediaSession();
        _closeHandoff(handoff);
        return await _releasePreparedVideo();
      }

      _isPlayingOfflineTrack = false;
      if (videoDurationMs > 0) {
        _expectedDurationMs = videoDurationMs;
        _confirmedDuration = resolveDuration(
          streamDurationMs: stream.effectiveDurationMs,
          entryDurationSeconds: pairing.videoTrack?.durationSeconds,
        );
      }
      _setDiscretePositionMs(videoPosMs);
      state = state.copyWith(
        isUsingVideoBackend: true,
        activeMediaMode: PlayerMediaMode.video,
        positionMs: videoPosMs,
        durationMs: videoDurationMs > 0 ? videoDurationMs : state.durationMs,
        isLoadingStream: false,
        status: handoff.wantsPlay
            ? PlayerPlaybackStatus.loading
            : PlayerPlaybackStatus.paused,
        clearErrorMessage: true,
      );
      _syncBufferedPositionFromActiveBackend();
      if (state.userPreferredVideoMode == null) {
        // A video-only item was the last thing played: go on with videos.
        state = state.copyWith(userPreferredVideoMode: true);
        _rememberVideoPreference(true);
      }
    } finally {
      _mediaSwitchSuppressCount--;
    }

    _syncVideoQuality();
    final startsPlaying = handoff.wantsPlay;
    _closeHandoff(handoff);
    if (!startsPlaying) {
      _awaitingInitialPlayback = false;
      _dropVideoPlaybackIntent();
      return;
    }
    _awaitingInitialPlayback = true;
    _startingAfterHandoffGeneration = generation;
    if (!_isAppForeground) _latchBackgroundVideoResume();
    await _playVideo();
  }

  /// Goes back to the song while the video keeps playing until the song is
  /// ready. If that fails, the video stops and the normal acquisition with its
  /// retries takes over.
  Future<void> _switchToAudioBackend({
    required int generation,
    required YtmTrackPairing? pairing,
  }) async {
    if (!state.isUsingVideoBackend || _stationOwnsBackend) return;
    final track = pairing?.canonicalTrack ?? state.currentTrack;
    if (track == null || _activeOverrideUrl != null) {
      return _stopVideoAndStartAudio(generation: generation, pairing: pairing);
    }

    int toTarget(int positionMs) =>
        (pairing != null && pairing.kind == YtmTrackMediaKind.paired)
        ? pairing.toSongPositionMs(positionMs)
        : positionMs;

    final settingChanges = _audioSettingChanges;
    final handoff = _beginHandoff(toVideo: false);
    try {
      _PreparedAudio? prepared;
      await handoff.run(() async {
        prepared = await _resolveAudioForHandoff(handoff, generation, track);
      });
      if (!_isCurrentHandoff(handoff, generation)) return;
      final audio = prepared;
      var ready = !handoff.hasEnded && audio != null;
      if (ready) {
        handoff.watchErrors(_backend.stateStream);
        ready = await handoff.run(() async {
          await _backend.setVolume(state.volume);
          if (handoff.hasEnded) return;
          final startMs = toTarget(_positionForHandoff);
          handoff.preparedPositionMs = startMs;
          await _backend.setAudioSource(
            url: audio.url,
            track: applyResolvedDuration(track, audio.duration),
            headers: audio.stream?.headers ?? const {},
            initialPositionMs: startMs,
            fallbackUrl: audio.fallbackUrl,
            keepExternalPlayback: true,
          );
        }, limit: MediaHandoff.loadTimeout);
      }
      ready =
          ready &&
          await _alignHandoff(
            handoff,
            toTarget: toTarget,
            seekTarget: _backend.seek,
          );
      if (!_isCurrentHandoff(handoff, generation)) return;
      if (!ready) {
        // A reused stream that did not load must not be tried again; the
        // normal acquisition below resolves a fresh one.
        final attempted = audio?.stream;
        if (attempted != null && identical(_activeStreamInfo, attempted)) {
          _activeStreamInfo = null;
        }
        final wantsPlay = handoff.wantsPlay;
        _closeHandoff(handoff);
        DeviceLog.write('player', 'song not ready behind the video');
        return await _stopVideoAndStartAudio(
          generation: generation,
          pairing: pairing,
          autoPlay: wantsPlay,
        );
      }
      await _commitToAudio(handoff, generation, track, audio!);
      if (settingChanges != _audioSettingChanges) _audioStreamStale = true;
    } finally {
      _closeHandoff(handoff);
    }
  }

  /// One attempt to find the song: the downloaded file, or else a stream. It is
  /// not registered as the running acquisition, whose controls would then act
  /// on the song instead of the video that is still playing.
  Future<_PreparedAudio?> _resolveAudioForHandoff(
    MediaHandoff handoff,
    int generation,
    YtmTrack track,
  ) async {
    DownloadedTrackRecord? record;
    try {
      record = await _offlineStore.getRecord(track.videoId);
    } catch (_) {
      record = null;
    }
    String? offlineUrl;
    try {
      offlineUrl = await _offlineStore.resolvePlaybackUrl(track.videoId);
    } catch (_) {
      offlineUrl = null;
    }
    if (handoff.hasEnded) return null;
    if (offlineUrl != null && offlineUrl.isNotEmpty) {
      return (
        url: offlineUrl,
        fallbackUrl: null,
        stream: null,
        duration: resolveDuration(
          recordDurationMs: record?.durationMs,
          recordDurationSeconds: record?.track.durationSeconds,
          entryDurationSeconds: track.durationSeconds,
          allowEntryFallback: record == null,
        ),
      );
    }
    ResolvedDuration durationFor(YtmStreamInfo stream) => resolveDuration(
      streamDurationMs: stream.effectiveDurationMs,
      recordDurationMs: record?.durationMs,
      recordDurationSeconds: record?.track.durationSeconds,
      entryDurationSeconds: track.durationSeconds,
      allowEntryFallback: record == null,
    );
    final cached = _activeStreamInfo;
    if (_canReuseStream(
      cached,
      videoId: track.videoId,
      stale: _audioStreamStale,
      remainingMs: state.durationMs - currentPlaybackPositionMs,
    )) {
      try {
        final selected = _selectPlaybackUrls(
          cached!,
          explicitFallback: _activeFallbackUrl,
        );
        if (selected.url.isNotEmpty) {
          return (
            url: selected.url,
            fallbackUrl: selected.fallbackUrl,
            stream: cached,
            duration: durationFor(cached),
          );
        }
      } catch (_) {
        // Resolve fresh below, which surfaces the same failure.
      }
    }
    final request = _StreamAcquisition(
      generation: generation,
      track: track,
      positionMs: 0,
      autoPlay: false,
      anonymousOnly: false,
      resuming: false,
    );
    unawaited(handoff.token.whenCancel.then((_) => request.cancel()));
    final stream = (await _resolvePlaybackStream(request))?.stream;
    if (stream == null || handoff.hasEnded) return null;
    final selected = _selectPlaybackUrls(
      stream,
      explicitFallback: _activeFallbackUrl,
    );
    return (
      url: selected.url,
      fallbackUrl: selected.fallbackUrl,
      stream: stream,
      duration: durationFor(stream),
    );
  }

  Future<void> _commitToAudio(
    MediaHandoff handoff,
    int generation,
    YtmTrack track,
    _PreparedAudio audio,
  ) async {
    handoff.committing = true;
    handoff.stopWatching();
    if (!_isCurrentHandoff(handoff, generation)) return;
    final songPosMs = handoff.preparedPositionMs;
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(
      _BackgroundVideoResumeBlockReason.trackOrModeChanged,
    );
    _flushHistorySegment(endMs: _currentHistoryPositionMs());
    _stopEndWatch();

    _mediaSwitchSuppressCount++;
    try {
      try {
        await _pauseVideo();
      } catch (_) {}
      if (!_isCurrentHandoff(handoff, generation)) return;
      // A video recovery still running must not come back.
      _activeCancelToken?.cancel('switch_to_audio');
      _activeCancelToken = CancelToken();
      _videoRecovery = null;
      _clearExternalMediaSession();
      _audioTrack = track;
      _activeStreamInfo = audio.stream;
      if (audio.stream != null) _audioStreamStale = false;
      _isPlayingOfflineTrack = audio.stream == null;
      _needsStreamReacquire = false;
      _suppressBackendEvents = false;
      _setDiscretePositionMs(songPosMs);
      state = state.copyWith(
        isUsingVideoBackend: false,
        positionMs: songPosMs,
        status: handoff.wantsPlay
            ? PlayerPlaybackStatus.loading
            : PlayerPlaybackStatus.paused,
        isLoadingStream: handoff.wantsPlay,
        clearErrorMessage: true,
      );
      _applyConfirmedDuration(track, audio.duration, keepDisplayWhenNone: true);
      _syncBufferedPositionFromActiveBackend();
    } finally {
      _mediaSwitchSuppressCount--;
    }

    final startsPlaying = handoff.wantsPlay;
    _closeHandoff(handoff);
    if (startsPlaying) {
      _awaitingInitialPlayback = true;
      _startingAfterHandoffGeneration = generation;
      _playbackStartRetries = 0;
      _schedulePlaybackStartCheck(generation);
      try {
        await _backend.play();
      } catch (_) {
        if (ref.mounted &&
            generation == _playbackGeneration &&
            _canReacquireAfterEngineError) {
          unawaited(
            _reacquireStream(
              anonymousOnly: true,
              engineError: const AppMessage(
                AppMessageKind.audioLoadOrPlaybackFailed,
              ),
            ),
          );
        }
      }
    } else {
      _awaitingInitialPlayback = false;
    }
    await _releasePreparedVideo();
  }

  /// Stops the video first and then acquires the song like a new playback.
  Future<void> _stopVideoAndStartAudio({
    required int generation,
    required YtmTrackPairing? pairing,
    bool? autoPlay,
  }) async {
    if (!state.isUsingVideoBackend || _stationOwnsBackend) return;
    final switchGen = ++_mediaSwitchGeneration;
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(
      _BackgroundVideoResumeBlockReason.trackOrModeChanged,
    );

    final wasPlaying =
        autoPlay ?? (state.isPlaying || _awaitingInitialPlayback);
    final currentVideoPos = _videoBackend.currentPositionMs > 0
        ? _videoBackend.currentPositionMs
        : _lastKnownPositionMs;
    final songPos =
        (pairing != null && pairing.kind == YtmTrackMediaKind.paired)
        ? pairing.toSongPositionMs(currentVideoPos)
        : currentVideoPos;

    _flushHistorySegment(endMs: songPos);
    _stopEndWatch();

    YtmTrack? targetTrack;
    _mediaSwitchSuppressCount++;
    try {
      try {
        await _pauseVideo();
      } catch (_) {}
      try {
        await _videoBackend.stop();
      } catch (_) {}
      _clearExternalMediaSession();
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          switchGen != _mediaSwitchGeneration) {
        return;
      }

      targetTrack = pairing?.canonicalTrack ?? state.currentTrack;
      if (targetTrack == null) {
        state = state.copyWith(isUsingVideoBackend: false);
        return;
      }

      _setDiscretePositionMs(songPos);
      _setBufferedPositionImmediate(0);
      state = state.copyWith(
        isUsingVideoBackend: false,
        positionMs: songPos,
        status: wasPlaying
            ? PlayerPlaybackStatus.loading
            : PlayerPlaybackStatus.paused,
        isLoadingStream: wasPlaying,
        clearErrorMessage: true,
      );
    } finally {
      _mediaSwitchSuppressCount--;
    }

    final cancelToken = CancelToken();
    _activeCancelToken?.cancel('switch_to_audio');
    _activeCancelToken = cancelToken;
    await _resolveAndStartAudio(
      generation: generation,
      track: targetTrack,
      overrideStreamUrl: _activeOverrideUrl,
      fallbackStreamUrl: _activeFallbackUrl,
      cancelToken: cancelToken,
      initialPositionMs: songPos,
      autoPlay: wasPlaying,
    );
  }

  /// 音が出始めた時点で、YouTube Music の再生履歴へ 1 再生 1 回だけ記録する
  /// （実際に聴いた時間は区間ごとに [_flushHistorySegment] で報告する）。
  /// ログイン中・設定オンのときのみ。ダウンロード済み音源の流用再生は、
  /// オンライン確認が取れたときだけ記録し、オフライン時は見送る
  /// （後送りはしない）。同じ再生の一時停止・再開・ストリーム再取得では
  /// 記録しない（リピート再生は新しい再生として記録される）。失敗しても再生には影響させない。
  void _maybeRecordPlaybackHistory() {
    if (_historyRecordedGeneration == _playbackGeneration) {
      // オンライン確認で見送った再生がストリーミングへ切り替わったら、
      // その世代だけ記録判定をやり直す。
      if (_historySkippedOfflineGeneration == _playbackGeneration &&
          !_isPlayingOfflineTrack &&
          _activeOverrideUrl == null &&
          state.currentTrack != null) {
        _historyRecordedGeneration = -1;
        _historySkippedOfflineGeneration = -1;
      } else {
        return;
      }
    }
    final track = state.currentTrack;
    // ローカル音源を直接指定した再生（デモ等）は対象外。
    if (track == null || _activeOverrideUrl != null) {
      return;
    }
    final generation = _playbackGeneration;
    _historyRecordedGeneration = generation;
    _historySkippedOfflineGeneration = -1;
    final isOfflineTrack = _isPlayingOfflineTrack;
    final epoch = _historyAttemptEpoch;
    // 認証スコープは await より前に同期的に捕捉する。
    final startScope = ref.read(authControllerProvider).feedCacheScope;
    final checkOnline = ref.read(onlineCheckerProvider);
    // ログイン状態はクライアント側で確認する（未ログインなら null）。
    final api = _api;
    final settings = ref.read(playbackHistoryProvider.notifier);
    final initialCanonicalId =
        state.canonicalCurrentTrack?.videoId ?? track.videoId;
    final omvPairingCompleter =
        (track.isOfficialMusicVideo &&
            _pairingGeneration == generation &&
            _pairingCompleter != null &&
            !_pairingCompleter!.isCompleted)
        ? _pairingCompleter
        : null;
    _historySession = () async {
      try {
        if (!await settings.isEnabledAfterLoad()) return null;
        if (epoch != _historyAttemptEpoch || !ref.mounted) return null;
        if (isOfflineTrack) {
          var online = false;
          try {
            online = await checkOnline();
          } catch (_) {
            online = false;
          }
          if (!online) {
            if (epoch == _historyAttemptEpoch &&
                generation == _playbackGeneration) {
              if (!_isPlayingOfflineTrack &&
                  _activeOverrideUrl == null &&
                  state.isPlaying) {
                // 確認中にストリーミングへ回復していたら、その場で
                // ストリーミング記録として判定し直す。
                _historyRecordedGeneration = -1;
                _maybeRecordPlaybackHistory();
              } else {
                _historySkippedOfflineGeneration = generation;
              }
            }
            return null;
          }
        }
        if (epoch != _historyAttemptEpoch || !ref.mounted) return null;
        if (!ref.read(playbackHistoryProvider)) return null;
        // 開始時点で署名済み（guest 以外）だった場合のスコープ変化
        // （ログアウト・アカウント切替）だけを弾く。認証読み込み完了や
        // 新規ログイン（guest から署名済み）は見送らない。
        final scopeNow = ref.read(authControllerProvider).feedCacheScope;
        if (startScope != 'guest' && scopeNow != startScope) return null;

        var historyVideoId = initialCanonicalId;
        if (omvPairingCompleter != null) {
          YtmTrackPairing? resolvedPairing;
          try {
            resolvedPairing = await omvPairingCompleter.future.timeout(
              const Duration(seconds: 2),
              onTimeout: () => null,
            );
          } catch (_) {
            resolvedPairing = null;
          }
          if (epoch != _historyAttemptEpoch || !ref.mounted) return null;
          if (!ref.read(playbackHistoryProvider)) return null;
          final scopeAfter = ref.read(authControllerProvider).feedCacheScope;
          if (startScope != 'guest' && scopeAfter != startScope) return null;
          if (resolvedPairing != null &&
              resolvedPairing.canonicalTrack.videoId.isNotEmpty) {
            historyVideoId = resolvedPairing.canonicalTrack.videoId;
          }
        }

        return await api.startPlaybackHistory(historyVideoId);
      } catch (_) {
        return null;
      }
    }();
  }

  /// いま聴いている区間を終え、実際に聴いた区間（曲内の位置）を報告する。
  /// 一時停止・停止・曲の終了・シーク・曲の切り替えで呼ぶ。0.5 秒未満の
  /// 区間は報告しない。
  void _flushHistorySegment({int? endMs}) {
    final startMs = _historySegmentStartMs;
    _historySegmentStartMs = null;
    final session = _historySession;
    if (startMs == null || session == null) return;
    final end = endMs ?? _currentHistoryPositionMs();
    if (end - startMs < 500) return;
    final api = _api;
    unawaited(() async {
      try {
        final resolved = await session;
        if (resolved == null) return;
        await api.reportPlaybackWatchTime(
          resolved,
          startSeconds: startMs / 1000,
          endSeconds: end / 1000,
        );
      } catch (_) {}
    }());
  }

  /// 曲の切り替え・破棄の前に、残りの区間を報告してセッションを閉じる。
  void _endHistorySession({int? endMs}) {
    _flushHistorySegment(endMs: endMs);
    _historySession = null;
  }

  /// 同じ曲を最初から聴き直す（1 曲リピート・終了後の再生）ときは、
  /// 新しい再生として記録し直す。
  void _restartHistoryForReplay() {
    _endHistorySession();
    _historyRecordedGeneration = -1;
    _historySkippedOfflineGeneration = -1;
    _historyAttemptEpoch++;
  }

  /// ログアウト・記録オフでは、報告せずにセッションを捨てる（古い認証情報で
  /// 送らない）。
  void _dropHistorySession() {
    _historySegmentStartMs = null;
    _historySession = null;
    _historyAttemptEpoch++;
  }

  /// Re-acquires the video stream once. If that fails, continues with the
  /// audio of the song, which then persists like any other acquisition.
  ///
  /// Starts nothing when playback is no longer wanted by the time it is ready.
  /// [skipVideoRetry] goes to the audio right away.
  Future<void> _recoverVideoStream({
    bool afterStall = false,
    bool skipVideoRetry = false,
  }) async {
    if (!ref.mounted) return;
    final handoff = _handoff;
    if (handoff != null && !handoff.toVideo) {
      // The song is about to take over; no new video is needed.
      handoff
        ..activeFailed = true
        ..wantsPlay = true;
      return;
    }
    final track = state.currentTrack;
    if (track == null || !track.isPlayable || _recoveringStream) {
      return;
    }
    final recovery = _videoRecovery = Object();
    _stopEndWatch();
    _stopVideoStallWatch();
    // 取り直しの無音時間を聴いた時間に含めない（再開後の playing で再開）。
    _flushHistorySegment();
    _isPlayingOfflineTrack = false;
    if (!afterStall) _streamRecoveryAttempts += 1;
    final generation = _playbackGeneration;
    final resumePos = currentPlaybackPositionMs > 0
        ? currentPlaybackPositionMs
        : _lastKnownPositionMs;
    // Switching to video cancelled the previous token.
    final cancelToken = CancelToken();
    _activeCancelToken?.cancel('superseded');
    _activeCancelToken = cancelToken;
    bool isCurrent() =>
        ref.mounted &&
        generation == _playbackGeneration &&
        identical(_activeCancelToken, cancelToken);

    void endRecovery() {
      if (identical(_videoRecovery, recovery)) _videoRecovery = null;
    }

    final pairing = state.currentPairing;
    final videoId =
        pairing?.playbackVideoIdFor(PlayerMediaMode.video) ?? track.videoId;
    try {
      state = state.copyWith(
        status: PlayerPlaybackStatus.loading,
        isLoadingStream: true,
        clearErrorMessage: true,
      );
      // Neither the request nor the player has to answer.
      var gaveUp = false;
      final reloadToken = CancelToken();
      unawaited(
        cancelToken.whenCancel.then((_) => reloadToken.cancel('superseded')),
      );
      final ready =
          !skipVideoRetry &&
          await _reloadVideo(
            videoId,
            resumePos,
            reloadToken,
            isCurrent: () => !gaveUp && isCurrent(),
          ).timeout(
            MediaHandoff.loadTimeout,
            onTimeout: () {
              gaveUp = true;
              reloadToken.cancel('timeout');
              return false;
            },
          );
      if (!isCurrent()) return endRecovery();
      if (ready) {
        endRecovery();
        _suppressBackendEvents = false;
        _syncBufferedPositionFromActiveBackend();
        if (!_videoPlaybackWanted) {
          _awaitingInitialPlayback = false;
          state = state.copyWith(
            status: PlayerPlaybackStatus.paused,
            isLoadingStream: false,
          );
          return;
        }
        if (!_isAppForeground) {
          _latchBackgroundVideoResume();
        }
        await _playVideo();
        return;
      }
    } catch (_) {
      // Fall through to audio fallback below.
    } finally {
      if (isCurrent()) _suppressBackendEvents = false;
    }
    if (!isCurrent()) return endRecovery();
    _videoFailedGeneration = generation;
    _backend.cancelPendingInterruptionResume();
    _blockBackgroundVideoResume(_BackgroundVideoResumeBlockReason.videoError);
    final songPos =
        (pairing != null && pairing.kind == YtmTrackMediaKind.paired)
        ? pairing.toSongPositionMs(resumePos)
        : resumePos;
    _suppressBackendEvents = true;
    try {
      await _videoBackend.stop();
    } catch (_) {}
    // Until here a press on play or pause is about the recovery.
    endRecovery();
    if (!isCurrent()) return;
    _clearExternalMediaSession();
    final plays = _videoPlaybackWanted;
    _dropVideoPlaybackIntent();
    _setDiscretePositionMs(songPos);
    _setBufferedPositionImmediate(0);
    state = state.copyWith(
      isUsingVideoBackend: false,
      activeMediaMode: PlayerMediaMode.song,
      positionMs: songPos,
      status: plays
          ? PlayerPlaybackStatus.loading
          : PlayerPlaybackStatus.paused,
      isLoadingStream: plays,
      clearErrorMessage: true,
    );
    await _resolveAndStartAudio(
      generation: generation,
      track: pairing?.canonicalTrack ?? track,
      overrideStreamUrl: _activeOverrideUrl,
      fallbackStreamUrl: _activeFallbackUrl,
      cancelToken: cancelToken,
      initialPositionMs: songPos,
      autoPlay: plays,
    );
  }

  /// Fetches and loads the video again. False when there is none, or when
  /// nobody waits for it anymore.
  Future<bool> _reloadVideo(
    String videoId,
    int positionMs,
    CancelToken cancelToken, {
    required bool Function() isCurrent,
  }) async {
    final refreshed = await _videoStreamApi?.resolveVideoStream(
      videoId,
      cancelToken: cancelToken,
    );
    if (!isCurrent() || refreshed == null || !refreshed.hasVideo) return false;
    _suppressBackendEvents = true;
    await _videoBackend.setVolume(_effectiveVideoVolume);
    await _videoBackend.setSpeed(ref.read(playbackSpeedProvider));
    await _videoBackend.setPreferredMaxHeight(
      ref.read(videoQualityProvider).maxHeight,
      applyNow: false,
    );
    await _videoBackend.setReducedQuality(!state.isVideoSurfaceVisible);
    if (!isCurrent()) return false;
    await _videoBackend.setVideoSource(
      url: refreshed.url,
      headers: refreshed.headers,
      initialPositionMs: positionMs,
      fallbackUrl: refreshed.fallbackUrl,
      isLive: refreshed.isLive,
    );
    if (!isCurrent()) return false;
    _activeVideoStreamInfo = refreshed;
    _videoStreamStale = false;
    return true;
  }

  /// 曲の終了を 1 回だけ処理する（プレイヤーの合図と見張りの共通入口）。
  void _onTrackCompleted({required String source}) {
    if (_completionHandledGeneration == _playbackGeneration) return;
    _completionHandledGeneration = _playbackGeneration;
    _stopEndWatch();
    _dropVideoPlaybackIntent();
    // 実位置を優先し、取れない（0 や曲長超え）ときだけ曲長で閉じる。
    final pos = currentPlaybackPositionMs;
    final duration = state.durationMs;
    final clampedPos = pos > 0 && (duration <= 0 || pos <= duration)
        ? pos
        : (duration > 0 ? duration : null);
    _flushHistorySegment(
      endMs: clampedPos != null ? _currentHistoryPositionMs(clampedPos) : null,
    );
    // 実機 A/B で、自然な完了か見張りの超過型・停止型かを判別できる形にする。
    final completedType = switch (source) {
      'watch-overrun' => 'overrun',
      'watch' || 'watch-offline-stall' => 'stall',
      _ => 'completed',
    };
    DeviceLog.write(
      'player',
      'track completed source=$source type=$completedType pos=$pos '
          'dur=$duration confirmedMs=${_confirmedDuration.durationMs} '
          'offline=$_isPlayingOfflineTrack',
    );
    if (state.sleepTimerAtTrackEnd) {
      clearSleepTimer();
      _blockBackgroundVideoResume(
        _BackgroundVideoResumeBlockReason.sleepTimerPaused,
      );
      _backend.cancelPendingInterruptionResume();
      unawaited(_pauseActiveBackend());
      state = state.copyWith(status: PlayerPlaybackStatus.paused);
      if (state.isUsingVideoBackend) {
        unawaited(
          _syncExternalMediaSession(
            force: true,
            statusOverride: PlayerPlaybackStatus.paused,
          ),
        );
      }
      return;
    }
    _blockBackgroundVideoResume(
      _BackgroundVideoResumeBlockReason.trackCompleted,
    );
    unawaited(_handleTrackCompleted());
  }

  void _startEndWatch() {
    // TV は終了を自分で知らせる。
    if (_casting) return;
    if (_endWatchTimer != null) return;
    _endWatchLastPositionMs = -1;
    _endWatchStallTicks = 0;
    _endWatchTimer = Timer.periodic(endWatchInterval, (_) => _checkEndWatch());
  }

  void _stopEndWatch() {
    _endWatchTimer?.cancel();
    _endWatchTimer = null;
    _endWatchStallTicks = 0;
  }

  /// 再生中（または再生開始後のバッファ待ち）なのに終わり際で位置が
  /// 進まなければ、終了の合図が来なくても終わったものとして次へ進める。
  void _checkEndWatch() {
    if (!ref.mounted ||
        _isSuppressingBackendEvents ||
        _recoveringStream ||
        _awaitingInitialPlayback) {
      return;
    }
    if (_completionHandledGeneration == _playbackGeneration) return;
    final watchableStatus =
        state.status == PlayerPlaybackStatus.playing ||
        state.status == PlayerPlaybackStatus.loading;
    if (!watchableStatus) return;
    final duration = state.durationMs;
    if (duration <= 0) return;
    final pos = currentPlaybackPositionMs;
    // 超過型: 確定尺を超えて位置が進み続ける場合は、無音後半を待たずに
    // 次へ進める。許容は出所で変え、確定尺が無ければ判定しない。
    final overrunTolerance = _confirmedDuration.overrunToleranceMs;
    if (overrunTolerance != null &&
        pos >= _confirmedDuration.durationMs + overrunTolerance) {
      // 無音の起算は確定尺を位置が超えた時点。silenceMs はその超過量で、
      // 再生速度 1 倍では実音声終了からの無音時間の目安になる。
      DeviceLog.write(
        'player',
        'end detected type=overrun origin=confirmed-duration '
            'silenceMs=${pos - _confirmedDuration.durationMs} '
            'pos=$pos dur=$duration '
            'confirmedMs=${_confirmedDuration.durationMs} '
            'toleranceMs=$overrunTolerance '
            'source=${_confirmedDuration.source.name} '
            'status=${state.status.name} offline=$_isPlayingOfflineTrack',
      );
      _onTrackCompleted(source: 'watch-overrun');
      return;
    }
    final nearEnd = pos >= duration - _endWatchMarginMs;
    final stalled =
        _endWatchLastPositionMs >= 0 && pos - _endWatchLastPositionMs < 200;
    _endWatchLastPositionMs = pos;
    // ダウンロード済み曲はローカルファイル再生でバッファ待ちが起きないため、
    // 曲長より手前で位置が止まり続けるのは、実音声がコンテナ／メタデータの
    // 長さより短く終わって終了の合図も来ていない状態とみなす。
    // ストリーミングは通信待ちと区別できないため従来どおり終わり際のみ。
    final offlineStalledMidTrack =
        _isPlayingOfflineTrack && pos > 0 && !nearEnd;
    final confirmedOffline =
        _isPlayingOfflineTrack && _confirmedDuration.hasDuration;
    final seekAt = _lastUserSeekAt;
    final sinceSeek = seekAt == null ? null : clock().difference(seekAt);
    // 利用者シーク直後の読み込みを停止と誤認しない（内部シークは対象外）。
    if (confirmedOffline && sinceSeek != null && sinceSeek < _userSeekGrace) {
      _endWatchStallTicks = 0;
      return;
    }
    if ((nearEnd || offlineStalledMidTrack) && stalled) {
      _endWatchStallTicks++;
    } else {
      _endWatchStallTicks = 0;
    }
    final stallThreshold =
        confirmedOffline &&
            sinceSeek != null &&
            sinceSeek < _userSeekStallWindow
        ? _seekStallSeconds
        : nearEnd
        ? _endWatchStallSeconds
        : confirmedOffline
        ? _offlineConfirmedStallSeconds
        : _offlineStallSeconds;
    if (_endWatchStallTicks >= stallThreshold) {
      // 無音の起算は、利用者シーク起因ならシーク完了時刻、それ以外は
      // 位置停止を数え始めた時点（silenceMs は停止を数えた時間）。
      final seekCompletedAt = _lastUserSeekCompletedAt;
      final seekCaused =
          confirmedOffline &&
          sinceSeek != null &&
          sinceSeek < _userSeekStallWindow &&
          seekCompletedAt != null;
      final silenceMs = seekCaused
          ? clock().difference(seekCompletedAt).inMilliseconds
          : _endWatchStallTicks * endWatchInterval.inMilliseconds;
      DeviceLog.write(
        'player',
        'end detected type=stall '
            'origin=${seekCaused ? 'user-seek-complete' : 'position-stall'} '
            'silenceMs=$silenceMs pos=$pos dur=$duration '
            'confirmedMs=${_confirmedDuration.durationMs} '
            'remainingMs=${duration - pos} nearEnd=$nearEnd '
            'stallTicks=$_endWatchStallTicks thresholdTicks=$stallThreshold '
            'sinceSeekMs=${sinceSeek?.inMilliseconds} '
            'status=${state.status.name} offline=$_isPlayingOfflineTrack',
      );
      _onTrackCompleted(source: nearEnd ? 'watch' : 'watch-offline-stall');
    }
  }

  Future<void> _handleTrackCompleted() async {
    await skipToNext(fromCompletion: true);
  }

  int? _resolveNextIndex({required bool fromCompletion}) {
    final len = state.queue.length;
    if (len == 0) return null;

    final hideExplicit = ref.read(hideExplicitProvider);
    final allowWrap =
        state.repeatMode == PlayerRepeatMode.all || !fromCompletion;

    for (var i = state.currentIndex + 1; i < len; i++) {
      if (!hideExplicit || !state.queue[i].isExplicit) {
        return i;
      }
    }
    if (allowWrap) {
      final upper = hideExplicit ? state.currentIndex : len;
      for (var i = 0; i < upper && i < len; i++) {
        if (!hideExplicit || !state.queue[i].isExplicit) {
          return i;
        }
      }
      if (!hideExplicit) return 0;
    }
    return null;
  }

  List<YtmTrack> _buildInitialQueue(
    YtmTrack track, {
    List<YtmTrack>? explicitQueue,
  }) {
    if (explicitQueue == null || explicitQueue.isEmpty) {
      return [track];
    }
    if (!explicitQueue.any((t) => t.videoId == track.videoId)) {
      return [track, ...explicitQueue];
    }
    return explicitQueue;
  }

  /// 再生中の曲にアーティスト・アルバムの ID が無ければ、watch-next の
  /// 結果（同じ曲の項目）から補う（移動の入口で使う）。
  void _enrichCurrentTrackRefs(List<YtmTrack> watchQueue, String videoId) {
    final current = state.currentTrack;
    if (current == null || current.videoId != videoId) return;
    final needsArtists = !current.artists.any((a) => a.hasPage);
    final needsAlbum =
        current.albumBrowseId == null || (current.album?.isEmpty ?? true);
    if (!needsArtists && !needsAlbum) return;
    final source = watchQueue.where((t) => t.videoId == videoId).firstOrNull;
    if (source == null) return;
    final enriched = current.copyWith(
      artists: needsArtists && source.artists.isNotEmpty
          ? source.artists
          : null,
      albumBrowseId: current.albumBrowseId == null
          ? source.albumBrowseId
          : null,
      album: (current.album?.isEmpty ?? true) && source.albumBrowseId != null
          ? source.album
          : null,
      albumVerified:
          (current.album?.isEmpty ?? true) &&
              source.albumBrowseId != null &&
              source.album != null
          ? source.albumVerified
          : null,
    );
    if (enriched == current) return;
    final queue = [...state.queue];
    queue[state.currentIndex] = enriched;
    // 端末の履歴にも残し、次回起動後の移動で補完の通信を省く。
    final local = state.localRecentTracks;
    final recentIndex = local.indexWhere((t) => t.videoId == videoId);
    if (recentIndex >= 0) {
      final updatedLocal = [...local]..[recentIndex] = enriched;
      state = state.copyWith(
        queue: queue,
        localRecentTracks: updatedLocal,
        recentTracks: _mergedRecent(updatedLocal),
      );
      unawaited(_saveRecentTracks());
    } else {
      state = state.copyWith(queue: queue);
    }
  }

  /// 端末内の履歴の先頭に [track] を加え、再生時刻を記録する。
  List<YtmTrack> _prependRecentTrack(YtmTrack track) {
    final updated = [
      track,
      for (final existing in state.localRecentTracks)
        if (existing.videoId != track.videoId) existing,
    ].take(_maxRecentTracks).toList(growable: false);
    _recentPlayedAtMs = _prunePlayedAt({
      ..._recentPlayedAtMs,
      track.videoId: clock().millisecondsSinceEpoch,
    }, updated);
    _publishRecentPriority(updated);
    if (_historyRemovals.dropVideo(track.videoId)) {
      unawaited(_saveHistoryRemovals());
    }
    ref.read(historyRemovedIdsProvider.notifier).remove(track.videoId);
    ref.read(quickAccessHiddenProvider.notifier).onSongPlayed(track.videoId);
    return updated;
  }

  /// Removes [videoId] from the recently played songs of this device and, when
  /// signed in, from the account watch history. Downloads are kept.
  ///
  /// The song disappears at once. When the account history refuses, it is put
  /// back and the result is false.
  Future<bool> removeFromHistory(String videoId) async {
    // The saved play times decide whether a late entry has to be expected.
    await _persistedDataLoaded;
    if (!ref.mounted) return false;
    final auth = ref.read(authControllerProvider);
    final scope = auth.feedCacheScope;
    final localBefore = state.localRecentTracks;
    final remoteBefore = _remoteHistory;
    final playedAt = _recentPlayedAtMs[videoId];
    final removal = _historyRemovals.begin(
      scope: scope,
      videoId: videoId,
      nowMs: clock().millisecondsSinceEpoch,
      playedAtMs: playedAt,
    );
    List<YtmTrack> without(List<YtmTrack> tracks) => [
      for (final t in tracks)
        if (t.videoId != videoId) t,
    ];
    ref.read(historyRemovedIdsProvider.notifier).add(videoId);
    _hasMutatedRecent = true;
    _recentPlayedAtMs = {..._recentPlayedAtMs}..remove(videoId);
    _remoteHistory = remoteBefore == null ? null : without(remoteBefore);
    state = state.copyWith(localRecentTracks: without(localBefore));
    _applyMergedRecent();
    unawaited(_saveRecentTracks());

    if (!auth.isSignedIn || isWebRuntime) {
      _historyRemovals.drop(removal);
      return true;
    }
    final removed = await _removeFromAccountHistory(videoId);
    if (!ref.mounted) return removed;
    if (removed) {
      _historyRemovals.complete(removal, clock().millisecondsSinceEpoch);
      unawaited(_saveHistoryRemovals());
      return true;
    }
    // Played or removed again meanwhile: that is newer.
    if (!_historyRemovals.isCurrent(removal)) return false;
    _historyRemovals.drop(removal);
    ref.read(historyRemovedIdsProvider.notifier).remove(videoId);
    final local = localBefore.where((t) => t.videoId == videoId).firstOrNull;
    if (local != null) {
      if (playedAt != null) {
        _recentPlayedAtMs = {..._recentPlayedAtMs, videoId: playedAt};
      }
      state = state.copyWith(
        localRecentTracks: reinsertTrack(
          current: state.localRecentTracks,
          before: localBefore,
          track: local,
        ),
      );
      unawaited(_saveRecentTracks());
    }
    final remote = remoteBefore?.where((t) => t.videoId == videoId).firstOrNull;
    final remoteNow = _remoteHistory;
    if (remote != null &&
        remoteNow != null &&
        ref.read(authControllerProvider).feedCacheScope == scope) {
      _remoteHistory = reinsertTrack(
        current: remoteNow,
        before: remoteBefore!,
        track: remote,
      );
    }
    _applyMergedRecent();
    return false;
  }

  Future<bool> _removeFromAccountHistory(String videoId) async {
    final api = _api;
    if (api is! YtmFeedbackApi) return false;
    try {
      final removed = await (api as YtmFeedbackApi).removeFromPlaybackHistory(
        videoId,
      );
      if (removed != true) DeviceLog.write('history', 'remove rejected');
      return removed ?? false;
    } catch (e) {
      final kind = e is DioException ? e.type.name : e.runtimeType.toString();
      DeviceLog.write('history', 'remove failed kind=$kind');
      return false;
    }
  }

  /// メタデータ補完の優先対象として最近再生の曲 ID を公開する。
  void _publishRecentPriority(List<YtmTrack> recent) {
    try {
      ref.read(durationBackfillPriorityProvider.notifier).setRecentIds([
        for (final t in recent) t.videoId,
      ]);
    } catch (_) {}
  }

  Map<String, ResolvedDuration> _recordDurationsById(
    List<DownloadedTrackRecord> records,
  ) => {
    for (final record in records)
      record.videoId: resolveDuration(
        recordDurationMs: record.durationMs,
        recordDurationSeconds: record.track.durationSeconds,
        allowEntryFallback: false,
      ),
  };

  /// すでに汚染された端末内最近再生と公式履歴表示の尺を、ダウンロード
  /// 記録と照合できる曲だけ記録側の値へ上書きする（冪等）。記録と
  /// 照合できない曲の尺は消さない。公式履歴自体は書き換えない。
  Future<void> _cleanRecentDurationsFromRecords() async {
    final generation = ++_recentCleanGeneration;
    try {
      final records = await _offlineStore.listRecords();
      if (!ref.mounted || generation != _recentCleanGeneration) return;
      final byId = _recordDurationsById(records);
      final nextLocal = applyRecordDurations(state.localRecentTracks, byId);
      final remote = _remoteHistory;
      final nextRemote = remote == null
          ? null
          : applyRecordDurations(remote, byId);
      final localChanged = !trackListsEqual(nextLocal, state.localRecentTracks);
      final remoteChanged =
          remote != null && !trackListsEqual(nextRemote!, remote);
      if (!localChanged && !remoteChanged) return;
      if (remoteChanged) _remoteHistory = nextRemote;
      state = state.copyWith(
        localRecentTracks: nextLocal,
        recentTracks: _mergedRecent(nextLocal),
      );
      if (localChanged) {
        unawaited(_saveRecentTracks());
      }
    } catch (_) {
      // 記録が読めない環境では表示を保つ
    }
  }

  List<YtmTrack> _mergedRecent(List<YtmTrack> local) => mergeRecentTracks(
    local: local,
    playedAtMs: _recentPlayedAtMs,
    remote: _remoteHistory,
    remoteFetchedAtMs: _remoteHistoryFetchedAtMs,
    recordingEnabled: ref.read(playbackHistoryProvider),
    nowMs: clock().millisecondsSinceEpoch,
  );

  static Map<String, int> _prunePlayedAt(
    Map<String, int> playedAt,
    List<YtmTrack> local,
  ) {
    final keep = {for (final t in local) t.videoId};
    return {
      for (final e in playedAt.entries)
        if (keep.contains(e.key)) e.key: e.value,
    };
  }

  static Map<String, int> _decodePlayedAt(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is int)
            e.key as String: e.value as int,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Leaves out songs removed from the history and removes the entries that
  /// reached the account only after their removal.
  List<YtmTrack> _withoutRemoved(List<YtmTrack> fetched, int startedAtMs) {
    final result = _historyRemovals.apply(
      scope: ref.read(authControllerProvider).feedCacheScope,
      fetched: fetched,
      startedAtMs: startedAtMs,
    );
    for (final videoId in result.late) {
      unawaited(_removeFromAccountHistory(videoId));
    }
    unawaited(
      ref.read(quickAccessHiddenProvider.notifier).onHistoryFetched([
        for (final t in fetched) t.videoId,
      ], startedAtMs: startedAtMs),
    );
    return result.shown;
  }

  void _applyMergedRecent() {
    final remote = _remoteHistory;
    state = state.copyWith(
      recentTracks: _mergedRecent(state.localRecentTracks),
      remoteHistoryIds: remote == null
          ? const <String>{}
          : {for (final t in remote) t.videoId},
    );
  }

  void _resetRemoteHistory() {
    _remoteHistoryGeneration++;
    _remoteHistoryToken?.cancel('auth changed');
    _remoteHistoryToken = null;
    _remoteHistoryInFlight = null;
    if (_remoteHistory != null) {
      _remoteHistory = null;
      _remoteHistoryFetchedAtMs = null;
      _applyMergedRecent();
    }
  }

  /// アプリが前面に戻った時。前回の試行から一定時間経っていれば取り直す。
  @visibleForTesting
  void handleAppResumed() {
    if (!ref.mounted) return;
    final last = _lastRemoteHistoryAttempt;
    if (last != null &&
        clock().difference(last) < _remoteHistoryResumeInterval) {
      return;
    }
    unawaited(refreshPlaybackHistory());
  }

  /// 公式の再生履歴を取り直して「最近再生した曲」に反映する。
  /// 同時に呼ばれた場合は走っている取得にまとめる。失敗しても表示は保つ。
  Future<void> refreshPlaybackHistory() {
    final inFlight = _remoteHistoryInFlight;
    if (inFlight != null) return inFlight;
    final future = _fetchRemoteHistory();
    _remoteHistoryInFlight = future;
    return future;
  }

  Future<void> _fetchRemoteHistory() async {
    final generation = _remoteHistoryGeneration;
    final token = CancelToken();
    _remoteHistoryToken = token;
    final startedAt = clock();
    _lastRemoteHistoryAttempt = startedAt;
    final stopwatch = Stopwatch()..start();
    try {
      final result = await _api.fetchPlaybackHistory(cancelToken: token);
      // The saved removals have to be known before anything is shown.
      await _persistedDataLoaded;
      if (!ref.mounted || generation != _remoteHistoryGeneration) return;
      _remoteHistory = result == null
          ? null
          : _withoutRemoved(result, startedAt.millisecondsSinceEpoch);
      _remoteHistoryFetchedAtMs = result == null
          ? null
          : startedAt.millisecondsSinceEpoch;
      _applyMergedRecent();
      unawaited(_cleanRecentDurationsFromRecords());
      if (result != null) {
        DeviceLog.write(
          'history',
          'remote fetched count=${result.length} '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
      }
    } catch (e) {
      if (generation != _remoteHistoryGeneration ||
          (e is DioException && CancelToken.isCancel(e))) {
        return;
      }
      final kind = e is DioException ? e.type.name : e.runtimeType.toString();
      DeviceLog.write('history', 'remote fetch failed kind=$kind');
    } finally {
      if (generation == _remoteHistoryGeneration) {
        _remoteHistoryInFlight = null;
        if (identical(_remoteHistoryToken, token)) _remoteHistoryToken = null;
      }
    }
  }
}
