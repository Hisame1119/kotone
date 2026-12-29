import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/app_layout.dart';
import 'package:ytm_lyrics_ios/app/orientation_policy_host.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/keep_screen_on_provider.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_link.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/screens/tv_login_sender_sheet.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _RecordingKeepScreenOnService implements KeepScreenOnService {
  final List<bool> calls = [];

  @override
  Future<void> setEnabled(bool enabled) async {
    calls.add(enabled);
  }
}

class _FakeTvPlatformService implements TvPlatformService {
  _FakeTvPlatformService();

  String? initialLink;
  final StreamController<String> linkController =
      StreamController<String>.broadcast();

  @override
  Future<bool> isTv() async => false;

  @override
  Future<String> getDeviceName() async => 'Test Device';

  @override
  Future<String?> takeInitialTvLoginLink() async {
    final l = initialLink;
    initialLink = null;
    return l;
  }

  @override
  Stream<String> get tvLoginLinksStream => linkController.stream;

  @override
  Future<String?> getUpdateCacheDir() async => null;

  @override
  Future<bool> canRequestPackageInstalls() async => false;

  @override
  Future<bool> openUnknownAppSourcesSettings() async => false;

  @override
  Future<bool> installApk(String path) async => false;

  Future<void> dispose() => linkController.close();
}

