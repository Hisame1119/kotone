import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/app_message.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../cast/domain/cast_models.dart';
import '../../../cast/presentation/cast_controller.dart';
import '../../../cast/presentation/cast_providers.dart';
import '../../../player/data/audio_backend.dart';
import '../../../player/data/video_backend.dart';
import '../../../player/domain/player_models.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/playback_history_provider.dart';
import '../../../ytm/data/ytm_live_availability_api.dart';
import '../../../ytm/data/ytm_live_stream_api.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../domain/station_identity.dart';
import '../../domain/station_models.dart';
import '../providers/station_availability_provider.dart';
import '../providers/station_catalog_providers.dart';
import '../providers/station_hidden_provider.dart';

/// Outcome of trying to start the live video.
enum _LiveVideoStart { started, unavailable, offAir, refused }

/// Dedicated live station player sharing [AudioBackend] and
/// [VideoPlaybackBackend] with [PlayerController] under [playbackOwnerProvider].
class StationController extends Notifier<StationState> {
  /// How long a station has to stay the shown one before it starts to load, so
  /// that those flicked past are left out. Every millisecond is waited for.
  static const Duration settleDelay = Duration(milliseconds: 150);

  /// Delay before retrying live stream resolution on transient empty response.
  @visibleForTesting
  static Duration resolveRetryDelay = const Duration(milliseconds: 800);

  /// Maximum stream resolution attempts including the initial try.
  static const int resolveAttempts = 2;

  /// Maximum backend error recovery attempts for the active station.
  static const int maxRecoveryAttempts = 2;

  /// Most off-air stations passed over in a row before giving up.
  static const int maxOffAirSkips = 5;

  /// Playing time after which a station the user did not pick by name counts as
  /// played.
  static const int playedAfterSeconds = 30;

  static const int _maxVisibilityRetries = 2;
  static const Duration _visibilityRetryDelay = Duration(milliseconds: 50);

  late AudioBackend _backend;
  late VideoPlaybackBackend _videoBackend;
  StreamSubscription<AudioBackendState>? _stateSub;
  StreamSubscription<AudioBackendState>? _videoStateSub;
  StreamSubscription<void>? _skipNextSub;
  StreamSubscription<void>? _skipPrevSub;
  StreamSubscription<void>? _playRequestedSub;
  StreamSubscription<void>? _pauseRequestedSub;
  StreamSubscription<bool>? _duckingSub;
  AppLifecycleListener? _lifecycleListener;
  Timer? _settleTimer;
  CancelToken? _liveStreamCancelToken;

  /// Playback generation incremented on every station change/close/handoff.
  int _generation = 0;
  _StartTiming? _startTiming;

  /// In-flight backend release and the [_generation] it started with.
  Future<void>? _pendingRelease;
  int _pendingReleaseGeneration = 0;

  /// Whether a release is running and no other station has started since.
  /// A stale release must not mute the events of the new station.
  bool get _isReleasing =>
      _pendingRelease != null && _pendingReleaseGeneration == _generation;

  /// Visibility handoff generation incremented on cancel/handoff.
  int _visibilityGeneration = 0;

  /// The stay at the loaded station, kept over recoveries and backend changes.
  _StationVisit? _visit;
  Timer? _watchTimer;

  /// Pauses asked for so far. The backend reports a pause only later.
  int _pauseRequests = 0;

  /// Recovery counter for the current station.
  int _recoveryAttempts = 0;

  /// Intentional backend stops and loads in progress, by the [_generation] that
  /// makes them. One left behind must not mute the events of the new station.
  final Map<int, int> _suppressions = {};
  bool get _isSuppressingBackendEvents =>
      _suppressions.containsKey(_generation) || _isReleasing;

  void _suppressEvents(int generation) =>
      _suppressions.update(generation, (n) => n + 1, ifAbsent: () => 1);

  void _allowEvents(int generation) {
    final count = (_suppressions[generation] ?? 1) - 1;
    if (count > 0) {
      _suppressions[generation] = count;
    } else {
      _suppressions.remove(generation);
    }
  }

  /// The latest video load made here. The player may be about another by now.
  int? _videoLoad;

  Future<void>? _visibilityPump;
  bool _desiredVideoVisible = false;
  bool? _lastDeliveredVideoVisible;

  bool _isAppForeground = true;

  /// The video was meant to play when the app left the foreground.
  bool _resumeOnReturn = false;
  bool _ducked = false;

  /// The sleep timer stopped the loaded station. Its stream is gone, so the
  /// next play starts it again, and late backend events are ignored (#308).
  bool _needsRestart = false;

  @override
  StationState build() {
    _backend = ref.watch(audioBackendProvider);
    _videoBackend = ref.watch(videoBackendProvider);
    _bindBackends();

    final ownerNotifier = ref.read(playbackOwnerProvider.notifier);
    Future<void> releaseCallback() => _releaseBackendsForSong();
    ownerNotifier.registerStationRelease(releaseCallback);
    Future<void> pauseCallback() => pauseForSleepTimer();
    ownerNotifier.registerStationPause(pauseCallback);

    ref.listen(stationCatalogProvider, (_, catalog) => _applyCatalog(catalog));
    ref.listen(playbackOwnerProvider, (_, owner) {
      // Defensive cleanup if ownership is switched externally without going
      // through takeForSong().
      if (owner == PlaybackOwner.song && state.isActive) {
        unawaited(_deactivate());
      }
    });
    ref.onDispose(() {
      ownerNotifier.unregisterStationRelease(releaseCallback);
      ownerNotifier.unregisterStationPause(pauseCallback);
      _generation++;
      _visibilityGeneration++;
      _settleTimer?.cancel();
      _settleTimer = null;
      _endVisit();
      _liveStreamCancelToken?.cancel('disposed');
      _liveStreamCancelToken = null;
      _stateSub?.cancel();
      _videoStateSub?.cancel();
      _skipNextSub?.cancel();
      _skipPrevSub?.cancel();
      _playRequestedSub?.cancel();
      _pauseRequestedSub?.cancel();
      _duckingSub?.cancel();
      _lifecycleListener?.dispose();
    });
    listenSelf(_syncMediaSession);
    listenSelf((_, _) => _syncWatchTimer());
    try {
      _lifecycleListener?.dispose();
      _lifecycleListener = AppLifecycleListener(
        onStateChange: (next) =>
            setAppForeground(next == AppLifecycleState.resumed),
      );
    } catch (_) {
      // Some unit tests run without a widgets binding.
      _lifecycleListener = null;
    }
    return StationState(
      items: _mergeItems(null, ref.read(stationCatalogProvider)),
      isVideoSurfaceVisible: _desiredVideoVisible,
    );
  }

