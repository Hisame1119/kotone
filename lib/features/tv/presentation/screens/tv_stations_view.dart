import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../station/presentation/controllers/station_controller.dart';
import '../../../station/presentation/providers/station_availability_provider.dart';
import '../../../station/presentation/providers/station_catalog_providers.dart';
import '../../../station/presentation/providers/station_shelf_provider.dart';
import '../../../station/presentation/widgets/station_live_badge.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../widgets/tv_focusable.dart';

/// Google TV Stations tab (default landing view).
///
/// Displays available radio/live stations as a D-pad navigable card grid with
/// an explicit Refresh button replacing pull-to-refresh.
class TvStationsView extends ConsumerStatefulWidget {
  const TvStationsView({super.key, required this.onOpenNowPlaying});

  final VoidCallback onOpenNowPlaying;

  @override
  ConsumerState<TvStationsView> createState() => _TvStationsViewState();
}

class _TvStationsViewState extends ConsumerState<TvStationsView> {
  late final StationAvailabilityNotifier _availability;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _availability = ref.read(stationAvailabilityProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(stationSearchDiscoveryProvider.notifier).ensureFetched(),
      );
      unawaited(ref.read(stationShelfProvider.notifier).ensureFetched());
      unawaited(refreshStationAvailability(ref));
    });
  }

  @override
  void dispose() {
    _availability.stopRefresh();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      ref.invalidate(stationSearchDiscoveryProvider);
      await ref.read(stationSearchDiscoveryProvider.notifier).ensureFetched();
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  void _selectStation(YtmTrack track) {
    unawaited(ref.read(stationControllerProvider.notifier).openAndPlay(track));
    widget.onOpenNowPlaying();
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final stations = ref.watch(stationCatalogProvider);
    final stationState = ref.watch(stationControllerProvider);

    return Column(
      key: const Key('tv_stations_view'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.stationTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: surface.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.tvStationsSubtitle(stations.length),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: surface.fg(0.68)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            TvActionButton(
              key: const Key('tv_stations_refresh_btn'),
              icon: Icons.refresh_rounded,
              label: l10n.commonRefresh,
              onPressed: _refreshing ? null : () => unawaited(_refresh()),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Expanded(
          child: stations.isEmpty
              ? _buildEmpty(context, surface, l10n)
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 1100
                        ? 3
                        : constraints.maxWidth >= 660
                        ? 2
                        : 1;
                    return GridView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 18,
                        mainAxisSpacing: 18,
                        childAspectRatio: 1.32,
                      ),
                      itemCount: stations.length,
                      itemBuilder: (context, index) {
                        final track = stations[index];
                        final isPlaying =
                            stationState.isActive &&
                            stationState.loadedVideoId == track.videoId;
                        return _TvStationCard(
                          key: Key('tv_station_card_$index'),
                          track: track,
                          isPlaying: isPlaying,
                          onPressed: () => _selectStation(track),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildEmpty(
    BuildContext context,
    KotoneSurfaceTheme surface,
    AppLocalizations l10n,
  ) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.radio_rounded, size: 56, color: surface.fg(0.40)),
          const SizedBox(height: 16),
          Text(
            l10n.tvStationsEmpty,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, color: surface.fg(0.75)),
          ),
          const SizedBox(height: 20),
          TvActionButton(
            primary: true,
            icon: Icons.refresh_rounded,
            label: l10n.commonRetry,
            onPressed: _refreshing ? null : () => unawaited(_refresh()),
          ),
        ],
      ),
    );
  }
}

class _TvStationCard extends StatelessWidget {
  const _TvStationCard({
    super.key,
    required this.track,
    required this.isPlaying,
    required this.onPressed,
  });

  final YtmTrack track;
  final bool isPlaying;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return TvFocusable(
      selected: isPlaying,
      semanticLabel: track.title,
      padding: const EdgeInsets.all(12),
      onPressed: onPressed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  YtmArtwork(
                    artworkUrl: track.artworkUrl,
                    size: 360,
                    borderRadius: BorderRadius.circular(10),
                    fallbackIcon: Icons.radio_rounded,
                  ),
                  const PositionedDirectional(
                    top: 8,
                    start: 8,
                    child: StationLiveBadge(),
                  ),
                  if (isPlaying)
                    PositionedDirectional(
                      bottom: 8,
                      end: 8,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: surface.accent,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: surface.onAccent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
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
          if (track.artist.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, color: surface.fg(0.65)),
            ),
          ],
        ],
      ),
    );
  }
}
