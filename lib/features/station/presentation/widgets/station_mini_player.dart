import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../player/presentation/widgets/sleep_timer_indicator.dart';
import '../../../player/presentation/widgets/video_surface_view.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_models.dart';
import '../controllers/station_controller.dart';
import 'station_live_badge.dart';

/// Returns whether releasing a horizontal drag should dismiss the station.
///
/// [offset] is the horizontal drag delta and [velocity] is the release velocity
/// (both positive to the right). Thresholds are heavier than track skipping to
/// avoid accidental dismissal.
@visibleForTesting
bool shouldDismissStationSwipe({
  required double offset,
  required double velocity,
  required double width,
}) {
  if (offset == 0 || width <= 0) return false;
  final alongVelocity = velocity * offset.sign;
  if (alongVelocity >= 700) return true;
  return offset.abs() >= width * 0.3 && alongVelocity > -700;
}

/// Mini-player shown while a station is active. Tapping returns to `/station`,
/// and swiping left or right dismisses the station. Never opens the song full player.
class StationMiniPlayer extends ConsumerStatefulWidget {
  const StationMiniPlayer({
    super.key,
    this.enableBlur = true,
    this.onExitingChanged,
  });

  final bool enableBlur;

  /// True while the swipe-dismiss slide-out animation is running so the host
  /// keeps the widget mounted until the slide finishes.
  final ValueChanged<bool>? onExitingChanged;

  @override
  ConsumerState<StationMiniPlayer> createState() => _StationMiniPlayerState();
}

class _StationMiniPlayerState extends ConsumerState<StationMiniPlayer> {
  double _offsetX = 0.0;
  bool _dragging = false;

  /// True once swipe dismissal has committed; ignores further gestures.
  bool _exiting = false;
  bool _slideDone = false;
  double _exitFromX = 0.0;
  double _exitToX = 1.0;

  /// Snapshot rendered while sliding out after station state becomes idle.
  StationState? _exitState;

  void _onDragEnd(double velocity) {
    final width = context.size?.width ?? 0.0;
    if (!shouldDismissStationSwipe(
      offset: _offsetX,
      velocity: velocity,
      width: width,
    )) {
      _resetDrag();
      return;
    }
    setState(() {
      _dragging = false;
      _exiting = true;
      _slideDone = false;
      _exitState = ref.read(stationControllerProvider);
      _exitFromX = _offsetX;
      _exitToX = _offsetX + _offsetX.sign * MediaQuery.sizeOf(context).width;
      _offsetX = _exitToX;
    });
    widget.onExitingChanged?.call(true);
    unawaited(_close());
  }

  Future<void> _close() async {
    await ref.read(stationControllerProvider.notifier).close();
    if (!mounted || !_exiting) return;
    if (ref.read(stationControllerProvider).isActive) {
      // Another station started while closing.
      _cancelExit();
    } else if (_slideDone) {
      widget.onExitingChanged?.call(false);
    }
  }

  void _onSlideEnd() {
    if (!_exiting) return;
    _slideDone = true;
    if (!ref.read(stationControllerProvider).isActive) {
      widget.onExitingChanged?.call(false);
    }
  }

  void _cancelExit() {
    setState(() {
      _exiting = false;
      _exitState = null;
      _offsetX = 0.0;
    });
    widget.onExitingChanged?.call(false);
  }

