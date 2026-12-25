import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// アプリのテーマモード設定（システム / ライト / ダーク）。
enum AppThemeModeOption {
  system('system', ThemeMode.system),
  light('light', ThemeMode.light),
  dark('dark', ThemeMode.dark);

  const AppThemeModeOption(this.storageKey, this.themeMode);

  final String storageKey;
  final ThemeMode themeMode;

  static const AppThemeModeOption defaultOption = AppThemeModeOption.dark;

  static AppThemeModeOption fromStorage(String? raw) {
    if (raw == null || raw.isEmpty) return defaultOption;
    for (final option in values) {
      if (option.storageKey == raw) return option;
    }
    return defaultOption;
  }

  static AppThemeModeOption? tryParse(String? raw) {
    if (raw == null) return null;
    for (final option in values) {
      if (option.storageKey == raw) return option;
    }
    return null;
  }
}

/// アプリのアクセントカラー 12 色（アプリアイコンの 12 色パレットと一致）。
enum AppAccentColorOption {
  sunset(
    storageKey: 'sunset',
    seedColor: Color(0xFFFF5E1A),
    darkAccent: Color(0xFFFF6B35),
    lightAccent: Color(0xFFC2410C),
    swatchColor: Color(0xFFFF6B35),
  ),
  rose(
    storageKey: 'rose',
    seedColor: Color(0xFFFF0033),
    darkAccent: Color(0xFFFF2D55),
    lightAccent: Color(0xFFC80028),
    swatchColor: Color(0xFFFF0033),
  ),
  sakura(
    storageKey: 'sakura',
    seedColor: Color(0xFFEC4899),
    darkAccent: Color(0xFFF472B6),
    lightAccent: Color(0xFFBE185D),
    swatchColor: Color(0xFFEC4899),
  ),
  amber(
    storageKey: 'amber',
    seedColor: Color(0xFFF59E0B),
    darkAccent: Color(0xFFF59E0B),
    lightAccent: Color(0xFF9A5B04),
    swatchColor: Color(0xFFF59E0B),
  ),
  lime(
    storageKey: 'lime',
    seedColor: Color(0xFF84CC16),
    darkAccent: Color(0xFFA3E635),
    lightAccent: Color(0xFF4D7C0F),
    swatchColor: Color(0xFF84CC16),
  ),
  emerald(
    storageKey: 'emerald',
    seedColor: Color(0xFF10B981),
    darkAccent: Color(0xFF10B981),
    lightAccent: Color(0xFF047857),
    swatchColor: Color(0xFF10B981),
  ),
  mint(
    storageKey: 'mint',
    seedColor: Color(0xFF14B8A6),
    darkAccent: Color(0xFF2DD4BF),
    lightAccent: Color(0xFF0F766E),
    swatchColor: Color(0xFF14B8A6),
  ),
  ocean(
    storageKey: 'ocean',
    seedColor: Color(0xFF2563EB),
    darkAccent: Color(0xFF38BDF8),
    lightAccent: Color(0xFF1D4ED8),
    swatchColor: Color(0xFF2563EB),
  ),
  indigo(
    storageKey: 'indigo',
    seedColor: Color(0xFF4F46E5),
    darkAccent: Color(0xFF818CF8),
    lightAccent: Color(0xFF4338CA),
    swatchColor: Color(0xFF4F46E5),
  ),
  violet(
    storageKey: 'violet',
    seedColor: Color(0xFF8B5CF6),
    darkAccent: Color(0xFFA78BFA),
    lightAccent: Color(0xFF6D28D9),
    swatchColor: Color(0xFF8B5CF6),
  ),
  magenta(
    storageKey: 'magenta',
    seedColor: Color(0xFFD946EF),
    darkAccent: Color(0xFFE879F9),
    lightAccent: Color(0xFFA21CAF),
    swatchColor: Color(0xFFD946EF),
  ),
  mono(
    storageKey: 'mono',
    seedColor: Color(0xFF6C7086),
    darkAccent: Color(0xFFFFFFFF),
    lightAccent: Color(0xFF18181D),
    swatchColor: Color(0xFF787C8E),
  );

