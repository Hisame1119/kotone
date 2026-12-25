import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/web_runtime.dart';

/// 再生・ダウンロードの音質設定。
enum AudioQuality {
  /// Premium 高音質（認証済み WEB_REMIX 経路）。初期値。
  high,

  /// 通常音質（匿名経路のみ）。
  normal,
}

/// 音質設定の永続化プロバイダ。初期値は高音質。
class AudioQualityNotifier extends Notifier<AudioQuality> {
  static const String prefKey = 'audio_quality_v1';

  /// ユーザーが明示的に切り替えたか。初期読み込みが後から
  /// 上書きしないようにする。
  bool _userChanged = false;

  /// 保存値の読み込みが完了したか（ユーザー切替でも完了扱い）。
  ///
  /// 読み込み前は初期値 high が表示上の値でしかなく、保存値が normal の
  /// 場合に Premium 経路を先行初期化・使用してしまう競合を避けるため、
  /// 実効判定は読み込み完了後にのみ高音質を返す。
  bool _loaded = false;
  final Completer<void> _loadedCompleter = Completer<void>();

  /// 保存値の読み込み（またはユーザー切替）が完了しているか。
  bool get isLoaded => _loaded;

  /// 読み込み完了時に完了する Future。保存値が high の場合は state が
  /// 変化せずリスナーが発火しないため、完了後の処理はこちらで受ける。
  Future<void> get whenLoaded => _loadedCompleter.future;

  /// Premium 経路を使ってよい実効的な高音質状態か。
  bool get isEffectivelyHighQuality =>
      !isWebRuntime && _loaded && state == AudioQuality.high;

  void _markLoaded() {
    if (_loaded) return;
    _loaded = true;
    if (!_loadedCompleter.isCompleted) {
      _loadedCompleter.complete();
    }
  }

  @override
  AudioQuality build() {
    if (isWebRuntime) {
      _markLoaded();
      return AudioQuality.normal;
    }
    unawaited(_loadPrefs());
    return AudioQuality.high;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    if (isWebRuntime) {
      state = AudioQuality.normal;
      _markLoaded();
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      final saved = prefs.getString(prefKey);
      if (saved == AudioQuality.normal.name) {
        state = AudioQuality.normal;
      } else if (saved == AudioQuality.high.name) {
        state = AudioQuality.high;
      } else if (forceOverwrite) {
        state = AudioQuality.high;
      }
    } catch (_) {
    } finally {
      // 読み込み失敗時も初期値のまま確定させ、実効判定を解放する。
      if (ref.mounted) _markLoaded();
    }
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setQuality(AudioQuality quality) async {
    if (isWebRuntime) {
      _markLoaded();
      state = AudioQuality.normal;
      return;
    }
    _userChanged = true;
    // ユーザー切替は読み込み完了を待たずに実効値として扱う。
    _markLoaded();
    state = quality;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, quality.name);
    } catch (_) {}
  }
}

final audioQualityProvider =
    NotifierProvider<AudioQualityNotifier, AudioQuality>(
      AudioQualityNotifier.new,
    );