  bool get _owns => ref.read(playbackOwnerProvider) == PlaybackOwner.station;

  void _bindBackends() {
    _stateSub?.cancel();
    _videoStateSub?.cancel();
    _skipNextSub?.cancel();
    _skipPrevSub?.cancel();
    _playRequestedSub?.cancel();
    _pauseRequestedSub?.cancel();
    _duckingSub?.cancel();
    _stateSub = _backend.stateStream.listen(
      (s) => _onBackendState(s, fromVideo: false),
    );
    _videoStateSub = _videoBackend.stateStream.listen(
      (s) => _onBackendState(s, fromVideo: true),
    );
    _skipNextSub = _backend.skipToNextRequestedStream.listen((_) {
      if (_owns && state.isActive) unawaited(skip(1));
    });
    _skipPrevSub = _backend.skipToPreviousRequestedStream.listen((_) {
      if (_owns && state.isActive) unawaited(skip(-1));
    });
    _playRequestedSub = _backend.playRequestedStream.listen((_) {
      if (!_owns || !state.isActive) return;
      if (!state.isPlaying) {
        unawaited(togglePlayPause());
      } else if (state.isUsingVideoBackend) {
        // The OS may have stopped the video without a state change.
        unawaited(_videoBackend.resumeAfterForeground());
      }
    });
    // The audio backend pauses and ducks itself; the video needs to be told.
    _pauseRequestedSub = _backend.pauseRequestedStream.listen((_) {
      if (!_owns || !state.isActive) return;
      _pauseRequests++;
      if (!state.isUsingVideoBackend) return;
      _resumeOnReturn = false;
      unawaited(_videoBackend.pause());
    });
    _duckingSub = _backend.audioDuckingStream.listen((ducked) {
      if (!_owns || !state.isUsingVideoBackend) return;
      _ducked = ducked;
      unawaited(_videoBackend.setVolume(_videoVolume));
    });
  }

  void _onBackendState(
    AudioBackendState backendState, {
    required bool fromVideo,
  }) {
    if (!ref.mounted ||
        !_owns ||
        !state.isActive ||
        _isSuppressingBackendEvents ||
        _needsRestart ||
        fromVideo != state.isUsingVideoBackend) {
      return;
    }
    final isAutoplayBlocked =
        !fromVideo &&
        backendState.status == PlayerPlaybackStatus.paused &&
        backendState.errorMessage?.kind == AppMessageKind.autoplayBlocked;
    if (state.status == StationPlaybackStatus.loading &&
        backendState.status != PlayerPlaybackStatus.playing &&
        backendState.status != PlayerPlaybackStatus.error &&
        !isAutoplayBlocked) {
      return;
    }
    switch (backendState.status) {
      case PlayerPlaybackStatus.playing:
        if (state.status == StationPlaybackStatus.loading) {
          DeviceLog.write(
            'station',
            'playing video=$fromVideo recovery=$_recoveryAttempts',
          );
          _logStartTiming(video: fromVideo);
          // Before the listeners check the list, to leave this one out.
          ref
              .read(stationAvailabilityProvider.notifier)
              .markOnAir(state.loadedVideoId!);
        }
        state = state.copyWith(
          status: StationPlaybackStatus.playing,
          clearError: true,
        );
        _recordOpened();
      case PlayerPlaybackStatus.paused:
        if (isAutoplayBlocked) {
          state = state.copyWith(
            status: StationPlaybackStatus.paused,
            errorMessage: backendState.errorMessage,
          );
        } else {
          state = state.copyWith(status: StationPlaybackStatus.paused);
        }
      case PlayerPlaybackStatus.loading:
        final previousStatus = state.status;
        if (previousStatus != StationPlaybackStatus.loading) {
          DeviceLog.write(
            'station',
            'buffering from=${previousStatus.name} video=$fromVideo '
                'visible=${state.isVideoSurfaceVisible}',
          );
        }
        state = state.copyWith(status: StationPlaybackStatus.loading);
      case PlayerPlaybackStatus.error:
      case PlayerPlaybackStatus.completed:
        DeviceLog.write(
          'station',
          'backend ${backendState.status.name} video=$fromVideo '
              'while=${state.status.name} '
              'error=${backendState.errorMessage?.kind.name ?? '-'} '
              'recovery=$_recoveryAttempts/$maxRecoveryAttempts',
        );
        if (_recoveryAttempts < maxRecoveryAttempts) {
          _recoveryAttempts++;
          unawaited(_playIndex(state.index, recovery: true));
        } else {
          DeviceLog.write('station', 'gave up after recovery');
          state = state.copyWith(
            status: StationPlaybackStatus.error,
            errorMessage:
                backendState.errorMessage ??
                const AppMessage(AppMessageKind.streamUnavailable),
          );
        }
      case PlayerPlaybackStatus.idle:
        break;
    }
  }

  /// Notifies the station player whether a foreground portrait video surface
  /// is currently visible. Serialized via a drain loop so rapid tab/lifecycle
  /// switches cannot reorder or overlap backend handoffs.
  void setVideoSurfaceVisible(bool visible) {
    if (!ref.mounted) return;
    _desiredVideoVisible = visible;
    final previousVisible = state.isVideoSurfaceVisible;
    if (previousVisible != visible) {
      state = state.copyWith(isVideoSurfaceVisible: visible);
      if (state.isActive) {
        DeviceLog.write(
          'station',
          'surface visible=$visible video=${state.isUsingVideoBackend} '
              'status=${state.status.name}',
        );
      }
    }
    if (_visibilityPump != null) return;
    _visibilityPump = _runVisibilityPump();
  }