  const AppAccentColorOption({
    required this.storageKey,
    required this.seedColor,
    required this.darkAccent,
    required this.lightAccent,
    required this.swatchColor,
  });

  final String storageKey;
  final Color seedColor;
  final Color darkAccent;
  final Color lightAccent;
  final Color swatchColor;

  static const AppAccentColorOption defaultOption = AppAccentColorOption.sunset;

  Color resolveFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkAccent : lightAccent;

  Color onAccentFor(Brightness brightness) {
    final bg = resolveFor(brightness);
    final bgLum = bg.computeLuminance();
    const darkInk = Color(0xFF12131A);
    final darkLum = darkInk.computeLuminance();
    final contrastWithWhite = (1.0 + 0.05) / (bgLum + 0.05);
    final contrastWithDark = (bgLum + 0.05) / (darkLum + 0.05);
    return contrastWithDark > contrastWithWhite ? darkInk : Colors.white;
  }

  static AppAccentColorOption fromStorage(String? raw) {
    if (raw == null || raw.isEmpty) return defaultOption;
    for (final option in values) {
      if (option.storageKey == raw) return option;
    }
    return defaultOption;
  }

  static AppAccentColorOption? tryParse(String? raw) {
    if (raw == null) return null;
    for (final option in values) {
      if (option.storageKey == raw) return option;
    }
    return null;
  }
}

/// Initial theme mode injected from [ProviderScope.overrides] at startup so
/// the first Flutter frame renders with the saved theme without flashing.
final initialThemeModeProvider = Provider<AppThemeModeOption>((ref) {
  return AppThemeModeOption.defaultOption;
});

/// Initial accent color injected from [ProviderScope.overrides] at startup.
final initialAccentColorProvider = Provider<AppAccentColorOption>((ref) {
  return AppAccentColorOption.defaultOption;
});

class AppThemeModeNotifier extends Notifier<AppThemeModeOption> {
  static const String prefKey = 'appearance_theme_mode_v1';

  bool _userModified = false;

  @override
  AppThemeModeOption build() {
    final initial = ref.read(initialThemeModeProvider);
    unawaited(_load());
    return initial;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = AppThemeModeOption.fromStorage(prefs.getString(prefKey));
      if (ref.mounted && !_userModified) {
        state = saved;
      }
    } catch (_) {
      // 読み込み失敗時は既定値（ダーク）のまま継続する
    }
  }

  Future<void> reloadFromPrefs() async {
    _userModified = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ref.mounted) {
        state = AppThemeModeOption.fromStorage(prefs.getString(prefKey));
      }
    } catch (_) {}
  }

  Future<void> setThemeMode(AppThemeModeOption option) async {
    _userModified = true;
    state = option;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, option.storageKey);
    } catch (_) {}
  }
}

final appThemeModeProvider =
    NotifierProvider<AppThemeModeNotifier, AppThemeModeOption>(
      AppThemeModeNotifier.new,
    );

class AppAccentColorNotifier extends Notifier<AppAccentColorOption> {
  static const String prefKey = 'appearance_accent_color_v1';

  bool _userModified = false;

  @override
  AppAccentColorOption build() {
    final initial = ref.read(initialAccentColorProvider);
    unawaited(_load());
    return initial;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = AppAccentColorOption.fromStorage(prefs.getString(prefKey));
      if (ref.mounted && !_userModified) {
        state = saved;
      }
    } catch (_) {
      // 読み込み失敗時は既定値（サンセット）のまま継続する
    }
  }

  Future<void> reloadFromPrefs() async {
    _userModified = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ref.mounted) {
        state = AppAccentColorOption.fromStorage(prefs.getString(prefKey));
      }
    } catch (_) {}
  }

  Future<void> setAccentColor(AppAccentColorOption option) async {
    _userModified = true;
    state = option;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, option.storageKey);
    } catch (_) {}
  }
}

final appAccentColorProvider =
    NotifierProvider<AppAccentColorNotifier, AppAccentColorOption>(
      AppAccentColorNotifier.new,
    );
