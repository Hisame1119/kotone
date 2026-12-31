import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/tv_platform.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../ytm/domain/video_pairing_models.dart';
import '../../data/video_backend.dart';
import '../providers/player_providers.dart';

/// Reusable video rendering surface backed by [VideoPlaybackBackend].
///
/// Displays [fallback] while [active] is false, while the video surface is not
/// yet initialized, or when the surface reports an error.
class VideoSurfaceView extends ConsumerWidget {
  const VideoSurfaceView({
    super.key,
    required this.fallback,
    this.backend,
    this.fit = BoxFit.contain,
    this.active = true,
    this.maintainAspectRatio = false,
  });

  /// Fallback widget shown when the video surface is inactive, loading, or failed.
  final Widget fallback;

  /// Optional explicit backend; defaults to [videoBackendProvider].
  final VideoPlaybackBackend? backend;

  /// How the video frames fit inside the available bounds.
  final BoxFit fit;

  /// When false, skips rendering the video texture and shows [fallback].
  final bool active;

  /// When true, wraps the rendered surface in an [AspectRatio] matching the
  /// video's reported aspect ratio.
  final bool maintainAspectRatio;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!active) return fallback;
    final VideoPlaybackBackend resolvedBackend =
        backend ?? ref.watch(videoBackendProvider);
    if (!resolvedBackend.isSupported) return fallback;

    return ValueListenableBuilder<VideoSurfaceState>(
      valueListenable: resolvedBackend.surfaceListenable,
      builder: (context, surfaceState, _) {
        if (!surfaceState.isReady || surfaceState.hasError) {
          return fallback;
        }
        final surface = resolvedBackend.buildSurface(fit: fit);
        if (maintainAspectRatio) {
          return Center(
            child: AspectRatio(
              aspectRatio: surfaceState.aspectRatio,
              child: surface,
            ),
          );
        }
        return surface;
      },
    );
  }
}

/// Whether small previews (mini-player, artwork in flight) show the running
/// video instead of the cover. Low-power mode and Google TV keep the still cover.
final videoThumbnailEnabledProvider = Provider<bool>((ref) {
  if (ref.watch(effectiveLowPowerProvider) || ref.watch(isTvModeProvider)) {
    return false;
  }
  return ref.watch(
    playerControllerProvider.select(
      (s) =>
          s.isUsingVideoBackend && s.activeMediaMode == PlayerMediaMode.video,
    ),
  );
});

/// The running video cropped to fill its box, or [fallback] (the cover).
///
/// Only one place draws the video at a time. The caller sets [active] from the
/// expansion progress: mini-player at 0, artwork in flight in between, main
/// player at 1.
class VideoThumbnail extends ConsumerWidget {
  const VideoThumbnail({
    super.key,
    required this.active,
    required this.borderRadius,
    required this.fallback,
    this.enabled,
  });

  final bool active;
  final BorderRadius borderRadius;
  final Widget fallback;

  /// Optional override for [videoThumbnailEnabledProvider], used by owners
  /// outside `playerControllerProvider` (such as `StationMiniPlayer`).
  final bool? enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!active) return fallback;
    final bool isEnabled = enabled ?? ref.watch(videoThumbnailEnabledProvider);
    if (!isEnabled) return fallback;
    return ClipRRect(
      borderRadius: borderRadius,
      child: VideoSurfaceView(fit: BoxFit.cover, fallback: fallback),
    );
  }
}
