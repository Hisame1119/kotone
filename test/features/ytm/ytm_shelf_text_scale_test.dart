import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_shelf_section.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _IdlePlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();
}

/// Simulates Android 14+ non-linear font scaling where smaller text scales
/// more aggressively than large text (e.g. 48pt stays unscaled while 12-14pt
/// grows by [factor]).
class _NonLinearTextScaler extends TextScaler {
  const _NonLinearTextScaler(this.factor);

  final double factor;

  @override
  double scale(double fontSize) {
    if (fontSize <= 14) return fontSize * factor;
    if (fontSize >= 30) return fontSize;
    return (14 * factor) + (fontSize - 14) * (30 - 14 * factor) / 16;
  }

  @override
  double get textScaleFactor => factor;

  @override
  bool operator ==(Object other) =>
      other is _NonLinearTextScaler && other.factor == factor;

  @override
  int get hashCode => factor.hashCode;
}

YtmShelf _buildTestShelf() {
  return const YtmShelf(
    title: 'Recommended Shelf With A Long Heading',
    items: [
      YtmTrack(
        videoId: 'vid_album_placeholder',
        title: 'A Very Long Album Title That Must Ellipsize Cleanly',
        artist: 'Album Artist Name With Long Subtitle',
        browseId: 'MPREb_test_album',
        itemType: YtmItemType.album,
        itemCount: '12 songs',
      ),
      YtmTrack(
        videoId: 'vid_song_long',
        title: 'A Very Long Song Title That Must Ellipsize Cleanly',
        artist: 'Song Artist Name With Very Long Subtitle',
        itemType: YtmItemType.song,
        isExplicit: true,
      ),
      YtmTrack(
        videoId: 'vid_song_nosub',
        title: 'Track Without Subtitle',
        artist: '',
        itemType: YtmItemType.song,
      ),
      YtmTrack(
        videoId: '',
        title: 'Artist Name With Long Label',
        artist: '',
        browseId: 'UC_test_artist',
        itemType: YtmItemType.artist,
      ),
      YtmTrack(
        videoId: 'vid_explicit_nosub',
        title: 'Explicit Track Without Subtitle',
        artist: '',
        itemType: YtmItemType.song,
        isExplicit: true,
      ),
    ],
  );
}

Future<void> _pumpShelf(
  WidgetTester tester, {
  required Locale locale,
  required TextScaler textScaler,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerControllerProvider.overrideWith(_IdlePlayerController.new),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: kAppLocalizationsDelegates,
        theme: theme ?? buildYtmDarkTheme(),
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(textScaler: textScaler),
            child: child!,
          );
        },
        home: Scaffold(
          body: ListView(
            children: [
              YtmShelfSection(
                shelf: _buildTestShelf(),
                openPlayerOnPlay: false,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  // Advance StaggeredFadeSlide past opacity 0 so RenderFlex paints and
  // reports any layout overflow.
  await tester.pumpAndSettle();
}

Future<void> _scrollShelfAcross(WidgetTester tester, Locale locale) async {
  final horizontalList = find.byWidgetPredicate(
    (w) => w is ListView && w.scrollDirection == Axis.horizontal,
  );
  expect(horizontalList, findsOneWidget);

  final dx = locale.languageCode == 'ar' ? 300.0 : -300.0;
  await tester.drag(horizontalList, Offset(dx, 0));
  await tester.pumpAndSettle();
  await tester.drag(horizontalList, Offset(dx, 0));
  await tester.pumpAndSettle();
}

void main() {
  final scalers = <String, TextScaler>{
    'linear 0.85x': const TextScaler.linear(0.85),
    'linear 1.0x': TextScaler.noScaling,
    'linear 1.3x': const TextScaler.linear(1.3),
    'linear 2.0x': const TextScaler.linear(2.0),
    'non-linear 1.3x': const _NonLinearTextScaler(1.3),
    'non-linear 2.0x': const _NonLinearTextScaler(2.0),
  };

  final locales = <Locale>[const Locale('en'), const Locale('ar')];

  group('YtmShelfSection horizontal carousel text scaling (#260)', () {
    for (final locale in locales) {
      for (final entry in scalers.entries) {
        testWidgets(
          'renders with zero overflow (${locale.languageCode}, ${entry.key})',
          (tester) async {
            await _pumpShelf(tester, locale: locale, textScaler: entry.value);
            expect(tester.takeException(), isNull);

            await _scrollShelfAcross(tester, locale);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('keeps 190px carousel height at 1.0x text scale', (
      tester,
    ) async {
      await _pumpShelf(
        tester,
        locale: const Locale('en'),
        textScaler: TextScaler.noScaling,
      );
      expect(tester.takeException(), isNull);

      final horizontalList = find.byWidgetPredicate(
        (w) => w is ListView && w.scrollDirection == Axis.horizontal,
      );
      expect(tester.getSize(horizontalList).height, 190.0);
    });

    testWidgets(
      'handles extreme downscaling and missing text theme metrics without overflow',
      (tester) async {
        final sparseTheme = buildYtmDarkTheme().copyWith(
          textTheme: const TextTheme(
            bodyMedium: TextStyle(),
            bodySmall: TextStyle(),
          ),
        );
        await _pumpShelf(
          tester,
          locale: const Locale('en'),
          textScaler: const TextScaler.linear(0.5),
          theme: sparseTheme,
        );
        expect(tester.takeException(), isNull);

        await _scrollShelfAcross(tester, const Locale('en'));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
