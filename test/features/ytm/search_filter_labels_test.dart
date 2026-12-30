import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _StubExploreShelvesNotifier extends YtmExploreShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StubAuthController extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState();
}

class _StubDownloadController extends DownloadController {
  @override
  DownloadsState build() => const DownloadsState();
}

class _StubPlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();

  @override
  Future<void> addSearchQuery(String query) async {}
}

class _RecordingYtmClient implements YtmApiClient {
  final List<({String query, YtmSearchFilter filter})> searchCalls = [];

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    dynamic cancelToken,
  }) async {
    searchCalls.add((query: query, filter: filter));
    return [
      YtmTrack(
        videoId: 'v_${filter.name}',
        title: '$query (${filter.name})',
        artist: 'Test Artist',
      ),
    ];
  }

  @override
  Future<List<YtmShelf>> fetchExplore({dynamic cancelToken}) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const Map<YtmSearchFilter, IconData> _expectedIcons = {
  YtmSearchFilter.all: Icons.grid_view_rounded,
  YtmSearchFilter.songs: Icons.music_note_rounded,
  YtmSearchFilter.videos: Icons.smart_display_outlined,
  YtmSearchFilter.albums: Icons.album_outlined,
  YtmSearchFilter.artists: Icons.person_outline_rounded,
  YtmSearchFilter.playlists: Icons.playlist_play_rounded,
};

String _expectedLabel(AppLocalizations l10n, YtmSearchFilter filter) {
  return switch (filter) {
    YtmSearchFilter.all => l10n.searchFilterAll,
    YtmSearchFilter.songs => l10n.searchFilterSongs,
    YtmSearchFilter.videos => l10n.searchFilterVideos,
    YtmSearchFilter.albums => l10n.searchFilterAlbums,
    YtmSearchFilter.artists => l10n.searchFilterArtists,
    YtmSearchFilter.playlists => l10n.searchFilterPlaylists,
  };
}

