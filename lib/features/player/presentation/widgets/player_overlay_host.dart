import 'dart:ui' show lerpDouble;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/ui_motion.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../providers/player_overlay_provider.dart';
import '../providers/player_providers.dart';
import '../screens/full_screen_player_screen.dart';
import 'mini_player.dart';

/// ルート全体の上でミニプレイヤー・全画面プレイヤー・サムネイル飛行遷移を一元管理するホスト。
class PlayerOverlayHost extends ConsumerStatefulWidget {
  const PlayerOverlayHost({
    super.key,
    required this.location,
    required this.child,
  });

  final String location;
  final Widget child;

  @override
  ConsumerState<PlayerOverlayHost> createState() => _PlayerOverlayHostState();
}

class _PlayerOverlayHostState extends ConsumerState<PlayerOverlayHost>
    with TickerProviderStateMixin {
  final GlobalKey _hostKey = GlobalKey();
  late final AnimationController _expandController;
  late final AnimationController _miniAppearController;
  late final Animation<double> _miniAppearCurve;
  late final PlayerOverlayController _overlayController;

  @override
  void initState() {
    super.initState();
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    final hasInitialTrack = ref
        .read(playerControllerProvider)
        .hasMiniPlayerContent;
    _miniAppearController = AnimationController(
      vsync: this,
      duration: AppMotion.medium,
      value: hasInitialTrack ? 1.0 : 0.0,
    );
    _miniAppearCurve = CurvedAnimation(
      parent: _miniAppearController,
      curve: AppMotion.standard,
    );
    _overlayController = ref.read(playerOverlayControllerProvider)
      ..attach(_expandController);
  }

  @override
  void dispose() {
    _overlayController.detach(_expandController);
    _miniAppearController.dispose();
    _expandController.dispose();
    super.dispose();
  }

  Rect? _toHostRect(Rect? globalRect) {
    if (globalRect == null) return null;
    final box = _hostKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return globalRect;
    final localTopLeft = box.globalToLocal(globalRect.topLeft);
    return localTopLeft & globalRect.size;
  }

  @override
  Widget build(BuildContext context) {
    // 候補（最後に再生した曲）から実際の曲に替わる時は出現し直さない。
    ref.listen<bool>(
      playerControllerProvider.select((s) => s.hasMiniPlayerContent),
      (prev, next) {
        if (prev == false && next == true) {
          _miniAppearController.forward(from: 0.0);
        } else if (next == false) {
          _miniAppearController.value = 0.0;
        }
      },
    );
    final overlay = ref.watch(playerOverlayControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final hasErrorBanner = ref.watch(
      playerControllerProvider.select((s) => s.errorMessage != null),
    );
    final currentTrack = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack),
    );
    final hasMini = ref.watch(
      playerControllerProvider.select((s) => s.hasMiniPlayerContent),
    );
    final offlineArtworkUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => currentTrack == null
            ? null
            : s.offlineArtworkUrlFor(currentTrack.videoId),
      ),
    );
    final effectiveArtworkUrl = offlineArtworkUrl ?? currentTrack?.artworkUrl;
    final isMainTabRoute =
        widget.location == '/home' ||
        widget.location == '/search' ||
        widget.location == '/library';
    final navCollapsed =
        isMainTabRoute && ref.watch(appNavBarCollapsedProvider);

    if (currentTrack == null && _expandController.value > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            ref.read(playerControllerProvider).currentTrack == null &&
            _expandController.value > 0) {
          _expandController.value = 0.0;
        }
      });
    }

    return LayoutBuilder(
      key: _hostKey,
      builder: (context, constraints) {
        final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        final safePadding = MediaQuery.paddingOf(context);

        return AnimatedBuilder(
          animation: Listenable.merge([
            _expandController,
            _miniAppearController,
            overlay,
          ]),
          builder: (context, child) {
            final progress = _expandController.value.clamp(0.0, 1.0);
            // _expandController 側で AppMotion.standard 済みのため二重イージングを避ける
            final curved = progress;
            final miniOpacity = (1.0 - (progress / 0.28)).clamp(0.0, 1.0);
            final appearVal = _miniAppearCurve.value.clamp(0.0, 1.0);
            final miniAlpha = miniOpacity * appearVal;
            final miniAppearSlideY = (1.0 - appearVal) * 24.0;
            final miniBottom = PlayerArtworkLayout.computeMiniBottom(
              safePadding: safePadding,
              isMainTabRoute: isMainTabRoute && !navCollapsed,
            );

            final miniArtRect = PlayerArtworkLayout.computeMiniArtworkRect(
              viewportSize: viewportSize,
              safePadding: safePadding,
              isMainTabRoute: isMainTabRoute,
              navCollapsed: navCollapsed,
            );
            final windowSize = MediaQuery.sizeOf(context);
            final layoutClass = AppLayoutClass.resolve(
              viewportSize,
              settings,
              AppLayout.canLockOrientation(windowSize: windowSize),
            );
            final expandedArtRect =
                PlayerArtworkLayout.computeExpandedArtworkRect(
                  viewportSize: viewportSize,
                  safePadding: safePadding,
                  showLyrics: overlay.showLyrics,
                  layoutClass: layoutClass,
                  hasErrorBanner: hasErrorBanner,
                  showWebVolumeBar: FullScreenPlayerScreen.showWebVolumeBar,
                  hinge: AppLayout.verticalHinge(
                    MediaQuery.displayFeaturesOf(context),
                    viewportSize,
                  ),
                );

            final sourceRect = _toHostRect(overlay.flightSourceRect);
            final startRect = sourceRect ?? miniArtRect;
            final startRadius = sourceRect != null
                ? overlay.flightSourceRadius
                : 10.0;
            final endRadius = (!overlay.showLyrics || layoutClass.isWide)
                ? 16.0
                : 9.0;

            late final Rect flyingRect;
            late final double flyingRadius;
            late final double flyingOpacity;
            if (sourceRect != null) {
              flyingRect = Rect.lerp(startRect, expandedArtRect, curved)!;
              flyingRadius = lerpDouble(startRadius, endRadius, curved)!;
              flyingOpacity = 1.0;
            } else {
              // YTMImmersionMobile 準拠の2段階 FLIP:
              // 前半 0..25% は中央ほぼ等倍のまま下降し、後半 25..100% で左端ミニサムネへ縮小着地
              final dismiss = (1.0 - progress).clamp(0.0, 1.0);
              final centerY = lerpDouble(
                expandedArtRect.center.dy,
                miniArtRect.center.dy,
                dismiss,
              )!;
              final phase2 = ((dismiss - 0.25) / 0.75).clamp(0.0, 1.0);
              final centerX = lerpDouble(
                expandedArtRect.center.dx,
                miniArtRect.center.dx,
                phase2,
              )!;
              final double side = dismiss <= 0.25
                  ? expandedArtRect.width *
                        lerpDouble(1.0, 0.96, dismiss / 0.25)!
                  : lerpDouble(
                      expandedArtRect.width * 0.96,
                      miniArtRect.width,
                      phase2,
                    )!;
              flyingRect = Rect.fromCenter(
                center: Offset(centerX, centerY),
                width: side,
                height: side,
              );
              flyingRadius = lerpDouble(endRadius, startRadius, phase2)!;
              flyingOpacity = dismiss <= 0.88
                  ? lerpDouble(1.0, 0.9, dismiss / 0.88)!
                  : lerpDouble(
                      0.9,
                      0.0,
                      ((dismiss - 0.88) / 0.10).clamp(0.0, 1.0),
                    )!;
            }
            final sheetSlideY = sourceRect != null
                ? (1.0 - curved) *
                      (viewportSize.height -
                              miniBottom -
                              PlayerArtworkLayout.miniPlayerHeight)
                          .clamp(0.0, viewportSize.height)
                : (1.0 - curved) * 28.0;
            final sheetTopRadius = sourceRect != null
                ? lerpDouble(24.0, 0.0, curved)!
                : 0.0;

            return PopScope(
              canPop: currentTrack == null || !overlay.isExpanded,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop && currentTrack != null && overlay.isExpanded) {
                  overlay.collapse();
                }
              },
              child: Stack(
                children: [
                  ExcludeSemantics(
                    excluding: progress >= 0.99,
                    child: IgnorePointer(
                      ignoring: progress > 0.05,
                      child: Transform.scale(
                        scale: 1.0 - (0.035 * curved),
                        alignment: Alignment.center,
                        child: child!,
                      ),
                    ),
                  ),
                  if (hasMini && progress < 1.0)
                    AnimatedPositioned(
                      duration: AppMotion.page,
                      curve: AppMotion.standard,
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height:
                          miniBottom +
                          PlayerArtworkLayout.miniPlayerHeight +
                          36.0,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          duration: AppMotion.medium,
                          curve: AppMotion.standard,
                          opacity: !isMainTabRoute ? miniAlpha : 0.0,
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x00000000),
                                  Color(0xBD030306),
                                  Color(0xF0030306),
                                ],
                                stops: [0.0, 0.55, 1.0],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (hasMini && progress < 1.0)
                    AnimatedPositioned(
                      key: const ValueKey('overlay_mini_player'),
                      duration: AppMotion.page,
                      curve: AppMotion.standard,
                      left: 0,
                      right: 0,
                      bottom: miniBottom,
                      child: IgnorePointer(
                        ignoring: progress > 0.1,
                        child: Opacity(
                          opacity: miniAlpha,
                          child: Transform.translate(
                            offset: Offset(0, miniAppearSlideY),
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: PlayerArtworkLayout
                                      .floatingHorizontalMargin,
                                ),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth:
                                        PlayerArtworkLayout.floatingMaxWidth,
                                  ),
                                  child: AnimatedPadding(
                                    duration: AppMotion.page,
                                    curve: AppMotion.standard,
                                    padding: EdgeInsets.only(
                                      left: navCollapsed
                                          ? PlayerArtworkLayout
                                                    .floatingNavHeight +
                                                PlayerArtworkLayout
                                                    .collapsedNavGap
                                          : 0.0,
                                    ),
                                    child: MiniPlayer(
                                      hideArtwork: progress > 0.0,
                                      enableBlur: miniAlpha >= 0.99,
                                      compact: navCollapsed,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (currentTrack != null && progress > 0.0)
                    Positioned.fill(
                      key: const ValueKey('overlay_full_player'),
                      child: IgnorePointer(
                        ignoring: progress < 0.05,
                        child: Transform.translate(
                          offset: Offset(0, sheetSlideY),
                          child: ClipRRect(
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(sheetTopRadius),
                            ),
                            clipBehavior: sheetTopRadius <= 0.01
                                ? Clip.none
                                : Clip.antiAlias,
                            child: Builder(
                              builder: (innerContext) {
                                final media = MediaQuery.of(innerContext);
                                final topPad = sourceRect != null
                                    ? media.padding.top * curved
                                    : media.padding.top;
                                return MediaQuery(
                                  data: media.copyWith(
                                    padding: media.padding.copyWith(
                                      top: topPad,
                                    ),
                                  ),
                                  child: FullScreenPlayerScreen(
                                    hideActiveArtwork: progress < 1.0,
                                    overlayProgress: progress,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (currentTrack != null && progress > 0.0 && progress < 1.0)
                    Positioned.fromRect(
                      key: const ValueKey('overlay_flying_artwork'),
                      rect: flyingRect,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: flyingOpacity,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(flyingRadius),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.48),
                                  blurRadius: 20 * curved + 4,
                                  offset: Offset(0, 8 * curved),
                                ),
                              ],
                            ),
                            child: YtmArtwork(
                              artworkUrl: effectiveArtworkUrl,
                              size: flyingRect.width,
                              networkSize: 544,
                              borderRadius: BorderRadius.circular(flyingRadius),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
          child: widget.child,
        );
      },
    );
  }
}
