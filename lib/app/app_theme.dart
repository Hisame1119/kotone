import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../features/settings/presentation/providers/appearance_provider.dart';
import 'ui_glass.dart';

/// Kotone のダーク／ライト両モードで共通利用する表面色・前景色・アクセント定義。
@immutable
class KotoneSurfaceTheme extends ThemeExtension<KotoneSurfaceTheme> {
  const KotoneSurfaceTheme({
    required this.brightness,
    required this.scaffoldBg,
    required this.surface,
    required this.cardBg,
    required this.elevatedBg,
    required this.sheetBg,
    required this.glassTintBase,
    required this.liquidGlassTintBase,
    required this.glassBorder,
    required this.sheetBorder,
    required this.foreground,
    required this.accent,
    required this.onAccent,
    required this.shadowColor,
    required this.dragHandle,
    required this.artworkPlaceholderBg,
    required this.navGradientMid,
    required this.navGradientEnd,
    required this.pillSelectedBg,
    required this.pillUnselectedBg,
    required this.infoColor,
    required this.successColor,
    required this.warningColor,
    required this.errorColor,
    required this.destructiveBg,
    required this.onDestructive,
    required this.messageSurfaceBg,
    required this.messageSurfaceBorder,
  });

  final Brightness brightness;
  final Color scaffoldBg;
  final Color surface;
  final Color cardBg;
  final Color elevatedBg;
  final Color sheetBg;
  final Color glassTintBase;
  final Color liquidGlassTintBase;
  final Color glassBorder;
  final Color sheetBorder;
  final Color foreground;
  final Color accent;
  final Color onAccent;
  final Color shadowColor;
  final Color dragHandle;
  final Color artworkPlaceholderBg;
  final Color navGradientMid;
  final Color navGradientEnd;
  final Color pillSelectedBg;
  final Color pillUnselectedBg;
  final Color infoColor;
  final Color successColor;
  final Color warningColor;
  final Color errorColor;
  final Color destructiveBg;
  final Color onDestructive;
  final Color messageSurfaceBg;
  final Color messageSurfaceBorder;

  bool get isDark => brightness == Brightness.dark;
  bool get isLight => brightness == Brightness.light;

  /// 前景色（ダーク時は白、ライト時は濃灰）に透明度を適用する。
  Color fg(double alpha) => foreground.withValues(alpha: alpha);

  /// チップ・ボタン・枠線などに使うニュートラルな塗り色。
  Color fill(double alpha) {
    if (isDark) {
      return Colors.white.withValues(alpha: alpha);
    }
    return Colors.black.withValues(alpha: (alpha * 0.85).clamp(0.0, 1.0));
  }

  /// 区切り線・カード外枠の細い境界色。
  Color hairline([double alpha = 0.10]) {
    if (isDark) {
      return Colors.white.withValues(alpha: alpha);
    }
    return Colors.black.withValues(alpha: (alpha * 0.90).clamp(0.0, 1.0));
  }

