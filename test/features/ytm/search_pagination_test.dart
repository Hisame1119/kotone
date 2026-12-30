import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _StubExploreShelvesNotifier extends YtmExploreShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StubAuthController extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState();
}

class _StubDownloadController extends DownloadController {
  @override
  DownloadsState build() => const DownloadsState();
}

class _StubPlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();

  @override
  Future<void> addSearchQuery(String query) async {}
}

class _ControllableHideExplicitNotifier extends HideExplicitNotifier {
  _ControllableHideExplicitNotifier([this._initial = false]);

  final bool _initial;

  @override
  bool build() => _initial;

  void setDirect(bool value) {
    state = value;
  }
}

class _SearchHttpAdapter implements HttpClientAdapter {
  _SearchHttpAdapter(this._responder);

  final Object Function(RequestOptions options, Map<String, dynamic> body)
  _responder;
  final List<RequestOptions> requests = [];
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = Map<String, dynamic>.from(options.data as Map);
    requests.add(options);
    bodies.add(body);
    final result = _responder(options, body);
    if (result is DioException) throw result;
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

class _FakeSearchPageClient implements YtmApiClient, YtmSearchPageApi {
  _FakeSearchPageClient({required this.onSearchPage, required this.onContinue});

  final Future<YtmSearchPage> Function(
    String query,
    YtmSearchFilter filter,
    CancelToken? cancelToken,
  )
  onSearchPage;
  final Future<YtmSearchPage> Function(
    String continuation,
    CancelToken? cancelToken,
  )
  onContinue;

  final List<({String query, YtmSearchFilter filter})> searchCalls = [];
  final List<String> continuationCalls = [];

  @override
  Future<YtmSearchPage> searchPage(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) {
    searchCalls.add((query: query, filter: filter));
    return onSearchPage(query, filter, cancelToken);
  }

  @override
  Future<YtmSearchPage> fetchSearchContinuation(
    String continuation, {
    CancelToken? cancelToken,
  }) {
    continuationCalls.add(continuation);
    return onContinue(continuation, cancelToken);
  }

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async =>
      (await searchPage(query, filter: filter, cancelToken: cancelToken)).items;

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _songRow(String videoId, String title) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {
                'text': title,
                'navigationEndpoint': {
                  'watchEndpoint': {'videoId': videoId},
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
              {'text': 'Artist'},
            ],
          },
        },
      },
    ],
  },
};

Map<String, dynamic> _albumRow(String browseId, String title) => {
  'musicResponsiveListItemRenderer': {
    'navigationEndpoint': {
      'browseEndpoint': {
        'browseId': browseId,
        'browseEndpointContextSupportedConfigs': {
          'browseEndpointContextMusicConfig': {
            'pageType': 'MUSIC_PAGE_TYPE_ALBUM',
          },
        },
      },
    },
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {'text': title},
            ],
          },
        },
      },
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {'text': 'Album Artist'},
            ],
          },
        },
      },
    ],
  },
};

