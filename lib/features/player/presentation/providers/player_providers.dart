import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../cast/data/routing_audio_backend.dart';
import '../../../cast/presentation/cast_providers.dart';
import '../../data/audio_backend.dart';
import '../../data/video_backend.dart';
import '../../domain/player_models.dart';
import '../controllers/player_controller.dart';

/// プラットフォームに適した [AudioBackend] プロバイダ。
final audioBackendProvider = Provider<AudioBackend>((ref) {
  final phone = createAudioBackend();
  final tv = ref.watch(castAudioBackendProvider);
  final backend = tv == null ? phone : RoutingAudioBackend(phone, tv);
  ref.onDispose(() {
    unawaited(backend.dispose());
  });
  return backend;
});

/// Platform-appropriate [VideoPlaybackBackend] provider.
final videoBackendProvider = Provider<VideoPlaybackBackend>((ref) {
  final backend = createVideoBackend();
  ref.onDispose(() {
    unawaited(backend.dispose());
  });
  return backend;
});

/// 再生位置の更新間隔ポリシー（用途別間引き）。
///
/// 歌詞の単語同期が見えているときだけ高頻度（約 60Hz、省電力時は約 30Hz）にし、
/// 歌詞が隠れている全画面プレイヤー（シークバーのみ）やミニプレイヤーは 4Hz に落とす。
/// Web は発熱対策で歌詞表示中も約 30Hz に間引く（見た目は変えず更新頻度だけ落とす）。
abstract final class PositionSyncPolicy {
  static const Duration lyricsInterval = Duration(milliseconds: 16);
  static const Duration lyricsLowPowerInterval = Duration(milliseconds: 33);
  static const Duration playerInterval = Duration(milliseconds: 250);
  static const Duration miniInterval = Duration(milliseconds: 250);

  static Duration intervalFor({
    required bool lyricsVisible,
    required bool fullPlayerVisible,
    required bool lowPowerMode,
    bool isWeb = kIsWeb,
    bool isTvMode = false,
  }) {
    if (lyricsVisible) {
      return (lowPowerMode || isWeb || isTvMode)
          ? lyricsLowPowerInterval
          : lyricsInterval;
    }
    if (fullPlayerVisible) return playerInterval;
    return miniInterval;
  }
}

/// 再生位置（ms）の配信。書き込みはここへ一本化し、間引きもここで行う。
///
/// バックエンドの位置ストリームと全画面プレイヤーの同期タイマーの
/// 両方が [update] を呼ぶが、[minInterval] より短い間隔の書き込みは
/// 捨てるため、二重書き込みで再描画が増えることはない。
/// 外部クロック所有者（全画面プレイヤーの単一タイマー等）が有効な間は、
/// バックエンド位置ストリームの通常進行を抑制して位相ずれフレームを防ぐ。
/// シーク・曲切替など即時反映が要る場面は [setImmediate] を使う。
class PlayerPositionNotifier extends ValueNotifier<int> {
  PlayerPositionNotifier({int Function()? nowMs})
    : _nowMs = nowMs ?? _monotonicMs,
      super(0);

  static final Stopwatch _clock = Stopwatch()..start();
  static int _monotonicMs() => _clock.elapsedMilliseconds;

  final int Function() _nowMs;

  /// 現在の最小書き込み間隔。表示側の用途に応じて切り替える。
  Duration minInterval = PositionSyncPolicy.miniInterval;

  Object? _externalClockOwner;
  int? _lastWriteMs;

  /// 外部クロック所有者が現在有効か。
  bool get hasExternalClock => _externalClockOwner != null;

  /// 指定トークンが現在の外部クロック所有者か。
  bool isExternalClockOwnedBy(Object owner) =>
      identical(_externalClockOwner, owner);

  /// 外部クロック所有権を取得または更新する。
  ///
  /// 所有者が空または同一トークンのときのみ [minInterval] を更新して `true` を返す。
  /// 別の所有者が保持中なら設定を上書きせず `false` を返す。
  bool claimExternalClock(Object owner, {required Duration minInterval}) {
    if (_externalClockOwner != null && !identical(_externalClockOwner, owner)) {
      return false;
    }
    _externalClockOwner = owner;
    this.minInterval = minInterval;
    return true;
  }

  /// 自身が保持している外部クロック所有権を解放し、最小間隔を既定値へ戻す。
  void releaseExternalClock(Object owner) {
    if (!identical(_externalClockOwner, owner)) return;
    _externalClockOwner = null;
    minInterval = PositionSyncPolicy.miniInterval;
  }

  /// 外部クロック所有者からの同期 tick による位置更新。
  ///
  /// 所有者自身は既に用途別周期で間引いて呼ぶため、タイマーの 1ms 揺らぎで
  /// 更新を取りこぼさないよう [minInterval] による二重間引きを行わない。
  bool updateFromExternalClock(Object owner, int positionMs) {
    if (!identical(_externalClockOwner, owner) || positionMs == value) {
      return false;
    }
    _lastWriteMs = _nowMs();
    value = positionMs;
    return true;
  }

