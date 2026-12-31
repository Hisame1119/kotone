import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../cast/presentation/airplay_controller.dart';
import '../../../cast/presentation/cast_controller.dart';
import '../../../cast/presentation/cast_providers.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../providers/playback_owner_provider.dart';
import '../providers/player_overlay_provider.dart';
import '../providers/player_providers.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import 'scrub_seek.dart';
import 'sleep_timer_indicator.dart';
import 'video_surface_view.dart';

/// ボトムナビゲーションバー上部に浮遊するグラスピル型ミニプレイヤー。
class MiniPlayer extends ConsumerStatefulWidget {
  const MiniPlayer({
    super.key,
    this.hideArtwork = false,
    this.enableBlur = true,
    this.compact = false,
  });

  final bool hideArtwork;
  final bool enableBlur;
  final bool compact;

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<MiniPlayer> {
  double _dragOffsetX = 0.0;
  bool _isDraggingX = false;

  @override
  Widget build(BuildContext context) {
    final currentTrack = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack),
    );
    // 何も再生していない時は最後に再生した曲（他の端末の曲を含む）を出す。
    final candidate = ref.watch(
      playerControllerProvider.select((s) => s.resumeCandidate),
    );
    final fromOtherDevice = ref.watch(
      playerControllerProvider.select((s) => s.resumeFromOtherDevice),
    );
    final track = currentTrack ?? candidate;
    if (track == null) {
      return const SizedBox.shrink();
    }
    final isCandidate = currentTrack == null;
    final hasSleepTimer = ref.watch(
      playerControllerProvider.select((s) => s.hasSleepTimer),
    );
    final castDevice = ref.watch(playbackTargetProvider).isCast
        ? ref.watch(castControllerProvider.select((s) => s.device))
        : null;
    final airPlayShowing =
        castDevice == null && ref.watch(airPlayExternalDisplayShowingProvider);

