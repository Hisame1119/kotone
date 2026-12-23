import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/hidden_lyrics_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/lyrics_cache_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/unison_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_community_service.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_identity_manager.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_identity_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_identity_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/hidden_lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/hidden_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/unison_community_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

class _MemoryIdentityStore implements UnisonIdentityStore {
  UnisonKeyIdentity? identity;
  bool registered = true;

  @override
  Future<UnisonKeyIdentity?> loadIdentity() async => identity;

  @override
  Future<void> saveIdentity(UnisonKeyIdentity next) async {
    identity = next;
  }

  @override
  Future<bool> isKeyRegistered() async => registered;

  @override
  Future<void> setKeyRegistered(bool value) async {
    registered = value;
  }
}

class _NoOpTranslationService extends LyricsTranslationService {
  _NoOpTranslationService() : super(dio: Dio());

  @override
  Future<LyricsDocument> enhanceDocument(
    LyricsDocument document, {
    required TranslationTargetLanguage targetLanguage,
    bool generateTranslation = true,
    bool generateTransliteration = true,
    CancelToken? cancelToken,
  }) async => document;
}

class _MinimalYtmClient implements YtmApiClient {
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
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(queue: []);

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.invalid/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 180,
    expiresAt: DateTime.now().add(const Duration(hours: 6)),
  );

  @override
  Future<YtmAccountInfo?> fetchAccountInfo({
    YtmAuthCredentials? overrideCredentials,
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
  }) async => const YtmLibraryPage(items: [], shelves: []);

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async => true;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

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
  }) async => true;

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
  }) => const Stream.empty();

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => const Stream.empty();

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(name: 'Artist');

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
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;
}

class _FakeProvider implements LyricsProvider {
  _FakeProvider({
    required this.type,
    required this.displayName,
    required this.onFetch,
  });

  @override
  final LyricsProviderType type;

  @override
  final String displayName;

  final Future<LyricsDocument?> Function(
    LyricsQuery query,
    CancelToken? cancelToken,
  )
  onFetch;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) => onFetch(query, cancelToken);
}

LyricsDocument _doc({
  required String videoId,
  required LyricsProviderType source,
  required String lineText,
  LyricsSyncLevel syncLevel = LyricsSyncLevel.line,
  LyricsAttribution? attribution,
}) {
  return LyricsDocument(
    videoId: videoId,
    title: 'Track $videoId',
    artist: 'Artist $videoId',
    syncLevel: syncLevel,
    source: source,
    attribution: attribution,
    lines: [
      LyricsLine(
        index: 0,
        startMs: 1000,
        endMs: 4000,
        spans: const [],
        text: lineText,
      ),
    ],
  );
}

Future<void> _pumpFrames(
  WidgetTester tester, {
  int count = 8,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(step);
  }
}

