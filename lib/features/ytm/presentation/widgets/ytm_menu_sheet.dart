import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/tap_target.dart';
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
    this.titleOnlyHeader = false,
  }) : assert(
         !titleOnlyHeader || (subtitle == null && artworkUrl == null),
         'titleOnlyHeader sheets must not pass subtitle or artworkUrl',
       );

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

  /// True for sheets that are not about a track or artist (for example the
  /// lyrics provider and sleep timer selections): the header is a
  /// start-aligned bold title above a divider, with no artwork box or
  /// subtitle. [fallbackIcon] and [artworkShape] are ignored in that case.
  final bool titleOnlyHeader;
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
                if (titleOnlyHeader)
                  LiquidGlassSheetTitleHeader(
                    title: title,
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 4, 0),
                    trailing: headerActions,
                  )
                else ...[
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
                ],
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

/// メニューのシートの 1 項目（全メニュー共通モデル）。
///
/// [closeOnTap] が true の遷移系項目は、シートを閉じてから [onTap] を呼ぶ
/// （シートの重なりを作らない）。false の切り替え系項目はシートを開いたまま
/// [onTap] を呼び、組み立て側が状態を購読してその場で反映する。
/// [onTap] が無い項目は選んだ [value] を呼び出し元へ返す。
class YtmMenuSheetAction<T> {
  const YtmMenuSheetAction({
    this.value,
    required this.icon,
    required this.label,
    this.iconWidget,
    this.key,
    this.subtitle,
    this.trailingText,
    this.toggleValue,
    this.selected = false,
    this.enabled = true,
    this.closeOnTap = true,
    this.iconColor,
    this.onTap,
  });

  final T? value;
  final IconData icon;

  /// 標準アイコンに無い形を出すときの差し替え（[IconTheme] の色と大きさに
  /// 従うウィジェット）。指定すると [icon] の代わりに表示する。
  final Widget? iconWidget;
  final String label;
  final Key? key;

  /// 項目名の下に出す補足（出典・同期レベルなど）。
  final String? subtitle;

  /// 項目の右側に出す現在値などの短い文字列。
  final String? trailingText;

  /// null でなければ右側にスイッチを出す（切り替え系項目）。
  final bool? toggleValue;

  /// 選択中なら右側にチェックを出す。
  final bool selected;
  final bool enabled;
  final bool closeOnTap;
  final Color? iconColor;
  final FutureOr<void> Function()? onTap;
}

/// 項目のアイコン。[YtmMenuSheetAction.iconWidget] があればそれを、
/// 無ければ [YtmMenuSheetAction.icon] を同じ色・大きさで出す。
Widget ytmMenuActionIcon<T>(
  YtmMenuSheetAction<T> action, {
  Color? color,
  double? size,
}) {
  final custom = action.iconWidget;
  if (custom == null) return Icon(action.icon, color: color, size: size);
  return Builder(
    builder: (context) => IconTheme.merge(
      data: IconThemeData(color: color, size: size),
      child: custom,
    ),
  );
}

/// 項目リストを組み立てる関数。シート内は Consumer なので、ここで
/// `ref.watch` すれば切り替え結果がシートを開いたまま反映される。
typedef YtmMenuSheetActionsBuilder<T> = List<YtmMenuSheetAction<T>> Function(
  BuildContext context,
  WidgetRef ref,
);

