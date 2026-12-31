import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/painters/lyrics_line_painter.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/ambient_background.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/mini_player.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/video_surface_view.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_mini_player.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_focusable.dart';
import 'package:ytm_lyrics_ios/features/tv/presentation/widgets/tv_nav_rail.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _TestArtworkProvider extends ImageProvider<_TestArtworkProvider> {
  _TestArtworkProvider(this.id, this.completer);

  final String id;
  final Completer<ImageInfo> completer;

  @override
  Future<_TestArtworkProvider> obtainKey(ImageConfiguration configuration) =>
      Future<_TestArtworkProvider>.value(this);

  @override
  ImageStreamCompleter loadImage(
    _TestArtworkProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(completer.future);

  @override
  bool operator ==(Object other) =>
      other is _TestArtworkProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class _FixedPlayerController extends PlayerController {
  _FixedPlayerController(this._fixedState);

  final PlayerQueueState _fixedState;

  @override
  PlayerQueueState build() => _fixedState;
}

class _FixedStationController extends StationController {
  _FixedStationController(this._fixedState);

  final StationState _fixedState;

  @override
  StationState build() => _fixedState;
}

AmbientShaderPainter _ambientPainter(WidgetTester tester) {
  return tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((w) => w.painter)
      .whereType<AmbientShaderPainter>()
      .single;
}

Future<void> _loadShader(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
}

Future<void> _deliverArtwork(
  WidgetTester tester,
  Completer<ImageInfo> completer,
) async {
  final image = await tester.runAsync(
    () => createTestImage(width: 8, height: 8),
  );
  completer.complete(ImageInfo(image: image!.clone()));
  image.dispose();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 33));
  }
}

Future<int> _countFrames(WidgetTester tester, int steps) async {
  var frames = 0;
  SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 16, microseconds: 700));
  }
  return frames;
}

Widget _tvAmbientApp({
  ImageProvider? artwork,
  bool paused = false,
  bool lowPower = false,
  bool visible = true,
  List<Color> palette = const [Colors.red, Colors.blue, Colors.green],
}) {
  return MaterialApp(
    home: AmbientBackgroundWidget(
      palette: palette,
      artworkProvider: artwork,
      paused: paused,
      lowPowerMode: lowPower,
      visible: visible,
      preferStaticBake: true,
    ),
  );
}

LyricsDocument _wordSyncedDoc() => const LyricsDocument(
  videoId: 'tv_perf_song',
  title: 'Test Song',
  artist: 'Test Artist',
  source: LyricsProviderType.lrclib,
  syncLevel: LyricsSyncLevel.syllable,
  lines: [
    LyricsLine(
      index: 0,
      startMs: 0,
      endMs: 4000,
      text: 'Hello world',
      spans: [
        LyricsSpan(startMs: 0, endMs: 2000, text: 'Hello '),
        LyricsSpan(startMs: 2000, endMs: 4000, text: 'world'),
      ],
    ),
    LyricsLine(
      index: 1,
      startMs: 4000,
      endMs: 8000,
      text: 'Second line',
      spans: [],
    ),
  ],
);

