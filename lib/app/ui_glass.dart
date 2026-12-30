import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'tap_target.dart';
import 'ui_motion.dart';

/// iOS（IPA）ビルドでのみ Liquid Glass を有効化するデザインフラグ。
class AppGlass {
  const AppGlass._();

  /// テスト時に iOS Liquid Glass 描画を強制検証するためのオーバーライド。
  @visibleForTesting
  static bool? debugOverrideLiquidGlass;

  static bool get isLiquidGlass =>
      debugOverrideLiquidGlass ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
}

/// Apple Music 風の浮遊透過ガラス（iOS では Liquid Glass / Android・Web では従来仕様）。
class FrostedGlassSurface extends StatelessWidget {
  /// BackdropFilter のぼかし上限。背景が毎フレーム変わる場面で
  /// ブラーの再計算コストを抑えるため、指定値によらずここで頭打ちにする。
  static const double maxBlurSigma = 18.0;

  const FrostedGlassSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    this.blurSigma = 22.0,
    this.tintColor,
    this.borderColor,
    this.lowPowerMode = false,
    this.enableBlur = true,
    this.solidWhenNoBlur,
    this.boxShadow,
    this.padding,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;
  final Color? tintColor;
  final Color? borderColor;
  final bool lowPowerMode;
  final bool enableBlur;

  /// Controls tint opacity boosting when blur is inactive (low-power / Android /
  /// `enableBlur: false`):
  /// - `null` (default): legacy behavior (boosts alpha in `[0.50, 0.90)` to `0.90`).
  /// - `true`: boosts translucent tints to readable opacity (`0.90` dark / `0.94` light).
  /// - `false`: keeps [tintColor] opacity as passed.
  final bool? solidWhenNoBlur;
  final List<BoxShadow>? boxShadow;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final useLiquidGlass = AppGlass.isLiquidGlass && !lowPowerMode;
    if (useLiquidGlass) {
      return _buildLiquidGlass(context);
    }

    final isAndroidNative =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final effectiveEnableBlur = enableBlur && !lowPowerMode && !isAndroidNative;

    final surface = context.kotoneTheme;
    final Color effectiveTint;
    if (tintColor != null) {
      if (!effectiveEnableBlur && solidWhenNoBlur == true) {
        final solidAlpha = surface.isDark ? 0.90 : 0.94;
        effectiveTint = tintColor!.a < solidAlpha
            ? tintColor!.withValues(alpha: solidAlpha)
            : tintColor!;
      } else if (!effectiveEnableBlur &&
          solidWhenNoBlur == null &&
          tintColor!.a >= 0.50 &&
          tintColor!.a < 0.90) {
        effectiveTint = tintColor!.withValues(alpha: 0.90);
      } else {
        effectiveTint = tintColor!;
      }
    } else {
      final alpha = surface.isDark
          ? (effectiveEnableBlur ? 0.72 : 0.92)
          : (effectiveEnableBlur ? 0.80 : 0.95);
      effectiveTint = surface.glassTintBase.withValues(alpha: alpha);
    }

    final effectiveBorder = borderColor ?? surface.glassBorder;
    final BoxBorder? surfaceBorder = effectiveBorder.a > 0.005
        ? Border.all(color: effectiveBorder, width: 0.8)
        : null;
    final double bottomGradientAlpha = effectiveTint.a <= 0.005
        ? 0.0
        : (effectiveTint.a + 0.04).clamp(0.0, 1.0);

