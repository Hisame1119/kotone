import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/l10n/generated/app_localizations.dart';

void main() {
  testWidgets(
    'material_ui の MaterialApp.router で各 GlobalLocalizations と AppLocalizations が互換動作する',
    (tester) async {
      Future<void> pumpForLocale(Locale locale) async {
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) {
                final l10n = AppLocalizations.of(context);
                final matL10n = MaterialLocalizations.of(context);
                return Scaffold(
                  appBar: AppBar(title: Text(l10n.navHome)),
                  body: Column(
                    children: [
                      Text(l10n.navSearch),
                      Text(l10n.navLibrary),
                      Text(matL10n.okButtonLabel, key: const Key('mat_ok')),
                      const TextField(),
                    ],
                  ),
                );
              },
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          MaterialApp.router(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            routerConfig: router,
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpForLocale(const Locale('ja'));
      expect(find.text('ホーム'), findsOneWidget);
      expect(find.text('検索'), findsOneWidget);
      expect(find.text('ライブラリ'), findsOneWidget);
      expect(find.byKey(const Key('mat_ok')), findsOneWidget);

      await pumpForLocale(const Locale('en'));
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('Library'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
    },
  );
}
