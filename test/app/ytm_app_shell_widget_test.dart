import 'package:ytm_lyrics_ios/core/app_message.dart';

import 'dart:convert';
import 'dart:async';

import 'package:dio/dio.dart';

import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_artist_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_podcast_show_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/app/app_layout.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/features/auth/data/auth_credential_store.dart';
import 'package:ytm_lyrics_ios/features/auth/data/web_server_auth_client.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/autoplay_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/mini_player.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_menu_sheet.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_speed_provider.dart';

class _WidgetTestYtmClient implements YtmApiClient {
  final List<String> searchedQueries = [];

  static const _song1 = YtmTrack(
    videoId: 'wt_song_1',
    title: 'Midnight Velocity',
    artist: 'TestWave',
    album: 'SynthEP',
    durationSeconds: 190,
  );
  static const _song2 = YtmTrack(
    videoId: 'wt_song_2',
    title: 'Dawn Horizon',
    artist: 'Daylight Unit',
    album: 'MorningLP',
    durationSeconds: 210,
  );
  static const _album1 = YtmTrack(
    videoId: '',
    title: 'Neon Album',
    artist: 'TestWave',
    browseId: 'MPRE_neon',
  );

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async {
    return const [
      YtmShelf(title: 'クイックピック', items: [_song1, _song2]),
      YtmShelf(title: 'おすすめアルバム', items: [_album1]),
    ];
  }

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async {
    return const [
      YtmShelf(title: 'トップチャート', items: [_song2]),
    ];
  }

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async {
    searchedQueries.add(query);
    return const [_song1, _song2];
  }

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    return const YtmWatchNextResult(
      queue: [_song1, _song2],
      lyricsBrowseId: 'MPLYt_wt',
      relatedBrowseId: 'MPTRt_wt',
    );
  }

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    return const [
      YtmShelf(title: '関連ピックアップ', items: [_song2]),
    ];
  }

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async => false;

  @override
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield await fetchBrowseTracks(
      browseId,
      params: params,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => const [_song1, _song2];

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmAccountInfo?> fetchAccountInfo({
    YtmAuthCredentials? overrideCredentials,
    CancelToken? cancelToken,
  }) async =>
      const YtmAccountInfo(name: 'Test Listener', handle: '@testlistener');

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    return const [
      YtmShelf(title: '保存済みプレイリスト', items: [_song1]),
    ];
  }

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async {
    final shelves = await fetchLibrary(cancelToken: cancelToken);
    return YtmLibraryPage(
      items: [for (final s in shelves) ...s.items],
      shelves: shelves,
    );
  }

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
  }) =>
      watchBrowseTracks(browseId, params: params, cancelToken: cancelToken).map(
        (items) => YtmCollectionPage(
          header: const YtmCollectionHeader(),
          items: items,
          isComplete: false,
        ),
      );

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(name: 'Test Artist');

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
  }) async {
    throw const YtmAuthRequiredException('subscription');
  }

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async {
    return const [_song2];
  }

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://rr1.googlevideo.com/videoplayback?v=$videoId',
      mimeType: 'audio/mp4',
      bitrate: 129000,
      durationSeconds: 190,
      expiresAt: DateTime.now().add(const Duration(hours: 6)),
    );
  }
}

class _WidgetTestLyricsProvider implements LyricsProvider {
  _WidgetTestLyricsProvider({this.unisonLyricsId, this.extraLine = false});

  /// 指定すると Unison の投票ボタンが出る歌詞になる。
  final int? unisonLyricsId;

  /// シーク先の行をもう1行足す（歌詞タップのテスト用）。
  final bool extraLine;

  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      syncLevel: LyricsSyncLevel.syllable,
      lines: [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 5000,
          spans: [
            LyricsSpan(
              text: 'Racing through neon nights',
              startMs: 0,
              endMs: 5000,
            ),
          ],
          text: 'Racing through neon nights',
          translation: 'ネオンの夜を駆け抜ける',
        ),
        if (extraLine)
          const LyricsLine(
            index: 1,
            startMs: 60000,
            endMs: 65000,
            spans: [
              LyricsSpan(
                text: 'Second line far away',
                startMs: 60000,
                endMs: 65000,
              ),
            ],
            text: 'Second line far away',
          ),
      ],
      source: LyricsProviderType.unison,
      attribution: LyricsAttribution(
        providerName: 'Unison',
        providerUrl: 'https://unison.betterlyrics.org',
        submitterDisplayName: 'TestCurator',
        unisonLyricsId: unisonLyricsId,
      ),
    );
  }
}

class _PendingLyricsProvider implements LyricsProvider {
  final Completer<LyricsDocument?> completer = Completer<LyricsDocument?>();

  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) => completer.future;
}

class _NoOpWidgetTranslationService extends LyricsTranslationService {
  _NoOpWidgetTranslationService() : super(dio: Dio());

  @override
  Future<LyricsDocument> enhanceDocument(
    LyricsDocument doc, {
    required TranslationTargetLanguage targetLanguage,
    bool generateTranslation = true,
    bool generateTransliteration = true,
    CancelToken? cancelToken,
  }) async {
    return doc;
  }
}

class _MemoryAuthCredentialStore implements AuthCredentialStore {
  _MemoryAuthCredentialStore([this._creds]);

  YtmAuthCredentials? _creds;

  @override
  Future<YtmAuthCredentials?> load() async => _creds;

  @override
  Future<void> save(YtmAuthCredentials credentials) async {
    _creds = credentials;
  }

  @override
  Future<void> clear() async {
    _creds = null;
  }
}

class _FakeWebServerAuthClient extends WebServerAuthClient {
  _FakeWebServerAuthClient() : super(dio: Dio(), isWeb: false);

  WebServerAuthStatus _status = const WebServerAuthStatus(
    available: true,
    signedIn: false,
  );
  int _pollsWhileRunning = 0;

  @override
  bool get isEnabled => true;

  @override
  Future<WebServerAuthStatus> fetchSession({CancelToken? cancelToken}) async {
    if (_status.pcLoginRunning) {
      _pollsWhileRunning++;
      if (_pollsWhileRunning >= 1) {
        _status = const WebServerAuthStatus(
          available: true,
          signedIn: true,
          accountName: 'PC Linked User',
          accountHandle: '@pclinked',
          pcLoginRunning: false,
          pcLoginStatus: 'completed',
          pcLoginMessage: AppMessage.server('YouTube Music と連携しました'),
        );
      }
    }
    return _status;
  }

  @override
  Future<WebServerAuthStatus> startPcBrowserLogin({
    CancelToken? cancelToken,
  }) async {
    _pollsWhileRunning = 0;
    _status = const WebServerAuthStatus(
      available: true,
      signedIn: false,
      pcLoginRunning: true,
      pcLoginStatus: 'running',
      pcLoginMessage: AppMessage.server('PC 上に Google ログインウィンドウを開きました'),
    );
    return _status;
  }

  @override
  Future<void> clearServerSession({CancelToken? cancelToken}) async {
    _status = const WebServerAuthStatus(available: true, signedIn: false);
  }
}

Widget _buildTestApp(
  MockAudioBackend backend, {
  AuthCredentialStore? authStore,
  WebServerAuthClient? webAuthClient,
  YtmApiClient? ytmClient,
  OfflineMediaStore? offlineStore,
  LyricsProvider? lyricsProvider,
  YtmPlaylistApi? playlistApi,
  DownloadBytesFetcher? downloadFetcher,
  DevicePowerService? devicePowerService,
}) {
  return ProviderScope(
    overrides: [
      if (devicePowerService != null)
        devicePowerServiceProvider.overrideWithValue(devicePowerService),
      ytmInnerTubeClientProvider.overrideWithValue(
        ytmClient ?? _WidgetTestYtmClient(),
      ),
      audioBackendProvider.overrideWithValue(backend),
      offlineMediaStoreProvider.overrideWithValue(
        offlineStore ?? InMemoryOfflineMediaStore(),
      ),
      downloadBytesFetcherProvider.overrideWithValue(
        downloadFetcher ??
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int received, int total)? onReceiveProgress,
            }) async {
              onReceiveProgress?.call(2048, 2048);
              return (
                bytes: Uint8List.fromList(List<int>.filled(2048, 1)),
                contentType: 'audio/mp4',
              );
            },
      ),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(
          providers: [lyricsProvider ?? _WidgetTestLyricsProvider()],
        ),
      ),
      lyricsTranslationServiceProvider.overrideWithValue(
        _NoOpWidgetTranslationService(),
      ),
      authCredentialStoreProvider.overrideWithValue(
        authStore ?? _MemoryAuthCredentialStore(),
      ),
      if (webAuthClient != null)
        webServerAuthClientProvider.overrideWithValue(webAuthClient),
      if (playlistApi != null)
        ytmPlaylistApiProvider.overrideWithValue(playlistApi),
    ],
    child: const YtmLyricsApp(),
  );
}

class _FakeShellDevicePowerService implements DevicePowerService {
  final StreamController<DevicePowerState> controller =
      StreamController<DevicePowerState>.broadcast();

  @override
  Future<DevicePowerState> currentState() async => const DevicePowerState(
    charging: true,
    thermalLevel: ThermalLevel.nominal,
  );

  @override
  Stream<DevicePowerState> get states => controller.stream;
}

String? _currentVideoId(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Navigator).first))
        .read(playerControllerProvider)
        .currentTrack
        ?.videoId;

/// ホームの曲タップは選んだ 1 曲だけのキューになるため、曲送り（ジャケットの
/// 横スワイプ）を確かめるテストは 2 曲のキューを明示的に組み直す。
Future<void> _playTwoTrackQueue(WidgetTester tester) async {
  await ProviderScope.containerOf(tester.element(find.byType(Navigator).first))
      .read(playerControllerProvider.notifier)
      .playQueue(const [
        _WidgetTestYtmClient._song1,
        _WidgetTestYtmClient._song2,
      ]);
}

