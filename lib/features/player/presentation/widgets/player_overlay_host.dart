import 'dart:async';

import 'dart:ui' show lerpDouble;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/floating_glass_nav_bar.dart';
import '../../../../app/nav_bar_scroll_tracker.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../cast/presentation/cast_sheet.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../../tv/presentation/widgets/tv_nav_rail.dart';
import '../../../ytm/domain/video_pairing_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../providers/player_overlay_provider.dart';
import '../providers/player_providers.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../screens/full_screen_player_screen.dart';
import 'mini_player.dart';
import 'sleep_timer_sheet.dart';
import 'video_surface_view.dart';
import '../../../station/presentation/controllers/station_controller.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';
import '../providers/playback_owner_provider.dart';

/// ルート全体の上でミニプレイヤー・全画面プレイヤー・サムネイル飛行遷移を一元管理するホスト。
class PlayerOverlayHost extends ConsumerStatefulWidget {
  const PlayerOverlayHost({
    super.key,
    required this.location,
    this.routeExtra,
    required this.child,
  });

  /// Whether the active shell route is `/station`.
  ///
  /// Defaults to `true` when [PlayerOverlayHost] is not an ancestor (e.g.
  /// standalone `StationScreen` widget tests).
  static bool isOnStationPageOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<_StationRouteActiveScope>()
            ?.onStationPage ??
        true;
  }

  final String location;

  /// 今の画面に渡された引数（`GoRouterState.extra`）。同じ種類の画面へ移ったとき
  /// （別のアーティスト画面へ、など）を見分けるのに使う。
  final Object? routeExtra;
  final Widget child;

  @override
  ConsumerState<PlayerOverlayHost> createState() => _PlayerOverlayHostState();
}

