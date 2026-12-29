import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/quick_access_hidden_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feedback_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/quick_access_hidden_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

class _Api implements YtmApiClient, YtmFeedbackApi {
  final List<List<String>> batches = [];
  final List<String> singles = [];
  bool singleResult = true;

  /// Tokens the server refuses.
  Set<String> refused = {};
  Object? error;

  @override
  Future<List<bool>> sendFeedbackTokens(
    List<String> feedbackTokens, {
    CancelToken? cancelToken,
  }) async {
    batches.add(feedbackTokens);
    final e = error;
    if (e != null) throw e;
    return [for (final t in feedbackTokens) !refused.contains(t)];
  }

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async {
    singles.add(feedbackToken);
    return singleResult;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Auth extends AuthController {
  _Auth(this.initial);
  final YtmAuthState initial;

  @override
  YtmAuthState build() => initial;

  void set(YtmAuthState next) => state = next;
}

YtmAuthState _signedIn(String id) => YtmAuthState(
  credentials: YtmAuthCredentials(
    rawCookie: 'SAPISID=$id',
    sapisid: id,
    savedAt: DateTime.utc(2026),
  ),
);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.responses);
  final Map<String, Map<String, dynamic>> responses;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final entry = responses.entries.firstWhere(
      (e) => options.path.contains('/${e.key}'),
    );
    return ResponseBody.fromString(
      jsonEncode(entry.value),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _entry(String icon, String token) => {
  'menuServiceItemRenderer': {
    'icon': {'iconType': icon},
    'serviceEndpoint': {
      'feedbackEndpoint': {'feedbackToken': token},
    },
  },
};

Map<String, dynamic> _row(String id, List<Map<String, dynamic>> menu) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {
                'text': 'Song $id',
                'navigationEndpoint': {
                  'watchEndpoint': {'videoId': id},
                },
              },
            ],
          },
        },
      },
    ],
    'menu': {
      'menuRenderer': {'items': menu},
    },
  },
};

Map<String, dynamic> _sections(List<Map<String, dynamic>> sections) => {
  'contents': {
    'singleColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {'contents': sections},
            },
          },
        },
      ],
    },
  },
};

Map<String, dynamic> _historyJson(List<List<Map<String, dynamic>>> days) =>
    _sections([
      for (final rows in days)
        {
          'musicShelfRenderer': {'contents': rows},
        },
    ]);

