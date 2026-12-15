import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_provider.dart';
import '../parsers/lrc_parser.dart';
import '../parsers/lyrics_parser_dispatcher.dart';

/// LRCHub API (`https://lrchub.coreone.work/api/lyrics`) 歌詞プロバイダ。
///
/// 文字・単語単位の拡張 LRC（`dynamic_lrc` / `dynamic_lyrics`）、行同期 LRC
/// （`synced_lyrics`）、通常歌詞（`lyrics`）、および登録済み対訳（`translations`）に対応する。
class LrchubLyricsProvider implements LyricsProvider {
  LrchubLyricsProvider({
    required this.dio,
    this.parserDispatcher = const LyricsParserDispatcher(),
    String? baseUrl,
  }) : baseUrl =
           baseUrl ??
           (kIsWeb
               ? '/api/lyrics-proxy/lrchub'
               : 'https://lrchub.coreone.work');

  final Dio dio;
  final LyricsParserDispatcher parserDispatcher;
  final String baseUrl;

  static const LyricsAttribution _attribution = LyricsAttribution(
    providerName: 'LRCHub',
    providerUrl: 'https://lrchub.coreone.work/',
  );

  @override
  LyricsProviderType get type => LyricsProviderType.lrchub;

  @override
  String get displayName => 'LRCHub';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    final title = query.title.trim();
    final artist = query.artist.trim();
    if (title.isEmpty || artist.isEmpty) {
      return null;
    }

    try {
      final params = <String, dynamic>{'track': title, 'artist': artist};
      final videoId = query.videoId.trim();
      if (videoId.isNotEmpty) {
        params['video_id'] = videoId;
      }

      final response = await dio.get<dynamic>(
        '$baseUrl/api/lyrics',
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          responseType: ResponseType.json,
        ),
      );

      dynamic body = response.data;
      if (body is String) {
        body = jsonDecode(body);
      }
      if (body is! Map) {
        return null;
      }
      final data = Map<String, dynamic>.from(body);

      final targetDuration = query.durationSeconds;
      final rawDuration = _parseDurationSeconds(data['duration']);
      if (targetDuration != null &&
          targetDuration > 0 &&
          rawDuration != null &&
          rawDuration > 0 &&
          (rawDuration - targetDuration).abs() > 30) {
        return null;
      }

      final rawLyrics = _pickBestLyricsText(data);
      if (rawLyrics == null) {
        return null;
      }

      final resolvedTitle = _nonEmpty(data['title'] ?? data['track']) ?? title;
      final resolvedArtist =
          _nonEmpty(data['artist_name'] ?? data['artist']) ?? artist;
      final resolvedAlbum = _nonEmpty(data['album']) ?? query.album;
      final normalizedQuery = LyricsQuery(
        videoId: query.videoId,
        title: resolvedTitle,
        artist: resolvedArtist,
        album: resolvedAlbum,
        durationSeconds: query.durationSeconds,
      );

      final recordId = _nonEmpty(data['record_id']) ?? _nonEmpty(data['id']);
      final songPageUrl = recordId != null
          ? Uri.https('lrchub.coreone.work', '/lyrics', {
              'record_id': recordId,
            }).toString()
          : _attribution.providerUrl;
      final attribution = LyricsAttribution(
        providerName: _attribution.providerName,
        providerUrl: _attribution.providerUrl,
        songPageUrl: songPageUrl,
      );

      var doc = parserDispatcher.parse(
        rawLyrics: rawLyrics,
        query: normalizedQuery,
        source: LyricsProviderType.lrchub,
        attribution: attribution,
      );

      if (doc.lines.isEmpty && doc.syncLevel == LyricsSyncLevel.none) {
        return null;
      }

      final offsetMs = _parseIntSafe(data['offset_ms']);
      if (offsetMs != null && offsetMs != 0 && doc.defaultOffsetMs == 0) {
        doc = doc.copyWith(defaultOffsetMs: offsetMs);
      }

      final rawTranslations = data['translations'];
      if (rawTranslations is Map && rawTranslations.isNotEmpty) {
        doc = _attachTranslations(doc, rawTranslations, normalizedQuery);
      }

      return doc;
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

  String? _pickBestLyricsText(Map<String, dynamic> data) {
    for (final key in const [
      'dynamic_lrc',
      'dynamic_lyrics',
      'synced_lyrics',
      'lyrics',
    ]) {
      final candidate = _nonEmpty(data[key]);
      if (candidate != null) {
        return candidate;
      }
    }
    return null;
  }

