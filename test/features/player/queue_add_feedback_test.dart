import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_messages.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/queue_add_feedback.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/library_collection_menu.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _TestApi implements YtmApiClient {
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

const _songA = YtmTrack(
  videoId: 'song_a',
  title: 'Song A',
  artist: 'Artist A',
  durationSeconds: 180,
);
const _songB = YtmTrack(
  videoId: 'song_b',
  title: 'Song B',
  artist: 'Artist B',
  durationSeconds: 200,
);
const _songC = YtmTrack(
  videoId: 'song_c',
  title: 'Song C',
  artist: 'Artist C',
  durationSeconds: 210,
);
const _explicitSong = YtmTrack(
  videoId: 'exp_1',
  title: 'Explicit Song',
  artist: 'Artist E',
  durationSeconds: 190,
  isExplicit: true,
);
const _explicitSong2 = YtmTrack(
  videoId: 'exp_2',
  title: 'Explicit Song 2',
  artist: 'Artist E',
  durationSeconds: 195,
  isExplicit: true,
);
const _liveTrack = YtmTrack(
  videoId: 'live_1',
  title: 'Live Stream',
  artist: 'Channel',
  liveKind: YtmLiveKind.live,
  isExplicit: true,
);
const _nonPlayableItem = YtmTrack(
  videoId: '',
  title: 'Album Item',
  artist: 'Artist',
  browseId: 'MPREb_1',
);

Future<void> _pumpFrames(WidgetTester tester, {int count = 12}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 40));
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

