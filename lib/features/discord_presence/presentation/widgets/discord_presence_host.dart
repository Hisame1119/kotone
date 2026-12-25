import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../player/domain/player_models.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/discord_presence_models.dart';
import '../../domain/ios_discord_relay_models.dart';
import '../providers/discord_presence_provider.dart';
import '../providers/ios_discord_relay_provider.dart';

/// Root host that synchronizes playback state to Discord Rich Presence:
/// - Android: local Discord Social SDK bridge.
/// - iOS: end-to-end encrypted PC Kotone relay.
///
/// Guarantees:
/// - Zero native or network calls while unavailable, off, or unpaired (A1).
/// - Serialized bridge/relay calls so older updates never overtake a clear (A4).
/// - Write-ahead dirty persistence on Android and bounded 30s heartbeat /
///   immediate clear on pause/stop/station/toggle-off on iOS (A5).
/// - Explicit `ValueNotifier` listener on [playerPositionNotifierProvider] for
///   seek jumps (`>= 2000ms`), coalesced with a debounce timer.
class DiscordPresenceHost extends ConsumerStatefulWidget {
  const DiscordPresenceHost({
    super.key,
    required this.child,
    this.debounceDuration = const Duration(milliseconds: 400),
    this.iosHeartbeatInterval = IosDiscordRelayConfig.heartbeatInterval,
    this.nowEpochMs,
  });

  final Widget child;
  final Duration debounceDuration;
  final Duration iosHeartbeatInterval;
  final int Function()? nowEpochMs;

  @override
  ConsumerState<DiscordPresenceHost> createState() =>
      _DiscordPresenceHostState();
}

