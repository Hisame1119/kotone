import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import 'ytm_artwork.dart';

/// ホームの 3×3 の長押しと同じ形のメニューのシートの枠
/// （つまみ・画像と題名の見出し・区切り線・項目）。
///
/// 見た目は [FrostedGlassSurface] が端末ごとに切り替える
/// （iOS は Liquid Glass、Android は透過なしの濃い色）。
class YtmMenuSheetFrame extends StatelessWidget {
  const YtmMenuSheetFrame({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.artworkUrl,
    this.fallbackIcon = Icons.music_note_rounded,
    this.artworkShape = BoxShape.rectangle,
    this.headerActions = const [],
    this.topChildren = const [],
  });

  /// 見出しの右に並べる小さなボタン（いいね・閉じるなど）。
  final List<Widget> headerActions;

  /// 区切り線の下・一覧の上に置く部品（大きなボタンの列など）。
  final List<Widget> topChildren;

  final String title;
  final String? subtitle;
  final String? artworkUrl;
  final IconData fallbackIcon;

  /// アーティストは丸い画像にする。
  final BoxShape artworkShape;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    final subtitleText = subtitle?.trim() ?? '';
    final surface = context.kotoneTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      child: ConstrainedBox(
        // iPad・横向きでは横に広がりすぎないよう 600 までにする。
        constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 600),
        child: FrostedGlassSurface(
          borderRadius: BorderRadius.circular(24),
          blurSigma: 26,
          tintColor: AppGlass.isLiquidGlass
              ? null
              : (surface.isDark ? const Color(0xFF171720) : surface.sheetBg)
                    .withValues(alpha: 0.96),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: surface.dragHandle,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Row(
                    children: [
                      YtmArtwork(
                        artworkUrl: artworkUrl,
                        size: 50,
                        borderRadius: artworkShape == BoxShape.circle
                            ? BorderRadius.circular(25)
                            : BorderRadius.circular(10),
                        fallbackIcon: fallbackIcon,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: surface.foreground,
                              ),
                            ),
                            if (subtitleText.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                subtitleText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: surface.fg(0.66),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      ...headerActions,
                    ],
                  ),
                ),
                Divider(height: 1, color: surface.hairline(0.12)),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [...topChildren, ...children],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// メニューのシートの 1 項目。
class YtmMenuSheetAction<T> {
  const YtmMenuSheetAction({
    required this.value,
    required this.icon,
    required this.label,
    this.key,
    this.iconColor,
    this.enabled = true,
  });

  final T value;
  final IconData icon;
  final String label;
  final Key? key;
  final Color? iconColor;
  final bool enabled;
}

/// ホームの長押しと同じ形のシートで項目を出し、選んだ項目を返す
/// （閉じただけなら null）。
Future<T?> showYtmMenuSheet<T>(
  BuildContext context, {
  required String title,
  required List<YtmMenuSheetAction<T>> actions,
  String? subtitle,
  String? artworkUrl,
  IconData fallbackIcon = Icons.music_note_rounded,
  BoxShape artworkShape = BoxShape.rectangle,
  List<YtmMenuSheetAction<T>> headerActions = const [],
  List<YtmMenuSheetAction<T>> quickActions = const [],
}) {
  return showSpringBottomSheet<T>(
    context: context,
    builder: (sheetContext) => YtmMenuSheetFrame(
      title: title,
      subtitle: subtitle,
      artworkUrl: artworkUrl,
      fallbackIcon: fallbackIcon,
      artworkShape: artworkShape,
      headerActions: [
        for (final action in headerActions)
          IconButton(
            key: action.key,
            tooltip: action.label,
            icon: Icon(action.icon, color: action.iconColor),
            onPressed: action.enabled
                ? () => Navigator.of(sheetContext).pop(action.value)
                : null,
          ),
        IconButton(
          key: const Key('menu_sheet_close'),
          tooltip: sheetContext.l10n.commonClose,
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(sheetContext).pop(),
        ),
      ],
      topChildren: [
        if (quickActions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(
              children: [
                for (var i = 0; i < quickActions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: _QuickActionTile(
                      action: quickActions[i],
                      onTap: () =>
                          Navigator.of(sheetContext).pop(quickActions[i].value),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
      children: [
        for (final action in actions)
          ListTile(
            key: action.key,
            enabled: action.enabled,
            leading: Icon(action.icon, color: action.iconColor),
            title: Text(action.label),
            onTap: () => Navigator.of(sheetContext).pop(action.value),
          ),
      ],
    ),
  );
}

/// シートの上の大きなボタン（アイコンの箱と下の文字）。
class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({required this.action, required this.onTap});

  final YtmMenuSheetAction<Object?> action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = action.enabled;
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: context.kotoneTheme.fill(0.10),
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: action.key,
              onTap: enabled ? onTap : null,
              child: SizedBox(
                height: 60,
                width: double.infinity,
                child: Icon(action.icon, color: action.iconColor, size: 26),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            action.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}
