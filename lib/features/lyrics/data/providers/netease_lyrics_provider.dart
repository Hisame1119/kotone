import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_provider.dart';
import '../parsers/lrc_parser.dart';
import '../parsers/lyrics_parser_dispatcher.dart';
import 'netease_search_client.dart';

/// NetEase Cloud Music (`https://music.163.com`) 歌詞プロバイダ。
///
/// `ytm-rs` と同じく `/api/cloudsearch/pc` + `/api/song/lyric/v1` を用い、
/// 単語同期（`yrc`）・行同期（`lrc`）・対訳（`tlyric` / `ytlrc`）・
/// ローマ字（`romalrc` / `yromalrc`）を抽出する。
class NeteaseLyricsProvider implements LyricsProvider {
  NeteaseLyricsProvider({
    required this.dio,
    this.parserDispatcher = const LyricsParserDispatcher(),
    String? baseUrl,
    NeteaseSearchClient? searchClient,
  }) : baseUrl =
           baseUrl ??
           (kIsWeb ? '/api/lyrics-proxy/netease' : 'https://music.163.com'),
       searchClient =
           searchClient ?? NeteaseSearchClient(dio: dio, baseUrl: baseUrl);

  final Dio dio;
  final LyricsParserDispatcher parserDispatcher;
  final String baseUrl;

  /// 曲検索（AMLL と共有して二重検索を避ける）。
  final NeteaseSearchClient searchClient;

  static const LyricsAttribution _attribution = LyricsAttribution(
    providerName: 'NetEase Cloud Music',
    providerUrl: 'https://music.163.com/',
  );

  static final RegExp _yrcLinePattern = RegExp(r'^\[(\d+),(\d+)\](.*)$');
  static final RegExp _yrcWordPattern = RegExp(r'\((\d+),(\d+),(-?\d+)\)');

  @override
  LyricsProviderType get type => LyricsProviderType.netease;

  @override
  String get displayName => 'NetEase Cloud Music';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    final title = query.title.trim();
    if (title.isEmpty || query.artist.trim().isEmpty) {
      return null;
    }

