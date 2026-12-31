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
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/app_message.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/widgets/ambient_background.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../player/presentation/widgets/auto_scroll_text.dart';
import '../../../player/presentation/widgets/player_more_sheet.dart';
import '../../../player/presentation/widgets/player_overlay_host.dart';
import '../../../player/presentation/widgets/sleep_timer_indicator.dart';
import '../../../player/presentation/widgets/video_surface_view.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../tv/presentation/widgets/tv_back_coordinator.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_identity.dart';
import '../../domain/station_live_chat_models.dart';
import '../../domain/station_models.dart';
import '../controllers/station_controller.dart';
import '../controllers/station_live_chat_controller.dart';
import '../providers/station_availability_provider.dart';
import '../providers/station_catalog_providers.dart';
import '../providers/station_hidden_provider.dart';
import '../widgets/station_action_rail.dart';
import '../widgets/station_channel_row.dart';
import '../widgets/station_comments_sheet.dart';
import '../widgets/station_description_panel.dart';
import '../widgets/station_live_badge.dart';
import '../widgets/station_live_palette.dart';

/// Strict 16:9 geometry for the mobile portrait station live screen when
/// transitioning from the full-bleed vertical live view into the comments
/// sheet, which sits directly beneath the video.
class _StationLiveGeometry {
  _StationLiveGeometry({required Size viewportSize, required this.safePadding})
    : viewportWidth = viewportSize.width,
      viewportHeight = viewportSize.height,
      isCompactHeight = viewportSize.height < 700 {
    final headerBottom =
        safePadding.top + PlayerArtworkLayout.artworkHeaderHeight;
    final minSheetContentHeight = isCompactHeight ? 200.0 : 260.0;
    final reservedSheetHeight = minSheetContentHeight + safePadding.bottom;
    final availableVideoHeight = math.max(
      96.0,
      viewportHeight - headerBottom - reservedSheetHeight,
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
    sheetTop = expandedVideoRect.bottom;
  }

  final EdgeInsets safePadding;
  final double viewportWidth;
  final double viewportHeight;
  final bool isCompactHeight;
  late final Rect collapsedVideoRect;
  late final Rect expandedVideoRect;
  late final double sheetTop;

  double get sheetHeight => math.max(0.0, viewportHeight - sheetTop);
}

/// Transition progress at which the vertical overlay is fully faded out.
const double _railHiddenAt = 0.45;

/// Portrait layout mode for [StationScreen].
String _stationErrorText(AppLocalizations l10n, StationState state) =>
    state.errorMessage?.kind == AppMessageKind.stationOffAir
    ? l10n.stationOffAir
    : l10n.stationPlaybackFailed;

enum _StationPortraitLayout { vertical, expandedChat, expandedDescription }

/// Dedicated station live player screen (left of Home).
///
/// Mirrors YouTube's mobile vertical live stream player (`immersive_live_player`):
/// no in-screen play/pause controls (managed via [StationMiniPlayer]),
/// auto-play when entering the tab or settling after vertical swipes,
/// single-tap to switch between full-bleed vertical view and 16:9 video,
/// double-tap to toggle like, a trailing action rail, a read-only live chat
/// sheet that slides away to the view it was opened from, and vertical swipe
/// station paging that wraps around in every mode.
class StationScreen extends ConsumerStatefulWidget {
  const StationScreen({
    super.key,
    this.isPageVisible = true,
    this.onRegisterBackHandler,
  });

  /// Whether this tab is currently visible in [AppShell]'s keep-alive pager.
  final bool isPageVisible;

  /// Registers this tab's back handler with [AppShell] (non-TV only).
  final void Function(bool Function()? handler)? onRegisterBackHandler;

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

  /// 1.0 while live chat covers the lower area, 0.0 while the description
  /// panel beneath it is fully revealed. Header drags move it directly.
  late final AnimationController _chatPanelController;

  /// Vertical position of the current station inside the 16:9 frame, in frame
  /// heights: 0.0 at rest, negative while the next station follows from below,
  /// positive while the previous one follows from above.
  late final AnimationController _frameShift;
  late final StationController _stationNotifier;
  late final StationLiveChatController _chatNotifier;
  late final StationDescriptionController _descriptionNotifier;
  late final TvBackCoordinator _tvBackCoordinator;

  bool _appResumed = true;
  bool _isWideViewport = false;
  bool _handledBackInMicrotask = false;
  _StationPortraitLayout _layout = _StationPortraitLayout.vertical;

  /// View the live chat was opened from, where swiping it away returns to.
  _StationPortraitLayout _chatOrigin = _StationPortraitLayout.vertical;

  // The pager has no ends, so that stations wrap around. `_page` is the page
  // showing the current station and every other page is counted from there.
  static const int _initialPage = 10000;
  int _page = _initialPage;
  int _pageIndex = 0;
  List<YtmTrack> _pagerItems = const [];

  /// Layout the pager was created for, null while there is no pager.
  bool? _pagerIsWide;

  /// Whether the pager is following a change it did not make itself.
  bool _pagerFollowing = false;
  int _pagerFollowSeq = 0;

  bool _expandedVideoDragging = false;
  double _expandedVideoDragDy = 0.0;

  /// The OS took the last pointer over, for example to go home. Recognizers
  /// report such a drag as an ordinary end.
  bool _pointerCancelled = false;
  bool _visibilitySyncScheduled = false;
  bool? _lastReportedVideoVisible;
  bool _wideChatModalOpen = false;

  /// The stations are still to be checked during this visit.
  bool _awaitsAvailabilityCheck = false;

