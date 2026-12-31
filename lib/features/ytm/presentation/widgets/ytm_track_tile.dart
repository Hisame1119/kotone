import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../player/presentation/widgets/queue_add_feedback.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../domain/ytm_episode_models.dart';
import '../../domain/ytm_metadata_utils.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import 'explicit_badge.dart';
import 'ytm_artwork.dart';
import 'library_collection_menu.dart';
import 'ytm_browse_sheet.dart';
import 'ytm_episode_actions.dart';
import 'mix_icon.dart';
import 'ytm_item_removal.dart';
import 'ytm_menu_origin.dart';
import 'ytm_menu_sheet.dart';
import 'ytm_playlist_actions.dart';
import 'ytm_track_navigation.dart';

enum _TrackMenuAction {
  playNext,
  addToQueue,
  toggleLike,
  toggleDownload,
  toggleQuickPin,
  goToArtist,
  goToAlbum,
  goToEpisode,
  toggleSavedForLater,
  addToPlaylist,
  removeFromPlaylist,
  removeFromQueue,
  removeFromHistory,
  notInterested,
  startMix,
  share,
}

/// YouTube Music の楽曲・コレクション 1 行表示タイル（サムネイル飛行遷移対応）。
class YtmTrackTile extends ConsumerStatefulWidget {
  const YtmTrackTile({
    super.key,
    required this.track,
    this.queueContext,
    this.onTap,
    this.trailingWidget,
    this.trailingAccessory,
    this.trailingIsInteractive = true,
    this.openPlayerOnPlay = true,
    this.contentPadding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 6,
    ),
    this.onRemoveFromPlaylist,
    this.onRemoveFromQueue,
    this.dimmed = false,
    this.openMenuOnLongPress = true,
    this.playEpisodesDirectly = false,
  });

  final YtmTrack track;
  final List<YtmTrack>? queueContext;
  final VoidCallback? onTap;
  final Widget? trailingWidget;

  /// Optional widget placed after the default three-dot menu button (e.g. a
  /// drag handle). Ignored when [trailingWidget] is provided or on Google TV.
  final Widget? trailingAccessory;

  /// Whether [trailingWidget] contains a focusable control (e.g. an Add
  /// [IconButton]). When `true` (default), Google TV renders it as a focusable
  /// sibling next to the row's [InkWell] so D-pad Right reaches it. Set to
  /// `false` for non-focusable decorations such as drag handles.
  final bool trailingIsInteractive;
  final bool openPlayerOnPlay;
  final EdgeInsetsGeometry contentPadding;

  /// 自分のプレイリスト画面で「プレイリストから削除」を出す時の処理。
  final VoidCallback? onRemoveFromPlaylist;

  /// Callback for "Remove from queue" in the song menu when shown in the queue.
  final VoidCallback? onRemoveFromQueue;

  /// まだ保存していない曲を灰色（不透明度 40%）で出す。
  final bool dimmed;

  /// 長押しでメニューを開く（曲は 3 点メニューと同じ、まとまりはまとまりのメニュー）。
  final bool openMenuOnLongPress;

  /// Plays an episode-treated item on tap. By default its detail page opens
  /// instead, even when [onTap] is set.
  final bool playEpisodesDirectly;

  @override
  ConsumerState<YtmTrackTile> createState() => _YtmTrackTileState();
}

class _YtmTrackTileState extends ConsumerState<YtmTrackTile> {
  final GlobalKey _artworkKey = GlobalKey();

