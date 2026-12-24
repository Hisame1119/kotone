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
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/widgets/auto_scroll_text.dart';
import '../../../player/presentation/widgets/player_more_sheet.dart';
import '../../../player/presentation/widgets/video_surface_view.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_models.dart';
import '../controllers/station_controller.dart';
import '../controllers/station_live_chat_controller.dart';
import '../providers/station_catalog_providers.dart';
import '../widgets/station_comments_sheet.dart';
import '../widgets/station_live_badge.dart';

/// Strict 16:9 geometry for the mobile portrait station live screen when
/// transitioning from the full-bleed Shorts feed into the comments sheet.
class _StationLiveGeometry {
  _StationLiveGeometry({required Size viewportSize, required this.safePadding})
    : viewportWidth = viewportSize.width,
      viewportHeight = viewportSize.height,
      isCompactHeight = viewportSize.height < 700 {
    final headerBottom =
        safePadding.top + PlayerArtworkLayout.artworkHeaderHeight;
    controlsBandHeight = isCompactHeight ? 60.0 : 68.0;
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
/// On mobile portrait, renders a YouTube Shorts live-stream-style vertical
/// pager that transitions smoothly into a top 16:9 video + controls band +
/// read-only live chat comments sheet when tapped.
class StationScreen extends ConsumerStatefulWidget {
  const StationScreen({super.key, this.isPageVisible = true});

  /// Whether this tab is currently visible in [AppShell]'s keep-alive pager.
  final bool isPageVisible;

  /// Dark backdrop matching the full-screen song player.
  static const Color backgroundColor = Color(0xFF07070B);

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
    // Fetch station search discovery when first mounted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(stationSearchDiscoveryProvider.notifier).ensureFetched(),
      );
      _syncVisibilityNow();
    });
  }

  @override
  void didUpdateWidget(covariant StationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPageVisible != widget.isPageVisible) {
      _scheduleVisibilitySync();
      if (!widget.isPageVisible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || widget.isPageVisible) return;
          _chatNotifier.deactivate();
        });
      } else if (_sheetOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !widget.isPageVisible || !_sheetOpen) return;
          final currentId = ref
              .read(stationControllerProvider)
              .current
              ?.videoId;
          if (currentId != null && currentId.isNotEmpty) {
            unawaited(_chatNotifier.activate(currentId));
          }
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _chatNotifier.setAppResumed(_appResumed);
    if (!mounted) return;
    _syncVisibilityNow();
  }

  @override
  void dispose() {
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
    final effectiveVisible =
        widget.isPageVisible && _appResumed && !_isWideViewport;
    if (_lastReportedVideoVisible == effectiveVisible) return;
    _lastReportedVideoVisible = effectiveVisible;
    _stationNotifier.setVideoSurfaceVisible(effectiveVisible);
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
    _chatNotifier.deactivate();
    unawaited(
      _sheetController.animateTo(
        0.0,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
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
      _chatNotifier.deactivate();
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
        if (!_sheetOpen || prev == next) return;
        if (next == null || next.isEmpty) {
          _closeCommentsSheet();
        } else if (widget.isPageVisible) {
          unawaited(_chatNotifier.activate(next));
        }
      },
    );

    final state = ref.watch(stationControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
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
                if (isWide && _sheetOpen) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _isWideViewport && _sheetOpen) {
                      _closeCommentsSheet();
                    }
                  });
                }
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
      onPageChanged: (index) =>
          ref.read(stationControllerProvider.notifier).onPageChanged(index),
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
  }) {
    final current = state.current;
    final chatState = ref.watch(stationLiveChatControllerProvider);
    final isVideoReadyForCurrent =
        current != null &&
        state.isUsingVideoBackend &&
        state.loadedVideoId == current.videoId;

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
                return _ShortsStationPage(
                  track: track,
                  isCurrent: isCurrent,
                  state: state,
                  lowPowerMode: lowPowerMode,
                  safePadding: geom.safePadding,
                  overlayOpacity: collapsedOverlayOpacity,
                  renderLiveVideoSurface:
                      isCurrent &&
                      isVideoReadyForCurrent &&
                      !isExpandedTransition &&
                      widget.isPageVisible,
                  chatPreviewText:
                      isCurrent && chatState.videoId == track.videoId
                      ? chatState.latestMessage?.text
                      : null,
                  onTapStage: _openCommentsSheet,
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
                  child: VideoSurfaceView(
                    key: const Key('station_expanded_video_surface'),
                    active: isVideoReadyForCurrent && widget.isPageVisible,
                    fit: t > 0.5 ? BoxFit.contain : BoxFit.cover,
                    fallback: _StationArtwork(url: current.artworkUrl),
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
                    child: _StationSheetControlsBand(
                      track: current,
                      state: state,
                    ),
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

/// Collapsed YouTube Shorts live-stream-style page for mobile portrait.
class _ShortsStationPage extends ConsumerWidget {
  const _ShortsStationPage({
    required this.track,
    required this.isCurrent,
    required this.state,
    required this.lowPowerMode,
    required this.safePadding,
    required this.overlayOpacity,
    required this.renderLiveVideoSurface,
    required this.chatPreviewText,
    required this.onTapStage,
    required this.onOpenComments,
  });

  final YtmTrack track;
  final bool isCurrent;
  final StationState state;
  final bool lowPowerMode;
  final EdgeInsets safePadding;
  final double overlayOpacity;
  final bool renderLiveVideoSurface;
  final String? chatPreviewText;
  final VoidCallback onTapStage;
  final VoidCallback onOpenComments;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = state.loadedVideoId == track.videoId;
    final isPlaying = loaded && state.isPlaying;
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
        // Top and bottom gradient scrims for header/metadata contrast.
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
          height: safePadding.bottom + 240,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.84),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Tapping the stage body opens the video + comments sheet layout while
        // leaving horizontal/vertical paging gestures untouched.
        if (overlayOpacity > 0.05)
          Positioned.fill(
            child: GestureDetector(
              key: isCurrent ? const Key('station_video_tap_area') : null,
              behavior: HitTestBehavior.translucent,
              onTap: isCurrent ? onTapStage : null,
            ),
          ),
        if (overlayOpacity > 0.01)
          PositionedDirectional(
            start: safePadding.left + 16,
            end: safePadding.right + 76,
            bottom: safePadding.bottom + 20,
            child: IgnorePointer(
              ignoring: overlayOpacity < 0.2,
              child: Opacity(
                opacity: overlayOpacity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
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
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.88),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    AutoScrollText(
                      key: Key('station_title_${track.videoId}'),
                      text: track.title,
                      lowPowerMode: lowPowerMode || !isCurrent,
                      style: const TextStyle(
                        fontSize: 19,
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
                    const SizedBox(height: 10),
                    Semantics(
                      container: true,
                      button: true,
                      label: l10n.stationLiveChat,
                      excludeSemantics: true,
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: isCurrent
                              ? const Key('station_chat_entry_pill')
                              : null,
                          borderRadius: BorderRadius.circular(999),
                          onTap: isCurrent ? onOpenComments : null,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: kMinTapTarget,
                            ),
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
                                          chatPreviewText ??
                                              l10n.stationLiveChat,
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
                    ),
                  ],
                ),
              ),
            ),
          ),
        // Trailing vertical Shorts action column: dedicated Play/Pause and
        // Live chat buttons (>= 44pt each, isolated from the stage tap area).
        if (overlayOpacity > 0.01)
          PositionedDirectional(
            end: safePadding.right + 12,
            bottom: safePadding.bottom + 24,
            child: IgnorePointer(
              ignoring: overlayOpacity < 0.2,
              child: Opacity(
                opacity: overlayOpacity,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TactileScaleTap(
                      pressedScale: 0.92,
                      child: SizedBox(
                        width: 52,
                        height: 52,
                        child: Semantics(
                          key: Key('station_play_pause_${track.videoId}'),
                          button: true,
                          label: isLoading
                              ? l10n.menuLoading
                              : isPlaying
                              ? l10n.commonPause
                              : l10n.commonPlay,
                          excludeSemantics: true,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                              padding: EdgeInsets.zero,
                              shape: const CircleBorder(),
                            ),
                            onPressed: () {
                              if (!isCurrent) return;
                              unawaited(
                                ref
                                    .read(stationControllerProvider.notifier)
                                    .togglePlayPause(),
                              );
                            },
                            child: isLoading
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: Colors.black,
                                    ),
                                  )
                                : Icon(
                                    isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 30,
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Semantics(
                      container: true,
                      button: true,
                      label: l10n.stationLiveChat,
                      excludeSemantics: true,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: IconButton(
                          key: isCurrent ? const Key('station_chat_btn') : null,
                          tooltip: l10n.stationLiveChat,
                          constraints: kMinTapTargetConstraints,
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black.withValues(
                              alpha: 0.48,
                            ),
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.20),
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            minimumSize: const Size(
                              kMinTapTarget,
                              kMinTapTarget,
                            ),
                          ),
                          onPressed: isCurrent ? onOpenComments : null,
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
            ),
          ),
      ],
    );
  }
}

