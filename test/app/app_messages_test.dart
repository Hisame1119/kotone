import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/app/app_messages.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';
import 'package:material_ui/material_ui.dart';

Widget _buildTestApp({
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
  tearDown(() {
    AppGlass.debugOverrideLiquidGlass = null;
  });

  group('Theme semantic tokens and snackBarTheme (A1)', () {
    test(
      'defines distinct semantic tokens for dark/light and Liquid Glass',
      () {
        for (final liquid in [false, true]) {
          AppGlass.debugOverrideLiquidGlass = liquid;
          for (final isDark in [true, false]) {
            final theme = isDark ? buildYtmDarkTheme() : buildYtmLightTheme();
            final surface = theme.extension<KotoneSurfaceTheme>()!;

            expect(surface.infoColor, isNot(surface.errorColor));
            expect(surface.successColor, isNot(surface.warningColor));
            expect(surface.destructiveBg, isNot(surface.accent));
            expect(surface.onDestructive, Colors.white);

            if (liquid) {
              expect(surface.messageSurfaceBg.a, lessThan(1.0));
            } else {
              expect(surface.messageSurfaceBg.a, 1.0);
            }

            final snackTheme = theme.snackBarTheme;
            expect(snackTheme.behavior, SnackBarBehavior.floating);
            expect(snackTheme.backgroundColor, surface.messageSurfaceBg);
            expect(snackTheme.actionTextColor, surface.accent);
            expect(snackTheme.shape, isA<RoundedRectangleBorder>());
            final shape = snackTheme.shape! as RoundedRectangleBorder;
            expect(shape.side.color, surface.messageSurfaceBorder);
          }
        }
      },
    );

    test('copyWith and lerp preserve and interpolate semantic tokens', () {
      final dark = KotoneSurfaceTheme.dark(AppAccentColorOption.defaultOption);
      final light = KotoneSurfaceTheme.light(
        AppAccentColorOption.defaultOption,
      );
      final copied = dark.copyWith(
        infoColor: const Color(0xFF112233),
        destructiveBg: const Color(0xFF445566),
      );
      expect(copied.infoColor, const Color(0xFF112233));
      expect(copied.destructiveBg, const Color(0xFF445566));
      expect(copied.errorColor, dark.errorColor);

      final mid = dark.lerp(light, 0.5);
      expect(mid.infoColor, Color.lerp(dark.infoColor, light.infoColor, 0.5));
      expect(
        mid.messageSurfaceBg,
        Color.lerp(dark.messageSurfaceBg, light.messageSurfaceBg, 0.5),
      );
    });
  });

  group('No direct showSnackBar outside app_messages.dart (A2)', () {
    test('only lib/app/app_messages.dart calls showSnackBar(', () {
      final libDir = Directory('lib');
      final hits = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        final content = entity.readAsStringSync();
        if (content.contains('showSnackBar(')) {
          hits.add(normalized);
        }
      }
      expect(hits, equals(['lib/app/app_messages.dart']));
    });
  });

  group('showAppMessage & AppMessagePresenter behavior (A3)', () {
    testWidgets('renders severity icon, color, and default durations', (
      tester,
    ) async {
      final expectedDurations = <AppMessageSeverity, Duration>{
        AppMessageSeverity.info: const Duration(seconds: 3),
        AppMessageSeverity.success: const Duration(seconds: 3),
        AppMessageSeverity.warning: const Duration(seconds: 4),
        AppMessageSeverity.error: const Duration(seconds: 5),
      };

      await tester.pumpWidget(
        _buildTestApp(
          child: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  for (final severity in AppMessageSeverity.values)
                    TextButton(
                      key: Key('btn_${severity.name}'),
                      onPressed: () => showAppMessage(
                        context,
                        'Msg ${severity.name}',
                        severity: severity,
                        snackBarKey: Key('sb_${severity.name}'),
                      ),
                      child: Text(severity.name),
                    ),
                ],
              ),
            ),
          ),
        ),
      );

      final surface = buildYtmDarkTheme().extension<KotoneSurfaceTheme>()!;

      for (final severity in AppMessageSeverity.values) {
        await tester.tap(find.byKey(Key('btn_${severity.name}')));
        await tester.pumpAndSettle();

        final sbFinder = find.byKey(Key('sb_${severity.name}'));
        expect(sbFinder, findsOneWidget);
        final snackBar = tester.widget<SnackBar>(sbFinder);
        expect(snackBar.duration, expectedDurations[severity]);
        expect(snackBar.behavior, SnackBarBehavior.floating);
        expect(snackBar.dismissDirection, DismissDirection.horizontal);

        final iconFinder = find.descendant(
          of: sbFinder,
          matching: find.byIcon(severity.icon),
        );
        expect(iconFinder, findsOneWidget);
        final icon = tester.widget<Icon>(iconFinder);
        expect(icon.color, severity.colorOf(surface));
      }
    });

    testWidgets('enforces minimum 5s duration when action is present', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        _buildTestApp(
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppMessage(
                  context,
                  'Hidden lyrics',
                  severity: AppMessageSeverity.info,
                  actionLabel: 'Undo',
                  onAction: () => tapped = true,
                  snackBarKey: const Key('sb_action'),
                ),
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final snackBar = tester.widget<SnackBar>(
        find.byKey(const Key('sb_action')),
      );
      expect(snackBar.duration, kAppMessageMinActionDuration);

      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets(
      'replaces current SnackBar safely and closeAppMessageController is a no-op on replaced controller',
      (tester) async {
        ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? firstCtrl;
        await tester.pumpWidget(
          _buildTestApp(
            child: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextButton(
                      onPressed: () {
                        firstCtrl = showAppMessage(
                          context,
                          'Loading...',
                          duration: const Duration(seconds: 20),
                          snackBarKey: const Key('sb_first'),
                        );
                      },
                      child: const Text('First'),
                    ),
                    TextButton(
                      onPressed: () {
                        showAppMessage(
                          context,
                          'Completed',
                          severity: AppMessageSeverity.success,
                          snackBarKey: const Key('sb_second'),
                        );
                      },
                      child: const Text('Second'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('First'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sb_first')), findsOneWidget);

        await tester.tap(find.text('Second'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sb_first')), findsNothing);
        expect(find.byKey(const Key('sb_second')), findsOneWidget);

        // Closing the already-replaced controller must not throw or close the new SnackBar.
        expect(() => closeAppMessageController(firstCtrl), returnsNormally);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sb_second')), findsOneWidget);
      },
    );

    testWidgets('replaceCurrent: false queues instead of hiding current', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () => showAppMessage(
                      context,
                      'Queued first',
                      duration: const Duration(seconds: 10),
                      snackBarKey: const Key('sb_q1'),
                    ),
                    child: const Text('Q1'),
                  ),
                  TextButton(
                    onPressed: () => showAppMessage(
                      context,
                      'Queued second',
                      replaceCurrent: false,
                      snackBarKey: const Key('sb_q2'),
                    ),
                    child: const Text('Q2'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Q1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Q2'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('sb_q1')), findsOneWidget);
      expect(find.byKey(const Key('sb_q2')), findsNothing);
    });

    testWidgets('disposed AppMessagePresenter safely no-ops and returns null', (
      tester,
    ) async {
      AppMessagePresenter? captured;
      await tester.pumpWidget(
        _buildTestApp(
          child: Scaffold(
            body: Builder(
              builder: (context) {
                captured = AppMessagePresenter.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(captured, isNotNull);

      // Unmount the ScaffoldMessenger tree completely.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(captured!.show('After dispose'), isNull);
      expect(() => captured!.hideCurrent(), returnsNormally);
      expect(AppMessagePresenter.fromMessenger(null).show('Null'), isNull);
    });

    testWidgets('AppMessageInsets propagates and resets floating margins', (
      tester,
    ) async {
      final mainTabMargin = appMainTabMessageMargin(
        hasTrack: true,
        navCollapsed: false,
      );
      final subRouteMargin = appSubRouteMessageMargin(hasTrack: true);

      await tester.pumpWidget(
        _buildTestApp(
          child: Scaffold(
            body: Column(
              children: [
                AppMessageInsets(
                  margin: mainTabMargin,
                  child: Column(
                    children: [
                      Builder(
                        builder: (context) => TextButton(
                          key: const Key('btn_main'),
                          onPressed: () => showAppMessage(
                            context,
                            'Main tab',
                            snackBarKey: const Key('sb_main'),
                          ),
                          child: const Text('Main'),
                        ),
                      ),
                      AppMessageInsets(
                        margin: kDefaultAppMessageMargin,
                        child: Builder(
                          builder: (context) => TextButton(
                            key: const Key('btn_reset'),
                            onPressed: () => showAppMessage(
                              context,
                              'Player reset',
                              snackBarKey: const Key('sb_reset'),
                            ),
                            child: const Text('Reset'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                AppMessageInsets(
                  margin: subRouteMargin,
                  child: Builder(
                    builder: (context) => TextButton(
                      key: const Key('btn_sub'),
                      onPressed: () => showAppMessage(
                        context,
                        'Sub route',
                        snackBarKey: const Key('sb_sub'),
                      ),
                      child: const Text('Sub'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('btn_main')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SnackBar>(find.byKey(const Key('sb_main'))).margin,
        mainTabMargin,
      );

      await tester.tap(find.byKey(const Key('btn_reset')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SnackBar>(find.byKey(const Key('sb_reset'))).margin,
        kDefaultAppMessageMargin,
      );

      await tester.tap(find.byKey(const Key('btn_sub')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SnackBar>(find.byKey(const Key('sb_sub'))).margin,
        subRouteMargin,
      );
    });
  });

  group('localizeUserError', () {
    testWidgets('converts known and unknown errors without leaking raw text', (
      tester,
    ) async {
      late AppLocalizations l10n;
      await tester.pumpWidget(
        _buildTestApp(
          child: Builder(
            builder: (context) {
              l10n = context.l10n;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(
        localizeUserError(
          l10n,
          const AppMessageException(AppMessage(AppMessageKind.rateLimited)),
        ),
        l10n.errorRateLimited,
      );

      final req = RequestOptions(path: '/test');
      expect(
        localizeUserError(
          l10n,
          DioException(
            requestOptions: req,
            type: DioExceptionType.connectionTimeout,
          ),
        ),
        l10n.errorNetwork,
      );
      expect(
        localizeUserError(
          l10n,
          DioException(
            requestOptions: req,
            type: DioExceptionType.badResponse,
            response: Response(requestOptions: req, statusCode: 429),
          ),
        ),
        l10n.errorRateLimited,
      );

      final generic = localizeUserError(
        l10n,
        StateError('secret-raw-stack-message'),
      );
      expect(generic, l10n.errorCommunication);
      expect(generic, isNot(contains('secret-raw-stack-message')));
      expect(generic, isNot(contains('StateError')));
    });
  });

  group('Layout & accessibility constraints (A7)', () {
    Future<void> verifySnackBarLayout(
      WidgetTester tester, {
      required Size size,
      required Locale locale,
      required double textScale,
      required bool isDark,
      required bool liquidGlass,
    }) async {
      AppGlass.debugOverrideLiquidGlass = liquidGlass;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestApp(
          locale: locale,
          textScale: textScale,
          theme: isDark ? buildYtmDarkTheme() : buildYtmLightTheme(),
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppMessage(
                  context,
                  'A moderately long notification message that should wrap gracefully across narrow screens without overflowing.',
                  severity: AppMessageSeverity.warning,
                  actionLabel: 'Undo',
                  onAction: () {},
                  snackBarKey: const Key('sb_layout'),
                ),
                child: const Text('Show'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sb_layout')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    testWidgets('360pt narrow width + 1.3x text scale (dark, Liquid Glass)', (
      tester,
    ) async {
      await verifySnackBarLayout(
        tester,
        size: const Size(360, 720),
        locale: const Locale('ja'),
        textScale: 1.3,
        isDark: true,
        liquidGlass: true,
      );
    });

    testWidgets('RTL Arabic locale (360pt, light, non-Liquid Glass)', (
      tester,
    ) async {
      await verifySnackBarLayout(
        tester,
        size: const Size(360, 720),
        locale: const Locale('ar'),
        textScale: 1.3,
        isDark: false,
        liquidGlass: false,
      );
    });

    testWidgets('Landscape 915x412 (dark, 1.3x text scale)', (tester) async {
      await verifySnackBarLayout(
        tester,
        size: const Size(915, 412),
        locale: const Locale('en'),
        textScale: 1.3,
        isDark: true,
        liquidGlass: true,
      );
    });
  });
}
