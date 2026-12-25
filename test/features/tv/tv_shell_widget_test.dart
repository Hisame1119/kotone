import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_discovery.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_providers.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/screens/tv_app_shell.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/screens/tv_login_sender_sheet.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_focusable.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_qr_code.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_unison_attribution_bar.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_update_dialog.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _tvStation1 = YtmTrack(
  videoId: 'tv_st_1',
  title: 'Midnight Jazz Station',
  artist: 'Kotone FM',
  liveKind: YtmLiveKind.station,
);
const _tvStation2 = YtmTrack(
  videoId: 'tv_st_2',
  title: 'City Pop Radio',
  artist: 'Tokyo Wave',
  liveKind: YtmLiveKind.station,
);
const _tvSong = YtmTrack(
  videoId: 'tv_song_unison',
  title: 'Starlight Melody',
  artist: 'Luna',
  durationSeconds: 210,
);

class _FakeTvApi implements YtmApiClient, YtmLiveStreamApi {
  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://live.invalid/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 0,
      isHls: true,
      isLive: true,
    );
  }

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://song.invalid/$videoId',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: 210,
      expiresAt: DateTime.now().add(const Duration(hours: 6)),
    );
  }

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async => const [
    YtmShelf(title: 'Quick picks', items: [_tvSong]),
  ];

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
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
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
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _UnisonLyricsProvider implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    return const LyricsDocument(
      videoId: 'tv_song_unison',
      title: 'Starlight Melody',
      artist: 'Luna',
      source: LyricsProviderType.unison,
      syncLevel: LyricsSyncLevel.line,
      lines: [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 5000,
          spans: [],
          text: 'First synced lyric line',
        ),
        LyricsLine(
          index: 1,
          startMs: 5000,
          endMs: 10000,
          spans: [],
          text: 'Second synced lyric line',
        ),
      ],
      attribution: LyricsAttribution(
        providerName: 'Unison',
        providerUrl: 'https://unison.betterlyrics.org/song/tv_song_unison',
        submitterDisplayName:
            'VeryLongSubmitterHandleForWrappingVerification_1234567890',
        unisonLyricsId: 1,
      ),
    );
  }
}

class _EmptyScanner extends TvLoginDiscoveryScanner {
  const _EmptyScanner();

  @override
  Future<List<DiscoveredTvLoginDevice>> scan({
    Duration timeout = const Duration(seconds: 2),
    int targetPort = kTvLoginDiscoveryPort,
    List<dynamic>? targets,
  }) async => const [];
}

class _StaticAuthController extends AuthController {
  _StaticAuthController(this._initial);

  final YtmAuthState _initial;

