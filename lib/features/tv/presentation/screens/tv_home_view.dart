import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../widgets/tv_focusable.dart';

/// Google TV Home tab displaying YouTube Music shelves in D-pad navigable
/// horizontal rows.
class TvHomeView extends ConsumerWidget {
  const TvHomeView({
    super.key,
    required this.onOpenNowPlaying,
    required this.onOpenCollection,
  });

  final VoidCallback onOpenNowPlaying;
  final ValueChanged<YtmTrack> onOpenCollection;

  void _onSelectItem(WidgetRef ref, YtmTrack item) {
    if (item.isCollection) {
      onOpenCollection(item);
      return;
    }
    if (!item.isPlayable) return;
    // Follow COMMON_SPEC §3.1 Stage D: single track plays as [item] with
    // autoplay; mix items pass queue: null so the mix tracks are queued.
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playTrack(
            item,
            queue: ytmShouldQueueMix(item, inSongMixShelf: false)
                ? null
                : [item],
          ),
    );
    onOpenNowPlaying();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final shelvesAsync = ref.watch(ytmHomeShelvesProvider);

    return Column(
      key: const Key('tv_home_view'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.navHome,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: surface.foreground,
                ),
              ),
            ),
            const SizedBox(width: 12),
            TvActionButton(
              key: const Key('tv_home_refresh_btn'),
              icon: Icons.refresh_rounded,
              label: l10n.commonRefresh,
              onPressed: () => unawaited(
                ref.read(ytmHomeShelvesProvider.notifier).refresh(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: shelvesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.tvHomeLoadFailed,
                    style: TextStyle(fontSize: 17, color: surface.fg(0.78)),
                  ),
                  const SizedBox(height: 16),
                  TvActionButton(
                    primary: true,
                    icon: Icons.refresh_rounded,
                    label: l10n.commonRetry,
                    onPressed: () => unawaited(
                      ref.read(ytmHomeShelvesProvider.notifier).refresh(),
                    ),
                  ),
                ],
              ),
            ),
            data: (shelves) {
              final visible = shelves
                  .where((s) => s.items.isNotEmpty)
                  .toList(growable: false);
              if (visible.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.tvHomeEmpty,
                        style: TextStyle(fontSize: 17, color: surface.fg(0.75)),
                      ),
                      const SizedBox(height: 16),
                      TvActionButton(
                        primary: true,
                        icon: Icons.refresh_rounded,
                        label: l10n.commonRetry,
                        onPressed: () => unawaited(
                          ref.read(ytmHomeShelvesProvider.notifier).refresh(),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.only(bottom: 28),
                itemCount: visible.length,
                separatorBuilder: (_, _) => const SizedBox(height: 22),
                itemBuilder: (context, shelfIndex) {
                  final shelf = visible[shelfIndex];
                  return _TvHomeShelfRow(
                    shelf: shelf,
                    shelfIndex: shelfIndex,
                    onSelect: (item) => _onSelectItem(ref, item),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TvHomeShelfRow extends StatelessWidget {
  const _TvHomeShelfRow({
    required this.shelf,
    required this.shelfIndex,
    required this.onSelect,
  });

  final YtmShelf shelf;
  final int shelfIndex;
  final ValueChanged<YtmTrack> onSelect;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          shelf.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: surface.foreground,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 226,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: shelf.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final item = shelf.items[index];
              return SizedBox(
                width: 176,
                child: TvFocusable(
                  key: Key('tv_home_item_${shelfIndex}_$index'),
                  semanticLabel: item.title,
                  padding: const EdgeInsets.all(10),
                  onPressed: () => onSelect(item),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            YtmArtwork(
                              artworkUrl: item.artworkUrl,
                              size: 156,
                              borderRadius: BorderRadius.circular(10),
                              fallbackIcon: item.isCollection
                                  ? Icons.album_rounded
                                  : Icons.music_note_rounded,
                            ),
                            if (item.opensCollectionPage)
                              PositionedDirectional(
                                top: 6,
                                end: 6,
                                child: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Icon(
                                    Icons.queue_music_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: surface.foreground,
                        ),
                      ),
                      if (item.artist.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          item.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: surface.fg(0.65),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// D-pad navigable album/playlist detail view opened from Home.
class TvCollectionView extends ConsumerStatefulWidget {
  const TvCollectionView({
    super.key,
    required this.collection,
    required this.onBack,
    required this.onOpenNowPlaying,
  });

  final YtmTrack collection;
  final VoidCallback onBack;
  final VoidCallback onOpenNowPlaying;

  @override
  ConsumerState<TvCollectionView> createState() => _TvCollectionViewState();
}

class _TvCollectionViewState extends ConsumerState<TvCollectionView> {
  List<YtmTrack>? _tracks;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final browseId = widget.collection.browseId;
    if (browseId == null || browseId.isEmpty) {
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final api = ref.read(ytmInnerTubeClientProvider);
      final tracks = await api.fetchBrowseTracks(browseId);
      if (!mounted) return;
      setState(() {
        _tracks = tracks.where((t) => t.isPlayable).toList(growable: false);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _playAll(List<YtmTrack> tracks, {int index = 0}) {
    if (tracks.isEmpty) return;
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playQueue(tracks, initialIndex: index),
    );
    widget.onOpenNowPlaying();
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final tracks = _tracks ?? const <YtmTrack>[];

    return Column(
      key: const Key('tv_collection_view'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            TvActionButton(
              key: const Key('tv_collection_back_btn'),
              autofocus: true,
              icon: Icons.arrow_back_rounded,
              label: l10n.commonBack,
              onPressed: widget.onBack,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                widget.collection.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: surface.foreground,
                ),
              ),
            ),
            if (tracks.isNotEmpty) ...[
              const SizedBox(width: 12),
              TvActionButton(
                key: const Key('tv_collection_play_all_btn'),
                primary: true,
                icon: Icons.play_arrow_rounded,
                label: l10n.commonPlayAll,
                onPressed: () => _playAll(tracks),
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _failed || tracks.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.tvHomeLoadFailed,
                        style: TextStyle(fontSize: 16, color: surface.fg(0.75)),
                      ),
                      const SizedBox(height: 14),
                      TvActionButton(
                        primary: true,
                        icon: Icons.refresh_rounded,
                        label: l10n.commonRetry,
                        onPressed: () => unawaited(_load()),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: tracks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final track = tracks[index];
                    return TvFocusable(
                      key: Key('tv_collection_track_$index'),
                      semanticLabel: track.title,
                      onPressed: () => _playAll(tracks, index: index),
                      child: Row(
                        children: [
                          YtmArtwork(
                            artworkUrl: track.artworkUrl,
                            size: 52,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: surface.foreground,
                                  ),
                                ),
                                if (track.artist.isNotEmpty)
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: surface.fg(0.65),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.play_arrow_rounded,
                            color: surface.fg(0.70),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
