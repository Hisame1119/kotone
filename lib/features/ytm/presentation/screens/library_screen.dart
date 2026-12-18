import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';

import 'package:go_router/go_router.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../data/ytm_playlist_api.dart';
import '../../data/ytm_quick_access_store.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../screens/ytm_collection_screen.dart';
import '../widgets/account_settings_button.dart';
import '../widgets/downloaded_mark.dart';
import '../widgets/library_collection_menu.dart';
import '../widgets/library_collection_row.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_playlist_actions.dart';
import '../widgets/ytm_track_tile.dart';

/// ライブラリのフィルタタグ（未選択 = null で全体表示）。
enum _LibraryFilter {
  downloads(label: 'ダウンロード', keyName: 'downloads', browseId: null),
  playlists(
    label: 'プレイリスト',
    keyName: 'playlists',
    browseId: 'FEmusic_liked_playlists',
  ),
  songs(label: '曲', keyName: 'songs', browseId: 'FEmusic_liked_videos'),
  albums(label: 'アルバム', keyName: 'albums', browseId: 'FEmusic_liked_albums'),
  artists(
    label: 'アーティスト',
    keyName: 'artists',
    browseId: 'FEmusic_library_corpus_track_artists',
  ),
  profiles(
    label: 'プロフィール',
    keyName: 'profiles',
    browseId: 'FEmusic_library_corpus_artists',
  );

  const _LibraryFilter({
    required this.label,
    required this.keyName,
    required this.browseId,
  });

  final String label;
  final String keyName;
  final String? browseId;
}

/// サーバー側ソート選択肢が無い場合のローカルソート。
enum _LocalLibrarySort {
  recent(label: '最近のアクティビティ'),
  titleAsc(label: 'A〜Z'),
  titleDesc(label: 'Z〜A');

  const _LocalLibrarySort({required this.label});

  final String label;
}

