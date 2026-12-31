import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/platform/tv_platform.dart';
import 'features/cast/presentation/airplay_tv_screen.dart';
import 'features/settings/presentation/providers/app_icon_provider.dart';
import 'features/settings/presentation/providers/appearance_provider.dart';
import 'features/settings/presentation/providers/general_settings_provider.dart';

/// Pre-decodes the startup splash icon asset before the first frame so the
/// centered icon is ready immediately even when cached feeds dismiss quickly.
Future<void> _predecodeSplashIconAsset(String assetPath) async {
  final completer = Completer<void>();
  final stream = AssetImage(assetPath).resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (_, _) {
      if (!completer.isCompleted) completer.complete();
    },
    onError: (_, _) {
      if (!completer.isCompleted) completer.complete();
    },
  );
  stream.addListener(listener);
  try {
    await completer.future.timeout(const Duration(milliseconds: 250));
  } catch (_) {
    // Fail open so startup never stalls on asset pre-decoding.
  } finally {
    stream.removeListener(listener);
  }
}

/// Entry point of the lyrics screen on an iOS external display (AirPlay).
@pragma('vm:entry-point')
void tvDisplayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AirPlayTvApp());
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  StartupTab initialTab = StartupTab.home;
  AppThemeModeOption initialThemeMode = AppThemeModeOption.defaultOption;
  AppAccentColorOption initialAccentColor = AppAccentColorOption.defaultOption;
  AppIconVariant initialAppIcon = AppIconVariant.defaultVariant;

  try {
    final prefs = await SharedPreferences.getInstance();
    initialTab = StartupTab.fromStorage(
      prefs.getString(StartupTabNotifier.prefKey),
    );
    initialThemeMode = AppThemeModeOption.fromStorage(
      prefs.getString(AppThemeModeNotifier.prefKey),
    );
    initialAccentColor = AppAccentColorOption.fromStorage(
      prefs.getString(AppAccentColorNotifier.prefKey),
    );
    initialAppIcon = AppIconVariant.fromNativeName(
      prefs.getString(AppIconNotifier.prefKey),
    );
  } catch (_) {
    initialTab = StartupTab.home;
  }

  final isTvMode = await detectIsTvDevice();
  if (isTvMode) {
    configureTvImageCache(PaintingBinding.instance.imageCache);
  }
  final isMobileSplashTarget =
      !kIsWeb &&
      !isTvMode &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  if (isMobileSplashTarget) {
    try {
      const iconService = MethodChannelAppIconService();
      if (await iconService.isSupported()) {
        final nativeName = await iconService.getCurrentIconName();
        initialAppIcon = AppIconVariant.fromNativeName(nativeName);
      }
    } catch (_) {
      // Keep the SharedPreferences fallback if native query fails.
    }

    final isDark = switch (initialThemeMode) {
      AppThemeModeOption.dark => true,
      AppThemeModeOption.light => false,
      AppThemeModeOption.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark,
    };
    await _predecodeSplashIconAsset(
      initialAppIcon.resolveInAppAssetPath(isDark: isDark),
    );
  }

  runApp(
    ProviderScope(
      overrides: [
        initialStartupTabProvider.overrideWithValue(initialTab),
        initialThemeModeProvider.overrideWithValue(initialThemeMode),
        initialAccentColorProvider.overrideWithValue(initialAccentColor),
        initialAppIconVariantProvider.overrideWithValue(initialAppIcon),
        isTvModeProvider.overrideWithValue(isTvMode),
      ],
      child: const YtmLyricsApp(),
    ),
  );
}
