import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/ytm_episode_models.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import 'ytm_artwork.dart';
import 'ytm_menu_origin.dart';

/// Color of the played portion, the same as the official app.
const Color kEpisodeProgressColor = Color(0xFFFF0033);

/// Whether [videoId] is what the song player is on, and whether it is playing.
/// A station using the player does not count.
({bool isCurrent, bool isPlaying}) watchEpisodePlayback(
  WidgetRef ref,
  String videoId,
) {
  final player = ref.watch(
    playerControllerProvider.select(
      (s) => (
        isCurrent: s.currentTrack?.videoId == videoId,
        isPlaying: s.isPlaying,
      ),
    ),
  );
  final owned = ref.watch(playbackOwnerProvider) == PlaybackOwner.song;
  return (
    isCurrent: player.isCurrent,
    isPlaying: player.isCurrent && player.isPlaying && owned,
  );
}

/// Plays one episode from where it was left, followed by similar tracks. If it
/// is already the current item, pauses or resumes it instead.
void toggleEpisodePlayback(
  WidgetRef ref,
  YtmTrack track,
  YtmEpisodeProgress progress,
) {
  final controller = ref.read(playerControllerProvider.notifier);
  final player = ref.read(playerControllerProvider);
  if (player.currentTrack?.videoId == track.videoId) {
    unawaited(controller.togglePlayPause());
    return;
  }
  YtmPlaySourceScope.notePlayed(ref.context, ref);
  unawaited(
    controller.playTrack(
      track,
      queue: [track],
      startPositionMs: progress.resumePositionMs,
    ),
  );
}

