import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../lyrics/data/providers/lyrics_repository.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../ytm/data/ytm_innertube_client.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../data/offline_media_store.dart';
import '../../domain/download_models.dart';
import '../providers/download_providers.dart';

/// ダウンロード済みのバイナリ取得関数（テスト差し替え可能）。
typedef DownloadBytesFetcher =
    Future<({Uint8List bytes, String? contentType})> Function(
      String url, {
      Map<String, String> headers,
      CancelToken? cancelToken,
      void Function(int received, int total)? onReceiveProgress,
    });

/// オフライン保存（音声・ジャケット・同期歌詞）のキュー・進捗・削除を管理するコントローラ。
class DownloadController extends Notifier<DownloadsState> {
  static const int _maxConcurrent = 1;
  static const String _pendingQueuePrefKey = 'download_pending_queue_v1';
  static const String _collectionsPrefKey = 'download_collections_v1';

  late YtmApiClient _api;
  late OfflineMediaStore _store;
  late LyricsRepository _lyricsRepository;
  late DownloadBytesFetcher _fetchBytes;

  final List<YtmTrack> _pendingQueue = <YtmTrack>[];
  final Map<String, CancelToken> _cancelTokens = {};
  final Set<String> _runningIds = {};
  final Set<String> _deletedDuringLoad = {};
  final Set<String> _cancelledDuringLoad = {};
  bool _clearedDuringLoad = false;
  bool _queueLoaded = false;
  bool _queuePersistDirty = false;
  Future<void> _persistChain = Future<void>.value();

  @override
  DownloadsState build() {
    _api = ref.watch(ytmInnerTubeClientProvider);
    _store = ref.watch(offlineMediaStoreProvider);
    _lyricsRepository = ref.watch(lyricsRepositoryProvider);
    _fetchBytes = ref.watch(downloadBytesFetcherProvider);

    ref.onDispose(_disposeResources);
    unawaited(_loadSavedRecords());

    return const DownloadsState();
  }

  void _disposeResources() {
    for (final token in _cancelTokens.values) {
      if (!token.isCancelled) {
        token.cancel('disposed');
      }
    }
    _cancelTokens.clear();
    _pendingQueue.clear();
    _runningIds.clear();
  }

