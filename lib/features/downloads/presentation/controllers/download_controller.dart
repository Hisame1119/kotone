import '../../../../core/app_message.dart';

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/network/network_status.dart';
import '../../../../core/network/online_status.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../lyrics/data/providers/lyrics_repository.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../ytm/data/ytm_innertube_client.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../../player/domain/duration_resolution.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../data/offline_media_store.dart';
import '../../domain/download_models.dart';
import '../providers/download_providers.dart';
import '../providers/duration_backfill_providers.dart';

/// ダウンロード済みのバイナリ取得関数（テスト差し替え可能）。
typedef DownloadBytesFetcher =
    Future<({Uint8List bytes, String? contentType})> Function(
      String url, {
      Map<String, String> headers,
      CancelToken? cancelToken,
      void Function(int received, int total)? onReceiveProgress,
    });

/// ジャケット完了を音声開始前に待つ猶予（テストで短縮可能）。
@visibleForTesting
Duration downloadArtworkGraceDuration = const Duration(milliseconds: 1500);

/// ジャケット取得の期限（開始から。テストで短縮可能）。
@visibleForTesting
Duration downloadArtworkDeadlineDuration = const Duration(seconds: 15);

/// ストリーム解決の期限（テストで短縮可能）。
@visibleForTesting
Duration downloadResolveDeadlineDuration = const Duration(seconds: 30);

/// 音声受信の無進捗期限。受信バイト数が増えない状態がこの時間続いたら
/// 失敗にする（コールバックが一度も来ない場合も開始から数える。
/// Content-Length 不明時も同じ基準。テストで短縮可能）。
@visibleForTesting
Duration downloadAudioNoProgressDeadlineDuration = const Duration(seconds: 20);

/// 音声受信全体の上限。少しずつ届く受信を無期限に握らせない
/// （テストで短縮可能）。
@visibleForTesting
Duration downloadAudioOverallDeadlineDuration = const Duration(minutes: 15);

/// Window over which the average speed of an audio transfer is measured
/// (replaceable in tests).
@visibleForTesting
Duration downloadSlowWindowDuration = const Duration(seconds: 60);

/// A transfer averaging less than this over [downloadSlowWindowDuration] is
/// very slow and gives up the slot while other songs can start (#310).
@visibleForTesting
int downloadSlowBytesPerSecond = 16 * 1024;

/// 保存局面がこの時間を超えたら診断ログへ残す（失敗にはしない。
/// テストで短縮可能）。
@visibleForTesting
Duration downloadSaveSlowLogDuration = const Duration(seconds: 60);

/// スマート自動再試行の間隔（最大 3 回。テストで短縮可能）。
@visibleForTesting
List<Duration> downloadSmartRetryDelays = const [
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 15),
];

/// Intervals for re-checking internet reachability while waiting after an
/// offline smart download failure (1, 2, 5, 5... minutes; replaceable in tests).
@visibleForTesting
List<Duration> downloadOfflineProbeDelays = const [
  Duration(minutes: 1),
  Duration(minutes: 2),
  Duration(minutes: 5),
];

/// Clock used for smart retry scheduling (replaceable in tests).
@visibleForTesting
DateTime Function() downloadRetryClock = DateTime.now;

/// オフライン保存（音声・ジャケット・同期歌詞）のキュー・進捗・削除を管理するコントローラ。
/// 歌詞は音声とは別のダウンロード枠で並行に取得する。
class DownloadController extends Notifier<DownloadsState> {
  static const int _maxConcurrent = 1;

  /// Slow interruptions in a row after which the whole connection counts as
  /// slow and transfers run to the end.
  static const int _maxSlowStreak = 3;
  static const String _pendingQueuePrefKey = 'download_pending_queue_v1';
  static const String _pendingLyricsQueuePrefKey =
      'download_pending_lyrics_queue_v1';
  static const String _collectionsPrefKey = 'download_collections_v1';
  static const String _smartSettingsPrefKey = 'smart_download_settings_v1';

  /// 旧版のスマート所有曲の集合（移行時に照合して削除する）。
  static const String _legacySmartTrackIdsPrefKey =
      'smart_download_track_ids_v1';
  static const String _smartExcludedPrefKey =
      'smart_download_excluded_collection_ids_v1';
  static const String _standalonePrefKey = 'downloads_standalone_track_ids_v1';
  static const double _collectionImageSize = 544;
  static const double _thumbImageSize = 120;
  static const int _imageFetchParallelism = 4;
  static const Duration _smartAutoRefreshInterval = Duration(hours: 6);

  /// 旧記録の尺補完を 1 回の実行で試みる上限（失敗も数える）。
  static const int _durationBackfillMaxPerRun = 20;

  /// 旧記録の尺補完の並行数。
  static const int _durationBackfillParallelism = 2;

  late YtmApiClient _api;
  late OfflineMediaStore _store;
  late LyricsRepository _lyricsRepository;
  late DownloadBytesFetcher _fetchBytes;

  final List<YtmTrack> _pendingQueue = <YtmTrack>[];
  final Map<String, CancelToken> _audioTokens = {};
  final Map<String, CancelToken> _artworkTokens = {};
  final Map<String, CancelToken> _lyricsTokens = {};
  final Set<String> _runningIds = {};

  /// 実行中タスクの将来値。割り込み時はキャンセル完了を待ってから
  /// 単曲手動を起動し、同時実行が 2 曲にならないようにする。
  final Map<String, Future<void>> _runningFutures = {};

  /// 割り込みで待機へ戻し、キャンセル完了を待っているスマートの曲 ID。
  final Set<String> _interruptingIds = {};

  /// 割り込み待ちの数。待ち手がいる間はポンプを抑止し、戻した
  /// スマートが単曲手動より先に再起動しないようにする。
  int _interruptWaiters = 0;

  /// 同じ優先度内の投入順を決める通し番号。
  int _nextSequence = 1;
  final List<YtmTrack> _lyricsQueue = <YtmTrack>[];
  final Set<String> _lyricsRunningIds = {};

  /// 曲ごとの世代番号。削除・キャンセル・再ダウンロード開始で進め、
  /// 古い歌詞取得の結果を捨てる。
  final Map<String, int> _lyricsGeneration = {};

  /// 音声保存より先に終わった歌詞の保持（世代番号つき）。
  final Map<String, ({int generation, LyricsFetchOutcome outcome})>
  _heldLyrics = {};
  bool _disposed = false;
  bool _durationBackfillRunning = false;
  bool _lyricsPersistDirty = false;
  final Set<String> _deletedDuringLoad = {};
  final Set<String> _cancelledDuringLoad = {};
  bool _clearedDuringLoad = false;
  bool _queueLoaded = false;
  bool _queuePersistDirty = false;

  /// 読み込み完了前に単曲の印の保存が求められた（合流後に書く）。
  bool _standalonePersistDirty = false;
  Future<void> _persistChain = Future<void>.value();

  /// 保存の記録を変える処理の順番待ち（同時に記録を書き換えない）。
  Future<void> _recordChain = Future<void>.value();

  /// 自動のまとまりの削除・すべて削除で進める番号（更新中の反映を止める）。
  int _smartGeneration = 0;

  /// スマートダウンロードの更新中に削除・取り消しされた曲（反映で入れ直さない）。
  /// 更新を始めるときに空にする。
  final Set<String> _removedDuringSmartRefresh = {};

  /// 認証の読み込み中・未ログインで更新を見送った（ログイン後に改めて試みる）。
  bool _smartRefreshPendingAuth = false;

  /// 起動時の読み込み前に除外リストを消去した（保存済みの除外を戻さない）。
  bool _excludedClearedDuringLoad = false;

  /// Smart downloads were turned off before the saved state was loaded, so the
  /// saved "on" must not win when both are merged.
  bool _smartTurnedOffDuringLoad = false;

  /// Whether the user explicitly changed wifiOnly before saved settings loaded.
  bool _wifiOnlySetDuringLoad = false;

  /// Smart downloads were turned back on while a refresh was still running.
  /// That refresh is outdated, so another one follows when it ends.
  bool _smartRefreshAgain = false;

  /// Latest platform network status from [networkStatusProvider].
  NetworkStatus _networkStatus = NetworkStatus.unsupported;

  /// Set only when [onlineCheckerProvider] confirms no internet reachability
  /// on a smart download failure; cleared only when it confirms reachability.
  bool _internetLost = false;

  /// Running task IDs that observed [NetworkStatus.offline] during execution.
  final Set<String> _sawOfflineDuringRun = {};

  /// Single timer that periodically probes [onlineCheckerProvider] while
  /// [_internetLost] is set and waiting smart work exists.
  Timer? _internetProbeTimer;
  bool _internetProbeInFlight = false;
  bool _internetProbeRerunRequested = false;
  int _internetProbeStep = 0;

  /// スマート再試行待ちの起床タイマー。最も近い再開時刻へ 1 つだけ持つ。
  Timer? _retryWakeTimer;

  /// 手動の待機・実行中に後回しにしたコレクション画像取得のまとまり ID。
  /// 手動キューが空になった時点で再開する（画像を失わない）。
  final Set<String> _deferredCollectionImageIds = {};

  /// Transfers interrupted for being slow since the last one that finished at
  /// or above [downloadSlowBytesPerSecond]. Kept in memory only.
  int _slowStreak = 0;

  /// 削除実行中の曲 ID。削除中に再投入された曲は削除完了まで起動せず、
  /// 削除の後始末で新しい予約・タスクを消さない。
  final Set<String> _deletingIds = {};

  /// 画像を取る作業の番号（まとまりごと）。削除・更新で進める。
  final Map<String, int> _imageJobGen = {};

  /// すべて削除で進める番号（取得中の画像をすべて捨てる）。
  int _imageEpoch = 0;

  /// 記録を変える処理を順番に実行する。中で別の公開関数（鍵を取るもの）を
  /// 呼ばないこと（待ち合わせで止まるため）。
  Future<T> _withRecordLock<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _recordChain = _recordChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  DownloadsState build() {
    _api = ref.watch(ytmInnerTubeClientProvider);
    _store = ref.watch(offlineMediaStoreProvider);
    _lyricsRepository = ref.watch(lyricsRepositoryProvider);
    _fetchBytes = ref.watch(downloadBytesFetcherProvider);
    _networkStatus = ref.read(networkStatusProvider);

    ref.onDispose(_disposeResources);
    ref.listen<NetworkStatus>(networkStatusProvider, (prev, next) {
      _onNetworkStatusChanged(next);
    });
    // 認証の初期読み込み中・未ログインで見送ったスマート更新を、
    // ログインできるようになったら改めて試みる
    ref.listen(authControllerProvider, (prev, next) {
      if (!_smartRefreshPendingAuth || next.isLoading || !next.isSignedIn) {
        return;
      }
      if (state.smartSettings.enabled) {
        unawaited(refreshSmartDownloads());
      }
    });
    // 起動時の読み込みも順番待ちの先頭で行い、読み込み前の削除などが
    // 読み込みで戻らないようにする
    unawaited(_withRecordLock(_loadSavedRecords));

    return DownloadsState(
      smartHold: _computeSmartHold(
        networkStatus: _networkStatus,
        wifiOnly: const SmartDownloadSettings().wifiOnly,
        internetLost: false,
      ),
    );
  }

  void _disposeResources() {
    _disposed = true;
    _retryWakeTimer?.cancel();
    _retryWakeTimer = null;
    _internetProbeTimer?.cancel();
    _internetProbeTimer = null;
    _sawOfflineDuringRun.clear();
    _deferredCollectionImageIds.clear();
    for (final tokens in [_audioTokens, _artworkTokens, _lyricsTokens]) {
      for (final token in tokens.values) {
        if (!token.isCancelled) {
          token.cancel('disposed');
        }
      }
      tokens.clear();
    }
    _pendingQueue.clear();
    _runningIds.clear();
    _runningFutures.clear();
    _interruptingIds.clear();
    _lyricsQueue.clear();
    _lyricsRunningIds.clear();
    _heldLyrics.clear();
  }

  int _generationOf(String videoId) => _lyricsGeneration[videoId] ?? 0;

  int _bumpGeneration(String videoId) =>
      _lyricsGeneration[videoId] = _generationOf(videoId) + 1;

  int _takeSequence() => _nextSequence++;

  /// 単曲の印の予約を確定させる（記録の順番待ちの中で）。
  ///
  /// 投入自体は順番待ちを待たずに済ませ、ここでは予約を外して印を
  /// 確定させるだけにする。削除・すべて削除で予約が消えていた場合は
  /// 印を復活させない。読み込みは順番待ちの先頭にあるため、読み込み
  /// 前の予約は合流が終わるまで残り、所有判定で曲を守る。
  void _scheduleStandaloneConfirmation(String videoId) {
    unawaited(
      _withRecordLock(() async {
        if (!ref.mounted || !state.standaloneReservationIds.contains(videoId)) {
          return;
        }
        state = state.copyWith(
          standaloneTrackIds: Set.unmodifiable({
            ...state.standaloneTrackIds,
            videoId,
          }),
          standaloneReservationIds: Set.unmodifiable(
            Set<String>.from(state.standaloneReservationIds)..remove(videoId),
          ),
        );
      }),
    );
  }