Future<ProviderContainer> _createContainer() async {
  final audio = MockAudioBackend();
  final video = MockVideoBackend();
  addTearDown(() async {
    await audio.dispose();
    await video.dispose();
  });
  final container = ProviderContainer(
    overrides: [
      onlineCheckerProvider.overrideWithValue(() async => true),
      ytmInnerTubeClientProvider.overrideWithValue(_TestApi()),
      audioBackendProvider.overrideWithValue(audio),
      videoBackendProvider.overrideWithValue(video),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      authControllerProvider.overrideWith(_SignedOutAuth.new),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: const []),
      ),
      isTvModeProvider.overrideWithValue(false),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('QueueAddResult from PlayerController (#322)', () {
    test('single-track enqueueNext and addToQueue return accurate results', () async {
      final container = await _createContainer();
      final controller = container.read(playerControllerProvider.notifier);

      // Empty queue: starts playback immediately.
      final startedNext = controller.enqueueNext(_songA);
      expect(
        startedNext,
        const QueueAddResult(addedCount: 1, startedPlayback: true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a'],
      );

      // Non-empty queue: inserts next / appends at tail.
      final addedNext = controller.enqueueNext(_songB);
      expect(addedNext, const QueueAddResult(addedCount: 1));
      final addedTail = controller.addToQueue(_songC);
      expect(addedTail, const QueueAddResult(addedCount: 1));
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b', 'song_c'],
      );

      // Explicit hidden: returns hiddenExplicit=true and does not alter queue.
      await container.read(hideExplicitProvider.notifier).setEnabled(true);
      expect(
        controller.enqueueNext(_explicitSong),
        const QueueAddResult(addedCount: 0, hiddenExplicit: true),
      );
      expect(
        controller.addToQueue(_explicitSong),
        const QueueAddResult(addedCount: 0, hiddenExplicit: true),
      );
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b', 'song_c'],
      );

      // Live stream (even if marked explicit) or non-playable: hiddenExplicit=false.
      expect(
        controller.enqueueNext(_liveTrack),
        const QueueAddResult(addedCount: 0),
      );
      expect(
        controller.addToQueue(_nonPlayableItem),
        const QueueAddResult(addedCount: 0),
      );
    });

    test(
      'empty queue addToQueue starts playback and returns startedPlayback',
      () async {
        final container = await _createContainer();
        final controller = container.read(playerControllerProvider.notifier);

        final result = controller.addToQueue(_songA);
        expect(
          result,
          const QueueAddResult(addedCount: 1, startedPlayback: true),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(
          container.read(playerControllerProvider).queue.map((t) => t.videoId),
          ['song_a'],
        );
      },
    );

    test('multi-track enqueueNextAll and addAllToQueue report filtered counts and reasons', () async {
      final container = await _createContainer();
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(_songA, queue: const [_songA]);
      await container.read(hideExplicitProvider.notifier).setEnabled(true);

      // Partial filtering: only clean songs count; hiddenExplicit stays false.
      final partialNext = controller.enqueueNextAll([
        _songB,
        _explicitSong,
        _liveTrack,
        _nonPlayableItem,
      ]);
      expect(partialNext, const QueueAddResult(addedCount: 1));
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b'],
      );

      // All non-live playable songs excluded by explicit setting -> hiddenExplicit=true.
      final allExplicit = controller.addAllToQueue([
        _explicitSong,
        _explicitSong2,
        _liveTrack,
      ]);
      expect(
        allExplicit,
        const QueueAddResult(addedCount: 0, hiddenExplicit: true),
      );
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b'],
      );

      // Only live / non-playable tracks -> hiddenExplicit=false.
      expect(
        controller.enqueueNextAll([_liveTrack, _nonPlayableItem]),
        const QueueAddResult(addedCount: 0),
      );
      expect(
        controller.addAllToQueue(const []),
        const QueueAddResult(addedCount: 0),
      );
    });
  });

  group('queueAddFeedbackMessage (#322)', () {
    test('resolves exact messages for ja and en', () async {
      final ja = await AppLocalizations.delegate.load(const Locale('ja'));
      final en = await AppLocalizations.delegate.load(const Locale('en'));

      expect(
        queueAddFeedbackMessage(
          ja,
          const QueueAddResult(addedCount: 1),
          playNext: true,
        ),
        '1 曲を次に再生します',
      );
      expect(
        queueAddFeedbackMessage(
          ja,
          const QueueAddResult(addedCount: 1, startedPlayback: true),
          playNext: true,
        ),
        '1 曲をキューに追加しました',
      );
      expect(
        queueAddFeedbackMessage(
          ja,
          const QueueAddResult(addedCount: 1),
          playNext: false,
        ),
        '1 曲をキューに追加しました',
      );
      expect(
        queueAddFeedbackMessage(
          ja,
          const QueueAddResult(addedCount: 0, hiddenExplicit: true),
          playNext: true,
        ),
        '「露骨な表現を含む曲を非表示」がオンのため、追加しませんでした',
      );
      expect(
        queueAddFeedbackMessage(
          ja,
          const QueueAddResult(addedCount: 0),
          playNext: false,
        ),
        '再生できる曲がありません',
      );

      expect(
        queueAddFeedbackMessage(
          en,
          const QueueAddResult(addedCount: 1),
          playNext: true,
        ),
        '1 song will play next',
      );
      expect(
        queueAddFeedbackMessage(
          en,
          const QueueAddResult(addedCount: 1, startedPlayback: true),
          playNext: true,
        ),
        'Added 1 song to the queue',
      );
      expect(
        queueAddFeedbackMessage(
          en,
          const QueueAddResult(addedCount: 0, hiddenExplicit: true),
          playNext: false,
        ),
        'Not added because “Hide explicit songs” is on',
      );
      expect(
        queueAddFeedbackMessage(
          en,
          const QueueAddResult(addedCount: 0),
          playNext: true,
        ),
        'No playable songs',
      );
    });
  });

  group('Track menu single-track queue feedback (#322)', () {
    testWidgets('Play next shows notification when queue is non-empty', (
      tester,
    ) async {
      _setViewport(tester, const Size(390, 844));
      final container = await _createContainer();
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_songA, queue: const [_songA]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ja'),
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: YtmTrackTile(track: _songB)),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('track_menu_play_next')));
      await _pumpFrames(tester);

      expect(find.text('1 曲を次に再生します'), findsOneWidget);
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_a', 'song_b'],
      );
    });

    testWidgets('Play next on empty queue starts playback and reports added', (
      tester,
    ) async {
      _setViewport(tester, const Size(390, 844));
      final container = await _createContainer();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ja'),
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: YtmTrackTile(track: _songB)),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('track_menu_play_next')));
      await _pumpFrames(tester);

      expect(find.text('1 曲をキューに追加しました'), findsOneWidget);
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['song_b'],
      );
    });

    testWidgets('Add to queue shows notification when queue is non-empty', (
      tester,
    ) async {
      _setViewport(tester, const Size(390, 844));
      final container = await _createContainer();
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_songA, queue: const [_songA]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ja'),
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: YtmTrackTile(track: _songB)),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('track_menu_add_to_queue')));
      await _pumpFrames(tester);

      expect(find.text('1 曲をキューに追加しました'), findsOneWidget);
    });

    testWidgets(
      'Hidden explicit track shows setting reason and keeps queue unchanged',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final container = await _createContainer();
        await container
            .read(playerControllerProvider.notifier)
            .playTrack(_songA, queue: const [_songA]);
        await container.read(hideExplicitProvider.notifier).setEnabled(true);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              locale: const Locale('ja'),
              theme: buildYtmDarkTheme(),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: YtmTrackTile(track: _explicitSong)),
            ),
          ),
        );
        await _pumpFrames(tester);

        // Play next
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const Key('track_menu_play_next')));
        await _pumpFrames(tester);

        expect(find.text('「露骨な表現を含む曲を非表示」がオンのため、追加しませんでした'), findsOneWidget);
        expect(
          container.read(playerControllerProvider).queue.map((t) => t.videoId),
          ['song_a'],
        );

        // Add to queue
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const Key('track_menu_add_to_queue')));
        await _pumpFrames(tester);

        expect(find.text('「露骨な表現を含む曲を非表示」がオンのため、追加しませんでした'), findsOneWidget);
        expect(
          container.read(playerControllerProvider).queue.map((t) => t.videoId),
          ['song_a'],
        );
      },
    );
  });

  group('Player menu single-track queue feedback (#322)', () {
    testWidgets('Play next shows notification', (tester) async {
      _setViewport(tester, const Size(390, 844));
      final container = await _createContainer();
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_songA, queue: const [_songA]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ja'),
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: FullScreenPlayerScreen()),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('player_menu_play_next')));
      await _pumpFrames(tester);

      expect(find.text('1 曲を次に再生します'), findsOneWidget);
    });

    testWidgets('Add to queue shows notification', (tester) async {
      _setViewport(tester, const Size(390, 844));
      final container = await _createContainer();
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_songA, queue: const [_songA]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ja'),
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: FullScreenPlayerScreen()),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('player_menu_add_to_queue')));
      await _pumpFrames(tester);

      expect(find.text('1 曲をキューに追加しました'), findsOneWidget);
    });

    testWidgets(
      'Hidden explicit current track shows setting reason from player menu',
      (tester) async {
        _setViewport(tester, const Size(390, 844));
        final container = await _createContainer();
        await container
            .read(playerControllerProvider.notifier)
            .playTrack(_explicitSong, queue: const [_explicitSong]);
        await container.read(hideExplicitProvider.notifier).setEnabled(true);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              locale: const Locale('ja'),
              theme: buildYtmDarkTheme(),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: FullScreenPlayerScreen()),
            ),
          ),
        );
        await _pumpFrames(tester);

        await tester.tap(find.byKey(const Key('player_more_btn')));
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const Key('player_menu_add_to_queue')));
        await _pumpFrames(tester);

        expect(find.text('「露骨な表現を含む曲を非表示」がオンのため、追加しませんでした'), findsOneWidget);
        expect(
          container.read(playerControllerProvider).queue.map((t) => t.videoId),
          ['exp_1'],
        );
      },
    );
  });

  group('Collection menu queue feedback (#322)', () {
    Future<void> pumpCollectionMenuButton(
      WidgetTester tester,
      ProviderContainer container,
      List<YtmTrack> tracks,
    ) async {
      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ja'),
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  key: const Key('open_collection_menu'),
                  onPressed: () => showLibraryCollectionMenu(
                    context,
                    ref,
                    LibraryCollectionTarget(
                      kind: LibraryCollectionKind.playlist,
                      title: 'Test Playlist',
                      browseId: 'VLPL_test',
                      knownTracks: tracks,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
    }

    testWidgets('reports exact added count when no tracks are excluded', (
      tester,
    ) async {
      final container = await _createContainer();
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_songA, queue: const [_songA]);
      await pumpCollectionMenuButton(tester, container, const [_songB, _songC]);

      await tester.tap(find.byKey(const Key('open_collection_menu')));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('collection_menu_playNext')));
      await _pumpFrames(tester);

      expect(find.text('2 曲を次に再生します'), findsOneWidget);
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.duration, const Duration(seconds: 2));
    });

    testWidgets(
      'reports filtered count when some tracks are excluded by explicit setting',
      (tester) async {
        final container = await _createContainer();
        await container
            .read(playerControllerProvider.notifier)
            .playTrack(_songA, queue: const [_songA]);
        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await pumpCollectionMenuButton(tester, container, const [
          _songB,
          _explicitSong,
          _songC,
        ]);

        await tester.tap(find.byKey(const Key('open_collection_menu')));
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const Key('collection_menu_addToQueue')));
        await _pumpFrames(tester);

        expect(find.text('2 曲をキューに追加しました'), findsOneWidget);
        expect(
          container.read(playerControllerProvider).queue.map((t) => t.videoId),
          ['song_a', 'song_b', 'song_c'],
        );
      },
    );

    testWidgets(
      'shows setting reason for 3s when all tracks are excluded by explicit setting',
      (tester) async {
        final container = await _createContainer();
        await container
            .read(playerControllerProvider.notifier)
            .playTrack(_songA, queue: const [_songA]);
        await container.read(hideExplicitProvider.notifier).setEnabled(true);
        await pumpCollectionMenuButton(tester, container, const [
          _explicitSong,
          _explicitSong2,
        ]);

        await tester.tap(find.byKey(const Key('open_collection_menu')));
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const Key('collection_menu_addToQueue')));
        await _pumpFrames(tester);

        expect(find.text('「露骨な表現を含む曲を非表示」がオンのため、追加しませんでした'), findsOneWidget);
        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.duration, const Duration(seconds: 3));
        expect(
          container.read(playerControllerProvider).queue.map((t) => t.videoId),
          ['song_a'],
        );
      },
    );

    testWidgets('shows no playable songs for 3s when only live tracks remain', (
      tester,
    ) async {
      final container = await _createContainer();
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(_songA, queue: const [_songA]);
      await container.read(hideExplicitProvider.notifier).setEnabled(true);
      await pumpCollectionMenuButton(tester, container, const [_liveTrack]);

      await tester.tap(find.byKey(const Key('open_collection_menu')));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('collection_menu_playNext')));
      await _pumpFrames(tester);

      expect(find.text('再生できる曲がありません'), findsOneWidget);
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.duration, const Duration(seconds: 3));
    });
  });

  group('Layout and 18-locale fit for hidden explicit notification (#322)', () {
    Future<void> verifyReasonNotificationFits(
      WidgetTester tester, {
      required Locale locale,
      required Size size,
      double textScale = 1.3,
    }) async {
      _setViewport(tester, size);
      late String expectedText;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: locale,
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  key: const Key('show_reason'),
                  onPressed: () {
                    final l10n = context.l10n;
                    expectedText = queueAddFeedbackMessage(
                      l10n,
                      const QueueAddResult(addedCount: 0, hiddenExplicit: true),
                      playNext: true,
                    );
                    showQueueAddFeedback(
                      AppMessagePresenter.of(context),
                      l10n,
                      const QueueAddResult(addedCount: 0, hiddenExplicit: true),
                      playNext: true,
                    );
                  },
                  child: const Text('show'),
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester, count: 4);

      await tester.tap(find.byKey(const Key('show_reason')));
      await _pumpFrames(tester);

      expect(
        tester.takeException(),
        isNull,
        reason: 'No overflow for $locale at $size (scale $textScale)',
      );
      final textFinder = find.text(expectedText);
      expect(textFinder, findsOneWidget);
      final snackRect = tester.getRect(find.byType(SnackBar));
      expect(snackRect.left, greaterThanOrEqualTo(0));
      expect(snackRect.right, lessThanOrEqualTo(size.width + 0.5));
      expect(snackRect.top, greaterThanOrEqualTo(0));
      expect(snackRect.bottom, lessThanOrEqualTo(size.height + 0.5));
      expect(
        expectedText.length,
        lessThanOrEqualTo(70),
        reason: 'Keep localized reason concise for 3-line 360pt fit: $locale',
      );
      // In Flutter's Ahem test font every character is 1em square (matching CJK
      // full-width glyphs, ~2x wider than proportional Latin/Arabic). Verify
      // exact 3-line non-truncation for full-width scripts and landscape widths.
      final checkAhemLines =
          size.width >= 600 ||
          const {'ja', 'ko', 'zh'}.contains(locale.languageCode);
      if (checkAhemLines) {
        final renderParagraph = tester.renderObject<RenderParagraph>(
          textFinder,
        );
        expect(
          renderParagraph.didExceedMaxLines,
          isFalse,
          reason:
              'Reason notification exceeded 3 lines for $locale at $size '
              '(scale $textScale): "$expectedText"',
        );
      }
    }

    testWidgets(
      'all 18 locales fit within 3 lines at 360pt width and 1.3x text scale',
      (tester) async {
        for (final locale in AppLocalizations.supportedLocales) {
          await verifyReasonNotificationFits(
            tester,
            locale: locale,
            size: const Size(360, 640),
            textScale: 1.3,
          );
        }
      },
    );

    testWidgets(
      'RTL (ar) and landscape (915x412) at 1.3x text scale fit without overflow',
      (tester) async {
        await verifyReasonNotificationFits(
          tester,
          locale: const Locale('ar'),
          size: const Size(360, 640),
          textScale: 1.3,
        );
        await verifyReasonNotificationFits(
          tester,
          locale: const Locale('ja'),
          size: const Size(915, 412),
          textScale: 1.3,
        );
        await verifyReasonNotificationFits(
          tester,
          locale: const Locale('ar'),
          size: const Size(915, 412),
          textScale: 1.3,
        );
      },
    );
  });
}
