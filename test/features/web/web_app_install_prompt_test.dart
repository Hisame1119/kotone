import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/app/web_app_install_prompt.dart';
import 'package:ytm_lyrics_ios/core/platform/web_runtime.dart';
import 'package:ytm_lyrics_ios/features/auth/data/auth_credential_store.dart';
import 'package:ytm_lyrics_ios/features/auth/data/web_server_auth_client.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/screens/ytm_webview_login_screen.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/mini_player.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/screens/station_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feed_cache_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_podcast_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_episode_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_artist_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_episode_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_podcast_show_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/library_collection_menu.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_episode_actions.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _TestAuthStore implements AuthCredentialStore {
  _TestAuthStore({this.saved, this.loadThrows = false});

  YtmAuthCredentials? saved;
  final bool loadThrows;
  int clearCalls = 0;

  @override
  Future<void> clear() async {
    clearCalls++;
    saved = null;
  }

  @override
  Future<YtmAuthCredentials?> load() async {
    if (loadThrows) throw const FormatException('corrupt');
    return saved;
  }

  @override
  Future<void> save(YtmAuthCredentials credentials) async {
    saved = credentials;
  }
}

class _TrackingFeedCacheStore extends YtmFeedCacheStore {
  final List<String> clearedScopes = [];

  @override
  Future<void> clearScope(String scope) async {
    clearedScopes.add(scope);
  }
}

class _FakeAudioBackend implements AudioBackend {
  final StreamController<AudioBackendState> _stateController =
      StreamController<AudioBackendState>.broadcast();
  final StreamController<int> _posController =
      StreamController<int>.broadcast();
  final StreamController<int> _bufController =
      StreamController<int>.broadcast();
  int pauseCalls = 0;
  int stopCalls = 0;

  void emitState(AudioBackendState state) {
    if (!_stateController.isClosed) _stateController.add(state);
  }

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;
  @override
  Stream<int> get positionMsStream => _posController.stream;
  @override
  Stream<int> get bufferedPositionMsStream => _bufController.stream;
  @override
  Stream<void> get completedStream => const Stream.empty();
  @override
  Stream<void> get skipToNextRequestedStream => const Stream.empty();
  @override
  Stream<void> get skipToPreviousRequestedStream => const Stream.empty();
  @override
  Stream<void> get pauseRequestedStream => const Stream.empty();
  @override
  Stream<void> get playRequestedStream => const Stream.empty();
  @override
  Stream<int> get seekRequestedStream => const Stream.empty();
  @override
  Stream<bool> get audioDuckingStream => const Stream.empty();
  @override
  bool get isAudioInterruptionActive => false;
  @override
  int get currentPositionMs => 0;
  @override
  int get currentBufferedPositionMs => 0;
  @override
  Future<void> dispose() async {
    await _stateController.close();
    await _posController.close();
    await _bufController.close();
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  Future<void> play() async {}
  @override
  Future<void> seek(int positionMs) async {}
  @override
  Future<void> setAudioSource({
    required String url,
    required YtmTrack track,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
    bool keepExternalPlayback = false,
    bool eagerPlay = false,
  }) async {
    emitState(
      const AudioBackendState(
        status: PlayerPlaybackStatus.playing,
        durationMs: 200000,
      ),
    );
  }

  @override
  Future<void> syncExternalPlayback({
    required YtmTrack track,
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int durationMs,
    required double speed,
    bool isLive = false,
  }) async {}

  @override
  void clearExternalPlayback() {}
  @override
  void cancelPendingInterruptionResume() {}
  @override
  void setRemotePlayHandledExternally(bool value) {}
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _FakeApiClient implements YtmApiClient, YtmPodcastApi {
  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async =>
      const [];

  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.invalid/live.m3u8',
    mimeType: 'application/x-mpegURL',
    bitrate: 128000,
    durationSeconds: 0,
    isLive: true,
    isHls: true,
    expiresAt: DateTime.utc(2030),
  );

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.invalid/audio.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 200,
    expiresAt: DateTime.utc(2030),
  );

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(queue: [], likeCount: 42);

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(
    name: 'Test Artist',
    subscription: YtmArtistSubscription(
      channelId: 'UCtest123',
      subscribed: false,
      subscriberCountText: '12K',
    ),
  );

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => Stream.value(
    const YtmCollectionPage(
      header: YtmCollectionHeader(title: 'Test Playlist', isEditable: true),
      items: [
        YtmTrack(
          videoId: 'vid12345678',
          title: 'Song A',
          artist: 'Artist A',
          durationSeconds: 180,
        ),
      ],
      isComplete: true,
    ),
  );

