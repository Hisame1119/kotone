import '../../../../core/app_message.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/network/online_status.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../cast/data/cast_audio_backend.dart';
import '../../../cast/domain/cast_models.dart';
import '../../../cast/presentation/cast_providers.dart';
import '../../../settings/presentation/providers/autoplay_provider.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../../settings/presentation/providers/playback_history_provider.dart';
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
import '../../../ytm/data/ytm_innertube_client.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../data/audio_backend.dart';
import '../../domain/duration_resolution.dart';
import '../../domain/player_models.dart';
import '../../domain/recent_history_merge.dart';
import '../providers/playback_owner_provider.dart';
import '../providers/player_providers.dart';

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

/// キュー制御、音声ストリーム解決・自動復帰、歌詞・関連曲連動を担うコントローラ。
class PlayerController extends Notifier<PlayerQueueState> {
  static const String _likedKey = 'ytm_liked_video_ids_v1';
  static const String _recentKey = 'ytm_recent_tracks_v1';
  static const String _recentPlayedAtKey = 'ytm_recent_played_at_v1';
  static const String _searchHistoryKey = 'ytm_search_history_v1';
  static const String _volumeKey = 'ytm_player_volume_v1';
  static const int _maxRecentTracks = 30;
  static const int _maxSearchHistory = 20;

  final Random _random = Random();

  late YtmApiClient _api;
  late AudioBackend _backend;
  late LyricsRepository _lyricsRepository;
  late LyricsTranslationService _translationService;
  late OfflineMediaStore _offlineStore;
  late HiddenLyricsStore _hiddenLyricsStore;

  StreamSubscription<AudioBackendState>? _stateSub;
  StreamSubscription<int>? _positionSub;
  StreamSubscription<void>? _completedSub;
  StreamSubscription<void>? _skipNextSub;
  StreamSubscription<void>? _skipPrevSub;
  StreamSubscription<void>? _pauseRequestedSub;
  StreamSubscription<void>? _playRequestedSub;
  StreamSubscription<CastItemChange>? _castItemSub;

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
  int _playbackGeneration = 0;
  int _lyricsLoadSeq = 0;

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
  int _streamRecoveryAttempts = 0;
  int _lastStatePositionSyncMs = -1000;
  int _expectedDurationMs = 0;

  /// 現在の曲の確定尺と出所（終了見張りの許容・閾値は出所で決める）。
  ResolvedDuration _confirmedDuration = const ResolvedDuration.none();

  /// 利用者が最後にシークした時刻（内部シークでは null に戻す）。
  DateTime? _lastUserSeekAt;

  /// 利用者シークが完了した時刻（診断ログの無音起算用。内部シークでは null）。
  DateTime? _lastUserSeekCompletedAt;

  /// 最近再生の尺掃除の世代（古い掃除結果を捨てる）。
  int _recentCleanGeneration = 0;
  bool _suppressBackendEvents = false;
  bool _awaitingInitialPlayback = false;
  YtmStreamInfo? _activeStreamInfo;
  LyricsFetchOutcome? _rawLyricsOutcome;
  String? _activeOverrideUrl;
  String? _activeFallbackUrl;
  bool _isPlayingOfflineTrack = false;
  bool _recoveringStream = false;
  Timer? _playbackStartWatchdog;
  Timer? _sleepTimer;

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

