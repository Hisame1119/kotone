import 'dart:async';

import '../../../core/app_message.dart';
import '../../player/data/audio_backend.dart';
import '../../player/domain/player_models.dart';
import '../../ytm/domain/ytm_models.dart';
import '../domain/cast_models.dart';

/// Plays songs on the TV through the receiver page.
///
/// The TV reports its state every second and on every change. In between, the
/// position is advanced by the local clock.
class CastAudioBackend implements AudioBackend {
  CastAudioBackend(this._send, {int Function()? nowMs})
    : _nowMs = nowMs ?? _monotonicMs;

  static final Stopwatch _clock = Stopwatch()..start();
  static int _monotonicMs() => _clock.elapsedMilliseconds;

  /// How long a reported position that contradicts a seek is ignored.
  static const int _seekGuardMs = 1500;
  static const Duration _tick = Duration(milliseconds: 100);

  final Future<bool> Function(Map<String, Object?> message) _send;
  final int Function() _nowMs;

  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _loadController = StreamController<CastItem>.broadcast(sync: true);
  // Synchronous, so that the player switches to the new song before it sees
  // the state and position that belong to it.
  final _itemController = StreamController<CastItemChange>.broadcast(
    sync: true,
  );

  static int _serial = 0;
  static final String _run = DateTime.now().millisecondsSinceEpoch
      .toRadixString(36);
  static String newKey() => '$_run-${++_serial}';

  CastItem? _current;
  String? _currentKey;

  /// Everything handed over since the last load. The TV may move to an item
  /// just as the phone takes it off the list.
  final Map<String, CastItem> _issued = {};
  PlayerPlaybackStatus _status = PlayerPlaybackStatus.idle;
  int _positionMs = 0;
  int _positionAt = 0;
  int _durationMs = 0;
  int? _seekTargetMs;
  int _seekAt = 0;
  bool _finishedWhileAway = false;
  bool _frozen = false;
  bool _released = false;

  /// Key of the load currently being handed to the TV, or null (#263).
  /// Cast ignores eagerPlay and loads with play: false, so an `ended`
  /// report during the load can only be the previous song finishing late
  /// and is dropped instead of advancing the new song.
  String? _loadingKey;
  Timer? _ticker;

  /// The item the TV is on, as far as the phone knows.
  CastItem? get currentItem => _current;

  /// A song was loaded from the phone. The TV has dropped its list.
  Stream<CastItem> get loads => _loadController.stream;

  /// The TV moved on by itself.
  Stream<CastItemChange> get itemChanges => _itemController.stream;

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Stream<int> get positionMsStream => _positionController.stream;

  @override
  Stream<int> get bufferedPositionMsStream => const Stream.empty();

  @override
  Stream<void> get completedStream => _completedController.stream;

  // The lock screen does not control the TV.
  @override
  Stream<void> get skipToNextRequestedStream => const Stream.empty();

  @override
  Stream<void> get skipToPreviousRequestedStream => const Stream.empty();

  @override
  Stream<void> get pauseRequestedStream => const Stream.empty();

  @override
  Stream<void> get playRequestedStream => const Stream.empty();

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
  int get currentBufferedPositionMs => 0;

  @override
  int get currentPositionMs {
    if (_status != PlayerPlaybackStatus.playing || _frozen) return _positionMs;
    final now = _positionMs + (_nowMs() - _positionAt);
    return _durationMs > 0 && now > _durationMs ? _durationMs : now;
  }

  /// Follows a `state` or `rejected` message from the TV. [returning] is true
  /// for the first one after the connection was lost.
  void handleMessage(Map<String, Object?> message, {bool returning = false}) {
    final key = message['key'];
    if (message['type'] == 'rejected') {
      if (key == _currentKey && key != null) _setError();
      return;
    }
    if (message['type'] != 'state' || key is! String) return;
    if (_loadingKey != null && message['status'] == 'ended') return;
    if (_currentKey == null) return;
    _frozen = false;
    if (key != _currentKey && !_moveTo(key)) return;

    final position = _int(message['pos']);
    final duration = _int(message['dur']);
    if (duration > 0) _durationMs = duration;
    final target = _seekTargetMs;
    final contradictsSeek =
        target != null &&
        _nowMs() - _seekAt < _seekGuardMs &&
        (position - target).abs() > 2000;
    if (!contradictsSeek) {
      _seekTargetMs = null;
      _positionMs = position;
      _positionAt = _nowMs();
    }
    switch (message['status']) {
      case 'loading':
        _setStatus(PlayerPlaybackStatus.loading);
      case 'playing':
        _setStatus(PlayerPlaybackStatus.playing);
      case 'paused':
        _setStatus(PlayerPlaybackStatus.paused);
      case 'ended' when returning:
        // The TV ran out of songs while the phone was away. Wait for the user
        // instead of starting the next one by surprise.
        _finishedWhileAway = true;
        _setStatus(PlayerPlaybackStatus.paused);
      case 'ended':
        if (_status == PlayerPlaybackStatus.completed) return;
        _setStatus(PlayerPlaybackStatus.completed);
        _completedController.add(null);
      case 'error':
        _setError();
    }
  }

