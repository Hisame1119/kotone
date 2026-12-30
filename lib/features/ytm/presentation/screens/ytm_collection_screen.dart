import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/history_removed_ids_provider.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../domain/ytm_models.dart';
import '../providers/quick_access_hidden_provider.dart';
import '../providers/ytm_providers.dart';
import '../widgets/ytm_artwork.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../data/ytm_playlist_api.dart';
import '../../data/ytm_podcast_parser.dart';
import '../widgets/downloaded_mark.dart';
import '../widgets/library_collection_menu.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_menu_origin.dart';
import '../widgets/ytm_playlist_actions.dart';
import '../widgets/ytm_shelf_section.dart';
import '../widgets/ytm_track_tile.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';

/// `/browse` コレクション詳細画面のルート引数。
class YtmCollectionRouteArgs {
  const YtmCollectionRouteArgs({
    required this.title,
    required this.browseId,
    this.browseParams,
    this.artworkUrl,
    this.subtitle,
    this.downloadedCollectionId,
    this.downloadedTrackIds,
    this.downloadedGroupKind,
    this.isPlaylist = true,
    this.openEditOnLoad = false,
  });

  final String title;

  /// 本家の browseId（保存した自動のまとまりは空）。
  final String browseId;
  final String? browseParams;
  final String? artworkUrl;
  final String? subtitle;

  /// 保存の記録の ID。あれば、保存した全曲の情報から開く（未保存の曲は灰色）。
  final String? downloadedCollectionId;

  /// 記録の無い自動のまとまり（「ダウンロードした曲」など）の保存済みの曲。
  final List<String>? downloadedTrackIds;

  /// ダウンロードページのグループ種別。ヘッダー画像と…メニューの
  /// 出し分け（最近再生は一括削除なし等）に使う。
  final DownloadedCollectionGroupKind? downloadedGroupKind;

  /// 保存したまとまりの種類（オンラインで開くときの見た目に使う）。
  final bool isPlaylist;

  /// 読み込みが終わったら「名前・説明・公開設定を編集」を出す。
  final bool openEditOnLoad;

  /// 保存したまとまりとして開くか。
  bool get isDownloadedView =>
      downloadedCollectionId != null || downloadedTrackIds != null;
}

