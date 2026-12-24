import 'dart:async';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playlist_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_playlist_actions.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

final _signedInCreds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 24),
);

class _FakeAuthController extends AuthController {
  _FakeAuthController(this._initial);
  final YtmAuthState _initial;

  @override
  YtmAuthState build() => _initial;
}

class _FakePlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();
}

class _FakeDownloadController extends DownloadController {
  @override
  DownloadsState build() => const DownloadsState();
}

class _FakeLibraryYtmClient extends YtmInnerTubeClient {
  final List<({String browseId, String? continuation})> calls = [];
  Future<YtmLibraryPage> Function(String browseId, String? continuation)?
  onFetch;

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async {
    calls.add((browseId: browseId, continuation: continuation));
    if (onFetch != null) {
      return onFetch!(browseId, continuation);
    }
    return const YtmLibraryPage();
  }
}

class _FakePlaylistApi implements YtmPlaylistApi {
  YtmPlaylistPrivacy? lastEditedPrivacy;
  String? lastEditedTitle;
  String? lastEditedDescription;

  @override
  Future<void> editPlaylistDetails(
    String playlistId, {
    String? title,
    String? description,
    YtmPlaylistPrivacy? privacy,
    CancelToken? cancelToken,
  }) async {
    lastEditedTitle = title;
    lastEditedDescription = description;
    lastEditedPrivacy = privacy;
  }

  @override
  Future<String?> addToPlaylist(
    String playlistId,
    String videoId, {
    bool allowDuplicate = false,
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<String> createPlaylist({
    required String title,
    String description = '',
    YtmPlaylistPrivacy privacy = YtmPlaylistPrivacy.private,
    List<String> videoIds = const [],
    CancelToken? cancelToken,
  }) async => 'PL_NEW';

  @override
  Future<void> deletePlaylist(
    String playlistId, {
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<List<YtmPlaylistOption>> fetchAddToPlaylistOptions(
    String videoId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  }) async => const YtmPlaylistSuggestions(tracks: []);

  @override
  Future<void> movePlaylistItem(
    String playlistId, {
    required String setVideoId,
    String? beforeSetVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> removeFromPlaylist(
    String playlistId, {
    required String videoId,
    required String setVideoId,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async {}
}

Widget _wrapApp({
  required Widget child,
  ThemeData? theme,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: kAppLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: theme ?? buildYtmDarkTheme(),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: inner!,
    ),
    home: child,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    AppGlass.debugOverrideLiquidGlass = null;
  });

  group('Static dropdown hygiene & sheet styling (A1)', () {
    test('no PopupMenuButton or DropdownButton remains in lib/', () {
      final libDir = Directory('lib');
      final hits = <String>[];
      final pattern = RegExp(r'\b(PopupMenuButton|DropdownButton\w*)\b');
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        final content = entity.readAsStringSync();
        if (pattern.hasMatch(content)) {
          hits.add(normalized);
        }
      }
      expect(hits, isEmpty);
    });

    testWidgets(
      'showLiquidGlassOptionSheet respects lowPowerMode (no BackdropFilter) and glass shape',
      (tester) async {
        AppGlass.debugOverrideLiquidGlass = true;
        await tester.pumpWidget(
          _wrapApp(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => unawaited(
                    showLiquidGlassOptionSheet<String>(
                      context: context,
                      sheetKey: const Key('lp_sheet'),
                      title: 'Sort',
                      lowPowerMode: true,
                      options: const [
                        LiquidGlassOptionItem(
                          key: Key('opt_a'),
                          value: 'a',
                          label: 'Option A',
                          selected: true,
                        ),
                        LiquidGlassOptionItem(
                          key: Key('opt_b'),
                          value: 'b',
                          label: 'Option B',
                        ),
                      ],
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('lp_sheet')), findsOneWidget);
        final surface = tester.widget<FrostedGlassSurface>(
          find.byType(FrostedGlassSurface),
        );
        expect(surface.lowPowerMode, isTrue);
        expect(
          surface.borderRadius,
          const BorderRadius.vertical(top: Radius.circular(24)),
        );
        expect(
          find.descendant(
            of: find.byType(FrostedGlassSurface),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
      },
    );
  });

  group('Library sort bottom sheet (A2, A3, A6)', () {
    testWidgets(
      'supports server continuation, label-only selection, duplicate labels, dismiss paths, and semantics',
      (tester) async {
        final fakeClient = _FakeLibraryYtmClient();
        const serverOptions = [
          YtmLibrarySortOption(label: 'Recent activity', isSelected: true),
          YtmLibrarySortOption(
            label: 'Recently added',
            continuationToken: 'CONT_ADDED',
          ),
          YtmLibrarySortOption(
            label: 'Duplicate label',
            continuationToken: 'CONT_DUP_1',
          ),
          YtmLibrarySortOption(
            label: 'Duplicate label',
            continuationToken: 'CONT_DUP_2',
          ),
          YtmLibrarySortOption(label: 'Local label only'),
        ];
        fakeClient.onFetch = (browseId, continuation) async =>
            const YtmLibraryPage(
              items: [
                YtmTrack(
                  videoId: '',
                  title: 'My Playlist',
                  artist: 'Me',
                  browseId: 'VLPL_1',
                  itemType: YtmItemType.playlist,
                ),
              ],
              sortOptions: serverOptions,
            );

        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                onlineCheckerProvider.overrideWithValue(() async => true),
                ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
                authControllerProvider.overrideWith(
                  () => _FakeAuthController(
                    YtmAuthState(credentials: _signedInCreds),
                  ),
                ),
                playerControllerProvider.overrideWith(
                  _FakePlayerController.new,
                ),
                downloadControllerProvider.overrideWith(
                  _FakeDownloadController.new,
                ),
              ],
              child: _wrapApp(child: const LibraryScreen()),
            ),
          );
          await tester.pumpAndSettle();

          final triggerFinder = find.byKey(const Key('library_sort_dropdown'));
          expect(triggerFinder, findsOneWidget);
          final triggerRect = tester.getRect(triggerFinder);
          expect(triggerRect.height, greaterThanOrEqualTo(kMinTapTarget));
          expect(
            tester.getSemantics(triggerFinder).flagsCollection.isButton,
            isTrue,
          );

          // Open sheet and verify semantics + checkmark on selected option.
          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('library_sort_sheet')), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const Key('library_sort_option_0')),
              matching: find.byIcon(Icons.check_rounded),
            ),
            findsOneWidget,
          );
          expect(
            tester
                .getSemantics(find.byKey(const Key('library_sort_option_0')))
                .flagsCollection
                .isSelected,
            Tristate.isTrue,
          );
          expect(
            tester
                .getSemantics(find.byKey(const Key('library_sort_option_1')))
                .flagsCollection
                .isSelected,
            Tristate.isFalse,
          );

          // Dismiss via barrier tap -> no refetch, sort unchanged.
          final callsBeforeBarrier = fakeClient.calls.length;
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('library_sort_sheet')), findsNothing);
          expect(fakeClient.calls.length, callsBeforeBarrier);

          // Dismiss via back (maybePop) -> no refetch, sort unchanged.
          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();
          await Navigator.of(
            tester.element(find.byKey(const Key('library_sort_sheet'))),
          ).maybePop();
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('library_sort_sheet')), findsNothing);
          expect(fakeClient.calls.length, callsBeforeBarrier);

          // Dismiss via drag-down -> no refetch, sort unchanged.
          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();
          await tester.drag(
            find.byKey(const Key('library_sort_sheet')),
            const Offset(0, 260),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('library_sort_sheet')), findsNothing);
          expect(fakeClient.calls.length, callsBeforeBarrier);

