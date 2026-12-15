import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../domain/lyrics_models.dart';

/// NetEase Cloud Music の曲検索（`/api/cloudsearch/pc`）と候補の照合。
///
/// NetEase の歌詞取得と、曲 ID で引く AMLL TTML Database の両方が使う。
/// 同じ曲を二重に検索しないよう、結果を [memoTtl] の間だけ覚える
/// （問い合わせ中のものは同じ Future を共有する）。
class NeteaseSearchClient {
  NeteaseSearchClient({
    required this.dio,
    String? baseUrl,
    this.memoTtl = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : baseUrl =
           baseUrl ??
           (kIsWeb ? '/api/lyrics-proxy/netease' : 'https://music.163.com'),
       _clock = clock ?? DateTime.now;

  final Dio dio;
  final String baseUrl;
  final Duration memoTtl;
  final DateTime Function() _clock;

  final Map<String, _MemoEntry> _memo = {};

  static final RegExp _nonAlnumPattern = RegExp(
    r'[^\p{L}\p{N}]',
    unicode: true,
  );
  static final RegExp _bracketSuffixPattern = RegExp(
    r'\s*(?:[\(\[（【《][^()\[\]（）【】《》]+[\)\]）】》]|-\s+[^-]+)\s*$',
  );
  static const List<String> _versionWords = [
    'live',
    'remix',
    'mix',
    'edit',
    'slowed',
    'speed',
    'nightcore',
    'reverb',
    'acoustic',
    'instrumental',
    'inst',
    'version',
    'ver',
    'cover',
    'demo',
    'karaoke',
    'remaster',
    'remastered',
  ];

  /// NetEase への GET に付けるオプション。
  static Options requestOptions() {
    return Options(
      sendTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 6),
      responseType: ResponseType.json,
      headers: kIsWeb
          ? null
          : const {
              'Referer': 'https://music.163.com',
              'User-Agent': 'Mozilla/5.0',
            },
    );
  }

  /// 曲名・歌手・長さに合う NetEase の曲 ID を、良い順に返す。
  ///
  /// 該当なしは空のリスト。通信失敗は [DioException]、壊れた応答は
  /// [FormatException] をそのまま投げる（呼び出し側で扱いを決める）。
  Future<List<int>> searchCandidateIds(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) {
    final title = query.title.trim();
    final mainArtist = extractMainArtist(query.artist);
    if (title.isEmpty || mainArtist.isEmpty) {
      return Future.value(const []);
    }
    final key = '$title\u0000$mainArtist\u0000${query.durationSeconds ?? 0}';
    final now = _clock();
    final cached = _memo[key];
    if (cached != null && now.isBefore(cached.expiresAt)) {
      return _followCancel(cached.future, cancelToken);
    }

    // 共有する問い合わせは呼び出し元のキャンセルに縛らない（AMLL 側の曲送りで
    // NetEase 側まで止まらないように）。各呼び出し元は自分のキャンセルだけで抜ける。
    final future = _search(query, title: title, mainArtist: mainArtist);
    final entry = _MemoEntry(future: future, expiresAt: now.add(memoTtl));
    _memo[key] = entry;
    // 失敗（キャンセル含む）は覚えない。次の呼び出しで取り直す。
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_memo[key], entry)) {
          _memo.remove(key);
        }
      },
    );
    _pruneExpired(now);
    return _followCancel(future, cancelToken);
  }

  /// [shared] を待つが、[cancelToken] がキャンセルされたらその呼び出し元だけ
  /// キャンセル例外で抜ける（共有の問い合わせは続ける）。
  static Future<T> _followCancel<T>(
    Future<T> shared,
    CancelToken? cancelToken,
  ) {
    if (cancelToken == null) return shared;
    final alreadyCancelled = cancelToken.cancelError;
    if (alreadyCancelled != null) return Future.error(alreadyCancelled);
    final completer = Completer<T>();
    shared.then(
      (value) {
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    cancelToken.whenCancel.then((error) {
      if (!completer.isCompleted) completer.completeError(error);
    });
    return completer.future;
  }

  Future<List<int>> _search(
    LyricsQuery query, {
    required String title,
    required String mainArtist,
  }) async {
    final baseTitle = stripTrailingTranslation(title) ?? title;
    final searchKeyword = '$baseTitle $mainArtist'.trim();
    final searchResp = await dio.get<dynamic>(
      '$baseUrl/api/cloudsearch/pc',
      queryParameters: {'s': searchKeyword, 'type': 1, 'limit': 10},
      options: requestOptions(),
    );

    final searchMap = asJsonMap(searchResp.data);
    final resultMap = searchMap?['result'];
    final songs = (resultMap is Map ? resultMap['songs'] : null);
    if (songs is! List || songs.isEmpty) {
      return const [];
    }

    return _matchCandidateIds(
      songs: songs,
      title: title,
      artist: mainArtist,
      durationMs: (query.durationSeconds ?? 0) * 1000,
    );
  }

  void _pruneExpired(DateTime now) {
    if (_memo.length < 64) return;
    _memo.removeWhere((_, entry) => !now.isBefore(entry.expiresAt));
  }

  List<int> _matchCandidateIds({
    required List<dynamic> songs,
    required String title,
    required String artist,
    required int durationMs,
  }) {
    final normTitle = normalizeName(title);
    final strippedTitle = stripTrailingTranslation(title);
    final normTitles = <String>{
      if (normTitle.isNotEmpty) normTitle,
      if (strippedTitle != null && normalizeName(strippedTitle).isNotEmpty)
        normalizeName(strippedTitle),
    };
    final normArtist = normalizeName(artist);
    if (normTitles.isEmpty || normArtist.isEmpty) {
      return const [];
    }

    final hasDuration = durationMs > 0;
    final hits = <_NeteaseHit>[];

    for (final raw in songs) {
      if (raw is! Map) continue;
      final song = Map<String, dynamic>.from(raw);
      final id = (song['id'] as num?)?.toInt();
      if (id == null) continue;
      final lengthMs = ((song['dt'] ?? song['duration']) as num?)?.toInt() ?? 0;
      final deltaMs = (hasDuration && lengthMs > 0)
          ? (lengthMs - durationMs).abs()
          : 0;
      if (hasDuration && lengthMs > 0 && deltaMs > 4000) {
        continue;
      }

      final songNames = _extractAllNormalizedNames(song);
      final titleMatches = songNames.any(normTitles.contains);
      if (!titleMatches) {
        continue;
      }

      final rawArtists = (song['ar'] ?? song['artists']);
      final artistList = rawArtists is List ? rawArtists : const [];
      var artistMatched = false;
      for (final a in artistList) {
        if (a is! Map) continue;
        final aNames = _extractAllNormalizedNames(Map<String, dynamic>.from(a));
        if (aNames.contains(normArtist)) {
          artistMatched = true;
          break;
        }
      }

      if (!artistMatched && !(hasDuration && lengthMs > 0 && deltaMs <= 1000)) {
        continue;
      }

      final exactTitle = songNames.contains(normTitle);
      hits.add(
        _NeteaseHit(
          id: id,
          artistMatched: artistMatched,
          exactTitle: exactTitle,
          deltaMs: deltaMs,
        ),
      );
    }

    if (hits.isEmpty) {
      return const [];
    }

    final artistMatchedHits = hits.where((h) => h.artistMatched).toList();
    final pool = artistMatchedHits.isNotEmpty ? artistMatchedHits : hits;
    pool.sort((a, b) {
      if (a.exactTitle != b.exactTitle) return a.exactTitle ? -1 : 1;
      final deltaCmp = a.deltaMs.compareTo(b.deltaMs);
      return deltaCmp != 0 ? deltaCmp : a.id.compareTo(b.id);
    });
    return [for (final h in pool) h.id];
  }

  /// 「歌手A, 歌手B」「A feat. B」などから筆頭の歌手名を取り出す。
  static String extractMainArtist(String rawArtist) {
    final trimmed = rawArtist.trim();
    if (trimmed.isEmpty) return '';
    return trimmed
        .split(
          RegExp(r'\s*(?:,|、|&|/| feat\.| ft\.|×)\s*', caseSensitive: false),
        )
        .first
        .trim();
  }

  /// 末尾の訳題（括弧書き・「- 副題」）を外す。版違いを示す語を含む場合は外さない。
  static String? stripTrailingTranslation(String title) {
    final match = _bracketSuffixPattern.firstMatch(title);
    if (match == null) return null;
    final suffixLower = match.group(0)!.toLowerCase();
    for (final w in _versionWords) {
      if (suffixLower.contains(w)) {
        return null;
      }
    }
    final stripped = title.substring(0, match.start).trim();
    return stripped.isEmpty ? null : stripped;
  }

  static List<String> _extractAllNormalizedNames(Map<String, dynamic> map) {
    final result = <String>[];
    void add(dynamic raw) {
      if (raw is String) {
        final norm = normalizeName(raw);
        if (norm.isNotEmpty) result.add(norm);
      } else if (raw is List) {
        for (final item in raw) {
          add(item);
        }
      }
    }

    add(map['name']);
    add(map['alia']);
    add(map['alias']);
    add(map['tns']);
    add(map['transNames']);
    return result;
  }

  static String normalizeName(String raw) {
    return raw.toLowerCase().replaceAll(_nonAlnumPattern, '');
  }

  static Map<String, dynamic>? asJsonMap(dynamic raw) {
    dynamic decoded = raw;
    if (decoded is String) {
      decoded = jsonDecode(decoded);
    }
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    return null;
  }
}

class _MemoEntry {
  const _MemoEntry({required this.future, required this.expiresAt});

  final Future<List<int>> future;
  final DateTime expiresAt;
}

class _NeteaseHit {
  const _NeteaseHit({
    required this.id,
    required this.artistMatched,
    required this.exactTitle,
    required this.deltaMs,
  });

  final int id;
  final bool artistMatched;
  final bool exactTitle;
  final int deltaMs;
}
