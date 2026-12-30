import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_episode_actions.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

YtmTrack _song(String id) => YtmTrack(
  videoId: id,
  title: 'Song $id',
  artist: 'Artist',
  durationSeconds: 180,
);

YtmTrack _episode(String id) => YtmTrack(
  videoId: id,
  title: 'Episode $id',
  artist: 'Podcast',
  durationSeconds: 1800,
  itemType: YtmItemType.video,
  musicVideoType: YtmMusicVideoType.podcastEpisode,
  episodeBrowseId: 'MPED$id',
);

DownloadedTrackRecord _saved(YtmTrack track) => DownloadedTrackRecord(
  track: track,
  mimeType: 'audio/mp4',
  audioSizeBytes: 1024,
  downloadedAt: DateTime.utc(2026, 12, 30),
);

class _FakeYtmApiClient implements YtmApiClient {
  _FakeYtmApiClient(this.tracks);

  final List<YtmTrack> tracks;

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => Stream.value(
    YtmCollectionPage(
      items: tracks,
      header: const YtmCollectionHeader(title: 'Queued Album'),
      isComplete: true,
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDownloadController extends DownloadController {
  _FakeDownloadController(this._initial);

  final DownloadsState _initial;
  final List<String> cancelledIds = [];
  final List<String> downloadedIds = [];
  final List<String> deletedIds = [];

  @override
  DownloadsState build() => _initial;

  @override
  void cancelDownload(String videoId) {
    cancelledIds.add(videoId);
  }

  @override
  Future<void> downloadTrack(
    YtmTrack track, {
    bool isManualSingle = true,
  }) async {
    downloadedIds.add(track.videoId);
  }

  @override
  Future<void> deleteDownload(String videoId) async {
    deletedIds.add(videoId);
  }
}

class _FakePlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();
}

Future<_FakeDownloadController> _pump(
  WidgetTester tester, {
  required DownloadsState downloadsState,
  required Widget home,
  List<YtmTrack> browseTracks = const [],
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) async {
  SharedPreferences.setMockInitialValues({});
  final downloads = _FakeDownloadController(downloadsState);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        downloadControllerProvider.overrideWith(() => downloads),
        playerControllerProvider.overrideWith(_FakePlayerController.new),
        ytmInnerTubeClientProvider.overrideWithValue(
          _FakeYtmApiClient(browseTracks),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        locale: locale,
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pump();
  return downloads;
}

void main() {
  group('DownloadsState.isRunning vs isDownloading', () {
    test(
      'separates running from queued while keeping isDownloading inclusive',
      () {
        final run = _song('run');
        final wait = _song('wait');
        final failed = _song('failed');
        final done = _song('done');

        final state = DownloadsState(
          isLoaded: true,
          activeTasks: {
            run.videoId: DownloadProgress(
              track: run,
              progress: 0.4,
              status: DownloadTaskStatus.downloading,
            ),
            wait.videoId: DownloadProgress(
              track: wait,
              status: DownloadTaskStatus.queued,
            ),
            failed.videoId: DownloadProgress(
              track: failed,
              status: DownloadTaskStatus.failed,
            ),
            done.videoId: DownloadProgress(
              track: done,
              status: DownloadTaskStatus.completed,
            ),
          },
        );

        expect(state.isRunning('run'), isTrue);
        expect(state.isDownloading('run'), isTrue);
        expect(state.isRunning('wait'), isFalse);
        expect(state.isDownloading('wait'), isTrue);
        expect(state.isRunning('failed'), isFalse);
        expect(state.isDownloading('failed'), isFalse);
        expect(state.isRunning('done'), isFalse);
        expect(state.isDownloading('done'), isFalse);
        expect(state.isRunning('missing'), isFalse);
        expect(state.isDownloading('missing'), isFalse);
      },
    );
  });

  group('YtmTrackTile download indicators', () {
    testWidgets(
      'shows progress ring only for running track and clock icon for waiting tracks',
      (tester) async {
        final running = _song('run_1');
        final waiting1 = _song('wait_1');
        final waitingRetry = _song('wait_retry');
        final saved = _song('saved_1');
        final idle = _song('idle_1');

        await _pump(
          tester,
          downloadsState: DownloadsState(
            isLoaded: true,
            items: {saved.videoId: _saved(saved)},
            activeTasks: {
              running.videoId: DownloadProgress(
                track: running,
                progress: 0.4,
                status: DownloadTaskStatus.downloading,
                priority: DownloadPriority.manual,
                sequence: 1,
              ),
              waiting1.videoId: DownloadProgress(
                track: waiting1,
                status: DownloadTaskStatus.queued,
                priority: DownloadPriority.manual,
                sequence: 2,
              ),
              waitingRetry.videoId: DownloadProgress(
                track: waitingRetry,
                status: DownloadTaskStatus.queued,
                priority: DownloadPriority.smart,
                sequence: 3,
                retryAt: DateTime.utc(2026, 12, 30, 12),
                retryCount: 1,
              ),
            },
          ),
          home: Scaffold(
            body: ListView(
              children: [
                YtmTrackTile(key: const Key('tile_run'), track: running),
                YtmTrackTile(key: const Key('tile_wait1'), track: waiting1),
                YtmTrackTile(
                  key: const Key('tile_wait_retry'),
                  track: waitingRetry,
                ),
                YtmTrackTile(key: const Key('tile_saved'), track: saved),
                YtmTrackTile(key: const Key('tile_idle'), track: idle),
              ],
            ),
          ),
        );

        // Only the running track has a spinner across the entire list.
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('tile_run')),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('tile_run')),
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsNothing,
        );

        // Waiting tracks (including retry-waiting) show the still clock icon.
        for (final keyName in ['tile_wait1', 'tile_wait_retry']) {
          final tile = find.byKey(Key(keyName));
          expect(
            find.descendant(
              of: tile,
              matching: find.byIcon(Icons.schedule_rounded),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: tile,
              matching: find.byType(CircularProgressIndicator),
            ),
            findsNothing,
          );
        }

        // Saved and idle tracks keep their existing indicators.
        expect(
          find.descendant(
            of: find.byKey(const Key('tile_saved')),
            matching: find.byIcon(Icons.download_done_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('tile_idle')),
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('tile_idle')),
            matching: find.byIcon(Icons.download_done_rounded),
          ),
          findsNothing,
        );
      },
    );

    for (final (name, size, locale, scale) in [
      ('360pt 1.3x', const Size(360, 640), const Locale('en'), 1.3),
      ('RTL ar 1.3x', const Size(360, 640), const Locale('ar'), 1.3),
      ('landscape', const Size(915, 412), const Locale('ja'), 1.0),
    ]) {
      testWidgets('waiting track tile fits $name', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final waiting = _song('layout_wait');
        await _pump(
          tester,
          locale: locale,
          textScale: scale,
          downloadsState: DownloadsState(
            isLoaded: true,
            activeTasks: {
              waiting.videoId: DownloadProgress(
                track: waiting,
                status: DownloadTaskStatus.queued,
                priority: DownloadPriority.singleManual,
                sequence: 1,
              ),
            },
          ),
          home: Scaffold(body: YtmTrackTile(track: waiting)),
        );

        expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('EpisodeDownloadButton download indicators', () {
    testWidgets(
      'shows clock without ring while waiting, and cancels when tapped',
      (tester) async {
        final waitingEp = _episode('ep_wait');
        final runningEp = _episode('ep_run');
        final savedEp = _episode('ep_saved');
        final idleEp = _episode('ep_idle');

        final downloads = await _pump(
          tester,
          downloadsState: DownloadsState(
            isLoaded: true,
            items: {savedEp.videoId: _saved(savedEp)},
            activeTasks: {
              waitingEp.videoId: DownloadProgress(
                track: waitingEp,
                status: DownloadTaskStatus.queued,
                priority: DownloadPriority.singleManual,
                sequence: 2,
              ),
              runningEp.videoId: DownloadProgress(
                track: runningEp,
                progress: 0.5,
                status: DownloadTaskStatus.downloading,
                priority: DownloadPriority.singleManual,
                sequence: 1,
              ),
            },
          ),
          home: Scaffold(
            body: Row(
              children: [
                EpisodeDownloadButton(
                  key: const Key('ep_btn_wait'),
                  track: waitingEp,
                ),
                EpisodeDownloadButton(
                  key: const Key('ep_btn_run'),
                  track: runningEp,
                ),
                EpisodeDownloadButton(
                  key: const Key('ep_btn_saved'),
                  track: savedEp,
                ),
                EpisodeDownloadButton(
                  key: const Key('ep_btn_idle'),
                  track: idleEp,
                ),
              ],
            ),
          ),
        );

        final waitBtn = find.byKey(const Key('ep_btn_wait'));
        expect(
          find.descendant(
            of: waitBtn,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: waitBtn,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: waitBtn,
            matching: find.byIcon(Icons.close_rounded),
          ),
          findsNothing,
        );
        final waitSemantics = tester.widget<Semantics>(
          find.descendant(of: waitBtn, matching: find.byType(Semantics)).first,
        );
        expect(waitSemantics.properties.label, 'Cancel download');

        await tester.tap(waitBtn);
        await tester.pump();
        expect(downloads.cancelledIds, ['ep_wait']);

        final runBtn = find.byKey(const Key('ep_btn_run'));
        expect(
          find.descendant(
            of: runBtn,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: runBtn,
            matching: find.byIcon(Icons.close_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: runBtn,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsNothing,
        );

        await tester.tap(runBtn);
        await tester.pump();
        expect(downloads.cancelledIds, ['ep_wait', 'ep_run']);

        expect(
          find.descendant(
            of: find.byKey(const Key('ep_btn_saved')),
            matching: find.byIcon(Icons.download_done_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('ep_btn_idle')),
            matching: find.byIcon(Icons.download_rounded),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('YtmCollectionScreen download-all button', () {
    testWidgets(
      'shows clock when all queued tracks are waiting and ring when one runs',
      (tester) async {
        final t1 = _song('col_t1');
        final t2 = _song('col_t2');
        final args = const YtmCollectionRouteArgs(
          title: 'Queued Album',
          browseId: 'MPREb_queued',
          isPlaylist: false,
        );

        // Only waiting tracks: header button shows clock, not spinner.
        await _pump(
          tester,
          browseTracks: [t1, t2],
          downloadsState: DownloadsState(
            isLoaded: true,
            activeTasks: {
              t1.videoId: DownloadProgress(
                track: t1,
                status: DownloadTaskStatus.queued,
                priority: DownloadPriority.manual,
                sequence: 2,
              ),
              t2.videoId: DownloadProgress(
                track: t2,
                status: DownloadTaskStatus.queued,
                priority: DownloadPriority.manual,
                sequence: 3,
              ),
            },
          ),
          home: YtmCollectionScreen(args: args),
        );
        await tester.pump();

        final headerBtn = find.byKey(const Key('collection_download_all_btn'));
        expect(headerBtn, findsOneWidget);
        expect(
          find.descendant(
            of: headerBtn,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: headerBtn,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        // One track running: header button shows spinner, not clock.
        await _pump(
          tester,
          browseTracks: [t1, t2],
          downloadsState: DownloadsState(
            isLoaded: true,
            activeTasks: {
              t1.videoId: DownloadProgress(
                track: t1,
                progress: 0.3,
                status: DownloadTaskStatus.downloading,
                priority: DownloadPriority.manual,
                sequence: 1,
              ),
              t2.videoId: DownloadProgress(
                track: t2,
                status: DownloadTaskStatus.queued,
                priority: DownloadPriority.manual,
                sequence: 2,
              ),
            },
          ),
          home: YtmCollectionScreen(args: args),
        );
        await tester.pump();

        expect(
          find.descendant(
            of: headerBtn,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: headerBtn,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsNothing,
        );
      },
    );
  });
}
