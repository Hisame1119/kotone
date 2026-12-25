import 'dart:async';

import 'package:dio/dio.dart';

import '../../domain/player_models.dart';

/// One change between the audio and the video stream of the current track.
///
/// The other stream is loaded and lined up while the current one keeps
/// playing. Everything that can end this early (load errors, errors the engine
/// only reports through its state stream, a timeout, cancellation) meets here,
/// so each step has a single outcome to check. At most one exists at a time.
class MediaHandoff {
  MediaHandoff({required this.toVideo, required this.wantsPlay});

  /// Upper limit for loading the other stream once its URL is known.
  static const Duration loadTimeout = Duration(seconds: 15);

  /// Direction: true loads the video, false loads the audio.
  final bool toVideo;

  /// Whether sound should come out afterwards. Follows play and pause.
  bool wantsPlay;

  /// The current stream broke down; there is nothing to line up with.
  bool activeFailed = false;

  /// Position of the other stream after the last seek.
  int preparedPositionMs = 0;

  /// The streams are being exchanged. Only a new track, a station or a cast
  /// may stop it now.
  bool committing = false;

  final CancelToken token = CancelToken();
  final Completer<void> _ended = Completer<void>();
  final Completer<void> _done = Completer<void>();
  StreamSubscription<AudioBackendState>? _errors;
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  /// Cancelled or failed.
  bool get hasEnded => _ended.isCompleted;

  /// Completes when the whole change is over, however it went.
  Future<void> get done => _done.future;

  void watchErrors(Stream<AudioBackendState> states) {
    _errors = states.listen((event) {
      if (event.status == PlayerPlaybackStatus.error) _end();
    });
  }

  void cancel() {
    if (_done.isCompleted) return;
    _cancelled = true;
    _end();
  }

  void _end() {
    if (_ended.isCompleted) return;
    _ended.complete();
    token.cancel('media handoff ended');
  }

  /// Runs [step]. False when it failed, ran out of time or was cancelled; a
  /// step that is still running is then left behind.
  Future<bool> run(Future<void> Function() step, {Duration? limit}) async {
    if (hasEnded) return false;
    final timer = limit == null ? null : Timer(limit, _end);
    try {
      final finished = Future<void>.sync(step)
          .then<void>((_) {}, onError: (Object _) => _end());
      await Future.any([finished, _ended.future]);
    } finally {
      timer?.cancel();
    }
    return !hasEnded;
  }

  /// Waits for [duration] or the early end.
  Future<bool> pause(Duration duration) async {
    if (hasEnded) return false;
    final elapsed = Completer<void>();
    final timer = Timer(duration, elapsed.complete);
    await Future.any([elapsed.future, _ended.future]);
    timer.cancel();
    return !hasEnded;
  }

  /// Lets events that are already on their way arrive.
  Future<bool> drain() => pause(Duration.zero);

  void stopWatching() {
    final errors = _errors;
    _errors = null;
    if (errors != null) unawaited(errors.cancel());
  }

  void close() {
    stopWatching();
    if (!_done.isCompleted) _done.complete();
  }
}
