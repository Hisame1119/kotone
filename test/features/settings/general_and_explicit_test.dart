import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('起動時タブ注入', () {
    test('StartupTab.fromStorage は不正値を home へフォールバックする', () {
      expect(StartupTab.fromStorage('home'), StartupTab.home);
      expect(StartupTab.fromStorage('search'), StartupTab.search);
      expect(StartupTab.fromStorage('library'), StartupTab.library);
      expect(StartupTab.fromStorage('invalid'), StartupTab.home);
      expect(StartupTab.fromStorage(null), StartupTab.home);
    });

    test('overrides なしでは /home、overrides ありで初期ルートが切り替わる', () {
      final defaultContainer = ProviderContainer();
      addTearDown(defaultContainer.dispose);
      final defaultRouter = defaultContainer.read(appRouterProvider);
      expect(defaultRouter.routeInformationProvider.value.uri.path, '/home');

      final libContainer = ProviderContainer(
        overrides: [
          initialStartupTabProvider.overrideWithValue(StartupTab.library),
        ],
      );
      addTearDown(libContainer.dispose);
      final libRouter = libContainer.read(appRouterProvider);
      expect(libRouter.routeInformationProvider.value.uri.path, '/library');
    });
  });

  group('Explicit バッジのパースと後方互換', () {
    Map<String, dynamic> explicitBadge() => {
      'musicInlineBadgeRenderer': {
        'icon': {'iconType': 'MUSIC_EXPLICIT_BADGE'},
      },
    };

    test('4 レンダラすべてで MUSIC_EXPLICIT_BADGE を検出する', () {
      // 1. musicResponsiveListItemRenderer（検索結果）
      final searchJson = {
        'contents': {
          'tabbedSearchResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicCardShelfRenderer': {
                            'title': {
                              'runs': [
                                {
                                  'text': 'Top Explicit Song',
                                  'navigationEndpoint': {
                                    'watchEndpoint': {'videoId': 'top_exp'},
                                  },
                                },
                              ],
                            },
                            'subtitle': {
                              'runs': [
                                {'text': 'Artist Top'},
                              ],
                            },
                            'subtitleBadges': [explicitBadge()],
                          },
                        },
                        {
                          'musicShelfRenderer': {
                            'contents': [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {'videoId': 'list_exp'},
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'List Explicit'},
                                              ],
                                            },
                                          },
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'Artist A'},
                                              ],
                                            },
                                          },
                                    },
                                  ],
                                  'badges': [explicitBadge()],
                                },
                              },
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {'videoId': 'list_clean'},
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'List Clean'},
                                              ],
                                            },
                                          },
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'Artist B'},
                                              ],
                                            },
                                          },
                                    },
                                  ],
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

      final searchResults = YtmInnerTubeParser.parseSearchResults(searchJson);
      final byId = {for (final t in searchResults) t.videoId: t};
      expect(byId['top_exp']?.isExplicit, isTrue);
      expect(byId['list_exp']?.isExplicit, isTrue);
      expect(byId['list_clean']?.isExplicit, isFalse);

      // 2. musicTwoRowItemRenderer（ホーム棚）
      final homeJson = {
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
                                    {'text': 'Quick Picks'},
                                  ],
                                },
                              },
                            },
                            'contents': [
                              {
                                'musicTwoRowItemRenderer': {
                                  'title': {
                                    'runs': [
                                      {'text': 'TwoRow Explicit'},
                                    ],
                                  },
                                  'subtitle': {
                                    'runs': [
                                      {'text': 'Artist Two'},
                                    ],
                                  },
                                  'navigationEndpoint': {
                                    'watchEndpoint': {'videoId': 'tworow_exp'},
                                  },
                                  'subtitleBadges': [explicitBadge()],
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
      final shelves = YtmInnerTubeParser.parseBrowseShelves(homeJson);
      expect(shelves.first.items.first.videoId, 'tworow_exp');
      expect(shelves.first.items.first.isExplicit, isTrue);

      // 3. playlistPanelVideoRenderer（watchNext）
      final watchNextJson = {
        'contents': {
          'singleColumnMusicWatchNextResultsRenderer': {
            'tabbedRenderer': {
              'watchNextTabbedResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'musicQueueRenderer': {
                          'content': {
                            'playlistPanelRenderer': {
                              'contents': [
                                {
                                  'playlistPanelVideoRenderer': {
                                    'videoId': 'panel_exp',
                                    'title': {
                                      'runs': [
                                        {'text': 'Panel Explicit'},
                                      ],
                                    },
                                    'shortBylineText': {
                                      'runs': [
                                        {'text': 'Artist Panel'},
                                      ],
                                    },
                                    'badges': [explicitBadge()],
                                  },
                                },
                              ],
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
      };
      final watchNext = YtmInnerTubeParser.parseWatchNext(watchNextJson);
      expect(watchNext.queue.first.videoId, 'panel_exp');
      expect(watchNext.queue.first.isExplicit, isTrue);
    });

    test('YtmTrack.fromJson は isExplicit 欠落時に false になる後方互換を保つ', () {
      final legacy = YtmTrack.fromJson({
        'videoId': 'v1',
        'title': 'Old',
        'artist': 'A',
      });
      expect(legacy.isExplicit, isFalse);

      const exp = YtmTrack(
        videoId: 'v2',
        title: 'Explicit',
        artist: 'B',
        isExplicit: true,
      );
      final roundTrip = YtmTrack.fromJson(exp.toJson());
      expect(roundTrip.isExplicit, isTrue);
      expect(roundTrip, exp);
    });
  });

  group('PlayerController Explicit フィルタ・スキップ', () {
    const clean1 = YtmTrack(
      videoId: 'c1',
      title: 'Clean 1',
      artist: 'A',
      durationSeconds: 180,
    );
    const exp1 = YtmTrack(
      videoId: 'e1',
      title: 'Explicit 1',
      artist: 'B',
      durationSeconds: 180,
      isExplicit: true,
    );
    const exp2 = YtmTrack(
      videoId: 'e2',
      title: 'Explicit 2',
      artist: 'C',
      durationSeconds: 180,
      isExplicit: true,
    );

    test(
      'hideExplicit ON 時はキュー追加で Explicit を除外し、全曲 Explicit 時は停止して通知する',
      () async {
        final backend = MockAudioBackend();
        final container = ProviderContainer(
          overrides: [audioBackendProvider.overrideWithValue(backend)],
        );
        addTearDown(() async {
          container.dispose();
          await backend.dispose();
        });

        final controller = container.read(playerControllerProvider.notifier);
        // まず OFF の状態でキューを組む（現在曲 exp1、次曲 exp2）
        controller.state = const PlayerQueueState(
          queue: [exp1, exp2],
          currentIndex: 0,
          status: PlayerPlaybackStatus.playing,
        );

        // 設定を ON にしても再生中の曲は中断しない
        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        expect(container.read(playerControllerProvider).currentTrack, exp1);
        expect(
          container.read(playerControllerProvider).status,
          PlayerPlaybackStatus.playing,
        );

        // Explicit のキュー追加は無視され、Clean 曲だけ追加される
        controller.addToQueue(exp2);
        expect(container.read(playerControllerProvider).queue.length, 2);
        controller.addToQueue(clean1);
        expect(container.read(playerControllerProvider).queue.length, 3);

        // 全曲 Explicit のみのキューで skipToNext しても無限ループせず停止＋通知
        controller.state = const PlayerQueueState(
          queue: [exp1, exp2],
          currentIndex: 0,
          repeatMode: PlayerRepeatMode.all,
          status: PlayerPlaybackStatus.playing,
        );
        await controller.skipToNext(fromCompletion: true);
        final after = container.read(playerControllerProvider);
        expect(after.status, PlayerPlaybackStatus.paused);
        expect(
          after.errorMessage,
          const AppMessage(AppMessageKind.explicitSkipped),
        );
      },
    );
  });
}