  /// このテーマに対応するステータスバー・ナビゲーションバーのアイコンスタイル。
  SystemUiOverlayStyle get systemUiOverlayStyle => isDark
      ? SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light,
        )
      : SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.dark,
        );

  factory KotoneSurfaceTheme.dark(AppAccentColorOption accentOption) {
    final isLiquid = AppGlass.isLiquidGlass;
    final accent = accentOption.resolveFor(Brightness.dark);
    final onAccent = accentOption.onAccentFor(Brightness.dark);
    return KotoneSurfaceTheme(
      brightness: Brightness.dark,
      scaffoldBg: const Color(0xFF030306),
      surface: const Color(0xFF09090D),
      cardBg: const Color(0xFF14151E),
      elevatedBg: const Color(0xFF181922),
      sheetBg: const Color(0xFF11121A),
      glassTintBase: const Color(0xFF16161E),
      liquidGlassTintBase: const Color(0xFF14151E),
      glassBorder: Colors.white.withValues(alpha: 0.14),
      sheetBorder: Colors.white.withValues(alpha: 0.10),
      foreground: Colors.white,
      accent: accent,
      onAccent: onAccent,
      shadowColor: Colors.black.withValues(alpha: 0.40),
      dragHandle: Colors.white.withValues(alpha: 0.28),
      artworkPlaceholderBg: const Color(0xFF171822),
      navGradientMid: const Color(0xBD030306),
      navGradientEnd: const Color(0xF0030306),
      pillSelectedBg: Colors.white.withValues(alpha: 0.14),
      pillUnselectedBg: Colors.white.withValues(alpha: 0.10),
      infoColor: const Color(0xFF60A5FA),
      successColor: const Color(0xFF4ADE80),
      warningColor: const Color(0xFFFBBF24),
      errorColor: const Color(0xFFF87171),
      destructiveBg: const Color(0xFFE11D48),
      onDestructive: Colors.white,
      messageSurfaceBg: isLiquid
          ? const Color(0xFF161722).withValues(alpha: 0.90)
          : const Color(0xFF181922),
      messageSurfaceBorder: Colors.white.withValues(
        alpha: isLiquid ? 0.22 : 0.12,
      ),
    );
  }

  factory KotoneSurfaceTheme.light(AppAccentColorOption accentOption) {
    final isLiquid = AppGlass.isLiquidGlass;
    final accent = accentOption.resolveFor(Brightness.light);
    final onAccent = accentOption.onAccentFor(Brightness.light);
    return KotoneSurfaceTheme(
      brightness: Brightness.light,
      scaffoldBg: const Color(0xFFF5F6FA),
      surface: const Color(0xFFFFFFFF),
      cardBg: const Color(0xFFFFFFFF),
      elevatedBg: const Color(0xFFECEEF4),
      sheetBg: const Color(0xFFF7F8FC),
      glassTintBase: const Color(0xFFFFFFFF),
      liquidGlassTintBase: const Color(0xFFFFFFFF),
      glassBorder: Colors.black.withValues(alpha: 0.10),
      sheetBorder: Colors.black.withValues(alpha: 0.08),
      foreground: const Color(0xFF12131A),
      accent: accent,
      onAccent: onAccent,
      shadowColor: Colors.black.withValues(alpha: 0.12),
      dragHandle: Colors.black.withValues(alpha: 0.22),
      artworkPlaceholderBg: const Color(0xFFE4E6EE),
      navGradientMid: const Color(0xBDF5F6FA),
      navGradientEnd: const Color(0xF0F5F6FA),
      pillSelectedBg: Colors.black.withValues(alpha: 0.08),
      pillUnselectedBg: Colors.black.withValues(alpha: 0.05),
      infoColor: const Color(0xFF2563EB),
      successColor: const Color(0xFF15803D),
      warningColor: const Color(0xFFB45309),
      errorColor: const Color(0xFFDC2626),
      destructiveBg: const Color(0xFFE11D48),
      onDestructive: Colors.white,
      messageSurfaceBg: isLiquid
          ? const Color(0xFFFFFFFF).withValues(alpha: 0.94)
          : const Color(0xFFFFFFFF),
      messageSurfaceBorder: Colors.black.withValues(
        alpha: isLiquid ? 0.14 : 0.10,
      ),
    );
  }

  @override
  KotoneSurfaceTheme copyWith({
    Brightness? brightness,
    Color? scaffoldBg,
    Color? surface,
    Color? cardBg,
    Color? elevatedBg,
    Color? sheetBg,
    Color? glassTintBase,
    Color? liquidGlassTintBase,
    Color? glassBorder,
    Color? sheetBorder,
    Color? foreground,
    Color? accent,
    Color? onAccent,
    Color? shadowColor,
    Color? dragHandle,
    Color? artworkPlaceholderBg,
    Color? navGradientMid,
    Color? navGradientEnd,
    Color? pillSelectedBg,
    Color? pillUnselectedBg,
    Color? infoColor,
    Color? successColor,
    Color? warningColor,
    Color? errorColor,
    Color? destructiveBg,
    Color? onDestructive,
    Color? messageSurfaceBg,
    Color? messageSurfaceBorder,
  }) {
    return KotoneSurfaceTheme(
      brightness: brightness ?? this.brightness,
      scaffoldBg: scaffoldBg ?? this.scaffoldBg,
      surface: surface ?? this.surface,
      cardBg: cardBg ?? this.cardBg,
      elevatedBg: elevatedBg ?? this.elevatedBg,
      sheetBg: sheetBg ?? this.sheetBg,
      glassTintBase: glassTintBase ?? this.glassTintBase,
      liquidGlassTintBase: liquidGlassTintBase ?? this.liquidGlassTintBase,
      glassBorder: glassBorder ?? this.glassBorder,
      sheetBorder: sheetBorder ?? this.sheetBorder,
      foreground: foreground ?? this.foreground,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      shadowColor: shadowColor ?? this.shadowColor,
      dragHandle: dragHandle ?? this.dragHandle,
      artworkPlaceholderBg: artworkPlaceholderBg ?? this.artworkPlaceholderBg,
      navGradientMid: navGradientMid ?? this.navGradientMid,
      navGradientEnd: navGradientEnd ?? this.navGradientEnd,
      pillSelectedBg: pillSelectedBg ?? this.pillSelectedBg,
      pillUnselectedBg: pillUnselectedBg ?? this.pillUnselectedBg,
      infoColor: infoColor ?? this.infoColor,
      successColor: successColor ?? this.successColor,
      warningColor: warningColor ?? this.warningColor,
      errorColor: errorColor ?? this.errorColor,
      destructiveBg: destructiveBg ?? this.destructiveBg,
      onDestructive: onDestructive ?? this.onDestructive,
      messageSurfaceBg: messageSurfaceBg ?? this.messageSurfaceBg,
      messageSurfaceBorder: messageSurfaceBorder ?? this.messageSurfaceBorder,
    );
  }

  @override
  KotoneSurfaceTheme lerp(ThemeExtension<KotoneSurfaceTheme>? other, double t) {
    if (other is! KotoneSurfaceTheme) return this;
    return KotoneSurfaceTheme(
      brightness: t < 0.5 ? brightness : other.brightness,
      scaffoldBg: Color.lerp(scaffoldBg, other.scaffoldBg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      cardBg: Color.lerp(cardBg, other.cardBg, t)!,
      elevatedBg: Color.lerp(elevatedBg, other.elevatedBg, t)!,
      sheetBg: Color.lerp(sheetBg, other.sheetBg, t)!,
      glassTintBase: Color.lerp(glassTintBase, other.glassTintBase, t)!,
      liquidGlassTintBase: Color.lerp(
        liquidGlassTintBase,
        other.liquidGlassTintBase,
        t,
      )!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      sheetBorder: Color.lerp(sheetBorder, other.sheetBorder, t)!,
      foreground: Color.lerp(foreground, other.foreground, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t)!,
      dragHandle: Color.lerp(dragHandle, other.dragHandle, t)!,
      artworkPlaceholderBg: Color.lerp(
        artworkPlaceholderBg,
        other.artworkPlaceholderBg,
        t,
      )!,
      navGradientMid: Color.lerp(navGradientMid, other.navGradientMid, t)!,
      navGradientEnd: Color.lerp(navGradientEnd, other.navGradientEnd, t)!,
      pillSelectedBg: Color.lerp(pillSelectedBg, other.pillSelectedBg, t)!,
      pillUnselectedBg: Color.lerp(
        pillUnselectedBg,
        other.pillUnselectedBg,
        t,
      )!,
      infoColor: Color.lerp(infoColor, other.infoColor, t)!,
      successColor: Color.lerp(successColor, other.successColor, t)!,
      warningColor: Color.lerp(warningColor, other.warningColor, t)!,
      errorColor: Color.lerp(errorColor, other.errorColor, t)!,
      destructiveBg: Color.lerp(destructiveBg, other.destructiveBg, t)!,
      onDestructive: Color.lerp(onDestructive, other.onDestructive, t)!,
      messageSurfaceBg: Color.lerp(
        messageSurfaceBg,
        other.messageSurfaceBg,
        t,
      )!,
      messageSurfaceBorder: Color.lerp(
        messageSurfaceBorder,
        other.messageSurfaceBorder,
        t,
      )!,
    );
  }
}