  /// 間引き付きで位置を更新する。実際に書き込んだら true。
  bool update(int positionMs, {bool fromBackendStream = false}) {
    if (positionMs == value) return false;
    // 大きく戻る・飛ぶ（シーク・曲切替）は間引き・外部クロック抑制の対象にしない。
    final jumped = (positionMs - value).abs() >= 1000;
    if (fromBackendStream && _externalClockOwner != null && !jumped) {
      return false;
    }
    final now = _nowMs();
    final last = _lastWriteMs;
    if (!jumped && last != null && now - last < minInterval.inMilliseconds) {
      return false;
    }
    _lastWriteMs = now;
    value = positionMs;
    return true;
  }

  /// 間引きなしで即時反映する（シーク・リセット用）。
  void setImmediate(int positionMs) {
    _lastWriteMs = _nowMs();
    value = positionMs;
  }
}

/// 再生位置（ms）を配信する [PlayerPositionNotifier]。
final playerPositionNotifierProvider = Provider<PlayerPositionNotifier>((ref) {
  final notifier = PlayerPositionNotifier();
  ref.onDispose(notifier.dispose);
  return notifier;
});

/// Throttling interval policy for buffered-progress updates.
///
/// Caps buffered seek-bar updates to 4 Hz in normal mode and 1 Hz when low
/// power mode is active, avoiding unnecessary rebuilds and thermal load.
abstract final class BufferedSyncPolicy {
  static const Duration normalInterval = Duration(milliseconds: 250);
  static const Duration lowPowerInterval = Duration(milliseconds: 1000);

  static Duration intervalFor({required bool lowPowerMode}) =>
      lowPowerMode ? lowPowerInterval : normalInterval;
}

/// Throttled notifier for buffered playback position in milliseconds.
///
/// Keeps buffered updates isolated from [PlayerQueueState] so only the full
/// player seek bar rebuilds. Small forward increments are throttled by
/// [minInterval] and [minDeltaMs], while resets to 0, completion to
/// [durationMs], backward drops (e.g. after seeking to an unbuffered span),
/// and large jumps (>= [jumpThresholdMs]) pass through immediately.
class PlayerBufferedPositionNotifier extends ValueNotifier<int> {
  PlayerBufferedPositionNotifier({
    int Function()? nowMs,
    this.minInterval = BufferedSyncPolicy.normalInterval,
  }) : _nowMs = nowMs ?? _monotonicMs,
       super(0);

  static final Stopwatch _clock = Stopwatch()..start();
  static int _monotonicMs() => _clock.elapsedMilliseconds;

  /// Minimum buffered position change (ms) required for throttled updates.
  static const int minDeltaMs = 250;

  /// Forward jump threshold (ms) that bypasses throttling.
  static const int jumpThresholdMs = 5000;

  final int Function() _nowMs;

  /// Current minimum update interval (adjusted for low-power mode).
  Duration minInterval;

  int? _lastWriteMs;

  /// Updates buffered position with throttling. Returns `true` if applied.
  bool update(int bufferedPositionMs, {int durationMs = 0}) {
    var safe = bufferedPositionMs < 0 ? 0 : bufferedPositionMs;
    if (durationMs > 0 && safe > durationMs) {
      safe = durationMs;
    }
    if (safe == value) return false;

    final now = _nowMs();
    final last = _lastWriteMs;
    final reachedEnd = durationMs > 0 && safe >= durationMs;
    final dropped = safe < value;
    final jumped = (safe - value).abs() >= jumpThresholdMs;
    final bypassThrottle = safe == 0 || reachedEnd || dropped || jumped;

    if (!bypassThrottle) {
      if ((safe - value).abs() < minDeltaMs) return false;
      if (last != null && now - last < minInterval.inMilliseconds) {
        return false;
      }
    }
    _lastWriteMs = now;
    value = safe;
    return true;
  }

  /// Applies [bufferedPositionMs] immediately without throttling (resets /
  /// track or backend switches).
  void setImmediate(int bufferedPositionMs) {
    final safe = bufferedPositionMs < 0 ? 0 : bufferedPositionMs;
    _lastWriteMs = _nowMs();
    value = safe;
  }
}

/// Dedicated buffered-position notifier watched only by the full-player seek bar.
final playerBufferedPositionNotifierProvider =
    Provider<PlayerBufferedPositionNotifier>((ref) {
      final notifier = PlayerBufferedPositionNotifier();
      ref.onDispose(notifier.dispose);
      return notifier;
    });

/// プレイヤー全体の再生キュー・状態管理プロバイダ。
final playerControllerProvider =
    NotifierProvider<PlayerController, PlayerQueueState>(PlayerController.new);
