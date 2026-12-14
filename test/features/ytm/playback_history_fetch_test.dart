import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.response);

  final Map<String, dynamic> response;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(response),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _song(String id, {String? albumBrowseId}) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {
                'text': 'Song $id',
                'navigationEndpoint': albumBrowseId != null
                    ? {
                        'browseEndpoint': {'browseId': albumBrowseId},
                      }
                    : {
                        'watchEndpoint': {'videoId': id},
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
              {'text': 'Artist $id'},
            ],
          },
        },
      },
    ],
  },
};

/// FEmusic_history の応答を縮小した形（曲名・ID は架空、追跡用の値は削除）。
Map<String, dynamic> _historyResponse(List<List<Map<String, dynamic>>> days) =>
    {
      // プレイリスト用のヘッダー補完が履歴で効かないことの確認用
      'header': {
        'musicDetailHeaderRenderer': {
          'title': {
            'runs': [
              {'text': 'Header Album'},
            ],
          },
        },
      },
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      for (var i = 0; i < days.length; i++)
                        {
                          'musicShelfRenderer': {
                            'title': {
                              'runs': [
                                {'text': 'Day $i'},
                              ],
                            },
                            'contents': days[i],
                          },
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

final _creds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 15),
);

void main() {
  group('再生履歴の解析', () {
    test('日付区切りをまたいで新しい順に、重複と再生できない項目を除く', () {
      final tracks = YtmInnerTubeParser.parsePlaybackHistory(
        _historyResponse([
          [_song('v1'), _song('v2'), _song('album', albumBrowseId: 'MPRE1')],
          [_song('v1'), _song('v3')],
        ]),
      );
      expect(tracks.map((t) => t.videoId), ['v1', 'v2', 'v3']);
      expect(tracks.first.title, 'Song v1');
      expect(tracks.every((t) => t.album == null), isTrue);
    });

    test('最大件数で打ち切る', () {
      final tracks = YtmInnerTubeParser.parsePlaybackHistory(
        _historyResponse([
          [for (var i = 0; i < 30; i++) _song('a$i')],
          [for (var i = 0; i < 30; i++) _song('b$i')],
        ]),
        limit: 50,
      );
      expect(tracks, hasLength(50));
      expect(tracks.last.videoId, 'b19');
    });
  });

  group('再生履歴の取得', () {
    test('ログイン中は FEmusic_history を Cookie 付きで取得する', () async {
      final adapter = _Adapter(
        _historyResponse([
          [_song('v1')],
        ]),
      );
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        credentialsProvider: () => _creds,
      );
      final tracks = await client.fetchPlaybackHistory();
      expect(tracks?.map((t) => t.videoId), ['v1']);
      expect(adapter.requests, hasLength(1));
      final body = Map<String, dynamic>.from(
        adapter.requests.single.data as Map,
      );
      expect(body['browseId'], 'FEmusic_history');
      expect(adapter.requests.single.headers['Cookie'], contains('SAPISID'));
    });

    for (final c in [
      (name: '未ログイン', creds: null, isWeb: false),
      (name: 'Web 版', creds: _creds, isWeb: true),
      (
        name: 'サーバー管理の認証',
        creds: YtmAuthCredentials(
          rawCookie: '',
          sapisid: '',
          savedAt: DateTime.utc(2026, 12, 15),
          isServerManaged: true,
        ),
        isWeb: false,
      ),
    ]) {
      test('${c.name}では通信せず null', () async {
        final adapter = _Adapter(const {});
        final client = YtmInnerTubeClient(
          dio: Dio()..httpClientAdapter = adapter,
          isWeb: c.isWeb,
          credentialsProvider: () => c.creds,
        );
        expect(await client.fetchPlaybackHistory(), isNull);
        expect(adapter.requests, isEmpty);
      });
    }
  });
}
