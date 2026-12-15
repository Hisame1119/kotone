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
import '../../../../core/diagnostics/device_log.dart';
import '../../data/ytm_playlist_api.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_playlist_actions.dart';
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
  bool _isTruncated = false;

  /// 並べ替えモード（自分のプレイリストのみ）。
  bool _editMode = false;

  /// 編集の操作を送っている間（操作は 1 つずつ順に送る）。
  bool _mutating = false;

  /// 曲を削除した後は公式の見出しの曲数が古いので、数えて出す。
  bool _locallyModified = false;

  /// 自分のプレイリストへのおすすめ（本家の Suggestions）。
  List<YtmTrack> _suggestions = const [];
  String? _suggestionReload;
  bool _loadingSuggestions = false;
  bool _suggestionsRequested = false;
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
    // cancel() の時点で古い購読の通知は止まる。完了を待つと、終わった
    // 購読では返りが遅れることがあるため待たない。
    unawaited(previous?.cancel());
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
              _locallyModified = false;
              _isComplete = page.isComplete;
              _isTruncated = page.isTruncated;
              _isLoading = false;
              // 取り直した一覧に入った曲はおすすめから外す。
              final inPlaylist = {for (final t in page.items) t.videoId};
              _suggestions = [
                for (final t in _suggestions)
                  if (!inPlaylist.contains(t.videoId)) t,
              ];
            });
            if (page.isComplete) _maybeLoadSuggestions();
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
            _maybeLoadSuggestions();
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
                  if (_isEditablePlaylist) _buildEditBar(context),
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
          // 取り直す間は今の一覧を残す。空の自分のプレイリストはおすすめを出す。
          if ((_isLoading && _tracks.isEmpty) ||
              _errorMessage != null ||
              (_tracks.isEmpty && !_isEditablePlaylist))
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
          else if (_editMode)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(0, 6, 0, bottomInset),
              sliver: SliverReorderableList(
                itemCount: _tracks.length,
                onReorderItem: _onReorder,
                itemBuilder: (context, index) {
                  final track = _tracks[index];
                  return Material(
                    key: ValueKey<String>(
                      'reorder_${track.setVideoId ?? '${track.videoId}_$index'}',
                    ),
                    color: Colors.transparent,
                    child: YtmTrackTile(
                      track: track,
                      queueContext: playable,
                      trailingWidget: ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Icon(
                            Icons.drag_handle_rounded,
                            key: Key('reorder_handle_$index'),
                            color: Colors.white.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                0,
                6,
                0,
                _isEditablePlaylist ? 0 : bottomInset,
              ),
              sliver: SliverList.builder(
                itemCount: _tracks.length,
                itemBuilder: (context, index) {
                  final track = _tracks[index];
                  final canRemove =
                      _canModify &&
                      track.setVideoId != null &&
                      track.videoId.isNotEmpty;
                  return StaggeredFadeSlide(
                    index: index.clamp(0, 6),
                    beginOffset: const Offset(0, 0.04),
                    child: YtmTrackTile(
                      track: track,
                      queueContext: playable,
                      onRemoveFromPlaylist: canRemove
                          ? () => unawaited(_removeTrack(track.setVideoId!))
                          : null,
                    ),
                  );
                },
              ),
            ),
          if (_isEditablePlaylist &&
              !_editMode &&
              !(_isLoading && _tracks.isEmpty) &&
              _errorMessage == null)
            SliverPadding(
              padding: EdgeInsets.only(bottom: bottomInset),
              sliver: SliverToBoxAdapter(child: _buildSuggestions(context)),
            ),
        ],
      ),
    );
  }

  Widget _buildSuggestions(BuildContext context) {
    final canAdd = _canModify;
    return Column(
      key: const Key('playlist_suggestions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 8, 4),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'おすすめ',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              IconButton(
                key: const Key('playlist_suggestions_refresh'),
                tooltip: '別のおすすめ',
                onPressed: _loadingSuggestions || _suggestionReload == null
                    ? null
                    : () => unawaited(_loadSuggestions(refresh: true)),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        if (_loadingSuggestions)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_suggestions.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Text(
              'おすすめはありません',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
            ),
          )
        else
          for (var i = 0; i < _suggestions.length; i++)
            YtmTrackTile(
              key: ValueKey<String>('suggestion_${_suggestions[i].videoId}'),
              track: _suggestions[i],
              queueContext: _suggestions,
              trailingWidget: IconButton(
                key: Key('suggestion_add_$i'),
                tooltip: 'プレイリストに追加',
                onPressed: canAdd
                    ? () => unawaited(_addSuggestion(_suggestions[i]))
                    : null,
                icon: const Icon(Icons.playlist_add_rounded),
              ),
            ),
      ],
    );
  }

  /// 操作の処理の中での、自分のプレイリストかどうか（依存を登録しない）。
  bool get _isEditableNow =>
      canEditYtmPlaylistsNow(ref) &&
      (_header.isEditable ||
          (_header.title == null &&
              ref.read(ytmCreatedPlaylistsProvider).contains(_playlistId)));

  void _maybeLoadSuggestions() {
    if (_suggestionsRequested || !mounted || !_isEditableNow) return;
    _suggestionsRequested = true;
    unawaited(_loadSuggestions());
  }

  Future<void> _loadSuggestions({bool refresh = false}) async {
    final api = ref.read(ytmPlaylistApiProvider);
    if (api == null) return;
    setState(() => _loadingSuggestions = true);
    try {
      final result = await api.fetchPlaylistSuggestions(
        _playlistId,
        reloadToken: refresh ? _suggestionReload : null,
      );
      if (!mounted) return;
      final inPlaylist = {for (final t in _tracks) t.videoId};
      setState(() {
        _suggestions = [
          for (final t in result.tracks)
            if (!inPlaylist.contains(t.videoId)) t,
        ];
        _suggestionReload = result.reloadToken ?? _suggestionReload;
      });
    } catch (e) {
      DeviceLog.write('playlist', 'suggestions failed kind=${e.runtimeType}');
    } finally {
      if (mounted) setState(() => _loadingSuggestions = false);
    }
  }

  /// 重複の判定に使う曲（読み終えて打ち切っていない時だけ。それ以外は null で
  /// プレイリストの中身を読み直す）。
  Set<String>? _knownVideoIds() => _isComplete && !_isTruncated
      ? {for (final t in _tracks) t.videoId}
      : null;

  Future<void> _addSuggestion(YtmTrack track) async {
    final api = ref.read(ytmPlaylistApiProvider);
    if (api == null || !_canModifyNow) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final index = _suggestions.indexOf(track);
    setState(() {
      _mutating = true;
      _suggestions = [..._suggestions]..remove(track);
    });
    var needsReload = false;
    final outcome = await addTrackToYtmPlaylist(
      context,
      container: container,
      api: api,
      playlistId: _playlistId,
      playlistTitle: _header.title ?? widget.args.title,
      track: track,
      knownVideoIds: _knownVideoIds(),
      showSuccessToast: false,
      onAdded: (setVideoId) {
        if (!mounted) return;
        if (setVideoId == null) {
          needsReload = true;
          return;
        }
        setState(() {
          _tracks = [..._tracks, track.copyWith(setVideoId: setVideoId)];
          _locallyModified = true;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _mutating = false;
      if (outcome != YtmPlaylistAddOutcome.added) {
        // 追加しなかった・失敗した時は、おすすめの元の位置へ戻す。
        final list = [..._suggestions];
        list.insert(index.clamp(0, list.length), track);
        _suggestions = list;
      }
    });
    if (needsReload) unawaited(_load());
  }

  /// 「曲を追加」: 検索して、このプレイリストへ続けて追加する。
  Future<void> _openAddSongSheet() async {
    final api = ref.read(ytmPlaylistApiProvider);
    if (api == null || !_canModifyNow) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final known = _knownVideoIds();
    var added = 0;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _AddSongSheet(
        onAdd: (sheetCtx, track) async {
          final outcome = await addTrackToYtmPlaylist(
            sheetCtx,
            container: container,
            api: api,
            playlistId: _playlistId,
            playlistTitle: _header.title ?? widget.args.title,
            track: track,
            knownVideoIds: known,
            onAdded: (_) {
              added++;
              known?.add(track.videoId);
            },
          );
          return outcome == YtmPlaylistAddOutcome.added;
        },
      ),
    );
    if (added > 0 && mounted) unawaited(_load());
  }

  /// 自分のプレイリスト（編集できる見出し）で、ログイン中か。
  bool get _isEditablePlaylist =>
      canEditYtmPlaylists(ref) &&
      (_header.isEditable ||
          // 空のプレイリストは公式が見出しを返さない。作った直後だけ編集できる。
          (_header.title == null &&
              ref.watch(ytmCreatedPlaylistsProvider).contains(_playlistId)));

  /// 削除・並べ替えができるか（続きを読み終え、打ち切っておらず、送信中でない）。
  bool get _canModify =>
      _isEditablePlaylist &&
      _isComplete &&
      !_isTruncated &&
      !_mutating &&
      !_isLoading;

  /// 操作の処理の中での判定（依存を登録しない）。
  bool get _canModifyNow =>
      canEditYtmPlaylistsNow(ref) &&
      (_header.isEditable ||
          (_header.title == null &&
              ref.read(ytmCreatedPlaylistsProvider).contains(_playlistId))) &&
      _isComplete &&
      !_isTruncated &&
      !_mutating &&
      !_isLoading;

  String get _playlistId => bareYtmPlaylistId(widget.args.browseId);

  Widget _buildEditBar(BuildContext context) {
    final reorderable =
        _canModify && _tracks.every((t) => t.setVideoId != null);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton.icon(
            key: const Key('collection_add_song'),
            onPressed: _canModify && !_editMode
                ? () => unawaited(_openAddSongSheet())
                : null,
            icon: const Icon(Icons.add_rounded),
            label: const Text('曲を追加'),
          ),
          TextButton.icon(
            key: const Key('collection_edit_toggle'),
            onPressed: _editMode || reorderable
                ? () => setState(() => _editMode = !_editMode)
                : null,
            icon: Icon(_editMode ? Icons.check_rounded : Icons.reorder_rounded),
            label: Text(_editMode ? '完了' : '並べ替え'),
          ),
          PopupMenuButton<String>(
            key: const Key('collection_playlist_menu'),
            useRootNavigator: true,
            tooltip: 'プレイリストのメニュー',
            enabled: !_mutating,
            onSelected: (value) => unawaited(_onPlaylistMenu(value)),
            itemBuilder: (_) => const [
              PopupMenuItem(
                key: Key('collection_edit_details'),
                value: 'edit',
                child: Text('名前・説明・公開設定を編集'),
              ),
              PopupMenuItem(
                key: Key('collection_delete_playlist'),
                value: 'delete',
                child: Text('プレイリストを削除'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _onPlaylistMenu(String value) async {
    if (value == 'edit') {
      final changed = await editYtmPlaylistDetails(
        context,
        ref,
        playlistId: _playlistId,
        header: _header,
        fallbackTitle: widget.args.title,
      );
      if (changed && mounted) unawaited(_load());
      return;
    }
    if (value == 'delete') {
      final deleted = await deleteYtmPlaylist(
        context,
        ref,
        playlistId: _playlistId,
        title: _header.title ?? widget.args.title,
      );
      if (deleted && mounted) Navigator.of(context).maybePop();
    }
  }

  /// 操作を 1 つ送る。画面は先に更新済みで、失敗したら取り直して戻す。
  Future<void> _mutate(
    String failureMessage,
    Future<void> Function(YtmPlaylistApi api) send,
  ) async {
    final api = ref.read(ytmPlaylistApiProvider);
    if (api == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _mutating = true);
    try {
      await send(api);
    } catch (e) {
      DeviceLog.write('playlist', 'mutate failed kind=${e.runtimeType}');
      messenger?.showSnackBar(SnackBar(content: Text(failureMessage)));
      if (mounted) {
        setState(() => _editMode = false);
        unawaited(_load());
      }
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _removeTrack(String setVideoId) async {
    // メニューを開いている間に一覧が変わっても別の曲を消さないよう、
    // 実行する時に行 ID で探す。
    final index = _tracks.indexWhere((t) => t.setVideoId == setVideoId);
    if (!_canModifyNow || index < 0) return;
    final track = _tracks[index];
    setState(() {
      _tracks = [..._tracks]..removeAt(index);
      _locallyModified = true;
    });
    await _mutate(
      '曲を削除できませんでした',
      (api) => api.removeFromPlaylist(
        _playlistId,
        videoId: track.videoId,
        setVideoId: setVideoId,
      ),
    );
  }

  void _onReorder(int oldIndex, int newIndex) {
    // onReorderItem は取り除いた後の位置を渡す。
    if (!_canModifyNow || newIndex == oldIndex) return;
    final updated = [..._tracks];
    final moved = updated.removeAt(oldIndex);
    updated.insert(newIndex, moved);
    final successor = newIndex + 1 < updated.length
        ? updated[newIndex + 1].setVideoId
        : null;
    setState(() => _tracks = updated);
    unawaited(
      _mutate(
        '並べ替えを保存できませんでした',
        (api) => api.movePlaylistItem(
          _playlistId,
          setVideoId: moved.setVideoId!,
          beforeSetVideoId: successor,
        ),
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
    if (!_locallyModified && official != null && official.isNotEmpty) {
      return official;
    }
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

/// 「曲を追加」の検索シート。結果の＋でプレイリストへ続けて追加する。
class _AddSongSheet extends ConsumerStatefulWidget {
  const _AddSongSheet({required this.onAdd});

  /// 追加できたら true。
  final Future<bool> Function(BuildContext context, YtmTrack track) onAdd;

  @override
  ConsumerState<_AddSongSheet> createState() => _AddSongSheetState();
}

class _AddSongSheetState extends ConsumerState<_AddSongSheet> {
  final TextEditingController _query = TextEditingController();
  List<YtmTrack> _results = const [];
  final Set<String> _added = {};
  bool _searching = false;
  bool _adding = false;
  int _searchGeneration = 0;

  /// シートの中の ScaffoldMessenger に届く context（通知をシートに出す）。
  BuildContext? _innerContext;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    final generation = ++_searchGeneration;
    setState(() => _searching = true);
    try {
      final results = await ref
          .read(ytmInnerTubeClientProvider)
          .search(q, filter: YtmSearchFilter.songs);
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _results = [
          for (final t in results)
            if (t.isPlayable) t,
        ];
      });
    } catch (e) {
      DeviceLog.write('playlist', 'add search failed kind=${e.runtimeType}');
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _add(YtmTrack track) async {
    if (_adding) return;
    setState(() => _adding = true);
    var ok = false;
    try {
      ok = await widget.onAdd(_innerContext ?? context, track);
    } finally {
      if (mounted) {
        setState(() {
          _adding = false;
          if (ok) _added.add(track.videoId);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.85;
    // シートの中の通知がシートの下に隠れないよう、シート自身に出す。
    return SizedBox(
      height: height,
      child: ScaffoldMessenger(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Builder(
            builder: (inner) {
              _innerContext = inner;
              return _buildBody(inner, height);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, double height) {
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const Key('add_song_search_field'),
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '曲を検索して追加',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    key: const Key('add_song_search_btn'),
                    tooltip: '検索',
                    onPressed: () => unawaited(_search()),
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                ),
                onSubmitted: (_) => unawaited(_search()),
              ),
            ),
            Expanded(
              child: _searching
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (context, i) {
                        final track = _results[i];
                        final done = _added.contains(track.videoId);
                        return YtmTrackTile(
                          track: track,
                          queueContext: _results,
                          trailingWidget: IconButton(
                            key: Key('add_song_result_$i'),
                            tooltip: done ? '追加済み' : 'プレイリストに追加',
                            onPressed: _adding ? null : () => _add(track),
                            icon: Icon(
                              done
                                  ? Icons.check_rounded
                                  : Icons.playlist_add_rounded,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
