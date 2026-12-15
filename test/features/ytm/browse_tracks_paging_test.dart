import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';

class _BrowseAdapter implements HttpClientAdapter {
  _BrowseAdapter(this._responder);

  final Object Function(Map<String, dynamic> body) _responder;
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = Map<String, dynamic>.from(options.data as Map);
    bodies.add(body);
    final result = _responder(body);
    if (result is DioException) throw result;
    return ResponseBody.fromString(
      jsonEncode(result),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _item(int i) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {
                'text': 'Song $i',
                'navigationEndpoint': {
                  'watchEndpoint': {'videoId': 'vid$i'},
                },
              },
            ],
          },
        },
      },
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {'text': 'Artist'},
            ],
          },
        },
      },
    ],
  },
};

Map<String, dynamic> _continuationItem(String token) => {
  'continuationItemRenderer': {
    'continuationEndpoint': {
      'continuationCommand': {'token': token},
    },
  },
};

Map<String, dynamic> _firstPage(int from, int to, {String? token}) => {
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'secondaryContents': {
        'sectionListRenderer': {
          'contents': [
            {
              'musicPlaylistShelfRenderer': {
                'contents': [
                  for (var i = from; i < to; i++) _item(i),
                  if (token != null) _continuationItem(token),
                ],
              },
            },
          ],
          // セクション一覧自体の続き（別の棚）は楽曲の続きではない
          'continuations': [
            {
              'nextContinuationData': {'continuation': 'SECTION_TOKEN'},
            },
          ],
        },
      },
    },
  },
};

Map<String, dynamic> _appendPage(int from, int to, {String? token}) => {
  'onResponseReceivedActions': [
    {
      'appendContinuationItemsAction': {
        'continuationItems': [
          for (var i = from; i < to; i++) _item(i),
          if (token != null) _continuationItem(token),
        ],
      },
    },
  ],
};

YtmInnerTubeClient _client(_BrowseAdapter adapter) =>
    YtmInnerTubeClient(dio: Dio()..httpClientAdapter = adapter, isWeb: false);

