import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _TestQueueApi implements YtmApiClient {
  _TestQueueApi({this.autoplayResults = const []});

  final List<YtmTrack> autoplayResults;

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
  }) async {
    if (playlistId != null && playlistId.startsWith('RDAMVM')) {
      return YtmWatchNextResult(queue: autoplayResults);
    }
    return const YtmWatchNextResult(queue: []);
  }

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _SignedOutAuth extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState(isLoading: false);
}

List<YtmTrack> _makeQueue(int count) => [
  for (var i = 0; i < count; i++)
    YtmTrack(
      videoId: 'q_track_$i',
      title: 'Queue Song ${i + 1}',
      artist: 'Artist ${i + 1}',
      durationSeconds: 180,
    ),
];

Future<void> _pumpFrames(WidgetTester tester, {int count = 20}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 24));
  }
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<({ProviderContainer container, MockAudioBackend audio})>
_pumpPlayerWithQueue(
  WidgetTester tester, {
  required Size size,
  required List<YtmTrack> queue,
  int initialIndex = 0,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  bool tvMode = false,
  List<YtmTrack> autoplayResults = const [],
  InMemoryOfflineMediaStore? offlineStore,
}) async {
  _setViewport(tester, size);
  final audio = MockAudioBackend();
  final video = MockVideoBackend();
  addTearDown(() async {
    await audio.dispose();
    await video.dispose();
  });

  final store = offlineStore ?? InMemoryOfflineMediaStore();
  final container = ProviderContainer(
    overrides: [
      onlineCheckerProvider.overrideWithValue(() async => true),
      ytmInnerTubeClientProvider.overrideWithValue(
        _TestQueueApi(autoplayResults: autoplayResults),
      ),
      audioBackendProvider.overrideWithValue(audio),
      videoBackendProvider.overrideWithValue(video),
      offlineMediaStoreProvider.overrideWithValue(store),
      authControllerProvider.overrideWith(_SignedOutAuth.new),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: const []),
      ),
      isTvModeProvider.overrideWithValue(tvMode),
    ],
  );
  addTearDown(container.dispose);

  await container
      .read(playerControllerProvider.notifier)
      .playTrack(queue[initialIndex], queue: queue);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        theme: buildYtmDarkTheme(),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: const Scaffold(body: FullScreenPlayerScreen()),
        ),
      ),
    ),
  );
  await _pumpFrames(tester, count: 16);
  return (container: container, audio: audio);
}