  void _resetDrag() {
    if (_exiting) return;
    setState(() {
      _dragging = false;
      _offsetX = 0.0;
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(stationControllerProvider.select((s) => s.isActive), (
      previous,
      active,
    ) {
      // Restore position if another station starts during the exit slide.
      if (_exiting && previous == false && active) _cancelExit();
    });
    final live = ref.watch(stationControllerProvider);
    final state = _exiting && !live.isActive ? (_exitState ?? live) : live;
    final track = state.loadedTrack;
    if (track == null) return const SizedBox.shrink();
    final controller = ref.read(stationControllerProvider.notifier);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final isTvMode = ref.watch(isTvModeProvider);
    final ownsPlayback =
        ref.watch(playbackOwnerProvider) == PlaybackOwner.station;
    final showVideoThumbnail =
        ownsPlayback && state.isUsingVideoBackend && !lowPowerMode && !isTvMode;
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final isLoading = state.status == StationPlaybackStatus.loading;

    void openStation() {
      ref.read(playerOverlayControllerProvider).collapse();
      GoRouter.of(context).go('/station');
    }

    final infoRow = Row(
      children: [
        SizedBox.square(
          dimension: PlayerArtworkLayout.miniArtworkSize,
          child: VideoThumbnail(
            key: const Key('station_mini_player_video'),
            active: showVideoThumbnail,
            enabled: showVideoThumbnail,
            borderRadius: BorderRadius.circular(10),
            fallback: YtmArtwork(
              artworkUrl: track.artworkUrl,
              size: PlayerArtworkLayout.miniArtworkSize,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: surface.foreground,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  const StationLiveBadge(compact: true),
                  const SizedBox(width: 6),
                  SleepTimerIndicator.badge(
                    key: const Key('station_mini_sleep_timer'),
                    color: surface.fg(0.72),
                  ),
                  Expanded(
                    child: Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: surface.fg(0.66),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );

    final bar = GestureDetector(
      key: const Key('station_mini_player'),
      behavior: HitTestBehavior.opaque,
      onTap: openStation,
      onHorizontalDragStart: (_) => setState(() => _dragging = true),
      onHorizontalDragUpdate: (details) {
        if (!_exiting) setState(() => _offsetX += details.delta.dx);
      },
      onHorizontalDragCancel: _resetDrag,
      onHorizontalDragEnd: (details) {
        if (!_exiting) _onDragEnd(details.primaryVelocity ?? 0.0);
      },
      child: SizedBox(
        height: PlayerArtworkLayout.miniPlayerHeight,
        child: FrostedGlassSurface(
          borderRadius: BorderRadius.circular(999),
          lowPowerMode: lowPowerMode,
          enableBlur: widget.enableBlur && !_exiting,
          boxShadow: isTvMode ? const [] : null,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              PlayerArtworkLayout.miniArtworkLeftPadding,
              0,
              4,
              0,
            ),
            child: Row(
              children: [
                Expanded(
                  child: isTvMode
                      ? TvFocusSurface(
                          ownsFocus: true,
                          focusNode: ref.watch(
                            tvStationMiniPlayerFocusNodeProvider,
                          ),
                          borderRadius: BorderRadius.circular(999),
                          onActivate: openStation,
                          child: infoRow,
                        )
                      : infoRow,
                ),
                TactileScaleTap(
                  pressedScale: 0.90,
                  child: IconButton(
                    key: const Key('station_mini_play_btn'),
                    tooltip: state.isPlaying
                        ? l10n.commonPause
                        : l10n.commonPlay,
                    constraints: kMinTapTargetConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: () =>
                        unawaited(controller.toggleLoadedPlayPause()),
                    icon: isLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            state.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 26,
                            color: surface.foreground,
                          ),
                  ),
                ),
                IconButton(
                  key: const Key('station_mini_close_btn'),
                  tooltip: l10n.stationClose,
                  constraints: kMinTapTargetConstraints,
                  padding: EdgeInsets.zero,
                  onPressed: () => unawaited(controller.close()),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 22,
                    color: surface.foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final animatedBar = IgnorePointer(
      ignoring: _exiting,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: _offsetX),
        duration: _dragging ? Duration.zero : const Duration(milliseconds: 220),
        curve: AppMotion.standard,
        onEnd: _onSlideEnd,
        builder: (context, dx, child) {
          final opacity = _exiting
              ? (1.0 - (dx - _exitFromX) / (_exitToX - _exitFromX)).clamp(
                  0.0,
                  1.0,
                )
              : 1.0;
          return Opacity(
            opacity: opacity,
            child: Transform.translate(offset: Offset(dx, 0), child: child),
          );
        },
        child: bar,
      ),
    );

    if (!isTvMode) return animatedBar;

    return Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          final target = ref.read(tvMiniPlayerReturnFocusProvider);
          if (target != null &&
              target.context != null &&
              target.context!.mounted &&
              target.parent != null &&
              target.canRequestFocus) {
            target.requestFocus();
            return KeyEventResult.handled;
          }
          node.focusInDirection(TraversalDirection.up);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          final songNode = ref.read(tvMiniPlayerFocusNodeProvider);
          if (songNode.context != null &&
              songNode.context!.mounted &&
              songNode.parent != null &&
              songNode.canRequestFocus) {
            songNode.requestFocus();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: animatedBar,
    );
  }
}

/// Number of visible mini-player rows (0, 1, or 2). Stacks to 2 only when a
/// station is active and a song is loaded; a resume candidate alone stays at 1.
final miniPlayerCountProvider = Provider<int>((ref) {
  final station = ref.watch(
    stationControllerProvider.select((s) => s.isActive),
  );
  final (hasTrack, hasContent) = ref.watch(
    playerControllerProvider.select(
      (s) => (s.currentTrack != null, s.hasMiniPlayerContent),
    ),
  );
  if (station) return hasTrack ? 2 : 1;
  return hasContent ? 1 : 0;
});

/// Whether at least one mini-player bar is visible (song content or active station).
final miniPlayerVisibleProvider = Provider<bool>(
  (ref) => ref.watch(miniPlayerCountProvider) > 0,
);
