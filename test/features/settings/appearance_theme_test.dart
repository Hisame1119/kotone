import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/floating_glass_nav_bar.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/mini_player.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/widgets/kotone_wordmark.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

class _EmptyShelvesNotifier extends YtmHomeShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [
    YtmShelf(
      title: 'もう一度聴く',
      items: [YtmTrack(videoId: 'v0', title: 'スピード曲', artist: '歌手0')],
    ),
    YtmShelf(
      title: 'テスト棚',
      items: [YtmTrack(videoId: 'v1', title: 'テスト曲', artist: 'テストアーティスト')],
    ),
  ];
}

class _EmptyExploreNotifier extends YtmExploreShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _EmptyPinsNotifier extends YtmQuickAccessPinsNotifier {
  @override
  Future<List<YtmTrack>> build() async => const [];
}

class _StaticPlayerController extends PlayerController {
  _StaticPlayerController(this._track);

  final YtmTrack _track;

  @override
  PlayerQueueState build() {
    return PlayerQueueState(
      queue: [_track],
      currentIndex: 0,
      durationMs: 180000,
    );
  }
}

void main() {
  test('テーマモード・アクセントカラーの既定値・切替・永続化・不正値フォールバックが正しく動く', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    // 既定はダーク・サンセット
    expect(container.read(appThemeModeProvider), AppThemeModeOption.dark);
    expect(container.read(appAccentColorProvider), AppAccentColorOption.sunset);

    // 3 モード・12 色の保存と再読込
    expect(AppAccentColorOption.values.length, 12);
    await container
        .read(appThemeModeProvider.notifier)
        .setThemeMode(AppThemeModeOption.light);
    await container
        .read(appAccentColorProvider.notifier)
        .setAccentColor(AppAccentColorOption.emerald);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppThemeModeNotifier.prefKey), 'light');
    expect(prefs.getString(AppAccentColorNotifier.prefKey), 'emerald');

    final container2 = ProviderContainer();
    addTearDown(container2.dispose);
    container2.read(appThemeModeProvider);
    container2.read(appAccentColorProvider);
    await Future<void>.delayed(Duration.zero);
    await container2.read(appThemeModeProvider.notifier).reloadFromPrefs();
    await container2.read(appAccentColorProvider.notifier).reloadFromPrefs();
    expect(container2.read(appThemeModeProvider), AppThemeModeOption.light);
    expect(
      container2.read(appAccentColorProvider),
      AppAccentColorOption.emerald,
    );

    // 既存ユーザーが明示的に rose を保存済みの場合は rose を維持する
    SharedPreferences.setMockInitialValues({
      AppAccentColorNotifier.prefKey: 'rose',
    });
    final migrated = ProviderContainer();
    addTearDown(migrated.dispose);
    migrated.read(appAccentColorProvider);
    await migrated.read(appAccentColorProvider.notifier).reloadFromPrefs();
    expect(migrated.read(appAccentColorProvider), AppAccentColorOption.rose);

    // 不正値は既定（サンセット）へフォールバック
    expect(AppThemeModeOption.fromStorage('unknown'), AppThemeModeOption.dark);
    expect(
      AppAccentColorOption.fromStorage('unknown'),
      AppAccentColorOption.sunset,
    );
  });

  test('ライト・ダーク両テーマおよび全 12 色アクセントが WCAG AA（>= 4.5:1）を満たす', () {
    const darkScaffold = Color(0xFF09090D);
    const darkCard = Color(0xFF14151E);
    const lightScaffold = Color(0xFFFFFFFF);
    const lightCard = Color(0xFFF5F6FA);

    for (final accent in AppAccentColorOption.values) {
      final light = KotoneSurfaceTheme.light(accent);
      final dark = KotoneSurfaceTheme.dark(accent);

      // ライト背景は明るく、前景は暗い（コントラスト比 >= 10:1）
      expect(light.scaffoldBg.computeLuminance(), greaterThan(0.85));
      expect(light.foreground.computeLuminance(), lessThan(0.05));
      expect(
        _contrastRatio(light.foreground, light.scaffoldBg),
        greaterThan(10),
      );
      expect(_contrastRatio(light.foreground, light.cardBg), greaterThan(10));

      // ダーク背景は暗く、前景は明るい（コントラスト比 >= 10:1）
      expect(dark.scaffoldBg.computeLuminance(), lessThan(0.05));
      expect(dark.foreground.computeLuminance(), greaterThan(0.90));
      expect(_contrastRatio(dark.foreground, dark.scaffoldBg), greaterThan(10));

      // 全 12 色がダーク面 2 種・ライト面 2 種の計 4 面に対して WCAG AA (>= 4.5:1)
      expect(
        _contrastRatio(light.accent, lightScaffold),
        greaterThanOrEqualTo(4.5),
        reason: 'light accent vs #FFFFFF failed for ${accent.storageKey}',
      );
      expect(
        _contrastRatio(light.accent, lightCard),
        greaterThanOrEqualTo(4.5),
        reason: 'light accent vs #F5F6FA failed for ${accent.storageKey}',
      );
      expect(
        _contrastRatio(dark.accent, darkScaffold),
        greaterThanOrEqualTo(4.5),
        reason: 'dark accent vs #09090D failed for ${accent.storageKey}',
      );
      expect(
        _contrastRatio(dark.accent, darkCard),
        greaterThanOrEqualTo(4.5),
        reason: 'dark accent vs #14151E failed for ${accent.storageKey}',
      );
      expect(
        _contrastRatio(light.onAccent, light.accent),
        greaterThanOrEqualTo(4.5),
        reason: 'light onAccent contrast failed for ${accent.storageKey}',
      );
      expect(
        _contrastRatio(dark.onAccent, dark.accent),
        greaterThanOrEqualTo(4.5),
        reason: 'dark onAccent contrast failed for ${accent.storageKey}',
      );
    }
  });

  testWidgets('外観画面からテーマモード（選択ページ）・12 色アクセントを即時切替できる', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late BuildContext capturedContext;

    await tester.pumpWidget(
      ProviderScope(
        child: Consumer(
          builder: (context, ref, _) {
            final mode = ref.watch(appThemeModeProvider);
            final accent = ref.watch(appAccentColorProvider);
            return MaterialApp(
              themeMode: mode.themeMode,
              theme: buildYtmLightTheme(accent: accent),
              darkTheme: buildYtmDarkTheme(accent: accent),
              home: Builder(
                builder: (inner) {
                  capturedContext = inner;
                  return const Scaffold(body: DisplaySettingsPage());
                },
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(Theme.of(capturedContext).brightness, Brightness.dark);
    expect(
      capturedContext.kotoneTheme.accent,
      AppAccentColorOption.sunset.darkAccent,
    );

    // ライトモードへ切替（入口行→選択ページ→候補）
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.tap(find.byKey(const Key('settings_theme_mode_tile')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('settings_theme_mode_dark')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('settings_theme_mode_light')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
    await tester.pumpAndSettle();
    expect(Theme.of(capturedContext).brightness, Brightness.light);
    expect(
      capturedContext.kotoneTheme.scaffoldBg.computeLuminance(),
      greaterThan(0.85),
    );

    // アクセントカラーをオーシャンへ切替
    await tester.tap(find.byKey(const Key('settings_accent_color_ocean')));
    await tester.pumpAndSettle();
    expect(
      capturedContext.kotoneTheme.accent,
      AppAccentColorOption.ocean.lightAccent,
    );
    expect(find.text('オーシャン'), findsOneWidget);

    // 12 色すべてのスウォッチが存在し、タップ領域は 44 以上
    Rect? previous;
    for (final option in AppAccentColorOption.values) {
      final swatch = find.byKey(
        Key('settings_accent_color_${option.storageKey}'),
      );
      expect(swatch, findsOneWidget);
      final rect = tester.getRect(swatch);
      expect(rect.width, greaterThanOrEqualTo(kMinTapTarget - 0.5));
      expect(rect.height, greaterThanOrEqualTo(kMinTapTarget - 0.5));
      // 同じ行で隣り合う見本の円（34）の見た目の間隔は従来どおり 14
      if (previous != null && (rect.top - previous.top).abs() < 0.5) {
        expect(rect.left - previous.right, closeTo(4, 0.5));
      }
      previous = rect;
    }
  });

  testWidgets('wordmark の音符が全 12 色・ライト / ダークのアクセント色に追従する', (tester) async {
    for (final accent in AppAccentColorOption.values) {
      for (final brightness in Brightness.values) {
        final isDark = brightness == Brightness.dark;
        await tester.pumpWidget(
          MaterialApp(
            theme: isDark
                ? buildYtmDarkTheme(accent: accent)
                : buildYtmLightTheme(accent: accent),
            home: const Center(child: KotoneWordmark(height: 24)),
          ),
        );
        // Let the theme transition finish first.
        await tester.pumpAndSettle();

        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        final reason = '${accent.name} / ${brightness.name}';
        expect(
          images.last.color,
          accent.resolveFor(brightness),
          reason: reason,
        );
        expect(
          images.first.color!.computeLuminance(),
          isDark ? greaterThan(0.8) : lessThan(0.05),
          reason: reason,
        );
        final sizes = find.byType(Image).evaluate().map((e) => e.size).toSet();
        expect(sizes, hasLength(1), reason: 'letters and note must overlap');
      }
    }
  });

  testWidgets('ライトモードのホーム画面で wordmark がダークティントされ、主要画面とミニプレイヤーが白文字同化しない', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final backend = MockAudioBackend();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          ytmHomeShelvesProvider.overrideWith(_EmptyShelvesNotifier.new),
          ytmExploreShelvesProvider.overrideWith(_EmptyExploreNotifier.new),
          ytmQuickAccessPinsProvider.overrideWith(_EmptyPinsNotifier.new),
        ],
        child: MaterialApp(
          themeMode: ThemeMode.light,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.ocean),
          darkTheme: buildYtmDarkTheme(accent: AppAccentColorOption.ocean),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The letters are dark in light mode; the note uses the selected accent.
    final wordmark = tester
        .widgetList<Image>(
          find.descendant(
            of: find.byKey(const Key('home_brand_wordmark')),
            matching: find.byType(Image),
          ),
        )
        .toList();
    expect(wordmark, hasLength(2));
    expect(wordmark.first.color!.computeLuminance(), lessThan(0.05));
    expect(wordmark.last.color, AppAccentColorOption.ocean.lightAccent);
    expect(
      wordmark.map((image) => image.colorBlendMode),
      everyElement(BlendMode.srcIn),
    );

    // 棚見出しテキストは白ではなく暗色前景色
    final shelfTitle = tester.widget<Text>(find.text('テスト棚'));
    expect(shelfTitle.style?.color, isNotNull);
    expect(shelfTitle.style!.color!.computeLuminance(), lessThan(0.05));
  });

  testWidgets('ライトモードの検索画面・ライブラリ画面・ナビバー・ミニプレイヤーが白文字同化しない', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final backend = MockAudioBackend();

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('scope_search'),
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          ytmExploreShelvesProvider.overrideWith(_EmptyExploreNotifier.new),
          ytmQuickAccessPinsProvider.overrideWith(_EmptyPinsNotifier.new),
        ],
        child: MaterialApp(
          themeMode: ThemeMode.light,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.violet),
          home: Scaffold(
            body: Column(
              children: [
                const Expanded(child: SearchScreen()),
                FloatingGlassNavBar(
                  selectedIndex: 1,
                  lowPowerMode: true,
                  onSelectTab: (_) {},
                  onExpand: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final catHeading = tester.widget<Text>(find.text('カテゴリから探す'));
    expect(catHeading.style!.color!.computeLuminance(), lessThan(0.05));

    // ライブラリ画面
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('scope_library'),
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          ytmQuickAccessPinsProvider.overrideWith(_EmptyPinsNotifier.new),
        ],
        child: MaterialApp(
          themeMode: ThemeMode.light,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.emerald),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('ライブラリ'), findsOneWidget);

    // ミニプレイヤー単体でもライトモードの前景色が暗色になる
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('scope_mini'),
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          playerControllerProvider.overrideWith(
            () => _StaticPlayerController(
              const YtmTrack(
                videoId: 'v_mini',
                title: 'ミニ曲タイトル',
                artist: 'ミニ歌手',
              ),
            ),
          ),
        ],
        child: MaterialApp(
          themeMode: ThemeMode.light,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.rose),
          home: const Scaffold(body: Center(child: MiniPlayer())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    final miniTitle = tester.widget<Text>(find.text('ミニ曲タイトル'));
    expect(miniTitle.style!.color!.computeLuminance(), lessThan(0.05));
  });

  testWidgets('アプリがライトモードでも FullScreenPlayerScreen は暗色 Theme を維持する', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final backend = MockAudioBackend();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          playerControllerProvider.overrideWith(
            () => _StaticPlayerController(
              const YtmTrack(
                videoId: 'v_dark',
                title: '暗色維持曲',
                artist: 'テスト歌手',
              ),
            ),
          ),
        ],
        child: MaterialApp(
          themeMode: ThemeMode.light,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.ocean),
          darkTheme: buildYtmDarkTheme(accent: AppAccentColorOption.ocean),
          home: const FullScreenPlayerScreen(overlayProgress: 1.0),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // FullScreenPlayerScreen 内部の Theme は暗色固定
    final titleElement = tester.element(find.text('暗色維持曲').first);
    expect(Theme.of(titleElement).brightness, Brightness.dark);
    expect(
      titleElement.kotoneTheme.scaffoldBg.computeLuminance(),
      lessThan(0.05),
    );

    // ステータスバーの SystemUiOverlayStyle も light アイコン（暗背景用）
    final regions = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        )
        .toList();
    expect(
      regions.any(
        (r) =>
            r.value.statusBarIconBrightness == Brightness.light ||
            r.value.statusBarBrightness == Brightness.dark,
      ),
      isTrue,
    );
  });
}