/// ホームの長押しと同じ形のシートで項目を出し、選んだ項目を返す
/// （閉じただけなら null）。大きな3つ（[quickActions]）が欠ける場合は
/// 省略し、残りのタイルで横幅を分ける。
Future<T?> showYtmMenuSheet<T>(
  BuildContext context, {
  required String title,
  List<YtmMenuSheetAction<T>> actions = const [],
  YtmMenuSheetActionsBuilder<T>? actionsBuilder,
  String? subtitle,
  String? artworkUrl,
  IconData fallbackIcon = Icons.music_note_rounded,
  BoxShape artworkShape = BoxShape.rectangle,
  bool titleOnlyHeader = false,
  List<YtmMenuSheetAction<T>> headerActions = const [],
  YtmMenuSheetActionsBuilder<T>? headerActionsBuilder,
  List<YtmMenuSheetAction<T>> quickActions = const [],
  YtmMenuSheetActionsBuilder<T>? quickActionsBuilder,
  Key? sheetKey,
  Key closeButtonKey = const Key('menu_sheet_close'),
}) async {
  final selected = await showSpringBottomSheet<YtmMenuSheetAction<T>>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final resolvedQuick =
            quickActionsBuilder?.call(context, ref) ?? quickActions;
        final resolvedHeader =
            headerActionsBuilder?.call(context, ref) ?? headerActions;
        final resolvedActions = actionsBuilder?.call(context, ref) ?? actions;
        void handleTap(YtmMenuSheetAction<T> action) {
          if (!action.enabled) return;
          if (action.closeOnTap) {
            Navigator.of(context).pop(action);
          } else {
            unawaited(Future.sync(() => action.onTap?.call()));
          }
        }

        return YtmMenuSheetFrame(
          key: sheetKey,
          title: title,
          subtitle: subtitle,
          artworkUrl: artworkUrl,
          fallbackIcon: fallbackIcon,
          artworkShape: artworkShape,
          titleOnlyHeader: titleOnlyHeader,
          headerActions: [
            for (final action in resolvedHeader)
              IconButton(
                key: action.key,
                tooltip: action.label,
                constraints: titleOnlyHeader ? kMinTapTargetConstraints : null,
                padding: titleOnlyHeader ? EdgeInsets.zero : null,
                style: titleOnlyHeader
                    ? IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                      )
                    : null,
                icon: ytmMenuActionIcon(action, color: action.iconColor),
                onPressed: action.enabled ? () => handleTap(action) : null,
              ),
            IconButton(
              key: closeButtonKey,
              tooltip: context.l10n.commonClose,
              constraints: titleOnlyHeader ? kMinTapTargetConstraints : null,
              padding: titleOnlyHeader ? EdgeInsets.zero : null,
              style: titleOnlyHeader
                  ? IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                    )
                  : null,
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
          topChildren: [
            if (resolvedQuick.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Row(
                  children: [
                    for (var i = 0; i < resolvedQuick.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(
                        child: YtmMenuQuickActionTile(
                          action: resolvedQuick[i],
                          onTap: () => handleTap(resolvedQuick[i]),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
          children: [
            for (final action in resolvedActions)
              YtmMenuSheetTile(
                action: action,
                onTap: action.enabled ? () => handleTap(action) : null,
              ),
          ],
        );
      },
    ),
  );
  if (selected == null) return null;
  // 遷移系項目はシートが閉じ切ってから次を開く。
  if (selected.onTap != null) {
    await WidgetsBinding.instance.endOfFrame;
    await selected.onTap!();
  }
  return selected.value;
}

/// 統一メニューのリスト項目タイル。
class YtmMenuSheetTile extends StatelessWidget {
  const YtmMenuSheetTile({super.key, required this.action, this.onTap});

  final YtmMenuSheetAction<Object?> action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final trailingText = action.trailingText;
    // 無効な項目は減光して、押せないことが見た目でも分かるようにする。
    final fg = action.enabled ? surface.foreground : surface.fg(0.38);
    final subFg = action.enabled ? surface.fg(0.66) : surface.fg(0.32);
    final trailingChildren = <Widget>[
      if (trailingText != null)
        Text(
          trailingText,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: subFg,
          ),
        ),
      if (action.selected) Icon(Icons.check_rounded, size: 20, color: fg),
      if (action.toggleValue != null)
        Switch(
          value: action.toggleValue!,
          onChanged: onTap == null ? null : (_) => onTap!(),
        ),
      if (action.closeOnTap && action.onTap != null)
        Icon(Icons.chevron_right_rounded, size: 20, color: surface.fg(0.5)),
    ];
    return ListTile(
      key: action.key,
      enabled: action.enabled,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: ytmMenuActionIcon(action, color: action.iconColor ?? fg),
      title: Text(action.label, style: TextStyle(fontSize: 15, color: fg)),
      subtitle: action.subtitle == null
          ? null
          : Text(
              action.subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: subFg),
            ),
      trailing: trailingChildren.isEmpty
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < trailingChildren.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  trailingChildren[i],
                ],
              ],
            ),
      onTap: onTap,
    );
  }
}

/// シートの上の大きなボタン（アイコンの面と下の文字）。
class YtmMenuQuickActionTile extends StatelessWidget {
  const YtmMenuQuickActionTile({
    super.key,
    required this.action,
    required this.onTap,
  });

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
                // Center so custom-drawn icons keep their requested size
                // instead of stretching to fill the tile (#166).
                child: Center(
                  child: ytmMenuActionIcon(
                    action,
                    color: action.iconColor,
                    size: 26,
                  ),
                ),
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
