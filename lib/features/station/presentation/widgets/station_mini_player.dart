import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../player/presentation/widgets/video_surface_view.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_models.dart';
import '../controllers/station_controller.dart';
import 'station_live_badge.dart';

/// ステーション再生中のミニプレイヤー。タップでステーションページへ戻る。
/// 曲用の全画面プレイヤーは開かない。
class StationMiniPlayer extends ConsumerWidget {
  const StationMiniPlayer({super.key, this.enableBlur = true});

  final bool enableBlur;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(stationControllerProvider);
    final track = state.loadedTrack;
    if (track == null) return const SizedBox.shrink();
    final controller = ref.read(stationControllerProvider.notifier);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final ownsPlayback =
        ref.watch(playbackOwnerProvider) == PlaybackOwner.station;
    final showVideoThumbnail =
        ownsPlayback && state.isUsingVideoBackend && !lowPowerMode;
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final isLoading = state.status == StationPlaybackStatus.loading;

    return GestureDetector(
      key: const Key('station_mini_player'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        ref.read(playerOverlayControllerProvider).collapse();
        GoRouter.of(context).go('/station');
      },
      child: SizedBox(
        height: PlayerArtworkLayout.miniPlayerHeight,
        child: FrostedGlassSurface(
          borderRadius: BorderRadius.circular(999),
          lowPowerMode: lowPowerMode,
          enableBlur: enableBlur,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              PlayerArtworkLayout.miniArtworkLeftPadding,
              0,
              4,
              0,
            ),
            child: Row(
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
  }
}

/// ミニプレイヤーを出すか（曲の内容がある、またはステーション再生中）。
final miniPlayerVisibleProvider = Provider<bool>((ref) {
  final song = ref.watch(
    playerControllerProvider.select((s) => s.hasMiniPlayerContent),
  );
  final station = ref.watch(
    stationControllerProvider.select((s) => s.isActive),
  );
  return song || station;
});