  Rect? _measureArtworkRect() {
    final box = _artworkKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final currentVideoId = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack?.videoId),
    );
    final isDownloaded = ref.watch(
      downloadControllerProvider.select((s) => s.isDownloaded(track.videoId)),
    );
    final downloadTask = ref.watch(
      downloadControllerProvider.select((s) => s.taskFor(track.videoId)),
    );
    final isRunning = downloadTask?.status == DownloadTaskStatus.downloading;
    final isWaiting = downloadTask?.status == DownloadTaskStatus.queued;
    final offlineArtUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => s.offlineTrackImageUrlFor(track.videoId),
      ),
    );
    final isPlaying = track.isPlayable && currentVideoId == track.videoId;
    final showExplicit = track.isExplicit && track.isPlayable;
    final subtitleText = ytmTrackSubtitle(track);
    final surface = context.kotoneTheme;

    final artwork = YtmArtwork(
      artworkUrl: offlineArtUrl ?? track.artworkUrl,
      size: 52,
      borderRadius: BorderRadius.circular(track.isArtist ? 26 : 8),
      fallbackIcon: track.isArtist
          ? Icons.person_rounded
          : track.isCollection
          ? Icons.album_rounded
          : Icons.music_note_rounded,
    );

    final isTvMode = ref.watch(isTvModeProvider);

    final onTapAction = track.isEpisode && !widget.playEpisodesDirectly
        ? () => unawaited(showYtmEpisode(context, track))
        : widget.onTap ?? () => _handleDefaultTap(context, subtitleText);
    final onLongPressAction =
        widget.openMenuOnLongPress &&
            (track.isPlayable ||
                (track.isCollection &&
                    (track.browseId?.trim().isNotEmpty ?? false)))
        ? () => unawaited(
            showYtmItemMenu(
              context,
              ref,
              track,
              onRemoveFromPlaylist: widget.onRemoveFromPlaylist,
              onRemoveFromQueue: widget.onRemoveFromQueue,
            ),
          )
        : null;

    Widget buildMoreButton() => Builder(
      builder: (buttonContext) => IconButton(
        key: Key('ytm_track_more_btn_${track.videoId}'),
        icon: Icon(Icons.more_vert_rounded, color: surface.fg(0.68)),
        tooltip: context.l10n.commonMenu,
        onPressed: () => unawaited(
          showYtmTrackMenu(
            buttonContext,
            ref,
            track,
            onRemoveFromPlaylist: widget.onRemoveFromPlaylist,
            onRemoveFromQueue: widget.onRemoveFromQueue,
          ),
        ),
      ),
    );

    final Widget? trailingForTv = widget.trailingWidget != null
        ? (widget.trailingIsInteractive ? widget.trailingWidget : null)
        : (track.isPlayable ? buildMoreButton() : null);
    final splitTrailingForTv = isTvMode && trailingForTv != null;
    final splitTrailingAccessory =
        !splitTrailingForTv &&
        widget.trailingWidget == null &&
        track.isPlayable &&
        widget.trailingAccessory != null;

    final mainContentRow = Row(
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            KeyedSubtree(key: _artworkKey, child: artwork),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: isPlaying ? 1.0 : 0.0,
                  duration: AppMotion.fast,
                  curve: AppMotion.standard,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      color: surface.accent,
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedDefaultTextStyle(
                duration: AppMotion.fast,
                curve: AppMotion.standard,
                style:
                    (Theme.of(context).textTheme.bodyLarge ?? const TextStyle())
                        .copyWith(
                          fontWeight: isPlaying
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isPlaying
                              ? surface.accent
                              : surface.foreground,
                        ),
                child: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (subtitleText.isNotEmpty ||
                  showExplicit ||
                  isDownloaded ||
                  isRunning ||
                  isWaiting) ...[
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (showExplicit) ...[
                      const ExplicitBadge(size: 13),
                      if (isDownloaded ||
                          isRunning ||
                          isWaiting ||
                          subtitleText.isNotEmpty)
                        const SizedBox(width: 4),
                    ],
                    if (isDownloaded) ...[
                      Icon(
                        Icons.download_done_rounded,
                        size: 13,
                        color: surface.isDark
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF15803D),
                      ),
                      const SizedBox(width: 4),
                    ] else if (isRunning) ...[
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          value: downloadTask!.progress > 0.02
                              ? downloadTask.progress
                              : null,
                        ),
                      ),
                      const SizedBox(width: 5),
                    ] else if (isWaiting) ...[
                      Icon(
                        Icons.schedule_rounded,
                        size: 13,
                        color: surface.fg(0.65),
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (subtitleText.isNotEmpty)
                      Expanded(
                        child: Text(
                          subtitleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: surface.fg(0.65)),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (!splitTrailingForTv) ...[
          if (widget.trailingWidget != null)
            widget.trailingWidget!
          else if (track.isPlayable)
            buildMoreButton()
          else if (track.isCollection)
            Icon(Icons.chevron_right_rounded, color: surface.fg(0.54)),
        ],
      ],
    );

    if (splitTrailingForTv) {
      final direction = Directionality.of(context);
      final isRtl = direction == TextDirection.rtl;
      final resolvedPadding = widget.contentPadding.resolve(direction);
      final startPad = isRtl ? resolvedPadding.right : resolvedPadding.left;
      final endPad = isRtl ? resolvedPadding.left : resolvedPadding.right;
      return Opacity(
        opacity: widget.dimmed ? 0.4 : 1.0,
        child: Padding(
          padding: EdgeInsets.only(
            top: resolvedPadding.top,
            bottom: resolvedPadding.bottom,
          ),
          child: Row(
            children: [
              Expanded(
                child: TvFocusSurface(
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: onTapAction,
                    onLongPress: onLongPressAction,
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: startPad,
                        end: 8,
                        top: 4,
                        bottom: 4,
                      ),
                      child: mainContentRow,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsetsDirectional.only(end: endPad),
                child: trailingForTv,
              ),
            ],
          ),
        ),
      );
    }

    if (splitTrailingAccessory) {
      final direction = Directionality.of(context);
      final isRtl = direction == TextDirection.rtl;
      final resolvedPadding = widget.contentPadding.resolve(direction);
      final startPad = isRtl ? resolvedPadding.right : resolvedPadding.left;
      final endPad = isRtl ? resolvedPadding.left : resolvedPadding.right;
      return Opacity(
        opacity: widget.dimmed ? 0.4 : 1.0,
        child: Row(
          children: [
            Expanded(
              child: TvFocusSurface(
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  onTap: onTapAction,
                  onLongPress: onLongPressAction,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: startPad,
                      top: resolvedPadding.top,
                      bottom: resolvedPadding.bottom,
                    ),
                    child: mainContentRow,
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsetsDirectional.only(end: endPad),
              child: widget.trailingAccessory!,
            ),
          ],
        ),
      );
    }

    return TvFocusSurface(
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTapAction,
        onLongPress: onLongPressAction,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: widget.contentPadding,
          child: Opacity(
            opacity: widget.dimmed ? 0.4 : 1.0,
            child: mainContentRow,
          ),
        ),
      ),
    );
  }

  void _handleDefaultTap(BuildContext context, String subtitleText) {
    final track = widget.track;
    if (track.isCollection && track.browseId != null) {
      unawaited(
        showYtmBrowseSheet(
          context,
          title: track.title,
          browseId: track.browseId!,
          artworkUrl: track.artworkUrl,
          subtitle: subtitleText,
          itemType: track.itemType,
          isPodcastShow: track.isPodcastShow,
        ),
      );
      return;
    }
    if (track.isPlayable) {
      final rect = _measureArtworkRect();
      YtmPlaySourceScope.notePlayed(context, ref);
      unawaited(
        ref
            .read(playerControllerProvider.notifier)
            .playTrack(track, queue: widget.queueContext),
      );
      if (widget.openPlayerOnPlay) {
        ref
            .read(playerOverlayControllerProvider)
            .expand(fromArtworkRect: rect, fromRadius: 8.0, showLyrics: false);
      }
    }
  }
}

