import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/startup_splash_overlay.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../app/web_app_install_prompt.dart';

import 'package:go_router/go_router.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/download_queue_labels.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/audio_quality_provider.dart';
import '../../../settings/presentation/providers/general_settings_provider.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../data/ytm_playlist_api.dart';
import '../../data/ytm_quick_access_store.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import '../screens/ytm_collection_screen.dart';
import '../widgets/account_settings_button.dart';
import '../widgets/downloaded_mark.dart';
import '../widgets/explicit_badge.dart';
import '../widgets/library_collection_menu.dart';
import '../widgets/library_collection_row.dart';
import '../widgets/ytm_artwork.dart';
import '../widgets/ytm_browse_sheet.dart';
import '../widgets/ytm_playlist_actions.dart';
import '../widgets/ytm_menu_origin.dart';
import '../widgets/ytm_track_tile.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';

/// ライブラリのフィルタタグ（未選択 = null で全体表示）。
enum _LibraryFilter {
  downloads(keyName: 'downloads', browseId: null),
  playlists(keyName: 'playlists', browseId: 'FEmusic_liked_playlists'),
  songs(keyName: 'songs', browseId: 'FEmusic_liked_videos'),
  albums(keyName: 'albums', browseId: 'FEmusic_liked_albums'),
  artists(keyName: 'artists', browseId: 'FEmusic_library_corpus_track_artists'),
  profiles(keyName: 'profiles', browseId: 'FEmusic_library_corpus_artists');

  const _LibraryFilter({required this.keyName, required this.browseId});

  final String keyName;
  final String? browseId;
}