Future<void> _pumpFrames(WidgetTester tester, {int count = 6}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _exerciseFullNavigationFlow(WidgetTester tester) async {
  final backend = MockAudioBackend();
  await tester.pumpWidget(_buildTestApp(backend));
  await _pumpFrames(tester);

  // Home 表示確認（3×3 クイックアクセスは見出しなしで先頭表示）
  expect(find.byKey(const Key('home_brand_wordmark')), findsOneWidget);
  expect(find.byKey(const Key('home_speed_dial_section')), findsOneWidget);
  expect(find.text('クイックピック'), findsNothing);
  expect(find.text('もう一度聴く'), findsNothing);
  expect(find.text('Midnight Velocity'), findsOneWidget);

  // 検索タブへ切り替え（空クエリ時は発見棚が表示され、検索欄に直接入力できる）
  await tester.tap(find.byKey(const Key('nav_tab_search')));
  await _pumpFrames(tester, count: 8);
  expect(find.text('トップチャート'), findsOneWidget);

  await tester.enterText(find.byType(TextField), 'velocity');
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await _pumpFrames(tester, count: 6);

  expect(find.text('Midnight Velocity'), findsWidgets);
  await tester.tap(find.text('Midnight Velocity').first);
  await _pumpFrames(tester, count: 10);

  // サムネイル飛行遷移で全画面プレイヤーが開き、初期状態では歌詞非表示（YTM 風）
  expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
  expect(find.byType(LyricsView), findsNothing);

  // 歌詞アイコンでキューシート全展開の歌詞ページを表示する。
  // ヘッダー右はサーバー → 投票高評価 → 低評価 → …で、
  // ローマ字・対訳・省電力は…シートの中。
  await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
  await _pumpFrames(tester, count: 10);
  expect(find.byType(LyricsView), findsOneWidget);
  expect(find.byKey(const Key('lyrics_provider_btn')), findsOneWidget);
  expect(find.byKey(const Key('lyrics_vote_up_btn')), findsOneWidget);
  expect(find.byKey(const Key('lyrics_vote_down_btn')), findsOneWidget);
  expect(find.byKey(const Key('lyrics_more_btn')), findsOneWidget);
  expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
  final lyricsWidget = tester.widget<LyricsView>(find.byType(LyricsView));
  expect(lyricsWidget.document.lines.first.text, 'Racing through neon nights');
  expect(find.text('TestCurator'), findsOneWidget);
  await tester.tap(find.byKey(const Key('lyrics_more_btn')));
  await _pumpFrames(tester, count: 8);
  expect(find.byKey(const Key('lyrics_more_translation')), findsOneWidget);
  expect(find.byKey(const Key('lyrics_more_transliteration')), findsOneWidget);
  expect(find.byKey(const Key('lyrics_more_low_power')), findsOneWidget);
  await tester.tap(find.byKey(const Key('player_more_sheet_close')));
  await _pumpFrames(tester, count: 8);

  // 上部ミニバータップでシートを閉じて通常プレイヤーへ戻す
  await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
  await _pumpFrames(tester, count: 10);
  expect(find.byType(LyricsView), findsNothing);

  // 再生キュー・関連アイコンでドロワーを開き切り替え
  await tester.tap(find.byKey(const Key('player_queue_btn')));
  await _pumpFrames(tester, count: 8);
  expect(find.byKey(const Key('drawer_tab_queue_btn')), findsOneWidget);
  expect(find.text('Dawn Horizon'), findsWidgets);

  await tester.tap(find.byKey(const Key('drawer_tab_related_btn')));
  await _pumpFrames(tester, count: 8);
  expect(find.text('関連ピックアップ'), findsOneWidget);

  // 閉じるボタンは無く、シートヘッダーの下ドラッグで閉じる
  expect(find.byTooltip('キューを閉じる'), findsNothing);
  await tester.fling(
    find.byKey(const Key('drawer_tab_related_btn')),
    const Offset(0, 320),
    900,
  );
  await _pumpFrames(tester, count: 10);

  // 全画面プレイヤーを格納するとミニプレイヤーが常駐する
  await tester.tap(find.byTooltip('閉じる'));
  await _pumpFrames(tester, count: 10);
  expect(find.byType(FullScreenPlayerScreen), findsNothing);
  expect(find.byType(MiniPlayer), findsOneWidget);

  // ライブラリタブやサブ画面（設定）遷移中でもミニプレイヤーは継続表示される
  await tester.tap(find.byKey(const Key('nav_tab_library')));
  await _pumpFrames(tester, count: 8);
  expect(find.byKey(const Key('library_sort_dropdown')), findsOneWidget);
  expect(find.byType(MiniPlayer), findsOneWidget);

  await tester.tap(find.byTooltip('設定・アカウント').last);
  await _pumpFrames(tester, count: 8);
  expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
  expect(find.byType(MiniPlayer), findsOneWidget);

  // 設定シートを閉じてから、ミニプレイヤーをタップで再び全画面展開
  await tester.tap(find.byKey(const Key('account_sheet_close_btn')));
  await _pumpFrames(tester, count: 8);
  expect(find.byKey(const Key('settings_top_page')), findsNothing);
  await tester.tap(find.byType(MiniPlayer));
  await _pumpFrames(tester, count: 10);
  expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

  expect(tester.takeException(), isNull);
}

void main() {
  setUp(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
    binding.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.clearLocaleTestValue();
    binding.platformDispatcher.clearLocalesTestValue();
  });

  testWidgets(
    'navigates Home/Search/Library/MiniPlayer/Player at desktop 800x600',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await _exerciseFullNavigationFlow(tester);
    },
  );

  testWidgets(
    'thermal auto low power shows a notice and a mini player mark only while on (#95)',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final power = _FakeShellDevicePowerService();
      addTearDown(power.controller.close);
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), devicePowerService: power),
      );
      await _pumpFrames(tester);
      await _playTwoTrackQueue(tester);
      await _pumpFrames(tester);

      const mark = Key('mini_player_thermal_low_power');
      const notice = Key('thermal_low_power_notice');
      // 通常時は何も出ない。
      expect(find.byKey(mark), findsNothing);
      expect(find.byKey(notice), findsNothing);

      // Engages on battery (#240).
      power.controller.add(
        const DevicePowerState(
          charging: false,
          thermalLevel: ThermalLevel.serious,
        ),
      );
      await _pumpFrames(tester);
      expect(find.byKey(mark), findsOneWidget);
      expect(find.byKey(notice), findsOneWidget);
      expect(find.textContaining('省電力で動作しています'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 表示中もタブ切り替えはできる。
      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);

      // Once the first notice is gone, plugging in, unplugging or losing the
      // charging state keeps the mark and shows no new notice.
      await tester.pump(const Duration(seconds: 5));
      await _pumpFrames(tester);
      expect(find.byKey(notice), findsNothing);
      for (final charging in [true, false, null]) {
        power.controller.add(
          DevicePowerState(
            charging: charging,
            thermalLevel: ThermalLevel.serious,
          ),
        );
        await _pumpFrames(tester);
        expect(find.byKey(mark), findsOneWidget);
        expect(find.byKey(notice), findsNothing);
      }

      // Cooling down to fair clears the mark and announces it.
      power.controller.add(
        const DevicePowerState(charging: true, thermalLevel: ThermalLevel.fair),
      );
      await _pumpFrames(tester);
      expect(find.byKey(mark), findsNothing);
      expect(find.textContaining('省電力を解除しました'), findsOneWidget);
    },
  );

  testWidgets('manual low power shows no thermal notice or mark (#95)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final power = _FakeShellDevicePowerService();
    addTearDown(power.controller.close);
    await tester.pumpWidget(
      _buildTestApp(MockAudioBackend(), devicePowerService: power),
    );
    await _pumpFrames(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    container.read(lyricsSettingsProvider.notifier).toggleLowPowerMode();
    expect(container.read(lyricsSettingsProvider).lowPowerMode, isTrue);
    await _playTwoTrackQueue(tester);
    await _pumpFrames(tester);

    power.controller.add(
      const DevicePowerState(
        charging: true,
        thermalLevel: ThermalLevel.critical,
      ),
    );
    await _pumpFrames(tester);
    expect(container.read(thermalAutoLowPowerProvider), isTrue);
    expect(
      find.byKey(const Key('mini_player_thermal_low_power')),
      findsNothing,
    );
    expect(find.byKey(const Key('thermal_low_power_notice')), findsNothing);
  });

  testWidgets('the tab bar stays in place while the keyboard is shown', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
    });
    await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
    await _pumpFrames(tester);
    final nav = find.byKey(const Key('floating_glass_nav_bar'));
    final before = tester.getRect(nav);

    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await _pumpFrames(tester, count: 6);
    expect(tester.getRect(nav), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('navigates full flow at mobile 390x844 without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await _exerciseFullNavigationFlow(tester);
  });

  testWidgets(
    'supports interactive swipe gestures for tabs, MiniPlayer, artwork track skip, queue drawer, and collection Hero',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      // アルバムカードタップで Hero 付きコレクション詳細へ遷移し戻れる
      await tester.scrollUntilVisible(
        find.text('Neon Album'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Neon Album'));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(YtmCollectionScreen), findsOneWidget);
      await tester.tap(find.byTooltip('戻る'));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(YtmCollectionScreen), findsNothing);

      // 横スワイプで ホーム -> 検索 -> ホーム に追従切替
      await tester.fling(
        find.byType(PageView).first,
        const Offset(-320, 0),
        900,
      );
      await _pumpFrames(tester, count: 10);
      expect(find.text('トップチャート'), findsOneWidget);

      await tester.fling(
        find.byType(PageView).first,
        const Offset(320, 0),
        900,
      );
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('home_speed_dial_section')), findsOneWidget);

      // 曲再生 -> 閉じる -> ミニプレイヤーから上スワイプで再展開
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

      await tester.tap(find.byTooltip('閉じる'));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(MiniPlayer), findsOneWidget);

      await tester.fling(find.byType(MiniPlayer), const Offset(0, -320), 900);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

      // サムネイル左スワイプで次の曲へ切り替え
      await _playTwoTrackQueue(tester);
      await _pumpFrames(tester, count: 6);
      final artworkPager = find.byKey(const Key('player_artwork_pageview'));
      expect(artworkPager, findsOneWidget);
      await tester.fling(artworkPager, const Offset(-260, 0), 900);
      await _pumpFrames(tester, count: 10);
      expect(find.text('Dawn Horizon'), findsWidgets);

      // 上スワイプで再生キューを開き閉じる
      await tester.fling(artworkPager, const Offset(0, -280), 900);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('drawer_tab_queue_btn')), findsOneWidget);
      await tester.fling(
        find.byKey(const Key('drawer_tab_queue_btn')),
        const Offset(0, 320),
        900,
      );
      await _pumpFrames(tester, count: 10);

      // 下スワイプでミニプレイヤーへ収納
      await tester.fling(artworkPager, const Offset(0, 340), 900);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsNothing);
      expect(find.byType(MiniPlayer), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opens History screen from Library header button', (
    tester,
  ) async {
    final backend = MockAudioBackend();
    await tester.pumpWidget(_buildTestApp(backend));
    await _pumpFrames(tester);

    await tester.tap(find.byKey(const Key('nav_tab_library')));
    await _pumpFrames(tester, count: 8);

    expect(find.text('ローカル検証・歌詞ツール'), findsNothing);
    expect(find.text('歌詞プレイグラウンド'), findsNothing);
    await tester.tap(find.byKey(const Key('library_history_btn')));
    await _pumpFrames(tester, count: 8);

    expect(find.byKey(const Key('library_history_list')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opens SettingsScreen, toggles frame timing overlay, switches target language, and clears cache',
    (tester) async {
      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      await tester.tap(find.byTooltip('設定・アカウント').last);
      await _pumpFrames(tester, count: 8);

      // 設定トップ → 歌詞
      expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_category_lyrics')));
      await _pumpFrames(tester, count: 8);
      expect(find.text('自動翻訳を有効化'), findsNothing);
      expect(find.text('優先する歌詞対訳の言語'), findsOneWidget);
      expect(find.byKey(const Key('frame_timing_overlay_pill')), findsNothing);

      await tester.ensureVisible(
        find.byKey(const Key('settings_lyrics_target_lang_tile')),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(
        find.byKey(const Key('settings_lyrics_target_lang_tile')),
      );
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('settings_lyrics_target_lang_en')));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
      await _pumpFrames(tester, count: 12);

      // 戻って 外観
      await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
      await _pumpFrames(tester, count: 12);
      await tester.ensureVisible(
        find.byKey(const Key('settings_category_display')),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.byKey(const Key('settings_category_display')));
      await _pumpFrames(tester, count: 8);
      final profilerTile = find.text('フレームタイミング計測（FPS / UI / GPU）');
      await tester.ensureVisible(profilerTile);
      await _pumpFrames(tester, count: 4);
      await tester.tap(profilerTile);
      await _pumpFrames(tester);
      expect(
        find.byKey(const Key('frame_timing_overlay_pill')),
        findsOneWidget,
      );

      await tester.tap(profilerTile);
      await _pumpFrames(tester);
      expect(find.byKey(const Key('frame_timing_overlay_pill')), findsNothing);

      // 戻って ダウンロード
      await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
      await _pumpFrames(tester, count: 12);
      await tester.ensureVisible(
        find.byKey(const Key('settings_category_downloads')),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.byKey(const Key('settings_category_downloads')));
      await _pumpFrames(tester, count: 8);
      final clearBtn = find.widgetWithText(OutlinedButton, '消去');
      await tester.ensureVisible(clearBtn);
      await _pumpFrames(tester);
      await tester.tap(clearBtn);
      await _pumpFrames(tester);
      expect(find.text('歌詞・翻訳キャッシュを消去しました'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('LibraryScreen shows signed-in account shelves and liked songs', (
    tester,
  ) async {
    final backend = MockAudioBackend();
    final signedInStore = _MemoryAuthCredentialStore(
      YtmAuthCredentials(
        rawCookie: 'SAPISID=test_sid; SID=abc',
        sapisid: 'test_sid',
        accountName: 'Test Listener',
        accountHandle: '@testlistener',
        savedAt: DateTime.utc(2026, 1, 1),
      ),
    );
    await tester.pumpWidget(_buildTestApp(backend, authStore: signedInStore));
    await _pumpFrames(tester);

    await tester.tap(find.byKey(const Key('nav_tab_library')));
    await _pumpFrames(tester, count: 8);

    expect(find.byKey(const Key('account_avatar_button')), findsOneWidget);
    expect(find.text('T'), findsOneWidget);
    expect(find.text('連携中: Test Listener'), findsNothing);
    expect(find.text('@testlistener'), findsNothing);
    expect(find.byKey(const Key('library_sort_dropdown')), findsOneWidget);
    expect(find.byKey(const Key('library_history_btn')), findsOneWidget);
    expect(find.text('Midnight Velocity'), findsWidgets);
    expect(find.text('YouTube Music の高評価した曲'), findsNothing);
    expect(find.text('いいねした曲'), findsNothing);
    expect(find.text('最近再生した曲'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  Future<void> verifyOffsetSheetViewport(
    WidgetTester tester,
    Size viewport,
  ) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final backend = MockAudioBackend();
    await tester.pumpWidget(_buildTestApp(backend));
    await _pumpFrames(tester);

    await tester.tap(find.text('Midnight Velocity').first);
    await _pumpFrames(tester, count: 10);
    expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

    await tester.tap(find.byKey(const Key('player_more_btn')));
    await _pumpFrames(tester, count: 6);
    await tester.scrollUntilVisible(
      find.byKey(const Key('player_more_lyrics_settings')),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('player_more_sheet')),
        matching: find.byType(Scrollable),
      ),
    );
    await _pumpFrames(tester, count: 4);
    await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
    await _pumpFrames(tester, count: 6);

    // 設定画面方式の全高シート。…シートは閉じてから開く。
    expect(find.byKey(const Key('player_more_sheet')), findsNothing);
    expect(find.byKey(const Key('lyrics_settings_sheet_page')), findsOneWidget);
    expect(find.text('歌詞設定'), findsOneWidget);
    expect(find.byKey(const Key('lyrics_offset_minus10')), findsOneWidget);
    expect(find.byKey(const Key('lyrics_offset_plus10')), findsOneWidget);
    expect(find.textContaining('50 ms'), findsNothing);
    expect(find.byKey(const Key('lyrics_offset_slider')), findsOneWidget);
    expect(find.byTooltip('歌詞を再取得'), findsWidgets);

    final offsetValue = find.byKey(const Key('lyrics_offset_value'));
    expect(tester.widget<Text>(offsetValue).data, '0 ms');
    await tester.tap(find.byKey(const Key('lyrics_offset_plus10')));
    await _pumpFrames(tester);
    expect(tester.widget<Text>(offsetValue).data, '+10 ms');

    // スライダーの範囲外の保存値と合計行も、実際のシートで表示する。
    final container = ProviderScope.containerOf(tester.element(offsetValue));
    final settings = container.read(lyricsSettingsProvider.notifier);
    await settings.setOffsetMs(3000);
    await settings.setGlobalOffsetMs(200);
    await _pumpFrames(tester);
    expect(tester.widget<Text>(offsetValue).data, '+3000 ms');
    expect(find.byKey(const Key('lyrics_offset_range_note')), findsOneWidget);
    expect(
      find.text('全体 +200 ms ＋ この曲 +3000 ms ＝ 合計 +3200 ms'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('lyrics_offset_reset')));
    await settings.resetGlobalOffsetMs();
    await _pumpFrames(tester);
    expect(tester.widget<Text>(offsetValue).data, '0 ms');
    expect(find.byKey(const Key('lyrics_offset_total_summary')), findsNothing);

    // 提供元選択へ右遷移し、戻るボタンで戻れる。
    await tester.tap(
      find.byKey(const Key('lyrics_settings_provider_selection')),
    );
    await _pumpFrames(tester, count: 8);
    expect(
      find.byKey(const Key('lyrics_provider_selection_page')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('lyrics_settings_provider_auto')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('lyrics_settings_provider_order')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('sheet_page_back_btn')));
    await _pumpFrames(tester, count: 8);
    expect(find.byKey(const Key('lyrics_settings_sheet_page')), findsOneWidget);

    // 対訳言語は設定画面と共通の選択ページで選ぶ。
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_lyrics_target_lang_tile')),
      160,
      scrollable: find.descendant(
        of: find.byKey(const Key('lyrics_settings_sheet_page')),
        matching: find.byType(Scrollable),
      ),
    );
    await _pumpFrames(tester, count: 4);
    await tester.tap(find.byKey(const Key('settings_lyrics_target_lang_tile')));
    await _pumpFrames(tester, count: 8);
    await tester.tap(find.byKey(const Key('settings_lyrics_target_lang_en')));
    await _pumpFrames(tester, count: 4);
    // 下位ページの右の閉じるでシート全体を閉じられる。
    await tester.tap(find.byKey(const Key('sheet_page_close_btn')));
    await _pumpFrames(tester, count: 8);
    expect(find.byKey(const Key('lyrics_settings_sheet_page')), findsNothing);

    expect(tester.takeException(), isNull);
  }

  testWidgets('lyrics settings sheet renders without overflow at 800x600', (
    tester,
  ) async {
    await verifyOffsetSheetViewport(tester, const Size(800, 600));
  });

  testWidgets('lyrics settings sheet renders without overflow at 390x844', (
    tester,
  ) async {
    await verifyOffsetSheetViewport(tester, const Size(390, 844));
  });

  testWidgets(
    'starts PC browser login from /auth/login, polls completion, and updates Settings',
    (tester) async {
      final backend = MockAudioBackend();
      final fakeWebAuth = _FakeWebServerAuthClient();
      await tester.pumpWidget(
        _buildTestApp(backend, webAuthClient: fakeWebAuth),
      );
      await _pumpFrames(tester);

      await tester.tap(find.byTooltip('設定・アカウント').last);
      await _pumpFrames(tester, count: 8);

      // ログイン操作はアカウント画面側にある
      await tester.tap(find.byKey(const Key('settings_account_card')));
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.text('Google でログイン'));
      await _pumpFrames(tester, count: 8);

      expect(find.text('PC ブラウザで Google ログイン（かんたん連携）'), findsOneWidget);
      await tester.tap(find.text('PC で Google ログイン画面を開く'));
      await _pumpFrames(tester);

      expect(find.text('ログイン完了を待機中...'), findsOneWidget);

      // ポーリングタイマー（2秒間隔）を進めて完了レスポンスを受け取る
      await tester.pump(const Duration(seconds: 2));
      await _pumpFrames(tester, count: 8);

      expect(find.text('PC Linked User'), findsOneWidget);
      expect(find.text('PC サーバ連携中'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> exerciseFusedUiFlow(
    WidgetTester tester, {
    required Size viewport,
    required bool expectLyricsPage,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final backend = MockAudioBackend();
    final ytmClient = _WidgetTestYtmClient();
    await tester.pumpWidget(_buildTestApp(backend, ytmClient: ytmClient));
    await _pumpFrames(tester);

    // フローティングガラスナビ & Home 3x3 スピードダイヤル
    expect(find.byKey(const Key('floating_glass_nav_bar')), findsOneWidget);
    expect(find.byKey(const Key('home_speed_dial_section')), findsOneWidget);

    // U1: ムードチップのタップ領域は高さ 44（見た目のピルは 36）
    final moodTarget = find.ancestor(
      of: find.byKey(const Key('home_mood_chip_relax')),
      matching: find.byType(MinTapTarget),
    );
    expect(
      tester.getSize(moodTarget).height,
      greaterThanOrEqualTo(kMinTapTarget - 0.5),
    );
    // 見た目のピル（36、枠線 1 の内側の押下面は 34）は変えない
    expect(
      tester.getSize(find.byKey(const Key('home_mood_chip_relax'))).height,
      closeTo(34, 0.5),
    );
    // チップの余白（ピルの外側）を押しても選択される
    final moodPill = tester.getRect(
      find.byKey(const Key('home_mood_chip_relax')),
    );
    await tester.tapAt(Offset(moodPill.center.dx, moodPill.top - 3));
    await _pumpFrames(tester, count: 6);
    expect(ytmClient.searchedQueries, contains('リラックス 音楽'));
    await tester.tap(find.byKey(const Key('home_mood_chip_relax')));
    await _pumpFrames(tester, count: 6);

    // ムードチップで検索切り替え & 再タップ解除
    await tester.tap(find.byKey(const Key('home_mood_chip_relax')));
    await _pumpFrames(tester, count: 6);
    expect(ytmClient.searchedQueries, contains('リラックス 音楽'));
    expect(find.text('リラックス のスピードダイヤル'), findsOneWidget);

    await tester.tap(find.byKey(const Key('home_mood_chip_relax')));
    await _pumpFrames(tester, count: 6);
    expect(find.byKey(const Key('home_speed_dial_section')), findsOneWidget);

    // Search タブで 2 列カラーカテゴリ（初期4件 -> 8件展開 -> タップ検索）
    await tester.tap(find.byKey(const Key('nav_tab_search')));
    await _pumpFrames(tester, count: 8);
    expect(find.byKey(const Key('search_category_grid')), findsOneWidget);
    expect(find.text('K-Pop'), findsNothing);

    await tester.tap(find.byKey(const Key('search_category_expand_btn')));
    await _pumpFrames(tester, count: 6);
    expect(find.text('K-Pop'), findsOneWidget);

    await tester.tap(find.byKey(const Key('search_category_anime')));
    await _pumpFrames(tester, count: 6);
    expect(ytmClient.searchedQueries, contains('アニメ ソング'));
    expect(find.text('Midnight Velocity'), findsWidgets);

    // 全画面プレイヤー展開 & Apple風カプセルシークバー
    await tester.tap(find.text('Midnight Velocity').first);
    await _pumpFrames(tester, count: 10);
    expect(find.byKey(const Key('player_capsule_scrub_bar')), findsOneWidget);

    // 透過グラスキュー & 次をクリア
    await tester.tap(find.byKey(const Key('player_queue_btn')));
    await _pumpFrames(tester, count: 8);
    expect(find.byKey(const Key('queue_glass_sheet')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('queue_sheet_container')),
        matching: find.text('Dawn Horizon'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('queue_clear_upcoming_pill')));
    await _pumpFrames(tester, count: 4);
    // キューからは消え、自動再生（初期値オン）の関連曲として薄く並ぶ
    expect(
      find.descendant(
        of: find.byKey(const Key('queue_sheet_container')),
        matching: find.text('Dawn Horizon'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('queue_autoplay_item_0')),
        matching: find.text('Dawn Horizon'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('queue_autoplay_switch')), findsOneWidget);
    await tester.fling(
      find.byKey(const Key('drawer_tab_queue_btn')),
      const Offset(0, 320),
      900,
    );
    await _pumpFrames(tester, count: 10);

    // モバイル時: 歌詞ページは全展開シートで、浮遊操作は無く
    // 無操作でもミニバーが消えない
    if (expectLyricsPage) {
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
      expect(find.byKey(const Key('lyrics_floating_controls')), findsNothing);

      await tester.pump(const Duration(seconds: 4));
      await _pumpFrames(tester, count: 6);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);

      // 歌詞表示中はシート下の閉じるボタンに触れない。ミニバーで閉じてから格納する
      expect(find.byTooltip('閉じる').hitTestable(), findsNothing);
      await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsNothing);
    }

    // 格納してフローティングミニプレイヤーのまま Library タブ（フィルタ + グリッド切替）
    await tester.tap(find.byTooltip('閉じる'));
    await _pumpFrames(tester, count: 10);
    expect(find.byType(FullScreenPlayerScreen), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav_tab_library')));
    await _pumpFrames(tester, count: 8);
    final downloadsFilterFinder = find.byKey(
      const Key('library_filter_downloads'),
    );
    await tester.ensureVisible(downloadsFilterFinder);
    await _pumpFrames(tester, count: 2);
    await tester.tap(downloadsFilterFinder);
    await _pumpFrames(tester, count: 4);
    expect(find.text('ローカル検証・歌詞ツール'), findsNothing);
    await tester.tap(downloadsFilterFinder);
    await _pumpFrames(tester, count: 4);

    await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
    await _pumpFrames(tester, count: 4);
    expect(find.byTooltip('リスト表示に切替'), findsOneWidget);

    await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
    await _pumpFrames(tester, count: 4);
    expect(find.byTooltip('グリッド表示に切替'), findsOneWidget);

    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'fused Apple x YTM UI works cleanly with lyrics page at mobile 390x844',
    (tester) async {
      await exerciseFusedUiFlow(
        tester,
        viewport: const Size(390, 844),
        expectLyricsPage: true,
      );
    },
  );

  testWidgets(
    'fused Apple x YTM UI renders without overflow at desktop 800x600',
    (tester) async {
      await exerciseFusedUiFlow(
        tester,
        viewport: const Size(800, 600),
        expectLyricsPage: false,
      );
    },
  );

  testWidgets(
    'player_related_btn opens related page on first tap and lyrics page unmounts on close',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      final ytmClient = _WidgetTestYtmClient();
      await tester.pumpWidget(_buildTestApp(backend, ytmClient: ytmClient));
      await _pumpFrames(tester);

      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      expect(find.byType(LyricsView), findsNothing);

      // 関連ボタン初回タップで直接 関連ピックアップ（Page 2）が開くこと
      await tester.tap(find.byKey(const Key('player_related_btn')));
      await _pumpFrames(tester, count: 8);
      expect(find.text('関連ピックアップ'), findsOneWidget);

      await tester.fling(
        find.byKey(const Key('drawer_tab_related_btn')),
        const Offset(0, 320),
        900,
      );
      await _pumpFrames(tester, count: 10);

      // 歌詞ページを開き、ミニバータップで閉じるとアンマウントされる
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsOneWidget);

      await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ホームで1曲選ぶとキューはその1曲だけになり、続きは自動再生候補になる', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
    await _pumpFrames(tester);

    await tester.tap(find.text('Midnight Velocity').first);
    await _pumpFrames(tester, count: 10);
    final state = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    ).read(playerControllerProvider);
    expect(state.queue.map((t) => t.videoId), ['wt_song_1']);
    expect(state.autoplayTracks.map((t) => t.videoId), ['wt_song_2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'artwork pager keeps swiped track after lyrics page and home track tap always opens artwork mode',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      final ytmClient = _WidgetTestYtmClient();
      await tester.pumpWidget(_buildTestApp(backend, ytmClient: ytmClient));
      await _pumpFrames(tester);

      // 1曲目を開き、2曲のキューで横スワイプして2曲目（Dawn Horizon）へ移動
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      await _playTwoTrackQueue(tester);
      await _pumpFrames(tester, count: 6);
      final pagerFinder = find.byKey(const Key('player_artwork_pageview'));
      expect(pagerFinder, findsOneWidget);
      await tester.fling(pagerFinder, const Offset(-260, 0), 900);
      await _pumpFrames(tester, count: 10);
      expect(find.text('Dawn Horizon'), findsWidgets);

      // 歌詞ページを開いて閉じた後も PageView は 2曲目（index 1）を指し続ける
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsOneWidget);

      await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsNothing);
      final restoredPager = tester.widget<PageView>(pagerFinder);
      expect(restoredPager.controller?.page?.round(), 1);

      // 歌詞ページのままホームへ閉じ、別曲タップ時はジャケット画面で開く
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsOneWidget);

      // Close the sheet via downward flick on the mini bar before collapsing.
      expect(find.byTooltip('閉じる').hitTestable(), findsNothing);
      await tester.fling(
        find.byKey(const Key('queue_full_mini_bar')),
        const Offset(0, 360),
        900,
      );
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsNothing);
      await tester.tap(find.byTooltip('閉じる'));
      await _pumpFrames(tester, count: 10);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      expect(find.byType(LyricsView), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('iPhone safe-area lyrics sheet extends to physical bottom edge, '
      'small pull snaps back and large pull closes to peek', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewPadding();
    });

    final backend = MockAudioBackend();
    await tester.pumpWidget(_buildTestApp(backend));
    await _pumpFrames(tester);

    await tester.tap(find.text('Midnight Velocity').first);
    await _pumpFrames(tester, count: 10);
    expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
    await _pumpFrames(tester, count: 12);
    expect(find.byType(LyricsView), findsOneWidget);

    // シートは物理下端まで届き、上部ミニバーはセーフエリア直下・高さ72
    final sheetRect = tester.getRect(
      find.byKey(const Key('queue_sheet_container')),
    );
    expect(sheetRect.bottom, closeTo(844.0, 0.5));
    final miniRect = tester.getRect(
      find.byKey(const Key('queue_full_mini_bar')),
    );
    expect(miniRect.top, closeTo(59.0, 0.5));
    expect(miniRect.height, closeTo(72.0, 0.5));
    expect(sheetRect.top, closeTo(miniRect.bottom, 0.5));

    // 歌詞ページの背景は透明（ガラス度合い0）でスクリムも無い
    final glassOpacity = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.byKey(const Key('queue_glass_sheet')),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(glassOpacity.opacity, closeTo(0.0, 0.01));
    expect(
      find.byKey(const ValueKey('mobile_stage_drawer_scrim')),
      findsNothing,
    );

    // 小さい引きは全展開へ戻る（halfで止まらない）
    await tester.dragFrom(
      tester.getCenter(find.byKey(const Key('drawer_tab_lyrics_btn'))),
      const Offset(0, 60),
    );
    await _pumpFrames(tester, count: 12);
    expect(find.byType(LyricsView), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const Key('queue_sheet_container'))).top,
      closeTo(sheetRect.top, 1.0),
    );

    // 大きい引きは閉じて peek になり、ラベルはキュー表示（次に再生）
    await tester.dragFrom(
      tester.getCenter(find.byKey(const Key('drawer_tab_lyrics_btn'))),
      const Offset(0, 420),
    );
    await _pumpFrames(tester, count: 14);
    expect(find.byType(LyricsView), findsNothing);
    expect(find.byKey(const Key('player_queue_peek_bar')), findsOneWidget);
    expect(find.text('次に再生'), findsWidgets);

    // peek タップでは前回歌詞でも常にキューリストが半分で開く
    await tester.tap(find.byKey(const Key('player_queue_peek_bar')));
    await _pumpFrames(tester, count: 12);
    expect(find.byType(LyricsView), findsNothing);
    expect(find.text('Dawn Horizon'), findsWidgets);
    expect(find.byKey(const Key('queue_sheet_container')), findsOneWidget);

    // 選択中タブ（キュー）の再押下で閉じる
    await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
    await _pumpFrames(tester, count: 14);
    expect(find.byKey(const Key('player_queue_peek_bar')), findsOneWidget);

    // 歌詞⇔キューはタブで直通（遅延遷移なし）
    await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
    await _pumpFrames(tester, count: 12);
    expect(find.byType(LyricsView), findsOneWidget);
    await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
    await _pumpFrames(tester, count: 8);
    expect(find.text('Dawn Horizon'), findsWidgets);
    await tester.tap(find.byKey(const Key('drawer_tab_lyrics_btn')));
    await _pumpFrames(tester, count: 8);
    expect(find.byType(LyricsView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'overlay flight and lyrics sheet transition smoothly mid-animation',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      // 曲タップ直後の飛行遷移がテレポートせず中間フレームに存在すること
      await tester.tap(find.text('Midnight Velocity').first);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      expect(
        find.byKey(const ValueKey('overlay_flying_artwork')),
        findsOneWidget,
      );

      await _pumpFrames(tester, count: 8);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('overlay_flying_artwork')),
        findsNothing,
      );

      // 歌詞シート展開の中間フレームでもモーフアートワークが存在すること
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const Key('queue_morph_artwork')), findsOneWidget);
      expect(find.byKey(const Key('queue_sheet_container')), findsOneWidget);

      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // ワイド画面 (1024x768) へ切り替えてもオーバーフローしないこと。
      // レイアウト切替でシートは閉じ、保持ページは歌詞のまま。
      tester.view.physicalSize = const Size(1024, 768);
      await _pumpFrames(tester, count: 12);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'delayed auth waits before initial Home fetch, preloads Explore/Library/Liked on startup, and restores disk cache',
    (tester) async {
      final creds = YtmAuthCredentials(
        rawCookie: 'SAPISID=delayed_sid; SID=abc',
        sapisid: 'delayed_sid',
        accountName: 'Delayed Listener',
        savedAt: DateTime.utc(2026, 12, 9),
      );

      final delayedStore = _DelayedAuthCredentialStore(
        creds: creds,
        delay: const Duration(milliseconds: 50),
      );
      final client = _TrackingAuthYtmClient();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ytmInnerTubeClientProvider.overrideWith((ref) {
              client.readAuth = () => ref.read(authControllerProvider);
              return client;
            }),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: [_WidgetTestLyricsProvider()]),
            ),
            lyricsTranslationServiceProvider.overrideWithValue(
              _NoOpWidgetTranslationService(),
            ),
            authCredentialStoreProvider.overrideWithValue(delayedStore),
          ],
          child: const YtmLyricsApp(),
        ),
      );
      await _pumpFrames(tester, count: 6);

      // 認証読み込み完了前のゲスト取得が発生せず、初回表示からサインイン済みホームが出ること
      expect(client.homeAuthSnapshots, isNotEmpty);
      expect(
        client.homeAuthSnapshots.every((s) => !s.isLoading && s.isSignedIn),
        isTrue,
      );
      expect(find.text('パーソナライズホーム'), findsOneWidget);
      expect(find.text('あなたへのおすすめ'), findsOneWidget);

      // タブ遷移しなくても Explore / Library / Liked が起動時にプリロードされていること
      expect(client.exploreCalls, greaterThanOrEqualTo(1));
      expect(client.libraryCalls, greaterThanOrEqualTo(1));
      expect(client.likedCalls, greaterThanOrEqualTo(1));

      final prefs = await SharedPreferences.getInstance();
      final cacheKeys = prefs
          .getKeys()
          .where((k) => k.startsWith('ytm_feed_cache_v1_'))
          .toList();
      expect(cacheKeys.length, greaterThanOrEqualTo(4));

      // 2回目起動: ネットワーク応答前でも永続キャッシュから即時表示されること
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 2);

      final slowClient = _TrackingAuthYtmClient(
        networkDelay: const Duration(milliseconds: 200),
      );
      final fastStore = _MemoryAuthCredentialStore(creds);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ytmInnerTubeClientProvider.overrideWith((ref) {
              slowClient.readAuth = () => ref.read(authControllerProvider);
              return slowClient;
            }),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: [_WidgetTestLyricsProvider()]),
            ),
            lyricsTranslationServiceProvider.overrideWithValue(
              _NoOpWidgetTranslationService(),
            ),
            authCredentialStoreProvider.overrideWithValue(fastStore),
          ],
          child: const YtmLyricsApp(),
        ),
      );
      await _pumpFrames(tester, count: 2);

      expect(find.text('あなたへのおすすめ'), findsOneWidget);

      // ライブラリ・検索へ移動してもキャッシュから即座に表示されること
      await tester.tap(find.byKey(const Key('nav_tab_library')));
      await _pumpFrames(tester, count: 4);
      expect(find.text('Dawn Horizon'), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester, count: 4);
      expect(find.text('検索タブ発見棚'), findsOneWidget);

      // バックグラウンド再検証の完了まで進めてタイマーリークが無いこと
      await _pumpFrames(tester, count: 6);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search dismisses keyboard across tab/route transitions and top-left back button exits search',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      FocusNode? searchFieldFocus() {
        final finder = find.descendant(
          of: find.byType(SearchScreen, skipOffstage: false),
          matching: find.byType(TextField, skipOffstage: false),
          skipOffstage: false,
        );
        if (finder.evaluate().isEmpty) return null;
        return tester.widget<TextField>(finder).focusNode;
      }

      // 下部ナビの検索タブ押下では自動フォーカスしないこと
      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester, count: 8);
      expect(searchFieldFocus()?.hasFocus, isFalse);

      // ホームへ戻ってヘッダーの検索アイコンを押すと自動でフォーカスが入ること
      await tester.tap(find.byKey(const Key('nav_tab_home')));
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('home_search_btn')));
      await _pumpFrames(tester, count: 8);
      expect(searchFieldFocus()?.hasFocus, isTrue);
      expect(find.byKey(const Key('search_back_button')), findsOneWidget);

      // 左上戻るボタンでフォーカスが外れ、戻るボタンも閉じること
      await tester.tap(find.byKey(const Key('search_back_button')));
      await _pumpFrames(tester, count: 6);
      expect(searchFieldFocus()?.hasFocus, isFalse);
      expect(find.byKey(const Key('search_back_button')), findsNothing);

      // 検索実行時は左上戻るボタンが残り、タップで結果クリア＋初期画面へ戻ること
      await tester.enterText(
        find.descendant(
          of: find.byType(SearchScreen),
          matching: find.byType(TextField),
        ),
        'velocity',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester, count: 6);
      expect(find.text('Midnight Velocity'), findsWidgets);
      expect(find.byKey(const Key('search_back_button')), findsOneWidget);
      expect(searchFieldFocus()?.hasFocus, isFalse);

      await tester.tap(find.byKey(const Key('search_back_button')));
      await _pumpFrames(tester, count: 6);
      final searchField = tester.widget<TextField>(
        find.descendant(
          of: find.byType(SearchScreen),
          matching: find.byType(TextField),
        ),
      );
      expect(searchField.controller?.text, isEmpty);
      expect(find.text('トップチャート'), findsOneWidget);
      expect(find.byKey(const Key('search_back_button')), findsNothing);

      // キーボード表示のままホームタブへ遷移したらフォーカスが外れること
      await tester.tap(
        find.descendant(
          of: find.byType(SearchScreen),
          matching: find.byType(TextField),
        ),
      );
      await _pumpFrames(tester, count: 4);
      expect(searchFieldFocus()?.hasFocus, isTrue);

      await tester.tap(find.byKey(const Key('nav_tab_home')));
      await _pumpFrames(tester, count: 8);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(searchFieldFocus()?.hasFocus, isFalse);

      // 再度検索フォーカス中に設定画面へ push したらフォーカスが外れること
      await tester.tap(find.byKey(const Key('home_search_btn')));
      await _pumpFrames(tester, count: 8);
      expect(searchFieldFocus()?.hasFocus, isTrue);

      await tester.tap(find.byTooltip('設定・アカウント').last);
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
      expect(searchFieldFocus()?.hasFocus, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('search result plays as a single-track queue', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
    await _pumpFrames(tester);
    await tester.tap(find.byKey(const Key('nav_tab_search')));
    await _pumpFrames(tester, count: 8);
    await tester.enterText(
      find.descendant(
        of: find.byType(SearchScreen),
        matching: find.byType(TextField),
      ),
      'velocity',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpFrames(tester, count: 8);

    final tiles = find.descendant(
      of: find.byType(SearchScreen),
      matching: find.byType(YtmTrackTile),
    );
    expect(tiles, findsNWidgets(2));
    // 2件目を再生しても、検索結果順のキューにはならない。
    await tester.tap(tiles.at(1));
    await _pumpFrames(tester, count: 12);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(FullScreenPlayerScreen)),
    );
    final state = container.read(playerControllerProvider);
    expect(state.currentTrack?.videoId, 'wt_song_2');
    expect(state.queue.map((t) => t.videoId), ['wt_song_2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Home displays 3x3 Quick Access above 最近再生した曲 without header and supports long-press pin persistence',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      // 再生して最近再生した曲を生成し、ホームへ戻る
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      await tester.tap(find.byTooltip('閉じる'));
      await _pumpFrames(tester, count: 10);

      expect(find.byKey(const Key('home_speed_dial_section')), findsOneWidget);
      expect(find.text('最近再生した曲'), findsOneWidget);
      expect(find.text('もう一度聴く'), findsNothing);
      final quickRect = tester.getRect(
        find.byKey(const Key('home_speed_dial_section')),
      );
      final recentRect = tester.getRect(find.text('最近再生した曲'));
      expect(quickRect.bottom, lessThanOrEqualTo(recentRect.top + 1.0));

      // 長押しでピン止めし、ピンバッジが表示され、再起動後も維持される
      final firstTileText = find
          .descendant(
            of: find.byKey(const Key('home_speed_dial_section')),
            matching: find.text('Midnight Velocity'),
          )
          .first;
      await tester.longPress(firstTileText);
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('track_menu_pin')), findsOneWidget);

      await tester.tap(find.byKey(const Key('track_menu_pin')));
      await _pumpFrames(tester, count: 8);
      expect(
        find.byKey(const Key('quick_access_pin_badge_wt_song_1')),
        findsOneWidget,
      );

      // 再マウント後もピン止めが永続化されていること
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 2);
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester, count: 6);
      expect(
        find.byKey(const Key('quick_access_pin_badge_wt_song_1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Account avatar replaces gear icon and opens Settings on tap', (
    tester,
  ) async {
    final backend = MockAudioBackend();
    final signedInStore = _MemoryAuthCredentialStore(
      YtmAuthCredentials(
        rawCookie: 'SAPISID=test_sid; SID=abc',
        sapisid: 'test_sid',
        accountName: 'Test Listener',
        accountHandle: '@testlistener',
        savedAt: DateTime.utc(2026, 1, 1),
      ),
    );
    await tester.pumpWidget(_buildTestApp(backend, authStore: signedInStore));
    await _pumpFrames(tester);

    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.byKey(const Key('account_avatar_button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('account_avatar_button')).first);
    await _pumpFrames(tester, count: 8);
    // 先頭は設定トップで、先頭のアカウントカードに要約が出る
    expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
    expect(find.text('Test Listener'), findsOneWidget);
    expect(find.text('@testlistener'), findsOneWidget);

    // 開いている間に /settings ランチャー等から再度開こうとしても重ねない
    unawaited(
      showAccountSheet(
        tester.element(find.byKey(const Key('account_avatar_button')).first),
        openSettings: true,
      ),
    );
    await _pumpFrames(tester, count: 8);
    expect(
      find.byKey(const Key('settings_top_page'), skipOffstage: false),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Player places 3-icon row above seekbar and lyrics sheet closes from mini bar',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);

      final toggleRectArtwork = tester.getRect(
        find.byKey(const Key('player_lyrics_toggle_btn')),
      );
      final scrubRectArtwork = tester.getRect(
        find.byKey(const Key('player_capsule_scrub_bar')),
      );
      expect(toggleRectArtwork.bottom, lessThan(scrubRectArtwork.top));

      // 歌詞ページではシート内タブが歌詞より上にあり、
      // 上部ミニバーの下端スクラブでシークできる形になっている
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      final tabRectLyrics = tester.getRect(
        find.byKey(const Key('drawer_tab_lyrics_btn')),
      );
      final lyricsRect = tester.getRect(find.byType(LyricsView));
      expect(tabRectLyrics.bottom, lessThanOrEqualTo(lyricsRect.top + 1));
      // 全展開では独立レイヤーのシークバーがミニバーのスクラブ帯を担い、
      // ミニバー側の帯は出ない（シークバーは 1 本だけ）。
      expect(find.byKey(const Key('queue_mini_scrub_bar')), findsNothing);
      expect(find.byKey(const Key('player_capsule_scrub_bar')), findsOneWidget);
      final fullScrubRect = tester.getRect(
        find.byKey(const Key('player_capsule_scrub_bar')),
      );
      // 中心はミニバー下端付近（safe top 0 + 66）、左右余白 14。
      expect(fullScrubRect.center.dy, closeTo(66.0, 2.0));
      expect(fullScrubRect.left, closeTo(14.0, 1.0));
      expect(fullScrubRect.right, closeTo(390.0 - 14.0, 1.0));

      // 無操作でも消えず、ミニバータップで即戻れること
      await tester.pump(const Duration(seconds: 4));
      await _pumpFrames(tester, count: 6);
      expect(find.byType(LyricsView), findsOneWidget);
      await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
      await _pumpFrames(tester, count: 10);
      expect(find.byType(LyricsView), findsNothing);

      // ワイド画面でも 3アイコン列がシークバーより上にあること
      tester.view.physicalSize = const Size(1024, 768);
      await _pumpFrames(tester, count: 4);
      final toggleRectWide = tester.getRect(
        find.byKey(const Key('player_lyrics_toggle_btn')),
      );
      final scrubRectWide = tester.getRect(
        find.byKey(const Key('player_capsule_scrub_bar')),
      );
      expect(toggleRectWide.bottom, lessThan(scrubRectWide.top));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('履歴画面はサブ画面として開き、タブバーとミニプレイヤーが遷移先に合う（#76）', (tester) async {
    await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
    await _pumpFrames(tester);
    // 曲を再生してミニプレイヤーを出す（全画面は閉じる）
    await tester.tap(find.text('Midnight Velocity').first);
    await _pumpFrames(tester, count: 12);
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester, count: 12);
    expect(find.byKey(const ValueKey('overlay_mini_player')), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav_tab_library')));
    await _pumpFrames(tester, count: 8);
    await tester.tap(find.byKey(const Key('library_history_btn')));
    await _pumpFrames(tester, count: 14);
    expect(find.byKey(const Key('library_history_list')), findsOneWidget);

    // タブ画面のタブバーは残らず、プレイリスト・アーティスト画面と同じ
    // 折りたたんだタブバーが出る。ミニプレイヤーはその右隣にそろう
    expect(find.byKey(const Key('nav_tab_library')), findsNothing);
    expect(find.byKey(const ValueKey('overlay_subroute_nav')), findsOneWidget);
    final expandRect = tester.getRect(
      find.byKey(const Key('nav_bar_expand_btn')),
    );
    final miniRect = tester.getRect(
      find.byKey(const ValueKey('overlay_mini_player')),
    );
    expect(miniRect.bottom, closeTo(expandRect.bottom, 1.0));

    // 戻るとライブラリのタブ画面に戻る
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester, count: 14);
    expect(find.byKey(const Key('library_history_list')), findsNothing);
    expect(find.byKey(const ValueKey('overlay_subroute_nav')), findsNothing);
    expect(find.byKey(const Key('nav_tab_library')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('アーティスト・アルバムへの移動', () {
    Future<_RefsYtmClient> openPlayer(WidgetTester tester) async {
      final client = _RefsYtmClient();
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), ytmClient: client),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 12);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      return client;
    }

    testWidgets('全画面プレイヤーのアーティスト名を押すと全画面を閉じてアーティスト画面へ', (tester) async {
      final client = await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'Guest');
      await _pumpFrames(tester, count: 14);
      expect(client.artistCalls, ['UCguest']);
      expect(find.byKey(const Key('artist_name')), findsOneWidget);
      expect(find.byType(FullScreenPlayerScreen), findsNothing);
      expect(find.text('人気曲'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('アーティスト画面では下のタブバーが折りたたんだ形で出て、広げてタブへ移れる', (tester) async {
      await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'Guest');
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('artist_name')), findsOneWidget);

      // 最初から折りたたんだ形（丸いボタン）で、ミニプレイヤーはその右隣
      final subNav = find.byKey(const ValueKey('overlay_subroute_nav'));
      expect(subNav, findsOneWidget);
      expect(find.byKey(const Key('nav_bar_expand_btn')), findsOneWidget);
      expect(find.byKey(const Key('nav_tab_library')), findsNothing);
      final expandRect = tester.getRect(
        find.byKey(const Key('nav_bar_expand_btn')),
      );
      final miniRect = tester.getRect(
        find.byKey(const ValueKey('overlay_mini_player')),
      );
      expect(miniRect.bottom, closeTo(expandRect.bottom, 1.0));

      // 下へスクロールしても折りたたんだまま。丸いボタンで広げる
      await tester.tap(find.byKey(const Key('nav_bar_expand_btn')));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('nav_tab_library')), findsOneWidget);
      // 広げるとミニプレイヤーはバーの上へ
      expect(
        tester
            .getRect(find.byKey(const ValueKey('overlay_mini_player')))
            .bottom,
        lessThan(tester.getRect(subNav).top + 1.0),
      );

      // 下へスクロールすると、タブ画面と同じく折りたたまれる
      // （テスト用の画面は短くて実際にはスクロールできないため、画面の中から
      // 指で下へスクロールしたときの通知を送る）
      final pageContext = tester.element(find.byKey(const Key('artist_name')));
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 2000,
        pixels: 120,
        viewportDimension: 800,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      );
      ScrollUpdateNotification(
        metrics: metrics,
        context: pageContext,
        scrollDelta: 40,
        dragDetails: DragUpdateDetails(
          globalPosition: Offset.zero,
          delta: const Offset(0, -40),
        ),
      ).dispatch(pageContext);
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('nav_tab_library')), findsNothing);
      expect(find.byKey(const Key('nav_bar_expand_btn')), findsOneWidget);

      // 広げてライブラリを選ぶと、アーティスト画面を閉じてライブラリへ
      await tester.tap(find.byKey(const Key('nav_bar_expand_btn')));
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('nav_tab_library')));
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('artist_name')), findsNothing);
      expect(find.byKey(const Key('library_filter_downloads')), findsOneWidget);
      expect(find.byKey(const ValueKey('overlay_subroute_nav')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('同じ種類の画面（別のアーティスト）へ移っても、戻っても折りたたんだ形から始まる', (tester) async {
      final client = await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'Guest');
      await _pumpFrames(tester, count: 14);
      await tester.tap(find.byKey(const Key('nav_bar_expand_btn')));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('nav_tab_home')), findsOneWidget);

      // 別のアーティスト画面へ（同じ /artist）
      final pageContext = tester.element(find.byKey(const Key('artist_name')));
      unawaited(
        GoRouter.of(pageContext).push(
          '/artist',
          extra: const YtmArtistRouteArgs(
            browseId: 'UCtestwave',
            name: 'Testwave',
          ),
        ),
      );
      await _pumpFrames(tester, count: 14);
      expect(client.artistCalls, ['UCguest', 'UCtestwave']);
      expect(find.byKey(const Key('nav_bar_expand_btn')), findsOneWidget);
      expect(find.byKey(const Key('nav_tab_home')), findsNothing);

      // 広げてから戻っても、折りたたんだ形から始まる
      await tester.tap(find.byKey(const Key('nav_bar_expand_btn')));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('nav_tab_home')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('nav_bar_expand_btn')), findsOneWidget);
      expect(find.byKey(const Key('nav_tab_home')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('episode and show pages keep the folded tab bar (#159)', (
      tester,
    ) async {
      await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'Guest');
      await _pumpFrames(tester, count: 14);
      final router = GoRouter.of(
        tester.element(find.byKey(const Key('artist_name'))),
      );
      for (final (path, extra) in <(String, Object)>[
        (
          '/episode',
          const YtmTrack(
            videoId: 'aaaaaaaaaaa',
            title: 'Episode',
            artist: 'Host',
            episodeBrowseId: 'MPEDaaaaaaaaaaa',
          ),
        ),
        (
          '/podcast',
          const YtmPodcastShowRouteArgs(title: 'Show', browseId: 'VLPL1'),
        ),
      ]) {
        unawaited(router.push(path, extra: extra));
        await _pumpFrames(tester, count: 14);
        expect(find.byKey(const Key('nav_bar_expand_btn')), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('別のサブ画面へ移ると、また折りたたんだ形から始まる', (tester) async {
      final client = await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'SynthEP');
      await _pumpFrames(tester, count: 14);
      await tester.tap(find.byKey(const Key('nav_bar_expand_btn')));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('nav_tab_home')), findsOneWidget);

      await tester.tap(find.byKey(const Key('collection_header_artist_0')));
      await _pumpFrames(tester, count: 14);
      expect(client.artistCalls, ['UCtestwave']);
      expect(find.byKey(const Key('nav_bar_expand_btn')), findsOneWidget);
      expect(find.byKey(const Key('nav_tab_home')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('アルバム名でアルバム画面へ、見出しの曲数とアーティストのリンク', (tester) async {
      final client = await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'SynthEP');
      await _pumpFrames(tester, count: 14);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('collection_item_count')))
            .data,
        '2 曲 • 7 分',
      );
      await tester.tap(find.byKey(const Key('collection_header_artist_0')));
      await _pumpFrames(tester, count: 14);
      expect(client.artistCalls, ['UCtestwave']);
      expect(find.byKey(const Key('artist_name')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('押している間に再生位置の更新で作り直されてもタップが通る', (tester) async {
      final backend = MockAudioBackend();
      final client = _RefsYtmClient();
      await tester.pumpWidget(_buildTestApp(backend, ytmClient: client));
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 12);
      final range = find.textRange.ofSubstring('Guest').evaluate().first;
      final boxes = range.renderObject.getBoxesForSelection(
        TextSelection(
          baseOffset: range.textRange.start,
          extentOffset: range.textRange.end,
        ),
      );
      final center = range.renderObject.localToGlobal(
        boxes.first.toRect().center,
      );
      final gesture = await tester.startGesture(center);
      // 押している最中に再生位置が進み、全画面プレイヤーが作り直される
      for (var i = 1; i <= 4; i++) {
        backend.simulatePosition(i * 300);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await gesture.up();
      await _pumpFrames(tester, count: 14);
      expect(client.artistCalls, ['UCguest']);
    });

    testWidgets('アーティストのカードはアーティスト画面へ', (tester) async {
      final client = _RefsYtmClient();
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), ytmClient: client),
      );
      await _pumpFrames(tester);
      await tester.ensureVisible(find.text('Card Artist'));
      await _pumpFrames(tester);
      await tester.tap(find.text('Card Artist'));
      await _pumpFrames(tester, count: 14);
      expect(client.artistCalls, ['UCcard']);
      expect(find.byKey(const Key('artist_name')), findsOneWidget);
    });

    testWidgets('補完しても移動先が無い曲は案内を出す', (tester) async {
      final client = await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'SynthEP');
      await _pumpFrames(tester, count: 14);
      // 2 曲目（Dawn Horizon）は watch-next にも ID が無い
      await tester.tap(find.byTooltip('メニュー').at(1));
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('track_menu_go_artist')));
      await _pumpFrames(tester, count: 10);
      expect(find.text('移動先が見つかりませんでした'), findsOneWidget);
      expect(client.artistCalls, isEmpty);
    });

    testWidgets('⋮メニューの「アーティストに移動」は複数いれば選ぶ', (tester) async {
      final client = await openPlayer(tester);
      await _tapArtistAlbumLink(tester, 'SynthEP');
      await _pumpFrames(tester, count: 14);
      await tester.tap(find.byTooltip('メニュー').first);
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('track_menu_go_artist')));
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('artist_choice_1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('artist_choice_1')));
      await _pumpFrames(tester, count: 14);
      expect(client.artistCalls, ['UCguest']);
      expect(tester.takeException(), isNull);
    });
  });

  group('プレイリスト', () {
    _MemoryAuthCredentialStore signedIn() => _MemoryAuthCredentialStore(
      YtmAuthCredentials(
        rawCookie: 'SAPISID=wt',
        sapisid: 'wt',
        savedAt: DateTime.utc(2026, 12, 15),
      ),
    );

    testWidgets('全画面プレイヤーから追加: 入っている曲は確認してから追加する', (tester) async {
      final api = _FakePlaylistApi();
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: api,
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      await tester.tap(find.byKey(const Key('player_add_to_playlist_btn')));
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('playlist_sheet_option_0')));
      await _pumpFrames(tester, count: 8);
      // テスト用クライアントの一覧には再生中の曲がすでに入っている
      expect(find.text('すでに追加されています'), findsOneWidget);
      await tester.tap(find.byKey(const Key('playlist_duplicate_confirm')));
      await _pumpFrames(tester, count: 8);
      expect(api.calls, ['add:PLmine:wt_song_1:dup']);
      expect(find.text('「Mine」に追加しました'), findsWidgets);
    });

    testWidgets('ライブラリから新しいプレイリストを作って開く', (tester) async {
      final api = _FakePlaylistApi();
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: api,
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('nav_tab_library')));
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('library_new_playlist_btn')));
      await _pumpFrames(tester, count: 6);
      await tester.enterText(
        find.byKey(const Key('playlist_title_field')),
        'Road Trip',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('playlist_draft_confirm')));
      await _pumpFrames(tester, count: 12);
      expect(api.calls, ['create:Road Trip:PRIVATE:']);
      expect(find.byType(YtmCollectionScreen), findsOneWidget);
    });

    testWidgets('自分のプレイリスト: 曲を削除すると曲数を数え直し、失敗したら取り直す', (tester) async {
      final api = _FakePlaylistApi();
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: api,
          ytmClient: _OwnPlaylistYtmClient(),
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Neon Album').first);
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('collection_edit_toggle')), findsOneWidget);
      await tester.tap(find.byTooltip('メニュー').first);
      await _pumpFrames(tester, count: 6);
      await tester.ensureVisible(
        find.byKey(const Key('track_menu_remove_from_playlist')),
      );
      await _pumpFrames(tester, count: 2);
      await tester.tap(
        find.byKey(const Key('track_menu_remove_from_playlist')),
      );
      await _pumpFrames(tester, count: 8);
      expect(api.calls, ['remove:MPRE_neon:S1']);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('collection_item_count')))
            .data,
        startsWith('1 曲'),
      );

      // 失敗したら公式の内容を取り直して戻す
      api.failRemove = true;
      await tester.tap(find.byTooltip('メニュー').first);
      await _pumpFrames(tester, count: 6);
      await tester.ensureVisible(
        find.byKey(const Key('track_menu_remove_from_playlist')),
      );
      await _pumpFrames(tester, count: 2);
      await tester.tap(
        find.byKey(const Key('track_menu_remove_from_playlist')),
      );
      await _pumpFrames(tester, count: 10);
      expect(find.text('曲を削除できませんでした'), findsWidgets);
      expect(find.text('Midnight Velocity'), findsWidgets);
      expect(find.text('Dawn Horizon'), findsWidgets);
    });

    testWidgets('自分のプレイリスト: 名前の変更と、確認してからの削除', (tester) async {
      final api = _FakePlaylistApi();
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: api,
          ytmClient: _OwnPlaylistYtmClient(),
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Neon Album').first);
      await _pumpFrames(tester, count: 12);
      await tester.tap(find.byKey(const Key('collection_playlist_menu')));
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.byKey(const Key('collection_menu_edit')));
      await _pumpFrames(tester, count: 6);
      await tester.enterText(
        find.byKey(const Key('playlist_title_field')),
        'Renamed',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('playlist_draft_confirm')));
      await _pumpFrames(tester, count: 8);
      expect(api.calls, ['edit:MPRE_neon:Renamed']);

      await tester.tap(find.byKey(const Key('collection_playlist_menu')));
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.byKey(const Key('collection_menu_deletePlaylist')));
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.byKey(const Key('playlist_delete_confirm')));
      await _pumpFrames(tester, count: 12);
      expect(api.calls.last, 'delete:MPRE_neon');
      expect(find.byType(YtmCollectionScreen), findsNothing);
    });

    testWidgets('自分のプレイリスト: 並べ替えは移した行と後ろの行を送る', (tester) async {
      final api = _FakePlaylistApi();
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: api,
          ytmClient: _OwnPlaylistYtmClient(),
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Neon Album').first);
      await _pumpFrames(tester, count: 12);
      await tester.tap(find.byKey(const Key('collection_edit_toggle')));
      await _pumpFrames(tester, count: 6);
      // 1 行目（S1）を 2 行目の下へ → 最後尾なので後ろの行は無し
      final handle = find.byKey(const Key('reorder_handle_0'));
      await tester.ensureVisible(handle);
      await _pumpFrames(tester, count: 4);
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await _pumpFrames(tester, count: 10);
      expect(api.calls, ['move:S1:null']);

      // 戻す: 2 行目（S1）を 1 行目の上へ → 後ろの行は S2
      final handle1 = find.byKey(const Key('reorder_handle_1'));
      final gesture2 = await tester.startGesture(tester.getCenter(handle1));
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 10; i++) {
        await gesture2.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture2.up();
      await _pumpFrames(tester, count: 10);
      expect(api.calls.last, 'move:S1:S2');

      // 編集中は行を長押ししてもメニューを開かない（並べ替えと競合させない）
      await tester.longPress(find.byType(YtmTrackTile).first);
      await _pumpFrames(tester, count: 6);
      expect(find.byType(YtmMenuSheetFrame), findsNothing);
    });

    Future<({_FakePlaylistApi api, _OwnPlaylistYtmClient client})> openOwn(
      WidgetTester tester, {
      bool empty = false,
    }) async {
      final api = _FakePlaylistApi();
      final client = _OwnPlaylistYtmClient(empty: empty);
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: api,
          ytmClient: client,
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Neon Album').first);
      await _pumpFrames(tester, count: 12);
      return (api: api, client: client);
    }

    testWidgets('おすすめを＋で追加すると一覧へ移り、別のおすすめに入れ替えられる', (tester) async {
      final env = await openOwn(tester);
      expect(env.api.suggestionCalls, 1);
      final add = find.byKey(const Key('suggestion_add_0'));
      await tester.ensureVisible(add);
      await _pumpFrames(tester, count: 4);
      await tester.tap(add);
      await _pumpFrames(tester, count: 8);
      expect(env.api.calls, ['add:MPRE_neon:sug_1']);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('collection_item_count')))
            .data,
        startsWith('3 曲'),
      );
      expect(find.text('おすすめはありません'), findsOneWidget);
      final refresh = find.byKey(const Key('playlist_suggestions_refresh'));
      await tester.ensureVisible(refresh);
      await tester.tap(refresh);
      await _pumpFrames(tester, count: 6);
      expect(find.text('Suggested Again'), findsOneWidget);
      expect(env.client.collectionLoads, 1);
    });

    testWidgets('おすすめで追加した行も、その場でプレイリストから削除できる', (tester) async {
      final env = await openOwn(tester);
      final add = find.byKey(const Key('suggestion_add_0'));
      await tester.ensureVisible(add);
      await _pumpFrames(tester, count: 4);
      await tester.tap(add);
      await _pumpFrames(tester, count: 8);
      final menus = find.byTooltip('メニュー');
      await tester.ensureVisible(menus.at(2));
      await _pumpFrames(tester, count: 4);
      await tester.tap(menus.at(2));
      await _pumpFrames(tester, count: 6);
      await tester.ensureVisible(
        find.byKey(const Key('track_menu_remove_from_playlist')),
      );
      await _pumpFrames(tester, count: 2);
      await tester.tap(
        find.byKey(const Key('track_menu_remove_from_playlist')),
      );
      await _pumpFrames(tester, count: 8);
      expect(env.api.calls.last, 'remove:MPRE_neon:NEW1');
    });

    testWidgets('送信中は「曲を追加」を押せない', (tester) async {
      final env = await openOwn(tester);
      final gate = Completer<void>();
      env.api.addGate = gate;
      final add = find.byKey(const Key('suggestion_add_0'));
      await tester.ensureVisible(add);
      await _pumpFrames(tester, count: 4);
      await tester.tap(add);
      await _pumpFrames(tester, count: 4);
      TextButton addSongButton() => tester.widget<TextButton>(
        find.ancestor(
          of: find.text('曲を追加'),
          matching: find.byWidgetPredicate((w) => w is TextButton),
        ),
      );
      expect(addSongButton().onPressed, isNull);
      gate.complete();
      await _pumpFrames(tester, count: 8);
      expect(addSongButton().onPressed, isNotNull);
    });

    testWidgets('空の自分のプレイリストでは、おすすめを出す', (tester) async {
      await openOwn(tester, empty: true);
      expect(find.text('楽曲が見つかりませんでした'), findsNothing);
      expect(find.text('Suggested One'), findsOneWidget);
    });

    testWidgets('曲を追加: 検索結果から続けて 2 曲追加できる', (tester) async {
      final env = await openOwn(tester);
      await tester.tap(find.byKey(const Key('collection_add_song')));
      await _pumpFrames(tester, count: 6);
      await tester.enterText(
        find.byKey(const Key('add_song_search_field')),
        'song',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester, count: 6);
      for (final i in [0, 1]) {
        await tester.tap(find.byKey(Key('add_song_result_$i')));
        await _pumpFrames(tester, count: 6);
        await tester.tap(find.byKey(const Key('playlist_duplicate_confirm')));
        await _pumpFrames(tester, count: 6);
      }
      expect(env.api.calls, [
        'add:MPRE_neon:wt_song_1:dup',
        'add:MPRE_neon:wt_song_2:dup',
      ]);
    });

    testWidgets('おすすめの追加に失敗したらおすすめへ戻す', (tester) async {
      final env = await openOwn(tester);
      env.api.failAdd = true;
      final add = find.byKey(const Key('suggestion_add_0'));
      await tester.ensureVisible(add);
      await _pumpFrames(tester, count: 4);
      await tester.tap(add);
      await _pumpFrames(tester, count: 8);
      expect(find.text('Suggested One'), findsOneWidget);
      expect(find.text('プレイリストに追加できませんでした'), findsWidgets);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('collection_item_count')))
            .data,
        '2 曲 • 7 分',
      );
    });

    testWidgets('曲を追加: 検索して＋、入っている曲は確認し、追加したら閉じた時に取り直す', (tester) async {
      final env = await openOwn(tester);
      await tester.tap(find.byKey(const Key('collection_add_song')));
      await _pumpFrames(tester, count: 6);
      await tester.enterText(
        find.byKey(const Key('add_song_search_field')),
        'midnight',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.byKey(const Key('add_song_result_0')));
      await _pumpFrames(tester, count: 6);
      expect(find.text('すでに追加されています'), findsOneWidget);
      await tester.tap(find.byKey(const Key('playlist_duplicate_confirm')));
      await _pumpFrames(tester, count: 6);
      expect(env.api.calls, ['add:MPRE_neon:wt_song_1:dup']);
      await tester.tapAt(const Offset(10, 10));
      await _pumpFrames(tester, count: 10);
      expect(env.client.collectionLoads, 2);
    });

    testWidgets('曲を追加: 何も追加しなければ取り直さない', (tester) async {
      final env = await openOwn(tester);
      await tester.tap(find.byKey(const Key('collection_add_song')));
      await _pumpFrames(tester, count: 6);
      await tester.tapAt(const Offset(10, 10));
      await _pumpFrames(tester, count: 10);
      expect(env.client.collectionLoads, 1);
    });

    testWidgets('ミニプレイヤーを出した状態でも、⋮メニューの下の項目を押せる', (tester) async {
      final previous = WidgetController.hitTestWarningShouldBeFatal;
      WidgetController.hitTestWarningShouldBeFatal = true;
      addTearDown(
        () => WidgetController.hitTestWarningShouldBeFatal = previous,
      );
      final env = await openOwn(tester);
      expect(env.api.calls, isEmpty);
      // 再生してミニプレイヤーを出す（一覧の曲を再生 → 全画面を閉じる）
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      await tester.tap(find.byTooltip('閉じる').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('mini_player_active')), findsOneWidget);
      await tester.tap(find.byTooltip('メニュー').last);
      await _pumpFrames(tester, count: 6);
      await tester.ensureVisible(find.byKey(const Key('track_menu_go_album')));
      await _pumpFrames(tester, count: 2);
      await tester.tap(find.byKey(const Key('track_menu_go_album')));
      await _pumpFrames(tester, count: 6);
    });

    testWidgets('未ログインではプレイリストの項目を出さない', (tester) async {
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), playlistApi: _FakePlaylistApi()),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('player_add_to_playlist_btn')), findsNothing);
    });
  });

  group('自動再生', () {
    testWidgets('キュー画面に関連曲が薄く並び、押すと再生、スイッチで消える', (tester) async {
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), ytmClient: _AutoplayYtmClient()),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 8);
      final autoItem = find.byKey(
        const ValueKey<String>('queue_autoplay_item_0'),
      );
      await tester.scrollUntilVisible(
        autoItem,
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('queue_sheet_container')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        find.descendant(of: autoItem, matching: find.text('Auto Song')),
        findsOneWidget,
      );
      final autoplaySwitch = find.byKey(const Key('queue_autoplay_switch'));
      await tester.ensureVisible(autoplaySwitch);
      await _pumpFrames(tester, count: 4);
      await tester.tap(autoplaySwitch);
      await _pumpFrames(tester, count: 6);
      expect(autoItem, findsNothing);
      await tester.tap(autoplaySwitch);
      await _pumpFrames(tester, count: 6);
      await tester.ensureVisible(find.text('Auto Song'));
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.text('Auto Song'));
      await _pumpFrames(tester, count: 10);
      expect(_currentVideoId(tester), 'wt_auto_1');
      expect(tester.takeException(), isNull);
    });
  });

  group('何も再生していない時のミニプレイヤー', () {
    testWidgets('端末内の最後の曲を出し、再生ボタンで再生が始まる', (tester) async {
      SharedPreferences.setMockInitialValues({
        'ytm_recent_tracks_v1': jsonEncode([
          _WidgetTestYtmClient._song2.toJson(),
        ]),
      });
      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      final resume = find.byKey(const Key('mini_player_resume'));
      expect(resume, findsOneWidget);
      expect(find.byKey(const Key('mini_player_other_device')), findsNothing);
      expect(
        find.descendant(of: resume, matching: find.text('Dawn Horizon')),
        findsOneWidget,
      );

      // 候補だけの時もミニプレイヤー分の下部余白を確保する
      final homeList = tester.widget<ListView>(
        find
            .descendant(
              of: find.byType(RefreshIndicator).first,
              matching: find.byType(ListView),
            )
            .first,
      );
      expect(
        (homeList.padding as EdgeInsets).bottom,
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: true,
          miniPlayerCount: 1,
        ),
      );

      await tester.tap(
        find.descendant(of: resume, matching: find.byTooltip('再生')),
      );
      await tester.pump(const Duration(milliseconds: 16));
      // 候補から実際の曲に替わる時に出現アニメをやり直さない
      final miniOpacity = tester.widget<Opacity>(
        find
            .descendant(
              of: find.byKey(const ValueKey('overlay_mini_player')),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(miniOpacity.opacity, 1.0);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('mini_player_active')), findsOneWidget);
      expect(find.byType(FullScreenPlayerScreen), findsNothing);
      expect(_currentVideoId(tester), 'wt_song_2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('他の端末の曲には印を付け、本体タップで再生して全画面を開く', (tester) async {
      final backend = MockAudioBackend();
      await tester.pumpWidget(
        _buildTestApp(
          backend,
          authStore: _MemoryAuthCredentialStore(
            YtmAuthCredentials(
              rawCookie: 'SAPISID=wt',
              sapisid: 'wt',
              savedAt: DateTime.utc(2026, 12, 15),
            ),
          ),
          ytmClient: _HistoryYtmClient([_WidgetTestYtmClient._song1]),
        ),
      );
      await _pumpFrames(tester);

      expect(find.byKey(const Key('mini_player_resume')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_other_device')), findsOneWidget);

      await tester.tap(find.byKey(const Key('mini_player_resume')));
      await _pumpFrames(tester, count: 14);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      expect(_currentVideoId(tester), 'wt_song_1');
      expect(tester.takeException(), isNull);
    });

    testWidgets('履歴が無ければミニプレイヤーを出さない', (tester) async {
      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);
      expect(find.byKey(const Key('mini_player_resume')), findsNothing);
      expect(find.byKey(const Key('mini_player_active')), findsNothing);
    });
    testWidgets('候補表示時は高評価が無効で、コンパクトでも高評価→再生の2つが出る', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      SharedPreferences.setMockInitialValues({
        'ytm_recent_tracks_v1': jsonEncode([
          _WidgetTestYtmClient._song2.toJson(),
        ]),
      });
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester);
      expect(find.byKey(const Key('mini_player_resume')), findsOneWidget);

      void expectLikeDisabledThenPlay() {
        final like = tester.widget<IconButton>(
          find.byKey(const Key('mini_player_like_btn')),
        );
        final play = tester.widget<IconButton>(
          find.byKey(const Key('mini_player_play_btn')),
        );
        // 候補表示時は高評価状態を判定できないため無効、再生は有効。
        expect(like.onPressed, isNull);
        expect(play.onPressed, isNotNull);
        final likeRect = tester.getRect(
          find.byKey(const Key('mini_player_like_btn')),
        );
        final playRect = tester.getRect(
          find.byKey(const Key('mini_player_play_btn')),
        );
        expect(likeRect.right, lessThanOrEqualTo(playRect.left + 1));
        expect(
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.byIcon(Icons.skip_next_rounded),
          ),
          findsNothing,
        );
      }

      expectLikeDisabledThenPlay();

      // アルバム画面（サブ画面）ではコンパクト表示になるが、
      // 高評価→再生の2ボタンはそのまま出る。
      await tester.scrollUntilVisible(
        find.text('Neon Album'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.text('Neon Album'));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(YtmCollectionScreen), findsOneWidget);
      expect(find.byKey(const Key('mini_player_resume')), findsOneWidget);
      expect(
        tester.widget<MiniPlayer>(find.byType(MiniPlayer)).compact,
        isTrue,
      );
      expectLikeDisabledThenPlay();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'Wide queue sheet keeps following a slow drag across the mini bar threshold',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 12);
      final sheetFinder = find.byKey(const Key('queue_glass_sheet'));
      expect(sheetFinder, findsOneWidget);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);

      // シートのヘッダーをゆっくり下へ。ミニバーが消える閾値を跨いでも
      // ジェスチャーが途切れず、シートが指に追従し続ける。
      final start = tester.getRect(sheetFinder).topCenter + const Offset(0, 20);
      final gesture = await tester.startGesture(start);
      var lastTop = tester.getRect(sheetFinder).top;
      var crossed = false;
      for (var i = 0; i < 40; i++) {
        await gesture.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 16));
        final top = tester.getRect(sheetFinder).top;
        if (i > 2) {
          expect(top, greaterThan(lastTop), reason: 'move $i');
        }
        lastTop = top;
        if (find.byKey(const Key('queue_full_mini_bar')).evaluate().isEmpty) {
          crossed = true;
        }
      }
      expect(crossed, isTrue);
      await gesture.up();
      await _pumpFrames(tester, count: 12);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Artwork carousel does not switch tracks until finger release and cancels on slide back',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);

      final pager = find.byKey(const Key('player_artwork_pageview'));
      final center = tester.getCenter(pager);

      // 指を離さず 50% 超左へドラッグしてもまだ曲は切り替わらない
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(-250, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(
          of: find.byType(FullScreenPlayerScreen),
          matching: find.text('Midnight Velocity'),
        ),
        findsWidgets,
      );

      // 指を戻してから離すと元の曲のままキャンセルされる
      await gesture.moveBy(const Offset(250, 0));
      await gesture.up();
      await _pumpFrames(tester, count: 10);
      expect(
        find.descendant(
          of: find.byType(FullScreenPlayerScreen),
          matching: find.text('Midnight Velocity'),
        ),
        findsWidgets,
      );

      // フリックして指を離すと初めて次の曲に切り替わる
      await tester.fling(pager, const Offset(-260, 0), 900);
      await _pumpFrames(tester, count: 10);
      expect(find.text('Dawn Horizon'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Queue drawer transitions PEEK -> HALF -> FULL cleanly and iOS Liquid Glass renders without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      AppGlass.debugOverrideLiquidGlass = true;
      addTearDown(() {
        AppGlass.debugOverrideLiquidGlass = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);

      // PEEK バーが表示されていること
      expect(find.byKey(const Key('player_queue_peek_bar')), findsOneWidget);

      // PEEK (「次に再生」) から指を離さず連続上スワイプで引っ掛かりなく HALF へ展開できること
      final peekCenter = tester.getCenter(
        find.byKey(const Key('player_queue_peek_bar')),
      );
      final peekDrag = await tester.startGesture(peekCenter);
      for (var step = 0; step < 10; step++) {
        await peekDrag.moveBy(const Offset(0, -35));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await peekDrag.up();
      await _pumpFrames(tester, count: 16);

      expect(find.byKey(const Key('queue_morph_artwork')), findsOneWidget);
      expect(find.byKey(const Key('queue_half_artwork_hero')), findsOneWidget);
      expect(find.byKey(const Key('player_controls_dock')), findsOneWidget);
      expect(find.byKey(const Key('player_capsule_scrub_bar')), findsOneWidget);
      expect(find.byKey(const Key('queue_glass_sheet')), findsOneWidget);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsNothing);

      final halfArtRect = tester.getRect(
        find.byKey(const Key('queue_morph_artwork')),
      );
      final scrubRect = tester.getRect(
        find.byKey(const Key('player_capsule_scrub_bar')),
      );
      final dockRect = tester.getRect(
        find.byKey(const Key('player_controls_dock')),
      );
      final sheetContainerRect = tester.getRect(
        find.byKey(const Key('queue_sheet_container')),
      );
      expect(halfArtRect.width, closeTo(390.0, 0.5));
      // メインのシークバー中心 (top + 14) が全面アートワーク下端と重なる位置にあること
      expect(scrubRect.top + 14.0, closeTo(halfArtRect.bottom, 3.0));
      expect(dockRect.bottom, lessThanOrEqualTo(sheetContainerRect.top + 4.0));

      // HALF -> FULL: 縮小拡大ボタンは無く、ヘッダーの上ドラッグで全展開。
      // 同一モーフアートワークが 40x40 へ縮小＋上部ミニバー表示＆操作ドック非表示
      expect(find.byKey(const Key('drawer_stage_toggle_btn')), findsNothing);
      await tester.fling(
        find.byKey(const Key('drawer_tab_queue_btn')),
        const Offset(0, -320),
        900,
      );
      await _pumpFrames(tester, count: 16);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
      expect(find.byKey(const Key('queue_half_artwork_hero')), findsNothing);
      final dockOpacityWidget = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byKey(const Key('player_controls_dock')),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(dockOpacityWidget.opacity, closeTo(0.0, 0.01));
      final fullArtRect = tester.getRect(
        find.byKey(const Key('queue_morph_artwork')),
      );
      expect(fullArtRect.width, closeTo(40.0, 0.5));
      expect(fullArtRect.height, closeTo(40.0, 0.5));

      // FULL ミニバータップで PEEK へ直接閉じる＆直後に他ボタンがタップできる（スクリム残留なし）
      await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
      await _pumpFrames(tester, count: 16);
      expect(find.byKey(const Key('queue_glass_sheet')), findsNothing);
      expect(find.byKey(const Key('queue_morph_artwork')), findsNothing);
      expect(find.byKey(const Key('player_queue_peek_bar')), findsOneWidget);
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('LibraryScreen aligns AppBar title to the left on iOS', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final backend = MockAudioBackend();
    await tester.pumpWidget(_buildTestApp(backend));
    await _pumpFrames(tester);

    await tester.tap(find.byKey(const Key('nav_tab_library')));
    await _pumpFrames(tester, count: 8);

    final titleRect = tester.getRect(find.text('ライブラリ').first);
    expect(titleRect.left, lessThan(60.0));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Main player controls stay balanced and not pinned to bottom on tall Pixel screens',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 36, bottom: 24);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });

      final backend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(backend));
      await _pumpFrames(tester);

      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);

      final toggleRect = tester.getRect(
        find.byKey(const Key('player_lyrics_toggle_btn')),
      );
      final scrubRect = tester.getRect(
        find.byKey(const Key('player_capsule_scrub_bar')),
      );
      final dockRect = tester.getRect(
        find.byKey(const Key('player_controls_dock')),
      );
      final sheetContainerFinder = find.byKey(
        const Key('queue_sheet_container'),
      );
      final sheetContainerRect = tester.getRect(sheetContainerFinder);

      expect(scrubRect.top, greaterThanOrEqualTo(toggleRect.bottom));
      expect(scrubRect.top - toggleRect.bottom, lessThanOrEqualTo(52.0));
      expect(
        sheetContainerRect.top - dockRect.bottom,
        greaterThanOrEqualTo(80.0),
      );
      // peek ではガラス層自体を作らない
      expect(find.byKey(const Key('queue_glass_sheet')), findsNothing);
      expect(find.byKey(const Key('player_web_volume_bar')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Web-only volume bar renders on wide/mobile, updates backend with mute & persistence, and stays hidden on native',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        FullScreenPlayerScreen.debugOverrideWebVolumeBar = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // 非 Web（デフォルト）ではワイド画面でも音量バーを表示しない
      final nativeBackend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(nativeBackend));
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('player_web_volume_bar')), findsNothing);

      // Web モードで再構築: ワイド画面に音量バーが表示され、操作・ミュート・永続化が動く
      FullScreenPlayerScreen.debugOverrideWebVolumeBar = true;
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 2);

      final webBackend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(webBackend));
      await _pumpFrames(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);

      final wideSlider = find.byKey(const Key('player_volume_slider'));
      expect(find.byKey(const Key('player_web_volume_bar')), findsOneWidget);
      expect(wideSlider, findsOneWidget);

      // スライダー中央タップで約 50% に更新されること
      final sliderRect = tester.getRect(wideSlider);
      await tester.tapAt(Offset(sliderRect.center.dx, sliderRect.center.dy));
      await _pumpFrames(tester, count: 4);
      expect(webBackend.volume, closeTo(0.5, 0.05));

      // ミュート切替で 0% -> 再タップで直前の約 50% に復帰すること
      await tester.tap(find.byKey(const Key('player_volume_mute_btn')));
      await _pumpFrames(tester, count: 4);
      expect(webBackend.volume, closeTo(0.0, 0.001));

      await tester.tap(find.byKey(const Key('player_volume_mute_btn')));
      await _pumpFrames(tester, count: 4);
      expect(webBackend.volume, closeTo(0.5, 0.05));

      // 音量アップボタンで +10% され、SharedPreferences へ永続化されること
      await tester.tap(find.byKey(const Key('player_volume_up_btn')));
      await _pumpFrames(tester, count: 4);
      expect(webBackend.volume, closeTo(0.6, 0.05));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('ytm_player_volume_v1'), closeTo(0.6, 0.05));

      // 高さが低めのワイド画面 (900x600) でも音量バー込みでオーバーフローしないこと
      tester.view.physicalSize = const Size(900, 600);
      await _pumpFrames(tester, count: 4);
      expect(find.byKey(const Key('player_web_volume_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // モバイル Web (393x852) でプレイヤー画面・歌詞画面・HALF キュー遷移に崩れがないこと
      tester.view.physicalSize = const Size(393, 852);
      await _pumpFrames(tester, count: 6);
      expect(find.byKey(const Key('player_web_volume_bar')), findsOneWidget);
      final dockRect = tester.getRect(
        find.byKey(const Key('player_controls_dock')),
      );
      final sheetRect = tester.getRect(
        find.byKey(const Key('queue_sheet_container')),
      );
      expect(dockRect.bottom, lessThanOrEqualTo(sheetRect.top));

      // 歌詞ページには浮遊操作が無いため音量バーは出ない。
      // シートを閉じてメインプレイヤー側でドラッグ操作できること
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byKey(const Key('lyrics_web_volume_bar')), findsNothing);
      await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
      await _pumpFrames(tester, count: 12);
      final lyricsSlider = find.byKey(const Key('player_volume_slider'));
      expect(lyricsSlider, findsOneWidget);
      final lyricsSliderRect = tester.getRect(lyricsSlider);
      final drag = await tester.startGesture(lyricsSliderRect.center);
      await drag.moveTo(
        Offset(
          lyricsSliderRect.left + lyricsSliderRect.width * 0.25,
          lyricsSliderRect.center.dy,
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await drag.up();
      await _pumpFrames(tester, count: 4);
      expect(webBackend.volume, closeTo(0.25, 0.08));

      // 再起動後に永続化された音量が復元されること
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 2);
      final restoredBackend = MockAudioBackend();
      await tester.pumpWidget(_buildTestApp(restoredBackend));
      await _pumpFrames(tester, count: 4);
      expect(restoredBackend.volume, closeTo(0.25, 0.08));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home search button navigates to Search, and downloads work end-to-end across Player, Collection, Library, and Settings',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final backend = MockAudioBackend();
      final offlineStore = InMemoryOfflineMediaStore();
      await tester.pumpWidget(
        _buildTestApp(backend, offlineStore: offlineStore),
      );
      await _pumpFrames(tester);

      // ホーム右上の更新アイコンが検索ボタンに置き換わり、タップで検索画面へ遷移すること
      expect(find.byTooltip('更新'), findsNothing);
      final homeSearchBtn = find.byKey(const Key('home_search_btn'));
      expect(homeSearchBtn, findsOneWidget);
      await tester.tap(homeSearchBtn);
      await _pumpFrames(tester, count: 6);
      expect(find.byType(SearchScreen), findsOneWidget);

      // ホームへ戻り、曲を再生してプレイヤーからダウンロード
      await tester.tap(find.byKey(const Key('nav_tab_home')));
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);

      final playerDlBtn = find.byKey(const Key('player_download_btn'));
      expect(playerDlBtn, findsOneWidget);
      await tester.tap(playerDlBtn);
      await _pumpFrames(tester, count: 8);
      expect(await offlineStore.getRecord('wt_song_1'), isNotNull);

      // プレイヤーを閉じてコレクション画面から一括ダウンロード
      await tester.tap(find.byTooltip('閉じる'));
      await _pumpFrames(tester, count: 10);
      final albumCard = find.text('Neon Album').first;
      await tester.ensureVisible(albumCard);
      await _pumpFrames(tester, count: 2);
      await tester.tap(albumCard);
      await _pumpFrames(tester, count: 8);
      expect(find.byType(YtmCollectionScreen), findsOneWidget);
      final batchBtn = find.byKey(const Key('collection_download_all_btn'));
      expect(batchBtn, findsOneWidget);
      await tester.tap(batchBtn);
      await _pumpFrames(tester, count: 10);
      expect(await offlineStore.getRecord('wt_song_2'), isNotNull);

      // ライブラリ -> ダウンロードフィルタで保存済みコレクション（Neon Album）が表示され、開くと収録曲が出ること
      await tester.tap(find.byTooltip('戻る'));
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.byKey(const Key('nav_tab_library')));
      await _pumpFrames(tester, count: 6);
      await tester.tap(find.byKey(const Key('library_filter_downloads')));
      await _pumpFrames(tester, count: 6);
      // 他のライブラリの画面とそろえ、見出し「ダウンロード済み」と
      // 一覧の上の再生・シャッフルのボタンは出さない
      expect(find.text('ダウンロード済み'), findsNothing);
      expect(find.byTooltip('すべて再生'), findsNothing);
      expect(find.byTooltip('シャッフル再生'), findsNothing);
      expect(find.text('Neon Album'), findsWidgets);
      await tester.tap(find.text('Neon Album').first);
      await _pumpFrames(tester, count: 8);
      // 保存したまとまりは、プレイリストと同じ画面で開く
      expect(find.byType(YtmCollectionScreen), findsOneWidget);
      expect(find.text('Midnight Velocity'), findsWidgets);
      expect(find.text('Dawn Horizon'), findsWidgets);
      // ignore: avoid_print
      await tester.tap(find.byTooltip('戻る'));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(YtmCollectionScreen), findsNothing);

      // 設定画面でオフラインダウンロード件数を確認し、すべて削除できること
      await tester.tap(find.byKey(const Key('account_avatar_button')).first);
      await _pumpFrames(tester, count: 6);
      await tester.ensureVisible(
        find.byKey(const Key('settings_category_downloads')),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.byKey(const Key('settings_category_downloads')));
      await _pumpFrames(tester, count: 8);
      final clearBtn = find.byKey(const Key('settings_clear_downloads_btn'));
      expect(find.textContaining('保存済み: 2 曲'), findsOneWidget);
      await tester.tap(clearBtn);
      await _pumpFrames(tester, count: 8);
      // 全削除は確認の重ねシートを経由する。キャンセルなら消えない
      expect(find.byKey(const Key('confirm_sheet')), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('confirm_sheet')),
          matching: find.text('キャンセル'),
        ),
      );
      await _pumpFrames(tester, count: 8);
      expect(await offlineStore.listRecords(), hasLength(2));
      await tester.tap(clearBtn);
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('sheet_confirm_btn')));
      await _pumpFrames(tester, count: 8);
      expect(await offlineStore.listRecords(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  group('ステーション', () {
    Future<void> pumpStationApp(
      WidgetTester tester,
      MockAudioBackend backend, {
      Size size = const Size(390, 844),
      _StationYtmClient? client,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        _buildTestApp(backend, ytmClient: client ?? _StationYtmClient()),
      );
      await _pumpFrames(tester);
    }

    double pillAlignmentX(WidgetTester tester) {
      final align = tester.widget<Align>(
        find
            .ancestor(
              of: find
                  .descendant(
                    of: find.byKey(const Key('floating_glass_nav_bar')),
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w is FractionallySizedBox &&
                          w.widthFactor != null &&
                          (w.widthFactor! - 1 / 3).abs() < 1e-6,
                    ),
                  )
                  .first,
              matching: find.byType(Align),
            )
            .first,
      );
      return (align.alignment as Alignment).x;
    }

    testWidgets('ホームで右スワイプするとステーションページが出て、タブバーは隠れる（A4）', (tester) async {
      final backend = MockAudioBackend();
      await pumpStationApp(tester, backend);

      // ホームではピルがホーム（左端）を指す。
      expect(pillAlignmentX(tester), closeTo(-1.0, 1e-6));
      expect(find.byKey(const Key('station_screen')), findsNothing);

      await tester.dragFrom(const Offset(200, 120), const Offset(300, 0));
      await _pumpFrames(tester, count: 12);

      expect(find.byKey(const Key('station_screen')), findsOneWidget);
      expect(find.byKey(const Key('floating_glass_nav_bar')), findsNothing);
      // ステーションは下のタブに置かない。
      expect(find.byKey(const Key('nav_tab_station')), findsNothing);
      // 開くと自動再生する（#214）。
      expect(backend.lastIsLive, isTrue);
      expect(backend.playCallCount, greaterThan(0));

      await tester.dragFrom(const Offset(200, 120), const Offset(-300, 0));
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('floating_glass_nav_bar')), findsOneWidget);
      expect(pillAlignmentX(tester), closeTo(-1.0, 1e-6));

      // 検索タブでもピルと選択が一致する（ページ番号のずれが無い）。
      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester, count: 12);
      expect(pillAlignmentX(tester), closeTo(0.0, 1e-6));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ステーションページの表示項目（A6）', (tester) async {
      final backend = MockAudioBackend();
      await pumpStationApp(tester, backend);
      GoRouter.of(tester.element(find.byType(HomeScreen))).go('/station');
      await _pumpFrames(tester, count: 12);

      expect(find.text('Live Station One'), findsWidgets);
      expect(find.text('Station Channel'), findsWidgets);
      expect(find.byKey(const Key('station_live_badge')), findsWidgets);
      expect(
        find.byKey(const Key('station_play_pause_wt_station_1')),
        findsNothing,
      );
      expect(find.byKey(const Key('station_video_tap_area')), findsOneWidget);
      // シークバー・歌詞・ダウンロードは無い。
      expect(find.byType(Slider), findsNothing);
      expect(find.byKey(const Key('player_download_btn')), findsNothing);
      // 表示中はミニプレイヤーも出さない。
      expect(find.byKey(const ValueKey('overlay_mini_player')), findsNothing);

      await tester.tap(find.byKey(const Key('station_more_btn')));
      await _pumpFrames(tester);
      expect(find.byKey(const Key('station_open_in_youtube')), findsOneWidget);
      expect(find.text('YouTube で開く'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('一覧のステーションをタップするとステーションページで再生し、離れるとミニプレイヤーに出る（A2・A8）', (
      tester,
    ) async {
      final backend = MockAudioBackend();
      await pumpStationApp(tester, backend);
      await _playTwoTrackQueue(tester);
      await _pumpFrames(tester);

      await tester.tap(find.text('Live Station One').first);
      await _pumpFrames(tester, count: 12);

      expect(find.byKey(const Key('station_screen')), findsOneWidget);
      expect(backend.lastIsLive, isTrue);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Navigator).first),
      );
      expect(
        container.read(playerControllerProvider).queue.map((t) => t.videoId),
        ['wt_song_1', 'wt_song_2'],
      );

      GoRouter.of(tester.element(find.byType(Navigator).first)).go('/home');
      await _pumpFrames(tester, count: 12);
      final stationMini = find.byKey(const Key('station_mini_player'));
      expect(stationMini, findsOneWidget);
      expect(
        find.descendant(
          of: stationMini,
          matching: find.text('Live Station One'),
        ),
        findsOneWidget,
      );

      // タップでステーションページへ戻る（曲用の全画面は開かない）。
      await tester.tap(stationMini);
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('station_screen')), findsOneWidget);
      expect(
        container.read(playerOverlayControllerProvider).isExpanded,
        isFalse,
      );

      // 閉じると曲のミニプレイヤーに戻る。
      GoRouter.of(tester.element(find.byType(Navigator).first)).go('/home');
      await _pumpFrames(tester, count: 12);
      await tester.tap(find.byKey(const Key('station_mini_close_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('station_mini_player')), findsNothing);
      expect(find.byKey(const Key('mini_player_active')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('一覧が空なら案内を出す', (tester) async {
      final backend = MockAudioBackend();
      await pumpStationApp(
        tester,
        backend,
        client: _StationYtmClient(withStations: false),
      );
      GoRouter.of(tester.element(find.byType(HomeScreen))).go('/station');
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('station_empty')), findsOneWidget);
      expect(find.text('ステーションはまだありません'), findsOneWidget);
    });

    for (final size in const [Size(360, 640), Size(915, 412)]) {
      testWidgets(
        '狭幅・横長でもあふれない（${size.width.toInt()}x${size.height.toInt()}）',
        (tester) async {
          final backend = MockAudioBackend();
          await pumpStationApp(tester, backend, size: size);
          GoRouter.of(tester.element(find.byType(HomeScreen))).go('/station');
          await _pumpFrames(tester, count: 12);
          expect(find.byKey(const Key('station_screen')), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Account sheet phase 2', () {
    void setViewport(
      WidgetTester tester,
      Size size, {
      FakeViewPadding padding = FakeViewPadding.zero,
    }) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = padding;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
        tester.view.resetViewInsets();
      });
    }

    ValueNotifier<double> backdropOf(WidgetTester tester) {
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      return container.read(sheetBackdropProgressProvider);
    }

    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('account_avatar_button')).first);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
    }

    testWidgets(
      'account sheet slides up below the status bar and scales the app behind',
      (tester) async {
        setViewport(
          tester,
          const Size(390, 844),
          padding: const FakeViewPadding(top: 47, bottom: 34),
        );
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);

        await tester.tap(find.byKey(const Key('account_avatar_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        // 途中: シートは下から上がってくる途中で、後ろは縮み始めている
        final midTop = tester
            .getTopLeft(find.byKey(const Key('settings_top_page')))
            .dy;
        expect(midTop, greaterThan(47 + 10 + 1));
        expect(midTop, lessThan(844));
        final midBackdrop = backdropOf(tester).value;
        expect(midBackdrop, greaterThan(0.0));
        expect(midBackdrop, lessThan(1.0));

        await _pumpFrames(tester, count: 10);
        // 開ききると、上端はステータスバーの下 + 10px
        expect(
          tester.getTopLeft(find.byKey(const Key('settings_top_page'))).dy,
          closeTo(47 + 10, 0.5),
        );
        expect(backdropOf(tester).value, closeTo(1.0, 0.001));

        // × で閉じると、後ろの縮小も元に戻る
        await tester.tap(find.byKey(const Key('account_sheet_close_btn')));
        await _pumpFrames(tester, count: 10);
        expect(find.byKey(const Key('settings_top_page')), findsNothing);
        expect(backdropOf(tester).value, 0.0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'settings pages slide in from the right inside the sheet; back pops one level',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openSheet(tester);

        await tester.tap(find.byKey(const Key('settings_category_lyrics')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        // 右からスライドしてくる途中
        final midLeft = tester
            .getTopLeft(find.byKey(const Key('settings_lyrics_page')))
            .dx;
        expect(midLeft, greaterThan(0));
        expect(midLeft, lessThan(390));
        await _pumpFrames(tester, count: 10);
        expect(
          tester.getTopLeft(find.byKey(const Key('settings_lyrics_page'))).dx,
          closeTo(0, 0.5),
        );
        await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
        await _pumpFrames(tester, count: 10);

        // 各カテゴリが開き、全項目がどこかにある
        for (final entry in const {
          'settings_category_audio': 'settings_audio_page',
          'settings_category_lyrics': 'settings_lyrics_page',
          'settings_category_general': 'settings_general_page',
          'settings_category_display': 'settings_display_page',
          'settings_category_downloads': 'settings_downloads_page',
          'settings_category_connections': 'settings_connections_page',
          'settings_category_feedback': 'settings_feedback_page',
          'settings_category_about': 'settings_about_page',
        }.entries) {
          await tester.ensureVisible(find.byKey(Key(entry.key)));
          await _pumpFrames(tester, count: 4);
          await tester.tap(find.byKey(Key(entry.key)));
          await _pumpFrames(tester, count: 10);
          expect(find.byKey(Key(entry.value)), findsOneWidget);
          await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
          await _pumpFrames(tester, count: 10);
          expect(find.byKey(Key(entry.value)), findsNothing);
        }

        // Android の戻る操作: 先頭ページ（設定トップ）ではシートを閉じる
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester, count: 10);
        expect(find.byKey(const Key('settings_top_page')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'dragging the sheet header down closes it; a short drag returns',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openSheet(tester);

        final header = find.descendant(
          of: find.byKey(const Key('settings_top_page')),
          matching: find.text('設定'),
        );
        final startTop = tester
            .getTopLeft(find.byKey(const Key('settings_top_page')))
            .dy;

        // 指を離さずに下げると、シートが指についてくる
        final gesture = await tester.startGesture(tester.getCenter(header));
        await gesture.moveBy(const Offset(0, 20));
        await gesture.moveBy(const Offset(0, 80));
        await tester.pump();
        expect(
          tester.getTopLeft(find.byKey(const Key('settings_top_page'))).dy,
          greaterThan(startTop + 60),
        );
        // ゆっくり少しだけなら元に戻る
        await gesture.up();
        await _pumpFrames(tester, count: 10);
        expect(
          tester.getTopLeft(find.byKey(const Key('settings_top_page'))).dy,
          closeTo(startTop, 0.5),
        );

        // 大きく下げると閉じる
        await tester.drag(header, const Offset(0, 600));
        await _pumpFrames(tester, count: 12);
        expect(find.byKey(const Key('settings_top_page')), findsNothing);
        expect(backdropOf(tester).value, 0.0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cookie sign-in opens a stacked sheet that pushes the account sheet back '
      'and stays above the keyboard',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openSheet(tester);
        await tester.tap(find.byKey(const Key('settings_account_card')));
        await _pumpFrames(tester, count: 10);
        expect(find.byKey(const Key('account_sheet_page')), findsOneWidget);

        final accountTopBefore = tester
            .getTopLeft(find.byKey(const Key('account_sheet_page')))
            .dy;
        final accountWidthBefore = tester
            .getSize(find.byKey(const Key('account_sheet_page')))
            .width;
        await tester.tap(find.text('Cookie を貼り付け'));
        await _pumpFrames(tester, count: 10);

        final cookieSheet = find.byKey(const Key('cookie_sign_in_sheet'));
        expect(cookieSheet, findsOneWidget);
        // 重ねシートは 1 段目より 12px 下から始まり、1 段目の上端が覗く
        expect(
          tester.getTopLeft(cookieSheet).dy,
          closeTo(accountTopBefore + 12, 0.5),
        );
        // 下のシートは少し縮んで奥へ下がる
        final accountRectBehind = tester.getRect(
          find.byKey(const Key('account_sheet_page')),
        );
        expect(accountRectBehind.width, lessThan(accountWidthBefore - 10));
        // 下のシートの上端は、重ねシートの上端より上に覗いている
        expect(accountRectBehind.top, lessThanOrEqualTo(accountTopBefore));
        expect(
          accountRectBehind.top,
          lessThan(tester.getTopLeft(cookieSheet).dy - 10),
        );

        // キーボードが出ても入力欄は隠れない
        tester.view.viewInsets = const FakeViewPadding(bottom: 320);
        await _pumpFrames(tester, count: 6);
        final fieldRect = tester.getRect(
          find.byKey(const Key('cookie_sign_in_field')),
        );
        expect(fieldRect.bottom, lessThanOrEqualTo(844 - 320));
        tester.view.resetViewInsets();
        await _pumpFrames(tester, count: 4);

        // キャンセルで重ねシートだけ閉じ、アカウントシートは元の大きさに戻る
        await tester.tap(find.text('キャンセル'));
        await _pumpFrames(tester, count: 10);
        expect(cookieSheet, findsNothing);
        expect(
          tester.getSize(find.byKey(const Key('account_sheet_page'))).width,
          closeTo(accountWidthBefore, 0.5),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('logout asks for confirmation in a stacked sheet', (
      tester,
    ) async {
      setViewport(tester, const Size(390, 844));
      final signedInStore = _MemoryAuthCredentialStore(
        YtmAuthCredentials(
          rawCookie: 'SAPISID=test_sid; SID=abc',
          sapisid: 'test_sid',
          accountName: 'Test Listener',
          accountHandle: '@testlistener',
          savedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), authStore: signedInStore),
      );
      await _pumpFrames(tester);
      await openSheet(tester);

      // ログアウトは設定トップ最下部にある
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings_sign_out_tile')),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const Key('settings_sign_out_tile')));
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('confirm_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sheet_confirm_btn')));
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('confirm_sheet')), findsNothing);
      expect(find.byKey(const Key('settings_sign_out_tile')), findsNothing);
      expect(find.textContaining('ログインすると'), findsOneWidget);
      expect(await signedInStore.load(), isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('/settings link goes home and opens the sheet at 設定', (
      tester,
    ) async {
      setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      container.read(appRouterProvider).go('/settings');
      await _pumpFrames(tester, count: 12);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
      // 先頭ページなので戻るボタンは無く、アカウント画面は積まれていない
      expect(find.byKey(const Key('sheet_page_back_btn')), findsNothing);
      expect(find.byKey(const Key('account_sheet_page')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sheet is centered with a 600dp max width on wide screens', (
      tester,
    ) async {
      setViewport(tester, const Size(1280, 800));
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester);
      await openSheet(tester);
      final rect = tester.getRect(find.byKey(const Key('settings_top_page')));
      expect(rect.width, closeTo(600, 0.5));
      expect(rect.center.dx, closeTo(640, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('sheet and stacked sheet render in phone landscape', (
      tester,
    ) async {
      setViewport(
        tester,
        const Size(915, 412),
        padding: const FakeViewPadding(left: 48, right: 48),
      );
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester);
      await openSheet(tester);
      // 横画面では設定トップのカテゴリが下に隠れるためスクロールしてから押す
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings_category_connections')),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.byKey(const Key('settings_category_connections')));
      await _pumpFrames(tester, count: 10);
      final unisonImportBtn = find.byKey(
        const Key('settings_unison_import_btn'),
      );
      await tester.drag(
        find.byKey(const Key('settings_connections_page')),
        const Offset(0, -450),
      );
      await _pumpFrames(tester, count: 10);
      await tester.ensureVisible(unisonImportBtn);
      await _pumpFrames(tester, count: 6);
      await tester.tap(unisonImportBtn);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('unison_import_sheet')), findsOneWidget);
      // 入力欄を選んでキーボードが出ると、入力中の行が見える位置までスクロールする
      final field = find.byKey(const Key('settings_unison_import_field'));
      await tester.tap(field);
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await _pumpFrames(tester, count: 8);
      final fieldRect = tester.getRect(field);
      expect(fieldRect.top, lessThan(412 - 200 - 24));
      expect(fieldRect.top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    });
  });

  group('Player UI phase 1', () {
    void setViewport(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    Future<void> openPlayer(WidgetTester tester) async {
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
    }

    Future<void> openLyrics(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 8);
      expect(find.byType(LyricsView), findsOneWidget);
    }

    bool isCurrentTrack(WidgetTester tester, String title) {
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FullScreenPlayerScreen)),
      );
      return container.read(playerControllerProvider).currentTrack?.title ==
          title;
    }

    testWidgets('seekbar center and padding at expansion 0 and 0.5', (
      tester,
    ) async {
      setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester);
      await openPlayer(tester);

      double trackCenterY() =>
          tester
              .getRect(find.byKey(const Key('player_capsule_scrub_bar')))
              .top +
          14.0;

      // 展開率0（peek）: ドック位置、左右余白24。
      var rect = tester.getRect(
        find.byKey(const Key('player_capsule_scrub_bar')),
      );
      expect(rect.left, closeTo(24.0, 0.5));
      expect(rect.right, closeTo(390.0 - 24.0, 0.5));
      expect(trackCenterY(), closeTo(568.72, 1.0));
      final peekCenter = trackCenterY();

      // 展開率0.5（half）: 全面ジャケ写の下端、左右余白0。
      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 16);
      rect = tester.getRect(find.byKey(const Key('player_capsule_scrub_bar')));
      expect(rect.left, closeTo(0.0, 0.5));
      expect(rect.right, closeTo(390.0, 0.5));
      expect(trackCenterY(), closeTo(388.64, 1.0));
      expect(trackCenterY(), lessThan(peekCenter));
      expect(find.byKey(const Key('player_capsule_scrub_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('header drag handle is centered on mobile and wide layouts', (
      tester,
    ) async {
      setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester);
      await openPlayer(tester);

      final mobileHandle = tester.getRect(
        find.byKey(const Key('player_header_drag_handle')),
      );
      expect(mobileHandle.center.dx, closeTo(195.0, 1.0));

      tester.view.physicalSize = const Size(1024, 768);
      await _pumpFrames(tester, count: 4);
      final wideHandle = tester.getRect(
        find.byKey(const Key('player_header_drag_handle')),
      );
      expect(wideHandle.center.dx, closeTo(512.0, 1.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'lyrics page mini bar shows like then play, no next, and stays visible',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);
        await openLyrics(tester);

        // 上部ミニバーの右側は高評価 → 再生／一時停止。次へは無い
        final likeRect = tester.getRect(
          find.byKey(const Key('queue_mini_like_btn')),
        );
        final playRect = tester.getRect(
          find.byKey(const Key('queue_mini_play_btn')),
        );
        expect(likeRect.right, lessThanOrEqualTo(playRect.left + 1));
        expect(
          find.descendant(
            of: find.byKey(const Key('queue_full_mini_bar')),
            matching: find.byIcon(Icons.skip_next_rounded),
          ),
          findsNothing,
        );

        // 無操作 4 秒でも消えない（自動フェード廃止）
        await tester.pump(const Duration(seconds: 4));
        await _pumpFrames(tester, count: 6);
        expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
        expect(find.byType(LyricsView), findsOneWidget);

        // ミニバーの横スワイプで次曲へ。歌詞は閉じない
        await tester.drag(
          find.byKey(const Key('queue_full_mini_bar_swipe')),
          const Offset(-140, 0),
        );
        await _pumpFrames(tester, count: 10);
        expect(isCurrentTrack(tester, 'Dawn Horizon'), isTrue);
        expect(find.byType(LyricsView), findsOneWidget);

        // 再生／一時停止ボタンで止められる
        await tester.tap(find.byKey(const Key('queue_mini_play_btn')));
        await _pumpFrames(tester, count: 8);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(FullScreenPlayerScreen)),
        );
        expect(container.read(playerControllerProvider).isPlaying, isFalse);
        expect(find.byType(LyricsView), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('lyrics tap seeks directly', (tester) async {
      setViewport(tester, const Size(390, 844));
      final backend = MockAudioBackend();
      await tester.pumpWidget(
        _buildTestApp(
          backend,
          lyricsProvider: _WidgetTestLyricsProvider(extraLine: true),
        ),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);
      await openLyrics(tester);

      backend.simulatePosition(2000);
      final lyricsCenter = tester.getCenter(find.byType(LyricsView));

      // 浮遊操作が無いため、歌詞タップはそのままシークする
      await tester.tapAt(lyricsCenter);
      await _pumpFrames(tester, count: 8);
      expect(backend.currentPositionMs, greaterThan(50000));
      expect(tester.takeException(), isNull);
    });

    for (final scenario in const [
      (width: 390.0, height: 844.0, votes: false),
      (width: 412.0, height: 915.0, votes: true),
      (width: 360.0, height: 780.0, votes: true),
      (width: 360.0, height: 780.0, votes: false),
    ]) {
      testWidgets(
        'lyrics header and more sheet hold all actions without overflow '
        'at ${scenario.width.toInt()}dp (votes: ${scenario.votes})',
        (tester) async {
          setViewport(tester, Size(scenario.width, scenario.height));
          await tester.pumpWidget(
            _buildTestApp(
              MockAudioBackend(),
              lyricsProvider: _WidgetTestLyricsProvider(
                unisonLyricsId: scenario.votes ? 4242 : null,
              ),
            ),
          );
          await _pumpFrames(tester);
          await openPlayer(tester);
          await openLyrics(tester);

          // ヘッダー右はサーバー → 高評価 → 低評価 → …の順で画面内に収まる。
          // Unison投票できない歌詞でも投票は無効表示で残り、…の位置は固定。
          final providerRect = tester.getRect(
            find.byKey(const Key('lyrics_provider_btn')),
          );
          final voteUpRect = tester.getRect(
            find.byKey(const Key('lyrics_vote_up_btn')),
          );
          final voteDownRect = tester.getRect(
            find.byKey(const Key('lyrics_vote_down_btn')),
          );
          final moreRect = tester.getRect(
            find.byKey(const Key('lyrics_more_btn')),
          );
          expect(providerRect.right, lessThanOrEqualTo(voteUpRect.left + 1));
          expect(voteUpRect.right, lessThanOrEqualTo(voteDownRect.left + 1));
          expect(voteDownRect.right, lessThanOrEqualTo(moreRect.left + 1));
          expect(moreRect.right, lessThanOrEqualTo(scenario.width));
          // U1: ヘッダーの各ボタンとタブはタップ領域 44 以上
          for (final rect in [
            providerRect,
            voteUpRect,
            voteDownRect,
            moreRect,
          ]) {
            expect(rect.width, greaterThanOrEqualTo(kMinTapTarget - 0.5));
            expect(rect.height, greaterThanOrEqualTo(kMinTapTarget - 0.5));
          }
          for (final key in const [
            'drawer_tab_lyrics_btn',
            'drawer_tab_queue_btn',
            'drawer_tab_related_btn',
          ]) {
            final tab = tester.getRect(find.byKey(Key(key)));
            expect(
              tab.height,
              greaterThanOrEqualTo(kMinTapTarget - 0.5),
              reason: key,
            );
          }
          // U2: 高評価・低評価は重ならず、中心間距離 44 以上。境界の内側
          // 1pt を押すと、それぞれ自分のボタンが当たる
          expect(voteUpRect.right, lessThanOrEqualTo(voteDownRect.left + 0.5));
          expect(
            voteDownRect.center.dx - voteUpRect.center.dx,
            greaterThanOrEqualTo(kMinTapTarget - 0.5),
          );
          bool hits(Offset at, Finder target) {
            final targetObject = tester.renderObject(target);
            final result = tester.hitTestOnBinding(at);
            return result.path.any((e) => identical(e.target, targetObject));
          }

          final upFinder = find.byKey(const Key('lyrics_vote_up_btn'));
          final downFinder = find.byKey(const Key('lyrics_vote_down_btn'));
          final edgeY = voteUpRect.center.dy;
          expect(hits(Offset(voteUpRect.right - 1, edgeY), upFinder), isTrue);
          expect(
            hits(Offset(voteUpRect.right - 1, edgeY), downFinder),
            isFalse,
          );
          expect(
            hits(Offset(voteDownRect.left + 1, edgeY), downFinder),
            isTrue,
          );
          expect(hits(Offset(voteDownRect.left + 1, edgeY), upFinder), isFalse);
          // U6: 狭幅でもヘッダーは 1 行に収まる（タブと右側ボタンが同じ高さ）
          final lyricsTab = tester.getRect(
            find.byKey(const Key('drawer_tab_lyrics_btn')),
          );
          expect(lyricsTab.right, lessThanOrEqualTo(providerRect.left));
          expect(
            (lyricsTab.center.dy - providerRect.center.dy).abs(),
            lessThan(1),
          );
          final voteUpButton = tester.widget<IconButton>(
            find.byKey(const Key('lyrics_vote_up_btn')),
          );
          final voteDownButton = tester.widget<IconButton>(
            find.byKey(const Key('lyrics_vote_down_btn')),
          );
          if (scenario.votes) {
            expect(voteUpButton.onPressed, isNotNull);
            expect(voteDownButton.onPressed, isNotNull);
            expect(voteUpButton.tooltip, 'Unison 歌詞を高評価');
          } else {
            expect(voteUpButton.onPressed, isNull);
            expect(voteDownButton.onPressed, isNull);
            expect(voteUpButton.tooltip, 'Unison 歌詞でのみ投票できます');
            expect(voteDownButton.tooltip, 'Unison 歌詞でのみ投票できます');
          }

          // 統一メニューが…シートに出る（提供元選択・投票・出典は含まない）
          await tester.tap(find.byKey(const Key('lyrics_more_btn')));
          await _pumpFrames(tester, count: 8);
          for (final key in const [
            'player_menu_play_next',
            'player_menu_share',
            'player_menu_like',
            'player_menu_mix',
            'player_menu_add_to_queue',
            'player_more_playback_speed',
            'lyrics_more_translation',
            'lyrics_more_transliteration',
            'lyrics_more_low_power',
            'lyrics_more_retry',
          ]) {
            expect(find.byKey(Key(key)), findsOneWidget, reason: key);
          }
          for (final key in const [
            'lyrics_more_source',
            'lyrics_more_provider_auto',
            'lyrics_more_unison_upvote',
            'lyrics_more_unison_downvote',
          ]) {
            expect(find.byKey(Key(key)), findsNothing, reason: key);
          }
          await tester.tap(find.byKey(const Key('player_more_sheet_close')));
          await _pumpFrames(tester, count: 8);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'player menu keeps the fixed 16-item order from every entrance',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);

        const expectedOrder = [
          'player_menu_mix',
          'player_menu_add_to_queue',
          'player_more_playback_speed',
          'lyrics_more_translation',
          'lyrics_more_transliteration',
          'lyrics_more_low_power',
          'lyrics_more_retry',
          'player_menu_library_save',
          'lyrics_more_download',
          'player_menu_go_album',
          'player_menu_go_artist',
          'player_more_lyrics_settings',
          'player_menu_credits',
          'player_menu_pin',
          'player_menu_close_queue',
          'player_menu_sleep_timer',
        ];

        List<String> menuOrder() {
          final entries = <(double, String)>[];
          for (final key in expectedOrder) {
            final finder = find.byKey(Key(key));
            expect(finder, findsOneWidget, reason: key);
            entries.add((tester.getTopLeft(finder).dy, key));
          }
          entries.sort((a, b) => a.$1.compareTo(b.$1));
          return [for (final e in entries) e.$2];
        }

        Future<void> closeMenu() async {
          await tester.tap(find.byKey(const Key('player_more_sheet_close')));
          await _pumpFrames(tester, count: 8);
          expect(find.byKey(const Key('player_more_sheet')), findsNothing);
        }

        // メイン入口: 16項目の順序そのものを固定する。
        await tester.tap(find.byKey(const Key('player_more_btn')));
        await _pumpFrames(tester, count: 8);
        expect(menuOrder(), expectedOrder);
        // 収録アルバムを特定できない曲ではライブラリ保存は無効表示。
        final librarySave = tester.widget<ListTile>(
          find.byKey(const Key('player_menu_library_save')),
        );
        expect(librarySave.enabled, isFalse);
        await closeMenu();

        // 歌詞入口でも同一の並び。
        await openLyrics(tester);
        await tester.tap(find.byKey(const Key('lyrics_more_btn')));
        await _pumpFrames(tester, count: 8);
        expect(menuOrder(), expectedOrder);

        // クレジット取得不可: 曲・アーティスト・アルバムと旨が出る。
        await tester.ensureVisible(
          find.byKey(const Key('player_menu_credits')),
        );
        await _pumpFrames(tester, count: 4);
        await tester.tap(find.byKey(const Key('player_menu_credits')));
        await _pumpFrames(tester, count: 10);
        expect(find.byKey(const Key('credits_unavailable')), findsOneWidget);
        expect(find.textContaining('Midnight Velocity'), findsWidgets);
        expect(find.textContaining('TestWave'), findsWidgets);
        expect(find.textContaining('SynthEP'), findsWidgets);
        await closeMenu();

        // キュー入口でも同一の並び。
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        await _pumpFrames(tester, count: 12);
        await tester.tap(find.byKey(const Key('queue_more_btn')));
        await _pumpFrames(tester, count: 8);
        expect(menuOrder(), expectedOrder);
        await closeMenu();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('lyrics header server opens provider sheet and transliteration '
        'toggles from more sheet', (tester) async {
      setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
      await _pumpFrames(tester);
      await openPlayer(tester);
      await openLyrics(tester);

      // サーバーアイコンで提供元選択ボトムシートが開く。
      await tester.tap(find.byKey(const Key('lyrics_provider_btn')));
      await _pumpFrames(tester, count: 8);
      expect(
        find.byKey(const Key('lyrics_settings_provider_auto')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('lyrics_settings_provider_order')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('player_more_sheet_close')));
      await _pumpFrames(tester, count: 8);

      // ローマ字は…シートの切替項目で、開いたまま反映される。
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FullScreenPlayerScreen)),
      );
      final before = container.read(lyricsSettingsProvider).showTransliteration;
      await tester.tap(find.byKey(const Key('lyrics_more_btn')));
      await _pumpFrames(tester, count: 8);
      await tester.tap(find.byKey(const Key('lyrics_more_transliteration')));
      await _pumpFrames(tester, count: 4);
      expect(
        container.read(lyricsSettingsProvider).showTransliteration,
        !before,
      );
      expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('player_more_sheet_close')));
      await _pumpFrames(tester, count: 8);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'lyrics settings sheet closes by header drag after scrolling body',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);
        await openLyrics(tester);

        await tester.tap(find.byKey(const Key('lyrics_more_btn')));
        await _pumpFrames(tester, count: 8);
        await tester.scrollUntilVisible(
          find.byKey(const Key('player_more_lyrics_settings')),
          120,
          scrollable: find.descendant(
            of: find.byKey(const Key('player_more_sheet')),
            matching: find.byType(Scrollable),
          ),
        );
        await _pumpFrames(tester, count: 4);
        await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
        await _pumpFrames(tester, count: 8);
        expect(
          find.byKey(const Key('lyrics_settings_sheet_page')),
          findsOneWidget,
        );

        // 本文をスクロールした状態でもヘッダードラッグで閉じられる。
        await tester.drag(
          find.byKey(const Key('lyrics_settings_sheet_page')),
          const Offset(0, -320),
        );
        await _pumpFrames(tester, count: 8);
        await tester.fling(find.text('歌詞設定'), const Offset(0, 420), 1200);
        await _pumpFrames(tester, count: 10);
        expect(
          find.byKey(const Key('lyrics_settings_sheet_page')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'lyrics mini bar swipes tracks without breaking vertical exit',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        final backend = MockAudioBackend();
        await tester.pumpWidget(_buildTestApp(backend));
        await _pumpFrames(tester);
        await openPlayer(tester);
        await openLyrics(tester);
        final header = find.byKey(const Key('queue_full_mini_bar_swipe'));

        // 先頭曲で右スワイプ（前の曲なし）→ 曲は変わらず戻る
        await tester.drag(header, const Offset(120, 0));
        await _pumpFrames(tester, count: 8);
        expect(isCurrentTrack(tester, 'Midnight Velocity'), isTrue);

        // 小さく動かして離す → 曲は変わらない
        await tester.drag(header, const Offset(-20, 0));
        await _pumpFrames(tester, count: 8);
        expect(isCurrentTrack(tester, 'Midnight Velocity'), isTrue);

        // 左スワイプ → 次の曲。歌詞は開いたまま
        await tester.drag(header, const Offset(-120, 0));
        await _pumpFrames(tester, count: 10);
        expect(isCurrentTrack(tester, 'Dawn Horizon'), isTrue);
        expect(find.byType(LyricsView), findsOneWidget);

        // 3 秒を超えて再生中に右スワイプ → 頭出しのみ（曲は変わらない）
        backend.simulatePosition(8000);
        await tester.drag(header, const Offset(120, 0));
        await _pumpFrames(tester, count: 8);
        expect(isCurrentTrack(tester, 'Dawn Horizon'), isTrue);
        expect(backend.currentPositionMs, 0);

        // 先頭付近で右スワイプ → 前の曲へ
        await tester.drag(header, const Offset(120, 0));
        await _pumpFrames(tester, count: 10);
        expect(isCurrentTrack(tester, 'Midnight Velocity'), isTrue);

        // Close the sheet via downward flick on the mini bar.
        await tester.fling(
          find.byKey(const Key('queue_full_mini_bar')),
          const Offset(0, 360),
          900,
        );
        await _pumpFrames(tester, count: 10);
        expect(find.byType(LyricsView), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'queue half artwork and full mini bar swipe tracks; tap still closes',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 12);
        final hero = find.byKey(const Key('queue_half_artwork_hero'));
        expect(hero, findsOneWidget);

        await tester.drag(hero, const Offset(-160, 0));
        await _pumpFrames(tester, count: 10);
        expect(isCurrentTrack(tester, 'Dawn Horizon'), isTrue);
        expect(find.byKey(const Key('queue_glass_sheet')), findsOneWidget);
        // スワイプ後はモーフアートワークが元の位置へ戻っている
        expect(
          tester.getRect(find.byKey(const Key('queue_morph_artwork'))).left,
          closeTo(0.0, 0.5),
        );

        expect(find.byKey(const Key('drawer_stage_toggle_btn')), findsNothing);
        await tester.fling(
          find.byKey(const Key('drawer_tab_queue_btn')),
          const Offset(0, -320),
          900,
        );
        await _pumpFrames(tester, count: 16);
        final miniBar = find.byKey(const Key('queue_full_mini_bar_swipe'));
        expect(miniBar, findsOneWidget);
        await tester.drag(miniBar, const Offset(140, 0));
        await _pumpFrames(tester, count: 10);
        expect(isCurrentTrack(tester, 'Midnight Velocity'), isTrue);

        // タップでキューを閉じる動作は残る
        await tester.tap(find.byKey(const Key('queue_full_mini_bar')));
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('queue_glass_sheet')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'queue sheet lyrics tab keeps half expansion when switched from half',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 12);
        // 並びは メインプレイヤーと同じ「歌詞・再生キュー・関連」
        final lyricsTab = tester.getRect(
          find.byKey(const Key('drawer_tab_lyrics_btn')),
        );
        final queueTab = tester.getRect(
          find.byKey(const Key('drawer_tab_queue_btn')),
        );
        final relatedTab = tester.getRect(
          find.byKey(const Key('drawer_tab_related_btn')),
        );
        expect(lyricsTab.left, lessThan(queueTab.left));
        expect(queueTab.left, lessThan(relatedTab.left));
        // Lyrics page stays unmounted while resting on half-expanded queue.
        expect(find.byType(LyricsView), findsNothing);
        final halfSheetTopBefore = tester
            .getRect(find.byKey(const Key('queue_sheet_container')))
            .top;

        // Tapping the lyrics tab at half preserves half expansion (#138).
        await tester.tap(find.byKey(const Key('drawer_tab_lyrics_btn')));
        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            find.byKey(const Key('queue_sheet_container')),
            findsOneWidget,
            reason: 'frame $frame',
          );
        }
        expect(find.byType(LyricsView), findsOneWidget);
        expect(
          find.byKey(const Key('queue_half_artwork_hero')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('half_top_action_row')), findsOneWidget);
        expect(
          tester.getRect(find.byKey(const Key('queue_sheet_container'))).top,
          closeTo(halfSheetTopBefore, 2.0),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'half sheet horizontal swipe reaches lyrics and related pages',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 12);
        expect(find.byType(LyricsView), findsNothing);

        // Swiping right at half reaches the half-expanded lyrics page (#138).
        await tester.timedDragFrom(
          const Offset(195, 700),
          const Offset(280, 0),
          const Duration(milliseconds: 100),
          frequency: 60,
        );
        await _pumpFrames(tester, count: 12);
        expect(find.byType(LyricsView), findsOneWidget);
        expect(
          find.byKey(const Key('queue_half_artwork_hero')),
          findsOneWidget,
        );

        // Return to queue, then swipe left to the related page.
        await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
        await _pumpFrames(tester, count: 12);
        await tester.dragFrom(const Offset(195, 700), const Offset(-280, 0));
        await _pumpFrames(tester, count: 12);
        expect(find.text('関連ピックアップ'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'lyrics swipe during snap back to half settles cleanly at half lyrics',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 12);
        await tester.fling(
          find.byKey(const Key('drawer_tab_queue_btn')),
          const Offset(0, -320),
          900,
        );
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);

        // Drag down toward half and swipe horizontally to lyrics.
        await tester.timedDragFrom(
          tester.getCenter(find.byKey(const Key('drawer_tab_queue_btn'))),
          const Offset(0, 60),
          const Duration(milliseconds: 100),
          frequency: 60,
        );
        await tester.timedDragFrom(
          const Offset(195, 700),
          const Offset(280, 0),
          const Duration(milliseconds: 100),
          frequency: 60,
        );
        await _pumpFrames(tester, count: 24);
        expect(find.byType(LyricsView), findsOneWidget);
        expect(
          find.byKey(const Key('queue_half_artwork_hero')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'wide queue lyrics tab opens transparent lyrics page in sheet',
      (tester) async {
        setViewport(tester, const Size(1024, 768));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);

        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 12);
        expect(find.byKey(const Key('queue_glass_sheet')), findsOneWidget);

        // ワイドのキュー全画面ミニバーでも横スワイプで曲送り
        await tester.drag(
          find.byKey(const Key('wide_queue_mini_bar_swipe')),
          const Offset(-140, 0),
        );
        await _pumpFrames(tester, count: 10);
        expect(isCurrentTrack(tester, 'Dawn Horizon'), isTrue);

        await tester.tap(find.byKey(const Key('drawer_tab_lyrics_btn')));
        await _pumpFrames(tester, count: 16);
        // シートは閉じず、歌詞ページが透明背景で表示される
        expect(find.byKey(const Key('queue_sheet_container')), findsOneWidget);
        expect(find.byType(LyricsView), findsOneWidget);
        final glassOpacity = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const Key('queue_glass_sheet')),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(glassOpacity.opacity, closeTo(0.0, 0.01));
        // ワイドでもヘッダー右はサーバー → 投票 → …の並び。
        final provider = tester.getRect(
          find.byKey(const Key('lyrics_provider_btn')),
        );
        final voteUp = tester.getRect(
          find.byKey(const Key('lyrics_vote_up_btn')),
        );
        final more = tester.getRect(find.byKey(const Key('lyrics_more_btn')));
        expect(provider.right, lessThanOrEqualTo(voteUp.left + 1));
        expect(voteUp.right, lessThanOrEqualTo(more.left + 1));
        expect(find.byKey(const ValueKey('wide_drawer_scrim')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'header actions switch per page and bottom mini player is like then play',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(_buildTestApp(MockAudioBackend()));
        await _pumpFrames(tester);
        await openPlayer(tester);

        // キュー（半分）: 編集不可の環境ではプレイリスト追加は出ない。
        // 歌詞用ボタンも出ない
        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 12);
        expect(find.byKey(const Key('queue_more_btn')), findsOneWidget);
        expect(find.byKey(const Key('lyrics_more_btn')), findsNothing);
        expect(find.byKey(const Key('lyrics_provider_btn')), findsNothing);
        expect(find.byKey(const Key('lyrics_vote_up_btn')), findsNothing);

        // 歌詞ページ: サーバー → 投票 → …の順で出る
        await tester.tap(find.byKey(const Key('drawer_tab_lyrics_btn')));
        await _pumpFrames(tester, count: 12);
        final provider = tester.getRect(
          find.byKey(const Key('lyrics_provider_btn')),
        );
        final voteDown = tester.getRect(
          find.byKey(const Key('lyrics_vote_down_btn')),
        );
        final more = tester.getRect(find.byKey(const Key('lyrics_more_btn')));
        expect(provider.right, lessThanOrEqualTo(voteDown.left + 1));
        expect(voteDown.right, lessThanOrEqualTo(more.left + 1));
        expect(find.byKey(const Key('queue_more_btn')), findsNothing);

        // Close the half-expanded lyrics sheet and player to inspect the mini player.
        await tester.tap(find.byKey(const Key('queue_half_artwork_hero')));
        await _pumpFrames(tester, count: 10);
        await tester.tap(find.byTooltip('閉じる'));
        await _pumpFrames(tester, count: 10);
        expect(find.byType(MiniPlayer), findsOneWidget);
        final like = tester.getRect(
          find.byKey(const Key('mini_player_like_btn')),
        );
        final play = tester.getRect(
          find.byKey(const Key('mini_player_play_btn')),
        );
        expect(like.right, lessThanOrEqualTo(play.left + 1));
        expect(
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.byIcon(Icons.skip_next_rounded),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets('キュー／おすすめヘッダーに統一メニューの…が出る', (tester) async {
      setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: _MemoryAuthCredentialStore(
            YtmAuthCredentials(
              rawCookie: 'SAPISID=wt',
              sapisid: 'wt',
              savedAt: DateTime.utc(2026, 12, 15),
            ),
          ),
          playlistApi: _FakePlaylistApi(),
        ),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);

      // キュー: …が出て、歌詞用ボタンは出ない。
      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('queue_more_btn')), findsOneWidget);
      expect(find.byKey(const Key('lyrics_provider_btn')), findsNothing);
      expect(find.byKey(const Key('lyrics_vote_up_btn')), findsNothing);
      expect(find.byKey(const Key('lyrics_more_btn')), findsNothing);

      // おすすめでも同じく…が出る。
      await tester.tap(find.byKey(const Key('drawer_tab_related_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.text('関連ピックアップ'), findsOneWidget);
      expect(find.byKey(const Key('queue_more_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('歌詞取得中／歌詞なしでもヘッダーにサーバー→投票（無効）→…が出る', (tester) async {
      setViewport(tester, const Size(390, 844));
      final lyricsProvider = _PendingLyricsProvider();
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), lyricsProvider: lyricsProvider),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);

      void expectHeaderActions() {
        final provider = tester.getRect(
          find.byKey(const Key('lyrics_provider_btn')),
        );
        final voteUp = tester.getRect(
          find.byKey(const Key('lyrics_vote_up_btn')),
        );
        final more = tester.getRect(find.byKey(const Key('lyrics_more_btn')));
        expect(provider.right, lessThanOrEqualTo(voteUp.left + 1));
        expect(voteUp.right, lessThanOrEqualTo(more.left + 1));
        // 歌詞が無い間は投票は無効表示で残る。
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('lyrics_vote_up_btn')))
              .onPressed,
          isNull,
        );
      }

      // 取得中でも出る。
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FullScreenPlayerScreen)),
      );
      expect(container.read(playerControllerProvider).isLoadingLyrics, isTrue);
      expectHeaderActions();

      // 歌詞なしで確定しても出たまま。
      lyricsProvider.completer.complete(null);
      await _pumpFrames(tester, count: 12);
      expect(container.read(playerControllerProvider).isLoadingLyrics, isFalse);
      expect(find.byType(LyricsView), findsNothing);
      expectHeaderActions();
      expect(tester.takeException(), isNull);
    });
  });
  group('Landscape layout phase 3', () {
    void setViewport(
      WidgetTester tester,
      Size size, {
      FakeViewPadding padding = FakeViewPadding.zero,
    }) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = padding;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
        tester.view.resetDisplayFeatures();
        AppLayout.debugOverrideCanLockOrientation = null;
        AppLayout.debugOverrideDisplayShortSide = null;
        FullScreenPlayerScreen.debugOverrideWebVolumeBar = null;
      });
    }

    Future<void> pumpApp(
      WidgetTester tester, {
      bool? landscapeLayout,
      MockAudioBackend? backend,
    }) async {
      SharedPreferences.setMockInitialValues({
        'lyrics_pref_landscape_layout_v1': ?landscapeLayout,
      });
      await tester.pumpWidget(_buildTestApp(backend ?? MockAudioBackend()));
      await _pumpFrames(tester);
    }

    Future<void> openPlayer(WidgetTester tester) async {
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
    }

    void expectWithin(WidgetTester tester, Finder finder, Size size) {
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(size.width + 0.5));
      expect(rect.bottom, lessThanOrEqualTo(size.height + 0.5));
    }

    int gridColumnsOf(WidgetTester tester, Finder grid) {
      final delegate =
          tester.widget<GridView>(grid).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount;
      return delegate.crossAxisCount;
    }

    test('AppLayoutClass.resolve follows the plan rules in order', () {
      const on = LyricsSettingsState(landscapeLayout: true);
      const off = LyricsSettingsState(landscapeLayout: false);
      const unset = LyricsSettingsState();
      // 救済: 横長・高さ560未満・固定不可なら設定オフでも wide
      expect(
        AppLayoutClass.resolve(const Size(900, 450), off, false),
        AppLayoutClass.wide,
      );
      // 固定できる環境では救済しない
      expect(
        AppLayoutClass.resolve(const Size(900, 450), off, true),
        AppLayoutClass.portrait,
      );
      // オフなら portrait（高さ560以上）
      expect(
        AppLayoutClass.resolve(const Size(1280, 800), off, false),
        AppLayoutClass.portrait,
      );
      // オン: 幅840以上は wide、スマホ横向きも wide
      expect(
        AppLayoutClass.resolve(const Size(1280, 800), on, true),
        AppLayoutClass.wide,
      );
      expect(
        AppLayoutClass.resolve(const Size(915, 412), on, true),
        AppLayoutClass.wide,
      );
      expect(
        AppLayoutClass.resolve(const Size(800, 340), on, true),
        AppLayoutClass.wide,
      );
      // オンでも縦持ちスマホ・狭い窓は portrait
      expect(
        AppLayoutClass.resolve(const Size(412, 915), on, true),
        AppLayoutClass.portrait,
      );
      expect(
        AppLayoutClass.resolve(const Size(700, 900), on, false),
        AppLayoutClass.portrait,
      );
      // 未設定は端末初期値に従う
      expect(
        AppLayoutClass.resolve(
          const Size(1280, 800),
          unset,
          false,
          deviceDefaultLandscape: true,
        ),
        AppLayoutClass.wide,
      );
      expect(
        AppLayoutClass.resolve(
          const Size(915, 412),
          unset,
          true,
          deviceDefaultLandscape: false,
        ),
        AppLayoutClass.portrait,
      );
    });

    test('column formulas match the plan at tablet and phone widths', () {
      expect(AppLayout.quickPickColumns(1280), 7);
      expect(AppLayout.gridColumns(1280), 6);
      expect(AppLayout.quickPickColumns(412), 3);
      expect(AppLayout.quickPickColumns(360), 3);
      expect(AppLayout.gridColumns(412), 2);
      expect(AppLayout.gridColumns(360), 2);
      expect(AppLayout.quickPickColumns(915), 5);
      expect(AppLayout.gridColumns(915), 4);
    });

    test('wide artwork metrics fit height and keep tablet size', () {
      final tablet = PlayerArtworkLayout.wideMetrics(
        viewportSize: const Size(1280, 800),
        safePadding: EdgeInsets.zero,
      );
      // タブレットでは今までと同じ大きさ・スクロールなし。
      // 歌詞はキューシート内のページに統一したため右側ペインは無く、
      // 左ペインは全幅になる。
      expect(tablet.artSize, closeTo(288, 0.5));
      expect(tablet.needsScroll, isFalse);
      expect(tablet.leftPaneWidth, 1280);

      final phone = PlayerArtworkLayout.wideMetrics(
        viewportSize: const Size(915, 412),
        safePadding: EdgeInsets.zero,
      );
      expect(phone.compact, isTrue);
      expect(phone.needsScroll, isFalse);
      expect(phone.totalHeight, lessThanOrEqualTo(412));

      // Web音量バー分だけアートワークが小さくなる（エラーは上部オーバーレイで寸法不変）
      final withVolume = PlayerArtworkLayout.wideMetrics(
        viewportSize: const Size(915, 412),
        safePadding: EdgeInsets.zero,
        showWebVolumeBar: true,
      );
      expect(withVolume.artSize, lessThan(phone.artSize));
      expect(withVolume.totalHeight, lessThanOrEqualTo(412));

      // 800x340 は下限96dpでも収まらずスクロールになる境界
      final short = PlayerArtworkLayout.wideMetrics(
        viewportSize: const Size(800, 340),
        safePadding: EdgeInsets.zero,
      );
      expect(short.artSize, 96);
      expect(short.needsScroll, isTrue);

      // Wide 16:9 video frame caps width at 960pt, fits height, and stays inside hinge left pane.
      final ipad = PlayerArtworkLayout.wideMetrics(
        viewportSize: const Size(1590, 1192),
        safePadding: EdgeInsets.zero,
      );
      expect(ipad.videoFrameSize.width, closeTo(960, 0.5));
      expect(ipad.videoFrameSize.height, closeTo(540, 0.5));
      expect(
        phone.videoFrameSize.width / phone.videoFrameSize.height,
        closeTo(16 / 9, 0.01),
      );
      expect(
        phone.nonArtworkHeight + phone.videoFrameSize.height,
        lessThanOrEqualTo(412),
      );
      const hinge = Rect.fromLTWH(540, 0, 34, 720);
      final hinged = PlayerArtworkLayout.wideMetrics(
        viewportSize: const Size(1114, 720),
        safePadding: EdgeInsets.zero,
        hinge: hinge,
      );
      expect(hinged.videoFrameSize.width, lessThanOrEqualTo(hinge.left - 48));
      final wideVideoRect = PlayerArtworkLayout.computeExpandedArtworkRect(
        viewportSize: const Size(1114, 720),
        safePadding: EdgeInsets.zero,
        layoutClass: AppLayoutClass.wide,
        hinge: hinge,
        wideVideo: true,
      );
      expect(wideVideoRect.width, closeTo(hinged.videoFrameSize.width, 0.1));
      expect(wideVideoRect.center.dx, closeTo(hinge.left / 2, 0.1));
      expect(
        wideVideoRect.center.dy,
        closeTo(
          PlayerArtworkLayout.artworkHeaderHeight +
              hinged.topGap +
              hinged.videoFrameSize.height / 2,
          0.1,
        ),
      );
    });

    testWidgets('phone landscape 915x412 (on) fits player, lyrics and queue', (
      tester,
    ) async {
      setViewport(tester, const Size(915, 412));
      await pumpApp(tester, landscapeLayout: true);
      await openPlayer(tester);
      expectWithin(
        tester,
        find.byKey(const Key('player_capsule_scrub_bar')),
        const Size(915, 412),
      );
      expectWithin(
        tester,
        find.byKey(const Key('player_lyrics_toggle_btn')),
        const Size(915, 412),
      );
      expect(tester.takeException(), isNull);

      // 歌詞はキューシート内のページとして全幅に収まる（右ペイン廃止）
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(
        tester.getRect(find.byType(LyricsView)).left,
        lessThan(915 * 5 / 11),
      );
      expectWithin(
        tester,
        find.byKey(const Key('queue_full_mini_bar')),
        const Size(915, 412),
      );
      expect(tester.takeException(), isNull);

      // キューシートのヘッダーと最初の行が画面内に入る
      await tester.tap(find.byKey(const Key('drawer_tab_queue_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('queue_glass_sheet')), findsOneWidget);
      expectWithin(
        tester,
        find.byKey(const Key('drawer_tab_queue_btn')),
        const Size(915, 412),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'phone landscape 915x412 (on) with side safe areas and web volume bar',
      (tester) async {
        setViewport(
          tester,
          const Size(915, 412),
          padding: const FakeViewPadding(left: 48, right: 48),
        );
        FullScreenPlayerScreen.debugOverrideWebVolumeBar = true;
        await pumpApp(tester, landscapeLayout: true);
        await openPlayer(tester);
        expect(find.byKey(const Key('player_web_volume_bar')), findsOneWidget);
        expectWithin(
          tester,
          find.byKey(const Key('player_web_volume_bar')),
          const Size(915, 412),
        );
        expectWithin(
          tester,
          find.byKey(const Key('player_capsule_scrub_bar')),
          const Size(915, 412),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('800x340 (on) scrolls the wide left pane without overflow', (
      tester,
    ) async {
      setViewport(tester, const Size(800, 340));
      await pumpApp(tester, landscapeLayout: true);
      await openPlayer(tester);
      expect(
        find.byKey(const Key('wide_player_left_pane_scroll')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    for (final size in const [Size(412, 915), Size(360, 780)]) {
      testWidgets('portrait ${size.width.toInt()}x${size.height.toInt()} '
          'keeps 3/2 columns and fits the player', (tester) async {
        setViewport(tester, size);
        await pumpApp(tester);
        expect(
          gridColumnsOf(
            tester,
            find
                .descendant(
                  of: find.byKey(const Key('home_speed_dial_section')),
                  matching: find.byType(GridView),
                )
                .first,
          ),
          3,
        );
        await openPlayer(tester);
        expectWithin(
          tester,
          find.byKey(const Key('player_capsule_scrub_bar')),
          size,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('1280x800 (on) widens home/search grids and player', (
      tester,
    ) async {
      setViewport(tester, const Size(1280, 800));
      await pumpApp(tester, landscapeLayout: true);
      expect(
        gridColumnsOf(
          tester,
          find
              .descendant(
                of: find.byKey(const Key('home_speed_dial_section')),
                matching: find.byType(GridView),
              )
              .first,
        ),
        7,
      );
      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester, count: 8);
      expect(
        gridColumnsOf(
          tester,
          find
              .descendant(
                of: find.byKey(const Key('search_category_grid')),
                matching: find.byType(GridView),
              )
              .first,
        ),
        6,
      );
      await tester.tap(find.byKey(const Key('nav_tab_home')));
      await _pumpFrames(tester, count: 8);
      await openPlayer(tester);
      final artRect = tester.getRect(
        find.byKey(const Key('player_artwork_pageview')),
      );
      expect(artRect.height, closeTo(288, 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '1280x800 (off, cannot lock) centers the portrait layout at 600dp',
      (tester) async {
        setViewport(tester, const Size(1280, 800));
        AppLayout.debugOverrideCanLockOrientation = false;
        await pumpApp(tester, landscapeLayout: false);
        final container = tester.getRect(
          find.byKey(const Key('centered_portrait_container')),
        );
        expect(container.width, closeTo(600, 0.5));
        expect(container.center.dx, closeTo(640, 0.5));
        expect(
          gridColumnsOf(
            tester,
            find
                .descendant(
                  of: find.byKey(const Key('home_speed_dial_section')),
                  matching: find.byType(GridView),
                )
                .first,
          ),
          3,
        );
        await openPlayer(tester);
        // 縦レイアウトのまま中央に置かれる（ハンドルは画面中央）
        expect(
          tester
              .getRect(find.byKey(const Key('player_header_drag_handle')))
              .center
              .dx,
          closeTo(640, 1),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('900x450 (off, cannot lock) is rescued to wide', (
      tester,
    ) async {
      setViewport(tester, const Size(900, 450));
      AppLayout.debugOverrideCanLockOrientation = false;
      await pumpApp(tester, landscapeLayout: false);
      expect(
        tester
            .getRect(find.byKey(const Key('centered_portrait_container')))
            .width,
        closeTo(900, 0.5),
      );
      await openPlayer(tester);
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      // wide でも歌詞はキューシート内のページに出る
      expect(find.byType(LyricsView), findsOneWidget);
      expect(
        tester.getRect(find.byType(LyricsView)).left,
        lessThan(900 * 5 / 11),
      );
      expectWithin(
        tester,
        find.byKey(const Key('queue_full_mini_bar')),
        const Size(900, 450),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('portrait/wide switch fade-through closes queue, '
        'keeps lyrics and playback', (tester) async {
      setViewport(tester, const Size(412, 915));
      await pumpApp(tester, landscapeLayout: true);
      await openPlayer(tester);
      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('queue_glass_sheet')), findsOneWidget);

      // 横画面へ回転: フェードスルーで wide になり、キューは閉じる
      tester.view.physicalSize = const Size(915, 412);
      await _pumpFrames(tester, count: 12);
      expect(find.byKey(const Key('queue_glass_sheet')), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FullScreenPlayerScreen)),
      );
      expect(
        container.read(playerControllerProvider).currentTrack?.title,
        'Midnight Velocity',
      );
      expect(tester.takeException(), isNull);

      // 歌詞を開いて縦に戻すとシートは閉じる。
      // peek から開くときは常にキューリスト表示になる
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsOneWidget);
      tester.view.physicalSize = const Size(412, 915);
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('player_queue_peek_bar')), findsOneWidget);
      expect(find.text('次に再生'), findsWidgets);
      await tester.tap(find.byKey(const Key('player_queue_peek_bar')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsNothing);
      expect(find.byKey(const Key('queue_sheet_container')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('vertical hinge keeps player on the left screen, '
        'lyrics sheet overlays full width', (tester) async {
      setViewport(tester, const Size(1350, 900));
      tester.view.displayFeatures = const [
        DisplayFeature(
          bounds: Rect.fromLTWH(660, 0, 30, 900),
          type: DisplayFeatureType.hinge,
          state: DisplayFeatureState.postureFlat,
        ),
      ];
      await pumpApp(tester, landscapeLayout: true);
      await openPlayer(tester);
      // 歌詞オフ: 左画面（0〜660）の中央
      final artRect = tester.getRect(
        find.byKey(const Key('player_artwork_pageview')),
      );
      expect(artRect.center.dx, closeTo(330, 2));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 12);
      expect(find.byType(LyricsView), findsOneWidget);
      // 歌詞はキューシート内のページとして全幅に出る（右ペイン廃止）
      expect(tester.getRect(find.byType(LyricsView)).left, lessThan(690 - 1));
      expect(find.byKey(const Key('queue_full_mini_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('account sheet at 915x412 stays within 600dp', (tester) async {
      setViewport(tester, const Size(915, 412));
      await pumpApp(tester, landscapeLayout: true);
      await tester.tap(find.byKey(const Key('account_avatar_button')).first);
      await _pumpFrames(tester, count: 10);
      final rect = tester.getRect(find.byKey(const Key('settings_top_page')));
      expect(rect.width, lessThanOrEqualTo(600.5));
      expect(rect.center.dx, closeTo(915 / 2, 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'settings switch shows device default and persists the choice',
      (tester) async {
        setViewport(tester, const Size(412, 915));
        AppLayout.debugOverrideDisplayShortSide = 412;
        await pumpApp(tester);
        await tester.tap(find.byKey(const Key('account_avatar_button')).first);
        await _pumpFrames(tester, count: 10);
        await tester.tap(find.byKey(const Key('settings_category_display')));
        await _pumpFrames(tester, count: 10);
        expect(find.text('横画面レイアウト'), findsOneWidget);
        expect(find.textContaining('この端末の初期値: オフ'), findsOneWidget);
        final tile = find.byKey(const Key('settings_landscape_layout_switch'));
        expect(
          tester
              .widget<SwitchListTile>(
                find.descendant(
                  of: tile,
                  matching: find.byType(SwitchListTile),
                ),
              )
              .value,
          isFalse,
        );
        await tester.tap(tile);
        await _pumpFrames(tester, count: 4);
        expect(
          tester
              .widget<SwitchListTile>(
                find.descendant(
                  of: tile,
                  matching: find.byType(SwitchListTile),
                ),
              )
              .value,
          isTrue,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('lyrics_pref_landscape_layout_v1'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'setPreferredOrientations fires on load, toggle and display crossing',
      (tester) async {
        setViewport(tester, const Size(412, 915));
        AppLayout.debugOverrideDisplayShortSide = 412;
        AppLayout.debugOverrideCanLockOrientation = true;
        addTearDown(() => AppLayout.debugOverrideCanLockOrientation = null);
        final calls = <List<String>>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'SystemChrome.setPreferredOrientations') {
                calls.add(
                  (call.arguments as List).map((e) => e.toString()).toList(),
                );
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        // 読み込み完了: 保存値オフ → 縦向きのみ
        await pumpApp(tester, landscapeLayout: false);
        expect(calls, isNotEmpty);
        expect(calls.last, ['DeviceOrientation.portraitUp']);

        // 設定切り替え: オン → 全方向
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen)),
        );
        container
            .read(lyricsSettingsProvider.notifier)
            .setLandscapeLayout(true);
        await _pumpFrames(tester, count: 4);
        expect(calls.last, contains('DeviceOrientation.landscapeLeft'));
        expect(calls.last, contains('DeviceOrientation.portraitUp'));
        final afterToggle = calls.length;

        // ディスプレイ短辺が600dpをまたぐ: 再度呼ばれる
        AppLayout.debugOverrideDisplayShortSide = 800;
        tester.view.physicalSize = const Size(1280, 800);
        await _pumpFrames(tester, count: 4);
        expect(calls.length, greaterThan(afterToggle));
        expect(calls.last, contains('DeviceOrientation.landscapeLeft'));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('プレイヤーの…シートとボタン再配置', () {
    void setViewport(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    _MemoryAuthCredentialStore signedIn() => _MemoryAuthCredentialStore(
      YtmAuthCredentials(
        rawCookie: 'SAPISID=wt',
        sapisid: 'wt',
        savedAt: DateTime.utc(2026, 12, 15),
      ),
    );

    Future<void> openPlayer(WidgetTester tester) async {
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 10);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
    }

    Rect likeRectNear(WidgetTester tester, Rect anchor) {
      final candidates = find.byTooltip('いいね').evaluate().toList();
      expect(candidates, isNotEmpty);
      Rect? best;
      for (final element in candidates) {
        final rect = tester.getRect(find.byWidget(element.widget));
        if (best == null ||
            (rect.center.dy - anchor.center.dy).abs() <
                (best.center.dy - anchor.center.dy).abs()) {
          best = rect;
        }
      }
      return best!;
    }

    testWidgets('右上は…だけ、下部に速度は無く、ダウンロードは中央の並びの左', (tester) async {
      setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: _FakePlaylistApi(),
        ),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);

      // 速度が既定以外でも下部に常時表示しない。
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FullScreenPlayerScreen)),
      );
      await container.read(playbackSpeedProvider.notifier).setSpeed(1.5);
      await _pumpFrames(tester, count: 4);

      expect(find.byKey(const Key('player_more_btn')), findsOneWidget);
      expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);
      expect(find.byKey(const Key('player_speed_btn')), findsNothing);
      expect(find.byKey(const Key('player_lyrics_toggle_btn')), findsOneWidget);
      expect(find.byKey(const Key('player_queue_btn')), findsOneWidget);
      expect(find.byKey(const Key('player_related_btn')), findsOneWidget);

      // ダウンロード／プレイリストに追加／高評価の並びで、右上には無い。
      final downloadRect = tester.getRect(
        find.byKey(const Key('player_download_btn')),
      );
      final playlistRect = tester.getRect(
        find.byKey(const Key('player_add_to_playlist_btn')),
      );
      final likeRect = likeRectNear(tester, downloadRect);
      expect(downloadRect.center.dy, greaterThan(200));
      expect(downloadRect.center.dy, closeTo(playlistRect.center.dy, 1));
      expect(downloadRect.center.dx, lessThan(playlistRect.center.dx));
      expect(playlistRect.center.dx, lessThan(likeRect.center.dx));

      // …シートから再生速度へ（現在値つき、シートは重ならない）。
      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('player_more_sheet')), findsOneWidget);
      expect(
        find.byKey(const Key('player_more_lyrics_settings')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('player_more_playback_speed')),
        findsOneWidget,
      );
      expect(find.text('1.5x'), findsOneWidget);
      await tester.tap(find.byKey(const Key('player_more_playback_speed')));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('player_more_sheet')), findsNothing);
      expect(find.byKey(const Key('playback_speed_sheet')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('playback_speed_sheet')), findsNothing);

      // …シートから歌詞設定へ。
      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester, count: 8);
      await tester.scrollUntilVisible(
        find.byKey(const Key('player_more_lyrics_settings')),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('player_more_sheet')),
          matching: find.byType(Scrollable),
        ),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
      await _pumpFrames(tester, count: 8);
      expect(find.byKey(const Key('player_more_sheet')), findsNothing);
      expect(find.text('歌詞設定'), findsOneWidget);
      expect(find.byKey(const Key('lyrics_offset_slider')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('プレイリスト追加が出ない条件でもダウンロードと高評価は隣り合う', (tester) async {
      setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), playlistApi: _FakePlaylistApi()),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);

      expect(find.byKey(const Key('player_add_to_playlist_btn')), findsNothing);
      final downloadRect = tester.getRect(
        find.byKey(const Key('player_download_btn')),
      );
      final likeRect = likeRectNear(tester, downloadRect);
      expect(downloadRect.center.dx, lessThan(likeRect.center.dx));
      expect(likeRect.left - downloadRect.right, closeTo(0, 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ワイドの中央揃えでもタイトルが中央からずれない', (tester) async {
      setViewport(tester, const Size(1024, 768));
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          authStore: signedIn(),
          playlistApi: _FakePlaylistApi(),
        ),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);

      // 右ボタン群 3 つ（各 40）の合計と左の釣り合い余白が一致する。
      final balanceRect = tester.getRect(
        find.byKey(const Key('player_title_center_balance')),
      );
      expect(balanceRect.width, closeTo(kMinTapTarget * 3, 0.5));
      final downloadRect = tester.getRect(
        find.byKey(const Key('player_download_btn')),
      );
      final playlistRect = tester.getRect(
        find.byKey(const Key('player_add_to_playlist_btn')),
      );
      final likeRect = likeRectNear(tester, downloadRect);
      expect(downloadRect.center.dx, lessThan(playlistRect.center.dx));
      expect(playlistRect.center.dx, lessThan(likeRect.center.dx));

      final titleRect = tester.getRect(
        find.byKey(const Key('player_track_title')),
      );
      final rowCenter = (balanceRect.left + likeRect.right) / 2;
      expect(titleRect.center.dx, closeTo(rowCenter, 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('プレイヤーボタンと…シートにダウンロード待機順序が出る', (tester) async {
      setViewport(tester, const Size(390, 844));
      final blockerGate = Completer<void>();
      await tester.pumpWidget(
        _buildTestApp(
          MockAudioBackend(),
          downloadFetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int received, int total)? onReceiveProgress,
              }) async {
                if (url.contains('blocker_dl')) await blockerGate.future;
                onReceiveProgress?.call(2048, 2048);
                return (
                  bytes: Uint8List.fromList(List<int>.filled(2048, 1)),
                  contentType: 'audio/mp4',
                );
              },
        ),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);

      // 実行中を塞いで、再生中曲を単曲手動で待機させる
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FullScreenPlayerScreen)),
      );
      final dl = container.read(downloadControllerProvider.notifier);
      await dl.downloadTracks([
        const YtmTrack(videoId: 'blocker_dl', title: 'Blocker', artist: 'A'),
      ]);
      await _pumpFrames(tester, count: 4);
      await dl.downloadTrack(
        const YtmTrack(
          videoId: 'wt_song_1',
          title: 'Midnight Velocity',
          artist: 'TestWave',
        ),
      );
      await _pumpFrames(tester, count: 4);

      // ボタンに待機順序バッジと説明文が出る
      final badge = find.byKey(const Key('player_download_queue_position'));
      expect(badge, findsOneWidget);
      expect(
        find.descendant(of: badge, matching: find.text('1')),
        findsOneWidget,
      );
      final button = tester.widget<IconButton>(
        find.byKey(const Key('player_download_btn')),
      );
      expect(button.tooltip, contains('待機中（1番目）'));

      // …シートのダウンロード項目にも同じ状態ラベルが出る
      await tester.tap(find.byKey(const Key('player_more_btn')));
      await _pumpFrames(tester, count: 8);
      await tester.ensureVisible(find.byKey(const Key('lyrics_more_download')));
      await _pumpFrames(tester, count: 4);
      expect(
        find.descendant(
          of: find.byKey(const Key('lyrics_more_download')),
          matching: find.text('待機中（1番目）'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('player_more_sheet_close')));
      await _pumpFrames(tester, count: 8);

      // 実行が進めば待機バッジは消える
      blockerGate.complete();
      await _pumpFrames(tester, count: 40);
      expect(
        find.byKey(const Key('player_download_queue_position')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('再生中画面のボタンはタップ領域44以上で、再生とダウンロードに読み上げ名がある', (tester) async {
      setViewport(tester, const Size(390, 844));
      final backend = MockAudioBackend();
      await tester.pumpWidget(
        _buildTestApp(
          backend,
          authStore: signedIn(),
          playlistApi: _FakePlaylistApi(),
        ),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);

      // U1: 上部（閉じる・…）、タイトル行（ダウンロード・追加・いいね）、
      // 歌詞／次の曲／関連の列
      final player = find.byType(FullScreenPlayerScreen);
      final targets = <String, Finder>{
        'close': find.descendant(of: player, matching: find.byTooltip('閉じる')),
        'more': find.byKey(const Key('player_more_btn')),
        'download': find.byKey(const Key('player_download_btn')),
        'add': find.byKey(const Key('player_add_to_playlist_btn')),
        'like': find.byKey(const Key('player_like_btn')),
        'lyrics': find.byKey(const Key('player_lyrics_toggle_btn')),
        'queue': find.byKey(const Key('player_queue_btn')),
        'related': find.byKey(const Key('player_related_btn')),
      };
      for (final entry in targets.entries) {
        if (entry.key == 'like' && entry.value.evaluate().isEmpty) {
          // いいねはキーなし（タイトル行と上部ミニバーで共有）。
          // ダウンロードと同じ高さにあるものを使う。
          final like = likeRectNear(
            tester,
            tester.getRect(find.byKey(const Key('player_download_btn'))),
          );
          expect(like.width, greaterThanOrEqualTo(kMinTapTarget - 0.5));
          expect(like.height, greaterThanOrEqualTo(kMinTapTarget - 0.5));
          continue;
        }
        expect(entry.value, findsWidgets, reason: entry.key);
        final rect = tester.getRect(entry.value.first);
        expect(
          rect.width,
          greaterThanOrEqualTo(kMinTapTarget - 0.5),
          reason: entry.key,
        );
        expect(
          rect.height,
          greaterThanOrEqualTo(kMinTapTarget - 0.5),
          reason: entry.key,
        );
      }

      // U5: 再生／一時停止は状態に応じた読み上げ名を持つ
      Semantics playPause() => tester.widget<Semantics>(
        find.byKey(const Key('player_play_pause_semantics')).first,
      );
      expect(playPause().properties.label, anyOf('再生', '一時停止', '読み込み中…'));
      final playerState = ProviderScope.containerOf(tester.element(player))
          .read(playerControllerProvider);
      expect(
        playPause().properties.label,
        playerState.isPlaying
            ? '一時停止'
            : (playerState.isLoadingStream ? '読み込み中…' : '再生'),
      );
      // ダウンロードは明示的な読み上げ名（ツールチップと同じ文言）を持ち、
      // 内側の読み上げは除外して二重にしない
      final download = tester.widget<Semantics>(
        find.byKey(const Key('player_download_semantics')),
      );
      expect(download.properties.label, 'オフライン保存（ダウンロード）');
      expect(download.excludeSemantics, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ワイドでプレイリスト追加が無いとき釣り合い余白も狭まる', (tester) async {
      setViewport(tester, const Size(1024, 768));
      await tester.pumpWidget(
        _buildTestApp(MockAudioBackend(), playlistApi: _FakePlaylistApi()),
      );
      await _pumpFrames(tester);
      await openPlayer(tester);

      expect(find.byKey(const Key('player_add_to_playlist_btn')), findsNothing);
      final balanceRect = tester.getRect(
        find.byKey(const Key('player_title_center_balance')),
      );
      expect(balanceRect.width, closeTo(kMinTapTarget * 2, 0.5));
      final downloadRect = tester.getRect(
        find.byKey(const Key('player_download_btn')),
      );
      final likeRect = likeRectNear(tester, downloadRect);
      final titleRect = tester.getRect(
        find.byKey(const Key('player_track_title')),
      );
      final rowCenter = (balanceRect.left + likeRect.right) / 2;
      expect(titleRect.center.dx, closeTo(rowCenter, 1));
      expect(tester.takeException(), isNull);
    });
  });

  group('Artwork swipe into autoplay (#136)', () {
    void setPhoneViewport(WidgetTester tester) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    ProviderContainer containerOf(WidgetTester tester) =>
        ProviderScope.containerOf(
          tester.element(find.byType(FullScreenPlayerScreen)),
        );

    PageController artworkControllerOf(WidgetTester tester) {
      final pv = tester.widget<PageView>(
        find.byKey(const Key('player_artwork_pageview')),
      );
      return pv.controller!;
    }

    testWidgets(
      'single-track queue reveals waiting autoplay artwork, advances on swipe, syncs queue & mini-player, and keeps previous unchanged',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final backend = MockAudioBackend();
        await tester.pumpWidget(_buildTestApp(backend, ytmClient: client));
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final container = containerOf(tester);
        var state = container.read(playerControllerProvider);
        expect(state.queue.map((t) => t.videoId), ['sw_song_1']);
        expect(state.autoplayTracks.map((t) => t.videoId), [
          'sw_auto_1',
          'sw_auto_2',
          'sw_auto_3',
        ]);

        final pager = find.byKey(const Key('player_artwork_pageview'));

        // A6: Previous swipe at index 0 with no previous track does not change track.
        await tester.fling(pager, const Offset(260, 0), 900);
        await _pumpFrames(tester, count: 10);
        state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_song_1');
        expect(artworkControllerOf(tester).page, closeTo(0.0, 0.01));

        // A3: Mid-drag toward next reveals the first waiting autoplay track's artwork
        // without changing tracks until released past threshold.
        final center = tester.getCenter(pager);
        final drag = await tester.startGesture(center);
        await drag.moveBy(const Offset(-24, 0));
        await tester.pump();
        await drag.moveBy(const Offset(-160, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(artworkControllerOf(tester).page, greaterThan(0.1));
        final revealedAutoArt = find.descendant(
          of: pager,
          matching: find.byWidgetPredicate(
            (w) =>
                w is YtmArtwork &&
                w.artworkUrl == _SwipeAutoplayYtmClient.auto1.artworkUrl,
          ),
        );
        expect(revealedAutoArt, findsOneWidget);
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'sw_song_1',
        );
        await drag.moveBy(const Offset(184, 0));
        await drag.up();
        await _pumpFrames(tester, count: 10);
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'sw_song_1',
        );

        // A1: Swiping next advances to first waiting autoplay track.
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 12);
        state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_auto_1');
        expect(state.queue.map((t) => t.videoId), ['sw_song_1', 'sw_auto_1']);
        expect(state.autoplayTracks.map((t) => t.videoId), [
          'sw_auto_2',
          'sw_auto_3',
        ]);
        expect(artworkControllerOf(tester).page?.round(), 1);

        // A5: Further next swipe continues into the next waiting autoplay track.
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 12);
        state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_auto_2');
        expect(state.queue.map((t) => t.videoId), [
          'sw_song_1',
          'sw_auto_1',
          'sw_auto_2',
        ]);
        expect(state.autoplayTracks.map((t) => t.videoId), ['sw_auto_3']);
        expect(artworkControllerOf(tester).page?.round(), 2);

        // A5: Queue sheet reflects promoted tracks and remaining waiting autoplay track.
        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 10);
        expect(
          find.byKey(const ValueKey<String>('queue_autoplay_item_0')),
          findsOneWidget,
        );
        expect(find.text(_SwipeAutoplayYtmClient.auto3.title), findsWidgets);
        await tester.fling(
          find.byKey(const Key('drawer_tab_queue_btn')),
          const Offset(0, 320),
          900,
        );
        await _pumpFrames(tester, count: 10);

        // A5: Collapsing full-screen player shows synced promoted track in MiniPlayer.
        await tester.tap(find.byTooltip('閉じる'));
        await _pumpFrames(tester, count: 10);
        expect(find.byType(MiniPlayer), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.text(_SwipeAutoplayYtmClient.auto2.title),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tail of multi-track queue swipes into first waiting autoplay track',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final backend = MockAudioBackend();
        await tester.pumpWidget(_buildTestApp(backend, ytmClient: client));
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 10);

        final container = containerOf(tester);
        await container.read(playerControllerProvider.notifier).playQueue(
          const [_SwipeAutoplayYtmClient.song1, _SwipeAutoplayYtmClient.song2],
          initialIndex: 1,
        );
        await _pumpFrames(tester, count: 12);

        var state = container.read(playerControllerProvider);
        expect(state.queue.map((t) => t.videoId), ['sw_song_1', 'sw_song_2']);
        expect(state.currentIndex, 1);
        expect(state.autoplayTracks.first.videoId, 'sw_auto_1');

        final pager = find.byKey(const Key('player_artwork_pageview'));
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 12);

        state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_auto_1');
        expect(state.queue.map((t) => t.videoId), [
          'sw_song_1',
          'sw_song_2',
          'sw_auto_1',
        ]);
        expect(state.currentIndex, 2);
        expect(artworkControllerOf(tester).page?.round(), 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'below-threshold short swipe settles back without changing tracks or consuming autoplay',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final backend = MockAudioBackend();
        await tester.pumpWidget(_buildTestApp(backend, ytmClient: client));
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final pager = find.byKey(const Key('player_artwork_pageview'));
        final center = tester.getCenter(pager);
        final drag = await tester.startGesture(center);
        await drag.moveBy(const Offset(-60, 0));
        await tester.pump(const Duration(milliseconds: 50));
        await drag.up();
        await _pumpFrames(tester, count: 12);

        final state = containerOf(tester).read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_song_1');
        expect(state.queue.map((t) => t.videoId), ['sw_song_1']);
        expect(state.autoplayTracks.map((t) => t.videoId), [
          'sw_auto_1',
          'sw_auto_2',
          'sw_auto_3',
        ]);
        expect(artworkControllerOf(tester).page, closeTo(0.0, 0.01));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'autoplay off, repeat on, and shuffle on keep artwork swipe unchanged without autoplay page',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final backend = MockAudioBackend();
        await tester.pumpWidget(_buildTestApp(backend, ytmClient: client));
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final container = containerOf(tester);
        final controller = container.read(playerControllerProvider.notifier);
        final pager = find.byKey(const Key('player_artwork_pageview'));

        // Repeat on -> no autoplay page.
        controller.cycleRepeatMode();
        await _pumpFrames(tester, count: 10);
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 10);
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'sw_song_1',
        );
        expect(artworkControllerOf(tester).page, closeTo(0.0, 0.01));

        // Reset repeat to off, enable shuffle -> no autoplay page.
        controller.cycleRepeatMode(); // one
        controller.cycleRepeatMode(); // off
        controller.toggleShuffle();
        await _pumpFrames(tester, count: 10);
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 10);
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'sw_song_1',
        );
        expect(artworkControllerOf(tester).page, closeTo(0.0, 0.01));

        // Disable shuffle, turn autoplay off -> no autoplay page.
        controller.toggleShuffle();
        await container.read(autoplayProvider.notifier).setEnabled(false);
        await _pumpFrames(tester, count: 10);
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 10);
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'sw_song_1',
        );
        expect(artworkControllerOf(tester).page, closeTo(0.0, 0.01));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'in-flight autoplay fetch exposes no next page until arrival and does not stick or offset',
      (tester) async {
        setPhoneViewport(tester);
        final fetchCompleter = Completer<YtmWatchNextResult>();
        final client = _SwipeAutoplayYtmClient(
          autoplayCompleter: fetchCompleter,
        );
        final backend = MockAudioBackend();
        await tester.pumpWidget(_buildTestApp(backend, ytmClient: client));
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final container = containerOf(tester);
        final controller = container.read(playerControllerProvider.notifier);
        // Next button is eligible while fetch is in flight, but artwork pager has no page yet.
        expect(controller.canSkipToNextTrack, isTrue);
        expect(
          container.read(playerControllerProvider).autoplayTracks,
          isEmpty,
        );

        final pager = find.byKey(const Key('player_artwork_pageview'));
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 12);
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'sw_song_1',
        );
        expect(artworkControllerOf(tester).page, closeTo(0.0, 0.01));

        // Once the fetch completes, the next page appears and swiping advances to auto1.
        client.autoplayCompleter = null;
        fetchCompleter.complete(
          const YtmWatchNextResult(
            queue: [
              _SwipeAutoplayYtmClient.song1,
              _SwipeAutoplayYtmClient.auto1,
              _SwipeAutoplayYtmClient.auto2,
            ],
          ),
        );
        await _pumpFrames(tester, count: 12);
        expect(
          container.read(playerControllerProvider).autoplayTracks.first.videoId,
          'sw_auto_1',
        );

        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 12);
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'sw_auto_1',
        );
        expect(artworkControllerOf(tester).page?.round(), 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reverse swipe during pending getRecord cancels autoplay promotion and returns to origin',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final store = _GatedWidgetOfflineMediaStore();
        final backend = MockAudioBackend();
        await tester.pumpWidget(
          _buildTestApp(backend, ytmClient: client, offlineStore: store),
        );
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final gate = Completer<void>();
        store.getRecordGates['sw_auto_1'] = gate;

        final pager = find.byKey(const Key('player_artwork_pageview'));
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 8);

        // Still awaiting getRecord for auto1; swipe back to page 0.
        await tester.fling(pager, const Offset(260, 0), 900);
        await _pumpFrames(tester, count: 8);
        gate.complete();
        await _pumpFrames(tester, count: 12);

        final state = containerOf(tester).read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_song_1');
        expect(state.queue.map((t) => t.videoId), ['sw_song_1']);
        expect(state.autoplayTracks.first.videoId, 'sw_auto_1');
        expect(artworkControllerOf(tester).page?.round(), 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'external playback action during pending swipe promotion is not rewound by superseded commit',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final store = _GatedWidgetOfflineMediaStore();
        final backend = MockAudioBackend();
        await tester.pumpWidget(
          _buildTestApp(backend, ytmClient: client, offlineStore: store),
        );
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final container = containerOf(tester);
        final controller = container.read(playerControllerProvider.notifier);

        final gate = Completer<void>();
        store.getRecordGates['sw_auto_1'] = gate;

        final pager = find.byKey(const Key('player_artwork_pageview'));
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 8);

        // External action switches to a 2-track queue at index 1 while auto1 is pending.
        await controller.playQueue(const [
          _SwipeAutoplayYtmClient.song1,
          _SwipeAutoplayYtmClient.song2,
          _SwipeAutoplayYtmClient.auto3,
        ], initialIndex: 2);
        await _pumpFrames(tester, count: 8);

        // Completing the superseded getRecord must not rewind the page.
        gate.complete();
        await _pumpFrames(tester, count: 12);

        final state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_auto_3');
        expect(state.currentIndex, 2);
        expect(artworkControllerOf(tester).page?.round(), 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'becoming ineligible mid-drag snaps back to currentIndex without promoting autoplay',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final backend = MockAudioBackend();
        await tester.pumpWidget(_buildTestApp(backend, ytmClient: client));
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final container = containerOf(tester);
        final pager = find.byKey(const Key('player_artwork_pageview'));
        final center = tester.getCenter(pager);
        final drag = await tester.startGesture(center);
        await drag.moveBy(const Offset(-220, 0));
        await tester.pump(const Duration(milliseconds: 50));

        // Disable autoplay mid-drag before releasing pointer.
        await container.read(autoplayProvider.notifier).setEnabled(false);
        await tester.pump();
        await drag.up();
        await _pumpFrames(tester, count: 12);

        final state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_song_1');
        expect(state.queue.map((t) => t.videoId), ['sw_song_1']);
        expect(artworkControllerOf(tester).page, closeTo(0.0, 0.01));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'swiping into an autoplay track that was added to queue recovers PageController to currentIndex without drift',
      (tester) async {
        setPhoneViewport(tester);
        final client = _SwipeAutoplayYtmClient();
        final store = _GatedWidgetOfflineMediaStore();
        final backend = MockAudioBackend();
        await tester.pumpWidget(
          _buildTestApp(backend, ytmClient: client, offlineStore: store),
        );
        await _pumpFrames(tester);

        await tester.tap(find.text(_SwipeAutoplayYtmClient.song1.title).first);
        await _pumpFrames(tester, count: 12);

        final container = containerOf(tester);
        final controller = container.read(playerControllerProvider.notifier);

        // Move to a 2-track queue [song1, song2] at index 1 with auto1 waiting,
        // then gate auto1 getRecord and enqueue auto1 before getRecord completes
        // so promoted queue stays length 3 and currentIndex matches cleanly,
        // and verify single-track queue + duplicate enqueue recovers page index.
        final gate = Completer<void>();
        store.getRecordGates['sw_auto_1'] = gate;

        final pager = find.byKey(const Key('player_artwork_pageview'));
        await tester.fling(pager, const Offset(-260, 0), 900);
        await _pumpFrames(tester, count: 8);

        // Insert auto1 into queue while getRecord is still pending.
        controller.addToQueue(_SwipeAutoplayYtmClient.auto1);
        gate.complete();
        await _pumpFrames(tester, count: 12);

        final state = container.read(playerControllerProvider);
        expect(state.currentTrack?.videoId, 'sw_auto_1');
        expect(state.queue.map((t) => t.videoId), ['sw_song_1', 'sw_auto_1']);
        expect(state.currentIndex, 1);
        expect(artworkControllerOf(tester).page?.round(), 1);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Main-player like count under heart (#155)', () {
    void setViewport(WidgetTester tester, Size size, {double textScale = 1.0}) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
    }

    Future<void> openPlayerFor(WidgetTester tester, YtmTrack track) async {
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Navigator).first),
      );
      unawaited(
        container
            .read(playerControllerProvider.notifier)
            .playTrack(track, queue: [track]),
      );
      await _pumpFrames(tester, count: 12);
      container.read(playerOverlayControllerProvider).expand(showLyrics: false);
      await _pumpFrames(tester, count: 16);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
    }

    testWidgets(
      'displays compact count under main-player heart with semantics, updates ±1 on toggle, and hides on queue mini bar & mini player',
      (tester) async {
        setViewport(tester, const Size(390, 844));
        final client = _LikeCountWidgetYtmClient(
          counts: {'wt_like_1': 999, 'wt_like_0': 0},
        );
        const trackWithCount = YtmTrack(
          videoId: 'wt_like_1',
          title: 'Starlight',
          artist: 'Solo Artist',
          album: 'Real Album',
          durationSeconds: 180,
        );
        await tester.pumpWidget(
          _buildTestApp(MockAudioBackend(), ytmClient: client),
        );
        await _pumpFrames(tester);
        await openPlayerFor(tester, trackWithCount);

        // Count appears under main-player heart, formatted as plain "999".
        expect(find.byKey(const Key('player_like_count')), findsOneWidget);
        expect(find.text('999'), findsOneWidget);

        // Tap target stays >= 44pt.
        final heartRect = tester.getRect(
          find.byKey(const Key('player_like_btn')),
        );
        expect(heartRect.width, greaterThanOrEqualTo(kMinTapTarget - 0.5));
        expect(heartRect.height, greaterThanOrEqualTo(kMinTapTarget - 0.5));

        // Semantics announces as like count, not bare number or artist line.
        final sem = tester.widget<Semantics>(
          find.byKey(const Key('player_like_count_semantics')),
        );
        expect(sem.properties.label, 'いいね 999 件');
        expect(sem.excludeSemantics, isTrue);
        final artistLine = tester.widget<RichText>(
          find.descendant(
            of: find.byKey(const Key('player_artist_album_line')),
            matching: find.byType(RichText),
          ),
        );
        expect(artistLine.text.toPlainText(), 'Solo Artist • Real Album');

        // Tapping heart increments 999 -> 1000 ("1K") immediately.
        await tester.tap(find.byKey(const Key('player_like_btn')));
        await _pumpFrames(tester, count: 6);
        expect(find.text('1K'), findsOneWidget);
        expect(
          tester
              .widget<Semantics>(
                find.byKey(const Key('player_like_count_semantics')),
              )
              .properties
              .label,
          'いいね 1000 件',
        );

        // Open queue sheet fully -> QueueMiniBar heart shows NO count.
        await tester.tap(find.byKey(const Key('player_queue_btn')));
        await _pumpFrames(tester, count: 16);
        final queueMiniBar = find.byKey(const Key('queue_full_mini_bar'));
        if (queueMiniBar.evaluate().isNotEmpty) {
          expect(
            find.descendant(
              of: queueMiniBar,
              matching: find.byKey(const Key('player_like_count')),
            ),
            findsNothing,
          );
        }

        // Collapse full-screen player -> MiniPlayer shows NO count.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(Navigator).first),
        );
        container.read(playerOverlayControllerProvider).collapse();
        await _pumpFrames(tester, count: 16);
        expect(find.byType(MiniPlayer), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.byKey(const Key('player_like_count')),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reserves identical space under heart (same slot height and wide title centering) with and without count',
      (tester) async {
        setViewport(tester, const Size(1024, 768));
        final client = _LikeCountWidgetYtmClient(
          counts: {'wt_has_count': 5142600, 'wt_no_count': 0},
        );
        await tester.pumpWidget(
          _buildTestApp(MockAudioBackend(), ytmClient: client),
        );
        await _pumpFrames(tester);

        const withCount = YtmTrack(
          videoId: 'wt_has_count',
          title: 'Same Title',
          artist: 'Same Artist',
        );
        const withoutCount = YtmTrack(
          videoId: 'wt_no_count',
          title: 'Same Title',
          artist: 'Same Artist',
        );

        await openPlayerFor(tester, withCount);
        expect(find.byKey(const Key('player_like_count')), findsOneWidget);
        expect(find.text('5.1M'), findsOneWidget);
        final slotWith = tester.getRect(
          find.byKey(const Key('player_like_slot')),
        );
        final titleWith = tester.getRect(
          find.byKey(const Key('player_track_title')),
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(Navigator).first),
        );
        unawaited(
          container
              .read(playerControllerProvider.notifier)
              .playTrack(withoutCount, queue: [withoutCount]),
        );
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('player_like_count')), findsNothing);
        final slotWithout = tester.getRect(
          find.byKey(const Key('player_like_slot')),
        );
        final titleWithout = tester.getRect(
          find.byKey(const Key('player_track_title')),
        );

        expect(slotWith.height, closeTo(slotWithout.height, 0.5));
        expect(slotWith.width, closeTo(slotWithout.width, 0.5));
        expect(titleWith.center.dx, closeTo(titleWithout.center.dx, 0.5));
        expect(titleWith.top, closeTo(titleWithout.top, 0.5));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'no overflow with large like count (999.9M) in landscape 915x412',
      (tester) async {
        setViewport(tester, const Size(915, 412));
        final client = _LikeCountWidgetYtmClient(counts: {'wt_big': 999949999});
        await tester.pumpWidget(
          _buildTestApp(MockAudioBackend(), ytmClient: client),
        );
        await _pumpFrames(tester);
        await openPlayerFor(
          tester,
          const YtmTrack(
            videoId: 'wt_big',
            title: 'Very Long Song Title For Overflow Check',
            artist: 'Artist Name',
          ),
        );
        expect(find.text('999.9M'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    for (final locale in const [Locale('ja'), Locale('ar')]) {
      testWidgets(
        'no overflow with 999.9M count in narrow 360pt + textScale 1.3 (${locale.languageCode})',
        (tester) async {
          setViewport(tester, const Size(360, 740));
          final client = _LikeCountWidgetYtmClient(
            counts: {'wt_big': 999949999},
          );
          final backend = MockAudioBackend();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                ytmInnerTubeClientProvider.overrideWithValue(client),
                audioBackendProvider.overrideWithValue(backend),
                offlineMediaStoreProvider.overrideWithValue(
                  InMemoryOfflineMediaStore(),
                ),
                lyricsRepositoryProvider.overrideWithValue(
                  LyricsRepository(providers: const []),
                ),
              ],
              child: MaterialApp(
                locale: locale,
                localizationsDelegates: kAppLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.3)),
                  child: child!,
                ),
                home: const Scaffold(
                  body: FullScreenPlayerScreen(overlayProgress: 1.0),
                ),
              ),
            ),
          );
          await _pumpFrames(tester);
          final container = ProviderScope.containerOf(
            tester.element(find.byType(FullScreenPlayerScreen)),
          );
          const track = YtmTrack(
            videoId: 'wt_big',
            title: 'Very Long Song Title For Narrow Scale Check',
            artist: 'Artist Name',
          );
          unawaited(
            container
                .read(playerControllerProvider.notifier)
                .playTrack(track, queue: [track]),
          );
          await _pumpFrames(tester, count: 16);
          expect(find.text('999.9M'), findsOneWidget);
          expect(
            find.byKey(const Key('player_like_count_semantics')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Android 戻る操作の 1 段階戻り（#309）', () {
    Future<void> pumpPhoneApp(
      WidgetTester tester, {
      MockAudioBackend? backend,
      YtmApiClient? ytmClient,
      Size size = const Size(390, 844),
      bool resumeLifecycleBeforePump = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      if (resumeLifecycleBeforePump) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpWidget(
        _buildTestApp(
          backend ?? MockAudioBackend(),
          ytmClient: ytmClient ?? _RefsYtmClient(),
        ),
      );
      await _pumpFrames(tester, count: 8);
    }

    ProviderContainer containerOf(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(Navigator).first));

    String currentRoutePath(WidgetTester tester) =>
        containerOf(tester)
            .read(appRouterProvider)
            .routerDelegate
            .currentConfiguration
            .last
            .matchedLocation;

    testWidgets('プレイヤーの歌詞・キュー・おすすめシート展開中に戻るとシートだけ閉じ、2 回目で格納される', (
      tester,
    ) async {
      await pumpPhoneApp(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 14);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

      // 1. 歌詞シート
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 14);
      expect(find.byType(LyricsView), findsOneWidget);

      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byType(LyricsView), findsNothing);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

      // 2. キューシート
      await tester.tap(find.byKey(const Key('player_queue_btn')));
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('drawer_tab_queue_btn')), findsOneWidget);

      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('drawer_tab_queue_btn')), findsNothing);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

      // 3. おすすめシート
      await tester.tap(find.byKey(const Key('player_related_btn')));
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('drawer_tab_related_btn')), findsOneWidget);

      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('drawer_tab_related_btn')), findsNothing);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);

      // 4. シート閉じた状態での戻りでミニプレイヤーへ格納される
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byType(FullScreenPlayerScreen), findsNothing);
      expect(find.byKey(const ValueKey('overlay_mini_player')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('プレイヤー展開アニメーション前半の戻りは裏のタブではなくプレイヤーを格納する', (tester) async {
      await pumpPhoneApp(tester);
      // 曲を再生して格納し、ライブラリタブへ移動
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 14);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      await tester.tap(find.byKey(const Key('nav_tab_library')));
      await _pumpFrames(tester, count: 10);
      expect(currentRoutePath(tester), '/library');

      // プレイヤー展開を開始し、前半（progress <= 0.5）で戻る
      final overlay = containerOf(tester).read(playerOverlayControllerProvider);
      overlay.expand();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(overlay.progress, greaterThan(0.0));
      expect(overlay.progress, lessThanOrEqualTo(0.5));

      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byType(FullScreenPlayerScreen), findsNothing);
      expect(currentRoutePath(tester), '/library');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('プレイヤー格納途中の 2 回目の戻りは飲み込まれずサブ画面・非ホームタブへ進む', (tester) async {
      await pumpPhoneApp(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 14);
      await _tapArtistAlbumLink(tester, 'Guest');
      await _pumpFrames(tester, count: 14);
      expect(currentRoutePath(tester), '/artist');

      // サブ画面上でプレイヤーを再展開
      final overlay = containerOf(tester).read(playerOverlayControllerProvider);
      overlay.expand();
      await _pumpFrames(tester, count: 14);
      expect(overlay.progress, closeTo(1.0, 0.01));

      // 1 回目の戻りで格納開始（短い pump でまだ progress > 0.5）
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(overlay.progress, greaterThan(0.5));

      // 2 回目の戻りはプレイヤーに飲み込まれず /artist を閉じる
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('artist_name')), findsNothing);
      expect(currentRoutePath(tester), '/home');

      // ライブラリタブ上でも同様に格納途中の 2 回目でホームへ戻る
      await tester.tap(find.byKey(const Key('nav_tab_library')));
      await _pumpFrames(tester, count: 10);
      expect(currentRoutePath(tester), '/library');
      overlay.expand();
      await _pumpFrames(tester, count: 14);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(overlay.progress, greaterThan(0.5));
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(currentRoutePath(tester), '/home');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('プレイヤー展開中のルートモーダル（歌詞設定）はプレイヤーより優先して閉じる', (tester) async {
      await pumpPhoneApp(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 14);
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 14);
      await tester.tap(find.byKey(const Key('lyrics_more_btn')));
      await _pumpFrames(tester, count: 8);
      await tester.ensureVisible(
        find.byKey(const Key('player_more_lyrics_settings')),
      );
      await _pumpFrames(tester, count: 4);
      await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
      await _pumpFrames(tester, count: 12);
      expect(
        find.byKey(const Key('lyrics_settings_sheet_page')),
        findsOneWidget,
      );

      // 1 回目: ルートモーダル（歌詞設定シート）だけが閉じる
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('lyrics_settings_sheet_page')), findsNothing);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('サブ画面上で全画面プレイヤー＋歌詞シートを開くとシート→プレイヤー→サブ画面の順に 1 段ずつ戻る', (
      tester,
    ) async {
      await pumpPhoneApp(tester);
      await tester.tap(find.text('Midnight Velocity').first);
      await _pumpFrames(tester, count: 14);
      await _tapArtistAlbumLink(tester, 'Guest');
      await _pumpFrames(tester, count: 14);
      expect(currentRoutePath(tester), '/artist');
      expect(find.byKey(const Key('artist_name')), findsOneWidget);

      // サブ画面上のミニプレイヤーから全画面プレイヤー＋歌詞シートを開く
      containerOf(tester).read(playerOverlayControllerProvider).expand();
      await _pumpFrames(tester, count: 14);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
      await _pumpFrames(tester, count: 14);
      expect(find.byType(LyricsView), findsOneWidget);

      // 1 回目: 歌詞シートだけが閉じる（プレイヤー・サブ画面は残る）
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byType(LyricsView), findsNothing);
      expect(find.byType(FullScreenPlayerScreen), findsOneWidget);
      expect(currentRoutePath(tester), '/artist');

      // 2 回目: 全画面プレイヤーだけが格納される（/artist は残る）
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byType(FullScreenPlayerScreen), findsNothing);
      expect(currentRoutePath(tester), '/artist');
      expect(find.byKey(const Key('artist_name')), findsOneWidget);

      // 3 回目: サブ画面（/artist）を閉じてホームへ戻る
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(find.byKey(const Key('artist_name')), findsNothing);
      expect(currentRoutePath(tester), '/home');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('検索結果・入力途中からは検索スタートページへ戻り、スタートページからはホームへ戻る', (tester) async {
      await pumpPhoneApp(tester);
      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester, count: 10);
      expect(currentRoutePath(tester), '/search');

      // 1. 入力途中（検索未実行・showBack == true）→ 戻るでクリア＆スタートページへ
      await tester.tap(find.byType(TextField));
      await _pumpFrames(tester, count: 4);
      await tester.enterText(find.byType(TextField), 'synth');
      await _pumpFrames(tester, count: 4);
      expect(find.byKey(const Key('search_back_button')), findsOneWidget);

      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 8);
      expect(currentRoutePath(tester), '/search');
      expect(find.byKey(const Key('search_back_button')), findsNothing);

      // 2. 検索結果表示中 → 戻るで検索スタートページへ
      await tester.enterText(find.byType(TextField), 'velocity');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('search_back_button')), findsOneWidget);
      expect(find.text('Midnight Velocity'), findsWidgets);

      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 8);
      expect(currentRoutePath(tester), '/search');
      expect(find.byKey(const Key('search_back_button')), findsNothing);

      // 3. 検索スタートページ → 戻るでホームへ
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 10);
      expect(currentRoutePath(tester), '/home');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('検索結果を表示したまま他タブへ移っても裏の検索状態は誤発火せず、ライブラリからはホームへ戻る', (
      tester,
    ) async {
      await pumpPhoneApp(tester);
      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester, count: 10);
      await tester.enterText(find.byType(TextField), 'velocity');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('search_back_button')), findsOneWidget);

      // ライブラリタブへ移動 → 戻ると裏の検索を触らずホームへ戻る
      await tester.tap(find.byKey(const Key('nav_tab_library')));
      await _pumpFrames(tester, count: 10);
      expect(currentRoutePath(tester), '/library');

      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 10);
      expect(currentRoutePath(tester), '/home');

      // 検索タブへ戻すと元の検索結果が残っている（裏でクリアされていない）
      await tester.tap(find.byKey(const Key('nav_tab_search')));
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(const Key('search_back_button')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('ステーション画面は 16:9 展開中なら縦表示へ、通常表示ならホームへ戻り再生を継続する', (tester) async {
      final backend = MockAudioBackend();
      await pumpPhoneApp(
        tester,
        backend: backend,
        ytmClient: _StationYtmClient(),
      );
      GoRouter.of(tester.element(find.byType(HomeScreen))).go('/station');
      await _pumpFrames(tester, count: 14);
      expect(currentRoutePath(tester), '/station');
      expect(
        containerOf(tester).read(stationControllerProvider).isActive,
        isTrue,
      );

      // 16:9 展開（概要パネル）へ入る
      await tester.tap(find.byKey(const Key('station_rail_description_btn')));
      await _pumpFrames(tester, count: 14);
      expect(
        find.byKey(const Key('station_expanded_video_frame')),
        findsOneWidget,
      );

      // 1 回目の戻り: 縦表示へ戻る（ステーション画面のまま）
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(
        find.byKey(const Key('station_expanded_video_frame')),
        findsNothing,
      );
      expect(currentRoutePath(tester), '/station');

      // 2 回目の戻り: ホームへ戻り、ステーションはミニプレイヤーで再生継続
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester, count: 14);
      expect(currentRoutePath(tester), '/home');
      expect(
        containerOf(tester).read(stationControllerProvider).isActive,
        isTrue,
      );
      expect(
        find.byKey(const ValueKey('overlay_station_mini_player')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets(
      '予測型バック通知 SystemNavigator.setFrameworkHandlesBack が全 4 経路で正しい',
      (tester) async {
        final handlesBackHistory = <bool>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
              handlesBackHistory.add(call.arguments as bool);
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        await pumpPhoneApp(tester, resumeLifecycleBeforePump: true);

        // 経路 4: ホーム画面で何も開いていない状態 → false
        expect(handlesBackHistory, isNotEmpty);
        expect(handlesBackHistory.last, isFalse);

        // 曲を再生して格納しておく
        await tester.tap(find.text('Midnight Velocity').first);
        await _pumpFrames(tester, count: 14);
        expect(handlesBackHistory.last, isTrue);
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester, count: 14);
        expect(handlesBackHistory.last, isFalse);

        // 経路 1: 非ホームタブ（ライブラリ）でプレイヤー展開 → 格納後も true を維持
        await tester.tap(find.byKey(const Key('nav_tab_library')));
        await _pumpFrames(tester, count: 10);
        expect(handlesBackHistory.last, isTrue);

        final overlay = containerOf(tester)
            .read(playerOverlayControllerProvider);
        overlay.expand();
        await _pumpFrames(tester, count: 14);
        expect(handlesBackHistory.last, isTrue);

        await tester.binding.handlePopRoute();
        await _pumpFrames(tester, count: 14);
        expect(find.byType(FullScreenPlayerScreen), findsNothing);
        expect(currentRoutePath(tester), '/library');
        expect(handlesBackHistory.last, isTrue);

        // 経路 2: 非ホームタブでルートモーダル（設定シート）開閉後も true を維持
        final rootContext = containerOf(tester)
            .read(rootNavigatorKeyProvider)
            .currentContext!;
        unawaited(showAccountSheet(rootContext, openSettings: true));
        await _pumpFrames(tester, count: 14);
        expect(handlesBackHistory.last, isTrue);

        await tester.binding.handlePopRoute();
        await _pumpFrames(tester, count: 14);
        expect(currentRoutePath(tester), '/library');
        expect(handlesBackHistory.last, isTrue);

        // 経路 3: サブ画面（/artist）上でプレイヤー展開 → 格納後も true を維持
        overlay.expand();
        await _pumpFrames(tester, count: 14);
        await _tapArtistAlbumLink(tester, 'Guest');
        await _pumpFrames(tester, count: 14);
        expect(currentRoutePath(tester), '/artist');
        expect(handlesBackHistory.last, isTrue);

        overlay.expand();
        await _pumpFrames(tester, count: 14);
        expect(handlesBackHistory.last, isTrue);

        await tester.binding.handlePopRoute();
        await _pumpFrames(tester, count: 14);
        expect(find.byType(FullScreenPlayerScreen), findsNothing);
        expect(currentRoutePath(tester), '/artist');
        expect(handlesBackHistory.last, isTrue);

        // サブ画面 → ライブラリ → ホームと戻ると最終値が false に戻る
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester, count: 14);
        expect(currentRoutePath(tester), '/library');
        expect(handlesBackHistory.last, isTrue);

        await tester.binding.handlePopRoute();
        await _pumpFrames(tester, count: 14);
        expect(currentRoutePath(tester), '/home');
        expect(handlesBackHistory.last, isFalse);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  });
}

class _DelayedAuthCredentialStore implements AuthCredentialStore {
  _DelayedAuthCredentialStore({required this.creds, required this.delay});

  YtmAuthCredentials? creds;
  final Duration delay;

  @override
  Future<YtmAuthCredentials?> load() async {
    await Future<void>.delayed(delay);
    return creds;
  }

  @override
  Future<void> save(YtmAuthCredentials credentials) async {
    creds = credentials;
  }

  @override
  Future<void> clear() async {
    creds = null;
  }
}

const _refsSong1 = YtmTrack(
  videoId: 'wt_song_1',
  title: 'Midnight Velocity',
  artist: 'TestWave、Guest',
  album: 'SynthEP',
  durationSeconds: 190,
  artists: [
    YtmArtistRef(name: 'TestWave', browseId: 'UCtestwave'),
    YtmArtistRef(name: 'Guest', browseId: 'UCguest'),
  ],
  albumBrowseId: 'MPREb_synth',
);

class _RefsYtmClient extends _WidgetTestYtmClient {
  final List<String> artistCalls = [];

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async => const [
    YtmShelf(
      title: 'クイックピック',
      items: [_WidgetTestYtmClient._song1, _WidgetTestYtmClient._song2],
    ),
    YtmShelf(
      title: 'おすすめのアーティスト',
      items: [
        YtmTrack(
          videoId: '',
          title: 'Card Artist',
          artist: '',
          browseId: 'UCcard',
          itemType: YtmItemType.artist,
        ),
      ],
    ),
  ];

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(
    queue: [_refsSong1, _WidgetTestYtmClient._song2],
    lyricsBrowseId: 'MPLYt_wt',
    relatedBrowseId: 'MPTRt_wt',
  );

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => Stream.value(
    const YtmCollectionPage(
      header: YtmCollectionHeader(
        title: 'SynthEP',
        subtitle: 'アルバム • 2024',
        secondSubtitle: '2 曲 • 7 分',
        artists: [YtmArtistRef(name: 'TestWave', browseId: 'UCtestwave')],
      ),
      items: [_refsSong1, _WidgetTestYtmClient._song2],
    ),
  );

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    artistCalls.add(browseId);
    return YtmArtistPage(
      name: browseId == 'UCguest' ? 'Guest' : 'TestWave',
      shelves: const [
        YtmShelf(
          title: '人気曲',
          items: [_WidgetTestYtmClient._song2],
          isTrackList: true,
        ),
      ],
    );
  }
}