Map<String, dynamic> _page1Json(
  List<Map<String, dynamic>> items,
  String? token, {
  String? sectionToken,
}) {
  return {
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
                        'contents': items,
                        if (token != null)
                          'continuations': [
                            {
                              'nextContinuationData': {'continuation': token},
                            },
                          ],
                      },
                    },
                  ],
                  if (sectionToken != null)
                    'continuations': [
                      {
                        'nextContinuationData': {'continuation': sectionToken},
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

Map<String, dynamic> _page2Json(
  List<Map<String, dynamic>> items,
  String? token,
) {
  return {
    'continuationContents': {
      'musicShelfContinuation': {
        'contents': items,
        if (token != null)
          'continuations': [
            {
              'nextContinuationData': {'continuation': token},
            },
          ],
      },
    },
  };
}

YtmTrack _track(int index, {String prefix = 'Song', bool isExplicit = false}) =>
    YtmTrack(
      videoId: '${prefix.toLowerCase()}_$index',
      title: '$prefix $index',
      artist: 'Artist',
      isExplicit: isExplicit,
    );

Widget _buildSearchApp({
  required YtmApiClient client,
  Locale locale = const Locale('ja'),
  double textScale = 1.0,
  _ControllableHideExplicitNotifier? hideExplicitNotifier,
}) {
  return ProviderScope(
    overrides: [
      audioBackendProvider.overrideWithValue(MockAudioBackend()),
      ytmInnerTubeClientProvider.overrideWithValue(client),
      ytmExploreShelvesProvider.overrideWith(_StubExploreShelvesNotifier.new),
      authControllerProvider.overrideWith(_StubAuthController.new),
      downloadControllerProvider.overrideWith(_StubDownloadController.new),
      playerControllerProvider.overrideWith(_StubPlayerController.new),
      playerOverlayControllerProvider.overrideWithValue(
        PlayerOverlayController(),
      ),
      if (hideExplicitNotifier != null)
        hideExplicitProvider.overrideWith(() => hideExplicitNotifier),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: kAppLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildYtmDarkTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const SearchScreen(),
    ),
  );
}

Future<void> _submitQuery(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.testTextInput.receiveAction(TextInputAction.search);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('YtmInnerTubeParser.parseSearchPage', () {
    test('reads page 1 musicShelfRenderer continuation and deduplicates', () {
      final page = YtmInnerTubeParser.parseSearchPage(
        _page1Json([
          _songRow('v1', 'Song 1'),
          _songRow('v1', 'Song 1 Duplicate'),
          _albumRow('MPREb_1', 'Album 1'),
          _albumRow('MPREb_1', 'Album 1 Duplicate'),
        ], 'tok_p2'),
      );

      expect(page.items.map((t) => t.title).toList(), ['Song 1', 'Album 1']);
      expect(page.continuation, 'tok_p2');
    });

    test('reads page 2 musicShelfContinuation and last page without token', () {
      final page2 = YtmInnerTubeParser.parseSearchPage(
        _page2Json([_songRow('v21', 'Song 21')], 'tok_p3'),
      );
      expect(page2.items.map((t) => t.videoId).toList(), ['v21']);
      expect(page2.continuation, 'tok_p3');

      final lastPage = YtmInnerTubeParser.parseSearchPage(
        _page2Json([_songRow('v41', 'Song 41')], null),
      );
      expect(lastPage.items.map((t) => t.videoId).toList(), ['v41']);
      expect(lastPage.continuation, isNull);
    });

    test('reads appendContinuationItemsAction continuation format', () {
      final page = YtmInnerTubeParser.parseSearchPage({
        'onResponseReceivedActions': [
          {
            'appendContinuationItemsAction': {
              'continuationItems': [
                _songRow('v31', 'Song 31'),
                {
                  'continuationItemRenderer': {
                    'continuationEndpoint': {
                      'continuationCommand': {'token': 'tok_next_new'},
                    },
                  },
                },
              ],
            },
          },
        ],
      });

      expect(page.items.map((t) => t.videoId).toList(), ['v31']);
      expect(page.continuation, 'tok_next_new');
    });

    test(
      'ignores per-shelf continuation when allowShelfContinuation is false',
      () {
        final ignored = YtmInnerTubeParser.parseSearchPage(
          _page1Json([_songRow('v1', 'Song 1')], 'shelf_only_tok'),
          allowShelfContinuation: false,
        );
        expect(ignored.items.length, 1);
        expect(ignored.continuation, isNull);

        final withSectionTok = YtmInnerTubeParser.parseSearchPage(
          _page1Json(
            [_songRow('v1', 'Song 1')],
            'shelf_only_tok',
            sectionToken: 'section_tok',
          ),
          allowShelfContinuation: false,
        );
        expect(withSectionTok.continuation, 'section_tok');
      },
    );
  });

  group('YtmInnerTubeClient search pagination (signed in & signed out)', () {
    test(
      'paginates when signed in with auth headers on both requests',
      () async {
        final adapter = _SearchHttpAdapter((_, body) {
          if (body['continuation'] == 'tok_signed_in_2') {
            return _page2Json([_songRow('v21', 'Song 21')], null);
          }
          return _page1Json([_songRow('v1', 'Song 1')], 'tok_signed_in_2');
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final client = YtmInnerTubeClient(
          dio: dio,
          isWeb: false,
          credentialsProvider: () => YtmAuthCredentials(
            rawCookie: 'SAPISID=test_sapisid_value; SID=test_sid; __Secure-3PAPISID=test_sapisid_value',
            sapisid: 'test_sapisid_value',
            savedAt: DateTime(2026, 12, 30),
          ),
        );

        final page1 = await client.searchPage(
          'love',
          filter: YtmSearchFilter.songs,
        );
        expect(page1.items.map((t) => t.videoId).toList(), ['v1']);
        expect(page1.continuation, 'tok_signed_in_2');

        final page2 = await client.fetchSearchContinuation(page1.continuation!);
        expect(page2.items.map((t) => t.videoId).toList(), ['v21']);
        expect(page2.continuation, isNull);

        expect(adapter.requests.length, 2);
        expect(adapter.bodies[0]['query'], 'love');
        expect(adapter.bodies[0]['params'], YtmSearchFilter.songs.params);
        expect(adapter.bodies[1]['continuation'], 'tok_signed_in_2');
        expect(adapter.requests[0].headers['Authorization'], isNotNull);
        expect(adapter.requests[0].headers['Cookie'], isNotNull);
        expect(adapter.requests[1].headers['Authorization'], isNotNull);
        expect(adapter.requests[1].headers['Cookie'], isNotNull);
      },
    );

    test('paginates when signed out without auth headers', () async {
      final adapter = _SearchHttpAdapter((_, body) {
        if (body['continuation'] == 'tok_guest_2') {
          return _page2Json([_songRow('v22', 'Song 22')], null);
        }
        return _page1Json([_songRow('v2', 'Song 2')], 'tok_guest_2');
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(
        dio: dio,
        isWeb: false,
        credentialsProvider: () => null,
      );

      final page1 = await client.searchPage(
        'love',
        filter: YtmSearchFilter.videos,
      );
      expect(page1.items.map((t) => t.videoId).toList(), ['v2']);
      expect(page1.continuation, 'tok_guest_2');

      final page2 = await client.fetchSearchContinuation(page1.continuation!);
      expect(page2.items.map((t) => t.videoId).toList(), ['v22']);
      expect(page2.continuation, isNull);

      expect(adapter.requests.length, 2);
      expect(adapter.requests[0].headers['Authorization'], isNull);
      expect(adapter.requests[0].headers['Cookie'], isNull);
      expect(adapter.requests[1].headers['Authorization'], isNull);
      expect(adapter.requests[1].headers['Cookie'], isNull);
    });

    test('all filter does not pick up per-shelf continuation', () async {
      final adapter = _SearchHttpAdapter((_, _) {
        return _page1Json([_songRow('v1', 'Song 1')], 'shelf_tok');
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(dio: dio, isWeb: false);

      final page = await client.searchPage('love', filter: YtmSearchFilter.all);
      expect(page.items.length, 1);
      expect(page.continuation, isNull);
    });
  });

  group('SearchScreen pagination', () {
    testWidgets('scrolling to end loads page 2 and preserves scroll position', (
      tester,
    ) async {
      final adapter = _SearchHttpAdapter((_, body) {
        if (body['continuation'] == 'tok_page_2') {
          return _page2Json([
            for (var i = 21; i <= 30; i++) _songRow('vid_$i', 'Song $i'),
          ], null);
        }
        return _page1Json([
          for (var i = 1; i <= 20; i++) _songRow('vid_$i', 'Song $i'),
        ], 'tok_page_2');
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(dio: dio, isWeb: false);

      await tester.pumpWidget(_buildSearchApp(client: client));
      await tester.pumpAndSettle();

      await _submitQuery(tester, 'love');
      await tester.pumpAndSettle();
      expect(find.text('Song 1'), findsOneWidget);

      await tester.dragUntilVisible(
        find.text('Song 21'),
        find.byType(ListView),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();

      expect(find.text('Song 21'), findsOneWidget);
      // Scroll position did not jump back to top.
      expect(find.text('Song 1'), findsNothing);
    });

    testWidgets(
      'shows loading indicator while fetching next page, then error and same-token retry on failure',
      (tester) async {
        final page2Completer = Completer<YtmSearchPage>();
        var continueAttempt = 0;
        final client = _FakeSearchPageClient(
          onSearchPage: (query, filter, _) async => YtmSearchPage(
            items: [for (var i = 1; i <= 20; i++) _track(i)],
            continuation: 'tok_retry',
          ),
          onContinue: (token, _) {
            continueAttempt++;
            if (continueAttempt == 1) {
              return page2Completer.future;
            }
            return Future.value(
              YtmSearchPage(
                items: [for (var i = 21; i <= 25; i++) _track(i)],
                continuation: null,
              ),
            );
          },
        );

        await tester.pumpWidget(_buildSearchApp(client: client));
        await tester.pumpAndSettle();

        await _submitQuery(tester, 'love');
        await tester.pumpAndSettle();

        // Scroll down to trigger page 2 load.
        await tester.dragUntilVisible(
          find.byKey(const Key('search_more_loading')),
          find.byType(ListView),
          const Offset(0, -500),
        );
        await tester.pump();
        expect(find.byKey(const Key('search_more_loading')), findsOneWidget);

        // Fail page 2.
        page2Completer.completeError(Exception('network down'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('search_more_error')), findsOneWidget);
        expect(find.byKey(const Key('search_more_retry_btn')), findsOneWidget);
        // Existing results stay in the list.
        expect(find.text('Song 20'), findsOneWidget);

        // Tap retry -> re-sends the exact same token and succeeds.
        await tester.tap(find.byKey(const Key('search_more_retry_btn')));
        await tester.pumpAndSettle();

        expect(client.continuationCalls, ['tok_retry', 'tok_retry']);
        expect(find.byKey(const Key('search_more_error')), findsNothing);
        expect(find.text('Song 21'), findsOneWidget);
      },
    );

    testWidgets(
      'filter change resets paging, drops in-flight continuation, and handles instant response during SmoothContentSwitcher transition',
      (tester) async {
        final songsPage2 = Completer<YtmSearchPage>();
        CancelToken? songsCancelToken;
        final client = _FakeSearchPageClient(
          onSearchPage: (query, filter, cancelToken) async {
            if (filter == YtmSearchFilter.songs) {
              songsCancelToken = cancelToken;
              return YtmSearchPage(
                items: [
                  for (var i = 1; i <= 20; i++) _track(i, prefix: 'Song'),
                ],
                continuation: 'tok_songs_2',
              );
            }
            return YtmSearchPage(
              items: [for (var i = 1; i <= 20; i++) _track(i, prefix: 'Video')],
              continuation: 'tok_videos_2',
            );
          },
          onContinue: (token, _) {
            if (token == 'tok_songs_2') return songsPage2.future;
            return Future.value(
              YtmSearchPage(
                items: [
                  for (var i = 21; i <= 25; i++) _track(i, prefix: 'Video'),
                ],
                continuation: null,
              ),
            );
          },
        );

        await tester.pumpWidget(_buildSearchApp(client: client));
        await tester.pumpAndSettle();

        await _submitQuery(tester, 'love');
        await tester.pumpAndSettle();

        // Scroll to start page 2 for Songs.
        await tester.dragUntilVisible(
          find.byKey(const Key('search_more_loading')),
          find.byType(ListView),
          const Offset(0, -500),
        );
        await tester.pump();
        expect(find.byKey(const Key('search_more_loading')), findsOneWidget);

        // Switch filter to Videos (responds immediately while SmoothContentSwitcher
        // is still fading out the previous generation ListView for 220ms).
        await tester.tap(find.byKey(const Key('search_filter_videos')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
        expect(songsCancelToken?.isCancelled, isTrue);

        // Late completion from old Songs page 2 must be ignored.
        songsPage2.complete(
          YtmSearchPage(
            items: [_track(99, prefix: 'StaleSong')],
            continuation: 'tok_songs_3',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Video 1'), findsOneWidget);
        expect(find.text('StaleSong 99'), findsNothing);

        // Scrolling on Videos loads Videos page 2 (not Songs).
        await tester.dragUntilVisible(
          find.text('Video 21'),
          find.byType(ListView),
          const Offset(0, -500),
        );
        await tester.pumpAndSettle();
        expect(find.text('Video 21'), findsOneWidget);
        expect(client.continuationCalls, ['tok_songs_2', 'tok_videos_2']);
      },
    );

    testWidgets(
      'clearing search while load-more is in flight resets state and ignores late response',
      (tester) async {
        final page2Completer = Completer<YtmSearchPage>();
        final client = _FakeSearchPageClient(
          onSearchPage: (query, filter, _) async => YtmSearchPage(
            items: [for (var i = 1; i <= 20; i++) _track(i)],
            continuation: 'tok_clear',
          ),
          onContinue: (_, _) => page2Completer.future,
        );

        await tester.pumpWidget(_buildSearchApp(client: client));
        await tester.pumpAndSettle();

        await _submitQuery(tester, 'love');
        await tester.pumpAndSettle();

        await tester.dragUntilVisible(
          find.byKey(const Key('search_more_loading')),
          find.byType(ListView),
          const Offset(0, -500),
        );
        await tester.pump();

        // Tap clear button while loading more.
        await tester.tap(find.byKey(const ValueKey('search_clear_visible')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('search_category_grid')), findsOneWidget);

        // Complete late response: must not reopen results or throw.
        page2Completer.complete(
          YtmSearchPage(items: [_track(21)], continuation: null),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('search_category_grid')), findsOneWidget);
        expect(find.text('Song 21'), findsNothing);
      },
    );

    testWidgets(
      'stops paging on repeated continuation token and chains 2+ pages on short viewport',
      (tester) async {
        final client = _FakeSearchPageClient(
          onSearchPage: (_, _, _) async =>
              YtmSearchPage(items: [_track(1), _track(2)], continuation: 't2'),
          onContinue: (token, _) async {
            if (token == 't2') {
              return YtmSearchPage(
                items: [_track(3), _track(4)],
                continuation: 't3',
              );
            }
            if (token == 't3') {
              // Repeat an already-used token 't2' to test loop guard.
              return YtmSearchPage(
                items: [_track(5), _track(6)],
                continuation: 't2',
              );
            }
            return const YtmSearchPage();
          },
        );

        await tester.pumpWidget(_buildSearchApp(client: client));
        await tester.pumpAndSettle();

        await _submitQuery(tester, 'short');
        await tester.pumpAndSettle();

        // Both t2 and t3 were chained automatically on short viewport,
        // and repeated t2 was NOT requested a second time.
        expect(client.continuationCalls, ['t2', 't3']);
        expect(find.text('Song 1'), findsOneWidget);
        expect(find.text('Song 4'), findsOneWidget);
        expect(find.text('Song 6'), findsOneWidget);
      },
    );

    testWidgets(
      'hideExplicit enabled after load triggers auto-fill, pauses after 3 empty pages with manual button, and resumes on tap',
      (tester) async {
        final hideExplicit = _ControllableHideExplicitNotifier(false);
        final client = _FakeSearchPageClient(
          onSearchPage: (_, _, _) async => YtmSearchPage(
            items: [
              // 2 clean + 18 explicit => fills viewport when hideExplicit=false
              _track(1),
              _track(2),
              for (var i = 3; i <= 20; i++) _track(i, isExplicit: true),
            ],
            continuation: 'exp_1',
          ),
          onContinue: (token, _) async => switch (token) {
            'exp_1' => YtmSearchPage(
              items: [_track(21, isExplicit: true)],
              continuation: 'exp_2',
            ),
            'exp_2' => YtmSearchPage(
              items: [_track(22, isExplicit: true)],
              continuation: 'exp_3',
            ),
            'exp_3' => YtmSearchPage(
              items: [_track(23, isExplicit: true)],
              continuation: 'exp_4',
            ),
            'exp_4' => YtmSearchPage(
              items: [_track(24, isExplicit: false)],
              continuation: null,
            ),
            _ => const YtmSearchPage(),
          },
        );

        await tester.pumpWidget(
          _buildSearchApp(client: client, hideExplicitNotifier: hideExplicit),
        );
        await tester.pumpAndSettle();

        await _submitQuery(tester, 'explicit');
        await tester.pumpAndSettle();
        // With hideExplicit=false, 20 rows exceed viewport -> no auto-load yet.
        expect(client.continuationCalls, isEmpty);

        // Turn hideExplicit ON after results loaded -> list shrinks to 2 items.
        hideExplicit.setDirect(true);
        await tester.pumpAndSettle();

        // Auto-fill tried 3 empty pages (exp_1..exp_3) and paused with manual button.
        expect(client.continuationCalls, ['exp_1', 'exp_2', 'exp_3']);
        final loadMoreBtn = find.byKey(const Key('search_load_more_btn'));
        expect(loadMoreBtn, findsOneWidget);
        expect(
          tester.getSize(loadMoreBtn).height,
          greaterThanOrEqualTo(kMinTapTarget),
        );

        // Tapping manual Load more resets cap and loads exp_4 (clean Song 24).
        await tester.tap(loadMoreBtn);
        await tester.pumpAndSettle();
        expect(client.continuationCalls, ['exp_1', 'exp_2', 'exp_3', 'exp_4']);
        expect(find.text('Song 24'), findsOneWidget);
        expect(loadMoreBtn, findsNothing);
      },
    );

    testWidgets(
      'hideExplicit hiding all page-1 items auto-fills and shows manual button under searchNoResults after 3 empty pages',
      (tester) async {
        final hideExplicit = _ControllableHideExplicitNotifier(true);
        final client = _FakeSearchPageClient(
          onSearchPage: (_, _, _) async => YtmSearchPage(
            items: [_track(1, isExplicit: true)],
            continuation: 'all_exp_1',
          ),
          onContinue: (token, _) async => switch (token) {
            'all_exp_1' => YtmSearchPage(
              items: [_track(2, isExplicit: true)],
              continuation: 'all_exp_2',
            ),
            'all_exp_2' => YtmSearchPage(
              items: [_track(3, isExplicit: true)],
              continuation: 'all_exp_3',
            ),
            'all_exp_3' => YtmSearchPage(
              items: [_track(4, isExplicit: true)],
              continuation: 'all_exp_4',
            ),
            'all_exp_4' => YtmSearchPage(
              items: [_track(5, isExplicit: false)],
              continuation: null,
            ),
            _ => const YtmSearchPage(),
          },
        );

        await tester.pumpWidget(
          _buildSearchApp(client: client, hideExplicitNotifier: hideExplicit),
        );
        await tester.pumpAndSettle();

        await _submitQuery(tester, 'all_explicit');
        await tester.pumpAndSettle();

        expect(client.continuationCalls, [
          'all_exp_1',
          'all_exp_2',
          'all_exp_3',
        ]);
        expect(find.byKey(const ValueKey('search_empty')), findsOneWidget);
        final loadMoreBtn = find.byKey(const Key('search_load_more_btn'));
        expect(loadMoreBtn, findsOneWidget);

        await tester.tap(loadMoreBtn);
        await tester.pumpAndSettle();
        expect(find.text('Song 5'), findsOneWidget);
      },
    );

    testWidgets(
      'footer layouts hold without overflow at 360pt RTL (ar) 1.3x and landscape 915x412',
      (tester) async {
        final cases = [
          (size: const Size(360, 740), locale: const Locale('ar'), scale: 1.3),
          (size: const Size(915, 412), locale: const Locale('ja'), scale: 1.0),
        ];

        for (final c in cases) {
          tester.view.physicalSize = c.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final completer = Completer<YtmSearchPage>();
          final client = _FakeSearchPageClient(
            onSearchPage: (_, _, _) async => YtmSearchPage(
              items: [for (var i = 1; i <= 20; i++) _track(i)],
              continuation: 'tok_layout',
            ),
            onContinue: (_, _) => completer.future,
          );

          await tester.pumpWidget(
            _buildSearchApp(
              client: client,
              locale: c.locale,
              textScale: c.scale,
            ),
          );
          await tester.pumpAndSettle();

          await _submitQuery(tester, 'layout');
          await tester.pumpAndSettle();

          await tester.dragUntilVisible(
            find.byKey(const Key('search_more_loading')),
            find.byType(ListView),
            const Offset(0, -500),
          );
          await tester.pump();
          expect(find.byKey(const Key('search_more_loading')), findsOneWidget);
          expect(tester.takeException(), isNull);

          completer.completeError(Exception('layout error'));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('search_more_error')), findsOneWidget);
          expect(tester.takeException(), isNull);

          // Also verify manual Load more button without overflow at this viewport.
          final manualClient = _FakeSearchPageClient(
            onSearchPage: (_, _, _) async =>
                YtmSearchPage(items: [_track(1)], continuation: 'm1'),
            onContinue: (token, _) async => switch (token) {
              'm1' => YtmSearchPage(items: [_track(1)], continuation: 'm2'),
              'm2' => YtmSearchPage(items: [_track(1)], continuation: 'm3'),
              'm3' => YtmSearchPage(items: [_track(1)], continuation: 'm4'),
              _ => const YtmSearchPage(),
            },
          );
          await tester.pumpWidget(
            _buildSearchApp(
              client: manualClient,
              locale: c.locale,
              textScale: c.scale,
            ),
          );
          await tester.pumpAndSettle();
          await _submitQuery(tester, 'manual');
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('search_load_more_btn')), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
