import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/diagnostics/device_log.dart';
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
  static const String _smartSettingsPrefKey = 'smart_download_settings_v1';
  static const String _smartTrackIdsPrefKey = 'smart_download_track_ids_v1';
  static const String _standalonePrefKey = 'downloads_standalone_track_ids_v1';
  static const double _collectionImageSize = 544;
  static const double _thumbImageSize = 120;
  static const int _imageFetchParallelism = 4;
  static const Duration _smartAutoRefreshInterval = Duration(hours: 6);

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

  /// 保存の記録を変える処理の順番待ち（同時に記録を書き換えない）。
  Future<void> _recordChain = Future<void>.value();

  /// 自動のまとまりの削除・すべて削除で進める番号（更新中の反映を止める）。
  int _smartGeneration = 0;

  /// スマートダウンロードの更新中に削除・取り消しされた曲（反映で入れ直さない）。
  /// 更新を始めるときに空にする。
  final Set<String> _removedDuringSmartRefresh = {};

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

    ref.onDispose(_disposeResources);
    // 起動時の読み込みも順番待ちの先頭で行い、読み込み前の削除などが
    // 読み込みで戻らないようにする
    unawaited(_withRecordLock(_loadSavedRecords));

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
      final persistedSmartSettings = await _readSmartSettings();
      final persistedSmartTrackIds = await _readSmartTrackIds();
      final persistedStandalone = await _readStandaloneTrackIds();
      if (!ref.mounted) return;
      if (_clearedDuringLoad) {
        _queueLoaded = true;
        _queuePersistDirty = false;
        _schedulePersistPendingQueue();
        _schedulePersistCollections();
        _schedulePersistSmartTrackIds();
        _schedulePersistStandalone();
        state = state.copyWith(
          smartSettings: persistedSmartSettings,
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
          final url = await _store.resolveImageUrl(key);
          if (url != null && url.isNotEmpty) imageUrls[key] = url;
        }
      } catch (_) {}
      if (!ref.mounted) return;
      if (_clearedDuringLoad) {
        _queueLoaded = true;
        _queuePersistDirty = false;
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

      final mergedSmartIds =
          <String>{...persistedSmartTrackIds, ...state.smartTrackIds}
            ..removeWhere(
              (id) =>
                  !mergedItems.containsKey(id) && !nextTasks.containsKey(id),
            );
      // 単曲の印は、保存済みでも保存待ちでもない曲の分だけ捨てる
      final mergedStandalone =
          <String>{...persistedStandalone, ...state.standaloneTrackIds}
            ..removeWhere(
              (id) =>
                  !mergedItems.containsKey(id) && !nextTasks.containsKey(id),
            );

      state = state.copyWith(
        items: mergedItems,
        activeTasks: nextTasks,
        offlineArtworkUrls: {...artworkUrls, ...state.offlineArtworkUrls},
        offlineImageUrls: {...imageUrls, ...state.offlineImageUrls},
        collections: prunedCollections,
        standaloneTrackIds: Set.unmodifiable(mergedStandalone),
        smartSettings:
            state.smartSettings.enabled || state.smartSettings.bannerDismissed
            ? state.smartSettings
            : persistedSmartSettings,
        smartTrackIds: Set.unmodifiable(mergedSmartIds),
        isLoaded: true,
      );

      _queueLoaded = true;
      if (_queuePersistDirty || prunedPersisted) {
        _queuePersistDirty = false;
        _schedulePersistPendingQueue();
      }
      if (prunedCollections.length != mergedCollections.length) {
        _schedulePersistCollections();
      }
      if (mergedSmartIds.length != persistedSmartTrackIds.length) {
        _schedulePersistSmartTrackIds();
      }
      if (mergedStandalone.length != persistedStandalone.length) {
        _schedulePersistStandalone();
      }
      unawaited(_cleanupUnusedImages());
      if (restoredCount > 0 || _pendingQueue.isNotEmpty) {
        _pumpQueue();
      }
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

  Future<Set<String>> _readSmartTrackIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_smartTrackIdsPrefKey);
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

  void _schedulePersistSmartTrackIds() {
    if (!ref.mounted) return;
    _persistChain = _persistChain.then((_) async {
      if (!ref.mounted) return;
      final snapshot = state.smartTrackIds.toList(growable: false);
      try {
        final prefs = await SharedPreferences.getInstance();
        if (snapshot.isEmpty) {
          await prefs.remove(_smartTrackIdsPrefKey);
        } else {
          await prefs.setString(_smartTrackIdsPrefKey, jsonEncode(snapshot));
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

  void _schedulePersistStandalone() {
    if (!ref.mounted) return;
    _persistChain = _persistChain.then((_) async {
      if (!ref.mounted) return;
      final snapshot = state.standaloneTrackIds.toList(growable: false);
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

  /// スマートダウンロードのオン／オフを切り替える。
  Future<void> setSmartDownloadsEnabled(bool enabled, {int? maxTracks}) async {
    final next = state.smartSettings.copyWith(
      enabled: enabled,
      maxTracks: maxTracks,
      bannerDismissed: enabled ? false : state.smartSettings.bannerDismissed,
    );
    state = state.copyWith(smartSettings: next);
    _schedulePersistSmartSettings(next);
    if (enabled) {
      await _withRecordLock(_evictExcessSmartTracks);
      unawaited(refreshSmartDownloads());
    }
  }

  /// スマートダウンロードの上限曲数を変更する（20〜500 曲）。
  Future<void> setSmartDownloadMaxTracks(int maxTracks) async {
    final next = state.smartSettings.copyWith(maxTracks: maxTracks);
    state = state.copyWith(smartSettings: next);
    _schedulePersistSmartSettings(next);
    if (next.enabled) {
      await _withRecordLock(_evictExcessSmartTracks);
      unawaited(refreshSmartDownloads());
    }
  }

  /// スマートダウンロードに「最近再生した曲（最大 20 曲）」を含めるか切り替える。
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
    _schedulePersistSmartSettings(next);
  }

  /// スマートダウンロードで自動保存された曲・コレクションだけを削除する。
  /// 手動のまとまり・単曲で保存した曲にも入っている曲は残す。設定は変えない。
  Future<void> clearSmartDownloads() {
    _smartGeneration++;
    return _withRecordLock(() async {
      _smartGeneration++;
      if (!ref.mounted) return;
      final owned = <String>{
        ...state.standaloneTrackIds,
        for (final rec in state.collections.values)
          if (!rec.isSmart) ...rec.trackIds,
      };
      final smartIds = state.smartTrackIds.toList(growable: false);
      for (final id in smartIds) {
        if (owned.contains(id)) continue;
        await _deleteTrackLocked(id);
        if (!ref.mounted) return;
      }
      final removedIds = [
        for (final rec in state.collections.values)
          if (rec.isSmart) rec.id,
      ];
      for (final id in removedIds) {
        _bumpImageJob(id);
      }
      final remainingCollections = <String, DownloadedCollectionRecord>{
        for (final entry in state.collections.entries)
          if (!entry.value.isSmart) entry.key: entry.value,
      };
      state = state.copyWith(
        collections: remainingCollections,
        smartTrackIds: const {},
      );
      _schedulePersistCollections();
      _schedulePersistSmartTrackIds();
      await _cleanupUnusedImages();
    });
  }

  /// 上限曲数を超えているスマートダウンロード曲だけを古い順に削除する
  /// （記録の順番待ちの中で呼ぶ）。
  Future<void> _evictExcessSmartTracks() async {
    final maxTracks = state.smartSettings.maxTracks;
    final smartSaved = [
      for (final id in state.smartTrackIds)
        if (state.items.containsKey(id)) state.items[id]!,
    ]..sort((a, b) => a.downloadedAt.compareTo(b.downloadedAt));
    final excess = smartSaved.length - maxTracks;
    if (excess <= 0) return;
    for (var i = 0; i < excess; i++) {
      await _deleteTrackLocked(smartSaved[i].videoId);
      if (!ref.mounted) return;
    }
  }

  /// スマートダウンロードの候補（最近再生・高評価・ライブラリ）を集めて自動キュー登録する。
  ///
  /// 候補の取得（ネット）は記録の順番待ちの外で行い、反映だけを中で行う。
  /// 取得中に自動のまとまりの削除・すべて削除があったら反映しない。
  Future<int> refreshSmartDownloads() async {
    if (!ref.mounted ||
        !state.smartSettings.enabled ||
        state.isSmartRefreshing) {
      return 0;
    }
    state = state.copyWith(isSmartRefreshing: true);
    final generation = _smartGeneration;
    _removedDuringSmartRefresh.clear();

    try {
      await _withRecordLock(_evictExcessSmartTracks);
      if (!ref.mounted || !state.smartSettings.enabled) return 0;
      if (generation != _smartGeneration) return 0;

      final maxTracks = state.smartSettings.maxTracks;
      var currentSmartCount = state.smartTrackIds
          .where((id) => state.isDownloaded(id) || state.isDownloading(id))
          .length;
      final addedSmartIds = <String>{};
      final builtRecords = <String, DownloadedCollectionRecord>{};
      final toEnqueue = <YtmTrack>[];
      final queuedSet = <String>{};

      void collectGroup({
        required String id,
        required String title,
        required bool isPlaylist,
        required List<YtmTrack> candidates,
        String? subtitle,
        String? artworkUrl,
        int? groupLimit,
      }) {
        final chosen = <YtmTrack>[];
        final chosenIds = <String>{};
        for (final track in candidates) {
          if (!track.isPlayable) continue;
          if (groupLimit != null && chosen.length >= groupLimit) break;
          final vid = track.videoId;
          if (chosenIds.contains(vid)) continue;
          final alreadyHeld =
              state.isDownloaded(vid) ||
              state.isDownloading(vid) ||
              queuedSet.contains(vid);
          if (alreadyHeld) {
            chosen.add(track);
            chosenIds.add(vid);
            continue;
          }
          if (currentSmartCount >= maxTracks) break;
          queuedSet.add(vid);
          addedSmartIds.add(vid);
          toEnqueue.add(track);
          chosen.add(track);
          chosenIds.add(vid);
          currentSmartCount++;
        }
        if (chosen.isNotEmpty) {
          builtRecords[id] = DownloadedCollectionRecord.withTracks(
            id: id,
            title: title,
            isPlaylist: isPlaylist,
            isSmart: true,
            tracks: chosen,
            subtitle: subtitle,
            artworkUrl: artworkUrl,
            downloadedAt: DateTime.now().toUtc(),
          );
        }
      }

      bool stillValid() =>
          ref.mounted &&
          state.smartSettings.enabled &&
          generation == _smartGeneration;

      // 1. 最近再生した曲（最大 20 曲）
      if (state.smartSettings.includeRecentlyPlayed &&
          currentSmartCount < maxTracks) {
        try {
          final history = await _api.fetchPlaybackHistory();
          if (!stillValid()) return 0;
          if (history != null && history.isNotEmpty) {
            collectGroup(
              id: 'smart:recent',
              title: '最近再生した曲',
              isPlaylist: true,
              candidates: history,
              groupLimit: 20,
            );
          }
        } catch (_) {}
      }

      // 2. 高評価した曲
      if (currentSmartCount < maxTracks) {
        try {
          final liked = await _api.fetchLikedSongs();
          if (!stillValid()) return 0;
          if (liked.isNotEmpty) {
            collectGroup(
              id: 'smart:liked',
              title: '高評価した曲',
              isPlaylist: true,
              candidates: liked,
            );
          }
        } catch (_) {}
      }

      // 3. ライブラリのプレイリスト・アルバム（最大 5 コレクション）
      if (currentSmartCount < maxTracks) {
        try {
          final shelves = await _api.fetchLibrary();
          if (!stillValid()) return 0;
          final collectionCandidates = <YtmTrack>[];
          final seenBrowseIds = <String>{};
          for (final shelf in shelves) {
            for (final item in shelf.items) {
              final bid = item.browseId?.trim() ?? '';
              // 本家の「高く評価した音楽」（LM）は 2. の「高評価した曲」と
              // 同じ中身なので、まとまりを重ねて作らない。
              if (!item.isCollection ||
                  bid.isEmpty ||
                  item.isArtist ||
                  _isLikedMusicPlaylist(bid) ||
                  !seenBrowseIds.add(bid)) {
                continue;
              }
              collectionCandidates.add(item);
              if (collectionCandidates.length >= 5) break;
            }
            if (collectionCandidates.length >= 5) break;
          }
          for (final col in collectionCandidates) {
            if (currentSmartCount >= maxTracks) break;
            final bid = col.browseId!.trim();
            final existing = state.collections[bid];
            if (existing != null && !existing.isSmart) continue;
            try {
              final tracks = await _api.fetchBrowseTracks(bid);
              if (!stillValid()) return 0;
              if (tracks.isEmpty) continue;
              final isPlaylist =
                  YtmItemType.fromBrowseId(bid) != YtmItemType.album;
              collectGroup(
                id: bid,
                title: col.title,
                isPlaylist: isPlaylist,
                subtitle: col.artist.isNotEmpty ? col.artist : col.subtitle,
                artworkUrl: col.artworkUrl,
                candidates: tracks,
              );
            } catch (_) {}
          }
        } catch (_) {}
      }

      // 反映は順番待ちの中で、その時点の最新の記録から始め、スマートの
      // 記録だけを入れ替える（手動のまとまりには触れない）
      final appliedIds = await _withRecordLock<List<String>?>(() async {
        if (!stillValid()) return null;
        final nextCollections = Map<String, DownloadedCollectionRecord>.from(
          state.collections,
        );
        // 以前の版が作った「高く評価した音楽」の重複のまとまりを片付ける
        // （曲は「高評価した曲」と同じなので記録だけを消す）。
        nextCollections.removeWhere(
          (id, rec) => rec.isSmart && _isLikedMusicPlaylist(id),
        );
        final applied = <String>[];
        final enqueueIds = {for (final t in toEnqueue) t.videoId};
        for (final rec in builtRecords.values) {
          final existing = nextCollections[rec.id];
          if (existing != null && !existing.isSmart) continue;
          // 取得中に削除された曲（保存済みでも保存中でもなく、これから保存
          // するものでもない曲）は入れ直さない
          final current = [
            for (final t in rec.tracks)
              if (!_removedDuringSmartRefresh.contains(t.videoId) &&
                  (state.isDownloaded(t.videoId) ||
                      state.isDownloading(t.videoId) ||
                      enqueueIds.contains(t.videoId)))
                t,
          ];
          if (current.isEmpty) continue;
          nextCollections[rec.id] = rec.copyWith(
            tracks: current,
            revision: (existing?.revision ?? 0) + 1,
          );
          _bumpImageJob(rec.id);
          applied.add(rec.id);
        }
        final updatedSettings = state.smartSettings.copyWith(
          lastRefreshedAt: DateTime.now().toUtc(),
        );
        state = state.copyWith(
          collections: nextCollections,
          smartTrackIds: Set.unmodifiable({
            ...state.smartTrackIds,
            ...addedSmartIds.where(
              (id) => !_removedDuringSmartRefresh.contains(id),
            ),
          }),
          smartSettings: updatedSettings,
        );
        _schedulePersistCollections();
        _schedulePersistSmartTrackIds();
        _schedulePersistSmartSettings(updatedSettings);
        return applied;
      });
      if (appliedIds == null || !ref.mounted) return 0;

      var totalAdded = 0;
      // 更新中に削除・取り消しされた曲は保存し直さない
      final enqueue = [
        for (final t in toEnqueue)
          if (!_removedDuringSmartRefresh.contains(t.videoId)) t,
      ];
      if (enqueue.isNotEmpty) {
        totalAdded = await downloadTracks(enqueue);
      }
      unawaited(_cleanupUnusedImages());
      for (final id in appliedIds) {
        unawaited(_fetchCollectionImages(id));
      }
      return totalAdded;
    } finally {
      if (ref.mounted) {
        state = state.copyWith(isSmartRefreshing: false);
      }
    }
  }

  /// 本家の「高く評価した音楽」（高評価した曲と同じ中身）のプレイリストか。
  static bool _isLikedMusicPlaylist(String browseId) =>
      browseId == 'LM' || browseId == 'VLLM';

  /// 単曲をオフライン保存キューに追加する（1 曲だけで保存した曲として記録する）。
  Future<void> downloadTrack(YtmTrack track) async {
    if (!track.isPlayable) return;
    final id = track.videoId;
    // すでに保存済み・保存中でも先に単曲の印を付ける（まとまりで保存中の曲を
    // 単曲でも保存した場合に、後のまとまりの削除で消えないように）
    await _withRecordLock(() async {
      if (!ref.mounted || state.standaloneTrackIds.contains(id)) return;
      state = state.copyWith(
        standaloneTrackIds: Set.unmodifiable({...state.standaloneTrackIds, id}),
      );
      _schedulePersistStandalone();
    });
    if (!ref.mounted) return;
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
    // 手動ダウンロードされた曲はスマート自動削除の対象外にする
    final smartChanged = state.smartTrackIds.contains(id);
    state = state.copyWith(
      activeTasks: nextTasks,
      smartTrackIds: smartChanged
          ? Set.unmodifiable(Set<String>.from(state.smartTrackIds)..remove(id))
          : null,
    );
    if (smartChanged) _schedulePersistSmartTrackIds();
    _pendingQueue.add(track);
    _schedulePersistPendingQueue();
    _pumpQueue();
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
      final updatedSmartIds = Set<String>.from(state.smartTrackIds)
        ..removeAll(record.trackIds);
      final smartChanged = updatedSmartIds.length != state.smartTrackIds.length;
      _bumpImageJob(cleanId);
      state = state.copyWith(
        collections: nextCollections,
        smartTrackIds: smartChanged ? Set.unmodifiable(updatedSmartIds) : null,
      );
      _schedulePersistCollections();
      if (smartChanged) _schedulePersistSmartTrackIds();
    });
    if (!ref.mounted) return 0;
    final added = await downloadTracks(playable);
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
  Future<void> deleteCollection(String id) {
    return _withRecordLock(() async {
      if (!ref.mounted) return;
      final rec = state.collections[id];
      if (rec == null) return;
      final owned = <String>{
        ...state.standaloneTrackIds,
        for (final other in state.collections.values)
          if (other.id != id) ...other.trackIds,
      };
      _bumpImageJob(id);
      final nextCollections = Map<String, DownloadedCollectionRecord>.from(
        state.collections,
      )..remove(id);
      state = state.copyWith(collections: nextCollections);
      _schedulePersistCollections();
      for (final vid in rec.trackIds) {
        if (owned.contains(vid)) continue;
        if (state.isDownloaded(vid) || state.activeTasks.containsKey(vid)) {
          await _deleteTrackLocked(vid);
          if (!ref.mounted) return;
        }
      }
      await _cleanupUnusedImages();
    });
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
    if (state.isSmartRefreshing) _removedDuringSmartRefresh.add(videoId);
    _pendingQueue.removeWhere((t) => t.videoId == videoId);
    final token = _cancelTokens.remove(videoId);
    if (token != null && !token.isCancelled) {
      token.cancel('cancelled');
    }
    if (state.activeTasks.containsKey(videoId)) {
      final nextTasks = Map<String, DownloadProgress>.from(state.activeTasks)
        ..remove(videoId);
      state = state.copyWith(activeTasks: nextTasks);
      // 記録の整理は記録の順番待ちの中で行う
      _schedulePruneCollections();
    }
    _schedulePersistPendingQueue();
  }

  /// 保存済み 1 曲を削除する（単曲の印も外す）。
  Future<void> deleteDownload(String videoId) {
    _deletedDuringLoad.add(videoId);
    if (state.isSmartRefreshing) _removedDuringSmartRefresh.add(videoId);
    return _withRecordLock(() => _deleteTrackLocked(videoId));
  }

  /// 1 曲を削除する（記録の順番待ちの中で呼ぶ）。
  Future<void> _deleteTrackLocked(String videoId) async {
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
    final smartChanged = state.smartTrackIds.contains(videoId);
    final standaloneChanged = state.standaloneTrackIds.contains(videoId);
    state = state.copyWith(
      items: nextItems,
      offlineArtworkUrls: nextArt,
      collections: nextCollections,
      smartTrackIds: smartChanged
          ? Set.unmodifiable(
              Set<String>.from(state.smartTrackIds)..remove(videoId),
            )
          : null,
      standaloneTrackIds: standaloneChanged
          ? Set.unmodifiable(
              Set<String>.from(state.standaloneTrackIds)..remove(videoId),
            )
          : null,
    );
    if (nextCollections.length != prevCollectionCount) {
      _schedulePersistCollections();
      unawaited(_cleanupUnusedImages());
    }
    if (smartChanged) _schedulePersistSmartTrackIds();
    if (standaloneChanged) _schedulePersistStandalone();
  }

  /// 保存済みの全楽曲・記録・画像を削除する。
  Future<void> clearAllDownloads() {
    _smartGeneration++;
    _imageEpoch++;
    return _withRecordLock(() async {
      _smartGeneration++;
      _imageEpoch++;
      _imageJobGen.clear();
      _clearedDuringLoad = true;
      _deletedDuringLoad.clear();
      _cancelledDuringLoad.clear();
      for (final id in state.activeTasks.keys.toList(growable: false)) {
        cancelDownload(id);
      }
      _pendingQueue.clear();
      if (!ref.mounted) return;
      state = state.copyWith(
        items: const {},
        activeTasks: const {},
        offlineArtworkUrls: const {},
        offlineImageUrls: const {},
        collections: const {},
        smartTrackIds: const {},
        standaloneTrackIds: const {},
      );
      _schedulePersistPendingQueue();
      _schedulePersistCollections();
      _schedulePersistSmartTrackIds();
      _schedulePersistStandalone();
      await _persistChain;
      await _store.clearAll();
    });
  }

  int _bumpImageJob(String collectionId) =>
      _imageJobGen[collectionId] = (_imageJobGen[collectionId] ?? 0) + 1;

  /// どのまとまりからも使われなくなった画像を消す。
  Future<void> _cleanupUnusedImages() async {
    if (!ref.mounted || state.offlineImageUrls.isEmpty) return;
    final collectionKeys = {
      for (final rec in state.collections.values) rec.imageKey,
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
  Future<void> _fetchCollectionImages(String collectionId) async {
    if (kIsWeb || !ref.mounted) return;
    final rec = state.collections[collectionId];
    if (rec == null) return;
    final gen = _imageJobGen[collectionId] ?? 0;
    final epoch = _imageEpoch;
    bool recordValid() =>
        ref.mounted &&
        epoch == _imageEpoch &&
        (_imageJobGen[collectionId] ?? 0) == gen &&
        state.collections.containsKey(collectionId);

    final jobs = <({String key, String url, String? videoId})>[];
    if (!state.offlineImageUrls.containsKey(rec.imageKey)) {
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
