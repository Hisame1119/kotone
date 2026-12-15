import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';

class _TestAuthController extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState();
}

class _TestDownloadController extends DownloadController {
  @override
  DownloadsState build() => const DownloadsState();
}

class _TestPlayerWithHistory extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState(
    searchHistory: ['Hoshimachi Suisei', 'Stellar Stellar'],
  );
}

class _StubYtmClient implements YtmApiClient {
  @override
  Future<List<YtmShelf>> fetchExplore({dynamic cancelToken}) async => const [];

  @override
  Future<List<YtmShelf>> fetchLibrary({dynamic cancelToken}) async => const [];

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    dynamic cancelToken,
  }) async => const YtmLibraryPage();

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    dynamic cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://example.com/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 180,
  );

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    dynamic cancelToken,
  }) async => const YtmWatchNextResult(queue: []);

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    dynamic cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PlayerController.toggleShuffle (本家準拠キュー並び替え)', () {
    test('シャッフル ON で現在曲を先頭にキューを即時並び替え、OFF で元の順へ復元する', () async {
      final backend = MockAudioBackend();
      final container = ProviderContainer(
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          ytmInnerTubeClientProvider.overrideWithValue(_StubYtmClient()),
          authControllerProvider.overrideWith(_TestAuthController.new),
          downloadControllerProvider.overrideWith(_TestDownloadController.new),
        ],
      );
      addTearDown(container.dispose);

      final tracks = [
        for (var i = 1; i <= 8; i++)
          YtmTrack(videoId: 'v$i', title: 'Song $i', artist: 'Artist'),
      ];
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue(tracks, initialIndex: 2); // v3

      expect(container.read(playerControllerProvider).currentIndex, 2);
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'v3',
      );

      // シャッフル ON: 現在曲 v3 が先頭 (index 0) に移動し、全 8 曲を保持
      controller.toggleShuffle();
      final shuffledState = container.read(playerControllerProvider);
      expect(shuffledState.shuffle, isTrue);
      expect(shuffledState.currentIndex, 0);
      expect(shuffledState.queue.first.videoId, 'v3');
      expect(shuffledState.queue.map((t) => t.videoId).toSet(), {
        for (var i = 1; i <= 8; i++) 'v$i',
      });

      // 次へ進むとシャッフル後キューの index 1 へ順番に進む（ランダムジャンプしない）
      final expectedNextId = shuffledState.queue[1].videoId;
      await controller.skipToNext();
      expect(container.read(playerControllerProvider).currentIndex, 1);
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        expectedNextId,
      );

      // シャッフル OFF: 元の並び (v1..v8) に戻り、再生中の曲へ currentIndex が追従する
      controller.toggleShuffle();
      final restoredState = container.read(playerControllerProvider);
      expect(restoredState.shuffle, isFalse);
      expect(
        restoredState.queue.map((t) => t.videoId).toList(),
        tracks.map((t) => t.videoId).toList(),
      );
      expect(restoredState.currentTrack?.videoId, expectedNextId);
      expect(
        restoredState.queue[restoredState.currentIndex].videoId,
        expectedNextId,
      );
    });
  });

  group('LibraryScreen 表示モード永続化', () {
    testWidgets('グリッド表示へ切り替えて再起動しても状態が復元される', (tester) async {
      Widget buildApp() => ProviderScope(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(_StubYtmClient()),
          authControllerProvider.overrideWith(_TestAuthController.new),
          downloadControllerProvider.overrideWith(_TestDownloadController.new),
          playerControllerProvider.overrideWith(_TestPlayerWithHistory.new),
          playerOverlayControllerProvider.overrideWithValue(
            PlayerOverlayController(),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const LibraryScreen(),
        ),
      );

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      expect(find.byTooltip('グリッド表示に切替'), findsOneWidget);

      await tester.tap(find.byKey(const Key('library_view_mode_toggle')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('リスト表示に切替'), findsOneWidget);

      // 画面を破棄して再生成してもグリッド表示が維持される
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      expect(find.byTooltip('リスト表示に切替'), findsOneWidget);
    });
  });

  group('SearchScreen 検索履歴の表示条件', () {
    testWidgets('フォーカスが無い時は検索履歴を表示せず、フォーカス時のみ表示する', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ytmInnerTubeClientProvider.overrideWithValue(_StubYtmClient()),
            authControllerProvider.overrideWith(_TestAuthController.new),
            downloadControllerProvider.overrideWith(
              _TestDownloadController.new,
            ),
            playerControllerProvider.overrideWith(_TestPlayerWithHistory.new),
            playerOverlayControllerProvider.overrideWithValue(
              PlayerOverlayController(),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SearchScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 初期状態（未フォーカス）では最近の検索を表示しない
      expect(find.text('最近の検索'), findsNothing);
      expect(find.text('Hoshimachi Suisei'), findsNothing);

      // 検索欄をタップしてフォーカスすると最近の検索が表示される
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.text('最近の検索'), findsOneWidget);
      expect(find.text('Hoshimachi Suisei'), findsOneWidget);
    });
  });

  group('Liquid Glass テーマとシート', () {
    testWidgets(
      'Liquid Glass 有効時にメニュー・ダイアログが赤みティント無し、シートが FrostedGlassSurface になる',
      (tester) async {
        AppGlass.debugOverrideLiquidGlass = true;
        addTearDown(() => AppGlass.debugOverrideLiquidGlass = null);

        final theme = buildYtmDarkTheme();
        expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);
        expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
        expect(theme.bottomSheetTheme.surfaceTintColor, Colors.transparent);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    showLiquidGlassSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        height: 120,
                        child: Center(child: Text('Glass Sheet Body')),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text('Glass Sheet Body'), findsOneWidget);
        expect(find.byType(FrostedGlassSurface), findsOneWidget);
      },
    );
  });
}
