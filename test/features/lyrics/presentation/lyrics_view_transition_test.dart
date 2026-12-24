import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/painters/lyrics_line_painter.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const int _lineMs = 4000;

LyricsDocument _document({
  String videoId = 'v1',
  int count = 60,
  int lineMs = _lineMs,
}) => LyricsDocument(
  videoId: videoId,
  title: 'Song',
  artist: 'Artist',
  source: LyricsProviderType.lrclib,
  syncLevel: LyricsSyncLevel.line,
  lines: [
    for (var i = 0; i < count; i++)
      LyricsLine(
        index: i,
        startMs: i * lineMs,
        endMs: (i + 1) * lineMs,
        text: '$videoId line $i',
        spans: const [],
      ),
  ],
);

Widget _host(
  LyricsDocument document,
  ValueNotifier<int> position, {
  double extraBottomInset = 0,
  bool lowPowerMode = false,
  bool textEffects = false,
}) => MaterialApp(
  localizationsDelegates: kAppLocalizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(
    body: LyricsView(
      document: document,
      positionMsListenable: position,
      extraBottomInset: extraBottomInset,
      lowPowerMode: lowPowerMode,
      textEffects: textEffects,
    ),
  ),
);

LyricsLinePainter _painterOf(WidgetTester tester, int lineIndex) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint, skipOffstage: false))
    .map((w) => w.painter)
    .whereType<LyricsLinePainter>()
    .firstWhere((p) => p.layoutCache.line.index == lineIndex);

