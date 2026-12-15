import 'dart:typed_data';

import '../../lyrics/data/providers/lyrics_repository.dart';
import '../domain/download_models.dart';
import 'offline_media_store_stub.dart'
    if (dart.library.js_interop) 'offline_media_store_web.dart'
    if (dart.library.io) 'offline_media_store_io.dart';

/// プラットフォーム別（iOS/Android ファイルシステム・Web IndexedDB）のオフライン保存ストア。
abstract class OfflineMediaStore {
  Future<List<DownloadedTrackRecord>> listRecords();

  Future<DownloadedTrackRecord?> getRecord(String videoId);

  Future<void> saveTrack({
    required DownloadedTrackRecord record,
    required Uint8List audioBytes,
    Uint8List? artworkBytes,
    LyricsFetchOutcome? lyricsOutcome,
  });

  /// オフライン保存済みの音声再生 URL（IO: `file://...`, Web: `blob:...`）を返す。
  Future<String?> resolvePlaybackUrl(String videoId);

  /// オフライン保存済みのジャケット画像 URL（IO: `file://...`, Web: `blob:...`）を返す。
  Future<String?> resolveArtworkUrl(String videoId);

  /// オフライン保存済みの同期歌詞を返す。
  Future<LyricsFetchOutcome?> readLyrics(String videoId);

  Future<void> deleteTrack(String videoId);

  /// まとまりの画像・曲のサムネイルを [key] で保存する（Web では何もしない）。
  Future<void> saveImage(String key, Uint8List bytes, String mimeType);

  /// 保存した画像の表示用 URL（無ければ・Web では null）。
  Future<String?> resolveImageUrl(String key);

  Future<void> deleteImage(String key);

  /// 保存した画像のキーの一覧（Web では空）。
  Future<List<String>> listImageKeys();

  /// 曲・画像をすべて消す。
  Future<void> clearAll();

  Future<void> dispose();
}

/// 実行プラットフォームに適した [OfflineMediaStore] を生成する。
OfflineMediaStore createOfflineMediaStore() =>
    createPlatformOfflineMediaStore();

/// テスト・フォールバック用のインメモリ [OfflineMediaStore]。
class InMemoryOfflineMediaStore implements OfflineMediaStore {
  final Map<String, DownloadedTrackRecord> _records = {};
  final Map<String, Uint8List> _audio = {};
  final Map<String, Uint8List> _artwork = {};
  final Map<String, LyricsFetchOutcome> _lyrics = {};
  final Map<String, Uint8List> _images = {};

  Uint8List? imageBytesFor(String key) => _images[key];

  Uint8List? audioBytesFor(String videoId) => _audio[videoId];

  Uint8List? artworkBytesFor(String videoId) => _artwork[videoId];

  @override
  Future<List<DownloadedTrackRecord>> listRecords() async {
    return _records.values.toList(growable: false);
  }

  @override
  Future<DownloadedTrackRecord?> getRecord(String videoId) async {
    return _records[videoId];
  }

  @override
  Future<void> saveTrack({
    required DownloadedTrackRecord record,
    required Uint8List audioBytes,
    Uint8List? artworkBytes,
    LyricsFetchOutcome? lyricsOutcome,
  }) async {
    final id = record.videoId;
    _records[id] = record;
    _audio[id] = Uint8List.fromList(audioBytes);
    if (artworkBytes != null && artworkBytes.isNotEmpty) {
      _artwork[id] = Uint8List.fromList(artworkBytes);
    }
    if (lyricsOutcome != null) {
      _lyrics[id] = lyricsOutcome;
    }
  }

  @override
  Future<String?> resolvePlaybackUrl(String videoId) async {
    if (!_audio.containsKey(videoId)) return null;
    return 'memory://offline/audio/$videoId.m4a';
  }

  @override
  Future<String?> resolveArtworkUrl(String videoId) async {
    if (!_artwork.containsKey(videoId)) return null;
    return 'memory://offline/artwork/$videoId.jpg';
  }

  @override
  Future<LyricsFetchOutcome?> readLyrics(String videoId) async {
    return _lyrics[videoId];
  }

  @override
  Future<void> deleteTrack(String videoId) async {
    _records.remove(videoId);
    _audio.remove(videoId);
    _artwork.remove(videoId);
    _lyrics.remove(videoId);
  }

  @override
  Future<void> saveImage(String key, Uint8List bytes, String mimeType) async {
    _images[key] = Uint8List.fromList(bytes);
  }

  @override
  Future<String?> resolveImageUrl(String key) async {
    if (!_images.containsKey(key)) return null;
    return 'memory://offline/image/${Uri.encodeComponent(key)}';
  }

  @override
  Future<void> deleteImage(String key) async {
    _images.remove(key);
  }

  @override
  Future<List<String>> listImageKeys() async =>
      _images.keys.toList(growable: false);

  @override
  Future<void> clearAll() async {
    _records.clear();
    _audio.clear();
    _artwork.clear();
    _lyrics.clear();
    _images.clear();
  }

  @override
  Future<void> dispose() async {}
}
