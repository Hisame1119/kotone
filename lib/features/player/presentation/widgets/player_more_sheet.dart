import 'package:material_ui/material_ui.dart';

import '../../../ytm/presentation/widgets/ytm_menu_sheet.dart';

/// プレイヤーの「…」シートの 1 項目（統一メニュー項目の別名）。
typedef PlayerMoreSheetItem = YtmMenuSheetAction<void>;

/// 項目リストを組み立てる関数。シート内は Consumer なので、ここで
/// `ref.watch` すれば切り替え結果がシートを開いたまま反映される。
typedef PlayerMoreSheetItemsBuilder = YtmMenuSheetActionsBuilder<void>;

/// プレイヤーの「…」ボトムシートを開く（統一メニューシート）。
///
/// 見出しは曲名＋アーティストで、いいね等の見出し右ボタンと
/// 大きな3つも同じシートで出す。遷移系項目はシートを閉じてから実行し、
/// 切り替え系項目はシートを開いたまま即時反映する。
Future<void> showPlayerMoreSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  String? artworkUrl,
  bool titleOnlyHeader = false,
  required PlayerMoreSheetItemsBuilder itemsBuilder,
  PlayerMoreSheetItemsBuilder? quickActionsBuilder,
  PlayerMoreSheetItemsBuilder? headerActionsBuilder,
}) async {
  await showYtmMenuSheet<void>(
    context,
    title: title,
    subtitle: subtitle,
    artworkUrl: artworkUrl,
    titleOnlyHeader: titleOnlyHeader,
    sheetKey: const Key('player_more_sheet'),
    closeButtonKey: const Key('player_more_sheet_close'),
    actionsBuilder: itemsBuilder,
    quickActionsBuilder: quickActionsBuilder,
    headerActionsBuilder: headerActionsBuilder,
  );
}
