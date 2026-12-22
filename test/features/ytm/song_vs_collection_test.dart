import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_shelf_section.dart';

class _IdlePlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();
}

Map<String, dynamic> _shelfJson(List<Map<String, dynamic>> items) => {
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
                              {'text': 'ミックス'},
                            ],
                          },
                        },
                      },
                      'contents': [
                        for (final item in items)
                          {'musicTwoRowItemRenderer': item},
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

Map<String, dynamic> _browseItem(
  String title,
  String browseId, {
  String pageType = 'MUSIC_PAGE_TYPE_PLAYLIST',
  String? overlayVideoId,
}) => {
  'title': {
    'runs': [
      {'text': title},
    ],
  },
  'subtitle': {
    'runs': [
      {'text': 'Artist'},
    ],
  },
  'navigationEndpoint': {
    'browseEndpoint': {
      'browseId': browseId,
      'browseEndpointContextSupportedConfigs': {
        'browseEndpointContextMusicConfig': {'pageType': pageType},
      },
    },
  },
  if (overlayVideoId != null)
    'thumbnailOverlay': {
      'musicItemThumbnailOverlayRenderer': {
        'content': {
          'musicPlayButtonRenderer': {
            'playNavigationEndpoint': {
              'watchEndpoint': {
                'videoId': overlayVideoId,
                'playlistId': browseId.substring(2),
              },
            },
          },
        },
      },
    },
};

void main() {
  group('ミックス判定（#80）', () {
    test('自動生成ミックスの ID を判定し、公式プレイリストは除外する', () {
      expect(
        ytmDynamicMixPlaylistId('VLRDAMVMe7u2aPzWmU4'),
        'RDAMVMe7u2aPzWmU4',
      );
      expect(ytmDynamicMixPlaylistId('RDEMabc'), 'RDEMabc');
      expect(ytmDynamicMixPlaylistId('VLRDCLAK5uy_abc'), isNull);
      expect(ytmDynamicMixPlaylistId('VLPLabc'), isNull);
      expect(ytmDynamicMixPlaylistId('MPREb_abc'), isNull);
      expect(ytmMixSeedVideoId('VLRDAMVMe7u2aPzWmU4'), 'e7u2aPzWmU4');
      expect(ytmMixSeedVideoId('RDEMabc'), isNull);
    });

    test('曲のミックス項目は空のプレイリストを開かず、起点の曲として再生できる', () {
      final shelves = YtmInnerTubeParser.parseBrowseShelves(
        _shelfJson([
          // 再生ボタンに起点の曲がある場合。
          _browseItem(
            'クリスマスソング',
            'VLRDAMVMe7u2aPzWmU4',
            overlayVideoId: 'e7u2aPzWmU4',
          ),
          // 再生ボタンが無くても ID から起点の曲を補う。
          _browseItem('Yes! 東京', 'VLRDAMVMmGFi9UnCjCE'),
          // 公式の固定プレイリストは従来どおりプレイリスト画面へ遷移する。
          _browseItem('冬ソングス', 'VLRDCLAK5uy_m_sV4w3VvFZ1yNLW4gncnbddkamQILg04'),
          _browseItem('Album', 'MPREb_abc', pageType: 'MUSIC_PAGE_TYPE_ALBUM'),
        ]),
      );
      final items = shelves.single.items;

      expect(items[0].isCollection, isFalse);
      expect(items[0].isPlayable, isTrue);
      expect(items[0].videoId, 'e7u2aPzWmU4');
      expect(items[0].playlistId, 'RDAMVMe7u2aPzWmU4');
      expect(items[0].opensCollectionPage, isFalse);

      expect(items[1].isPlayable, isTrue);
      expect(items[1].videoId, 'mGFi9UnCjCE');

      expect(items[2].isCollection, isTrue);
      expect(items[2].isPlayable, isFalse);
      expect(items[2].opensCollectionPage, isTrue);

      expect(items[3].isCollection, isTrue);
      expect(items[3].opensCollectionPage, isTrue);
    });

    test('保存済みの旧データのミックス項目も曲として再生できる', () {
      final track = YtmTrack.fromJson({
        'videoId': '',
        'title': 'クリスマスソング',
        'artist': 'back number',
        'browseId': 'VLRDAMVMe7u2aPzWmU4',
        'itemType': 'playlist',
      });
      expect(track.isCollection, isFalse);
      expect(track.isPlayable, isTrue);
      expect(track.videoId, 'e7u2aPzWmU4');
    });

    test('アーティストは遷移アイコンの対象外', () {
      const artist = YtmTrack(
        videoId: '',
        title: 'Artist',
        artist: '',
        browseId: 'UCabc',
      );
      expect(artist.isCollection, isTrue);
      expect(artist.opensCollectionPage, isFalse);
    });
  });

  group('遷移アイコン（#79）', () {
    Future<void> pumpCard(WidgetTester tester, YtmTrack item) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith(_IdlePlayerController.new),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: YtmShelfCard(
                  item: item,
                  queueContext: const [],
                  openPlayerOnPlay: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('アルバム・プレイリストのカードにだけ遷移アイコンが出る', (tester) async {
      await pumpCard(
        tester,
        const YtmTrack(
          videoId: '',
          title: 'Playlist',
          artist: 'Owner',
          browseId: 'VLPLabc',
          itemType: YtmItemType.playlist,
        ),
      );
      expect(find.byKey(const Key('ytm_shelf_card_chevron')), findsOneWidget);

      await pumpCard(
        tester,
        const YtmTrack(
          videoId: 'vid_001',
          title: 'Song',
          artist: 'Artist',
          itemType: YtmItemType.song,
        ),
      );
      expect(find.byKey(const Key('ytm_shelf_card_chevron')), findsNothing);

      await pumpCard(
        tester,
        const YtmTrack(
          videoId: 'e7u2aPzWmU4',
          title: 'Mix',
          artist: 'Artist',
          browseId: 'VLRDAMVMe7u2aPzWmU4',
          itemType: YtmItemType.playlist,
        ),
      );
      expect(find.byKey(const Key('ytm_shelf_card_chevron')), findsNothing);
    });
  });
}
