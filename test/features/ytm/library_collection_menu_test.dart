import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/network/network_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/history_removed_ids_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/downloaded_mark.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/library_collection_menu.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/library_collection_row.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/mix_icon.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_menu_sheet.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_shelf_section.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

final _creds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 16),
);

YtmTrack _t(String id) => YtmTrack(
  videoId: id,
  title: 'Song $id',
  artist: 'Artist',
  durationSeconds: 180,
  artworkUrl: 'https://img.example/$id.jpg',
);

const _playlistItem = YtmTrack(
  videoId: '',
  title: 'My List',
  artist: 'Me',
  browseId: 'VLPL_MY',
  itemType: YtmItemType.playlist,
);
const _albumItem = YtmTrack(
  videoId: '',
  title: 'Big Album',
  artist: 'Band',
  browseId: 'MPREb_album',
  itemType: YtmItemType.album,
);
const _artistItem = YtmTrack(
  videoId: '',
  title: 'Singer',
  artist: '',
  browseId: 'UCsinger',
  itemType: YtmItemType.artist,
);

class _Client implements YtmApiClient {
  Map<String, List<YtmTrack>> libraryPages = {
    'FEmusic_liked_playlists': [_playlistItem],
    'FEmusic_liked_albums': [_albumItem],
    'FEmusic_library_corpus_track_artists': [_artistItem],
    'FEmusic_liked_videos': [_t('song1')],
  };
  List<YtmShelf> accountShelves = const [];
  int fetchLibraryCalls = 0;
  List<YtmTrack> likedSongs = const [];
  Map<String, List<YtmTrack>> browseTracks = const {};

  /// browseId ごとの一覧（無ければ失敗）。
  final Map<String, Stream<YtmCollectionPage> Function()> collections = {};
  final List<YtmWatchTarget> watchNextCalls = [];

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    fetchLibraryCalls++;
    return accountShelves;
  }

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async => YtmLibraryPage(items: libraryPages[browseId] ?? const []);

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async => true;

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) {
    final source = collections[browseId];
    if (source == null) return Stream.error(StateError('offline'));
    return source();
  }

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(
    name: 'Singer',
    shuffle: YtmWatchTarget(playlistId: 'RDshuffle', params: 'SHUF'),
    radio: YtmWatchTarget(playlistId: 'RDmix'),
  );

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    watchNextCalls.add(
      YtmWatchTarget(videoId: videoId, playlistId: playlistId, params: params),
    );
    return YtmWatchNextResult(queue: [_t('w1'), _t('w2')]);
  }

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://rr1.googlevideo.com/audio/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 200,
  );

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      likedSongs;

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => browseTracks[browseId] ?? const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Stream<YtmCollectionPage> _pages(
  List<List<YtmTrack>> pages, {
  YtmCollectionHeader header = const YtmCollectionHeader(),
  bool truncated = false,
}) async* {
  final acc = <YtmTrack>[];
  for (var i = 0; i < pages.length; i++) {
    acc.addAll(pages[i]);
    final last = i == pages.length - 1;
    yield YtmCollectionPage(
      header: header,
      items: List.of(acc),
      isComplete: last,
      isTruncated: last && truncated,
    );
  }
}

class _PlaylistApi implements YtmPlaylistApi {
  final List<String> calls = [];
  bool fail = false;

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async {
    calls.add('${saved ? 'save' : 'remove'}:$playlistId');
    if (fail) throw const YtmPlaylistException('library_save');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player extends PlayerController {
  List<YtmTrack> recent = const [];
  final List<List<String>> played = [];
  final List<List<String>> nextAll = [];
  final List<List<String>> queuedAll = [];

  @override
  PlayerQueueState build() => PlayerQueueState(recentTracks: recent);

  @override
  Future<void> playQueue(
    List<YtmTrack> tracks, {
    int initialIndex = 0,
    bool autoPlay = true,
  }) async {
    played.add([for (final t in tracks) t.videoId]);
  }

  final List<String> removedFromHistory = [];
  bool removeResult = true;

  @override
  Future<bool> removeFromHistory(String videoId) async {
    removedFromHistory.add(videoId);
    if (removeResult) {
      ref.read(historyRemovedIdsProvider.notifier).add(videoId);
      state = state.copyWith(
        recentTracks: [
          for (final t in state.recentTracks)
            if (t.videoId != videoId) t,
        ],
      );
    }
    return removeResult;
  }

  @override
  QueueAddResult enqueueNextAll(List<YtmTrack> tracks) {
    nextAll.add([for (final t in tracks) t.videoId]);
    return QueueAddResult(addedCount: tracks.length);
  }

  @override
  QueueAddResult addAllToQueue(List<YtmTrack> tracks) {
    queuedAll.add([for (final t in tracks) t.videoId]);
    return QueueAddResult(addedCount: tracks.length);
  }

  @override
  Future<void> refreshPlaybackHistory({bool force = false}) async {}
}

class _Auth extends AuthController {
  _Auth(this._state);
  final YtmAuthState _state;

  @override
  YtmAuthState build() => _state;
}

/// 起動時の読み込みを手で終わらせる保存の管理部品（画面が待つことの確認用）。
class _SlowDownloads extends DownloadController {
  _SlowDownloads(this.initial);
  final DownloadsState initial;

  @override
  DownloadsState build() => initial;

  void finishLoading(DownloadsState loaded) => state = loaded;
}

class _Harness {
  _Harness(
    this.container,
    this.client,
    this.player,
    this.playlistApi,
    this.shared,
  );

  final ProviderContainer container;
  final _Client client;
  final _Player player;
  final _PlaylistApi playlistApi;
  final List<String> shared;

  DownloadController get dl =>
      container.read(downloadControllerProvider.notifier);
  DownloadsState get dlState => container.read(downloadControllerProvider);
}

Future<_Harness> _pump(
  WidgetTester tester, {
  bool signedIn = true,
  _Client? client,
  Set<String> failingAudio = const {},
  DownloadController Function()? downloads,
  String initialLocation = '/',
  Object? initialExtra,
  List<YtmTrack> recentTracks = const [],
}) async {
  tester.view.physicalSize = const Size(430, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final api = client ?? _Client();
  final player = _Player()..recent = recentTracks;
  final playlistApi = _PlaylistApi();
  final shared = <String>[];
  final container = ProviderContainer(
    overrides: [
      networkStatusServiceProvider.overrideWithValue(
        const FixedNetworkStatusService(NetworkStatus.unsupported),
      ),
      ytmInnerTubeClientProvider.overrideWithValue(api),
      authControllerProvider.overrideWith(
        () => _Auth(YtmAuthState(credentials: signedIn ? _creds : null)),
      ),
      playerControllerProvider.overrideWith(() => player),
      playerOverlayControllerProvider.overrideWithValue(
        PlayerOverlayController(),
      ),
      ytmPlaylistApiProvider.overrideWithValue(playlistApi),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: const [], missCacheTtl: Duration.zero),
      ),
      downloadBytesFetcherProvider.overrideWithValue((
        String url, {
        Map<String, String> headers = const {},
        CancelToken? cancelToken,
        void Function(int received, int total)? onReceiveProgress,
      }) async {
        if (failingAudio.any((id) => url.contains('/$id.m4a'))) {
          throw StateError('failed');
        }
        return (bytes: Uint8List.fromList([1, 2, 3]), contentType: null);
      }),
      ytmShareProvider.overrideWithValue((url, {origin}) async {
        shared.add(url);
      }),
      if (downloads != null) downloadControllerProvider.overrideWith(downloads),
    ],
  );
  addTearDown(container.dispose);
  final router = GoRouter(
    initialLocation: initialLocation,
    initialExtra: initialExtra,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const LibraryScreen()),
      GoRoute(
        path: '/tiles',
        builder: (_, _) => Scaffold(
          body: ListView(
            children: [
              YtmTrackTile(track: _t('S1')),
              const YtmTrackTile(track: _albumItem),
              const SizedBox(
                height: 220,
                child: YtmShelfCard(
                  item: _playlistItem,
                  queueContext: [],
                  openPlayerOnPlay: false,
                ),
              ),
            ],
          ),
        ),
      ),
      GoRoute(
        path: '/browse',
        builder: (_, state) =>
            YtmCollectionScreen(args: state.extra! as YtmCollectionRouteArgs),
      ),
      // 本番のルーターと同じく、履歴画面はルーターの画面として開く（#76）
      GoRoute(
        path: LibraryHistoryScreen.routePath,
        builder: (_, _) => const LibraryHistoryScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: ThemeData.dark(), routerConfig: router),
    ),
  );
  await _settle(tester);
  return _Harness(container, api, player, playlistApi, shared);
}