  Future<void> _runVisibilityPump() async {
    var consecutiveFailures = 0;
    try {
      while (ref.mounted &&
          _lastDeliveredVideoVisible != _desiredVideoVisible) {
        final target = _desiredVideoVisible;
        try {
          await _applyVideoSurfaceVisibility(target);
          _lastDeliveredVideoVisible = target;
          consecutiveFailures = 0;
        } catch (e) {
          if (!ref.mounted) break;
          if (_desiredVideoVisible != target) {
            consecutiveFailures = 0;
            continue;
          }
          consecutiveFailures++;
          if (consecutiveFailures < _maxVisibilityRetries) {
            await Future<void>.delayed(_visibilityRetryDelay);
            continue;
          }
          DeviceLog.write(
            'station',
            'visibility sync failed kind=${e.runtimeType}',
          );
          break;
        }
      }
    } finally {
      _visibilityPump = null;
      if (ref.mounted &&
          _lastDeliveredVideoVisible != _desiredVideoVisible &&
          consecutiveFailures < _maxVisibilityRetries) {
        _visibilityPump = _runVisibilityPump();
      }
    }
  }

  Future<void> _applyVideoSurfaceVisibility(bool visible) async {
    if (!ref.mounted || !_owns || !state.isActive || _needsRestart) return;
    final track = state.loadedTrack;
    if (track == null) return;

    // Leaving the page keeps the stream: changing it would interrupt playback.
    // A station that is still starting looks for its video by itself.
    if (!visible || state.status == StationPlaybackStatus.loading) return;

    if (state.isUsingVideoBackend ||
        !_videoBackend.isSupported ||
        state.status == StationPlaybackStatus.error) {
      return;
    }
    final videoApi = ref.read(ytmVideoStreamApiProvider);
    if (videoApi == null) return;
    await _switchActiveStationToVideo(track);
  }

