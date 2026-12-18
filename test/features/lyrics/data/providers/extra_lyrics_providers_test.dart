import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/lyrics_cache_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/parsers/lys_parser.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/parsers/timed_words.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/amll_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/buaaa_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/liriqo_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/netease_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/netease_search_client.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/provider_rest_gate.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/track_match.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

String _fixture(String name) =>
    File('test/fixtures/lyrics/$name').readAsStringSync();

/// URL ごとに応答を返すスタブ。送ったリクエストを記録する。
class _Router implements HttpClientAdapter {
  _Router(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object payload, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(payload),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ResponseBody _text(
  String body, {
  int status = 200,
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
    ...?headers,
  },
);

Dio _dio(_Router router) => Dio()..httpClientAdapter = router;

/// 応答を [gate] まで遅らせる。キャンセルされたら即座に抜ける（Dio の実アダプタと同じ）。
class _DelayedAdapter implements HttpClientAdapter {
  _DelayedAdapter(this.inner, this.gate);

  final _Router inner;
  final Future<void> gate;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await gate;
    return inner.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

/// 時計を進められる休止管理。
class _Clock {
  DateTime now = DateTime.utc(2026, 12, 15, 12);
  DateTime call() => now;
}

const _lemon = LyricsQuery(
  videoId: 'lemonVideo1',
  title: 'Lemon',
  artist: '米津玄師',
  durationSeconds: 256,
);

const _neteaseSearchHit = {
  'result': {
    'songs': [
      {
        'id': 536622304,
        'name': 'Lemon',
        'dt': 256000,
        'ar': [
          {'name': '米津玄師'},
        ],
      },
    ],
  },
};

LyricsDocument _doc(
  LyricsProviderType type,
  LyricsSyncLevel level, {
  String videoId = 'v1',
}) {
  return LyricsDocument(
    videoId: videoId,
    title: 't',
    artist: 'a',
    syncLevel: level,
    source: type,
    lines: level == LyricsSyncLevel.none
        ? const []
        : const [
            LyricsLine(index: 0, startMs: 0, endMs: 1000, spans: [], text: 'x'),
          ],
  );
}

class _FakeProvider implements LyricsProvider {
  _FakeProvider(this.type, this.behavior);

  @override
  final LyricsProviderType type;

  /// 呼ばれたときの振る舞い。
  Future<LyricsDocument?> Function(CancelToken? token) behavior;
  int calls = 0;

  @override
  String get displayName => type.displayName;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) {
    calls++;
    return behavior(cancelToken);
  }
}

void main() {
  tearDown(() => debugLyricsProvidersWebOverride = null);

  group('LYS（AMLL）の変換', () {
    test('実物の .lys を単語同期の行にする（行の終わり＝最後の語の開始＋長さ）', () {
      final lines = const LysParser().parse(_fixture('amll_536622304.lys'));
      expect(lines, hasLength(4));
      expect(lines.first.startMs, 1372);
      expect(lines.first.words, hasLength(4));
      expect(lines.first.endMs, 2137 + 387);
      expect(lines.last.endMs, 242223 + 2290);
    });

    test('(0,0) は直前の語の後ろの空白になり、行頭の (0,0) は捨てる', () {
      final lines = const LysParser().parse(
        '[ti:meta]\n[0] (0,0)Hello(100,200) (0,0)world(300,200)\n',
      );
      expect(lines, hasLength(1));
      final doc = buildDocFrom(lines);
      expect(doc.lines.single.text, 'Hello world');
      expect(doc.lines.single.spans.first.hasTrailingSpace, isTrue);
      expect(doc.lines.single.spans, hasLength(2));
    });
  });

  group('BuaaaBot（KPoe 互換 JSON）', () {
    test('実物の応答を単語同期の行にし、ハモリは混ぜない', () {
      final json =
          jsonDecode(_fixture('buaaa_id.json')) as Map<String, dynamic>;
      final rows = parseBuaaaRows(json);
      expect(rows, hasLength(3));
      expect(rows.first.startMs, 23273);
      expect(rows.first.words.first.startMs, 23273);
      // 行の終わりは最後の語の開始＋長さ
      final w = rows.first.words.last;
      expect(rows.first.endMs, w.endMs);

      final withBg = parseBuaaaRows({
        'lyrics': [
          {
            'time': 1000,
            'duration': 2000,
            'text': 'main bg',
            'syllabus': [
              {'time': 1000, 'duration': 500, 'text': 'main '},
              {
                'time': 1200,
                'duration': 500,
                'text': 'bg',
                'isBackground': true,
              },
            ],
          },
        ],
      });
      expect(withBg.single.words, hasLength(1));
      expect(withBg.single.text, 'main ');
    });

    test('data.lyrics の形（説明ページの形）も読める', () {
      final rows = parseBuaaaRows({
        'status': 'success',
        'data': {
          'lyrics': [
            {'time': 0, 'duration': 2000, 'text': 'line', 'syllabus': []},
          ],
        },
      });
      expect(rows.single.text, 'line');
      expect(rows.single.words, isEmpty);
      expect(rows.single.endMs, 2000);
    });

    test('id で当たったものは照合せず採用（カバーで歌手名が違ってもよい）', () async {
      final router = _Router((o) => _text(_fixture('buaaa_id.json')));
      final provider = BuaaaLyricsProvider(dio: _dio(router));
      final doc = await provider.fetchLyrics(
        const LyricsQuery(
          videoId: 'DjNbcHCxVD4',
          title: '全然違う曲名',
          artist: 'カバー歌手',
          durationSeconds: 245,
        ),
      );
      expect(doc, isNotNull);
      expect(doc!.source, LyricsProviderType.buaaa);
      expect(doc.syncLevel, LyricsSyncLevel.syllable);
      expect(doc.attribution?.providerName, 'BuaaaBot');
      expect(doc.attribution?.providerUrl, 'https://buaaa.buachi.work/');
      expect(router.requests.single.uri.queryParameters, {'id': 'DjNbcHCxVD4'});
    });

    test('id 経路でも、空の応答・時刻の無い行・曲より長すぎる歌詞は採用しない', () async {
      Future<LyricsDocument?> run(Object body, int? duration) {
        final router = _Router((o) => _json(body));
        return BuaaaLyricsProvider(dio: _dio(router)).fetchLyrics(
          LyricsQuery(
            videoId: 'v',
            title: 't',
            artist: 'a',
            durationSeconds: duration,
          ),
        );
      }

      expect(await run({'lyrics': []}, 200), isNull);
      expect(
        await run({
          'lyrics': [
            {'text': 'no time', 'syllabus': []},
          ],
        }, 200),
        isNull,
      );
      // 歌詞の終わり 244.5 秒 > 曲 200 秒 + 3 秒
      final full = jsonDecode(_fixture('buaaa_id.json'));
      expect(await run(full, 200), isNull);
      expect(await run(full, 245), isNotNull);
    });

    test('id が 404 なら曲名で引き、照合して採用する（ローマ字の歌手名でも曲名・長さで採用）', () async {
      final router = _Router((o) {
        if (o.uri.queryParameters.containsKey('id')) {
          return _json({'status': 'error'}, status: 404);
        }
        return _text(_fixture('buaaa_title.json'));
      });
      final provider = BuaaaLyricsProvider(dio: _dio(router));
      final doc = await provider.fetchLyrics(
        const LyricsQuery(
          videoId: 'notRegistered',
          title: 'Lemon',
          artist: 'Kenshi Yonezu',
          durationSeconds: 256,
        ),
      );
      expect(doc, isNotNull);
      expect(router.requests, hasLength(2));
      expect(router.requests.last.uri.queryParameters['title'], 'Lemon');
      expect(router.requests.last.uri.queryParameters['duration'], '256');
    });

    test('曲名検索で別の曲・短すぎる歌詞は採用しない', () async {
      Future<LyricsDocument?> run(LyricsQuery q) {
        final router = _Router((o) {
          if (o.uri.queryParameters.containsKey('id')) {
            return _json({}, status: 404);
          }
          return _text(_fixture('buaaa_title.json'));
        });
        return BuaaaLyricsProvider(dio: _dio(router)).fetchLyrics(q);
      }

      // 曲名違い（Lemonade）
      expect(
        await run(
          const LyricsQuery(
            videoId: 'x',
            title: 'Lemonade',
            artist: '米津玄師',
            durationSeconds: 256,
          ),
        ),
        isNull,
      );
      // 歌詞（約 246.7 秒）が曲（400 秒）の 3/4 に届かない
      expect(
        await run(
          const LyricsQuery(
            videoId: 'x',
            title: 'Lemon',
            artist: '米津玄師',
            durationSeconds: 400,
          ),
        ),
        isNull,
      );
      // 同じ文字の種類で歌手名が違う
      expect(
        await run(
          const LyricsQuery(
            videoId: 'x',
            title: 'Lemon',
            artist: '別の歌手',
            durationSeconds: 256,
          ),
        ),
        isNull,
      );
    });

    test('照合の規則（付属物だけの違い・部分一致の拒否）', () {
      expect(titlesMatch('千本桜 (feat. 初音ミク)', '千本桜'), isTrue);
      expect(titlesMatch('Lemonade', 'Lemon'), isFalse);
      expect(titlesMatch('初', '初恋'), isFalse);
      expect(normalizeTrackText('ＬＥＭＯＮ　Ａ'), 'lemona');
    });
  });

  group('LiriQo', () {
    test('実物の応答（行同期）を採用し、取得元を帰属表示に残す', () {
      final json =
          jsonDecode(_fixture('liriqo_line.json')) as Map<String, dynamic>;
      final doc = LiriqoLyricsProvider.convertLiriqoResponse(
        json,
        const LyricsQuery(
          videoId: 'ZRtdQ81jPUQ',
          title: 'アイドル',
          artist: 'YOASOBI',
          durationSeconds: 211,
        ),
      );
      expect(doc, isNotNull);
      expect(doc!.syncLevel, LyricsSyncLevel.line);
      expect(doc.lines, hasLength(3));
      expect(doc.lines.first.startMs, 560);
      expect(doc.attribution?.providerName, 'LiriQo (lrclib)');
    });

    test('syllable > word > line の順で選び、語の間の空白を行の本文から補う', () {
      final doc = LiriqoLyricsProvider.convertLiriqoResponse({
        'tracks': [
          {
            'provider': 'lrclib',
            'syncLevel': 'line',
            'timed': [
              {'start': 0, 'end': 1000, 'text': 'line only'},
            ],
          },
          {
            'provider': 'apple',
            'syncLevel': 'word',
            'title': 'Song',
            'timed': [
              {
                'start': 1000,
                'end': 3000,
                'text': 'Hello world',
                'words': [
                  {'text': 'Hello', 'start': 1000, 'end': 1500},
                  {'text': 'world', 'start': 1600, 'end': 2900},
                ],
              },
            ],
          },
        ],
      }, const LyricsQuery(videoId: 'v', title: 'Song', artist: 'a'));
      expect(doc!.syncLevel, LyricsSyncLevel.syllable);
      expect(doc.lines.single.text, 'Hello world');
      expect(doc.lines.single.spans.first.hasTrailingSpace, isTrue);
      expect(doc.lines.single.endMs, 2900);
      expect(doc.attribution?.providerName, 'LiriQo (apple)');
    });

    test('plain しか無いときはプレーン歌詞、壊れた tracks は「無かった」', () {
      final plain = LiriqoLyricsProvider.convertLiriqoResponse({
        'tracks': [
          {'syncLevel': 'plain', 'plain': 'a\nb'},
        ],
      }, const LyricsQuery(videoId: 'v', title: 't', artist: 'a'));
      expect(plain!.syncLevel, LyricsSyncLevel.plain);
      expect(plain.source, LyricsProviderType.liriqo);

      for (final broken in <Map<String, dynamic>>[
        {},
        {'tracks': 'x'},
        {
          'tracks': [
            {'syncLevel': 'word', 'timed': []},
          ],
        },
        {
          'tracks': [1, null],
        },
      ]) {
        expect(
          LiriqoLyricsProvider.convertLiriqoResponse(
            broken,
            const LyricsQuery(videoId: 'v', title: 't', artist: 'a'),
          ),
          isNull,
        );
      }
    });

    test('曲名がかすりもしない・曲の 3/4 に届かない歌詞は捨てる', () {
      Map<String, dynamic> resp(String title, int endMs) => {
        'tracks': [
          {
            'syncLevel': 'line',
            'title': title,
            'timed': [
              {'start': 0, 'end': endMs, 'text': 'x'},
            ],
          },
        ],
      };
      const q = LyricsQuery(
        videoId: 'v',
        title: '群青',
        artist: 'YOASOBI',
        durationSeconds: 275,
      );
      expect(
        LiriqoLyricsProvider.convertLiriqoResponse(resp('別の曲', 260000), q),
        isNull,
      );
      expect(
        LiriqoLyricsProvider.convertLiriqoResponse(resp('群青', 194000), q),
        isNull,
      );
      expect(
        LiriqoLyricsProvider.convertLiriqoResponse(resp('群青', 260000), q),
        isNotNull,
      );
    });

    test('User-Agent と X-Client-ID だけを送り、移転後の取得先を使う', () async {
      final router = _Router((o) => _text(_fixture('liriqo_line.json')));
      final provider = LiriqoLyricsProvider(
        dio: _dio(router),
        appVersion: () async => '0.2.0',
      );
      await provider.fetchLyrics(
        const LyricsQuery(
          videoId: 'ZRtdQ81jPUQ',
          title: 'アイドル',
          artist: 'YOASOBI',
          durationSeconds: 211,
        ),
      );
      final req = router.requests.single;
      expect(req.uri.host, 'api.liriqo-alfarrizi.my.id');
      expect(req.uri.path, '/v1/lyrics');
      expect(req.uri.queryParameters, {'v': 'ZRtdQ81jPUQ', 'duration': '211'});
      expect(req.headers['User-Agent'], 'Kotone/0.2.0');
      expect(req.headers['X-Client-ID'], 'kotone');
      final identifying = req.headers.keys
          .map((k) => k.toLowerCase())
          .where((k) => k != 'user-agent' && k != 'x-client-id')
          .where(
            (k) => k.startsWith('x-') || k == 'cookie' || k == 'authorization',
          );
      expect(identifying, isEmpty);
    });
  });

  group('休止（429 / 403 / 5xx / タイムアウト / 壊れた JSON）', () {
    test('429 は Retry-After を守って休止し、休止中は通信しない', () async {
      final clock = _Clock();
      final gate = ProviderRestGate(clock: clock.call);
      var status = 429;
      final router = _Router(
        (o) => _text(
          '{}',
          status: status,
          headers: {
            'retry-after': ['120'],
          },
        ),
      );
      final provider = BuaaaLyricsProvider(dio: _dio(router), restGate: gate);
      await expectLater(
        provider.fetchLyrics(_lemon),
        throwsA(isA<LyricsProviderTemporarilyUnavailable>()),
      );
      expect(router.requests, hasLength(1));

      clock.now = clock.now.add(const Duration(seconds: 119));
      await expectLater(
        provider.fetchLyrics(_lemon),
        throwsA(isA<LyricsProviderTemporarilyUnavailable>()),
      );
      expect(router.requests, hasLength(1), reason: '休止中は通信しない');

      clock.now = clock.now.add(const Duration(seconds: 2));
      status = 404;
      expect(await provider.fetchLyrics(_lemon), isNull);
      expect(router.requests.length, greaterThan(1));
    });

    test('403 は 10 分、5xx は 3 分休止し、404 では休止しない', () async {
      final clock = _Clock();
      final gate = ProviderRestGate(clock: clock.call);
      var status = 403;
      final router = _Router((o) => _json({}, status: status));
      final provider = LiriqoLyricsProvider(
        dio: _dio(router),
        appVersion: () async => '1',
        restGate: gate,
      );

      await expectLater(
        provider.fetchLyrics(_lemon),
        throwsA(isA<LyricsProviderTemporarilyUnavailable>()),
      );
      clock.now = clock.now.add(const Duration(minutes: 9, seconds: 59));
      expect(gate.isResting('liriqo'), isTrue);
      clock.now = clock.now.add(const Duration(seconds: 2));
      expect(gate.isResting('liriqo'), isFalse);

      status = 503;
      await expectLater(
        provider.fetchLyrics(_lemon),
        throwsA(isA<LyricsProviderTemporarilyUnavailable>()),
      );
      clock.now = clock.now.add(const Duration(minutes: 2, seconds: 59));
      expect(gate.isResting('liriqo'), isTrue);
      clock.now = clock.now.add(const Duration(seconds: 2));
      expect(gate.isResting('liriqo'), isFalse);

      status = 404;
      expect(await provider.fetchLyrics(_lemon), isNull);
      expect(gate.isResting('liriqo'), isFalse);
    });

    test('タイムアウト・接続失敗・壊れた JSON は 3 分休止', () async {
      for (final failure in ['timeout', 'connection', 'badjson']) {
        final clock = _Clock();
        final gate = ProviderRestGate(clock: clock.call);
        final router = _Router((o) {
          switch (failure) {
            case 'timeout':
              throw DioException.receiveTimeout(
                timeout: const Duration(seconds: 8),
                requestOptions: o,
              );
            case 'connection':
              throw DioException.connectionError(
                requestOptions: o,
                reason: 'offline',
              );
            default:
              return _text('{not json');
          }
        });
        final provider = BuaaaLyricsProvider(dio: _dio(router), restGate: gate);
        await expectLater(
          provider.fetchLyrics(_lemon),
          throwsA(isA<LyricsProviderTemporarilyUnavailable>()),
          reason: failure,
        );
        expect(gate.isResting('buaaa'), isTrue, reason: failure);
        clock.now = clock.now.add(const Duration(minutes: 3, seconds: 1));
        expect(gate.isResting('buaaa'), isFalse, reason: failure);
      }
    });

    test('キャンセルは休止せず、そのまま投げる', () async {
      final gate = ProviderRestGate();
      final router = _Router(
        (o) => throw DioException.requestCancelled(
          requestOptions: o,
          reason: 'next track',
        ),
      );
      final provider = BuaaaLyricsProvider(dio: _dio(router), restGate: gate);
      await expectLater(
        provider.fetchLyrics(_lemon),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(gate.isResting('buaaa'), isFalse);
    });
  });

  group('AMLL のミラーと NetEase 検索の共有', () {
    test('raw で取れたら jsDelivr は使わない。NetEase 検索の結果を使う', () async {
      final router = _Router((o) {
        if (o.uri.host == 'music.163.com') return _json(_neteaseSearchHit);
        if (o.uri.host == 'raw.githubusercontent.com' &&
            o.uri.path.endsWith('536622304.lys')) {
          return _text(_fixture('amll_536622304.lys'));
        }
        return _text('404', status: 404);
      });
      final dio = _dio(router);
      final provider = AmllLyricsProvider(
        dio: dio,
        searchClient: NeteaseSearchClient(dio: dio),
      );
      final doc = await provider.fetchLyrics(_lemon);
      expect(doc, isNotNull);
      expect(doc!.source, LyricsProviderType.amll);
      expect(doc.syncLevel, LyricsSyncLevel.syllable);
      expect(doc.attribution?.providerName, 'AMLL TTML Database');
      expect(
        doc.attribution?.providerUrl,
        'https://github.com/amll-dev/amll-ttml-db',
      );
      expect(
        router.requests.where((r) => r.uri.host == 'cdn.jsdelivr.net'),
        isEmpty,
      );
    });

    test('404 ではミラーを切り替えず次の拡張子へ、両方 404 なら null', () async {
      final router = _Router((o) {
        if (o.uri.host == 'music.163.com') return _json(_neteaseSearchHit);
        return _text('404', status: 404);
      });
      final dio = _dio(router);
      final gate = ProviderRestGate();
      final provider = AmllLyricsProvider(
        dio: dio,
        searchClient: NeteaseSearchClient(dio: dio),
        restGate: gate,
      );
      expect(await provider.fetchLyrics(_lemon), isNull);
      final files = router.requests
          .where((r) => r.uri.host != 'music.163.com')
          .map((r) => '${r.uri.host}${r.uri.path}')
          .toList();
      expect(files, [
        'raw.githubusercontent.com/amll-dev/amll-ttml-db/main/ncm-lyrics/536622304.lys',
        'raw.githubusercontent.com/amll-dev/amll-ttml-db/main/ncm-lyrics/536622304.ttml',
      ]);
      expect(
        gate.isResting('amll:${AmllLyricsProvider.defaultMirrors[0]}'),
        isFalse,
      );
    });

    test('一時障害のミラーは休止し、もう一方で同じファイルを試す。両方だめなら一時障害', () async {
      var jsdelivrDown = false;
      final router = _Router((o) {
        if (o.uri.host == 'music.163.com') return _json(_neteaseSearchHit);
        if (o.uri.host == 'raw.githubusercontent.com') {
          return _text('busy', status: 503);
        }
        if (jsdelivrDown) return _text('busy', status: 502);
        return o.uri.path.endsWith('.lys')
            ? _text(_fixture('amll_536622304.lys'))
            : _text('404', status: 404);
      });
      final dio = _dio(router);
      final gate = ProviderRestGate();
      final provider = AmllLyricsProvider(
        dio: dio,
        searchClient: NeteaseSearchClient(dio: dio),
        restGate: gate,
      );
      expect(await provider.fetchLyrics(_lemon), isNotNull);
      expect(
        gate.isResting('amll:${AmllLyricsProvider.defaultMirrors[0]}'),
        isTrue,
      );

      jsdelivrDown = true;
      await expectLater(
        provider.fetchLyrics(
          const LyricsQuery(
            videoId: 'other',
            title: 'Lemon',
            artist: '米津玄師',
            durationSeconds: 256,
          ),
        ),
        throwsA(isA<LyricsProviderTemporarilyUnavailable>()),
      );
    });

    test('NetEase と AMLL で同じ曲を二重に検索しない', () async {
      final router = _Router((o) {
        if (o.uri.path.endsWith('/api/cloudsearch/pc')) {
          return _json(_neteaseSearchHit);
        }
        if (o.uri.path.endsWith('/api/song/lyric/v1')) {
          return _json({
            'lrc': {'lyric': '[00:01.00]line'},
          });
        }
        return _text('404', status: 404);
      });
      final dio = _dio(router);
      final search = NeteaseSearchClient(dio: dio);
      final amll = AmllLyricsProvider(dio: dio, searchClient: search);
      final netease = NeteaseLyricsProvider(dio: dio, searchClient: search);
      await amll.fetchLyrics(_lemon);
      await netease.fetchLyrics(_lemon);
      final searches = router.requests.where(
        (r) => r.uri.path.endsWith('/api/cloudsearch/pc'),
      );
      expect(searches, hasLength(1));
    });
  });

  group('リポジトリ: 一時障害・キャンセル・キャッシュの版', () {
    test('一時障害で歌詞なしなら永続保存せず、3 分後に取り直す', () async {
      SharedPreferences.setMockInitialValues({});
      final clock = _Clock();
      final store = LyricsCacheStore();
      final flaky = _FakeProvider(
        LyricsProviderType.buaaa,
        (_) async => throw const LyricsProviderTemporarilyUnavailable(
          LyricsProviderType.buaaa,
        ),
      );
      final repo = LyricsRepository(
        providers: [flaky],
        persistentCache: store,
        clock: clock.call,
      );
      const q = LyricsQuery(videoId: 'v1', title: 't', artist: 'a');
      final first = await repo.getLyrics(q);
      expect(first.document.syncLevel, LyricsSyncLevel.none);
      expect(await store.count(), 0);

      await repo.getLyrics(q);
      expect(flaky.calls, 1, reason: '3 分以内はメモリから返す');

      clock.now = clock.now.add(const Duration(minutes: 3, seconds: 1));
      flaky.behavior = (_) async =>
          _doc(LyricsProviderType.buaaa, LyricsSyncLevel.syllable);
      final again = await repo.getLyrics(q);
      expect(flaky.calls, 2);
      expect(again.document.source, LyricsProviderType.buaaa);
    });

    test('一時障害のプロバイダを飛ばして次へ進む', () async {
      final flaky = _FakeProvider(
        LyricsProviderType.amll,
        (_) async => throw const LyricsProviderTemporarilyUnavailable(
          LyricsProviderType.amll,
        ),
      );
      final next = _FakeProvider(
        LyricsProviderType.lrclib,
        (_) async => _doc(LyricsProviderType.lrclib, LyricsSyncLevel.line),
      );
      final repo = LyricsRepository(providers: [flaky, next]);
      final out = await repo.getLyrics(
        const LyricsQuery(videoId: 'v1', title: 't', artist: 'a'),
      );
      expect(out.document.source, LyricsProviderType.lrclib);
      expect(out.attemptedProviders, ['AMLL TTML Database', 'LRCLIB']);
    });

    test('キャンセルで後続へ進まず、キャッシュも保存しない', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LyricsCacheStore();
      final token = CancelToken();
      final first = _FakeProvider(LyricsProviderType.amll, (t) async {
        t!.cancel('next track');
        return null;
      });
      final second = _FakeProvider(
        LyricsProviderType.lrclib,
        (_) async => _doc(LyricsProviderType.lrclib, LyricsSyncLevel.line),
      );
      final repo = LyricsRepository(
        providers: [first, second],
        persistentCache: store,
      );
      const q = LyricsQuery(videoId: 'v1', title: 't', artist: 'a');
      await repo.getLyrics(q, cancelToken: token);
      expect(second.calls, 0);
      expect(await store.count(), 0);

      // キャンセル例外を投げるプロバイダの場合も後続へ進まない
      final throwing = _FakeProvider(
        LyricsProviderType.amll,
        (t) async => throw DioException.requestCancelled(
          requestOptions: RequestOptions(),
          reason: 'next',
        ),
      );
      final repo2 = LyricsRepository(
        providers: [throwing, second],
        persistentCache: store,
      );
      await expectLater(repo2.getLyrics(q), throwsA(isA<DioException>()));
      expect(second.calls, 0);
      expect(await store.count(), 0);

      // 次の取得はキャッシュではなく取り直す
      final fresh = await LyricsRepository(
        providers: [second],
        persistentCache: store,
      ).getLyrics(q);
      expect(fresh.fromCache, isFalse);
    });

    test('版の古いキャッシュは単語同期以外だけ取り直す', () async {
      Future<void> seed(String key, LyricsSyncLevel level) async {
        final prefs = await SharedPreferences.getInstance();
        final doc = _doc(LyricsProviderType.lrclib, level, videoId: key);
        await prefs.setString(
          'lyrics_doc_cache_v2::$key',
          jsonEncode({
            'expiresAt': DateTime.now()
                .add(const Duration(days: 3))
                .toUtc()
                .toIso8601String(),
            'attemptedProviders': ['Better Lyrics', 'LRCLIB'],
            'document': doc.toJson(),
          }),
        );
        final index = prefs.getStringList('lyrics_doc_cache_index_v2') ?? [];
        await prefs.setStringList('lyrics_doc_cache_index_v2', [...index, key]);
      }

      SharedPreferences.setMockInitialValues({});
      await seed('lineSong', LyricsSyncLevel.line);
      await seed('missSong', LyricsSyncLevel.none);
      await seed('syllableSong', LyricsSyncLevel.syllable);

      final amll = _FakeProvider(
        LyricsProviderType.amll,
        (_) async => _doc(LyricsProviderType.amll, LyricsSyncLevel.syllable),
      );
      final lrclib = _FakeProvider(
        LyricsProviderType.lrclib,
        (_) async => _doc(LyricsProviderType.lrclib, LyricsSyncLevel.line),
      );
      final repo = LyricsRepository(
        providers: [amll, lrclib],
        persistentCache: LyricsCacheStore(),
      );
      LyricsQuery q(String id) =>
          LyricsQuery(videoId: id, title: 't', artist: 'a');

      final syllable = await repo.getLyrics(q('syllableSong'));
      expect(syllable.fromCache, isTrue);
      expect(syllable.document.source, LyricsProviderType.lrclib);
      expect(amll.calls, 0);

      final line = await repo.getLyrics(q('lineSong'));
      expect(line.fromCache, isFalse);
      expect(line.document.source, LyricsProviderType.amll);

      final miss = await repo.getLyrics(q('missSong'));
      expect(miss.fromCache, isFalse);
      expect(amll.calls, 2);

      // 取り直した結果は新しい版で保存され、次はキャッシュから読める
      final record = await LyricsCacheStore().load('lineSong');
      expect(
        record?.providerSetVersion,
        LyricsCacheStore.currentProviderSetVersion,
      );
      expect(record?.outcome.document.source, LyricsProviderType.amll);
    });

    test('プロバイダ切替: 新しい 3 つはそれぞれの歌詞を返し、一時障害は歌詞なし', () async {
      for (final type in [
        LyricsProviderType.amll,
        LyricsProviderType.buaaa,
        LyricsProviderType.liriqo,
      ]) {
        final ok = _FakeProvider(
          type,
          (_) async => _doc(type, LyricsSyncLevel.syllable),
        );
        final repo = LyricsRepository(providers: [ok]);
        final out = await repo.getLyrics(
          const LyricsQuery(videoId: 'v', title: 't', artist: 'a'),
          preferredProvider: type,
        );
        expect(out.document.source, type);
        expect(out.attemptedProviders, [type.displayName]);
      }

      final down = _FakeProvider(
        LyricsProviderType.liriqo,
        (_) async => throw const LyricsProviderTemporarilyUnavailable(
          LyricsProviderType.liriqo,
        ),
      );
      final out = await LyricsRepository(providers: [down]).getLyrics(
        const LyricsQuery(videoId: 'v', title: 't', artist: 'a'),
        preferredProvider: LyricsProviderType.liriqo,
      );
      expect(out.document.syncLevel, LyricsSyncLevel.none);
    });
  });

  group('並び順・Web・表示名', () {
    test('保存済みの並びに新しい 3 つを既定の位置で差し込む（並びとオフ設定は保つ）', () async {
      SharedPreferences.setMockInitialValues({
        'lyrics_pref_provider_order_v1': jsonEncode([
          'lrchub',
          'unison',
          'betterLyricsCompat',
          'lrclib',
          'netease',
          'kugou',
          'ytmOfficial',
        ]),
        'lyrics_pref_disabled_providers_v1': jsonEncode(['kugou']),
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(lyricsSettingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final state = container.read(lyricsSettingsProvider);
      expect(state.providerOrder, [
        LyricsProviderType.lrchub,
        LyricsProviderType.unison,
        LyricsProviderType.amll,
        LyricsProviderType.buaaa,
        LyricsProviderType.betterLyricsCompat,
        LyricsProviderType.lrclib,
        LyricsProviderType.netease,
        LyricsProviderType.kugou,
        LyricsProviderType.liriqo,
        LyricsProviderType.ytmOfficial,
      ]);
      expect(state.isProviderEnabled(LyricsProviderType.kugou), isFalse);
      expect(state.isProviderEnabled(LyricsProviderType.amll), isTrue);
      expect(state.isProviderEnabled(LyricsProviderType.liriqo), isTrue);
    });

    test('前にあるプロバイダが保存済みの並びに無ければ先頭に差し込む', () {
      expect(
        mergeLyricsProviderOrder(const [LyricsProviderType.ytmOfficial]).first,
        LyricsProviderType.unison,
      );
    });

    test('既定の並び（ネイティブ）', () {
      expect(defaultLyricsProviderOrder(), kDefaultLyricsProviderOrder);
    });

    test('Web では新しい 3 つを既定・保存済みの並びから除く', () async {
      debugLyricsProvidersWebOverride = true;
      expect(
        defaultLyricsProviderOrder(),
        isNot(contains(LyricsProviderType.amll)),
      );
      expect(defaultLyricsProviderOrder(), hasLength(7));

      SharedPreferences.setMockInitialValues({
        'lyrics_pref_provider_order_v1': jsonEncode([
          'liriqo',
          'amll',
          'unison',
        ]),
        'lyrics_pref_disabled_providers_v1': jsonEncode(['buaaa']),
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(lyricsSettingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final state = container.read(lyricsSettingsProvider);
      expect(state.providerOrder.first, LyricsProviderType.unison);
      for (final t in kNativeOnlyLyricsProviders) {
        expect(state.providerOrder, isNot(contains(t)));
        expect(state.disabledProviders, isNot(contains(t)));
      }
    });

    test('表示名は LyricsPlus。保存済みの識別子 betterLyricsCompat はそのまま読める', () {
      expect(LyricsProviderType.betterLyricsCompat.displayName, 'LyricsPlus');
      final restored = LyricsDocument.fromJson(
        _doc(
          LyricsProviderType.betterLyricsCompat,
          LyricsSyncLevel.line,
        ).toJson(),
      );
      expect(restored.source, LyricsProviderType.betterLyricsCompat);
    });

    testWidgets('設定画面: 新しい 3 つと LyricsPlus が表示され、Web では新しい 3 つが出ない', (
      tester,
    ) async {
      Future<void> pumpPage() async {
        SharedPreferences.setMockInitialValues({});
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
          ],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: const Scaffold(body: LyricsProviderOrderPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await tester.binding.setSurfaceSize(const Size(400, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await pumpPage();
      expect(find.text('LyricsPlus'), findsOneWidget);
      expect(find.text('Better Lyrics'), findsNothing);
      expect(find.text('AMLL TTML Database'), findsOneWidget);
      expect(find.text('BuaaaBot'), findsOneWidget);
      expect(find.text('LiriQo'), findsOneWidget);

      debugLyricsProvidersWebOverride = true;
      await tester.pumpWidget(const SizedBox());
      await pumpPage();
      expect(find.text('LyricsPlus'), findsOneWidget);
      expect(find.text('AMLL TTML Database'), findsNothing);
      expect(find.text('BuaaaBot'), findsNothing);
      expect(find.text('LiriQo'), findsNothing);
    });
  });

  group('監査指摘の修正', () {
    test('NetEase 検索の共有: 片方のキャンセルはもう片方を止めない', () async {
      final release = Completer<void>();
      final router = _Router((o) => _json(_neteaseSearchHit));
      final dio = Dio()
        ..httpClientAdapter = _DelayedAdapter(router, release.future);
      final search = NeteaseSearchClient(dio: dio);
      final tokenA = CancelToken();
      final tokenB = CancelToken();
      final a = search.searchCandidateIds(_lemon, cancelToken: tokenA);
      final b = search.searchCandidateIds(_lemon, cancelToken: tokenB);
      tokenA.cancel('next track');
      await expectLater(
        a,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      release.complete();
      expect(await b, [536622304]);
      expect(router.requests, hasLength(1));
      // 共有の問い合わせは成功したので覚えている
      expect(await search.searchCandidateIds(_lemon), [536622304]);
      expect(router.requests, hasLength(1));
    });

    test('プロバイダ切替の経路でも、キャンセルされた結果は覚えない', () async {
      final token = CancelToken();
      final provider = _FakeProvider(LyricsProviderType.amll, (t) async {
        t?.cancel('next track');
        return _doc(LyricsProviderType.amll, LyricsSyncLevel.syllable);
      });
      final repo = LyricsRepository(providers: [provider]);
      const q = LyricsQuery(videoId: 'v', title: 't', artist: 'a');
      await repo.getLyrics(
        q,
        preferredProvider: LyricsProviderType.amll,
        cancelToken: token,
      );
      provider.behavior = (_) async =>
          _doc(LyricsProviderType.amll, LyricsSyncLevel.syllable);
      final again = await repo.getLyrics(
        q,
        preferredProvider: LyricsProviderType.amll,
      );
      expect(again.fromCache, isFalse);
      expect(provider.calls, 2);
    });

    test('LiriQo: 最上位のトラックが壊れていれば次の細かさのトラックを使う', () {
      final doc = LiriqoLyricsProvider.convertLiriqoResponse({
        'tracks': [
          {
            'provider': 'broken',
            'syncLevel': 'syllable',
            'timed': [
              {'text': 'no start'},
              'x',
            ],
          },
          {
            'provider': 'lrclib',
            'syncLevel': 'line',
            'timed': [
              {'start': 0, 'end': 1000, 'text': 'ok'},
            ],
          },
        ],
      }, const LyricsQuery(videoId: 'v', title: 't', artist: 'a'));
      expect(doc, isNotNull);
      expect(doc!.syncLevel, LyricsSyncLevel.line);
      expect(doc.attribution?.providerName, 'LiriQo (lrclib)');
    });

    testWidgets('切替メニューは実行環境で使えないプロバイダを出さない', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final unison = _FakeProvider(
        LyricsProviderType.unison,
        (_) async => _doc(
          LyricsProviderType.unison,
          LyricsSyncLevel.line,
          videoId: 'vid_menu',
        ),
      );
      final container = ProviderContainer(
        overrides: [
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [unison]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpTranslationService(),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.runAsync(
        () => container
            .read(playerControllerProvider.notifier)
            .playTrack(
              const YtmTrack(
                videoId: 'vid_menu',
                title: 'Menu',
                artist: 'Artist',
                durationSeconds: 180,
              ),
              overrideStreamUrl: 'https://example.com/a.m4a',
              fetchWatchNextContext: false,
            ),
      );
      container.read(playerOverlayControllerProvider).expand(showLyrics: true);
      // 並びはネイティブ用（AMLL などを含む）のまま、Web として描画する
      expect(
        container.read(lyricsSettingsProvider).providerOrder,
        contains(LyricsProviderType.amll),
      );
      debugLyricsProvidersWebOverride = true;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const FullScreenPlayerScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const Key('lyrics_more_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.scrollUntilVisible(
        find.byKey(const Key('player_more_lyrics_settings')),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('player_more_sheet')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.scrollUntilVisible(
        find.byKey(const Key('lyrics_settings_provider_selection')),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(
        find.byKey(const Key('lyrics_settings_provider_selection')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.byKey(const Key('lyrics_settings_provider_unison')),
        findsOneWidget,
      );
      for (final t in kNativeOnlyLyricsProviders) {
        expect(
          find.byKey(Key('lyrics_settings_provider_${t.name}')),
          findsNothing,
        );
      }
    });
  });

  group('プレイヤー: プロバイダ切替で取れないとき表示中の歌詞が残る', () {
    test('新しいプロバイダが一時障害でも、表示中の歌詞を保つ', () async {
      SharedPreferences.setMockInitialValues({});
      final unison = _FakeProvider(
        LyricsProviderType.unison,
        (_) async => _doc(
          LyricsProviderType.unison,
          LyricsSyncLevel.line,
          videoId: 'vid_keep',
        ),
      );
      final liriqo = _FakeProvider(
        LyricsProviderType.liriqo,
        (_) async => throw const LyricsProviderTemporarilyUnavailable(
          LyricsProviderType.liriqo,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [unison, liriqo]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpTranslationService(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(
        const YtmTrack(
          videoId: 'vid_keep',
          title: 'Keep',
          artist: 'Artist',
          durationSeconds: 180,
        ),
        overrideStreamUrl: 'https://example.com/a.m4a',
        fetchWatchNextContext: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        container.read(playerControllerProvider).lyricsOutcome?.document.source,
        LyricsProviderType.unison,
      );

      final switched = await controller.selectLyricsProvider(
        LyricsProviderType.liriqo,
      );
      expect(switched, isFalse);
      expect(
        container.read(playerControllerProvider).lyricsOutcome?.document.source,
        LyricsProviderType.unison,
      );
    });
  });
}

/// テスト内で行の並びからドキュメントを作る。
LyricsDocument buildDocFrom(List<TimedLine> lines) {
  return buildTimedDocument(
    lines,
    query: const LyricsQuery(videoId: 'v', title: 't', artist: 'a'),
    provider: LyricsProviderType.amll,
  )!;
}

class _NoOpTranslationService extends LyricsTranslationService {
  _NoOpTranslationService() : super(dio: Dio());

  @override
  Future<LyricsDocument> enhanceDocument(
    LyricsDocument doc, {
    required TranslationTargetLanguage targetLanguage,
    bool generateTranslation = true,
    bool generateTransliteration = true,
    CancelToken? cancelToken,
  }) async => doc;
}
