import 'dart:ui' show lerpDouble;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/auth/presentation/providers/auth_providers.dart';
import '../features/downloads/presentation/providers/download_providers.dart';
import '../features/lyrics/presentation/providers/lyrics_providers.dart';
import '../features/player/presentation/providers/player_overlay_provider.dart';
import '../features/player/presentation/providers/player_providers.dart';
import '../features/ytm/presentation/providers/ytm_providers.dart';
import '../features/ytm/presentation/screens/home_screen.dart';
import '../features/ytm/presentation/screens/library_screen.dart';
import '../features/ytm/presentation/screens/search_screen.dart';
import 'app_theme.dart';
import 'floating_glass_nav_bar.dart';
import 'nav_bar_scroll_tracker.dart';
import 'ui_motion.dart';

/// 横スワイプ連動の 3 タブ（ホーム・検索・ライブラリ）統合シェル。
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.targetTabIndex});

  final int targetTabIndex;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const List<String> _tabPaths = ['/home', '/search', '/library'];

  late final PageController _pageController;
  ProviderSubscription<({bool ready, bool signedIn, String scope})>?
  _authWarmUpSubscription;
  bool _warmedOnce = false;
  bool _isSyncingPage = false;
  int _pageSyncGen = 0;
  final NavBarScrollTracker _navScrollTracker = NavBarScrollTracker();

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: widget.targetTabIndex);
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
      _navScrollTracker.resetAccumulation();
      ref.read(appNavBarCollapsedProvider.notifier).expand();
      if (widget.targetTabIndex != 1) {
        ref.read(searchTabFocusTriggerProvider.notifier).clearPending();
        FocusManager.instance.primaryFocus?.unfocus();
      }
      if (_pageController.hasClients) {
        final currentPage = _pageController.page?.round();
        if (currentPage == widget.targetTabIndex) return;
        final gen = ++_pageSyncGen;
        _isSyncingPage = true;
        _pageController
            .animateToPage(
              widget.targetTabIndex,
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
    _authWarmUpSubscription?.close();
    _pageController.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    _navScrollTracker.resetAccumulation();
    ref.read(appNavBarCollapsedProvider.notifier).expand();
    ref.read(searchTabFocusTriggerProvider.notifier).clearPending();
    FocusManager.instance.primaryFocus?.unfocus();
    if (index != widget.targetTabIndex &&
        index >= 0 &&
        index < _tabPaths.length) {
      context.go(_tabPaths[index]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lowPowerMode = ref.watch(
      lyricsSettingsProvider.select((s) => s.lowPowerMode),
    );
    final hasTrack = ref.watch(
      playerControllerProvider.select((s) => s.hasMiniPlayerContent),
    );
    final navCollapsed = ref.watch(appNavBarCollapsedProvider);
    final overlay = ref.watch(playerOverlayControllerProvider);
    final safePadding = MediaQuery.paddingOf(context);
    final selectedIndex = widget.targetTabIndex.clamp(0, 2);
    final surface = context.kotoneTheme;

    return Scaffold(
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
                controller: _pageController,
                onPageChanged: (index) {
                  if (_isSyncingPage) return;
                  _navScrollTracker.resetAccumulation();
                  ref.read(appNavBarCollapsedProvider.notifier).expand();
                  if (index != 1) {
                    FocusManager.instance.primaryFocus?.unfocus();
                  }
                  if (index != widget.targetTabIndex &&
                      index >= 0 &&
                      index < _tabPaths.length) {
                    context.go(_tabPaths[index]);
                  }
                },
                children: const [
                  _KeepAliveTab(child: HomeScreen()),
                  _KeepAliveTab(child: SearchScreen()),
                  _KeepAliveTab(child: LibraryScreen()),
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
                ((hasTrack && !navCollapsed) ? 168.0 : 88.0),
            child: IgnorePointer(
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
                return IgnorePointer(
                  ignoring: hasTrack && progress > 0.15,
                  child: Opacity(
                    opacity: opacity,
                    child: Transform.translate(
                      offset: Offset(0, slideY),
                      child: navBar,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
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
