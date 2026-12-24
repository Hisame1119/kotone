import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/artist_highlights_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_artist_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';

class _TestAuthController extends AuthController {
  _TestAuthController(this._initial);

  final YtmAuthState _initial;

  @override
  YtmAuthState build() => _initial;

  void setAuthState(YtmAuthState next) {
    state = next;
  }
}

class _TestPlayerController extends PlayerController {
  final List<List<YtmTrack>> playedQueues = [];

  /// playTrack で渡されたキューの曲 ID の並び（null は watch-next）。
  final List<List<String>?> playedTrackQueues = [];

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
    playedTrackQueues.add(
      queue == null ? null : [for (final t in queue) t.videoId],
    );
  }

  @override
  PlayerQueueState build() => const PlayerQueueState();

  @override
  Future<void> playQueue(
    List<YtmTrack> tracks, {
    int initialIndex = 0,
    bool autoPlay = true,
  }) async {
    playedQueues.add(tracks);
  }
}

class _FakeArtistClient implements YtmApiClient {
  Future<YtmArtistPage> Function(String browseId)? onFetchArtist;
  Future<List<YtmArtistHighlight>> Function(String browseId)? onFetchHighlights;
  Future<void> Function(String channelId, bool subscribed)? onSubscribe;
  Future<YtmWatchNextResult> Function(String? playlistId, String? videoId)?
  onWatchNext;

