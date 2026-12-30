import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../core/app_message.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../../../l10n/locale_format.dart';
import '../../../cast/presentation/cast_sheet.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/download_queue_labels.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../lyrics/data/unison/unison_community_service.dart';
import '../../../lyrics/domain/hidden_lyrics_models.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/providers/unison_community_provider.dart';
import '../../../lyrics/presentation/widgets/ambient_background.dart';
import '../../../lyrics/presentation/widgets/lyrics_offset_control.dart';
import '../../../lyrics/presentation/widgets/lyrics_view.dart';
import '../../../tv/presentation/widgets/tv_back_coordinator.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../../tv/presentation/widgets/tv_unison_attribution_bar.dart';
import '../../../ytm/data/ytm_innertube_client.dart';
import '../../../ytm/domain/video_pairing_models.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../../ytm/presentation/widgets/library_collection_menu.dart';
import '../../../ytm/presentation/widgets/mix_icon.dart';
import '../../../ytm/presentation/widgets/ytm_menu_sheet.dart';
import '../../../ytm/presentation/widgets/ytm_track_navigation.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../../ytm/presentation/widgets/ytm_playlist_actions.dart';
import '../../../ytm/presentation/widgets/ytm_shelf_section.dart';
import '../../../ytm/presentation/widgets/ytm_track_tile.dart';
import '../../../settings/presentation/providers/appearance_provider.dart';
import '../../../settings/presentation/providers/autoplay_provider.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../../settings/presentation/providers/playback_speed_provider.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../settings/presentation/providers/video_quality_provider.dart';
import '../../../settings/presentation/sheet/account_sheet.dart';
import '../../../settings/presentation/sheet/sheet_route.dart';
import '../../../settings/presentation/widgets/playback_speed_sheet.dart';
import '../../../settings/presentation/widgets/video_quality_sheet.dart';
import '../../domain/like_count_format.dart';
import '../../domain/player_models.dart';
import '../controllers/player_controller.dart';
import '../providers/playback_owner_provider.dart';
import '../providers/player_overlay_provider.dart';
import '../providers/player_providers.dart';
import '../providers/video_surface_provider.dart';
import '../widgets/auto_scroll_text.dart';
import '../widgets/horizontal_track_swipe.dart';
import '../widgets/player_more_sheet.dart';
import '../widgets/queue_add_feedback.dart';
import '../widgets/queue_mini_bar.dart';
import '../widgets/scrub_seek.dart';
import '../widgets/sleep_timer_indicator.dart';
import '../widgets/sleep_timer_sheet.dart';
import '../widgets/track_artist_album_line.dart';
import '../widgets/video_surface_view.dart';
import 'fullscreen_video_screen.dart';

enum _VerticalDragTarget { none, collapsePlayer, drawer }

enum _HeaderVoteMode { disabled, unison, localHide }

class _MobileQueueGeometry {
  _MobileQueueGeometry({
    required Size viewportSize,
    required this.safePadding,
    this.includeWebVolumeBar = false,
    this.videoMode = false,
  }) : isCompactHeight = viewportSize.height < 700,
       fullTop = safePadding.top + QueueMiniBar.height,
       peekBarHeight =
           safePadding.bottom +
           _FullScreenPlayerScreenState._queuePeekBarHeight,
       peekSheetTop =
           viewportSize.height -
           (safePadding.bottom +
               _FullScreenPlayerScreenState._queuePeekBarHeight),
       artSize = PlayerArtworkLayout.computeExpandedArtworkSize(
         viewportSize,
         isWide: false,
       ),
       viewportWidth = viewportSize.width,
       viewportHeight = viewportSize.height {
    topGap = PlayerArtworkLayout.computeExpandedArtworkTopGap(
      viewportSize: viewportSize,
      safePadding: safePadding,
      artworkSize: artSize,
    );
    final safeWidth = viewportWidth - safePadding.horizontal;
    final squareTop =
        safePadding.top + PlayerArtworkLayout.artworkHeaderHeight + topGap;
    peekMetaTop = squareTop + artSize;
    if (videoMode) {
      // Keep an exact 16:9 video frame centered vertically inside the artwork
      // slot so metadata and transport controls stay steady across mode switches.
      final maxPeekVideoHeight = math.max(96.0, artSize);
      final peekVideoHeight = math.min(
        safeWidth * 9.0 / 16.0,
        maxPeekVideoHeight,
      );
      final peekVideoWidth = peekVideoHeight * 16.0 / 9.0;
      peekArtRect = Rect.fromLTWH(
        safePadding.left + (safeWidth - peekVideoWidth) / 2.0,
        squareTop + (artSize - peekVideoHeight) / 2.0,
        peekVideoWidth,
        peekVideoHeight,
      );
    } else {
      peekArtRect = Rect.fromLTWH(
        safePadding.left + (safeWidth - artSize) / 2,
        squareTop,
        artSize,
        artSize,
      );
    }

    halfControlsBandHeight = isCompactHeight ? 72.0 : 84.0;
    final maxHalfSheetTop = math.max(
      fullTop + halfControlsBandHeight + 80.0,
      viewportHeight - (isCompactHeight ? 240.0 : 290.0),
    );
    final minHalfSheetTop = math.min(
      fullTop + halfControlsBandHeight + 100.0,
      maxHalfSheetTop,
    );
    if (videoMode) {
      // Reserve top safe area + header band for top-right actions, then place
      // an exact 16:9 media frame directly below (scaling both width and height
      // proportionally on tight-height viewports) with controls and sheet under it.
      final headerBottom =
          safePadding.top + PlayerArtworkLayout.artworkHeaderHeight;
      final availableHalfVideoHeight = math.max(
        96.0,
        maxHalfSheetTop - halfControlsBandHeight - headerBottom,
      );
      final halfVideoHeight = math.min(
        viewportWidth * 9.0 / 16.0,
        availableHalfVideoHeight,
      );
      final halfVideoWidth = halfVideoHeight * 16.0 / 9.0;
      halfArtHeight = headerBottom + halfVideoHeight;
      halfSheetTop = halfArtHeight + halfControlsBandHeight;
      halfArtRect = Rect.fromLTWH(
        (viewportWidth - halfVideoWidth) / 2.0,
        headerBottom,
        halfVideoWidth,
        halfVideoHeight,
      );
    } else {
      final desiredHalfSheetTop = math.min(
        viewportWidth + halfControlsBandHeight,
        viewportHeight * 0.56,
      );
      halfSheetTop = desiredHalfSheetTop.clamp(
        minHalfSheetTop,
        maxHalfSheetTop,
      );
      halfArtHeight = math.max(
        halfSheetTop - halfControlsBandHeight,
        safePadding.top + 96.0,
      );
      halfArtRect = Rect.fromLTWH(0.0, 0.0, viewportWidth, halfArtHeight);
    }
    fullArtRect = Rect.fromLTWH(14.0, safePadding.top + 10.0, 40.0, 40.0);

    playSize = isCompactHeight ? 58.0 : 72.0;
    transportGap = isCompactHeight ? 8.0 : 12.0;
    final webVolumeExtraHeight = includeWebVolumeBar
        ? (isCompactHeight ? 36.0 : 42.0)
        : 0.0;
    final peekControlsHeight =
        44.0 + transportGap + playSize + webVolumeExtraHeight;
    final baseMetaHeight = isCompactHeight ? 118.0 : 148.0;
    final availableBelowArt = peekSheetTop - peekMetaTop;
    final extraSpace = math.max(
      0.0,
      availableBelowArt - baseMetaHeight - peekControlsHeight,
    );
    final metaGapExtra = (extraSpace * 0.08).clamp(0.0, 10.0);
    final minPeekDockTop = peekMetaTop + (isCompactHeight ? 114.0 : 146.0);
    final maxPeekDockTop = math.max(
      minPeekDockTop,
      peekSheetTop - peekControlsHeight - (isCompactHeight ? 8.0 : 16.0),
    );
    final desiredPeekDockTop = peekMetaTop + baseMetaHeight + metaGapExtra;
    peekDockTop = desiredPeekDockTop.clamp(minPeekDockTop, maxPeekDockTop);
    // PlayerCapsuleScrubBar のトラック中心 (y = 14) を全面ジャケ写の下端に合わせる
    halfDockTop = halfArtHeight - 14.0;
  }

  final EdgeInsets safePadding;
  final bool includeWebVolumeBar;
  final bool videoMode;
  final double viewportWidth;
  final double viewportHeight;
  final bool isCompactHeight;
  final double fullTop;
  final double peekBarHeight;
  final double peekSheetTop;
  final double artSize;
  late final double topGap;
  late final double peekMetaTop;
  late final Rect peekArtRect;
  late final double halfControlsBandHeight;
  late final double halfSheetTop;
  late final double halfArtHeight;
  late final Rect halfArtRect;
  late final Rect fullArtRect;
  late final double playSize;
  late final double transportGap;
  late final double peekDockTop;
  late final double halfDockTop;

  double sheetTopFor(double v) {
    final clamped = v.clamp(0.0, 1.0);
    if (clamped <= 0.5) {
      return lerpDouble(peekSheetTop, halfSheetTop, clamped / 0.5)!;
    }
    return lerpDouble(halfSheetTop, fullTop, (clamped - 0.5) / 0.5)!;
  }

  double applyDeltaDy(double currentV, double deltaDy) {
    final currentY = sheetTopFor(currentV);
    final nextY = (currentY + deltaDy).clamp(fullTop, peekSheetTop);
    if (nextY >= halfSheetTop) {
      final span = math.max(1.0, peekSheetTop - halfSheetTop);
      return (((peekSheetTop - nextY) / span) * 0.5).clamp(0.0, 0.5);
    }
    final span = math.max(1.0, halfSheetTop - fullTop);
    return (0.5 + ((halfSheetTop - nextY) / span) * 0.5).clamp(0.5, 1.0);
  }

  double travelForSnap(double fromV, double toV) {
    final diff = (sheetTopFor(fromV) - sheetTopFor(toV)).abs();
    if (diff >= 1.0) return diff;
    return math.max(1.0, peekSheetTop - fullTop);
  }
}

/// YouTube Music 風の操作系と Better Lyrics 準拠の動的歌詞表示を融合した全画面プレイヤー。
/// Display lifecycle state of the floating player error overlay.
enum _ErrorOverlayPhase { pending, showing, paused, dismissed }

typedef _PlayerErrorKey = ({String? videoId, AppMessage message});

/// Computes the vertical top offset of the floating player error overlay so it
/// sits directly below the top bar (`52pt + 8pt`) at peek/half drawer states
/// and smoothly clears the full-expanded [QueueMiniBar] (`72pt + 8pt`).
@visibleForTesting
double playerErrorOverlayTopOffset(double safeTop, double drawerValue) {
  final shiftT = ((drawerValue.clamp(0.0, 1.0) - 0.5) / 0.3).clamp(0.0, 1.0);
  return safeTop +
      8.0 +
      lerpDouble(
        PlayerArtworkLayout.artworkHeaderHeight,
        QueueMiniBar.height,
        shiftT,
      )!;
}

class FullScreenPlayerScreen extends ConsumerStatefulWidget {
  const FullScreenPlayerScreen({
    super.key,
    this.hideActiveArtwork = false,
    this.overlayProgress = 1.0,
  });

  /// テスト時に Web 専用音量バーの表示を明示切替するためのオーバーライド。
  @visibleForTesting
  static bool? debugOverrideWebVolumeBar;

  static bool get showWebVolumeBar => debugOverrideWebVolumeBar ?? kIsWeb;

  final bool hideActiveArtwork;
  final double overlayProgress;

  @override
  ConsumerState<FullScreenPlayerScreen> createState() =>
      _FullScreenPlayerScreenState();
}

