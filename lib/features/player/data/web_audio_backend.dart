import 'dart:async';

import '../../../core/app_message.dart';
import '../../lyrics/presentation/audio/local_audio_player.dart';
import '../../ytm/domain/ytm_models.dart';
import '../domain/player_models.dart';
import 'audio_backend.dart';

/// Web ブラウザ（Desktop / Mobile Safari）向け [AudioBackend]。
///
/// Safari WebKit での Ogg/Opus フォールバック、オーディオセッション解除、
/// 100〜250ms の `currentTime` 量子化補間を備えた [LocalAudioPlayer] を使用する。
class WebAudioBackend implements AudioBackend {
  WebAudioBackend({LocalAudioPlayer? player})
    : _player = player ?? createLocalAudioPlayer() {
    _player.onMetadataLoaded = (durationMs) {
      _durationMs = reconcileDurationMs(
        expectedMs: _expectedDurationMs,
        reportedMs: durationMs,
      );
      _emitState();
    };
    _player.onPlaybackStateChanged = (playing) {
      _status = playing
          ? PlayerPlaybackStatus.playing
          : PlayerPlaybackStatus.paused;
      if (playing) {
        _startPositionTicker();
      } else {
        _stopPositionTicker();
        _positionController.add(_player.currentPositionMs);
      }
      _emitState();
    };
    _player.onEnded = () {
      // Web ignores eagerPlay, so an ended event during a load can only
      // be the previous source finishing late; drop it (#263).
      if (_loadInFlight) return;
      _stopPositionTicker();
      _status = PlayerPlaybackStatus.completed;
      _emitState();
      if (!_completedController.isClosed) {
        _completedController.add(null);
      }
    };
    _player.onError = (message) {
      _stopPositionTicker();
      _status = PlayerPlaybackStatus.error;
      _errorMessage = message;
      _emitState();
    };
  }

  final LocalAudioPlayer _player;
  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _skipNextController = StreamController<void>.broadcast();
  final _skipPrevController = StreamController<void>.broadcast();
  final _pauseRequestedController = StreamController<void>.broadcast();

  Timer? _positionTimer;
  PlayerPlaybackStatus _status = PlayerPlaybackStatus.idle;
  int _expectedDurationMs = 0;
  int _durationMs = 0;
  AppMessage? _errorMessage;
  bool _disposed = false;

  /// Load generation and in-flight flag for the stale-completion guard
  /// above (#263). A superseded load must not clear a newer load's flag
  /// or report its state.
  int _loadGeneration = 0;
  bool _loadInFlight = false;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Stream<int> get positionMsStream => _positionController.stream;

  @override
  Stream<int> get bufferedPositionMsStream => const Stream.empty();

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  Stream<void> get skipToNextRequestedStream => _skipNextController.stream;

  @override
  Stream<void> get skipToPreviousRequestedStream => _skipPrevController.stream;

  @override
  Stream<void> get pauseRequestedStream => _pauseRequestedController.stream;

  // Web には OS のメディア操作からの再生要求を振り分ける経路が無い。
  final _playRequestedController = StreamController<void>.broadcast();

  @override
  Stream<void> get playRequestedStream => _playRequestedController.stream;

  @override
  Stream<int> get seekRequestedStream => const Stream.empty();

  @override
  Stream<bool> get audioDuckingStream => const Stream.empty();

  @override
  bool get isAudioInterruptionActive => false;

  @override
  void setRemotePlayHandledExternally(bool value) {}

  @override
  Future<void> syncExternalPlayback({
    required YtmTrack track,
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int durationMs,
    required double speed,
    bool isLive = false,
  }) async {}

  @override
  void clearExternalPlayback() {}

  @override
  void cancelPendingInterruptionResume() {}

  @override
  int get currentPositionMs => _player.currentPositionMs;

  @override
  int get currentBufferedPositionMs => 0;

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
    // eagerPlay is ignored: the caller still calls play() (#263).
    final generation = ++_loadGeneration;
    _loadInFlight = true;
    _stopPositionTicker();
    _errorMessage = null;
    _status = PlayerPlaybackStatus.loading;
    _expectedDurationMs = (track.durationSeconds ?? 0) * 1000;
    _durationMs = _expectedDurationMs;
    _emitState();

    try {
      await _player.loadUrl(url, fallbackUrl: fallbackUrl);
      if (_disposed || generation != _loadGeneration) return;

      final err = _player.lastErrorMessage;
      if (err != null) {
        _status = PlayerPlaybackStatus.error;
        _errorMessage = err;
        _emitState();
        return;
      }

      _durationMs = reconcileDurationMs(
        expectedMs: _expectedDurationMs,
        reportedMs: _player.durationMs,
      );
      if (initialPositionMs > 0) {
        _player.seekToMs(initialPositionMs);
      }
      _status = PlayerPlaybackStatus.paused;
      _emitState();
      _positionController.add(_player.currentPositionMs);
    } finally {
      if (generation == _loadGeneration) _loadInFlight = false;
    }
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    final started = await _player.play();
    if (started || _player.isPlaying) {
      _status = PlayerPlaybackStatus.playing;
      _errorMessage = null;
      _startPositionTicker();
      _emitState();
    } else if (_player.lastErrorMessage != null) {
      _status = PlayerPlaybackStatus.paused;
      _errorMessage = _player.lastErrorMessage;
      _emitState();
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    _player.pause();
    _stopPositionTicker();
    _status = PlayerPlaybackStatus.paused;
    _emitState();
    _positionController.add(_player.currentPositionMs);
  }

  @override
  Future<void> seek(int positionMs) async {
    if (_disposed) return;
    _player.seekToMs(positionMs);
    _positionController.add(_player.currentPositionMs);
  }

  @override
  Future<void> setVolume(double volume) async {
    _player.setVolume(volume);
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (_disposed || speed.isNaN || speed.isInfinite) return;
    _player.setPlaybackRate(speed.clamp(0.5, 2.0).toDouble());
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _loadGeneration++;
    _loadInFlight = false;
    _stopPositionTicker();
    _player.pause();
    _player.seekToMs(0);
    _status = PlayerPlaybackStatus.idle;
    _emitState();
    _positionController.add(0);
  }

  void _startPositionTicker() {
    _positionTimer ??= Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!_disposed && !_positionController.isClosed && _player.isPlaying) {
        _positionController.add(_player.currentPositionMs);
      }
    });
  }

  void _stopPositionTicker() {
    _positionTimer?.cancel();
    _positionTimer = null;
  }

  void _emitState() {
    if (!_stateController.isClosed) {
      _stateController.add(
        AudioBackendState(
          status: _status,
          durationMs: _durationMs,
          errorMessage: _errorMessage,
        ),
      );
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _loadGeneration++;
    _loadInFlight = false;
    _stopPositionTicker();
    _player.dispose();
    await _stateController.close();
    await _positionController.close();
    await _completedController.close();
    await _skipNextController.close();
    await _skipPrevController.close();
    await _pauseRequestedController.close();
    await _playRequestedController.close();
  }
}
