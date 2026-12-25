import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_messages.dart';
import 'package:ytm_lyrics_ios/app/app_shell.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/player_overlay_host.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/library_collection_menu.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_playlist_actions.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_navigation.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _sampleTrack = YtmTrack(
  videoId: 'vid_1',
  title: 'Sample Song',
  artist: 'Sample Artist',
  durationSeconds: 180,
);

final _signedInCreds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 25),
);

class _FakeAuthController extends AuthController {
  @override
  YtmAuthState build() => YtmAuthState(credentials: _signedInCreds);
}

class _FakePlayerController extends PlayerController {
  _FakePlayerController({required this.hasTrack});
  final bool hasTrack;

  @override
  PlayerQueueState build() => hasTrack
      ? const PlayerQueueState(queue: [_sampleTrack], currentIndex: 0)
      : const PlayerQueueState();
}

class _FakeDownloadController extends DownloadController {
  @override
  DownloadsState build() => const DownloadsState();
}

class _FakeAccountLibraryNotifier extends YtmAccountLibraryNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];

  @override
  Future<void> refresh() async {}
}

class _FakeHomeShelvesNotifier extends YtmHomeShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _FakeExploreShelvesNotifier extends YtmExploreShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _FakeYtmClient extends YtmInnerTubeClient {
  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async => const YtmLibraryPage();

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield const YtmCollectionPage(
      header: YtmCollectionHeader(
        title: 'My Playlist',
        isEditable: true,
        privacy: 'PRIVATE',
      ),
      items: [_sampleTrack],
      isComplete: true,
    );
  }

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    throw StateError('Simulated watchNext failure');
  }
}

class _FakePlaylistApi implements YtmPlaylistApi {
  bool failDelete = false;
  bool failAdd = false;

  @override
  Future<void> deletePlaylist(
    String playlistId, {
    CancelToken? cancelToken,
  }) async {
    if (failDelete) throw StateError('Delete failed');
  }

  @override
  Future<String?> addToPlaylist(
    String playlistId,
    String videoId, {
    bool allowDuplicate = false,
    CancelToken? cancelToken,
  }) async {
    if (failAdd) throw StateError('Add failed');
    return 'SET_1';
  }

  @override
  Future<String> createPlaylist({
    required String title,
    String description = '',
    YtmPlaylistPrivacy privacy = YtmPlaylistPrivacy.private,
    List<String> videoIds = const [],
    CancelToken? cancelToken,
  }) async => 'PL_NEW';

  @override
  Future<void> editPlaylistDetails(
    String playlistId, {
    String? title,
    String? description,
    YtmPlaylistPrivacy? privacy,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<List<YtmPlaylistOption>> fetchAddToPlaylistOptions(
    String videoId, {
    CancelToken? cancelToken,
  }) async => const [YtmPlaylistOption(playlistId: 'PL_1', title: 'Target PL')];

  @override
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  }) async => const YtmPlaylistSuggestions(tracks: []);

