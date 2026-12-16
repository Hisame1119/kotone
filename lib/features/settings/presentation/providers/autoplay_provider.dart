import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// キューを再生し終えた時に関連曲を続けて再生する（自動再生）かの設定。
/// 初期値はオン（公式と同じ）。
class AutoplayNotifier extends Notifier<bool> {
  static const String prefKey = 'autoplay_enabled_v1';

  bool _userChanged = false;
  final Completer<void> _loaded = Completer<void>();

  void _markLoaded() {
    if (!_loaded.isCompleted) _loaded.complete();
  }

  /// 保存値の読み込みを待ってから、自動再生してよいかを返す。
  Future<bool> isEnabledAfterLoad() async {
    await _loaded.future;
    return ref.mounted && state;
  }

  @override
  bool build() {
    unawaited(_loadPrefs());
    return true;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      final saved = prefs.getBool(prefKey);
      if (saved != null) {
        state = saved;
      } else if (forceOverwrite) {
        state = true;
      }
    } catch (_) {
    } finally {
      _markLoaded();
    }
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setEnabled(bool enabled) async {
    _userChanged = true;
    _markLoaded();
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {}
  }
}

final autoplayProvider = NotifierProvider<AutoplayNotifier, bool>(
  AutoplayNotifier.new,
);
