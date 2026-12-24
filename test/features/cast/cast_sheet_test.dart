import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/cast/domain/cast_models.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_controller.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_sheet.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

import 'cast_test_support.dart';

class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    listenCastMessages(context, ref);
    return Scaffold(
      body: Center(
        child: ref.watch(castOfferedProvider)
            ? const CastButton()
            : const Text('no cast'),
      ),
    );
  }
}

Future<void> _open(
  CastBench t, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double textScale = 1,
  Widget home = const _Host(),
}) async {
  t.tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(t.tester.view.reset);
  await t.tester.pumpWidget(
    UncontrolledProviderScope(
      container: t.container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
}

Future<void> _close(CastBench t) => t.tester.pumpWidget(const SizedBox());

final _button = find.byKey(const Key('player_cast_btn'));
Finder _device(CastDevice d) => find.byKey(ValueKey('cast_device_${d.id}'));

void main() {
  final a = song('a'), b = song('b');

  castTest('choose a TV, adjust its lyrics and disconnect', (t) async {
    await _open(t);
    unawaited(t.player.playQueue([a, b]));
    await t.wait();
    await t.tester.tap(_button);
    await t.wait();
    expect(find.text('Looking for TVs…'), findsOneWidget);
    t.tv.find([tvA, tvB]);
    await t.wait();
    await t.tester.tap(_device(tvA));
    await t.wait();
    expect(t.target, PlaybackTarget.cast);
    expect(find.text('Playing on Living Room'), findsOneWidget);
    expect(_device(tvA), findsNothing);
    expect(_device(tvB), findsOneWidget);

    await t.tester.tap(find.byKey(const Key('cast_offset_plus10')));
    await t.wait();
    expect(t.castState.tvOffsetMs, 10);
    expect(t.tv.sent('tvOffset').last['ms'], 10);

    await t.tester.tap(find.byKey(const Key('cast_disconnect')));
    await t.wait();
    expect(t.target, PlaybackTarget.phone);
    expect(find.byKey(const Key('cast_offset_slider')), findsNothing);
    await _close(t);
  });

  castTest('explains what to check when no TV appears', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await _open(t);
      await t.tester.tap(_button);
      await t.wait();
      expect(find.byKey(const Key('cast_not_found')), findsNothing);
      await t.wait(CastSheetBody.searchHintDelay);
      expect(find.byKey(const Key('cast_not_found')), findsOneWidget);
      expect(find.byKey(const Key('cast_open_settings')), findsOneWidget);
      await _close(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  castTest('Android without Google Play services shows no button', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      t.tv.canCast = false;
      await _open(t);
      await t.wait();
      expect(_button, findsNothing);
      expect(find.text('no cast'), findsOneWidget);
      await _close(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  castTest('failures are shown', (t) async {
    await _open(t);
    t.tv.answers = false;
    await t.connect();
    await t.wait(CastController.connectTimeout);
    expect(find.text('Could not connect to the TV.'), findsOneWidget);
    await _close(t);
  });

  castTest('starting a station while casting asks first', (t) async {
    await _open(t);
    await t.playAndConnect([a, b]);
    unawaited(
      t.container.read(stationControllerProvider.notifier).openAndPlay(station),
    );
    await t.wait();
    expect(find.text('Stations cannot play on the TV'), findsOneWidget);
    await t.tester.tap(find.byKey(const Key('cast_station_confirm')));
    await t.wait();
    expect(t.target, PlaybackTarget.phone);
    expect(t.container.read(stationControllerProvider).isPlaying, isTrue);
    await _close(t);
  });

  castTest('the button sits left of the menu in the player', (t) async {
    unawaited(t.player.playQueue([a, b]));
    await t.wait();
    await _open(
      t,
      size: const Size(360, 780),
      home: const Scaffold(body: FullScreenPlayerScreen()),
    );
    await t.wait();
    final cast = t.tester.getRect(_button);
    final more = t.tester.getRect(find.byKey(const Key('player_more_btn')));
    expect(cast.center.dy, more.center.dy);
    expect(cast.right, lessThanOrEqualTo(more.left));
    expect(cast.width, greaterThanOrEqualTo(44));
    await _close(t);
  });

  for (final (size, locale) in [
    (const Size(360, 640), const Locale('de')),
    (const Size(360, 640), const Locale('ar')),
    (const Size(360, 640), const Locale('ja')),
    (const Size(915, 412), const Locale('ru')),
    (const Size(915, 412), const Locale('ar')),
  ]) {
    castTest('fits $size in $locale with large text', (t) async {
      await _open(t, size: size, locale: locale, textScale: 1.3);
      await t.tester.tap(_button);
      await t.wait(const Duration(seconds: 7));
      expect(t.tester.takeException(), isNull);
      const long = CastDevice(
        id: 'x',
        name: 'A TV with an unusually long name',
      );
      t.tv.find([long, tvB]);
      await t.wait();
      unawaited(t.player.playQueue([a, b]));
      unawaited(t.cast.connect(long));
      await t.wait(const Duration(seconds: 1));
      expect(t.target, PlaybackTarget.cast);
      expect(t.tester.takeException(), isNull);
      final disconnect = find.byKey(const Key('cast_disconnect'));
      await t.tester.ensureVisible(disconnect);
      await t.wait();
      expect(t.tester.getSize(disconnect).height, greaterThanOrEqualTo(44));
      await _close(t);
    });
  }
}