/// アルバム・プレイリストの収録曲一覧画面。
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
  Object? _errorMessage;
  StreamSubscription<YtmCollectionPage>? _tracksSub;
  CancelToken? _tracksCancelToken;
  int _loadGeneration = 0;

  /// 「読み込み後に編集を出す」を処理したか。
  bool _editPromptHandled = false;

  /// 保存したまとまりとして開いたときの、取っておいた画像。
  String? _offlineArtworkUrl;
  ProviderSubscription<bool>? _downloadsLoadedSub;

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
    if (widget.args.isDownloadedView) {
      _initDownloadedView();
    } else {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _downloadsLoadedSub?.close();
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
            if (page.isComplete) {
              _maybeLoadSuggestions();
              _maybeOpenEdit();
            }
          },
          onError: (Object e) {
            if (!mounted || cancelToken.isCancelled) return;
            setState(() {
              _isLoading = false;
              if (_tracks.isEmpty) {
                _errorMessage = e;
              }
            });
            if (_tracks.isEmpty) _maybeOpenEdit(failed: true);
          },
          onDone: () {
            if (!mounted) return;
            setState(() {
              _isLoading = false;
              _isComplete = true;
            });
            _maybeLoadSuggestions();
            _maybeOpenEdit();
          },
        );
  }

  // ---- 保存したまとまりとして開く ----

  /// 保存の記録の読み込みを待ってから、記録で表示する。
  void _initDownloadedView() {
    _locallyModified = true;
    if (ref.read(downloadControllerProvider).isLoaded) {
      _showFromRecord(startBackground: true, inInit: true);
      return;
    }
    _downloadsLoadedSub = ref.listenManual<bool>(
      downloadControllerProvider.select((s) => s.isLoaded),
      (_, loaded) {
        if (!loaded || !mounted) return;
        _downloadsLoadedSub?.close();
        _downloadsLoadedSub = null;
        _showFromRecord(startBackground: true);
      },
    );
  }

  DownloadedCollectionRecord? get _record {
    final id = widget.args.downloadedCollectionId;
    if (id == null) return null;
    return ref.read(downloadControllerProvider).collections[id];
  }

  /// 本家に無い自動のまとまり（保存済みの曲だけを並べる）か。
  bool get _isSavedOnlyView =>
      widget.args.downloadedTrackIds != null ||
      (widget.args.downloadedCollectionId != null &&
          (_record?.browseId.isEmpty ?? widget.args.browseId.isEmpty));

  /// 最新の記録から一覧を作り直す。
  void _showFromRecord({bool startBackground = false, bool inInit = false}) {
    final dl = ref.read(downloadControllerProvider);
    final rec = _record;
    final List<YtmTrack> tracks;
    if (rec != null) {
      tracks = rec.tracks.isNotEmpty
          ? rec.tracks
          : [
              for (final id in rec.trackIds)
                if (dl.items[id] != null) dl.items[id]!.track,
            ];
    } else {
      tracks = [
        for (final id in widget.args.downloadedTrackIds ?? const <String>[])
          if (dl.items[id] != null) dl.items[id]!.track,
      ];
    }
    void apply() {
      _tracks = tracks;
      _offlineArtworkUrl = rec == null
          ? widget.args.downloadedGroupKind?.artworkAsset
          : dl.collectionArtworkUrlFor(
              rec.id,
              groupKind: widget.args.downloadedGroupKind,
            );
      _isComplete = true;
      _isTruncated = false;
      _isLoading = false;
      _errorMessage = null;
    }

    if (inInit) {
      apply();
    } else if (mounted) {
      setState(apply);
    }
    if (startBackground && rec != null && rec.browseId.isNotEmpty) {
      _startBackgroundRefresh(rec);
    }
  }

  /// 裏で本家の一覧を読み、打ち切りなしで読み終えたら記録を更新する。
  /// 記録の更新が成功したときだけ表示を置き換え、拒否されたら最新の記録で
  /// 作り直す。失敗・打ち切りのときは記録の一覧のまま。
  void _startBackgroundRefresh(DownloadedCollectionRecord rec) {
    final baseRevision = rec.revision;
    final cancelToken = CancelToken();
    _tracksCancelToken = cancelToken;
    YtmCollectionPage? last;
    var failed = false;
    _tracksSub = ref
        .read(ytmInnerTubeClientProvider)
        .watchBrowseCollection(rec.browseId, cancelToken: cancelToken)
        .listen(
          (page) => last = page,
          onError: (Object e) {
            failed = true;
            DeviceLog.write(
              'downloads',
              'background refresh failed kind=${e.runtimeType}',
            );
          },
          onDone: () async {
            final page = last;
            if (!mounted || cancelToken.isCancelled || failed) return;
            if (page == null || page.isTruncated) return;
            final updated = await ref
                .read(downloadControllerProvider.notifier)
                .updateCollectionTracks(
                  rec.id,
                  page.items,
                  baseRevision: baseRevision,
                );
            if (!mounted) return;
            if (updated != null) {
              setState(() {
                _tracks = updated.tracks;
                _header = page.header;
              });
            } else {
              _showFromRecord();
            }
          },
        );
  }

  AppMessagePresenter _messagePresenter() => AppMessagePresenter.of(
    context,
    margin:
        AppMessageInsets.readMarginOf(context) ??
        appSubRouteMessageMargin(
          miniPlayerCount: ref.read(miniPlayerCountProvider),
        ),
  );

  /// 「読み込み後に編集を出す」で開いたときの処理。
  void _maybeOpenEdit({bool failed = false}) {
    if (!widget.args.openEditOnLoad || _editPromptHandled || !mounted) return;
    _editPromptHandled = true;
    final presenter = _messagePresenter();
    if (failed) {
      presenter.show(
        context.l10n.collectionPlaylistLoadFailedEdit,
        severity: AppMessageSeverity.error,
      );
      return;
    }
    if (!_isEditableNow) {
      presenter.show(
        context.l10n.collectionOwnPlaylistOnlyEdit,
        severity: AppMessageSeverity.warning,
      );
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final changed = await editYtmPlaylistDetails(
        context,
        ref,
        playlistId: _playlistId,
        header: _header,
        fallbackTitle: widget.args.title,
      );
      if (changed && mounted) unawaited(_load());
    });
  }

  /// 読み込みを終えた全曲を、手動のまとまりとして保存する。
  Future<void> _downloadAll(
    List<YtmTrack> playable, {
    required String title,
    required String? artworkUrl,
  }) async {
    final presenter = _messagePresenter();
    if (_isTruncated) {
      presenter.show(
        context.l10n.collectionSaveIncomplete,
        severity: AppMessageSeverity.warning,
      );
      return;
    }
    final isPlaylist =
        YtmItemType.fromBrowseId(widget.args.browseId) != YtmItemType.album;
    final artistNames = _header.artists.map((a) => a.name).join('、');
    final listingSubtitle = _listingSubtitle;
    final subtitle = listingSubtitle?.trim().isNotEmpty ?? false
        ? listingSubtitle
        : (artistNames.isNotEmpty ? artistNames : null);
    final added = await ref
        .read(downloadControllerProvider.notifier)
        .saveCollection(
          id: widget.args.browseId,
          title: title,
          isPlaylist: isPlaylist,
          subtitle: subtitle,
          artworkUrl: artworkUrl,
          tracks: playable,
        );
    if (!mounted) return;
    if (added > 0) {
      presenter.show(
        context.l10n.collectionDownloadStartedCount(added),
        severity: AppMessageSeverity.info,
      );
    }
  }

  void _playAll(List<YtmTrack> playable, {bool shuffle = false}) {
    if (playable.isEmpty) return;
    final rect = _measureHeaderArtworkRect();
    final queue = shuffle ? ([...playable]..shuffle()) : playable;
    ref
        .read(quickAccessHiddenProvider.notifier)
        .onCollectionPlayed(widget.args.browseId);
    unawaited(ref.read(playerControllerProvider.notifier).playQueue(queue));
    ref
        .read(playerOverlayControllerProvider)
        .expand(fromArtworkRect: rect, fromRadius: 14.0, showLyrics: false);
  }

  @override
  Widget build(BuildContext context) {
    final page = YtmPlaySourceScope(
      browseId: widget.args.browseId,
      child: _buildPage(context),
    );
    if (!_isRecentlyPlayedGroup) return page;
    return YtmHistoryScope(title: context.l10n.homeRecentlyPlayed, child: page);
  }

  /// The recently played downloads, which are a part of the play history.
  bool get _isRecentlyPlayedGroup =>
      widget.args.downloadedGroupKind ==
      DownloadedCollectionGroupKind.recentlyPlayed;

  Widget _buildPage(BuildContext context) {
    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: false,
          miniPlayerCount: miniPlayerCount,
        ) +
        MediaQuery.paddingOf(context).bottom;
    final isDownloadedView = widget.args.isDownloadedView;
    final hideExplicit = !isDownloadedView && ref.watch(hideExplicitProvider);
    // 保存したまとまりでは、未保存の曲を灰色にし、再生のボタンは保存済みの
    // 曲だけを使う。ダウンロード済み一覧は Explicit フィルタの対象外。
    final dlState = isDownloadedView
        ? ref.watch(downloadControllerProvider)
        : null;
    final removedIds = _isRecentlyPlayedGroup
        ? ref.watch(historyRemovedIdsProvider)
        : const <String>{};
    final baseTracks = dlState != null && _isSavedOnlyView
        ? [
            for (final t in _tracks)
              if (dlState.isDownloaded(t.videoId) &&
                  !removedIds.contains(t.videoId))
                t,
          ]
        : _tracks;
    final listedTracks = filterExplicitTracks(
      baseTracks,
      hideExplicit: hideExplicit,
    );
    final allPlayable = [
      for (final t in listedTracks)
        if (t.isPlayable) t,
    ];
    final playable = dlState == null
        ? allPlayable
        : [
            for (final t in allPlayable)
              if (dlState.isDownloaded(t.videoId)) t,
          ];
    // ダウンロードページの最近再生リストは、1 曲選んだら単曲再生にする
    final isRecentlyPlayedGroup = _isRecentlyPlayedGroup;
    final dlSummary = ref.watch(
      downloadControllerProvider.select(
        (s) => (
          allDownloaded:
              allPlayable.isNotEmpty &&
              allPlayable.every((t) => s.isDownloaded(t.videoId)),
          anyRunning: allPlayable.any((t) => s.isRunning(t.videoId)),
          anyDownloading: allPlayable.any((t) => s.isDownloading(t.videoId)),
        ),
      ),
    );
    final allDownloaded = dlSummary.allDownloaded;
    final anyRunning = dlSummary.anyRunning;
    final anyDownloading = dlSummary.anyDownloading;
    // 対象の記録は保存の記録の ID と browseId の両方で引く
    final targetRecord = ref.watch(
      downloadControllerProvider.select(
        (s) => s.collectionRecordFor(
          downloadedCollectionId: widget.args.downloadedCollectionId,
          browseId: widget.args.browseId,
        ),
      ),
    );
    final isCardGrid =
        playable.isEmpty && listedTracks.any((t) => t.isCollection);
    // 画像の取得が開いた後に終わっても出るよう、毎回最新の状態から引く
    final recordId = widget.args.downloadedCollectionId;
    // 3 リストは同梱アセット最優先で、行・グリッド・ヘッダー・メニューで
    // 同じ意匠にする（代表曲ジャケットへ戻らない）
    final headerArt =
        widget.args.downloadedGroupKind?.artworkAsset ??
        dlState?.collectionArtworkUrlFor(
          recordId,
          groupKind: widget.args.downloadedGroupKind,
          onlineArtworkUrl: _offlineArtworkUrl ?? widget.args.artworkUrl,
          memberArtworkUrls: [for (final tr in _tracks) tr.artworkUrl],
        ) ??
        _offlineArtworkUrl ??
        widget.args.artworkUrl ??
        _tracks.where((t) => t.artworkUrl != null).firstOrNull?.artworkUrl;

    final bgColor = Theme.of(context).scaffoldBackgroundColor;
    final surface = context.kotoneTheme;
    final topPadding = MediaQuery.paddingOf(context).top;
    final displayTitle = _header.title?.isNotEmpty ?? false
        ? _header.title!
        : widget.args.title;
    final reorderable =
        _canModify && _tracks.every((t) => t.setVideoId != null);

    return AppMessageInsets(
      margin:
          AppMessageInsets.maybeMarginOf(context) ??
          appSubRouteMessageMargin(miniPlayerCount: miniPlayerCount),
      child: Builder(
        builder: (context) => Scaffold(
          extendBodyBehindAppBar: !isCardGrid,
          appBar: AppBar(
            backgroundColor: (_showAppBarTitle || isCardGrid)
                ? bgColor.withValues(alpha: 0.92)
                : Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              tooltip: context.l10n.commonBack,
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const BackButtonIcon(),
            ),
            title: AnimatedOpacity(
              opacity: (_showAppBarTitle || isCardGrid) ? 1.0 : 0.0,
              duration: AppMotion.fast,
              curve: AppMotion.standard,
              child: Text(displayTitle),
            ),
            actions: [
              if (isDownloadedView && widget.args.browseId.isNotEmpty)
                IconButton(
                  key: const Key('collection_open_online'),
                  tooltip: widget.args.isPlaylist
                      ? context.l10n.collectionOpenOnlinePlaylist
                      : context.l10n.collectionOpenOnlineAlbum,
                  icon: const Icon(Icons.open_in_new_rounded),
                  onPressed: () => unawaited(
                    showYtmBrowseSheet(
                      context,
                      title: displayTitle,
                      browseId: widget.args.browseId,
                      artworkUrl: widget.args.artworkUrl,
                      subtitle: _listingSubtitle,
                      itemType: widget.args.isPlaylist
                          ? YtmItemType.playlist
                          : YtmItemType.album,
                    ),
                  ),
                ),
              IconButton(
                key: const Key('collection_playlist_menu'),
                tooltip: context.l10n.playerMoreActions,
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: _mutating
                    ? null
                    : () => unawaited(
                        showLibraryCollectionMenu(
                          context,
                          ref,
                          LibraryCollectionTarget(
                            // 最近再生・ミックス・ダウンロードした曲は自動の
                            // まとまりとして扱う（保存・アルバム集約は従来どおり）
                            kind:
                                widget.args.downloadedGroupKind ==
                                        DownloadedCollectionGroupKind
                                            .recentlyPlayed ||
                                    widget.args.downloadedGroupKind ==
                                        DownloadedCollectionGroupKind
                                            .downloadMix ||
                                    widget.args.downloadedGroupKind ==
                                        DownloadedCollectionGroupKind
                                            .downloadedSongs
                                ? LibraryCollectionKind.auto
                                : (widget.args.isPlaylist
                                      ? LibraryCollectionKind.playlist
                                      : LibraryCollectionKind.album),
                            title: displayTitle,
                            browseId: widget.args.browseId,
                            subtitle: _listingSubtitle,
                            artworkUrl: headerArt,
                            downloadedCollectionId:
                                widget.args.downloadedCollectionId,
                            localTrackIds: [
                              for (final t in playable) t.videoId,
                            ],
                            fromDownloads: isDownloadedView,
                            isSmart:
                                targetRecord?.isSmart ??
                                widget.args.downloadedGroupKind ==
                                    DownloadedCollectionGroupKind.downloadMix,
                            downloadedGroupKind:
                                widget.args.downloadedGroupKind,
                            isCollectionHeaderMenu: true,
                            isOwnPlaylist: _isEditablePlaylist,
                            header: _header,
                            knownTracks: playable,
                            onPlaylistChanged: ({required deleted}) {
                              if (!mounted) return;
                              if (deleted) {
                                Navigator.of(context).maybePop();
                              } else {
                                unawaited(_load());
                              }
                            },
                          ),
                        ),
                      ),
              ),
            ],
          ),
          body: CustomScrollView(
            controller: _scrollController,
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isCardGrid)
                      SizedBox(
                        height: 260.0 + topPadding,
                        width: double.infinity,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            KeyedSubtree(
                              key: _headerArtworkKey,
                              child: _buildFullBleedArtwork(headerArt, bgColor),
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
                                        : bgColor.withValues(alpha: 0.50),
                                    Colors.transparent,
                                    bgColor.withValues(alpha: 0.78),
                                    bgColor,
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              left: 20,
                              right: 20,
                              bottom: 6,
                              child: Text(
                                displayTitle,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: surface.foreground,
                                      height: 1.15,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      SafeArea(
                        top: false,
                        bottom: false,
                        left: ref.watch(isTvModeProvider),
                        right: ref.watch(isTvModeProvider),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                          child: Text(
                            displayTitle,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: surface.foreground,
                                ),
                          ),
                        ),
                      ),
                    SafeArea(
                      top: false,
                      bottom: false,
                      left: ref.watch(isTvModeProvider),
                      right: ref.watch(isTvModeProvider),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(children: _buildHeaderMeta(context)),
                      ),
                    ),
                    SafeArea(
                      top: false,
                      bottom: false,
                      left: ref.watch(isTvModeProvider),
                      right: ref.watch(isTvModeProvider),
                      child: AnimatedSize(
                        duration: AppMotion.medium,
                        curve: AppMotion.standard,
                        alignment: Alignment.topCenter,
                        child: (playable.isEmpty && !_isEditablePlaylist)
                            ? const SizedBox(
                                key: ValueKey('collection_actions_empty'),
                                height: 12,
                              )
                            : Padding(
                                key: const ValueKey('collection_actions_ready'),
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  16,
                                  20,
                                  12,
                                ),
                                child: Row(
                                  children: [
                                    if (!isWebRuntime &&
                                        playable.isNotEmpty &&
                                        widget.args.downloadedGroupKind !=
                                            DownloadedCollectionGroupKind
                                                .recentlyPlayed &&
                                        (!isDownloadedView ||
                                            allDownloaded)) ...[
                                      TactileScaleTap(
                                        pressedScale: 0.92,
                                        child: Tooltip(
                                          message: allDownloaded
                                              ? targetRecord == null
                                                    ? context
                                                          .l10n
                                                          .downloadsAllDownloadedTooltip
                                                    : targetRecord.isSmart
                                                    ? context
                                                          .l10n
                                                          .downloadsSmartDownloadedTooltip
                                                    : context
                                                          .l10n
                                                          .downloadsManualDownloadedTooltip
                                              : anyDownloading
                                              ? context
                                                    .l10n
                                                    .collectionDownloading
                                              : context
                                                    .l10n
                                                    .collectionDownloadAll,
                                          child: SizedBox(
                                            width: 46,
                                            height: 46,
                                            child: FilledButton(
                                              key: const Key(
                                                'collection_download_all_btn',
                                              ),
                                              style: FilledButton.styleFrom(
                                                backgroundColor: surface.fill(
                                                  0.12,
                                                ),
                                                foregroundColor:
                                                    surface.foreground,
                                                padding: EdgeInsets.zero,
                                                shape: const CircleBorder(),
                                              ),
                                              // 全曲を読み終えるまで押せない
                                              onPressed:
                                                  allDownloaded || !_isComplete
                                                  ? null
                                                  : () => unawaited(
                                                      _downloadAll(
                                                        playable,
                                                        title: displayTitle,
                                                        artworkUrl: headerArt,
                                                      ),
                                                    ),
                                              child: anyRunning
                                                  ? SizedBox(
                                                      width: 18,
                                                      height: 18,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color: surface
                                                                .foreground,
                                                          ),
                                                    )
                                                  : anyDownloading
                                                  ? Icon(
                                                      Icons.schedule_rounded,
                                                      size: 21,
                                                      color: surface.foreground,
                                                    )
                                                  : allDownloaded
                                                  ? DownloadedMark.forRecord(
                                                      targetRecord,
                                                      size: 21,
                                                      color: surface.isDark
                                                          ? const Color(
                                                              0xFF4ADE80,
                                                            )
                                                          : const Color(
                                                              0xFF15803D,
                                                            ),
                                                    )
                                                  : Icon(
                                                      Icons.download_rounded,
                                                      size: 21,
                                                      color: surface.foreground,
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                    ],
                                    if (_isEditablePlaylist)
                                      TactileScaleTap(
                                        pressedScale: 0.92,
                                        child: Tooltip(
                                          message: _editMode
                                              ? context.l10n.commonDone
                                              : context.l10n.collectionReorder,
                                          child: SizedBox(
                                            width: 46,
                                            height: 46,
                                            child: FilledButton(
                                              key: const Key(
                                                'collection_edit_toggle',
                                              ),
                                              style: FilledButton.styleFrom(
                                                backgroundColor: _editMode
                                                    ? surface.foreground
                                                    : surface.fill(0.12),
                                                foregroundColor: _editMode
                                                    ? surface.scaffoldBg
                                                    : surface.foreground,
                                                padding: EdgeInsets.zero,
                                                shape: const CircleBorder(),
                                              ),
                                              onPressed:
                                                  _editMode || reorderable
                                                  ? () => setState(
                                                      () => _editMode =
                                                          !_editMode,
                                                    )
                                                  : null,
                                              child: Icon(
                                                _editMode
                                                    ? Icons.check_rounded
                                                    : Icons.edit_rounded,
                                                size: 20,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    const Spacer(),
                                    if (playable.isNotEmpty) ...[
                                      TactileScaleTap(
                                        pressedScale: 0.92,
                                        child: IconButton(
                                          tooltip: context.l10n.commonShuffle,
                                          onPressed: () =>
                                              _playAll(playable, shuffle: true),
                                          style: IconButton.styleFrom(
                                            backgroundColor: surface.fill(0.12),
                                            foregroundColor: surface.foreground,
                                            minimumSize: const Size(46, 46),
                                          ),
                                          icon: const Icon(
                                            Icons.shuffle_rounded,
                                            size: 22,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      TactileScaleTap(
                                        pressedScale: 0.92,
                                        child: IconButton(
                                          tooltip: context.l10n.commonPlayAll,
                                          onPressed: () => _playAll(playable),
                                          style: IconButton.styleFrom(
                                            backgroundColor: surface.foreground,
                                            foregroundColor: surface.scaffoldBg,
                                            minimumSize: const Size(54, 54),
                                          ),
                                          icon: const Icon(
                                            Icons.play_arrow_rounded,
                                            size: 30,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                      ),
                    ),
                    if (_isEditablePlaylist)
                      SafeArea(
                        top: false,
                        bottom: false,
                        left: ref.watch(isTvModeProvider),
                        right: ref.watch(isTvModeProvider),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: TextButton(
                            key: const Key('collection_add_song'),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 6,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              foregroundColor: surface.foreground,
                            ),
                            onPressed: _canModify && !_editMode
                                ? () => unawaited(_openAddSongSheet())
                                : null,
                            child: Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: surface.fill(0.10),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Icon(
                                    Icons.add_rounded,
                                    color: surface.foreground,
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Text(
                                  context.l10n.collectionAddSongs,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: surface.foreground,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SliverToBoxAdapter(child: Divider(height: 1)),
              // 取り直す間は今の一覧を残す。空の自分のプレイリストはおすすめを出す。
              if ((_isLoading && _tracks.isEmpty) ||
                  _errorMessage != null ||
                  (listedTracks.isEmpty && !_isEditablePlaylist))
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverFillRemaining(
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
                              child: AppErrorState(
                                message: context.l10n.collectionLoadFailed(
                                  localizeUserError(
                                    context.l10n,
                                    _errorMessage!,
                                  ),
                                ),
                                retryTooltip: context.l10n.commonRetry,
                                onRetry: _load,
                              ),
                            )
                          : Center(
                              key: const ValueKey('collection_empty'),
                              child: Text(context.l10n.collectionEmpty),
                            ),
                    ),
                  ),
                )
              else if (isCardGrid)
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverPadding(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, bottomInset),
                    sliver: SliverToBoxAdapter(
                      child: Wrap(
                        key: const Key('collection_card_grid'),
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 12,
                        children: [
                          for (final item in listedTracks)
                            YtmShelfCard(
                              item: item,
                              queueContext: const [],
                              openPlayerOnPlay: true,
                            ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (_editMode)
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverPadding(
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
                            // 編集中は長押しでメニューを開かない（並べ替えと競合させない）。
                            openMenuOnLongPress: false,
                            trailingIsInteractive: false,
                            trailingWidget: ReorderableDragStartListener(
                              index: index,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Icon(
                                  Icons.drag_handle_rounded,
                                  key: Key('reorder_handle_$index'),
                                  color: context.kotoneTheme.fg(0.70),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                )
              else
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      0,
                      6,
                      0,
                      _isEditablePlaylist ? 0 : bottomInset,
                    ),
                    sliver: SliverList.builder(
                      itemCount: listedTracks.length,
                      itemBuilder: (context, index) {
                        final track = listedTracks[index];
                        final saved =
                            dlState == null ||
                            dlState.isDownloaded(track.videoId);
                        final canRemove =
                            _canModify &&
                            track.setVideoId != null &&
                            track.videoId.isNotEmpty;
                        return StaggeredFadeSlide(
                          index: index.clamp(0, 6),
                          beginOffset: const Offset(0, 0.04),
                          child: YtmTrackTile(
                            track: track,
                            // 最近再生は選んだ 1 曲だけ（続きは自動再生）。それ以外は
                            // 保存した曲は保存した曲の中で、灰色の曲は全曲の中で再生する
                            queueContext: isRecentlyPlayedGroup
                                ? [track]
                                : (saved ? playable : allPlayable),
                            dimmed: !saved,
                            onRemoveFromPlaylist: canRemove
                                ? () =>
                                      unawaited(_removeTrack(track.setVideoId!))
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              if (_isEditablePlaylist &&
                  !_editMode &&
                  !(_isLoading && _tracks.isEmpty) &&
                  _errorMessage == null)
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  left: ref.watch(isTvModeProvider),
                  right: ref.watch(isTvModeProvider),
                  sliver: SliverPadding(
                    padding: EdgeInsets.only(bottom: bottomInset),
                    sliver: SliverToBoxAdapter(
                      child: _buildSuggestions(context),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestions(BuildContext context) {
    final canAdd = _canModify;
    final visibleSuggestions = filterExplicitTracks(
      _suggestions,
      hideExplicit: ref.watch(hideExplicitProvider),
    );
    return Column(
      key: const Key('playlist_suggestions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 18, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.collectionSuggestions,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: context.kotoneTheme.foreground,
                  ),
                ),
              ),
              IconButton(
                key: const Key('playlist_suggestions_refresh'),
                tooltip: context.l10n.collectionOtherSuggestions,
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
        else if (visibleSuggestions.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Text(
              context.l10n.collectionSuggestionsEmpty,
              style: TextStyle(color: context.kotoneTheme.fg(0.60)),
            ),
          )
        else
          for (var i = 0; i < visibleSuggestions.length; i++)
            YtmTrackTile(
              key: ValueKey<String>(
                'suggestion_${visibleSuggestions[i].videoId}',
              ),
              track: visibleSuggestions[i],
              queueContext: visibleSuggestions,
              trailingWidget: IconButton(
                key: Key('suggestion_add_$i'),
                tooltip: context.l10n.menuAddToPlaylist,
                onPressed: canAdd
                    ? () => unawaited(_addSuggestion(visibleSuggestions[i]))
                    : null,
                icon: const Icon(Icons.playlist_add_rounded),
              ),
            ),
      ],
    );
  }

  /// Recap・高評価・ラジオ・ミックスなど YouTube 自動生成の編集不可プレイリストか。
  bool get _isSystemAutoPlaylist {
    // 保存したまとまりとして開いたときは編集しない（本家と食い違うため）
    if (widget.args.isDownloadedView) return true;
    final id = _playlistId.toUpperCase();
    if (id.isEmpty) return true;
    if (id.startsWith('RD') ||
        id == 'LM' ||
        id == 'SE' ||
        id == 'SS' ||
        id.startsWith('OLAK')) {
      return true;
    }
    final title = (_header.title ?? widget.args.title).toLowerCase();
    if (title.contains('recap') || title.contains('リキャップ')) {
      return true;
    }
    final subtitle = (_header.subtitle ?? widget.args.subtitle ?? '')
        .toLowerCase();
    if (subtitle.contains('youtube music') ||
        subtitle.contains('自動プレイリスト') ||
        subtitle.contains('auto playlist')) {
      return true;
    }
    return false;
  }

  /// 操作の処理の中での、自分のプレイリストかどうか（依存を登録しない）。
  bool get _isEditableNow =>
      !_isSystemAutoPlaylist &&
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
    await showLiquidGlassSheet<void>(
      context: context,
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
      !_isSystemAutoPlaylist &&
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
      _isEditableNow &&
      _isComplete &&
      !_isTruncated &&
      !_mutating &&
      !_isLoading;

  String get _playlistId => bareYtmPlaylistId(widget.args.browseId);

  bool get _isSavedEpisodes =>
      _playlistId.toUpperCase() == YtmPodcastParser.watchLaterPlaylistId;

  /// Subtitle carried over from the listing that opened this page. Dropped for
  /// the saved episodes: there it is an episode count that can differ from the
  /// count of the page itself (#344).
  String? get _listingSubtitle =>
      _isSavedEpisodes ? null : widget.args.subtitle;

  /// 操作を 1 つ送る。画面は先に更新済みで、失敗したら取り直して戻す。
  Future<void> _mutate(
    String failureMessage,
    Future<void> Function(YtmPlaylistApi api) send,
  ) async {
    final api = ref.read(ytmPlaylistApiProvider);
    if (api == null) return;
    final presenter = _messagePresenter();
    setState(() => _mutating = true);
    try {
      await send(api);
    } catch (e) {
      DeviceLog.write('playlist', 'mutate failed kind=${e.runtimeType}');
      presenter.show(failureMessage, severity: AppMessageSeverity.error);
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
      context.l10n.collectionRemoveTrackFailed,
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
        context.l10n.collectionReorderSaveFailed,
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
    final surface = context.kotoneTheme;
    final muted = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: surface.fg(0.68));
    final artists = [
      for (final a in _header.artists)
        if (a.hasPage) a,
    ];
    final listingSubtitle = _listingSubtitle?.trim() ?? '';
    final subtitle = _isSavedEpisodes
        ? null
        : (artists.isEmpty && listingSubtitle.isNotEmpty
              ? listingSubtitle
              : _header.subtitle);
    final count = _itemCountLabel(context.l10n);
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
                    color: surface.foreground,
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
  String? _itemCountLabel(AppLocalizations l10n) {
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
    final countText = _isComplete
        ? l10n.collectionTrackCount(playable.length)
        : l10n.collectionTrackCountMore(playable.length);
    if (totalSeconds <= 0) return countText;
    final totalMinutes = (totalSeconds + 30) ~/ 60;
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    final timeText = hours > 0
        ? l10n.collectionDurationHoursMinutes(hours, minutes)
        : l10n.collectionDurationMinutes(minutes);
    return l10n.collectionMetaLine(countText, timeText);
  }

  Widget _buildFullBleedArtwork(String? artworkUrl, Color bgColor) {
    final surface = context.kotoneTheme;
    final imageProvider = resolveArtworkImageProvider(artworkUrl);
    return DecoratedBox(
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
              alignment: const Alignment(0, -0.15),
              errorBuilder: (_, _, _) => Center(
                child: Icon(
                  Icons.album_rounded,
                  size: 72,
                  color: surface.fg(0.24),
                ),
              ),
            )
          : Center(
              child: Icon(
                Icons.album_rounded,
                size: 72,
                color: surface.fg(0.24),
              ),
            ),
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
    final visibleResults = filterExplicitTracks(
      _results,
      hideExplicit: ref.watch(hideExplicitProvider),
    );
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
                  hintText: context.l10n.collectionSearchSongsHint,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    key: const Key('add_song_search_btn'),
                    tooltip: context.l10n.navSearch,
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
                      itemCount: visibleResults.length,
                      itemBuilder: (context, i) {
                        final track = visibleResults[i];
                        final done = _added.contains(track.videoId);
                        return YtmTrackTile(
                          track: track,
                          // Stays in this sheet.
                          playEpisodesDirectly: true,
                          queueContext: visibleResults,
                          trailingWidget: IconButton(
                            key: Key('add_song_result_$i'),
                            tooltip: done
                                ? context.l10n.collectionAdded
                                : context.l10n.playlistAddTitle,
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
