import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../ytm/presentation/widgets/ytm_menu_sheet.dart';

/// プレイヤーの「…」シートの 1 項目。
///
/// [closeOnTap] が true の遷移系項目は、シートを閉じてから [onTap] を呼ぶ
/// （シートの重なりを作らない）。false の切り替え系項目はシートを開いたまま
/// [onTap] を呼び、項目の組み立て側が状態を購読してその場で反映する。
class PlayerMoreSheetItem {
  const PlayerMoreSheetItem({
    required this.icon,
    required this.label,
    this.key,
    this.subtitle,
    this.trailingText,
    this.toggleValue,
    this.selected = false,
    this.enabled = true,
    this.closeOnTap = true,
    this.onTap,
  });

  final Key? key;
  final IconData icon;
  final String label;

  /// 項目名の下に出す補足（出典・同期レベルなど）。
  final String? subtitle;

  /// 項目の右側に出す現在値などの短い文字列。
  final String? trailingText;

  /// null でなければ右側にスイッチを出す（切り替え系項目）。
  final bool? toggleValue;

  /// 選択中なら右側にチェックを出す（プロバイダ・投票など）。
  final bool selected;
  final bool enabled;
  final bool closeOnTap;
  final FutureOr<void> Function()? onTap;
}

/// 項目リストを組み立てる関数。シート内は Consumer なので、ここで
/// `ref.watch` すれば切り替え結果がシートを開いたまま反映される。
typedef PlayerMoreSheetItemsBuilder = List<PlayerMoreSheetItem> Function(
  BuildContext context,
  WidgetRef ref,
);

/// プレイヤーの「…」ボトムシートを開く。
///
/// 枠はホーム長押しと共通の [YtmMenuSheetFrame] を再利用し、項目は
/// カスタムタイルで組み立てる（[YtmMenuSheetAction] は副題・現在値・
/// シート内トグルを表現できないため拡張しない）。見出しは曲名＋
/// アーティストで、閉じるボタンは見出し右に付く。
Future<void> showPlayerMoreSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  String? artworkUrl,
  required PlayerMoreSheetItemsBuilder itemsBuilder,
}) async {
  final selected = await showSpringBottomSheet<PlayerMoreSheetItem>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final items = itemsBuilder(context, ref);
        return YtmMenuSheetFrame(
          key: const Key('player_more_sheet'),
          title: title,
          subtitle: subtitle,
          artworkUrl: artworkUrl,
          headerActions: [
            IconButton(
              key: const Key('player_more_sheet_close'),
              tooltip: context.l10n.commonClose,
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
          children: [
            for (final item in items)
              _PlayerMoreSheetTile(
                item: item,
                onTap: !item.enabled
                    ? null
                    : item.closeOnTap
                    ? () => Navigator.of(context).pop(item)
                    : () => unawaited(Future.sync(() => item.onTap?.call())),
              ),
          ],
        );
      },
    ),
  );
  // 遷移系項目はシートが閉じ切ってから次を開く。
  if (selected?.onTap != null) {
    await WidgetsBinding.instance.endOfFrame;
    await selected!.onTap!();
  }
}

class _PlayerMoreSheetTile extends StatelessWidget {
  const _PlayerMoreSheetTile({required this.item, required this.onTap});

  final PlayerMoreSheetItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final trailingText = item.trailingText;
    // 無効な項目は減光して、押せないことが見た目でも分かるようにする。
    final fg = item.enabled ? surface.foreground : surface.fg(0.38);
    final subFg = item.enabled ? surface.fg(0.66) : surface.fg(0.32);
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
      if (item.selected) Icon(Icons.check_rounded, size: 20, color: fg),
      if (item.toggleValue != null)
        Switch(
          value: item.toggleValue!,
          onChanged: onTap == null ? null : (_) => onTap!(),
        ),
      if (item.closeOnTap)
        Icon(Icons.chevron_right_rounded, size: 20, color: surface.fg(0.5)),
    ];
    return ListTile(
      key: item.key,
      enabled: item.enabled,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Icon(item.icon, color: fg),
      title: Text(item.label, style: TextStyle(fontSize: 15, color: fg)),
      subtitle: item.subtitle == null
          ? null
          : Text(
              item.subtitle!,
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
