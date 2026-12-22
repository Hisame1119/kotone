import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../features/player/presentation/providers/player_overlay_provider.dart';
import '../l10n/app_l10n.dart';
import 'app_theme.dart';
import 'ui_glass.dart';
import 'ui_motion.dart';

/// 下部の 3 タブ（ホーム・検索・ライブラリ）の浮いたガラスのバー。
///
/// [collapsed] のときは開始側の丸いボタン（現在タブのアイコン）に縮み、タップで
/// [onExpand] を呼ぶ。タブ画面では [pageController] の横スワイプに選択表示が追従する。
/// プレイリスト・アーティスト画面など PageView の無い画面では null を渡す。
class FloatingGlassNavBar extends StatelessWidget {
  const FloatingGlassNavBar({
    super.key,
    this.pageController,
    this.leadingPageCount = 0,
    required this.selectedIndex,
    required this.lowPowerMode,
    this.enableBlur = true,
    this.collapsed = false,
    required this.onSelectTab,
    required this.onExpand,
  });

  final PageController? pageController;

  /// 横スワイプでタブより左にあるページの数（ステーションページ）。
  /// ピルの位置はページ番号からこの数を引いたタブ位置で計算する。
  final int leadingPageCount;
  final int selectedIndex;
  final bool lowPowerMode;
  final bool enableBlur;
  final bool collapsed;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onExpand;

  IconData _selectedIconFor(int index) {
    switch (index) {
      case 1:
        return Icons.search_rounded;
      case 2:
        return Icons.library_music_rounded;
      default:
        return Icons.home_rounded;
    }
  }

  String _labelFor(AppLocalizations l10n, int index) {
    switch (index) {
      case 1:
        return l10n.navSearch;
      case 2:
        return l10n.navLibrary;
      default:
        return l10n.navHome;
    }
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final accentColor = surface.accent;
    final l10n = context.l10n;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PlayerArtworkLayout.floatingHorizontalMargin,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: PlayerArtworkLayout.floatingMaxWidth,
          ),
          child: LayoutBuilder(
            builder: (context, outerConstraints) {
              final fullWidth = math.min(
                outerConstraints.maxWidth,
                PlayerArtworkLayout.floatingMaxWidth,
              );
              final targetWidth = collapsed
                  ? PlayerArtworkLayout.floatingNavHeight
                  : fullWidth;
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: AnimatedContainer(
                  duration: AppMotion.page,
                  curve: AppMotion.standard,
                  width: targetWidth,
                  height: PlayerArtworkLayout.floatingNavHeight,
                  child: FrostedGlassSurface(
                    key: const Key('floating_glass_nav_bar'),
                    borderRadius: BorderRadius.circular(999),
                    lowPowerMode: lowPowerMode,
                    enableBlur: enableBlur,
                    padding: EdgeInsets.symmetric(
                      horizontal: collapsed ? 0 : 6,
                      vertical: collapsed ? 0 : 4,
                    ),
                    child: LayoutBuilder(
                      builder: (context, innerConstraints) {
                        final showCompact =
                            collapsed || innerConstraints.maxWidth < 160.0;
                        return AnimatedSwitcher(
                          duration: AppMotion.fast,
                          switchInCurve: AppMotion.standard,
                          switchOutCurve: AppMotion.standard,
                          child: showCompact
                              ? Semantics(
                                  key: const ValueKey('nav_bar_collapsed_view'),
                                  button: true,
                                  label: l10n.navExpandTab(
                                    _labelFor(l10n, selectedIndex),
                                  ),
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: InkWell(
                                      key: const Key('nav_bar_expand_btn'),
                                      borderRadius: BorderRadius.circular(999),
                                      onTap: onExpand,
                                      child: Center(
                                        child: Icon(
                                          _selectedIconFor(selectedIndex),
                                          size: 24,
                                          color: accentColor,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : KeyedSubtree(
                                  key: const ValueKey('nav_bar_expanded_view'),
                                  child: AnimatedBuilder(
                                    animation: Listenable.merge([
                                      pageController,
                                    ]),
                                    builder: (context, _) {
                                      var page = selectedIndex.toDouble();
                                      final controller = pageController;
                                      if (controller != null &&
                                          controller.hasClients &&
                                          controller.position.haveDimensions) {
                                        page =
                                            ((controller.page ??
                                                        page +
                                                            leadingPageCount) -
                                                    leadingPageCount)
                                                .clamp(0.0, 2.0);
                                      }
                                      // RTL ではタブ順が反転するため、ピルの位置も鏡映しにする。
                                      final pillAlignmentX =
                                          Directionality.of(context) ==
                                              TextDirection.rtl
                                          ? 1.0 - page
                                          : -1.0 + page;

                                      return Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Align(
                                            alignment: Alignment(
                                              pillAlignmentX,
                                              0.0,
                                            ),
                                            child: FractionallySizedBox(
                                              widthFactor: 1.0 / 3.0,
                                              heightFactor: 1.0,
                                              child: AppGlass.isLiquidGlass
                                                  ? const LiquidGlassPill(
                                                      selected: true,
                                                      child: SizedBox.expand(),
                                                    )
                                                  : DecoratedBox(
                                                      decoration: BoxDecoration(
                                                        color: surface
                                                            .pillSelectedBg,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              999,
                                                            ),
                                                      ),
                                                    ),
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              _NavPillTabItem(
                                                tabKey: const Key(
                                                  'nav_tab_home',
                                                ),
                                                icon: Icons.home_outlined,
                                                selectedIcon:
                                                    Icons.home_rounded,
                                                label: l10n.navHome,
                                                selected: selectedIndex == 0,
                                                selectionFactor:
                                                    (1.0 - (page - 0).abs())
                                                        .clamp(0.0, 1.0),
                                                accentColor: accentColor,
                                                onTap: () => onSelectTab(0),
                                              ),
                                              _NavPillTabItem(
                                                tabKey: const Key(
                                                  'nav_tab_search',
                                                ),
                                                icon: Icons.search_outlined,
                                                selectedIcon:
                                                    Icons.search_rounded,
                                                label: l10n.navSearch,
                                                selected: selectedIndex == 1,
                                                selectionFactor:
                                                    (1.0 - (page - 1).abs())
                                                        .clamp(0.0, 1.0),
                                                accentColor: accentColor,
                                                onTap: () => onSelectTab(1),
                                              ),
                                              _NavPillTabItem(
                                                tabKey: const Key(
                                                  'nav_tab_library',
                                                ),
                                                icon: Icons
                                                    .library_music_outlined,
                                                selectedIcon:
                                                    Icons.library_music_rounded,
                                                label: l10n.navLibrary,
                                                selected: selectedIndex == 2,
                                                selectionFactor:
                                                    (1.0 - (page - 2).abs())
                                                        .clamp(0.0, 1.0),
                                                accentColor: accentColor,
                                                onTap: () => onSelectTab(2),
                                              ),
                                            ],
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NavPillTabItem extends StatelessWidget {
  const _NavPillTabItem({
    required this.tabKey,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.selectionFactor,
    required this.accentColor,
    required this.onTap,
  });

  final Key tabKey;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final double selectionFactor;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final fgColor = Color.lerp(surface.fg(0.72), accentColor, selectionFactor)!;
    final showSelectedIcon = selectionFactor >= 0.5;

    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        label: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: tabKey,
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Transform.scale(
                    scale: lerpDouble(1.0, 1.06, selectionFactor)!,
                    child: Icon(
                      showSelectedIcon ? selectedIcon : icon,
                      size: 22,
                      color: fgColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.15,
                      fontWeight: (selected || showSelectedIcon)
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: fgColor,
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
}
