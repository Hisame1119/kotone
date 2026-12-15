import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_motion.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import 'ytm_artwork.dart';
import 'ytm_browse_sheet.dart';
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
  addToPlaylist,
  removeFromPlaylist,
}

/// YouTube Music の楽曲・コレクション 1 行表示タイル（サムネイル飛行遷移対応）。
class YtmTrackTile extends ConsumerStatefulWidget {
  const YtmTrackTile({
    super.key,
    required this.track,
    this.queueContext,
    this.onTap,
    this.trailingWidget,
    this.openPlayerOnPlay = true,
    this.contentPadding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 6,
    ),
    this.onRemoveFromPlaylist,
    this.dimmed = false,
    this.openMenuOnLongPress = false,
  });

  final YtmTrack track;
  final List<YtmTrack>? queueContext;
  final VoidCallback? onTap;
  final Widget? trailingWidget;
  final bool openPlayerOnPlay;
  final EdgeInsetsGeometry contentPadding;

  /// 自分のプレイリスト画面で「プレイリストから削除」を出す時の処理。
  final VoidCallback? onRemoveFromPlaylist;

  /// まだ保存していない曲を灰色（不透明度 40%）で出す。
  final bool dimmed;

  /// 長押しで 3 点メニューと同じメニューを開く（ライブラリの一覧）。
  final bool openMenuOnLongPress;

  @override
  ConsumerState<YtmTrackTile> createState() => _YtmTrackTileState();
}

class _YtmTrackTileState extends ConsumerState<YtmTrackTile> {
  final GlobalKey _artworkKey = GlobalKey();
  Offset? _lastPressPosition;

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
    final isDownloading =
        downloadTask != null &&
        (downloadTask.status == DownloadTaskStatus.queued ||
            downloadTask.status == DownloadTaskStatus.downloading);
    final offlineArtUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => s.offlineTrackImageUrlFor(track.videoId),
      ),
    );
    final isPlaying = track.isPlayable && currentVideoId == track.videoId;
    final subtitleText = ytmTrackSubtitle(track);

    final artwork = YtmArtwork(
      artworkUrl: offlineArtUrl ?? track.artworkUrl,
      size: 52,
      fallbackIcon: track.isCollection
          ? Icons.album_rounded
          : Icons.music_note_rounded,
    );

    return InkWell(
      onTap: widget.onTap ?? () => _handleDefaultTap(context, subtitleText),
      onTapDown: widget.openMenuOnLongPress
          ? (details) => _lastPressPosition = details.globalPosition
          : null,
      onLongPress: widget.openMenuOnLongPress && track.isPlayable
          ? () => unawaited(
              showYtmTrackMenu(
                context,
                ref,
                track,
                position: ytmMenuPositionFor(context, at: _lastPressPosition),
                onRemoveFromPlaylist: widget.onRemoveFromPlaylist,
              ),
            )
          : null,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: widget.contentPadding,
        child: Opacity(
          opacity: widget.dimmed ? 0.4 : 1.0,
          child: Row(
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
                          child: const Icon(
                            Icons.graphic_eq_rounded,
                            color: Color(0xFFFF0033),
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
                          (Theme.of(context).textTheme.bodyLarge ??
                                  const TextStyle())
                              .copyWith(
                                fontWeight: isPlaying
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isPlaying
                                    ? const Color(0xFFFF4D6D)
                                    : Colors.white,
                              ),
                      child: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (subtitleText.isNotEmpty ||
                        isDownloaded ||
                        isDownloading) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (isDownloaded) ...[
                            const Icon(
                              Icons.download_done_rounded,
                              size: 13,
                              color: Color(0xFF4ADE80),
                            ),
                            const SizedBox(width: 4),
                          ] else if (isDownloading) ...[
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                value: downloadTask.progress > 0.02
                                    ? downloadTask.progress
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 5),
                          ],
                          if (subtitleText.isNotEmpty)
                            Expanded(
                              child: Text(
                                subtitleText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Colors.white.withValues(
                                        alpha: 0.65,
                                      ),
                                    ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.trailingWidget != null)
                widget.trailingWidget!
              else if (track.isPlayable)
                Builder(
                  builder: (buttonContext) => IconButton(
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: Colors.white.withValues(alpha: 0.68),
                    ),
                    tooltip: 'メニュー',
                    onPressed: () => unawaited(
                      showYtmTrackMenu(
                        buttonContext,
                        ref,
                        track,
                        position: ytmMenuPositionFor(buttonContext),
                        onRemoveFromPlaylist: widget.onRemoveFromPlaylist,
                      ),
                    ),
                  ),
                )
              else if (track.isCollection)
                Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white.withValues(alpha: 0.54),
                ),
            ],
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
        ),
      );
      return;
    }
    if (track.isPlayable) {
      final rect = _measureArtworkRect();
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

/// 3 点メニュー・長押しで出すメニューの位置（[anchorContext] の部品に合わせる）。
RelativeRect ytmMenuPositionFor(BuildContext anchorContext, {Offset? at}) {
  final box = anchorContext.findRenderObject() as RenderBox?;
  final overlay =
      Navigator.of(
            anchorContext,
            rootNavigator: true,
          ).overlay?.context.findRenderObject()
          as RenderBox?;
  if (box == null || overlay == null || !box.hasSize) {
    return RelativeRect.fill;
  }
  if (at != null) {
    final point = overlay.globalToLocal(at);
    return RelativeRect.fromRect(
      point & const Size(1, 1),
      Offset.zero & overlay.size,
    );
  }
  return RelativeRect.fromRect(
    Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    ),
    Offset.zero & overlay.size,
  );
}