extension KotoneThemeContext on BuildContext {
  KotoneSurfaceTheme get kotoneTheme {
    final theme = Theme.of(this);
    final ext = theme.extension<KotoneSurfaceTheme>();
    if (ext != null) return ext;
    return theme.brightness == Brightness.light
        ? KotoneSurfaceTheme.light(AppAccentColorOption.defaultOption)
        : KotoneSurfaceTheme.dark(AppAccentColorOption.defaultOption);
  }
}

ThemeData buildYtmDarkTheme({
  AppAccentColorOption accent = AppAccentColorOption.defaultOption,
}) {
  final isLiquid = AppGlass.isLiquidGlass;
  final surfaceTheme = KotoneSurfaceTheme.dark(accent);
  final glassMenuColor = isLiquid
      ? const Color(0xFF161722).withValues(alpha: 0.84)
      : const Color(0xFF181922);
  final glassBorderColor = Colors.white.withValues(
    alpha: isLiquid ? 0.22 : 0.12,
  );
  final baseScheme = ColorScheme.fromSeed(
    seedColor: accent.seedColor,
    brightness: Brightness.dark,
    surface: surfaceTheme.surface,
  );
  final colorScheme = baseScheme.copyWith(
    primary: surfaceTheme.accent,
    onPrimary: surfaceTheme.onAccent,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: surfaceTheme.scaffoldBg,
    appBarTheme: AppBarTheme(
      backgroundColor: surfaceTheme.scaffoldBg,
      foregroundColor: surfaceTheme.foreground,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: surfaceTheme.systemUiOverlayStyle,
    ),
    colorScheme: colorScheme,
    dividerColor: surfaceTheme.hairline(0.10),
    popupMenuTheme: PopupMenuThemeData(
      color: glassMenuColor,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: glassMenuColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: glassMenuColor,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: surfaceTheme.messageSurfaceBg,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: surfaceTheme.messageSurfaceBorder, width: 0.8),
      ),
      contentTextStyle: TextStyle(
        color: surfaceTheme.foreground,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: surfaceTheme.accent,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    extensions: [surfaceTheme],
  );
}