  bool _moveTo(String key) {
    final current = _current!;
    final repeated = castBaseKey(key) == castBaseKey(_currentKey!);
    final next = repeated ? current : _issued[key];
    if (next == null) return false;
    _currentKey = key;
    _current = next;
    _seekTargetMs = null;
    _durationMs = 0;
    _positionMs = 0;
    _positionAt = _nowMs();
    _status = PlayerPlaybackStatus.idle;
    _itemController.add(CastItemChange(item: next, repeated: repeated));
    return true;
  }

  static int _int(Object? value) =>
      value is num && value.isFinite && value > 0 ? value.round() : 0;

  void _setStatus(PlayerPlaybackStatus status) {
    _status = status;
    _stateController.add(
      AudioBackendState(status: status, durationMs: _durationMs),
    );
    _positionController.add(currentPositionMs);
    if (status == PlayerPlaybackStatus.playing) {
      _ticker ??= Timer.periodic(
        _tick,
        (_) => _positionController.add(currentPositionMs),
      );
    } else {
      _stopTicker();
    }
  }

  void _setError() {
    _status = PlayerPlaybackStatus.error;
    _stopTicker();
    _stateController.add(
      AudioBackendState(
        status: PlayerPlaybackStatus.error,
        durationMs: _durationMs,
        errorMessage: const AppMessage(AppMessageKind.castPlaybackFailed),
      ),
    );
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  /// Holds the last known position while the connection is lost.
  void freeze() {
    _positionMs = currentPositionMs;
    _frozen = true;
    _stopTicker();
  }

  /// Stops controlling the TV because somebody else uses it now. Applies until
  /// the next song is loaded.
  void release() => _released = true;

  Future<bool> _command(Map<String, Object?> message) =>
      _released ? Future.value(false) : _send(message);

  /// Whether a key reported by the TV belongs to the current list.
  bool knows(Object? key) {
    final current = _currentKey;
    if (key is! String || current == null) return false;
    return castBaseKey(key) == castBaseKey(current) || _issued.containsKey(key);
  }

  /// True once after the TV finished its list while the phone was away.
  bool takeFinishedWhileAway() {
    final value = _finishedWhileAway;
    _finishedWhileAway = false;
    return value;
  }

  /// Hands over what follows the current song.
  Future<bool> setUpcoming(List<CastItem> items, {bool loop = false}) {
    final after = _currentKey;
    if (after == null) return Future.value(false);
    for (final item in items) {
      _issued[item.key] = item;
    }
    return _send({
      'type': 'upcoming',
      'after': after,
      'items': [for (final item in items) item.toMessage()],
      'loop': loop,
    });
  }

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
    final source = isLive
        ? null
        : CastSource.fromUrl(url, fallback: fallbackUrl);
    if (source == null) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.castPlaybackFailed),
      );
    }
    final item = CastItem(key: newKey(), track: track, source: source);
    _released = false;
    _current = item;
    _currentKey = item.key;
    _issued.clear();
    _finishedWhileAway = false;
    _frozen = false;
    _seekTargetMs = null;
    _durationMs = (track.durationSeconds ?? 0) * 1000;
    _positionMs = initialPositionMs;
    _positionAt = _nowMs();
    _loadingKey = item.key;
    _setStatus(PlayerPlaybackStatus.loading);
    try {
      final sent = await _send({
        'type': 'load',
        'item': item.toMessage(),
        'pos': initialPositionMs,
        // eagerPlay is ignored: the caller still calls play() (#263).
        'play': false,
      });
      if (!sent) {
        throw const AppMessageException(
          AppMessage(AppMessageKind.castPlaybackFailed),
        );
      }
      if (identical(_current, item)) _loadController.add(item);
    } finally {
      if (_loadingKey == item.key) _loadingKey = null;
    }
  }

  @override
  Future<void> play() => _command({'type': 'play'});

  @override
  Future<void> pause() => _command({'type': 'pause'});

  @override
  Future<void> seek(int positionMs) async {
    _finishedWhileAway = false;
    _positionMs = positionMs;
    _positionAt = _nowMs();
    _seekTargetMs = positionMs;
    _seekAt = _nowMs();
    _positionController.add(positionMs);
    await _command({'type': 'seek', 'pos': positionMs});
  }

  /// The TV has its own volume.
  @override
  Future<void> setVolume(double volume) async {}

  /// Songs always play at normal speed on the TV.
  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> stop() async {
    reset();
    await _command({'type': 'stop'});
  }

  /// Forgets the current song without telling the TV.
  void reset() {
    _current = null;
    _currentKey = null;
    _loadingKey = null;
    _issued.clear();
    _finishedWhileAway = false;
    _frozen = false;
    _seekTargetMs = null;
    _durationMs = 0;
    _positionMs = 0;
    _setStatus(PlayerPlaybackStatus.idle);
  }

  @override
  Future<void> dispose() async {
    _stopTicker();
    await _stateController.close();
    await _positionController.close();
    await _completedController.close();
    await _loadController.close();
    await _itemController.close();
  }
}
