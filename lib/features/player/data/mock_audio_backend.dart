import '../../../core/app_message.dart';

import 'dart:async';

import '../../ytm/domain/ytm_models.dart';
import '../domain/player_models.dart';
import 'audio_backend.dart';
import 'audio_interruption_tracker.dart';

/// テストおよび非音声対応環境向けのインメモリ [AudioBackend]。
class MockAudioBackend implements AudioBackend {
  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _bufferedPositionController = StreamController<int>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _skipNextController = StreamController<void>.broadcast();
  final _skipPrevController = StreamController<void>.broadcast();
  final _pauseRequestedController = StreamController<void>.broadcast();
  final _playRequestedController = StreamController<void>.broadcast();
  final _seekRequestedController = StreamController<int>.broadcast();
  final _audioDuckingController = StreamController<bool>.broadcast();

  PlayerPlaybackStatus _status = PlayerPlaybackStatus.idle;
  int _positionMs = 0;
  int _bufferedPositionMs = 0;
  int _durationMs = 0;
  double _volume = 0.85;
  double _speed = 1.0;
  String? _lastLoadedUrl;
  String? _lastFallbackUrl;
  Map<String, String> _lastHeaders = const {};
  bool _disposed = false;
  bool _remotePlayHandledExternally = false;
  bool _lastIsLive = false;
  bool _externalPlaybackActive = false;
  final _interruption = AudioInterruptionTracker();

  /// Test snapshot of the latest external (video) media session sync.
  ({
    YtmTrack track,
    PlayerPlaybackStatus status,
    int positionMs,
    int durationMs,
    double speed,
    bool isLive,
  })?
  lastExternalSync;

  int externalSyncCallCount = 0;
  int clearExternalPlaybackCallCount = 0;
  int cancelInterruptionResumeCallCount = 0;
  bool throwOnExternalSync = false;
  final List<PlayerPlaybackStatus> externalSyncedStatuses = [];

  /// テスト用: play() が呼ばれた回数。
  int playCallCount = 0;
  int pauseCallCount = 0;
  int setSourceCallCount = 0;
  bool lastKeepExternalPlayback = false;
  bool lastEagerPlay = false;
  final List<bool> eagerPlayRequests = [];

  /// Holds [setAudioSource] until completed (simulates a slow load).
  Completer<void>? loadGate;

  /// Test: an eager load reaches playing during [setAudioSource]
  /// (before [loadGate] completes), like the native backend, and a
  /// later [play] is then a no-op that emits nothing (#263).
  bool playEagerlyDuringLoad = false;

  /// Delays applied to successive seeks (simulates slow seeks).
  final List<Duration> seekDelays = [];
  int seekCallCount = 0;

  /// テスト用: この回数だけ play() が再生を開始せずに空振りする。
  int playStartFailuresRemaining = 0;

  /// テスト用: 音源差し替え中に前曲の完了を再発行する。
  bool emitCompletedDuringSetAudioSource = false;

  String? get lastLoadedUrl => _lastLoadedUrl;
  String? get lastFallbackUrl => _lastFallbackUrl;
  Map<String, String> get lastHeaders => _lastHeaders;
  double get volume => _volume;
  double get speed => _speed;
  PlayerPlaybackStatus get status => _status;
  bool get externalPlaybackActive => _externalPlaybackActive;

  /// テスト用: 直近の音源がライブとして読み込まれたか。
  bool get lastIsLive => _lastIsLive;

  /// テスト用: OS の再生要求を外部処理に切り替えているか。
  bool get remotePlayHandledExternally => _remotePlayHandledExternally;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Stream<int> get positionMsStream => _positionController.stream;

  @override
  Stream<int> get bufferedPositionMsStream =>
      _bufferedPositionController.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  Stream<void> get skipToNextRequestedStream => _skipNextController.stream;

  @override
  Stream<void> get skipToPreviousRequestedStream => _skipPrevController.stream;

  @override
  Stream<void> get pauseRequestedStream => _pauseRequestedController.stream;

  @override
  Stream<void> get playRequestedStream => _playRequestedController.stream;

  @override
  Stream<int> get seekRequestedStream => _seekRequestedController.stream;

  @override
  Stream<bool> get audioDuckingStream => _audioDuckingController.stream;

  @override
  bool get isAudioInterruptionActive => _interruption.isActive;

  @override
  void setRemotePlayHandledExternally(bool value) {
    _remotePlayHandledExternally = value;
  }

