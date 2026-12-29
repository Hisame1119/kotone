import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/app_messages.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/audio/local_demo_loader.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_mini_player.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';

const _song = YtmTrack(
  videoId: 'song_a',
  title: 'Song A',
  artist: 'Artist A',
  durationSeconds: 180,
  itemType: YtmItemType.song,
  musicVideoType: YtmMusicVideoType.atv,
);
const _station1 = YtmTrack(
  videoId: 'st_live_1',
  title: 'Lofi Beats Radio with a very long station title for narrow phones',
  artist: 'Station Channel One',
  liveKind: YtmLiveKind.station,
);
const _station2 = YtmTrack(
  videoId: 'st_live_2',
  title: 'Chill Jazz Live',
  artist: 'Station Channel Two',
  liveKind: YtmLiveKind.station,
);

class _FakeApi implements YtmApiClient, YtmLiveStreamApi, YtmVideoStreamApi {
  _FakeApi({this.liveVideo = true});

  final bool liveVideo;

  /// Holds the live streams until completed.
  Completer<void>? liveGate;

  YtmStreamInfo _stream(String id, {required bool live, required bool video}) =>
      YtmStreamInfo(
        videoId: id,
        url: 'https://media.invalid/$id.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
        bitrate: 128000,
        isHls: true,
        isLive: live,
        hasVideo: video,
        videoWidth: video ? 1280 : null,
        videoHeight: video ? 720 : null,
        durationSeconds: live ? null : 180,
        durationMs: live ? null : 180000,
      );

  @override
  Future<YtmStreamInfo?> resolveLiveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    await liveGate?.future;
    return liveVideo ? _stream(videoId, live: true, video: true) : null;
  }

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    await liveGate?.future;
    return _stream(videoId, live: true, video: false);
  }

  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => _stream(videoId, live: false, video: false);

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
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// Also has a music video for every song.
class _PairedApi extends _FakeApi implements YtmPairingApi {
  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => _stream(videoId, live: false, video: true);

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async => YtmTrackPairing.paired(
    songTrack: track,
    videoTrack: track.copyWith(
      videoId: 'mv_${track.videoId}',
      itemType: YtmItemType.video,
      musicVideoType: YtmMusicVideoType.omv,
    ),
    videoOffsetMs: 0,
    fromOfficialCounterpart: true,
  );

  @override
  void clearPairingCache() {}
}

/// Video backend that holds [stop] until [gate] completes.
class _GatedVideoBackend extends MockVideoBackend {
  Completer<void>? gate;

  @override
  Future<void> stop() async {
    await super.stop();
    await gate?.future;
  }
}

ProviderContainer _container(
  MockAudioBackend audio,
  MockVideoBackend video, {
  _FakeApi? api,
}) => ProviderContainer(
  overrides: [
    onlineCheckerProvider.overrideWithValue(() async => true),
    ytmInnerTubeClientProvider.overrideWithValue(api ?? _FakeApi()),
    audioBackendProvider.overrideWithValue(audio),
    videoBackendProvider.overrideWithValue(video),
    offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
    lyricsRepositoryProvider.overrideWithValue(
      LyricsRepository(providers: const []),
    ),
    stationCatalogProvider.overrideWith((ref) => const [_station1, _station2]),
  ],
);

Future<void> _frames(WidgetTester tester, [int count = 16]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

final _stationMini = find.byKey(const Key('station_mini_player'));
final _songMini = find.byKey(const Key('mini_player_active'));
final _videoSurface = find.byKey(const Key('mock_video_surface'));

typedef _App = ({
  ProviderContainer c,
  _GatedVideoBackend video,
  GoRouter router,
});

Future<_App> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  AppLocaleOption locale = AppLocaleOption.en,
  double textScale = 1.0,
  bool withSong = true,
  String? path,
  bool withCandidate = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  SharedPreferences.setMockInitialValues({
    AppLocaleNotifier.prefKey: locale.storageKey,
    if (withCandidate) 'ytm_recent_tracks_v1': jsonEncode([_song.toJson()]),
  });
  final audio = MockAudioBackend();
  final video = _GatedVideoBackend();
  final c = _container(audio, video);
  addTearDown(() async {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    c.dispose();
    await audio.dispose();
    await video.dispose();
  });
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    UncontrolledProviderScope(container: c, child: const YtmLyricsApp()),
  );
  await _frames(tester);
  if (path != null) {
    c.read(appRouterProvider).go(path);
    await _frames(tester);
  }
  if (withSong) {
    unawaited(
      c
          .read(playerControllerProvider.notifier)
          .playTrack(_song, queue: const [_song]),
    );
    await _frames(tester);
  }
  unawaited(c.read(stationControllerProvider.notifier).openAndPlay(_station1));
  await _frames(tester);
  return (c: c, video: video, router: c.read(appRouterProvider));
}