class _AutoplayYtmClient extends _WidgetTestYtmClient {
  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    if (playlistId != null && playlistId.startsWith('RDAMVM')) {
      return const YtmWatchNextResult(
        queue: [
          YtmTrack(
            videoId: 'wt_auto_1',
            title: 'Auto Song',
            artist: 'Auto Artist',
            durationSeconds: 200,
          ),
        ],
      );
    }
    return super.fetchWatchNext(
      videoId,
      playlistId: playlistId,
      params: params,
      cancelToken: cancelToken,
    );
  }
}

class _FakePlaylistApi implements YtmPlaylistApi {
  final List<String> calls = [];
  bool failRemove = false;
  bool failLibrary = false;

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async {
    calls.add('${saved ? 'librarySave' : 'libraryRemove'}:$playlistId');
    if (failLibrary) throw const YtmPlaylistException('library_save');
  }

  @override
  Future<List<YtmPlaylistOption>> fetchAddToPlaylistOptions(
    String videoId, {
    CancelToken? cancelToken,
  }) async => const [YtmPlaylistOption(playlistId: 'PLmine', title: 'Mine')];

  @override
  Future<String> createPlaylist({
    required String title,
    String description = '',
    YtmPlaylistPrivacy privacy = YtmPlaylistPrivacy.private,
    List<String> videoIds = const [],
    CancelToken? cancelToken,
  }) async {
    calls.add('create:$title:${privacy.apiValue}:${videoIds.join(',')}');
    return 'PLnew';
  }

