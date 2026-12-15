import 'dart:convert';

import 'package:dio/dio.dart';

import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_provider.dart';
import '../parsers/plain_lyrics_parser.dart';
import '../parsers/timed_words.dart';
import 'provider_rest_gate.dart';
import 'track_match.dart';

/// LiriQo（`api.liriqo-alfarrizi.my.id`）の歌詞プロバイダ。
///
/// Apple Music などを束ねた無料 API。videoId でそのまま引ける。個人運営で応答に
/// 数秒かかり、別の曲が返ることもあるので、既定の並びでは最後の手段に置く。
///
/// 利用規約（GitHub `AlFarrizi-Studio/LiriQo` の TERMS_OF_SERVICE.md）に従い、
/// `User-Agent` と `X-Client-ID` にはアプリ名とバージョンだけを送り、取得元の名前を
/// 帰属表示に残す。429 / 503 は `Retry-After` を守って休止する。
class LiriqoLyricsProvider implements LyricsProvider {
  LiriqoLyricsProvider({
    required this.dio,
    required this.appVersion,
    ProviderRestGate? restGate,
    this.endpoint = 'https://api.liriqo-alfarrizi.my.id/v1/lyrics',
  }) : restGate = restGate ?? ProviderRestGate();

  final Dio dio;

  /// アプリのバージョン（`User-Agent` 用）。取れなければ空文字でよい。
  final Future<String> Function() appVersion;
  final ProviderRestGate restGate;
  final String endpoint;

  static const String clientId = 'kotone';
  static const String _restKey = 'liriqo';

  /// 歌詞が曲の長さのこれ未満で終わるなら別の曲とみなす。
  static const double minCoverage = 0.75;

  static const Map<String, int> _syncRank = {
    'syllable': 4,
    'word': 3,
    'line': 2,
    'plain': 1,
  };

  @override
  LyricsProviderType get type => LyricsProviderType.liriqo;

  @override
  String get displayName => type.displayName;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    if (restGate.isResting(_restKey)) {
      throw const LyricsProviderTemporarilyUnavailable(
        LyricsProviderType.liriqo,
        'resting',
      );
    }
    final videoId = query.videoId.trim();
    final title = query.title.trim();
    final params = <String, dynamic>{};
    if (videoId.isNotEmpty) {
      params['v'] = videoId;
    } else if (title.isNotEmpty) {
      params['title'] = title;
      final artist = query.artist.trim();
      if (artist.isNotEmpty) {
        params['artist'] = artist;
      }
    } else {
      return null;
    }
    final duration = query.durationSeconds;
    if (duration != null && duration > 0) params['duration'] = duration;

