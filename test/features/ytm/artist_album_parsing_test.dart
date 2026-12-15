import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

// 公式応答を縮小・架空化したフィクスチャ（追跡用の値・アカウント情報は含めない）。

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
const _albumPage = 'MUSIC_PAGE_TYPE_ALBUM';

Map<String, dynamic> _col(List<Map<String, dynamic>> runs) => {
  'musicResponsiveListItemFlexColumnRenderer': {
    'text': {'runs': runs},
  },
};

Map<String, dynamic> _songRow({
  required String id,
  List<Map<String, dynamic>> col1 = const [],
  List<Map<String, dynamic>> col2 = const [],
  String? setVideoId,
  String videoType = 'MUSIC_VIDEO_TYPE_ATV',
}) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      _col([
        {
          'text': 'Song $id',
          'navigationEndpoint': {
            'watchEndpoint': {
              'videoId': id,
              'watchEndpointMusicSupportedConfigs': {
                'watchEndpointMusicConfig': {'musicVideoType': videoType},
              },
            },
          },
        },
      ]),
      _col(col1),
      if (col2.isNotEmpty) _col(col2),
    ],
    if (setVideoId != null)
      'playlistItemData': {'videoId': id, 'playlistSetVideoId': setVideoId},
  },
};

void main() {
  group('YtmTrack の新しい項目', () {
    test('JSON の往復と、setVideoId を保存しないこと', () {
      const track = YtmTrack(
        videoId: 'v1',
        title: 't',
        artist: 'A、B',
        itemType: YtmItemType.song,
        artists: [
          YtmArtistRef(name: 'A', browseId: 'UCa'),
          YtmArtistRef(name: 'B'),
        ],
        albumBrowseId: 'MPREb_x',
        setVideoId: 'SET1',
      );
      final restored = YtmTrack.fromJson(
        jsonDecode(jsonEncode(track.toJson())) as Map<String, dynamic>,
      );
      expect(restored.artists, track.artists);
      expect(restored.albumBrowseId, 'MPREb_x');
      expect(restored.itemType, YtmItemType.song);
      expect(restored.setVideoId, isNull);
      // setVideoId は等価判定に含めない
      expect(restored, track);
    });

    test('種類の無い旧データは browseId の接頭辞で補う', () {
      YtmTrack legacy(String id) => YtmTrack.fromJson({
        'videoId': '',
        'title': 'x',
        'artist': '',
        'browseId': id,
      });
      expect(legacy('UCabc').itemType, YtmItemType.artist);
      expect(legacy('MPLAUCabc').itemType, YtmItemType.artist);
      expect(legacy('MPREb_1').itemType, YtmItemType.album);
      expect(legacy('VLPL1').itemType, YtmItemType.playlist);
      expect(
        YtmTrack.fromJson({'videoId': 'v', 'title': 'x', 'artist': ''})
            .itemType,
        YtmItemType.song,
      );
    });

    test('壊れたアーティストの値は無視する', () {
      final t = YtmTrack.fromJson({
        'videoId': 'v',
        'title': 'x',
        'artist': '',
        'artists': [
          {'name': 'A', 'browseId': 'UCa'},
          {'name': ''},
          'broken',
          {'browseId': 'UCb'},
        ],
      });
      expect(t.artists, const [YtmArtistRef(name: 'A', browseId: 'UCa')]);
    });
  });

  group('アーティスト・アルバムの ID の解析', () {
    test('曲の行: 全ての列から複数アーティストとアルバムを取り出す', () {
      final tracks = YtmInnerTubeParser.parseSearchResults({
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicShelfRenderer': {
                  'contents': [
                    _songRow(
                      id: 'v1',
                      col1: [
                        _browseRun('Luna', 'UCluna', _artistPage),
                        {'text': '、'},
                        _browseRun('Hina', 'UChina', _artistPage),
                      ],
                      // プレイリストの行ではアルバムが 3 列目
                      col2: [_browseRun('Find Me', 'MPREb_find', _albumPage)],
                      setVideoId: 'SET1',
                    ),
                  ],
                },
              },
            ],
          },
        },
      });
      final t = tracks.single;
      expect(t.artists, const [
        YtmArtistRef(name: 'Luna', browseId: 'UCluna'),
        YtmArtistRef(name: 'Hina', browseId: 'UChina'),
      ]);
      expect(t.albumBrowseId, 'MPREb_find');
      expect(t.setVideoId, 'SET1');
      expect(t.itemType, YtmItemType.song);
    });

    test('MV は動画として扱う', () {
      final tracks = YtmInnerTubeParser.parseSearchResults({
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicShelfRenderer': {
                  'contents': [
                    _songRow(id: 'mv', videoType: 'MUSIC_VIDEO_TYPE_OMV'),
                  ],
                },
              },
            ],
          },
        },
      });
      expect(tracks.single.itemType, YtmItemType.video);
    });

    test('カード: pageType でアーティストを判定し、曲数を取り出す', () {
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
                          {'text': 'Shelf'},
                        ],
                      },
                    },
                  },
                  'contents': [
                    {
                      'musicTwoRowItemRenderer': {
                        'title': {
                          'runs': [
                            {'text': 'Luna'},
                          ],
                        },
                        'navigationEndpoint': _browseRun(
                          'Luna',
                          'UCluna',
                          _artistPage,
                        )['navigationEndpoint'],
                        'subtitle': {
                          'runs': [
                            {'text': 'アーティスト'},
                          ],
                        },
                      },
                    },
                    {
                      'musicTwoRowItemRenderer': {
                        'title': {
                          'runs': [
                            {'text': 'My List'},
                          ],
                        },
                        'navigationEndpoint': _browseRun(
                          'My List',
                          'VLPLx',
                          'MUSIC_PAGE_TYPE_PLAYLIST',
                        )['navigationEndpoint'],
                        'subtitle': {
                          'runs': [
                            {'text': 'プレイリスト • Owner • 42 曲'},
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
      });
      final items = shelves.single.items;
      expect(items[0].itemType, YtmItemType.artist);
      expect(items[0].isCollection, isTrue);
      expect(items[1].itemType, YtmItemType.playlist);
      expect(items[1].itemCount, '42 曲');
    });

    test('キュー: longBylineText からアーティストとアルバムを取り出す', () {
      final result = YtmInnerTubeParser.parseWatchNext({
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
                                    'videoId': 'v1',
                                    'title': {
                                      'runs': [
                                        {'text': 'Find Me'},
                                      ],
                                    },
                                    'longBylineText': {
                                      'runs': [
                                        _browseRun(
                                          'Luna',
                                          'UCluna',
                                          _artistPage,
                                        ),
                                        {'text': ' • '},
                                        _browseRun(
                                          'Find Me',
                                          'MPREb_find',
                                          _albumPage,
                                        ),
                                        {'text': ' • 2024'},
                                      ],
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
                ],
              },
            },
          },
        },
      });
      final t = result.queue.single;
      expect(t.artists.single.browseId, 'UCluna');
      expect(t.albumBrowseId, 'MPREb_find');
    });

    test('検索「すべて」の一番上のアーティストのカード', () {
      final results = YtmInnerTubeParser.parseSearchResults({
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'musicCardShelfRenderer': {
                  'title': {
                    'runs': [_browseRun('Luna', 'UCluna', _artistPage)],
                  },
                  'subtitle': {
                    'runs': [
                      {'text': 'アーティスト'},
                    ],
                  },
                  'contents': [_songRow(id: 'v1')],
                },
              },
            ],
          },
        },
      });
      expect(results.first.itemType, YtmItemType.artist);
      expect(results.first.browseId, 'UCluna');
      expect(results[1].videoId, 'v1');
    });
  });

  group('一覧画面の見出し', () {
    Map<String, dynamic> albumPage({bool editable = false}) {
      final header = {
        'musicResponsiveHeaderRenderer': {
          'title': {
            'runs': [
              {'text': 'Find Me'},
            ],
          },
          'subtitle': {
            'runs': [
              {'text': 'シングル • 2024'},
            ],
          },
          'straplineTextOne': {
            'runs': [_browseRun('Luna', 'UCluna', _artistPage)],
          },
          'secondSubtitle': {
            'runs': [
              {'text': '1 曲 • 4 分'},
            ],
          },
        },
      };
      return {
        'contents': {
          'twoColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'contents': [
                        if (editable)
                          {
                            'musicEditablePlaylistDetailHeaderRenderer': {
                              'header': header,
                              'editHeader': {
                                'musicPlaylistEditHeaderRenderer': {
                                  'privacy': 'PRIVATE',
                                },
                              },
                            },
                          }
                        else
                          header,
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
                      'contents': [_songRow(id: 'v1')],
                    },
                  },
                ],
              },
            },
          },
        },
      };
    }

    test('通常の見出し: タイトル・アーティスト・曲数と時間', () {
      final header = YtmInnerTubeParser.parseCollectionHeader(albumPage());
      expect(header.title, 'Find Me');
      expect(header.secondSubtitle, '1 曲 • 4 分');
      expect(header.artists.single.browseId, 'UCluna');
      expect(header.isEditable, isFalse);
    });

    test('編集できる見出し（自分のプレイリスト）', () {
      final header = YtmInnerTubeParser.parseCollectionHeader(
        albumPage(editable: true),
      );
      expect(header.isEditable, isTrue);
      expect(header.privacy, 'PRIVATE');
      expect(header.title, 'Find Me');
    });

    test('アルバム画面の曲に開いたアルバムと見出しのアーティストを補う', () {
      final json = albumPage();
      final header = YtmInnerTubeParser.parseCollectionHeader(json);
      final tracks = YtmInnerTubeParser.applyCollectionContext(
        YtmInnerTubeParser.parseBrowseTracks(json),
        browseId: 'MPREb_find',
        header: header,
      );
      expect(tracks.single.albumBrowseId, 'MPREb_find');
      expect(tracks.single.artists.single.browseId, 'UCluna');
      // プレイリストには補わない
      final playlist = YtmInnerTubeParser.applyCollectionContext(
        YtmInnerTubeParser.parseBrowseTracks(json),
        browseId: 'VLPLx',
        header: header,
      );
      expect(playlist.single.albumBrowseId, isNull);
    });

    test('watchBrowseCollection は見出しと完了状態を流す', () async {
      final adapter = _JsonAdapter(albumPage());
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final pages = await client.watchBrowseCollection('MPREb_find').toList();
      expect(pages.last.header.secondSubtitle, '1 曲 • 4 分');
      expect(pages.last.isComplete, isTrue);
      expect(pages.last.items.single.albumBrowseId, 'MPREb_find');
    });
  });

  test('アーティスト画面: 見出し・シャッフル・ラジオ・棚', () {
    final page = YtmInnerTubeParser.parseArtistPage({
      'header': {
        'musicImmersiveHeaderRenderer': {
          'title': {
            'runs': [
              {'text': 'Luna'},
            ],
          },
          'playButton': {
            'buttonRenderer': {
              'navigationEndpoint': {
                'watchPlaylistEndpoint': {
                  'playlistId': 'RDshuffle',
                  'params': 'p1',
                },
              },
            },
          },
          'startRadioButton': {
            'buttonRenderer': {
              'navigationEndpoint': {
                'watchPlaylistEndpoint': {'playlistId': 'RDradio'},
              },
            },
          },
        },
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
                        'musicShelfRenderer': {
                          'title': {
                            'runs': [
                              {'text': '人気曲'},
                            ],
                          },
                          'contents': [_songRow(id: 'v1')],
                          'bottomEndpoint': {
                            'browseEndpoint': {'browseId': 'VLOLAKtop'},
                          },
                        },
                      },
                      {
                        'musicCarouselShelfRenderer': {
                          'header': {
                            'musicCarouselShelfBasicHeaderRenderer': {
                              'title': {
                                'runs': [
                                  {'text': 'アルバム'},
                                ],
                              },
                              'moreContentButton': {
                                'buttonRenderer': {
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'MPADUCluna',
                                      'params': 'albums',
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
                                    {'text': 'Album 1'},
                                  ],
                                },
                                'navigationEndpoint': _browseRun(
                                  'Album 1',
                                  'MPREb_1',
                                  _albumPage,
                                )['navigationEndpoint'],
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
    });
    expect(page.name, 'Luna');
    expect(page.shuffle?.playlistId, 'RDshuffle');
    expect(page.shuffle?.params, 'p1');
    expect(page.radio?.playlistId, 'RDradio');
    expect(page.shelves, hasLength(2));
    expect(page.shelves[0].isTrackList, isTrue);
    expect(page.shelves[0].browseId, 'VLOLAKtop');
    expect(page.shelves[1].isTrackList, isFalse);
    expect(page.shelves[1].browseParams, 'albums');
    expect(page.shelves[1].items.single.itemType, YtmItemType.album);
  });

  test('「もっと見る」のカードのグリッドを解析する', () {
    final items = YtmInnerTubeParser.parseBrowseTracks({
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
                          'items': [
                            {
                              'musicTwoRowItemRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Album 1'},
                                  ],
                                },
                                'navigationEndpoint': _browseRun(
                                  'Album 1',
                                  'MPREb_1',
                                  _albumPage,
                                )['navigationEndpoint'],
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
    });
    expect(items.single.browseId, 'MPREb_1');
    expect(items.single.itemType, YtmItemType.album);
  });
}

class _JsonAdapter implements HttpClientAdapter {
  _JsonAdapter(this.response);

  final Map<String, dynamic> response;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(response),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}
