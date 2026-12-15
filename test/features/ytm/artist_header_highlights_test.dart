import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/artist_highlights_provider.dart';

class _CapturedRequest {
  _CapturedRequest(this.options);
  final RequestOptions options;
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;
  final List<_CapturedRequest> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(_CapturedRequest(options));
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, dynamic> body, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

final _validCreds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid_value; SID=test_sid',
  sapisid: 'test_sapisid_value',
  savedAt: DateTime.utc(2026, 12, 15),
);

Map<String, dynamic> _artistHeaderResponse({
  String? monthlyAudience = '6.6M monthly audience',
  bool includeSubscription = true,
  bool subscribed = false,
  String? subscriberCount = '2.94M',
}) {
  return {
    'header': {
      'musicImmersiveHeaderRenderer': {
        'title': {
          'runs': [
            {'text': 'Hoshimachi Suisei'},
          ],
        },
        if (monthlyAudience != null)
          'monthlyListenerCount': {
            'runs': [
              {'text': monthlyAudience},
            ],
          },
        if (includeSubscription)
          'subscriptionButton': {
            'subscribeButtonRenderer': {
              'channelId': 'UC5CwaMl1eIgY8h02uZw7u8A',
              'subscribed': subscribed,
              if (subscriberCount != null)
                'shortSubscriberCountText': {
                  'runs': [
                    {'text': subscriberCount},
                  ],
                },
            },
          },
        'playButton': {
          'buttonRenderer': {
            'navigationEndpoint': {
              'watchEndpoint': {'videoId': 'v1', 'playlistId': 'RDAMVM1'},
            },
          },
        },
        'startRadioButton': {
          'buttonRenderer': {
            'navigationEndpoint': {
              'watchPlaylistEndpoint': {'playlistId': 'RDEM_mix'},
            },
          },
        },
      },
    },
    'contents': {
      'singleColumnBrowseResultsRenderer': {'tabs': []},
    },
  };
}