    final json = await _get(params, cancelToken);
    if (json == null) return null;
    return convertLiriqoResponse(json, query);
  }

  Future<Map<String, dynamic>?> _get(
    Map<String, dynamic> params,
    CancelToken? cancelToken,
  ) async {
    var version = '';
    try {
      version = (await appVersion()).trim();
    } catch (_) {}
    try {
      final resp = await dio.get<dynamic>(
        endpoint,
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 15),
          responseType: ResponseType.json,
          headers: {
            'User-Agent': version.isEmpty ? 'Kotone' : 'Kotone/$version',
            'X-Client-ID': clientId,
          },
        ),
      );
      dynamic body = resp.data;
      if (body is String) {
        try {
          body = jsonDecode(body);
        } on FormatException {
          restGate.restUnavailable(_restKey);
          throw const LyricsProviderTemporarilyUnavailable(
            LyricsProviderType.liriqo,
            'bad json',
          );
        }
      }
      if (body is! Map) return null;
      final map = Map<String, dynamic>.from(body);
      if (map['error'] != null) return null;
      return map;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      final status = e.response?.statusCode;
      if (status == 404 || status == 400) return null;
      if (!restGate.restForStatus(
        _restKey,
        status,
        headers: e.response?.headers,
      )) {
        restGate.restUnavailable(_restKey);
      }
      throw LyricsProviderTemporarilyUnavailable(
        LyricsProviderType.liriqo,
        status?.toString() ?? e.type.name,
      );
    }
  }

  /// 応答から最も細かい同期のトラックを選び、歌詞ドキュメントにする。
  /// 別の曲と判断したもの・使えるトラックが無いものは null。
  static LyricsDocument? convertLiriqoResponse(
    Map<String, dynamic> json,
    LyricsQuery query,
  ) {
    final tracks = json['tracks'];
    if (tracks is! List) return null;

    // 同期の細かい順に並べ、変換できる最初のものを使う（壊れた候補は飛ばす）
    final timedCandidates =
        <({int rank, Map<String, dynamic> track, List<TimedLine> lines})>[];
    String? plainText;
    Map<String, dynamic>? plainTrack;
    for (final raw in tracks) {
      if (raw is! Map) continue;
      final track = Map<String, dynamic>.from(raw);
      final rank =
          _syncRank[(track['syncLevel'] as Object?)
              ?.toString()
              .toLowerCase()] ??
          0;
      final timed = track['timed'];
      if (rank >= 2 && timed is List && timed.isNotEmpty) {
        final lines = _timedLines(timed);
        if (lines.isNotEmpty) {
          timedCandidates.add((rank: rank, track: track, lines: lines));
        }
      }
      final plain = track['plain'];
      if (plainText == null && plain is String && plain.trim().isNotEmpty) {
        plainText = plain;
        plainTrack = track;
      }
    }

    final metadata = json['metadata'];
    String? metaOf(Map<String, dynamic>? track, String key) {
      final v = track?[key] ?? (metadata is Map ? metadata[key] : null);
      return v is String ? v : null;
    }

    // 同じ細かさなら応答の順（先に来たもの）を優先する
    final bestCandidate = timedCandidates.isEmpty
        ? null
        : timedCandidates.reduce((a, b) => b.rank > a.rank ? b : a);
    final best = bestCandidate?.track;
    final chosen = best ?? plainTrack;
    if (chosen == null) return null;

    // 曲名がかすりもしないものは捨てる（存在しない videoId に無関係の曲が返った実測あり）
    final saidTitle = normalizeTrackText(metaOf(chosen, 'title'));
    final wantTitle = normalizeTrackText(query.title);
    if (saidTitle.isNotEmpty &&
        wantTitle.isNotEmpty &&
        !saidTitle.contains(wantTitle) &&
        !wantTitle.contains(saidTitle)) {
      return null;
    }

    final attribution = _attribution(chosen);

    if (bestCandidate != null) {
      final lines = bestCandidate.lines;
      final duration = query.durationSeconds;
      final endMs = timedLinesEndMs(lines);
      if (duration != null &&
          duration > 0 &&
          endMs != null &&
          endMs / 1000 < duration * minCoverage) {
        return null; // 曲の途中で歌詞が尽きる＝中身が別の曲
      }
      return buildTimedDocument(
        lines,
        query: query,
        provider: LyricsProviderType.liriqo,
        attribution: attribution,
      );
    }

    final doc = const PlainLyricsParser().parse(
      plainText!,
      query: query,
      source: LyricsProviderType.liriqo,
      attribution: attribution,
    );
    return doc.lines.isEmpty ? null : doc;
  }

  static LyricsAttribution _attribution(Map<String, dynamic> track) {
    final upstream = (track['provider'] ?? track['upstreamProvider']);
    final name = upstream is String && upstream.trim().isNotEmpty
        ? 'LiriQo (${upstream.trim()})'
        : 'LiriQo';
    return LyricsAttribution(
      providerName: name,
      providerUrl: 'https://github.com/AlFarrizi-Studio/LiriQo',
    );
  }

  static List<TimedLine> _timedLines(List<dynamic> timed) {
    final result = <TimedLine>[];
    for (final raw in timed) {
      if (raw is! Map) continue;
      final start = _ms(raw['start']);
      if (start == null) continue;
      final lineText = raw['text'] is String ? raw['text'] as String : '';
      final words = <TimedWord>[];
      final rawWords = raw['words'];
      if (rawWords is List) {
        var cursor = 0;
        for (final w in rawWords) {
          if (w is! Map) continue;
          final t = _ms(w['start']);
          final text = w['text'];
          if (t == null || text is! String || text.isEmpty) continue;
          // 語に空白が含まれない形でも、行の本文で語の後ろが空白なら区切りを付ける
          var wordText = text;
          final at = lineText.indexOf(text.trim(), cursor);
          if (at >= 0) {
            cursor = at + text.trim().length;
            if (!text.endsWith(' ') &&
                cursor < lineText.length &&
                lineText[cursor].trim().isEmpty) {
              wordText = '$text ';
            }
          }
          words.add(
            TimedWord(text: wordText, startMs: t, endMs: _ms(w['end'])),
          );
        }
      }
      final text = lineText.isNotEmpty
          ? lineText
          : words.map((w) => w.text).join();
      if (text.trim().isEmpty) continue;
      final lastWordEnd = words.isNotEmpty ? words.last.endMs : null;
      result.add(
        TimedLine(
          startMs: start,
          endMs: lastWordEnd ?? _ms(raw['end']),
          text: text,
          words: words,
        ),
      );
    }
    return result;
  }

  static int? _ms(dynamic v) {
    if (v is num && v.isFinite) return v.round();
    return null;
  }
}
