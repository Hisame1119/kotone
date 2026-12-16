import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/settings/presentation/providers/keep_screen_on_provider.dart';
import '../features/update/presentation/widgets/update_check_host.dart';
import 'frame_timing_overlay.dart';
import 'orientation_policy_host.dart';
import 'router.dart';
import 'ui_glass.dart';

ThemeData buildYtmDarkTheme() {
  final isLiquid = AppGlass.isLiquidGlass;
  final glassMenuColor = isLiquid
      ? const Color(0xFF161722).withValues(alpha: 0.84)
      : const Color(0xFF181922);
  final glassBorderColor = Colors.white.withValues(
    alpha: isLiquid ? 0.22 : 0.12,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: const Color(0xFF030306),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFF030306),
      foregroundColor: Colors.white,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFFFF0033),
      brightness: Brightness.dark,
      surface: const Color(0xFF09090D),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: glassMenuColor,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: glassMenuColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: glassMenuColor,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
  );
}

class YtmLyricsApp extends ConsumerWidget {
  const YtmLyricsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'Kotone',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: buildYtmDarkTheme(),
      routerConfig: router,
      builder: (context, child) {
        return OrientationPolicyHost(
          child: KeepScreenOnHost(
            child: UpdateCheckHost(
              child: Stack(children: [?child, const FrameTimingOverlay()]),
            ),
          ),
        );
      },
    );
  }
}
