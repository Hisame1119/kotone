import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../station/presentation/controllers/station_controller.dart';
import '../../../update/presentation/providers/update_providers.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../widgets/tv_focusable.dart';
import 'tv_home_view.dart';
import 'tv_now_playing_view.dart';
import 'tv_phone_login_view.dart';
import 'tv_stations_view.dart';
import 'tv_settings_view.dart';

/// Top-level destinations in the Google TV side rail.
enum TvNavTab { stations, home, nowPlaying, settings }

/// Dedicated 10-foot Google TV shell operated exclusively with D-pad, OK, and
/// Back. Launches directly into Stations with initial focus on the side rail.
class TvAppShell extends ConsumerStatefulWidget {
  const TvAppShell({super.key});

  @override
  ConsumerState<TvAppShell> createState() => _TvAppShellState();
}

class _TvAppShellState extends ConsumerState<TvAppShell> {
  TvNavTab _tab = TvNavTab.stations;
  TvNavTab _previousTab = TvNavTab.stations;
  YtmTrack? _activeCollection;
  bool _showingPhoneLogin = false;
  bool _lyricsFullscreen = false;

  final FocusNode _railFocusGroupNode = FocusNode(
    debugLabel: 'tv_rail_group',
    skipTraversal: true,
  );
  final FocusNode _contentFocusGroupNode = FocusNode(
    debugLabel: 'tv_content_group',
    skipTraversal: true,
  );
  late final Map<TvNavTab, FocusNode> _railFocusNodes = {
    for (final tab in TvNavTab.values)
      tab: FocusNode(debugLabel: 'tv_rail_${tab.name}'),
  };

  @override
  void dispose() {
    for (final node in _railFocusNodes.values) {
      node.dispose();
    }
    _railFocusGroupNode.dispose();
    _contentFocusGroupNode.dispose();
    super.dispose();
  }

  void _focusContentFirst() {
    final target = _contentFocusGroupNode.traversalDescendants.firstWhere(
      (n) => n.canRequestFocus && !n.skipTraversal,
      orElse: () => _contentFocusGroupNode,
    );
    if (target != _contentFocusGroupNode) {
      target.requestFocus();
    }
  }

  void _selectTab(TvNavTab next) {
    setState(() {
      if (next == TvNavTab.nowPlaying && _tab != TvNavTab.nowPlaying) {
        _previousTab = _tab;
      }
      _tab = next;
      _activeCollection = null;
      _showingPhoneLogin = false;
      if (next != TvNavTab.nowPlaying) {
        _lyricsFullscreen = false;
      }
    });
  }