/// サーバー側ソート選択肢が無い場合のローカルソート。
enum _LocalLibrarySort { recent, titleAsc, titleDesc }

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
  Object? _remoteError;
  int _remoteGeneration = 0;
  int _manualRefreshDepth = 0;
  CancelToken? _remoteCancelToken;
  bool _sortSheetOpen = false;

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

  List<YtmTrack> _resolveRemoteItems(
    AsyncValue<List<YtmShelf>> accountLibraryAsync,
  ) {
    if (_remotePage != null) return _remotePage!.items;
    if (_filter != null) return const <YtmTrack>[];
    return [
      for (final shelf
          in accountLibraryAsync.asData?.value ?? const <YtmShelf>[])
        ...shelf.items,
    ];
  }

  Future<void> _fetchRemoteLibraryPage({
    String? continuation,
    String? selectedSortLabel,
    bool notifyOnFailure = false,
  }) async {
    final auth = ref.read(authControllerProvider);
    if (!auth.isSignedIn) {
      _remoteCancelToken?.cancel('signed_out');
      _remoteCancelToken = null;
      _remoteGeneration++;
      if (!auth.isLoading) {
        ref.read(libraryInitialRemoteStatusProvider.notifier).clearLoading();
      }
      setState(() {
        _remotePage = null;
        _selectedServerSortLabel = null;
        _loadingRemotePage = false;
        _remoteError = null;
      });
      return;
    }
    final filter = _filter;
    if (filter == _LibraryFilter.downloads) return;

    _remoteCancelToken?.cancel('reload');
    final token = CancelToken();
    _remoteCancelToken = token;
    final gen = ++_remoteGeneration;
    setState(() {
      _loadingRemotePage = true;
      _remoteError = null;
    });
    ref.read(libraryInitialRemoteStatusProvider.notifier).markLoading();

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
        _remoteError = null;
      });
      final currentAuth = ref.read(authControllerProvider);
      if (!currentAuth.isLoading && currentAuth.isSignedIn) {
        ref.read(libraryInitialRemoteStatusProvider.notifier).markSettled();
      }
    } catch (e) {
      if (!mounted || token.isCancelled || gen != _remoteGeneration) return;
      DeviceLog.write(
        'library',
        'fetchLibraryPage failed kind=${e.runtimeType}',
      );
      setState(() {
        _loadingRemotePage = false;
        _remoteError = e;
      });
      final currentAuth = ref.read(authControllerProvider);
      if (!currentAuth.isLoading && currentAuth.isSignedIn) {
        ref.read(libraryInitialRemoteStatusProvider.notifier).markSettled();
      }
      if (notifyOnFailure &&
          _resolveRemoteItems(ref.read(ytmAccountLibraryProvider)).isNotEmpty) {
        showAppMessage(
          context,
          localizeUserError(context.l10n, e),
          severity: AppMessageSeverity.error,
        );
      }
    }
  }

  Future<void> _retryRemoteLoad() async {
    final auth = ref.read(authControllerProvider);
    if (!auth.isSignedIn || _filter == _LibraryFilter.downloads) return;
    if (_filter == null) {
      _manualRefreshDepth++;
      try {
        await Future.wait([
          ref.read(ytmAccountLibraryProvider.notifier).refresh(),
          _fetchRemoteLibraryPage(),
        ]);
      } finally {
        _manualRefreshDepth--;
      }
    } else {
      await _fetchRemoteLibraryPage();
    }
  }

  void _onFilterTapped(_LibraryFilter tapped) {
    if (isWebRuntime && tapped == _LibraryFilter.downloads) return;
    final next = _filter == tapped ? null : tapped;
    _remoteCancelToken?.cancel('filter_changed');
    _remoteCancelToken = null;
    _remoteGeneration++;
    setState(() {
      _filter = next;
      _remotePage = null;
      _selectedServerSortLabel = null;
      _loadingRemotePage = false;
      _remoteError = null;
      _localSort = _LocalLibrarySort.recent;
    });
    final auth = ref.read(authControllerProvider);
    if (next != _LibraryFilter.downloads && auth.isSignedIn) {
      unawaited(_fetchRemoteLibraryPage());
    } else if (!auth.isLoading) {
      ref.read(libraryInitialRemoteStatusProvider.notifier).markSettled();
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
    // ルーターの `/history` として開き、プレイヤーとタブバーの配置を
    // プレイリスト・アーティスト画面と同じサブ画面の形にそろえる（#76）。
    // ルーターの外（画面単体の表示）では従来どおり直接開く。
    if (GoRouter.maybeOf(context) != null) {
      unawaited(context.push(LibraryHistoryScreen.routePath));
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const LibraryHistoryScreen()),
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
          final scopeOrSignInChanged = prev.$1 != next.$1 || prev.$2 != next.$2;
          if (scopeOrSignInChanged) {
            _remoteCancelToken?.cancel('auth_changed');
            _remoteCancelToken = null;
            _remoteGeneration++;
            setState(() {
              _remotePage = null;
              _selectedServerSortLabel = null;
              _loadingRemotePage = false;
              _remoteError = null;
            });
          }
          unawaited(_fetchRemoteLibraryPage());
        }
      },
    );
    ref.listen(ytmAccountLibraryProvider, (prev, next) {
      if (_manualRefreshDepth > 0) return;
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

    final miniPlayerCount = ref.watch(miniPlayerCountProvider);
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: true,
          miniPlayerCount: miniPlayerCount,
        ) +
        MediaQuery.paddingOf(context).bottom;

    final downloadedTracks = downloadsState.downloadedTracks;

    final remoteItems = _resolveRemoteItems(accountLibraryAsync);
    final accountLibraryLoading =
        _filter == null &&
        accountLibraryAsync.isLoading &&
        !accountLibraryAsync.hasError;
    final effectiveError =
        _remoteError ??
        (_filter == null && _remotePage == null
            ? accountLibraryAsync.error
            : null);
    final serverSortOptions = _filter == _LibraryFilter.downloads
        ? const <YtmLibrarySortOption>[]
        : (_remotePage?.sortOptions ?? const <YtmLibrarySortOption>[]);

    final isDownloadsOnly =
        !isWebRuntime && _filter == _LibraryFilter.downloads;
    final hideExplicit = ref.watch(hideExplicitProvider);
    final sortedDownloads = _applySortAndPins(
      downloadedTracks,
      pinnedKeys,
      applyLocalSort: true,
    );
    final sortedRemoteItems = filterExplicitTracks(
      _applySortAndPins(
        remoteItems,
        pinnedKeys,
        applyLocalSort: serverSortOptions.isEmpty,
      ),
      hideExplicit: hideExplicit,
    );
    final remotePlayableQueue = [
      for (final t in sortedRemoteItems)
        if (t.isPlayable) t,
    ];

    final l10n = context.l10n;
    final isTvMode = ref.watch(isTvModeProvider);

    Future<void> refreshLibrary() async {
      final history = ref
          .read(playerControllerProvider.notifier)
          .refreshPlaybackHistory();
      if (ref.read(authControllerProvider).isSignedIn) {
        _manualRefreshDepth++;
        try {
          await Future.wait([
            ref.read(ytmAccountLibraryProvider.notifier).refresh(),
            _fetchRemoteLibraryPage(notifyOnFailure: true),
          ]);
        } finally {
          _manualRefreshDepth--;
        }
      }
      await history;
    }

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
          if (isTvMode)
            IconButton(
              key: const Key('library_tv_refresh_btn'),
              tooltip: l10n.commonRefresh,
              onPressed: () => unawaited(refreshLibrary()),
              icon: const Icon(Icons.refresh_rounded),
            ),
          if (showsYtmPlaylistAddActions(ref))
            IconButton(
              key: const Key('library_new_playlist_btn'),
              tooltip: l10n.libraryNewPlaylistTooltip,
              onPressed: _onCreatePlaylistPressed,
              icon: const Icon(Icons.add_rounded),
            ),
          if (!isWebRuntime)
            IconButton(
              key: const Key('library_history_btn'),
              tooltip: l10n.libraryHistoryTooltip,
              onPressed: _openHistoryScreen,
              icon: const Icon(Icons.history_rounded),
            ),
          const AccountSettingsButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        left: isTvMode,
        right: isTvMode,
        child: RefreshIndicator(
          onRefresh: refreshLibrary,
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
                        recentTracks: playerState.recentTracks,
                        pinnedKeys: pinnedKeys,
                      ),
                    ] else ...[
                      if (!authState.isSignedIn)
                        isWebRuntime
                            ? _buildWebAppNotice(context)
                            : _buildEmptyNotice(
                                context,
                                l10n.librarySignInNotice,
                              )
                      else if ((_loadingRemotePage || accountLibraryLoading) &&
                          remoteItems.isEmpty)
                        const Padding(
                          key: ValueKey('library_account_loading'),
                          padding: EdgeInsets.symmetric(vertical: 28),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (remoteItems.isEmpty && effectiveError != null)
                        AppErrorState(
                          key: const ValueKey('library_account_error'),
                          icon: Icons.cloud_off_rounded,
                          message: l10n.libraryLoadFailed,
                          detail: localizeUserError(l10n, effectiveError),
                          retryTooltip: l10n.commonRetry,
                          retryButtonKey: const Key('library_retry_btn'),
                          onRetry: () => unawaited(_retryRemoteLoad()),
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
                          queueContext: remotePlayableQueue,
                          pinnedKeys: pinnedKeys,
                        )
                      else
                        for (final item in sortedRemoteItems)
                          _LibraryItemRow(
                            item: item,
                            queueContext: remotePlayableQueue,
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
    // 各チップはタップ領域の高さ 44（見た目のピルは従来の高さのまま中央）。
    // 上下の余白を減らして、ピルの位置と行の高さをほぼ従来どおりに保つ。
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final f in _LibraryFilter.values)
              if (!isWebRuntime || f != _LibraryFilter.downloads) ...[
                MinTapTarget(
                  onTap: () => _onFilterTapped(f),
                  semanticLabel: _libraryFilterLabel(context.l10n, f),
                  selected: _filter == f,
                  child: TactileScaleTap(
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
                                color: _filter == f
                                    ? selectedFg
                                    : surface.fg(0.90),
                              ),
                              child: Text(_libraryFilterLabel(context.l10n, f)),
                            ),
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

  Future<void> _openSortSheet(
    List<YtmLibrarySortOption> serverSortOptions,
  ) async {
    if (_sortSheetOpen) return;
    _sortSheetOpen = true;
    final openingFilter = _filter;
    final openingGeneration = _remoteGeneration;
    final l10n = context.l10n;
    final useServerSort = serverSortOptions.isNotEmpty;
    final currentLabel = useServerSort
        ? (_selectedServerSortLabel ?? serverSortOptions.first.label)
        : _localSortLabel(l10n, _localSort);
    final options = useServerSort
        ? [
            for (var i = 0; i < serverSortOptions.length; i++)
              LiquidGlassOptionItem<Object>(
                key: Key('library_sort_option_$i'),
                value: serverSortOptions[i],
                label: serverSortOptions[i].label,
                selected: serverSortOptions[i].label == currentLabel,
              ),
          ]
        : [
            for (var i = 0; i < _LocalLibrarySort.values.length; i++)
              LiquidGlassOptionItem<Object>(
                key: Key('library_sort_option_$i'),
                value: _LocalLibrarySort.values[i],
                label: _localSortLabel(l10n, _LocalLibrarySort.values[i]),
                selected: _LocalLibrarySort.values[i] == _localSort,
              ),
          ];

    Object? selected;
    try {
      selected = await showLiquidGlassOptionSheet<Object>(
        context: context,
        sheetKey: const Key('library_sort_sheet'),
        title: l10n.librarySortTooltip,
        options: options,
        lowPowerMode: ref.read(effectiveLowPowerProvider),
      );
    } finally {
      _sortSheetOpen = false;
    }

    if (!mounted ||
        selected == null ||
        _filter != openingFilter ||
        _remoteGeneration != openingGeneration) {
      return;
    }

    final chosen = selected;
    if (chosen is YtmLibrarySortOption) {
      if (chosen.continuationToken != null) {
        unawaited(
          _fetchRemoteLibraryPage(
            continuation: chosen.continuationToken,
            selectedSortLabel: chosen.label,
            notifyOnFailure: true,
          ),
        );
      } else {
        setState(() => _selectedServerSortLabel = chosen.label);
      }
    } else if (chosen is _LocalLibrarySort) {
      setState(() => _localSort = chosen);
    }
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
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 10, 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Tooltip(
              message: l10n.librarySortTooltip,
              child: Semantics(
                button: true,
                label: '${l10n.librarySortTooltip}: $currentLabel',
                excludeSemantics: true,
                child: InkWell(
                  key: const Key('library_sort_dropdown'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => unawaited(_openSortSheet(serverSortOptions)),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: kMinTapTarget,
                      minHeight: kMinTapTarget,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              currentLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: context.kotoneTheme.foreground,
                                  ),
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
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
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
    required List<YtmTrack> recentTracks,
    required Set<String> pinnedKeys,
  }) {
    // キュー要約と手動失敗を見せる。手動の実行中・待機中は曲ごとの行、
    // スマートは合計件数の 1 行に留め、歌詞タスクは含めない。
    // 手動失敗の既存行はそのまま残し、要約には含めない。
    final queue = downloadsState.downloadQueue;
    final manualQueue = [
      for (final entry in queue)
        if (entry.priority.isManual) entry,
    ];
    final smartQueueCount = queue
        .where((entry) => entry.priority == DownloadPriority.smart)
        .length;
    final manualFailures = [
      for (final task in downloadsState.activeTasks.values)
        if (task.status == DownloadTaskStatus.failed && task.priority.isManual)
          task,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!downloadsState.smartSettings.enabled &&
            !downloadsState.smartSettings.bannerDismissed)
          _buildSmartDownloadCard(context, downloadsState),
        for (final entry in manualQueue)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Container(
              key: Key('download_queue_${entry.track.videoId}'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: context.kotoneTheme.fill(0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.kotoneTheme.hairline(0.10)),
              ),
              child: Row(
                children: [
                  if (entry.isRunning)
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: entry.progress > 0.02 ? entry.progress : null,
                      ),
                    )
                  else
                    Icon(
                      Icons.schedule_rounded,
                      size: 18,
                      color: context.kotoneTheme.fg(0.70),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${entry.track.title} · '
                      '${downloadQueueStatusLabel(context.l10n, entry)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.kotoneTheme.fg(0.70),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (smartQueueCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Container(
              key: const Key('download_queue_smart_summary'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: context.kotoneTheme.fill(0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.kotoneTheme.hairline(0.10)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.auto_awesome_outlined,
                    size: 18,
                    color: context.kotoneTheme.fg(0.70),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      smartDownloadQueueSummaryLabel(
                        context.l10n,
                        count: smartQueueCount,
                        holdReason: downloadsState.smartHold,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.kotoneTheme.fg(0.70),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        for (final task in manualFailures)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: AppInlineMessageBanner(
              key: Key('download_failed_${task.track.videoId}'),
              severity: AppMessageSeverity.error,
              message:
                  '${task.track.title} · ${context.l10n.downloadsLyricsFailed}',
              maxLines: 1,
              trailing: TextButton(
                key: Key('download_retry_${task.track.videoId}'),
                style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                onPressed: () => unawaited(
                  ref
                      .read(downloadControllerProvider.notifier)
                      .downloadTrack(task.track),
                ),
                child: Text(context.l10n.commonRetry),
              ),
            ),
          ),
        // ダウンロード済みが無くてもキュー要約は出し、空表示と併存させる
        if (downloadedTracks.isEmpty && downloadsState.collections.isEmpty)
          _buildEmptyNotice(context, context.l10n.libraryDownloadsEmpty)
        else ...[
          ...() {
            final groups = _groupDownloadedCollections(
              downloadedTracks,
              downloadsState,
              recentTracks,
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
    final localeName = context.l10n.localeName;
    final estimate = formatStorageBytes(
      localeName,
      downloadsState.estimateOfflineMixBytes(
        maxTracks: _smartDraftMaxTracks,
        highQuality: ref.watch(audioQualityProvider) == AudioQuality.high,
      ),
    );
    final smartUsage = downloadsState.smartUsage;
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
                estimate,
              ),
              style: TextStyle(fontSize: 13, color: surface.fg(0.70)),
            ),
            if (smartUsage.count > 0) ...[
              const SizedBox(height: 4),
              Text(
                context.l10n.smartDownloadsUsage(
                  smartUsage.count,
                  formatStorageBytes(localeName, smartUsage.bytes),
                ),
                key: const Key('smart_downloads_card_usage_row'),
                style: TextStyle(fontSize: 13, color: surface.fg(0.70)),
              ),
            ],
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
            // 長い訳・大きい文字では折り返す
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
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

  /// グループ組み立て。取り込み判定は保存コレクションを先に処理し、
  /// 表示順は最近再生 → ダウンロードミックス → ダウンロードした曲 →
  /// 保存コレクション／アルバム集約（従来順）に並べ替える。最近再生は
  /// 表示専用で取り込み判定に参加しない（同じ曲が他リストにも出る）。
  List<_DownloadedCollectionGroup> _groupDownloadedCollections(
    List<YtmTrack> tracks,
    DownloadsState downloadsState,
    List<YtmTrack> recentTracks,
  ) {
    final trackById = <String, YtmTrack>{
      for (final track in tracks) track.videoId: track,
    };
    final claimedIds = <String>{};
    _DownloadedCollectionGroup? mixGroup;
    final savedGroups = <_DownloadedCollectionGroup>[];
    final albumGroups = <_DownloadedCollectionGroup>[];
    _DownloadedCollectionGroup? downloadedSongsGroup;

    // 1. プレイリスト・アルバム単位で一括ダウンロードされたコレクションを取り込む
    final savedCollections = downloadsState.collections.values.toList()
      ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final col in savedCollections) {
      final members = <YtmTrack>[];
      var downloadingCount = 0;
      var hasRunningTask = false;
      for (final id in col.trackIds) {
        final track = trackById[id];
        if (track != null) {
          members.add(track);
        } else if (downloadsState.isDownloading(id)) {
          downloadingCount++;
          if (downloadsState.isRunning(id)) {
            hasRunningTask = true;
          }
        }
      }
      // 曲の情報を持つ手動のまとまりは、保存済みの曲が無くても出す（開ける）
      if (members.isEmpty && downloadingCount == 0 && !col.isPersistentManual) {
        continue;
      }
      for (final m in members) {
        claimedIds.add(m.videoId);
      }
      final artUrl = downloadsState.collectionArtworkUrlFor(
        col.id,
        onlineArtworkUrl: col.artworkUrl,
        memberArtworkUrls: [
          for (final member in members) ...[
            downloadsState.offlineArtworkUrlFor(member.videoId),
            member.artworkUrl,
          ],
          for (final id in col.trackIds)
            downloadsState.activeTasks[id]?.track.artworkUrl,
        ],
      );
      final isMix = col.id == smartOfflineMixCollectionId;
      final group = _DownloadedCollectionGroup(
        key: 'col:${col.id}',
        kind: isMix
            ? DownloadedCollectionGroupKind.downloadMix
            : DownloadedCollectionGroupKind.savedCollection,
        title: isMix ? context.l10n.smartOfflineMixTitle : col.title,
        artist: col.subtitle ?? '',
        isPlaylist: col.isPlaylist,
        isSmart: col.isSmart,
        isDownloading: hasRunningTask,
        isWaiting: downloadingCount > 0 && !hasRunningTask,
        totalExpectedCount: members.length + downloadingCount,
        browseId: col.browseId.isEmpty ? null : col.browseId,
        recordId: col.id,
        // ミックスは同梱アセット最優先（代表曲ジャケットへ戻らない）
        artworkUrl: isMix ? downloadMixArtworkAsset : artUrl,
        onlineArtworkUrl: isMix ? null : col.artworkUrl,
        tracks: List.unmodifiable(members),
      );
      if (isMix) {
        mixGroup = group;
      } else {
        savedGroups.add(group);
      }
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
        albumGroups.add(
          _DownloadedCollectionGroup(
            key: 'alb:$key',
            kind: DownloadedCollectionGroupKind.albumGroup,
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

    // 3. 単体でダウンロードした曲は「ダウンロードした曲」プレイリストに自動集約。
    //    単体曲が無く待機中単曲だけの場合はグループを出さず、キュー要約で見せる。
    if (singleTracks.isNotEmpty) {
      var hasRunningSingle = false;
      var hasWaitingSingle = false;
      for (final task in downloadsState.activeTasks.values) {
        if (task.priority != DownloadPriority.singleManual) continue;
        if (task.status == DownloadTaskStatus.downloading) {
          hasRunningSingle = true;
        } else if (task.status == DownloadTaskStatus.queued) {
          hasWaitingSingle = true;
        }
      }
      downloadedSongsGroup = _DownloadedCollectionGroup(
        key: 'downloaded_singles',
        kind: DownloadedCollectionGroupKind.downloadedSongs,
        title: context.l10n.libraryDownloadedSongs,
        artist: '',
        isPlaylist: true,
        isDownloading: hasRunningSingle,
        isWaiting: !hasRunningSingle && hasWaitingSingle,
        artworkUrl: downloadedSongsArtworkAsset,
        tracks: List.unmodifiable(singleTracks),
      );
    }

    // 4. 最近再生した曲（表示専用）。合流後の最近再生のうちダウンロード
    //    済みだけを最近再生順に出し、他リストから曲を取り除かない。
    final recentDownloaded = recentlyPlayedDownloadedTracks(
      recentTracks: recentTracks,
      items: downloadsState.items,
    );
    final recentGroup = recentDownloaded.isEmpty
        ? null
        : _DownloadedCollectionGroup(
            key: 'recently_played_downloads',
            kind: DownloadedCollectionGroupKind.recentlyPlayed,
            title: context.l10n.homeRecentlyPlayed,
            artist: '',
            isPlaylist: true,
            artworkUrl: recentlyPlayedArtworkAsset,
            tracks: List.unmodifiable(recentDownloaded),
          );

    return [
      ?recentGroup,
      ?mixGroup,
      ?downloadedSongsGroup,
      ...savedGroups,
      ...albumGroups,
    ];
  }

  /// 保存したまとまりを、プレイリストと同じ画面で開く。
  void _openDownloadedGroup(_DownloadedCollectionGroup group) {
    unawaited(
      context.push(
        '/browse',
        extra: YtmCollectionRouteArgs(
          title: group.title,
          browseId: group.browseId ?? '',
          artworkUrl:
              group.kind.artworkAsset ??
              group.onlineArtworkUrl ??
              group.artworkUrl,
          subtitle: group.artist.isEmpty ? null : group.artist,
          isPlaylist: group.isPlaylist,
          downloadedCollectionId: group.recordId,
          downloadedTrackIds: group.recordId == null
              ? [for (final t in group.tracks) t.videoId]
              : null,
          downloadedGroupKind: group.kind,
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
      artworkUrl:
          group.kind.artworkAsset ?? group.onlineArtworkUrl ?? group.artworkUrl,
      downloadedCollectionId: group.recordId,
      localTrackIds: [for (final t in group.tracks) t.videoId],
      fromDownloads: true,
      isSmart: group.isSmart,
      downloadedGroupKind: group.kind,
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

  Widget _buildWebAppNotice(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      key: const Key('library_web_app_notice'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.webLibraryAppOnlyNotice,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: context.kotoneTheme.fg(0.68)),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('library_web_get_app_btn'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(kMinTapTarget, kMinTapTarget),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: () => unawaited(launchKotoneDownloadPage()),
            icon: const Icon(Icons.install_mobile_rounded, size: 18),
            label: Text(l10n.webGetAppAction),
          ),
        ],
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
          borderRadius: BorderRadius.circular(item.isArtist ? 26 : 8),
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
            isPodcastShow: item.isPodcastShow,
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
class LibraryHistoryScreen extends ConsumerWidget {
  const LibraryHistoryScreen({super.key});

  /// ルーター上のパス。
  static const routePath = '/history';

  @override
  Widget build(BuildContext context, WidgetRef ref) => YtmHistoryScope(
    title: context.l10n.libraryHistoryTitle,
    child: _buildPage(context, ref),
  );

  Widget _buildPage(BuildContext context, WidgetRef ref) {
    final hideExplicit = ref.watch(hideExplicitProvider);
    final playerState = ref.watch(playerControllerProvider);
    final recentTracks = filterExplicitTracks(
      playerState.recentTracks,
      hideExplicit: hideExplicit,
    );
    final bottomInset =
        PlayerArtworkLayout.floatingBottomInset(
          isMainTabRoute: false,
          miniPlayerCount: ref.watch(miniPlayerCountProvider),
        ) +
        MediaQuery.paddingOf(context).bottom;

    final l10n = context.l10n;
    final isTvMode = ref.watch(isTvModeProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.libraryHistoryTitle)),
      body: SafeArea(
        top: false,
        bottom: false,
        left: isTvMode,
        right: isTvMode,
        child: RefreshIndicator(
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
                  // 選んだ 1 曲だけをキューにする（続きは自動再生）
                  itemBuilder: (context, index) => YtmTrackTile(
                    track: recentTracks[index],
                    queueContext: [recentTracks[index]],
                  ),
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
          isPodcastShow: track.isPodcastShow,
        ),
      );
      return;
    }
    if (!track.isPlayable) return;
    if (track.isEpisode) {
      unawaited(showYtmEpisode(context, track));
      return;
    }
    final effectiveQueue = widget.queueContext.isNotEmpty
        ? widget.queueContext
        : [track];
    // The list may hold the same song more than once.
    var startIndex = effectiveQueue.indexWhere((t) => identical(t, track));
    if (startIndex < 0) {
      startIndex = effectiveQueue.indexWhere((t) => t.videoId == track.videoId);
    }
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
    final showExplicit = track.isExplicit && track.isPlayable;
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
      leadingMark: showExplicit
          ? ExplicitBadge(
              size: 12,
              backgroundColor: context.kotoneTheme.fg(0.62),
            )
          : null,
      isPinned: widget.isPinned,
      onTap: _onTap,
      onLongPressAt: _openMenu,
    );
  }
}

class _DownloadedCollectionGroup {
  const _DownloadedCollectionGroup({
    required this.key,
    required this.kind,
    required this.title,
    required this.artist,
    required this.isPlaylist,
    required this.tracks,
    this.isSmart = false,
    this.isDownloading = false,
    this.isWaiting = false,
    this.totalExpectedCount,
    this.browseId,
    this.artworkUrl,
    this.recordId,
    this.onlineArtworkUrl,
  });

  final String key;
  final DownloadedCollectionGroupKind kind;
  final String title;
  final String artist;
  final bool isPlaylist;
  final bool isSmart;
  final bool isDownloading;
  final bool isWaiting;
  final int? totalExpectedCount;
  final String? browseId;
  final String? artworkUrl;
  final List<YtmTrack> tracks;

  /// 保存の記録の ID（記録の無い自動のまとまりは null）。
  final String? recordId;

  /// 本家の画像の URL（オンラインで開くとき・ピン止めに使う）。
  final String? onlineArtworkUrl;

  int get displayCount => totalExpectedCount ?? tracks.length;

  /// ピン止めのキー（本家にある手動のまとまりだけ。最近再生・ミックス・
  /// ダウンロードした曲など自動のまとまりは対象外）。
  String? get pinKey =>
      kind == DownloadedCollectionGroupKind.savedCollection &&
          recordId != null &&
          browseId != null &&
          !isSmart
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
    // 3 リストは同梱アセットを最優先し、行・グリッドで同じ意匠にする
    final Widget base = YtmArtwork(
      artworkUrl: group.kind.artworkAsset ?? group.artworkUrl,
      size: size,
      borderRadius: borderRadius,
      fallbackIcon: group.isPlaylist
          ? Icons.queue_music_rounded
          : Icons.album_rounded,
    );

    if (!group.isDownloading && !group.isWaiting) return base;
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
          if (group.isDownloading)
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
            )
          else
            Icon(
              Icons.schedule_rounded,
              size: badgeSize * 0.85,
              color: Colors.white,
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

String _downloadedGroupTypeLabel(
  AppLocalizations l10n,
  _DownloadedCollectionGroup group,
) =>
    group.kind == DownloadedCollectionGroupKind.recentlyPlayed ||
        group.kind == DownloadedCollectionGroupKind.downloadedSongs
    ? l10n.libraryAutoPlaylist
    : (group.isPlaylist ? l10n.searchFilterPlaylists : l10n.searchFilterAlbums);

String _downloadedGroupSubtitle(
  AppLocalizations l10n,
  _DownloadedCollectionGroup group,
) {
  final typeLabel = _downloadedGroupTypeLabel(l10n, group);
  return group.artist.isNotEmpty
      ? l10n.libraryGroupSubtitleArtist(
          group.displayCount,
          typeLabel,
          group.artist,
        )
      : l10n.libraryGroupSubtitle(group.displayCount, typeLabel);
}

/// ダウンロード種別マーク。最近再生は保存済み曲だけの表示専用リストの
/// ため付けない。
DownloadedMark? _downloadedGroupMark(
  BuildContext context,
  _DownloadedCollectionGroup group, {
  required double size,
  required Color color,
}) => group.kind == DownloadedCollectionGroupKind.recentlyPlayed
    ? null
    : DownloadedMark(
        kind: group.isSmart
            ? DownloadedMarkKind.smart
            : DownloadedMarkKind.manual,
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
    final subtitle = _downloadedGroupSubtitle(context.l10n, group);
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
              // 行と同じ「種類 • アーティスト • 曲数」
              final subtitle = _downloadedGroupSubtitle(context.l10n, group);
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