/// 曲の 3 点メニュー（長押しでも同じメニューを開く）。
Future<void> showYtmTrackMenu(
  BuildContext context,
  WidgetRef ref,
  YtmTrack track, {
  required RelativeRect position,
  VoidCallback? onRemoveFromPlaylist,
}) async {
  if (!track.isPlayable) return;
  final isLiked = ref
      .read(playerControllerProvider)
      .likedVideoIds
      .contains(track.videoId);
  final canEditPlaylists = canEditYtmPlaylistsNow(ref);
  final isQuickPinned = ref
      .read(ytmQuickAccessPinsProvider.notifier)
      .isPinned(track);
  final dlState = ref.read(downloadControllerProvider);
  final isDownloaded = dlState.isDownloaded(track.videoId);
  final isDownloading = dlState.isDownloading(track.videoId);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final action = await showMenu<_TrackMenuAction>(
    context: context,
    // ミニプレイヤー・ナビの下に隠れないよう最前面に出す。
    useRootNavigator: true,
    position: position,
    items: [
      const PopupMenuItem(
        value: _TrackMenuAction.playNext,
        child: Row(
          children: [
            Icon(Icons.playlist_play_rounded, size: 20),
            SizedBox(width: 10),
            Text('次に再生'),
          ],
        ),
      ),
      const PopupMenuItem(
        value: _TrackMenuAction.addToQueue,
        child: Row(
          children: [
            Icon(Icons.queue_music_rounded, size: 20),
            SizedBox(width: 10),
            Text('キューに追加'),
          ],
        ),
      ),
      if (canEditPlaylists)
        const PopupMenuItem(
          key: Key('track_menu_add_to_playlist'),
          value: _TrackMenuAction.addToPlaylist,
          child: Row(
            children: [
              Icon(Icons.playlist_add_rounded, size: 20),
              SizedBox(width: 10),
              Text('プレイリストに追加'),
            ],
          ),
        ),
      PopupMenuItem(
        value: _TrackMenuAction.toggleLike,
        child: Row(
          children: [
            Icon(
              isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              size: 20,
              color: isLiked ? const Color(0xFFFF4D6D) : null,
            ),
            const SizedBox(width: 10),
            Text(isLiked ? 'いいね解除' : 'いいね'),
          ],
        ),
      ),
      PopupMenuItem(
        value: _TrackMenuAction.toggleDownload,
        child: Row(
          children: [
            Icon(
              isDownloaded
                  ? Icons.delete_outline_rounded
                  : isDownloading
                  ? Icons.cancel_outlined
                  : Icons.download_rounded,
              size: 20,
              color: isDownloaded ? const Color(0xFFFF4D6D) : null,
            ),
            const SizedBox(width: 10),
            Text(
              isDownloaded
                  ? 'ダウンロードを削除'
                  : isDownloading
                  ? 'ダウンロードをキャンセル'
                  : 'ダウンロード',
            ),
          ],
        ),
      ),
      PopupMenuItem(
        value: _TrackMenuAction.toggleQuickPin,
        child: Row(
          children: [
            Icon(
              isQuickPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              size: 20,
              color: isQuickPinned ? const Color(0xFFFF4D6D) : null,
            ),
            const SizedBox(width: 10),
            Text(isQuickPinned ? 'ピン止めを解除' : 'クイックアクセスにピン止め'),
          ],
        ),
      ),
      const PopupMenuItem(
        key: Key('track_menu_go_artist'),
        value: _TrackMenuAction.goToArtist,
        child: Row(
          children: [
            Icon(Icons.person_rounded, size: 20),
            SizedBox(width: 10),
            Text('アーティストに移動'),
          ],
        ),
      ),
      if (onRemoveFromPlaylist != null)
        const PopupMenuItem(
          key: Key('track_menu_remove_from_playlist'),
          value: _TrackMenuAction.removeFromPlaylist,
          child: Row(
            children: [
              Icon(Icons.playlist_remove_rounded, size: 20),
              SizedBox(width: 10),
              Text('プレイリストから削除'),
            ],
          ),
        ),
      // 動画にはアルバムが無い（ID がある時だけ出す）
      if (track.itemType != YtmItemType.video || track.albumBrowseId != null)
        const PopupMenuItem(
          key: Key('track_menu_go_album'),
          value: _TrackMenuAction.goToAlbum,
          child: Row(
            children: [
              Icon(Icons.album_rounded, size: 20),
              SizedBox(width: 10),
              Text('アルバムに移動'),
            ],
          ),
        ),
    ],
  );
  if (action == null || !context.mounted) return;
  final controller = ref.read(playerControllerProvider.notifier);
  switch (action) {
    case _TrackMenuAction.playNext:
      controller.enqueueNext(track);
    case _TrackMenuAction.addToQueue:
      controller.addToQueue(track);
    case _TrackMenuAction.toggleLike:
      unawaited(controller.toggleLike(track));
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
          if (nowPinned == wasPinned &&
              context.mounted &&
              (messenger?.mounted ?? false)) {
            messenger?.showSnackBar(
              const SnackBar(content: Text('ピン止めの同期に失敗しました')),
            );
          }
        }),
      );
    case _TrackMenuAction.goToArtist:
      unawaited(goToTrackArtist(context, ref, track));
    case _TrackMenuAction.goToAlbum:
      unawaited(goToTrackAlbum(context, ref, track));
    case _TrackMenuAction.addToPlaylist:
      unawaited(showAddToPlaylistSheet(context, ref, track));
    case _TrackMenuAction.removeFromPlaylist:
      onRemoveFromPlaylist?.call();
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
        : (track.subtitle?.trim() ?? '');
    if (!base.contains(count)) {
      return base.isEmpty ? count : '$base • $count';
    }
    return base;
  }
  if (parts.isNotEmpty) {
    return parts.join(' • ');
  }
  return track.subtitle?.trim() ?? '';
}