Map<String, dynamic> _highlightsResponse(List<dynamic> items) {
  return {
    'contents': {
      'singleColumnBrowseResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'itemSectionRenderer': {
                        'contents': [
                          {
                            'elementRenderer': {
                              'newElement': {
                                'type': {
                                  'componentType': {
                                    'model': {
                                      'musicListItemCarouselModel': {
                                        'items': items,
                                      },
                                    },
                                  },
                                },
                              },
                            },
                          },
                        ],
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
}

Map<String, dynamic> _highlightItem({
  Object? title = const {'content': 'New Single'},
  Object? subtitle = const {'content': 'Single • 2026'},
  String? browseId = 'MPREb_album1',
  String? params,
  String? pageType = 'MUSIC_PAGE_TYPE_ALBUM',
  String? thumbUrl = 'https://lh3.googleusercontent.com/abc=w120-h120',
}) {
  return {
    'title': ?title,
    'subtitle': ?subtitle,
    if (thumbUrl != null)
      'thumbnail': {
        'image': {
          'sources': [
            {'url': thumbUrl, 'width': 120, 'height': 120},
          ],
        },
      },
    'onTap': {
      'innertubeCommand': {
        'browseEndpoint': {
          'browseId': ?browseId,
          'params': ?params,
          if (pageType != null)
            'browseEndpointContextSupportedConfigs': {
              'browseEndpointContextMusicConfig': {'pageType': pageType},
            },
        },
      },
    },
  };
}

void main() {
  group('parseArtistPage (月間視聴者数・登録情報)', () {
    test('見出しから月間視聴者数・登録情報を取り出せる', () {
      final page = YtmInnerTubeParser.parseArtistPage(
        _artistHeaderResponse(subscribed: true),
      );
      expect(page.name, 'Hoshimachi Suisei');
      expect(page.monthlyAudienceText, '6.6M monthly audience');
      expect(
        page.subscription,
        const YtmArtistSubscription(
          channelId: 'UC5CwaMl1eIgY8h02uZw7u8A',
          subscribed: true,
          subscriberCountText: '2.94M',
        ),
      );
      expect(page.shuffle?.playlistId, 'RDAMVM1');
      expect(page.radio?.playlistId, 'RDEM_mix');
    });

    test('月間視聴者数・登録ボタンが無い場合は null になる', () {
      final page = YtmInnerTubeParser.parseArtistPage(
        _artistHeaderResponse(
          monthlyAudience: null,
          includeSubscription: false,
        ),
      );
      expect(page.monthlyAudienceText, isNull);
      expect(page.subscription, isNull);
    });
  });

  group('parseArtistHighlights (IOS_MUSIC 新曲カード)', () {
    test('アルバム・プレイリストのみ抽出し、それ以外と壊れた項目を捨てる', () {
      final json = _highlightsResponse([
        _highlightItem(
          title: {'content': 'Shinsei Mokuroku'},
          subtitle: {'content': '最新リリース • アルバム'},
          browseId: 'MPREb_1',
          params: 'p1',
          pageType: 'MUSIC_PAGE_TYPE_ALBUM',
        ),
        _highlightItem(
          title: 'Top Playlist',
          subtitle: 'プレイリスト',
          browseId: 'VLPL_1',
          pageType: 'MUSIC_PAGE_TYPE_PLAYLIST',
        ),
        // 重複 browseId は捨てる
        _highlightItem(
          title: 'Duplicate Album',
          browseId: 'MPREb_1',
          pageType: 'MUSIC_PAGE_TYPE_ALBUM',
        ),
        // アーティストなど対象外の pageType は捨てる
        _highlightItem(
          title: 'Other Artist',
          browseId: 'UC_other',
          pageType: 'MUSIC_PAGE_TYPE_ARTIST',
        ),
        // pageType 無しは捨てる
        _highlightItem(
          title: 'Unknown Type',
          browseId: 'MPREb_no_type',
          pageType: null,
        ),
        // タイトル無しは捨てる
        _highlightItem(
          title: null,
          browseId: 'MPREb_no_title',
          pageType: 'MUSIC_PAGE_TYPE_ALBUM',
        ),
        // browseId 無しは捨てる
        _highlightItem(
          title: 'No BrowseId',
          browseId: null,
          pageType: 'MUSIC_PAGE_TYPE_ALBUM',
        ),
        // 壊れた要素
        'broken-entry',
      ]);

      final items = YtmInnerTubeParser.parseArtistHighlights(json);
      expect(items, hasLength(2));
      expect(items[0].title, 'Shinsei Mokuroku');
      expect(items[0].subtitle, '最新リリース • アルバム');
      expect(items[0].browseId, 'MPREb_1');
      expect(items[0].browseParams, 'p1');
      expect(items[0].itemType, YtmItemType.album);
      expect(
        items[0].thumbnailUrl,
        'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
      );
      expect(items[1].title, 'Top Playlist');
      expect(items[1].browseId, 'VLPL_1');
      expect(items[1].itemType, YtmItemType.playlist);
    });
  });

  group('YtmInnerTubeClient.setArtistSubscription', () {
    test('未ログイン時は通信せず YtmAuthRequiredException を投げる', () async {
      final adapter = _StubAdapter((_) async => _jsonResponse({}));
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => null,
      );

      await expectLater(
        client.setArtistSubscription('UC123', subscribed: true),
        throwsA(isA<YtmAuthRequiredException>()),
      );
      expect(adapter.requests, isEmpty);
    });

    test('登録・解除で正しいエンドポイントと本文を送り、確認アクションで成功する', () async {
      final adapter = _StubAdapter((options) async {
        final isSubscribe = options.path.contains('subscription/subscribe');
        return _jsonResponse({
          'actions': [
            if (isSubscribe)
              {
                'updateSubscribeButtonAction': {'subscribed': true},
              }
            else
              {
                'updateSubscribeButtonCommand': {'subscribed': false},
              },
          ],
        });
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => _validCreds,
      );

      await client.setArtistSubscription('UC123', subscribed: true);
      await client.setArtistSubscription('UC123', subscribed: false);

      expect(adapter.requests, hasLength(2));
      expect(
        adapter.requests[0].options.path,
        contains('youtubei/v1/subscription/subscribe'),
      );
      expect((adapter.requests[0].options.data as Map)['channelIds'], [
        'UC123',
      ]);
      expect(
        adapter.requests[1].options.path,
        contains('youtubei/v1/subscription/unsubscribe'),
      );
      expect((adapter.requests[1].options.data as Map)['channelIds'], [
        'UC123',
      ]);
    });

    test('HTTP 200 でも確認アクションが無い／値が違う／error がある場合は失敗する', () async {
      final responses = <Map<String, dynamic>>[
        const {},
        {
          'actions': [
            {
              'updateSubscribeButtonAction': {'subscribed': false},
            },
          ],
        },
        {
          'error': {'code': 403, 'message': 'denied'},
          'actions': [
            {
              'updateSubscribeButtonAction': {'subscribed': true},
            },
          ],
        },
      ];
      var i = 0;
      final adapter = _StubAdapter((_) async => _jsonResponse(responses[i++]));
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => _validCreds,
      );

      for (var k = 0; k < responses.length; k++) {
        await expectLater(
          client.setArtistSubscription('UC123', subscribed: true),
          throwsA(isA<YtmSubscriptionException>()),
        );
      }
    });
  });

  group('YtmInnerTubeClient.fetchArtistHighlights', () {
    test('IOS_MUSIC・匿名・10秒受信タイムアウトで送信する', () async {
      final adapter = _StubAdapter(
        (_) async => _jsonResponse(_highlightsResponse([_highlightItem()])),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => _validCreds,
      );

      final items = await client.fetchArtistHighlights('UC123');
      expect(items, hasLength(1));
      expect(adapter.requests, hasLength(1));

      final req = adapter.requests.single.options;
      expect(req.path, contains('music.youtube.com/youtubei/v1/browse'));
      expect(req.receiveTimeout, const Duration(seconds: 10));
      expect(req.headers['User-Agent'], YtmInnerTubeClient.iosMusicUserAgent);
      expect(req.headers['Authorization'], isNull);
      expect(req.headers['Cookie'], isNull);
      expect(req.headers['X-Goog-Visitor-Id'], isNull);

      final body = req.data as Map<String, dynamic>;
      final clientCtx =
          (body['context'] as Map)['client'] as Map<String, dynamic>;
      expect(clientCtx['clientName'], 'IOS_MUSIC');
      expect(
        clientCtx['clientVersion'],
        YtmInnerTubeClient.iosMusicClientVersion,
      );
      expect(clientCtx['hl'], 'ja');
      expect(clientCtx['gl'], 'JP');
      expect(clientCtx['visitorData'], isNull);
      expect(body['browseId'], 'UC123');
    });

    test('Web 版では問い合わせを送らず空を返す', () async {
      final adapter = _StubAdapter((_) async => _jsonResponse({}));
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(dio: dio, isWeb: true);

      final items = await client.fetchArtistHighlights('UC123');
      expect(items, isEmpty);
      expect(adapter.requests, isEmpty);
    });
  });

  group('ArtistHighlightsCache', () {
    test('10分以内は再取得せず、10分経過後は再取得する', () async {
      var now = DateTime.utc(2026, 12, 15, 12, 0, 0);
      var calls = 0;
      final fakeClient = _HighlightsOnlyClient((id) async {
        calls++;
        return [
          YtmArtistHighlight(
            title: 'Call $calls',
            browseId: 'MPREb_$calls',
            itemType: YtmItemType.album,
          ),
        ];
      });
      final cache = ArtistHighlightsCache(client: fakeClient, clock: () => now);

      final first = await cache.fetch('UC1');
      expect(first.single.title, 'Call 1');
      expect(calls, 1);

      now = now.add(const Duration(minutes: 9, seconds: 59));
      final second = await cache.fetch('UC1');
      expect(second.single.title, 'Call 1');
      expect(calls, 1);

      now = now.add(const Duration(seconds: 1));
      final third = await cache.fetch('UC1');
      expect(third.single.title, 'Call 2');
      expect(calls, 2);
    });

    test('空の結果は覚え、失敗は覚えない', () async {
      var now = DateTime.utc(2026, 12, 15, 12, 0, 0);
      var emptyCalls = 0;
      var failCalls = 0;
      final fakeClient = _HighlightsOnlyClient((id) async {
        if (id == 'UC_empty') {
          emptyCalls++;
          return const [];
        }
        failCalls++;
        if (failCalls == 1) {
          throw DioException(requestOptions: RequestOptions(path: '/browse'));
        }
        return const [
          YtmArtistHighlight(
            title: 'Recovered',
            browseId: 'MPREb_ok',
            itemType: YtmItemType.album,
          ),
        ];
      });
      final cache = ArtistHighlightsCache(client: fakeClient, clock: () => now);

      expect(await cache.fetch('UC_empty'), isEmpty);
      expect(await cache.fetch('UC_empty'), isEmpty);
      expect(emptyCalls, 1);

      expect(await cache.fetch('UC_fail'), isEmpty);
      expect(failCalls, 1);
      final recovered = await cache.fetch('UC_fail');
      expect(recovered.single.title, 'Recovered');
      expect(failCalls, 2);
    });

    test('同じキーの同時取得は 1 回の通信を共有する', () async {
      final completer = Completer<List<YtmArtistHighlight>>();
      var calls = 0;
      final fakeClient = _HighlightsOnlyClient((id) {
        calls++;
        return completer.future;
      });
      final cache = ArtistHighlightsCache(client: fakeClient);

      final f1 = cache.fetch('UC_shared');
      final f2 = cache.fetch('UC_shared');
      expect(calls, 1);

      completer.complete(const [
        YtmArtistHighlight(
          title: 'Shared',
          browseId: 'MPREb_s',
          itemType: YtmItemType.album,
        ),
      ]);

      final r1 = await f1;
      final r2 = await f2;
      expect(r1.single.title, 'Shared');
      expect(r2.single.title, 'Shared');
      expect(calls, 1);
    });
  });
}

class _HighlightsOnlyClient implements YtmApiClient {
  _HighlightsOnlyClient(this._onFetch);

  final Future<List<YtmArtistHighlight>> Function(String browseId) _onFetch;

  @override
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  }) => _onFetch(browseId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
