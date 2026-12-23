import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_offset_control.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _track = 'lyrics_offset';
const _global = 'settings_lyrics_global_offset';
const _trackStorageKey = 'lyrics_offset_ms::v1';

Finder _part(String prefix, String part) => find.byKey(Key('${prefix}_$part'));

String? _text(WidgetTester tester, String prefix, String part) =>
    tester.widget<Text>(_part(prefix, part)).data;

Slider _slider(WidgetTester tester, String prefix) =>
    tester.widget<Slider>(_part(prefix, 'slider'));

/// The per-track control above the real settings page, which holds the global
/// control. The wiring inside the player sheet itself is covered by
/// `ytm_app_shell_widget_test.dart`.
class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    String signed(int ms) => isolateOffsetText(context, formatSignedOffset(ms));
    return LyricsSettingsPage(
      leadingChildren: [
        SettingsGroup(
          children: [
            LyricsOffsetControl(
              keyPrefix: _track,
              title: context.l10n.playerLyricsTrackOffsetTitle,
              valueMs: settings.offsetMs,
              sliderMinMs: LyricsSettingsState.minTrackOffsetSliderMs,
              sliderMaxMs: LyricsSettingsState.maxTrackOffsetSliderMs,
              minMs: LyricsSettingsState.minTrackOffsetMs,
              maxMs: LyricsSettingsState.maxTrackOffsetMs,
              onChanged: (ms) => unawaited(notifier.setOffsetMs(ms)),
              onAdjust: (delta) => unawaited(notifier.adjustOffsetMs(delta)),
              onReset: () => unawaited(notifier.resetOffsetMs()),
              summary: settings.globalOffsetMs == 0
                  ? null
                  : context.l10n.playerLyricsOffsetSummary(
                      signed(settings.globalOffsetMs),
                      signed(settings.offsetMs),
                      signed(settings.effectiveOffsetMs),
                    ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Pumps [_Host] with stored values, loaded the same way as in the app.
Future<ProviderContainer> _pump(
  WidgetTester tester, {
  int trackMs = 0,
  int globalMs = 0,
  Size size = const Size(390, 844),
  String locale = 'en',
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({
    if (trackMs != 0) _trackStorageKey: trackMs,
    if (globalMs != 0) LyricsSettingsNotifier.globalOffsetMsKey: globalMs,
  });
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: kAppLocalizationsDelegates,
        theme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: _Host()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(_Host)),
  );
  await container
      .read(lyricsSettingsProvider.notifier)
      .loadOffsetForTrack('v1');
  await tester.pumpAndSettle();
  return container;
}

Future<void> _show(WidgetTester tester, String prefix, String part) async {
  await tester.scrollUntilVisible(
    _part(prefix, part),
    100,
    scrollable: find.byType(Scrollable).first,
  );
  // Centered, so that neighbouring parts are not under the sheet header.
  await Scrollable.ensureVisible(
    tester.element(_part(prefix, part)),
    alignment: 0.5,
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String prefix, String part) async {
  await _show(tester, prefix, part);
  await tester.tap(_part(prefix, part));
  await tester.pumpAndSettle();
}

Future<int?> _storedTrackMs() async =>
    (await SharedPreferences.getInstance()).getInt(_trackStorageKey);

void main() {
  test('signed format has no sign for zero', () {
    expect(formatSignedOffsetMs(0), '0 ms');
    expect(formatSignedOffsetMs(500), '+500 ms');
    expect(formatSignedOffsetMs(-10), '-10 ms');
    expect(formatSignedOffset(0), '0');
    expect(formatSignedOffset(3000), '+3000');
  });

  test('slider and storage ranges stay as decided', () {
    expect(LyricsSettingsState.minTrackOffsetSliderMs, -2000);
    expect(LyricsSettingsState.maxTrackOffsetSliderMs, 2000);
    expect(LyricsSettingsState.minTrackOffsetMs, -10000);
    expect(LyricsSettingsState.maxTrackOffsetMs, 10000);
    expect(LyricsSettingsState.minGlobalOffsetMs, -5000);
    expect(LyricsSettingsState.maxGlobalOffsetMs, 5000);
  });

  for (final (prefix, max) in const [(_track, 2000.0), (_global, 5000.0)]) {
    testWidgets('$prefix: same steps, reset, hint and label', (tester) async {
      await _pump(tester);
      await _show(tester, prefix, 'plus10');

      final control = find.ancestor(
        of: _part(prefix, 'slider'),
        matching: find.byType(LyricsOffsetControl),
      );
      Finder inControl(Finder matching) =>
          find.descendant(of: control, matching: matching);
      expect(inControl(find.byType(OutlinedButton)), findsNWidgets(2));
      expect(inControl(find.text('-10 ms')), findsOneWidget);
      expect(inControl(find.text('+10 ms')), findsOneWidget);
      expect(
        _text(tester, prefix, 'hint'),
        '+ delays lyrics, - advances lyrics',
      );
      expect(_slider(tester, prefix).min, -max);
      expect(_slider(tester, prefix).max, max);

      expect(_text(tester, prefix, 'value'), '0 ms');
      expect(_slider(tester, prefix).label, '0 ms');
      IconButton reset() => tester.widget<IconButton>(_part(prefix, 'reset'));
      expect(reset().onPressed, isNull);

      await _tap(tester, prefix, 'plus10');
      expect(_text(tester, prefix, 'value'), '+10 ms');
      expect(_slider(tester, prefix).label, '+10 ms');
      expect(reset().onPressed, isNotNull);

      await _tap(tester, prefix, 'reset');
      expect(_text(tester, prefix, 'value'), '0 ms');
      expect(reset().onPressed, isNull);

      await _tap(tester, prefix, 'minus10');
      expect(_text(tester, prefix, 'value'), '-10 ms');
      expect(
        tester.getSize(_part(prefix, 'reset')).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(
        tester.getSize(_part(prefix, 'minus10')).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
    });
  }

  testWidgets('both offsets update the effective offset and the total line', (
    tester,
  ) async {
    final container = await _pump(tester, trackMs: 100, globalMs: 200);
    int effective() => container.read(lyricsSettingsProvider).effectiveOffsetMs;
    expect(effective(), 300);
    expect(
      _text(tester, _track, 'total_summary'),
      'Global +200 ms + this track +100 ms = total +300 ms',
    );
    await _tap(tester, _track, 'plus10');
    expect(effective(), 310);
    await _tap(tester, _global, 'minus10');
    expect(effective(), 300);
  });

  testWidgets('step buttons stop at the storage limit', (tester) async {
    await _pump(tester, trackMs: 10000, globalMs: -5000);
    OutlinedButton button(String prefix, String part) =>
        tester.widget<OutlinedButton>(_part(prefix, part));
    expect(button(_track, 'plus10').onPressed, isNull);
    expect(button(_track, 'minus10').onPressed, isNotNull);
    await _show(tester, _global, 'plus10');
    expect(button(_global, 'minus10').onPressed, isNull);
    expect(button(_global, 'plus10').onPressed, isNotNull);
  });

  for (final sign in const [1, -1]) {
    final stored = 3000 * sign;
    testWidgets('stored $stored is shown and kept until the user changes it', (
      tester,
    ) async {
      final container = await _pump(tester, trackMs: stored);
      int current() => container.read(lyricsSettingsProvider).offsetMs;

      // Opening the page keeps the value.
      expect(current(), stored);
      expect(await _storedTrackMs(), stored);
      expect(_text(tester, _track, 'value'), formatSignedOffsetMs(stored));
      expect(_slider(tester, _track).value, 2000.0 * sign);
      expect(_slider(tester, _track).label, formatSignedOffsetMs(stored));
      expect(_text(tester, _track, 'range_note'), 'Outside the slider range');

      // Tapping the end where the thumb is pinned keeps it, too.
      final rect = tester.getRect(_part(_track, 'slider'));
      final end = Offset(
        sign > 0 ? rect.right - 24 : rect.left + 24,
        rect.center.dy,
      );
      await tester.tapAt(end);
      await tester.pumpAndSettle();
      expect(current(), stored);
      expect(await _storedTrackMs(), stored);
      // The same holds without relying on Slider filtering equal values.
      _slider(tester, _track).onChanged!(2000.0 * sign);
      await tester.pumpAndSettle();
      expect(await _storedTrackMs(), stored);

      await _tap(tester, _track, 'plus10');
      expect(await _storedTrackMs(), stored + 10);
      await _tap(tester, _track, 'minus10');
      await _tap(tester, _track, 'minus10');
      expect(await _storedTrackMs(), stored - 10);

      // Moving inward brings it back into the range.
      await tester.tapAt(tester.getCenter(_part(_track, 'slider')));
      await tester.pumpAndSettle();
      expect(current().abs(), lessThanOrEqualTo(2000));
      expect(current() % LyricsOffsetControl.sliderStepMs, 0);
      expect(_part(_track, 'range_note'), findsNothing);
    });
  }

  for (final locale in const ['en', 'ar']) {
    testWidgets('$locale: screen readers get the real value', (tester) async {
      final handle = tester.ensureSemantics();
      final container = await _pump(
        tester,
        trackMs: 500,
        globalMs: -70,
        locale: locale,
      );
      final notifier = container.read(lyricsSettingsProvider.notifier);
      for (final (ms, spoken) in const [
        (500, '+500 ms'),
        (0, '0 ms'),
        (3000, '+3000 ms'),
        (-3000, '-3000 ms'),
      ]) {
        await notifier.setOffsetMs(ms);
        await tester.pumpAndSettle();
        expect(
          find.semantics.byValue(spoken).evaluate().single,
          isSemantics(isSlider: true, value: spoken),
        );
        final l10n = tester.element(_part(_track, 'slider')).l10n;
        expect(
          tester.getSemantics(_part(_track, 'reset')),
          isSemantics(
            label:
                '${l10n.playerLyricsTrackOffsetTitle}\n'
                '${l10n.settingsLyricsOffsetReset}',
            isButton: true,
            hasEnabledState: true,
            isEnabled: ms != 0,
            hasTapAction: ms != 0,
          ),
        );
      }
      handle.dispose();
    });
  }

  for (final size in const [Size(360, 800), Size(915, 412)]) {
    for (final locale in const ['ja', 'en', 'de', 'fr', 'it', 'ar']) {
      testWidgets('$locale fits at ${size.width}x${size.height}, text 1.3', (
        tester,
      ) async {
        await _pump(
          tester,
          trackMs: -9990,
          globalMs: -4990,
          size: size,
          locale: locale,
          textScale: 1.3,
        );
        expect(_part(_track, 'range_note'), findsOneWidget);
        expect(_part(_track, 'total_summary'), findsOneWidget);
        for (final prefix in const [_track, _global]) {
          await _show(tester, prefix, 'plus10');
          expect(tester.takeException(), isNull);
          expect(
            tester.getTopLeft(_part(prefix, 'minus10')).dy,
            tester.getTopLeft(_part(prefix, 'plus10')).dy,
          );
          for (final step in const ['minus10', 'plus10']) {
            final label = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: _part(prefix, step),
                matching: find.byType(RichText),
              ),
            );
            expect(
              label.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(label.size.width + 0.5),
              reason: '$prefix $step is cut off',
            );
          }
          // One text line is about 1.5 times the font size at most.
          expect(
            tester.getSize(_part(prefix, 'title')).height,
            lessThan(15 * 1.3 * 1.6),
          );
          expect(tester.getSize(_part(prefix, 'title')).width, greaterThan(60));
        }
      });
    }
  }
}
