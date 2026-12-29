import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_messages.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/startup_splash_overlay.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feed_cache_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

final _accountACreds = YtmAuthCredentials(
  rawCookie: 'SAPISID=sapisid_account_a; SID=sid_a',
  sapisid: 'sapisid_account_a',
  accountHandle: '@account_a',
  savedAt: DateTime.utc(2026, 12, 29),
);

final _accountBCreds = YtmAuthCredentials(
  rawCookie: 'SAPISID=sapisid_account_b; SID=sid_b',
  sapisid: 'sapisid_account_b',
  accountHandle: '@account_b',
  savedAt: DateTime.utc(2026, 12, 29),
);

const _samplePlaylist = YtmTrack(
  videoId: '',
  title: 'Night Drive Mix',
  artist: 'Kotone User',
  browseId: 'VLPL_NIGHT_DRIVE',
  itemType: YtmItemType.playlist,
);

const _sampleAlbum = YtmTrack(
  videoId: '',
  title: 'Midnight Echoes',
  artist: 'Sample Artist',
  browseId: 'MPREb_MIDNIGHT',
  itemType: YtmItemType.album,
);

const _sampleDownloadedSong = YtmTrack(
  videoId: 'DL_SONG_001',
  title: 'Offline Melody',
  artist: 'Local Artist',
  durationSeconds: 185,
);

DioException _connectionError([String rawDetail = 'SECRET_RAW_SOCKET_ERROR']) {
  return DioException(
    requestOptions: RequestOptions(path: '/youtubei/v1/browse'),
    type: DioExceptionType.connectionError,
    error: Exception(rawDetail),
    message: rawDetail,
  );
}

class _FakeAuthController extends AuthController {
  _FakeAuthController(this._initial);

  final YtmAuthState _initial;

  @override
  YtmAuthState build() => _initial;

  void setAuthState(YtmAuthState next) => state = next;
}

class _FakePlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();

  @override
  Future<void> refreshPlaybackHistory() async {}
}

class _FakeDownloadController extends DownloadController {
  _FakeDownloadController([this._initial = const DownloadsState()]);

  final DownloadsState _initial;

  @override
  DownloadsState build() => _initial;
}

class _FakeFeedCacheStore extends YtmFeedCacheStore {
  final Map<String, List<YtmShelf>> shelvesByKey = {};

  @override
  Future<List<YtmShelf>?> loadShelves(
    String scope,
    String feedKey, {
    Duration maxAge = const Duration(days: 7),
  }) async {
    return shelvesByKey['$scope::$feedKey'];
  }

  @override
  Future<void> saveShelves(
    String scope,
    String feedKey,
    List<YtmShelf> shelves,
  ) async {
    shelvesByKey['$scope::$feedKey'] = shelves;
  }
}

class _FakeLibraryYtmClient extends YtmInnerTubeClient {
  final List<({String browseId, String? continuation, CancelToken? token})>
  pageCalls = [];
  int libraryCalls = 0;

  Future<YtmLibraryPage> Function(
    String browseId,
    String? continuation,
    CancelToken? cancelToken,
  )?
  onFetchPage;

  Future<List<YtmShelf>> Function(CancelToken? cancelToken)? onFetchLibrary;

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async {
    pageCalls.add((
      browseId: browseId,
      continuation: continuation,
      token: cancelToken,
    ));
    if (onFetchPage != null) {
      return onFetchPage!(browseId, continuation, cancelToken);
    }
    return const YtmLibraryPage();
  }

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    libraryCalls++;
    if (onFetchLibrary != null) {
      return onFetchLibrary!(cancelToken);
    }
    return const [];
  }

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async {
    return const [];
  }

  @override
  Future<void> warmUpPlayerVisitorData() async {}
}

Widget _wrapApp({
  required Widget child,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: kAppLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: buildYtmDarkTheme(),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: inner!,
    ),
    home: child,
  );
}