void main() {
  group('楽曲一覧の continuation 解析', () {
    test('棚末尾の continuationItemRenderer からトークンを取る', () {
      final json = _firstPage(0, 3, token: 'T1');
      expect(YtmInnerTubeParser.parseBrowseTracks(json), hasLength(3));
      expect(YtmInnerTubeParser.extractBrowseTracksContinuation(json), 'T1');
    });

    test('セクション一覧の続きは楽曲の続きとして扱わない', () {
      expect(
        YtmInnerTubeParser.extractBrowseTracksContinuation(_firstPage(0, 3)),
        isNull,
      );
    });

    test('appendContinuationItemsAction 形式を解析する', () {
      final page = YtmInnerTubeParser.parseBrowseTracksContinuation(
        _appendPage(100, 182, token: 'T2'),
      );
      expect(page.tracks, hasLength(82));
      expect(page.tracks.first.videoId, 'vid100');
      expect(page.continuation, 'T2');
    });

    test('旧形式 musicPlaylistShelfContinuation を解析する', () {
      final page = YtmInnerTubeParser.parseBrowseTracksContinuation({
        'continuationContents': {
          'musicPlaylistShelfContinuation': {
            'contents': [_item(5), _item(6)],
            'continuations': [
              {
                'nextContinuationData': {'continuation': 'OLD'},
              },
            ],
          },
        },
      });
      expect(page.tracks.map((t) => t.videoId), ['vid5', 'vid6']);
      expect(page.continuation, 'OLD');
    });
  });

  group('楽曲一覧のページ送り', () {
    test('先頭ページを先に流し、続きを累積で流す', () async {
      final adapter = _BrowseAdapter((body) {
        return switch (body['continuation']) {
          null => _firstPage(0, 100, token: 'T1'),
          'T1' => _appendPage(100, 200, token: 'T2'),
          'T2' => _appendPage(200, 250),
          _ => throw StateError('unexpected'),
        };
      });
      final pages = await _client(adapter)
          .watchBrowseTracks('VLPL1')
          .map((t) => t.length)
          .toList();
      expect(pages, [100, 200, 250]);
      expect(adapter.bodies[0]['browseId'], 'VLPL1');
      expect(adapter.bodies[1]['continuation'], 'T1');
    });

    test('fetchBrowseTracks は全ページを返す', () async {
      final adapter = _BrowseAdapter((body) {
        return body['continuation'] == null
            ? _firstPage(0, 100, token: 'T1')
            : _appendPage(100, 130);
      });
      final tracks = await _client(adapter).fetchBrowseTracks('VLPL1');
      expect(tracks, hasLength(130));
    });

    test('続きの取得失敗はそこまでの曲で打ち切る', () async {
      final adapter = _BrowseAdapter((body) {
        if (body['continuation'] == null) {
          return _firstPage(0, 100, token: 'T1');
        }
        return DioException(
          requestOptions: RequestOptions(path: 'browse'),
          type: DioExceptionType.connectionError,
        );
      });
      final tracks = await _client(adapter).fetchBrowseTracks('VLPL1');
      expect(tracks, hasLength(100));
    });

    test('一覧画面の流れ: 続きの取得中は未完了、失敗したら完了かつ続きが残る', () async {
      final adapter = _BrowseAdapter((body) {
        if (body['continuation'] == null) {
          return _firstPage(0, 100, token: 'T1');
        }
        return DioException(
          requestOptions: RequestOptions(path: 'browse'),
          type: DioExceptionType.connectionError,
        );
      });
      final pages = await _client(adapter)
          .watchBrowseCollection('VLPL1')
          .toList();
      expect(pages.first.isComplete, isFalse);
      expect(pages.last.isComplete, isTrue);
      expect(pages.last.isTruncated, isTrue);
      expect(pages.last.items, hasLength(100));
    });

    test('一覧画面の流れ: 最後まで読めば完了で続きは残らない', () async {
      final adapter = _BrowseAdapter((body) {
        return body['continuation'] == null
            ? _firstPage(0, 100, token: 'T1')
            : _appendPage(100, 150);
      });
      final pages = await _client(adapter)
          .watchBrowseCollection('VLPL1')
          .toList();
      expect(pages.last.isComplete, isTrue);
      expect(pages.last.isTruncated, isFalse);
      expect(pages.last.items, hasLength(150));
    });

    test('同じトークンが返り続けても止まる', () async {
      final adapter = _BrowseAdapter((body) {
        return body['continuation'] == null
            ? _firstPage(0, 100, token: 'LOOP')
            : _appendPage(100, 101, token: 'LOOP');
      });
      final tracks = await _client(adapter).fetchBrowseTracks('VLPL1');
      expect(tracks, hasLength(101));
      expect(adapter.bodies, hasLength(2));
    });

    test('いいねした曲は続きの取得失敗を部分結果にせず失敗にする', () async {
      final adapter = _BrowseAdapter((body) {
        if (body['continuation'] == null) {
          return _firstPage(0, 100, token: 'T1');
        }
        return DioException(
          requestOptions: RequestOptions(path: 'browse'),
          type: DioExceptionType.connectionError,
        );
      });
      await expectLater(
        _client(adapter).fetchLikedSongs(),
        throwsA(isA<DioException>()),
      );
    });

    test('いいねした曲も全ページ取得する', () async {
      final adapter = _BrowseAdapter((body) {
        return body['continuation'] == null
            ? _firstPage(0, 100, token: 'T1')
            : _appendPage(100, 140);
      });
      final tracks = await _client(adapter).fetchLikedSongs();
      expect(tracks, hasLength(140));
      expect(adapter.bodies[0]['browseId'], 'FEmusic_liked_videos');
    });
  });
}
