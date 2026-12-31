import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/tap_target.dart';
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

  /// キューシートのページ番号（左から歌詞・キュー・おすすめ）。
  static const int drawerLyricsPage = 0;
  static const int drawerQueuePage = 1;
  static const int drawerRelatedPage = 2;

  /// Extra vertical space added when two mini-players are stacked (station above song).
  static double stackedMiniExtraHeight(int miniPlayerCount) =>
      miniPlayerCount >= 2 ? miniPlayerHeight + floatingMiniGap : 0.0;

  static double floatingBottomInset({
    required bool isMainTabRoute,
    required int miniPlayerCount,
  }) {
    final hasTrack = miniPlayerCount > 0;
    final stackedExtra = stackedMiniExtraHeight(miniPlayerCount);
    if (isMainTabRoute && hasTrack) {
      return floatingNavBottomMargin +
          floatingNavHeight +
          floatingMiniGap +
          miniPlayerHeight +
          stackedExtra +
          16.0;
    }
    if (isMainTabRoute && !hasTrack) {
      return floatingNavBottomMargin + floatingNavHeight + 16.0;
    }
    if (!isMainTabRoute && hasTrack) {
      return floatingNavBottomMargin + miniPlayerHeight + stackedExtra + 16.0;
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
    double startInset = 0.0,
    double endInset = 0.0,
    TextDirection textDirection = TextDirection.ltr,
  }) {
    final leftInset = textDirection == TextDirection.rtl
        ? endInset
        : startInset;
    final rightInset = textDirection == TextDirection.rtl
        ? startInset
        : endInset;
    final bandWidth = math.max(
      0.0,
      viewportSize.width - leftInset - rightInset,
    );
    final pillWidth = math.min(
      math.max(0.0, bandWidth - floatingHorizontalMargin * 2),
      floatingMaxWidth,
    );
    final baseLeft = leftInset + (bandWidth - pillWidth) / 2;
    final collapseInset = (isMainTabRoute && navCollapsed)
        ? (floatingNavHeight + collapsedNavGap)
        : 0.0;
    final effectiveWidth = math.max(0.0, pillWidth - collapseInset);
    final left = textDirection == TextDirection.rtl
        ? baseLeft
        : baseLeft + collapseInset;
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
    bool showWebVolumeBar = false,
    Rect? hinge,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    final paneHeight = math.max(0.0, viewportSize.height - safePadding.top);
    final totalWidth = math.max(
      0.0,
      viewportSize.width - safePadding.horizontal,
    );
    // 左ペイン幅: ヒンジがあれば左画面まで、それ以外は全幅。
    // 歌詞はキューシート内のページに統一したため、右側ペインは持たない。
    final double leftPaneWidth;
    if (hinge != null) {
      leftPaneWidth = math.max(0.0, hinge.left - safePadding.left);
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
      // ボタン列はピル（36）の上下に 4 ずつ透明なタップ領域を持つため、
      // 前後の間隔をその分詰めて、見た目の間隔を保つ（下限 0）。
      titleGap = 0.0;
      actionGap = 0.0;
      scrubGap = 0.0;
      transportHeight = 58.0;
      volumeGap = 4.0;
      bottomGap = 4.0;
    } else {
      topGap = 16.0;
      titleHeight = 80.0;
      // ボタン列のタップ領域（上下 4 ずつ）の分、間隔を詰めて見た目を保つ
      titleGap = 6.0;
      actionGap = 6.0;
      scrubGap = 6.0;
      transportHeight = 72.0;
      volumeGap = 10.0;
      bottomGap = 10.0;
    }
    // 歌詞・キュー・関連のボタン列。見た目のピルは 36 だが、タップ領域を
    // kMinTapTarget（44）にしているため列の高さは 44。
    const actionBarHeight = kMinTapTarget;
    final hasTextScale = textScaler != TextScaler.noScaling;
    final effectiveTitleHeight = hasTextScale
        ? math.max(
            titleHeight,
            textScaler.scale(22.0) * 1.25 + 5.0 + textScaler.scale(15.0) * 1.45,
          )
        : titleHeight;
    final scrubBarHeight = hasTextScale
        ? math.max(44.0, 28.0 + textScaler.scale(12.0) * 1.45)
        : 44.0;
    const webVolumeBarHeight = 28.0;

    final nonArtworkHeight =
        artworkHeaderHeight +
        topGap +
        effectiveTitleHeight +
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
    if (hinge != null) {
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
    final videoHeadroom = compact ? 0.0 : 24.0;
    final maxVideoHeight = math.max(
      artSize,
      paneHeight - nonArtworkHeight - videoHeadroom,
    );
    final maxVideoWidth = math.max(0.0, math.min(960.0, leftPaneWidth - 48.0));
    final videoWidth = math.min(maxVideoWidth, maxVideoHeight * (16.0 / 9.0));
    final videoFrameSize = Size(videoWidth, videoWidth * (9.0 / 16.0));

    return WidePlayerMetrics(
      artSize: artSize,
      videoFrameSize: videoFrameSize,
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
    EdgeInsets safePadding = EdgeInsets.zero,
    bool showWebVolumeBar = false,
    Rect? hinge,
  }) {
    if (!isWide) {
      final heightRatio = viewportSize.height < 680 ? 0.33 : 0.38;
      final minClamp = viewportSize.height < 680 ? 156.0 : 200.0;
      return math
          .min(viewportSize.width - 48, viewportSize.height * heightRatio)
          .clamp(minClamp, 356.0);
    }
    return wideMetrics(
      viewportSize: viewportSize,
      safePadding: safePadding,
      showWebVolumeBar: showWebVolumeBar,
      hinge: hinge,
    ).artSize;
  }

  static Rect computeExpandedArtworkRect({
    required Size viewportSize,
    required EdgeInsets safePadding,
    AppLayoutClass? layoutClass,
    LyricsSettingsState? settings,
    bool canLockOrientation = true,
    bool forceLandscape = false,
    bool showWebVolumeBar = false,
    Rect? hinge,
    bool wideVideo = false,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    final resolvedLayout =
        layoutClass ??
        (settings != null
            ? AppLayoutClass.resolve(
                viewportSize,
                settings,
                canLockOrientation,
                forceLandscape: forceLandscape,
              )
            : (viewportSize.width >= 840
                  ? AppLayoutClass.wide
                  : AppLayoutClass.portrait));
    final isWide = resolvedLayout.isWide;
    if (!isWide) {
      final artSize = computeExpandedArtworkSize(viewportSize, isWide: false);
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
      showWebVolumeBar: showWebVolumeBar,
      hinge: hinge,
      textScaler: textScaler,
    );
    if (wideVideo) {
      final frame = metrics.videoFrameSize;
      final centerX = safePadding.left + metrics.leftPaneWidth / 2;
      final centerY =
          safePadding.top +
          artworkHeaderHeight +
          metrics.topGap +
          frame.height / 2;
      return Rect.fromCenter(
        center: Offset(centerX, centerY),
        width: frame.width,
        height: frame.width,
      );
    }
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
    double startInset = 0.0,
    double endInset = 0.0,
    TextDirection textDirection = TextDirection.ltr,
  }) {
    final box = computeMiniContainerRect(
      viewportSize: viewportSize,
      safePadding: safePadding,
      isMainTabRoute: isMainTabRoute,
      navCollapsed: navCollapsed,
      startInset: startInset,
      endInset: endInset,
      textDirection: textDirection,
    );
    final artLeft = textDirection == TextDirection.rtl
        ? box.right - miniArtworkLeftPadding - miniArtworkSize
        : box.left + miniArtworkLeftPadding;
    return Rect.fromLTWH(
      artLeft,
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
    required this.videoFrameSize,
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

  /// Exact 16:9 video stage size fitting the wide left pane (up to 960pt wide).
  final Size videoFrameSize;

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

enum _OverlayTarget { none, expanding, collapsing }

/// ミニプレイヤーと全画面プレイヤー間のインタラクティブ開閉を管理するコントローラ。
///
/// 歌詞はキューシート内のページ（[PlayerArtworkLayout.drawerLyricsPage]）に
/// 統一したため、歌詞専用の表示状態は持たない。外部から歌詞を開く導線は
/// [PlayerOverlayController.expand] の `showLyrics: true` を「シートを
/// 全展開して歌詞ページを表示する」要求として解釈する互換層で受ける。
class PlayerOverlayController extends ChangeNotifier {
  AnimationController? _controller;
  final ValueNotifier<double> _progressNotifier = ValueNotifier<double>(0.0);
  _OverlayTarget _target = _OverlayTarget.none;
  bool Function()? _drawerIsOpen;
  VoidCallback? _closeDrawer;
  Rect? _flightSourceRect;
  double _flightSourceRadius = 8.0;
  int? _pendingDrawerTab;
  bool _pendingDrawerClose = false;

  double get progress => _controller?.value ?? 0.0;

  ValueListenable<double> get progressListenable => _progressNotifier;

  bool get isExpanded => progress > 0.5;

  /// Whether a system back action should be handled by the full-screen player.
  ///
  /// Uses [_target] instead of [AnimationStatus] because
  /// `AnimationController.animateTo(0.0)` reports [AnimationStatus.forward].
  bool get isOpenForBack {
    if (_target == _OverlayTarget.collapsing) return false;
    if (_target == _OverlayTarget.expanding &&
        (_controller?.isAnimating ?? false)) {
      return true;
    }
    return isExpanded;
  }

  void registerDrawerBackHandler({
    required bool Function() isOpen,
    required VoidCallback close,
  }) {
    _drawerIsOpen = isOpen;
    _closeDrawer = close;
  }

  void unregisterDrawerBackHandler(VoidCallback close) {
    if (_closeDrawer == close) {
      _drawerIsOpen = null;
      _closeDrawer = null;
    }
  }

  bool closeDrawerIfOpen() {
    final isOpen = _drawerIsOpen;
    final close = _closeDrawer;
    if (isOpen == null || close == null || !isOpen()) return false;
    close();
    return true;
  }

  void resetCollapsed() {
    final targetChanged = _target != _OverlayTarget.none;
    _target = _OverlayTarget.none;
    _flightSourceRect = null;
    _pendingDrawerTab = null;
    _pendingDrawerClose = false;
    _controller?.value = 0.0;
    if (targetChanged) {
      notifyListeners();
    }
  }

  /// ライブ配信をステーションページへ回した直後の、曲用全画面を開く要求を
  /// 捨てる期限。一覧の項目は「再生 → 全画面を開く」を続けて呼ぶため、
  /// 回した直後の要求は開かない。
  DateTime? _suppressExpandUntil;

  /// 直後（[window] の間）の [expand] を無視する。
  void suppressExpandBriefly({
    Duration window = const Duration(milliseconds: 500),
  }) {
    _suppressExpandUntil = DateTime.now().add(window);
  }

  bool get isVisible => progress > 0.0;

  Rect? get flightSourceRect => _flightSourceRect;

  double get flightSourceRadius => _flightSourceRadius;

  int? get pendingDrawerTab => _pendingDrawerTab;

  bool get pendingDrawerClose => _pendingDrawerClose;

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
    _target = _OverlayTarget.none;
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
      final targetChanged = _target != _OverlayTarget.none;
      final rectChanged = _flightSourceRect != null;
      _target = _OverlayTarget.none;
      _flightSourceRect = null;
      if (targetChanged || rectChanged) {
        notifyListeners();
      }
    }
  }

  /// 全画面プレイヤーを開く（タップ元サムネイル矩形が渡された場合はそこから飛行遷移する）。
  ///
  /// [showLyrics] は旧・別レイヤー歌詞表示との互換層。true は「キュー
  /// シートを全展開して歌詞ページを表示する」、false は「シートを閉じて
  /// メインプレイヤーを表示する」要求として解釈する。[openDrawerTab] は
  /// シートのページ番号（0=歌詞、1=キュー、2=おすすめ）。
  ///
  /// Returns true only when expansion starts (false while [suppressExpandBriefly] is active).
  bool expand({
    Rect? fromArtworkRect,
    double fromRadius = 8.0,
    bool? showLyrics,
    int? openDrawerTab,
  }) {
    final suppressUntil = _suppressExpandUntil;
    if (suppressUntil != null && DateTime.now().isBefore(suppressUntil)) {
      return false;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _flightSourceRect = fromArtworkRect;
    _flightSourceRadius = fromRadius;
    if (showLyrics == true) {
      _pendingDrawerTab = PlayerArtworkLayout.drawerLyricsPage;
      _pendingDrawerClose = false;
    } else if (showLyrics == false) {
      _pendingDrawerTab = null;
      _pendingDrawerClose = true;
    }
    if (openDrawerTab != null) {
      _pendingDrawerTab = openDrawerTab.clamp(
        PlayerArtworkLayout.drawerLyricsPage,
        PlayerArtworkLayout.drawerRelatedPage,
      );
      _pendingDrawerClose = false;
    }
    final c = _controller;
    if (c == null) {
      notifyListeners();
      return false;
    }
    _target = c.value < 1.0 ? _OverlayTarget.expanding : _OverlayTarget.none;
    c.animateTo(
      1.0,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
    notifyListeners();
    return true;
  }

  /// 全画面プレイヤーをミニプレイヤーへ格納する。
  void collapse() {
    _flightSourceRect = null;
    _pendingDrawerTab = null;
    _pendingDrawerClose = false;
    final c = _controller;
    if (c != null && c.value > 0.0) {
      _target = _OverlayTarget.collapsing;
      c.animateTo(
        0.0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    } else {
      _target = _OverlayTarget.none;
    }
    notifyListeners();
  }

  int? consumePendingDrawerTab() {
    final tab = _pendingDrawerTab;
    _pendingDrawerTab = null;
    return tab;
  }

  bool consumePendingDrawerClose() {
    final close = _pendingDrawerClose;
    _pendingDrawerClose = false;
    return close;
  }

  void dragUpdate(double deltaDy, double viewportHeight) {
    final c = _controller;
    if (c == null) return;
    final targetChanged = _target != _OverlayTarget.none;
    _target = _OverlayTarget.none;
    _flightSourceRect = null;
    final safeHeight = math.max(viewportHeight, 1.0);
    c.value = (c.value - (deltaDy * 0.72) / safeHeight).clamp(0.0, 1.0);
    if (targetChanged) {
      notifyListeners();
    }
  }

  /// Finishes the vertical drag. Returns true when committed to expand to full screen.
  bool dragEnd(double velocityDy) {
    final c = _controller;
    if (c == null) return false;
    final shouldExpand =
        velocityDy < -300 || (velocityDy <= 250 && progress > 0.35);
    if (shouldExpand) {
      FocusManager.instance.primaryFocus?.unfocus();
      final remaining = (1.0 - progress).clamp(0.15, 1.0);
      final durationMs = (260 * remaining).clamp(160, 260).round();
      _target = progress < 1.0 ? _OverlayTarget.expanding : _OverlayTarget.none;
      c.animateTo(
        1.0,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeOutCubic,
      );
    } else {
      _pendingDrawerTab = null;
      _pendingDrawerClose = false;
      final remaining = progress.clamp(0.15, 1.0);
      final durationMs = (240 * remaining).clamp(160, 240).round();
      _target = progress > 0.0
          ? _OverlayTarget.collapsing
          : _OverlayTarget.none;
      c.animateTo(
        0.0,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeOutCubic,
      );
    }
    notifyListeners();
    return shouldExpand;
  }

  @override
  void dispose() {
    _controller?.removeListener(_handleProgressTick);
    _controller?.removeStatusListener(_handleStatusChanged);
    _controller = null;
    _target = _OverlayTarget.none;
    _drawerIsOpen = null;
    _closeDrawer = null;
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

/// A query the search tab should run once, set by other screens.
class SearchRequestNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void request(String query) => state = query;

  /// Returns the pending query and clears it.
  String? take() {
    final query = state;
    if (query != null) state = null;
    return query;
  }
}

final searchRequestProvider = NotifierProvider<SearchRequestNotifier, String?>(
  SearchRequestNotifier.new,
);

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
