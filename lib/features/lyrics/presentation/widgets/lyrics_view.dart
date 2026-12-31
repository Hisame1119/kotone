import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import '../../../../l10n/app_l10n.dart';
import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_time_utils.dart';
import '../controllers/lyrics_sync_controller.dart';
import '../painters/lyrics_line_painter.dart';
import 'unison_attribution_footer.dart';

/// 非アクティブ行のブラー量（sigma）。発熱対策として上限を抑え、
/// 遠い行（距離 5 以上）は不透明度と縮小だけで減衰させて
/// ImageFiltered 自体を作らない。
double lyricsLineBlurSigma({
  required int signedDelta,
  required bool isActive,
  required bool isHovered,
  required bool isUserScrolling,
  required bool lowPowerMode,
}) {
  if (lowPowerMode || isActive || isHovered || isUserScrolling) return 0.0;
  return switch (signedDelta) {
    1 => 1.0,
    -1 => 1.6,
    2 || -2 => 2.0,
    3 || -3 || 4 || -4 => 2.4,
    _ => 0.0,
  };
}

/// Duration shared by the line-advance scroll and the line's own scale,
/// opacity and blur change, so that they read as a single motion.
const Duration lyricsLineTransitionDuration = Duration(milliseconds: 520);

/// Easing shared by the same two animations. It stays gentle so the scroll,
/// which starts [_LyricsViewState._scrollLookaheadMs] earlier, is still moving
/// when the line change begins.
const Curve lyricsLineTransitionCurve = Curves.easeInOut;

/// Computes monotonic 10-stop vertical fade positions for [LyricsView].
///
/// Accounts for [effectiveBottomInset] (controls bar + occluded off-screen
/// sheet height during half expansion) so the bottom fade aligns with the
/// visible screen edge without collapsing on short viewports.
@visibleForTesting
List<double> computeLyricsFadeStops({
  required double height,
  required double effectiveBottomInset,
}) {
  final h = math.max(height, 1.0);
  final bottomClearStop = ((h - effectiveBottomInset) / h).clamp(0.18, 0.995);
  final topFadeEnd = math.min(0.10, bottomClearStop * 0.25);
  final fadeSpan = math.min(0.12, (bottomClearStop - topFadeEnd) * 0.45);
  final fadeBegin = math.max(topFadeEnd + 0.01, bottomClearStop - fadeSpan);
  final mid1 = fadeBegin + (bottomClearStop - fadeBegin) * 0.35;
  final mid2 = fadeBegin + (bottomClearStop - fadeBegin) * 0.70;
  return [
    0.0,
    topFadeEnd * 0.20,
    topFadeEnd * 0.50,
    topFadeEnd * 0.75,
    topFadeEnd,
    fadeBegin,
    mid1,
    mid2,
    bottomClearStop,
    1.0,
  ];
}

/// ビューポートカリング・事前レイアウトキャッシュ・フェザーワイプを備えた
/// Better Lyrics 3.0.2 / Dynamic Background 準拠の同期歌詞ビューア。
class LyricsView extends StatefulWidget {
  const LyricsView({
    super.key,
    required this.document,
    required this.positionMsListenable,
    this.offsetMs = 0,
    this.showTranslation = true,
    this.showTransliteration = true,
    this.lowPowerMode = false,
    this.simplifiedRendering = false,
    this.textEffects = false,
    this.fontScale = 1.0,
    this.mainFontWeight,
    this.bgFontWeight,
    this.subtextScale = 1.0,
    this.romanOnly = false,
    this.controlsBottomInset = 24.0,
    this.extraBottomInset = 0.0,
    this.maxContentWidth = 760.0,
    this.showAttributionFooter = true,
    this.isViewportSettled = true,
    this.onSeekToMs,
    this.onRetryFetch,
    this.unisonScore,
    this.hasUnisonReported = false,
    this.onUnisonReport,
    this.canRequestUnisonLyrics = false,
    this.isRequestingUnisonLyrics = false,
    this.isUnisonLyricsRequested = false,
    this.unisonRequestCount,
    this.onRequestUnisonLyrics,
  });

  final LyricsDocument document;
  final ValueListenable<int> positionMsListenable;
  final int offsetMs;
  final bool showTranslation;
  final bool showTransliteration;
  final bool lowPowerMode;

  /// When true (used on Google TV), unconditionally omits the full-viewport
  /// edge-fade [ShaderMask], per-line blur/opacity/scale animations, glow, and
  /// `saveLayer` sweeps regardless of [lowPowerMode].
  final bool simplifiedRendering;

  /// Syllable lift and glow. The glow stays off while [lowPowerMode] is on.
  final bool textEffects;
  final double fontScale;
  final FontWeight? mainFontWeight;
  final FontWeight? bgFontWeight;
  final double subtextScale;
  final bool romanOnly;
  final double controlsBottomInset;

  /// Off-screen bottom height occluded when the parent sheet is translated down
  /// (e.g. half-expanded mobile lyrics sheet).
  final double extraBottomInset;

