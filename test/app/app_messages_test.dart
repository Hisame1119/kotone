import 'dart:io';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_messages.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/queue_mini_bar.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_artist_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';
import 'package:ytm_lyrics_ios/l10n/app_message_l10n.dart';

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
        miniPlayerCount: 1,
        navCollapsed: false,
      );
      final subRouteMargin = appSubRouteMessageMargin(miniPlayerCount: 1);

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

    test('appSubRouteMessageMargin reserves space for collapsible sub-route nav with and without a track', () {
      expect(
        appSubRouteMessageMargin(miniPlayerCount: 0),
        const EdgeInsets.fromLTRB(16, 0, 16, 96),
      );
      expect(
        appSubRouteMessageMargin(miniPlayerCount: 1),
        const EdgeInsets.fromLTRB(16, 0, 16, 96),
      );
      expect(
        appSubRouteMessageMargin(miniPlayerCount: 1, navCollapsed: false),
        const EdgeInsets.fromLTRB(16, 0, 16, 176),
      );
      expect(
        appSubRouteMessageMargin(miniPlayerCount: 0, navCollapsed: false),
        const EdgeInsets.fromLTRB(16, 0, 16, 96),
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

  group('showAppConfirmDialog (A4 & A7)', () {
    testWidgets(
      'inherits dialogTheme, enforces button order, destructive tokens, and 44pt targets',
      (tester) async {
        bool? result;
        await tester.pumpWidget(
          _buildTestApp(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showAppConfirmDialog(
                      context,
                      title: 'Delete playlist?',
                      message: 'This action cannot be undone.',
                      confirmLabel: 'Delete',
                      destructive: true,
                      confirmButtonKey: const Key('confirm_delete_btn'),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
        expect(dialog.backgroundColor, isNull);
        expect(dialog.actions!.length, 2);
        expect(dialog.actions![0], isA<TextButton>());
        expect(dialog.actions![1], isA<FilledButton>());

        final cancelRect = tester.getRect(find.byType(TextButton).last);
        final confirmFinder = find.byKey(const Key('confirm_delete_btn'));
        final confirmRect = tester.getRect(confirmFinder);
        expect(cancelRect.width, greaterThanOrEqualTo(44.0));
        expect(cancelRect.height, greaterThanOrEqualTo(44.0));
        expect(confirmRect.width, greaterThanOrEqualTo(44.0));
        expect(confirmRect.height, greaterThanOrEqualTo(44.0));

        final surface = buildYtmDarkTheme().extension<KotoneSurfaceTheme>()!;
        final confirmBtn = tester.widget<FilledButton>(confirmFinder);
        expect(
          confirmBtn.style?.backgroundColor?.resolve({}),
          surface.destructiveBg,
        );
        expect(
          confirmBtn.style?.foregroundColor?.resolve({}),
          surface.onDestructive,
        );

        await tester.tap(confirmFinder);
        await tester.pumpAndSettle();
        expect(result, isTrue);
      },
    );

    testWidgets(
      'returns false on cancel and renders cleanly on 915x412 & RTL',
      (tester) async {
        for (final scenario in [
          (
            size: const Size(360, 720),
            locale: const Locale('ja'),
            isDark: true,
          ),
          (
            size: const Size(360, 720),
            locale: const Locale('ar'),
            isDark: false,
          ),
          (
            size: const Size(915, 412),
            locale: const Locale('en'),
            isDark: true,
          ),
        ]) {
          tester.view.physicalSize = scenario.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          bool? result;
          await tester.pumpWidget(
            _buildTestApp(
              locale: scenario.locale,
              textScale: 1.3,
              theme: scenario.isDark
                  ? buildYtmDarkTheme()
                  : buildYtmLightTheme(),
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      result = await showAppConfirmDialog(
                        context,
                        title: 'Confirm action',
                        message: 'Detailed confirmation body that wraps cleanly across narrow and landscape viewports.',
                        confirmLabel: 'Confirm',
                        cancelLabel: 'Cancel',
                      );
                    },
                    child: const Text('Ask'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Ask'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(result, isFalse);
        }
      },
    );
  });

  group('AppErrorState & AppInlineMessageBanner (A5 & A7)', () {
    testWidgets('AppErrorState renders semantic error color and 44pt retry', (
      tester,
    ) async {
      var retried = false;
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
      ]) {
        AppGlass.debugOverrideLiquidGlass = scenario.liquid;
        tester.view.physicalSize = scenario.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final theme = scenario.isDark
            ? buildYtmDarkTheme()
            : buildYtmLightTheme();
        final surface = theme.extension<KotoneSurfaceTheme>()!;

        await tester.pumpWidget(
          _buildTestApp(
            locale: scenario.locale,
            textScale: 1.3,
            theme: theme,
            child: Scaffold(
              body: AppErrorState(
                message: 'Could not load content',
                detail: 'Please check your connection and try again.',
                retryButtonKey: const Key('err_retry_btn'),
                onRetry: () => retried = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final icon = tester.widget<Icon>(
          find.byIcon(Icons.error_outline_rounded),
        );
        expect(icon.color, surface.errorColor);

        final retryRect = tester.getRect(
          find.byKey(const Key('err_retry_btn')),
        );
        expect(retryRect.width, greaterThanOrEqualTo(44.0));
        expect(retryRect.height, greaterThanOrEqualTo(44.0));
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.byKey(const Key('err_retry_btn')));
      await tester.pump();
      expect(retried, isTrue);
    });

    testWidgets(
      'AppInlineMessageBanner renders 4 severities, trailing action, and onLongPress',
      (tester) async {
        var longPressed = false;
        var trailingTapped = false;
        tester.view.physicalSize = const Size(915, 412);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final theme = buildYtmDarkTheme();
        final surface = theme.extension<KotoneSurfaceTheme>()!;

        await tester.pumpWidget(
          _buildTestApp(
            textScale: 1.3,
            theme: theme,
            child: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final severity in AppMessageSeverity.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppInlineMessageBanner(
                        key: Key('banner_${severity.name}'),
                        severity: severity,
                        message:
                            'Inline ${severity.name} message with enough text to test wrapping cleanly.',
                        onLongPress: severity == AppMessageSeverity.error
                            ? () => longPressed = true
                            : null,
                        trailing: severity == AppMessageSeverity.error
                            ? IconButton(
                                key: const Key('banner_retry'),
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                onPressed: () => trailingTapped = true,
                                icon: const Icon(Icons.refresh_rounded),
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        for (final severity in AppMessageSeverity.values) {
          final icon = tester.widget<Icon>(
            find.descendant(
              of: find.byKey(Key('banner_${severity.name}')),
              matching: find.byIcon(severity.icon),
            ),
          );
          expect(icon.color, severity.colorOf(surface));
        }

        await tester.longPress(find.byKey(const Key('banner_error')));
        await tester.pump();
        expect(longPressed, isTrue);

        await tester.tap(find.byKey(const Key('banner_retry')));
        await tester.pump();
        expect(trailingTapped, isTrue);
      },
    );
  });

  group('Raw exception elimination & dialog hygiene guards (A4 & A5)', () {
    test(
      'no AppMessage(..., detail:) calls remain outside app_message.dart',
      () {
        final libDir = Directory('lib');
        final hits = <String>[];
        final pattern = RegExp(r'AppMessage\([^)]*detail\s*:', dotAll: true);
        for (final entity in libDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final normalized = entity.path.replaceAll('\\', '/');
          if (normalized == 'lib/core/app_message.dart') continue;
          final content = entity.readAsStringSync();
          if (pattern.hasMatch(content)) {
            hits.add(normalized);
          }
        }
        expect(hits, isEmpty);
      },
    );

    test('no user-facing AlertDialog specifies a hardcoded backgroundColor outside playground', () {
      final libDir = Directory('lib');
      final hits = <String>[];
      final pattern = RegExp(
        r'AlertDialog\((?:(?![\n\r]\s*\)).)*?backgroundColor\s*:',
        dotAll: true,
      );
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        if (normalized.endsWith('lyrics_playground_screen.dart')) continue;
        final content = entity.readAsStringSync();
        if (pattern.hasMatch(content)) {
          hits.add(normalized);
        }
      }
      expect(hits, isEmpty);
    });

    testWidgets(
      'settingsBackupSaveRolledBack resolves safely when detail is omitted',
      (tester) async {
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

        final resolved = l10n.resolveAppMessage(
          const AppMessage(AppMessageKind.settingsBackupSaveRolledBack),
        );
        expect(resolved, contains(l10n.errorCommunication));
      },
    );
  });

  group('Representative migrated screens & player banner (A5 & A6)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets(
      'HomeScreen shows AppErrorState and hides raw exception string',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              ytmHomeShelvesProvider.overrideWith(
                _FailingHomeShelvesNotifier.new,
              ),
            ],
            child: _buildTestApp(child: const HomeScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('home_error')), findsOneWidget);
        expect(find.byType(AppErrorState), findsOneWidget);
        expect(find.textContaining('raw-home-secret'), findsNothing);
        expect(find.textContaining('StateError'), findsNothing);
      },
    );

    testWidgets(
      'YtmArtistScreen failure renders AppErrorState with artist_retry_btn',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              ytmInnerTubeClientProvider.overrideWithValue(
                _FailingArtistYtmClient(),
              ),
            ],
            child: _buildTestApp(
              child: const YtmArtistScreen(
                args: YtmArtistRouteArgs(
                  browseId: 'UC_fail_artist',
                  name: 'Test Artist',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppErrorState), findsOneWidget);
        expect(find.byKey(const Key('artist_retry_btn')), findsOneWidget);
      },
    );

    testWidgets(
      'Main player error overlay supports long-press & semantics copy, has no refresh icon, and stays floating glass (A2, A6)',
      (tester) async {
        String? copiedText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<dynamic, dynamic>;
                copiedText = args['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final semanticsHandle = tester.ensureSemantics();
        try {
          final fakeController = _ErrorPlayerController();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                onlineCheckerProvider.overrideWithValue(() async => true),
                playerControllerProvider.overrideWith(() => fakeController),
              ],
              child: _buildTestApp(child: const FullScreenPlayerScreen()),
            ),
          );
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          final overlayFinder = find.byKey(const Key('player_error_overlay'));
          expect(overlayFinder, findsOneWidget);

          // No refresh icon inside the error overlay (recovery is via play button).
          expect(
            find.descendant(
              of: overlayFinder,
              matching: find.byIcon(Icons.refresh_rounded),
            ),
            findsNothing,
          );

          // Uses floating glass variant.
          final banner = tester.widget<AppInlineMessageBanner>(
            find.descendant(
              of: overlayFinder,
              matching: find.byType(AppInlineMessageBanner),
            ),
          );
          expect(banner.variant, AppGlassMessageVariant.floating);

          // Semantics exposes liveRegion and longPress action.
          final semanticsNode = tester.getSemantics(overlayFinder);
          expect(semanticsNode.flagsCollection.isLiveRegion, isTrue);
          expect(
            semanticsNode.getSemanticsData().hasAction(
              SemanticsAction.longPress,
            ),
            isTrue,
          );

          // Long press copies diagnostic logs and displays a unified success SnackBar.
          await tester.longPress(overlayFinder);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(copiedText, isNotNull);
          expect(find.byType(SnackBar), findsOneWidget);

          // Semantics long-press action also copies diagnostic logs.
          copiedText = null;
          tester.semantics.longPress(
            find.semantics.byLabel(semanticsNode.label),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(copiedText, isNotNull);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
  });

  group('Main player error top overlay (A1, A2, A3, A5, A6, A7)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('top offset clears top bar (52pt) and full mini bar (72pt)', () {
      expect(playerErrorOverlayTopOffset(24, 0.0), 24 + 60);
      expect(playerErrorOverlayTopOffset(24, 0.5), 24 + 60);
      expect(
        playerErrorOverlayTopOffset(24, 0.8),
        greaterThanOrEqualTo(24 + QueueMiniBar.height),
      );
      expect(playerErrorOverlayTopOffset(24, 1.0), 24 + 80);
    });

    testWidgets(
      'narrow layout does not move artwork/meta/seekbar/play and prevents button-row & seekbar overlap (A1)',
      (tester) async {
        // Test both compact Android narrow height (360x640) and standard portrait (390x844).
        for (final size in const [Size(360, 640), Size(390, 844)]) {
          await tester.pumpWidget(const SizedBox.shrink());
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final controller = _MutableErrorPlayerController();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                onlineCheckerProvider.overrideWithValue(() async => true),
                playerControllerProvider.overrideWith(() => controller),
              ],
              child: _buildTestApp(child: const FullScreenPlayerScreen()),
            ),
          );
          await tester.pumpAndSettle();

          final artBefore = tester.getRect(
            find.byKey(const ValueKey('mobile_stage_artwork')),
          );
          final metaBefore = tester.getRect(
            find.byKey(const ValueKey('mobile_stage_meta')),
          );
          final seekBefore = tester.getRect(
            find.byKey(const ValueKey('mobile_stage_seekbar')),
          );
          final playBefore = tester.getRect(
            find.byKey(const Key('player_play_pause_semantics')),
          );
          final lyricsBtnBefore = tester.getRect(
            find.byKey(const Key('player_lyrics_toggle_btn')),
          );

          // Trigger stream error -> overlay slides in from above the top edge to below top bar.
          controller.setError(
            const AppMessage(AppMessageKind.streamUnavailable),
          );
          await tester.pump();
          await tester.pump();
          final overlayFinder = find.byKey(const Key('player_error_overlay'));
          expect(overlayFinder, findsOneWidget);
          expect(tester.getRect(overlayFinder).top, lessThan(0.0));

          await tester.pump(const Duration(milliseconds: 300));
          final overlayRect = tester.getRect(overlayFinder);
          expect(overlayRect.top, closeTo(60.0, 1.0));

          // Layout must be completely unchanged while error is shown.
          expect(
            tester.getRect(find.byKey(const ValueKey('mobile_stage_artwork'))),
            artBefore,
          );
          expect(
            tester.getRect(find.byKey(const ValueKey('mobile_stage_meta'))),
            metaBefore,
          );
          expect(
            tester.getRect(find.byKey(const ValueKey('mobile_stage_seekbar'))),
            seekBefore,
          );
          expect(
            tester.getRect(
              find.byKey(const Key('player_play_pause_semantics')),
            ),
            playBefore,
          );

          // Narrow Android regression check: lyrics/queue button row must not overlap seekbar.
          final lyricsBtnDuring = tester.getRect(
            find.byKey(const Key('player_lyrics_toggle_btn')),
          );
          expect(lyricsBtnDuring, lyricsBtnBefore);
          expect(
            lyricsBtnDuring.overlaps(seekBefore),
            isFalse,
            reason:
                'Narrow $size: lyrics/queue button row must not overlap seekbar while error is shown',
          );
          expect(metaBefore.bottom, lessThanOrEqualTo(seekBefore.top + 1.0));

          // After 5s + exit animation, overlay unmounts and layout stays unchanged.
          await tester.pump(const Duration(seconds: 5));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(overlayFinder, findsNothing);
          expect(
            tester.getRect(find.byKey(const ValueKey('mobile_stage_artwork'))),
            artBefore,
          );
          expect(
            tester.getRect(find.byKey(const ValueKey('mobile_stage_meta'))),
            metaBefore,
          );
          expect(
            tester.getRect(
              find.byKey(const Key('player_play_pause_semantics')),
            ),
            playBefore,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'state machine counts visible time only, pauses when hidden, never re-shows dismissed error, and passes touches around card (A2, A3)',
      (tester) async {
        const size = Size(390, 844);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = _MutableErrorPlayerController();
        final overlayProgress = ValueNotifier<double>(0.0);
        addTearDown(overlayProgress.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              playerControllerProvider.overrideWith(() => controller),
            ],
            child: _buildTestApp(
              child: ValueListenableBuilder<double>(
                valueListenable: overlayProgress,
                builder: (_, progress, _) =>
                    FullScreenPlayerScreen(overlayProgress: progress),
              ),
            ),
          ),
        );
        await tester.pump();

        // 1. Error arrives while player is collapsed (overlayProgress = 0): stays hidden, timer does not tick.
        controller.setError(const AppMessage(AppMessageKind.streamUnavailable));
        await tester.pump();
        await tester.pump(const Duration(seconds: 10));
        expect(find.byKey(const Key('player_error_overlay')), findsNothing);

        // 2. Open player -> error appears and starts 5s countdown from full 5s.
        overlayProgress.value = 1.0;
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final overlayFinder = find.byKey(const Key('player_error_overlay'));
        expect(overlayFinder, findsOneWidget);

        // Top bar and play button remain interactive while overlay is shown.
        await tester.tap(find.byKey(const Key('player_play_pause_semantics')));
        await tester.pump();
        expect(controller.toggleCount, 1);

        // Tapping top-bar more button succeeds (not blocked by overlay) and covering route pauses timer.
        await tester.tap(find.byKey(const Key('player_more_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(seconds: 6));
        Navigator.of(tester.element(find.byType(FullScreenPlayerScreen))).pop();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(overlayFinder, findsOneWidget);

        // 3. Advance 2s -> collapse player -> timer pauses (~2.7s left) & overlay unmounts.
        await tester.pump(const Duration(seconds: 2));
        overlayProgress.value = 0.0;
        await tester.pump();
        await tester.pump(const Duration(seconds: 8));
        expect(overlayFinder, findsNothing);

        // 4. Reopen player -> resumes with remaining time (still visible at +1.5s, gone after +2s).
        overlayProgress.value = 1.0;
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(overlayFinder, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 1500));
        expect(overlayFinder, findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(overlayFinder, findsNothing);

        // 5. Collapse and reopen with the same dismissed error -> does NOT re-show.
        overlayProgress.value = 0.0;
        await tester.pump();
        overlayProgress.value = 1.0;
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(overlayFinder, findsNothing);

        // 6. Clearing error then re-emitting same error shows it again; clearing immediately hides it.
        controller.setError(null);
        await tester.pump();
        controller.setError(const AppMessage(AppMessageKind.streamUnavailable));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(overlayFinder, findsOneWidget);

        controller.setError(null);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(overlayFinder, findsNothing);
      },
    );

    testWidgets(
      'swipe-up dismisses overlay without moving drawer, coexists with bottom lyrics notice, and clears full mini bar (A1, A5, A6, A7)',
      (tester) async {
        const size = Size(390, 844);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = _MutableErrorPlayerController();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              playerControllerProvider.overrideWith(() => controller),
            ],
            child: _buildTestApp(child: const FullScreenPlayerScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Open lyrics sheet to full expansion (song mode opens full).
        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        await tester.pumpAndSettle();

        final miniBarFinder = find.byKey(const Key('queue_full_mini_bar'));
        expect(miniBarFinder, findsOneWidget);
        final miniBarRect = tester.getRect(miniBarFinder);

        // Show stream error while lyrics sheet is full-expanded.
        controller.setError(const AppMessage(AppMessageKind.streamUnavailable));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final overlayFinder = find.byKey(const Key('player_error_overlay'));
        expect(overlayFinder, findsOneWidget);
        final overlayRect = tester.getRect(overlayFinder);
        expect(overlayRect.top, greaterThanOrEqualTo(miniBarRect.bottom));
        expect(overlayRect.overlaps(miniBarRect), isFalse);

        // Show a bottom notification simultaneously (e.g., downvote explanation) -> coexists without overlap.
        final playerContext = tester.element(
          find.byType(FullScreenPlayerScreen),
        );
        showAppMessage(
          playerContext,
          'Lyrics downvote explanation',
          snackBarKey: const Key('sb_lyrics_coexist'),
        );
        await tester.pumpAndSettle();
        final noticeGlass = find.descendant(
          of: find.byKey(const Key('sb_lyrics_coexist')),
          matching: find.byType(AppGlassMessageSurface),
        );
        expect(noticeGlass, findsOneWidget);
        final noticeRect = tester.getRect(noticeGlass);
        expect(overlayRect.overlaps(noticeRect), isFalse);
        expect(overlayRect.bottom, lessThan(noticeRect.top));

        // Swipe up on the error overlay dismisses it while keeping the lyrics sheet open.
        await tester.drag(overlayFinder, const Offset(0, -80));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(overlayFinder, findsNothing);
        expect(miniBarFinder, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'wide & hinged layout keeps artwork static, clears mini bar, centers in left pane, and passes RTL + 1.3x + 915x412 (A1, A7)',
      (tester) async {
        // 1. Portrait 360x720 + RTL Arabic + 1.3x text scale: no overflow.
        const narrowRtl = Size(360, 720);
        tester.view.physicalSize = narrowRtl;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final rtlController = _MutableErrorPlayerController();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              playerControllerProvider.overrideWith(() => rtlController),
            ],
            child: _buildTestApp(
              locale: const Locale('ar'),
              textScale: 1.3,
              child: const FullScreenPlayerScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        rtlController.setError(
          const AppMessage(AppMessageKind.streamUnavailable),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final overlayFinder = find.byKey(const Key('player_error_overlay'));
        expect(overlayFinder, findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Wide landscape 915x412 + RTL Arabic: no overflow, static layout, width <= 440.
        await tester.pumpWidget(const SizedBox.shrink());
        const landscape = Size(915, 412);
        tester.view.physicalSize = landscape;
        final controller = _MutableErrorPlayerController();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              playerControllerProvider.overrideWith(() => controller),
            ],
            child: _buildTestApp(
              locale: const Locale('ar'),
              child: const FullScreenPlayerScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final playBefore = tester.getRect(
          find.byKey(const Key('player_play_pause_semantics')),
        );
        controller.setError(const AppMessage(AppMessageKind.streamUnavailable));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(overlayFinder, findsOneWidget);
        final overlayRect = tester.getRect(overlayFinder);
        expect(overlayRect.width, lessThanOrEqualTo(440.0 + 0.5));
        expect(
          tester.getRect(find.byKey(const Key('player_play_pause_semantics'))),
          playBefore,
        );
        expect(tester.takeException(), isNull);

        // 3. Foldable hinge (1000x800, vertical hinge at x=490..510): overlay stays in left pane even when full-expanded.
        await tester.pumpWidget(const SizedBox.shrink());
        const foldable = Size(1000, 800);
        tester.view.physicalSize = foldable;
        const hingeFeature = DisplayFeature(
          bounds: Rect.fromLTWH(490, 0, 20, 800),
          type: DisplayFeatureType.hinge,
          state: DisplayFeatureState.postureFlat,
        );
        final hingeController = _MutableErrorPlayerController();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              onlineCheckerProvider.overrideWithValue(() async => true),
              playerControllerProvider.overrideWith(() => hingeController),
            ],
            child: MediaQuery(
              data: const MediaQueryData(
                size: foldable,
                displayFeatures: [hingeFeature],
              ),
              child: MaterialApp(
                localizationsDelegates: kAppLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                theme: buildYtmDarkTheme(),
                home: const FullScreenPlayerScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        hingeController.setError(
          const AppMessage(AppMessageKind.streamUnavailable),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final hingedOverlay = tester.getRect(overlayFinder);
        expect(hingedOverlay.right, lessThanOrEqualTo(490.0));
        expect(hingedOverlay.center.dx, closeTo(245.0, 1.5));

        // Open wide lyrics sheet -> mini bar appears, overlay clears mini bar and stays in left pane.
        await tester.tap(find.byKey(const Key('player_lyrics_toggle_btn')));
        await tester.pumpAndSettle();
        final wideMini = tester.getRect(
          find.byKey(const Key('queue_full_mini_bar')),
        );
        final hingedFullOverlay = tester.getRect(overlayFinder);
        expect(hingedFullOverlay.top, greaterThanOrEqualTo(wideMini.bottom));
        expect(hingedFullOverlay.right, lessThanOrEqualTo(490.0));
        expect(hingedFullOverlay.center.dx, closeTo(245.0, 1.5));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Glass message unification & slide-up (A4, A5, A7)', () {
    BoxDecoration surfaceDecorationOf(WidgetTester tester, Finder root) {
      final clipRRect = find.descendant(
        of: root,
        matching: find.byType(ClipRRect),
      );
      final decorated = find.descendant(
        of: clipRRect,
        matching: find.byType(DecoratedBox),
      );
      expect(decorated, findsWidgets);
      return tester.widget<DecoratedBox>(decorated.first).decoration
          as BoxDecoration;
    }

    List<Color> surfaceColorsOf(BoxDecoration decoration) {
      if (decoration.gradient case final LinearGradient gradient) {
        return gradient.colors;
      }
      if (decoration.color case final Color color) {
        return [color];
      }
      return const [];
    }

    double averageLuminance(List<Color> colors) {
      return colors.map((c) => c.computeLuminance()).reduce((a, b) => a + b) /
          colors.length;
    }

    testWidgets(
      'Liquid Glass blends tintColor into gradient stops without altering tintColor == null callers',
      (tester) async {
        AppGlass.debugOverrideLiquidGlass = true;
        final darkTheme = buildYtmDarkTheme();
        final lightTheme = buildYtmLightTheme();

        // 1. Existing callers (tintColor == null) keep white sheen stops.
        await tester.pumpWidget(
          _buildTestApp(
            theme: darkTheme,
            child: const Scaffold(
              body: FrostedGlassSurface(
                key: Key('legacy_liquid'),
                borderRadius: BorderRadius.all(Radius.circular(20)),
                child: SizedBox(width: 120, height: 60),
              ),
            ),
          ),
        );
        final legacyDeco = surfaceDecorationOf(
          tester,
          find.byKey(const Key('legacy_liquid')),
        );
        final legacyColors = surfaceColorsOf(legacyDeco);
        expect(legacyColors.length, 3);
        for (final color in legacyColors) {
          expect(color.r, closeTo(1.0, 0.01));
          expect(color.g, closeTo(1.0, 0.01));
          expect(color.b, closeTo(1.0, 0.01));
          expect(color.a, lessThan(0.30));
        }

        // 2. Tinted Liquid Glass error message surface keeps red hue and translucency in dark and light.
        Future<List<Color>> pumpErrorSurface(ThemeData theme) async {
          await tester.pumpWidget(
            _buildTestApp(
              theme: theme,
              child: const Scaffold(
                body: AppGlassMessageSurface(
                  key: Key('tinted_liquid'),
                  severity: AppMessageSeverity.error,
                  child: Text('Error'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final root = find.byKey(const Key('tinted_liquid'));
          final filterFinder = find.descendant(
            of: root,
            matching: find.byType(BackdropFilter),
          );
          expect(filterFinder, findsOneWidget);
          expect(
            tester.widget<BackdropFilter>(filterFinder).filter.toString(),
            contains('ImageFilter.blur(16.0, 16.0'),
          );
          final deco = surfaceDecorationOf(tester, root);
          expect(deco.border, isNotNull);
          return surfaceColorsOf(deco);
        }

        final darkColors = await pumpErrorSurface(darkTheme);
        final lightColors = await pumpErrorSurface(lightTheme);

        for (final color in [...darkColors, ...lightColors]) {
          expect(color.a, lessThan(1.0));
          expect(color.r, greaterThan(color.g));
          expect(color.r, greaterThan(color.b));
        }
        expect(
          averageLuminance(lightColors),
          greaterThan(averageLuminance(darkColors)),
        );
      },
    );

    testWidgets(
      'floating glass matches platform & low-power rules (non-Android blur, Android/low-power solid translucent)',
      (tester) async {
        // Non-Android / non-Liquid Glass (desktop/web path): BackdropFilter present.
        AppGlass.debugOverrideLiquidGlass = false;
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await tester.pumpWidget(
          _buildTestApp(
            theme: buildYtmDarkTheme(),
            child: const Scaffold(
              body: AppGlassMessageSurface(
                key: Key('desktop_error'),
                severity: AppMessageSeverity.error,
                child: Text('Desktop error'),
              ),
            ),
          ),
        );
        final desktopRoot = find.byKey(const Key('desktop_error'));
        expect(
          find.descendant(
            of: desktopRoot,
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        final desktopColors = surfaceColorsOf(
          surfaceDecorationOf(tester, desktopRoot),
        );
        expect(desktopColors, isNotEmpty);
        for (final color in desktopColors) {
          expect(color.a, lessThan(1.0));
          expect(color.r, greaterThan(color.g));
          expect(color.r, greaterThan(color.b));
        }

        // Android native path: no BackdropFilter, readable translucent surface (0.90 dark / 0.94 light).
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        Future<List<Color>> pumpAndroid(ThemeData theme) async {
          await tester.pumpWidget(
            _buildTestApp(
              theme: theme,
              child: const Scaffold(
                body: AppGlassMessageSurface(
                  key: Key('android_error'),
                  severity: AppMessageSeverity.error,
                  child: Text('Android error'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final root = find.byKey(const Key('android_error'));
          expect(
            find.descendant(of: root, matching: find.byType(BackdropFilter)),
            findsNothing,
          );
          return surfaceColorsOf(surfaceDecorationOf(tester, root));
        }

        final androidDark = await pumpAndroid(buildYtmDarkTheme());
        final androidLight = await pumpAndroid(buildYtmLightTheme());
        expect(androidDark.first.a, closeTo(0.90, 0.02));
        expect(androidLight.first.a, closeTo(0.94, 0.02));
        for (final color in [...androidDark, ...androidLight]) {
          expect(color.a, lessThan(1.0));
          expect(color.r, greaterThan(color.g));
          expect(color.r, greaterThan(color.b));
        }
        expect(
          averageLuminance(androidLight),
          greaterThan(averageLuminance(androidDark)),
        );

        // Low-power mode via ProviderScope disables blur even on iOS Liquid Glass.
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        AppGlass.debugOverrideLiquidGlass = true;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [effectiveLowPowerProvider.overrideWith((ref) => true)],
            child: _buildTestApp(
              theme: buildYtmDarkTheme(),
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showAppMessage(
                      context,
                      'Low power error',
                      severity: AppMessageSeverity.error,
                      snackBarKey: const Key('sb_low_power'),
                    ),
                    child: const Text('Show LP'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Show LP'));
        await tester.pumpAndSettle();
        final lpRoot = find.byKey(const Key('sb_low_power'));
        expect(
          find.descendant(of: lpRoot, matching: find.byType(BackdropFilter)),
          findsNothing,
        );
        final lpColors = surfaceColorsOf(surfaceDecorationOf(tester, lpRoot));
        expect(lpColors.first.a, closeTo(0.90, 0.02));
        expect(lpColors.first.a, lessThan(1.0));
      },
    );

    testWidgets(
      'dark source inside light app renders dark glass notification (no theme drift)',
      (tester) async {
        AppGlass.debugOverrideLiquidGlass = false;
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final lightTheme = buildYtmLightTheme();
        final darkTheme = buildYtmDarkTheme();
        final darkSurface = darkTheme.extension<KotoneSurfaceTheme>()!;

        await tester.pumpWidget(
          _buildTestApp(
            theme: lightTheme,
            child: Scaffold(
              body: Theme(
                data: darkTheme,
                child: Builder(
                  builder: (darkContext) => TextButton(
                    onPressed: () => showAppMessage(
                      darkContext,
                      'Dark player notice',
                      severity: AppMessageSeverity.error,
                      snackBarKey: const Key('sb_dark_in_light'),
                    ),
                    child: const Text('Trigger dark'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Trigger dark'));
        await tester.pumpAndSettle();

        final sbFinder = find.byKey(const Key('sb_dark_in_light'));
        final deco = surfaceDecorationOf(tester, sbFinder);
        final colors = surfaceColorsOf(deco);
        expect(
          colors.first,
          AppGlassMessageSurface.resolveTintColor(
            darkSurface,
            AppMessageSeverity.error,
            AppGlassMessageVariant.floating,
          ),
        );
        expect(
          (deco.border! as Border).top.color,
          AppGlassMessageSurface.resolveBorderColor(
            darkSurface,
            AppMessageSeverity.error,
          ),
        );
        final text = tester.widget<Text>(
          find.descendant(
            of: sbFinder,
            matching: find.text('Dark player notice'),
          ),
        );
        expect(text.style?.color, darkSurface.foreground);
      },
    );

    testWidgets(
      'inline banner uses radius 14, no shadow, no blur, and works without ProviderScope',
      (tester) async {
        for (final liquid in [false, true]) {
          AppGlass.debugOverrideLiquidGlass = liquid;
          await tester.pumpWidget(
            _buildTestApp(
              theme: buildYtmDarkTheme(),
              child: const Scaffold(
                body: AppInlineMessageBanner(
                  key: Key('inline_check'),
                  severity: AppMessageSeverity.error,
                  message: 'Inline glass banner',
                ),
              ),
            ),
          );
          final root = find.byKey(const Key('inline_check'));
          expect(
            find.descendant(of: root, matching: find.byType(BackdropFilter)),
            findsNothing,
          );
          final outerGlass = find.descendant(
            of: root,
            matching: find.byType(FrostedGlassSurface),
          );
          final glassWidget = tester.widget<FrostedGlassSurface>(outerGlass);
          expect(glassWidget.borderRadius, BorderRadius.circular(14));
          expect(glassWidget.boxShadow, isEmpty);
          expect(glassWidget.enableBlur, isFalse);
          final colors = surfaceColorsOf(surfaceDecorationOf(tester, root));
          for (final color in colors) {
            expect(color.a, lessThan(1.0));
            expect(color.r, greaterThan(color.g));
          }
        }
      },
    );

    testWidgets(
      'notification slides up from below the bottom screen edge across inset routes and restarts on replacement',
      (tester) async {
        const viewport = Size(390, 800);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final insetCases = <(String, EdgeInsets)>[
          ('default/lyrics 16', kDefaultAppMessageMargin),
          ('sub-route 88', appSubRouteMessageMargin(miniPlayerCount: 1)),
          (
            'main-tab 176',
            appMainTabMessageMargin(miniPlayerCount: 1, navCollapsed: false),
          ),
        ];

        for (final (label, margin) in insetCases) {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(
            _buildTestApp(
              child: Scaffold(
                body: AppMessageInsets(
                  margin: margin,
                  child: Builder(
                    builder: (context) => Column(
                      children: [
                        TextButton(
                          key: Key('show_$label'),
                          onPressed: () => showAppMessage(
                            context,
                            'Slide $label',
                            snackBarKey: Key('sb_$label'),
                          ),
                          child: Text('Show $label'),
                        ),
                        TextButton(
                          key: Key('replace_$label'),
                          onPressed: () => showAppMessage(
                            context,
                            'Replaced $label',
                            severity: AppMessageSeverity.success,
                            snackBarKey: Key('sb_rep_$label'),
                          ),
                          child: Text('Replace $label'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.byKey(Key('show_$label')));
          await tester.pump();

          final sbFinder = find.byKey(Key('sb_$label'));
          expect(sbFinder, findsOneWidget);
          expect(tester.widget<SnackBar>(sbFinder).clipBehavior, Clip.none);
          final glassFinder = find.descendant(
            of: sbFinder,
            matching: find.byType(AppGlassMessageSurface),
          );
          final startRect = tester.getRect(glassFinder);
          expect(
            startRect.top,
            greaterThanOrEqualTo(viewport.height),
            reason: '$label must start below the bottom edge of the screen',
          );

          await tester.pumpAndSettle();
          final restingRect = tester.getRect(glassFinder);
          expect(
            restingRect.bottom,
            closeTo(viewport.height - margin.bottom, 1.5),
            reason: '$label must settle at its configured bottom inset',
          );
          expect(tester.takeException(), isNull);

          // Replacing with a second notification must restart from below the screen edge.
          await tester.tap(find.byKey(Key('replace_$label')));
          await tester.pump();
          final repGlass = find.descendant(
            of: find.byKey(Key('sb_rep_$label')),
            matching: find.byType(AppGlassMessageSurface),
          );
          for (var i = 0; i < 20 && repGlass.evaluate().isEmpty; i++) {
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(repGlass, findsOneWidget);
          final replacedInitialRect = tester.getRect(repGlass);
          expect(
            replacedInitialRect.top,
            greaterThanOrEqualTo(viewport.height),
            reason:
                '$label replacement must slide up from below the bottom screen edge',
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'embedded glass action button meets >= 44pt tap target, dismisses on tap, and supports swipe + reduced motion',
      (tester) async {
        var actionCount = 0;
        await tester.pumpWidget(
          _buildTestApp(
            child: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextButton(
                      onPressed: () => showAppMessage(
                        context,
                        'Lyrics hidden',
                        actionLabel: 'Undo',
                        onAction: () => actionCount++,
                        snackBarKey: const Key('sb_glass_action'),
                      ),
                      child: const Text('WithAction'),
                    ),
                    TextButton(
                      onPressed: () => showAppMessage(
                        context,
                        'Swipeable notice',
                        duration: const Duration(seconds: 10),
                        snackBarKey: const Key('sb_swipe'),
                      ),
                      child: const Text('Swipeable'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('WithAction'));
        await tester.pumpAndSettle();

        final sbFinder = find.byKey(const Key('sb_glass_action'));
        final actionBtn = find.descendant(
          of: sbFinder,
          matching: find.byType(TextButton),
        );
        expect(actionBtn, findsOneWidget);
        final actionRect = tester.getRect(actionBtn);
        expect(actionRect.width, greaterThanOrEqualTo(44.0));
        expect(actionRect.height, greaterThanOrEqualTo(44.0));

        await tester.tap(actionBtn);
        await tester.pumpAndSettle();
        expect(actionCount, 1);
        expect(sbFinder, findsNothing);

        // Horizontal swipe still dismisses the glass notification.
        await tester.tap(find.text('Swipeable'));
        await tester.pumpAndSettle();
        final swipeFinder = find.byKey(const Key('sb_swipe'));
        expect(swipeFinder, findsOneWidget);
        await tester.drag(swipeFinder, const Offset(500, 0));
        await tester.pumpAndSettle();
        expect(swipeFinder, findsNothing);

        // Reduced motion skips slide-up offset and renders immediately at resting position.
        const viewport = Size(390, 800);
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(size: viewport, disableAnimations: true),
            child: MaterialApp(
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: buildYtmDarkTheme(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showAppMessage(
                      context,
                      'No motion',
                      snackBarKey: const Key('sb_reduced'),
                    ),
                    child: const Text('Reduced'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Reduced'));
        await tester.pump();
        final reducedGlass = find.descendant(
          of: find.byKey(const Key('sb_reduced')),
          matching: find.byType(AppGlassMessageSurface),
        );
        expect(
          tester.getRect(reducedGlass).bottom,
          closeTo(viewport.height - kDefaultAppMessageMargin.bottom, 1.5),
        );
      },
    );
  });
}

class _FailingHomeShelvesNotifier extends YtmHomeShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async {
    throw StateError('raw-home-secret');
  }

  @override
  Future<void> refresh() async {}
}

class _FailingArtistYtmClient extends YtmInnerTubeClient {
  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    throw StateError('raw-artist-secret');
  }
}

class _ErrorPlayerController extends PlayerController {
  static const _track = YtmTrack(
    videoId: 'err_vid_1',
    title: 'Error Track',
    artist: 'Test Artist',
    durationSeconds: 180,
  );

  @override
  PlayerQueueState build() {
    return const PlayerQueueState(
      queue: [_track],
      currentIndex: 0,
      status: PlayerPlaybackStatus.error,
      errorMessage: AppMessage(AppMessageKind.networkError),
    );
  }
}

class _MutableErrorPlayerController extends PlayerController {
  int toggleCount = 0;

  static const _track = YtmTrack(
    videoId: 'err_vid_mut',
    title: 'Overlay Track',
    artist: 'Overlay Artist',
    durationSeconds: 180,
  );

  @override
  PlayerQueueState build() {
    return const PlayerQueueState(
      queue: [_track],
      currentIndex: 0,
      status: PlayerPlaybackStatus.paused,
    );
  }

  void setError(AppMessage? message) {
    state = state.copyWith(
      status: message == null
          ? PlayerPlaybackStatus.paused
          : PlayerPlaybackStatus.error,
      errorMessage: message,
      clearErrorMessage: message == null,
    );
  }

  @override
  Future<void> togglePlayPause() async {
    toggleCount++;
  }
}