  Future<void> _loadSavedRecords() async {
    try {
      final records = await _store.listRecords();
      final persistedQueue = await _readPersistedQueue();
      final persistedCollections = await _readPersistedCollections();
      if (!ref.mounted) return;
      if (_clearedDuringLoad) {
        _queueLoaded = true;
        _queuePersistDirty = false;
        _schedulePersistPendingQueue();
        _schedulePersistCollections(const {});
        state = state.copyWith(isLoaded: true);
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
      if (!ref.mounted) return;
      if (_clearedDuringLoad) {
        _queueLoaded = true;
        _queuePersistDirty = false;
        _schedulePersistPendingQueue();
        _schedulePersistCollections(const {});
        state = state.copyWith(isLoaded: true);
        return;
      }
      for (final deletedId in _deletedDuringLoad) {
        items.remove(deletedId);
        artworkUrls.remove(deletedId);
      }

      final mergedItems = {...items, ...state.items};
      final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
      var restoredCount = 0;
      var prunedPersisted = false;

      for (final track in persistedQueue) {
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
        nextTasks[id] = DownloadProgress(
          track: track,
          status: DownloadTaskStatus.queued,
          progress: 0.0,
        );
        _pendingQueue.add(track);
        restoredCount++;
      }

      final mergedCollections = <String, DownloadedCollectionRecord>{
        ...persistedCollections,
        ...state.collections,
      };
      final prunedCollections = _pruneEmptyCollections(
        mergedCollections,
        items: mergedItems,
        activeTasks: nextTasks,
      );

      state = state.copyWith(
        items: mergedItems,
        activeTasks: nextTasks,
        offlineArtworkUrls: {...artworkUrls, ...state.offlineArtworkUrls},
        collections: prunedCollections,
        isLoaded: true,
      );

      _queueLoaded = true;
      if (_queuePersistDirty || prunedPersisted) {
        _queuePersistDirty = false;
        _schedulePersistPendingQueue();
      }
      if (prunedCollections.length != mergedCollections.length) {
        _schedulePersistCollections(prunedCollections);
      }
      if (restoredCount > 0 || _pendingQueue.isNotEmpty) {
        _pumpQueue();
      }
    } catch (_) {
      if (ref.mounted) {
        _queueLoaded = true;
        if (_queuePersistDirty) {
          _queuePersistDirty = false;
          _schedulePersistPendingQueue();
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

  void _schedulePersistCollections(
    Map<String, DownloadedCollectionRecord> collections,
  ) {
    if (!ref.mounted) return;
    final snapshot = collections.values.toList(growable: false);
    _persistChain = _persistChain.then(
      (_) => _writePersistedCollections(snapshot),
    );
  }

  Future<void> _writePersistedCollections(
    List<DownloadedCollectionRecord> collections,
  ) async {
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

  Future<List<YtmTrack>> _readPersistedQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingQueuePrefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final result = <YtmTrack>[];
      final seen = <String>{};
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final track = YtmTrack.fromJson(Map<String, dynamic>.from(entry));
        if (!track.isPlayable || !seen.add(track.videoId)) continue;
        result.add(track);
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  List<YtmTrack> _buildPersistableQueueSnapshot() {
    final result = <YtmTrack>[];
    final seen = <String>{};

    // 実行中の曲を先頭に保持し、再起動時に先頭から再開できるようにする
    for (final id in _runningIds) {
      final task = state.activeTasks[id];
      if (task == null ||
          state.isDownloaded(id) ||
          (task.status != DownloadTaskStatus.downloading &&
              task.status != DownloadTaskStatus.queued)) {
        continue;
      }
      if (task.track.isPlayable && seen.add(id)) {
        result.add(task.track);
      }
    }

    for (final track in _pendingQueue) {
      final id = track.videoId;
      final task = state.activeTasks[id];
      if (task == null ||
          state.isDownloaded(id) ||
          (task.status != DownloadTaskStatus.downloading &&
              task.status != DownloadTaskStatus.queued)) {
        continue;
      }
      if (track.isPlayable && seen.add(id)) {
        result.add(track);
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

  Future<void> _writePersistedQueue(List<YtmTrack> tracks) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (tracks.isEmpty) {
        await prefs.remove(_pendingQueuePrefKey);
      } else {
        final encoded = jsonEncode([for (final t in tracks) t.toJson()]);
        await prefs.setString(_pendingQueuePrefKey, encoded);
      }
    } catch (_) {}
  }

  /// 単曲をオフライン保存キューに追加する。
  Future<void> downloadTrack(YtmTrack track) async {
    if (!track.isPlayable) return;
    final id = track.videoId;
    if (state.isDownloaded(id) || state.isDownloading(id)) {
      return;
    }

    final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
    nextTasks[id] = DownloadProgress(
      track: track,
      status: DownloadTaskStatus.queued,
      progress: 0.0,
    );
    _cancelledDuringLoad.remove(id);
    _deletedDuringLoad.remove(id);
    state = state.copyWith(activeTasks: nextTasks);
    _pendingQueue.add(track);
    _schedulePersistPendingQueue();
    _pumpQueue();
  }

  /// プレイリスト・アルバム単位で一括ダウンロードし、コレクション情報を保存する。
  Future<int> downloadCollection({
    required String id,
    required String title,
    required bool isPlaylist,
    required List<YtmTrack> tracks,
    String? subtitle,
    String? artworkUrl,
  }) async {
    final cleanId = id.trim();
    final cleanTitle = title.trim();
    final playableIds = [
      for (final t in tracks)
        if (t.isPlayable) t.videoId,
    ];
    if (cleanId.isNotEmpty && cleanTitle.isNotEmpty && playableIds.isNotEmpty) {
      final nextCollections = Map<String, DownloadedCollectionRecord>.from(
        state.collections,
      );
      nextCollections[cleanId] = DownloadedCollectionRecord(
        id: cleanId,
        title: cleanTitle,
        isPlaylist: isPlaylist,
        trackIds: List.unmodifiable(playableIds),
        subtitle: subtitle?.trim(),
        artworkUrl: artworkUrl?.trim(),
        downloadedAt: DateTime.now().toUtc(),
      );
      state = state.copyWith(collections: nextCollections);
      _schedulePersistCollections(nextCollections);
    }
    return downloadTracks(tracks);
  }

  /// 複数曲（アルバム・プレイリスト・いいね一覧など）を一括ダウンロードする。
  Future<int> downloadTracks(List<YtmTrack> tracks) async {
    var added = 0;
    final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
    for (final track in tracks) {
      if (!track.isPlayable) continue;
      final id = track.videoId;
      final existingTask = nextTasks[id];
      final alreadyActive =
          existingTask != null &&
          (existingTask.status == DownloadTaskStatus.queued ||
              existingTask.status == DownloadTaskStatus.downloading);
      if (state.isDownloaded(id) || alreadyActive) {
        continue;
      }
      nextTasks[id] = DownloadProgress(
        track: track,
        status: DownloadTaskStatus.queued,
        progress: 0.0,
      );
      _cancelledDuringLoad.remove(id);
      _deletedDuringLoad.remove(id);
      _pendingQueue.add(track);
      added++;
    }
    if (added > 0) {
      state = state.copyWith(activeTasks: nextTasks);
      _schedulePersistPendingQueue();
      _pumpQueue();
    }
    return added;
  }

  /// 実行中または待機中のダウンロードをキャンセルする。
  void cancelDownload(String videoId) {
    _cancelledDuringLoad.add(videoId);
    _pendingQueue.removeWhere((t) => t.videoId == videoId);
    final token = _cancelTokens.remove(videoId);
    if (token != null && !token.isCancelled) {
      token.cancel('cancelled');
    }
    if (state.activeTasks.containsKey(videoId)) {
      final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks)
        ..remove(videoId);
      final prevCollectionCount = state.collections.length;
      final nextCollections = _pruneEmptyCollections(
        state.collections,
        items: state.items,
        activeTasks: nextTasks,
      );
      state = state.copyWith(
        activeTasks: nextTasks,
        collections: nextCollections,
      );
      if (nextCollections.length != prevCollectionCount) {
        _schedulePersistCollections(nextCollections);
      }
    }
    _schedulePersistPendingQueue();
  }

  /// 保存済み 1 曲を削除する。
  Future<void> deleteDownload(String videoId) async {
    _deletedDuringLoad.add(videoId);
    cancelDownload(videoId);
    await _store.deleteTrack(videoId);
    if (!ref.mounted) return;
    final nextItems = Map<String, DownloadedTrackRecord>.from(state.items)
      ..remove(videoId);
    final nextArt = Map<String, String>.from(state.offlineArtworkUrls)
      ..remove(videoId);
    final prevCollectionCount = state.collections.length;
    final nextCollections = _pruneEmptyCollections(
      state.collections,
      items: nextItems,
      activeTasks: state.activeTasks,
    );
    state = state.copyWith(
      items: nextItems,
      offlineArtworkUrls: nextArt,
      collections: nextCollections,
    );
    if (nextCollections.length != prevCollectionCount) {
      _schedulePersistCollections(nextCollections);
    }
  }

  /// 保存済みの全楽曲を削除する。
  Future<void> clearAllDownloads() async {
    _clearedDuringLoad = true;
    _deletedDuringLoad.clear();
    _cancelledDuringLoad.clear();
    for (final id in state.activeTasks.keys.toList(growable: false)) {
      cancelDownload(id);
    }
    _pendingQueue.clear();
    _schedulePersistPendingQueue();
    _schedulePersistCollections(const {});
    await _persistChain;
    await _store.clearAll();
    if (!ref.mounted) return;
    state = state.copyWith(
      items: const {},
      activeTasks: const {},
      offlineArtworkUrls: const {},
      collections: const {},
    );
  }

  void _pumpQueue() {
    while (_runningIds.length < _maxConcurrent && _pendingQueue.isNotEmpty) {
      var launchIdx = -1;
      for (var i = 0; i < _pendingQueue.length; i++) {
        final candidateId = _pendingQueue[i].videoId;
        if (!state.activeTasks.containsKey(candidateId) ||
            state.isDownloaded(candidateId)) {
          _pendingQueue.removeAt(i);
          i--;
          continue;
        }
        // キャンセル直後の旧タスクが終了するまでは同一 ID の新タスクを起動しない
        if (_runningIds.contains(candidateId)) {
          continue;
        }
        launchIdx = i;
        break;
      }
      if (launchIdx < 0) {
        break;
      }
      final next = _pendingQueue.removeAt(launchIdx);
      final id = next.videoId;
      _runningIds.add(id);
      unawaited(_runSingleDownload(next));
    }
  }

  void _updateTask(
    String videoId, {
    DownloadTaskStatus? status,
    double? progress,
    String? errorMessage,
  }) {
    if (!ref.mounted) return;
    final current = state.activeTasks[videoId];
    if (current == null) return;
    final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks);
    nextTasks[videoId] = current.copyWith(
      status: status,
      progress: progress,
      errorMessage: errorMessage,
      clearError: errorMessage == null,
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
    final effectiveHeaders = kIsWeb ? const <String, String>{} : stream.headers;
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

  Future<void> _runSingleDownload(YtmTrack track) async {
    final id = track.videoId;
    final cancelToken = CancelToken();
    final auxCancelToken = CancelToken();
    unawaited(
      cancelToken.whenCancel.then((reason) {
        if (!auxCancelToken.isCancelled) {
          auxCancelToken.cancel(reason);
        }
      }),
    );
    _cancelTokens[id] = cancelToken;

    try {
      _updateTask(id, status: DownloadTaskStatus.downloading, progress: 0.04);

      // 1曲の中でジャケットと同期歌詞を音声解決・ダウンロードと並行取得して待ち時間を短縮する
      final artworkFuture = _fetchArtworkForTrack(
        track,
        cancelToken: auxCancelToken,
      );
      final lyricsFuture = _fetchLyricsForTrack(
        track,
        cancelToken: auxCancelToken,
      );

      final stream = await _api.resolveAudioStream(
        id,
        cancelToken: cancelToken,
        track: track,
      );
      if (cancelToken.isCancelled || !ref.mounted) return;
      if (stream == null) {
        throw StateError('音声ストリームを取得できませんでした');
      }

      final target = _selectDownloadTarget(stream);
      if (target == null) {
        throw StateError('ダウンロード可能な音声形式が見つかりませんでした');
      }

      var lastReportedProgress = 0.04;
      final audioResp = await _fetchBytes(
        target.url,
        headers: target.headers,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (cancelToken.isCancelled || !ref.mounted) return;
          if (total > 0) {
            final ratio = (received / total).clamp(0.0, 1.0);
            final nextProgress = 0.08 + ratio * 0.77;
            if (ratio >= 1.0 || nextProgress - lastReportedProgress >= 0.02) {
              lastReportedProgress = nextProgress;
              _updateTask(id, progress: nextProgress);
            }
          }
        },
      );
      if (cancelToken.isCancelled || !ref.mounted) return;
      if (audioResp.bytes.isEmpty) {
        throw StateError('音声データが空でした');
      }

      final audioMime = _normalizeAudioMime(
        audioResp.contentType,
        fallback: target.mimeType,
      );

      // 並行取得しておいたジャケット・同期歌詞の完了を待機
      _updateTask(id, progress: 0.90);
      final artworkResult = await artworkFuture;
      if (cancelToken.isCancelled || !ref.mounted) return;
      final lyricsOutcome = await lyricsFuture;
      if (cancelToken.isCancelled || !ref.mounted) return;

      final artworkBytes = artworkResult?.bytes;
      final artworkMime = artworkResult?.mime;

      final resolvedDurationSec =
          (track.durationSeconds != null && track.durationSeconds! > 0)
          ? track.durationSeconds
          : (stream.effectiveDurationMs > 0
                ? (stream.effectiveDurationMs / 1000).round()
                : null);
      final savedTrack = track.copyWith(durationSeconds: resolvedDurationSec);
      final record = DownloadedTrackRecord(
        track: savedTrack,
        mimeType: audioMime,
        audioSizeBytes: audioResp.bytes.length,
        artworkSizeBytes: artworkBytes?.length ?? 0,
        artworkMimeType: artworkMime,
        hasLyrics: lyricsOutcome != null,
        downloadedAt: DateTime.now().toUtc(),
      );

      await _store.saveTrack(
        record: record,
        audioBytes: audioResp.bytes,
        artworkBytes: artworkBytes,
        lyricsOutcome: lyricsOutcome,
      );
      if (cancelToken.isCancelled) {
        try {
          await _store.deleteTrack(id);
        } catch (_) {}
        return;
      }
      if (!ref.mounted) return;

      final offlineArtUrl = artworkBytes != null
          ? await _store.resolveArtworkUrl(id)
          : null;
      if (cancelToken.isCancelled) {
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
      _schedulePersistPendingQueue();
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return;
      }
      _updateTask(
        id,
        status: DownloadTaskStatus.failed,
        errorMessage: 'ダウンロード失敗: ${e.message ?? e.type.name}',
      );
      _pruneCollectionsAfterTaskFailure();
      _schedulePersistPendingQueue();
    } catch (e) {
      if (cancelToken.isCancelled) return;
      _updateTask(id, status: DownloadTaskStatus.failed, errorMessage: '$e');
      _pruneCollectionsAfterTaskFailure();
      _schedulePersistPendingQueue();
    } finally {
      if (!auxCancelToken.isCancelled) {
        auxCancelToken.cancel('finished');
      }
      if (identical(_cancelTokens[id], cancelToken)) {
        _cancelTokens.remove(id);
      }
      _runningIds.remove(id);
      if (ref.mounted) {
        _pumpQueue();
      }
    }
  }

  void _pruneCollectionsAfterTaskFailure() {
    if (!ref.mounted || state.collections.isEmpty) return;
    final prevCount = state.collections.length;
    final nextCollections = _pruneEmptyCollections(
      state.collections,
      items: state.items,
      activeTasks: state.activeTasks,
    );
    if (nextCollections.length != prevCount) {
      state = state.copyWith(collections: nextCollections);
      _schedulePersistCollections(nextCollections);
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