  @override
  Future<YtmEpisodeDetail> fetchEpisode(
    String episodeBrowseId, {
    CancelToken? cancelToken,
  }) async => const YtmEpisodeDetail(
    episode: YtmEpisode(
      track: YtmTrack(
        videoId: 'ep123456789',
        title: 'Episode 1',
        artist: 'Podcast Show',
        durationSeconds: 600,
        episodeBrowseId: 'MPEDep123456789',
      ),
    ),
  );

  @override
  Future<YtmPodcastShowPage> fetchPodcastShow(
    String showBrowseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmPodcastShowPage(
    header: YtmCollectionHeader(title: 'Podcast Show'),
    list: YtmEpisodeList(
      episodes: [
        YtmEpisode(
          track: YtmTrack(
            videoId: 'ep123456789',
            title: 'Episode 1',
            artist: 'Podcast Show',
            durationSeconds: 600,
            episodeBrowseId: 'MPEDep123456789',
          ),
        ),
      ],
    ),
  );

  @override
  Future<YtmEpisodeList> fetchPodcastEpisodes(
    String token, {
    CancelToken? cancelToken,
  }) async => const YtmEpisodeList();

  @override
  Future<List<YtmTrack>> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

const _sampleTrack = YtmTrack(
  videoId: 'vid12345678',
  title: 'Test Song',
  artist: 'Test Artist',
  album: 'Test Album',
  albumBrowseId: 'MPREb_testalbum',
  durationSeconds: 200,
  likeCount: 42,
);

const _sampleStation = YtmTrack(
  videoId: 'live1234567',
  title: 'Test Station',
  artist: 'Channel',
  liveKind: YtmLiveKind.station,
);

void main() {
  late List<({Uri uri, String? webOnlyWindowName})> launchedUrls;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugIsWebOverride = true;
    launchedUrls = [];
    debugWebDownloadUrlLauncherOverride = (uri, {webOnlyWindowName}) async {
      launchedUrls.add((uri: uri, webOnlyWindowName: webOnlyWindowName));
      return true;
    };
  });