class _PlayerOverlayHostState extends ConsumerState<PlayerOverlayHost>
    with TickerProviderStateMixin {
  final GlobalKey _hostKey = GlobalKey();
  late final AnimationController _expandController;
  late final AnimationController _miniAppearController;
  late final Animation<double> _miniAppearCurve;
  late final PlayerOverlayController _overlayController;
  FocusNode? _tvFocusBeforeExpand;
  double _lastExpandProgress = 0.0;

  static const List<String> _tabPaths = ['/home', '/search', '/library'];

  /// プレイリスト・アーティスト画面で出す下部タブバーが折りたたまれているか。
  /// 画面に入るたびに折りたたんだ状態から始める。
  bool _subNavCollapsed = true;
  final NavBarScrollTracker _subNavScrollTracker = NavBarScrollTracker();

  /// サブ画面のタブバーで選択中として表示するタブ（最後にいたタブ画面）。
  int _lastMainTabIndex = 0;

  /// 下部タブバーを（折りたたんだ形で）出すサブ画面か。
  static bool showsSubRouteNav(String location) => const {
    '/browse',
    '/artist',
    '/history',
    '/episode',
    '/podcast',
  }.contains(location);

  @override
  void didUpdateWidget(covariant PlayerOverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final movedToAnotherPage =
        oldWidget.location != widget.location ||
        !identical(oldWidget.routeExtra, widget.routeExtra);
    if (widget.location == '/station') _stationExiting = false;
    if (movedToAnotherPage && showsSubRouteNav(widget.location)) {
      _subNavCollapsed = true;
      _subNavScrollTracker.resetAccumulation();
    }
  }

  /// Whether the station mini-player is mid-way through a swipe-dismiss exit animation.
  bool _stationExiting = false;

  /// Latest `canHandlePop` reported by the nested `ShellRoute` navigator.
  /// Included in the root-side [PopScope] so root-navigator transitions (player
  /// collapse or root modal dismissal) do not clobber
  /// `SystemNavigator.setFrameworkHandlesBack(true)` on non-home tabs or
  /// sub-routes.
  bool _shellCanHandlePop = false;
  bool _backHandledInMicrotask = false;

  bool _onShellNavigationNotification(NavigationNotification notification) {
    final next = notification.canHandlePop;
    if (_shellCanHandlePop != next) {
      _shellCanHandlePop = next;
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      } else if (mounted) {
        setState(() {});
      }
    }
    return false;
  }

  bool _consumePhonePlayerBack(PlayerOverlayController overlay) {
    if (_backHandledInMicrotask) return true;
    _backHandledInMicrotask = true;
    scheduleMicrotask(() => _backHandledInMicrotask = false);
    if (overlay.closeDrawerIfOpen()) return true;
    overlay.collapse();
    return true;
  }

  Future<bool> _handlePhonePlayerBack() async {
    if (!mounted || ref.read(isTvModeProvider)) return false;
    final currentTrack = ref.read(playerControllerProvider).currentTrack;
    final overlay = ref.read(playerOverlayControllerProvider);
    if (currentTrack == null || !overlay.isOpenForBack) return false;
    if (Navigator.maybeOf(context, rootNavigator: true)?.canPop() ?? false) {
      return false;
    }
    return _consumePhonePlayerBack(overlay);
  }

  void _setStationExiting(bool exiting) {
    if (!mounted || _stationExiting == exiting) return;
    setState(() => _stationExiting = exiting);
  }

  /// Return playback ownership to the song player once full-screen expansion finishes (#252).
  /// When the user drags all the way to the top without releasing, the mini-player unmounts
  /// before onVerticalDragEnd fires, so this status listener catches that path.
  void _onExpandStatusChanged(AnimationStatus status) {
    // animateTo(0.0) also reports completed when collapsing, so check the value too.
    if (status != AnimationStatus.completed || _expandController.value < 1.0) {
      return;
    }
    if (_stationExiting && mounted) {
      setState(() => _stationExiting = false);
    }
    unawaited(ref.read(playbackOwnerProvider.notifier).takeForSong());
  }

  void _setSubNavCollapsed(bool collapsed) {
    if (!mounted || _subNavCollapsed == collapsed) return;
    setState(() => _subNavCollapsed = collapsed);
  }

  void _selectTabFromSubRoute(int index) {
    if (index < 0 || index >= _tabPaths.length) return;
    // サブ画面を閉じて、そのタブの最初の画面へ移る
    GoRouter.of(context).go(_tabPaths[index]);
  }

  @override
  void initState() {
    super.initState();
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    )..addStatusListener(_onExpandStatusChanged);
    final hasInitialTrack = ref
        .read(playerControllerProvider)
        .hasMiniPlayerContent;
    _miniAppearController = AnimationController(
      vsync: this,
      duration: AppMotion.medium,
      value: hasInitialTrack ? 1.0 : 0.0,
    );
    _miniAppearCurve = CurvedAnimation(
      parent: _miniAppearController,
      curve: AppMotion.standard,
    );
    _overlayController = ref.read(playerOverlayControllerProvider)
      ..attach(_expandController);
    _expandController.addListener(_onExpandProgressChanged);
  }

  void _onExpandProgressChanged() {
    final current = _expandController.value;
    if (ref.read(isTvModeProvider)) {
      if (_lastExpandProgress <= 0.01 && current > 0.01) {
        _tvFocusBeforeExpand = FocusManager.instance.primaryFocus;
      } else if (_lastExpandProgress > 0.01 && current <= 0.01) {
        final saved = _tvFocusBeforeExpand;
        _tvFocusBeforeExpand = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (saved != null && saved.context != null && saved.canRequestFocus) {
            saved.requestFocus();
          }
        });
      }
    }
    _lastExpandProgress = current;
  }

  @override
  void dispose() {
    _expandController.removeListener(_onExpandProgressChanged);
    _overlayController.detach(_expandController);
    _miniAppearController.dispose();
    _expandController.dispose();
    super.dispose();
  }

  Rect? _toHostRect(Rect? globalRect) {
    if (globalRect == null) return null;
    final box = _hostKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return globalRect;
    final localTopLeft = box.globalToLocal(globalRect.topLeft);
    return localTopLeft & globalRect.size;
  }

  @override
  Widget build(BuildContext context) {
    listenCastMessages(context, ref);
    listenSleepTimerMessages(context, ref);
    // 候補（最後に再生した曲）から実際の曲に替わる時は出現し直さない。
    ref.listen<bool>(miniPlayerVisibleProvider, (prev, next) {
      if (prev == false && next == true) {
        _miniAppearController.forward(from: 0.0);
      } else if (next == false) {
        _miniAppearController.value = 0.0;
      }
    });
    // 曲用プレイヤーの入口でライブ配信が選ばれたら、全画面プレイヤーを閉じて
    // ステーションページへ移り、そのステーションを先頭に再生する。
    ref.listen<StationOpenRequest?>(stationOpenRequestProvider, (_, request) {
      if (request == null) return;
      ref.read(playerOverlayControllerProvider)
        ..suppressExpandBriefly()
        ..collapse();
      GoRouter.of(context).go('/station');
      unawaited(
        ref.read(stationControllerProvider.notifier).openAndPlay(request.track),
      );
    });
    final overlay = ref.watch(playerOverlayControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final currentTrack = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack),
    );
    final stationActive = ref.watch(
      stationControllerProvider.select((s) => s.isActive),
    );
    // ステーションページ自体がプレイヤーなので、そこではミニプレイヤーを出さない。
    final onStationPage = widget.location == '/station';
    final miniPlayerCount = onStationPage
        ? 0
        : ref.watch(miniPlayerCountProvider);
    final hasMini = miniPlayerCount > 0;
    final stationAlone = stationActive && currentTrack == null;
    final offlineArtworkUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => currentTrack == null
            ? null
            : s.offlineArtworkUrlFor(currentTrack.videoId),
      ),
    );
    final effectiveArtworkUrl = offlineArtworkUrl ?? currentTrack?.artworkUrl;
    final isTvMode = ref.watch(isTvModeProvider);
    final railExpanded = isTvMode
        ? ref.watch(tvNavRailExpandedProvider)
        : false;
    final isMainTabRoute =
        widget.location == '/home' ||
        widget.location == '/search' ||
        widget.location == '/library';
    final tabIndex = _tabPaths.indexOf(widget.location);
    if (tabIndex >= 0) _lastMainTabIndex = tabIndex;
    final showsSubNav = isTvMode ? false : showsSubRouteNav(widget.location);
    // 下部タブバーがある画面（TV では下部タブバーを持たないため常に false）
    final hasNav = isTvMode ? false : (isMainTabRoute || showsSubNav);
    final tabNavCollapsed = ref.watch(appNavBarCollapsedProvider);
    final navCollapsed = isTvMode
        ? false
        : (isMainTabRoute
              ? tabNavCollapsed
              : (showsSubNav && _subNavCollapsed));
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final videoThumbnail = ref.watch(videoThumbnailEnabledProvider);
    final activeMediaMode = ref.watch(
      playerControllerProvider.select((s) => s.activeMediaMode),
    );
    final videoSupported =
        !isWebRuntime && ref.watch(videoBackendProvider).isSupported;
    final surface = context.kotoneTheme;

    if (currentTrack == null && _expandController.value > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            ref.read(playerControllerProvider).currentTrack == null &&
            _expandController.value > 0) {
          _overlayController.resetCollapsed();
        }
      });
    }

    return LayoutBuilder(
      key: _hostKey,
      builder: (context, constraints) {
        final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        final safePadding = MediaQuery.paddingOf(context);
        final direction = Directionality.of(context);
        final isRtl = direction == TextDirection.rtl;
        final startOverscan = isRtl ? safePadding.right : safePadding.left;
        final endOverscan = isRtl ? safePadding.left : safePadding.right;
        final double miniStartInset = isTvMode
            ? (isMainTabRoute
                  ? startOverscan + kTvCollapsedRailWidth
                  : startOverscan)
            : 0.0;
        final double miniEndInset = isTvMode ? endOverscan : 0.0;
        final double miniLeftInset = isRtl ? miniEndInset : miniStartInset;
        final double miniRightInset = isRtl ? miniStartInset : miniEndInset;
        final double scrimStartInset = isTvMode && isMainTabRoute
            ? startOverscan + kTvCollapsedRailWidth
            : 0.0;
        final double scrimLeftInset = isRtl ? 0.0 : scrimStartInset;
        final double scrimRightInset = isRtl ? scrimStartInset : 0.0;

        return AnimatedBuilder(
          animation: Listenable.merge([
            _expandController,
            _miniAppearController,
            overlay,
          ]),
          builder: (context, child) {
            final progress = _expandController.value.clamp(0.0, 1.0);
            // _expandController 側で AppMotion.standard 済みのため二重イージングを避ける
            final curved = progress;
            final miniOpacity = (1.0 - (progress / 0.28)).clamp(0.0, 1.0);
            final appearVal = _miniAppearCurve.value.clamp(0.0, 1.0);
            final miniAlpha = miniOpacity * appearVal;
            final miniAppearSlideY = (1.0 - appearVal) * 24.0;
            final miniBottom = PlayerArtworkLayout.computeMiniBottom(
              safePadding: safePadding,
              isMainTabRoute: hasNav && !navCollapsed,
            );

            // Start inset reserved for the collapsed circular nav button.
            final collapsedStartInset = navCollapsed
                ? PlayerArtworkLayout.floatingNavHeight +
                      PlayerArtworkLayout.collapsedNavGap
                : 0.0;

            final miniArtRect = PlayerArtworkLayout.computeMiniArtworkRect(
              viewportSize: viewportSize,
              safePadding: safePadding,
              isMainTabRoute: hasNav,
              navCollapsed: navCollapsed,
              startInset: miniStartInset,
              endInset: miniEndInset,
              textDirection: direction,
            );
            final windowSize = MediaQuery.sizeOf(context);
            final layoutClass = AppLayoutClass.resolve(
              viewportSize,
              settings,
              AppLayout.canLockOrientation(windowSize: windowSize),
              forceLandscape: isTvMode,
            );
            final wideVideo =
                layoutClass.isWide &&
                videoSupported &&
                activeMediaMode == PlayerMediaMode.video;
            final expandedArtRect =
                PlayerArtworkLayout.computeExpandedArtworkRect(
                  viewportSize: viewportSize,
                  safePadding: safePadding,
                  layoutClass: layoutClass,
                  forceLandscape: isTvMode,
                  showWebVolumeBar: FullScreenPlayerScreen.showWebVolumeBar,
                  hinge: AppLayout.verticalHinge(
                    MediaQuery.displayFeaturesOf(context),
                    viewportSize,
                  ),
                  wideVideo: wideVideo,
                  textScaler: MediaQuery.textScalerOf(context),
                );

            final sourceRect = _toHostRect(overlay.flightSourceRect);
            final startRect = sourceRect ?? miniArtRect;
            final startRadius = sourceRect != null
                ? overlay.flightSourceRadius
                : 10.0;
            const endRadius = 16.0;

            late final Rect flyingRect;
            late final double flyingRadius;
            late final double flyingOpacity;
            if (sourceRect != null) {
              flyingRect = Rect.lerp(startRect, expandedArtRect, curved)!;
              flyingRadius = lerpDouble(startRadius, endRadius, curved)!;
              flyingOpacity = 1.0;
            } else {
              // YTMImmersionMobile 準拠の2段階 FLIP:
              // 前半 0..25% は中央ほぼ等倍のまま下降し、後半 25..100% で左端ミニサムネへ縮小着地
              final dismiss = (1.0 - progress).clamp(0.0, 1.0);
              final centerY = lerpDouble(
                expandedArtRect.center.dy,
                miniArtRect.center.dy,
                dismiss,
              )!;
              final phase2 = ((dismiss - 0.25) / 0.75).clamp(0.0, 1.0);
              final centerX = lerpDouble(
                expandedArtRect.center.dx,
                miniArtRect.center.dx,
                phase2,
              )!;
              final double side = dismiss <= 0.25
                  ? expandedArtRect.width *
                        lerpDouble(1.0, 0.96, dismiss / 0.25)!
                  : lerpDouble(
                      expandedArtRect.width * 0.96,
                      miniArtRect.width,
                      phase2,
                    )!;
              flyingRect = Rect.fromCenter(
                center: Offset(centerX, centerY),
                width: side,
                height: side,
              );
              flyingRadius = lerpDouble(endRadius, startRadius, phase2)!;
              flyingOpacity = dismiss <= 0.88
                  ? lerpDouble(1.0, 0.9, dismiss / 0.88)!
                  : lerpDouble(
                      0.9,
                      0.0,
                      ((dismiss - 0.88) / 0.10).clamp(0.0, 1.0),
                    )!;
            }
            final showsFlyingVideo = videoThumbnail;
            final morphToVideoAspect = showsFlyingVideo || wideVideo;
            final sheetSlideY = sourceRect != null
                ? (1.0 - curved) *
                      (viewportSize.height -
                              miniBottom -
                              PlayerArtworkLayout.miniPlayerHeight)
                          .clamp(0.0, viewportSize.height)
                : (1.0 - curved) * 28.0;
            final sheetTopRadius = sourceRect != null
                ? lerpDouble(24.0, 0.0, curved)!
                : 0.0;

            Widget contentLayer = ExcludeFocus(
              excluding: isTvMode && progress > 0.05,
              child: ExcludeSemantics(
                excluding: progress >= 0.99,
                child: IgnorePointer(
                  ignoring: progress > 0.05,
                  child: Transform.scale(
                    scale: 1.0 - (0.035 * curved),
                    alignment: Alignment.center,
                    child: AppMessageInsets(
                      margin: isTvMode
                          ? appTvMessageMargin(
                              hasTrack: hasMini,
                              collapsedRailWidth: isMainTabRoute
                                  ? kTvCollapsedRailWidth
                                  : 0.0,
                              textDirection: direction,
                              extraBottom:
                                  PlayerArtworkLayout.stackedMiniExtraHeight(
                                    miniPlayerCount,
                                  ),
                            )
                          : (isMainTabRoute
                                ? appMainTabMessageMargin(
                                    miniPlayerCount: miniPlayerCount,
                                    navCollapsed: navCollapsed,
                                  )
                                : (showsSubNav
                                      ? appSubRouteMessageMargin(
                                          miniPlayerCount: miniPlayerCount,
                                          navCollapsed: navCollapsed,
                                        )
                                      : kDefaultAppMessageMargin)),
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (showsSubNav) {
                            _subNavScrollTracker.handle(
                              notification,
                              expand: () => _setSubNavCollapsed(false),
                              collapse: () => _setSubNavCollapsed(true),
                            );
                          }
                          return false;
                        },
                        child: NotificationListener<NavigationNotification>(
                          onNotification: _onShellNavigationNotification,
                          child: _StationRouteActiveScope(
                            onStationPage: onStationPage,
                            child: child!,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );

            if (isTvMode) {
              contentLayer = Focus(
                skipTraversal: true,
                canRequestFocus: false,
                onKeyEvent: (node, event) {
                  if (event is! KeyDownEvent) return KeyEventResult.ignored;
                  if (event.logicalKey != LogicalKeyboardKey.arrowDown) {
                    return KeyEventResult.ignored;
                  }
                  if (!hasMini || railExpanded || progress > 0.05) {
                    return KeyEventResult.ignored;
                  }
                  final primary = FocusManager.instance.primaryFocus;
                  if (primary == null) return KeyEventResult.ignored;
                  final moved = primary.focusInDirection(
                    TraversalDirection.down,
                  );
                  if (!moved) {
                    ref
                        .read(tvMiniPlayerReturnFocusProvider.notifier)
                        .remember(primary);
                    final targetNode = (stationActive && !onStationPage)
                        ? ref.read(tvStationMiniPlayerFocusNodeProvider)
                        : ref.read(tvMiniPlayerFocusNodeProvider);
                    targetNode.requestFocus();
                  }
                  return KeyEventResult.handled;
                },
                child: contentLayer,
              );
            }

            final playerBlocksPop =
                !isTvMode && currentTrack != null && overlay.isOpenForBack;
            Widget hostContent = PopScope(
              canPop: isTvMode || !(playerBlocksPop || _shellCanHandlePop),
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop && playerBlocksPop) {
                  _consumePhonePlayerBack(overlay);
                }
              },
              child: Stack(
                children: [
                  contentLayer,
                  if (showsSubNav) ...[
                    AnimatedPositioned(
                      key: const ValueKey('overlay_subroute_nav_scrim'),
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
                        child: Opacity(
                          opacity: (1.0 - progress).clamp(0.0, 1.0),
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
                    _buildSubRouteNav(
                      safePadding: safePadding,
                      progress: progress,
                      hasMini: hasMini,
                      navCollapsed: navCollapsed,
                      lowPowerMode: lowPowerMode,
                    ),
                  ],
                  if (hasMini && progress < 1.0)
                    AnimatedPositioned(
                      key: const ValueKey('overlay_mini_scrim'),
                      duration: AppMotion.page,
                      curve: AppMotion.standard,
                      left: scrimLeftInset,
                      right: scrimRightInset,
                      bottom: 0,
                      height:
                          miniBottom +
                          PlayerArtworkLayout.miniPlayerHeight +
                          PlayerArtworkLayout.stackedMiniExtraHeight(
                            miniPlayerCount,
                          ) +
                          36.0,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          duration: AppMotion.medium,
                          curve: AppMotion.standard,
                          opacity: (!hasNav && !railExpanded) ? miniAlpha : 0.0,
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
                  if (hasMini && !stationAlone && progress < 1.0)
                    _buildMiniSlot(
                      key: const ValueKey('overlay_mini_player'),
                      left: miniLeftInset,
                      right: miniRightInset,
                      bottom: miniBottom,
                      startInset: collapsedStartInset,
                      progress: progress,
                      alpha:
                          miniAlpha * (isTvMode && railExpanded ? 0.35 : 1.0),
                      slideY: miniAppearSlideY,
                      excludeFocus:
                          isTvMode && (railExpanded || progress > 0.05),
                      ignorePointer: isTvMode && railExpanded,
                      child: MiniPlayer(
                        hideArtwork: progress > 0.0,
                        enableBlur: miniAlpha >= 0.99,
                        compact: navCollapsed,
                      ),
                    ),
                  if ((stationActive || _stationExiting) &&
                      !onStationPage &&
                      progress < 1.0)
                    _buildMiniSlot(
                      key: const ValueKey('overlay_station_mini_player'),
                      left: miniLeftInset,
                      right: miniRightInset,
                      // Stack at full pill width above the song bar when a track is loaded;
                      // otherwise occupy the single mini-player slot.
                      bottom:
                          miniBottom +
                          (currentTrack != null
                              ? PlayerArtworkLayout.stackedMiniExtraHeight(2)
                              : 0.0),
                      startInset: currentTrack != null
                          ? 0.0
                          : collapsedStartInset,
                      progress: progress,
                      // Keep the exit slide visible even after stationActive becomes false.
                      alpha:
                          (_stationExiting ? miniOpacity : miniAlpha) *
                          (isTvMode && railExpanded ? 0.35 : 1.0),
                      slideY: _stationExiting ? 0.0 : miniAppearSlideY,
                      excludeFocus:
                          isTvMode && (railExpanded || progress > 0.05),
                      ignorePointer: isTvMode && railExpanded,
                      child: StationMiniPlayer(
                        enableBlur: miniAlpha >= 0.99,
                        onExitingChanged: _setStationExiting,
                      ),
                    ),
                  if (currentTrack != null && progress > 0.0)
                    Positioned.fill(
                      key: const ValueKey('overlay_full_player'),
                      child: IgnorePointer(
                        ignoring: progress < 0.05,
                        child: Transform.translate(
                          offset: Offset(0, sheetSlideY),
                          child: ClipRRect(
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(sheetTopRadius),
                            ),
                            clipBehavior: sheetTopRadius <= 0.01
                                ? Clip.none
                                : Clip.antiAlias,
                            child: Builder(
                              builder: (innerContext) {
                                final media = MediaQuery.of(innerContext);
                                final topPad = sourceRect != null
                                    ? media.padding.top * curved
                                    : media.padding.top;
                                return MediaQuery(
                                  data: media.copyWith(
                                    padding: media.padding.copyWith(
                                      top: topPad,
                                    ),
                                  ),
                                  child: FullScreenPlayerScreen(
                                    hideActiveArtwork: progress < 1.0,
                                    overlayProgress: progress,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (currentTrack != null && progress > 0.0 && progress < 1.0)
                    Positioned.fromRect(
                      key: const ValueKey('overlay_flying_artwork'),
                      rect: morphToVideoAspect
                          ? Rect.fromCenter(
                              center: flyingRect.center,
                              width: flyingRect.width,
                              height:
                                  flyingRect.width *
                                  lerpDouble(1.0, 9.0 / 16.0, curved)!,
                            )
                          : flyingRect,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: flyingOpacity,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(flyingRadius),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.48),
                                  blurRadius: 20 * curved + 4,
                                  offset: Offset(0, 8 * curved),
                                ),
                              ],
                            ),
                            child: VideoThumbnail(
                              key: const Key('flying_video'),
                              active: showsFlyingVideo,
                              borderRadius: BorderRadius.circular(flyingRadius),
                              fallback: YtmArtwork(
                                artworkUrl: effectiveArtworkUrl,
                                size: flyingRect.width,
                                networkSize: 544,
                                borderRadius: BorderRadius.circular(
                                  flyingRadius,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
            if (!isTvMode &&
                Router.maybeOf(context)?.backButtonDispatcher != null) {
              hostContent = BackButtonListener(
                onBackButtonPressed: _handlePhonePlayerBack,
                child: hostContent,
              );
            }
            return hostContent;
          },
          child: widget.child,
        );
      },
    );
  }

  /// Single mini-player overlay slot.
  Widget _buildMiniSlot({
    required Key key,
    double left = 0.0,
    double right = 0.0,
    required double bottom,
    required double startInset,
    required double progress,
    required double alpha,
    required double slideY,
    bool excludeFocus = false,
    bool ignorePointer = false,
    required Widget child,
  }) {
    return AnimatedPositioned(
      key: key,
      duration: AppMotion.page,
      curve: AppMotion.standard,
      left: left,
      right: right,
      bottom: bottom,
      child: ExcludeFocus(
        excluding: excludeFocus,
        child: IgnorePointer(
          ignoring: progress > 0.1 || ignorePointer,
          child: Opacity(
            opacity: alpha,
            child: Transform.translate(
              offset: Offset(0, slideY),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: PlayerArtworkLayout.floatingHorizontalMargin,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: PlayerArtworkLayout.floatingMaxWidth,
                    ),
                    child: AnimatedPadding(
                      duration: AppMotion.page,
                      curve: AppMotion.standard,
                      padding: EdgeInsetsDirectional.only(start: startInset),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// サブ画面の下部タブバー。タブ画面と同じく、全画面プレイヤーを開くと
  /// 下へ沈みながら消える。
  Widget _buildSubRouteNav({
    required EdgeInsets safePadding,
    required double progress,
    required bool hasMini,
    required bool navCollapsed,
    required bool lowPowerMode,
  }) {
    final dismiss = (1.0 - progress).clamp(0.0, 1.0);
    final double slideY;
    final double opacity;
    if (!hasMini) {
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
    return Positioned(
      key: const ValueKey('overlay_subroute_nav'),
      left: 0,
      right: 0,
      bottom: safePadding.bottom + PlayerArtworkLayout.floatingNavBottomMargin,
      child: (hasMini && dismiss <= 0.01)
          ? const SizedBox.shrink()
          : IgnorePointer(
              ignoring: hasMini && progress > 0.15,
              child: Opacity(
                opacity: opacity,
                child: Transform.translate(
                  offset: Offset(0, slideY),
                  child: FloatingGlassNavBar(
                    selectedIndex: _lastMainTabIndex,
                    lowPowerMode: lowPowerMode,
                    enableBlur: opacity >= 0.99,
                    collapsed: navCollapsed,
                    onSelectTab: _selectTabFromSubRoute,
                    onExpand: () {
                      _subNavScrollTracker.resetAccumulation();
                      _setSubNavCollapsed(false);
                    },
                  ),
                ),
              ),
            ),
    );
  }
}

class _StationRouteActiveScope extends InheritedWidget {
  const _StationRouteActiveScope({
    required this.onStationPage,
    required super.child,
  });

  final bool onStationPage;

  @override
  bool updateShouldNotify(_StationRouteActiveScope oldWidget) =>
      onStationPage != oldWidget.onStationPage;
}
