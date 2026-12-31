import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/mini_player.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/queue_mini_bar.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _track = YtmTrack(
  videoId: 'v1',
  title: 'A long song title that has to be shortened on a phone',
  artist: 'TestWave',
);

const _miniLike = Key('mini_player_like_btn');
const _miniPlay = Key('mini_player_play_btn');
const _queuePlay = Key('queue_mini_play_btn');
const _searchBack = Key('search_back_button');
const _searchClear = ValueKey('search_clear_visible');
const _searchExecute = Key('search_execute_button');
const _searchPill = Key('search_field_pill');

/// Android and iOS pad an [IconButton] to 48; desktop platforms do not.
const _platforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.windows,
});

bool get _isPhone => defaultTargetPlatform != TargetPlatform.windows;

class _StaticPlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState(
    queue: [_track],
    currentIndex: 0,
    durationMs: 180000,
  );
}

class _StubYtmClient implements YtmApiClient {
  int searchCalls = 0;

  @override
  Future<List<YtmShelf>> fetchExplore({dynamic cancelToken}) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName.toString().contains('search')) searchCalls++;
    return super.noSuchMethod(invocation);
  }
}

class _Layout {
  const _Layout(this.name, this.size, this.locale, this.textScale);

  final String name;
  final Size size;
  final Locale locale;
  final double textScale;
}

const _layouts = [
  _Layout('360pt, text 1.3x', Size(360, 800), Locale('ja'), 1.3),
  _Layout('360pt, RTL, text 1.3x', Size(360, 800), Locale('ar'), 1.3),
  _Layout('landscape', Size(915, 412), Locale('ja'), 1.0),
];

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  _Layout? layout,
  _StubYtmClient? client,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = layout?.size ?? const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        audioBackendProvider.overrideWithValue(MockAudioBackend()),
        playerControllerProvider.overrideWith(_StaticPlayerController.new),
        ytmInnerTubeClientProvider.overrideWithValue(
          client ?? _StubYtmClient(),
        ),
      ],
      child: MaterialApp(
        theme: buildYtmDarkTheme(),
        locale: layout?.locale,
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(layout?.textScale ?? 1.0)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _pumpSearchWithText(
  WidgetTester tester, {
  _Layout? layout,
  _StubYtmClient? client,
}) async {
  await _pump(tester, const SearchScreen(), layout: layout, client: client);
  await tester.enterText(find.byType(TextField), 'abc');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Widget _queueBar(ValueNotifier<int> position, ValueNotifier<double> swipe) {
  return Scaffold(
    body: QueueMiniBar(
      track: _track,
      isPlaying: true,
      durationMs: 180000,
      positionNotifier: position,
      likeButton: const SizedBox.square(
        key: Key('test_like'),
        dimension: kMinTapTarget,
      ),
      swipeKey: const Key('test_swipe'),
      swipeOffset: swipe,
      onSwipe: (_) {},
      willChangeTrack: (_) => false,
      onTap: () {},
      onTogglePlayPause: () {},
      onSeekToMs: (_) {},
    ),
  );
}

void _expectSize(
  WidgetTester tester,
  Key key, {
  Size phone = const Size(48, 48),
}) {
  final expected = _isPhone ? phone : const Size.square(kMinTapTarget);
  expect(tester.getSize(find.byKey(key)), expected, reason: '$key');
}

/// Checks the minimum size and that the areas do not overlap each other.
void _expectSeparateTargets(WidgetTester tester, List<Key> keys) {
  final rects = [for (final key in keys) tester.getRect(find.byKey(key))];
  for (final (i, rect) in rects.indexed) {
    expect(
      rect.width,
      greaterThanOrEqualTo(kMinTapTarget),
      reason: '${keys[i]}',
    );
    expect(
      rect.height,
      greaterThanOrEqualTo(kMinTapTarget),
      reason: '${keys[i]}',
    );
    for (var j = i + 1; j < rects.length; j++) {
      final overlap = rect.intersect(rects[j]);
      expect(
        overlap.width <= 0.01 || overlap.height <= 0.01,
        isTrue,
        reason: '${keys[i]} overlaps ${keys[j]}',
      );
    }
  }
}

void main() {
  testWidgets('mini player buttons are at least 44x44', (tester) async {
    await _pump(tester, const Scaffold(body: Center(child: MiniPlayer())));
    _expectSize(tester, _miniLike);
    _expectSize(tester, _miniPlay);
  }, variant: _platforms);

  testWidgets('lyrics sheet play button is at least 44x44', (tester) async {
    final position = ValueNotifier<int>(0);
    final swipe = ValueNotifier<double>(0);
    addTearDown(position.dispose);
    addTearDown(swipe.dispose);
    await _pump(tester, _queueBar(position, swipe));
    _expectSize(tester, _queuePlay);
  }, variant: _platforms);

  testWidgets('search buttons are at least 44x44 and the pill stays 42 high', (
    tester,
  ) async {
    await _pumpSearchWithText(tester);
    _expectSize(tester, _searchBack);
    // The 44 high row caps the padded height inside the search field.
    _expectSize(tester, _searchClear, phone: const Size(48, 44));
    _expectSize(tester, _searchExecute, phone: const Size(48, 44));

    final pill = tester.getRect(find.byKey(_searchPill));
    expect(pill.height, 42);
    expect(pill.center.dy, kToolbarHeight / 2);
    expect(
      tester.getRect(find.byType(TextField)).center.dy,
      closeTo(pill.center.dy, 0.5),
    );
  }, variant: _platforms);

  for (final dy in [-21.0, 21.0]) {
    testWidgets('search buttons react $dy from their center', (tester) async {
      final client = _StubYtmClient();
      await _pumpSearchWithText(tester, client: client);

      await tester.tapAt(
        tester.getCenter(find.byKey(_searchExecute)) + Offset(0, dy),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.searchCalls, 1);

      await tester.tapAt(
        tester.getCenter(find.byKey(_searchClear)) + Offset(0, dy),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    }, variant: _platforms);
  }

  for (final layout in _layouts) {
    testWidgets('tap areas do not overlap: ${layout.name}', (tester) async {
      await _pump(
        tester,
        const Scaffold(body: Center(child: MiniPlayer())),
        layout: layout,
      );
      _expectSeparateTargets(tester, [_miniLike, _miniPlay]);
      expect(tester.takeException(), isNull);

      final position = ValueNotifier<int>(0);
      final swipe = ValueNotifier<double>(0);
      addTearDown(position.dispose);
      addTearDown(swipe.dispose);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester, _queueBar(position, swipe), layout: layout);
      _expectSeparateTargets(tester, [const Key('test_like'), _queuePlay]);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpSearchWithText(tester, layout: layout);
      _expectSeparateTargets(tester, [
        _searchBack,
        _searchClear,
        _searchExecute,
      ]);
      expect(
        tester.getSize(find.byType(TextField)).width,
        greaterThan(kMinTapTarget),
      );
      expect(tester.takeException(), isNull);
    }, variant: _platforms);
  }
}
