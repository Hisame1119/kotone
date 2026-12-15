import 'dart:async';

import 'package:dio/dio.dart';

import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_provider.dart';
import '../cache/lyrics_cache_store.dart';

/// リポジトリ取得結果（採用ドキュメントと試行プロバイダ履歴）。
class LyricsFetchOutcome {
  const LyricsFetchOutcome({
    required this.document,
    required this.attemptedProviders,
    this.fromCache = false,
  });

  final LyricsDocument document;
  final List<String> attemptedProviders;
  final bool fromCache;
}

/// 優先順（既定: Unison → AMLL → BuaaaBot → LyricsPlus → LRCHub → LRCLIB → NetEase →
/// KuGou → LiriQo → YTM 公式、ユーザー設定で順序・オン/オフ変更可）に従い
/// フォールバックとキャッシュを制御する歌詞リポジトリ。
///
/// プロバイダが [LyricsProviderTemporarilyUnavailable] を投げたら次へ進む。
/// そのうえで歌詞が無かった場合は、休止明けに取り直せるよう、結果を永続キャッシュに
/// 保存せずメモリに [transientMissTtl] だけ置く。キャンセルされた取得は保存しない。
class LyricsRepository {
  LyricsRepository({
    required List<LyricsProvider> providers,
    this.activeProviderOrder,
    this._persistentCache,
    this.hitCacheTtl = const Duration(days: 7),
    this.missCacheTtl = const Duration(minutes: 15),
    this.transientMissTtl = const Duration(minutes: 3),
    DateTime Function()? clock,
  }) : _providers = List.unmodifiable(providers),
       _clock = clock ?? DateTime.now;

  final List<LyricsProvider> _providers;
  final List<LyricsProviderType> Function()? activeProviderOrder;
  final LyricsCacheStore? _persistentCache;
  final Duration hitCacheTtl;
  final Duration missCacheTtl;
  final Duration transientMissTtl;
  final DateTime Function() _clock;

  final Map<String, _CacheEntry> _cache = {};

  List<LyricsProvider> _resolveActiveProviders() {
    final resolver = activeProviderOrder;
    if (resolver == null) {
      return _providers;
    }
    final desiredOrder = resolver();
    final byType = <LyricsProviderType, LyricsProvider>{
      for (final p in _providers) p.type: p,
    };
    final result = <LyricsProvider>[];
    final seen = <LyricsProviderType>{};
    for (final type in desiredOrder) {
      final provider = byType[type];
      if (provider != null && seen.add(type)) {
        result.add(provider);
      }
    }
    return result;
  }

  Future<LyricsFetchOutcome> getLyrics(
    LyricsQuery query, {
    bool forceRefresh = false,
    LyricsProviderType? preferredProvider,
    CancelToken? cancelToken,
  }) async {
    final baseKey = query.storageKey;
    final now = _clock();

    if (preferredProvider != null) {
      return _getLyricsFromSingleProvider(
        query: query,
        baseKey: baseKey,
        providerType: preferredProvider,
        forceRefresh: forceRefresh,
        now: now,
        cancelToken: cancelToken,
      );
    }

    final activeProviders = _resolveActiveProviders();
    final activeTypes = <LyricsProviderType>{
      for (final p in activeProviders) p.type,
    };

    if (!forceRefresh) {
      final cached = _cache[baseKey];
      if (cached != null &&
          now.isBefore(cached.expiresAt) &&
          !_isStaleCachedDocument(cached.outcome.document, activeTypes)) {
        return LyricsFetchOutcome(
          document: cached.outcome.document,
          attemptedProviders: cached.outcome.attemptedProviders,
          fromCache: true,
        );
      }

      final persisted = await _persistentCache?.load(baseKey, now: now);
      if (persisted != null &&
          !_isStaleCachedDocument(persisted.outcome.document, activeTypes) &&
          !_isFromOlderProviderSet(persisted)) {
        _cache[baseKey] = _CacheEntry(
          outcome: persisted.outcome,
          expiresAt: persisted.expiresAt,
        );
        return persisted.outcome;
      }
    }

    final attempted = <String>[];
    LyricsDocument? bestDoc;
    var hadTransientFailure = false;

    for (final provider in activeProviders) {
      if (cancelToken?.isCancelled == true) {
        break;
      }
      attempted.add(provider.displayName);

      final LyricsDocument? candidate;
      try {
        candidate = await provider.fetchLyrics(query, cancelToken: cancelToken);
      } on LyricsProviderTemporarilyUnavailable {
        hadTransientFailure = true;
        continue;
      }
      if (candidate == null) {
        continue;
      }

      final allowTranslationTieBreak =
          candidate.source != LyricsProviderType.netease &&
          candidate.source != LyricsProviderType.kugou;
      final preferCandidate =
          bestDoc == null ||
          candidate.syncLevel.priority > bestDoc.syncLevel.priority ||
          (candidate.syncLevel.priority == bestDoc.syncLevel.priority &&
              allowTranslationTieBreak &&
              candidate.hasEmbeddedTranslations &&
              !bestDoc.hasEmbeddedTranslations);
      if (preferCandidate) {
        bestDoc = candidate;
      }

      // 単語・音節同期（最高精度）が得られたら下位プロバイダへ進まず確定
      if (bestDoc.syncLevel == LyricsSyncLevel.syllable) {
        break;
      }
    }

    final finalDoc =
        bestDoc ??
        LyricsDocument(
          videoId: query.videoId,
          title: query.title,
          artist: query.artist,
          album: query.album,
          syncLevel: LyricsSyncLevel.none,
          lines: const [],
          source: LyricsProviderType.ytmOfficial,
        );

    final outcome = LyricsFetchOutcome(
      document: finalDoc,
      attemptedProviders: List.unmodifiable(attempted),
    );

    // 曲送りで途中終了した結果は不完全なので覚えない
    if (cancelToken?.isCancelled == true) {
      return outcome;
    }

    final isMiss = finalDoc.syncLevel == LyricsSyncLevel.none;
    if (isMiss && hadTransientFailure) {
      _cache[baseKey] = _CacheEntry(
        outcome: outcome,
        expiresAt: now.add(transientMissTtl),
      );
      return outcome;
    }

    final ttl = isMiss ? missCacheTtl : hitCacheTtl;
    final expiresAt = now.add(ttl);
    _cache[baseKey] = _CacheEntry(outcome: outcome, expiresAt: expiresAt);
    await _persistentCache?.save(baseKey, outcome, expiresAt);

    return outcome;
  }

