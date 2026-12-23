import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/hidden_lyrics_models.dart';
import '../../domain/lyrics_models.dart';

/// Device-local persistent store for user-hidden lyrics entries.
///
/// Every public method awaits initial loading inside an internal serial queue
/// so callers (such as [LyricsRepository] or `PlayerController` on cold start)
/// always observe persisted entries and concurrent mutations never race.
class HiddenLyricsStore {
  HiddenLyricsStore({Future<SharedPreferences>? prefsFuture})
    : _prefsFuture = prefsFuture ?? SharedPreferences.getInstance();

  static const String storageKey = 'hidden_lyrics_v1';

  final Future<SharedPreferences> _prefsFuture;

  Future<void> _serialChain = Future<void>.value();
  bool _loaded = false;
  List<HiddenLyricsEntry> _entries = const [];

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialChain = _serialChain
        .then((_) async {
          try {
            final result = await action();
            completer.complete(result);
          } catch (error, stackTrace) {
            completer.completeError(error, stackTrace);
          }
        })
        .catchError((_) {});
    return completer.future;
  }

  Future<void> _ensureLoadedLocked() async {
    if (_loaded) return;
    try {
      final prefs = await _prefsFuture;
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) {
        _entries = const [];
        _loaded = true;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        _entries = const [];
        _loaded = true;
        return;
      }
      final parsed = <HiddenLyricsEntry>[];
      final seen = <String>{};
      for (final item in decoded) {
        if (item is! Map) continue;
        final entry = HiddenLyricsEntry.tryFromJson(
          Map<String, dynamic>.from(item),
        );
        if (entry != null && seen.add(entry.entryKey)) {
          parsed.add(entry);
        }
      }
      parsed.sort((a, b) => b.hiddenAt.compareTo(a.hiddenAt));
      _entries = List.unmodifiable(parsed);
    } catch (_) {
      _entries = const [];
    }
    _loaded = true;
  }

  Future<void> _persistLocked() async {
    try {
      final prefs = await _prefsFuture;
      if (_entries.isEmpty) {
        await prefs.remove(storageKey);
      } else {
        final encoded = jsonEncode([for (final e in _entries) e.toJson()]);
        await prefs.setString(storageKey, encoded);
      }
    } catch (_) {}
  }

  /// Returns all hidden entries sorted newest first.
  Future<List<HiddenLyricsEntry>> loadAll() {
    return _enqueue(() async {
      await _ensureLoadedLocked();
      return _entries;
    });
  }

  /// Adds [entry] if not already present and returns the updated entry list.
  Future<({bool added, List<HiddenLyricsEntry> entries})> add(
    HiddenLyricsEntry entry,
  ) {
    return _enqueue(() async {
      await _ensureLoadedLocked();
      final exists = _entries.any((e) => e.entryKey == entry.entryKey);
      if (exists) {
        return (added: false, entries: _entries);
      }
      final next = [entry, ..._entries]
        ..sort((a, b) => b.hiddenAt.compareTo(a.hiddenAt));
      _entries = List.unmodifiable(next);
      await _persistLocked();
      return (added: true, entries: _entries);
    });
  }

  /// Removes the entry matching [entry.entryKey] if present.
  Future<({bool removed, List<HiddenLyricsEntry> entries})> remove(
    HiddenLyricsEntry entry,
  ) {
    return _enqueue(() async {
      await _ensureLoadedLocked();
      final next = [
        for (final existing in _entries)
          if (existing.entryKey != entry.entryKey) existing,
      ];
      if (next.length == _entries.length) {
        return (removed: false, entries: _entries);
      }
      _entries = List.unmodifiable(next);
      await _persistLocked();
      return (removed: true, entries: _entries);
    });
  }

  /// Clears every hidden entry and returns the cleared track keys.
  Future<Set<String>> clearAll() {
    return _enqueue(() async {
      await _ensureLoadedLocked();
      final trackKeys = {for (final e in _entries) e.videoId};
      if (_entries.isEmpty) {
        return trackKeys;
      }
      _entries = const [];
      await _persistLocked();
      return trackKeys;
    });
  }

  /// Checks whether [entry] is currently present in the store.
  Future<bool> contains(HiddenLyricsEntry entry) {
    return _enqueue(() async {
      await _ensureLoadedLocked();
      return _entries.any((e) => e.entryKey == entry.entryKey);
    });
  }

  /// Checks whether [document] matches any hidden entry.
  Future<bool> isHidden(LyricsDocument document) {
    return _enqueue(() async {
      await _ensureLoadedLocked();
      if (_entries.isEmpty) return false;
      for (final entry in _entries) {
        if (entry.matchesDocument(document)) {
          return true;
        }
      }
      return false;
    });
  }

  /// Returns all hidden Unison submission IDs for [trackKey].
  Future<Set<int>> hiddenUnisonIdsFor(String trackKey) {
    final normalized = trackKey.trim();
    return _enqueue(() async {
      await _ensureLoadedLocked();
      if (_entries.isEmpty || normalized.isEmpty) {
        return const <int>{};
      }
      final ids = <int>{};
      for (final entry in _entries) {
        if (entry.kind == HiddenLyricsKind.unisonSubmission &&
            entry.videoId == normalized &&
            entry.unisonLyricsId != null) {
          ids.add(entry.unisonLyricsId!);
        }
      }
      return ids;
    });
  }
}
