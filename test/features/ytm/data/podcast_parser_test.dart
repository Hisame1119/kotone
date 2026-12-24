import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feed_cache_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_podcast_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_podcast_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_episode_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

import '../podcast_fixtures.dart';

const _id = 'aaaaaaaaaaa';

/// Answers every request with [answer] and records it.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.answer);

  final Map<String, dynamic> Function(String endpoint) answer;
  final List<(String, Map<String, dynamic>)> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final endpoint = options.uri.path.split('/v1/').last;
    requests.add((endpoint, options.data as Map<String, dynamic>));
    return ResponseBody.fromString(
      jsonEncode(answer(endpoint)),
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

(YtmInnerTubeClient, _Adapter) _client(
  Map<String, dynamic> Function(String endpoint) answer,
) {
  final adapter = _Adapter(answer);
  return (
    YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      credentialsProvider: () => YtmAuthCredentials(
        rawCookie: 'SAPISID=x',
        sapisid: 'x',
        savedAt: DateTime.utc(2026),
      ),
    ),
    adapter,
  );
}

void main() {
  group('episode page', () {
    test('reads the header, progress, and description links', () {
      final detail = YtmPodcastParser.parseEpisodeDetail(
        episodeResponse(saved: true, unplayedToken: 'unplay'),
        videoId: _id,
      )!;
      final episode = detail.episode;
      expect(episode.track.title, 'Finder');
      expect(episode.track.artist, 'Luna');
      expect(episode.track.artists.single.browseId, 'UCluna00000000000000000');
      expect(episode.track.durationSeconds, 3640);
      expect(episode.track.isPlayable, isTrue);
      expect(episode.track.episodeDetailBrowseId, 'MPED$_id');
      expect(episode.metaText, '13万回視聴 • 12月4日');
      expect(episode.progress.percent, 50);
      expect(episode.isSavedForLater, isTrue);
      expect(episode.markUnplayedToken, 'unplay');

      expect(detail.descriptionRuns.map((r) => r.text).join(), contains('odd'));
      final links = detail.descriptionRuns.where((r) => r.isLink).toList();
      expect(links, hasLength(2), reason: 'non-http URLs are plain text');
      expect(links[0].url, Uri.parse('https://example.com/'));
      expect(links[1].searchQuery, '#finder');
    });

    test('signed-out responses read as not saved', () {
      final episode = YtmPodcastParser.parseEpisodeDetail(
        episodeResponse(signedIn: false, percent: 0),
        videoId: _id,
      )!.episode;
      expect(episode.isSavedForLater, isFalse);
      expect(episode.markUnplayedToken, isNull);
      expect(episode.progress.isVisible, isFalse);
    });

    test('a missing header or title is a failure', () {
      expect(
        YtmPodcastParser.parseEpisodeDetail(const {}, videoId: _id),
        isNull,
      );
      expect(
        YtmPodcastParser.parseEpisodeDetail(
          episodeResponse(title: ''),
          videoId: _id,
        ),
        isNull,
      );
    });
  });

  test('resume position', () {
    int at(int percent, [int? seconds = 200]) => YtmEpisodeProgress(
      percent: percent,
      durationSeconds: seconds,
    ).resumePositionMs;
    expect(at(0), 0);
    expect(at(1), 2000);
    expect(at(99), 198000);
    expect(at(100), 0);
    expect(at(50, null), 0);
    expect(at(50, 0), 0);
  });

  group('show page', () {
    test('reads the header, rows, paging, and controls', () {
      final page = YtmPodcastParser.parseShow(
        showResponse(
          saved: true,
          next: 'page2',
          rows: [
            episodeRow(_id, percent: 100, unplayedToken: 'u'),
            episodeRow('bbbbbbbbbbb', description: null, saved: true),
          ],
        ),
      )!;
      expect(page.header.title, 'Original Songs');
      expect(page.header.description, 'About the show');
      expect(page.isSaved, isTrue);
      expect(page.list.continuation, 'page2');
      expect(page.list.sortOptions.map((o) => o.sort), [
        YtmEpisodeSort.newest,
        YtmEpisodeSort.oldest,
        YtmEpisodeSort.popular,
        YtmEpisodeSort.creator,
      ]);
      expect(
        page.list.sortOptions.singleWhere((o) => o.isSelected).sort,
        YtmEpisodeSort.newest,
      );
      expect(page.list.filterTokens.keys, YtmEpisodeFilter.values);

      final [first, second] = page.list.episodes;
      expect(first.track.artist, 'Host');
      expect(first.track.durationSeconds, 284);
      expect(first.progress.isFinished, isTrue);
      expect(first.markUnplayedToken, 'u');
      expect(second.description, isNull);
      expect(second.isSavedForLater, isTrue);
    });

    test('a filter without matches is an empty list with controls', () {
      final list = YtmPodcastParser.parseEpisodeList(listResponse(sort: '古い順'));
      expect(list.episodes, isEmpty);
      expect(list.continuation, isNull);
      expect(
        list.sortOptions.singleWhere((o) => o.isSelected).sort,
        YtmEpisodeSort.oldest,
      );
      expect(list.filterTokens[YtmEpisodeFilter.unplayed], 'filter:未再生:古い順');
    });

    test('an unknown sort label is kept as is', () {
      final json = listResponse(sort: '新しい順');
      final text = jsonEncode(json).replaceAll('人気順', '話題順');
      final list = YtmPodcastParser.parseEpisodeList(
        jsonDecode(text) as Map<String, dynamic>,
      );
      expect(list.sortOptions[2].sort, YtmEpisodeSort.unknown);
      expect(list.sortOptions[2].label, '話題順');
    });
  });

  group('shelves and lists', () {
    test('the latest episodes shelf keeps its details and page artist', () {
      final page = YtmInnerTubeParser.parseArtistPage(
        artistResponse('最新エピソード', [
          episodeRow(_id, percent: 30),
          episodeRow('bbbbbbbbbbb'),
        ]),
        browseId: 'UCluna00000000000000000',
      );
      final shelf = page.shelves.single;
      expect(shelf.isEpisodeShelf, isTrue);
      expect(shelf.items, [for (final e in shelf.episodes) e.track]);
      expect(shelf.items.first.artist, 'Luna');
      expect(shelf.items.first.artists.single.hasPage, isTrue);
      expect(shelf.browseParams, 'more');
      expect(ytmIsArtistVideoShelf(shelf), isFalse);
    });

    test('a "more" grid of episodes is not empty', () {
      final tracks = YtmInnerTubeParser.parseBrowseTracks({
        'header': {
          'musicHeaderRenderer': {'title': runs('Luna')},
        },
        'contents': {
          'singleColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'gridRenderer': {
                            'items': [episodeRow(_id)],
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
      });
      expect(tracks.single.isEpisode, isTrue);
      expect(tracks.single.artist, 'Luna');
    });

    test('search rows keep the episode link and skip the date as artist', () {
      Map<String, dynamic> column(Map<String, dynamic> text) => {
        'musicResponsiveListItemFlexColumnRenderer': {'text': text},
      };
      final track = YtmInnerTubeParser.parseBrowseTracks({
        'contents': {
          'singleColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicPlaylistShelfRenderer': {
                            'contents': [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {'videoId': _id},
                                  'flexColumns': [
                                    column(
                                      runs(
                                        'Talk',
                                        browseEndpoint(
                                          'MPED$_id',
                                          'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
                                        ),
                                      ),
                                    ),
                                    column(runs('エピソード • 7月9日 • Daily Show')),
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
      }).single;
      expect(track.episodeBrowseId, 'MPED$_id');
      expect(track.isPlayable, isTrue);
      expect(track.artist, 'Daily Show');
      expect(track.album, isNull);
    });

    test('a top result episode has no album', () {
      final track = YtmInnerTubeParser.parseSearchResults({
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicCardShelfRenderer': {
                  'title': runs(
                    'Talk',
                    browseEndpoint(
                      'MPED$_id',
                      'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
                    ),
                  ),
                  'subtitle': runs('エピソード • 7月9日 • Daily Show'),
                },
              },
            ],
          },
        },
      }).single;
      expect(track.isEpisode, isTrue);
      expect(track.artist, 'Daily Show');
      expect(track.album, isNull);
    });

    test('spelled-out lengths', () {
      expect(YtmInnerTubeParser.parseDurationSeconds('4 分 44 秒'), 284);
      expect(YtmInnerTubeParser.parseDurationSeconds('1 時間 2 分 3 秒'), 3723);
      expect(YtmInnerTubeParser.parseDurationSeconds('45 秒'), 45);
      expect(YtmInnerTubeParser.parseDurationSeconds('3:54'), 234);
      expect(YtmInnerTubeParser.parseDurationSeconds(''), isNull);
      expect(YtmInnerTubeParser.parseDurationSeconds('5 分前'), isNull);
    });
  });

  group('saved data', () {
    const track = YtmTrack(
      videoId: _id,
      title: 'Finder',
      artist: 'Luna',
      episodeBrowseId: 'MPED$_id',
    );
    final shelf = YtmShelf.ofEpisodes(
      title: '最新エピソード',
      episodes: const [
        YtmEpisode(
          track: track,
          metaText: '12月4日',
          description: 'About',
          progress: YtmEpisodeProgress(percent: 40, durationSeconds: 284),
          isSavedForLater: true,
          markUnplayedToken: 'secret',
        ),
      ],
    );

    Map<String, dynamic> encode(YtmShelf s) =>
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>;

    test('round-trips without the short-lived token', () {
      expect(jsonEncode(shelf.toJson()), isNot(contains('secret')));
      expect(YtmShelf.fromJson(encode(shelf)), shelf);
      final show = YtmTrack.fromJson(
        const YtmTrack(
          videoId: '',
          title: 'Show',
          artist: '',
          browseId: 'VLPL1',
          isPodcastShow: true,
        ).toJson(),
      );
      expect(show.isPodcastShow, isTrue);
      expect(show.isEpisode, isFalse);
    });

    test('older or mismatched data becomes a plain shelf', () {
      final old = encode(shelf)..remove('episodes');
      final longer = encode(shelf);
      (longer['episodes'] as List).add({'videoId': 'x'});
      final other = encode(shelf);
      ((other['episodes'] as List).single as Map)['videoId'] = 'other';
      for (final json in [old, longer, other]) {
        final restored = YtmShelf.fromJson(json);
        expect(restored.isEpisodeShelf, isFalse);
        expect(restored.items.single, track);
      }
    });

    test('withItems keeps details aligned with the new items', () {
      final b = track.copyWith(videoId: 'bbbbbbbbbbb');
      final two = YtmShelf.ofEpisodes(
        title: 'T',
        episodes: [
          const YtmEpisode(track: track),
          YtmEpisode(track: b),
        ],
      );
      final swapped = two.withItems([b, track]);
      expect([for (final e in swapped.episodes) e.track], [b, track]);
      expect(two.withItems([b]).episodes.single.track, b);
      final unknown = two.withItems([b, track.copyWith(videoId: 'x')]);
      expect(unknown.isEpisodeShelf, isFalse);
      expect(two.withItems([track, b]).hashCode, two.hashCode);
      expect(
        YtmShelf(title: 'T', items: two.items).hashCode,
        isNot(two.hashCode),
      );
    });

    test('older tracks load as before', () {
      final plain = YtmTrack.fromJson(const {
        'videoId': _id,
        'title': 'T',
        'artist': 'A',
        'itemType': 'video',
      });
      expect(plain.isEpisode, isFalse);
      final typed = YtmTrack.fromJson(const {
        'videoId': _id,
        'title': 'T',
        'artist': 'A',
        'musicVideoType': 'podcastEpisode',
      });
      expect(typed.episodeDetailBrowseId, 'MPED$_id');
    });

    test(
      'the feed cache keeps details and trims both lists together',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = YtmFeedCacheStore();
        final many = YtmShelf.ofEpisodes(
          title: 'Many',
          episodes: [
            for (var i = 0; i < 200; i++)
              YtmEpisode(
                track: track.copyWith(videoId: 'v$i'),
                progress: YtmEpisodeProgress(percent: i % 100),
              ),
          ],
        );
        const list = YtmShelf(title: 'Top', items: [track], isTrackList: true);
        await store.saveShelves('s', 'home', [shelf, many, list]);
        final loaded = (await store.loadShelves('s', 'home'))!;
        expect(loaded[0], shelf);
        expect(loaded[1].items.length, lessThan(200));
        expect(loaded[1].isEpisodeShelf, isTrue);
        expect(loaded[1].items, [for (final e in loaded[1].episodes) e.track]);
        expect(loaded[2].isTrackList, isTrue);
      },
    );
  });

  group('client', () {
    test('saving a played episode marks it unplayed first', () async {
      final (client, adapter) = _client(
        (endpoint) => endpoint == 'feedback'
            ? {
                'feedbackResponses': [
                  {'isProcessed': true},
                ],
              }
            : {'status': 'STATUS_SUCCEEDED'},
      );
      await client.setEpisodeSavedForLater(
        _id,
        saved: true,
        markUnplayedToken: 'u',
      );
      expect(adapter.requests.map((r) => r.$1), [
        'feedback',
        'browse/edit_playlist',
      ]);
      final body = adapter.requests.last.$2;
      expect(body['playlistId'], 'SE');
      expect(
        [for (final a in body['actions'] as List) (a as Map)['action']],
        ['ACTION_REMOVE_WATCHED_VIDEOS', 'ACTION_ADD_VIDEO'],
      );

      adapter.requests.clear();
      await client.setEpisodeSavedForLater(
        _id,
        saved: false,
        markUnplayedToken: 'u',
      );
      final removal = adapter.requests.single.$2['actions'] as List;
      expect(removal.first, {
        'action': 'ACTION_REMOVE_VIDEO_BY_VIDEO_ID',
        'removedVideoId': _id,
      });
    });

    test('unusable responses throw', () async {
      final (client, _) = _client((_) => {});
      for (final call in [
        () => client.fetchEpisode('MPED$_id'),
        () => client.fetchEpisode('bad'),
        () => client.fetchPodcastShow('MPSPPL1'),
        () => client.fetchPodcastEpisodes('t'),
      ]) {
        await expectLater(call(), throwsA(isA<YtmPodcastParseException>()));
      }
    });
  });

  test('show IDs', () {
    expect(ytmPodcastShowBrowseId('VLPL1'), 'MPSPPL1');
    expect(ytmPodcastShowBrowseId('MPSPPL1'), 'MPSPPL1');
    expect(ytmPodcastShowBrowseId('PL1'), 'MPSPPL1');
  });
}
