import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/tv_platform.dart';
import '../../ytm/domain/ytm_models.dart';
import '../data/cast_audio_backend.dart';
import '../data/cast_link.dart';
import '../domain/cast_models.dart';

/// Overridden in tests. Disabled in TV mode so the TV app never initializes
/// Cast sender controls.
final tvCastEnabledProvider = Provider<bool>(
  (ref) => tvCastEnabled && !ref.watch(isTvModeProvider),
);

final castLinkProvider = Provider<CastLink>((ref) {
  final link = createCastLink();
  ref.onDispose(link.dispose);
  return link;
});

/// Null when casting is not part of this build.
final castAudioBackendProvider = Provider<CastAudioBackend?>((ref) {
  if (!ref.watch(tvCastEnabledProvider)) return null;
  return CastAudioBackend(ref.watch(castLinkProvider).send);
});

class PlaybackTargetNotifier extends Notifier<PlaybackTarget> {
  @override
  PlaybackTarget build() => PlaybackTarget.phone;

  void set(PlaybackTarget target) {
    if (state != target) state = target;
  }
}

/// Where songs are being played. Written by `CastController` only.
final playbackTargetProvider =
    NotifierProvider<PlaybackTargetNotifier, PlaybackTarget>(
      PlaybackTargetNotifier.new,
    );

/// Addresses already looked up for the TV, so that picking a song that was
/// handed over in advance does not look it up again.
class CastStreamCache {
  CastStreamCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const int _max = 30;

  final DateTime Function() _now;
  final Map<String, YtmStreamInfo> _streams = {};

  /// Long enough to be handed over. An unknown expiry counts as too short.
  bool isFresh(YtmStreamInfo info) {
    final expiresAt = info.expiresAt;
    return expiresAt != null && expiresAt.difference(_now()) >= castMinUrlLife;
  }

  YtmStreamInfo? fresh(String videoId) {
    final info = _streams[videoId];
    return info != null && isFresh(info) ? info : null;
  }

  void put(String videoId, YtmStreamInfo info) {
    _streams
      ..remove(videoId)
      ..[videoId] = info;
    while (_streams.length > _max) {
      _streams.remove(_streams.keys.first);
    }
  }
}

final castStreamCacheProvider = Provider<CastStreamCache>(
  (ref) => CastStreamCache(),
);

/// Question shown when a station is started while casting. Holds the pending
/// answer, or null when nothing is asked.
class CastStationPromptNotifier extends Notifier<Completer<bool>?> {
  @override
  Completer<bool>? build() => null;

  /// Asks whether to leave the TV and play the station on the phone.
  Future<bool> ask() {
    answer(false);
    final prompt = Completer<bool>();
    state = prompt;
    return prompt.future;
  }

  void answer(bool value) {
    final prompt = state;
    if (prompt == null) return;
    state = null;
    if (!prompt.isCompleted) prompt.complete(value);
  }
}

final castStationPromptProvider =
    NotifierProvider<CastStationPromptNotifier, Completer<bool>?>(
      CastStationPromptNotifier.new,
    );
