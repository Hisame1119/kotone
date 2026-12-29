import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/platform/web_runtime.dart';
import 'package:ytm_lyrics_ios/features/auth/data/auth_credential_store.dart';
import 'package:ytm_lyrics_ios/features/auth/data/web_server_auth_client.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/audio_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/privacy_page.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/widgets/update_check_host.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _InMemoryAuthStore implements AuthCredentialStore {
  YtmAuthCredentials? saved;
  int clearCalls = 0;

  @override
  Future<void> clear() async {
    clearCalls++;
    saved = null;
  }

  @override
  Future<YtmAuthCredentials?> load() async => saved;

  @override
  Future<void> save(YtmAuthCredentials credentials) async {
    saved = credentials;
  }
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }
}

class _FakeLegacyCleaner implements LegacyCredentialCleaner {
  @override
  Future<void> clearLegacyCredential() async {}
}

class _CountingUpdateChecker extends UpdateChecker {
  _CountingUpdateChecker() : super(dio: Dio());

  int fetchCount = 0;

  @override
  Future<LatestVersion?> check({required int currentBuildNumber}) async {
    fetchCount++;
    return null;
  }
}

class _IdleAudioBackend implements AudioBackend {
  @override
  Stream<AudioBackendState> get stateStream => const Stream.empty();
  @override
  Stream<int> get positionMsStream => const Stream.empty();
  @override
  Stream<int> get bufferedPositionMsStream => const Stream.empty();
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
  int get currentPositionMs => 0;
  @override
  int get currentBufferedPositionMs => 0;
  @override
  Future<void> dispose() async {}
  @override
  Future<void> pause() async {}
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
  }) async {}
  @override
  Stream<int> get seekRequestedStream => const Stream.empty();

  @override
  Stream<bool> get audioDuckingStream => const Stream.empty();

  @override
  bool get isAudioInterruptionActive => false;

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
  Future<void> stop() async {}
}

