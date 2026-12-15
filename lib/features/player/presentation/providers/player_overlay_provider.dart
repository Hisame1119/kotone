import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';

/// プレイヤー遷移時にミニ・展開・歌詞表示で一致させるアートワーク配置定数・座標計算。
class PlayerArtworkLayout {
  const PlayerArtworkLayout._();

  static const double floatingHorizontalMargin = 14.0;
  static const double floatingMaxWidth = 520.0;
  static const double floatingNavHeight = 58.0;
  static const double floatingNavBottomMargin = 10.0;
  static const double floatingMiniGap = 8.0;
  static const double miniPlayerHeight = 58.0;
  static const double miniArtworkSize = 40.0;
  static const double miniArtworkLeftPadding = 10.0;
  static const double mainNavBarHeight =
      floatingNavHeight + floatingNavBottomMargin;
  static const double artworkHeaderHeight = 52.0;

  /// モバイル歌詞表示ヘッダーのアートワーク左端（safePadding.left からの距離）。
  static const double lyricsHeaderArtLeft = 16.0;
  static const double headerHeight = 60.0;

  static double floatingBottomInset({
    required bool isMainTabRoute,
    required bool hasTrack,
  }) {
    if (isMainTabRoute && hasTrack) {
      return floatingNavBottomMargin +
          floatingNavHeight +
          floatingMiniGap +
          miniPlayerHeight +
          16.0;
    }
    if (isMainTabRoute && !hasTrack) {
      return floatingNavBottomMargin + floatingNavHeight + 16.0;
    }
    if (!isMainTabRoute && hasTrack) {
      return floatingNavBottomMargin + miniPlayerHeight + 16.0;
    }
    // プレイリスト・アーティスト画面は曲が無くても折りたたんだタブバー（丸いボタン）を出す
    return floatingNavBottomMargin + floatingNavHeight + 16.0;
  }

  static double computeMiniBottom({
    required EdgeInsets safePadding,
    required bool isMainTabRoute,
  }) {
    if (isMainTabRoute) {
      return safePadding.bottom +
          floatingNavBottomMargin +
          floatingNavHeight +
          floatingMiniGap;
    }
    return safePadding.bottom + floatingNavBottomMargin;
  }

  static const double collapsedNavGap = 10.0;

  static Rect computeMiniContainerRect({
    required Size viewportSize,
    required EdgeInsets safePadding,
    required bool isMainTabRoute,
    bool navCollapsed = false,
  }) {
    final pillWidth = math.min(
      math.max(0.0, viewportSize.width - floatingHorizontalMargin * 2),
      floatingMaxWidth,
    );
    final baseLeft = (viewportSize.width - pillWidth) / 2;
    final collapseInset = (isMainTabRoute && navCollapsed)
        ? (floatingNavHeight + collapsedNavGap)
        : 0.0;
    final effectiveWidth = math.max(0.0, pillWidth - collapseInset);
    final left = baseLeft + collapseInset;
    final bottom = computeMiniBottom(
      safePadding: safePadding,
      isMainTabRoute: isMainTabRoute && !navCollapsed,
    );
    final top = viewportSize.height - bottom - miniPlayerHeight;
    return Rect.fromLTWH(left, top, effectiveWidth, miniPlayerHeight);
  }

  static double computeExpandedArtworkTopGap({
    required Size viewportSize,
    required EdgeInsets safePadding,
    required double artworkSize,
  }) {
    final available =
        viewportSize.height - safePadding.vertical - artworkHeaderHeight;
    final extra = available - artworkSize - 320.0;
    return (extra * 0.18).clamp(8.0, 24.0);
  }