  tearDown(() {
    debugIsWebOverride = null;
    debugWebDownloadUrlLauncherOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  Widget wrap(
    Widget child, {
    ProviderContainer? container,
    Locale locale = const Locale('ja'),
    double textScale = 1.0,
  }) {
    final app = MaterialApp(
      locale: locale,
      localizationsDelegates: kAppLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildYtmDarkTheme(),
      builder: (context, widget) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: widget!,
      ),
      home: child,
    );
    if (container != null) {
      return UncontrolledProviderScope(container: container, child: app);
    }
    return ProviderScope(
      key: UniqueKey(),
      overrides: [
        authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: const []),
        ),
      ],
      child: app,
    );
  }

  group('Web sign-in removal and automatic sign-out', () {
    test('startup clears stored credentials (valid and corrupt), feed cache scope, and web likes', () async {
      // Case 1: valid stored credentials + stored likes
      SharedPreferences.setMockInitialValues({
        'ytm_liked_video_ids_v1': ['vid12345678', 'vid99999999'],
      });
      final existingCreds = YtmAuthCredentials.parseFromCookieHeader(
        'SAPISID=old_sapisid; SID=old_sid',
      )!;
      final expectedScope = YtmAuthState(credentials: existingCreds)
          .feedCacheScope;
      final authStore = _TestAuthStore(saved: existingCreds);
      final feedCache = _TrackingFeedCacheStore();
      final backend = _FakeAudioBackend();
      addTearDown(backend.dispose);

      final container = ProviderContainer(
        overrides: [
          authCredentialStoreProvider.overrideWithValue(authStore),
          ytmFeedCacheStoreProvider.overrideWithValue(feedCache),
          webServerAuthClientProvider.overrideWithValue(
            WebServerAuthClient(dio: Dio(), isWeb: true),
          ),
          audioBackendProvider.overrideWithValue(backend),
          ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
        ],
      );
      addTearDown(container.dispose);

      final authState = await container
          .read(authControllerProvider.notifier)
          .ensureInitialized();
      expect(authState.isSignedIn, isFalse);
      expect(authStore.saved, isNull);
      expect(authStore.clearCalls, 1);
      expect(feedCache.clearedScopes, [expectedScope]);

      // PlayerController removes persisted likes on web load.
      container.read(playerControllerProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(container.read(playerControllerProvider).likedVideoIds, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('ytm_liked_video_ids_v1'), isNull);

      // Case 2: corrupted stored credentials (load throws) still triggers clear()
      final corruptStore = _TestAuthStore(loadThrows: true);
      final container2 = ProviderContainer(
        overrides: [
          authCredentialStoreProvider.overrideWithValue(corruptStore),
          ytmFeedCacheStoreProvider.overrideWithValue(
            _TrackingFeedCacheStore(),
          ),
          webServerAuthClientProvider.overrideWithValue(
            WebServerAuthClient(dio: Dio(), isWeb: true),
          ),
        ],
      );
      addTearDown(container2.dispose);
      final authState2 = await container2
          .read(authControllerProvider.notifier)
          .ensureInitialized();
      expect(authState2.isSignedIn, isFalse);
      expect(corruptStore.clearCalls, 1);
    });

    testWidgets(
      'AccountPage sign-in button opens install dialog and YtmWebViewLoginScreen hides cookie form',
      (tester) async {
        await tester.pumpWidget(wrap(const AccountPage()));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('account_web_sign_in_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('account_paste_cookie_btn')), findsNothing);
        expect(find.byKey(const Key('cookie_sign_in_sheet')), findsNothing);

        await tester.tap(find.byKey(const Key('account_web_sign_in_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('web_install_dialog_download_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('web_install_dialog_close_btn')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsNothing);
        expect(find.byKey(const Key('account_sheet_page')), findsOneWidget);

        // Direct instantiation of YtmWebViewLoginScreen must not render cookie form.
        await tester.pumpWidget(wrap(const YtmWebViewLoginScreen()));
        await tester.pumpAndSettle();
        expect(find.byType(YtmManualCookieLoginBody), findsNothing);
      },
    );

    testWidgets(
      '/auth/login redirects to /home and keeps install dialog open after pumpAndSettle (both in-app and direct launch)',
      (tester) async {
        // In-app navigation to /auth/login
        final container = ProviderContainer(
          overrides: [
            authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
          ],
        );
        addTearDown(container.dispose);
        final router = container.read(appRouterProvider);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              locale: const Locale('ja'),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: buildYtmDarkTheme(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        router.go('/auth/login');
        await tester.pumpAndSettle();

        expect(router.routeInformationProvider.value.uri.path, '/home');
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        expect(find.byType(YtmManualCookieLoginBody), findsNothing);

        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Direct initial launch at /auth/login (browser URL /#/auth/login)
        tester.binding.platformDispatcher.defaultRouteNameTestValue =
            '/auth/login';
        addTearDown(
          tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
        );
        final container2 = ProviderContainer(
          overrides: [
            authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
          ],
        );
        addTearDown(container2.dispose);
        final directRouter = container2.read(appRouterProvider);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container2,
            child: MaterialApp.router(
              locale: const Locale('ja'),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: buildYtmDarkTheme(),
              routerConfig: directRouter,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(directRouter.routeInformationProvider.value.uri.path, '/home');
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        expect(find.byType(YtmManualCookieLoginBody), findsNothing);
      },
    );
  });

  group('Like, playlist, subscribe, and save actions open install dialog', () {
    testWidgets(
      'Like on player, player menu, mini player, and track menu opens dialog without changing state/count or stopping playback',
      (tester) async {
        final backend = _FakeAudioBackend();
        addTearDown(backend.dispose);
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(backend),
            authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.runAsync(() async {
          await container
              .read(playerControllerProvider.notifier)
              .playTrack(_sampleTrack, queue: const [_sampleTrack]);
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });

        // Direct toggleLike guard
        await container
            .read(playerControllerProvider.notifier)
            .toggleLike(_sampleTrack);
        expect(container.read(playerControllerProvider).likedVideoIds, isEmpty);
        expect(
          container.read(playerControllerProvider).currentTrackLikeCount,
          42,
        );

        // FullScreenPlayer main like + playlist + download app buttons + "..." menu
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          wrap(const FullScreenPlayerScreen(), container: container),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Player top bar download app button next to "..."
        expect(
          find.byKey(const Key('player_download_app_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('player_download_app_btn')));
        await tester.pump();
        expect(launchedUrls.length, 1);
        expect(launchedUrls.last.uri, kKotoneDownloadPageUri);
        expect(launchedUrls.last.webOnlyWindowName, '_blank');
        expect(
          container.read(playerControllerProvider).status,
          PlayerPlaybackStatus.playing,
        );
        expect(backend.pauseCalls, 0);

        // Player main like button opens install dialog, keeps playing, no state/count mutation
        await tester.tap(find.byKey(const Key('player_like_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        expect(container.read(playerControllerProvider).likedVideoIds, isEmpty);
        expect(
          container.read(playerControllerProvider).currentTrackLikeCount,
          42,
        );
        await tester.tap(
          find.byKey(const Key('web_install_dialog_download_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsNothing);
        expect(launchedUrls.length, 2);
        expect(
          container.read(playerControllerProvider).status,
          PlayerPlaybackStatus.playing,
        );

        // Player title-row add to playlist button is visible and opens install dialog
        expect(
          find.byKey(const Key('player_add_to_playlist_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('player_add_to_playlist_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Player "..." menu has like, add to playlist, save to library (enabled), and get app
        await tester.tap(find.byKey(const Key('player_more_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('player_menu_like')), findsOneWidget);
        expect(
          find.byKey(const Key('player_menu_add_to_playlist')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('player_menu_library_save')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('player_menu_get_app')), findsOneWidget);

        await tester.tap(find.byKey(const Key('player_menu_like')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Re-open "..." menu and tap Get the app
        await tester.tap(find.byKey(const Key('player_more_btn')));
        await tester.pumpAndSettle();
        final getAppItem = find.byKey(const Key('player_menu_get_app'));
        await tester.ensureVisible(getAppItem);
        await tester.tap(getAppItem);
        await tester.pumpAndSettle();
        expect(launchedUrls.length, 3);
        expect(launchedUrls.last.uri, kKotoneDownloadPageUri);
        expect(backend.pauseCalls, 0);

        // MiniPlayer like button opens install dialog
        await tester.pumpWidget(
          wrap(const Scaffold(body: MiniPlayer()), container: container),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byKey(const Key('mini_player_like_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Track menu like & add to playlist open install dialog
        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: Consumer(
                builder: (context, ref, _) => FilledButton(
                  onPressed: () => showYtmTrackMenu(context, ref, _sampleTrack),
                  child: const Text('open_track_menu'),
                ),
              ),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('open_track_menu'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('track_menu_add_to_playlist')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('track_menu_like')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('open_track_menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('track_menu_add_to_playlist')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        expect(container.read(playerControllerProvider).likedVideoIds, isEmpty);
      },
    );

    testWidgets(
      'Artist subscribe, episode save/playlist, podcast save, collection menu save, and library notice/new playlist behave per web spec',
      (tester) async {
        // Artist subscribe button opens install dialog (not sign-in notice)
        await tester.pumpWidget(
          wrap(
            const YtmArtistScreen(
              args: YtmArtistRouteArgs(
                browseId: 'UCtest123',
                name: 'Test Artist',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('artist_subscribe_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Artist "..." menu subscribe item is enabled and opens install dialog
        await tester.tap(find.byKey(const Key('artist_more_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('登録'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Episode screen: download & share hidden, save & add-to-playlist open install dialog
        const epTrack = YtmTrack(
          videoId: 'ep123456789',
          title: 'Episode 1',
          artist: 'Podcast Show',
          durationSeconds: 600,
          episodeBrowseId: 'MPEDep123456789',
        );
        await tester.pumpWidget(wrap(const YtmEpisodeScreen(track: epTrack)));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('episode_share_btn')), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('episode_download_btn')),
            matching: find.byType(EpisodeIconButton),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const Key('episode_add_to_playlist_btn')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('episode_save_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('episode_add_to_playlist_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Podcast show: share & downloaded filter hidden, save opens install dialog
        await tester.pumpWidget(
          wrap(
            const YtmPodcastShowScreen(
              args: YtmPodcastShowRouteArgs(
                title: 'Podcast Show',
                browseId: 'VLPLshow123',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('podcast_share_btn')), findsNothing);
        expect(
          find.byKey(const Key('podcast_filter_downloaded')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('podcast_save_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Collection menu save to library shown on web and opens install dialog; own edit/delete hidden
        await tester.pumpWidget(
          wrap(
            Scaffold(
              body: Consumer(
                builder: (context, ref, _) => FilledButton(
                  onPressed: () => showLibraryCollectionMenu(
                    context,
                    ref,
                    const LibraryCollectionTarget(
                      kind: LibraryCollectionKind.playlist,
                      title: 'Public Playlist',
                      browseId: 'VLPLpublic1',
                      isOwnPlaylist: false,
                    ),
                  ),
                  child: const Text('open_collection_menu'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('open_collection_menu'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('collection_menu_saveToLibrary')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // Own playlist editing stays hidden on web even if header reports editable
        await tester.pumpWidget(
          wrap(
            const YtmCollectionScreen(
              args: YtmCollectionRouteArgs(
                title: 'Test Playlist',
                browseId: 'VLPLown1',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('collection_reorder_btn')), findsNothing);
        expect(find.byKey(const Key('collection_add_song_btn')), findsNothing);

        // LibraryScreen: new playlist button opens install dialog; signed-out notice has Get app CTA
        await tester.pumpWidget(wrap(const LibraryScreen()));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('library_new_playlist_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('library_web_app_notice')), findsOneWidget);
        expect(
          find.byKey(const Key('library_web_get_app_btn')),
          findsOneWidget,
        );
        expect(find.textContaining('Google アカウントにログイン'), findsNothing);

        await tester.tap(find.byKey(const Key('library_new_playlist_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('library_web_get_app_btn')));
        await tester.pump();
        expect(launchedUrls.last.uri, kKotoneDownloadPageUri);
        expect(launchedUrls.last.webOnlyWindowName, '_blank');
      },
    );

    testWidgets(
      'Station rail like button, double-tap, and more menu like open install dialog without showing heart feedback',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final backend = _FakeAudioBackend();
        addTearDown(backend.dispose);
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(backend),
            authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          wrap(const StationScreen(isPageVisible: true), container: container),
        );
        await tester.pump(const Duration(milliseconds: 50));

        // Seed station current item via openAndPlay
        container
            .read(stationControllerProvider.notifier)
            .openAndPlay(_sampleStation);
        await tester.pump(const Duration(seconds: 1));

        // 1. Right-rail like button (unconditional assertion)
        final likeBtn = find.byKey(const Key('station_rail_like_btn'));
        expect(likeBtn, findsOneWidget);
        await tester.tap(likeBtn);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // 2. Double-tap on stage opens install dialog with NO heart feedback animation
        final tapArea = find.byKey(const Key('station_video_tap_area'));
        expect(tapArea, findsOneWidget);
        await tester.tap(tapArea);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(tapArea);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('station_like_feedback_indicator')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        // 3. Station "..." menu like item (unconditional assertion)
        final moreBtn = find.byKey(const Key('station_more_btn'));
        expect(moreBtn, findsOneWidget);
        await tester.tap(moreBtn);
        await tester.pumpAndSettle();
        final menuLike = find.byKey(const Key('station_menu_like'));
        expect(menuLike, findsOneWidget);
        await tester.tap(menuLike);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('web_install_dialog_close_btn')));
        await tester.pumpAndSettle();

        await tester.pump(const Duration(seconds: 2));
        expect(container.read(playerControllerProvider).likedVideoIds, isEmpty);
      },
    );
  });

  group('Home & Player download buttons, layout, RTL, text scale 1.3, and 44x44 tap targets', () {
    testWidgets(
      'HomeScreen shows compact download button across 360pt, Arabic RTL, textScale 1.3, and 915x412 without overflow',
      (tester) async {
        final scenarios = [
          (size: const Size(360, 800), locale: const Locale('ja'), scale: 1.3),
          (size: const Size(360, 800), locale: const Locale('en'), scale: 1.3),
          (size: const Size(360, 800), locale: const Locale('ar'), scale: 1.3),
          (size: const Size(360, 800), locale: const Locale('de'), scale: 1.3),
          (size: const Size(915, 412), locale: const Locale('ja'), scale: 1.3),
        ];

        for (final s in scenarios) {
          tester.view.physicalSize = s.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            wrap(const HomeScreen(), locale: s.locale, textScale: s.scale),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('home_download_app_btn')),
            findsOneWidget,
          );
          final size = tester.getSize(
            find.byKey(const Key('home_download_app_btn')),
          );
          expect(size.width, greaterThanOrEqualTo(kMinTapTarget));
          expect(size.height, greaterThanOrEqualTo(kMinTapTarget));
        }

        await tester.tap(find.byKey(const Key('home_download_app_btn')));
        await tester.pump();
        expect(launchedUrls.last.uri, kKotoneDownloadPageUri);
        expect(launchedUrls.last.webOnlyWindowName, '_blank');
      },
    );

    testWidgets(
      'Library web notice, player top bar, and install dialog hold at 360pt, Arabic RTL, textScale 1.3, and 915x412 without overflow',
      (tester) async {
        final scenarios = [
          (size: const Size(360, 800), locale: const Locale('ja'), scale: 1.3),
          (size: const Size(360, 800), locale: const Locale('ar'), scale: 1.3),
          (size: const Size(360, 800), locale: const Locale('de'), scale: 1.3),
          (size: const Size(915, 412), locale: const Locale('ar'), scale: 1.3),
        ];

        for (final s in scenarios) {
          tester.view.physicalSize = s.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          // 1. LibraryScreen web notice + Get app button
          await tester.pumpWidget(
            wrap(const LibraryScreen(), locale: s.locale, textScale: s.scale),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final libBtn = find.byKey(const Key('library_web_get_app_btn'));
          expect(libBtn, findsOneWidget);
          expect(
            tester.getSize(libBtn).height,
            greaterThanOrEqualTo(kMinTapTarget),
          );

          // 2. FullScreenPlayerScreen top bar (portrait 360pt & wide 915x412) + install dialog
          final backend = _FakeAudioBackend();
          addTearDown(backend.dispose);
          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(backend),
              authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
              offlineMediaStoreProvider.overrideWithValue(
                InMemoryOfflineMediaStore(),
              ),
              ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
              lyricsRepositoryProvider.overrideWithValue(
                LyricsRepository(providers: const []),
              ),
            ],
          );
          addTearDown(container.dispose);

          await tester.runAsync(
            () => container
                .read(playerControllerProvider.notifier)
                .playTrack(
                  _sampleTrack,
                  queue: const [_sampleTrack],
                  overrideStreamUrl: 'https://example.invalid/audio.m4a',
                ),
          );

          await tester.pumpWidget(
            wrap(
              const FullScreenPlayerScreen(),
              container: container,
              locale: s.locale,
              textScale: s.scale,
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);

          final dlBtn = find.byKey(const Key('player_download_app_btn'));
          final moreBtn = find.byKey(const Key('player_more_btn'));
          expect(dlBtn, findsOneWidget);
          expect(moreBtn, findsOneWidget);
          expect(
            tester.getSize(dlBtn).width,
            greaterThanOrEqualTo(kMinTapTarget),
          );
          expect(
            tester.getSize(dlBtn).height,
            greaterThanOrEqualTo(kMinTapTarget),
          );
          // Adjacent to "..." in both LTR (left of more) and RTL (right of more)
          final gap = s.locale.languageCode == 'ar'
              ? (tester.getTopLeft(dlBtn).dx - tester.getTopRight(moreBtn).dx)
                    .abs()
              : (tester.getTopRight(dlBtn).dx - tester.getTopLeft(moreBtn).dx)
                    .abs();
          expect(gap, lessThanOrEqualTo(1.0));

          // 3. Install dialog opened under the same viewport/RTL/textScale
          await tester.tap(find.byKey(const Key('player_like_btn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('web_install_dialog')), findsOneWidget);
          expect(
            tester
                .getSize(find.byKey(const Key('web_install_dialog_close_btn')))
                .height,
            greaterThanOrEqualTo(kMinTapTarget),
          );
          expect(
            tester
                .getSize(
                  find.byKey(const Key('web_install_dialog_download_btn')),
                )
                .height,
            greaterThanOrEqualTo(kMinTapTarget),
          );
          await tester.tap(
            find.byKey(const Key('web_install_dialog_close_btn')),
          );
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'Download buttons and install dialog meet 44x44 tap target on Android, iOS, and Windows, and wide player shows icon next to more',
      (tester) async {
        for (final platform in [
          TargetPlatform.android,
          TargetPlatform.iOS,
          TargetPlatform.windows,
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          tester.view.physicalSize = const Size(915, 412);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final backend = _FakeAudioBackend();
          addTearDown(backend.dispose);
          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(backend),
              authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
              offlineMediaStoreProvider.overrideWithValue(
                InMemoryOfflineMediaStore(),
              ),
              ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
              lyricsRepositoryProvider.overrideWithValue(
                LyricsRepository(providers: const []),
              ),
            ],
          );
          addTearDown(container.dispose);

          await tester.runAsync(
            () => container
                .read(playerControllerProvider.notifier)
                .playTrack(
                  _sampleTrack,
                  queue: const [_sampleTrack],
                  overrideStreamUrl: 'https://example.invalid/audio.m4a',
                ),
          );

          await tester.pumpWidget(
            wrap(
              const FullScreenPlayerScreen(),
              container: container,
              textScale: 1.3,
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);

          final dlBtn = find.byKey(const Key('player_download_app_btn'));
          final moreBtn = find.byKey(const Key('player_more_btn'));
          expect(dlBtn, findsOneWidget);
          expect(moreBtn, findsOneWidget);
          expect(
            tester.getSize(dlBtn).width,
            greaterThanOrEqualTo(kMinTapTarget),
          );
          expect(
            tester.getSize(dlBtn).height,
            greaterThanOrEqualTo(kMinTapTarget),
          );
          // Positioned right next to "..." button in the top bar
          expect(
            (tester.getTopRight(dlBtn).dx - tester.getTopLeft(moreBtn).dx)
                .abs(),
            lessThanOrEqualTo(1.0),
          );

          // Open install dialog and verify button tap targets
          await tester.tap(find.byKey(const Key('player_like_btn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final closeSize = tester.getSize(
            find.byKey(const Key('web_install_dialog_close_btn')),
          );
          final downloadSize = tester.getSize(
            find.byKey(const Key('web_install_dialog_download_btn')),
          );
          expect(closeSize.width, greaterThanOrEqualTo(kMinTapTarget));
          expect(closeSize.height, greaterThanOrEqualTo(kMinTapTarget));
          expect(downloadSize.width, greaterThanOrEqualTo(kMinTapTarget));
          expect(downloadSize.height, greaterThanOrEqualTo(kMinTapTarget));
          await tester.tap(
            find.byKey(const Key('web_install_dialog_close_btn')),
          );
          await tester.pumpAndSettle();
        }
        debugDefaultTargetPlatformOverride = null;
      },
    );
  });

  group('Non-web regression', () {
    testWidgets(
      'Non-web keeps Google/cookie sign-in, local likes while signed out, and hides web download buttons',
      (tester) async {
        debugIsWebOverride = false;

        await tester.pumpWidget(wrap(const HomeScreen()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('home_download_app_btn')), findsNothing);

        await tester.pumpWidget(wrap(const AccountPage()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('account_web_sign_in_btn')), findsNothing);
        expect(
          find.byKey(const Key('account_paste_cookie_btn')),
          findsOneWidget,
        );
        expect(find.text('Google でログイン'), findsOneWidget);

        // Signed-out local like still works off-web
        final backend = _FakeAudioBackend();
        addTearDown(backend.dispose);
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(backend),
            authCredentialStoreProvider.overrideWithValue(_TestAuthStore()),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeApiClient()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(playerControllerProvider.notifier)
            .toggleLike(_sampleTrack);
        expect(
          container.read(playerControllerProvider).likedVideoIds,
          contains(_sampleTrack.videoId),
        );
      },
    );
  });
}
