import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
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
import '../../../player/presentation/providers/player_providers.dart';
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
import '../widgets/station_description_panel.dart';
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

/// Portrait layout mode for [StationScreen].
enum _StationPortraitLayout { vertical, expandedChat, expandedDescription }

/// Dedicated station live player screen (left of Home).
///
/// Mirrors YouTube's mobile vertical live stream player (`immersive_live_player`):
/// no in-screen play/pause controls (managed via [StationMiniPlayer]),
/// auto-play when entering the tab or settling after vertical swipes,
/// single-tap to switch between full-bleed vertical view and 16:9 video,
/// double-tap to toggle like, a read-only live chat sheet that transitions to
/// a plain-text stream description panel when closed, and vertical swipe
/// station paging while in 16:9 mode.
class StationScreen extends ConsumerStatefulWidget {
  const StationScreen({super.key, this.isPageVisible = true});

  /// Whether this tab is currently visible in [AppShell]'s keep-alive pager.
  final bool isPageVisible;

  /// Dark backdrop matching the full-screen song player.
  static const Color backgroundColor = Color(0xFF07070B);

  static const Duration likeFeedbackDuration = Duration(milliseconds: 800);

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
  late final StationDescriptionController _descriptionNotifier;

  bool _appResumed = true;
  bool _isWideViewport = false;
  _StationPortraitLayout _layout = _StationPortraitLayout.vertical;
  double _chatDismissDragDy = 0.0;
  bool _expandedVideoDragging = false;
  double _expandedVideoDragDy = 0.0;
  bool _visibilitySyncScheduled = false;
  bool? _lastReportedVideoVisible;
  bool _wideChatModalOpen = false;
  bool? _likeFeedbackLiked;
  int _likeFeedbackSeq = 0;
  Timer? _likeFeedbackTimer;