  /// ワイド左ペインの寸法一式。画面とオーバーレイの飛行先で同じ値を使う。
  static WidePlayerMetrics wideMetrics({
    required Size viewportSize,
    required EdgeInsets safePadding,
    required bool showLyrics,
    bool hasErrorBanner = false,
    bool showWebVolumeBar = false,
    Rect? hinge,
  }) {
    final paneHeight = math.max(0.0, viewportSize.height - safePadding.top);
    final totalWidth = math.max(
      0.0,
      viewportSize.width - safePadding.horizontal,
    );
    // 左ペイン幅: ヒンジがあれば左画面まで、歌詞ありは 5/11、なしは全幅
    final double leftPaneWidth;
    if (hinge != null) {
      leftPaneWidth = math.max(0.0, hinge.left - safePadding.left);
    } else if (showLyrics) {
      leftPaneWidth = math.max(0.0, totalWidth - 1.0) * 5 / 11;
    } else {
      leftPaneWidth = totalWidth;
    }

    // 高さが低い（スマホ横画面）ときは余白・再生ボタンを詰める
    final compact = paneHeight < 560;
    final double topGap;
    final double titleHeight;
    final double titleGap;
    final double actionGap;
    final double scrubGap;
    final double transportHeight;
    final double volumeGap;
    final double bottomGap;
    if (compact) {
      topGap = 4.0;
      titleHeight = 54.0; // 曲名 1 行＋アーティスト
      titleGap = 2.0;
      actionGap = 2.0;
      scrubGap = 0.0;
      transportHeight = 58.0;
      volumeGap = 4.0;
      bottomGap = 4.0;
    } else if (showLyrics) {
      topGap = 20.0;
      titleHeight = 80.0; // 曲名 2 行＋アーティスト
      titleGap = 6.0;
      actionGap = 6.0;
      scrubGap = 0.0;
      transportHeight = 72.0;
      volumeGap = 6.0;
      bottomGap = 8.0;
    } else {
      topGap = 16.0;
      titleHeight = 80.0;
      titleGap = 10.0;
      actionGap = 10.0;
      scrubGap = 6.0;
      transportHeight = 72.0;
      volumeGap = 10.0;
      bottomGap = 10.0;
    }
    const actionBarHeight = 36.0;
    const scrubBarHeight = 44.0;
    const errorBannerHeight = 56.0;
    const webVolumeBarHeight = 28.0;

    final nonArtworkHeight =
        artworkHeaderHeight +
        topGap +
        (hasErrorBanner ? errorBannerHeight : 0.0) +
        titleHeight +
        titleGap +
        actionBarHeight +
        actionGap +
        scrubBarHeight +
        scrubGap +
        transportHeight +
        (showWebVolumeBar ? volumeGap + webVolumeBarHeight : 0.0) +
        safePadding.bottom +
        bottomGap;

    // 今までの大きさ（上限つき）を、高さに収まる大きさで頭打ちにする
    final double currentSize;
    if (showLyrics) {
      currentSize = math
          .min(leftPaneWidth - 56, viewportSize.height * 0.36)
          .clamp(150.0, 280.0);
    } else if (hinge != null) {
      currentSize = math
          .min(leftPaneWidth - 64, viewportSize.height * 0.36)
          .clamp(170.0, 290.0);
    } else {
      currentSize = math
          .min(viewportSize.width - 64, viewportSize.height * 0.36)
          .clamp(170.0, 290.0);
    }
    final availableForArtwork = paneHeight - nonArtworkHeight;
    final artSize = math
        .min(currentSize, availableForArtwork)
        .clamp(96.0, 356.0);

    return WidePlayerMetrics(
      artSize: artSize,
      compact: compact,
      topGap: topGap,
      titleGap: titleGap,
      actionGap: actionGap,
      scrubGap: scrubGap,
      volumeGap: volumeGap,
      bottomGap: bottomGap,
      leftPaneWidth: leftPaneWidth,
      paneHeight: paneHeight,
      nonArtworkHeight: nonArtworkHeight,
      needsScroll: availableForArtwork < 96.0,
    );
  }

  static double computeExpandedArtworkSize(
    Size viewportSize, {
    required bool isWide,
    required bool showLyrics,
    EdgeInsets safePadding = EdgeInsets.zero,
    bool hasErrorBanner = false,
    bool showWebVolumeBar = false,
    Rect? hinge,
  }) {
    if (!isWide) {
      if (showLyrics) {
        return 48.0;
      }
      final heightRatio = viewportSize.height < 680 ? 0.33 : 0.38;
      final minClamp = viewportSize.height < 680 ? 156.0 : 200.0;
      return math
          .min(viewportSize.width - 48, viewportSize.height * heightRatio)
          .clamp(minClamp, 356.0);
    }
    return wideMetrics(
      viewportSize: viewportSize,
      safePadding: safePadding,
      showLyrics: showLyrics,
      hasErrorBanner: hasErrorBanner,
      showWebVolumeBar: showWebVolumeBar,
      hinge: hinge,
    ).artSize;
  }