class _FullScreenPlayerScreenState extends ConsumerState<FullScreenPlayerScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const List<Color> _fallbackPalette = [
    Color(0xFF421526),
    Color(0xFF1F223D),
    Color(0xFF0C0E16),
  ];
  static const double _drawerPeek = 0.0;
  static const double _drawerHalf = 0.5;
  static const double _drawerFull = 1.0;
  static const double _queuePeekBarHeight = 48.0;

  /// Fixed total height of the main-player like slot (`44pt` heart tap target
  /// plus permanently reserved count space directly underneath).
  static const double _mainPlayerLikeHeight = 54.0;
  static const double _mainPlayerLikeCountHeight = 15.0;

  /// キューシートのページ番号（左から歌詞・キュー・おすすめ）。
  static const int _pageLyrics = PlayerArtworkLayout.drawerLyricsPage;
  static const int _pageQueue = PlayerArtworkLayout.drawerQueuePage;
  static const int _pageRelated = PlayerArtworkLayout.drawerRelatedPage;

  final Object _frameClockOwner = Object();
  final ValueNotifier<int> _ambientTickMs = ValueNotifier<int>(0);
  Timer? _frameClockTimer;
  Timer? _immediatePositionSyncTimer;
  Duration? _frameClockInterval;
  bool _clockLyricsVisible = false;
  bool _clockAmbientActive = false;
  Duration _clockPosInterval = PositionSyncPolicy.miniInterval;
  int _clockElapsedMs = 0;
  int _lastPositionSyncClockMs = -1000;
  PlayerPositionNotifier? _positionNotifier;

  /// アプリが前面にあるか。位置同期 Timer はバックグラウンドでも
  /// 発火し続けるため、前面でない間は止める（発熱対策。画面が
  /// 見えていない間は位置ストリームの間引き書き込みで足りる）。
  bool _appResumed = true;
  bool _effectiveLowPower = false;
  late final AnimationController _drawerController;
  late final AnimationController _layoutFadeController;
  late PageController _drawerPageController;
  PageController? _artworkPageController;
  final ScrollController _queueScrollController = ScrollController();
  final GlobalKey _queueReorderSliverKey = GlobalKey();
  final GlobalKey _currentQueueRowKey = GlobalKey();
  bool _pendingQueueScrollAlign = false;
  bool _queueScrollAlignScheduled = false;
  int _queueScrollAlignAttempts = 0;

  double? _draggingSliderMs;
  bool _isDraggingScrub = false;
  double? _draggingVolume;
  bool _isDraggingVolume = false;
  String? _lastTrackVideoId;
  int _lastSyncedQueueIndex = -1;
  int _drawerTabIndex = _pageQueue;
  int _drawerAnimGen = 0;
  double _drawerDragStartStage = _drawerPeek;
  bool _isWideViewport = false;

  /// クレジット取得・表示中か（連打でシートを重ねない）。
  bool _creditsSheetOpen = false;

  /// フェードスルー中も描画し続ける現在のレイアウト区分と、切替先。
  AppLayoutClass? _displayedLayout;
  AppLayoutClass? _pendingLayout;

  /// フェードアウト中、旧レイアウトを旧サイズのまま描くための寸法。
  Size? _displayedViewportSize;
  bool? _artworkPageIsWide;
  bool _isSyncingArtworkPage = false;
  int _artworkSyncSerial = 0;
  int _artworkCommitSerial = 0;
  int? _pendingArtworkOriginIndex;
  int? _pendingArtworkTargetIndex;
  String? _pendingArtworkTargetVideoId;
  bool _isSyncingDrawerPage = false;
  bool _isArtworkPointerDown = false;
  _VerticalDragTarget _verticalDragTarget = _VerticalDragTarget.none;

  /// Duration before the two-step local hide armed state auto-cancels.
  static const Duration _localHideArmDuration = Duration(seconds: 8);

  static const int _errorOverlayDurationMs = 5000;
  static const int _errorOverlayTickMs = 100;
  static const double _errorOverlayDismissOffset = 24.0;
  static const double _errorOverlayDismissVelocity = 240.0;

  String? _armedLocalHideDocKey;
  Timer? _armedLocalHideTimer;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
  _armedGuideSnackBarController;
  bool _isHidingLyrics = false;

  late final AnimationController _errorOverlayController;
  late final CurvedAnimation _errorOverlayInCurve;
  late final CurvedAnimation _errorOverlayOutCurve;
  _PlayerErrorKey? _errorOverlayKey;
  _ErrorOverlayPhase _errorOverlayPhase = _ErrorOverlayPhase.dismissed;
  String? _errorOverlayText;
  int _errorOverlayRemainingMs = _errorOverlayDurationMs;
  Timer? _errorOverlayTimer;
  bool _errorOverlayMounted = false;
  double _errorOverlayDragOffset = 0.0;
  bool _errorOverlaySyncScheduled = false;
  _PlayerErrorKey? _pendingErrorSyncKey;
  bool _pendingErrorSyncVisible = false;
  String? _pendingErrorSyncText;

  /// 上部ミニバー／キュー表示中サムネイルの横スワイプ量（曲送り演出用）。
  final ValueNotifier<double> _mobileQueueSwipe = ValueNotifier(0.0);
  final ValueNotifier<double> _wideQueueSwipe = ValueNotifier(0.0);

  late final VideoSurfaceLeaseNotifier _leaseNotifier;
  late final VideoFullscreenActiveNotifier _fullscreenNotifier;
  late final TvBackCoordinator _tvBackCoordinator;
  bool _openingFullscreenVideo = false;
  bool _videoLeaseSyncScheduled = false;
  bool? _lastMainLeaseAcquired;
  final FocusNode _tvPlayPauseFocusNode = FocusNode(
    debugLabel: 'tv_player_play_pause',
  );
  final FocusNode _tvDrawerFocusGroupNode = FocusNode(
    debugLabel: 'tv_player_drawer_group',
    skipTraversal: true,
  );
  FocusNode? _tvFocusBeforeDrawer;
  bool _tvInitialFocusRequested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _leaseNotifier = ref.read(videoSurfaceLeaseProvider.notifier);
    _fullscreenNotifier = ref.read(videoFullscreenActiveProvider.notifier);
    _tvBackCoordinator = ref.read(tvBackCoordinatorProvider);
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _drawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _drawerController.addListener(_onDrawerControllerChanged);
    _layoutFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 1.0,
    );
    _errorOverlayController = AnimationController(
      vsync: this,
      duration: AppMotion.medium,
      reverseDuration: AppMotion.medium,
    )..addStatusListener(_handleErrorOverlayStatus);
    _errorOverlayInCurve = CurvedAnimation(
      parent: _errorOverlayController,
      curve: AppMotion.standard,
    );
    _errorOverlayOutCurve = CurvedAnimation(
      parent: _errorOverlayController,
      curve: AppMotion.exit,
    );
    _drawerPageController = PageController(initialPage: _pageQueue);
    _scheduleVideoSurfaceSync();
    if (ref.read(isTvModeProvider)) {
      _tvBackCoordinator.registerPlayerDrawer(
        isOpen: () => _drawerController.value > 0.05,
        close: _closeDrawer,
      );
      if (widget.overlayProgress >= 0.95) {
        _scheduleTvInitialPlayFocus();
      }
    }
    // 位置同期は用途別間隔のタイマーで行う（Ticker で毎フレーム起こさない）。
    // 書き込み自体は PlayerPositionNotifier.update へ一本化され、
    // バックエンドの位置ストリーム経由の書き込みと二重にならない。
  }

  void _scheduleTvInitialPlayFocus() {
    if (_tvInitialFocusRequested) return;
    _tvInitialFocusRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_drawerController.value <= 0.05 &&
          _tvPlayPauseFocusNode.canRequestFocus) {
        _tvPlayPauseFocusNode.requestFocus();
      }
    });
  }

  void _focusTvDrawerFirst() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _drawerController.value <= 0.05) return;
      for (final node in _tvDrawerFocusGroupNode.traversalDescendants) {
        if (node.canRequestFocus && !node.skipTraversal) {
          node.requestFocus();
          return;
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant FullScreenPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.overlayProgress != widget.overlayProgress) {
      _scheduleVideoSurfaceSync();
      if (ref.read(isTvModeProvider)) {
        if (widget.overlayProgress <= 0.05) {
          _tvInitialFocusRequested = false;
        } else if (widget.overlayProgress >= 0.95 &&
            !_tvInitialFocusRequested) {
          _scheduleTvInitialPlayFocus();
        }
      }
    }
    if (oldWidget.overlayProgress != widget.overlayProgress ||
        oldWidget.hideActiveArtwork != widget.hideActiveArtwork) {
      _syncFrameClock();
    }
  }

  @override
  void dispose() {
    _tvBackCoordinator.unregisterPlayerDrawer(_closeDrawer);
    _tvPlayPauseFocusNode.dispose();
    _tvDrawerFocusGroupNode.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _drawerController.removeListener(_onDrawerControllerChanged);
    final leaseNotifier = _leaseNotifier;
    unawaited(
      Future<void>.microtask(
        () => leaseNotifier.release(kMainPlayerVideoLease),
      ),
    );
    _stopFrameClock();
    _ambientTickMs.dispose();
    _armedLocalHideTimer?.cancel();
    _armedLocalHideTimer = null;
    _armedGuideSnackBarController = null;
    _errorOverlayTimer?.cancel();
    _errorOverlayTimer = null;
    _errorOverlayController.removeStatusListener(_handleErrorOverlayStatus);
    _errorOverlayInCurve.dispose();
    _errorOverlayOutCurve.dispose();
    _errorOverlayController.dispose();
    _drawerController.dispose();
    _layoutFadeController.dispose();
    _drawerPageController.dispose();
    _queueScrollController.dispose();
    _invalidatePendingArtworkCommit();
    _artworkSyncSerial++;
    _isSyncingArtworkPage = false;
    _artworkPageController?.dispose();
    _mobileQueueSwipe.dispose();
    _wideQueueSwipe.dispose();
    super.dispose();
  }

  void _scheduleVideoSurfaceSync() {
    if (_videoLeaseSyncScheduled || !mounted) return;
    _videoLeaseSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _videoLeaseSyncScheduled = false;
      _syncMainPlayerVideoLease();
    });
  }

  void _syncMainPlayerVideoLease() {
    if (!mounted) return;
    _leaseNotifier.setAppResumed(_appResumed);
    final isFullscreen = ref.read(videoFullscreenActiveProvider);
    final hasTrack = ref.read(playerControllerProvider).currentTrack != null;
    // Leases only tell whether the full-size video is on screen (not under the
    // full sheet, in the mini-player or in the wide layout). The stream keeps
    // playing either way; only its picture quality follows this.
    final desired =
        hasTrack &&
        !_isWideViewport &&
        widget.overlayProgress > 0.05 &&
        _drawerController.value < 0.95 &&
        !isFullscreen;
    if (_lastMainLeaseAcquired == desired) return;
    _lastMainLeaseAcquired = desired;
    if (desired) {
      _leaseNotifier.acquire(kMainPlayerVideoLease);
    } else {
      _leaseNotifier.release(kMainPlayerVideoLease);
    }
  }

  Future<void> _openFullscreenVideo() async {
    if (_openingFullscreenVideo || ref.read(videoFullscreenActiveProvider)) {
      return;
    }
    _openingFullscreenVideo = true;
    // Acquire the fullscreen lease and flip the single fullscreen active flag
    // BEFORE pushing the route so the main player's VideoSurfaceView deactivates
    // without causing a brief empty-lease stream reload or dual surface mount.
    _leaseNotifier.acquire(kFullscreenVideoLease);
    _fullscreenNotifier.setActive(true);
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: 'fullscreen_video'),
          pageBuilder: (_, _, _) => const FullscreenVideoScreen(),
          transitionDuration: const Duration(milliseconds: 180),
          reverseTransitionDuration: const Duration(milliseconds: 180),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );
    } finally {
      _openingFullscreenVideo = false;
      _fullscreenNotifier.setActive(false);
      if (mounted) {
        _scheduleVideoSurfaceSync();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _leaseNotifier.release(kFullscreenVideoLease);
        });
      } else {
        final leaseNotifier = _leaseNotifier;
        unawaited(
          Future<void>.microtask(
            () => leaseNotifier.release(kFullscreenVideoLease),
          ),
        );
      }
    }
  }

  /// portrait ⇔ wide の切替をフェードスルーで行う。
  ///
  /// 今のレイアウトを 120ms でフェードアウトし、差し替えて 180ms で
  /// フェードインする。新旧を同時に描かないため、アートワークの
  /// PageController が 2 つの一覧に同時につながることはない。
  /// キューシートはフェードアウトの間に閉じ、保持ページと再生状態は
  /// そのまま引き継ぐ。
  Future<void> _runLayoutTransition(AppLayoutClass target) async {
    if (!mounted || _pendingLayout != target || _displayedLayout == target) {
      return;
    }
    unawaited(_snapDrawerTo(_drawerPeek));
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _layoutFadeController.value = 1.0;
      setState(() {
        _displayedLayout = target;
        _pendingLayout = null;
        _isWideViewport = target.isWide;
      });
      _scheduleVideoSurfaceSync();
      return;
    }
    await _layoutFadeController.animateTo(
      0.0,
      duration: const Duration(milliseconds: 120),
      curve: AppMotion.exit,
    );
    if (!mounted) return;
    if (_pendingLayout != target) {
      // 切替先が戻った場合は今のレイアウトのままフェードインし直す
      await _layoutFadeController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 180),
        curve: AppMotion.standard,
      );
      return;
    }
    setState(() {
      _displayedLayout = target;
      _pendingLayout = null;
      _isWideViewport = target.isWide;
    });
    _scheduleVideoSurfaceSync();
    await _layoutFadeController.animateTo(
      1.0,
      duration: const Duration(milliseconds: 180),
      curve: AppMotion.standard,
    );
  }

  void _handleTrackSwipe(TrackSwipeDirection direction) {
    final controller = ref.read(playerControllerProvider.notifier);
    if (direction == TrackSwipeDirection.next) {
      unawaited(controller.skipToNext());
    } else {
      unawaited(controller.skipToPrevious());
    }
  }

  bool _willTrackSwipeChangeTrack(TrackSwipeDirection direction) {
    final controller = ref.read(playerControllerProvider.notifier);
    return direction == TrackSwipeDirection.next
        ? controller.canSkipToNextTrack
        : controller.willSkipToPreviousTrack;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _leaseNotifier.setAppResumed(_appResumed);
    if (!mounted) return;
    _scheduleVideoSurfaceSync();
    _syncFrameClock();
  }

  double get _overlayFade {
    final dismiss = (1.0 - widget.overlayProgress).clamp(0.0, 1.0);
    return (1.0 - (dismiss / 0.45)).clamp(0.0, 1.0);
  }

  bool get _isLyricsClockVisible =>
      _drawerTabIndex == _pageLyrics && _drawerController.value >= 0.48;

  bool get _isAmbientClockActive =>
      AmbientBackgroundWidget.hasSteadyMotion &&
      !_effectiveLowPower &&
      !widget.hideActiveArtwork &&
      _drawerController.value < 0.95 &&
      _overlayFade > 0.01;

  void _onDrawerControllerChanged() {
    _scheduleVideoSurfaceSync();
    if (_isLyricsClockVisible != _clockLyricsVisible ||
        _isAmbientClockActive != _clockAmbientActive) {
      _syncFrameClock();
    }
  }

  void _stopFrameClock() {
    _frameClockTimer?.cancel();
    _frameClockTimer = null;
    _immediatePositionSyncTimer?.cancel();
    _immediatePositionSyncTimer = null;
    _frameClockInterval = null;
    _clockLyricsVisible = false;
    _clockAmbientActive = false;
    _clockPosInterval = PositionSyncPolicy.miniInterval;
    _positionNotifier?.releaseExternalClock(_frameClockOwner);
  }

  /// 背景アニメーションと再生位置同期を単一タイマーへ統合して開始・停止する。
  /// 再生中・アプリ前面・全画面可視・曲所有のときのみ稼働し、
  /// それ以外ではタイマーを止めて外部クロック所有権を解放する。
  void _syncFrameClock({
    bool? isPlayingOverride,
    PlaybackOwner? ownerOverride,
  }) {
    if (!mounted) return;
    final isPlaying =
        isPlayingOverride ?? ref.read(playerControllerProvider).isPlaying;
    final owner = ownerOverride ?? ref.read(playbackOwnerProvider);
    final isVisible = widget.overlayProgress > 0.05;
    if (!isPlaying ||
        !_appResumed ||
        !isVisible ||
        owner != PlaybackOwner.song) {
      _stopFrameClock();
      return;
    }

    final lyricsVisible = _isLyricsClockVisible;
    final ambientActive = _isAmbientClockActive;
    final posInterval = PositionSyncPolicy.intervalFor(
      lyricsVisible: lyricsVisible,
      fullPlayerVisible: isVisible,
      lowPowerMode: _effectiveLowPower,
    );
    final tickInterval =
        ambientActive && posInterval > AmbientBackgroundWidget.frameInterval
        ? AmbientBackgroundWidget.frameInterval
        : posInterval;

    final notifier = ref.read(playerPositionNotifierProvider);
    _positionNotifier = notifier;
    final claimed = notifier.claimExternalClock(
      _frameClockOwner,
      minInterval: posInterval,
    );
    if (!claimed && !ambientActive) {
      _frameClockTimer?.cancel();
      _frameClockTimer = null;
      _immediatePositionSyncTimer?.cancel();
      _immediatePositionSyncTimer = null;
      _frameClockInterval = null;
      _clockLyricsVisible = false;
      _clockAmbientActive = false;
      return;
    }

    final wasStopped = _frameClockTimer == null;
    final enteredLyrics = lyricsVisible && !_clockLyricsVisible;
    final intervalChanged = _frameClockInterval != tickInterval;

    _clockLyricsVisible = lyricsVisible;
    _clockAmbientActive = ambientActive;
    _clockPosInterval = posInterval;

    if (wasStopped || intervalChanged) {
      _frameClockTimer?.cancel();
      _frameClockInterval = tickInterval;
      _frameClockTimer = Timer.periodic(tickInterval, _onFrameClockTick);
    }

    if ((wasStopped || enteredLyrics) && claimed) {
      _immediatePositionSyncTimer ??= Timer(
        Duration.zero,
        _onImmediatePositionSync,
      );
    }
  }

  void _onImmediatePositionSync() {
    _immediatePositionSyncTimer = null;
    if (!mounted) return;
    final notifier = ref.read(playerPositionNotifierProvider);
    _positionNotifier = notifier;
    if (!notifier.isExternalClockOwnedBy(_frameClockOwner)) return;
    final playerState = ref.read(playerControllerProvider);
    if (!playerState.isPlaying ||
        !_appResumed ||
        widget.overlayProgress <= 0.05 ||
        ref.read(playbackOwnerProvider) != PlaybackOwner.song) {
      return;
    }
    _lastPositionSyncClockMs = _clockElapsedMs;
    _pushPositionToNotifier(notifier, playerState);
  }

  void _pushPositionToNotifier(
    PlayerPositionNotifier notifier,
    PlayerQueueState playerState,
  ) {
    if (_draggingSliderMs != null || playerState.isLoadingStream) return;
    notifier.updateFromExternalClock(
      _frameClockOwner,
      ref.read(playerControllerProvider.notifier).currentPlaybackPositionMs,
    );
  }

  void _onFrameClockTick(Timer timer) {
    if (!mounted) {
      _stopFrameClock();
      return;
    }
    final playerState = ref.read(playerControllerProvider);
    if (!playerState.isPlaying ||
        !_appResumed ||
        widget.overlayProgress <= 0.05 ||
        ref.read(playbackOwnerProvider) != PlaybackOwner.song) {
      _stopFrameClock();
      return;
    }

    final stepMs =
        (_frameClockInterval ?? AmbientBackgroundWidget.frameInterval)
            .inMilliseconds;
    _clockElapsedMs += stepMs;

    if (_clockAmbientActive) {
      _ambientTickMs.value = _clockElapsedMs;
    }

    final notifier = ref.read(playerPositionNotifierProvider);
    _positionNotifier = notifier;
    if (notifier.isExternalClockOwnedBy(_frameClockOwner)) {
      if (_clockLyricsVisible ||
          _clockElapsedMs - _lastPositionSyncClockMs >=
              _clockPosInterval.inMilliseconds) {
        _lastPositionSyncClockMs = _clockElapsedMs;
        _pushPositionToNotifier(notifier, playerState);
      }
    }
  }

  void _invalidatePendingArtworkCommit() {
    _artworkCommitSerial++;
    _pendingArtworkOriginIndex = null;
    _pendingArtworkTargetIndex = null;
    _pendingArtworkTargetVideoId = null;
  }

  PageController _recreateArtworkPageController(
    int safeIndex, {
    bool deferDispose = false,
  }) {
    final existing = _artworkPageController;
    _invalidatePendingArtworkCommit();
    _artworkSyncSerial++;
    _isSyncingArtworkPage = false;
    _lastSyncedQueueIndex = safeIndex;
    final created = PageController(initialPage: safeIndex, keepPage: false);
    _artworkPageController = created;
    if (existing != null) {
      if (deferDispose) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          existing.dispose();
        });
      } else {
        existing.dispose();
      }
    }
    return created;
  }

  void _syncArtworkPageTo(
    PageController controller,
    int targetIndex, {
    bool jump = false,
  }) {
    if (!mounted ||
        !identical(controller, _artworkPageController) ||
        !controller.hasClients ||
        _isArtworkPointerDown ||
        targetIndex < 0) {
      return;
    }
    final currentPage = controller.page?.round();
    if (currentPage == targetIndex) return;
    final syncSerial = ++_artworkSyncSerial;
    _isSyncingArtworkPage = true;
    if (jump ||
        (currentPage != null && (currentPage - targetIndex).abs() > 1)) {
      controller.jumpToPage(targetIndex);
      if (_artworkSyncSerial == syncSerial &&
          identical(controller, _artworkPageController)) {
        _isSyncingArtworkPage = false;
      }
    } else {
      controller
          .animateToPage(
            targetIndex,
            duration: AppMotion.medium,
            curve: AppMotion.standard,
          )
          .whenComplete(() {
            if (_artworkSyncSerial == syncSerial &&
                identical(controller, _artworkPageController)) {
              _isSyncingArtworkPage = false;
            }
          });
    }
  }

  PageController _obtainArtworkPageController(
    int currentIndex, {
    required bool isWide,
  }) {
    final safeIndex = math.max(0, currentIndex);
    final existing = _artworkPageController;
    if (existing != null && _artworkPageIsWide != isWide) {
      _artworkPageIsWide = isWide;
      return _recreateArtworkPageController(safeIndex, deferDispose: true);
    }
    _artworkPageIsWide ??= isWide;

    if (existing == null ||
        (!existing.hasClients && existing.initialPage != safeIndex)) {
      return _recreateArtworkPageController(safeIndex);
    }

    if (_lastSyncedQueueIndex != safeIndex) {
      // Do not snap back during intermediate rebuilds while an artwork swipe
      // commit is still awaiting record lookup on its origin index.
      if (_pendingArtworkTargetIndex != null &&
          safeIndex == _pendingArtworkOriginIndex) {
        return existing;
      }
      _invalidatePendingArtworkCommit();
      _lastSyncedQueueIndex = safeIndex;
      if (!existing.hasClients) {
        return _recreateArtworkPageController(safeIndex);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncArtworkPageTo(existing, safeIndex);
      });
    }

    return existing;
  }

  String? _localHideDocKey(LyricsDocument? doc) {
    if (doc == null ||
        doc.source == LyricsProviderType.unison ||
        doc.source == LyricsProviderType.sample ||
        doc.syncLevel == LyricsSyncLevel.none ||
        doc.lines.isEmpty) {
      return null;
    }
    final trackKey = hiddenLyricsTrackKey(
      doc.videoId,
      artist: doc.artist,
      title: doc.title,
    );
    return '$trackKey::${doc.source.name}::${computeLyricsContentHash(doc)}';
  }

  void _armLocalHide(BuildContext context, String docKey) {
    _armedLocalHideTimer?.cancel();
    setState(() {
      _armedLocalHideDocKey = docKey;
    });
    final controller = showAppMessage(
      context,
      context.l10n.playerLyricsHideStep1Guide,
      severity: AppMessageSeverity.info,
      duration: _localHideArmDuration,
    );
    _armedGuideSnackBarController = controller;
    _armedLocalHideTimer = Timer(_localHideArmDuration, () {
      if (!mounted || _armedLocalHideDocKey != docKey) return;
      _disarmLocalHide();
    });
  }

  void _disarmLocalHide({bool closeGuideSnackBar = true}) {
    _armedLocalHideTimer?.cancel();
    _armedLocalHideTimer = null;
    final guide = _armedGuideSnackBarController;
    _armedGuideSnackBarController = null;
    if (closeGuideSnackBar) {
      closeAppMessageController(guide);
    }
    if (_armedLocalHideDocKey != null) {
      if (mounted) {
        setState(() {
          _armedLocalHideDocKey = null;
        });
      } else {
        _armedLocalHideDocKey = null;
      }
    }
  }

  /// ドロワーを [target] へスナップする。返り値はスナップ完了で完了する
  /// （別のアニメ・ドラッグで中断された場合は完了しない）。
  Future<void> _snapDrawerTo(
    double target, {
    double velocityPxPerSec = 0.0,
    double travel = 600.0,
  }) {
    final resolved = target.clamp(_drawerPeek, _drawerFull);
    if (resolved < 0.99) {
      _disarmLocalHide();
    }
    final gen = ++_drawerAnimGen;
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _drawerController.value = resolved;
      return Future<void>.value();
    }
    final done = Completer<void>();

    final normVel = (-velocityPxPerSec / math.max(travel, 1.0)).clamp(
      -6.0,
      6.0,
    );
    final simulation = SpringSimulation(
      AppMotion.queueSpring,
      _drawerController.value,
      resolved,
      normVel,
      tolerance: const Tolerance(distance: 0.002, velocity: 0.01),
    );
    final future = _drawerController.animateWith(simulation);
    future.whenComplete(() {
      if (!mounted || gen != _drawerAnimGen) return;
      if ((_drawerController.value - resolved).abs() > 0.0001) {
        _drawerController.value = resolved;
      }
      done.complete();
    });
    return done.future;
  }

  bool _isVideoMediaMode(PlayerQueueState playerState) =>
      playerState.activeMediaMode == PlayerMediaMode.video;

  /// Opens the drawer sheet to [tabIndex].
  ///
  /// On mobile portrait: song-mode lyrics open full, video-mode lyrics and
  /// queue/related open half. Wide viewports always open full.
  void _openDrawer(int tabIndex, {double? targetStage}) {
    final isTvMode = ref.read(isTvModeProvider);
    if (isTvMode && _drawerController.value <= 0.05) {
      _tvFocusBeforeDrawer = FocusManager.instance.primaryFocus;
    }
    final clampedTab = tabIndex.clamp(_pageLyrics, _pageRelated);
    setState(() {
      _drawerTabIndex = clampedTab;
      if (!_drawerPageController.hasClients) {
        _drawerPageController.dispose();
        _drawerPageController = PageController(initialPage: clampedTab);
      }
    });
    if (_drawerPageController.hasClients) {
      _isSyncingDrawerPage = true;
      _drawerPageController.jumpToPage(clampedTab);
      _isSyncingDrawerPage = false;
    }
    if (clampedTab == _pageQueue) {
      _requestQueueScrollAlign();
    }
    final isVideoMode = _isVideoMediaMode(ref.read(playerControllerProvider));
    final resolvedStage =
        targetStage ??
        (_isWideViewport
            ? _drawerFull
            : (clampedTab == _pageLyrics
                  ? (isVideoMode ? _drawerHalf : _drawerFull)
                  : _drawerHalf));
    unawaited(
      _snapDrawerTo(resolvedStage).whenComplete(() {
        if (isTvMode && mounted) {
          _focusTvDrawerFirst();
        }
      }),
    );
  }

  void _closeDrawer() {
    final isTvMode = ref.read(isTvModeProvider);
    final restoreTarget = _tvFocusBeforeDrawer;
    _tvFocusBeforeDrawer = null;
    unawaited(
      _snapDrawerTo(_drawerPeek).whenComplete(() {
        if (!isTvMode || !mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (restoreTarget != null &&
              restoreTarget.context != null &&
              restoreTarget.canRequestFocus) {
            restoreTarget.requestFocus();
          } else if (_tvPlayPauseFocusNode.canRequestFocus) {
            _tvPlayPauseFocusNode.requestFocus();
          }
        });
      }),
    );
  }

  /// peek から開く経路専用に、タブとページをキューへ同期する。
  /// 前回歌詞／おすすめを表示して閉じていても、スワイプ／peekタップで
  /// 開くときは常にキューリストを表示する（透明化の再発防止も兼ねる）。
  void _resetDrawerToQueue() {
    if (_drawerTabIndex == _pageQueue &&
        (!_drawerPageController.hasClients ||
            (_drawerPageController.page?.round() ?? _pageQueue) ==
                _pageQueue)) {
      return;
    }
    setState(() {
      _drawerTabIndex = _pageQueue;
      if (!_drawerPageController.hasClients) {
        _drawerPageController.dispose();
        _drawerPageController = PageController(initialPage: _pageQueue);
      }
    });
    if (_drawerPageController.hasClients) {
      _isSyncingDrawerPage = true;
      _drawerPageController.jumpToPage(_pageQueue);
      _isSyncingDrawerPage = false;
    }
  }

  /// Selects a drawer tab from either the bottom action bar or sheet header.
  ///
  /// When the sheet is already open (half or full), switching tabs preserves
  /// the current expansion stage; tapping the active tab in the sheet header
  /// closes the sheet.
  void _selectDrawerTab(int tabIndex, {bool fromSheetTab = false}) {
    final clamped = tabIndex.clamp(_pageLyrics, _pageRelated);
    // Re-tapping the active tab inside the open sheet closes it.
    if (fromSheetTab &&
        clamped == _drawerTabIndex &&
        _drawerController.value >= 0.25) {
      _closeDrawer();
      return;
    }
    if (_drawerController.value < 0.25) {
      _openDrawer(clamped);
      return;
    }
    if (clamped != _pageLyrics) {
      _disarmLocalHide();
    }
    final wasQueueTab = _drawerTabIndex == _pageQueue;
    if (_drawerTabIndex != clamped) {
      setState(() => _drawerTabIndex = clamped);
    }
    if (clamped == _pageQueue && !wasQueueTab) {
      _requestQueueScrollAlign();
    }
    if (_drawerPageController.hasClients) {
      _isSyncingDrawerPage = true;
      _drawerPageController
          .animateToPage(
            clamped,
            duration: AppMotion.fast,
            curve: AppMotion.standard,
          )
          .whenComplete(() {
            _isSyncingDrawerPage = false;
          });
    }
  }

  /// シート背景のガラス度合い。歌詞ページは透明（0）、キュー／おすすめは
  /// ガラス背景（1）で、ページ送り中は位置に応じて補間する。
  double _drawerPagePosition() {
    final controller = _drawerPageController;
    return controller.hasClients && controller.position.haveDimensions
        ? (controller.page ?? _drawerTabIndex.toDouble())
        : _drawerTabIndex.toDouble();
  }

  double _drawerGlassFactor() => _drawerPagePosition().clamp(0.0, 1.0);

  /// シートの外形（上部の角丸）。背景ガラスだけを [glassFactor] で薄くし、
  /// つまみ・ヘッダー・中身はそのまま残す。
  Widget _buildDrawerSheetSurface({
    required Key surfaceKey,
    required LyricsSettingsState settings,
    required double glassFactor,
    required double tintAlpha,
    required double borderAlpha,
    required bool enableBlur,
    required bool showShadow,
    required Widget child,
    EdgeInsets contentPadding = EdgeInsets.zero,
    bool showGlass = true,
  }) {
    const radius = BorderRadius.vertical(top: Radius.circular(26));
    return Stack(
      key: surfaceKey,
      fit: StackFit.expand,
      children: [
        // peek ではガラス層自体を作らない（背景のぼかしを残さない）
        if (showGlass)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: glassFactor.clamp(0.0, 1.0),
                child: FrostedGlassSurface(
                  key: const Key('queue_glass_sheet'),
                  borderRadius: radius,
                  blurSigma: 26,
                  tintColor: const Color(0xFF101018)
                      .withValues(alpha: tintAlpha),
                  borderColor: Colors.white.withValues(alpha: borderAlpha),
                  boxShadow: showShadow ? null : const [],
                  lowPowerMode: _effectiveLowPower,
                  enableBlur: enableBlur && glassFactor > 0.01,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ClipRRect(
          borderRadius: radius,
          child: Padding(padding: contentPadding, child: child),
        ),
      ],
    );
  }

  /// シート内タブ（左から歌詞・キュー・おすすめ）。
  Widget _buildDrawerTabs() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _BottomActionIcon(
          buttonKey: const Key('drawer_tab_lyrics_btn'),
          icon: _drawerTabIndex == _pageLyrics
              ? Icons.lyrics_rounded
              : Icons.lyrics_outlined,
          tooltip: context.l10n.playerTabLyrics,
          active: _drawerTabIndex == _pageLyrics,
          onPressed: () => _selectDrawerTab(_pageLyrics, fromSheetTab: true),
        ),
        const SizedBox(width: 8),
        _BottomActionIcon(
          buttonKey: const Key('drawer_tab_queue_btn'),
          icon: Icons.queue_music_rounded,
          tooltip: context.l10n.playerTabUpNext,
          active: _drawerTabIndex == _pageQueue,
          onPressed: () => _selectDrawerTab(_pageQueue, fromSheetTab: true),
        ),
        const SizedBox(width: 8),
        _BottomActionIcon(
          buttonKey: const Key('drawer_tab_related_btn'),
          icon: Icons.auto_awesome_rounded,
          tooltip: context.l10n.playerTabRelated,
          active: _drawerTabIndex == _pageRelated,
          onPressed: () => _selectDrawerTab(_pageRelated, fromSheetTab: true),
        ),
      ],
    );
  }

  /// ヘッダー右側のボタン。ページごとに切り替える。
  ///
  /// キュー／おすすめは…ボタン（統一メニュー）。歌詞は左から
  /// サーバーアイコン（歌詞提供元の選択）→ 投票の高評価 → 低評価 → …で、
  /// 歌詞が無い／取得中／Unison以外でも同じ並びを出す（投票は無効表示にし、
  /// …の位置を固定する）。ローマ字切り替えは…シートの項目へ移した。
  /// …はどの入口でも同じ統一メニューを開く。縦・ワイド共通。
  List<Widget> _buildDrawerHeaderActions(
    BuildContext context,
    PlayerQueueState playerState,
    LyricsSettingsState settings,
  ) {
    final track = playerState.currentTrack;
    if (track == null) return const [];
    if (_drawerTabIndex == _pageLyrics) {
      final unisonState = ref.watch(unisonCommunityProvider);
      final outcome = playerState.lyricsOutcome;
      final doc =
          (playerState.isLoadingLyrics ||
              outcome == null ||
              outcome.document.syncLevel == LyricsSyncLevel.none ||
              outcome.document.lines.isEmpty)
          ? null
          : outcome.document;
      final unisonLyricsId = doc?.source == LyricsProviderType.unison
          ? doc?.attribution?.unisonLyricsId
          : null;
      final voteMode = doc == null || doc.source == LyricsProviderType.sample
          ? _HeaderVoteMode.disabled
          : doc.source == LyricsProviderType.unison
          ? (unisonLyricsId != null
                ? _HeaderVoteMode.unison
                : _HeaderVoteMode.disabled)
          : _HeaderVoteMode.localHide;
      final localDocKey = voteMode == _HeaderVoteMode.localHide
          ? _localHideDocKey(doc)
          : null;
      if (_armedLocalHideDocKey != null &&
          _armedLocalHideDocKey != localDocKey) {
        _armedLocalHideTimer?.cancel();
        _armedLocalHideTimer = null;
        final staleGuide = _armedGuideSnackBarController;
        _armedGuideSnackBarController = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (staleGuide != null) {
            try {
              staleGuide.close();
            } catch (_) {}
          }
          if (mounted && _armedLocalHideDocKey != localDocKey) {
            setState(() => _armedLocalHideDocKey = null);
          }
        });
      }
      final isLocalHideArmed =
          localDocKey != null && _armedLocalHideDocKey == localDocKey;
      final voteState = unisonLyricsId != null
          ? unisonState.voteStateFor(
              unisonLyricsId,
              attribution: doc?.attribution,
            )
          : null;
      return [
        IconButton(
          key: const Key('lyrics_provider_btn'),
          tooltip: context.l10n.menuProviderSelection,
          constraints: kMinTapTargetConstraints,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(kMinTapTarget, kMinTapTarget),
          ),
          onPressed: () {
            _disarmLocalHide();
            unawaited(_showLyricsProviderSelectionSheet(context));
          },
          icon: Icon(
            Icons.dns_rounded,
            color: Colors.white.withValues(alpha: 0.88),
          ),
        ),
        _buildHeaderVoteButton(
          context,
          buttonKey: const Key('lyrics_vote_up_btn'),
          vote: 1,
          mode: voteMode,
          track: track,
          unisonLyricsId: unisonLyricsId,
          attribution: doc?.attribution,
          voteState: voteState,
          localDocKey: localDocKey,
          isLocalHideArmed: isLocalHideArmed,
        ),
        _buildHeaderVoteButton(
          context,
          buttonKey: const Key('lyrics_vote_down_btn'),
          vote: -1,
          mode: voteMode,
          track: track,
          unisonLyricsId: unisonLyricsId,
          attribution: doc?.attribution,
          voteState: voteState,
          localDocKey: localDocKey,
          isLocalHideArmed: isLocalHideArmed,
        ),
        IconButton(
          key: const Key('lyrics_more_btn'),
          tooltip: context.l10n.playerMoreActions,
          constraints: kMinTapTargetConstraints,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(kMinTapTarget, kMinTapTarget),
          ),
          onPressed: () => unawaited(_showPlayerMoreSheet(context, track)),
          icon: Icon(
            Icons.more_vert_rounded,
            color: Colors.white.withValues(alpha: 0.88),
          ),
        ),
      ];
    }
    return [
      IconButton(
        key: const Key('queue_more_btn'),
        tooltip: context.l10n.playerMoreActions,
        constraints: kMinTapTargetConstraints,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size(kMinTapTarget, kMinTapTarget),
        ),
        onPressed: () => unawaited(_showPlayerMoreSheet(context, track)),
        icon: Icon(
          Icons.more_vert_rounded,
          color: Colors.white.withValues(alpha: 0.88),
        ),
      ),
    ];
  }

  /// Header vote / local-hide button (upvote or downvote slot).
  ///
  /// - Disabled mode (`doc == null`, `sample`, or Unison without ID): both
  ///   buttons stay visible but disabled with `playerLyricsVoteUnavailable`.
  /// - Unison mode: upvote/downvote submit votes; a downvote also hides the
  ///   submission and switches to the next Unison variant or fallback provider.
  /// - Local-hide mode (non-Unison): upvote stays disabled until the downvote
  ///   button arms a static red glow; pressing the transformed former-upvote
  ///   button hides the lyrics immediately, while pressing the original
  ///   downvote button a second time cancels without hiding.
  Widget _buildHeaderVoteButton(
    BuildContext context, {
    required Key buttonKey,
    required int vote,
    required _HeaderVoteMode mode,
    required YtmTrack track,
    required int? unisonLyricsId,
    required LyricsAttribution? attribution,
    required UnisonVoteUiState? voteState,
    required String? localDocKey,
    required bool isLocalHideArmed,
  }) {
    final l10n = context.l10n;
    final isUp = vote == 1;
    const upColor = Color(0xFF4ADE80);
    const downColor = Color(0xFFF87171);

    late final String tooltip;
    late final VoidCallback? onPressed;
    late final IconData iconData;
    late final Color iconColor;
    var showStaticRedGlow = false;

    switch (mode) {
      case _HeaderVoteMode.disabled:
        tooltip = l10n.playerLyricsVoteUnavailable;
        onPressed = null;
        iconData = isUp ? Icons.thumb_up_outlined : Icons.thumb_down_outlined;
        iconColor = Colors.white.withValues(alpha: 0.32);
      case _HeaderVoteMode.unison:
        final active = voteState?.userVote == vote;
        final submitting =
            (voteState?.isSubmitting ?? false) || _isHidingLyrics;
        tooltip = active
            ? (isUp
                  ? l10n.playerLyricsVoteUpCancel
                  : l10n.playerLyricsVoteDownCancel)
            : (isUp ? l10n.playerLyricsVoteUp : l10n.playerLyricsVoteDown);
        onPressed = (!submitting && unisonLyricsId != null)
            ? () => unawaited(
                _handleUnisonVote(
                  track: track,
                  lyricsId: unisonLyricsId,
                  vote: vote,
                  attribution: attribution,
                ),
              )
            : null;
        iconData = isUp
            ? (active ? Icons.thumb_up_rounded : Icons.thumb_up_outlined)
            : (active ? Icons.thumb_down_rounded : Icons.thumb_down_outlined);
        iconColor = active
            ? (isUp ? upColor : downColor)
            : Colors.white.withValues(alpha: 0.88);
      case _HeaderVoteMode.localHide:
        if (isUp) {
          if (isLocalHideArmed) {
            tooltip = l10n.playerLyricsHideConfirm;
            onPressed = _isHidingLyrics
                ? null
                : () => unawaited(_handleConfirmLocalHide());
            iconData = Icons.thumb_down_rounded;
            iconColor = downColor;
            showStaticRedGlow = true;
          } else {
            tooltip = l10n.playerLyricsVoteUpUnisonOnly;
            onPressed = null;
            iconData = Icons.thumb_up_outlined;
            iconColor = Colors.white.withValues(alpha: 0.32);
          }
        } else {
          if (isLocalHideArmed) {
            tooltip = l10n.playerLyricsHideCancel;
            onPressed = _isHidingLyrics ? null : () => _disarmLocalHide();
            iconData = Icons.thumb_down_rounded;
            iconColor = downColor;
            showStaticRedGlow = true;
          } else {
            tooltip = l10n.playerLyricsHideStep1;
            onPressed = (!_isHidingLyrics && localDocKey != null)
                ? () => _armLocalHide(context, localDocKey)
                : null;
            iconData = Icons.thumb_down_outlined;
            iconColor = Colors.white.withValues(alpha: 0.88);
          }
        }
    }

    Widget iconWidget = Icon(iconData, color: iconColor);
    if (showStaticRedGlow) {
      iconWidget = DecoratedBox(
        key: ValueKey<String>(
          isUp ? 'lyrics_hide_confirm_glow' : 'lyrics_hide_armed_glow',
        ),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: downColor.withValues(alpha: 0.22),
          boxShadow: [
            BoxShadow(
              color: downColor.withValues(alpha: 0.55),
              blurRadius: 12,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Padding(padding: const EdgeInsets.all(5), child: iconWidget),
      );
    }

    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      label: tooltip,
      onTap: onPressed,
      excludeSemantics: true,
      child: IconButton(
        key: buttonKey,
        tooltip: tooltip,
        constraints: kMinTapTargetConstraints,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size(kMinTapTarget, kMinTapTarget),
        ),
        onPressed: onPressed,
        icon: iconWidget,
      ),
    );
  }

  /// 歌詞（0）・キュー（1）・おすすめ（2）の 3 ページ。
  ///
  /// 半分の間は横スワイプで歌詞ページへ送れない（歌詞手前で止める）。
  /// 歌詞ページの中身は、歌詞が選択中か全展開に近いときだけ組み立てる
  /// （半分のキュー表示中に隣のページとして歌詞を作らない）。
  Widget _buildDrawerPageView({
    required BuildContext context,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required EdgeInsets safePadding,
    required double extraBottomInset,
    required double v,
    bool compactLyrics = false,
  }) {
    // PageView 再マウント時にタブと実ページがずれていたら同期する
    // （歌詞ページ位置のままキュー選択中になり透明化する経路の堅牢化）。
    if (_drawerPageController.hasClients &&
        _drawerPageController.position.haveDimensions &&
        !_isSyncingDrawerPage) {
      final page = _drawerPageController.page?.round();
      if (page != null && page != _drawerTabIndex) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_drawerPageController.hasClients) return;
          if ((_drawerPageController.page?.round() ?? _drawerTabIndex) ==
              _drawerTabIndex) {
            return;
          }
          _isSyncingDrawerPage = true;
          _drawerPageController.jumpToPage(_drawerTabIndex);
          _isSyncingDrawerPage = false;
        });
      }
    }
    final isViewportSettled =
        !_drawerController.isAnimating &&
        (v < 0.02 || (v - _drawerHalf).abs() < 0.02 || v > 0.98);
    return PageView.builder(
      key: const Key('queue_sheet_pageview'),
      controller: _drawerPageController,
      physics: const PageScrollPhysics(),
      onPageChanged: (idx) {
        if (_isSyncingDrawerPage) return;
        if (idx != _pageLyrics) {
          _disarmLocalHide();
        }
        final enteredQueue = idx == _pageQueue && _drawerTabIndex != _pageQueue;
        setState(() => _drawerTabIndex = idx);
        if (enteredQueue) {
          _requestQueueScrollAlign();
        }
      },
      itemCount: 3,
      itemBuilder: (context, index) {
        return switch (index) {
          _pageLyrics =>
            (_drawerTabIndex == _pageLyrics ||
                    (v > 0.45 && _drawerPagePosition() < 0.95))
                ? _buildLyricsPanel(
                    context,
                    playerState,
                    settings,
                    controlsBottomInset: 24.0 + safePadding.bottom,
                    extraBottomInset: extraBottomInset,
                    isViewportSettled: isViewportSettled,
                    compactText: compactLyrics,
                  )
                : const SizedBox.shrink(key: Key('lyrics_page_hidden')),
          _pageQueue => _buildQueueList(
            context,
            playerState,
            safePadding: safePadding,
            extraBottomInset: extraBottomInset,
          ),
          _ => _buildRelatedList(
            context,
            playerState,
            safePadding: safePadding,
            extraBottomInset: extraBottomInset,
          ),
        };
      },
    );
  }

  void _beginDrawerDrag({required bool isWide}) {
    ++_drawerAnimGen;
    final v = _drawerController.value;
    // peek（閉じた状態）からのドラッグで開くときは常にキュー表示にする。
    // すでに開いている状態からのドラッグではリセットしない。
    if (v <= 0.02) {
      _resetDrawerToQueue();
      _requestQueueScrollAlign();
    }
    if (isWide) {
      _drawerDragStartStage = v >= 0.5 ? _drawerFull : _drawerPeek;
      return;
    }
    if (v < 0.25) {
      _drawerDragStartStage = _drawerPeek;
    } else if (v < 0.75) {
      _drawerDragStartStage = _drawerHalf;
    } else {
      _drawerDragStartStage = _drawerFull;
    }
  }

  void _updateDrawerDrag(
    double deltaDy,
    double travel, {
    required bool isWide,
    _MobileQueueGeometry? mobileGeom,
  }) {
    if (!isWide && mobileGeom != null) {
      _drawerController.value = mobileGeom.applyDeltaDy(
        _drawerController.value,
        deltaDy,
      );
      return;
    }
    final safeTravel = math.max(travel, 1.0);
    final raw = _drawerController.value - deltaDy / safeTravel;
    _drawerController.value = raw.clamp(_drawerPeek, _drawerFull);
  }

  void _endDrawerDrag(
    double velocityPyPerSec,
    double travel, {
    required bool isWide,
    _MobileQueueGeometry? mobileGeom,
  }) {
    final v = _drawerController.value;
    if (isWide) {
      final target =
          (velocityPyPerSec < -280 || (velocityPyPerSec <= 280 && v > 0.35))
          ? _drawerFull
          : _drawerPeek;
      _snapDrawerTo(target, velocityPxPerSec: velocityPyPerSec, travel: travel);
      return;
    }

    late final double target;
    if (_drawerTabIndex == _pageLyrics) {
      if (_drawerDragStartStage <= _drawerPeek + 0.01) {
        target =
            (velocityPyPerSec < -240 || (velocityPyPerSec <= 240 && v > 0.18))
            ? (_isVideoMediaMode(ref.read(playerControllerProvider))
                  ? _drawerHalf
                  : _drawerFull)
            : _drawerPeek;
      } else if (_drawerDragStartStage >= _drawerFull - 0.01) {
        // From full lyrics: quick downward flicks or drags past half close the
        // sheet; deliberate low-velocity release near half settles at half.
        if (velocityPyPerSec > 240 || v < 0.46) {
          target = _drawerPeek;
        } else if (velocityPyPerSec.abs() <= 240 && v <= 0.72) {
          target = _drawerHalf;
        } else {
          target = _drawerFull;
        }
      } else {
        // From half lyrics: swipe up expands to full, swipe down closes.
        if (velocityPyPerSec < -240 || (velocityPyPerSec <= 240 && v > 0.72)) {
          target = _drawerFull;
        } else if (velocityPyPerSec > 240 ||
            (velocityPyPerSec >= -240 && v < 0.28)) {
          target = _drawerPeek;
        } else {
          target = _drawerHalf;
        }
      }
    } else if (_drawerDragStartStage <= _drawerPeek + 0.01) {
      if (v > 0.76) {
        target = _drawerFull;
      } else if (velocityPyPerSec < -240 ||
          (velocityPyPerSec <= 240 && v > 0.18)) {
        target = _drawerHalf;
      } else {
        target = _drawerPeek;
      }
    } else if (_drawerDragStartStage >= _drawerFull - 0.01) {
      if (v < 0.24) {
        target = _drawerPeek;
      } else if (velocityPyPerSec > 240 ||
          (velocityPyPerSec >= -240 && v < 0.78)) {
        target = _drawerHalf;
      } else {
        target = _drawerFull;
      }
    } else {
      if (velocityPyPerSec < -240 || (velocityPyPerSec <= 240 && v > 0.72)) {
        target = _drawerFull;
      } else if (velocityPyPerSec > 240 ||
          (velocityPyPerSec >= -240 && v < 0.28)) {
        target = _drawerPeek;
      } else {
        target = _drawerHalf;
      }
    }
    _snapDrawerTo(
      target,
      velocityPxPerSec: velocityPyPerSec,
      travel: mobileGeom?.travelForSnap(v, target) ?? travel,
    );
  }

  void _handleMainBodyVerticalStart({required bool isWide}) {
    if (_drawerController.value > 0.02) {
      _verticalDragTarget = _VerticalDragTarget.drawer;
      _beginDrawerDrag(isWide: isWide);
    } else {
      _verticalDragTarget = _VerticalDragTarget.none;
    }
  }

  void _handleMainBodyVerticalUpdate(
    DragUpdateDetails details, {
    required double viewportHeight,
    required double drawerTravel,
    required PlayerOverlayController overlay,
    required bool allowOpenDrawer,
    required bool isWide,
    _MobileQueueGeometry? mobileGeom,
  }) {
    final dy = details.delta.dy;
    if (_verticalDragTarget == _VerticalDragTarget.none) {
      if (dy.abs() < 1.0) return;
      if (dy < 0 && allowOpenDrawer) {
        _verticalDragTarget = _VerticalDragTarget.drawer;
        _beginDrawerDrag(isWide: isWide);
      } else if (dy > 0) {
        _verticalDragTarget = _VerticalDragTarget.collapsePlayer;
      } else {
        return;
      }
    }

    if (_verticalDragTarget == _VerticalDragTarget.drawer) {
      _updateDrawerDrag(
        dy,
        drawerTravel,
        isWide: isWide,
        mobileGeom: mobileGeom,
      );
    } else if (_verticalDragTarget == _VerticalDragTarget.collapsePlayer) {
      overlay.dragUpdate(dy, viewportHeight);
    }
  }

  void _handleMainBodyVerticalEnd(
    DragEndDetails details, {
    required PlayerOverlayController overlay,
    required double drawerTravel,
    required bool isWide,
    _MobileQueueGeometry? mobileGeom,
  }) {
    final vy = details.primaryVelocity ?? 0;
    final target = _verticalDragTarget;
    _verticalDragTarget = _VerticalDragTarget.none;

    if (target == _VerticalDragTarget.drawer) {
      _endDrawerDrag(vy, drawerTravel, isWide: isWide, mobileGeom: mobileGeom);
    } else if (target == _VerticalDragTarget.collapsePlayer) {
      overlay.dragEnd(vy);
    }
  }

  void _handleMainBodyVerticalCancel({
    required PlayerOverlayController overlay,
    required double drawerTravel,
    required bool isWide,
    _MobileQueueGeometry? mobileGeom,
  }) {
    final target = _verticalDragTarget;
    _verticalDragTarget = _VerticalDragTarget.none;

    if (target == _VerticalDragTarget.drawer) {
      _endDrawerDrag(0.0, drawerTravel, isWide: isWide, mobileGeom: mobileGeom);
    } else if (target == _VerticalDragTarget.collapsePlayer) {
      overlay.dragEnd(0.0);
    }
  }

  String _formatTimeMs(int ms) {
    final safeMs = ms < 0 ? 0 : ms;
    final totalSec = safeMs ~/ 1000;
    final minutes = totalSec ~/ 60;
    final seconds = totalSec % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  /// 歌詞設定シート（設定画面方式）。
  ///
  /// …シートの項目は closeOnTap で…シートを閉じてから呼ばれるため、
  /// ここでは…シートの上に積まず、単独の全高シートとして開く。
  /// 中はネスト Navigator で、提供元選択・取得順序へ右遷移し、
  /// 戻る／閉じる／左端スワイプ／ヘッダードラッグで操作できる。
  /// 先頭ページは設定画面の [LyricsSettingsPage] と共通で、曲別項目
  /// （提供元選択・この曲のオフセット・取得情報）だけを先頭に足す。
  /// 対訳言語・対訳／ローマ字表示などの共通項目は設定画面側に一本化し、
  /// 省電力は…シートと外観設定にあるためここには置かない。
  Future<void> _showLyricsSettingsSheet(BuildContext context) {
    final backdrop = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(sheetBackdropProgressProvider);
    return Navigator.of(context, rootNavigator: true).push<void>(
      StackedSheetRoute<void>(
        depth: 1,
        backdrop: backdrop,
        settings: const RouteSettings(name: 'lyrics_settings_sheet'),
        builder: (_) =>
            _LyricsSettingsSheet(onSelectProvider: _handleSelectLyricsProvider),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    _effectiveLowPower = ref.watch(effectiveLowPowerProvider);
    ref.watch(videoFullscreenActiveProvider);
    final overlay = ref.watch(playerOverlayControllerProvider);
    final accentOption = ref.watch(appAccentColorProvider);
    final darkTheme = buildYtmDarkTheme(accent: accentOption);
    final darkSurface = KotoneSurfaceTheme.dark(accentOption);

    final parentOverlayStyle = context.kotoneTheme.systemUiOverlayStyle;

    Widget wrapDark(Widget child) {
      // overlayProgress の変化でウィジェットツリーの階層が変わらないよう、
      // 常に同じ AnnotatedRegion -> Theme -> AppMessageInsets 構造を保ち value のみ切り替える。
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: widget.overlayProgress >= 0.5
            ? darkSurface.systemUiOverlayStyle
            : parentOverlayStyle,
        child: Theme(
          data: darkTheme,
          child: AppMessageInsets(
            margin: kDefaultAppMessageMargin,
            child: child,
          ),
        ),
      );
    }

    ref.listen<PlaybackOwner>(
      playbackOwnerProvider,
      (_, next) => _syncFrameClock(ownerOverride: next),
    );
    _syncFrameClock(isPlayingOverride: playerState.isPlaying);

    final track = playerState.currentTrack;
    final isRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final errorMsg = playerState.errorMessage;
    _scheduleErrorOverlaySync(
      key: (track != null && errorMsg != null)
          ? (videoId: track.videoId, message: errorMsg)
          : null,
      isVisible:
          widget.overlayProgress >= 0.5 && track != null && isRouteCurrent,
      resolvedText: errorMsg == null
          ? null
          : context.l10n.resolveAppMessage(errorMsg),
    );
    if (track?.videoId != _lastTrackVideoId) {
      _lastTrackVideoId = track?.videoId;
      _draggingSliderMs = null;
      _isDraggingScrub = false;
    }

    // 外部導線（expand(showLyrics: true) 等）の互換層からの要求を受ける。
    final pendingDrawerTab = overlay.consumePendingDrawerTab();
    final pendingDrawerClose = overlay.consumePendingDrawerClose();
    if (pendingDrawerTab != null || pendingDrawerClose) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (pendingDrawerTab != null) {
          _openDrawer(pendingDrawerTab);
        } else if (pendingDrawerClose) {
          _closeDrawer();
        }
      });
    }

    if (track == null) {
      _scheduleVideoSurfaceSync();
      return wrapDark(
        Scaffold(
          backgroundColor: const Color(0xFF07070B),
          appBar: AppBar(
            leading: IconButton(
              tooltip: context.l10n.commonClose,
              onPressed: overlay.collapse,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
            ),
          ),
          body: Center(child: Text(context.l10n.playerNothingPlaying)),
        ),
      );
    }

    return wrapDark(
      AnimatedBuilder(
        animation: overlay,
        builder: (context, _) {
          final safePadding = MediaQuery.paddingOf(context);
          final dismiss = (1.0 - widget.overlayProgress).clamp(0.0, 1.0);
          final overlayFade = (1.0 - (dismiss / 0.45)).clamp(0.0, 1.0);

          return Scaffold(
            backgroundColor: Colors.transparent,
            body: LayoutBuilder(
              builder: (context, constraints) {
                final viewportSize = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                final windowSize = MediaQuery.sizeOf(context);
                final isTvMode = ref.watch(isTvModeProvider);
                final targetLayout = AppLayoutClass.resolve(
                  viewportSize,
                  settings,
                  AppLayout.canLockOrientation(windowSize: windowSize),
                  forceLandscape: isTvMode,
                );
                _displayedLayout ??= targetLayout;
                if (targetLayout == _displayedLayout) {
                  _pendingLayout = null;
                } else if (_pendingLayout != targetLayout) {
                  _pendingLayout = targetLayout;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) unawaited(_runLayoutTransition(targetLayout));
                  });
                }
                final isWide = _displayedLayout!.isWide;
                _isWideViewport = isWide;
                _scheduleVideoSurfaceSync();
                if (_pendingLayout == null) {
                  _displayedViewportSize = viewportSize;
                }
                // 切替中は旧レイアウトを旧サイズで描き、新しい画面にクリップする
                // （新サイズで旧レイアウトを描くと部品がはみ出すため）
                final effectiveViewportSize =
                    _displayedViewportSize ?? viewportSize;
                final hinge = AppLayout.verticalHinge(
                  MediaQuery.displayFeaturesOf(context),
                  viewportSize,
                );
                final phoneLandscape =
                    isWide &&
                    PlayerArtworkLayout.usesPhoneLandscape(
                      viewportSize: effectiveViewportSize,
                      isTv: isTvMode,
                      hinge: hinge,
                    );
                final drawerTravel = math.max(
                  effectiveViewportSize.height -
                      safePadding.top -
                      (phoneLandscape ? 0.0 : 64.0),
                  240.0,
                );

                return SizedBox.expand(
                  child: AnimatedBuilder(
                    animation: _layoutFadeController,
                    builder: (context, background) {
                      final layoutFade = _layoutFadeController.value.clamp(
                        0.0,
                        1.0,
                      );
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          background!,
                          Positioned.fill(
                            child: ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.topCenter,
                                minWidth: effectiveViewportSize.width,
                                maxWidth: effectiveViewportSize.width,
                                minHeight: effectiveViewportSize.height,
                                maxHeight: effectiveViewportSize.height,
                                child: SizedBox.fromSize(
                                  size: effectiveViewportSize,
                                  child: isWide
                                      ? AnimatedBuilder(
                                          animation: _drawerController,
                                          builder: (context, safeChild) {
                                            final drawerProgress =
                                                _drawerController.value.clamp(
                                                  0.0,
                                                  1.0,
                                                );
                                            final chromeOpacity =
                                                overlayFade *
                                                layoutFade *
                                                (1.0 - (drawerProgress / 0.30))
                                                    .clamp(0.0, 1.0);
                                            return ExcludeFocus(
                                              excluding:
                                                  isTvMode &&
                                                  (drawerProgress > 0.05 ||
                                                      overlayFade <= 0.05),
                                              child: ExcludeSemantics(
                                                excluding:
                                                    drawerProgress >= 0.99 ||
                                                    overlayFade <= 0.05,
                                                child: IgnorePointer(
                                                  ignoring:
                                                      drawerProgress > 0.05 ||
                                                      overlayFade <= 0.05,
                                                  child: Opacity(
                                                    opacity: chromeOpacity,
                                                    child: Transform.scale(
                                                      scale:
                                                          1.0 -
                                                          (0.04 *
                                                              drawerProgress),
                                                      alignment:
                                                          Alignment.center,
                                                      child: safeChild,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                          child: SafeArea(
                                            bottom: false,
                                            child: _buildWidePlayerBody(
                                              context,
                                              viewportSize:
                                                  effectiveViewportSize,
                                              safePadding: safePadding,
                                              drawerTravel: drawerTravel,
                                              playerState: playerState,
                                              settings: settings,
                                              overlay: overlay,
                                              track: track,
                                              hinge: hinge,
                                              phoneLandscape: phoneLandscape,
                                            ),
                                          ),
                                        )
                                      : ExcludeSemantics(
                                          excluding: overlayFade <= 0.05,
                                          child: IgnorePointer(
                                            ignoring: overlayFade <= 0.05,
                                            child: Opacity(
                                              opacity: overlayFade * layoutFade,
                                              child: _buildMobilePlayerBody(
                                                context,
                                                viewportSize:
                                                    effectiveViewportSize,
                                                safePadding: safePadding,
                                                drawerTravel: drawerTravel,
                                                playerState: playerState,
                                                settings: settings,
                                                overlay: overlay,
                                                track: track,
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                          if (isWide)
                            Positioned.fill(
                              child: Focus(
                                focusNode: _tvDrawerFocusGroupNode,
                                skipTraversal: true,
                                canRequestFocus: false,
                                child: Opacity(
                                  opacity: overlayFade * layoutFade,
                                  // The header row needs the old width while
                                  // the layout switch fades out.
                                  child: ClipRect(
                                    child: OverflowBox(
                                      alignment: Alignment.topCenter,
                                      minWidth: phoneLandscape
                                          ? effectiveViewportSize.width
                                          : null,
                                      maxWidth: phoneLandscape
                                          ? effectiveViewportSize.width
                                          : null,
                                      child: _buildQueueRelatedOverlay(
                                        context,
                                        viewportSize: effectiveViewportSize,
                                        safePadding: safePadding,
                                        drawerTravel: drawerTravel,
                                        isWide: true,
                                        phoneLandscape: phoneLandscape,
                                        overlay: overlay,
                                        playerState: playerState,
                                        settings: settings,
                                        track: track,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          _buildPlayerErrorOverlay(
                            context,
                            safePadding: safePadding,
                            isWide: isWide,
                            hinge: hinge,
                            opacity: overlayFade * layoutFade,
                          ),
                        ],
                      );
                    },
                    child: Positioned.fill(
                      child: AnimatedBuilder(
                        animation: _drawerController,
                        builder: (context, _) {
                          final drawerFull = _drawerController.value >= 0.95;
                          return Opacity(
                            opacity: overlayFade,
                            child: ColoredBox(
                              color: const Color(0xFF07070B),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Positioned.fill(
                                    child: AmbientBackgroundWidget(
                                      palette: _fallbackPalette,
                                      artworkProvider:
                                          resolveArtworkImageProvider(
                                            ref.watch(
                                                  downloadControllerProvider
                                                      .select(
                                                        (s) => s
                                                            .offlineArtworkUrlFor(
                                                              track.videoId,
                                                            ),
                                                      ),
                                                ) ??
                                                track.artworkUrl,
                                          ),
                                      lowPowerMode: _effectiveLowPower,
                                      paused:
                                          widget.hideActiveArtwork ||
                                          drawerFull ||
                                          overlayFade <= 0.01 ||
                                          !playerState.isPlaying,
                                      visible: overlayFade > 0.01,
                                      externalTickMs: _ambientTickMs,
                                    ),
                                  ),
                                  Positioned.fill(
                                    child: AnimatedContainer(
                                      duration: AppMotion.page,
                                      curve: AppMotion.standard,
                                      color: Colors.black.withValues(
                                        alpha:
                                            (_drawerTabIndex == _pageLyrics &&
                                                _drawerController.value > 0.5)
                                            ? 0.30
                                            : 0.22,
                                      ),
                                    ),
                                  ),
                                ],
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
          );
        },
      ),
    );
  }

  Widget _buildWidePlayerBody(
    BuildContext context, {
    required Size viewportSize,
    required EdgeInsets safePadding,
    required double drawerTravel,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required PlayerOverlayController overlay,
    required YtmTrack track,
    required bool phoneLandscape,
    Rect? hinge,
  }) {
    final showWebVolumeBar = FullScreenPlayerScreen.showWebVolumeBar;
    // アートワーク寸法はオーバーレイの飛行先と同じ共通計算を使う。
    // 歌詞はキューシート内のページに統一したため、右側ペインは持たない。
    // ヒンジがあるときだけ左画面にプレイヤーを置き、右画面は背景だけにする。
    final metrics = PlayerArtworkLayout.wideMetrics(
      viewportSize: viewportSize,
      safePadding: safePadding,
      showWebVolumeBar: showWebVolumeBar,
      hinge: hinge,
    );

    final leftPaneColumn = Column(
      children: [
        _buildTopHeaderBar(context, playerState, overlay, track, isWide: true),
        SizedBox(height: metrics.topGap),
        _buildSwipeableArtworkCarousel(
          playerState: playerState,
          artSize: metrics.artSize,
          borderRadius: 18,
          isWide: true,
        ),
        const Spacer(),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTrackTitleRow(
                  context,
                  playerState,
                  track,
                  centered: true,
                ),
                SizedBox(height: metrics.titleGap),
                _buildBottomActionBar(overlay),
                SizedBox(height: metrics.actionGap),
                _buildScrubBar(context, playerState),
                SizedBox(height: metrics.scrubGap),
                _buildTransportControls(
                  context,
                  playerState,
                  compact: metrics.compact,
                ),
                if (showWebVolumeBar) ...[
                  SizedBox(height: metrics.volumeGap),
                  _buildWebVolumeBar(context, playerState, keyPrefix: 'player'),
                ],
              ],
            ),
          ),
        ),
        SizedBox(height: safePadding.bottom + metrics.bottomGap),
      ],
    );

    // 下限 96dp のアートワークでも収まらないときだけ左ペインをスクロール可能にする
    final leftPane = phoneLandscape
        ? _buildPhoneLandscapePane(
            context,
            viewportSize: viewportSize,
            safePadding: safePadding,
            playerState: playerState,
            overlay: overlay,
            track: track,
          )
        : metrics.needsScroll
        ? SingleChildScrollView(
            key: const Key('wide_player_left_pane_scroll'),
            child: SizedBox(
              height: math.max(
                viewportSize.height - safePadding.top,
                metrics.totalHeight,
              ),
              child: leftPaneColumn,
            ),
          )
        : leftPaneColumn;

    return Row(
      children: [
        SizedBox(
          width: metrics.leftPaneWidth,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragStart: (_) =>
                _handleMainBodyVerticalStart(isWide: true),
            onVerticalDragUpdate: (details) => _handleMainBodyVerticalUpdate(
              details,
              viewportHeight: viewportSize.height,
              drawerTravel: drawerTravel,
              overlay: overlay,
              allowOpenDrawer: true,
              isWide: true,
            ),
            onVerticalDragEnd: (details) => _handleMainBodyVerticalEnd(
              details,
              overlay: overlay,
              drawerTravel: drawerTravel,
              isWide: true,
            ),
            onVerticalDragCancel: () => _handleMainBodyVerticalCancel(
              overlay: overlay,
              drawerTravel: drawerTravel,
              isWide: true,
            ),
            child: leftPane,
          ),
        ),
      ],
    );
  }

  /// Two-column player for short landscape screens: artwork at the start,
  /// title and controls at the end.
  Widget _buildPhoneLandscapePane(
    BuildContext context, {
    required Size viewportSize,
    required EdgeInsets safePadding,
    required PlayerQueueState playerState,
    required PlayerOverlayController overlay,
    required YtmTrack track,
  }) {
    final showWebVolumeBar = FullScreenPlayerScreen.showWebVolumeBar;
    final metrics = PlayerArtworkLayout.phoneLandscapeMetrics(
      viewportSize: viewportSize,
      safePadding: safePadding,
      showWebVolumeBar: showWebVolumeBar,
      textScale: MediaQuery.textScalerOf(context).scale(22) / 22,
    );
    final gap = SizedBox(height: metrics.controlsGap);
    final controls = Padding(
      padding: EdgeInsets.symmetric(horizontal: metrics.controlsPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildTrackTitleRow(context, playerState, track, centered: false),
          gap,
          _buildBottomActionBar(overlay),
          gap,
          _buildScrubBar(context, playerState),
          gap,
          _buildTransportControls(context, playerState, compact: true),
          if (showWebVolumeBar) ...[
            const SizedBox(height: 4),
            _buildWebVolumeBar(context, playerState, keyPrefix: 'player'),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
    return Column(
      children: [
        _buildTopHeaderBar(context, playerState, overlay, track, isWide: true),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width:
                    metrics.artSize +
                    PhoneLandscapeMetrics.artworkSidePadding * 2,
                child: Center(
                  child: _buildSwipeableArtworkCarousel(
                    playerState: playerState,
                    artSize: metrics.artSize,
                    borderRadius: 18,
                    isWide: true,
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: metrics.needsScroll
                        ? SingleChildScrollView(
                            key: const Key('phone_landscape_controls_scroll'),
                            child: controls,
                          )
                        : controls,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: safePadding.bottom),
      ],
    );
  }

  Widget _buildMobilePlayerBody(
    BuildContext context, {
    required Size viewportSize,
    required EdgeInsets safePadding,
    required double drawerTravel,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required PlayerOverlayController overlay,
    required YtmTrack track,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    final showWebVolumeBar = FullScreenPlayerScreen.showWebVolumeBar;
    final isVideoMode = _isVideoMediaMode(playerState);
    final isFullscreenVideoOpen = ref.watch(videoFullscreenActiveProvider);
    final geom = _MobileQueueGeometry(
      viewportSize: viewportSize,
      safePadding: safePadding,
      includeWebVolumeBar: showWebVolumeBar,
      videoMode: isVideoMode,
    );

    return AnimatedBuilder(
      animation: Listenable.merge([_drawerController, _drawerPageController]),
      builder: (context, _) {
        final v = _drawerController.value.clamp(0.0, 1.0);
        final isDrawerActive = v > 0.005;
        final glassFactor = _drawerGlassFactor();

        final metaFade = (1.0 - (v / 0.22)).clamp(0.0, 1.0);
        // 歌詞ページではスクリムを出さず、背後のアンビエント背景を見せる。
        final scrimAlpha =
            (v <= _drawerHalf
                ? 0.45 * (v / _drawerHalf)
                : lerpDouble(0.45, 0.65, (v - _drawerHalf) / 0.5)!) *
            glassFactor;
        final tHalfIn = (v / _drawerHalf).clamp(0.0, 1.0);
        final tHalfToFull = ((v - _drawerHalf) / 0.5).clamp(0.0, 1.0);
        final halfHeroOpacity =
            (tHalfIn * (1.0 - (tHalfToFull / 0.65).clamp(0.0, 1.0))).clamp(
              0.0,
              1.0,
            );
        final fullMiniOpacity = ((v - 0.62) / 0.38).clamp(0.0, 1.0);

        final Rect morphRect;
        final double morphRadius;
        if (v <= _drawerHalf) {
          morphRect = Rect.lerp(geom.peekArtRect, geom.halfArtRect, tHalfIn)!;
          morphRadius = isVideoMode ? 0.0 : lerpDouble(16.0, 0.0, tHalfIn)!;
        } else {
          morphRect = Rect.lerp(
            geom.halfArtRect,
            geom.fullArtRect,
            tHalfToFull,
          )!;
          morphRadius = lerpDouble(0.0, 8.0, tHalfToFull)!;
        }
        final morphTextureSize = math.max(viewportSize.width, geom.artSize);

        final dockTop = v <= _drawerHalf
            ? lerpDouble(geom.peekDockTop, geom.halfDockTop, tHalfIn)!
            : geom.halfDockTop - (48.0 * tHalfToFull);
        final dockOpacity = (1.0 - (tHalfToFull / 0.52)).clamp(0.0, 1.0);
        // シークバーはドックから切り離した独立レイヤーで、展開率の
        // 区分線形関数で位置・余白・太さを決める。
        // peek: ドック位置 / half: 全面ジャケ写の下端 /
        // full: ミニバー下端（safe top + 66）のスクラブ帯中心。
        final scrubCenterY = v <= _drawerHalf
            ? lerpDouble(geom.peekDockTop + 14.0, geom.halfArtHeight, tHalfIn)!
            : lerpDouble(
                geom.halfArtHeight,
                safePadding.top + 66.0,
                tHalfToFull,
              )!;
        final scrubHPad = v <= _drawerHalf
            ? lerpDouble(24.0, 0.0, tHalfIn)!
            : lerpDouble(0.0, 14.0, tHalfToFull)!;
        final scrubRadius = v <= _drawerHalf
            ? lerpDouble(999.0, 0.0, tHalfIn)!
            : lerpDouble(0.0, 999.0, tHalfToFull)!;
        final scrubThickness = v <= _drawerHalf
            ? 5.5
            : lerpDouble(5.5, 3.0, tHalfToFull)!;
        // 遷移中は誤シークを防ぐため触れない。静止位置でのみ有効。
        final scrubAtRest =
            v < 0.02 || (v - _drawerHalf).abs() < 0.02 || v > 0.98;
        final timeLabelsOpacity = (1.0 - (v / 0.25)).clamp(0.0, 1.0);
        final timeLabelsHeightFactor = (1.0 - tHalfIn).clamp(0.0, 1.0);
        final gapBetweenScrubAndTransport = lerpDouble(
          geom.transportGap,
          0.0,
          tHalfIn,
        )!;
        final transportScale = lerpDouble(1.0, 0.84, tHalfIn)!;
        final transportBoxHeight = lerpDouble(
          geom.playSize,
          geom.playSize * 0.86,
          tHalfIn,
        )!;

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragStart: (_) =>
                    _handleMainBodyVerticalStart(isWide: false),
                onVerticalDragUpdate: (details) =>
                    _handleMainBodyVerticalUpdate(
                      details,
                      viewportHeight: viewportSize.height,
                      drawerTravel: drawerTravel,
                      overlay: overlay,
                      allowOpenDrawer: true,
                      isWide: false,
                      mobileGeom: geom,
                    ),
                onVerticalDragEnd: (details) => _handleMainBodyVerticalEnd(
                  details,
                  overlay: overlay,
                  drawerTravel: drawerTravel,
                  isWide: false,
                  mobileGeom: geom,
                ),
                onVerticalDragCancel: () => _handleMainBodyVerticalCancel(
                  overlay: overlay,
                  drawerTravel: drawerTravel,
                  isWide: false,
                  mobileGeom: geom,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      key: const ValueKey('mobile_stage_header'),
                      left: safePadding.left,
                      right: safePadding.right,
                      top: safePadding.top,
                      height: PlayerArtworkLayout.artworkHeaderHeight,
                      child: ExcludeSemantics(
                        excluding: v > 0.05,
                        child: IgnorePointer(
                          ignoring: v > 0.05,
                          child: Opacity(
                            opacity: metaFade,
                            child: Transform.translate(
                              offset: Offset(0, -14.0 * (1.0 - metaFade)),
                              child: _buildTopHeaderBar(
                                context,
                                playerState,
                                overlay,
                                track,
                                isWide: false,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      key: const ValueKey('mobile_stage_artwork'),
                      left: safePadding.left,
                      right: safePadding.right,
                      top: geom.peekArtRect.top,
                      height: geom.peekArtRect.height,
                      child: ExcludeSemantics(
                        excluding: isDrawerActive,
                        child: IgnorePointer(
                          ignoring: isDrawerActive,
                          child: _buildSwipeableArtworkCarousel(
                            playerState: playerState,
                            artSize: geom.artSize,
                            borderRadius: isVideoMode ? 0 : 16,
                            isWide: false,
                            hideCurrentArtwork: isDrawerActive,
                            isVideoMode: isVideoMode,
                            videoFrameSize: geom.peekArtRect.size,
                            isFullscreenVideoOpen: isFullscreenVideoOpen,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      key: const ValueKey('mobile_stage_meta'),
                      left: safePadding.left,
                      right: safePadding.right,
                      top: geom.peekMetaTop,
                      child: ExcludeSemantics(
                        excluding: v > 0.05,
                        child: IgnorePointer(
                          ignoring: v > 0.05,
                          child: Opacity(
                            opacity: metaFade,
                            child: Transform.translate(
                              offset: Offset(0, -24.0 * (1.0 - metaFade)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      height: geom.isCompactHeight ? 10 : 18,
                                    ),
                                    _buildTrackTitleRow(
                                      context,
                                      playerState,
                                      track,
                                      centered: false,
                                    ),
                                    // ボタン列はピルの上下に 4 ずつ透明な
                                    // タップ領域を持つため、その分詰めて
                                    // 見た目の間隔を保つ
                                    SizedBox(
                                      height: geom.isCompactHeight ? 4 : 8,
                                    ),
                                    _buildBottomActionBar(overlay),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (isDrawerActive && scrimAlpha > 0.003)
                      Positioned.fill(
                        key: const ValueKey('mobile_stage_drawer_scrim'),
                        child: GestureDetector(
                          onTap: _closeDrawer,
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: scrimAlpha),
                          ),
                        ),
                      ),
                    if (isDrawerActive)
                      Positioned.fromRect(
                        key: const Key('queue_morph_artwork'),
                        rect: morphRect,
                        // 半分表示のサムネイル／全画面ミニバーの横スワイプと同じだけずらす
                        child: TrackSwipeShift(
                          offset: _mobileQueueSwipe,
                          child: IgnorePointer(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(morphRadius),
                              child: (isVideoMode && v < 0.95)
                                  ? ColoredBox(
                                      color: Colors.black,
                                      child: VideoSurfaceView(
                                        key: const Key(
                                          'player_half_video_surface',
                                        ),
                                        active:
                                            !widget.hideActiveArtwork &&
                                            !isFullscreenVideoOpen &&
                                            v < 0.95,
                                        fit: BoxFit.contain,
                                        fallback: FittedBox(
                                          fit: BoxFit.cover,
                                          alignment: Alignment.center,
                                          clipBehavior: Clip.hardEdge,
                                          child: YtmArtwork(
                                            artworkUrl:
                                                ref.watch(
                                                  downloadControllerProvider
                                                      .select(
                                                        (s) => s
                                                            .offlineArtworkUrlFor(
                                                              track.videoId,
                                                            ),
                                                      ),
                                                ) ??
                                                track.artworkUrl,
                                            size: morphTextureSize,
                                            networkSize: 544,
                                            borderRadius: BorderRadius.zero,
                                          ),
                                        ),
                                      ),
                                    )
                                  : FittedBox(
                                      fit: BoxFit.cover,
                                      alignment: Alignment.center,
                                      clipBehavior: Clip.hardEdge,
                                      child: YtmArtwork(
                                        artworkUrl:
                                            ref.watch(
                                              downloadControllerProvider.select(
                                                (s) => s.offlineArtworkUrlFor(
                                                  track.videoId,
                                                ),
                                              ),
                                            ) ??
                                            track.artworkUrl,
                                        size: morphTextureSize,
                                        networkSize: 544,
                                        borderRadius: BorderRadius.zero,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    if (isDrawerActive && v < 0.98 && halfHeroOpacity > 0.01)
                      Positioned(
                        key: const ValueKey('mobile_stage_half_hero'),
                        left: geom.halfArtRect.left,
                        top: geom.halfArtRect.top,
                        width: geom.halfArtRect.width,
                        height: geom.halfArtRect.height,
                        child: IgnorePointer(
                          ignoring: halfHeroOpacity < 0.15,
                          child: Opacity(
                            opacity: halfHeroOpacity,
                            child: GestureDetector(
                              key: const Key('queue_half_artwork_hero'),
                              behavior: HitTestBehavior.opaque,
                              // Tapping the 16:9 video screen does nothing in
                              // video mode; song mode retains tap-to-close.
                              onTap: isVideoMode ? null : _closeDrawer,
                              child: HorizontalTrackSwipe(
                                key: const Key('queue_half_artwork_swipe'),
                                offset: _mobileQueueSwipe,
                                onSwipe: _handleTrackSwipe,
                                willChangeTrack: _willTrackSwipeChangeTrack,
                                travel: 140,
                                child: isVideoMode
                                    ? Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          PositionedDirectional(
                                            end: 4,
                                            bottom: 4,
                                            child: _buildVideoExpandButton(
                                              context,
                                            ),
                                          ),
                                        ],
                                      )
                                    : Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Align(
                                            alignment: Alignment.topCenter,
                                            child: IgnorePointer(
                                              child: SizedBox(
                                                height: safePadding.top + 60.0,
                                                width: double.infinity,
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      begin:
                                                          Alignment.topCenter,
                                                      end: Alignment
                                                          .bottomCenter,
                                                      colors: [
                                                        Colors.black.withValues(
                                                          alpha: 0.48,
                                                        ),
                                                        Colors.transparent,
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          Align(
                                            alignment: Alignment.bottomCenter,
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                minHeight: 88.0,
                                              ),
                                              child: SizedBox(
                                                width: double.infinity,
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      begin:
                                                          Alignment.topCenter,
                                                      end: Alignment
                                                          .bottomCenter,
                                                      colors: [
                                                        Colors.transparent,
                                                        Colors.black.withValues(
                                                          alpha: 0.78,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.fromLTRB(
                                                          16,
                                                          16,
                                                          16,
                                                          20,
                                                        ),
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      mainAxisAlignment:
                                                          MainAxisAlignment.end,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          track.title,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                                fontSize: 16,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                                color: Colors
                                                                    .white,
                                                              ),
                                                        ),
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        Text(
                                                          track.artist.isEmpty
                                                              ? 'YouTube Music'
                                                              : track.artist,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 13,
                                                            color: Colors.white
                                                                .withValues(
                                                                  alpha: 0.78,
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
                                        ],
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (isDrawerActive && v < 0.98 && halfHeroOpacity > 0.01)
                      Positioned(
                        key: const ValueKey('mobile_stage_half_top_actions'),
                        left: safePadding.left,
                        right: safePadding.right,
                        top: safePadding.top,
                        height: PlayerArtworkLayout.artworkHeaderHeight,
                        child: ExcludeSemantics(
                          excluding: halfHeroOpacity < 0.15,
                          child: IgnorePointer(
                            ignoring: halfHeroOpacity < 0.15,
                            child: Opacity(
                              opacity: halfHeroOpacity,
                              child: _buildHalfTopActionRow(
                                context,
                                playerState,
                                controller,
                                track,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      key: const ValueKey('mobile_stage_controls_dock'),
                      left: 0,
                      right: 0,
                      top: dockTop,
                      child: ExcludeSemantics(
                        excluding: dockOpacity <= 0.05,
                        child: IgnorePointer(
                          ignoring: dockOpacity <= 0.15,
                          child: Opacity(
                            opacity: dockOpacity,
                            child: Column(
                              key: const Key('player_controls_dock'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // シークバー本体は独立レイヤー。ここは
                                // 操作系の位置を保つための空きだけ置く。
                                SizedBox(
                                  height: 28.0 + 16.0 * timeLabelsHeightFactor,
                                ),
                                SizedBox(height: gapBetweenScrubAndTransport),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                  ),
                                  child: SizedBox(
                                    height: transportBoxHeight,
                                    child: Center(
                                      child: Transform.scale(
                                        scale: transportScale,
                                        child: _buildTransportControls(
                                          context,
                                          playerState,
                                          compact: geom.isCompactHeight,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (showWebVolumeBar)
                                  ClipRect(
                                    child: Align(
                                      alignment: Alignment.topCenter,
                                      heightFactor: timeLabelsHeightFactor,
                                      child: IgnorePointer(
                                        ignoring: timeLabelsOpacity < 0.25,
                                        child: Opacity(
                                          opacity: timeLabelsOpacity,
                                          child: Padding(
                                            padding: EdgeInsets.fromLTRB(
                                              24,
                                              geom.isCompactHeight ? 8 : 14,
                                              24,
                                              0,
                                            ),
                                            child: _buildWebVolumeBar(
                                              context,
                                              playerState,
                                              keyPrefix: 'player',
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
                    ),
                    if (isDrawerActive && v > 0.55 && fullMiniOpacity > 0.01)
                      Positioned(
                        key: const ValueKey('mobile_stage_full_mini'),
                        left: 0,
                        right: 0,
                        top: safePadding.top,
                        height: QueueMiniBar.height,
                        child: IgnorePointer(
                          ignoring: fullMiniOpacity < 0.25,
                          child: Opacity(
                            opacity: fullMiniOpacity,
                            child: QueueMiniBar(
                              key: const Key('queue_full_mini_bar'),
                              track: track,
                              isPlaying: playerState.isPlaying,
                              isLoading: playerState.isLoadingStream,
                              durationMs: playerState.durationMs,
                              positionNotifier: ref.watch(
                                playerPositionNotifierProvider,
                              ),
                              likeButton: _buildLikeButton(
                                playerState,
                                controller,
                                track,
                                buttonKey: const Key('queue_mini_like_btn'),
                              ),
                              swipeKey: const Key('queue_full_mini_bar_swipe'),
                              swipeOffset: _mobileQueueSwipe,
                              onSwipe: _handleTrackSwipe,
                              willChangeTrack: _willTrackSwipeChangeTrack,
                              onTap: _closeDrawer,
                              onTogglePlayPause: () =>
                                  unawaited(controller.togglePlayPause()),
                              onSeekToMs: (ms) =>
                                  unawaited(controller.seekToMs(ms)),
                              showScrubStrip: false,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              key: const ValueKey('mobile_stage_seekbar'),
              left: scrubHPad,
              right: scrubHPad,
              top: scrubCenterY - 14.0,
              child: IgnorePointer(
                ignoring: !scrubAtRest,
                child: _buildScrubBar(
                  context,
                  playerState,
                  timeLabelsOpacity: timeLabelsOpacity,
                  timeLabelsHeightFactor: timeLabelsHeightFactor,
                  barRadius: scrubRadius,
                  trackThickness: scrubThickness,
                  pointerEnabled: scrubAtRest,
                ),
              ),
            ),
            _buildMobileQueueSheet(
              context,
              viewportSize: viewportSize,
              safePadding: safePadding,
              geom: geom,
              playerState: playerState,
              settings: settings,
              v: v,
              isDrawerActive: isDrawerActive,
            ),
          ],
        );
      },
    );
  }

  Widget _buildMobileQueueSheet(
    BuildContext context, {
    required Size viewportSize,
    required EdgeInsets safePadding,
    required _MobileQueueGeometry geom,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required double v,
    required bool isDrawerActive,
  }) {
    final sheetTop = geom.sheetTopFor(v);
    final sheetOffsetY = sheetTop - geom.fullTop;
    final extraBottomInset = sheetOffsetY.clamp(0.0, viewportSize.height);
    final headerProgress = (v / 0.35).clamp(0.0, 1.0);
    final headerHeight = lerpDouble(geom.peekBarHeight, 68.0, headerProgress)!;
    final openBlend = (v / 0.16).clamp(0.0, 1.0);
    final isSolidGlassPlatform =
        _effectiveLowPower ||
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
    // ドロワー全開時は背景がほぼ隠れるためブラーを切る。その分だけ
    // 色面を濃くして可読性を保つ。
    final drawerFull = v >= 0.95;
    final targetSheetTintAlpha = isSolidGlassPlatform
        ? 0.92
        : (drawerFull ? 0.90 : 0.62);
    final sheetTintAlpha = lerpDouble(0.0, targetSheetTintAlpha, openBlend)!;
    final sheetBorderAlpha = lerpDouble(0.0, 0.16, openBlend)!;
    final expandedHeaderOpacity = ((v - 0.16) / 0.26).clamp(0.0, 1.0);
    final peekOpacity = (1.0 - (v / 0.20)).clamp(0.0, 1.0);
    final sheetTravel = math.max(1.0, geom.peekSheetTop - geom.fullTop);
    final glassFactor = _drawerGlassFactor();
    // peek から開くときは常にキューリスト表示のため、ラベルもキューに揃える。
    final peekLabel = context.l10n.menuPlayNext;

    return Positioned(
      left: 0,
      right: 0,
      top: geom.fullTop,
      bottom: 0,
      child: Transform.translate(
        offset: Offset(0, sheetOffsetY),
        child: _buildDrawerSheetSurface(
          surfaceKey: const Key('queue_sheet_container'),
          settings: settings,
          glassFactor: glassFactor,
          tintAlpha: sheetTintAlpha,
          borderAlpha: sheetBorderAlpha,
          enableBlur: v >= 0.48 && v < 0.95 && !_effectiveLowPower,
          showShadow: isDrawerActive,
          showGlass: isDrawerActive,
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: v < 0.15
                    ? () => _openDrawer(_pageQueue, targetStage: _drawerHalf)
                    : null,
                onVerticalDragStart: (_) => _beginDrawerDrag(isWide: false),
                onVerticalDragUpdate: (details) => _updateDrawerDrag(
                  details.delta.dy,
                  sheetTravel,
                  isWide: false,
                  mobileGeom: geom,
                ),
                onVerticalDragEnd: (details) => _endDrawerDrag(
                  details.primaryVelocity ?? 0,
                  sheetTravel,
                  isWide: false,
                  mobileGeom: geom,
                ),
                onVerticalDragCancel: () => _endDrawerDrag(
                  0.0,
                  sheetTravel,
                  isWide: false,
                  mobileGeom: geom,
                ),
                child: SizedBox(
                  height: headerHeight,
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(
                            alpha: lerpDouble(0.20, 0.28, openBlend)!,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (v < 0.25)
                              Center(
                                key: const Key('player_queue_peek_bar'),
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    bottom: safePadding.bottom,
                                  ),
                                  child: Opacity(
                                    opacity: peekOpacity,
                                    child: AppGlass.isLiquidGlass
                                        ? LiquidGlassPill(
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            tintColor: Colors.white.withValues(
                                              alpha: 0.10,
                                            ),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 14,
                                                    vertical: 3,
                                                  ),
                                              child: Text(
                                                peekLabel,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          )
                                        : Text(
                                            peekLabel,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white.withValues(
                                                alpha: 0.78,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            if (isDrawerActive)
                              IgnorePointer(
                                ignoring: v < 0.22,
                                child: Opacity(
                                  opacity: expandedHeaderOpacity,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    child: Row(
                                      children: [
                                        _buildDrawerTabs(),
                                        const Spacer(),
                                        ..._buildDrawerHeaderActions(
                                          context,
                                          playerState,
                                          settings,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (isDrawerActive)
                Expanded(
                  child: Column(
                    children: [
                      Divider(
                        height: 1,
                        color: Colors.white.withValues(
                          alpha: 0.12 * glassFactor,
                        ),
                      ),
                      Expanded(
                        child: _buildDrawerPageView(
                          context: context,
                          playerState: playerState,
                          settings: settings,
                          safePadding: safePadding,
                          extraBottomInset: extraBottomInset,
                          v: v,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAnimatedArtwork({
    required String keyPrefix,
    required YtmTrack track,
    required double size,
    required BorderRadius borderRadius,
  }) {
    final resolvedArtUrl =
        ref.watch(
          downloadControllerProvider.select(
            (s) => s.offlineArtworkUrlFor(track.videoId),
          ),
        ) ??
        track.artworkUrl;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: AppMotion.standard,
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(animation),
            child: child,
          ),
        );
      },
      child: YtmArtwork(
        key: ValueKey<String>(
          '${keyPrefix}_${track.videoId}_${resolvedArtUrl ?? ''}',
        ),
        artworkUrl: resolvedArtUrl,
        size: size,
        borderRadius: borderRadius,
      ),
    );
  }

  /// 「…」から開く統一メニュー。メインプレイヤー・歌詞・キュー／
  /// おすすめのどの入口でも同じ内容・同じ並びで出す。
  ///
  /// シート表示中に曲が変わったら対象も現在の曲へ追従させる
  /// （見出しは開いた時点のまま）。切り替え系はシートを開いたまま
  /// 即時反映し、遷移系はシートを閉じてから実行する。
  Future<void> _showPlayerMoreSheet(BuildContext context, YtmTrack track) {
    final container = ProviderScope.containerOf(context, listen: false);
    final presenter = AppMessagePresenter.of(context);
    void notify(String? text) {
      if (text == null) return;
      presenter.show(text, severity: AppMessageSeverity.info);
    }

    YtmTrack targetOf(WidgetRef sheetRef) =>
        sheetRef.watch(playerControllerProvider).currentTrack ?? track;

    return showPlayerMoreSheet(
      context,
      title: track.title,
      subtitle: track.artist,
      artworkUrl: track.artworkUrl,
      quickActionsBuilder: (sheetContext, sheetRef) {
        final l10n = sheetContext.l10n;
        final target = targetOf(sheetRef);
        final controller = sheetRef.read(playerControllerProvider.notifier);
        return [
          PlayerMoreSheetItem(
            key: const Key('player_menu_play_next'),
            icon: Icons.skip_next_rounded,
            label: l10n.menuPlayNext,
            onTap: () {
              final result = controller.enqueueNext(target);
              showQueueAddFeedback(presenter, l10n, result, playNext: true);
            },
          ),
          if (canEditYtmPlaylists(sheetRef))
            PlayerMoreSheetItem(
              key: const Key('player_menu_add_to_playlist'),
              icon: Icons.playlist_add_rounded,
              label: l10n.menuAddToPlaylist,
              onTap: () =>
                  unawaited(showAddToPlaylistSheet(context, ref, target)),
            ),
          if (!isWebRuntime)
            PlayerMoreSheetItem(
              key: const Key('player_menu_share'),
              icon: Icons.share_rounded,
              label: l10n.commonShare,
              onTap: () => unawaited(
                container.read(ytmShareProvider)(
                  ytmTrackShareUrl(target.videoId),
                ),
              ),
            ),
        ];
      },
      headerActionsBuilder: (sheetContext, sheetRef) {
        final l10n = sheetContext.l10n;
        final playerState = sheetRef.watch(playerControllerProvider);
        final target = playerState.currentTrack ?? track;
        final liked = playerState.likedVideoIds.contains(target.videoId);
        return [
          PlayerMoreSheetItem(
            key: const Key('player_menu_like'),
            icon: liked
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            label: liked ? l10n.menuUnlike : l10n.menuLike,
            iconColor: liked ? const Color(0xFFFF2D55) : null,
            closeOnTap: false,
            onTap: () => unawaited(
              sheetRef
                  .read(playerControllerProvider.notifier)
                  .toggleLike(target),
            ),
          ),
        ];
      },
      itemsBuilder: (sheetContext, sheetRef) {
        final l10n = sheetContext.l10n;
        final playerState = sheetRef.watch(playerControllerProvider);
        final target = playerState.currentTrack ?? track;
        final settings = sheetRef.watch(lyricsSettingsProvider);
        final controller = sheetRef.read(playerControllerProvider.notifier);
        final settingsNotifier = sheetRef.read(lyricsSettingsProvider.notifier);
        final isDownloaded = sheetRef.watch(
          downloadControllerProvider.select(
            (s) => s.isDownloaded(target.videoId),
          ),
        );
        final downloadTask = sheetRef.watch(
          downloadControllerProvider.select((s) => s.taskFor(target.videoId)),
        );
        final waitingPosition = sheetRef.watch(
          downloadControllerProvider.select(
            (s) => s.queueEntryFor(target.videoId)?.waitingPosition,
          ),
        );
        final isDownloading =
            downloadTask != null &&
            (downloadTask.status == DownloadTaskStatus.queued ||
                downloadTask.status == DownloadTaskStatus.downloading);
        final albumBrowseId = target.albumBrowseId;
        final libraryShelves =
            sheetRef.watch(ytmAccountLibraryProvider).asData?.value ??
            const <YtmShelf>[];
        final albumInLibrary =
            albumBrowseId != null &&
            libraryShelves.any(
              (shelf) =>
                  shelf.items.any((item) => item.browseId == albumBrowseId),
            );
        sheetRef.watch(ytmQuickAccessPinsProvider);
        final isPinned = sheetRef
            .read(ytmQuickAccessPinsProvider.notifier)
            .isPinned(target);
        final sleepTrailing = sleepTimerValueLabel(
          l10n,
          atTrackEnd: playerState.sleepTimerAtTrackEnd,
          remaining: controller.sleepTimerRemaining,
        );

        return [
          if (sheetRef.watch(castOfferedProvider))
            PlayerMoreSheetItem(
              key: const Key('player_menu_cast'),
              icon: Icons.cast_rounded,
              label: l10n.castButton,
              onTap: () => unawaited(showCastSheet(context)),
            ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_mix'),
            icon: Icons.radio_rounded,
            iconWidget: const MixIcon(),
            label: l10n.menuStartMix,
            onTap: () => unawaited(
              startYtmTrackMix(
                container,
                presenter.messenger,
                target,
                failureMessage: l10n.menuMixStartFailed,
              ),
            ),
          ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_add_to_queue'),
            icon: Icons.queue_music_rounded,
            label: l10n.menuAddToQueue,
            onTap: () {
              final result = controller.addToQueue(target);
              showQueueAddFeedback(presenter, l10n, result, playNext: false);
            },
          ),
          PlayerMoreSheetItem(
            key: const Key('player_more_playback_speed'),
            icon: Icons.speed_rounded,
            label: l10n.settingsPlaybackSpeedTitle,
            trailingText: formatPlaybackSpeed(
              l10n.localeName,
              sheetRef.watch(playbackSpeedProvider),
            ),
            onTap: () => showPlaybackSpeedSheet(context),
          ),
          if (!isWebRuntime &&
              sheetRef.watch(videoBackendProvider).isSupported &&
              playerState.activeMediaMode == PlayerMediaMode.video)
            PlayerMoreSheetItem(
              key: const Key('player_more_video_quality'),
              icon: Icons.high_quality_rounded,
              label: l10n.settingsVideoQualitySection,
              trailingText: videoQualityLabel(
                l10n,
                sheetRef.watch(videoQualityProvider),
              ),
              onTap: () => unawaited(showVideoQualitySheet(context, ref)),
            ),
          PlayerMoreSheetItem(
            key: const Key('lyrics_more_translation'),
            icon: Icons.translate_rounded,
            label: l10n.playerLyricsTranslation,
            toggleValue: settings.showTranslation,
            closeOnTap: false,
            onTap: () {
              settingsNotifier.toggleTranslation();
              unawaited(controller.refreshCurrentLyricsEnhancement());
            },
          ),
          PlayerMoreSheetItem(
            key: const Key('lyrics_more_transliteration'),
            icon: Icons.abc_rounded,
            label: l10n.playerLyricsTransliteration,
            toggleValue: settings.showTransliteration,
            closeOnTap: false,
            onTap: () {
              settingsNotifier.toggleTransliteration();
              unawaited(controller.refreshCurrentLyricsEnhancement());
            },
          ),
          PlayerMoreSheetItem(
            key: const Key('lyrics_more_low_power'),
            icon: Icons.eco_rounded,
            label: l10n.playerLyricsLowPower,
            toggleValue: settings.lowPowerMode,
            closeOnTap: false,
            onTap: settingsNotifier.toggleLowPowerMode,
          ),
          PlayerMoreSheetItem(
            key: const Key('lyrics_more_retry'),
            icon: Icons.refresh_rounded,
            label: l10n.playerLyricsRetry,
            enabled: !playerState.isLoadingLyrics,
            closeOnTap: false,
            onTap: () => unawaited(controller.retryCurrentLyrics()),
          ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_library_save'),
            icon: albumInLibrary
                ? Icons.library_add_check_rounded
                : Icons.library_add_outlined,
            label: albumInLibrary ? l10n.menuSaved : l10n.menuSaveToLibrary,
            subtitle: target.album,
            selected: albumInLibrary,
            enabled: albumBrowseId != null && canEditYtmPlaylists(sheetRef),
            closeOnTap: false,
            onTap: () => unawaited(
              setYtmCollectionInLibrary(
                container,
                notify,
                LibraryCollectionTarget(
                  kind: LibraryCollectionKind.album,
                  title: target.album ?? target.title,
                  browseId: albumBrowseId ?? '',
                  subtitle: target.artist,
                  artworkUrl: target.artworkUrl,
                  inLibrary: albumInLibrary,
                ),
                saved: !albumInLibrary,
                l10n: l10n,
              ),
            ),
          ),
          if (!isWebRuntime)
            PlayerMoreSheetItem(
              key: const Key('lyrics_more_download'),
              icon: isDownloaded
                  ? Icons.download_done_rounded
                  : Icons.download_rounded,
              label: isDownloaded
                  ? l10n.menuRemoveDownload
                  : isDownloading
                  ? l10n.menuCancelDownload
                  : l10n.menuDownload,
              trailingText: isDownloading
                  ? downloadQueueStatusLabel(
                      l10n,
                      DownloadQueueEntry(
                        task: downloadTask,
                        waitingPosition: waitingPosition,
                      ),
                    )
                  : null,
              selected: isDownloaded,
              enabled: target.isPlayable,
              closeOnTap: false,
              onTap: () => _toggleDownload(
                target,
                isDownloaded: isDownloaded,
                isDownloading: isDownloading,
              ),
            ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_go_album'),
            icon: Icons.album_rounded,
            label: l10n.menuGoToAlbum,
            onTap: () => unawaited(goToTrackAlbum(context, ref, target)),
          ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_go_artist'),
            icon: Icons.person_rounded,
            label: l10n.menuGoToArtist,
            onTap: () => unawaited(goToTrackArtist(context, ref, target)),
          ),
          PlayerMoreSheetItem(
            key: const Key('player_more_lyrics_settings'),
            icon: Icons.tune_rounded,
            label: l10n.menuLyricsSettings,
            onTap: () => _showLyricsSettingsSheet(context),
          ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_credits'),
            icon: Icons.info_outline_rounded,
            label: l10n.menuCredits,
            onTap: () => unawaited(_showCreditsSheet(context, target)),
          ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_pin'),
            icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            label: isPinned ? l10n.menuUnpin : l10n.menuPinQuickAccess,
            selected: isPinned,
            closeOnTap: false,
            onTap: () => unawaited(
              sheetRef
                  .read(ytmQuickAccessPinsProvider.notifier)
                  .togglePin(target)
                  .then((nowPinned) {
                    if (nowPinned == isPinned) {
                      notify(l10n.menuPinSyncFailed);
                    }
                  }),
            ),
          ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_close_queue'),
            icon: Icons.playlist_remove_rounded,
            label: l10n.menuCloseQueue,
            onTap: () {
              _closeDrawer();
              unawaited(controller.clearQueueAndStop());
              ref.read(playerOverlayControllerProvider).collapse();
            },
          ),
          PlayerMoreSheetItem(
            key: const Key('player_menu_sleep_timer'),
            icon: Icons.bedtime_outlined,
            label: l10n.menuSleepTimer,
            trailingText: sleepTrailing,
            selected: playerState.hasSleepTimer,
            onTap: () => unawaited(showSleepTimerSheet(context)),
          ),
        ];
      },
    );
  }

  /// クレジット表示。取得中はローディング行を出し、取れる範囲で役割と
  /// 名前を表示する。取れない場合は曲・アーティスト・アルバムと
  /// 取得できなかった旨を出す。連打してもシートは重ならない。
  Future<void> _showCreditsSheet(BuildContext context, YtmTrack track) async {
    if (_creditsSheetOpen) return;
    _creditsSheetOpen = true;
    try {
      final api = ref.read(ytmInnerTubeClientProvider);
      final creditsFuture = () async {
        if (api is! YtmCreditsApi) return const <YtmSongCredit>[];
        try {
          return await (api as YtmCreditsApi).fetchSongCredits(track.videoId);
        } catch (e) {
          DeviceLog.write('credits', 'fetch failed kind=${e.runtimeType}');
          return const <YtmSongCredit>[];
        }
      }();
      if (!context.mounted) return;
      await showSpringBottomSheet<void>(
        context: context,
        builder: (sheetContext) {
          final l10n = sheetContext.l10n;
          return FutureBuilder<List<YtmSongCredit>>(
            future: creditsFuture,
            builder: (context, snapshot) {
              final credits = snapshot.data;
              return YtmMenuSheetFrame(
                key: const Key('player_more_sheet'),
                title: l10n.menuCredits,
                subtitle: track.title,
                artworkUrl: track.artworkUrl,
                headerActions: [
                  IconButton(
                    key: const Key('player_more_sheet_close'),
                    tooltip: l10n.commonClose,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
                children: [
                  if (credits == null)
                    YtmMenuSheetTile(
                      action: PlayerMoreSheetItem(
                        key: const Key('credits_loading'),
                        icon: Icons.hourglass_empty_rounded,
                        label: l10n.menuCreditsLoading,
                        enabled: false,
                        closeOnTap: false,
                      ),
                    )
                  else if (credits.isEmpty)
                    YtmMenuSheetTile(
                      action: PlayerMoreSheetItem(
                        key: const Key('credits_unavailable'),
                        icon: Icons.info_outline_rounded,
                        label: l10n.menuCreditsUnavailable,
                        subtitle: [
                          track.title,
                          if (track.artist.isNotEmpty) track.artist,
                          if (track.album != null && track.album!.isNotEmpty)
                            track.album!,
                        ].join(' • '),
                        enabled: false,
                        closeOnTap: false,
                      ),
                    )
                  else
                    for (var i = 0; i < credits.length; i++)
                      YtmMenuSheetTile(
                        action: PlayerMoreSheetItem(
                          key: Key('credits_row_$i'),
                          icon: Icons.person_outline_rounded,
                          label: credits[i].role.isEmpty
                              ? credits[i].names.join('\n')
                              : credits[i].role,
                          subtitle: credits[i].role.isEmpty
                              ? null
                              : credits[i].names.join('\n'),
                          enabled: false,
                          closeOnTap: false,
                        ),
                      ),
                ],
              );
            },
          );
        },
      );
    } finally {
      _creditsSheetOpen = false;
    }
  }

  Widget _buildTopHeaderBar(
    BuildContext context,
    PlayerQueueState playerState,
    PlayerOverlayController overlay,
    YtmTrack track, {
    required bool isWide,
  }) {
    // The web edition has no video backend, so the toggle would only fail.
    final showMediaToggle =
        !isWide && !isWebRuntime && playerState.canSwitchToVideo;
    final closeButton = SizedBox(
      width: kMinTapTarget,
      height: kMinTapTarget,
      child: IconButton(
        padding: EdgeInsets.zero,
        tooltip: context.l10n.commonClose,
        onPressed: overlay.collapse,
        icon: const Icon(
          Icons.keyboard_arrow_down_rounded,
          size: 30,
          color: Colors.white,
        ),
      ),
    );
    final moreButton = SizedBox(
      width: kMinTapTarget,
      height: kMinTapTarget,
      child: IconButton(
        key: const Key('player_more_btn'),
        padding: EdgeInsets.zero,
        tooltip: context.l10n.playerMoreActions,
        onPressed: () => unawaited(_showPlayerMoreSheet(context, track)),
        icon: Icon(
          Icons.more_vert_rounded,
          size: 24,
          color: Colors.white.withValues(alpha: 0.88),
        ),
      ),
    );
    final showCast = ref.watch(castOfferedProvider);
    const sleepTimerButton = SleepTimerIndicator.button(
      key: Key('player_sleep_timer_btn'),
    );

    if (showMediaToggle) {
      return SizedBox(
        height: PlayerArtworkLayout.artworkHeaderHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              closeButton,
              Expanded(
                child: Center(
                  child: _buildMediaModeToggle(context, playerState),
                ),
              ),
              if (showCast) const CastButton(),
              sleepTimerButton,
              moreButton,
            ],
          ),
        ),
      );
    }

    return SizedBox(
      height: PlayerArtworkLayout.artworkHeaderHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // ハンドルは左右のボタン数に関係なくヘッダー幅の中央に置く
            Center(
              child: Container(
                key: const Key('player_header_drag_handle'),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Row(
              children: [
                closeButton,
                const Spacer(),
                if (showCast) const CastButton(),
                sleepTimerButton,
                moreButton,
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Icon-only Song | Video toggle shown centered in the mobile portrait
  /// top header bar when the current track supports video mode.
  ///
  /// The visible pill is 92x34pt (two 44pt segments inside 2pt side
  /// insets); each segment keeps a 44x44pt tap target. The localized
  /// mode names stay as semantics labels only.
  Widget _buildMediaModeToggle(
    BuildContext context,
    PlayerQueueState playerState,
  ) {
    final l10n = context.l10n;
    final isVideo = _isVideoMediaMode(playerState);
    final controller = ref.read(playerControllerProvider.notifier);

    Widget buildSegment({
      required Key buttonKey,
      required IconData icon,
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      final iconColor = selected
          ? Colors.white
          : Colors.white.withValues(alpha: 0.72);
      return Semantics(
        container: true,
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: buttonKey,
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            // Transparent color so the whole 44pt segment hits, not
            // just the 30pt visible pill inside it.
            child: Container(
              width: kMinTapTarget,
              height: kMinTapTarget,
              color: Colors.transparent,
              child: Center(
                child: AnimatedContainer(
                  duration: AppMotion.fast,
                  curve: AppMotion.standard,
                  width: kMinTapTarget,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? Colors.white.withValues(alpha: 0.24)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: TweenAnimationBuilder<Color?>(
                    duration: AppMotion.fast,
                    curve: AppMotion.standard,
                    tween: ColorTween(end: iconColor),
                    builder: (context, color, child) =>
                        Icon(icon, size: 20, color: color),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      key: const Key('player_media_mode_toggle'),
      width: 92,
      height: kMinTapTarget,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: Center(
              child: IgnorePointer(
                child: Container(
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                buildSegment(
                  buttonKey: const Key('player_media_mode_song_btn'),
                  icon: Icons.headphones_rounded,
                  label: l10n.playerModeSong,
                  selected: !isVideo,
                  onTap: () =>
                      unawaited(controller.setMediaMode(PlayerMediaMode.song)),
                ),
                buildSegment(
                  buttonKey: const Key('player_media_mode_video_btn'),
                  icon: Icons.smart_display_rounded,
                  label: l10n.playerModeVideo,
                  selected: isVideo,
                  onTap: () =>
                      unawaited(controller.setMediaMode(PlayerMediaMode.video)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Single allowed control inside the 16:9 video frame: enters landscape
  /// fullscreen video playback.
  Widget _buildVideoExpandButton(BuildContext context) {
    final label = context.l10n.playerVideoFullscreen;
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        width: kMinTapTarget,
        height: kMinTapTarget,
        child: IconButton(
          key: const Key('player_video_expand_btn'),
          tooltip: label,
          constraints: kMinTapTargetConstraints,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(kMinTapTarget, kMinTapTarget),
          ),
          onPressed: () => unawaited(_openFullscreenVideo()),
          icon: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.52),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: const SizedBox(
              width: 34,
              height: 34,
              child: Icon(
                Icons.fullscreen_rounded,
                size: 20,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVideoFallbackCover(YtmTrack item, Size frameSize) {
    final offlineUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => s.offlineArtworkUrlFor(item.videoId),
      ),
    );
    return FittedBox(
      fit: BoxFit.cover,
      alignment: Alignment.center,
      clipBehavior: Clip.hardEdge,
      child: YtmArtwork(
        artworkUrl: offlineUrl ?? item.artworkUrl,
        size: math.max(frameSize.width, frameSize.height),
        networkSize: 544,
        borderRadius: BorderRadius.zero,
      ),
    );
  }

  /// ダウンロードの開始／キャンセル／削除。タイトル行のボタンと
  /// 歌詞…シートの項目で共有する。
  void _toggleDownload(
    YtmTrack track, {
    required bool isDownloaded,
    required bool isDownloading,
  }) {
    final dl = ref.read(downloadControllerProvider.notifier);
    if (isDownloaded) {
      unawaited(dl.deleteDownload(track.videoId));
    } else if (isDownloading) {
      dl.cancelDownload(track.videoId);
    } else {
      unawaited(dl.downloadTrack(track));
    }
  }

  /// Top-right action row shown during mobile half expansion.
  ///
  /// Order (LTR left -> right, mirrored in RTL):
  /// `[Download] [Like] [Add to playlist] [More (...)]`.
  Widget _buildHalfTopActionRow(
    BuildContext context,
    PlayerQueueState playerState,
    PlayerController controller,
    YtmTrack track,
  ) {
    final actionTrack = playerState.canonicalCurrentTrack ?? track;
    final showPlaylistButton = canEditYtmPlaylists(ref);
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 8),
        child: Row(
          key: const Key('half_top_action_row'),
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPlayerDownloadButton(
              context,
              actionTrack,
              buttonKey: const Key('half_action_download_btn'),
              semanticsKey: const Key('half_action_download_semantics'),
              queuePositionKey: const Key(
                'half_action_download_queue_position',
              ),
            ),
            _buildLikeButton(
              playerState,
              controller,
              actionTrack,
              buttonKey: const Key('half_action_like_btn'),
            ),
            if (showPlaylistButton)
              SizedBox(
                width: kMinTapTarget,
                height: kMinTapTarget,
                child: IconButton(
                  key: const Key('half_action_add_to_playlist_btn'),
                  tooltip: context.l10n.playlistAddTitle,
                  padding: EdgeInsets.zero,
                  constraints: kMinTapTargetConstraints,
                  onPressed: () => unawaited(
                    showAddToPlaylistSheet(context, ref, actionTrack),
                  ),
                  icon: Icon(
                    Icons.playlist_add_rounded,
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
                ),
              ),
            SizedBox(
              width: kMinTapTarget,
              height: kMinTapTarget,
              child: IconButton(
                key: const Key('half_action_more_btn'),
                tooltip: context.l10n.playerMoreActions,
                padding: EdgeInsets.zero,
                constraints: kMinTapTargetConstraints,
                onPressed: () =>
                    unawaited(_showPlayerMoreSheet(context, actionTrack)),
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 24,
                  color: Colors.white.withValues(alpha: 0.88),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayerDownloadButton(
    BuildContext context,
    YtmTrack track, {
    required Key buttonKey,
    Key semanticsKey = const Key('player_download_semantics'),
    Key queuePositionKey = const Key('player_download_queue_position'),
  }) {
    if (isWebRuntime || !track.isPlayable) {
      return const SizedBox.shrink();
    }
    final isDownloaded = ref.watch(
      downloadControllerProvider.select((s) => s.isDownloaded(track.videoId)),
    );
    final task = ref.watch(
      downloadControllerProvider.select((s) => s.taskFor(track.videoId)),
    );
    final waitingPosition = ref.watch(
      downloadControllerProvider.select(
        (s) => s.queueEntryFor(track.videoId)?.waitingPosition,
      ),
    );
    final isDownloading =
        task != null &&
        (task.status == DownloadTaskStatus.queued ||
            task.status == DownloadTaskStatus.downloading);
    final isQueued = task?.status == DownloadTaskStatus.queued;

    final l10n = context.l10n;
    final tooltip = isDownloaded
        ? l10n.menuRemoveDownload
        : isDownloading
        ? '${downloadQueueStatusLabel(l10n, DownloadQueueEntry(task: task, waitingPosition: waitingPosition))}'
              ' · ${l10n.menuCancelDownload}'
        : l10n.playerDownloadOfflineTooltip;

    // ツールチップだけでは iOS の読み上げ名が空になる（実機監査
    // build188）ため、同じ文言を明示的な読み上げラベルにする。内側
    // （ツールチップ・待機順序バッジ）の読み上げは除外して二重にしない。
    return TactileScaleTap(
      pressedScale: 0.88,
      child: SizedBox(
        width: kMinTapTarget,
        height: kMinTapTarget,
        child: Semantics(
          key: semanticsKey,
          button: true,
          label: tooltip,
          excludeSemantics: true,
          onTap: () => _toggleDownload(
            track,
            isDownloaded: isDownloaded,
            isDownloading: isDownloading,
          ),
          child: IconButton(
            key: buttonKey,
            padding: EdgeInsets.zero,
            tooltip: tooltip,
            onPressed: () => _toggleDownload(
              track,
              isDownloaded: isDownloaded,
              isDownloading: isDownloading,
            ),
            icon: isQueued
                ? Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 22,
                        color: Colors.white.withValues(alpha: 0.88),
                      ),
                      if (waitingPosition != null)
                        Positioned(
                          right: -6,
                          top: -6,
                          child: Container(
                            key: queuePositionKey,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF4DA3FF),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '$waitingPosition',
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  )
                : isDownloading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                      value: task.progress > 0.02 ? task.progress : null,
                    ),
                  )
                : Icon(
                    isDownloaded
                        ? Icons.download_done_rounded
                        : Icons.download_rounded,
                    size: 22,
                    color: isDownloaded
                        ? const Color(0xFF4ADE80)
                        : Colors.white.withValues(alpha: 0.88),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildSwipeableArtworkCarousel({
    required PlayerQueueState playerState,
    required double artSize,
    required double borderRadius,
    required bool isWide,
    bool hideCurrentArtwork = false,
    bool isVideoMode = false,
    Size? videoFrameSize,
    bool isFullscreenVideoOpen = false,
  }) {
    final useVideoFrame = isVideoMode && !isWide && videoFrameSize != null;
    final stageHeight = useVideoFrame ? videoFrameSize.height : artSize;
    final queue = playerState.queue;
    if (queue.isEmpty) {
      return SizedBox(height: stageHeight);
    }
    final autoplayOn = ref.watch(autoplayProvider);
    final nextAutoplayTrack =
        autoplayOn &&
            playerState.repeatMode == PlayerRepeatMode.off &&
            !playerState.shuffle &&
            playerState.autoplayTracks.isNotEmpty &&
            playerState.autoplayTracks.first.isPlayable
        ? playerState.autoplayTracks.first
        : null;
    final pageCount = queue.length + (nextAutoplayTrack != null ? 1 : 0);
    final pageController = _obtainArtworkPageController(
      playerState.currentIndex,
      isWide: isWide,
    );
    final controller = ref.read(playerControllerProvider.notifier);

    void commitPage(int targetIndex) {
      if (_isSyncingArtworkPage) return;
      final liveState = ref.read(playerControllerProvider);
      final liveQueue = liveState.queue;
      final canAutoplay =
          ref.read(autoplayProvider) &&
          liveState.repeatMode == PlayerRepeatMode.off &&
          !liveState.shuffle &&
          liveState.autoplayTracks.isNotEmpty &&
          liveState.autoplayTracks.first.isPlayable;
      final maxIndex = liveQueue.length - 1 + (canAutoplay ? 1 : 0);
      if (liveQueue.isEmpty || targetIndex < 0 || targetIndex > maxIndex) {
        _invalidatePendingArtworkCommit();
        final fallbackIndex = math.max(0, liveState.currentIndex);
        _lastSyncedQueueIndex = fallbackIndex;
        if (!_isArtworkPointerDown && liveState.currentIndex >= 0) {
          _syncArtworkPageTo(
            pageController,
            liveState.currentIndex,
            jump: true,
          );
        }
        return;
      }
      final targetTrack = targetIndex < liveQueue.length
          ? liveQueue[targetIndex]
          : liveState.autoplayTracks.first;
      if (_pendingArtworkTargetIndex == targetIndex &&
          _pendingArtworkTargetVideoId == targetTrack.videoId) {
        return;
      }
      if (_pendingArtworkTargetIndex == null &&
          (targetIndex == liveState.currentIndex ||
              targetIndex == _lastSyncedQueueIndex)) {
        return;
      }
      final serial = ++_artworkCommitSerial;
      final startVideoId = liveState.currentTrack?.videoId;
      _lastSyncedQueueIndex = targetIndex;
      _pendingArtworkOriginIndex = liveState.currentIndex;
      _pendingArtworkTargetIndex = targetIndex;
      _pendingArtworkTargetVideoId = targetTrack.videoId;
      final future = targetIndex == liveQueue.length
          ? controller.playAutoplayIndex(0)
          : controller.playQueueIndex(targetIndex);
      final committedPlaybackGen = controller.playbackGeneration;
      unawaited(
        future.whenComplete(() {
          if (!mounted ||
              serial != _artworkCommitSerial ||
              !identical(pageController, _artworkPageController)) {
            return;
          }
          _pendingArtworkOriginIndex = null;
          _pendingArtworkTargetIndex = null;
          _pendingArtworkTargetVideoId = null;
          if (controller.playbackGeneration != committedPlaybackGen) {
            return;
          }
          final settledState = ref.read(playerControllerProvider);
          if (settledState.queue.isEmpty || settledState.currentIndex < 0) {
            return;
          }
          final settledVideoId = settledState.currentTrack?.videoId;
          if (settledVideoId != targetTrack.videoId &&
              settledVideoId != startVideoId) {
            return;
          }
          if (!_isArtworkPointerDown &&
              pageController.hasClients &&
              pageController.page?.round() != settledState.currentIndex) {
            _lastSyncedQueueIndex = settledState.currentIndex;
            _syncArtworkPageTo(pageController, settledState.currentIndex);
          }
        }),
      );
    }

    return SizedBox(
      height: stageHeight,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          _isArtworkPointerDown = true;
        },
        onPointerUp: (_) {
          _isArtworkPointerDown = false;
          if (_isSyncingArtworkPage || !pageController.hasClients) return;
          final settledIndex = pageController.page?.round();
          if (settledIndex != null &&
              (settledIndex != playerState.currentIndex ||
                  _pendingArtworkTargetIndex != null)) {
            commitPage(settledIndex);
          }
        },
        onPointerCancel: (_) {
          _isArtworkPointerDown = false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth != 0) return false;
            if (notification is ScrollEndNotification &&
                !_isArtworkPointerDown &&
                pageController.hasClients) {
              final settledIndex =
                  pageController.page?.round() ?? playerState.currentIndex;
              commitPage(settledIndex);
            }
            return false;
          },
          child: PageView.builder(
            key: const Key('player_artwork_pageview'),
            controller: pageController,
            itemCount: pageCount,
            onPageChanged: (index) {
              if (_isArtworkPointerDown) return;
              commitPage(index);
            },
            itemBuilder: (context, index) {
              final item = index < queue.length
                  ? queue[index]
                  : nextAutoplayTrack!;
              final isCurrent = index == playerState.currentIndex;
              final suppressCurrentArt =
                  isCurrent && (widget.hideActiveArtwork || hideCurrentArtwork);
              return AnimatedBuilder(
                animation: pageController,
                builder: (context, child) {
                  var page = playerState.currentIndex.toDouble();
                  if (pageController.hasClients &&
                      pageController.position.haveDimensions) {
                    page = pageController.page ?? page;
                  }
                  final delta = (page - index).abs().clamp(0.0, 1.0);
                  final scale = 1.0 - (0.08 * delta);
                  final opacity = suppressCurrentArt
                      ? 0.0
                      : (1.0 - (0.35 * delta));
                  return Center(
                    child: Opacity(
                      opacity: opacity,
                      child: Transform.scale(scale: scale, child: child),
                    ),
                  );
                },
                child: useVideoFrame
                    ? SizedBox(
                        key: isCurrent ? const Key('player_video_stage') : null,
                        width: videoFrameSize.width,
                        height: videoFrameSize.height,
                        child: ColoredBox(
                          color: Colors.black,
                          child: isCurrent
                              ? Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    VideoSurfaceView(
                                      key: const Key('player_video_surface'),
                                      active:
                                          !suppressCurrentArt &&
                                          !isFullscreenVideoOpen,
                                      fit: BoxFit.contain,
                                      fallback: _buildVideoFallbackCover(
                                        item,
                                        videoFrameSize,
                                      ),
                                    ),
                                    if (!suppressCurrentArt)
                                      PositionedDirectional(
                                        end: 4,
                                        bottom: 4,
                                        child: _buildVideoExpandButton(context),
                                      ),
                                  ],
                                )
                              : _buildVideoFallbackCover(item, videoFrameSize),
                        ),
                      )
                    : AnimatedScale(
                        scale:
                            (isCurrent &&
                                !widget.hideActiveArtwork &&
                                !hideCurrentArtwork &&
                                !playerState.isPlaying)
                            ? 0.94
                            : 1.0,
                        duration: AppMotion.medium,
                        curve: AppMotion.standard,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(borderRadius),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.48),
                                blurRadius: 28,
                                offset: const Offset(0, 12),
                              ),
                            ],
                          ),
                          child: YtmArtwork(
                            artworkUrl:
                                ref.watch(
                                  downloadControllerProvider.select(
                                    (s) => s.offlineArtworkUrlFor(item.videoId),
                                  ),
                                ) ??
                                item.artworkUrl,
                            size: artSize,
                            // Keep network size bucket fixed across transitions so cache keys stay shared.
                            networkSize: 544,
                            borderRadius: BorderRadius.circular(borderRadius),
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

  Widget _buildTrackTitleRow(
    BuildContext context,
    PlayerQueueState playerState,
    YtmTrack track, {
    required bool centered,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    final showPlaylistButton =
        canEditYtmPlaylists(ref) && track.videoId.isNotEmpty;
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    // 右側ボタン群（ダウンロード／プレイリストに追加／高評価、各 kMinTapTarget）の合計幅。
    // 中央揃えでは左に同じ幅の釣り合い余白を置き、タイトルを中央に保つ。
    // プレイリスト追加が出ない条件では余白もその分狭め、位置関係を保つ。
    final rightButtonsWidth =
        (!isWebRuntime && track.isPlayable ? kMinTapTarget : 0.0) +
        (showPlaylistButton ? kMinTapTarget : 0.0) +
        kMinTapTarget;

    final artistLineStyle = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(fontSize: 15, color: Colors.white.withValues(alpha: 0.70));

    return SmoothContentSwitcher(
      duration: const Duration(milliseconds: 240),
      beginOffset: const Offset(0.05, 0),
      alignment: centered ? Alignment.center : AlignmentDirectional.centerStart,
      child: Row(
        key: ValueKey<String>('${track.videoId}:${track.title}'),
        children: [
          if (centered)
            SizedBox(
              key: const Key('player_title_center_balance'),
              width: rightButtonsWidth,
            ),
          Expanded(
            // アーティスト行の各名前は、行の高さ（約 20）では 44 の
            // タップ領域が取れないため、列に重ねた当たり判定で受ける
            // （レイアウトは変えず、上側は曲名の下部に重ねる）。
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: centered
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AutoScrollText(
                      key: const Key('player_track_title'),
                      text: track.title,
                      textAlign: centered ? TextAlign.center : TextAlign.start,
                      lowPowerMode: lowPowerMode,
                      paused: playerState.status == PlayerPlaybackStatus.paused,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontSize: 22,
                            height: 1.22,
                            letterSpacing: -0.3,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                    ),
                    const SizedBox(height: 5),
                    TrackArtistAlbumLine(
                      track: track,
                      textAlign: centered ? TextAlign.center : TextAlign.start,
                      style: artistLineStyle,
                    ),
                  ],
                ),
                Positioned.fill(
                  child: TrackArtistAlbumHitLayer(
                    track: track,
                    centered: centered,
                    style: artistLineStyle,
                  ),
                ),
              ],
            ),
          ),
          if (!isWebRuntime)
            _buildPlayerDownloadButton(
              context,
              track,
              buttonKey: const Key('player_download_btn'),
            ),
          if (showPlaylistButton)
            SizedBox(
              width: kMinTapTarget,
              height: kMinTapTarget,
              child: IconButton(
                key: const Key('player_add_to_playlist_btn'),
                tooltip: context.l10n.playlistAddTitle,
                padding: EdgeInsets.zero,
                constraints: kMinTapTargetConstraints,
                onPressed: () =>
                    unawaited(showAddToPlaylistSheet(context, ref, track)),
                icon: Icon(
                  Icons.playlist_add_rounded,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
            ),
          _buildMainPlayerLikeButton(playerState, controller, track),
        ],
      ),
    );
  }

  /// Main-player title-row like button with permanently reserved count space
  /// underneath. Kept separate from [_buildLikeButton] so [QueueMiniBar] and
  /// [MiniPlayer] never display a like count.
  Widget _buildMainPlayerLikeButton(
    PlayerQueueState playerState,
    dynamic controller,
    YtmTrack track,
  ) {
    final count = playerState.currentTrackLikeCount;
    final formatted = formatCompactLikeCount(count);
    return SizedBox(
      key: const Key('player_like_slot'),
      width: kMinTapTarget,
      height: _mainPlayerLikeHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: kMinTapTarget,
            child: _buildLikeButton(
              playerState,
              controller,
              track,
              buttonKey: const Key('player_like_btn'),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: _mainPlayerLikeCountHeight,
            child: IgnorePointer(
              child: formatted == null
                  ? const SizedBox.shrink()
                  : Semantics(
                      key: const Key('player_like_count_semantics'),
                      label: context.l10n.playerLikeCount(count!),
                      excludeSemantics: true,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatted,
                            key: const Key('player_like_count'),
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 10.5,
                              height: 1.15,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: Colors.white.withValues(alpha: 0.72),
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
  }

  /// 高評価ボタン。タイトル行と上部ミニバーで共有する。
  Widget _buildLikeButton(
    PlayerQueueState playerState,
    dynamic controller,
    YtmTrack track, {
    Key? buttonKey,
  }) {
    return TactileScaleTap(
      pressedScale: 0.88,
      child: SizedBox(
        width: kMinTapTarget,
        height: kMinTapTarget,
        child: IconButton(
          key: buttonKey,
          padding: EdgeInsets.zero,
          constraints: kMinTapTargetConstraints,
          tooltip: playerState.isCurrentLiked
              ? context.l10n.menuUnlike
              : context.l10n.menuLike,
          onPressed: () => unawaited(controller.toggleLike(track)),
          icon: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: AppMotion.standard,
            transitionBuilder: (child, animation) {
              return FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(
                    begin: 0.72,
                    end: 1.0,
                  ).animate(animation),
                  child: child,
                ),
              );
            },
            child: Icon(
              playerState.isCurrentLiked
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              key: ValueKey<bool>(playerState.isCurrentLiked),
              size: 26,
              color: playerState.isCurrentLiked
                  ? const Color(0xFFFF4D6D)
                  : Colors.white.withValues(alpha: 0.88),
            ),
          ),
        ),
      ),
    );
  }

  void _handleErrorOverlayStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.dismissed &&
        _errorOverlayPhase != _ErrorOverlayPhase.showing &&
        _errorOverlayMounted) {
      setState(() {
        _errorOverlayMounted = false;
        _errorOverlayDragOffset = 0.0;
      });
    }
  }

  void _scheduleErrorOverlaySync({
    required _PlayerErrorKey? key,
    required bool isVisible,
    required String? resolvedText,
  }) {
    _pendingErrorSyncKey = key;
    _pendingErrorSyncVisible = isVisible;
    _pendingErrorSyncText = resolvedText;
    if (_errorOverlaySyncScheduled) return;
    _errorOverlaySyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _errorOverlaySyncScheduled = false;
      if (!mounted) return;
      _reconcileErrorOverlay(
        key: _pendingErrorSyncKey,
        isVisible: _pendingErrorSyncVisible,
        resolvedText: _pendingErrorSyncText,
      );
    });
  }

  void _reconcileErrorOverlay({
    required _PlayerErrorKey? key,
    required bool isVisible,
    required String? resolvedText,
  }) {
    if (key == null) {
      _cancelErrorOverlayTimer();
      _errorOverlayKey = null;
      _errorOverlayPhase = _ErrorOverlayPhase.dismissed;
      _errorOverlayRemainingMs = _errorOverlayDurationMs;
      if (_errorOverlayMounted) {
        _hideErrorOverlay(immediate: widget.overlayProgress < 0.5);
      }
      return;
    }

    if (key != _errorOverlayKey) {
      _cancelErrorOverlayTimer();
      _errorOverlayKey = key;
      _errorOverlayText = resolvedText;
      _errorOverlayRemainingMs = _errorOverlayDurationMs;
      _errorOverlayDragOffset = 0.0;
      if (isVisible) {
        _errorOverlayPhase = _ErrorOverlayPhase.showing;
        _showErrorOverlay();
        _startErrorOverlayTimer();
      } else {
        _errorOverlayPhase = _ErrorOverlayPhase.pending;
        if (_errorOverlayMounted) {
          _hideErrorOverlay(immediate: true);
        }
      }
      return;
    }

    if (resolvedText != null) {
      _errorOverlayText = resolvedText;
    }
    switch (_errorOverlayPhase) {
      case _ErrorOverlayPhase.pending:
        if (isVisible) {
          _errorOverlayPhase = _ErrorOverlayPhase.showing;
          _errorOverlayDragOffset = 0.0;
          _showErrorOverlay();
          _startErrorOverlayTimer();
        }
      case _ErrorOverlayPhase.showing:
        if (!isVisible) {
          _cancelErrorOverlayTimer();
          _errorOverlayPhase = _ErrorOverlayPhase.paused;
          _hideErrorOverlay(immediate: widget.overlayProgress < 0.5);
        }
      case _ErrorOverlayPhase.paused:
        if (isVisible) {
          if (_errorOverlayRemainingMs <= 0) {
            _errorOverlayPhase = _ErrorOverlayPhase.dismissed;
          } else {
            _errorOverlayPhase = _ErrorOverlayPhase.showing;
            _errorOverlayDragOffset = 0.0;
            _showErrorOverlay();
            _startErrorOverlayTimer();
          }
        }
      case _ErrorOverlayPhase.dismissed:
        break;
    }
  }

  void _startErrorOverlayTimer() {
    _cancelErrorOverlayTimer();
    if (_errorOverlayRemainingMs <= 0) {
      _expireErrorOverlay();
      return;
    }
    _errorOverlayTimer = Timer.periodic(
      const Duration(milliseconds: _errorOverlayTickMs),
      (_) {
        if (!mounted || _errorOverlayPhase != _ErrorOverlayPhase.showing) {
          _cancelErrorOverlayTimer();
          return;
        }
        _errorOverlayRemainingMs -= _errorOverlayTickMs;
        if (_errorOverlayRemainingMs <= 0) {
          _expireErrorOverlay();
        }
      },
    );
  }

  void _cancelErrorOverlayTimer() {
    _errorOverlayTimer?.cancel();
    _errorOverlayTimer = null;
  }

  void _expireErrorOverlay() {
    _cancelErrorOverlayTimer();
    _errorOverlayRemainingMs = 0;
    _errorOverlayPhase = _ErrorOverlayPhase.dismissed;
    _hideErrorOverlay();
  }

  void _dismissErrorOverlayByUser() {
    _cancelErrorOverlayTimer();
    _errorOverlayRemainingMs = 0;
    _errorOverlayPhase = _ErrorOverlayPhase.dismissed;
    _hideErrorOverlay();
  }

  void _showErrorOverlay() {
    if (!_errorOverlayMounted) {
      setState(() => _errorOverlayMounted = true);
    }
    unawaited(_errorOverlayController.forward());
  }

  void _hideErrorOverlay({bool immediate = false}) {
    if (!_errorOverlayMounted) return;
    if (immediate) {
      _errorOverlayController.value = 0.0;
      setState(() {
        _errorOverlayMounted = false;
        _errorOverlayDragOffset = 0.0;
      });
      return;
    }
    unawaited(_errorOverlayController.reverse());
  }

  Future<void> _copyDiagnostics() async {
    final presenter = AppMessagePresenter.of(context);
    final message = context.l10n.settingsCopyDiagnosticsDone;
    await Clipboard.setData(ClipboardData(text: DeviceLog.dump()));
    presenter.show(message, severity: AppMessageSeverity.success);
  }

  Widget _buildPlayerErrorOverlay(
    BuildContext context, {
    required EdgeInsets safePadding,
    required bool isWide,
    required Rect? hinge,
    required double opacity,
  }) {
    final text = _errorOverlayText;
    if (!_errorOverlayMounted || text == null || text.isEmpty) {
      return const SizedBox.shrink();
    }
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final useLeftHingePane = isWide && hinge != null;
    final leftPaneWidth = useLeftHingePane
        ? math.max(0.0, hinge.left - safePadding.left)
        : null;
    final maxOverlayWidth = leftPaneWidth != null
        ? math.min(440.0, math.max(0.0, leftPaneWidth - 32.0))
        : 440.0;

    return AnimatedBuilder(
      animation: Listenable.merge([_drawerController, _errorOverlayController]),
      builder: (context, _) {
        final topOffset = playerErrorOverlayTopOffset(
          safePadding.top,
          _drawerController.value,
        );
        final isExiting =
            _errorOverlayPhase != _ErrorOverlayPhase.showing ||
            _errorOverlayController.status == AnimationStatus.reverse ||
            _errorOverlayController.status == AnimationStatus.dismissed;
        final animT =
            (isExiting
                    ? _errorOverlayOutCurve.value
                    : _errorOverlayInCurve.value)
                .clamp(0.0, 1.0);
        final remaining = 1.0 - animT;
        final effectiveOpacity = (opacity * animT).clamp(0.0, 1.0);

        Widget card = Semantics(
          key: const Key('player_error_overlay'),
          container: true,
          liveRegion: !isExiting,
          label: text,
          onLongPress: isExiting ? null : () => unawaited(_copyDiagnostics()),
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            onLongPress: () => unawaited(_copyDiagnostics()),
            onVerticalDragUpdate: (details) {
              if (isExiting) return;
              final next = (_errorOverlayDragOffset + details.delta.dy).clamp(
                -160.0,
                0.0,
              );
              if (next != _errorOverlayDragOffset) {
                setState(() => _errorOverlayDragOffset = next);
              }
            },
            onVerticalDragEnd: (details) {
              if (isExiting) return;
              final velocity = details.primaryVelocity ?? 0.0;
              if (_errorOverlayDragOffset <= -_errorOverlayDismissOffset ||
                  velocity <= -_errorOverlayDismissVelocity) {
                _dismissErrorOverlayByUser();
              } else if (_errorOverlayDragOffset != 0.0) {
                setState(() => _errorOverlayDragOffset = 0.0);
              }
            },
            onVerticalDragCancel: () {
              if (_errorOverlayDragOffset != 0.0 && mounted) {
                setState(() => _errorOverlayDragOffset = 0.0);
              }
            },
            child: AppInlineMessageBanner(
              severity: AppMessageSeverity.error,
              variant: AppGlassMessageVariant.floating,
              lowPowerMode: _effectiveLowPower,
              message: text,
              maxLines: 2,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
          ),
        );

        if (!disableAnimations) {
          final dy = _errorOverlayDragOffset - remaining * (topOffset + 8.0);
          card = Transform.translate(
            offset: Offset(0, dy),
            child: FractionalTranslation(
              translation: Offset(0, -remaining),
              child: card,
            ),
          );
        }

        card = ExcludeSemantics(
          excluding: isExiting,
          child: IgnorePointer(
            ignoring: isExiting,
            child: Opacity(
              opacity: effectiveOpacity,
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: 1.0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxOverlayWidth),
                    child: card,
                  ),
                ),
              ),
            ),
          ),
        );

        return Positioned(
          top: topOffset,
          left: safePadding.left,
          right: useLeftHingePane ? null : safePadding.right,
          width: leftPaneWidth,
          child: card,
        );
      },
    );
  }

  bool _canRequestTrackOnUnison(YtmTrack? track, {LyricsDocument? doc}) {
    if (track == null || !track.isPlayable) return false;
    final id = track.videoId.trim();
    if (id.isEmpty || id.startsWith('demo_') || id.startsWith('sample_')) {
      return false;
    }
    if (doc != null && doc.source == LyricsProviderType.sample) {
      return false;
    }
    return true;
  }

  void _showHiddenLyricsUndoSnackBar({
    required AppMessagePresenter presenter,
    required String message,
    required String undoLabel,
    required HiddenLyricsEntry? entry,
    required bool cancelUnisonVote,
  }) {
    final playerController = ref.read(playerControllerProvider.notifier);
    var undoHandled = false;
    presenter.show(
      message,
      severity: AppMessageSeverity.info,
      actionLabel: entry == null ? null : undoLabel,
      onAction: entry == null
          ? null
          : () {
              if (undoHandled) return;
              undoHandled = true;
              unawaited(
                playerController.unhideAndRestoreLyrics(
                  entry,
                  cancelUnisonVote: cancelUnisonVote,
                ),
              );
            },
    );
  }

  Future<void> _handleUnisonVote({
    required YtmTrack track,
    required int lyricsId,
    required int vote,
    LyricsAttribution? attribution,
  }) async {
    final presenter = AppMessagePresenter.of(context);
    final l10n = context.l10n;
    final communityState = ref.read(unisonCommunityProvider);
    final initialVote = communityState
        .voteStateFor(lyricsId, attribution: attribution)
        .userVote;
    final isCastingDownvote = vote == -1 && initialVote != -1;

    final result = await ref
        .read(unisonCommunityProvider.notifier)
        .toggleVote(lyricsId: lyricsId, vote: vote, attribution: attribution);
    if (!mounted) return;

    if (!result.success || !isCastingDownvote) {
      final severity = !result.success
          ? AppMessageSeverity.error
          : (!result.counted
                ? AppMessageSeverity.warning
                : AppMessageSeverity.success);
      presenter.show(
        l10n.resolveAppMessage(result.message),
        severity: severity,
      );
      return;
    }

    setState(() => _isHidingLyrics = true);
    LyricsHideSwitchResult switchResult;
    try {
      switchResult = await ref
          .read(playerControllerProvider.notifier)
          .switchAfterUnisonDownvote(
            track: track,
            lyricsId: lyricsId,
            submitterDisplayName: attribution?.submitterDisplayName,
          );
    } finally {
      if (mounted) {
        setState(() => _isHidingLyrics = false);
      }
    }
    if (!mounted || switchResult.stale) return;

    final message = switchResult.switchedToUnisonVariant
        ? l10n.playerLyricsUnisonDownvoteSwitched
        : l10n.playerLyricsUnisonDownvoteHidden;
    _showHiddenLyricsUndoSnackBar(
      presenter: presenter,
      message: message,
      undoLabel: l10n.commonUndo,
      entry: switchResult.hiddenEntry,
      cancelUnisonVote: true,
    );
  }

  Future<void> _handleConfirmLocalHide() async {
    if (_isHidingLyrics) return;
    final presenter = AppMessagePresenter.of(context);
    final l10n = context.l10n;
    _disarmLocalHide(closeGuideSnackBar: true);
    setState(() => _isHidingLyrics = true);
    LyricsHideSwitchResult hideResult;
    try {
      hideResult = await ref
          .read(playerControllerProvider.notifier)
          .hideCurrentNonUnisonLyrics();
    } finally {
      if (mounted) {
        setState(() => _isHidingLyrics = false);
      }
    }
    if (!mounted || hideResult.hiddenEntry == null) return;
    _showHiddenLyricsUndoSnackBar(
      presenter: presenter,
      message: l10n.playerLyricsHiddenMessage,
      undoLabel: l10n.commonUndo,
      entry: hideResult.hiddenEntry,
      cancelUnisonVote: false,
    );
  }

  Future<void> _handleUnisonRequestLyrics(YtmTrack track) async {
    final presenter = AppMessagePresenter.of(context);
    final controller = ref.read(playerControllerProvider.notifier);
    final result = await ref
        .read(unisonCommunityProvider.notifier)
        .requestLyrics(
          videoId: track.videoId,
          song: track.title,
          artist: track.artist,
          thumbnailUrl: track.artworkUrl,
        );
    if (!mounted) return;
    final severity = !result.success
        ? AppMessageSeverity.error
        : result.status == UnisonRequestStatus.created
        ? AppMessageSeverity.success
        : AppMessageSeverity.info;
    presenter.show(
      context.l10n.resolveAppMessage(result.message),
      severity: severity,
      actionLabel: result.status == UnisonRequestStatus.alreadyAvailable
          ? context.l10n.playerLyricsRetry
          : null,
      onAction: result.status == UnisonRequestStatus.alreadyAvailable
          ? () => unawaited(controller.retryCurrentLyrics())
          : null,
    );
  }

  Future<void> _showUnisonReportDialog({
    required int lyricsId,
    LyricsAttribution? attribution,
  }) async {
    final presenter = AppMessagePresenter.of(context);
    final draft = await showDialog<_UnisonReportDraft>(
      context: context,
      builder: (_) => const _UnisonReportDialog(),
    );

    if (draft == null || !mounted) return;
    final result = await ref
        .read(unisonCommunityProvider.notifier)
        .reportLyrics(
          lyricsId: lyricsId,
          reason: draft.reason,
          details: draft.details.isEmpty ? null : draft.details,
          attribution: attribution,
        );
    if (!mounted) return;
    presenter.show(
      context.l10n.resolveAppMessage(result.message),
      severity: result.success
          ? AppMessageSeverity.success
          : AppMessageSeverity.error,
    );
  }

  /// キューシートの歌詞ページの中身。配線は従来の歌詞表示と同じで、
  /// 操作系はシートヘッダー（提供元・投票・…）と…シートへ移した。
  Widget _buildLyricsPanel(
    BuildContext context,
    PlayerQueueState playerState,
    LyricsSettingsState settings, {
    double controlsBottomInset = 24.0,
    double extraBottomInset = 0.0,
    bool isViewportSettled = true,
    bool compactText = false,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    final outcome = playerState.lyricsOutcome;
    final positionNotifier = ref.watch(playerPositionNotifierProvider);
    final unisonState = ref.watch(unisonCommunityProvider);
    final currentTrack = playerState.canonicalCurrentTrack;

    final Widget innerChild;
    if (playerState.isLoadingLyrics) {
      innerChild = Padding(
        padding: EdgeInsets.only(bottom: math.max(0.0, extraBottomInset)),
        child: const Center(
          key: ValueKey('lyrics_loading'),
          child: CircularProgressIndicator(),
        ),
      );
    } else if (outcome == null ||
        outcome.document.syncLevel == LyricsSyncLevel.none ||
        outcome.document.lines.isEmpty) {
      final canRequest = _canRequestTrackOnUnison(
        currentTrack,
        doc: outcome?.document,
      );
      final reqState = currentTrack != null
          ? unisonState.requestStateFor(currentTrack.videoId)
          : const UnisonRequestUiState();
      innerChild = Padding(
        padding: EdgeInsets.only(bottom: math.max(0.0, extraBottomInset)),
        child: Center(
          key: const ValueKey('lyrics_empty'),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lyrics_outlined,
                  size: 46,
                  color: Colors.white.withValues(alpha: 0.62),
                ),
                const SizedBox(height: 12),
                Text(
                  context.l10n.playerLyricsNotRegistered,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton.filledTonal(
                      tooltip: context.l10n.playerLyricsSearchAgain,
                      onPressed: () =>
                          unawaited(controller.retryCurrentLyrics()),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                    if (canRequest && currentTrack != null)
                      FilledButton.tonalIcon(
                        key: const Key('lyrics_unison_request_btn'),
                        onPressed:
                            (reqState.isSubmitting || reqState.isRequested)
                            ? null
                            : () => unawaited(
                                _handleUnisonRequestLyrics(currentTrack),
                              ),
                        icon: Icon(
                          reqState.isRequested
                              ? Icons.check_circle_outline_rounded
                              : Icons.add_comment_outlined,
                          size: 18,
                        ),
                        label: Text(
                          reqState.isSubmitting
                              ? context.l10n.lyricsRequestSending
                              : reqState.isRequested
                              ? (reqState.requestCount != null
                                    ? context.l10n.lyricsRequestedCount(
                                        reqState.requestCount!,
                                      )
                                    : context.l10n.lyricsRequested)
                              : context.l10n.lyricsRequestBetterLyrics,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      final doc = outcome.document;
      final unisonLyricsId = doc.source == LyricsProviderType.unison
          ? doc.attribution?.unisonLyricsId
          : null;
      if (unisonLyricsId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(
            ref
                .read(unisonCommunityProvider.notifier)
                .syncVoteSnapshotIfNeeded(unisonLyricsId),
          );
        });
      }
      final voteState = unisonLyricsId != null
          ? unisonState.voteStateFor(
              unisonLyricsId,
              attribution: doc.attribution,
            )
          : null;
      final canRequest = _canRequestTrackOnUnison(currentTrack, doc: doc);
      final reqState = currentTrack != null
          ? unisonState.requestStateFor(currentTrack.videoId)
          : const UnisonRequestUiState();

      final isTvMode = ref.watch(isTvModeProvider);
      final effectiveFontScale = isTvMode
          ? (settings.fontScale * 1.25).clamp(1.0, 1.85)
          : settings.fontScale;
      final showTvUnisonBar =
          isTvMode &&
          (doc.source == LyricsProviderType.unison ||
              doc.attribution?.isUnison == true);

      innerChild = Column(
        key: ValueKey<String>(
          'lyrics_doc_${doc.videoId}_${doc.source.name}_${unisonLyricsId ?? ''}',
        ),
        children: [
          Expanded(
            child: LyricsView(
              document: doc,
              positionMsListenable: positionNotifier,
              offsetMs:
                  settings.effectiveOffsetMsFor(
                    video: playerState.usesVideoLyricsTiming,
                  ) +
                  playerState.activeVideoLyricsOffsetMs,
              showTranslation: settings.showTranslation,
              showTransliteration: settings.showTransliteration,
              lowPowerMode: _effectiveLowPower,
              fontScale: effectiveFontScale,
              mainFontWeight: settings.fontWeight.mainWeight,
              bgFontWeight: settings.fontWeight.backgroundWeight,
              subtextScale: settings.subtextScale,
              romanOnly: settings.effectiveRomanOnly,
              textEffects: settings.textEffects,
              controlsBottomInset: showTvUnisonBar ? 0.0 : controlsBottomInset,
              extraBottomInset: showTvUnisonBar ? 0.0 : extraBottomInset,
              isViewportSettled: isViewportSettled,
              compactText: compactText,
              onSeekToMs: (ms) => unawaited(controller.seekToMs(ms)),
              onRetryFetch: () => unawaited(controller.retryCurrentLyrics()),
              unisonScore: voteState?.score,
              hasUnisonReported: voteState?.hasReported ?? false,
              onUnisonReport: unisonLyricsId == null
                  ? null
                  : () => unawaited(
                      _showUnisonReportDialog(
                        lyricsId: unisonLyricsId,
                        attribution: doc.attribution,
                      ),
                    ),
              canRequestUnisonLyrics: canRequest && currentTrack != null,
              isRequestingUnisonLyrics: reqState.isSubmitting,
              isUnisonLyricsRequested: reqState.isRequested,
              unisonRequestCount: reqState.requestCount,
              onRequestUnisonLyrics: (canRequest && currentTrack != null)
                  ? () => unawaited(_handleUnisonRequestLyrics(currentTrack))
                  : null,
            ),
          ),
          if (showTvUnisonBar)
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                4,
                16,
                MediaQuery.paddingOf(context).bottom + 8,
              ),
              child: TvUnisonAttributionBar(
                source: doc.source,
                attribution: doc.attribution,
                videoId: doc.videoId,
              ),
            ),
        ],
      );
    }

    return SmoothContentSwitcher(
      alignment: Alignment.topCenter,
      child: innerChild,
    );
  }

  /// 歌詞提供元の選択（ヘッダーのサーバーアイコンから開くボトムシート版）。
  /// 自動・各提供元・取得順序設定。歌詞設定シート内では右遷移ページ版を使う。
  Future<void> _showLyricsProviderSelectionSheet(BuildContext context) {
    return showPlayerMoreSheet(
      context,
      title: context.l10n.menuProviderSelection,
      titleOnlyHeader: true,
      itemsBuilder: (sheetContext, sheetRef) {
        final l10n = sheetContext.l10n;
        final playerState = sheetRef.watch(playerControllerProvider);
        final settings = sheetRef.watch(lyricsSettingsProvider);
        final (:doc, :canSwitch) = _lyricsProviderSelectionData(playerState);
        final supported = supportedLyricsProviders();
        return [
          PlayerMoreSheetItem(
            key: const Key('lyrics_settings_provider_auto'),
            icon: Icons.auto_awesome_rounded,
            label: l10n.playerLyricsProviderAuto,
            enabled: canSwitch,
            closeOnTap: false,
            onTap: () => unawaited(_handleSelectLyricsProvider(null)),
          ),
          for (final provider in settings.providerOrder)
            if (supported.contains(provider))
              PlayerMoreSheetItem(
                key: Key('lyrics_settings_provider_${provider.name}'),
                icon: Icons.subtitles_rounded,
                label: provider.displayName,
                trailingText: settings.disabledProviders.contains(provider)
                    ? l10n.playerLyricsProviderOff
                    : null,
                selected: doc?.source == provider,
                enabled: canSwitch,
                closeOnTap: false,
                onTap: () => unawaited(_handleSelectLyricsProvider(provider)),
              ),
          PlayerMoreSheetItem(
            key: const Key('lyrics_settings_provider_order'),
            icon: Icons.tune_rounded,
            label: l10n.playerLyricsProviderOrder,
            onTap: () =>
                showAccountSheet(context, openLyricsProviderOrder: true),
          ),
        ];
      },
    );
  }

  Future<void> _handleSelectLyricsProvider(
    LyricsProviderType? providerType,
  ) async {
    final presenter = AppMessagePresenter.of(context);
    final found = await ref
        .read(playerControllerProvider.notifier)
        .selectLyricsProvider(providerType);
    if (!mounted) return;
    if (providerType != null && !found) {
      presenter.show(
        context.l10n.playerLyricsProviderNotFound(providerType.displayName),
        severity: AppMessageSeverity.info,
      );
    }
  }

  /// 下部の歌詞／キュー／おすすめ。シート内タブと同じ状態を持ち、
  /// 歌詞は全展開、キュー／おすすめは半分（ワイドは全展開）で開く。
  Widget _buildBottomActionBar(PlayerOverlayController overlay) {
    return AnimatedBuilder(
      animation: _drawerController,
      builder: (context, _) {
        final drawerOpen = _drawerController.value > 0.25;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _BottomActionIcon(
              buttonKey: const Key('player_lyrics_toggle_btn'),
              icon: drawerOpen && _drawerTabIndex == _pageLyrics
                  ? Icons.lyrics_rounded
                  : Icons.lyrics_outlined,
              tooltip: context.l10n.playerTabLyrics,
              active: drawerOpen && _drawerTabIndex == _pageLyrics,
              onPressed: () => _selectDrawerTab(_pageLyrics),
            ),
            _BottomActionIcon(
              buttonKey: const Key('player_queue_btn'),
              icon: Icons.queue_music_rounded,
              tooltip: context.l10n.playerTabUpNext,
              active: drawerOpen && _drawerTabIndex == _pageQueue,
              onPressed: () => _selectDrawerTab(_pageQueue),
            ),
            _BottomActionIcon(
              buttonKey: const Key('player_related_btn'),
              icon: Icons.auto_awesome_rounded,
              tooltip: context.l10n.playerTabRelated,
              active: drawerOpen && _drawerTabIndex == _pageRelated,
              onPressed: () => _selectDrawerTab(_pageRelated),
            ),
          ],
        );
      },
    );
  }

  /// ワイド表示のキューシート（peek／full の 2 段階）。
  ///
  /// 歌詞ページではスクリムとガラス背景を出さず、背後のアンビエント
  /// 背景とアートワークがそのまま見える形にする。
  Widget _buildQueueRelatedOverlay(
    BuildContext context, {
    required Size viewportSize,
    required EdgeInsets safePadding,
    required double drawerTravel,
    required bool isWide,
    required bool phoneLandscape,
    required PlayerOverlayController overlay,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required YtmTrack track,
  }) {
    if (!isWide) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: Listenable.merge([_drawerController, _drawerPageController]),
      builder: (context, _) {
        final v = _drawerController.value.clamp(0.0, 1.0);
        if (v <= 0.005) {
          return const SizedBox.shrink();
        }

        final controller = ref.read(playerControllerProvider.notifier);
        // In phone landscape the mini player shares the sheet's header row.
        final fullTop =
            safePadding.top + (phoneLandscape ? 0.0 : QueueMiniBar.height);
        final sheetTop = lerpDouble(viewportSize.height, fullTop, v)!;
        final sheetOffsetY = sheetTop - fullTop;
        final extraBottomInset = sheetOffsetY.clamp(0.0, viewportSize.height);
        final glassFactor = _drawerGlassFactor();
        final scrimAlpha = 0.58 * v * glassFactor;
        final fullMiniOpacity = ((v - 0.45) / 0.55).clamp(0.0, 1.0);

        final fullMiniBar = QueueMiniBar(
          key: const Key('queue_full_mini_bar'),
          track: track,
          isPlaying: playerState.isPlaying,
          isLoading: playerState.isLoadingStream,
          durationMs: playerState.durationMs,
          positionNotifier: ref.watch(playerPositionNotifierProvider),
          likeButton: _buildLikeButton(
            playerState,
            controller,
            track,
            buttonKey: const Key('queue_mini_like_btn'),
          ),
          artwork: _buildAnimatedArtwork(
            keyPrefix: 'drawer_art',
            track: track,
            size: 40,
            borderRadius: BorderRadius.circular(8),
          ),
          swipeKey: const Key('wide_queue_mini_bar_swipe'),
          swipeOffset: _wideQueueSwipe,
          onSwipe: _handleTrackSwipe,
          willChangeTrack: _willTrackSwipeChangeTrack,
          onTap: _closeDrawer,
          onTogglePlayPause: () => unawaited(controller.togglePlayPause()),
          onSeekToMs: (ms) => unawaited(controller.seekToMs(ms)),
          onVerticalDragStart: (_) => _beginDrawerDrag(isWide: true),
          onVerticalDragUpdate: (details) =>
              _updateDrawerDrag(details.delta.dy, drawerTravel, isWide: true),
          onVerticalDragEnd: (details) => _endDrawerDrag(
            details.primaryVelocity ?? 0,
            drawerTravel,
            isWide: true,
          ),
          onVerticalDragCancel: () =>
              _endDrawerDrag(0.0, drawerTravel, isWide: true),
        );

        final handle = Container(
          width: 38,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(2),
          ),
        );
        final headerActions = _buildDrawerHeaderActions(
          context,
          playerState,
          settings,
        );

        // 条件付きの子（ミニバー）の出入りで後続の要素が作り直されると、
        // ドラッグ中のシートのヘッダー GestureDetector が破棄されて
        // ジェスチャーが途切れる。キーで要素を固定する。
        return Stack(
          fit: StackFit.expand,
          children: [
            if (scrimAlpha > 0.003)
              Positioned.fill(
                key: const ValueKey('wide_drawer_scrim'),
                child: GestureDetector(
                  onTap: _closeDrawer,
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: scrimAlpha),
                  ),
                ),
              ),
            if (!phoneLandscape && fullMiniOpacity > 0.01)
              Positioned(
                key: const ValueKey('wide_drawer_full_mini'),
                left: 0,
                right: 0,
                top: safePadding.top,
                height: QueueMiniBar.height,
                child: IgnorePointer(
                  ignoring: fullMiniOpacity < 0.25,
                  child: Opacity(opacity: fullMiniOpacity, child: fullMiniBar),
                ),
              ),
            Positioned(
              key: const ValueKey('wide_drawer_sheet'),
              left: 0,
              right: 0,
              top: fullTop,
              bottom: 0,
              child: Transform.translate(
                offset: Offset(0, sheetOffsetY),
                child: _buildDrawerSheetSurface(
                  surfaceKey: const Key('queue_sheet_container'),
                  settings: settings,
                  glassFactor: glassFactor,
                  tintAlpha: (_effectiveLowPower || v >= 0.95) ? 0.90 : 0.62,
                  borderAlpha: 0.16,
                  enableBlur: v >= 0.48 && v < 0.95 && !_effectiveLowPower,
                  showShadow: true,
                  contentPadding: phoneLandscape
                      ? EdgeInsets.only(
                          left: safePadding.left,
                          right: safePadding.right,
                        )
                      : EdgeInsets.zero,
                  child: Column(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (_) =>
                            _beginDrawerDrag(isWide: true),
                        onVerticalDragUpdate: (details) => _updateDrawerDrag(
                          details.delta.dy,
                          drawerTravel,
                          isWide: true,
                        ),
                        onVerticalDragEnd: (details) => _endDrawerDrag(
                          details.primaryVelocity ?? 0,
                          drawerTravel,
                          isWide: true,
                        ),
                        onVerticalDragCancel: () =>
                            _endDrawerDrag(0.0, drawerTravel, isWide: true),
                        child: phoneLandscape
                            ? SizedBox(
                                height: QueueMiniBar.height,
                                child: Stack(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(child: fullMiniBar),
                                        // Aligns with the mini player above its scrub strip.
                                        Padding(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                end: 12,
                                                bottom:
                                                    QueueMiniBar.scrubHeight,
                                              ),
                                          child: Row(
                                            children: [
                                              _buildDrawerTabs(),
                                              const SizedBox(width: 8),
                                              ...headerActions,
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    PositionedDirectional(
                                      start: 0,
                                      end: 0,
                                      top: 4,
                                      child: IgnorePointer(
                                        child: Center(child: handle),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : SizedBox(
                                height: 68,
                                child: Column(
                                  children: [
                                    const SizedBox(height: 10),
                                    handle,
                                    const SizedBox(height: 6),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Row(
                                          children: [
                                            _buildDrawerTabs(),
                                            const Spacer(),
                                            ...headerActions,
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                      Divider(
                        height: 1,
                        color: Colors.white.withValues(
                          alpha: 0.12 * glassFactor,
                        ),
                      ),
                      Expanded(
                        child: _buildDrawerPageView(
                          context: context,
                          playerState: playerState,
                          settings: settings,
                          safePadding: safePadding,
                          extraBottomInset: extraBottomInset,
                          v: v,
                          compactLyrics: phoneLandscape,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _requestQueueScrollAlign() {
    _pendingQueueScrollAlign = true;
    _queueScrollAlignAttempts = 0;
    _scheduleQueueScrollAlignIfNeeded();
  }

  void _scheduleQueueScrollAlignIfNeeded() {
    if (!_pendingQueueScrollAlign || _queueScrollAlignScheduled || !mounted) {
      return;
    }
    _queueScrollAlignScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queueScrollAlignScheduled = false;
      _runQueueScrollAlignStep();
    });
  }

  RenderSliverMultiBoxAdaptor? _findQueueSliverAdaptor() {
    final root = _queueReorderSliverKey.currentContext?.findRenderObject();
    if (root == null) return null;
    RenderSliverMultiBoxAdaptor? found;
    void visit(RenderObject node) {
      if (found != null) return;
      if (node is RenderSliverMultiBoxAdaptor) {
        found = node;
        return;
      }
      node.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  void _runQueueScrollAlignStep() {
    if (!mounted || !_pendingQueueScrollAlign) return;
    if (_drawerTabIndex != _pageQueue) {
      _pendingQueueScrollAlign = false;
      _queueScrollAlignAttempts = 0;
      return;
    }
    final playerState = ref.read(playerControllerProvider);
    final currentIndex = playerState.currentIndex;
    if (playerState.queue.isEmpty ||
        currentIndex < 0 ||
        currentIndex >= playerState.queue.length) {
      _pendingQueueScrollAlign = false;
      _queueScrollAlignAttempts = 0;
      return;
    }
    if (!_queueScrollController.hasClients) {
      // Keep the flag pending until the queue list mounts and lays out.
      return;
    }
    final pos = _queueScrollController.position;
    if (!pos.hasContentDimensions ||
        !pos.hasViewportDimension ||
        pos.viewportDimension <= 0) {
      return;
    }

    if (currentIndex == 0) {
      if (pos.pixels != pos.minScrollExtent) {
        _queueScrollController.jumpTo(pos.minScrollExtent);
      }
      _pendingQueueScrollAlign = false;
      _queueScrollAlignAttempts = 0;
      return;
    }

    final activeRowRenderObject = _currentQueueRowKey.currentContext
        ?.findRenderObject();
    if (activeRowRenderObject != null && activeRowRenderObject.attached) {
      unawaited(
        pos.ensureVisible(
          activeRowRenderObject,
          alignment: 0.0,
          duration: Duration.zero,
        ),
      );
      _pendingQueueScrollAlign = false;
      _queueScrollAlignAttempts = 0;
      return;
    }

    if (_queueScrollAlignAttempts >= 3) {
      _pendingQueueScrollAlign = false;
      _queueScrollAlignAttempts = 0;
      return;
    }
    _queueScrollAlignAttempts++;

    final adaptor = _findQueueSliverAdaptor();
    final firstChild = adaptor?.firstChild;
    if (firstChild == null ||
        !firstChild.hasSize ||
        firstChild.size.height <= 0) {
      if (pos.pixels != pos.minScrollExtent) {
        _queueScrollController.jumpTo(pos.minScrollExtent);
      }
      _scheduleQueueScrollAlignIfNeeded();
      return;
    }

    final rowHeight = firstChild.size.height;
    final double rawTarget;
    if (_queueScrollAlignAttempts == 1) {
      rawTarget = 6.0 + currentIndex * rowHeight;
    } else {
      final firstIndex = adaptor!.indexOf(firstChild);
      rawTarget = pos.pixels + (currentIndex - firstIndex) * rowHeight;
    }
    final clampedTarget = rawTarget.clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((pos.pixels - clampedTarget).abs() > 0.5) {
      _queueScrollController.jumpTo(clampedTarget);
    }
    _scheduleQueueScrollAlignIfNeeded();
  }

  Widget _buildQueueList(
    BuildContext context,
    PlayerQueueState playerState, {
    required EdgeInsets safePadding,
    double extraBottomInset = 0.0,
  }) {
    final queue = playerState.queue;
    final controller = ref.read(playerControllerProvider.notifier);
    final isTvMode = ref.watch(isTvModeProvider);
    final canClearUpcoming =
        playerState.currentIndex >= 0 &&
        playerState.currentIndex < queue.length - 1;
    final l10n = context.l10n;
    final repeatLabel = switch (playerState.repeatMode) {
      PlayerRepeatMode.off => l10n.playerRepeat,
      PlayerRepeatMode.all => l10n.playerRepeatAll,
      PlayerRepeatMode.one => l10n.playerRepeatOne,
    };

    final quickControls = Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: Row(
        children: [
          _QueueControlPill(
            buttonKey: const Key('queue_shuffle_pill'),
            icon: Icons.shuffle_rounded,
            label: l10n.playerShuffle,
            active: playerState.shuffle,
            onTap: controller.toggleShuffle,
          ),
          const SizedBox(width: 8),
          _QueueControlPill(
            buttonKey: const Key('queue_repeat_pill'),
            icon: playerState.repeatMode == PlayerRepeatMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            label: repeatLabel,
            active: playerState.repeatMode != PlayerRepeatMode.off,
            onTap: controller.cycleRepeatMode,
          ),
          const SizedBox(width: 8),
          _QueueControlPill(
            buttonKey: const Key('queue_clear_upcoming_pill'),
            icon: Icons.playlist_remove_rounded,
            label: l10n.playerClearUpcoming,
            active: false,
            enabled: canClearUpcoming,
            onTap: canClearUpcoming ? controller.clearUpcomingQueue : null,
          ),
        ],
      ),
    );

    if (queue.isEmpty) {
      return Column(
        children: [
          quickControls,
          Expanded(child: Center(child: Text(l10n.playerQueueEmpty))),
        ],
      );
    }
    if (_pendingQueueScrollAlign) {
      _scheduleQueueScrollAlignIfNeeded();
    }
    final autoplayOn = ref.watch(autoplayProvider);
    final autoplayTracks = playerState.autoplayTracks;
    final autoplayNote = !autoplayOn
        ? null
        : playerState.repeatMode != PlayerRepeatMode.off
        ? l10n.playerAutoplayDisabledRepeat
        : playerState.shuffle
        ? l10n.playerAutoplayDisabledShuffle
        : null;

    final itemKeys = <String>[];
    final seenCounts = <String, int>{};
    for (final track in queue) {
      final count = seenCounts[track.videoId] ?? 0;
      seenCounts[track.videoId] = count + 1;
      itemKeys.add('queue_item_${track.videoId}_$count');
    }
    final bottomPadding =
        math.max(24.0, safePadding.bottom + 24.0) + extraBottomInset;

    return Column(
      children: [
        quickControls,
        const Divider(height: 1, color: Colors.white10),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (_pendingQueueScrollAlign &&
                  ((notification is ScrollStartNotification &&
                          notification.dragDetails != null) ||
                      (notification is UserScrollNotification &&
                          notification.direction != ScrollDirection.idle))) {
                _pendingQueueScrollAlign = false;
                _queueScrollAlignAttempts = 0;
              }
              return false;
            },
            child: CustomScrollView(
              key: const Key('queue_custom_scroll_view'),
              controller: _queueScrollController,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.only(top: 6),
                  sliver: SliverReorderableList(
                    key: _queueReorderSliverKey,
                    itemCount: queue.length,
                    onReorderItem: controller.moveQueueItem,
                    proxyDecorator: (child, index, animation) {
                      return AnimatedBuilder(
                        animation: animation,
                        builder: (context, child) {
                          final t = Curves.easeInOut.transform(animation.value);
                          return Material(
                            color: Colors.transparent,
                            elevation: lerpDouble(0, 6, t)!,
                            borderRadius: BorderRadius.circular(14),
                            child: child,
                          );
                        },
                        child: child,
                      );
                    },
                    itemBuilder: (context, index) {
                      final item = queue[index];
                      final isActive = index == playerState.currentIndex;
                      final dragHandle = isTvMode
                          ? null
                          : Semantics(
                              label: l10n.collectionReorder,
                              excludeSemantics: true,
                              child: ReorderableDragStartListener(
                                key: Key('queue_reorder_handle_$index'),
                                index: index,
                                child: SizedBox.square(
                                  dimension: kMinTapTarget,
                                  child: ColoredBox(
                                    color: Colors.transparent,
                                    child: Center(
                                      child: Icon(
                                        Icons.drag_handle_rounded,
                                        size: 22,
                                        color: Colors.white.withValues(
                                          alpha: 0.62,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                      return Material(
                        key: ValueKey<String>(itemKeys[index]),
                        color: Colors.transparent,
                        child: Stack(
                          children: [
                            AnimatedContainer(
                              duration: AppMotion.fast,
                              curve: AppMotion.standard,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isActive
                                    ? Colors.white.withValues(alpha: 0.12)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: YtmTrackTile(
                                track: item,
                                queueContext: queue,
                                openPlayerOnPlay: false,
                                playEpisodesDirectly: true,
                                contentPadding: isTvMode
                                    ? const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      )
                                    : const EdgeInsetsDirectional.fromSTEB(
                                        10,
                                        6,
                                        4,
                                        6,
                                      ),
                                trailingAccessory: dragHandle,
                                onRemoveFromQueue: isActive
                                    ? null
                                    : () => controller.removeFromQueue(
                                        index,
                                        videoId: item.videoId,
                                      ),
                                onTap: () {
                                  unawaited(controller.playQueueIndex(index));
                                  _closeDrawer();
                                },
                              ),
                            ),
                            if (isActive)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: SizedBox.expand(
                                    key: _currentQueueRowKey,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildAutoplayHeader(autoplayOn, autoplayNote),
                ),
                if (autoplayTracks.isNotEmpty)
                  SliverList.builder(
                    itemCount: autoplayTracks.length,
                    itemBuilder: (context, autoIndex) {
                      return Opacity(
                        key: ValueKey<String>('queue_autoplay_item_$autoIndex'),
                        opacity: 0.55,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: YtmTrackTile(
                            track: autoplayTracks[autoIndex],
                            openPlayerOnPlay: false,
                            playEpisodesDirectly: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            onTap: () {
                              unawaited(
                                controller.playAutoplayIndex(autoIndex),
                              );
                              _closeDrawer();
                            },
                          ),
                        ),
                      );
                    },
                  ),
                SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// キューの末尾の「自動再生」スイッチ（公式と同じ位置）。
  Widget _buildAutoplayHeader(bool enabled, String? note) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(18, 14, 10, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.settingsAutoplayTitle,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  note ?? context.l10n.playerAutoplayRelatedNote,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          Switch(
            key: const Key('queue_autoplay_switch'),
            value: enabled,
            onChanged: (v) =>
                unawaited(ref.read(autoplayProvider.notifier).setEnabled(v)),
          ),
        ],
      ),
    );
  }

  Widget _buildRelatedList(
    BuildContext context,
    PlayerQueueState playerState, {
    required EdgeInsets safePadding,
    double extraBottomInset = 0.0,
  }) {
    final relatedShelves = filterExplicitShelves(
      playerState.relatedShelves,
      hideExplicit: ref.watch(hideExplicitProvider),
    );
    final Widget content;
    if (playerState.isLoadingRelated) {
      content = const Center(
        key: ValueKey('related_loading'),
        child: CircularProgressIndicator(),
      );
    } else if (relatedShelves.isEmpty) {
      content = Center(
        key: const ValueKey('related_empty'),
        child: Text(
          context.l10n.playerNoRelated,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
        ),
      );
    } else {
      content = ListView.builder(
        key: ValueKey<String>('related_data_${relatedShelves.length}'),
        padding: EdgeInsets.only(
          bottom: math.max(24.0, safePadding.bottom + 12.0) + extraBottomInset,
        ),
        itemCount: relatedShelves.length,
        itemBuilder: (context, index) {
          return StaggeredFadeSlide(
            index: index.clamp(0, 5),
            beginOffset: const Offset(0, 0.04),
            child: YtmShelfSection(
              shelf: relatedShelves[index],
              openPlayerOnPlay: false,
              onTrackPlayed: _closeDrawer,
              titleOverride: context.l10n.playerRelatedTracks,
            ),
          );
        },
      );
    }

    return SmoothContentSwitcher(
      alignment: Alignment.topCenter,
      child: content,
    );
  }

  Widget _buildScrubBar(
    BuildContext context,
    PlayerQueueState playerState, {
    double timeLabelsOpacity = 1.0,
    double timeLabelsHeightFactor = 1.0,
    double barRadius = 999.0,
    double trackThickness = 5.5,
    bool pointerEnabled = true,
  }) {
    final positionNotifier = ref.watch(playerPositionNotifierProvider);
    final bufferedPositionNotifier = ref.watch(
      playerBufferedPositionNotifierProvider,
    );
    bufferedPositionNotifier.minInterval = BufferedSyncPolicy.intervalFor(
      lowPowerMode: _effectiveLowPower,
    );
    final controller = ref.read(playerControllerProvider.notifier);
    final durationMs = playerState.durationMs;

    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: bufferedPositionNotifier,
        builder: (context, bufferedMs, _) {
          final hasDuration = durationMs > 0;
          final bufferedProgress = hasDuration
              ? scrubRatioForPosition(
                  positionMs: bufferedMs,
                  durationMs: durationMs,
                )
              : 0.0;
          return ValueListenableBuilder<int>(
            valueListenable: positionNotifier,
            builder: (context, posMs, _) {
              final maxMs = hasDuration ? durationMs.toDouble() : 1.0;
              final sliderVal = hasDuration
                  ? (_draggingSliderMs ?? posMs.toDouble()).clamp(0.0, maxMs)
                  : 0.0;
              final displayPosMs = hasDuration
                  ? sliderVal.round()
                  : (posMs < 0 ? 0 : posMs);
              final progress = scrubRatioForPosition(
                positionMs: sliderVal.round(),
                durationMs: durationMs,
              );
              final remainingText = hasDuration
                  ? '-${_formatTimeMs(math.max(0, durationMs - displayPosMs))}'
                  : '0:00';

              final isTvMode = ref.watch(isTvModeProvider);
              return PlayerCapsuleScrubBar(
                key: const Key('player_capsule_scrub_bar'),
                progress: progress,
                bufferedProgress: bufferedProgress,
                isScrubbing: _draggingSliderMs != null,
                enabled: hasDuration && pointerEnabled,
                elapsedText: _formatTimeMs(displayPosMs),
                remainingText: remainingText,
                timeLabelsOpacity: timeLabelsOpacity,
                timeLabelsHeightFactor: timeLabelsHeightFactor,
                barRadius: barRadius,
                trackThickness: trackThickness,
                enableTvFocus: isTvMode,
                onStepSeekMs: hasDuration
                    ? (deltaMs) {
                        final nextMs = (displayPosMs + deltaMs).clamp(
                          0,
                          durationMs,
                        );
                        unawaited(controller.seekToMs(nextMs));
                      }
                    : null,
                onScrubStart: (ratio) {
                  if (!hasDuration) return;
                  _isDraggingScrub = true;
                  setState(
                    () => _draggingSliderMs = scrubSeekMsForRatio(
                      ratio,
                      durationMs,
                    ).toDouble(),
                  );
                },
                onScrubUpdate: (ratio) {
                  if (!hasDuration) return;
                  setState(
                    () => _draggingSliderMs = scrubSeekMsForRatio(
                      ratio,
                      durationMs,
                    ).toDouble(),
                  );
                },
                onScrubEnd: (ratio) {
                  if (!hasDuration) return;
                  final targetMs =
                      _draggingSliderMs?.round() ??
                      scrubSeekMsForRatio(ratio, durationMs);
                  _isDraggingScrub = false;
                  setState(() => _draggingSliderMs = null);
                  unawaited(controller.seekToMs(targetMs));
                },
                onScrubCancel: () {
                  if (_isDraggingScrub) return;
                  if (_draggingSliderMs != null) {
                    setState(() => _draggingSliderMs = null);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildTransportControls(
    BuildContext context,
    PlayerQueueState playerState, {
    bool compact = false,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    final isTvMode = ref.watch(isTvModeProvider);
    return PlayerTransportControls(
      isPlaying: playerState.isPlaying,
      showLoading: playerState.isLoadingStream && !playerState.isPlaying,
      shuffle: playerState.shuffle,
      repeatMode: playerState.repeatMode,
      compact: compact,
      playPauseFocusNode: isTvMode ? _tvPlayPauseFocusNode : null,
      onToggleShuffle: controller.toggleShuffle,
      onSkipPrevious: () => unawaited(controller.skipToPrevious()),
      onTogglePlayPause: () => unawaited(controller.togglePlayPause()),
      onSkipNext: () => unawaited(controller.skipToNext()),
      onCycleRepeatMode: controller.cycleRepeatMode,
    );
  }

  Widget _buildWebVolumeBar(
    BuildContext context,
    PlayerQueueState playerState, {
    required String keyPrefix,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    final volume = (_draggingVolume ?? playerState.volume).clamp(0.0, 1.0);

    return _WebVolumeBar(
      key: Key('${keyPrefix}_web_volume_bar'),
      keyPrefix: keyPrefix,
      volume: volume,
      isDragging: _isDraggingVolume,
      onToggleMute: () {
        unawaited(controller.toggleMute());
      },
      onStepUp: () {
        final latest =
            (_draggingVolume ?? ref.read(playerControllerProvider).volume)
                .clamp(0.0, 1.0);
        unawaited(controller.setVolume((latest + 0.1).clamp(0.0, 1.0)));
      },
      onStepByWheel: (delta) {
        final latest =
            (_draggingVolume ?? ref.read(playerControllerProvider).volume)
                .clamp(0.0, 1.0);
        unawaited(controller.setVolume((latest + delta).clamp(0.0, 1.0)));
      },
      onVolumeStart: (next) {
        final clamped = next.clamp(0.0, 1.0);
        setState(() {
          _isDraggingVolume = true;
          _draggingVolume = clamped;
        });
        unawaited(controller.setVolume(clamped, persist: false));
      },
      onVolumeUpdate: (next) {
        final clamped = next.clamp(0.0, 1.0);
        setState(() => _draggingVolume = clamped);
        unawaited(controller.setVolume(clamped, persist: false));
      },
      onVolumeEnd: (next) {
        final clamped = (next ?? _draggingVolume ?? playerState.volume).clamp(
          0.0,
          1.0,
        );
        setState(() {
          _isDraggingVolume = false;
          _draggingVolume = null;
        });
        unawaited(controller.setVolume(clamped, persist: true));
      },
      onTapCancel: () {
        setState(() {
          _isDraggingVolume = false;
          _draggingVolume = null;
        });
      },
      onVolumeCancel: () {
        final last = _draggingVolume;
        setState(() {
          _isDraggingVolume = false;
          _draggingVolume = null;
        });
        if (last != null) {
          unawaited(controller.setVolume(last, persist: true));
        }
      },
    );
  }
}

/// 再生操作（シャッフル・前へ・再生／一時停止・次へ・リピート）の並び。
///
/// 時間方向の要素として RTL でも LTR 固定し、並びを鏡映しにしない。
class PlayerTransportControls extends StatelessWidget {
  const PlayerTransportControls({
    super.key,
    required this.isPlaying,
    required this.showLoading,
    required this.shuffle,
    required this.repeatMode,
    required this.onToggleShuffle,
    required this.onSkipPrevious,
    required this.onTogglePlayPause,
    required this.onSkipNext,
    required this.onCycleRepeatMode,
    this.compact = false,
    this.playPauseFocusNode,
  });

  final bool isPlaying;
  final bool showLoading;
  final bool shuffle;
  final PlayerRepeatMode repeatMode;
  final bool compact;
  final FocusNode? playPauseFocusNode;
  final VoidCallback onToggleShuffle;
  final VoidCallback onSkipPrevious;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onSkipNext;
  final VoidCallback onCycleRepeatMode;

  @override
  Widget build(BuildContext context) {
    Widget buildPlayPauseSwitcher({
      required double iconSize,
      required double spinnerSize,
      required Color color,
    }) {
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        switchInCurve: AppMotion.standard,
        switchOutCurve: const Threshold(1.0),
        transitionBuilder: (child, animation) {
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.78, end: 1.0).animate(animation),
              child: child,
            ),
          );
        },
        child: showLoading
            ? SizedBox(
                key: const ValueKey('fs_loading'),
                width: spinnerSize,
                height: spinnerSize,
                child: CircularProgressIndicator(
                  strokeWidth: 2.6,
                  color: color,
                ),
              )
            : Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey<bool>(isPlaying),
                size: iconSize,
                color: color,
              ),
      );
    }

    final playSize = compact ? 58.0 : 72.0;
    final playIconSize = compact ? 32.0 : 40.0;
    final skipIconSize = compact ? 30.0 : 38.0;
    const skipButtonSize = 52.0;
    final toggleIconSize = compact ? 20.0 : 24.0;

    // 再生操作は時間方向として固定する（計画・用語集）。RTL でも
    // シャッフル→前へ→再生→次へ→リピートの並びを鏡映しにしない。
    // アイコン自体も matchTextDirection が無効で反転しない
    // （ウィジェットテストで並びと合わせて固定）。
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _FrostedTransportToggleButton(
            tooltip: context.l10n.playerShuffle,
            icon: Icons.shuffle_rounded,
            iconSize: toggleIconSize,
            active: shuffle,
            onPressed: onToggleShuffle,
          ),
          SizedBox(
            width: skipButtonSize,
            height: skipButtonSize,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: context.l10n.commonPrevious,
              onPressed: onSkipPrevious,
              icon: Icon(
                Icons.skip_previous_rounded,
                size: skipIconSize,
                color: Colors.white,
              ),
            ),
          ),
          TactileScaleTap(
            pressedScale: 0.92,
            child: SizedBox(
              width: playSize,
              height: playSize,
              // 読み上げは状態に応じた 1 つのラベルにまとめる
              // （アイコン・スピナー側には読み上げが無い）
              child: Semantics(
                key: const Key('player_play_pause_semantics'),
                button: true,
                label: showLoading
                    ? context.l10n.menuLoading
                    : isPlaying
                    ? context.l10n.commonPause
                    : context.l10n.commonPlay,
                child: FilledButton(
                  focusNode: playPauseFocusNode,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    padding: EdgeInsets.zero,
                    shape: const CircleBorder(),
                  ),
                  onPressed: onTogglePlayPause,
                  child: buildPlayPauseSwitcher(
                    iconSize: playIconSize,
                    spinnerSize: compact ? 22 : 26,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: skipButtonSize,
            height: skipButtonSize,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: context.l10n.commonNext,
              onPressed: onSkipNext,
              icon: Icon(
                Icons.skip_next_rounded,
                size: skipIconSize,
                color: Colors.white,
              ),
            ),
          ),
          _FrostedTransportToggleButton(
            tooltip: _repeatModeTooltip(context.l10n, repeatMode),
            icon: repeatMode == PlayerRepeatMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            iconSize: toggleIconSize,
            active: repeatMode != PlayerRepeatMode.off,
            onPressed: onCycleRepeatMode,
          ),
        ],
      ),
    );
  }
}

class _FrostedTransportToggleButton extends StatelessWidget {
  const _FrostedTransportToggleButton({
    required this.tooltip,
    required this.icon,
    required this.iconSize,
    required this.active,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final double iconSize;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TactileScaleTap(
      pressedScale: 0.90,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              tooltip: tooltip,
              onPressed: onPressed,
              icon: Icon(
                icon,
                size: iconSize,
                color: active
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.55),
              ),
            ),
            Positioned(
              bottom: 3,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: active ? 1.0 : 0.0,
                  duration: AppMotion.fast,
                  curve: AppMotion.standard,
                  child: AnimatedScale(
                    scale: active ? 1.0 : 0.4,
                    duration: AppMotion.fast,
                    curve: AppMotion.standard,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: SizedBox(width: 4, height: 4),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// カプセル型シークバー。塗りと再生時間表示は時間方向として
/// RTL でも左が先頭のまま固定する（配置はウィジェットテストで固定）。
class PlayerCapsuleScrubBar extends StatelessWidget {
  const PlayerCapsuleScrubBar({
    super.key,
    required this.progress,
    this.bufferedProgress = 0.0,
    required this.isScrubbing,
    required this.enabled,
    required this.elapsedText,
    required this.remainingText,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
    required this.onScrubCancel,
    this.timeLabelsOpacity = 1.0,
    this.timeLabelsHeightFactor = 1.0,
    this.barRadius = 999.0,
    this.trackThickness = 5.5,
    this.enableTvFocus = false,
    this.onStepSeekMs,
  });

  final double progress;
  final double bufferedProgress;
  final bool isScrubbing;
  final bool enabled;
  final String elapsedText;
  final String remainingText;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double> onScrubEnd;
  final VoidCallback onScrubCancel;
  final double timeLabelsOpacity;
  final double timeLabelsHeightFactor;
  final double barRadius;

  /// 通常時のトラックの太さ（全展開では 3 まで細くなる）。
  final double trackThickness;

  /// Google TV の D-pad フォーカスと左右 ±10 秒シークを有効にするか。
  final bool enableTvFocus;

  /// TV 左右キー押下時の相対シーク量（ミリ秒、常に左＝戻る・右＝進む）。
  final ValueChanged<int>? onStepSeekMs;

  static const int _tvStepSeekMs = 10000;

  @override
  Widget build(BuildContext context) {
    final trackHeight = isScrubbing ? trackThickness * 1.8 : trackThickness;
    final labelStyle = TextStyle(
      fontSize: 11.5,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: Colors.white.withValues(alpha: isScrubbing ? 0.92 : 0.70),
    );
    final resolvedRadius = BorderRadius.circular(barRadius);
    final clampedProgress = progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0;
    final clampedBuffered = bufferedProgress.isFinite
        ? bufferedProgress.clamp(0.0, 1.0)
        : 0.0;

    Widget buildTrackBar() {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final gesture = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled
                ? (d) => onScrubStart(
                    scrubRatioForLocalX(
                      localX: d.localPosition.dx,
                      width: width,
                    ),
                  )
                : null,
            onTapUp: enabled
                ? (d) => onScrubEnd(
                    scrubRatioForLocalX(
                      localX: d.localPosition.dx,
                      width: width,
                    ),
                  )
                : null,
            onTapCancel: enabled ? onScrubCancel : null,
            onHorizontalDragStart: enabled
                ? (d) => onScrubStart(
                    scrubRatioForLocalX(
                      localX: d.localPosition.dx,
                      width: width,
                    ),
                  )
                : null,
            onHorizontalDragUpdate: enabled
                ? (d) => onScrubUpdate(
                    scrubRatioForLocalX(
                      localX: d.localPosition.dx,
                      width: width,
                    ),
                  )
                : null,
            onHorizontalDragEnd: enabled ? (_) => onScrubEnd(progress) : null,
            onHorizontalDragCancel: enabled ? onScrubCancel : null,
            child: SizedBox(
              height: 28,
              child: Center(
                child: ClipRRect(
                  borderRadius: resolvedRadius,
                  child: AnimatedContainer(
                    duration: AppMotion.fast,
                    curve: AppMotion.standard,
                    height: trackHeight,
                    width: double.infinity,
                    color: Colors.white.withValues(
                      alpha: isScrubbing ? 0.28 : 0.20,
                    ),
                    // シークバーは時間方向として固定する（RTL でも左が先頭）。
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (clampedBuffered > 0)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              key: const Key('player_scrub_buffered_bar'),
                              widthFactor: clampedBuffered,
                              heightFactor: 1.0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(
                                    alpha: isScrubbing ? 0.32 : 0.28,
                                  ),
                                  borderRadius: resolvedRadius,
                                ),
                              ),
                            ),
                          ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            key: const Key('player_scrub_progress_bar'),
                            widthFactor: clampedProgress,
                            heightFactor: 1.0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(
                                  alpha: isScrubbing ? 1.0 : 0.88,
                                ),
                                borderRadius: resolvedRadius,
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
          if (!enableTvFocus || !enabled) return gesture;
          return TvFocusSurface(
            ownsFocus: true,
            borderRadius: resolvedRadius,
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              // Time direction is always LTR even in RTL locales:
              // Left = rewind 10s, Right = forward 10s.
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                onStepSeekMs?.call(-_tvStepSeekMs);
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                onStepSeekMs?.call(_tvStepSeekMs);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: gesture,
          );
        },
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        buildTrackBar(),
        ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: timeLabelsHeightFactor.clamp(0.0, 1.0),
            child: Opacity(
              opacity: timeLabelsOpacity.clamp(0.0, 1.0),
              // 再生時間は時間方向として固定する（経過が左、残りが右）。
              // mm:ss はラテン数字・LTR のまま（用語集の決め）。
              // Text 個別ではなく Row ごと LTR にしないと、RTL では
              // Row の配置自体が反転して経過と残りが入れ替わる。
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(elapsedText, style: labelStyle),
                    Text(remainingText, style: labelStyle),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Web 版専用のカプセル型音量バー（ドラッグ・タップ・ミュート切替・マウスホイール対応）。
class _WebVolumeBar extends StatelessWidget {
  const _WebVolumeBar({
    super.key,
    required this.keyPrefix,
    required this.volume,
    required this.isDragging,
    required this.onToggleMute,
    required this.onStepUp,
    required this.onStepByWheel,
    required this.onVolumeStart,
    required this.onVolumeUpdate,
    required this.onVolumeEnd,
    required this.onTapCancel,
    required this.onVolumeCancel,
  });

  final String keyPrefix;
  final double volume;
  final bool isDragging;
  final VoidCallback onToggleMute;
  final VoidCallback onStepUp;
  final ValueChanged<double> onStepByWheel;
  final ValueChanged<double> onVolumeStart;
  final ValueChanged<double> onVolumeUpdate;
  final ValueChanged<double?> onVolumeEnd;
  final VoidCallback onTapCancel;
  final VoidCallback onVolumeCancel;

  double _ratioFromDx(double dx, double width) {
    if (width <= 0) return 0.0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final isMuted = volume <= 0.001;
    final trackHeight = isDragging ? 9.0 : 5.5;
    final percent = (volume * 100).round();
    final increasedPercent = ((volume + 0.05).clamp(0.0, 1.0) * 100).round();
    final decreasedPercent = ((volume - 0.05).clamp(0.0, 1.0) * 100).round();

    // 音量バーは再生操作として時間方向に固定し、RTL でも反転しない。
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
            GestureBinding.instance.pointerSignalResolver.register(event, (
              PointerSignalEvent resolved,
            ) {
              if (resolved is PointerScrollEvent) {
                onStepByWheel(resolved.scrollDelta.dy < 0 ? 0.05 : -0.05);
              }
            });
          }
        },
        child: Row(
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: IconButton(
                key: Key('${keyPrefix}_volume_mute_btn'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                tooltip: isMuted
                    ? context.l10n.playerUnmute
                    : context.l10n.playerMute,
                onPressed: onToggleMute,
                icon: Icon(
                  isMuted
                      ? Icons.volume_off_rounded
                      : Icons.volume_down_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: isMuted ? 0.92 : 0.68),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                slider: true,
                label: context.l10n.playerVolume,
                value: formatLocalePercent(
                  context.l10n.localeName,
                  percent / 100,
                ),
                increasedValue: formatLocalePercent(
                  context.l10n.localeName,
                  increasedPercent / 100,
                ),
                decreasedValue: formatLocalePercent(
                  context.l10n.localeName,
                  decreasedPercent / 100,
                ),
                onIncrease: () => onStepByWheel(0.05),
                onDecrease: () => onStepByWheel(-0.05),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      return GestureDetector(
                        key: Key('${keyPrefix}_volume_slider'),
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => onVolumeStart(
                          _ratioFromDx(d.localPosition.dx, width),
                        ),
                        onTapUp: (d) => onVolumeEnd(
                          _ratioFromDx(d.localPosition.dx, width),
                        ),
                        onTapCancel: onTapCancel,
                        onHorizontalDragStart: (d) => onVolumeStart(
                          _ratioFromDx(d.localPosition.dx, width),
                        ),
                        onHorizontalDragUpdate: (d) => onVolumeUpdate(
                          _ratioFromDx(d.localPosition.dx, width),
                        ),
                        onHorizontalDragEnd: (_) => onVolumeEnd(null),
                        onHorizontalDragCancel: onVolumeCancel,
                        child: SizedBox(
                          height: 28,
                          child: Center(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: AnimatedContainer(
                                duration: AppMotion.fast,
                                curve: AppMotion.standard,
                                height: trackHeight,
                                width: double.infinity,
                                color: Colors.white.withValues(
                                  alpha: isDragging ? 0.28 : 0.20,
                                ),
                                // 音量バーも再生操作として固定する（左が小さい側）。
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: volume.clamp(0.0, 1.0),
                                    heightFactor: 1.0,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: isDragging ? 1.0 : 0.88,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 28,
              height: 28,
              child: IconButton(
                key: Key('${keyPrefix}_volume_up_btn'),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                tooltip: context.l10n.playerVolumeUp,
                onPressed: onStepUp,
                icon: Icon(
                  Icons.volume_up_rounded,
                  size: 18,
                  color: Colors.white.withValues(
                    alpha: volume >= 0.99 ? 0.92 : 0.68,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QueueControlPill extends StatelessWidget {
  const _QueueControlPill({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.active,
    this.enabled = true,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final bool active;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isLiquid = AppGlass.isLiquidGlass;
    final bgColor = active
        ? Colors.white
        : Colors.white.withValues(
            alpha: enabled ? (isLiquid ? 0.14 : 0.10) : 0.05,
          );
    final fgColor = active
        ? Colors.black
        : Colors.white.withValues(alpha: enabled ? 0.90 : 0.34);

    return Expanded(
      child: TactileScaleTap(
        pressedScale: 0.95,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          decoration: BoxDecoration(
            color: bgColor,
            gradient: (!active && isLiquid && enabled)
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: 0.22),
                      Colors.white.withValues(alpha: 0.07),
                    ],
                  )
                : null,
            borderRadius: BorderRadius.circular(14),
            border: isLiquid
                ? Border.all(
                    color: active
                        ? Colors.white
                        : Colors.white.withValues(alpha: enabled ? 0.24 : 0.10),
                  )
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: buttonKey,
              borderRadius: BorderRadius.circular(14),
              onTap: enabled ? onTap : null,
              child: SizedBox(
                height: 44,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 17, color: fgColor),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: fgColor,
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

class _BottomActionIcon extends StatelessWidget {
  const _BottomActionIcon({
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onPressed,
  });

  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onPressed;

  /// 見た目のピルの大きさ。タップ領域は高さ [kMinTapTarget] へ広げる。
  static const double _pillWidth = 46;
  static const double _pillHeight = 36;

  @override
  Widget build(BuildContext context) {
    // タップ領域（46×44）を受け持つボタン。ピルの見た目は下に敷き、
    // ボタン自身の押下表示は出さない（押下はピルの縮みで見せる）。
    final button = IconButton(
      key: buttonKey,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: _pillWidth,
        height: kMinTapTarget,
      ),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        overlayColor: Colors.transparent,
      ),
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 26,
        color: active ? Colors.white : Colors.white.withValues(alpha: 0.62),
      ),
    );

    final Widget pill;
    if (AppGlass.isLiquidGlass) {
      pill = SizedBox(
        width: _pillWidth,
        height: _pillHeight,
        child: LiquidGlassPill(
          selected: active,
          borderRadius: BorderRadius.circular(12),
          tintColor: active
              ? Colors.white.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.06),
          child: const SizedBox.expand(),
        ),
      );
    } else {
      pill = AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.standard,
        width: _pillWidth,
        height: _pillHeight,
        decoration: BoxDecoration(
          color: active
              ? Colors.white.withValues(alpha: 0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
      );
    }

    return TactileScaleTap(
      pressedScale: 0.90,
      child: SizedBox(
        width: _pillWidth,
        height: kMinTapTarget,
        child: Stack(
          alignment: Alignment.center,
          children: [
            IgnorePointer(child: pill),
            button,
          ],
        ),
      ),
    );
  }
}

class _UnisonReportDraft {
  const _UnisonReportDraft({required this.reason, required this.details});

  final UnisonReportReason reason;
  final String details;
}

class _UnisonReportDialog extends StatefulWidget {
  const _UnisonReportDialog();

  @override
  State<_UnisonReportDialog> createState() => _UnisonReportDialogState();
}

class _UnisonReportDialogState extends State<_UnisonReportDialog> {
  UnisonReportReason _selectedReason = UnisonReportReason.badSync;
  final TextEditingController _detailsController = TextEditingController();

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(context.l10n.unisonReportDialogTitle),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final reason in UnisonReportReason.values)
                  ChoiceChip(
                    label: Text(_unisonReportReasonLabel(context.l10n, reason)),
                    selected: _selectedReason == reason,
                    onSelected: (selected) {
                      if (!selected) return;
                      setState(() => _selectedReason = reason);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('unison_report_details_field'),
              controller: _detailsController,
              maxLines: 3,
              maxLength: 500,
              decoration: InputDecoration(
                hintText: context.l10n.unisonReportDetailsHint,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('unison_report_submit_btn'),
          style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.of(context).pop(
            _UnisonReportDraft(
              reason: _selectedReason,
              details: _detailsController.text.trim(),
            ),
          ),
          child: Text(context.l10n.unisonReportSubmit),
        ),
      ],
    );
  }
}

/// 提供元選択で使う表示対象と切替可否（ボトムシート版と右遷移ページ版で共有）。
({LyricsDocument? doc, bool canSwitch}) _lyricsProviderSelectionData(
  PlayerQueueState playerState,
) {
  final outcome = playerState.lyricsOutcome;
  final doc =
      (playerState.isLoadingLyrics ||
          outcome == null ||
          outcome.document.syncLevel == LyricsSyncLevel.none ||
          outcome.document.lines.isEmpty)
      ? null
      : outcome.document;
  final target = playerState.currentTrack;
  final canSwitch =
      doc != null &&
      !playerState.isLoadingLyrics &&
      doc.source != LyricsProviderType.sample &&
      (target?.isPlayable ?? false);
  return (doc: doc, canSwitch: canSwitch);
}

/// 歌詞設定シートの中身。シート内の画面送りはネストした Navigator で
/// 右へスライドし、左端スワイプで戻れる（設定画面と同じ方式）。
class _LyricsSettingsSheet extends StatefulWidget {
  const _LyricsSettingsSheet({required this.onSelectProvider});

  final Future<void> Function(LyricsProviderType? providerType)
  onSelectProvider;

  @override
  State<_LyricsSettingsSheet> createState() => _LyricsSettingsSheetState();
}

class _LyricsSettingsSheetState extends State<_LyricsSettingsSheet> {
  final GlobalKey<NavigatorState> _nestedKey = GlobalKey<NavigatorState>(
    debugLabel: 'lyrics_settings_sheet_nav',
  );

  @override
  Widget build(BuildContext context) {
    // Android の戻る操作: 中のページが 2 段目以降なら 1 段戻り、
    // 最初のページならシートを閉じる（アカウントシートと同じ）。
    return NavigatorPopHandler(
      onPopWithResult: (_) => _nestedKey.currentState?.maybePop(),
      child: Navigator(
        key: _nestedKey,
        onGenerateInitialRoutes: (navigator, initialRoute) => [
          sheetPageRoute(
            (_) => _LyricsSettingsRootPage(
              onSelectProvider: widget.onSelectProvider,
            ),
          ),
        ],
      ),
    );
  }
}

/// 歌詞設定シートの先頭ページ。共通項目は設定画面の [LyricsSettingsPage]
/// をそのまま使い、曲別項目（提供元選択・この曲のオフセット・取得情報）
/// だけを先頭に足す。曲別オフセットの置き先はここに一本化する
/// （全体オフセットは共通項目側）。
class _LyricsSettingsRootPage extends ConsumerWidget {
  const _LyricsSettingsRootPage({required this.onSelectProvider});

  final Future<void> Function(LyricsProviderType? providerType)
  onSelectProvider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    final playerState = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final outcome = playerState.lyricsOutcome;
    final isVideoTiming = playerState.usesVideoLyricsTiming;
    final showTimingMode = playerState.hasSeparateVideoLyricsTiming;
    final trackOffsetMs = settings.trackOffsetMsFor(video: isVideoTiming);
    final effectiveOffsetMs = settings.effectiveOffsetMsFor(
      video: isVideoTiming,
    );
    String signed(int ms) => isolateOffsetText(context, formatSignedOffset(ms));

    return LyricsSettingsPage(
      isRoot: true,
      title: l10n.menuLyricsSettings,
      pageKey: const Key('lyrics_settings_sheet_page'),
      rootCloseButtonKey: const Key('lyrics_settings_close_btn'),
      leadingChildren: [
        SettingsGroup(
          header: l10n.playerLyricsTrackSection,
          children: [
            SettingsTile(
              key: const Key('lyrics_settings_provider_selection'),
              leadingIcon: Icons.dns_rounded,
              title: l10n.menuProviderSelection,
              subtitle: outcome == null
                  ? l10n.playerLyricsSourceNone
                  : outcome.document.source.displayName,
              showChevron: true,
              onTap: () => pushSheetPage(
                context,
                (_) => _LyricsProviderSelectionPage(
                  onSelectProvider: onSelectProvider,
                ),
              ),
            ),
            LyricsOffsetControl(
              keyPrefix: 'lyrics_offset',
              title: l10n.playerLyricsTrackOffsetTitle,
              modeLabel: showTimingMode
                  ? (isVideoTiming
                        ? l10n.playerLyricsOffsetModeVideo
                        : l10n.playerLyricsOffsetModeSong)
                  : null,
              modeIcon: showTimingMode
                  ? (isVideoTiming
                        ? Icons.smart_display_rounded
                        : Icons.headphones_rounded)
                  : null,
              valueMs: trackOffsetMs,
              sliderMinMs: LyricsSettingsState.minTrackOffsetSliderMs,
              sliderMaxMs: LyricsSettingsState.maxTrackOffsetSliderMs,
              minMs: LyricsSettingsState.minTrackOffsetMs,
              maxMs: LyricsSettingsState.maxTrackOffsetMs,
              onChanged: (ms) => unawaited(
                isVideoTiming
                    ? notifier.setVideoOffsetMs(ms)
                    : notifier.setOffsetMs(ms),
              ),
              onAdjust: (delta) => unawaited(
                isVideoTiming
                    ? notifier.adjustVideoOffsetMs(delta)
                    : notifier.adjustOffsetMs(delta),
              ),
              onReset: () => unawaited(
                isVideoTiming
                    ? notifier.resetVideoOffsetMs()
                    : notifier.resetOffsetMs(),
              ),
              summary: settings.globalOffsetMs == 0
                  ? null
                  : (isVideoTiming
                        ? l10n.playerLyricsVideoOffsetSummary(
                            signed(settings.globalOffsetMs),
                            signed(trackOffsetMs),
                            signed(effectiveOffsetMs),
                          )
                        : l10n.playerLyricsOffsetSummary(
                            signed(settings.globalOffsetMs),
                            signed(trackOffsetMs),
                            signed(effectiveOffsetMs),
                          )),
            ),
            if (outcome != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.playerLyricsSourceDetail(
                              outcome.document.source.displayName,
                              _lyricsSyncLabel(
                                l10n,
                                outcome.document.syncLevel,
                              ),
                            ),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.playerLyricsRetry,
                          onPressed: playerState.isLoadingLyrics
                              ? null
                              : () =>
                                    unawaited(controller.retryCurrentLyrics()),
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        Text(
                          outcome.fromCache
                              ? l10n.playerLyricsFromCache
                              : l10n.playerLyricsFromOnline,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: surface.fg(0.66),
                          ),
                        ),
                        Text(
                          !outcome.document.hasEmbeddedTranslations
                              ? l10n.playerLyricsEmbeddedTranslationNone
                              : outcome
                                    .document
                                    .availableTranslationLanguages
                                    .isNotEmpty
                              ? l10n.playerLyricsEmbeddedTranslationLanguages(
                                  outcome.document.availableTranslationLanguages
                                      .join(', '),
                                )
                              : l10n.playerLyricsEmbeddedTranslationAvailable,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: surface.fg(0.66),
                          ),
                        ),
                        if (outcome.document.confidence case final conf?
                            when conf.trim().isNotEmpty)
                          Text(
                            l10n.playerLyricsConfidence(conf.trim()),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: surface.fg(0.66),
                            ),
                          ),
                      ],
                    ),
                    if (outcome.attemptedProviders.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        l10n.playerLyricsAttemptedProviders(
                          outcome.attemptedProviders.join(' → '),
                        ),
                        style: TextStyle(fontSize: 11, color: surface.fg(0.54)),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 歌詞提供元の選択ページ（歌詞設定シート内の右遷移）。
/// 開いたまま切り替えられ、取得順序へも右遷移する。
class _LyricsProviderSelectionPage extends ConsumerWidget {
  const _LyricsProviderSelectionPage({required this.onSelectProvider});

  final Future<void> Function(LyricsProviderType? providerType)
  onSelectProvider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    final playerState = ref.watch(playerControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final (:doc, :canSwitch) = _lyricsProviderSelectionData(playerState);
    final supported = supportedLyricsProviders();

    Widget tile(Widget child) =>
        canSwitch ? child : Opacity(opacity: 0.45, child: child);

    return SheetPage(
      pageKey: const Key('lyrics_provider_selection_page'),
      title: l10n.menuProviderSelection,
      children: [
        SettingsGroup(
          children: [
            tile(
              SettingsTile(
                key: const Key('lyrics_settings_provider_auto'),
                leadingIcon: Icons.auto_awesome_rounded,
                title: l10n.playerLyricsProviderAuto,
                onTap: canSwitch
                    ? () => unawaited(onSelectProvider(null))
                    : null,
              ),
            ),
            for (final provider in settings.providerOrder)
              if (supported.contains(provider))
                tile(
                  SettingsTile(
                    key: Key('lyrics_settings_provider_${provider.name}'),
                    leadingIcon: Icons.subtitles_rounded,
                    title: provider.displayName,
                    trailingText: settings.disabledProviders.contains(provider)
                        ? l10n.playerLyricsProviderOff
                        : null,
                    trailing: doc?.source == provider
                        ? Icon(
                            Icons.check_rounded,
                            size: 22,
                            color: surface.accent,
                          )
                        : null,
                    onTap: canSwitch
                        ? () => unawaited(onSelectProvider(provider))
                        : null,
                  ),
                ),
            SettingsTile(
              key: const Key('lyrics_settings_provider_order'),
              leadingIcon: Icons.format_list_numbered_rounded,
              title: l10n.playerLyricsProviderOrder,
              showChevron: true,
              onTap: () => pushSheetPage(
                context,
                (_) => const LyricsProviderOrderPage(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _repeatModeTooltip(AppLocalizations l10n, PlayerRepeatMode mode) {
  return switch (mode) {
    PlayerRepeatMode.off => l10n.playerRepeatOff,
    PlayerRepeatMode.all => l10n.playerRepeatAll,
    PlayerRepeatMode.one => l10n.playerRepeatOne,
  };
}

String _lyricsSyncLabel(AppLocalizations l10n, LyricsSyncLevel level) {
  return switch (level) {
    LyricsSyncLevel.syllable => l10n.lyricsSyncSyllable,
    LyricsSyncLevel.line => l10n.lyricsSyncLine,
    LyricsSyncLevel.plain => l10n.lyricsSyncPlain,
    LyricsSyncLevel.instrumental => l10n.lyricsSyncInstrumental,
    LyricsSyncLevel.none => l10n.lyricsSyncNone,
  };
}

String _unisonReportReasonLabel(
  AppLocalizations l10n,
  UnisonReportReason reason,
) {
  return switch (reason) {
    UnisonReportReason.wrongSong => l10n.unisonReportReasonWrongSong,
    UnisonReportReason.badSync => l10n.unisonReportReasonBadSync,
    UnisonReportReason.offensive => l10n.unisonReportReasonOffensive,
    UnisonReportReason.spam => l10n.unisonReportReasonSpam,
    UnisonReportReason.other => l10n.unisonReportReasonOther,
  };
}