  Future<void> _switchActiveStationToVideo(YtmTrack track) async {
    final gen = _generation;
    final visGen = ++_visibilityGeneration;
    final wasPlaying =
        state.isPlaying || state.status == StationPlaybackStatus.loading;
    final videoApi = ref.read(ytmVideoStreamApiProvider);
    if (videoApi == null || !_videoBackend.isSupported) return;

    final token = CancelToken();
    _liveStreamCancelToken?.cancel('switch_to_video');
    _liveStreamCancelToken = token;

    YtmStreamInfo? stream;
    try {
      stream = await videoApi.resolveLiveVideoStream(
        track.videoId,
        cancelToken: token,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      DeviceLog.write(
        'station',
        'live video resolve failed kind=${e.runtimeType}',
      );
      stream = null;
    } catch (e) {
      DeviceLog.write(
        'station',
        'live video resolve failed kind=${e.runtimeType}',
      );
      stream = null;
    }

    bool isCurrent() =>
        ref.mounted &&
        gen == _generation &&
        visGen == _visibilityGeneration &&
        _owns &&
        state.loadedVideoId == track.videoId;
    if (!isCurrent()) return;
    if (stream == null || !stream.hasVideo || !stream.isLive) {
      // Keep audio running seamlessly when video stream is unavailable.
      return;
    }

    final int load;
    _suppressEvents(gen);
    try {
      try {
        final loaded = await _loadVideo(stream, isCurrent);
        if (loaded == null) return;
        load = loaded;
      } catch (e) {
        DeviceLog.write(
          'station',
          'live video load failed kind=${e.runtimeType}',
        );
        return;
      }

      try {
        await _backend.pause();
      } catch (_) {}
      try {
        if (isCurrent()) await _backend.stop();
      } catch (_) {}

      if (!isCurrent()) {
        await _stopLoad(load);
        return;
      }

      state = state.copyWith(
        isUsingVideoBackend: true,
        status: wasPlaying
            ? StationPlaybackStatus.loading
            : StationPlaybackStatus.paused,
        clearError: true,
      );
    } finally {
      _allowEvents(gen);
    }

    if (wasPlaying &&
        ref.mounted &&
        gen == _generation &&
        visGen == _visibilityGeneration &&
        _owns &&
        state.isUsingVideoBackend) {
      await _videoBackend.play();
    }
  }

  /// Shows the running live video on the lock screen and sends its controls to
  /// this controller. Audio does both by itself.
  void _syncMediaSession(StationState? previous, StationState next) {
    if (!next.isUsingVideoBackend) {
      if (previous?.isUsingVideoBackend ?? false) {
        _ducked = false;
        _backend.clearExternalPlayback();
      }
      return;
    }
    final track = next.loadedTrack;
    if (track == null ||
        !_owns ||
        (previous != null &&
            previous.isUsingVideoBackend &&
            previous.status == next.status &&
            previous.loadedVideoId == next.loadedVideoId)) {
      return;
    }
    final status = switch (next.status) {
      StationPlaybackStatus.playing => PlayerPlaybackStatus.playing,
      StationPlaybackStatus.paused => PlayerPlaybackStatus.paused,
      StationPlaybackStatus.loading => PlayerPlaybackStatus.loading,
      StationPlaybackStatus.error => PlayerPlaybackStatus.error,
      StationPlaybackStatus.idle => PlayerPlaybackStatus.idle,
    };
    unawaited(
      _backend
          .syncExternalPlayback(
            track: track.copyWith(clearDurationSeconds: true),
            status: status,
            positionMs: 0,
            durationMs: 0,
            speed: 1.0,
            isLive: true,
          )
          .catchError((Object _) {
            DeviceLog.write('station', 'external sync failed');
          }),
    );
  }

  double get _videoVolume {
    final volume = ref.read(playerControllerProvider).volume;
    return _ducked ? volume * 0.35 : volume;
  }

  /// Follows the app state, to go on with a video the OS stopped in the
  /// background. Pauses made by the user or by the system are left alone.
  void setAppForeground(bool foreground) {
    if (!ref.mounted || _isAppForeground == foreground) return;
    _isAppForeground = foreground;
    _syncWatchTimer();
    if (!foreground) {
      _resumeOnReturn =
          _owns &&
          state.isUsingVideoBackend &&
          (state.isPlaying || state.status == StationPlaybackStatus.loading);
      return;
    }
    final resume = _resumeOnReturn;
    _resumeOnReturn = false;
    if (!resume || !_owns || !state.isUsingVideoBackend) return;
    if (state.status == StationPlaybackStatus.paused) {
      // On Android another app took the sound over.
      if (!_videoBackend.handlesAudioFocus) unawaited(_videoBackend.play());
    } else if (state.status != StationPlaybackStatus.error) {
      unawaited(_videoBackend.resumeAfterForeground());
    }
  }

  Future<void> _playLoaded() {
    _backend.cancelPendingInterruptionResume();
    if (!state.isUsingVideoBackend) return _backend.play();
    if (!_isAppForeground) _resumeOnReturn = true;
    return _videoBackend.play();
  }

  Future<void> _pauseLoaded() {
    _pauseRequests++;
    _backend.cancelPendingInterruptionResume();
    _resumeOnReturn = false;
    return state.isUsingVideoBackend ? _videoBackend.pause() : _backend.pause();
  }

  /// Stops the station when the sleep timer runs out, whether it plays or is
  /// still starting. Nothing but a new play request starts it again.
  Future<void> pauseForSleepTimer() async {
    // The release stops everything by itself. A new generation would make it
    // stale and leave the station half released.
    if (!ref.mounted || _isReleasing) return;
    _generation++;
    _visibilityGeneration++;
    _pauseRequests++;
    _settleTimer?.cancel();
    _liveStreamCancelToken?.cancel('sleep_timer');
    _resumeOnReturn = false;
    if (!_owns || !state.isActive) return;
    _backend.cancelPendingInterruptionResume();
    if (state.status == StationPlaybackStatus.error) return;
    _needsRestart = true;
    state = state.copyWith(
      status: StationPlaybackStatus.paused,
      clearError: true,
    );
    await _stopCurrentStationBackendQuietly();
  }

  /// Prepends [temporary] before [catalog] without duplicates.
  static List<YtmTrack> _mergeItems(
    YtmTrack? temporary,
    List<YtmTrack> catalog,
  ) {
    if (temporary == null) return catalog;
    return [
      temporary,
      for (final t in catalog)
        if (!isSameStation(t, temporary)) t,
    ];
  }

  /// Puts the shown and the loaded station back into [items] when they are not
  /// listed anymore. They go once the user is elsewhere.
  List<YtmTrack> _keepShown(List<YtmTrack> items) {
    var result = items;
    for (final track in [
      if (state.autoPlayArmed) state.current,
      state.loadedTrack,
    ]) {
      if (track == null || result.any((t) => t.videoId == track.videoId)) {
        continue;
      }
      // Behind the nearest listed station before it, to keep the order.
      final before = state.items
          .takeWhile((t) => t.videoId != track.videoId)
          .map((t) => t.videoId)
          .toSet();
      final at = result.lastIndexWhere((t) => before.contains(t.videoId)) + 1;
      result = [...result]..insert(at, track);
    }
    return result;
  }

  void _applyCatalog(List<YtmTrack> catalog) {
    final currentId = state.current?.videoId;
    final temporary = state.temporary;
    final dropTemporary =
        temporary != null &&
        temporary.videoId != currentId &&
        temporary.videoId != state.loadedVideoId &&
        (ref.read(stationAvailabilityProvider).contains(temporary.videoId) ||
            _isHidden(temporary));
    final items = _keepShown(
      _mergeItems(dropTemporary ? null : temporary, catalog),
    );
    var index = currentId == null
        ? 0
        : items.indexWhere((t) => t.videoId == currentId);
    if (index < 0) {
      index = state.index.clamp(0, items.isEmpty ? 0 : items.length - 1);
    }
    state = state.copyWith(
      items: items,
      index: index,
      clearTemporary: dropTemporary,
    );
  }

  bool _isHidden(YtmTrack track) =>
      ref.read(stationHiddenProvider)?.any((t) => isSameStation(t, track)) ??
      false;

  /// Hides [track] from the list. A shown station gives way to the next one, or
  /// stops when it is the only one.
  Future<void> hideStation(YtmTrack track) async {
    final hidden = ref.read(stationHiddenProvider.notifier);
    final index = state.items.indexWhere((t) => t.videoId == track.videoId);
    final isShown =
        index >= 0 &&
        (state.current?.videoId == track.videoId ||
            state.loadedVideoId == track.videoId);
    // On the TV the station stays until the user moves on.
    if (!isShown || ref.read(playbackTargetProvider) != PlaybackTarget.phone) {
      await hidden.hide(track);
      return;
    }
    _settleTimer?.cancel();
    final play =
        state.isActive && _owns && state.status != StationPlaybackStatus.paused;
    final count = state.items.length;
    YtmTrack? next;
    for (var i = 1; i < count && next == null; i++) {
      final candidate = state.items[(index + i) % count];
      if (!isSameStation(candidate, track)) next = candidate;
    }
    final wasArmed = state.autoPlayArmed;
    final temporary = state.temporary;
    state = state.copyWith(
      index: next == null ? null : state.items.indexOf(next),
      switchStep: 1,
      clearTemporary: temporary != null && isSameStation(temporary, track),
    );
    if (next == null || !play) {
      await close();
      if (!ref.mounted) return;
      state = state.copyWith(autoPlayArmed: next != null && wasArmed);
    }
    final generation = _generation;
    final pauseRequests = _pauseRequests;
    await hidden.hide(track);
    if (!ref.mounted) return;
    _applyCatalog(ref.read(stationCatalogProvider));
    // Not when the user went elsewhere, paused or closed the player meanwhile.
    if (next != null &&
        play &&
        generation == _generation &&
        pauseRequests == _pauseRequests &&
        _owns &&
        state.status != StationPlaybackStatus.paused &&
        state.current?.videoId == next.videoId) {
      await _playIndex(state.index);
    }
  }

  /// Opens [track] immediately (inserting as temporary head if outside catalog).
  Future<void> openAndPlay(YtmTrack track) async {
    if (!track.isLiveStream || track.videoId.isEmpty) return;
    final catalog = ref.read(stationCatalogProvider);
    final inCatalog = catalog.any((t) => t.videoId == track.videoId);
    final previous = state.temporary;
    final temporary = !inCatalog
        ? track
        // An older broadcast of the same station gives way.
        : previous != null && isSameStation(previous, track)
        ? null
        : previous;
    final items = _mergeItems(temporary, catalog);
    final index = items.indexWhere((t) => t.videoId == track.videoId);
    _settleTimer?.cancel();
    state = state.copyWith(
      items: items,
      index: index < 0 ? 0 : index,
      temporary: temporary,
      clearTemporary: temporary == null,
      autoPlayArmed: true,
    );
    if (state.loadedVideoId == track.videoId &&
        _owns &&
        !_needsRestart &&
        state.status != StationPlaybackStatus.error) {
      _visitOf(track).opened = true;
      if (state.isPlaying) {
        _recordOpened();
      } else {
        await _playLoaded();
      }
      return;
    }
    await _playIndex(
      state.index,
      chosenByUser: true,
      opened: true,
      skipOffAir: false,
    );
  }

  /// Updates the focused station index and schedules auto-play after [settleDelay].
  ///
  /// [step] is the direction of the swipe (see [StationState.switchStep]).
  void onPageChanged(int index, {int step = 0}) {
    if (index < 0 || index >= state.items.length) return;
    _settleTimer?.cancel();
    state = state.copyWith(index: index, switchStep: step);
    if (!state.autoPlayArmed) return;
    _settleTimer = Timer(settleDelay, () {
      if (!ref.mounted || state.index != index) return;
      final target = state.items[index];
      if (state.loadedVideoId == target.videoId && _owns) return;
      unawaited(_playIndex(index));
    });
  }

  /// Arms auto-play for the station tab and starts the focused station when
  /// it is not already owned and loaded. Leaves an explicitly paused station
  /// untouched when returning to the same item.
  Future<void> ensurePlayingCurrent() async {
    if (!ref.mounted) return;
    final current = state.current;
    if (!state.autoPlayArmed) {
      state = state.copyWith(autoPlayArmed: true);
    }
    if (current == null) return;
    if (state.loadedVideoId == current.videoId && _owns) {
      return;
    }
    await _playIndex(state.index, chosenByUser: true);
  }

  /// Toggles play/pause for the focused station.
  Future<void> togglePlayPause() async {
    final current = state.current;
    if (current == null) return;
    if (state.loadedVideoId == current.videoId && _owns) {
      if (state.isPlaying) {
        await _pauseLoaded();
      } else if (_needsRestart || state.status == StationPlaybackStatus.error) {
        _recoveryAttempts = 0;
        await _playIndex(state.index, skipOffAir: false);
      } else {
        await _playLoaded();
      }
      return;
    }
    state = state.copyWith(autoPlayArmed: true);
    await _playIndex(state.index, chosenByUser: true);
  }

  /// Toggles play/pause for the loaded station (used by [StationMiniPlayer]).
  Future<void> toggleLoadedPlayPause() async {
    if (!state.isActive || !_owns) return;
    if (state.isPlaying) {
      await _pauseLoaded();
    } else if (_needsRestart || state.status == StationPlaybackStatus.error) {
      _recoveryAttempts = 0;
      final loadedIndex = state.items.indexWhere(
        (t) => t.videoId == state.loadedVideoId,
      );
      if (loadedIndex >= 0) {
        await _playIndex(loadedIndex, skipOffAir: false);
      }
    } else {
      await _playLoaded();
    }
  }

  /// Skips to the next/previous station (used by lock-screen controls),
  /// wrapping around at both ends.
  Future<void> skip(int delta) async {
    final count = state.items.length;
    if (count < 2) return;
    final next = (state.index + delta) % count;
    if (next == state.index) return;
    _settleTimer?.cancel();
    state = state.copyWith(
      index: next,
      switchStep: delta.sign,
      autoPlayArmed: true,
    );
    await _playIndex(next);
  }

  /// Stops station playback and returns ownership to the song player.
  /// Keeps ownership if another station started while stopping.
  Future<void> close() async {
    final owned = _owns;
    final release = _releaseBackendsForSong();
    final generation = _generation;
    await release;
    if (owned && ref.mounted && generation == _generation) {
      ref.read(playbackOwnerProvider.notifier).set(PlaybackOwner.song);
    }
  }

  /// Fully stops whichever backend (video or audio fallback) the station owns
  /// before ownership returns to [PlayerController].
  ///
  /// Concurrent callers share the in-flight release as long as no other
  /// station has started since it began.
  Future<void> _releaseBackendsForSong() {
    final pending = _pendingRelease;
    if (pending != null && _isReleasing) return pending;
    final generation = ++_generation;
    final completer = Completer<void>();
    _pendingRelease = completer.future;
    _pendingReleaseGeneration = generation;
    unawaited(
      _runRelease(generation).whenComplete(() {
        if (identical(_pendingRelease, completer.future)) {
          _pendingRelease = null;
        }
        completer.complete();
      }),
    );
    return completer.future;
  }

  Future<void> _runRelease(int generation) async {
    _visibilityGeneration++;
    _settleTimer?.cancel();
    _settleTimer = null;
    _endVisit();
    _liveStreamCancelToken?.cancel('handoff_to_song');
    _liveStreamCancelToken = null;

    // A station started meanwhile stops the previous one by itself, and a
    // stale release must not reset its state.
    bool isStale() => ref.mounted && generation != _generation;

    if (state.isUsingVideoBackend) {
      try {
        await _videoBackend.pause();
      } catch (_) {}
      if (isStale()) return;
      try {
        await _videoBackend.stop();
      } catch (_) {}
    } else if (state.isActive) {
      await _stopLoad(_videoLoad);
      if (isStale()) return;
      try {
        await _backend.pause();
      } catch (_) {}
      if (isStale()) return;
      try {
        await _backend.stop();
      } catch (_) {}
    }

    if (!ref.mounted || isStale()) return;
    _needsRestart = false;
    state = state.copyWith(
      status: StationPlaybackStatus.idle,
      clearLoaded: true,
      autoPlayArmed: false,
      isUsingVideoBackend: false,
      clearError: true,
    );
  }

  Future<void> _deactivate() async {
    await _releaseBackendsForSong();
  }

  Future<bool> _leaveTv({required bool chosenByUser}) async {
    if (!chosenByUser) return false;
    final leave = await ref.read(castStationPromptProvider.notifier).ask();
    if (!leave || !ref.mounted) return false;
    await ref.read(castControllerProvider.notifier).disconnect();
    return ref.mounted;
  }

  Future<void> _stopCurrentStationBackendQuietly() async {
    final wasVideo = state.isUsingVideoBackend;
    final wasActive = state.isActive;
    if (!wasVideo && !wasActive) return;
    final generation = _generation;
    _suppressEvents(generation);
    try {
      if (wasVideo) {
        try {
          await _videoBackend.pause();
        } catch (_) {}
        // The next station cleans up by itself.
        if (generation != _generation) return;
        try {
          await _videoBackend.stop();
        } catch (_) {}
      } else {
        // Its video may still be loading and would slow down the next one.
        await _stopLoad(_videoLoad);
        if (generation != _generation) return;
        try {
          await _backend.pause();
        } catch (_) {}
      }
    } finally {
      _allowEvents(generation);
    }
  }

  Future<void> _playIndex(
    int index, {
    bool recovery = false,
    bool chosenByUser = false,
    bool opened = false,
    bool skipOffAir = true,
    int offAirSkips = 0,
  }) async {
    if (index < 0 || index >= state.items.length) return;
    if (ref.read(playbackTargetProvider) != PlaybackTarget.phone) {
      if (!await _leaveTv(chosenByUser: chosenByUser)) return;
      if (index >= state.items.length) return;
    }
    final track = state.items[index];
    final step = state.switchStep;
    final generation = ++_generation;
    _visibilityGeneration++;
    _needsRestart = false;
    if (!recovery) _recoveryAttempts = 0;
    final visit = _visitOf(track);
    if (opened) visit.opened = true;

    final token = CancelToken();
    _liveStreamCancelToken?.cancel('play_index');
    _liveStreamCancelToken = token;

    if (!_owns) {
      await ref.read(playerControllerProvider.notifier).suspendForStation();
      if (!ref.mounted || generation != _generation) return;
      ref.read(playbackOwnerProvider.notifier).set(PlaybackOwner.station);
    } else {
      await _stopCurrentStationBackendQuietly();
      if (!ref.mounted || generation != _generation || !_owns) return;
    }
    final timing = _startTiming = _StartTiming(generation);

    state = state.copyWith(
      index: index,
      status: StationPlaybackStatus.loading,
      loadedVideoId: track.videoId,
      isUsingVideoBackend: false,
      clearError: true,
    );
    // An off-air station that was left can go now.
    _applyCatalog(ref.read(stationCatalogProvider));

    void onOffAir() => _handleOffAir(
      track,
      // A station that ends while playing says so instead of jumping away.
      skip: skipOffAir && !recovery,
      step: step,
      skips: offAirSkips,
    );

    // Prefer the live video stream when supported, on screen or not,
    // falling back seamlessly to audio-only HLS without surfacing an error.
    final videoApi = ref.read(ytmVideoStreamApiProvider);
    final wantVideo = _videoBackend.isSupported && videoApi != null;
    if (wantVideo) {
      final video = await _tryStartLiveVideo(
        track: track,
        generation: generation,
        cancelToken: token,
        recovery: recovery,
        timing: timing,
      );
      if (video == _LiveVideoStart.started ||
          !ref.mounted ||
          generation != _generation ||
          !_owns) {
        return;
      }
      if (video == _LiveVideoStart.offAir) {
        onOffAir();
        return;
      }
      // The audio would come from the same routes.
      if (video == _LiveVideoStart.refused) {
        _failUnavailable();
        return;
      }
    }

    final api = ref.read(ytmLiveStreamApiProvider);
    YtmStreamInfo? stream;
    for (var attempt = 1; attempt <= resolveAttempts; attempt++) {
      final stopwatch = Stopwatch()..start();
      var refused = false;
      try {
        stream = await api?.resolveLiveAudioStream(
          track.videoId,
          cancelToken: token,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) return;
        DeviceLog.write(
          'station',
          'resolve failed kind=${e.runtimeType} attempt=$attempt '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
        stream = null;
      } on YtmLiveEndedException {
        if (!ref.mounted || generation != _generation || !_owns) return;
        _noteEnded(track);
        onOffAir();
        return;
      } on YtmLiveRefusedException {
        refused = true;
        _noteRefused(attempt);
        stream = null;
      } catch (e) {
        DeviceLog.write(
          'station',
          'resolve failed kind=${e.runtimeType} attempt=$attempt '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
        stream = null;
      }
      if (!ref.mounted || generation != _generation || !_owns) return;
      if (stream != null) break;
      DeviceLog.write(
        'station',
        'resolve empty attempt=$attempt/$resolveAttempts '
            'recovery=$recovery elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      if (!wantVideo && attempt == 1 && !refused) {
        final offAir = await _isOffAir(track, token);
        if (!ref.mounted || generation != _generation || !_owns) return;
        if (offAir) {
          onOffAir();
          return;
        }
      }
      if (attempt < resolveAttempts) {
        await Future<void>.delayed(resolveRetryDelay);
        if (!ref.mounted || generation != _generation || !_owns) return;
      }
    }
    if (stream == null) {
      _failUnavailable();
      return;
    }
    timing.markResolved();
    try {
      await _backend.setVolume(ref.read(playerControllerProvider).volume);
      await _backend.setAudioSource(
        url: stream.url,
        track: track.copyWith(clearDurationSeconds: true),
        headers: stream.headers,
        isLive: true,
      );
      if (!ref.mounted || generation != _generation || !_owns) return;
      timing.markPrepared();
      await _backend.play();
    } catch (e) {
      if (!ref.mounted || generation != _generation) return;
      DeviceLog.write(
        'station',
        'start failed kind=${e.runtimeType} recovery=$recovery',
      );
      state = state.copyWith(
        status: StationPlaybackStatus.error,
        errorMessage: const AppMessage(
          AppMessageKind.audioLoadOrPlaybackFailed,
        ),
      );
    }
  }

  void _failUnavailable() {
    state = state.copyWith(
      status: StationPlaybackStatus.error,
      errorMessage: const AppMessage(AppMessageKind.streamUnavailable),
    );
  }

  void _noteRefused(int attempt) {
    if (!ref.mounted) return;
    DeviceLog.write('station', 'refused attempt=$attempt/$resolveAttempts');
    ref.read(stationAvailabilityProvider.notifier).noteRefused();
  }

  void _noteEnded(YtmTrack track) {
    DeviceLog.write('station', 'ended says=signed-in');
    ref.read(stationAvailabilityProvider.notifier).markOffAir(track.videoId);
  }

  Future<bool> _isOffAir(YtmTrack track, CancelToken cancelToken) async =>
      await ref
          .read(stationAvailabilityProvider.notifier)
          .check(track.videoId, cancelToken: cancelToken) ==
      YtmLiveAvailability.offAir;

  /// Moves on from [track], which is not being broadcast, or says so when it
  /// was asked for by name, is pinned, or too many were passed over already.
  void _handleOffAir(
    YtmTrack track, {
    required bool skip,
    required int step,
    required int skips,
  }) {
    final count = state.items.length;
    final canSkip =
        skip &&
        skips < maxOffAirSkips &&
        count > 1 &&
        // Not while the user is already swiping elsewhere.
        state.current?.videoId == track.videoId &&
        !ref.read(stationPinnedProvider).any((t) => t.videoId == track.videoId);
    DeviceLog.write('station', 'off air skip=$canSkip skips=$skips');
    if (!canSkip) {
      state = state.copyWith(
        status: StationPlaybackStatus.error,
        errorMessage: const AppMessage(AppMessageKind.stationOffAir),
      );
      return;
    }
    final direction = step < 0 ? -1 : 1;
    final next = (state.index + direction) % count;
    state = state.copyWith(
      index: next,
      switchStep: direction,
      clearTemporary: state.temporary?.videoId == track.videoId,
    );
    unawaited(_playIndex(next, offAirSkips: skips + 1));
  }

  Future<_LiveVideoStart> _tryStartLiveVideo({
    required YtmTrack track,
    required int generation,
    required CancelToken cancelToken,
    required bool recovery,
    required _StartTiming timing,
  }) async {
    final videoApi = ref.read(ytmVideoStreamApiProvider);
    if (videoApi == null || !_videoBackend.isSupported) {
      return _LiveVideoStart.unavailable;
    }

    YtmStreamInfo? stream;
    // Stays set when a later attempt fails for another reason.
    var refused = false;
    for (var attempt = 1; attempt <= resolveAttempts; attempt++) {
      final stopwatch = Stopwatch()..start();
      try {
        stream = await videoApi.resolveLiveVideoStream(
          track.videoId,
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) {
          return _LiveVideoStart.unavailable;
        }
        DeviceLog.write(
          'station',
          'video resolve failed kind=${e.runtimeType} attempt=$attempt '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
        stream = null;
      } on YtmLiveEndedException {
        if (!ref.mounted || generation != _generation || !_owns) {
          return _LiveVideoStart.unavailable;
        }
        _noteEnded(track);
        return _LiveVideoStart.offAir;
      } on YtmLiveRefusedException {
        refused = true;
        _noteRefused(attempt);
        stream = null;
      } catch (e) {
        DeviceLog.write(
          'station',
          'video resolve failed kind=${e.runtimeType} attempt=$attempt '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
        stream = null;
      }
      if (!ref.mounted || generation != _generation || !_owns) {
        return _LiveVideoStart.unavailable;
      }
      if (stream != null && stream.hasVideo && stream.isLive) break;
      stream = null;
      if (attempt == 1 && !refused) {
        final offAir = await _isOffAir(track, cancelToken);
        if (!ref.mounted || generation != _generation || !_owns) {
          return _LiveVideoStart.unavailable;
        }
        if (offAir) return _LiveVideoStart.offAir;
      }
      if (attempt < resolveAttempts) {
        await Future<void>.delayed(resolveRetryDelay);
        if (!ref.mounted || generation != _generation || !_owns) {
          return _LiveVideoStart.unavailable;
        }
      }
    }

    if (stream == null) {
      return refused ? _LiveVideoStart.refused : _LiveVideoStart.unavailable;
    }
    timing.markResolved();

    final int load;
    _suppressEvents(generation);
    try {
      try {
        final loaded = await _loadVideo(
          stream,
          () => ref.mounted && generation == _generation && _owns,
        );
        if (loaded == null) return _LiveVideoStart.unavailable;
        load = loaded;
      } catch (e) {
        DeviceLog.write(
          'station',
          'video start failed kind=${e.runtimeType} recovery=$recovery',
        );
        return _LiveVideoStart.unavailable;
      }

      timing.markPrepared();
      state = state.copyWith(isUsingVideoBackend: true);
    } finally {
      _allowEvents(generation);
    }

    try {
      if (!_isAppForeground) _resumeOnReturn = true;
      await _videoBackend.play();
      return _LiveVideoStart.started;
    } catch (e) {
      DeviceLog.write(
        'station',
        'video play failed kind=${e.runtimeType} recovery=$recovery',
      );
      _suppressEvents(generation);
      try {
        await _stopLoad(load);
        if (ref.mounted && generation == _generation) {
          state = state.copyWith(isUsingVideoBackend: false);
        }
      } finally {
        _allowEvents(generation);
      }
      return _LiveVideoStart.unavailable;
    }
  }

  /// Loads [stream] into the video player and returns the ID of the load. Null
  /// when the station is no longer wanted, or when something else took the
  /// player over.
  Future<int?> _loadVideo(
    YtmStreamInfo stream,
    bool Function() isCurrent,
  ) async {
    await _videoBackend.setVolume(_videoVolume);
    await _videoBackend.setPreferredMaxHeight(null, applyNow: false);
    await _videoBackend.setReducedQuality(false);
    await _videoBackend.setSpeed(1.0);
    // A newer station may be loading already.
    if (!isCurrent()) return null;
    final loading = _videoBackend.setVideoSource(
      url: stream.url,
      headers: stream.headers,
      fallbackUrl: stream.fallbackUrl,
      isLive: true,
    );
    final load = _videoLoad = _videoBackend.loadId;
    try {
      await loading;
    } catch (_) {
      await _stopLoad(load);
      rethrow;
    }
    if (isCurrent()) {
      if (load == _videoBackend.loadId) return load;
      DeviceLog.write('station', 'video load lost');
      return null;
    }
    await _stopLoad(load);
    return null;
  }

  /// Stops the video player unless it is about another load by now. Stopping
  /// that one would leave its station loading forever.
  Future<void> _stopLoad(int? load) async {
    if (load == null || load != _videoBackend.loadId) return;
    try {
      await _videoBackend.stop();
    } catch (_) {}
  }

  /// Writes where the wait for the first sound went, once per start.
  void _logStartTiming({required bool video}) {
    final timing = _startTiming;
    _startTiming = null;
    if (timing == null || timing.generation != _generation) return;
    DeviceLog.write(
      'station',
      'start video=$video resolveMs=${timing.resolveMs} '
          'prepareMs=${timing.prepareMs} totalMs=${timing.totalMs}',
    );
  }

  /// The running visit when it is one of [track], else a new one.
  _StationVisit _visitOf(YtmTrack track) {
    final visit = _visit;
    if (visit != null && visit.videoId == track.videoId) return visit;
    _endVisit();
    return _visit = _StationVisit(track.videoId, _account);
  }

  void _endVisit() {
    _visit = null;
    _watchTimer?.cancel();
    _watchTimer = null;
  }

  (String, int) get _account {
    final auth = ref.read(authControllerProvider);
    return (auth.feedCacheScope, auth.feedRevision);
  }

  /// Counts the playing time of a station that was not opened by name.
  ///
  /// The OS may stop a video in the background without a state change, so its
  /// time counts only while the app is in front.
  void _syncWatchTimer() {
    final visit = _visit;
    final counts =
        visit != null &&
        !visit.playsRecorded &&
        state.isPlaying &&
        state.loadedVideoId == visit.videoId &&
        (!state.isUsingVideoBackend || _isAppForeground);
    if (!counts) {
      _watchTimer?.cancel();
      _watchTimer = null;
      return;
    }
    _watchTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (++visit.playedSeconds < playedAfterSeconds) return;
      _recordPlay(visit);
      _syncWatchTimer();
    });
  }

  /// Records a station the user opened as soon as it plays.
  void _recordOpened() {
    final visit = _visit;
    final track = state.loadedTrack;
    if (visit == null || !visit.opened || track?.videoId != visit.videoId) {
      return;
    }
    if (!visit.openedRecorded) {
      visit.openedRecorded = true;
      if (!_isHidden(track!)) {
        ref.read(stationHistoryProvider.notifier).record(track);
      }
    }
    _recordPlay(visit);
    _syncWatchTimer();
  }

  /// Records the visit in the recent tracks and the account history, once.
  void _recordPlay(_StationVisit visit) {
    final track = state.loadedTrack;
    if (visit.playsRecorded || track?.videoId != visit.videoId) return;
    visit.playsRecorded = true;
    ref.read(playerControllerProvider.notifier).recordExternalRecent(track!);
    final signedIn = ref.read(authControllerProvider).isSignedIn;
    if (!signedIn ||
        visit.account != _account ||
        !ref.read(playbackHistoryProvider)) {
      return;
    }
    final api = ref.read(ytmInnerTubeClientProvider);
    unawaited(() async {
      try {
        await api.startPlaybackHistory(track.videoId);
      } catch (_) {}
    }());
  }
}

/// What is known about the stay at one station, from start to leaving it.
class _StationVisit {
  _StationVisit(this.videoId, this.account);

  final String videoId;

  /// Account the visit began with. Another one must not get it in its history.
  final (String, int) account;

  /// Picked by name on another page, not reached by swiping.
  bool opened = false;
  bool openedRecorded = false;
  bool playsRecorded = false;
  int playedSeconds = 0;
}

/// Splits the wait for a station into resolving, preparing and the total,
/// counted from when the previous one was stopped.
class _StartTiming {
  _StartTiming(this.generation);

  final int generation;
  final Stopwatch _stopwatch = Stopwatch()..start();
  int resolveMs = 0;
  int prepareMs = 0;

  int get totalMs => _stopwatch.elapsedMilliseconds;

  void markResolved() => resolveMs = totalMs;

  void markPrepared() => prepareMs = totalMs - resolveMs;
}

final stationControllerProvider =
    NotifierProvider<StationController, StationState>(StationController.new);
