import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/duration_backfill_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feedback_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_shelf_section.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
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
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 16),
);

Map<String, dynamic> _libraryJsonResponse({bool pinned = true}) {
  return {
    'contents': {
      'singleColumnBrowseResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'header': {
                    'musicSideAlignedItemRenderer': {
                      'startItems': [
                        {
                          'sortFilterButtonRenderer': {
                            'menu': {
                              'musicMultiSelectMenuRenderer': {
                                'options': [
                                  {
                                    'musicMultiSelectMenuItemRenderer': {
                                      'title': {
                                        'runs': [
                                          {'text': '最近のアクティビティ'},
                                        ],
                                      },
                                      'selected': true,
                                      'selectedCommand': {
                                        'commandExecutorCommand': {
                                          'commands': [
                                            {
                                              'browseSectionListReloadEndpoint':
                                                  {
                                                    'continuation': {
                                                      'reloadContinuationData':
                                                          {
                                                            'continuation':
                                                                'CONT_RECENT',
                                                          },
                                                    },
                                                  },
                                            },
                                          ],
                                        },
                                      },
                                    },
                                  },
                                  {
                                    'musicMultiSelectMenuItemRenderer': {
                                      'title': {
                                        'runs': [
                                          {'text': '最近追加した順'},
                                        ],
                                      },
                                      'selected': false,
                                      'selectedCommand': {
                                        'browseSectionListReloadEndpoint': {
                                          'continuation': {
                                            'reloadContinuationData': {
                                              'continuation': 'CONT_ADDED',
                                            },
                                          },
                                        },
                                      },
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
                  'contents': [
                    {
                      'gridRenderer': {
                        'items': [
                          {
                            'musicTwoRowItemRenderer': {
                              'title': {
                                'runs': [
                                  {'text': 'Liked Music'},
                                ],
                              },
                              'subtitle': {
                                'runs': [
                                  {'text': '自動プレイリスト'},
                                ],
                              },
                              'navigationEndpoint': {
                                'browseEndpoint': {
                                  'browseId': 'VLLM',
                                  'browseEndpointContextSupportedConfigs': {
                                    'browseEndpointContextMusicConfig': {
                                      'pageType': 'MUSIC_PAGE_TYPE_PLAYLIST',
                                    },
                                  },
                                },
                              },
                              'menu': {
                                'menuRenderer': {
                                  'items': [
                                    {
                                      'toggleMenuServiceItemRenderer': {
                                        'defaultIcon': {
                                          'iconType': pinned
                                              ? 'KEEP_OFF'
                                              : 'KEEP',
                                        },
                                        'toggledIcon': {
                                          'iconType': pinned
                                              ? 'KEEP'
                                              : 'KEEP_OFF',
                                        },
                                        'defaultServiceEndpoint': {
                                          'feedbackEndpoint': {
                                            'feedbackToken': pinned
                                                ? 'TOK_UNPIN'
                                                : 'TOK_PIN',
                                          },
                                        },
                                        'toggledServiceEndpoint': {
                                          'feedbackEndpoint': {
                                            'feedbackToken': pinned
                                                ? 'TOK_PIN'
                                                : 'TOK_UNPIN',
                                          },
                                        },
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

class _TestAuthController extends AuthController {
  _TestAuthController(this._initial);
  final YtmAuthState _initial;

  @override
  YtmAuthState build() => _initial;

  void set(YtmAuthState next) => state = next;
}

class _TestPlayerController extends PlayerController {
  _TestPlayerController({this.recent = const []});
  final List<YtmTrack> recent;
  final List<List<YtmTrack>> playedQueues = [];

  /// playTrack で渡されたキュー（曲 ID の並び）。
  final List<List<String>> playedTrackQueues = [];

  @override
  PlayerQueueState build() => PlayerQueueState(recentTracks: recent);

  @override
  Future<void> playTrack(
    YtmTrack track, {
    int startPositionMs = 0,
    List<YtmTrack>? queue,
    String? overrideStreamUrl,
    String? fallbackStreamUrl,
    bool fetchWatchNextContext = true,
    bool routeLiveToStation = true,
  }) async {
    // null（watch-next でキューを作り直す）は空と区別して記録する。
    playedTrackQueues.add(
      queue == null ? [_watchNextQueue] : [for (final t in queue) t.videoId],
    );
  }

  @override
  Future<void> playQueue(
    List<YtmTrack> tracks, {
    int initialIndex = 0,
    bool autoPlay = true,
  }) async {
    playedQueues.add(tracks);
  }

  @override
  Future<void> refreshPlaybackHistory({bool force = false}) async {}
}

class _TestDownloadController extends DownloadController {
  _TestDownloadController([this.initial = const DownloadsState()]);
  final DownloadsState initial;

  @override
  DownloadsState build() => initial;
}

class _FakeLibraryClient implements YtmApiClient {
  final List<({String browseId, String? continuation})> libraryPageCalls = [];
  final List<String> feedbackCalls = [];
  bool feedbackResult = true;
  YtmLibraryPage Function(String browseId, String? continuation)?
  onFetchLibraryPage;

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async {
    libraryPageCalls.add((browseId: browseId, continuation: continuation));
    if (onFetchLibraryPage != null) {
      return onFetchLibraryPage!(browseId, continuation);
    }
    return const YtmLibraryPage(
      items: [
        YtmTrack(
          videoId: '',
          title: 'Zeta Playlist',
          artist: '',
          browseId: 'VLPL_Z',
          itemType: YtmItemType.playlist,
          pinFeedbackToken: 'PIN_Z',
          unpinFeedbackToken: 'UNPIN_Z',
        ),
        YtmTrack(
          videoId: '',
          title: 'Alpha Playlist',
          artist: '',
          browseId: 'VLPL_A',
          itemType: YtmItemType.playlist,
          isPinned: true,
          pinFeedbackToken: 'PIN_A',
          unpinFeedbackToken: 'UNPIN_A',
        ),
      ],
      sortOptions: [
        YtmLibrarySortOption(
          label: '最近のアクティビティ',
          continuationToken: 'CONT_RECENT',
          isSelected: true,
        ),
        YtmLibrarySortOption(label: '最近追加した順', continuationToken: 'CONT_ADDED'),
      ],
    );
  }

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async {
    feedbackCalls.add(feedbackToken);
    return feedbackResult;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  _singleTrackQueueTests();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('parseLibraryPage とピン留めトークン抽出', () {
    test('ソート選択肢と KEEP / KEEP_OFF ピン状態・トークンを抽出できる', () {
      final pagePinned = YtmInnerTubeParser.parseLibraryPage(
        _libraryJsonResponse(pinned: true),
      );
      expect(pagePinned.sortOptions, hasLength(2));
      expect(pagePinned.sortOptions[0].label, '最近のアクティビティ');
      expect(pagePinned.sortOptions[0].continuationToken, 'CONT_RECENT');
      expect(pagePinned.sortOptions[0].isSelected, isTrue);
      expect(pagePinned.sortOptions[1].label, '最近追加した順');
      expect(pagePinned.sortOptions[1].continuationToken, 'CONT_ADDED');

      expect(pagePinned.items, hasLength(1));
      final item = pagePinned.items.single;
      expect(item.title, 'Liked Music');
      expect(item.isPinned, isTrue);
      expect(item.pinFeedbackToken, 'TOK_PIN');
      expect(item.unpinFeedbackToken, 'TOK_UNPIN');

      final pageUnpinned = YtmInnerTubeParser.parseLibraryPage(
        _libraryJsonResponse(pinned: false),
      );
      final unpinnedItem = pageUnpinned.items.single;
      expect(unpinnedItem.isPinned, isFalse);
      expect(unpinnedItem.pinFeedbackToken, 'TOK_PIN');
      expect(unpinnedItem.unpinFeedbackToken, 'TOK_UNPIN');
    });
  });

  group('YtmInnerTubeClient.sendFeedback / fetchLibraryPage', () {
    test('未ログイン時は sendFeedback を送らず YtmAuthRequiredException を投げる', () async {
      final adapter = _StubAdapter((_) async => _jsonResponse({}));
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => null,
      );

      await expectLater(
        client.sendFeedback('TOK_PIN'),
        throwsA(isA<YtmAuthRequiredException>()),
      );
      expect(adapter.requests, isEmpty);
    });

    test('sendFeedback は feedbackTokens を送り isProcessed で成否を判定する', () async {
      var call = 0;
      final adapter = _StubAdapter((options) async {
        call++;
        if (call == 1) {
          return _jsonResponse({
            'feedbackResponses': [
              {'isProcessed': true},
            ],
          });
        }
        return _jsonResponse({'feedbackResponses': []});
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => _validCreds,
      );

      expect(await client.sendFeedback('TOK_PIN'), isTrue);
      expect(await client.sendFeedback('TOK_PIN'), isFalse);
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests[0].path, contains('youtubei/v1/feedback'));
      expect((adapter.requests[0].data as Map)['feedbackTokens'], ['TOK_PIN']);
    });
  });

  group('YtmInnerTubeClient.setCollectionSavedToLibrary', () {
    test('like/like・like/removelike に playlistId を送り、失敗の応答は例外にする', () async {
      var fail = false;
      final adapter = _StubAdapter((options) async {
        if (fail) {
          return _jsonResponse({
            'error': {'code': 400},
          });
        }
        return _jsonResponse({'responseContext': <String, dynamic>{}});
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => _validCreds,
      );

      await client.setCollectionSavedToLibrary('VLPL_MY', saved: true);
      await client.setCollectionSavedToLibrary('OLAK5uy_x', saved: false);
      expect(adapter.requests[0].path, contains('like/like'));
      expect(adapter.requests[1].path, contains('like/removelike'));
      Map<String, dynamic> bodyOf(RequestOptions o) => o.data is String
          ? jsonDecode(o.data as String) as Map<String, dynamic>
          : Map<String, dynamic>.from(o.data as Map);
      expect(bodyOf(adapter.requests[0])['target'], {'playlistId': 'PL_MY'});
      expect(bodyOf(adapter.requests[1])['target'], {
        'playlistId': 'OLAK5uy_x',
      });

      fail = true;
      await expectLater(
        client.setCollectionSavedToLibrary('VLPL_MY', saved: true),
        throwsA(isA<YtmPlaylistException>()),
      );
    });
  });

  group('YtmQuickAccessPinsNotifier YTM 同期', () {
    test('サーバーのピン状態を同期し、togglePin 失敗時はロールバックする', () async {
      final fakeClient = _FakeLibraryClient();
      final container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
          authControllerProvider.overrideWith(
            () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(ytmQuickAccessPinsProvider.future);

      const pinnedItem = YtmTrack(
        videoId: '',
        title: 'Pinned Album',
        artist: '',
        browseId: 'MPREb_1',
        itemType: YtmItemType.album,
        isPinned: true,
        pinFeedbackToken: 'PIN_1',
        unpinFeedbackToken: 'UNPIN_1',
      );
      await container
          .read(ytmQuickAccessPinsProvider.notifier)
          .syncFromRemoteItems([pinnedItem]);

      expect(
        container.read(ytmQuickAccessPinsProvider).asData?.value,
        hasLength(1),
      );

      // 失敗時はロールバックしてピン止め状態を維持する
      fakeClient.feedbackResult = false;
      final afterFail = await container
          .read(ytmQuickAccessPinsProvider.notifier)
          .togglePin(pinnedItem);
      expect(afterFail, isTrue);
      expect(fakeClient.feedbackCalls, ['UNPIN_1']);
      expect(
        container.read(ytmQuickAccessPinsProvider).asData?.value,
        hasLength(1),
      );

      // 成功時は解除される
      fakeClient.feedbackResult = true;
      final afterOk = await container
          .read(ytmQuickAccessPinsProvider.notifier)
          .togglePin(pinnedItem);
      expect(afterOk, isFalse);
      expect(fakeClient.feedbackCalls, ['UNPIN_1', 'UNPIN_1']);
      expect(container.read(ytmQuickAccessPinsProvider).asData?.value, isEmpty);
    });

    test('異なる順や部分応答の同期を繰り返しても既存ピンの順を保ち、その場で更新する', () async {
      final fakeClient = _FakeLibraryClient();
      final container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
          authControllerProvider.overrideWith(
            () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(ytmQuickAccessPinsProvider.future);
      final notifier = container.read(ytmQuickAccessPinsProvider.notifier);

      YtmTrack pinSong(
        String id, {
        bool isPinned = true,
        String? artworkUrl,
        String? unpinToken,
      }) => YtmTrack(
        videoId: id,
        title: 'Song $id',
        artist: 'Artist',
        artworkUrl: artworkUrl,
        isPinned: isPinned,
        pinFeedbackToken: 'PIN_$id',
        unpinFeedbackToken: unpinToken ?? 'UNPIN_$id',
      );

      List<String> pinIds() => [
        for (final t
            in container.read(ytmQuickAccessPinsProvider).asData!.value)
          t.videoId,
      ];

      // 初回同期（ホーム）
      await notifier.syncFromRemoteItems([
        pinSong('a'),
        pinSong('b'),
        pinSong('c'),
        pinSong('d'),
      ]);
      expect(pinIds(), ['a', 'b', 'c', 'd']);

      // 2番目と4番目が入れ替わった応答（ライブラリ）でも順序を保ち、項目情報は更新する
      await notifier.syncFromRemoteItems([
        pinSong('a'),
        pinSong('d', artworkUrl: 'https://img/d2', unpinToken: 'UNPIN_D2'),
        pinSong('c'),
        pinSong('b', artworkUrl: 'https://img/b2', unpinToken: 'UNPIN_B2'),
      ]);
      expect(pinIds(), ['a', 'b', 'c', 'd']);
      final updated = container.read(ytmQuickAccessPinsProvider).asData!.value;
      expect(updated[1].artworkUrl, 'https://img/b2');
      expect(updated[1].unpinFeedbackToken, 'UNPIN_B2');
      expect(updated[3].artworkUrl, 'https://img/d2');
      expect(updated[3].unpinFeedbackToken, 'UNPIN_D2');

      // 部分応答でも順序を変えない
      await notifier.syncFromRemoteItems([pinSong('d'), pinSong('b')]);
      expect(pinIds(), ['a', 'b', 'c', 'd']);

      // 新規ピンは末尾へ追加し、解除されたピンは除いて残りの順を保つ
      await notifier.syncFromRemoteItems([
        pinSong('c'),
        pinSong('e'),
        pinSong('a'),
        pinSong('b', isPinned: false),
      ]);
      expect(pinIds(), ['a', 'c', 'd', 'e']);

      // 続く別順の応答でも新しい並びが保たれる
      await notifier.syncFromRemoteItems([
        pinSong('e'),
        pinSong('a'),
        pinSong('d'),
        pinSong('c'),
      ]);
      expect(pinIds(), ['a', 'c', 'd', 'e']);
    });

    test('同一応答に同じキーのピン止めと解除が混在しても削除せず位置を保つ', () async {
      final fakeClient = _FakeLibraryClient();
      final container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
          authControllerProvider.overrideWith(
            () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(ytmQuickAccessPinsProvider.future);
      final notifier = container.read(ytmQuickAccessPinsProvider.notifier);

      YtmTrack pinSong(String id, {bool isPinned = true, String? artworkUrl}) =>
          YtmTrack(
            videoId: id,
            title: 'Song $id',
            artist: 'Artist',
            artworkUrl: artworkUrl,
            isPinned: isPinned,
            pinFeedbackToken: 'PIN_$id',
            unpinFeedbackToken: 'UNPIN_$id',
          );

      await notifier.syncFromRemoteItems([
        pinSong('a'),
        pinSong('b'),
        pinSong('c'),
      ]);

      await notifier.syncFromRemoteItems([
        pinSong('b', isPinned: false),
        pinSong('b', isPinned: true, artworkUrl: 'https://img/b_keep'),
      ]);
      final pins = container.read(ytmQuickAccessPinsProvider).asData!.value;
      expect(pins.map((t) => t.videoId).toList(), ['a', 'b', 'c']);
      expect(pins[1].artworkUrl, 'https://img/b_keep');
    });

    test('上限9件時の部分応答で新規ピンを受けると未確認ピンを優先して押し出し確認済み順を保つ', () async {
      final fakeClient = _FakeLibraryClient();
      final container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
          authControllerProvider.overrideWith(
            () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(ytmQuickAccessPinsProvider.future);
      final notifier = container.read(ytmQuickAccessPinsProvider.notifier);

      YtmTrack serverPin(String id) => YtmTrack(
        videoId: id,
        title: 'Song $id',
        artist: 'Artist',
        isPinned: true,
        pinFeedbackToken: 'PIN_$id',
        unpinFeedbackToken: 'UNPIN_$id',
      );

      List<String> pinIds() => [
        for (final t
            in container.read(ytmQuickAccessPinsProvider).asData!.value)
          t.videoId,
      ];

      // サーバー確認済みの 8 件を同期
      await notifier.syncFromRemoteItems([
        for (var i = 1; i <= 8; i++) serverPin('p$i'),
      ]);
      // 端末のみの未確認ピンを 1 件追加して上限 9 件にする
      await notifier.togglePin(
        const YtmTrack(videoId: 'local_only', title: 'Local', artist: 'Artist'),
      );
      expect(pinIds(), [
        'p1',
        'p2',
        'p3',
        'p4',
        'p5',
        'p6',
        'p7',
        'p8',
        'local_only',
      ]);

      // 部分応答で新規ピン x だけが届く → p1 ではなく local_only が押し出される
      await notifier.syncFromRemoteItems([serverPin('x')]);
      expect(pinIds(), ['p1', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'x']);

      // 続く逆順の全体応答でも確認済みピンの順序は崩れない
      await notifier.syncFromRemoteItems([
        serverPin('x'),
        for (var i = 8; i >= 1; i--) serverPin('p$i'),
      ]);
      expect(pinIds(), ['p1', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'x']);

      // 9件すべてが今回の応答で確認済みなら、10件目は追加せず上限9件・既存順を保つ
      await notifier.syncFromRemoteItems([
        for (var i = 1; i <= 8; i++) serverPin('p$i'),
        serverPin('x'),
        serverPin('y'),
      ]);
      expect(pinIds(), ['p1', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'x']);
    });
  });

  group('ピンの尺掃除', () {
    const polluted = YtmTrack(
      videoId: 'pin_a',
      title: 'Pin A',
      artist: 'X',
      durationSeconds: 450,
    );
    const unmatched = YtmTrack(
      videoId: 'pin_b',
      title: 'Pin B',
      artist: 'X',
      durationSeconds: 200,
    );

    Future<void> saveRecord(
      InMemoryOfflineMediaStore store, {
      int seconds = 150,
    }) {
      return store.saveTrack(
        record: DownloadedTrackRecord(
          track: polluted.copyWith(durationSeconds: seconds),
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
    }

    ProviderContainer makeContainer(
      InMemoryOfflineMediaStore store, {
      _TestAuthController? auth,
    }) {
      final container = ProviderContainer(
        overrides: [
          offlineMediaStoreProvider.overrideWithValue(store),
          authControllerProvider.overrideWith(
            () => auth ?? _TestAuthController(const YtmAuthState()),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    Future<List<dynamic>> savedPins(String scope) async {
      final prefs = await SharedPreferences.getInstance();
      return jsonDecode(prefs.getString('ytm_quick_access_pins_v1_$scope')!)
          as List;
    }

    test('読み込み時に記録と照合できるピンだけ掃除して保存し直す', () async {
      final store = InMemoryOfflineMediaStore();
      await saveRecord(store);
      SharedPreferences.setMockInitialValues({
        'ytm_quick_access_pins_v1_guest': jsonEncode([
          polluted.toJson(),
          unmatched.toJson(),
        ]),
      });
      final container = makeContainer(store);
      final pins = await container.read(ytmQuickAccessPinsProvider.future);
      expect(pins.map((t) => t.durationSeconds), [150, 200]);
      final saved = await savedPins('guest');
      expect((saved.first as Map)['durationSeconds'], 150);
      expect(
        container.read(durationBackfillPriorityProvider.notifier).priorityIds,
        contains('pin_a'),
      );
    });

    test('アカウント切替後の読み込みでも掃除する', () async {
      final store = InMemoryOfflineMediaStore();
      await saveRecord(store);
      final signedScope = YtmAuthState(credentials: _validCreds).feedCacheScope;
      SharedPreferences.setMockInitialValues({
        'ytm_quick_access_pins_v1_guest': jsonEncode([unmatched.toJson()]),
        'ytm_quick_access_pins_v1_$signedScope': jsonEncode([
          polluted.toJson(),
        ]),
      });
      final auth = _TestAuthController(const YtmAuthState());
      final container = makeContainer(store, auth: auth);
      await container.read(ytmQuickAccessPinsProvider.future);
      auth.set(YtmAuthState(credentials: _validCreds));
      final pins = await container.read(ytmQuickAccessPinsProvider.future);
      expect(pins.single.durationSeconds, 150);
      final saved = await savedPins(signedScope);
      expect((saved.first as Map)['durationSeconds'], 150);
    });

    test('サーバー同期とピン追加でも保存前に掃除する', () async {
      final store = InMemoryOfflineMediaStore();
      await saveRecord(store);
      SharedPreferences.setMockInitialValues({});
      final auth = _TestAuthController(YtmAuthState(credentials: _validCreds));
      final container = makeContainer(store, auth: auth);
      await container.read(ytmQuickAccessPinsProvider.future);
      await container
          .read(ytmQuickAccessPinsProvider.notifier)
          .syncFromRemoteItems([polluted.copyWith(isPinned: true)]);
      var pins = container.read(ytmQuickAccessPinsProvider).asData!.value;
      expect(pins.single.durationSeconds, 150);

      await container
          .read(ytmQuickAccessPinsProvider.notifier)
          .togglePin(polluted);
      await container
          .read(ytmQuickAccessPinsProvider.notifier)
          .togglePin(polluted);
      pins = container.read(ytmQuickAccessPinsProvider).asData!.value;
      expect(pins.single.durationSeconds, 150);
    });

    test('記録が増えた通知でピンを掃除し直す', () async {
      final store = InMemoryOfflineMediaStore();
      SharedPreferences.setMockInitialValues({
        'ytm_quick_access_pins_v1_guest': jsonEncode([polluted.toJson()]),
      });
      final container = makeContainer(store);
      var pins = await container.read(ytmQuickAccessPinsProvider.future);
      expect(pins.single.durationSeconds, 450);

      await saveRecord(store);
      container.read(downloadedRecordsRevisionProvider.notifier).bump();
      for (var i = 0; i < 50; i++) {
        pins = container.read(ytmQuickAccessPinsProvider).asData!.value;
        if (pins.single.durationSeconds == 150) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      pins = container.read(ytmQuickAccessPinsProvider).asData!.value;
      expect(pins.single.durationSeconds, 150);
      final saved = await savedPins('guest');
      expect((saved.first as Map)['durationSeconds'], 150);
    });
  });

  group('LibraryScreen 再構成', () {
    testWidgets('タグ並び・未選択トグル・ソートドロップダウン・ヘッダー履歴遷移・不要セクション削除を確認', (tester) async {
      final fakeClient = _FakeLibraryClient();
      final container = ProviderScope(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
          authControllerProvider.overrideWith(
            () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
          ),
          playerControllerProvider.overrideWith(
            () => _TestPlayerController(
              recent: const [
                YtmTrack(
                  videoId: 'v_hist',
                  title: 'History Track',
                  artist: 'Artist H',
                ),
              ],
            ),
          ),
          downloadControllerProvider.overrideWith(_TestDownloadController.new),
          playerOverlayControllerProvider.overrideWithValue(
            PlayerOverlayController(),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const LibraryScreen(),
        ),
      );

      await tester.pumpWidget(container);
      await tester.pumpAndSettle();

      // 不要セクションが削除されている
      expect(find.text('すべて'), findsNothing);
      expect(find.text('コレクション'), findsNothing);
      expect(find.text('ローカル検証・歌詞ツール'), findsNothing);
      expect(find.text('YouTube Music の高評価した曲'), findsNothing);
      expect(find.text('いいねした曲'), findsNothing);
      expect(find.text('最近再生した曲'), findsNothing);

      // 6 つのタグが指定順で存在する
      const expectedKeys = [
        'library_filter_downloads',
        'library_filter_playlists',
        'library_filter_songs',
        'library_filter_albums',
        'library_filter_artists',
        'library_filter_profiles',
      ];
      double? prevX;
      for (final k in expectedKeys) {
        final finder = find.byKey(Key(k));
        expect(finder, findsOneWidget);
        // U1: タップ領域は高さ 44 以上
        final target = find.ancestor(
          of: finder,
          matching: find.byType(MinTapTarget),
        );
        expect(
          tester.getSize(target).height,
          greaterThanOrEqualTo(kMinTapTarget - 0.5),
          reason: k,
        );
        final x = tester.getTopLeft(finder).dx;
        if (prevX != null) expect(x, greaterThan(prevX));
        prevX = x;
      }

      // プレイリストタグ選択→再タップで未選択へ戻る
      await tester.tap(find.byKey(const Key('library_filter_playlists')));
      await tester.pumpAndSettle();
      expect(
        fakeClient.libraryPageCalls.last.browseId,
        'FEmusic_liked_playlists',
      );

      await tester.tap(find.byKey(const Key('library_filter_playlists')));
      await tester.pumpAndSettle();
      expect(
        fakeClient.libraryPageCalls.last.browseId,
        'FEmusic_library_landing',
      );

      // ソートドロップダウンでサーバーソート選択
      await tester.tap(find.byKey(const Key('library_sort_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('最近追加した順'));
      await tester.pumpAndSettle();
      expect(fakeClient.libraryPageCalls.last.continuation, 'CONT_ADDED');

      // ヘッダーの履歴アイコンから履歴画面へ移動
      await tester.tap(find.byKey(const Key('library_history_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_history_list')), findsOneWidget);
      expect(find.text('History Track'), findsOneWidget);
    });

    testWidgets('リスト表示のアーティストアイコンだけ半径26で丸い', (tester) async {
      final fakeClient = _FakeLibraryClient()
        ..onFetchLibraryPage = (browseId, continuation) => const YtmLibraryPage(
          items: [
            YtmTrack(
              videoId: '',
              title: 'Singer',
              artist: '',
              browseId: 'UCsinger',
              itemType: YtmItemType.artist,
            ),
            YtmTrack(
              videoId: '',
              title: 'Big Album',
              artist: 'Band',
              browseId: 'MPREb_album',
              itemType: YtmItemType.album,
            ),
          ],
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
            authControllerProvider.overrideWith(
              () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
            ),
            playerControllerProvider.overrideWith(_TestPlayerController.new),
            downloadControllerProvider.overrideWith(
              _TestDownloadController.new,
            ),
            playerOverlayControllerProvider.overrideWithValue(
              PlayerOverlayController(),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const LibraryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Singer'), findsOneWidget);
      expect(find.text('Big Album'), findsOneWidget);
      final artworks = tester
          .widgetList<YtmArtwork>(find.byType(YtmArtwork))
          .where((a) => a.size == 52)
          .toList();
      expect(artworks, hasLength(2));
      expect(
        artworks.first.borderRadius,
        BorderRadius.circular(26),
        reason: 'アーティストは 52÷2=26 で円形',
      );
      expect(artworks.last.borderRadius, BorderRadius.circular(8));
    });

    testWidgets('ダウンロード画面は手動キューと手動失敗を出し、スマート・歌詞失敗は出さない', (tester) async {
      YtmTrack tr(String id, String title) =>
          YtmTrack(videoId: id, title: title, artist: 'A');
      final downloads = DownloadsState(
        isLoaded: true,
        smartSettings: const SmartDownloadSettings(bannerDismissed: true),
        activeTasks: {
          'manual_fail': DownloadProgress(
            track: tr('manual_fail', 'Manual Fail'),
            status: DownloadTaskStatus.failed,
            priority: DownloadPriority.manual,
          ),
          'smart_fail': DownloadProgress(
            track: tr('smart_fail', 'Smart Fail'),
            status: DownloadTaskStatus.failed,
            priority: DownloadPriority.smart,
          ),
          'manual_busy': DownloadProgress(
            track: tr('manual_busy', 'Manual Busy'),
            status: DownloadTaskStatus.downloading,
            priority: DownloadPriority.manual,
            progress: 0.5,
          ),
        },
        lyricsTasks: {
          'lyrics_fail': LyricsDownloadTask(
            track: tr('lyrics_fail', 'Lyrics Fail'),
            status: LyricsTaskStatus.failed,
          ),
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ytmInnerTubeClientProvider.overrideWithValue(_FakeLibraryClient()),
            authControllerProvider.overrideWith(
              () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
            ),
            playerControllerProvider.overrideWith(_TestPlayerController.new),
            downloadControllerProvider.overrideWith(
              () => _TestDownloadController(downloads),
            ),
            playerOverlayControllerProvider.overrideWithValue(
              PlayerOverlayController(),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const LibraryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library_filter_downloads')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('download_failed_manual_fail')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('download_retry_manual_fail')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('download_failed_smart_fail')), findsNothing);
      expect(find.textContaining('Smart Fail'), findsNothing);
      expect(find.textContaining('Lyrics Fail'), findsNothing);
      // 手動の実行中は曲ごとの行で見える
      expect(
        find.byKey(const Key('download_queue_manual_busy')),
        findsOneWidget,
      );
      expect(find.textContaining('Manual Busy'), findsOneWidget);
    });
    testWidgets('ダウンロード画面のキュー要約は手動行とスマート合計1行で空表示と併存する', (tester) async {
      YtmTrack tr(String id, String title) =>
          YtmTrack(videoId: id, title: title, artist: 'A');
      DownloadProgress task(
        String id,
        String title,
        DownloadTaskStatus status,
        DownloadPriority priority,
        int sequence, {
        double progress = 0,
      }) => DownloadProgress(
        track: tr(id, title),
        status: status,
        priority: priority,
        sequence: sequence,
        progress: progress,
      );
      final downloads = DownloadsState(
        isLoaded: true,
        smartSettings: const SmartDownloadSettings(bannerDismissed: true),
        activeTasks: {
          'manual_running': task(
            'manual_running',
            'Manual Running',
            DownloadTaskStatus.downloading,
            DownloadPriority.manual,
            1,
            progress: 0.5,
          ),
          'single_wait': task(
            'single_wait',
            'Single Wait',
            DownloadTaskStatus.queued,
            DownloadPriority.singleManual,
            2,
          ),
          'collection_wait': task(
            'collection_wait',
            'Collection Wait',
            DownloadTaskStatus.queued,
            DownloadPriority.manual,
            3,
          ),
          'smart_wait_1': task(
            'smart_wait_1',
            'Smart Wait One',
            DownloadTaskStatus.queued,
            DownloadPriority.smart,
            4,
          ),
          'smart_wait_2': task(
            'smart_wait_2',
            'Smart Wait Two',
            DownloadTaskStatus.queued,
            DownloadPriority.smart,
            5,
          ),
          'manual_fail': task(
            'manual_fail',
            'Manual Fail',
            DownloadTaskStatus.failed,
            DownloadPriority.singleManual,
            6,
          ),
        },
        lyricsTasks: {
          'lyrics_wait': LyricsDownloadTask(
            track: tr('lyrics_wait', 'Lyrics Wait'),
            status: LyricsTaskStatus.queued,
          ),
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ytmInnerTubeClientProvider.overrideWithValue(_FakeLibraryClient()),
            authControllerProvider.overrideWith(
              () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
            ),
            playerControllerProvider.overrideWith(_TestPlayerController.new),
            downloadControllerProvider.overrideWith(
              () => _TestDownloadController(downloads),
            ),
            playerOverlayControllerProvider.overrideWithValue(
              PlayerOverlayController(),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const LibraryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library_filter_downloads')));
      await tester.pumpAndSettle();

      // 手動は曲ごとの行（実行中は進捗、待機中は順序つき）
      expect(
        find.byKey(const Key('download_queue_manual_running')),
        findsOneWidget,
      );
      expect(find.textContaining('Manual Running'), findsOneWidget);
      expect(find.textContaining('ダウンロード中'), findsWidgets);
      expect(
        find.byKey(const Key('download_queue_single_wait')),
        findsOneWidget,
      );
      expect(find.textContaining('待機中（1番目）'), findsOneWidget);
      expect(
        find.byKey(const Key('download_queue_collection_wait')),
        findsOneWidget,
      );
      expect(find.textContaining('待機中（2番目）'), findsOneWidget);
      // スマートは合計件数の1行だけ（曲名は出さない）
      expect(
        find.byKey(const Key('download_queue_smart_summary')),
        findsOneWidget,
      );
      expect(find.textContaining('スマートダウンロード 2曲'), findsOneWidget);
      expect(find.textContaining('Smart Wait'), findsNothing);
      // 歌詞タスクは含めない。手動失敗行は既存どおり
      expect(find.textContaining('Lyrics Wait'), findsNothing);
      expect(
        find.byKey(const Key('download_failed_manual_fail')),
        findsOneWidget,
      );
      // ダウンロード済みが無くても要約と空表示が併存する
      expect(find.textContaining('オフライン保存できます'), findsOneWidget);
    });
  });

  group('HomeScreen 3×3 クイックアクセス（26 枠補充＋サイコロタイル）', () {
    testWidgets('20 件の棚でも他棚から 26 件まで補充され、3 ページ目右下にサイコロタイルが表示される', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final speedDialItems = [
        for (var i = 1; i <= 20; i++)
          YtmTrack(videoId: 'v$i', title: 'Track $i', artist: 'Artist $i'),
      ];
      final extraItems = [
        for (var i = 21; i <= 30; i++)
          YtmTrack(videoId: 'v$i', title: 'Track $i', artist: 'Artist $i'),
      ];
      final player = _TestPlayerController();
      final fakeClient = _FakeHomeSpeedDialClient(
        shelves: [
          YtmShelf(title: 'もう一度聴く', items: speedDialItems),
          YtmShelf(title: 'あなたへのおすすめ', items: extraItems),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
            authControllerProvider.overrideWith(
              () => _TestAuthController(YtmAuthState(credentials: _validCreds)),
            ),
            playerControllerProvider.overrideWith(() => player),
            downloadControllerProvider.overrideWith(
              _TestDownloadController.new,
            ),
            playerOverlayControllerProvider.overrideWithValue(
              PlayerOverlayController(),
            ),
          ],
          child: MaterialApp(theme: ThemeData.dark(), home: const HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Page 1 -> Page 2 -> Page 3 へスワイプ
      final pager = find.descendant(
        of: find.byKey(const Key('home_speed_dial_section')),
        matching: find.byType(PageView),
      );
      expect(pager, findsOneWidget);

      await tester.drag(pager, const Offset(-350, 0));
      await tester.pumpAndSettle();
      await tester.drag(pager, const Offset(-350, 0));
      await tester.pumpAndSettle();

      // 3 ページ目は Track 19..26（8 枚）＋サイコロタイル（1 枚）＝ 9 枚満杯
      expect(find.text('Track 19'), findsOneWidget);
      expect(find.text('Track 26'), findsOneWidget);
      expect(find.byKey(const Key('home_speed_dial_dice')), findsOneWidget);

      await tester.tap(find.byKey(const Key('home_speed_dial_dice')));
      await tester.pumpAndSettle();
      expect(player.playedQueues, hasLength(1));
      expect(player.playedQueues.single, hasLength(26));
    });
  });
}

/// playTrack に queue: null（ミックスなど watch-next のキュー）が渡された印。
const _watchNextQueue = '<watch-next>';

/// 自分のミックス（`RDAMVM<videoId>`）を再生先に持つ曲。videoId は 11 文字。
YtmTrack _mixTrack(String id) => YtmTrack(
  videoId: id,
  title: 'Track $id',
  artist: 'Artist $id',
  playlistId: 'RDAMVM$id',
);

YtmTrack _homeTrack(String id) =>
    YtmTrack(videoId: id, title: 'Track $id', artist: 'Artist $id');

Future<_TestPlayerController> _pumpHome(
  WidgetTester tester, {
  required List<YtmShelf> shelves,
  List<YtmTrack> recent = const [],
  List<YtmTrack> moodTracks = const [],
  bool signedIn = true,
  _FakeHomeSpeedDialClient? client,
}) async {
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final player = _TestPlayerController(recent: recent);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ytmInnerTubeClientProvider.overrideWithValue(
          client ??
              _FakeHomeSpeedDialClient(
                shelves: shelves,
                moodTracks: moodTracks,
              ),
        ),
        authControllerProvider.overrideWith(
          () => _TestAuthController(
            YtmAuthState(credentials: signedIn ? _validCreds : null),
          ),
        ),
        playerControllerProvider.overrideWith(() => player),
        downloadControllerProvider.overrideWith(_TestDownloadController.new),
        playerOverlayControllerProvider.overrideWithValue(
          PlayerOverlayController(),
        ),
      ],
      child: MaterialApp(theme: ThemeData.dark(), home: const HomeScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

Finder _inShelf(String shelfTitle, String text) => find.descendant(
  of: find.byWidgetPredicate(
    (w) => w is YtmShelfSection && w.shelf.title == shelfTitle,
  ),
  matching: find.text(text),
);

/// 棚部品だけを組む（ホーム以外の画面と同じ既定の使い方を含む）。
Future<_TestPlayerController> _pumpShelf(
  WidgetTester tester,
  YtmShelfSection section,
) async {
  final player = _TestPlayerController();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerControllerProvider.overrideWith(() => player),
        downloadControllerProvider.overrideWith(_TestDownloadController.new),
        playerOverlayControllerProvider.overrideWithValue(
          PlayerOverlayController(),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(body: SingleChildScrollView(child: section)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

void _singleTrackQueueTests() {
  group('removal and "Not interested" on the home screen (#301)', () {
    const removeKey = Key('track_menu_remove_from_history');
    const notInterestedKey = Key('track_menu_not_interested');
    final shelves = [
      YtmShelf(
        title: 'もう一度聴く',
        items: [
          _homeTrack('q1').copyWith(notInterestedToken: 'NI_Q1'),
          _homeTrack('q2'),
          const YtmTrack(
            videoId: '',
            title: 'Quick Album',
            artist: 'A',
            browseId: 'MPREb_q',
            itemType: YtmItemType.album,
            notInterestedToken: 'NI_ALBUM',
          ),
        ],
      ),
      YtmShelf(
        title: 'あなたへのおすすめ',
        items: [_homeTrack('o1').copyWith(notInterestedToken: 'NI_O1')],
      ),
    ];
    final quick = find.byKey(const Key('home_speed_dial_section'));
    Finder inQuick(String text) =>
        find.descendant(of: quick, matching: find.text(text));

    Future<void> openMenu(WidgetTester tester, Finder item) async {
      await tester.longPress(item);
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (w) => w.key.toString().contains(RegExp('(track|collection)_menu_')),
        ),
        findsWidgets,
      );
    }

    testWidgets('quick access offers it only with a token, never removal', (
      tester,
    ) async {
      await _pumpHome(tester, shelves: shelves);
      await openMenu(tester, inQuick('Track q1'));
      expect(find.text('興味なし'), findsOneWidget);
      expect(find.byKey(removeKey), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await openMenu(tester, inQuick('Track q2'));
      expect(find.byKey(notInterestedKey), findsNothing);
    });

    testWidgets('marking a collection hides it', (tester) async {
      final client = _FakeHomeSpeedDialClient(shelves: shelves);
      await _pumpHome(tester, shelves: shelves, client: client);
      await openMenu(tester, inQuick('Quick Album'));
      await tester.tap(find.byKey(const Key('collection_menu_notInterested')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(inQuick('Quick Album'), findsNothing);
      expect(inQuick('Track q1'), findsOneWidget);
      expect(find.text('クイックアクセスに表示しないようにしました'), findsOneWidget);
      expect(client.feedbackBatches, [
        ['NI_ALBUM'],
      ]);
    });

    testWidgets('a refusal keeps the item and says so', (tester) async {
      final client = _FakeHomeSpeedDialClient(shelves: shelves)
        ..feedbackResult = false;
      await _pumpHome(tester, shelves: shelves, client: client);
      await openMenu(tester, inQuick('Track q1'));
      await tester.tap(find.byKey(notInterestedKey));
      await tester.pumpAndSettle();
      expect(inQuick('Track q1'), findsOneWidget);
      expect(find.text('「興味なし」にできませんでした'), findsOneWidget);
    });

    testWidgets('signed out and other shelves offer neither', (tester) async {
      await _pumpHome(tester, shelves: shelves, signedIn: false);
      await openMenu(tester, inQuick('Track q1'));
      expect(find.byKey(notInterestedKey), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await openMenu(tester, _inShelf('あなたへのおすすめ', 'Track o1'));
      expect(find.byKey(notInterestedKey), findsNothing);
      expect(find.byKey(removeKey), findsNothing);
    });

    testWidgets('recently played offers removal with its name', (tester) async {
      await _pumpHome(tester, shelves: shelves, recent: [_homeTrack('r1')]);
      await openMenu(tester, _inShelf('最近再生した曲', 'Track r1'));
      expect(find.text('最近再生した曲から削除'), findsOneWidget);
      expect(find.byKey(notInterestedKey), findsNothing);
    });
  });

  group('ホームと最近再生の単曲再生（段階D）', () {
    final quick = [
      for (final id in ['q1', 'q2', 'q3']) _homeTrack(id),
    ];
    final others = [
      for (final id in ['o1', 'o2', 'o3']) _homeTrack(id),
    ];
    final shelves = [
      YtmShelf(title: 'もう一度聴く', items: quick),
      YtmShelf(title: 'あなたへのおすすめ', items: others),
    ];

    testWidgets('クイックアクセスのタイルは選んだ1曲だけ、サイコロは全体', (tester) async {
      final player = await _pumpHome(tester, shelves: shelves);
      final section = find.byKey(const Key('home_speed_dial_section'));
      await tester.tap(
        find.descendant(of: section, matching: find.text('Track q2')),
      );
      await tester.pumpAndSettle();
      expect(player.playedTrackQueues, [
        ['q2'],
      ]);
      await tester.tap(find.byKey(const Key('home_speed_dial_dice')));
      await tester.pumpAndSettle();
      expect(player.playedQueues.single.length, greaterThan(1));
    });

    testWidgets('最近再生した曲の棚とその他の棚は選んだ1曲だけ', (tester) async {
      final recent = [
        for (final id in ['r1', 'r2', 'r3']) _homeTrack(id),
      ];
      final player = await _pumpHome(tester, shelves: shelves, recent: recent);
      await tester.tap(_inShelf('最近再生した曲', 'Track r2'));
      await tester.pumpAndSettle();
      await tester.tap(_inShelf('あなたへのおすすめ', 'Track o3'));
      await tester.pumpAndSettle();
      expect(player.playedTrackQueues, [
        ['r2'],
        ['o3'],
      ]);
    });

    testWidgets('ムード表示は先頭タイルも残りの行も選んだ1曲だけ、サイコロは全体', (tester) async {
      final mood = [for (var i = 1; i <= 12; i++) _homeTrack('m$i')];
      final player = await _pumpHome(
        tester,
        shelves: shelves,
        moodTracks: mood,
      );
      await tester.tap(find.byKey(const Key('home_mood_chip_relax')));
      await tester.pumpAndSettle();
      final section = find.byKey(const Key('home_speed_dial_section'));
      await tester.tap(
        find.descendant(of: section, matching: find.text('Track m1')),
      );
      await tester.pumpAndSettle();
      final row = find.ancestor(
        of: find.text('Track m11'),
        matching: find.byType(YtmTrackTile),
      );
      expect(
        tester.widget<YtmTrackTile>(row).queueContext!.single.videoId,
        'm11',
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(player.playedTrackQueues, [
        ['m1'],
        ['m11'],
      ]);
      // 9 曲＋サイコロのため、サイコロは 2 ページ目
      await tester.drag(
        find.descendant(of: section, matching: find.byType(PageView)),
        const Offset(-350, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_speed_dial_dice')));
      await tester.pumpAndSettle();
      // サイコロは先頭タイルの 9 曲全体をシャッフル再生する（現行どおり）
      expect(player.playedQueues.single, hasLength(9));
    });

    group('ミックスはミックスの曲群をキューにする（#81）', () {
      final mixes = [
        for (final id in ['mixAAAAAAA1', 'mixAAAAAAA2', 'mixAAAAAAA3'])
          _mixTrack(id),
      ];

      test('曲のミックス棚の判定', () {
        expect(ytmIsSongMixShelf(mixes), isTrue);
        // 1 曲でも自分のミックスを持たない曲があればミックス棚ではない
        expect(ytmIsSongMixShelf([...mixes, _homeTrack('o1')]), isFalse);
        // 他の曲のミックス（ミックス再生中の続きなど）は対象外
        expect(
          ytmIsSongMixShelf([
            YtmTrack(
              videoId: 'mixAAAAAAA1',
              title: 't',
              artist: 'a',
              playlistId: 'RDAMVMmixAAAAAAA9',
            ),
          ]),
          isFalse,
        );
        expect(ytmIsSongMixShelf(const []), isFalse);
      });

      testWidgets('曲のミックス棚の曲はミックスを、他の棚の曲は選んだ1曲だけ', (tester) async {
        final player = await _pumpHome(
          tester,
          shelves: [
            ...shelves,
            YtmShelf(title: '曲のミックス', items: mixes),
            // 自分のミックスを持つ曲が混ざっていても、棚全体がミックスでなければ単曲
            YtmShelf(title: 'まぜこぜ', items: [mixes.first, _homeTrack('x1')]),
          ],
        );
        await tester.tap(_inShelf('曲のミックス', 'Track mixAAAAAAA2'));
        await tester.pumpAndSettle();
        await tester.tap(_inShelf('まぜこぜ', 'Track mixAAAAAAA1'));
        await tester.pumpAndSettle();
        await tester.tap(_inShelf('あなたへのおすすめ', 'Track o2'));
        await tester.pumpAndSettle();
        expect(player.playedTrackQueues, [
          [_watchNextQueue],
          ['mixAAAAAAA1'],
          ['o2'],
        ]);
      });

      testWidgets('クイックアクセスのミックス項目はミックスをキューにする', (tester) async {
        // PR #90 で曲として扱うようにしたミックス参照（VLRDAMVM…）
        final mixRef = YtmTrack.fromJson({
          'videoId': '',
          'title': 'Track mixRef',
          'artist': 'Artist',
          'browseId': 'VLRDAMVMmixAAAAAAA7',
          'playlistId': 'RDAMVMmixAAAAAAA7',
          'itemType': 'playlist',
        });
        // 自分のミックスを持つだけの曲は、クイックアクセスでは選んだ1曲だけ
        final song = _mixTrack('mixAAAAAAA8');
        final player = await _pumpHome(
          tester,
          shelves: [
            YtmShelf(title: 'もう一度聴く', items: [mixRef, song, ...quick]),
            shelves[1],
          ],
        );
        final section = find.byKey(const Key('home_speed_dial_section'));
        await tester.tap(
          find.descendant(of: section, matching: find.text('Track mixRef')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: section,
            matching: find.text('Track mixAAAAAAA8'),
          ),
        );
        await tester.pumpAndSettle();
        expect(player.playedTrackQueues, [
          [_watchNextQueue],
          ['mixAAAAAAA8'],
        ]);
      });

      for (final layout in YtmShelfLayout.values) {
        for (final single in [true, false]) {
          testWidgets('棚部品 ${layout.name} 単曲指定=$single のミックス棚', (tester) async {
            final player = await _pumpShelf(
              tester,
              YtmShelfSection(
                shelf: YtmShelf(title: '棚', items: mixes),
                layout: layout,
                singleTrackQueue: single,
                onTrackPlayed: () {},
              ),
            );
            await tester.tap(find.text('Track mixAAAAAAA2'));
            await tester.pumpAndSettle();
            expect(player.playedTrackQueues, [
              // 既定（検索・アーティスト等）は従来どおり棚全体
              single
                  ? [_watchNextQueue]
                  : ['mixAAAAAAA1', 'mixAAAAAAA2', 'mixAAAAAAA3'],
            ]);
          });
        }
      }
    });

    for (final layout in YtmShelfLayout.values) {
      for (final single in [true, false]) {
        testWidgets('棚部品 ${layout.name} 単曲指定=$single', (tester) async {
          var played = 0;
          final player = await _pumpShelf(
            tester,
            YtmShelfSection(
              shelf: YtmShelf(title: '棚', items: others),
              layout: layout,
              singleTrackQueue: single,
              // リストでは部品内部から直接 playTrack する上書き経路を通す
              onTrackPlayed: () => played++,
            ),
          );
          await tester.tap(find.text('Track o2'));
          await tester.pumpAndSettle();
          expect(played, 1);
          expect(player.playedTrackQueues, [
            single ? ['o2'] : ['o1', 'o2', 'o3'],
          ]);
        });
      }
    }

    testWidgets('棚部品の既定（検索・アーティスト等）は棚全体をキューにする', (tester) async {
      await _pumpShelf(
        tester,
        YtmShelfSection(
          shelf: YtmShelf(title: '棚', items: others),
          layout: YtmShelfLayout.list,
        ),
      );
      for (final tile in tester.widgetList<YtmTrackTile>(
        find.byType(YtmTrackTile),
      )) {
        expect(tile.queueContext!.map((t) => t.videoId), ['o1', 'o2', 'o3']);
      }
    });
  });
}

class _FakeHomeSpeedDialClient extends _FakeLibraryClient
    implements YtmFeedbackApi {
  _FakeHomeSpeedDialClient({required this.shelves, this.moodTracks = const []});
  final List<YtmShelf> shelves;
  final List<YtmTrack> moodTracks;
  final List<List<String>> feedbackBatches = [];

  @override
  Future<List<bool>> sendFeedbackTokens(
    List<String> feedbackTokens, {
    CancelToken? cancelToken,
  }) async {
    feedbackBatches.add(feedbackTokens);
    return [for (final _ in feedbackTokens) feedbackResult];
  }

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async => shelves;

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => moodTracks;
}
