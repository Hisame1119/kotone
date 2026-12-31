import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/tap_target.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/player_models.dart';
import '../providers/player_providers.dart';
import '../providers/video_surface_provider.dart';
import '../widgets/video_surface_view.dart';

/// Landscape fullscreen video playback route launched from the main player's
/// 16:9 video expand icon.
class FullscreenVideoScreen extends ConsumerStatefulWidget {
  const FullscreenVideoScreen({super.key});

  @override
  ConsumerState<FullscreenVideoScreen> createState() =>
      _FullscreenVideoScreenState();
}

class _FullscreenVideoScreenState extends ConsumerState<FullscreenVideoScreen>
    with WidgetsBindingObserver {
  late final VideoSurfaceLeaseNotifier _leaseNotifier;
  late final VideoFullscreenActiveNotifier _fullscreenNotifier;
  bool _ownedFullscreenFallback = false;
  bool _autoPopScheduled = false;

  static bool get _isMobileSystemUiPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _leaseNotifier = ref.read(videoSurfaceLeaseProvider.notifier);
    _fullscreenNotifier = ref.read(videoFullscreenActiveProvider.notifier);
    if (_isMobileSystemUiPlatform) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final resumed =
          (WidgetsBinding.instance.lifecycleState ??
              AppLifecycleState.resumed) ==
          AppLifecycleState.resumed;
      _leaseNotifier.setAppResumed(resumed);
      // When mounted directly (e.g., in standalone tests), acquire the lease
      // and active flag here so fullscreen video still works end-to-end.
      if (!ref.read(videoFullscreenActiveProvider)) {
        _ownedFullscreenFallback = true;
        _leaseNotifier.acquire(kFullscreenVideoLease);
        _fullscreenNotifier.setActive(true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _leaseNotifier.setAppResumed(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_isMobileSystemUiPlatform) {
      // Restore the app's default manual system overlays without enabling
      // edge-to-edge transparency changes.
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: SystemUiOverlay.values,
        ),
      );
    }
    if (_ownedFullscreenFallback) {
      final fullscreenNotifier = _fullscreenNotifier;
      final leaseNotifier = _leaseNotifier;
      unawaited(
        Future<void>.microtask(() {
          fullscreenNotifier.setActive(false);
          leaseNotifier.release(kFullscreenVideoLease);
        }),
      );
    }
    super.dispose();
  }

  bool _shouldAutoExitForState(PlayerQueueState playerState) {
    final track = playerState.currentTrack;
    if (track == null) return true;
    final pairing = playerState.currentPairing;
    if (pairing == null) return false;
    final matchesCurrent =
        pairing.canonicalTrack.videoId == track.videoId ||
        pairing.videoTrack?.videoId == track.videoId;
    return matchesCurrent && !pairing.canSwitchToVideo;
  }

  void _scheduleAutoPop() {
    if (_autoPopScheduled) return;
    _autoPopScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(Navigator.of(context).maybePop());
    });
  }

  Widget _buildFallbackArtwork(YtmTrack? track) {
    if (track == null) {
      return const ColoredBox(color: Colors.black);
    }
    final offlineUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => s.offlineArtworkUrlFor(track.videoId),
      ),
    );
    return Center(
      child: AspectRatio(
        aspectRatio: 16.0 / 9.0,
        child: FittedBox(
          fit: BoxFit.cover,
          alignment: Alignment.center,
          clipBehavior: Clip.hardEdge,
          child: YtmArtwork(
            artworkUrl: offlineUrl ?? track.artworkUrl,
            size: 544,
            networkSize: 544,
            borderRadius: BorderRadius.zero,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<PlayerQueueState>(playerControllerProvider, (_, next) {
      if (_shouldAutoExitForState(next)) {
        _scheduleAutoPop();
      }
    });

    final track = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack),
    );
    final isTvMode = ref.watch(isTvModeProvider);
    final exitLabel = context.l10n.playerVideoExitFullscreen;

    return Scaffold(
      key: const Key('fullscreen_video_screen'),
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black,
              child: VideoSurfaceView(
                key: const Key('fullscreen_video_surface'),
                fit: BoxFit.contain,
                fallback: _buildFallbackArtwork(track),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: AlignmentDirectional.bottomEnd,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Semantics(
                  container: true,
                  button: true,
                  label: exitLabel,
                  excludeSemantics: true,
                  child: SizedBox(
                    width: kMinTapTarget,
                    height: kMinTapTarget,
                    child: IconButton(
                      key: const Key('fullscreen_video_exit_btn'),
                      autofocus: isTvMode,
                      tooltip: exitLabel,
                      constraints: kMinTapTargetConstraints,
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                      ),
                      onPressed: () =>
                          unawaited(Navigator.of(context).maybePop()),
                      icon: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.56),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                          ),
                        ),
                        child: const SizedBox(
                          width: 36,
                          height: 36,
                          child: Icon(
                            Icons.fullscreen_exit_rounded,
                            size: 22,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
