import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

/// #97: アーティストページの「動画」棚（ポッドキャストのエピソード参照）と
/// 「ポッドキャスト」棚（番組参照）の項目の判定。応答の形は 2026-12-22 に
/// 実際のアーティストページで確認したもの（識別子は架空）。
Map<String, dynamic> _browse(String browseId, String pageType) => {
  'browseEndpoint': {
    'browseId': browseId,
    'browseEndpointContextSupportedConfigs': {
      'browseEndpointContextMusicConfig': {'pageType': pageType},
    },
  },
};

Map<String, dynamic> _overlay(Map<String, dynamic> endpoint) => {
  'musicItemThumbnailOverlayRenderer': {
    'content': {
      'musicPlayButtonRenderer': {'playNavigationEndpoint': endpoint},
    },
  },
};

Map<String, dynamic> _twoRow({
  required String title,
  required Map<String, dynamic> nav,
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
        {'text': '4 分 44 秒'},
        {'text': ' • '},
        {
          'text': 'Artist',
          'navigationEndpoint': _browse(
            'UCartist000000000000000',
            'MUSIC_PAGE_TYPE_ARTIST',
          ),
        },
      ],
    },
    'navigationEndpoint': nav,
    'thumbnailOverlay': ?overlay,
  },
};

Map<String, dynamic> _page(List<Map<String, dynamic>> items) => {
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
                              {'text': '動画'},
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

void main() {
  group('podcast references (#97)', () {
    test('ytmPodcastEpisodeVideoId / ytmPodcastShowPlaylistBrowseId', () {
      expect(ytmPodcastEpisodeVideoId('MPED_8iNSgsD8MM'), '_8iNSgsD8MM');
      expect(ytmPodcastEpisodeVideoId('MPEDshort'), isNull);
      expect(ytmPodcastEpisodeVideoId('MPREb_album'), isNull);
      expect(ytmPodcastEpisodeVideoId(null), isNull);
      expect(ytmPodcastShowPlaylistBrowseId('MPSPPLabc123'), 'VLPLabc123');
      expect(ytmPodcastShowPlaylistBrowseId('MPSP'), isNull);
      expect(ytmPodcastShowPlaylistBrowseId('VLPLabc123'), isNull);
    });

    test(
      'an episode in the video shelf plays as a track, not a collection',
      () {
        final shelves = YtmInnerTubeParser.parseBrowseShelves(
          _page([
            _twoRow(
              title: 'Finder',
              nav: _browse(
                'MPED_8iNSgsD8MM',
                'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
              ),
              overlay: _overlay({
                'watchEndpoint': {
                  'videoId': '_8iNSgsD8MM',
                  'playlistId': 'OLAK5uy_episodes',
                  'watchEndpointMusicSupportedConfigs': {
                    'watchEndpointMusicConfig': {
                      'musicVideoType': 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
                    },
                  },
                },
              }),
            ),
            // オーバーレイが無くても browseId から videoId が分かる。
            _twoRow(
              title: 'Attractlight',
              nav: _browse(
                'MPEDAVRF8B504GE',
                'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
              ),
            ),
          ]),
        );
        final items = shelves.single.items;
        expect(items, hasLength(2));
        expect(items[0].isCollection, isFalse);
        expect(items[0].isPlayable, isTrue);
        expect(items[0].videoId, '_8iNSgsD8MM');
        expect(items[0].browseId, isNull);
        expect(items[0].opensCollectionPage, isFalse);
        expect(items[1].isPlayable, isTrue);
        expect(items[1].videoId, 'AVRF8B504GE');
      },
    );

    test('a podcast show opens as its playlist', () {
      final shelves = YtmInnerTubeParser.parseBrowseShelves(
        _page([
          _twoRow(
            title: 'Original Songs',
            nav: _browse(
              'MPSPPLhwx2ub-UtQW_0rhtzh7eS6uqepF2t7uO',
              'MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE',
            ),
            overlay: _overlay({
              'watchPlaylistEndpoint': {
                'playlistId': 'PLhwx2ub-UtQW_0rhtzh7eS6uqepF2t7uO',
              },
            }),
          ),
        ]),
      );
      final show = shelves.single.items.single;
      expect(show.isCollection, isTrue);
      expect(show.browseId, 'VLPLhwx2ub-UtQW_0rhtzh7eS6uqepF2t7uO');
      expect(show.itemType, YtmItemType.playlist);
      expect(show.opensCollectionPage, isTrue);
    });

    test('albums and playlists are unchanged', () {
      final shelves = YtmInnerTubeParser.parseBrowseShelves(
        _page([
          _twoRow(
            title: 'Album',
            nav: _browse('MPREb_album01', 'MUSIC_PAGE_TYPE_ALBUM'),
          ),
          _twoRow(
            title: 'Playlist',
            nav: _browse('VLPLplaylist01', 'MUSIC_PAGE_TYPE_PLAYLIST'),
          ),
          // MPED で始まっても pageType がエピソード以外なら触らない。
          _twoRow(
            title: 'Other',
            nav: _browse('MPEDxxxxxxxxxxx', 'MUSIC_PAGE_TYPE_ALBUM'),
          ),
        ]),
      );
      final items = shelves.single.items;
      expect(items[0].browseId, 'MPREb_album01');
      expect(items[0].itemType, YtmItemType.album);
      expect(items[0].isCollection, isTrue);
      expect(items[1].browseId, 'VLPLplaylist01');
      expect(items[1].itemType, YtmItemType.playlist);
      expect(items[2].browseId, 'MPEDxxxxxxxxxxx');
      expect(items[2].isCollection, isTrue);
    });
  });
}
