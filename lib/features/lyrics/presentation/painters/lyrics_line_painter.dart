import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/lyrics_models.dart';

/// 単語・音節矩形と TextPainter レイアウトを事前計算しキャッシュするモデル。
///
/// 毎フレームの `paint()` 内で `TextPainter.layout()` を実行せず、
/// 歌詞読込時および描画幅・文字サイズ・設定変更時のみ再計算する。
class LyricsLineLayoutCache {
  LyricsLineLayoutCache({
    required this.line,
    required this.maxWidth,
    required this.fontSize,
    required this.textAlign,
    required this.showTranslation,
    required this.showTransliteration,
    required this.baseAlpha,
    required this.enableGlow,
    this.mainFontWeightOverride,
    this.bgFontWeightOverride,
    this.subtextScale = 1.0,
    this.romanOnly = false,
  }) {
    _build();
  }

  final LyricsLine line;
  final double maxWidth;
  final double fontSize;
  final TextAlign textAlign;
  final bool showTranslation;
  final bool showTransliteration;
  final double baseAlpha;
  final bool enableGlow;
  final FontWeight? mainFontWeightOverride;
  final FontWeight? bgFontWeightOverride;
  final double subtextScale;
  final bool romanOnly;

  /// このキャッシュで実際にメイン位置へ描画されているテキスト（テスト検証用）。
  late final String displayedMainText;

  /// このキャッシュで実際にメイン位置へ適用された字の太さ（テスト検証用）。
  late final FontWeight effectiveMainWeight;

  /// 対訳の実効フォントサイズ（対訳が無い場合は 0）。
  double effectiveTranslationFontSize = 0;

  /// ローマ字ピルの実効フォントサイズ（ピルが無い場合は 0）。
  double get effectiveTranslitFontSize => _translitFontSize;

  static const double translitPillPaddingX = 12.0;
  static const double translitPillPaddingY = 4.5;

  late final TextPainter _mainDimPainter;
  late final TextPainter _mainLitPainter;
  late final TextPainter _mainGlowPainter;
  late final _TimedTrackLayout _mainTrackLayout;
  late final double effectiveMainFontSize;

  TextPainter? _bgDimPainter;
  TextPainter? _bgLitPainter;
  TextPainter? _bgGlowPainter;
  _TimedTrackLayout _bgTrackLayout = const _TimedTrackLayout.empty();
  double _bgTopOffset = 0;
  double _bgFontSize = 0;

  TextPainter? _translitDimPainter;
  TextPainter? _translitLitPainter;
  TextPainter? _translitGlowPainter;
  _TimedTrackLayout _translitTrackLayout = const _TimedTrackLayout.empty();
  double _translitTopOffset = 0;
  double _translitFontSize = 0;
  double _translitPillWidth = 0;
  double _translitPillHeight = 0;

  TextPainter? _translationDimPainter;
  TextPainter? _translationLitPainter;
  double _translationTopOffset = 0;

  late final double totalHeight;