const _song = YtmTrack(videoId: 'v1', title: 'Song', artist: 'A');
const _album = YtmTrack(
  videoId: '',
  title: 'Album',
  artist: 'A',
  browseId: 'MPREb_1',
  itemType: YtmItemType.album,
  pinFeedbackToken: 'PIN',
  unpinFeedbackToken: 'UNPIN',
);

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  final base = DateTime.utc(2026, 12, 29, 12);
  late _Api api;
  late _Auth auth;
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _Api();
    now = base;
  });

  Future<ProviderContainer> start({String account = 's1'}) async {
    auth = _Auth(_signedIn(account));
    final c = ProviderContainer(
      overrides: [
        ytmInnerTubeClientProvider.overrideWithValue(api),
        authControllerProvider.overrideWith(() => auth),
      ],
    );
    addTearDown(c.dispose);
    c.read(quickAccessHiddenProvider.notifier).clock = () => now;
    await c.read(ytmQuickAccessPinsProvider.future);
    await _flush();
    return c;
  }

  QuickAccessHiddenNotifier hidden(ProviderContainer c) =>
      c.read(quickAccessHiddenProvider.notifier);
  bool isHidden(ProviderContainer c, YtmTrack t) =>
      c.read(quickAccessHiddenProvider).contains(t);
  List<String> pins(ProviderContainer c) => [
    for (final t in c.read(ytmQuickAccessPinsProvider).value!) t.title,
  ];
  Future<void> history(
    ProviderContainer c,
    List<String> ids, {
    DateTime? startedAt,
  }) => hidden(c).onHistoryFetched(
    ids,
    startedAtMs: (startedAt ?? now).millisecondsSinceEpoch,
  );

  group('tokens', () {
    test('"Not interested" is read for songs and collections', () {
      final json = _sections([
        {
          'musicCarouselShelfRenderer': {
            'header': {
              'musicCarouselShelfBasicHeaderRenderer': {
                'title': {
                  'runs': [
                    {'text': 'Listen again'},
                  ],
                },
              },
            },
            'contents': [
              _row('s1', [
                _entry('VISIBILITY_OFF', 'HIDE'),
                _entry('NOT_INTERESTED', 'NI_SONG'),
              ]),
              _row('s2', [_entry('REMOVE_FROM_HISTORY', 'X')]),
              for (final (id, type) in [
                ('MPREb_1', 'MUSIC_PAGE_TYPE_ALBUM'),
                ('VLPL1', 'MUSIC_PAGE_TYPE_PLAYLIST'),
                ('UC1', 'MUSIC_PAGE_TYPE_ARTIST'),
              ])
                {
                  'musicTwoRowItemRenderer': {
                    'title': {
                      'runs': [
                        {'text': id},
                      ],
                    },
                    'navigationEndpoint': {
                      'browseEndpoint': {
                        'browseId': id,
                        'browseEndpointContextSupportedConfigs': {
                          'browseEndpointContextMusicConfig': {
                            'pageType': type,
                          },
                        },
                      },
                    },
                    'menu': {
                      'menuRenderer': {
                        'items': [_entry('NOT_INTERESTED', 'NI_$id')],
                      },
                    },
                  },
                },
            ],
          },
        },
      ]);
      final items = YtmInnerTubeParser.parseBrowseShelves(json).single.items;
      expect(items.map((t) => t.notInterestedToken), [
        'NI_SONG',
        null,
        'NI_MPREb_1',
        'NI_VLPL1',
        'NI_UC1',
      ]);
      expect(items.first.toJson().toString(), isNot(contains('NI_SONG')));
    });

    YtmInnerTubeClient client(_Adapter adapter, {bool signedIn = true}) =>
        YtmInnerTubeClient(
          dio: Dio()..httpClientAdapter = adapter,
          isWeb: false,
          credentialsProvider: () =>
              signedIn ? _signedIn('s1').credentials : null,
        );

    test('removes every entry of the song, also beyond the shown 50', () async {
      final adapter = _Adapter({
        'browse': _historyJson([
          [
            _row('v1', [_entry('REMOVE_FROM_HISTORY', 'T1')]),
            for (var i = 0; i < 60; i++)
              _row('o$i', [_entry('REMOVE_FROM_HISTORY', 'O$i')]),
          ],
          [
            _row('v1', [_entry('REMOVE_FROM_HISTORY', 'T2')]),
          ],
        ]),
        'feedback': {
          'feedbackResponses': [
            {'isProcessed': true},
            {'isProcessed': true},
          ],
        },
      });
      expect(await client(adapter).removeFromPlaybackHistory('v1'), isTrue);
      expect((adapter.requests.last.data as Map)['feedbackTokens'], [
        'T1',
        'T2',
      ]);
    });

    test('a partly refused removal fails', () async {
      final adapter = _Adapter({
        'browse': _historyJson([
          [
            _row('v1', [_entry('REMOVE_FROM_HISTORY', 'T1')]),
            _row('v1', [_entry('REMOVE_FROM_HISTORY', 'T2')]),
          ],
        ]),
        'feedback': {
          'feedbackResponses': [
            {'isProcessed': true},
            {'isProcessed': false},
          ],
        },
      });
      expect(await client(adapter).removeFromPlaybackHistory('v1'), isFalse);
    });

    test('an entry without a token fails, a missing song succeeds', () async {
      final adapter = _Adapter({
        'browse': _historyJson([
          [_row('v1', const [])],
        ]),
      });
      final api = client(adapter);
      expect(await api.removeFromPlaybackHistory('v1'), isFalse);
      expect(await api.removeFromPlaybackHistory('v2'), isTrue);
      expect(adapter.requests, hasLength(2));
    });

    test('an answer without a history fails', () async {
      for (final answer in [
        {
          'error': {'code': 401},
        },
        <String, dynamic>{'responseContext': const {}},
      ]) {
        final adapter = _Adapter({'browse': answer});
        expect(await client(adapter).removeFromPlaybackHistory('v1'), isFalse);
        expect(adapter.requests, hasLength(1));
      }
    });

    test('signed out makes no request', () async {
      final adapter = _Adapter(const {});
      expect(
        await client(adapter, signedIn: false).removeFromPlaybackHistory('v1'),
        isNull,
      );
      expect(adapter.requests, isEmpty);
    });
  });

  group('replayedSongs', () {
    final hour = const Duration(hours: 1).inMilliseconds;
    Set<String> run(List<String> before, List<String> after, {int? ageMs}) =>
        replayedSongs(
          before: before,
          now: after,
          candidates: {'x': 0},
          nowMs: ageMs ?? hour,
          lateWindow: const Duration(minutes: 15),
        );

    test('overtaking a song means a play', () {
      expect(run(['a', 'b', 'x', 'c'], ['x', 'a', 'b', 'c']), {'x'});
      expect(run(['a', 'x'], ['n', 'x', 'a']), {'x'});
    });

    test('moving up without overtaking does not', () {
      expect(run(['a', 'b', 'x', 'c'], ['b', 'x', 'c']), isEmpty);
      expect(run(['a', 'x'], ['x']), isEmpty);
      expect(run(['a', 'x', 'c'], ['n', 'a', 'x', 'c']), isEmpty);
      expect(run(['a', 'x', 'c'], ['c', 'a', 'x']), isEmpty);
      expect(run([], ['x', 'a']), isEmpty);
    });

    test('a song that was not listed counts once it cannot be late', () {
      expect(run(['a', 'b'], ['x', 'a', 'b'], ageMs: 60000), isEmpty);
      expect(run(['a', 'b'], ['x', 'a', 'b']), {'x'});
      expect(run(['a', 'b'], ['a', 'b', 'x']), isEmpty);
    });
  });

  group('marking', () {
    test('hides, unpins and sends both tokens at once', () async {
      final c = await start();
      await c.read(ytmQuickAccessPinsProvider.notifier).togglePin(_album);
      api.singles.clear();
      expect(await hidden(c).markNotInterested(_album, 'NI'), isTrue);
      expect(isHidden(c, _album), isTrue);
      expect(pins(c), isEmpty);
      expect(api.batches, [
        ['UNPIN', 'NI'],
      ]);

      // An old home answer still says pinned.
      final remote = _album.copyWith(isPinned: true);
      final notifier = c.read(ytmQuickAccessPinsProvider.notifier);
      await notifier.syncFromRemoteItems([remote]);
      expect(pins(c), isEmpty);
      expect(isHidden(c, _album), isTrue);

      // Once reported unpinned, a pin comes from another device.
      await notifier.syncFromRemoteItems([_album]);
      expect(isHidden(c, _album), isTrue);
      await notifier.syncFromRemoteItems([remote]);
      expect(pins(c), ['Album']);
      expect(isHidden(c, _album), isFalse);
    });

    test('is kept per account and across restarts', () async {
      final c = await start();
      await hidden(c).markNotInterested(_song, 'NI');
      await _flush();
      expect(isHidden(await start(), _song), isTrue);
      final other = await start(account: 's2');
      expect(isHidden(other, _song), isFalse);
      auth.set(_signedIn('s1'));
      other.read(quickAccessHiddenProvider);
      await _flush();
      expect(isHidden(other, _song), isTrue);
    });

    test('a failure restores the item and its pin', () async {
      final c = await start();
      final notifier = c.read(ytmQuickAccessPinsProvider.notifier);
      await notifier.togglePin(_album);
      await notifier.togglePin(_song);
      api.singles.clear();

      api.error = StateError('offline');
      expect(await hidden(c).markNotInterested(_album, 'NI'), isFalse);
      expect(isHidden(c, _album), isFalse);
      expect(pins(c), ['Album', 'Song']);
      expect(api.singles, isEmpty);

      // Only the unpin went through: the server is pinned again as well.
      api
        ..error = null
        ..refused = {'NI'};
      expect(await hidden(c).markNotInterested(_album, 'NI'), isFalse);
      expect(pins(c), ['Album', 'Song']);
      expect(api.singles, ['PIN']);
    });

    test('keeps at most ${QuickAccessHiddenStore.maxItems} items', () async {
      final c = await start();
      for (var i = 0; i <= QuickAccessHiddenStore.maxItems; i++) {
        await hidden(c).markNotInterested(
          YtmTrack(videoId: 'n$i', title: 'n', artist: ''),
          'NI',
        );
      }
      final keys = c.read(quickAccessHiddenProvider).items.keys;
      expect(keys, hasLength(QuickAccessHiddenStore.maxItems));
      expect(keys.first, 'v:n1');
    });
  });

  group('coming back', () {
    test('by a play on this device', () async {
      final c = await start();
      await hidden(c).markNotInterested(_song, 'NI');
      await hidden(c).markNotInterested(_album, 'NI');
      hidden(c).onSongPlayed('other');
      hidden(c).onCollectionPlayed('VLother');
      await _flush();
      expect(c.read(quickAccessHiddenProvider).items, hasLength(2));
      hidden(c).onSongPlayed('v1');
      hidden(c).onCollectionPlayed('MPREb_1');
      await _flush();
      expect(c.read(quickAccessHiddenProvider).items, isEmpty);
      expect(isHidden(await start(), _song), isFalse);
    });

    test('by pinning it', () async {
      final c = await start();
      await hidden(c).markNotInterested(_album, 'NI');
      await c.read(ytmQuickAccessPinsProvider.notifier).togglePin(_album);
      await _flush();
      expect(isHidden(c, _album), isFalse);
    });

    test('not by a pin the server refuses', () async {
      final c = await start();
      await hidden(c).markNotInterested(_album, 'NI');
      api.singleResult = false;
      await c.read(ytmQuickAccessPinsProvider.notifier).togglePin(_album);
      await _flush();
      expect(pins(c), isEmpty);
      expect(isHidden(c, _album), isTrue);
    });

    test('by a play on another device, also across a restart', () async {
      var c = await start();
      await hidden(c).markNotInterested(_song, 'NI');
      now = now.add(const Duration(minutes: 1));
      // Fetched before hiding, then the one that sets the baseline.
      await history(c, ['a', 'v1'], startedAt: base);
      await history(c, ['v1', 'a']);
      expect(isHidden(c, _song), isTrue);
      await history(c, ['v1', 'a']);
      await history(c, ['b', 'v1', 'a']);
      expect(isHidden(c, _song), isTrue);
      await _flush();

      c = await start();
      await history(c, ['b', 'v1', 'a']);
      expect(isHidden(c, _song), isTrue);
      await history(c, ['v1', 'b', 'a']);
      expect(isHidden(c, _song), isFalse);
    });

    test('not by removing the songs above it', () async {
      final c = await start();
      await hidden(c).markNotInterested(_song, 'NI');
      now = now.add(const Duration(hours: 1));
      await history(c, ['a', 'b', 'v1', 'c']);
      await history(c, ['v1', 'c']);
      expect(isHidden(c, _song), isTrue);
    });
  });
}