  static Rect computeExpandedArtworkRect({
    required Size viewportSize,
    required EdgeInsets safePadding,
    required bool showLyrics,
    AppLayoutClass? layoutClass,
    LyricsSettingsState? settings,
    bool canLockOrientation = true,
    bool hasErrorBanner = false,
    bool showWebVolumeBar = false,
    Rect? hinge,
  }) {
    final resolvedLayout =
        layoutClass ??
        (settings != null
            ? AppLayoutClass.resolve(viewportSize, settings, canLockOrientation)
            : (viewportSize.width >= 840
                  ? AppLayoutClass.wide
                  : AppLayoutClass.portrait));
    final isWide = resolvedLayout.isWide;
    if (!isWide) {
      if (showLyrics) {
        return Rect.fromLTWH(
          safePadding.left + lyricsHeaderArtLeft,
          safePadding.top + 6.0,
          48.0,
          48.0,
        );
      }
      final artSize = computeExpandedArtworkSize(
        viewportSize,
        isWide: false,
        showLyrics: false,
      );
      final topGap = computeExpandedArtworkTopGap(
        viewportSize: viewportSize,
        safePadding: safePadding,
        artworkSize: artSize,
      );
      return Rect.fromLTWH(
        (viewportSize.width - artSize) / 2,
        safePadding.top + artworkHeaderHeight + topGap,
        artSize,
        artSize,
      );
    }

    final metrics = wideMetrics(
      viewportSize: viewportSize,
      safePadding: safePadding,
      showLyrics: showLyrics,
      hasErrorBanner: hasErrorBanner,
      showWebVolumeBar: showWebVolumeBar,
      hinge: hinge,
    );
    final artSize = metrics.artSize;
    // 左ペインの中央。ヒンジがあるときは左画面の中央になる
    final left = safePadding.left + (metrics.leftPaneWidth - artSize) / 2;
    return Rect.fromLTWH(
      left,
      safePadding.top + artworkHeaderHeight + metrics.topGap,
      artSize,
      artSize,
    );
  }

  static Rect computeMiniArtworkRect({
    required Size viewportSize,
    required EdgeInsets safePadding,
    required bool isMainTabRoute,
    bool navCollapsed = false,
  }) {
    final box = computeMiniContainerRect(
      viewportSize: viewportSize,
      safePadding: safePadding,
      isMainTabRoute: isMainTabRoute,
      navCollapsed: navCollapsed,
    );
    return Rect.fromLTWH(
      box.left + miniArtworkLeftPadding,
      box.top + (miniPlayerHeight - miniArtworkSize) / 2,
      miniArtworkSize,
      miniArtworkSize,
    );
  }
}

/// ワイド左ペインの寸法。アートワーク以外の部品の高さ合計を含み、
/// 高さに収まらない場合は [needsScroll] が true になる（アートワーク下限 96dp）。
class WidePlayerMetrics {
  const WidePlayerMetrics({
    required this.artSize,
    required this.compact,
    required this.topGap,
    required this.titleGap,
    required this.actionGap,
    required this.scrubGap,
    required this.volumeGap,
    required this.bottomGap,
    required this.leftPaneWidth,
    required this.paneHeight,
    required this.nonArtworkHeight,
    required this.needsScroll,
  });

  final double artSize;

  /// 高さが低いときの詰めた配置かどうか。
  final bool compact;
  final double topGap;
  final double titleGap;
  final double actionGap;
  final double scrubGap;
  final double volumeGap;
  final double bottomGap;
  final double leftPaneWidth;
  final double paneHeight;
  final double nonArtworkHeight;
  final bool needsScroll;

  double get totalHeight => nonArtworkHeight + artSize;
}

/// ミニプレイヤーと全画面プレイヤー間のインタラクティブ開閉・歌詞表示状態を管理するコントローラ。
class PlayerOverlayController extends ChangeNotifier {
  AnimationController? _controller;
  final ValueNotifier<double> _progressNotifier = ValueNotifier<double>(0.0);
  bool _showLyrics = false;
  Rect? _flightSourceRect;
  double _flightSourceRadius = 8.0;
  int? _pendingDrawerTab;

  double get progress => _controller?.value ?? 0.0;

  ValueListenable<double> get progressListenable => _progressNotifier;

  bool get isExpanded => progress > 0.5;

  bool get isVisible => progress > 0.0;

  bool get showLyrics => _showLyrics;

  Rect? get flightSourceRect => _flightSourceRect;

  double get flightSourceRadius => _flightSourceRadius;

  int? get pendingDrawerTab => _pendingDrawerTab;