    final surfaceContent = DecoratedBox(
      decoration: effectiveEnableBlur
          ? BoxDecoration(
              color: effectiveTint,
              borderRadius: borderRadius,
              border: surfaceBorder,
            )
          : BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  effectiveTint,
                  effectiveTint.withValues(alpha: bottomGradientAlpha),
                ],
              ),
              borderRadius: borderRadius,
              border: surfaceBorder,
            ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow:
            boxShadow ??
            [
              BoxShadow(
                color: surface.shadowColor,
                blurRadius: surface.isDark ? 24 : 20,
                offset: Offset(0, surface.isDark ? 10 : 6),
              ),
            ],
      ),
      child: _buildClippedSurface(
        content: surfaceContent,
        applyBlur: effectiveEnableBlur,
        sigma: blurSigma.clamp(0.0, maxBlurSigma),
      ),
    );
  }

  Widget _buildClippedSurface({
    required Widget content,
    required bool applyBlur,
    required double sigma,
  }) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (applyBlur)
            Positioned.fill(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: const SizedBox.expand(),
              ),
            )
          else
            const SizedBox.shrink(),
          content,
        ],
      ),
    );
  }

  Widget _buildLiquidGlass(BuildContext context) {
    final surface = context.kotoneTheme;
    final sigma = blurSigma.clamp(0.0, maxBlurSigma);
    final baseTint =
        tintColor ??
        surface.liquidGlassTintBase.withValues(
          alpha: surface.isDark ? 0.42 : 0.72,
        );
    final sheenScale = tintColor == null
        ? 1.0
        : (tintColor!.a / 0.25).clamp(0.0, 1.0);
    final sheenColor = Colors.white;
    final sheenAlphas = surface.isDark
        ? const [0.22, 0.04, 0.12]
        : const [0.45, 0.12, 0.28];
    final BoxBorder? surfaceBorder =
        borderColor != null && borderColor!.a > 0.005
        ? Border.all(color: borderColor!, width: 0.8)
        : null;

    final List<Color>? gradientColors = sheenScale > 0.005
        ? [
            for (final alpha in sheenAlphas)
              tintColor == null
                  ? sheenColor.withValues(alpha: alpha * sheenScale)
                  : Color.alphaBlend(
                      sheenColor.withValues(alpha: alpha * sheenScale),
                      baseTint,
                    ),
          ]
        : null;

    final liquidSurface = CustomPaint(
      foregroundPainter: _LiquidGlassRimPainter(
        borderRadius: borderRadius,
        highlightStrength: (borderColor == null ? 1.0 : 0.78) * sheenScale,
        isDark: surface.isDark,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: gradientColors == null ? baseTint : null,
          borderRadius: borderRadius,
          border: surfaceBorder,
          gradient: gradientColors != null
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const [0.0, 0.42, 1.0],
                  colors: gradientColors,
                )
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: borderRadius,
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
        ),
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow:
            boxShadow ??
            [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: surface.isDark ? 0.34 : 0.12,
                ),
                blurRadius: surface.isDark ? 28 : 22,
                offset: Offset(0, surface.isDark ? 12 : 8),
              ),
            ],
      ),
      child: _buildClippedSurface(
        content: liquidSurface,
        applyBlur: enableBlur,
        sigma: sigma,
      ),
    );
  }
}

/// iOS のみに Liquid Glass の屈折レンズ・光沢リム質感を適用するピルコンテナ。
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.tintColor,
    this.borderColor,
    this.selected = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final Color? tintColor;
  final Color? borderColor;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    if (!AppGlass.isLiquidGlass) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color:
              tintColor ??
              (selected ? surface.pillSelectedBg : surface.pillUnselectedBg),
          borderRadius: borderRadius,
          border: borderColor == null
              ? null
              : Border.all(color: borderColor!, width: 1),
        ),
        child: child,
      );
    }

    return CustomPaint(
      foregroundPainter: _LiquidGlassRimPainter(
        borderRadius: borderRadius,
        highlightStrength: selected ? 1.0 : 0.72,
        isDark: surface.isDark,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          color:
              tintColor ??
              (surface.isDark
                  ? Colors.white.withValues(alpha: selected ? 0.22 : 0.10)
                  : Colors.black.withValues(alpha: selected ? 0.08 : 0.04)),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: surface.isDark
                ? [
                    Colors.white.withValues(alpha: selected ? 0.26 : 0.16),
                    Colors.white.withValues(alpha: selected ? 0.07 : 0.03),
                    Colors.white.withValues(alpha: selected ? 0.12 : 0.06),
                  ]
                : [
                    Colors.white.withValues(alpha: selected ? 0.55 : 0.35),
                    Colors.white.withValues(alpha: selected ? 0.18 : 0.10),
                    Colors.black.withValues(alpha: selected ? 0.05 : 0.02),
                  ],
            stops: const [0.0, 0.52, 1.0],
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: surface.isDark ? 0.22 : 0.08,
                    ),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: child,
      ),
    );
  }
}

class _LiquidGlassRimPainter extends CustomPainter {
  const _LiquidGlassRimPainter({
    required this.borderRadius,
    this.highlightStrength = 1.0,
    this.isDark = true,
  });

  final BorderRadius borderRadius;
  final double highlightStrength;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final outerRect = Offset.zero & size;
    final rrect = borderRadius.toRRect(outerRect);

    final rimColor = isDark ? Colors.white : Colors.black;
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.45, 1.0],
        colors: isDark
            ? [
                rimColor.withValues(alpha: 0.56 * highlightStrength),
                rimColor.withValues(alpha: 0.14 * highlightStrength),
                rimColor.withValues(alpha: 0.28 * highlightStrength),
              ]
            : [
                Colors.white.withValues(alpha: 0.75 * highlightStrength),
                rimColor.withValues(alpha: 0.10 * highlightStrength),
                rimColor.withValues(alpha: 0.16 * highlightStrength),
              ],
      ).createShader(outerRect);
    canvas.drawRRect(rrect.deflate(0.55), rimPaint);

    final innerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = rimColor.withValues(
        alpha: (isDark ? 0.08 : 0.05) * highlightStrength,
      );
    canvas.drawRRect(rrect.deflate(1.3), innerPaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassRimPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.highlightStrength != highlightStrength ||
        oldDelegate.isDark != isDark;
  }
}

