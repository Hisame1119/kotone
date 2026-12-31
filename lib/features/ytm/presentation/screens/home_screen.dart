import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../../settings/presentation/widgets/app_icon_badge.dart';
import '../../../settings/presentation/widgets/kotone_wordmark.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../data/quick_access_hidden_store.dart';
import '../../data/ytm_quick_access_store.dart';
import '../../domain/ytm_models.dart';
import '../providers/quick_access_hidden_provider.dart';
import '../providers/ytm_providers.dart';
import '../widgets/account_settings_button.dart';
import '../widgets/explicit_badge.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/library_collection_menu.dart';
import '../widgets/ytm_menu_origin.dart';
import '../widgets/ytm_shelf_section.dart';
import '../widgets/ytm_track_tile.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';

/// YouTube Music × Apple Music 融合ホーム画面（ムードチップ＋3×3スピードダイヤル＋カルーセル棚）。
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

/// ホームのムード。表示名は ARB、検索クエリとディスクキャッシュキーは
/// 表示言語によらず現行の固定値を使う。
enum _HomeMood {
  all(cacheKey: 'すべて', query: ''),
  relax(cacheKey: 'リラックス', query: 'リラックス 音楽'),
  workout(cacheKey: 'ワークアウト', query: 'ワークアウト 音楽'),
  focus(cacheKey: '集中', query: '集中 音楽'),
  energize(cacheKey: 'エナジー', query: 'エナジー 音楽'),
  commute(cacheKey: '通勤・通学', query: '通勤・通学 音楽'),
  sleep(cacheKey: '睡眠', query: '睡眠 音楽');

  const _HomeMood({required this.cacheKey, required this.query});

  /// 既存ディスクキャッシュ互換のための固定キー。
  final String cacheKey;

  /// 固定検索クエリ（表示言語で変えない）。
  final String query;
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  _HomeMood? _selectedMood;
  final Map<_HomeMood, List<YtmTrack>> _moodCache = {};
  bool _isLoadingMood = false;
  Object? _moodError;
  int _moodRequestGen = 0;

  Future<void> _selectMood(_HomeMood mood, {bool forceRefresh = false}) async {
    if (mood == _HomeMood.all || (!forceRefresh && _selectedMood == mood)) {
      _moodRequestGen++;
      setState(() {
        _selectedMood = null;
        _isLoadingMood = false;
        _moodError = null;
      });
      return;
    }

    final gen = ++_moodRequestGen;
    final scope = ref.read(authControllerProvider).feedCacheScope;
    final cacheStore = ref.read(ytmFeedCacheStoreProvider);

    if (!forceRefresh) {
      final memoryCached = _moodCache[mood];
      if (memoryCached != null) {
        setState(() {
          _selectedMood = mood;
          _isLoadingMood = false;
          _moodError = null;
        });
        return;
      }

      final diskCached = await cacheStore.loadTracks(
        scope,
        'mood_${mood.cacheKey}',
      );
      if (!mounted || gen != _moodRequestGen) return;
      if (diskCached != null && diskCached.isNotEmpty) {
        setState(() {
          _moodCache[mood] = diskCached;
          _selectedMood = mood;
          _isLoadingMood = false;
          _moodError = null;
        });
        unawaited(_refreshMoodSilently(mood, scope: scope, gen: gen));
        return;
      }
    }

    setState(() {
      _selectedMood = mood;
      _isLoadingMood = true;
      _moodError = null;
    });

    try {
      final results = await ref
          .read(ytmInnerTubeClientProvider)
          .search(mood.query, filter: YtmSearchFilter.songs);
      if (!mounted || gen != _moodRequestGen) return;
      unawaited(cacheStore.saveTracks(scope, 'mood_${mood.cacheKey}', results));
      setState(() {
        _moodCache[mood] = results;
        _isLoadingMood = false;
      });
    } catch (e) {
      if (!mounted || gen != _moodRequestGen) return;
      setState(() {
        _isLoadingMood = false;
        _moodError = e;
      });
    }
  }