void main() {
  group('A2: AmbientBackgroundWidget TV always-static bake', () {
    tearDown(() {
      AmbientBackgroundWidget.debugForceStaticBakeFailure = false;
    });

    testWidgets(
      'initial load, normal switch convergence, mid-first-fade interruption, rapid switch, removal, and dispose',
      (tester) async {
        tester.view.physicalSize = const Size(960, 540);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Initial load: palette-only baked frame starts fading from 0.0 -> 1.0
        // with fallback kept underneath while previousBakedFrame == null.
        await tester.pumpWidget(_tvAmbientApp());
        await _loadShader(tester);

        var painter = _ambientPainter(tester);
        expect(painter.preferStaticBake, isTrue);
        expect(painter.bakedFrame, isNotNull);
        expect(painter.bakedFrame!.width, 256);
        expect(painter.bakedFrame!.height, 144);
        expect(painter.previousBakedFrame, isNull);
        expect(painter.bakedMix, 0.0);
        expect(find.byType(DecoratedBox), findsOneWidget);

        // Mid-first-fade interruption (even at bakedMix == 0.0 right after initial
        // shader arrival): artwork arrives and creates an opaque composite
        // previousBakedFrame so fallback disappears cleanly without black flash.
        final initialPaletteBaked = painter.bakedFrame!;
        final artA = Completer<ImageInfo>();
        await tester.pumpWidget(
          _tvAmbientApp(artwork: _TestArtworkProvider('a', artA)),
        );
        await _deliverArtwork(tester, artA);

        painter = _ambientPainter(tester);
        expect(painter.previousBakedFrame, isNotNull);
        expect(painter.bakedFrame, isNotNull);
        expect(painter.bakedMix, 0.0);
        expect(find.byType(DecoratedBox), findsNothing);

        await _settle(tester);
        painter = _ambientPainter(tester);
        expect(painter.bakedMix, 1.0);
        expect(painter.previousBakedFrame, isNull);
        expect(initialPaletteBaked.debugDisposed, isTrue);
        expect(await _countFrames(tester, 60), 0);

        // Normal track switch: timer starts immediately after LayoutBuilder bake,
        // bakedMix reaches 1.0, and old bakedFrame is disposed.
        final bakedA = painter.bakedFrame!;
        final artB = Completer<ImageInfo>();
        await tester.pumpWidget(
          _tvAmbientApp(artwork: _TestArtworkProvider('b', artB)),
        );
        await _deliverArtwork(tester, artB);

        painter = _ambientPainter(tester);
        expect(painter.previousBakedFrame, same(bakedA));
        expect(painter.bakedMix, 0.0);

        await tester.pump(const Duration(milliseconds: 33));
        expect(_ambientPainter(tester).bakedMix, greaterThan(0.0));
        expect(_ambientPainter(tester).bakedMix, lessThan(1.0));

        // Rapid interruption mid-crossfade (0 < bakedMix < 1): composites
        // visible blend as previousBakedFrame and converges to latest only.
        final artC = Completer<ImageInfo>();
        await tester.pumpWidget(
          _tvAmbientApp(artwork: _TestArtworkProvider('c', artC)),
        );
        await _deliverArtwork(tester, artC);
        final latestC = _ambientPainter(tester).bakedFrame!;
        expect(_ambientPainter(tester).previousBakedFrame, isNotNull);

        await _settle(tester);
        painter = _ambientPainter(tester);
        expect(painter.bakedMix, 1.0);
        expect(painter.bakedFrame, same(latestC));
        expect(painter.previousBakedFrame, isNull);
        expect(bakedA.debugDisposed, isTrue);
        expect(await _countFrames(tester, 60), 0);

        // Artwork removal: crossfades to palette-only snapshot (textureWeight == 0).
        await tester.pumpWidget(_tvAmbientApp(artwork: null));
        painter = _ambientPainter(tester);
        expect(painter.textureWeight, 0.0);
        expect(painter.previousBakedFrame, same(latestC));
        expect(painter.bakedMix, 0.0);

        await _settle(tester);
        painter = _ambientPainter(tester);
        expect(painter.bakedMix, 1.0);
        expect(painter.previousBakedFrame, isNull);
        expect(latestC.debugDisposed, isTrue);
        final finalBaked = painter.bakedFrame!;

        // Unmount disposes all images with zero double-dispose assertions.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(finalBaked.debugDisposed, isTrue);
      },
    );

    testWidgets(
      'paused/lowPower palette change, visibility/background stop, resume and resize immediate swap, and failure guard',
      (tester) async {
        tester.view.physicalSize = const Size(960, 540);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Hidden while visible == false: no bake, 0 frames.
        await tester.pumpWidget(_tvAmbientApp(visible: false));
        await _loadShader(tester);
        expect(_ambientPainter(tester).bakedFrame, isNull);
        expect(await _countFrames(tester, 60), 0);

        // Becoming visible bakes and finishes fade.
        await tester.pumpWidget(_tvAmbientApp(visible: true));
        await _settle(tester);
        final first = _ambientPainter(tester).bakedFrame!;
        expect(_ambientPainter(tester).bakedMix, 1.0);

        // Paused palette-only change replaces immediately without crossfade.
        await tester.pumpWidget(
          _tvAmbientApp(
            paused: true,
            palette: const [Colors.orange, Colors.teal, Colors.indigo],
          ),
        );
        await tester.pump();
        final afterPalette = _ambientPainter(tester).bakedFrame!;
        expect(afterPalette, isNot(same(first)));
        expect(_ambientPainter(tester).bakedMix, 1.0);
        expect(_ambientPainter(tester).previousBakedFrame, isNull);
        expect(first.debugDisposed, isTrue);
        expect(await _countFrames(tester, 60), 0);

        // Resize / aspect-ratio change swaps immediately (no crossfade).
        tester.view.physicalSize = const Size(800, 600);
        await tester.pump();
        await tester.pump();
        final resized = _ambientPainter(tester).bakedFrame!;
        expect(resized.width, 256);
        expect(resized.height, 192);
        expect(_ambientPainter(tester).bakedMix, 1.0);
        expect(_ambientPainter(tester).previousBakedFrame, isNull);
        expect(afterPalette.debugDisposed, isTrue);

        // Background pause stops work; resume immediately re-bakes.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(await _countFrames(tester, 30), 0);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump();
        final resumed = _ambientPainter(tester).bakedFrame!;
        expect(resumed, isNot(same(resized)));
        expect(_ambientPainter(tester).bakedMix, 1.0);
        expect(_ambientPainter(tester).previousBakedFrame, isNull);
        expect(resized.debugDisposed, isTrue);

        // Simulated bake failure keeps existing bakedFrame (never drops to live
        // shader) and does not schedule retry frames.
        AmbientBackgroundWidget.debugForceStaticBakeFailure = true;
        await tester.pumpWidget(
          _tvAmbientApp(
            paused: true,
            palette: const [Colors.lime, Colors.purple, Colors.brown],
          ),
        );
        await tester.pump();
        expect(_ambientPainter(tester).bakedFrame, same(resumed));
        expect(await _countFrames(tester, 30), 0);
      },
    );
  });

  group('A3: LyricsView and LyricsLinePainter TV simplified rendering', () {
    testWidgets('simplifiedRendering omits ShaderMask and ImageFiltered', (
      tester,
    ) async {
      final pos = ValueNotifier<int>(1000);
      addTearDown(pos.dispose);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kAppLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LyricsView(
              document: _wordSyncedDoc(),
              positionMsListenable: pos,
              lowPowerMode: false,
              simplifiedRendering: true,
              textEffects: true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(ShaderMask), findsNothing);
      expect(find.byType(ImageFiltered), findsNothing);

      final painters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<LyricsLinePainter>()
          .toList();
      expect(painters, isNotEmpty);
      expect(painters.every((p) => p.simplifiedSweep), isTrue);

      // Non-TV keeps ShaderMask intact.
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kAppLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LyricsView(
              document: _wordSyncedDoc(),
              positionMsListenable: pos,
              lowPowerMode: false,
              simplifiedRendering: false,
              textEffects: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(ShaderMask), findsOneWidget);
    });

    test(
      'LyricsLinePainter simplifiedSweep paints mid-syllable and line fade',
      () {
        final doc = _wordSyncedDoc();
        final wordCache = LyricsLineLayoutCache(
          line: doc.lines[0],
          maxWidth: 400,
          fontSize: 28,
          textAlign: TextAlign.left,
          showTranslation: false,
          showTransliteration: false,
          baseAlpha: 0.32,
          enableGlow: false,
        );
        final lineCache = LyricsLineLayoutCache(
          line: doc.lines[1],
          maxWidth: 400,
          fontSize: 28,
          textAlign: TextAlign.left,
          showTranslation: false,
          showTransliteration: false,
          baseAlpha: 0.32,
          enableGlow: false,
        );

        for (final ms in [0, 1000, 2000, 3000, 4000]) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final painter = LyricsLinePainter(
            layoutCache: wordCache,
            isActiveLine: true,
            effectivePositionMs: ms,
            enableLift: false,
            simplifiedSweep: true,
          );
          painter.paint(canvas, Size(400, wordCache.totalHeight));
          recorder.endRecording().dispose();
        }

        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final linePainter = LyricsLinePainter(
          layoutCache: lineCache,
          isActiveLine: true,
          effectivePositionMs: 4100,
          simplifiedSweep: true,
        );
        linePainter.paint(canvas, Size(400, lineCache.totalHeight));
        recorder.endRecording().dispose();

        final normalPainter = LyricsLinePainter(
          layoutCache: wordCache,
          isActiveLine: true,
          effectivePositionMs: 1000,
          simplifiedSweep: false,
        );
        final simplifiedPainter = LyricsLinePainter(
          layoutCache: wordCache,
          isActiveLine: true,
          effectivePositionMs: 1000,
          simplifiedSweep: true,
        );
        expect(simplifiedPainter.shouldRepaint(normalPainter), isTrue);
      },
    );
  });

  group('A4: PositionSyncPolicy TV 30Hz throttling', () {
    test('throttles TV lyrics to 33ms while keeping non-TV native at 16ms', () {
      expect(
        PositionSyncPolicy.intervalFor(
          lyricsVisible: true,
          fullPlayerVisible: true,
          lowPowerMode: false,
          isWeb: false,
          isTvMode: true,
        ),
        const Duration(milliseconds: 33),
      );
      expect(
        PositionSyncPolicy.intervalFor(
          lyricsVisible: true,
          fullPlayerVisible: true,
          lowPowerMode: false,
          isWeb: false,
          isTvMode: false,
        ),
        const Duration(milliseconds: 16),
      );
    });
  });

  group('A5: TV UI shadows, animations, and thumbnail video suppression', () {
    testWidgets(
      'TvNavRail and TvFocusable omit animations and shadows even when lowPowerMode is false',
      (tester) async {
        final railGroup = FocusNode();
        final focusNode = FocusNode();
        final destNodes = <TvRailDestination, FocusNode>{
          for (final d in TvRailDestination.values) d: FocusNode(),
        };
        addTearDown(() {
          railGroup.dispose();
          focusNode.dispose();
          for (final node in destNodes.values) {
            node.dispose();
          }
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isTvModeProvider.overrideWithValue(true),
              tvNavRailExpandedProvider.overrideWith(_AlwaysExpandedRail.new),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              packageInfoProvider.overrideWith(
                (_) async => PackageInfo(
                  appName: 'Kotone',
                  packageName: 'io.github.hisame1119.ytm_lyrics',
                  version: '0.2.4',
                  buildNumber: '711',
                ),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Row(
                  children: [
                    TvNavRail(
                      activeTabIndex: 0,
                      onSelectTab: (_) {},
                      onOpenSettings: () {},
                      onMoveFocusToContent: () {},
                      railFocusGroupNode: railGroup,
                      destinationFocusNodes: destNodes,
                    ),
                    TvFocusable(
                      focusNode: focusNode,
                      autofocus: true,
                      onPressed: () {},
                      child: const Text('Focus Target'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final railContainer = tester.widget<AnimatedContainer>(
          find.byKey(const Key('tv_nav_rail')),
        );
        expect(railContainer.duration, Duration.zero);
        expect((railContainer.decoration! as BoxDecoration).boxShadow, isNull);

        final focusableContainer = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byType(TvFocusable).last,
            matching: find.byType(AnimatedContainer),
          ),
        );
        expect(focusableContainer.duration, Duration.zero);
        expect(
          (focusableContainer.decoration! as BoxDecoration).boxShadow,
          isNull,
        );
        expect(
          find.descendant(
            of: find.byType(TvFocusable).last,
            matching: find.byType(AnimatedScale),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'MiniPlayer and StationMiniPlayer disable shadows on TV and preserve defaults on non-TV',
      (tester) async {
        const song = YtmTrack(
          videoId: 'song_1',
          title: 'Song Title',
          artist: 'Artist',
          durationSeconds: 180,
        );
        const station = YtmTrack(
          videoId: 'station_1',
          title: 'Station Title',
          artist: 'Station Channel',
          liveKind: YtmLiveKind.station,
        );

        Future<void> pumpBoth({required bool tv}) async {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                isTvModeProvider.overrideWithValue(tv),
                audioBackendProvider.overrideWithValue(MockAudioBackend()),
                playerControllerProvider.overrideWith(
                  () => _FixedPlayerController(
                    const PlayerQueueState(
                      queue: [song],
                      currentIndex: 0,
                      status: PlayerPlaybackStatus.playing,
                    ),
                  ),
                ),
                stationControllerProvider.overrideWith(
                  () => _FixedStationController(
                    const StationState(
                      items: [station],
                      loadedVideoId: 'station_1',
                      status: StationPlaybackStatus.playing,
                    ),
                  ),
                ),
                playbackOwnerProvider.overrideWith(
                  () => _FixedPlaybackOwner(PlaybackOwner.station),
                ),
              ],
              child: const MaterialApp(
                localizationsDelegates: kAppLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: Column(children: [MiniPlayer(), StationMiniPlayer()]),
                ),
              ),
            ),
          );
          await tester.pump();
        }

        await pumpBoth(tv: true);
        final tvSurfaces = tester
            .widgetList<FrostedGlassSurface>(find.byType(FrostedGlassSurface))
            .toList();
        expect(tvSurfaces, hasLength(2));
        expect(tvSurfaces[0].boxShadow, isEmpty);
        expect(tvSurfaces[1].boxShadow, isEmpty);

        await pumpBoth(tv: false);
        final phoneSurfaces = tester
            .widgetList<FrostedGlassSurface>(find.byType(FrostedGlassSurface))
            .toList();
        expect(phoneSurfaces, hasLength(2));
        expect(phoneSurfaces[0].boxShadow, isNull);
        expect(phoneSurfaces[1].boxShadow, isNull);
      },
    );

    test('videoThumbnailEnabledProvider returns false on TV and true on non-TV during video playback', () {
      const videoState = PlayerQueueState(
        status: PlayerPlaybackStatus.playing,
        activeMediaMode: PlayerMediaMode.video,
        isUsingVideoBackend: true,
      );

      final tvContainer = ProviderContainer(
        overrides: [
          isTvModeProvider.overrideWithValue(true),
          playerControllerProvider.overrideWith(
            () => _FixedPlayerController(videoState),
          ),
          lyricsSettingsProvider.overrideWith(_LowPowerOffLyricsNotifier.new),
        ],
      );
      addTearDown(tvContainer.dispose);
      expect(tvContainer.read(videoThumbnailEnabledProvider), isFalse);

      final phoneContainer = ProviderContainer(
        overrides: [
          isTvModeProvider.overrideWithValue(false),
          playerControllerProvider.overrideWith(
            () => _FixedPlayerController(videoState),
          ),
          lyricsSettingsProvider.overrideWith(_LowPowerOffLyricsNotifier.new),
        ],
      );
      addTearDown(phoneContainer.dispose);
      expect(phoneContainer.read(videoThumbnailEnabledProvider), isTrue);
    });
  });

  group('A6: TV ImageCache memory cap', () {
    test('configureTvImageCache applies 32 MiB and 150-entry caps', () {
      final cache = ImageCache();
      configureTvImageCache(cache);
      expect(cache.maximumSizeBytes, kTvImageCacheMaxBytes);
      expect(cache.maximumSizeBytes, 32 * 1024 * 1024);
      expect(cache.maximumSize, kTvImageCacheMaxCount);
      expect(cache.maximumSize, 150);
    });
  });
}

class _AlwaysExpandedRail extends TvNavRailExpandedNotifier {
  @override
  bool build() => true;
}

class _FixedPlaybackOwner extends PlaybackOwnerNotifier {
  _FixedPlaybackOwner(this._owner);

  final PlaybackOwner _owner;

  @override
  PlaybackOwner build() => _owner;
}

class _LowPowerOffLyricsNotifier extends LyricsSettingsNotifier {
  @override
  LyricsSettingsState build() => const LyricsSettingsState(lowPowerMode: false);
}