/// Liquid Glass（iOS）対応のボトムシートを表示する共通ヘルパー。
Future<T?> showLiquidGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool showDragHandle = true,
  bool lowPowerMode = false,
  double? maxWidth,
  double barrierOpacity = 0.56,
  ValueChanged<double>? onHeightChanged,
}) {
  return showSpringBottomSheet<T>(
    context: context,
    barrierOpacity: barrierOpacity,
    onHeightChanged: onHeightChanged,
    builder: (sheetContext) {
      final viewInsetsBottom = MediaQuery.viewInsetsOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: viewInsetsBottom),
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth ?? double.infinity),
            child: FrostedGlassSurface(
              lowPowerMode: lowPowerMode,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              blurSigma: 28,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showDragHandle)
                      Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 6),
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: sheetContext.kotoneTheme.dragHandle,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    Flexible(child: builder(sheetContext)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Title-only sheet header shared by the single-choice sheet and menu
/// sheets that have no artwork: a start-aligned bold title above a divider.
///
/// [trailing] holds optional header buttons (for example a close button) at
/// the end side; when empty, no gap is added. The divider is part of this
/// widget, so callers must not add their own below it.
class LiquidGlassSheetTitleHeader extends StatelessWidget {
  const LiquidGlassSheetTitleHeader({
    super.key,
    required this.title,
    this.trailing = const [],
    this.padding = const EdgeInsetsDirectional.fromSTEB(20, 4, 20, 12),
  });

  final String title;
  final List<Widget> trailing;
  final EdgeInsetsDirectional padding;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: padding,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: surface.foreground,
                  ),
                ),
              ),
              if (trailing.isNotEmpty) ...[
                const SizedBox(width: 8),
                ...trailing,
              ],
            ],
          ),
        ),
        Divider(height: 1, color: surface.hairline(0.12)),
      ],
    );
  }
}

/// A selectable option row for [showLiquidGlassOptionSheet].
class LiquidGlassOptionItem<T> {
  const LiquidGlassOptionItem({
    required this.value,
    required this.label,
    this.selected = false,
    this.key,
  });

  final T value;
  final String label;
  final bool selected;
  final Key? key;
}

/// Presents a single-choice bottom sheet in the unified [showLiquidGlassSheet]
/// style with a title row, check-marked option rows, >= 44pt tap targets,
/// scrollable overflow protection, and double-pop safety.
Future<T?> showLiquidGlassOptionSheet<T>({
  required BuildContext context,
  required String title,
  required List<LiquidGlassOptionItem<T>> options,
  bool lowPowerMode = false,
  Key? sheetKey,
  ScrollController? scrollController,
}) {
  return showLiquidGlassSheet<T>(
    context: context,
    lowPowerMode: lowPowerMode,
    maxWidth: 600,
    builder: (sheetContext) => _LiquidGlassOptionSheetBody<T>(
      key: sheetKey,
      title: title,
      options: options,
      scrollController: scrollController,
    ),
  );
}

class _LiquidGlassOptionSheetBody<T> extends StatefulWidget {
  const _LiquidGlassOptionSheetBody({
    super.key,
    required this.title,
    required this.options,
    this.scrollController,
  });

  final String title;
  final List<LiquidGlassOptionItem<T>> options;
  final ScrollController? scrollController;

  @override
  State<_LiquidGlassOptionSheetBody<T>> createState() =>
      _LiquidGlassOptionSheetBodyState<T>();
}

class _LiquidGlassOptionSheetBodyState<T>
    extends State<_LiquidGlassOptionSheetBody<T>> {
  bool _popped = false;

  void _select(BuildContext context, T value) {
    if (_popped) return;
    _popped = true;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.75;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiquidGlassSheetTitleHeader(title: widget.title),
          Flexible(
            child: SingleChildScrollView(
              controller: widget.scrollController,
              physics: const ClampingScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final option in widget.options)
                    Semantics(
                      button: true,
                      selected: option.selected,
                      child: InkWell(
                        key: option.key,
                        onTap: () => _select(context, option.value),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: kMinTapTarget,
                          ),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.fromSTEB(
                              20,
                              10,
                              20,
                              10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    option.label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: option.selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: option.selected
                                          ? surface.foreground
                                          : surface.fg(0.88),
                                    ),
                                  ),
                                ),
                                if (option.selected) ...[
                                  const SizedBox(width: 12),
                                  Icon(
                                    Icons.check_rounded,
                                    size: 20,
                                    color: surface.accent,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
