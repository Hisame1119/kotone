import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

class _HomeAdapter implements HttpClientAdapter {
  _HomeAdapter(this._responder);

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

Map<String, dynamic> _item(String videoId, {bool station = false}) => {
  'musicTwoRowItemRenderer': {
    'title': {
      'runs': [
        {'text': 'Item $videoId'},
      ],
    },
    'subtitle': {
      'runs': [
        {'text': 'Channel'},
      ],
    },
    'navigationEndpoint': {
      'watchEndpoint': {'videoId': videoId},
    },
    if (station)
      'subtitleBadges': [
        {
          'liveBadgeRenderer': {
            'label': {
              'runs': [
                {'text': 'ステーション'},
              ],
            },
          },
        },
      ],
  },
};

Map<String, dynamic> _shelf(String title, List<Map<String, dynamic>> items) => {
  'musicCarouselShelfRenderer': {
    'header': {
      'musicCarouselShelfBasicHeaderRenderer': {
        'title': {
          'runs': [
            {'text': title},
          ],
        },
      },
    },
    'contents': items,
  },
};

Map<String, dynamic> _firstPage(
  List<Map<String, dynamic>> shelves, {
  String? token,
}) => {
  'contents': {
    'singleColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {
                'contents': shelves,
                if (token != null)
                  'continuations': [
                    {
                      'nextContinuationData': {'continuation': token},
                    },
                  ],
              },
            },
          },
        },
      ],
    },
  },
};

/// 続き取得の新形式（appendContinuationItemsAction）。
Map<String, dynamic> _appendPage(
  List<Map<String, dynamic>> shelves, {
  String? token,
}) => {
  'onResponseReceivedActions': [
    {
      'appendContinuationItemsAction': {
        'continuationItems': [
          ...shelves,
          if (token != null)
            {
              'continuationItemRenderer': {
                'continuationEndpoint': {
                  'continuationCommand': {'token': token},
                },
              },
            },
        ],
      },
    },
  ],
};

YtmInnerTubeClient _client(_HomeAdapter adapter) =>
    YtmInnerTubeClient(dio: Dio()..httpClientAdapter = adapter, isWeb: false);

void main() {
  setUp(DeviceLog.clearForTest);

  group('ホームの続き取得（#112）', () {
    test('初回が 4 棚以上でも続きを辿り、一緒に聴く棚を取り込む', () async {
      final adapter = _HomeAdapter((body) {
        return switch (body['continuation']) {
          null => _firstPage([
            for (var i = 0; i < 5; i++) _shelf('棚$i', [_item('song$i')]),
          ], token: 'T1'),
          'T1' => _appendPage([
            _shelf('一緒に聴く', [
              _item('vidStationOne', station: true),
              _item('vidStationTwo', station: true),
              _item('vidStationThree', station: true),
            ]),
          ], token: 'T2'),
          _ => throw StateError('対象棚の先まで取得した'),
        };
      });

      final shelves = await _client(adapter).fetchHome();

      expect(shelves, hasLength(6));
      final stations = shelves
          .expand((s) => s.items)
          .where((t) => t.isStation)
          .toList();
      expect(stations, hasLength(3));
      expect(adapter.bodies, hasLength(2));
      final log = DeviceLog.dump();
      expect(log, contains('contPages=1'));
      expect(log, contains('listenTogether=true'));
      expect(log, contains('stationItems=3'));
      // 診断ログに videoId は出さない。棚タイトルも出さない
      // （個人化棚では曲名・アーティスト名・表示名が入り得るため）。
      expect(log, isNot(contains('vidStationOne')));
      expect(log, isNot(contains('titles=')));
      expect(log, isNot(contains('棚0')));
      expect(log, isNot(contains('一緒に聴く')));
    });

    test('初回に一緒に聴く棚があれば続きを取得しない', () async {
      final adapter = _HomeAdapter((body) {
        if (body['continuation'] != null) {
          throw StateError('続きを取得した');
        }
        return _firstPage([
          _shelf('一緒に聴く', [_item('vidStationOne', station: true)]),
        ], token: 'T1');
      });

      final shelves = await _client(adapter).fetchHome();

      expect(shelves, hasLength(1));
      expect(adapter.bodies, hasLength(1));
    });

    test('対象棚が無くても上限ページ数で打ち切る', () async {
      final adapter = _HomeAdapter((body) {
        final token = body['continuation'] as String?;
        final page = token == null ? 0 : int.parse(token.substring(1));
        final shelves = [
          _shelf('棚$page', [_item('song$page')]),
        ];
        return page == 0
            ? _firstPage(shelves, token: 'T1')
            : _appendPage(shelves, token: 'T${page + 1}');
      });

      final shelves = await _client(adapter).fetchHome();

      expect(
        adapter.bodies,
        hasLength(1 + YtmInnerTubeClient.maxHomeContinuationPages),
      );
      expect(
        shelves,
        hasLength(1 + YtmInnerTubeClient.maxHomeContinuationPages),
      );
      expect(DeviceLog.dump(), contains('listenTogether=false'));
    });

    test('続きの取得失敗では初回分を返す', () async {
      final adapter = _HomeAdapter((body) {
        if (body['continuation'] == null) {
          return _firstPage([
            for (var i = 0; i < 5; i++) _shelf('棚$i', [_item('song$i')]),
          ], token: 'T1');
        }
        return DioException(
          requestOptions: RequestOptions(path: 'browse'),
          type: DioExceptionType.connectionError,
        );
      });

      final shelves = await _client(adapter).fetchHome();

      expect(shelves, hasLength(5));
      expect(DeviceLog.dump(), contains('contFailed=true'));
    });
  });

  group('続き応答の解析（#112）', () {
    test('新形式 appendContinuationItemsAction の棚とトークンを読む', () {
      final json = _appendPage([
        _shelf('一緒に聴く', [_item('vidStationOne', station: true)]),
      ], token: 'NEXT');
      final shelves = YtmInnerTubeParser.parseBrowseShelves(json);
      expect(shelves.single.title, '一緒に聴く');
      expect(shelves.single.items.single.liveKind, YtmLiveKind.station);
      expect(YtmInnerTubeParser.extractContinuationToken(json), 'NEXT');
    });

    test('旧形式 sectionListContinuation の棚とトークンを読む', () {
      final json = {
        'continuationContents': {
          'sectionListContinuation': {
            'contents': [
              _shelf('一緒に聴く', [_item('vidStationOne', station: true)]),
            ],
            'continuations': [
              {
                'nextContinuationData': {'continuation': 'NEXT'},
              },
            ],
          },
        },
      };
      final shelves = YtmInnerTubeParser.parseBrowseShelves(json);
      expect(shelves.single.items.single.isStation, isTrue);
      expect(YtmInnerTubeParser.extractContinuationToken(json), 'NEXT');
    });
  });
}