Future<void> _settle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _filter(WidgetTester tester, String keyName) async {
  final chip = find.byKey(Key('library_filter_$keyName'));
  await tester.ensureVisible(chip);
  await _settle(tester, 4);
  await tester.tap(chip);
  await _settle(tester);
}

Future<void> _openMenuOf(WidgetTester tester, String title) async {
  await tester.tap(
    find.descendant(
      of: find.ancestor(
        of: find.text(title),
        matching: find.byType(LibraryCollectionRow),
      ),
      matching: find.byKey(const Key('library_collection_menu_btn')),
    ),
  );
  await _settle(tester);
}

List<String> _menuItems() => [
  for (final e
      in find
          .byWidgetPredicate(
            (w) =>
                (w is ListTile || w is InkWell) &&
                (w.key is ValueKey<String>) &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'collection_menu_',
                ),
          )
          .evaluate())
    (e.widget.key! as ValueKey<String>).value.replaceFirst(
      'collection_menu_',
      '',
    ),
];

Future<void> _tapMenu(WidgetTester tester, String name) async {
  await tester.ensureVisible(find.byKey(Key('collection_menu_$name')));
  await tester.pump();
  await tester.tap(find.byKey(Key('collection_menu_$name')));
  await _settle(tester);
}

DownloadedTrackRecord _savedRecord(String id) => DownloadedTrackRecord(
  track: _t(id),
  mimeType: 'audio/mp4',
  audioSizeBytes: 3,
  downloadedAt: DateTime.utc(2026),
);

DownloadedTrackRecord _savedTrackRecord(YtmTrack track) =>
    DownloadedTrackRecord(
      track: track,
      mimeType: 'audio/mp4',
      audioSizeBytes: 3,
      downloadedAt: DateTime.utc(2026),
    );

/// 保存状態を固定してコレクション画面を開く（ヘッダーの印の確認用）。
Future<void> _pumpCollectionHeader(
  WidgetTester tester, {
  required DownloadsState state,
  required YtmCollectionRouteArgs args,
  _Client? client,
}) async {
  await _pump(
    tester,
    client: client,
    downloads: () => _SlowDownloads(state),
    initialLocation: '/browse',
    initialExtra: args,
  );
  await _settle(tester, 20);
}

