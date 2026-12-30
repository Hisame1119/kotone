import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feed_cache_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/explicit_badge.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_shelf_section.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _cleanTrack = YtmTrack(
  videoId: 'clean_001',
  title: 'Clean Song',
  artist: 'Clean Artist',
  durationSeconds: 180,
);

const _explicitTrack = YtmTrack(
  videoId: 'explicit_001',
  title: 'Explicit Song',
  artist: 'Explicit Artist',
  durationSeconds: 195,
  isExplicit: true,
);

const _explicitNoSubtitleTrack = YtmTrack(
  videoId: 'explicit_nosub',
  title: 'Explicit Without Subtitle',
  artist: '',
  isExplicit: true,
);

const _explicitAlbum = YtmTrack(
  videoId: '',
  title: 'Album Marked Explicit',
  artist: 'Album Artist',
  browseId: 'MPREb_EXPLICIT_ALBUM',
  itemType: YtmItemType.album,
  isExplicit: true,
);

final _signedInAuth = YtmAuthState(
  credentials: YtmAuthCredentials(
    rawCookie: 'SAPISID=test; SID=test',
    sapisid: 'test',
    accountHandle: '@tester',
    savedAt: DateTime.utc(2026, 12, 30),
  ),
);

class _StubAuthController extends AuthController {
  _StubAuthController(this._initial);
  final YtmAuthState _initial;

  @override
  YtmAuthState build() => _initial;
}

class _StubDownloadController extends DownloadController {
  _StubDownloadController([this._initial = const DownloadsState()]);
  final DownloadsState _initial;

  @override
  DownloadsState build() => _initial;
}

class _StubPlayerController extends PlayerController {
  _StubPlayerController([this._initial = const PlayerQueueState()]);
  final PlayerQueueState _initial;
  List<YtmTrack>? lastPlayedQueue;
  YtmTrack? lastPlayedTrack;

  @override
  PlayerQueueState build() => _initial;

  @override
  Future<void> refreshPlaybackHistory() async {}

  @override
  Future<void> addSearchQuery(String query) async {}

  @override
  Future<void> playTrack(
    YtmTrack track, {
    int startPositionMs = 0,
    List<YtmTrack>? queue,
    String? overrideStreamUrl,
    String? fallbackStreamUrl,
    bool fetchWatchNextContext = true,
    bool routeLiveToStation = true,
  }) async {
    lastPlayedTrack = track;
    lastPlayedQueue = queue;
  }

  @override
  Future<void> playQueue(
    List<YtmTrack> tracks, {
    int initialIndex = 0,
    bool shuffle = false,
  }) async {
    lastPlayedQueue = tracks;
    if (tracks.isNotEmpty) {
      lastPlayedTrack = tracks[initialIndex.clamp(0, tracks.length - 1)];
    }
  }
}

class _StaticHomeShelvesNotifier extends YtmHomeShelvesNotifier {
  _StaticHomeShelvesNotifier(this._shelves);
  final List<YtmShelf> _shelves;

  @override
  Future<List<YtmShelf>> build() async => _shelves;
}

class _PendingHomeShelvesNotifier extends YtmHomeShelvesNotifier {
  _PendingHomeShelvesNotifier(this._completer);
  final Completer<List<YtmShelf>> _completer;

  @override
  Future<List<YtmShelf>> build() => _completer.future;
}

class _ErrorHomeShelvesNotifier extends YtmHomeShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() => Future.error(Exception('home boom'));
}

class _StaticExploreShelvesNotifier extends YtmExploreShelvesNotifier {
  _StaticExploreShelvesNotifier(this._shelves);
  final List<YtmShelf> _shelves;

  @override
  Future<List<YtmShelf>> build() async => _shelves;
}

class _StaticAccountLibraryNotifier extends YtmAccountLibraryNotifier {
  _StaticAccountLibraryNotifier(this._shelves);
  final List<YtmShelf> _shelves;

  @override
  Future<List<YtmShelf>> build() async => _shelves;
}

class _StubQuickAccessPinsNotifier extends YtmQuickAccessPinsNotifier {
  _StubQuickAccessPinsNotifier([this._pins = const []]);
  final List<YtmTrack> _pins;

  @override
  Future<List<YtmTrack>> build() async => _pins;

  @override
  Future<void> syncFromRemoteItems(Iterable<YtmTrack> remoteItems) async {}
}

