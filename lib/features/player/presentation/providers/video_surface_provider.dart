import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import 'player_providers.dart';

/// Lease identifier for the main full-screen player's embedded 16:9 video frame.
const String kMainPlayerVideoLease = 'main_player';

/// Lease identifier for the dedicated landscape fullscreen video screen.
const String kFullscreenVideoLease = 'fullscreen_video';

/// Single source of truth indicating whether the dedicated landscape fullscreen
/// video screen is currently active.
class VideoFullscreenActiveNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setActive(bool active) {
    if (!ref.mounted || state == active) return;
    state = active;
  }
}

final videoFullscreenActiveProvider =
    NotifierProvider<VideoFullscreenActiveNotifier, bool>(
      VideoFullscreenActiveNotifier.new,
    );

/// Tracks active video rendering surfaces and app foreground state.
class VideoSurfaceLeaseState {
  const VideoSurfaceLeaseState({
    this.leases = const <String>{},
    this.appResumed = true,
  });

  final Set<String> leases;
  final bool appResumed;

  /// Foreground UI surface visibility driven exclusively by active UI leases
  /// (full sheet, collapsed overlay, and wide layout drop leases; app
  /// backgrounding does not).
  bool get isVisible => leases.isNotEmpty;

  VideoSurfaceLeaseState copyWith({Set<String>? leases, bool? appResumed}) {
    return VideoSurfaceLeaseState(
      leases: leases ?? this.leases,
      appResumed: appResumed ?? this.appResumed,
    );
  }
}

/// Coordinates visibility leases across the main player and fullscreen video
/// screen, serializing notifications to [PlayerController.setVideoSurfaceVisible]
/// so rapid transitions cannot reorder or overlap backend switches.
class VideoSurfaceLeaseNotifier extends Notifier<VideoSurfaceLeaseState> {
  static const int _maxRetriesPerTarget = 2;
  static const Duration _retryDelay = Duration(milliseconds: 50);

  Future<void>? _syncPump;
  bool? _lastDeliveredVisible;

  @override
  VideoSurfaceLeaseState build() {
    _syncPump = null;
    _lastDeliveredVisible = null;
    return const VideoSurfaceLeaseState();
  }

  /// Acquires a visibility lease for [leaseId].
  void acquire(String leaseId) {
    if (!ref.mounted) return;
    if (state.leases.contains(leaseId)) {
      if (_lastDeliveredVisible != state.isVisible) {
        _scheduleDeliver();
      }
      return;
    }
    state = state.copyWith(leases: {...state.leases, leaseId});
    _scheduleDeliver();
  }

  /// Releases a visibility lease for [leaseId].
  void release(String leaseId) {
    if (!ref.mounted) return;
    if (!state.leases.contains(leaseId)) {
      if (_lastDeliveredVisible != state.isVisible) {
        _scheduleDeliver();
      }
      return;
    }
    final next = {...state.leases}..remove(leaseId);
    state = state.copyWith(leases: next);
    _scheduleDeliver();
  }

  /// Updates whether the application is currently in the foreground and
  /// notifies [PlayerController.setAppForeground] without altering UI surface
  /// leases or switching backends.
  void setAppResumed(bool resumed) {
    if (!ref.mounted) return;
    if (state.appResumed == resumed) return;
    state = state.copyWith(appResumed: resumed);
    ref.read(playerControllerProvider.notifier).setAppForeground(resumed);
  }

  /// Retries delivering the latest visibility state if a previous delivery
  /// failed and the controller has not yet converged.
  void retrySync() {
    if (!ref.mounted) return;
    if (_lastDeliveredVisible != state.isVisible) {
      _scheduleDeliver();
    }
  }

  void _scheduleDeliver() {
    if (!ref.mounted || _syncPump != null) return;
    // With nothing to deliver the pump would finish synchronously, and the
    // assignment below would then block every later delivery.
    if (_lastDeliveredVisible == state.isVisible) return;
    _syncPump = _runDeliverPump();
  }

  Future<void> _runDeliverPump() async {
    var consecutiveFailures = 0;
    try {
      while (ref.mounted && _lastDeliveredVisible != state.isVisible) {
        final target = state.isVisible;
        try {
          await ref
              .read(playerControllerProvider.notifier)
              .setVideoSurfaceVisible(target);
          _lastDeliveredVisible = target;
          consecutiveFailures = 0;
        } catch (_) {
          if (!ref.mounted) break;
          // If visibility changed while awaiting, advance immediately to the
          // newer target rather than retrying the stale one.
          if (state.isVisible != target) {
            consecutiveFailures = 0;
            continue;
          }
          consecutiveFailures++;
          if (consecutiveFailures < _maxRetriesPerTarget) {
            await Future<void>.delayed(_retryDelay);
            continue;
          }
          DeviceLog.write(
            'video-surface',
            'visibility sync failed after retries',
          );
          break;
        }
      }
    } finally {
      _syncPump = null;
      if (ref.mounted &&
          _lastDeliveredVisible != state.isVisible &&
          consecutiveFailures < _maxRetriesPerTarget) {
        _scheduleDeliver();
      }
    }
  }
}

final videoSurfaceLeaseProvider =
    NotifierProvider<VideoSurfaceLeaseNotifier, VideoSurfaceLeaseState>(
      VideoSurfaceLeaseNotifier.new,
    );
