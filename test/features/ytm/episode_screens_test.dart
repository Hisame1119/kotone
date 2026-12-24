import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_podcast_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_podcast_parser.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_episode_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_artist_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_episode_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_podcast_show_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/library_collection_menu.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_shelf_section.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

import 'podcast_fixtures.dart';

const _id = 'aaaaaaaaaaa';
const _track = YtmTrack(
  videoId: _id,
  title: 'Finder',
  artist: 'Luna',
  durationSeconds: 200,
  itemType: YtmItemType.video,
  musicVideoType: YtmMusicVideoType.podcastEpisode,
  episodeBrowseId: 'MPED$_id',
);

class _Auth extends AuthController {
  _Auth(this.signedIn);

  final bool signedIn;

  void switchAccount() => state = YtmAuthState(
    credentials: YtmAuthCredentials(
      rawCookie: 'SAPISID=b',
      sapisid: 'b',
      savedAt: DateTime.utc(2026, 2),
      accountName: 'Other',
      accountHandle: '@other',
    ),
  );

  @override
  YtmAuthState build() => signedIn
      ? YtmAuthState(
          credentials: YtmAuthCredentials(
            rawCookie: 'SAPISID=a',
            sapisid: 'a',
            savedAt: DateTime.utc(2026),
          ),
        )
      : const YtmAuthState();
}

class _Player extends PlayerController {
  /// Queue and start position, as in `a,b@1000`. The queue is `next` when it is
  /// left to watch-next.
  final List<String> played = [];
  final List<List<String>> queues = [];
  int toggles = 0;

  @override
  PlayerQueueState build() => const PlayerQueueState();

  @override
  Future<void> playTrack(
    YtmTrack track, {
    int startPositionMs = 0,
    List<YtmTrack>? queue,
    String? overrideStreamUrl,
    String? fallbackStreamUrl,
    bool fetchWatchNextContext = true,
    bool routeLiveToStation = true,
  }) async {
    final ids = queue?.map((t) => t.videoId).join(',') ?? 'next';
    played.add('$ids@$startPositionMs');
    state = PlayerQueueState(
      queue: queue ?? [track],
      currentIndex: 0,
      status: PlayerPlaybackStatus.playing,
    );
  }

  @override
  Future<void> playQueue(
    List<YtmTrack> tracks, {
    int initialIndex = 0,
    bool autoPlay = true,
  }) async => queues.add([for (final t in tracks) t.videoId]);

  @override
  Future<void> togglePlayPause() async {
    toggles++;
    state = state.copyWith(
      status: state.isPlaying
          ? PlayerPlaybackStatus.paused
          : PlayerPlaybackStatus.playing,
    );
  }
}

class _Downloads extends DownloadController {
  _Downloads(this.ids);

  final Set<String> ids;
  final List<String> requested = [];

  @override
  DownloadsState build() => DownloadsState(
    items: {
      for (final id in ids)
        id: DownloadedTrackRecord(
          track: _track.copyWith(videoId: id),
          mimeType: 'audio/mp4',
          audioSizeBytes: 1,
          downloadedAt: DateTime.utc(2026),
        ),
    },
  );

  @override
  Future<void> downloadTrack(YtmTrack track) async =>
      requested.add(track.videoId);
}

class _Client implements YtmApiClient, YtmPodcastApi, YtmPlaylistApi {
  Future<YtmEpisodeDetail> Function() episode = () async =>
      YtmPodcastParser.parseEpisodeDetail(episodeResponse(), videoId: _id)!;
  Map<String, dynamic> Function() show = () => showResponse(rows: const []);
  Future<Map<String, dynamic>> Function(String token) list = (_) async =>
      listResponse();
  YtmArtistPage artist = const YtmArtistPage(name: 'Luna');

  final List<String> tokens = [];
  final List<(String, bool, String?)> saves = [];
  final List<bool> librarySaves = [];
  bool saveFails = false;
  Completer<void>? saveGate;

  @override
  Future<YtmEpisodeDetail> fetchEpisode(
    String episodeBrowseId, {
    CancelToken? cancelToken,
  }) => episode();

