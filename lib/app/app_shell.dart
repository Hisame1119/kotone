import 'dart:math' as math;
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
import 'ui_glass.dart';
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
  double _verticalScrollAccum = 0.0;
  int _dragTopOverscrollCount = 0;
  bool _inDragTopOverscroll = false;
  DateTime? _dragTopOverscrollEnteredAt;
  double _dragTopOverscrollPeakUpwardDy = 0.0;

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
      _verticalScrollAccum = 0.0;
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
    _verticalScrollAccum = 0.0;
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

    return Scaffold(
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
                if (notification.metrics.axis == Axis.vertical) {
                  if (notification is ScrollStartNotification &&
                      notification.dragDetails != null) {
                    _dragTopOverscrollCount = 0;
                    _inDragTopOverscroll = false;
                    _dragTopOverscrollEnteredAt = null;
                    _dragTopOverscrollPeakUpwardDy = 0.0;
                  } else if (notification is OverscrollNotification) {
                    if (notification.overscroll < -2.0) {
                      if (notification.dragDetails == null) {
                        // 慣性で上端にぶつかったときに展開
                        _verticalScrollAccum = 0.0;
                        ref.read(appNavBarCollapsedProvider.notifier).expand();
                      } else {
                        if (notification.overscroll <
                            _dragTopOverscrollPeakUpwardDy) {
                          _dragTopOverscrollPeakUpwardDy =
                              notification.overscroll;
                        }
                        if (!_inDragTopOverscroll) {
                          // 指を離さないまま 2 回目のオーバースクロールで必ず展開
                          _inDragTopOverscroll = true;
                          _dragTopOverscrollEnteredAt = DateTime.now();
                          _dragTopOverscrollCount++;
                          if (_dragTopOverscrollCount >= 2) {
                            _verticalScrollAccum = 0.0;
                            ref
                                .read(appNavBarCollapsedProvider.notifier)
                                .expand();
                          }
                        }
                      }
                    }
                  } else if (notification is ScrollUpdateNotification) {
                    final pixels = notification.metrics.pixels;
                    final dy = notification.scrollDelta ?? 0.0;
                    if (notification.dragDetails == null) {
                      // 1) 勢いよくオーバースクロールして短めで離した直後（1回目でも展開）
                      if (_inDragTopOverscroll &&
                          _dragTopOverscrollEnteredAt != null) {
                        final dwellMs = DateTime.now()
                            .difference(_dragTopOverscrollEnteredAt!)
                            .inMilliseconds;
                        final briskRelease =
                            dwellMs <= 260 &&
                            _dragTopOverscrollPeakUpwardDy <= -8.0;
                        _inDragTopOverscroll = false;
                        _dragTopOverscrollEnteredAt = null;
                        _dragTopOverscrollPeakUpwardDy = 0.0;
                        if (briskRelease) {
                          _verticalScrollAccum = 0.0;
                          ref
                              .read(appNavBarCollapsedProvider.notifier)
                              .expand();
                        }
                      }
                      // 2) 慣性（フリック後）で上端のバウンス領域へ突入した瞬間に展開
                      // （丁寧に戻して長めに離した後の跳ね戻り dy > 0 では展開しない）
                      if (pixels < -4.0 && dy < 0) {
                        _verticalScrollAccum = 0.0;
                        ref.read(appNavBarCollapsedProvider.notifier).expand();
                      }
                    } else {
                      if (pixels < -4.0) {
                        if (dy < _dragTopOverscrollPeakUpwardDy) {
                          _dragTopOverscrollPeakUpwardDy = dy;
                        }
                        if (!_inDragTopOverscroll) {
                          _inDragTopOverscroll = true;
                          _dragTopOverscrollEnteredAt = DateTime.now();
                          _dragTopOverscrollCount++;
                          if (_dragTopOverscrollCount >= 2) {
                            _verticalScrollAccum = 0.0;
                            ref
                                .read(appNavBarCollapsedProvider.notifier)
                                .expand();
                          }
                        }
                      } else if (pixels >= 0.0) {
                        if (pixels > 4.0 || dy > 0) {
                          _inDragTopOverscroll = false;
                          _dragTopOverscrollEnteredAt = null;
                          _dragTopOverscrollPeakUpwardDy = 0.0;
                        }
                        if (dy > 0) {
                          _verticalScrollAccum += dy;
                          if (_verticalScrollAccum >= 28.0 && pixels > 36.0) {
                            _verticalScrollAccum = 0.0;
                            ref
                                .read(appNavBarCollapsedProvider.notifier)
                                .setCollapsed(true);
                          }
                        } else if (dy < 0) {
                          _verticalScrollAccum = 0.0;
                        }
                      }
                    }
                  } else if (notification is ScrollEndNotification) {
                    if (_inDragTopOverscroll &&
                        _dragTopOverscrollEnteredAt != null) {
                      final dwellMs = DateTime.now()
                          .difference(_dragTopOverscrollEnteredAt!)
                          .inMilliseconds;
                      if (dwellMs <= 260 &&
                          _dragTopOverscrollPeakUpwardDy <= -8.0) {
                        ref.read(appNavBarCollapsedProvider.notifier).expand();
                      }
                    }
                    _verticalScrollAccum = 0.0;
                    _dragTopOverscrollCount = 0;
                    _inDragTopOverscroll = false;
                    _dragTopOverscrollEnteredAt = null;
                    _dragTopOverscrollPeakUpwardDy = 0.0;
                  }
                }
                return false;
              },
              child: PageView(
                controller: _pageController,
                onPageChanged: (index) {
                  if (_isSyncingPage) return;
                  _verticalScrollAccum = 0.0;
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
            child: const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x00000000),
                      Color(0xBD030306),
                      Color(0xF0030306),
                    ],
                    stops: [0.0, 0.55, 1.0],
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
                final navBar = _FloatingGlassNavBar(
                  pageController: _pageController,
                  selectedIndex: selectedIndex,
                  lowPowerMode: lowPowerMode,
                  enableBlur: opacity >= 0.99,
                  collapsed: navCollapsed,
                  onSelectTab: _selectTab,
                  onExpand: () {
                    _verticalScrollAccum = 0.0;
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

class _FloatingGlassNavBar extends StatelessWidget {
  const _FloatingGlassNavBar({
    required this.pageController,
    required this.selectedIndex,
    required this.lowPowerMode,
    this.enableBlur = true,
    this.collapsed = false,
    required this.onSelectTab,
    required this.onExpand,
  });

  final PageController pageController;
  final int selectedIndex;
  final bool lowPowerMode;
  final bool enableBlur;
  final bool collapsed;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onExpand;

  static const Color _accentColor = Color(0xFFFF2D55);

  IconData _selectedIconFor(int index) {
    switch (index) {
      case 1:
        return Icons.search_rounded;
      case 2:
        return Icons.library_music_rounded;
      default:
        return Icons.home_rounded;
    }
  }

  String _labelFor(int index) {
    switch (index) {
      case 1:
        return '検索';
      case 2:
        return 'ライブラリ';
      default:
        return 'ホーム';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PlayerArtworkLayout.floatingHorizontalMargin,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: PlayerArtworkLayout.floatingMaxWidth,
          ),
          child: LayoutBuilder(
            builder: (context, outerConstraints) {
              final fullWidth = math.min(
                outerConstraints.maxWidth,
                PlayerArtworkLayout.floatingMaxWidth,
              );
              final targetWidth = collapsed
                  ? PlayerArtworkLayout.floatingNavHeight
                  : fullWidth;
              return Align(
                alignment: Alignment.centerLeft,
                child: AnimatedContainer(
                  duration: AppMotion.page,
                  curve: AppMotion.standard,
                  width: targetWidth,
                  height: PlayerArtworkLayout.floatingNavHeight,
                  child: FrostedGlassSurface(
                    key: const Key('floating_glass_nav_bar'),
                    borderRadius: BorderRadius.circular(999),
                    lowPowerMode: lowPowerMode,
                    enableBlur: enableBlur,
                    padding: EdgeInsets.symmetric(
                      horizontal: collapsed ? 0 : 6,
                      vertical: collapsed ? 0 : 4,
                    ),
                    child: LayoutBuilder(
                      builder: (context, innerConstraints) {
                        final showCompact =
                            collapsed || innerConstraints.maxWidth < 160.0;
                        return AnimatedSwitcher(
                          duration: AppMotion.fast,
                          switchInCurve: AppMotion.standard,
                          switchOutCurve: AppMotion.standard,
                          child: showCompact
                              ? Semantics(
                                  key: const ValueKey('nav_bar_collapsed_view'),
                                  button: true,
                                  label: '${_labelFor(selectedIndex)}タブを展開',
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: InkWell(
                                      key: const Key('nav_bar_expand_btn'),
                                      borderRadius: BorderRadius.circular(999),
                                      onTap: onExpand,
                                      child: Center(
                                        child: Icon(
                                          _selectedIconFor(selectedIndex),
                                          size: 24,
                                          color: _accentColor,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : KeyedSubtree(
                                  key: const ValueKey('nav_bar_expanded_view'),
                                  child: AnimatedBuilder(
                                    animation: pageController,
                                    builder: (context, _) {
                                      var page = selectedIndex.toDouble();
                                      if (pageController.hasClients &&
                                          pageController
                                              .position
                                              .haveDimensions) {
                                        page = (pageController.page ?? page)
                                            .clamp(0.0, 2.0);
                                      }
                                      final pillAlignmentX = -1.0 + page;

                                      return Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Align(
                                            alignment: Alignment(
                                              pillAlignmentX,
                                              0.0,
                                            ),
                                            child: FractionallySizedBox(
                                              widthFactor: 1.0 / 3.0,
                                              heightFactor: 1.0,
                                              child: AppGlass.isLiquidGlass
                                                  ? const LiquidGlassPill(
                                                      selected: true,
                                                      child: SizedBox.expand(),
                                                    )
                                                  : DecoratedBox(
                                                      decoration: BoxDecoration(
                                                        color: Colors.white
                                                            .withValues(
                                                              alpha: 0.14,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              999,
                                                            ),
                                                      ),
                                                    ),
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              _NavPillTabItem(
                                                tabKey: const Key(
                                                  'nav_tab_home',
                                                ),
                                                icon: Icons.home_outlined,
                                                selectedIcon:
                                                    Icons.home_rounded,
                                                label: 'ホーム',
                                                selected: selectedIndex == 0,
                                                selectionFactor:
                                                    (1.0 - (page - 0).abs())
                                                        .clamp(0.0, 1.0),
                                                accentColor: _accentColor,
                                                onTap: () => onSelectTab(0),
                                              ),
                                              _NavPillTabItem(
                                                tabKey: const Key(
                                                  'nav_tab_search',
                                                ),
                                                icon: Icons.search_outlined,
                                                selectedIcon:
                                                    Icons.search_rounded,
                                                label: '検索',
                                                selected: selectedIndex == 1,
                                                selectionFactor:
                                                    (1.0 - (page - 1).abs())
                                                        .clamp(0.0, 1.0),
                                                accentColor: _accentColor,
                                                onTap: () => onSelectTab(1),
                                              ),
                                              _NavPillTabItem(
                                                tabKey: const Key(
                                                  'nav_tab_library',
                                                ),
                                                icon: Icons
                                                    .library_music_outlined,
                                                selectedIcon:
                                                    Icons.library_music_rounded,
                                                label: 'ライブラリ',
                                                selected: selectedIndex == 2,
                                                selectionFactor:
                                                    (1.0 - (page - 2).abs())
                                                        .clamp(0.0, 1.0),
                                                accentColor: _accentColor,
                                                onTap: () => onSelectTab(2),
                                              ),
                                            ],
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NavPillTabItem extends StatelessWidget {
  const _NavPillTabItem({
    required this.tabKey,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.selectionFactor,
    required this.accentColor,
    required this.onTap,
  });

  final Key tabKey;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final double selectionFactor;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fgColor = Color.lerp(
      Colors.white.withValues(alpha: 0.72),
      accentColor,
      selectionFactor,
    )!;
    final showSelectedIcon = selectionFactor >= 0.5;

    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        label: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: tabKey,
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Transform.scale(
                    scale: lerpDouble(1.0, 1.06, selectionFactor)!,
                    child: Icon(
                      showSelectedIcon ? selectedIcon : icon,
                      size: 22,
                      color: fgColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.15,
                      fontWeight: (selected || showSelectedIcon)
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: fgColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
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