  Future<void> _loadSavedRecords() async {
    try {
      final records = await _store.listRecords();
      final persistedQueue = await _readPersistedQueue();
      final persistedLyricsQueue = await _readPersistedLyricsQueue();
      final persistedCollections = await _readPersistedCollections();
      final persistedSmartSettings = await _readSmartSettings();
      final persistedLegacySmartTrackIds = await _readLegacySmartTrackIds();
      final persistedSmartExcluded = await _readSmartExcludedCollectionIds();
      final persistedStandalone = await _readStandaloneTrackIds();
      if (!ref.mounted) return;
      if (_clearedDuringLoad) {
        _queueLoaded = true;
        _queuePersistDirty = false;
        _standalonePersistDirty = false;
        _schedulePersistStandalone();
        _schedulePersistPendingQueue();
        _schedulePersistLyricsQueue();
        _schedulePersistCollections();
        _scheduleRemoveLegacySmartTrackIds();
        final clearedSettings =
            (_smartTurnedOffDuringLoad
                    ? persistedSmartSettings.copyWith(enabled: false)
                    : persistedSmartSettings)
                .copyWith(
                  wifiOnly: _wifiOnlySetDuringLoad
                      ? state.smartSettings.wifiOnly
                      : persistedSmartSettings.wifiOnly,
                );
        state = state.copyWith(
          smartSettings: clearedSettings,
          smartHold: _computeSmartHold(wifiOnly: clearedSettings.wifiOnly),
          smartExcludedCollectionIds: _excludedClearedDuringLoad
              ? state.smartExcludedCollectionIds
              : Set.unmodifiable({
                  ...persistedSmartExcluded,
                  ...state.smartExcludedCollectionIds,
                }),
          isLoaded: true,
        );
        return;
      }
      final items = <String, DownloadedTrackRecord>{};
      final artworkUrls = <String, String>{};
      for (final rec in records) {
        if (rec.videoId.isEmpty || _deletedDuringLoad.contains(rec.videoId)) {
          continue;
        }
        items[rec.videoId] = rec;
        if (rec.artworkSizeBytes > 0) {
          final resolvedArt = await _store.resolveArtworkUrl(rec.videoId);
          if (resolvedArt != null && resolvedArt.isNotEmpty) {
            artworkUrls[rec.videoId] = resolvedArt;
          }
        }
      }
      final imageUrls = <String, String>{};
      try {
        for (final key in await _store.listImageKeys()) {
          // Offline Mix は生成タイルを使うため、以前保存した代表曲
          // ジャケットは読み込まず削除する。
          if (key == collectionImageKey(smartOfflineMixCollectionId)) {
            try {
              await _store.deleteImage(key);
            } catch (_) {}
            continue;
          }
          final url = await _store.resolveImageUrl(key);
          if (url != null && url.isNotEmpty) imageUrls[key] = url;
        }
      } catch (_) {}
      if (!ref.mounted) return;
      if (_clearedDuringLoad) {
        _queueLoaded = true;
        _queuePersistDirty = false;
        _standalonePersistDirty = false;
        _schedulePersistStandalone();
        _schedulePersistPendingQueue();
        _schedulePersistCollections();
        state = state.copyWith(isLoaded: true);
        return;
      }
      for (final deletedId in _deletedDuringLoad) {
        items.remove(deletedId);
        artworkUrls.remove(deletedId);
      }

      final mergedItems = {...items, ...state.items};
      final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
      // 読み込み完了前に投入されたタスク。連番は復元分の最大値より
      // 後ろへ付け替えるため、投入・昇格順（現行の連番順）で控える。
      final preLoadTaskIds =
          <String>[
            for (final task in state.activeTasks.values)
              if (task.status == DownloadTaskStatus.queued ||
                  task.status == DownloadTaskStatus.downloading)
                task.track.videoId,
          ]..sort(
            (a, b) => state.activeTasks[a]!.sequence.compareTo(
              state.activeTasks[b]!.sequence,
            ),
          );
      var restoredCount = 0;
      var prunedPersisted = false;

      // 旧形式は投入種別が分からないため所有から推定する。単曲の印・
      // 予約がある曲は単曲手動、手動のまとまり所属はまとまり手動、
      // それ以外はスマート。旧 `manual`（連番なし）も同じ規則で寄せる。
      // 新形式の `manual`（連番あり）はまとまり手動として確定している
      // ため、単曲の印が併存していても単曲手動へ寄せない。
      final standaloneOwnedIds = <String>{
        ...persistedStandalone,
        ...state.standaloneOwnedIds,
      };
      final manualCollectionIds = <String>{
        for (final rec in persistedCollections.values)
          if (!rec.isSmart) ...rec.trackIds,
        for (final rec in state.collections.values)
          if (!rec.isSmart) ...rec.trackIds,
      };
      final baseSmartSettings = _smartTurnedOffDuringLoad
          ? persistedSmartSettings.copyWith(
              enabled: false,
              bannerDismissed:
                  persistedSmartSettings.bannerDismissed ||
                  state.smartSettings.bannerDismissed,
            )
          : state.smartSettings.enabled || state.smartSettings.bannerDismissed
          ? state.smartSettings
          : persistedSmartSettings;
      final effectiveSmartSettings = baseSmartSettings.copyWith(
        wifiOnly: _wifiOnlySetDuringLoad
            ? state.smartSettings.wifiOnly
            : persistedSmartSettings.wifiOnly,
      );
      for (final entry in persistedQueue) {
        final track = entry.track;
        final id = track.videoId;
        if (!track.isPlayable ||
            mergedItems.containsKey(id) ||
            _deletedDuringLoad.contains(id) ||
            _cancelledDuringLoad.contains(id)) {
          prunedPersisted = true;
          continue;
        }
        final existing = nextTasks[id];
        final alreadyActive =
            existing != null &&
            (existing.status == DownloadTaskStatus.queued ||
                existing.status == DownloadTaskStatus.downloading);
        if (alreadyActive) {
          continue;
        }
        // Do not resume smart downloads that were turned off. Tracks that are
        // also saved manually are kept.
        if (!effectiveSmartSettings.enabled &&
            entry.priority == DownloadPriority.smart &&
            !standaloneOwnedIds.contains(id) &&
            !manualCollectionIds.contains(id)) {
          prunedPersisted = true;
          continue;
        }
        final restoredPriority = switch (entry.priority) {
          DownloadPriority.singleManual => DownloadPriority.singleManual,
          DownloadPriority.manual =>
            entry.sequence == null && standaloneOwnedIds.contains(id)
                ? DownloadPriority.singleManual
                : DownloadPriority.manual,
          DownloadPriority.smart => DownloadPriority.smart,
          null =>
            standaloneOwnedIds.contains(id)
                ? DownloadPriority.singleManual
                : manualCollectionIds.contains(id)
                ? DownloadPriority.manual
                : DownloadPriority.smart,
        };
        final restoredSequence = entry.sequence ?? _takeSequence();
        if (restoredSequence >= _nextSequence) {
          _nextSequence = restoredSequence + 1;
        }
        // 再試行待ちは再開時刻・試行回数ごと復元し、再起動直後に
        // 即時再試行にならないようにする。旧形式（再開時刻なし）は
        // 通常の待機として復元する。手動へ寄せた曲は再試行を持たない。
        final restoredRetryAt = restoredPriority == DownloadPriority.smart
            ? entry.retryAt
            : null;
        nextTasks[id] = DownloadProgress(
          track: track,
          status: DownloadTaskStatus.queued,
          progress: 0.0,
          priority: restoredPriority,
          sequence: restoredSequence,
          retryAt: restoredRetryAt,
          retryCount: restoredPriority == DownloadPriority.smart
              ? entry.retryCount
              : 0,
        );
        _pendingQueue.add(track);
        restoredCount++;
      }
      // 読み込み前投入の連番は、復元した連番の最大値より後ろへ
      // 付け替える（読み込み前に振った小さい連番のままだと、復元分と
      // 衝突したり復元分より先に割り込んだりするため）。読み込み前
      // 投入同士の相対順序は保つ。
      for (final id in preLoadTaskIds) {
        final task = nextTasks[id];
        if (task == null) continue;
        nextTasks[id] = task.copyWith(sequence: _takeSequence());
      }

      // 歌詞の自動再取得は再生時まで行わない。起動時に歌詞キューは
      // 再開せず、永続化分は破棄する（再生時に通常取得で取り直す）。
      final nextLyricsTasks = Map<String, LyricsDownloadTask>.from(
        state.lyricsTasks,
      );
      final lyricsPruned = persistedLyricsQueue.isNotEmpty;

      final mergedCollections = <String, DownloadedCollectionRecord>{
        ...persistedCollections,
        ...state.collections,
      };
      final prunedCollections = _pruneEmptyCollections(
        mergedCollections,
        items: mergedItems,
        activeTasks: nextTasks,
      );

      // 単曲の印は、保存済みでも保存待ちでもない曲の分だけ捨てる。
      // 予約中の曲と単曲手動タスクの曲は、合流で印を落とさない。
      final mergedStandalone =
          <String>{
            ...persistedStandalone,
            ...state.standaloneOwnedIds,
            for (final task in nextTasks.values)
              if (task.priority == DownloadPriority.singleManual)
                task.track.videoId,
          }..removeWhere(
            (id) =>
                !mergedItems.containsKey(id) &&
                !nextTasks.containsKey(id) &&
                !state.standaloneReservationIds.contains(id),
          );

      final mergedSmartExcluded = _excludedClearedDuringLoad
          ? state.smartExcludedCollectionIds
          : <String>{
              ...persistedSmartExcluded,
              ...state.smartExcludedCollectionIds,
            };
      // 旧版のスマート所有曲のうち、どのまとまりにも単曲保存にも属さない
      // 孤立曲。スマートが有効なら整理し、無効なら単曲保存扱いで残す
      final ownedIds = <String>{
        ...mergedStandalone,
        ...state.standaloneReservationIds,
        for (final rec in prunedCollections.values) ...rec.trackIds,
      };
      final legacyOrphanIds = <String>{
        for (final id in persistedLegacySmartTrackIds)
          if (!ownedIds.contains(id) &&
              (mergedItems.containsKey(id) || nextTasks.containsKey(id)))
            id,
      };
      final nextStandalone = <String>{
        ...mergedStandalone,
        if (!effectiveSmartSettings.enabled) ...legacyOrphanIds,
      };

      final prevHold = state.smartHold;
      final nextHold = _computeSmartHold(
        wifiOnly: effectiveSmartSettings.wifiOnly,
      );
      state = state.copyWith(
        items: mergedItems,
        activeTasks: nextTasks,
        lyricsTasks: nextLyricsTasks,
        offlineArtworkUrls: {...artworkUrls, ...state.offlineArtworkUrls},
        offlineImageUrls: {...imageUrls, ...state.offlineImageUrls},
        collections: prunedCollections,
        standaloneTrackIds: Set.unmodifiable(nextStandalone),
        smartSettings: effectiveSmartSettings,
        smartHold: nextHold,
        smartExcludedCollectionIds: Set.unmodifiable(mergedSmartExcluded),
        isLoaded: true,
      );

      _queueLoaded = true;
      // 読み込み前の投入で遅らせた書き込みは、合流済みの状態から
      // 単曲の印 → 待機キューの順で投入する（永続化済みを上書きしない）。
      if (_standalonePersistDirty ||
          nextStandalone.length != persistedStandalone.length ||
          !nextStandalone.containsAll(persistedStandalone)) {
        _standalonePersistDirty = false;
        _schedulePersistStandalone();
      }
      if (_queuePersistDirty || prunedPersisted) {
        _queuePersistDirty = false;
        _schedulePersistPendingQueue();
      }
      if (_lyricsPersistDirty || lyricsPruned) {
        _lyricsPersistDirty = false;
        _schedulePersistLyricsQueue();
      }
      if (prunedCollections.length != mergedCollections.length) {
        _schedulePersistCollections();
      }
      // 旧キーは移行後に必ず消す
      _scheduleRemoveLegacySmartTrackIds();
      if (_excludedClearedDuringLoad ||
          mergedSmartExcluded.length != persistedSmartExcluded.length) {
        _schedulePersistSmartExcluded();
      }
      if (effectiveSmartSettings.enabled && legacyOrphanIds.isNotEmpty) {
        for (final id in legacyOrphanIds) {
          // 孤立曲の一覧は読み込み時点の写しのため、削除直前に所有を
          // 判定し直す。整理中に単曲予約・まとまり所有・手動タスクが
          // 増えた曲は消さない。
          final task = state.activeTasks[id];
          if (_isOwnedForCleanup(id) ||
              (task != null && task.priority.isManual)) {
            continue;
          }
          await _deleteTrackLocked(id);
          if (!ref.mounted) return;
        }
      }
      unawaited(_cleanupUnusedImages());
      if (nextHold != SmartDownloadHoldReason.none &&
          prevHold == SmartDownloadHoldReason.none) {
        _holdRunningSmartAudio();
        _holdRunningSmartLyrics();
      }
      if (restoredCount > 0 || _pendingQueue.isNotEmpty) {
        _pumpQueue();
      }
      _pumpLyricsQueue();
      if (prevHold != SmartDownloadHoldReason.none &&
          nextHold == SmartDownloadHoldReason.none) {
        _resumeDeferredCollectionImages();
      }
      _syncInternetProbeTimer();
      _bumpRecordsRevision();
      unawaited(_backfillRecordDurations());
      if (state.smartSettings.enabled) {
        final last = state.smartSettings.lastRefreshedAt;
        if (last == null ||
            DateTime.now().toUtc().difference(last) >=
                _smartAutoRefreshInterval) {
          unawaited(refreshSmartDownloads());
        }
      }
    } catch (_) {
      if (ref.mounted) {
        _queueLoaded = true;
        if (_standalonePersistDirty) {
          _standalonePersistDirty = false;
          _schedulePersistStandalone();
        }
        if (_queuePersistDirty) {
          _queuePersistDirty = false;
          _schedulePersistPendingQueue();
        }
        if (_lyricsPersistDirty) {
          _lyricsPersistDirty = false;
          _schedulePersistLyricsQueue();
        }
        state = state.copyWith(isLoaded: true);
      }
    }
  }

