import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_metadata_utils.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';

// Anonymized fixtures shaped after live InnerTube WEB_REMIX / WEB responses
// captured 2026-12-24 (no personal data, cookies, or tracking values).

Map<String, dynamic> _browseRun(String text, String id, String pageType) => {
  'text': text,
  'navigationEndpoint': {
    'browseEndpoint': {
      'browseId': id,
      'browseEndpointContextSupportedConfigs': {
        'browseEndpointContextMusicConfig': {'pageType': pageType},
      },
    },
  },
};

const _artistPage = 'MUSIC_PAGE_TYPE_ARTIST';
const _userChannelPage = 'MUSIC_PAGE_TYPE_USER_CHANNEL';
const _albumPage = 'MUSIC_PAGE_TYPE_ALBUM';

Map<String, dynamic> _watchNextPayload(
  List<Map<String, dynamic>> panelItems, {
  Map<String, dynamic>? playerOverlays,
}) => {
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
                      'playlistPanelRenderer': {'contents': panelItems},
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
  'playerOverlays': ?playerOverlays,
};

Map<String, dynamic> _panelVideo({
  required String videoId,
  required String title,
  required List<Map<String, dynamic>> longBylineRuns,
  String videoType = 'MUSIC_VIDEO_TYPE_OMV',
}) => {
  'playlistPanelVideoRenderer': {
    'videoId': videoId,
    'title': {
      'runs': [
        {'text': title},
      ],
    },
    'longBylineText': {'runs': longBylineRuns},
    'shortBylineText': {
      'runs': [
        {'text': longBylineRuns.first['text']},
      ],
    },
    'navigationEndpoint': {
      'watchEndpoint': {
        'videoId': videoId,
        'watchEndpointMusicSupportedConfigs': {
          'watchEndpointMusicConfig': {'musicVideoType': videoType},
        },
      },
    },
  },
};

Map<String, dynamic> _searchFlexRow({
  required String videoId,
  required String title,
  required List<Map<String, dynamic>> col1Runs,
  List<Map<String, dynamic>> col2Runs = const [],
  String videoType = 'MUSIC_VIDEO_TYPE_ATV',
}) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': videoId},
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {
                'text': title,
                'navigationEndpoint': {
                  'watchEndpoint': {
                    'videoId': videoId,
                    'watchEndpointMusicSupportedConfigs': {
                      'watchEndpointMusicConfig': {'musicVideoType': videoType},
                    },
                  },
                },
              },
            ],
          },
        },
      },
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {'runs': col1Runs},
        },
      },
      if (col2Runs.isNotEmpty)
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {'runs': col2Runs},
          },
        },
    ],
  },
};