  void _build() {
    effectiveMainFontSize = line.isBackgroundVocal
        ? (fontSize * 0.74)
        : fontSize;
    final defaultMainWeight = line.isBackgroundVocal
        ? FontWeight.w600
        : FontWeight.w700;
    final mainWeight = line.isBackgroundVocal
        ? (bgFontWeightOverride ?? defaultMainWeight)
        : (mainFontWeightOverride ?? defaultMainWeight);
    effectiveMainWeight = mainWeight;
    final bgVocalWeight = bgFontWeightOverride ?? FontWeight.w600;
    final letterSpacing = line.isBackgroundVocal ? -0.15 : -0.35;

    final translitText = line.transliteration?.trim() ?? '';
    final useRomanAsMain =
        showTransliteration && romanOnly && translitText.isNotEmpty;
    displayedMainText = useRomanAsMain ? translitText : line.text;
    final mainSpans = useRomanAsMain
        ? (line.hasTransliterationTiming
              ? line.transliterationSpans
              : const <LyricsSpan>[])
        : line.spans;

    final dimStyle = TextStyle(
      fontSize: effectiveMainFontSize,
      height: 1.333,
      fontWeight: mainWeight,
      letterSpacing: letterSpacing,
      color: Colors.white.withValues(alpha: baseAlpha),
    );

    final litStyle = TextStyle(
      fontSize: effectiveMainFontSize,
      height: 1.333,
      fontWeight: mainWeight,
      letterSpacing: letterSpacing,
      color: Colors.white.withValues(alpha: 0.96),
    );

    final glowStyle = TextStyle(
      fontSize: effectiveMainFontSize,
      height: 1.333,
      fontWeight: mainWeight,
      letterSpacing: letterSpacing,
      color: Colors.white,
      shadows: enableGlow
          ? [
              Shadow(
                color: Colors.white.withValues(alpha: 0.36),
                blurRadius: 10,
              ),
            ]
          : null,
    );

    _mainDimPainter = TextPainter(
      text: TextSpan(text: displayedMainText, style: dimStyle),
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
    )..layout(maxWidth: maxWidth);

    _mainLitPainter = TextPainter(
      text: TextSpan(text: displayedMainText, style: litStyle),
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
    )..layout(maxWidth: maxWidth);

    _mainGlowPainter = TextPainter(
      text: TextSpan(text: displayedMainText, style: glowStyle),
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
    )..layout(maxWidth: maxWidth);

    _mainTrackLayout = _buildTimedTrackLayout(
      _mainDimPainter,
      displayedMainText,
      mainSpans,
      dimStyle: dimStyle,
      litStyle: litStyle,
      glowStyle: glowStyle,
    );

    var cursorY = _mainDimPainter.height;

    final bgText = line.backgroundText;
    if (bgText.isNotEmpty && !line.isBackgroundVocal) {
      cursorY += 6;
      _bgTopOffset = cursorY;
      _bgFontSize = (fontSize * 0.70).clamp(14.0, 26.0);

      final bgDimStyle = TextStyle(
        fontSize: _bgFontSize,
        height: 1.30,
        fontWeight: bgVocalWeight,
        letterSpacing: -0.15,
        color: Colors.white.withValues(
          alpha: (baseAlpha * 0.88).clamp(0.18, 0.78),
        ),
      );
      final bgLitStyle = TextStyle(
        fontSize: _bgFontSize,
        height: 1.30,
        fontWeight: bgVocalWeight,
        letterSpacing: -0.15,
        color: Colors.white.withValues(alpha: 0.90),
      );
      final bgGlowStyle = TextStyle(
        fontSize: _bgFontSize,
        height: 1.30,
        fontWeight: bgVocalWeight,
        letterSpacing: -0.15,
        color: Colors.white.withValues(alpha: 0.96),
        shadows: enableGlow
            ? [
                Shadow(
                  color: Colors.white.withValues(alpha: 0.30),
                  blurRadius: 9,
                ),
              ]
            : null,
      );

      _bgDimPainter = TextPainter(
        text: TextSpan(text: bgText, style: bgDimStyle),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: maxWidth);

      _bgLitPainter = TextPainter(
        text: TextSpan(text: bgText, style: bgLitStyle),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: maxWidth);

      _bgGlowPainter = TextPainter(
        text: TextSpan(text: bgText, style: bgGlowStyle),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: maxWidth);

      _bgTrackLayout = _buildTimedTrackLayout(
        _bgDimPainter!,
        bgText,
        line.backgroundVocals,
        dimStyle: bgDimStyle,
        litStyle: bgLitStyle,
        glowStyle: bgGlowStyle,
      );
      cursorY += _bgDimPainter!.height;
    }

    if (showTransliteration && !useRomanAsMain && translitText.isNotEmpty) {
      cursorY += 10;
      _translitTopOffset = cursorY;
      _translitFontSize = ((fontSize * 0.43).clamp(13.0, 16.5) * subtextScale)
          .clamp(9.0, 28.0);
      final translitMaxWidth = math.max(
        40.0,
        maxWidth - translitPillPaddingX * 2,
      );

      final translitDimStyle = TextStyle(
        fontSize: _translitFontSize,
        height: 1.32,
        fontWeight: FontWeight.w500,
        color: Colors.white.withValues(
          alpha: (baseAlpha * 1.30).clamp(0.36, 0.72),
        ),
      );
      final translitLitStyle = TextStyle(
        fontSize: _translitFontSize,
        height: 1.32,
        fontWeight: FontWeight.w600,
        color: Colors.white.withValues(alpha: 0.95),
      );
      final translitGlowStyle = TextStyle(
        fontSize: _translitFontSize,
        height: 1.32,
        fontWeight: FontWeight.w600,
        color: Colors.white,
        shadows: enableGlow
            ? [
                Shadow(
                  color: Colors.white.withValues(alpha: 0.28),
                  blurRadius: 7,
                ),
              ]
            : null,
      );

      _translitDimPainter = TextPainter(
        text: TextSpan(text: translitText, style: translitDimStyle),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: translitMaxWidth);

      _translitLitPainter = TextPainter(
        text: TextSpan(text: translitText, style: translitLitStyle),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: translitMaxWidth);

      _translitGlowPainter = TextPainter(
        text: TextSpan(text: translitText, style: translitGlowStyle),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: translitMaxWidth);

      if (line.hasTransliterationTiming) {
        _translitTrackLayout = _buildTimedTrackLayout(
          _translitDimPainter!,
          translitText,
          line.transliterationSpans,
          dimStyle: translitDimStyle,
          litStyle: translitLitStyle,
          glowStyle: translitGlowStyle,
        );
      }

      _translitPillWidth = math.min(
        maxWidth,
        _translitDimPainter!.width + translitPillPaddingX * 2,
      );
      _translitPillHeight =
          _translitDimPainter!.height + translitPillPaddingY * 2;
      cursorY += _translitPillHeight;
    }

    final translationText = line.translation?.trim() ?? '';
    if (showTranslation && translationText.isNotEmpty) {
      cursorY += 8;
      _translationTopOffset = cursorY;
      final translationSize =
          ((fontSize * 0.47).clamp(13.5, 18.5) * subtextScale).clamp(9.5, 30.0);
      effectiveTranslationFontSize = translationSize;
      _translationDimPainter = TextPainter(
        text: TextSpan(
          text: translationText,
          style: TextStyle(
            fontSize: translationSize,
            height: 1.36,
            fontWeight: FontWeight.w600,
            color: Colors.white.withValues(
              alpha: (baseAlpha * 1.35).clamp(0.40, 0.68),
            ),
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: maxWidth);

      _translationLitPainter = TextPainter(
        text: TextSpan(
          text: translationText,
          style: TextStyle(
            fontSize: translationSize,
            height: 1.36,
            fontWeight: FontWeight.w600,
            color: Colors.white.withValues(alpha: 0.72),
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: textAlign,
      )..layout(maxWidth: maxWidth);

      cursorY += _translationDimPainter!.height;
    }

    totalHeight = cursorY;
  }

  _TimedTrackLayout _buildTimedTrackLayout(
    TextPainter painter,
    String fullText,
    List<LyricsSpan> spans, {
    required TextStyle dimStyle,
    required TextStyle litStyle,
    required TextStyle glowStyle,
  }) {
    if (spans.isEmpty || fullText.isEmpty) {
      return const _TimedTrackLayout.empty();
    }

    final lineMetrics = painter.computeLineMetrics();
    final result = <_CachedSpanBoxes>[];
    final gaps = <_StaticGapSegment>[];
    var searchStart = 0;
    var uncoveredCursor = 0;

    void addGapIfVisible(int start, int end) {
      if (start >= end) return;
      final segment = fullText.substring(start, end);
      if (segment.trim().isEmpty) return;
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      if (boxes.isNotEmpty) {
        gaps.add(_StaticGapSegment(boxes: boxes));
      }
    }

    for (final span in spans) {
      final token = span.text;
      if (token.isEmpty) {
        continue;
      }
      var idx = fullText.indexOf(token, searchStart);
      if (idx < 0) {
        idx = fullText.indexOf(token);
      }
      if (idx < 0) {
        continue;
      }
      final endIdx = (idx + token.length).clamp(0, fullText.length);
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: idx, extentOffset: endIdx),
      );
      if (boxes.isNotEmpty) {
        if (idx >= uncoveredCursor) {
          addGapIfVisible(uncoveredCursor, idx);
          uncoveredCursor = endIdx;
        }

        var totalWidth = 0.0;
        for (final b in boxes) {
          totalWidth += math.max(0.0, b.right - b.left);
        }

        TextPainter? singleDim;
        TextPainter? singleLit;
        TextPainter? singleGlow;
        var singlePaintY = 0.0;

        if (boxes.length == 1) {
          singleDim = TextPainter(
            text: TextSpan(text: token, style: dimStyle),
            textDirection: TextDirection.ltr,
          )..layout();

          singleLit = TextPainter(
            text: TextSpan(text: token, style: litStyle),
            textDirection: TextDirection.ltr,
          )..layout();

          singleGlow = TextPainter(
            text: TextSpan(text: token, style: glowStyle),
            textDirection: TextDirection.ltr,
          )..layout();

          final box = boxes.first;
          singlePaintY = _resolveBaselinePaintY(
            box: box,
            lineMetrics: lineMetrics,
            singleSpanPainter: singleLit,
          );
        }

        result.add(
          _CachedSpanBoxes(
            span: span,
            boxes: boxes,
            totalBoxWidth: totalWidth,
            spanDimPainter: singleDim,
            spanLitPainter: singleLit,
            spanGlowPainter: singleGlow,
            singleBoxPaintY: singlePaintY,
          ),
        );
      }
      searchStart = endIdx;
      if (span.hasTrailingSpace &&
          searchStart < fullText.length &&
          fullText[searchStart] == ' ') {
        searchStart++;
      }
    }

    addGapIfVisible(uncoveredCursor, fullText.length);

    return _TimedTrackLayout(
      spanBoxes: List.unmodifiable(result),
      gapSegments: List.unmodifiable(gaps),
    );
  }

  double _resolveBaselinePaintY({
    required ui.TextBox box,
    required List<ui.LineMetrics> lineMetrics,
    required TextPainter singleSpanPainter,
  }) {
    if (lineMetrics.isEmpty) {
      return box.top;
    }

    final boxCenterY = (box.top + box.bottom) * 0.5;
    var bestMetric = lineMetrics.first;
    var bestDistance = double.infinity;

    for (final metric in lineMetrics) {
      final lineTop = metric.baseline - metric.ascent;
      final lineBottom = metric.baseline + metric.descent;
      if (boxCenterY >= lineTop - 1.0 && boxCenterY <= lineBottom + 1.0) {
        bestMetric = metric;
        break;
      }
      final midY = (lineTop + lineBottom) * 0.5;
      final dist = (boxCenterY - midY).abs();
      if (dist < bestDistance) {
        bestDistance = dist;
        bestMetric = metric;
      }
    }

    final spanBaseline = singleSpanPainter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    return bestMetric.baseline - spanBaseline;
  }

  bool matches({
    required LyricsLine line,
    required double maxWidth,
    required double fontSize,
    required TextAlign textAlign,
    required bool showTranslation,
    required bool showTransliteration,
    required double baseAlpha,
    required bool enableGlow,
    FontWeight? mainFontWeightOverride,
    FontWeight? bgFontWeightOverride,
    double subtextScale = 1.0,
    bool romanOnly = false,
  }) {
    return this.line == line &&
        (this.maxWidth - maxWidth).abs() < 0.5 &&
        (this.fontSize - fontSize).abs() < 0.2 &&
        this.textAlign == textAlign &&
        this.showTranslation == showTranslation &&
        this.showTransliteration == showTransliteration &&
        (this.baseAlpha - baseAlpha).abs() < 0.01 &&
        this.enableGlow == enableGlow &&
        this.mainFontWeightOverride == mainFontWeightOverride &&
        this.bgFontWeightOverride == bgFontWeightOverride &&
        (this.subtextScale - subtextScale).abs() < 0.005 &&
        this.romanOnly == romanOnly;
  }

  void _disposeSpanList(List<_CachedSpanBoxes> list) {
    for (final item in list) {
      item.spanDimPainter?.dispose();
      item.spanLitPainter?.dispose();
      item.spanGlowPainter?.dispose();
    }
  }

  void dispose() {
    _disposeSpanList(_mainTrackLayout.spanBoxes);
    _disposeSpanList(_bgTrackLayout.spanBoxes);
    _disposeSpanList(_translitTrackLayout.spanBoxes);
    _mainDimPainter.dispose();
    _mainLitPainter.dispose();
    _mainGlowPainter.dispose();
    _bgDimPainter?.dispose();
    _bgLitPainter?.dispose();
    _bgGlowPainter?.dispose();
    _translitDimPainter?.dispose();
    _translitLitPainter?.dispose();
    _translitGlowPainter?.dispose();
    _translationDimPainter?.dispose();
    _translationLitPainter?.dispose();
  }
}

class _TimedTrackLayout {
  const _TimedTrackLayout({required this.spanBoxes, required this.gapSegments});

  const _TimedTrackLayout.empty()
    : spanBoxes = const [],
      gapSegments = const [];

  final List<_CachedSpanBoxes> spanBoxes;
  final List<_StaticGapSegment> gapSegments;

  bool get isNotEmpty => spanBoxes.isNotEmpty;
}

class _StaticGapSegment {
  const _StaticGapSegment({required this.boxes});

  final List<ui.TextBox> boxes;
}

class _CachedSpanBoxes {
  const _CachedSpanBoxes({
    required this.span,
    required this.boxes,
    required this.totalBoxWidth,
    this.spanDimPainter,
    this.spanLitPainter,
    this.spanGlowPainter,
    this.singleBoxPaintY = 0.0,
  });

  final LyricsSpan span;
  final List<ui.TextBox> boxes;
  final double totalBoxWidth;
  final TextPainter? spanDimPainter;
  final TextPainter? spanLitPainter;
  final TextPainter? spanGlowPainter;
  final double singleBoxPaintY;
}

/// 事前レイアウト済みキャッシュを用いて Better Lyrics 3.0.2 準拠の
/// フェザーグラデーションワイプを描画する CustomPainter。
///
/// 音節の浮き上がりは [enableLift]、発光は [LyricsLineLayoutCache.enableGlow]
/// が true のときだけ付ける。
class LyricsLinePainter extends CustomPainter {
  LyricsLinePainter({
    required this.layoutCache,
    required this.isActiveLine,
    required this.effectivePositionMs,
    this.positionMsListenable,
    this.offsetMs = 0,
    this.enableLift = false,
    this.simplifiedSweep = false,
  }) : super(repaint: positionMsListenable);

  final LyricsLineLayoutCache layoutCache;
  final bool isActiveLine;
  final int effectivePositionMs;
  final ValueListenable<int>? positionMsListenable;
  final int offsetMs;

  /// Whether syllables rise slightly while they light up.
  final bool enableLift;

  /// When true (used on Google TV), avoids `canvas.saveLayer` offscreen passes
  /// in line fades and single-box syllable sweeps.
  final bool simplifiedSweep;

  @override
  void paint(Canvas canvas, Size size) {
    final currentEffectiveMs = positionMsListenable != null
        ? positionMsListenable!.value + offsetMs
        : effectivePositionMs;

    final line = layoutCache.line;
    final alignOffsetX = _alignmentOffsetX(
      size.width,
      layoutCache._mainDimPainter.width,
    );

    if (layoutCache._mainTrackLayout.isNotEmpty) {
      _paintTimedTextTrack(
        canvas: canvas,
        dimPainter: layoutCache._mainDimPainter,
        litPainter: layoutCache._mainLitPainter,
        trackLayout: layoutCache._mainTrackLayout,
        origin: Offset(alignOffsetX, 0),
        isActiveLine: isActiveLine,
        effectiveMs: currentEffectiveMs,
        fontSizeForLift: layoutCache.effectiveMainFontSize,
      );
    } else if (!isActiveLine) {
      layoutCache._mainDimPainter.paint(canvas, Offset(alignOffsetX, 0));
    } else {
      _paintLineSyncFade(
        canvas: canvas,
        dimPainter: layoutCache._mainDimPainter,
        glowPainter: layoutCache._mainGlowPainter,
        origin: Offset(alignOffsetX, 0),
        lineStartMs: line.startMs,
        effectiveMs: currentEffectiveMs,
      );
    }

    if (layoutCache._bgDimPainter != null) {
      final bgOrigin = Offset(
        _alignmentOffsetX(size.width, layoutCache._bgDimPainter!.width),
        layoutCache._bgTopOffset,
      );
      if (layoutCache._bgTrackLayout.isNotEmpty) {
        _paintTimedTextTrack(
          canvas: canvas,
          dimPainter: layoutCache._bgDimPainter!,
          litPainter: layoutCache._bgLitPainter!,
          trackLayout: layoutCache._bgTrackLayout,
          origin: bgOrigin,
          isActiveLine: isActiveLine,
          effectiveMs: currentEffectiveMs,
          fontSizeForLift: layoutCache._bgFontSize,
        );
      } else {
        final painter = isActiveLine && layoutCache._bgLitPainter != null
            ? layoutCache._bgLitPainter!
            : layoutCache._bgDimPainter!;
        painter.paint(canvas, bgOrigin);
      }
    }

    if (layoutCache._translitDimPainter != null) {
      final pillLeft = _alignmentOffsetX(
        size.width,
        layoutCache._translitPillWidth,
      );
      final pillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          pillLeft,
          layoutCache._translitTopOffset,
          layoutCache._translitPillWidth,
          layoutCache._translitPillHeight,
        ),
        const Radius.circular(16),
      );
      canvas.drawRRect(
        pillRect,
        Paint()
          ..color = Colors.white.withValues(alpha: isActiveLine ? 0.08 : 0.045),
      );
      canvas.drawRRect(
        pillRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = Colors.white.withValues(alpha: isActiveLine ? 0.14 : 0.09),
      );

      final textOrigin = Offset(
        pillLeft + LyricsLineLayoutCache.translitPillPaddingX,
        layoutCache._translitTopOffset +
            LyricsLineLayoutCache.translitPillPaddingY,
      );

      if (layoutCache._translitTrackLayout.isNotEmpty) {
        _paintTimedTextTrack(
          canvas: canvas,
          dimPainter: layoutCache._translitDimPainter!,
          litPainter: layoutCache._translitLitPainter!,
          trackLayout: layoutCache._translitTrackLayout,
          origin: textOrigin,
          isActiveLine: isActiveLine,
          effectiveMs: currentEffectiveMs,
          fontSizeForLift: layoutCache._translitFontSize * 0.45,
        );
      } else if (!isActiveLine) {
        layoutCache._translitDimPainter!.paint(canvas, textOrigin);
      } else {
        (layoutCache._translitGlowPainter ?? layoutCache._translitLitPainter!)
            .paint(canvas, textOrigin);
      }
    }

    if (layoutCache._translationDimPainter != null) {
      final painter = isActiveLine && layoutCache._translationLitPainter != null
          ? layoutCache._translationLitPainter!
          : layoutCache._translationDimPainter!;
      final x = _alignmentOffsetX(size.width, painter.width);
      painter.paint(canvas, Offset(x, layoutCache._translationTopOffset));
    }
  }

