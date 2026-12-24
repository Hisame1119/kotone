import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../providers/app_icon_provider.dart';

/// 選択中のアプリアイコンをアプリ内（ホームタイトル横・設定・About 等）に
/// 連動表示する共通バッジウィジェット。背景を透過にしたアプリ内表示用
/// アセットを使う（ランチャー用・選択プレビューは背景つきのまま）。
class AppIconBadge extends ConsumerWidget {
  const AppIconBadge({
    super.key,
    required this.size,
    this.borderRadius = 8,
    this.semanticLabel = 'Kotone',
    this.variantOverride,
    this.assetPathOverride,
  });

  final double size;

  /// 旧来の角丸指定。透過アセットでは切り抜かないため使わない。
  final double borderRadius;
  final String? semanticLabel;
  final AppIconVariant? variantOverride;

  /// テスト用: 欠損アセット時のフォールバック検証に使う上書きパス。
  final String? assetPathOverride;

  static String get fallbackAssetPath =>
      AppIconVariant.defaultVariant.inAppAssetPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppIconVariant variant =
        variantOverride ??
        ref.watch(appIconProvider.select((s) => s.currentVariant));
    final assetPath = assetPathOverride ?? variant.inAppAssetPath;

    return Image.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.cover,
      semanticLabel: semanticLabel,
      errorBuilder: (context, error, stackTrace) {
        if (assetPath == fallbackAssetPath) {
          return _fallbackGlyph(context);
        }
        return Image.asset(
          fallbackAssetPath,
          width: size,
          height: size,
          fit: BoxFit.cover,
          semanticLabel: semanticLabel,
          errorBuilder: (context, _, _) => _fallbackGlyph(context),
        );
      },
    );
  }

  Widget _fallbackGlyph(BuildContext context) {
    final surface = context.kotoneTheme;
    return Container(
      width: size,
      height: size,
      color: surface.fill(0.10),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: size * 0.56,
        color: surface.fg(0.70),
      ),
    );
  }
}
