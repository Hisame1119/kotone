import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/lyrics_models.dart';
import '../providers/lyrics_repository.dart';

/// 永続キャッシュから読み出された歌詞レコード。
class LyricsCachedRecord {
  const LyricsCachedRecord({
    required this.outcome,
    required this.expiresAt,
    this.providerSetVersion = 1,
  });

  final LyricsFetchOutcome outcome;
  final DateTime expiresAt;

  /// 保存したときのプロバイダ構成の版（記録が無い古い保存は 1）。
  final int providerSetVersion;
}

/// Unison 帰属情報を含めて歌詞ドキュメントを端末内へ永続キャッシュ（LRU）するストア。
class LyricsCacheStore {
  LyricsCacheStore({
    Future<SharedPreferences>? prefsFuture,
    this.maxEntries = 60,
  }) : _prefsFuture = prefsFuture ?? SharedPreferences.getInstance();

  static const String _docPrefix = 'lyrics_doc_cache_v2::';
  static const String _indexKey = 'lyrics_doc_cache_index_v2';
  static const String _legacyDocPrefix = 'lyrics_doc_cache_v1::';
  static const String _legacyIndexKey = 'lyrics_doc_cache_index_v1';

  /// プロバイダ構成の版。プロバイダを追加したら上げる
  /// （2: AMLL / BuaaaBot / LiriQo を追加）。
  static const int currentProviderSetVersion = 2;

  final Future<SharedPreferences> _prefsFuture;
  final int maxEntries;

  Future<void> _serialChain = Future<void>.value();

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

  Future<LyricsCachedRecord?> load(String cacheKey, {DateTime? now}) {
    final normalized = cacheKey.trim();
    if (normalized.isEmpty) {
      return Future<LyricsCachedRecord?>.value(null);
    }
    return _enqueue(() async {
      try {
        final prefs = await _prefsFuture;
        final raw = prefs.getString('$_docPrefix$normalized');
        if (raw == null || raw.isEmpty) {
          return null;
        }
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          await _removeKey(prefs, normalized);
          return null;
        }
        final map = Map<String, dynamic>.from(decoded);
        final expiresAt = DateTime.tryParse(map['expiresAt'] as String? ?? '');
        final rawDoc = map['document'];
        if (expiresAt == null || rawDoc is! Map) {
          await _removeKey(prefs, normalized);
          return null;
        }

        final checkNow = now ?? DateTime.now();
        if (!checkNow.isBefore(expiresAt)) {
          await _removeKey(prefs, normalized);
          return null;
        }

        final doc = LyricsDocument.fromJson(Map<String, dynamic>.from(rawDoc));
        final rawAttempted = map['attemptedProviders'];
        final attempted = rawAttempted is List
            ? [
                for (final p in rawAttempted)
                  if (p is String) p,
              ]
            : const <String>[];

        await _touchLruIndex(prefs, normalized);
        return LyricsCachedRecord(
          outcome: LyricsFetchOutcome(
            document: doc,
            attemptedProviders: List.unmodifiable(attempted),
            fromCache: true,
          ),
          expiresAt: expiresAt,
          providerSetVersion: (map['providerSetVersion'] as num?)?.toInt() ?? 1,
        );
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> save(
    String cacheKey,
    LyricsFetchOutcome outcome,
    DateTime expiresAt,
  ) {
    final normalized = cacheKey.trim();
    if (normalized.isEmpty) {
      return Future<void>.value();
    }
    return _enqueue(() async {
      try {
        final prefs = await _prefsFuture;
        final payload = jsonEncode({
          'expiresAt': expiresAt.toUtc().toIso8601String(),
          'providerSetVersion': currentProviderSetVersion,
          'attemptedProviders': outcome.attemptedProviders,
          'document': outcome.document.toJson(),
        });
        await prefs.setString('$_docPrefix$normalized', payload);

        final index = List<String>.from(prefs.getStringList(_indexKey) ?? []);
        index.remove(normalized);
        index.add(normalized);

        while (index.length > maxEntries) {
          final oldest = index.removeAt(0);
          await prefs.remove('$_docPrefix$oldest');
        }
        await prefs.setStringList(_indexKey, index);
      } catch (_) {}
    });
  }

  /// Removes a single cached entry and updates the LRU index.
  Future<void> remove(String cacheKey) {
    final normalized = cacheKey.trim();
    if (normalized.isEmpty) {
      return Future<void>.value();
    }
    return _enqueue(() async {
      try {
        final prefs = await _prefsFuture;
        await _removeKey(prefs, normalized);
      } catch (_) {}
    });
  }

  Future<int> count() {
    return _enqueue(() async {
      try {
        final prefs = await _prefsFuture;
        return (prefs.getStringList(_indexKey) ?? const <String>[]).length;
      } catch (_) {
        return 0;
      }
    });
  }

  Future<void> clearAll() {
    return _enqueue(() async {
      try {
        final prefs = await _prefsFuture;
        final index = prefs.getStringList(_indexKey) ?? const <String>[];
        for (final key in index) {
          await prefs.remove('$_docPrefix$key');
        }
        await prefs.remove(_indexKey);

        final legacyIndex =
            prefs.getStringList(_legacyIndexKey) ?? const <String>[];
        for (final key in legacyIndex) {
          await prefs.remove('$_legacyDocPrefix$key');
        }
        await prefs.remove(_legacyIndexKey);
      } catch (_) {}
    });
  }

  Future<void> _touchLruIndex(SharedPreferences prefs, String key) async {
    final index = List<String>.from(prefs.getStringList(_indexKey) ?? []);
    if (index.isNotEmpty && index.last == key) {
      return;
    }
    index.remove(key);
    index.add(key);
    await prefs.setStringList(_indexKey, index);
  }

  Future<void> _removeKey(SharedPreferences prefs, String key) async {
    await prefs.remove('$_docPrefix$key');
    final index = List<String>.from(prefs.getStringList(_indexKey) ?? []);
    if (index.remove(key)) {
      await prefs.setStringList(_indexKey, index);
    }
  }
}