    try {
      final durationMs = (query.durationSeconds ?? 0) * 1000;
      final candidateIds = await searchClient.searchCandidateIds(
        query,
        cancelToken: cancelToken,
      );
      if (candidateIds.isEmpty) {
        return null;
      }

      final primaryPayload = await _fetchLyricPayload(
        candidateIds.first,
        cancelToken: cancelToken,
      );
      if (primaryPayload == null) {
        return null;
      }

      var primaryDoc = _parseNeteasePayload(
        primaryPayload,
        query: query,
        songMs: durationMs,
      );

      // シングル盤は行同期のみでもアルバム盤が yrc（単語同期）を持つことがあるため最大 2 候補追加確認
      if ((primaryDoc == null ||
              primaryDoc.syncLevel != LyricsSyncLevel.syllable) &&
          candidateIds.length > 1) {
        final extraIds = candidateIds.skip(1).take(2);
        for (final id in extraIds) {
          if (cancelToken?.isCancelled == true) break;
          try {
            final extraPayload = await _fetchLyricPayload(
              id,
              cancelToken: cancelToken,
            );
            if (extraPayload == null) continue;
            final extraDoc = _parseNeteasePayload(
              extraPayload,
              query: query,
              songMs: durationMs,
            );
            if (extraDoc != null &&
                (primaryDoc == null ||
                    extraDoc.syncLevel.priority >
                        primaryDoc.syncLevel.priority)) {
              primaryDoc = extraDoc;
              if (primaryDoc.syncLevel == LyricsSyncLevel.syllable) {
                break;
              }
            }
          } on DioException catch (e) {
            if (CancelToken.isCancel(e)) {
              rethrow;
            }
          } catch (_) {
            // 追加候補のパース失敗で primaryDoc を失わない
          }
        }
      }

      return primaryDoc;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        rethrow;
      }
      return null;
    } on FormatException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchLyricPayload(
    int songId, {
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await dio.get<dynamic>(
        '$baseUrl/api/song/lyric/v1',
        queryParameters: {'id': songId, 'lv': -1, 'tv': -1, 'rv': -1, 'yv': -1},
        cancelToken: cancelToken,
        options: NeteaseSearchClient.requestOptions(),
      );
      return NeteaseSearchClient.asJsonMap(resp.data);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        rethrow;
      }
      return null;
    }
  }

  LyricsDocument? _parseNeteasePayload(
    Map<String, dynamic> payload, {
    required LyricsQuery query,
    required int songMs,
  }) {
    String lyricOf(String key) {
      final section = payload[key];
      if (section is Map && section['lyric'] is String) {
        return section['lyric'] as String;
      }
      return '';
    }

    final yrcRaw = lyricOf('yrc');
    final lrcRaw = _stripJsonCreditLines(lyricOf('lrc'));
    final ytlrcLines = _parseExtraLrc(lyricOf('ytlrc'), query);
    final yromalrcLines = _parseExtraLrc(lyricOf('yromalrc'), query);
    final tlyricLines = _parseExtraLrc(lyricOf('tlyric'), query);
    final romalrcLines = _parseExtraLrc(lyricOf('romalrc'), query);

    final yrcLines = _parseYrcLines(yrcRaw, songMs: songMs);
    if (yrcLines.isNotEmpty) {
      final enriched = _attachExtras(
        yrcLines,
        translations: ytlrcLines.isNotEmpty ? ytlrcLines : tlyricLines,
        romanizations: yromalrcLines.isNotEmpty ? yromalrcLines : romalrcLines,
        toleranceMs: ytlrcLines.isNotEmpty ? 80 : 1000,
      );
      return LyricsDocument(
        videoId: query.videoId,
        title: query.title,
        artist: query.artist,
        album: query.album,
        syncLevel: LyricsSyncLevel.syllable,
        lines: enriched,
        source: LyricsProviderType.netease,
        attribution: _attribution,
      );
    }

    if (lrcRaw.trim().isEmpty) {
      return null;
    }

    final parsed = parserDispatcher.parse(
      rawLyrics: lrcRaw,
      query: query,
      source: LyricsProviderType.netease,
      attribution: _attribution,
    );
    final cleaned = [
      for (final line in parsed.lines)
        if (!_isNoticeLine(line.text)) line,
    ];
    if (cleaned.isEmpty) {
      return null;
    }

    final reindexed = [
      for (var i = 0; i < cleaned.length; i++) cleaned[i].copyWith(index: i),
    ];
    final enriched = _attachExtras(
      reindexed,
      translations: tlyricLines,
      romanizations: romalrcLines,
      toleranceMs: 80,
    );
    return parsed.copyWith(lines: enriched);
  }

  List<LyricsLine> _parseYrcLines(String rawYrc, {required int songMs}) {
    if (rawYrc.trim().isEmpty) {
      return const [];
    }

    final normalized = rawYrc.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final parsed = <LyricsLine>[];

    for (final rawLine in normalized.split('\n')) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty || trimmed.startsWith('{')) {
        continue;
      }
      final lineMatch = _yrcLinePattern.firstMatch(trimmed);
      if (lineMatch == null) continue;
      final lineStartMs = int.tryParse(lineMatch.group(1)!);
      final lineDurMs = int.tryParse(lineMatch.group(2)!);
      final body = lineMatch.group(3) ?? '';
      if (lineStartMs == null || lineDurMs == null || body.isEmpty) {
        continue;
      }

      final wordMatches = _yrcWordPattern.allMatches(body).toList();
      if (wordMatches.isEmpty) continue;

      final spans = <LyricsSpan>[];
      for (var i = 0; i < wordMatches.length; i++) {
        final m = wordMatches[i];
        final wStart = int.tryParse(m.group(1)!);
        final wDur = int.tryParse(m.group(2)!);
        if (wStart == null || wDur == null) continue;
        final textEnd = (i + 1 < wordMatches.length)
            ? wordMatches[i + 1].start
            : body.length;
        final rawText = body.substring(m.end, textEnd);
        if (rawText.trim().isEmpty) continue;
        final trimmedLeft = rawText.trimLeft();
        final hasTrailingSpace = trimmedLeft != trimmedLeft.trimRight();
        final clean = trimmedLeft.trimRight();
        if (clean.isEmpty) continue;
        spans.add(
          LyricsSpan(
            text: clean,
            startMs: wStart,
            endMs: wStart + (wDur > 0 ? wDur : 200),
            hasTrailingSpace: hasTrailingSpace,
          ),
        );
      }

      final fullText = spans.map((s) => s.displayText).join().trim();
      if (fullText.isEmpty || _isNoticeLine(fullText)) {
        continue;
      }

      final computedEnd = lineDurMs > 0
          ? lineStartMs + lineDurMs
          : (spans.isNotEmpty ? spans.last.endMs : lineStartMs + 4000);
      parsed.add(
        LyricsLine(
          index: parsed.length,
          startMs: lineStartMs,
          endMs: computedEnd,
          spans: spans,
          text: fullText,
        ),
      );
    }

    if (parsed.isEmpty) {
      return const [];
    }

    parsed.sort((a, b) => a.startMs.compareTo(b.startMs));
    return [
      for (var i = 0; i < parsed.length; i++)
        parsed[i].copyWith(
          index: i,
          endMs: parsed[i].endMs > parsed[i].startMs
              ? parsed[i].endMs
              : (i + 1 < parsed.length
                    ? parsed[i + 1].startMs
                    : (songMs > parsed[i].startMs
                          ? songMs
                          : parsed[i].startMs + 4000)),
        ),
    ];
  }

  List<LyricsLine> _parseExtraLrc(String raw, LyricsQuery query) {
    final cleaned = _stripJsonCreditLines(raw).trim();
    if (cleaned.isEmpty) return const [];
    final doc = const LrcParser().parse(
      cleaned,
      query: query,
      source: LyricsProviderType.netease,
    );
    return [
      for (final line in doc.lines)
        if (line.text.trim().isNotEmpty && !_isNoticeLine(line.text)) line,
    ];
  }

  List<LyricsLine> _attachExtras(
    List<LyricsLine> lines, {
    required List<LyricsLine> translations,
    required List<LyricsLine> romanizations,
    required int toleranceMs,
  }) {
    if (translations.isEmpty && romanizations.isEmpty) {
      return lines;
    }
    final result = List<LyricsLine>.from(lines);

    void attach(List<LyricsLine> extras, {required bool isRoman}) {
      final bestDeltaForLine = <int, int>{};
      for (final extra in extras) {
        final extraText = extra.text.trim();
        if (extraText.isEmpty) continue;
        var bestIdx = -1;
        var bestDelta = toleranceMs;
        for (var i = 0; i < result.length; i++) {
          final delta = (result[i].startMs - extra.startMs).abs();
          if (delta <= bestDelta) {
            bestDelta = delta;
            bestIdx = i;
          }
        }
        if (bestIdx < 0) continue;
        final prevDelta = bestDeltaForLine[bestIdx];
        if (prevDelta != null && prevDelta <= bestDelta) {
          continue;
        }
        final current = result[bestIdx];
        if (current.text.trim() == extraText) continue;
        bestDeltaForLine[bestIdx] = bestDelta;
        if (isRoman) {
          result[bestIdx] = current.copyWith(transliteration: extraText);
        } else {
          final nextMap = Map<String, String>.from(current.translationsByLang);
          nextMap['zh-hans'] = extraText;
          result[bestIdx] = current.copyWith(
            translationsByLang: Map<String, String>.unmodifiable(nextMap),
          );
        }
      }
    }

    attach(translations, isRoman: false);
    attach(romanizations, isRoman: true);
    return result;
  }

  String _stripJsonCreditLines(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return normalized
        .split('\n')
        .where((line) => !line.trimLeft().startsWith('{'))
        .join('\n');
  }

  bool _isNoticeLine(String text) {
    final trimmed = text.trim();
    return trimmed.contains('纯音乐，请欣赏') ||
        trimmed.startsWith('版权') ||
        trimmed.contains('作词 :') ||
        trimmed.contains('作曲 :');
  }
}
