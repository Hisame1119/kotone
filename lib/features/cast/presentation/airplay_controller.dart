import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../player/domain/player_models.dart';
import '../../player/presentation/providers/playback_owner_provider.dart';
import '../../player/presentation/providers/player_providers.dart';
import '../../settings/presentation/providers/app_locale_provider.dart';
import '../../settings/presentation/providers/playback_speed_provider.dart';
import '../data/airplay_display_bridge.dart';
import 'cast_providers.dart';

/// Whether AirPlay features are available in this build and platform.
final airPlaySupportedProvider = Provider<bool>(
  (ref) =>
      ref.watch(tvCastEnabledProvider) &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS,
);

/// Injectable bridge for AirPlay external display and route picker.
final airPlayDisplayBridgeProvider = Provider<AirPlayDisplayBridge>((ref) {
  final bridge = MethodChannelAirPlayDisplayBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});

/// True while the lyrics screen is showing on an external display via AirPlay.
final airPlayExternalDisplayShowingProvider = Provider<bool>(
  (ref) => ref.watch(
    airPlayControllerProvider.select((s) => s.externalScreenShowing),
  ),
);

/// Synchronizes playback state to the iOS external display lyrics screen and
/// pauses playback when AirPlay disconnects.
///
/// While the iPhone is locked, the external display may disconnect while
/// AirPlay audio remains active; playback continues in that case and pauses
/// only if AirPlay audio also drops.
class AirPlayController extends Notifier<AirPlayDisplayStatus> {
  static const Duration _positionSyncInterval = Duration(milliseconds: 500);

  late AirPlayDisplayBridge _bridge;
  StreamSubscription<AirPlayDisplayStatus>? _statusSub;
  ValueNotifier<int>? _positionNotifier;
  Timer? _positionTimer;
  bool _watchingAirPlayAfterLock = false;
  int? _lastSentPositionMs;

  @override
  AirPlayDisplayStatus build() {
    _watchingAirPlayAfterLock = false;
    _lastSentPositionMs = null;
    _statusSub?.cancel();
    _statusSub = null;
    _positionNotifier?.removeListener(_onPositionNotifierChanged);
    _positionNotifier = null;
    _positionTimer?.cancel();
    _positionTimer = null;

    if (!ref.watch(airPlaySupportedProvider)) {
      return const AirPlayDisplayStatus();
    }

    _bridge = ref.watch(airPlayDisplayBridgeProvider);
    _statusSub = _bridge.statusChanges.listen(_onStatus);
    final positionNotifier = ref.watch(playerPositionNotifierProvider);
    _positionNotifier = positionNotifier;
    positionNotifier.addListener(_onPositionNotifierChanged);

    ref
      ..listen(
        playerControllerProvider.select(
          (s) => (s.currentTrack, s.lyricsOutcome),
        ),
        (_, _) {
          if (state.externalScreenShowing) _sendSong();
        },
      )
      ..listen(
        playerControllerProvider.select(
          (s) =>
              (s.status, s.usesVideoLyricsTiming, s.activeVideoLyricsOffsetMs),
        ),
        (prev, next) {
          final status = next.$1;
          if (status == PlayerPlaybackStatus.paused ||
              status == PlayerPlaybackStatus.idle) {
            _watchingAirPlayAfterLock = false;
          }
          if (state.externalScreenShowing) _sendPosition();
        },
      )
      ..listen(
        lyricsSettingsProvider.select(
          (s) => (s.globalOffsetMs, s.offsetMs, s.videoOffsetMs),
        ),
        (_, _) {
          if (state.externalScreenShowing) _sendPosition();
        },
      )
      ..listen(playbackSpeedProvider, (_, _) {
        if (state.externalScreenShowing) _sendPosition();
      })
      ..listen(playbackOwnerProvider, (_, _) {
        if (state.externalScreenShowing) _sendSong();
      })
      ..listen(appLocaleProvider, (_, _) {
        if (state.externalScreenShowing) _sendSong();
      });

    _positionTimer = Timer.periodic(_positionSyncInterval, (_) {
      if (!state.externalScreenShowing) return;
      if (ref.read(playbackOwnerProvider) != PlaybackOwner.song) return;
      if (ref.read(playerControllerProvider).isPlaying) {
        _sendPosition();
      }
    });

    ref.onDispose(() {
      _positionTimer?.cancel();
      _positionTimer = null;
      _positionNotifier?.removeListener(_onPositionNotifierChanged);
      _positionNotifier = null;
      unawaited(_statusSub?.cancel());
      _statusSub = null;
    });

    scheduleMicrotask(_enable);
    return const AirPlayDisplayStatus();
  }