  bool failAdd = false;
  Completer<void>? addGate;
  int _setCounter = 0;
  int suggestionCalls = 0;

  @override
  Future<String?> addToPlaylist(
    String playlistId,
    String videoId, {
    bool allowDuplicate = false,
    CancelToken? cancelToken,
  }) async {
    calls.add('add:$playlistId:$videoId${allowDuplicate ? ':dup' : ''}');
    final gate = addGate;
    if (gate != null) await gate.future;
    if (failAdd) throw const YtmPlaylistException('add');
    return 'NEW${++_setCounter}';
  }

  @override
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  }) async {
    suggestionCalls++;
    return YtmPlaylistSuggestions(
      tracks: [
        YtmTrack(
          videoId: reloadToken == null ? 'sug_1' : 'sug_r',
          title: reloadToken == null ? 'Suggested One' : 'Suggested Again',
          artist: 'Sug Artist',
          durationSeconds: 200,
        ),
      ],
      reloadToken: 'RELOAD',
    );
  }

  @override
  Future<void> removeFromPlaylist(
    String playlistId, {
    required String videoId,
    required String setVideoId,
    CancelToken? cancelToken,
  }) async {
    calls.add('remove:$playlistId:$setVideoId');
    if (failRemove) throw const YtmPlaylistException('remove');
  }

  @override
  Future<void> movePlaylistItem(
    String playlistId, {
    required String setVideoId,
    String? beforeSetVideoId,
    CancelToken? cancelToken,
  }) async => calls.add('move:$setVideoId:$beforeSetVideoId');

  @override
  Future<void> editPlaylistDetails(
    String playlistId, {
    String? title,
    String? description,
    YtmPlaylistPrivacy? privacy,
    CancelToken? cancelToken,
  }) async => calls.add('edit:$playlistId:$title');

  @override
  Future<void> deletePlaylist(
    String playlistId, {
    CancelToken? cancelToken,
  }) async => calls.add('delete:$playlistId');
}