class _FakeCollectionApi implements YtmApiClient {
  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) {
    return Stream.value(
      const YtmCollectionPage(
        header: YtmCollectionHeader(title: 'Web Playlist'),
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
  }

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
  }) async => const YtmWatchNextResult(queue: []);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _wrapApp(
  Widget child, {
  List<dynamic> overrides = const [],
  Locale locale = const Locale('ja'),
}) {
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'Kotone',
          packageName: 'io.github.hisame1119.ytm_lyrics',
          version: '0.2.2',
          buildNumber: '200',
          buildSignature: '',
        ),
      ),
      updateChannelStoreProvider.overrideWith(
        (ref) =>
            UpdateChannelStore(legacyCredentialCleaner: _FakeLegacyCleaner()),
      ),
      ...overrides,
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: kAppLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildYtmDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugIsWebOverride = true;
    debugLyricsProvidersWebOverride = null;
    UpdateCheckHost.resetCheckedForTest();
    UpdateCheckHost.enableCheckForTest(enabled: false);
  });

  tearDown(() {
    debugIsWebOverride = null;
    debugLyricsProvidersWebOverride = null;
    UpdateCheckHost.resetCheckedForTest();
    UpdateCheckHost.enableCheckForTest(enabled: false);
  });

  group(
    'A4/A8: Web enforces standard audio quality even when high is stored',
    () {
      test(
        'saved audio_quality_v1=high stays normal and non-high on web',
        () async {
          SharedPreferences.setMockInitialValues({
            AudioQualityNotifier.prefKey: AudioQuality.high.name,
          });

          final container = ProviderContainer();
          addTearDown(container.dispose);

          expect(container.read(audioQualityProvider), AudioQuality.normal);
          final notifier = container.read(audioQualityProvider.notifier);
          await notifier.whenLoaded;
          expect(container.read(audioQualityProvider), AudioQuality.normal);
          expect(notifier.isEffectivelyHighQuality, isFalse);

          await notifier.setQuality(AudioQuality.high);
          expect(container.read(audioQualityProvider), AudioQuality.normal);
          expect(notifier.isEffectivelyHighQuality, isFalse);

          await notifier.reloadFromPrefs();
          expect(container.read(audioQualityProvider), AudioQuality.normal);
          expect(notifier.isEffectivelyHighQuality, isFalse);
        },
      );

      test('saved video_quality_v1=low stays auto on web', () async {
        SharedPreferences.setMockInitialValues({
          VideoQualityNotifier.prefKey: VideoQuality.low.name,
        });

        final container = ProviderContainer();
        addTearDown(container.dispose);

        expect(container.read(videoQualityProvider), VideoQuality.auto);
        final notifier = container.read(videoQualityProvider.notifier);
        await notifier.whenLoaded;
        expect(container.read(videoQualityProvider), VideoQuality.auto);

        await notifier.setQuality(VideoQuality.high);
        expect(container.read(videoQualityProvider), VideoQuality.auto);
      });
    },
  );

  group('A6: Web live HLS stream always routes through /api/hls-proxy', () {
    test(
      'resolveLiveAudioStream wraps HLS manifest URL without direct fetch',
      () async {
        final requestedUrls = <String>[];
        final dio = Dio();
        dio.httpClientAdapter = _StubAdapter((options) {
          requestedUrls.add(options.uri.toString());
          if (options.path.contains('/api/ytm-proxy/www/youtubei/v1/player')) {
            final body = jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'videoDetails': {
                'videoId': 'live1234567',
                'isLiveContent': true,
                'isLive': true,
              },
              'streamingData': {
                'hlsManifestUrl': 'https://manifest.googlevideo.com/api/manifest/hls_variant/live.m3u8',
              },
            });
            return ResponseBody.fromString(
              body,
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('{}', 404);
        });

        final client = YtmInnerTubeClient(dio: dio, isWeb: true);
        final stream = await client.resolveLiveAudioStream('live1234567');

        expect(stream, isNotNull);
        expect(stream!.isLive, isTrue);
        expect(stream.isHls, isTrue);
        expect(stream.url, startsWith('/api/hls-proxy/audio.m3u8?url='));
        expect(stream.headers, isEmpty);
        expect(
          requestedUrls.any((u) => u.contains('manifest.googlevideo.com')),
          isFalse,
        );
      },
    );
  });

  group('A7: Web auth skips server session writes when server auth is disabled', () {
    test(
      'signInWithCookieHeader and signOut do not POST/DELETE /api/auth/session',
      () async {
        final authCalls = <String>[];
        final dio = Dio();
        dio.httpClientAdapter = _StubAdapter((options) {
          authCalls.add('${options.method} ${options.path}');
          if (options.path == '/api/auth/session' && options.method == 'GET') {
            return ResponseBody.fromString(
              jsonEncode({'available': false, 'signedIn': false}),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('{}', 403);
        });

        final store = _InMemoryAuthStore();
        final container = ProviderContainer(
          overrides: [
            authCredentialStoreProvider.overrideWithValue(store),
            webServerAuthClientProvider.overrideWithValue(
              WebServerAuthClient(dio: dio, isWeb: true),
            ),
            ytmInnerTubeClientProvider.overrideWithValue(
              YtmInnerTubeClient(dio: dio, isWeb: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(authControllerProvider.notifier)
            .ensureInitialized();
        final ok = await container
            .read(authControllerProvider.notifier)
            .signInWithCookieHeader('SAPISID=abc123; SID=xyz789');
        expect(ok, isTrue);
        expect(store.saved, isNotNull);
        expect(store.saved!.isServerManaged, isFalse);

        await container.read(authControllerProvider.notifier).signOut();
        expect(store.saved, isNull);
        expect(store.clearCalls, 1);

        expect(
          authCalls.where((c) => c.startsWith('POST /api/auth/')),
          isEmpty,
        );
        expect(
          authCalls.where((c) => c.startsWith('DELETE /api/auth/')),
          isEmpty,
        );
      },
    );
  });

  group('A8: Web limitations hide unsupported entries', () {
    test('supportedLyricsProviders excludes native-only providers on web', () {
      final supported = supportedLyricsProviders();
      expect(supported.contains(LyricsProviderType.amll), isFalse);
      expect(supported.contains(LyricsProviderType.buaaa), isFalse);
      expect(supported.contains(LyricsProviderType.liriqo), isFalse);
      expect(supported.length, 7);
    });

    testWidgets(
      'Settings pages hide downloads, quality, history, keep-screen-on, app icon, auto low power, update channel, and WebView sign-in',
      (tester) async {
        await tester.pumpWidget(_wrapApp(const SettingsTopPage()));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_category_downloads')),
          findsNothing,
        );

        await tester.pumpWidget(_wrapApp(const AudioSettingsPage()));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_keep_screen_on_switch')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('settings_audio_quality_tile')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('settings_video_quality_tile')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('settings_playback_history_switch')),
          findsNothing,
        );

        await tester.pumpWidget(_wrapApp(const DisplaySettingsPage()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings_app_icon_tile')), findsNothing);
        expect(
          find.byKey(const Key('settings_auto_low_power_switch')),
          findsNothing,
        );

        await tester.pumpWidget(_wrapApp(const AccountPage()));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('account_paste_cookie_btn')),
          findsOneWidget,
        );
        expect(find.text('Google でログイン'), findsNothing);

        await tester.pumpWidget(_wrapApp(const AboutSettingsPage()));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_update_channel_tile')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Library hides downloads filter chip and history button, and /library/history redirects to /library',
      (tester) async {
        await tester.pumpWidget(_wrapApp(const LibraryScreen()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_filter_downloads')), findsNothing);
        expect(find.byKey(const Key('library_history_btn')), findsNothing);
        expect(
          find.byKey(const Key('library_filter_playlists')),
          findsOneWidget,
        );

        final container = ProviderContainer();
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
        router.go(LibraryHistoryScreen.routePath);
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/library');
      },
    );

    testWidgets(
      'Track menu and collection header hide download and share on web',
      (tester) async {
        const track = YtmTrack(
          videoId: 'vid12345678',
          title: 'Web Song',
          artist: 'Web Artist',
          durationSeconds: 200,
        );
        await tester.pumpWidget(
          _wrapApp(
            Consumer(
              builder: (context, ref, _) => ElevatedButton(
                onPressed: () => showYtmTrackMenu(context, ref, track),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('track_menu_download')), findsNothing);
        expect(find.byKey(const Key('track_menu_share')), findsNothing);
        expect(find.byKey(const Key('track_menu_play_next')), findsOneWidget);

        await tester.pumpWidget(
          _wrapApp(
            const YtmCollectionScreen(
              args: YtmCollectionRouteArgs(
                title: 'Web Playlist',
                browseId: 'VLPLtest',
              ),
            ),
            overrides: [
              ytmInnerTubeClientProvider.overrideWithValue(
                _FakeCollectionApi(),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('collection_download_all_btn')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'FullScreenPlayer hides download button and balances center title on narrow 360px and wide 915x412',
      (tester) async {
        const track = YtmTrack(
          videoId: 'vid12345678',
          title: 'Web Song',
          artist: 'Web Artist',
          durationSeconds: 200,
        );
        final backend = _IdleAudioBackend();

        Future<void> pumpPlayer(Size size) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final container = ProviderContainer(
            overrides: [
              audioBackendProvider.overrideWithValue(backend),
              ytmInnerTubeClientProvider.overrideWithValue(
                _FakeCollectionApi(),
              ),
              offlineMediaStoreProvider.overrideWithValue(
                InMemoryOfflineMediaStore(),
              ),
              lyricsRepositoryProvider.overrideWithValue(
                LyricsRepository(providers: const []),
              ),
              authCredentialStoreProvider.overrideWithValue(
                _InMemoryAuthStore(),
              ),
            ],
          );
          addTearDown(container.dispose);
          await tester.runAsync(
            () => container
                .read(playerControllerProvider.notifier)
                .playTrack(
                  track,
                  queue: const [track],
                  overrideStreamUrl: 'https://example.invalid/audio.m4a',
                ),
          );

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                locale: const Locale('ja'),
                localizationsDelegates: kAppLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                theme: buildYtmDarkTheme(),
                home: const FullScreenPlayerScreen(),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byKey(const Key('player_download_btn')), findsNothing);
          expect(
            find.byKey(const Key('player_download_semantics')),
            findsNothing,
          );
          final balance = find.byKey(const Key('player_title_center_balance'));
          if (balance.evaluate().isNotEmpty) {
            final box = tester.widget<SizedBox>(balance);
            expect(box.width, kMinTapTarget);
          }
        }

        await pumpPlayer(const Size(360, 780));
        await pumpPlayer(const Size(915, 412));
      },
    );

    testWidgets('UpdateCheckHost does not fetch updates on web', (
      tester,
    ) async {
      UpdateCheckHost.enableCheckForTest(enabled: true);
      final checker = _CountingUpdateChecker();
      await tester.pumpWidget(
        _wrapApp(
          const UpdateCheckHost(child: SizedBox.shrink()),
          overrides: [updateCheckerProvider.overrideWithValue(checker)],
        ),
      );
      await tester.pumpAndSettle();
      expect(checker.fetchCount, 0);
    });
  });

  group('A9: Privacy page reflects web edition proxy and storage', () {
    testWidgets('shows web proxy/storage copy and hides update check on web', (
      tester,
    ) async {
      await tester.pumpWidget(_wrapApp(const PrivacySettingsPage()));
      await tester.pumpAndSettle();

      expect(find.textContaining('同じ配信元のプロキシ経由'), findsOneWidget);
      expect(find.textContaining('最大7系統'), findsOneWidget);
      expect(find.text('更新チェック'), findsNothing);

      final storageTitle = find.text('端末内に残るもの');
      await tester.scrollUntilVisible(
        storageTitle,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('ダウンロード・オフライン音声の保存は行いません'), findsOneWidget);
      final webStorageBody = tester
          .widget<Text>(find.textContaining('ブラウザ内の最近再生した曲は最大30曲'))
          .data!;
      expect(webStorageBody, contains('最近再生した曲の一覧にある曲のメニューから 1 曲ずつ削除できます'));
      expect(webStorageBody, isNot(contains('YouTube Music の再生履歴からも削除されます')));
    });
  });
}
