import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_motion.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_shelf_section.dart';
import '../widgets/ytm_track_tile.dart';

/// `/browse` コレクション詳細画面のルート引数。
class YtmCollectionRouteArgs {
  const YtmCollectionRouteArgs({
    required this.title,
    required this.browseId,
    this.browseParams,
    this.artworkUrl,
    this.subtitle,
    this.heroTag,
  });

  final String title;
  final String browseId;
  final String? browseParams;
  final String? artworkUrl;
  final String? subtitle;
  final Object? heroTag;
}

/// アルバム・プレイリストの収録曲一覧画面（Hero サムネイル飛行遷移対応）。
class YtmCollectionScreen extends ConsumerStatefulWidget {
  const YtmCollectionScreen({super.key, required this.args});

  final YtmCollectionRouteArgs args;

  @override
  ConsumerState<YtmCollectionScreen> createState() =>
      _YtmCollectionScreenState();
}

class _YtmCollectionScreenState extends ConsumerState<YtmCollectionScreen> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _headerArtworkKey = GlobalKey();
  bool _showAppBarTitle = false;
  List<YtmTrack> _tracks = const [];
  YtmCollectionHeader _header = const YtmCollectionHeader();
  bool _isComplete = false;
  bool _isLoading = true;
  String? _errorMessage;
  StreamSubscription<YtmCollectionPage>? _tracksSub;
  CancelToken? _tracksCancelToken;
  int _loadGeneration = 0;

  Rect? _measureHeaderArtworkRect() {
    final box =
        _headerArtworkKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _tracksCancelToken?.cancel('disposed');
    unawaited(_tracksSub?.cancel());
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final shouldShow =
        _scrollController.hasClients && _scrollController.offset > 190;
    if (shouldShow != _showAppBarTitle) {
      setState(() => _showAppBarTitle = shouldShow);
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    // 前回の読み込み（再読み込み時）を止めてから始める。
    final generation = ++_loadGeneration;
    _tracksCancelToken?.cancel('reload');
    final previous = _tracksSub;
    _tracksSub = null;
    await previous?.cancel();
    // 待つ間に dispose・別の再読み込みが入ったら、この読み込みは始めない。
    if (!mounted || generation != _loadGeneration) return;
    final cancelToken = CancelToken();
    _tracksCancelToken = cancelToken;
    // 先頭ページ（100 曲）を受け取った時点で表示し、続きは届くたびに
    // 末尾へ足す。先頭ページの失敗だけをエラー表示にする。
    _tracksSub = ref
        .read(ytmInnerTubeClientProvider)
        .watchBrowseCollection(
          widget.args.browseId,
          params: widget.args.browseParams,
          cancelToken: cancelToken,
        )
        .listen(
          (page) {
            if (!mounted) return;
            setState(() {
              _tracks = page.items;
              _header = page.header;
              _isComplete = page.isComplete;
              _isLoading = false;
            });
          },
          onError: (Object e) {
            if (!mounted || cancelToken.isCancelled) return;
            setState(() {
              _isLoading = false;
              if (_tracks.isEmpty) {
                _errorMessage = '読み込みに失敗しました: $e';
              }
            });
          },
          onDone: () {
            if (!mounted) return;
            setState(() {
              _isLoading = false;
              _isComplete = true;
            });
          },
        );
  }

  void _playAll(List<YtmTrack> playable, {bool shuffle = false}) {
    if (playable.isEmpty) return;
    final rect = _measureHeaderArtworkRect();
    final queue = shuffle ? ([...playable]..shuffle()) : playable;
    unawaited(ref.read(playerControllerProvider.notifier).playQueue(queue));
    ref
        .read(playerOverlayControllerProvider)
        .expand(fromArtworkRect: rect, fromRadius: 14.0, showLyrics: false);
  }

  @override
  Widget build(BuildContext context) {
    final hasTrack = ref.watch(
      playerControllerProvider.select((s) => s.hasMiniPlayerContent),
    );
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: false,
          hasTrack: hasTrack,
        ) +
        MediaQuery.paddingOf(context).bottom;
    final playable = [
      for (final t in _tracks)
        if (t.isPlayable) t,
    ];
    final dlSummary = ref.watch(
      downloadControllerProvider.select(
        (s) => (
          allDownloaded:
              playable.isNotEmpty &&
              playable.every((t) => s.isDownloaded(t.videoId)),
          anyDownloading: playable.any((t) => s.isDownloading(t.videoId)),
        ),
      ),
    );
    final allDownloaded = dlSummary.allDownloaded;
    final anyDownloading = dlSummary.anyDownloading;
    final isCardGrid = playable.isEmpty && _tracks.any((t) => t.isCollection);
    final headerArt =
        widget.args.artworkUrl ??
        _tracks.where((t) => t.artworkUrl != null).firstOrNull?.artworkUrl;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '戻る',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const BackButtonIcon(),
        ),
        title: AnimatedOpacity(
          opacity: _showAppBarTitle ? 1.0 : 0.0,
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          child: Text(widget.args.title),
        ),
      ),
      body: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Column(
                children: [
                  // カードの一覧（アーティストの「すべて表示」など）は見出しの画像を出さない
                  if (!isCardGrid) ...[
                    _buildHeaderArtwork(headerArt),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    _header.title?.isNotEmpty ?? false
                        ? _header.title!
                        : widget.args.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  ..._buildHeaderMeta(context),
                  AnimatedSize(
                    duration: AppMotion.medium,
                    curve: AppMotion.standard,
                    alignment: Alignment.topCenter,
                    child: AnimatedSwitcher(
                      duration: AppMotion.medium,
                      switchInCurve: AppMotion.standard,
                      switchOutCurve: AppMotion.exit,
                      child: playable.isEmpty
                          ? const SizedBox.shrink(
                              key: ValueKey('collection_actions_empty'),
                            )
                          : Column(
                              key: const ValueKey('collection_actions_ready'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(height: 16),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 360,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: TactileScaleTap(
                                          pressedScale: 0.94,
                                          child: Tooltip(
                                            message: 'すべて再生',
                                            child: FilledButton.icon(
                                              style: FilledButton.styleFrom(
                                                backgroundColor: Colors.white
                                                    .withValues(alpha: 0.14),
                                                foregroundColor: Colors.white,
                                                shape: const StadiumBorder(),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 12,
                                                    ),
                                              ),
                                              onPressed: () =>
                                                  _playAll(playable),
                                              icon: const Icon(
                                                Icons.play_arrow_rounded,
                                                size: 22,
                                                color: Color(0xFFFF2D55),
                                              ),
                                              label: const Text(
                                                '再生',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: TactileScaleTap(
                                          pressedScale: 0.94,
                                          child: Tooltip(
                                            message: 'シャッフル再生',
                                            child: FilledButton.icon(
                                              style: FilledButton.styleFrom(
                                                backgroundColor: Colors.white
                                                    .withValues(alpha: 0.14),
                                                foregroundColor: Colors.white,
                                                shape: const StadiumBorder(),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 12,
                                                    ),
                                              ),
                                              onPressed: () => _playAll(
                                                playable,
                                                shuffle: true,
                                              ),
                                              icon: const Icon(
                                                Icons.shuffle_rounded,
                                                size: 20,
                                                color: Color(0xFFFF2D55),
                                              ),
                                              label: const Text(
                                                'シャッフル',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      TactileScaleTap(
                                        pressedScale: 0.92,
                                        child: Tooltip(
                                          message: allDownloaded
                                              ? 'すべてダウンロード済み'
                                              : anyDownloading
                                              ? 'ダウンロード中...'
                                              : 'すべてダウンロード',
                                          child: SizedBox(
                                            width: 44,
                                            height: 44,
                                            child: FilledButton(
                                              key: const Key(
                                                'collection_download_all_btn',
                                              ),
                                              style: FilledButton.styleFrom(
                                                backgroundColor: Colors.white
                                                    .withValues(alpha: 0.14),
                                                foregroundColor: Colors.white,
                                                padding: EdgeInsets.zero,
                                                shape: const CircleBorder(),
                                              ),
                                              onPressed: allDownloaded
                                                  ? null
                                                  : () async {
                                                      final messenger =
                                                          ScaffoldMessenger.maybeOf(
                                                            context,
                                                          );
                                                      final added = await ref
                                                          .read(
                                                            downloadControllerProvider
                                                                .notifier,
                                                          )
                                                          .downloadTracks(
                                                            playable,
                                                          );
                                                      if (added > 0) {
                                                        messenger?.showSnackBar(
                                                          SnackBar(
                                                            content: Text(
                                                              '$added 曲のダウンロードを開始しました',
                                                            ),
                                                          ),
                                                        );
                                                      }
                                                    },
                                              child: anyDownloading
                                                  ? const SizedBox(
                                                      width: 18,
                                                      height: 18,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color: Colors.white,
                                                          ),
                                                    )
                                                  : Icon(
                                                      allDownloaded
                                                          ? Icons
                                                                .download_done_rounded
                                                          : Icons
                                                                .download_rounded,
                                                      size: 20,
                                                      color: allDownloaded
                                                          ? const Color(
                                                              0xFF4ADE80,
                                                            )
                                                          : Colors.white,
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: Divider(height: 1)),
          if (_isLoading || _errorMessage != null || _tracks.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: SmoothContentSwitcher(
                child: _isLoading
                    ? const Center(
                        key: ValueKey('collection_loading'),
                        child: CircularProgressIndicator(),
                      )
                    : _errorMessage != null
                    ? Center(
                        key: const ValueKey('collection_error'),
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_errorMessage!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              IconButton.filledTonal(
                                tooltip: '再試行',
                                onPressed: _load,
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
                          ),
                        ),
                      )
                    : const Center(
                        key: ValueKey('collection_empty'),
                        child: Text('楽曲が見つかりませんでした'),
                      ),
              ),
            )
          else if (playable.isEmpty && _tracks.any((t) => t.isCollection))
            SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, bottomInset),
              sliver: SliverToBoxAdapter(
                child: Wrap(
                  key: const Key('collection_card_grid'),
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 12,
                  children: [
                    for (final item in _tracks)
                      YtmShelfCard(
                        item: item,
                        queueContext: const [],
                        openPlayerOnPlay: true,
                      ),
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(0, 6, 0, bottomInset),
              sliver: SliverList.builder(
                itemCount: _tracks.length,
                itemBuilder: (context, index) {
                  final track = _tracks[index];
                  return StaggeredFadeSlide(
                    index: index.clamp(0, 6),
                    beginOffset: const Offset(0, 0.04),
                    child: YtmTrackTile(track: track, queueContext: playable),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  /// 見出しの副題・アーティスト（押すとアーティスト画面）・曲数と時間。
  List<Widget> _buildHeaderMeta(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Colors.white.withValues(alpha: 0.68));
    final artists = [
      for (final a in _header.artists)
        if (a.hasPage) a,
    ];
    final subtitle = artists.isEmpty
        ? (widget.args.subtitle?.trim().isNotEmpty ?? false
              ? widget.args.subtitle!.trim()
              : _header.subtitle)
        : _header.subtitle;
    final count = _itemCountLabel();
    return [
      if (artists.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (var i = 0; i < artists.length; i++) ...[
              if (i > 0) Text('、', style: muted),
              InkWell(
                key: Key('collection_header_artist_$i'),
                borderRadius: BorderRadius.circular(6),
                onTap: () => unawaited(
                  showYtmArtist(
                    context,
                    browseId: artists[i].browseId!,
                    name: artists[i].name,
                  ),
                ),
                child: Text(
                  artists[i].name,
                  style: muted?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
      if (subtitle != null && subtitle.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: muted,
        ),
      ],
      if (count != null) ...[
        const SizedBox(height: 4),
        Text(
          count,
          key: const Key('collection_item_count'),
          textAlign: TextAlign.center,
          style: muted?.copyWith(fontSize: 13),
        ),
      ],
    ];
  }

  /// 「N 曲 ・ X 分」。公式の値があればそれを使い、無ければ数えて出す。
  String? _itemCountLabel() {
    final official = _header.secondSubtitle;
    if (official != null && official.isNotEmpty) return official;
    final playable = [
      for (final t in _tracks)
        if (t.isPlayable) t,
    ];
    if (playable.isEmpty) return null;
    final totalSeconds = playable.fold<int>(
      0,
      (sum, t) => sum + (t.durationSeconds ?? 0),
    );
    final countText = '${playable.length}${_isComplete ? '' : '+'} 曲';
    if (totalSeconds <= 0) return countText;
    final totalMinutes = (totalSeconds + 30) ~/ 60;
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    final timeText = hours > 0 ? '$hours 時間 $minutes 分' : '$minutes 分';
    return '$countText ・ $timeText';
  }

  Widget _buildHeaderArtwork(String? artworkUrl) {
    final art = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: AppMotion.standard,
        child: YtmArtwork(
          key: ValueKey<String>(artworkUrl ?? 'fallback'),
          artworkUrl: artworkUrl,
          size: 164,
          borderRadius: BorderRadius.circular(14),
          fallbackIcon: Icons.album_rounded,
        ),
      ),
    );
    final heroTag = widget.args.heroTag;
    return KeyedSubtree(
      key: _headerArtworkKey,
      child: heroTag == null ? art : Hero(tag: heroTag, child: art),
    );
  }
}
