import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../settings/presentation/widgets/app_icon_badge.dart';
import '../../../settings/presentation/widgets/kotone_wordmark.dart';
import '../../../station/presentation/controllers/station_controller.dart';
import '../../../update/presentation/providers/update_providers.dart';
import 'tv_focusable.dart';

/// Pure width (excluding start overscan) of the collapsed icon-only TV rail.
const double kTvCollapsedRailWidth = 64.0;

/// Pure width (excluding start overscan) of the expanded TV overlay rail.
const double kTvExpandedRailWidth = 216.0;

/// Publishes whether [TvNavRail] is currently expanded so [PlayerOverlayHost]
/// can hide the bottom scrim and exclude the mini player from focus while the
/// rail overlay is open.
class TvNavRailExpandedNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void setExpanded(bool expanded) {
    if (state != expanded) state = expanded;
  }
}

final tvNavRailExpandedProvider =
    NotifierProvider<TvNavRailExpandedNotifier, bool>(
      TvNavRailExpandedNotifier.new,
    );

/// Destinations displayed in [TvNavRail].
enum TvRailDestination {
  station(tabIndex: -1),
  home(tabIndex: 0),
  search(tabIndex: 1),
  library(tabIndex: 2);

  const TvRailDestination({required this.tabIndex});

  final int tabIndex;

  static TvRailDestination fromTabIndex(int tabIndex) {
    return switch (tabIndex) {
      -1 => TvRailDestination.station,
      0 => TvRailDestination.home,
      1 => TvRailDestination.search,
      2 => TvRailDestination.library,
      _ => TvRailDestination.home,
    };
  }
}

/// YouTube-TV-style collapsible left navigation rail.
///
/// - When focus is inside the rail, expands as an overlay (`startOverscan +
///   216dp`) with brand wordmark, 4 tabs, an optional dynamic Now Playing
///   shortcut, Settings button, and account/version footer.
/// - When focus leaves to the main content (on selecting a tab or pressing
///   Right / Left in RTL), collapses to an icon-only column (`startOverscan +
///   64dp`) without resizing the right content pane.
class TvNavRail extends ConsumerStatefulWidget {
  const TvNavRail({
    super.key,
    required this.activeTabIndex,
    required this.onSelectTab,
    required this.onOpenSettings,
    required this.onMoveFocusToContent,
    required this.railFocusGroupNode,
    required this.destinationFocusNodes,
  });

  final int activeTabIndex;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onOpenSettings;
  final VoidCallback onMoveFocusToContent;
  final FocusNode railFocusGroupNode;
  final Map<TvRailDestination, FocusNode> destinationFocusNodes;

  @override
  ConsumerState<TvNavRail> createState() => _TvNavRailState();
}

class _TvNavRailState extends ConsumerState<TvNavRail> {
  final FocusNode _nowPlayingFocusNode = FocusNode(
    debugLabel: 'tv_rail_now_playing',
  );
  final FocusNode _settingsFocusNode = FocusNode(
    debugLabel: 'tv_rail_settings',
  );

