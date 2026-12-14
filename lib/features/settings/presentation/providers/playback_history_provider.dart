import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 再生を YouTube Music の再生履歴（Recap の集計元）へ記録するかの設定。
/// 初期値はオン。
class PlaybackHistoryNotifier extends Notifier<bool> {
  static const String _key = 'record_playback_history_v1';

  bool _userChanged = false;
  final Completer<void> _loaded = Completer<void>();

  void _markLoaded() {
    if (!_loaded.isCompleted) _loaded.complete();
  }

  /// 保存値の読み込みを待ってから、記録してよいかを返す（保存値がオフの
  /// 場合に初期値オンのまま誤って記録しないため）。
  Future<bool> isEnabledAfterLoad() async {
    await _loaded.future;
    return ref.mounted && state;
  }

  @override
  bool build() {
    unawaited(_loadPrefs());
    return true;
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _userChanged) return;
      final saved = prefs.getBool(_key);
      if (saved != null) state = saved;
    } catch (_) {
    } finally {
      _markLoaded();
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _userChanged = true;
    _markLoaded();
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, enabled);
    } catch (_) {}
  }
}

final playbackHistoryProvider = NotifierProvider<PlaybackHistoryNotifier, bool>(
  PlaybackHistoryNotifier.new,
);