    final isPlaying = ref.watch(
      playerControllerProvider.select((s) => s.isPlaying),
    );
    final isCurrentLiked = ref.watch(
      playerControllerProvider.select((s) => s.isCurrentLiked),
    );
    final isLoading = ref.watch(
      playerControllerProvider.select((s) => s.isLoadingStream),
    );
    final durationMs = ref.watch(
      playerControllerProvider.select((s) => s.durationMs),
    );
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final thermalLowPower = ref.watch(thermalLowPowerIndicatorProvider);
    final offlineArtworkUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => s.offlineArtworkUrlFor(track.videoId),
      ),
    );
    final effectiveArtworkUrl = offlineArtworkUrl ?? track.artworkUrl;
    final positionNotifier = ref.watch(playerPositionNotifierProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final overlay = ref.read(playerOverlayControllerProvider);
    final surface = context.kotoneTheme;
    final l10n = context.l10n;

    void playCandidate({required bool expand}) {
      // 先に再生を始めてキューを入れる（曲が無いと全画面はすぐ閉じるため）。
      unawaited(controller.playTrack(track));
      // ライブ配信はステーションページで再生するため、曲用の全画面は開かない。
      if (expand && !track.isLiveStream) overlay.expand();
    }

    // Stop the station when opening the full song player (#252).
    void stopStation() =>
        unawaited(ref.read(playbackOwnerProvider.notifier).takeForSong());

    final isTvMode = ref.watch(isTvModeProvider);
    final VoidCallback openAction = isCandidate
        ? () => playCandidate(expand: true)
        : () {
            if (overlay.expand()) stopStation();
          };

    final gesture = GestureDetector(
      key: Key(isCandidate ? 'mini_player_resume' : 'mini_player_active'),
      behavior: HitTestBehavior.opaque,
      onTap: openAction,
      // 候補だけの時は全画面に出す曲が無いので、上へのドラッグも無効。
      onVerticalDragUpdate: isCandidate
          ? null
          : (details) {
              overlay.dragUpdate(
                details.delta.dy,
                MediaQuery.sizeOf(context).height,
              );
            },
      onVerticalDragEnd: isCandidate
          ? null
          : (details) {
              if (overlay.dragEnd(details.primaryVelocity ?? 0)) stopStation();
            },
      onHorizontalDragStart: isCandidate
          ? null
          : (_) {
              setState(() => _isDraggingX = true);
            },
      onHorizontalDragUpdate: isCandidate
          ? null
          : (details) {
              setState(() {
                _dragOffsetX = (_dragOffsetX + details.delta.dx).clamp(
                  -48.0,
                  48.0,
                );
              });
            },
      onHorizontalDragCancel: isCandidate
          ? null
          : () {
              setState(() {
                _isDraggingX = false;
                _dragOffsetX = 0.0;
              });
            },
      onHorizontalDragEnd: isCandidate
          ? null
          : (details) {
              final vx = details.primaryVelocity ?? 0;
              final dx = _dragOffsetX;
              setState(() {
                _isDraggingX = false;
                _dragOffsetX = 0.0;
              });
              if (vx < -240 || dx <= -36) {
                unawaited(controller.skipToNext());
              } else if (vx > 240 || dx >= 36) {
                unawaited(controller.skipToPrevious());
              }
            },
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: _dragOffsetX),
        duration: _isDraggingX
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: AppMotion.standard,
        builder: (context, dx, child) {
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: SizedBox(
          height: PlayerArtworkLayout.miniPlayerHeight,
          child: FrostedGlassSurface(
            borderRadius: BorderRadius.circular(999),
            lowPowerMode: lowPowerMode,
            enableBlur: widget.enableBlur,
            boxShadow: isTvMode ? const [] : null,
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      PlayerArtworkLayout.miniArtworkLeftPadding,
                      0,
                      6,
                      0,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Opacity(
                          opacity: widget.hideArtwork ? 0.0 : 1.0,
                          child: SizedBox.square(
                            dimension: PlayerArtworkLayout.miniArtworkSize,
                            child: VideoThumbnail(
                              key: const Key('mini_player_video'),
                              active: !widget.hideArtwork && !isCandidate,
                              borderRadius: BorderRadius.circular(10),
                              fallback: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                switchInCurve: AppMotion.standard,
                                transitionBuilder: (child, animation) {
                                  return FadeTransition(
                                    opacity: animation,
                                    child: ScaleTransition(
                                      scale: Tween<double>(
                                        begin: 0.92,
                                        end: 1.0,
                                      ).animate(animation),
                                      child: child,
                                    ),
                                  );
                                },
                                child: YtmArtwork(
                                  key: ValueKey<String>(
                                    'mini_art_${track.videoId}_${effectiveArtworkUrl ?? ''}',
                                  ),
                                  artworkUrl: effectiveArtworkUrl,
                                  size: PlayerArtworkLayout.miniArtworkSize,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SmoothContentSwitcher(
                            duration: const Duration(milliseconds: 220),
                            beginOffset: const Offset(0.05, 0),
                            alignment: AlignmentDirectional.centerStart,
                            child: Column(
                              key: ValueKey<String>(
                                '${track.videoId}:${track.title}',
                              ),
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
                                Text.rich(
                                  TextSpan(
                                    children: [
                                      // 発熱時の自動省電力中だけの小さな表示（#95）。
                                      if (thermalLowPower)
                                        WidgetSpan(
                                          alignment:
                                              PlaceholderAlignment.middle,
                                          child: Padding(
                                            padding:
                                                const EdgeInsetsDirectional.only(
                                                  end: 4,
                                                ),
                                            child: Semantics(
                                              label: l10n.thermalLowPowerBadge,
                                              child: Icon(
                                                Icons.device_thermostat_rounded,
                                                key: const Key(
                                                  'mini_player_thermal_low_power',
                                                ),
                                                size: 12,
                                                color: surface.fg(0.72),
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (castDevice != null || airPlayShowing)
                                        WidgetSpan(
                                          alignment:
                                              PlaceholderAlignment.middle,
                                          child: Padding(
                                            padding:
                                                const EdgeInsetsDirectional.only(
                                                  end: 4,
                                                ),
                                            child: Semantics(
                                              label: castDevice != null
                                                  ? l10n.castPlayingOn(
                                                      castDevice.name,
                                                    )
                                                  : l10n.castAirPlayShowing,
                                              child: Icon(
                                                Icons.cast_connected_rounded,
                                                key: Key(
                                                  castDevice != null
                                                      ? 'mini_player_casting'
                                                      : 'mini_player_airplay_lyrics',
                                                ),
                                                size: 12,
                                                color: surface.fg(0.72),
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (hasSleepTimer)
                                        WidgetSpan(
                                          alignment:
                                              PlaceholderAlignment.middle,
                                          child: SleepTimerIndicator.badge(
                                            key: const Key(
                                              'mini_player_sleep_timer',
                                            ),
                                            color: surface.fg(0.72),
                                          ),
                                        ),
                                      if (isCandidate && fromOtherDevice)
                                        TextSpan(
                                          text: l10n.miniPlayerOtherDevice,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: surface.fg(0.82),
                                          ),
                                        ),
                                      TextSpan(
                                        text: track.artist.isEmpty
                                            ? 'YouTube Music'
                                            : track.artist,
                                      ),
                                    ],
                                  ),
                                  key: isCandidate && fromOtherDevice
                                      ? const Key('mini_player_other_device')
                                      : null,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.2,
                                    color: surface.fg(0.66),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // 右側は高評価 → 再生／一時停止（次へは置かない）。
                        // 候補表示時は高評価状態を判定できないため無効表示。
                        // コンパクト表示でも 2 つとも出す。
                        TactileScaleTap(
                          pressedScale: 0.90,
                          child: IconButton(
                            key: const Key('mini_player_like_btn'),
                            tooltip: isCurrentLiked && !isCandidate
                                ? l10n.menuUnlike
                                : l10n.menuLike,
                            constraints: kMinTapTargetConstraints,
                            padding: EdgeInsets.zero,
                            onPressed: isCandidate
                                ? null
                                : () {
                                    if (isWebRuntime) {
                                      unawaited(
                                        showWebAppInstallDialog(context),
                                      );
                                      return;
                                    }
                                    unawaited(controller.toggleLike(track));
                                  },
                            icon: Icon(
                              isCurrentLiked && !isCandidate
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 22,
                              color: isCandidate
                                  ? surface.fg(0.32)
                                  : isCurrentLiked
                                  ? const Color(0xFFFF4D6D)
                                  : surface.foreground,
                            ),
                          ),
                        ),
                        TactileScaleTap(
                          pressedScale: 0.90,
                          child: IconButton(
                            key: const Key('mini_player_play_btn'),
                            tooltip: !isCandidate && isPlaying
                                ? l10n.commonPause
                                : l10n.commonPlay,
                            constraints: kMinTapTargetConstraints,
                            padding: EdgeInsets.zero,
                            onPressed: isCandidate
                                ? () => playCandidate(expand: false)
                                : () => unawaited(controller.togglePlayPause()),
                            icon: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 160),
                              switchInCurve: AppMotion.standard,
                              switchOutCurve: const Threshold(1.0),
                              transitionBuilder: (child, animation) {
                                return FadeTransition(
                                  opacity: animation,
                                  child: ScaleTransition(
                                    scale: Tween<double>(
                                      begin: 0.8,
                                      end: 1.0,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                );
                              },
                              child: isLoading && !isCandidate
                                  ? const SizedBox(
                                      key: ValueKey('mini_loading'),
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Icon(
                                      isPlaying && !isCandidate
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      key: ValueKey<bool>(
                                        isPlaying && !isCandidate,
                                      ),
                                      size: 26,
                                      color: surface.foreground,
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!isCandidate)
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 2,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: ValueListenableBuilder<int>(
                        valueListenable: positionNotifier,
                        builder: (context, posMs, _) {
                          final progress = scrubRatioForPosition(
                            positionMs: posMs,
                            durationMs: durationMs,
                          );
                          // 再生進捗は時間方向として固定する（RTL でも左から進む）。
                          return Directionality(
                            textDirection: TextDirection.ltr,
                            child: LinearProgressIndicator(
                              value: isLoading ? null : progress,
                              minHeight: 2.0,
                              backgroundColor: surface.fill(0.12),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                surface.accent,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (!isTvMode) return gesture;

    return TvFocusSurface(
      ownsFocus: true,
      focusNode: ref.watch(tvMiniPlayerFocusNodeProvider),
      borderRadius: BorderRadius.circular(999),
      onActivate: openAction,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowUp) {
          final stationNode = ref.read(tvStationMiniPlayerFocusNodeProvider);
          if (stationNode.context != null &&
              stationNode.context!.mounted &&
              stationNode.parent != null &&
              stationNode.canRequestFocus) {
            stationNode.requestFocus();
            return KeyEventResult.handled;
          }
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
        return KeyEventResult.ignored;
      },
      child: gesture,
    );
  }
}
