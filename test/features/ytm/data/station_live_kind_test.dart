import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

/// 公開情報だけで作った最小データ（2026-12-22 の実応答の形に合わせる）。
Map<String, dynamic> _liveBadgeRenderer(String label) => {
  'liveBadgeRenderer': {
    'label': {
      'runs': [
        {'text': label},
      ],
    },
    'watchPageVisibility': 'BADGE_WATCH_PAGE_VISIBILITY_HIDE',
  },
};

Map<String, dynamic> _twoRowItem({
  required String videoId,
  List<Map<String, dynamic>> subtitleBadges = const [],
  Map<String, dynamic>? menu,
}) => {
  'musicTwoRowItemRenderer': {
    'title': {
      'runs': [
        {'text': 'Item $videoId'},
      ],
    },
    'subtitle': {
      'runs': [
        {'text': 'Channel'},
        {'text': ' • '},
        {'text': '146'},
        {'text': ' 人が視聴中'},
      ],
    },
    'aspectRatio': 'MUSIC_TWO_ROW_ITEM_THUMBNAIL_ASPECT_RATIO_RECTANGLE_16_9',
    'navigationEndpoint': {
      'watchEndpoint': {
        'videoId': videoId,
        'playlistId': 'RDAMVM$videoId',
        'params': 'wAEB',
      },
    },
    'menu': ?menu,
    'subtitleBadges': subtitleBadges,
  },
};

Map<String, dynamic> _homeJson(List<Map<String, dynamic>> items) => {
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
  group('ライブ配信の判定（A1）', () {
    test('ホームの項目: ステーション・配信中ライブ・バッジなしを見分ける', () {
      final shelves = YtmInnerTubeParser.parseBrowseShelves(
        _homeJson([
          _twoRowItem(
            videoId: 'stationA',
            subtitleBadges: [_liveBadgeRenderer('ステーション')],
          ),
          _twoRowItem(
            videoId: 'liveB',
            subtitleBadges: [_liveBadgeRenderer('ライブ')],
          ),
          _twoRowItem(videoId: 'songC'),
        ]),
      );
      final byId = {for (final t in shelves.single.items) t.videoId: t};
      expect(byId['stationA']!.liveKind, YtmLiveKind.station);
      expect(byId['stationA']!.isStation, isTrue);
      expect(byId['liveB']!.liveKind, YtmLiveKind.live);
      expect(byId['liveB']!.isLiveStream, isTrue);
      expect(byId['songC']!.liveKind, YtmLiveKind.none);
      expect(byId['songC']!.isLiveStream, isFalse);
    });

    test('キューの項目（playlistPanelVideoRenderer の liveBadge）', () {
      final kind = YtmInnerTubeParser.liveKindOf({
        'videoId': 'stationA',
        'badges': [
          {
            'liveBadge': {
              'label': {
                'runs': [
                  {'text': 'ステーション'},
                ],
              },
            },
          },
        ],
      });
      expect(kind, YtmLiveKind.station);
    });

    test('メニュー・遷移先の中のバッジは見ない', () {
      final kind = YtmInnerTubeParser.liveKindOf({
        'menu': {
          'menuRenderer': {
            'items': [_liveBadgeRenderer('ステーション')],
          },
        },
        'navigationEndpoint': _liveBadgeRenderer('ライブ'),
      });
      expect(kind, YtmLiveKind.none);
    });

    test('ステーションのバッジがあれば、他の LIVE バッジより優先する', () {
      final kind = YtmInnerTubeParser.liveKindOf({
        'badges': [_liveBadgeRenderer('ライブ')],
        'subtitleBadges': [_liveBadgeRenderer('ステーション')],
      });
      expect(kind, YtmLiveKind.station);
    });
  });

  group('player 応答の isLive', () {
    Map<String, dynamic> playerJson({required bool live}) => {
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {
        'videoId': 'stationA',
        'lengthSeconds': live ? '0' : '200',
        'isLive': live,
        'isLiveContent': true,
      },
      'streamingData': {
        'hlsManifestUrl': 'https://example.invalid/hls_variant/live.m3u8',
      },
    };

    test('配信中なら isLive、HLS を返す', () {
      final stream = YtmInnerTubeParser.parsePlayerStream(
        playerJson(live: true),
        requestedVideoId: 'stationA',
      );
      expect(stream, isNotNull);
      expect(stream!.isLive, isTrue);
      expect(stream.isHls, isTrue);
    });

    test('配信が終わったもの（isLive: false）は isLive にしない', () {
      final stream = YtmInnerTubeParser.parsePlayerStream(
        playerJson(live: false),
        requestedVideoId: 'stationA',
      );
      expect(stream!.isLive, isFalse);
    });
  });

  group('YtmTrack の liveKind の保存', () {
    const station = YtmTrack(
      videoId: 'stationA',
      title: 'Station',
      artist: 'Channel',
      liveKind: YtmLiveKind.station,
    );

    test('往復で保たれる', () {
      final restored = YtmTrack.fromJson(station.toJson());
      expect(restored.liveKind, YtmLiveKind.station);
      expect(restored, station);
    });

    test('項目が無い旧データ・知らない値は none', () {
      expect(
        YtmTrack.fromJson({'videoId': 'a', 'title': 't', 'artist': 'x'})
            .liveKind,
        YtmLiveKind.none,
      );
      expect(
        YtmTrack.fromJson({
          'videoId': 'a',
          'title': 't',
          'artist': 'x',
          'liveKind': 'premiere',
        }).liveKind,
        YtmLiveKind.none,
      );
    });

    test('ライブでない曲は liveKind を保存しない（旧形式と同じ）', () {
      const song = YtmTrack(videoId: 's', title: 't', artist: 'x');
      expect(song.toJson().containsKey('liveKind'), isFalse);
    });
  });
}
