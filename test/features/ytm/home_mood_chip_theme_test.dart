import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';

const _moods = [
  'all',
  'relax',
  'workout',
  'focus',
  'energize',
  'commute',
  'sleep',
];

class _Shelves extends YtmHomeShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [
    YtmShelf(
      title: 'Shelf',
      items: [YtmTrack(videoId: 'v1', title: 'Song', artist: 'Artist')],
    ),
  ];
}

class _Pins extends YtmQuickAccessPinsNotifier {
  @override
  Future<List<YtmTrack>> build() async => const [];
}

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

Finder _chip(String mood) =>
    find.byKey(Key('home_mood_chip_$mood'), skipOffstage: false);

/// Checks the colors that are actually painted for every chip.
Future<void> _expectReadableChips(
  WidgetTester tester,
  Brightness brightness,
) async {
  final surface = tester.element(find.byType(HomeScreen)).kotoneTheme;
  expect(surface.isDark, brightness == Brightness.dark);

  for (final mood in _moods) {
    final chip = _chip(mood);
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();

    final text = tester.widget<RichText>(
      find.descendant(of: chip, matching: find.byType(RichText)),
    );
    final decoration =
        tester
                .widget<DecoratedBox>(
                  find
                      .ancestor(of: chip, matching: find.byType(DecoratedBox))
                      .first,
                )
                .decoration
            as BoxDecoration;
    // A gradient replaces the fill color when both are set.
    final fills = decoration.gradient?.colors ?? [decoration.color!];
    for (final fill in fills) {
      final background = Color.alphaBlend(fill, surface.scaffoldBg);
      final foreground = Color.alphaBlend(text.text.style!.color!, background);
      expect(
        _contrastRatio(foreground, background),
        greaterThanOrEqualTo(4.5),
        reason: '$mood chip on the ${brightness.name} theme',
      );
    }
  }
}

Future<void> _pumpHome(
  WidgetTester tester,
  ValueListenable<ThemeMode> mode, {
  GlobalKey<NavigatorState>? navigatorKey,
}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        audioBackendProvider.overrideWithValue(MockAudioBackend()),
        ytmHomeShelvesProvider.overrideWith(_Shelves.new),
        ytmQuickAccessPinsProvider.overrideWith(_Pins.new),
      ],
      child: ValueListenableBuilder(
        valueListenable: mode,
        builder: (_, themeMode, _) => MaterialApp(
          navigatorKey: navigatorKey,
          themeMode: themeMode,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.ocean),
          darkTheme: buildYtmDarkTheme(accent: AppAccentColorOption.ocean),
          home: const HomeScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // Every chip must exist before the switch; a chip built later would pick up
  // the new theme anyway and hide the bug.
  for (final mood in _moods) {
    expect(_chip(mood), findsOneWidget);
  }
}

void main() {
  final platforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  for (final (from, to, brightness) in [
    (ThemeMode.dark, ThemeMode.light, Brightness.light),
    (ThemeMode.light, ThemeMode.dark, Brightness.dark),
  ]) {
    testWidgets(
      'mood chips stay readable after switching ${from.name} to ${to.name}',
      (tester) async {
        final mode = ValueNotifier(from);
        addTearDown(mode.dispose);
        await _pumpHome(tester, mode);

        mode.value = to;
        await tester.pumpAndSettle();

        await _expectReadableChips(tester, brightness);
      },
      variant: platforms,
    );

    testWidgets(
      'mood chips stay readable after switching ${from.name} to ${to.name} '
      'under another screen',
      (tester) async {
        final mode = ValueNotifier(from);
        addTearDown(mode.dispose);
        final navigatorKey = GlobalKey<NavigatorState>();
        await _pumpHome(tester, mode, navigatorKey: navigatorKey);

        navigatorKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        );
        await tester.pumpAndSettle();
        mode.value = to;
        await tester.pumpAndSettle();
        navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();

        await _expectReadableChips(tester, brightness);
      },
      variant: platforms,
    );

    testWidgets('mood chips follow a system change to ${brightness.name}', (
      tester,
    ) async {
      final dispatcher = tester.platformDispatcher;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      dispatcher.platformBrightnessTestValue = brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark;
      final mode = ValueNotifier(ThemeMode.system);
      addTearDown(mode.dispose);
      await _pumpHome(tester, mode);

      dispatcher.platformBrightnessTestValue = brightness;
      await tester.pumpAndSettle();

      await _expectReadableChips(tester, brightness);
    }, variant: platforms);
  }
}
