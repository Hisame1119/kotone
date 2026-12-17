import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_theme.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../lyrics/data/unison/unison_community_service.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/providers/unison_community_provider.dart';
import '../../../lyrics/presentation/widgets/ambient_background.dart';
import '../../../lyrics/presentation/widgets/lyrics_view.dart';
import '../../../translation/domain/translation_models.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../../ytm/presentation/widgets/ytm_playlist_actions.dart';
import '../../../ytm/presentation/widgets/ytm_shelf_section.dart';
import '../../../ytm/presentation/widgets/ytm_track_tile.dart';
import '../../../settings/presentation/providers/appearance_provider.dart';
import '../../../settings/presentation/providers/autoplay_provider.dart';
import '../../../settings/presentation/providers/playback_speed_provider.dart';
import '../../../settings/presentation/sheet/account_sheet.dart';
import '../../../settings/presentation/widgets/playback_speed_sheet.dart';
import '../../domain/player_models.dart';
import '../providers/player_overlay_provider.dart';
import '../providers/player_providers.dart';
import '../widgets/horizontal_track_swipe.dart';
import '../widgets/track_artist_album_line.dart';

enum _VerticalDragTarget { none, collapsePlayer, drawer, dismissLyrics }

class _MobileQueueGeometry {
  _MobileQueueGeometry({
    required Size viewportSize,
    required this.safePadding,
    this.includeWebVolumeBar = false,
  }) : isCompactHeight = viewportSize.height < 700,
       fullTop = safePadding.top + 64.0,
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
         showLyrics: false,
       ),
       viewportWidth = viewportSize.width,
       viewportHeight = viewportSize.height {
    topGap = PlayerArtworkLayout.computeExpandedArtworkTopGap(
      viewportSize: viewportSize,
      safePadding: safePadding,
      artworkSize: artSize,
    );
    final safeWidth = viewportWidth - safePadding.horizontal;
    peekArtRect = Rect.fromLTWH(
      safePadding.left + (safeWidth - artSize) / 2,
      safePadding.top + PlayerArtworkLayout.artworkHeaderHeight + topGap,
      artSize,
      artSize,
    );

    halfControlsBandHeight = isCompactHeight ? 72.0 : 84.0;
    final maxHalfSheetTop = math.max(
      fullTop + halfControlsBandHeight + 80.0,
      viewportHeight - (isCompactHeight ? 240.0 : 290.0),
    );
    final minHalfSheetTop = math.min(
      fullTop + halfControlsBandHeight + 100.0,
      maxHalfSheetTop,
    );
    final desiredHalfSheetTop = math.min(
      viewportWidth + halfControlsBandHeight,
      viewportHeight * 0.56,
    );
    halfSheetTop = desiredHalfSheetTop.clamp(minHalfSheetTop, maxHalfSheetTop);
    halfArtHeight = math.max(
      halfSheetTop - halfControlsBandHeight,
      safePadding.top + 96.0,
    );
    halfArtRect = Rect.fromLTWH(0.0, 0.0, viewportWidth, halfArtHeight);
    fullArtRect = Rect.fromLTWH(14.0, safePadding.top + 10.0, 40.0, 40.0);

    playSize = isCompactHeight ? 58.0 : 72.0;
    transportGap = isCompactHeight ? 8.0 : 12.0;
    final webVolumeExtraHeight = includeWebVolumeBar
        ? (isCompactHeight ? 36.0 : 42.0)
        : 0.0;
    final peekControlsHeight =
        44.0 + transportGap + playSize + webVolumeExtraHeight;
    final baseMetaHeight = isCompactHeight ? 118.0 : 148.0;
    final availableBelowArt = peekSheetTop - peekArtRect.bottom;
    final extraSpace = math.max(
      0.0,
      availableBelowArt - baseMetaHeight - peekControlsHeight,
    );
    final metaGapExtra = (extraSpace * 0.08).clamp(0.0, 10.0);
    final minPeekDockTop =
        peekArtRect.bottom + (isCompactHeight ? 114.0 : 146.0);
    final maxPeekDockTop = math.max(
      minPeekDockTop,
      peekSheetTop - peekControlsHeight - (isCompactHeight ? 8.0 : 16.0),
    );
    final desiredPeekDockTop =
        peekArtRect.bottom + baseMetaHeight + metaGapExtra;
    peekDockTop = desiredPeekDockTop.clamp(minPeekDockTop, maxPeekDockTop);
    // _AppleCapsuleScrubBar のトラック中心 (y = 14) を全面ジャケ写の下端に合わせる
    halfDockTop = halfArtHeight - 14.0;
  }

  final EdgeInsets safePadding;
  final bool includeWebVolumeBar;
  final double viewportWidth;
  final double viewportHeight;
  final bool isCompactHeight;
  final double fullTop;
  final double peekBarHeight;
  final double peekSheetTop;
  final double artSize;
  late final double topGap;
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
    with TickerProviderStateMixin {
  static const List<Color> _fallbackPalette = [
    Color(0xFF421526),
    Color(0xFF1F223D),
    Color(0xFF0C0E16),
  ];
  static const Duration _lyricsAutoFadeDelay = Duration(seconds: 4);
  static const double _drawerPeek = 0.0;
  static const double _drawerHalf = 0.5;
  static const double _drawerFull = 1.0;
  static const double _queuePeekBarHeight = 48.0;

  late final Ticker _syncTicker;
  late final AnimationController _drawerController;
  late final AnimationController _lyricsModeController;
  late final AnimationController _layoutFadeController;
  late PageController _drawerPageController;
  late final PlayerOverlayController _overlayController;
  PageController? _artworkPageController;

  double? _draggingSliderMs;
  bool _isDraggingScrub = false;
  double? _draggingVolume;
  bool _isDraggingVolume = false;
  String? _lastTrackVideoId;
  int _lastSyncedQueueIndex = -1;
  int _drawerTabIndex = 0;
  int _drawerAnimGen = 0;
  int _drawerRequestGen = 0;
  double _lyricsDismissTravel = 1.0;
  Timer? _drawerRequestTimer;
  double _drawerDragStartStage = _drawerPeek;
  bool _isWideViewport = false;

  /// フェードスルー中も描画し続ける現在のレイアウト区分と、切替先。
  AppLayoutClass? _displayedLayout;
  AppLayoutClass? _pendingLayout;

  /// フェードアウト中、旧レイアウトを旧サイズのまま描くための寸法。
  Size? _displayedViewportSize;
  bool? _artworkPageIsWide;
  bool _isSyncingArtworkPage = false;
  bool _isSyncingDrawerPage = false;
  bool _isArtworkPointerDown = false;
  bool _lyricsControlsVisible = true;
  bool _lastShowLyrics = false;
  bool _targetShowLyrics = false;
  bool _lastIsPlaying = false;
  bool _pointerDownControlsWereHidden = false;
  bool _lyricsToolbarExpanded = false;
  Timer? _lyricsAutoFadeTimer;
  _VerticalDragTarget _verticalDragTarget = _VerticalDragTarget.none;

  /// 上部ミニバー／キュー表示中サムネイルの横スワイプ量（曲送り演出用）。
  final ValueNotifier<double> _compactHeaderSwipe = ValueNotifier(0.0);
  final ValueNotifier<double> _mobileQueueSwipe = ValueNotifier(0.0);
  final ValueNotifier<double> _wideQueueSwipe = ValueNotifier(0.0);

  @override
  void initState() {
    super.initState();
    _overlayController = ref.read(playerOverlayControllerProvider);
    _overlayController.addListener(_onOverlayChanged);
    _drawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..addListener(_onDrawerAnimationChanged);
    _lyricsModeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: _overlayController.showLyrics ? 1.0 : 0.0,
    )..addStatusListener(_onLyricsModeStatusChanged);
    _layoutFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 1.0,
    );
    _drawerPageController = PageController(initialPage: 0);
    _syncTicker = createTicker((_) {
      if (!mounted || _draggingSliderMs != null) return;
      final playerState = ref.read(playerControllerProvider);
      if (!playerState.isPlaying || playerState.isLoadingStream) return;
      final backendPos = ref.read(audioBackendProvider).currentPositionMs;
      ref.read(playerPositionNotifierProvider).value = backendPos;
    });
    _lastShowLyrics = _overlayController.showLyrics;
    _targetShowLyrics = _overlayController.showLyrics;
    _lastIsPlaying = ref.read(playerControllerProvider).isPlaying;
    if (_lastShowLyrics && _lastIsPlaying) {
      _restartLyricsAutoFadeTimer();
    }
  }

  @override
  void dispose() {
    _lyricsAutoFadeTimer?.cancel();
    _lyricsAutoFadeTimer = null;
    _drawerRequestTimer?.cancel();
    _drawerRequestTimer = null;
    _overlayController.removeListener(_onOverlayChanged);
    _drawerController.removeListener(_onDrawerAnimationChanged);
    _syncTicker.dispose();
    _drawerController.dispose();
    _lyricsModeController.dispose();
    _layoutFadeController.dispose();
    _drawerPageController.dispose();
    _artworkPageController?.dispose();
    _compactHeaderSwipe.dispose();
    _mobileQueueSwipe.dispose();
    _wideQueueSwipe.dispose();
    super.dispose();
  }

  /// portrait ⇔ wide の切替をフェードスルーで行う。
  ///
  /// 今のレイアウトを 120ms でフェードアウトし、差し替えて 180ms で
  /// フェードインする。新旧を同時に描かないため、アートワークの
  /// PageController が 2 つの一覧に同時につながることはない。
  /// キュー／関連シートはフェードアウトの間に閉じ、歌詞のオン・オフと
  /// 再生状態はそのまま引き継ぐ。
  Future<void> _runLayoutTransition(AppLayoutClass target) async {
    if (!mounted || _pendingLayout != target || _displayedLayout == target) {
      return;
    }
    _cancelPendingDrawerRequest();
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

  void _onOverlayChanged() {
    final targetShowLyrics = _overlayController.showLyrics;
    if (targetShowLyrics != _targetShowLyrics) {
      _targetShowLyrics = targetShowLyrics;
      _lyricsModeController.animateTo(
        targetShowLyrics ? 1.0 : 0.0,
        duration: _lyricsModeDuration,
        curve: AppMotion.standard,
      );
    }
    _syncLyricsAutoFadeRule();
  }

  void _onLyricsModeStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) {
      _syncLyricsAutoFadeRule();
    }
  }

  void _onDrawerAnimationChanged() {
    if (_drawerController.value > 0.01 &&
        (_lyricsAutoFadeTimer != null || !_lyricsControlsVisible)) {
      _syncLyricsAutoFadeRule();
    }
  }

  void _cancelLyricsAutoFadeTimer() {
    _lyricsAutoFadeTimer?.cancel();
    _lyricsAutoFadeTimer = null;
  }

  void _restartLyricsAutoFadeTimer() {
    _cancelLyricsAutoFadeTimer();
    _lyricsAutoFadeTimer = Timer(_lyricsAutoFadeDelay, () {
      if (!mounted) return;
      final showLyrics = _overlayController.showLyrics;
      final isPlaying = ref.read(playerControllerProvider).isPlaying;
      final drawerOpen = _drawerController.value > 0.01;
      if (showLyrics &&
          isPlaying &&
          !drawerOpen &&
          _draggingSliderMs == null &&
          !_isDraggingVolume) {
        if (_lyricsControlsVisible) {
          setState(() => _lyricsControlsVisible = false);
        }
      }
    });
  }

  void _syncLyricsAutoFadeRule({bool forceRestart = false}) {
    if (!mounted) return;
    final showLyrics = _overlayController.showLyrics;
    final isPlaying = ref.read(playerControllerProvider).isPlaying;
    final drawerOpen = _drawerController.value > 0.01;
    final scrubbing = _draggingSliderMs != null || _isDraggingVolume;

    if (!showLyrics || !isPlaying || drawerOpen || scrubbing) {
      _cancelLyricsAutoFadeTimer();
      _lastShowLyrics = showLyrics;
      _lastIsPlaying = isPlaying;
      // 歌詞を閉じるアニメ中に操作ドックを再表示すると高さが変わって引っ掛かるため、
      // 歌詞レイヤーが消えきってから（_onLyricsModeStatusChanged）戻す
      final lyricsLayerHiding =
          !showLyrics && _lyricsModeController.value > 0.0;
      if (!_lyricsControlsVisible && !lyricsLayerHiding) {
        setState(() => _lyricsControlsVisible = true);
      }
      return;
    }

    final openedLyrics = !_lastShowLyrics && showLyrics;
    final resumedPlaying = !_lastIsPlaying && isPlaying;
    _lastShowLyrics = showLyrics;
    _lastIsPlaying = isPlaying;

    if (openedLyrics) {
      if (!_lyricsControlsVisible) {
        setState(() => _lyricsControlsVisible = true);
      }
      _restartLyricsAutoFadeTimer();
      return;
    }

    if (forceRestart || resumedPlaying) {
      if (!_lyricsControlsVisible) {
        setState(() => _lyricsControlsVisible = true);
      }
      _restartLyricsAutoFadeTimer();
      return;
    }

    if (_lyricsControlsVisible && _lyricsAutoFadeTimer == null) {
      _restartLyricsAutoFadeTimer();
    }
  }

  void _extendLyricsControlsIfVisible() {
    if (!_overlayController.showLyrics || !_lyricsControlsVisible) return;
    _syncLyricsAutoFadeRule(forceRestart: true);
  }

  void _revealLyricsControls() {
    if (!_overlayController.showLyrics) return;
    if (!_lyricsControlsVisible) {
      setState(() => _lyricsControlsVisible = true);
    }
    _syncLyricsAutoFadeRule(forceRestart: true);
  }

  void _handleLyricsBlankTap() {
    if (!_overlayController.showLyrics) return;
    final isPlaying = ref.read(playerControllerProvider).isPlaying;
    if (_pointerDownControlsWereHidden || !_lyricsControlsVisible) {
      _revealLyricsControls();
      return;
    }
    if (isPlaying) {
      _cancelLyricsAutoFadeTimer();
      setState(() => _lyricsControlsVisible = false);
    } else {
      _syncLyricsAutoFadeRule(forceRestart: true);
    }
  }

  void _syncTickerState(bool isPlaying) {
    if (isPlaying && !_syncTicker.isActive) {
      _syncTicker.start();
    } else if (!isPlaying && _syncTicker.isActive) {
      _syncTicker.stop();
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
      _lastSyncedQueueIndex = safeIndex;
      final created = PageController(initialPage: safeIndex, keepPage: false);
      _artworkPageController = created;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        existing.dispose();
      });
      return created;
    }
    _artworkPageIsWide ??= isWide;

    if (existing == null ||
        (!existing.hasClients && existing.initialPage != safeIndex)) {
      existing?.dispose();
      _lastSyncedQueueIndex = safeIndex;
      final created = PageController(initialPage: safeIndex, keepPage: false);
      _artworkPageController = created;
      return created;
    }

    if (_lastSyncedQueueIndex != safeIndex) {
      _lastSyncedQueueIndex = safeIndex;
      if (!existing.hasClients) {
        existing.dispose();
        final recreated = PageController(
          initialPage: safeIndex,
          keepPage: false,
        );
        _artworkPageController = recreated;
        return recreated;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !existing.hasClients) return;
        final currentPage = existing.page?.round();
        if (currentPage == safeIndex) return;
        _isSyncingArtworkPage = true;
        if ((currentPage != null && (currentPage - safeIndex).abs() > 1)) {
          existing.jumpToPage(safeIndex);
          _isSyncingArtworkPage = false;
        } else {
          existing
              .animateToPage(
                safeIndex,
                duration: AppMotion.medium,
                curve: AppMotion.standard,
              )
              .whenComplete(() {
                _isSyncingArtworkPage = false;
              });
        }
      });
    }

    return existing;
  }

  /// ドロワーを [target] へスナップする。返り値はスナップ完了で完了する
  /// （別のアニメ・ドラッグで中断された場合は完了しない）。
  Future<void> _snapDrawerTo(
    double target, {
    double velocityPxPerSec = 0.0,
    double travel = 600.0,
  }) {
    final resolved = target.clamp(_drawerPeek, _drawerFull);
    final gen = ++_drawerAnimGen;
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _drawerController.value = resolved;
      if (resolved == _drawerPeek) {
        _syncLyricsAutoFadeRule(forceRestart: true);
      }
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
      if (resolved == _drawerPeek) {
        _syncLyricsAutoFadeRule(forceRestart: true);
      }
      done.complete();
    });
    return done.future;
  }

  /// 待機中の「キュー／歌詞を開く」要求を取り消す（ユーザー操作が割り込んだとき）。
  void _cancelPendingDrawerRequest() {
    ++_drawerRequestGen;
    _drawerRequestTimer?.cancel();
    _drawerRequestTimer = null;
  }

  void _openDrawer(int tabIndex, {double? targetStage}) {
    _cancelPendingDrawerRequest();
    final clampedTab = tabIndex.clamp(0, 1);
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
    final resolvedStage =
        targetStage ?? (_isWideViewport ? _drawerFull : _drawerHalf);
    _snapDrawerTo(resolvedStage);
    _syncLyricsAutoFadeRule();
  }

  /// 歌詞・ジャケット切替アニメ時間。
  static const Duration _lyricsModeDuration = Duration(milliseconds: 340);

  /// 歌詞 → メインプレイヤーへ戻した後、キューを開くまでの一瞬の間。
  static const Duration _lyricsToDrawerPause = Duration(milliseconds: 90);

  /// キュー／関連ボタン用。モバイルで歌詞表示中なら一度メインプレイヤーへ戻してから開く。
  void _requestDrawer(int tabIndex) {
    final gen = ++_drawerRequestGen;
    _drawerRequestTimer?.cancel();
    _drawerRequestTimer = null;
    if (_isWideViewport || !_overlayController.showLyrics) {
      _openDrawer(tabIndex);
      return;
    }
    _overlayController.setShowLyrics(false);
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final delay = disableAnimations
        ? Duration.zero
        : _lyricsModeDuration + _lyricsToDrawerPause;
    _drawerRequestTimer = Timer(delay, () {
      _drawerRequestTimer = null;
      if (!mounted || gen != _drawerRequestGen) return;
      // 待機中に歌詞へ戻った／プレイヤーを畳み始めた場合は開かない
      if (_overlayController.showLyrics) return;
      if (_overlayController.progress < 0.99) return;
      _openDrawer(tabIndex);
    });
  }

  void _closeDrawer() {
    unawaited(_snapDrawerTo(_drawerPeek));
  }

  /// キューシートの「歌詞」ボタン。シートを閉じ、メインプレイヤーを一瞬見せてから歌詞を開く。
  /// 待機中にキューを開き直す・プレイヤーを畳むなどの操作があれば取り消す。
  void _requestLyricsFromDrawer() {
    _cancelPendingDrawerRequest();
    final gen = _drawerRequestGen;
    final closing = _snapDrawerTo(_drawerPeek);
    if (_isWideViewport) {
      // ワイドはキューと歌詞を同時に出せるため、閉じるのと並行して歌詞を開く
      _overlayController.setShowLyrics(true);
      return;
    }
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    unawaited(
      closing.then((_) {
        if (!mounted || gen != _drawerRequestGen) return;
        _drawerRequestTimer = Timer(
          disableAnimations ? Duration.zero : _lyricsToDrawerPause,
          () {
            _drawerRequestTimer = null;
            if (!mounted || gen != _drawerRequestGen) return;
            if (_drawerController.value > 0.01) return;
            if (_overlayController.progress < 0.99) return;
            _overlayController.setShowLyrics(true);
          },
        );
      }),
    );
  }

  void _toggleDrawerHalfFull() {
    final target = _drawerController.value >= 0.75 ? _drawerHalf : _drawerFull;
    unawaited(_snapDrawerTo(target));
  }

  void _selectDrawerTab(int tabIndex) {
    final clamped = tabIndex.clamp(0, 1);
    if (_drawerTabIndex != clamped) {
      setState(() => _drawerTabIndex = clamped);
    }
    if (_drawerController.value < 0.25) {
      _openDrawer(clamped);
      return;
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

  void _beginDrawerDrag({required bool isWide}) {
    _cancelPendingDrawerRequest();
    ++_drawerAnimGen;
    final v = _drawerController.value;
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
    if (_drawerDragStartStage <= _drawerPeek + 0.01) {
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
        // モバイルで歌詞表示中の下スワイプはホームではなくメインプレイヤーへ戻す
        if (!isWide &&
            _overlayController.showLyrics &&
            _lyricsModeController.value >= 0.5) {
          _verticalDragTarget = _VerticalDragTarget.dismissLyrics;
          _lyricsModeController.stop();
        } else {
          _verticalDragTarget = _VerticalDragTarget.collapsePlayer;
        }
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
    } else if (_verticalDragTarget == _VerticalDragTarget.dismissLyrics) {
      // ドラッグ中に外部から歌詞が閉じられたら、進行中のアニメを上書きしない
      if (!_overlayController.showLyrics) return;
      final travel = math.max(viewportHeight * 0.42, 1.0);
      _lyricsDismissTravel = travel;
      // 0 まで下げると歌詞レイヤーごとジェスチャーが破棄され end が来ないため下限を残す
      _lyricsModeController.value = (_lyricsModeController.value - dy / travel)
          .clamp(0.02, 1.0);
    }
  }

  void _endLyricsDismissDrag(double velocityPyPerSec) {
    if (!_overlayController.showLyrics) {
      // 外部で閉じられた場合も中途半端な値で止めず 0 へ揃える
      _lyricsModeController.animateTo(
        0.0,
        duration: AppMotion.medium,
        curve: AppMotion.standard,
      );
      return;
    }
    final shouldDismiss =
        velocityPyPerSec > 480 ||
        (velocityPyPerSec >= -480 && _lyricsModeController.value < 0.7);
    // 固定時間＋イージングだと指を離した瞬間に一度減速して引っ掛かるため、
    // 指の速度を初速にしたスプリングで目標へ流す
    final target = shouldDismiss ? 0.0 : 1.0;
    if (shouldDismiss) {
      // _onOverlayChanged の固定時間 animateTo を走らせない
      _targetShowLyrics = false;
      _overlayController.setShowLyrics(false);
    }
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _lyricsModeController.value = target;
      return;
    }
    final normVel = (-velocityPyPerSec / _lyricsDismissTravel).clamp(-8.0, 8.0);
    _lyricsModeController
        .animateWith(
          SpringSimulation(
            AppMotion.queueSpring,
            _lyricsModeController.value,
            target,
            normVel,
            tolerance: const Tolerance(distance: 0.002, velocity: 0.01),
          ),
        )
        .whenComplete(() {
          // 許容誤差で止まった値を目標へ揃え、0 なら dismissed を確定させる
          if (!mounted) return;
          _lyricsModeController.value = target;
        });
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
    } else if (target == _VerticalDragTarget.dismissLyrics) {
      _endLyricsDismissDrag(vy);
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
    } else if (target == _VerticalDragTarget.dismissLyrics) {
      _endLyricsDismissDrag(0.0);
    }
  }

  String _formatTimeMs(int ms) {
    final safeMs = ms < 0 ? 0 : ms;
    final totalSec = safeMs ~/ 1000;
    final minutes = totalSec ~/ 60;
    final seconds = totalSec % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _showOffsetSheet(BuildContext context) async {
    await showSpringBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.85;
        final isLowPower = ref.read(lyricsSettingsProvider).lowPowerMode;
        const borderRadius = BorderRadius.vertical(top: Radius.circular(22));
        return Consumer(
          builder: (context, ref, _) {
            final settings = ref.watch(lyricsSettingsProvider);
            final notifier = ref.read(lyricsSettingsProvider.notifier);
            final playerState = ref.watch(playerControllerProvider);
            final controller = ref.read(playerControllerProvider.notifier);
            final outcome = playerState.lyricsOutcome;
            final sliderValue = settings.offsetMs.clamp(-2000, 2000).toDouble();

            final sheetChild = SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      Text(
                        '歌詞同期・表示設定',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 12),
                      Center(
                        child: Text(
                          '${settings.offsetMs >= 0 ? '+' : ''}${settings.offsetMs} ms',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (settings.globalOffsetMs != 0) ...[
                        const SizedBox(height: 4),
                        Center(
                          child: Text(
                            '全体 ${settings.globalOffsetMs >= 0 ? '+' : ''}${settings.globalOffsetMs} ms ＋ '
                            'この曲 ${settings.offsetMs >= 0 ? '+' : ''}${settings.offsetMs} ms ＝ '
                            '合計 ${settings.effectiveOffsetMs >= 0 ? '+' : ''}${settings.effectiveOffsetMs} ms',
                            key: const Key('lyrics_offset_total_summary'),
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.68),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton(
                            onPressed: () =>
                                unawaited(notifier.adjustOffsetMs(-50)),
                            child: const Text('-50ms'),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                unawaited(notifier.adjustOffsetMs(-10)),
                            child: const Text('-10ms'),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                unawaited(notifier.adjustOffsetMs(10)),
                            child: const Text('+10ms'),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                unawaited(notifier.adjustOffsetMs(50)),
                            child: const Text('+50ms'),
                          ),
                          IconButton(
                            tooltip: 'リセット',
                            onPressed: () =>
                                unawaited(notifier.resetOffsetMs()),
                            icon: const Icon(Icons.restart_alt_rounded),
                          ),
                        ],
                      ),
                      Slider(
                        key: const Key('lyrics_offset_slider'),
                        min: -2000,
                        max: 2000,
                        divisions: 80,
                        value: sliderValue,
                        label: '${sliderValue.round()} ms',
                        onChanged: (value) =>
                            unawaited(notifier.setOffsetMs(value.round())),
                      ),
                      if (outcome != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '取得元: ${outcome.document.source.displayName} (${outcome.document.syncLevel.label})',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '再取得',
                                    onPressed: playerState.isLoadingLyrics
                                        ? null
                                        : () => unawaited(
                                            controller.retryCurrentLyrics(),
                                          ),
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 20,
                                    ),
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: 10,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    outcome.fromCache ? '端末キャッシュ' : 'オンライン取得',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Colors.white70,
                                    ),
                                  ),
                                  Text(
                                    !outcome.document.hasEmbeddedTranslations
                                        ? '内蔵対訳: なし'
                                        : outcome
                                              .document
                                              .availableTranslationLanguages
                                              .isNotEmpty
                                        ? '内蔵対訳: あり (${outcome.document.availableTranslationLanguages.join(', ')})'
                                        : '内蔵対訳: あり',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Colors.white70,
                                    ),
                                  ),
                                  if (outcome.document.confidence
                                      case final conf?
                                      when conf.trim().isNotEmpty)
                                    Text(
                                      '一致度: $conf',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.white70,
                                      ),
                                    ),
                                ],
                              ),
                              if (outcome.attemptedProviders.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  '試行経路: ${outcome.attemptedProviders.join(' → ')}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.white60,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      const Text(
                        '優先する対訳言語（歌詞付属のみ）',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final lang in TranslationTargetLanguage.values)
                            ChoiceChip(
                              label: Text(lang.label),
                              selected: settings.targetLanguage == lang,
                              onSelected: (selected) async {
                                if (!selected) return;
                                await notifier.setTargetLanguage(lang);
                                unawaited(
                                  controller.refreshCurrentLyricsEnhancement(),
                                );
                              },
                            ),
                        ],
                      ),
                      const Divider(height: 22, color: Colors.white12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('対訳を表示'),
                        subtitle: const Text('歌詞に付属する対訳のみ表示'),
                        value: settings.showTranslation,
                        onChanged: (_) {
                          notifier.toggleTranslation();
                          unawaited(
                            controller.refreshCurrentLyricsEnhancement(),
                          );
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('読み仮名・ローマ字を表示'),
                        value: settings.showTransliteration,
                        onChanged: (_) {
                          notifier.toggleTransliteration();
                          unawaited(
                            controller.refreshCurrentLyricsEnhancement(),
                          );
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('省電力モード（簡易背景・軽量アニメーション）'),
                        value: settings.lowPowerMode,
                        onChanged: (_) => notifier.toggleLowPowerMode(),
                      ),
                    ],
                  ),
                ),
              ),
            );

            if (AppGlass.isLiquidGlass) {
              return FrostedGlassSurface(
                borderRadius: borderRadius,
                blurSigma: 28,
                tintColor: const Color(0xFF14151E)
                    .withValues(alpha: isLowPower ? 0.92 : 0.62),
                lowPowerMode: isLowPower,
                child: sheetChild,
              );
            }
            return Material(
              color: const Color(0xFF16161D),
              borderRadius: borderRadius,
              clipBehavior: Clip.antiAlias,
              child: sheetChild,
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(playerControllerProvider.select((s) => s.isPlaying), (
      _,
      _,
    ) {
      _syncLyricsAutoFadeRule();
    });
    final playerState = ref.watch(playerControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final overlay = ref.watch(playerOverlayControllerProvider);
    final accentOption = ref.watch(appAccentColorProvider);
    final darkTheme = buildYtmDarkTheme(accent: accentOption);
    final darkSurface = KotoneSurfaceTheme.dark(accentOption);

    final parentOverlayStyle = context.kotoneTheme.systemUiOverlayStyle;

    Widget wrapDark(Widget child) {
      // overlayProgress の変化でウィジェットツリーの階層が変わらないよう、
      // 常に同じ AnnotatedRegion -> Theme 構造を保ち value のみ切り替える。
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: widget.overlayProgress >= 0.5
            ? darkSurface.systemUiOverlayStyle
            : parentOverlayStyle,
        child: Theme(data: darkTheme, child: child),
      );
    }

    _syncTickerState(playerState.isPlaying);

    final track = playerState.currentTrack;
    if (track?.videoId != _lastTrackVideoId) {
      _lastTrackVideoId = track?.videoId;
      _draggingSliderMs = null;
      _isDraggingScrub = false;
    }

    final pendingDrawerTab = overlay.consumePendingDrawerTab();
    if (pendingDrawerTab != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _requestDrawer(pendingDrawerTab);
      });
    }

    if (track == null) {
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
          final showLyrics = overlay.showLyrics;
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
                final targetLayout = AppLayoutClass.resolve(
                  viewportSize,
                  settings,
                  AppLayout.canLockOrientation(windowSize: windowSize),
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
                final drawerTravel = math.max(
                  effectiveViewportSize.height - safePadding.top - 64.0,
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
                                            return ExcludeSemantics(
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
                                                        (0.04 * drawerProgress),
                                                    alignment: Alignment.center,
                                                    child: safeChild,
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
                                              showLyrics: showLyrics,
                                              hinge: hinge,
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
                              child: Opacity(
                                opacity: overlayFade * layoutFade,
                                child: _buildQueueRelatedOverlay(
                                  context,
                                  viewportSize: effectiveViewportSize,
                                  safePadding: safePadding,
                                  drawerTravel: drawerTravel,
                                  isWide: true,
                                  overlay: overlay,
                                  playerState: playerState,
                                  settings: settings,
                                  track: track,
                                ),
                              ),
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
                                      lowPowerMode: settings.lowPowerMode,
                                      paused:
                                          widget.hideActiveArtwork ||
                                          drawerFull ||
                                          overlayFade <= 0.01,
                                    ),
                                  ),
                                  Positioned.fill(
                                    child: AnimatedContainer(
                                      duration: AppMotion.page,
                                      curve: AppMotion.standard,
                                      color: Colors.black.withValues(
                                        alpha: showLyrics ? 0.30 : 0.22,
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
    required bool showLyrics,
    Rect? hinge,
  }) {
    final hasErrorBanner = playerState.errorMessage != null;
    final showWebVolumeBar = FullScreenPlayerScreen.showWebVolumeBar;
    // アートワーク寸法はオーバーレイの飛行先と同じ共通計算を使う
    final noLyricsMetrics = PlayerArtworkLayout.wideMetrics(
      viewportSize: viewportSize,
      safePadding: safePadding,
      showLyrics: false,
      hasErrorBanner: hasErrorBanner,
      showWebVolumeBar: showWebVolumeBar,
      hinge: hinge,
    );
    final lyricsMetrics = PlayerArtworkLayout.wideMetrics(
      viewportSize: viewportSize,
      safePadding: safePadding,
      showLyrics: true,
      hasErrorBanner: hasErrorBanner,
      showWebVolumeBar: showWebVolumeBar,
      hinge: hinge,
    );

    return AnimatedBuilder(
      animation: Listenable.merge([_lyricsModeController, _drawerController]),
      builder: (context, _) {
        final t = _lyricsModeController.value.clamp(0.0, 1.0);
        final artSize = lerpDouble(
          noLyricsMetrics.artSize,
          lyricsMetrics.artSize,
          t,
        )!;
        final compact = noLyricsMetrics.compact;
        final topGap = lerpDouble(
          noLyricsMetrics.topGap,
          lyricsMetrics.topGap,
          t,
        )!;
        final titleGap = lerpDouble(
          noLyricsMetrics.titleGap,
          lyricsMetrics.titleGap,
          t,
        )!;
        final actionGap = lerpDouble(
          noLyricsMetrics.actionGap,
          lyricsMetrics.actionGap,
          t,
        )!;
        final scrubGap = lerpDouble(
          noLyricsMetrics.scrubGap,
          lyricsMetrics.scrubGap,
          t,
        )!;
        final volumeGap = lerpDouble(
          noLyricsMetrics.volumeGap,
          lyricsMetrics.volumeGap,
          t,
        )!;
        final bottomGap = lerpDouble(
          noLyricsMetrics.bottomGap,
          lyricsMetrics.bottomGap,
          t,
        )!;
        final needsScroll =
            noLyricsMetrics.needsScroll || lyricsMetrics.needsScroll;
        final controlsMaxWidth = lerpDouble(440.0, 400.0, t)!;
        final controlsHPad = lerpDouble(24.0, 20.0, t)!;

        return LayoutBuilder(
          builder: (context, wideConstraints) {
            final totalWidth = wideConstraints.maxWidth;
            final double leftWidth;
            final double rightTargetWidth;
            final double dividerWidth;
            final double lyricsSlotWidth;
            if (hinge != null) {
              // Surface Duo: 左ペインはヒンジ左端まで、右ペインはヒンジ右端から。
              // 歌詞オフ時は左画面の中央にプレイヤーを置き、右画面は背景だけにする
              leftWidth = math.max(0.0, hinge.left - safePadding.left);
              rightTargetWidth = math.max(
                0.0,
                totalWidth - (hinge.right - safePadding.left),
              );
              dividerWidth = t > 0.0 ? hinge.width : 0.0;
              lyricsSlotWidth = rightTargetWidth * t;
            } else {
              final availableFlex = math.max(0.0, totalWidth - 1.0);
              final leftTargetWidth = availableFlex * 5 / 11;
              rightTargetWidth = availableFlex * 6 / 11;
              leftWidth = lerpDouble(totalWidth, leftTargetWidth, t)!;
              final rightSlotTotal = math.max(0.0, totalWidth - leftWidth);
              dividerWidth = t > 0.0 ? math.min(1.0, rightSlotTotal) : 0.0;
              lyricsSlotWidth = math.max(0.0, rightSlotTotal - dividerWidth);
            }
            final lyricsOpacity = ((t - 0.15) / 0.85).clamp(0.0, 1.0);

            final leftPaneColumn = Column(
              children: [
                _buildTopHeaderBar(
                  context,
                  playerState,
                  overlay,
                  track,
                  showCompactMeta: false,
                ),
                SizedBox(height: topGap),
                _buildSwipeableArtworkCarousel(
                  playerState: playerState,
                  artSize: artSize,
                  borderRadius: 18,
                  isWide: true,
                ),
                _buildAnimatedErrorBanner(
                  playerState,
                  maxWidth: controlsMaxWidth,
                ),
                const Spacer(),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: controlsMaxWidth),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: controlsHPad),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildTrackTitleRow(
                          context,
                          playerState,
                          track,
                          centered: true,
                          compactHeight: compact,
                        ),
                        SizedBox(height: titleGap),
                        _buildBottomActionBar(overlay),
                        SizedBox(height: actionGap),
                        _buildScrubBar(context, playerState),
                        SizedBox(height: scrubGap),
                        _buildTransportControls(
                          context,
                          playerState,
                          compact: compact,
                        ),
                        if (showWebVolumeBar) ...[
                          SizedBox(height: volumeGap),
                          _buildWebVolumeBar(
                            context,
                            playerState,
                            keyPrefix: 'player',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                SizedBox(height: safePadding.bottom + bottomGap),
              ],
            );

            // 下限 96dp のアートワークでも収まらないときだけ左ペインをスクロール可能にする
            final leftPane = needsScroll
                ? SingleChildScrollView(
                    key: const Key('wide_player_left_pane_scroll'),
                    child: SizedBox(
                      height: math.max(
                        wideConstraints.maxHeight,
                        math.max(
                          noLyricsMetrics.totalHeight,
                          lyricsMetrics.totalHeight,
                        ),
                      ),
                      child: leftPaneColumn,
                    ),
                  )
                : leftPaneColumn;

            return Row(
              children: [
                SizedBox(
                  width: leftWidth,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onVerticalDragStart: (_) =>
                        _handleMainBodyVerticalStart(isWide: true),
                    onVerticalDragUpdate: (details) =>
                        _handleMainBodyVerticalUpdate(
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
                if (t > 0.0) ...[
                  if (dividerWidth > 0)
                    if (hinge != null)
                      // ヒンジの幅の分は何も置かず背景だけにする
                      SizedBox(width: dividerWidth)
                    else
                      Opacity(
                        opacity: t,
                        child: Container(
                          width: dividerWidth,
                          margin: EdgeInsets.only(
                            top: 16,
                            bottom: safePadding.bottom + 16,
                          ),
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                  SizedBox(
                    width: lyricsSlotWidth,
                    height: wideConstraints.maxHeight,
                    child: ClipRect(
                      child: ExcludeSemantics(
                        excluding: t < 0.5,
                        child: IgnorePointer(
                          ignoring: t < 0.5,
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: rightTargetWidth,
                            maxWidth: rightTargetWidth,
                            minHeight: 0,
                            maxHeight: wideConstraints.maxHeight,
                            child: SizedBox(
                              width: rightTargetWidth,
                              height: wideConstraints.maxHeight,
                              child: Transform.translate(
                                offset: Offset((1.0 - t) * 28.0, 0),
                                child: Opacity(
                                  opacity: lyricsOpacity,
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: _buildLyricsPanel(
                                      context,
                                      playerState,
                                      settings,
                                      fadeToolbarWithControls: false,
                                      controlsBottomInset:
                                          24.0 + safePadding.bottom,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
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
    final geom = _MobileQueueGeometry(
      viewportSize: viewportSize,
      safePadding: safePadding,
      includeWebVolumeBar: showWebVolumeBar,
    );

    return AnimatedBuilder(
      animation: Listenable.merge([_lyricsModeController, _drawerController]),
      builder: (context, _) {
        final lyricsProgress = _lyricsModeController.value.clamp(0.0, 1.0);
        final lyricsCurve = lyricsProgress;
        final v = _drawerController.value.clamp(0.0, 1.0);
        final isDrawerActive = v > 0.005;

        final showArtworkLayer = lyricsProgress < 1.0;
        final showLyricsLayer = lyricsProgress > 0.0;

        final endArtRect = Rect.fromLTWH(
          safePadding.left + PlayerArtworkLayout.lyricsHeaderArtLeft,
          safePadding.top + 6.0,
          48.0,
          48.0,
        );
        final modeArtCenter = Offset.lerp(
          geom.peekArtRect.center,
          endArtRect.center,
          lyricsCurve,
        )!;
        final modeArtSide = lerpDouble(
          geom.peekArtRect.width,
          endArtRect.width,
          lyricsCurve,
        )!;
        final modeArtRect = Rect.fromCenter(
          center: modeArtCenter,
          width: modeArtSide,
          height: modeArtSide,
        );
        final modeArtRadius = lerpDouble(16.0, 9.0, lyricsCurve)!;
        final isModeFlying =
            !widget.hideActiveArtwork &&
            !isDrawerActive &&
            lyricsProgress > 0.0 &&
            lyricsProgress < 1.0;

        final artworkLayerOpacity = (1.0 - (lyricsProgress / 0.55)).clamp(
          0.0,
          1.0,
        );
        final lyricsLayerOpacity = ((lyricsProgress - 0.18) / 0.68).clamp(
          0.0,
          1.0,
        );

        final metaFade = (1.0 - (v / 0.22)).clamp(0.0, 1.0);
        final stageDragEnabled = lyricsProgress < 0.5 || isDrawerActive;

        final scrimAlpha = v <= _drawerHalf
            ? 0.45 * (v / _drawerHalf)
            : lerpDouble(0.45, 0.65, (v - _drawerHalf) / 0.5)!;
        final tHalfIn = (v / _drawerHalf).clamp(0.0, 1.0);
        final tHalfToFull = ((v - _drawerHalf) / 0.5).clamp(0.0, 1.0);
        final halfHeroOpacity =
            (tHalfIn * (1.0 - (tHalfToFull / 0.65).clamp(0.0, 1.0))).clamp(
              0.0,
              1.0,
            );
        final fullMiniOpacity = ((v - 0.62) / 0.38).clamp(0.0, 1.0);

        final startArtRect = overlay.showLyrics ? endArtRect : geom.peekArtRect;
        final startArtRadius = overlay.showLyrics ? 9.0 : 16.0;
        final Rect morphRect;
        final double morphRadius;
        if (v <= _drawerHalf) {
          morphRect = Rect.lerp(startArtRect, geom.halfArtRect, tHalfIn)!;
          morphRadius = lerpDouble(startArtRadius, 0.0, tHalfIn)!;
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
        final dockOpacity =
            (artworkLayerOpacity * (1.0 - (tHalfToFull / 0.52)).clamp(0.0, 1.0))
                .clamp(0.0, 1.0);
        final scrubHPad = lerpDouble(24.0, 0.0, tHalfIn)!;
        final scrubRadius = lerpDouble(999.0, 0.0, tHalfIn)!;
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
                onVerticalDragStart: stageDragEnabled
                    ? (_) => _handleMainBodyVerticalStart(isWide: false)
                    : null,
                onVerticalDragUpdate: stageDragEnabled
                    ? (details) => _handleMainBodyVerticalUpdate(
                        details,
                        viewportHeight: viewportSize.height,
                        drawerTravel: drawerTravel,
                        overlay: overlay,
                        allowOpenDrawer: true,
                        isWide: false,
                        mobileGeom: geom,
                      )
                    : null,
                onVerticalDragEnd: stageDragEnabled
                    ? (details) => _handleMainBodyVerticalEnd(
                        details,
                        overlay: overlay,
                        drawerTravel: drawerTravel,
                        isWide: false,
                        mobileGeom: geom,
                      )
                    : null,
                onVerticalDragCancel: stageDragEnabled
                    ? () => _handleMainBodyVerticalCancel(
                        overlay: overlay,
                        drawerTravel: drawerTravel,
                        isWide: false,
                        mobileGeom: geom,
                      )
                    : null,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 条件付きで出入りする層には必ずキーを付ける。キー無しだと歌詞ドラッグ中に
                    // アートワーク層が前に挿入された瞬間、歌詞層（ドラッグ中の GestureDetector）が
                    // 作り直されてジェスチャーが途切れ、指への追従が止まる。
                    if (showArtworkLayer) ...[
                      Positioned(
                        key: const ValueKey('mobile_stage_header'),
                        left: safePadding.left,
                        right: safePadding.right,
                        top: safePadding.top,
                        height: PlayerArtworkLayout.artworkHeaderHeight,
                        child: ExcludeSemantics(
                          excluding: lyricsProgress >= 0.5 || v > 0.05,
                          child: IgnorePointer(
                            ignoring: lyricsProgress >= 0.5 || v > 0.05,
                            child: Opacity(
                              opacity: artworkLayerOpacity * metaFade,
                              child: Transform.translate(
                                offset: Offset(0, -14.0 * (1.0 - metaFade)),
                                child: _buildTopHeaderBar(
                                  context,
                                  playerState,
                                  overlay,
                                  track,
                                  showCompactMeta: false,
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
                        height: geom.artSize,
                        child: ExcludeSemantics(
                          excluding: lyricsProgress >= 0.5 || isDrawerActive,
                          child: IgnorePointer(
                            ignoring: lyricsProgress >= 0.5 || isDrawerActive,
                            child: Opacity(
                              opacity: artworkLayerOpacity,
                              child: _buildSwipeableArtworkCarousel(
                                playerState: playerState,
                                artSize: geom.artSize,
                                borderRadius: 16,
                                isWide: false,
                                hideCurrentArtwork:
                                    lyricsProgress > 0.0 || isDrawerActive,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        key: const ValueKey('mobile_stage_meta'),
                        left: safePadding.left,
                        right: safePadding.right,
                        top: geom.peekArtRect.bottom,
                        child: ExcludeSemantics(
                          excluding: lyricsProgress >= 0.5 || v > 0.05,
                          child: IgnorePointer(
                            ignoring: lyricsProgress >= 0.5 || v > 0.05,
                            child: Opacity(
                              opacity: artworkLayerOpacity * metaFade,
                              child: Transform.translate(
                                offset: Offset(0, -24.0 * (1.0 - metaFade)),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _buildAnimatedErrorBanner(playerState),
                                      SizedBox(
                                        height: geom.isCompactHeight ? 10 : 18,
                                      ),
                                      _buildTrackTitleRow(
                                        context,
                                        playerState,
                                        track,
                                        centered: false,
                                      ),
                                      SizedBox(
                                        height: geom.isCompactHeight ? 8 : 12,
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
                    ],
                    if (showLyricsLayer)
                      Positioned.fill(
                        key: const ValueKey('mobile_stage_lyrics_layer'),
                        child: ExcludeSemantics(
                          excluding: lyricsProgress < 0.5 || isDrawerActive,
                          child: IgnorePointer(
                            ignoring: lyricsProgress < 0.5 || isDrawerActive,
                            child: Opacity(
                              opacity: lyricsLayerOpacity,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Padding(
                                    padding: EdgeInsets.only(
                                      top: safePadding.top,
                                      left: safePadding.left,
                                      right: safePadding.right,
                                    ),
                                    child: Column(
                                      children: [
                                        GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          onVerticalDragStart: (_) =>
                                              _handleMainBodyVerticalStart(
                                                isWide: false,
                                              ),
                                          onVerticalDragUpdate: (details) =>
                                              _handleMainBodyVerticalUpdate(
                                                details,
                                                viewportHeight:
                                                    viewportSize.height,
                                                drawerTravel: drawerTravel,
                                                overlay: overlay,
                                                allowOpenDrawer: false,
                                                isWide: false,
                                                mobileGeom: geom,
                                              ),
                                          onVerticalDragEnd: (details) =>
                                              _handleMainBodyVerticalEnd(
                                                details,
                                                overlay: overlay,
                                                drawerTravel: drawerTravel,
                                                isWide: false,
                                                mobileGeom: geom,
                                              ),
                                          onVerticalDragCancel: () =>
                                              _handleMainBodyVerticalCancel(
                                                overlay: overlay,
                                                drawerTravel: drawerTravel,
                                                isWide: false,
                                                mobileGeom: geom,
                                              ),
                                          child: _buildTopHeaderBar(
                                            context,
                                            playerState,
                                            overlay,
                                            track,
                                            showCompactMeta: true,
                                            hideArtwork: lyricsProgress < 1.0,
                                          ),
                                        ),
                                        _buildAnimatedErrorBanner(playerState),
                                        Expanded(
                                          child: Transform.translate(
                                            offset: Offset(
                                              0,
                                              (1.0 - lyricsLayerOpacity) * 16.0,
                                            ),
                                            child: Listener(
                                              behavior:
                                                  HitTestBehavior.translucent,
                                              onPointerDown: (_) {
                                                _pointerDownControlsWereHidden =
                                                    !_lyricsControlsVisible;
                                                _extendLyricsControlsIfVisible();
                                              },
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.translucent,
                                                onTap: _handleLyricsBlankTap,
                                                child: _buildLyricsPanel(
                                                  context,
                                                  playerState,
                                                  settings,
                                                  fadeToolbarWithControls: true,
                                                  includeHeaderActions: true,
                                                  controlsBottomInset:
                                                      _lyricsControlsVisible
                                                      ? ((showWebVolumeBar
                                                                ? 256.0
                                                                : 216.0) +
                                                            safePadding.bottom)
                                                      : (64.0 +
                                                            safePadding.bottom),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    child: Listener(
                                      behavior: HitTestBehavior.translucent,
                                      onPointerDown: (_) =>
                                          _extendLyricsControlsIfVisible(),
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.translucent,
                                        onVerticalDragStart: (_) =>
                                            _handleMainBodyVerticalStart(
                                              isWide: false,
                                            ),
                                        onVerticalDragUpdate: (details) =>
                                            _handleMainBodyVerticalUpdate(
                                              details,
                                              viewportHeight:
                                                  viewportSize.height,
                                              drawerTravel: drawerTravel,
                                              overlay: overlay,
                                              // 歌詞表示中は上スワイプでキューを出さない（下スワイプで閉じるのみ）
                                              allowOpenDrawer: false,
                                              isWide: false,
                                              mobileGeom: geom,
                                            ),
                                        onVerticalDragEnd: (details) =>
                                            _handleMainBodyVerticalEnd(
                                              details,
                                              overlay: overlay,
                                              drawerTravel: drawerTravel,
                                              isWide: false,
                                              mobileGeom: geom,
                                            ),
                                        onVerticalDragCancel: () =>
                                            _handleMainBodyVerticalCancel(
                                              overlay: overlay,
                                              drawerTravel: drawerTravel,
                                              isWide: false,
                                              mobileGeom: geom,
                                            ),
                                        child: DecoratedBox(
                                          key: const Key(
                                            'lyrics_floating_controls_backdrop',
                                          ),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: [
                                                Colors.transparent,
                                                Colors.black.withValues(
                                                  alpha: 0.36,
                                                ),
                                                Colors.black.withValues(
                                                  alpha: 0.56,
                                                ),
                                              ],
                                              stops: const [0.0, 0.40, 1.0],
                                            ),
                                          ),
                                          child: Padding(
                                            padding: EdgeInsets.fromLTRB(
                                              24,
                                              12,
                                              24,
                                              safePadding.bottom + 10,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                // 歌詞・キュー・関連アイコン列は常に表示・タップ可能に保つ
                                                KeyedSubtree(
                                                  key: const Key(
                                                    'lyrics_always_visible_actions',
                                                  ),
                                                  child: _buildBottomActionBar(
                                                    overlay,
                                                  ),
                                                ),
                                                IgnorePointer(
                                                  ignoring:
                                                      !_lyricsControlsVisible,
                                                  child: AnimatedOpacity(
                                                    key: const Key(
                                                      'lyrics_floating_controls',
                                                    ),
                                                    opacity:
                                                        _lyricsControlsVisible
                                                        ? 1.0
                                                        : 0.0,
                                                    duration: AppMotion.medium,
                                                    curve: AppMotion.standard,
                                                    child: AnimatedSize(
                                                      duration:
                                                          AppMotion.medium,
                                                      curve: AppMotion.standard,
                                                      alignment:
                                                          Alignment.topCenter,
                                                      child:
                                                          _lyricsControlsVisible
                                                          ? Column(
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              children: [
                                                                const SizedBox(
                                                                  height: 14,
                                                                ),
                                                                _buildScrubBar(
                                                                  context,
                                                                  playerState,
                                                                ),
                                                                const SizedBox(
                                                                  height: 18,
                                                                ),
                                                                _buildTransportControls(
                                                                  context,
                                                                  playerState,
                                                                  appleLyricsStyle:
                                                                      true,
                                                                ),
                                                                if (showWebVolumeBar) ...[
                                                                  const SizedBox(
                                                                    height: 10,
                                                                  ),
                                                                  _buildWebVolumeBar(
                                                                    context,
                                                                    playerState,
                                                                    keyPrefix: 'lyrics',
                                                                  ),
                                                                ],
                                                              ],
                                                            )
                                                          : const SizedBox(
                                                              width: double
                                                                  .infinity,
                                                              height: 0,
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
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (isDrawerActive)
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
                              child: FittedBox(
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
                        left: 0,
                        right: 0,
                        top: 0,
                        height: geom.halfArtHeight,
                        child: IgnorePointer(
                          ignoring: halfHeroOpacity < 0.15,
                          child: Opacity(
                            opacity: halfHeroOpacity,
                            child: GestureDetector(
                              key: const Key('queue_half_artwork_hero'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _closeDrawer,
                              child: HorizontalTrackSwipe(
                                key: const Key('queue_half_artwork_swipe'),
                                offset: _mobileQueueSwipe,
                                onSwipe: _handleTrackSwipe,
                                willChangeTrack: _willTrackSwipeChangeTrack,
                                travel: 140,
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: SizedBox(
                                    height: 88.0,
                                    width: double.infinity,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Colors.transparent,
                                            Colors.black.withValues(
                                              alpha: 0.78,
                                            ),
                                          ],
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          16,
                                          16,
                                          20,
                                        ),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.end,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              track.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.white,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              track.artist.isEmpty
                                                  ? 'YouTube Music'
                                                  : track.artist,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: Colors.white.withValues(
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
                            ),
                          ),
                        ),
                      ),
                    if (showArtworkLayer)
                      Positioned(
                        key: const ValueKey('mobile_stage_controls_dock'),
                        left: 0,
                        right: 0,
                        top: dockTop,
                        child: ExcludeSemantics(
                          excluding: dockOpacity <= 0.05,
                          child: IgnorePointer(
                            ignoring:
                                dockOpacity <= 0.15 || lyricsProgress >= 0.5,
                            child: Opacity(
                              opacity: dockOpacity,
                              child: Column(
                                key: const Key('player_controls_dock'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: scrubHPad,
                                    ),
                                    child: _buildScrubBar(
                                      context,
                                      playerState,
                                      timeLabelsOpacity: timeLabelsOpacity,
                                      timeLabelsHeightFactor:
                                          timeLabelsHeightFactor,
                                      barRadius: scrubRadius,
                                    ),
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
                        height: 60,
                        child: IgnorePointer(
                          ignoring: fullMiniOpacity < 0.25,
                          child: Opacity(
                            opacity: fullMiniOpacity,
                            child: GestureDetector(
                              key: const Key('queue_full_mini_bar'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _closeDrawer,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                child: Row(
                                  children: [
                                    // サムネイル（別レイヤーのモーフアートワーク）と曲名を横スワイプで曲送り
                                    Expanded(
                                      child: HorizontalTrackSwipe(
                                        key: const Key(
                                          'queue_full_mini_bar_swipe',
                                        ),
                                        offset: _mobileQueueSwipe,
                                        onSwipe: _handleTrackSwipe,
                                        willChangeTrack:
                                            _willTrackSwipeChangeTrack,
                                        child: Row(
                                          children: [
                                            const SizedBox(
                                              width: 40,
                                              height: 40,
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: SmoothContentSwitcher(
                                                duration: const Duration(
                                                  milliseconds: 220,
                                                ),
                                                beginOffset: const Offset(
                                                  0.05,
                                                  0,
                                                ),
                                                alignment: Alignment.centerLeft,
                                                child: Column(
                                                  key: ValueKey<String>(
                                                    'drawer_meta_${track.videoId}:${track.title}',
                                                  ),
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      track.title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                    Text(
                                                      track.artist.isEmpty
                                                          ? 'YouTube Music'
                                                          : track.artist,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.white
                                                            .withValues(
                                                              alpha: 0.7,
                                                            ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    TactileScaleTap(
                                      pressedScale: 0.90,
                                      child: IconButton(
                                        tooltip: playerState.isPlaying
                                            ? '一時停止'
                                            : '再生',
                                        onPressed: () => unawaited(
                                          controller.togglePlayPause(),
                                        ),
                                        icon: AnimatedSwitcher(
                                          duration: const Duration(
                                            milliseconds: 160,
                                          ),
                                          switchInCurve: AppMotion.standard,
                                          switchOutCurve: const Threshold(1.0),
                                          transitionBuilder:
                                              (child, animation) {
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
                                          child: Icon(
                                            playerState.isPlaying
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded,
                                            key: ValueKey<bool>(
                                              playerState.isPlaying,
                                            ),
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                    TactileScaleTap(
                                      pressedScale: 0.90,
                                      child: IconButton(
                                        tooltip: '次の曲',
                                        onPressed: () =>
                                            unawaited(controller.skipToNext()),
                                        icon: const Icon(
                                          Icons.skip_next_rounded,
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
                    if (isModeFlying)
                      Positioned.fromRect(
                        key: const ValueKey('lyrics_mode_flying_artwork'),
                        rect: modeArtRect,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                modeArtRadius,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: 0.48 * (1.0 - lyricsCurve * 0.5),
                                  ),
                                  blurRadius: lerpDouble(28, 8, lyricsCurve)!,
                                  offset: Offset(
                                    0,
                                    lerpDouble(12, 4, lyricsCurve)!,
                                  ),
                                ),
                              ],
                            ),
                            child: YtmArtwork(
                              artworkUrl:
                                  ref.watch(
                                    downloadControllerProvider.select(
                                      (s) =>
                                          s.offlineArtworkUrlFor(track.videoId),
                                    ),
                                  ) ??
                                  track.artworkUrl,
                              size: modeArtRect.width,
                              networkSize: 544,
                              borderRadius: BorderRadius.circular(
                                modeArtRadius,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (!overlay.showLyrics || isDrawerActive)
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
        settings.lowPowerMode ||
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
    final targetSheetTintAlpha = isSolidGlassPlatform ? 0.92 : 0.62;
    final sheetTintAlpha = lerpDouble(0.0, targetSheetTintAlpha, openBlend)!;
    final sheetBorderAlpha = lerpDouble(0.0, 0.16, openBlend)!;
    final expandedHeaderOpacity = ((v - 0.16) / 0.26).clamp(0.0, 1.0);
    final peekOpacity = (1.0 - (v / 0.20)).clamp(0.0, 1.0);
    final sheetTravel = math.max(1.0, geom.peekSheetTop - geom.fullTop);

    return Positioned(
      left: 0,
      right: 0,
      top: geom.fullTop,
      bottom: 0,
      child: Transform.translate(
        offset: Offset(0, sheetOffsetY),
        child: FrostedGlassSurface(
          key: const Key('queue_sheet_container'),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          blurSigma: 26,
          tintColor: const Color(0xFF101018).withValues(alpha: sheetTintAlpha),
          borderColor: Colors.white.withValues(alpha: sheetBorderAlpha),
          boxShadow: isDrawerActive ? null : const [],
          lowPowerMode: settings.lowPowerMode,
          enableBlur: v >= 0.48 && !settings.lowPowerMode,
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: v < 0.15
                    ? () =>
                          _openDrawer(_drawerTabIndex, targetStage: _drawerHalf)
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
                                            child: const Padding(
                                              padding: EdgeInsets.symmetric(
                                                horizontal: 14,
                                                vertical: 3,
                                              ),
                                              child: Text(
                                                '次に再生',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          )
                                        : Text(
                                            '次に再生',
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
                                        _BottomActionIcon(
                                          buttonKey: const Key(
                                            'drawer_tab_lyrics_btn',
                                          ),
                                          icon: Icons.lyrics_outlined,
                                          tooltip: '歌詞',
                                          active: false,
                                          onPressed: _requestLyricsFromDrawer,
                                        ),
                                        const SizedBox(width: 8),
                                        _BottomActionIcon(
                                          buttonKey: const Key(
                                            'drawer_tab_queue_btn',
                                          ),
                                          icon: Icons.queue_music_rounded,
                                          tooltip: '再生キュー',
                                          active: _drawerTabIndex == 0,
                                          onPressed: () => _selectDrawerTab(0),
                                        ),
                                        const SizedBox(width: 8),
                                        _BottomActionIcon(
                                          buttonKey: const Key(
                                            'drawer_tab_related_btn',
                                          ),
                                          icon: Icons.auto_awesome_rounded,
                                          tooltip: '関連',
                                          active: _drawerTabIndex == 1,
                                          onPressed: () => _selectDrawerTab(1),
                                        ),
                                        const Spacer(),
                                        IconButton(
                                          key: const Key(
                                            'drawer_stage_toggle_btn',
                                          ),
                                          tooltip: v >= 0.75 ? '標準表示' : '全画面表示',
                                          onPressed: _toggleDrawerHalfFull,
                                          icon: Icon(
                                            v >= 0.75
                                                ? Icons.close_fullscreen_rounded
                                                : Icons.open_in_full_rounded,
                                            size: 19,
                                            color: Colors.white.withValues(
                                              alpha: 0.88,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'キューを閉じる',
                                          onPressed: _closeDrawer,
                                          icon: const Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            color: Colors.white,
                                          ),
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
                  child: KeyedSubtree(
                    key: const Key('queue_glass_sheet'),
                    child: Column(
                      children: [
                        const Divider(height: 1, color: Colors.white12),
                        Expanded(
                          child: PageView(
                            controller: _drawerPageController,
                            onPageChanged: (idx) {
                              if (_isSyncingDrawerPage) return;
                              setState(() => _drawerTabIndex = idx);
                            },
                            children: [
                              _buildQueueList(
                                context,
                                playerState,
                                safePadding: safePadding,
                                extraBottomInset: extraBottomInset,
                              ),
                              _buildRelatedList(
                                context,
                                playerState,
                                safePadding: safePadding,
                                extraBottomInset: extraBottomInset,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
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

  Widget _buildTopHeaderBar(
    BuildContext context,
    PlayerQueueState playerState,
    PlayerOverlayController overlay,
    YtmTrack track, {
    required bool showCompactMeta,
    bool hideArtwork = false,
  }) {
    if (showCompactMeta) {
      return SizedBox(
        height: PlayerArtworkLayout.headerHeight,
        child: Row(
          children: [
            // 歌詞表示中は下矢印（閉じる）を出さない。戻る操作は下スワイプ／ヘッダータップ
            const SizedBox(width: PlayerArtworkLayout.lyricsHeaderArtLeft),
            Expanded(
              child: GestureDetector(
                key: const Key('lyrics_compact_header_exit'),
                behavior: HitTestBehavior.opaque,
                onTap: () => overlay.setShowLyrics(false),
                child: HorizontalTrackSwipe(
                  key: const Key('lyrics_compact_header_swipe'),
                  offset: _compactHeaderSwipe,
                  onSwipe: _handleTrackSwipe,
                  willChangeTrack: _willTrackSwipeChangeTrack,
                  child: Row(
                    children: [
                      Opacity(
                        opacity: (widget.hideActiveArtwork || hideArtwork)
                            ? 0.0
                            : 1.0,
                        child: _buildAnimatedArtwork(
                          keyPrefix: 'compact_art',
                          track: track,
                          size: 48,
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SmoothContentSwitcher(
                          duration: const Duration(milliseconds: 220),
                          beginOffset: const Offset(0.05, 0),
                          alignment: Alignment.centerLeft,
                          child: Column(
                            key: ValueKey<String>(
                              '${track.videoId}:${track.title}',
                            ),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      fontSize: 16,
                                      height: 1.2,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                              ),
                              const SizedBox(height: 1),
                              TrackArtistAlbumLine(
                                track: track,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      fontSize: 13.5,
                                      color: Colors.white.withValues(
                                        alpha: 0.68,
                                      ),
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // 操作が自動で消えている間だけ、再生／次へをヘッダー右に出す
            _buildCompactHeaderTransport(
              playerState,
              visible: overlay.showLyrics && !_lyricsControlsVisible,
            ),
            const SizedBox(width: 12),
          ],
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
                SizedBox(
                  width: 40,
                  height: 40,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: '閉じる',
                    onPressed: overlay.collapse,
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 30,
                      color: Colors.white,
                    ),
                  ),
                ),
                const Spacer(),
                _buildPlayerDownloadButton(
                  context,
                  track,
                  frostedCircle: false,
                  buttonKey: const Key('player_download_btn'),
                ),
                SizedBox(
                  width: 40,
                  height: 40,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: '歌詞設定',
                    onPressed: () => unawaited(_showOffsetSheet(context)),
                    icon: Icon(
                      Icons.tune_rounded,
                      size: 22,
                      color: Colors.white.withValues(alpha: 0.88),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 没入型歌詞で操作が消えている間、コンパクトヘッダー右に出す再生／次へ。
  /// 出し入れは幅・透明度・拡大率を同じ値で補間する（下の操作のフェードと同じ時間）。
  Widget _buildCompactHeaderTransport(
    PlayerQueueState playerState, {
    required bool visible,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    return TweenAnimationBuilder<double>(
      key: const Key('lyrics_header_transport'),
      tween: Tween<double>(end: visible ? 1.0 : 0.0),
      duration: AppMotion.medium,
      curve: AppMotion.standard,
      builder: (context, t, child) {
        return IgnorePointer(
          ignoring: t < 0.5,
          child: ExcludeSemantics(
            excluding: t < 0.5,
            child: ClipRect(
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: t,
                child: Opacity(
                  opacity: t,
                  child: Transform.scale(scale: 0.85 + 0.15 * t, child: child),
                ),
              ),
            ),
          ),
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 8),
          TactileScaleTap(
            pressedScale: 0.90,
            child: IconButton(
              key: const Key('lyrics_header_play_btn'),
              tooltip: playerState.isPlaying ? '一時停止' : '再生',
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              onPressed: () => unawaited(controller.togglePlayPause()),
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 160),
                switchInCurve: AppMotion.standard,
                switchOutCurve: const Threshold(1.0),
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
                child: playerState.isLoadingStream
                    ? const SizedBox(
                        key: ValueKey('lyrics_header_loading'),
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        playerState.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey<bool>(playerState.isPlaying),
                        size: 26,
                        color: Colors.white,
                      ),
              ),
            ),
          ),
          TactileScaleTap(
            pressedScale: 0.90,
            child: IconButton(
              key: const Key('lyrics_header_next_btn'),
              tooltip: '次の曲',
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
              onPressed: () => unawaited(controller.skipToNext()),
              icon: const Icon(
                Icons.skip_next_rounded,
                size: 24,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 歌詞ツールバーへ移した「歌詞設定」ボタン（フロスト円）。
  Widget _buildLyricsSettingsCircleButton(BuildContext context, double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white.withValues(
          alpha: AppGlass.isLiquidGlass ? 0.16 : 0.14,
        ),
        shape: BoxShape.circle,
        border: AppGlass.isLiquidGlass
            ? Border.all(
                color: Colors.white.withValues(alpha: 0.30),
                width: 0.9,
              )
            : null,
      ),
      child: IconButton(
        key: const Key('lyrics_settings_btn'),
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(width: size, height: size),
        tooltip: '歌詞設定',
        onPressed: () => unawaited(_showOffsetSheet(context)),
        icon: Icon(Icons.tune_rounded, size: size * 0.53, color: Colors.white),
      ),
    );
  }

  Widget _buildPlayerDownloadButton(
    BuildContext context,
    YtmTrack track, {
    required bool frostedCircle,
    required Key buttonKey,
    double circleSize = 34,
  }) {
    if (!track.isPlayable) {
      return const SizedBox.shrink();
    }
    final isDownloaded = ref.watch(
      downloadControllerProvider.select((s) => s.isDownloaded(track.videoId)),
    );
    final task = ref.watch(
      downloadControllerProvider.select((s) => s.taskFor(track.videoId)),
    );
    final isDownloading =
        task != null &&
        (task.status == DownloadTaskStatus.queued ||
            task.status == DownloadTaskStatus.downloading);

    void onPressed() {
      final dl = ref.read(downloadControllerProvider.notifier);
      if (isDownloaded) {
        unawaited(dl.deleteDownload(track.videoId));
      } else if (isDownloading) {
        dl.cancelDownload(track.videoId);
      } else {
        unawaited(dl.downloadTrack(track));
      }
    }

    final tooltip = isDownloaded
        ? 'ダウンロードを削除'
        : isDownloading
        ? 'ダウンロードをキャンセル'
        : 'オフライン保存（ダウンロード）';

    final frostedIconSize = circleSize * 0.53;
    final Widget iconChild = isDownloading
        ? SizedBox(
            width: frostedCircle ? frostedIconSize - 2 : 18,
            height: frostedCircle ? frostedIconSize - 2 : 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
              value: task.progress > 0.02 ? task.progress : null,
            ),
          )
        : Icon(
            isDownloaded ? Icons.download_done_rounded : Icons.download_rounded,
            size: frostedCircle ? frostedIconSize : 22,
            color: isDownloaded
                ? const Color(0xFF4ADE80)
                : Colors.white.withValues(alpha: frostedCircle ? 1.0 : 0.88),
          );

    if (frostedCircle) {
      return TactileScaleTap(
        pressedScale: 0.88,
        child: Container(
          width: circleSize,
          height: circleSize,
          decoration: BoxDecoration(
            color: isDownloaded
                ? const Color(0xFF4ADE80).withValues(alpha: 0.20)
                : Colors.white.withValues(
                    alpha: AppGlass.isLiquidGlass ? 0.16 : 0.14,
                  ),
            shape: BoxShape.circle,
            border: AppGlass.isLiquidGlass
                ? Border.all(
                    color: Colors.white.withValues(alpha: 0.30),
                    width: 0.9,
                  )
                : null,
          ),
          child: IconButton(
            key: buttonKey,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: circleSize,
              height: circleSize,
            ),
            tooltip: tooltip,
            onPressed: onPressed,
            icon: iconChild,
          ),
        ),
      );
    }

    return TactileScaleTap(
      pressedScale: 0.88,
      child: SizedBox(
        width: 40,
        height: 40,
        child: IconButton(
          key: buttonKey,
          padding: EdgeInsets.zero,
          tooltip: tooltip,
          onPressed: onPressed,
          icon: iconChild,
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
  }) {
    final queue = playerState.queue;
    if (queue.isEmpty) {
      return SizedBox(height: artSize);
    }
    final pageController = _obtainArtworkPageController(
      playerState.currentIndex,
      isWide: isWide,
    );
    final controller = ref.read(playerControllerProvider.notifier);

    void commitPage(int targetIndex) {
      if (_isSyncingArtworkPage) return;
      if (targetIndex < 0 ||
          targetIndex >= queue.length ||
          targetIndex == playerState.currentIndex ||
          targetIndex == _lastSyncedQueueIndex) {
        return;
      }
      _lastSyncedQueueIndex = targetIndex;
      unawaited(controller.playQueueIndex(targetIndex));
    }

    return SizedBox(
      height: artSize,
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
              settledIndex != playerState.currentIndex) {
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
            itemCount: queue.length,
            onPageChanged: (index) {
              if (_isArtworkPointerDown) return;
              commitPage(index);
            },
            itemBuilder: (context, index) {
              final item = queue[index];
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
                child: AnimatedScale(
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
                      // 歌詞切替でサイズが補間されてもバケット・キャッシュキーを固定（飛行/モーフと共有）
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
    bool compactHeight = false,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);

    return SmoothContentSwitcher(
      duration: const Duration(milliseconds: 240),
      beginOffset: const Offset(0.05, 0),
      alignment: centered ? Alignment.center : Alignment.centerLeft,
      child: Row(
        key: ValueKey<String>('${track.videoId}:${track.title}'),
        children: [
          if (centered) const SizedBox(width: 44),
          Expanded(
            child: Column(
              crossAxisAlignment: centered
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  track.title,
                  maxLines: compactHeight ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: centered ? TextAlign.center : TextAlign.start,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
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
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 15,
                    color: Colors.white.withValues(alpha: 0.70),
                  ),
                ),
              ],
            ),
          ),
          if (canEditYtmPlaylists(ref) && track.videoId.isNotEmpty)
            IconButton(
              key: const Key('player_add_to_playlist_btn'),
              tooltip: 'プレイリストに追加',
              onPressed: () =>
                  unawaited(showAddToPlaylistSheet(context, ref, track)),
              icon: Icon(
                Icons.playlist_add_rounded,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          _buildLikeButton(playerState, controller, track),
        ],
      ),
    );
  }

  Widget _buildLikeButton(
    PlayerQueueState playerState,
    dynamic controller,
    YtmTrack track, {
    bool frostedCircle = false,
    double circleSize = 34,
  }) {
    final iconSwitcher = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: AppMotion.standard,
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.72, end: 1.0).animate(animation),
            child: child,
          ),
        );
      },
      child: Icon(
        playerState.isCurrentLiked
            ? Icons.favorite_rounded
            : Icons.favorite_border_rounded,
        key: ValueKey<bool>(playerState.isCurrentLiked),
        size: frostedCircle ? circleSize * 0.53 : 26,
        color: playerState.isCurrentLiked
            ? const Color(0xFFFF4D6D)
            : Colors.white.withValues(alpha: frostedCircle ? 1.0 : 0.88),
      ),
    );

    if (!frostedCircle) {
      return TactileScaleTap(
        pressedScale: 0.88,
        child: SizedBox(
          width: 40,
          height: 40,
          child: IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            tooltip: playerState.isCurrentLiked ? 'いいね解除' : 'いいね',
            onPressed: () => unawaited(controller.toggleLike(track)),
            icon: iconSwitcher,
          ),
        ),
      );
    }

    return TactileScaleTap(
      pressedScale: 0.88,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.standard,
        width: circleSize,
        height: circleSize,
        decoration: BoxDecoration(
          color: playerState.isCurrentLiked
              ? const Color(0xFFFF2D55).withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: IconButton(
          key: const Key('lyrics_like_btn'),
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(
            width: circleSize,
            height: circleSize,
          ),
          tooltip: playerState.isCurrentLiked ? 'いいね解除' : 'いいね',
          onPressed: () => unawaited(controller.toggleLike(track)),
          icon: iconSwitcher,
        ),
      ),
    );
  }

  Widget _buildAnimatedErrorBanner(
    PlayerQueueState playerState, {
    double? maxWidth,
  }) {
    final msg = playerState.errorMessage;
    Widget content = AnimatedSwitcher(
      duration: AppMotion.fast,
      switchInCurve: AppMotion.standard,
      switchOutCurve: AppMotion.exit,
      child: msg == null
          ? const SizedBox.shrink(key: ValueKey('player_error_none'))
          : KeyedSubtree(
              key: ValueKey<String>('player_error_$msg'),
              child: _buildErrorBanner(playerState),
            ),
    );
    if (maxWidth != null) {
      content = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: content,
      );
    }
    return AnimatedSize(
      duration: AppMotion.fast,
      curve: AppMotion.standard,
      alignment: Alignment.topCenter,
      child: content,
    );
  }

  Future<void> _copyDiagnostics() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: DeviceLog.dump()));
    messenger?.showSnackBar(const SnackBar(content: Text('診断ログをコピーしました')));
  }

  Widget _buildErrorBanner(PlayerQueueState playerState) {
    final track = playerState.currentTrack;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: GestureDetector(
        // 長押しで再生経路の診断ログをコピーする（不具合報告用）。
        onLongPress: () => unawaited(_copyDiagnostics()),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFFFF0033).withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: const Color(0xFFFF4D6D).withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: Color(0xFFFF9EB0),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  playerState.errorMessage ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
              ),
              if (track != null)
                IconButton(
                  tooltip: '再試行',
                  onPressed: () => unawaited(
                    ref
                        .read(playerControllerProvider.notifier)
                        .playTrack(track, queue: playerState.queue),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
            ],
          ),
        ),
      ),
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

  Future<void> _handleUnisonVote({
    required int lyricsId,
    required int vote,
    LyricsAttribution? attribution,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await ref
        .read(unisonCommunityProvider.notifier)
        .toggleVote(lyricsId: lyricsId, vote: vote, attribution: attribution);
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Future<void> _handleUnisonRequestLyrics(YtmTrack track) async {
    final messenger = ScaffoldMessenger.of(context);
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
    messenger.showSnackBar(
      SnackBar(
        content: Text(result.message),
        action: result.status == UnisonRequestStatus.alreadyAvailable
            ? SnackBarAction(
                label: '再取得',
                onPressed: () => unawaited(controller.retryCurrentLyrics()),
              )
            : null,
      ),
    );
  }

  Future<void> _showUnisonReportDialog({
    required int lyricsId,
    LyricsAttribution? attribution,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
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
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Widget _buildLyricsPanel(
    BuildContext context,
    PlayerQueueState playerState,
    LyricsSettingsState settings, {
    required bool fadeToolbarWithControls,
    double controlsBottomInset = 24.0,
    bool includeHeaderActions = false,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    final outcome = playerState.lyricsOutcome;
    final positionNotifier = ref.watch(playerPositionNotifierProvider);
    final unisonState = ref.watch(unisonCommunityProvider);
    final currentTrack = playerState.currentTrack;

    // ツールバーは歌詞の状態（取得中・なし・あり）が切り替わっても同じ位置に残す
    LyricsDocument? toolbarDoc;
    int? toolbarUnisonLyricsId;
    UnisonVoteUiState? toolbarVoteState;

    final Widget innerChild;
    if (playerState.isLoadingLyrics) {
      innerChild = const Center(
        key: ValueKey('lyrics_loading'),
        child: CircularProgressIndicator(),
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
      innerChild = Center(
        key: const ValueKey('lyrics_empty'),
        child: Padding(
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
              const Text('この楽曲の歌詞はまだ登録されていません', textAlign: TextAlign.center),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton.filledTonal(
                    tooltip: '歌詞を再検索',
                    onPressed: () => unawaited(controller.retryCurrentLyrics()),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  if (canRequest && currentTrack != null)
                    FilledButton.tonalIcon(
                      key: const Key('lyrics_unison_request_btn'),
                      onPressed: (reqState.isSubmitting || reqState.isRequested)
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
                            ? '送信中...'
                            : reqState.isRequested
                            ? (reqState.requestCount != null
                                  ? 'リクエスト済み (${reqState.requestCount}件)'
                                  : 'リクエスト済み')
                            : 'BetterLyrics に歌詞をリクエスト',
                      ),
                    ),
                ],
              ),
            ],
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

      toolbarDoc = doc;
      toolbarUnisonLyricsId = unisonLyricsId;
      toolbarVoteState = voteState;
      innerChild = Column(
        key: ValueKey<String>('lyrics_doc_${doc.videoId}_${doc.source.name}'),
        children: [
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                final isUserDrag =
                    (notification is ScrollStartNotification &&
                        notification.dragDetails != null) ||
                    (notification is UserScrollNotification &&
                        notification.direction != ScrollDirection.idle);
                if (isUserDrag) {
                  _revealLyricsControls();
                }
                return false;
              },
              child: LyricsView(
                document: doc,
                positionMsListenable: positionNotifier,
                offsetMs: settings.effectiveOffsetMs,
                showTranslation: settings.showTranslation,
                showTransliteration: settings.showTransliteration,
                lowPowerMode: settings.lowPowerMode,
                fontScale: settings.fontScale,
                mainFontWeight: settings.fontWeight.mainWeight,
                bgFontWeight: settings.fontWeight.backgroundWeight,
                subtextScale: settings.subtextScale,
                romanOnly: settings.effectiveRomanOnly,
                controlsBottomInset: controlsBottomInset,
                onSeekToMs: (ms) {
                  // 操作UIが消えている間の歌詞タップは、まず操作UIを出すだけ。
                  // シークは操作UI表示中の明示的なタップでのみ行う。
                  if (fadeToolbarWithControls &&
                      (_pointerDownControlsWereHidden ||
                          !_lyricsControlsVisible)) {
                    _revealLyricsControls();
                    return;
                  }
                  _revealLyricsControls();
                  unawaited(controller.seekToMs(ms));
                },
                onRetryFetch: () => unawaited(controller.retryCurrentLyrics()),
                unisonUserVote: voteState?.userVote,
                unisonScore: voteState?.score,
                unisonVoteCount: voteState?.voteCount,
                isUnisonVoting: voteState?.isSubmitting ?? false,
                hasUnisonReported: voteState?.hasReported ?? false,
                onUnisonVoteUp: unisonLyricsId == null
                    ? null
                    : () => unawaited(
                        _handleUnisonVote(
                          lyricsId: unisonLyricsId,
                          vote: 1,
                          attribution: doc.attribution,
                        ),
                      ),
                onUnisonVoteDown: unisonLyricsId == null
                    ? null
                    : () => unawaited(
                        _handleUnisonVote(
                          lyricsId: unisonLyricsId,
                          vote: -1,
                          attribution: doc.attribution,
                        ),
                      ),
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
          ),
        ],
      );
    }

    final content = SmoothContentSwitcher(
      alignment: Alignment.topCenter,
      child: innerChild,
    );
    if (toolbarDoc == null && !includeHeaderActions) {
      return content;
    }

    final toolbar = _buildLyricsIconToolbar(
      context,
      toolbarDoc,
      settings,
      playerState,
      unisonLyricsId: toolbarUnisonLyricsId,
      voteState: toolbarVoteState,
      includeHeaderActions: includeHeaderActions,
    );
    return Column(
      children: [
        if (fadeToolbarWithControls)
          IgnorePointer(
            ignoring: !_lyricsControlsVisible,
            child: AnimatedOpacity(
              key: const Key('lyrics_toolbar_fade'),
              opacity: _lyricsControlsVisible ? 1.0 : 0.0,
              duration: AppMotion.medium,
              curve: AppMotion.standard,
              child: toolbar,
            ),
          )
        else
          toolbar,
        Expanded(child: content),
      ],
    );
  }

  Future<void> _handleSelectLyricsProvider(
    LyricsProviderType? providerType,
  ) async {
    _revealLyricsControls();
    final messenger = ScaffoldMessenger.of(context);
    final found = await ref
        .read(playerControllerProvider.notifier)
        .selectLyricsProvider(providerType);
    if (!mounted) return;
    if (providerType != null && !found) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${providerType.displayName} にはこの曲の歌詞が見つかりませんでした'),
        ),
      );
    }
  }

  Widget _buildLyricsIconToolbar(
    BuildContext context,
    LyricsDocument? doc,
    LyricsSettingsState settings,
    PlayerQueueState playerState, {
    int? unisonLyricsId,
    UnisonVoteUiState? voteState,
    bool includeHeaderActions = false,
  }) {
    final settingsNotifier = ref.read(lyricsSettingsProvider.notifier);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = playerState.currentTrack;
    // モバイルの没入型歌詞: 使用頻度の低い 5 アイコンは「…」の下の行にしまう
    final useOverflow = includeHeaderActions && track != null;
    final hasVotes = doc != null && unisonLyricsId != null;
    final mainIconCount =
        (hasVotes ? 2 : 0) +
        (doc != null ? (useOverflow ? 2 : 4) : 0) +
        (useOverflow ? 1 : 0);
    final expanded = useOverflow && _lyricsToolbarExpanded;

    return LayoutBuilder(
      builder: (context, constraints) {
        final style = _LyricsToolbarStyle.resolve(
          maxWidth: constraints.maxWidth,
          iconCount: mainIconCount,
          hasSourceChip: doc != null,
        );

        Widget toolIcon({
          Key? buttonKey,
          required IconData icon,
          required String tooltip,
          required bool active,
          Color? activeColor,
          required VoidCallback? onPressed,
        }) {
          return _PlayerToolbarIcon(
            buttonKey: buttonKey,
            icon: icon,
            tooltip: tooltip,
            active: active,
            activeColor: activeColor,
            onPressed: onPressed,
            size: style.iconSize,
            gap: style.gap,
          );
        }

        final leading = doc == null
            ? const SizedBox.shrink()
            : Row(
                key: ValueKey<String>(
                  'lyrics_toolbar_leading_${doc.videoId}_${doc.source.name}_${unisonLyricsId ?? ''}',
                ),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: _LyricsSourceChip(
                      doc: doc,
                      height: style.iconSize,
                      iconOnly: !style.chipShowsText,
                      providerOrder: settings.providerOrder,
                      disabledProviders: settings.disabledProviders,
                      canSwitchProvider:
                          !playerState.isLoadingLyrics &&
                          doc.source != LyricsProviderType.sample &&
                          track != null &&
                          track.isPlayable,
                      onMenuOpened: _revealLyricsControls,
                      onSelectProvider: (selected) =>
                          unawaited(_handleSelectLyricsProvider(selected)),
                      onOpenOrderSettings: () {
                        _revealLyricsControls();
                        unawaited(
                          showAccountSheet(
                            context,
                            openLyricsProviderOrder: true,
                          ),
                        );
                      },
                    ),
                  ),
                  if (hasVotes) ...[
                    toolIcon(
                      buttonKey: const Key('lyrics_unison_upvote_btn'),
                      icon: voteState?.userVote == 1
                          ? Icons.thumb_up_rounded
                          : Icons.thumb_up_outlined,
                      tooltip: voteState?.userVote == 1
                          ? '高評価を取り消す'
                          : 'Unison 歌詞を高評価',
                      active: voteState?.userVote == 1,
                      activeColor: const Color(0xFF4ADE80),
                      onPressed: voteState?.isSubmitting == true
                          ? null
                          : () {
                              _revealLyricsControls();
                              unawaited(
                                _handleUnisonVote(
                                  lyricsId: unisonLyricsId,
                                  vote: 1,
                                  attribution: doc.attribution,
                                ),
                              );
                            },
                    ),
                    toolIcon(
                      buttonKey: const Key('lyrics_unison_downvote_btn'),
                      icon: voteState?.userVote == -1
                          ? Icons.thumb_down_rounded
                          : Icons.thumb_down_outlined,
                      tooltip: voteState?.userVote == -1
                          ? '低評価を取り消す'
                          : 'Unison 歌詞を低評価',
                      active: voteState?.userVote == -1,
                      activeColor: const Color(0xFFF87171),
                      onPressed: voteState?.isSubmitting == true
                          ? null
                          : () {
                              _revealLyricsControls();
                              unawaited(
                                _handleUnisonVote(
                                  lyricsId: unisonLyricsId,
                                  vote: -1,
                                  attribution: doc.attribution,
                                ),
                              );
                            },
                    ),
                  ],
                ],
              );

        final translateIcon = toolIcon(
          icon: Icons.translate_rounded,
          tooltip: '対訳',
          active: settings.showTranslation,
          onPressed: () {
            settingsNotifier.toggleTranslation();
            unawaited(controller.refreshCurrentLyricsEnhancement());
          },
        );
        final transliterationIcon = toolIcon(
          icon: Icons.abc_rounded,
          tooltip: '読み・ローマ字',
          active: settings.showTransliteration,
          onPressed: () {
            settingsNotifier.toggleTransliteration();
            unawaited(controller.refreshCurrentLyricsEnhancement());
          },
        );
        final lowPowerIcon = toolIcon(
          icon: Icons.eco_rounded,
          tooltip: '省電力モード',
          active: settings.lowPowerMode,
          onPressed: settingsNotifier.toggleLowPowerMode,
        );
        final retryIcon = toolIcon(
          icon: Icons.refresh_rounded,
          tooltip: '再取得',
          active: false,
          onPressed: playerState.isLoadingLyrics
              ? null
              : () => unawaited(controller.retryCurrentLyrics()),
        );

        final mainRow = Padding(
          padding: EdgeInsets.fromLTRB(
            style.horizontalPadding,
            2,
            style.horizontalPadding,
            2,
          ),
          child: SizedBox(
            height: style.iconSize,
            child: Row(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: AppMotion.medium,
                    switchInCurve: AppMotion.standard,
                    switchOutCurve: AppMotion.standard,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [...previous, ?current],
                    ),
                    child: leading,
                  ),
                ),
                if (doc != null) ...[
                  translateIcon,
                  transliterationIcon,
                  if (!useOverflow) ...[lowPowerIcon, retryIcon],
                ],
                if (useOverflow)
                  _LyricsToolbarMoreButton(
                    expanded: expanded,
                    size: style.iconSize,
                    gap: style.gap,
                    onPressed: _toggleLyricsToolbarExpanded,
                  ),
              ],
            ),
          ),
        );

        if (!useOverflow) {
          return KeyedSubtree(
            key: const Key('lyrics_icon_toolbar'),
            child: mainRow,
          );
        }

        // 「…」で開く 2 段目（省電力・再取得・ダウンロード・いいね・歌詞設定）
        final overflowRow = Padding(
          padding: EdgeInsets.fromLTRB(
            style.horizontalPadding,
            4,
            style.horizontalPadding,
            2,
          ),
          child: SizedBox(
            key: const Key('lyrics_toolbar_more_row'),
            height: style.iconSize,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (doc != null) ...[lowPowerIcon, retryIcon],
                SizedBox(width: style.gap),
                _buildPlayerDownloadButton(
                  context,
                  track,
                  frostedCircle: true,
                  circleSize: style.iconSize,
                  buttonKey: const Key('lyrics_download_btn'),
                ),
                SizedBox(width: style.gap),
                _buildLikeButton(
                  playerState,
                  controller,
                  track,
                  frostedCircle: true,
                  circleSize: style.iconSize,
                ),
                SizedBox(width: style.gap),
                _buildLyricsSettingsCircleButton(context, style.iconSize),
              ],
            ),
          ),
        );

        return Column(
          key: const Key('lyrics_icon_toolbar'),
          mainAxisSize: MainAxisSize.min,
          children: [
            mainRow,
            // 開閉は高さ・透明度・位置を同じ値で補間する（閉じている間は押せない）
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: expanded ? 1.0 : 0.0),
              duration: AppMotion.medium,
              curve: AppMotion.standard,
              child: overflowRow,
              builder: (context, t, child) {
                return IgnorePointer(
                  ignoring: t < 0.5,
                  child: ExcludeSemantics(
                    excluding: t < 0.5,
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: t,
                        child: Opacity(
                          opacity: t,
                          child: Transform.translate(
                            offset: Offset(0, -10.0 * (1.0 - t)),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  void _toggleLyricsToolbarExpanded() {
    setState(() => _lyricsToolbarExpanded = !_lyricsToolbarExpanded);
    _revealLyricsControls();
  }

  Widget _buildBottomActionBar(PlayerOverlayController overlay) {
    final speed = ref.watch(playbackSpeedProvider);
    final hasCustomSpeed =
        (speed - PlaybackSpeedNotifier.defaultSpeed).abs() > 0.001;
    return AnimatedBuilder(
      animation: _drawerController,
      builder: (context, _) {
        final isQueueOpen =
            _drawerController.value > 0.25 && _drawerTabIndex == 0;
        final isRelatedOpen =
            _drawerController.value > 0.25 && _drawerTabIndex == 1;

        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _BottomActionIcon(
              buttonKey: const Key('player_lyrics_toggle_btn'),
              icon: overlay.showLyrics
                  ? Icons.lyrics_rounded
                  : Icons.lyrics_outlined,
              tooltip: context.l10n.playerTabLyrics,
              active: overlay.showLyrics,
              onPressed: overlay.toggleLyrics,
            ),
            _BottomActionIcon(
              buttonKey: const Key('player_queue_btn'),
              icon: Icons.queue_music_rounded,
              tooltip: context.l10n.playerTabUpNext,
              active: isQueueOpen,
              onPressed: () => _requestDrawer(0),
            ),
            _BottomActionIcon(
              buttonKey: const Key('player_related_btn'),
              icon: Icons.auto_awesome_rounded,
              tooltip: context.l10n.playerTabRelated,
              active: isRelatedOpen,
              onPressed: () => _requestDrawer(1),
            ),
            Tooltip(
              message:
                  '${context.l10n.settingsPlaybackSpeedTitle} (${formatPlaybackSpeed(speed)})',
              child: SizedBox(
                height: 36,
                child: InkResponse(
                  key: const Key('player_speed_btn'),
                  onTap: () => unawaited(showPlaybackSpeedSheet(context)),
                  radius: 22,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: hasCustomSpeed
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                formatPlaybackSpeed(speed),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            )
                          : Icon(
                              Icons.speed_rounded,
                              size: 24,
                              color: Colors.white.withValues(alpha: 0.62),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildQueueRelatedOverlay(
    BuildContext context, {
    required Size viewportSize,
    required EdgeInsets safePadding,
    required double drawerTravel,
    required bool isWide,
    required PlayerOverlayController overlay,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required YtmTrack track,
  }) {
    if (!isWide) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: _drawerController,
      builder: (context, _) {
        final v = _drawerController.value.clamp(0.0, 1.0);
        if (v <= 0.005) {
          return const SizedBox.shrink();
        }

        final controller = ref.read(playerControllerProvider.notifier);
        final fullTop = safePadding.top + 64.0;
        final sheetTop = lerpDouble(viewportSize.height, fullTop, v)!;
        final sheetOffsetY = sheetTop - fullTop;
        final extraBottomInset = sheetOffsetY.clamp(0.0, viewportSize.height);
        final scrimAlpha = 0.58 * v;
        final fullMiniOpacity = ((v - 0.45) / 0.55).clamp(0.0, 1.0);

        final fullMiniBar = GestureDetector(
          key: const Key('queue_full_mini_bar'),
          behavior: HitTestBehavior.opaque,
          onTap: _closeDrawer,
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
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Expanded(
                  child: HorizontalTrackSwipe(
                    key: const Key('wide_queue_mini_bar_swipe'),
                    offset: _wideQueueSwipe,
                    onSwipe: _handleTrackSwipe,
                    willChangeTrack: _willTrackSwipeChangeTrack,
                    child: Row(
                      children: [
                        _buildAnimatedArtwork(
                          keyPrefix: 'drawer_art',
                          track: track,
                          size: 40,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SmoothContentSwitcher(
                            duration: const Duration(milliseconds: 220),
                            beginOffset: const Offset(0.05, 0),
                            alignment: Alignment.centerLeft,
                            child: Column(
                              key: ValueKey<String>(
                                'drawer_meta_${track.videoId}:${track.title}',
                              ),
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  track.artist.isEmpty
                                      ? 'YouTube Music'
                                      : track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white.withValues(alpha: 0.7),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                TactileScaleTap(
                  pressedScale: 0.90,
                  child: IconButton(
                    tooltip: playerState.isPlaying ? '一時停止' : '再生',
                    onPressed: () => unawaited(controller.togglePlayPause()),
                    icon: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 160),
                      switchInCurve: AppMotion.standard,
                      switchOutCurve: const Threshold(1.0),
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
                      child: Icon(
                        playerState.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey<bool>(playerState.isPlaying),
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                TactileScaleTap(
                  pressedScale: 0.90,
                  child: IconButton(
                    tooltip: '次の曲',
                    onPressed: () => unawaited(controller.skipToNext()),
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        // 条件付きの子（ミニバー）の出入りで後続の要素が作り直されると、
        // ドラッグ中のシートのヘッダー GestureDetector が破棄されて
        // ジェスチャーが途切れる。キーで要素を固定する。
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              key: const ValueKey('wide_drawer_scrim'),
              child: GestureDetector(
                onTap: _closeDrawer,
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: scrimAlpha),
                ),
              ),
            ),
            if (fullMiniOpacity > 0.01)
              Positioned(
                key: const ValueKey('wide_drawer_full_mini'),
                left: 0,
                right: 0,
                top: safePadding.top,
                height: 60,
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
                child: FrostedGlassSurface(
                  key: const Key('queue_glass_sheet'),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(26),
                  ),
                  blurSigma: 26,
                  tintColor: const Color(0xFF101018)
                      .withValues(alpha: settings.lowPowerMode ? 0.90 : 0.62),
                  borderColor: Colors.white.withValues(alpha: 0.16),
                  lowPowerMode: settings.lowPowerMode,
                  enableBlur: v >= 0.48 && !settings.lowPowerMode,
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
                        child: SizedBox(
                          height: 68,
                          child: Column(
                            children: [
                              const SizedBox(height: 10),
                              Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.28),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      _BottomActionIcon(
                                        buttonKey: const Key(
                                          'drawer_tab_lyrics_btn',
                                        ),
                                        icon: Icons.lyrics_outlined,
                                        tooltip: context.l10n.playerTabLyrics,
                                        active: false,
                                        onPressed: _requestLyricsFromDrawer,
                                      ),
                                      const SizedBox(width: 8),
                                      _BottomActionIcon(
                                        buttonKey: const Key(
                                          'drawer_tab_queue_btn',
                                        ),
                                        icon: Icons.queue_music_rounded,
                                        tooltip: context.l10n.playerTabUpNext,
                                        active: _drawerTabIndex == 0,
                                        onPressed: () => _selectDrawerTab(0),
                                      ),
                                      const SizedBox(width: 8),
                                      _BottomActionIcon(
                                        buttonKey: const Key(
                                          'drawer_tab_related_btn',
                                        ),
                                        icon: Icons.auto_awesome_rounded,
                                        tooltip: context.l10n.playerTabRelated,
                                        active: _drawerTabIndex == 1,
                                        onPressed: () => _selectDrawerTab(1),
                                      ),
                                      const Spacer(),
                                      IconButton(
                                        tooltip: context.l10n.commonClose,
                                        onPressed: _closeDrawer,
                                        icon: const Icon(
                                          Icons.keyboard_arrow_down_rounded,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: Colors.white12),
                      Expanded(
                        child: PageView(
                          controller: _drawerPageController,
                          onPageChanged: (idx) {
                            if (_isSyncingDrawerPage) return;
                            setState(() => _drawerTabIndex = idx);
                          },
                          children: [
                            _buildQueueList(
                              context,
                              playerState,
                              safePadding: safePadding,
                              extraBottomInset: extraBottomInset,
                            ),
                            _buildRelatedList(
                              context,
                              playerState,
                              safePadding: safePadding,
                              extraBottomInset: extraBottomInset,
                            ),
                          ],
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

  Widget _buildQueueList(
    BuildContext context,
    PlayerQueueState playerState, {
    required EdgeInsets safePadding,
    double extraBottomInset = 0.0,
  }) {
    final queue = playerState.queue;
    final controller = ref.read(playerControllerProvider.notifier);
    final canClearUpcoming =
        playerState.currentIndex >= 0 &&
        playerState.currentIndex < queue.length - 1;
    final repeatLabel = switch (playerState.repeatMode) {
      PlayerRepeatMode.off => 'リピート',
      PlayerRepeatMode.all => '全曲リピート',
      PlayerRepeatMode.one => '1曲リピート',
    };

    final quickControls = Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: Row(
        children: [
          _QueueControlPill(
            buttonKey: const Key('queue_shuffle_pill'),
            icon: Icons.shuffle_rounded,
            label: 'シャッフル',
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
            label: '次をクリア',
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
          const Expanded(child: Center(child: Text('再生キューは空です'))),
        ],
      );
    }
    final autoplayOn = ref.watch(autoplayProvider);
    final autoplayTracks = playerState.autoplayTracks;
    final autoplayNote = !autoplayOn
        ? null
        : playerState.repeatMode != PlayerRepeatMode.off
        ? 'リピート中は自動再生しません'
        : playerState.shuffle
        ? 'シャッフル中は自動再生しません'
        : null;

    return Column(
      children: [
        quickControls,
        const Divider(height: 1, color: Colors.white10),
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.fromLTRB(
              0,
              6,
              0,
              math.max(24.0, safePadding.bottom + 24.0) + extraBottomInset,
            ),
            itemCount: queue.length + 1 + autoplayTracks.length,
            itemBuilder: (context, index) {
              if (index == queue.length) {
                return _buildAutoplayHeader(autoplayOn, autoplayNote);
              }
              if (index > queue.length) {
                final autoIndex = index - queue.length - 1;
                return Opacity(
                  key: ValueKey<String>('queue_autoplay_item_$autoIndex'),
                  opacity: 0.55,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: YtmTrackTile(
                      track: autoplayTracks[autoIndex],
                      openPlayerOnPlay: false,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      onTap: () {
                        unawaited(controller.playAutoplayIndex(autoIndex));
                        _closeDrawer();
                      },
                    ),
                  ),
                );
              }
              final item = queue[index];
              final isActive = index == playerState.currentIndex;
              return AnimatedContainer(
                duration: AppMotion.fast,
                curve: AppMotion.standard,
                margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  onTap: () {
                    unawaited(controller.playQueueIndex(index));
                    _closeDrawer();
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// キューの末尾の「自動再生」スイッチ（公式と同じ位置）。
  Widget _buildAutoplayHeader(bool enabled, String? note) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '自動再生',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  note ?? '関連するコンテンツを最後に追加します',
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
    final Widget content;
    if (playerState.isLoadingRelated) {
      content = const Center(
        key: ValueKey('related_loading'),
        child: CircularProgressIndicator(),
      );
    } else if (playerState.relatedShelves.isEmpty) {
      content = Center(
        key: const ValueKey('related_empty'),
        child: Text(
          '関連する楽曲・プレイリストはありません',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
        ),
      );
    } else {
      content = ListView.builder(
        key: ValueKey<String>(
          'related_data_${playerState.relatedShelves.length}',
        ),
        padding: EdgeInsets.only(
          bottom: math.max(24.0, safePadding.bottom + 12.0) + extraBottomInset,
        ),
        itemCount: playerState.relatedShelves.length,
        itemBuilder: (context, index) {
          return StaggeredFadeSlide(
            index: index.clamp(0, 5),
            beginOffset: const Offset(0, 0.04),
            child: YtmShelfSection(
              shelf: playerState.relatedShelves[index],
              openPlayerOnPlay: false,
              onTrackPlayed: _closeDrawer,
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
  }) {
    final positionNotifier = ref.watch(playerPositionNotifierProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final durationMs = playerState.durationMs;

    return ValueListenableBuilder<int>(
      valueListenable: positionNotifier,
      builder: (context, posMs, _) {
        final hasDuration = durationMs > 0;
        final maxMs = hasDuration ? durationMs.toDouble() : 1.0;
        final sliderVal = hasDuration
            ? (_draggingSliderMs ?? posMs.toDouble()).clamp(0.0, maxMs)
            : 0.0;
        final displayPosMs = hasDuration
            ? sliderVal.round()
            : (posMs < 0 ? 0 : posMs);
        final progress = hasDuration
            ? (sliderVal / maxMs).clamp(0.0, 1.0)
            : 0.0;
        final remainingText = hasDuration
            ? '-${_formatTimeMs(math.max(0, durationMs - displayPosMs))}'
            : '0:00';

        return _AppleCapsuleScrubBar(
          key: const Key('player_capsule_scrub_bar'),
          progress: progress,
          isScrubbing: _draggingSliderMs != null,
          enabled: hasDuration,
          elapsedText: _formatTimeMs(displayPosMs),
          remainingText: remainingText,
          timeLabelsOpacity: timeLabelsOpacity,
          timeLabelsHeightFactor: timeLabelsHeightFactor,
          barRadius: barRadius,
          onScrubStart: (ratio) {
            if (!hasDuration) return;
            _isDraggingScrub = true;
            setState(() => _draggingSliderMs = ratio * maxMs);
            _syncLyricsAutoFadeRule();
          },
          onScrubUpdate: (ratio) {
            if (!hasDuration) return;
            setState(() => _draggingSliderMs = ratio * maxMs);
          },
          onScrubEnd: (ratio) {
            if (!hasDuration) return;
            final targetMs = (_draggingSliderMs ?? (ratio * maxMs))
                .clamp(0.0, maxMs)
                .round();
            _isDraggingScrub = false;
            setState(() => _draggingSliderMs = null);
            unawaited(controller.seekToMs(targetMs));
            _syncLyricsAutoFadeRule(forceRestart: true);
          },
          onScrubCancel: () {
            if (_isDraggingScrub) return;
            if (_draggingSliderMs != null) {
              setState(() => _draggingSliderMs = null);
              _syncLyricsAutoFadeRule(forceRestart: true);
            }
          },
        );
      },
    );
  }

  Widget _buildTransportControls(
    BuildContext context,
    PlayerQueueState playerState, {
    bool compact = false,
    bool appleLyricsStyle = false,
  }) {
    final controller = ref.read(playerControllerProvider.notifier);
    final showLoading = playerState.isLoadingStream && !playerState.isPlaying;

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
                playerState.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                key: ValueKey<bool>(playerState.isPlaying),
                size: iconSize,
                color: color,
              ),
      );
    }

    if (appleLyricsStyle) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 296),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              SizedBox(
                width: 52,
                height: 52,
                child: IconButton(
                  tooltip: '前の曲',
                  padding: EdgeInsets.zero,
                  onPressed: () => unawaited(controller.skipToPrevious()),
                  icon: const Icon(
                    Icons.skip_previous_rounded,
                    size: 40,
                    color: Colors.white,
                  ),
                ),
              ),
              TactileScaleTap(
                pressedScale: 0.90,
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: playerState.isPlaying ? '一時停止' : '再生',
                    onPressed: () => unawaited(controller.togglePlayPause()),
                    icon: buildPlayPauseSwitcher(
                      iconSize: 52,
                      spinnerSize: 30,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 52,
                height: 52,
                child: IconButton(
                  tooltip: '次の曲',
                  padding: EdgeInsets.zero,
                  onPressed: () => unawaited(controller.skipToNext()),
                  icon: const Icon(
                    Icons.skip_next_rounded,
                    size: 40,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final playSize = compact ? 58.0 : 72.0;
    final playIconSize = compact ? 32.0 : 40.0;
    final skipIconSize = compact ? 30.0 : 38.0;
    const skipButtonSize = 52.0;
    final toggleIconSize = compact ? 20.0 : 24.0;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _FrostedTransportToggleButton(
          tooltip: 'シャッフル',
          icon: Icons.shuffle_rounded,
          iconSize: toggleIconSize,
          active: playerState.shuffle,
          onPressed: controller.toggleShuffle,
        ),
        SizedBox(
          width: skipButtonSize,
          height: skipButtonSize,
          child: IconButton(
            padding: EdgeInsets.zero,
            tooltip: '前の曲',
            onPressed: () => unawaited(controller.skipToPrevious()),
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
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                padding: EdgeInsets.zero,
                shape: const CircleBorder(),
              ),
              onPressed: () => unawaited(controller.togglePlayPause()),
              child: buildPlayPauseSwitcher(
                iconSize: playIconSize,
                spinnerSize: compact ? 22 : 26,
                color: Colors.black,
              ),
            ),
          ),
        ),
        SizedBox(
          width: skipButtonSize,
          height: skipButtonSize,
          child: IconButton(
            padding: EdgeInsets.zero,
            tooltip: '次の曲',
            onPressed: () => unawaited(controller.skipToNext()),
            icon: Icon(
              Icons.skip_next_rounded,
              size: skipIconSize,
              color: Colors.white,
            ),
          ),
        ),
        _FrostedTransportToggleButton(
          tooltip: playerState.repeatMode.label,
          icon: playerState.repeatMode == PlayerRepeatMode.one
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
          iconSize: toggleIconSize,
          active: playerState.repeatMode != PlayerRepeatMode.off,
          onPressed: controller.cycleRepeatMode,
        ),
      ],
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
        _extendLyricsControlsIfVisible();
        unawaited(controller.toggleMute());
      },
      onStepUp: () {
        _extendLyricsControlsIfVisible();
        final latest =
            (_draggingVolume ?? ref.read(playerControllerProvider).volume)
                .clamp(0.0, 1.0);
        unawaited(controller.setVolume((latest + 0.1).clamp(0.0, 1.0)));
      },
      onStepByWheel: (delta) {
        _extendLyricsControlsIfVisible();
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
        _syncLyricsAutoFadeRule();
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
        _syncLyricsAutoFadeRule(forceRestart: true);
      },
      onTapCancel: () {
        setState(() {
          _isDraggingVolume = false;
          _draggingVolume = null;
        });
        _syncLyricsAutoFadeRule(forceRestart: true);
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
        _syncLyricsAutoFadeRule(forceRestart: true);
      },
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

class _AppleCapsuleScrubBar extends StatelessWidget {
  const _AppleCapsuleScrubBar({
    super.key,
    required this.progress,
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
  });

  final double progress;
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

  double _ratioFromDx(double dx, double width) {
    if (width <= 0) return 0.0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final trackHeight = isScrubbing ? 10.0 : 5.5;
    final labelStyle = TextStyle(
      fontSize: 11.5,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: Colors.white.withValues(alpha: isScrubbing ? 0.92 : 0.70),
    );
    final resolvedRadius = BorderRadius.circular(barRadius);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: enabled
                  ? (d) => onScrubStart(_ratioFromDx(d.localPosition.dx, width))
                  : null,
              onTapUp: enabled
                  ? (d) => onScrubEnd(_ratioFromDx(d.localPosition.dx, width))
                  : null,
              onTapCancel: enabled ? onScrubCancel : null,
              onHorizontalDragStart: enabled
                  ? (d) => onScrubStart(_ratioFromDx(d.localPosition.dx, width))
                  : null,
              onHorizontalDragUpdate: enabled
                  ? (d) =>
                        onScrubUpdate(_ratioFromDx(d.localPosition.dx, width))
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
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: progress.clamp(0.0, 1.0),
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
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: timeLabelsHeightFactor.clamp(0.0, 1.0),
            child: Opacity(
              opacity: timeLabelsOpacity.clamp(0.0, 1.0),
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

    return Listener(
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
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              tooltip: isMuted ? 'ミュート解除' : 'ミュート',
              onPressed: onToggleMute,
              icon: Icon(
                isMuted ? Icons.volume_off_rounded : Icons.volume_down_rounded,
                size: 18,
                color: Colors.white.withValues(alpha: isMuted ? 0.92 : 0.68),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              slider: true,
              label: '音量',
              value: '$percent%',
              increasedValue: '$increasedPercent%',
              decreasedValue: '$decreasedPercent%',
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
                      onTapUp: (d) =>
                          onVolumeEnd(_ratioFromDx(d.localPosition.dx, width)),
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
                                      borderRadius: BorderRadius.circular(999),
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
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              tooltip: '音量を上げる',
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

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      key: buttonKey,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 46, height: 36),
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 26,
        color: active ? Colors.white : Colors.white.withValues(alpha: 0.62),
      ),
    );

    if (AppGlass.isLiquidGlass) {
      return TactileScaleTap(
        pressedScale: 0.90,
        child: SizedBox(
          width: 46,
          height: 36,
          child: LiquidGlassPill(
            selected: active,
            borderRadius: BorderRadius.circular(12),
            tintColor: active
                ? Colors.white.withValues(alpha: 0.24)
                : Colors.white.withValues(alpha: 0.06),
            child: button,
          ),
        ),
      );
    }

    return TactileScaleTap(
      pressedScale: 0.90,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.standard,
        width: 46,
        height: 36,
        decoration: BoxDecoration(
          color: active
              ? Colors.white.withValues(alpha: 0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: button,
      ),
    );
  }
}

/// 歌詞ツールバーの寸法。横幅が足りないときは段階的に縮める。
///
/// 1. 出典チップを文字なしにする → 2. 間隔を 4→2px → 3. 余白 18→12px・アイコン 34→30px
/// 歌詞ツールバーの「…」ボタン。2段目の開閉を切り替える。
class _LyricsToolbarMoreButton extends StatelessWidget {
  const _LyricsToolbarMoreButton({
    required this.expanded,
    required this.size,
    required this.gap,
    required this.onPressed,
  });

  final bool expanded;
  final double size;
  final double gap;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return _PlayerToolbarIcon(
      buttonKey: const Key('lyrics_toolbar_more_btn'),
      icon: expanded
          ? Icons.keyboard_arrow_up_rounded
          : Icons.more_horiz_rounded,
      tooltip: expanded ? '閉じる' : 'その他の操作',
      active: expanded,
      onPressed: onPressed,
      size: size,
      gap: gap,
    );
  }
}

class _LyricsToolbarStyle {
  const _LyricsToolbarStyle({
    required this.horizontalPadding,
    required this.iconSize,
    required this.gap,
    required this.chipShowsText,
  });

  final double horizontalPadding;
  final double iconSize;
  final double gap;
  final bool chipShowsText;

  /// 文字付き出典チップを出すのに最低限ほしい幅。
  static const double _chipWithTextMinWidth = 72.0;

  static const List<_LyricsToolbarStyle> _levels = [
    _LyricsToolbarStyle(
      horizontalPadding: 18,
      iconSize: 34,
      gap: 4,
      chipShowsText: true,
    ),
    _LyricsToolbarStyle(
      horizontalPadding: 18,
      iconSize: 34,
      gap: 4,
      chipShowsText: false,
    ),
    _LyricsToolbarStyle(
      horizontalPadding: 18,
      iconSize: 34,
      gap: 2,
      chipShowsText: false,
    ),
    _LyricsToolbarStyle(
      horizontalPadding: 12,
      iconSize: 30,
      gap: 2,
      chipShowsText: false,
    ),
  ];

  double requiredWidth({required int iconCount, required bool hasSourceChip}) {
    final chip = !hasSourceChip
        ? 0.0
        : (chipShowsText ? _chipWithTextMinWidth : iconSize);
    return horizontalPadding * 2 + chip + iconCount * (iconSize + gap);
  }

  static _LyricsToolbarStyle resolve({
    required double maxWidth,
    required int iconCount,
    required bool hasSourceChip,
  }) {
    for (final level in _levels) {
      if (level.requiredWidth(
            iconCount: iconCount,
            hasSourceChip: hasSourceChip,
          ) <=
          maxWidth) {
        return level;
      }
    }
    return _levels.last;
  }
}

class _LyricsProviderMenuChoice {
  const _LyricsProviderMenuChoice.auto()
    : provider = null,
      openSettings = false;
  const _LyricsProviderMenuChoice.provider(this.provider)
    : openSettings = false;
  const _LyricsProviderMenuChoice.settings()
    : provider = null,
      openSettings = true;

  final LyricsProviderType? provider;
  final bool openSettings;
}

/// 歌詞の出典（プロバイダ名・同期レベル）チップ。タップでプロバイダ切替リストを下に表示する。
class _LyricsSourceChip extends StatelessWidget {
  const _LyricsSourceChip({
    required this.doc,
    required this.height,
    required this.iconOnly,
    this.providerOrder = kDefaultLyricsProviderOrder,
    this.disabledProviders = const {},
    this.canSwitchProvider = false,
    this.onMenuOpened,
    this.onSelectProvider,
    this.onOpenOrderSettings,
  });

  final LyricsDocument doc;
  final double height;
  final bool iconOnly;
  final List<LyricsProviderType> providerOrder;
  final Set<LyricsProviderType> disabledProviders;
  final bool canSwitchProvider;
  final VoidCallback? onMenuOpened;
  final ValueChanged<LyricsProviderType?>? onSelectProvider;
  final VoidCallback? onOpenOrderSettings;

  @override
  Widget build(BuildContext context) {
    // この実行環境で使えないプロバイダ（Web 版の AMLL など）は切替メニューに出さない
    final supported = supportedLyricsProviders();
    final icon = Icon(
      doc.syncLevel == LyricsSyncLevel.syllable
          ? Icons.graphic_eq_rounded
          : Icons.subtitles_rounded,
      size: height * 0.44,
      color: Colors.white70,
    );
    final labelText = doc.source.displayName;
    final chip = AnimatedContainer(
      key: const Key('lyrics_source_chip'),
      duration: AppMotion.fast,
      curve: AppMotion.standard,
      height: height,
      constraints: BoxConstraints(minWidth: height),
      padding: EdgeInsets.symmetric(
        horizontal: iconOnly ? 0 : (canSwitchProvider ? 9 : 10),
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      alignment: Alignment.center,
      child: iconOnly
          ? icon
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    labelText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: height * 0.36,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                ),
                if (canSwitchProvider) ...[
                  const SizedBox(width: 2),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: height * 0.44,
                    color: Colors.white60,
                  ),
                ],
              ],
            ),
    );

    if (!canSwitchProvider || onSelectProvider == null) {
      return Tooltip(message: '$labelText・${doc.syncLevel.label}', child: chip);
    }

    return PopupMenuButton<_LyricsProviderMenuChoice>(
      tooltip: '$labelText・${doc.syncLevel.label}（タップで切替）',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      color: const Color(0xFF1C1C26),
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      onOpened: onMenuOpened,
      onSelected: (choice) {
        if (choice.openSettings) {
          onOpenOrderSettings?.call();
          return;
        }
        onSelectProvider?.call(choice.provider);
      },
      itemBuilder: (context) => [
        const PopupMenuItem<_LyricsProviderMenuChoice>(
          key: Key('lyrics_provider_menu_auto'),
          value: _LyricsProviderMenuChoice.auto(),
          height: 40,
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 16, color: Colors.white70),
              SizedBox(width: 10),
              Text(
                '自動（設定の優先順）',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(height: 8),
        for (final provider in providerOrder)
          if (supported.contains(provider))
            PopupMenuItem<_LyricsProviderMenuChoice>(
              key: Key('lyrics_provider_menu_${provider.name}'),
              value: _LyricsProviderMenuChoice.provider(provider),
              height: 40,
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    child: doc.source == provider
                        ? const Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: Color(0xFF93C5FD),
                          )
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      provider.displayName,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: doc.source == provider
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: disabledProviders.contains(provider)
                            ? Colors.white54
                            : Colors.white,
                      ),
                    ),
                  ),
                  if (disabledProviders.contains(provider))
                    Container(
                      margin: const EdgeInsets.only(left: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'オフ',
                        style: TextStyle(fontSize: 10.5, color: Colors.white54),
                      ),
                    ),
                ],
              ),
            ),
        if (onOpenOrderSettings != null) ...[
          const PopupMenuDivider(height: 8),
          const PopupMenuItem<_LyricsProviderMenuChoice>(
            key: Key('lyrics_provider_menu_settings'),
            value: _LyricsProviderMenuChoice.settings(),
            height: 40,
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 16, color: Colors.white70),
                SizedBox(width: 10),
                Text(
                  '取得順序を設定…',
                  style: TextStyle(fontSize: 13.5, color: Colors.white70),
                ),
              ],
            ),
          ),
        ],
      ],
      child: chip,
    );
  }
}

class _PlayerToolbarIcon extends StatelessWidget {
  const _PlayerToolbarIcon({
    this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.active,
    this.activeColor,
    required this.onPressed,
    this.size = 34,
    this.gap = 4,
  });

  final Key? buttonKey;
  final IconData icon;
  final String tooltip;
  final bool active;
  final Color? activeColor;
  final VoidCallback? onPressed;

  /// 円の直径（ダウンロード・いいね・歌詞設定のフロスト円と揃える）。
  final double size;

  /// 左隣との間隔。
  final double gap;

  @override
  Widget build(BuildContext context) {
    final tint = activeColor ?? Colors.white;
    return Padding(
      padding: EdgeInsets.only(left: gap),
      child: TactileScaleTap(
        pressedScale: 0.90,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: active
                ? tint.withValues(alpha: activeColor != null ? 0.24 : 0.30)
                : Colors.white.withValues(
                    alpha: AppGlass.isLiquidGlass ? 0.16 : 0.14,
                  ),
            shape: BoxShape.circle,
            border: AppGlass.isLiquidGlass
                ? Border.all(
                    color: Colors.white.withValues(alpha: 0.30),
                    width: 0.9,
                  )
                : null,
          ),
          child: IconButton(
            key: buttonKey,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(width: size, height: size),
            tooltip: tooltip,
            onPressed: onPressed,
            icon: Icon(
              icon,
              size: size * 0.53,
              color: active ? tint : Colors.white.withValues(alpha: 0.86),
            ),
          ),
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
      backgroundColor: const Color(0xFF17171F),
      title: const Text('Unison 歌詞の問題を報告'),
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
                    label: Text(reason.label),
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
              decoration: const InputDecoration(
                hintText: '詳細（任意）',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('unison_report_submit_btn'),
          onPressed: () => Navigator.of(context).pop(
            _UnisonReportDraft(
              reason: _selectedReason,
              details: _detailsController.text.trim(),
            ),
          ),
          child: const Text('報告する'),
        ),
      ],
    );
  }
}