  @override
  Future<void> syncExternalPlayback({
    required YtmTrack track,
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int durationMs,
    required double speed,
    bool isLive = false,
  }) async {
    if (_disposed) return;
    if (throwOnExternalSync) {
      throw StateError('simulated external sync failure');
    }
    externalSyncCallCount++;
    _externalPlaybackActive = true;
    lastExternalSync = (
      track: track,
      status: status,
      positionMs: positionMs,
      durationMs: durationMs,
      speed: speed,
      isLive: isLive,
    );
    externalSyncedStatuses.add(status);
    if (status != PlayerPlaybackStatus.loading) {
      _interruption.updateExternal(
        playing: status == PlayerPlaybackStatus.playing,
      );
    }
  }

  @override
  void clearExternalPlayback() {
    clearExternalPlaybackCallCount++;
    if (_externalPlaybackActive) _interruption.reset();
    _externalPlaybackActive = false;
  }

  @override
  void cancelPendingInterruptionResume() {
    cancelInterruptionResumeCallCount++;
    _interruption.cancelResume();
  }

  @override
  int get currentPositionMs => _positionMs;

  @override
  int get currentBufferedPositionMs => _bufferedPositionMs;

  @override
  Future<void> setAudioSource({
    required String url,
    required YtmTrack track,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
    bool keepExternalPlayback = false,
    bool eagerPlay = false,
  }) async {
    if (_disposed) return;
    setSourceCallCount++;
    lastEagerPlay = eagerPlay;
    eagerPlayRequests.add(eagerPlay);
    final eagerPlaying = eagerPlay && playEagerlyDuringLoad && !isLive;
    if (eagerPlaying) {
      // Audio starts while the load is still in flight (#263).
      _durationMs = isLive ? 0 : (track.durationSeconds ?? 180) * 1000;
      _status = PlayerPlaybackStatus.playing;
      _emitState();
    }
    final gate = loadGate;
    if (gate != null) await gate.future;
    if (_disposed) return;
    lastKeepExternalPlayback = keepExternalPlayback;
    if (!keepExternalPlayback) _externalPlaybackActive = false;
    _lastLoadedUrl = url;
    _lastFallbackUrl = fallbackUrl;
    _lastHeaders = headers;
    _lastIsLive = isLive;
    _positionMs = initialPositionMs;
    _bufferedPositionMs = 0;
    _durationMs = isLive ? 0 : (track.durationSeconds ?? 180) * 1000;
    // An eagerly playing source stays playing when the load settles;
    // the state is reported again here, as the native backend does.
    if (!eagerPlaying || _status != PlayerPlaybackStatus.playing) {
      _status = PlayerPlaybackStatus.paused;
    }
    _emitState();
    _positionController.add(_positionMs);
    _bufferedPositionController.add(0);
    if (emitCompletedDuringSetAudioSource) {
      emitCompletedDuringSetAudioSource = false;
      _completedController.add(null);
    }
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    playCallCount++;
    if (playStartFailuresRemaining > 0) {
      playStartFailuresRemaining--;
      return;
    }
    // Already playing from an eager start: a no-op that emits
    // nothing, like just_audio (#263). Scoped to the eager
    // simulation so other tests keep the mock's emit-on-play shape.
    if (playEagerlyDuringLoad && _status == PlayerPlaybackStatus.playing) {
      return;
    }
    _status = PlayerPlaybackStatus.playing;
    _emitState();
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    pauseCallCount++;
    _interruption.cancelResume();
    _status = PlayerPlaybackStatus.paused;
    _emitState();
  }

  @override
  Future<void> seek(int positionMs) async {
    if (_disposed) return;
    seekCallCount++;
    if (seekDelays.isNotEmpty) {
      await Future<void>.delayed(seekDelays.removeAt(0));
    }
    if (_disposed) return;
    _positionMs = positionMs < 0 ? 0 : positionMs;
    _positionController.add(_positionMs);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (speed.isNaN || speed.isInfinite) return;
    _speed = speed.clamp(0.5, 2.0).toDouble();
  }

  /// テスト用: 実時間 [elapsedRealMs] 経過時の再生位置を現在速度で進める。
  void simulateAdvanceByRealMs(int elapsedRealMs) {
    if (_disposed || _status != PlayerPlaybackStatus.playing) return;
    final delta = (elapsedRealMs * _speed).round();
    final next = _durationMs > 0
        ? (_positionMs + delta).clamp(0, _durationMs)
        : (_positionMs + delta);
    simulatePosition(next);
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _status = PlayerPlaybackStatus.idle;
    _positionMs = 0;
    _bufferedPositionMs = 0;
    _emitState();
    _positionController.add(0);
    _bufferedPositionController.add(0);
  }