          // Select option with continuationToken -> refetches with token.
          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('library_sort_option_1')));
          await tester.pumpAndSettle();
          expect(fakeClient.calls.last.continuation, 'CONT_ADDED');

          // Select option without continuationToken -> updates label without refetch.
          final callsBeforeLabelOnly = fakeClient.calls.length;
          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('library_sort_option_4')));
          await tester.pumpAndSettle();
          expect(fakeClient.calls.length, callsBeforeLabelOnly);
          expect(find.text('Local label only'), findsOneWidget);

          // Duplicate labels: selecting the 2nd duplicate returns its token,
          // and reopening marks both duplicate rows as selected (label-based identity).
          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('library_sort_option_3')));
          await tester.pumpAndSettle();
          expect(fakeClient.calls.last.continuation, 'CONT_DUP_2');

          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const Key('library_sort_option_2')),
              matching: find.byIcon(Icons.check_rounded),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const Key('library_sort_option_3')),
              matching: find.byIcon(Icons.check_rounded),
            ),
            findsOneWidget,
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'supports local sort options when signed out and ignores stale sort sheet results on reload',
      (tester) async {
        // Part 1: signed-out local sort options.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              authControllerProvider.overrideWith(
                () => _FakeAuthController(const YtmAuthState()),
              ),
              playerControllerProvider.overrideWith(_FakePlayerController.new),
              downloadControllerProvider.overrideWith(
                _FakeDownloadController.new,
              ),
            ],
            child: _wrapApp(child: const LibraryScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('library_sort_dropdown')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_sort_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('library_sort_option_1')));
        await tester.pumpAndSettle();

        // Reopen and verify option 1 now has the checkmark.
        await tester.tap(find.byKey(const Key('library_sort_dropdown')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('library_sort_option_1')),
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'stale sort sheet result is ignored if auth/feed reloads while sheet is open',
      (tester) async {
        final fakeClient = _FakeLibraryYtmClient();
        fakeClient.onFetch = (browseId, continuation) async =>
            const YtmLibraryPage(
              items: [
                YtmTrack(
                  videoId: '',
                  title: 'Item 1',
                  artist: 'A',
                  browseId: 'VLPL_1',
                  itemType: YtmItemType.playlist,
                ),
              ],
              sortOptions: [
                YtmLibrarySortOption(label: 'Sort A', isSelected: true),
                YtmLibrarySortOption(
                  label: 'Sort B',
                  continuationToken: 'CONT_B',
                ),
              ],
            );

        final authNotifier = _FakeAuthController(
          YtmAuthState(credentials: _signedInCreds, feedRevision: 1),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              ytmInnerTubeClientProvider.overrideWithValue(fakeClient),
              authControllerProvider.overrideWith(() => authNotifier),
              playerControllerProvider.overrideWith(_FakePlayerController.new),
              downloadControllerProvider.overrideWith(
                _FakeDownloadController.new,
              ),
            ],
            child: _wrapApp(child: const LibraryScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open sort sheet.
        await tester.tap(find.byKey(const Key('library_sort_dropdown')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_sort_sheet')), findsOneWidget);

        // Trigger a feed reload while the sort sheet is open, bumping _remoteGeneration.
        authNotifier.state = authNotifier.state.copyWith(feedRevision: 2);
        await tester.pumpAndSettle();
        final callsAfterReload = fakeClient.calls.length;

        // Selecting from the stale sheet must NOT fire CONT_B.
        await tester.tap(find.byKey(const Key('library_sort_option_1')));
        await tester.pumpAndSettle();
        expect(fakeClient.calls.length, callsAfterReload);
        expect(fakeClient.calls.last.continuation, isNull);
      },
    );
  });

  group('Playlist privacy bottom sheet (A4)', () {
    testWidgets(
      'preserves dialog, title, description, and active FocusNode across select, barrier, drag, and back',
      (tester) async {
        YtmPlaylistDraft? submitted;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [effectiveLowPowerProvider.overrideWithValue(true)],
            child: _wrapApp(
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      submitted = await showPlaylistDraftDialog(
                        context,
                        heading: 'New playlist',
                        confirmLabel: 'Create',
                      );
                    },
                    child: const Text('New'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('New'));
        await tester.pumpAndSettle();

        final titleField = find.byKey(const Key('playlist_title_field'));
        final descField = find.byKey(const Key('playlist_description_field'));
        final privacyTrigger = find.byKey(const Key('playlist_privacy_field'));

        await tester.enterText(titleField, 'Roadtrip Mix');
        await tester.enterText(descField, 'Night drive songs');
        await tester.pump();

        // Focus description field explicitly before opening privacy sheet.
        await tester.tap(descField);
        await tester.pump();
        final descFocusNode = tester.widget<TextField>(descField).focusNode!;
        expect(descFocusNode.hasFocus, isTrue);

        // 1. Dismiss by barrier tap -> dialog stays open, privacy unchanged, focus restored.
        await tester.tap(privacyTrigger);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('playlist_privacy_sheet')), findsOneWidget);
        final surface = tester.widget<FrostedGlassSurface>(
          find.byType(FrostedGlassSurface),
        );
        expect(surface.lowPowerMode, isTrue);

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('playlist_privacy_sheet')), findsNothing);
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(descFocusNode.hasFocus, isTrue);

        // 2. Dismiss by drag-down -> dialog stays open, focus restored.
        await tester.tap(privacyTrigger);
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const Key('playlist_privacy_sheet')),
          const Offset(0, 260),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('playlist_privacy_sheet')), findsNothing);
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(descFocusNode.hasFocus, isTrue);

        // 3. Dismiss by back (maybePop) -> dialog stays open, focus restored.
        await tester.tap(privacyTrigger);
        await tester.pumpAndSettle();
        await Navigator.of(
          tester.element(find.byKey(const Key('playlist_privacy_sheet'))),
        ).maybePop();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('playlist_privacy_sheet')), findsNothing);
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(descFocusNode.hasFocus, isTrue);

        // 4. Select Unlisted -> dialog stays open, fields & focus preserved, draft submits Unlisted.
        await tester.tap(privacyTrigger);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('playlist_privacy_option_unlisted')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(descFocusNode.hasFocus, isTrue);

        await tester.tap(find.byKey(const Key('playlist_draft_confirm')));
        await tester.pumpAndSettle();

        expect(submitted, isNotNull);
        expect(submitted!.title, 'Roadtrip Mix');
        expect(submitted!.description, 'Night drive songs');
        expect(submitted!.privacy, YtmPlaylistPrivacy.unlisted);
      },
    );

    testWidgets(
      'editYtmPlaylistDetails (shared non-library entry point) uses privacy sheet',
      (tester) async {
        final fakeApi = _FakePlaylistApi();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ytmPlaylistApiProvider.overrideWithValue(fakeApi),
              authControllerProvider.overrideWith(
                () => _FakeAuthController(
                  YtmAuthState(credentials: _signedInCreds),
                ),
              ),
            ],
            child: _wrapApp(
              child: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => TextButton(
                    onPressed: () => unawaited(
                      editYtmPlaylistDetails(
                        context,
                        ref,
                        playlistId: 'PL_EDIT_1',
                        header: const YtmCollectionHeader(
                          title: 'Old Title',
                          description: 'Old Desc',
                          privacy: 'PRIVATE',
                        ),
                        fallbackTitle: 'Old Title',
                      ),
                    ),
                    child: const Text('Edit'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('playlist_privacy_field')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('playlist_privacy_sheet')), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('playlist_privacy_option_public')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('playlist_draft_confirm')));
        await tester.pumpAndSettle();

        expect(fakeApi.lastEditedPrivacy, YtmPlaylistPrivacy.public);
      },
    );
  });

  group('Scroll vs drag-dismiss & responsive layout constraints (A5)', () {
    testWidgets(
      '25-item option sheet scrolls without closing, and header drag dismisses cleanly',
      (tester) async {
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        int? selected;

        await tester.pumpWidget(
          _wrapApp(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    selected = await showLiquidGlassOptionSheet<int>(
                      context: context,
                      sheetKey: const Key('many_sheet'),
                      title: 'Choose option',
                      scrollController: scrollController,
                      options: [
                        for (var i = 0; i < 25; i++)
                          LiquidGlassOptionItem<int>(
                            key: Key('many_opt_$i'),
                            value: i,
                            label: 'Very long sortable option label number $i',
                            selected: i == 0,
                          ),
                      ],
                    );
                  },
                  child: const Text('Open Many'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Many'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('many_sheet')), findsOneWidget);

        // Scroll upward inside the list -> sheet stays open and scroll offset moves.
        await tester.drag(
          find.byKey(const Key('many_opt_2')),
          const Offset(0, -240),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('many_sheet')), findsOneWidget);
        expect(scrollController.offset, greaterThan(0.0));

        // Dragging down on the sheet title dismisses the sheet without selecting.
        await tester.drag(find.text('Choose option'), const Offset(0, 260));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('many_sheet')), findsNothing);
        expect(selected, isNull);
      },
    );

    testWidgets(
      'respects 600pt maxWidth, 75% maxHeight, >=44pt tap targets across 360pt, RTL, 915x412, and 1280x800',
      (tester) async {
        for (final scenario in [
          (
            size: const Size(360, 720),
            locale: const Locale('ja'),
            isDark: true,
            liquid: true,
          ),
          (
            size: const Size(360, 720),
            locale: const Locale('ar'),
            isDark: false,
            liquid: false,
          ),
          (
            size: const Size(915, 412),
            locale: const Locale('en'),
            isDark: true,
            liquid: true,
          ),
          (
            size: const Size(1280, 800),
            locale: const Locale('en'),
            isDark: false,
            liquid: false,
          ),
        ]) {
          AppGlass.debugOverrideLiquidGlass = scenario.liquid;
          tester.view.physicalSize = scenario.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            _wrapApp(
              locale: scenario.locale,
              textScale: 1.3,
              theme: scenario.isDark
                  ? buildYtmDarkTheme()
                  : buildYtmLightTheme(),
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => unawaited(
                      showLiquidGlassOptionSheet<int>(
                        context: context,
                        sheetKey: const Key('layout_sheet'),
                        title: 'Sort library items',
                        options: [
                          for (var i = 0; i < 12; i++)
                            LiquidGlassOptionItem<int>(
                              key: Key('layout_opt_$i'),
                              value: i,
                              label:
                                  'Long localized sort option label that wraps cleanly #$i',
                              selected: i == 0,
                            ),
                        ],
                      ),
                    ),
                    child: const Text('Show'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Show'));
          await tester.pumpAndSettle();

          final glassRect = tester.getRect(find.byType(FrostedGlassSurface));
          expect(glassRect.width, lessThanOrEqualTo(600.0 + 0.1));
          final bodyRect = tester.getRect(
            find.byKey(const Key('layout_sheet')),
          );
          expect(
            bodyRect.height,
            lessThanOrEqualTo(scenario.size.height * 0.75 + 1.0),
          );
          final firstOptRect = tester.getRect(
            find.byKey(const Key('layout_opt_0')),
          );
          expect(firstOptRect.height, greaterThanOrEqualTo(kMinTapTarget));
          expect(tester.takeException(), isNull);

          // Close before next scenario.
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
        }
      },
    );
  });
}
