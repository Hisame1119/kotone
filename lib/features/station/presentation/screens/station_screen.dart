import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/widgets/ambient_background.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/widgets/auto_scroll_text.dart';
import '../../../player/presentation/widgets/player_more_sheet.dart';
import '../../../player/presentation/widgets/player_overlay_host.dart';
import '../../../player/presentation/widgets/video_surface_view.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_live_chat_models.dart';
import '../../domain/station_models.dart';
import '../controllers/station_controller.dart';
import '../controllers/station_live_chat_controller.dart';
import '../providers/station_catalog_providers.dart';
import '../widgets/station_comments_sheet.dart';
import '../widgets/station_live_badge.dart';

/// Strict 16:9 geometry for the mobile portrait station live screen when
/// transitioning from the full-bleed vertical live view into the comments
/// sheet.
class _StationLiveGeometry {
  _StationLiveGeometry({required Size viewportSize, required this.safePadding})
    : viewportWidth = viewportSize.width,
      viewportHeight = viewportSize.height,
      isCompactHeight = viewportSize.height < 700 {
    final headerBottom =
        safePadding.top + PlayerArtworkLayout.artworkHeaderHeight;
    controlsBandHeight = isCompactHeight ? 54.0 : 60.0;
    final minSheetContentHeight = isCompactHeight ? 200.0 : 260.0;
    final reservedSheetHeight = minSheetContentHeight + safePadding.bottom;
    final availableVideoHeight = math.max(
      96.0,
      viewportHeight - headerBottom - controlsBandHeight - reservedSheetHeight,
    );
    final videoHeight = math.min(
      viewportWidth * 9.0 / 16.0,
      availableVideoHeight,
    );
    final videoWidth = videoHeight * 16.0 / 9.0;
    collapsedVideoRect = Rect.fromLTWH(0, 0, viewportWidth, viewportHeight);
    expandedVideoRect = Rect.fromLTWH(
      (viewportWidth - videoWidth) / 2.0,
      headerBottom,
      videoWidth,
      videoHeight,
    );
    controlsTop = expandedVideoRect.bottom;
    sheetTop = controlsTop + controlsBandHeight;
  }

  final EdgeInsets safePadding;
  final double viewportWidth;
  final double viewportHeight;
  final bool isCompactHeight;
  late final double controlsBandHeight;
  late final Rect collapsedVideoRect;
  late final Rect expandedVideoRect;
  late final double controlsTop;
  late final double sheetTop;

  double get sheetHeight => math.max(0.0, viewportHeight - sheetTop);
}

/// Dedicated station live player screen (left of Home).
///
/// Mirrors YouTube's mobile vertical live stream player (`immersive_live_player`):
/// no persistent play/pause buttons inside the screen, auto-play when entering
/// the tab or settling after vertical swipes, single-tap to toggle play/pause
/// with a transient centered indicator, and a top-faded inline live chat
/// overlay that expands into a strict 16:9 video + full read-only comments
/// sheet on tap.
class StationScreen extends ConsumerStatefulWidget {
  const StationScreen({super.key, this.isPageVisible = true});

  /// Whether this tab is currently visible in [AppShell]'s keep-alive pager.
  final bool isPageVisible;

  /// Dark backdrop matching the full-screen song player.
  static const Color backgroundColor = Color(0xFF07070B);

  static const Duration indicatorHideDelay = Duration(milliseconds: 2200);

  static const List<Color> fallbackPalette = [
    Color(0xFF421526),
    Color(0xFF1F223D),
    Color(0xFF0C0E16),
  ];

  @override
  ConsumerState<StationScreen> createState() => _StationScreenState();
}

