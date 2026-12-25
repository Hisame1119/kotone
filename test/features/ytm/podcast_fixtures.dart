/// Responses shaped like the real ones checked for #159 (identifiers are made
/// up).
library;

Map<String, dynamic> runs(String text, [Map<String, dynamic>? endpoint]) => {
  'runs': [
    {'text': text, 'navigationEndpoint': ?endpoint},
  ],
};

Map<String, dynamic> browseEndpoint(String id, String pageType) => {
  'browseEndpoint': {
    'browseId': id,
    'browseEndpointContextSupportedConfigs': {
      'browseEndpointContextMusicConfig': {'pageType': pageType},
    },
  },
};

Map<String, dynamic> episodeWatch(String videoId) => {
  'watchEndpoint': {
    'videoId': videoId,
    'watchEndpointMusicSupportedConfigs': {
      'watchEndpointMusicConfig': {
        'musicVideoType': 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
      },
    },
  },
};

Map<String, dynamic> progressRenderer(int percent, String duration) => {
  'musicPlaybackProgressRenderer': {
    'playbackProgressPercentage': percent,
    'durationText': {
      'runs': [
        {'text': ' • '},
        {'text': duration},
      ],
    },
  },
};

Map<String, dynamic> saveToggle({
  bool saved = false,
  String? unplayedToken,
  bool signedIn = true,
}) => {
  'isToggled': saved,
  'defaultServiceEndpoint': signedIn
      ? {
          'commandExecutorCommand': {
            'commands': [
              if (unplayedToken != null)
                {
                  'feedbackEndpoint': {'feedbackToken': unplayedToken},
                },
              {
                'playlistEditEndpoint': {'playlistId': 'SE', 'actions': []},
              },
            ],
          },
        }
      : {
          'modalEndpoint': {'modal': {}},
        },
};

Map<String, dynamic> episodeRow(
  String videoId, {
  String? title,
  int percent = 0,
  String duration = '4 分 44 秒',
  String? description = 'First line\n\nSecond line',
  bool saved = false,
  String? unplayedToken,
}) => {
  'musicMultiRowListItemRenderer': {
    'title': runs(
      title ?? 'Episode $videoId',
      browseEndpoint(
        'MPED$videoId',
        'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE',
      ),
    ),
    'subtitle': {
      'runs': [
        {'text': '13万回視聴'},
        {'text': ' • '},
        {'text': '12月4日'},
      ],
    },
    if (description != null) 'description': runs(description),
    'overlay': {
      'musicItemThumbnailOverlayRenderer': {
        'content': {
          'musicPlayButtonRenderer': {
            'playNavigationEndpoint': episodeWatch(videoId),
          },
        },
      },
    },
    'playbackProgress': progressRenderer(percent, duration),
    'menu': {
      'menuRenderer': {
        'items': [
          {
            'toggleMenuServiceItemRenderer': saveToggle(
              saved: saved,
              unplayedToken: unplayedToken,
            ),
          },
        ],
      },
    },
  },
};

Map<String, dynamic> _reload(String token) => {
  'browseSectionListReloadEndpoint': {
    'continuation': {
      'reloadContinuationData': {'continuation': token},
    },
  },
};

/// Chips as returned for [sort]. Filter tokens carry the sort order.
Map<String, dynamic> chipHeader(String sort) => {
  'chipCloudRenderer': {
    'chips': [
      {
        'chipCloudChipRenderer': {
          'text': runs(sort),
          'navigationEndpoint': {
            'openPopupAction': {
              'popup': {
                'menuPopupRenderer': {
                  'items': [
                    for (final label in ['新しい順', '古い順', '人気順', 'クリエイターが指定した順序'])
                      {
                        'menuNavigationItemRenderer': {
                          'text': {'simpleText': label},
                          if (label == sort) 'icon': {'iconType': 'CHECK'},
                          'navigationEndpoint': _reload('sort:$label'),
                        },
                      },
                  ],
                },
              },
            },
          },
        },
      },
      for (final label in ['再生途中', '未再生', '最後まで視聴'])
        {
          'chipCloudChipRenderer': {
            'text': {'simpleText': label},
            'navigationEndpoint': _reload('filter:$label:$sort'),
          },
        },
    ],
  },
};

