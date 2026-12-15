import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_motion.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/ytm_models.dart';
import 'ytm_artwork.dart';
import 'ytm_browse_sheet.dart';
import 'ytm_track_tile.dart';

/// 棚レイアウトの表示スタイル。
enum YtmShelfLayout { carousel, list }

/// Home / Search / Related 画面で使用する棚セクションウィジェット。
class YtmShelfSection extends ConsumerWidget {
  const YtmShelfSection({
    super.key,
    required this.shelf,
    this.layout = YtmShelfLayout.carousel,
    this.openPlayerOnPlay = true,
    this.onTrackPlayed,
  });

  final YtmShelf shelf;
  final YtmShelfLayout layout;
  final bool openPlayerOnPlay;
  final VoidCallback? onTrackPlayed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (shelf.items.isEmpty) {
      return const SizedBox.shrink();
    }

    final playableItems = [
      for (final item in shelf.items)
        if (item.isPlayable) item,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  shelf.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              if (shelf.browseId != null && shelf.browseId!.isNotEmpty)
                IconButton(
                  tooltip: 'すべて表示',
                  onPressed: () {
                    unawaited(
                      showYtmBrowseSheet(
                        context,
                        title: shelf.title,
                        browseId: shelf.browseId!,
                        browseParams: shelf.browseParams,
                      ),
                    );
                  },
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
            ],
          ),
        ),
        if (layout == YtmShelfLayout.list)
          Column(
            children: [
              for (var i = 0; i < shelf.items.length; i++)
                StaggeredFadeSlide(
                  index: i,
                  beginOffset: const Offset(0, 0.04),
                  child: YtmTrackTile(
                    track: shelf.items[i],
                    queueContext: playableItems,
                    openPlayerOnPlay: openPlayerOnPlay,
                    onTap: (shelf.items[i].isPlayable && onTrackPlayed != null)
                        ? () {
                            unawaited(
                              ref
                                  .read(playerControllerProvider.notifier)
                                  .playTrack(
                                    shelf.items[i],
                                    queue: playableItems,
                                  ),
                            );
                            onTrackPlayed?.call();
                          }
                        : null,
                  ),
                ),
            ],
          )
        else
          SizedBox(
            height: 190,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: shelf.items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final item = shelf.items[index];
                return StaggeredFadeSlide(
                  index: index,
                  beginOffset: const Offset(0.06, 0),
                  child: YtmShelfCard(
                    item: item,
                    queueContext: playableItems,
                    openPlayerOnPlay: openPlayerOnPlay,
                    onTrackPlayed: onTrackPlayed,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// 棚・グリッドで使うカード（曲・アルバム・プレイリスト・アーティスト）。
class YtmShelfCard extends ConsumerStatefulWidget {
  const YtmShelfCard({
    super.key,
    required this.item,
    required this.queueContext,
    required this.openPlayerOnPlay,
    this.onTrackPlayed,
  });

  final YtmTrack item;
  final List<YtmTrack> queueContext;
  final bool openPlayerOnPlay;
  final VoidCallback? onTrackPlayed;

  @override
  ConsumerState<YtmShelfCard> createState() => YtmShelfCardState();
}

class YtmShelfCardState extends ConsumerState<YtmShelfCard> {
  final Object _heroTag = Object();
  final GlobalKey _artworkKey = GlobalKey();

  Rect? _measureArtworkRect() {
    final box = _artworkKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final currentVideoId = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack?.videoId),
    );
    final isCurrent = item.isPlayable && currentVideoId == item.videoId;
    final sub = ytmCardSubtitle(item);
    // アーティストは丸いアイコンで出す（公式と同じ）。
    final radius = BorderRadius.circular(item.isArtist ? 67 : 12);

    final artwork = YtmArtwork(
      artworkUrl: item.artworkUrl,
      size: 134,
      borderRadius: radius,
      fallbackIcon: item.isArtist
          ? Icons.person_rounded
          : item.isCollection
          ? Icons.album_rounded
          : Icons.music_note_rounded,
    );

    return TactileScaleTap(
      pressedScale: 0.96,
      child: SizedBox(
        width: 142,
        child: InkWell(
          onTap: () {
            if (item.isCollection && item.browseId != null) {
              unawaited(
                showYtmBrowseSheet(
                  context,
                  title: item.title,
                  browseId: item.browseId!,
                  artworkUrl: item.artworkUrl,
                  subtitle: sub,
                  heroTag: _heroTag,
                  itemType: item.itemType,
                ),
              );
              return;
            }
            if (item.isPlayable) {
              final rect = _measureArtworkRect();
              unawaited(
                ref
                    .read(playerControllerProvider.notifier)
                    .playTrack(item, queue: widget.queueContext),
              );
              if (widget.openPlayerOnPlay) {
                ref
                    .read(playerOverlayControllerProvider)
                    .expand(
                      fromArtworkRect: rect,
                      fromRadius: 12.0,
                      showLyrics: false,
                    );
              }
              widget.onTrackPlayed?.call();
            }
          },
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    KeyedSubtree(
                      key: _artworkKey,
                      child: item.isCollection
                          ? Hero(tag: _heroTag, child: artwork)
                          : artwork,
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: isCurrent ? 1.0 : 0.0,
                          duration: AppMotion.fast,
                          curve: AppMotion.standard,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.52),
                              borderRadius: radius,
                            ),
                            child: const Center(
                              child: Icon(
                                Icons.graphic_eq_rounded,
                                color: Color(0xFFFF0033),
                                size: 32,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                AnimatedDefaultTextStyle(
                  duration: AppMotion.fast,
                  curve: AppMotion.standard,
                  style:
                      (Theme.of(context).textTheme.bodyMedium ??
                              const TextStyle())
                          .copyWith(
                            fontWeight: isCurrent
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: isCurrent
                                ? const Color(0xFFFF4D6D)
                                : Colors.white,
                          ),
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Colors.white.withValues(alpha: 0.62)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// カードの副題。コレクションは公式が返す曲数を添える（重複しない時だけ）。
String ytmCardSubtitle(YtmTrack item) {
  final base = item.artist.isNotEmpty
      ? item.artist
      : (item.subtitle?.trim() ?? '');
  final count = item.itemCount;
  if (count == null || base.contains(count)) return base;
  return base.isEmpty ? count : '$base • $count';
}
