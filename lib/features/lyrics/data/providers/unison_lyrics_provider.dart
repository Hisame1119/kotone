import 'package:dio/dio.dart';

import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_provider.dart';
import '../parsers/lyrics_parser_dispatcher.dart';

/// Priority 1: Unison API (`https://unison.betterlyrics.org/lyrics?v=<videoId>`)
class UnisonLyricsProvider implements LyricsProvider {
  UnisonLyricsProvider({
    required this.dio,
    this.parserDispatcher = const LyricsParserDispatcher(),
    this.baseUrl = 'https://unison.betterlyrics.org',
    this.keyIdResolver,
  });

  final Dio dio;
  final LyricsParserDispatcher parserDispatcher;
  final String baseUrl;
  final Future<String?> Function()? keyIdResolver;

  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    final videoId = query.videoId.trim();
    if (videoId.isEmpty) {
      return null;
    }

    try {
      String? keyId;
      if (keyIdResolver != null) {
        try {
          keyId = await keyIdResolver!();
        } catch (_) {
          keyId = null;
        }
      }

      final response = await dio.get<dynamic>(
        '$baseUrl/lyrics',
        queryParameters: {'v': videoId},
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: const Duration(seconds: 7),
          receiveTimeout: const Duration(seconds: 7),
          responseType: ResponseType.json,
          headers: {if (keyId != null && keyId.isNotEmpty) 'X-Key-ID': keyId},
        ),
      );

      final body = response.data;
      if (body is! Map<String, dynamic>) {
        return null;
      }
      if (body['success'] != true) {
        return null;
      }

      final data = body['data'];
      if (data is! Map) {
        return null;
      }

      return _parseSubmissionData(
        Map<String, dynamic>.from(data),
        query: query,
        videoId: videoId,
      );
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

  /// Fetches all visible submissions for [query] in Unison server rank order.
  ///
  /// Preserves the API array order without client-side re-sorting. Server-side
  /// hidden items (`hidden == true`), malformed entries, missing/non-positive
  /// IDs, duplicate IDs (keeping the higher-ranked first occurrence), and
  /// unparseable lyrics are skipped safely.
  Future<List<LyricsDocument>> fetchVariants(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    final videoId = query.videoId.trim();
    if (videoId.isEmpty) {
      return const [];
    }

    try {
      String? keyId;
      if (keyIdResolver != null) {
        try {
          keyId = await keyIdResolver!();
        } catch (_) {
          keyId = null;
        }
      }

      final response = await dio.get<dynamic>(
        '$baseUrl/lyrics/variants/${Uri.encodeComponent(videoId)}',
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: const Duration(seconds: 7),
          receiveTimeout: const Duration(seconds: 7),
          responseType: ResponseType.json,
          headers: {if (keyId != null && keyId.isNotEmpty) 'X-Key-ID': keyId},
          validateStatus: (status) => status != null && status < 500,
        ),
      );

      if (response.statusCode != 200) {
        return const [];
      }
      final body = response.data;
      if (body is! Map || body['success'] != true) {
        return const [];
      }
      final rawList = body['data'];
      if (rawList is! List || rawList.isEmpty) {
        return const [];
      }

      final results = <LyricsDocument>[];
      final seenIds = <int>{};
      for (final item in rawList) {
        if (item is! Map) continue;
        final data = Map<String, dynamic>.from(item);
        if (data['hidden'] == true) continue;

        final rawId = data['id'];
        final lyricsId = rawId is num ? rawId.toInt() : null;
        if (lyricsId == null || lyricsId <= 0) continue;
        if (!seenIds.add(lyricsId)) continue;

        final doc = _parseSubmissionData(
          data,
          query: query,
          videoId: videoId,
          overrideLyricsId: lyricsId,
        );
        if (doc != null) {
          results.add(doc);
        }
      }
      return List.unmodifiable(results);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        rethrow;
      }
      return const [];
    } on FormatException {
      return const [];
    } catch (_) {
      return const [];
    }
  }

  LyricsDocument? _parseSubmissionData(
    Map<String, dynamic> data, {
    required LyricsQuery query,
    required String videoId,
    int? overrideLyricsId,
  }) {
    final rawLyrics = data['lyrics'] as String?;
    if (rawLyrics == null || rawLyrics.trim().isEmpty) {
      return null;
    }

    final format = data['format'] as String?;
    final syncType = data['syncType'] as String?;
    final confidence = data['confidence'] as String?;
    final rawLang = normalizeLyricsLangCode(data['language'] as String?);
    final songTitle = (data['song'] as String?)?.trim();
    final artistName = (data['artist'] as String?)?.trim();
    final albumName = (data['album'] as String?)?.trim();
    final lyricsId = overrideLyricsId ?? (data['id'] as num?)?.toInt();
    final score = (data['score'] as num?)?.toInt();
    final voteCount = (data['voteCount'] as num?)?.toInt();
    final rawUserVote = (data['userVote'] as num?)?.toInt();
    final userVote = (rawUserVote == 1 || rawUserVote == -1)
        ? rawUserVote
        : null;

    String? submitterName;
    String? submitterKeyId;
    final submitter = data['submitter'];
    if (submitter is Map) {
      submitterName = (submitter['displayName'] as String?)?.trim();
      submitterKeyId = (submitter['keyId'] as String?)?.trim();
    }

    final normalizedQuery = LyricsQuery(
      videoId: videoId,
      title: (songTitle != null && songTitle.isNotEmpty)
          ? songTitle
          : query.title,
      artist: (artistName != null && artistName.isNotEmpty)
          ? artistName
          : query.artist,
      album: (albumName != null && albumName.isNotEmpty)
          ? albumName
          : query.album,
      durationSeconds: query.durationSeconds,
    );

    final attribution = LyricsAttribution(
      providerName: 'Unison',
      providerUrl: 'https://unison.betterlyrics.org/',
      songPageUrl: LyricsAttribution.unisonSongUrl(videoId),
      submitterDisplayName: submitterName,
      submitterKeyId: submitterKeyId,
      unisonLyricsId: lyricsId,
      unisonScore: score,
      unisonVoteCount: voteCount,
      unisonUserVote: userVote,
    );

    final doc = parserDispatcher.parse(
      rawLyrics: rawLyrics,
      query: normalizedQuery,
      source: LyricsProviderType.unison,
      formatHint: format,
      syncTypeHint: syncType,
      attribution: attribution,
      confidence: confidence,
    );

    if (doc.lines.isEmpty || doc.syncLevel == LyricsSyncLevel.none) {
      return null;
    }
    if (rawLang.isNotEmpty && doc.sourceLanguage == null) {
      return doc.copyWith(sourceLanguage: rawLang);
    }
    return doc;
  }
}
