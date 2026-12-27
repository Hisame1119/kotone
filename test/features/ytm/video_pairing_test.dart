import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_pairing_matcher.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

class _PairingTestAdapter implements HttpClientAdapter {
  _PairingTestAdapter(this._responder);

  final dynamic Function(RequestOptions options, Map<String, dynamic> body)
  _responder;
  final List<({RequestOptions options, Map<String, dynamic> body})> calls = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bodyMap = options.data is Map
        ? Map<String, dynamic>.from(options.data as Map)
        : <String, dynamic>{};
    calls.add((options: options, body: bodyMap));
    final result = await _responder(options, bodyMap);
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

Map<String, dynamic> _panelVideo({
  required String videoId,
  required String title,
  required String artist,
  String? artistId,
  String? duration,
  required String musicVideoType,
}) {
  return {
    'videoId': videoId,
    'title': {
      'runs': [
        {'text': title},
      ],
    },
    'longBylineText': {
      'runs': [
        {
          'text': artist,
          if (artistId != null)
            'navigationEndpoint': {
              'browseEndpoint': {
                'browseId': artistId,
                'browseEndpointContextSupportedConfigs': {
                  'browseEndpointContextMusicConfig': {
                    'pageType': 'MUSIC_PAGE_TYPE_ARTIST',
                  },
                },
              },
            },
        },
      ],
    },
    if (duration != null)
      'lengthText': {
        'runs': [
          {'text': duration},
        ],
      },
    'navigationEndpoint': {
      'watchEndpoint': {
        'videoId': videoId,
        'watchEndpointMusicSupportedConfigs': {
          'watchEndpointMusicConfig': {'musicVideoType': musicVideoType},
        },
      },
    },
  };
}

Map<String, dynamic> _watchNextPayload(List<Map<String, dynamic>> contents) {
  return {
    'contents': {
      'singleColumnMusicWatchNextResultsRenderer': {
        'tabbedRenderer': {
          'watchNextTabbedResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'title': 'Up next',
                  'content': {
                    'musicQueueRenderer': {
                      'content': {
                        'playlistPanelRenderer': {'contents': contents},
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
}

Map<String, dynamic> _searchItem({
  required String videoId,
  required String title,
  required String artist,
  String? artistId,
  required String duration,
  required String musicVideoType,
  bool isExplicit = false,
}) {
  return {
    'musicResponsiveListItemRenderer': {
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
                        'watchEndpointMusicConfig': {
                          'musicVideoType': musicVideoType,
                        },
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
            'text': {
              'runs': [
                {
                  'text': artist,
                  if (artistId != null)
                    'navigationEndpoint': {
                      'browseEndpoint': {
                        'browseId': artistId,
                        'browseEndpointContextSupportedConfigs': {
                          'browseEndpointContextMusicConfig': {
                            'pageType': 'MUSIC_PAGE_TYPE_ARTIST',
                          },
                        },
                      },
                    },
                },
                {'text': ' • '},
                {'text': duration},
              ],
            },
          },
        },
      ],
      if (isExplicit)
        'badges': [
          {
            'musicInlineBadgeRenderer': {
              'icon': {'iconType': 'MUSIC_EXPLICIT_BADGE'},
            },
          },
        ],
    },
  };
}

Map<String, dynamic> _searchResponse(List<Map<String, dynamic>> items) {
  return {
    'contents': {
      'tabbedSearchResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'musicShelfRenderer': {'contents': items},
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

void main() {
  group('YtmMusicVideoType & YtmTrack serialization (A1)', () {
    test('parses all known wire types and preserves unknown', () {
      expect(
        YtmMusicVideoType.fromRaw('MUSIC_VIDEO_TYPE_ATV'),
        YtmMusicVideoType.atv,
      );
      expect(
        YtmMusicVideoType.fromRaw('MUSIC_VIDEO_TYPE_OMV'),
        YtmMusicVideoType.omv,
      );
      expect(
        YtmMusicVideoType.fromRaw('MUSIC_VIDEO_TYPE_UGC'),
        YtmMusicVideoType.ugc,
      );
      expect(
        YtmMusicVideoType.fromRaw('MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC'),
        YtmMusicVideoType.officialSourceMusic,
      );
      expect(
        YtmMusicVideoType.fromRaw('MUSIC_VIDEO_TYPE_PODCAST_EPISODE'),
        YtmMusicVideoType.podcastEpisode,
      );
      expect(
        YtmMusicVideoType.fromRaw('MUSIC_VIDEO_TYPE_FUTURE'),
        YtmMusicVideoType.unknown,
      );
      expect(YtmMusicVideoType.fromRaw(null), isNull);
    });

    test('round-trips musicVideoType in JSON and reads legacy JSON', () {
      const track = YtmTrack(
        videoId: 'abc12345678',
        title: 'Episode 1',
        artist: 'Host',
        itemType: YtmItemType.video,
        musicVideoType: YtmMusicVideoType.podcastEpisode,
      );
      final encoded = track.toJson();
      expect(encoded['musicVideoType'], 'podcastEpisode');
      expect(YtmTrack.fromJson(encoded), track);

      final legacy = Map<String, dynamic>.from(encoded)
        ..remove('musicVideoType');
      final decodedLegacy = YtmTrack.fromJson(legacy);
      expect(decodedLegacy.musicVideoType, isNull);
      expect(decodedLegacy.itemType, YtmItemType.video);
      expect(decodedLegacy.isVideoTrack, isTrue);
    });
  });

  group('parseWatchNext counterpart & segmentMap (A2)', () {
    test('extracts ATV -> OMV pair with positive intro offset', () {
      final json = _watchNextPayload([
        {
          'playlistPanelVideoWrapperRenderer': {
            'primaryRenderer': {
              'playlistPanelVideoRenderer': _panelVideo(
                videoId: 'song_1',
                title: 'Blue Sky',
                artist: 'Artist A',
                duration: '3:30',
                musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
              ),
            },
            'counterpart': [
              {
                'counterpartRenderer': {
                  'playlistPanelVideoRenderer': _panelVideo(
                    videoId: 'mv_1',
                    title: 'Blue Sky (Official Video)',
                    artist: 'Artist A',
                    duration: '3:45',
                    musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
                  ),
                },
                'segmentMap': {
                  'segment': [
                    {
                      'primaryVideoStartTimeMilliseconds': '1000',
                      'counterpartVideoStartTimeMilliseconds': '13000',
                    },
                  ],
                },
              },
            ],
          },
        },
      ]);

      final result = YtmInnerTubeParser.parseWatchNext(json);
      expect(result.panelHasCounterpartSupport, isTrue);
      expect(result.panelPrimaryVideoIds, contains('song_1'));
      expect(result.wrappedPrimaryVideoIds, contains('song_1'));
      final pair = result.counterpartsByPrimaryId['song_1'];
      expect(pair, isNotNull);
      expect(pair!.counterpart.videoId, 'mv_1');
      expect(pair.counterpart.musicVideoType, YtmMusicVideoType.omv);
      expect(pair.rawOffsetMs, 12000);
    });

    test('extracts OMV -> ATV pair and normalizes offset sign in resolveTrackPairing', () async {
      final adapter = _PairingTestAdapter((_, _) => {});
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(dio: dio, isWeb: false);

      final watchNext = YtmInnerTubeParser.parseWatchNext(
        _watchNextPayload([
          {
            'playlistPanelVideoWrapperRenderer': {
              'primaryRenderer': {
                'playlistPanelVideoRenderer': _panelVideo(
                  videoId: 'mv_2',
                  title: 'Night Drive (Official Music Video)',
                  artist: 'Artist B',
                  duration: '4:00',
                  musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
                ),
              },
              'counterpart': [
                {
                  'counterpartRenderer': {
                    'playlistPanelVideoRenderer': _panelVideo(
                      videoId: 'song_2',
                      title: 'Night Drive',
                      artist: 'Artist B',
                      duration: '3:50',
                      musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
                    ),
                  },
                  'segmentMap': {
                    'segment': [
                      {
                        'primaryVideoStartTimeMilliseconds': '10000',
                        'counterpartVideoStartTimeMilliseconds': '0',
                      },
                    ],
                  },
                },
              ],
            },
          },
        ]),
      );

      final mvTrack = watchNext.queue.first;
      final pairing = await client.resolveTrackPairing(
        mvTrack,
        watchNext: watchNext,
      );
      expect(pairing.kind, YtmTrackMediaKind.paired);
      expect(pairing.canonicalTrack.videoId, 'song_2');
      expect(pairing.videoTrack?.videoId, 'mv_2');
      // videoPos = songPos + 10000 (MV has 10s intro)
      expect(pairing.videoOffsetMs, 10000);
      expect(pairing.toVideoPositionMs(5000), 15000);
      expect(pairing.toSongPositionMs(15000), 5000);
      expect(pairing.lyricsOffsetAdjustmentMs(PlayerMediaMode.video), -10000);
      expect(pairing.lyricsOffsetAdjustmentMs(PlayerMediaMode.song), 0);
      expect(adapter.calls, isEmpty);
    });
  });

  group('YtmPairingMatcher strict matching (A3)', () {
    const song = YtmTrack(
      videoId: 'song_a',
      title: 'Starlight (feat. Guest)',
      artist: 'Neon Band',
      artists: [YtmArtistRef(name: 'Neon Band', browseId: 'UC_NEON')],
      durationSeconds: 200,
      itemType: YtmItemType.song,
      musicVideoType: YtmMusicVideoType.atv,
    );

    test('matches official music video with markers and artist prefix', () {
      const omv = YtmTrack(
        videoId: 'mv_a',
        title: 'Neon Band - Starlight (Official Music Video) [4K]',
        artist: 'Neon Band',
        artists: [YtmArtistRef(name: 'Neon Band', browseId: 'UC_NEON')],
        durationSeconds: 225,
        itemType: YtmItemType.video,
        musicVideoType: YtmMusicVideoType.omv,
      );
      expect(YtmPairingMatcher.pickSureVideo(song, [omv]), omv);
    });

    test('rejects UGC and mismatched variant keywords including remixed', () {
      const ugc = YtmTrack(
        videoId: 'ugc_a',
        title: 'Starlight',
        artist: 'Neon Band',
        artists: [YtmArtistRef(name: 'Neon Band', browseId: 'UC_NEON')],
        durationSeconds: 200,
        itemType: YtmItemType.video,
        musicVideoType: YtmMusicVideoType.ugc,
      );
      const remixedOmv = YtmTrack(
        videoId: 'mv_remixed',
        title: 'Starlight (Remixed)',
        artist: 'Neon Band',
        artists: [YtmArtistRef(name: 'Neon Band', browseId: 'UC_NEON')],
        durationSeconds: 200,
        itemType: YtmItemType.video,
        musicVideoType: YtmMusicVideoType.omv,
      );
      expect(YtmPairingMatcher.pickSureVideo(song, [ugc, remixedOmv]), isNull);
    });
  });

  group('YtmInnerTubeClient signed-out fallback & suppression (A3, A4)', () {
    final creds = YtmAuthCredentials(
      rawCookie: 'SAPISID=secret_sapisid; SID=secret_sid',
      sapisid: 'secret_sapisid',
      savedAt: DateTime.utc(2026, 12, 24),
    );

    test('signed-out search strips all auth headers and visitorData', () async {
      final adapter = _PairingTestAdapter((options, body) {
        if (options.uri.path.endsWith('/next')) {
          return {
            'responseContext': {'visitorData': 'SIGNED_IN_VISITOR_TOKEN'},
            ..._watchNextPayload([
              {
                'playlistPanelVideoRenderer': _panelVideo(
                  videoId: 'song_free',
                  title: 'Echoes',
                  artist: 'Duo',
                  artistId: 'UC_DUO',
                  duration: '3:20',
                  musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
                ),
              },
            ]),
          };
        }
        return _searchResponse([
          _searchItem(
            videoId: 'mv_free',
            title: 'Echoes (Official Video)',
            artist: 'Duo',
            artistId: 'UC_DUO',
            duration: '3:30',
            musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
          ),
        ]);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => creds,
      );

      const song = YtmTrack(
        videoId: 'song_free',
        title: 'Echoes',
        artist: 'Duo',
        artists: [YtmArtistRef(name: 'Duo', browseId: 'UC_DUO')],
        durationSeconds: 200,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );

      final pairing = await client.resolveTrackPairing(song);
      expect(pairing.kind, YtmTrackMediaKind.paired);
      expect(pairing.canonicalTrack.videoId, 'song_free');
      expect(pairing.videoTrack?.videoId, 'mv_free');
      expect(pairing.videoOffsetMs, 0);
      expect(pairing.fromOfficialCounterpart, isFalse);

      final nextCall = adapter.calls.firstWhere(
        (c) => c.options.uri.path.endsWith('/next'),
      );
      expect(nextCall.body['enablePersistentPlaylistPanel'], isTrue);

      final searchCall = adapter.calls.firstWhere(
        (c) => c.options.uri.path.endsWith('/search'),
      );
      expect(searchCall.options.headers.containsKey('Cookie'), isFalse);
      expect(searchCall.options.headers.containsKey('Authorization'), isFalse);
      expect(
        searchCall.options.headers.containsKey('X-Goog-AuthUser'),
        isFalse,
      );
      expect(
        searchCall.options.headers.containsKey('X-Goog-Visitor-Id'),
        isFalse,
      );
      final clientCtx =
          (searchCall.body['context'] as Map)['client'] as Map<String, dynamic>;
      expect(clientCtx.containsKey('visitorData'), isFalse);
    });

    test('suppresses search fallback only when target track is in counterpart-capable panel', () async {
      var searchCalls = 0;
      final adapter = _PairingTestAdapter((options, body) {
        if (options.uri.path.endsWith('/search')) {
          searchCalls++;
          return _searchResponse([
            _searchItem(
              videoId: 'mv_missing',
              title: 'Absent Song (Official Video)',
              artist: 'Band Z',
              artistId: 'UC_Z',
              duration: '3:05',
              musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
            ),
          ]);
        }
        return {};
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(dio: dio, isWeb: false);

      final watchNext = YtmInnerTubeParser.parseWatchNext(
        _watchNextPayload([
          {
            'playlistPanelVideoWrapperRenderer': {
              'primaryRenderer': {
                'playlistPanelVideoRenderer': _panelVideo(
                  videoId: 'other_song',
                  title: 'Other Song',
                  artist: 'Other',
                  duration: '3:00',
                  musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
                ),
              },
              'counterpart': [
                {
                  'counterpartRenderer': {
                    'playlistPanelVideoRenderer': _panelVideo(
                      videoId: 'other_mv',
                      title: 'Other Song (Official Video)',
                      artist: 'Other',
                      duration: '3:05',
                      musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
                    ),
                  },
                },
              ],
            },
          },
          {
            'playlistPanelVideoRenderer': _panelVideo(
              videoId: 'present_song_no_mv',
              title: 'No MV Song',
              artist: 'Band Z',
              duration: '3:00',
              musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
            ),
          },
        ]),
      );

      // Track present in panel with counterpart support -> skip fallback search.
      const presentSong = YtmTrack(
        videoId: 'present_song_no_mv',
        title: 'No MV Song',
        artist: 'Band Z',
        artists: [YtmArtistRef(name: 'Band Z', browseId: 'UC_Z')],
        durationSeconds: 180,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );
      final suppressed = await client.resolveTrackPairing(
        presentSong,
        watchNext: watchNext,
      );
      expect(suppressed.kind, YtmTrackMediaKind.songOnly);
      expect(suppressed.canSwitchToVideo, isFalse);
      expect(searchCalls, 0);

      // Track NOT in panel even though another track had a wrapper -> DO fallback search.
      const absentSong = YtmTrack(
        videoId: 'absent_song',
        title: 'Absent Song',
        artist: 'Band Z',
        artists: [YtmArtistRef(name: 'Band Z', browseId: 'UC_Z')],
        durationSeconds: 180,
        itemType: YtmItemType.song,
        musicVideoType: YtmMusicVideoType.atv,
      );
      final resolved = await client.resolveTrackPairing(
        absentSong,
        watchNext: watchNext,
      );
      expect(searchCalls, 1);
      expect(resolved.kind, YtmTrackMediaKind.paired);
      expect(resolved.videoTrack?.videoId, 'mv_missing');
    });

    test(
      'UGC and podcast episodes stay videoOnly without search calls',
      () async {
        var searchCalls = 0;
        final adapter = _PairingTestAdapter((_, _) {
          searchCalls++;
          return {};
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final client = YtmInnerTubeClient(dio: dio, isWeb: false);

        const ugc = YtmTrack(
          videoId: 'ugc_video_1',
          title: 'Fan Upload',
          artist: 'User',
          durationSeconds: 180,
          itemType: YtmItemType.video,
          musicVideoType: YtmMusicVideoType.ugc,
        );
        final ugcPairing = await client.resolveTrackPairing(ugc);
        expect(ugcPairing.kind, YtmTrackMediaKind.videoOnly);
        expect(ugcPairing.canSwitchToVideo, isTrue);
        expect(ugcPairing.isVideoOnly, isTrue);

        const episode = YtmTrack(
          videoId: 'ep_video_01',
          title: 'Podcast Ep 1',
          artist: 'Show',
          durationSeconds: 1200,
          itemType: YtmItemType.video,
          musicVideoType: YtmMusicVideoType.podcastEpisode,
        );
        final epPairing = await client.resolveTrackPairing(episode);
        expect(epPairing.kind, YtmTrackMediaKind.videoOnly);
        expect(searchCalls, 0);
      },
    );
  });
  group('resolveActiveMediaMode video support gate', () {
    const song = YtmTrack(
      videoId: 'mode_song_1',
      title: 'Song',
      artist: 'Artist',
      durationSeconds: 180,
      itemType: YtmItemType.song,
      musicVideoType: YtmMusicVideoType.atv,
    );
    const video = YtmTrack(
      videoId: 'mode_video1',
      title: 'Song (MV)',
      artist: 'Artist',
      durationSeconds: 190,
      itemType: YtmItemType.video,
      musicVideoType: YtmMusicVideoType.omv,
    );

    test('unsupported video always resolves to song mode', () {
      const paired = YtmTrackPairing.paired(songTrack: song, videoTrack: video);
      expect(
        resolveActiveMediaMode(paired, true, videoSupported: false),
        PlayerMediaMode.song,
      );
      expect(
        resolveActiveMediaMode(
          const YtmTrackPairing.videoOnly(video),
          null,
          videoSupported: false,
        ),
        PlayerMediaMode.song,
      );
      expect(
        resolveActiveMediaMode(
          null,
          true,
          videoSupported: false,
          fallbackTrack: video,
        ),
        PlayerMediaMode.song,
      );
    });

    test('supported video keeps the existing defaults', () {
      const paired = YtmTrackPairing.paired(songTrack: song, videoTrack: video);
      expect(
        resolveActiveMediaMode(paired, true, videoSupported: true),
        PlayerMediaMode.video,
      );
      expect(
        resolveActiveMediaMode(
          const YtmTrackPairing.videoOnly(video),
          null,
          videoSupported: true,
        ),
        PlayerMediaMode.video,
      );
      expect(
        resolveActiveMediaMode(
          null,
          null,
          videoSupported: true,
          fallbackTrack: video,
        ),
        PlayerMediaMode.video,
      );
    });
  });
}