/// 自分のプレイリスト（編集できる見出し）を返すクライアント。
class _OwnPlaylistYtmClient extends _WidgetTestYtmClient {
  _OwnPlaylistYtmClient({this.empty = false});

  final bool empty;
  int collectionLoads = 0;

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) {
    collectionLoads++;
    return Stream.value(
      YtmCollectionPage(
        header: const YtmCollectionHeader(
          title: 'Mine',
          secondSubtitle: '2 曲 • 7 分',
          isEditable: true,
          privacy: 'PRIVATE',
        ),
        items: empty
            ? const []
            : [
                _WidgetTestYtmClient._song1.copyWith(setVideoId: 'S1'),
                _WidgetTestYtmClient._song2.copyWith(setVideoId: 'S2'),
              ],
      ),
    );
  }
}

class _HistoryYtmClient extends _WidgetTestYtmClient {
  _HistoryYtmClient(this.history);

  final List<YtmTrack>? history;

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => history;
}

class _TrackingAuthYtmClient extends _WidgetTestYtmClient {
  _TrackingAuthYtmClient({this.networkDelay = Duration.zero});

  final Duration networkDelay;
  YtmAuthState Function()? readAuth;
  final List<({bool isLoading, bool isSignedIn})> homeAuthSnapshots = [];
  int exploreCalls = 0;
  int libraryCalls = 0;
  int likedCalls = 0;

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async {
    final auth = readAuth?.call() ?? const YtmAuthState();
    homeAuthSnapshots.add((
      isLoading: auth.isLoading,
      isSignedIn: auth.isSignedIn,
    ));
    if (networkDelay > Duration.zero) {
      await Future<void>.delayed(networkDelay);
    }
    if (!auth.isSignedIn) {
      return const [
        YtmShelf(title: 'ゲストチャート', items: [_WidgetTestYtmClient._song1]),
      ];
    }
    return const [
      YtmShelf(
        title: 'もう一度聴く',
        items: [
          YtmTrack(videoId: 'pers_1', title: 'パーソナライズホーム', artist: 'TestWave'),
        ],
      ),
      YtmShelf(title: 'あなたへのおすすめ', items: [_WidgetTestYtmClient._song2]),
    ];
  }

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async {
    exploreCalls++;
    if (networkDelay > Duration.zero) {
      await Future<void>.delayed(networkDelay);
    }
    return const [
      YtmShelf(title: '検索タブ発見棚', items: [_WidgetTestYtmClient._song2]),
    ];
  }

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    libraryCalls++;
    if (networkDelay > Duration.zero) {
      await Future<void>.delayed(networkDelay);
    }
    return const [
      YtmShelf(title: 'アカウント棚キャッシュ', items: [_WidgetTestYtmClient._song1]),
    ];
  }

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async {
    likedCalls++;
    if (networkDelay > Duration.zero) {
      await Future<void>.delayed(networkDelay);
    }
    return const [_WidgetTestYtmClient._song2];
  }
}