class _FakeFeedCacheStore extends YtmFeedCacheStore {
  @override
  Future<List<YtmTrack>?> loadTracks(
    String scope,
    String feedKey, {
    Duration maxAge = const Duration(days: 7),
  }) async => null;

  @override
  Future<void> saveTracks(
    String scope,
    String feedKey,
    List<YtmTrack> tracks,
  ) async {}

  @override
  Future<List<YtmShelf>?> loadShelves(
    String scope,
    String feedKey, {
    Duration maxAge = const Duration(days: 7),
  }) async => null;

  @override
  Future<void> saveShelves(
    String scope,
    String feedKey,
    List<YtmShelf> shelves,
  ) async {}
}

class _FakeYtmClient extends YtmInnerTubeClient implements YtmPlaylistApi {
  _FakeYtmClient({
    this.searchResults = const [],
    this.libraryPage = const YtmLibraryPage(),
    this.collectionPage,
    this.suggestions = const [],
  });

  final List<YtmTrack> searchResults;
  final YtmLibraryPage libraryPage;
  final YtmCollectionPage? collectionPage;
  final List<YtmTrack> suggestions;

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => searchResults;

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async => libraryPage;

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    if (collectionPage != null) {
      yield collectionPage!;
    } else {
      yield const YtmCollectionPage(
        header: YtmCollectionHeader(),
        items: [],
        isComplete: true,
      );
    }
  }

  @override
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  }) async => YtmPlaylistSuggestions(tracks: suggestions);

  @override
  Future<void> warmUpPlayerVisitorData() async {}
}