class _StationScreenState extends ConsumerState<StationScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final PageController _pageController;
  late final AnimationController _sheetController;
  late final StationController _stationNotifier;
  late final StationLiveChatController _chatNotifier;

  bool _appResumed = true;
  bool _isWideViewport = false;
  bool _sheetOpen = false;
  bool _visibilitySyncScheduled = false;
  bool? _lastReportedVideoVisible;
  bool _wideChatModalOpen = false;
  bool _flashPlaybackIndicator = false;
  Timer? _indicatorHideTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _stationNotifier = ref.read(stationControllerProvider.notifier);
    _chatNotifier = ref.read(stationLiveChatControllerProvider.notifier);
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _pageController = PageController(
      initialPage: ref.read(stationControllerProvider).index,
    );
    _sheetController = AnimationController(
      vsync: this,
      duration: AppMotion.page,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(stationSearchDiscoveryProvider.notifier).ensureFetched(),
      );
      _syncVisibilityNow();
      if (widget.isPageVisible) {
        unawaited(_stationNotifier.ensurePlayingCurrent());
        _syncChatActivation();
      }
    });
  }

  @override
  void didUpdateWidget(covariant StationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPageVisible != widget.isPageVisible) {
      _scheduleVisibilitySync();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!widget.isPageVisible) {
          _indicatorHideTimer?.cancel();
          if (_flashPlaybackIndicator) {
            setState(() => _flashPlaybackIndicator = false);
          }
          if (!_wideChatModalOpen) {
            _chatNotifier.deactivate();
          }
        } else {
          unawaited(_stationNotifier.ensurePlayingCurrent());
          _syncChatActivation();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _chatNotifier.setAppResumed(_appResumed);
    if (!mounted) return;
    _syncVisibilityNow();
    if (_appResumed && widget.isPageVisible) {
      _syncChatActivation();
    }
  }

  @override
  void dispose() {
    _indicatorHideTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    final stationNotifier = _stationNotifier;
    final chatNotifier = _chatNotifier;
    unawaited(
      Future<void>.microtask(() {
        stationNotifier.setVideoSurfaceVisible(false);
        chatNotifier.deactivate();
      }),
    );
    _sheetController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _scheduleVisibilitySync() {
    if (_visibilitySyncScheduled || !mounted) return;
    _visibilitySyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilitySyncScheduled = false;
      _syncVisibilityNow();
    });
  }

  void _syncVisibilityNow() {
    if (!mounted) return;
    final isRouteVisible =
        widget.isPageVisible && PlayerOverlayHost.isOnStationPageOf(context);
    final effectiveVisible = isRouteVisible && _appResumed && !_isWideViewport;
    if (_lastReportedVideoVisible == effectiveVisible) return;
    _lastReportedVideoVisible = effectiveVisible;
    _stationNotifier.setVideoSurfaceVisible(effectiveVisible);
  }

  void _syncChatActivation() {
    if (!mounted) return;
    final shouldPoll =
        widget.isPageVisible &&
        _appResumed &&
        (!_isWideViewport || _wideChatModalOpen);
    if (!shouldPoll) {
      _chatNotifier.deactivate();
      return;
    }
    final currentId = ref.read(stationControllerProvider).current?.videoId;
    if (currentId != null && currentId.isNotEmpty) {
      unawaited(_chatNotifier.activate(currentId));
    } else {
      _chatNotifier.deactivate();
    }
  }

  void _handleStageTap() {
    _indicatorHideTimer?.cancel();
    if (!_flashPlaybackIndicator) {
      setState(() => _flashPlaybackIndicator = true);
    }
    unawaited(_stationNotifier.togglePlayPause());
    _indicatorHideTimer = Timer(StationScreen.indicatorHideDelay, () {
      if (!mounted) return;
      final state = ref.read(stationControllerProvider);
      if (state.isPlaying && _flashPlaybackIndicator) {
        setState(() => _flashPlaybackIndicator = false);
      }
    });
  }

  void _followIndex(int index) {
    if (!_pageController.hasClients) return;
    final page = _pageController.page?.round();
    if (page == index) return;
    unawaited(
      _pageController.animateToPage(
        index,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
  }

  void _openCommentsSheet() {
    final current = ref.read(stationControllerProvider).current;
    if (current == null || _isWideViewport) return;
    if (!_sheetOpen) {
      setState(() => _sheetOpen = true);
    }
    unawaited(
      _sheetController.animateTo(
        1.0,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
    unawaited(_chatNotifier.activate(current.videoId));
  }

  void _closeCommentsSheet() {
    if (_sheetOpen) {
      setState(() => _sheetOpen = false);
    }
    unawaited(
      _sheetController.animateTo(
        0.0,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
    // Keep polling while the portrait inline chat overlay remains visible.
    if (!widget.isPageVisible || !_appResumed || _isWideViewport) {
      _chatNotifier.deactivate();
    }
  }

  void _handleSheetDragUpdate(DragUpdateDetails details, double sheetHeight) {
    final travel = math.max(120.0, sheetHeight);
    final next = (_sheetController.value - details.delta.dy / travel).clamp(
      0.0,
      1.0,
    );
    _sheetController.value = next;
  }

  void _handleSheetDragEnd(DragEndDetails details) {
    final vy = details.primaryVelocity ?? 0.0;
    final shouldClose =
        vy > 260 || (vy >= -260 && _sheetController.value < 0.6);
    if (shouldClose) {
      _closeCommentsSheet();
    } else {
      unawaited(
        _sheetController.animateTo(
          1.0,
          duration: AppMotion.medium,
          curve: AppMotion.standard,
        ),
      );
    }
  }

  Future<void> _openWideCommentsModal(
    BuildContext context,
    YtmTrack track,
  ) async {
    if (_wideChatModalOpen) return;
    _wideChatModalOpen = true;
    unawaited(_chatNotifier.activate(track.videoId));
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.72;
          return SizedBox(
            height: maxHeight,
            child: StationCommentsSheet(
              onClose: () => Navigator.of(sheetContext).maybePop(),
            ),
          );
        },
      );
    } finally {
      _wideChatModalOpen = false;
      _syncChatActivation();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      stationControllerProvider.select((s) => s.index),
      (_, next) => _followIndex(next),
    );
    ref.listen<String?>(
      stationControllerProvider.select((s) => s.current?.videoId),
      (prev, next) {
        if (prev == next) return;
        if (prev == null && next != null && widget.isPageVisible) {
          unawaited(_stationNotifier.ensurePlayingCurrent());
        }
        if (next == null || next.isEmpty) {
          if (_sheetOpen) _closeCommentsSheet();
          _chatNotifier.deactivate();
        } else if (widget.isPageVisible && _appResumed && !_isWideViewport) {
          unawaited(_chatNotifier.activate(next));
        }
      },
    );
    ref.listen<StationPlaybackStatus>(
      stationControllerProvider.select((s) => s.status),
      (prev, next) {
        if (next == StationPlaybackStatus.playing &&
            prev != StationPlaybackStatus.playing) {
          _indicatorHideTimer?.cancel();
          _indicatorHideTimer = Timer(StationScreen.indicatorHideDelay, () {
            if (!mounted) return;
            if (ref.read(stationControllerProvider).isPlaying &&
                _flashPlaybackIndicator) {
              setState(() => _flashPlaybackIndicator = false);
            }
          });
        }
      },
    );

    final state = ref.watch(stationControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final isRouteVisible =
        widget.isPageVisible && PlayerOverlayHost.isOnStationPageOf(context);
    final current = state.current;
    final l10n = context.l10n;

    return PopScope(
      canPop: !_sheetOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _sheetOpen) {
          _closeCommentsSheet();
        }
      },
      child: Scaffold(
        key: const Key('station_screen'),
        backgroundColor: StationScreen.backgroundColor,
        body: Semantics(
          label: l10n.stationTitle,
          container: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final viewportSize = Size(
                constraints.maxWidth,
                constraints.maxHeight,
              );
              final windowSize = MediaQuery.sizeOf(context);
              final layoutClass = AppLayoutClass.resolve(
                viewportSize,
                settings,
                AppLayout.canLockOrientation(windowSize: windowSize),
              );
              final isWide =
                  layoutClass.isWide ||
                  (viewportSize.width > viewportSize.height &&
                      viewportSize.height < 560);
              if (_isWideViewport != isWide) {
                _isWideViewport = isWide;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  if (_isWideViewport && _sheetOpen) {
                    _closeCommentsSheet();
                  }
                  _syncChatActivation();
                });
              }
              _scheduleVisibilitySync();

              final safePadding = MediaQuery.paddingOf(context);
              final geom = _StationLiveGeometry(
                viewportSize: viewportSize,
                safePadding: safePadding,
              );

              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: AmbientBackgroundWidget(
                      key: ValueKey('station_bg_${current?.videoId ?? ''}'),
                      palette: StationScreen.fallbackPalette,
                      artworkProvider: resolveArtworkImageProvider(
                        current?.artworkUrl,
                      ),
                      lowPowerMode: lowPowerMode,
                      paused:
                          !state.isPlaying ||
                          state.loadedVideoId != current?.videoId,
                    ),
                  ),
                  const Positioned.fill(
                    child: ColoredBox(color: Color(0x38000000)),
                  ),
                  if (state.items.isEmpty)
                    const _StationEmpty()
                  else if (isWide)
                    _buildWidePager(state, lowPowerMode)
                  else
                    _buildPortraitBody(
                      context,
                      state: state,
                      geom: geom,
                      lowPowerMode: lowPowerMode,
                      isRouteVisible: isRouteVisible,
                    ),
                  _buildTopBar(context, state, current, safePadding, isWide),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    StationState state,
    YtmTrack? current,
    EdgeInsets safePadding,
    bool isWide,
  ) {
    final l10n = context.l10n;
    return Positioned(
      left: safePadding.left,
      right: safePadding.right,
      top: safePadding.top,
      height: PlayerArtworkLayout.artworkHeaderHeight,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                l10n.stationTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
            if (state.items.isNotEmpty)
              Semantics(
                label:
                    '${l10n.stationTitle} '
                    '${state.index + 1} / ${state.items.length}',
                child: ExcludeSemantics(
                  child: Text(
                    '${state.index + 1} / ${state.items.length}',
                    key: const Key('station_position_count'),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                ),
              ),
            if (!isWide && current != null)
              Semantics(
                container: true,
                button: true,
                label: _sheetOpen
                    ? l10n.stationLayoutVertical
                    : l10n.stationLayoutStandard,
                excludeSemantics: true,
                child: IconButton(
                  key: const Key('station_layout_toggle_btn'),
                  tooltip: _sheetOpen
                      ? l10n.stationLayoutVertical
                      : l10n.stationLayoutStandard,
                  constraints: kMinTapTargetConstraints,
                  onPressed: _sheetOpen
                      ? _closeCommentsSheet
                      : _openCommentsSheet,
                  icon: Icon(
                    _sheetOpen
                        ? Icons.fullscreen_rounded
                        : Icons.view_agenda_outlined,
                    color: Colors.white,
                  ),
                ),
              ),
            if (current != null)
              IconButton(
                key: const Key('station_more_btn'),
                tooltip: l10n.playerMoreActions,
                constraints: kMinTapTargetConstraints,
                onPressed: () => _showMore(context, current),
                icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWidePager(StationState state, bool lowPowerMode) {
    return PageView.builder(
      key: const Key('station_page_view'),
      controller: _pageController,
      scrollDirection: Axis.vertical,
      itemCount: state.items.length,
      onPageChanged: (index) =>
          ref.read(stationControllerProvider.notifier).onPageChanged(index),
      itemBuilder: (context, index) => _WideStationPage(
        track: state.items[index],
        isCurrent: index == state.index,
        lowPowerMode: lowPowerMode,
        flashIndicator: index == state.index && _flashPlaybackIndicator,
        onTapStage: _handleStageTap,
        onOpenChat: () => _openWideCommentsModal(context, state.items[index]),
      ),
    );
  }

  Widget _buildPortraitBody(
    BuildContext context, {
    required StationState state,
    required _StationLiveGeometry geom,
    required bool lowPowerMode,
    required bool isRouteVisible,
  }) {
    final current = state.current;
    final chatState = ref.watch(stationLiveChatControllerProvider);
    final ownsPlayback =
        ref.watch(playbackOwnerProvider) == PlaybackOwner.station;
    final isVideoReadyForCurrent =
        current != null &&
        ownsPlayback &&
        state.isUsingVideoBackend &&
        state.loadedVideoId == current.videoId;
    final loadedCurrent =
        current != null && state.loadedVideoId == current.videoId;
    final isPlaying = loadedCurrent && state.isPlaying;
    final isPaused =
        loadedCurrent && state.status == StationPlaybackStatus.paused;
    final isLoading =
        loadedCurrent && state.status == StationPlaybackStatus.loading;
    final showCenterIndicator =
        current != null &&
        (isPaused || (isPlaying && _flashPlaybackIndicator) || isLoading);
    final chatOverlayMaxHeight = geom.isCompactHeight ? 124.0 : 190.0;

    return AnimatedBuilder(
      animation: _sheetController,
      builder: (context, _) {
        final t = _sheetController.value.clamp(0.0, 1.0);
        final isExpandedTransition = t > 0.005;
        final collapsedOverlayOpacity = (1.0 - (t / 0.45)).clamp(0.0, 1.0);
        final expandedControlsOpacity = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
        final morphRect = Rect.lerp(
          geom.collapsedVideoRect,
          geom.expandedVideoRect,
          t,
        )!;
        final sheetOffsetY = (1.0 - t) * geom.sheetHeight;

        return Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              key: const Key('station_page_view'),
              controller: _pageController,
              scrollDirection: Axis.vertical,
              physics: (_sheetOpen || isExpandedTransition)
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: state.items.length,
              onPageChanged: (index) => ref
                  .read(stationControllerProvider.notifier)
                  .onPageChanged(index),
              itemBuilder: (context, index) {
                final track = state.items[index];
                final isCurrent = index == state.index;
                final isTrackChat = chatState.videoId == track.videoId;
                return _VerticalLiveStationPage(
                  track: track,
                  isCurrent: isCurrent,
                  state: state,
                  lowPowerMode: lowPowerMode,
                  safePadding: geom.safePadding,
                  overlayOpacity: collapsedOverlayOpacity,
                  chatOverlayMaxHeight: chatOverlayMaxHeight,
                  renderLiveVideoSurface:
                      isCurrent &&
                      isVideoReadyForCurrent &&
                      !isExpandedTransition &&
                      isRouteVisible,
                  showCenterIndicator:
                      isCurrent && !isExpandedTransition && showCenterIndicator,
                  chatMessages: isCurrent && isTrackChat
                      ? chatState.messages
                      : const <StationLiveChatMessage>[],
                  chatStatus: isCurrent && isTrackChat
                      ? chatState.status
                      : StationLiveChatStatus.idle,
                  onTapStage: _handleStageTap,
                  onOpenComments: _openCommentsSheet,
                );
              },
            ),
            if (isExpandedTransition && current != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: StationScreen.backgroundColor.withValues(
                      alpha: 0.92 * t,
                    ),
                  ),
                ),
              ),
            if (isExpandedTransition && current != null)
              Positioned.fromRect(
                key: const Key('station_expanded_video_frame'),
                rect: morphRect,
                child: ColoredBox(
                  color: Colors.black,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VideoSurfaceView(
                        key: const Key('station_expanded_video_surface'),
                        active: isVideoReadyForCurrent && isRouteVisible,
                        fit: t > 0.5 ? BoxFit.contain : BoxFit.cover,
                        fallback: _StationArtwork(url: current.artworkUrl),
                      ),
                      Positioned.fill(
                        child: _StageTapTarget(
                          tapKey: const Key('station_expanded_video_tap_area'),
                          isPlaying: isPlaying,
                          isLoading: isLoading,
                          onTap: _handleStageTap,
                        ),
                      ),
                      if (showCenterIndicator && t > 0.2)
                        IgnorePointer(
                          child: _CenterPlaybackIndicator(
                            isPlaying: isPlaying,
                            isLoading: isLoading,
                            dimBackdrop: isPaused,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (isExpandedTransition && current != null)
              Positioned(
                key: const Key('station_sheet_controls_band'),
                left: 0,
                right: 0,
                top: geom.controlsTop,
                height: geom.controlsBandHeight,
                child: IgnorePointer(
                  ignoring: expandedControlsOpacity < 0.2,
                  child: Opacity(
                    opacity: expandedControlsOpacity,
                    child: _StationSheetControlsBand(track: current),
                  ),
                ),
              ),
            if (isExpandedTransition)
              Positioned(
                left: 0,
                right: 0,
                top: geom.sheetTop,
                bottom: 0,
                child: Transform.translate(
                  offset: Offset(0, sheetOffsetY),
                  child: StationCommentsSheet(
                    onClose: _closeCommentsSheet,
                    onHeaderDragUpdate: (details) =>
                        _handleSheetDragUpdate(details, geom.sheetHeight),
                    onHeaderDragEnd: _handleSheetDragEnd,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _showMore(BuildContext context, YtmTrack track) {
    return showPlayerMoreSheet(
      context,
      title: track.title,
      subtitle: track.artist,
      artworkUrl: track.artworkUrl,
      itemsBuilder: (context, ref) => [
        PlayerMoreSheetItem(
          key: const Key('station_open_in_youtube'),
          icon: Icons.open_in_new_rounded,
          label: context.l10n.stationOpenInYouTube,
          onTap: () => launchUrl(
            Uri.parse(
              'https://www.youtube.com/watch?v=${Uri.encodeQueryComponent(track.videoId)}',
            ),
            mode: LaunchMode.externalApplication,
          ),
        ),
      ],
    );
  }
}

/// Full-area stage tap target with TalkBack/VoiceOver button semantics for
/// play/pause toggling.
class _StageTapTarget extends StatelessWidget {
  const _StageTapTarget({
    required this.tapKey,
    required this.isPlaying,
    required this.isLoading,
    required this.onTap,
  });

  final Key? tapKey;
  final bool isPlaying;
  final bool isLoading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final gesture = GestureDetector(
      key: tapKey,
      behavior: HitTestBehavior.translucent,
      onTap: onTap,
    );
    if (onTap == null) return gesture;
    return Semantics(
      container: true,
      button: true,
      label: isLoading
          ? l10n.menuLoading
          : isPlaying
          ? l10n.commonPause
          : l10n.commonPlay,
      onTap: onTap,
      excludeSemantics: true,
      child: gesture,
    );
  }
}

/// Transient centered translucent play/pause indicator modeled after
/// YouTube's `immersive_live_player`.
class _CenterPlaybackIndicator extends StatelessWidget {
  const _CenterPlaybackIndicator({
    required this.isPlaying,
    required this.isLoading,
    this.dimBackdrop = false,
  });

  final bool isPlaying;
  final bool isLoading;
  final bool dimBackdrop;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: dimBackdrop
          ? Colors.black.withValues(alpha: 0.36)
          : Colors.black.withValues(alpha: 0.14),
      child: Center(
        child: ExcludeSemantics(
          child: Container(
            key: const Key('station_center_playback_indicator'),
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.48),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: isLoading
                ? const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 36,
                    color: Colors.white,
                  ),
          ),
        ),
      ),
    );
  }
}

/// Full-bleed vertical live stream page mirroring YouTube's
/// `immersive_live_player`: no persistent play button, top-faded inline live
/// chat overlay above compact metadata, and single-tap play/pause toggle.
class _VerticalLiveStationPage extends StatelessWidget {
  const _VerticalLiveStationPage({
    required this.track,
    required this.isCurrent,
    required this.state,
    required this.lowPowerMode,
    required this.safePadding,
    required this.overlayOpacity,
    required this.chatOverlayMaxHeight,
    required this.renderLiveVideoSurface,
    required this.showCenterIndicator,
    required this.chatMessages,
    required this.chatStatus,
    required this.onTapStage,
    required this.onOpenComments,
  });

  final YtmTrack track;
  final bool isCurrent;
  final StationState state;
  final bool lowPowerMode;
  final EdgeInsets safePadding;
  final double overlayOpacity;
  final double chatOverlayMaxHeight;
  final bool renderLiveVideoSurface;
  final bool showCenterIndicator;
  final List<StationLiveChatMessage> chatMessages;
  final StationLiveChatStatus chatStatus;
  final VoidCallback onTapStage;
  final VoidCallback onOpenComments;

  @override
  Widget build(BuildContext context) {
    final loaded = state.loadedVideoId == track.videoId;
    final isPlaying = loaded && state.isPlaying;
    final isPaused = loaded && state.status == StationPlaybackStatus.paused;
    final isLoading = loaded && state.status == StationPlaybackStatus.loading;
    final hasError = loaded && state.status == StationPlaybackStatus.error;
    final l10n = context.l10n;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Full-bleed live video (or fallback artwork) stage.
        Positioned.fill(
          child: ColoredBox(
            color: Colors.black,
            child: VideoSurfaceView(
              key: isCurrent ? const Key('station_video_surface') : null,
              active: renderLiveVideoSurface,
              fit: BoxFit.cover,
              fallback: _StationArtwork(url: track.artworkUrl),
            ),
          ),
        ),
        // Top and bottom gradient scrims for header/chat/metadata contrast.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: safePadding.top + 88,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.62),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: safePadding.bottom + 320,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.56),
                    Colors.black.withValues(alpha: 0.88),
                  ],
                  stops: const [0.0, 0.52, 1.0],
                ),
              ),
            ),
          ),
        ),
        // Single-tap video stage toggles play/pause with a transient centered
        // indicator while keeping vertical/horizontal paging untouched.
        if (overlayOpacity > 0.05)
          Positioned.fill(
            child: _StageTapTarget(
              tapKey: isCurrent ? const Key('station_video_tap_area') : null,
              isPlaying: isPlaying,
              isLoading: isLoading,
              onTap: isCurrent ? onTapStage : null,
            ),
          ),
        if (showCenterIndicator && overlayOpacity > 0.05)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: overlayOpacity,
                child: _CenterPlaybackIndicator(
                  isPlaying: isPlaying,
                  isLoading: isLoading,
                  dimBackdrop: isPaused,
                ),
              ),
            ),
          ),
        if (overlayOpacity > 0.01)
          PositionedDirectional(
            start: safePadding.left + 16,
            end: safePadding.right + 16,
            bottom: safePadding.bottom + 18,
            child: IgnorePointer(
              ignoring: overlayOpacity < 0.2,
              child: Opacity(
                opacity: overlayOpacity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isCurrent && chatMessages.isNotEmpty)
                      StationLiveChatOverlay(
                        messages: chatMessages,
                        maxHeight: chatOverlayMaxHeight,
                        onTap: onOpenComments,
                      )
                    else
                      _ChatEntryPill(
                        pillKey: isCurrent
                            ? const Key('station_chat_entry_pill')
                            : null,
                        label: chatStatus == StationLiveChatStatus.unavailable
                            ? l10n.stationLiveChatUnavailable
                            : l10n.stationLiveChat,
                        onTap: isCurrent ? onOpenComments : null,
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const StationLiveBadge(),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.25,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.90),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    AutoScrollText(
                      key: Key('station_title_${track.videoId}'),
                      text: track.title,
                      lowPowerMode: lowPowerMode || !isCurrent,
                      paused: isPaused,
                      style: const TextStyle(
                        fontSize: 17,
                        height: 1.22,
                        letterSpacing: -0.2,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    if (hasError) ...[
                      const SizedBox(height: 6),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            AppMessageSeverity.error.icon,
                            size: 15,
                            color: context.kotoneTheme.errorColor,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              l10n.stationPlaybackFailed,
                              key: const Key('station_error_text'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: context.kotoneTheme.errorColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ChatEntryPill extends StatelessWidget {
  const _ChatEntryPill({
    required this.pillKey,
    required this.label,
    required this.onTap,
  });

  final Key? pillKey;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: context.l10n.stationLiveChat,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: pillKey,
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kMinTapTarget),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 16,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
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
}

/// Metadata band sitting directly beneath the 16:9 video when the comments
/// sheet is open. Play/pause is controlled by tapping the 16:9 video frame.
class _StationSheetControlsBand extends StatelessWidget {
  const _StationSheetControlsBand({required this.track});

  final YtmTrack track;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              const StationLiveBadge(compact: true),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.2,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Safe audio-only wide/landscape fallback layout (e.g. 915x412).
/// Play/pause is controlled by tapping the artwork rather than a permanent
/// button.
class _WideStationPage extends ConsumerWidget {
  const _WideStationPage({
    required this.track,
    required this.isCurrent,
    required this.lowPowerMode,
    required this.flashIndicator,
    required this.onTapStage,
    required this.onOpenChat,
  });

  final YtmTrack track;
  final bool isCurrent;
  final bool lowPowerMode;
  final bool flashIndicator;
  final VoidCallback onTapStage;
  final VoidCallback onOpenChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(stationControllerProvider);
    final loaded = state.loadedVideoId == track.videoId;
    final isPlaying = loaded && state.isPlaying;
    final isPaused = loaded && state.status == StationPlaybackStatus.paused;
    final isLoading = loaded && state.status == StationPlaybackStatus.loading;
    final hasError = loaded && state.status == StationPlaybackStatus.error;
    final showIndicator =
        isCurrent && (isPaused || (isPlaying && flashIndicator) || isLoading);
    final l10n = context.l10n;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          const reservedHeight = 160.0;
          final maxWidth = math.max(0.0, constraints.maxWidth - 48);
          final byHeight = math.max(
            0.0,
            (constraints.maxHeight - reservedHeight) * 16 / 9,
          );
          final artWidth = math.min(math.min(maxWidth, byHeight), 420.0);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 44),
                if (artWidth >= 80)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      width: artWidth,
                      height: artWidth * 9 / 16,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _StationArtwork(url: track.artworkUrl),
                          Positioned.fill(
                            child: _StageTapTarget(
                              tapKey: isCurrent
                                  ? const Key('station_video_tap_area')
                                  : null,
                              isPlaying: isPlaying,
                              isLoading: isLoading,
                              onTap: isCurrent ? onTapStage : null,
                            ),
                          ),
                          if (showIndicator)
                            IgnorePointer(
                              child: _CenterPlaybackIndicator(
                                isPlaying: isPlaying,
                                isLoading: isLoading,
                                dimBackdrop: isPaused,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                SizedBox(
                  width: math.max(artWidth, math.min(maxWidth, 360.0)),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AutoScrollText(
                              key: Key('station_title_${track.videoId}'),
                              text: track.title,
                              lowPowerMode: lowPowerMode || !isCurrent,
                              paused: isPaused,
                              style: const TextStyle(
                                fontSize: 19,
                                height: 1.22,
                                letterSpacing: -0.2,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const StationLiveBadge(),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.25,
                                      color: Colors.white.withValues(
                                        alpha: 0.72,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Semantics(
                        container: true,
                        button: true,
                        label: l10n.stationLiveChat,
                        excludeSemantics: true,
                        child: SizedBox(
                          width: kMinTapTarget,
                          height: kMinTapTarget,
                          child: IconButton(
                            key: isCurrent
                                ? const Key('station_chat_btn')
                                : null,
                            tooltip: l10n.stationLiveChat,
                            constraints: kMinTapTargetConstraints,
                            padding: EdgeInsets.zero,
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.14,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: const Size(
                                kMinTapTarget,
                                kMinTapTarget,
                              ),
                            ),
                            onPressed: isCurrent ? onOpenChat : null,
                            icon: const Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 22,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasError)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      l10n.stationPlaybackFailed,
                      key: const Key('station_error_text'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.kotoneTheme.errorColor,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StationArtwork extends StatelessWidget {
  const _StationArtwork({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final provider = resolveArtworkImageProvider(url, targetSize: 800);
    if (provider == null) {
      return const ColoredBox(
        color: Color(0x33FFFFFF),
        child: Center(
          child: Icon(Icons.sensors_rounded, color: Colors.white70, size: 48),
        ),
      );
    }
    return Image(
      image: provider,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const ColoredBox(color: Color(0x33FFFFFF)),
    );
  }
}

class _StationEmpty extends StatelessWidget {
  const _StationEmpty();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            key: const Key('station_empty'),
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.sensors_rounded,
                color: Colors.white70,
                size: 48,
              ),
              const SizedBox(height: 16),
              Text(
                l10n.stationEmptyTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.stationEmptyHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