  LyricsDocument _attachTranslations(
    LyricsDocument doc,
    Map<dynamic, dynamic> rawTranslations,
    LyricsQuery query,
  ) {
    if (doc.lines.isEmpty) {
      return doc;
    }

    final mergedMaps = <Map<String, String>>[
      for (final line in doc.lines)
        Map<String, String>.from(line.translationsByLang),
    ];
    var changed = false;

    for (final entry in rawTranslations.entries) {
      final rawKey = entry.key?.toString() ?? '';
      final rawVal = entry.value;
      if (rawVal is! Map) continue;
      final tMap = Map<String, dynamic>.from(rawVal);
      final langCode = normalizeLyricsLangCode(
        _nonEmpty(tMap['language']) ?? rawKey,
      );
      if (langCode.isEmpty) continue;

      final aligned = tMap['aligned_lines'];
      if (aligned is List && aligned.isNotEmpty) {
        var appliedAligned = false;
        var searchCursor = 0;
        for (var i = 0; i < aligned.length; i++) {
          final item = aligned[i];
          if (item is! Map) continue;
          final translated = _nonEmpty(item['translation']);
          if (translated == null) continue;
          final expectedSource = _normalizeLineText(_nonEmpty(item['source']));
          final rawId = _parseIntSafe(item['id']);
          final fallbackIdx =
              (rawId != null && rawId >= 0 && rawId < doc.lines.length)
              ? rawId
              : (i < doc.lines.length ? i : -1);

          int targetIdx = -1;
          if (expectedSource.isNotEmpty) {
            for (var j = searchCursor; j < doc.lines.length; j++) {
              if (_normalizeLineText(doc.lines[j].text) == expectedSource) {
                targetIdx = j;
                break;
              }
            }
            if (targetIdx < 0 &&
                fallbackIdx >= 0 &&
                _normalizeLineText(doc.lines[fallbackIdx].text) ==
                    expectedSource) {
              targetIdx = fallbackIdx;
            }
          } else if (fallbackIdx >= 0 && aligned.length == doc.lines.length) {
            targetIdx = fallbackIdx;
          }

          if (targetIdx < 0) continue;
          if (targetIdx >= searchCursor) {
            searchCursor = targetIdx + 1;
          }
          final sourceLine = doc.lines[targetIdx].text.trim();
          if (sourceLine.isEmpty ||
              translated.toLowerCase() == sourceLine.toLowerCase()) {
            continue;
          }
          mergedMaps[targetIdx][langCode] = translated;
          appliedAligned = true;
          changed = true;
        }
        if (appliedAligned) {
          continue;
        }
      }

      final lrcText = _nonEmpty(tMap['lyrics']);
      if (lrcText == null) continue;

      final parsedLrc = const LrcParser().parse(
        lrcText,
        query: query,
        source: LyricsProviderType.lrchub,
      );
      if (parsedLrc.lines.isNotEmpty) {
        for (final tLine in parsedLrc.lines) {
          final translated = tLine.text.trim();
          if (translated.isEmpty) continue;
          final targetIdx = _findNearestLineIndex(doc.lines, tLine.startMs);
          if (targetIdx < 0) continue;
          final orig = doc.lines[targetIdx].text.trim();
          if (orig.isEmpty || translated.toLowerCase() == orig.toLowerCase()) {
            continue;
          }
          mergedMaps[targetIdx].putIfAbsent(langCode, () => translated);
          changed = true;
        }
      } else {
        final plainLines = lrcText
            .replaceAll('\r\n', '\n')
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList(growable: false);
        if (plainLines.length == doc.lines.length) {
          for (var i = 0; i < plainLines.length; i++) {
            final translated = plainLines[i];
            final orig = doc.lines[i].text.trim();
            if (orig.isEmpty ||
                translated.toLowerCase() == orig.toLowerCase()) {
              continue;
            }
            mergedMaps[i].putIfAbsent(langCode, () => translated);
            changed = true;
          }
        }
      }
    }

    if (!changed) {
      return doc;
    }

    return doc.copyWith(
      lines: [
        for (var i = 0; i < doc.lines.length; i++)
          doc.lines[i].copyWith(
            translationsByLang: Map<String, String>.unmodifiable(mergedMaps[i]),
          ),
      ],
    );
  }

  int _findNearestLineIndex(List<LyricsLine> lines, int startMs) {
    var bestIdx = -1;
    var bestDelta = 120;
    for (var i = 0; i < lines.length; i++) {
      final delta = (lines[i].startMs - startMs).abs();
      if (delta <= bestDelta) {
        bestDelta = delta;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  int? _parseDurationSeconds(dynamic raw) {
    if (raw is num && raw > 0) {
      return raw > 10000 ? (raw / 1000).round() : raw.round();
    }
    if (raw is String) {
      final parsed = num.tryParse(raw.trim());
      if (parsed != null && parsed > 0) {
        return parsed > 10000 ? (parsed / 1000).round() : parsed.round();
      }
    }
    return null;
  }

  int? _parseIntSafe(dynamic raw) {
    if (raw is num) return raw.round();
    if (raw is String) return num.tryParse(raw.trim())?.round();
    return null;
  }

  String _normalizeLineText(String? raw) {
    if (raw == null) return '';
    return raw.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  }

  String? _nonEmpty(dynamic raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
