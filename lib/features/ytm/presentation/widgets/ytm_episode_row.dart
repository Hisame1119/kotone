import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';
import '../../domain/ytm_episode_models.dart';
import 'ytm_browse_sheet.dart';
import 'ytm_episode_actions.dart';
import 'ytm_track_tile.dart';

/// Tall episode row of a podcast show: thumbnail, title, description, and the
/// episode's own actions.
class YtmEpisodeRow extends ConsumerWidget {
  const YtmEpisodeRow({super.key, required this.episode});

  final YtmEpisode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final surface = context.kotoneTheme;
    final textTheme = Theme.of(context).textTheme;
    final track = episode.track;
    final playback = watchEpisodePlayback(ref, track.videoId);
    final meta = episode.metaText;
    final description = episode.description;
    void openMenu(BuildContext anchor) =>
        unawaited(showYtmTrackMenu(anchor, ref, track, episode: episode));

    return InkWell(
      onTap: () => unawaited(showYtmEpisode(context, track)),
      onLongPress: () => openMenu(context),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                EpisodeThumbnail(track: track, width: 80),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: playback.isCurrent
                              ? surface.accent
                              : surface.foreground,
                        ),
                      ),
                      if (meta != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: surface.fg(0.65),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Builder(
                  builder: (anchor) => EpisodeIconButton(
                    key: Key('episode_menu_${track.videoId}'),
                    icon: Icons.more_vert_rounded,
                    color: surface.fg(0.68),
                    label: context.l10n.commonMenu,
                    onPressed: () => openMenu(anchor),
                  ),
                ),
              ],
            ),
            if (description != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 10, end: 12),
                child: Text(
                  _descriptionStart(description),
                  key: Key('episode_description_${track.videoId}'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: surface.fg(0.68),
                  ),
                ),
              ),
            const SizedBox(height: 4),
            Row(
              children: [
                // Lines the icons up with the thumbnail edge.
                Transform.translate(
                  offset: Offset(
                    Directionality.of(context) == TextDirection.rtl ? 10 : -10,
                    0,
                  ),
                  child: Row(
                    children: [
                      EpisodeDownloadButton(
                        key: Key('episode_download_${track.videoId}'),
                        track: track,
                      ),
                      EpisodeSaveButton(
                        key: Key('episode_save_${track.videoId}'),
                        episode: episode,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: _PlayPill(episode: episode, playback: playback),
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The first two non-blank lines. Only these are visible, so screen readers
/// should not read the rest either.
String _descriptionStart(String description) => description
    .split('\n')
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .take(2)
    .map((line) => line.length > 200 ? '${line.characters.take(200)}…' : line)
    .join('\n');

/// Play button that also shows how much has been played.
class _PlayPill extends ConsumerWidget {
  const _PlayPill({required this.episode, required this.playback});

  final YtmEpisode episode;
  final ({bool isCurrent, bool isPlaying}) playback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final progress = episode.progress;
    final duration = progress.durationSeconds;
    final status =
        episodeProgressLabel(l10n, progress) ??
        (duration == null ? null : formatEpisodeClock(duration));
    final action = playback.isPlaying ? l10n.commonPause : l10n.commonPlay;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (progress.isVisible) ...[
          SizedBox(
            key: Key('episode_progress_${episode.track.videoId}'),
            width: 48,
            child: EpisodeProgressBar(progress: progress, height: 4),
          ),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: MinTapTarget(
            key: Key('episode_play_${episode.track.videoId}'),
            semanticLabel: status == null ? action : '$action, $status',
            onTap: () =>
                toggleEpisodePlayback(ref, episode.track, episode.progress),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface.fill(0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      playback.isPlaying
                          ? Icons.pause_rounded
                          : progress.isFinished && !playback.isCurrent
                          ? Icons.replay_rounded
                          : Icons.play_arrow_rounded,
                      size: 20,
                      color: surface.foreground,
                    ),
                    if (status != null) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          status,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: surface.foreground),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shelf of recent episodes: columns of three compact rows that scroll
/// sideways.
class YtmEpisodeShelfList extends StatelessWidget {
  const YtmEpisodeShelfList({super.key, required this.episodes});

  static const int rowsPerColumn = 3;

  final List<YtmEpisode> episodes;

  @override
  Widget build(BuildContext context) {
    final columns = <List<YtmEpisode>>[
      for (var i = 0; i < episodes.length; i += rowsPerColumn)
        episodes.skip(i).take(rowsPerColumn).toList(growable: false),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        // Leaves the next column peeking in, like the official app.
        final width = columns.length > 1
            ? (constraints.maxWidth - 44).clamp(240.0, 420.0)
            : (constraints.maxWidth - 32).clamp(240.0, 420.0);
        return SingleChildScrollView(
          key: const Key('episode_shelf_list'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final column in columns)
                SizedBox(
                  width: width,
                  child: Column(
                    children: [
                      for (final episode in column)
                        _CompactEpisodeRow(episode: episode),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CompactEpisodeRow extends ConsumerWidget {
  const _CompactEpisodeRow({required this.episode});

  final YtmEpisode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final surface = context.kotoneTheme;
    final textTheme = Theme.of(context).textTheme;
    final track = episode.track;
    final playback = watchEpisodePlayback(ref, track.videoId);
    final status = episodeProgressLabel(context.l10n, episode.progress);
    // The official row shows only the date here, which comes last.
    final date = episode.metaText?.split('•').last.trim() ?? '';
    final muted = textTheme.bodySmall?.copyWith(color: surface.fg(0.65));
    return InkWell(
      key: Key('episode_shelf_item_${track.videoId}'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => unawaited(showYtmEpisode(context, track)),
      onLongPress: () =>
          unawaited(showYtmTrackMenu(context, ref, track, episode: episode)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            EpisodeThumbnail(track: track, width: 104),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (date.isNotEmpty || status != null)
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: date),
                          if (date.isNotEmpty && status != null)
                            const TextSpan(text: ' • '),
                          if (status != null)
                            TextSpan(
                              text: status,
                              style: const TextStyle(
                                color: kEpisodeProgressColor,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                  Text(
                    track.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: playback.isCurrent
                          ? surface.accent
                          : surface.foreground,
                    ),
                  ),
                  if (track.artist.isNotEmpty)
                    Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            MinTapTarget(
              key: Key('episode_shelf_play_${track.videoId}'),
              semanticLabel: playback.isPlaying
                  ? context.l10n.commonPause
                  : context.l10n.commonPlay,
              onTap: () => toggleEpisodePlayback(ref, track, episode.progress),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: surface.foreground,
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    playback.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 20,
                    color: surface.scaffoldBg,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
