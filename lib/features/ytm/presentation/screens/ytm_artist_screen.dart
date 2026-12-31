import 'dart:async';

import 'package:dio/dio.dart';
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
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../data/ytm_innertube_client.dart';
import '../../domain/ytm_models.dart';
import '../providers/artist_highlights_provider.dart';
import '../providers/quick_access_hidden_provider.dart';
import '../providers/ytm_providers.dart';
import '../widgets/library_collection_menu.dart';
import '../widgets/mix_icon.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_menu_origin.dart';
import '../widgets/ytm_shelf_section.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';

/// `/artist` アーティスト画面のルート引数。
class YtmArtistRouteArgs {
  const YtmArtistRouteArgs({
    required this.browseId,
    required this.name,
    this.artworkUrl,
  });

  final String browseId;
  final String name;
  final String? artworkUrl;
}

/// アーティスト画面（本家配置の見出し＋新曲カード＋公式が返す棚を表示）。
class YtmArtistScreen extends ConsumerStatefulWidget {
  const YtmArtistScreen({super.key, required this.args});

  final YtmArtistRouteArgs args;

  @override
  ConsumerState<YtmArtistScreen> createState() => _YtmArtistScreenState();
}

class _YtmArtistScreenState extends ConsumerState<YtmArtistScreen> {
  final ScrollController _scrollController = ScrollController();
  YtmArtistPage? _page;
  List<YtmArtistHighlight> _highlights = const [];
  bool _isLoading = true;
  bool _hasError = false;
  bool _startingPlayback = false;
  bool _subscribing = false;
  bool _showAppBarTitle = false;
  int _generation = 0;
  CancelToken? _cancelToken;
  CancelToken? _playToken;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _playToken?.cancel('disposed');
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scrollController.hasClients && _scrollController.offset > 220;
    if (show != _showAppBarTitle) setState(() => _showAppBarTitle = show);
  }

  Future<void> _load() async {
    _cancelToken?.cancel('reload');
    final token = CancelToken();
    _cancelToken = token;
    final gen = ++_generation;
    setState(() {
      _isLoading = true;
      _hasError = false;
      _subscribing = false;
    });
    unawaited(_loadHighlights(gen));
    try {
      final page = await ref
          .read(ytmInnerTubeClientProvider)
          .fetchArtist(widget.args.browseId, cancelToken: token);
      if (!mounted || token.isCancelled || gen != _generation) return;
      setState(() {
        _page = page;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || token.isCancelled || gen != _generation) return;
      DeviceLog.write('artist', 'load failed kind=${e.runtimeType}');
      setState(() {
        _isLoading = false;
        _hasError = true;
      });
    }
  }

  Future<void> _loadHighlights(int gen) async {
    final items = await ref
        .read(artistHighlightsProvider)
        .fetch(widget.args.browseId);
    if (!mounted || gen != _generation) return;
    setState(() => _highlights = items);
  }

  AppMessagePresenter _messagePresenter() => AppMessagePresenter.of(
    context,
    margin:
        AppMessageInsets.readMarginOf(context) ??
        appSubRouteMessageMargin(
          miniPlayerCount: ref.read(miniPlayerCountProvider),
        ),
  );

  Future<void> _onSubscribePressed(String artistName) async {
    if (_subscribing || _isLoading) return;
    if (isWebRuntime) {
      await showWebAppInstallDialog(context);
      return;
    }
    final presenter = _messagePresenter();
    if (!ref.read(authControllerProvider).isSignedIn) {
      presenter.show(
        context.l10n.artistSubscribeLoginRequired,
        severity: AppMessageSeverity.warning,
      );
      return;
    }
    final sub = _page?.subscription;
    if (sub == null) return;

    final gen = _generation;
    final targetSubscribed = !sub.subscribed;
    if (!targetSubscribed) {
      final confirmed = await showAppConfirmDialog(
        context,
        message: context.l10n.artistUnsubscribeConfirm(artistName),
        confirmLabel: context.l10n.artistUnsubscribeAction,
        destructive: true,
        useRootNavigator: false,
      );
      if (!confirmed || !mounted || gen != _generation) return;
    }

    final currentPage = _page;
    final previousSub = currentPage?.subscription;
    if (currentPage == null || previousSub == null) return;

    setState(() {
      _subscribing = true;
      _page = currentPage.copyWith(
        subscription: previousSub.copyWith(subscribed: targetSubscribed),
      );
    });

    try {
      await ref
          .read(ytmInnerTubeClientProvider)
          .setArtistSubscription(
            previousSub.channelId,
            subscribed: targetSubscribed,
          );
      if (!mounted || gen != _generation) return;
      setState(() => _subscribing = false);
    } catch (e) {
      if (!mounted || gen != _generation) return;
      DeviceLog.write('artist', 'subscribe failed kind=${e.runtimeType}');
      setState(() {
        _subscribing = false;
        _page = _page?.copyWith(subscription: previousSub);
      });
      final l10n = context.l10n;
      final isAuthRequired = e is YtmAuthRequiredException;
      final message = isAuthRequired
          ? l10n.artistSubscribeLoginRequired
          : (targetSubscribed
                ? l10n.artistSubscribeFailed
                : l10n.artistUnsubscribeFailed);
      presenter.show(
        message,
        severity: isAuthRequired
            ? AppMessageSeverity.warning
            : AppMessageSeverity.error,
      );
    }
  }

  /// ミックス・再生: 公式のエンドポイントでキューを作って再生する。
  Future<void> _playTarget(YtmWatchTarget target) async {
    if (_startingPlayback) return;
    setState(() => _startingPlayback = true);
    final presenter = _messagePresenter();
    final token = CancelToken();
    _playToken = token;
    try {
      final result = await ref
          .read(ytmInnerTubeClientProvider)
          .fetchWatchNext(
            target.videoId ?? '',
            playlistId: target.playlistId,
            params: target.params,
            cancelToken: token,
          );
      if (!mounted) return;
      final queue = [
        for (final t in result.queue)
          if (t.isPlayable) t,
      ];
      if (queue.isEmpty) {
        presenter.show(
          context.l10n.artistNoPlayableTracks,
          severity: AppMessageSeverity.info,
        );
        return;
      }
      ref
          .read(quickAccessHiddenProvider.notifier)
          .onCollectionPlayed(widget.args.browseId);
      unawaited(ref.read(playerControllerProvider.notifier).playQueue(queue));
      ref.read(playerOverlayControllerProvider).expand(showLyrics: false);
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      DeviceLog.write('artist', 'play failed kind=${e.runtimeType}');
      presenter.show(
        context.l10n.artistPlaybackStartFailed,
        severity: AppMessageSeverity.error,
      );
    } finally {
      if (mounted) setState(() => _startingPlayback = false);
    }
  }

  @override
  Widget build(BuildContext context) => YtmPlaySourceScope(
    browseId: widget.args.browseId,
    child: _buildPage(context),
  );

  Widget _buildPage(BuildContext context) {
    ref.listen(
      authControllerProvider.select(
        (s) => (s.isSignedIn, s.feedCacheScope, s.feedRevision),
      ),
      (prev, next) {
        if (prev != null && prev != next) {
          unawaited(_load());
        }
      },
    );

    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: false,
          miniPlayerCount: miniPlayerCount,
        ) +
        MediaQuery.paddingOf(context).bottom;
    final page = _page;
    final name = (page?.name.isNotEmpty ?? false)
        ? page!.name
        : widget.args.name;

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
              tooltip: context.l10n.commonBack,
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const BackButtonIcon(),
            ),
            title: AnimatedOpacity(
              opacity: _showAppBarTitle ? 1.0 : 0.0,
              duration: AppMotion.fast,
              curve: AppMotion.standard,
              child: Text(name),
            ),
            actions: [
              IconButton(
                key: const Key('artist_more_btn'),
                tooltip: context.l10n.playerMoreActions,
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: () => unawaited(
                  showLibraryCollectionMenu(
                    context,
                    ref,
                    LibraryCollectionTarget(
                      kind: LibraryCollectionKind.artist,
                      title: name,
                      browseId: widget.args.browseId,
                      artworkUrl: page?.artworkUrl ?? widget.args.artworkUrl,
                      artistSubscribed: page?.subscription?.subscribed ?? false,
                      artistSubscriptionEnabled:
                          !_isLoading &&
                          !_subscribing &&
                          page?.subscription != null,
                      onToggleArtistSubscription: () =>
                          _onSubscribePressed(name),
                    ),
                  ),
                ),
              ),
            ],
          ),
          body: ListView(
            key: const Key('artist_screen_list'),
            controller: _scrollController,
            padding: EdgeInsets.only(bottom: bottomInset),
            children: [
              _buildHeader(context, name, page),
              SafeArea(
                top: false,
                bottom: false,
                left: ref.watch(isTvModeProvider),
                right: ref.watch(isTvModeProvider),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_hasError || page == null)
                      AppErrorState(
                        message: context.l10n.artistLoadFailed,
                        retryButtonKey: const Key('artist_retry_btn'),
                        retryTooltip: context.l10n.commonRetry,
                        onRetry: _load,
                      )
                    else ...[
                      if (_highlights.isNotEmpty)
                        _buildHighlightsStrip(context),
                      for (final shelf in filterExplicitShelves(
                        page.shelves,
                        hideExplicit: ref.watch(hideExplicitProvider),
                      ))
                        YtmShelfSection(
                          shelf: shelf,
                          layout: shelf.isTrackList
                              ? YtmShelfLayout.list
                              : YtmShelfLayout.carousel,
                          // 「動画」「トップソング」棚だけ単曲＋自動再生（#115）。
                          singleTrackQueue: ytmIsArtistSingleTrackShelf(shelf),
                          playEpisodesDirectly: ytmIsArtistVideoShelf(shelf),
                        ),
                      if (page.description?.isNotEmpty ?? false)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                          child: Text(
                            page.description!,
                            maxLines: 8,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: context.kotoneTheme.fg(0.70)),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, String name, YtmArtistPage? page) {
    final artwork = page?.artworkUrl ?? widget.args.artworkUrl;
    final monthlyAudience = page?.monthlyAudienceText;
    final subscription = page?.subscription;
    final shuffle = page?.shuffle;
    final radio = page?.radio;
    final topPadding = MediaQuery.paddingOf(context).top;
    final heroHeight = 260.0 + topPadding;
    final bgColor = Theme.of(context).scaffoldBackgroundColor;
    final surface = context.kotoneTheme;
    final imageProvider = resolveArtworkImageProvider(artwork);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: heroHeight,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [surface.fill(0.08), bgColor],
                  ),
                ),
                child: imageProvider != null
                    ? Image(
                        image: imageProvider,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -0.25),
                        errorBuilder: (_, _, _) => Center(
                          child: Icon(
                            Icons.person_rounded,
                            size: 72,
                            color: surface.fg(0.24),
                          ),
                        ),
                      )
                    : Center(
                        child: Icon(
                          Icons.person_rounded,
                          size: 72,
                          color: surface.fg(0.24),
                        ),
                      ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.45, 1.0],
                    colors: [
                      surface.isDark
                          ? Colors.black.withValues(alpha: 0.35)
                          : bgColor.withValues(alpha: 0.50),
                      Colors.transparent,
                      bgColor,
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 8,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      key: const Key('artist_name'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: surface.foreground,
                            height: 1.15,
                          ),
                    ),
                    if (monthlyAudience != null &&
                        monthlyAudience.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        monthlyAudience,
                        key: const Key('artist_monthly_audience'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: surface.fg(0.72)),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (subscription != null || radio != null || shuffle != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              children: [
                if (subscription != null)
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _buildSubscribeButton(context, name, subscription),
                    ),
                  )
                else
                  const Spacer(),
                if (subscription != null && (radio != null || shuffle != null))
                  const SizedBox(width: 12),
                if (radio != null)
                  IconButton(
                    key: const Key('artist_radio_btn'),
                    tooltip: context.l10n.artistRadio,
                    onPressed: _startingPlayback
                        ? null
                        : () => _playTarget(radio),
                    style: IconButton.styleFrom(
                      backgroundColor: surface.fill(0.12),
                      foregroundColor: surface.foreground,
                      minimumSize: const Size(44, 44),
                    ),
                    icon: const MixIcon(size: 22),
                  ),
                if (radio != null && shuffle != null) const SizedBox(width: 12),
                if (shuffle != null)
                  IconButton(
                    key: const Key('artist_shuffle_btn'),
                    tooltip: context.l10n.commonPlay,
                    onPressed: _startingPlayback
                        ? null
                        : () => _playTarget(shuffle),
                    style: IconButton.styleFrom(
                      backgroundColor: surface.foreground,
                      foregroundColor: surface.scaffoldBg,
                      disabledBackgroundColor: surface.fg(0.40),
                      disabledForegroundColor: surface.scaffoldBg.withValues(
                        alpha: 0.7,
                      ),
                      minimumSize: const Size(52, 52),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 30),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSubscribeButton(
    BuildContext context,
    String artistName,
    YtmArtistSubscription sub,
  ) {
    final l10n = context.l10n;
    final label = sub.subscribed ? l10n.artistSubscribed : l10n.artistSubscribe;
    final count = sub.subscriberCountText;
    final text = (count != null && count.isNotEmpty) ? '$label  $count' : label;

    final surface = context.kotoneTheme;
    final disabled = _subscribing || _isLoading;
    if (sub.subscribed) {
      return OutlinedButton(
        key: const Key('artist_subscribe_btn'),
        onPressed: disabled ? null : () => _onSubscribePressed(artistName),
        style: OutlinedButton.styleFrom(
          foregroundColor: surface.foreground,
          side: BorderSide(color: surface.fg(0.45)),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          minimumSize: const Size(0, 40),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    }

    return FilledButton(
      key: const Key('artist_subscribe_btn'),
      onPressed: disabled ? null : () => _onSubscribePressed(artistName),
      style: FilledButton.styleFrom(
        backgroundColor: surface.foreground,
        foregroundColor: surface.scaffoldBg,
        disabledBackgroundColor: surface.fg(0.50),
        disabledForegroundColor: surface.scaffoldBg.withValues(alpha: 0.7),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        minimumSize: const Size(0, 40),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _buildHighlightsStrip(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final stripHeight =
        76.0 + (textScale > 1.0 ? (textScale - 1.0) * 36.0 : 0.0);
    return SizedBox(
      height: stripHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        itemCount: _highlights.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final item = _highlights[index];
          return InkWell(
            key: Key('artist_highlight_$index'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => showYtmBrowseSheet(
              context,
              title: item.title,
              browseId: item.browseId,
              browseParams: item.browseParams,
              artworkUrl: item.thumbnailUrl,
              subtitle: item.subtitle,
              itemType: item.itemType,
            ),
            child: Container(
              width: _highlights.length == 1 ? 320 : 280,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: context.kotoneTheme.isDark
                    ? context.kotoneTheme.fill(0.08)
                    : context.kotoneTheme.cardBg,
                borderRadius: BorderRadius.circular(12),
                border: context.kotoneTheme.isDark
                    ? null
                    : Border.all(color: context.kotoneTheme.hairline(0.08)),
              ),
              child: Row(
                children: [
                  YtmArtwork(
                    artworkUrl: item.thumbnailUrl,
                    size: 48,
                    borderRadius: BorderRadius.circular(6),
                    fallbackIcon: Icons.album_rounded,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: context.kotoneTheme.foreground,
                              ),
                        ),
                        if (item.subtitle != null &&
                            item.subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            item.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: context.kotoneTheme.fg(0.65)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: context.kotoneTheme.fg(0.65),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
