import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_motion.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_shelf_section.dart';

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

/// アーティスト画面（見出し＋公式が返す棚をそのまま表示）。
class YtmArtistScreen extends ConsumerStatefulWidget {
  const YtmArtistScreen({super.key, required this.args});

  final YtmArtistRouteArgs args;

  @override
  ConsumerState<YtmArtistScreen> createState() => _YtmArtistScreenState();
}

class _YtmArtistScreenState extends ConsumerState<YtmArtistScreen> {
  final ScrollController _scrollController = ScrollController();
  YtmArtistPage? _page;
  bool _isLoading = true;
  bool _hasError = false;
  bool _startingPlayback = false;
  bool _showAppBarTitle = false;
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
    final show = _scrollController.hasClients && _scrollController.offset > 190;
    if (show != _showAppBarTitle) setState(() => _showAppBarTitle = show);
  }

  Future<void> _load() async {
    _cancelToken?.cancel('reload');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _hasError = false;
    });
    try {
      final page = await ref
          .read(ytmInnerTubeClientProvider)
          .fetchArtist(widget.args.browseId, cancelToken: token);
      if (!mounted || token.isCancelled) return;
      setState(() {
        _page = page;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      DeviceLog.write('artist', 'load failed kind=${e.runtimeType}');
      setState(() {
        _isLoading = false;
        _hasError = true;
      });
    }
  }

  /// シャッフル・ラジオ: 公式のエンドポイントでキューを作って再生する。
  Future<void> _playTarget(YtmWatchTarget target) async {
    if (_startingPlayback) return;
    setState(() => _startingPlayback = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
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
        messenger?.showSnackBar(
          const SnackBar(content: Text('再生できる曲が見つかりませんでした')),
        );
        return;
      }
      unawaited(ref.read(playerControllerProvider.notifier).playQueue(queue));
      ref.read(playerOverlayControllerProvider).expand(showLyrics: false);
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      DeviceLog.write('artist', 'play failed kind=${e.runtimeType}');
      messenger?.showSnackBar(const SnackBar(content: Text('再生を開始できませんでした')));
    } finally {
      if (mounted) setState(() => _startingPlayback = false);
    }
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
    final page = _page;
    final name = (page?.name.isNotEmpty ?? false)
        ? page!.name
        : widget.args.name;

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
          child: Text(name),
        ),
      ),
      body: ListView(
        key: const Key('artist_screen_list'),
        controller: _scrollController,
        padding: EdgeInsets.only(bottom: bottomInset),
        children: [
          _buildHeader(context, name, page),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_hasError || page == null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Text('アーティスト情報を読み込めませんでした'),
                  const SizedBox(height: 12),
                  IconButton.filledTonal(
                    key: const Key('artist_retry_btn'),
                    tooltip: '再試行',
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            )
          else ...[
            for (final shelf in page.shelves)
              YtmShelfSection(
                shelf: shelf,
                layout: shelf.isTrackList
                    ? YtmShelfLayout.list
                    : YtmShelfLayout.carousel,
              ),
            if (page.description?.isNotEmpty ?? false)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  page.description!,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: Colors.white.withValues(alpha: 0.7)),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, String name, YtmArtistPage? page) {
    final artwork = page?.artworkUrl ?? widget.args.artworkUrl;
    final shuffle = page?.shuffle;
    final radio = page?.radio;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        children: [
          YtmArtwork(
            artworkUrl: artwork,
            size: 164,
            borderRadius: BorderRadius.circular(82),
            fallbackIcon: Icons.person_rounded,
          ),
          const SizedBox(height: 16),
          Text(
            name,
            key: const Key('artist_name'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w800, color: Colors.white),
          ),
          if (shuffle != null || radio != null) ...[
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Row(
                children: [
                  if (shuffle != null)
                    Expanded(
                      child: _actionButton(
                        key: const Key('artist_shuffle_btn'),
                        icon: Icons.shuffle_rounded,
                        label: 'シャッフル',
                        onPressed: () => _playTarget(shuffle),
                      ),
                    ),
                  if (shuffle != null && radio != null)
                    const SizedBox(width: 12),
                  if (radio != null)
                    Expanded(
                      child: _actionButton(
                        key: const Key('artist_radio_btn'),
                        icon: Icons.sensors_rounded,
                        label: 'ラジオ',
                        onPressed: () => _playTarget(radio),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _actionButton({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return TactileScaleTap(
      pressedScale: 0.94,
      child: FilledButton.icon(
        key: key,
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white.withValues(alpha: 0.14),
          foregroundColor: Colors.white,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        onPressed: _startingPlayback ? null : onPressed,
        icon: Icon(icon, size: 20, color: const Color(0xFFFF2D55)),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}
