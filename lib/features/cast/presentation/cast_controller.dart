import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/diagnostics/device_log.dart';
import '../../player/domain/player_models.dart';
import '../../player/presentation/providers/playback_owner_provider.dart';
import '../../player/presentation/providers/player_providers.dart';
import '../../station/presentation/controllers/station_controller.dart';
import '../data/cast_audio_backend.dart';
import '../data/cast_link.dart';
import '../data/routing_audio_backend.dart';
import '../domain/cast_models.dart';
import 'cast_providers.dart';
import 'cast_queue_sync.dart';

enum CastNoticeKind { connectFailed, lost }

/// A one-off message for the user. A new instance is shown even when the kind
/// is the same as before.
class CastNotice {
  CastNotice(this.kind);

  final CastNoticeKind kind;
}

@immutable
class CastState {
  const CastState({
    this.available,
    this.devices = const [],
    this.device,
    this.tvOffsetMs = 0,
    this.notice,
  });

  /// Null until the first try. False when this device cannot cast.
  final bool? available;
  final List<CastDevice> devices;

  /// The TV in use, or the one being connected to.
  final CastDevice? device;

  /// Lyrics timing of [device].
  final int tvOffsetMs;
  final CastNotice? notice;

  CastState copyWith({
    bool? available,
    List<CastDevice>? devices,
    CastDevice? device,
    bool clearDevice = false,
    int? tvOffsetMs,
    CastNotice? notice,
  }) => CastState(
    available: available ?? this.available,
    devices: devices ?? this.devices,
    device: clearDevice ? null : device ?? this.device,
    tvOffsetMs: tvOffsetMs ?? this.tvOffsetMs,
    notice: notice ?? this.notice,
  );
}

/// Connects to a TV, follows the connection and moves playback between the
/// phone and the TV.
class CastController extends Notifier<CastState> {
  static const int minTvOffsetMs = -2000;
  static const int maxTvOffsetMs = 2000;
  static const Duration connectTimeout = Duration(seconds: 20);

  /// How long to wait for the SDK to reconnect in the foreground. It is not
  /// forced from here: that would reopen Kotone on a TV where somebody just
  /// closed it.
  static const Duration reconnectTimeout = Duration(seconds: 15);
  static const Duration _helloInterval = Duration(seconds: 1);
  static const String _offsetKeyPrefix = 'cast_tv_lyrics_offset_ms::';

  late CastLink _link;
  late CastAudioBackend _tv;
  final _subs = <StreamSubscription<Object?>>[];
  AppLifecycleListener? _lifecycle;
  Completer<bool>? _connecting;
  bool _sawConnecting = false;
  Timer? _helloTimer;
  Timer? _lostTimer;
  bool _foreground = true;
  bool _ready = false;

  @override
  CastState build() {
    ref.onDispose(_dispose);
    return const CastState();
  }

  PlaybackTarget get _target => ref.read(playbackTargetProvider);
  void _setTarget(PlaybackTarget target) =>
      ref.read(playbackTargetProvider.notifier).set(target);

  void _dispose() {
    _helloTimer?.cancel();
    _lostTimer?.cancel();
    _lifecycle?.dispose();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
  }

  /// Sets up the Cast SDK and finds out whether this device can cast.
  Future<bool> prepare() async {
    if (_ready) return true;
    final tv = ref.read(castAudioBackendProvider);
    if (tv == null) return false;
    _tv = tv;
    _link = ref.read(castLinkProvider);
    final ok = await _link.initialize();
    if (!ref.mounted) return false;
    if (state.available != ok) state = state.copyWith(available: ok);
    if (ok && !_ready) {
      _ready = true;
      _listen();
    }
    return ok;
  }

  /// Looks for TVs. iOS asks for the local network permission here, so this
  /// runs only when the user opens the list.
  Future<void> startSearch() async {
    if (await prepare()) await _link.startDiscovery();
  }

