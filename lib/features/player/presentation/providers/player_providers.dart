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
/// 歌詞の単語同期が見えているときだけ高頻度（約 60Hz）にし、
/// 全画面プレイヤーのシークバー等は約 30Hz、ミニプレイヤーの
/// 進捗バーだけのときは 4Hz に落とす。省電力時は歌詞でも約 30Hz。
abstract final class PositionSyncPolicy {
  static const Duration lyricsInterval = Duration(milliseconds: 16);
  static const Duration playerInterval = Duration(milliseconds: 33);
  static const Duration miniInterval = Duration(milliseconds: 250);

  static Duration intervalFor({
    required bool lyricsVisible,
    required bool fullPlayerVisible,
    required bool lowPowerMode,
  }) {
    if (lyricsVisible) {
      return lowPowerMode ? playerInterval : lyricsInterval;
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

  int? _lastWriteMs;

  /// 間引き付きで位置を更新する。実際に書き込んだら true。
  bool update(int positionMs) {
    if (positionMs == value) return false;
    final now = _nowMs();
    final last = _lastWriteMs;
    // 大きく戻る・飛ぶ（シーク・曲切替）は間引き対象にしない。
    final jumped = (positionMs - value).abs() >= 1000;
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

/// プレイヤー全体の再生キュー・状態管理プロバイダ。
final playerControllerProvider =
    NotifierProvider<PlayerController, PlayerQueueState>(PlayerController.new);