class _MinimalStationApi implements YtmApiClient, YtmLiveStreamApi {
  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    dynamic cancelToken,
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
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    dynamic cancelToken,
  }) async => const [];

  @override
  Future<List<YtmShelf>> fetchHome({dynamic cancelToken}) async => const [];

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    dynamic cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('TvLoginDeepLink parsing & validation', () {
    test('builds and parses valid private IPv4 and loopback deep links', () {
      const link = TvLoginDeepLink(
        host: '192.168.1.42',
        port: 48123,
        sessionId: 'abcDEF0123456789_-',
      );
      final encoded = link.toUriString();
      expect(encoded, startsWith('kotone://app/tv-login?'));
      // Must never include PIN parameter.
      expect(encoded, isNot(contains('pin=')));

      final parsed = TvLoginDeepLink.tryParse(encoded);
      expect(parsed, isNotNull);
      expect(parsed!.host, '192.168.1.42');
      expect(parsed.port, 48123);
      expect(parsed.sessionId, 'abcDEF0123456789_-');
    });

    test(
      'rejects public IPs, invalid ports, bad session IDs, and wrong paths',
      () {
        expect(
          TvLoginDeepLink.tryParse(
            'kotone://app/tv-login?h=8.8.8.8&p=48123&s=abcdefghijklmnop',
          ),
          isNull,
        );
        expect(
          TvLoginDeepLink.tryParse(
            'kotone://app/tv-login?h=192.168.1.10&p=0&s=abcdefghijklmnop',
          ),
          isNull,
        );
        expect(
          TvLoginDeepLink.tryParse(
            'kotone://app/tv-login?h=192.168.1.10&p=99999&s=abcdefghijklmnop',
          ),
          isNull,
        );
        expect(
          TvLoginDeepLink.tryParse(
            'kotone://app/tv-login?h=192.168.1.10&p=48123&s=short',
          ),
          isNull,
        );
        expect(
          TvLoginDeepLink.tryParse(
            'https://app/tv-login?h=192.168.1.10&p=48123&s=abcdefghijklmnop',
          ),
          isNull,
        );
      },
    );
  });

  group('TV mode platform guards', () {
    test(
      'tvCastEnabledProvider is always false when isTvModeProvider is true',
      () {
        final container = ProviderContainer(
          overrides: [isTvModeProvider.overrideWithValue(true)],
        );
        addTearDown(container.dispose);
        expect(container.read(tvCastEnabledProvider), isFalse);
      },
    );

    testWidgets('OrientationPolicyHost does not lock portrait in TV mode', (
      tester,
    ) async {
      final orientationCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'SystemChrome.setPreferredOrientations') {
              orientationCalls.add(call);
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [isTvModeProvider.overrideWithValue(true)],
          child: MaterialApp(
            theme: buildYtmDarkTheme(),
            home: const OrientationPolicyHost(child: SizedBox()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(orientationCalls, isEmpty);
    });

    testWidgets(
      'KeepScreenOnHost keeps screen awake during station playback in TV mode',
      (tester) async {
        final keepService = _RecordingKeepScreenOnService();
        final backend = MockAudioBackend();
        const station = YtmTrack(
          videoId: 'st_tv_1',
          title: 'Lo-Fi TV',
          artist: 'Radio',
          liveKind: YtmLiveKind.station,
        );

        final container = ProviderContainer(
          overrides: [
            isTvModeProvider.overrideWithValue(true),
            keepScreenOnServiceProvider.overrideWithValue(keepService),
            audioBackendProvider.overrideWithValue(backend),
            ytmInnerTubeClientProvider.overrideWithValue(_MinimalStationApi()),
            stationCatalogProvider.overrideWith((ref) => const [station]),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              home: const KeepScreenOnHost(child: SizedBox()),
            ),
          ),
        );
        await tester.pump();
        expect(keepService.calls.last, isFalse);

        await container
            .read(stationControllerProvider.notifier)
            .openAndPlay(station);
        await tester.pump(const Duration(milliseconds: 50));
        expect(keepService.calls, contains(true));

        await container
            .read(stationControllerProvider.notifier)
            .togglePlayPause();
        await tester.pump(const Duration(milliseconds: 50));
        expect(keepService.calls.last, isFalse);
      },
    );

    testWidgets(
      'KeepScreenOnHost keeps mobile phone behavior unchanged during station playback',
      (tester) async {
        final keepService = _RecordingKeepScreenOnService();
        final backend = MockAudioBackend();
        const station = YtmTrack(
          videoId: 'st_mob_1',
          title: 'Mobile Station',
          artist: 'Radio',
          liveKind: YtmLiveKind.station,
        );

        final container = ProviderContainer(
          overrides: [
            isTvModeProvider.overrideWithValue(false),
            keepScreenOnServiceProvider.overrideWithValue(keepService),
            audioBackendProvider.overrideWithValue(backend),
            ytmInnerTubeClientProvider.overrideWithValue(_MinimalStationApi()),
            stationCatalogProvider.overrideWith((ref) => const [station]),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildYtmDarkTheme(),
              home: const KeepScreenOnHost(child: SizedBox()),
            ),
          ),
        );
        await container.read(keepScreenOnProvider.notifier).setEnabled(true);
        await tester.pump();
        await container
            .read(stationControllerProvider.notifier)
            .openAndPlay(station);
        await tester.pump(const Duration(milliseconds: 50));
        // On mobile phones, KeepScreenOnHost follows song playback only.
        expect(keepService.calls.last, isFalse);
      },
    );

    testWidgets(
      'TvLoginLinkHost opens sender sheet on warm deep link on mobile and ignores in TV mode',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        final fakePlatform = _FakeTvPlatformService();
        addTearDown(fakePlatform.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(false),
              tvPlatformServiceProvider.overrideWithValue(fakePlatform),
              rootNavigatorKeyProvider.overrideWithValue(navKey),
            ],
            child: MaterialApp(
              navigatorKey: navKey,
              theme: buildYtmDarkTheme(),
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: const TvLoginLinkHost(child: Scaffold(body: SizedBox())),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Public IP link must be rejected silently.
        fakePlatform.linkController.add(
          'kotone://app/tv-login?h=8.8.8.8&p=48123&s=abcdefghijklmnop1234',
        );
        await tester.pumpAndSettle();
        expect(find.byType(TvLoginSenderSheet), findsNothing);

        // Valid LAN link opens the sender sheet without auto-submitting.
        fakePlatform.linkController.add(
          'kotone://app/tv-login?h=192.168.1.42&p=48123&s=abcdefghijklmnop1234',
        );
        await tester.pumpAndSettle();
        expect(find.byType(TvLoginSenderSheet), findsOneWidget);
        expect(find.byKey(const Key('tv_login_sender_success')), findsNothing);
      },
    );
  });

  group('TV forced landscape layout & directional mini-player geometry', () {
    test('AppLayout forces wide landscape on 960x540 TV even when saved landscapeLayout is false', () {
      const disabledSettings = LyricsSettingsState(landscapeLayout: false);
      expect(
        AppLayout.effectiveLandscape(
          disabledSettings,
          deviceDefaultLandscape: false,
          forceLandscape: true,
        ),
        isTrue,
      );
      expect(
        AppLayoutClass.resolve(
          const Size(960, 540),
          disabledSettings,
          true,
          deviceDefaultLandscape: false,
          forceLandscape: true,
        ),
        AppLayoutClass.wide,
      );
      expect(
        AppLayout.shouldCenterPortrait(
          windowSize: const Size(960, 540),
          settings: disabledSettings,
          canLockOrientation: false,
          deviceDefaultLandscape: false,
          forceLandscape: true,
        ),
        isFalse,
      );
    });

    test('computeMiniContainerRect and computeMiniArtworkRect align in LTR and RTL with rail/overscan insets and no bottom tab gap', () {
      const viewport = Size(960, 540);
      const safe = EdgeInsets.symmetric(horizontal: 24, vertical: 14);
      const startInset = 24.0 + 64.0;
      const endInset = 24.0;

      // LTR: left band = [88, 936], width = 848, pillWidth = 520, left = 88 + (848 - 520) / 2 = 252
      final ltrBox = PlayerArtworkLayout.computeMiniContainerRect(
        viewportSize: viewport,
        safePadding: safe,
        isMainTabRoute: false,
        navCollapsed: false,
        startInset: startInset,
        endInset: endInset,
        textDirection: TextDirection.ltr,
      );
      expect(ltrBox.left, closeTo(252.0, 0.01));
      expect(ltrBox.width, closeTo(520.0, 0.01));
      // Bottom edge sits at safeBottom (14) + floatingNavBottomMargin (10) = 24 from bottom -> top = 540 - 24 - 58 = 458.
      expect(ltrBox.bottom, closeTo(540.0 - 24.0, 0.01));
      final ltrArt = PlayerArtworkLayout.computeMiniArtworkRect(
        viewportSize: viewport,
        safePadding: safe,
        isMainTabRoute: false,
        navCollapsed: false,
        startInset: startInset,
        endInset: endInset,
        textDirection: TextDirection.ltr,
      );
      expect(
        ltrArt.left,
        closeTo(ltrBox.left + PlayerArtworkLayout.miniArtworkLeftPadding, 0.01),
      );

      // RTL: left band = [24, 960 - 88 = 872], width = 848, pillWidth = 520, left = 24 + 164 = 188
      final rtlBox = PlayerArtworkLayout.computeMiniContainerRect(
        viewportSize: viewport,
        safePadding: safe,
        isMainTabRoute: false,
        navCollapsed: false,
        startInset: startInset,
        endInset: endInset,
        textDirection: TextDirection.rtl,
      );
      expect(rtlBox.left, closeTo(188.0, 0.01));
      expect(rtlBox.width, closeTo(520.0, 0.01));
      final rtlArt = PlayerArtworkLayout.computeMiniArtworkRect(
        viewportSize: viewport,
        safePadding: safe,
        isMainTabRoute: false,
        navCollapsed: false,
        startInset: startInset,
        endInset: endInset,
        textDirection: TextDirection.rtl,
      );
      expect(
        rtlArt.right,
        closeTo(
          rtlBox.right - PlayerArtworkLayout.miniArtworkLeftPadding,
          0.01,
        ),
      );
    });

    test(
      'computeMiniContainerRect mirrors collapsed nav inset in RTL for mobile',
      () {
        const viewport = Size(390, 844);
        const safe = EdgeInsets.only(bottom: 34);
        const expectedCollapse =
            PlayerArtworkLayout.floatingNavHeight +
            PlayerArtworkLayout.collapsedNavGap;
        final ltrBox = PlayerArtworkLayout.computeMiniContainerRect(
          viewportSize: viewport,
          safePadding: safe,
          isMainTabRoute: true,
          navCollapsed: true,
          textDirection: TextDirection.ltr,
        );
        final rtlBox = PlayerArtworkLayout.computeMiniContainerRect(
          viewportSize: viewport,
          safePadding: safe,
          isMainTabRoute: true,
          navCollapsed: true,
          textDirection: TextDirection.rtl,
        );
        expect(ltrBox.width, closeTo(rtlBox.width, 0.01));
        // LTR leaves the collapsed nav space on the left; RTL leaves it on the right.
        expect(
          ltrBox.left,
          closeTo(
            PlayerArtworkLayout.floatingHorizontalMargin + expectedCollapse,
            0.01,
          ),
        );
        expect(
          rtlBox.left,
          closeTo(PlayerArtworkLayout.floatingHorizontalMargin, 0.01),
        );
        expect(
          viewport.width - rtlBox.right,
          closeTo(
            PlayerArtworkLayout.floatingHorizontalMargin + expectedCollapse,
            0.01,
          ),
        );
      },
    );
  });
}