/// Controls band sitting directly beneath the 16:9 video when the comments
/// sheet is open, holding stream metadata and a dedicated Play/Pause button.
class _StationSheetControlsBand extends ConsumerWidget {
  const _StationSheetControlsBand({required this.track, required this.state});

  final YtmTrack track;
  final StationState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = state.loadedVideoId == track.videoId;
    final isPlaying = loaded && state.isPlaying;
    final isLoading = loaded && state.status == StationPlaybackStatus.loading;
    final l10n = context.l10n;

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 12, 4),
      child: Row(
        children: [
          Expanded(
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
          ),
          const SizedBox(width: 8),
          Semantics(
            container: true,
            button: true,
            label: isLoading
                ? l10n.menuLoading
                : isPlaying
                ? l10n.commonPause
                : l10n.commonPlay,
            excludeSemantics: true,
            child: SizedBox(
              width: kMinTapTarget,
              height: kMinTapTarget,
              child: FilledButton(
                key: const Key('station_sheet_play_pause_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  padding: EdgeInsets.zero,
                  shape: const CircleBorder(),
                  minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                ),
                onPressed: () => unawaited(
                  ref
                      .read(stationControllerProvider.notifier)
                      .togglePlayPause(),
                ),
                child: isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.black,
                        ),
                      )
                    : Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 26,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Safe audio-only wide/landscape fallback layout (e.g. 915x412).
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
    final isPlaying = loaded && state.isPlaying;
    final isLoading = loaded && state.status == StationPlaybackStatus.loading;
    final hasError = loaded && state.status == StationPlaybackStatus.error;
    final l10n = context.l10n;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          const reservedHeight = 220.0;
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
                      child: _StationArtwork(url: track.artworkUrl),
                    ),
                  ),
                const SizedBox(height: 14),
                SizedBox(
                  width: math.max(artWidth, math.min(maxWidth, 360.0)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AutoScrollText(
                        key: Key('station_title_${track.videoId}'),
                        text: track.title,
                        lowPowerMode: lowPowerMode || !isCurrent,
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
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TactileScaleTap(
                      pressedScale: 0.92,
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Semantics(
                          key: Key('station_play_pause_${track.videoId}'),
                          button: true,
                          label: isLoading
                              ? l10n.menuLoading
                              : isPlaying
                              ? l10n.commonPause
                              : l10n.commonPlay,
                          excludeSemantics: true,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                              padding: EdgeInsets.zero,
                              shape: const CircleBorder(),
                            ),
                            onPressed: () {
                              if (!isCurrent) return;
                              unawaited(
                                ref
                                    .read(stationControllerProvider.notifier)
                                    .togglePlayPause(),
                              );
                            },
                            child: isLoading
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.black,
                                    ),
                                  )
                                : Icon(
                                    isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 32,
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Semantics(
                      container: true,
                      button: true,
                      label: l10n.stationLiveChat,
                      excludeSemantics: true,
                      child: SizedBox(
                        width: kMinTapTarget,
                        height: kMinTapTarget,
                        child: IconButton(
                          key: isCurrent ? const Key('station_chat_btn') : null,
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