void main() {
  group('ytm_metadata_utils token classification and parsing', () {
    test('detects and parses Japanese and English like-count tokens', () {
      expect(ytmLooksLikeLikeCountToken('高評価 514万 件'), isTrue);
      expect(ytmParseLikeCountToken('高評価 514万 件'), 5140000);
      expect(ytmParseLikeCountToken('高評価 33万 件'), 330000);
      expect(ytmParseLikeCountToken('高評価 2.1万 件'), 21000);
      expect(ytmParseLikeCountToken('高評価 2648 件'), 2648);
      expect(ytmParseLikeCountToken('高評価 0 件'), 0);
      expect(ytmParseLikeCountToken('高評価 1.2億 件'), 120000000);
      expect(ytmParseLikeCountToken('いいね 1,234 件'), 1234);
      expect(ytmParseLikeCountToken('5.1M likes'), 5100000);
      expect(ytmParseLikeCountToken('336K likes'), 336000);
      expect(ytmParseLikeCountToken('21K likes'), 21000);
      expect(ytmParseLikeCountToken('1 like'), 1);
      expect(ytmParseLikeCountToken('2,648 likes'), 2648);
    });

    test('filters unparseable like-count tokens without yielding a number', () {
      expect(ytmLooksLikeLikeCountToken('高評価 多数'), isTrue);
      expect(ytmParseLikeCountToken('高評価 多数'), isNull);
      expect(ytmLooksLikeLikeCountToken('-- likes'), isTrue);
      expect(ytmParseLikeCountToken('-- likes'), isNull);
    });

    test('does not misclassify real album titles containing "like"', () {
      expect(ytmLooksLikeLikeCountToken('Like a Virgin'), isFalse);
      expect(ytmLooksLikeLikeCountToken('Feels Like Home'), isFalse);
      expect(ytmLooksLikeLikeCountToken('I Like It'), isFalse);
      expect(ytmLooksLikeLikeCountToken('いいね！'), isFalse);
    });
  });

  group('YtmInnerTubeParser across all 4 subtitle paths', () {
    test('playlistPanelVideoRenderer: drops ja/en like counts and year tokens from album slot', () {
      final result = YtmInnerTubeParser.parseWatchNext(
        _watchNextPayload([
          _panelVideo(
            videoId: 'omv_ja_1',
            title: 'Sample MV',
            longBylineRuns: [
              _browseRun('Artist Alpha', 'UCalpha', _artistPage),
              {'text': ' • '},
              {'text': '7億回視聴'},
              {'text': ' • '},
              {'text': '高評価 514万 件'},
            ],
          ),
          _panelVideo(
            videoId: 'ugc_ja_2',
            title: 'Sample Cover',
            longBylineRuns: [
              _browseRun('Channel Beta', 'UCbeta', _userChannelPage),
              {'text': ' • '},
              {'text': '50万回視聴'},
              {'text': ' • '},
              {'text': '高評価 2.1万 件'},
            ],
          ),
          _panelVideo(
            videoId: 'ugc_en_3',
            title: 'Sample EN Video',
            longBylineRuns: [
              _browseRun('Artist Gamma', 'UCgamma', _artistPage),
              {'text': ' • '},
              {'text': '707M views'},
              {'text': ' • '},
              {'text': '5.1M likes'},
            ],
          ),
          _panelVideo(
            videoId: 'year_only_ja',
            title: 'Year Only JA',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            longBylineRuns: [
              _browseRun('Artist Delta', 'UCdelta', _artistPage),
              {'text': ' • '},
              {'text': '2023年'},
            ],
          ),
          _panelVideo(
            videoId: 'year_only_en',
            title: 'Year Only EN',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            longBylineRuns: [
              _browseRun('Artist Epsilon', 'UCeps', _artistPage),
              {'text': ' • '},
              {'text': '2024'},
            ],
          ),
          _panelVideo(
            videoId: 'unparseable_like',
            title: 'Unparseable Like',
            longBylineRuns: [
              _browseRun('Artist Zeta', 'UCzeta', _artistPage),
              {'text': ' • '},
              {'text': '高評価 多数'},
            ],
          ),
        ]),
      );

      final byId = {for (final t in result.queue) t.videoId: t};
      expect(byId['omv_ja_1']!.artist, 'Artist Alpha');
      expect(byId['omv_ja_1']!.album, isNull);
      expect(byId['omv_ja_1']!.likeCount, 5140000);

      expect(byId['ugc_ja_2']!.artist, 'Channel Beta');
      expect(byId['ugc_ja_2']!.album, isNull);
      expect(byId['ugc_ja_2']!.likeCount, 21000);

      expect(byId['ugc_en_3']!.artist, 'Artist Gamma');
      expect(byId['ugc_en_3']!.album, isNull);
      expect(byId['ugc_en_3']!.likeCount, 5100000);

      expect(byId['year_only_ja']!.album, isNull);
      expect(byId['year_only_en']!.album, isNull);

      expect(byId['unparseable_like']!.album, isNull);
      expect(byId['unparseable_like']!.likeCount, isNull);
    });

    test('playlistPanelVideoRenderer: preserves linked numeric albums (1989, 21) and album+likeCount coexistence', () {
      final result = YtmInnerTubeParser.parseWatchNext(
        _watchNextPayload([
          _panelVideo(
            videoId: 'atv_1989',
            title: 'Track 1989',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            longBylineRuns: [
              _browseRun('Artist Pop', 'UCpop', _artistPage),
              {'text': ' • '},
              _browseRun('1989', 'MPREb_1989', _albumPage),
              {'text': ' • '},
              {'text': '2014年'},
            ],
          ),
          _panelVideo(
            videoId: 'atv_21',
            title: 'Track 21',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            longBylineRuns: [
              _browseRun('Artist Soul', 'UCsoul', _artistPage),
              {'text': ' • '},
              _browseRun('21', 'MPREb_21', _albumPage),
              {'text': ' • '},
              {'text': '2011年'},
            ],
          ),
          _panelVideo(
            videoId: 'album_and_like',
            title: 'Album And Like',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
            longBylineRuns: [
              _browseRun('Artist Both', 'UCboth', _artistPage),
              {'text': ' • '},
              _browseRun('Like a Virgin', 'MPREb_like', _albumPage),
              {'text': ' • '},
              {'text': '高評価 1.2万 件'},
            ],
          ),
        ]),
      );

      final byId = {for (final t in result.queue) t.videoId: t};
      expect(byId['atv_1989']!.album, '1989');
      expect(byId['atv_1989']!.albumBrowseId, 'MPREb_1989');
      expect(byId['atv_1989']!.albumVerified, isTrue);

      expect(byId['atv_21']!.album, '21');
      expect(byId['atv_21']!.albumBrowseId, 'MPREb_21');
      expect(byId['atv_21']!.albumVerified, isTrue);

      expect(byId['album_and_like']!.album, 'Like a Virgin');
      expect(byId['album_and_like']!.albumVerified, isTrue);
      expect(byId['album_and_like']!.likeCount, 12000);
    });

    test('search top card, responsive list item, and two-row item drop like counts/years and keep real albums', () {
      final searchResults = YtmInnerTubeParser.parseSearchResults({
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicCardShelfRenderer': {
                  'title': {
                    'runs': [
                      {
                        'text': 'Top Video',
                        'navigationEndpoint': {
                          'watchEndpoint': {'videoId': 'top_vid'},
                        },
                      },
                    ],
                  },
                  'subtitle': {
                    'runs': [
                      {'text': '動画'},
                      {'text': ' • '},
                      _browseRun('Top Artist', 'UCtop', _artistPage),
                      {'text': ' • '},
                      {'text': '7億回視聴'},
                      {'text': ' • '},
                      {'text': '高評価 2648 件'},
                      {'text': ' • '},
                      {'text': '3:46'},
                    ],
                  },
                },
              },
              {
                'musicShelfRenderer': {
                  'contents': [
                    _searchFlexRow(
                      videoId: 'row_no_album',
                      title: 'Row Video',
                      videoType: 'MUSIC_VIDEO_TYPE_OMV',
                      col1Runs: [
                        _browseRun('Row Artist', 'UCrow', _artistPage),
                        {'text': ' • '},
                        {'text': '3320万回視聴'},
                        {'text': ' • '},
                        {'text': '高評価 33万 件'},
                        {'text': ' • '},
                        {'text': '5:36'},
                      ],
                    ),
                    _searchFlexRow(
                      videoId: 'row_1989',
                      title: 'Row Numeric Album',
                      col1Runs: [
                        _browseRun('Artist Pop', 'UCpop', _artistPage),
                        {'text': ' • '},
                        _browseRun('1989', 'MPREb_1989', _albumPage),
                        {'text': ' • '},
                        {'text': '3:32'},
                      ],
                      col2Runs: [
                        {'text': '再生回数 19億 回'},
                      ],
                    ),
                  ],
                },
              },
            ],
          },
        },
      });

      final byId = {for (final t in searchResults) t.videoId: t};
      expect(byId['top_vid']!.artist, 'Top Artist');
      expect(byId['top_vid']!.album, isNull);
      expect(byId['top_vid']!.likeCount, 2648);
      expect(byId['top_vid']!.durationSeconds, 226);

      expect(byId['row_no_album']!.artist, 'Row Artist');
      expect(byId['row_no_album']!.album, isNull);
      expect(byId['row_no_album']!.likeCount, 330000);

      expect(byId['row_1989']!.album, '1989');
      expect(byId['row_1989']!.albumVerified, isTrue);

      final shelves = YtmInnerTubeParser.parseBrowseShelves({
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicCarouselShelfRenderer': {
                  'header': {
                    'musicCarouselShelfBasicHeaderRenderer': {
                      'title': {
                        'runs': [
                          {'text': 'Videos'},
                        ],
                      },
                    },
                  },
                  'contents': [
                    {
                      'musicTwoRowItemRenderer': {
                        'title': {
                          'runs': [
                            {'text': 'TwoRow Video'},
                          ],
                        },
                        'subtitle': {
                          'runs': [
                            _browseRun('TwoRow Artist', 'UC2r', _artistPage),
                            {'text': ' • '},
                            {'text': '460万回視聴'},
                            {'text': ' • '},
                            {'text': '高評価 1.5万 件'},
                          ],
                        },
                        'navigationEndpoint': {
                          'watchEndpoint': {'videoId': 'tworow_vid'},
                        },
                      },
                    },
                  ],
                },
              },
            ],
          },
        },
      });
      final twoRow = shelves.single.items.single;
      expect(twoRow.artist, 'TwoRow Artist');
      expect(twoRow.album, isNull);
      expect(twoRow.likeCount, 15000);
    });

    test('applyCollectionContext and parseBrowseTracks (both renderers) override contaminated albums with header title', () {
      const header = YtmCollectionHeader(
        title: 'Canonical Album',
        artists: [YtmArtistRef(name: 'Album Artist', browseId: 'UCart')],
      );
      final contaminated = [
        const YtmTrack(
          videoId: 't1',
          title: 'One',
          artist: 'Album Artist',
          album: '高評価 33万 件',
        ),
        const YtmTrack(
          videoId: 't2',
          title: 'Two',
          artist: 'Album Artist',
          album: '2023年',
          albumBrowseId: 'MPREb_old',
        ),
        const YtmTrack(
          videoId: 't3',
          title: 'Three',
          artist: 'Album Artist',
          album: '2024',
          albumBrowseId: 'MPREb_old',
          likeCount: 420,
        ),
      ];

      final applied = YtmInnerTubeParser.applyCollectionContext(
        contaminated,
        browseId: 'MPREb_canon',
        header: header,
      );
      for (final t in applied) {
        expect(t.album, 'Canonical Album');
        expect(t.albumVerified, isTrue);
        expect(t.albumBrowseId, isNotEmpty);
      }
      // copyWith preserves transient likeCount
      expect(applied[2].likeCount, 420);

      // When header title is empty, contaminated album is still cleared and
      // albumVerified is normalized to false.
      final cleared = YtmInnerTubeParser.applyCollectionContext(
        [
          const YtmTrack(
            videoId: 't4',
            title: 'Four',
            artist: 'Album Artist',
            album: '高評価 33万 件',
            albumVerified: true,
          ),
        ],
        browseId: 'MPREb_canon',
        header: const YtmCollectionHeader(),
      );
      expect(cleared.single.album, isNull);
      expect(cleared.single.albumVerified, isFalse);

      // parseBrowseTracks handles BOTH musicResponsiveListItemRenderer and
      // musicTwoRowItemRenderer on album detail pages.
      final browseTracks = YtmInnerTubeParser.parseBrowseTracks({
        'contents': {
          'twoColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicResponsiveHeaderRenderer': {
                            'title': {
                              'runs': [
                                {'text': 'Canonical Album'},
                              ],
                            },
                            'straplineTextOne': {
                              'runs': [
                                {'text': 'Album Artist'},
                              ],
                            },
                          },
                        },
                      ],
                    },
                  },
                },
              },
            ],
            'secondaryContents': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'musicShelfRenderer': {
                      'contents': [
                        _searchFlexRow(
                          videoId: 'br_list',
                          title: 'List Item',
                          col1Runs: [
                            {'text': 'Album Artist • 高評価 999 件'},
                          ],
                        ),
                        {
                          'musicTwoRowItemRenderer': {
                            'title': {
                              'runs': [
                                {'text': 'TwoRow Item'},
                              ],
                            },
                            'subtitle': {
                              'runs': [
                                {'text': 'Album Artist • 2024年'},
                              ],
                            },
                            'navigationEndpoint': {
                              'watchEndpoint': {'videoId': 'br_tworow'},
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
      });
      expect(browseTracks, hasLength(2));
      for (final t in browseTracks) {
        expect(t.album, 'Canonical Album');
        expect(t.albumVerified, isTrue);
      }
    });
  });

  group('YtmTrack persisted sanitization and non-persistence', () {
    test('sanitizes contaminated persisted albums while preserving numeric albums', () {
      // Unambiguous like counts / view counts / Japanese years dropped even if
      // albumBrowseId or albumVerified was present.
      for (final bad in [
        '高評価 33万 件',
        '高評価 2648 件',
        '高評価 多数',
        '5.1M likes',
        '1 like',
        '7億回視聴',
        '2023年',
      ]) {
        final t = YtmTrack.fromJson({
          'videoId': 'v1',
          'title': 'Song',
          'artist': 'Artist',
          'album': bad,
          'albumBrowseId': 'MPREb_backfilled',
          'albumVerified': true,
        });
        expect(t.album, isNull, reason: 'should drop $bad');
        expect(t.albumVerified, isFalse, reason: 'invariant for $bad');
      }

      // Legacy bare 4-digit year with backfilled albumBrowseId & trailing-year
      // subtitle is dropped.
      final trailingYearWithBrowseId = YtmTrack.fromJson({
        'videoId': 'v2',
        'title': 'Song',
        'artist': 'Artist',
        'album': '2024',
        'albumBrowseId': 'MPREb_backfilled',
        'subtitle': 'Artist • 2024',
      });
      expect(trailingYearWithBrowseId.album, isNull);
      expect(trailingYearWithBrowseId.albumVerified, isFalse);

      // Legacy bare 4-digit year on a video is dropped even with albumBrowseId.
      final videoBareYear = YtmTrack.fromJson({
        'videoId': 'v3',
        'title': 'Video',
        'artist': 'Artist',
        'album': '2024',
        'albumBrowseId': 'MPREb_backfilled',
        'itemType': 'video',
      });
      expect(videoBareYear.album, isNull);

      // Legacy bare 4-digit year with no albumBrowseId and no album cues.
      final unlinkedBareYear = YtmTrack.fromJson({
        'videoId': 'v4',
        'title': 'Song',
        'artist': 'Artist',
        'album': '2024',
      });
      expect(unlinkedBareYear.album, isNull);

      // Genuine numeric albums survive:
      // 1) Verified 4-digit numeric album (1989 / 2024)
      final verified1989 = YtmTrack.fromJson({
        'videoId': 'v5',
        'title': 'Style',
        'artist': 'Artist Pop',
        'album': '1989',
        'albumBrowseId': 'MPREb_1989',
        'albumVerified': true,
        'subtitle': 'Artist Pop • 1989',
      });
      expect(verified1989.album, '1989');
      expect(verified1989.albumVerified, isTrue);

      // 2) Legacy 1989 with albumBrowseId and real search/watchNext subtitle
      final legacySearch1989 = YtmTrack.fromJson({
        'videoId': 'v6',
        'title': 'Style',
        'artist': 'Artist Pop',
        'album': '1989',
        'albumBrowseId': 'MPREb_1989',
        'subtitle': 'Artist Pop • 1989 • 3:32',
      });
      expect(legacySearch1989.album, '1989');

      final legacyWatch1989 = YtmTrack.fromJson({
        'videoId': 'v7',
        'title': 'Style',
        'artist': 'Artist Pop',
        'album': '1989',
        'albumBrowseId': 'MPREb_1989',
        'subtitle': 'Artist Pop • 1989 • 2014年',
      });
      expect(legacyWatch1989.album, '1989');

      // 3) Non-year numeric albums survive with or without albumBrowseId
      for (final numAlbum in ['19', '21', '25', '30', '365', '10000']) {
        final t = YtmTrack.fromJson({
          'videoId': 'v_$numAlbum',
          'title': 'Track',
          'artist': 'Artist',
          'album': numAlbum,
        });
        expect(t.album, numAlbum, reason: 'should keep $numAlbum');
      }
    });

    test(
      'likeCount is never persisted in JSON and copyWith preserves fields',
      () {
        const track = YtmTrack(
          videoId: 'v1',
          title: 'Song',
          artist: 'Artist',
          album: '1989',
          albumBrowseId: 'MPREb_1989',
          albumVerified: true,
          likeCount: 12345,
        );
        final json = track.toJson();
        expect(json.containsKey('likeCount'), isFalse);
        expect(json['albumVerified'], isTrue);

        final restored = YtmTrack.fromJson(json);
        expect(restored.likeCount, isNull);
        expect(restored.album, '1989');
        expect(restored.albumVerified, isTrue);
        // Equality ignores transient likeCount
        expect(restored, track);

        final updated = track.copyWith(title: 'Updated');
        expect(updated.albumVerified, isTrue);
        expect(updated.likeCount, 12345);

        final cleared = track.copyWith(clearAlbum: true, clearLikeCount: true);
        expect(cleared.album, isNull);
        expect(cleared.albumVerified, isFalse);
        expect(cleared.likeCount, isNull);
      },
    );

    test(
      'ytmTrackSubtitle strips like-count tokens even in raw subtitle fallback',
      () {
        const track = YtmTrack(
          videoId: 'v1',
          title: 'Song',
          artist: '',
          subtitle: '50万回視聴 • 高評価 2.1万 件',
        );
        expect(ytmTrackSubtitle(track), '50万回視聴');
        expect(ytmTrackSubtitle(track), isNot(contains('高評価')));
      },
    );
  });

  group('Numeric like-count extraction (WEB player and watch-next entity)', () {
    test('parseWebPlayerLikeCount parses microformat.playerMicroformatRenderer.likeCount', () {
      expect(
        YtmInnerTubeParser.parseWebPlayerLikeCount({
          'microformat': {
            'playerMicroformatRenderer': {'likeCount': '1670841'},
          },
        }),
        1670841,
      );
      expect(
        YtmInnerTubeParser.parseWebPlayerLikeCount({
          'microformat': {
            'playerMicroformatRenderer': {'likeCount': '0'},
          },
        }),
        0,
      );
      expect(
        YtmInnerTubeParser.parseWebPlayerLikeCount({
          'playabilityStatus': {'status': 'LOGIN_REQUIRED'},
        }),
        isNull,
      );
    });

    test(
      'parseWatchNext extracts exact count from likeCountEntity when served',
      () {
        final res = YtmInnerTubeParser.parseWatchNext(
          _watchNextPayload(
            const [],
            playerOverlays: {
              'playerOverlayRenderer': {
                'videoActionBar': {
                  'videoActionBarViewModel': {
                    'buttons': [
                      {
                        'buttonViewModel': {
                          'segmentedLikeDislikeButtonViewModel': {
                            'likeButtonViewModel': {
                              'likeButtonViewModel': {
                                'likeStatusEntity': {
                                  'likeStatus': 'INDIFFERENT',
                                },
                              },
                            },
                            'likeCountEntity': {
                              'likeCountIfLikedNumber': '21376',
                              'likeCountIfIndifferentNumber': '21375',
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              },
            },
          ),
        );
        expect(res.likeCount, 21375);
      },
    );

    test(
      'YtmInnerTubeClient.fetchTrackLikeCount queries WEB player endpoint',
      () async {
        RequestOptions? captured;
        final dio = Dio()
          ..httpClientAdapter = _CapturingAdapter((options) {
            captured = options;
            return {
              'microformat': {
                'playerMicroformatRenderer': {'likeCount': '5142600'},
              },
            };
          });
        final client = YtmInnerTubeClient(dio: dio, isWeb: false);
        final count = await client.fetchTrackLikeCount('vid_sample_01');
        expect(count, 5142600);
        expect(captured?.uri.host, 'www.youtube.com');
        expect(captured?.uri.path, '/youtubei/v1/player');
        final body = captured?.data as Map<String, dynamic>;
        expect((body['context'] as Map)['client']['clientName'], 'WEB');
        expect(body['videoId'], 'vid_sample_01');
      },
    );
  });
}

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter(this._handler);

  final Map<String, dynamic> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(_handler(options)),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}