void _expectStationStopped(ProviderContainer c) {
  expect(c.read(stationControllerProvider).isActive, isFalse);
  expect(c.read(playbackOwnerProvider), PlaybackOwner.song);
  expect(c.read(playerControllerProvider).currentTrack?.videoId, 'song_a');
  expect(c.read(playerControllerProvider).isPlaying, isFalse);
}

void _expectStationPlaying(ProviderContainer c) {
  expect(c.read(stationControllerProvider).isPlaying, isTrue);
  expect(c.read(playbackOwnerProvider), PlaybackOwner.station);
}

void main() {
  test('swipe dismiss threshold is 30% of the width or 700px/s', () {
    for (final sign in const [1.0, -1.0]) {
      bool decide(double offset, double velocity) => shouldDismissStationSwipe(
        offset: offset * sign,
        velocity: velocity * sign,
        width: 1000,
      );
      expect(decide(299, 0), isFalse);
      expect(decide(300, 0), isTrue);
      expect(decide(10, 699), isFalse);
      expect(decide(10, 700), isTrue);
      expect(decide(300, -699), isTrue);
      expect(decide(300, -700), isFalse);
    }
    expect(
      shouldDismissStationSwipe(offset: 0, velocity: 2000, width: 1000),
      isFalse,
    );
  });

  test('a second mini-player adds 66pt to every bottom inset', () {
    for (final main in const [true, false]) {
      double inset(int count) => PlayerArtworkLayout.floatingBottomInset(
        isMainTabRoute: main,
        miniPlayerCount: count,
      );
      expect(inset(2) - inset(1), 66);
    }
    double height(int count, bool collapsed) =>
        appBottomChromeHeight(miniPlayerCount: count, navCollapsed: collapsed);
    expect([height(0, true), height(1, true), height(2, true)], [88, 88, 154]);
    expect(
      [height(0, false), height(1, false), height(2, false)],
      [88, 168, 234],
    );
  });

  group('stacked layout', () {
    testWidgets('A1 & A6 & A7: station sits 8pt above the song', (
      tester,
    ) async {
      final h = await _pumpApp(tester);
      final upper = tester.getRect(_stationMini);
      final lower = tester.getRect(_songMini);
      expect(lower.top - upper.bottom, 8);
      expect(upper.size, lower.size);
      expect(upper.left, lower.left);
      expect(_videoSurface, findsOneWidget);
      expect(
        find.descendant(of: _stationMini, matching: _videoSurface),
        findsOneWidget,
      );

      showAppMessage(tester.element(find.byType(HomeScreen)), 'Hello');
      await _frames(tester, 8);
      expect(tester.getRect(find.text('Hello')).bottom, lessThan(upper.top));

      // The upper play button controls only the station.
      await tester.tap(find.byKey(const Key('station_mini_play_btn')));
      await _frames(tester, 4);
      expect(h.c.read(stationControllerProvider).isPlaying, isFalse);
      expect(h.c.read(playbackOwnerProvider), PlaybackOwner.station);

      h.router.go('/station');
      await _frames(tester);
      expect(_stationMini, findsNothing);
      expect(_songMini, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A1: the song play button takes playback back', (tester) async {
      final h = await _pumpApp(tester);
      await tester.tap(
        find.descendant(of: _songMini, matching: find.byTooltip('Play')),
      );
      await _frames(tester);
      expect(h.c.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(h.c.read(playerControllerProvider).isPlaying, isTrue);
      expect(_stationMini, findsNothing);
      expect(_songMini, findsOneWidget);
    });

    testWidgets('A2 & A8: station alone uses the single slot', (tester) async {
      final h = await _pumpApp(tester, withSong: false);
      Rect slot({required bool collapsed}) =>
          PlayerArtworkLayout.computeMiniContainerRect(
            viewportSize: const Size(390, 844),
            safePadding: EdgeInsets.zero,
            isMainTabRoute: true,
            navCollapsed: collapsed,
          );
      expect(_songMini, findsNothing);
      expect(h.c.read(miniPlayerCountProvider), 1);
      expect(tester.getRect(_stationMini), slot(collapsed: false));
      h.c.read(appNavBarCollapsedProvider.notifier).setCollapsed(true);
      await _frames(tester);
      expect(tester.getRect(_stationMini), slot(collapsed: true));
    });

    testWidgets('A2: a resume candidate alone does not add a second row', (
      tester,
    ) async {
      final h = await _pumpApp(tester, withSong: false, withCandidate: true);
      final candidate = find.byKey(const Key('mini_player_resume'));
      expect(h.c.read(playerControllerProvider).resumeCandidate, isNotNull);
      expect(candidate, findsNothing);
      expect(h.c.read(miniPlayerCountProvider), 1);
      final alone = tester.getRect(_stationMini);

      await tester.tap(find.byKey(const Key('station_mini_close_btn')));
      await _frames(tester);
      expect(_stationMini, findsNothing);
      expect(tester.getRect(candidate), alone);
    });

    testWidgets('A8: both rows move down together when the nav collapses', (
      tester,
    ) async {
      final h = await _pumpApp(tester);
      final expandedSong = tester.getRect(_songMini);
      h.c.read(appNavBarCollapsedProvider.notifier).setCollapsed(true);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.getRect(_songMini).top - tester.getRect(_stationMini).bottom,
          closeTo(8, 0.01),
        );
      }
      await _frames(tester);
      expect(tester.getRect(_stationMini), expandedSong);
      expect(tester.getRect(_songMini).left, expandedSong.left + 68);
      expect(tester.getRect(_songMini).right, expandedSong.right);
    });

    for (final (label, size, locale, scale) in const [
      ('360pt 1.3x', Size(360, 640), AppLocaleOption.en, 1.3),
      ('RTL', Size(360, 640), AppLocaleOption.ar, 1.3),
      ('landscape', Size(915, 412), AppLocaleOption.en, 1.0),
    ]) {
      testWidgets('A9: no overflow or overlap ($label)', (tester) async {
        final h = await _pumpApp(
          tester,
          size: size,
          locale: locale,
          textScale: scale,
          // Use /library to avoid an unrelated home shelf card overflow at 1.3x text scale.
          path: '/library',
        );
        for (final collapsed in const [false, true]) {
          h.c.read(appNavBarCollapsedProvider.notifier).setCollapsed(collapsed);
          await _frames(tester);
          final upper = tester.getRect(_stationMini);
          final lower = tester.getRect(_songMini);
          expect(lower.top - upper.bottom, closeTo(8, 0.01));
          expect(upper.left, greaterThanOrEqualTo(0));
          expect(upper.right, lessThanOrEqualTo(size.width));
          expect(lower.bottom, lessThanOrEqualTo(size.height));
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('swipe to dismiss', () {
    for (final sign in const [1.0, -1.0]) {
      testWidgets('A3: ends the station (direction $sign)', (tester) async {
        final h = await _pumpApp(tester);
        final stops = h.video.stopCallCount;
        final gate = h.video.gate = Completer<void>();
        await tester.timedDrag(
          _stationMini,
          Offset(200 * sign, 0),
          const Duration(milliseconds: 800),
        );
        await tester.pump(const Duration(milliseconds: 16));
        // Station stop has already started mid-slide.
        expect(h.video.stopCallCount, stops + 1);
        expect(_stationMini, findsOneWidget);
        gate.complete();
        await tester.pump(const Duration(milliseconds: 16));
        // Even if stop finishes early, the slide-out animation completes.
        expect(h.c.read(stationControllerProvider).isActive, isFalse);
        expect(_stationMini, findsOneWidget);
        await _frames(tester);
        expect(_stationMini, findsNothing);
        expect(_songMini, findsOneWidget);
        expect(h.video.stopCallCount, stops + 1);
        _expectStationStopped(h.c);
        expect(find.byType(HomeScreen).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('A3: a short swipe springs back and keeps playing', (
      tester,
    ) async {
      final h = await _pumpApp(tester);
      final before = tester.getRect(_stationMini);
      await tester.timedDrag(
        _stationMini,
        const Offset(80, 0),
        const Duration(milliseconds: 800),
      );
      await _frames(tester);
      expect(tester.getRect(_stationMini), before);
      _expectStationPlaying(h.c);
    });

    testWidgets('returns when another station starts while stopping', (
      tester,
    ) async {
      final h = await _pumpApp(tester);
      final before = tester.getRect(_stationMini);
      final gate = h.video.gate = Completer<void>();
      await tester.timedDrag(
        _stationMini,
        const Offset(200, 0),
        const Duration(milliseconds: 800),
      );
      await _frames(tester, 8);
      h.video.gate = null;
      unawaited(
        h.c.read(stationControllerProvider.notifier).openAndPlay(_station2),
      );
      await _frames(tester, 4);
      gate.complete();
      await _frames(tester);
      expect(tester.getRect(_stationMini), before);
      expect(
        h.c.read(stationControllerProvider).loadedVideoId,
        _station2.videoId,
      );
      _expectStationPlaying(h.c);
    });

    testWidgets('A4: the close button still ends the station', (tester) async {
      final h = await _pumpApp(tester);
      await tester.tap(find.byKey(const Key('station_mini_close_btn')));
      await _frames(tester);
      expect(_stationMini, findsNothing);
      _expectStationStopped(h.c);
    });
  });

  group('opening the song player', () {
    testWidgets('A5: tap stops the station once', (tester) async {
      final h = await _pumpApp(tester);
      final stops = h.video.stopCallCount;
      await tester.tapAt(tester.getCenter(_songMini));
      await _frames(tester);
      expect(h.c.read(playerOverlayControllerProvider).isExpanded, isTrue);
      expect(h.video.stopCallCount, stops + 1);
      _expectStationStopped(h.c);
    });

    testWidgets('A5: a suppressed tap keeps the station', (tester) async {
      final h = await _pumpApp(tester);
      h.c.read(playerOverlayControllerProvider).suppressExpandBriefly();
      await tester.tapAt(tester.getCenter(_songMini));
      await _frames(tester);
      expect(h.c.read(playerOverlayControllerProvider).isExpanded, isFalse);
      _expectStationPlaying(h.c);
    });

    testWidgets('A5: drag-up stops only when it opens', (tester) async {
      final h = await _pumpApp(tester);
      final stops = h.video.stopCallCount;
      await tester.timedDrag(
        _songMini,
        const Offset(0, -120),
        const Duration(milliseconds: 900),
      );
      await _frames(tester);
      expect(h.c.read(playerOverlayControllerProvider).progress, 0);
      _expectStationPlaying(h.c);

      await tester.timedDrag(
        _songMini,
        const Offset(0, -560),
        const Duration(milliseconds: 1500),
      );
      await _frames(tester);
      expect(h.c.read(playerOverlayControllerProvider).progress, 1);
      expect(h.video.stopCallCount, stops + 1);
      _expectStationStopped(h.c);
    });

    testWidgets('A5: reaching the top stops it even if closed afterwards', (
      tester,
    ) async {
      final h = await _pumpApp(tester);
      final stops = h.video.stopCallCount;
      final overlay = h.c.read(playerOverlayControllerProvider);
      // Dragged straight to the top without releasing (the mini-player unmounts before dragEnd).
      overlay.dragUpdate(-2000, 844);
      await _frames(tester, 4);
      expect(overlay.progress, 1);
      expect(h.video.stopCallCount, stops + 1);
      _expectStationStopped(h.c);
      overlay.dragUpdate(700, 844);
      expect(overlay.dragEnd(400), isFalse);
      await _frames(tester);
      expect(overlay.progress, 0);
      expect(h.video.stopCallCount, stops + 1);
      _expectStationStopped(h.c);
    });
  });

  group('sleep timer (#308)', () {
    late MockAudioBackend audio;
    late _GatedVideoBackend video;

    ProviderContainer start({_FakeApi? api}) {
      SharedPreferences.setMockInitialValues({});
      audio = MockAudioBackend();
      video = _GatedVideoBackend();
      final retryDelay = StationController.resolveRetryDelay;
      StationController.resolveRetryDelay = Duration.zero;
      addTearDown(() => StationController.resolveRetryDelay = retryDelay);
      final c = _container(audio, video, api: api);
      addTearDown(() async {
        c.dispose();
        await audio.dispose();
        await video.dispose();
      });
      c.read(stationControllerProvider);
      return c;
    }

    const short = Duration(milliseconds: 150);
    Future<void> runOut() async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _settle();
    }

    for (final liveVideo in const [true, false]) {
      final kind = liveVideo ? 'video' : 'audio';
      test('stops a playing $kind station until play is pressed', () async {
        final c = start(api: _FakeApi(liveVideo: liveVideo));
        final player = c.read(playerControllerProvider.notifier);
        final station = c.read(stationControllerProvider.notifier);
        StationState state() => c.read(stationControllerProvider);
        await player.playTrack(_song, queue: const [_song]);
        await _settle();
        player.setSleepTimer(short);
        final endsAt = c.read(playerControllerProvider).sleepTimerEndsAt;
        await station.openAndPlay(_station1);
        await _settle();
        _expectStationPlaying(c);
        expect(state().isUsingVideoBackend, liveVideo);
        expect(c.read(playerControllerProvider).sleepTimerEndsAt, endsAt);

        await runOut();
        expect(state().status, StationPlaybackStatus.paused);
        expect(state().loadedVideoId, _station1.videoId);
        expect(c.read(playerControllerProvider).hasSleepTimer, isFalse);
        expect(c.read(playbackOwnerProvider), PlaybackOwner.station);

        // Nothing starts it again by itself.
        final plays = audio.playCallCount + video.playCallCount;
        for (final late in const [
          PlayerPlaybackStatus.playing,
          PlayerPlaybackStatus.error,
          PlayerPlaybackStatus.completed,
        ]) {
          if (liveVideo) {
            video.simulateStateOnly(late);
          } else {
            audio.simulateStateOnly(late);
          }
          await _settle();
          expect(state().status, StationPlaybackStatus.paused, reason: '$late');
        }
        audio.simulateInterruptionPauseEnd();
        station
          ..setAppForeground(false)
          ..setAppForeground(true)
          ..setVideoSurfaceVisible(true);
        await _settle();
        expect(state().status, StationPlaybackStatus.paused);
        expect(audio.playCallCount + video.playCallCount, plays);

        // The lock screen starts it again, from a fresh stream.
        final sources = audio.setSourceCallCount + video.setSourceCallCount;
        audio.simulateRemotePlayRequest();
        await _settle();
        _expectStationPlaying(c);
        expect(
          audio.setSourceCallCount + video.setSourceCallCount,
          sources + 1,
        );
      });
    }

    test('the mini player and opening it again also restart it', () async {
      final c = start();
      final player = c.read(playerControllerProvider.notifier);
      final station = c.read(stationControllerProvider.notifier);
      await station.openAndPlay(_station1);
      await _settle();
      for (final play in <Future<void> Function()>[
        station.toggleLoadedPlayPause,
        station.togglePlayPause,
        () => station.openAndPlay(_station1),
      ]) {
        player.setSleepTimer(short);
        await runOut();
        expect(
          c.read(stationControllerProvider).status,
          StationPlaybackStatus.paused,
        );
        await play();
        await _settle();
        _expectStationPlaying(c);
      }
    });

    test('stops a station that is still loading', () async {
      final api = _FakeApi()..liveGate = Completer<void>();
      final c = start(api: api);
      final station = c.read(stationControllerProvider.notifier);
      final opening = station.openAndPlay(_station1);
      await _settle();
      expect(
        c.read(stationControllerProvider).status,
        StationPlaybackStatus.loading,
      );
      c.read(playerControllerProvider.notifier).setSleepTimer(short);
      await runOut();
      api.liveGate!.complete();
      await opening;
      await _settle();
      expect(
        c.read(stationControllerProvider).status,
        StationPlaybackStatus.paused,
      );
      expect(audio.playCallCount + video.playCallCount, 0);
      await station.togglePlayPause();
      await _settle();
      _expectStationPlaying(c);
    });

    test('stops a station whose video is being loaded', () async {
      final c = start();
      final station = c.read(stationControllerProvider.notifier);
      final gate = video.loadGate = Completer<void>();
      final opening = station.openAndPlay(_station1);
      await _settle();
      expect(video.setSourceCallCount, 1);
      c.read(playerControllerProvider.notifier).setSleepTimer(short);
      await runOut();
      // Playing again must not be disturbed by the load left behind.
      video.loadGate = null;
      await station.togglePlayPause();
      await _settle();
      _expectStationPlaying(c);
      c.read(playerControllerProvider.notifier).setSleepTimer(short);
      await runOut();
      final plays = audio.playCallCount + video.playCallCount;
      gate.complete();
      await opening;
      await _settle();
      expect(
        c.read(stationControllerProvider).status,
        StationPlaybackStatus.paused,
      );
      expect(audio.playCallCount + video.playCallCount, plays);
    });

    test('cancels the station a swipe is about to start', () async {
      final c = start();
      final station = c.read(stationControllerProvider.notifier);
      await station.openAndPlay(_station1);
      await _settle();
      // Always runs out while the swipe is still settling.
      c
          .read(playerControllerProvider.notifier)
          .setSleepTimer(StationController.settleDelay ~/ 5);
      station.onPageChanged(1);
      await Future<void>.delayed(
        StationController.settleDelay + const Duration(milliseconds: 100),
      );
      final state = c.read(stationControllerProvider);
      expect(state.status, StationPlaybackStatus.paused);
      expect(state.loadedVideoId, _station1.videoId);
    });

    test('running out while a song takes over leaves both silent', () async {
      final c = start();
      final player = c.read(playerControllerProvider.notifier);
      await c.read(stationControllerProvider.notifier).openAndPlay(_station1);
      await _settle();
      final gate = video.gate = Completer<void>();
      player.setSleepTimer(short);
      final song = player.playTrack(_song, queue: const [_song]);
      await runOut();
      final plays = audio.playCallCount;
      gate.complete();
      await song;
      await _settle();
      _expectStationStopped(c);
      expect(audio.playCallCount, plays);
      expect(c.read(playerControllerProvider).isLoadingStream, isFalse);
      await player.togglePlayPause();
      await _settle();
      expect(c.read(playerControllerProvider).isPlaying, isTrue);
    });

    for (final videoMode in const [false, true]) {
      final mode = videoMode ? 'video' : 'song';
      test(
        'running out while the song comes back stays paused ($mode)',
        () async {
          final c = start(api: _PairedApi());
          final player = c.read(playerControllerProvider.notifier);
          PlayerQueueState state() => c.read(playerControllerProvider);
          await player.playTrack(_song, queue: const [_song]);
          await _settle();
          if (videoMode) {
            await player.setMediaMode(PlayerMediaMode.video);
            await runOut();
            expect(state().isUsingVideoBackend, isTrue);
          }
          await c
              .read(stationControllerProvider.notifier)
              .openAndPlay(_station1);
          await _settle();
          _expectStationPlaying(c);

          final gate = video.gate = Completer<void>();
          player.setSleepTimer(short);
          final resume = player.togglePlayPause();
          await runOut();
          video.gate = null;
          final plays = audio.playCallCount + video.playCallCount;
          gate.complete();
          await resume;
          await runOut();
          _expectStationStopped(c);
          expect(state().isLoadingStream, isFalse);
          expect(audio.playCallCount + video.playCallCount, plays);

          // The next play goes on in the same mode.
          await player.togglePlayPause();
          await runOut();
          expect(state().isPlaying, isTrue);
          expect(state().isUsingVideoBackend, videoMode);
        },
      );
    }

    for (final (label, begin)
        in <(String, Future<void> Function(PlayerController))>[
          (
            'the playback target changes',
            (p) => p.switchPlaybackTarget(select: () {}, resume: true),
          ),
          (
            'the local demo starts',
            (p) => p.playLocalDemo(
              const LoadedLocalDemo(
                manifest: LocalDemoManifest(
                  videoId: 'demo',
                  title: 'Demo',
                  artist: 'Artist',
                  audioPath: 'demo.mp3',
                  lyricsPath: 'demo.lrc',
                  format: 'lrc',
                ),
                rawLyrics: '[00:01.00]Line',
              ),
            ),
          ),
        ]) {
      test('running out while $label stays paused', () async {
        final c = start();
        final player = c.read(playerControllerProvider.notifier);
        PlayerQueueState state() => c.read(playerControllerProvider);
        await player.playTrack(_song, queue: const [_song]);
        await _settle();
        await c.read(stationControllerProvider.notifier).openAndPlay(_station1);
        await _settle();
        final gate = video.gate = Completer<void>();
        player.setSleepTimer(short);
        final done = begin(player);
        await runOut();
        video.gate = null;
        final plays = audio.playCallCount + video.playCallCount;
        gate.complete();
        await done;
        await runOut();
        expect(c.read(playbackOwnerProvider), PlaybackOwner.song);
        expect(state().status, PlayerPlaybackStatus.paused);
        expect(state().isLoadingStream, isFalse);
        expect(audio.playCallCount + video.playCallCount, plays);
        await player.togglePlayPause();
        await _settle();
        expect(state().isPlaying, isTrue);
      });
    }

    test('running out while a station takes over leaves both silent', () async {
      final c = start();
      final player = c.read(playerControllerProvider.notifier);
      await player.playTrack(_song, queue: const [_song]);
      await _settle();
      // The song has not handed the engine over yet.
      final station = c.read(stationControllerProvider.notifier);
      final opening = station.openAndPlay(_station1);
      expect(c.read(playbackOwnerProvider), PlaybackOwner.song);
      await c.read(playbackOwnerProvider.notifier).pauseStation();
      await opening;
      await _settle();
      expect(c.read(stationControllerProvider).isActive, isFalse);
      expect(c.read(stationControllerProvider).isPlaying, isFalse);
      expect(c.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(c.read(playerControllerProvider).isPlaying, isFalse);
      expect(video.playCallCount, 0);
    });

    test('"end of track" is cancelled by a station, not by a TV', () async {
      final c = start();
      final player = c.read(playerControllerProvider.notifier);
      PlayerQueueState state() => c.read(playerControllerProvider);
      await player.playTrack(_song, queue: const [_song]);
      await _settle();
      player.setSleepTimerAtTrackEnd();
      await player.suspendForStation();
      expect(state().sleepTimerAtTrackEnd, isTrue);
      await c.read(stationControllerProvider.notifier).openAndPlay(_station1);
      await _settle();
      expect(state().hasSleepTimer, isFalse);
      expect(state().sleepTimerCancelNotice, 1);
    });

    test('closing the queue keeps a timed timer only on a station', () async {
      final c = start();
      final player = c.read(playerControllerProvider.notifier);
      await player.playTrack(_song, queue: const [_song]);
      await _settle();
      player.setSleepTimer(const Duration(minutes: 5));
      await player.clearQueueAndStop();
      expect(c.read(playerControllerProvider).hasSleepTimer, isFalse);

      await c.read(stationControllerProvider.notifier).openAndPlay(_station1);
      await _settle();
      player.setSleepTimer(const Duration(minutes: 5));
      await player.clearQueueAndStop();
      expect(c.read(playerControllerProvider).hasSleepTimer, isTrue);
      player.clearSleepTimer();
    });

    testWidgets('mini players and the station page show it, the page opens '
        'the sheet', (tester) async {
      final semantics = tester.ensureSemantics();
      final h = await _pumpApp(tester);
      final player = h.c.read(playerControllerProvider.notifier);
      final songBadge = find.descendant(
        of: find.byKey(const Key('mini_player_sleep_timer')),
        matching: find.byIcon(Icons.bedtime_rounded),
      );
      final stationBadge = find.descendant(
        of: find.byKey(const Key('station_mini_sleep_timer')),
        matching: find.byIcon(Icons.bedtime_rounded),
      );
      expect(songBadge, findsNothing);
      expect(stationBadge, findsNothing);
      player.setSleepTimer(const Duration(minutes: 10));
      await _frames(tester, 2);
      expect(songBadge, findsOneWidget);
      expect(stationBadge, findsOneWidget);

      h.router.go('/station');
      await _frames(tester);
      final button = find.byKey(const Key('station_sleep_timer_btn'));
      expect(tester.getSize(button).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      expect(find.bySemanticsLabel('Sleep timer, 9 mins left'), findsOneWidget);
      await tester.tap(button);
      await _frames(tester);
      expect(find.byKey(const Key('sleep_timer_5')), findsOneWidget);
      expect(find.byKey(const Key('sleep_timer_end_of_track')), findsNothing);
      await tester.tap(find.byKey(const Key('sleep_timer_off')));
      await _frames(tester);
      expect(h.c.read(playerControllerProvider).hasSleepTimer, isFalse);
      expect(find.byIcon(Icons.bedtime_rounded), findsNothing);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('a mini player swipe keeps a timed timer', (tester) async {
      final h = await _pumpApp(tester);
      final player = h.c.read(playerControllerProvider.notifier);
      PlayerQueueState state() => h.c.read(playerControllerProvider);
      unawaited(
        player.playQueue([
          _song,
          _song.copyWith(videoId: 'song_b', title: 'Song B'),
        ]),
      );
      await _frames(tester);
      player.setSleepTimer(const Duration(minutes: 10));
      final endsAt = state().sleepTimerEndsAt;
      for (final (dx, id) in const [(-120.0, 'song_b'), (120.0, 'song_a')]) {
        await tester.drag(_songMini, Offset(dx, 0));
        await _frames(tester);
        expect(state().currentTrack?.videoId, id);
        expect(state().sleepTimerEndsAt, endsAt);
      }
      player.clearSleepTimer();
    });

    testWidgets('cancelling "end of track" is said once', (tester) async {
      final h = await _pumpApp(tester);
      final player = h.c.read(playerControllerProvider.notifier);
      final notice = find.text(
        'Sleep timer turned off because you changed tracks',
      );
      await tester.tap(
        find.descendant(of: _songMini, matching: find.byTooltip('Play')),
      );
      await _frames(tester);
      player.setSleepTimerAtTrackEnd();
      await _frames(tester, 2);
      expect(notice, findsNothing);
      unawaited(
        h.c.read(stationControllerProvider.notifier).openAndPlay(_station1),
      );
      await _frames(tester);
      expect(notice, findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await _frames(tester);
      expect(notice, findsNothing);
    });

    for (final (label, size, locale, scale) in const [
      ('360pt 1.3x', Size(360, 640), AppLocaleOption.en, 1.3),
      ('RTL', Size(360, 640), AppLocaleOption.ar, 1.3),
      ('landscape', Size(915, 412), AppLocaleOption.en, 1.0),
    ]) {
      testWidgets('no overflow with a timer set ($label)', (tester) async {
        final h = await _pumpApp(
          tester,
          size: size,
          locale: locale,
          textScale: scale,
          path: '/library',
        );
        h.c
            .read(playerControllerProvider.notifier)
            .setSleepTimer(const Duration(minutes: 10));
        await _frames(tester, 4);
        expect(find.byIcon(Icons.bedtime_rounded), findsNWidgets(2));
        h.router.go('/station');
        await _frames(tester);
        expect(
          find.byKey(const Key('station_sleep_timer_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('A10: release coalescing', () {
    late MockAudioBackend audio;
    late _GatedVideoBackend video;
    late ProviderContainer c;
    late int stops;

    StationController station() => c.read(stationControllerProvider.notifier);
    PlaybackOwnerNotifier owner() => c.read(playbackOwnerProvider.notifier);

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      audio = MockAudioBackend();
      video = _GatedVideoBackend();
      c = _container(audio, video);
      c.listen(stationControllerProvider, (_, _) {});
      c.listen(playerControllerProvider, (_, _) {});
      await c
          .read(playerControllerProvider.notifier)
          .playTrack(_song, queue: const [_song]);
      await station().openAndPlay(_station1);
      await _settle();
      _expectStationPlaying(c);
      stops = video.stopCallCount;
      video.gate = Completer<void>();
    });

    tearDown(() async {
      c.dispose();
      await audio.dispose();
      await video.dispose();
    });

    Future<void> finish(List<Future<Object?>> pending) async {
      await _settle();
      video.gate!.complete();
      await Future.wait(pending);
      await _settle();
    }

    test('A4: close stops the station when owned by station', () async {
      await finish([station().close()]);
      expect(video.stopCallCount, stops + 1);
      _expectStationStopped(c);
    });

    test('close then song play stops once and plays the song', () async {
      final closing = station().close();
      final play = c.read(playerControllerProvider.notifier).togglePlayPause();
      await _settle();
      expect(video.stopCallCount, stops + 1);
      await finish([closing, play]);
      expect(c.read(stationControllerProvider).isActive, isFalse);
      expect(c.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(c.read(playerControllerProvider).isPlaying, isTrue);
    });

    test('close twice, and takeForSong with close, stop once', () async {
      await finish([
        station().close(),
        owner().takeForSong(),
        station().close(),
      ]);
      expect(video.stopCallCount, stops + 1);
      _expectStationStopped(c);
    });

    test('close joins the cleanup of an external owner switch', () async {
      owner().set(PlaybackOwner.song);
      await _settle();
      await finish([station().close(), owner().takeForSong()]);
      expect(video.stopCallCount, stops + 1);
      _expectStationStopped(c);
    });

    test('a stale release keeps the station started meanwhile', () async {
      final gate = video.gate!;
      final closing = station().close();
      await _settle();
      video.gate = null;
      await station().openAndPlay(_station2);
      gate.complete();
      await closing;
      await _settle();
      expect(
        c.read(stationControllerProvider).loadedVideoId,
        _station2.videoId,
      );
      _expectStationPlaying(c);
    });

    test('close after a new station start stops that station too', () async {
      final gate = video.gate!;
      final closing = station().close();
      await _settle();
      video.gate = null;
      await station().openAndPlay(_station2);
      final afterStart = video.stopCallCount;
      final second = station().close();
      gate.complete();
      await Future.wait([closing, second]);
      await _settle();
      _expectStationStopped(c);
      expect(video.stopCallCount, greaterThan(afterStart));
    });
  });
}