  /// The next first station comes from undoing "hide".
  bool _undoingHide = false;
  bool? _likeFeedbackLiked;
  int _likeFeedbackSeq = 0;
  Timer? _likeFeedbackTimer;
  Offset? _tapFeedbackPosition;
  int _tapFeedbackSeq = 0;
  final FocusNode _prevStationFocusNode = FocusNode(
    debugLabel: 'station_prev_btn',
  );
  final FocusNode _nextStationFocusNode = FocusNode(
    debugLabel: 'station_next_btn',
  );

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
    _tvBackCoordinator = ref.read(tvBackCoordinatorProvider);
    widget.onRegisterBackHandler?.call(_handleBack);
    if (ref.read(isTvModeProvider)) {
      _tvBackCoordinator.registerStationCommentSheet(
        isOpen: () => _isExpanded,
        close: _exitExpandedToVertical,
      );
    }
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _pageController = PageController(
      initialPage: _initialPage,
      keepPage: false,
    );
    _sheetController = AnimationController(
      vsync: this,
      duration: AppMotion.page,
    );
    _chatPanelController = AnimationController(
      vsync: this,
      duration: AppMotion.medium,
      value: 1.0,
    );
    _frameShift = AnimationController(
      vsync: this,
      lowerBound: -1.0,
      upperBound: 1.0,
      value: 0.0,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ensureStations();
      if (widget.isPageVisible) _checkAvailabilityOncePlaying();
      _syncVisibilityNow();
      if (widget.isPageVisible) {
        unawaited(_stationNotifier.ensurePlayingCurrent());
        _syncChatActivation();
      }
    });
  }

  void _ensureStations({bool force = false}) => unawaited(
    ref
        .read(stationSearchDiscoveryProvider.notifier)
        .ensureNeeded(force: force),
  );

  /// Checks the listed stations once per visit, after one started to play:
  /// starting it must not compete with the checks.
  void _checkAvailabilityOncePlaying() {
    _awaitsAvailabilityCheck = true;
    _onStationStatus(ref.read(stationControllerProvider).status);
  }

  void _onStationStatus(StationPlaybackStatus status) {
    if (!_awaitsAvailabilityCheck || status != StationPlaybackStatus.playing) {
      return;
    }
    _awaitsAvailabilityCheck = false;
    unawaited(refreshStationAvailability(ref));
  }

  @override
  void didUpdateWidget(covariant StationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRegisterBackHandler != widget.onRegisterBackHandler) {
      oldWidget.onRegisterBackHandler?.call(null);
      widget.onRegisterBackHandler?.call(_handleBack);
    }
    if (oldWidget.isPageVisible != widget.isPageVisible) {
      _scheduleVisibilitySync();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!widget.isPageVisible) {
          _awaitsAvailabilityCheck = false;
          ref.read(stationAvailabilityProvider.notifier).stopRefresh();
          _likeFeedbackTimer?.cancel();
          if (_likeFeedbackLiked != null) {
            setState(() => _likeFeedbackLiked = null);
          }
          if (!_wideChatModalOpen) {
            _chatNotifier.deactivate();
          }
        } else {
          _ensureStations();
          _checkAvailabilityOncePlaying();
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

  bool _handleBack() {
    if (!mounted || ref.read(isTvModeProvider) || !widget.isPageVisible) {
      return false;
    }
    if (_handledBackInMicrotask) return true;
    if (!_isExpanded) return false;
    _handledBackInMicrotask = true;
    scheduleMicrotask(() => _handledBackInMicrotask = false);
    _exitExpandedToVertical();
    return true;
  }

  @override
  void dispose() {
    widget.onRegisterBackHandler?.call(null);
    _likeFeedbackTimer?.cancel();
    _tvBackCoordinator.unregisterStationCommentSheet(_exitExpandedToVertical);
    _prevStationFocusNode.dispose();
    _nextStationFocusNode.dispose();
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
    _chatPanelController.dispose();
    _frameShift.dispose();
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

  void _toggleCurrentLike() {
    final current = ref.read(stationControllerProvider).current;
    if (current == null || current.videoId.isEmpty) return;
    if (isWebRuntime) {
      unawaited(showWebAppInstallDialog(context));
      return;
    }
    unawaited(ref.read(playerControllerProvider.notifier).toggleLike(current));
  }

  void _handleDoubleTapLike() {
    final current = ref.read(stationControllerProvider).current;
    if (current == null || current.videoId.isEmpty) return;
    if (isWebRuntime) {
      unawaited(showWebAppInstallDialog(context));
      return;
    }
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
    _enterExpandedDescription();
  }

  bool get _reduceMotion =>
      ref.read(effectiveLowPowerProvider) ||
      ref.read(isTvModeProvider) ||
      MediaQuery.disableAnimationsOf(context);

  /// Brief ripple at the tapped point while the layout switches.
  void _showTapFeedback(Offset globalPosition) {
    final box = context.findRenderObject();
    if (_reduceMotion || box is! RenderBox || !box.hasSize) return;
    setState(() {
      _tapFeedbackPosition = box.globalToLocal(globalPosition);
      _tapFeedbackSeq++;
    });
  }

  /// Moves the chat sheet to cover (true) or reveal (false) the description,
  /// continuing from wherever a header drag left it.
  void _moveChatPanel({required bool open}) {
    final target = open ? 1.0 : 0.0;
    if (_reduceMotion || _sheetController.value == 0.0) {
      _chatPanelController.value = target;
      return;
    }
    unawaited(
      _chatPanelController.animateTo(target, curve: AppMotion.standard),
    );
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
    _frameShift.stop();
  }

  void _handleExpandedVideoVerticalDragUpdate(
    DragUpdateDetails details,
    double frameHeight,
  ) {
    _expandedVideoDragDy += details.delta.dy;
    if (!_isExpanded ||
        _reduceMotion ||
        frameHeight <= 0 ||
        ref.read(stationControllerProvider).items.length < 2) {
      return;
    }
    _frameShift.value += details.delta.dy / frameHeight;
  }

  void _handleExpandedVideoVerticalDragEnd(DragEndDetails details) {
    if (_pointerCancelled) {
      _handleExpandedVideoVerticalDragCancel();
      return;
    }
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
    final stationState = ref.read(stationControllerProvider);
    final count = stationState.items.length;
    if (delta == 0 || count < 2) {
      _settleFrame();
      return;
    }
    _stationNotifier.onPageChanged(
      (stationState.index + delta) % count,
      step: delta,
    );
  }

  void _handleExpandedVideoVerticalDragCancel() {
    _expandedVideoDragging = false;
    _expandedVideoDragDy = 0.0;
    _settleFrame();
  }

  /// Slides the 16:9 frame from wherever it is back to rest.
  void _settleFrame() {
    if (_frameShift.value == 0.0) return;
    if (_reduceMotion) {
      _frameShift.value = 0.0;
      return;
    }
    unawaited(
      _frameShift.animateTo(
        0.0,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
  }

  /// Slides the new station into the 16:9 frame. The frame already shows it, so
  /// it first moves to where a drag left it, or just outside.
  void _slideFrame(int step) {
    _expandedVideoDragDy = 0.0;
    if (step == 0 || !_isExpanded || _reduceMotion) {
      _frameShift.value = 0.0;
      return;
    }
    _frameShift.value += step;
    _settleFrame();
  }

  static bool _sameStations(List<YtmTrack> a, List<YtmTrack> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].videoId != b[i].videoId) return false;
    }
    return true;
  }

  /// 1 or -1 when [to] is the station next to [from] (wrapping), otherwise 0.
  static int _stepBetween(int from, int to, StationState state) {
    final count = state.items.length;
    if (count < 2) return 0;
    if (count == 2) {
      return state.switchStep != 0 ? state.switchStep : (to - from).sign;
    }
    final distance = (to - from) % count;
    if (distance == 1) return 1;
    return distance == count - 1 ? -1 : 0;
  }

  int _indexOnPage(int page, StationState state) =>
      (state.index + page - _page) % state.items.length;

  /// Called while building, so that a page shows the station it stands for
  /// whatever happened to the list, the layout or the pager before.
  void _bindPager(StationState state, {required bool? isWide}) {
    if (_pagerIsWide != isWide) {
      // A new PageView starts from its initial page.
      _pagerIsWide = isWide;
      _page = _initialPage;
      _pagerFollowing = false;
      _pagerFollowSeq++;
    }
    _pageIndex = state.index;
    _pagerItems = state.items;
  }

  ScrollPhysics _pagerPhysics(StationState state, {bool locked = false}) =>
      locked || state.items.length < 2
      ? const NeverScrollableScrollPhysics()
      : const PageScrollPhysics();

  void _handlePageChanged(int page) {
    final delta = page - _page;
    if (_pagerFollowing || delta == 0) return;
    final state = ref.read(stationControllerProvider);
    if (state.items.isEmpty) return;
    final index = _indexOnPage(page, state);
    _page = page;
    _pageIndex = index;
    _stationNotifier.onPageChanged(index, step: delta.sign);
  }

  /// Follows station changes that did not come from the pager.
  void _followIndex(int index) {
    if (index == _pageIndex) return;
    final state = ref.read(stationControllerProvider);
    final step = _sameStations(_pagerItems, state.items)
        ? _stepBetween(_pageIndex, index, state)
        : 0;
    _pageIndex = index;
    _pagerItems = state.items;
    _slideFrame(step);
    _movePager(step);
  }

  void _movePager(int step) {
    if (!_pageController.hasClients) return;
    if (step == 0 || _isExpanded) {
      // Swap the station in place.
      if (!_pagerFollowing) return;
      _pagerFollowing = false;
      _pagerFollowSeq++;
      _page = _pageController.page?.round() ?? _page;
      _pageController.jumpToPage(_page);
      return;
    }
    _page += step;
    _pagerFollowing = true;
    final seq = ++_pagerFollowSeq;
    unawaited(
      _pageController
          .animateToPage(
            _page,
            duration: AppMotion.page,
            curve: AppMotion.standard,
          )
          .whenComplete(() {
            if (!mounted || seq != _pagerFollowSeq) return;
            _pagerFollowing = false;
            // A finger may have stopped the motion on another page.
            if (!_pageController.hasClients) return;
            _handlePageChanged(_pageController.page?.round() ?? _page);
          }),
    );
  }

  void _enterExpandedChat() {
    final current = ref.read(stationControllerProvider).current;
    if (current == null || _isWideViewport) return;
    if (_layout != _StationPortraitLayout.expandedChat) _chatOrigin = _layout;
    _expandTo(_StationPortraitLayout.expandedChat);
    unawaited(_chatNotifier.activate(current.videoId));
  }

  /// Opens 16:9 with the description, or reveals it by closing live chat.
  void _enterExpandedDescription() {
    if (_isWideViewport) return;
    final current = ref.read(stationControllerProvider).current;
    if (current == null) {
      _exitExpandedToVertical();
      return;
    }
    _expandTo(_StationPortraitLayout.expandedDescription);
    _chatNotifier.deactivate();
    unawaited(_descriptionNotifier.load(current.videoId));
  }

  void _expandTo(_StationPortraitLayout layout) {
    _moveChatPanel(open: layout == _StationPortraitLayout.expandedChat);
    if (_layout != layout) setState(() => _layout = layout);
    _raiseSheet();
  }

  void _raiseSheet() {
    unawaited(
      _sheetController.animateTo(
        1.0,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
  }

  void _exitExpandedToVertical() {
    _frameShift.value = 0.0;
    if (_layout != _StationPortraitLayout.vertical) {
      setState(() => _layout = _StationPortraitLayout.vertical);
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

  /// Fully closed panels leave the tree and would take the drag with them.
  static const double _minDraggedPanel = 0.02;

  bool get _chatOpenedFromVertical =>
      _chatOrigin == _StationPortraitLayout.vertical;

  /// What a chat header drag moves: the whole 16:9 layout when it leads back to
  /// the vertical view, or only the chat when the description is beneath it.
  AnimationController get _chatDragController =>
      _chatOpenedFromVertical ? _sheetController : _chatPanelController;

  void _handleChatHeaderDragStart(DragStartDetails _) {
    if (_layout != _StationPortraitLayout.expandedChat) return;
    _chatDragController.stop();
    if (_chatOpenedFromVertical) return;
    final currentId = ref.read(stationControllerProvider).current?.videoId;
    if (currentId != null) _descriptionNotifier.showCached(currentId);
  }

  void _handleChatHeaderDragUpdate(
    DragUpdateDetails details,
    double sheetHeight,
  ) {
    if (_layout != _StationPortraitLayout.expandedChat || sheetHeight <= 0) {
      return;
    }
    final controller = _chatDragController;
    controller.value = math.max(
      _minDraggedPanel,
      controller.value - details.delta.dy / sheetHeight,
    );
  }

  void _handleChatHeaderDragEnd(DragEndDetails details, double sheetHeight) {
    if (_layout != _StationPortraitLayout.expandedChat) return;
    if (_pointerCancelled) {
      _handleChatHeaderDragCancel();
      return;
    }
    final vy = details.primaryVelocity ?? 0.0;
    final draggedDy = (1.0 - _chatDragController.value) * sheetHeight;
    final threshold = math.max(64.0, sheetHeight * 0.25);
    if (vy <= 260 && (vy < -260 || draggedDy < threshold)) {
      _handleChatHeaderDragCancel();
    } else if (_chatOpenedFromVertical) {
      _exitExpandedToVertical();
    } else {
      _enterExpandedDescription();
    }
  }

  void _handleChatHeaderDragCancel() {
    if (_layout != _StationPortraitLayout.expandedChat) return;
    if (_chatOpenedFromVertical) {
      _raiseSheet();
    } else {
      _moveChatPanel(open: true);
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
    ref.listen<StationPlaybackStatus>(
      stationControllerProvider.select((s) => s.status),
      (_, next) => _onStationStatus(next),
    );
    ref.listen<int>(
      stationControllerProvider.select((s) => s.index),
      (_, next) => _followIndex(next),
    );
    ref.listen<List<YtmTrack>>(
      stationControllerProvider.select((s) => s.items),
      (previous, next) {
        if (previous != null && !_sameStations(previous, next)) {
          _frameShift.value = 0.0;
        }
      },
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
          if (_undoingHide) {
            _undoingHide = false;
          } else {
            unawaited(_stationNotifier.ensurePlayingCurrent());
          }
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

    // The stations of another account have to be looked for again.
    ref.listen(
      authControllerProvider.select(
        (s) => (s.isLoading, s.feedCacheScope, s.feedRevision),
      ),
      (_, _) {
        if (widget.isPageVisible) _ensureStations();
      },
    );

    final state = ref.watch(stationControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final isRouteVisible =
        widget.isPageVisible && PlayerOverlayHost.isOnStationPageOf(context);
    final isTvMode = ref.watch(isTvModeProvider);
    final current = state.current;
    final isCurrentLiked = ref.watch(
      playerControllerProvider.select(
        (s) => current != null && s.likedVideoIds.contains(current.videoId),
      ),
    );
    final l10n = context.l10n;

    final handlesBack = !isTvMode && widget.isPageVisible && _isExpanded;
    return PopScope(
      canPop: !handlesBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && handlesBack) {
          _handleBack();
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
                forceLandscape: isTvMode,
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
              _bindPager(state, isWide: state.items.isEmpty ? null : isWide);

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
                      palette: StationScreen.fallbackPalette,
                      artworkProvider: resolveArtworkImageProvider(
                        current?.artworkUrl,
                      ),
                      lowPowerMode: lowPowerMode,
                      preferStaticBake: isTvMode,
                      paused:
                          !state.isPlaying ||
                          state.loadedVideoId != current?.videoId,
                    ),
                  ),
                  const Positioned.fill(
                    child: ColoredBox(color: Color(0x38000000)),
                  ),
                  if (state.items.isEmpty)
                    _StationEmpty(
                      allHidden: ref.watch(stationAllHiddenProvider),
                      onRetry: _refreshStationCatalog,
                    )
                  else if (isWide)
                    _buildWidePager(
                      state,
                      lowPowerMode,
                      isTvMode: isTvMode,
                      safePadding: safePadding,
                    )
                  else
                    Listener(
                      // Both run before the recognizers see the event.
                      onPointerDown: (_) => _pointerCancelled = false,
                      onPointerCancel: (_) => _pointerCancelled = true,
                      child: _buildPortraitBody(
                        context,
                        state: state,
                        geom: geom,
                        lowPowerMode: lowPowerMode || isTvMode,
                        isRouteVisible: isRouteVisible,
                        isCurrentLiked: isCurrentLiked,
                      ),
                    ),
                  if (!_isExpanded)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      // iOS may report the home indicator only as padding.
                      height: math.max(
                        MediaQuery.systemGestureInsetsOf(context).bottom,
                        safePadding.bottom,
                      ),
                      child: const _SystemGestureGuard(),
                    ),
                  _buildTopBar(
                    context,
                    state,
                    current,
                    safePadding,
                    isWide,
                    isTvMode: isTvMode,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  void _refreshStationCatalog() => _ensureStations(force: true);

  void _skipStationOnTv(int delta, int currentIndex, int totalCount) {
    final targetIndex = currentIndex + delta;
    if (targetIndex < 0 || targetIndex >= totalCount) return;
    unawaited(ref.read(stationControllerProvider.notifier).skip(delta));
    // If the pressed button will become disabled at the boundary, keep focus
    // inside the fixed TV station controls rather than dropping it.
    if (delta > 0 && targetIndex >= totalCount - 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _prevStationFocusNode.canRequestFocus) {
          _prevStationFocusNode.requestFocus();
        }
      });
    } else if (delta < 0 && targetIndex <= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _nextStationFocusNode.canRequestFocus) {
          _nextStationFocusNode.requestFocus();
        }
      });
    }
  }

  Widget _buildTopBar(
    BuildContext context,
    StationState state,
    YtmTrack? current,
    EdgeInsets safePadding,
    bool isWide, {
    required bool isTvMode,
  }) {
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
            const SleepTimerIndicator.button(
              key: Key('station_sleep_timer_btn'),
            ),
            if (isTvMode)
              IconButton(
                key: const Key('station_refresh_btn'),
                tooltip: l10n.commonRefresh,
                constraints: kMinTapTargetConstraints,
                onPressed: _refreshStationCatalog,
                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              ),
            if (current != null)
              // The vertical layout offers "more" in the action rail, which is
              // gone by this point of the transition.
              AnimatedBuilder(
                animation: _sheetController,
                builder: (context, _) =>
                    !isWide && _sheetController.value < _railHiddenAt
                    ? const SizedBox(width: 12)
                    : IconButton(
                        key: const Key('station_more_btn'),
                        tooltip: l10n.playerMoreActions,
                        constraints: kMinTapTargetConstraints,
                        onPressed: () => _showMore(context, current),
                        icon: const Icon(
                          Icons.more_horiz_rounded,
                          color: Colors.white,
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWidePager(
    StationState state,
    bool lowPowerMode, {
    required bool isTvMode,
    required EdgeInsets safePadding,
  }) {
    final pager = PageView.builder(
      key: const Key('station_page_view'),
      controller: _pageController,
      scrollDirection: Axis.vertical,
      physics: _pagerPhysics(state),
      onPageChanged: _handlePageChanged,
      itemBuilder: (context, page) {
        final track = state.items[_indexOnPage(page, state)];
        return _WideStationPage(
          track: track,
          isCurrent: page == _page,
          lowPowerMode: lowPowerMode,
          onOpenChat: () => _openWideCommentsModal(context, track),
        );
      },
    );
    if (!isTvMode || state.items.isEmpty) {
      return pager;
    }

    final l10n = context.l10n;
    final hasMultiple = state.items.length > 1;
    final hasPrev = hasMultiple && state.index > 0;
    final hasNext = hasMultiple && state.index < state.items.length - 1;
    final currentLoaded = state.loadedVideoId == state.current?.videoId;
    final isLoading =
        currentLoaded && state.status == StationPlaybackStatus.loading;
    final hasError =
        currentLoaded && state.status == StationPlaybackStatus.error;
    final isPlaying = currentLoaded && state.isPlaying;
    // Keep TV transport controls outside PageView so repeated skipping never
    // destroys the focused button and Play/Pause/Retry stays D-pad reachable.
    return Stack(
      fit: StackFit.expand,
      children: [
        pager,
        Positioned(
          left: safePadding.left + 16,
          right: safePadding.right + 16,
          bottom: safePadding.bottom + 18,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  key: const Key('station_prev_btn'),
                  focusNode: _prevStationFocusNode,
                  tooltip: l10n.tvStationPrevious,
                  constraints: kMinTapTargetConstraints,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                    disabledBackgroundColor: Colors.white.withValues(
                      alpha: 0.05,
                    ),
                    minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                  ),
                  onPressed: hasPrev
                      ? () => _skipStationOnTv(
                          -1,
                          state.index,
                          state.items.length,
                        )
                      : null,
                  icon: Icon(
                    Icons.skip_previous_rounded,
                    color: hasPrev
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.32),
                  ),
                ),
                const SizedBox(width: 16),
                IconButton(
                  key: const Key('station_tv_play_pause_btn'),
                  tooltip: hasError
                      ? l10n.commonRetry
                      : isPlaying
                      ? l10n.commonPause
                      : l10n.commonPlay,
                  constraints: kMinTapTargetConstraints,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.22),
                    minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                  ),
                  onPressed: () => unawaited(
                    ref
                        .read(stationControllerProvider.notifier)
                        .togglePlayPause(),
                  ),
                  icon: isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          hasError
                              ? Icons.refresh_rounded
                              : isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                        ),
                ),
                const SizedBox(width: 16),
                IconButton(
                  key: const Key('station_next_btn'),
                  focusNode: _nextStationFocusNode,
                  tooltip: l10n.tvStationNext,
                  constraints: kMinTapTargetConstraints,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                    disabledBackgroundColor: Colors.white.withValues(
                      alpha: 0.05,
                    ),
                    minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                  ),
                  onPressed: hasNext
                      ? () =>
                            _skipStationOnTv(1, state.index, state.items.length)
                      : null,
                  icon: Icon(
                    Icons.skip_next_rounded,
                    color: hasNext
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.32),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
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
    // Only the frame of the loaded station may draw the one video surface.
    final surfaceVideoId =
        ownsPlayback && state.isUsingVideoBackend && isRouteVisible
        ? state.loadedVideoId
        : null;
    final loadedCurrent =
        current != null && state.loadedVideoId == current.videoId;
    final isLoading =
        loadedCurrent && state.status == StationPlaybackStatus.loading;
    final chatOverlayMaxHeight = geom.isCompactHeight ? 124.0 : 190.0;
    final l10n = context.l10n;
    final likeActionLabel = isCurrentLiked ? l10n.menuUnlike : l10n.menuLike;
    final reduceMotion =
        lowPowerMode || MediaQuery.disableAnimationsOf(context);

    final chatDetails = current != null && chatState.videoId == current.videoId
        ? chatState.streamDetails
        : null;
    final viewerCount = chatDetails?.viewerCountAt(
      ref.watch(stationClockProvider)(),
    );

    return AnimatedBuilder(
      animation: Listenable.merge([_sheetController, _chatPanelController]),
      builder: (context, _) {
        final t = _sheetController.value.clamp(0.0, 1.0);
        final isExpandedTransition = t > 0.005;
        final collapsedOverlayOpacity = (1.0 - (t / _railHiddenAt)).clamp(
          0.0,
          1.0,
        );
        final morphRect = Rect.lerp(
          geom.collapsedVideoRect,
          geom.expandedVideoRect,
          t,
        )!;
        final sheetOffsetY = (1.0 - t) * geom.sheetHeight;
        final chatPanelT = _chatPanelController.value;

        return Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              key: const Key('station_page_view'),
              controller: _pageController,
              scrollDirection: Axis.vertical,
              physics: _pagerPhysics(
                state,
                locked: _isExpanded || isExpandedTransition,
              ),
              onPageChanged: _handlePageChanged,
              itemBuilder: (context, page) {
                final track = state.items[_indexOnPage(page, state)];
                final isCurrent = page == _page;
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
                      surfaceVideoId == track.videoId &&
                      !isExpandedTransition,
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
                  isLiked: isCurrent
                      ? isCurrentLiked
                      : ref
                            .read(playerControllerProvider)
                            .likedVideoIds
                            .contains(track.videoId),
                  channelAvatarUrl: isCurrent
                      ? chatDetails?.channelAvatarUrl
                      : null,
                  viewerCount: isCurrent ? viewerCount : null,
                  onTapStage: _handleVerticalStageTap,
                  onTapStageAt: _showTapFeedback,
                  onDoubleTapLike: _handleDoubleTapLike,
                  onToggleLike: _toggleCurrentLike,
                  onOpenComments: _enterExpandedChat,
                  onOpenDescription: _enterExpandedDescription,
                  onMore: () => _showMore(context, track),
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
                      _buildExpandedFrames(
                        state,
                        surfaceVideoId: surfaceVideoId,
                        fit: t > 0.5 ? BoxFit.contain : BoxFit.cover,
                      ),
                      Positioned.fill(
                        child: _StageTapTarget(
                          tapKey: const Key('station_expanded_video_tap_area'),
                          semanticLabel: l10n.stationLayoutVertical,
                          likeActionLabel: likeActionLabel,
                          onTap: _handleExpandedVideoTap,
                          onTapAt: _showTapFeedback,
                          onDoubleTap: _handleDoubleTapLike,
                          onVerticalDragStart:
                              _handleExpandedVideoVerticalDragStart,
                          onVerticalDragUpdate: (details) =>
                              _handleExpandedVideoVerticalDragUpdate(
                                details,
                                morphRect.height,
                              ),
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
                left: 0,
                right: 0,
                top: geom.sheetTop,
                bottom: 0,
                child: ClipRect(
                  child: Transform.translate(
                    offset: Offset(0, sheetOffsetY),
                    child: _buildLowerPanels(
                      context,
                      current: current,
                      isLiked: isCurrentLiked,
                      sheetHeight: geom.sheetHeight,
                      chatPanelT: chatPanelT,
                    ),
                  ),
                ),
              ),
            if (_tapFeedbackPosition != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _TapFeedback(
                    key: ValueKey('station_tap_feedback_$_tapFeedbackSeq'),
                    position: _tapFeedbackPosition!,
                    onEnd: () => setState(() => _tapFeedbackPosition = null),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// The current station in the 16:9 frame and, while it slides, its neighbor.
  Widget _buildExpandedFrames(
    StationState state, {
    required String? surfaceVideoId,
    required BoxFit fit,
  }) {
    Widget frame(YtmTrack track, double offset) => Positioned.fill(
      // Keeps the surface alive when the station becomes the neighbor.
      key: ValueKey('station_expanded_frame_${track.videoId}'),
      child: FractionalTranslation(
        translation: Offset(0, offset),
        child: VideoSurfaceView(
          key: const Key('station_expanded_video_surface'),
          active: surfaceVideoId == track.videoId,
          fit: fit,
          fallback: _StationArtwork(url: track.artworkUrl),
        ),
      ),
    );

    return ClipRect(
      child: AnimatedBuilder(
        animation: _frameShift,
        builder: (context, _) {
          final shift = _frameShift.value;
          final count = state.items.length;
          final side = shift < 0 ? 1 : -1;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (shift != 0.0 && count > 1)
                frame(state.items[(state.index + side) % count], shift + side),
              frame(state.items[state.index], shift),
            ],
          );
        },
      ),
    );
  }

  /// Live chat stacked over the description. Both exist only while one slides
  /// over the other; the one being left is inert and silent.
  Widget _buildLowerPanels(
    BuildContext context, {
    required YtmTrack current,
    required bool isLiked,
    required double sheetHeight,
    required double chatPanelT,
  }) {
    Widget activeWhen(_StationPortraitLayout layout, Widget child) {
      final inactive = _layout != layout;
      return IgnorePointer(
        ignoring: inactive,
        child: ExcludeSemantics(excluding: inactive, child: child),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (chatPanelT < 1.0)
          activeWhen(
            _StationPortraitLayout.expandedDescription,
            StationDescriptionPanel(
              track: current,
              isLiked: isLiked,
              onToggleLike: _toggleCurrentLike,
              onOpenLiveChat: _enterExpandedChat,
              onOpenVertical: _exitExpandedToVertical,
              onOpenInYouTube: () => _openInYouTube(current),
            ),
          ),
        if (chatPanelT > 0.0)
          Transform.translate(
            offset: Offset(0, (1.0 - chatPanelT) * sheetHeight),
            child: activeWhen(
              _StationPortraitLayout.expandedChat,
              StationCommentsSheet(
                onOpenDescription: _enterExpandedDescription,
                onOpenVertical: _exitExpandedToVertical,
                onHeaderDragStart: _handleChatHeaderDragStart,
                onHeaderDragUpdate: (details) =>
                    _handleChatHeaderDragUpdate(details, sheetHeight),
                onHeaderDragEnd: (details) =>
                    _handleChatHeaderDragEnd(details, sheetHeight),
                onHeaderDragCancel: _handleChatHeaderDragCancel,
              ),
            ),
          ),
      ],
    );
  }

  void _openInYouTube(YtmTrack track) {
    unawaited(
      launchUrl(
        Uri.parse(
          'https://www.youtube.com/watch?v=${Uri.encodeQueryComponent(track.videoId)}',
        ),
        mode: LaunchMode.externalApplication,
      ),
    );
  }

  void _hideStation(YtmTrack track, AppMessagePresenter presenter) {
    final l10n = context.l10n;
    unawaited(_stationNotifier.hideStation(track));
    presenter.show(
      l10n.menuHideStationDone,
      // Beside the action rail: over it, "undo" would lie on the "more" button
      // needed for hiding the next station.
      margin: const EdgeInsetsDirectional.fromSTEB(16, 0, 80, 12),
      actionLabel: l10n.commonUndo,
      onAction: () {
        if (!mounted) return;
        // Coming back to an empty list must not start playback.
        _undoingHide = ref.read(stationControllerProvider).items.isEmpty;
        unawaited(() async {
          await ref.read(stationHiddenProvider.notifier).unhide(track);
          // The page hears of the station in the next frame, if it came back.
          await WidgetsBinding.instance.endOfFrame;
          _undoingHide = false;
        }());
      },
    );
  }

  Future<void> _showMore(BuildContext context, YtmTrack track) {
    final playerNotifier = ref.read(playerControllerProvider.notifier);
    final presenter = AppMessagePresenter.of(context);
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
        final inHistory = sheetRef.watch(
          stationHistoryProvider.select(
            (history) => history.any((t) => t.videoId == track.videoId),
          ),
        );
        final isHidden = sheetRef.watch(
          stationHiddenProvider.select(
            (hidden) => hidden?.any((t) => isSameStation(t, track)) ?? false,
          ),
        );
        final l10n = sheetContext.l10n;
        return [
          PlayerMoreSheetItem(
            key: const Key('station_menu_like'),
            icon: isLiked
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            label: isLiked
                ? sheetContext.l10n.menuUnlike
                : sheetContext.l10n.menuLike,
            onTap: () {
              if (isWebRuntime) {
                unawaited(showWebAppInstallDialog(context));
                return;
              }
              unawaited(playerNotifier.toggleLike(track));
            },
          ),
          PlayerMoreSheetItem(
            key: const Key('station_open_in_youtube'),
            icon: Icons.open_in_new_rounded,
            label: sheetContext.l10n.stationOpenInYouTube,
            onTap: () => _openInYouTube(track),
          ),
          if (inHistory)
            PlayerMoreSheetItem(
              key: const Key('station_remove_from_history'),
              icon: Icons.delete_outline_rounded,
              label: l10n.menuRemoveFromShelf(l10n.stationHistoryTitle),
              onTap: () {
                unawaited(
                  ref
                      .read(stationHistoryProvider.notifier)
                      .remove(track.videoId),
                );
                presenter.show(
                  l10n.menuRemovedFromShelf(l10n.stationHistoryTitle),
                  severity: AppMessageSeverity.info,
                );
              },
            ),
          if (isHidden)
            PlayerMoreSheetItem(
              key: const Key('station_unhide'),
              icon: Icons.visibility_outlined,
              label: l10n.menuUnhideStation,
              onTap: () => unawaited(
                ref.read(stationHiddenProvider.notifier).unhide(track),
              ),
            )
          else if (track.isStation)
            PlayerMoreSheetItem(
              key: const Key('station_hide'),
              icon: Icons.visibility_off_outlined,
              label: l10n.menuHideStation,
              onTap: () => _hideStation(track, presenter),
            ),
        ];
      },
    );
  }
}

/// Swallows vertical drags that start where the OS listens for its home gesture,
/// so that going home never pages to another station. Taps and horizontal
/// swipes pass through.
class _SystemGestureGuard extends StatelessWidget {
  const _SystemGestureGuard();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('station_system_gesture_guard'),
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      onVerticalDragStart: (_) {},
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
    this.onTapAt,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
  });

  final Key? tapKey;
  final String semanticLabel;
  final String likeActionLabel;
  final VoidCallback? onTap;

  /// Global position of a confirmed single tap (not called for semantics taps).
  final ValueChanged<Offset>? onTapAt;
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
      onTapUp: onTapAt == null || onTap == null
          ? null
          : (details) => onTapAt!(details.globalPosition),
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
    final heart = Icon(
      liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      key: const Key('station_like_feedback_indicator'),
      size: 96,
      color: liked ? StationLivePalette.liked : Colors.white,
      shadows: const [Shadow(color: Color(0x73000000), blurRadius: 18)],
    );

    return Center(
      child: ExcludeSemantics(
        child: reduceMotion
            ? heart
            : TweenAnimationBuilder<double>(
                key: ValueKey('station_like_anim_$seq'),
                tween: Tween<double>(begin: 0.0, end: 1.0),
                duration: StationScreen.likeFeedbackDuration,
                builder: (context, t, child) {
                  // Pop in with a slight overshoot, hold, then grow and fade.
                  final pop = Curves.easeOutBack.transform(
                    (t / 0.3).clamp(0.0, 1.0),
                  );
                  final leave = Curves.easeIn.transform(
                    ((t - 0.65) / 0.35).clamp(0.0, 1.0),
                  );
                  return Opacity(
                    opacity: 1.0 - leave,
                    child: Transform.scale(
                      scale: 0.5 + 0.5 * pop + 0.3 * leave,
                      child: child,
                    ),
                  );
                },
                child: heart,
              ),
      ),
    );
  }
}

/// Expanding, fading ring at the point that switched the layout.
class _TapFeedback extends StatelessWidget {
  const _TapFeedback({super.key, required this.position, required this.onEnd});

  static const double _radius = 44;

  final Offset position;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: AppMotion.page,
      curve: Curves.easeOut,
      onEnd: onEnd,
      builder: (context, t, _) => Stack(
        children: [
          Positioned.fromRect(
            rect: Rect.fromCircle(center: position, radius: _radius * t),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.28 * (1.0 - t)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-bleed vertical live stream page mirroring YouTube's
/// `immersive_live_player`: no in-screen play/pause buttons, top-faded inline
/// live chat overlay above the channel and title, a trailing action rail,
/// single-tap to enter 16:9 + description (or live chat when tapping the chat),
/// and double-tap to toggle like.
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
    required this.isLiked,
    required this.channelAvatarUrl,
    required this.viewerCount,
    required this.onTapStage,
    required this.onTapStageAt,
    required this.onDoubleTapLike,
    required this.onToggleLike,
    required this.onOpenComments,
    required this.onOpenDescription,
    required this.onMore,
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
  final bool isLiked;
  final String? channelAvatarUrl;
  final int? viewerCount;
  final VoidCallback onTapStage;
  final ValueChanged<Offset> onTapStageAt;
  final VoidCallback onDoubleTapLike;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenComments;
  final VoidCallback onOpenDescription;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final loaded = state.loadedVideoId == track.videoId;
    final isPaused = loaded && state.status == StationPlaybackStatus.paused;
    final hasError = loaded && state.status == StationPlaybackStatus.error;
    final l10n = context.l10n;
    final showRailLabels =
        MediaQuery.sizeOf(context).height >= 700 &&
        MediaQuery.textScalerOf(context).scale(10) <= 13.05;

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
          height: safePadding.bottom + 280,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.42),
                    Colors.black.withValues(alpha: 0.72),
                  ],
                  stops: const [0.0, 0.52, 1.0],
                ),
              ),
            ),
          ),
        ),
        // Single-tap transitions to 16:9 + description; double-tap toggles like.
        if (overlayOpacity > 0.05)
          Positioned.fill(
            child: _StageTapTarget(
              tapKey: isCurrent ? const Key('station_video_tap_area') : null,
              semanticLabel: l10n.stationLayoutStandard,
              likeActionLabel: likeActionLabel,
              onTap: isCurrent ? onTapStage : null,
              onTapAt: onTapStageAt,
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
        if (overlayOpacity > 0)
          Positioned(
            left: safePadding.left,
            right: safePadding.right,
            bottom: safePadding.bottom + 14,
            child: IgnorePointer(
              ignoring: overlayOpacity < 0.2,
              child: Opacity(
                opacity: overlayOpacity,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: _buildInfo(
                          context,
                          isPaused: isPaused,
                          hasError: hasError,
                        ),
                      ),
                      const SizedBox(width: 8),
                      StationActionRail(
                        isLiked: isLiked,
                        showLabels: showRailLabels,
                        enabled: isCurrent,
                        onLike: onToggleLike,
                        onOpenChat: onOpenComments,
                        onOpenDescription: onOpenDescription,
                        onMore: onMore,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Inline chat above the channel and title. Only the chat takes taps, so the
  /// text below it still belongs to the stage gestures.
  Widget _buildInfo(
    BuildContext context, {
    required bool isPaused,
    required bool hasError,
  }) {
    final l10n = context.l10n;
    return Column(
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
            pillKey: isCurrent ? const Key('station_chat_entry_pill') : null,
            label: chatStatus == StationLiveChatStatus.unavailable
                ? l10n.stationLiveChatUnavailable
                : l10n.stationLiveChat,
            onTap: isCurrent ? onOpenComments : null,
          ),
        const SizedBox(height: 8),
        IgnorePointer(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              StationChannelRow(
                channelName: track.artist,
                avatarUrl: channelAvatarUrl,
                viewerCount: viewerCount,
                avatarSize: 32,
                shadows: StationLivePalette.onVideoShadows,
              ),
              const SizedBox(height: 8),
              AutoScrollText(
                key: Key('station_title_${track.videoId}'),
                text: track.title,
                lowPowerMode: lowPowerMode || !isCurrent,
                paused: isPaused,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  shadows: StationLivePalette.onVideoShadows,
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
                        _stationErrorText(l10n, state),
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
    final isTvMode = ref.watch(isTvModeProvider);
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
                              lowPowerMode:
                                  lowPowerMode || isTvMode || !isCurrent,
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
                      _stationErrorText(l10n, state),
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
  const _StationEmpty({required this.allHidden, required this.onRetry});

  /// Whether there are stations, but the user hides them all.
  final bool allHidden;
  final VoidCallback onRetry;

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
                allHidden
                    ? l10n.stationEmptyHiddenHint(l10n.settingsCatAudio)
                    : l10n.stationEmptyHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('station_empty_retry_btn'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                ),
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(l10n.commonRetry),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