/// 全画面プレイヤーのアーティスト行の名前（当たり判定の箱）を押す。
/// 名前は行に重ねた高さ 44 の箱が受け、読み上げ（リンク）もそこにある。
Future<void> _tapArtistAlbumLink(WidgetTester tester, String name) async {
  final box = find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        w.properties.link == true &&
        w.properties.label == name,
  );
  expect(box, findsWidgets);
  await tester.tap(box.first);
}

class _GatedWidgetOfflineMediaStore extends InMemoryOfflineMediaStore {
  final Map<String, Completer<void>> getRecordGates = {};

  @override
  Future<DownloadedTrackRecord?> getRecord(String videoId) async {
    final gate = getRecordGates[videoId];
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    return super.getRecord(videoId);
  }
}

class _SwipeAutoplayYtmClient extends _WidgetTestYtmClient {
  _SwipeAutoplayYtmClient({this.autoplayCompleter});

  Completer<YtmWatchNextResult>? autoplayCompleter;

  static const song1 = YtmTrack(
    videoId: 'sw_song_1',
    title: 'Swipe Song One',
    artist: 'Swipe Artist',
    artworkUrl: recentlyPlayedArtworkAsset,
    durationSeconds: 180,
  );
  static const song2 = YtmTrack(
    videoId: 'sw_song_2',
    title: 'Swipe Song Two',
    artist: 'Swipe Artist',
    artworkUrl: downloadMixArtworkAsset,
    durationSeconds: 190,
  );
  static const auto1 = YtmTrack(
    videoId: 'sw_auto_1',
    title: 'Autoplay One',
    artist: 'Auto Artist',
    artworkUrl: downloadedSongsArtworkAsset,
    durationSeconds: 200,
  );
  static const auto2 = YtmTrack(
    videoId: 'sw_auto_2',
    title: 'Autoplay Two',
    artist: 'Auto Artist',
    artworkUrl: downloadMixArtworkAsset,
    durationSeconds: 210,
  );
  static const auto3 = YtmTrack(
    videoId: 'sw_auto_3',
    title: 'Autoplay Three',
    artist: 'Auto Artist',
    artworkUrl: recentlyPlayedArtworkAsset,
    durationSeconds: 220,
  );

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async => const [
    YtmShelf(title: 'クイックピック', items: [song1, song2]),
  ];

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    if (playlistId != null && playlistId.startsWith('RDAMVM')) {
      final pending = autoplayCompleter;
      if (pending != null) return pending.future;
      return const YtmWatchNextResult(queue: [song1, auto1, auto2, auto3]);
    }
    return const YtmWatchNextResult(
      queue: [song1, song2],
      lyricsBrowseId: 'MPLYt_sw',
      relatedBrowseId: 'MPTRt_sw',
    );
  }
}

