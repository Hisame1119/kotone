import 'dart:convert';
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

  /// 保存済みの曲へ歌詞だけを後から保存する。対象が無ければ何もせず false。
  Future<bool> saveLyrics(String videoId, LyricsFetchOutcome outcome);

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

/// Web 保存のエンベロープ（記録＋歌詞）を組み立てる。
///
/// [lyricsOutcome] が無いときは既存エンベロープの歌詞を保持し、
/// ジャケットを渡さないときは既存のジャケット情報を保持する
/// （null 上書きで消さない）。
String buildTrackEnvelope({
  required DownloadedTrackRecord record,
  LyricsFetchOutcome? lyricsOutcome,
  Map<String, dynamic>? existingEnvelope,
  required bool hasArtworkBytes,
}) {
  final existingRecordRaw = existingEnvelope?['record'];
  final existingRecord = existingRecordRaw is Map
      ? DownloadedTrackRecord.fromJson(
          Map<String, dynamic>.from(existingRecordRaw),
        )
      : null;
  final keepLyrics =
      lyricsOutcome == null && existingEnvelope?['lyrics'] != null;
  final keepArtwork =
      !hasArtworkBytes &&
      existingRecord != null &&
      existingRecord.artworkSizeBytes > 0;
  final effectiveRecord = record.copyWith(
    hasLyrics: record.hasLyrics || lyricsOutcome != null || keepLyrics,
    artworkSizeBytes: keepArtwork ? existingRecord.artworkSizeBytes : null,
    artworkMimeType: keepArtwork ? existingRecord.artworkMimeType : null,
  );
  return jsonEncode({
    'record': effectiveRecord.toJson(),
    if (lyricsOutcome != null)
      'lyrics': {
        'attemptedProviders': lyricsOutcome.attemptedProviders,
        'document': lyricsOutcome.document.toJson(),
      }
    else if (keepLyrics)
      'lyrics': existingEnvelope!['lyrics'],
  });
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
    final prev = _records[id];
    final keepArtwork =
        (artworkBytes == null || artworkBytes.isEmpty) &&
        prev != null &&
        prev.artworkSizeBytes > 0;
    _records[id] = record.copyWith(
      hasLyrics:
          record.hasLyrics ||
          lyricsOutcome != null ||
          (prev?.hasLyrics ?? false),
      artworkSizeBytes: keepArtwork ? prev.artworkSizeBytes : null,
      artworkMimeType: keepArtwork ? prev.artworkMimeType : null,
    );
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
  Future<bool> saveLyrics(String videoId, LyricsFetchOutcome outcome) async {
    final prev = _records[videoId];
    if (prev == null) return false;
    _lyrics[videoId] = outcome;
    _records[videoId] = prev.copyWith(hasLyrics: true);
    return true;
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
