import '../../../core/app_message.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../lyrics/data/providers/lyrics_repository.dart';
import '../../lyrics/domain/lyrics_models.dart';
import '../domain/download_models.dart';
import 'offline_media_store.dart';

/// Web ブラウザ向けの IndexedDB アプリ内オフライン保存ストア。
class WebIndexedDbOfflineMediaStore implements OfflineMediaStore {
  static const String _dbName = 'ytm_lyrics_offline_v1';
  static const int _dbVersion = 1;
  static const String _recordsStore = 'records';
  static const String _audioStore = 'audio';
  static const String _artworkStore = 'artwork';

  Future<web.IDBDatabase?>? _dbFuture;
  final Map<String, String> _audioBlobUrls = {};
  final Map<String, String> _artworkBlobUrls = {};
  bool _disposed = false;
  final PrioritizedSerialQueue _opQueue = PrioritizedSerialQueue();

  /// 書き込み系操作を直列化する（競合でエンベロープを壊さない）。
  /// 失敗してもチェーンは止めない。
  /// 書き込み系操作を優先度付きで直列化する。音声保存・削除・
  /// インデックス更新は高優先、画像保存だけ低優先にする。
  Future<T> _serialized<T>(
    Future<T> Function() action, {
    bool highPriority = true,
  }) => _opQueue.run(action, highPriority: highPriority);

  Future<web.IDBDatabase?> _openDb() {
    if (_disposed) return Future.value(null);
    return _dbFuture ??= _openDbInternal();
  }