/// ライブラリ画面（タグ切替・ソート・ピン止め・履歴／プレイリスト作成ヘッダー）。
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  static const String _gridViewPrefKey = 'library_grid_view_v1';

  _LibraryFilter? _filter;
  bool _isGridView = false;
  int _smartDraftMaxTracks = 100;
  _LocalLibrarySort _localSort = _LocalLibrarySort.recent;

  YtmLibraryPage? _remotePage;
  String? _selectedServerSortLabel;
  bool _loadingRemotePage = false;
  int _remoteGeneration = 0;
  CancelToken? _remoteCancelToken;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedViewMode());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(authControllerProvider).isSignedIn) {
        unawaited(_fetchRemoteLibraryPage());
      }
    });
  }

  Future<void> _loadSavedViewMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_gridViewPrefKey);
      if (saved != null && mounted && saved != _isGridView) {
        setState(() => _isGridView = saved);
      }
    } catch (_) {
      // テスト環境等で SharedPreferences 未初期化の場合は既定値のまま
    }
  }

  Future<void> _toggleViewMode() async {
    final next = !_isGridView;
    setState(() => _isGridView = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_gridViewPrefKey, next);
    } catch (_) {}
  }

  @override
  void dispose() {
    _remoteCancelToken?.cancel('disposed');
    super.dispose();
  }

  Future<void> _fetchRemoteLibraryPage({
    String? continuation,
    String? selectedSortLabel,
  }) async {
    final auth = ref.read(authControllerProvider);
    if (!auth.isSignedIn) {
      setState(() {
        _remotePage = null;
        _selectedServerSortLabel = null;
        _loadingRemotePage = false;
      });
      return;
    }
    final filter = _filter;
    if (filter == _LibraryFilter.downloads) return;

    _remoteCancelToken?.cancel('reload');
    final token = CancelToken();
    _remoteCancelToken = token;
    final gen = ++_remoteGeneration;
    setState(() => _loadingRemotePage = true);

    try {
      final page = await ref
          .read(ytmInnerTubeClientProvider)
          .fetchLibraryPage(
            browseId: filter?.browseId ?? 'FEmusic_library_landing',
            continuation: continuation,
            cancelToken: token,
          );
      if (!mounted || token.isCancelled || gen != _remoteGeneration) return;
      if (page.items.isNotEmpty) {
        unawaited(
          ref
              .read(ytmQuickAccessPinsProvider.notifier)
              .syncFromRemoteItems(page.items),
        );
      }
      final prevOptions = _remotePage?.sortOptions ?? const [];
      final effectiveOptions = page.sortOptions.isNotEmpty
          ? page.sortOptions
          : (continuation != null
                ? prevOptions
                : const <YtmLibrarySortOption>[]);
      String? resolvedLabel = selectedSortLabel ?? _selectedServerSortLabel;
      if (continuation == null && selectedSortLabel == null) {
        final serverSelected = effectiveOptions
            .where((o) => o.isSelected)
            .firstOrNull;
        resolvedLabel =
            serverSelected?.label ?? effectiveOptions.firstOrNull?.label;
      }
      setState(() {
        _remotePage = YtmLibraryPage(
          items: page.items,
          shelves: page.shelves,
          sortOptions: effectiveOptions,
        );
        _selectedServerSortLabel = resolvedLabel;
        _loadingRemotePage = false;
      });
    } catch (e) {
      if (!mounted || token.isCancelled || gen != _remoteGeneration) return;
      DeviceLog.write(
        'library',
        'fetchLibraryPage failed kind=${e.runtimeType}',
      );
      setState(() => _loadingRemotePage = false);
    }
  }

  void _onFilterTapped(_LibraryFilter tapped) {
    final next = _filter == tapped ? null : tapped;
    setState(() {
      _filter = next;
      _remotePage = null;
      _selectedServerSortLabel = null;
      _localSort = _LocalLibrarySort.recent;
    });
    if (next != _LibraryFilter.downloads &&
        ref.read(authControllerProvider).isSignedIn) {
      unawaited(_fetchRemoteLibraryPage());
    }
  }

  Future<void> _onCreatePlaylistPressed() async {
    final created = await createYtmPlaylist(context, ref);
    if (created == null || !mounted) return;
    unawaited(
      showYtmBrowseSheet(
        context,
        title: created.title,
        browseId: ytmPlaylistBrowseId(created.id),
        itemType: YtmItemType.playlist,
      ),
    );
  }

  void _openHistoryScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const _LibraryHistoryScreen()),
    );
  }

  List<YtmTrack> _applySortAndPins(
    List<YtmTrack> source,
    Set<String> pinnedKeys, {
    required bool applyLocalSort,
  }) {
    final items = List<YtmTrack>.from(source);
    if (applyLocalSort) {
      switch (_localSort) {
        case _LocalLibrarySort.recent:
          break;
        case _LocalLibrarySort.titleAsc:
          items.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
        case _LocalLibrarySort.titleDesc:
          items.sort(
            (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
          );
      }
    }
    if (pinnedKeys.isEmpty) return items;
    final pinned = <YtmTrack>[];
    final rest = <YtmTrack>[];
    for (final item in items) {
      if (pinnedKeys.contains(quickAccessTrackKey(item))) {
        pinned.add(item);
      } else {
        rest.add(item);
      }
    }
    return [...pinned, ...rest];
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      authControllerProvider.select(
        (s) => (s.isSignedIn, s.feedCacheScope, s.feedRevision),
      ),
      (prev, next) {
        if (prev != null && prev != next) {
          unawaited(_fetchRemoteLibraryPage());
        }
      },
    );
    ref.listen(ytmAccountLibraryProvider, (prev, next) {
      if (prev != null &&
          prev != next &&
          next is AsyncData &&
          !next.isLoading &&
          _filter != _LibraryFilter.downloads) {
        unawaited(_fetchRemoteLibraryPage());
      }
    });

    final playerState = ref.watch(playerControllerProvider);
    final authState = ref.watch(authControllerProvider);
    final downloadsState = ref.watch(downloadControllerProvider);
    final accountLibraryAsync = ref.watch(ytmAccountLibraryProvider);
    final pinnedTracks =
        ref.watch(ytmQuickAccessPinsProvider).asData?.value ??
        const <YtmTrack>[];
    final pinnedKeys = {for (final p in pinnedTracks) quickAccessTrackKey(p)};

    final hasTrack = playerState.hasMiniPlayerContent;
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: true,
          hasTrack: hasTrack,
        ) +
        MediaQuery.paddingOf(context).bottom;

    final downloadedTracks = downloadsState.downloadedTracks;
    final activeDownloads = downloadsState.activeTasks.values
        .where(
          (t) =>
              t.status == DownloadTaskStatus.queued ||
              t.status == DownloadTaskStatus.downloading,
        )
        .toList(growable: false);

    final fallbackAccountItems = [
      for (final shelf
          in accountLibraryAsync.asData?.value ?? const <YtmShelf>[])
        ...shelf.items,
    ];
    final remoteItems = _remotePage != null
        ? _remotePage!.items
        : (_filter == null ? fallbackAccountItems : const <YtmTrack>[]);
    final serverSortOptions = _filter == _LibraryFilter.downloads
        ? const <YtmLibrarySortOption>[]
        : (_remotePage?.sortOptions ?? const <YtmLibrarySortOption>[]);

    final isDownloadsOnly = _filter == _LibraryFilter.downloads;
    final sortedDownloads = _applySortAndPins(
      downloadedTracks,
      pinnedKeys,
      applyLocalSort: true,
    );
    final sortedRemoteItems = _applySortAndPins(
      remoteItems,
      pinnedKeys,
      applyLocalSort: serverSortOptions.isEmpty,
    );

    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 16,
        title: Text(
          l10n.libraryTitle,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        actions: [
          if (canEditYtmPlaylists(ref))
            IconButton(
              key: const Key('library_new_playlist_btn'),
              tooltip: l10n.libraryNewPlaylistTooltip,
              onPressed: _onCreatePlaylistPressed,
              icon: const Icon(Icons.add_rounded),
            ),
          IconButton(
            key: const Key('library_history_btn'),
            tooltip: l10n.libraryHistoryTooltip,
            onPressed: _openHistoryScreen,
            icon: const Icon(Icons.history_rounded),
          ),
          const AccountSettingsButton(),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          final history = ref
              .read(playerControllerProvider.notifier)
              .refreshPlaybackHistory();
          if (authState.isSignedIn) {
            await Future.wait([
              ref.read(ytmAccountLibraryProvider.notifier).refresh(),
              _fetchRemoteLibraryPage(),
            ]);
          }
          await history;
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(bottom: bottomInset),
          children: [
            _buildFilterChipsRow(),
            _buildSortAndViewRow(context, serverSortOptions),
            SmoothContentSwitcher(
              duration: AppMotion.fast,
              alignment: Alignment.topCenter,
              child: Column(
                key: ValueKey<String>(
                  '${_filter?.name ?? 'unselected'}_${_isGridView}_${_localSort.name}_${_selectedServerSortLabel ?? ''}',
                ),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isDownloadsOnly) ...[
                    _buildDownloadsContent(
                      context,
                      downloadsState: downloadsState,
                      downloadedTracks: sortedDownloads,
                      activeDownloads: activeDownloads,
                      lyricsTasks: downloadsState.lyricsTasks.values.toList(
                        growable: false,
                      ),
                      pinnedKeys: pinnedKeys,
                    ),
                  ] else ...[
                    if (!authState.isSignedIn)
                      _buildEmptyNotice(context, l10n.librarySignInNotice)
                    else if ((_loadingRemotePage ||
                            (_filter == null &&
                                accountLibraryAsync.isLoading)) &&
                        sortedRemoteItems.isEmpty)
                      const Padding(
                        key: ValueKey('library_account_loading'),
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (sortedRemoteItems.isEmpty)
                      _buildEmptyNotice(
                        context,
                        _filter == null
                            ? l10n.libraryEmptyAll
                            : l10n.libraryEmptyFiltered(
                                _libraryFilterLabel(l10n, _filter!),
                              ),
                      )
                    else if (_isGridView)
                      _LibraryArtworkGrid(
                        tracks: sortedRemoteItems,
                        queueContext: [
                          for (final t in sortedRemoteItems)
                            if (t.isPlayable) t,
                        ],
                        pinnedKeys: pinnedKeys,
                      )
                    else
                      for (final item in sortedRemoteItems)
                        _LibraryItemRow(
                          item: item,
                          queueContext: [
                            for (final t in sortedRemoteItems)
                              if (t.isPlayable) t,
                          ],
                          isPinned: pinnedKeys.contains(
                            quickAccessTrackKey(item),
                          ),
                        ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChipsRow() {
    final isLiquid = AppGlass.isLiquidGlass;
    final surface = context.kotoneTheme;
    final selectedBg = surface.isDark
        ? (isLiquid ? Colors.white.withValues(alpha: 0.90) : Colors.white)
        : surface.foreground;
    final selectedFg = surface.isDark ? Colors.black : Colors.white;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final f in _LibraryFilter.values) ...[
              TactileScaleTap(
                pressedScale: 0.94,
                child: AnimatedContainer(
                  duration: AppMotion.fast,
                  curve: AppMotion.standard,
                  decoration: BoxDecoration(
                    color: _filter == f
                        ? selectedBg
                        : surface.fill(isLiquid ? 0.14 : 0.10),
                    gradient: (_filter != f && isLiquid && surface.isDark)
                        ? LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white.withValues(alpha: 0.22),
                              Colors.white.withValues(alpha: 0.08),
                            ],
                          )
                        : null,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _filter == f
                          ? selectedBg
                          : surface.hairline(isLiquid ? 0.28 : 0.14),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      key: Key('library_filter_${f.keyName}'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _onFilterTapped(f),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        child: AnimatedDefaultTextStyle(
                          duration: AppMotion.fast,
                          curve: AppMotion.standard,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: _filter == f
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: _filter == f ? selectedFg : surface.fg(0.90),
                          ),
                          child: Text(_libraryFilterLabel(context.l10n, f)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSortAndViewRow(
    BuildContext context,
    List<YtmLibrarySortOption> serverSortOptions,
  ) {
    final l10n = context.l10n;
    final useServerSort = serverSortOptions.isNotEmpty;
    final currentLabel = useServerSort
        ? (_selectedServerSortLabel ?? serverSortOptions.first.label)
        : _localSortLabel(l10n, _localSort);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 10, 4),
      child: Row(
        children: [
          PopupMenuButton<Object>(
            key: const Key('library_sort_dropdown'),
            tooltip: l10n.librarySortTooltip,
            onSelected: (selected) {
              if (selected is YtmLibrarySortOption) {
                if (selected.continuationToken != null) {
                  unawaited(
                    _fetchRemoteLibraryPage(
                      continuation: selected.continuationToken,
                      selectedSortLabel: selected.label,
                    ),
                  );
                } else {
                  setState(() => _selectedServerSortLabel = selected.label);
                }
              } else if (selected is _LocalLibrarySort) {
                setState(() => _localSort = selected);
              }
            },
            itemBuilder: (menuContext) {
              if (useServerSort) {
                return [
                  for (final opt in serverSortOptions)
                    PopupMenuItem<Object>(
                      value: opt,
                      child: Row(
                        children: [
                          Expanded(child: Text(opt.label)),
                          if (opt.label == currentLabel)
                            const Icon(Icons.check_rounded, size: 18),
                        ],
                      ),
                    ),
                ];
              }
              return [
                for (final opt in _LocalLibrarySort.values)
                  PopupMenuItem<Object>(
                    value: opt,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(_localSortLabel(menuContext.l10n, opt)),
                        ),
                        if (opt == _localSort)
                          const Icon(Icons.check_rounded, size: 18),
                      ],
                    ),
                  ),
              ];
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    currentLabel,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: context.kotoneTheme.foreground,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: context.kotoneTheme.fg(0.85),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          IconButton(
            key: const Key('library_view_mode_toggle'),
            tooltip: _isGridView
                ? l10n.librarySwitchToList
                : l10n.librarySwitchToGrid,
            onPressed: _toggleViewMode,
            icon: AnimatedSwitcher(
              duration: AppMotion.fast,
              switchInCurve: AppMotion.standard,
              switchOutCurve: const Threshold(1.0),
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween<double>(
                      begin: 0.78,
                      end: 1.0,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              child: Icon(
                _isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
                key: ValueKey<bool>(_isGridView),
                color: context.kotoneTheme.fg(0.88),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadsContent(
    BuildContext context, {
    required DownloadsState downloadsState,
    required List<YtmTrack> downloadedTracks,
    required List<DownloadProgress> activeDownloads,
    required List<LyricsDownloadTask> lyricsTasks,
    required Set<String> pinnedKeys,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!downloadsState.smartSettings.enabled &&
            !downloadsState.smartSettings.bannerDismissed)
          _buildSmartDownloadCard(context, downloadsState),
        if (activeDownloads.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: context.kotoneTheme.fill(0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.kotoneTheme.hairline(0.10)),
              ),
              child: Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${context.l10n.downloadsAudioSection} · ${switch (activeDownloads.first.phase) {
                        DownloadPhase.artwork => context.l10n.downloadsArtworkFetching,
                        DownloadPhase.saving => context.l10n.downloadsSaving,
                        DownloadPhase.normal => context.l10n.downloadsInProgress,
                      }}: ${activeDownloads.first.track.title}${activeDownloads.length > 1 ? ' ほか${activeDownloads.length - 1}曲' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.kotoneTheme.fg(0.70),
                      ),
                    ),
                  ),
                  Text(
                    '${(activeDownloads.first.progress * 100).round()}%',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.kotoneTheme.fg(0.70),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (lyricsTasks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: context.kotoneTheme.fill(0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.kotoneTheme.hairline(0.10)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.downloadsLyricsSection,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.kotoneTheme.fg(0.70),
                    ),
                  ),
                  for (final task in lyricsTasks)
                    Row(
                      children: [
                        if (task.status != LyricsTaskStatus.failed)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          const SizedBox(width: 16, height: 16),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${task.track.title} · ${switch (task.status) {
                              LyricsTaskStatus.queued => context.l10n.downloadsLyricsQueued,
                              LyricsTaskStatus.downloading => context.l10n.downloadsLyricsFetching,
                              LyricsTaskStatus.failed => context.l10n.downloadsLyricsFailed,
                            }}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: context.kotoneTheme.fg(0.70),
                            ),
                          ),
                        ),
                        if (task.status == LyricsTaskStatus.failed)
                          TextButton(
                            onPressed: () => ref
                                .read(downloadControllerProvider.notifier)
                                .retryLyrics(task.track),
                            child: Text(context.l10n.commonRetry),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        if (downloadedTracks.isEmpty &&
            activeDownloads.isEmpty &&
            lyricsTasks.isEmpty &&
            downloadsState.collections.isEmpty)
          _buildEmptyNotice(context, context.l10n.libraryDownloadsEmpty)
        else ...[
          ...() {
            final groups = _groupDownloadedCollections(
              downloadedTracks,
              downloadsState,
            );
            if (_isGridView) {
              return [
                _DownloadedCollectionGrid(
                  groups: groups,
                  pinnedKeys: pinnedKeys,
                  onOpenGroup: _openDownloadedGroup,
                  onMenu: _openDownloadedGroupMenu,
                ),
              ];
            }
            return [
              for (final group in groups)
                _DownloadedCollectionRow(
                  group: group,
                  isPinned:
                      group.pinKey != null && pinnedKeys.contains(group.pinKey),
                  onTap: () => _openDownloadedGroup(group),
                  onMenu: (anchor) => _openDownloadedGroupMenu(anchor, group),
                ),
            ];
          }(),
        ],
      ],
    );
  }

  Widget _buildSmartDownloadCard(
    BuildContext context,
    DownloadsState downloadsState,
  ) {
    final approxMb = (_smartDraftMaxTracks * 3.0).round();
    final surface = context.kotoneTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Container(
        key: const Key('smart_downloads_setup_card'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          color: surface.isDark ? surface.fill(0.06) : surface.cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: surface.hairline(0.10)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.settingsSmartDownloadsSection,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: surface.foreground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.librarySmartDownloadsCardSummary(
                _smartDraftMaxTracks,
                approxMb,
              ),
              style: TextStyle(fontSize: 13, color: surface.fg(0.70)),
            ),
            Slider(
              value: _smartDraftMaxTracks.toDouble(),
              min: 20,
              max: 500,
              divisions: 48,
              activeColor: const Color(0xFF4DA3FF),
              onChanged: (v) =>
                  setState(() => _smartDraftMaxTracks = (v / 10).round() * 10),
            ),
            Text(
              context.l10n.librarySmartDownloadsCardDescription,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: surface.fg(0.60),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 16,
                  color: surface.fg(0.70),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.l10n.librarySmartDownloadsBadgeHint,
                    style: TextStyle(fontSize: 12, color: surface.fg(0.70)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  key: const Key('smart_downloads_cancel_btn'),
                  onPressed: () => unawaited(
                    ref
                        .read(downloadControllerProvider.notifier)
                        .dismissSmartDownloadBanner(),
                  ),
                  child: Text(context.l10n.commonCancel),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  key: const Key('smart_downloads_enable_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: surface.foreground,
                    foregroundColor: surface.scaffoldBg,
                  ),
                  onPressed: () => unawaited(
                    ref
                        .read(downloadControllerProvider.notifier)
                        .setSmartDownloadsEnabled(
                          true,
                          maxTracks: _smartDraftMaxTracks,
                        ),
                  ),
                  child: Text(
                    context.l10n.librarySmartDownloadsEnable,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String? _albumGroupKeyFor(YtmTrack track) {
    final albumName = track.album?.trim() ?? '';
    if (albumName.isEmpty) return null;
    final albumId = track.albumBrowseId?.trim() ?? '';
    if (albumId.isNotEmpty) {
      return 'id:$albumId';
    }
    return 'name:${albumName.toLowerCase()}|${track.artist.trim().toLowerCase()}';
  }

  List<_DownloadedCollectionGroup> _groupDownloadedCollections(
    List<YtmTrack> tracks,
    DownloadsState downloadsState,
  ) {
    final trackById = <String, YtmTrack>{
      for (final track in tracks) track.videoId: track,
    };
    final claimedIds = <String>{};
    final groups = <_DownloadedCollectionGroup>[];

    // 1. プレイリスト・アルバム単位で一括ダウンロードされたコレクションを優先表示
    final savedCollections = downloadsState.collections.values.toList()
      ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final col in savedCollections) {
      final members = <YtmTrack>[];
      var downloadingCount = 0;
      for (final id in col.trackIds) {
        final track = trackById[id];
        if (track != null) {
          members.add(track);
        } else if (downloadsState.isDownloading(id)) {
          downloadingCount++;
        }
      }
      // 曲の情報を持つ手動のまとまりは、保存済みの曲が無くても出す（開ける）
      if (members.isEmpty && downloadingCount == 0 && !col.isPersistentManual) {
        continue;
      }
      for (final m in members) {
        claimedIds.add(m.videoId);
      }
      String? artUrl = downloadsState.offlineCollectionImageUrlFor(col.id);
      for (final member in members) {
        if (artUrl != null) break;
        final offline = downloadsState.offlineArtworkUrlFor(member.videoId);
        if (offline != null && offline.isNotEmpty) {
          artUrl = offline;
          break;
        }
      }
      artUrl ??= (col.artworkUrl != null && col.artworkUrl!.isNotEmpty)
          ? col.artworkUrl
          : members
                .map((t) => t.artworkUrl)
                .firstWhere(
                  (u) => u != null && u.isNotEmpty,
                  orElse: () => null,
                );
      final activeTaskTracks = [
        for (final id in col.trackIds)
          if (downloadsState.activeTasks[id] != null)
            downloadsState.activeTasks[id]!.track,
      ];
      artUrl ??= activeTaskTracks
          .map((t) => t.artworkUrl)
          .firstWhere((u) => u != null && u.isNotEmpty, orElse: () => null);
      groups.add(
        _DownloadedCollectionGroup(
          key: 'col:${col.id}',
          title: col.id == smartOfflineMixCollectionId
              ? context.l10n.smartOfflineMixTitle
              : col.title,
          artist: col.subtitle ?? '',
          isPlaylist: col.isPlaylist,
          isSmart: col.isSmart,
          isDownloading: downloadingCount > 0,
          totalExpectedCount: members.length + downloadingCount,
          browseId: col.browseId.isEmpty ? null : col.browseId,
          recordId: col.id,
          artworkUrl: artUrl,
          onlineArtworkUrl: col.artworkUrl,
          tracks: List.unmodifiable(members),
        ),
      );
    }

    // 2. 残りの曲のうち、同じアルバムが 2 曲以上あるものはアルバムでまとめる
    final remaining = [
      for (final track in tracks)
        if (!claimedIds.contains(track.videoId)) track,
    ];
    final byAlbum = <String, List<YtmTrack>>{};
    for (final track in remaining) {
      final key = _albumGroupKeyFor(track);
      if (key == null) continue;
      byAlbum.putIfAbsent(key, () => <YtmTrack>[]).add(track);
    }

    final emittedAlbums = <String>{};
    final singleTracks = <YtmTrack>[];
    for (final track in remaining) {
      final key = _albumGroupKeyFor(track);
      final members = key == null ? null : byAlbum[key];
      if (key != null && members != null && members.length >= 2) {
        if (!emittedAlbums.add(key)) continue;
        final artists = members
            .map((t) => t.artist.trim())
            .where((a) => a.isNotEmpty)
            .toSet();
        final albumArtist = artists.length == 1
            ? artists.first
            : (members.first.artist.trim().isNotEmpty
                  ? members.first.artist.trim()
                  : 'Various Artists');
        String? artUrl;
        for (final member in members) {
          final offline = downloadsState.offlineArtworkUrlFor(member.videoId);
          if (offline != null && offline.isNotEmpty) {
            artUrl = offline;
            break;
          }
        }
        artUrl ??= members
            .map((t) => t.artworkUrl)
            .firstWhere((u) => u != null && u.isNotEmpty, orElse: () => null);
        final albumBrowseId = members
            .map((t) => t.albumBrowseId?.trim())
            .firstWhere(
              (id) => id != null && id.isNotEmpty,
              orElse: () => null,
            );
        groups.add(
          _DownloadedCollectionGroup(
            key: 'alb:$key',
            title: members.first.album!.trim(),
            artist: albumArtist,
            isPlaylist: false,
            browseId: albumBrowseId,
            artworkUrl: artUrl,
            tracks: List.unmodifiable(members),
          ),
        );
      } else {
        singleTracks.add(track);
      }
    }

    // 3. 単体でダウンロードした曲は「ダウンロードした曲」プレイリストに自動集約
    if (singleTracks.isNotEmpty) {
      String? artUrl;
      for (final member in singleTracks) {
        final offline = downloadsState.offlineArtworkUrlFor(member.videoId);
        if (offline != null && offline.isNotEmpty) {
          artUrl = offline;
          break;
        }
      }
      artUrl ??= singleTracks
          .map((t) => t.artworkUrl)
          .firstWhere((u) => u != null && u.isNotEmpty, orElse: () => null);
      groups.add(
        _DownloadedCollectionGroup(
          key: 'downloaded_singles',
          title: 'ダウンロードした曲',
          artist: '',
          isPlaylist: true,
          isAutoDownloadedSongs: true,
          tracks: List.unmodifiable(singleTracks),
        ),
      );
    }

    return groups;
  }

  /// 保存したまとまりを、プレイリストと同じ画面で開く。
  void _openDownloadedGroup(_DownloadedCollectionGroup group) {
    unawaited(
      context.push(
        '/browse',
        extra: YtmCollectionRouteArgs(
          title: group.title,
          browseId: group.browseId ?? '',
          artworkUrl: group.onlineArtworkUrl ?? group.artworkUrl,
          subtitle: group.artist.isEmpty ? null : group.artist,
          isPlaylist: group.isPlaylist,
          downloadedCollectionId: group.recordId,
          downloadedTrackIds: group.recordId == null
              ? [for (final t in group.tracks) t.videoId]
              : null,
        ),
      ),
    );
  }

  void _openDownloadedGroupMenu(
    BuildContext anchor,
    _DownloadedCollectionGroup group,
  ) {
    final isAuto =
        group.isSmart || group.recordId == null || group.browseId == null;
    final target = LibraryCollectionTarget(
      kind: isAuto
          ? LibraryCollectionKind.auto
          : (group.isPlaylist
                ? LibraryCollectionKind.playlist
                : LibraryCollectionKind.album),
      title: group.title,
      browseId: isAuto ? '' : (group.browseId ?? ''),
      subtitle: group.artist.isEmpty ? null : group.artist,
      artworkUrl: group.onlineArtworkUrl ?? group.artworkUrl,
      downloadedCollectionId: group.recordId,
      localTrackIds: [for (final t in group.tracks) t.videoId],
      fromDownloads: true,
      isSmart: group.isSmart,
    );
    unawaited(
      showLibraryCollectionMenu(
        anchor,
        ref,
        target,
        shareOrigin: _globalRectOf(anchor),
      ),
    );
  }

  Widget _buildEmptyNotice(BuildContext context, String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: context.kotoneTheme.fg(0.58)),
      ),
    );
  }
}

/// 部品の画面上の位置（iPad の共有シートの基準に使う）。
Rect? _globalRectOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// ライブラリ一覧の 1 行。まとまりは右端が 3 点のボタン、曲は曲の 3 点メニュー。
/// どちらも長押しで同じメニューを開く。
class _LibraryItemRow extends ConsumerWidget {
  const _LibraryItemRow({
    required this.item,
    required this.queueContext,
    required this.isPinned,
  });

  final YtmTrack item;
  final List<YtmTrack> queueContext;
  final bool isPinned;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (item.isCollection) {
      final subtitle = ytmTrackSubtitle(item);
      return LibraryCollectionRow(
        title: item.title,
        subtitle: subtitle,
        isPinned: isPinned,
        artwork: YtmArtwork(
          artworkUrl: item.artworkUrl,
          size: 52,
          fallbackIcon: item.isArtist
              ? Icons.person_rounded
              : Icons.album_rounded,
        ),
        onTap: () => unawaited(
          showYtmBrowseSheet(
            context,
            title: item.title,
            browseId: item.browseId!,
            artworkUrl: item.artworkUrl,
            subtitle: subtitle,
            itemType: item.itemType,
          ),
        ),
        onMenu: (anchor) => unawaited(
          showLibraryCollectionMenu(
            anchor,
            ref,
            LibraryCollectionTarget.fromLibraryItem(item),
            shareOrigin: _globalRectOf(anchor),
          ),
        ),
      );
    }
    return Stack(
      children: [
        YtmTrackTile(track: item, queueContext: queueContext),
        if (isPinned)
          const Positioned(left: 12, top: 4, child: LibraryPinBadge(size: 11)),
      ],
    );
  }
}

/// ヘッダーの履歴アイコンから開く再生履歴画面。
class _LibraryHistoryScreen extends ConsumerWidget {
  const _LibraryHistoryScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playerState = ref.watch(playerControllerProvider);
    final recentTracks = playerState.recentTracks;
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: false,
          hasTrack: playerState.hasMiniPlayerContent,
        ) +
        MediaQuery.paddingOf(context).bottom;

    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.libraryHistoryTitle)),
      body: RefreshIndicator(
        onRefresh: () => ref
            .read(playerControllerProvider.notifier)
            .refreshPlaybackHistory(),
        child: recentTracks.isEmpty
            ? ListView(
                key: const Key('library_history_list'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(16, 24, 16, bottomInset),
                children: [
                  Text(
                    l10n.libraryHistoryEmpty,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: context.kotoneTheme.fg(0.60)),
                  ),
                ],
              )
            : ListView.builder(
                key: const Key('library_history_list'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(bottom: bottomInset),
                itemCount: recentTracks.length,
                itemBuilder: (context, index) => YtmTrackTile(
                  track: recentTracks[index],
                  queueContext: recentTracks,
                ),
              ),
      ),
    );
  }
}

class _LibraryArtworkGrid extends StatelessWidget {
  const _LibraryArtworkGrid({
    required this.tracks,
    required this.queueContext,
    required this.pinnedKeys,
  });

  final List<YtmTrack> tracks;
  final List<YtmTrack> queueContext;
  final Set<String> pinnedKeys;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      key: const Key('library_grid_view'),
      builder: (context, constraints) {
        final crossAxisCount = AppLayout.gridColumns(constraints.maxWidth);
        const spacing = 12.0;
        final tileWidth =
            (constraints.maxWidth - 32 - spacing * (crossAxisCount - 1)) /
            crossAxisCount;
        final tileHeight = math.max(120.0, tileWidth + 54.0);
        final rows = (tracks.length + crossAxisCount - 1) ~/ crossAxisCount;
        final totalHeight = rows * tileHeight + (rows - 1) * spacing + 12.0;

        return SizedBox(
          height: totalHeight,
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: spacing,
              mainAxisSpacing: spacing,
              childAspectRatio: tileWidth / tileHeight,
            ),
            itemCount: tracks.length,
            itemBuilder: (context, index) {
              final track = tracks[index];
              return _LibraryGridCard(
                track: track,
                queueContext: queueContext,
                artworkSize: math.max(80.0, tileWidth),
                isPinned: pinnedKeys.contains(quickAccessTrackKey(track)),
              );
            },
          ),
        );
      },
    );
  }
}

class _LibraryGridCard extends ConsumerStatefulWidget {
  const _LibraryGridCard({
    required this.track,
    required this.queueContext,
    required this.artworkSize,
    required this.isPinned,
  });

  final YtmTrack track;
  final List<YtmTrack> queueContext;
  final double artworkSize;
  final bool isPinned;

  @override
  ConsumerState<_LibraryGridCard> createState() => _LibraryGridCardState();
}

class _LibraryGridCardState extends ConsumerState<_LibraryGridCard> {
  final GlobalKey _artworkKey = GlobalKey();

  Rect? _measureArtworkRect() {
    final renderBox =
        _artworkKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return null;
    final topLeft = renderBox.localToGlobal(Offset.zero);
    return topLeft & renderBox.size;
  }

  void _openMenu(BuildContext anchor) {
    final track = widget.track;
    if (track.isCollection) {
      unawaited(
        showLibraryCollectionMenu(
          anchor,
          ref,
          LibraryCollectionTarget.fromLibraryItem(track),
          shareOrigin: _globalRectOf(anchor),
        ),
      );
    } else if (track.isPlayable) {
      unawaited(showYtmTrackMenu(anchor, ref, track));
    }
  }

  void _onTap() {
    final track = widget.track;
    final subtitle = track.artist.isNotEmpty
        ? track.artist
        : (track.subtitle ?? '');
    if (track.isCollection && track.browseId != null) {
      unawaited(
        showYtmBrowseSheet(
          context,
          title: track.title,
          browseId: track.browseId!,
          artworkUrl: track.artworkUrl,
          subtitle: subtitle,
          itemType: track.itemType,
        ),
      );
      return;
    }
    if (!track.isPlayable) return;
    final effectiveQueue = widget.queueContext.isNotEmpty
        ? widget.queueContext
        : [track];
    final startIndex = effectiveQueue.indexWhere(
      (t) => t.videoId == track.videoId,
    );
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playQueue(
            effectiveQueue,
            initialIndex: startIndex >= 0 ? startIndex : 0,
          ),
    );
    final sourceRect = _measureArtworkRect();
    ref
        .read(playerOverlayControllerProvider)
        .expand(
          fromArtworkRect: sourceRect,
          fromRadius: 10.0,
          showLyrics: false,
        );
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final subtitle = track.artist.isNotEmpty
        ? track.artist
        : (track.subtitle ?? '');
    final offlineArtUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => s.offlineTrackImageUrlFor(track.videoId),
      ),
    );
    return LibraryGridCard(
      artworkKey: _artworkKey,
      artwork: YtmArtwork(
        artworkUrl: offlineArtUrl ?? track.artworkUrl,
        size: widget.artworkSize,
        borderRadius: BorderRadius.circular(
          track.isArtist ? widget.artworkSize / 2 : 10,
        ),
        fallbackIcon: track.isArtist
            ? Icons.person_rounded
            : (track.isCollection
                  ? Icons.album_rounded
                  : Icons.music_note_rounded),
      ),
      title: track.title,
      subtitle: subtitle,
      isPinned: widget.isPinned,
      onTap: _onTap,
      onLongPressAt: _openMenu,
    );
  }
}

class _DownloadedCollectionGroup {
  const _DownloadedCollectionGroup({
    required this.key,
    required this.title,
    required this.artist,
    required this.isPlaylist,
    required this.tracks,
    this.isAutoDownloadedSongs = false,
    this.isSmart = false,
    this.isDownloading = false,
    this.totalExpectedCount,
    this.browseId,
    this.artworkUrl,
    this.recordId,
    this.onlineArtworkUrl,
  });

  final String key;
  final String title;
  final String artist;
  final bool isPlaylist;
  final bool isAutoDownloadedSongs;
  final bool isSmart;
  final bool isDownloading;
  final int? totalExpectedCount;
  final String? browseId;
  final String? artworkUrl;
  final List<YtmTrack> tracks;

  /// 保存の記録の ID（記録の無い自動のまとまりは null）。
  final String? recordId;

  /// 本家の画像の URL（オンラインで開くとき・ピン止めに使う）。
  final String? onlineArtworkUrl;

  int get displayCount => totalExpectedCount ?? tracks.length;

  /// ピン止めのキー（本家にある手動のまとまりだけ。自動のまとまりは対象外）。
  String? get pinKey => recordId != null && browseId != null && !isSmart
      ? 'b:$browseId:$title'
      : null;
}

class _DownloadedCollectionArtwork extends StatelessWidget {
  const _DownloadedCollectionArtwork({
    required this.group,
    required this.size,
    required this.borderRadius,
  });

  final _DownloadedCollectionGroup group;
  final double size;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final Widget base;
    if (group.isAutoDownloadedSongs) {
      base = ClipRRect(
        borderRadius: borderRadius,
        child: Container(
          width: size,
          height: size,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFB794F4), Color(0xFF5A6EE8), Color(0xFF3E4EB8)],
            ),
          ),
          alignment: Alignment.center,
          child: Container(
            width: size * 0.56,
            height: size * 0.56,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.check_rounded,
              size: size * 0.36,
              color: const Color(0xFF5A6EE8),
            ),
          ),
        ),
      );
    } else {
      base = YtmArtwork(
        artworkUrl: group.artworkUrl,
        size: size,
        borderRadius: borderRadius,
        fallbackIcon: group.isPlaylist
            ? Icons.queue_music_rounded
            : Icons.album_rounded,
      );
    }

    if (!group.isDownloading) return base;
    final badgeSize = math.max(24.0, math.min(36.0, size * 0.28));
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          base,
          ClipRRect(
            borderRadius: borderRadius,
            child: Container(
              width: size,
              height: size,
              color: Colors.black.withValues(alpha: 0.36),
            ),
          ),
          SizedBox(
            width: badgeSize,
            height: badgeSize,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
                Icon(
                  Icons.arrow_downward_rounded,
                  size: badgeSize * 0.55,
                  color: Colors.white,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _libraryFilterLabel(AppLocalizations l10n, _LibraryFilter filter) {
  return switch (filter) {
    _LibraryFilter.downloads => l10n.libraryFilterDownloads,
    _LibraryFilter.playlists => l10n.libraryFilterPlaylists,
    _LibraryFilter.songs => l10n.libraryFilterSongs,
    _LibraryFilter.albums => l10n.libraryFilterAlbums,
    _LibraryFilter.artists => l10n.libraryFilterArtists,
    _LibraryFilter.profiles => l10n.libraryFilterProfiles,
  };
}

String _localSortLabel(AppLocalizations l10n, _LocalLibrarySort sort) {
  return switch (sort) {
    _LocalLibrarySort.recent => l10n.librarySortRecent,
    _LocalLibrarySort.titleAsc => l10n.librarySortAZ,
    _LocalLibrarySort.titleDesc => l10n.librarySortZA,
  };
}

String _downloadedGroupTypeLabel(_DownloadedCollectionGroup group) =>
    group.isAutoDownloadedSongs
    ? '自動プレイリスト'
    : (group.isPlaylist ? 'プレイリスト' : 'アルバム');

DownloadedMark _downloadedGroupMark(
  BuildContext context,
  _DownloadedCollectionGroup group, {
  required double size,
  required Color color,
}) => DownloadedMark(
  kind: group.isSmart ? DownloadedMarkKind.smart : DownloadedMarkKind.manual,
  size: size,
  color: color,
);

/// 「ダウンロード」タブの 1 行（ライブラリのまとまりの行と同じ見た目）。
class _DownloadedCollectionRow extends StatelessWidget {
  const _DownloadedCollectionRow({
    required this.group,
    required this.isPinned,
    required this.onTap,
    required this.onMenu,
  });

  final _DownloadedCollectionGroup group;
  final bool isPinned;
  final VoidCallback onTap;
  final void Function(BuildContext anchor) onMenu;

  @override
  Widget build(BuildContext context) {
    final typeLabel = _downloadedGroupTypeLabel(group);
    final subtitle = group.artist.isNotEmpty
        ? '$typeLabel • ${group.artist} • ${group.displayCount}曲'
        : '$typeLabel • ${group.displayCount}曲';
    return LibraryCollectionRow(
      key: ValueKey('downloaded_group_${group.key}'),
      title: group.title,
      subtitle: subtitle,
      leadingMark: _downloadedGroupMark(
        context,
        group,
        size: 13,
        color: context.kotoneTheme.fg(0.65),
      ),
      isPinned: isPinned,
      artwork: _DownloadedCollectionArtwork(
        group: group,
        size: 52,
        borderRadius: BorderRadius.circular(8),
      ),
      onTap: onTap,
      onMenu: onMenu,
    );
  }
}

class _DownloadedCollectionGrid extends StatelessWidget {
  const _DownloadedCollectionGrid({
    required this.groups,
    required this.pinnedKeys,
    required this.onOpenGroup,
    required this.onMenu,
  });

  final List<_DownloadedCollectionGroup> groups;
  final Set<String> pinnedKeys;
  final ValueChanged<_DownloadedCollectionGroup> onOpenGroup;
  final void Function(BuildContext anchor, _DownloadedCollectionGroup group)
  onMenu;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      key: const Key('library_grid_view'),
      builder: (context, constraints) {
        final crossAxisCount = AppLayout.gridColumns(constraints.maxWidth);
        const spacing = 12.0;
        final tileWidth =
            (constraints.maxWidth - 32 - spacing * (crossAxisCount - 1)) /
            crossAxisCount;
        final tileHeight = math.max(120.0, tileWidth + 54.0);
        final rows = (groups.length + crossAxisCount - 1) ~/ crossAxisCount;
        final totalHeight = rows * tileHeight + (rows - 1) * spacing + 12.0;

        return SizedBox(
          height: totalHeight,
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: spacing,
              mainAxisSpacing: spacing,
              childAspectRatio: tileWidth / tileHeight,
            ),
            itemCount: groups.length,
            itemBuilder: (context, index) {
              final group = groups[index];
              final artworkSize = math.max(80.0, tileWidth);
              final typeLabel = _downloadedGroupTypeLabel(group);
              // 行と同じ「種類 • アーティスト • 曲数」
              final subtitle = group.artist.isNotEmpty
                  ? '$typeLabel • ${group.artist} • ${group.displayCount}曲'
                  : '$typeLabel • ${group.displayCount}曲';
              return LibraryGridCard(
                key: ValueKey('downloaded_grid_${group.key}'),
                artwork: _DownloadedCollectionArtwork(
                  group: group,
                  size: artworkSize,
                  borderRadius: BorderRadius.circular(10),
                ),
                title: group.title,
                subtitle: subtitle,
                leadingMark: _downloadedGroupMark(
                  context,
                  group,
                  size: 12,
                  color: context.kotoneTheme.fg(0.62),
                ),
                isPinned:
                    group.pinKey != null && pinnedKeys.contains(group.pinKey),
                onTap: () => onOpenGroup(group),
                onLongPressAt: (anchor) => onMenu(anchor, group),
              );
            },
          ),
        );
      },
    );
  }
}
