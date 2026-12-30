import 'package:shared_preferences/shared_preferences.dart';

/// Persists per-track (`videoId` or `artist::title`) lyrics timing offsets (ms)
/// separately for song and video modes.
class LyricsOffsetStore {
  LyricsOffsetStore({Future<SharedPreferences>? prefsFuture})
    : _prefsFuture = prefsFuture ?? SharedPreferences.getInstance();

  static const String _keyPrefix = 'lyrics_offset_ms::';
  static const String _videoKeyPrefix = 'lyrics_video_offset_ms::';

  final Future<SharedPreferences> _prefsFuture;

  Future<int> loadOffsetMs(String trackKey) async {
    final normalized = trackKey.trim();
    if (normalized.isEmpty) {
      return 0;
    }
    final prefs = await _prefsFuture;
    return prefs.getInt('$_keyPrefix$normalized') ?? 0;
  }

  /// Loads the video-specific offset for [trackKey], or `null` if never saved.
  Future<int?> loadVideoOffsetMs(String trackKey) async {
    final normalized = trackKey.trim();
    if (normalized.isEmpty) {
      return null;
    }
    final prefs = await _prefsFuture;
    return prefs.getInt('$_videoKeyPrefix$normalized');
  }

  /// Loads both song and video offsets for [trackKey] in one read.
  Future<({int songOffsetMs, int? videoOffsetMs})> loadOffsets(
    String trackKey,
  ) async {
    final normalized = trackKey.trim();
    if (normalized.isEmpty) {
      return (songOffsetMs: 0, videoOffsetMs: null);
    }
    final prefs = await _prefsFuture;
    return (
      songOffsetMs: prefs.getInt('$_keyPrefix$normalized') ?? 0,
      videoOffsetMs: prefs.getInt('$_videoKeyPrefix$normalized'),
    );
  }

  Future<void> saveOffsetMs(String trackKey, int offsetMs) async {
    final normalized = trackKey.trim();
    if (normalized.isEmpty) {
      return;
    }
    final prefs = await _prefsFuture;
    if (offsetMs == 0) {
      await prefs.remove('$_keyPrefix$normalized');
    } else {
      await prefs.setInt('$_keyPrefix$normalized', offsetMs);
    }
  }

  /// Saves the video-specific offset for [trackKey].
  ///
  /// Stores `0` explicitly rather than removing the key so an explicit reset to
  /// `0` remains distinct from an unset video offset (which inherits song).
  Future<void> saveVideoOffsetMs(String trackKey, int offsetMs) async {
    final normalized = trackKey.trim();
    if (normalized.isEmpty) {
      return;
    }
    final prefs = await _prefsFuture;
    await prefs.setInt('$_videoKeyPrefix$normalized', offsetMs);
  }

  Future<void> resetOffsetMs(String trackKey) => saveOffsetMs(trackKey, 0);

  Future<void> resetVideoOffsetMs(String trackKey) =>
      saveVideoOffsetMs(trackKey, 0);
}