  Future<void> _refreshMoodSilently(
    _HomeMood mood, {
    required String scope,
    required int gen,
  }) async {
    try {
      final results = await ref
          .read(ytmInnerTubeClientProvider)
          .search(mood.query, filter: YtmSearchFilter.songs);
      if (!mounted || gen != _moodRequestGen) return;
      unawaited(
        ref
            .read(ytmFeedCacheStoreProvider)
            .saveTracks(scope, 'mood_${mood.cacheKey}', results),
      );
      setState(() {
        _moodCache[mood] = results;
      });
    } catch (_) {
      // キャッシュ済み表示を維持する
    }
  }

  @override
  Widget build(BuildContext context) {
    final shelvesAsync = ref.watch(ytmHomeShelvesProvider);
    final pinnedTracks =
        ref.watch(ytmQuickAccessPinsProvider).asData?.value ??
        const <YtmTrack>[];
    final pinnedKeys = {for (final p in pinnedTracks) quickAccessTrackKey(p)};
    final recentTracks = ref.watch(
      playerControllerProvider.select((s) => s.recentTracks),
    );
    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: true,
          miniPlayerCount: miniPlayerCount,
        ) +
        MediaQuery.paddingOf(context).bottom;

    final isTvMode = ref.watch(isTvModeProvider);