void _expectRowVisibleInSheet(WidgetTester tester, String title) {
  final pageView = find.byKey(const Key('queue_sheet_pageview'));
  final row = find.descendant(of: pageView, matching: find.text(title));
  expect(row, findsOneWidget);
  final sheetRect = tester.getRect(pageView);
  final rowRect = tester.getRect(row);
  expect(rowRect.top, greaterThanOrEqualTo(sheetRect.top - 1.0));
  expect(rowRect.bottom, lessThanOrEqualTo(sheetRect.bottom + 1.0));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('queue opening position (#320)', () {
    testWidgets(
      'opening the queue reveals the currently playing 12th song in portrait',
      (tester) async {
        final queue = _makeQueue(20);
        await _pumpPlayerWithQueue(
          tester,
          size: const Size(390, 844),
          queue: queue,
          initialIndex: 11,
        );

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        _expectRowVisibleInSheet(tester, 'Queue Song 12');
      },
    );

    testWidgets(
      'opening the queue reveals the currently playing 12th song in landscape',
      (tester) async {
        final queue = _makeQueue(20);
        await _pumpPlayerWithQueue(
          tester,
          size: const Size(915, 412),
          queue: queue,
          initialIndex: 11,
        );

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        _expectRowVisibleInSheet(tester, 'Queue Song 12');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reopening after close and returning from another tab realigns, while skipping while open does not scroll',
      (tester) async {
        final queue = _makeQueue(20);
        final env = await _pumpPlayerWithQueue(
          tester,
          size: const Size(390, 844),
          queue: queue,
          initialIndex: 11,
        );

        // Open queue -> aligned to song 12.
        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);
        _expectRowVisibleInSheet(tester, 'Queue Song 12');

        // Scroll manually back toward the top from inside the visible half-sheet.
        final scrollView = find.byKey(const Key('queue_custom_scroll_view'));
        final pageView = find.byKey(const Key('queue_sheet_pageview'));
        final visibleDragStart = Offset(
          tester.getCenter(pageView).dx,
          tester.getTopLeft(pageView).dy + 120,
        );
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        final offsetAfterManualScroll = tester
            .widget<CustomScrollView>(scrollView)
            .controller!
            .offset;
        expect(offsetAfterManualScroll, lessThan(200));

        // Skipping while queue is open does NOT jump scroll position.
        await env.container
            .read(playerControllerProvider.notifier)
            .skipToNext(); // now song 13 (index 12)
        await _pumpFrames(tester, count: 16);
        final offsetAfterSkip = tester
            .widget<CustomScrollView>(scrollView)
            .controller!
            .offset;
        expect(offsetAfterSkip, closeTo(offsetAfterManualScroll, 1.0));

        // Switch to Related tab and back via tab button -> realigns to song 13.
        await tester.tap(find.byKey(const Key('drawer_tab_related_btn')));
        await _pumpFrames(tester, count: 20);
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        await _pumpFrames(tester, count: 24);
        _expectRowVisibleInSheet(tester, 'Queue Song 13');

        // Scroll away, swipe to Related, swipe back to Queue -> realigns again.
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        await tester.dragFrom(visibleDragStart, const Offset(-320, 0));
        await _pumpFrames(tester, count: 20);
        await tester.dragFrom(visibleDragStart, const Offset(320, 0));
        await _pumpFrames(tester, count: 24);
        _expectRowVisibleInSheet(tester, 'Queue Song 13');

        // Scroll away, close sheet by re-tapping Queue tab, reopen via peek drag -> realigns.
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        await _pumpFrames(tester, count: 24);
        final peekBar = find.byKey(const Key('player_queue_peek_bar'));
        expect(peekBar, findsOneWidget);
        await tester.drag(peekBar, const Offset(0, -260));
        await _pumpFrames(tester, count: 24);
        _expectRowVisibleInSheet(tester, 'Queue Song 13');

        // Scroll away, close sheet by re-tapping Queue tab, reopen via button -> realigns.
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        await tester.dragFrom(visibleDragStart, const Offset(0, 600));
        await _pumpFrames(tester, count: 16);
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        await _pumpFrames(tester, count: 24);
        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);
        _expectRowVisibleInSheet(tester, 'Queue Song 13');
      },
    );

    testWidgets(
      'scroll alignment only moves the queue list and does not cut off tab animation or horizontal swipe drag',
      (tester) async {
        final queue = _makeQueue(20);
        await _pumpPlayerWithQueue(
          tester,
          size: const Size(390, 844),
          queue: queue,
          initialIndex: 11,
        );

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        final pageViewFinder = find.byKey(const Key('queue_sheet_pageview'));
        final pageController = tester
            .widget<PageView>(pageViewFinder)
            .controller!;

        // Move to Related tab (page 2).
        await tester.tap(find.byKey(const Key('drawer_tab_related_btn')));
        await _pumpFrames(tester, count: 20);
        expect(pageController.page, closeTo(2.0, 0.01));

        // Tap Queue tab and sample mid-animation: PageView must still animate
        // smoothly between 2.0 and 1.0 instead of snapping in 1 frame.
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(pageController.page, greaterThan(1.05));
        expect(pageController.page, lessThan(1.98));
        await _pumpFrames(tester, count: 20);
        expect(pageController.page, closeTo(1.0, 0.01));
        _expectRowVisibleInSheet(tester, 'Queue Song 12');

        // Move back to Related tab (page 2), then drag horizontally past the
        // midpoint without releasing: onPageChanged(1) fires while dragging,
        // yet PageView must stay under the finger instead of snapping to 1.0.
        await tester.tap(find.byKey(const Key('drawer_tab_related_btn')));
        await _pumpFrames(tester, count: 20);
        expect(pageController.page, closeTo(2.0, 0.01));

        final swipeY = tester.getTopLeft(pageViewFinder).dy + 120;
        final gesture = await tester.startGesture(Offset(40, swipeY));
        await tester.pump();
        await gesture.moveBy(const Offset(230, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 24));
        expect(pageController.page, greaterThan(1.05));
        expect(pageController.page, lessThan(1.5));

        await gesture.up();
        await _pumpFrames(tester, count: 24);
        expect(pageController.page, closeTo(1.0, 0.01));
        _expectRowVisibleInSheet(tester, 'Queue Song 12');
      },
    );
  });

  group('queue reorder and single-song removal (#321)', () {
    testWidgets(
      'drag handle reorders queue without interrupting playback and has >=44pt target and semantics',
      (tester) async {
        final queue = _makeQueue(4);
        final env = await _pumpPlayerWithQueue(
          tester,
          size: const Size(390, 844),
          queue: queue,
          initialIndex: 0,
        );

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        final handle0 = find.byKey(const Key('queue_reorder_handle_0'));
        final handle2 = find.byKey(const Key('queue_reorder_handle_2'));
        expect(handle0, findsOneWidget);
        expect(handle2, findsOneWidget);

        // Verify >= 44x44 tap target and semantics label.
        final handleRect = tester.getRect(handle0);
        expect(handleRect.width, greaterThanOrEqualTo(kMinTapTarget));
        expect(handleRect.height, greaterThanOrEqualTo(kMinTapTarget));
        expect(tester.getSemantics(handle0).label, contains('Reorder'));

        final setsBefore = env.audio.setSourceCallCount;

        // Drag row 2 (Queue Song 3) up above row 0 (Queue Song 1).
        final start = tester.getCenter(handle2);
        final targetY = tester.getTopLeft(handle0).dy - 40;
        final gesture = await tester.startGesture(start);
        await tester.pump(const Duration(milliseconds: 50));
        const steps = 6;
        for (var i = 1; i <= steps; i++) {
          final y = start.dy + (targetY - start.dy) * (i / steps);
          await gesture.moveTo(Offset(start.dx, y));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await gesture.up();
        await _pumpFrames(tester, count: 24);

        final state = env.container.read(playerControllerProvider);
        expect(state.queue.map((t) => t.videoId).toList(), [
          'q_track_2',
          'q_track_0',
          'q_track_1',
          'q_track_3',
        ]);
        expect(state.currentIndex, 1);
        expect(state.currentTrack?.videoId, 'q_track_0');
        expect(env.audio.setSourceCallCount, setsBefore);
      },
    );

    testWidgets(
      'tapping or holding the drag handle does not play the song or open the menu, and dragging after hold still reorders',
      (tester) async {
        final queue = _makeQueue(4);
        final env = await _pumpPlayerWithQueue(
          tester,
          size: const Size(390, 844),
          queue: queue,
          initialIndex: 0,
        );

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        final setsBefore = env.audio.setSourceCallCount;
        final handle0 = find.byKey(const Key('queue_reorder_handle_0'));
        final handle2 = find.byKey(const Key('queue_reorder_handle_2'));

        // Tapping the drag handle must neither play row 2 nor close the sheet.
        await tester.tap(handle2);
        await _pumpFrames(tester, count: 16);
        expect(
          env.container.read(playerControllerProvider).currentTrack?.videoId,
          'q_track_0',
        );
        expect(env.audio.setSourceCallCount, setsBefore);
        expect(find.byKey(const Key('queue_sheet_pageview')), findsOneWidget);

        // Holding the drag handle past long-press timeout must NOT open the
        // song menu, and moving afterwards must still reorder the row.
        final start = tester.getCenter(handle2);
        final targetY = tester.getTopLeft(handle0).dy - 40;
        final gesture = await tester.startGesture(start);
        await tester.pump(const Duration(milliseconds: 650));
        expect(
          find.byKey(const Key('track_menu_remove_from_queue')),
          findsNothing,
        );

        const steps = 6;
        for (var i = 1; i <= steps; i++) {
          final y = start.dy + (targetY - start.dy) * (i / steps);
          await gesture.moveTo(Offset(start.dx, y));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await gesture.up();
        await _pumpFrames(tester, count: 24);

        expect(
          env.container
              .read(playerControllerProvider)
              .queue
              .map((t) => t.videoId)
              .toList(),
          ['q_track_2', 'q_track_0', 'q_track_1', 'q_track_3'],
        );
        expect(env.audio.setSourceCallCount, setsBefore);
      },
    );

    testWidgets(
      'removes songs from both three-dot menu and long press, hides action for current and autoplay rows',
      (tester) async {
        final queue = _makeQueue(4);
        const autoplayTrack = YtmTrack(
          videoId: 'auto_1',
          title: 'Autoplay Song 1',
          artist: 'Auto Artist',
          durationSeconds: 180,
        );
        final env = await _pumpPlayerWithQueue(
          tester,
          size: const Size(390, 844),
          queue: queue,
          initialIndex: 0,
          autoplayResults: const [autoplayTrack],
        );

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        final setsBefore = env.audio.setSourceCallCount;

        // 1) Current song's 3-dot menu must NOT offer Remove from queue.
        await tester.tap(find.byKey(const Key('ytm_track_more_btn_q_track_0')));
        await _pumpFrames(tester, count: 16);
        expect(
          find.byKey(const Key('track_menu_remove_from_queue')),
          findsNothing,
        );
        Navigator.of(tester.element(find.byType(FullScreenPlayerScreen))).pop();
        await _pumpFrames(tester, count: 16);

        // 2) Non-playing song's 3-dot menu removes it without interrupting playback.
        await tester.tap(find.byKey(const Key('ytm_track_more_btn_q_track_1')));
        await _pumpFrames(tester, count: 16);
        expect(
          find.byKey(const Key('track_menu_remove_from_queue')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('track_menu_remove_from_queue')));
        await _pumpFrames(tester, count: 16);

        expect(
          env.container
              .read(playerControllerProvider)
              .queue
              .map((t) => t.videoId)
              .toList(),
          ['q_track_0', 'q_track_2', 'q_track_3'],
        );

        // 3) Long press on a non-playing song also offers Remove from queue.
        final pageView = find.byKey(const Key('queue_sheet_pageview'));
        final row2 = find.descendant(
          of: pageView,
          matching: find.text('Queue Song 3'),
        );
        await tester.longPress(row2);
        await _pumpFrames(tester, count: 16);
        expect(
          find.byKey(const Key('track_menu_remove_from_queue')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('track_menu_remove_from_queue')));
        await _pumpFrames(tester, count: 16);

        expect(
          env.container
              .read(playerControllerProvider)
              .queue
              .map((t) => t.videoId)
              .toList(),
          ['q_track_0', 'q_track_3'],
        );

        // 4) Autoplay suggestion row has no drag handle and no Remove from queue.
        final visibleDragStart = Offset(
          tester.getCenter(pageView).dx,
          tester.getTopLeft(pageView).dy + 120,
        );
        await tester.dragFrom(visibleDragStart, const Offset(0, -180));
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('queue_autoplay_item_0')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('queue_autoplay_item_0')),
            matching: find.byIcon(Icons.drag_handle_rounded),
          ),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('ytm_track_more_btn_auto_1')));
        await _pumpFrames(tester, count: 16);
        expect(
          find.byKey(const Key('track_menu_remove_from_queue')),
          findsNothing,
        );
        Navigator.of(tester.element(find.byType(FullScreenPlayerScreen))).pop();
        await _pumpFrames(tester, count: 16);

        expect(env.audio.setSourceCallCount, setsBefore);
      },
    );

    testWidgets(
      'removing a downloaded song keeps its offline record and remaining download badges intact',
      (tester) async {
        final queue = _makeQueue(3);
        final store = InMemoryOfflineMediaStore();
        for (final track in [queue[0], queue[1]]) {
          await store.saveTrack(
            record: DownloadedTrackRecord(
              track: track,
              mimeType: 'audio/mp4',
              audioSizeBytes: 1024,
              durationMs: 180000,
              downloadedAt: DateTime.utc(2026, 12, 29),
            ),
            audioBytes: Uint8List.fromList([1, 2, 3, 4]),
          );
        }

        final env = await _pumpPlayerWithQueue(
          tester,
          size: const Size(390, 844),
          queue: queue,
          initialIndex: 0,
          offlineStore: store,
        );
        // Ensure DownloadController loaded records from offlineStore.
        await _pumpFrames(tester, count: 16);

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        final pageView = find.byKey(const Key('queue_sheet_pageview'));
        expect(
          find.descendant(
            of: pageView,
            matching: find.byIcon(Icons.download_done_rounded),
          ),
          findsNWidgets(2),
        );

        // Remove downloaded queue[1] from the queue.
        await tester.tap(find.byKey(const Key('ytm_track_more_btn_q_track_1')));
        await _pumpFrames(tester, count: 16);
        await tester.tap(find.byKey(const Key('track_menu_remove_from_queue')));
        await _pumpFrames(tester, count: 16);

        // Offline record is NOT deleted and remaining downloaded row keeps its badge.
        expect(
          env.container
              .read(downloadControllerProvider)
              .isDownloaded('q_track_1'),
          isTrue,
        );
        expect(await store.getRecord('q_track_1'), isNotNull);
        expect(
          find.descendant(
            of: pageView,
            matching: find.byIcon(Icons.download_done_rounded),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('hides drag handles on Google TV while keeping menu removal', (
      tester,
    ) async {
      final queue = _makeQueue(3);
      final env = await _pumpPlayerWithQueue(
        tester,
        size: const Size(1280, 720),
        queue: queue,
        initialIndex: 0,
        tvMode: true,
      );

      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 24);

      expect(find.byKey(const Key('queue_reorder_handle_0')), findsNothing);
      expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);

      // Menu removal still works on TV.
      await tester.tap(find.byKey(const Key('ytm_track_more_btn_q_track_1')));
      await _pumpFrames(tester, count: 16);
      await tester.tap(find.byKey(const Key('track_menu_remove_from_queue')));
      await _pumpFrames(tester, count: 16);
      expect(
        env.container
            .read(playerControllerProvider)
            .queue
            .map((t) => t.videoId)
            .toList(),
        ['q_track_0', 'q_track_2'],
      );
    });

    for (final cfg in const [
      (
        name: '360pt width + text scale 1.3',
        size: Size(360, 780),
        locale: Locale('en'),
        scale: 1.3,
      ),
      (
        name: '360pt width + RTL (ar) + text scale 1.3',
        size: Size(360, 780),
        locale: Locale('ar'),
        scale: 1.3,
      ),
      (
        name: 'landscape 915x412',
        size: Size(915, 412),
        locale: Locale('ja'),
        scale: 1.0,
      ),
    ]) {
      testWidgets('queue layout holds without overflow (${cfg.name})', (
        tester,
      ) async {
        final queue = [
          for (var i = 0; i < 6; i++)
            YtmTrack(
              videoId: 'long_$i',
              title: 'A Very Long Track Title That Should Ellipsize Cleanly $i',
              artist: 'Very Long Artist Name With Album Info $i',
              durationSeconds: 215,
            ),
        ];

        await _pumpPlayerWithQueue(
          tester,
          size: cfg.size,
          queue: queue,
          initialIndex: 2,
          locale: cfg.locale,
          textScale: cfg.scale,
        );
        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 24);

        final handle = find.byKey(const Key('queue_reorder_handle_2'));
        expect(handle, findsOneWidget);
        final rect = tester.getRect(handle);
        expect(rect.width, greaterThanOrEqualTo(kMinTapTarget));
        expect(rect.height, greaterThanOrEqualTo(kMinTapTarget));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
