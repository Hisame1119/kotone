import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/noop_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/widgets/video_quality_sheet.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _wrap({
  required ProviderContainer container,
  required Widget child,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      theme: buildYtmDarkTheme(),
      localizationsDelegates: kAppLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: inner!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets(
    'AudioSettingsPage shows video quality tile, updates provider and prefs',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final video = MockVideoBackend(supported: true);
      addTearDown(video.dispose);
      final container = ProviderContainer(
        overrides: [videoBackendProvider.overrideWithValue(video)],
      );
      addTearDown(container.dispose);

      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _wrap(container: container, child: const AudioSettingsPage()),
      );
      await tester.pumpAndSettle();

      final tile = find.byKey(const Key('settings_video_quality_tile'));
      expect(tile, findsOneWidget);
      await tester.scrollUntilVisible(tile, 200);
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings_video_quality_tile_page')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings_video_quality_auto')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings_video_quality_low')),
        findsOneWidget,
      );
      expect(find.text('Uses less data'), findsOneWidget);
      expect(
        find.byKey(const Key('settings_video_quality_standard')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings_video_quality_high')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('settings_video_quality_low')));
      await tester.pumpAndSettle();

      expect(container.read(videoQualityProvider), VideoQuality.low);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(VideoQualityNotifier.prefKey), 'low');
      expect(find.text('Low (360p)'), findsOneWidget);
    },
  );

  testWidgets(
    'AudioSettingsPage hides video quality when backend unsupported',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final VideoPlaybackBackend noop = NoopVideoBackend();
      addTearDown(noop.dispose);
      final container = ProviderContainer(
        overrides: [videoBackendProvider.overrideWithValue(noop)],
      );
      addTearDown(container.dispose);

      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _wrap(container: container, child: const AudioSettingsPage()),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings_video_quality_tile')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'settings selection page holds at 360pt, RTL (ar), textScale 1.3 with >=44pt tap targets',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final video = MockVideoBackend(supported: true);
      addTearDown(video.dispose);
      final container = ProviderContainer(
        overrides: [videoBackendProvider.overrideWithValue(video)],
      );
      addTearDown(container.dispose);

      _setViewport(tester, const Size(360, 740));

      await tester.pumpWidget(
        _wrap(
          container: container,
          locale: const Locale('ar'),
          textScale: 1.3,
          child: const AudioSettingsPage(),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.byKey(const Key('settings_video_quality_tile'));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();

      for (final keyName in const [
        'settings_video_quality_auto',
        'settings_video_quality_low',
        'settings_video_quality_standard',
        'settings_video_quality_high',
      ]) {
        final option = find.byKey(Key(keyName));
        expect(option, findsOneWidget);
        expect(
          tester.getSize(option).height,
          greaterThanOrEqualTo(kMinTapTarget),
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'video quality sheet holds at 360pt, RTL (ar), textScale 1.3 with >=44pt tap targets',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final video = MockVideoBackend(supported: true);
      addTearDown(video.dispose);
      final container = ProviderContainer(
        overrides: [videoBackendProvider.overrideWithValue(video)],
      );
      addTearDown(container.dispose);

      _setViewport(tester, const Size(360, 740));

      await tester.pumpWidget(
        _wrap(
          container: container,
          locale: const Locale('ar'),
          textScale: 1.3,
          child: Consumer(
            builder: (context, ref, _) => Center(
              child: ElevatedButton(
                key: const Key('open_video_quality_sheet_btn'),
                onPressed: () => showVideoQualitySheet(context, ref),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open_video_quality_sheet_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('video_quality_sheet')), findsOneWidget);
      for (final keyName in const [
        'video_quality_option_auto',
        'video_quality_option_low',
        'video_quality_option_standard',
        'video_quality_option_high',
      ]) {
        final option = find.byKey(Key(keyName));
        expect(option, findsOneWidget);
        expect(
          tester.getSize(option).height,
          greaterThanOrEqualTo(kMinTapTarget),
        );
      }
      expect(tester.takeException(), isNull);
    },
  );
}
