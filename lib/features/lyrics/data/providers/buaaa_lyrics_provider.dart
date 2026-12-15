import 'dart:convert';

import 'package:dio/dio.dart';

import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_provider.dart';
import '../parsers/timed_words.dart';
import 'provider_rest_gate.dart';
import 'track_match.dart';

/// BuaaaBot（`buaaa.buachi.work`）の歌詞プロバイダ。
///
/// 日本語の曲を中心に、運営が独自に作った単語同期歌詞を LyricsPlus（KPoe）互換の
/// JSON で返す。歌詞 API 向けの利用規約は無く、公開の説明ページ
/// （`/api/lyrics/docs`）の範囲で使う。
///
/// - まず `id=<videoId>` で引く。説明ページによると、登録済みの動画との直接照合で
///   カバー曲の時刻のずれも解決される。この前提で曲名・歌手の照合はしないが、
///   空の応答と曲より長すぎる歌詞は捨てる。
/// - 404 のとき（または videoId が無いとき）は曲名で引き、[searchResultMatchesTrack]
///   で照合してから使う（検索がかなり緩いため）。
class BuaaaLyricsProvider implements LyricsProvider {
  BuaaaLyricsProvider({
    required this.dio,
    ProviderRestGate? restGate,
    this.endpoint = 'https://buaaa.buachi.work/api/v2/lyrics/get',
  }) : restGate = restGate ?? ProviderRestGate();

  final Dio dio;
  final ProviderRestGate restGate;
  final String endpoint;

  static const String _restKey = 'buaaa';

  /// 歌詞が曲より長くてよい幅（丸めと版の揺れ）。
  static const int idPathOverrunSec = 3;

  static const LyricsAttribution attribution = LyricsAttribution(
    providerName: 'BuaaaBot',
    providerUrl: 'https://buaaa.buachi.work/',
  );

  @override
  LyricsProviderType get type => LyricsProviderType.buaaa;

  @override
  String get displayName => type.displayName;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    if (restGate.isResting(_restKey)) {
      throw const LyricsProviderTemporarilyUnavailable(
        LyricsProviderType.buaaa,
        'resting',
      );
    }
    final videoId = query.videoId.trim();
    final title = query.title.trim();

    if (videoId.isNotEmpty) {
      final json = await _get({'id': videoId}, cancelToken);
      if (json != _notFound) {
        // id で当たった。中身が使えなくても曲名では引き直さない
        // （カバー動画の id で当たったとき、曲名で引くと原曲の時刻が返ってずれる）。
        return _fromIdLookup(json as Map<String, dynamic>?, query);
      }
    }

    if (title.isEmpty) return null;
    final params = <String, dynamic>{'title': title};
    final artist = query.artist.trim();
    if (artist.isNotEmpty) params['artist'] = artist;
    final duration = query.durationSeconds;
    if (duration != null && duration > 0) params['duration'] = duration;

