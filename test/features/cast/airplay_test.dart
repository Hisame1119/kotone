import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/cast/data/airplay_display_bridge.dart';
import 'package:ytm_lyrics_ios/features/cast/domain/cast_models.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/airplay_controller.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/airplay_tv_screen.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_sheet.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/painters/lyrics_line_painter.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/mini_player.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_speed_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

import 'cast_test_support.dart';

class FakeAirPlayBridge implements AirPlayDisplayBridge {
  final _statuses = StreamController<AirPlayDisplayStatus>.broadcast();
  AirPlayDisplayStatus initialStatus = const AirPlayDisplayStatus();
  int enableCalls = 0;
  int routePickerCalls = 0;
  final List<Map<String, Object?>> sentSongs = [];
  final List<Map<String, Object?>> sentPositions = [];

  void emit(AirPlayDisplayStatus status) => _statuses.add(status);

  @override
  Stream<AirPlayDisplayStatus> get statusChanges => _statuses.stream;

  @override
  Future<AirPlayDisplayStatus> enable() async {
    enableCalls++;
    return initialStatus;
  }

  @override
  Future<void> sendSong(Map<String, Object?> payload) async {
    sentSongs.add(Map<String, Object?>.from(payload));
  }

  @override
  Future<void> sendPosition(Map<String, Object?> payload) async {
    sentPositions.add(Map<String, Object?>.from(payload));
  }

  @override
  Future<void> openRoutePicker() async {
    routePickerCalls++;
  }

  @override
  void dispose() {
    unawaited(_statuses.close());
  }
}

class _AirPlayHost extends ConsumerWidget {
  const _AirPlayHost({this.showMiniPlayer = false});

  final bool showMiniPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    listenCastMessages(context, ref);
    return Scaffold(
      body: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [const CastButton(), if (showMiniPlayer) const MiniPlayer()],
      ),
    );
  }
}

Future<void> _pumpHost(
  CastBench bench, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double textScale = 1,
  bool showMiniPlayer = false,
}) async {
  bench.tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(bench.tester.view.reset);
  await bench.tester.pumpWidget(
    UncontrolledProviderScope(
      container: bench.container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: _AirPlayHost(showMiniPlayer: showMiniPlayer),
      ),
    ),
  );
}

LyricsDocument _unisonWordLyrics() => const LyricsDocument(
  videoId: 'abc12345678',
  title: 'Night Song',
  artist: 'Sample Artist',
  syncLevel: LyricsSyncLevel.syllable,
  source: LyricsProviderType.unison,
  attribution: LyricsAttribution(
    providerName: 'Unison',
    providerUrl: 'https://unison.betterlyrics.org/',
    submitterDisplayName: 'LyricAuthor',
    unisonLyricsId: 42,
  ),
  lines: [
    LyricsLine(
      index: 0,
      startMs: 0,
      endMs: 4000,
      text: 'This is a long synced lyric line meant to wrap cleanly on a TV screen',
      spans: [
        LyricsSpan(
          text: 'This',
          startMs: 0,
          endMs: 500,
          hasTrailingSpace: true,
        ),
        LyricsSpan(
          text: 'is',
          startMs: 500,
          endMs: 1000,
          hasTrailingSpace: true,
        ),
        LyricsSpan(
          text: 'a long synced lyric line meant to wrap cleanly on a TV screen',
          startMs: 1000,
          endMs: 4000,
        ),
      ],
    ),
    LyricsLine(
      index: 1,
      startMs: 4000,
      endMs: 8000,
      text: 'Second line of the song',
      spans: [],
    ),
  ],
);

