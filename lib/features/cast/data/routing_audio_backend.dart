import 'dart:async';

import '../../player/data/audio_backend.dart';
import '../../player/domain/player_models.dart';
import '../../ytm/domain/ytm_models.dart';
import 'cast_audio_backend.dart';

/// Sends commands to the phone or the TV, and passes on events of that side
/// only.
class RoutingAudioBackend implements AudioBackend {
  RoutingAudioBackend(this.phone, this.tv);

  final AudioBackend phone;
  final CastAudioBackend tv;

  bool _useTv = false;
  bool get useTv => _useTv;

  AudioBackend get _active => _useTv ? tv : phone;

  /// Changes the side. The caller stops the old one and loads the new one.
  void select({required bool useTv}) => _useTv = useTv;

  Stream<T> _merge<T>(Stream<T> Function(AudioBackend) pick) {
    final subs = <StreamSubscription<T>>[];
    late final StreamController<T> out;
    out = StreamController<T>.broadcast(
      sync: true,
      onListen: () {
        for (final side in <AudioBackend>[phone, tv]) {
          subs.add(
            pick(side).listen((event) {
              if (identical(side, _active)) out.add(event);
            }),
          );
        }
      },
      onCancel: () async {
        final old = [...subs];
        subs.clear();
        for (final sub in old) {
          await sub.cancel();
        }
      },
    );
    return out.stream;
  }

  @override
  late final Stream<AudioBackendState> stateStream = _merge(
    (b) => b.stateStream,
  );

  @override
  late final Stream<int> positionMsStream = _merge((b) => b.positionMsStream);

  @override
  late final Stream<int> bufferedPositionMsStream = _merge(
    (b) => b.bufferedPositionMsStream,
  );

  @override
  late final Stream<void> completedStream = _merge((b) => b.completedStream);

  @override
  late final Stream<void> skipToNextRequestedStream = _merge(
    (b) => b.skipToNextRequestedStream,
  );

  @override
  late final Stream<void> skipToPreviousRequestedStream = _merge(
    (b) => b.skipToPreviousRequestedStream,
  );

  @override
  late final Stream<void> pauseRequestedStream = _merge(
    (b) => b.pauseRequestedStream,
  );

  @override
  late final Stream<void> playRequestedStream = _merge(
    (b) => b.playRequestedStream,
  );

  @override
  late final Stream<int> seekRequestedStream = _merge(
    (b) => b.seekRequestedStream,
  );

  @override
  late final Stream<bool> audioDuckingStream = _merge(
    (b) => b.audioDuckingStream,
  );

  @override
  bool get isAudioInterruptionActive => _active.isAudioInterruptionActive;

  /// Always goes to the phone, which is the only side the OS controls.
  @override
  void setRemotePlayHandledExternally(bool value) =>
      phone.setRemotePlayHandledExternally(value);

  @override
  Future<void> syncExternalPlayback({
    required YtmTrack track,
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int durationMs,
    required double speed,
    bool isLive = false,
  }) async {
    if (_useTv) return;
    await phone.syncExternalPlayback(
      track: track,
      status: status,
      positionMs: positionMs,
      durationMs: durationMs,
      speed: speed,
      isLive: isLive,
    );
  }

  @override
  void clearExternalPlayback() => phone.clearExternalPlayback();

  @override
  void cancelPendingInterruptionResume() =>
      phone.cancelPendingInterruptionResume();

  @override
  int get currentPositionMs => _active.currentPositionMs;

  @override
  int get currentBufferedPositionMs => _active.currentBufferedPositionMs;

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
  }) => _active.setAudioSource(
    url: url,
    track: track,
    headers: headers,
    initialPositionMs: initialPositionMs,
    fallbackUrl: fallbackUrl,
    isLive: isLive,
    keepExternalPlayback: keepExternalPlayback,
    // Forwarded so the phone side can start eagerly; the TV side ignores it.
    eagerPlay: eagerPlay,
  );

  @override
  Future<void> play() => _active.play();

  @override
  Future<void> pause() => _active.pause();

  @override
  Future<void> seek(int positionMs) => _active.seek(positionMs);

  /// Kept on the phone too, so that it applies again after disconnecting.
  @override
  Future<void> setVolume(double volume) => phone.setVolume(volume);

  @override
  Future<void> setSpeed(double speed) => phone.setSpeed(speed);

  @override
  Future<void> stop() => _active.stop();

  @override
  Future<void> dispose() async {
    await phone.dispose();
    await tv.dispose();
  }
}