ProviderScope _buildLibraryScope({
  required _FakeLibraryYtmClient client,
  _FakeAuthController? authController,
  _FakeFeedCacheStore? cacheStore,
  DownloadsState downloadsState = const DownloadsState(),
  bool isOnline = true,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) {
  final auth =
      authController ??
      _FakeAuthController(YtmAuthState(credentials: _accountACreds));
  final store = cacheStore ?? _FakeFeedCacheStore();
  return ProviderScope(
    overrides: [
      onlineCheckerProvider.overrideWithValue(() async => isOnline),
      ytmInnerTubeClientProvider.overrideWithValue(client),
      ytmFeedCacheStoreProvider.overrideWithValue(store),
      authControllerProvider.overrideWith(() => auth),
      playerControllerProvider.overrideWith(_FakePlayerController.new),
      downloadControllerProvider.overrideWith(
        () => _FakeDownloadController(downloadsState),
      ),
    ],
    child: _wrapApp(
      locale: locale,
      textScale: textScale,
      child: const LibraryScreen(),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Library load error and retry (A1, A2)', () {
    testWidgets(
      'filter tab failure shows AppErrorState with localized detail, hides empty notice and raw exception, and recovers on retry',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        var albumAttempts = 0;
        client.onFetchPage = (browseId, continuation, token) async {
          if (browseId == 'FEmusic_liked_albums') {
            albumAttempts++;
            if (albumAttempts <= 2) {
              throw _connectionError('SECRET_RAW_SOCKET_ERROR');
            }
            return const YtmLibraryPage(items: [_sampleAlbum]);
          }
          return const YtmLibraryPage(items: [_samplePlaylist]);
        };
        client.onFetchLibrary = (_) async => const [
          YtmShelf(title: 'Library', items: [_samplePlaylist]),
        ];

        await tester.pumpWidget(_buildLibraryScope(client: client));
        await tester.pumpAndSettle();

        // Switch to Albums filter -> first load fails.
        await tester.tap(find.byKey(const Key('library_filter_albums')));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(find.byKey(const ValueKey('library_account_error')), findsOne);
        expect(find.byType(AppErrorState), findsOneWidget);
        expect(find.byKey(const Key('library_retry_btn')), findsOneWidget);
        expect(find.text(l10n.libraryLoadFailed), findsOneWidget);
        expect(find.text(l10n.errorNetwork), findsOneWidget);
        expect(find.textContaining('SECRET_RAW_SOCKET_ERROR'), findsNothing);
        expect(find.textContaining('DioException'), findsNothing);
        expect(
          find.text(l10n.libraryEmptyFiltered(l10n.libraryFilterAlbums)),
          findsNothing,
        );
        expect(find.text(l10n.libraryEmptyAll), findsNothing);

        // First retry still fails -> remains in error state.
        await tester.tap(find.byKey(const Key('library_retry_btn')));
        await tester.pumpAndSettle();
        expect(albumAttempts, 2);
        expect(find.byKey(const ValueKey('library_account_error')), findsOne);

        // Second retry succeeds -> transitions to album list.
        await tester.tap(find.byKey(const Key('library_retry_btn')));
        await tester.pumpAndSettle();
        expect(albumAttempts, 3);
        expect(find.byType(AppErrorState), findsNothing);
        expect(find.text('Midnight Echoes'), findsOneWidget);
      },
    );

    testWidgets(
      'all view offline failure without cache shows AppErrorState even during Riverpod 3.x auto-retry and recovers on retry',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        var shouldFail = true;
        client.onFetchLibrary = (_) async {
          if (shouldFail) throw _connectionError();
          return const [
            YtmShelf(title: 'Library', items: [_samplePlaylist]),
          ];
        };
        client.onFetchPage = (browseId, continuation, token) async {
          if (shouldFail) throw _connectionError();
          return const YtmLibraryPage(items: [_samplePlaylist]);
        };

        await tester.pumpWidget(
          _buildLibraryScope(client: client, isOnline: false),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        final accountAsync = container.read(ytmAccountLibraryProvider);
        // Verify Riverpod 3.x auto-retry state (isLoading && hasError) does not trap UI in a spinner.
        expect(accountAsync.hasError, isTrue);
        expect(accountAsync.isLoading, isTrue);

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(
          find.byKey(const ValueKey('library_account_loading')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('library_account_error')), findsOne);
        expect(find.byKey(const Key('library_retry_btn')), findsOneWidget);
        expect(find.text(l10n.libraryLoadFailed), findsOneWidget);
        expect(find.text(l10n.libraryEmptyAll), findsNothing);

        // Recover online and tap retry.
        shouldFail = false;
        await tester.tap(find.byKey(const Key('library_retry_btn')));
        await tester.pumpAndSettle();

        expect(find.byType(AppErrorState), findsNothing);
        expect(find.text('Night Drive Mix'), findsOneWidget);

        // Drain any pending Riverpod timers cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('Genuine empty state, cached fallback, and downloads (A3, A4)', () {
    testWidgets(
      'genuinely empty responses show empty notice for both all and filtered views',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => const [];
        client.onFetchPage = (_, _, _) async => const YtmLibraryPage(items: []);

        await tester.pumpWidget(_buildLibraryScope(client: client));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(find.byType(AppErrorState), findsNothing);
        expect(find.text(l10n.libraryEmptyAll), findsOneWidget);

        await tester.tap(find.byKey(const Key('library_filter_albums')));
        await tester.pumpAndSettle();

        expect(find.byType(AppErrorState), findsNothing);
        expect(
          find.text(l10n.libraryEmptyFiltered(l10n.libraryFilterAlbums)),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'all view preserves cached items when background remote fetch fails',
      (tester) async {
        final cacheStore = _FakeFeedCacheStore();
        final scope = YtmAuthState(credentials: _accountACreds).feedCacheScope;
        cacheStore.shelvesByKey['$scope::library'] = const [
          YtmShelf(title: 'Cached', items: [_samplePlaylist]),
        ];

        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => throw _connectionError();
        client.onFetchPage = (_, _, _) async => throw _connectionError();

        await tester.pumpWidget(
          _buildLibraryScope(
            client: client,
            cacheStore: cacheStore,
            isOnline: false,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Night Drive Mix'), findsOneWidget);
        expect(find.byType(AppErrorState), findsNothing);
      },
    );

    testWidgets(
      'downloads tab stays functional offline without showing remote error state',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => throw _connectionError();
        client.onFetchPage = (_, _, _) async => throw _connectionError();

        final downloadsState = DownloadsState(
          isLoaded: true,
          items: {
            _sampleDownloadedSong.videoId: DownloadedTrackRecord(
              track: _sampleDownloadedSong,
              mimeType: 'audio/mp4',
              audioSizeBytes: 2048,
              downloadedAt: DateTime.utc(2026, 12, 29),
            ),
          },
          standaloneTrackIds: {_sampleDownloadedSong.videoId},
        );

        await tester.pumpWidget(
          _buildLibraryScope(
            client: client,
            downloadsState: downloadsState,
            isOnline: false,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.byKey(const Key('library_filter_downloads')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(find.byType(AppErrorState), findsNothing);
        expect(find.text(l10n.libraryDownloadedSongs), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'empty downloads tab shows downloads empty notice offline instead of remote error state',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => throw _connectionError();
        client.onFetchPage = (_, _, _) async => throw _connectionError();

        await tester.pumpWidget(
          _buildLibraryScope(client: client, isOnline: false),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.byKey(const Key('library_filter_downloads')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(find.byType(AppErrorState), findsNothing);
        expect(find.text(l10n.libraryDownloadsEmpty), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('Explicit refresh, server sort, account switch, and cancellation', () {
    testWidgets(
      'pull-to-refresh failure keeps visible items and shows error message even when ytmAccountLibraryProvider.refresh succeeds',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        var pageCallCount = 0;
        var libraryCallCount = 0;
        client.onFetchLibrary = (_) async {
          libraryCallCount++;
          return [
            YtmShelf(
              title: 'Library v$libraryCallCount',
              items: const [_samplePlaylist],
            ),
          ];
        };
        client.onFetchPage = (_, _, _) async {
          pageCallCount++;
          if (pageCallCount == 1) {
            return const YtmLibraryPage(items: [_samplePlaylist]);
          }
          // Delay slightly so ytmAccountLibraryProvider.refresh() completes first.
          await Future<void>.delayed(const Duration(milliseconds: 30));
          throw _connectionError();
        };

        await tester.pumpWidget(_buildLibraryScope(client: client));
        await tester.pumpAndSettle();
        expect(find.text('Night Drive Mix'), findsOneWidget);

        final pageCallsBeforeRefresh = client.pageCalls.length;

        // Trigger pull-to-refresh directly via RefreshIndicator.onRefresh.
        final refreshIndicator = tester.widget<RefreshIndicator>(
          find.byType(RefreshIndicator),
        );
        final refreshFuture = refreshIndicator.onRefresh();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await refreshFuture;
        await tester.pump();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        // Existing items remain visible; no full-screen AppErrorState.
        expect(find.text('Night Drive Mix'), findsOneWidget);
        expect(find.byType(AppErrorState), findsNothing);
        // Listener did not issue a duplicate fetch that would cancel notifyOnFailure.
        expect(client.pageCalls.length, pageCallsBeforeRefresh + 1);
        // Transient error message is displayed.
        expect(find.byType(AppGlassMessageSurface), findsOneWidget);
        expect(find.text(l10n.errorNetwork), findsOneWidget);
      },
    );

    testWidgets(
      'server sort failure keeps existing items and shows transient error message',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        const sortOptions = [
          YtmLibrarySortOption(label: 'Recent activity', isSelected: true),
          YtmLibrarySortOption(
            label: 'Recently added',
            continuationToken: 'SORT_CONT_FAIL',
          ),
        ];
        client.onFetchLibrary = (_) async => const [
          YtmShelf(title: 'Library', items: [_samplePlaylist]),
        ];
        client.onFetchPage = (browseId, continuation, token) async {
          if (continuation == 'SORT_CONT_FAIL') {
            throw _connectionError();
          }
          return const YtmLibraryPage(
            items: [_samplePlaylist],
            sortOptions: sortOptions,
          );
        };

        await tester.pumpWidget(_buildLibraryScope(client: client));
        await tester.pumpAndSettle();
        expect(find.text('Night Drive Mix'), findsOneWidget);

        await tester.tap(find.byKey(const Key('library_sort_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('library_sort_option_1')));
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(find.text('Night Drive Mix'), findsOneWidget);
        expect(find.byType(AppErrorState), findsNothing);
        expect(find.byType(AppGlassMessageSurface), findsOneWidget);
        expect(find.text(l10n.errorNetwork), findsOneWidget);
      },
    );

    testWidgets(
      'account switch clears previous account items so new account failure shows AppErrorState',
      (tester) async {
        final auth = _FakeAuthController(
          YtmAuthState(credentials: _accountACreds),
        );
        final client = _FakeLibraryYtmClient();
        var failForNewAccount = false;
        client.onFetchLibrary = (_) async {
          if (failForNewAccount) throw _connectionError();
          return const [
            YtmShelf(title: 'Account A', items: [_samplePlaylist]),
          ];
        };
        client.onFetchPage = (_, _, _) async {
          if (failForNewAccount) throw _connectionError();
          return const YtmLibraryPage(items: [_samplePlaylist]);
        };

        await tester.pumpWidget(
          _buildLibraryScope(client: client, authController: auth),
        );
        await tester.pumpAndSettle();
        expect(find.text('Night Drive Mix'), findsOneWidget);

        // Switch to Account B whose remote fetch fails.
        failForNewAccount = true;
        auth.setAuthState(YtmAuthState(credentials: _accountBCreds));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('Night Drive Mix'), findsNothing);
        expect(find.byKey(const ValueKey('library_account_error')), findsOne);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'switching to downloads tab cancels in-flight request and settles initial remote status',
      (tester) async {
        final pendingPage = Completer<YtmLibraryPage>();
        CancelToken? capturedToken;
        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => const [];
        client.onFetchPage = (_, _, token) {
          capturedToken = token;
          return pendingPage.future;
        };

        await tester.pumpWidget(_buildLibraryScope(client: client));
        await tester.pump();
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(
          container.read(libraryInitialRemoteStatusProvider).loading,
          true,
        );
        expect(capturedToken?.isCancelled, isFalse);

        // Switch to Downloads while initial remote fetch is still pending.
        await tester.tap(find.byKey(const Key('library_filter_downloads')));
        await tester.pump();

        expect(capturedToken?.isCancelled, isTrue);
        final status = container.read(libraryInitialRemoteStatusProvider);
        expect(status.loading, isFalse);
        expect(status.settled, isTrue);

        // Late failure on the cancelled request must not leak error state.
        pendingPage.completeError(_connectionError());
        await tester.pump();
        expect(find.byType(AppErrorState), findsNothing);
      },
    );

    testWidgets(
      'sign-out clears stale remote items and error state and shows sign-in notice',
      (tester) async {
        final auth = _FakeAuthController(
          YtmAuthState(credentials: _accountACreds),
        );
        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => const [
          YtmShelf(title: 'Account A', items: [_samplePlaylist]),
        ];
        client.onFetchPage = (_, _, _) async =>
            const YtmLibraryPage(items: [_samplePlaylist]);

        await tester.pumpWidget(
          _buildLibraryScope(client: client, authController: auth),
        );
        await tester.pumpAndSettle();
        expect(find.text('Night Drive Mix'), findsOneWidget);

        auth.setAuthState(const YtmAuthState());
        await tester.pumpAndSettle();

        final l10n = AppLocalizations.of(
          tester.element(find.byType(LibraryScreen)),
        );
        expect(find.text('Night Drive Mix'), findsNothing);
        expect(find.byType(AppErrorState), findsNothing);
        expect(find.text(l10n.librarySignInNotice), findsOneWidget);
      },
    );

    testWidgets(
      'failed remote fetch on library tab settles initial remote status so startup splash is not blocked',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => throw _connectionError();
        client.onFetchPage = (_, _, _) async => throw _connectionError();

        await tester.pumpWidget(
          _buildLibraryScope(client: client, isOnline: false),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        final status = container.read(libraryInitialRemoteStatusProvider);
        expect(status.settled, isTrue);
        expect(status.loading, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'pull-to-refresh failure on empty screen shows AppErrorState without duplicate transient error toast',
      (tester) async {
        final client = _FakeLibraryYtmClient();
        client.onFetchLibrary = (_) async => const [];
        client.onFetchPage = (_, _, _) async => throw _connectionError();

        await tester.pumpWidget(_buildLibraryScope(client: client));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('library_account_error')), findsOne);

        final refreshIndicator = tester.widget<RefreshIndicator>(
          find.byType(RefreshIndicator),
        );
        await refreshIndicator.onRefresh();
        await tester.pump();

        expect(find.byKey(const ValueKey('library_account_error')), findsOne);
        expect(find.byType(AppGlassMessageSurface), findsNothing);
      },
    );
  });

  group(
    'Responsive layout, RTL, text scale, landscape, and tap targets (A5)',
    () {
      for (final spec in <(String, Size, Locale, double)>[
        ('360pt narrow ja', const Size(360, 640), const Locale('ja'), 1.0),
        (
          '360pt textScale 1.3 en',
          const Size(360, 640),
          const Locale('en'),
          1.3,
        ),
        ('RTL ar 360pt 1.3x', const Size(360, 640), const Locale('ar'), 1.3),
        (
          'landscape 915x412 ja 1.3x',
          const Size(915, 412),
          const Locale('ja'),
          1.3,
        ),
      ]) {
        final (label, size, locale, textScale) = spec;
        testWidgets('error state layout holds without overflow ($label)', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final client = _FakeLibraryYtmClient();
          client.onFetchLibrary = (_) async => const [];
          client.onFetchPage = (_, _, _) async => throw _connectionError();

          await tester.pumpWidget(
            _buildLibraryScope(
              client: client,
              locale: locale,
              textScale: textScale,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('library_account_error')), findsOne);
          final retryFinder = find.byKey(const Key('library_retry_btn'));
          expect(retryFinder, findsOneWidget);
          final retrySize = tester.getSize(retryFinder);
          expect(retrySize.width, greaterThanOrEqualTo(kMinTapTarget));
          expect(retrySize.height, greaterThanOrEqualTo(kMinTapTarget));
        });
      }
    },
  );
}
