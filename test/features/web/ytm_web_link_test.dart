import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/core/platform/web_location.dart';
import 'package:ytm_lyrics_ios/core/platform/web_runtime.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_podcast_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_url_resolve_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_episode_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_web_link.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_artist_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_podcast_show_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/web_link_launch_host.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _FakeWebLocationBridge implements WebLocationBridge {
  _FakeWebLocationBridge(this.uri);

  Uri uri;
  final List<String> replacedHashes = [];

  @override
  Uri currentUri() => uri;

  @override
  void replacePathWithHash(String hashRoute) {
    replacedHashes.add(hashRoute);
  }
}

class _FakeLinkYtmApi
    implements YtmApiClient, YtmUrlResolveApi, YtmPodcastApi, YtmLiveStreamApi {
  final List<({String videoId, String? playlistId})> watchNextCalls = [];
  final List<Uri> resolveUrlCalls = [];

  Future<YtmWatchNextResult> Function(String videoId, String? playlistId)?
  onWatchNext;
  Future<YtmResolvedBrowseTarget?> Function(Uri url)? onResolveUrl;

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    watchNextCalls.add((videoId: videoId, playlistId: playlistId));
    if (onWatchNext != null) {
      return onWatchNext!(videoId, playlistId);
    }
    return const YtmWatchNextResult(queue: []);
  }

  @override
  Future<YtmResolvedBrowseTarget?> resolveUrl(
    Uri url, {
    CancelToken? cancelToken,
  }) async {
    resolveUrlCalls.add(url);
    if (onResolveUrl != null) {
      return onResolveUrl!(url);
    }
    return null;
  }

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.com/audio/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: track?.durationSeconds ?? 210,
  );

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.com/live/audio.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 128000,
    isLive: true,
  );

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => Stream.value(const []);

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => Stream.value(
    YtmCollectionPage(
      header: YtmCollectionHeader(title: 'Loaded $browseId'),
      items: const [],
    ),
  );

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => YtmArtistPage(name: 'Artist $browseId', shelves: const []);

  @override
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<void> setArtistSubscription(
    String channelId, {
    required bool subscribed,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async => false;

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmAccountInfo?> fetchAccountInfo({
    overrideCredentials,
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async => const YtmLibraryPage(shelves: []);

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async => false;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmEpisodeDetail> fetchEpisode(
    String episodeBrowseId, {
    CancelToken? cancelToken,
  }) async => YtmEpisodeDetail(
    episode: YtmEpisode(
      track: YtmTrack(
        videoId: episodeBrowseId.substring(4),
        title: 'Episode',
        artist: 'Show',
        episodeBrowseId: episodeBrowseId,
      ),
    ),
  );

  @override
  Future<YtmPodcastShowPage> fetchPodcastShow(
    String showBrowseId, {
    CancelToken? cancelToken,
  }) async => YtmPodcastShowPage(
    header: YtmCollectionHeader(title: 'Show $showBrowseId'),
    list: const YtmEpisodeList(),
  );

  @override
  Future<YtmEpisodeList> fetchPodcastEpisodes(
    String token, {
    CancelToken? cancelToken,
  }) async => const YtmEpisodeList();

  @override
  Future<void> setEpisodeSavedForLater(
    String videoId, {
    required bool saved,
    String? markUnplayedToken,
    CancelToken? cancelToken,
  }) async {}
}

class _SilentLyricsRepository extends LyricsRepository {
  _SilentLyricsRepository() : super(providers: const []);
}

Future<
  ({
    ProviderContainer container,
    GoRouter router,
    _FakeWebLocationBridge bridge,
    _FakeLinkYtmApi api,
    MockAudioBackend backend,
  })
>
_pumpWebApp(
  WidgetTester tester, {
  required Uri initialUri,
  StartupTab startupTab = StartupTab.home,
  bool isTvMode = false,
  _FakeLinkYtmApi? api,
}) async {
  SharedPreferences.setMockInitialValues({});
  resetWebLinkLaunchGuardForTest();
  final bridge = _FakeWebLocationBridge(initialUri);
  final fakeApi = api ?? _FakeLinkYtmApi();
  final backend = MockAudioBackend();

  final container = ProviderContainer(
    overrides: [
      webLocationBridgeProvider.overrideWithValue(bridge),
      ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
      audioBackendProvider.overrideWithValue(backend),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      lyricsRepositoryProvider.overrideWithValue(_SilentLyricsRepository()),
      onlineCheckerProvider.overrideWithValue(() async => true),
      initialStartupTabProvider.overrideWithValue(startupTab),
      isTvModeProvider.overrideWithValue(isTvMode),
    ],
  );
  addTearDown(() {
    backend.dispose();
    container.dispose();
  });

  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      key: UniqueKey(),
      container: container,
      child: MaterialApp.router(
        locale: const Locale('ja'),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildYtmDarkTheme(),
        routerConfig: router,
        builder: (context, child) => WebLinkLaunchHost(child: child!),
      ),
    ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));

  return (
    container: container,
    router: router,
    bridge: bridge,
    api: fakeApi,
    backend: backend,
  );
}

void main() {
  setUp(() {
    debugIsWebOverride = true;
    resetWebLinkLaunchGuardForTest();
  });

  tearDown(() {
    debugIsWebOverride = null;
    resetWebLinkLaunchGuardForTest();
  });

  group('parseYtmWebLink', () {
    test('parses songs and videos across watch, short, shorts, live, embed', () {
      for (final raw in [
        'https://music.hisameria.com/watch?v=dQw4w9WgXcQ',
        'https://music.hisameria.com/watch?si=xyz&v=dQw4w9WgXcQ&feature=share',
        'https://music.hisameria.com/dQw4w9WgXcQ?si=abc',
        'https://music.hisameria.com/shorts/dQw4w9WgXcQ?feature=share',
        'https://music.hisameria.com/live/dQw4w9WgXcQ?si=abc',
        'https://music.hisameria.com/embed/dQw4w9WgXcQ',
      ]) {
        final result = parseYtmWebLink(Uri.parse(raw));
        expect(
          result,
          isA<YtmWebLinkMatched>().having(
            (r) => r.target,
            'target',
            const YtmWebLinkSong(videoId: 'dQw4w9WgXcQ'),
          ),
          reason: raw,
        );
      }
    });

    test('parses t= start offsets and rejects malformed or zero values', () {
      expect(parseYtmStartSeconds('90'), 90);
      expect(parseYtmStartSeconds('90s'), 90);
      expect(parseYtmStartSeconds('1m30s'), 90);
      expect(parseYtmStartSeconds('1h2m3s'), 3723);
      expect(parseYtmStartSeconds('1H2M3S'), 3723);
      expect(parseYtmStartSeconds('2m'), 120);
      expect(parseYtmStartSeconds('1h'), 3600);
      for (final bad in [
        null,
        '',
        '0',
        '0s',
        '-5',
        'abc',
        '1x',
        '1s1m',
        'm',
        '99999999999',
      ]) {
        expect(parseYtmStartSeconds(bad), 0, reason: '$bad');
      }

      final parsed = parseYtmWebLink(
        Uri.parse(
          'https://music.hisameria.com/watch?v=dQw4w9WgXcQ&t=1m30s&list=VLPLabc_1&si=track',
        ),
      );
      expect(
        (parsed as YtmWebLinkMatched).target,
        const YtmWebLinkSong(
          videoId: 'dQw4w9WgXcQ',
          playlistId: 'PLabc_1',
          startSeconds: 90,
        ),
      );
    });

    test('filters song list= to shareable lists and strips leading VL', () {
      expect(filterShareableSongPlaylistId('PLabc_1'), 'PLabc_1');
      expect(filterShareableSongPlaylistId('VLPLabc_1'), 'PLabc_1');
      expect(filterShareableSongPlaylistId('OLAK5uy_abc'), 'OLAK5uy_abc');
      expect(filterShareableSongPlaylistId('VLOLAK5uy_abc'), 'OLAK5uy_abc');
      expect(filterShareableSongPlaylistId('RDCLAK5uy_abc'), 'RDCLAK5uy_abc');
      for (final ignored in [
        'RDAMVMdQw4w9WgXcQ',
        'RDMM',
        'LM',
        'LL',
        'WL',
        'SE',
        'PL',
        'OLAK5uy_',
        '',
      ]) {
        expect(filterShareableSongPlaylistId(ignored), isNull, reason: ignored);
      }
    });

    test(
      'parses playlist, album OLAK5uy_, browse, channel, podcast, handle',
      () {
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/playlist?list=PLabc&si=1'),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkCollection(
            browseId: 'VLPLabc',
            itemType: YtmItemType.playlist,
          ),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse(
              'https://music.hisameria.com/watch?list=VLPLabc&feature=share',
            ),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkCollection(
            browseId: 'VLPLabc',
            itemType: YtmItemType.playlist,
          ),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/playlist?list=OLAK5uy_xyz'),
          ) as YtmWebLinkMatched).target,
          YtmWebLinkResolve(
            resolveUri: Uri.parse(
              'https://music.youtube.com/playlist?list=OLAK5uy_xyz',
            ),
            kind: YtmWebLinkResolveKind.albumPlaylist,
          ),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/browse/MPREb_123'),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkCollection(
            browseId: 'MPREb_123',
            itemType: YtmItemType.album,
          ),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/browse/VLPLxyz'),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkCollection(
            browseId: 'VLPLxyz',
            itemType: YtmItemType.playlist,
          ),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse(
              'https://music.hisameria.com/browse/UCuAXFkgsw1L7xaCfnd5JJOw',
            ),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkArtist(browseId: 'UCuAXFkgsw1L7xaCfnd5JJOw'),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse(
              'https://music.hisameria.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw/releases',
            ),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkArtist(browseId: 'UCuAXFkgsw1L7xaCfnd5JJOw'),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/browse/MPSPPLshow1'),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkPodcastShow(browseId: 'VLPLshow1'),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/browse/MPEDdQw4w9WgXcQ'),
          ) as YtmWebLinkMatched).target,
          const YtmWebLinkPodcastEpisode(
            videoId: 'dQw4w9WgXcQ',
            episodeBrowseId: 'MPEDdQw4w9WgXcQ',
          ),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/@t.m.revolution'),
          ) as YtmWebLinkMatched).target,
          YtmWebLinkResolve(
            resolveUri: Uri.parse('https://music.youtube.com/@t.m.revolution'),
            kind: YtmWebLinkResolveKind.handle,
          ),
        );
        expect(
          (parseYtmWebLink(
            Uri.parse('https://music.hisameria.com/@t.m.revolution/videos'),
          ) as YtmWebLinkMatched).target,
          YtmWebLinkResolve(
            resolveUri: Uri.parse('https://music.youtube.com/@t.m.revolution'),
            kind: YtmWebLinkResolveKind.handle,
          ),
        );
      },
    );

    test('treats normal entry, /index.html, and app routes as none', () {
      for (final raw in [
        'https://music.hisameria.com/',
        'https://music.hisameria.com/#/home',
        'https://music.hisameria.com/#/search',
        'https://music.hisameria.com/index.html',
        'https://music.hisameria.com/index.html#/search',
        'https://music.hisameria.com/home',
        'https://music.hisameria.com/library/history',
      ]) {
        expect(
          parseYtmWebLink(Uri.parse(raw)),
          isA<YtmWebLinkNone>(),
          reason: raw,
        );
      }
    });

    test('treats malformed or unsupported paths as unsupported', () {
      for (final raw in [
        'https://music.hisameria.com/feed/history',
        'https://music.hisameria.com/watch?v=short',
        'https://music.hisameria.com/playlist?list=LM',
        'https://music.hisameria.com/playlist?list=RDAMVMdQw4w9WgXcQ',
        'https://music.hisameria.com/browse/FEmusic_home',
        'https://music.hisameria.com/channel/not_a_channel',
        'https://music.hisameria.com/@',
        'https://music.hisameria.com/@foo/bar.js',
        'https://music.hisameria.com/@foo/videos/extra',
        'https://music.hisameria.com/watch?v=%FF',
        'https://music.hisameria.com/playlist?list=%E3%81',
        'https://music.hisameria.com/@%FF',
      ]) {
        expect(
          parseYtmWebLink(Uri.parse(raw)),
          isA<YtmWebLinkUnsupported>(),
          reason: raw,
        );
      }
    });
  });

  group('InnerTube resolve_url and watchNext fixtures', () {
    test('parseResolvedBrowseTarget handles real-shaped handle, OLAK5uy_, and FEmusic_home responses', () {
      final handleJson = <String, dynamic>{
        'endpoint': {
          'browseEndpoint': {
            'browseId': 'UCBNOzZyvrP265DFInTvnLYw',
            'canonicalBaseUrl': '/@t.m.revolution',
          },
        },
      };
      expect(
        parseResolvedBrowseTarget(handleJson),
        const YtmResolvedBrowseTarget(browseId: 'UCBNOzZyvrP265DFInTvnLYw'),
      );

      final albumJson = <String, dynamic>{
        'endpoint': {
          'browseEndpoint': {
            'browseId': 'MPREb_dcYZhAh5urI',
            'params': 'ggMrGilPTEFLNXV5X25tRFVzV09Nb0VjejBTc1Zx',
          },
        },
      };
      expect(
        parseResolvedBrowseTarget(albumJson),
        const YtmResolvedBrowseTarget(
          browseId: 'MPREb_dcYZhAh5urI',
          browseParams: 'ggMrGilPTEFLNXV5X25tRFVzV09Nb0VjejBTc1Zx',
        ),
      );

      final unknownHandleJson = <String, dynamic>{
        'endpoint': {
          'browseEndpoint': {'browseId': 'FEmusic_home'},
        },
      };
      expect(parseResolvedBrowseTarget(unknownHandleJson), isNull);
    });

    test('parseWatchNext marks live badge items as isLiveStream and matchWatchNextTrackForLink matches counterparts', () {
      final liveWatchNextJson = <String, dynamic>{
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
                                    'videoId': 'live1234567',
                                    'title': {
                                      'runs': [
                                        {'text': '24/7 Live Radio'},
                                      ],
                                    },
                                    'shortBylineText': {
                                      'runs': [
                                        {'text': 'Radio Channel'},
                                      ],
                                    },
                                    'badges': [
                                      {
                                        'liveBadgeRenderer': {
                                          'label': {
                                            'runs': [
                                              {'text': 'LIVE'},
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
      final parsed = YtmInnerTubeParser.parseWatchNext(liveWatchNextJson);
      expect(parsed.queue, hasLength(1));
      expect(parsed.queue.single.isLiveStream, isTrue);

      const primary = YtmTrack(
        videoId: 'atv12345678',
        title: 'Song ATV',
        artist: 'Artist',
      );
      const mv = YtmTrack(
        videoId: 'omv12345678',
        title: 'Song MV',
        artist: 'Artist',
      );
      const other = YtmTrack(
        videoId: 'oth12345678',
        title: 'Other Song',
        artist: 'Artist',
      );
      const watchNext = YtmWatchNextResult(
        queue: [primary, other],
        counterpartsByPrimaryId: {
          'atv12345678': YtmCounterpartPair(
            primaryVideoId: 'atv12345678',
            counterpart: mv,
          ),
        },
      );
      final matched = matchWatchNextTrackForLink(
        watchNext,
        'omv12345678',
        useQueue: true,
      );
      expect(matched, isNotNull);
      expect(matched!.track.videoId, 'omv12345678');
      expect(matched.queue.map((t) => t.videoId), [
        'omv12345678',
        'oth12345678',
      ]);
    });
  });

  group('WebLinkLaunchHost and router integration', () {
    testWidgets(
      'song link with t= and list= opens full-screen player, strips VL, sets queue/start, and normalizes URL once',
      (tester) async {
        const song1 = YtmTrack(
          videoId: 'dQw4w9WgXcQ',
          title: 'Never Gonna Give You Up',
          artist: 'Rick Astley',
          durationSeconds: 213,
        );
        const song2 = YtmTrack(
          videoId: 'abc12345678',
          title: 'Second Track',
          artist: 'Rick Astley',
          durationSeconds: 200,
        );
        final api = _FakeLinkYtmApi()
          ..onWatchNext = (videoId, playlistId) async {
            return const YtmWatchNextResult(queue: [song1, song2]);
          };

        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse(
            'https://music.hisameria.com/watch?v=dQw4w9WgXcQ&t=1m30s&list=VLPLtest1&si=abc',
          ),
          startupTab: StartupTab.search,
          api: api,
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(env.router.routeInformationProvider.value.uri.path, '/home');
        expect(env.bridge.replacedHashes, ['/home']);
        expect(api.watchNextCalls.first, (
          videoId: 'dQw4w9WgXcQ',
          playlistId: 'PLtest1',
        ));
        final playerState = env.container.read(playerControllerProvider);
        expect(playerState.currentTrack?.videoId, 'dQw4w9WgXcQ');
        expect(playerState.queue.map((t) => t.videoId), [
          'dQw4w9WgXcQ',
          'abc12345678',
        ]);
        expect(env.backend.currentPositionMs, 90000);
        expect(
          env.container.read(playerOverlayControllerProvider).progress,
          greaterThan(0.0),
        );
      },
    );

    testWidgets(
      'song link falls back to single track when list= watchNext throws',
      (tester) async {
        const song = YtmTrack(
          videoId: 'dQw4w9WgXcQ',
          title: 'Fallback Song',
          artist: 'Artist',
          durationSeconds: 180,
        );
        final api = _FakeLinkYtmApi()
          ..onWatchNext = (videoId, playlistId) async {
            if (playlistId != null) {
              throw DioException(requestOptions: RequestOptions());
            }
            return const YtmWatchNextResult(queue: [song]);
          };

        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse(
            'https://music.hisameria.com/watch?v=dQw4w9WgXcQ&list=PLprivate',
          ),
          api: api,
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(api.watchNextCalls.length, greaterThanOrEqualTo(2));
        expect(api.watchNextCalls[0].playlistId, 'PLprivate');
        expect(api.watchNextCalls[1].playlistId, isNull);
        final playerState = env.container.read(playerControllerProvider);
        expect(playerState.currentTrack?.videoId, 'dQw4w9WgXcQ');
        expect(playerState.queue.map((t) => t.videoId), ['dQw4w9WgXcQ']);
      },
    );

    testWidgets(
      'unplayable track shows not-found message and does not expand player',
      (tester) async {
        const unplayable = YtmTrack(
          videoId: 'dQw4w9WgXcQ',
          title: 'Collection Only',
          artist: 'Artist',
          browseId: 'MPREb_123',
        );
        final api = _FakeLinkYtmApi()
          ..onWatchNext = (_, _) async =>
              const YtmWatchNextResult(queue: [unplayable]);

        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse('https://music.hisameria.com/dQw4w9WgXcQ'),
          api: api,
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          env.container.read(playerControllerProvider).currentTrack,
          isNull,
        );
        expect(
          env.container.read(playerOverlayControllerProvider).progress,
          0.0,
        );
        expect(find.text('移動先が見つかりませんでした'), findsOneWidget);
      },
    );

    testWidgets(
      'active live link routes to /station while startup TV/station does not conflict on song link',
      (tester) async {
        const liveTrack = YtmTrack(
          videoId: 'live1234567',
          title: 'Live Broadcast',
          artist: 'Channel',
          liveKind: YtmLiveKind.live,
        );
        final api = _FakeLinkYtmApi()
          ..onWatchNext = (_, _) async =>
              const YtmWatchNextResult(queue: [liveTrack]);

        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse('https://music.hisameria.com/live/live1234567'),
          api: api,
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(env.router.routeInformationProvider.value.uri.path, '/station');
        expect(
          env.container.read(stationControllerProvider).loadedVideoId,
          'live1234567',
        );
        expect(
          env.container.read(playerControllerProvider).currentTrack,
          isNull,
        );
      },
    );

    testWidgets('incoming link overrides TV/station initialLocation to /home', (
      tester,
    ) async {
      final env = await _pumpWebApp(
        tester,
        initialUri: Uri.parse('https://music.hisameria.com/feed/history'),
        isTvMode: true,
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(env.router.routeInformationProvider.value.uri.path, '/home');
      expect(env.bridge.replacedHashes, ['/home']);
      expect(env.container.read(stationControllerProvider).isActive, isFalse);
      expect(find.text('移動先が見つかりませんでした'), findsNothing);
    });

    testWidgets('dotted handle resolves to artist screen', (tester) async {
      final api = _FakeLinkYtmApi()
        ..onResolveUrl = (url) async {
          if (url.toString() == 'https://music.youtube.com/@t.m.revolution') {
            return const YtmResolvedBrowseTarget(
              browseId: 'UCBNOzZyvrP265DFInTvnLYw',
            );
          }
          return null;
        };

      final env = await _pumpWebApp(
        tester,
        initialUri: Uri.parse('https://music.hisameria.com/@t.m.revolution'),
        api: api,
      );
      await tester.pumpAndSettle();

      expect(find.byType(YtmArtistScreen), findsOneWidget);
      expect(env.bridge.replacedHashes, ['/home']);
    });

    testWidgets('unknown handle stays on Home with not-found notice', (
      tester,
    ) async {
      final api = _FakeLinkYtmApi()..onResolveUrl = (_) async => null;

      final env = await _pumpWebApp(
        tester,
        initialUri: Uri.parse('https://music.hisameria.com/@does.not.exist'),
        api: api,
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(env.router.routeInformationProvider.value.uri.path, '/home');
      expect(find.byType(YtmArtistScreen), findsNothing);
      expect(find.text('移動先が見つかりませんでした'), findsOneWidget);
    });

    testWidgets('OLAK5uy_ album list opens /browse for MPRE', (tester) async {
      final albumApi = _FakeLinkYtmApi()
        ..onResolveUrl = (_) async => const YtmResolvedBrowseTarget(
          browseId: 'MPREb_dcYZhAh5urI',
          browseParams: 'p1',
        );
      await _pumpWebApp(
        tester,
        initialUri: Uri.parse(
          'https://music.hisameria.com/playlist?list=OLAK5uy_abc',
        ),
        api: albumApi,
      );
      await tester.pumpAndSettle();
      final albumScreen = tester.widget<YtmCollectionScreen>(
        find.byType(YtmCollectionScreen),
      );
      expect(albumScreen.args.browseId, 'MPREb_dcYZhAh5urI');
      expect(albumScreen.args.browseParams, 'p1');
    });

    testWidgets('OLAK5uy_ resolving to VL falls back to playlist on /browse', (
      tester,
    ) async {
      final fallbackApi = _FakeLinkYtmApi()
        ..onResolveUrl = (_) async =>
            const YtmResolvedBrowseTarget(browseId: 'VLOLAK5uy_abc');
      await _pumpWebApp(
        tester,
        initialUri: Uri.parse(
          'https://music.hisameria.com/playlist?list=OLAK5uy_abc',
        ),
        api: fallbackApi,
      );
      await tester.pumpAndSettle();
      final fallbackScreen = tester.widget<YtmCollectionScreen>(
        find.byType(YtmCollectionScreen),
      );
      expect(fallbackScreen.args.browseId, 'VLOLAK5uy_abc');
    });

    testWidgets('/browse/MPSP opens podcast show', (tester) async {
      await _pumpWebApp(
        tester,
        initialUri: Uri.parse(
          'https://music.hisameria.com/browse/MPSPPLpod123',
        ),
      );
      await tester.pumpAndSettle();
      final podcast = tester.widget<YtmPodcastShowScreen>(
        find.byType(YtmPodcastShowScreen),
      );
      expect(podcast.args.browseId, 'VLPLpod123');
    });

    testWidgets('/playlist?list=PL opens /browse with VL prefix', (
      tester,
    ) async {
      await _pumpWebApp(
        tester,
        initialUri: Uri.parse(
          'https://music.hisameria.com/playlist?list=PLabc123',
        ),
      );
      await tester.pumpAndSettle();
      final collection = tester.widget<YtmCollectionScreen>(
        find.byType(YtmCollectionScreen),
      );
      expect(collection.args.browseId, 'VLPLabc123');
    });

    testWidgets(
      'normal entry / and /index.html#/search do not normalize URL or run link handling',
      (tester) async {
        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse(
            'https://music.hisameria.com/index.html#/search',
          ),
          startupTab: StartupTab.search,
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(env.bridge.replacedHashes, isEmpty);
        expect(env.router.routeInformationProvider.value.uri.path, '/search');
      },
    );

    testWidgets(
      'superseded guard discards late resolveUrl response when user navigates away',
      (tester) async {
        final completer = Completer<YtmResolvedBrowseTarget?>();
        final api = _FakeLinkYtmApi()..onResolveUrl = (_) => completer.future;

        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse('https://music.hisameria.com/@t.m.revolution'),
          api: api,
        );

        // User navigates to /search before resolve_url completes.
        env.router.go('/search');
        await tester.pump();

        completer.complete(
          const YtmResolvedBrowseTarget(browseId: 'UCBNOzZyvrP265DFInTvnLYw'),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(env.router.routeInformationProvider.value.uri.path, '/search');
        expect(find.byType(YtmArtistScreen), findsNothing);
      },
    );

    testWidgets(
      'malformed percent-encoding opens Home cleanly without throwing',
      (tester) async {
        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse('https://music.hisameria.com/watch?v=%FF'),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(env.router.routeInformationProvider.value.uri.path, '/home');
        expect(env.bridge.replacedHashes, ['/home']);
      },
    );

    testWidgets(
      'superseded guard discards late resolveUrl response when user pushes a sub-route',
      (tester) async {
        final completer = Completer<YtmResolvedBrowseTarget?>();
        final api = _FakeLinkYtmApi()..onResolveUrl = (_) => completer.future;

        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse('https://music.hisameria.com/@t.m.revolution'),
          api: api,
        );

        // User pushes a collection page while resolve_url is still in flight.
        unawaited(
          env.router.push(
            '/browse',
            extra: const YtmCollectionRouteArgs(
              title: 'My Album',
              browseId: 'MPREb_user',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(YtmCollectionScreen), findsOneWidget);

        completer.complete(
          const YtmResolvedBrowseTarget(browseId: 'UCBNOzZyvrP265DFInTvnLYw'),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(YtmCollectionScreen), findsOneWidget);
        expect(find.byType(YtmArtistScreen), findsNothing);
      },
    );

    testWidgets(
      'one-shot page-load guard handles link only once even on remount',
      (tester) async {
        final env = await _pumpWebApp(
          tester,
          initialUri: Uri.parse(
            'https://music.hisameria.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(YtmArtistScreen), findsOneWidget);
        expect(env.bridge.replacedHashes, ['/home']);

        // Remount WebLinkLaunchHost without resetting the page-load guard.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: env.container,
            child: MaterialApp.router(
              locale: const Locale('ja'),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: buildYtmDarkTheme(),
              routerConfig: env.router,
              builder: (context, child) =>
                  WebLinkLaunchHost(key: UniqueKey(), child: child!),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(env.bridge.replacedHashes, ['/home']);
      },
    );

    test(
      'YtmInnerTubeClient.resolveUrl posts to web proxy navigation/resolve_url',
      () async {
        final requests = <RequestOptions>[];
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'endpoint': {
                      'browseEndpoint': {
                        'browseId': 'UCBNOzZyvrP265DFInTvnLYw',
                      },
                    },
                  },
                ),
              );
            },
          ),
        );
        final client = YtmInnerTubeClient(dio: dio, isWeb: true);
        final resolved = await client.resolveUrl(
          Uri.parse('https://music.youtube.com/@t.m.revolution'),
        );
        expect(
          resolved,
          const YtmResolvedBrowseTarget(browseId: 'UCBNOzZyvrP265DFInTvnLYw'),
        );
        expect(requests, hasLength(1));
        expect(
          requests.single.path,
          '/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false',
        );
        expect(
          (requests.single.data as Map<String, dynamic>)['url'],
          'https://music.youtube.com/@t.m.revolution',
        );
      },
    );
  });
}