ScrollPosition _scrollPosition(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position;

/// Offset at which [lineIndex] rests at 35% of the visible height.
double _restingOffset(WidgetTester tester, int lineIndex, {double inset = 0}) {
  final element = find.byWidgetPredicate(
    (w) => w is Column && w.key is GlobalKey,
    skipOffstage: false,
  );
  for (final candidate in element.evaluate()) {
    final tile = find.descendant(
      of: find.byElementPredicate((e) => e == candidate, skipOffstage: false),
      matching: find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_SyncedLyricsLineTile',
        skipOffstage: false,
      ),
      skipOffstage: false,
    );
    final dynamic widget = tile.evaluate().first.widget;
    // ignore: avoid_dynamic_calls
    if (widget.lineIndex != lineIndex) continue;
    final box = candidate.renderObject!;
    final position = _scrollPosition(tester);
    final viewport = position.viewportDimension;
    return RenderAbstractViewport.of(box)
        .getOffsetToReveal(box, 0.35 * (viewport - inset) / viewport)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
  }
  fail('line $lineIndex is not laid out');
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('an ordinary line advance scrolls once, without a restart', (
    tester,
  ) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    position.value = 5 * _lineMs + 100;
    await _settle(tester);

    // Lookahead fires 340 ms before line 6 starts.
    position.value = 6 * _lineMs - 340;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 340));
    position.value = 6 * _lineMs;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 540 ms after the start the 520 ms scroll must be over.
    expect(_scrollPosition(tester).isScrollingNotifier.value, isFalse);
    expect(
      _scrollPosition(tester).pixels,
      closeTo(_restingOffset(tester, 6), 0.5),
    );
    await _settle(tester);
  });

  testWidgets('lines shorter than the lookahead never scroll backwards', (
    tester,
  ) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(lineMs: 200), position));
    position.value = 2000;
    await _settle(tester);

    var previous = _scrollPosition(tester).pixels;
    for (var ms = 2020; ms <= 5000; ms += 20) {
      position.value = ms;
      await tester.pump(const Duration(milliseconds: 20));
      final pixels = _scrollPosition(tester).pixels;
      expect(pixels, greaterThanOrEqualTo(previous - 0.01), reason: '$ms ms');
      previous = pixels;
    }
    await _settle(tester);
  });

  testWidgets('lift and glow follow the setting and low power mode', (
    tester,
  ) async {
    final position = ValueNotifier<int>(100);
    addTearDown(position.dispose);
    for (final (effects, lowPower, lift, glow) in [
      (false, false, false, false),
      (false, true, false, false),
      (true, false, true, true),
      (true, true, true, false),
    ]) {
      await tester.pumpWidget(
        _host(
          _document(),
          position,
          textEffects: effects,
          lowPowerMode: lowPower,
        ),
      );
      final painter = _painterOf(tester, 0);
      final reason = 'effects=$effects lowPower=$lowPower';
      expect(painter.enableLift, lift, reason: reason);
      expect(painter.layoutCache.enableGlow, glow, reason: reason);
    }
    await _settle(tester);
  });

  testWidgets('line scale, opacity and blur share the scroll timing', (
    tester,
  ) async {
    final position = ValueNotifier<int>(100);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    await _settle(tester);

    final scale = find
        .ancestor(
          of: find.byWidgetPredicate(
            (w) =>
                w is CustomPaint &&
                w.painter is LyricsLinePainter &&
                (w.painter! as LyricsLinePainter).layoutCache.line.index == 1,
          ),
          matching: find.byType(AnimatedScale),
        )
        .first;
    double paintedScale() => tester
        .widget<ScaleTransition>(
          find.descendant(of: scale, matching: find.byType(ScaleTransition)),
        )
        .scale
        .value;
    expect(paintedScale(), closeTo(0.95, 0.0001));

    position.value = _lineMs;
    await tester.pump();
    await tester.pump(lyricsLineTransitionDuration ~/ 2);
    expect(
      paintedScale(),
      closeTo(0.95 + 0.05 * lyricsLineTransitionCurve.transform(0.5), 0.001),
    );
    await tester.pump(lyricsLineTransitionDuration);
    expect(paintedScale(), closeTo(1.0, 0.0001));

    final opacity = tester.widget<AnimatedOpacity>(
      find.ancestor(of: scale, matching: find.byType(AnimatedOpacity)).first,
    );
    final blur = tester.widget<TweenAnimationBuilder<double>>(
      find
          .descendant(
            of: scale,
            matching: find.byType(TweenAnimationBuilder<double>),
          )
          .first,
    );
    for (final w in <ImplicitlyAnimatedWidget>[
      tester.widget<AnimatedScale>(scale),
      opacity,
      blur,
    ]) {
      expect(w.duration, lyricsLineTransitionDuration);
      expect(w.curve, lyricsLineTransitionCurve);
    }
    await _settle(tester);
  });

  testWidgets('the scroll itself uses the shared duration and easing', (
    tester,
  ) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    position.value = 5 * _lineMs + 100;
    await _settle(tester);

    final from = _scrollPosition(tester).pixels;
    position.value = 6 * _lineMs - 340;
    await tester.pump();
    final to = _restingOffset(tester, 6);
    await tester.pump(lyricsLineTransitionDuration ~/ 4);
    expect(
      _scrollPosition(tester).pixels,
      closeTo(
        from + (to - from) * lyricsLineTransitionCurve.transform(0.25),
        0.5,
      ),
    );
    await _settle(tester);
  });

  testWidgets('the first line change after opening mid-song is followed', (
    tester,
  ) async {
    // Line 3 is already the lookahead target, but no scroll was issued for it.
    final position = ValueNotifier<int>(3 * _lineMs - 200);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    expect(_scrollPosition(tester).pixels, 0);
    position.value = 3 * _lineMs;
    await _settle(tester);
    expect(_scrollPosition(tester).pixels, greaterThan(0));
    expect(
      _scrollPosition(tester).pixels,
      closeTo(_restingOffset(tester, 3), 0.5),
    );
  });

  for (final useButton in [true, false]) {
    testWidgets('returning from a manual scroll goes to the current line '
        '(${useButton ? 'button' : 'timeout'})', (tester) async {
      final position = ValueNotifier<int>(0);
      addTearDown(position.dispose);
      await tester.pumpWidget(_host(_document(), position));
      position.value = 5 * _lineMs + 100;
      await _settle(tester);

      await tester.drag(find.byType(ListView), const Offset(0, 120));
      await tester.pump();
      final dragged = _scrollPosition(tester).pixels;
      position.value = 6 * _lineMs + 100;
      await tester.pump(const Duration(milliseconds: 300));
      position.value = 7 * _lineMs + 100;
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scrollPosition(tester).pixels, closeTo(dragged, 60));

      if (useButton) {
        await tester.tap(find.byIcon(Icons.my_location_rounded));
      } else {
        await tester.pump(const Duration(seconds: 5));
      }
      await _settle(tester);
      expect(
        _scrollPosition(tester).pixels,
        closeTo(_restingOffset(tester, 7), 0.5),
      );
    });
  }

  testWidgets('a new song is followed from its own lines', (tester) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    position.value = 5 * _lineMs + 100;
    await _settle(tester);

    await tester.pumpWidget(_host(_document(videoId: 'v2'), position));
    expect(_scrollPosition(tester).pixels, 0);
    position.value = 6 * _lineMs;
    await _settle(tester);
    expect(
      _scrollPosition(tester).pixels,
      closeTo(_restingOffset(tester, 6), 0.5),
    );
  });

  testWidgets('the current line is re-centred after a sheet height change', (
    tester,
  ) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    final document = _document();
    await tester.pumpWidget(_host(document, position));
    position.value = 10 * _lineMs + 100;
    await _settle(tester);

    await tester.pumpWidget(_host(document, position, extraBottomInset: 240));
    await _settle(tester);
    expect(
      _scrollPosition(tester).pixels,
      closeTo(_restingOffset(tester, 10, inset: 240), 0.5),
    );
  });

  testWidgets('a far seek lands on the off-screen line', (tester) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    for (final line in [45, 3, 58, 30]) {
      position.value = line * _lineMs + 100;
      await _settle(tester);
      expect(
        _scrollPosition(tester).pixels,
        closeTo(_restingOffset(tester, line), 0.5),
        reason: 'line $line',
      );
    }
  });

  testWidgets('an estimated jump is not restarted when its line starts', (
    tester,
  ) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    position.value = 100;
    await _settle(tester);

    // Seek to just before line 40, so the lookahead targets it off screen.
    position.value = 40 * _lineMs - 300;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    position.value = 40 * _lineMs;
    await tester.pump();
    // 440 ms jump + 240 ms adjustment, counted from the seek.
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(_scrollPosition(tester).isScrollingNotifier.value, isFalse);
    expect(
      _scrollPosition(tester).pixels,
      closeTo(_restingOffset(tester, 40), 0.5),
    );
    await _settle(tester);
  });

  testWidgets('a jump redirected midway lands on the new line', (tester) async {
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_host(_document(), position));
    position.value = 40 * _lineMs + 100;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    position.value = 20 * _lineMs + 100;
    await _settle(tester);
    expect(
      _scrollPosition(tester).pixels,
      closeTo(_restingOffset(tester, 20), 0.5),
    );
  });

  for (final (size, locale, scale) in [
    (const Size(360, 800), const Locale('ja'), 1.0),
    (const Size(360, 800), const Locale('ar'), 1.3),
    (const Size(915, 412), const Locale('de'), 1.3),
  ]) {
    testWidgets('the settings switch is off by default and turns both on '
        '($size $locale x$scale)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const Scaffold(body: LyricsSettingsPage(isRoot: true)),
          ),
        ),
      );
      await _settle(tester);
      final tile = find.byKey(const Key('settings_lyrics_text_effects_switch'));
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(tile);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(tile).height, greaterThanOrEqualTo(44));
      expect(container.read(lyricsSettingsProvider).textEffects, isFalse);
      await tester.tap(tile);
      await _settle(tester);
      expect(container.read(lyricsSettingsProvider).textEffects, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LyricsSettingsNotifier.textEffectsKey), isTrue);
    });
  }
}