  @override
  YtmAuthState build() => _initial;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> pumpTvShell(
    WidgetTester tester, {
    Size size = const Size(1280, 720),
    Locale locale = const Locale('en'),
    double textScale = 1.0,
    ProviderContainer? container,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final app = MaterialApp(
      theme: buildYtmDarkTheme(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: kAppLocalizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const TvAppShell(),
    );

    if (container != null) {
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: app),
      );
    } else {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isTvModeProvider.overrideWithValue(true),
            onlineCheckerProvider.overrideWithValue(() async => true),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeTvApi()),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: [_UnisonLyricsProvider()]),
            ),
            stationCatalogProvider.overrideWith(
              (ref) => const [_tvStation1, _tvStation2],
            ),
            packageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'Kotone',
                packageName: 'io.github.hisame1119.ytm_lyrics',
                version: '0.2.2',
                buildNumber: '323',
              ),
            ),
          ],
          child: app,
        ),
      );
    }
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('TvAppShell 10-foot layout, focus, stations, lyrics, and Back hierarchy', () {
    testWidgets(
      'D-pad-only navigation moves from side rail into content, plays station, visits Settings, and returns via Back without taps',
      (tester) async {
        await pumpTvShell(tester, size: const Size(1920, 1080));

        // Initial focus starts on the Stations rail item.
        expect(find.byKey(const Key('tv_stations_view')), findsOneWidget);
        final stationsRailFocus = FocusManager.instance.primaryFocus;
        expect(stationsRailFocus?.debugLabel, 'tv_rail_stations');

        // D-pad Right MUST cross out of the side rail into main content.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 80));
        final contentFocus = FocusManager.instance.primaryFocus;
        expect(contentFocus, isNotNull);
        expect(contentFocus?.debugLabel, isNot('tv_rail_stations'));

        // Move focus down into station grid if Refresh button received focus first.
        if (find
            .descendant(
              of: find.byKey(const Key('tv_stations_refresh_btn')),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Focus &&
                    w.focusNode == FocusManager.instance.primaryFocus,
              ),
            )
            .evaluate()
            .isNotEmpty) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump(const Duration(milliseconds: 80));
        }
        // Select/Enter starts playback and switches to Station Now Playing.
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byKey(const Key('tv_station_now_playing')), findsOneWidget);

        // Escape leaves Now Playing back to Stations rail.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('tv_stations_view')), findsOneWidget);
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'tv_rail_stations',
        );

        // D-pad Down x3 reaches Settings rail item; Select switches to Settings.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 60));
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'tv_rail_settings',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('tv_settings_view')), findsOneWidget);

        // D-pad Right enters Settings content; Escape returns focus to rail.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          isNot('tv_rail_settings'),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'tv_rail_settings',
        );
      },
    );

    testWidgets(
      'launches on Stations with >=44pt controls, plays station, and handles Back hierarchy',
      (tester) async {
        await pumpTvShell(tester, size: const Size(1920, 1080));

        expect(find.byKey(const Key('tv_stations_view')), findsOneWidget);
        expect(find.byKey(const Key('tv_station_card_0')), findsOneWidget);

        // Verify all TvFocusable widgets meet kMinTapTarget (44x44pt).
        for (final element in find.byType(TvFocusable).evaluate()) {
          final box = element.renderObject! as RenderBox;
          expect(box.size.width, greaterThanOrEqualTo(kMinTapTarget));
          expect(box.size.height, greaterThanOrEqualTo(kMinTapTarget));
        }

        // Select station 0 -> opens Station Now Playing with explicit buttons.
        await tester.tap(find.byKey(const Key('tv_station_card_0')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('tv_station_now_playing')), findsOneWidget);
        expect(find.byKey(const Key('tv_station_prev_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('tv_station_play_pause_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('tv_station_next_btn')), findsOneWidget);

        // Back from Now Playing returns to Stations tab.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('tv_stations_view')), findsOneWidget);

        // Back on side rail opens exit confirmation dialog.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('tv_exit_confirm_dialog')), findsOneWidget);

        // Cancel closes dialog cleanly.
        await tester.tap(find.byKey(const Key('tv_exit_cancel_btn')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('tv_exit_confirm_dialog')), findsNothing);
      },
    );

    testWidgets(
      'song playback shows 2-pane synced lyrics, always-visible Unison bar, and fullscreen toggle',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            isTvModeProvider.overrideWithValue(true),
            onlineCheckerProvider.overrideWithValue(() async => true),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeTvApi()),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: [_UnisonLyricsProvider()]),
            ),
            stationCatalogProvider.overrideWith(
              (ref) => const [_tvStation1, _tvStation2],
            ),
            packageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'Kotone',
                packageName: 'io.github.hisame1119.ytm_lyrics',
                version: '0.2.2',
                buildNumber: '323',
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await pumpTvShell(
          tester,
          size: const Size(1280, 720),
          container: container,
        );

        await container
            .read(playerControllerProvider.notifier)
            .playTrack(_tvSong, queue: const [_tvSong]);
        await tester.pump(const Duration(milliseconds: 120));

        // Switch to Now Playing tab via side rail.
        await tester.tap(find.byKey(const Key('tv_rail_nowPlaying')));
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.byKey(const Key('tv_song_two_pane')), findsOneWidget);
        expect(
          find.byKey(const Key('tv_unison_attribution_bar')),
          findsOneWidget,
        );
        expect(find.textContaining('Unison'), findsWidgets);

        // Enter fullscreen lyrics -> Unison bar remains visible.
        await tester.ensureVisible(
          find.byKey(const Key('tv_lyrics_fullscreen_btn')),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.byKey(const Key('tv_lyrics_fullscreen_btn')));
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          find.byKey(const Key('tv_lyrics_fullscreen_view')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('tv_unison_attribution_bar')),
          findsOneWidget,
        );

        // Back exits fullscreen back to 2-pane without leaving Now Playing.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byKey(const Key('tv_song_two_pane')), findsOneWidget);
      },
    );

    testWidgets('holds layout in RTL (ar) and textScale 1.3 without overflow', (
      tester,
    ) async {
      await pumpTvShell(
        tester,
        size: const Size(1280, 720),
        locale: const Locale('ar'),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);

      // Unison attribution bar also holds in RTL + 1.3x with long submitter.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildYtmDarkTheme(),
          locale: const Locale('ar'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: kAppLocalizationsDelegates,
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: Scaffold(
              body: SizedBox(
                width: 420,
                child: TvUnisonAttributionBar(
                  source: LyricsProviderType.unison,
                  videoId: 'abc123',
                  attribution: LyricsAttribution(
                    providerName: 'Unison',
                    providerUrl: 'https://unison.betterlyrics.org/song/abc123',
                    submitterDisplayName:
                        'LongSubmitterName_WithMixedRTL_1234567890',
                    unisonLyricsId: 1,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const Key('tv_unison_attribution_bar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Mobile TV login entry & sender sheet responsive layouts', () {
    final signedInState = YtmAuthState(
      credentials: YtmAuthCredentials(
        rawCookie: 'SAPISID=test_val; SID=sid_val',
        sapisid: 'test_val',
        savedAt: DateTime(2026, 12, 25),
        accountName: 'Test User',
      ),
    );

    testWidgets(
      'AccountPage shows Sign in to TV only when signed in with local credentials',
      (tester) async {
        // Signed out -> hidden.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(const YtmAuthState()),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AccountPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('account_sign_in_tv_tile')), findsNothing);

        // Signed in -> shown.
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('account_signed_in_scope'),
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(signedInState),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: AccountPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('account_sign_in_tv_tile')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'TvLoginSenderSheet hides UDP nearby scan when broadcast discovery is unsupported (iOS)',
      (tester) async {
        debugLanBroadcastDiscoveryOverride = false;
        addTearDown(() => debugLanBroadcastDiscoveryOverride = null);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(signedInState),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(body: TvLoginSenderSheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('TVs on this network'), findsNothing);
        expect(find.textContaining('Scan the QR code'), findsOneWidget);
        expect(
          find.byKey(const Key('tv_login_sender_address_field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('tv_login_sender_pin_field')),
          findsOneWidget,
        );
      },
    );

    for (final cfg in [
      (
        name: '360pt narrow',
        size: const Size(360, 640),
        locale: const Locale('en'),
        scale: 1.0,
      ),
      (
        name: 'RTL ar 1.3x',
        size: const Size(360, 640),
        locale: const Locale('ar'),
        scale: 1.3,
      ),
      (
        name: 'landscape 915x412',
        size: const Size(915, 412),
        locale: const Locale('ja'),
        scale: 1.3,
      ),
    ]) {
      testWidgets('TvLoginSenderSheet renders cleanly on ${cfg.name}', (
        tester,
      ) async {
        tester.view.physicalSize = cfg.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              tvLoginDiscoveryScannerProvider.overrideWithValue(
                const _EmptyScanner(),
              ),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(signedInState),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: cfg.locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(cfg.scale)),
                child: child!,
              ),
              home: const Scaffold(body: TvLoginSenderSheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('tv_login_sender_submit_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('TvUpdateDialog metadataUnavailable UI', () {
    testWidgets(
      'shows QR and fixed download page action without raw URL strings',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [isTvModeProvider.overrideWithValue(true)],
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const Scaffold(
                body: TvUpdateDialog(
                  latest: LatestVersion(
                    version: '0.2.3',
                    buildNumber: 400,
                    commitTitle: 'stable',
                    channel: UpdateChannel.standard,
                  ),
                  currentBuildNumber: 320,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TvQrCode), findsOneWidget);
        expect(find.text('Open download page'), findsOneWidget);
        expect(find.textContaining('https://'), findsNothing);
      },
    );
  });
}