  void _listen() {
    _subs
      ..add(_link.devices.listen((d) => state = state.copyWith(devices: d)))
      ..add(_link.stateChanges.listen(_onLink))
      ..add(_link.messages.listen(_onMessage));
    try {
      _lifecycle = AppLifecycleListener(onStateChange: onLifecycle);
    } catch (_) {
      // Some unit tests have no WidgetsBinding.
    }
  }

  Future<void> stopSearch() async {
    if (_ready && _target.isPhone) await _link.stopDiscovery();
  }

  Future<void> connect(CastDevice device) async {
    if (!_ready) return;
    if (!_target.isPhone) {
      if (device == state.device) return;
      await disconnect();
      if (!ref.mounted) return;
    }
    final done = Completer<bool>();
    _connecting = done;
    _sawConnecting = false;
    state = state.copyWith(device: device, tvOffsetMs: 0);
    _setTarget(PlaybackTarget.connecting);
    final offset = await _loadOffset(device);
    if (!ref.mounted || !identical(_connecting, done)) return;
    state = state.copyWith(tvOffsetMs: offset);
    _helloTimer = Timer.periodic(_helloInterval, (_) => _hello());
    var ok = false;
    try {
      if (await _link.connect(device)) {
        ok = await done.future.timeout(connectTimeout, onTimeout: () => false);
      }
    } catch (e) {
      DeviceLog.write('cast', 'connect failed kind=${e.runtimeType}');
    }
    if (!ref.mounted || !identical(_connecting, done)) return;
    _connecting = null;
    _helloTimer?.cancel();
    DeviceLog.write('cast', 'connect ok=$ok');
    if (!ok) {
      _setTarget(PlaybackTarget.phone);
      state = state.copyWith(
        clearDevice: true,
        notice: CastNotice(CastNoticeKind.connectFailed),
      );
      await _endLink();
      return;
    }
    final player = ref.read(playerControllerProvider);
    final stationPlays =
        ref.read(playbackOwnerProvider) == PlaybackOwner.station;
    await _movePlayback(
      toTv: true,
      resume: stationPlays
          ? ref.read(stationControllerProvider).isPlaying
          : player.isPlaying || player.status == PlayerPlaybackStatus.loading,
    );
  }

  /// Leaves the TV. The phone stays paused at the same position.
  Future<void> disconnect() async {
    if (!_ready || _target.isPhone) return;
    // Let a pending attempt end now instead of at its timeout.
    _finishConnecting(false);
    _connecting = null;
    _helloTimer?.cancel();
    _lostTimer?.cancel();
    if (_target.isCast) {
      await _movePlayback(toTv: false, resume: false);
    } else {
      _setTarget(PlaybackTarget.phone);
    }
    if (!ref.mounted) return;
    state = state.copyWith(clearDevice: true);
    await _endLink();
  }

  void _hello() => unawaited(_link.send({'type': 'hello'}));

  void _sendTvOffset() =>
      unawaited(_link.send({'type': 'tvOffset', 'ms': state.tvOffsetMs}));

  Future<void> _endLink({bool closeReceiver = true}) async {
    try {
      await _link.disconnect(closeReceiver: closeReceiver);
    } catch (e) {
      DeviceLog.write('cast', 'disconnect failed kind=${e.runtimeType}');
    }
  }

  Future<void> _movePlayback({required bool toTv, required bool resume}) async {
    final backend = ref.read(audioBackendProvider);
    if (toTv) _sendTvOffset();
    await ref
        .read(playerControllerProvider.notifier)
        .switchPlaybackTarget(
          resume: resume,
          select: () {
            if (backend is RoutingAudioBackend) backend.select(useTv: toTv);
            _setTarget(toTv ? PlaybackTarget.cast : PlaybackTarget.phone);
            final sync = ref.read(castQueueSyncProvider);
            toTv ? sync.start() : sync.stop();
          },
        );
  }

