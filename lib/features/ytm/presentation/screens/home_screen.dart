import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../data/ytm_quick_access_store.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../widgets/account_settings_button.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_shelf_section.dart';
import '../widgets/ytm_track_tile.dart';

/// YouTube Music × Apple Music 融合ホーム画面（ムードチップ＋3×3スピードダイヤル＋カルーセル棚）。
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const List<String> _moodOptions = [
    'すべて',
    'リラックス',
    'ワークアウト',
    '集中',
    'エナジー',
    '通勤・通学',
    '睡眠',
  ];

  String? _selectedMood;
  final Map<String, List<YtmTrack>> _moodCache = {};
  bool _isLoadingMood = false;
  String? _moodError;
  int _moodRequestGen = 0;

  Future<void> _selectMood(String mood, {bool forceRefresh = false}) async {
    if (mood == 'すべて' || (!forceRefresh && _selectedMood == mood)) {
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

      final diskCached = await cacheStore.loadTracks(scope, 'mood_$mood');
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
          .search('$mood 音楽', filter: YtmSearchFilter.songs);
      if (!mounted || gen != _moodRequestGen) return;
      unawaited(cacheStore.saveTracks(scope, 'mood_$mood', results));
      setState(() {
        _moodCache[mood] = results;
        _isLoadingMood = false;
      });
    } catch (e) {
      if (!mounted || gen != _moodRequestGen) return;
      setState(() {
        _isLoadingMood = false;
        _moodError = 'ムード楽曲を読み込めませんでした: $e';
      });
    }
  }

  Future<void> _refreshMoodSilently(
    String mood, {
    required String scope,
    required int gen,
  }) async {
    try {
      final results = await ref
          .read(ytmInnerTubeClientProvider)
          .search('$mood 音楽', filter: YtmSearchFilter.songs);
      if (!mounted || gen != _moodRequestGen) return;
      unawaited(
        ref
            .read(ytmFeedCacheStoreProvider)
            .saveTracks(scope, 'mood_$mood', results),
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
    final hasTrack = ref.watch(
      playerControllerProvider.select((s) => s.hasMiniPlayerContent),
    );
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: true,
          hasTrack: hasTrack,
        ) +
        MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/branding/app_icon.png',
                width: 28,
                height: 28,
                semanticLabel: 'Kotone',
              ),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: Image(
                key: Key('home_brand_wordmark'),
                image: AssetImage('assets/branding/wordmark.png'),
                height: 24,
                semanticLabel: 'Kotone',
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('home_search_btn'),
            tooltip: '検索',
            onPressed: () {
              ref.read(searchTabFocusTriggerProvider.notifier).trigger();
              context.go('/search');
            },
            icon: const Icon(Icons.search_rounded),
          ),
          const AccountSettingsButton(),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          final mood = _selectedMood;
          if (mood != null) {
            _moodCache.remove(mood);
            await _selectMood(mood, forceRefresh: true);
            return;
          }
          await Future.wait([
            ref.read(ytmHomeShelvesProvider.notifier).refresh(),
            ref
                .read(playerControllerProvider.notifier)
                .refreshPlaybackHistory(),
          ]);
        },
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
    );
  }

  Widget _buildMoodChipBar() {
    final isLiquid = AppGlass.isLiquidGlass;
    return SizedBox(
      height: 46,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        scrollDirection: Axis.horizontal,
        itemCount: _moodOptions.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final label = _moodOptions[index];
          final selected =
              (label == 'すべて' && _selectedMood == null) ||
              _selectedMood == label;
          return TactileScaleTap(
            pressedScale: 0.94,
            child: AnimatedContainer(
              duration: AppMotion.fast,
              curve: AppMotion.standard,
              decoration: BoxDecoration(
                color: selected
                    ? (isLiquid
                          ? Colors.white.withValues(alpha: 0.90)
                          : Colors.white)
                    : Colors.white.withValues(alpha: isLiquid ? 0.14 : 0.10),
                gradient: (!selected && isLiquid)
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
                      ? Colors.white
                      : Colors.white.withValues(alpha: isLiquid ? 0.28 : 0.14),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: Key('home_mood_chip_$label'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => unawaited(_selectMood(label)),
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
                          color: selected
                              ? Colors.black
                              : Colors.white.withValues(alpha: 0.92),
                        ),
                        child: Text(label),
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
    String mood,
    Set<String> pinnedKeys,
  ) {
    final tracks = _moodCache[mood] ?? const <YtmTrack>[];
    final playable = [
      for (final t in tracks)
        if (t.isPlayable) t,
    ];

    if (_isLoadingMood) {
      return Padding(
        key: ValueKey<String>('home_mood_${mood}_loading'),
        padding: const EdgeInsets.symmetric(vertical: 64),
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_moodError != null) {
      return Padding(
        key: ValueKey<String>('home_mood_${mood}_error'),
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Text(_moodError!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            IconButton.filledTonal(
              tooltip: '再読み込み',
              onPressed: () {
                _moodCache.remove(mood);
                unawaited(_selectMood(mood, forceRefresh: true));
              },
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
      );
    }
    if (tracks.isEmpty) {
      return Padding(
        key: ValueKey<String>('home_mood_${mood}_empty'),
        padding: const EdgeInsets.symmetric(vertical: 64),
        child: const Center(child: Text('該当する楽曲が見つかりませんでした')),
      );
    }

    final extraTracks = (playable.isNotEmpty ? tracks.skip(9) : tracks).toList(
      growable: false,
    );
    return Column(
      key: ValueKey<String>('home_mood_${mood}_data_${tracks.length}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (playable.isNotEmpty)
          StaggeredFadeSlide(
            index: 0,
            child: _HomeSpeedDialSection(
              shelf: YtmShelf(
                title: '$mood のスピードダイヤル',
                items: playable.take(9).toList(growable: false),
              ),
              showHeader: true,
              pinnedKeys: pinnedKeys,
            ),
          ),
        if (tracks.length > 9 || playable.isEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              'さらにチェック',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          for (var i = 0; i < extraTracks.length; i++)
            StaggeredFadeSlide(
              index: i.clamp(0, 6),
              beginOffset: const Offset(0, 0.04),
              child: YtmTrackTile(
                track: extraTracks[i],
                queueContext: playable,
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
    return Column(
      key: const ValueKey('home_loading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pinnedTracks.isNotEmpty)
          _HomeSpeedDialSection(
            shelf: YtmShelf(title: 'クイックアクセス', items: pinnedTracks),
            showHeader: false,
            pinnedKeys: pinnedKeys,
          ),
        if (recentTracks.isNotEmpty)
          YtmShelfSection(
            shelf: YtmShelf(
              title: '最近再生した曲',
              items: recentTracks.take(10).toList(growable: false),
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
    return Column(
      key: const ValueKey('home_error'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pinnedTracks.isNotEmpty)
          _HomeSpeedDialSection(
            shelf: YtmShelf(title: 'クイックアクセス', items: pinnedTracks),
            showHeader: false,
            pinnedKeys: pinnedKeys,
          ),
        if (recentTracks.isNotEmpty)
          YtmShelfSection(
            shelf: YtmShelf(
              title: '最近再生した曲',
              items: recentTracks.take(10).toList(growable: false),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 44,
                color: Colors.white.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 12),
              Text(
                'ホームフィードを読み込めませんでした',
                style: Theme.of(context).textTheme.titleSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                '$error',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Colors.white.withValues(alpha: 0.56)),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              IconButton.filledTonal(
                tooltip: '再読み込み',
                onPressed: () => unawaited(
                  ref.read(ytmHomeShelvesProvider.notifier).refresh(),
                ),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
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
    List<YtmShelf> shelves,
  ) {
    final speedDialIndex = _findSpeedDialShelfIndex(shelves);
    final baseSpeedDialItems = speedDialIndex >= 0
        ? shelves[speedDialIndex].items
        : const <YtmTrack>[];
    final shouldTopUpToThreePages =
        baseSpeedDialItems.length + pinnedTracks.length >= 9;
    final fallbackQuickItems = <YtmTrack>[
      ...baseSpeedDialItems,
      if (shouldTopUpToThreePages) ...[
        ...recentTracks,
        for (var i = 0; i < shelves.length; i++)
          if (i != speedDialIndex) ...shelves[i].items,
      ],
    ];
    final quickAccessItems = mergeQuickAccessTracks(
      pinned: pinnedTracks,
      fallbackItems: fallbackQuickItems,
      maxItems: 26,
    );

    if (quickAccessItems.isEmpty && recentTracks.isEmpty && shelves.isEmpty) {
      return const Padding(
        key: ValueKey('home_empty'),
        padding: EdgeInsets.only(top: 100),
        child: Center(child: Text('表示できるおすすめ項目がありません')),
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
              shelf: YtmShelf(title: 'クイックアクセス', items: quickAccessItems),
              showHeader: false,
              pinnedKeys: pinnedKeys,
            ),
          ),
        if (recentTracks.isNotEmpty)
          StaggeredFadeSlide(
            index: staggerOffset++,
            child: YtmShelfSection(
              shelf: YtmShelf(
                title: '最近再生した曲',
                items: recentTracks.take(10).toList(growable: false),
              ),
            ),
          ),
        for (var i = 0; i < shelves.length; i++)
          if (i != speedDialIndex)
            StaggeredFadeSlide(
              index: staggerOffset++,
              child: YtmShelfSection(shelf: shelves[i]),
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
  });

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
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.shelf.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (widget.shelf.browseId != null &&
                    widget.shelf.browseId!.isNotEmpty)
                  IconButton(
                    tooltip: 'すべて表示',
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
              alignment: Alignment.centerLeft,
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
                                  queueContext: playableItems,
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
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.28),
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
    required this.queueContext,
    this.isPinned = false,
  });

  final YtmTrack item;
  final List<YtmTrack> queueContext;
  final bool isPinned;

  @override
  ConsumerState<_SpeedDialTile> createState() => _SpeedDialTileState();
}

class _SpeedDialTileState extends ConsumerState<_SpeedDialTile> {
  final Object _heroTag = Object();
  final GlobalKey _artworkKey = GlobalKey();

  Rect? _measureRect() {
    final box = _artworkKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _showQuickAccessMenu(
    BuildContext context,
    YtmTrack item,
    bool isPinned,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await showSpringBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return Consumer(
          builder: (context, ref, _) {
            final isLiked = ref.watch(
              playerControllerProvider.select(
                (s) => s.likedVideoIds.contains(item.videoId),
              ),
            );
            final dlStatus = ref.watch(
              downloadControllerProvider.select(
                (s) => (
                  downloaded: s.isDownloaded(item.videoId),
                  downloading: s.isDownloading(item.videoId),
                  offlineArt: s.offlineArtworkUrlFor(item.videoId),
                ),
              ),
            );
            final isDownloaded = dlStatus.downloaded;
            final isDownloading = dlStatus.downloading;
            final pinsAsync = ref.watch(ytmQuickAccessPinsProvider);
            final currentPinned =
                pinsAsync.asData?.value.any(
                  (t) => quickAccessTrackKey(t) == quickAccessTrackKey(item),
                ) ??
                isPinned;
            final controller = ref.read(playerControllerProvider.notifier);

            return Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: FrostedGlassSurface(
                borderRadius: BorderRadius.circular(24),
                blurSigma: 26,
                tintColor: AppGlass.isLiquidGlass
                    ? null
                    : const Color(0xFF171720).withValues(alpha: 0.94),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.30),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                        child: Row(
                          children: [
                            YtmArtwork(
                              artworkUrl:
                                  dlStatus.offlineArt ?? item.artworkUrl,
                              size: 50,
                              borderRadius: BorderRadius.circular(10),
                              fallbackIcon: item.isCollection
                                  ? Icons.album_rounded
                                  : Icons.music_note_rounded,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.artist.isNotEmpty
                                        ? item.artist
                                        : (item.subtitle ?? 'YouTube Music'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: Colors.white.withValues(
                                        alpha: 0.66,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: Colors.white12),
                      ListTile(
                        key: const Key('quick_access_pin_action'),
                        leading: Icon(
                          currentPinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          color: currentPinned
                              ? const Color(0xFFFF4D6D)
                              : Colors.white,
                        ),
                        title: Text(
                          currentPinned ? 'ピン止めを解除' : 'クイックアクセスにピン止め',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        onTap: () async {
                          Navigator.of(sheetContext).pop();
                          final nowPinned = await ref
                              .read(ytmQuickAccessPinsProvider.notifier)
                              .togglePin(item);
                          messenger?.showSnackBar(
                            SnackBar(
                              content: Text(
                                nowPinned == currentPinned
                                    ? 'ピン止めの同期に失敗しました'
                                    : (nowPinned
                                          ? '「${item.title}」をクイックアクセスにピン止めしました'
                                          : '「${item.title}」のピン止めを解除しました'),
                              ),
                            ),
                          );
                        },
                      ),
                      if (item.isPlayable) ...[
                        ListTile(
                          leading: const Icon(Icons.play_arrow_rounded),
                          title: const Text('今すぐ再生'),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            unawaited(
                              controller.playTrack(
                                item,
                                queue: widget.queueContext,
                              ),
                            );
                            ref
                                .read(playerOverlayControllerProvider)
                                .expand(showLyrics: false);
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.playlist_play_rounded),
                          title: const Text('次に再生'),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            controller.enqueueNext(item);
                          },
                        ),
                        ListTile(
                          leading: const Icon(Icons.queue_music_rounded),
                          title: const Text('キューに追加'),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            controller.addToQueue(item);
                          },
                        ),
                        ListTile(
                          leading: Icon(
                            isLiked
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: isLiked ? const Color(0xFFFF4D6D) : null,
                          ),
                          title: Text(isLiked ? 'いいね解除' : 'いいね'),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            unawaited(controller.toggleLike(item));
                          },
                        ),
                        ListTile(
                          leading: Icon(
                            isDownloaded
                                ? Icons.delete_outline_rounded
                                : isDownloading
                                ? Icons.cancel_outlined
                                : Icons.download_rounded,
                            color: isDownloaded
                                ? const Color(0xFFFF4D6D)
                                : null,
                          ),
                          title: Text(
                            isDownloaded
                                ? 'ダウンロードを削除'
                                : isDownloading
                                ? 'ダウンロードをキャンセル'
                                : 'オフライン保存（ダウンロード）',
                          ),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            final dl = ref.read(
                              downloadControllerProvider.notifier,
                            );
                            if (isDownloaded) {
                              unawaited(dl.deleteDownload(item.videoId));
                            } else if (isDownloading) {
                              dl.cancelDownload(item.videoId);
                            } else {
                              unawaited(dl.downloadTrack(item));
                            }
                          },
                        ),
                      ] else if (item.isCollection &&
                          item.browseId != null) ...[
                        ListTile(
                          leading: const Icon(Icons.open_in_new_rounded),
                          title: const Text('開く'),
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            unawaited(
                              showYtmBrowseSheet(
                                context,
                                title: item.title,
                                browseId: item.browseId!,
                                artworkUrl: item.artworkUrl,
                                subtitle: item.artist,
                              ),
                            );
                          },
                        ),
                      ],
                      const SizedBox(height: 6),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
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

    return TactileScaleTap(
      pressedScale: 0.95,
      child: KeyedSubtree(
        key: _artworkKey,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Material(
            color: const Color(0xFF171720),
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
                      heroTag: _heroTag,
                    ),
                  );
                  return;
                }
                if (item.isPlayable) {
                  final rect = _measureRect();
                  unawaited(
                    ref
                        .read(playerControllerProvider.notifier)
                        .playTrack(item, queue: widget.queueContext),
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
                      item.isCollection ? Hero(tag: _heroTag, child: art) : art,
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
                    ],
                  );
                },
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
        message: 'ランダム再生',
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
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0.75, -0.75),
                    radius: 1.35,
                    colors: [
                      Color(0xFF2B1822),
                      Color(0xFF14131E),
                      Color(0xFF0A0A10),
                    ],
                  ),
                ),
                child: CustomPaint(
                  painter: _DiceThreeDotsPainter(),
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
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFD6D5EC)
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
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
