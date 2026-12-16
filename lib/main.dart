import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'features/settings/presentation/providers/general_settings_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  StartupTab initialTab = StartupTab.home;
  try {
    final prefs = await SharedPreferences.getInstance();
    initialTab = StartupTab.fromStorage(
      prefs.getString(StartupTabNotifier.prefKey),
    );
  } catch (_) {
    initialTab = StartupTab.home;
  }
  runApp(
    ProviderScope(
      overrides: [initialStartupTabProvider.overrideWithValue(initialTab)],
      child: const YtmLyricsApp(),
    ),
  );
}