  @override
  Future<void> movePlaylistItem(
    String playlistId, {
    required String setVideoId,
    String? beforeSetVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> removeFromPlaylist(
    String playlistId, {
    required String videoId,
    required String setVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async {}
}

/// Returns the rendered visual box of the active floating [SnackBar].
Rect _snackBarCardRect(WidgetTester tester) {
  final snackBarFinder = find.byType(SnackBar);
  expect(snackBarFinder, findsOneWidget);
  final materialFinder = find.descendant(
    of: snackBarFinder,
    matching: find.byType(Material),
  );
  expect(materialFinder, findsWidgets);
  return tester.getRect(materialFinder.first);
}

/// Asserts that the rendered [SnackBar] floats strictly above the tab bar
/// and, when present, strictly above the mini-player.
void _expectSnackBarClearOfBottomChrome(
  WidgetTester tester, {
  required bool expectMiniPlayer,
}) {
  final cardRect = _snackBarCardRect(tester);
  final navFinder = find.byKey(const Key('floating_glass_nav_bar'));
  expect(navFinder, findsOneWidget);
  final navRect = tester.getRect(navFinder);
  expect(
    cardRect.bottom,
    lessThanOrEqualTo(navRect.top),
    reason:
        'SnackBar bottom (${cardRect.bottom}) overlaps tab bar top (${navRect.top})',
  );

  final miniFinder = find.byKey(const ValueKey('overlay_mini_player'));
  if (expectMiniPlayer) {
    expect(miniFinder, findsOneWidget);
    final miniRect = tester.getRect(miniFinder);
    expect(
      cardRect.bottom,
      lessThanOrEqualTo(miniRect.top),
      reason:
          'SnackBar bottom (${cardRect.bottom}) overlaps mini-player top (${miniRect.top})',
    );
  } else {
    expect(miniFinder, findsNothing);
  }
}

Future<({GoRouter router, _FakePlaylistApi api, ProviderContainer container})>
_pumpShellHost(
  WidgetTester tester, {
  required bool hasTrack,
  String initialLocation = '/library',
  Widget? browseOverride,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
  tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);

  final api = _FakePlaylistApi();
  final client = _FakeYtmClient();
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      ShellRoute(
        builder: (context, state, child) => PlayerOverlayHost(
          location: state.uri.path,
          routeExtra: state.extra,
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/home',
            pageBuilder: (_, _) => const NoTransitionPage<void>(
              child: AppShell(targetTabIndex: 0),
            ),
          ),
          GoRoute(
            path: '/search',
            pageBuilder: (_, _) => const NoTransitionPage<void>(
              child: AppShell(targetTabIndex: 1),
            ),
          ),
          GoRoute(
            path: '/library',
            pageBuilder: (_, _) => const NoTransitionPage<void>(
              child: AppShell(targetTabIndex: 2),
            ),
          ),
          GoRoute(
            path: '/browse',
            pageBuilder: (_, state) => NoTransitionPage<void>(
              child:
                  browseOverride ??
                  YtmCollectionScreen(
                    args: state.extra is YtmCollectionRouteArgs
                        ? state.extra! as YtmCollectionRouteArgs
                        : const YtmCollectionRouteArgs(
                            title: 'My Playlist',
                            browseId: 'VLPL_1',
                            isPlaylist: true,
                          ),
                  ),
            ),
          ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);

  final container = ProviderContainer(
    overrides: [
      onlineCheckerProvider.overrideWithValue(() async => true),
      authControllerProvider.overrideWith(_FakeAuthController.new),
      playerControllerProvider.overrideWith(
        () => _FakePlayerController(hasTrack: hasTrack),
      ),
      downloadControllerProvider.overrideWith(_FakeDownloadController.new),
      ytmInnerTubeClientProvider.overrideWithValue(client),
      ytmPlaylistApiProvider.overrideWithValue(api),
      ytmAccountLibraryProvider.overrideWith(_FakeAccountLibraryNotifier.new),
      ytmHomeShelvesProvider.overrideWith(_FakeHomeShelvesNotifier.new),
      ytmExploreShelvesProvider.overrideWith(_FakeExploreShelvesNotifier.new),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildYtmDarkTheme(),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();

  return (router: router, api: api, container: container);
}

void main() {
  group('Playlist & sub-route message layering (#192)', () {
    testWidgets(
      'A1: deleting playlist from Library with track loaded clears mini-player and tab bar (expanded & collapsed nav)',
      (tester) async {
        final env = await _pumpShellHost(tester, hasTrack: true);

        // Capture a BuildContext + WidgetRef inside LibraryScreen.
        final libElement = tester.element(
          find.byKey(const Key('library_new_playlist_btn')),
        );
        final libRef = tester
            .state<ConsumerState>(
              find
                  .ancestor(
                    of: find.byKey(const Key('library_new_playlist_btn')),
                    matching: find.byWidgetPredicate(
                      (w) => w is ConsumerStatefulWidget,
                    ),
                  )
                  .first,
            )
            .ref;

        // 1) Expanded nav bar + mini-player: success message.
        final deleteFuture = deleteYtmPlaylist(
          libElement,
          libRef,
          playlistId: 'PL_1',
          title: 'My Playlist',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('playlist_delete_confirm')));
        await tester.pumpAndSettle();
        expect(await deleteFuture, isTrue);

        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);

        // A4: swipe-to-dismiss on the visible SnackBar card still works.
        final snackBarCard = find
            .descendant(
              of: find.byType(SnackBar),
              matching: find.byType(Material),
            )
            .first;
        await tester.drag(snackBarCard, const Offset(300, 0));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);

        // 2) Collapsed nav bar + mini-player: failure message.
        env.api.failDelete = true;
        env.container
            .read(appNavBarCollapsedProvider.notifier)
            .setCollapsed(true);
        await tester.pumpAndSettle();

        final failFuture = deleteYtmPlaylist(
          libElement,
          libRef,
          playlistId: 'PL_1',
          title: 'My Playlist',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('playlist_delete_confirm')));
        await tester.pumpAndSettle();
        expect(await failFuture, isFalse);

        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);
      },
    );

    testWidgets(
      'A1: deleting playlist from Collection screen (pops to Library) with track loaded clears mini-player and tab bar',
      (tester) async {
        final env = await _pumpShellHost(tester, hasTrack: true);

        // Push /browse from /library, mimicking opening an own playlist.
        unawaited(
          env.router.push(
            '/browse',
            extra: const YtmCollectionRouteArgs(
              title: 'My Playlist',
              browseId: 'VLPL_1',
              isPlaylist: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open header menu -> Delete playlist -> Confirm.
        await tester.tap(find.byKey(const Key('collection_playlist_menu')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('collection_menu_deletePlaylist')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('playlist_delete_confirm')));
        await tester.pumpAndSettle();

        // Route popped back to /library where expanded tab bar + mini-player show.
        expect(find.byType(YtmCollectionScreen), findsNothing);
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);
      },
    );

    testWidgets(
      'A1: failed delete on Collection screen clears sub-route tab bar and mini-player',
      (tester) async {
        final env = await _pumpShellHost(tester, hasTrack: true);
        env.api.failDelete = true;

        unawaited(
          env.router.push(
            '/browse',
            extra: const YtmCollectionRouteArgs(
              title: 'My Playlist',
              browseId: 'VLPL_1',
              isPlaylist: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('collection_playlist_menu')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('collection_menu_deletePlaylist')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('playlist_delete_confirm')));
        await tester.pumpAndSettle();

        // Stays on /browse and failure message clears sub-route bottom chrome.
        expect(find.byType(YtmCollectionScreen), findsOneWidget);
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);
      },
    );

    testWidgets(
      'A2: add-to-playlist and save-to-library messages clear mini-player and tab bar on Library and Collection (collapsed & expanded sub-nav)',
      (tester) async {
        final env = await _pumpShellHost(tester, hasTrack: true);

        // 1) Add to playlist from Library via full showAddToPlaylistSheet flow.
        final libElement = tester.element(
          find.byKey(const Key('library_new_playlist_btn')),
        );
        final libRef = tester
            .state<ConsumerState>(
              find
                  .ancestor(
                    of: find.byKey(const Key('library_new_playlist_btn')),
                    matching: find.byWidgetPredicate(
                      (w) => w is ConsumerStatefulWidget,
                    ),
                  )
                  .first,
            )
            .ref;
        final sheetFuture = showAddToPlaylistSheet(
          libElement,
          libRef,
          _sampleTrack,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('playlist_sheet_option_0')));
        await tester.pumpAndSettle();
        await sheetFuture;
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);

        // 2) Navigate to /browse and test add-to-playlist with collapsed sub-nav.
        unawaited(
          env.router.push(
            '/browse',
            extra: const YtmCollectionRouteArgs(
              title: 'My Playlist',
              browseId: 'VLPL_1',
              isPlaylist: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final browseElement = tester.element(
          find.byKey(const Key('collection_playlist_menu')),
        );
        final subOutcome = await addTrackToYtmPlaylist(
          browseElement,
          container: env.container,
          api: env.api,
          playlistId: 'PL_1',
          playlistTitle: 'Target PL',
          track: _sampleTrack,
          knownVideoIds: const {},
        );
        expect(subOutcome, YtmPlaylistAddOutcome.added);
        await tester.pumpAndSettle();
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);

        // 3) Expand the sub-route tab bar so mini-player moves above it,
        //    then verify add-to-playlist still clears the raised mini-player.
        await tester.tap(find.byKey(const ValueKey('nav_bar_collapsed_view')));
        await tester.pumpAndSettle();

        final expandedOutcome = await addTrackToYtmPlaylist(
          browseElement,
          container: env.container,
          api: env.api,
          playlistId: 'PL_1',
          playlistTitle: 'Target PL',
          track: _sampleTrack,
          knownVideoIds: const {},
        );
        expect(expandedOutcome, YtmPlaylistAddOutcome.added);
        await tester.pumpAndSettle();
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);
      },
    );

    testWidgets(
      'A3: with no track loaded, playlist delete/add/save messages clear tab bar on Library and Collection',
      (tester) async {
        final env = await _pumpShellHost(tester, hasTrack: false);

        // 1) Library (no track): add-to-playlist clears main tab bar.
        final libElement = tester.element(
          find.byKey(const Key('library_new_playlist_btn')),
        );
        final outcome = await addTrackToYtmPlaylist(
          libElement,
          container: env.container,
          api: env.api,
          playlistId: 'PL_1',
          playlistTitle: 'Target PL',
          track: _sampleTrack,
          knownVideoIds: const {},
        );
        expect(outcome, YtmPlaylistAddOutcome.added);
        await tester.pumpAndSettle();
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: false);

        // 2) Collection /browse (no track): save-to-library and add-to-playlist
        //    must clear overlay_subroute_nav!
        unawaited(
          env.router.push(
            '/browse',
            extra: const YtmCollectionRouteArgs(
              title: 'Other Playlist',
              browseId: 'VLPL_OTHER',
              isPlaylist: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final browseElement = tester.element(
          find.byKey(const Key('collection_playlist_menu')),
        );
        final subAdd = await addTrackToYtmPlaylist(
          browseElement,
          container: env.container,
          api: env.api,
          playlistId: 'PL_1',
          playlistTitle: 'Target PL',
          track: _sampleTrack,
          knownVideoIds: const {},
        );
        expect(subAdd, YtmPlaylistAddOutcome.added);
        await tester.pumpAndSettle();
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: false);

        // Also check setYtmCollectionInLibrary notification via AppMessagePresenter.of.
        final presenter = AppMessagePresenter.of(browseElement);
        final saved = await setYtmCollectionInLibrary(
          env.container,
          (text) {
            if (text != null) presenter.show(text);
          },
          const LibraryCollectionTarget(
            kind: LibraryCollectionKind.playlist,
            title: 'Other Playlist',
            browseId: 'VLPL_OTHER',
          ),
          saved: true,
          l10n: browseElement.l10n,
        );
        expect(saved, isTrue);
        await tester.pumpAndSettle();
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: false);
      },
    );

    testWidgets(
      'A4: track mix & artist navigation messages on main tab also clear mini-player and tab bar',
      (tester) async {
        final env = await _pumpShellHost(tester, hasTrack: true);
        final libElement = tester.element(
          find.byKey(const Key('library_new_playlist_btn')),
        );
        final libRef = tester
            .state<ConsumerState>(
              find
                  .ancestor(
                    of: find.byKey(const Key('library_new_playlist_btn')),
                    matching: find.byWidgetPredicate(
                      (w) => w is ConsumerStatefulWidget,
                    ),
                  )
                  .first,
            )
            .ref;

        await startYtmTrackMix(
          env.container,
          ScaffoldMessenger.maybeOf(libElement),
          _sampleTrack,
          failureMessage: 'Mix failed',
          presenter: AppMessagePresenter.of(libElement),
        );
        await tester.pumpAndSettle();
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);

        await goToTrackArtist(libElement, libRef, _sampleTrack);
        await tester.pumpAndSettle();
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);
      },
    );

    testWidgets(
      'A2 & A4: editYtmPlaylistDetails & createYtmPlaylist clear bottom chrome, while isolated sheet keeps default margin',
      (tester) async {
        await _pumpShellHost(tester, hasTrack: true);
        final libElement = tester.element(
          find.byKey(const Key('library_new_playlist_btn')),
        );
        final libRef = tester
            .state<ConsumerState>(
              find
                  .ancestor(
                    of: find.byKey(const Key('library_new_playlist_btn')),
                    matching: find.byWidgetPredicate(
                      (w) => w is ConsumerStatefulWidget,
                    ),
                  )
                  .first,
            )
            .ref;

        // 1) editYtmPlaylistDetails on main tab clears mini-player and tab bar.
        final editFuture = editYtmPlaylistDetails(
          libElement,
          libRef,
          playlistId: 'PL_1',
          header: const YtmCollectionHeader(
            title: 'Old Title',
            description: '',
            privacy: 'PRIVATE',
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('playlist_title_field')),
          'New Title',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('playlist_draft_confirm')));
        await tester.pumpAndSettle();
        expect(await editFuture, isTrue);
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);

        // 2) createYtmPlaylist on main tab clears mini-player and tab bar.
        final createFuture = createYtmPlaylist(libElement, libRef);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('playlist_title_field')),
          'Created PL',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('playlist_draft_confirm')));
        await tester.pumpAndSettle();
        expect((await createFuture)?.id, 'PL_NEW');
        _expectSnackBarClearOfBottomChrome(tester, expectMiniPlayer: true);
      },
    );

    testWidgets(
      'A4: addTrackToYtmPlaylist inside an isolated modal ScaffoldMessenger keeps kDefaultAppMessageMargin',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final api = _FakePlaylistApi();
        final container = ProviderContainer(
          overrides: [
            ytmPlaylistApiProvider.overrideWithValue(api),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeYtmClient()),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: buildYtmDarkTheme(),
              home: ScaffoldMessenger(
                child: Scaffold(
                  body: Builder(
                    builder: (sheetCtx) => TextButton(
                      key: const Key('isolated_add_btn'),
                      onPressed: () => unawaited(
                        addTrackToYtmPlaylist(
                          sheetCtx,
                          container: container,
                          api: api,
                          playlistId: 'PL_1',
                          playlistTitle: 'Target PL',
                          track: _sampleTrack,
                          knownVideoIds: const {},
                        ),
                      ),
                      child: const Text('Add'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('isolated_add_btn')));
        await tester.pumpAndSettle();

        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.margin, kDefaultAppMessageMargin);
      },
    );
  });
}
