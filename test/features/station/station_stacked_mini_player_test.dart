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
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_mini_player.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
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
  }) async => _stream(videoId, live: true, video: true);

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => _stream(videoId, live: true, video: false);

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
  MockVideoBackend video,
) => ProviderContainer(
  overrides: [
    onlineCheckerProvider.overrideWithValue(() async => true),
    ytmInnerTubeClientProvider.overrideWithValue(_FakeApi()),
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