ThemeData buildYtmLightTheme({
  AppAccentColorOption accent = AppAccentColorOption.defaultOption,
}) {
  final isLiquid = AppGlass.isLiquidGlass;
  final surfaceTheme = KotoneSurfaceTheme.light(accent);
  final glassMenuColor = isLiquid
      ? const Color(0xFFFFFFFF).withValues(alpha: 0.90)
      : const Color(0xFFFFFFFF);
  final glassBorderColor = Colors.black.withValues(
    alpha: isLiquid ? 0.14 : 0.10,
  );
  final baseScheme = ColorScheme.fromSeed(
    seedColor: accent.seedColor,
    brightness: Brightness.light,
    surface: surfaceTheme.surface,
  );
  final colorScheme = baseScheme.copyWith(
    primary: surfaceTheme.accent,
    onPrimary: surfaceTheme.onAccent,
    onSurface: surfaceTheme.foreground,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: surfaceTheme.scaffoldBg,
    appBarTheme: AppBarTheme(
      backgroundColor: surfaceTheme.scaffoldBg,
      foregroundColor: surfaceTheme.foreground,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: surfaceTheme.systemUiOverlayStyle,
    ),
    colorScheme: colorScheme,
    dividerColor: surfaceTheme.hairline(0.10),
    popupMenuTheme: PopupMenuThemeData(
      color: glassMenuColor,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: glassMenuColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: glassMenuColor,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: glassBorderColor, width: 0.8),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: surfaceTheme.messageSurfaceBg,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: surfaceTheme.messageSurfaceBorder, width: 0.8),
      ),
      contentTextStyle: TextStyle(
        color: surfaceTheme.foreground,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: surfaceTheme.accent,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    extensions: [surfaceTheme],
  );
}
