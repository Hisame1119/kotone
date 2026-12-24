import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/painters/lyrics_line_painter.dart';

class _SpyCanvas implements Canvas {
  _SpyCanvas(this._inner);

  final Canvas _inner;
  final List<Offset> paragraphOffsets = [];

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {
    paragraphOffsets.add(offset);
    _inner.drawParagraph(paragraph, offset);
  }

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) =>
      _inner.clipPath(path, doAntiAlias: doAntiAlias);

  @override
  void clipRRect(ui.RRect rrect, {bool doAntiAlias = true}) =>
      _inner.clipRRect(rrect, doAntiAlias: doAntiAlias);

  @override
  void clipRSuperellipse(ui.RSuperellipse rse, {bool doAntiAlias = true}) =>
      _inner.clipRSuperellipse(rse, doAntiAlias: doAntiAlias);

  @override
  void clipRect(
    Rect rect, {
    ui.ClipOp clipOp = ui.ClipOp.intersect,
    bool doAntiAlias = true,
  }) => _inner.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);

  @override
  void drawArc(
    Rect rect,
    double startAngle,
    double sweepAngle,
    bool useCenter,
    Paint paint,
  ) => _inner.drawArc(rect, startAngle, sweepAngle, useCenter, paint);

  @override
  void drawAtlas(
    ui.Image atlas,
    List<ui.RSTransform> transforms,
    List<Rect> rects,
    List<Color>? colors,
    ui.BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => _inner.drawAtlas(
    atlas,
    transforms,
    rects,
    colors,
    blendMode,
    cullRect,
    paint,
  );

  @override
  void drawCircle(Offset c, double radius, Paint paint) =>
      _inner.drawCircle(c, radius, paint);

  @override
  void drawColor(Color color, ui.BlendMode blendMode) =>
      _inner.drawColor(color, blendMode);

  @override
  void drawDRRect(ui.RRect outer, ui.RRect inner, Paint paint) =>
      _inner.drawDRRect(outer, inner, paint);

  @override
  void drawImage(ui.Image image, Offset offset, Paint paint) =>
      _inner.drawImage(image, offset, paint);

  @override
  void drawImageNine(ui.Image image, Rect center, Rect dst, Paint paint) =>
      _inner.drawImageNine(image, center, dst, paint);

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) =>
      _inner.drawImageRect(image, src, dst, paint);

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) =>
      _inner.drawLine(p1, p2, paint);

  @override
  void drawOval(Rect rect, Paint paint) => _inner.drawOval(rect, paint);

  @override
  void drawPaint(Paint paint) => _inner.drawPaint(paint);

  @override
  void drawPath(Path path, Paint paint) => _inner.drawPath(path, paint);

  @override
  void drawPicture(ui.Picture picture) => _inner.drawPicture(picture);

  @override
  void drawPoints(ui.PointMode pointMode, List<Offset> points, Paint paint) =>
      _inner.drawPoints(pointMode, points, paint);

  @override
  void drawRRect(ui.RRect rrect, Paint paint) => _inner.drawRRect(rrect, paint);

  @override
  void drawRSuperellipse(ui.RSuperellipse rse, Paint paint) =>
      _inner.drawRSuperellipse(rse, paint);

  @override
  void drawRawAtlas(
    ui.Image atlas,
    Float32List rstTransforms,
    Float32List rects,
    Int32List? colors,
    ui.BlendMode? blendMode,
    Rect? cullRect,
    Paint paint,
  ) => _inner.drawRawAtlas(
    atlas,
    rstTransforms,
    rects,
    colors,
    blendMode,
    cullRect,
    paint,
  );

  @override
  void drawRawPoints(ui.PointMode pointMode, Float32List points, Paint paint) =>
      _inner.drawRawPoints(pointMode, points, paint);

  @override
  void drawRect(Rect rect, Paint paint) => _inner.drawRect(rect, paint);

  @override
  void drawShadow(
    Path path,
    Color color,
    double elevation,
    bool transparentOccluder,
  ) => _inner.drawShadow(path, color, elevation, transparentOccluder);

  @override
  void drawVertices(
    ui.Vertices vertices,
    ui.BlendMode blendMode,
    Paint paint,
  ) => _inner.drawVertices(vertices, blendMode, paint);

  @override
  Rect getDestinationClipBounds() => _inner.getDestinationClipBounds();

  @override
  Rect getLocalClipBounds() => _inner.getLocalClipBounds();

  @override
  int getSaveCount() => _inner.getSaveCount();

  @override
  Float64List getTransform() => _inner.getTransform();

  @override
  void restore() => _inner.restore();

  @override
  void restoreToCount(int count) => _inner.restoreToCount(count);

  @override
  void rotate(double radians) => _inner.rotate(radians);

  @override
  void save() => _inner.save();

  @override
  void saveLayer(Rect? bounds, Paint paint) => _inner.saveLayer(bounds, paint);

  @override
  void scale(double sx, [double? sy]) => _inner.scale(sx, sy);

  @override
  void skew(double sx, double sy) => _inner.skew(sx, sy);

  @override
  void transform(Float64List matrix4) => _inner.transform(matrix4);

  @override
  void translate(double dx, double dy) => _inner.translate(dx, dy);
}

