import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Map<String, dynamic> Function(String path) respond;
  final List<RequestOptions> requests = [];

  Map<String, dynamic> get lastBody =>
      Map<String, dynamic>.from(requests.last.data as Map);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(respond(options.uri.path)),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final _creds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 15),
);

({YtmInnerTubeClient client, _Adapter adapter}) _setup({
  YtmAuthCredentials? creds,
  Map<String, dynamic> Function(String path)? respond,
}) {
  final adapter = _Adapter(
    respond ??
        (path) => path.endsWith('playlist/create')
            ? {'playlistId': 'PLnew'}
            : {'status': 'STATUS_SUCCEEDED'},
  );
  final client = YtmInnerTubeClient(
    dio: Dio()..httpClientAdapter = adapter,
    isWeb: false,
    credentialsProvider: () => creds,
  );
  return (client: client, adapter: adapter);
}

void main() {
  test('作成: 名前・説明・公開設定・最初の曲を送り、VL の無い ID を返す', () async {
    final s = _setup(creds: _creds);
    final id = await s.client.createPlaylist(
      title: 'My List',
      description: 'desc',
      privacy: YtmPlaylistPrivacy.unlisted,
      videoIds: ['v1'],
    );
    expect(id, 'PLnew');
    expect(s.adapter.requests.single.uri.path, endsWith('playlist/create'));
    final body = s.adapter.lastBody;
    expect(body['title'], 'My List');
    expect(body['description'], 'desc');
    expect(body['privacyStatus'], 'UNLISTED');
    expect(body['videoIds'], ['v1']);
  });

  test('追加: VL を外し、ACTION_ADD_VIDEO を送る', () async {
    final s = _setup(creds: _creds);
    await s.client.addToPlaylist('VLPLabc', 'v1');
    expect(
      s.adapter.requests.single.uri.path,
      endsWith('browse/edit_playlist'),
    );
    final body = s.adapter.lastBody;
    expect(body['playlistId'], 'PLabc');
    expect(body['actions'], [
      {
        'action': 'ACTION_ADD_VIDEO',
        'addedVideoId': 'v1',
        'dedupeOption': 'DEDUPE_OPTION_CHECK',
      },
    ]);
  });

  test('重複を承知で追加: 重複処理の指定を送らない', () async {
    final s = _setup(creds: _creds);
    await s.client.addToPlaylist('PLabc', 'v1', allowDuplicate: true);
    expect(s.adapter.lastBody['actions'], [
      {'action': 'ACTION_ADD_VIDEO', 'addedVideoId': 'v1'},
    ]);
  });

  test('プレイリストの削除: 失敗の status なら失敗にする', () async {
    final s = _setup(
      creds: _creds,
      respond: (_) => {'status': 'STATUS_FAILED'},
    );
    await expectLater(
      s.client.deletePlaylist('PLabc'),
      throwsA(isA<YtmPlaylistException>()),
    );
  });

  test('削除: videoId と setVideoId を送る', () async {
    final s = _setup(creds: _creds);
    await s.client.removeFromPlaylist('PLabc', videoId: 'v1', setVideoId: 'S1');
    expect(s.adapter.lastBody['actions'], [
      {
        'action': 'ACTION_REMOVE_VIDEO',
        'removedVideoId': 'v1',
        'setVideoId': 'S1',
      },
    ]);
  });

  test('並べ替え: 後ろの行を指定し、最後尾へは省く', () async {
    final s = _setup(creds: _creds);
    await s.client.movePlaylistItem(
      'PLabc',
      setVideoId: 'S1',
      beforeSetVideoId: 'S3',
    );
    expect(s.adapter.lastBody['actions'], [
      {
        'action': 'ACTION_MOVE_VIDEO_BEFORE',
        'setVideoId': 'S1',
        'movedSetVideoIdSuccessor': 'S3',
      },
    ]);
    await s.client.movePlaylistItem('PLabc', setVideoId: 'S1');
    expect(s.adapter.lastBody['actions'], [
      {'action': 'ACTION_MOVE_VIDEO_BEFORE', 'setVideoId': 'S1'},
    ]);
  });

  test('名前・説明・公開設定の変更: 変えた項目だけ送り、無ければ送らない', () async {
    final s = _setup(creds: _creds);
    await s.client.editPlaylistDetails(
      'PLabc',
      title: 'New',
      privacy: YtmPlaylistPrivacy.public,
    );
    expect(s.adapter.lastBody['actions'], [
      {'action': 'ACTION_SET_PLAYLIST_NAME', 'playlistName': 'New'},
      {'action': 'ACTION_SET_PLAYLIST_PRIVACY', 'playlistPrivacy': 'PUBLIC'},
    ]);
    await s.client.editPlaylistDetails('PLabc');
    expect(s.adapter.requests, hasLength(1));
  });

  test('プレイリストの削除: VL を外して送る', () async {
    final s = _setup(creds: _creds, respond: (_) => const {});
    await s.client.deletePlaylist('VLPLabc');
    expect(s.adapter.requests.single.uri.path, endsWith('playlist/delete'));
    expect(s.adapter.lastBody['playlistId'], 'PLabc');
  });

  test('公式が成功を返さなければ失敗にする', () async {
    final s = _setup(
      creds: _creds,
      respond: (_) => {'status': 'STATUS_FAILED'},
    );
    await expectLater(
      s.client.addToPlaylist('PLabc', 'v1'),
      throwsA(isA<YtmPlaylistException>()),
    );
  });

  test('未ログインでは送らずに失敗にする', () async {
    final s = _setup();
    await expectLater(
      s.client.addToPlaylist('PLabc', 'v1'),
      throwsA(isA<YtmPlaylistException>()),
    );
    expect(s.adapter.requests, isEmpty);
  });

  test('追加先の一覧（get_add_to_playlist）を解析する', () {
    final options = YtmInnerTubeParser.parseAddToPlaylistOptions({
      'contents': [
        {
          'addToPlaylistRenderer': {
            'playlists': [
              {
                'playlistAddToOptionRenderer': {
                  'playlistId': 'LM',
                  'title': {
                    'runs': [
                      {'text': 'Liked'},
                    ],
                  },
                },
              },
              {
                'playlistAddToOptionRenderer': {
                  'playlistId': 'VLPLmine',
                  'title': {
                    'runs': [
                      {'text': 'Mine'},
                    ],
                  },
                },
              },
              {
                'playlistAddToOptionRenderer': {'playlistId': 'PLnotitle'},
              },
            ],
          },
        },
      ],
    });
    expect(options.map((o) => o.playlistId), ['LM', 'PLmine']);
    expect(options[1].title, 'Mine');
  });

  test('追加: 応答から追加した行の setVideoId を返す', () async {
    final s = _setup(
      creds: _creds,
      respond: (_) => {
        'status': 'STATUS_SUCCEEDED',
        'playlistEditResults': [
          {
            'playlistEditVideoAddedResultData': {
              'videoId': 'v1',
              'setVideoId': 'SETNEW',
            },
          },
        ],
      },
    );
    expect(await s.client.addToPlaylist('PLabc', 'v1'), 'SETNEW');
  });

  test('おすすめ: 2 列目の続きを取り、棚の曲と更新用の続きを返す', () async {
    Map<String, dynamic> row(String id) => {
      'musicResponsiveListItemRenderer': {
        'flexColumns': [
          {
            'musicResponsiveListItemFlexColumnRenderer': {
              'text': {
                'runs': [
                  {
                    'text': 'Song $id',
                    'navigationEndpoint': {
                      'watchEndpoint': {'videoId': id},
                    },
                  },
                ],
              },
            },
          },
        ],
      },
    };
    final s = _setup(creds: _creds, respond: (path) => {});
    // 1 回目: プレイリストの応答（2 列目にセクション一覧の続き）
    final responses = <Map<String, dynamic>>[
      {
        'contents': {
          'twoColumnBrowseResultsRenderer': {
            'secondaryContents': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'musicPlaylistShelfRenderer': {
                      'contents': [row('p1')],
                    },
                  },
                ],
                'continuations': [
                  {
                    'nextContinuationData': {'continuation': 'SUGTOKEN'},
                  },
                ],
              },
            },
          },
        },
      },
      {
        'continuationContents': {
          'sectionListContinuation': {
            'contents': [
              {
                'musicShelfRenderer': {
                  'contents': [row('s1'), row('s2')],
                  'continuations': [
                    {
                      'reloadContinuationData': {'continuation': 'RELOAD'},
                    },
                  ],
                },
              },
            ],
          },
        },
      },
    ];
    var call = 0;
    final adapter = _Adapter((_) => responses[call++]);
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      credentialsProvider: () => _creds,
    );
    final result = await client.fetchPlaylistSuggestions('PLabc');
    expect(result.tracks.map((t) => t.videoId), ['s1', 's2']);
    expect(result.reloadToken, 'RELOAD');
    expect(adapter.requests.first.data['browseId'], 'VLPLabc');
    expect(adapter.requests.last.data['continuation'], 'SUGTOKEN');
    expect(s.adapter.requests, isEmpty);
  });

  test('おすすめの更新: 棚の続き（musicShelfContinuation）を解析する', () {
    final result = YtmInnerTubeParser.parsePlaylistSuggestions({
      'continuationContents': {
        'musicShelfContinuation': {
          'contents': [
            {
              'musicResponsiveListItemRenderer': {
                'flexColumns': [
                  {
                    'musicResponsiveListItemFlexColumnRenderer': {
                      'text': {
                        'runs': [
                          {
                            'text': 'Again',
                            'navigationEndpoint': {
                              'watchEndpoint': {'videoId': 'r1'},
                            },
                          },
                        ],
                      },
                    },
                  },
                ],
              },
            },
          ],
          'continuations': [
            {
              'reloadContinuationData': {'continuation': 'RELOAD2'},
            },
          ],
        },
      },
    });
    expect(result.tracks.single.videoId, 'r1');
    expect(result.reloadToken, 'RELOAD2');
  });

  test('プレイリストの曲の棚がある時は、ほかの曲の棚を曲として読まない', () {
    Map<String, dynamic> row(String id) => {
      'musicResponsiveListItemRenderer': {
        'flexColumns': [
          {
            'musicResponsiveListItemFlexColumnRenderer': {
              'text': {
                'runs': [
                  {
                    'text': id,
                    'navigationEndpoint': {
                      'watchEndpoint': {'videoId': id},
                    },
                  },
                ],
              },
            },
          },
        ],
      },
    };
    final tracks = YtmInnerTubeParser.parseBrowseTracks({
      'contents': {
        'twoColumnBrowseResultsRenderer': {
          'secondaryContents': {
            'sectionListRenderer': {
              'contents': [
                {
                  'musicPlaylistShelfRenderer': {
                    'contents': [row('p1')],
                  },
                },
                {
                  'musicShelfRenderer': {
                    'contents': [row('suggest')],
                  },
                },
              ],
            },
          },
        },
      },
    });
    expect(tracks.map((t) => t.videoId), ['p1']);
  });
}
