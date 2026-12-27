import '../../../core/app_message.dart';
import '../../ytm/domain/ytm_models.dart';

/// ステーション専用プレイヤーの再生状態。
enum StationPlaybackStatus { idle, loading, playing, paused, error }

/// ステーション専用プレイヤーの状態。
class StationState {
  const StationState({
    this.items = const [],
    this.index = 0,
    this.switchStep = 0,
    this.temporary,
    this.status = StationPlaybackStatus.idle,
    this.loadedVideoId,
    this.autoPlayArmed = false,
    this.isUsingVideoBackend = false,
    this.isVideoSurfaceVisible = false,
    this.errorMessage,
  });

  /// 縦スワイプで並ぶ一覧（先頭に一時項目、続いて一覧）。
  final List<YtmTrack> items;

  /// 表示中の位置。
  final int index;

  /// Direction of the control that last changed [index]: 1 for next, -1 for
  /// previous, 0 for anything else. With two stations the index alone cannot
  /// tell a wrap-around from a step the other way.
  final int switchStep;

  /// 一覧に無いものを開いたときの一時項目（保存しない）。
  final YtmTrack? temporary;

  final StationPlaybackStatus status;

  /// 再生エンジンへ読み込んだ項目（ステーションが再生エンジンを持つ間だけ）。
  final String? loadedVideoId;

  /// 一度再生ボタンを押した後か。以後は縦スワイプで止まったら自動再生する。
  final bool autoPlayArmed;

  /// True while the active station stream is playing on [VideoPlaybackBackend].
  final bool isUsingVideoBackend;

  /// True while a foreground mobile portrait station video surface is visible.
  final bool isVideoSurfaceVisible;

  final AppMessage? errorMessage;

  YtmTrack? get current =>
      index >= 0 && index < items.length ? items[index] : null;

  /// 再生エンジンを持っているか（ミニプレイヤーのステーション表示に使う）。
  bool get isActive => loadedVideoId != null;

  /// 再生エンジンへ読み込んだ項目。
  YtmTrack? get loadedTrack {
    final id = loadedVideoId;
    if (id == null) return null;
    for (final t in items) {
      if (t.videoId == id) return t;
    }
    return null;
  }

  bool get isPlaying => status == StationPlaybackStatus.playing;

  StationState copyWith({
    List<YtmTrack>? items,
    int? index,
    int? switchStep,
    YtmTrack? temporary,
    bool clearTemporary = false,
    StationPlaybackStatus? status,
    String? loadedVideoId,
    bool clearLoaded = false,
    bool? autoPlayArmed,
    bool? isUsingVideoBackend,
    bool? isVideoSurfaceVisible,
    AppMessage? errorMessage,
    bool clearError = false,
  }) {
    return StationState(
      items: items ?? this.items,
      index: index ?? this.index,
      switchStep:
          switchStep ??
          (index != null && index != this.index ? 0 : this.switchStep),
      temporary: clearTemporary ? null : (temporary ?? this.temporary),
      status: status ?? this.status,
      loadedVideoId: clearLoaded ? null : (loadedVideoId ?? this.loadedVideoId),
      autoPlayArmed: autoPlayArmed ?? this.autoPlayArmed,
      isUsingVideoBackend: isUsingVideoBackend ?? this.isUsingVideoBackend,
      isVideoSurfaceVisible:
          isVideoSurfaceVisible ?? this.isVideoSurfaceVisible,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