/// 曲の 3 点メニュー（長押しでも同じメニューを開く）。
/// ホームの長押しと同じ形のシートで出す。
///
/// Pass [episode] when its saved state is known. [showGoToEpisode] is false on
/// the detail page itself. [notInterestedToken] adds "Not interested" for quick
/// access.
Future<void> showYtmTrackMenu(
  BuildContext context,
  WidgetRef ref,
  YtmTrack track, {
  VoidCallback? onRemoveFromPlaylist,
  VoidCallback? onRemoveFromQueue,
  YtmEpisode? episode,
  bool showGoToEpisode = true,
  String? notInterestedToken,
}) async {
  if (!track.isPlayable) return;
  final historyTitle = YtmHistoryScope.titleOf(context);
  final isEpisode = track.isEpisode;
  final savedForLater =
      isEpisode &&
      (ref.read(savedEpisodesProvider)[track.videoId] ??
          episode?.isSavedForLater ??
          false);
  final isLiked = ref
      .read(playerControllerProvider)
      .likedVideoIds
      .contains(track.videoId);
  final canEditPlaylists = showsYtmPlaylistAddActionsNow(ref);
  final isQuickPinned = ref
      .read(ytmQuickAccessPinsProvider.notifier)
      .isPinned(track);
  final dlState = ref.read(downloadControllerProvider);
  final isDownloaded = dlState.isDownloaded(track.videoId);
  final live = track.isLiveStream;
  final isDownloading = dlState.isDownloading(track.videoId);
  final presenter = AppMessagePresenter.of(context);
  final accent = context.kotoneTheme.accent;
  final box = context.findRenderObject() as RenderBox?;
  final shareOrigin = box != null && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
  final container = ProviderScope.containerOf(context, listen: false);
  final l10n = context.l10n;
  final action = await showYtmMenuSheet<_TrackMenuAction>(
    context,
    title: track.title,
    subtitle: ytmTrackSubtitle(track),
    artworkUrl:
        dlState.offlineTrackImageUrlFor(track.videoId) ?? track.artworkUrl,
    headerActions: [
      YtmMenuSheetAction(
        key: const Key('track_menu_like'),
        value: _TrackMenuAction.toggleLike,
        icon: isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        iconColor: isLiked ? accent : null,
        label: isLiked ? l10n.menuUnlike : l10n.menuLike,
      ),
    ],
    quickActions: [
      // ライブ配信（ステーション）は曲のキュー・プレイリストに入れない。
      if (!live)
        YtmMenuSheetAction(
          key: const Key('track_menu_play_next'),
          value: _TrackMenuAction.playNext,
          icon: Icons.playlist_play_rounded,
          label: l10n.menuPlayNext,
        ),
      if (canEditPlaylists && !live)
        YtmMenuSheetAction(
          key: const Key('track_menu_add_to_playlist'),
          value: _TrackMenuAction.addToPlaylist,
          icon: Icons.playlist_add_rounded,
          label: l10n.menuAddToPlaylist,
        ),
      if (!isWebRuntime)
        YtmMenuSheetAction(
          key: const Key('track_menu_share'),
          value: _TrackMenuAction.share,
          icon: Icons.share_rounded,
          label: l10n.commonShare,
        ),
    ],
    actions: [
      if (!live)
        YtmMenuSheetAction(
          key: const Key('track_menu_start_mix'),
          value: _TrackMenuAction.startMix,
          icon: Icons.radio_rounded,
          iconWidget: const MixIcon(),
          label: l10n.menuStartMix,
        ),
      if (!live)
        YtmMenuSheetAction(
          key: const Key('track_menu_add_to_queue'),
          value: _TrackMenuAction.addToQueue,
          icon: Icons.queue_music_rounded,
          label: l10n.menuAddToQueue,
        ),
      if (!isWebRuntime && !live)
        YtmMenuSheetAction(
          key: const Key('track_menu_download'),
          value: _TrackMenuAction.toggleDownload,
          icon: isDownloaded
              ? Icons.delete_outline_rounded
              : isDownloading
              ? Icons.cancel_outlined
              : Icons.download_rounded,
          iconColor: isDownloaded ? accent : null,
          label: isDownloaded
              ? l10n.menuRemoveDownload
              : isDownloading
              ? l10n.menuCancelDownload
              : l10n.menuDownload,
        ),
      if (isEpisode)
        YtmMenuSheetAction(
          key: const Key('track_menu_save_for_later'),
          value: _TrackMenuAction.toggleSavedForLater,
          icon: savedForLater
              ? Icons.check_circle_rounded
              : Icons.add_circle_outline_rounded,
          iconColor: savedForLater ? accent : null,
          label: savedForLater
              ? l10n.episodeRemoveFromLater
              : l10n.episodeSaveForLater,
        ),
      if (isEpisode && showGoToEpisode)
        YtmMenuSheetAction(
          key: const Key('track_menu_go_episode'),
          value: _TrackMenuAction.goToEpisode,
          icon: Icons.podcasts_rounded,
          label: l10n.episodeOpen,
        ),
      // 動画にはアルバムが無い（ID がある時だけ出す）
      if (track.itemType != YtmItemType.video || track.albumBrowseId != null)
        YtmMenuSheetAction(
          key: const Key('track_menu_go_album'),
          value: _TrackMenuAction.goToAlbum,
          icon: Icons.album_rounded,
          label: l10n.menuGoToAlbum,
        ),
      YtmMenuSheetAction(
        key: const Key('track_menu_go_artist'),
        value: _TrackMenuAction.goToArtist,
        icon: Icons.person_rounded,
        label: l10n.menuGoToArtist,
      ),
      // Episodes cannot be pinned; ones pinned by older versions can be removed.
      if (!isEpisode || isQuickPinned)
        YtmMenuSheetAction(
          key: const Key('track_menu_pin'),
          value: _TrackMenuAction.toggleQuickPin,
          icon: isQuickPinned
              ? Icons.push_pin_rounded
              : Icons.push_pin_outlined,
          iconColor: isQuickPinned ? accent : null,
          label: isQuickPinned ? l10n.menuUnpin : l10n.menuPinQuickAccess,
        ),
      if (onRemoveFromPlaylist != null)
        YtmMenuSheetAction(
          key: const Key('track_menu_remove_from_playlist'),
          value: _TrackMenuAction.removeFromPlaylist,
          icon: Icons.playlist_remove_rounded,
          label: l10n.menuRemoveFromPlaylist,
        ),
      if (onRemoveFromQueue != null)
        YtmMenuSheetAction(
          key: const Key('track_menu_remove_from_queue'),
          value: _TrackMenuAction.removeFromQueue,
          icon: Icons.playlist_remove_rounded,
          label: l10n.menuRemoveFromQueue,
        ),
      if (historyTitle != null)
        YtmMenuSheetAction(
          key: const Key('track_menu_remove_from_history'),
          value: _TrackMenuAction.removeFromHistory,
          icon: Icons.delete_outline_rounded,
          label: l10n.menuRemoveFromShelf(historyTitle),
        ),
      if (notInterestedToken != null)
        YtmMenuSheetAction(
          key: const Key('track_menu_not_interested'),
          value: _TrackMenuAction.notInterested,
          icon: Icons.not_interested_rounded,
          label: l10n.menuNotInterested,
        ),
    ],
  );
  if (action == null || !context.mounted) return;
  final controller = ref.read(playerControllerProvider.notifier);
  switch (action) {
    case _TrackMenuAction.playNext:
      final result = controller.enqueueNext(track);
      showQueueAddFeedback(presenter, l10n, result, playNext: true);
    case _TrackMenuAction.addToQueue:
      final result = controller.addToQueue(track);
      showQueueAddFeedback(presenter, l10n, result, playNext: false);
    case _TrackMenuAction.toggleLike:
      if (isWebRuntime) {
        unawaited(showWebAppInstallDialog(context));
      } else {
        unawaited(controller.toggleLike(track));
      }
    case _TrackMenuAction.toggleDownload:
      final dl = ref.read(downloadControllerProvider.notifier);
      final latest = ref.read(downloadControllerProvider);
      if (latest.isDownloaded(track.videoId)) {
        unawaited(dl.deleteDownload(track.videoId));
      } else if (latest.isDownloading(track.videoId)) {
        dl.cancelDownload(track.videoId);
      } else {
        unawaited(dl.downloadTrack(track));
      }
    case _TrackMenuAction.toggleQuickPin:
      final wasPinned = ref
          .read(ytmQuickAccessPinsProvider.notifier)
          .isPinned(track);
      unawaited(
        ref.read(ytmQuickAccessPinsProvider.notifier).togglePin(track).then((
          nowPinned,
        ) {
          if (nowPinned == wasPinned && context.mounted) {
            presenter.show(
              context.l10n.menuPinSyncFailed,
              severity: AppMessageSeverity.error,
            );
          }
        }),
      );
    case _TrackMenuAction.goToArtist:
      unawaited(goToTrackArtist(context, ref, track));
    case _TrackMenuAction.goToEpisode:
      unawaited(showYtmEpisode(context, track));
    case _TrackMenuAction.toggleSavedForLater:
      unawaited(
        setEpisodeSavedForLater(
          context,
          ref,
          track,
          saved: !savedForLater,
          known: episode,
        ),
      );
    case _TrackMenuAction.goToAlbum:
      unawaited(goToTrackAlbum(context, ref, track));
    case _TrackMenuAction.addToPlaylist:
      unawaited(showAddToPlaylistSheet(context, ref, track));
    case _TrackMenuAction.removeFromPlaylist:
      onRemoveFromPlaylist?.call();
    case _TrackMenuAction.removeFromQueue:
      onRemoveFromQueue?.call();
    case _TrackMenuAction.removeFromHistory:
      unawaited(
        removeYtmTrackFromHistory(
          container,
          presenter,
          l10n,
          track,
          title: historyTitle!,
        ),
      );
    case _TrackMenuAction.notInterested:
      unawaited(
        markYtmItemNotInterested(
          container,
          presenter,
          l10n,
          track,
          token: notInterestedToken!,
        ),
      );
    case _TrackMenuAction.share:
      unawaited(
        container.read(ytmShareProvider)(
          ytmTrackShareUrl(track.videoId),
          origin: shareOrigin,
        ),
      );
    case _TrackMenuAction.startMix:
      unawaited(
        startYtmTrackMix(
          container,
          presenter.messenger,
          track,
          failureMessage: context.l10n.menuMixStartFailed,
          presenter: presenter,
        ),
      );
  }
}

