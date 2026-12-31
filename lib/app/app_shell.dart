import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform/tv_platform.dart';
import '../features/auth/presentation/providers/auth_providers.dart';
import '../features/downloads/presentation/providers/download_providers.dart';
import '../features/lyrics/presentation/providers/lyrics_providers.dart';
import '../features/player/presentation/providers/player_overlay_provider.dart';
import '../features/settings/presentation/providers/thermal_power_provider.dart';
import '../features/settings/presentation/sheet/account_sheet.dart';
import '../features/station/presentation/screens/station_screen.dart';
import '../features/station/presentation/widgets/station_mini_player.dart';
import '../features/tv/presentation/widgets/tv_back_coordinator.dart';
import '../features/tv/presentation/widgets/tv_nav_rail.dart';
import '../features/ytm/presentation/providers/ytm_providers.dart';
import '../features/ytm/presentation/screens/home_screen.dart';
import '../features/ytm/presentation/screens/library_screen.dart';
import '../features/ytm/presentation/screens/search_screen.dart';
import '../l10n/app_l10n.dart';
import 'app_messages.dart';
import 'app_theme.dart';
import 'floating_glass_nav_bar.dart';
import 'nav_bar_scroll_tracker.dart';
import 'router.dart';
import 'ui_motion.dart';