Future<void> _saveCollection(
  _Harness h,
  WidgetTester tester,
  String id,
  List<String> ids, {
  String title = 'My List',
  bool isPlaylist = true,
}) async {
  await h.dl.saveCollection(
    id: id,
    title: title,
    isPlaylist: isPlaylist,
    tracks: [for (final i in ids) _t(i)],
    subtitle: 'Me',
  );
  await _settle(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Downloads rows match the library rows, keep the saved mark, '
      'and the library rows use a 3-dot button instead of pin / chevron', (
    tester,
  ) async {
    final h = await _pump(tester);
    await _saveCollection(h, tester, 'VLPL_MY', ['a', 'b']);

    // 曲の行（YtmTrackTile）の高さ
    await _filter(tester, 'songs');
    final songRowHeight = tester
        .getSize(find.byType(YtmTrackTile).first)
        .height;

    await _filter(tester, 'playlists');
    final libraryRow = find.ancestor(
      of: find.text('My List'),
      matching: find.byType(LibraryCollectionRow),
    );
    expect(libraryRow, findsOneWidget);
    expect(
      find.descendant(
        of: libraryRow,
        matching: find.byKey(const Key('library_collection_menu_btn')),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.push_pin_outlined), findsNothing);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);

    await _filter(tester, 'downloads');
    final dlRow = find.ancestor(
      of: find.text('My List'),
      matching: find.byType(LibraryCollectionRow),
    );
    expect(dlRow, findsOneWidget);
    expect(tester.getSize(dlRow).height, songRowHeight);
    final title = tester.widget<Text>(
      find.descendant(of: dlRow, matching: find.text('My List')),
    );
    final theme = Theme.of(tester.element(dlRow));
    expect(title.style?.fontSize, theme.textTheme.bodyLarge?.fontSize);
    expect(title.style?.fontWeight, FontWeight.w500);
    expect(
      find.descendant(
        of: dlRow,
        matching: find.byIcon(Icons.check_circle_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dlRow,
        matching: find.textContaining('プレイリスト • Me • 2曲'),
      ),
      findsOneWidget,
    );

    // グリッドでも同じカードの形で、✓ の印が残る
    await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
    await _settle(tester);
    final card = find.ancestor(
      of: find.text('My List'),
      matching: find.byType(LibraryGridCard),
    );
    expect(card, findsOneWidget);
    expect(
      find.descendant(
        of: card,
        matching: find.byIcon(Icons.check_circle_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('プレイリスト • Me • 2曲')),
      findsOneWidget,
    );
  });

  testWidgets('long press opens the same menu in list and grid and never '
      'pins directly', (tester) async {
    final h = await _pump(tester);
    await _filter(tester, 'playlists');

    await tester.longPress(find.text('My List'));
    await _settle(tester);
    expect(_menuItems(), contains('pin'));
    // 小さな窓ではなく、ホームの長押しと同じ形の下からのシートで、
    // 見出しに対象の名前が出る
    expect(find.byType(PopupMenuItem), findsNothing);
    expect(find.byType(YtmMenuSheetFrame), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(YtmMenuSheetFrame),
        matching: find.text('My List'),
      ),
      findsOneWidget,
    );
    expect(h.container.read(ytmQuickAccessPinsProvider).asData?.value, isEmpty);
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
    await _settle(tester);
    await tester.longPress(find.text('My List'));
    await _settle(tester);
    expect(_menuItems(), contains('pin'));
    expect(h.container.read(ytmQuickAccessPinsProvider).asData?.value, isEmpty);

    // メニューからピン止めすると印が付く
    await _tapMenu(tester, 'pin');
    await _settle(tester);
    expect(
      h.container
          .read(ytmQuickAccessPinsProvider)
          .asData
          ?.value
          .map((t) => t.browseId),
      ['VLPL_MY'],
    );
    expect(find.byType(LibraryPinBadge), findsOneWidget);
  });

  testWidgets('long press outside the library opens the sheet for songs, '
      'collection rows and shelf cards', (tester) async {
    final h = await _pump(tester, initialLocation: '/tiles');

    // 曲の行: 曲のメニュー（見出しにいいねと閉じる、上に大きなボタン）
    await tester.longPress(find.text('Song S1'));
    await _settle(tester);
    expect(find.byType(YtmMenuSheetFrame), findsOneWidget);
    expect(find.byKey(const Key('track_menu_go_artist')), findsOneWidget);
    expect(find.byKey(const Key('track_menu_like')), findsOneWidget);
    expect(find.byKey(const Key('track_menu_play_next')), findsOneWidget);
    expect(find.byKey(const Key('track_menu_share')), findsOneWidget);
    await tester.tap(find.byKey(const Key('menu_sheet_close')));
    await _settle(tester);
    expect(find.byType(YtmMenuSheetFrame), findsNothing);

    // 共有は曲の URL
    await tester.longPress(find.text('Song S1'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('track_menu_share')));
    await _settle(tester);
    expect(h.shared.last, 'https://music.youtube.com/watch?v=S1');

    // ミックスはその曲から始まるラジオを、その曲を先頭に再生する
    await tester.longPress(find.text('Song S1'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('track_menu_start_mix')));
    await _settle(tester);
    expect(h.client.watchNextCalls.last.playlistId, 'RDAMVMS1');
    expect(h.player.played.last, ['S1', 'w1', 'w2']);

    // アルバムの行: まとまりのメニュー
    await tester.longPress(find.text('Big Album'));
    await _settle(tester);
    expect(find.byType(YtmMenuSheetFrame), findsOneWidget);
    expect(_menuItems(), containsAll(['shuffle', 'download', 'pin']));
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);

    // 棚のカード: まとまりのメニュー
    await tester.longPress(find.text('My List'));
    await _settle(tester);
    expect(find.byType(YtmMenuSheetFrame), findsOneWidget);
    expect(_menuItems(), containsAll(['shuffle', 'pin']));
    expect(_menuItems(), isNot(contains('edit')));
  });

  testWidgets('menu items follow the kind, download, library and pin state, '
      'and sign-in', (tester) async {
    final h = await _pump(tester);

    await _filter(tester, 'playlists');
    await _openMenuOf(tester, 'My List');
    // 上の大きなボタン（次に再生・保存済み・共有）、その下に一覧。
    // 自作でないプレイリストに編集・削除は出ない
    expect(_menuItems(), [
      'playNext',
      'removeFromLibrary',
      'share',
      'shuffle',
      'addToQueue',
      'download',
      'pin',
    ]);
    await _tapMenu(tester, 'share');
    expect(h.shared.last, 'https://music.youtube.com/playlist?list=PL_MY');

    await _filter(tester, 'albums');
    await _openMenuOf(tester, 'Big Album');
    expect(_menuItems(), [
      'playNext',
      'removeFromLibrary',
      'share',
      'shuffle',
      'addToQueue',
      'download',
      'pin',
    ]);
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);

    await _filter(tester, 'artists');
    await _openMenuOf(tester, 'Singer');
    expect(_menuItems(), ['artistShuffle', 'artistMix', 'share', 'pin']);
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);

    // 「ダウンロード」タブ: 全曲保存済みの手動のまとまりは「ダウンロードを削除」、
    // 本家のライブラリに無ければ「ライブラリに保存」
    await _saveCollection(h, tester, 'VLPL_MY', ['a', 'b']);
    await h.dl.downloadTrack(_t('single'));
    await _settle(tester);
    await _filter(tester, 'downloads');
    await _openMenuOf(tester, 'My List');
    expect(_menuItems(), [
      'playNext',
      'saveToLibrary',
      'share',
      'shuffle',
      'addToQueue',
      'deleteDownload',
      'pin',
    ]);
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);

    // 自動のまとまり（「ダウンロードした曲」）
    await _openMenuOf(tester, 'ダウンロードした曲');
    expect(_menuItems(), [
      'playNext',
      'shuffle',
      'addToQueue',
      'deleteDownload',
    ]);
  });

  testWidgets('signed-out users do not get the library save item', (
    tester,
  ) async {
    final h = await _pump(tester, signedIn: false);
    await _saveCollection(h, tester, 'VLPL_MY', ['a']);
    await _filter(tester, 'downloads');
    await _openMenuOf(tester, 'My List');
    expect(_menuItems(), isNot(contains('saveToLibrary')));
    expect(_menuItems(), isNot(contains('removeFromLibrary')));
  });

  testWidgets('Downloads menu uses saved tracks only; library menu loads all '
      'tracks in order', (tester) async {
    final client = _Client()
      ..collections['VLPL_MY'] = () => _pages([
        [_t('p1'), _t('p2')],
        [_t('p3')],
      ]);
    final h = await _pump(tester, client: client, failingAudio: {'b'});
    await _saveCollection(h, tester, 'VLPL_MY', ['a', 'b', 'c']);
    expect(h.dlState.isDownloaded('b'), isFalse);

    await _filter(tester, 'downloads');
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'playNext');
    expect(h.player.nextAll.last, ['a', 'c']);

    await _filter(tester, 'playlists');
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'addToQueue');
    expect(h.player.queuedAll.last, ['p1', 'p2', 'p3']);

    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'shuffle');
    expect(h.player.played.last..sort(), ['p1', 'p2', 'p3']);
  });

  testWidgets('download from the menu saves every playable track, and a '
      'truncated list is not saved', (tester) async {
    final client = _Client();
    client.collections['VLPL_MY'] = () => _pages([
      [_t('d1'), _albumItem],
      [_t('d2')],
    ]);
    client.collections['MPREb_album'] = () => _pages([
      [_t('x1')],
    ], truncated: true);
    final h = await _pump(tester, client: client);

    await _filter(tester, 'playlists');
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'download');
    await _settle(tester);
    final rec = h.dlState.collections['VLPL_MY'];
    expect(rec?.trackIds, ['d1', 'd2']);
    expect(rec?.isSmart, isFalse);

    await _filter(tester, 'albums');
    await _openMenuOf(tester, 'Big Album');
    await _tapMenu(tester, 'download');
    expect(find.text('すべての曲を読み込めなかったため保存できません'), findsOneWidget);
    expect(h.dlState.collections.containsKey('MPREb_album'), isFalse);
  });

  testWidgets('collection screen enables download only after every track is '
      'loaded', (tester) async {
    final gate = StreamController<YtmCollectionPage>();
    final client = _Client()..collections['VLPL_MY'] = () => gate.stream;
    final h = await _pump(
      tester,
      client: client,
      initialLocation: '/browse',
      initialExtra: const YtmCollectionRouteArgs(
        title: 'My List',
        browseId: 'VLPL_MY',
      ),
    );
    gate.add(
      YtmCollectionPage(
        header: const YtmCollectionHeader(title: 'My List'),
        items: [_t('e1')],
        isComplete: false,
      ),
    );
    await _settle(tester);
    final button = find.byKey(const Key('collection_download_all_btn'));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    gate.add(
      YtmCollectionPage(
        header: const YtmCollectionHeader(title: 'My List'),
        items: [_t('e1'), _t('e2')],
      ),
    );
    await gate.close();
    await _settle(tester);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    await tester.tap(button);
    await _settle(tester);
    expect(h.dlState.collections['VLPL_MY']?.trackIds, ['e1', 'e2']);
  });

  testWidgets('library save and remove send the right playlist IDs, refresh '
      'the library and report failures', (tester) async {
    final client = _Client()
      ..collections['MPREb_album'] = () => _pages([
        [_t('x1')],
      ], header: const YtmCollectionHeader(audioPlaylistId: 'OLAK5uy_big'));
    final h = await _pump(tester, client: client);
    await _saveCollection(h, tester, 'VLPL_MY', ['a']);
    await _saveCollection(
      h,
      tester,
      'MPREb_album',
      ['x1'],
      title: 'Big Album',
      isPlaylist: false,
    );
    final before = client.fetchLibraryCalls;

    await _filter(tester, 'downloads');
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'saveToLibrary');
    await _openMenuOf(tester, 'Big Album');
    await _tapMenu(tester, 'saveToLibrary');
    expect(h.playlistApi.calls, ['save:PL_MY', 'save:OLAK5uy_big']);
    expect(client.fetchLibraryCalls, greaterThan(before));

    await _filter(tester, 'playlists');
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'removeFromLibrary');
    expect(h.playlistApi.calls.last, 'remove:PL_MY');

    h.playlistApi.fail = true;
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'removeFromLibrary');
    expect(find.text('ライブラリを変更できませんでした'), findsOneWidget);
  });

  testWidgets('edit opens the playlist and shows the edit dialog only for '
      'own playlists', (tester) async {
    final client = _Client()
      ..collections['VLPL_MY'] = () => _pages([
        [_t('a')],
      ], header: const YtmCollectionHeader(title: 'My List', isEditable: true));
    await _pump(tester, client: client);
    await _filter(tester, 'playlists');
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'edit');
    await _settle(tester, 20);
    expect(find.byType(YtmCollectionScreen), findsOneWidget);
    expect(find.text('プレイリストを編集'), findsOneWidget);
  });

  testWidgets('edit and delete are hidden on a playlist that is not mine '
      'or cannot load', (tester) async {
    for (final failing in [false, true]) {
      SharedPreferences.setMockInitialValues({});
      final client = _Client();
      if (!failing) {
        client.collections['VLPL_MY'] = () => _pages([
          [_t('a')],
        ], header: const YtmCollectionHeader(title: 'My List'));
      }
      await _pump(tester, client: client);
      await _filter(tester, 'playlists');
      await _openMenuOf(tester, 'My List');
      expect(_menuItems(), isNot(contains('edit')));
      expect(_menuItems(), isNot(contains('deletePlaylist')));
      expect(find.text('プレイリストを編集'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 2);
    }
  });

  testWidgets('artist menu plays the shuffle / mix targets and shares the '
      'channel URL', (tester) async {
    final h = await _pump(tester);
    await _filter(tester, 'artists');

    await _openMenuOf(tester, 'Singer');
    await _tapMenu(tester, 'artistShuffle');
    expect(h.client.watchNextCalls.last.playlistId, 'RDshuffle');
    expect(h.client.watchNextCalls.last.params, 'SHUF');
    expect(h.player.played.last, ['w1', 'w2']);

    await _openMenuOf(tester, 'Singer');
    await _tapMenu(tester, 'artistMix');
    expect(h.client.watchNextCalls.last.playlistId, 'RDmix');

    await _openMenuOf(tester, 'Singer');
    await _tapMenu(tester, 'share');
    expect(h.shared, ['https://music.youtube.com/channel/UCsinger']);
  });

  testWidgets('artist menu quick tiles size the mix icon to match its '
      'neighbours', (tester) async {
    await _pump(tester);
    await _filter(tester, 'artists');
    await _openMenuOf(tester, 'Singer');

    final shuffle = find.byIcon(Icons.shuffle_rounded);
    final mix = find.byType(MixIcon);
    final share = find.byIcon(Icons.share_rounded);
    expect(shuffle, findsOneWidget);
    expect(mix, findsOneWidget);
    expect(share, findsOneWidget);
    // 標準アイコンは 26 の箱に余白を持ち、ミックスは縁まで描くため、
    // 見た目の幅を隣の平均に合わせて 21 にする（#166）。
    expect(tester.getSize(shuffle), const Size(26, 26));
    expect(tester.getSize(mix), const Size(21, 21));
    expect(tester.getSize(share), const Size(26, 26));
    final centerY = tester.getCenter(shuffle).dy;
    expect(tester.getCenter(mix).dy, closeTo(centerY, 0.01));
    expect(tester.getCenter(share).dy, closeTo(centerY, 0.01));
    // 順序とタイルの高さは変えない。
    expect(tester.getCenter(shuffle).dx, lessThan(tester.getCenter(mix).dx));
    expect(tester.getCenter(mix).dx, lessThan(tester.getCenter(share).dx));
    for (final name in ['artistShuffle', 'artistMix', 'share']) {
      expect(
        tester.getSize(find.byKey(Key('collection_menu_$name'))).height,
        60,
      );
    }
  });

  testWidgets('artist menu without share keeps two balanced quick tiles', (
    tester,
  ) async {
    // browseId が無いアーティストは一覧行にメニューボタンが出ないため、
    // メニューを直接開いて共有タイルの省略経路を通す。
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showLibraryCollectionMenu(
                  context,
                  ref,
                  const LibraryCollectionTarget(
                    kind: LibraryCollectionKind.artist,
                    title: 'Singer',
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);

    expect(_menuItems(), ['artistShuffle', 'artistMix']);
    final shuffle = find.byIcon(Icons.shuffle_rounded);
    final mix = find.byType(MixIcon);
    expect(tester.getSize(shuffle), const Size(26, 26));
    expect(tester.getSize(mix), const Size(21, 21));
    expect(
      tester.getCenter(mix).dy,
      closeTo(tester.getCenter(shuffle).dy, 0.01),
    );
    final shuffleTile = tester.getSize(
      find.byKey(const Key('collection_menu_artistShuffle')),
    );
    final mixTile = tester.getSize(
      find.byKey(const Key('collection_menu_artistMix')),
    );
    expect(shuffleTile.height, 60);
    expect(mixTile.height, 60);
    expect(mixTile.width, closeTo(shuffleTile.width, 0.01));
  });

  Finder tileOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(YtmTrackTile));

  bool isDimmed(WidgetTester tester, String title) {
    final opacity = tester.widget<Opacity>(
      find.descendant(of: tileOf(title), matching: find.byType(Opacity)).first,
    );
    return opacity.opacity < 1.0;
  }

  testWidgets('a saved collection opens in the collection screen with every '
      'track, unsaved ones dimmed, even when the network fails', (
    tester,
  ) async {
    final h = await _pump(tester, failingAudio: {'b'});
    await _saveCollection(h, tester, 'VLPL_MY', ['a', 'b']);
    await _filter(tester, 'downloads');
    await tester.tap(find.text('My List'));
    await _settle(tester, 20);

    expect(find.byType(YtmCollectionScreen), findsOneWidget);
    expect(tileOf('Song a'), findsOneWidget);
    expect(tileOf('Song b'), findsOneWidget);
    expect(isDimmed(tester, 'Song a'), isFalse);
    expect(isDimmed(tester, 'Song b'), isTrue);
    // 編集・ダウンロードのボタンは出さず、オンラインで開くボタンを出す
    expect(find.byKey(const Key('collection_download_all_btn')), findsNothing);
    expect(find.byKey(const Key('collection_open_online')), findsOneWidget);
    // 見出しの再生は保存済みの曲だけ
    await tester.tap(find.byTooltip('すべて再生'));
    await _settle(tester);
    expect(h.player.played.last, ['a']);
  });

  testWidgets('the screen waits for saved records to load, and automatic '
      'groups list saved tracks only', (tester) async {
    final record = DownloadedCollectionRecord.withTracks(
      id: 'smart:liked',
      title: '高評価した曲',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('s1'), _t('s2')],
      downloadedAt: DateTime.utc(2026),
    );
    final saved = DownloadedTrackRecord(
      track: _t('s1'),
      mimeType: 'audio/mp4',
      audioSizeBytes: 3,
      downloadedAt: DateTime.utc(2026),
    );
    late _SlowDownloads slow;
    await _pump(
      tester,
      downloads: () => slow = _SlowDownloads(const DownloadsState()),
      initialLocation: '/browse',
      initialExtra: const YtmCollectionRouteArgs(
        title: '高評価した曲',
        browseId: '',
        downloadedCollectionId: 'smart:liked',
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tileOf('Song s1'), findsNothing);

    slow.finishLoading(
      DownloadsState(
        isLoaded: true,
        items: {'s1': saved},
        collections: {'smart:liked': record},
      ),
    );
    await _settle(tester);
    expect(tileOf('Song s1'), findsOneWidget);
    expect(tileOf('Song s2'), findsNothing, reason: '自動のまとまりは保存済みだけ');
  });

  testWidgets('background loading updates the list and the record, and fills '
      'old records without track metadata', (tester) async {
    final client = _Client()
      ..collections['VLPL_MY'] = () => _pages([
        [_t('n1'), _t('a')],
      ], header: const YtmCollectionHeader(title: 'My List'));
    // 古い記録（曲の情報なし）
    final legacy = DownloadedCollectionRecord(
      id: 'VLPL_MY',
      title: 'My List',
      isPlaylist: true,
      trackIds: const ['a', 'gone'],
      downloadedAt: DateTime.utc(2026),
    );
    final savedA = DownloadedTrackRecord(
      track: _t('a'),
      mimeType: 'audio/mp4',
      audioSizeBytes: 3,
      downloadedAt: DateTime.utc(2026),
    );
    final savedGone = DownloadedTrackRecord(
      track: _t('gone'),
      mimeType: 'audio/mp4',
      audioSizeBytes: 3,
      downloadedAt: DateTime.utc(2026),
    );
    late _SlowDownloads slow;
    await _pump(
      tester,
      client: client,
      downloads: () => slow = _SlowDownloads(
        DownloadsState(
          isLoaded: true,
          items: {'a': savedA, 'gone': savedGone},
          collections: {'VLPL_MY': legacy},
        ),
      ),
      initialLocation: '/browse',
      initialExtra: const YtmCollectionRouteArgs(
        title: 'My List',
        browseId: 'VLPL_MY',
        downloadedCollectionId: 'VLPL_MY',
      ),
    );
    await _settle(tester, 20);
    // 本家の順（n1, a）＋本家から消えた保存済みの曲（gone）を末尾に
    final titles = [
      for (final e in find.byType(YtmTrackTile).evaluate())
        (e.widget as YtmTrackTile).track.title,
    ];
    expect(titles, ['Song n1', 'Song a', 'Song gone']);
    expect(isDimmed(tester, 'Song n1'), isTrue);
    final rec = slow.state.collections['VLPL_MY']!;
    expect(rec.trackIds, ['n1', 'a', 'gone']);
    expect(rec.tracks, hasLength(3));
  });

  testWidgets('deleting a smart collection from the menu removes only that '
      'collection and excludes it from refresh', (tester) async {
    final client = _Client()
      ..likedSongs = [_t('s1')]
      ..accountShelves = const [
        YtmShelf(title: 'Library', items: [_playlistItem]),
      ]
      ..browseTracks = {
        'VLPL_MY': [_t('p1'), _t('s1')],
      };
    final h = await _pump(tester, client: client);
    await h.dl.setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(tester, 30);
    expect(h.dlState.collections['VLPL_MY']?.isSmart, isTrue);
    expect(h.dlState.collections[smartOfflineMixCollectionId]?.trackIds, [
      's1',
    ]);

    await _filter(tester, 'downloads');
    await _openMenuOf(tester, 'My List');
    await _tapMenu(tester, 'deleteDownload');
    expect(find.textContaining('「My List」のスマートダウンロードを削除します'), findsOneWidget);
    expect(find.textContaining('再びダウンロードしません'), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('collection_delete_download_confirm')),
    );
    await _settle(tester, 30);

    final s = h.dlState;
    expect(s.collections.containsKey('VLPL_MY'), isFalse);
    expect(
      s.collections.containsKey(smartOfflineMixCollectionId),
      isTrue,
      reason: '全体削除にならない',
    );
    expect(s.isDownloaded('s1'), isTrue, reason: '共通曲は残る');
    expect(s.isDownloaded('p1'), isFalse, reason: 'そのまとまりだけの曲は消える');
    expect(s.smartExcludedCollectionIds, contains('VLPL_MY'));

    await h.dl.refreshSmartDownloads();
    await _settle(tester, 30);
    expect(
      h.dlState.collections.containsKey('VLPL_MY'),
      isFalse,
      reason: '次回更新で復活しない',
    );
  });

  testWidgets('collection header mark: smart record via '
      'downloadedCollectionId shows sparkle', (tester) async {
    final record = DownloadedCollectionRecord.withTracks(
      id: smartOfflineMixCollectionId,
      title: 'オフラインミックス',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('a'), _t('b')],
      downloadedAt: DateTime.utc(2026),
    );
    await _pumpCollectionHeader(
      tester,
      state: DownloadsState(
        isLoaded: true,
        items: {'a': _savedRecord('a'), 'b': _savedRecord('b')},
        collections: {smartOfflineMixCollectionId: record},
      ),
      args: const YtmCollectionRouteArgs(
        title: 'オフラインミックス',
        browseId: '',
        downloadedCollectionId: smartOfflineMixCollectionId,
      ),
    );
    final mark = tester.widget<DownloadedMark>(find.byType(DownloadedMark));
    expect(mark.kind, DownloadedMarkKind.smart);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsWidgets);
    expect(find.byTooltip('スマートダウンロード済み'), findsOneWidget);
  });

  testWidgets('collection header mark: manual record via '
      'downloadedCollectionId shows check', (tester) async {
    final record = DownloadedCollectionRecord.withTracks(
      id: 'VLPL_MY',
      title: 'My List',
      isPlaylist: true,
      tracks: [_t('a')],
      downloadedAt: DateTime.utc(2026),
    );
    await _pumpCollectionHeader(
      tester,
      state: DownloadsState(
        isLoaded: true,
        items: {'a': _savedRecord('a')},
        collections: {'VLPL_MY': record},
      ),
      args: const YtmCollectionRouteArgs(
        title: 'My List',
        browseId: 'VLPL_MY',
        downloadedCollectionId: 'VLPL_MY',
      ),
    );
    final mark = tester.widget<DownloadedMark>(find.byType(DownloadedMark));
    expect(mark.kind, DownloadedMarkKind.manual);
    expect(find.byTooltip('ダウンロード済み（手動）'), findsOneWidget);
  });

  testWidgets('collection header mark: smart record via browseId shows '
      'sparkle', (tester) async {
    final client = _Client()
      ..collections['VLPL_MY'] = () => _pages([
        [_t('a'), _t('b')],
      ]);
    final record = DownloadedCollectionRecord.withTracks(
      id: 'VLPL_MY',
      title: 'My List',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('a'), _t('b')],
      downloadedAt: DateTime.utc(2026),
    );
    await _pumpCollectionHeader(
      tester,
      client: client,
      state: DownloadsState(
        isLoaded: true,
        items: {'a': _savedRecord('a'), 'b': _savedRecord('b')},
        collections: {'VLPL_MY': record},
      ),
      args: const YtmCollectionRouteArgs(title: 'My List', browseId: 'VLPL_MY'),
    );
    final mark = tester.widget<DownloadedMark>(find.byType(DownloadedMark));
    expect(mark.kind, DownloadedMarkKind.smart);
    expect(find.byTooltip('スマートダウンロード済み'), findsOneWidget);
  });

  testWidgets('collection header mark: manual record via browseId shows '
      'check', (tester) async {
    final client = _Client()
      ..collections['VLPL_MY'] = () => _pages([
        [_t('a')],
      ]);
    final record = DownloadedCollectionRecord.withTracks(
      id: 'VLPL_MY',
      title: 'My List',
      isPlaylist: true,
      tracks: [_t('a')],
      downloadedAt: DateTime.utc(2026),
    );
    await _pumpCollectionHeader(
      tester,
      client: client,
      state: DownloadsState(
        isLoaded: true,
        items: {'a': _savedRecord('a')},
        collections: {'VLPL_MY': record},
      ),
      args: const YtmCollectionRouteArgs(title: 'My List', browseId: 'VLPL_MY'),
    );
    final mark = tester.widget<DownloadedMark>(find.byType(DownloadedMark));
    expect(mark.kind, DownloadedMarkKind.manual);
    expect(find.byTooltip('ダウンロード済み（手動）'), findsOneWidget);
  });

  testWidgets('collection header mark: no record but all tracks saved via '
      'other collections shows download done', (tester) async {
    final client = _Client()
      ..collections['VLPL_MY'] = () => _pages([
        [_t('a'), _t('b')],
      ]);
    await _pumpCollectionHeader(
      tester,
      client: client,
      state: DownloadsState(
        isLoaded: true,
        items: {'a': _savedRecord('a'), 'b': _savedRecord('b')},
      ),
      args: const YtmCollectionRouteArgs(title: 'My List', browseId: 'VLPL_MY'),
    );
    final mark = tester.widget<DownloadedMark>(find.byType(DownloadedMark));
    expect(mark.kind, DownloadedMarkKind.complete);
    expect(find.byIcon(Icons.download_done_rounded), findsWidgets);
    expect(find.byTooltip('すべてダウンロード済み'), findsOneWidget);
  });

  testWidgets('collection header mark: missing record via '
      'downloadedCollectionId shows download done', (tester) async {
    await _pumpCollectionHeader(
      tester,
      state: DownloadsState(isLoaded: true, items: {'a': _savedRecord('a')}),
      args: const YtmCollectionRouteArgs(
        title: 'Saved songs',
        browseId: '',
        downloadedCollectionId: 'missing',
        downloadedTrackIds: ['a'],
      ),
    );
    final mark = tester.widget<DownloadedMark>(find.byType(DownloadedMark));
    expect(mark.kind, DownloadedMarkKind.complete);
    expect(find.byTooltip('すべてダウンロード済み'), findsOneWidget);
  });
  testWidgets('downloads page: recent / mix / downloaded songs order, '
      'artwork, subtitle, marks and badges; recent menu is open-only and '
      'the opened screen has no bulk delete', (tester) async {
    YtmTrack albumTrack(String id) => YtmTrack(
      videoId: id,
      title: 'Song $id',
      artist: 'Band',
      album: 'Big Album',
      albumBrowseId: 'MPREb_big',
      artworkUrl: 'https://img.example/$id.jpg',
    );
    final mix = DownloadedCollectionRecord.withTracks(
      id: smartOfflineMixCollectionId,
      title: 'オフラインミックス',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('m1'), _t('m2')],
      downloadedAt: DateTime.utc(2026, 1, 3),
    );
    final saved = DownloadedCollectionRecord.withTracks(
      id: 'VLPL_MY',
      title: 'My List',
      isPlaylist: true,
      subtitle: 'Me',
      tracks: [_t('a'), _t('b')],
      downloadedAt: DateTime.utc(2026, 1, 2),
    );
    final state = DownloadsState(
      isLoaded: true,
      smartSettings: const SmartDownloadSettings(bannerDismissed: true),
      items: {
        'a': _savedRecord('a'),
        'b': _savedRecord('b'),
        'single': _savedRecord('single'),
        'm1': _savedRecord('m1'),
        'alb1': _savedTrackRecord(albumTrack('alb1')),
        'alb2': _savedTrackRecord(albumTrack('alb2')),
      },
      collections: {smartOfflineMixCollectionId: mix, 'VLPL_MY': saved},
      activeTasks: {
        'wait1': DownloadProgress(
          track: _t('wait1'),
          status: DownloadTaskStatus.queued,
          priority: DownloadPriority.singleManual,
          sequence: 1,
        ),
        'm2': DownloadProgress(
          track: _t('m2'),
          status: DownloadTaskStatus.queued,
          priority: DownloadPriority.smart,
          sequence: 2,
        ),
      },
    );
    final h = await _pump(
      tester,
      downloads: () => _SlowDownloads(state),
      recentTracks: [_t('single'), _t('x'), _t('a'), _t('single')],
    );
    await _filter(tester, 'downloads');

    // 並び: 最近再生 → ミックス → ダウンロードした曲 → 保存 → アルバム集約
    const rowKeys = [
      'downloaded_group_recently_played_downloads',
      'downloaded_group_col:smart:offline-mix',
      'downloaded_group_downloaded_singles',
      'downloaded_group_col:VLPL_MY',
      'downloaded_group_alb:id:MPREb_big',
    ];
    double? prevY;
    for (final k in rowKeys) {
      final finder = find.byKey(Key(k));
      expect(finder, findsOneWidget, reason: k);
      final y = tester.getTopLeft(finder).dy;
      if (prevY != null) expect(y, greaterThan(prevY), reason: k);
      prevY = y;
    }
    // 意匠: 3 リストは同梱アセット、保存・アルバムは従来どおり
    final rowArt = [
      for (final a in tester.widgetList<YtmArtwork>(find.byType(YtmArtwork)))
        if (a.size == 52) a.artworkUrl,
    ];
    expect(rowArt, [
      recentlyPlayedArtworkAsset,
      downloadMixArtworkAsset,
      downloadedSongsArtworkAsset,
      'https://img.example/a.jpg',
      'https://img.example/alb1.jpg',
    ]);
    // 最近再生の副題は自動プレイリスト＋曲数、種別マークなし。
    // 他リストから曲は消えない（a は保存、single はダウンロードした曲にも出る）
    final recentRow = find.byKey(
      const Key('downloaded_group_recently_played_downloads'),
    );
    expect(
      find.descendant(
        of: recentRow,
        matching: find.textContaining('自動プレイリスト • 2曲'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: recentRow, matching: find.byType(DownloadedMark)),
      findsNothing,
    );
    expect(find.textContaining('プレイリスト • Me • 2曲'), findsOneWidget);
    expect(find.textContaining('自動プレイリスト • 1曲'), findsOneWidget);
    // Waiting badges: none on recently played, clock icon (no spinner) on
    // mix and downloaded songs while their tasks are queued.
    expect(
      find.descendant(
        of: recentRow,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: recentRow,
        matching: find.byIcon(Icons.schedule_rounded),
      ),
      findsNothing,
    );
    for (final k in [
      'downloaded_group_col:smart:offline-mix',
      'downloaded_group_downloaded_singles',
    ]) {
      expect(
        find.descendant(
          of: find.byKey(Key(k)),
          matching: find.byIcon(Icons.schedule_rounded),
        ),
        findsOneWidget,
        reason: k,
      );
      expect(
        find.descendant(
          of: find.byKey(Key(k)),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
        reason: k,
      );
    }

    // 最近再生の行メニューは開く操作のみ（ピン・一括削除なし）、
    // メニューの画像も同じアセット
    await _openMenuOf(tester, '最近再生した曲');
    expect(_menuItems(), ['open']);
    final menuArt = [
      for (final a in tester.widgetList<YtmArtwork>(find.byType(YtmArtwork)))
        a.artworkUrl,
    ];
    expect(menuArt, contains(recentlyPlayedArtworkAsset));
    await _tapMenu(tester, 'open');
    await _settle(tester, 20);
    expect(find.byType(YtmCollectionScreen), findsOneWidget);
    expect(tileOf('Song single'), findsOneWidget);
    expect(tileOf('Song a'), findsOneWidget);
    expect(tileOf('Song x'), findsNothing);
    // 開いた先で 1 曲選んだら選んだ曲だけをキューにする（段階D）
    for (final title in ['Song single', 'Song a']) {
      final tile = tester.widget<YtmTrackTile>(tileOf(title));
      expect(tile.queueContext!.map((t) => t.title), [title], reason: title);
    }
    // ヘッダー画像も同じアセット。ダウンロードボタンは出さない
    final headerImages = [
      for (final im in tester.widgetList<Image>(find.byType(Image)))
        if (im.image is AssetImage) (im.image as AssetImage).assetName,
    ];
    expect(headerImages, contains(recentlyPlayedArtworkAsset));
    expect(find.byKey(const Key('collection_download_all_btn')), findsNothing);

    // 開いた先の…メニューは明示操作（全体対象）のみで一括削除なし
    await tester.tap(find.byKey(const Key('collection_playlist_menu')));
    await _settle(tester);
    expect(_menuItems(), ['playNext', 'shuffle', 'addToQueue']);
    await _tapMenu(tester, 'playNext');
    expect(h.player.nextAll.last, ['single', 'a']);

    // ヘッダーの全曲再生もリスト全体が対象
    await tester.tap(find.byTooltip('すべて再生'));
    await _settle(tester);
    expect(h.player.played.last, ['single', 'a']);
  });

  testWidgets('downloads grid keeps the same order and artwork, and long '
      'press on recent is open-only', (tester) async {
    final mix = DownloadedCollectionRecord.withTracks(
      id: smartOfflineMixCollectionId,
      title: 'オフラインミックス',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('m1')],
      downloadedAt: DateTime.utc(2026),
    );
    final state = DownloadsState(
      isLoaded: true,
      smartSettings: const SmartDownloadSettings(bannerDismissed: true),
      items: {'single': _savedRecord('single'), 'm1': _savedRecord('m1')},
      collections: {smartOfflineMixCollectionId: mix},
    );
    await _pump(
      tester,
      downloads: () => _SlowDownloads(state),
      recentTracks: [_t('single')],
    );
    await _filter(tester, 'downloads');
    await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
    await _settle(tester);

    const gridKeys = [
      'downloaded_grid_recently_played_downloads',
      'downloaded_grid_col:smart:offline-mix',
      'downloaded_grid_downloaded_singles',
    ];
    Offset? prevPos;
    for (final k in gridKeys) {
      final finder = find.byKey(Key(k));
      expect(finder, findsOneWidget, reason: k);
      final pos = tester.getTopLeft(finder);
      if (prevPos != null) {
        expect(
          pos.dy > prevPos.dy || (pos.dy == prevPos.dy && pos.dx > prevPos.dx),
          isTrue,
          reason: k,
        );
      }
      prevPos = pos;
    }
    final gridArt = [
      for (final a in tester.widgetList<YtmArtwork>(find.byType(YtmArtwork)))
        if (a.size > 52) a.artworkUrl,
    ];
    expect(gridArt, [
      recentlyPlayedArtworkAsset,
      downloadMixArtworkAsset,
      downloadedSongsArtworkAsset,
    ]);
    // 最近再生カードに種別マークなし
    expect(
      find.descendant(
        of: find.byKey(const Key('downloaded_grid_recently_played_downloads')),
        matching: find.byType(DownloadedMark),
      ),
      findsNothing,
    );

    await tester.longPress(find.text('最近再生した曲'));
    await _settle(tester);
    expect(_menuItems(), ['open']);
  });

  testWidgets('missing lists do not break the remaining order or artwork, '
      'and no recent match hides the list', (tester) async {
    Future<void> pumpState(
      DownloadsState state, {
      List<YtmTrack> recent = const [],
    }) async {
      SharedPreferences.setMockInitialValues({});
      await _pump(
        tester,
        downloads: () => _SlowDownloads(state),
        recentTracks: recent,
      );
      await _filter(tester, 'downloads');
    }

    Future<void> reset() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 2);
    }

    DownloadsState base({
      Map<String, DownloadedTrackRecord> items = const {},
      Map<String, DownloadedCollectionRecord> collections = const {},
      Map<String, DownloadProgress> activeTasks = const {},
    }) => DownloadsState(
      isLoaded: true,
      smartSettings: const SmartDownloadSettings(bannerDismissed: true),
      items: items,
      collections: collections,
      activeTasks: activeTasks,
    );

    // ダウンロードした曲だけ（最近再生該当なし・ミックスなし）
    await pumpState(
      base(items: {'single': _savedRecord('single')}),
      recent: [_t('x')],
    );
    expect(find.text('最近再生した曲'), findsNothing);
    expect(find.text('オフラインミックス'), findsNothing);
    expect(
      find.byKey(const Key('downloaded_group_downloaded_singles')),
      findsOneWidget,
    );
    expect(
      [
        for (final a in tester.widgetList<YtmArtwork>(find.byType(YtmArtwork)))
          if (a.size == 52) a.artworkUrl,
      ],
      [downloadedSongsArtworkAsset],
    );
    await reset();

    // ミックスだけ
    final mix = DownloadedCollectionRecord.withTracks(
      id: smartOfflineMixCollectionId,
      title: 'オフラインミックス',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('m1')],
      downloadedAt: DateTime.utc(2026),
    );
    await pumpState(
      base(
        items: {'m1': _savedRecord('m1')},
        collections: {smartOfflineMixCollectionId: mix},
      ),
    );
    expect(find.text('最近再生した曲'), findsNothing);
    expect(find.text('ダウンロードした曲'), findsNothing);
    expect(
      find.byKey(const Key('downloaded_group_col:smart:offline-mix')),
      findsOneWidget,
    );
    await reset();

    // 最近再生＋保存コレクションだけ（単体曲なし・ミックスなし）
    final saved = DownloadedCollectionRecord.withTracks(
      id: 'VLPL_MY',
      title: 'My List',
      isPlaylist: true,
      tracks: [_t('a')],
      downloadedAt: DateTime.utc(2026),
    );
    await pumpState(
      base(items: {'a': _savedRecord('a')}, collections: {'VLPL_MY': saved}),
      recent: [_t('a')],
    );
    expect(find.text('オフラインミックス'), findsNothing);
    expect(find.text('ダウンロードした曲'), findsNothing);
    final recentY = tester
        .getTopLeft(
          find.byKey(const Key('downloaded_group_recently_played_downloads')),
        )
        .dy;
    final savedY = tester
        .getTopLeft(find.byKey(const Key('downloaded_group_col:VLPL_MY')))
        .dy;
    expect(recentY, lessThan(savedY));
    await reset();

    // 単体曲が無く待機中単曲だけ: グループは出さずキュー要約で見せる
    await pumpState(
      base(
        activeTasks: {
          'wait1': DownloadProgress(
            track: _t('wait1'),
            status: DownloadTaskStatus.queued,
            priority: DownloadPriority.singleManual,
            sequence: 1,
          ),
        },
      ),
      recent: [_t('wait1')],
    );
    expect(
      find.byKey(const Key('downloaded_group_downloaded_singles')),
      findsNothing,
    );
    expect(find.text('最近再生した曲'), findsNothing);
    expect(find.byKey(const Key('download_queue_wait1')), findsOneWidget);
    expect(find.textContaining('オフライン保存できます'), findsOneWidget);
  });

  testWidgets('downloaded songs and mix keep bulk delete, and their opened '
      'headers use the same asset', (tester) async {
    final mix = DownloadedCollectionRecord.withTracks(
      id: smartOfflineMixCollectionId,
      title: 'オフラインミックス',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('m1')],
      downloadedAt: DateTime.utc(2026),
    );
    final state = DownloadsState(
      isLoaded: true,
      smartSettings: const SmartDownloadSettings(bannerDismissed: true),
      items: {'single': _savedRecord('single'), 'm1': _savedRecord('m1')},
      collections: {smartOfflineMixCollectionId: mix},
    );
    await _pump(tester, downloads: () => _SlowDownloads(state));
    await _filter(tester, 'downloads');

    // ダウンロードした曲の行メニューに一括削除あり、バッジはなし
    expect(
      find.descendant(
        of: find.byKey(const Key('downloaded_group_downloaded_singles')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    await _openMenuOf(tester, 'ダウンロードした曲');
    expect(_menuItems(), contains('deleteDownload'));
    final menuArt = [
      for (final a in tester.widgetList<YtmArtwork>(find.byType(YtmArtwork)))
        a.artworkUrl,
    ];
    expect(menuArt, contains(downloadedSongsArtworkAsset));
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);

    // 開いた先のヘッダーも同じアセット、…メニューにも一括削除あり
    await tester.tap(find.text('ダウンロードした曲'));
    await _settle(tester, 20);
    expect(find.byType(YtmCollectionScreen), findsOneWidget);
    final headerImages = [
      for (final im in tester.widgetList<Image>(find.byType(Image)))
        if (im.image is AssetImage) (im.image as AssetImage).assetName,
    ];
    expect(headerImages, contains(downloadedSongsArtworkAsset));
    await tester.tap(find.byKey(const Key('collection_playlist_menu')));
    await _settle(tester);
    expect(_menuItems(), contains('deleteDownload'));
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);
    await tester.tap(find.byTooltip('戻る'));
    await _settle(tester, 20);

    // ミックスも開いた先のヘッダーが新意匠で、一括削除あり
    await tester.tap(find.text('オフラインミックス'));
    await _settle(tester, 20);
    expect(find.byType(YtmCollectionScreen), findsOneWidget);
    final mixHeaderImages = [
      for (final im in tester.widgetList<Image>(find.byType(Image)))
        if (im.image is AssetImage) (im.image as AssetImage).assetName,
    ];
    expect(mixHeaderImages, contains(downloadMixArtworkAsset));
    await tester.tap(find.byKey(const Key('collection_playlist_menu')));
    await _settle(tester);
    expect(_menuItems(), contains('deleteDownload'));
  });

  testWidgets('downloaded songs opened from downloads keep the whole-list '
      'queue (single-track play is recent only)', (tester) async {
    final state = DownloadsState(
      isLoaded: true,
      smartSettings: const SmartDownloadSettings(bannerDismissed: true),
      items: {'s1': _savedRecord('s1'), 's2': _savedRecord('s2')},
    );
    await _pump(
      tester,
      downloads: () => _SlowDownloads(state),
      recentTracks: [_t('s1')],
    );
    await _filter(tester, 'downloads');
    await tester.tap(find.text('ダウンロードした曲'));
    await _settle(tester, 20);
    expect(find.byType(YtmCollectionScreen), findsOneWidget);
    for (final title in ['Song s1', 'Song s2']) {
      final tile = tester.widget<YtmTrackTile>(tileOf(title));
      expect(tile.queueContext!.map((t) => t.videoId).toSet(), {
        's1',
        's2',
      }, reason: title);
    }
  });

  testWidgets('history screen keeps the list and plays the chosen track only', (
    tester,
  ) async {
    final state = DownloadsState(
      isLoaded: true,
      smartSettings: const SmartDownloadSettings(bannerDismissed: true),
      items: {'single': _savedRecord('single')},
    );
    await _pump(
      tester,
      downloads: () => _SlowDownloads(state),
      recentTracks: [_t('x'), _t('single')],
    );
    await tester.tap(find.byKey(const Key('library_history_btn')));
    await _settle(tester);
    expect(find.byKey(const Key('library_history_list')), findsOneWidget);
    expect(find.text('Song x'), findsOneWidget);
    expect(find.text('Song single'), findsOneWidget);
    final tiles = tester.widgetList<YtmTrackTile>(find.byType(YtmTrackTile));
    // 表示は従来どおり全件。1 曲選んだら選んだ曲だけをキューにする（段階D）
    expect(tiles.map((t) => t.queueContext!.map((q) => q.videoId).toList()), [
      ['x'],
      ['single'],
    ]);
  });

  group('remove from the history (#301)', () {
    const removeKey = Key('track_menu_remove_from_history');

    testWidgets('history page: names the page, removes and reports', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        initialLocation: LibraryHistoryScreen.routePath,
        recentTracks: [_t('x'), _t('y')],
      );
      await tester.longPress(find.text('Song x'));
      await _settle(tester);
      expect(find.text('履歴から削除'), findsOneWidget);
      await tester.tap(find.byKey(removeKey));
      await _settle(tester);
      expect(h.player.removedFromHistory, ['x']);
      expect(find.text('Song x'), findsNothing);
      expect(find.text('Song y'), findsOneWidget);
      expect(find.text('履歴から削除しました'), findsOneWidget);
    });

    testWidgets('a failure is reported and the song stays', (tester) async {
      final h = await _pump(
        tester,
        initialLocation: LibraryHistoryScreen.routePath,
        recentTracks: [_t('x')],
      );
      h.player.removeResult = false;
      await tester.longPress(find.text('Song x'));
      await _settle(tester);
      await tester.tap(find.byKey(removeKey));
      await _settle(tester);
      expect(find.text('Song x'), findsOneWidget);
      expect(find.text('履歴から削除できませんでした'), findsOneWidget);
    });

    testWidgets('recently played downloads: gone from the list, file kept', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        downloads: () => _SlowDownloads(
          DownloadsState(
            isLoaded: true,
            items: {'a': _savedRecord('a'), 'b': _savedRecord('b')},
          ),
        ),
        initialLocation: '/browse',
        initialExtra: const YtmCollectionRouteArgs(
          title: '最近再生した曲',
          browseId: '',
          downloadedTrackIds: ['a', 'b'],
          downloadedGroupKind: DownloadedCollectionGroupKind.recentlyPlayed,
        ),
        recentTracks: [_t('a'), _t('b')],
      );
      await tester.longPress(find.text('Song a'));
      await _settle(tester);
      expect(find.text('最近再生した曲から削除'), findsOneWidget);
      await tester.tap(find.byKey(removeKey));
      await _settle(tester);
      expect(find.text('Song a'), findsNothing);
      expect(find.text('Song b'), findsOneWidget);
      expect(h.dlState.isDownloaded('a'), isTrue);
    });

    testWidgets('other collections and lists do not offer it', (tester) async {
      await _pump(
        tester,
        downloads: () => _SlowDownloads(
          DownloadsState(isLoaded: true, items: {'a': _savedRecord('a')}),
        ),
        initialLocation: '/browse',
        initialExtra: const YtmCollectionRouteArgs(
          title: 'Saved',
          browseId: '',
          downloadedTrackIds: ['a'],
          downloadedGroupKind: DownloadedCollectionGroupKind.downloadedSongs,
        ),
      );
      await tester.longPress(find.text('Song a'));
      await _settle(tester);
      expect(find.byKey(const Key('track_menu_add_to_queue')), findsOneWidget);
      expect(find.byKey(removeKey), findsNothing);
    });

    testWidgets('plain rows do not offer it', (tester) async {
      await _pump(tester, initialLocation: '/tiles');
      await tester.longPress(find.text('Song S1'));
      await _settle(tester);
      expect(find.byKey(const Key('track_menu_add_to_queue')), findsOneWidget);
      expect(find.byKey(removeKey), findsNothing);
      expect(find.byKey(const Key('track_menu_not_interested')), findsNothing);
    });

    for (final (name, locale, size, scale) in [
      ('360pt', const Locale('de'), const Size(360, 640), 1.0),
      ('RTL', const Locale('ar'), const Size(360, 640), 1.0),
      ('1.3x text', const Locale('fr'), const Size(360, 640), 1.3),
      ('landscape', const Locale('ru'), const Size(915, 412), 1.0),
    ]) {
      testWidgets('menu fits: $name', (tester) async {
        final h = await _pump(
          tester,
          initialLocation: LibraryHistoryScreen.routePath,
          recentTracks: [_t('x')],
        );
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: h.container,
            child: MaterialApp(
              theme: ThemeData.dark(),
              locale: locale,
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const LibraryHistoryScreen(),
            ),
          ),
        );
        await _settle(tester);
        await tester.longPress(find.text('Song x'));
        await _settle(tester);
        await tester.scrollUntilVisible(
          find.byKey(removeKey),
          100,
          scrollable: find.byType(Scrollable).last,
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(removeKey));
        await _settle(tester);
        expect(h.player.removedFromHistory, ['x']);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('downloaded collection artwork waiting vs running indicator', () {
    testWidgets(
      'shows progress ring only when a member runs and clock when only waiting',
      (tester) async {
        final runningCol = DownloadedCollectionRecord.withTracks(
          id: 'VLPL_RUN',
          title: 'Running List',
          isPlaylist: true,
          tracks: [_t('r_done'), _t('r_run'), _t('r_wait')],
          downloadedAt: DateTime.utc(2026, 12, 30, 10),
        );
        final waitingCol = DownloadedCollectionRecord.withTracks(
          id: 'VLPL_WAIT',
          title: 'Waiting List',
          isPlaylist: true,
          tracks: [_t('w_done'), _t('w_wait1'), _t('w_wait2')],
          downloadedAt: DateTime.utc(2026, 12, 30, 9),
        );

        // Waiting-only single manual task alongside running/waiting collections.
        final stateWaitingSingles = DownloadsState(
          isLoaded: true,
          smartSettings: const SmartDownloadSettings(bannerDismissed: true),
          items: {
            'single_done': _savedRecord('single_done'),
            'r_done': _savedRecord('r_done'),
            'w_done': _savedRecord('w_done'),
          },
          collections: {'VLPL_RUN': runningCol, 'VLPL_WAIT': waitingCol},
          activeTasks: {
            'r_run': DownloadProgress(
              track: _t('r_run'),
              progress: 0.4,
              status: DownloadTaskStatus.downloading,
              priority: DownloadPriority.manual,
              sequence: 1,
            ),
            'r_wait': DownloadProgress(
              track: _t('r_wait'),
              status: DownloadTaskStatus.queued,
              priority: DownloadPriority.manual,
              sequence: 2,
            ),
            'w_wait1': DownloadProgress(
              track: _t('w_wait1'),
              status: DownloadTaskStatus.queued,
              priority: DownloadPriority.manual,
              sequence: 3,
            ),
            'w_wait2': DownloadProgress(
              track: _t('w_wait2'),
              status: DownloadTaskStatus.queued,
              priority: DownloadPriority.manual,
              sequence: 4,
            ),
            'single_wait': DownloadProgress(
              track: _t('single_wait'),
              status: DownloadTaskStatus.queued,
              priority: DownloadPriority.singleManual,
              sequence: 5,
            ),
          },
        );

        await _pump(
          tester,
          downloads: () => _SlowDownloads(stateWaitingSingles),
        );
        await _filter(tester, 'downloads');

        final runGroup = find.byKey(const Key('downloaded_group_col:VLPL_RUN'));
        expect(runGroup, findsOneWidget);
        expect(
          find.descendant(
            of: runGroup,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: runGroup,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsNothing,
        );

        final waitGroup = find.byKey(
          const Key('downloaded_group_col:VLPL_WAIT'),
        );
        expect(waitGroup, findsOneWidget);
        expect(
          find.descendant(
            of: waitGroup,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: waitGroup,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );

        final singlesGroup = find.byKey(
          const Key('downloaded_group_downloaded_singles'),
        );
        expect(singlesGroup, findsOneWidget);
        expect(
          find.descendant(
            of: singlesGroup,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: singlesGroup,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await _settle(tester, 2);

        // Running single-manual task: Downloaded songs group shows ring.
        final stateRunningSingles = DownloadsState(
          isLoaded: true,
          smartSettings: const SmartDownloadSettings(bannerDismissed: true),
          items: {'single_done': _savedRecord('single_done')},
          activeTasks: {
            'single_run': DownloadProgress(
              track: _t('single_run'),
              progress: 0.25,
              status: DownloadTaskStatus.downloading,
              priority: DownloadPriority.singleManual,
              sequence: 1,
            ),
          },
        );
        await _pump(
          tester,
          downloads: () => _SlowDownloads(stateRunningSingles),
        );
        await _filter(tester, 'downloads');

        expect(
          find.descendant(
            of: singlesGroup,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: singlesGroup,
            matching: find.byIcon(Icons.schedule_rounded),
          ),
          findsNothing,
        );
      },
    );
  });
}