  void _onLink(CastLinkState link) {
    DeviceLog.write(
      'cast',
      'link=${link.name} target=${_target.name} foreground=$_foreground',
    );
    switch (link) {
      case CastLinkState.connecting:
        _sawConnecting = true;
      case CastLinkState.connected:
        if (_target.isPhone) {
          // Came back after it was given up. Do not leave the TV playing.
          unawaited(_endLink());
        } else {
          _hello();
        }
      case CastLinkState.disconnected:
        if (_target == PlaybackTarget.connecting) {
          if (_sawConnecting) _finishConnecting(false);
        } else if (_target == PlaybackTarget.cast) {
          _tv.freeze();
          _setTarget(PlaybackTarget.reconnecting);
          if (_foreground) _startLostTimer();
        }
    }
  }

  void _finishConnecting(bool ok) {
    final done = _connecting;
    if (done != null && !done.isCompleted) done.complete(ok);
  }

  @visibleForTesting
  void onLifecycle(AppLifecycleState lifecycle) {
    _foreground = lifecycle == AppLifecycleState.resumed;
    if (_target == PlaybackTarget.reconnecting) {
      // Losing the connection in the background is normal on iOS. The time
      // counts only while the app is open.
      _lostTimer?.cancel();
      if (_foreground) _startLostTimer();
    } else if (_foreground && _target == PlaybackTarget.cast) {
      _hello();
    }
  }

  void _startLostTimer() {
    _lostTimer?.cancel();
    _lostTimer = Timer(reconnectTimeout, () => unawaited(_giveUp()));
  }

  Future<void> _giveUp({bool closeReceiver = true}) async {
    if (_target != PlaybackTarget.reconnecting) return;
    DeviceLog.write('cast', 'reconnect gave up');
    _lostTimer?.cancel();
    await _movePlayback(toTv: false, resume: false);
    if (!ref.mounted) return;
    state = state.copyWith(
      clearDevice: true,
      notice: CastNotice(CastNoticeKind.lost),
    );
    await _endLink(closeReceiver: closeReceiver);
  }

  void _onMessage(Map<String, Object?> message) {
    switch (_target) {
      case PlaybackTarget.phone:
        return;
      case PlaybackTarget.connecting:
        if (message['type'] == 'state') _finishConnecting(true);
      case PlaybackTarget.cast:
        _tv.handleMessage(message);
      case PlaybackTarget.reconnecting:
        if (message['type'] == 'state') _onReturn(message);
    }
  }

  /// First state after the connection came back.
  void _onReturn(Map<String, Object?> message) {
    final key = message['key'];
    final hasSong = _tv.currentItem != null;
    if (hasSong && key != null && !_tv.knows(key)) {
      // Somebody else started something on this TV. Leave it alone.
      _tv.release();
      unawaited(_giveUp(closeReceiver: false));
      return;
    }
    _lostTimer?.cancel();
    _setTarget(PlaybackTarget.cast);
    if (hasSong && key == null) {
      // The page was reopened and lost its song.
      final resume = ref.read(playerControllerProvider).isPlaying;
      unawaited(_movePlayback(toTv: true, resume: resume));
      return;
    }
    _sendTvOffset();
    _tv.handleMessage(message, returning: true);
    ref.read(castQueueSyncProvider).resend();
  }

  String _offsetKey(CastDevice device) => '$_offsetKeyPrefix${device.id}';

  Future<int> _loadOffset(CastDevice device) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_offsetKey(device)) ?? 0;
      return saved.clamp(minTvOffsetMs, maxTvOffsetMs);
    } catch (_) {
      return 0;
    }
  }

  /// Lyrics timing of the TV in use. Positive shows lyrics earlier.
  Future<void> setTvOffsetMs(int offsetMs) async {
    final device = state.device;
    if (device == null || !_target.isCast) return;
    final value = offsetMs.clamp(minTvOffsetMs, maxTvOffsetMs);
    state = state.copyWith(tvOffsetMs: value);
    _sendTvOffset();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value == 0) {
        await prefs.remove(_offsetKey(device));
      } else {
        await prefs.setInt(_offsetKey(device), value);
      }
    } catch (_) {
      // Kept for this session only.
    }
  }
}

final castControllerProvider = NotifierProvider<CastController, CastState>(
  CastController.new,
);