  Future<web.IDBDatabase?> _openDbInternal() async {
    try {
      final idb = web.window.indexedDB;
      final openReq = idb.open(_dbName, _dbVersion);
      final completer = Completer<web.IDBDatabase?>();

      openReq.onupgradeneeded = ((web.IDBVersionChangeEvent _) {
        final db = openReq.result as web.IDBDatabase;
        if (!db.objectStoreNames.contains(_recordsStore)) {
          db.createObjectStore(_recordsStore);
        }
        if (!db.objectStoreNames.contains(_audioStore)) {
          db.createObjectStore(_audioStore);
        }
        if (!db.objectStoreNames.contains(_artworkStore)) {
          db.createObjectStore(_artworkStore);
        }
      }).toJS;

      openReq.onsuccess = ((web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(openReq.result as web.IDBDatabase);
        }
      }).toJS;

      openReq.onerror = ((web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }).toJS;

      openReq.onblocked = ((web.Event _) {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      }).toJS;

      return await completer.future;
    } catch (_) {
      return null;
    }
  }

  Future<JSAny?> _awaitRequest(web.IDBRequest request) {
    final completer = Completer<JSAny?>();
    request.onsuccess = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.complete(request.result);
      }
    }).toJS;
    request.onerror = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError(request.error?.message ?? 'IndexedDB request failed'),
        );
      }
    }).toJS;
    return completer.future;
  }

  Future<void> _awaitTransaction(web.IDBTransaction tx) {
    final completer = Completer<void>();
    tx.oncomplete = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }).toJS;
    tx.onerror = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError(tx.error?.message ?? 'IndexedDB transaction failed'),
        );
      }
    }).toJS;
    tx.onabort = ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('IndexedDB transaction aborted'));
      }
    }).toJS;
    return completer.future;
  }

  void _revokeBlobUrl(Map<String, String> cache, String videoId) {
    final existing = cache.remove(videoId);
    if (existing != null) {
      try {
        web.URL.revokeObjectURL(existing);
      } catch (_) {}
    }
  }

  void _revokeAllBlobUrls() {
    for (final url in _audioBlobUrls.values) {
      try {
        web.URL.revokeObjectURL(url);
      } catch (_) {}
    }
    _audioBlobUrls.clear();
    for (final url in _artworkBlobUrls.values) {
      try {
        web.URL.revokeObjectURL(url);
      } catch (_) {}
    }
    _artworkBlobUrls.clear();
  }

  Map<String, dynamic>? _decodeEnvelope(JSAny? raw) {
    if (raw == null || !raw.isA<JSString>()) return null;
    try {
      final decoded = jsonDecode((raw as JSString).toDart);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<List<DownloadedTrackRecord>> listRecords() async {
    final db = await _openDb();
    if (db == null) return const [];
    try {
      final tx = db.transaction(_recordsStore.toJS, 'readonly');
      final store = tx.objectStore(_recordsStore);
      final rawList = await _awaitRequest(store.getAll());
      if (rawList == null || !rawList.isA<JSArray>()) return const [];
      final jsArr = rawList as JSArray<JSAny?>;
      final records = <DownloadedTrackRecord>[];
      for (final item in jsArr.toDart) {
        final env = _decodeEnvelope(item);
        final rawRec = env?['record'];
        if (rawRec is Map) {
          final rec = DownloadedTrackRecord.fromJson(
            Map<String, dynamic>.from(rawRec),
          );
          if (rec.videoId.isNotEmpty) {
            records.add(rec);
          }
        }
      }
      return records;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<DownloadedTrackRecord?> getRecord(String videoId) async {
    final db = await _openDb();
    if (db == null) return null;
    try {
      final tx = db.transaction(_recordsStore.toJS, 'readonly');
      final store = tx.objectStore(_recordsStore);
      final raw = await _awaitRequest(store.get(videoId.toJS));
      final env = _decodeEnvelope(raw);
      final rawRec = env?['record'];
      if (rawRec is! Map) return null;
      return DownloadedTrackRecord.fromJson(Map<String, dynamic>.from(rawRec));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> updateRecordDuration({
    required String videoId,
    required DateTime expectedDownloadedAt,
    required int? expectedDurationMs,
    required int? expectedDurationSeconds,
    required int durationMs,
  }) {
    return _serialized(() async {
      final db = await _openDb();
      if (db == null) return false;
      final tx = db.transaction(_recordsStore.toJS, 'readwrite');
      final txDone = _awaitTransaction(tx);
      unawaited(txDone.catchError((_) {}));
      final store = tx.objectStore(_recordsStore);
      final raw = await _awaitRequest(store.get(videoId.toJS));
      final env = _decodeEnvelope(raw);
      final rawRec = env?['record'];
      if (env == null || rawRec is! Map) {
        await txDone;
        return false;
      }
      final prev = DownloadedTrackRecord.fromJson(
        Map<String, dynamic>.from(rawRec),
      );
      if (prev.downloadedAt.millisecondsSinceEpoch !=
              expectedDownloadedAt.millisecondsSinceEpoch ||
          prev.durationMs != expectedDurationMs ||
          prev.track.durationSeconds != expectedDurationSeconds) {
        await txDone;
        return false;
      }
      final next = <String, dynamic>{
        ...env,
        'record': prev
            .copyWith(
              durationMs: durationMs,
              track: prev.track.copyWith(
                durationSeconds: (durationMs / 1000).round(),
              ),
            )
            .toJson(),
      };
      store.put(jsonEncode(next).toJS, videoId.toJS);
      await txDone;
      return true;
    });
  }

  @override
  Future<void> saveTrack({
    required DownloadedTrackRecord record,
    required Uint8List audioBytes,
    Uint8List? artworkBytes,
    LyricsFetchOutcome? lyricsOutcome,
  }) {
    return _serialized(
      () => _saveTrackLocked(
        record: record,
        audioBytes: audioBytes,
        artworkBytes: artworkBytes,
        lyricsOutcome: lyricsOutcome,
      ),
    );
  }

  Future<void> _saveTrackLocked({
    required DownloadedTrackRecord record,
    required Uint8List audioBytes,
    Uint8List? artworkBytes,
    LyricsFetchOutcome? lyricsOutcome,
  }) async {
    final db = await _openDb();
    if (db == null) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.downloadOfflineStorageUnavailable),
      );
    }

    _revokeBlobUrl(_audioBlobUrls, record.videoId);
    _revokeBlobUrl(_artworkBlobUrls, record.videoId);

    // 既存エンベロープを読み、渡されなかった歌詞・ジャケットは保持する
    Map<String, dynamic>? existingEnvelope;
    try {
      final readTx = db.transaction(_recordsStore.toJS, 'readonly');
      final raw = await _awaitRequest(
        readTx.objectStore(_recordsStore).get(record.videoId.toJS),
      );
      existingEnvelope = _decodeEnvelope(raw);
    } catch (_) {}
    final hasArtwork = artworkBytes != null && artworkBytes.isNotEmpty;
    final envelope = buildTrackEnvelope(
      record: record,
      lyricsOutcome: lyricsOutcome,
      existingEnvelope: existingEnvelope,
      hasArtworkBytes: hasArtwork,
    );
    final audioBlob = web.Blob(
      <JSAny>[audioBytes.toJS].toJS,
      web.BlobPropertyBag(type: record.mimeType),
    );
    final web.Blob? artworkBlob =
        (artworkBytes != null && artworkBytes.isNotEmpty)
        ? web.Blob(
            <JSAny>[artworkBytes.toJS].toJS,
            web.BlobPropertyBag(type: record.artworkMimeType ?? 'image/jpeg'),
          )
        : null;

    final stores = <JSString>[
      _recordsStore.toJS,
      _audioStore.toJS,
      _artworkStore.toJS,
    ].toJS;
    final tx = db.transaction(stores, 'readwrite');
    final txDone = _awaitTransaction(tx);

    tx.objectStore(_recordsStore).put(envelope.toJS, record.videoId.toJS);
    tx.objectStore(_audioStore).put(audioBlob, record.videoId.toJS);
    if (artworkBlob != null) {
      tx.objectStore(_artworkStore).put(artworkBlob, record.videoId.toJS);
    } else if (existingEnvelope == null) {
      tx.objectStore(_artworkStore).delete(record.videoId.toJS);
    }
    // 既存レコードがありジャケット未指定なら、既存 Blob を保持する

    await txDone;
  }

  Future<String?> _resolveBlobUrl({
    required String storeName,
    required Map<String, String> cache,
    required String videoId,
  }) async {
    final existing = cache[videoId];
    if (existing != null) return existing;
    final db = await _openDb();
    if (db == null) return null;
    try {
      final tx = db.transaction(storeName.toJS, 'readonly');
      final raw = await _awaitRequest(
        tx.objectStore(storeName).get(videoId.toJS),
      );
      if (_disposed) return null;
      final raced = cache[videoId];
      if (raced != null) return raced;
      if (raw == null || !raw.isA<web.Blob>()) return null;
      final blobUrl = web.URL.createObjectURL(raw as web.Blob);
      cache[videoId] = blobUrl;
      return blobUrl;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> resolvePlaybackUrl(String videoId) {
    return _resolveBlobUrl(
      storeName: _audioStore,
      cache: _audioBlobUrls,
      videoId: videoId,
    );
  }

  @override
  Future<String?> resolveArtworkUrl(String videoId) {
    return _resolveBlobUrl(
      storeName: _artworkStore,
      cache: _artworkBlobUrls,
      videoId: videoId,
    );
  }

  @override
  Future<LyricsFetchOutcome?> readLyrics(String videoId) async {
    final db = await _openDb();
    if (db == null) return null;
    try {
      final tx = db.transaction(_recordsStore.toJS, 'readonly');
      final raw = await _awaitRequest(
        tx.objectStore(_recordsStore).get(videoId.toJS),
      );
      final env = _decodeEnvelope(raw);
      final rawLyrics = env?['lyrics'];
      if (rawLyrics is! Map) return null;
      final lyricsMap = Map<String, dynamic>.from(rawLyrics);
      final rawDoc = lyricsMap['document'];
      if (rawDoc is! Map) return null;
      final doc = LyricsDocument.fromJson(Map<String, dynamic>.from(rawDoc));
      final rawAttempted = lyricsMap['attemptedProviders'];
      final attempted = rawAttempted is List
          ? [
              for (final p in rawAttempted)
                if (p is String) p,
            ]
          : const <String>[];
      return LyricsFetchOutcome(
        document: doc,
        attemptedProviders: List.unmodifiable(attempted),
        fromCache: true,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> saveLyrics(String videoId, LyricsFetchOutcome outcome) {
    return _serialized(() async {
      final db = await _openDb();
      if (db == null) return false;
      final tx = db.transaction(_recordsStore.toJS, 'readwrite');
      final txDone = _awaitTransaction(tx);
      // 失敗時に未処理の Future エラーにしない
      unawaited(txDone.catchError((_) {}));
      final store = tx.objectStore(_recordsStore);
      final raw = await _awaitRequest(store.get(videoId.toJS));
      final env = _decodeEnvelope(raw);
      final rawRec = env?['record'];
      if (env == null || rawRec is! Map) {
        await txDone;
        return false;
      }
      final rec = DownloadedTrackRecord.fromJson(
        Map<String, dynamic>.from(rawRec),
      );
      final next = <String, dynamic>{
        ...env,
        'record': rec.copyWith(hasLyrics: true).toJson(),
        'lyrics': {
          'attemptedProviders': outcome.attemptedProviders,
          'document': outcome.document.toJson(),
        },
      };
      store.put(jsonEncode(next).toJS, videoId.toJS);
      await txDone;
      return true;
    });
  }

  @override
  Future<void> deleteTrack(String videoId) {
    return _serialized(() => _deleteTrackLocked(videoId));
  }

  Future<void> _deleteTrackLocked(String videoId) async {
    _revokeBlobUrl(_audioBlobUrls, videoId);
    _revokeBlobUrl(_artworkBlobUrls, videoId);
    final db = await _openDb();
    if (db == null) return;
    final stores = <JSString>[
      _recordsStore.toJS,
      _audioStore.toJS,
      _artworkStore.toJS,
    ].toJS;
    final tx = db.transaction(stores, 'readwrite');
    final txDone = _awaitTransaction(tx);
    tx.objectStore(_recordsStore).delete(videoId.toJS);
    tx.objectStore(_audioStore).delete(videoId.toJS);
    tx.objectStore(_artworkStore).delete(videoId.toJS);
    await txDone;
  }

  // Web 版は解体予定のため、まとまりの画像・サムネイルは保存しない（ネットの画像を使う）。
  @override
  Future<void> saveImage(String key, Uint8List bytes, String mimeType) {
    // IO 版と同じ優先度規則を通す（Web では保存自体を行わない）。
    return _serialized(highPriority: false, () async {});
  }

  @override
  Future<String?> resolveImageUrl(String key) async => null;

  @override
  Future<void> deleteImage(String key) {
    return _serialized(() async {});
  }

  @override
  Future<List<String>> listImageKeys() async => const [];

  @override
  Future<void> clearAll() {
    return _serialized(_clearAllLocked);
  }

  Future<void> _clearAllLocked() async {
    _revokeAllBlobUrls();
    final db = await _openDb();
    if (db == null) return;
    final stores = <JSString>[
      _recordsStore.toJS,
      _audioStore.toJS,
      _artworkStore.toJS,
    ].toJS;
    final tx = db.transaction(stores, 'readwrite');
    final txDone = _awaitTransaction(tx);
    tx.objectStore(_recordsStore).clear();
    tx.objectStore(_audioStore).clear();
    tx.objectStore(_artworkStore).clear();
    await txDone;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _revokeAllBlobUrls();
    final db = await (_dbFuture ?? Future<web.IDBDatabase?>.value(null));
    db?.close();
    _dbFuture = null;
  }
}

OfflineMediaStore createPlatformOfflineMediaStore() =>
    WebIndexedDbOfflineMediaStore();