Widget _buildSearchApp({
  required Locale locale,
  double textScale = 1.0,
  _RecordingYtmClient? client,
  ProviderContainer? container,
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: kAppLocalizationsDelegates,
    theme: buildYtmLightTheme(),
    darkTheme: buildYtmDarkTheme(),
    themeMode: ThemeMode.dark,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: const SearchScreen(),
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(
    key: ValueKey<String>('search_scope_${locale}_$textScale'),
    overrides: [
      audioBackendProvider.overrideWithValue(MockAudioBackend()),
      ytmInnerTubeClientProvider.overrideWithValue(
        client ?? _RecordingYtmClient(),
      ),
      ytmExploreShelvesProvider.overrideWith(_StubExploreShelvesNotifier.new),
      authControllerProvider.overrideWith(_StubAuthController.new),
      downloadControllerProvider.overrideWith(_StubDownloadController.new),
      playerControllerProvider.overrideWith(_StubPlayerController.new),
    ],
    child: app,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SearchScreen filter labels (#347)', () {
    testWidgets(
      'renders icon and text label for all 6 types across all 18 locales at 360pt and 1.3x scale without overflow',
      (tester) async {
        expect(AppLocalizations.supportedLocales.length, 18);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final locale in AppLocalizations.supportedLocales) {
          await tester.pumpWidget(
            _buildSearchApp(locale: locale, textScale: 1.3),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Unexpected exception for locale $locale',
          );

          final barFinder = find.byKey(const Key('search_filter_bar'));
          expect(barFinder, findsOneWidget);
          expect(
            find.descendant(of: barFinder, matching: find.byType(Tooltip)),
            findsNothing,
            reason: 'Filter chips should not duplicate visible text in Tooltip',
          );

          final l10n = lookupAppLocalizations(locale);
          final rects = <YtmSearchFilter, Rect>{};

          for (final filter in YtmSearchFilter.values) {
            final chipFinder = find.byKey(Key('search_filter_${filter.name}'));
            expect(
              chipFinder,
              findsOneWidget,
              reason: 'Missing chip ${filter.name} for $locale',
            );

            final label = _expectedLabel(l10n, filter);
            final textFinder = find.descendant(
              of: chipFinder,
              matching: find.text(label),
            );
            final iconFinder = find.descendant(
              of: chipFinder,
              matching: find.byIcon(_expectedIcons[filter]!),
            );
            final pillFinder = find.descendant(
              of: chipFinder,
              matching: find.byType(AnimatedContainer),
            );

            expect(
              textFinder,
              findsOneWidget,
              reason: 'Missing label "$label" for $locale',
            );
            expect(
              iconFinder,
              findsOneWidget,
              reason: 'Missing icon for ${filter.name} in $locale',
            );

            final pillRect = tester.getRect(pillFinder);
            final textRect = tester.getRect(textFinder);
            expect(pillRect.height, greaterThanOrEqualTo(34.0));
            expect(
              textRect.top,
              greaterThanOrEqualTo(pillRect.top),
              reason: 'Text clipped at top for ${filter.name} in $locale',
            );
            expect(
              textRect.bottom,
              lessThanOrEqualTo(pillRect.bottom),
              reason: 'Text clipped at bottom for ${filter.name} in $locale',
            );
            rects[filter] = tester.getRect(chipFinder);
          }

          // Verify LTR / RTL ordering of the 6 chips.
          final isRtl = locale.languageCode == 'ar';
          for (var i = 0; i < YtmSearchFilter.values.length - 1; i++) {
            final curr = rects[YtmSearchFilter.values[i]]!;
            final next = rects[YtmSearchFilter.values[i + 1]]!;
            if (isRtl) {
              expect(
                curr.left,
                greaterThan(next.right),
                reason: 'RTL chip order broken for $locale',
              );
            } else {
              expect(
                curr.right,
                lessThan(next.left),
                reason: 'LTR chip order broken for $locale',
              );
            }
          }

          // Scroll all the way to the last chip (playlists) and verify it fits in viewport.
          final scrollFinder = find.descendant(
            of: barFinder,
            matching: find.byType(SingleChildScrollView),
          );
          final scrollView = tester.widget<SingleChildScrollView>(scrollFinder);
          final controller = scrollView.controller!;
          if (controller.position.maxScrollExtent > 0) {
            controller.jumpTo(controller.position.maxScrollExtent);
            await tester.pumpAndSettle();
          }
          final lastChipRect = tester.getRect(
            find.byKey(const Key('search_filter_playlists')),
          );
          if (isRtl) {
            expect(
              lastChipRect.left,
              greaterThanOrEqualTo(-0.5),
              reason: 'Last chip trailing edge not reached for $locale',
            );
            if (lastChipRect.width <= 360.0 - 28.0) {
              expect(
                lastChipRect.right,
                lessThanOrEqualTo(360.5),
                reason: 'Last chip clipped on right for $locale',
              );
            }
          } else {
            expect(
              lastChipRect.right,
              lessThanOrEqualTo(360.5),
              reason: 'Last chip trailing edge not reached for $locale',
            );
            if (lastChipRect.width <= 360.0 - 28.0) {
              expect(
                lastChipRect.left,
                greaterThanOrEqualTo(-0.5),
                reason: 'Last chip clipped on left for $locale',
              );
            }
          }
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'keeps 50pt bar height at 1.0x text scale and expands cleanly at 2.0x text scale',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _buildSearchApp(locale: const Locale('ja'), textScale: 1.0),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byKey(const Key('search_filter_bar'))).height,
          50.0,
        );

        await tester.pumpWidget(
          _buildSearchApp(locale: const Locale('ja'), textScale: 2.0),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final barHeight = tester
            .getSize(find.byKey(const Key('search_filter_bar')))
            .height;
        expect(barHeight, greaterThanOrEqualTo(50.0));
        final pillRect = tester.getRect(
          find.descendant(
            of: find.byKey(const Key('search_filter_songs')),
            matching: find.byType(AnimatedContainer),
          ),
        );
        final textRect = tester.getRect(
          find.descendant(
            of: find.byKey(const Key('search_filter_songs')),
            matching: find.text(
              lookupAppLocalizations(const Locale('ja')).searchFilterSongs,
            ),
          ),
        );
        expect(textRect.top, greaterThanOrEqualTo(pillRect.top));
        expect(textRect.bottom, lessThanOrEqualTo(pillRect.bottom));
      },
    );

    testWidgets(
      'holds layout in landscape 915x412 (LTR and RTL) with start alignment',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(915, 412);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final locale in const [Locale('ja'), Locale('ar')]) {
          await tester.pumpWidget(
            _buildSearchApp(locale: locale, textScale: 1.3),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final allRect = tester.getRect(
            find.byKey(const Key('search_filter_all')),
          );
          if (locale.languageCode == 'ar') {
            expect(allRect.right, closeTo(915.0 - 14.0, 1.0));
          } else {
            expect(allRect.left, closeTo(14.0, 1.0));
          }
        }
      },
    );

    testWidgets(
      'keeps >=44pt tap targets, single semantics label, and selected state',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(800, 600);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(_buildSearchApp(locale: const Locale('en')));
          await tester.pumpAndSettle();

          final l10n = lookupAppLocalizations(const Locale('en'));
          for (final filter in YtmSearchFilter.values) {
            final chipFinder = find.byKey(Key('search_filter_${filter.name}'));
            final size = tester.getSize(chipFinder);
            expect(size.width, greaterThanOrEqualTo(kMinTapTarget));
            expect(size.height, greaterThanOrEqualTo(kMinTapTarget));

            final node = tester.getSemantics(chipFinder);
            expect(node.label, _expectedLabel(l10n, filter));
            expect(node.childrenCount, 0);
            expect(node.flagsCollection.isButton, isTrue);
            expect(
              node.flagsCollection.isSelected,
              filter == YtmSearchFilter.songs
                  ? Tristate.isTrue
                  : Tristate.isFalse,
            );
          }

          await tester.tap(find.byKey(const Key('search_filter_albums')));
          await tester.pumpAndSettle();

          expect(
            tester
                .getSemantics(find.byKey(const Key('search_filter_albums')))
                .flagsCollection
                .isSelected,
            Tristate.isTrue,
          );
          expect(
            tester
                .getSemantics(find.byKey(const Key('search_filter_songs')))
                .flagsCollection
                .isSelected,
            Tristate.isFalse,
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets('re-executes search with newly selected filter', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final client = _RecordingYtmClient();
      await tester.pumpWidget(
        _buildSearchApp(locale: const Locale('en'), client: client),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'kotone');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(client.searchCalls, [
        (query: 'kotone', filter: YtmSearchFilter.songs),
      ]);

      await tester.tap(find.byKey(const Key('search_filter_videos')));
      await tester.pumpAndSettle();
      expect(client.searchCalls.last, (
        query: 'kotone',
        filter: YtmSearchFilter.videos,
      ));

      // Re-tapping the already-selected filter does not trigger a duplicate call.
      final countBefore = client.searchCalls.length;
      await tester.tap(find.byKey(const Key('search_filter_videos')));
      await tester.pumpAndSettle();
      expect(client.searchCalls.length, countBefore);
    });

    testWidgets(
      'scrolls clipped chip fully into view on tap and resets to All on external search request',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = _RecordingYtmClient();
        final container = ProviderContainer(
          overrides: [
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            ytmInnerTubeClientProvider.overrideWithValue(client),
            ytmExploreShelvesProvider.overrideWith(
              _StubExploreShelvesNotifier.new,
            ),
            authControllerProvider.overrideWith(_StubAuthController.new),
            downloadControllerProvider.overrideWith(
              _StubDownloadController.new,
            ),
            playerControllerProvider.overrideWith(_StubPlayerController.new),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _buildSearchApp(
            locale: const Locale('en'),
            textScale: 1.3,
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        final scrollFinder = find.descendant(
          of: find.byKey(const Key('search_filter_bar')),
          matching: find.byType(SingleChildScrollView),
        );
        final controller = tester
            .widget<SingleChildScrollView>(scrollFinder)
            .controller!;
        expect(controller.position.maxScrollExtent, greaterThan(0));

        // Find a chip clipped at the right (trailing) edge, or position one there.
        YtmSearchFilter? clippedTrailing;
        for (final filter in YtmSearchFilter.values) {
          final r = tester.getRect(
            find.byKey(Key('search_filter_${filter.name}')),
          );
          if (r.left < 360 && r.right > 360) {
            clippedTrailing = filter;
            break;
          }
        }
        if (clippedTrailing == null) {
          // Position the albums chip straddling the trailing viewport edge.
          final albumsRect = tester.getRect(
            find.byKey(const Key('search_filter_albums')),
          );
          controller.jumpTo(
            (albumsRect.left - 340).clamp(
              0.0,
              controller.position.maxScrollExtent,
            ),
          );
          await tester.pumpAndSettle();
          clippedTrailing = YtmSearchFilter.albums;
        }

        final trailingFinder = find.byKey(
          Key('search_filter_${clippedTrailing.name}'),
        );
        final beforeTrailing = tester.getRect(trailingFinder);
        expect(beforeTrailing.right, greaterThan(360));
        final visibleTrailingCenter = Offset(
          (beforeTrailing.left + math.min(beforeTrailing.right, 360.0)) / 2,
          beforeTrailing.center.dy,
        );
        await tester.tapAt(visibleTrailingCenter);
        await tester.pumpAndSettle();

        final afterTrailing = tester.getRect(trailingFinder);
        expect(afterTrailing.left, greaterThanOrEqualTo(0));
        expect(afterTrailing.right, lessThanOrEqualTo(360));

        // Scroll toward the end so a leading chip is clipped on the left, then tap it.
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        YtmSearchFilter? clippedLeading;
        for (final filter in YtmSearchFilter.values) {
          final r = tester.getRect(
            find.byKey(Key('search_filter_${filter.name}')),
          );
          if (r.left < 0 && r.right > 0) {
            clippedLeading = filter;
            break;
          }
        }
        if (clippedLeading == null) {
          final songsRect = tester.getRect(
            find.byKey(const Key('search_filter_songs')),
          );
          controller.jumpTo(
            (controller.offset + songsRect.left + songsRect.width / 2).clamp(
              0.0,
              controller.position.maxScrollExtent,
            ),
          );
          await tester.pumpAndSettle();
          clippedLeading = YtmSearchFilter.songs;
        }
        final leadingFinder = find.byKey(
          Key('search_filter_${clippedLeading.name}'),
        );
        final beforeLeading = tester.getRect(leadingFinder);
        expect(beforeLeading.left, lessThan(0));
        expect(beforeLeading.right, greaterThan(0));
        await tester.tapAt(
          Offset(beforeLeading.right / 2, beforeLeading.center.dy),
        );
        await tester.pumpAndSettle();
        final afterLeading = tester.getRect(leadingFinder);
        expect(afterLeading.left, greaterThanOrEqualTo(0));
        expect(afterLeading.right, lessThanOrEqualTo(360));

        // Scroll to the end and select playlists, then trigger an external search request.
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('search_filter_playlists')));
        await tester.pumpAndSettle();
        expect(controller.offset, greaterThan(0));

        container.read(searchRequestProvider.notifier).request('#live');
        await tester.pumpAndSettle();

        expect(controller.offset, closeTo(0.0, 0.5));
        final allRect = tester.getRect(
          find.byKey(const Key('search_filter_all')),
        );
        expect(allRect.left, greaterThanOrEqualTo(0));
        expect(allRect.right, lessThanOrEqualTo(360));
        expect(client.searchCalls.last, (
          query: '#live',
          filter: YtmSearchFilter.all,
        ));
      },
    );

    testWidgets('scrolls clipped chip fully into view on tap in RTL (ar)', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _buildSearchApp(locale: const Locale('ar'), textScale: 1.3),
      );
      await tester.pumpAndSettle();

      final scrollFinder = find.descendant(
        of: find.byKey(const Key('search_filter_bar')),
        matching: find.byType(SingleChildScrollView),
      );
      final controller = tester
          .widget<SingleChildScrollView>(scrollFinder)
          .controller!;
      expect(controller.position.maxScrollExtent, greaterThan(0));

      YtmSearchFilter? clipped;
      for (final filter in YtmSearchFilter.values) {
        final r = tester.getRect(
          find.byKey(Key('search_filter_${filter.name}')),
        );
        if (r.left < 0 && r.right > 0) {
          clipped = filter;
          break;
        }
      }
      if (clipped == null) {
        final albumsRect = tester.getRect(
          find.byKey(const Key('search_filter_albums')),
        );
        controller.jumpTo(
          (20 - albumsRect.right).clamp(
            0.0,
            controller.position.maxScrollExtent,
          ),
        );
        await tester.pumpAndSettle();
        clipped = YtmSearchFilter.albums;
      }

      final finder = find.byKey(Key('search_filter_${clipped.name}'));
      final before = tester.getRect(finder);
      expect(before.left, lessThan(0));
      await tester.tapAt(Offset(before.right / 2, before.center.dy));
      await tester.pumpAndSettle();

      final after = tester.getRect(finder);
      expect(after.left, greaterThanOrEqualTo(0));
      expect(after.right, lessThanOrEqualTo(360));
    });
  });
}
