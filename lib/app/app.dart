import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/settings/presentation/providers/app_locale_provider.dart';
import '../features/settings/presentation/providers/appearance_provider.dart';
import '../features/settings/presentation/providers/keep_screen_on_provider.dart';
import '../features/update/presentation/widgets/update_check_host.dart';
import '../l10n/app_l10n.dart';
import 'app_theme.dart';
import 'frame_timing_overlay.dart';
import 'orientation_policy_host.dart';
import 'router.dart';

export 'app_theme.dart'
    show
        KotoneSurfaceTheme,
        KotoneThemeContext,
        buildYtmDarkTheme,
        buildYtmLightTheme;

class YtmLyricsApp extends ConsumerWidget {
  const YtmLyricsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    final themeModeOption = ref.watch(appThemeModeProvider);
    final accentOption = ref.watch(appAccentColorProvider);
    final localeOption = ref.watch(appLocaleProvider);
    return MaterialApp.router(
      title: 'Kotone',
      debugShowCheckedModeBanner: false,
      locale: localeOption.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: kAppLocalizationsDelegates,
      themeMode: themeModeOption.themeMode,
      theme: buildYtmLightTheme(accent: accentOption),
      darkTheme: buildYtmDarkTheme(accent: accentOption),
      routerConfig: router,
      builder: (context, child) {
        final surface = context.kotoneTheme;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: surface.systemUiOverlayStyle,
          child: OrientationPolicyHost(
            child: KeepScreenOnHost(
              child: UpdateCheckHost(
                child: Stack(children: [?child, const FrameTimingOverlay()]),
              ),
            ),
          ),
        );
      },
    );
  }
}
