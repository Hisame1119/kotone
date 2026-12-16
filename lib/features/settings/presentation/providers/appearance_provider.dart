import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// アプリのテーマモード設定（システム / ライト / ダーク）。
enum AppThemeModeOption {
  system('system', 'システム', ThemeMode.system),
  light('light', 'ライト', ThemeMode.light),
  dark('dark', 'ダーク', ThemeMode.dark);

  const AppThemeModeOption(this.storageKey, this.label, this.themeMode);

  final String storageKey;
  final String label;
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

/// アプリのアクセントカラー 7 色（アプリアイコンの 7 色パレットと一致）。
enum AppAccentColorOption {
  rose(
    storageKey: 'rose',
    label: 'ローズ',
    seedColor: Color(0xFFFF0033),
    darkAccent: Color(0xFFFF2D55),
    lightAccent: Color(0xFFD9002B),
    swatchColor: Color(0xFFFF0033),
  ),
  sunset(
    storageKey: 'sunset',
    label: 'サンセット',
    seedColor: Color(0xFFFF5E1A),
    darkAccent: Color(0xFFFF6B35),
    lightAccent: Color(0xFFD9480F),
    swatchColor: Color(0xFFFF6B35),
  ),
  amber(
    storageKey: 'amber',
    label: 'アンバー',
    seedColor: Color(0xFFF59E0B),
    darkAccent: Color(0xFFF59E0B),
    lightAccent: Color(0xFFB45309),
    swatchColor: Color(0xFFF59E0B),
  ),
  emerald(
    storageKey: 'emerald',
    label: 'エメラルド',
    seedColor: Color(0xFF10B981),
    darkAccent: Color(0xFF10B981),
    lightAccent: Color(0xFF047857),
    swatchColor: Color(0xFF10B981),
  ),
  ocean(
    storageKey: 'ocean',
    label: 'オーシャン',
    seedColor: Color(0xFF2563EB),
    darkAccent: Color(0xFF38BDF8),
    lightAccent: Color(0xFF1D4ED8),
    swatchColor: Color(0xFF2563EB),
  ),
  violet(
    storageKey: 'violet',
    label: 'バイオレット',
    seedColor: Color(0xFF8B5CF6),
    darkAccent: Color(0xFFA78BFA),
    lightAccent: Color(0xFF6D28D9),
    swatchColor: Color(0xFF8B5CF6),
  ),
  mono(
    storageKey: 'mono',
    label: 'モノクロ',
    seedColor: Color(0xFF6C7086),
    darkAccent: Color(0xFFFFFFFF),
    lightAccent: Color(0xFF18181D),
    swatchColor: Color(0xFF787C8E),
  );

  const AppAccentColorOption({
    required this.storageKey,
    required this.label,
    required this.seedColor,
    required this.darkAccent,
    required this.lightAccent,
    required this.swatchColor,
  });

  final String storageKey;
  final String label;
  final Color seedColor;
  final Color darkAccent;
  final Color lightAccent;
  final Color swatchColor;

  static const AppAccentColorOption defaultOption = AppAccentColorOption.rose;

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

class AppThemeModeNotifier extends Notifier<AppThemeModeOption> {
  static const String prefKey = 'appearance_theme_mode_v1';

  bool _userModified = false;

  @override
  AppThemeModeOption build() {
    unawaited(_load());
    return AppThemeModeOption.defaultOption;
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
    unawaited(_load());
    return AppAccentColorOption.defaultOption;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = AppAccentColorOption.fromStorage(prefs.getString(prefKey));
      if (ref.mounted && !_userModified) {
        state = saved;
      }
    } catch (_) {
      // 読み込み失敗時は既定値（ローズ）のまま継続する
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