  /// テスト用: 再生エラーをシミュレートする。
  void simulateError(AppMessage message) {
    if (_disposed) return;
    _status = PlayerPlaybackStatus.error;
    _stateController.add(
      AudioBackendState(
        status: PlayerPlaybackStatus.error,
        durationMs: _durationMs,
        errorMessage: message,
      ),
    );
  }

  /// テスト用: OS のメディア操作からの一時停止要求をシミュレートする。
  void simulatePauseRequest() {
    if (_disposed) return;
    _interruption.end(mayResume: false);
    _interruption.cancelResume();
    _pauseRequestedController.add(null);
    if (!_externalPlaybackActive) {
      _status = PlayerPlaybackStatus.paused;
      _emitState();
    }
  }

  /// Simulates OS audio interruption pause begin (e.g. phone call / Siri).
  void simulateInterruptionPauseBegin() {
    if (_disposed) return;
    _interruption.begin(
      wasPlaying: _externalPlaybackActive
          ? _interruption.wasExternalPlaying
          : _status == PlayerPlaybackStatus.playing,
    );
    _pauseRequestedController.add(null);
    if (!_externalPlaybackActive) {
      _status = PlayerPlaybackStatus.paused;
      _emitState();
    }
  }

  /// Simulates OS audio interruption pause end.
  void simulateInterruptionPauseEnd() {
    if (_disposed) return;
    if (_interruption.end(mayResume: true)) {
      simulateRemotePlayRequest();
    }
  }

  /// Simulates a remote seek request from the OS lock screen / Control Center.
  void simulateRemoteSeekRequest(int positionMs) {
    if (_disposed) return;
    _seekRequestedController.add(positionMs);
  }

  /// Simulates OS audio ducking start/end while external playback is active.
  void simulateAudioDucking(bool ducked) {
    if (_disposed) return;
    _audioDuckingController.add(ducked);
  }

  /// テスト用: OS のメディア操作からの再生要求をシミュレートする。
  /// 外部処理中は要求を流すだけ、それ以外は実機と同じく直接再生する。
  void simulateRemotePlayRequest() {
    if (_disposed) return;
    if (_remotePlayHandledExternally) {
      _playRequestedController.add(null);
      return;
    }
    _status = PlayerPlaybackStatus.playing;
    _emitState();
  }

  /// テスト用: OS のメディア操作からの次へ要求をシミュレートする。
  void simulateSkipNextRequest() {
    if (_disposed) return;
    _skipNextController.add(null);
  }

  /// テスト用: OS のメディア操作からの前へ要求をシミュレートする。
  void simulateSkipPreviousRequest() {
    if (_disposed) return;
    _skipPrevController.add(null);
  }

  /// テスト用: 再生完了をシミュレートする。
  void simulateCompleted() {
    if (_disposed) return;
    _status = PlayerPlaybackStatus.completed;
    _emitState();
    _completedController.add(null);
  }

  /// テスト用: 状態だけを通知する（終了イベントは出さない）。曲の長さの
  /// 通知し直しなどで状態が変わる場合の再現用。
  void simulateStateOnly(PlayerPlaybackStatus status) {
    if (_disposed) return;
    _status = status;
    _emitState();
  }

  /// テスト用: 現在位置を進める。
  void simulatePosition(int positionMs) {
    if (_disposed) return;
    _positionMs = positionMs;
    _positionController.add(_positionMs);
  }

  /// Simulates a buffered playback position update for tests.
  void simulateBufferedPosition(int positionMs) {
    if (_disposed) return;
    _bufferedPositionMs = positionMs < 0 ? 0 : positionMs;
    if (!_bufferedPositionController.isClosed) {
      _bufferedPositionController.add(_bufferedPositionMs);
    }
  }

  /// テスト用: メタデータ由来の総再生時間を通知する。
  void simulateDuration(int durationMs) {
    if (_disposed) return;
    _durationMs = durationMs;
    _emitState();
  }

  void _emitState() {
    if (!_stateController.isClosed) {
      _stateController.add(
        AudioBackendState(status: _status, durationMs: _durationMs),
      );
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _stateController.close();
    await _positionController.close();
    await _bufferedPositionController.close();
    await _completedController.close();
    await _skipNextController.close();
    await _skipPrevController.close();
    await _pauseRequestedController.close();
    await _playRequestedController.close();
    await _seekRequestedController.close();
    await _audioDuckingController.close();
  }
}
