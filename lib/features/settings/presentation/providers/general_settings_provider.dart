import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 起動時に開く初期タブ（PC 版「起動時のページ」に対応）。
enum StartupTab {
  home('home', 'ホーム', '/home'),
  search('search', '検索', '/search'),
  library('library', 'ライブラリ', '/library');

  const StartupTab(this.storageValue, this.label, this.routePath);

  final String storageValue;
  final String label;
  final String routePath;

  static StartupTab fromStorage(String? raw) {
    if (raw == null || raw.isEmpty) return StartupTab.home;
    for (final tab in values) {
      if (tab.storageValue == raw) return tab;
    }
    return StartupTab.home;
  }

  static StartupTab? tryParse(String? raw) {
    if (raw == null) return null;
    for (final tab in values) {
      if (tab.storageValue == raw) return tab;
    }
    return null;
  }
}

/// 起動時の初期タブを [ProviderScope.overrides] から注入するためのプロバイダ。
///
/// 既定値は [StartupTab.home] のため、`overrides` なしで [YtmLyricsApp] を
/// 起動する既存テストとも互換性を保つ。
final initialStartupTabProvider = Provider<StartupTab>((ref) {
  return StartupTab.home;
});

/// 起動時のページ設定プロバイダ（既定: ホーム）。
class StartupTabNotifier extends Notifier<StartupTab> {
  static const String prefKey = 'general_startup_tab_v1';

  bool _userChanged = false;

  @override
  StartupTab build() {
    final initial = ref.read(initialStartupTabProvider);
    unawaited(_loadPrefs());
    return initial;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      final raw = prefs.getString(prefKey);
      if (raw != null) {
        state = StartupTab.fromStorage(raw);
      } else if (forceOverwrite) {
        state = StartupTab.home;
      }
    } catch (_) {}
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setTab(StartupTab tab) async {
    _userChanged = true;
    state = tab;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, tab.storageValue);
    } catch (_) {}
  }
}

final startupTabProvider = NotifierProvider<StartupTabNotifier, StartupTab>(
  StartupTabNotifier.new,
);

/// 「露骨な表現を含む曲を非表示」設定プロバイダ（既定 OFF）。
class HideExplicitNotifier extends Notifier<bool> {
  static const String prefKey = 'content_hide_explicit_v1';

  bool _userChanged = false;

  @override
  bool build() {
    unawaited(_loadPrefs());
    return false;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      state = prefs.getBool(prefKey) ?? false;
    } catch (_) {}
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setEnabled(bool enabled) async {
    _userChanged = true;
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {}
  }
}

final hideExplicitProvider = NotifierProvider<HideExplicitNotifier, bool>(
  HideExplicitNotifier.new,
);