  @override
  void initState() {
    super.initState();
    widget.railFocusGroupNode.addListener(_onRailFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncExpanded();
    });
  }

  @override
  void didUpdateWidget(covariant TvNavRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.railFocusGroupNode != widget.railFocusGroupNode) {
      oldWidget.railFocusGroupNode.removeListener(_onRailFocusChanged);
      widget.railFocusGroupNode.addListener(_onRailFocusChanged);
      _syncExpanded();
    }
  }

  @override
  void dispose() {
    widget.railFocusGroupNode.removeListener(_onRailFocusChanged);
    _nowPlayingFocusNode.dispose();
    _settingsFocusNode.dispose();
    super.dispose();
  }

  void _onRailFocusChanged() {
    _syncExpanded();
  }

  void _syncExpanded() {
    if (!mounted) return;
    final expanded = widget.railFocusGroupNode.hasFocus;
    ref.read(tvNavRailExpandedProvider.notifier).setExpanded(expanded);
  }

  KeyEventResult _handleRailKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final toContentKey = isRtl
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    if (event.logicalKey == toContentKey) {
      widget.onMoveFocusToContent();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _activateDestination(TvRailDestination dest) {
    widget.onSelectTab(dest.tabIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onMoveFocusToContent();
    });
  }

  void _activateNowPlaying({
    required bool hasSong,
    required bool hasStation,
    required PlaybackOwner owner,
  }) {
    final preferStation =
        hasStation && (owner == PlaybackOwner.station || !hasSong);
    if (preferStation) {
      widget.onSelectTab(TvRailDestination.station.tabIndex);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onMoveFocusToContent();
      });
      return;
    }
    if (hasSong) {
      ref.read(playerOverlayControllerProvider).expand();
    }
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final expanded = ref.watch(tvNavRailExpandedProvider);
    final lowPower = ref.watch(effectiveLowPowerProvider);
    final authState = ref.watch(authControllerProvider);
    final hasSong = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack != null),
    );
    final hasStation = ref.watch(
      stationControllerProvider.select((s) => s.isActive),
    );
    final playbackOwner = ref.watch(playbackOwnerProvider);
    final hasActivePlayback = hasSong || hasStation;
    final pkgInfo = ref.watch(packageInfoProvider).asData?.value;

    final safePadding = MediaQuery.paddingOf(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final startOverscan = isRtl ? safePadding.right : safePadding.left;
    final topOverscan = safePadding.top;
    final bottomOverscan = safePadding.bottom;

    final totalWidth =
        startOverscan +
        (expanded ? kTvExpandedRailWidth : kTvCollapsedRailWidth);

    final signedInLabel = authState.isSignedIn
        ? (authState.credentials?.accountName?.isNotEmpty == true
              ? authState.credentials!.accountName!
              : l10n.accountSignedInFallback)
        : l10n.tvAccountSignedOut;

    final destinations = <(TvRailDestination, IconData, String)>[
      (TvRailDestination.station, Icons.radio_rounded, l10n.stationTitle),
      (TvRailDestination.home, Icons.home_rounded, l10n.navHome),
      (TvRailDestination.search, Icons.search_rounded, l10n.navSearch),
      (TvRailDestination.library, Icons.library_music_rounded, l10n.navLibrary),
    ];

    final activeDest = TvRailDestination.fromTabIndex(widget.activeTabIndex);

    return Focus(
      focusNode: widget.railFocusGroupNode,
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: _handleRailKeyEvent,
      child: FocusTraversalGroup(
        policy: WidgetOrderTraversalPolicy(),
        child: AnimatedContainer(
          key: const Key('tv_nav_rail'),
          duration: lowPower ? Duration.zero : AppMotion.fast,
          curve: AppMotion.standard,
          width: totalWidth,
          decoration: BoxDecoration(
            color: surface.surface.withValues(alpha: expanded ? 0.96 : 0.88),
            border: BorderDirectional(
              end: BorderSide(
                color: surface.hairline(expanded ? 0.18 : 0.10),
                width: 1,
              ),
            ),
            boxShadow: expanded && !lowPower
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 24,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          padding: EdgeInsetsDirectional.only(
            start: startOverscan + (expanded ? 12 : 8),
            end: expanded ? 12 : 8,
            top: topOverscan + 10,
            bottom: bottomOverscan + 10,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Avoid transient Row overflow while AnimatedContainer interpolates
              // between collapsed (64dp) and expanded (216dp) widths.
              final showLabels = expanded && constraints.maxWidth >= 140;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Brand header
                  SizedBox(
                    height: 44,
                    child: Row(
                      mainAxisAlignment: showLabels
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.center,
                      children: [
                        const AppIconBadge(
                          key: Key('tv_rail_brand_icon'),
                          size: 28,
                          borderRadius: 8,
                          semanticLabel: 'Kotone',
                        ),
                        if (showLabels) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: const KotoneWordmark(
                                key: Key('tv_rail_brand_wordmark'),
                                height: 22,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Main destinations + dynamic Now Playing
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (dest, icon, label) in destinations) ...[
                            _TvRailTile(
                              tileKey: Key('tv_rail_${dest.name}'),
                              focusNode: widget.destinationFocusNodes[dest],
                              autofocus: dest == activeDest,
                              expanded: showLabels,
                              selected: dest == activeDest,
                              icon: icon,
                              label: label,
                              onPressed: () => _activateDestination(dest),
                            ),
                            const SizedBox(height: 6),
                          ],
                          if (hasActivePlayback) ...[
                            const SizedBox(height: 4),
                            _TvRailTile(
                              tileKey: const Key('tv_rail_now_playing'),
                              focusNode: _nowPlayingFocusNode,
                              expanded: showLabels,
                              selected: false,
                              icon: Icons.graphic_eq_rounded,
                              label: l10n.tvNavNowPlaying,
                              showAccentDot: true,
                              onPressed: () => _activateNowPlaying(
                                hasSong: hasSong,
                                hasStation: hasStation,
                                owner: playbackOwner,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Divider(color: surface.hairline(0.12), height: 1),
                  const SizedBox(height: 8),
                  _TvRailTile(
                    tileKey: const Key('tv_rail_settings'),
                    focusNode: _settingsFocusNode,
                    expanded: showLabels,
                    selected: false,
                    icon: Icons.settings_rounded,
                    label: l10n.settingsTitle,
                    onPressed: widget.onOpenSettings,
                  ),
                  if (showLabels) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            signedInLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: surface.fg(0.72),
                            ),
                          ),
                          if (pkgInfo != null)
                            Text(
                              'v${pkgInfo.version}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: surface.fg(0.46),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TvRailTile extends StatelessWidget {
  const _TvRailTile({
    required this.tileKey,
    required this.expanded,
    required this.selected,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.showAccentDot = false,
  });

  final Key tileKey;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool expanded;
  final bool selected;
  final IconData icon;
  final String label;
  final bool showAccentDot;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return TvFocusable(
      key: tileKey,
      focusNode: focusNode,
      autofocus: autofocus,
      selected: selected,
      enableScale: false,
      autoScrollOnFocus: false,
      semanticLabel: label,
      borderRadius: const BorderRadius.all(Radius.circular(12)),
      padding: expanded
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
          : const EdgeInsets.all(10),
      backgroundColor: Colors.transparent,
      onPressed: onPressed,
      child: Row(
        mainAxisAlignment: expanded
            ? MainAxisAlignment.start
            : MainAxisAlignment.center,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(
                icon,
                size: 22,
                color: selected || showAccentDot
                    ? surface.accent
                    : surface.fg(0.84),
              ),
              if (showAccentDot && !expanded)
                PositionedDirectional(
                  top: -2,
                  end: -2,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: surface.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          if (expanded) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: surface.foreground,
                ),
              ),
            ),
            if (showAccentDot)
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: surface.accent,
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
