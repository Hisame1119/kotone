import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../providers/app_icon_provider.dart';

/// 選択中のアプリアイコンをアプリ内（ホームタイトル横・設定・About 等）に
/// 連動表示する共通バッジウィジェット。基本は背景透過・内側型抜きアセットを使い、
/// 白シンボルが必要な場面（[preferWhiteInner] またはダーク時のディスク系 mono）では
/// 外側透過・内側白塗り版へ切り替える。
class AppIconBadge extends ConsumerWidget {
  const AppIconBadge({
    super.key,
    required this.size,
    this.borderRadius = 8,
    this.semanticLabel = 'Kotone',
    this.variantOverride,
    this.assetPathOverride,
    this.preferWhiteInner = false,
  });

  final double size;

  /// 旧来の角丸指定。透過アセットでは切り抜かないため使わない。
  final double borderRadius;
  final String? semanticLabel;
  final AppIconVariant? variantOverride;

  /// テスト用: 欠損アセット時のフォールバック検証に使う上書きパス。
  final String? assetPathOverride;

  /// 内側白塗り版（`assets/icons/in_app_white/`）を優先して表示するかどうか。
  final bool preferWhiteInner;

  static String get fallbackAssetPath =>
      AppIconVariant.defaultVariant.inAppAssetPath;

  static String get fallbackWhiteAssetPath =>
      AppIconVariant.defaultVariant.inAppWhiteAssetPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppIconVariant variant =
        variantOverride ??
        ref.watch(appIconProvider.select((s) => s.currentVariant));
    final isDark = context.kotoneTheme.isDark;
    final assetPath =
        assetPathOverride ??
        variant.resolveInAppAssetPath(
          isDark: isDark,
          preferWhiteInner: preferWhiteInner,
        );
    final effectiveFallback = preferWhiteInner
        ? fallbackWhiteAssetPath
        : fallbackAssetPath;

    return Image.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.cover,
      semanticLabel: semanticLabel,
      errorBuilder: (context, error, stackTrace) {
        if (assetPath == effectiveFallback) {
          return _fallbackGlyph(context);
        }
        return Image.asset(
          effectiveFallback,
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
