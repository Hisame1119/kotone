import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../domain/ytm_models.dart';
import 'explicit_badge.dart';
import 'library_collection_menu.dart';
import 'ytm_artwork.dart';
import 'ytm_browse_sheet.dart';
import 'ytm_episode_row.dart';
import 'ytm_menu_origin.dart';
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
    this.titleOverride,
    this.singleTrackQueue = false,
    this.playEpisodesDirectly = false,
  });

  final YtmShelf shelf;
  final YtmShelfLayout layout;
  final bool openPlayerOnPlay;
  final VoidCallback? onTrackPlayed;

  /// 空タイトルの棚（ローカル生成の関連トラック等）に使う表示見出し。
  final String? titleOverride;

  /// true のとき、曲を選ぶと選んだ 1 曲だけを明示キューにする（続きは自動再生）。
  /// 既定の false は棚の再生可能曲全体をキューにする。ホームの棚と、
  /// アーティスト画面の「動画」「トップソング」棚（#115）が true。
  final bool singleTrackQueue;

  /// Plays episode-treated items on tap instead of opening their detail page.
  /// Only the artist page's "Videos" shelf does this (#159).
  final bool playEpisodesDirectly;

  /// [item] を選んだときに渡すキュー。
  ///
  /// [singleTrackQueue] のとき、ミックス項目と「曲のミックス」棚の曲は null を返し、
  /// watch-next（その曲のミックス）でキューを作り直させる（#81）。
  List<YtmTrack>? _queueFor(
    YtmTrack item,
    List<YtmTrack> playableItems, {
    required bool inSongMixShelf,
  }) {
    if (!singleTrackQueue) return playableItems;
    if (ytmShouldQueueMix(item, inSongMixShelf: inSongMixShelf)) return null;
    return [item];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (shelf.items.isEmpty) {
      return const SizedBox.shrink();
    }

    final playableItems = [
      for (final item in shelf.items)
        if (item.isPlayable) item,
    ];
    final inSongMixShelf = ytmIsSongMixShelf(shelf.items);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  shelf.title.isEmpty
                      ? (titleOverride ?? shelf.title)
                      : shelf.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.kotoneTheme.foreground,
                  ),
                ),
              ),
              if (shelf.browseId != null && shelf.browseId!.isNotEmpty)
                IconButton(
                  tooltip: context.l10n.commonShowAll,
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
        if (shelf.isEpisodeShelf)
          YtmEpisodeShelfList(episodes: shelf.episodes)
        else if (layout == YtmShelfLayout.list)
          Column(
            children: [
              for (var i = 0; i < shelf.items.length; i++)
                StaggeredFadeSlide(
                  index: i,
                  beginOffset: const Offset(0, 0.04),
                  child: YtmTrackTile(
                    track: shelf.items[i],
                    queueContext: _queueFor(
                      shelf.items[i],
                      playableItems,
                      inSongMixShelf: inSongMixShelf,
                    ),
                    openPlayerOnPlay: openPlayerOnPlay,
                    playEpisodesDirectly: playEpisodesDirectly,
                    onTap: (shelf.items[i].isPlayable && onTrackPlayed != null)
                        ? () {
                            unawaited(
                              ref
                                  .read(playerControllerProvider.notifier)
                                  .playTrack(
                                    shelf.items[i],
                                    queue: _queueFor(
                                      shelf.items[i],
                                      playableItems,
                                      inSongMixShelf: inSongMixShelf,
                                    ),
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
            height: _carouselShelfHeight(context),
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
                    queueContext: _queueFor(
                      item,
                      playableItems,
                      inSongMixShelf: inSongMixShelf,
                    ),
                    openPlayerOnPlay: openPlayerOnPlay,
                    playEpisodesDirectly: playEpisodesDirectly,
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

/// Computes the horizontal carousel height from the actual card title and
/// subtitle text styles so non-linear text scalers (e.g. Android 14+) and
/// downscaling fit without vertical overflow.
double _carouselShelfHeight(BuildContext context) {
  final textTheme = Theme.of(context).textTheme;
  final scaler = MediaQuery.textScalerOf(context);
  final titleStyle = textTheme.bodyMedium;
  final subtitleStyle = textTheme.bodySmall;

  final titleFontSize = titleStyle?.fontSize ?? 14.0;
  final titleLineHeight = titleStyle?.height ?? 1.43;
  final subtitleFontSize = subtitleStyle?.fontSize ?? 12.0;
  final subtitleLineHeight = subtitleStyle?.height ?? 1.33;

  // Keep floors for the fixed-size chevron icon (18) in the title row and
  // the explicit badge (12) in the subtitle row when text is scaled down.
  final titleRowHeight = math.max(
    scaler.scale(titleFontSize) * titleLineHeight,
    18.0,
  );
  final subtitleRowHeight = math.max(
    scaler.scale(subtitleFontSize) * subtitleLineHeight,
    12.0,
  );

  // Fixed parts: vertical card padding (8) + artwork (134) + gaps (8 + 2) +
  // rounding slack (2) = 154.
  return (154.0 + titleRowHeight + subtitleRowHeight).ceilToDouble();
}

/// 棚・グリッドで使うカード（曲・アルバム・プレイリスト・アーティスト）。
class YtmShelfCard extends ConsumerStatefulWidget {
  const YtmShelfCard({
    super.key,
    required this.item,
    required this.queueContext,
    required this.openPlayerOnPlay,
    this.onTrackPlayed,
    this.titleOverride,
    this.playEpisodesDirectly = false,
  });

  /// See [YtmShelfSection.playEpisodesDirectly].
  final bool playEpisodesDirectly;

  final YtmTrack item;

  /// 再生時に渡すキュー。null のときは watch-next でキューを作り直す。
  final List<YtmTrack>? queueContext;
  final bool openPlayerOnPlay;
  final VoidCallback? onTrackPlayed;

  /// 空タイトルの棚（ローカル生成の関連トラック等）に使う表示見出し。
  final String? titleOverride;

  @override
  ConsumerState<YtmShelfCard> createState() => YtmShelfCardState();
}

class YtmShelfCardState extends ConsumerState<YtmShelfCard> {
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
    final showExplicit = item.isExplicit && item.isPlayable;
    final sub = ytmCardSubtitle(item);
    final surface = context.kotoneTheme;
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

    return TvFocusSurface(
      borderRadius: BorderRadius.circular(12),
      child: TactileScaleTap(
        pressedScale: 0.96,
        child: SizedBox(
          width: 142,
          child: InkWell(
            onLongPress: () => unawaited(showYtmItemMenu(context, ref, item)),
            onTap: () {
              if (item.isCollection && item.browseId != null) {
                unawaited(
                  showYtmBrowseSheet(
                    context,
                    title: item.title,
                    browseId: item.browseId!,
                    artworkUrl: item.artworkUrl,
                    subtitle: sub,
                    itemType: item.itemType,
                    isPodcastShow: item.isPodcastShow,
                  ),
                );
                return;
              }
              if (item.isEpisode && !widget.playEpisodesDirectly) {
                unawaited(showYtmEpisode(context, item));
                return;
              }
              if (item.isPlayable) {
                final rect = _measureArtworkRect();
                YtmPlaySourceScope.notePlayed(context, ref);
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
                      KeyedSubtree(key: _artworkKey, child: artwork),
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
                              child: Center(
                                child: Icon(
                                  Icons.graphic_eq_rounded,
                                  color: surface.accent,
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
                                  ? surface.accent
                                  : surface.foreground,
                            ),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        // アルバム・プレイリストは次の画面へ遷移することを示す。
                        if (item.opensCollectionPage)
                          Icon(
                            Icons.chevron_right_rounded,
                            key: const Key('ytm_shelf_card_chevron'),
                            size: 18,
                            color: surface.fg(0.54),
                          ),
                      ],
                    ),
                  ),
                  if (sub.isNotEmpty || showExplicit) ...[
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (showExplicit) ...[
                          ExplicitBadge(
                            size: 12,
                            backgroundColor: surface.fg(0.62),
                          ),
                          if (sub.isNotEmpty) const SizedBox(width: 4),
                        ],
                        if (sub.isNotEmpty)
                          Expanded(
                            child: Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: surface.fg(0.62)),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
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