  void _onPositionNotifierChanged() {
    if (!ref.mounted || !state.externalScreenShowing) return;
    if (ref.read(playbackOwnerProvider) != PlaybackOwner.song) return;
    final player = ref.read(playerControllerProvider);
    final posMs = _positionNotifier?.value ?? 0;
    if (!player.isPlaying) {
      if (posMs != _lastSentPositionMs) {
        _sendPosition();
      }
    }
  }

  Future<void> _enable() async {
    final initial = await _bridge.enable();
    if (!ref.mounted) return;
    state = initial;
    if (initial.externalScreenShowing) {
      _sendSong();
    }
  }

  void _onStatus(AirPlayDisplayStatus next) {
    if (!ref.mounted) return;
    final prev = state;
    if (prev == next) return;
    state = next;

    if (!prev.externalScreenShowing && next.externalScreenShowing) {
      _watchingAirPlayAfterLock = false;
      _sendSong();
      return;
    }

    if (prev.externalScreenShowing && !next.externalScreenShowing) {
      if (next.airPlayAudioActive) {
        // Screen ended while AirPlay audio continues (e.g. phone locked).
        // Keep playing, and watch for AirPlay audio dropping later.
        _watchingAirPlayAfterLock = true;
      } else {
        _watchingAirPlayAfterLock = false;
        _pauseOnDisconnect();
      }
      return;
    }

    if (prev.airPlayAudioActive &&
        !next.airPlayAudioActive &&
        (next.externalScreenShowing || _watchingAirPlayAfterLock)) {
      _watchingAirPlayAfterLock = false;
      _pauseOnDisconnect();
    }
  }

  void _pauseOnDisconnect() {
    if (!ref.read(playbackTargetProvider).isPhone) return;
    if (ref.read(playbackOwnerProvider) != PlaybackOwner.song) return;
    final player = ref.read(playerControllerProvider);
    if (!player.isPlaying && player.status != PlayerPlaybackStatus.loading) {
      return;
    }
    unawaited(ref.read(playerControllerProvider.notifier).pauseIfPlaying());
  }

  int _effectiveLyricsOffsetMs(
    PlayerQueueState player,
    LyricsSettingsState lyricsSettings,
  ) =>
      lyricsSettings.effectiveOffsetMsFor(video: player.usesVideoLyricsTiming) +
      player.activeVideoLyricsOffsetMs;

  void _sendSong() {
    final localeKey = ref.read(appLocaleProvider).storageKey;
    if (ref.read(playbackOwnerProvider) != PlaybackOwner.song) {
      // Stations are out of scope for TV casting (#162); show idle on TV.
      unawaited(
        _bridge.sendSong({'title': '', 'artist': '', 'locale': localeKey}),
      );
      _sendPosition();
      return;
    }
    final player = ref.read(playerControllerProvider);
    final track = player.currentTrack;
    final document = player.lyricsOutcome?.document;
    final art = Uri.tryParse(track?.artworkUrl ?? '');
    final safeArt = art != null && art.isScheme('https') ? '$art' : null;
    unawaited(
      _bridge.sendSong({
        'title': track?.title ?? '',
        'artist': track?.artist ?? '',
        'artworkUrl': ?safeArt,
        'locale': localeKey,
        'lyrics': ?document?.toJson(),
      }),
    );
    _sendPosition();
  }

  void _sendPosition() {
    if (ref.read(playbackOwnerProvider) != PlaybackOwner.song) {
      _lastSentPositionMs = 0;
      unawaited(
        _bridge.sendPosition({
          'ms': 0,
          'playing': false,
          'paused': false,
          'offset': 0,
          'speed': 1.0,
        }),
      );
      return;
    }
    final player = ref.read(playerControllerProvider);
    final lyricsSettings = ref.read(lyricsSettingsProvider);
    final posMs = ref.read(playerPositionNotifierProvider).value;
    final speed = ref.read(playbackSpeedProvider);
    _lastSentPositionMs = posMs;
    unawaited(
      _bridge.sendPosition({
        'ms': posMs,
        'playing': player.isPlaying,
        'paused':
            player.currentTrack != null &&
            player.status == PlayerPlaybackStatus.paused,
        'offset': _effectiveLyricsOffsetMs(player, lyricsSettings),
        'speed': speed,
      }),
    );
  }

  /// Opens the iOS AirPlay & Bluetooth output picker.
  Future<void> openRoutePicker() async {
    if (!ref.read(airPlaySupportedProvider)) return;
    if (!ref.read(playbackTargetProvider).isPhone) return;
    await _bridge.openRoutePicker();
  }
}

final airPlayControllerProvider =
    NotifierProvider<AirPlayController, AirPlayDisplayStatus>(
      AirPlayController.new,
    );
