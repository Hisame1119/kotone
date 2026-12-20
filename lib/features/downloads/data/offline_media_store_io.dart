import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../lyrics/data/providers/lyrics_repository.dart';
import '../../lyrics/domain/lyrics_models.dart';
import '../domain/download_models.dart';
import 'offline_media_store.dart';

/// iOS / Android / デスクトップ向けのファイルベース [OfflineMediaStore]。
class IoOfflineMediaStore implements OfflineMediaStore {
  IoOfflineMediaStore({@visibleForTesting this.baseDirectoryOverride});

  final Directory? baseDirectoryOverride;

  /// テスト用: 次の index 保存を失敗させる（失敗時復旧の検証）。
  @visibleForTesting
  bool debugFailNextIndexSave = false;
  Directory? _rootDir;
  Map<String, DownloadedTrackRecord>? _cachedIndex;
  Future<Map<String, DownloadedTrackRecord>>? _loadIndexFuture;
  final PrioritizedSerialQueue _opQueue = PrioritizedSerialQueue();

  /// 書き込み系操作を優先度付きで直列化する。音声保存・削除・
  /// インデックス更新は高優先、画像保存だけ低優先にする。
  Future<T> _serialized<T>(
    Future<T> Function() action, {
    bool highPriority = true,
  }) => _opQueue.run(action, highPriority: highPriority);

  Future<Directory> _ensureRootDir() async {
    final existing = _rootDir;
    if (existing != null) {
      return existing;
    }
    final base =
        baseDirectoryOverride ?? await getApplicationDocumentsDirectory();
    final root = Directory('${base.path}${Platform.pathSeparator}ytm_offline');
    await root.create(recursive: true);
    await Directory('${root.path}${Platform.pathSeparator}audio')
        .create(recursive: true);
    await Directory('${root.path}${Platform.pathSeparator}artwork')
        .create(recursive: true);
    await Directory('${root.path}${Platform.pathSeparator}lyrics')
        .create(recursive: true);
    await Directory('${root.path}${Platform.pathSeparator}images')
        .create(recursive: true);
    _rootDir = root;
    return root;
  }

  String _safeId(String videoId) {
    final cleaned = videoId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return cleaned.isEmpty ? 'unknown' : cleaned;
  }

