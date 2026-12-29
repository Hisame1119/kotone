import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_hidden_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _station = YtmTrack(
  videoId: 'st',
  title: 'A station with quite a long name for a narrow phone',
  artist: 'A channel with a long name too',
  liveKind: YtmLiveKind.station,
);

void main() {
  for (final (size, locale) in const [
    (Size(360, 640), Locale('en')),
    (Size(360, 640), Locale('ar')),
    (Size(915, 412), Locale('de')),
  ]) {
    testWidgets('#295: hidden stations can be brought back '
        '(${locale.languageCode}, ${size.width.toInt()})', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        StationHiddenStore.storageKey: [jsonEncode(_station.toJson())],
      });
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildYtmDarkTheme(),
            locale: locale,
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const Scaffold(body: HiddenStationsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final restore = find.byKey(const ValueKey('hidden_station_restore_st'));
      expect(
        tester.getSize(restore).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(restore, findsNothing);
      expect(
        find.byKey(const Key('settings_hidden_stations_empty_text')),
        findsOneWidget,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(StationHiddenStore.storageKey), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