/// `1:23` / `1:02:03`, the same in every language.
String formatEpisodeClock(int seconds) {
  final h = seconds ~/ 3600;
  final m = seconds % 3600 ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// "Played", "1:23 left", or null when nothing has been played.
String? episodeProgressLabel(AppLocalizations l10n, YtmEpisodeProgress p) {
  if (!p.isVisible) return null;
  if (p.isFinished) return l10n.episodePlayed;
  final left = p.remainingSeconds;
  return left == null ? null : l10n.episodeTimeLeft(formatEpisodeClock(left));
}

/// Saves [track] to "Episodes to watch later" or removes it, and reports the
/// result.
///
/// Pass [known] when the current state came with the item. Otherwise the
/// episode is looked up first, so an already saved one is not sent again and
/// a played one is handled like the official app does.
Future<void> setEpisodeSavedForLater(
  BuildContext context,
  WidgetRef ref,
  YtmTrack track, {
  required bool saved,
  YtmEpisode? known,
}) async {
  final l10n = context.l10n;
  if (isWebRuntime) {
    await showWebAppInstallDialog(context);
    return;
  }
  final presenter = AppMessagePresenter.of(context);
  if (!ref.read(authControllerProvider).isSignedIn) {
    presenter.show(
      l10n.episodeSaveLoginRequired,
      severity: AppMessageSeverity.warning,
    );
    return;
  }
  final result = await ref
      .read(savedEpisodesProvider.notifier)
      .setSaved(track, saved: saved, known: known);
  switch (result) {
    case EpisodeSaveResult.ignored:
      break;
    case EpisodeSaveResult.done:
      presenter.show(
        saved ? l10n.episodeSavedNotice : l10n.episodeRemovedNotice,
        severity: AppMessageSeverity.info,
      );
    case EpisodeSaveResult.failed:
      presenter.show(
        l10n.episodeSaveFailed,
        severity: AppMessageSeverity.error,
      );
  }
}

/// The saved state to show for [episode].
bool watchEpisodeSaved(WidgetRef ref, YtmEpisode episode) => ref.watch(
  savedEpisodesProvider.select(
    (s) => s[episode.track.videoId] ?? episode.isSavedForLater,
  ),
);

/// An icon button at least 44 points wide, with an optional round background.
class EpisodeIconButton extends StatelessWidget {
  const EpisodeIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.filled = false,
    this.progress,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final bool filled;

  /// Shows a ring around the icon. Negative values mean indeterminate.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final size = filled ? 46.0 : kMinTapTarget;
    final ring = progress;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: SizedBox.square(
          dimension: size,
          child: Material(
            color: filled ? surface.fill(0.12) : Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (ring != null)
                    SizedBox.square(
                      dimension: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: ring < 0 ? null : ring,
                      ),
                    ),
                  Icon(
                    icon,
                    size: ring != null ? 16 : 24,
                    color: color ?? surface.foreground,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Downloads, cancels, or deletes the download of a single episode.
class EpisodeDownloadButton extends ConsumerWidget {
  const EpisodeDownloadButton({
    super.key,
    required this.track,
    this.filled = false,
  });

  final YtmTrack track;
  final bool filled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isWebRuntime) return const SizedBox.shrink();
    final l10n = context.l10n;
    final id = track.videoId;
    final (:downloaded, :running, :waiting, :progress) = ref.watch(
      downloadControllerProvider.select((s) {
        final running = s.isRunning(id);
        return (
          downloaded: s.isDownloaded(id),
          running: running,
          waiting: !running && s.isDownloading(id),
          progress: s.taskFor(id)?.progress ?? 0.0,
        );
      }),
    );
    final active = running || waiting;
    return EpisodeIconButton(
      filled: filled,
      icon: downloaded
          ? Icons.download_done_rounded
          : running
          ? Icons.close_rounded
          : waiting
          ? Icons.schedule_rounded
          : Icons.download_rounded,
      color: downloaded ? context.kotoneTheme.accent : null,
      label: downloaded
          ? l10n.menuRemoveDownload
          : active
          ? l10n.menuCancelDownload
          : l10n.menuDownload,
      progress: running ? (progress > 0.02 ? progress : -1) : null,
      onPressed: () {
        final controller = ref.read(downloadControllerProvider.notifier);
        if (downloaded) {
          unawaited(controller.deleteDownload(id));
        } else if (active) {
          controller.cancelDownload(id);
        } else {
          unawaited(controller.downloadTrack(track));
        }
      },
    );
  }
}

/// Toggles "Episodes to watch later".
class EpisodeSaveButton extends ConsumerWidget {
  const EpisodeSaveButton({
    super.key,
    required this.episode,
    this.isKnown = true,
    this.filled = false,
  });

  final YtmEpisode episode;

  /// Whether [episode] carries the state returned by the server.
  final bool isKnown;
  final bool filled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = watchEpisodeSaved(ref, episode);
    return EpisodeIconButton(
      filled: filled,
      icon: saved
          ? Icons.check_circle_rounded
          : Icons.add_circle_outline_rounded,
      color: saved ? context.kotoneTheme.accent : null,
      label: saved
          ? context.l10n.episodeRemoveFromLater
          : context.l10n.episodeSaveForLater,
      onPressed: () => unawaited(
        setEpisodeSavedForLater(
          context,
          ref,
          episode.track,
          saved: !saved,
          known: isKnown ? episode : null,
        ),
      ),
    );
  }
}

/// A thin bar showing the played portion. Runs left to right in every
/// language, like the seek bar.
class EpisodeProgressBar extends StatelessWidget {
  const EpisodeProgressBar({
    super.key,
    required this.progress,
    this.height = 3,
  });

  final YtmEpisodeProgress progress;
  final double height;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: LinearProgressIndicator(
        value: progress.percent.clamp(0, 100) / 100,
        minHeight: height,
        color: kEpisodeProgressColor,
        backgroundColor: context.kotoneTheme.fg(0.18),
      ),
    ),
  );
}

/// A 16:9 episode thumbnail.
class EpisodeThumbnail extends StatelessWidget {
  const EpisodeThumbnail({super.key, required this.track, required this.width});

  final YtmTrack track;
  final double width;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final image = resolveArtworkImageProvider(track.artworkUrl);
    final fallback = Center(
      child: Icon(Icons.podcasts_rounded, color: surface.fg(0.4)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: surface.artworkPlaceholderBg,
        child: SizedBox(
          width: width,
          height: width * 9 / 16,
          child: image == null
              ? fallback
              : Image(
                  image: image,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}