  /// テスト用の現在時刻。
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  @override
  PlayerQueueState build() {
    _api = ref.watch(ytmInnerTubeClientProvider);
    _backend = ref.watch(audioBackendProvider);
    _tv = ref.watch(castAudioBackendProvider);
    _lyricsRepository = ref.watch(lyricsRepositoryProvider);
    _translationService = ref.watch(lyricsTranslationServiceProvider);
    _offlineStore = ref.watch(offlineMediaStoreProvider);
    _hiddenLyricsStore = ref.watch(hiddenLyricsStoreProvider);

    _bindBackendListeners();
    ref.listen(playbackOwnerProvider, (_, _) => _syncRemotePlayRouting());
    ref.onDispose(_disposeResources);
    unawaited(_loadPersistedData());
    ref.listen(authControllerProvider.select((s) => s.isSignedIn), (_, next) {
      if (!next) _dropHistorySession();
    });
    ref.listen(playbackHistoryProvider, (_, enabled) {
      if (!enabled) _dropHistorySession();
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
      if (prev == null ||
          !identical(prev.queue, next.queue) ||
          prev.currentIndex != next.currentIndex ||
          prev.repeatMode != next.repeatMode ||
          prev.shuffle != next.shuffle ||
          prev.isLoadingRelated != next.isLoadingRelated) {
        _scheduleAutoplaySync();
      }
    });
    ref.listen(
      authControllerProvider.select(
        (s) => (loading: s.isLoading, scope: s.feedCacheScope),
      ),
      (prev, next) {
        if (prev != null && prev.scope != next.scope) {
          // ログアウト・アカウント切り替え: 前の認証の結果は使わない。
          _resetRemoteHistory();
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
      _lifecycleListener = AppLifecycleListener(onResume: handleAppResumed);
    } catch (_) {
      // WidgetsBinding が無い環境（一部の単体テスト）では復帰を監視しない。
      _lifecycleListener = null;
    }

    return const PlayerQueueState();
  }

  void _bindBackendListeners() {
    _stateSub?.cancel();
    _positionSub?.cancel();
    _completedSub?.cancel();
    _skipNextSub?.cancel();
    _skipPrevSub?.cancel();
    _pauseRequestedSub?.cancel();
    _playRequestedSub?.cancel();
    _castItemSub?.cancel();
    _castItemSub = _tv?.itemChanges.listen(_followCastItem);

    _stateSub = _backend.stateStream.listen((backendState) {
      if (!ref.mounted || _suppressBackendEvents || _stationOwnsBackend) {
        return;
      }
      final isError = backendState.status == PlayerPlaybackStatus.error;
      if (backendState.status == PlayerPlaybackStatus.playing || isError) {
        _awaitingInitialPlayback = false;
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
          _historySegmentStartMs ??= _backend.currentPositionMs;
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

      state = state.copyWith(
        status: effectiveStatus,
        isLoadingStream: isLoading,
        durationMs: reconciledDurationMs > 0
            ? reconciledDurationMs
            : state.durationMs,
        errorMessage: isError ? backendState.errorMessage : null,
        clearErrorMessage: !isError,
      );

      // 完了イベントを取りこぼしても、状態が completed なら終了として扱う。
      // 次曲の読み込み中・再生開始前に届く前曲分の completed は捨てる
      // （完了イベント側と同じガード。二重処理は世代ガードで防ぐ）。
      if (backendState.status == PlayerPlaybackStatus.completed &&
          !_awaitingInitialPlayback &&
          state.currentTrack != null) {
        _onTrackCompleted(source: 'state');
      }

      if (isError &&
          !_recoveringStream &&
          _activeOverrideUrl == null &&
          _streamRecoveryAttempts < 1 &&
          state.currentTrack != null) {
        unawaited(_recoverExpiredStream());
      }
    });

    _positionSub = _backend.positionMsStream.listen((posMs) {
      if (!ref.mounted || _suppressBackendEvents || _stationOwnsBackend) {
        return;
      }
      // 長く聴き続けている間も、落ちたときに聴いた時間が失われないよう
      // 一定間隔で区間を区切って報告する（公式 Web も定期的に報告する）。
      final segmentStart = _historySegmentStartMs;
      final lastPos = _historyLastPositionMs;
      _historyLastPositionMs = posMs;
      if (segmentStart != null && lastPos != null && posMs < lastPos - 1500) {
        // ロック画面・通知などアプリ外からの巻き戻し: 直前位置で区切る。
        _flushHistorySegment(endMs: lastPos);
        _historySegmentStartMs = posMs;
      } else if (segmentStart != null &&
          posMs - segmentStart >= _historyReportIntervalMs) {
        _flushHistorySegment(endMs: posMs);
        _historySegmentStartMs = posMs;
      }
      ref.read(playerPositionNotifierProvider).update(posMs);
      if ((posMs - _lastStatePositionSyncMs).abs() >= 250 || posMs == 0) {
        _lastStatePositionSyncMs = posMs;
        state = state.copyWith(positionMs: posMs);
      }
    });

    _completedSub = _backend.completedStream.listen((_) {
      if (!ref.mounted || _suppressBackendEvents || _stationOwnsBackend) {
        return;
      }
      // 次曲の音源差し替え中・再生開始前に届く完了は、前曲の完了の
      // 再発行とみなして捨てる（次曲の終了と誤認して飛ばさない）。
      if (_awaitingInitialPlayback) return;
      _onTrackCompleted(source: 'event');
    });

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
      _playbackStartWatchdog?.cancel();
      _stopEndWatch();
    });

    // OS の再生要求は、曲の音源を読み直す必要があるときだけここへ来る
    // （それ以外はバックエンドが直接再生する）。
    _playRequestedSub = _backend.playRequestedStream.listen((_) {
      if (!ref.mounted || _stationOwnsBackend) return;
      if (_needsAudioReloadAfterStation && !state.isPlaying) {
        unawaited(togglePlayPause());
      }
    });
  }

  /// ステーションが再生エンジンを使っているか。
  bool get _stationOwnsBackend =>
      ref.read(playbackOwnerProvider) == PlaybackOwner.station;

  /// OS の再生要求を外部処理（所有者への振り分け）にするかを反映する。
  void _syncRemotePlayRouting() {
    if (!ref.mounted) return;
    _backend.setRemotePlayHandledExternally(
      _stationOwnsBackend || _needsAudioReloadAfterStation,
    );
  }

  /// 曲の再生を始める前に、ステーションから再生エンジンを取り戻す。
  /// 新しく音源を読み込むので、読み直しの印は落とす。
  void _takeBackendFromStation() {
    _needsAudioReloadAfterStation = false;
    ref.read(playbackOwnerProvider.notifier).set(PlaybackOwner.song);
    _syncRemotePlayRouting();
  }

  /// ステーションへ再生エンジンを譲る。曲は一時停止し、位置・キュー・状態は
  /// 保持する。次に曲を再生するときは音源を決め直して、この位置から再開する。
  Future<void> suspendForStation() async {
    final hadTrack = state.currentTrack != null;
    final position = _backend.currentPositionMs > 0 && !_suppressBackendEvents
        ? _backend.currentPositionMs
        : state.positionMs;
    // 読み込み中の解決・開始確認・終了見張りを止める。
    final oldGeneration = _playbackGeneration;
    final generation = ++_playbackGeneration;
    if (_historyRecordedGeneration == oldGeneration) {
      // 同じ再生の再開では履歴を二重に記録しない。
      _historyRecordedGeneration = generation;
    }
    _activeCancelToken?.cancel('station');
    _activeCancelToken = null;
    _lyricsCancelToken?.cancel('station');
    _lyricsCancelToken = null;
    _playbackStartWatchdog?.cancel();
    _stopEndWatch();
    _awaitingInitialPlayback = false;
    _recoveringStream = false;
    _flushHistorySegment(endMs: position);
    if (state.isPlaying || state.status == PlayerPlaybackStatus.loading) {
      await _backend.pause();
    }
    if (!ref.mounted) return;
    _stationResumePositionMs = position;
    _needsAudioReloadAfterStation = hadTrack;
    _suppressBackendEvents = false;
    if (hadTrack) {
      ref.read(playerPositionNotifierProvider).setImmediate(position);
      _lastStatePositionSyncMs = position;
      state = state.copyWith(
        status: PlayerPlaybackStatus.paused,
        isLoadingStream: false,
        positionMs: position,
        clearErrorMessage: true,
      );
    }
    _syncRemotePlayRouting();
  }

  /// ステーションが使った再生エンジンを曲へ戻した後、曲の音源を決め直して
  /// 保存位置から再生する。
  Future<void> _reloadAfterStation() async {
    final track = state.currentTrack;
    if (track == null || _reloadingAfterStation) return;
    _reloadingAfterStation = true;
    try {
      ref.read(playbackOwnerProvider.notifier).set(PlaybackOwner.song);
      final generation = _playbackGeneration;
      final cancelToken = CancelToken();
      _activeCancelToken?.cancel('superseded');
      _activeCancelToken = cancelToken;
      _streamRecoveryAttempts = 0;
      _suppressBackendEvents = true;
      _awaitingInitialPlayback = true;
      state = state.copyWith(
        status: PlayerPlaybackStatus.loading,
        isLoadingStream: true,
        clearErrorMessage: true,
      );
      await _resolveAndStartAudio(
        generation: generation,
        track: track,
        overrideStreamUrl: _activeOverrideUrl,
        fallbackStreamUrl: _activeFallbackUrl,
        cancelToken: cancelToken,
        initialPositionMs: _stationResumePositionMs,
      );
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
    if (!_stationOwnsBackend) await suspendForStation();
    if (!ref.mounted) return;
    _suppressBackendEvents = true;
    try {
      await _backend.stop();
    } catch (_) {
      // 切断済みの TV は止められない。
    }
    if (!ref.mounted) return;
    select();
    _suppressBackendEvents = false;
    ref.read(playbackOwnerProvider.notifier).set(PlaybackOwner.song);
    _syncRemotePlayRouting();
    if (resume && state.currentTrack != null) await _reloadAfterStation();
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
    _recoveringStream = false;
    _suppressBackendEvents = false;
    _streamRecoveryAttempts = 0;
    _lastUserSeekAt = null;
    _lastUserSeekCompletedAt = null;
    _lastStatePositionSyncMs = 0;
    ref.read(playerPositionNotifierProvider).setImmediate(0);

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
    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;
    _isPlayingOfflineTrack = false;
    _activeOverrideUrl = null;
    _activeFallbackUrl = null;
    _activeStreamInfo = change.item.stream;
    _rawLyricsOutcome = null;
    _confirmedDuration = resolveDuration(
      streamDurationMs: change.item.stream?.effectiveDurationMs,
      entryDurationSeconds: queue[index].durationSeconds,
    );
    _expectedDurationMs = _confirmedDuration.durationMs;
    final track = applyResolvedDuration(queue[index], _confirmedDuration);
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
    _activeCancelToken?.cancel('disposed');
    _lyricsCancelToken?.cancel('disposed');
    await _stateSub?.cancel();
    await _positionSub?.cancel();
    await _completedSub?.cancel();
    await _skipNextSub?.cancel();
    await _skipPrevSub?.cancel();
    await _pauseRequestedSub?.cancel();
    await _playRequestedSub?.cancel();
    await _castItemSub?.cancel();
  }

  Future<void> _loadPersistedData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final liked = prefs.getStringList(_likedKey) ?? const <String>[];
      final history =
          prefs.getStringList(_searchHistoryKey) ?? const <String>[];
      final savedVolume = prefs.getDouble(_volumeKey)?.clamp(0.0, 1.0);
      final rawRecent = prefs.getString(_recentKey);
      final playedAt = _decodePlayedAt(prefs.getString(_recentPlayedAtKey));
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
      }
      state = state.copyWith(
        likedVideoIds: _hasMutatedLikes ? state.likedVideoIds : liked.toSet(),
        searchHistory: mergedHistory,
        localRecentTracks: mergedRecent,
        recentTracks: _mergedRecent(mergedRecent),
        volume: resolvedVolume,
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

  Future<void> _saveSearchHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_searchHistoryKey, state.searchHistory);
    } catch (_) {}
  }

  Future<void> _saveVolume(double volume) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_volumeKey, volume.clamp(0.0, 1.0));
    } catch (_) {}
  }

  /// 指定された楽曲（またはキュー全体）の再生を開始する。
  Future<void> playTrack(
    YtmTrack track, {
    List<YtmTrack>? queue,
    String? overrideStreamUrl,
    String? fallbackStreamUrl,
    bool fetchWatchNextContext = true,
    bool routeLiveToStation = true,
  }) => _playTrack(
    track,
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
  Future<void> _playTrack(
    YtmTrack track, {
    List<YtmTrack>? queue,
    String? overrideStreamUrl,
    String? fallbackStreamUrl,
    bool fetchWatchNextContext = true,
    bool routeLiveToStation = true,
    List<YtmTrack>? autoplayPromoteTracks,
  }) async {
    if (!track.isPlayable && overrideStreamUrl == null) {
      return;
    }
    // 画面から選ばれたライブ配信（ステーション・配信中ライブ）は、曲の
    // 状態・キューに触れずにステーション専用プレイヤーへ渡す。キュー内の
    // 遷移（次へ・前へ・自動再生）では渡さず、現行どおり扱う。
    if (routeLiveToStation && track.isLiveStream && overrideStreamUrl == null) {
      ref.read(stationOpenRequestProvider.notifier).request(track);
      return;
    }
    _takeBackendFromStation();

    _endHistorySession();
    _stopEndWatch();
    final generation = ++_playbackGeneration;
    _activeCancelToken?.cancel('superseded');
    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;
    // 記録の読み取りを待つ間も前曲の完了合図を二重に処理しない。
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = true;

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
    _recoveringStream = false;
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = true;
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
    _lastStatePositionSyncMs = 0;
    ref.read(playerPositionNotifierProvider).setImmediate(0);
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

    // 画面から渡された明示キューにはライブ配信を入れない（キュー内の遷移で
    // 渡し直すキューは、そのまま保つ）。
    final explicitQueue = resolvedQueue == null || !routeLiveToStation
        ? resolvedQueue
        : [
            for (final item in resolvedQueue)
              if (!item.isLiveStream || item.videoId == track.videoId) item,
          ];
    final nextQueue = _buildInitialQueue(
      startTrack,
      explicitQueue: explicitQueue == null || startResolved == null
          ? explicitQueue
          : [
              for (final item in explicitQueue)
                item.videoId == track.videoId
                    ? applyResolvedDuration(item, startResolved)
                    : item,
            ],
    );
    final nextIndex = nextQueue.indexWhere((t) => t.videoId == track.videoId);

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

    state = state.copyWith(
      queue: nextQueue,
      currentIndex: nextIndex >= 0 ? nextIndex : 0,
      autoplayTracks: updatedAutoplayTracks,
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      positionMs: 0,
      durationMs: _confirmedDuration.durationMs,
      clearErrorMessage: true,
      clearLyricsOutcome: true,
      isLoadingLyrics: true,
      relatedShelves: const [],
      isLoadingRelated:
          fetchWatchNextContext &&
          overrideStreamUrl == null &&
          track.isPlayable,
      localRecentTracks: updatedRecent,
      recentTracks: _mergedRecent(updatedRecent),
      resumeCandidateDismissed: false,
    );
    unawaited(_saveRecentTracks());
    if (wasPlaying) {
      await _backend.pause();
      if (!ref.mounted || generation != _playbackGeneration) return;
    }

    await Future.wait([
      _resolveAndStartAudio(
        generation: generation,
        track: startTrack,
        overrideStreamUrl: overrideStreamUrl,
        fallbackStreamUrl: fallbackStreamUrl,
        cancelToken: cancelToken,
        knownRecord: knownRecord,
        recordChecked: recordChecked,
      ),
      _loadLyricsForTrack(
        generation: generation,
        loadSeq: ++_lyricsLoadSeq,
        track: startTrack,
        cancelToken: _resetLyricsCancelToken(),
      ),
      if (fetchWatchNextContext &&
          overrideStreamUrl == null &&
          track.isPlayable)
        _loadWatchNextAndRelated(
          generation: generation,
          track: startTrack,
          preserveExplicitQueue: resolvedQueue != null,
          cancelToken: cancelToken,
        ),
    ]);
  }

  /// ローカルバンドル済みデモ楽曲を全画面プレイヤーで再生する。
  Future<void> playLocalDemo(LoadedLocalDemo demo) async {
    _takeBackendFromStation();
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
    _activeCancelToken?.cancel('superseded');
    _activeCancelToken = CancelToken();
    final demoLyricsLoadSeq = ++_lyricsLoadSeq;
    final demoLyricsToken = _resetLyricsCancelToken();
    _streamRecoveryAttempts = 0;
    _recoveringStream = false;
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = true;
    _expectedDurationMs = 0;
    _confirmedDuration = const ResolvedDuration.none();
    _lastUserSeekAt = null;
    _lastUserSeekCompletedAt = null;
    _activeStreamInfo = null;
    _activeOverrideUrl = demo.manifest.audioPath;
    _activeFallbackUrl = demo.manifest.fallbackAudioPath;
    _lastStatePositionSyncMs = 0;
    ref.read(playerPositionNotifierProvider).setImmediate(0);
    if (state.isPlaying) {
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

    state = state.copyWith(
      queue: [track],
      currentIndex: 0,
      status: PlayerPlaybackStatus.loading,
      isLoadingStream: true,
      positionMs: 0,
      durationMs: lyricsDoc.totalDurationMs,
      clearErrorMessage: true,
      lyricsOutcome: initialOutcome,
      isLoadingLyrics: false,
      relatedShelves: const [],
      isLoadingRelated: false,
      localRecentTracks: localRecent,
      recentTracks: _mergedRecent(localRecent),
      resumeCandidateDismissed: false,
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
    );
  }

  /// 指定されたキューを先頭または指定インデックスから再生する。
  Future<void> playQueue(List<YtmTrack> tracks, {int initialIndex = 0}) async {
    if (tracks.isEmpty) return;
    // 選んだ項目がライブ配信なら、曲のキューに触れずステーションへ渡す。
    final selected = tracks[initialIndex.clamp(0, tracks.length - 1)];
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
    var safeIndex = playable.indexWhere(
      (t) => identical(t, selected) || t.videoId == selected.videoId,
    );
    if (safeIndex < 0) safeIndex = 0;
    await playTrack(playable[safeIndex], queue: playable);
  }

  /// 「次に再生」として現在位置の直後に楽曲を挿入する。
  void enqueueNext(YtmTrack track) {
    if (!track.isPlayable || track.isLiveStream) return;
    if (ref.read(hideExplicitProvider) && track.isExplicit) return;
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return;
    }
    final nextQueue = [...state.queue];
    final insertAt = (state.currentIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insert(insertAt, track);
    state = state.copyWith(queue: nextQueue);
  }

  /// キュー末尾に楽曲を追加する。
  void addToQueue(YtmTrack track) {
    if (!track.isPlayable || track.isLiveStream) return;
    if (ref.read(hideExplicitProvider) && track.isExplicit) return;
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return;
    }
    state = state.copyWith(queue: [...state.queue, track]);
  }

  /// 「次に再生」として複数曲を、順番どおり現在位置の直後に挿入する。
  /// キューが空なら先頭から再生する。
  void enqueueNextAll(List<YtmTrack> tracks) {
    final hideExplicit = ref.read(hideExplicitProvider);
    final playable = [
      for (final t in tracks)
        if (t.isPlayable && !t.isLiveStream && (!hideExplicit || !t.isExplicit))
          t,
    ];
    if (playable.isEmpty) return;
    if (state.queue.isEmpty) {
      unawaited(playQueue(playable));
      return;
    }
    final nextQueue = [...state.queue];
    final insertAt = (state.currentIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insertAll(insertAt, playable);
    state = state.copyWith(queue: nextQueue);
  }

  /// キュー末尾に複数曲を順番どおり追加する。キューが空なら先頭から再生する。
  void addAllToQueue(List<YtmTrack> tracks) {
    final hideExplicit = ref.read(hideExplicitProvider);
    final playable = [
      for (final t in tracks)
        if (t.isPlayable && !t.isLiveStream && (!hideExplicit || !t.isExplicit))
          t,
    ];
    if (playable.isEmpty) return;
    if (state.queue.isEmpty) {
      unawaited(playQueue(playable));
      return;
    }
    state = state.copyWith(queue: [...state.queue, ...playable]);
  }

  /// 現在再生中の楽曲より後のキューを削除する。
  void clearUpcomingQueue() {
    if (state.currentIndex < 0 ||
        state.currentIndex >= state.queue.length - 1) {
      return;
    }
    state = state.copyWith(
      queue: state.queue.sublist(0, state.currentIndex + 1),
    );
  }

  /// キュー内のインデックスを指定して再生する。
  Future<void> playQueueIndex(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    // キュー内の曲を手で選ぶのも手動スキップとして扱う。
    clearSleepTimer();
    final target = state.queue[index];
    await playTrack(
      target,
      queue: state.queue,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
    );
  }

  /// 再生・一時停止を切り替える（ストリーム期限切れ時は自動再解決）。
  Future<void> togglePlayPause() async {
    _userPlaybackActionSerial++;
    if (state.isPlaying) {
      _awaitingInitialPlayback = false;
      _stopEndWatch();
      await _backend.pause();
      return;
    }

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

    if (_activeOverrideUrl == null &&
        (_activeStreamInfo?.isExpired == true ||
            state.status == PlayerPlaybackStatus.error) &&
        state.currentTrack != null) {
      // URL の期限切れだけなら同じ経路（Premium 含む）で取り直す。
      // 再生エラーからの回復のときだけ匿名経路に限定する。
      await _recoverExpiredStream(
        allowPremium: state.status != PlayerPlaybackStatus.error,
      );
      return;
    }

    _awaitingInitialPlayback = true;
    await _backend.play();
  }

  /// [userSeek] が false の内部シーク（頭出し・リピート等）では、終了見張りの
  /// シーク後猶予を適用せず、停止判定の数え直しだけを行う。
  Future<void> seekToMs(int positionMs, {bool userSeek = true}) async {
    _userPlaybackActionSerial++;
    if (_needsAudioReloadAfterStation) {
      // 再生エンジンにはステーションの音源が入っているため触らない。
      // 位置だけ覚えて、次の再生で音源を決め直すときに使う。
      final clamped = positionMs < 0 ? 0 : positionMs;
      _stationResumePositionMs = clamped;
      ref.read(playerPositionNotifierProvider).setImmediate(clamped);
      _lastStatePositionSyncMs = clamped;
      state = state.copyWith(positionMs: clamped);
      return;
    }
    // 頭出し（1 曲リピート・終了後の再生し直し）では、終了の処理をやり直せる
    // ようにする。
    _completionHandledGeneration = -1;
    _endWatchStallTicks = 0;
    _endWatchLastPositionMs = -1;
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
    ref.read(playerPositionNotifierProvider).setImmediate(clamped);
    _lastStatePositionSyncMs = clamped;
    state = state.copyWith(positionMs: clamped);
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
    await _backend.seek(clamped);
    if (userSeek && _lastUserSeekAt == seekStartedAt) {
      _lastUserSeekCompletedAt = clock();
    }
    if (wasListening && state.isPlaying && _historySession != null) {
      _historySegmentStartMs = clamped;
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
    if (!fromCompletion) clearSleepTimer();
    if (state.queue.isEmpty) return;

    if (fromCompletion && state.repeatMode == PlayerRepeatMode.one) {
      // seekToMs が終了処理済み世代を戻すため、直後に届く完了イベント／
      // completed 状態の再発行で二重に再開しないよう、再生開始確認中にする
      // （playing 状態で解除される）。
      _awaitingInitialPlayback = true;
      _restartHistoryForReplay();
      await seekToMs(0, userSeek: false);
      await _backend.play();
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
      // 待つ間に同じ曲を最初から再生し直していたら移らない。プレイヤーの
      // 状態は終了後も曲の長さの通知などで変わるため、利用者の操作で見る。
      if (fromCompletion && userActionMark != _userPlaybackActionSerial) {
        return;
      }
      if (state.autoplayTracks.isNotEmpty && _autoplayEligible()) {
        await playAutoplayIndex(0, fromCompletion: true);
        return;
      }
    }

    final nextIndex = _resolveNextIndex(fromCompletion: fromCompletion);
    if (nextIndex == null) {
      _awaitingInitialPlayback = false;
      await _backend.pause();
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

    await playTrack(
      state.queue[nextIndex],
      queue: state.queue,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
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
  Future<void> playAutoplayIndex(
    int index, {
    bool fromCompletion = false,
  }) async {
    final auto = state.autoplayTracks;
    if (index < 0 || index >= auto.length) return;
    // 自動再生の曲を手で選ぶのも手動スキップ。曲終了からの自動遷移では
    // 時間指定のスリープタイマーを残す。
    if (!fromCompletion) clearSleepTimer();
    final promoteTracks = auto.sublist(0, index + 1);
    await _playTrack(
      promoteTracks.last,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
      autoplayPromoteTracks: promoteTracks,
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

  int _currentPositionForSkipMs() => _backend.currentPositionMs > 0
      ? _backend.currentPositionMs
      : state.positionMs;

  int _previousIndex() {
    final prevIndex = state.currentIndex - 1;
    if (prevIndex >= 0) return prevIndex;
    return state.repeatMode == PlayerRepeatMode.all
        ? state.queue.length - 1
        : 0;
  }

  Future<void> skipToPrevious() async {
    clearSleepTimer();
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

    await playTrack(
      state.queue[prevIndex],
      queue: state.queue,
      fetchWatchNextContext: true,
      routeLiveToStation: false,
    );
  }

  void toggleShuffle() {
    final nextShuffle = !state.shuffle;
    final queue = state.queue;
    if (queue.length <= 1) {
      if (!nextShuffle) _unshuffledQueue = null;
      state = state.copyWith(shuffle: nextShuffle);
      return;
    }

    final currentIdx = state.currentIndex.clamp(0, queue.length - 1);
    final currentTrack = queue[currentIdx];

    if (nextShuffle) {
      _unshuffledQueue = List<YtmTrack>.from(queue);
      final others = <YtmTrack>[
        for (var i = 0; i < queue.length; i++)
          if (i != currentIdx) queue[i],
      ]..shuffle(_random);
      state = state.copyWith(
        queue: [currentTrack, ...others],
        currentIndex: 0,
        shuffle: true,
      );
    } else {
      final original = _unshuffledQueue;
      _unshuffledQueue = null;
      if (original != null && original.isNotEmpty) {
        final remainingById = <String, List<YtmTrack>>{};
        for (final t in queue) {
          remainingById.putIfAbsent(t.videoId, () => []).add(t);
        }
        final restored = <YtmTrack>[];
        for (final t in original) {
          final bucket = remainingById[t.videoId];
          if (bucket != null && bucket.isNotEmpty) {
            restored.add(bucket.removeAt(0));
          }
        }
        for (final bucket in remainingById.values) {
          restored.addAll(bucket);
        }
        final restoredIdx = restored.indexWhere(
          (t) => t.videoId == currentTrack.videoId,
        );
        state = state.copyWith(
          queue: restored,
          currentIndex: restoredIdx >= 0 ? restoredIdx : 0,
          shuffle: false,
        );
      } else {
        state = state.copyWith(shuffle: false);
      }
    }
  }

  void cycleRepeatMode() {
    state = state.copyWith(repeatMode: state.repeatMode.next());
  }

  /// スリープタイマーを時間指定で設定する（再選択で上書き）。
  /// 発火時は一時停止し、キューや再生位置は保持する。
  void setSleepTimer(Duration duration) {
    _sleepTimer?.cancel();
    final endsAt = clock().add(duration);
    state = state.copyWith(
      sleepTimerEndsAt: endsAt,
      sleepTimerAtTrackEnd: false,
    );
    _sleepTimer = Timer(duration, () {
      if (!ref.mounted) return;
      clearSleepTimer();
      unawaited(_backend.pause());
      state = state.copyWith(status: PlayerPlaybackStatus.paused);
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
    clearSleepTimer();
    _stopEndWatch();
    _endHistorySession();
    _playbackGeneration++;
    _activeCancelToken?.cancel('queue cleared');
    _lyricsCancelToken?.cancel('queue cleared');
    _lyricsLoadSeq++;
    _suppressBackendEvents = true;
    _awaitingInitialPlayback = false;
    _confirmedDuration = const ResolvedDuration.none();
    _expectedDurationMs = 0;
    _lastUserSeekAt = null;
    _lastUserSeekCompletedAt = null;
    _unshuffledQueue = null;
    _autoplayGeneration++;
    _autoplayToken?.cancel('queue cleared');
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
      // 履歴は残すが、閉じた直後に再開候補としてミニプレイヤーを
      // 復活させない。次に曲を再生したら通常の候補表示に戻る。
      resumeCandidateDismissed: true,
    );
    ref.read(playerPositionNotifierProvider).setImmediate(0);
    await _backend.stop();
    _suppressBackendEvents = false;
  }

  Future<void> toggleLike(YtmTrack track) async {
    if (track.videoId.isEmpty) return;
    _hasMutatedLikes = true;
    final nextLikes = Set<String>.from(state.likedVideoIds);
    final nowLiked = nextLikes.add(track.videoId);
    if (!nowLiked) {
      nextLikes.remove(track.videoId);
    }
    state = state.copyWith(likedVideoIds: nextLikes);
    await _saveLikes();

    if (ref.mounted && ref.read(authControllerProvider).isSignedIn) {
      unawaited(
        _api
            .setTrackLikeStatus(track.videoId, liked: nowLiked)
            .catchError((_) {}),
      );
    }
  }

  /// アカウント側の「高く評価した音楽」に含まれる曲をローカルのいいね集合へ取り込む。
  ///
  /// YouTube Music 側で付けたいいねはローカル記録に無いため、LM 一覧の取得時に
  /// 和集合でマージする。リモートで外された曲を消すことはしない（取り込み専用）。
  void mergeRemoteLikedVideoIds(Iterable<String> videoIds) {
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
    final track = state.currentTrack;
    if (track == null || !track.isPlayable) return false;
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
    final track = state.currentTrack;
    if (track == null || !track.isPlayable) return;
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
    state = state.copyWith(
      queue: nextQueue,
      localRecentTracks: nextLocal,
      recentTracks: _mergedRecent(nextLocal),
      durationMs: resolved.hasDuration
          ? resolved.durationMs
          : (keepDisplayWhenNone ? state.durationMs : 0),
    );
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
  }) async {
    try {
      String urlToPlay;
      Map<String, String> headers = const {};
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
          // TV へ先に渡した曲なら、調べた結果をそのまま使う。
          final prepared = _casting
              ? ref.read(castStreamCacheProvider).fresh(track.videoId)
              : null;
          final streamInfo =
              prepared ??
              await _api.resolveAudioStream(
                track.videoId,
                cancelToken: cancelToken,
                track: track,
              );
          if (!ref.mounted || generation != _playbackGeneration) return;
          if (streamInfo == null) {
            DeviceLog.write('player', 'stream unavailable');
            _suppressBackendEvents = false;
            _awaitingInitialPlayback = false;
            state = state.copyWith(
              status: PlayerPlaybackStatus.error,
              isLoadingStream: false,
              errorMessage: const AppMessage(AppMessageKind.streamUnavailable),
            );
            return;
          }
          _activeStreamInfo = streamInfo;
          effectiveTrack = await _applyStreamDuration(
            track,
            streamInfo,
            knownRecord: knownRecord,
            recordChecked: recordChecked,
            generation: generation,
          );
          if (!ref.mounted || generation != _playbackGeneration) return;
          final selected = _selectPlaybackUrls(
            streamInfo,
            explicitFallback: fallbackStreamUrl,
          );
          urlToPlay = selected.url;
          effectiveFallback = selected.fallbackUrl;
          headers = streamInfo.headers;
        }
      }

      if (!ref.mounted || generation != _playbackGeneration) return;
      _awaitingInitialPlayback = true;
      await _backend.setVolume(state.volume);
      await _backend.setAudioSource(
        url: urlToPlay,
        track: effectiveTrack,
        headers: headers,
        initialPositionMs: initialPositionMs,
        fallbackUrl: effectiveFallback,
      );
      if (_needsAudioReloadAfterStation && generation == _playbackGeneration) {
        // 曲の音源を読み直せたので、OS の再生要求は再びバックエンドへ任せる。
        _needsAudioReloadAfterStation = false;
        _syncRemotePlayRouting();
      }
      // 音源差し替えが終わるまでイベント抑制を解かない。差し替え前の
      // pause 等で前曲の完了が再発行されても次曲の終了と誤認しない。
      if (generation == _playbackGeneration) {
        _suppressBackendEvents = false;
      }
      await Future<void>.microtask(() {});
      if (!ref.mounted ||
          generation != _playbackGeneration ||
          _recoveringStream ||
          state.status == PlayerPlaybackStatus.error) {
        return;
      }
      _playbackStartRetries = 0;
      _schedulePlaybackStartCheck(generation);
      await _backend.play();
    } on DioException catch (e) {
      if (generation == _playbackGeneration) {
        _suppressBackendEvents = false;
        _awaitingInitialPlayback = false;
      }
      if (e.type == DioExceptionType.cancel ||
          !ref.mounted ||
          generation != _playbackGeneration) {
        return;
      }
      final dioErrorMessage = e.response?.statusCode == 429
          ? const AppMessage(AppMessageKind.rateLimited)
          : switch (e.type) {
              DioExceptionType.connectionTimeout ||
              DioExceptionType.sendTimeout ||
              DioExceptionType.receiveTimeout ||
              DioExceptionType.connectionError => const AppMessage(
                AppMessageKind.networkError,
              ),
              _ => const AppMessage(AppMessageKind.communicationError),
            };
      state = state.copyWith(
        status: PlayerPlaybackStatus.error,
        isLoadingStream: false,
        errorMessage: dioErrorMessage,
      );
    } catch (e) {
      if (generation == _playbackGeneration) {
        _suppressBackendEvents = false;
        _awaitingInitialPlayback = false;
      }
      if (!ref.mounted || generation != _playbackGeneration) return;
      if (_isPlayingOfflineTrack &&
          !_recoveringStream &&
          _streamRecoveryAttempts < 1) {
        _isPlayingOfflineTrack = false;
        unawaited(_recoverExpiredStream());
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
      unawaited(_backend.play());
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
    try {
      await ref
          .read(lyricsSettingsProvider.notifier)
          .loadOffsetForTrack(track.videoId);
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
      }
    }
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
        return await api.startPlaybackHistory(track.videoId);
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
    final end = endMs ?? _backend.currentPositionMs;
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

  /// ストリームを取り直して同じ位置から再開する。
  ///
  /// [allowPremium] が false（既定）の場合は匿名経路で再解決する。
  /// 再生失敗の回復では Premium 経路のストリーム自体が再生できない
  /// 可能性があり、同じ経路で取り直しても回復しないため。
  Future<void> _recoverExpiredStream({bool allowPremium = false}) async {
    if (!ref.mounted) return;
    final track = state.currentTrack;
    if (track == null || !track.isPlayable || _recoveringStream) {
      return;
    }
    _recoveringStream = true;
    _stopEndWatch();
    // 取り直しの無音時間を聴いた時間に含めない（再開後の playing で再開）。
    _flushHistorySegment();
    _isPlayingOfflineTrack = false;
    _streamRecoveryAttempts += 1;
    final generation = _playbackGeneration;
    final resumePos = _backend.currentPositionMs > 0
        ? _backend.currentPositionMs
        : state.positionMs;

    try {
      state = state.copyWith(
        status: PlayerPlaybackStatus.loading,
        isLoadingStream: true,
        clearErrorMessage: true,
      );
      final refreshed = await _api.resolveAudioStream(
        track.videoId,
        cancelToken: _activeCancelToken,
        track: track,
        allowPremium: allowPremium,
      );
      if (!ref.mounted || generation != _playbackGeneration) return;
      if (refreshed == null) {
        state = state.copyWith(
          status: PlayerPlaybackStatus.error,
          isLoadingStream: false,
          errorMessage: const AppMessage(AppMessageKind.streamRefetchFailed),
        );
        return;
      }

      _activeStreamInfo = refreshed;
      if (_casting) {
        ref.read(castStreamCacheProvider).put(track.videoId, refreshed);
      }
      _suppressBackendEvents = true;
      final effectiveTrack = await _applyStreamDuration(
        track,
        refreshed,
        generation: generation,
      );
      if (!ref.mounted || generation != _playbackGeneration) return;
      final selected = _selectPlaybackUrls(
        refreshed,
        explicitFallback: _activeFallbackUrl,
      );
      await _backend.setVolume(state.volume);
      await _backend.setAudioSource(
        url: selected.url,
        track: effectiveTrack,
        headers: refreshed.headers,
        initialPositionMs: resumePos,
        fallbackUrl: selected.fallbackUrl,
      );
      if (generation == _playbackGeneration) {
        _suppressBackendEvents = false;
      }
      if (ref.mounted && generation == _playbackGeneration) {
        await _backend.play();
      }
    } catch (e) {
      if (ref.mounted && generation == _playbackGeneration) {
        state = state.copyWith(
          status: PlayerPlaybackStatus.error,
          isLoadingStream: false,
          errorMessage: const AppMessage(AppMessageKind.streamRefetchFailed),
        );
      }
    } finally {
      _recoveringStream = false;
      if (generation == _playbackGeneration) {
        _suppressBackendEvents = false;
      }
    }
  }

  /// 曲の終了を 1 回だけ処理する（プレイヤーの合図と見張りの共通入口）。
  void _onTrackCompleted({required String source}) {
    if (_completionHandledGeneration == _playbackGeneration) return;
    _completionHandledGeneration = _playbackGeneration;
    _stopEndWatch();
    // 実位置を優先し、取れない（0 や曲長超え）ときだけ曲長で閉じる。
    final pos = _backend.currentPositionMs;
    final duration = state.durationMs;
    _flushHistorySegment(
      endMs: pos > 0 && (duration <= 0 || pos <= duration)
          ? pos
          : (duration > 0 ? duration : null),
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
      unawaited(_backend.pause());
      state = state.copyWith(status: PlayerPlaybackStatus.paused);
      return;
    }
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
        _suppressBackendEvents ||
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
    final pos = _backend.currentPositionMs;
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
    final filtered = [
      for (final t in explicitQueue)
        if (t.isPlayable || t.videoId == track.videoId) t,
    ];
    if (!filtered.any((t) => t.videoId == track.videoId)) {
      return [track, ...filtered];
    }
    return filtered;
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
    return updated;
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
      if (!ref.mounted || generation != _remoteHistoryGeneration) return;
      _remoteHistory = result;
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