/// 曲の共有用 URL。
String ytmTrackShareUrl(String videoId) =>
    'https://music.youtube.com/watch?v=$videoId';

/// その曲から始まるミックス（ラジオ）を再生する。
Future<void> startYtmTrackMix(
  ProviderContainer container,
  ScaffoldMessengerState? messenger,
  YtmTrack track, {
  required String failureMessage,
  AppMessagePresenter? presenter,
}) async {
  void notify(String text) {
    (presenter ?? AppMessagePresenter.fromMessenger(messenger)).show(
      text,
      severity: AppMessageSeverity.error,
    );
  }

  try {
    final result = await container
        .read(ytmInnerTubeClientProvider)
        .fetchWatchNext(track.videoId, playlistId: 'RDAMVM${track.videoId}');
    final rest = [
      for (final t in result.queue)
        if (t.isPlayable && t.videoId != track.videoId) t,
    ];
    final queue = [track, ...rest];
    unawaited(
      container.read(playerControllerProvider.notifier).playQueue(queue),
    );
    container.read(playerOverlayControllerProvider).expand(showLyrics: false);
  } catch (e) {
    DeviceLog.write('track_menu', 'mix failed kind=${e.runtimeType}');
    notify(failureMessage);
  }
}

/// 行の副題（アーティスト・アルバム・長さ・曲数）。
String ytmTrackSubtitle(YtmTrack track) {
  final parts = <String>[
    if (track.artist.isNotEmpty) track.artist,
    if (track.album != null && track.album!.isNotEmpty) track.album!,
    if (track.formattedDuration != null) track.formattedDuration!,
  ];
  final count = track.itemCount;
  if (count != null && !parts.contains(count)) {
    final base = parts.isNotEmpty
        ? parts.join(' • ')
        : ytmStripLikeCountFromSubtitle(track.subtitle ?? '');
    if (!base.contains(count)) {
      return base.isEmpty ? count : '$base • $count';
    }
    return base;
  }
  if (parts.isNotEmpty) {
    return parts.join(' • ');
  }
  return ytmStripLikeCountFromSubtitle(track.subtitle ?? '');
}
