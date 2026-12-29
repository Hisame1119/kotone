import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/ytm_models.dart';

/// Home・検索・ライブラリ・ムードの各フィードを端末ストレージに永続化するストア。
class YtmFeedCacheStore {
  static const String _keyPrefix = 'ytm_feed_cache_v1_';
  static const Duration _defaultMaxAge = Duration(days: 7);
  static const int _maxShelves = 24;
  static const int _maxShelfItems = 40;
  static const int _maxTracks = 120;

  String _storageKey(String scope, String feedKey) {
    return '$_keyPrefix${scope}_$feedKey';
  }

  Future<SharedPreferences?> _prefsOrNull() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<List<YtmShelf>?> loadShelves(
    String scope,
    String feedKey, {
    Duration maxAge = _defaultMaxAge,
  }) async {
    final prefs = await _prefsOrNull();
    if (prefs == null) return null;
    final raw = prefs.getString(_storageKey(scope, feedKey));
    if (raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final savedAtMs = (decoded['savedAtMs'] as num?)?.toInt();
      if (savedAtMs == null) return null;
      final ageMs = DateTime.now().toUtc().millisecondsSinceEpoch - savedAtMs;
      if (ageMs < 0 || ageMs > maxAge.inMilliseconds) return null;
      final list = decoded['items'];
      if (list is! List) return null;
      final shelves = <YtmShelf>[];
      for (final entry in list) {
        if (entry is Map) {
          final shelf = YtmShelf.fromJson(Map<String, dynamic>.from(entry));
          if (shelf.items.isNotEmpty) {
            shelves.add(shelf);
          }
        }
      }
      return shelves;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveShelves(
    String scope,
    String feedKey,
    List<YtmShelf> shelves,
  ) async {
    final prefs = await _prefsOrNull();
    if (prefs == null) return;
    final capped = [
      for (final shelf in shelves.take(_maxShelves))
        shelf.withItems(
          shelf.items.take(_maxShelfItems).toList(growable: false),
        ),
    ];
    final payload = jsonEncode({
      'savedAtMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      'items': [for (final s in capped) s.toJson()],
    });
    await prefs.setString(_storageKey(scope, feedKey), payload);
  }

  Future<List<YtmTrack>?> loadTracks(
    String scope,
    String feedKey, {
    Duration maxAge = _defaultMaxAge,
  }) async {
    final prefs = await _prefsOrNull();
    if (prefs == null) return null;
    final raw = prefs.getString(_storageKey(scope, feedKey));
    if (raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final savedAtMs = (decoded['savedAtMs'] as num?)?.toInt();
      if (savedAtMs == null) return null;
      final ageMs = DateTime.now().toUtc().millisecondsSinceEpoch - savedAtMs;
      if (ageMs < 0 || ageMs > maxAge.inMilliseconds) return null;
      final list = decoded['items'];
      if (list is! List) return null;
      final tracks = <YtmTrack>[];
      for (final entry in list) {
        if (entry is Map) {
          tracks.add(YtmTrack.fromJson(Map<String, dynamic>.from(entry)));
        }
      }
      return tracks;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveTracks(
    String scope,
    String feedKey,
    List<YtmTrack> tracks,
  ) async {
    final prefs = await _prefsOrNull();
    if (prefs == null) return;
    final capped = tracks.take(_maxTracks).toList(growable: false);
    final payload = jsonEncode({
      'savedAtMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      'items': [for (final t in capped) t.toJson()],
    });
    await prefs.setString(_storageKey(scope, feedKey), payload);
  }

  Future<void> remove(String scope, String feedKey) async {
    final prefs = await _prefsOrNull();
    await prefs?.remove(_storageKey(scope, feedKey));
  }

  Future<void> clearScope(String scope) async {
    final prefs = await _prefsOrNull();
    if (prefs == null) return;
    final targetPrefix = '$_keyPrefix${scope}_';
    for (final key in prefs.getKeys().toList(growable: false)) {
      if (key.startsWith(targetPrefix)) {
        await prefs.remove(key);
      }
    }
  }

  Future<void> clearAll() async {
    final prefs = await _prefsOrNull();
    if (prefs == null) return;
    for (final key in prefs.getKeys().toList(growable: false)) {
      if (key.startsWith(_keyPrefix)) {
        await prefs.remove(key);
      }
    }
  }
}