    final json = await _get(params, cancelToken);
    if (json == _notFound || json == null) return null;
    final map = json as Map<String, dynamic>;
    final lines = parseBuaaaRows(map);
    if (lines.isEmpty) return null;
    final meta = _metadata(map);
    final matched = searchResultMatchesTrack(
      candidateTitle: meta.title,
      candidateArtist: meta.artist,
      lyricEndMs: timedLinesEndMs(lines),
      wantTitle: title,
      wantArtist: artist,
      wantDurationSec: duration,
    );
    if (!matched) return null;
    return _document(lines, query);
  }

  LyricsDocument? _fromIdLookup(Map<String, dynamic>? json, LyricsQuery query) {
    if (json == null) return null;
    final lines = parseBuaaaRows(json);
    if (lines.isEmpty) return null;
    final duration = query.durationSeconds;
    final endMs = timedLinesEndMs(lines);
    if (duration != null &&
        duration > 0 &&
        endMs != null &&
        endMs > (duration + idPathOverrunSec) * 1000) {
      return null; // 曲より長い歌詞は別の動画のものとみなす
    }
    return _document(lines, query);
  }

  LyricsDocument? _document(List<TimedLine> lines, LyricsQuery query) {
    return buildTimedDocument(
      lines,
      query: query,
      provider: LyricsProviderType.buaaa,
      attribution: attribution,
    );
  }

  static const Object _notFound = Object();

  /// JSON（Map）か null（中身が使えない）、404 なら [_notFound]。
  /// 断られた・落ちているときは休止して例外。
  Future<Object?> _get(
    Map<String, dynamic> params,
    CancelToken? cancelToken,
  ) async {
    try {
      final resp = await dio.get<dynamic>(
        endpoint,
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 8),
          responseType: ResponseType.json,
        ),
      );
      dynamic body = resp.data;
      if (body is String) {
        try {
          body = jsonDecode(body);
        } on FormatException {
          restGate.restUnavailable(_restKey);
          throw const LyricsProviderTemporarilyUnavailable(
            LyricsProviderType.buaaa,
            'bad json',
          );
        }
      }
      if (body is! Map) return null;
      final map = Map<String, dynamic>.from(body);
      if (map['status'] == 'error') return null;
      return map;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      if (isNotFoundResponse(e)) return _notFound;
      if (!restGate.restForStatus(
        _restKey,
        e.response?.statusCode,
        headers: e.response?.headers,
      )) {
        restGate.restUnavailable(_restKey);
      }
      throw LyricsProviderTemporarilyUnavailable(
        LyricsProviderType.buaaa,
        e.response?.statusCode?.toString() ?? e.type.name,
      );
    }
  }

  static ({String? title, String? artist}) _metadata(Map<String, dynamic> m) {
    String? pick(String key) {
      final meta = m['metadata'];
      final data = m['data'];
      final v =
          (meta is Map ? meta[key] : null) ?? (data is Map ? data[key] : null);
      return v is String ? v : null;
    }

    return (title: pick('title'), artist: pick('artist'));
  }
}

/// LyricsPlus（KPoe）互換 JSON の行を [TimedLine] に変換する。
///
/// 行は `lyrics[]`（今の実物）か `data.lyrics[]`（説明ページの形）。各行の
/// `syllabus[]` が語。ハモリ（`isBackground`）は本編と重なる別のタイムラインなので
/// 混ぜない。
List<TimedLine> parseBuaaaRows(Map<String, dynamic> json) {
  final data = json['data'];
  final rows = json['lyrics'] is List
      ? json['lyrics'] as List
      : (data is Map && data['lyrics'] is List ? data['lyrics'] as List : null);
  if (rows == null) return const [];

  final result = <TimedLine>[];
  for (final row in rows) {
    if (row is! Map) continue;
    final words = <TimedWord>[];
    int? lastWordEnd;
    final syllabus = row['syllabus'];
    if (syllabus is List) {
      for (final s in syllabus) {
        if (s is! Map || s['isBackground'] == true) continue;
        final t = _ms(s['time']);
        final text = s['text'];
        if (t == null || text is! String || text.isEmpty) continue;
        final dur = _ms(s['duration']);
        final end = (dur != null && dur > 0) ? t + dur : null;
        words.add(TimedWord(text: text, startMs: t, endMs: end));
        lastWordEnd = end;
      }
    }
    final start =
        _ms(row['time']) ?? (words.isNotEmpty ? words.first.startMs : null);
    if (start == null) continue;
    final rowText = row['text'];
    final text = words.isNotEmpty
        ? words.map((w) => w.text).join()
        : (rowText is String ? rowText : '');
    if (text.trim().isEmpty) continue;
    final rowDur = _ms(row['duration']);
    result.add(
      TimedLine(
        startMs: start,
        endMs:
            lastWordEnd ??
            ((rowDur != null && rowDur > 0) ? start + rowDur : null),
        text: text,
        words: words,
      ),
    );
  }
  return result;
}

int? _ms(dynamic v) {
  if (v is num && v.isFinite) return v.round();
  if (v is String) {
    final n = num.tryParse(v);
    if (n != null && n.isFinite) return n.round();
  }
  return null;
}
