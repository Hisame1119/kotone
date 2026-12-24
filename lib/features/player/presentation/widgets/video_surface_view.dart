import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