  @override
  Future<YtmPodcastShowPage> fetchPodcastShow(
    String showBrowseId, {
    CancelToken? cancelToken,
  }) async {
    tokens.add(showBrowseId);
    return YtmPodcastParser.parseShow(show())!;
  }

  @override
  Future<YtmEpisodeList> fetchPodcastEpisodes(
    String token, {
    CancelToken? cancelToken,
  }) async {
    tokens.add(token);
    return YtmPodcastParser.parseEpisodeList(await list(token));
  }

  @override
  Future<void> setEpisodeSavedForLater(
    String videoId, {
    required bool saved,
    String? markUnplayedToken,
    CancelToken? cancelToken,
  }) async {
    saves.add((videoId, saved, markUnplayedToken));
    await saveGate?.future;
    if (saveFails) throw const YtmPlaylistException('save');
  }

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async => librarySaves.add(saved);

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => artist;

  @override
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async =>
      const [];

  List<YtmShelf> home = const [];
  List<YtmTrack> found = const [];
  List<YtmTrack> library = const [];

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async => home;

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => found;

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async => YtmLibraryPage(items: library);

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Bench {
  _Bench({
    this.signedIn = true,
    Set<String> downloaded = const {},
    this.locale = const Locale('en'),
    this.textScale = 1,
  }) : downloads = _Downloads(downloaded);

  final bool signedIn;
  final Locale locale;
  final double textScale;
  late final auth = _Auth(signedIn);
  final client = _Client();
  final player = _Player();
  final _Downloads downloads;
  final List<Uri> links = [];
  final List<String> shared = [];
  final List<String> pushed = [];
  bool linkOpens = true;
  late ProviderContainer container;

  Future<void> pump(WidgetTester tester, Widget home) async {
    SharedPreferences.setMockInitialValues({});
    Widget stub(GoRouterState state, String name) {
      final extra = state.extra;
      pushed.add(switch (extra) {
        final YtmTrack t => '$name:${t.episodeDetailBrowseId}',
        final YtmPodcastShowRouteArgs a => '$name:${a.browseId}',
        final YtmArtistRouteArgs a => '$name:${a.browseId}',
        _ => name,
      });
      return Scaffold(appBar: AppBar(), body: Text('page $name'));
    }

    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(path: '/home', builder: (_, _) => home),
        for (final name in ['episode', 'podcast', 'artist', 'browse', 'search'])
          GoRoute(path: '/$name', builder: (_, state) => stub(state, name)),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(client),
          authControllerProvider.overrideWith(() => auth),
          playerControllerProvider.overrideWith(() => player),
          downloadControllerProvider.overrideWith(() => downloads),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          playerOverlayControllerProvider.overrideWithValue(
            PlayerOverlayController(),
          ),
          episodeLinkLauncherProvider.overrideWithValue((uri) async {
            links.add(uri);
            return linkOpens;
          }),
          ytmShareProvider.overrideWithValue((url, {origin}) async {
            shared.add(url);
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData.dark(),
          locale: locale,
          localizationsDelegates: kAppLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child!,
          ),
          routerConfig: router,
        ),
      ),
    );
    container = ProviderScope.containerOf(
      tester.element(find.byWidget(home)),
      listen: false,
    );
    await settle(tester);
  }

  /// Pumps for a while without requiring spinners to stop.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
      await tester.pump();
    }
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) =>
      tap(tester, find.byKey(Key(key)));
}

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Taps the run of the description that reads [text].
void _tapLink(WidgetTester tester, String text) {
  final rich = tester.widget<Text>(
    find.byKey(const Key('episode_full_description')),
  );
  rich.textSpan!.visitChildren((span) {
    if (span is TextSpan && span.text == text) {
      (span.recognizer! as TapGestureRecognizer).onTap!();
      return false;
    }
    return true;
  });
}

const _episodeScreen = YtmEpisodeScreen(track: _track);
const _showScreen = YtmPodcastShowScreen(
  args: YtmPodcastShowRouteArgs(title: 'Show', browseId: 'VLPL1'),
);

