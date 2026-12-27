import '../../ytm/domain/ytm_models.dart';
import '../domain/player_models.dart';
import 'audio_backend_factory_stub.dart'
    if (dart.library.js_interop) 'audio_backend_factory_web.dart'
    if (dart.library.io) 'audio_backend_factory_io.dart';

/// プラットフォーム別オーディオバックエンドの共通インターフェース。
abstract class AudioBackend {
  Stream<AudioBackendState> get stateStream;

  Stream<int> get positionMsStream;

  /// Stream of buffered playback positions in milliseconds.
  Stream<int> get bufferedPositionMsStream;

  Stream<void> get completedStream;

  Stream<void> get skipToNextRequestedStream;

  Stream<void> get skipToPreviousRequestedStream;

  /// OS のメディア操作（ロック画面・ヘッドホン等）から一時停止が
  /// 要求されたときに通知される。アプリ内操作による pause() では通知されない。
  Stream<void> get pauseRequestedStream;

  /// OS のメディア操作（ロック画面・ヘッドホン等）からの再生要求のうち、
  /// [setRemotePlayHandledExternally] で外部処理に切り替えている間のもの。
  /// 外部処理中は、バックエンドは自分では再生を始めずにここへ流す。
  Stream<void> get playRequestedStream;

  /// Remote seek position requests (ms) while external (video) playback owns
  /// the OS media session.
  Stream<int> get seekRequestedStream;

  /// Audio-session ducking state (`true` = duck volume, `false` = restore)
  /// while external (video) playback is active.
  Stream<bool> get audioDuckingStream;

  /// Whether a system audio interruption (e.g. phone call / Siri) is currently
  /// active when [pauseRequestedStream] fires.
  bool get isAudioInterruptionActive;

  /// OS からの再生要求を、バックエンドで再生せずに [playRequestedStream] へ
  /// 流すかどうか。ステーション再生中と、ステーション後の曲の音源読み直し
  /// 待ちの間だけ true にする。アプリ内からの [play] には影響しない。
  void setRemotePlayHandledExternally(bool value);

  /// Mirrors external (video) playback state and metadata into the OS media
  /// session (lock screen / Control Center / Android foreground notification)
  /// while this backend stays paused.
  Future<void> syncExternalPlayback({
    required YtmTrack track,
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int durationMs,
    required double speed,
    bool isLive = false,
  });

  /// Returns OS media session ownership back to this [AudioBackend].
  void clearExternalPlayback();

  /// Cancels any pending automatic resume scheduled for the end of an active
  /// audio interruption (e.g. after an explicit user pause or track change).
  void cancelPendingInterruptionResume();

  int get currentPositionMs;

  /// Latest buffered playback position in milliseconds (0 when unavailable).
  int get currentBufferedPositionMs;

  /// [isLive] はライブ配信（長さなし・シーク不可）。ロック画面に長さと
  /// シーク操作を出さない。
  /// [keepExternalPlayback] loads the source paused while external (video)
  /// playback goes on: the OS media session keeps showing and controlling the
  /// video until [clearExternalPlayback].
  /// [eagerPlay] asks the backend to issue the play intent as soon as the
  /// source has been handed to the engine, without waiting for this future
  /// (which still completes only once loading has settled, so fallback and
  /// error handling keep working). Only the native backend honours it;
  /// cast, web and mock backends ignore it and the caller still calls [play]
  /// after the load. A pause, skip or stop issued after this call starts
  /// must win over the eager play. Backends must not report a stale
  /// completion from the previous source during the load. On the native
  /// backend a completed state reported while an eager load is in flight
  /// is the new source finishing; cast and web ignore [eagerPlay], so a
  /// completion during their load can only be stale and is dropped.
  Future<void> setAudioSource({
    required String url,
    required YtmTrack track,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
    bool keepExternalPlayback = false,
    bool eagerPlay = false,
  });

  Future<void> play();

  Future<void> pause();

  Future<void> seek(int positionMs);

  Future<void> setVolume(double volume);

  Future<void> setSpeed(double speed);

  Future<void> stop();

  Future<void> dispose();
}

/// 実行環境に適した [AudioBackend] 実装を生成する。
AudioBackend createAudioBackend() => createPlatformAudioBackend();
