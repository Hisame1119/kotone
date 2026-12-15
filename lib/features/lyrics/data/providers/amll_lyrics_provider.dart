import 'package:dio/dio.dart';

import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_provider.dart';
import '../parsers/lyrics_parser_dispatcher.dart';
import '../parsers/lys_parser.dart';
import '../parsers/timed_words.dart';
import 'netease_search_client.dart';
import 'provider_rest_gate.dart';

/// AMLL TTML Database（`github.com/amll-dev/amll-ttml-db`、CC0 1.0）の歌詞プロバイダ。
///
/// 有志が手で付けた単語同期。NetEase の曲 ID で引くため、曲の特定は
/// [NeteaseSearchClient]（NetEase の歌詞取得と共有）を使う。
/// `ncm-lyrics/<ID>.lys` を取り、無ければ `.ttml` を取る。
///
/// 取得先は raw.githubusercontent.com と jsDelivr の 2 つ。404（未収録）なら
/// もう一方は試さない。一時障害はミラーごとに休止し、もう一方で同じファイルを試す。
class AmllLyricsProvider implements LyricsProvider {
  AmllLyricsProvider({
    required this.dio,
    required this.searchClient,
    ProviderRestGate? restGate,
    this.parserDispatcher = const LyricsParserDispatcher(),
    this.mirrors = defaultMirrors,
  }) : restGate = restGate ?? ProviderRestGate();

  final Dio dio;
  final NeteaseSearchClient searchClient;
  final ProviderRestGate restGate;
  final LyricsParserDispatcher parserDispatcher;
  final List<String> mirrors;

  static const List<String> defaultMirrors = [
    'https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main',
    'https://cdn.jsdelivr.net/gh/amll-dev/amll-ttml-db@main',
  ];

  static const LyricsAttribution attribution = LyricsAttribution(
    providerName: 'AMLL TTML Database',
    providerUrl: 'https://github.com/amll-dev/amll-ttml-db',
  );

  @override
  LyricsProviderType get type => LyricsProviderType.amll;

  @override
  String get displayName => type.displayName;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    if (query.title.trim().isEmpty || query.artist.trim().isEmpty) {
      return null;
    }
    if (mirrors.every((m) => restGate.isResting(_mirrorKey(m)))) {
      throw const LyricsProviderTemporarilyUnavailable(
        LyricsProviderType.amll,
        'resting',
      );
    }

    final List<int> ids;
    try {
      ids = await searchClient.searchCandidateIds(
        query,
        cancelToken: cancelToken,
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      throw LyricsProviderTemporarilyUnavailable(
        LyricsProviderType.amll,
        'netease search: ${e.type.name}',
      );
    } on FormatException {
      throw const LyricsProviderTemporarilyUnavailable(
        LyricsProviderType.amll,
        'netease search: bad response',
      );
    }
    if (ids.isEmpty) return null;
    final id = ids.first;

    final lys = await _fetchFile('ncm-lyrics/$id.lys', cancelToken);
    if (lys != null) {
      final doc = buildTimedDocument(
        const LysParser().parse(lys),
        query: query,
        provider: LyricsProviderType.amll,
        attribution: attribution,
      );
      if (doc != null) return doc;
    }

    final ttml = await _fetchFile('ncm-lyrics/$id.ttml', cancelToken);
    if (ttml != null && ttml.trim().isNotEmpty) {
      try {
        final doc = parserDispatcher.parse(
          rawLyrics: ttml,
          query: query,
          source: LyricsProviderType.amll,
          formatHint: 'ttml',
          attribution: attribution,
        );
        if (doc.lines.isNotEmpty && doc.syncLevel != LyricsSyncLevel.none) {
          return doc;
        }
      } catch (_) {
        // 壊れた TTML は「無かった」扱い（ファイル単位の不具合で休止はしない）
      }
    }
    return null;
  }

  /// ファイル本文。未収録（404）は null。全ミラーが一時障害・休止中なら例外。
  Future<String?> _fetchFile(String path, CancelToken? cancelToken) async {
    for (final mirror in mirrors) {
      final key = _mirrorKey(mirror);
      if (restGate.isResting(key)) continue;
      try {
        final resp = await dio.get<String>(
          '$mirror/$path',
          cancelToken: cancelToken,
          options: Options(
            sendTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 8),
            responseType: ResponseType.plain,
          ),
        );
        return resp.data ?? '';
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) rethrow;
        if (isNotFoundResponse(e)) return null;
        if (!restGate.restForStatus(
          key,
          e.response?.statusCode,
          headers: e.response?.headers,
        )) {
          restGate.restUnavailable(key);
        }
      }
    }
    throw const LyricsProviderTemporarilyUnavailable(
      LyricsProviderType.amll,
      'all mirrors unavailable',
    );
  }

  static String _mirrorKey(String mirror) => 'amll:$mirror';
}