void main() {
  group('LyricsLineLayoutCache & LyricsLinePainter', () {
    test(
      'builds single-span painters, paints active wipe cleanly, and disposes',
      () {
        const line = LyricsLine(
          index: 0,
          startMs: 1000,
          endMs: 4000,
          text: 'HelloNeon world',
          spans: [
            LyricsSpan(text: 'HelloNeon', startMs: 1000, endMs: 2500),
            LyricsSpan(text: 'world', startMs: 2500, endMs: 4000),
          ],
          transliteration: 'he lo',
          transliterationSpans: [
            LyricsSpan(
              text: 'he',
              startMs: 1000,
              endMs: 2000,
              hasTrailingSpace: true,
            ),
            LyricsSpan(text: 'lo', startMs: 2000, endMs: 4000),
          ],
          translation: 'Sample translation',
        );

        final cache = LyricsLineLayoutCache(
          line: line,
          maxWidth: 420,
          fontSize: 32,
          textAlign: TextAlign.left,
          showTranslation: true,
          showTransliteration: true,
          baseAlpha: 0.32,
          enableGlow: true,
        );

        expect(cache.totalHeight, greaterThan(40));

        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final painter = LyricsLinePainter(
          layoutCache: cache,
          isActiveLine: true,
          effectivePositionMs: 1800,
        );

        painter.paint(canvas, Size(420, cache.totalHeight));
        final picture = recorder.endRecording();
        picture.dispose();
        cache.dispose();
      },
    );

    test('triggers systemFonts invalidation path cleanly on LyricsView', () {
      // LyricsLineLayoutCache.matches sanity check across fontSize changes
      const line = LyricsLine(
        index: 0,
        startMs: 0,
        endMs: 2000,
        text: 'Test',
        spans: [LyricsSpan(text: 'Test', startMs: 0, endMs: 2000)],
      );

      final cache = LyricsLineLayoutCache(
        line: line,
        maxWidth: 300,
        fontSize: 27,
        textAlign: TextAlign.left,
        showTranslation: true,
        showTransliteration: true,
        baseAlpha: 0.32,
        enableGlow: true,
      );

      expect(
        cache.matches(
          line: line,
          maxWidth: 300,
          fontSize: 27,
          textAlign: TextAlign.left,
          showTranslation: true,
          showTransliteration: true,
          baseAlpha: 0.32,
          enableGlow: true,
        ),
        isTrue,
      );
      expect(
        cache.matches(
          line: line,
          maxWidth: 300,
          fontSize: 35,
          textAlign: TextAlign.left,
          showTranslation: true,
          showTransliteration: true,
          baseAlpha: 0.32,
          enableGlow: true,
        ),
        isFalse,
      );
      cache.dispose();
    });

    test('moves dim and glow layers identically mid-wipe and draws completed settling span once', () {
      const line = LyricsLine(
        index: 0,
        startMs: 1000,
        endMs: 2000,
        text: 'Alpha',
        spans: [LyricsSpan(text: 'Alpha', startMs: 1000, endMs: 2000)],
      );

      final cache = LyricsLineLayoutCache(
        line: line,
        maxWidth: 420,
        fontSize: 32,
        textAlign: TextAlign.left,
        showTranslation: false,
        showTransliteration: false,
        baseAlpha: 0.32,
        enableGlow: true,
      );

      // 非アクティブ基準位置を取得
      final idleRecorder = ui.PictureRecorder();
      final idleSpy = _SpyCanvas(Canvas(idleRecorder));
      LyricsLinePainter(
        layoutCache: cache,
        isActiveLine: false,
        effectivePositionMs: 0,
        enableLift: true,
      ).paint(idleSpy, Size(420, cache.totalHeight));
      idleRecorder.endRecording().dispose();
      expect(idleSpy.paragraphOffsets, hasLength(1));
      final idleOffset = idleSpy.paragraphOffsets.first;

      // 発光スイープ中間 (progress=0.5): dim と glow が全く同じ liftY オフセットへ描かれる
      final midRecorder = ui.PictureRecorder();
      final midSpy = _SpyCanvas(Canvas(midRecorder));
      LyricsLinePainter(
        layoutCache: cache,
        isActiveLine: true,
        effectivePositionMs: 1500,
        enableLift: true,
      ).paint(midSpy, Size(420, cache.totalHeight));
      midRecorder.endRecording().dispose();
      expect(midSpy.paragraphOffsets, hasLength(2));
      expect(midSpy.paragraphOffsets[0], midSpy.paragraphOffsets[1]);
      expect(midSpy.paragraphOffsets[0].dy, lessThan(idleOffset.dy));

      // 音節終了直後の余韻中 (progress=1.0, afterEnd=80ms): 1回だけ描画され背後の二重文字が残らない
      final settleRecorder = ui.PictureRecorder();
      final settleSpy = _SpyCanvas(Canvas(settleRecorder));
      LyricsLinePainter(
        layoutCache: cache,
        isActiveLine: true,
        effectivePositionMs: 2080,
        enableLift: true,
      ).paint(settleSpy, Size(420, cache.totalHeight));
      settleRecorder.endRecording().dispose();
      expect(settleSpy.paragraphOffsets, hasLength(1));
      expect(settleSpy.paragraphOffsets.first.dy, lessThan(idleOffset.dy));

      cache.dispose();
    });

    test('without lift, main, background and reading syllables stay in place '
        'while the highlight still sweeps', () {
      const span = LyricsSpan(text: 'Alpha', startMs: 1000, endMs: 2000);
      const line = LyricsLine(
        index: 0,
        startMs: 1000,
        endMs: 2000,
        text: 'Alpha',
        spans: [span],
        backgroundVocals: [span],
        transliteration: 'Alpha',
        transliterationSpans: [span],
      );
      final cache = LyricsLineLayoutCache(
        line: line,
        maxWidth: 420,
        fontSize: 32,
        textAlign: TextAlign.left,
        showTranslation: false,
        showTransliteration: true,
        baseAlpha: 0.32,
        enableGlow: false,
      );

      List<Offset> paint(int ms, {required bool active, bool lift = false}) {
        final recorder = ui.PictureRecorder();
        final spy = _SpyCanvas(Canvas(recorder));
        LyricsLinePainter(
          layoutCache: cache,
          isActiveLine: active,
          effectivePositionMs: ms,
          enableLift: lift,
        ).paint(spy, Size(420, cache.totalHeight));
        recorder.endRecording().dispose();
        return spy.paragraphOffsets;
      }

      final idle = paint(0, active: false);
      expect(idle, hasLength(3));
      // Dim and lit layers are both drawn mid-sweep, at the idle position.
      expect(paint(1500, active: true), [
        for (final o in idle) ...[o, o],
      ]);
      expect(paint(2080, active: true), idle);
      // The same three tracks do move once the effect is on.
      final lifted = paint(2080, active: true, lift: true);
      for (var i = 0; i < idle.length; i++) {
        expect(lifted[i].dy, lessThan(idle[i].dy));
      }
      cache.dispose();
    });

    test(
      'renders uncovered punctuation gaps and multi-box wrapped spans cleanly',
      () {
        const line = LyricsLine(
          index: 0,
          startMs: 1000,
          endMs: 3000,
          text: 'Supercalifragilistic!',
          spans: [
            LyricsSpan(
              text: 'Supercalifragilistic',
              startMs: 1000,
              endMs: 3000,
            ),
          ],
          transliteration: 'su per',
          transliterationSpans: [
            LyricsSpan(
              text: 'su',
              startMs: 1000,
              endMs: 2000,
              hasTrailingSpace: true,
            ),
            LyricsSpan(text: 'per', startMs: 2000, endMs: 3000),
          ],
        );

        // 狭い幅で折り返し（multi-box）と未カバー記号（'!'）の両方を検証
        final cache = LyricsLineLayoutCache(
          line: line,
          maxWidth: 110,
          fontSize: 32,
          textAlign: TextAlign.left,
          showTranslation: false,
          showTransliteration: true,
          baseAlpha: 0.32,
          enableGlow: true,
        );

        final recorder = ui.PictureRecorder();
        final spy = _SpyCanvas(Canvas(recorder));
        LyricsLinePainter(
          layoutCache: cache,
          isActiveLine: true,
          effectivePositionMs: 1800,
        ).paint(spy, Size(110, cache.totalHeight));
        recorder.endRecording().dispose();
        expect(spy.paragraphOffsets.length, greaterThanOrEqualTo(3));

        cache.dispose();
      },
    );
  });
}
