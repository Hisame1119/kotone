import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';
import '../../../tv/presentation/widgets/tv_focus_theme.dart';
import '../../data/ytm_playlist_api.dart';
import '../../data/ytm_podcast_api.dart';
import '../../data/ytm_podcast_parser.dart';
import '../../domain/ytm_episode_models.dart';
import '../../domain/ytm_models.dart';
import '../providers/quick_access_hidden_provider.dart';
import '../providers/ytm_providers.dart';
import '../widgets/library_collection_menu.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_episode_actions.dart';
import '../widgets/ytm_episode_row.dart';
import '../widgets/ytm_menu_origin.dart';
import 'ytm_episode_screen.dart';

/// Route arguments of `/podcast`.
class YtmPodcastShowRouteArgs {
  const YtmPodcastShowRouteArgs({
    required this.title,
    required this.browseId,
    this.artworkUrl,
    this.subtitle,
  });

  final String title;

  /// Playlist ID of the show (`VL<playlistId>`), the same one pins and
  /// downloads use.
  final String browseId;
  final String? artworkUrl;
  final String? subtitle;
}

/// Filters offered on the page. [downloaded] is applied on the device; the
/// others by the server.
enum _Filter { inProgress, unplayed, downloaded }

/// Episode list of a podcast show.
class YtmPodcastShowScreen extends ConsumerStatefulWidget {
  const YtmPodcastShowScreen({super.key, required this.args});

  final YtmPodcastShowRouteArgs args;

  @override
  ConsumerState<YtmPodcastShowScreen> createState() =>
      _YtmPodcastShowScreenState();
}

class _YtmPodcastShowScreenState extends ConsumerState<YtmPodcastShowScreen> {
  /// Safety limit when reading a whole show.
  static const int _maxPages = 60;

  final ScrollController _scrollController = ScrollController();
  YtmPodcastShowPage? _page;
  bool _showAppBarTitle = false;
  bool _savingShow = false;
  bool _startingPlayback = false;
  bool? _savedOverride;

  /// Loading the header or, after a sort or filter change, the list.
  bool _isLoading = true;
  bool _hasError = false;

  /// Controls that came with the unfiltered list of the current sort order.
  /// Its filter tokens keep that order.
  YtmEpisodeList _controls = const YtmEpisodeList();
  YtmEpisodeSortOption? _sort;
  _Filter? _filter;

  List<YtmEpisode> _episodes = const [];
  String? _continuation;
  final Set<String> _usedTokens = {};
  Future<bool>? _loadingMore;
  bool _loadMoreFailed = false;