class _DiscordPresenceHostState extends ConsumerState<DiscordPresenceHost>
    with WidgetsBindingObserver {
  late final PlayerPositionNotifier _positionNotifier;
  Timer? _debounceTimer;
  Future<void> _serial = Future<void>.value();
  DiscordPresenceActivity? _lastPublished;
  bool _dirty = false;
  bool _dirtyLoaded = false;

  Timer? _iosDebounceTimer;
  Timer? _iosHeartbeatTimer;
  DiscordPresenceActivity? _iosLastPublished;
  bool _iosLoadStarted = false;

  bool _disposed = false;

  int _nowMs() =>
      widget.nowEpochMs?.call() ?? DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _positionNotifier = ref.read(playerPositionNotifierProvider);
    _positionNotifier.addListener(_onPositionTick);
    _listenToPlayback();
    unawaited(_loadInitialDirty());
    if (ref.read(iosDiscordAvailableProvider)) {
      _startIosLoad();
    }
  }

  /// Listens directly instead of watching in [build]: no frames are drawn while
  /// another app is in front, so a rebuild would miss background changes.
  void _listenToPlayback() {
    ref.listenManual(discordPresenceAvailableProvider, (_, _) => _reconcile());
    ref.listenManual(discordPresenceSettingProvider, (_, _) => _reconcile());
    ref.listenManual(iosDiscordAvailableProvider, (_, _) => _reconcileIos());
    ref.listenManual(iosDiscordSettingProvider, (_, next) {
      if (ref.read(iosDiscordAvailableProvider)) {
        ref
            .read(iosDiscordRelayControllerProvider.notifier)
            .updateDisabledStatusIfUnpublished(next);
      }
      _reconcileIos(force: true);
    });
    ref.listenManual(
      iosDiscordRelayControllerProvider.select(
        (s) => (loaded: s.loaded, paired: s.paired),
      ),
      (_, _) => _reconcileIos(force: true),
    );
    ref.listenManual(playbackOwnerProvider, (_, _) {
      _reconcile();
      _reconcileIos();
    });
    ref.listenManual(
      playerControllerProvider.select(
        (s) => (
          status: s.status,
          canonicalVideoId: s.canonicalCurrentTrack?.videoId,
          canonicalTitle: s.canonicalCurrentTrack?.title,
          canonicalArtist: s.canonicalCurrentTrack?.artist,
          canonicalAlbum: s.canonicalCurrentTrack?.album,
          canonicalArtworkUrl: s.canonicalCurrentTrack?.artworkUrl,
          durationMs: s.durationMs,
          isUsingVideoBackend: s.isUsingVideoBackend,
        ),
      ),
      (_, _) {
        _reconcile();
        _reconcileIos();
      },
    );
  }

  void _startIosLoad() {
    if (_iosLoadStarted) return;
    _iosLoadStarted = true;
    final alreadyLoaded = ref.read(iosDiscordRelayControllerProvider).loaded;
    if (alreadyLoaded) {
      _reconcileIos(force: true);
      return;
    }
    // `listenManual` on `loaded`/`paired` triggers `_reconcileIos(force: true)`
    // once `ensureLoaded()` completes.
    unawaited(
      ref.read(iosDiscordRelayControllerProvider.notifier).ensureLoaded(),
    );
  }

  Future<void> _loadInitialDirty() async {
    final dirtyStore = ref.read(discordPresenceDirtyStoreProvider);
    final savedDirty = await dirtyStore.readDirty();
    if (_disposed || !mounted) return;
    _dirty = savedDirty;
    _dirtyLoaded = true;
    _reconcile(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed || !mounted) return;
    if (state == AppLifecycleState.resumed) {
      _reconcile(force: true);
      _reconcileIos(force: true);
    }
  }

  void _onPositionTick() {
    if (_disposed || !mounted) return;
    if (_dirtyLoaded) {
      final last = _lastPublished;
      if (last != null &&
          ref.read(discordPresenceAvailableProvider) &&
          ref.read(discordPresenceSettingProvider) &&
          ref.read(playbackOwnerProvider) == PlaybackOwner.song &&
          ref.read(playerControllerProvider).status ==
              PlayerPlaybackStatus.playing) {
        final canonicalPos = ref
            .read(playerControllerProvider.notifier)
            .canonicalPlaybackPositionMs;
        final projectedPos = _nowMs() - last.startTimestampMs;
        if ((canonicalPos - projectedPos).abs() >=
            DiscordPresenceActivity.timestampDriftToleranceMs) {
          _schedulePublish();
        }
      }
    }

    final iosLast = _iosLastPublished;
    if (iosLast != null &&
        ref.read(iosDiscordAvailableProvider) &&
        ref.read(iosDiscordSettingProvider) &&
        ref.read(iosDiscordRelayControllerProvider).paired &&
        ref.read(playbackOwnerProvider) == PlaybackOwner.song &&
        ref.read(playerControllerProvider).status ==
            PlayerPlaybackStatus.playing) {
      final canonicalPos = ref
          .read(playerControllerProvider.notifier)
          .canonicalPlaybackPositionMs;
      final projectedPos = _nowMs() - iosLast.startTimestampMs;
      if ((canonicalPos - projectedPos).abs() >=
          DiscordPresenceActivity.timestampDriftToleranceMs) {
        _scheduleIosPublish();
      }
    }
  }

  DiscordPresenceActivity? _computeDesired() {
    final available = ref.read(discordPresenceAvailableProvider);
    final enabled = ref.read(discordPresenceSettingProvider);
    final owner = ref.read(playbackOwnerProvider);
    final playerState = ref.read(playerControllerProvider);
    final canonicalPos = ref
        .read(playerControllerProvider.notifier)
        .canonicalPlaybackPositionMs;
    return DiscordPresenceMapper.fromPlayback(
      available: available,
      enabled: enabled,
      playbackOwner: owner,
      playerState: playerState,
      canonicalPositionMs: canonicalPos,
      nowEpochMs: _nowMs(),
    );
  }

  void _reconcile({bool force = false}) {
    if (_disposed || !mounted || !_dirtyLoaded) return;
    final available = ref.read(discordPresenceAvailableProvider);
    if (!available) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      return;
    }

    final desired = _computeDesired();
    if (desired == null) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      if (_lastPublished != null || _dirty) {
        _enqueue(_performClear);
      }
      return;
    }

    if (!force && _lastPublished != null && _lastPublished!.sameAs(desired)) {
      return;
    }

    if (force || widget.debounceDuration == Duration.zero) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      _enqueue(_performPublish);
    } else {
      _schedulePublish();
    }
  }

  void _schedulePublish() {
    _debounceTimer?.cancel();
    if (widget.debounceDuration == Duration.zero) {
      _enqueue(_performPublish);
      return;
    }
    _debounceTimer = Timer(widget.debounceDuration, () {
      _debounceTimer = null;
      if (_disposed || !mounted) return;
      _enqueue(_performPublish);
    });
  }

  void _enqueue(Future<void> Function() task) {
    _serial = _serial.then((_) => task()).catchError((_) {});
  }

  Future<void> _performPublish() async {
    if (_disposed || !mounted) return;
    if (_computeDesired() == null) return;
    final appId = ref.read(discordPresenceAppIdProvider).trim();
    if (!DiscordPresenceConfig.isValidAppId(appId)) return;

    final dirtyStore = ref.read(discordPresenceDirtyStoreProvider);
    final bridge = ref.read(discordPresenceBridgeProvider);

    // Write-ahead dirty before calling native RPC so a crash right after a
    // successful publish still triggers stale clearing on next launch.
    _dirty = true;
    await dirtyStore.writeDirty(true);
    if (_disposed || !mounted) return;
    // Playback or the setting may have changed during the write. If nothing
    // should be shown any more, the queued clear resets the dirty flag.
    final desired = _computeDesired();
    if (desired == null) return;

    final ok = await bridge.updatePresence(appId: appId, activity: desired);
    if (_disposed || !mounted) return;
    if (ok) {
      _lastPublished = desired;
      // Playback may have changed (or reverted) while the update was in flight.
      _reconcile();
    } else {
      _lastPublished = null;
    }
  }

  Future<void> _performClear() async {
    if (_disposed || !mounted) return;
    if (!ref.read(discordPresenceAvailableProvider)) return;
    // Skip clearing if playback resumed and now wants an active card.
    if (_computeDesired() != null) return;

    final dirtyStore = ref.read(discordPresenceDirtyStoreProvider);
    final bridge = ref.read(discordPresenceBridgeProvider);

    final cleared = await bridge.clearPresence();
    if (_disposed || !mounted) return;
    _lastPublished = null;
    if (cleared) {
      _dirty = false;
      await dirtyStore.writeDirty(false);
    } else {
      _dirty = true;
    }
  }

  DiscordPresenceActivity? _computeIosDesired() {
    final available = ref.read(iosDiscordAvailableProvider);
    final enabled = ref.read(iosDiscordSettingProvider);
    final relayState = ref.read(iosDiscordRelayControllerProvider);
    if (!available || !enabled || !relayState.loaded || !relayState.paired) {
      return null;
    }
    final owner = ref.read(playbackOwnerProvider);
    final playerState = ref.read(playerControllerProvider);
    final canonicalPos = ref
        .read(playerControllerProvider.notifier)
        .canonicalPlaybackPositionMs;
    return DiscordPresenceMapper.fromPlayback(
      available: available,
      enabled: enabled,
      playbackOwner: owner,
      playerState: playerState,
      canonicalPositionMs: canonicalPos,
      nowEpochMs: _nowMs(),
    );
  }

  void _cancelIosTimers() {
    _iosDebounceTimer?.cancel();
    _iosDebounceTimer = null;
    _iosHeartbeatTimer?.cancel();
    _iosHeartbeatTimer = null;
  }

  void _ensureIosHeartbeatRunning() {
    if (_iosHeartbeatTimer != null) return;
    _iosHeartbeatTimer = Timer.periodic(widget.iosHeartbeatInterval, (_) {
      if (_disposed || !mounted) {
        _cancelIosTimers();
        return;
      }
      if (_computeIosDesired() == null) {
        _cancelIosTimers();
        return;
      }
      unawaited(_performIosPublish());
    });
  }

  void _reconcileIos({bool force = false}) {
    if (_disposed || !mounted) return;
    final available = ref.read(iosDiscordAvailableProvider);
    if (!available) {
      _cancelIosTimers();
      _iosLastPublished = null;
      return;
    }
    final relayState = ref.read(iosDiscordRelayControllerProvider);
    if (!relayState.loaded) {
      _startIosLoad();
      return;
    }
    if (!relayState.paired) {
      _cancelIosTimers();
      _iosLastPublished = null;
      return;
    }

    final desired = _computeIosDesired();
    if (desired == null) {
      _cancelIosTimers();
      final hadPublished = _iosLastPublished != null;
      _iosLastPublished = null;
      if (hadPublished) {
        unawaited(
          ref.read(iosDiscordRelayControllerProvider.notifier).clearActivity(),
        );
      }
      return;
    }

    _ensureIosHeartbeatRunning();
    if (!force &&
        _iosLastPublished != null &&
        _iosLastPublished!.sameAs(desired)) {
      return;
    }

    if (force || widget.debounceDuration == Duration.zero) {
      _iosDebounceTimer?.cancel();
      _iosDebounceTimer = null;
      unawaited(_performIosPublish());
    } else {
      _scheduleIosPublish();
    }
  }

  void _scheduleIosPublish() {
    _iosDebounceTimer?.cancel();
    if (widget.debounceDuration == Duration.zero) {
      unawaited(_performIosPublish());
      return;
    }
    _iosDebounceTimer = Timer(widget.debounceDuration, () {
      _iosDebounceTimer = null;
      if (_disposed || !mounted) return;
      unawaited(_performIosPublish());
    });
  }

  Future<void> _performIosPublish() async {
    if (_disposed || !mounted) return;
    final nowMs = _nowMs();
    final desired = _computeIosDesired();
    if (desired == null) return;
    final ok = await ref
        .read(iosDiscordRelayControllerProvider.notifier)
        .publishActivity(desired, nowEpochMs: nowMs);
    if (_disposed || !mounted) return;
    if (ok) {
      _iosLastPublished = desired;
      // Playback or the setting may have changed while the publish was in flight.
      _reconcileIos();
    } else {
      _iosLastPublished = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _cancelIosTimers();
    _positionNotifier.removeListener(_onPositionTick);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