  void attach(AnimationController controller) {
    if (_controller == controller) return;
    _controller?.removeStatusListener(_handleStatusChanged);
    _controller?.removeListener(_handleProgressTick);
    _controller = controller;
    _progressNotifier.value = controller.value;
    controller.addListener(_handleProgressTick);
    controller.addStatusListener(_handleStatusChanged);
  }

  void detach(AnimationController controller) {
    if (_controller != controller) return;
    controller.removeListener(_handleProgressTick);
    controller.removeStatusListener(_handleStatusChanged);
    _controller = null;
  }

  void _handleProgressTick() {
    final val = _controller?.value ?? 0.0;
    if (_progressNotifier.value != val) {
      _progressNotifier.value = val;
    }
  }

  void _handleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      if (_flightSourceRect != null) {
        _flightSourceRect = null;
        notifyListeners();
      }
    }
  }

  /// 全画面プレイヤーを開く（タップ元サムネイル矩形が渡された場合はそこから飛行遷移する）。
  void expand({
    Rect? fromArtworkRect,
    double fromRadius = 8.0,
    bool? showLyrics,
    int? openDrawerTab,
  }) {
    FocusManager.instance.primaryFocus?.unfocus();
    _flightSourceRect = fromArtworkRect;
    _flightSourceRadius = fromRadius;
    if (showLyrics != null) {
      _showLyrics = showLyrics;
    }
    if (openDrawerTab != null) {
      _pendingDrawerTab = openDrawerTab;
    }
    notifyListeners();
    _controller?.animateTo(
      1.0,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  /// 全画面プレイヤーをミニプレイヤーへ格納する。
  void collapse() {
    _flightSourceRect = null;
    _pendingDrawerTab = null;
    notifyListeners();
    _controller?.animateTo(
      0.0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void toggleLyrics() {
    _showLyrics = !_showLyrics;
    notifyListeners();
  }

  void setShowLyrics(bool value) {
    if (_showLyrics == value) return;
    _showLyrics = value;
    notifyListeners();
  }

  int? consumePendingDrawerTab() {
    final tab = _pendingDrawerTab;
    _pendingDrawerTab = null;
    return tab;
  }

  void dragUpdate(double deltaDy, double viewportHeight) {
    final c = _controller;
    if (c == null) return;
    _flightSourceRect = null;
    final safeHeight = math.max(viewportHeight, 1.0);
    c.value = (c.value - (deltaDy * 0.72) / safeHeight).clamp(0.0, 1.0);
  }

  void dragEnd(double velocityDy) {
    final c = _controller;
    if (c == null) return;
    final shouldExpand =
        velocityDy < -300 || (velocityDy <= 250 && progress > 0.35);
    if (shouldExpand) {
      FocusManager.instance.primaryFocus?.unfocus();
      final remaining = (1.0 - progress).clamp(0.15, 1.0);
      final durationMs = (260 * remaining).clamp(160, 260).round();
      c.animateTo(
        1.0,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeOutCubic,
      );
    } else {
      _pendingDrawerTab = null;
      final remaining = progress.clamp(0.15, 1.0);
      final durationMs = (240 * remaining).clamp(160, 240).round();
      c.animateTo(
        0.0,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_handleProgressTick);
    _controller?.removeStatusListener(_handleStatusChanged);
    _controller = null;
    _progressNotifier.dispose();
    super.dispose();
  }
}

final playerOverlayControllerProvider = Provider<PlayerOverlayController>((
  ref,
) {
  final controller = PlayerOverlayController();
  ref.onDispose(controller.dispose);
  return controller;
});

class SearchTabFocusTrigger extends Notifier<int> {
  bool _pendingFocus = false;

  @override
  int build() {
    _pendingFocus = false;
    return 0;
  }

  void trigger() {
    _pendingFocus = true;
    state++;
  }

  bool consumePending() {
    if (!_pendingFocus) return false;
    _pendingFocus = false;
    return true;
  }

  void clearPending() {
    _pendingFocus = false;
  }
}

final searchTabFocusTriggerProvider =
    NotifierProvider<SearchTabFocusTrigger, int>(SearchTabFocusTrigger.new);

/// 下スクロール時に下部ナビバーを左の円形ボタンへ折りたたむ状態。
class AppNavBarCollapseNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setCollapsed(bool collapsed) {
    if (state != collapsed) {
      state = collapsed;
    }
  }

  void expand() => setCollapsed(false);
}

final appNavBarCollapsedProvider =
    NotifierProvider<AppNavBarCollapseNotifier, bool>(
      AppNavBarCollapseNotifier.new,
    );