/// 横スワイプ連動の 3 タブ（ホーム・検索・ライブラリ）統合シェル。
///
/// ホームの左隣（横スワイプの左端）にステーションページを置く。タブの番号
/// （0=ホーム、1=検索、2=ライブラリ）は変えず、ステーションは
/// [stationTabIndex]。横スワイプのページ番号はタブ番号 + 1。
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.targetTabIndex});

  /// ステーションページを表す [targetTabIndex]。
  static const int stationTabIndex = -1;

  /// 横スワイプでタブより左にあるページの数（ステーション）。
  static const int leadingPageCount = 1;

  static int pageIndexForTab(int tabIndex) => tabIndex + leadingPageCount;

  static int tabIndexForPage(int pageIndex) => pageIndex - leadingPageCount;

  final int targetTabIndex;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const List<String> _tabPaths = ['/home', '/search', '/library'];

  static String _pathForTab(int tabIndex) =>
      tabIndex == AppShell.stationTabIndex ? '/station' : _tabPaths[tabIndex];

  late final PageController _pageController;
  late final TvBackCoordinator _tvBackCoordinator;
  ProviderSubscription<({bool ready, bool signedIn, String scope})>?
  _authWarmUpSubscription;
  bool _warmedOnce = false;
  bool _isSyncingPage = false;
  int _pageSyncGen = 0;
  bool Function()? _searchBackHandler;
  bool Function()? _stationBackHandler;
  final NavBarScrollTracker _navScrollTracker = NavBarScrollTracker();
  final FocusNode _tvRailFocusGroupNode = FocusNode(
    debugLabel: 'tv_rail_group',
    skipTraversal: true,
  );
  final FocusScopeNode _tvContentFocusGroupNode = FocusScopeNode(
    debugLabel: 'tv_content_scope',
  );
  late final Map<TvRailDestination, FocusNode> _tvRailDestinationNodes = {
    for (final dest in TvRailDestination.values)
      dest: FocusNode(debugLabel: 'tv_rail_${dest.name}'),
  };

  @override
  void initState() {
    super.initState();
    _tvBackCoordinator = ref.read(tvBackCoordinatorProvider);
    _pageController = PageController(
      initialPage: AppShell.pageIndexForTab(widget.targetTabIndex),
    );
    if (ref.read(isTvModeProvider)) {
      _tvBackCoordinator.registerRail(
        isFocused: () => _tvRailFocusGroupNode.hasFocus,
        focusCurrentItem: _focusCurrentTvRailItem,
      );
    }
    _authWarmUpSubscription = ref.listenManual(
      authControllerProvider.select(
        (s) => (
          ready: !s.isLoading,
          signedIn: s.isSignedIn,
          scope: s.feedCacheScope,
        ),
      ),
      (prev, next) {
        if (!next.ready) return;
        if (_warmedOnce &&
            prev?.ready == next.ready &&
            prev?.signedIn == next.signedIn &&
            prev?.scope == next.scope) {
          return;
        }
        _warmedOnce = true;
        _warmUpAllTabs(signedIn: next.signedIn);
      },
      fireImmediately: true,
    );
  }

  void _warmUpAllTabs({required bool signedIn}) {
    ref.read(downloadControllerProvider);
    ref.read(ytmHomeShelvesProvider);
    ref.read(ytmExploreShelvesProvider);
    if (signedIn) {
      ref.read(ytmAccountLibraryProvider);
      ref.read(ytmAccountLikedSongsProvider);
    }
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetTabIndex != widget.targetTabIndex) {
      final isTvMode = ref.read(isTvModeProvider);
      _navScrollTracker.resetAccumulation();
      ref.read(appNavBarCollapsedProvider.notifier).expand();
      if (widget.targetTabIndex != 1) {
        ref.read(searchTabFocusTriggerProvider.notifier).clearPending();
        if (!isTvMode) {
          FocusManager.instance.primaryFocus?.unfocus();
        }
      }
      if (!isTvMode && _pageController.hasClients) {
        final targetPage = AppShell.pageIndexForTab(widget.targetTabIndex);
        final currentPage = _pageController.page?.round();
        if (currentPage == targetPage) return;
        final gen = ++_pageSyncGen;
        _isSyncingPage = true;
        _pageController
            .animateToPage(
              targetPage,
              duration: AppMotion.medium,
              curve: AppMotion.standard,
            )
            .whenComplete(() {
              if (_pageSyncGen == gen) {
                _isSyncingPage = false;
              }
            });
      }
    }
  }

  @override
  void dispose() {
    _tvBackCoordinator.unregisterRail(_focusCurrentTvRailItem);
    for (final node in _tvRailDestinationNodes.values) {
      node.dispose();
    }
    _tvRailFocusGroupNode.dispose();
    _tvContentFocusGroupNode.dispose();
    _authWarmUpSubscription?.close();
    _pageController.dispose();
    super.dispose();
  }

  void _focusCurrentTvRailItem() {
    final dest = TvRailDestination.fromTabIndex(widget.targetTabIndex);
    _tvRailDestinationNodes[dest]?.requestFocus();
  }

  void _focusTvContentFirst() {
    for (final node in _tvContentFocusGroupNode.traversalDescendants) {
      if (node.canRequestFocus && !node.skipTraversal) {
        node.requestFocus();
        return;
      }
    }
  }

  KeyEventResult _handleTvContentKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final toRailKey = isRtl
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowLeft;
    if (event.logicalKey != toRailKey) return KeyEventResult.ignored;

    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return KeyEventResult.ignored;
    // Allow editable text fields to handle cursor movement before escaping to
    // the rail (SearchScreen handles offset-0 escape explicitly).
    if (primary.context?.findAncestorStateOfType<EditableTextState>() != null ||
        primary.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final dir = isRtl ? TraversalDirection.right : TraversalDirection.left;
    final moved = primary.focusInDirection(dir);
    if (!moved) {
      _focusCurrentTvRailItem();
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  Future<void> _openTvSettingsSheet() async {
    final savedFocus = FocusManager.instance.primaryFocus;
    final rootContext = ref.read(rootNavigatorKeyProvider).currentContext;
    if (rootContext == null || !rootContext.mounted) return;
    await showAccountSheet(rootContext, openSettings: true);
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (savedFocus != null &&
          savedFocus.context != null &&
          savedFocus.canRequestFocus) {
        savedFocus.requestFocus();
      } else {
        _focusCurrentTvRailItem();
      }
    });
  }

  void _registerSearchBackHandler(bool Function()? handler) {
    _searchBackHandler = handler;
  }

  void _registerStationBackHandler(bool Function()? handler) {
    _stationBackHandler = handler;
  }

  void _handleNonTvBack() {
    if (widget.targetTabIndex == AppShell.stationTabIndex) {
      if (_stationBackHandler?.call() == true) return;
      _selectTab(0);
      return;
    }
    if (widget.targetTabIndex == 1) {
      if (_searchBackHandler?.call() == true) return;
      _selectTab(0);
      return;
    }
    if (widget.targetTabIndex != 0) {
      _selectTab(0);
    }
  }

  void _selectTab(int index) {
    final isTvMode = ref.read(isTvModeProvider);
    _navScrollTracker.resetAccumulation();
    ref.read(appNavBarCollapsedProvider.notifier).expand();
    ref.read(searchTabFocusTriggerProvider.notifier).clearPending();
    if (!isTvMode) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    if (index != widget.targetTabIndex &&
        index >= AppShell.stationTabIndex &&
        index < _tabPaths.length) {
      context.go(_pathForTab(index));
    }
  }

  /// 発熱時の自動省電力の入切を控えめに知らせる（#95）。見た目の変化
  /// （透過の停止）を不具合と区別できるようにする。手動省電力が ON の間は
  /// 見た目が変わらないため知らせない。
  void _onThermalAutoLowPowerChanged(bool? previous, bool next) {
    if (previous == null || previous == next) return;
    if (ref.read(lyricsSettingsProvider).lowPowerMode) return;
    final l10n = context.l10n;
    // タブバー・ミニプレイヤーの上に出し、操作を遮らない。
    final miniPlayerCount = ref.read(miniPlayerCountProvider);
    final navCollapsed = ref.read(appNavBarCollapsedProvider);
    final isTvMode = ref.read(isTvModeProvider);
    final margin = isTvMode
        ? appTvMessageMargin(
            hasTrack: miniPlayerCount > 0,
            collapsedRailWidth: kTvCollapsedRailWidth,
            textDirection: Directionality.of(context),
            extraBottom: PlayerArtworkLayout.stackedMiniExtraHeight(
              miniPlayerCount,
            ),
          )
        : widget.targetTabIndex == AppShell.stationTabIndex
        ? kDefaultAppMessageMargin
        : appMainTabMessageMargin(
            miniPlayerCount: miniPlayerCount,
            navCollapsed: navCollapsed,
          );
    showAppMessage(
      context,
      next ? l10n.thermalLowPowerOnNotice : l10n.thermalLowPowerOffNotice,
      severity: AppMessageSeverity.info,
      iconOverride: Icons.device_thermostat_rounded,
      duration: const Duration(seconds: 4),
      snackBarKey: const Key('thermal_low_power_notice'),
      margin: margin,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      thermalAutoLowPowerProvider,
      _onThermalAutoLowPowerChanged,
    );
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final hasTrack = miniPlayerCount > 0;
    final navCollapsed = ref.watch(appNavBarCollapsedProvider);
    final overlay = ref.watch(playerOverlayControllerProvider);
    final safePadding = MediaQuery.paddingOf(context);
    final selectedIndex = widget.targetTabIndex.clamp(0, 2);
    final surface = context.kotoneTheme;
    final isTvMode = ref.watch(isTvModeProvider);

    if (isTvMode) {
      final railExpanded = ref.watch(tvNavRailExpandedProvider);
      final direction = Directionality.of(context);
      final isRtl = direction == TextDirection.rtl;
      final startOverscan = isRtl ? safePadding.right : safePadding.left;
      final activePageIndex = AppShell.pageIndexForTab(widget.targetTabIndex)
          .clamp(0, 3);
      final tvMessageMargin = appTvMessageMargin(
        hasTrack: hasTrack,
        collapsedRailWidth: kTvCollapsedRailWidth,
        textDirection: direction,
        extraBottom: PlayerArtworkLayout.stackedMiniExtraHeight(
          miniPlayerCount,
        ),
      );

      final tabChildren = <Widget>[
        AppMessageInsets(
          margin: tvMessageMargin,
          child: StationScreen(
            isPageVisible: widget.targetTabIndex == AppShell.stationTabIndex,
          ),
        ),
        AppMessageInsets(margin: tvMessageMargin, child: const HomeScreen()),
        AppMessageInsets(margin: tvMessageMargin, child: const SearchScreen()),
        AppMessageInsets(margin: tvMessageMargin, child: const LibraryScreen()),
      ];

      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            unawaited(ref.read(tvBackCoordinatorProvider).handleBack(context));
          }
        },
        child: Scaffold(
          key: const Key('tv_unified_app_shell'),
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: startOverscan + kTvCollapsedRailWidth,
                  ),
                  child: MediaQuery.removePadding(
                    context: context,
                    removeLeft: !isRtl,
                    removeRight: isRtl,
                    child: FocusScope(
                      node: _tvContentFocusGroupNode,
                      onFocusChange: (hasFocus) {
                        if (hasFocus &&
                            _tvContentFocusGroupNode.hasPrimaryFocus) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted &&
                                _tvContentFocusGroupNode.hasPrimaryFocus) {
                              _focusTvContentFirst();
                            }
                          });
                        }
                      },
                      onKeyEvent: _handleTvContentKeyEvent,
                      child: IndexedStack(
                        key: const Key('tv_app_shell_indexed_stack'),
                        index: activePageIndex,
                        children: [
                          for (var i = 0; i < tabChildren.length; i++)
                            ExcludeFocus(
                              excluding: i != activePageIndex,
                              child: tabChildren[i],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (railExpanded)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _focusTvContentFirst,
                    child: ColoredBox(
                      key: const Key('tv_nav_rail_scrim'),
                      color: Colors.black.withValues(alpha: 0.40),
                    ),
                  ),
                ),
              PositionedDirectional(
                start: 0,
                top: 0,
                bottom: 0,
                child: TvNavRail(
                  activeTabIndex: widget.targetTabIndex,
                  onSelectTab: _selectTab,
                  onOpenSettings: () => unawaited(_openTvSettingsSheet()),
                  onMoveFocusToContent: _focusTvContentFirst,
                  railFocusGroupNode: _tvRailFocusGroupNode,
                  destinationFocusNodes: _tvRailDestinationNodes,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final isOnHomeTab = widget.targetTabIndex == 0;
    return PopScope(
      canPop: isOnHomeTab,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !isOnHomeTab) {
          _handleNonTvBack();
        }
      },
      child: Scaffold(
        // キーボードが出てもタブの位置は変えない（タブをキーボードの上に
        // 乗せない）。各画面の中身は自分の Scaffold でキーボードを避ける。
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollStartNotification &&
                      notification.dragDetails != null &&
                      notification.metrics.axis == Axis.horizontal &&
                      widget.targetTabIndex == 1) {
                    FocusManager.instance.primaryFocus?.unfocus();
                  }
                  _navScrollTracker.handle(
                    notification,
                    expand: () =>
                        ref.read(appNavBarCollapsedProvider.notifier).expand(),
                    collapse: () => ref
                        .read(appNavBarCollapsedProvider.notifier)
                        .setCollapsed(true),
                  );
                  return false;
                },
                child: PageView(
                  key: const Key('app_shell_page_view'),
                  controller: _pageController,
                  onPageChanged: (page) {
                    if (_isSyncingPage) return;
                    final index = AppShell.tabIndexForPage(page);
                    _navScrollTracker.resetAccumulation();
                    ref.read(appNavBarCollapsedProvider.notifier).expand();
                    if (index != 1) {
                      FocusManager.instance.primaryFocus?.unfocus();
                    }
                    if (index != widget.targetTabIndex &&
                        index >= AppShell.stationTabIndex &&
                        index < _tabPaths.length) {
                      context.go(_pathForTab(index));
                    }
                  },
                  children: [
                    AppMessageInsets(
                      margin: kDefaultAppMessageMargin,
                      child: _KeepAliveTab(
                        child: StationScreen(
                          isPageVisible:
                              widget.targetTabIndex == AppShell.stationTabIndex,
                          onRegisterBackHandler: _registerStationBackHandler,
                        ),
                      ),
                    ),
                    AppMessageInsets(
                      margin: appMainTabMessageMargin(
                        miniPlayerCount: miniPlayerCount,
                        navCollapsed: navCollapsed,
                      ),
                      child: const _KeepAliveTab(child: HomeScreen()),
                    ),
                    AppMessageInsets(
                      margin: appMainTabMessageMargin(
                        miniPlayerCount: miniPlayerCount,
                        navCollapsed: navCollapsed,
                      ),
                      child: _KeepAliveTab(
                        child: SearchScreen(
                          onRegisterBackHandler: _registerSearchBackHandler,
                        ),
                      ),
                    ),
                    AppMessageInsets(
                      margin: appMainTabMessageMargin(
                        miniPlayerCount: miniPlayerCount,
                        navCollapsed: navCollapsed,
                      ),
                      child: const _KeepAliveTab(child: LibraryScreen()),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedPositioned(
              duration: AppMotion.page,
              curve: AppMotion.standard,
              left: 0,
              right: 0,
              bottom: 0,
              height:
                  safePadding.bottom +
                  appBottomChromeHeight(
                    miniPlayerCount: miniPlayerCount,
                    navCollapsed: navCollapsed,
                  ),
              child: IgnorePointer(
                child: _TabsChromeVisibility(
                  pageController: _pageController,
                  initialPage: AppShell.pageIndexForTab(widget.targetTabIndex),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          surface.scaffoldBg.withValues(alpha: 0.0),
                          surface.navGradientMid,
                          surface.navGradientEnd,
                        ],
                        stops: const [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom:
                  safePadding.bottom +
                  PlayerArtworkLayout.floatingNavBottomMargin,
              child: ValueListenableBuilder<double>(
                valueListenable: overlay.progressListenable,
                builder: (context, progress, _) {
                  final dismiss = (1.0 - progress).clamp(0.0, 1.0);
                  if (hasTrack && dismiss <= 0.01) {
                    return const SizedBox.shrink();
                  }
                  final double slideY;
                  final double opacity;
                  if (!hasTrack) {
                    slideY = 0.0;
                    opacity = 1.0;
                  } else if (dismiss <= 0.25) {
                    final k = dismiss / 0.25;
                    slideY = lerpDouble(60.0, 50.0, k)!;
                    opacity = lerpDouble(0.0, 0.2, k)!;
                  } else {
                    final k = (dismiss - 0.25) / 0.75;
                    slideY = lerpDouble(50.0, 0.0, k)!;
                    final opK = ((dismiss - 0.25) / 0.45).clamp(0.0, 1.0);
                    opacity = lerpDouble(0.2, 1.0, opK)!;
                  }
                  final navBar = FloatingGlassNavBar(
                    pageController: _pageController,
                    leadingPageCount: AppShell.leadingPageCount,
                    selectedIndex: selectedIndex,
                    lowPowerMode: lowPowerMode,
                    enableBlur: opacity >= 0.99,
                    collapsed: navCollapsed,
                    onSelectTab: _selectTab,
                    onExpand: () {
                      _navScrollTracker.resetAccumulation();
                      ref.read(appNavBarCollapsedProvider.notifier).expand();
                    },
                  );
                  return _TabsChromeVisibility(
                    pageController: _pageController,
                    initialPage: AppShell.pageIndexForTab(
                      widget.targetTabIndex,
                    ),
                    child: IgnorePointer(
                      ignoring: hasTrack && progress > 0.15,
                      child: Opacity(
                        opacity: opacity,
                        child: Transform.translate(
                          offset: Offset(0, slideY),
                          child: navBar,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// タブバーと下端のグラデーションを、ステーションページへ横スワイプする
/// 量に合わせて消す（ステーションページ自体がプレイヤーのため）。
class _TabsChromeVisibility extends StatelessWidget {
  const _TabsChromeVisibility({
    required this.pageController,
    required this.initialPage,
    required this.child,
  });

  final PageController pageController;
  final int initialPage;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pageController,
      child: child,
      builder: (context, child) {
        var page = initialPage.toDouble();
        if (pageController.hasClients &&
            pageController.position.haveDimensions) {
          page = pageController.page ?? page;
        }
        // ページ 0 がステーション、1 がホーム。
        final visibility = page.clamp(0.0, 1.0);
        if (visibility <= 0.01) {
          return const SizedBox.shrink(key: Key('tabs_chrome_hidden'));
        }
        return IgnorePointer(
          ignoring: visibility < 0.5,
          child: Opacity(opacity: visibility, child: child),
        );
      },
    );
  }
}

class _KeepAliveTab extends StatefulWidget {
  const _KeepAliveTab({required this.child});

  final Widget child;

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
