import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_quick_access_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';

void main() {
  group('YtmInnerTubeParser', () {
    test(
      'parseBrowseShelves parses carousel and grid sections skipping empties',
      () {
        final json = {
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
                                      {'text': 'クイックピック'},
                                    ],
                                  },
                                  'moreContentButton': {
                                    'buttonRenderer': {
                                      'navigationEndpoint': {
                                        'browseEndpoint': {
                                          'browseId': 'FEmusic_quick_picks',
                                        },
                                      },
                                    },
                                  },
                                },
                              },
                              'contents': [
                                {
                                  'musicTwoRowItemRenderer': {
                                    'title': {
                                      'runs': [
                                        {'text': 'Neon Drift'},
                                      ],
                                    },
                                    'subtitle': {
                                      'runs': [
                                        {'text': '曲 • Pulse Artist • Night EP'},
                                      ],
                                    },
                                    'navigationEndpoint': {
                                      'watchEndpoint': {
                                        'videoId': 'vid_001',
                                        'playlistId': 'RDAMVM_001',
                                      },
                                    },
                                    'thumbnailRenderer': {
                                      'musicThumbnailRenderer': {
                                        'thumbnail': {
                                          'thumbnails': [
                                            {
                                              'url': 'https://yt3.googleusercontent.com/abc=w120-h120-l90-rj',
                                              'width': 120,
                                              'height': 120,
                                            },
                                          ],
                                        },
                                      },
                                    },
                                  },
                                },
                                {
                                  'musicTwoRowItemRenderer': {
                                    'title': {
                                      'runs': [
                                        {'text': 'City Pop Mix'},
                                      ],
                                    },
                                    'subtitle': {
                                      'runs': [
                                        {'text': 'プレイリスト • Mix Channel'},
                                      ],
                                    },
                                    'navigationEndpoint': {
                                      'browseEndpoint': {
                                        'browseId': 'VLPL_city_mix',
                                      },
                                    },
                                  },
                                },
                              ],
                            },
                          },
                          {
                            'musicCarouselShelfRenderer': {
                              'header': {
                                'musicCarouselShelfBasicHeaderRenderer': {
                                  'title': {
                                    'runs': [
                                      {'text': '空の棚'},
                                    ],
                                  },
                                },
                              },
                              'contents': const [],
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

        final shelves = YtmInnerTubeParser.parseBrowseShelves(json);
        expect(shelves, hasLength(1));
        expect(shelves.first.title, 'クイックピック');
        expect(shelves.first.browseId, 'FEmusic_quick_picks');
        expect(shelves.first.items, hasLength(2));

        final track = shelves.first.items[0];
        expect(track.videoId, 'vid_001');
        expect(track.title, 'Neon Drift');
        expect(track.artist, 'Pulse Artist');
        expect(track.album, 'Night EP');
        expect(
          track.artworkUrl,
          'https://yt3.googleusercontent.com/abc=w544-h544-l90-rj',
        );
        expect(track.isPlayable, isTrue);

        final collection = shelves.first.items[1];
        expect(collection.isPlayable, isFalse);
        expect(collection.isCollection, isTrue);
        expect(collection.browseId, 'VLPL_city_mix');
      },
    );

    test('parseBrowseTracks inherits header metadata on album track items', () {
      final json = {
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
                                {'text': 'Solaris Album'},
                              ],
                            },
                            'straplineTextOne': {
                              'runs': [
                                {'text': 'Nova Quartet'},
                              ],
                            },
                            'thumbnail': {
                              'musicThumbnailRenderer': {
                                'thumbnail': {
                                  'thumbnails': [
                                    {
                                      'url': 'https://lh3.googleusercontent.com/xyz=s226-c',
                                      'width': 226,
                                      'height': 226,
                                    },
                                  ],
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
            'secondaryContents': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'musicShelfRenderer': {
                      'contents': [
                        {
                          'musicResponsiveListItemRenderer': {
                            'playlistItemData': {'videoId': 'alb_track_1'},
                            'flexColumns': [
                              {
                                'musicResponsiveListItemFlexColumnRenderer': {
                                  'text': {
                                    'runs': [
                                      {'text': 'Opening Sky'},
                                    ],
                                  },
                                },
                              },
                              {
                                'musicResponsiveListItemFlexColumnRenderer': {
                                  'text': {
                                    'runs': [
                                      {'text': '4:12'},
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
      };

      final tracks = YtmInnerTubeParser.parseBrowseTracks(json);
      expect(tracks, hasLength(1));
      expect(tracks.first.videoId, 'alb_track_1');
      expect(tracks.first.title, 'Opening Sky');
      expect(tracks.first.artist, 'Nova Quartet');
      expect(tracks.first.album, 'Solaris Album');
      expect(tracks.first.durationSeconds, 252);
      expect(
        tracks.first.artworkUrl,
        'https://lh3.googleusercontent.com/xyz=w544-h544-l90-rj',
      );
    });

    test('parseSearchResults parses flexColumns metadata cleanly', () {
      final json = {
        'contents': {
          'tabbedSearchResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'selected': true,
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicShelfRenderer': {
                            'contents': [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {'videoId': 'srch_999'},
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'Starlight Highway'},
                                              ],
                                            },
                                          },
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': '曲'},
                                                {'text': ' • '},
                                                {'text': 'Orbit Synth'},
                                                {'text': ' • '},
                                                {'text': 'Future LP'},
                                                {'text': ' • '},
                                                {'text': '3:54'},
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

      final results = YtmInnerTubeParser.parseSearchResults(json);
      expect(results, hasLength(1));
      expect(results.first.videoId, 'srch_999');
      expect(results.first.title, 'Starlight Highway');
      expect(results.first.artist, 'Orbit Synth');
      expect(results.first.album, 'Future LP');
      expect(results.first.durationSeconds, 234);
    });

    test(
      'parseWatchNext extracts queue items and lyrics/related browseIds',
      () {
        final json = {
          'contents': {
            'singleColumnMusicWatchNextResultsRenderer': {
              'tabbedRenderer': {
                'watchNextTabbedResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'title': '次',
                        'content': {
                          'musicQueueRenderer': {
                            'content': {
                              'playlistPanelRenderer': {
                                'playlistId': 'RDAMVM_Q1',
                                'contents': [
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'q_1',
                                      'title': {
                                        'runs': [
                                          {'text': 'Queue One'},
                                        ],
                                      },
                                      'shortBylineText': {
                                        'runs': [
                                          {'text': 'Artist A'},
                                        ],
                                      },
                                      'lengthText': {
                                        'runs': [
                                          {'text': '3:15'},
                                        ],
                                      },
                                    },
                                  },
                                  {
                                    'playlistPanelVideoWrapperRenderer': {
                                      'primaryRenderer': {
                                        'playlistPanelVideoRenderer': {
                                          'videoId': 'q_2',
                                          'title': {
                                            'runs': [
                                              {'text': 'Queue Two'},
                                            ],
                                          },
                                          'longBylineText': {
                                            'runs': [
                                              {'text': 'Artist B • Album B'},
                                            ],
                                          },
                                          'lengthText': {
                                            'simpleText': '1:02:03',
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
                      },
                    },
                    {
                      'tabRenderer': {
                        'title': '歌詞',
                        'endpoint': {
                          'browseEndpoint': {'browseId': 'MPLYt_lyrics_123'},
                        },
                      },
                    },
                    {
                      'tabRenderer': {
                        'title': '関連',
                        'endpoint': {
                          'browseEndpoint': {'browseId': 'MPTRt_related_456'},
                        },
                      },
                    },
                  ],
                },
              },
            },
          },
        };

        final watchNext = YtmInnerTubeParser.parseWatchNext(json);
        expect(watchNext.playlistId, 'RDAMVM_Q1');
        expect(watchNext.lyricsBrowseId, 'MPLYt_lyrics_123');
        expect(watchNext.relatedBrowseId, 'MPTRt_related_456');
        expect(watchNext.queue, hasLength(2));
        expect(watchNext.queue[0].videoId, 'q_1');
        expect(watchNext.queue[0].durationSeconds, 195);
        expect(watchNext.queue[1].videoId, 'q_2');
        expect(watchNext.queue[1].artist, 'Artist B');
        expect(watchNext.queue[1].album, 'Album B');
        expect(watchNext.queue[1].durationSeconds, 3723);
      },
    );

    test('parseOfficialLyrics reads description shelf text and footer', () {
      final json = {
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicDescriptionShelfRenderer': {
                  'description': {
                    'runs': [
                      {'text': 'First line\nSecond line'},
                    ],
                  },
                  'footer': {
                    'runs': [
                      {'text': '出典: LyricFind'},
                    ],
                  },
                },
              },
            ],
          },
        },
      };

      final lyrics = YtmInnerTubeParser.parseOfficialLyrics(json);
      expect(lyrics, isNotNull);
      expect(lyrics!.text, 'First line\nSecond line');
      expect(lyrics.sourceFooter, '出典: LyricFind');
    });

    test(
      'parsePlayerStream picks highest-bitrate audio/mp4 and parses expiry',
      () {
        final json = {
          'playabilityStatus': {'status': 'OK'},
          'videoDetails': {'lengthSeconds': '210'},
          'streamingData': {
            'adaptiveFormats': [
              {
                'mimeType': 'audio/webm; codecs="opus"',
                'bitrate': 160000,
                'url': 'https://rr1.googlevideo.com/videoplayback?expire=1900000000&itag=251',
              },
              {
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 48000,
                'url': 'https://rr1.googlevideo.com/videoplayback?expire=1900000000&itag=139',
              },
              {
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 129000,
                'url': 'https://rr1.googlevideo.com/videoplayback?expire=1900000000&itag=140',
              },
            ],
          },
        };

        final stream = YtmInnerTubeParser.parsePlayerStream(
          json,
          requestedVideoId: 'vid_ok',
        );
        expect(stream, isNotNull);
        expect(stream!.url, contains('itag=140'));
        expect(stream.bitrate, 129000);
        expect(stream.isHls, isFalse);
        expect(stream.durationSeconds, 210);
        expect(
          stream.expiresAt,
          DateTime.fromMillisecondsSinceEpoch(1900000000 * 1000, isUtc: true),
        );
      },
    );

    test(
      'parsePlayerStream falls back to HLS and returns null when unplayable',
      () {
        final hlsJson = {
          'playabilityStatus': {'status': 'OK'},
          'streamingData': {
            'adaptiveFormats': const [],
            'hlsManifestUrl': 'https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1900000000',
          },
        };
        final hlsStream = YtmInnerTubeParser.parsePlayerStream(
          hlsJson,
          requestedVideoId: 'vid_hls',
        );
        expect(hlsStream, isNotNull);
        expect(hlsStream!.isHls, isTrue);

        final blockedJson = {
          'playabilityStatus': {
            'status': 'LOGIN_REQUIRED',
            'reason': 'Sign in',
          },
        };
        expect(
          YtmInnerTubeParser.parsePlayerStream(
            blockedJson,
            requestedVideoId: 'vid_blocked',
          ),
          isNull,
        );
        expect(
          YtmInnerTubeParser.extractPlayabilityReason(blockedJson),
          'Sign in',
        );
      },
    );
    test('parsePlayerStream extracts approxDurationMs, hlsUrl, and /expire/ path expiry', () {
      final json = {
        'playabilityStatus': {'status': 'OK'},
        'streamingData': {
          'hlsManifestUrl': 'https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1900000123/source/youtube/file/index.m3u8',
          'adaptiveFormats': [
            {
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 131072,
              'approxDurationMs': '239373',
              'url': 'https://rr1.googlevideo.com/videoplayback/expire/1900000456/itag/140',
            },
          ],
        },
      };

      final stream = YtmInnerTubeParser.parsePlayerStream(
        json,
        requestedVideoId: 'vid_dur',
      );
      expect(stream, isNotNull);
      expect(stream!.durationMs, 239373);
      expect(stream.durationSeconds, 239);
      expect(stream.effectiveDurationMs, 239373);
      expect(
        stream.hlsUrl,
        'https://manifest.googlevideo.com/api/manifest/hls_variant/expire/1900000123/source/youtube/file/index.m3u8',
      );
      expect(
        stream.expiresAt,
        DateTime.fromMillisecondsSinceEpoch(1900000456 * 1000, isUtc: true),
      );
      expect(
        YtmInnerTubeParser.parseStreamExpiry(stream.hlsUrl!),
        DateTime.fromMillisecondsSinceEpoch(1900000123 * 1000, isUtc: true),
      );
    });

    test('extractBestHlsAudioPlaylistUrl selects GROUP-ID="234" from master playlist', () {
      const master = '''
#EXTM3U
#EXT-X-INDEPENDENT-SEGMENTS
#EXT-X-MEDIA:URI="/audio_233.m3u8",TYPE=AUDIO,GROUP-ID="233",DEFAULT=YES
#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/audio_234.m3u8",TYPE=AUDIO,GROUP-ID="234",DEFAULT=NO
''';
      expect(
        YtmInnerTubeParser.extractBestHlsAudioPlaylistUrl(
          master,
          baseUrl: 'https://manifest.googlevideo.com/master.m3u8',
        ),
        'https://manifest.googlevideo.com/audio_234.m3u8',
      );
    });

    test('parseSearchResults joins Japanese multi-artist runs without bogus punctuation albums', () {
      final json = {
        'contents': {
          'tabbedSearchResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'selected': true,
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicShelfRenderer': {
                            'contents': [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {
                                    'videoId': 'vid_comma_1',
                                  },
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'Campus mode!!'},
                                              ],
                                            },
                                          },
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': '初星学園'},
                                                {'text': '、'},
                                                {'text': '倉本千奈'},
                                                {'text': ' • '},
                                                {'text': '初星BEST'},
                                                {'text': ' • '},
                                                {'text': '3:12'},
                                              ],
                                            },
                                          },
                                    },
                                  ],
                                },
                              },
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {
                                    'videoId': 'vid_comma_2',
                                  },
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'Solo Tune'},
                                              ],
                                            },
                                          },
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': '初星学園'},
                                                {'text': '、'},
                                                {'text': '篠澤 広'},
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

      final results = YtmInnerTubeParser.parseSearchResults(json);
      expect(results, hasLength(2));
      expect(results[0].artist, '初星学園、倉本千奈');
      expect(results[0].album, '初星BEST');
      expect(results[0].durationSeconds, 192);
      expect(results[1].artist, '初星学園、篠澤 広');
      expect(results[1].album, isNull);
    });

    test('extractContinuationToken extracts nextContinuationData and continuationCommand tokens', () {
      final legacyContJson = {
        'contents': {
          'singleColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {'musicCarouselShelfRenderer': {}},
                      ],
                      'continuations': [
                        {
                          'nextContinuationData': {
                            'continuation': 'token_next_data_1',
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
      expect(
        YtmInnerTubeParser.extractContinuationToken(legacyContJson),
        'token_next_data_1',
      );

      final commandContJson = {
        'continuationContents': {
          'sectionListContinuation': {
            'contents': [
              {'musicShelfRenderer': {}},
              {
                'continuationItemRenderer': {
                  'continuationEndpoint': {
                    'continuationCommand': {'token': 'token_command_2'},
                  },
                },
              },
            ],
          },
        },
      };
      expect(
        YtmInnerTubeParser.extractContinuationToken(commandContJson),
        'token_command_2',
      );
    });

    test('parseWatchNext strips Japanese 視聴 counts and trailing punctuation dots from queue metadata', () {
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
                                    'videoId': 'vid_watch_1',
                                    'title': {
                                      'runs': [
                                        {'text': 'HELP!!'},
                                      ],
                                    },
                                    'longBylineText': {
                                      'runs': [
                                        {'text': 'シズキ トア SHIZUKI TOA'},
                                        {'text': ' • '},
                                        {'text': '88万回視聴'},
                                      ],
                                    },
                                    'lengthText': {'simpleText': '3:08'},
                                  },
                                },
                                {
                                  'playlistPanelVideoRenderer': {
                                    'videoId': 'vid_watch_2',
                                    'title': {
                                      'runs': [
                                        {'text': 'ただ風を追いかけて'},
                                      ],
                                    },
                                    'longBylineText': {
                                      'runs': [
                                        {'text': 'ロビン・'},
                                      ],
                                    },
                                    'lengthText': {'simpleText': '2:04'},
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

      final res = YtmInnerTubeParser.parseWatchNext(watchNextJson);
      expect(res.queue, hasLength(2));
      expect(res.queue[0].artist, 'シズキ トア SHIZUKI TOA');
      expect(res.queue[0].album, isNull);
      expect(res.queue[1].artist, 'ロビン');
      expect(res.queue[1].album, isNull);
    });
  });

  group('Artwork URL sizing & ytimg letterbox detection', () {
    test('resolveSizedArtworkUrl picks 160, 360, and 544 buckets', () {
      const url = 'https://lh3.googleusercontent.com/art=w544-h544-l90-rj';
      expect(
        resolveSizedArtworkUrl(url, targetSize: 52),
        'https://lh3.googleusercontent.com/art=w160-h160-l90-rj',
      );
      expect(
        resolveSizedArtworkUrl(url, targetSize: 150),
        'https://lh3.googleusercontent.com/art=w360-h360-l90-rj',
      );
      expect(
        resolveSizedArtworkUrl(url, targetSize: 320),
        'https://lh3.googleusercontent.com/art=w544-h544-l90-rj',
      );
    });

    test('isLetterboxedYtimgThumbnail detects 4:3 ytimg thumbnails only', () {
      expect(
        isLetterboxedYtimgThumbnail('https://i.ytimg.com/vi/abc/hqdefault.jpg'),
        isTrue,
      );
      expect(
        isLetterboxedYtimgThumbnail(
          'https://i.ytimg.com/vi/abc/sddefault.jpg?sqp=foo',
        ),
        isTrue,
      );
      expect(
        isLetterboxedYtimgThumbnail('https://i.ytimg.com/vi/abc/default.webp'),
        isTrue,
      );
      expect(
        isLetterboxedYtimgThumbnail('https://i.ytimg.com/vi/abc/mqdefault.jpg'),
        isFalse,
      );
      expect(
        isLetterboxedYtimgThumbnail(
          'https://lh3.googleusercontent.com/art=w544-h544-l90-rj',
        ),
        isFalse,
      );
    });

    test('extractBestThumbnailUrl supports croppedSquare, playlistCustom, musicMulti, and foregroundThumbnail renderers', () {
      expect(
        YtmInnerTubeParser.extractBestThumbnailUrl({
          'croppedSquareThumbnailRenderer': {
            'thumbnail': {
              'thumbnails': [
                {
                  'url': 'https://yt3.ggpht.com/artist_avatar=s88-c-k-c0x00ffffff-no-rj',
                  'width': 88,
                  'height': 88,
                },
              ],
            },
          },
        }),
        'https://yt3.ggpht.com/artist_avatar=s544-c-k-c0x00ffffff-no-rj',
      );

      expect(
        YtmInnerTubeParser.extractBestThumbnailUrl({
          'playlistCustomThumbnailRenderer': {
            'thumbnail': {
              'thumbnails': [
                {
                  'url': '//www.gstatic.com/youtube/media/ytm/liked-songs-delhi-576.png',
                  'width': 576,
                  'height': 576,
                },
              ],
            },
          },
        }),
        'https://www.gstatic.com/youtube/media/ytm/liked-songs-delhi-576.png',
      );

      expect(
        YtmInnerTubeParser.extractBestThumbnailUrl({
          'musicMultiThumbnailRenderer': {
            'foregroundThumbnail': {
              'thumbnails': [
                {
                  'url': '/img/recap_highlight.png',
                  'width': 544,
                  'height': 544,
                },
              ],
            },
          },
        }),
        'https://music.youtube.com/img/recap_highlight.png',
      );
    });

    test('upscaleThumbnailUrl handles relative paths, ggpht, and circle-crop vs square upgrades', () {
      expect(
        YtmInnerTubeParser.upscaleThumbnailUrl('/youtubei/cover.png'),
        'https://music.youtube.com/youtubei/cover.png',
      );
      expect(
        YtmInnerTubeParser.upscaleThumbnailUrl(
          'https://lh3.googleusercontent.com/abc=s226-c',
        ),
        'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
      );
      expect(
        YtmInnerTubeParser.upscaleThumbnailUrl(
          'https://yt3.ggpht.com/user=s88-c-k-c0x00ffffff-no-rj',
          targetSize: 160,
        ),
        'https://yt3.ggpht.com/user=s160-c-k-c0x00ffffff-no-rj',
      );
    });

    test('resolveArtworkUrl proxies gstatic.com and ggpht.com on Web and preserves direct URLs natively', () {
      const gstatic =
          'https://www.gstatic.com/youtube/media/ytm/YEARLY_REVIEW_2026_544x544.png';
      const ggpht = 'https://yt3.ggpht.com/abc=s544-c-k-c0x00ffffff-no-rj';

      expect(
        YtmInnerTubeClient.resolveArtworkUrl(gstatic, isWeb: true),
        startsWith('/api/stream-proxy?url='),
      );
      expect(
        YtmInnerTubeClient.resolveArtworkUrl(ggpht, isWeb: true),
        startsWith('/api/stream-proxy?url='),
      );
      expect(
        YtmInnerTubeClient.resolveArtworkUrl(gstatic, isWeb: false),
        gstatic,
      );
      expect(YtmInnerTubeClient.resolveArtworkUrl(ggpht, isWeb: false), ggpht);
    });

    test('album items with overlay watchEndpoint stay collections instead of playable tracks', () {
      final browseJson = {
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
                                    {'text': 'もう一度聴く'},
                                  ],
                                },
                              },
                            },
                            'contents': [
                              {
                                'musicTwoRowItemRenderer': {
                                  'title': {
                                    'runs': [
                                      {
                                        'text': 'Still Still Stellar',
                                        'navigationEndpoint': {
                                          'browseEndpoint': {
                                            'browseId': 'MPREb_album_01',
                                          },
                                        },
                                      },
                                    ],
                                  },
                                  'subtitle': {
                                    'runs': [
                                      {'text': 'アルバム • 星街すいせい'},
                                    ],
                                  },
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'MPREb_album_01',
                                    },
                                  },
                                  'thumbnailOverlay': {
                                    'musicItemThumbnailOverlayRenderer': {
                                      'content': {
                                        'musicPlayButtonRenderer': {
                                          'playNavigationEndpoint': {
                                            'watchEndpoint': {
                                              'videoId': 'first_track_vid',
                                              'playlistId': 'OLAK5uy_album01',
                                            },
                                          },
                                        },
                                      },
                                    },
                                  },
                                },
                              },
                              {
                                'musicTwoRowItemRenderer': {
                                  'title': {
                                    'runs': [
                                      {
                                        'text': 'Title-Only Browse Album',
                                        'navigationEndpoint': {
                                          'browseEndpoint': {
                                            'browseId': 'MPREb_album_02',
                                          },
                                        },
                                      },
                                    ],
                                  },
                                  'subtitle': {
                                    'runs': [
                                      {'text': 'アルバム • Artist B'},
                                    ],
                                  },
                                  'thumbnailOverlay': {
                                    'musicItemThumbnailOverlayRenderer': {
                                      'content': {
                                        'musicPlayButtonRenderer': {
                                          'playNavigationEndpoint': {
                                            'watchEndpoint': {
                                              'videoId': 'first_track_vid2',
                                              'playlistId': 'OLAK5uy_album02',
                                            },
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

      final shelves = YtmInnerTubeParser.parseBrowseShelves(browseJson);
      expect(shelves, hasLength(1));
      expect(shelves.first.items, hasLength(2));

      final albumCard = shelves.first.items[0];
      expect(albumCard.title, 'Still Still Stellar');
      expect(albumCard.browseId, 'MPREb_album_01');
      expect(albumCard.videoId, isEmpty);
      expect(albumCard.playlistId, 'OLAK5uy_album01');
      expect(albumCard.isCollection, isTrue);
      expect(albumCard.isPlayable, isFalse);

      final titleBrowseAlbum = shelves.first.items[1];
      expect(titleBrowseAlbum.browseId, 'MPREb_album_02');
      expect(titleBrowseAlbum.videoId, isEmpty);
      expect(titleBrowseAlbum.isCollection, isTrue);
      expect(titleBrowseAlbum.isPlayable, isFalse);

      // 検索・一覧の musicResponsiveListItemRenderer 形式のアルバムも同様
      final searchJson = {
        'contents': {
          'tabbedSearchResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'selected': true,
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicShelfRenderer': {
                            'title': {
                              'runs': [
                                {'text': 'アルバム'},
                              ],
                            },
                            'contents': [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'MPREb_search_album',
                                    },
                                  },
                                  'overlay': {
                                    'musicItemThumbnailOverlayRenderer': {
                                      'content': {
                                        'musicPlayButtonRenderer': {
                                          'playNavigationEndpoint': {
                                            'watchEndpoint': {
                                              'videoId': 'search_first_vid',
                                              'playlistId': 'OLAK5uy_search',
                                            },
                                          },
                                        },
                                      },
                                    },
                                  },
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {'text': 'Specter'},
                                              ],
                                            },
                                          },
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {
                                            'text': {
                                              'runs': [
                                                {
                                                  'text':
                                                      'アルバム • 星街すいせい • 2023',
                                                },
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

      final searchItems = YtmInnerTubeParser.parseSearchResults(searchJson);
      expect(searchItems, hasLength(1));
      expect(searchItems.first.title, 'Specter');
      expect(searchItems.first.browseId, 'MPREb_search_album');
      expect(searchItems.first.videoId, isEmpty);
      expect(searchItems.first.isCollection, isTrue);
      expect(searchItems.first.isPlayable, isFalse);

      // 旧キャッシュから復元された videoId+browseId 混在アルバムもコレクション扱いになること
      const legacyCachedAlbum = YtmTrack(
        videoId: 'legacy_vid',
        title: 'Still Still Stellar',
        artist: '星街すいせい',
        browseId: 'MPREb_album_01',
      );
      expect(legacyCachedAlbum.isCollection, isTrue);
      expect(legacyCachedAlbum.isPlayable, isFalse);
      expect(
        quickAccessTrackKey(legacyCachedAlbum),
        quickAccessTrackKey(albumCard),
      );
    });

    // 実際のアルバムの応答（MPREb_hqiB0KumHYT「THE BOOK」・2026-12-16 取得）を
    // 見出しの再生ボタンと microformat だけに縮めたもの
    Map<String, dynamic> albumResponse({
      required bool withPlayButton,
      required bool withMicroformat,
    }) => {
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
                              {'text': 'THE BOOK'},
                            ],
                          },
                          'buttons': [
                            {'toggleButtonRenderer': <String, dynamic>{}},
                            if (withPlayButton)
                              {
                                'musicPlayButtonRenderer': {
                                  'playNavigationEndpoint': {
                                    'watchPlaylistEndpoint': {
                                      'playlistId': 'OLAK5uy_k4cmWyB5cAixdkEkidgnSKbtGX2PGt2Nc',
                                    },
                                  },
                                },
                              },
                            {'menuRenderer': <String, dynamic>{}},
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
      if (withMicroformat)
        'microformat': {
          'microformatDataRenderer': {
            'urlCanonical': 'https://music.youtube.com/playlist?list=OLAK5uy_k4cmWyB5cAixdkEkidgnSKbtGX2PGt2Nc',
          },
        },
    };

    test('parseCollectionHeader reads the album audioPlaylistId', () {
      // 再生ボタンから
      expect(
        YtmInnerTubeParser.parseCollectionHeader(
          albumResponse(withPlayButton: true, withMicroformat: false),
        ).audioPlaylistId,
        'OLAK5uy_k4cmWyB5cAixdkEkidgnSKbtGX2PGt2Nc',
      );
      // 再生ボタンが無ければ microformat の正規 URL から
      expect(
        YtmInnerTubeParser.parseCollectionHeader(
          albumResponse(withPlayButton: false, withMicroformat: true),
        ).audioPlaylistId,
        'OLAK5uy_k4cmWyB5cAixdkEkidgnSKbtGX2PGt2Nc',
      );
      // どちらも無ければ null
      expect(
        YtmInnerTubeParser.parseCollectionHeader(
          albumResponse(withPlayButton: false, withMicroformat: false),
        ).audioPlaylistId,
        isNull,
      );
    });
  });
}
