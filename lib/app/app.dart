import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform/tv_platform.dart';
import '../features/discord_presence/presentation/widgets/discord_presence_host.dart';
import '../features/discord_presence/presentation/widgets/ios_discord_pair_link_host.dart';
import '../features/settings/presentation/providers/app_locale_provider.dart';
import '../features/settings/presentation/providers/appearance_provider.dart';
import '../features/settings/presentation/providers/keep_screen_on_provider.dart';
import '../features/tv/auth/tv_login_link.dart';
import '../features/tv/presentation/widgets/tv_focus_theme.dart';
import '../features/update/presentation/widgets/update_check_host.dart';
import '../features/ytm/presentation/widgets/web_link_launch_host.dart';
import '../l10n/app_l10n.dart';
import '../l10n/app_locale_resolution.dart';
import 'app_theme.dart';
import 'frame_timing_overlay.dart';
import 'orientation_policy_host.dart';
import 'router.dart';
import 'startup_splash_overlay.dart';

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
    final isTvMode = ref.watch(isTvModeProvider);
    final themeModeOption = ref.watch(appThemeModeProvider);
    final accentOption = ref.watch(appAccentColorProvider);
    final localeOption = ref.watch(appLocaleProvider);
    final router = ref.watch(appRouterProvider);
    final splashThumbnailTracker = ref.watch(
      startupSplashThumbnailTrackerProvider,
    );

    final darkBase = buildYtmDarkTheme(accent: accentOption);
    final darkTheme = isTvMode
        ? applyTvFocusTheme(darkBase, KotoneSurfaceTheme.dark(accentOption))
        : darkBase;
    final lightTheme = isTvMode
        ? darkTheme
        : buildYtmLightTheme(accent: accentOption);
    return MaterialApp.router(
      title: 'Kotone',
      debugShowCheckedModeBanner: false,
      locale: localeOption.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      // system 追随は優先ロケール一覧を順に解決する（未対応は読み飛ばし、
      // 全て未対応なら英語）。明示選択は完全一致で素通しになる。
      localeListResolutionCallback: resolveAppLocale,
      localizationsDelegates: kAppLocalizationsDelegates,
      themeMode: isTvMode ? ThemeMode.dark : themeModeOption.themeMode,
      theme: lightTheme,
      darkTheme: darkTheme,
      routerConfig: router,
      builder: (context, child) {
        final surface = context.kotoneTheme;
        return TvInputHost(
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: surface.systemUiOverlayStyle,
            child: OrientationPolicyHost(
              child: KeepScreenOnHost(
                child: DiscordPresenceHost(
                  child: UpdateCheckHost(
                    child: TvLoginLinkHost(
                      child: IosDiscordPairLinkHost(
                        child: WebLinkLaunchHost(
                          child: Stack(
                            children: [
                              if (child != null)
                                StartupSplashThumbnailScope(
                                  tracker: splashThumbnailTracker,
                                  child: child,
                                ),
                              const StartupSplashOverlay(),
                              const FrameTimingOverlay(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
