import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../data/ytm_innertube_client.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../widgets/account_settings_button.dart';
import '../widgets/ytm_shelf_section.dart';
import '../widgets/ytm_track_tile.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';

/// 検索カテゴリ。表示名は ARB（固有名詞は固定）、検索クエリは
/// 表示言語によらず現行の固定値を使う。
enum _SearchCategory {
  jPop,
  anime,
  hitsChart,
  jRock,
  chillRelax,
  kPop,
  westernPop,
  vocaloid,
}

class _SearchCategoryItem {
  const _SearchCategoryItem({
    required this.category,
    required this.query,
    required this.colors,
    required this.icon,
  });

  final _SearchCategory category;
  final String query;
  final List<Color> colors;
  final IconData icon;
}

/// 検索タブ画面（検索欄直結・アイコンフィルタ・履歴・Apple風2列カラーカテゴリ・発見棚）。
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.onRegisterBackHandler});

  /// Registers this tab's back handler with [AppShell] (non-TV only).
  final void Function(bool Function()? handler)? onRegisterBackHandler;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  static const List<_SearchCategoryItem> _categories = [
    _SearchCategoryItem(
      category: _SearchCategory.jPop,
      query: 'J-Pop',
      colors: [Color(0xFF2563EB), Color(0xFF7C3AED)],
      icon: Icons.music_note_rounded,
    ),
    _SearchCategoryItem(
      category: _SearchCategory.anime,
      query: 'アニメ ソング',
      colors: [Color(0xFFEC4899), Color(0xFFF97316)],
      icon: Icons.auto_awesome_rounded,
    ),
    _SearchCategoryItem(
      category: _SearchCategory.hitsChart,
      query: '最新 ヒットチャート',
      colors: [Color(0xFFE11D48), Color(0xFFFB7185)],
      icon: Icons.trending_up_rounded,
    ),
    _SearchCategoryItem(
      category: _SearchCategory.jRock,
      query: 'J-Rock',
      colors: [Color(0xFF4F46E5), Color(0xFF0EA5E9)],
      icon: Icons.electric_bolt_rounded,
    ),
    _SearchCategoryItem(
      category: _SearchCategory.chillRelax,
      query: 'チル リラックス 音楽',
      colors: [Color(0xFF059669), Color(0xFF14B8A6)],
      icon: Icons.spa_rounded,
    ),
    _SearchCategoryItem(
      category: _SearchCategory.kPop,
      query: 'K-Pop',
      colors: [Color(0xFF9333EA), Color(0xFFEC4899)],
      icon: Icons.stars_rounded,
    ),
    _SearchCategoryItem(
      category: _SearchCategory.westernPop,
      query: '洋楽 ポップス',
      colors: [Color(0xFFD97706), Color(0xFFEF4444)],
      icon: Icons.public_rounded,
    ),
    _SearchCategoryItem(
      category: _SearchCategory.vocaloid,
      query: 'ボカロ ボーカロイド',
      colors: [Color(0xFF06B6D4), Color(0xFF3B82F6)],
      icon: Icons.graphic_eq_rounded,
    ),
  ];

  static const double _filterBarHorizontalPadding = 14;
  static const double _filterBarVerticalPadding = 3;
  static const double _filterChipMinHeight = 34;
  static const double _loadMoreTriggerExtent = 600;
  static const int _maxAutoFillEmptyPages = 3;

  final TextEditingController _queryController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _filterScrollController = ScrollController();
  final Map<YtmSearchFilter, GlobalKey> _filterChipKeys = {
    for (final f in YtmSearchFilter.values) f: GlobalKey(),
  };
  YtmSearchFilter _filter = YtmSearchFilter.songs;
  List<YtmTrack> _results = const [];
  String? _continuation;
  final Set<String> _usedTokens = {};
  Future<bool>? _loadingMore;
  Object? _loadMoreError;
  CancelToken? _searchCancelToken;
  int _autoFillEmptyPages = 0;
  bool _hasSearched = false;
  bool _isSearching = false;
  bool _categoriesExpanded = false;
  bool _isSearchFocused = false;
  Object? _errorMessage;
  int _searchGeneration = 0;

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChanged);
    widget.onRegisterBackHandler?.call(_handleBack);
    _scheduleConsumePendingFocus();
    _scheduleConsumeRequest();
  }

  @override
  void didUpdateWidget(covariant SearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRegisterBackHandler != widget.onRegisterBackHandler) {
      oldWidget.onRegisterBackHandler?.call(null);
      widget.onRegisterBackHandler?.call(_handleBack);
    }
  }

  bool _handleBack() {
    if (!mounted) return false;
    final showBack =
        _isSearchFocused || _hasSearched || _queryController.text.isNotEmpty;
    if (!showBack) return false;
    _exitSearch();
    return true;
  }

  /// Runs a search requested by another screen, such as a hashtag tap.
  void _scheduleConsumeRequest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final query = ref.read(searchRequestProvider.notifier).take();
      if (query == null) return;
      _queryController.text = query;
      setState(() => _filter = YtmSearchFilter.all);
      _scrollFilterToStart();
      unawaited(_executeSearch(query));
    });
  }

  void _scheduleConsumePendingFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(searchTabFocusTriggerProvider.notifier);
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
        notifier.clearPending();
        return;
      }
      if (notifier.consumePending() && _searchFocusNode.canRequestFocus) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  void _onSearchFocusChanged() {
    final focused = _searchFocusNode.hasFocus;
    if (focused != _isSearchFocused && mounted) {
      setState(() => _isSearchFocused = focused);
    }
  }

  final FocusNode _tvBodyFocusGroupNode = FocusNode(
    debugLabel: 'search_tv_body_group',
    skipTraversal: true,
  );

  void _focusTvSearchBody() {
    for (final node in _tvBodyFocusGroupNode.traversalDescendants) {
      if (node.canRequestFocus && !node.skipTraversal) {
        node.requestFocus();
        return;
      }
    }
  }

  void _dismissKeyboard() {
    _searchFocusNode.unfocus();
    if (!ref.read(isTvModeProvider)) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  void _resetSearchState({bool clearResults = true}) {
    _searchCancelToken?.cancel('superseded');
    _searchCancelToken = null;
    _searchGeneration++;
    _loadingMore = null;
    _continuation = null;
    _usedTokens.clear();
    _loadMoreError = null;
    _autoFillEmptyPages = 0;
    if (clearResults) {
      _hasSearched = false;
      _isSearching = false;
      _results = const [];
      _errorMessage = null;
    }
  }

  void _exitSearch() {
    _dismissKeyboard();
    _queryController.clear();
    setState(() => _resetSearchState());
  }

  @override
  void dispose() {
    widget.onRegisterBackHandler?.call(null);
    _searchCancelToken?.cancel('disposed');
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _queryController.dispose();
    _searchFocusNode.dispose();
    _filterScrollController.dispose();
    _tvBodyFocusGroupNode.dispose();
    super.dispose();
  }

  void _scrollFilterIntoView(YtmSearchFilter filter) {
    if (!mounted || !_filterScrollController.hasClients) return;
    final chipContext = _filterChipKeys[filter]?.currentContext;
    if (chipContext == null) return;
    final renderObject = chipContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) return;

    final position = _filterScrollController.position;
    final revealLeading = viewport.getOffsetToReveal(renderObject, 0.0).offset;
    final revealTrailing = viewport.getOffsetToReveal(renderObject, 1.0).offset;
    final current = position.pixels;

    final double target;
    if (revealTrailing > revealLeading) {
      target = revealLeading;
    } else if (current < revealTrailing) {
      target = math.min(
        revealLeading,
        revealTrailing + _filterBarHorizontalPadding,
      );
    } else if (current > revealLeading) {
      target = math.max(
        revealTrailing,
        revealLeading - _filterBarHorizontalPadding,
      );
    } else {
      return;
    }

    _animateFilterScrollTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  void _scrollFilterToStart() {
    if (!mounted || !_filterScrollController.hasClients) return;
    _animateFilterScrollTo(_filterScrollController.position.minScrollExtent);
  }

  void _animateFilterScrollTo(double target) {
    final position = _filterScrollController.position;
    if ((position.pixels - target).abs() < 0.5) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _filterScrollController.jumpTo(target);
      return;
    }
    unawaited(
      _filterScrollController.animateTo(
        target,
        duration: AppMotion.fast,
        curve: AppMotion.standard,
      ),
    );
  }

  static String _resultKey(YtmTrack track) =>
      track.isCollection ? 'b:${track.browseId}' : 'v:${track.videoId}';

  static List<YtmTrack> _dedupeResults(
    List<YtmTrack> existing,
    List<YtmTrack> added,
  ) {
    final seen = {for (final track in existing) _resultKey(track)};
    return [
      ...existing,
      for (final track in added)
        if (seen.add(_resultKey(track))) track,
    ];
  }

  Future<void> _executeSearch(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      setState(() => _resetSearchState());
      return;
    }

    _dismissKeyboard();
    late final int gen;
    late final CancelToken cancelToken;
    setState(() {
      _resetSearchState(clearResults: false);
      gen = _searchGeneration;
      cancelToken = _searchCancelToken = CancelToken();
      _hasSearched = true;
      _isSearching = true;
      _results = const [];
      _errorMessage = null;
    });

    unawaited(
      ref.read(playerControllerProvider.notifier).addSearchQuery(query),
    );

    try {
      final client = ref.read(ytmInnerTubeClientProvider);
      final YtmSearchPage page;
      if (client is YtmSearchPageApi) {
        page = await (client as YtmSearchPageApi).searchPage(
          query,
          filter: _filter,
          cancelToken: cancelToken,
        );
      } else {
        final items = await client.search(
          query,
          filter: _filter,
          cancelToken: cancelToken,
        );
        page = YtmSearchPage(items: items);
      }
      if (!mounted || gen != _searchGeneration) return;
      setState(() {
        _results = _dedupeResults(const [], page.items);
        _continuation = page.continuation;
        _isSearching = false;
      });
    } catch (e) {
      if (!mounted || gen != _searchGeneration) return;
      setState(() {
        _isSearching = false;
        _errorMessage = e;
      });
    }
  }

  Future<bool> _loadMore({bool resetEmptyCap = false}) {
    if (resetEmptyCap) {
      _autoFillEmptyPages = 0;
    }
    final pending = _loadingMore;
    if (pending != null) return pending;
    final token = _continuation;
    if (token == null || _isSearching || _errorMessage != null) {
      return Future.value(false);
    }
    final client = ref.read(ytmInnerTubeClientProvider);
    if (client is! YtmSearchPageApi) {
      return Future.value(false);
    }
    final gen = _searchGeneration;
    final cancelToken = _searchCancelToken;
    final beforeVisibleCount = filterExplicitTracks(
      _results,
      hideExplicit: ref.read(hideExplicitProvider),
    ).length;
    late final Future<bool> future;
    future =
        _fetchMore(
          client as YtmSearchPageApi,
          token,
          gen,
          cancelToken,
          beforeVisibleCount,
        ).whenComplete(() {
          if (!mounted ||
              gen != _searchGeneration ||
              !identical(_loadingMore, future)) {
            return;
          }
          setState(() => _loadingMore = null);
        });
    setState(() {
      _loadingMore = future;
      _loadMoreError = null;
    });
    return future;
  }

  Future<bool> _fetchMore(
    YtmSearchPageApi api,
    String token,
    int gen,
    CancelToken? cancelToken,
    int beforeVisibleCount,
  ) async {
    try {
      final page = await api.fetchSearchContinuation(
        token,
        cancelToken: cancelToken,
      );
      if (!mounted || gen != _searchGeneration) return false;
      _usedTokens.add(token);
      final merged = _dedupeResults(_results, page.items);
      final afterVisibleCount = filterExplicitTracks(
        merged,
        hideExplicit: ref.read(hideExplicitProvider),
      ).length;
      final nextToken =
          page.continuation != null && !_usedTokens.contains(page.continuation)
          ? page.continuation
          : null;
      setState(() {
        _results = merged;
        _continuation = nextToken;
        _autoFillEmptyPages = afterVisibleCount > beforeVisibleCount
            ? 0
            : _autoFillEmptyPages + 1;
      });
      return true;
    } catch (e) {
      if (!mounted || gen != _searchGeneration) return false;
      setState(() => _loadMoreError = e);
      return false;
    }
  }

  void _onSentinelTriggered(int generation) {
    if (!mounted || generation != _searchGeneration) return;
    if (_loadMoreError != null ||
        _autoFillEmptyPages >= _maxAutoFillEmptyPages) {
      return;
    }
    unawaited(_loadMore());
  }

  IconData _filterIcon(YtmSearchFilter f) {
    return switch (f) {
      YtmSearchFilter.all => Icons.grid_view_rounded,
      YtmSearchFilter.songs => Icons.music_note_rounded,
      YtmSearchFilter.videos => Icons.smart_display_outlined,
      YtmSearchFilter.albums => Icons.album_outlined,
      YtmSearchFilter.artists => Icons.person_outline_rounded,
      YtmSearchFilter.playlists => Icons.playlist_play_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(searchRequestProvider, (_, next) {
      if (next != null) _scheduleConsumeRequest();
    });
    ref.listen<int>(searchTabFocusTriggerProvider, (prev, next) {
      if (prev != next) {
        _scheduleConsumePendingFocus();
      }
    });

    final searchHistory = ref.watch(
      playerControllerProvider.select((s) => s.searchHistory),
    );
    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: true,
          miniPlayerCount: miniPlayerCount,
        ) +
        MediaQuery.paddingOf(context).bottom;
    final exploreAsync = ref.watch(ytmExploreShelvesProvider);
    final showBack =
        _isSearchFocused || _hasSearched || _queryController.text.isNotEmpty;
    final surface = context.kotoneTheme;
    final isTvMode = ref.watch(isTvModeProvider);

    if (isTvMode) {
      _searchFocusNode.onKeyEvent = (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          _focusTvSearchBody();
          return KeyEventResult.handled;
        }
        final isRtl = Directionality.of(context) == TextDirection.rtl;
        final toRailKey = isRtl
            ? LogicalKeyboardKey.arrowRight
            : LogicalKeyboardKey.arrowLeft;
        if (event.logicalKey == toRailKey &&
            _queryController.selection.baseOffset <= 0 &&
            _queryController.selection.extentOffset <= 0) {
          final dir = isRtl
              ? TraversalDirection.right
              : TraversalDirection.left;
          if (!node.focusInDirection(dir)) {
            node.unfocus();
            FocusManager.instance.primaryFocus?.focusInDirection(dir);
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      };
    } else if (_searchFocusNode.onKeyEvent != null) {
      _searchFocusNode.onKeyEvent = null;
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 12,
        title: Row(
          children: [
            AnimatedSize(
              duration: AppMotion.fast,
              curve: AppMotion.standard,
              alignment: AlignmentDirectional.centerStart,
              child: AnimatedSwitcher(
                duration: AppMotion.fast,
                switchInCurve: AppMotion.standard,
                switchOutCurve: AppMotion.exit,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.78,
                        end: 1.0,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: showBack
                    ? Padding(
                        key: const ValueKey('search_back_visible'),
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: TactileScaleTap(
                          pressedScale: 0.90,
                          child: IconButton(
                            key: const Key('search_back_button'),
                            tooltip: context.l10n.searchCloseTooltip,
                            padding: EdgeInsets.zero,
                            constraints: kMinTapTargetConstraints,
                            onPressed: _exitSearch,
                            icon: const Icon(
                              Icons.arrow_back_ios_new_rounded,
                              size: 19,
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(
                        key: ValueKey('search_back_hidden'),
                      ),
              ),
            ),
            Expanded(
              child: _SearchFieldPill(
                focused: _isSearchFocused,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: surface.fg(0.65),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        focusNode: _searchFocusNode,
                        textInputAction: TextInputAction.search,
                        style: TextStyle(
                          color: surface.foreground,
                          fontSize: 14.5,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 10,
                          ),
                          hintText: context.l10n.searchHint,
                          hintStyle: TextStyle(
                            color: surface.fg(0.48),
                            fontSize: 14,
                          ),
                          border: InputBorder.none,
                        ),
                        onChanged: (val) {
                          setState(() {
                            if (val.trim().isEmpty &&
                                (_hasSearched || _isSearching)) {
                              _resetSearchState();
                            }
                          });
                        },
                        onSubmitted: (value) {
                          unawaited(_executeSearch(value));
                          if (isTvMode) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _focusTvSearchBody();
                            });
                          }
                        },
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: AppMotion.fast,
                      switchInCurve: AppMotion.standard,
                      switchOutCurve: AppMotion.exit,
                      transitionBuilder: (child, animation) {
                        return FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: Tween<double>(
                              begin: 0.78,
                              end: 1.0,
                            ).animate(animation),
                            child: child,
                          ),
                        );
                      },
                      child: _queryController.text.isNotEmpty
                          ? IconButton(
                              key: const ValueKey('search_clear_visible'),
                              tooltip: context.l10n.commonClearSearch,
                              padding: EdgeInsets.zero,
                              constraints: kMinTapTargetConstraints,
                              onPressed: () {
                                _queryController.clear();
                                setState(() => _resetSearchState());
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('search_clear_empty'),
                            ),
                    ),
                    IconButton(
                      key: const Key('search_execute_button'),
                      tooltip: context.l10n.searchExecuteTooltip,
                      padding: EdgeInsets.zero,
                      constraints: kMinTapTargetConstraints,
                      onPressed: () =>
                          unawaited(_executeSearch(_queryController.text)),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        actions: const [AccountSettingsButton()],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        left: isTvMode,
        right: isTvMode,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _dismissKeyboard,
          child: Focus(
            focusNode: _tvBodyFocusGroupNode,
            skipTraversal: true,
            canRequestFocus: false,
            child: Column(
              children: [
                _buildFilterBar(),
                const Divider(height: 1),
                Expanded(
                  child: SmoothContentSwitcher(
                    alignment: Alignment.topCenter,
                    child: _hasSearched
                        ? _buildSearchResultsBody(bottomInset)
                        : _buildDiscoveryAndHistoryBody(
                            searchHistory,
                            exploreAsync,
                            bottomInset,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterBar() {
    final surface = context.kotoneTheme;
    final baseTextStyle = DefaultTextStyle.of(context).style;
    return SizedBox(
      key: const Key('search_filter_bar'),
      width: double.infinity,
      child: SingleChildScrollView(
        controller: _filterScrollController,
        scrollDirection: Axis.horizontal,
        // Keep the visual pill at least 34pt tall while the tap target stays
        // >= 44pt (3pt vertical padding keeps the bar 50pt tall at default
        // text scale and lets it expand with larger text).
        padding: const EdgeInsets.symmetric(
          horizontal: _filterBarHorizontalPadding,
          vertical: _filterBarVerticalPadding,
        ),
        child: Row(
          children: [
            for (var i = 0; i < YtmSearchFilter.values.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _buildFilterChip(
                context,
                surface,
                baseTextStyle,
                YtmSearchFilter.values[i],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(
    BuildContext context,
    KotoneSurfaceTheme surface,
    TextStyle baseTextStyle,
    YtmSearchFilter f,
  ) {
    final selected = f == _filter;
    final filterLabel = _searchFilterLabel(context.l10n, f);
    final foregroundColor = selected
        ? (surface.isDark ? surface.foreground : surface.accent)
        : surface.fg(0.70);
    void selectFilter() {
      _dismissKeyboard();
      if (_filter == f) {
        _scrollFilterIntoView(f);
        return;
      }
      final hasQuery = _queryController.text.trim().isNotEmpty;
      setState(() {
        _filter = f;
        if (!hasQuery) {
          _resetSearchState();
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _filter == f) _scrollFilterIntoView(f);
      });
      if (hasQuery) {
        unawaited(_executeSearch(_queryController.text));
      }
    }

    return KeyedSubtree(
      key: _filterChipKeys[f],
      child: MinTapTarget(
        key: Key('search_filter_${f.name}'),
        onTap: selectFilter,
        semanticLabel: filterLabel,
        selected: selected,
        child: TactileScaleTap(
          pressedScale: 0.92,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.standard,
            constraints: const BoxConstraints(minHeight: _filterChipMinHeight),
            decoration: BoxDecoration(
              color: selected
                  ? surface.accent.withValues(
                      alpha: surface.isDark ? 0.24 : 0.16,
                    )
                  : surface.fill(0.08),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? surface.accent.withValues(alpha: 0.60)
                    : surface.hairline(0.12),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: selectFilter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_filterIcon(f), size: 18, color: foregroundColor),
                      const SizedBox(width: 6),
                      AnimatedDefaultTextStyle(
                        duration: AppMotion.fast,
                        curve: AppMotion.standard,
                        style: baseTextStyle.copyWith(
                          fontSize: 12.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: foregroundColor,
                        ),
                        child: Text(filterLabel, maxLines: 1, softWrap: false),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDiscoveryAndHistoryBody(
    List<String> history,
    AsyncValue<List<YtmShelf>> exploreAsync,
    double bottomInset,
  ) {
    return RefreshIndicator(
      key: const ValueKey<String>('search_idle'),
      onRefresh: () async {
        await ref.read(ytmExploreShelvesProvider.notifier).refresh();
      },
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: bottomInset),
        children: [
          if (_isSearchFocused && history.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 2),
              child: Row(
                children: [
                  Icon(
                    Icons.history_rounded,
                    size: 18,
                    color: context.kotoneTheme.fg(0.70),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.searchRecentTitle,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.searchClearAllTooltip,
                    onPressed: () => unawaited(
                      ref
                          .read(playerControllerProvider.notifier)
                          .clearSearchHistory(),
                    ),
                    icon: const Icon(Icons.delete_sweep_rounded, size: 20),
                  ),
                ],
              ),
            ),
            for (final term in history)
              ListTile(
                dense: true,
                leading: const Icon(Icons.history_rounded, size: 20),
                title: Text(term),
                trailing: IconButton(
                  tooltip: context.l10n.searchRemoveHistoryTooltip,
                  onPressed: () => unawaited(
                    ref
                        .read(playerControllerProvider.notifier)
                        .removeSearchQuery(term),
                  ),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
                onTap: () {
                  _queryController.text = term;
                  unawaited(_executeSearch(term));
                },
              ),
            Divider(height: 16, color: context.kotoneTheme.hairline(0.12)),
          ],
          _buildCategoryGridSection(context),
          SmoothContentSwitcher(
            alignment: Alignment.topCenter,
            child: exploreAsync.when(
              loading: () => const Padding(
                key: ValueKey('search_explore_loading'),
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (err, _) => Padding(
                key: const ValueKey('search_explore_error'),
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(
                      Icons.explore_off_rounded,
                      size: 40,
                      color: context.kotoneTheme.fg(0.60),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      context.l10n.searchExploreLoadFailed,
                      style: Theme.of(context).textTheme.titleSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    IconButton.filledTonal(
                      tooltip: context.l10n.commonRefresh,
                      onPressed: () => unawaited(
                        ref.read(ytmExploreShelvesProvider.notifier).refresh(),
                      ),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
              data: (rawShelves) {
                final shelves = filterExplicitShelves(
                  rawShelves,
                  hideExplicit: ref.watch(hideExplicitProvider),
                );
                return Column(
                  key: ValueKey<String>(
                    'search_explore_data_${shelves.length}',
                  ),
                  children: [
                    for (var i = 0; i < shelves.length; i++)
                      StaggeredFadeSlide(
                        index: i.clamp(0, 6),
                        child: YtmShelfSection(shelf: shelves[i]),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryGridSection(BuildContext context) {
    final visibleCategories = _categoriesExpanded
        ? _categories
        : _categories.take(4).toList(growable: false);

    return Column(
      key: const Key('search_category_grid'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.searchCategoriesTitle,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: context.kotoneTheme.foreground,
                  ),
                ),
              ),
              TextButton(
                key: const Key('search_category_expand_btn'),
                onPressed: () =>
                    setState(() => _categoriesExpanded = !_categoriesExpanded),
                child: AnimatedSwitcher(
                  duration: AppMotion.fast,
                  switchInCurve: AppMotion.standard,
                  switchOutCurve: AppMotion.exit,
                  child: Text(
                    _categoriesExpanded
                        ? context.l10n.commonCollapse
                        : context.l10n.commonShowAll,
                    key: ValueKey<bool>(_categoriesExpanded),
                  ),
                ),
              ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final crossAxisCount = AppLayout.gridColumns(constraints.maxWidth);
            const spacing = 12.0;
            const cardHeight = 66.0;
            final rows =
                (visibleCategories.length + crossAxisCount - 1) ~/
                crossAxisCount;
            final totalHeight = rows * cardHeight + (rows - 1) * spacing;
            final cellWidth =
                (constraints.maxWidth - 32 - spacing * (crossAxisCount - 1)) /
                crossAxisCount;
            final aspectRatio = (cellWidth / cardHeight).clamp(1.2, 4.0);

            return AnimatedContainer(
              duration: AppMotion.medium,
              curve: AppMotion.standard,
              height: totalHeight,
              clipBehavior: Clip.antiAlias,
              decoration: const BoxDecoration(),
              child: GridView.builder(
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  crossAxisSpacing: spacing,
                  mainAxisSpacing: spacing,
                  childAspectRatio: aspectRatio,
                ),
                itemCount: visibleCategories.length,
                itemBuilder: (context, index) {
                  final cat = visibleCategories[index];
                  return StaggeredFadeSlide(
                    key: ValueKey<String>(
                      'search_cat_anim_${cat.category.name}',
                    ),
                    index: index.clamp(0, 7),
                    beginOffset: const Offset(0, 0.05),
                    child: TactileScaleTap(
                      pressedScale: 0.96,
                      child: Material(
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        color: Colors.transparent,
                        child: InkWell(
                          key: Key('search_category_${cat.category.name}'),
                          onTap: () {
                            _queryController.text = cat.query;
                            _queryController.selection =
                                TextSelection.collapsed(
                                  offset: cat.query.length,
                                );
                            unawaited(_executeSearch(cat.query));
                          },
                          child: Ink(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: cat.colors,
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Stack(
                              children: [
                                Positioned(
                                  right: -8,
                                  bottom: -8,
                                  child: Transform.rotate(
                                    angle: -0.25,
                                    child: Icon(
                                      cat.icon,
                                      size: 52,
                                      color: Colors.white.withValues(
                                        alpha: 0.24,
                                      ),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Align(
                                    alignment: AlignmentDirectional.topStart,
                                    child: Text(
                                      _searchCategoryLabel(
                                        context.l10n,
                                        cat.category,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _buildSearchResultsBody(double bottomInset) {
    final generation = _searchGeneration;
    if (_isSearching) {
      return const Center(
        key: ValueKey('search_loading'),
        child: CircularProgressIndicator(),
      );
    }
    if (_errorMessage != null) {
      return Center(
        key: const ValueKey('search_error'),
        child: AppErrorState(
          message: context.l10n.searchFailed(
            localizeUserError(context.l10n, _errorMessage!),
          ),
          retryTooltip: context.l10n.commonRetry,
          onRetry: () => unawaited(_executeSearch(_queryController.text)),
        ),
      );
    }
    final hideExplicit = ref.watch(hideExplicitProvider);
    final visibleResults = filterExplicitTracks(
      _results,
      hideExplicit: hideExplicit,
    );
    final canAutoLoadMore =
        _continuation != null &&
        _loadingMore == null &&
        _loadMoreError == null &&
        _autoFillEmptyPages < _maxAutoFillEmptyPages;
    final canManualLoadMore =
        _continuation != null &&
        _loadingMore == null &&
        _loadMoreError == null &&
        _autoFillEmptyPages >= _maxAutoFillEmptyPages;

    if (visibleResults.isEmpty) {
      if (_loadingMore != null) {
        return const Center(
          key: ValueKey('search_loading'),
          child: CircularProgressIndicator(),
        );
      }
      if (_loadMoreError != null) {
        return Center(
          key: const ValueKey('search_more_error'),
          child: AppErrorState(
            message: context.l10n.searchFailed(
              localizeUserError(context.l10n, _loadMoreError!),
            ),
            retryButtonKey: const Key('search_more_retry_btn'),
            retryTooltip: context.l10n.commonRetry,
            onRetry: () => unawaited(_loadMore()),
          ),
        );
      }
      if (canAutoLoadMore) {
        return Center(
          key: const ValueKey('search_loading'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              _SearchLoadMoreSentinel(
                key: ValueKey<String>(
                  'search_more_sentinel_${generation}_$_continuation',
                ),
                onTriggered: () => _onSentinelTriggered(generation),
              ),
            ],
          ),
        );
      }
      return Center(
        key: const ValueKey('search_empty'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.l10n.searchNoResults, textAlign: TextAlign.center),
              if (canManualLoadMore) ...[
                const SizedBox(height: 12),
                TextButton(
                  key: const Key('search_load_more_btn'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                  ),
                  onPressed: () => unawaited(_loadMore(resetEmptyCap: true)),
                  child: Text(context.l10n.searchLoadMore),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final hasFooter =
        _loadingMore != null ||
        _loadMoreError != null ||
        canManualLoadMore ||
        canAutoLoadMore;

    return NotificationListener<ScrollNotification>(
      key: ValueKey<String>('search_results_$generation'),
      onNotification: (notification) {
        if (generation != _searchGeneration) return false;
        if (notification.metrics.extentAfter < _loadMoreTriggerExtent &&
            _loadMoreError == null &&
            _autoFillEmptyPages < _maxAutoFillEmptyPages) {
          unawaited(_loadMore());
        }
        return false;
      },
      child: ListView.builder(
        key: ValueKey<String>('search_results_list_$generation'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(0, 8, 0, bottomInset),
        itemCount: visibleResults.length + (hasFooter ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == visibleResults.length) {
            return _buildResultsFooter(
              generation: generation,
              canAutoLoadMore: canAutoLoadMore,
              canManualLoadMore: canManualLoadMore,
            );
          }
          return StaggeredFadeSlide(
            index: index.clamp(0, 6),
            beginOffset: const Offset(0, 0.04),
            child: YtmTrackTile(
              track: visibleResults[index],
              // 検索結果順のキューにせず単曲で再生し、続きは自動再生に任せる。
              queueContext: [visibleResults[index]],
            ),
          );
        },
      ),
    );
  }

  Widget _buildResultsFooter({
    required int generation,
    required bool canAutoLoadMore,
    required bool canManualLoadMore,
  }) {
    if (_loadingMore != null) {
      return const Padding(
        key: Key('search_more_loading'),
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_loadMoreError != null) {
      return AppErrorState(
        key: const Key('search_more_error'),
        message: context.l10n.searchFailed(
          localizeUserError(context.l10n, _loadMoreError!),
        ),
        retryButtonKey: const Key('search_more_retry_btn'),
        retryTooltip: context.l10n.commonRetry,
        onRetry: () => unawaited(_loadMore()),
      );
    }
    if (canManualLoadMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        child: Center(
          child: TextButton(
            key: const Key('search_load_more_btn'),
            style: TextButton.styleFrom(
              minimumSize: const Size(kMinTapTarget, kMinTapTarget),
            ),
            onPressed: () => unawaited(_loadMore(resetEmptyCap: true)),
            child: Text(context.l10n.searchLoadMore),
          ),
        ),
      );
    }
    if (canAutoLoadMore) {
      return _SearchLoadMoreSentinel(
        key: ValueKey<String>(
          'search_more_sentinel_${generation}_$_continuation',
        ),
        onTriggered: () => _onSentinelTriggered(generation),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Search field background with its row of controls on top.
///
/// The pill stays 42 high, while [child] gets [kMinTapTarget] so that the
/// buttons inside are not clipped to the height of the pill.
class _SearchFieldPill extends StatelessWidget {
  const _SearchFieldPill({required this.focused, required this.child});

  static const double _pillHeight = 42;
  static const double _borderWidth = 1;

  final bool focused;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return SizedBox(
      height: kMinTapTarget,
      child: Stack(
        children: [
          Positioned.fill(
            top: (kMinTapTarget - _pillHeight) / 2,
            bottom: (kMinTapTarget - _pillHeight) / 2,
            child: IgnorePointer(
              child: AnimatedContainer(
                key: const Key('search_field_pill'),
                duration: AppMotion.fast,
                curve: AppMotion.standard,
                decoration: BoxDecoration(
                  color: AppGlass.isLiquidGlass
                      ? surface.fill(0.13)
                      : (surface.isDark
                            ? const Color(0xFF1A1A22)
                            : surface.elevatedBg),
                  gradient: AppGlass.isLiquidGlass && surface.isDark
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Colors.white.withValues(alpha: 0.20),
                            Colors.white.withValues(alpha: 0.06),
                          ],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    width: _borderWidth,
                    color: surface.hairline(
                      AppGlass.isLiquidGlass
                          ? (focused ? 0.48 : 0.28)
                          : (focused ? 0.28 : 0.12),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            left: _borderWidth,
            right: _borderWidth,
            child: child,
          ),
        ],
      ),
    );
  }
}

class _SearchLoadMoreSentinel extends StatefulWidget {
  const _SearchLoadMoreSentinel({super.key, required this.onTriggered});

  final VoidCallback onTriggered;

  @override
  State<_SearchLoadMoreSentinel> createState() =>
      _SearchLoadMoreSentinelState();
}

class _SearchLoadMoreSentinelState extends State<_SearchLoadMoreSentinel> {
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onTriggered();
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

String _searchFilterLabel(AppLocalizations l10n, YtmSearchFilter filter) {
  return switch (filter) {
    YtmSearchFilter.all => l10n.searchFilterAll,
    YtmSearchFilter.songs => l10n.searchFilterSongs,
    YtmSearchFilter.videos => l10n.searchFilterVideos,
    YtmSearchFilter.albums => l10n.searchFilterAlbums,
    YtmSearchFilter.artists => l10n.searchFilterArtists,
    YtmSearchFilter.playlists => l10n.searchFilterPlaylists,
  };
}

String _searchCategoryLabel(AppLocalizations l10n, _SearchCategory category) {
  return switch (category) {
    _SearchCategory.jPop => 'J-Pop',
    _SearchCategory.anime => l10n.searchCategoryAnime,
    _SearchCategory.hitsChart => l10n.searchCategoryHitsChart,
    _SearchCategory.jRock => l10n.searchCategoryJRock,
    _SearchCategory.chillRelax => l10n.searchCategoryChillRelax,
    _SearchCategory.kPop => 'K-Pop',
    _SearchCategory.westernPop => l10n.searchCategoryWesternPop,
    _SearchCategory.vocaloid => l10n.searchCategoryVocaloid,
  };
}