void main() {
  group('AirPlayController', () {
    testWidgets(
      'pauses immediately when external display stops without AirPlay audio',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final bridge = FakeAirPlayBridge();
        final bench = CastBench(
          tester,
          airPlaySupported: true,
          airPlayBridge: bridge,
        );
        try {
          bench.container.read(airPlayControllerProvider);
          await bench.wait();
          expect(bridge.enableCalls, 1);

          final track = YtmTrack(
            videoId: 'song1',
            title: 'First Song',
            artist: 'Artist',
            artworkUrl: 'https://example.com/art.jpg',
            durationSeconds: 180,
          );
          unawaited(bench.player.playQueue([track]));
          await bench.wait();
          expect(bench.state.isPlaying, isTrue);

          // Mirroring starts: song & position are pushed to TV.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: true,
              airPlayAudioActive: true,
            ),
          );
          await bench.wait();
          expect(bridge.sentSongs, isNotEmpty);
          expect(bridge.sentSongs.last['title'], 'First Song');
          expect(
            bridge.sentSongs.last['artworkUrl'],
            'https://example.com/art.jpg',
          );
          expect(bridge.sentPositions.last['playing'], isTrue);

          // Offset updates propagate to TV.
          await bench.container
              .read(lyricsSettingsProvider.notifier)
              .setGlobalOffsetMs(150);
          await bench.wait();
          expect(bridge.sentPositions.last['offset'], 150);

          // Mirroring stops and AirPlay audio is gone -> playback pauses.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: false,
              airPlayAudioActive: false,
            ),
          );
          await bench.wait();
          expect(bench.state.status, PlayerPlaybackStatus.paused);
        } finally {
          bench.container.dispose();
          await tester.pump(const Duration(seconds: 1));
        }
      },
    );

    testWidgets(
      'keeps playing when locked (screen ends, AirPlay audio stays), pauses if AirPlay audio later drops',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final bridge = FakeAirPlayBridge();
        final bench = CastBench(
          tester,
          airPlaySupported: true,
          airPlayBridge: bridge,
        );
        try {
          bench.container.read(airPlayControllerProvider);
          await bench.wait();

          unawaited(bench.player.playQueue([song('lock1')]));
          await bench.wait();
          expect(bench.state.isPlaying, isTrue);

          // Mirroring starts.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: true,
              airPlayAudioActive: true,
            ),
          );
          await bench.wait();
          expect(bench.state.isPlaying, isTrue);

          // Phone locks: external screen disconnects while AirPlay audio remains.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: false,
              airPlayAudioActive: true,
            ),
          );
          await bench.wait();
          expect(bench.state.isPlaying, isTrue);

          // Later, AirPlay audio drops -> pauses immediately.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: false,
              airPlayAudioActive: false,
            ),
          );
          await bench.wait();
          expect(bench.state.status, PlayerPlaybackStatus.paused);
        } finally {
          bench.container.dispose();
          await tester.pump(const Duration(seconds: 1));
        }
      },
    );

    testWidgets(
      'ignores unsafe artwork URLs and does not interfere with audio-only AirPlay',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final bridge = FakeAirPlayBridge();
        final bench = CastBench(
          tester,
          airPlaySupported: true,
          airPlayBridge: bridge,
        );
        try {
          bench.container.read(airPlayControllerProvider);
          await bench.wait();

          const track = YtmTrack(
            videoId: 'unsafe_art',
            title: 'Unsafe Art',
            artist: 'Artist',
            artworkUrl: 'javascript:alert(1)',
            durationSeconds: 180,
          );
          unawaited(bench.player.playQueue([track]));
          await bench.wait();

          // Audio-only AirPlay route connects then disconnects without external screen.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: false,
              airPlayAudioActive: true,
            ),
          );
          await bench.wait();
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: false,
              airPlayAudioActive: false,
            ),
          );
          await bench.wait();
          // AirPlayController leaves audio-only disconnects to audio_session.
          expect(bench.state.isPlaying, isTrue);

          // External screen connects: unsafe artwork URL is stripped.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: true,
              airPlayAudioActive: true,
            ),
          );
          await bench.wait();
          expect(bridge.sentSongs.last.containsKey('artworkUrl'), isFalse);
        } finally {
          bench.container.dispose();
          await tester.pump(const Duration(seconds: 1));
        }
      },
    );

    testWidgets(
      'pushes paused seek positions, playback speed changes, and idle state while station plays',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final bridge = FakeAirPlayBridge();
        final bench = CastBench(
          tester,
          airPlaySupported: true,
          airPlayBridge: bridge,
        );
        try {
          bench.container.read(airPlayControllerProvider);
          await bench.wait();

          unawaited(bench.player.playQueue([song('seek1')]));
          await bench.wait();

          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: true,
              airPlayAudioActive: true,
            ),
          );
          await bench.wait();
          expect(bridge.sentPositions.last['speed'], 1.0);

          // Speed changes resend immediately.
          await bench.container
              .read(playbackSpeedProvider.notifier)
              .setSpeed(2.0);
          await bench.wait();
          expect(bridge.sentPositions.last['speed'], 2.0);

          // Seeking while paused immediately updates TV position.
          await bench.player.pauseIfPlaying();
          await bench.wait();
          expect(bench.state.status, PlayerPlaybackStatus.paused);
          await bench.player.seekToMs(45000);
          await bench.wait();
          expect(bridge.sentPositions.last['ms'], 45000);
          expect(bridge.sentPositions.last['paused'], isTrue);

          // Station ownership switches TV to idle, and returning to song restores it.
          bench.container
              .read(playbackOwnerProvider.notifier)
              .set(PlaybackOwner.station);
          await bench.wait();
          expect(bridge.sentSongs.last['title'], '');
          expect(bridge.sentPositions.last['playing'], isFalse);

          await bench.container
              .read(playbackOwnerProvider.notifier)
              .takeForSong();
          await bench.wait();
          expect(bridge.sentSongs.last['title'], 'Title seek1');
        } finally {
          bench.container.dispose();
          await tester.pump(const Duration(seconds: 1));
        }
      },
    );
  });

  group('AirPlayTvScreen', () {
    testWidgets(
      '1080p synced Unison lyrics: >=72px active font, 5% margin, Unison credit visible',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pos = ValueNotifier<int>(500);
        addTearDown(pos.dispose);

        final scale = AirPlayTvScreen.computeLyricsFontScale(
          maxWidth: 1920,
          maxHeight: 1080,
        );
        expect(35.0 * scale, greaterThanOrEqualTo(72.0));

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: kAppLocalizationsDelegates,
            home: AirPlayTvScreen(
              data: AirPlayTvViewData(
                title: 'Night Song',
                artist: 'Sample Artist',
                lyrics: _unisonWordLyrics(),
                playing: true,
              ),
              positionMsListenable: pos,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final lyricsWidget = tester.widget<LyricsView>(
          find.byKey(const Key('airplay_tv_lyrics_view')),
        );
        expect(lyricsWidget.maxContentWidth, double.infinity);
        expect(lyricsWidget.showTranslation, isFalse);
        expect(lyricsWidget.showTransliteration, isFalse);
        expect(lyricsWidget.showAttributionFooter, isFalse);

        // Verify the actual rendered active-line font size on 1080p is >= 72px.
        final activePainters = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((w) => w.painter)
            .whereType<LyricsLinePainter>()
            .where((p) => p.isActiveLine)
            .toList();
        expect(activePainters, isNotEmpty);
        expect(
          activePainters.first.layoutCache.effectiveMainFontSize,
          greaterThanOrEqualTo(72.0),
        );

        // 5% margin on 1920x1080 = 96px left/right, 54px top/bottom.
        final lyricsRect = tester.getRect(
          find.byKey(const Key('airplay_tv_lyrics_view')),
        );
        expect(lyricsRect.left, closeTo(96.0, 1.0));
        expect(lyricsRect.top, closeTo(54.0, 1.0));
        expect(lyricsRect.right, closeTo(1920.0 - 96.0, 1.0));

        // Unison credit and validated URL must stay visible on screen.
        expect(
          find.byKey(const Key('tv_unison_attribution_bar')),
          findsOneWidget,
        );
        expect(find.textContaining('LyricAuthor'), findsOneWidget);
        expect(
          find.textContaining(
            'https://unison.betterlyrics.org/song/abc12345678',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '1080p RTL (ar) synced Unison lyrics renders without overflow',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pos = ValueNotifier<int>(1000);
        addTearDown(pos.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: kAppLocalizationsDelegates,
            home: AirPlayTvScreen(
              data: AirPlayTvViewData(
                title: 'أغنية المساء',
                artist: 'فنان تجريبي',
                lyrics: _unisonWordLyrics(),
                paused: true,
                locale: const Locale('ar'),
              ),
              positionMsListenable: pos,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('tv_unison_attribution_bar')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('airplay_tv_paused')), findsOneWidget);
      },
    );

    testWidgets(
      'plain, instrumental, and missing lyrics show artwork, title, and artist',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1920, 1080)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final pos = ValueNotifier<int>(0);
        addTearDown(pos.dispose);

        for (final sync in [
          LyricsSyncLevel.plain,
          LyricsSyncLevel.instrumental,
          LyricsSyncLevel.none,
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              home: AirPlayTvScreen(
                data: AirPlayTvViewData(
                  title: 'Instrumental Piece',
                  artist: 'Composer',
                  lyrics: LyricsDocument(
                    videoId: 'inst1',
                    title: 'Instrumental Piece',
                    artist: 'Composer',
                    syncLevel: sync,
                    source: LyricsProviderType.lrclib,
                    lines: const [
                      LyricsLine(
                        index: 0,
                        startMs: 0,
                        endMs: 0,
                        spans: [],
                        text: 'plain text',
                      ),
                    ],
                  ),
                ),
                positionMsListenable: pos,
              ),
            ),
          );
          await tester.pump();
          expect(find.byKey(const Key('airplay_tv_lyrics_view')), findsNothing);
          expect(
            find.byKey(const Key('airplay_tv_song_artwork')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('airplay_tv_song_title')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('airplay_tv_song_artist')),
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'AirPlayTvApp handles ready, song, and position channel messages',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1280, 720)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        const channel = MethodChannel('test/tv_display_screen');
        var readyCalled = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'ready') readyCalled = true;
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        await tester.pumpWidget(const AirPlayTvApp(channel: channel));
        await tester.pump();
        expect(readyCalled, isTrue);
        expect(find.byKey(const Key('airplay_tv_idle')), findsOneWidget);

        final codec = const StandardMethodCodec();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(
                MethodCall(
                  'song',
                  jsonEncode({
                    'title': 'Channel Track',
                    'artist': 'Channel Artist',
                    'locale': 'en',
                  }),
                ),
              ),
              (_) {},
            );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(
                const MethodCall('position', {
                  'ms': 12000,
                  'playing': false,
                  'paused': true,
                  'offset': 0,
                }),
              ),
              (_) {},
            );
        await tester.pump();

        expect(find.text('Channel Track'), findsOneWidget);
        expect(find.byKey(const Key('airplay_tv_paused')), findsOneWidget);
      },
    );

    testWidgets(
      'AirPlayTvApp extrapolates position using playback speed (2x and 0.5x)',
      (tester) async {
        tester.view
          ..physicalSize = const Size(1280, 720)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var fakeNow = 0;
        const channel = MethodChannel('test/tv_display_speed');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => null);
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        await tester.pumpWidget(
          AirPlayTvApp(channel: channel, clockMs: () => fakeNow),
        );
        await tester.pump();

        final codec = const StandardMethodCodec();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(
                MethodCall(
                  'song',
                  jsonEncode({
                    'title': 'Speed Track',
                    'artist': 'Artist',
                    'locale': 'en',
                    'lyrics': _unisonWordLyrics().toJson(),
                  }),
                ),
              ),
              (_) {},
            );

        // 2.0x speed: 400ms elapsed -> +800ms.
        fakeNow = 1000;
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(
                const MethodCall('position', {
                  'ms': 10000,
                  'playing': true,
                  'paused': false,
                  'offset': 0,
                  'speed': 2.0,
                }),
              ),
              (_) {},
            );
        await tester.pump();
        fakeNow = 1400;
        await tester.pump(const Duration(milliseconds: 16));
        final lyricsView = tester.widget<LyricsView>(
          find.byKey(const Key('airplay_tv_lyrics_view')),
        );
        expect(lyricsView.positionMsListenable.value, 10800);

        // 0.5x speed: 400ms elapsed -> +200ms.
        fakeNow = 2000;
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(
                const MethodCall('position', {
                  'ms': 20000,
                  'playing': true,
                  'paused': false,
                  'offset': 0,
                  'speed': 0.5,
                }),
              ),
              (_) {},
            );
        await tester.pump();
        fakeNow = 2400;
        await tester.pump(const Duration(milliseconds: 16));
        expect(lyricsView.positionMsListenable.value, 20200);
      },
    );
  });

  group('CastSheet AirPlay entries', () {
    testWidgets(
      'iOS shows route picker and lyrics guide, disables both while Cast is connected, and updates indicators',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final bridge = FakeAirPlayBridge();
        final bench = CastBench(
          tester,
          airPlaySupported: true,
          airPlayBridge: bridge,
        );
        try {
          await _pumpHost(bench, showMiniPlayer: true);
          unawaited(bench.player.playQueue([song('a'), song('b')]));
          await bench.wait();

          await tester.tap(find.byKey(const Key('player_cast_btn')));
          await bench.wait();

          expect(
            find.byKey(const Key('cast_airplay_route_picker')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('cast_airplay_lyrics')), findsOneWidget);
          expect(find.text('Lyrics are not shown on the TV'), findsOneWidget);

          // Tap AirPlay & Bluetooth devices -> opens native route picker.
          await tester.tap(find.byKey(const Key('cast_airplay_route_picker')));
          await bench.wait();
          expect(bridge.routePickerCalls, 1);

          // Tap AirPlay lyrics -> opens guide sheet.
          await tester.tap(find.byKey(const Key('cast_airplay_lyrics')));
          await bench.wait();
          expect(
            find.byKey(const Key('airplay_lyrics_guide_sheet')),
            findsOneWidget,
          );
          await tester.tap(find.byKey(const Key('airplay_guide_close')));
          await bench.wait();

          // While external screen is active: subtitle, button, and mini player update.
          bridge.emit(
            const AirPlayDisplayStatus(
              externalScreenShowing: true,
              airPlayAudioActive: true,
            ),
          );
          await bench.wait();
          expect(find.text('Showing on TV'), findsOneWidget);
          expect(
            find.byKey(const Key('mini_player_airplay_lyrics')),
            findsOneWidget,
          );

          // Connect to Cast TV -> AirPlay items are disabled with disconnect hint.
          bridge.emit(const AirPlayDisplayStatus());
          await bench.wait();
          bench.tv.find([tvA]);
          await bench.wait();
          await tester.tap(find.byKey(ValueKey('cast_device_${tvA.id}')));
          await bench.wait();
          expect(bench.target, PlaybackTarget.cast);
          expect(
            find.text('Disconnect the TV first to use AirPlay.'),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('cast_airplay_route_picker')));
          await tester.tap(find.byKey(const Key('cast_airplay_lyrics')));
          await bench.wait();
          expect(bridge.routePickerCalls, 1);
          expect(
            find.byKey(const Key('airplay_lyrics_guide_sheet')),
            findsNothing,
          );

          await tester.pumpWidget(const SizedBox());
        } finally {
          bench.container.dispose();
          await tester.pump(const Duration(seconds: 1));
        }
      },
    );

    testWidgets('hides AirPlay entries when AirPlay is unsupported (Android)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final bench = CastBench(tester, airPlaySupported: false);
      try {
        await _pumpHost(bench);
        await tester.tap(find.byKey(const Key('player_cast_btn')));
        await bench.wait();
        expect(
          find.byKey(const Key('cast_airplay_route_picker')),
          findsNothing,
        );
        expect(find.byKey(const Key('cast_airplay_lyrics')), findsNothing);
        await tester.pumpWidget(const SizedBox());
      } finally {
        bench.container.dispose();
        await tester.pump(const Duration(seconds: 1));
      }
    });

    for (final (size, locale) in [
      (const Size(360, 640), const Locale('de')),
      (const Size(360, 640), const Locale('ar')),
      (const Size(360, 640), const Locale('ja')),
      (const Size(915, 412), const Locale('ru')),
      (const Size(915, 412), const Locale('ar')),
    ]) {
      testWidgets('AirPlay sheet and guide fit $size in $locale at 1.3x text', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final bridge = FakeAirPlayBridge();
        final bench = CastBench(
          tester,
          airPlaySupported: true,
          airPlayBridge: bridge,
        );
        try {
          await _pumpHost(bench, size: size, locale: locale, textScale: 1.3);
          await tester.tap(find.byKey(const Key('player_cast_btn')));
          await bench.wait();
          expect(tester.takeException(), isNull);

          final routeFinder = find.byKey(
            const Key('cast_airplay_route_picker'),
          );
          final lyricsFinder = find.byKey(const Key('cast_airplay_lyrics'));
          await tester.ensureVisible(routeFinder);
          await tester.ensureVisible(lyricsFinder);
          await bench.wait();
          expect(tester.getSize(routeFinder).height, greaterThanOrEqualTo(44));
          expect(tester.getSize(lyricsFinder).height, greaterThanOrEqualTo(44));

          await tester.tap(lyricsFinder);
          await bench.wait();
          expect(tester.takeException(), isNull);
          final closeFinder = find.byKey(const Key('airplay_guide_close'));
          await tester.ensureVisible(closeFinder);
          await bench.wait();
          expect(tester.getSize(closeFinder).height, greaterThanOrEqualTo(44));

          await tester.pumpWidget(const SizedBox());
        } finally {
          bench.container.dispose();
          await tester.pump(const Duration(seconds: 1));
        }
      });
    }
  });
}