  void _openNowPlaying() {
    _selectTab(TvNavTab.nowPlaying);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusContentFirst();
    });
  }

  void _focusCurrentRailItem() {
    _railFocusNodes[_tab]?.requestFocus();
  }

  Future<void> _handleBackPressed() async {
    // 1. Sub-screens pop back to their parent tab.
    if (_activeCollection != null) {
      setState(() => _activeCollection = null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusContentFirst();
      });
      return;
    }
    if (_showingPhoneLogin) {
      setState(() => _showingPhoneLogin = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusContentFirst();
      });
      return;
    }

    // 2. Exit lyrics fullscreen back to 2-pane Now Playing.
    if (_tab == TvNavTab.nowPlaying && _lyricsFullscreen) {
      setState(() => _lyricsFullscreen = false);
      return;
    }

    // 3. Leave Now Playing back to the previous tab while keeping audio playing.
    if (_tab == TvNavTab.nowPlaying) {
      setState(() => _tab = _previousTab);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusCurrentRailItem();
      });
      return;
    }

    // 4. If focus is in the main content area, return focus to the side rail.
    if (!_railFocusGroupNode.hasFocus) {
      _focusCurrentRailItem();
      return;
    }

    // 5. Focus is already on the side rail: confirm exiting the TV app.
    await _showExitConfirmation();
  }

  Future<void> _showExitConfirmation() async {
    final l10n = context.l10n;
    final exit = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final surface = ctx.kotoneTheme;
        return Dialog(
          key: const Key('tv_exit_confirm_dialog'),
          backgroundColor: surface.sheetBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: surface.hairline(0.18)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.tvExitDialogTitle,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: surface.foreground,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.tvExitDialogMessage,
                    style: TextStyle(fontSize: 15, color: surface.fg(0.78)),
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      TvActionButton(
                        key: const Key('tv_exit_cancel_btn'),
                        autofocus: true,
                        icon: Icons.close_rounded,
                        label: l10n.commonCancel,
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                      TvActionButton(
                        key: const Key('tv_exit_confirm_btn'),
                        primary: true,
                        icon: Icons.exit_to_app_rounded,
                        label: l10n.tvExitConfirm,
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (exit == true) {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final authState = ref.watch(authControllerProvider);
    final stationPlaying = ref.watch(
      stationControllerProvider.select((s) => s.isActive),
    );
    final songPlaying = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack != null),
    );
    final hasActivePlayback = stationPlaying || songPlaying;
    final pkgInfo = ref.watch(packageInfoProvider).asData?.value;

    // Route live/station items chosen from Home directly into the TV station
    // player and Now Playing tab.
    ref.listen<StationOpenRequest?>(stationOpenRequestProvider, (prev, next) {
      if (next == null || prev?.serial == next.serial) return;
      unawaited(
        ref.read(stationControllerProvider.notifier).openAndPlay(next.track),
      );
      _openNowPlaying();
    });

    final size = MediaQuery.sizeOf(context);
    final horizontalOverscan = (size.width * 0.035).clamp(16.0, 48.0);
    final verticalOverscan = (size.height * 0.035).clamp(12.0, 32.0);
    final railWidth = size.width >= 1000 ? 228.0 : 190.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleBackPressed());
        }
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              unawaited(_handleBackPressed()),
          const SingleActivator(LogicalKeyboardKey.goBack): () =>
              unawaited(_handleBackPressed()),
        },
        child: Scaffold(
          key: const Key('tv_app_shell'),
          backgroundColor: surface.scaffoldBg,
          body: SafeArea(
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: horizontalOverscan,
                vertical: verticalOverscan,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: railWidth,
                    child: Focus(
                      focusNode: _railFocusGroupNode,
                      skipTraversal: true,
                      canRequestFocus: false,
                      child: FocusTraversalGroup(
                        policy: WidgetOrderTraversalPolicy(),
                        child: _buildSideRail(
                          context,
                          surface: surface,
                          l10n: l10n,
                          hasActivePlayback: hasActivePlayback,
                          signedInLabel: authState.isSignedIn
                              ? (authState
                                            .credentials
                                            ?.accountName
                                            ?.isNotEmpty ==
                                        true
                                    ? authState.credentials!.accountName!
                                    : l10n.accountSignedInFallback)
                              : l10n.tvAccountSignedOut,
                          versionLabel: pkgInfo?.version,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Focus(
                      focusNode: _contentFocusGroupNode,
                      skipTraversal: true,
                      canRequestFocus: false,
                      child: FocusTraversalGroup(
                        policy: ReadingOrderTraversalPolicy(),
                        child: _buildMainContent(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSideRail(
    BuildContext context, {
    required KotoneSurfaceTheme surface,
    required AppLocalizations l10n,
    required bool hasActivePlayback,
    required String signedInLabel,
    required String? versionLabel,
  }) {
    final items = <(TvNavTab, IconData, String, bool)>[
      (TvNavTab.stations, Icons.radio_rounded, l10n.stationTitle, false),
      (TvNavTab.home, Icons.home_rounded, l10n.navHome, false),
      (
        TvNavTab.nowPlaying,
        Icons.graphic_eq_rounded,
        l10n.tvNavNowPlaying,
        hasActivePlayback,
      ),
      (TvNavTab.settings, Icons.settings_rounded, l10n.settingsTitle, false),
    ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface.surface.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: surface.hairline(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 8, 16),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(
                    'assets/branding/app_icon.png',
                    width: 30,
                    height: 30,
                    errorBuilder: (_, _, _) => Icon(
                      Icons.music_note_rounded,
                      color: surface.accent,
                      size: 28,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Kotone',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: surface.foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final (tab, icon, label, showDot) = items[index];
                final selected = _tab == tab;
                return TvFocusable(
                  key: Key('tv_rail_${tab.name}'),
                  focusNode: _railFocusNodes[tab],
                  autofocus: tab == TvNavTab.stations,
                  selected: selected,
                  semanticLabel: label,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  onPressed: () => _selectTab(tab),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 22,
                        color: selected ? surface.accent : surface.fg(0.82),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: surface.foreground,
                          ),
                        ),
                      ),
                      if (showDot)
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: surface.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Divider(color: surface.hairline(0.12), height: 1),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  signedInLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: surface.fg(0.72)),
                ),
                if (versionLabel != null)
                  Text(
                    'v$versionLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: surface.fg(0.45)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainContent() {
    if (_showingPhoneLogin) {
      return TvPhoneLoginView(
        onCompleted: () => setState(() => _showingPhoneLogin = false),
        onCancel: () => setState(() => _showingPhoneLogin = false),
      );
    }
    if (_activeCollection != null) {
      return TvCollectionView(
        collection: _activeCollection!,
        onBack: () => setState(() => _activeCollection = null),
        onOpenNowPlaying: _openNowPlaying,
      );
    }
    switch (_tab) {
      case TvNavTab.stations:
        return TvStationsView(onOpenNowPlaying: _openNowPlaying);
      case TvNavTab.home:
        return TvHomeView(
          onOpenNowPlaying: _openNowPlaying,
          onOpenCollection: (collection) =>
              setState(() => _activeCollection = collection),
        );
      case TvNavTab.nowPlaying:
        return TvNowPlayingView(
          lyricsFullscreen: _lyricsFullscreen,
          onLyricsFullscreenChanged: (value) =>
              setState(() => _lyricsFullscreen = value),
          onGoToStations: () => _selectTab(TvNavTab.stations),
          onGoToHome: () => _selectTab(TvNavTab.home),
        );
      case TvNavTab.settings:
        return TvSettingsView(
          onOpenPhoneLogin: () => setState(() => _showingPhoneLogin = true),
        );
    }
  }
}
