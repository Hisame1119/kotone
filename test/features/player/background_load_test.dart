import 'package:dio/dio.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

/// Answers only what playback needs; every other call fails like a network
/// error, which the callers already tolerate.
class _FakeApi implements YtmApiClient {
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
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('not available: ${invocation.memberName}');
}

class _WordLyricsProvider implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async => LyricsDocument(
    videoId: query.videoId,
    title: query.title,
    artist: query.artist,
    syncLevel: LyricsSyncLevel.syllable,
    source: LyricsProviderType.unison,
    lines: [
      for (var i = 0; i < 45; i++)
        LyricsLine(
          index: i,
          startMs: i * 4000,
          endMs: (i + 1) * 4000,
          text: 'every word of line $i moves',
          spans: [
            for (final (w, word) in [
              'every ',
              'word ',
              'of ',
              'line $i ',
              'moves',
            ].indexed)
              LyricsSpan(
                text: word,
                startMs: i * 4000 + w * 800,
                endMs: i * 4000 + (w + 1) * 800,
              ),
          ],
        ),
    ],
  );
}

class _SignedOutAuth extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState(isLoading: false);
}

/// Counts position reads. Without any screen, only the end-of-track watch
/// reads the position periodically.
class _CountingAudioBackend extends MockAudioBackend {
  int positionReads = 0;

  @override
  int get currentPositionMs {
    positionReads++;
    return super.currentPositionMs;
  }
}

/// Reports its position every 200 ms but answers reads with the time in
/// between filled in, like the real audio engine.
class _InterpolatingAudioBackend extends MockAudioBackend {
  int sinceReportMs = 0;

  void advanceFrame(int frame) {
    if (status != PlayerPlaybackStatus.playing) return;
    if (frame % 12 == 0) {
      sinceReportMs = 0;
      simulateAdvanceByRealMs(200);
    } else {
      sinceReportMs = (frame % 12) * 1000 ~/ 60;
    }
  }

  @override
  int get currentPositionMs => super.currentPositionMs + sinceReportMs;
}

ProviderContainer _container(
  MockAudioBackend audio,
  MockVideoBackend video, {
  int Function()? nowMs,
}) => ProviderContainer(
  overrides: [
    if (nowMs != null)
      playerPositionNotifierProvider.overrideWith((ref) {
        final notifier = PlayerPositionNotifier(nowMs: nowMs);
        ref.onDispose(notifier.dispose);
        return notifier;
      }),
    ytmInnerTubeClientProvider.overrideWithValue(_FakeApi()),
    audioBackendProvider.overrideWithValue(audio),
    videoBackendProvider.overrideWithValue(video),
    offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
    authControllerProvider.overrideWith(_SignedOutAuth.new),
    lyricsRepositoryProvider.overrideWithValue(
      LyricsRepository(providers: [_WordLyricsProvider()]),
    ),
  ],
);

const _track = YtmTrack(
  videoId: 'load_00001',
  title: 'A title that is far too long to fit in the player header at 390 px',
  artist: 'Artist',
  durationSeconds: 180,
  itemType: YtmItemType.song,
  musicVideoType: YtmMusicVideoType.atv,
);

int _frames = 0;
bool _frameCounterInstalled = false;

/// Persistent callbacks cannot be removed, so one counter serves the file.
void _installFrameCounter() {
  if (_frameCounterInstalled) return;
  _frameCounterInstalled = true;
  SchedulerBinding.instance.addPersistentFrameCallback((_) => _frames++);
}

typedef _Load = ({int frames, int builds, int notifications});

/// Runs [seconds] of 60 Hz time while the backend reports its position every
/// 200 ms like the real audio engine, and counts the work done.
Future<_Load> _measure(
  WidgetTester tester,
  ProviderContainer container,
  _InterpolatingAudioBackend audio, {
  int seconds = 4,
}) async {
  _installFrameCounter();
  final position = container.read(playerPositionNotifierProvider);
  var notifications = 0;
  void onPosition() => notifications++;
  position.addListener(onPosition);
  var builds = 0;
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (_, _) => builds++;
  final startFrames = _frames;
  try {
    for (var i = 0; i < seconds * 60; i++) {
      audio.advanceFrame(i);
      await tester.pump(const Duration(microseconds: 16667));
    }
  } finally {
    debugOnRebuildDirtyWidget = previous;
    position.removeListener(onPosition);
  }
  return (
    frames: _frames - startFrames,
    builds: builds,
    notifications: notifications,
  );
}

Future<(ProviderContainer, _InterpolatingAudioBackend)> _pumpPlayer(
  WidgetTester tester, {
  int? drawerTab,
  YtmTrack track = _track,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final audio = _InterpolatingAudioBackend();
  final video = MockVideoBackend();
  final container = _container(
    audio,
    video,
    nowMs: () => tester.binding.clock.now().millisecondsSinceEpoch,
  );
  addTearDown(() async {
    container.dispose();
    await audio.dispose();
    await video.dispose();
  });
  await container
      .read(playerControllerProvider.notifier)
      .playTrack(track, queue: [track]);
  if (drawerTab != null) {
    container
        .read(playerOverlayControllerProvider)
        .expand(openDrawerTab: drawerTab);
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildYtmDarkTheme(),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: FullScreenPlayerScreen()),
      ),
    ),
  );
  for (var i = 0; i < 90; i++) {
    await tester.pump(const Duration(milliseconds: 17));
  }
  expect(container.read(playerControllerProvider).isPlaying, isTrue);
  return (container, audio);
}

void _setLifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

const _toBackground = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _toForeground = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // The title fits, so the title roll does not add frames of its own.
  final track = _track.copyWith(title: 'Short');
  for (final (name, tab) in [
    ('artwork', null),
    ('lyrics', PlayerArtworkLayout.drawerLyricsPage),
    ('queue', PlayerArtworkLayout.drawerQueuePage),
  ]) {
    testWidgets('$name: no frames in the background or while paused', (
      tester,
    ) async {
      final (container, audio) = await _pumpPlayer(
        tester,
        drawerTab: tab,
        track: track,
      );
      expect((await _measure(tester, container, audio)).frames, greaterThan(0));

      _setLifecycle(tester, _toBackground);
      await tester.pump();
      final background = await _measure(tester, container, audio);
      expect(background.frames, 0);
      expect(background.builds, 0);

      _setLifecycle(tester, _toForeground);
      await tester.pump();
      expect((await _measure(tester, container, audio)).frames, greaterThan(0));

      await container.read(playerControllerProvider.notifier).togglePlayPause();
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 17));
      }
      final paused = await _measure(tester, container, audio);
      expect(paused.frames, 0);
      expect(paused.builds, 0);
      expect(paused.notifications, 0);
    });
  }

  test(
    'end-of-track watch runs only while playing, also in the background',
    () async {
      final audio = _CountingAudioBackend();
      final video = MockVideoBackend();
      final container = _container(audio, video);
      addTearDown(() async {
        container.dispose();
        await audio.dispose();
        await video.dispose();
      });
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playTrack(_track, queue: [_track]);
      Future<int> reads() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        audio.positionReads = 0;
        await Future<void>.delayed(const Duration(milliseconds: 400));
        return audio.positionReads;
      }

      expect(await reads(), greaterThan(0));
      await controller.togglePlayPause();
      expect(await reads(), 0);
      await controller.togglePlayPause();
      expect(await reads(), greaterThan(0));

      // It must keep running in the background to move on to the next track.
      controller.setAppForeground(false);
      final inBackground = await reads();
      expect(inBackground, greaterThan(0));
      await controller.togglePlayPause();
      expect(await reads(), 0);
    },
  );
}