Widget _wrapApp({
  required Widget child,
  required ProviderContainer container,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: kAppLocalizationsDelegates,
      theme: buildYtmLightTheme(),
      darkTheme: buildYtmDarkTheme(),
      themeMode: ThemeMode.dark,
      builder: (context, c) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: c!,
      ),
      home: child,
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group(
    'AC1 & AC4: hideExplicit filters the five reported lists reactively',
    () {
      testWidgets(
        'home mood list hides explicit songs, uses post-filter 9-item split, and re-shows when off',
        (tester) async {
          final moodTracks = <YtmTrack>[
            _explicitTrack,
            for (var i = 1; i <= 9; i++)
              YtmTrack(
                videoId: 'clean_$i',
                title: 'Clean Mood $i',
                artist: 'Artist $i',
              ),
          ];
          final client = _FakeYtmClient(searchResults: moodTracks);
          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              ytmInnerTubeClientProvider.overrideWithValue(client),
              ytmFeedCacheStoreProvider.overrideWithValue(
                _FakeFeedCacheStore(),
              ),
              ytmHomeShelvesProvider.overrideWith(
                () => _StaticHomeShelvesNotifier(const []),
              ),
              ytmQuickAccessPinsProvider.overrideWith(
                () => _StubQuickAccessPinsNotifier(),
              ),
              authControllerProvider.overrideWith(
                () => _StubAuthController(const YtmAuthState()),
              ),
              downloadControllerProvider.overrideWith(
                () => _StubDownloadController(),
              ),
              playerControllerProvider.overrideWith(
                () => _StubPlayerController(),
              ),
            ],
          );
          addTearDown(container.dispose);

          await container.read(hideExplicitProvider.notifier).setEnabled(true);
          await tester.pumpWidget(
            _wrapApp(child: const HomeScreen(), container: container),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('home_mood_chip_relax')));
          await tester.pumpAndSettle();

          final l10n = lookupAppLocalizations(const Locale('en'));
          expect(find.text('Clean Mood 1'), findsOneWidget);
          expect(find.text('Explicit Song'), findsNothing);
          // 10 raw items minus 1 explicit = 9 filtered items -> no extraTracks section.
          expect(find.text(l10n.homeMoreToExplore), findsNothing);

          await container.read(hideExplicitProvider.notifier).setEnabled(false);
          await tester.pumpAndSettle();

          expect(find.text('Explicit Song'), findsOneWidget);
          // Back to 10 items -> 10th item appears under "More to explore".
          expect(find.text(l10n.homeMoreToExplore), findsOneWidget);
        },
      );

      testWidgets(
        'home mood shows empty message when all mood tracks are explicit',
        (tester) async {
          final client = _FakeYtmClient(searchResults: const [_explicitTrack]);
          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              ytmInnerTubeClientProvider.overrideWithValue(client),
              ytmFeedCacheStoreProvider.overrideWithValue(
                _FakeFeedCacheStore(),
              ),
              ytmHomeShelvesProvider.overrideWith(
                () => _StaticHomeShelvesNotifier(const []),
              ),
              ytmQuickAccessPinsProvider.overrideWith(
                () => _StubQuickAccessPinsNotifier(),
              ),
              authControllerProvider.overrideWith(
                () => _StubAuthController(const YtmAuthState()),
              ),
              downloadControllerProvider.overrideWith(
                () => _StubDownloadController(),
              ),
              playerControllerProvider.overrideWith(
                () => _StubPlayerController(),
              ),
            ],
          );
          addTearDown(container.dispose);

          await container.read(hideExplicitProvider.notifier).setEnabled(true);
          await tester.pumpWidget(
            _wrapApp(child: const HomeScreen(), container: container),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('home_mood_chip_relax')));
          await tester.pumpAndSettle();

          final l10n = lookupAppLocalizations(const Locale('en'));
          expect(find.text('Explicit Song'), findsNothing);
          expect(find.text(l10n.homeMoodEmpty), findsOneWidget);
        },
      );

      testWidgets('search explore shelves hide explicit songs reactively', (
        tester,
      ) async {
        final exploreShelves = const [
          YtmShelf(title: 'Trending', items: [_explicitTrack, _cleanTrack]),
          YtmShelf(title: 'Explicit Only Shelf', items: [_explicitTrack]),
        ];
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeYtmClient()),
            ytmExploreShelvesProvider.overrideWith(
              () => _StaticExploreShelvesNotifier(exploreShelves),
            ),
            authControllerProvider.overrideWith(
              () => _StubAuthController(const YtmAuthState()),
            ),
            downloadControllerProvider.overrideWith(
              () => _StubDownloadController(),
            ),
            playerControllerProvider.overrideWith(
              () => _StubPlayerController(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await tester.pumpWidget(
          _wrapApp(child: const SearchScreen(), container: container),
        );
        await tester.pumpAndSettle();

        expect(find.text('Clean Song'), findsOneWidget);
        expect(find.text('Explicit Song'), findsNothing);
        expect(find.text('Explicit Only Shelf'), findsNothing);

        await container.read(hideExplicitProvider.notifier).setEnabled(false);
        await tester.pumpAndSettle();

        expect(find.text('Explicit Song'), findsWidgets);
        expect(find.text('Explicit Only Shelf'), findsOneWidget);
      });

      testWidgets('playback history screen hides explicit songs reactively', (
        tester,
      ) async {
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            authControllerProvider.overrideWith(
              () => _StubAuthController(const YtmAuthState()),
            ),
            downloadControllerProvider.overrideWith(
              () => _StubDownloadController(),
            ),
            playerControllerProvider.overrideWith(
              () => _StubPlayerController(
                const PlayerQueueState(
                  recentTracks: [_explicitTrack, _cleanTrack],
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await tester.pumpWidget(
          _wrapApp(child: const LibraryHistoryScreen(), container: container),
        );
        await tester.pumpAndSettle();

        expect(find.text('Clean Song'), findsOneWidget);
        expect(find.text('Explicit Song'), findsNothing);

        await container.read(hideExplicitProvider.notifier).setEnabled(false);
        await tester.pumpAndSettle();

        expect(find.text('Explicit Song'), findsOneWidget);
      });

      testWidgets(
        'library list and grid hide explicit songs, keep collections, and pass filtered queue',
        (tester) async {
          final player = _StubPlayerController();
          final client = _FakeYtmClient(
            libraryPage: const YtmLibraryPage(
              items: [_explicitTrack, _cleanTrack, _explicitAlbum],
            ),
          );
          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              ytmInnerTubeClientProvider.overrideWithValue(client),
              ytmAccountLibraryProvider.overrideWith(
                () => _StaticAccountLibraryNotifier(const []),
              ),
              ytmQuickAccessPinsProvider.overrideWith(
                () => _StubQuickAccessPinsNotifier(),
              ),
              authControllerProvider.overrideWith(
                () => _StubAuthController(_signedInAuth),
              ),
              downloadControllerProvider.overrideWith(
                () => _StubDownloadController(),
              ),
              playerControllerProvider.overrideWith(() => player),
            ],
          );
          addTearDown(container.dispose);

          await container.read(hideExplicitProvider.notifier).setEnabled(true);
          await tester.pumpWidget(
            _wrapApp(child: const LibraryScreen(), container: container),
          );
          await tester.pumpAndSettle();

          expect(find.text('Clean Song'), findsOneWidget);
          expect(find.text('Album Marked Explicit'), findsOneWidget);
          expect(find.text('Explicit Song'), findsNothing);

          // Tap Clean Song in list view -> queueContext must exclude Explicit Song.
          await tester.tap(find.text('Clean Song'));
          await tester.pump();
          expect(player.lastPlayedQueue, equals(const [_cleanTrack]));

          // Switch to grid view -> still hides Explicit Song and keeps filtered queue.
          await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('library_grid_view')), findsOneWidget);
          expect(find.text('Clean Song'), findsOneWidget);
          expect(find.text('Explicit Song'), findsNothing);

          await tester.tap(find.text('Clean Song'));
          await tester.pump();
          expect(player.lastPlayedQueue, equals(const [_cleanTrack]));

          // Turn setting off -> Explicit Song reappears with E badge.
          await container.read(hideExplicitProvider.notifier).setEnabled(false);
          await tester.pumpAndSettle();
          expect(find.text('Explicit Song'), findsOneWidget);
          expect(find.byType(ExplicitBadge), findsOneWidget);
        },
      );

      testWidgets(
        'player related list hides explicit songs and shows empty message when all filtered',
        (tester) async {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              authControllerProvider.overrideWith(
                () => _StubAuthController(const YtmAuthState()),
              ),
              downloadControllerProvider.overrideWith(
                () => _StubDownloadController(),
              ),
              playerControllerProvider.overrideWith(
                () => _StubPlayerController(
                  const PlayerQueueState(
                    queue: [_cleanTrack],
                    currentIndex: 0,
                    relatedShelves: [
                      YtmShelf(
                        title: 'Related Explicit',
                        items: [_explicitTrack],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
          addTearDown(container.dispose);

          await container.read(hideExplicitProvider.notifier).setEnabled(true);
          await tester.pumpWidget(
            _wrapApp(
              child: const FullScreenPlayerScreen(),
              container: container,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          final l10n = lookupAppLocalizations(const Locale('en'));
          await tester.tap(find.byTooltip(l10n.playerTabRelated));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          expect(find.text('Explicit Song'), findsNothing);
          expect(find.text(l10n.playerNoRelated), findsOneWidget);

          await container.read(hideExplicitProvider.notifier).setEnabled(false);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          expect(find.text('Explicit Song'), findsOneWidget);
        },
      );
    },
  );

  group('AC2: additional four gaps filter explicit songs', () {
    testWidgets(
      'home loading body filters pinned quick access and recent tracks',
      (tester) async {
        final completer = Completer<List<YtmShelf>>();
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeYtmClient()),
            ytmFeedCacheStoreProvider.overrideWithValue(_FakeFeedCacheStore()),
            ytmHomeShelvesProvider.overrideWith(
              () => _PendingHomeShelvesNotifier(completer),
            ),
            ytmQuickAccessPinsProvider.overrideWith(
              () => _StubQuickAccessPinsNotifier(const [
                _explicitTrack,
                _cleanTrack,
              ]),
            ),
            authControllerProvider.overrideWith(
              () => _StubAuthController(const YtmAuthState()),
            ),
            downloadControllerProvider.overrideWith(
              () => _StubDownloadController(),
            ),
            playerControllerProvider.overrideWith(
              () => _StubPlayerController(
                const PlayerQueueState(
                  recentTracks: [_explicitTrack, _cleanTrack],
                ),
              ),
            ),
          ],
        );
        addTearDown(() {
          if (!completer.isCompleted) completer.complete(const []);
          container.dispose();
        });

        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await tester.pumpWidget(
          _wrapApp(child: const HomeScreen(), container: container),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const ValueKey('home_loading')), findsOneWidget);
        expect(find.text('Clean Song'), findsWidgets);
        expect(find.text('Explicit Song'), findsNothing);
      },
    );

    testWidgets(
      'home error body filters pinned quick access and recent tracks',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeYtmClient()),
            ytmFeedCacheStoreProvider.overrideWithValue(_FakeFeedCacheStore()),
            ytmHomeShelvesProvider.overrideWith(
              () => _ErrorHomeShelvesNotifier(),
            ),
            ytmQuickAccessPinsProvider.overrideWith(
              () => _StubQuickAccessPinsNotifier(const [
                _explicitTrack,
                _cleanTrack,
              ]),
            ),
            authControllerProvider.overrideWith(
              () => _StubAuthController(const YtmAuthState()),
            ),
            downloadControllerProvider.overrideWith(
              () => _StubDownloadController(),
            ),
            playerControllerProvider.overrideWith(
              () => _StubPlayerController(
                const PlayerQueueState(
                  recentTracks: [_explicitTrack, _cleanTrack],
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await tester.pumpWidget(
          _wrapApp(child: const HomeScreen(), container: container),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('home_error')), findsOneWidget);
        expect(find.text('Clean Song'), findsWidgets);
        expect(find.text('Explicit Song'), findsNothing);
      },
    );

    testWidgets(
      'mixed collection card grid hides explicit songs instead of re-showing raw _tracks',
      (tester) async {
        final client = _FakeYtmClient(
          collectionPage: const YtmCollectionPage(
            header: YtmCollectionHeader(title: 'Mixed Collection'),
            items: [_explicitAlbum, _explicitTrack],
            isComplete: true,
          ),
        );
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            ytmInnerTubeClientProvider.overrideWithValue(client),
            authControllerProvider.overrideWith(
              () => _StubAuthController(const YtmAuthState()),
            ),
            downloadControllerProvider.overrideWith(
              () => _StubDownloadController(),
            ),
            playerControllerProvider.overrideWith(
              () => _StubPlayerController(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await tester.pumpWidget(
          _wrapApp(
            child: const YtmCollectionScreen(
              args: YtmCollectionRouteArgs(
                title: 'Mixed Collection',
                browseId: 'MPREb_MIXED',
              ),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('collection_card_grid')), findsOneWidget);
        expect(find.text('Album Marked Explicit'), findsOneWidget);
        expect(find.text('Explicit Song'), findsNothing);
      },
    );

    testWidgets(
      'editable playlist filters suggestions and Add Songs sheet results',
      (tester) async {
        final client = _FakeYtmClient(
          collectionPage: const YtmCollectionPage(
            header: YtmCollectionHeader(title: 'My Playlist', isEditable: true),
            items: [_cleanTrack],
            isComplete: true,
          ),
          suggestions: const [_explicitTrack],
          searchResults: const [_explicitTrack, _cleanTrack],
        );
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            ytmInnerTubeClientProvider.overrideWithValue(client),
            ytmPlaylistApiProvider.overrideWithValue(client),
            authControllerProvider.overrideWith(
              () => _StubAuthController(_signedInAuth),
            ),
            downloadControllerProvider.overrideWith(
              () => _StubDownloadController(),
            ),
            playerControllerProvider.overrideWith(
              () => _StubPlayerController(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await tester.pumpWidget(
          _wrapApp(
            child: const YtmCollectionScreen(
              args: YtmCollectionRouteArgs(
                title: 'My Playlist',
                browseId: 'VLPL_EDITABLE',
              ),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        final l10n = lookupAppLocalizations(const Locale('en'));
        expect(find.byKey(const Key('playlist_suggestions')), findsOneWidget);
        expect(find.text('Explicit Song'), findsNothing);
        expect(find.text(l10n.collectionSuggestionsEmpty), findsOneWidget);

        // Open "Add songs" sheet and search.
        await tester.tap(find.text(l10n.collectionAddSongs));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('add_song_search_field')),
          'test',
        );
        await tester.tap(find.byKey(const Key('add_song_search_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('add_song_result_0')), findsOneWidget);
        expect(find.byKey(const Key('add_song_result_1')), findsNothing);
        expect(find.text('Explicit Song'), findsNothing);
      },
    );
  });

  group('AC3: ExplicitBadge rendering and accessibility semantics', () {
    testWidgets(
      'shows E badge with localized semantic label on track tile, shelf card, library grid, and quick access, even with empty subtitle, and not on clean songs or albums',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final client = _FakeYtmClient(
            libraryPage: const YtmLibraryPage(
              items: [
                _explicitTrack,
                _explicitNoSubtitleTrack,
                _cleanTrack,
                _explicitAlbum,
              ],
            ),
          );
          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              ytmInnerTubeClientProvider.overrideWithValue(client),
              ytmFeedCacheStoreProvider.overrideWithValue(
                _FakeFeedCacheStore(),
              ),
              ytmHomeShelvesProvider.overrideWith(
                () => _StaticHomeShelvesNotifier(const [
                  YtmShelf(
                    title: 'Listen again',
                    items: [_explicitTrack, _cleanTrack, _explicitAlbum],
                  ),
                ]),
              ),
              ytmAccountLibraryProvider.overrideWith(
                () => _StaticAccountLibraryNotifier(const []),
              ),
              ytmQuickAccessPinsProvider.overrideWith(
                () => _StubQuickAccessPinsNotifier(),
              ),
              authControllerProvider.overrideWith(
                () => _StubAuthController(_signedInAuth),
              ),
              downloadControllerProvider.overrideWith(
                () => _StubDownloadController(),
              ),
              playerControllerProvider.overrideWith(
                () => _StubPlayerController(),
              ),
            ],
          );
          addTearDown(container.dispose);

          // 1. Track tile & shelf card with explicit (with & without subtitle), clean, and album.
          await tester.pumpWidget(
            _wrapApp(
              locale: const Locale('ja'),
              container: container,
              child: Scaffold(
                body: ListView(
                  children: const [
                    YtmTrackTile(track: _explicitTrack),
                    YtmTrackTile(track: _explicitNoSubtitleTrack),
                    YtmTrackTile(track: _cleanTrack),
                    YtmTrackTile(track: _explicitAlbum),
                    YtmShelfSection(
                      shelf: YtmShelf(
                        title: 'Cards',
                        items: [
                          _explicitTrack,
                          _explicitNoSubtitleTrack,
                          _cleanTrack,
                          _explicitAlbum,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final jaLabel = lookupAppLocalizations(const Locale('ja'))
              .explicitBadgeLabel;
          // 2 explicit tiles + 2 explicit cards = 4 badges; clean songs & explicit album get 0.
          expect(find.byType(ExplicitBadge), findsNWidgets(4));
          for (var i = 0; i < 4; i++) {
            final sem = tester.widget<Semantics>(
              find.descendant(
                of: find.byType(ExplicitBadge).at(i),
                matching: find.byType(Semantics),
              ),
            );
            expect(sem.properties.label, jaLabel);
            expect(sem.excludeSemantics, isTrue);
          }
          final tileSemantics = tester.getSemantics(
            find.byWidgetPredicate(
              (w) => w is YtmTrackTile && w.track == _explicitTrack,
            ),
          );
          expect(tileSemantics.label, contains(jaLabel));
          expect(tileSemantics.label.split('\n'), isNot(contains('E')));

          // 2. Home quick access tile (_SpeedDialTile) in English.
          await tester.pumpWidget(
            _wrapApp(
              locale: const Locale('en'),
              container: container,
              child: const HomeScreen(),
            ),
          );
          await tester.pumpAndSettle();

          final enLabel = lookupAppLocalizations(const Locale('en'))
              .explicitBadgeLabel;
          expect(find.byType(ExplicitBadge), findsOneWidget);
          final quickSem = tester.widget<Semantics>(
            find.descendant(
              of: find.byType(ExplicitBadge),
              matching: find.byType(Semantics),
            ),
          );
          expect(quickSem.properties.label, enLabel);
          expect(quickSem.excludeSemantics, isTrue);

          // 3. Library grid view (explicit with & without subtitle vs clean & album).
          await tester.pumpWidget(
            _wrapApp(
              locale: const Locale('en'),
              container: container,
              child: const LibraryScreen(),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('library_grid_view')), findsOneWidget);
          expect(find.byType(ExplicitBadge), findsNWidgets(2));
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
  });

  group(
    'AC5: downloads and existing playback queue rows stay visible with E badge',
    () {
      testWidgets(
        'downloaded collection view keeps explicit song and shows E badge',
        (tester) async {
          final downloadedRecord = DownloadedTrackRecord(
            track: _explicitTrack,
            mimeType: 'audio/mp4',
            audioSizeBytes: 1024,
            downloadedAt: DateTime.utc(2026, 12, 30),
          );
          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              ytmInnerTubeClientProvider.overrideWithValue(_FakeYtmClient()),
              authControllerProvider.overrideWith(
                () => _StubAuthController(const YtmAuthState()),
              ),
              downloadControllerProvider.overrideWith(
                () => _StubDownloadController(
                  DownloadsState(
                    items: {'explicit_001': downloadedRecord},
                    isLoaded: true,
                  ),
                ),
              ),
              playerControllerProvider.overrideWith(
                () => _StubPlayerController(),
              ),
            ],
          );
          addTearDown(container.dispose);

          await container.read(hideExplicitProvider.notifier).setEnabled(true);
          await tester.pumpWidget(
            _wrapApp(
              container: container,
              child: const YtmCollectionScreen(
                args: YtmCollectionRouteArgs(
                  title: 'Downloaded songs',
                  browseId: '',
                  downloadedTrackIds: ['explicit_001'],
                  downloadedGroupKind:
                      DownloadedCollectionGroupKind.downloadedSongs,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Explicit Song'), findsOneWidget);
          expect(find.byType(ExplicitBadge), findsOneWidget);
        },
      );

      testWidgets(
        'player queue keeps existing explicit song row and shows E badge',
        (tester) async {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              authControllerProvider.overrideWith(
                () => _StubAuthController(const YtmAuthState()),
              ),
              downloadControllerProvider.overrideWith(
                () => _StubDownloadController(),
              ),
              playerControllerProvider.overrideWith(
                () => _StubPlayerController(
                  const PlayerQueueState(
                    queue: [_cleanTrack, _explicitTrack],
                    currentIndex: 0,
                  ),
                ),
              ),
            ],
          );
          addTearDown(container.dispose);

          await container.read(hideExplicitProvider.notifier).setEnabled(true);
          await tester.pumpWidget(
            _wrapApp(
              child: const FullScreenPlayerScreen(),
              container: container,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          final l10n = lookupAppLocalizations(const Locale('en'));
          await tester.tap(find.byTooltip(l10n.playerTabUpNext));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          expect(find.text('Explicit Song'), findsOneWidget);
          expect(find.byType(ExplicitBadge), findsOneWidget);
        },
      );
    },
  );

  group('AC6: layout holds at 360pt, RTL (ar), 1.3x scale, and 915x412 landscape', () {
    testWidgets(
      'explicit tiles, cards, and home quick access do not overflow across narrow/RTL/1.3x/landscape',
      (tester) async {
        const longExplicit = YtmTrack(
          videoId: 'long_exp',
          title: 'Very Long Explicit Song Title That Should Ellipsize Cleanly',
          artist: 'Very Long Artist Name • Very Long Album Title',
          durationSeconds: 245,
          isExplicit: true,
        );
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeYtmClient()),
            ytmFeedCacheStoreProvider.overrideWithValue(_FakeFeedCacheStore()),
            ytmHomeShelvesProvider.overrideWith(
              () => _StaticHomeShelvesNotifier(const [
                YtmShelf(
                  title: 'Listen again',
                  items: [longExplicit, _explicitNoSubtitleTrack, _cleanTrack],
                ),
                YtmShelf(
                  title: 'Recommended',
                  items: [longExplicit, _explicitNoSubtitleTrack],
                ),
              ]),
            ),
            ytmQuickAccessPinsProvider.overrideWith(
              () => _StubQuickAccessPinsNotifier(),
            ),
            authControllerProvider.overrideWith(
              () => _StubAuthController(const YtmAuthState()),
            ),
            downloadControllerProvider.overrideWith(
              () => _StubDownloadController(),
            ),
            playerControllerProvider.overrideWith(
              () => _StubPlayerController(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final configs = <({Size size, Locale locale, double scale})>[
          (size: const Size(360, 800), locale: const Locale('ja'), scale: 1.3),
          (size: const Size(360, 800), locale: const Locale('ar'), scale: 1.3),
          (size: const Size(915, 412), locale: const Locale('en'), scale: 1.3),
        ];

        for (final cfg in configs) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = cfg.size;

          await tester.pumpWidget(
            _wrapApp(
              locale: cfg.locale,
              textScale: cfg.scale,
              container: container,
              child: const HomeScreen(),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason:
                'Overflow on HomeScreen (${cfg.size}, ${cfg.locale}, ${cfg.scale})',
          );
          expect(find.byType(ExplicitBadge), findsWidgets);

          await tester.pumpWidget(
            _wrapApp(
              locale: cfg.locale,
              textScale: cfg.scale,
              container: container,
              child: Scaffold(
                body: ListView(
                  children: const [
                    YtmTrackTile(track: longExplicit),
                    YtmTrackTile(track: _explicitNoSubtitleTrack),
                    YtmShelfSection(
                      shelf: YtmShelf(
                        title: 'Cards',
                        items: [longExplicit, _explicitNoSubtitleTrack],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason:
                'Overflow on tiles/cards (${cfg.size}, ${cfg.locale}, ${cfg.scale})',
          );
        }

        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });
}