  int fetchArtistCount = 0;
  final List<(String channelId, bool subscribed)> subscribeCalls = [];
  final List<String?> watchNextPlaylists = [];

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    fetchArtistCount++;
    if (onFetchArtist != null) return onFetchArtist!(browseId);
    return _defaultPage();
  }

  @override
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    if (onFetchHighlights != null) return onFetchHighlights!(browseId);
    return const [];
  }

  @override
  Future<void> setArtistSubscription(
    String channelId, {
    required bool subscribed,
    CancelToken? cancelToken,
  }) async {
    subscribeCalls.add((channelId, subscribed));
    if (onSubscribe != null) {
      await onSubscribe!(channelId, subscribed);
    }
  }

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    watchNextPlaylists.add(playlistId);
    if (onWatchNext != null) return onWatchNext!(playlistId, videoId);
    return const YtmWatchNextResult(
      queue: [YtmTrack(videoId: 'v1', title: 'Track 1', artist: 'Suisei')],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

YtmArtistPage _defaultPage({
  bool subscribed = false,
  String? monthlyAudience = '6.6M monthly audience',
  bool includeSub = true,
  bool includeShuffle = true,
  bool includeRadio = true,
}) {
  return YtmArtistPage(
    name: 'Hoshimachi Suisei',
    monthlyAudienceText: monthlyAudience,
    subscription: includeSub
        ? YtmArtistSubscription(
            channelId: 'UC5CwaMl1eIgY8h02uZw7u8A',
            subscribed: subscribed,
            subscriberCountText: '2.94M',
          )
        : null,
    shuffle: includeShuffle
        ? const YtmWatchTarget(videoId: 'v_shuf', playlistId: 'RDAMVM_shuf')
        : null,
    radio: includeRadio ? const YtmWatchTarget(playlistId: 'RDEM_mix') : null,
  );
}

final _signedInState = YtmAuthState(
  credentials: YtmAuthCredentials(
    rawCookie: 'SAPISID=abc; SID=def',
    sapisid: 'abc',
    savedAt: DateTime.utc(2026, 12, 15),
  ),
);

Widget _buildHarness({
  required _FakeArtistClient client,
  required _TestAuthController authController,
  _TestPlayerController? playerController,
  List<YtmCollectionRouteArgs>? pushedBrowse,
}) {
  final overlay = PlayerOverlayController();
  final router = GoRouter(
    initialLocation: '/artist',
    routes: [
      GoRoute(
        path: '/artist',
        builder: (_, _) => const YtmArtistScreen(
          args: YtmArtistRouteArgs(
            browseId: 'UC5CwaMl1eIgY8h02uZw7u8A',
            name: 'Hoshimachi Suisei',
          ),
        ),
      ),
      GoRoute(
        path: '/browse',
        builder: (_, state) {
          final args = state.extra as YtmCollectionRouteArgs;
          pushedBrowse?.add(args);
          return Scaffold(
            appBar: AppBar(),
            body: Text('BROWSE:${args.browseId}:${args.title}'),
          );
        },
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      ytmInnerTubeClientProvider.overrideWithValue(client),
      artistHighlightsProvider.overrideWithValue(
        ArtistHighlightsCache(client: client),
      ),
      authControllerProvider.overrideWith(() => authController),
      playerControllerProvider.overrideWith(
        () => playerController ?? _TestPlayerController(),
      ),
      playerOverlayControllerProvider.overrideWithValue(overlay),
    ],
    child: MaterialApp.router(theme: ThemeData.dark(), routerConfig: router),
  );
}

void main() {
  group('YtmArtistScreen 見出しと再生ボタン', () {
    testWidgets('名前・月間視聴者数・登録・ミックス・再生が表示され、ミックスと再生が再生先を使う', (tester) async {
      final client = _FakeArtistClient();
      final auth = _TestAuthController(_signedInState);
      final player = _TestPlayerController();

      await tester.pumpWidget(
        _buildHarness(
          client: client,
          authController: auth,
          playerController: player,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('artist_name')), findsOneWidget);
      expect(find.byKey(const Key('artist_monthly_audience')), findsOneWidget);
      expect(find.text('6.6M monthly audience'), findsOneWidget);
      expect(find.byKey(const Key('artist_subscribe_btn')), findsOneWidget);
      expect(find.text('登録  2.94M'), findsOneWidget);
      expect(find.byKey(const Key('artist_radio_btn')), findsOneWidget);
      expect(find.byKey(const Key('artist_shuffle_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('artist_radio_btn')));
      await tester.pumpAndSettle();
      expect(client.watchNextPlaylists, ['RDEM_mix']);
      expect(player.playedQueues, hasLength(1));

      await tester.tap(find.byKey(const Key('artist_shuffle_btn')));
      await tester.pumpAndSettle();
      expect(client.watchNextPlaylists, ['RDEM_mix', 'RDAMVM_shuf']);
      expect(player.playedQueues, hasLength(2));
    });

    testWidgets('無い項目（月間視聴者数・登録・ミックス・再生）は表示しない', (tester) async {
      final client = _FakeArtistClient()
        ..onFetchArtist = (_) async => _defaultPage(
          monthlyAudience: null,
          includeSub: false,
          includeRadio: false,
          includeShuffle: false,
        );
      final auth = _TestAuthController(_signedInState);

      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('artist_name')), findsOneWidget);
      expect(find.byKey(const Key('artist_monthly_audience')), findsNothing);
      expect(find.byKey(const Key('artist_subscribe_btn')), findsNothing);
      expect(find.byKey(const Key('artist_radio_btn')), findsNothing);
      expect(find.byKey(const Key('artist_shuffle_btn')), findsNothing);
    });
  });

  group('YtmArtistScreen 登録ボタン', () {
    testWidgets('楽観更新し通信中は連打できず、失敗時は元に戻り通知が出る', (tester) async {
      final completer = Completer<void>();
      final client = _FakeArtistClient()
        ..onSubscribe = (_, _) => completer.future;
      final auth = _TestAuthController(_signedInState);

      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('artist_subscribe_btn')));
      await tester.pump();

      // 即座に「登録済み」へ切り替わる
      expect(find.text('登録済み  2.94M'), findsOneWidget);
      // 通信中の連打は無視される
      await tester.tap(find.byKey(const Key('artist_subscribe_btn')));
      await tester.pump();
      expect(client.subscribeCalls, hasLength(1));

      // 失敗すると元に戻り SnackBar が出る
      completer.completeError(const YtmSubscriptionException('fail'));
      await tester.pumpAndSettle();
      expect(find.text('登録  2.94M'), findsOneWidget);
      expect(find.text('登録できませんでした'), findsOneWidget);
    });

    testWidgets('解除は確認ダイアログを出し、キャンセルなら送らず、確定で送る', (tester) async {
      final client = _FakeArtistClient()
        ..onFetchArtist = (_) async => _defaultPage(subscribed: true);
      final auth = _TestAuthController(_signedInState);

      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pumpAndSettle();
      expect(find.text('登録済み  2.94M'), findsOneWidget);

      // キャンセル
      await tester.tap(find.byKey(const Key('artist_subscribe_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Hoshimachi Suisei の登録を解除しますか？'), findsOneWidget);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(client.subscribeCalls, isEmpty);
      expect(find.text('登録済み  2.94M'), findsOneWidget);

      // 確定
      await tester.tap(find.byKey(const Key('artist_subscribe_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('登録解除'));
      await tester.pumpAndSettle();
      expect(client.subscribeCalls, [('UC5CwaMl1eIgY8h02uZw7u8A', false)]);
      expect(find.text('登録  2.94M'), findsOneWidget);
    });

    testWidgets('未ログイン時は通知のみで何も送らない', (tester) async {
      final client = _FakeArtistClient();
      final auth = _TestAuthController(const YtmAuthState());

      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('artist_subscribe_btn')));
      await tester.pumpAndSettle();

      expect(client.subscribeCalls, isEmpty);
      expect(find.text('登録するにはログインが必要です'), findsOneWidget);
    });

    testWidgets('通信中にログイン状態が変わったら結果を反映せずページを取り直す', (tester) async {
      final subCompleter = Completer<void>();
      var loadIndex = 0;
      final client = _FakeArtistClient()
        ..onFetchArtist = (_) async {
          loadIndex++;
          return _defaultPage(subscribed: loadIndex >= 2);
        }
        ..onSubscribe = (_, _) => subCompleter.future;
      final auth = _TestAuthController(_signedInState);

      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pumpAndSettle();
      expect(client.fetchArtistCount, 1);

      // 登録通信を開始
      await tester.tap(find.byKey(const Key('artist_subscribe_btn')));
      await tester.pump();

      // 通信中にログイン状態を変更（アカウント切替）
      auth.setAuthState(
        YtmAuthState(
          credentials: YtmAuthCredentials(
            rawCookie: 'SAPISID=other; SID=other',
            sapisid: 'other',
            savedAt: DateTime.utc(2026, 12, 15),
          ),
          feedRevision: 1,
        ),
      );
      await tester.pumpAndSettle();
      expect(client.fetchArtistCount, 2);
      expect(find.text('登録済み  2.94M'), findsOneWidget);

      // 古い世代の失敗が届いても、新しいページの登録状態を戻さない
      subCompleter.completeError(const YtmSubscriptionException('stale'));
      await tester.pumpAndSettle();
      expect(find.text('登録済み  2.94M'), findsOneWidget);
      expect(find.text('登録できませんでした'), findsNothing);
    });
  });

  group('YtmArtistScreen 新曲カード', () {
    testWidgets('後から表示され、タップでアルバム・プレイリスト画面へ遷移する', (tester) async {
      final highlightsCompleter = Completer<List<YtmArtistHighlight>>();
      final pushed = <YtmCollectionRouteArgs>[];
      final client = _FakeArtistClient()
        ..onFetchHighlights = (_) => highlightsCompleter.future;
      final auth = _TestAuthController(_signedInState);

      await tester.pumpWidget(
        _buildHarness(
          client: client,
          authController: auth,
          pushedBrowse: pushed,
        ),
      );
      await tester.pump();
      // 見出しは先に表示され、カードはまだ出ていない
      expect(find.byKey(const Key('artist_name')), findsOneWidget);
      expect(find.byKey(const Key('artist_highlight_0')), findsNothing);

      highlightsCompleter.complete(const [
        YtmArtistHighlight(
          title: 'Latest Album',
          subtitle: '最新リリース • アルバム',
          browseId: 'MPREb_new',
          browseParams: 'p_alb',
          itemType: YtmItemType.album,
        ),
        YtmArtistHighlight(
          title: 'Featured Mix',
          subtitle: 'プレイリスト',
          browseId: 'VLPL_mix',
          itemType: YtmItemType.playlist,
        ),
      ]);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('artist_highlight_0')), findsOneWidget);
      expect(find.byKey(const Key('artist_highlight_1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('artist_highlight_0')));
      await tester.pumpAndSettle();
      expect(pushed, hasLength(1));
      expect(pushed.last.browseId, 'MPREb_new');
      expect(pushed.last.browseParams, 'p_alb');

      // 戻って 2 枚目（プレイリスト）をタップ
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('artist_highlight_1')));
      await tester.pumpAndSettle();
      expect(pushed, hasLength(2));
      expect(pushed.last.browseId, 'VLPL_mix');
    });

    testWidgets('取得失敗・画面破棄後の完了でもエラーにならない', (tester) async {
      final highlightsCompleter = Completer<List<YtmArtistHighlight>>();
      final client = _FakeArtistClient()
        ..onFetchHighlights = (_) => highlightsCompleter.future;
      final auth = _TestAuthController(_signedInState);

      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pump();

      // 画面を破棄した後に完了しても例外にならない
      await tester.pumpWidget(const SizedBox.shrink());
      highlightsCompleter.complete(const [
        YtmArtistHighlight(
          title: 'After Dispose',
          browseId: 'MPREb_late',
          itemType: YtmItemType.album,
        ),
      ]);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('YtmArtistScreen 右上…メニュー', () {
    testWidgets('統一メニューが開き、登録項目から登録できる', (tester) async {
      final client = _FakeArtistClient();
      final auth = _TestAuthController(_signedInState);
      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('artist_more_btn')));
      await tester.pumpAndSettle();

      for (final key in const [
        'collection_menu_artistShuffle',
        'collection_menu_artistMix',
        'collection_menu_share',
        'collection_menu_toggleArtistSubscription',
        'collection_menu_pin',
      ]) {
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
      final toggle = tester.widget<ListTile>(
        find.byKey(const Key('collection_menu_toggleArtistSubscription')),
      );
      expect(toggle.enabled, isTrue);

      await tester.tap(
        find.byKey(const Key('collection_menu_toggleArtistSubscription')),
      );
      await tester.pumpAndSettle();
      expect(client.subscribeCalls, [('UC5CwaMl1eIgY8h02uZw7u8A', true)]);
      expect(find.text('登録済み  2.94M'), findsOneWidget);
    });

    testWidgets('読み込み中は登録項目が無効表示になる', (tester) async {
      final completer = Completer<YtmArtistPage>();
      final client = _FakeArtistClient()
        ..onFetchArtist = (_) => completer.future;
      final auth = _TestAuthController(_signedInState);
      await tester.pumpWidget(
        _buildHarness(client: client, authController: auth),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byKey(const Key('artist_more_btn')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final toggle = tester.widget<ListTile>(
        find.byKey(const Key('collection_menu_toggleArtistSubscription')),
      );
      expect(toggle.enabled, isFalse);
      expect(client.subscribeCalls, isEmpty);

      completer.complete(_defaultPage());
      await tester.pumpAndSettle();
    });
  });

  group('YtmArtistScreen 棚のキュー投入（#115）', () {
    YtmTrack track(String id, {YtmItemType? itemType, String? browseId}) =>
        YtmTrack(
          videoId: id,
          title: 'Track $id',
          artist: 'Artist',
          itemType: itemType,
          browseId: browseId,
        );

    test('棚判定: 動画・トップソングだけ単曲、対象外棚は全体キュー', () {
      YtmShelf shelf(String title, {bool isTrackList = false}) => YtmShelf(
        title: title,
        items: [track('a1')],
        isTrackList: isTrackList,
      );
      expect(ytmIsArtistSingleTrackShelf(shelf('動画')), isTrue);
      expect(ytmIsArtistSingleTrackShelf(shelf('Videos')), isTrue);
      expect(
        ytmIsArtistSingleTrackShelf(shelf('トップソング', isTrackList: true)),
        isTrue,
      );
      expect(ytmIsArtistSingleTrackShelf(shelf('人気曲')), isTrue);
      // 対象外: ポッドキャスト・アルバム・プレイリスト・曲の棚。
      expect(ytmIsArtistSingleTrackShelf(shelf('ポッドキャスト')), isFalse);
      expect(ytmIsArtistSingleTrackShelf(shelf('アルバム')), isFalse);
      expect(ytmIsArtistSingleTrackShelf(shelf('プレイリスト')), isFalse);
      expect(ytmIsArtistSingleTrackShelf(shelf('おすすめ')), isFalse);
      expect(ytmIsArtistSingleTrackShelf(shelf('')), isFalse);
    });

    test('パーサ経由: エピソード参照の動画棚は単曲、ポッドキャスト棚は対象外', () {
      Map<String, dynamic> browse(String browseId, String pageType) => {
        'browseEndpoint': {
          'browseId': browseId,
          'browseEndpointContextSupportedConfigs': {
            'browseEndpointContextMusicConfig': {'pageType': pageType},
          },
        },
      };
      Map<String, dynamic> twoRow(
        String title,
        Map<String, dynamic> nav, {
        Map<String, dynamic>? overlay,
      }) => {
        'musicTwoRowItemRenderer': {
          'title': {
            'runs': [
              {'text': title, 'navigationEndpoint': nav},
            ],
          },
          'subtitle': {
            'runs': [
              {'text': 'Artist'},
            ],
          },
          'navigationEndpoint': nav,
          'thumbnailOverlay': ?overlay,
        },
      };
      Map<String, dynamic> page(
        String shelfTitle,
        List<Map<String, dynamic>> items,
      ) => {
        'contents': {
          'singleColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicCarouselShelfRenderer': {
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': shelfTitle},
                                  ],
                                },
                              },
                            },
                            'contents': items,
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
      Map<String, dynamic> episodeOverlay(String videoId) => {
        'musicItemThumbnailOverlayRenderer': {
          'content': {
            'musicPlayButtonRenderer': {
              'playNavigationEndpoint': {
                'watchEndpoint': {
                  'videoId': videoId,
                  'watchEndpointMusicSupportedConfigs': {
                    'watchEndpointMusicConfig': {
                      'musicVideoType': 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
                    },
                  },
                },
              },
            },
          },
        },
      };

      // 「動画」棚: overlay 無しのエピソード参照と ATV の混在でも単曲。
      final videoShelf = YtmInnerTubeParser.parseBrowseShelves(
        page('動画', [
          twoRow(
            'Video A',
            browse(
              'MPEDvideoAAAA01',
              'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
            ),
          ),
          twoRow('Song B', {
            'watchEndpoint': {
              'videoId': 'songBBBBBB1',
              'watchEndpointMusicSupportedConfigs': {
                'watchEndpointMusicConfig': {
                  'musicVideoType': 'MUSIC_VIDEO_TYPE_ATV',
                },
              },
            },
          }),
        ]),
      ).single;
      expect(videoShelf.items, hasLength(2));
      expect(ytmIsArtistSingleTrackShelf(videoShelf), isTrue);

      // 「ポッドキャスト」棚: 全項目が video 種別でも対象外のまま。
      final podcastShelf = YtmInnerTubeParser.parseBrowseShelves(
        page('ポッドキャスト', [
          twoRow(
            'Episode A',
            browse(
              'MPEDepisodeAA01',
              'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
            ),
            overlay: episodeOverlay('episodeAA01'),
          ),
          twoRow(
            'Episode B',
            browse(
              'MPEDepisodeBB01',
              'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
            ),
            overlay: episodeOverlay('episodeBB01'),
          ),
        ]),
      ).single;
      expect(
        podcastShelf.items.every((t) => t.itemType == YtmItemType.video),
        isTrue,
      );
      expect(ytmIsArtistSingleTrackShelf(podcastShelf), isFalse);
    });

    testWidgets('動画・トップソング棚は選んだ1曲だけ、他の棚は棚全体がキュー', (tester) async {
      // 全棚をスクロールなしで表示する。
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = _FakeArtistClient()
        ..onFetchArtist = (_) async => YtmArtistPage(
          name: 'Hoshimachi Suisei',
          shelves: [
            YtmShelf(
              title: 'トップソング',
              isTrackList: true,
              items: [
                for (final id in ['s1', 's2', 's3']) track(id),
              ],
            ),
            YtmShelf(
              title: '動画',
              items: [
                for (final id in ['v1', 'v2', 'v3'])
                  track(id, itemType: YtmItemType.video),
              ],
            ),
            YtmShelf(
              title: 'おすすめ',
              items: [
                for (final id in ['o1', 'o2', 'o3']) track(id),
              ],
            ),
          ],
        );
      final auth = _TestAuthController(_signedInState);
      final player = _TestPlayerController();
      await tester.pumpWidget(
        _buildHarness(
          client: client,
          authController: auth,
          playerController: player,
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tapTrack(String id) async {
        await tester.tap(find.text('Track $id'));
        await tester.pumpAndSettle();
      }

      await tapTrack('s2');
      await tapTrack('v3');
      await tapTrack('o2');
      expect(player.playedTrackQueues, [
        ['s2'],
        ['v3'],
        ['o1', 'o2', 'o3'],
      ]);
    });

    testWidgets('境界: 再生不能項目と重複曲が混ざる動画棚でも選んだ1曲だけ', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = _FakeArtistClient()
        ..onFetchArtist = (_) async => YtmArtistPage(
          name: 'Hoshimachi Suisei',
          shelves: [
            YtmShelf(
              title: '動画',
              items: [
                // 再生不能項目（コレクション参照）が混ざる。
                track('', browseId: 'VLPLunplayable01'),
                const YtmTrack(
                  videoId: 'd1',
                  title: 'Track d1 first',
                  artist: 'Artist',
                  itemType: YtmItemType.video,
                ),
                // 同じ曲の重複。
                const YtmTrack(
                  videoId: 'd1',
                  title: 'Track d1 second',
                  artist: 'Artist',
                  itemType: YtmItemType.video,
                ),
              ],
            ),
            // 再生可能曲が1件だけのトップソング棚。
            YtmShelf(
              title: 'トップソング',
              isTrackList: true,
              items: [track('only1')],
            ),
          ],
        );
      final auth = _TestAuthController(_signedInState);
      final player = _TestPlayerController();
      await tester.pumpWidget(
        _buildHarness(
          client: client,
          authController: auth,
          playerController: player,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Track d1 second'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Track only1'));
      await tester.pumpAndSettle();
      expect(player.playedTrackQueues, [
        ['d1'],
        ['only1'],
      ]);
    });
  });
}