class _StationYtmClient extends _WidgetTestYtmClient
    implements YtmLiveStreamApi {
  _StationYtmClient({this.withStations = true});

  final bool withStations;

  static const station1 = YtmTrack(
    videoId: 'wt_station_1',
    title: 'Live Station One',
    artist: 'Station Channel',
    liveKind: YtmLiveKind.station,
  );
  static const station2 = YtmTrack(
    videoId: 'wt_station_2',
    title: 'Live Station Two',
    artist: 'Station Channel',
    liveKind: YtmLiveKind.station,
  );

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async => [
    YtmShelf(
      title: withStations ? '一緒に聴く' : 'クイックピック',
      items: [
        _WidgetTestYtmClient._song1,
        _WidgetTestYtmClient._song2,
        if (withStations) station1,
        if (withStations) station2,
      ],
    ),
  ];

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://live.invalid/$videoId.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 0,
    isHls: true,
    isLive: true,
  );
}

class _LikeCountWidgetYtmClient extends _WidgetTestYtmClient
    implements YtmTrackLikeCountApi {
  _LikeCountWidgetYtmClient({required this.counts});

  final Map<String, int?> counts;

  @override
  Future<int?> fetchTrackLikeCount(
    String videoId, {
    CancelToken? cancelToken,
  }) async => counts[videoId];
}