List<Map<String, dynamic>> _next(String? token) => [
  if (token != null)
    {
      'nextContinuationData': {'continuation': token},
    },
];

Map<String, dynamic> showResponse({
  required List<Map<String, dynamic>> rows,
  String? next,
  bool saved = false,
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
                      'title': runs('Original Songs'),
                      'straplineTextOne': runs(
                        'Host',
                        browseEndpoint(
                          'UChost00000000000000000',
                          'MUSIC_PAGE_TYPE_USER_CHANNEL',
                        ),
                      ),
                      'description': {
                        'musicDescriptionShelfRenderer': {
                          'description': runs('About the show'),
                        },
                      },
                      'buttons': [
                        {
                          'toggleButtonRenderer': {'isToggled': saved},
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
      'secondaryContents': {
        'sectionListRenderer': {
          'header': chipHeader('新しい順'),
          'contents': [
            {
              'musicShelfRenderer': {
                'contents': rows,
                'continuations': _next(next),
              },
            },
          ],
        },
      },
    },
  },
};

Map<String, dynamic> listResponse({
  List<Map<String, dynamic>> rows = const [],
  String? next,
  String? sort,
}) => {
  'continuationContents': {
    if (sort != null) 'sectionListContinuation': {'header': chipHeader(sort)},
    'musicShelfContinuation': {
      'contents': rows.isEmpty
          ? [
              {
                'messageRenderer': {'text': runs('none')},
              },
            ]
          : rows,
      'continuations': _next(next),
    },
  },
};

Map<String, dynamic> episodeResponse({
  String title = 'Finder',
  int percent = 50,
  bool saved = false,
  bool signedIn = true,
  String? unplayedToken,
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
                      'title': runs(title),
                      'subtitle': runs('13万回視聴 • 12月4日'),
                      'straplineTextOne': runs(
                        'Luna',
                        browseEndpoint(
                          'UCluna00000000000000000',
                          'MUSIC_PAGE_TYPE_ARTIST',
                        ),
                      ),
                      'progress': progressRenderer(percent, '1 時間 40 秒'),
                      'buttons': [
                        {
                          'toggleButtonRenderer': saveToggle(
                            saved: saved,
                            signedIn: signedIn,
                            unplayedToken: unplayedToken,
                          ),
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
      'secondaryContents': {
        'sectionListRenderer': {
          'contents': [
            {
              'musicDescriptionShelfRenderer': {
                'description': {
                  'runs': [
                    {'text': 'Music - '},
                    {
                      'text': 'https://example.com/',
                      'navigationEndpoint': {
                        'urlEndpoint': {'url': 'https://example.com/'},
                      },
                    },
                    {'text': '\n'},
                    {
                      'text': '#Finder',
                      'navigationEndpoint': {
                        'searchEndpoint': {'query': '#finder'},
                      },
                    },
                    {
                      'text': ' odd',
                      'navigationEndpoint': {
                        'urlEndpoint': {'url': 'javascript:alert(1)'},
                      },
                    },
                  ],
                },
              },
            },
          ],
        },
      },
    },
  },
};

Map<String, dynamic> artistResponse(
  String shelfTitle,
  List<Map<String, dynamic>> items,
) => {
  'header': {
    'musicImmersiveHeaderRenderer': {'title': runs('Luna')},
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
                    'musicCarouselShelfRenderer': {
                      'header': {
                        'musicCarouselShelfBasicHeaderRenderer': {
                          'title': runs(shelfTitle),
                          'moreContentButton': {
                            'buttonRenderer': {
                              'navigationEndpoint': {
                                'browseEndpoint': {
                                  'browseId': 'UCluna00000000000000000',
                                  'params': 'more',
                                },
                              },
                            },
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