  String _audioExtension(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('webm') || lower.contains('opus')) return 'webm';
    if (lower.contains('ogg')) return 'ogg';
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'mp3';
    if (lower.contains('flac')) return 'flac';
    if (lower.contains('wav')) return 'wav';
    return 'm4a';
  }

  String _artworkExtension(String? mimeType) {
    final lower = (mimeType ?? '').toLowerCase();
    if (lower.contains('png')) return 'png';
    if (lower.contains('webp')) return 'webp';
    return 'jpg';
  }

  File _indexFile(Directory root) =>
      File('${root.path}${Platform.pathSeparator}index.json');

  File _audioFile(Directory root, DownloadedTrackRecord record) {
    final ext = _audioExtension(record.mimeType);
    return File(
      '${root.path}${Platform.pathSeparator}audio${Platform.pathSeparator}${_safeId(record.videoId)}.$ext',
    );
  }

  File _artworkFile(Directory root, DownloadedTrackRecord record) {
    final ext = _artworkExtension(record.artworkMimeType);
    return File(
      '${root.path}${Platform.pathSeparator}artwork${Platform.pathSeparator}${_safeId(record.videoId)}.$ext',
    );
  }

  File _lyricsFile(Directory root, String videoId) => File(
    '${root.path}${Platform.pathSeparator}lyrics${Platform.pathSeparator}${_safeId(videoId)}.json',
  );

  /// 画像のファイル名はキーを base64url にしたもの（キーへ戻せるように）。
  File _imageFile(Directory root, String key) {
    final encoded = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
    return File(
      '${root.path}${Platform.pathSeparator}images${Platform.pathSeparator}$encoded.img',
    );
  }

  static String? _imageKeyFromFileName(String name) {
    if (!name.endsWith('.img')) return null;
    var encoded = name.substring(0, name.length - 4);
    while (encoded.length % 4 != 0) {
      encoded += '=';
    }
    try {
      return utf8.decode(base64Url.decode(encoded));
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, DownloadedTrackRecord>> _loadIndex() {
    final cached = _cachedIndex;
    if (cached != null) {
      return Future<Map<String, DownloadedTrackRecord>>.value(cached);
    }
    return _loadIndexFuture ??= _loadIndexFromDisk();
  }

  Future<Map<String, DownloadedTrackRecord>> _loadIndexFromDisk() async {
    try {
      final root = await _ensureRootDir();
      final file = _indexFile(root);
      final result = <String, DownloadedTrackRecord>{};
      if (await file.exists()) {
        try {
          final raw = await file.readAsString();
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            for (final entry in decoded) {
              if (entry is Map) {
                final rec = DownloadedTrackRecord.fromJson(
                  Map<String, dynamic>.from(entry),
                );
                if (rec.videoId.isEmpty) continue;
                if (await _audioFile(root, rec).exists()) {
                  result[rec.videoId] = rec;
                }
              }
            }
          }
        } catch (_) {
          // 破損したインデックスは空として扱い、再保存時に復旧する
        }
      }
      _cachedIndex = result;
      return result;
    } catch (e) {
      _loadIndexFuture = null;
      rethrow;
    }
  }

  Future<void> _saveIndex(Map<String, DownloadedTrackRecord> index) async {
    if (debugFailNextIndexSave) {
      debugFailNextIndexSave = false;
      throw StateError('simulated index save failure');
    }
    final root = await _ensureRootDir();
    final target = _indexFile(root);
    final tmp = File('${target.path}.tmp');
    final encoded = jsonEncode([for (final rec in index.values) rec.toJson()]);
    await tmp.writeAsString(encoded, flush: true);
    await tmp.rename(target.path);
  }

  @override
  Future<List<DownloadedTrackRecord>> listRecords() async {
    final index = await _loadIndex();
    return index.values.toList(growable: false);
  }

  @override
  Future<DownloadedTrackRecord?> getRecord(String videoId) async {
    final index = await _loadIndex();
    return index[videoId];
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
      final index = await _loadIndex();
      final prev = index[videoId];
      if (prev == null ||
          prev.downloadedAt.millisecondsSinceEpoch !=
              expectedDownloadedAt.millisecondsSinceEpoch ||
          prev.durationMs != expectedDurationMs ||
          prev.track.durationSeconds != expectedDurationSeconds) {
        return false;
      }
      index[videoId] = prev.copyWith(
        durationMs: durationMs,
        track: prev.track.copyWith(
          durationSeconds: (durationMs / 1000).round(),
        ),
      );
      try {
        await _saveIndex(index);
      } catch (_) {
        index[videoId] = prev;
        rethrow;
      }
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
    return _serialized(() async {
      final root = await _ensureRootDir();
      final index = await _loadIndex();

      final prev = index[record.videoId];
      // 歌詞・ジャケットを渡さない保存では既存のものを保持する
      // （null 上書きで消さない。明示的に消すのは deleteTrack / clearAll）。
      final keepLyrics = lyricsOutcome == null && (prev?.hasLyrics ?? false);
      final keepArtwork =
          (artworkBytes == null || artworkBytes.isEmpty) &&
          prev != null &&
          prev.artworkSizeBytes > 0;
      final effectiveRecord = record.copyWith(
        hasLyrics: record.hasLyrics || lyricsOutcome != null || keepLyrics,
        artworkSizeBytes: keepArtwork ? prev.artworkSizeBytes : null,
        artworkMimeType: keepArtwork ? prev.artworkMimeType : null,
      );

      final audioTarget = _audioFile(root, effectiveRecord);
      final artworkTarget = _artworkFile(root, effectiveRecord);
      final lyricsTarget = _lyricsFile(root, record.videoId);
      final stamp = DateTime.now().microsecondsSinceEpoch;
      // 新しい内容はまず一時ファイルへ書き、既存ファイルには触らない。
      // 失敗しても保持すべき既存の音声・歌詞・ジャケットを消さないため。
      final staged = <({File tmp, File target})>[];
      // 置き換え・削除対象の既存ファイルは退避し、失敗時に戻す。
      final backups = <({File original, File backup})>[];
      final placed = <File>[];

      Future<void> deleteQuietly(File file) async {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }

      try {
        final audioTmp = File('${audioTarget.path}.tmp-$stamp');
        await audioTmp.writeAsBytes(audioBytes, flush: true);
        staged.add((tmp: audioTmp, target: audioTarget));

        if (artworkBytes != null && artworkBytes.isNotEmpty) {
          final artTmp = File('${artworkTarget.path}.tmp-$stamp');
          await artTmp.writeAsBytes(artworkBytes, flush: true);
          staged.add((tmp: artTmp, target: artworkTarget));
        }

        if (lyricsOutcome != null) {
          final lyrTmp = File('${lyricsTarget.path}.tmp-$stamp');
          final payload = jsonEncode({
            'attemptedProviders': lyricsOutcome.attemptedProviders,
            'document': lyricsOutcome.document.toJson(),
          });
          await lyrTmp.writeAsString(payload, flush: true);
          staged.add((tmp: lyrTmp, target: lyricsTarget));
        }

        // 退避対象: 置き換える対象ファイルと、保持しない旧ファイル。
        // 保持する歌詞・ジャケットには触らない。
        final replacePaths = <String>{
          for (final entry in staged) entry.target.path,
          if (prev != null) _audioFile(root, prev).path,
          if (prev != null && !keepArtwork) _artworkFile(root, prev).path,
          if (prev != null && !keepLyrics) _lyricsFile(root, prev.videoId).path,
        };
        for (final path in replacePaths) {
          final original = File(path);
          if (!await original.exists()) continue;
          final backup = File('$path.bak-$stamp');
          await deleteQuietly(backup);
          await original.rename(backup.path);
          backups.add((original: original, backup: backup));
        }

        for (final entry in staged) {
          await entry.tmp.rename(entry.target.path);
          placed.add(entry.target);
        }

        index[record.videoId] = effectiveRecord;
        await _saveIndex(index);
      } catch (_) {
        // 新しく置いたファイルを消し、退避した既存ファイルを戻す。
        // 保持対象（触っていない歌詞・ジャケット）はそのまま残る。
        for (final file in placed) {
          await deleteQuietly(file);
        }
        for (final entry in staged) {
          await deleteQuietly(entry.tmp);
        }
        for (final entry in backups.reversed) {
          await deleteQuietly(entry.original);
          try {
            if (await entry.backup.exists()) {
              await entry.backup.rename(entry.original.path);
            }
          } catch (_) {}
        }
        if (prev == null) {
          index.remove(record.videoId);
        } else {
          index[record.videoId] = prev;
        }
        rethrow;
      }
      // 成功したら退避ファイルを片付ける
      for (final entry in backups) {
        await deleteQuietly(entry.backup);
      }
    });
  }

  @override
  Future<String?> resolvePlaybackUrl(String videoId) async {
    final index = await _loadIndex();
    final rec = index[videoId];
    if (rec == null) return null;
    final root = await _ensureRootDir();
    final file = _audioFile(root, rec);
    if (!await file.exists()) {
      await _serialized(() async {
        final current = await _loadIndex();
        if (identical(current[videoId], rec) && !await file.exists()) {
          current.remove(videoId);
          await _saveIndex(current);
        }
      });
      return null;
    }
    return Uri.file(file.path).toString();
  }

  @override
  Future<String?> resolveArtworkUrl(String videoId) async {
    final index = await _loadIndex();
    final rec = index[videoId];
    if (rec == null || rec.artworkSizeBytes <= 0) return null;
    final root = await _ensureRootDir();
    final file = _artworkFile(root, rec);
    if (!await file.exists()) return null;
    return Uri.file(file.path).toString();
  }

  @override
  Future<LyricsFetchOutcome?> readLyrics(String videoId) async {
    final root = await _ensureRootDir();
    final file = _lyricsFile(root, videoId);
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final rawDoc = map['document'];
      if (rawDoc is! Map) return null;
      final doc = LyricsDocument.fromJson(Map<String, dynamic>.from(rawDoc));
      final rawAttempted = map['attemptedProviders'];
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

  Future<void> _deleteFilesForRecord(
    Directory root,
    DownloadedTrackRecord record,
  ) async {
    for (final file in [
      _audioFile(root, record),
      _artworkFile(root, record),
      _lyricsFile(root, record.videoId),
    ]) {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }

  @override
  Future<bool> saveLyrics(String videoId, LyricsFetchOutcome outcome) {
    return _serialized(() async {
      final root = await _ensureRootDir();
      final index = await _loadIndex();
      final prev = index[videoId];
      if (prev == null) return false;
      final snapshot = Map<String, DownloadedTrackRecord>.from(index);
      final lyrFile = _lyricsFile(root, videoId);
      final hadLyricsFile = await lyrFile.exists();
      final prevLyricsRaw = hadLyricsFile ? await lyrFile.readAsString() : null;
      final tmp = File('${lyrFile.path}.tmp');
      try {
        final payload = jsonEncode({
          'attemptedProviders': outcome.attemptedProviders,
          'document': outcome.document.toJson(),
        });
        await tmp.writeAsString(payload, flush: true);
        await tmp.rename(lyrFile.path);
        index[videoId] = prev.copyWith(hasLyrics: true);
        await _saveIndex(index);
        return true;
      } catch (_) {
        // 歌詞ファイルとキャッシュ index を保存前の状態へ戻す
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
        try {
          if (prevLyricsRaw != null) {
            await lyrFile.writeAsString(prevLyricsRaw, flush: true);
          } else if (await lyrFile.exists()) {
            await lyrFile.delete();
          }
        } catch (_) {}
        _cachedIndex = snapshot;
        rethrow;
      }
    });
  }

  @override
  Future<void> deleteTrack(String videoId) {
    return _serialized(() async {
      final index = await _loadIndex();
      final rec = index.remove(videoId);
      final root = await _ensureRootDir();
      if (rec != null) {
        await _deleteFilesForRecord(root, rec);
      }
      await _saveIndex(index);
    });
  }

  @override
  Future<void> saveImage(String key, Uint8List bytes, String mimeType) {
    // 画像保存は低優先。待機中の音声保存・削除・インデックス更新を
    // 先に実行し、実行中の画像保存は止めない。
    return _serialized(highPriority: false, () async {
      final root = await _ensureRootDir();
      final target = _imageFile(root, key);
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    });
  }

  @override
  Future<String?> resolveImageUrl(String key) async {
    final root = await _ensureRootDir();
    final file = _imageFile(root, key);
    if (!await file.exists()) return null;
    return Uri.file(file.path).toString();
  }

  @override
  Future<void> deleteImage(String key) {
    return _serialized(() async {
      final root = await _ensureRootDir();
      final file = _imageFile(root, key);
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    });
  }

  @override
  Future<List<String>> listImageKeys() async {
    final root = await _ensureRootDir();
    final dir = Directory('${root.path}${Platform.pathSeparator}images');
    if (!await dir.exists()) return const [];
    final keys = <String>[];
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      final key = _imageKeyFromFileName(name);
      if (key != null) keys.add(key);
    }
    return keys;
  }

  @override
  Future<void> clearAll() {
    return _serialized(() async {
      final index = await _loadIndex();
      final root = await _ensureRootDir();
      for (final subName in const ['audio', 'artwork', 'lyrics', 'images']) {
        final dir = Directory('${root.path}${Platform.pathSeparator}$subName');
        try {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
          await dir.create(recursive: true);
        } catch (_) {}
      }
      index.clear();
      await _saveIndex(index);
    });
  }

  @override
  Future<void> dispose() async {}
}

OfflineMediaStore createPlatformOfflineMediaStore() => IoOfflineMediaStore();