void main() {
  group('episode page', () {
    testWidgets('shows details, resumes, and pauses', (tester) async {
      _size(tester, const Size(400, 1400));
      final b = _Bench();
      await b.pump(tester, _episodeScreen);
      expect(find.byKey(const Key('episode_title')), findsOneWidget);
      expect(find.text('13万回視聴 • 12月4日 • 1:00:40'), findsOneWidget);
      expect(find.text('30:20 left'), findsOneWidget);

      await b.tapKey(tester, 'episode_play_btn');
      expect(b.player.played, ['$_id@1820000']);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      await b.tapKey(tester, 'episode_play_btn');
      expect(b.player.toggles, 1);
      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      await b.tapKey(tester, 'episode_play_btn');
      expect(b.player.toggles, 2);
      expect(b.player.played, hasLength(1));
    });

    testWidgets('links, hashtags, share, download, and artist', (tester) async {
      _size(tester, const Size(400, 1400));
      final b = _Bench();
      await b.pump(tester, _episodeScreen);
      _tapLink(tester, 'https://example.com/');
      await b.settle(tester);
      expect(b.links, [Uri.parse('https://example.com/')]);

      b.linkOpens = false;
      _tapLink(tester, 'https://example.com/');
      await b.settle(tester);
      expect(find.text("Couldn't open the link"), findsOneWidget);

      await b.tapKey(tester, 'episode_share_btn');
      expect(b.shared.single, contains(_id));
      await b.tapKey(tester, 'episode_download_btn');
      expect(b.downloads.requested, [_id]);
      expect(
        find.byKey(const Key('episode_add_to_playlist_btn')),
        findsOneWidget,
      );
      await b.tapKey(tester, 'episode_artist_Luna');
      expect(b.pushed, ['artist:UCluna00000000000000000']);
    });

    testWidgets('a hashtag opens the in-app search', (tester) async {
      _size(tester, const Size(400, 1400));
      final b = _Bench();
      await b.pump(tester, _episodeScreen);
      _tapLink(tester, '#Finder');
      await b.settle(tester);
      expect(b.pushed, ['search']);
      expect(b.container.read(searchRequestProvider), '#finder');
    });

    testWidgets('progress is hidden when there is none', (tester) async {
      final b = _Bench(signedIn: false);
      b.client.episode = () async => YtmPodcastParser.parseEpisodeDetail(
        episodeResponse(percent: 0, signedIn: false),
        videoId: _id,
      )!;
      await b.pump(tester, _episodeScreen);
      expect(find.byKey(const Key('episode_progress_label')), findsNothing);
      await b.tapKey(tester, 'episode_save_btn');
      expect(b.client.saves, isEmpty);
      expect(find.text('Sign in to save episodes'), findsOneWidget);
    });

    testWidgets('saving is optimistic and rolls back on failure', (
      tester,
    ) async {
      _size(tester, const Size(400, 1400));
      final b = _Bench();
      b.client.episode = () async => YtmPodcastParser.parseEpisodeDetail(
        episodeResponse(percent: 100, unplayedToken: 'u'),
        videoId: _id,
      )!;
      await b.pump(tester, _episodeScreen);
      b.client
        ..saveGate = Completer<void>()
        ..saveFails = true;
      await b.tapKey(tester, 'episode_save_btn');
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      // A second tap while it is being sent does nothing.
      await b.tapKey(tester, 'episode_save_btn');
      expect(b.client.saves, [(_id, true, 'u')]);
      b.client.saveGate!.complete();
      await b.settle(tester);
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
      expect(find.text("Couldn't update Episodes for Later"), findsOneWidget);

      b.client
        ..saveGate = null
        ..saveFails = false;
      await b.tapKey(tester, 'episode_save_btn');
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });

    for (final (name, error) in [
      ('a request failure', DioException(requestOptions: RequestOptions())),
      ('an empty header', const YtmPodcastParseException('episode')),
      ('a parse failure', TypeError()),
    ]) {
      testWidgets('$name keeps the item playable and can be retried', (
        tester,
      ) async {
        _size(tester, const Size(400, 1400));
        final b = _Bench();
        final working = b.client.episode;
        b.client.episode = () => Future.error(error);
        await b.pump(tester, _episodeScreen);
        expect(find.text("Couldn't load the episode details"), findsOneWidget);
        expect(find.byKey(const Key('episode_title')), findsOneWidget);
        expect(find.text('Finder'), findsWidgets);
        await b.tapKey(tester, 'episode_play_btn');
        expect(b.player.played, ['$_id@0']);
        b.client.episode = working;
        await b.tapKey(tester, 'episode_retry_btn');
        expect(find.text('30:20 left'), findsOneWidget);
      });
    }
  });

  group('podcast show', () {
    List<Map<String, dynamic>> rows(String prefix, int count) => [
      for (var i = 0; i < count; i++)
        episodeRow('$prefix${'$i'.padLeft(10, '0')}'),
    ];

    testWidgets('rows show what they have and act on one episode', (
      tester,
    ) async {
      _size(tester, const Size(400, 1600));
      final b = _Bench();
      b.client.show = () => showResponse(
        rows: [
          episodeRow(
            _id,
            percent: 50,
            title: 'One',
            description: 'First line\n\nSecond line\nHidden line',
          ),
          episodeRow('bbbbbbbbbbb', description: null, title: 'Two'),
        ],
      );
      await b.pump(tester, _showScreen);
      expect(b.client.tokens, ['MPSPPL1']);
      expect(find.text('Original Songs'), findsWidgets);
      expect(find.text('2:22 left'), findsOneWidget);
      expect(find.text('4:44'), findsOneWidget);
      expect(find.byKey(const Key('episode_progress_$_id')), findsOneWidget);
      expect(
        find.byKey(const Key('episode_progress_bbbbbbbbbbb')),
        findsNothing,
      );
      expect(find.byKey(const Key('episode_description_$_id')), findsOneWidget);
      expect(
        find.byKey(const Key('episode_description_bbbbbbbbbbb')),
        findsNothing,
      );
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      expect(find.text('First line\nSecond line'), findsOneWidget);

      await b.tapKey(tester, 'episode_play_$_id');
      expect(b.player.played, ['$_id@142000']);
      await b.tapKey(tester, 'episode_download_bbbbbbbbbbb');
      expect(b.downloads.requested, ['bbbbbbbbbbb']);
      await b.tapKey(tester, 'episode_save_bbbbbbbbbbb');
      expect(b.client.saves, [('bbbbbbbbbbb', true, null)]);
      await b.tapKey(tester, 'episode_menu_$_id');
      expect(find.byKey(const Key('track_menu_go_episode')), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await b.settle(tester);
      await b.tap(tester, find.text('Two'));
      expect(b.pushed, ['episode:MPEDbbbbbbbbbbb']);
    });

    testWidgets('play all reads every page; saving updates the library', (
      tester,
    ) async {
      _size(tester, const Size(400, 900));
      final b = _Bench();
      b.client
        ..show = () {
          return showResponse(rows: rows('a', 20), next: 'p2');
        }
        ..list = (token) async => token == 'p2'
            ? listResponse(rows: rows('b', 20), next: 'p3')
            // The last page repeats an episode and its own token.
            : listResponse(
                rows: [...rows('b', 1), ...rows('c', 2)],
                next: 'p3',
              );
      await b.pump(tester, _showScreen);
      await b.tapKey(tester, 'podcast_play_all_btn');
      expect(b.player.queues.single, hasLength(42));
      expect(b.player.queues.single.toSet(), hasLength(42));
      expect(b.client.tokens.where((t) => t == 'p3'), hasLength(1));
      await b.tapKey(tester, 'podcast_save_btn');
      expect(b.client.librarySaves, [true]);
      expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
    });

    testWidgets('sort and filter combine, and an empty result can be cleared', (
      tester,
    ) async {
      _size(tester, const Size(700, 1200));
      final b = _Bench();
      b.client
        ..show = () {
          return showResponse(rows: rows('n', 2));
        }
        ..list = (token) async => switch (token) {
          'sort:古い順' => listResponse(rows: rows('o', 2), sort: '古い順'),
          'filter:未再生:古い順' => listResponse(sort: '古い順'),
          _ => throw StateError(token),
        };
      await b.pump(tester, _showScreen);
      b.client.tokens.clear();
      await b.tapKey(tester, 'podcast_sort_chip');
      await b.tap(tester, find.text('Oldest first'));
      expect(find.text('Episode o0000000000'), findsOneWidget);
      // Only the first response names the artist.
      await b.tapKey(tester, 'episode_play_o0000000000');
      expect(b.player.state.currentTrack?.artist, 'Host');
      await b.tapKey(tester, 'podcast_filter_unplayed');
      expect(b.client.tokens, ['sort:古い順', 'filter:未再生:古い順']);
      expect(find.byKey(const Key('podcast_empty')), findsOneWidget);
      await b.tapKey(tester, 'podcast_clear_filter');
      expect(b.client.tokens.last, 'sort:古い順');
      expect(find.text('Episode o0000000000'), findsOneWidget);
    });

    testWidgets('a slow answer for an old choice is dropped', (tester) async {
      _size(tester, const Size(700, 1200));
      final b = _Bench();
      final slow = Completer<Map<String, dynamic>>();
      b.client
        ..show = () {
          return showResponse(rows: rows('n', 2));
        }
        ..list = (token) => token.startsWith('filter:未再生')
            ? slow.future
            : Future.value(listResponse(rows: rows('p', 1)));
      await b.pump(tester, _showScreen);
      await b.tapKey(tester, 'podcast_filter_unplayed');
      await b.tapKey(tester, 'podcast_filter_inProgress');
      slow.complete(listResponse(rows: rows('u', 1)));
      await b.settle(tester);
      expect(find.text('Episode p0000000000'), findsOneWidget);
      expect(find.text('Episode u0000000000'), findsNothing);
    });

    testWidgets('the downloaded filter looks through the whole show', (
      tester,
    ) async {
      _size(tester, const Size(700, 1200));
      final b = _Bench(downloaded: {'b0000000001'});
      b.client
        ..show = () {
          return showResponse(rows: rows('a', 2));
        }
        ..list = (token) async => token == 'p2'
            ? listResponse(rows: rows('b', 3))
            : listResponse(rows: rows('a', 2), next: 'p2', sort: '新しい順');
      await b.pump(tester, _showScreen);
      await b.tapKey(tester, 'podcast_filter_downloaded');
      expect(find.text('Episode b0000000001'), findsOneWidget);
      expect(find.text('Episode a0000000000'), findsNothing);
      await b.tapKey(tester, 'podcast_play_all_btn');
      expect(b.player.queues, [
        ['b0000000001'],
      ]);
    });

    testWidgets('a failed show can be retried', (tester) async {
      final b = _Bench();
      b.client.show = () => throw StateError('offline');
      await b.pump(tester, _showScreen);
      expect(find.text("Couldn't load the show"), findsOneWidget);
      b.client.show = () => showResponse(rows: rows('a', 1));
      await b.tapKey(tester, 'podcast_retry_btn');
      expect(find.text('Episode a0000000000'), findsOneWidget);
    });
  });

  group('tapping an item', () {
    const show = YtmTrack(
      videoId: '',
      title: 'A show',
      artist: '',
      browseId: 'VLPL1',
      itemType: YtmItemType.playlist,
      isPodcastShow: true,
    );
    const song = YtmTrack(videoId: 'song', title: 'A song', artist: 'X');
    const mix = YtmTrack(
      videoId: 'mix',
      title: 'A mix',
      artist: 'X',
      browseId: 'VLRDAMVMmixmixmixmi',
      itemType: YtmItemType.playlist,
    );

    testWidgets('tiles and cards open episodes and shows, and play songs', (
      tester,
    ) async {
      _size(tester, const Size(400, 1200));
      final b = _Bench();
      await b.pump(
        tester,
        Scaffold(
          body: ListView(
            children: [
              // Even with its own tap handler, as in the player's shelves.
              YtmTrackTile(track: _track, onTap: () => fail('played')),
              const YtmTrackTile(track: song, queueContext: [song]),
              const YtmShelfSection(
                shelf: YtmShelf(title: 'Shelf', items: [show, mix]),
                singleTrackQueue: true,
              ),
            ],
          ),
        ),
      );
      Future<void> tapAndReturn(String text) async {
        await b.tap(tester, find.text(text));
        if (find.byType(BackButton).evaluate().isNotEmpty) {
          await tester.tap(find.byType(BackButton));
          await b.settle(tester);
        }
      }

      await tapAndReturn('Finder');
      await tapAndReturn('A show');
      expect(b.pushed, ['episode:MPED$_id', 'podcast:VLPL1']);
      expect(b.player.played, isEmpty);
      await tapAndReturn('A song');
      await tapAndReturn('A mix');
      expect(b.player.played, ['song@0', 'next@0']);
      expect(b.pushed, hasLength(2));
    });

    testWidgets('on the artist page only the Videos shelf plays directly', (
      tester,
    ) async {
      _size(tester, const Size(400, 1600));
      final b = _Bench();
      b.client.artist = YtmArtistPage(
        name: 'Luna',
        shelves: [
          const YtmShelf(title: '動画', items: [_track]),
          YtmShelf.ofEpisodes(
            title: '最新エピソード',
            episodes: [
              for (var i = 0; i < 4; i++)
                YtmEpisode(
                  track: _track.copyWith(
                    videoId: 'latest0000$i',
                    title: 'Latest $i',
                    episodeBrowseId: 'MPEDlatest0000$i',
                  ),
                  metaText: '13万回視聴 • 12月$i日',
                  progress: YtmEpisodeProgress(
                    percent: i == 0 ? 100 : 0,
                    durationSeconds: 100,
                  ),
                ),
            ],
          ),
        ],
      );
      await b.pump(
        tester,
        const YtmArtistScreen(
          args: YtmArtistRouteArgs(browseId: 'UCluna', name: 'Luna'),
        ),
      );
      await b.tap(tester, find.text('Finder'));
      expect(b.player.played, ['$_id@0']);
      expect(b.pushed, isEmpty);

      // Three rows per column, with the date and status but no chevron.
      expect(
        tester.getTopLeft(find.text('Latest 0')).dx,
        tester.getTopLeft(find.text('Latest 2')).dx,
      );
      expect(
        tester.getTopLeft(find.text('Latest 3')).dx,
        greaterThan(tester.getTopLeft(find.text('Latest 0')).dx),
      );
      expect(find.textContaining('12月0日 • Played'), findsOneWidget);
      await b.tapKey(tester, 'episode_shelf_play_latest00001');
      expect(b.player.played.last, 'latest00001@0');
      await b.tap(tester, find.text('Latest 1'));
      expect(b.pushed, ['episode:MPEDlatest00001']);
    });
  });

  group('home and library', () {
    testWidgets('quick access plays; other shelves and moods open the page', (
      tester,
    ) async {
      _size(tester, const Size(390, 2400));
      YtmTrack episode(String title) => _track.copyWith(title: title);
      final b = _Bench();
      b.client
        ..home = [
          YtmShelf(title: 'もう一度聴く', items: [episode('Quick')]),
          YtmShelf(title: 'Other', items: [episode('Shelf')]),
        ]
        ..found = [episode('Mood')];
      await b.pump(tester, const HomeScreen());
      await b.tap(tester, find.text('Quick'));
      expect(b.player.played, ['$_id@0']);
      expect(b.pushed, isEmpty);
      await b.tap(tester, find.text('Shelf'));
      expect(b.pushed, ['episode:MPED$_id']);
      await tester.tap(find.byType(BackButton));
      await b.settle(tester);
      await b.tapKey(tester, 'home_mood_chip_relax');
      await b.tap(tester, find.text('Mood'));
      expect(b.pushed, hasLength(2));
      expect(b.player.played, hasLength(1));
    });

    testWidgets('library rows open shows and episodes', (tester) async {
      _size(tester, const Size(390, 1200));
      final b = _Bench();
      b.client.library = const [
        YtmTrack(
          videoId: '',
          title: 'A show',
          artist: '',
          browseId: 'VLPL1',
          itemType: YtmItemType.playlist,
          isPodcastShow: true,
        ),
        _track,
      ];
      await b.pump(tester, const LibraryScreen());
      await b.tap(tester, find.text('A show'));
      expect(b.pushed, ['podcast:VLPL1']);
      await tester.tap(find.byType(BackButton));
      await b.settle(tester);
      await b.tap(tester, find.text('Finder'));
      expect(b.pushed.last, 'episode:MPED$_id');
    });
  });

  group('account change', () {
    testWidgets('the detail page drops the previous account progress', (
      tester,
    ) async {
      _size(tester, const Size(400, 1400));
      final b = _Bench();
      await b.pump(tester, _episodeScreen);
      expect(find.text('30:20 left'), findsOneWidget);
      b.client.episode = () => Future.error(StateError('offline'));
      b.auth.switchAccount();
      await b.settle(tester);
      expect(find.text('30:20 left'), findsNothing);
      await b.tapKey(tester, 'episode_play_btn');
      expect(b.player.played, ['$_id@0']);
    });

    testWidgets('a show page is not kept when reloading fails', (tester) async {
      _size(tester, const Size(700, 1200));
      final b = _Bench();
      b.client.show = () =>
          showResponse(rows: [episodeRow(_id, title: 'One')], saved: true);
      await b.pump(tester, _showScreen);
      expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
      b.client.show = () => throw StateError('offline');
      b.auth.switchAccount();
      await b.settle(tester);
      expect(find.text('One'), findsNothing);
      expect(find.byIcon(Icons.bookmark_rounded), findsNothing);
      expect(find.byKey(const Key('podcast_sort_chip')), findsNothing);
    });

    testWidgets('a pending save is not sent for the next account', (
      tester,
    ) async {
      _size(tester, const Size(400, 1000));
      final b = _Bench();
      final lookup = Completer<YtmEpisodeDetail>();
      final answer = await b.client.episode();
      var lookups = 0;
      b.client.episode = () {
        lookups++;
        return lookup.future;
      };
      await b.pump(tester, const Scaffold(body: YtmTrackTile(track: _track)));
      final saves = b.container.read(savedEpisodesProvider.notifier);
      final first = saves.setSaved(_track, saved: true);
      // A repeated tap does not start a second lookup.
      expect(
        await saves.setSaved(_track, saved: true),
        EpisodeSaveResult.ignored,
      );
      expect(lookups, 1);
      b.auth.switchAccount();
      await b.settle(tester);
      expect(b.container.read(savedEpisodesProvider), isEmpty);
      lookup.complete(answer);
      expect(await first, EpisodeSaveResult.ignored);
      expect(b.client.saves, isEmpty);
      expect(b.container.read(savedEpisodesProvider), isEmpty);
    });
  });

  testWidgets('saving a show from its menu updates the button', (tester) async {
    _size(tester, const Size(400, 1200));
    final b = _Bench();
    await b.pump(tester, _showScreen);
    expect(find.byIcon(Icons.bookmark_rounded), findsNothing);
    await b.tapKey(tester, 'podcast_more_btn');
    await b.tapKey(tester, 'collection_menu_saveToLibrary');
    expect(b.client.librarySaves, [true]);
    expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
  });

  testWidgets('filters of the previous order are not reused', (tester) async {
    _size(tester, const Size(700, 1200));
    final b = _Bench();
    b.client
      ..show = (() => showResponse(rows: [episodeRow(_id)]))
      ..list = (_) async => listResponse(rows: [episodeRow(_id)]);
    await b.pump(tester, _showScreen);
    await b.tapKey(tester, 'podcast_sort_chip');
    await b.tap(tester, find.text('Oldest first'));
    expect(find.byKey(const Key('podcast_filter_unplayed')), findsNothing);
    expect(find.byKey(const Key('podcast_sort_chip')), findsOneWidget);
  });

  group('menu', () {
    Future<void> openMenu(WidgetTester tester, _Bench b, YtmTrack track) async {
      await tester.longPress(find.text(track.title));
      await b.settle(tester);
    }

    testWidgets('episodes get their own entries and cannot be pinned', (
      tester,
    ) async {
      _size(tester, const Size(400, 1000));
      final b = _Bench();
      b.client.episode = () async => YtmPodcastParser.parseEpisodeDetail(
        episodeResponse(percent: 100, unplayedToken: 'u'),
        videoId: _id,
      )!;
      await b.pump(tester, const Scaffold(body: YtmTrackTile(track: _track)));
      await openMenu(tester, b, _track);
      expect(find.byKey(const Key('track_menu_pin')), findsNothing);
      expect(find.byKey(const Key('track_menu_go_album')), findsNothing);
      expect(find.byKey(const Key('track_menu_add_to_queue')), findsOneWidget);
      await b.tapKey(tester, 'track_menu_save_for_later');
      // The state was unknown, so the episode was looked up first.
      expect(b.client.saves, [(_id, true, 'u')]);

      await openMenu(tester, b, _track);
      expect(find.text('Remove from Episodes for Later'), findsOneWidget);
      await b.tapKey(tester, 'track_menu_go_episode');
      expect(b.pushed, ['episode:MPED$_id']);
      expect(
        await b.container
            .read(ytmQuickAccessPinsProvider.notifier)
            .togglePin(_track),
        isFalse,
      );
    });

    testWidgets('an already saved episode is not sent again', (tester) async {
      _size(tester, const Size(400, 1000));
      final b = _Bench();
      b.client.episode = () async => YtmPodcastParser.parseEpisodeDetail(
        episodeResponse(saved: true),
        videoId: _id,
      )!;
      await b.pump(tester, const Scaffold(body: YtmTrackTile(track: _track)));
      await openMenu(tester, b, _track);
      await b.tapKey(tester, 'track_menu_save_for_later');
      expect(b.client.saves, isEmpty);
      expect(find.text('Saved to Episodes for Later'), findsOneWidget);
    });

    testWidgets('an episode pinned by an older version can be unpinned', (
      tester,
    ) async {
      _size(tester, const Size(400, 1000));
      final b = _Bench();
      await b.pump(tester, const Scaffold(body: YtmTrackTile(track: _track)));
      await b.container.read(ytmQuickAccessPinsProvider.future);
      final pins = b.container.read(ytmQuickAccessPinsProvider.notifier);
      // Older versions stored episodes as ordinary videos.
      const old = YtmTrack(videoId: _id, title: 'Finder', artist: 'Luna');
      expect(await pins.togglePin(old), isTrue);
      await openMenu(tester, b, _track);
      await b.tapKey(tester, 'track_menu_pin');
      expect(pins.isPinned(_track), isFalse);
    });

    testWidgets('songs keep the same menu', (tester) async {
      _size(tester, const Size(400, 1000));
      final b = _Bench();
      const song = YtmTrack(videoId: 'song', title: 'A song', artist: 'X');
      await b.pump(tester, const Scaffold(body: YtmTrackTile(track: song)));
      await openMenu(tester, b, song);
      expect(find.byKey(const Key('track_menu_pin')), findsOneWidget);
      expect(find.byKey(const Key('track_menu_go_album')), findsOneWidget);
      expect(find.byKey(const Key('track_menu_go_episode')), findsNothing);
      expect(find.byKey(const Key('track_menu_save_for_later')), findsNothing);
    });
  });

  group('layout', () {
    for (final (name, size, locale, scale) in [
      ('360pt at 1.3x', const Size(360, 780), const Locale('de'), 1.3),
      ('RTL', const Size(360, 780), const Locale('ar'), 1.3),
      ('landscape', const Size(915, 412), const Locale('ja'), 1.0),
    ]) {
      testWidgets('fits $name', (tester) async {
        _size(tester, size);
        Map<String, dynamic> show() => showResponse(
          rows: [
            for (var i = 0; i < 4; i++)
              episodeRow(
                'l${'$i'.padLeft(10, '0')}',
                title: 'A rather long episode title that needs two lines $i',
                percent: i * 33,
                duration: '10 時間 59 分 59 秒',
              ),
          ],
        );
        for (final screen in <Widget>[_episodeScreen, _showScreen]) {
          final b = _Bench(locale: locale, textScale: scale);
          b.client.show = show;
          await b.pump(tester, screen);
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -400),
          );
          await b.settle(tester);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
        final b = _Bench(locale: locale, textScale: scale);
        await b.pump(
          tester,
          Scaffold(
            body: ListView(
              children: [
                YtmShelfSection(
                  shelf: YtmShelf.ofEpisodes(
                    title: 'Latest',
                    episodes: YtmPodcastParser.parseShow(show())!.list.episodes,
                  ),
                ),
              ],
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