    Future<void> refreshHome() async {
      final mood = _selectedMood;
      if (mood != null) {
        _moodCache.remove(mood);
        await _selectMood(mood, forceRefresh: true);
        return;
      }
      await Future.wait([
        ref.read(ytmHomeShelvesProvider.notifier).refresh(),
        ref.read(playerControllerProvider.notifier).refreshPlaybackHistory(),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppIconBadge(
              key: Key('home_brand_app_icon'),
              size: 28,
              borderRadius: 8,
              semanticLabel: 'Kotone',
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: KotoneWordmark(
                key: Key('home_brand_wordmark'),
                height: 24,
              ),
            ),
          ],
        ),
        actions: [
          if (isTvMode)
            IconButton(
              key: const Key('home_tv_refresh_btn'),
              tooltip: context.l10n.commonRefresh,
              onPressed: () => unawaited(refreshHome()),
              icon: const Icon(Icons.refresh_rounded),
            ),
          if (isWebRuntime) const WebHomeAppDownloadButton(),
          IconButton(
            key: const Key('home_search_btn'),
            tooltip: context.l10n.navSearch,
            onPressed: () {
              ref.read(searchTabFocusTriggerProvider.notifier).trigger();
              context.go('/search');
            },
            icon: const Icon(Icons.search_rounded),
          ),
          const AccountSettingsButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        left: isTvMode,
        right: isTvMode,
        child: RefreshIndicator(
          onRefresh: refreshHome,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(bottom: bottomInset),
            children: [
              _buildMoodChipBar(),
              SmoothContentSwitcher(
                alignment: Alignment.topCenter,
                child: _selectedMood != null
                    ? _buildMoodBody(context, _selectedMood!, pinnedKeys)
                    : shelvesAsync.when(
                        loading: () => _buildLoadingBody(
                          context,
                          recentTracks,
                          pinnedTracks,
                          pinnedKeys,
                        ),
                        error: (err, _) => _buildErrorBody(
                          context,
                          ref,
                          recentTracks,
                          pinnedTracks,
                          pinnedKeys,
                          err,
                        ),
                        data: (shelves) => _buildShelvesList(
                          context,
                          recentTracks,
                          pinnedTracks,
                          pinnedKeys,
                          shelves,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMoodChipBar() {
    final isLiquid = AppGlass.isLiquidGlass;
    // Read here, not in itemBuilder: list items are not rebuilt when only the
    // theme changes.
    final surface = context.kotoneTheme;
    return SizedBox(
      height: 46,
      child: ListView.separated(
        // 見た目のピルは高さ 36 のまま、タップ領域は 44（上下 1 の余白で
        // 列の高さ 46 に収める）
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 1),
        scrollDirection: Axis.horizontal,
        itemCount: _HomeMood.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final mood = _HomeMood.values[index];
          final selected =
              (mood == _HomeMood.all && _selectedMood == null) ||
              _selectedMood == mood;
          final selectedBg = surface.isDark
              ? (isLiquid ? Colors.white.withValues(alpha: 0.90) : Colors.white)
              : surface.foreground;
          final selectedFg = surface.isDark ? Colors.black : Colors.white;
          return TvFocusSurface(
            borderRadius: BorderRadius.circular(999),
            child: MinTapTarget(
              onTap: () => unawaited(_selectMood(mood)),
              semanticLabel: _moodDisplayLabel(context.l10n, mood),
              selected: selected,
              child: SizedBox(
                height: 36,
                child: TactileScaleTap(
                  pressedScale: 0.94,
                  child: AnimatedContainer(
                    duration: AppMotion.fast,
                    curve: AppMotion.standard,
                    decoration: BoxDecoration(
                      color: selected
                          ? selectedBg
                          : surface.fill(isLiquid ? 0.14 : 0.10),
                      gradient: (!selected && isLiquid && surface.isDark)
                          ? LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: 0.22),
                                Colors.white.withValues(alpha: 0.08),
                              ],
                            )
                          : null,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: selected
                            ? selectedBg
                            : surface.hairline(isLiquid ? 0.28 : 0.14),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        key: Key('home_mood_chip_${mood.name}'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => unawaited(_selectMood(mood)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: AppMotion.fast,
                              curve: AppMotion.standard,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: selected ? selectedFg : surface.fg(0.92),
                              ),
                              child: Text(
                                _moodDisplayLabel(context.l10n, mood),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMoodBody(
    BuildContext context,
    _HomeMood mood,
    Set<String> pinnedKeys,
  ) {
    final hideExplicit = ref.watch(hideExplicitProvider);
    final tracks = filterExplicitTracks(
      _moodCache[mood] ?? const <YtmTrack>[],
      hideExplicit: hideExplicit,
    );
    final playable = [
      for (final t in tracks)
        if (t.isPlayable) t,
    ];

    if (_isLoadingMood) {
      return Padding(
        key: ValueKey<String>('home_mood_${mood.name}_loading'),
        padding: const EdgeInsets.symmetric(vertical: 64),
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_moodError != null) {
      return AppErrorState(
        key: ValueKey<String>('home_mood_${mood.name}_error'),
        message: context.l10n.homeMoodLoadFailed(
          localizeUserError(context.l10n, _moodError!),
        ),
        retryTooltip: context.l10n.commonRefresh,
        onRetry: () {
          _moodCache.remove(mood);
          unawaited(_selectMood(mood, forceRefresh: true));
        },
      );
    }
    if (tracks.isEmpty) {
      return Padding(
        key: ValueKey<String>('home_mood_${mood.name}_empty'),
        padding: const EdgeInsets.symmetric(vertical: 64),
        child: Center(child: Text(context.l10n.homeMoodEmpty)),
      );
    }

    final extraTracks = (playable.isNotEmpty ? tracks.skip(9) : tracks).toList(
      growable: false,
    );
    return Column(
      key: ValueKey<String>('home_mood_${mood.name}_data_${tracks.length}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (playable.isNotEmpty)
          StaggeredFadeSlide(
            index: 0,
            child: _HomeSpeedDialSection(
              shelf: YtmShelf(
                title: context.l10n.homeMoodSpeedDial(
                  _moodDisplayLabel(context.l10n, mood),
                ),
                items: playable.take(9).toList(growable: false),
              ),
              showHeader: true,
              isQuickAccess: false,
              pinnedKeys: pinnedKeys,
            ),
          ),
        if (tracks.length > 9 || playable.isEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              context.l10n.homeMoreToExplore,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          for (var i = 0; i < extraTracks.length; i++)
            StaggeredFadeSlide(
              index: i.clamp(0, 6),
              beginOffset: const Offset(0, 0.04),
              child: YtmTrackTile(
                track: extraTracks[i],
                // ホームのリストは選んだ 1 曲だけをキューにする（続きは自動再生）
                queueContext: [extraTracks[i]],
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildLoadingBody(
    BuildContext context,
    List<YtmTrack> recentTracks,
    List<YtmTrack> pinnedTracks,
    Set<String> pinnedKeys,
  ) {
    final hideExplicit = ref.watch(hideExplicitProvider);
    final visiblePinned = filterExplicitTracks(
      pinnedTracks,
      hideExplicit: hideExplicit,
    );
    final visibleRecent = filterExplicitTracks(
      recentTracks,
      hideExplicit: hideExplicit,
    );
    final l10n = context.l10n;
    return Column(
      key: const ValueKey('home_loading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (visiblePinned.isNotEmpty)
          _HomeSpeedDialSection(
            shelf: YtmShelf(title: l10n.homeQuickAccess, items: visiblePinned),
            showHeader: false,
            pinnedKeys: pinnedKeys,
          ),
        if (visibleRecent.isNotEmpty)
          YtmHistoryScope(
            title: l10n.homeRecentlyPlayed,
            child: YtmShelfSection(
              shelf: YtmShelf(
                title: l10n.homeRecentlyPlayed,
                items: visibleRecent.take(10).toList(growable: false),
              ),
              singleTrackQueue: true,
            ),
          ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: CircularProgressIndicator()),
        ),
      ],
    );
  }

  Widget _buildErrorBody(
    BuildContext context,
    WidgetRef ref,
    List<YtmTrack> recentTracks,
    List<YtmTrack> pinnedTracks,
    Set<String> pinnedKeys,
    Object error,
  ) {
    final hideExplicit = ref.watch(hideExplicitProvider);
    final visiblePinned = filterExplicitTracks(
      pinnedTracks,
      hideExplicit: hideExplicit,
    );
    final visibleRecent = filterExplicitTracks(
      recentTracks,
      hideExplicit: hideExplicit,
    );
    final l10n = context.l10n;
    return Column(
      key: const ValueKey('home_error'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (visiblePinned.isNotEmpty)
          _HomeSpeedDialSection(
            shelf: YtmShelf(title: l10n.homeQuickAccess, items: visiblePinned),
            showHeader: false,
            pinnedKeys: pinnedKeys,
          ),
        if (visibleRecent.isNotEmpty)
          YtmHistoryScope(
            title: l10n.homeRecentlyPlayed,
            child: YtmShelfSection(
              shelf: YtmShelf(
                title: l10n.homeRecentlyPlayed,
                items: visibleRecent.take(10).toList(growable: false),
              ),
              singleTrackQueue: true,
            ),
          ),
        AppErrorState(
          icon: Icons.cloud_off_rounded,
          message: l10n.homeLoadFailed,
          detail: localizeUserError(l10n, error),
          retryTooltip: l10n.commonRefresh,
          onRetry: () =>
              unawaited(ref.read(ytmHomeShelvesProvider.notifier).refresh()),
        ),
      ],
    );
  }

  int _findSpeedDialShelfIndex(List<YtmShelf> shelves) {
    final listenAgainIdx = shelves.indexWhere((s) {
      final lower = s.title.toLowerCase();
      return lower.contains('もう一度聴く') || lower.contains('listen again');
    });
    if (listenAgainIdx >= 0 && shelves[listenAgainIdx].items.isNotEmpty) {
      return listenAgainIdx;
    }
    return shelves.indexWhere((s) => s.items.any((t) => t.isPlayable));
  }

  Widget _buildShelvesList(
    BuildContext context,
    List<YtmTrack> recentTracks,
    List<YtmTrack> pinnedTracks,
    Set<String> pinnedKeys,
    List<YtmShelf> rawShelves,
  ) {
    final hideExplicit = ref.watch(hideExplicitProvider);
    final shelves = filterExplicitShelves(
      rawShelves,
      hideExplicit: hideExplicit,
    );
    final visibleRecent = filterExplicitTracks(
      recentTracks,
      hideExplicit: hideExplicit,
    );
    final visiblePinned = filterExplicitTracks(
      pinnedTracks,
      hideExplicit: hideExplicit,
    );
    final speedDialIndex = _findSpeedDialShelfIndex(shelves);
    // Items marked "Not interested" do not fill quick access. Pins stay.
    final hidden = ref.watch(quickAccessHiddenProvider);
    final baseSpeedDialItems = [
      if (speedDialIndex >= 0)
        for (final item in shelves[speedDialIndex].items)
          if (!hidden.contains(item)) item,
    ];
    final shouldTopUpToThreePages =
        baseSpeedDialItems.length + visiblePinned.length >= 9;
    final fallbackQuickItems = <YtmTrack>[
      ...baseSpeedDialItems,
      if (shouldTopUpToThreePages)
        ...[
          ...visibleRecent,
          for (var i = 0; i < shelves.length; i++)
            if (i != speedDialIndex) ...shelves[i].items,
        ].where((item) => !hidden.contains(item)),
    ];
    final quickAccessItems = mergeQuickAccessTracks(
      pinned: visiblePinned,
      fallbackItems: fallbackQuickItems,
      maxItems: 26,
    );

    final l10n = context.l10n;
    if (quickAccessItems.isEmpty && visibleRecent.isEmpty && shelves.isEmpty) {
      return Padding(
        key: const ValueKey('home_empty'),
        padding: const EdgeInsets.only(top: 100),
        child: Center(child: Text(l10n.homeEmpty)),
      );
    }

    var staggerOffset = 0;
    return Column(
      key: const ValueKey<String>('home_data'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (quickAccessItems.isNotEmpty)
          StaggeredFadeSlide(
            index: staggerOffset++,
            child: _HomeSpeedDialSection(
              shelf: YtmShelf(
                title: l10n.homeQuickAccess,
                items: quickAccessItems,
              ),
              showHeader: false,
              pinnedKeys: pinnedKeys,
            ),
          ),
        if (visibleRecent.isNotEmpty)
          StaggeredFadeSlide(
            index: staggerOffset++,
            child: YtmHistoryScope(
              title: l10n.homeRecentlyPlayed,
              child: YtmShelfSection(
                shelf: YtmShelf(
                  title: l10n.homeRecentlyPlayed,
                  items: visibleRecent.take(10).toList(growable: false),
                ),
                singleTrackQueue: true,
              ),
            ),
          ),
        for (var i = 0; i < shelves.length; i++)
          if (i != speedDialIndex)
            StaggeredFadeSlide(
              index: staggerOffset++,
              child: YtmShelfSection(shelf: shelves[i], singleTrackQueue: true),
            ),
      ],
    );
  }
}

/// YouTube Music 風の 3×3 クイックアクセス（ページング・長押しピン止め・サムネイル飛行遷移対応）。
class _HomeSpeedDialSection extends StatefulWidget {
  const _HomeSpeedDialSection({
    required this.shelf,
    this.showHeader = false,
    this.pinnedKeys = const {},
    this.isQuickAccess = true,
  });

  /// Quick access plays episodes on tap; mood tiles open their detail page.
  final bool isQuickAccess;

  final YtmShelf shelf;
  final bool showHeader;
  final Set<String> pinnedKeys;

  @override
  State<_HomeSpeedDialSection> createState() => _HomeSpeedDialSectionState();
}

class _HomeSpeedDialSectionState extends State<_HomeSpeedDialSection> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.shelf.items;
    if (items.isEmpty) return const SizedBox.shrink();

    final playableItems = [
      for (final item in items)
        if (item.isPlayable) item,
    ];

    return Column(
      key: const Key('home_speed_dial_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showHeader)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.shelf.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: context.kotoneTheme.foreground,
                    ),
                  ),
                ),
                if (widget.shelf.browseId != null &&
                    widget.shelf.browseId!.isNotEmpty)
                  IconButton(
                    tooltip: context.l10n.commonShowAll,
                    onPressed: () {
                      unawaited(
                        showYtmBrowseSheet(
                          context,
                          title: widget.shelf.title,
                          browseId: widget.shelf.browseId!,
                          browseParams: widget.shelf.browseParams,
                        ),
                      );
                    },
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
              ],
            ),
          )
        else
          const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            const horizontalPad = 16.0;
            const spacing = 10.0;
            // 列数は最低 3 列を保ち、幅が広いときだけ増やす（行数は 3 のまま）
            final columns = AppLayout.quickPickColumns(constraints.maxWidth);
            final itemsPerPage = columns * 3;
            final showDice = playableItems.isNotEmpty;
            final maxTrackSlots = showDice
                ? itemsPerPage * 3 - 1
                : itemsPerPage * 3;
            final visibleTracks = items.length > maxTrackSlots
                ? items.sublist(0, maxTrackSlots)
                : items;
            // null スロットは最終ページ右下のサイコロ（ランダム再生）タイル
            final slots = <YtmTrack?>[...visibleTracks, if (showDice) null];
            final pages = <List<YtmTrack?>>[
              for (var i = 0; i < slots.length; i += itemsPerPage)
                slots.sublist(i, math.min(i + itemsPerPage, slots.length)),
            ];
            final maxItemsInPage = pages.fold<int>(
              0,
              (prev, page) => math.max(prev, page.length),
            );
            final rows = ((maxItemsInPage + columns - 1) ~/ columns).clamp(
              1,
              3,
            );
            final gridWidth = math.max(
              0.0,
              constraints.maxWidth - horizontalPad * 2,
            );
            final tileSide = math.max(
              64.0,
              (gridWidth - spacing * (columns - 1)) / columns,
            );
            final gridHeight = rows * tileSide + (rows - 1) * spacing;
            final currentPage = _currentPage.clamp(0, pages.length - 1);

            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: gridWidth + horizontalPad * 2,
                ),
                child: Column(
                  children: [
                    SizedBox(
                      height: gridHeight,
                      child: PageView.builder(
                        controller: _pageController,
                        itemCount: pages.length,
                        onPageChanged: (idx) =>
                            setState(() => _currentPage = idx),
                        itemBuilder: (context, pageIdx) {
                          final pageItems = pages[pageIdx];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: horizontalPad,
                            ),
                            child: GridView.builder(
                              physics: const NeverScrollableScrollPhysics(),
                              padding: EdgeInsets.zero,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    crossAxisSpacing: spacing,
                                    mainAxisSpacing: spacing,
                                    childAspectRatio: 1.0,
                                  ),
                              itemCount: pageItems.length,
                              itemBuilder: (context, idx) {
                                final track = pageItems[idx];
                                if (track == null) {
                                  return _SpeedDialDiceTile(
                                    playableItems: playableItems,
                                  );
                                }
                                return _SpeedDialTile(
                                  item: track,
                                  playEpisodesDirectly: widget.isQuickAccess,
                                  isPinned: widget.pinnedKeys.contains(
                                    quickAccessTrackKey(track),
                                  ),
                                );
                              },
                            ),
                          );
                        },
                      ),
                    ),
                    if (pages.length > 1) ...[
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < pages.length; i++)
                            AnimatedContainer(
                              duration: AppMotion.fast,
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              width: i == currentPage ? 16 : 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: i == currentPage
                                    ? context.kotoneTheme.foreground
                                    : context.kotoneTheme.fg(0.28),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SpeedDialTile extends ConsumerStatefulWidget {
  const _SpeedDialTile({
    required this.item,
    this.isPinned = false,
    required this.playEpisodesDirectly,
  });

  final bool playEpisodesDirectly;

  final YtmTrack item;
  final bool isPinned;

  @override
  ConsumerState<_SpeedDialTile> createState() => _SpeedDialTileState();
}

class _SpeedDialTileState extends ConsumerState<_SpeedDialTile> {
  final GlobalKey _artworkKey = GlobalKey();

  Rect? _measureRect() {
    final box = _artworkKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Token of "Not interested" for a quick access item, or null when YouTube
  /// Music does not offer it. Pinned and cached items carry none themselves, so
  /// the current home shelves are searched for the same item.
  String? _notInterestedToken(YtmTrack item) {
    if (!ref.read(authControllerProvider).isSignedIn) return null;
    final own = item.notInterestedToken;
    if (own != null) return own;
    final key = quickAccessHiddenKey(item);
    for (final shelf
        in ref.read(ytmHomeShelvesProvider).value ?? const <YtmShelf>[]) {
      for (final other in shelf.items) {
        final token = other.notInterestedToken;
        if (token != null && quickAccessHiddenKey(other) == key) return token;
      }
    }
    return null;
  }

  /// 3×3タイル長押しは曲／まとまりの統一メニューを出す
  /// （ピン止めは「クイックアクセスに固定」に一本化）。
  Future<void> _showQuickAccessMenu(
    BuildContext context,
    YtmTrack item,
    bool isPinned,
  ) {
    return showYtmItemMenu(
      context,
      ref,
      item,
      notInterestedToken: widget.playEpisodesDirectly
          ? _notInterestedToken(item)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final currentVideoId = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack?.videoId),
    );
    final isCurrent = item.isPlayable && currentVideoId == item.videoId;
    final pinBadgeId = item.videoId.isNotEmpty
        ? item.videoId
        : (item.browseId ?? item.title);

    return TvFocusSurface(
      borderRadius: BorderRadius.circular(10),
      child: TactileScaleTap(
        pressedScale: 0.95,
        child: KeyedSubtree(
          key: _artworkKey,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Material(
              color: context.kotoneTheme.artworkPlaceholderBg,
              child: InkWell(
                onTap: () {
                  if (item.isCollection && item.browseId != null) {
                    unawaited(
                      showYtmBrowseSheet(
                        context,
                        title: item.title,
                        browseId: item.browseId!,
                        artworkUrl: item.artworkUrl,
                        subtitle: item.artist,
                        isPodcastShow: item.isPodcastShow,
                      ),
                    );
                    return;
                  }
                  if (item.isEpisode && !widget.playEpisodesDirectly) {
                    unawaited(showYtmEpisode(context, item));
                    return;
                  }
                  if (item.isPlayable) {
                    final rect = _measureRect();
                    unawaited(
                      ref
                          .read(playerControllerProvider.notifier)
                          // 選んだ 1 曲だけをキューにする（続きは自動再生）。
                          // ミックス項目はミックスの曲群をキューにする（#81）。
                          // サイコロは明示的なシャッフルとして全体をキューにする
                          .playTrack(
                            item,
                            queue:
                                ytmShouldQueueMix(item, inSongMixShelf: false)
                                ? null
                                : [item],
                          ),
                    );
                    ref
                        .read(playerOverlayControllerProvider)
                        .expand(
                          fromArtworkRect: rect,
                          fromRadius: 10.0,
                          showLyrics: false,
                        );
                  }
                },
                onLongPress: () => unawaited(
                  _showQuickAccessMenu(context, item, widget.isPinned),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final side = math.min(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    final art = YtmArtwork(
                      artworkUrl: item.artworkUrl,
                      size: side,
                      borderRadius: BorderRadius.circular(10),
                      fallbackIcon: item.isCollection
                          ? Icons.album_rounded
                          : Icons.music_note_rounded,
                    );
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        art,
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0.38, 1.0],
                                colors: [
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.84),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (widget.isPinned)
                          Positioned(
                            key: Key('quick_access_pin_badge_$pinBadgeId'),
                            top: 6,
                            right: 6,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.62),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.28),
                                  width: 0.8,
                                ),
                              ),
                              child: const Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(
                                  Icons.push_pin_rounded,
                                  size: 12,
                                  color: Color(0xFFFF8099),
                                ),
                              ),
                            ),
                          ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: isCurrent ? 1.0 : 0.0,
                              duration: AppMotion.fast,
                              curve: AppMotion.standard,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.42),
                                ),
                                child: const Center(
                                  child: Icon(
                                    Icons.graphic_eq_rounded,
                                    color: Color(0xFFFF2D55),
                                    size: 28,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 7,
                          right: 7,
                          bottom: 6,
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: isCurrent
                                        ? const Color(0xFFFF8099)
                                        : Colors.white,
                                  ),
                                ),
                              ),
                              if (item.isExplicit && item.isPlayable) ...[
                                const SizedBox(width: 4),
                                ExplicitBadge(
                                  size: 12,
                                  backgroundColor: Colors.white.withValues(
                                    alpha: 0.88,
                                  ),
                                  foregroundColor: Colors.black,
                                ),
                              ],
                              // アルバム・プレイリストは次の画面へ遷移することを示す。
                              if (item.opensCollectionPage)
                                Icon(
                                  Icons.chevron_right_rounded,
                                  key: const Key('quick_access_chevron'),
                                  size: 15,
                                  color: Colors.white.withValues(alpha: 0.86),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 3×3 クイックアクセス最終枠（右下）のサイコロ（ランダム再生）タイル。
class _SpeedDialDiceTile extends ConsumerWidget {
  const _SpeedDialDiceTile({required this.playableItems});

  final List<YtmTrack> playableItems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TactileScaleTap(
      pressedScale: 0.94,
      child: Tooltip(
        message: context.l10n.homeRandomPlay,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('home_speed_dial_dice'),
              onTap: () {
                if (playableItems.isEmpty) return;
                final shuffled = List<YtmTrack>.from(playableItems)..shuffle();
                unawaited(
                  ref
                      .read(playerControllerProvider.notifier)
                      .playQueue(shuffled),
                );
                ref
                    .read(playerOverlayControllerProvider)
                    .expand(showLyrics: false);
              },
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.75, -0.75),
                    radius: 1.35,
                    colors: context.kotoneTheme.isDark
                        ? const [
                            Color(0xFF2B1822),
                            Color(0xFF14131E),
                            Color(0xFF0A0A10),
                          ]
                        : [
                            context.kotoneTheme.accent.withValues(alpha: 0.16),
                            context.kotoneTheme.elevatedBg,
                            context.kotoneTheme.cardBg,
                          ],
                  ),
                ),
                child: CustomPaint(
                  painter: _DiceThreeDotsPainter(
                    dotColor: context.kotoneTheme.isDark
                        ? const Color(0xFFD6D5EC)
                        : context.kotoneTheme.fg(0.76),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DiceThreeDotsPainter extends CustomPainter {
  const _DiceThreeDotsPainter({required this.dotColor});

  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = dotColor
      ..isAntiAlias = true;
    final side = math.min(size.width, size.height);
    final radius = side * 0.105;
    for (final factor in const [0.26, 0.50, 0.74]) {
      canvas.drawCircle(
        Offset(size.width * factor, size.height * factor),
        radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DiceThreeDotsPainter oldDelegate) =>
      oldDelegate.dotColor != dotColor;
}

String _moodDisplayLabel(AppLocalizations l10n, _HomeMood mood) {
  return switch (mood) {
    _HomeMood.all => l10n.homeMoodAll,
    _HomeMood.relax => l10n.homeMoodRelax,
    _HomeMood.workout => l10n.homeMoodWorkout,
    _HomeMood.focus => l10n.homeMoodFocus,
    _HomeMood.energize => l10n.homeMoodEnergize,
    _HomeMood.commute => l10n.homeMoodCommute,
    _HomeMood.sleep => l10n.homeMoodSleep,
  };
}