  void _paintLineSyncFade({
    required Canvas canvas,
    required TextPainter dimPainter,
    required TextPainter glowPainter,
    required Offset origin,
    required int lineStartMs,
    required int effectiveMs,
  }) {
    if (simplifiedSweep) {
      glowPainter.paint(canvas, origin);
      return;
    }
    final elapsed = (effectiveMs - lineStartMs).clamp(0, 220);
    final t = (elapsed / 220.0).clamp(0.0, 1.0);
    if (t >= 0.999) {
      glowPainter.paint(canvas, origin);
      return;
    }
    dimPainter.paint(canvas, origin);
    if (t <= 0.001) return;

    final layerBounds = Rect.fromLTWH(
      origin.dx - 16,
      origin.dy - 16,
      glowPainter.width + 32,
      glowPainter.height + 32,
    );
    canvas.saveLayer(
      layerBounds,
      Paint()..color = Color.fromRGBO(255, 255, 255, t),
    );
    glowPainter.paint(canvas, origin);
    canvas.restore();
  }

  void _paintTimedTextTrack({
    required Canvas canvas,
    required TextPainter dimPainter,
    required TextPainter litPainter,
    required _TimedTrackLayout trackLayout,
    required Offset origin,
    required bool isActiveLine,
    required int effectiveMs,
    required double fontSizeForLift,
  }) {
    for (final gap in trackLayout.gapSegments) {
      for (final box in gap.boxes) {
        canvas.save();
        canvas.clipRect(box.toRect().shift(origin).inflate(1.5));
        dimPainter.paint(canvas, origin);
        canvas.restore();
      }
    }

    for (final entry in trackLayout.spanBoxes) {
      final span = entry.span;
      final duration = span.endMs - span.startMs;
      final double progress;
      if (!isActiveLine) {
        progress = 0.0;
      } else if (effectiveMs >= span.endMs ||
          (duration <= 0 && effectiveMs >= span.startMs)) {
        progress = 1.0;
      } else if (effectiveMs <= span.startMs || duration <= 0) {
        progress = 0.0;
      } else {
        progress = ((effectiveMs - span.startMs) / duration).clamp(0.0, 1.0);
      }

      // 未発光音節は定位置、発光・余韻音節は背景レイヤーと同一の liftY で一体描画する
      double liftY;
      final bool isRecentGlow;
      if (!isActiveLine || progress <= 0.0) {
        liftY = 0.0;
        isRecentGlow = false;
      } else if (progress < 1.0) {
        final wave = math.sin(progress * math.pi * 0.85).clamp(0.0, 1.0);
        liftY = -0.052 * fontSizeForLift * wave;
        isRecentGlow = true;
      } else {
        final afterEnd = math.max(0, effectiveMs - span.endMs);
        final settleT = 1.0 - (afterEnd / 450.0).clamp(0.0, 1.0);
        final tailWave = math.sin(math.pi * 0.85);
        liftY = -0.052 * fontSizeForLift * tailWave * settleT;
        isRecentGlow = afterEnd <= 240;
      }
      if (!enableLift) liftY = 0.0;

      // 単一ボックス音節はクリップ矩形を一切使わず専用ペインターで直接描画する
      if (entry.boxes.length == 1 &&
          entry.spanDimPainter != null &&
          entry.spanLitPainter != null &&
          entry.spanGlowPainter != null) {
        final box = entry.boxes.first;
        final boxRect = box.toRect().shift(origin);
        final boxWidth = math.max(0.0, boxRect.width);
        final spanOrigin = Offset(
          origin.dx + box.left,
          origin.dy + entry.singleBoxPaintY + liftY,
        );

        if (progress <= 0.0) {
          entry.spanDimPainter!.paint(canvas, spanOrigin);
          continue;
        }

        if (progress >= 1.0 || boxWidth <= 0.0) {
          final painter = isRecentGlow
              ? entry.spanGlowPainter!
              : entry.spanLitPainter!;
          painter.paint(canvas, spanOrigin);
          continue;
        }

        final liftedBoxRect = boxRect.shift(Offset(0, liftY));
        if (simplifiedSweep) {
          final splitX = liftedBoxRect.left + boxWidth * progress;
          canvas.save();
          canvas.clipRect(
            Rect.fromLTRB(
              liftedBoxRect.left - 1.5,
              liftedBoxRect.top - 6.0,
              splitX,
              liftedBoxRect.bottom + 6.0,
            ),
          );
          entry.spanLitPainter!.paint(canvas, spanOrigin);
          canvas.restore();

          canvas.save();
          canvas.clipRect(
            Rect.fromLTRB(
              splitX,
              liftedBoxRect.top - 6.0,
              liftedBoxRect.right + 1.5,
              liftedBoxRect.bottom + 6.0,
            ),
          );
          entry.spanDimPainter!.paint(canvas, spanOrigin);
          canvas.restore();
          continue;
        }

        // 未発光部分と発光ワイプを完全に同じ座標へ描き、二重残像を発生させない
        entry.spanDimPainter!.paint(canvas, spanOrigin);

        final layerRect = Rect.fromLTRB(
          liftedBoxRect.left - 24.0,
          liftedBoxRect.top - 24.0,
          liftedBoxRect.right + 24.0,
          liftedBoxRect.bottom + 24.0,
        );
        canvas.saveLayer(layerRect, Paint());
        entry.spanGlowPainter!.paint(canvas, spanOrigin);

        final featherWidth = (boxWidth * 0.24).clamp(6.0, 16.0);
        final halfFeather = featherWidth * 0.5;
        final sweepCenter = liftedBoxRect.left + boxWidth * progress;
        final gradStart = sweepCenter - halfFeather + (halfFeather * progress);
        final gradEnd = gradStart + featherWidth;

        final maskPaint = Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(
            Offset(gradStart, liftedBoxRect.top),
            Offset(gradEnd, liftedBoxRect.top),
            const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
          );
        canvas.drawRect(layerRect, maskPaint);
        canvas.restore();
        continue;
      }

      // 複数行折り返し時は未発光・発光領域を左右に排他クリップし同一 liftY で描画する
      final totalWidth = entry.totalBoxWidth > 0 ? entry.totalBoxWidth : 1.0;
      final targetSpanWidth = totalWidth * progress;
      final paintOrigin = Offset(origin.dx, origin.dy + liftY);
      var consumedWidth = 0.0;

      for (final box in entry.boxes) {
        final boxRect = box.toRect().shift(origin);
        final boxWidth = math.max(0.0, boxRect.width);
        final double boxProgress;
        if (progress <= 0.0) {
          boxProgress = 0.0;
        } else if (progress >= 1.0 || boxWidth <= 0.0) {
          boxProgress = 1.0;
        } else {
          boxProgress = ((targetSpanWidth - consumedWidth) / boxWidth).clamp(
            0.0,
            1.0,
          );
        }
        consumedWidth += boxWidth;

        final liftedBoxRect = boxRect.shift(Offset(0, liftY));
        if (boxProgress <= 0.0) {
          canvas.save();
          canvas.clipRect(liftedBoxRect.inflate(1.5));
          dimPainter.paint(canvas, paintOrigin);
          canvas.restore();
        } else if (boxProgress >= 1.0) {
          canvas.save();
          canvas.clipRect(
            Rect.fromLTRB(
              liftedBoxRect.left - 1.5,
              liftedBoxRect.top - 6.0,
              liftedBoxRect.right + 1.5,
              liftedBoxRect.bottom + 6.0,
            ),
          );
          litPainter.paint(canvas, paintOrigin);
          canvas.restore();
        } else {
          final splitX = liftedBoxRect.left + boxWidth * boxProgress;
          canvas.save();
          canvas.clipRect(
            Rect.fromLTRB(
              liftedBoxRect.left - 1.5,
              liftedBoxRect.top - 6.0,
              splitX,
              liftedBoxRect.bottom + 6.0,
            ),
          );
          litPainter.paint(canvas, paintOrigin);
          canvas.restore();

          canvas.save();
          canvas.clipRect(
            Rect.fromLTRB(
              splitX,
              liftedBoxRect.top - 6.0,
              liftedBoxRect.right + 1.5,
              liftedBoxRect.bottom + 6.0,
            ),
          );
          dimPainter.paint(canvas, paintOrigin);
          canvas.restore();
        }
      }
    }
  }

  double _alignmentOffsetX(double availableWidth, double painterWidth) {
    if (layoutCache.textAlign == TextAlign.right) {
      return (availableWidth - painterWidth).clamp(0.0, availableWidth);
    }
    if (layoutCache.textAlign == TextAlign.center) {
      return ((availableWidth - painterWidth) * 0.5).clamp(0.0, availableWidth);
    }
    return 0.0;
  }

  @override
  bool shouldRepaint(covariant LyricsLinePainter oldDelegate) {
    return oldDelegate.layoutCache != layoutCache ||
        oldDelegate.isActiveLine != isActiveLine ||
        oldDelegate.offsetMs != offsetMs ||
        oldDelegate.enableLift != enableLift ||
        oldDelegate.simplifiedSweep != simplifiedSweep ||
        oldDelegate.positionMsListenable != positionMsListenable ||
        (isActiveLine &&
            oldDelegate.effectivePositionMs != effectivePositionMs);
  }
}