  bool get _isExpanded => _layout != _StationPortraitLayout.vertical;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _stationNotifier = ref.read(stationControllerProvider.notifier);
    _chatNotifier = ref.read(stationLiveChatControllerProvider.notifier);
    _descriptionNotifier = ref.read(
      stationDescriptionControllerProvider.notifier,
    );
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
          _likeFeedbackTimer?.cancel();
          if (_likeFeedbackLiked != null) {
            setState(() => _likeFeedbackLiked = null);
          }
          if (!_wideChatModalOpen) {
            _chatNotifier.deactivate();
          }
        } else {
          unawaited(_stationNotifier.ensurePlayingCurrent());
          _syncChatActivation();
          if (_layout == _StationPortraitLayout.expandedDescription) {
            final currentId = ref
                .read(stationControllerProvider)
                .current
                ?.videoId;
            if (currentId != null && currentId.isNotEmpty) {
              unawaited(_descriptionNotifier.load(currentId));
            }
          }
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
    _likeFeedbackTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    final stationNotifier = _stationNotifier;
    final chatNotifier = _chatNotifier;
    final descriptionNotifier = _descriptionNotifier;
    unawaited(
      Future<void>.microtask(() {
        stationNotifier.setVideoSurfaceVisible(false);
        chatNotifier.deactivate();
        descriptionNotifier.clear();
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
        (!_isWideViewport || _wideChatModalOpen) &&
        _layout != _StationPortraitLayout.expandedDescription;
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

  void _handleDoubleTapLike() {
    final current = ref.read(stationControllerProvider).current;
    if (current == null || current.videoId.isEmpty) return;
    final wasLiked = ref
        .read(playerControllerProvider)
        .likedVideoIds
        .contains(current.videoId);
    final nextLiked = !wasLiked;
    unawaited(ref.read(playerControllerProvider.notifier).toggleLike(current));
    _likeFeedbackTimer?.cancel();
    setState(() {
      _likeFeedbackLiked = nextLiked;
      _likeFeedbackSeq++;
    });
    _likeFeedbackTimer = Timer(StationScreen.likeFeedbackDuration, () {
      if (!mounted) return;
      if (_likeFeedbackLiked != null) {
        setState(() => _likeFeedbackLiked = null);
      }
    });
  }

  void _handleVerticalStageTap() {
    if (_sheetController.isAnimating || _isExpanded) return;
    _enterExpandedChat();
  }

  void _handleExpandedVideoTap() {
    if (_expandedVideoDragging ||
        _sheetController.isAnimating ||
        !_isExpanded) {
      return;
    }
    _exitExpandedToVertical();
  }

  void _handleExpandedVideoVerticalDragStart(DragStartDetails _) {
    _expandedVideoDragging = true;
    _expandedVideoDragDy = 0.0;
  }

  void _handleExpandedVideoVerticalDragUpdate(DragUpdateDetails details) {
    _expandedVideoDragDy += details.delta.dy;
  }

  void _handleExpandedVideoVerticalDragEnd(DragEndDetails details) {
    final dy = _expandedVideoDragDy;
    final vy = details.primaryVelocity ?? 0.0;
    _expandedVideoDragging = false;
    _expandedVideoDragDy = 0.0;

    var delta = 0;
    if (vy < -240 || (vy <= 240 && dy <= -44.0)) {
      delta = 1;
    } else if (vy > 240 || (vy >= -240 && dy >= 44.0)) {
      delta = -1;
    }
    if (delta == 0) return;

    final stationState = ref.read(stationControllerProvider);
    if (stationState.items.isEmpty) return;
    final nextIndex = (stationState.index + delta).clamp(
      0,
      stationState.items.length - 1,
    );
    if (nextIndex == stationState.index) return;
    _stationNotifier.onPageChanged(nextIndex);
  }

  void _handleExpandedVideoVerticalDragCancel() {
    _expandedVideoDragging = false;
    _expandedVideoDragDy = 0.0;
  }

  void _followIndex(int index) {
    if (!_pageController.hasClients) return;
    final page = _pageController.page?.round();
    if (page == index) return;
    if (_isExpanded) {
      _pageController.jumpToPage(index);
      return;
    }
    unawaited(
      _pageController.animateToPage(
        index,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
  }

  void _enterExpandedChat() {
    final current = ref.read(stationControllerProvider).current;
    if (current == null || _isWideViewport) return;
    if (_layout != _StationPortraitLayout.expandedChat ||
        _chatDismissDragDy != 0.0) {
      setState(() {
        _layout = _StationPortraitLayout.expandedChat;
        _chatDismissDragDy = 0.0;
      });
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

  void _closeChatToDescription() {
    if (_isWideViewport) return;
    final current = ref.read(stationControllerProvider).current;
    if (current == null) {
      _exitExpandedToVertical();
      return;
    }
    setState(() {
      _layout = _StationPortraitLayout.expandedDescription;
      _chatDismissDragDy = 0.0;
    });
    if (_sheetController.value < 1.0) {
      unawaited(
        _sheetController.animateTo(
          1.0,
          duration: AppMotion.medium,
          curve: AppMotion.standard,
        ),
      );
    }
    _chatNotifier.deactivate();
    unawaited(_descriptionNotifier.load(current.videoId));
  }

  void _reopenChatFromDescription() {
    final current = ref.read(stationControllerProvider).current;
    if (current == null || _isWideViewport) return;
    setState(() {
      _layout = _StationPortraitLayout.expandedChat;
      _chatDismissDragDy = 0.0;
    });
    unawaited(_chatNotifier.activate(current.videoId));
  }

  void _exitExpandedToVertical() {
    if (_layout != _StationPortraitLayout.vertical ||
        _chatDismissDragDy != 0.0) {
      setState(() {
        _layout = _StationPortraitLayout.vertical;
        _chatDismissDragDy = 0.0;
      });
    }
    unawaited(
      _sheetController.animateTo(
        0.0,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
    _syncChatActivation();
  }

  void _handleChatHeaderDragStart(DragStartDetails _) {
    if (_layout != _StationPortraitLayout.expandedChat) return;
    _chatDismissDragDy = 0.0;
  }

  void _handleChatHeaderDragUpdate(
    DragUpdateDetails details,
    double sheetHeight,
  ) {
    if (_layout != _StationPortraitLayout.expandedChat) return;
    final maxDrag = math.max(120.0, sheetHeight);
    final next = (_chatDismissDragDy + details.delta.dy).clamp(0.0, maxDrag);
    if (next != _chatDismissDragDy) {
      setState(() => _chatDismissDragDy = next);
    }
  }

  void _handleChatHeaderDragEnd(DragEndDetails details, double sheetHeight) {
    if (_layout != _StationPortraitLayout.expandedChat) return;
    final vy = details.primaryVelocity ?? 0.0;
    final threshold = math.max(64.0, sheetHeight * 0.25);
    final shouldClose =
        vy > 260 || (vy >= -260 && _chatDismissDragDy >= threshold);
    if (shouldClose) {
      _closeChatToDescription();
    } else if (_chatDismissDragDy != 0.0) {
      setState(() => _chatDismissDragDy = 0.0);
    }
  }

  void _handleChatHeaderDragCancel() {
    if (_chatDismissDragDy != 0.0) {
      setState(() => _chatDismissDragDy = 0.0);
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
        _likeFeedbackTimer?.cancel();
        if (_likeFeedbackLiked != null) {
          setState(() => _likeFeedbackLiked = null);
        }
        if (prev == null && next != null && widget.isPageVisible) {
          unawaited(_stationNotifier.ensurePlayingCurrent());
        }
        if (next == null || next.isEmpty) {
          if (_isExpanded) _exitExpandedToVertical();
          _chatNotifier.deactivate();
          _descriptionNotifier.clear();
        } else if (widget.isPageVisible && _appResumed && !_isWideViewport) {
          if (_layout == _StationPortraitLayout.expandedDescription) {
            _chatNotifier.deactivate();
            unawaited(_descriptionNotifier.load(next));
          } else {
            unawaited(_chatNotifier.activate(next));
          }
        }
      },
    );

    final state = ref.watch(stationControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final isRouteVisible =
        widget.isPageVisible && PlayerOverlayHost.isOnStationPageOf(context);
    final current = state.current;
    final isCurrentLiked = ref.watch(
      playerControllerProvider.select(
        (s) => current != null && s.likedVideoIds.contains(current.videoId),
      ),
    );
    final l10n = context.l10n;

    return PopScope(
      canPop: !_isExpanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isExpanded) {
          _exitExpandedToVertical();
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
                  if (_isWideViewport && _isExpanded) {
                    _exitExpandedToVertical();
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
                      isCurrentLiked: isCurrentLiked,
                    ),
                  _buildTopBar(context, state, current, safePadding),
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
      onPageChanged: (index) {
        if (index == ref.read(stationControllerProvider).index) return;
        ref.read(stationControllerProvider.notifier).onPageChanged(index);
      },
      itemBuilder: (context, index) => _WideStationPage(
        track: state.items[index],
        isCurrent: index == state.index,
        lowPowerMode: lowPowerMode,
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
    required bool isCurrentLiked,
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
    final isLoading =
        loadedCurrent && state.status == StationPlaybackStatus.loading;
    final chatOverlayMaxHeight = geom.isCompactHeight ? 124.0 : 190.0;
    final l10n = context.l10n;
    final likeActionLabel = isCurrentLiked ? l10n.menuUnlike : l10n.menuLike;
    final reduceMotion =
        lowPowerMode || MediaQuery.disableAnimationsOf(context);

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
        final isDescriptionPanel =
            _layout == _StationPortraitLayout.expandedDescription;

        return Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              key: const Key('station_page_view'),
              controller: _pageController,
              scrollDirection: Axis.vertical,
              physics: (_isExpanded || isExpandedTransition)
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: state.items.length,
              onPageChanged: (index) {
                if (index == ref.read(stationControllerProvider).index) return;
                ref
                    .read(stationControllerProvider.notifier)
                    .onPageChanged(index);
              },
              itemBuilder: (context, index) {
                final track = state.items[index];
                final isCurrent = index == state.index;
                final isTrackChat = chatState.videoId == track.videoId;
                return _VerticalLiveStationPage(
                  track: track,
                  isCurrent: isCurrent,
                  state: state,
                  lowPowerMode: lowPowerMode,
                  reduceMotion: reduceMotion,
                  safePadding: geom.safePadding,
                  overlayOpacity: collapsedOverlayOpacity,
                  chatOverlayMaxHeight: chatOverlayMaxHeight,
                  renderLiveVideoSurface:
                      isCurrent &&
                      isVideoReadyForCurrent &&
                      !isExpandedTransition &&
                      isRouteVisible,
                  showBuffering:
                      isCurrent && !isExpandedTransition && isLoading,
                  likeFeedbackLiked: isCurrent && !isExpandedTransition
                      ? _likeFeedbackLiked
                      : null,
                  likeFeedbackSeq: _likeFeedbackSeq,
                  likeActionLabel: likeActionLabel,
                  chatMessages: isCurrent && isTrackChat
                      ? chatState.messages
                      : const <StationLiveChatMessage>[],
                  chatStatus: isCurrent && isTrackChat
                      ? chatState.status
                      : StationLiveChatStatus.idle,
                  onTapStage: _handleVerticalStageTap,
                  onDoubleTapLike: _handleDoubleTapLike,
                  onOpenComments: _enterExpandedChat,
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
                          semanticLabel: l10n.stationLayoutVertical,
                          likeActionLabel: likeActionLabel,
                          onTap: _handleExpandedVideoTap,
                          onDoubleTap: _handleDoubleTapLike,
                          onVerticalDragStart:
                              _handleExpandedVideoVerticalDragStart,
                          onVerticalDragUpdate:
                              _handleExpandedVideoVerticalDragUpdate,
                          onVerticalDragEnd:
                              _handleExpandedVideoVerticalDragEnd,
                          onVerticalDragCancel:
                              _handleExpandedVideoVerticalDragCancel,
                        ),
                      ),
                      if (isLoading && t > 0.2)
                        const IgnorePointer(child: _BufferingIndicator()),
                      if (_likeFeedbackLiked != null && t > 0.2)
                        IgnorePointer(
                          child: _LikeFeedbackIndicator(
                            liked: _likeFeedbackLiked!,
                            seq: _likeFeedbackSeq,
                            reduceMotion: reduceMotion,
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
                child: ClipRect(
                  child: Transform.translate(
                    offset: Offset(
                      0,
                      sheetOffsetY +
                          (isDescriptionPanel ? 0.0 : _chatDismissDragDy),
                    ),
                    child: isDescriptionPanel
                        ? StationDescriptionPanel(
                            onOpenLiveChat: _reopenChatFromDescription,
                          )
                        : StationCommentsSheet(
                            onClose: _closeChatToDescription,
                            onHeaderDragStart: _handleChatHeaderDragStart,
                            onHeaderDragUpdate: (details) =>
                                _handleChatHeaderDragUpdate(
                                  details,
                                  geom.sheetHeight,
                                ),
                            onHeaderDragEnd: (details) =>
                                _handleChatHeaderDragEnd(
                                  details,
                                  geom.sheetHeight,
                                ),
                            onHeaderDragCancel: _handleChatHeaderDragCancel,
                          ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _showMore(BuildContext context, YtmTrack track) {
    final playerNotifier = ref.read(playerControllerProvider.notifier);
    return showPlayerMoreSheet(
      context,
      title: track.title,
      subtitle: track.artist,
      artworkUrl: track.artworkUrl,
      itemsBuilder: (sheetContext, sheetRef) {
        final isLiked = sheetRef.watch(
          playerControllerProvider.select(
            (s) => s.likedVideoIds.contains(track.videoId),
          ),
        );
        return [
          PlayerMoreSheetItem(
            key: const Key('station_menu_like'),
            icon: isLiked
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            label: isLiked
                ? sheetContext.l10n.menuUnlike
                : sheetContext.l10n.menuLike,
            onTap: () => unawaited(playerNotifier.toggleLike(track)),
          ),
          PlayerMoreSheetItem(
            key: const Key('station_open_in_youtube'),
            icon: Icons.open_in_new_rounded,
            label: sheetContext.l10n.stationOpenInYouTube,
            onTap: () => launchUrl(
              Uri.parse(
                'https://www.youtube.com/watch?v=${Uri.encodeQueryComponent(track.videoId)}',
              ),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ];
      },
    );
  }
}

/// Full-area stage tap target with TalkBack/VoiceOver semantics for layout
/// switching and a custom semantics action for like toggling.
class _StageTapTarget extends StatelessWidget {
  const _StageTapTarget({
    required this.tapKey,
    required this.semanticLabel,
    required this.likeActionLabel,
    required this.onTap,
    required this.onDoubleTap,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
  });

  final Key? tapKey;
  final String semanticLabel;
  final String likeActionLabel;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final GestureDragStartCallback? onVerticalDragStart;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final VoidCallback? onVerticalDragCancel;

  @override
  Widget build(BuildContext context) {
    final gesture = GestureDetector(
      key: tapKey,
      behavior: HitTestBehavior.translucent,
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onVerticalDragStart: onVerticalDragStart,
      onVerticalDragUpdate: onVerticalDragUpdate,
      onVerticalDragEnd: onVerticalDragEnd,
      onVerticalDragCancel: onVerticalDragCancel,
    );
    if (onTap == null && onDoubleTap == null) return gesture;
    return Semantics(
      container: true,
      button: true,
      label: semanticLabel,
      onTap: onTap,
      customSemanticsActions: onDoubleTap != null
          ? {CustomSemanticsAction(label: likeActionLabel): onDoubleTap!}
          : null,
      excludeSemantics: true,
      child: gesture,
    );
  }
}

/// Non-interactive buffering spinner shown while a station stream is loading.
class _BufferingIndicator extends StatelessWidget {
  const _BufferingIndicator();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ExcludeSemantics(
        child: Container(
          key: const Key('station_loading_indicator'),
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.44),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// Transient centered heart indicator shown after double-tapping to like or
/// unlike the current station track.
class _LikeFeedbackIndicator extends StatelessWidget {
  const _LikeFeedbackIndicator({
    required this.liked,
    required this.seq,
    required this.reduceMotion,
  });

  final bool liked;
  final int seq;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final badge = Container(
      key: const Key('station_like_feedback_indicator'),
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.48),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(
        liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        size: 40,
        color: liked ? const Color(0xFFFF3B5C) : Colors.white,
      ),
    );

    return Center(
      child: ExcludeSemantics(
        child: reduceMotion
            ? badge
            : TweenAnimationBuilder<double>(
                key: ValueKey('station_like_anim_$seq'),
                tween: Tween<double>(begin: 0.72, end: 1.0),
                duration: AppMotion.fast,
                curve: Curves.easeOutBack,
                builder: (context, scale, child) =>
                    Transform.scale(scale: scale, child: child),
                child: badge,
              ),
      ),
    );
  }
}

/// Full-bleed vertical live stream page mirroring YouTube's
/// `immersive_live_player`: no in-screen play/pause buttons, top-faded inline
/// live chat overlay above compact metadata, single-tap to enter 16:9 + live
/// chat, and double-tap to toggle like.
class _VerticalLiveStationPage extends StatelessWidget {
  const _VerticalLiveStationPage({
    required this.track,
    required this.isCurrent,
    required this.state,
    required this.lowPowerMode,
    required this.reduceMotion,
    required this.safePadding,
    required this.overlayOpacity,
    required this.chatOverlayMaxHeight,
    required this.renderLiveVideoSurface,
    required this.showBuffering,
    required this.likeFeedbackLiked,
    required this.likeFeedbackSeq,
    required this.likeActionLabel,
    required this.chatMessages,
    required this.chatStatus,
    required this.onTapStage,
    required this.onDoubleTapLike,
    required this.onOpenComments,
  });

  final YtmTrack track;
  final bool isCurrent;
  final StationState state;
  final bool lowPowerMode;
  final bool reduceMotion;
  final EdgeInsets safePadding;
  final double overlayOpacity;
  final double chatOverlayMaxHeight;
  final bool renderLiveVideoSurface;
  final bool showBuffering;
  final bool? likeFeedbackLiked;
  final int likeFeedbackSeq;
  final String likeActionLabel;
  final List<StationLiveChatMessage> chatMessages;
  final StationLiveChatStatus chatStatus;
  final VoidCallback onTapStage;
  final VoidCallback onDoubleTapLike;
  final VoidCallback onOpenComments;

  @override
  Widget build(BuildContext context) {
    final loaded = state.loadedVideoId == track.videoId;
    final isPaused = loaded && state.status == StationPlaybackStatus.paused;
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
        // Single-tap transitions to 16:9 + live chat; double-tap toggles like.
        if (overlayOpacity > 0.05)
          Positioned.fill(
            child: _StageTapTarget(
              tapKey: isCurrent ? const Key('station_video_tap_area') : null,
              semanticLabel: l10n.stationLayoutStandard,
              likeActionLabel: likeActionLabel,
              onTap: isCurrent ? onTapStage : null,
              onDoubleTap: isCurrent ? onDoubleTapLike : null,
            ),
          ),
        if (showBuffering && overlayOpacity > 0.05)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: overlayOpacity,
                child: const _BufferingIndicator(),
              ),
            ),
          ),
        if (likeFeedbackLiked != null && overlayOpacity > 0.05)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: overlayOpacity,
                child: _LikeFeedbackIndicator(
                  liked: likeFeedbackLiked!,
                  seq: likeFeedbackSeq,
                  reduceMotion: reduceMotion,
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

/// Metadata band sitting directly beneath the 16:9 video when the lower panel
/// (live chat or stream description) is open.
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
/// Play/pause is controlled exclusively via [StationMiniPlayer].
class _WideStationPage extends ConsumerWidget {
  const _WideStationPage({
    required this.track,
    required this.isCurrent,
    required this.lowPowerMode,
    required this.onOpenChat,
  });

  final YtmTrack track;
  final bool isCurrent;
  final bool lowPowerMode;
  final VoidCallback onOpenChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(stationControllerProvider);
    final loaded = state.loadedVideoId == track.videoId;
    final isPaused = loaded && state.status == StationPlaybackStatus.paused;
    final isLoading = loaded && state.status == StationPlaybackStatus.loading;
    final hasError = loaded && state.status == StationPlaybackStatus.error;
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
                          if (isCurrent && isLoading)
                            const IgnorePointer(child: _BufferingIndicator()),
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
