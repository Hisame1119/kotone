import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../data/ytm_podcast_api.dart';
import '../../domain/ytm_episode_models.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../widgets/library_collection_menu.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_episode_actions.dart';
import '../widgets/ytm_playlist_actions.dart';
import '../widgets/ytm_track_navigation.dart';
import '../widgets/ytm_track_tile.dart';

/// Opens a link of an episode description. Tests replace it.
final episodeLinkLauncherProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// Detail page of an episode-treated item (`/episode`).
///
/// The item it was opened from is shown right away, so playback and the other
/// actions work even when the details cannot be loaded.
class YtmEpisodeScreen extends ConsumerStatefulWidget {
  const YtmEpisodeScreen({super.key, required this.track});

  final YtmTrack track;

  @override
  ConsumerState<YtmEpisodeScreen> createState() => _YtmEpisodeScreenState();
}

class _YtmEpisodeScreenState extends ConsumerState<YtmEpisodeScreen> {
  final ScrollController _scrollController = ScrollController();
  YtmEpisodeDetail? _detail;
  bool _isLoading = true;
  bool _showAppBarTitle = false;
  int _generation = 0;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scrollController.offset > 190;
    if (show != _showAppBarTitle) setState(() => _showAppBarTitle = show);
  }

  Future<void> _load() async {
    _cancelToken?.cancel('reload');
    final token = _cancelToken = CancelToken();
    final generation = ++_generation;
    setState(() => _isLoading = true);
    YtmEpisodeDetail? detail;
    try {
      final api = ref.read(ytmPodcastApiProvider);
      final id = widget.track.episodeDetailBrowseId;
      if (api == null || id == null) {
        throw const YtmPodcastParseException('episode unavailable');
      }
      detail = await api.fetchEpisode(id, cancelToken: token);
    } catch (e) {
      if (!token.isCancelled) {
        DeviceLog.write('episode', 'load failed kind=${e.runtimeType}');
      }
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _isLoading = false;
      _detail = detail ?? _detail;
    });
  }

  /// What to show and play: the loaded details, filled in from the item this
  /// page was opened with.
  YtmEpisode get _episode {
    final source = widget.track;
    final loaded = _detail?.episode;
    if (loaded == null) return YtmEpisode(track: source);
    final track = loaded.track;
    return YtmEpisode(
      track: track.copyWith(
        artist: track.artist.isEmpty ? source.artist : null,
        artists: track.artists.isEmpty ? source.artists : null,
        artworkUrl: track.artworkUrl ?? source.artworkUrl,
        durationSeconds: track.durationSeconds ?? source.durationSeconds,
      ),
      metaText: loaded.metaText,
      description: loaded.description,
      progress: loaded.progress,
      isSavedForLater: loaded.isSavedForLater,
      markUnplayedToken: loaded.markUnplayedToken,
    );
  }

  Future<void> _openRun(YtmDescriptionRun run) async {
    final query = run.searchQuery;
    if (query != null) {
      ref.read(searchRequestProvider.notifier).request(query);
      GoRouter.of(context).go('/search');
      return;
    }
    final url = run.url;
    if (url == null) return;
    final presenter = AppMessagePresenter.of(
      context,
      margin:
          AppMessageInsets.readMarginOf(context) ??
          appSubRouteMessageMargin(
            miniPlayerCount: ref.read(miniPlayerCountProvider),
          ),
    );
    final message = context.l10n.episodeOpenLinkFailed;
    var opened = false;
    try {
      opened = await ref.read(episodeLinkLauncherProvider)(url);
    } catch (e) {
      DeviceLog.write('episode', 'link failed kind=${e.runtimeType}');
    }
    if (!opened) {
      presenter.show(message, severity: AppMessageSeverity.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      authControllerProvider.select((s) => (s.isSignedIn, s.feedCacheScope)),
      (prev, next) {
        // Progress and the saved state belong to the previous account.
        if (prev != next) {
          _detail = null;
          unawaited(_load());
        }
      },
    );
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    final textTheme = Theme.of(context).textTheme;
    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: false,
          miniPlayerCount: miniPlayerCount,
        ) +
        MediaQuery.paddingOf(context).bottom;
    final episode = _episode;
    final track = episode.track;
    final runs = _detail?.descriptionRuns ?? const <YtmDescriptionRun>[];
    final status = episodeProgressLabel(l10n, episode.progress);

    return AppMessageInsets(
      margin:
          AppMessageInsets.maybeMarginOf(context) ??
          appSubRouteMessageMargin(miniPlayerCount: miniPlayerCount),
      child: Builder(
        builder: (context) => Scaffold(
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            backgroundColor: _showAppBarTitle
                ? Theme.of(context).scaffoldBackgroundColor
                      .withValues(alpha: 0.92)
                : Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              tooltip: l10n.commonBack,
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const BackButtonIcon(),
            ),
            title: AnimatedOpacity(
              opacity: _showAppBarTitle ? 1 : 0,
              duration: AppMotion.fast,
              curve: AppMotion.standard,
              child: Text(track.title),
            ),
            actions: [
              Builder(
                builder: (anchor) => IconButton(
                  key: const Key('episode_more_btn'),
                  tooltip: l10n.playerMoreActions,
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: () => unawaited(
                    showYtmTrackMenu(
                      anchor,
                      ref,
                      track,
                      episode: _detail == null ? null : episode,
                      showGoToEpisode: false,
                    ),
                  ),
                ),
              ),
            ],
          ),
          body: ListView(
            key: const Key('episode_screen_list'),
            controller: _scrollController,
            padding: EdgeInsets.only(bottom: bottomInset + 16),
            children: [
              EpisodeHeroArtwork(
                artworkUrl: track.artworkUrl ?? widget.track.artworkUrl,
              ),
              SafeArea(
                top: false,
                bottom: false,
                left: ref.watch(isTvModeProvider),
                right: ref.watch(isTvModeProvider),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            track.title,
                            key: const Key('episode_title'),
                            textAlign: TextAlign.center,
                            style: textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: surface.foreground,
                              height: 1.2,
                            ),
                          ),
                          _buildMetaLine(context, episode),
                          if (status != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              status,
                              key: const Key('episode_progress_label'),
                              style: textTheme.bodySmall?.copyWith(
                                color: surface.fg(0.68),
                              ),
                            ),
                            const SizedBox(height: 6),
                            EpisodeProgressBar(progress: episode.progress),
                          ],
                          const SizedBox(height: 16),
                          _buildActions(context, episode),
                          const SizedBox(height: 16),
                          Divider(height: 1, color: surface.hairline(0.16)),
                        ],
                      ),
                    ),
                    if (_detail != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                        child: EpisodeDescription(
                          runs: runs,
                          onOpen: (run) => unawaited(_openRun(run)),
                        ),
                      )
                    else if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else
                      AppErrorState(
                        message: l10n.episodeLoadFailed,
                        retryButtonKey: const Key('episode_retry_btn'),
                        retryTooltip: l10n.commonRetry,
                        onRetry: _load,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Artist (opens the artist page), then view count, date, and length.
  Widget _buildMetaLine(BuildContext context, YtmEpisode episode) {
    final surface = context.kotoneTheme;
    final muted = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: surface.fg(0.68));
    final track = episode.track;
    final seconds = episode.progress.durationSeconds ?? track.durationSeconds;
    final details = [
      ?episode.metaText,
      if (seconds != null && seconds > 0) formatEpisodeClock(seconds),
    ].join(' • ');
    final linked = [
      for (final a in track.artists)
        if (a.hasPage) a,
    ];
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        if (linked.isNotEmpty)
          for (final artist in linked)
            _artistLink(
              context,
              artist.name,
              () => goToTrackArtist(context, ref, track, artist: artist),
            )
        else if (track.artist.isNotEmpty)
          _artistLink(
            context,
            track.artist,
            () => goToTrackArtist(context, ref, track),
          ),
        if (details.isNotEmpty)
          Text(
            details,
            key: const Key('episode_meta'),
            textAlign: TextAlign.center,
            style: muted,
          ),
      ],
    );
  }

  Widget _artistLink(
    BuildContext context,
    String name,
    Future<void> Function() open,
  ) => TvFocusSurface(
    ownsFocus: true,
    borderRadius: BorderRadius.circular(10),
    onActivate: () => unawaited(open()),
    child: MinTapTarget(
      key: Key('episode_artist_$name'),
      semanticLabel: name,
      onTap: () => unawaited(open()),
      child: Text(
        name,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: context.kotoneTheme.foreground,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );

  Widget _buildActions(BuildContext context, YtmEpisode episode) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    final track = episode.track;
    final playback = watchEpisodePlayback(ref, track.videoId);
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              EpisodeDownloadButton(
                key: const Key('episode_download_btn'),
                track: track,
                filled: true,
              ),
              EpisodeSaveButton(
                key: const Key('episode_save_btn'),
                episode: episode,
                isKnown: _detail != null,
                filled: true,
              ),
              if (showsYtmPlaylistAddActions(ref))
                EpisodeIconButton(
                  key: const Key('episode_add_to_playlist_btn'),
                  filled: true,
                  icon: Icons.playlist_add_rounded,
                  label: l10n.menuAddToPlaylist,
                  onPressed: () =>
                      unawaited(showAddToPlaylistSheet(context, ref, track)),
                ),
              if (!isWebRuntime)
                Builder(
                  builder: (anchor) => EpisodeIconButton(
                    key: const Key('episode_share_btn'),
                    filled: true,
                    icon: Icons.share_rounded,
                    label: l10n.commonShare,
                    onPressed: () {
                      final box = anchor.findRenderObject() as RenderBox?;
                      unawaited(
                        ref.read(ytmShareProvider)(
                          ytmTrackShareUrl(track.videoId),
                          origin: box != null && box.hasSize
                              ? box.localToGlobal(Offset.zero) & box.size
                              : null,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Semantics(
          button: true,
          label: playback.isPlaying ? l10n.commonPause : l10n.commonPlay,
          onTap: () => toggleEpisodePlayback(ref, track, episode.progress),
          excludeSemantics: true,
          child: IconButton(
            key: const Key('episode_play_btn'),
            tooltip: playback.isPlaying ? l10n.commonPause : l10n.commonPlay,
            onPressed: () =>
                toggleEpisodePlayback(ref, track, episode.progress),
            style: IconButton.styleFrom(
              backgroundColor: surface.foreground,
              foregroundColor: surface.scaffoldBg,
              minimumSize: const Size(60, 60),
            ),
            icon: Icon(
              playback.isPlaying
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              size: 34,
            ),
          ),
        ),
      ],
    );
  }
}

/// Full-width artwork that fades into the page background.
class EpisodeHeroArtwork extends StatelessWidget {
  const EpisodeHeroArtwork({super.key, required this.artworkUrl});

  final String? artworkUrl;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final background = Theme.of(context).scaffoldBackgroundColor;
    final size = MediaQuery.sizeOf(context);
    final image = resolveArtworkImageProvider(artworkUrl);
    final fallback = Center(
      child: Icon(Icons.podcasts_rounded, size: 72, color: surface.fg(0.24)),
    );
    return SizedBox(
      // Keeps the title in view on short landscape screens.
      height:
          math.min(240.0, size.height * 0.45) +
          MediaQuery.paddingOf(context).top,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: surface.fill(0.08)),
          if (image == null)
            fallback
          else
            Image(
              image: image,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.45, 0.82, 1.0],
                colors: [
                  surface.isDark
                      ? Colors.black.withValues(alpha: 0.36)
                      : background.withValues(alpha: 0.50),
                  Colors.transparent,
                  background.withValues(alpha: 0.78),
                  background,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The whole description, with tappable links and hashtags.
class EpisodeDescription extends StatefulWidget {
  const EpisodeDescription({
    super.key,
    required this.runs,
    required this.onOpen,
  });

  final List<YtmDescriptionRun> runs;
  final void Function(YtmDescriptionRun run) onOpen;

  @override
  State<EpisodeDescription> createState() => _EpisodeDescriptionState();
}

class _EpisodeDescriptionState extends State<EpisodeDescription> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.runs.isEmpty) return const SizedBox.shrink();
    _disposeRecognizers();
    final surface = context.kotoneTheme;
    return Text.rich(
      key: const Key('episode_full_description'),
      TextSpan(
        children: [
          for (final run in widget.runs)
            if (run.isLink)
              TextSpan(
                text: run.text,
                style: TextStyle(
                  color: surface.foreground,
                  decoration: TextDecoration.underline,
                ),
                recognizer: _recognizerFor(run),
              )
            else
              TextSpan(text: run.text),
        ],
      ),
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: surface.fg(0.72), height: 1.5),
    );
  }

  TapGestureRecognizer _recognizerFor(YtmDescriptionRun run) {
    final recognizer = TapGestureRecognizer()..onTap = () => widget.onOpen(run);
    _recognizers.add(recognizer);
    return recognizer;
  }
}