void main() {
  const track1 = YtmTrack(
    videoId: 'song_1',
    title: 'Neon Highway',
    artist: 'Synth Wave',
    durationSeconds: 180,
  );
  const track2 = YtmTrack(
    videoId: 'song_2',
    title: 'Midnight Rain',
    artist: 'City Pop',
    durationSeconds: 200,
  );

  Future<ProviderContainer> mountPlayer(
    WidgetTester tester, {
    required List<LyricsProvider> providers,
    UnisonCommunityService? unisonService,
    OfflineMediaStore? offlineStore,
    HiddenLyricsStore? hiddenStore,
    LyricsCacheStore? cacheStore,
    Locale locale = const Locale('ja'),
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final store = hiddenStore ?? HiddenLyricsStore();
    final repo = LyricsRepository(
      providers: providers,
      persistentCache: cacheStore ?? LyricsCacheStore(),
      hiddenStore: store,
    );
    final identityManager = UnisonIdentityManager(
      store: _MemoryIdentityStore(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(_MinimalYtmClient()),
          onlineCheckerProvider.overrideWithValue(() async => true),
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          offlineMediaStoreProvider.overrideWithValue(
            offlineStore ?? InMemoryOfflineMediaStore(),
          ),
          hiddenLyricsStoreProvider.overrideWithValue(store),
          lyricsRepositoryProvider.overrideWithValue(repo),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpTranslationService(),
          ),
          unisonIdentityManagerProvider.overrideWithValue(identityManager),
          if (unisonService != null)
            unisonCommunityServiceProvider.overrideWithValue(unisonService),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: kAppLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildYtmDarkTheme(),
          home: const Scaffold(body: FullScreenPlayerScreen()),
        ),
      ),
    );
    await _pumpFrames(tester);
    return ProviderScope.containerOf(
      tester.element(find.byType(FullScreenPlayerScreen)),
    );
  }

  Future<void> playAndOpenLyrics(
    WidgetTester tester,
    ProviderContainer container,
    YtmTrack track,
  ) async {
    unawaited(
      container
          .read(playerControllerProvider.notifier)
          .playTrack(track, queue: [track]),
    );
    await _pumpFrames(tester, count: 12);
    await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
    await _pumpFrames(tester, count: 12);
  }

  group(
    'Issue #148: Unison downvote switching & edge cases (A1, A2, A3, A12)',
    () {
      testWidgets(
        'switches to next Unison variant with updated credit, and Undo restores + cancels vote (A1, A9)',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final voteMethods = <String>[];
          final dio = Dio()
            ..httpClientAdapter = _StubHttpAdapter((options) async {
              if (options.uri.path == '/lyrics') {
                return _jsonResponse({
                  'success': true,
                  'data': {
                    'id': 101,
                    'videoId': 'song_1',
                    'song': 'Neon Highway',
                    'artist': 'Synth Wave',
                    'lyrics': '[00:01.00] First Unison version',
                    'format': 'lrc',
                    'syncType': 'linesync',
                    'submitter': {'displayName': 'FirstCurator', 'keyId': 'k1'},
                  },
                });
              }
              if (options.uri.path == '/lyrics/variants/song_1') {
                return _jsonResponse({
                  'success': true,
                  'data': [
                    {
                      'id': 101,
                      'videoId': 'song_1',
                      'lyrics': '[00:01.00] First Unison version',
                      'format': 'lrc',
                      'syncType': 'linesync',
                      'submitter': {
                        'displayName': 'FirstCurator',
                        'keyId': 'k1',
                      },
                    },
                    {
                      'id': 102,
                      'videoId': 'song_1',
                      'lyrics': '[00:01.00] Second Unison version',
                      'format': 'lrc',
                      'syncType': 'linesync',
                      'submitter': {
                        'displayName': 'SecondCurator',
                        'keyId': 'k2',
                      },
                    },
                  ],
                });
              }
              if (options.uri.path == '/lyrics/101/vote') {
                voteMethods.add(options.method);
                return _jsonResponse({
                  'success': true,
                  'data': {'counted': true},
                });
              }
              if (options.uri.path.startsWith('/lyrics/')) {
                return _jsonResponse({'success': false}, statusCode: 404);
              }
              return _jsonResponse({'success': false}, statusCode: 404);
            });

          final identityManager = UnisonIdentityManager(
            store: _MemoryIdentityStore(),
          );
          final container = await mountPlayer(
            tester,
            providers: [UnisonLyricsProvider(dio: dio)],
            unisonService: UnisonCommunityService(
              dio: dio,
              identityManager: identityManager,
            ),
          );
          await playAndOpenLyrics(tester, container, track1);

          expect(find.text('FirstCurator'), findsOneWidget);
          expect(
            tester
                .widget<LyricsView>(find.byType(LyricsView))
                .document
                .lines
                .first
                .text,
            'First Unison version',
          );

          // Tap downvote -> POST /lyrics/101/vote -> switches to 102 (SecondCurator).
          await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
          await _pumpFrames(tester, count: 12);

          expect(voteMethods, ['POST']);
          expect(find.text('SecondCurator'), findsOneWidget);
          expect(
            tester
                .widget<LyricsView>(find.byType(LyricsView))
                .document
                .attribution
                ?.unisonLyricsId,
            102,
          );
          expect(find.text('低評価を送信し、別の Unison 歌詞へ切り替えました'), findsOneWidget);

          // Tap Undo on SnackBar -> DELETE /lyrics/101/vote + restores 101.
          await tester.tap(find.text('元に戻す'));
          await _pumpFrames(tester, count: 12);

          expect(voteMethods, ['POST', 'DELETE']);
          expect(find.text('FirstCurator'), findsOneWidget);
          expect(
            tester
                .widget<LyricsView>(find.byType(LyricsView))
                .document
                .attribution
                ?.unisonLyricsId,
            101,
          );
        },
      );

      testWidgets(
        'falls back to next provider on single Unison submission, or no-lyrics when no fallback exists (A2)',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final dio = Dio()
            ..httpClientAdapter = _StubHttpAdapter((options) async {
              if (options.uri.path == '/lyrics') {
                return _jsonResponse({
                  'success': true,
                  'data': {
                    'id': 201,
                    'videoId': 'song_1',
                    'lyrics': '[00:01.00] Only Unison',
                    'format': 'lrc',
                    'syncType': 'linesync',
                    'submitter': {'displayName': 'SoloCurator', 'keyId': 'k1'},
                  },
                });
              }
              if (options.uri.path == '/lyrics/variants/song_1') {
                return _jsonResponse({
                  'success': true,
                  'data': [
                    {
                      'id': 201,
                      'videoId': 'song_1',
                      'lyrics': '[00:01.00] Only Unison',
                      'format': 'lrc',
                      'syncType': 'linesync',
                      'submitter': {
                        'displayName': 'SoloCurator',
                        'keyId': 'k1',
                      },
                    },
                  ],
                });
              }
              if (options.uri.path == '/lyrics/201/vote') {
                return _jsonResponse({
                  'success': true,
                  'data': {
                    'counted': false,
                  }, // A3: counted: false still switches
                });
              }
              return _jsonResponse({'success': false}, statusCode: 404);
            });

          final identityManager = UnisonIdentityManager(
            store: _MemoryIdentityStore(),
          );
          final container = await mountPlayer(
            tester,
            providers: [
              UnisonLyricsProvider(dio: dio),
              _FakeProvider(
                type: LyricsProviderType.lrclib,
                displayName: 'LRCLIB',
                onFetch: (q, _) async => _doc(
                  videoId: q.videoId,
                  source: LyricsProviderType.lrclib,
                  lineText: 'Fallback LRCLIB line',
                ),
              ),
            ],
            unisonService: UnisonCommunityService(
              dio: dio,
              identityManager: identityManager,
            ),
          );
          await playAndOpenLyrics(tester, container, track1);

          await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
          await _pumpFrames(tester, count: 12);

          final docAfter = tester
              .widget<LyricsView>(find.byType(LyricsView))
              .document;
          expect(docAfter.source, LyricsProviderType.lrclib);
          expect(docAfter.lines.first.text, 'Fallback LRCLIB line');
          expect(find.text('低評価を送信し、この歌詞を非表示にしました'), findsOneWidget);
        },
      );

      testWidgets(
        'does not hide or switch when Unison vote fails, and Undo local unhide survives vote-cancel failure (A3, A12-4)',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          var failPost = true;
          final dio = Dio()
            ..httpClientAdapter = _StubHttpAdapter((options) async {
              if (options.uri.path == '/lyrics') {
                return _jsonResponse({
                  'success': true,
                  'data': {
                    'id': 301,
                    'videoId': 'song_1',
                    'lyrics': '[00:01.00] Unison 301',
                    'format': 'lrc',
                    'syncType': 'linesync',
                    'submitter': {'displayName': 'Curator301', 'keyId': 'k1'},
                  },
                });
              }
              if (options.uri.path == '/lyrics/variants/song_1') {
                return _jsonResponse({
                  'success': true,
                  'data': [
                    {
                      'id': 301,
                      'videoId': 'song_1',
                      'lyrics': '[00:01.00] Unison 301',
                      'format': 'lrc',
                      'syncType': 'linesync',
                      'submitter': {'displayName': 'Curator301', 'keyId': 'k1'},
                    },
                  ],
                });
              }
              if (options.uri.path == '/lyrics/301/vote' &&
                  options.method == 'POST') {
                if (failPost) {
                  return _jsonResponse({
                    'success': false,
                    'error': {'code': 'RATE_LIMITED'},
                  }, statusCode: 429);
                }
                return _jsonResponse({
                  'success': true,
                  'data': {'counted': true},
                });
              }
              if (options.uri.path == '/lyrics/301/vote' &&
                  options.method == 'DELETE') {
                return _jsonResponse({'success': false}, statusCode: 500);
              }
              return _jsonResponse({'success': false}, statusCode: 404);
            });

          final identityManager = UnisonIdentityManager(
            store: _MemoryIdentityStore(),
          );
          final container = await mountPlayer(
            tester,
            providers: [UnisonLyricsProvider(dio: dio)],
            unisonService: UnisonCommunityService(
              dio: dio,
              identityManager: identityManager,
            ),
          );
          await playAndOpenLyrics(tester, container, track1);

          // First attempt fails (429): must stay on Unison 301 and NOT hide.
          await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
          await _pumpFrames(tester, count: 10);
          expect(find.byType(LyricsView), findsOneWidget);
          expect(
            await container
                .read(hiddenLyricsStoreProvider)
                .hiddenUnisonIdsFor('song_1'),
            isEmpty,
          );

          // Second attempt succeeds -> no fallback -> shows no-lyrics + request button.
          failPost = false;
          await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
          await _pumpFrames(tester, count: 12);
          expect(find.byType(LyricsView), findsNothing);
          expect(
            find.byKey(const Key('lyrics_unison_request_btn')),
            findsOneWidget,
          );

          // Undo while DELETE /vote returns 500 -> local unhide & restore still succeeds.
          await tester.tap(find.text('元に戻す'));
          await _pumpFrames(tester, count: 12);
          expect(find.byType(LyricsView), findsOneWidget);
          expect(
            await container
                .read(hiddenLyricsStoreProvider)
                .hiddenUnisonIdsFor('song_1'),
            isEmpty,
          );
        },
      );

      testWidgets(
        'Unison vote response completing after track change does not overwrite new track lyrics (A12-1)',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final voteCompleter = Completer<ResponseBody>();
          final dio = Dio()
            ..httpClientAdapter = _StubHttpAdapter((options) async {
              if (options.uri.path == '/lyrics') {
                final vid = options.queryParameters['v'];
                if (vid == 'song_1') {
                  return _jsonResponse({
                    'success': true,
                    'data': {
                      'id': 401,
                      'videoId': 'song_1',
                      'lyrics': '[00:01.00] Track 1 Unison',
                      'format': 'lrc',
                      'syncType': 'linesync',
                      'submitter': {'displayName': 'T1Curator', 'keyId': 'k1'},
                    },
                  });
                }
                return _jsonResponse({
                  'success': true,
                  'data': {
                    'id': 402,
                    'videoId': 'song_2',
                    'lyrics': '[00:01.00] Track 2 Unison',
                    'format': 'lrc',
                    'syncType': 'linesync',
                    'submitter': {'displayName': 'T2Curator', 'keyId': 'k2'},
                  },
                });
              }
              if (options.uri.path == '/lyrics/401/vote') {
                return voteCompleter.future;
              }
              return _jsonResponse({'success': true, 'data': []});
            });

          final identityManager = UnisonIdentityManager(
            store: _MemoryIdentityStore(),
          );
          final container = await mountPlayer(
            tester,
            providers: [UnisonLyricsProvider(dio: dio)],
            unisonService: UnisonCommunityService(
              dio: dio,
              identityManager: identityManager,
            ),
          );
          await playAndOpenLyrics(tester, container, track1);

          // Start downvote on track1.
          await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
          await _pumpFrames(tester, count: 4);

          // Switch to track2 while vote is in flight.
          unawaited(
            container
                .read(playerControllerProvider.notifier)
                .playTrack(track2, queue: [track2]),
          );
          await _pumpFrames(tester, count: 12);
          expect(find.text('T2Curator'), findsOneWidget);

          // Complete track1's vote now.
          voteCompleter.complete(
            _jsonResponse({
              'success': true,
              'data': {'counted': true},
            }),
          );
          await _pumpFrames(tester, count: 12);

          // Track 2's lyrics remain intact, and 401 is recorded hidden for song_1.
          expect(find.text('T2Curator'), findsOneWidget);
          expect(
            await container
                .read(hiddenLyricsStoreProvider)
                .hiddenUnisonIdsFor('song_1'),
            equals({401}),
          );
        },
      );

      testWidgets(
        'transitions to no-lyrics fallback instead of leaving hidden lyrics on screen when replacement fetch throws',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          var throwOnRefetch = false;
          final container = await mountPlayer(
            tester,
            providers: [
              _FakeProvider(
                type: LyricsProviderType.lrclib,
                displayName: 'LRCLIB',
                onFetch: (q, _) async {
                  if (throwOnRefetch) {
                    throw StateError('Simulated provider crash');
                  }
                  return _doc(
                    videoId: q.videoId,
                    source: LyricsProviderType.lrclib,
                    lineText: 'Initial LRCLIB lyrics',
                  );
                },
              ),
            ],
          );
          await playAndOpenLyrics(tester, container, track1);
          expect(find.byType(LyricsView), findsOneWidget);

          // Make subsequent fallback fetch throw after hide is persisted.
          throwOnRefetch = true;
          await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
          await _pumpFrames(tester, count: 4);
          await tester.tap(find.byKey(const Key('lyrics_vote_up_btn')));
          await _pumpFrames(tester, count: 12);

          // Old hidden lyrics must NOT stay on screen; transitions cleanly to no-lyrics state.
          expect(find.byType(LyricsView), findsNothing);
          expect(
            find.byKey(const Key('lyrics_unison_request_btn')),
            findsOneWidget,
          );
          expect(find.text('この歌詞を非表示にしました。今後は表示されません'), findsOneWidget);

          // Undo restores the lyrics once the provider recovers.
          throwOnRefetch = false;
          await tester.tap(find.text('元に戻す'));
          await _pumpFrames(tester, count: 12);
          expect(find.byType(LyricsView), findsOneWidget);
        },
      );
    },
  );

  group('Issue #148: Non-Unison two-step local hide, auto-disarm, and sample exclusion (A4, A5, A6, A10, A12)', () {
    testWidgets(
      'non-Unison tooltips, step-1 guidance, same-button cancel (A5), transformed-button hide + Undo (A4), and track-change Undo (A12-3)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final container = await mountPlayer(
          tester,
          providers: [
            _FakeProvider(
              type: LyricsProviderType.lrclib,
              displayName: 'LRCLIB',
              onFetch: (q, _) async => _doc(
                videoId: q.videoId,
                source: LyricsProviderType.lrclib,
                lineText: 'LRCLIB lyrics for ${q.videoId}',
              ),
            ),
            _FakeProvider(
              type: LyricsProviderType.netease,
              displayName: 'NetEase Cloud Music',
              onFetch: (q, _) async => _doc(
                videoId: q.videoId,
                source: LyricsProviderType.netease,
                lineText: 'NetEase fallback for ${q.videoId}',
              ),
            ),
          ],
        );
        await playAndOpenLyrics(tester, container, track1);

        // Initial non-Unison state (A10).
        var upBtn = tester.widget<IconButton>(
          find.byKey(const Key('lyrics_vote_up_btn')),
        );
        var downBtn = tester.widget<IconButton>(
          find.byKey(const Key('lyrics_vote_down_btn')),
        );
        expect(upBtn.onPressed, isNull);
        expect(upBtn.tooltip, '高評価は Unison 歌詞でのみ利用できます');
        expect(downBtn.onPressed, isNotNull);
        expect(downBtn.tooltip, 'この歌詞を非表示にする');

        // Press 1 on original downvote -> arms static red glow + guidance SnackBar + transforms upvote button.
        await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
        await _pumpFrames(tester, count: 6);

        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_confirm_glow')),
          findsOneWidget,
        );
        expect(
          find.text('変化したもう一方の低評価ボタンを押すと、この歌詞を非表示にします（元のボタンをもう一度押すと取り消します）'),
          findsOneWidget,
        );
        upBtn = tester.widget<IconButton>(
          find.byKey(const Key('lyrics_vote_up_btn')),
        );
        downBtn = tester.widget<IconButton>(
          find.byKey(const Key('lyrics_vote_down_btn')),
        );
        expect(upBtn.onPressed, isNotNull);
        expect(upBtn.tooltip, '押してこの歌詞を非表示にする');
        expect(downBtn.tooltip, '非表示の選択を取り消す');

        // A5: Press 2 on original downvote -> cancels only, does NOT hide!
        await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
        await _pumpFrames(tester, count: 6);

        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsNothing,
        );
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('lyrics_vote_up_btn')))
              .onPressed,
          isNull,
        );
        expect(
          tester.widget<LyricsView>(find.byType(LyricsView)).document.source,
          LyricsProviderType.lrclib,
        );
        expect(
          await container.read(hiddenLyricsStoreProvider).loadAll(),
          isEmpty,
        );

        // A4: Arm again and press transformed former-upvote button -> hides immediately + switches to NetEase.
        await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
        await _pumpFrames(tester, count: 4);
        await tester.tap(find.byKey(const Key('lyrics_vote_up_btn')));
        await _pumpFrames(tester, count: 12);

        expect(
          tester.widget<LyricsView>(find.byType(LyricsView)).document.source,
          LyricsProviderType.netease,
        );
        expect(find.text('この歌詞を非表示にしました。今後は表示されません'), findsOneWidget);
        expect(
          (await container.read(hiddenLyricsStoreProvider).loadAll()).length,
          1,
        );

        // A12-3: Undo -> restores LRCLIB -> re-hide -> change track -> Undo un-hides song_1 without disrupting song_2.
        await tester.tap(find.text('元に戻す'));
        await _pumpFrames(tester, count: 12);
        expect(
          tester.widget<LyricsView>(find.byType(LyricsView)).document.source,
          LyricsProviderType.lrclib,
        );

        // Re-hide song_1 LRCLIB.
        await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
        await _pumpFrames(tester, count: 4);
        await tester.tap(find.byKey(const Key('lyrics_vote_up_btn')));
        await _pumpFrames(tester, count: 10);
        expect(
          (await container.read(hiddenLyricsStoreProvider).loadAll()).length,
          1,
        );

        // Switch to song_2, then tap Undo from song_1's SnackBar.
        unawaited(
          container
              .read(playerControllerProvider.notifier)
              .playTrack(track2, queue: [track2]),
        );
        await _pumpFrames(tester, count: 10);
        await tester.tap(find.text('元に戻す'));
        await _pumpFrames(tester, count: 10);

        expect(
          await container.read(hiddenLyricsStoreProvider).loadAll(),
          isEmpty,
        );
        expect(
          tester
              .widget<LyricsView>(find.byType(LyricsView))
              .document
              .lines
              .first
              .text,
          'LRCLIB lyrics for song_2',
        );
      },
    );

    testWidgets(
      'auto-disarms on 8-second timeout and tab leave, and keeps sample lyrics disabled (A6, A10)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final container = await mountPlayer(
          tester,
          providers: [
            _FakeProvider(
              type: LyricsProviderType.lrclib,
              displayName: 'LRCLIB',
              onFetch: (q, _) async => _doc(
                videoId: q.videoId,
                source: LyricsProviderType.lrclib,
                lineText: 'Sample test line',
              ),
            ),
          ],
        );
        await playAndOpenLyrics(tester, container, track1);

        // Arm -> wait 8 seconds -> auto-disarms.
        await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
        await _pumpFrames(tester, count: 4);
        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 9));
        await _pumpFrames(tester, count: 4);
        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsNothing,
        );

        // Arm -> switch to queue tab -> switch back -> disarmed.
        await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
        await _pumpFrames(tester, count: 4);
        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        await _pumpFrames(tester, count: 8);
        await tester.tap(find.byKey(const Key('drawer_tab_lyrics_btn')));
        await _pumpFrames(tester, count: 8);
        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsNothing,
        );

        // Arm -> close drawer -> re-open lyrics -> disarmed.
        await tester.tap(find.byKey(const Key('lyrics_vote_down_btn')));
        await _pumpFrames(tester, count: 4);
        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
        await _pumpFrames(tester, count: 10);
        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        await _pumpFrames(tester, count: 10);
        expect(
          find.byKey(const ValueKey<String>('lyrics_hide_armed_glow')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'keeps sample lyrics vote buttons disabled with Unison-only tooltip (A10)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final container = await mountPlayer(
          tester,
          providers: [
            _FakeProvider(
              type: LyricsProviderType.sample,
              displayName: 'Sample',
              onFetch: (q, _) async => _doc(
                videoId: q.videoId,
                source: LyricsProviderType.sample,
                lineText: 'Local sample lyrics',
              ),
            ),
          ],
        );
        await playAndOpenLyrics(tester, container, track1);

        final upBtn = tester.widget<IconButton>(
          find.byKey(const Key('lyrics_vote_up_btn')),
        );
        final downBtn = tester.widget<IconButton>(
          find.byKey(const Key('lyrics_vote_down_btn')),
        );
        expect(upBtn.onPressed, isNull);
        expect(downBtn.onPressed, isNull);
        expect(upBtn.tooltip, 'Unison 歌詞でのみ投票できます');
        expect(downBtn.tooltip, 'Unison 歌詞でのみ投票できます');
      },
    );

    testWidgets(
      'skips hidden offline embedded lyrics (A7) and guards manual selection against slow auto-fetch (A12-6)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final offlineStore = InMemoryOfflineMediaStore();
        final offlineDoc = _doc(
          videoId: 'song_1',
          source: LyricsProviderType.lrclib,
          lineText: 'Bad offline lyrics',
        );
        await offlineStore.saveTrack(
          record: DownloadedTrackRecord(
            track: track1,
            mimeType: 'audio/mp4',
            audioSizeBytes: 1024,
            hasLyrics: true,
            downloadedAt: DateTime.utc(2026, 12, 24),
          ),
          audioBytes: Uint8List.fromList(const [1, 2, 3, 4]),
          lyricsOutcome: LyricsFetchOutcome(
            document: offlineDoc,
            attemptedProviders: const ['LRCLIB'],
          ),
        );

        final hiddenStore = HiddenLyricsStore();
        await hiddenStore.add(
          HiddenLyricsEntry(
            kind: HiddenLyricsKind.providerContent,
            videoId: 'song_1',
            provider: LyricsProviderType.lrclib,
            contentHash: computeLyricsContentHash(offlineDoc),
            trackTitle: track1.title,
            trackArtist: track1.artist,
            hiddenAt: DateTime.utc(2026, 12, 24),
          ),
        );

        final slowAutoCompleter = Completer<LyricsDocument?>();
        final container = await mountPlayer(
          tester,
          offlineStore: offlineStore,
          hiddenStore: hiddenStore,
          providers: [
            _FakeProvider(
              type: LyricsProviderType.netease,
              displayName: 'NetEase Cloud Music',
              onFetch: (q, _) => slowAutoCompleter.future,
            ),
            _FakeProvider(
              type: LyricsProviderType.kugou,
              displayName: 'KuGou',
              onFetch: (q, _) async => _doc(
                videoId: q.videoId,
                source: LyricsProviderType.kugou,
                lineText: 'Manual KuGou lyrics',
              ),
            ),
          ],
        );

        // Start playback: hidden offline lyrics must be skipped -> waits for slow auto-fetch.
        unawaited(
          container
              .read(playerControllerProvider.notifier)
              .playTrack(track1, queue: [track1]),
        );
        await _pumpFrames(tester, count: 6);

        // User manually selects KuGou while slow auto-fetch is still pending.
        final picked = await container
            .read(playerControllerProvider.notifier)
            .selectLyricsProvider(LyricsProviderType.kugou);
        expect(picked, isTrue);
        await _pumpFrames(tester, count: 6);

        // Now complete the slow auto-fetch -> must NOT overwrite KuGou.
        slowAutoCompleter.complete(
          _doc(
            videoId: 'song_1',
            source: LyricsProviderType.netease,
            lineText: 'Late auto NetEase lyrics',
          ),
        );
        await _pumpFrames(tester, count: 8);

        expect(
          container
              .read(playerControllerProvider)
              .lyricsOutcome
              ?.document
              .source,
          LyricsProviderType.kugou,
        );
        expect(
          container
              .read(playerControllerProvider)
              .lyricsOutcome
              ?.document
              .lines
              .first
              .text,
          'Manual KuGou lyrics',
        );
      },
    );
  });

  group('Issue #148: Settings HiddenLyricsPage recovery & narrow/RTL/textScale layout (A9, A11)', () {
    testWidgets(
      'lists hidden entries, restores individually, and clears all with confirmation across 360pt/1.3x/RTL',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final hiddenStore = HiddenLyricsStore();
        final entry1 = HiddenLyricsEntry(
          kind: HiddenLyricsKind.unisonSubmission,
          videoId: 'song_1',
          provider: LyricsProviderType.unison,
          unisonLyricsId: 901,
          trackTitle: 'Neon Highway Extended Mix Title',
          trackArtist: 'Synth Wave Collective',
          submitterDisplayName: 'CuratorOne',
          hiddenAt: DateTime.utc(2026, 12, 24, 2),
        );
        final entry2 = HiddenLyricsEntry(
          kind: HiddenLyricsKind.providerContent,
          videoId: 'song_2',
          provider: LyricsProviderType.lrclib,
          contentHash: 'abc123',
          trackTitle: 'Midnight Rain',
          trackArtist: 'City Pop',
          hiddenAt: DateTime.utc(2026, 12, 24, 1),
        );
        await hiddenStore.add(entry1);
        await hiddenStore.add(entry2);

        for (final cfg in const [
          (locale: Locale('ja'), width: 360.0, height: 780.0, textScale: 1.3),
          (locale: Locale('ar'), width: 360.0, height: 780.0, textScale: 1.3),
        ]) {
          tester.view.physicalSize = Size(cfg.width, cfg.height);
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey<String>(
                'settings_scope_${cfg.locale.languageCode}',
              ),
              overrides: [
                ytmInnerTubeClientProvider.overrideWithValue(
                  _MinimalYtmClient(),
                ),
                onlineCheckerProvider.overrideWithValue(() async => true),
                audioBackendProvider.overrideWithValue(MockAudioBackend()),
                offlineMediaStoreProvider.overrideWithValue(
                  InMemoryOfflineMediaStore(),
                ),
                hiddenLyricsStoreProvider.overrideWithValue(hiddenStore),
                lyricsRepositoryProvider.overrideWithValue(
                  LyricsRepository(
                    providers: const [],
                    hiddenStore: hiddenStore,
                  ),
                ),
                lyricsTranslationServiceProvider.overrideWithValue(
                  _NoOpTranslationService(),
                ),
              ],
              child: MaterialApp(
                locale: cfg.locale,
                localizationsDelegates: kAppLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                theme: buildYtmDarkTheme(),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(cfg.textScale)),
                  child: child!,
                ),
                home: const Scaffold(body: LyricsSettingsPage(isRoot: true)),
              ),
            ),
          );
          await _pumpFrames(tester, count: 8);
          expect(tester.takeException(), isNull);

          await tester.tap(
            find.byKey(const Key('settings_lyrics_hidden_tile')),
          );
          await _pumpFrames(tester, count: 10);
          expect(
            find.byKey(const Key('settings_lyrics_hidden_page')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          // Check restore button meets 44pt minimum tap target.
          final restoreRect = tester.getRect(
            find.byKey(
              ValueKey<String>('hidden_lyrics_restore_${entry1.entryKey}'),
            ),
          );
          expect(restoreRect.width, greaterThanOrEqualTo(44));
          expect(restoreRect.height, greaterThanOrEqualTo(44));
        }

        // Restore entry1 individually on the active page.
        await tester.tap(
          find.byKey(
            ValueKey<String>('hidden_lyrics_restore_${entry1.entryKey}'),
          ),
        );
        await _pumpFrames(tester, count: 8);
        expect(
          find.byKey(ValueKey<String>('hidden_lyrics_tile_${entry1.entryKey}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey<String>('hidden_lyrics_tile_${entry2.entryKey}')),
          findsOneWidget,
        );

        // Clear all requires confirmation dialog.
        await tester.tap(
          find.byKey(const Key('settings_lyrics_hidden_clear_all_btn')),
        );
        await _pumpFrames(tester, count: 6);
        expect(find.byKey(const Key('confirm_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('sheet_confirm_btn')));
        await _pumpFrames(tester, count: 8);

        expect(
          find.byKey(const Key('settings_lyrics_hidden_empty_text')),
          findsOneWidget,
        );
        expect(await hiddenStore.loadAll(), isEmpty);

        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });
}
