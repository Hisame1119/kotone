import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../player/domain/player_models.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/discord_presence_models.dart';
import '../providers/discord_presence_provider.dart';

/// Root host that synchronizes playback state to Android Discord Rich Presence.
///
/// Guarantees:
/// - Zero native calls while unavailable, or while off and not dirty (A1).
/// - Serialized bridge calls so older updates never overtake a later clear (A4).
/// - Write-ahead dirty persistence before `updatePresence`, cleared only after
///   `clearPresence` confirms success, plus `resumed`/launch reconciliation (A5).
/// - Explicit `ValueNotifier` listener on [playerPositionNotifierProvider] for
///   seek jumps (`>= 2000ms`), coalesced with a debounce timer.
class DiscordPresenceHost extends ConsumerStatefulWidget {
  const DiscordPresenceHost({
    super.key,
    required this.child,
    this.debounceDuration = const Duration(milliseconds: 400),
    this.nowEpochMs,
  });

  final Widget child;
  final Duration debounceDuration;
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
  }

  /// Listens directly instead of watching in [build]: no frames are drawn while
  /// another app is in front, so a rebuild would miss background changes.
  void _listenToPlayback() {
    ref.listenManual(discordPresenceAvailableProvider, (_, _) => _reconcile());
    ref.listenManual(discordPresenceSettingProvider, (_, _) => _reconcile());
    ref.listenManual(playbackOwnerProvider, (_, _) => _reconcile());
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
      (_, _) => _reconcile(),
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
    }
  }

  void _onPositionTick() {
    if (_disposed || !mounted || !_dirtyLoaded) return;
    final last = _lastPublished;
    if (last == null) return;
    if (!ref.read(discordPresenceAvailableProvider)) return;
    if (!ref.read(discordPresenceSettingProvider)) return;
    if (ref.read(playbackOwnerProvider) != PlaybackOwner.song) return;
    final playerState = ref.read(playerControllerProvider);
    if (playerState.status != PlayerPlaybackStatus.playing) return;

    final canonicalPos = ref
        .read(playerControllerProvider.notifier)
        .canonicalPlaybackPositionMs;
    final projectedPos = _nowMs() - last.startTimestampMs;
    if ((canonicalPos - projectedPos).abs() >=
        DiscordPresenceActivity.timestampDriftToleranceMs) {
      _schedulePublish();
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

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _positionNotifier.removeListener(_onPositionTick);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