  Future<Map<String, DownloadedCollectionRecord>>
  _readPersistedCollections() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_collectionsPrefKey);
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      final result = <String, DownloadedCollectionRecord>{};
      for (final entry in decoded) {
        if (entry is! Map) continue;
        try {
          final rec = DownloadedCollectionRecord.fromJson(
            Map<String, dynamic>.from(entry),
          );
          if (rec.id.isEmpty || rec.title.isEmpty || rec.trackIds.isEmpty) {
            continue;
          }
          result[rec.id] = rec;
        } catch (_) {
          // 1件の破損レコードで他のコレクションを失わないようスキップ
        }
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  Map<String, DownloadedCollectionRecord> _pruneEmptyCollections(
    Map<String, DownloadedCollectionRecord> source, {
    required Map<String, DownloadedTrackRecord> items,
    required Map<String, DownloadProgress> activeTasks,
  }) {
    final result = <String, DownloadedCollectionRecord>{};
    for (final entry in source.entries) {
      // 曲の情報を持つ手動のまとまりは、全曲の保存に失敗・取り消しになっても
      // 開けるよう自動では消さない（消すのは deleteCollection とすべて削除だけ）
      if (entry.value.isPersistentManual) {
        result[entry.key] = entry.value;
        continue;
      }
      final hasAny = entry.value.trackIds.any(
        (id) =>
            items.containsKey(id) ||
            (activeTasks[id]?.status == DownloadTaskStatus.queued ||
                activeTasks[id]?.status == DownloadTaskStatus.downloading),
      );
      if (hasAny) {
        result[entry.key] = entry.value;
      }
    }
    return result;
  }

  /// 記録の保存を予約する。書く時点の最新の状態を書く（古い写しが後から
  /// 書かれて、消した記録が戻ることを防ぐ）。
  void _schedulePersistCollections() {
    if (!ref.mounted) return;
    _persistChain = _persistChain.then((_) => _writePersistedCollections());
  }

  Future<void> _writePersistedCollections() async {
    if (!ref.mounted) return;
    final collections = state.collections.values.toList(growable: false);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (collections.isEmpty) {
        await prefs.remove(_collectionsPrefKey);
      } else {
        final encoded = jsonEncode([for (final c in collections) c.toJson()]);
        await prefs.setString(_collectionsPrefKey, encoded);
      }
    } catch (_) {}
  }

  /// 永続化した待機キューを読む。新形式は {track, priority, sequence}、
  /// 旧形式は {track, priority: manual|smart} または曲そのもの
  /// （priority は null で、復元時に所有から推定する）。
  Future<
    List<
      ({
        YtmTrack track,
        DownloadPriority? priority,
        int? sequence,
        DateTime? retryAt,
        int retryCount,
      })
    >
  >
  _readPersistedQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingQueuePrefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final result =
          <
            ({
              YtmTrack track,
              DownloadPriority? priority,
              int? sequence,
              DateTime? retryAt,
              int retryCount,
            })
          >[];
      final seen = <String>{};
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final map = Map<String, dynamic>.from(entry);
        final rawTrack = map['track'];
        final track = YtmTrack.fromJson(
          rawTrack is Map ? Map<String, dynamic>.from(rawTrack) : map,
        );
        if (!track.isPlayable || !seen.add(track.videoId)) continue;
        final priority = switch (map['priority']) {
          'singleManual' => DownloadPriority.singleManual,
          'manual' => DownloadPriority.manual,
          'smart' => DownloadPriority.smart,
          _ => null,
        };
        final sequence = (map['sequence'] as num?)?.toInt();
        // 再試行待ちの再開時刻・試行回数。旧形式には無いため通常待機になる。
        final retryAt = DateTime.tryParse(map['retryAt'] as String? ?? '');
        final rawRetryCount = (map['retryCount'] as num?)?.toInt() ?? 0;
        result.add((
          track: track,
          priority: priority,
          sequence: sequence,
          retryAt: retryAt,
          retryCount: rawRetryCount.clamp(0, downloadSmartRetryDelays.length),
        ));
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  List<
    ({
      YtmTrack track,
      DownloadPriority priority,
      int sequence,
      DateTime? retryAt,
      int retryCount,
    })
  >
  _buildPersistableQueueSnapshot() {
    final result =
        <
          ({
            YtmTrack track,
            DownloadPriority priority,
            int sequence,
            DateTime? retryAt,
            int retryCount,
          })
        >[];
    final seen = <String>{};

    // 実行中の曲を先頭に保持し、再起動時に先頭から再開できるようにする
    for (final id in _runningIds) {
      final task = state.activeTasks[id];
      if (task == null ||
          (state.isDownloaded(id) && !_deletingIds.contains(id)) ||
          (task.status != DownloadTaskStatus.downloading &&
              task.status != DownloadTaskStatus.queued)) {
        continue;
      }
      if (task.track.isPlayable && seen.add(id)) {
        result.add((
          track: task.track,
          priority: task.priority,
          sequence: task.sequence,
          retryAt: task.retryAt,
          retryCount: task.retryCount,
        ));
      }
    }

    for (final track in _pendingQueue) {
      final id = track.videoId;
      final task = state.activeTasks[id];
      if (task == null ||
          (state.isDownloaded(id) && !_deletingIds.contains(id)) ||
          (task.status != DownloadTaskStatus.downloading &&
              task.status != DownloadTaskStatus.queued)) {
        continue;
      }
      if (track.isPlayable && seen.add(id)) {
        result.add((
          track: track,
          priority: task.priority,
          sequence: task.sequence,
          retryAt: task.retryAt,
          retryCount: task.retryCount,
        ));
      }
    }

    return result;
  }

  void _schedulePersistPendingQueue() {
    if (!ref.mounted) return;
    if (!_queueLoaded) {
      _queuePersistDirty = true;
      return;
    }
    final snapshot = _buildPersistableQueueSnapshot();
    _persistChain = _persistChain.then((_) => _writePersistedQueue(snapshot));
  }

  Future<void> _writePersistedQueue(
    List<
      ({
        YtmTrack track,
        DownloadPriority priority,
        int sequence,
        DateTime? retryAt,
        int retryCount,
      })
    >
    entries,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (entries.isEmpty) {
        await prefs.remove(_pendingQueuePrefKey);
      } else {
        final encoded = jsonEncode([
          for (final e in entries)
            {
              'track': e.track.toJson(),
              'priority': e.priority.name,
              'sequence': e.sequence,
              if (e.retryAt != null)
                'retryAt': e.retryAt!.toUtc().toIso8601String(),
              if (e.retryCount > 0) 'retryCount': e.retryCount,
            },
        ]);
        await prefs.setString(_pendingQueuePrefKey, encoded);
      }
    } catch (_) {}
  }

  Future<List<YtmTrack>> _readPersistedLyricsQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingLyricsQueuePrefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final result = <YtmTrack>[];
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final track = YtmTrack.fromJson(Map<String, dynamic>.from(entry));
        if (!track.isPlayable) continue;
        result.add(track);
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  List<YtmTrack> _buildPersistableLyricsSnapshot() {
    // 待機中・実行中のみ（失敗タスクは永続化しない）
    final result = <YtmTrack>[];
    final seen = <String>{};
    for (final id in _lyricsRunningIds) {
      final task = state.lyricsTasks[id];
      if (task != null &&
          task.status == LyricsTaskStatus.downloading &&
          seen.add(id)) {
        result.add(task.track);
      }
    }
    for (final track in _lyricsQueue) {
      final task = state.lyricsTasks[track.videoId];
      if (task != null &&
          task.status == LyricsTaskStatus.queued &&
          seen.add(track.videoId)) {
        result.add(track);
      }
    }
    return result;
  }

  void _schedulePersistLyricsQueue() {
    if (_disposed) return;
    if (!_queueLoaded) {
      _lyricsPersistDirty = true;
      return;
    }
    final snapshot = _buildPersistableLyricsSnapshot();
    _persistChain = _persistChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (snapshot.isEmpty) {
          await prefs.remove(_pendingLyricsQueuePrefKey);
        } else {
          await prefs.setString(
            _pendingLyricsQueuePrefKey,
            jsonEncode([for (final t in snapshot) t.toJson()]),
          );
        }
      } catch (_) {}
    });
  }

  Future<SmartDownloadSettings> _readSmartSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_smartSettingsPrefKey);
      if (raw == null || raw.isEmpty) return const SmartDownloadSettings();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const SmartDownloadSettings();
      return SmartDownloadSettings.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return const SmartDownloadSettings();
    }
  }

  Future<Set<String>> _readLegacySmartTrackIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_legacySmartTrackIdsPrefKey);
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      return {
        for (final item in decoded)
          if (item is String && item.trim().isNotEmpty) item.trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// Saves "off" without replacing the other saved settings, for use before
  /// they are loaded.
  void _schedulePersistSmartTurnedOff() {
    _persistChain = _persistChain.then((_) async {
      try {
        final saved = await _readSmartSettings();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _smartSettingsPrefKey,
          jsonEncode(saved.copyWith(enabled: false).toJson()),
        );
      } catch (_) {}
    });
  }

  /// Saves wifiOnly without replacing the other saved settings, for use before
  /// they are loaded.
  void _schedulePersistSmartWifiOnly(bool wifiOnly) {
    _persistChain = _persistChain.then((_) async {
      try {
        final saved = await _readSmartSettings();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _smartSettingsPrefKey,
          jsonEncode(saved.copyWith(wifiOnly: wifiOnly).toJson()),
        );
      } catch (_) {}
    });
  }

  /// Saves bannerDismissed without replacing the other saved settings, for use
  /// before they are loaded.
  void _schedulePersistSmartBannerDismissed() {
    _persistChain = _persistChain.then((_) async {
      try {
        final saved = await _readSmartSettings();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _smartSettingsPrefKey,
          jsonEncode(saved.copyWith(bannerDismissed: true).toJson()),
        );
      } catch (_) {}
    });
  }

  void _schedulePersistSmartSettings(SmartDownloadSettings settings) {
    if (!ref.mounted) return;
    _persistChain = _persistChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _smartSettingsPrefKey,
          jsonEncode(settings.toJson()),
        );
      } catch (_) {}
    });
  }

  /// 旧版のスマート所有曲のキーを消す（移行・すべて削除の後）。
  void _scheduleRemoveLegacySmartTrackIds() {
    _persistChain = _persistChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_legacySmartTrackIdsPrefKey);
      } catch (_) {}
    });
  }

  Future<Set<String>> _readSmartExcludedCollectionIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_smartExcludedPrefKey);
      if (raw == null) return const {};
      return {
        for (final item in raw)
          if (item.trim().isNotEmpty) item.trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  void _schedulePersistSmartExcluded() {
    if (!ref.mounted) return;
    _persistChain = _persistChain.then((_) async {
      if (!ref.mounted) return;
      final snapshot = state.smartExcludedCollectionIds.toList(growable: false);
      try {
        final prefs = await SharedPreferences.getInstance();
        if (snapshot.isEmpty) {
          await prefs.remove(_smartExcludedPrefKey);
        } else {
          await prefs.setStringList(_smartExcludedPrefKey, snapshot);
        }
      } catch (_) {}
    });
  }

  Future<Set<String>> _readStandaloneTrackIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_standalonePrefKey);
      if (raw == null) return const {};
      return {
        for (final item in raw)
          if (item.trim().isNotEmpty) item.trim(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// 単曲の印の保存を予約する。スナップショットは投入時点で固定し、
  /// 同じ直列チェーンへ待機キューより先に投入すれば書き込み順序が
  /// 保たれる。読み込み完了前は実書き込みを合流後まで遅らせ、
  /// 永続化済みの印を読み込み前の状態で上書きしない。
  void _schedulePersistStandalone() {
    if (!ref.mounted) return;
    if (!_queueLoaded) {
      _standalonePersistDirty = true;
      return;
    }
    final snapshot = state.standaloneTrackIds.toList(growable: false);
    _persistChain = _persistChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (snapshot.isEmpty) {
          await prefs.remove(_standalonePrefKey);
        } else {
          await prefs.setStringList(_standalonePrefKey, snapshot);
        }
      } catch (_) {}
    });
  }

  /// Whether the user has turned smart downloads off. Before the saved state
  /// is loaded the setting only looks off, so that does not count.
  bool get _isSmartOff => state.isLoaded && !state.smartSettings.enabled;

  /// スマートダウンロードのオン／オフを切り替える。無効化→有効化のときは
  /// 削除したまとまりの除外リストを消去し、改めて全対象を拾う。
  /// Turning it off cancels the waiting smart downloads. The running one is
  /// left to finish, and manual downloads and saved tracks are not touched.
  Future<void> setSmartDownloadsEnabled(bool enabled, {int? maxTracks}) async {
    final wasEnabled = state.smartSettings.enabled;
    _smartGeneration++;
    final next = state.smartSettings.copyWith(
      enabled: enabled,
      maxTracks: maxTracks,
      bannerDismissed: enabled ? false : state.smartSettings.bannerDismissed,
    );
    final clearExcluded =
        enabled && !wasEnabled && state.smartExcludedCollectionIds.isNotEmpty;
    if (enabled && !wasEnabled && !state.isLoaded) {
      _excludedClearedDuringLoad = true;
    }
    if (!state.isLoaded) _smartTurnedOffDuringLoad = !enabled;
    if (!enabled) {
      _smartRefreshAgain = false;
    } else if (!wasEnabled && state.isSmartRefreshing) {
      _smartRefreshAgain = true;
    }
    state = state.copyWith(
      smartSettings: next,
      smartExcludedCollectionIds: clearExcluded ? const {} : null,
    );
    if (_smartTurnedOffDuringLoad && !state.isLoaded) {
      _schedulePersistSmartTurnedOff();
    } else {
      _schedulePersistSmartSettings(next);
    }
    if (clearExcluded) _schedulePersistSmartExcluded();
    if (enabled) {
      await _withRecordLock(_evictExcessSmartTracks);
      unawaited(refreshSmartDownloads());
    } else {
      _cancelWaitingSmartDownloads();
    }
  }

  /// Computes the active smart download hold reason in priority order:
  /// 1. platform offline -> offline
  /// 2. wifiOnly && checking -> checking
  /// 3. wifiOnly && metered -> waitingForWifi
  /// 4. internetLost -> offline
  /// 5. otherwise -> none
  SmartDownloadHoldReason _computeSmartHold({
    NetworkStatus? networkStatus,
    bool? wifiOnly,
    bool? internetLost,
  }) {
    final net = networkStatus ?? _networkStatus;
    final onlyWifi = wifiOnly ?? state.smartSettings.wifiOnly;
    final lost = internetLost ?? _internetLost;
    if (net == NetworkStatus.offline) {
      return SmartDownloadHoldReason.offline;
    }
    if (onlyWifi && net == NetworkStatus.checking) {
      return SmartDownloadHoldReason.checking;
    }
    if (onlyWifi && net == NetworkStatus.metered) {
      return SmartDownloadHoldReason.waitingForWifi;
    }
    if (lost) {
      return SmartDownloadHoldReason.offline;
    }
    return SmartDownloadHoldReason.none;
  }

  /// Whether [videoId] belongs solely to smart downloads (no standalone
  /// ownership, no manual collection, and no manual active task).
  bool _isSmartOnlyTrack(String videoId) {
    if (state.isStandaloneOwned(videoId)) return false;
    final task = state.activeTasks[videoId];
    if (task != null && task.priority.isManual) return false;
    for (final rec in state.collections.values) {
      if (!rec.isSmart && rec.trackIds.contains(videoId)) return false;
    }
    return true;
  }

  bool get _hasWaitingSmartWork {
    for (final task in state.activeTasks.values) {
      if (task.status == DownloadTaskStatus.queued &&
          task.priority == DownloadPriority.smart) {
        return true;
      }
    }
    for (final entry in state.lyricsTasks.entries) {
      if (entry.value.status == LyricsTaskStatus.queued &&
          _isSmartOnlyTrack(entry.key)) {
        return true;
      }
    }
    for (final id in _deferredCollectionImageIds) {
      final rec = state.collections[id];
      if (rec != null && rec.isSmart) return true;
    }
    return false;
  }

  bool get _isHeldByPlatformNetwork {
    if (_networkStatus == NetworkStatus.offline) return true;
    if (state.smartSettings.wifiOnly &&
        (_networkStatus == NetworkStatus.checking ||
            _networkStatus == NetworkStatus.metered)) {
      return true;
    }
    return false;
  }

  bool get _shouldProbeInternet =>
      !_disposed &&
      ref.mounted &&
      _internetLost &&
      !_isHeldByPlatformNetwork &&
      _hasWaitingSmartWork;

  void _onNetworkStatusChanged(NetworkStatus next) {
    if (_disposed || !ref.mounted) return;
    final changed = next != _networkStatus;
    _networkStatus = next;
    if (next == NetworkStatus.offline) {
      _sawOfflineDuringRun.addAll(_runningIds);
    }
    _syncSmartHold();
    if (changed && _shouldProbeInternet) {
      _syncInternetProbeTimer(immediate: true);
    } else {
      _syncInternetProbeTimer();
    }
  }

  void _syncSmartHold() {
    if (_disposed || !ref.mounted) return;
    final prev = state.smartHold;
    final next = _computeSmartHold();
    if (next != prev) {
      state = state.copyWith(smartHold: next);
    }
    if (next != SmartDownloadHoldReason.none) {
      final suspendedAudio = _holdRunningSmartAudio();
      _holdRunningSmartLyrics();
      if (next != prev || suspendedAudio) {
        _pumpQueue();
        _pumpLyricsQueue();
      }
    } else if (prev != SmartDownloadHoldReason.none) {
      _pumpQueue();
      _pumpLyricsQueue();
      _resumeDeferredCollectionImages();
    }
  }

  bool _holdRunningSmartAudio() {
    var suspendedAny = false;
    for (final runningId in _runningIds.toList(growable: false)) {
      final task = state.activeTasks[runningId];
      if (task != null &&
          task.status == DownloadTaskStatus.downloading &&
          task.priority == DownloadPriority.smart &&
          !task.audioReceived) {
        _suspendRunningSmartAudio(runningId, cancelIfSmartOff: true);
        suspendedAny = true;
      }
    }
    return suspendedAny;
  }

  void _holdRunningSmartLyrics() {
    for (final id in _lyricsRunningIds.toList(growable: false)) {
      // Only suspend lyrics for already-saved smart-only tracks. A track still
      // finishing audio saving (audioReceived == true) holds its generation in
      // _runSingleDownload, so bumping generation here would drop held lyrics.
      if (!_isSmartOnlyTrack(id) || _runningIds.contains(id)) continue;
      final task = state.lyricsTasks[id];
      _bumpGeneration(id);
      final token = _lyricsTokens.remove(id);
      if (token != null && !token.isCancelled) {
        token.cancel('smart_hold');
      }
      _lyricsRunningIds.remove(id);
      if (task == null) continue;
      _lyricsQueue.removeWhere((t) => t.videoId == id);
      _lyricsQueue.insert(0, task.track);
      state = state.copyWith(
        lyricsTasks: {
          ...state.lyricsTasks,
          id: task.copyWith(status: LyricsTaskStatus.queued),
        },
      );
      _schedulePersistLyricsQueue();
    }
  }

  void _syncInternetProbeTimer({bool immediate = false}) {
    if (!_shouldProbeInternet) {
      _internetProbeTimer?.cancel();
      _internetProbeTimer = null;
      _internetProbeStep = 0;
      _internetProbeRerunRequested = false;
      return;
    }
    if (immediate) {
      _internetProbeTimer?.cancel();
      _internetProbeTimer = null;
      _internetProbeStep = 0;
      if (_internetProbeInFlight) {
        _internetProbeRerunRequested = true;
      } else {
        unawaited(_runInternetProbe());
      }
      return;
    }
    if (_internetProbeInFlight || _internetProbeTimer != null) return;
    final delays = downloadOfflineProbeDelays;
    final delay = delays.isEmpty
        ? const Duration(minutes: 1)
        : delays[_internetProbeStep < delays.length
              ? _internetProbeStep
              : delays.length - 1];
    _internetProbeTimer = Timer(delay, () {
      _internetProbeTimer = null;
      if (!_shouldProbeInternet) return;
      unawaited(_runInternetProbe());
    });
  }

  Future<void> _runInternetProbe() async {
    if (_internetProbeInFlight || !_shouldProbeInternet) return;
    _internetProbeInFlight = true;
    try {
      var online = false;
      try {
        online = await ref.read(onlineCheckerProvider)();
      } catch (_) {
        online = false;
      }
      if (_disposed || !ref.mounted) return;
      if (online) {
        _internetLost = false;
        _internetProbeStep = 0;
        _internetProbeRerunRequested = false;
        _syncSmartHold();
        return;
      }
      _internetProbeStep++;
    } finally {
      _internetProbeInFlight = false;
    }
    if (_disposed || !ref.mounted) return;
    if (_internetProbeRerunRequested) {
      _internetProbeRerunRequested = false;
      if (_shouldProbeInternet) {
        _internetProbeStep = 0;
        unawaited(_runInternetProbe());
        return;
      }
    }
    _syncInternetProbeTimer();
  }

  /// Cancels every waiting smart download (retry-waiting and interrupted ones
  /// included) in one step. Calling [cancelDownload] per track would pump in
  /// between and start the next smart track.
  void _cancelWaitingSmartDownloads() {
    final cancelled = <String>{
      for (final entry in state.activeTasks.entries)
        if (entry.value.status == DownloadTaskStatus.queued &&
            entry.value.priority == DownloadPriority.smart &&
            _isSmartOnlyTrack(entry.key))
          entry.key,
    };
    if (cancelled.isEmpty) return;
    _pendingQueue.removeWhere((t) => cancelled.contains(t.videoId));
    state = state.copyWith(
      activeTasks: Map<String, DownloadProgress>.from(state.activeTasks)
        ..removeWhere((id, _) => cancelled.contains(id)),
    );
    for (final id in cancelled) {
      _bumpGeneration(id);
      _cancelLyricsTask(id);
    }
    _schedulePruneCollections();
    _schedulePersistPendingQueue();
    _pumpQueue();
    _resumeDeferredCollectionImages();
  }

  /// Toggles the Wi-Fi-only restriction for smart downloads.
  Future<void> setSmartWifiOnly(bool wifiOnly) async {
    if (!ref.mounted) return;
    if (!state.isLoaded) _wifiOnlySetDuringLoad = true;
    final next = state.smartSettings.copyWith(wifiOnly: wifiOnly);
    state = state.copyWith(smartSettings: next);
    if (!state.isLoaded) {
      _schedulePersistSmartWifiOnly(wifiOnly);
    } else {
      _schedulePersistSmartSettings(next);
    }
    _syncSmartHold();
    _syncInternetProbeTimer();
  }

  /// Offline Mix の上限曲数を変更する（20〜500 曲）。
  Future<void> setSmartDownloadMaxTracks(int maxTracks) async {
    final next = state.smartSettings.copyWith(maxTracks: maxTracks);
    state = state.copyWith(smartSettings: next);
    _schedulePersistSmartSettings(next);
    if (next.enabled) {
      await _withRecordLock(_evictExcessSmartTracks);
      unawaited(refreshSmartDownloads());
    }
  }

  /// Offline Mix に「最近再生した曲（最大 20 曲）」を含めるか切り替える。
  Future<void> setSmartIncludeRecentlyPlayed(bool include) async {
    final next = state.smartSettings.copyWith(includeRecentlyPlayed: include);
    state = state.copyWith(smartSettings: next);
    _schedulePersistSmartSettings(next);
    if (next.enabled) {
      unawaited(refreshSmartDownloads());
    }
  }

  /// ダウンロードタブのスマートダウンロード案内カードを閉じる。
  Future<void> dismissSmartDownloadBanner() async {
    final next = state.smartSettings.copyWith(bannerDismissed: true);
    state = state.copyWith(smartSettings: next);
    if (!state.isLoaded) {
      _schedulePersistSmartBannerDismissed();
    } else {
      _schedulePersistSmartSettings(next);
    }
  }

  /// スマートのまとまりを 1 つ削除し、次回以降の更新で再び拾わないよう
  /// 除外リストに加える。他のまとまり・単曲保存にも入っている曲は残す。
  /// 記録が無くても除外だけは行う（手動の記録がある場合は何もしない）。
  Future<void> deleteSmartCollection(String id) {
    _smartGeneration++;
    return _withRecordLock(() async {
      _smartGeneration++;
      if (!ref.mounted) return;
      final rec = state.collections[id];
      if (rec != null && !rec.isSmart) return;
      if (!state.smartExcludedCollectionIds.contains(id)) {
        state = state.copyWith(
          smartExcludedCollectionIds: Set.unmodifiable({
            ...state.smartExcludedCollectionIds,
            id,
          }),
        );
        _schedulePersistSmartExcluded();
      }
      if (rec != null) {
        await _deleteCollectionLocked(id);
      }
    });
  }

  /// 記録の曲を [keepIds] だけに絞った記録を作る。
  DownloadedCollectionRecord _recordKeeping(
    DownloadedCollectionRecord rec,
    Set<String> keepIds,
  ) {
    return DownloadedCollectionRecord(
      id: rec.id,
      title: rec.title,
      isPlaylist: rec.isPlaylist,
      trackIds: [
        for (final id in rec.trackIds)
          if (keepIds.contains(id)) id,
      ],
      isSmart: rec.isSmart,
      subtitle: rec.subtitle,
      artworkUrl: rec.artworkUrl,
      downloadedAt: rec.downloadedAt,
      tracks: [
        for (final t in rec.tracks)
          if (keepIds.contains(t.videoId)) t,
      ],
      revision: rec.revision + 1,
    );
  }

  /// 削除・整理の対象曲が、いま単曲保存または残っているまとまりの
  /// どちらかに所有されているか。削除ループは 1 曲ごとに待ちが入る
  /// ため、所有判定はループ開始時の写しで済ませず、削除直前に
  /// その時点の状態で判定し直す（削除中に単曲予約が入った曲を
  /// 古い判定で消さないため）。呼び出し側は対象のまとまり記録を
  /// 先に状態から外しておくこと。
  bool _isOwnedForCleanup(String videoId) =>
      state.isStandaloneOwned(videoId) ||
      state.collections.values.any((rec) => rec.trackIds.contains(videoId));

  /// Offline Mix が上限曲数を超えている分だけ古い順に外す
  /// （記録の順番待ちの中で呼ぶ）。ライブラリのまとまりの曲は追い出さない。
  Future<void> _evictExcessSmartTracks() async {
    final rec = state.collections[smartOfflineMixCollectionId];
    if (rec == null || !rec.isSmart) return;
    final excess = rec.trackIds.length - state.smartSettings.maxTracks;
    if (excess <= 0) return;
    final sorted = [...rec.trackIds]
      ..sort((a, b) {
        final da = state.items[a]?.downloadedAt ?? DateTime.utc(9999);
        final db = state.items[b]?.downloadedAt ?? DateTime.utc(9999);
        return da.compareTo(db);
      });
    final evicted = sorted.take(excess).toSet();
    final keepIds = rec.trackIds.toSet()..removeAll(evicted);
    final nextCollections = Map<String, DownloadedCollectionRecord>.from(
      state.collections,
    );
    if (keepIds.isEmpty) {
      nextCollections.remove(rec.id);
    } else {
      nextCollections[rec.id] = _recordKeeping(rec, keepIds);
    }
    _bumpImageJob(rec.id);
    state = state.copyWith(collections: nextCollections);
    _schedulePersistCollections();
    for (final id in evicted) {
      // 追い出し中に単曲予約・他まとまり所有が増えた曲は消さない
      if (_isOwnedForCleanup(id)) continue;
      if (state.isDownloaded(id) || state.activeTasks.containsKey(id)) {
        await _deleteTrackLocked(id);
        if (!ref.mounted) return;
      }
    }
    await _cleanupUnusedImages();
  }

  /// スマートダウンロードの候補を集めて自動キュー登録する。
  ///
  /// 対象はライブラリの全コレクション（まとまりごとに全曲）と Offline Mix
  /// （最近再生最大 20 曲＋高評価で上限曲数まで）。候補の取得（ネット）は
  /// 記録の順番待ちの外で行い、反映だけを中で行う。取得中にスマートの
  /// まとまりの削除・すべて削除があったら反映しない。
  ///
  /// 空の結果・取得失敗は「失敗」として扱い、既存の記録と曲を保持する。
  /// 未ログイン・認証の初期読み込み中は更新全体を行わず、ログイン後に
  /// 改めて試みる。最近再生を取得できない形態（Web・サーバ管理
  /// セッション）では高評価のみで Offline Mix を更新する。
  Future<int> refreshSmartDownloads() async {
    if (!ref.mounted ||
        !state.smartSettings.enabled ||
        state.isSmartRefreshing) {
      return 0;
    }
    final auth = ref.read(authControllerProvider);
    if (auth.isLoading || !auth.isSignedIn) {
      _smartRefreshPendingAuth = true;
      return 0;
    }
    _smartRefreshPendingAuth = false;
    var refreshStarted = true;
    state = state.copyWith(isSmartRefreshing: true);
    final generation = _smartGeneration;
    _removedDuringSmartRefresh.clear();

    try {
      await _withRecordLock(_evictExcessSmartTracks);
      bool stillValid() =>
          ref.mounted &&
          state.smartSettings.enabled &&
          generation == _smartGeneration;
      if (!stillValid()) return 0;

      final maxTracks = state.smartSettings.maxTracks;
      final excluded = state.smartExcludedCollectionIds;
      final toEnqueue = <YtmTrack>[];
      final queuedSet = <String>{};
      void queueTracks(List<YtmTrack> tracks) {
        for (final track in tracks) {
          if (state.isDownloaded(track.videoId) ||
              state.isDownloading(track.videoId) ||
              !queuedSet.add(track.videoId)) {
            continue;
          }
          toEnqueue.add(track);
        }
      }

      // 1. Offline Mix（最近再生最大 20 曲＋高評価で上限まで。
      //    保存済みの曲も上限の数に含める）
      DownloadedCollectionRecord? offlineRecord;
      if (!excluded.contains(smartOfflineMixCollectionId)) {
        var recent = const <YtmTrack>[];
        var recentUnavailable = false;
        var recentFailed = false;
        if (state.smartSettings.includeRecentlyPlayed) {
          try {
            final history = await _api.fetchPlaybackHistory();
            if (!stillValid()) return 0;
            if (history == null) {
              final authNow = ref.read(authControllerProvider);
              if (authNow.isLoading || !authNow.isSignedIn) {
                _smartRefreshPendingAuth = true;
                return 0;
              }
              // ログイン済みだが最近再生を取得できない形態
              recentUnavailable = true;
            } else if (history.isEmpty) {
              recentFailed = true;
            } else {
              recent = history;
            }
          } catch (_) {
            recentFailed = true;
          }
        }
        List<YtmTrack>? liked;
        try {
          final fetched = await _api.fetchLikedSongs();
          if (!stillValid()) return 0;
          if (fetched.isNotEmpty) liked = fetched;
        } catch (_) {}
        // どちらか一方でも失敗したら Offline Mix 全体を保持する
        if (!recentFailed && liked != null) {
          final chosen = <YtmTrack>[];
          final seen = <String>{};
          if (!recentUnavailable) {
            for (final track in dedupePlayableTracks(recent)) {
              if (chosen.length >= 20 || chosen.length >= maxTracks) break;
              if (seen.add(track.videoId)) chosen.add(track);
            }
          }
          for (final track in dedupePlayableTracks(liked)) {
            if (chosen.length >= maxTracks) break;
            if (seen.add(track.videoId)) chosen.add(track);
          }
          if (chosen.isNotEmpty) {
            offlineRecord = DownloadedCollectionRecord.withTracks(
              id: smartOfflineMixCollectionId,
              title: 'Offline Mix',
              isPlaylist: true,
              isSmart: true,
              tracks: chosen,
              downloadedAt: DateTime.now().toUtc(),
            );
            queueTracks(chosen);
          }
        }
      }

      // 2. ライブラリのプレイリスト・アルバム・シングル・ミックス（全件・全曲）
      var librarySucceeded = false;
      final libraryPresentIds = <String>{};
      final libraryRecords = <String, DownloadedCollectionRecord>{};
      try {
        final shelves = await _api.fetchLibrary();
        if (!stillValid()) return 0;
        // 一覧が空の回は取得失敗として、ライブラリ側だけ保持する
        if (shelves.isNotEmpty) {
          final candidates = <YtmTrack>[];
          final seenBrowseIds = <String>{};
          for (final shelf in shelves) {
            for (final item in shelf.items) {
              final bid = item.browseId?.trim() ?? '';
              // 本家の「高く評価した音楽」（LM）は Offline Mix の高評価と
              // 同じ中身なので、まとまりを重ねて作らない。アーティストも対象外
              if (!item.isCollection ||
                  bid.isEmpty ||
                  item.isArtist ||
                  _isLikedMusicPlaylist(bid) ||
                  !seenBrowseIds.add(bid)) {
                continue;
              }
              candidates.add(item);
            }
          }
          // 対象コレクションが 1 件も無い一覧も、取得失敗として保持する
          // （本当に全て消えた場合は手動削除で整理できる）
          librarySucceeded = candidates.isNotEmpty;
          for (final col in candidates) {
            final bid = col.browseId!.trim();
            libraryPresentIds.add(bid);
            // 除外中と手動保存済みは収集自体を行わない
            if (excluded.contains(bid)) continue;
            final existing = state.collections[bid];
            if (existing != null && !existing.isSmart) continue;
            try {
              final tracks = await _api.fetchBrowseTracks(bid);
              if (!stillValid()) return 0;
              final playable = dedupePlayableTracks(tracks);
              // 空は取得失敗として既存を保持する
              if (playable.isEmpty) continue;
              libraryRecords[bid] = DownloadedCollectionRecord.withTracks(
                id: bid,
                title: col.title,
                isPlaylist: YtmItemType.fromBrowseId(bid) != YtmItemType.album,
                isSmart: true,
                tracks: playable,
                subtitle: col.artist.isNotEmpty ? col.artist : col.subtitle,
                artworkUrl: col.artworkUrl,
                downloadedAt: DateTime.now().toUtc(),
              );
              queueTracks(playable);
            } catch (_) {}
          }
        }
      } catch (_) {}
      if (!stillValid()) return 0;

      // 反映は順番待ちの中で、その時点の最新の記録から始める
      final applied =
          await _withRecordLock<({List<String> ids, Set<String> trackIds})?>(
            () async {
              if (!stillValid()) return null;
              final nextCollections =
                  Map<String, DownloadedCollectionRecord>.from(
                    state.collections,
                  );
              final cleanupCandidates = <String>{};
              final appliedIds = <String>[];
              final appliedTrackIds = <String>{};
              final enqueueIds = {for (final t in toEnqueue) t.videoId};

              void applyRecord(DownloadedCollectionRecord rec) {
                final existing = nextCollections[rec.id];
                // 取得中に手動保存された記録は置き換えない
                if (existing != null && !existing.isSmart) return;
                // 取得中に削除された曲は入れ直さない
                final current = [
                  for (final t in rec.tracks)
                    if (!_removedDuringSmartRefresh.contains(t.videoId) &&
                        (state.isDownloaded(t.videoId) ||
                            state.isDownloading(t.videoId) ||
                            enqueueIds.contains(t.videoId)))
                      t,
                ];
                if (current.isEmpty) return;
                if (existing != null) {
                  final currentIds = {for (final t in current) t.videoId};
                  cleanupCandidates.addAll(
                    existing.trackIds.where((id) => !currentIds.contains(id)),
                  );
                }
                nextCollections[rec.id] = rec.copyWith(
                  tracks: current,
                  revision: (existing?.revision ?? 0) + 1,
                );
                _bumpImageJob(rec.id);
                appliedIds.add(rec.id);
                appliedTrackIds.addAll(current.map((t) => t.videoId));
              }

              if (offlineRecord != null) {
                final before = appliedIds.length;
                applyRecord(offlineRecord);
                if (appliedIds.length > before) {
                  // 旧版の「最近再生」「高評価」のまとまりは Offline Mix へ寄せて消す
                  for (final legacyId in legacySmartCollectionIds) {
                    final legacy = nextCollections[legacyId];
                    if (legacy != null && legacy.isSmart) {
                      nextCollections.remove(legacyId);
                      cleanupCandidates.addAll(legacy.trackIds);
                      _bumpImageJob(legacyId);
                    }
                  }
                }
              }

              // 以前の版が作った「高く評価した音楽」の重複のまとまりを片付ける
              for (final rec in nextCollections.values.toList()) {
                if (rec.isSmart && _isLikedMusicPlaylist(rec.id)) {
                  nextCollections.remove(rec.id);
                  cleanupCandidates.addAll(rec.trackIds);
                  _bumpImageJob(rec.id);
                }
              }

              if (librarySucceeded) {
                for (final rec in libraryRecords.values) {
                  applyRecord(rec);
                }
                // 一覧から消えた・除外中のスマートのまとまりを整理する。
                // 手動の記録は消さない
                final toRemove = <String>[
                  for (final rec in nextCollections.values)
                    if (rec.isSmart &&
                        rec.id != smartOfflineMixCollectionId &&
                        !legacySmartCollectionIds.contains(rec.id) &&
                        (state.smartExcludedCollectionIds.contains(rec.id) ||
                            !libraryPresentIds.contains(rec.id)))
                      rec.id,
                ];
                for (final id in toRemove) {
                  final removed = nextCollections.remove(id);
                  if (removed != null) {
                    cleanupCandidates.addAll(removed.trackIds);
                    _bumpImageJob(id);
                  }
                }
              }

              final succeeded =
                  librarySucceeded ||
                  appliedIds.contains(smartOfflineMixCollectionId);
              final updatedSettings = succeeded
                  ? state.smartSettings.copyWith(
                      lastRefreshedAt: DateTime.now().toUtc(),
                    )
                  : state.smartSettings;
              state = state.copyWith(
                collections: nextCollections,
                smartSettings: updatedSettings,
              );
              _schedulePersistCollections();
              if (succeeded) _schedulePersistSmartSettings(updatedSettings);

              // 外れた曲は、他の所有が無ければ実体削除する。所有は
              // 削除直前に判定し直し、整理中に単曲予約・他まとまり
              // 所有が増えた曲は消さない
              for (final id in cleanupCandidates) {
                if (_isOwnedForCleanup(id) ||
                    _removedDuringSmartRefresh.contains(id)) {
                  continue;
                }
                if (state.isDownloaded(id) ||
                    state.activeTasks.containsKey(id)) {
                  await _deleteTrackLocked(id, pruneCollections: false);
                  if (!ref.mounted) break;
                }
              }
              return (ids: appliedIds, trackIds: appliedTrackIds);
            },
          );
      if (applied == null || !ref.mounted) return 0;
      // Turned off (and maybe on again) while the records were being applied:
      // queue nothing here. If it is on again, the next refresh queues them.
      if (!state.smartSettings.enabled || _smartRefreshAgain) {
        _schedulePruneCollections();
        return 0;
      }

      final enqueue = [
        for (final t in toEnqueue)
          if (applied.trackIds.contains(t.videoId) &&
              !_removedDuringSmartRefresh.contains(t.videoId))
            t,
      ];
      var totalAdded = 0;
      if (enqueue.isNotEmpty) {
        totalAdded = await downloadTracks(
          enqueue,
          priority: DownloadPriority.smart,
        );
      }
      unawaited(_cleanupUnusedImages());
      for (final id in applied.ids) {
        unawaited(_fetchCollectionImages(id));
      }
      return totalAdded;
    } finally {
      if (refreshStarted) {
        unawaited(_backfillRecordDurations());
      }
      if (ref.mounted) {
        state = state.copyWith(isSmartRefreshing: false);
        // Also when it was turned off and on again during this refresh.
        final refreshAgain = _smartRefreshAgain;
        _smartRefreshAgain = false;
        // 取得中にログインし直していたら、見送った更新を改めて試みる
        final authNow = ref.read(authControllerProvider);
        if (state.smartSettings.enabled &&
            (refreshAgain ||
                (_smartRefreshPendingAuth &&
                    !authNow.isLoading &&
                    authNow.isSignedIn))) {
          unawaited(refreshSmartDownloads());
        }
      }
    }
  }

  /// 本家の「高く評価した音楽」（高評価した曲と同じ中身）のプレイリストか。
  static bool _isLikedMusicPlaylist(String browseId) =>
      browseId == 'LM' || browseId == 'VLLM';

  /// 単曲をオフライン保存キューに追加する（1 曲だけで保存した曲として記録する）。
  ///
  /// 記録の順番待ちは待たない。単曲の印の予約と状態への反映、タスク作成と
  /// キュー投入を先に行い、印の確定だけを順番待ちへ後追いで入れる。
  /// 永続化は単曲の印 → 待機キューの順で同じ直列チェーンへ投入する。
  /// 実行中スマートが音声受信完了前なら待機へ戻して割り込む。
  Future<void> downloadTrack(YtmTrack track) async {
    // ライブ配信（ステーション）は保存できない。
    if (!track.isPlayable || track.isLiveStream || !ref.mounted) return;
    final id = track.videoId;
    // すでに保存済み・保存中でも先に単曲の印を付ける（まとまりで保存中の曲を
    // 単曲でも保存した場合に、後のまとまりの削除で消えないように）
    final alreadyReserved = state.standaloneReservationIds.contains(id);
    state = state.copyWith(
      standaloneTrackIds: Set.unmodifiable({...state.standaloneTrackIds, id}),
      standaloneReservationIds: Set.unmodifiable({
        ...state.standaloneReservationIds,
        id,
      }),
    );
    _schedulePersistStandalone();
    if (!alreadyReserved) _scheduleStandaloneConfirmation(id);
    // Re-pump lyrics queue in case this track's lyrics were held as smart-only.
    _pumpLyricsQueue();
    // 削除実行中は古い記録がまだ残っていても再投入として扱う
    // （削除完了後に起動する）
    if (state.isDownloaded(id) && !_deletingIds.contains(id)) return;

    final existing = state.activeTasks[id];
    if (existing != null && existing.status == DownloadTaskStatus.downloading) {
      // 同曲実行中: スマートなら再起動せず単曲手動へ昇格する。
      // 手動（単曲・まとまり）はそのまま、単曲の印だけ付ける。
      if (existing.priority == DownloadPriority.smart) {
        state = state.copyWith(
          activeTasks: {
            ...state.activeTasks,
            id: existing.copyWith(
              priority: DownloadPriority.singleManual,
              clearRetryAt: true,
              retryCount: 0,
            ),
          },
        );
        _schedulePersistPendingQueue();
      }
      return;
    }
    if (existing != null && existing.status == DownloadTaskStatus.queued) {
      // 待機中スマート・まとまり手動は単曲手動へ昇格し、単曲手動の
      // 位置（昇格時点の順序）へ移す。
      if (existing.priority != DownloadPriority.singleManual) {
        state = state.copyWith(
          activeTasks: {
            ...state.activeTasks,
            // 手動昇格では再試行待ちを取り消して即時対象にする
            id: existing.copyWith(
              priority: DownloadPriority.singleManual,
              sequence: _takeSequence(),
              clearRetryAt: true,
              retryCount: 0,
            ),
          },
        );
        _schedulePersistPendingQueue();
      } else if (existing.isRetryWaiting) {
        // Asking again for a song waiting after a slow transfer starts it now.
        state = state.copyWith(
          activeTasks: {
            ...state.activeTasks,
            id: existing.copyWith(clearRetryAt: true, retryCount: 0),
          },
        );
        _schedulePersistPendingQueue();
      }
      _interruptSmartForSingleManual(id);
      return;
    }

    // 未投入・失敗は単曲手動として（再）投入する。失敗の再投入では
    // 進捗・局面・受信完了フラグを戻した新しいタスクにする。
    final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
    nextTasks[id] = DownloadProgress(
      track: track,
      status: DownloadTaskStatus.queued,
      progress: 0.0,
      priority: DownloadPriority.singleManual,
      sequence: _takeSequence(),
    );
    _pendingQueue.removeWhere((t) => t.videoId == id);
    _cancelledDuringLoad.remove(id);
    _deletedDuringLoad.remove(id);
    state = state.copyWith(activeTasks: nextTasks);
    _pendingQueue.add(track);
    _schedulePersistPendingQueue();
    _interruptSmartForSingleManual(id);
  }

  /// 単曲手動の投入に合わせて、実行中スマートへ割り込む。
  ///
  /// 音声受信完了前（ストリーム解決中・音声受信中）のスマートだけを
  /// 失敗にせず待機へ戻す。進捗は 0 へ戻し、歌詞タスクは破棄して
  /// 再開時の通常経路で再投入する。再試行回数は数えない（失敗扱いに
  /// しない）。保存局面（受信完了後・ジャケット待ち・保存中）と
  /// 実行中手動には割り込まず、完了直後のポンプで単曲手動を起動する。
  ///
  /// 割り込み時はキャンセル完了（実行枠の解放）を待ってからポンプし、
  /// 世代抑止で戻したスマートが先に再起動しないようにする。待ち手は
  /// 単曲手動の成否・キャンセル・削除によらず終了時に抑止を解いて
  /// ポンプするので、単曲が消えていれば戻したスマートが再開する。
  ///
  /// While smart downloads are off the running one is not interrupted, because
  /// it would have to start again later.
  void _interruptSmartForSingleManual(String singleId) {
    if (_isSmartOff) {
      _pumpQueue();
      return;
    }
    String? runningSmartId;
    for (final runningId in _runningIds) {
      if (runningId == singleId) continue;
      final task = state.activeTasks[runningId];
      if (task != null &&
          task.status == DownloadTaskStatus.downloading &&
          task.priority == DownloadPriority.smart &&
          !task.audioReceived) {
        runningSmartId = runningId;
        break;
      }
    }
    if (runningSmartId == null) {
      _pumpQueue();
      return;
    }
    _suspendRunningSmartAudio(runningSmartId, cancelIfSmartOff: false);
  }

  /// Moves a running smart audio download (before audioReceived) back to
  /// queued without counting a failure or retry, and waits for the previous
  /// run to exit before pumping again so concurrency stays at 1.
  void _suspendRunningSmartAudio(
    String smartId, {
    required bool cancelIfSmartOff,
  }) {
    if (_interruptingIds.contains(smartId)) return;
    final smartTask = state.activeTasks[smartId];
    if (smartTask == null ||
        smartTask.status != DownloadTaskStatus.downloading ||
        smartTask.priority != DownloadPriority.smart ||
        smartTask.audioReceived) {
      return;
    }
    _interruptingIds.add(smartId);
    _interruptWaiters++;

    state = state.copyWith(
      activeTasks: {
        ...state.activeTasks,
        smartId: smartTask.copyWith(
          status: DownloadTaskStatus.queued,
          progress: 0.0,
          phase: DownloadPhase.normal,
          audioReceived: false,
          clearError: true,
        ),
      },
    );
    // Keep sequence and retryCount intact when returning to the queue.
    _pendingQueue.removeWhere((t) => t.videoId == smartId);
    _pendingQueue.insert(0, smartTask.track);
    // Discard held/running lyrics and bump generation so stale results drop.
    _bumpGeneration(smartId);
    _cancelLyricsTask(smartId);
    for (final tokens in [_audioTokens, _artworkTokens]) {
      final token = tokens[smartId];
      if (token != null && !token.isCancelled) {
        token.cancel('interrupted');
      }
    }
    _schedulePersistPendingQueue();
    if (cancelIfSmartOff && _isSmartOff) {
      _cancelWaitingSmartDownloads();
    }

    final runningFuture = _runningFutures[smartId];
    unawaited(() async {
      try {
        await runningFuture;
      } catch (_) {
        // Wait for the cancelled run to unwind; it does not count as a failure.
      } finally {
        _interruptingIds.remove(smartId);
        _interruptWaiters--;
        if (!_disposed && ref.mounted) {
          _pumpQueue();
        }
      }
    }());
  }

  /// プレイリスト・アルバムを手動のまとまりとして記録し（全曲の情報つき）、
  /// 曲の保存と画像の取得を始める。[tracks] は読み込みを終えた全曲。
  Future<int> saveCollection({
    required String id,
    required String title,
    required bool isPlaylist,
    required List<YtmTrack> tracks,
    String? subtitle,
    String? artworkUrl,
  }) async {
    final cleanId = id.trim();
    final cleanTitle = title.trim();
    final playable = dedupePlayableTracks(tracks);
    if (cleanId.isEmpty || cleanTitle.isEmpty || playable.isEmpty) {
      return downloadTracks(playable);
    }
    await _withRecordLock(() async {
      if (!ref.mounted) return;
      final existing = state.collections[cleanId];
      final record = DownloadedCollectionRecord.withTracks(
        id: cleanId,
        title: cleanTitle,
        isPlaylist: isPlaylist,
        tracks: playable,
        subtitle: subtitle?.trim(),
        artworkUrl: artworkUrl?.trim(),
        downloadedAt: DateTime.now().toUtc(),
        revision: (existing?.revision ?? 0) + 1,
      );
      final nextCollections = Map<String, DownloadedCollectionRecord>.from(
        state.collections,
      )..[cleanId] = record;
      // スマートのまとまりと同じ曲を持つことは許し、削除時の持ち主判定で
      // 整合を取る。同じ ID を手動保存したら除外リストからも外す
      final excludedChanged = state.smartExcludedCollectionIds.contains(
        cleanId,
      );
      _bumpImageJob(cleanId);
      state = state.copyWith(
        collections: nextCollections,
        smartExcludedCollectionIds: excludedChanged
            ? Set.unmodifiable(
                Set<String>.from(state.smartExcludedCollectionIds)
                  ..remove(cleanId),
              )
            : null,
      );
      _schedulePersistCollections();
      if (excludedChanged) _schedulePersistSmartExcluded();
    });
    if (!ref.mounted) return 0;
    final added = await downloadTracks(playable);
    // Wake held lyrics even when every track in the collection is already saved
    // (downloadTracks skips saved tracks and would not pump the lyrics queue).
    _pumpLyricsQueue();
    unawaited(_cleanupUnusedImages());
    unawaited(_fetchCollectionImages(cleanId));
    return added;
  }

  /// プレイリスト・アルバム単位で一括ダウンロードする（[saveCollection] と同じ）。
  Future<int> downloadCollection({
    required String id,
    required String title,
    required bool isPlaylist,
    required List<YtmTrack> tracks,
    String? subtitle,
    String? artworkUrl,
  }) => saveCollection(
    id: id,
    title: title,
    isPlaylist: isPlaylist,
    tracks: tracks,
    subtitle: subtitle,
    artworkUrl: artworkUrl,
  );

  /// 裏の読み込みで得た本家の一覧 [tracks] で、まとまりの曲の情報を更新する。
  ///
  /// 記録がもう無い、または `revision` が [baseRevision] と違う（読み込み中に
  /// ほかの変更があった）ときは何もせず null を返す。
  Future<DownloadedCollectionRecord?> updateCollectionTracks(
    String id,
    List<YtmTrack> tracks, {
    required int baseRevision,
  }) {
    return _withRecordLock(() async {
      if (!ref.mounted) return null;
      final current = state.collections[id];
      if (current == null || current.revision != baseRevision) return null;
      final merged = mergeCollectionTracks(
        current: current,
        online: tracks,
        keep: (vid) => state.isDownloaded(vid) || state.isDownloading(vid),
        fallbackTrack: (vid) =>
            state.items[vid]?.track ?? state.activeTasks[vid]?.track,
      );
      if (merged.isEmpty) return null;
      final next = current.copyWith(
        tracks: merged,
        revision: current.revision + 1,
      );
      _bumpImageJob(id);
      state = state.copyWith(collections: {...state.collections, id: next});
      _schedulePersistCollections();
      unawaited(_cleanupUnusedImages());
      unawaited(_fetchCollectionImages(id));
      return next;
    });
  }

  /// まとまりを削除する。ほかのまとまり（手動・スマートとも）にも入っている
  /// 曲と、1 曲だけで保存した曲は残す。保存中・待機中の曲は取り消す。
  /// スマートのまとまりは除外リストにも加える。
  Future<void> deleteCollection(String id) {
    if (state.collections[id]?.isSmart ?? false) {
      return deleteSmartCollection(id);
    }
    return _withRecordLock(() => _deleteCollectionLocked(id));
  }

  /// まとまりを削除する（記録の順番待ちの中で呼ぶ）。
  Future<void> _deleteCollectionLocked(String id) async {
    if (!ref.mounted) return;
    final rec = state.collections[id];
    if (rec == null) return;
    if (rec.isSmart) {
      _smartGeneration++;
      if (!state.smartExcludedCollectionIds.contains(id)) {
        state = state.copyWith(
          smartExcludedCollectionIds: Set.unmodifiable({
            ...state.smartExcludedCollectionIds,
            id,
          }),
        );
        _schedulePersistSmartExcluded();
      }
    }
    _bumpImageJob(id);
    _deferredCollectionImageIds.remove(id);
    final nextCollections = Map<String, DownloadedCollectionRecord>.from(
      state.collections,
    )..remove(id);
    state = state.copyWith(collections: nextCollections);
    _schedulePersistCollections();
    for (final vid in rec.trackIds) {
      // 削除中に単曲予約・他まとまり所有が増えた曲は消さない
      if (_isOwnedForCleanup(vid)) continue;
      if (state.isDownloaded(vid) || state.activeTasks.containsKey(vid)) {
        await _deleteTrackLocked(vid);
        if (!ref.mounted) return;
      }
    }
    await _cleanupUnusedImages();
  }

  /// 記録の無い自動のまとまり（「ダウンロードした曲」など）の曲をまとめて削除する。
  Future<void> deleteTracks(Iterable<String> videoIds) {
    final ids = videoIds.toList(growable: false);
    return _withRecordLock(() async {
      for (final vid in ids) {
        if (!ref.mounted) return;
        await _deleteTrackLocked(vid);
      }
    });
  }

  /// 複数曲を一括ダウンロードする。[priority] は投入種別を表し、
  /// 既定はまとまり手動。単曲手動は [downloadTrack] を使う。
  ///
  /// 遷移は投入種別を保持して行う。待機中・実行中スマートはまとまり
  /// 手動で昇格し（実行中は再起動しない）、単曲手動は降格しない。
  /// 失敗は手動投入（単曲・まとまり）で再投入し、優先度は降格させず
  /// 失敗タスクと投入種別の高い方を保つ。スマート投入では手動失敗を
  /// 消したり降格したりせず、失敗表示を残す。保存済みは何もしない。
  Future<int> downloadTracks(
    List<YtmTrack> tracks, {
    DownloadPriority priority = DownloadPriority.manual,
  }) async {
    var added = 0;
    var changed = false;
    final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
    for (final track in tracks) {
      // ライブ配信（ステーション）は保存できない（まとまり・スマートも同じ）。
      if (!track.isPlayable || track.isLiveStream) continue;
      final id = track.videoId;
      if (state.isDownloaded(id) && !_deletingIds.contains(id)) continue;
      final existingTask = nextTasks[id];
      if (existingTask != null &&
          (existingTask.status == DownloadTaskStatus.queued ||
              existingTask.status == DownloadTaskStatus.downloading)) {
        // 昇格は優先度が上がる場合だけ。待機中は昇格時点の順序へ移し、
        // 実行中は順序も実行もそのまま優先度だけ上げる。
        if (priority.rank < existingTask.priority.rank) {
          // 手動昇格では再試行待ちを取り消して即時対象にする。
          // スマート投入（同優先度）では再開時刻を維持する。
          nextTasks[id] = existingTask.copyWith(
            priority: priority,
            sequence: existingTask.status == DownloadTaskStatus.queued
                ? _takeSequence()
                : existingTask.sequence,
            clearRetryAt: true,
            retryCount: 0,
          );
          changed = true;
        }
        continue;
      }
      if (existingTask != null &&
          existingTask.status == DownloadTaskStatus.failed &&
          priority == DownloadPriority.smart &&
          existingTask.priority.isManual) {
        // スマート投入では手動失敗を消したり降格したりしない
        continue;
      }
      // 失敗の再投入では優先度を降格させない。単曲手動で失敗した曲を
      // まとまり手動に含めて再投入しても、単曲手動のまま再開する。
      final effectivePriority =
          existingTask != null &&
              existingTask.status == DownloadTaskStatus.failed &&
              existingTask.priority.rank < priority.rank
          ? existingTask.priority
          : priority;
      nextTasks[id] = DownloadProgress(
        track: track,
        status: DownloadTaskStatus.queued,
        progress: 0.0,
        priority: effectivePriority,
        sequence: _takeSequence(),
      );
      _cancelledDuringLoad.remove(id);
      _deletedDuringLoad.remove(id);
      _pendingQueue.removeWhere((t) => t.videoId == id);
      _pendingQueue.add(track);
      added++;
      changed = true;
    }
    if (changed) {
      state = state.copyWith(activeTasks: nextTasks);
      _schedulePersistPendingQueue();
      _pumpQueue();
      if (priority.isManual) {
        _pumpLyricsQueue();
      }
    }
    return added;
  }

  /// 実行中または待機中のダウンロードをキャンセルする。
  /// 歌詞枠のタスクも一緒に取り消す。
  void cancelDownload(String videoId) {
    _cancelledDuringLoad.add(videoId);
    if (state.isSmartRefreshing) _removedDuringSmartRefresh.add(videoId);
    _bumpGeneration(videoId);
    _pendingQueue.removeWhere((t) => t.videoId == videoId);
    for (final tokens in [_audioTokens, _artworkTokens]) {
      final token = tokens.remove(videoId);
      if (token != null && !token.isCancelled) {
        token.cancel('cancelled');
      }
    }
    _cancelLyricsTask(videoId);
    if (state.activeTasks.containsKey(videoId)) {
      final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks)
        ..remove(videoId);
      state = state.copyWith(activeTasks: nextTasks);
      // 記録の整理は記録の順番待ちの中で行う
      _schedulePruneCollections();
    }
    _schedulePersistPendingQueue();
    // 再試行待ちの取り消しで起床タイマーを組み直し、手動が空になれば
    // 後回しにしたコレクション画像取得を再開する
    // Pump instead of only rescheduling: another retry may already be due with
    // its timer not fired yet, and rescheduling alone would drop it.
    _pumpQueue();
    _resumeDeferredCollectionImages();
  }

  /// 歌詞枠のタスクを取り消す（世代は呼び出し側で進める）。
  void _cancelLyricsTask(String videoId) {
    _lyricsQueue.removeWhere((t) => t.videoId == videoId);
    _heldLyrics.remove(videoId);
    final token = _lyricsTokens.remove(videoId);
    if (token != null && !token.isCancelled) {
      token.cancel('cancelled');
    }
    _lyricsRunningIds.remove(videoId);
    if (!_disposed && ref.mounted && state.lyricsTasks.containsKey(videoId)) {
      state = state.copyWith(
        lyricsTasks: Map<String, LyricsDownloadTask>.from(state.lyricsTasks)
          ..remove(videoId),
      );
    }
    _schedulePersistLyricsQueue();
  }

  /// 保存済みで歌詞未取得の曲の歌詞を再取得する。
  void retryLyrics(YtmTrack track) {
    final id = track.videoId;
    final rec = state.items[id];
    if (rec == null || rec.hasLyrics) return;
    final existing = state.lyricsTasks[id];
    if (existing != null && existing.status != LyricsTaskStatus.failed) {
      return;
    }
    _enqueueLyricsTask(track);
  }

  /// 歌詞枠へ投入する（待機中・実行中は重複投入しない。失敗は置き換える）。
  void _enqueueLyricsTask(YtmTrack track) {
    if (_disposed || !ref.mounted) return;
    final id = track.videoId;
    final existing = state.lyricsTasks[id];
    if (existing != null && existing.status != LyricsTaskStatus.failed) {
      return;
    }
    _lyricsQueue.removeWhere((t) => t.videoId == id);
    _lyricsQueue.add(track);
    state = state.copyWith(
      lyricsTasks: {
        ...state.lyricsTasks,
        id: LyricsDownloadTask(track: track, status: LyricsTaskStatus.queued),
      },
    );
    _schedulePersistLyricsQueue();
    _pumpLyricsQueue();
  }

  void _pumpLyricsQueue() {
    if (_disposed || !ref.mounted) return;
    while (_lyricsRunningIds.isEmpty && _lyricsQueue.isNotEmpty) {
      var launchIdx = -1;
      for (var i = 0; i < _lyricsQueue.length; i++) {
        final candidate = _lyricsQueue[i];
        final id = candidate.videoId;
        final task = state.lyricsTasks[id];
        if (task == null || task.status != LyricsTaskStatus.queued) {
          _lyricsQueue.removeAt(i);
          i--;
          continue;
        }
        if (_lyricsRunningIds.contains(id)) continue;
        if (state.smartHold != SmartDownloadHoldReason.none &&
            _isSmartOnlyTrack(id)) {
          continue;
        }
        launchIdx = i;
        break;
      }
      if (launchIdx < 0) break;
      final next = _lyricsQueue.removeAt(launchIdx);
      final id = next.videoId;
      final task = state.lyricsTasks[id]!;
      _lyricsRunningIds.add(id);
      state = state.copyWith(
        lyricsTasks: {
          ...state.lyricsTasks,
          id: task.copyWith(status: LyricsTaskStatus.downloading),
        },
      );
      _schedulePersistLyricsQueue();
      unawaited(_runLyricsTask(next));
    }
    _syncInternetProbeTimer();
  }

  Future<void> _runLyricsTask(YtmTrack track) async {
    final id = track.videoId;
    final generation = _generationOf(id);
    final token = CancelToken();
    _lyricsTokens[id] = token;
    bool stale() =>
        _disposed || !ref.mounted || generation != _generationOf(id);
    try {
      final outcome = await _fetchLyricsForTrack(track, cancelToken: token);
      if (stale()) return;
      if (outcome == null) {
        // 取得失敗・見つからない場合は音声に影響させず、再試行できる形で残す
        final task = state.lyricsTasks[id];
        if (task != null) {
          state = state.copyWith(
            lyricsTasks: {
              ...state.lyricsTasks,
              id: task.copyWith(status: LyricsTaskStatus.failed),
            },
          );
        }
        return;
      }
      if (!state.items.containsKey(id)) {
        // 音声保存前: 結果を保持し、音声保存時に一緒に保存する
        if (stale()) return;
        _heldLyrics[id] = (generation: generation, outcome: outcome);
        state = state.copyWith(
          lyricsTasks: Map<String, LyricsDownloadTask>.from(state.lyricsTasks)
            ..remove(id),
        );
        return;
      }
      if (stale()) return;
      final saved = await _store.saveLyrics(id, outcome);
      if (stale()) return;
      if (saved && state.items.containsKey(id)) {
        state = state.copyWith(
          items: {
            ...state.items,
            id: state.items[id]!.copyWith(hasLyrics: true),
          },
          lyricsTasks: Map<String, LyricsDownloadTask>.from(state.lyricsTasks)
            ..remove(id),
        );
      } else {
        state = state.copyWith(
          lyricsTasks: Map<String, LyricsDownloadTask>.from(state.lyricsTasks)
            ..remove(id),
        );
      }
    } catch (_) {
      if (!stale()) {
        final task = state.lyricsTasks[id];
        if (task != null) {
          state = state.copyWith(
            lyricsTasks: {
              ...state.lyricsTasks,
              id: task.copyWith(status: LyricsTaskStatus.failed),
            },
          );
        }
      }
    } finally {
      if (identical(_lyricsTokens[id], token)) {
        _lyricsTokens.remove(id);
        _lyricsRunningIds.remove(id);
      }
      if (!_disposed && ref.mounted) {
        _schedulePersistLyricsQueue();
        _pumpLyricsQueue();
      }
    }
  }

  /// 保存済み 1 曲を削除する（単曲の印も外す）。
  Future<void> deleteDownload(String videoId) {
    _deletedDuringLoad.add(videoId);
    if (state.isSmartRefreshing) _removedDuringSmartRefresh.add(videoId);
    return _withRecordLock(() => _deleteTrackLocked(videoId));
  }

  /// 1 曲を削除する（記録の順番待ちの中で呼ぶ）。
  /// [pruneCollections] が false のときは、保存済み・保存中の曲が無い
  /// まとまりの記録も残す（スマート更新の反映直後など、保存キュー投入前）。
  Future<void> _deleteTrackLocked(
    String videoId, {
    bool pruneCollections = true,
  }) async {
    _deletedDuringLoad.add(videoId);
    // 削除実行中は当該曲の再投入を起動させず、削除完了後に始める。
    // 削除中に単曲予約・新しいタスクが入った場合は、後始末でそれらを
    // 消さない（下の判定）。
    _deletingIds.add(videoId);
    try {
      await _deleteTrackLockedInner(
        videoId,
        pruneCollections: pruneCollections,
      );
    } finally {
      _deletingIds.remove(videoId);
      if (!_disposed && ref.mounted) {
        _schedulePersistPendingQueue();
        _rescheduleRetryWakeTimer();
        _pumpQueue();
        _resumeDeferredCollectionImages();
      }
    }
  }

  Future<void> _deleteTrackLockedInner(
    String videoId, {
    bool pruneCollections = true,
  }) async {
    // 世代を進めてから歌詞タスクを取り消し、保存中の歌詞が復活しないようにする
    cancelDownload(videoId);
    await _store.deleteTrack(videoId);
    if (!ref.mounted) return;
    // 削除中に再投入されたタスクがある場合は、単曲の印と予約を残す。
    // 古い記録（items）は消し、新しいダウンロードが完了後に登録し直す。
    final requeuedDuringDelete = state.activeTasks.containsKey(videoId);
    final nextItems = Map<String, DownloadedTrackRecord>.from(state.items)
      ..remove(videoId);
    final nextArt = Map<String, String>.from(state.offlineArtworkUrls)
      ..remove(videoId);
    final prevCollectionCount = state.collections.length;
    final nextCollections = pruneCollections
        ? _pruneEmptyCollections(
            state.collections,
            items: nextItems,
            activeTasks: state.activeTasks,
          )
        : state.collections;
    final standaloneChanged =
        !requeuedDuringDelete && state.standaloneTrackIds.contains(videoId);
    final reservationChanged =
        !requeuedDuringDelete &&
        state.standaloneReservationIds.contains(videoId);
    state = state.copyWith(
      items: nextItems,
      offlineArtworkUrls: nextArt,
      collections: nextCollections,
      standaloneTrackIds: standaloneChanged
          ? Set.unmodifiable(
              Set<String>.from(state.standaloneTrackIds)..remove(videoId),
            )
          : null,
      standaloneReservationIds: reservationChanged
          ? Set.unmodifiable(
              Set<String>.from(state.standaloneReservationIds)..remove(videoId),
            )
          : null,
    );
    if (nextCollections.length != prevCollectionCount) {
      _schedulePersistCollections();
      unawaited(_cleanupUnusedImages());
    }
    if (standaloneChanged) _schedulePersistStandalone();
    _bumpRecordsRevision();
  }

  /// 保存済みの全楽曲・記録・画像を削除する。
  Future<void> clearAllDownloads() {
    _smartGeneration++;
    _smartRefreshAgain = false;
    _imageEpoch++;
    return _withRecordLock(() async {
      _smartGeneration++;
      _smartRefreshAgain = false;
      _imageEpoch++;
      _imageJobGen.clear();
      _clearedDuringLoad = true;
      _deletedDuringLoad.clear();
      _cancelledDuringLoad.clear();
      // Empty the queue first: cancelDownload pumps, and must not start another
      // due retry that this loop is about to cancel.
      _pendingQueue.clear();
      for (final id in state.activeTasks.keys.toList(growable: false)) {
        cancelDownload(id);
      }
      for (final id in state.lyricsTasks.keys.toList(growable: false)) {
        _bumpGeneration(id);
        _cancelLyricsTask(id);
      }
      _lyricsQueue.clear();
      _heldLyrics.clear();
      _deferredCollectionImageIds.clear();
      _retryWakeTimer?.cancel();
      _retryWakeTimer = null;
      _internetProbeTimer?.cancel();
      _internetProbeTimer = null;
      _internetProbeStep = 0;
      _internetProbeRerunRequested = false;
      _sawOfflineDuringRun.clear();
      if (!ref.mounted) return;
      state = state.copyWith(
        items: const {},
        activeTasks: const {},
        lyricsTasks: const {},
        offlineArtworkUrls: const {},
        offlineImageUrls: const {},
        collections: const {},
        standaloneTrackIds: const {},
        standaloneReservationIds: const {},
      );
      _schedulePersistStandalone();
      _schedulePersistPendingQueue();
      _schedulePersistLyricsQueue();
      _schedulePersistCollections();
      _scheduleRemoveLegacySmartTrackIds();
      await _persistChain;
      await _store.clearAll();
      _bumpRecordsRevision();
    });
  }

  int _bumpImageJob(String collectionId) =>
      _imageJobGen[collectionId] = (_imageJobGen[collectionId] ?? 0) + 1;

  /// どのまとまりからも使われなくなった画像を消す。
  Future<void> _cleanupUnusedImages() async {
    if (!ref.mounted || state.offlineImageUrls.isEmpty) return;
    final collectionKeys = {
      for (final rec in state.collections.values)
        if (rec.id != smartOfflineMixCollectionId) rec.imageKey,
    };
    final thumbKeys = {
      for (final rec in state.collections.values)
        for (final vid in rec.trackIds) trackThumbImageKey(vid),
    };
    final unused = [
      for (final key in state.offlineImageUrls.keys)
        if ((key.startsWith('collection:') && !collectionKeys.contains(key)) ||
            (key.startsWith('thumb:') && !thumbKeys.contains(key)))
          key,
    ];
    if (unused.isEmpty) return;
    state = state.copyWith(
      offlineImageUrls: Map<String, String>.from(state.offlineImageUrls)
        ..removeWhere((key, _) => unused.contains(key)),
    );
    for (final key in unused) {
      try {
        await _store.deleteImage(key);
      } catch (_) {}
    }
  }

  bool _isThumbReferenced(String videoId) =>
      state.collections.values.any((rec) => rec.trackIds.contains(videoId));

  /// まとまりの画像（544px）と曲のサムネイル（120px）を取っておく。
  /// 失敗したものは飛ばし、次の保存・更新でまた取る。取り終えた時点で記録が
  /// 消えた・作業の番号が変わった（サムネイルはどこからも使われていない）
  /// ときは保存しない。
  /// 手動（単曲・まとまり）が待機・実行中かどうか。再試行待ちは含めない。
  bool get _hasManualDownloadActive => state.activeTasks.values.any(
    (task) =>
        task.priority.isManual &&
        !task.isRetryWaiting &&
        (task.status == DownloadTaskStatus.queued ||
            task.status == DownloadTaskStatus.downloading),
  );

  bool _shouldDeferCollectionImages(DownloadedCollectionRecord rec) =>
      _hasManualDownloadActive ||
      (rec.isSmart && state.smartHold != SmartDownloadHoldReason.none);

  /// 後回しにしたコレクション画像取得を、手動キューが空になった時点で
  /// 再開する（成功・失敗・キャンセルのいずれでも呼ばれる経路に置く）。
  void _resumeDeferredCollectionImages() {
    if (_disposed || !ref.mounted) return;
    if (_hasManualDownloadActive || _deferredCollectionImageIds.isEmpty) {
      return;
    }
    final toStart = <String>[];
    for (final id in _deferredCollectionImageIds.toList(growable: false)) {
      final rec = state.collections[id];
      if (rec == null) {
        _deferredCollectionImageIds.remove(id);
        continue;
      }
      if (_shouldDeferCollectionImages(rec)) continue;
      _deferredCollectionImageIds.remove(id);
      toStart.add(id);
    }
    for (final id in toStart) {
      unawaited(_fetchCollectionImages(id));
    }
  }

  Future<void> _fetchCollectionImages(String collectionId) async {
    if (kIsWeb || !ref.mounted) return;
    final rec = state.collections[collectionId];
    if (rec == null) return;
    // Defer collection image fetches while manual downloads are active or while
    // a smart collection is held for Wi-Fi / offline.
    if (_shouldDeferCollectionImages(rec)) {
      _deferredCollectionImageIds.add(collectionId);
      _syncInternetProbeTimer();
      return;
    }
    final gen = _imageJobGen[collectionId] ?? 0;
    final epoch = _imageEpoch;
    bool recordValid() =>
        ref.mounted &&
        epoch == _imageEpoch &&
        (_imageJobGen[collectionId] ?? 0) == gen &&
        state.collections.containsKey(collectionId);

    final jobs = <({String key, String url, String? videoId})>[];
    // Offline Mix の見出し画像は生成タイル固定で、代表曲ジャケットを
    // 保存しない（曲サムネイルは通常どおり取る）。
    if (collectionId != smartOfflineMixCollectionId &&
        !state.offlineImageUrls.containsKey(rec.imageKey)) {
      final rawArt = (rec.artworkUrl != null && rec.artworkUrl!.isNotEmpty)
          ? rec.artworkUrl
          : rec.tracks
                .map((t) => t.artworkUrl)
                .firstWhere(
                  (u) => u != null && u.isNotEmpty,
                  orElse: () => null,
                );
      final url = resolveSizedArtworkUrl(
        rawArt,
        targetSize: _collectionImageSize,
      );
      if (url != null && url.isNotEmpty) {
        jobs.add((key: rec.imageKey, url: url, videoId: null));
      }
    }
    for (final track in rec.tracks) {
      final key = trackThumbImageKey(track.videoId);
      if (state.offlineImageUrls.containsKey(key)) continue;
      final url = resolveSizedArtworkUrl(
        track.artworkUrl,
        targetSize: _thumbImageSize,
      );
      if (url == null || url.isEmpty) continue;
      jobs.add((key: key, url: url, videoId: track.videoId));
    }
    if (jobs.isEmpty) return;

    var ok = 0;
    var failed = 0;
    var next = 0;
    bool jobValid(({String key, String url, String? videoId}) job) {
      if (!ref.mounted || epoch != _imageEpoch) return false;
      final vid = job.videoId;
      return vid == null ? recordValid() : _isThumbReferenced(vid);
    }

    Future<void> worker() async {
      while (next < jobs.length) {
        // Let up to _imageFetchParallelism in-flight requests finish, and defer
        // subsequent jobs when manual downloads start or smart hold activates.
        final currentRec = state.collections[collectionId];
        if (currentRec == null) return;
        if (_shouldDeferCollectionImages(currentRec)) {
          _deferredCollectionImageIds.add(collectionId);
          _syncInternetProbeTimer();
          return;
        }
        final job = jobs[next++];
        if (!jobValid(job)) continue;
        try {
          final resp = await _fetchBytes(job.url, headers: const {});
          if (resp.bytes.isEmpty) {
            failed++;
            continue;
          }
          if (!jobValid(job)) continue;
          await _store.saveImage(
            job.key,
            resp.bytes,
            _normalizeImageMime(resp.contentType),
          );
          if (!jobValid(job)) {
            await _store.deleteImage(job.key);
            continue;
          }
          final url = await _store.resolveImageUrl(job.key);
          if (!jobValid(job)) {
            await _store.deleteImage(job.key);
            continue;
          }
          if (url != null && url.isNotEmpty) {
            state = state.copyWith(
              offlineImageUrls: {...state.offlineImageUrls, job.key: url},
            );
            ok++;
          }
        } catch (_) {
          failed++;
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < _imageFetchParallelism; i++) worker(),
    ]);
    DeviceLog.write(
      'downloads',
      'collection images saved=$ok failed=$failed total=${jobs.length}',
    );
  }

  /// スマート再試行待ちの起床タイマーを、最も近い再開時刻へ 1 つだけ
  /// 設定し直す。再開時刻到達でポンプし、他の投入や終了が無くても
  /// 再開する。キャンセル・削除・昇格・スマート更新・破棄の各経路から
  /// 解除／再設定される（ポンプ経由でも毎回組み直す）。
  ///
  /// Retries already due at [now] get no timer: a zero-delay timer would spin
  /// while the slot is busy. The caller must therefore have pumped with the
  /// same [now], or be followed by a pump; otherwise a due retry is stranded.
  void _rescheduleRetryWakeTimer({DateTime? now}) {
    _retryWakeTimer?.cancel();
    _retryWakeTimer = null;
    if (_disposed || !ref.mounted) return;
    final current = now ?? downloadRetryClock();
    DateTime? nearest;
    for (final task in state.activeTasks.values) {
      final retryAt = task.retryAt;
      if (task.status != DownloadTaskStatus.queued || retryAt == null) {
        continue;
      }
      if (task.priority == DownloadPriority.smart &&
          state.smartHold != SmartDownloadHoldReason.none) {
        continue;
      }
      if (!retryAt.isAfter(current)) continue;
      if (nearest == null || retryAt.isBefore(nearest)) nearest = retryAt;
    }
    if (nearest == null) return;
    // Timers drop the sub-millisecond part, so add 1 ms to avoid waking up
    // just before the retry time.
    final delay = nearest.difference(current) + const Duration(milliseconds: 1);
    _retryWakeTimer = Timer(delay, () {
      _retryWakeTimer = null;
      if (_disposed || !ref.mounted) return;
      _pumpQueue();
    });
  }

  bool _isEarlierInQueue(DownloadProgress a, DownloadProgress b) {
    final aRetryAt = a.retryAt;
    final bRetryAt = b.retryAt;
    if (aRetryAt != null && bRetryAt != null) {
      final byRetryAt = aRetryAt.compareTo(bRetryAt);
      if (byRetryAt != 0) return byRetryAt < 0;
    }
    return a.sequence < b.sequence;
  }

  /// Whether the queued song [id] could start at [now] if the slot were free.
  /// Only answers; removing stale entries stays in [_pumpQueue].
  bool _canStartNow(String id, DateTime now) {
    final task = state.activeTasks[id];
    if (task == null ||
        task.status != DownloadTaskStatus.queued ||
        state.isDownloaded(id) ||
        _deletingIds.contains(id)) {
      return false;
    }
    // キャンセル直後の旧タスクが終了するまでは同一 ID の新タスクを起動しない
    if (_runningIds.contains(id)) return false;
    // Do not start smart downloads while held for Wi-Fi / offline / check.
    if (task.priority == DownloadPriority.smart &&
        state.smartHold != SmartDownloadHoldReason.none) {
      return false;
    }
    // 再試行待ちは再開時刻を過ぎたものだけを起動対象にする
    final retryAt = task.retryAt;
    return retryAt == null || !retryAt.isAfter(now);
  }

  /// Whether a very slow transfer of [id] should give up the slot: another
  /// song can start right away and the connection itself is not slow.
  bool _shouldYieldSlowTransfer(String id) {
    if (_slowStreak >= _maxSlowStreak || _interruptingIds.contains(id)) {
      return false;
    }
    final now = downloadRetryClock();
    return _pendingQueue.any(
      (t) => t.videoId != id && _canStartNow(t.videoId, now),
    );
  }

  void _pumpQueue() {
    // One reading for both the skip decision and the wake-up timer, so that a
    // retry cannot become due in between and miss both.
    final now = downloadRetryClock();
    // 割り込み待ちの間は抑止する。待ち手が終了時に改めてポンプする。
    if (_interruptWaiters > 0) {
      _rescheduleRetryWakeTimer(now: now);
      return;
    }
    while (_runningIds.length < _maxConcurrent && _pendingQueue.isNotEmpty) {
      var launchIdx = -1;
      DownloadProgress? launchTask;
      for (var i = 0; i < _pendingQueue.length; i++) {
        final candidateId = _pendingQueue[i].videoId;
        // 削除実行中の曲は削除完了まで起動せず、古い記録が残っている
        // ことを理由に待機列から落とさない
        if (_deletingIds.contains(candidateId)) continue;
        final task = state.activeTasks[candidateId];
        if (task == null ||
            task.status != DownloadTaskStatus.queued ||
            state.isDownloaded(candidateId)) {
          _pendingQueue.removeAt(i);
          if (launchIdx > i) launchIdx--;
          i--;
          continue;
        }
        if (!_canStartNow(candidateId, now)) continue;
        // 実効順序: 単曲手動 ＞ まとまり手動 ＞ スマート、同優先度内は
        // 投入順。再試行待ち同士は再開時刻の順にする。
        if (launchTask == null ||
            task.priority.rank < launchTask.priority.rank ||
            (task.priority.rank == launchTask.priority.rank &&
                _isEarlierInQueue(task, launchTask))) {
          launchIdx = i;
          launchTask = task;
        }
      }
      if (launchIdx < 0) {
        break;
      }
      final next = _pendingQueue.removeAt(launchIdx);
      final id = next.videoId;
      _runningIds.add(id);
      final future = _runSingleDownload(next);
      _runningFutures[id] = future;
      unawaited(
        future.whenComplete(() {
          if (identical(_runningFutures[id], future)) {
            _runningFutures.remove(id);
          }
        }),
      );
    }
    _rescheduleRetryWakeTimer(now: now);
    _syncInternetProbeTimer();
  }

  void _updateTask(
    String videoId, {
    DownloadTaskStatus? status,
    double? progress,
    AppMessage? errorMessage,
    DownloadPhase? phase,
    bool? audioReceived,
    bool resetProgress = false,
    bool clearRetryAt = false,
  }) {
    if (_disposed || !ref.mounted) return;
    final current = state.activeTasks[videoId];
    if (current == null) return;
    // 進捗は同一実行内では逆行させない。実行開始・待機へ戻す遷移では
    // resetProgress で明示的に戻す。
    final nextProgress = progress == null
        ? null
        : resetProgress
        ? progress
        : (progress < current.progress ? current.progress : progress);
    final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
    nextTasks[videoId] = current.copyWith(
      status: status,
      progress: nextProgress,
      errorMessage: errorMessage,
      clearError: errorMessage == null,
      phase: phase,
      audioReceived: audioReceived,
      clearRetryAt: clearRetryAt,
    );
    state = state.copyWith(activeTasks: nextTasks);
  }

  ({String url, String mimeType, Map<String, String> headers})?
  _selectDownloadTarget(YtmStreamInfo stream) {
    final String rawUrl;
    final String rawMime;
    if (stream.isHls) {
      final fb = stream.fallbackUrl?.trim();
      if (fb == null || fb.isEmpty) {
        return null;
      }
      rawUrl = fb;
      rawMime = 'audio/mp4';
    } else {
      rawUrl = stream.url.trim();
      rawMime = stream.mimeType;
    }
    if (rawUrl.isEmpty) return null;

    final resolvedUrl = YtmInnerTubeClient.resolvePlaybackUrl(
      rawUrl,
      isWeb: kIsWeb,
    );
    final cleanMime = rawMime.split(';').first.trim();
    final Map<String, String> effectiveHeaders;
    if (kIsWeb) {
      effectiveHeaders = const <String, String>{};
    } else {
      final hasRange = stream.headers.keys.any(
        (key) => key.toLowerCase() == 'range',
      );
      effectiveHeaders = Map<String, String>.unmodifiable({
        ...stream.headers,
        if (!hasRange) 'Range': 'bytes=0-',
      });
    }
    return (
      url: resolvedUrl,
      mimeType: cleanMime.isEmpty ? 'audio/mp4' : cleanMime,
      headers: effectiveHeaders,
    );
  }

  Future<({Uint8List bytes, String mime})?> _fetchArtworkForTrack(
    YtmTrack track, {
    required CancelToken cancelToken,
  }) async {
    final artUrl = resolveSizedArtworkUrl(track.artworkUrl, targetSize: 544);
    if (artUrl == null || artUrl.isEmpty) return null;
    try {
      final artResp = await _fetchBytes(
        artUrl,
        headers: const {},
        cancelToken: cancelToken,
      );
      if (!cancelToken.isCancelled && artResp.bytes.isNotEmpty) {
        return (
          bytes: artResp.bytes,
          mime: _normalizeImageMime(artResp.contentType),
        );
      }
    } catch (_) {
      // ジャケット取得失敗時はオンラインURLフォールバックに任せる
    }
    return null;
  }

  Future<LyricsFetchOutcome?> _fetchLyricsForTrack(
    YtmTrack track, {
    required CancelToken cancelToken,
  }) async {
    try {
      final fetched = await _lyricsRepository.getLyrics(
        track.toLyricsQuery(),
        cancelToken: cancelToken,
      );
      if (!cancelToken.isCancelled &&
          fetched.document.syncLevel != LyricsSyncLevel.none &&
          fetched.document.lines.isNotEmpty) {
        return fetched;
      }
    } catch (_) {
      // 歌詞取得失敗時は通常取得へ委ねる
    }
    return null;
  }

  /// ダウンロード記録が変わったことを、最近再生・ピン側の掃除へ知らせる。
  void _bumpRecordsRevision() {
    try {
      ref.read(downloadedRecordsRevisionProvider.notifier).bump();
    } catch (_) {}
  }

  @visibleForTesting
  Future<int> backfillRecordDurationsForTest() => _backfillRecordDurations();

  /// 旧記録（durationMs が無い記録）の尺をメタデータだけで補完する。
  ///
  /// 音声は再ダウンロードせず、ストリーム解決で得た尺をストアの原子的な
  /// 尺更新で書き込む。1 回の実行で試みるのは最大 20 曲（失敗も数える）、
  /// 並行 2 件。最近再生・ピンの曲を優先する。オフラインでは開始せず、
  /// 失敗した曲は暫定尺のまま次回に再試行する。
  Future<int> _backfillRecordDurations() async {
    if (_disposed || !ref.mounted || _durationBackfillRunning) return 0;
    final candidates = <DownloadedTrackRecord>[
      for (final item in state.items.values)
        if ((item.durationMs ?? 0) <= 0) item,
    ];
    if (candidates.isEmpty) return 0;
    _durationBackfillRunning = true;
    try {
      var online = false;
      try {
        online = await ref.read(onlineCheckerProvider)();
      } catch (_) {
        online = false;
      }
      if (!online || _disposed || !ref.mounted) return 0;

      List<String> priorityIds = const [];
      try {
        priorityIds = ref
            .read(durationBackfillPriorityProvider.notifier)
            .priorityIds;
      } catch (_) {}
      final rank = <String, int>{
        for (var i = 0; i < priorityIds.length; i++) priorityIds[i]: i,
      };
      final indexed =
          <({int index, DownloadedTrackRecord record})>[
            for (var i = 0; i < candidates.length; i++)
              (index: i, record: candidates[i]),
          ]..sort((a, b) {
            final ra = rank[a.record.videoId] ?? priorityIds.length;
            final rb = rank[b.record.videoId] ?? priorityIds.length;
            if (ra != rb) return ra.compareTo(rb);
            return a.index.compareTo(b.index);
          });
      final selected = [
        for (final entry in indexed.take(_durationBackfillMaxPerRun))
          entry.record,
      ];

      var applied = 0;
      var nextIndex = 0;
      Future<void> worker() async {
        while (true) {
          if (_disposed || !ref.mounted) return;
          if (nextIndex >= selected.length) return;
          final candidate = selected[nextIndex++];
          try {
            final stream = await _api.resolveAudioStream(
              candidate.videoId,
              track: candidate.track,
            );
            final durationMs = stream?.effectiveDurationMs ?? 0;
            if (durationMs <= 0 || _disposed || !ref.mounted) continue;
            final didApply = await _withRecordLock(() async {
              final ok = await _store.updateRecordDuration(
                videoId: candidate.videoId,
                expectedDownloadedAt: candidate.downloadedAt,
                expectedDurationMs: candidate.durationMs,
                expectedDurationSeconds: candidate.track.durationSeconds,
                durationMs: durationMs,
              );
              if (!ok || !ref.mounted) return false;
              final current = state.items[candidate.videoId];
              if (current != null &&
                  current.downloadedAt.millisecondsSinceEpoch ==
                      candidate.downloadedAt.millisecondsSinceEpoch &&
                  (current.durationMs ?? 0) <= 0 &&
                  current.track.durationSeconds ==
                      candidate.track.durationSeconds) {
                state = state.copyWith(
                  items: {
                    ...state.items,
                    candidate.videoId: current.copyWith(
                      durationMs: durationMs,
                      track: current.track.copyWith(
                        durationSeconds: (durationMs / 1000).round(),
                      ),
                    ),
                  },
                );
              }
              return true;
            });
            if (didApply) applied++;
          } catch (_) {
            // 失敗した曲は暫定尺のまま残し、次回の契機で再試行する
          }
        }
      }

      final workers = selected.length < _durationBackfillParallelism
          ? selected.length
          : _durationBackfillParallelism;
      await Future.wait([for (var i = 0; i < workers; i++) worker()]);
      if (applied > 0) {
        DeviceLog.write(
          'downloads',
          'duration backfill applied=$applied attempted=${selected.length}',
        );
        _bumpRecordsRevision();
      }
      return applied;
    } finally {
      _durationBackfillRunning = false;
    }
  }

  /// 音声タスクの失敗を確定させる。スマートは最大 3 回まで間隔を置いて
  /// 自動再試行し（再試行待ちは待機状態の一種で、再開時刻と試行回数を
  /// 永続化する）、上限到達後は失敗として残して自動再試行しない
  /// （失敗は永続化せず再起動で消える。スマート更新で再候補になれば
  /// 回数を戻して再投入され、手動投入では即時対象になる）。
  /// 手動失敗は自動再試行せず、従来どおり表示する。
  /// [slowTransfer] (gave up the slot for being very slow) is the exception:
  /// manual songs then get the same automatic retries.
  /// 期限切れもここを通り、枠は実行終了で解放されて次が起動する。
  /// 割り込みによる停止は失敗に数えないため、ここには来ない。
  /// While smart downloads are off, a failed smart track is not retried.
  void _handleDownloadFailure(
    String id,
    AppMessage errorMessage, {
    bool slowTransfer = false,
  }) {
    _discardLyricsForFailedAudio(id);
    final task = state.activeTasks[id];
    if (task != null &&
        (task.priority == DownloadPriority.smart
            ? !_isSmartOff
            : slowTransfer) &&
        task.retryCount < downloadSmartRetryDelays.length) {
      final delay = downloadSmartRetryDelays[task.retryCount];
      state = state.copyWith(
        activeTasks: {
          ...state.activeTasks,
          id: task.copyWith(
            status: DownloadTaskStatus.queued,
            progress: 0.0,
            phase: DownloadPhase.normal,
            audioReceived: false,
            clearError: true,
            retryAt: downloadRetryClock().add(delay),
            retryCount: task.retryCount + 1,
          ),
        },
      );
      _pendingQueue.removeWhere((t) => t.videoId == id);
      _pendingQueue.add(task.track);
      _schedulePersistPendingQueue();
      _rescheduleRetryWakeTimer();
      return;
    }
    _updateTask(
      id,
      status: DownloadTaskStatus.failed,
      errorMessage: errorMessage,
      clearRetryAt: true,
    );
    _pruneCollectionsAfterTaskFailure();
    _schedulePersistPendingQueue();
    _rescheduleRetryWakeTimer();
  }

  /// Handles an error caught inside [_runSingleDownload].
  ///
  /// For smart downloads failing without an HTTP server response, checks
  /// whether the device is offline before spending a retry attempt.
  Future<void> _handleDownloadError(
    String id,
    AppMessage failureMessage, {
    required bool hasHttpResponse,
    bool slowTransfer = false,
  }) async {
    final initialTask = state.activeTasks[id];
    if (_interruptingIds.contains(id) ||
        initialTask == null ||
        initialTask.status != DownloadTaskStatus.downloading) {
      return;
    }

    // A slow transfer was still receiving data, so the device is online.
    if (!slowTransfer &&
        !hasHttpResponse &&
        !_isSmartOff &&
        initialTask.priority == DownloadPriority.smart) {
      final platformOffline =
          _networkStatus == NetworkStatus.offline ||
          _sawOfflineDuringRun.contains(id);
      var online = true;
      if (!platformOffline) {
        try {
          online = await ref.read(onlineCheckerProvider)();
        } catch (_) {
          online = false;
        }
        if (_disposed || !ref.mounted) return;
      }

      final currentTask = state.activeTasks[id];
      if (_interruptingIds.contains(id) ||
          currentTask == null ||
          currentTask.status != DownloadTaskStatus.downloading) {
        return;
      }
      if (currentTask.priority != DownloadPriority.smart || _isSmartOff) {
        _handleDownloadFailure(id, failureMessage);
        return;
      }

      if (platformOffline || !online) {
        _requeueSmartAfterOfflineFailure(id, setInternetLost: !platformOffline);
        return;
      }
      if (_internetLost) {
        _internetLost = false;
        _syncSmartHold();
        _syncInternetProbeTimer();
      }
    }

    _handleDownloadFailure(id, failureMessage, slowTransfer: slowTransfer);
  }

  /// Returns a smart download to the queue after an offline failure without
  /// spending a retry attempt or setting a retry delay.
  void _requeueSmartAfterOfflineFailure(
    String id, {
    required bool setInternetLost,
  }) {
    _discardLyricsForFailedAudio(id);
    final task = state.activeTasks[id];
    if (task == null) return;
    state = state.copyWith(
      activeTasks: {
        ...state.activeTasks,
        id: task.copyWith(
          status: DownloadTaskStatus.queued,
          progress: 0.0,
          phase: DownloadPhase.normal,
          audioReceived: false,
          clearError: true,
          clearRetryAt: true,
        ),
      },
    );
    _pendingQueue.removeWhere((t) => t.videoId == id);
    _pendingQueue.insert(0, task.track);
    _schedulePersistPendingQueue();
    if (setInternetLost) {
      _internetLost = true;
      _internetProbeStep = 0;
    }
    _syncSmartHold();
    _syncInternetProbeTimer();
  }

  /// Whether [bytes] received in [elapsed] reach [downloadSlowBytesPerSecond].
  bool _isFastEnough(int bytes, Duration elapsed) =>
      bytes * Duration.microsecondsPerSecond >=
      downloadSlowBytesPerSecond * elapsed.inMicroseconds;

  Future<void> _runSingleDownload(YtmTrack track) async {
    final id = track.videoId;
    _sawOfflineDuringRun.remove(id);
    if (_networkStatus == NetworkStatus.offline) {
      _sawOfflineDuringRun.add(id);
    }
    // 再ダウンロード開始で世代を進め、古い歌詞結果を捨てる。
    // 既存の歌詞タスク（実行中・待機中・失敗）はここで終端させ、
    // 世代だけ進んで宙に浮いたまま残らないようにする。
    final generation = _bumpGeneration(id);
    _cancelLyricsTask(id);
    final audioToken = CancelToken();
    final artworkToken = CancelToken();
    _audioTokens[id] = audioToken;
    _artworkTokens[id] = artworkToken;
    final artworkStartedAt = DateTime.now();
    Timer? artworkDeadlineTimer;
    // 局面期限。解決 30 秒・音声受信の無進捗 20 秒・受信全体 15 分・
    // とても遅い受信（他に始められる曲がある時だけ）。
    // 期限切れは失敗として枠を解放する。保存局面には失敗期限を付けず、
    // 60 秒超で診断ログだけ残して完了まで枠を解放しない。
    String? deadlineReason;
    final deadlineCompleter = Completer<Never>();
    Timer? resolveDeadlineTimer;
    Timer? noProgressTimer;
    Timer? overallDeadlineTimer;
    Timer? slowCheckTimer;
    Timer? saveSlowTimer;
    void expireDeadline(String reason) {
      if (deadlineReason != null) return;
      deadlineReason = reason;
      DeviceLog.write('downloads', 'download deadline exceeded phase=$reason');
      if (!audioToken.isCancelled) {
        audioToken.cancel('deadline');
      }
      if (!deadlineCompleter.isCompleted) {
        deadlineCompleter.completeError(
          TimeoutException('download deadline: $reason'),
        );
      }
    }

    // 取得部品がキャンセルに応じなくても期限で待ちを打ち切る
    Future<T> raceDeadline<T>(Future<T> future) =>
        Future.any<T>([future, deadlineCompleter.future]);

    try {
      // 実行開始時は音声受信完了フラグを必ず落とす（前回実行・割り込みで
      // 待機へ戻した遷移の値を引き継がない）
      _updateTask(
        id,
        status: DownloadTaskStatus.downloading,
        progress: 0.04,
        phase: DownloadPhase.normal,
        audioReceived: false,
        resetProgress: true,
        // 再試行の実行開始で再開時刻は外す（試行回数は保持し、
        // 実行中の永続化でも回数が戻らないようにする）
        clearRetryAt: true,
      );

      // ジャケット取得と音声解決を並行開始し、歌詞は別枠へ投入する
      var artworkDone = false;
      final artworkFuture =
          _fetchArtworkForTrack(track, cancelToken: artworkToken).then((
            result,
          ) {
            artworkDone = true;
            if (!audioToken.isCancelled) {
              _updateTask(id, progress: 0.10);
            }
            return result;
          });
      artworkDeadlineTimer = Timer(downloadArtworkDeadlineDuration, () {
        if (!artworkToken.isCancelled) {
          artworkToken.cancel('artwork deadline');
        }
      });
      _enqueueLyricsTask(track);

      resolveDeadlineTimer = Timer(
        downloadResolveDeadlineDuration,
        () => expireDeadline('resolve'),
      );
      final stream = await raceDeadline(
        _api.resolveAudioStream(id, cancelToken: audioToken, track: track),
      );
      resolveDeadlineTimer.cancel();
      if (audioToken.isCancelled || !ref.mounted) return;
      if (stream == null) {
        throw const AppMessageException(
          AppMessage(AppMessageKind.downloadStreamUnavailable),
        );
      }

      final target = _selectDownloadTarget(stream);
      if (target == null) {
        throw const AppMessageException(
          AppMessage(AppMessageKind.downloadNoAudioFormat),
        );
      }

      // 音声受信前にジャケット完了を猶予（開始起点）までだけ待つ。
      // 解決に猶予以上かかった場合は追加で待たない。
      if (!artworkDone) {
        final elapsed = DateTime.now().difference(artworkStartedAt);
        final remaining = downloadArtworkGraceDuration - elapsed;
        if (remaining > Duration.zero) {
          try {
            await artworkFuture.timeout(remaining);
          } on TimeoutException {
            // 猶予切れ: 音声を開始し、ジャケットは裏で継続する
            _updateTask(id, progress: 0.10);
          }
        } else {
          // 解決に猶予以上かかった場合も猶予切れとして 10% へ進める
          _updateTask(id, progress: 0.10);
        }
      }
      if (audioToken.isCancelled || !ref.mounted) return;

      var lastReportedProgress = state.activeTasks[id]?.progress ?? 0.04;
      // 無進捗期限は受信バイト数の増加を基準にする。コールバックが
      // 一度も来ない場合も開始から数え、Content-Length 不明時も同じ。
      var lastReceivedBytes = 0;
      // 受信コールバックごとにタイマーを張り直さないよう、最後に
      // バイト数が増えた時点だけを記録し、期限到達時に残りを判定する
      // （ダウンロード速度を落とさないため）。
      final fetchStopwatch = Stopwatch()..start();
      var lastProgressElapsed = Duration.zero;
      void scheduleNoProgressCheck() {
        final remaining =
            downloadAudioNoProgressDeadlineDuration -
            (fetchStopwatch.elapsed - lastProgressElapsed);
        if (remaining <= Duration.zero) {
          expireDeadline('no-progress');
          return;
        }
        noProgressTimer = Timer(remaining, scheduleNoProgressCheck);
      }

      scheduleNoProgressCheck();
      overallDeadlineTimer = Timer(
        downloadAudioOverallDeadlineDuration,
        () => expireDeadline('overall'),
      );
      // Average speed over the last window, sampled by a timer so that the
      // receive callback stays cheap.
      final speedSamples = [(elapsed: Duration.zero, bytes: 0)];
      slowCheckTimer = Timer.periodic(downloadSlowWindowDuration ~/ 6, (_) {
        if (deadlineReason != null || audioToken.isCancelled || !ref.mounted) {
          return;
        }
        final elapsed = fetchStopwatch.elapsed;
        speedSamples.add((elapsed: elapsed, bytes: lastReceivedBytes));
        while (elapsed - speedSamples[1].elapsed >=
            downloadSlowWindowDuration) {
          speedSamples.removeAt(0);
        }
        final span = elapsed - speedSamples.first.elapsed;
        if (span < downloadSlowWindowDuration ||
            _isFastEnough(lastReceivedBytes - speedSamples.first.bytes, span) ||
            !_shouldYieldSlowTransfer(id)) {
          return;
        }
        _slowStreak++;
        expireDeadline('slow');
      });
      final audioResp = await raceDeadline(
        _fetchBytes(
          target.url,
          headers: target.headers,
          cancelToken: audioToken,
          onReceiveProgress: (received, total) {
            if (audioToken.isCancelled || !ref.mounted) return;
            if (received > lastReceivedBytes) {
              lastReceivedBytes = received;
              lastProgressElapsed = fetchStopwatch.elapsed;
            }
            if (total > 0) {
              final ratio = (received / total).clamp(0.0, 1.0);
              final nextProgress = 0.12 + ratio * 0.80;
              if (ratio >= 1.0 || nextProgress - lastReportedProgress >= 0.02) {
                lastReportedProgress = nextProgress;
                _updateTask(id, progress: nextProgress);
              }
            }
            // Content-Length 不明時は進捗を進めず、完了時に 92% へ進める
          },
        ),
      );
      noProgressTimer?.cancel();
      overallDeadlineTimer.cancel();
      slowCheckTimer.cancel();
      fetchStopwatch.stop();
      if (audioToken.isCancelled || !ref.mounted) return;
      if (audioResp.bytes.isEmpty) {
        throw const AppMessageException(
          AppMessage(AppMessageKind.downloadAudioDataEmpty),
        );
      }
      if (_isFastEnough(audioResp.bytes.length, fetchStopwatch.elapsed)) {
        _slowStreak = 0;
      }
      // ここから先（ジャケット待ち・保存中）は割り込まない
      _updateTask(id, progress: 0.92, audioReceived: true);

      final audioMime = _normalizeAudioMime(
        audioResp.contentType,
        fallback: target.mimeType,
      );

      // 保存前にジャケット完了を期限（開始から）までの残りだけ待つ。
      // 期限超過ならジャケット用トークンだけをキャンセルして保存へ進む。
      ({Uint8List bytes, String mime})? artworkResult;
      if (artworkDone) {
        artworkResult = await artworkFuture;
      } else {
        _updateTask(id, progress: 0.92, phase: DownloadPhase.artwork);
        final elapsed = DateTime.now().difference(artworkStartedAt);
        final remaining = downloadArtworkDeadlineDuration - elapsed;
        try {
          artworkResult = remaining > Duration.zero
              ? await artworkFuture.timeout(remaining)
              : null;
          if (remaining <= Duration.zero && !artworkToken.isCancelled) {
            artworkToken.cancel('artwork deadline');
          }
        } on TimeoutException {
          if (!artworkToken.isCancelled) {
            artworkToken.cancel('artwork deadline');
          }
          artworkResult = null;
        }
      }
      if (audioToken.isCancelled || !ref.mounted) return;

      final artworkBytes = artworkResult?.bytes;
      final artworkMime = artworkResult?.mime;

      // 先に終わっていた歌詞があれば一緒に保存する（世代が合う場合のみ）
      final held = _heldLyrics[id];
      final lyricsOutcome = (held != null && held.generation == generation)
          ? held.outcome
          : null;
      if (held != null) _heldLyrics.remove(id);

      // 保存する尺はストリーム尺を正とし、取れなければ既存記録の確定尺を
      // 引き継ぐ。入口（一覧・履歴・スマート候補）の秒数は実ファイルと
      // ずれることがあるため、記録へ正本化しない。確定尺が無ければ
      // 尺なしで保存し、後のメタデータ補完に任せる。
      var existing = state.items[id];
      if (existing == null) {
        try {
          existing = await _store.getRecord(id);
        } catch (_) {
          existing = null;
        }
        if (audioToken.isCancelled || !ref.mounted) return;
      }
      final savedResolved = resolveDuration(
        streamDurationMs: stream.effectiveDurationMs,
        recordDurationMs: existing?.durationMs,
        recordDurationSeconds: existing?.track.durationSeconds,
        entryDurationSeconds: track.durationSeconds,
        allowEntryFallback: false,
      );
      final savedTrack = applyResolvedDuration(track, savedResolved);
      final record = DownloadedTrackRecord(
        track: savedTrack,
        mimeType: audioMime,
        audioSizeBytes: audioResp.bytes.length,
        artworkSizeBytes:
            artworkBytes?.length ?? existing?.artworkSizeBytes ?? 0,
        artworkMimeType: artworkMime ?? existing?.artworkMimeType,
        hasLyrics: lyricsOutcome != null || (existing?.hasLyrics ?? false),
        durationMs: stream.effectiveDurationMs > 0
            ? stream.effectiveDurationMs
            : ((existing?.durationMs ?? 0) > 0 ? existing!.durationMs : null),
        downloadedAt: DateTime.now().toUtc(),
      );

      // 96% は実際の保存開始時点でだけ設定する。保存局面には失敗期限を
      // 付けず、長引いたら診断ログだけ残して完了まで枠を解放しない。
      _updateTask(id, progress: 0.96, phase: DownloadPhase.saving);
      saveSlowTimer = Timer(downloadSaveSlowLogDuration, () {
        DeviceLog.write('downloads', 'download save slow');
      });
      await _store.saveTrack(
        record: record,
        audioBytes: audioResp.bytes,
        artworkBytes: artworkBytes,
        lyricsOutcome: lyricsOutcome,
      );
      saveSlowTimer.cancel();
      if (audioToken.isCancelled) {
        try {
          await _store.deleteTrack(id);
        } catch (_) {}
        return;
      }
      if (!ref.mounted) return;

      final offlineArtUrl = record.artworkSizeBytes > 0
          ? await _store.resolveArtworkUrl(id)
          : null;
      if (audioToken.isCancelled) {
        try {
          await _store.deleteTrack(id);
        } catch (_) {}
        return;
      }
      if (!ref.mounted) return;

      _deletedDuringLoad.remove(id);
      final nextItems = Map<String, DownloadedTrackRecord>.from(state.items)
        ..[id] = record;
      final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks)
        ..remove(id);
      final nextArt = Map<String, String>.from(state.offlineArtworkUrls);
      if (offlineArtUrl != null && offlineArtUrl.isNotEmpty) {
        nextArt[id] = offlineArtUrl;
      }
      state = state.copyWith(
        items: nextItems,
        activeTasks: nextTasks,
        offlineArtworkUrls: nextArt,
      );
      _bumpRecordsRevision();
      _schedulePersistPendingQueue();
      // 音声保存中（items 登録前）に歌詞が完了して保持されていた分を、
      // 保存完了後に追記する。保持したまま消えないようにする。
      await _flushHeldLyrics(id, generation, track);
    } on DioException catch (e) {
      // 割り込み・利用者キャンセルは失敗に数えない。期限切れだけは
      // トークンを取消していても失敗として扱う。
      if (deadlineReason == null &&
          (e.type == DioExceptionType.cancel || audioToken.isCancelled)) {
        return;
      }
      final slowTransfer = deadlineReason == 'slow';
      final dioFailure = slowTransfer
          ? const AppMessage(AppMessageKind.communicationError)
          : e.response?.statusCode == 429
          ? const AppMessage(AppMessageKind.rateLimited)
          : (deadlineReason != null ||
                e.type == DioExceptionType.connectionTimeout ||
                e.type == DioExceptionType.sendTimeout ||
                e.type == DioExceptionType.receiveTimeout ||
                e.type == DioExceptionType.connectionError)
          ? const AppMessage(AppMessageKind.networkError)
          : const AppMessage(AppMessageKind.communicationError);
      await _handleDownloadError(
        id,
        dioFailure,
        hasHttpResponse: e.response?.statusCode != null,
        slowTransfer: slowTransfer,
      );
    } catch (e) {
      if (deadlineReason == null && audioToken.isCancelled) return;
      await _handleDownloadError(
        id,
        e is AppMessageException
            ? e.message
            : const AppMessage(AppMessageKind.communicationError),
        hasHttpResponse: false,
        slowTransfer: deadlineReason == 'slow',
      );
    } finally {
      artworkDeadlineTimer?.cancel();
      resolveDeadlineTimer?.cancel();
      noProgressTimer?.cancel();
      overallDeadlineTimer?.cancel();
      slowCheckTimer?.cancel();
      saveSlowTimer?.cancel();
      if (!artworkToken.isCancelled) {
        artworkToken.cancel('finished');
      }
      if (identical(_audioTokens[id], audioToken)) {
        _audioTokens.remove(id);
      }
      if (identical(_artworkTokens[id], artworkToken)) {
        _artworkTokens.remove(id);
      }
      _sawOfflineDuringRun.remove(id);
      _runningIds.remove(id);
      if (!_disposed && ref.mounted) {
        _pumpQueue();
        // 手動キューが空になれば後回しにした画像取得を再開する
        // （成功・失敗・キャンセルのいずれでもここを通る）
        _resumeDeferredCollectionImages();
      }
    }
  }

  /// 音声保存中に完了して保持されていた歌詞を、保存完了後に追記する。
  Future<void> _flushHeldLyrics(
    String videoId,
    int generation,
    YtmTrack track,
  ) async {
    final held = _heldLyrics[videoId];
    if (held == null) return;
    _heldLyrics.remove(videoId);
    if (held.generation != generation ||
        generation != _generationOf(videoId) ||
        _disposed ||
        !ref.mounted ||
        !state.items.containsKey(videoId)) {
      return;
    }
    var saved = false;
    try {
      saved = await _store.saveLyrics(videoId, held.outcome);
    } catch (_) {
      saved = false;
    }
    if (_disposed || !ref.mounted || generation != _generationOf(videoId)) {
      return;
    }
    final item = state.items[videoId];
    if (item == null) return;
    if (saved) {
      state = state.copyWith(
        items: {...state.items, videoId: item.copyWith(hasLyrics: true)},
        lyricsTasks: Map<String, LyricsDownloadTask>.from(state.lyricsTasks)
          ..remove(videoId),
      );
    } else if (!item.hasLyrics) {
      // 追記に失敗したら再試行できる形で歌詞枠に残す
      state = state.copyWith(
        lyricsTasks: {
          ...state.lyricsTasks,
          videoId: LyricsDownloadTask(
            track: track,
            status: LyricsTaskStatus.failed,
          ),
        },
      );
      _schedulePersistLyricsQueue();
    }
  }

  /// 音声が失敗した曲の歌詞枠を片付ける（保存済み曲の再試行は残す）。
  void _discardLyricsForFailedAudio(String videoId) {
    if (state.items.containsKey(videoId)) return;
    _bumpGeneration(videoId);
    _cancelLyricsTask(videoId);
  }

  void _pruneCollectionsAfterTaskFailure() => _schedulePruneCollections();

  /// 保存済み・保存中の曲が無くなった（自動で消す対象の）記録の整理を、
  /// 記録の順番待ちに入れる（キャンセル・失敗の通知からも記録を直接変えない）。
  void _schedulePruneCollections() {
    if (!ref.mounted) return;
    unawaited(_withRecordLock(() async => _pruneCollectionsNow()));
  }

  void _pruneCollectionsNow() {
    if (!ref.mounted || state.collections.isEmpty) return;
    final prevCount = state.collections.length;
    final nextCollections = _pruneEmptyCollections(
      state.collections,
      items: state.items,
      activeTasks: state.activeTasks,
    );
    if (nextCollections.length != prevCount) {
      state = state.copyWith(collections: nextCollections);
      _schedulePersistCollections();
      unawaited(_cleanupUnusedImages());
    }
  }

  String _normalizeAudioMime(String? header, {required String fallback}) {
    final cleaned = header?.split(';').first.trim().toLowerCase() ?? '';
    if (cleaned.startsWith('audio/')) {
      return cleaned;
    }
    final fb = fallback.split(';').first.trim().toLowerCase();
    return fb.startsWith('audio/') ? fb : 'audio/mp4';
  }

  String _normalizeImageMime(String? header) {
    final cleaned = header?.split(';').first.trim().toLowerCase() ?? '';
    if (cleaned.startsWith('image/')) {
      return cleaned;
    }
    return 'image/jpeg';
  }
}