  /// Upper bound on laid-out line width. External TV displays can raise this
  /// so large lyrics use the full screen width.
  final double maxContentWidth;

  /// Whether to append [UnisonAttributionFooter] at the bottom of the list.
  /// External TV displays that keep an always-visible attribution bar on
  /// screen can set this to false to avoid duplicating the credit.
  final bool showAttributionFooter;

  /// Whether the parent sheet viewport height is currently at rest (not mid-drag/snap).
  final bool isViewportSettled;
  final ValueChanged<int>? onSeekToMs;
  final VoidCallback? onRetryFetch;
  final int? unisonScore;
  final bool hasUnisonReported;
  final VoidCallback? onUnisonReport;
  final bool canRequestUnisonLyrics;
  final bool isRequestingUnisonLyrics;
  final bool isUnisonLyricsRequested;
  final int? unisonRequestCount;
  final VoidCallback? onRequestUnisonLyrics;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  static const int _scrollLookaheadMs = 340;
  static const int _richSyncLeadMs = 150;
  static const Curve _jumpScrollCurve = Cubic(0.86, 0.0, 0.2, 1.0);

  final ScrollController _scrollController = ScrollController();
  final LyricsScrollSyncTracker _syncTracker = LyricsScrollSyncTracker();

  final ValueNotifier<int> _activeIndexNotifier = ValueNotifier<int>(-1);
  final ValueNotifier<LyricsGapInfo?> _activeGapNotifier =
      ValueNotifier<LyricsGapInfo?>(null);
  final ValueNotifier<bool> _userScrollingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<int?> _hoveredIndexNotifier = ValueNotifier<int?>(null);

  final Map<int, GlobalKey> _itemKeys = {};
  final Map<int, LyricsLineLayoutCache> _layoutCaches = {};
  final Map<int, double> _measuredHeights = {};

  Timer? _autoResumeTimer;
  double _lastLayoutWidth = -1;
  double _lastFontSize = -1;

  /// Latest lookahead target. Kept up to date even while the user scrolls.
  int _lastScrollTargetIndex = -1;

  /// Line the last scroll was really issued for. Only used to avoid restarting
  /// that scroll when the line becomes active.
  int? _issuedScrollIndex;

  /// Off-screen line an estimated jump is currently heading for.
  int? _estimatingScrollIndex;

  /// Invalidates the completion of an estimated jump once superseded.
  int _scrollGeneration = 0;
  double _lastSettledExtraBottomInset = 0.0;

  int get _syncLeadMs => widget.document.syncLevel == LyricsSyncLevel.syllable
      ? _richSyncLeadMs
      : 0;