  /// Raised whenever the list is replaced, so late responses are dropped.
  int _generation = 0;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_loadShow());
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final position = _scrollController.position;
    final show = position.pixels > 190;
    if (show != _showAppBarTitle) setState(() => _showAppBarTitle = show);
    if (position.extentAfter < 600 && !_loadMoreFailed) unawaited(_loadMore());
  }

  /// Starts a new list, dropping anything still loading for the old one.
  (int, CancelToken) _beginList() {
    _cancelToken?.cancel('superseded');
    final token = _cancelToken = CancelToken();
    _loadingMore = null;
    return (++_generation, token);
  }

  void _showList(YtmEpisodeList list) {
    _usedTokens.clear();
    _episodes = _dedupe(const [], _withArtist(list.episodes));
    _continuation = list.continuation;
    _loadMoreFailed = false;
    _isLoading = false;
    _hasError = false;
  }

  /// Rows name no artist, and only the first response has the show's header.
  List<YtmEpisode> _withArtist(List<YtmEpisode> episodes) {
    final artists = _page?.header.artists ?? const <YtmArtistRef>[];
    final name = artists.map((a) => a.name).join('、');
    return [
      for (final e in episodes)
        YtmPodcastParser.withFallbackArtist(e, name, artists),
    ];
  }

  static List<YtmEpisode> _dedupe(
    List<YtmEpisode> existing,
    List<YtmEpisode> added,
  ) {
    final seen = {for (final e in existing) e.track.videoId};
    return [
      ...existing,
      for (final e in added)
        if (seen.add(e.track.videoId)) e,
    ];
  }

  Future<void> _loadShow() async {
    final (generation, token) = _beginList();
    setState(() {
      _isLoading = true;
      _hasError = false;
    });
    try {
      final api = ref.read(ytmPodcastApiProvider);
      if (api == null || widget.args.browseId.isEmpty) {
        throw const YtmPodcastParseException('show unavailable');
      }
      final page = await api.fetchPodcastShow(
        ytmPodcastShowBrowseId(widget.args.browseId),
        cancelToken: token,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _page = page;
        _savedOverride = null;
        _controls = page.list;
        _sort =
            page.list.sortOptions.where((o) => o.isSelected).firstOrNull ??
            page.list.sortOptions.firstOrNull;
        _filter = null;
        _showList(page.list);
      });
      _fillViewport();
    } catch (e) {
      if (!mounted || generation != _generation) return;
      DeviceLog.write('podcast', 'show failed kind=${e.runtimeType}');
      setState(() {
        _isLoading = false;
        _hasError = true;
      });
    }
  }

  /// Applies a sort order and filter. A server filter keeps the order of the
  /// response its token came from, so the order is loaded first.
  Future<void> _applyList({
    YtmEpisodeSortOption? sort,
    required _Filter? filter,
  }) async {
    final api = ref.read(ytmPodcastApiProvider);
    if (api == null) return;
    final nextSort = sort ?? _sort;
    final (generation, token) = _beginList();
    setState(() {
      _sort = nextSort;
      _filter = filter;
      _isLoading = true;
      _hasError = false;
      _episodes = const [];
      _continuation = null;
    });
    try {
      final serverFilter = switch (filter) {
        _Filter.inProgress => YtmEpisodeFilter.inProgress,
        _Filter.unplayed => YtmEpisodeFilter.unplayed,
        _ => null,
      };
      YtmEpisodeList list;
      if (serverFilter == null || sort != null) {
        final sortToken = nextSort?.token;
        if (sortToken == null) {
          // No sort controls came with the show: start over from the page.
          list = (await api.fetchPodcastShow(
            ytmPodcastShowBrowseId(widget.args.browseId),
            cancelToken: token,
          )).list;
        } else {
          list = await api.fetchPodcastEpisodes(sortToken, cancelToken: token);
        }
        if (!mounted || generation != _generation) return;
        // Old filter tokens would bring back the previous order.
        _controls = YtmEpisodeList(
          episodes: list.episodes,
          continuation: list.continuation,
          sortOptions: list.sortOptions.isEmpty
              ? _controls.sortOptions
              : list.sortOptions,
          filterTokens: list.filterTokens,
        );
      } else {
        list = _controls;
      }
      if (serverFilter != null) {
        final filterToken = _controls.filterTokens[serverFilter];
        if (filterToken == null) {
          throw const YtmPodcastParseException('filter');
        }
        list = await api.fetchPodcastEpisodes(filterToken, cancelToken: token);
        if (!mounted || generation != _generation) return;
      }
      setState(() => _showList(list));
      if (filter == _Filter.downloaded) {
        // Downloads can be anywhere in the show.
        await _loadAll(generation);
      } else {
        _fillViewport();
      }
    } catch (e) {
      if (!mounted || generation != _generation) return;
      DeviceLog.write('podcast', 'list failed kind=${e.runtimeType}');
      setState(() {
        _isLoading = false;
        _hasError = true;
      });
    }
  }

  /// Loads the next page. Returns whether it worked; calls made while one is
  /// loading share its result.
  Future<bool> _loadMore() {
    final pending = _loadingMore;
    if (pending != null) return pending;
    final token = _continuation;
    if (token == null || _isLoading) return Future.value(true);
    final generation = _generation;
    late final Future<bool> future;
    future = _fetchMore(token, generation).whenComplete(() {
      if (!identical(_loadingMore, future)) return;
      _loadingMore = null;
      if (mounted) setState(() {});
    });
    setState(() {
      _loadingMore = future;
      _loadMoreFailed = false;
    });
    return future;
  }

  Future<bool> _fetchMore(String token, int generation) async {
    try {
      final api = ref.read(ytmPodcastApiProvider);
      if (api == null) return false;
      final list = await api.fetchPodcastEpisodes(
        token,
        cancelToken: _cancelToken,
      );
      if (!mounted || generation != _generation) return false;
      _usedTokens.add(token);
      setState(() {
        _episodes = _dedupe(_episodes, _withArtist(list.episodes));
        // A repeated token would load the same page forever.
        _continuation = _usedTokens.contains(list.continuation)
            ? null
            : list.continuation;
      });
      return true;
    } catch (e) {
      if (!mounted || generation != _generation) return false;
      DeviceLog.write('podcast', 'more failed kind=${e.runtimeType}');
      setState(() => _loadMoreFailed = true);
      return false;
    }
  }

  /// Reads the rest of the list. Returns false when it stopped early.
  Future<bool> _loadAll(int generation) async {
    for (var i = 0; i < _maxPages; i++) {
      if (!mounted || generation != _generation) return false;
      if (_continuation == null) return true;
      if (!await _loadMore()) return false;
    }
    return _continuation == null;
  }

  /// Keeps loading while the list is too short to scroll.
  void _fillViewport() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scrollController.hasClients) return;
      if (_continuation == null || _loadMoreFailed) return;
      if (_scrollController.position.extentAfter >= 600) return;
      final generation = _generation;
      if (await _loadMore() && mounted && generation == _generation) {
        _fillViewport();
      }
    });
  }

  List<YtmEpisode> _visibleEpisodes() {
    if (_filter != _Filter.downloaded) return _episodes;
    final downloads = ref.read(downloadControllerProvider);
    return [
      for (final e in _episodes)
        if (downloads.isDownloaded(e.track.videoId)) e,
    ];
  }

  /// Queues every episode of the list as shown, in its order.
  Future<void> _playAll() async {
    if (_startingPlayback) return;
    setState(() => _startingPlayback = true);
    final presenter = AppMessagePresenter.of(
      context,
      margin:
          AppMessageInsets.readMarginOf(context) ??
          appSubRouteMessageMargin(
            miniPlayerCount: ref.read(miniPlayerCountProvider),
          ),
    );
    final l10n = context.l10n;
    final generation = _generation;
    try {
      final complete = await _loadAll(generation);
      if (!mounted || generation != _generation) return;
      final queue = [for (final e in _visibleEpisodes()) e.track];
      if (queue.isEmpty) return;
      if (!complete) {
        presenter.show(
          l10n.menuPartialTracksUsed,
          severity: AppMessageSeverity.info,
        );
      }
      ref
          .read(quickAccessHiddenProvider.notifier)
          .onCollectionPlayed(widget.args.browseId);
      unawaited(ref.read(playerControllerProvider.notifier).playQueue(queue));
      ref.read(playerOverlayControllerProvider).expand(showLyrics: false);
    } finally {
      if (mounted) setState(() => _startingPlayback = false);
    }
  }

  Future<void> _toggleSaved(BuildContext context, String title) async {
    if (_savingShow) return;
    if (isWebRuntime) {
      await showWebAppInstallDialog(context);
      return;
    }
    final l10n = context.l10n;
    final presenter = AppMessagePresenter.of(context);
    final api = ref.read(ytmPlaylistApiProvider);
    if (api == null || !ref.read(authControllerProvider).isSignedIn) {
      presenter.show(
        l10n.episodeSaveLoginRequired,
        severity: AppMessageSeverity.warning,
      );
      return;
    }
    final saved = !_isSaved;
    setState(() {
      _savingShow = true;
      _savedOverride = saved;
    });
    try {
      await api.setCollectionSavedToLibrary(
        bareYtmPlaylistId(widget.args.browseId),
        saved: saved,
      );
      if (!mounted) return;
      unawaited(ref.read(ytmAccountLibraryProvider.notifier).refresh());
      presenter.show(
        saved
            ? l10n.menuSavedToLibraryTitle(title)
            : l10n.menuRemovedFromLibraryTitle(title),
        severity: AppMessageSeverity.info,
      );
    } catch (e) {
      DeviceLog.write('podcast', 'save failed kind=${e.runtimeType}');
      if (!mounted) return;
      setState(() => _savedOverride = !saved);
      presenter.show(
        l10n.menuLibraryChangeFailed,
        severity: AppMessageSeverity.error,
      );
    } finally {
      if (mounted) setState(() => _savingShow = false);
    }
  }

  bool get _isSaved => _savedOverride ?? _page?.isSaved ?? false;

  String _sortLabel(AppLocalizations l10n, YtmEpisodeSortOption option) =>
      switch (option.sort) {
        YtmEpisodeSort.newest => l10n.podcastSortNewest,
        YtmEpisodeSort.oldest => l10n.podcastSortOldest,
        YtmEpisodeSort.popular => l10n.podcastSortPopular,
        YtmEpisodeSort.creator => l10n.podcastSortCreator,
        YtmEpisodeSort.unknown => option.label,
      };

  Future<void> _pickSort(BuildContext context) async {
    final current = _sort;
    final controls = _controls;
    final picked = await showLiquidGlassSheet<YtmEpisodeSortOption>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    sheetContext.l10n.podcastSort,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              for (final (i, option) in _controls.sortOptions.indexed)
                ListTile(
                  key: Key('podcast_sort_option_$i'),
                  selected: option.label == current?.label,
                  leading: Icon(
                    option.label == current?.label ? Icons.check_rounded : null,
                  ),
                  title: Text(_sortLabel(sheetContext.l10n, option)),
                  onTap: () => Navigator.of(sheetContext).pop(option),
                ),
            ],
          ),
        ),
      ),
    );
    // The page may have been reloaded for another account meanwhile.
    if (picked == null || !mounted || !identical(controls, _controls)) return;
    if (picked.label == current?.label) return;
    await _applyList(sort: picked, filter: _filter);
  }

  @override
  Widget build(BuildContext context) => YtmPlaySourceScope(
    browseId: widget.args.browseId,
    child: _buildPage(context),
  );

  Widget _buildPage(BuildContext context) {
    ref.listen(
      authControllerProvider.select((s) => (s.isSignedIn, s.feedCacheScope)),
      (prev, next) {
        // Nothing of the previous account's page may stay behind.
        if (prev != next) {
          _page = null;
          _savedOverride = null;
          _controls = const YtmEpisodeList();
          _sort = null;
          _filter = null;
          _episodes = const [];
          _continuation = null;
          unawaited(_loadShow());
        }
      },
    );
    if (_filter == _Filter.downloaded) {
      ref.watch(downloadControllerProvider.select((s) => s.items));
    }
    final l10n = context.l10n;
    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: false,
          miniPlayerCount: miniPlayerCount,
        ) +
        MediaQuery.paddingOf(context).bottom;
    final header = _page?.header;
    final title = header?.title ?? widget.args.title;
    final artworkUrl = header?.artworkUrl ?? widget.args.artworkUrl;
    final episodes = _visibleEpisodes();
    final loadingMore = _loadingMore != null;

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
              child: Text(title),
            ),
            actions: [
              IconButton(
                key: const Key('podcast_more_btn'),
                tooltip: l10n.playerMoreActions,
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: () => unawaited(
                  showLibraryCollectionMenu(
                    context,
                    ref,
                    LibraryCollectionTarget(
                      kind: LibraryCollectionKind.playlist,
                      title: title,
                      browseId: widget.args.browseId,
                      subtitle: widget.args.subtitle,
                      artworkUrl: artworkUrl,
                      item: YtmTrack(
                        videoId: '',
                        title: title,
                        artist: widget.args.subtitle ?? '',
                        browseId: widget.args.browseId,
                        artworkUrl: artworkUrl,
                        itemType: YtmItemType.playlist,
                        isPodcastShow: true,
                      ),
                      isCollectionHeaderMenu: true,
                      inLibrary: _isSaved,
                      isOwnPlaylist: false,
                      onLibraryChanged: ({required saved}) {
                        if (mounted) setState(() => _savedOverride = saved);
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
          body: CustomScrollView(
            key: const Key('podcast_screen_scroll'),
            controller: _scrollController,
            slivers: [
              SliverToBoxAdapter(
                child: _buildHeader(context, title, artworkUrl),
              ),
              if (_page != null)
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverToBoxAdapter(child: _buildControls(context)),
                ),
              if (_isLoading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (_hasError)
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverToBoxAdapter(
                    child: AppErrorState(
                      message: l10n.podcastLoadFailed,
                      retryButtonKey: const Key('podcast_retry_btn'),
                      retryTooltip: l10n.commonRetry,
                      onRetry: () => unawaited(
                        _page == null
                            ? _loadShow()
                            : _applyList(sort: _sort, filter: _filter),
                      ),
                    ),
                  ),
                )
              else ...[
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverList.separated(
                    itemCount: episodes.length,
                    separatorBuilder: (context, _) => Divider(
                      height: 1,
                      color: context.kotoneTheme.hairline(0.12),
                    ),
                    itemBuilder: (context, i) => YtmEpisodeRow(
                      key: ValueKey(episodes[i].track.videoId),
                      episode: episodes[i],
                    ),
                  ),
                ),
                if (loadingMore)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  )
                else if (_loadMoreFailed)
                  SliverSafeArea(
                    top: false,
                    bottom: false,
                    left: ref.watch(isTvModeProvider),
                    right: ref.watch(isTvModeProvider),
                    sliver: SliverToBoxAdapter(
                      child: AppErrorState(
                        message: l10n.menuLoadTracksFailed,
                        retryButtonKey: const Key('podcast_more_retry_btn'),
                        retryTooltip: l10n.commonRetry,
                        onRetry: () => unawaited(
                          _filter == _Filter.downloaded
                              ? _loadAll(_generation)
                              : _loadMore(),
                        ),
                      ),
                    ),
                  )
                else if (episodes.isEmpty)
                  SliverSafeArea(
                    top: false,
                    bottom: false,
                    left: ref.watch(isTvModeProvider),
                    right: ref.watch(isTvModeProvider),
                    sliver: SliverToBoxAdapter(child: _buildEmpty(context)),
                  ),
              ],
              SliverToBoxAdapter(child: SizedBox(height: bottomInset + 16)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
    child: Column(
      children: [
        Text(
          _filter == null
              ? context.l10n.podcastEmpty
              : context.l10n.podcastFilterEmpty,
          key: const Key('podcast_empty'),
          textAlign: TextAlign.center,
          style: TextStyle(color: context.kotoneTheme.fg(0.68)),
        ),
        if (_filter != null) ...[
          const SizedBox(height: 12),
          TextButton(
            key: const Key('podcast_clear_filter'),
            style: TextButton.styleFrom(
              minimumSize: const Size(kMinTapTarget, kMinTapTarget),
            ),
            onPressed: () => unawaited(_applyList(filter: null)),
            child: Text(context.l10n.podcastClearFilter),
          ),
        ],
      ],
    ),
  );

  Widget _buildHeader(BuildContext context, String title, String? artworkUrl) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    final textTheme = Theme.of(context).textTheme;
    final header = _page?.header;
    final muted = textTheme.bodyMedium?.copyWith(color: surface.fg(0.68));
    final description = header?.description?.trim() ?? '';
    final artists = [
      for (final a in header?.artists ?? const <YtmArtistRef>[])
        if (a.hasPage) a,
    ];
    final canPlay = !_isLoading && !_hasError && _visibleEpisodes().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EpisodeHeroArtwork(artworkUrl: artworkUrl),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              Text(
                title,
                key: const Key('podcast_title'),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: surface.foreground,
                  height: 1.2,
                ),
              ),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  description,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
              for (final artist in artists)
                TvFocusSurface(
                  ownsFocus: true,
                  borderRadius: BorderRadius.circular(10),
                  onActivate: () => unawaited(
                    showYtmArtist(
                      context,
                      browseId: artist.browseId!,
                      name: artist.name,
                    ),
                  ),
                  child: MinTapTarget(
                    key: Key('podcast_artist_${artist.name}'),
                    semanticLabel: artist.name,
                    onTap: () => unawaited(
                      showYtmArtist(
                        context,
                        browseId: artist.browseId!,
                        name: artist.name,
                      ),
                    ),
                    child: Text(
                      artist.name,
                      style: muted?.copyWith(
                        color: surface.foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (!isWebRuntime)
                    Builder(
                      builder: (anchor) => EpisodeIconButton(
                        key: const Key('podcast_share_btn'),
                        filled: true,
                        icon: Icons.share_rounded,
                        label: l10n.commonShare,
                        onPressed: () {
                          final box = anchor.findRenderObject() as RenderBox?;
                          unawaited(
                            ref.read(ytmShareProvider)(
                              'https://music.youtube.com/playlist?list='
                              '${bareYtmPlaylistId(widget.args.browseId)}',
                              origin: box != null && box.hasSize
                                  ? box.localToGlobal(Offset.zero) & box.size
                                  : null,
                            ),
                          );
                        },
                      ),
                    ),
                  const Spacer(),
                  EpisodeIconButton(
                    key: const Key('podcast_save_btn'),
                    filled: true,
                    icon: _isSaved
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    label: _isSaved ? l10n.menuSaved : l10n.menuSaveToLibrary,
                    onPressed: _page == null || _savingShow
                        ? null
                        : () => unawaited(_toggleSaved(context, title)),
                  ),
                  const SizedBox(width: 12),
                  Semantics(
                    button: true,
                    enabled: canPlay && !_startingPlayback,
                    label: l10n.commonPlayAll,
                    onTap: canPlay && !_startingPlayback
                        ? () => unawaited(_playAll())
                        : null,
                    excludeSemantics: true,
                    child: IconButton(
                      key: const Key('podcast_play_all_btn'),
                      tooltip: l10n.commonPlayAll,
                      onPressed: !canPlay || _startingPlayback
                          ? null
                          : () => unawaited(_playAll()),
                      style: IconButton.styleFrom(
                        backgroundColor: surface.foreground,
                        foregroundColor: surface.scaffoldBg,
                        disabledBackgroundColor: surface.fg(0.40),
                        disabledForegroundColor: surface.scaffoldBg.withValues(
                          alpha: 0.7,
                        ),
                        minimumSize: const Size(56, 56),
                      ),
                      icon: _startingPlayback
                          ? const SizedBox.square(
                              dimension: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow_rounded, size: 32),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildControls(BuildContext context) {
    final l10n = context.l10n;
    final sort = _sort;
    final filters = _controls.filterTokens;
    Widget filterChip(_Filter filter, String label) => _ControlChip(
      key: Key('podcast_filter_${filter.name}'),
      label: label,
      selected: _filter == filter,
      onTap: () =>
          unawaited(_applyList(filter: _filter == filter ? null : filter)),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        spacing: 8,
        children: [
          if (sort != null)
            _ControlChip(
              key: const Key('podcast_sort_chip'),
              label: _sortLabel(l10n, sort),
              semanticLabel: '${l10n.podcastSort}, ${_sortLabel(l10n, sort)}',
              trailing: Icons.expand_more_rounded,
              onTap: () => unawaited(_pickSort(context)),
            ),
          if (filters.containsKey(YtmEpisodeFilter.inProgress))
            filterChip(_Filter.inProgress, l10n.podcastFilterInProgress),
          if (filters.containsKey(YtmEpisodeFilter.unplayed))
            filterChip(_Filter.unplayed, l10n.podcastFilterUnplayed),
          if (!isWebRuntime)
            filterChip(_Filter.downloaded, l10n.podcastFilterDownloaded),
        ],
      ),
    );
  }
}

class _ControlChip extends StatelessWidget {
  const _ControlChip({
    super.key,
    required this.label,
    required this.onTap,
    this.semanticLabel,
    this.selected,
    this.trailing,
  });

  final String label;
  final String? semanticLabel;
  final VoidCallback onTap;
  final bool? selected;
  final IconData? trailing;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final active = selected ?? false;
    final color = active ? surface.scaffoldBg : surface.foreground;
    return TvFocusSurface(
      ownsFocus: true,
      borderRadius: BorderRadius.circular(10),
      onActivate: onTap,
      child: MinTapTarget(
        semanticLabel: semanticLabel ?? label,
        selected: selected,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active ? surface.foreground : surface.fill(0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: color),
                ),
                if (trailing != null) Icon(trailing, size: 18, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
