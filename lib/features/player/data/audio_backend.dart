import '../../ytm/domain/ytm_models.dart';
import '../domain/player_models.dart';
import 'audio_backend_factory_stub.dart'
    if (dart.library.js_interop) 'audio_backend_factory_web.dart'
    if (dart.library.io) 'audio_backend_factory_io.dart';

/// プラットフォーム別オーディオバックエンドの共通インターフェース。
abstract class AudioBackend {
  Stream<AudioBackendState> get stateStream;

  Stream<int> get positionMsStream;

  Stream<void> get completedStream;

  Stream<void> get skipToNextRequestedStream;

  Stream<void> get skipToPreviousRequestedStream;

  /// OS のメディア操作（ロック画面・ヘッドホン等）から一時停止が
  /// 要求されたときに通知される。アプリ内操作による pause() では通知されない。
  Stream<void> get pauseRequestedStream;

  int get currentPositionMs;

  Future<void> setAudioSource({
    required String url,
    required YtmTrack track,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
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