  int get _effectiveRenderOffsetMs => widget.offsetMs + _syncLeadMs;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_onSystemFontsChanged);
    widget.positionMsListenable.addListener(_onPositionChanged);
    _prewarmDocumentGlyphs(widget.document);
    _recomputeSyncState(scrollIfNeeded: false);
  }

  @override
  void didUpdateWidget(covariant LyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionMsListenable != widget.positionMsListenable) {
      oldWidget.positionMsListenable.removeListener(_onPositionChanged);
      widget.positionMsListenable.addListener(_onPositionChanged);
    }

    if (oldWidget.document != widget.document) {
      _clearLayoutCaches();
      _measuredHeights.clear();
      _itemKeys.clear();
      _syncTracker.reset();
      _lastScrollTargetIndex = -1;
      _forgetIssuedScroll();
      _userScrollingNotifier.value = false;
      _hoveredIndexNotifier.value = null;
      _autoResumeTimer?.cancel();
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      _prewarmDocumentGlyphs(widget.document);
    }

    if (oldWidget.showTranslation != widget.showTranslation ||
        oldWidget.showTransliteration != widget.showTransliteration ||
        oldWidget.lowPowerMode != widget.lowPowerMode ||
        (oldWidget.fontScale - widget.fontScale).abs() > 0.001 ||
        oldWidget.mainFontWeight != widget.mainFontWeight ||
        oldWidget.bgFontWeight != widget.bgFontWeight ||
        (oldWidget.subtextScale - widget.subtextScale).abs() > 0.001 ||
        oldWidget.romanOnly != widget.romanOnly) {
      _clearLayoutCaches();
      _measuredHeights.clear();
    }

    _recomputeSyncState(scrollIfNeeded: oldWidget.offsetMs != widget.offsetMs);

    // Re-center active line once after a half <-> full viewport height transition settles.
    if (widget.isViewportSettled &&
        (widget.extraBottomInset - _lastSettledExtraBottomInset).abs() >=
            24.0) {
      _lastSettledExtraBottomInset = widget.extraBottomInset;
      if (!_syncTracker.isUserScrolling) {
        final target = _lastScrollTargetIndex >= 0
            ? _lastScrollTargetIndex
            : _activeIndexNotifier.value;
        if (target >= 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_syncTracker.isUserScrolling) {
              _scrollToLine(target);
            }
          });
        }
      }
    }
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_onSystemFontsChanged);
    _autoResumeTimer?.cancel();
    widget.positionMsListenable.removeListener(_onPositionChanged);
    _scrollController.dispose();
    _activeIndexNotifier.dispose();
    _activeGapNotifier.dispose();
    _userScrollingNotifier.dispose();
    _hoveredIndexNotifier.dispose();
    _clearLayoutCaches();
    super.dispose();
  }

  void _onSystemFontsChanged() {
    if (!mounted) return;
    _clearLayoutCaches();
    setState(() {});
  }

  void _prewarmDocumentGlyphs(LyricsDocument doc) {
    if (doc.lines.isEmpty) return;
    final uniqueChars = <String>{};
    void collectChars(String? source) {
      if (source == null || source.isEmpty) return;
      for (final rune in source.runes) {
        uniqueChars.add(String.fromCharCode(rune));
      }
    }

    for (final line in doc.lines) {
      collectChars(line.text);
      collectChars(line.backgroundText);
      collectChars(line.transliteration);
      collectChars(line.translation);
    }

    if (uniqueChars.isEmpty) return;
    final combined = uniqueChars.join();
    for (final weight in const [FontWeight.w700, FontWeight.w600]) {
      final painter = TextPainter(
        text: TextSpan(
          text: combined,
          style: TextStyle(fontSize: 32, fontWeight: weight),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 400);
      painter.dispose();
    }
  }

  void _clearLayoutCaches() {
    for (final cache in _layoutCaches.values) {
      cache.dispose();
    }
    _layoutCaches.clear();
  }

  void _onPositionChanged() {
    _recomputeSyncState(scrollIfNeeded: true);
  }

  void _recomputeSyncState({required bool scrollIfNeeded}) {
    final doc = widget.document;
    if (!doc.syncLevel.isSynced || doc.lines.isEmpty) {
      if (_activeIndexNotifier.value != -1) {
        _activeIndexNotifier.value = -1;
      }
      if (_activeGapNotifier.value != null) {
        _activeGapNotifier.value = null;
      }
      _lastScrollTargetIndex = -1;
      return;
    }

    final effectiveMs = computeEffectivePositionMs(
      widget.positionMsListenable.value,
      _effectiveRenderOffsetMs,
    );

    final activeChanged = _syncTracker.updatePlaybackPosition(
      doc.lines,
      effectiveMs,
    );
    if (activeChanged) {
      _activeIndexNotifier.value = _syncTracker.activeLineIndex;
    }

    // スクロールは 340ms 先読みして発火し、歌唱開始に滑らかに合わせる
    final scrollTarget = findActiveLineIndex(
      doc.lines,
      effectiveMs + _scrollLookaheadMs,
    );
    if (scrollTarget != _lastScrollTargetIndex) {
      _lastScrollTargetIndex = scrollTarget;
      if (scrollIfNeeded && !_syncTracker.isUserScrolling) {
        _scrollToLine(
          scrollTarget >= 0 ? scrollTarget : _syncTracker.activeLineIndex,
        );
      }
    } else if (activeChanged &&
        scrollIfNeeded &&
        !_syncTracker.isUserScrolling &&
        scrollTarget != _issuedScrollIndex &&
        scrollTarget != _estimatingScrollIndex) {
      // 先読みで出したスクロールは、行の開始時にやり直さない。
      _scrollToLine(scrollTarget);
    }

    final gap = findActiveGap(doc.lines, effectiveMs);
    if (gap != _activeGapNotifier.value) {
      final oldAfter = _activeGapNotifier.value?.afterLineIndex;
      final newAfter = gap?.afterLineIndex;
      if (oldAfter != newAfter ||
          (gap == null) != (_activeGapNotifier.value == null)) {
        _activeGapNotifier.value = gap;
      }
    }
  }

  void _forgetIssuedScroll() {
    _scrollGeneration++;
    _issuedScrollIndex = null;
    _estimatingScrollIndex = null;
  }

  void _handleUserScroll() {
    _forgetIssuedScroll();
    _syncTracker.markUserScrolling(DateTime.now());
    if (!_userScrollingNotifier.value) {
      _userScrollingNotifier.value = true;
    }
    _autoResumeTimer?.cancel();
    _autoResumeTimer = Timer(_syncTracker.autoResumeDelay, () {
      if (!mounted) return;
      _syncTracker.resumeAutoScroll();
      _userScrollingNotifier.value = false;
      final target = _lastScrollTargetIndex >= 0
          ? _lastScrollTargetIndex
          : _activeIndexNotifier.value;
      _scrollToLine(target);
    });
  }

  void _returnToSync() {
    _autoResumeTimer?.cancel();
    _syncTracker.resumeAutoScroll();
    _userScrollingNotifier.value = false;
    final target = _lastScrollTargetIndex >= 0
        ? _lastScrollTargetIndex
        : _activeIndexNotifier.value;
    _scrollToLine(target);
  }

  void _scrollToLine(int targetIndex, {bool isRetry = false}) {
    if (!mounted || !_scrollController.hasClients) {
      return;
    }
    _forgetIssuedScroll();
    final generation = _scrollGeneration;

    if (targetIndex < 0) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 460),
        curve: _jumpScrollCurve,
      );
      return;
    }

    final rawViewport = _scrollController.position.viewportDimension;
    final occluded = widget.extraBottomInset.clamp(
      0.0,
      math.max(0.0, rawViewport - 80.0),
    );
    final visibleViewport = math.max(80.0, rawViewport - occluded);
    final targetAlignment =
        (0.35 * visibleViewport / math.max(rawViewport, 1.0)).clamp(0.08, 0.35);

    final key = _itemKeys[targetIndex];
    final itemContext = key?.currentContext;
    if (itemContext != null) {
      _issuedScrollIndex = targetIndex;
      Scrollable.ensureVisible(
        itemContext,
        alignment: targetAlignment,
        duration: lyricsLineTransitionDuration,
        curve: lyricsLineTransitionCurve,
      );
      return;
    }

    // 対象行がビューポート外で未マウントの場合は概算オフセットへ移動後に精緻化
    var estimatedOffset = 32.0;
    for (var i = 0; i < targetIndex; i++) {
      estimatedOffset += _measuredHeights[i] ?? 96.0;
    }
    final desired = (estimatedOffset - visibleViewport * 0.35).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );

    _estimatingScrollIndex = targetIndex;
    _scrollController
        .animateTo(
          desired,
          duration: const Duration(milliseconds: 440),
          curve: _jumpScrollCurve,
        )
        .then((_) {
          if (!mounted || generation != _scrollGeneration) return;
          _estimatingScrollIndex = null;
          final mountedCtx = _itemKeys[targetIndex]?.currentContext;
          if (mountedCtx != null && mountedCtx.mounted) {
            _issuedScrollIndex = targetIndex;
            final latestRaw = _scrollController.hasClients
                ? _scrollController.position.viewportDimension
                : rawViewport;
            final latestOccluded = widget.extraBottomInset.clamp(
              0.0,
              math.max(0.0, latestRaw - 80.0),
            );
            final latestVisible = math.max(80.0, latestRaw - latestOccluded);
            final latestAlignment =
                (0.35 * latestVisible / math.max(latestRaw, 1.0)).clamp(
                  0.08,
                  0.35,
                );
            Scrollable.ensureVisible(
              mountedCtx,
              alignment: latestAlignment,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            );
          } else if (!isRetry && _lastScrollTargetIndex == targetIndex) {
            // 行の高さの見積もりが外れて届かなかった場合に 1 回だけやり直す。
            _scrollToLine(targetIndex, isRetry: true);
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.document;

    if (doc.syncLevel == LyricsSyncLevel.instrumental) {
      return _buildStatusView(
        icon: Icons.music_note_rounded,
        title: context.l10n.lyricsInstrumentalTitle,
        subtitle: context.l10n.lyricsInstrumentalMessage,
        doc: doc,
      );
    }

    if (doc.syncLevel == LyricsSyncLevel.none || doc.lines.isEmpty) {
      return _buildStatusView(
        icon: Icons.lyrics_outlined,
        title: context.l10n.lyricsNotFoundTitle,
        subtitle: context.l10n.lyricsNotFoundMessage,
        doc: doc,
        showRetry: widget.onRetryFetch != null,
        showRequestButton:
            widget.canRequestUnisonLyrics &&
            widget.onRequestUnisonLyrics != null,
      );
    }

    if (doc.syncLevel == LyricsSyncLevel.plain) {
      return _buildPlainLyricsView(doc);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 500;
        final horizontalPad = isWide ? 28.0 : 18.0;
        final fontSize = (isWide ? 35.0 : 27.0) * widget.fontScale;
        final verticalTilePad = isWide ? 15.0 : 12.0;
        final contentWidth = (constraints.maxWidth - horizontalPad * 2)
            .clamp(160.0, math.max(160.0, widget.maxContentWidth))
            .toDouble();

        if ((contentWidth - _lastLayoutWidth).abs() >= 1.0 ||
            (fontSize - _lastFontSize).abs() >= 0.2) {
          _lastLayoutWidth = contentWidth;
          _lastFontSize = fontSize;
          _clearLayoutCaches();
        }

        final rawHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 600.0;
        final occludedBottom = widget.extraBottomInset.clamp(
          0.0,
          math.max(0.0, rawHeight - 80.0),
        );
        final visibleHeight = math.max(80.0, rawHeight - occludedBottom);
        final topPad = (visibleHeight * 0.18).clamp(16.0, 140.0);
        final bottomPad = math.max(
          (visibleHeight * 0.34).clamp(64.0, 220.0),
          widget.controlsBottomInset + occludedBottom + 48.0,
        );

        final reducedVisuals =
            widget.lowPowerMode || widget.simplifiedRendering;
        final lyricsList = NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is UserScrollNotification &&
                notification.direction != ScrollDirection.idle) {
              _handleUserScroll();
            } else if (notification is ScrollStartNotification &&
                notification.dragDetails != null) {
              _handleUserScroll();
            }
            return false;
          },
          child: ListView.builder(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              topPad,
              horizontalPad,
              bottomPad,
            ),
            // 先頭イントロ間奏インジケータ + 歌詞行 + 末尾フッター
            itemCount: doc.lines.length + 2,
            itemBuilder: (context, rawIndex) {
              if (rawIndex == 0) {
                return _InterludeRowSlot(
                  afterLineIndex: -1,
                  activeGapListenable: _activeGapNotifier,
                  positionMsListenable: widget.positionMsListenable,
                  offsetMs: _effectiveRenderOffsetMs,
                  lowPowerMode: reducedVisuals,
                );
              }

              if (rawIndex == doc.lines.length + 1) {
                if (!widget.showAttributionFooter) {
                  return const SizedBox.shrink();
                }
                return _buildAttributionFooter(doc);
              }

              final lineIndex = rawIndex - 1;
              final line = doc.lines[lineIndex];
              final key = _itemKeys.putIfAbsent(lineIndex, () => GlobalKey());

              final TextAlign lineAlign;
              if (line.agentId == 'v1000') {
                lineAlign = TextAlign.center;
              } else if (doc.isDuet &&
                  line.agentId != null &&
                  (line.agentId == 'v2' ||
                      line.agentId == 'v3' ||
                      doc.agents.indexOf(line.agentId!) % 2 == 1)) {
                lineAlign = TextAlign.right;
              } else {
                lineAlign = TextAlign.left;
              }

              return Column(
                key: key,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SyncedLyricsLineTile(
                    line: line,
                    lineIndex: lineIndex,
                    maxWidth: contentWidth,
                    fontSize: fontSize,
                    verticalPadding: verticalTilePad,
                    lineAlign: lineAlign,
                    activeIndexListenable: _activeIndexNotifier,
                    userScrollingListenable: _userScrollingNotifier,
                    hoveredIndexListenable: _hoveredIndexNotifier,
                    positionMsListenable: widget.positionMsListenable,
                    offsetMs: _effectiveRenderOffsetMs,
                    showTranslation: widget.showTranslation,
                    showTransliteration: widget.showTransliteration,
                    lowPowerMode: reducedVisuals,
                    simplifiedSweep: widget.simplifiedRendering,
                    textEffects: widget.textEffects,
                    cacheLookup: _getOrCreateCache,
                    onHeightMeasured: (h) {
                      _measuredHeights[lineIndex] = h;
                    },
                    onHoverChanged: (hovering) {
                      if (hovering) {
                        _hoveredIndexNotifier.value = lineIndex;
                      } else if (_hoveredIndexNotifier.value == lineIndex) {
                        _hoveredIndexNotifier.value = null;
                      }
                    },
                    onTap: widget.onSeekToMs == null
                        ? null
                        : () {
                            final targetMs = math.max(
                              0,
                              line.startMs - _effectiveRenderOffsetMs,
                            );
                            _returnToSync();
                            widget.onSeekToMs!(targetMs);
                          },
                  ),
                  _InterludeRowSlot(
                    afterLineIndex: lineIndex,
                    activeGapListenable: _activeGapNotifier,
                    positionMsListenable: widget.positionMsListenable,
                    offsetMs: _effectiveRenderOffsetMs,
                    lowPowerMode: reducedVisuals,
                  ),
                ],
              );
            },
          ),
        );

        return Stack(
          children: [
            if (widget.simplifiedRendering)
              lyricsList
            else
              TweenAnimationBuilder<double>(
                tween: Tween<double>(end: widget.controlsBottomInset),
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                builder: (context, animatedControlsInset, child) {
                  return ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (Rect rect) {
                      final stops = computeLyricsFadeStops(
                        height: rect.height,
                        effectiveBottomInset:
                            animatedControlsInset + occludedBottom,
                      );
                      // Top fade + complete fade-out at visible bottom edge.
                      return LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: const [
                          Color(0x00FFFFFF),
                          Color(0x1EFFFFFF),
                          Color(0x6BFFFFFF),
                          Color(0xC2FFFFFF),
                          Color(0xFFFFFFFF),
                          Color(0xFFFFFFFF),
                          Color(0xA6FFFFFF),
                          Color(0x38FFFFFF),
                          Color(0x00FFFFFF),
                          Color(0x00FFFFFF),
                        ],
                        stops: stops,
                      ).createShader(rect);
                    },
                    child: child!,
                  );
                },
                child: lyricsList,
              ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              left: 0,
              right: 0,
              bottom: widget.controlsBottomInset + occludedBottom + 12.0,
              child: ValueListenableBuilder<bool>(
                valueListenable: _userScrollingNotifier,
                builder: (context, isUserScrolling, _) {
                  return AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.35),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: !isUserScrolling
                        ? const SizedBox.shrink(
                            key: ValueKey('sync_return_empty'),
                          )
                        : Center(
                            key: const ValueKey('sync_return_btn'),
                            child: FilledButton.tonalIcon(
                              onPressed: _returnToSync,
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.black.withValues(
                                  alpha: 0.72,
                                ),
                                foregroundColor: Colors.white,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.16),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 10,
                                ),
                              ),
                              icon: const Icon(
                                Icons.my_location_rounded,
                                size: 17,
                              ),
                              label: Text(
                                context.l10n.lyricsBackToSync,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  LyricsLineLayoutCache _getOrCreateCache({
    required int lineIndex,
    required LyricsLine line,
    required double maxWidth,
    required double fontSize,
    required TextAlign textAlign,
    required bool showTranslation,
    required bool showTransliteration,
    required double baseAlpha,
    required bool enableGlow,
  }) {
    final existing = _layoutCaches[lineIndex];
    if (existing != null &&
        existing.matches(
          line: line,
          maxWidth: maxWidth,
          fontSize: fontSize,
          textAlign: textAlign,
          showTranslation: showTranslation,
          showTransliteration: showTransliteration,
          baseAlpha: baseAlpha,
          enableGlow: enableGlow,
          mainFontWeightOverride: widget.mainFontWeight,
          bgFontWeightOverride: widget.bgFontWeight,
          subtextScale: widget.subtextScale,
          romanOnly: widget.romanOnly,
        )) {
      return existing;
    }

    existing?.dispose();
    final created = LyricsLineLayoutCache(
      line: line,
      maxWidth: maxWidth,
      fontSize: fontSize,
      textAlign: textAlign,
      showTranslation: showTranslation,
      showTransliteration: showTransliteration,
      baseAlpha: baseAlpha,
      enableGlow: enableGlow,
      mainFontWeightOverride: widget.mainFontWeight,
      bgFontWeightOverride: widget.bgFontWeight,
      subtextScale: widget.subtextScale,
      romanOnly: widget.romanOnly,
    );
    _layoutCaches[lineIndex] = created;
    return created;
  }

  Widget _buildPlainLyricsView(LyricsDocument doc) {
    final occluded = math.max(0.0, widget.extraBottomInset);
    return ListView.builder(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        28,
        occluded > 0 ? 18 : 36,
        28,
        math.max(64.0, widget.controlsBottomInset + occluded + 32.0),
      ),
      itemCount: doc.lines.length + 1,
      itemBuilder: (context, index) {
        if (index == doc.lines.length) {
          return _buildAttributionFooter(doc);
        }
        final line = doc.lines[index];
        final translit = line.transliteration?.trim() ?? '';
        final useRomanAsMain =
            widget.showTransliteration &&
            widget.romanOnly &&
            translit.isNotEmpty;
        final mainText = useRomanAsMain ? translit : line.text;
        final translation = line.translation?.trim() ?? '';
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                mainText,
                style: TextStyle(
                  fontSize: 22 * widget.fontScale,
                  height: 1.42,
                  fontWeight: widget.mainFontWeight ?? FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.88),
                ),
              ),
              if (widget.showTransliteration &&
                  !useRomanAsMain &&
                  translit.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  translit,
                  style: TextStyle(
                    fontSize: 13.5 * widget.subtextScale,
                    height: 1.34,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.68),
                  ),
                ),
              ],
              if (widget.showTranslation && translation.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  translation,
                  style: TextStyle(
                    fontSize: 14.5 * widget.subtextScale,
                    height: 1.38,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.62),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildAttributionFooter(LyricsDocument doc) {
    return UnisonAttributionFooter(
      source: doc.source,
      videoId: doc.videoId,
      attribution: doc.attribution,
      confidence: doc.confidence,
      score: widget.unisonScore,
      hasReported: widget.hasUnisonReported,
      onReport: widget.onUnisonReport,
      canRequestLyrics: widget.canRequestUnisonLyrics,
      isRequestingLyrics: widget.isRequestingUnisonLyrics,
      isLyricsRequested: widget.isUnisonLyricsRequested,
      requestCount: widget.unisonRequestCount,
      onRequestLyrics: widget.onRequestUnisonLyrics,
    );
  }

  Widget _buildStatusView({
    required IconData icon,
    required String title,
    required String subtitle,
    required LyricsDocument doc,
    bool showRetry = false,
    bool showRequestButton = false,
  }) {
    final occluded = math.max(0.0, widget.extraBottomInset);
    return Padding(
      padding: EdgeInsets.only(bottom: occluded),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: Icon(
                  icon,
                  size: 34,
                  color: Colors.white.withValues(alpha: 0.88),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: Colors.white.withValues(alpha: 0.68),
                ),
              ),
              if (showRetry || showRequestButton) ...[
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    if (showRetry)
                      OutlinedButton.icon(
                        onPressed: widget.onRetryFetch,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(context.l10n.commonRetry),
                      ),
                    if (showRequestButton)
                      FilledButton.tonalIcon(
                        key: const Key('lyrics_unison_request_btn'),
                        onPressed:
                            (widget.isRequestingUnisonLyrics ||
                                widget.isUnisonLyricsRequested)
                            ? null
                            : widget.onRequestUnisonLyrics,
                        icon: Icon(
                          widget.isUnisonLyricsRequested
                              ? Icons.check_circle_outline_rounded
                              : Icons.add_comment_outlined,
                          size: 18,
                        ),
                        label: Text(
                          widget.isRequestingUnisonLyrics
                              ? context.l10n.lyricsRequestSending
                              : widget.isUnisonLyricsRequested
                              ? (widget.unisonRequestCount != null
                                    ? context.l10n.lyricsRequestedCount(
                                        widget.unisonRequestCount!,
                                      )
                                    : context.l10n.lyricsRequested)
                              : context.l10n.lyricsRequestBetterLyrics,
                        ),
                      ),
                  ],
                ),
              ],
              if (doc.attribution != null) ...[
                const SizedBox(height: 12),
                _buildAttributionFooter(doc),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncedLyricsLineTile extends StatelessWidget {
  const _SyncedLyricsLineTile({
    required this.line,
    required this.lineIndex,
    required this.maxWidth,
    required this.fontSize,
    required this.verticalPadding,
    required this.lineAlign,
    required this.activeIndexListenable,
    required this.userScrollingListenable,
    required this.hoveredIndexListenable,
    required this.positionMsListenable,
    required this.offsetMs,
    required this.showTranslation,
    required this.showTransliteration,
    required this.lowPowerMode,
    required this.simplifiedSweep,
    required this.textEffects,
    required this.cacheLookup,
    required this.onHeightMeasured,
    required this.onHoverChanged,
    required this.onTap,
  });

  final LyricsLine line;
  final int lineIndex;
  final double maxWidth;
  final double fontSize;
  final double verticalPadding;
  final TextAlign lineAlign;
  final ValueListenable<int> activeIndexListenable;
  final ValueListenable<bool> userScrollingListenable;
  final ValueListenable<int?> hoveredIndexListenable;
  final ValueListenable<int> positionMsListenable;
  final int offsetMs;
  final bool showTranslation;
  final bool showTransliteration;
  final bool lowPowerMode;
  final bool simplifiedSweep;
  final bool textEffects;
  final LyricsLineLayoutCache Function({
    required int lineIndex,
    required LyricsLine line,
    required double maxWidth,
    required double fontSize,
    required TextAlign textAlign,
    required bool showTranslation,
    required bool showTransliteration,
    required double baseAlpha,
    required bool enableGlow,
  })
  cacheLookup;
  final ValueChanged<double> onHeightMeasured;
  final ValueChanged<bool> onHoverChanged;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: activeIndexListenable,
      builder: (context, activeIndex, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: userScrollingListenable,
          builder: (context, isUserScrolling, _) {
            return ValueListenableBuilder<int?>(
              valueListenable: hoveredIndexListenable,
              builder: (context, hoveredIndex, _) {
                final isHovered = hoveredIndex == lineIndex;
                final isPrimaryActive = activeIndex == lineIndex;
                final currentEffectiveMs =
                    positionMsListenable.value + offsetMs;
                final isOverlapDuetActive =
                    activeIndex >= 0 &&
                    !isPrimaryActive &&
                    isLineInActiveWindow(line, currentEffectiveMs);
                final isActive = isPrimaryActive || isOverlapDuetActive;

                final signedDelta = activeIndex < 0
                    ? (lineIndex + 1)
                    : (lineIndex - activeIndex);
                final absDist = signedDelta.abs();

                final double targetOpacity;
                if (isActive || isHovered || isUserScrolling) {
                  targetOpacity = 1.0;
                } else if (signedDelta == 1) {
                  targetOpacity = 0.92;
                } else if (signedDelta == -1) {
                  targetOpacity = 0.48;
                } else if (absDist == 2) {
                  targetOpacity = signedDelta < 0 ? 0.38 : 0.80;
                } else {
                  targetOpacity = signedDelta < 0 ? 0.32 : 0.68;
                }

                final effectiveSigma = lyricsLineBlurSigma(
                  signedDelta: signedDelta,
                  isActive: isActive,
                  isHovered: isHovered,
                  isUserScrolling: isUserScrolling,
                  lowPowerMode: lowPowerMode,
                );
                final double baseAlpha = (isUserScrolling || isHovered)
                    ? 0.78
                    : 0.32;

                final cache = cacheLookup(
                  lineIndex: lineIndex,
                  line: line,
                  maxWidth: maxWidth,
                  fontSize: fontSize,
                  textAlign: lineAlign,
                  showTranslation: showTranslation,
                  showTransliteration: showTransliteration,
                  baseAlpha: baseAlpha,
                  enableGlow: textEffects && !lowPowerMode,
                );

                onHeightMeasured(cache.totalHeight + verticalPadding * 2);

                final painter = LyricsLinePainter(
                  layoutCache: cache,
                  isActiveLine: isActive,
                  effectivePositionMs: currentEffectiveMs,
                  // アクティブ行のみ毎フレーム（60/120fps）再描画し、非アクティブ行を省電力化する
                  positionMsListenable: isActive ? positionMsListenable : null,
                  offsetMs: offsetMs,
                  enableLift: textEffects && !simplifiedSweep,
                  simplifiedSweep: simplifiedSweep,
                );

                Widget content = SizedBox(
                  width: maxWidth,
                  height: cache.totalHeight,
                  child: CustomPaint(painter: painter),
                );

                if (!lowPowerMode) {
                  content = TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: effectiveSigma),
                    duration: lyricsLineTransitionDuration,
                    curve: lyricsLineTransitionCurve,
                    builder: (context, sigma, child) {
                      if (sigma < 0.08) {
                        return child!;
                      }
                      return ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: sigma,
                          sigmaY: sigma,
                        ),
                        child: child,
                      );
                    },
                    child: content,
                  );

                  final scaleAlignment = switch (lineAlign) {
                    TextAlign.center => Alignment.center,
                    TextAlign.right => Alignment.centerRight,
                    _ => Alignment.centerLeft,
                  };

                  content = AnimatedOpacity(
                    opacity: targetOpacity,
                    duration: lyricsLineTransitionDuration,
                    curve: lyricsLineTransitionCurve,
                    child: AnimatedScale(
                      scale: isActive ? 1.0 : 0.95,
                      alignment: scaleAlignment,
                      duration: lyricsLineTransitionDuration,
                      curve: lyricsLineTransitionCurve,
                      child: content,
                    ),
                  );
                }

                return RepaintBoundary(
                  child: MouseRegion(
                    cursor: onTap != null
                        ? SystemMouseCursors.click
                        : MouseCursor.defer,
                    onEnter: (_) => onHoverChanged(true),
                    onExit: (_) => onHoverChanged(false),
                    child: InkWell(
                      onTap: onTap,
                      borderRadius: BorderRadius.circular(14),
                      hoverColor: Colors.white.withValues(alpha: 0.06),
                      splashColor: Colors.white.withValues(alpha: 0.12),
                      highlightColor: Colors.white.withValues(alpha: 0.05),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: verticalPadding,
                          horizontal: 6,
                        ),
                        child: content,
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _InterludeRowSlot extends StatelessWidget {
  const _InterludeRowSlot({
    required this.afterLineIndex,
    required this.activeGapListenable,
    required this.positionMsListenable,
    required this.offsetMs,
    required this.lowPowerMode,
  });

  final int afterLineIndex;
  final ValueListenable<LyricsGapInfo?> activeGapListenable;
  final ValueListenable<int> positionMsListenable;
  final int offsetMs;
  final bool lowPowerMode;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<LyricsGapInfo?>(
      valueListenable: activeGapListenable,
      builder: (context, gap, _) {
        if (gap == null || gap.afterLineIndex != afterLineIndex) {
          return const SizedBox.shrink();
        }
        return ValueListenableBuilder<int>(
          valueListenable: positionMsListenable,
          builder: (context, posMs, _) {
            final effective = posMs + offsetMs;
            final progress = gap.durationMs > 0
                ? ((effective - gap.startMs) / gap.durationMs).clamp(0.0, 1.0)
                : 0.0;
            final wavePhase = lowPowerMode ? 0.0 : (effective / 280.0);

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: RepaintBoundary(
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: CustomPaint(
                      painter: _LiquidNotePainter(
                        progress: progress,
                        wavePhase: wavePhase,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _LiquidNotePainter extends CustomPainter {
  const _LiquidNotePainter({required this.progress, required this.wavePhase});

  final double progress;
  final double wavePhase;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 洗練された八分音符 (♪) ベクターシルエット
    final notePath = Path()
      // 符頭 (楕円・わずかに傾き)
      ..addOval(
        Rect.fromCenter(
          center: Offset(w * 0.36, h * 0.74),
          width: w * 0.42,
          height: h * 0.28,
        ),
      )
      // 符幹
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.49, h * 0.14, w * 0.09, h * 0.58),
          Radius.circular(w * 0.045),
        ),
      );

    // 符尾（旗）
    final flagPath = Path()
      ..moveTo(w * 0.54, h * 0.14)
      ..cubicTo(w * 0.78, h * 0.19, w * 0.88, h * 0.34, w * 0.74, h * 0.50)
      ..cubicTo(w * 0.76, h * 0.37, w * 0.67, h * 0.28, w * 0.54, h * 0.25)
      ..close();

    final fullPath = Path.combine(PathOperation.union, notePath, flagPath);

    // ベースの半透明シルエット
    canvas.drawPath(
      fullPath,
      Paint()..color = Colors.white.withValues(alpha: 0.24),
    );

    if (progress <= 0.005) {
      return;
    }

    // 下から上へ満たされる液体波面（Better Lyrics instrumental.css 準拠）
    final fillTopY = h * (0.86 - 0.74 * progress);
    final waveAmp = progress >= 0.99 ? 0.0 : (h * 0.045);
    final wavePath = Path()..moveTo(0, h);
    for (double x = 0; x <= w; x += 2.0) {
      final y =
          fillTopY + math.sin((x / w) * math.pi * 2.2 + wavePhase) * waveAmp;
      wavePath.lineTo(x, y);
    }
    wavePath
      ..lineTo(w, h)
      ..close();

    canvas.save();
    canvas.clipPath(fullPath);
    canvas.drawPath(wavePath, Paint()..color = Colors.white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidNotePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.wavePhase != wavePhase;
  }
}
