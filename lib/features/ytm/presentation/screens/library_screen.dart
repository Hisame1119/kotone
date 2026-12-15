import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../data/ytm_playlist_api.dart';
import '../../data/ytm_quick_access_store.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../widgets/account_settings_button.dart';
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

  void _playSongs(List<YtmTrack> songs, {bool shuffle = false}) {
    final playable = [
      for (final s in songs)
        if (s.isPlayable) s,
    ];
    if (playable.isEmpty) return;
    final queue = shuffle ? ([...playable]..shuffle()) : playable;
    unawaited(ref.read(playerControllerProvider.notifier).playQueue(queue));
    ref.read(playerOverlayControllerProvider).expand(showLyrics: false);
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

  Future<void> _togglePin(YtmTrack item) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final wasPinned = ref
        .read(ytmQuickAccessPinsProvider.notifier)
        .isPinned(item);
    final nowPinned = await ref
        .read(ytmQuickAccessPinsProvider.notifier)
        .togglePin(item);
    if (!mounted) return;
    if (nowPinned == wasPinned) {
      messenger?.showSnackBar(const SnackBar(content: Text('ピン止めの同期に失敗しました')));
      return;
    }
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          nowPinned
              ? '「${item.title}」をピン止めしました'
              : '「${item.title}」のピン止めを解除しました',
        ),
        duration: const Duration(seconds: 2),
      ),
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

    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 16,
        title: const Text(
          'ライブラリ',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        actions: [
          if (canEditYtmPlaylists(ref))
            IconButton(
              key: const Key('library_new_playlist_btn'),
              tooltip: '新しいプレイリスト',
              onPressed: _onCreatePlaylistPressed,
              icon: const Icon(Icons.add_rounded),
            ),
          IconButton(
            key: const Key('library_history_btn'),
            tooltip: '履歴',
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
                      pinnedKeys: pinnedKeys,
                      showHeader: true,
                    ),
                  ] else ...[
                    if (!authState.isSignedIn)
                      _buildEmptyNotice(
                        context,
                        'Google アカウントにログインすると、YouTube Music のライブラリが表示されます',
                      )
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
                            ? 'ライブラリに表示できる項目がありません'
                            : '${_filter!.label}に表示できる項目がありません',
                      )
                    else if (_isGridView)
                      _LibraryArtworkGrid(
                        tracks: sortedRemoteItems,
                        queueContext: [
                          for (final t in sortedRemoteItems)
                            if (t.isPlayable) t,
                        ],
                        pinnedKeys: pinnedKeys,
                        onLongPressPin: _togglePin,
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
                          onTogglePin: _togglePin,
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
                        ? (isLiquid
                              ? Colors.white.withValues(alpha: 0.90)
                              : Colors.white)
                        : Colors.white.withValues(
                            alpha: isLiquid ? 0.14 : 0.10,
                          ),
                    gradient: (_filter != f && isLiquid)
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
                          ? Colors.white
                          : Colors.white.withValues(
                              alpha: isLiquid ? 0.28 : 0.14,
                            ),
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
                            color: _filter == f
                                ? Colors.black
                                : Colors.white.withValues(alpha: 0.90),
                          ),
                          child: Text(f.label),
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
    final useServerSort = serverSortOptions.isNotEmpty;
    final currentLabel = useServerSort
        ? (_selectedServerSortLabel ?? serverSortOptions.first.label)
        : _localSort.label;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 10, 4),
      child: Row(
        children: [
          PopupMenuButton<Object>(
            key: const Key('library_sort_dropdown'),
            tooltip: '並び替え',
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
                        Expanded(child: Text(opt.label)),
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
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          IconButton(
            key: const Key('library_view_mode_toggle'),
            tooltip: _isGridView ? 'リスト表示に切替' : 'グリッド表示に切替',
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
                color: Colors.white.withValues(alpha: 0.88),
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
    required Set<String> pinnedKeys,
    bool showHeader = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'ダウンロード済み',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                if (downloadedTracks.isNotEmpty)
                  Text(
                    '${downloadedTracks.length}曲 • ${downloadsState.formattedTotalSize}',
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
              ],
            ),
          ),
        if (!downloadsState.smartSettings.enabled &&
            !downloadsState.smartSettings.bannerDismissed)
          _buildSmartDownloadCard(context, downloadsState),
        if (activeDownloads.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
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
                      'ダウンロード中: ${activeDownloads.first.track.title}${activeDownloads.length > 1 ? ' ほか${activeDownloads.length - 1}曲' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                  Text(
                    '${(activeDownloads.first.progress * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (downloadedTracks.isEmpty &&
            activeDownloads.isEmpty &&
            downloadsState.collections.isEmpty)
          _buildEmptyNotice(context, '曲メニューやプレイヤーのダウンロードボタンからオフライン保存できます')
        else ...[
          if (downloadedTracks.isNotEmpty)
            _buildPlayShufflePills(downloadedTracks),
          ...() {
            final groups = _groupDownloadedCollections(
              downloadedTracks,
              downloadsState,
            );
            if (_isGridView) {
              return [
                _DownloadedCollectionGrid(
                  groups: groups,
                  onOpenGroup: (group) =>
                      _showDownloadedCollectionSheet(context, group),
                ),
              ];
            }
            return [
              for (final group in groups)
                _DownloadedCollectionRow(
                  group: group,
                  onTap: () => _showDownloadedCollectionSheet(context, group),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Container(
        key: const Key('smart_downloads_setup_card'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'スマートダウンロード',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800, color: Colors.white),
            ),
            const SizedBox(height: 6),
            Text(
              '$_smartDraftMaxTracks 曲（約 $approxMb MB・音声のみ）',
              style: const TextStyle(fontSize: 13, color: Colors.white70),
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
            const Text(
              'アプリ起動時にお気に入りの曲やプレイリストを自動でオフライン保存します。曲数を選ぶだけであとは自動です。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: Colors.white60,
              ),
            ),
            const SizedBox(height: 10),
            const Row(
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 16,
                  color: Colors.white70,
                ),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'スマートダウンロードにはこのアイコンが付きます',
                    style: TextStyle(fontSize: 12, color: Colors.white70),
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
                  child: const Text('キャンセル'),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  key: const Key('smart_downloads_enable_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => unawaited(
                    ref
                        .read(downloadControllerProvider.notifier)
                        .setSmartDownloadsEnabled(
                          true,
                          maxTracks: _smartDraftMaxTracks,
                        ),
                  ),
                  child: const Text(
                    'オンにする',
                    style: TextStyle(fontWeight: FontWeight.w700),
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
      if (members.isEmpty && downloadingCount == 0) continue;
      for (final m in members) {
        claimedIds.add(m.videoId);
      }
      String? artUrl;
      for (final member in members) {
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
          title: col.title,
          artist: col.subtitle ?? '',
          isPlaylist: col.isPlaylist,
          isSmart: col.isSmart,
          isDownloading: downloadingCount > 0,
          totalExpectedCount: members.length + downloadingCount,
          browseId: col.id.startsWith('smart:') ? null : col.id,
          artworkUrl: artUrl,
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

  Future<void> _showDownloadedCollectionSheet(
    BuildContext context,
    _DownloadedCollectionGroup initialGroup,
  ) async {
    final initialIds = initialGroup.tracks.map((t) => t.videoId).toSet();
    await showLiquidGlassSheet<void>(
      context: context,
      builder: (sheetContext) {
        return Consumer(
          builder: (context, ref, _) {
            final downloads = ref.watch(downloadControllerProvider);
            final liveTracks = [
              for (final track in initialGroup.tracks)
                if (downloads.isDownloaded(track.videoId) &&
                    initialIds.contains(track.videoId))
                  track,
            ];
            final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
            final typeLabel = initialGroup.isPlaylist ? 'プレイリスト' : 'アルバム';
            final subtitle = initialGroup.artist.isNotEmpty
                ? '$typeLabel • ${initialGroup.artist} • ${liveTracks.length}曲'
                : '$typeLabel • ${liveTracks.length}曲';
            return ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                      child: Row(
                        children: [
                          _DownloadedCollectionArtwork(
                            group: initialGroup,
                            size: 56,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  initialGroup.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: Colors.white60,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (initialGroup.browseId != null)
                            IconButton(
                              tooltip: initialGroup.isPlaylist
                                  ? 'オンラインのプレイリストを開く'
                                  : 'オンラインのアルバムを開く',
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 20,
                              ),
                              onPressed: () {
                                Navigator.of(sheetContext).pop();
                                unawaited(
                                  showYtmBrowseSheet(
                                    this.context,
                                    title: initialGroup.title,
                                    browseId: initialGroup.browseId!,
                                    artworkUrl: initialGroup.artworkUrl,
                                    subtitle: initialGroup.artist,
                                    itemType: initialGroup.isPlaylist
                                        ? YtmItemType.playlist
                                        : YtmItemType.album,
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                    if (liveTracks.isNotEmpty)
                      _buildPlayShufflePills(liveTracks),
                    if (liveTracks.isEmpty)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 12, 16, 20),
                        child: Text(
                          'ダウンロード済みの楽曲はありません',
                          style: TextStyle(fontSize: 13, color: Colors.white60),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.only(bottom: 12),
                          itemCount: liveTracks.length,
                          itemBuilder: (context, index) {
                            return YtmTrackTile(
                              track: liveTracks[index],
                              queueContext: liveTracks,
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPlayShufflePills(List<YtmTrack> tracks) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: 'すべて再生',
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onPressed: () => _playSongs(tracks),
                icon: const Icon(
                  Icons.play_arrow_rounded,
                  size: 20,
                  color: Color(0xFFFF2D55),
                ),
                label: const Text(
                  '再生',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Tooltip(
              message: 'シャッフル再生',
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onPressed: () => _playSongs(tracks, shuffle: true),
                icon: const Icon(
                  Icons.shuffle_rounded,
                  size: 18,
                  color: Color(0xFFFF2D55),
                ),
                label: const Text(
                  'シャッフル',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyNotice(BuildContext context, String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Colors.white.withValues(alpha: 0.58)),
      ),
    );
  }
}

/// ライブラリ一覧の 1 行（ピン止め中バッジ・長押し／コレクション用ピン止めボタン付き）。
class _LibraryItemRow extends StatelessWidget {
  const _LibraryItemRow({
    required this.item,
    required this.queueContext,
    required this.isPinned,
    required this.onTogglePin,
  });

  final YtmTrack item;
  final List<YtmTrack> queueContext;
  final bool isPinned;
  final ValueChanged<YtmTrack> onTogglePin;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: () => onTogglePin(item),
      child: Stack(
        children: [
          Row(
            children: [
              Expanded(
                child: YtmTrackTile(track: item, queueContext: queueContext),
              ),
              if (item.isCollection)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: IconButton(
                    tooltip: isPinned ? 'ピン止めを解除' : 'ピン止め',
                    onPressed: () => onTogglePin(item),
                    icon: Icon(
                      isPinned
                          ? Icons.push_pin_rounded
                          : Icons.push_pin_outlined,
                      size: 19,
                      color: isPinned
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.48),
                    ),
                  ),
                ),
            ],
          ),
          if (isPinned)
            Positioned(
              left: 12,
              top: 4,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.push_pin_rounded,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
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

    return Scaffold(
      appBar: AppBar(title: const Text('履歴')),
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
                    'まだ再生履歴がありません。曲を再生するとここに記録されます',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: Colors.white.withValues(alpha: 0.6)),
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
    required this.onLongPressPin,
  });

  final List<YtmTrack> tracks;
  final List<YtmTrack> queueContext;
  final Set<String> pinnedKeys;
  final ValueChanged<YtmTrack> onLongPressPin;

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
                onLongPress: () => onLongPressPin(track),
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
    required this.onLongPress,
  });

  final YtmTrack track;
  final List<YtmTrack> queueContext;
  final double artworkSize;
  final bool isPinned;
  final VoidCallback onLongPress;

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

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final subtitle = track.artist.isNotEmpty
        ? track.artist
        : (track.subtitle ?? '');
    final offlineArtUrl = ref.watch(
      downloadControllerProvider.select(
        (s) => s.offlineArtworkUrlFor(track.videoId),
      ),
    );
    final artwork = YtmArtwork(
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
    );

    return TactileScaleTap(
      pressedScale: 0.96,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onLongPress: widget.onLongPress,
        onTap: () {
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
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                KeyedSubtree(key: _artworkKey, child: artwork),
                if (widget.isPinned)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.push_pin_rounded,
                        size: 13,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w700, color: Colors.white),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: Colors.white.withValues(alpha: 0.62)),
              ),
          ],
        ),
      ),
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

  int get displayCount => totalExpectedCount ?? tracks.length;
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

class _DownloadedCollectionRow extends StatelessWidget {
  const _DownloadedCollectionRow({required this.group, required this.onTap});

  final _DownloadedCollectionGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final typeLabel = group.isAutoDownloadedSongs
        ? '自動プレイリスト'
        : (group.isPlaylist ? 'プレイリスト' : 'アルバム');
    final subtitle = group.artist.isNotEmpty
        ? '$typeLabel • ${group.artist} • ${group.displayCount}曲'
        : '$typeLabel • ${group.displayCount}曲';
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            _DownloadedCollectionArtwork(
              group: group,
              size: 52,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(
                        group.isSmart
                            ? Icons.auto_awesome_outlined
                            : Icons.check_circle_rounded,
                        size: 13,
                        color: Colors.white60,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Colors.white60,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: Colors.white54,
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadedCollectionGrid extends StatelessWidget {
  const _DownloadedCollectionGrid({
    required this.groups,
    required this.onOpenGroup,
  });

  final List<_DownloadedCollectionGroup> groups;
  final ValueChanged<_DownloadedCollectionGroup> onOpenGroup;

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
              final typeLabel = group.isAutoDownloadedSongs
                  ? '自動プレイリスト'
                  : (group.isPlaylist ? 'プレイリスト' : 'アルバム');
              final subtitle = group.artist.isNotEmpty
                  ? '${group.artist} • ${group.displayCount}曲'
                  : '$typeLabel • ${group.displayCount}曲';
              return TactileScaleTap(
                pressedScale: 0.96,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onOpenGroup(group),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _DownloadedCollectionArtwork(
                        group: group,
                        size: artworkSize,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        group.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      Row(
                        children: [
                          Icon(
                            group.isSmart
                                ? Icons.auto_awesome_outlined
                                : Icons.check_circle_rounded,
                            size: 12,
                            color: Colors.white.withValues(alpha: 0.62),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: Colors.white.withValues(alpha: 0.62),
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
