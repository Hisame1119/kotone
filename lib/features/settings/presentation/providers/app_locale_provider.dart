import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// アプリの表示言語設定（システム / 日本語 / English）。
enum AppLocaleOption {
  system('system', null),
  ja('ja', Locale('ja')),
  en('en', Locale('en'));

  const AppLocaleOption(this.storageKey, this.locale);

  final String storageKey;
  final Locale? locale;

  static const AppLocaleOption defaultOption = AppLocaleOption.system;

  /// 有効な言語コードを返す（`system` の場合は OS ロケールの languageCode）。
  String effectiveLanguageCode(Locale platformLocale) {
    final explicit = locale?.languageCode;
    if (explicit != null && explicit.isNotEmpty) return explicit;
    return platformLocale.languageCode;
  }

  static AppLocaleOption fromStorage(String? raw) {
    if (raw == null || raw.isEmpty) return defaultOption;
    for (final option in values) {
      if (option.storageKey == raw) return option;
    }
    return defaultOption;
  }

  static AppLocaleOption? tryParse(String? raw) {
    if (raw == null) return null;
    for (final option in values) {
      if (option.storageKey == raw) return option;
    }
    return null;
  }
}

class AppLocaleNotifier extends Notifier<AppLocaleOption> {
  static const String prefKey = 'general_app_locale_v1';

  bool _userModified = false;

  @override
  AppLocaleOption build() {
    unawaited(_load());
    return AppLocaleOption.defaultOption;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = AppLocaleOption.fromStorage(prefs.getString(prefKey));
      if (ref.mounted && !_userModified) {
        state = saved;
      }
    } catch (_) {
      // 読み込み失敗時は既定値（system）のまま継続する
    }
  }

  Future<void> reloadFromPrefs() async {
    _userModified = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ref.mounted) {
        state = AppLocaleOption.fromStorage(prefs.getString(prefKey));
      }
    } catch (_) {}
  }

  Future<void> setLocaleOption(AppLocaleOption option) async {
    _userModified = true;
    state = option;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, option.storageKey);
    } catch (_) {}
  }
}

final appLocaleProvider = NotifierProvider<AppLocaleNotifier, AppLocaleOption>(
  AppLocaleNotifier.new,
);
