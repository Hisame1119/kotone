import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_layout.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/ambient_background.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _WordSyncedLyricsProvider implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.lrclib;

  @override
  String get displayName => 'TestSynced';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      source: LyricsProviderType.lrclib,
      syncLevel: LyricsSyncLevel.syllable,
      lines: [
        for (var i = 0; i < 30; i++)
          LyricsLine(
            index: i,
            startMs: i * 4000,
            endMs: i * 4000 + 3600,
            text: 'Line $i word one word two',
            spans: [
              LyricsSpan(
                text: 'Line $i',
                startMs: i * 4000,
                endMs: i * 4000 + 1200,
                hasTrailingSpace: true,
              ),
              LyricsSpan(
                text: 'word one',
                startMs: i * 4000 + 1200,
                endMs: i * 4000 + 2400,
                hasTrailingSpace: true,
              ),
              LyricsSpan(
                text: 'word two',
                startMs: i * 4000 + 2400,
                endMs: i * 4000 + 3600,
              ),
            ],
          ),
      ],
    );
  }
}

class _LoadTestApi
    implements YtmApiClient, YtmPairingApi, YtmVideoStreamApi, YtmPlaylistApi {
  _LoadTestApi({this.pairedVideo = false});

  final bool pairedVideo;
  final List<({double start, double end})> watchtimeReports = [];
  int historyStartCount = 0;

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async {
    if (!pairedVideo) return YtmTrackPairing.songOnly(track);
    return YtmTrackPairing.paired(
      songTrack: track,
      videoTrack: track.copyWith(
        videoId: 'mv_${track.videoId}',
        itemType: YtmItemType.video,
        musicVideoType: YtmMusicVideoType.omv,
      ),
      videoOffsetMs: 0,
      fromOfficialCounterpart: true,
    );
  }

  @override
  void clearPairingCache() {}

  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://video.example/$videoId.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 1500000,
    durationSeconds: 180,
    durationMs: 180000,
    isHls: true,
    hasVideo: true,
    videoWidth: 1280,
    videoHeight: 720,
  );

  @override
  Future<YtmStreamInfo?> resolveLiveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://audio.example/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 180,
    durationMs: 180000,
  );

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(queue: []);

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
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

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
  }) async => const YtmArtistPage(name: '');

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
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    historyStartCount++;
    return YtmPlaybackHistorySession(
      cpn: 'cpn_test',
      credentials: YtmAuthCredentials(
        rawCookie: 'SAPISID=test',
        sapisid: 'test',
        savedAt: DateTime.utc(2026, 12, 26),
      ),
      watchtimeUrl: 'https://example.com/watchtime',
    );
  }

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async {
    watchtimeReports.add((start: startSeconds, end: endSeconds));
    return true;
  }

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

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
  }) async => const YtmLibraryPage();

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
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<List<YtmPlaylistOption>> fetchAddToPlaylistOptions(
    String videoId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<String> createPlaylist({
    required String title,
    String description = '',
    YtmPlaylistPrivacy privacy = YtmPlaylistPrivacy.private,
    List<String> videoIds = const [],
    CancelToken? cancelToken,
  }) async => 'PL_NEW';

  @override
  Future<String?> addToPlaylist(
    String playlistId,
    String videoId, {
    bool allowDuplicate = false,
    CancelToken? cancelToken,
  }) async => 'set_1';

  @override
  Future<void> removeFromPlaylist(
    String playlistId, {
    required String videoId,
    required String setVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> movePlaylistItem(
    String playlistId, {
    required String setVideoId,
    String? beforeSetVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> editPlaylistDetails(
    String playlistId, {
    String? title,
    String? description,
    YtmPlaylistPrivacy? privacy,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> deletePlaylist(
    String playlistId, {
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  }) async => const YtmPlaylistSuggestions(tracks: []);
}

class _SignedInAuth extends AuthController {
  @override
  YtmAuthState build() => YtmAuthState(
    credentials: YtmAuthCredentials(
      rawCookie: 'SAPISID=test',
      sapisid: 'test',
      savedAt: DateTime.utc(2026, 12, 26),
    ),
    isLoading: false,
  );
}

class _FrameCounter {
  static bool _registered = false;
  static int _totalFrames = 0;

  static void _ensureRegistered() {
    if (_registered) return;
    _registered = true;
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      _totalFrames++;
    });
  }

  static Future<({int frames, int fullScreenRebuilds, int totalRebuilds})>
  measure(
    WidgetTester tester, {
    required int steps,
    Duration step = const Duration(milliseconds: 16, microseconds: 700),
    void Function(int stepIndex, int elapsedMs)? onStep,
  }) async {
    _ensureRegistered();
    var fullScreenRebuilds = 0;
    var totalRebuilds = 0;
    final prevCallback = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
      totalRebuilds++;
      if (e.widget is FullScreenPlayerScreen) {
        fullScreenRebuilds++;
      }
      prevCallback?.call(e, builtOnce);
    };
    final startFrames = _totalFrames;
    try {
      for (var i = 0; i < steps; i++) {
        final elapsedMs = ((i + 1) * step.inMicroseconds) ~/ 1000;
        onStep?.call(i, elapsedMs);
        await tester.pump(step);
      }
    } finally {
      debugOnRebuildDirtyWidget = prevCallback;
    }
    return (
      frames: _totalFrames - startFrames,
      fullScreenRebuilds: fullScreenRebuilds,
      totalRebuilds: totalRebuilds,
    );
  }
}

class _TestHarness {
  _TestHarness({
    required this.container,
    required this.audio,
    required this.video,
    required this.api,
  });

  final ProviderContainer container;
  final MockAudioBackend audio;
  final MockVideoBackend video;
  final _LoadTestApi api;
}

const _shortTrack = YtmTrack(
  videoId: 'song_1',
  title: 'Short',
  artist: 'Artist',
  durationSeconds: 180,
  itemType: YtmItemType.song,
  musicVideoType: YtmMusicVideoType.atv,
);

const _secondTrack = YtmTrack(
  videoId: 'song_2',
  title: 'Second',
  artist: 'Artist',
  durationSeconds: 180,
  itemType: YtmItemType.song,
  musicVideoType: YtmMusicVideoType.atv,
);

Future<_TestHarness> _mountFullPlayer(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool lowPower = false,
  bool pairedVideo = false,
  double overlayProgress = 1.0,
  int startPositionMs = 10000,
  bool withLyrics = true,
  int Function()? notifierNowMs,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final audio = MockAudioBackend();
  final video = MockVideoBackend();
  addTearDown(() async {
    await audio.dispose();
    await video.dispose();
  });

  final api = _LoadTestApi(pairedVideo: pairedVideo);
  final container = ProviderContainer(
    overrides: [
      ytmInnerTubeClientProvider.overrideWithValue(api),
      audioBackendProvider.overrideWithValue(audio),
      videoBackendProvider.overrideWithValue(video),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      onlineCheckerProvider.overrideWithValue(() async => true),
      authControllerProvider.overrideWith(_SignedInAuth.new),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(
          providers: withLyrics ? [_WordSyncedLyricsProvider()] : const [],
        ),
      ),
      if (lowPower) effectiveLowPowerProvider.overrideWithValue(true),
      if (notifierNowMs != null)
        playerPositionNotifierProvider.overrideWith((ref) {
          final notifier = PlayerPositionNotifier(nowMs: notifierNowMs);
          ref.onDispose(notifier.dispose);
          return notifier;
        }),
    ],
  );
  addTearDown(container.dispose);

  await container
      .read(playerControllerProvider.notifier)
      .playTrack(
        _shortTrack,
        queue: const [_shortTrack, _secondTrack],
        startPositionMs: startPositionMs,
      );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('en'),
        theme: buildYtmDarkTheme(),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: Scaffold(
            body: FullScreenPlayerScreen(overlayProgress: overlayProgress),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 24));
  }
  return _TestHarness(
    container: container,
    audio: audio,
    video: video,
    api: api,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLayout.debugOverrideCanLockOrientation = null;
    AppLayout.debugOverrideDisplayShortSide = null;
  });

  group('FullScreenPlayerScreen playback frame & rebuild limits (#238)', () {
    testWidgets(
      'artwork playback stays at <= ~30fps and does not rebuild FullScreenPlayerScreen on position ticks',
      (tester) async {
        final h = await _mountFullPlayer(tester);
        var posMs = 10000;
        final result = await _FrameCounter.measure(
          tester,
          steps: 240, // 4.0s at 60Hz
          onStep: (i, elapsedMs) {
            // Simulate backend reporting every ~200ms while advancing playback clock.
            posMs = 10000 + elapsedMs;
            if ((i + 1) % 12 == 0) {
              h.audio.simulatePosition(posMs);
            }
          },
        );
        // <= ~30 fps over 4 seconds (<= 125 frames vs ~187 before), while ambient animates (> 80).
        expect(result.frames, lessThanOrEqualTo(125));
        expect(result.frames, greaterThan(80));
        expect(result.fullScreenRebuilds, 0);
        // Seek bar still receives updated position via PlayerPositionNotifier.
        expect(
          h.container.read(playerPositionNotifierProvider).value,
          greaterThan(13000),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'phones keep the ambient background still and only sync position at ~4Hz',
      (tester) async {
        final h = await _mountFullPlayer(tester);
        final result = await _FrameCounter.measure(
          tester,
          steps: 240, // 4s
          onStep: (i, elapsedMs) {
            if ((i + 1) % 12 == 0) {
              h.audio.simulatePosition(10000 + elapsedMs);
            }
          },
        );
        expect(result.frames, lessThanOrEqualTo(22));
        expect(result.frames, greaterThanOrEqualTo(10));
        expect(result.fullScreenRebuilds, 0);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'half-expanded queue stays at <= ~30fps and full-expanded queue drops to ~4fps',
      (tester) async {
        final h = await _mountFullPlayer(tester);

        // Open queue drawer (mobile opens half-expanded v = 0.5) and let spring settle.
        await tester.tap(find.byKey(const Key('player_queue_btn')));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }

        final halfResult = await _FrameCounter.measure(
          tester,
          steps: 240, // 4s
          onStep: (i, elapsedMs) {
            if ((i + 1) % 12 == 0) {
              h.audio.simulatePosition(10000 + elapsedMs);
            }
          },
        );
        expect(halfResult.frames, lessThanOrEqualTo(125));
        expect(halfResult.frames, greaterThan(80));
        expect(halfResult.fullScreenRebuilds, 0);

        // Drag the queue sheet header up to full expansion (v = 1.0, drawerFull == true).
        final queueTabFinder = find.byKey(const Key('drawer_tab_queue_btn'));
        expect(queueTabFinder, findsOneWidget);
        await tester.fling(queueTabFinder, const Offset(0, -400), 1200);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }

        final fullResult = await _FrameCounter.measure(
          tester,
          steps: 240, // 4s
          onStep: (i, elapsedMs) {
            if ((i + 1) % 12 == 0) {
              h.audio.simulatePosition(15000 + elapsedMs);
            }
          },
        );
        // Ambient paused at drawerFull; only seek bar updates at ~4 Hz (<= 22 frames / 4s).
        expect(fullResult.frames, lessThanOrEqualTo(22));
        expect(fullResult.frames, greaterThanOrEqualTo(10));
        expect(fullResult.fullScreenRebuilds, 0);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'low-power mode artwork drops to ~4fps with zero screen rebuilds',
      (tester) async {
        final h = await _mountFullPlayer(tester, lowPower: true);
        final result = await _FrameCounter.measure(
          tester,
          steps: 240, // 4s
          onStep: (i, elapsedMs) {
            if ((i + 1) % 12 == 0) {
              h.audio.simulatePosition(10000 + elapsedMs);
            }
          },
        );
        expect(result.frames, lessThanOrEqualTo(22));
        expect(result.frames, greaterThanOrEqualTo(10));
        expect(result.fullScreenRebuilds, 0);
      },
    );

    testWidgets(
      'full-expanded lyrics keeps 16ms (~60Hz) normal and 33ms (~30Hz) low-power update rates',
      (tester) async {
        final h = await _mountFullPlayer(tester, startPositionMs: 0);
        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(find.byType(LyricsView), findsOneWidget);

        final notifier = h.container.read(playerPositionNotifierProvider);
        expect(notifier.minInterval, PositionSyncPolicy.lyricsInterval);

        var posNotifications = 0;
        void onPos() => posNotifications++;
        notifier.addListener(onPos);
        addTearDown(() => notifier.removeListener(onPos));

        final result = await _FrameCounter.measure(
          tester,
          steps: 120, // 2s at 60Hz
          onStep: (i, elapsedMs) {
            // Advance audio position continuously as native playback does.
            h.audio.simulatePosition(elapsedMs);
          },
        );
        // ~60 Hz position updates for word-synced lyrics, zero whole-screen rebuilds.
        expect(posNotifications, greaterThanOrEqualTo(100));
        expect(result.fullScreenRebuilds, 0);
        expect(notifier.value, greaterThan(1800));
      },
    );

    testWidgets('low-power lyrics keeps 33ms (~30Hz) update rate', (
      tester,
    ) async {
      final h = await _mountFullPlayer(
        tester,
        lowPower: true,
        startPositionMs: 0,
      );
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final notifier = h.container.read(playerPositionNotifierProvider);
      expect(notifier.minInterval, PositionSyncPolicy.lyricsLowPowerInterval);

      var posNotifications = 0;
      void onPos() => posNotifications++;
      notifier.addListener(onPos);
      addTearDown(() => notifier.removeListener(onPos));

      await _FrameCounter.measure(
        tester,
        steps: 120, // 2s
        onStep: (i, elapsedMs) {
          h.audio.simulatePosition(elapsedMs);
        },
      );
      expect(posNotifications, inInclusiveRange(45, 70));
    });

    testWidgets(
      'half-expanded lyrics (video mode) keeps 16ms lyrics sync while throttling external ambient tick to ~30Hz',
      (tester) async {
        final h = await _mountFullPlayer(
          tester,
          pairedVideo: true,
          startPositionMs: 0,
        );
        // Switch to video mode so lyrics drawer opens half-expanded (v = 0.5).
        unawaited(
          h.container
              .read(playerControllerProvider.notifier)
              .setMediaMode(PlayerMediaMode.video),
        );
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }

        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }

        final notifier = h.container.read(playerPositionNotifierProvider);
        expect(notifier.minInterval, PositionSyncPolicy.lyricsInterval);

        // AmbientBackgroundWidget uses externalTickMs in FullScreenPlayerScreen.
        final ambient = tester.widget<AmbientBackgroundWidget>(
          find.byType(AmbientBackgroundWidget),
        );
        expect(ambient.externalTickMs, isNotNull);

        var posNotifications = 0;
        void onPos() => posNotifications++;
        notifier.addListener(onPos);
        addTearDown(() => notifier.removeListener(onPos));

        final result = await _FrameCounter.measure(
          tester,
          steps: 120, // 2s
          onStep: (i, elapsedMs) {
            h.video.simulatePosition(elapsedMs);
          },
        );
        expect(posNotifications, greaterThanOrEqualTo(100));
        expect(result.fullScreenRebuilds, 0);
      },
    );

    testWidgets(
      'drawer boundary transitions reconfigure clock between artwork, lyrics, and full queue',
      (tester) async {
        final h = await _mountFullPlayer(tester, startPositionMs: 5000);
        final notifier = h.container.read(playerPositionNotifierProvider);
        expect(notifier.minInterval, PositionSyncPolicy.playerInterval);
        expect(notifier.hasExternalClock, isTrue);

        // Open lyrics (crosses v >= 0.48) -> immediately switches to 16ms and syncs position.
        h.audio.simulatePosition(9200);
        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(notifier.minInterval, PositionSyncPolicy.lyricsInterval);
        expect(notifier.value, 9200);

        // Switch tab to queue while still full-expanded -> drops back to 250ms.
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(notifier.minInterval, PositionSyncPolicy.playerInterval);
      },
    );

    testWidgets(
      'wide layout stays at <= ~30fps on artwork, 16ms on lyrics, and zero rebuilds on position ticks',
      (tester) async {
        AppLayout.debugOverrideCanLockOrientation = false;
        AppLayout.debugOverrideDisplayShortSide = 768;
        final h = await _mountFullPlayer(
          tester,
          size: const Size(1024, 768),
          startPositionMs: 10000,
        );
        final notifier = h.container.read(playerPositionNotifierProvider);
        expect(notifier.minInterval, PositionSyncPolicy.playerInterval);

        final artResult = await _FrameCounter.measure(
          tester,
          steps: 240,
          onStep: (i, elapsedMs) {
            if ((i + 1) % 12 == 0) {
              h.audio.simulatePosition(10000 + elapsedMs);
            }
          },
        );
        expect(artResult.frames, lessThanOrEqualTo(125));
        expect(artResult.fullScreenRebuilds, 0);

        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(notifier.minInterval, PositionSyncPolicy.lyricsInterval);
      },
    );

    testWidgets(
      'paused and backgrounded states schedule 0 frames and release external clock',
      (tester) async {
        final h = await _mountFullPlayer(tester);
        final notifier = h.container.read(playerPositionNotifierProvider);
        expect(notifier.hasExternalClock, isTrue);

        // Pause playback and let pause/artwork scale transitions settle -> 0 frames.
        await h.container
            .read(playerControllerProvider.notifier)
            .togglePlayPause();
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(notifier.hasExternalClock, isFalse);
        final pausedResult = await _FrameCounter.measure(tester, steps: 120);
        expect(pausedResult.frames, 0);

        // Resume, let resume transition settle, then background app -> 0 frames.
        await h.container
            .read(playerControllerProvider.notifier)
            .togglePlayPause();
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(notifier.hasExternalClock, isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(notifier.hasExternalClock, isFalse);
        final bgResult = await _FrameCounter.measure(tester, steps: 120);
        expect(bgResult.frames, 0);

        // Restore resumed for tearDown cleanliness.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      },
    );

    testWidgets(
      'hidden mount (overlayProgress: 0.0) does not claim external clock and lets backend stream update notifier',
      (tester) async {
        var fakeNowMs = 0;
        final h = await _mountFullPlayer(
          tester,
          overlayProgress: 0.0,
          startPositionMs: 1000,
          notifierNowMs: () => fakeNowMs,
        );
        final notifier = h.container.read(playerPositionNotifierProvider);
        expect(notifier.hasExternalClock, isFalse);
        expect(notifier.minInterval, PositionSyncPolicy.miniInterval);

        final hiddenResult = await _FrameCounter.measure(tester, steps: 60);
        expect(hiddenResult.frames, 0);

        // Non-jump backend position progress still flows to MiniPlayer via notifier.
        fakeNowMs += 300;
        h.audio.simulatePosition(1300);
        await tester.pump();
        expect(notifier.value, 1300);
      },
    );

    testWidgets(
      'foreign external clock owner is never overwritten and station ownership releases clock',
      (tester) async {
        final h = await _mountFullPlayer(tester, overlayProgress: 0.0);
        final notifier = h.container.read(playerPositionNotifierProvider);
        final foreignOwner = Object();
        expect(
          notifier.claimExternalClock(
            foreignOwner,
            minInterval: PositionSyncPolicy.lyricsInterval,
          ),
          isTrue,
        );

        // Mounting visible FullScreenPlayerScreen must not steal foreignOwner's clock.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: h.container,
            child: MaterialApp(
              locale: const Locale('en'),
              theme: buildYtmDarkTheme(),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const MediaQuery(
                data: MediaQueryData(size: Size(390, 844)),
                child: Scaffold(
                  body: FullScreenPlayerScreen(overlayProgress: 1.0),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(notifier.isExternalClockOwnedBy(foreignOwner), isTrue);
        expect(notifier.minInterval, PositionSyncPolicy.lyricsInterval);

        // Releasing foreignOwner allows FullScreenPlayerScreen to claim on next sync.
        notifier.releaseExternalClock(foreignOwner);
        await h.container
            .read(playerControllerProvider.notifier)
            .togglePlayPause();
        await h.container
            .read(playerControllerProvider.notifier)
            .togglePlayPause();
        await tester.pump();
        expect(notifier.hasExternalClock, isTrue);
        expect(notifier.isExternalClockOwnedBy(foreignOwner), isFalse);

        // Station taking ownership stops playback & releases external clock.
        await h.container
            .read(playerControllerProvider.notifier)
            .suspendForStation();
        h.container
            .read(playbackOwnerProvider.notifier)
            .set(PlaybackOwner.station);
        await tester.pump();
        expect(notifier.hasExternalClock, isFalse);
      },
    );

    testWidgets(
      'seek bar, history reporting, sleep timer, and discrete transitions preserve positions',
      (tester) async {
        final h = await _mountFullPlayer(tester, startPositionMs: 12000);
        final controller = h.container.read(playerControllerProvider.notifier);
        final notifier = h.container.read(playerPositionNotifierProvider);

        // Seek updates notifier and discrete state.positionMs immediately.
        await controller.seekToMs(25000);
        await tester.pump();
        expect(notifier.value, 25000);
        expect(h.container.read(playerControllerProvider).positionMs, 25000);

        // History watchtime flushes after 30s interval even without writing state.positionMs.
        h.audio.simulatePosition(26000);
        h.audio.simulatePosition(57000);
        await tester.pump();
        expect(h.api.watchtimeReports, isNotEmpty);
        expect(h.api.watchtimeReports.last.end, closeTo(57.0, 0.5));

        // Sleep timer still pauses playback when fired.
        controller.setSleepTimer(const Duration(seconds: 1));
        expect(
          h.container.read(playerControllerProvider).hasSleepTimer,
          isTrue,
        );
        await tester.pump(const Duration(seconds: 2));
        expect(h.container.read(playerControllerProvider).isPlaying, isFalse);
        // Discrete pause syncs latest position into state.positionMs.
        expect(h.container.read(playerControllerProvider).positionMs, 57000);

        // Resume, advance position, then suspendForStation -> preserves non-zero position.
        await controller.togglePlayPause();
        await tester.pump();
        h.audio.simulatePosition(64000);
        await controller.suspendForStation();
        expect(h.container.read(playerControllerProvider).positionMs, 64000);
        expect(notifier.value, 64000);

        // Clear queue resets position to 0.
        await controller.clearQueueAndStop();
        expect(h.container.read(playerControllerProvider).positionMs, 0);
        expect(notifier.value, 0);
      },
    );
  });
}