  Future<LyricsFetchOutcome> _getLyricsFromSingleProvider({
    required LyricsQuery query,
    required String baseKey,
    required LyricsProviderType providerType,
    required bool forceRefresh,
    required DateTime now,
    CancelToken? cancelToken,
  }) async {
    final scopedKey = '$baseKey::provider:${providerType.name}';
    if (!forceRefresh) {
      final cached = _cache[scopedKey];
      if (cached != null &&
          now.isBefore(cached.expiresAt) &&
          !_isStaleUnisonDocument(cached.outcome.document)) {
        return LyricsFetchOutcome(
          document: cached.outcome.document,
          attemptedProviders: cached.outcome.attemptedProviders,
          fromCache: true,
        );
      }
    }

    LyricsProvider? target;
    for (final p in _providers) {
      if (p.type == providerType) {
        target = p;
        break;
      }
    }

    if (target == null) {
      return LyricsFetchOutcome(
        document: LyricsDocument(
          videoId: query.videoId,
          title: query.title,
          artist: query.artist,
          album: query.album,
          syncLevel: LyricsSyncLevel.none,
          lines: const [],
          source: providerType,
        ),
        attemptedProviders: const [],
      );
    }

    LyricsDocument? candidate;
    var hadTransientFailure = false;
    try {
      candidate = await target.fetchLyrics(query, cancelToken: cancelToken);
    } on LyricsProviderTemporarilyUnavailable {
      hadTransientFailure = true;
    }
    final finalDoc =
        candidate ??
        LyricsDocument(
          videoId: query.videoId,
          title: query.title,
          artist: query.artist,
          album: query.album,
          syncLevel: LyricsSyncLevel.none,
          lines: const [],
          source: providerType,
        );
    final outcome = LyricsFetchOutcome(
      document: finalDoc,
      attemptedProviders: [target.displayName],
    );
    // 曲送りで途中終了した結果は覚えない
    if (cancelToken?.isCancelled == true) {
      return outcome;
    }
    final ttl = finalDoc.syncLevel != LyricsSyncLevel.none
        ? hitCacheTtl
        : (hadTransientFailure ? transientMissTtl : missCacheTtl);
    _cache[scopedKey] = _CacheEntry(outcome: outcome, expiresAt: now.add(ttl));
    return outcome;
  }

  bool _isStaleCachedDocument(
    LyricsDocument document,
    Set<LyricsProviderType> activeTypes,
  ) {
    if (_isStaleUnisonDocument(document)) return true;
    if (activeProviderOrder != null &&
        document.syncLevel != LyricsSyncLevel.none &&
        !activeTypes.contains(document.source)) {
      return true;
    }
    return false;
  }

  /// プロバイダ構成の変更前に保存された結果のうち、単語同期でないものは取り直す
  /// （新しいプロバイダで単語同期が見つかる可能性があるため）。単語同期はそのまま使う。
  bool _isFromOlderProviderSet(LyricsCachedRecord record) {
    return record.providerSetVersion <
            LyricsCacheStore.currentProviderSetVersion &&
        record.outcome.document.syncLevel != LyricsSyncLevel.syllable;
  }

  /// 投票機能の追加前に保存された Unison ドキュメントは `unisonLyricsId` を
  /// 欠いたままキャッシュされ、投票ボタンが表示されなくなる。ID を欠く
  /// Unison ドキュメントはキャッシュミスとして扱い、再取得で回復させる。
  bool _isStaleUnisonDocument(LyricsDocument document) {
    return document.source == LyricsProviderType.unison &&
        document.attribution?.unisonLyricsId == null;
  }

  void clearCache() {
    _cache.clear();
    final persistent = _persistentCache;
    if (persistent != null) {
      unawaited(persistent.clearAll());
    }
  }

  Future<void> clearAllCaches() async {
    _cache.clear();
    await _persistentCache?.clearAll();
  }
}

class _CacheEntry {
  const _CacheEntry({required this.outcome, required this.expiresAt});

  final LyricsFetchOutcome outcome;
  final DateTime expiresAt;
}
