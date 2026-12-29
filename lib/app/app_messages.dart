import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_message.dart';
import '../features/player/presentation/providers/player_overlay_provider.dart';
import '../features/settings/presentation/providers/appearance_provider.dart';
import '../features/settings/presentation/providers/thermal_power_provider.dart';
import '../l10n/app_l10n.dart';
import '../l10n/app_message_l10n.dart';
import 'app_theme.dart';
import 'tap_target.dart';
import 'ui_glass.dart';
import 'ui_motion.dart';

/// Visual severity for unified transient messages and inline banners.
enum AppMessageSeverity {
  info,
  success,
  warning,
  error;

  /// Default icon paired with this severity so meaning never relies on color alone.
  IconData get icon => switch (this) {
    AppMessageSeverity.info => Icons.info_outline_rounded,
    AppMessageSeverity.success => Icons.check_circle_outline_rounded,
    AppMessageSeverity.warning => Icons.warning_amber_rounded,
    AppMessageSeverity.error => Icons.error_outline_rounded,
  };

  /// Default auto-dismiss duration for transient SnackBars of this severity.
  Duration get defaultDuration => switch (this) {
    AppMessageSeverity.info => const Duration(seconds: 3),
    AppMessageSeverity.success => const Duration(seconds: 3),
    AppMessageSeverity.warning => const Duration(seconds: 4),
    AppMessageSeverity.error => const Duration(seconds: 5),
  };

  /// Semantic accent color resolved from [KotoneSurfaceTheme].
  Color colorOf(KotoneSurfaceTheme surface) => switch (this) {
    AppMessageSeverity.info => surface.infoColor,
    AppMessageSeverity.success => surface.successColor,
    AppMessageSeverity.warning => surface.warningColor,
    AppMessageSeverity.error => surface.errorColor,
  };
}

/// Minimum duration used when a transient message exposes an interactive action.
const Duration kAppMessageMinActionDuration = Duration(seconds: 5);

/// Default floating inset margin for transient messages outside chrome-bearing routes.
const EdgeInsets kDefaultAppMessageMargin = EdgeInsets.fromLTRB(16, 0, 16, 16);

/// Propagates floating SnackBar margin down a route subtree so transient
/// messages float cleanly above bottom navigation bars and the mini-player.
///
/// Boundaries:
/// - Main tab screens (Home / Search / Library) set margin above nav + mini-player.
/// - Sub-routes under the shell (Collection / Artist / Episode / Podcast / History)
///   set margin above the collapsible sub-route nav + mini-player.
/// - FullScreenPlayerScreen resets margin back to [kDefaultAppMessageMargin].
/// - Station screen, modal sheets, and login screens omit this widget or reset to default.
class AppMessageInsets extends InheritedWidget {
  const AppMessageInsets({
    super.key,
    required this.margin,
    required super.child,
  });

  final EdgeInsetsGeometry margin;

  static EdgeInsetsGeometry? maybeMarginOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppMessageInsets>()
        ?.margin;
  }

  /// Reads the nearest margin without registering a rebuild dependency.
  static EdgeInsetsGeometry? readMarginOf(BuildContext context) {
    final element = context
        .getElementForInheritedWidgetOfExactType<AppMessageInsets>();
    final widget = element?.widget;
    return widget is AppMessageInsets ? widget.margin : null;
  }

  @override
  bool updateShouldNotify(AppMessageInsets oldWidget) =>
      margin != oldWidget.margin;
}

/// Height (without the safe area) covered by the bottom nav bar and the
/// [miniPlayerCount] mini-players. A collapsed nav bar shares its row with the
/// lower mini-player; the second one (station above song) always adds a row.
double appBottomChromeHeight({
  required int miniPlayerCount,
  required bool navCollapsed,
}) {
  final base = (miniPlayerCount > 0 && !navCollapsed) ? 168.0 : 88.0;
  return base + PlayerArtworkLayout.stackedMiniExtraHeight(miniPlayerCount);
}

/// Computes the floating SnackBar margin for main-tab routes (Home/Search/Library).
EdgeInsets appMainTabMessageMargin({
  required int miniPlayerCount,
  required bool navCollapsed,
}) {
  final chromeHeight = appBottomChromeHeight(
    miniPlayerCount: miniPlayerCount,
    navCollapsed: navCollapsed,
  );
  return EdgeInsets.fromLTRB(16, 0, 16, chromeHeight + 8);
}

/// Computes the floating SnackBar margin for pushed shell routes
/// (Collection / Artist / Episode / Podcast / History) that show the
/// collapsible bottom nav bar and, when a track is loaded, the mini-player.
EdgeInsets appSubRouteMessageMargin({
  required int miniPlayerCount,
  bool navCollapsed = true,
}) {
  final chromeHeight = appBottomChromeHeight(
    miniPlayerCount: miniPlayerCount,
    navCollapsed: navCollapsed,
  );
  return EdgeInsets.fromLTRB(16, 0, 16, chromeHeight + 8);
}

/// Computes the floating SnackBar margin on Google TV main-tab routes.
///
/// Omits bottom tab bar height (absent on TV) and does not double-add overscan
/// horizontal/bottom safe padding because Material's floating [SnackBar]
/// already applies `SafeArea(top: false, bottom: false)` and `viewPadding.bottom`.
EdgeInsets appTvMessageMargin({
  required bool hasTrack,
  required double collapsedRailWidth,
  required TextDirection textDirection,
  double miniPlayerBottomMargin = 10.0,
  double miniPlayerHeight = 58.0,
  double extraBottom = 0.0,
}) {
  final bottom = hasTrack
      ? miniPlayerBottomMargin + miniPlayerHeight + extraBottom + 16.0
      : 16.0;
  return EdgeInsetsDirectional.fromSTEB(
    collapsedRailWidth + 16.0,
    0,
    16.0,
    bottom,
  ).resolve(textDirection);
}

/// Safely closes a SnackBar feature controller (no-op if already closed or replaced).
void closeAppMessageController(
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? controller,
) {
  if (controller == null) return;
  try {
    controller.close();
  } catch (_) {}
}

/// Visual surface variant for [AppGlassMessageSurface].
enum AppGlassMessageVariant {
  /// Floating message window (transient notifications, player error overlay):
  /// blurred translucent glass, 16pt corner radius, default elevation shadow,
  /// and readable opacity fallback when blur is unavailable.
  floating,

  /// Embedded banner inside lists or forms:
  /// no blur, no drop shadow, 14pt corner radius, higher opacity tint.
  inline,
}

ProviderContainer? _tryProviderContainer(BuildContext context) {
  try {
    return ProviderScope.containerOf(context, listen: false);
  } catch (_) {
    return null;
  }
}

bool _readLowPowerMode(BuildContext context) {
  final container = _tryProviderContainer(context);
  if (container == null) return false;
  try {
    return container.read(effectiveLowPowerProvider);
  } catch (_) {
    return false;
  }
}

/// Shared translucent glass container for transient notifications, inline
/// message banners, and the main player error overlay.
class AppGlassMessageSurface extends StatelessWidget {
  /// Blur sigma applied to floating glass message windows (within
  /// [FrostedGlassSurface.maxBlurSigma]).
  static const double floatingBlurSigma = 16.0;

  /// Base and severity tint alphas tuned in one place for real-device tuning.
  static const double floatingDarkBaseAlpha = 0.34;
  static const double floatingLightBaseAlpha = 0.55;
  static const double inlineDarkBaseAlpha = 0.66;
  static const double inlineLightBaseAlpha = 0.77;
  static const double darkSeverityTintAlpha = 0.18;
  static const double lightSeverityTintAlpha = 0.14;

  const AppGlassMessageSurface({
    super.key,
    required this.severity,
    required this.child,
    this.variant = AppGlassMessageVariant.floating,
    this.surface,
    this.lowPowerMode,
    this.borderRadius,
    this.padding,
  });

  final AppMessageSeverity severity;
  final Widget child;
  final AppGlassMessageVariant variant;
  final KotoneSurfaceTheme? surface;
  final bool? lowPowerMode;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;

  static Color resolveTintColor(
    KotoneSurfaceTheme surface,
    AppMessageSeverity severity,
    AppGlassMessageVariant variant,
  ) {
    final baseAlpha = switch (variant) {
      AppGlassMessageVariant.floating =>
        surface.isDark ? floatingDarkBaseAlpha : floatingLightBaseAlpha,
      AppGlassMessageVariant.inline =>
        surface.isDark ? inlineDarkBaseAlpha : inlineLightBaseAlpha,
    };
    final severityAlpha = surface.isDark
        ? darkSeverityTintAlpha
        : lightSeverityTintAlpha;
    return Color.alphaBlend(
      severity.colorOf(surface).withValues(alpha: severityAlpha),
      surface.glassTintBase.withValues(alpha: baseAlpha),
    );
  }

  static Color resolveBorderColor(
    KotoneSurfaceTheme surface,
    AppMessageSeverity severity,
  ) {
    final severityColor = severity.colorOf(surface);
    return Color.alphaBlend(
      severityColor.withValues(alpha: surface.isDark ? 0.35 : 0.28),
      surface.messageSurfaceBorder,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (lowPowerMode != null) {
      return _buildWithLowPower(context, lowPowerMode!);
    }
    if (_tryProviderContainer(context) != null) {
      return Consumer(
        builder: (context, ref, _) =>
            _buildWithLowPower(context, ref.watch(effectiveLowPowerProvider)),
      );
    }
    return _buildWithLowPower(context, false);
  }

  Widget _buildWithLowPower(BuildContext context, bool effectiveLowPower) {
    final resolvedSurface = surface ?? context.kotoneTheme;
    final isInline = variant == AppGlassMessageVariant.inline;
    final effectiveRadius =
        borderRadius ?? BorderRadius.circular(isInline ? 14 : 16);
    final tintColor = resolveTintColor(resolvedSurface, severity, variant);
    final borderColor = resolveBorderColor(resolvedSurface, severity);

    final glass = FrostedGlassSurface(
      borderRadius: effectiveRadius,
      blurSigma: floatingBlurSigma,
      tintColor: tintColor,
      borderColor: borderColor,
      lowPowerMode: effectiveLowPower,
      enableBlur: !isInline,
      solidWhenNoBlur: !isInline,
      boxShadow: isInline ? const [] : null,
      padding: padding,
      child: child,
    );

    if (surface == null) return glass;
    final baseTheme = Theme.of(context);
    final extensions =
        baseTheme.extensions.values
            .where((ext) => ext is! KotoneSurfaceTheme)
            .toList(growable: true)
          ..add(resolvedSurface);
    return Theme(
      data: baseTheme.copyWith(extensions: extensions),
      child: glass,
    );
  }
}

class _SlidingGlassMessage extends StatefulWidget {
  const _SlidingGlassMessage({
    super.key,
    required this.bottomInset,
    required this.child,
  });

  final double bottomInset;
  final Widget child;

  @override
  State<_SlidingGlassMessage> createState() => _SlidingGlassMessageState();
}

class _SlidingGlassMessageState extends State<_SlidingGlassMessage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curved;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: AppMotion.medium);
    _curved = CurvedAnimation(parent: _controller, curve: AppMotion.standard);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final extraTravel = widget.bottomInset + safeBottom + 8.0;
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        final remaining = 1.0 - _curved.value;
        if (remaining <= 0.0) return child!;
        return Transform.translate(
          offset: Offset(0, remaining * extraTravel),
          child: FractionalTranslation(
            translation: Offset(0, remaining),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Snapshot of [ScaffoldMessengerState], [KotoneSurfaceTheme], low-power state,
/// and floating inset margin captured before an `await` so transient messages
/// can still be displayed safely after a sheet or screen closes.
///
/// If the underlying [ScaffoldMessengerState] is null or unmounted when [show]
/// is called, it safely no-ops and returns `null`.
class AppMessagePresenter {
  static int _nextMessageId = 0;

  const AppMessagePresenter._({
    required this.messenger,
    required this.surface,
    required this.lowPowerMode,
    required this.textDirection,
    this.margin,
  });

  factory AppMessagePresenter.of(
    BuildContext context, {
    EdgeInsetsGeometry? margin,
  }) {
    return AppMessagePresenter._(
      messenger: ScaffoldMessenger.maybeOf(context),
      surface: context.kotoneTheme,
      lowPowerMode: _readLowPowerMode(context),
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      margin: margin ?? AppMessageInsets.readMarginOf(context),
    );
  }

  /// Creates a presenter from a pre-captured [ScaffoldMessengerState].
  ///
  /// When [surface] is omitted and [messenger] is mounted, resolves the live
  /// [KotoneSurfaceTheme] from `messenger.context`.
  ///
  /// Note: the root `ScaffoldMessenger` typically sits above route-level
  /// [AppMessageInsets], so callers with a route [BuildContext] should prefer
  /// [AppMessagePresenter.of] (or pass [margin] explicitly).
  factory AppMessagePresenter.fromMessenger(
    ScaffoldMessengerState? messenger, {
    KotoneSurfaceTheme? surface,
    EdgeInsetsGeometry? margin,
    bool? lowPowerMode,
  }) {
    final hasMountedMessenger = messenger != null && messenger.mounted;
    final resolvedSurface =
        surface ??
        (hasMountedMessenger
            ? messenger.context.kotoneTheme
            : KotoneSurfaceTheme.dark(AppAccentColorOption.defaultOption));
    final resolvedMargin =
        margin ??
        (hasMountedMessenger
            ? AppMessageInsets.readMarginOf(messenger.context)
            : null);
    final resolvedLowPower =
        lowPowerMode ??
        (hasMountedMessenger ? _readLowPowerMode(messenger.context) : false);
    final resolvedDirection = hasMountedMessenger
        ? (Directionality.maybeOf(messenger.context) ?? TextDirection.ltr)
        : TextDirection.ltr;
    return AppMessagePresenter._(
      messenger: messenger,
      surface: resolvedSurface,
      lowPowerMode: resolvedLowPower,
      textDirection: resolvedDirection,
      margin: resolvedMargin,
    );
  }

  final ScaffoldMessengerState? messenger;
  final KotoneSurfaceTheme surface;
  final bool lowPowerMode;
  final TextDirection textDirection;
  final EdgeInsetsGeometry? margin;

  /// Hides the currently visible SnackBar if the messenger is still mounted.
  void hideCurrent() {
    final target = messenger;
    if (target == null || !target.mounted) return;
    target.hideCurrentSnackBar();
  }

  /// Shows a unified glass-styled floating SnackBar with severity icon and color.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? show(
    String message, {
    AppMessageSeverity severity = AppMessageSeverity.info,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    IconData? iconOverride,
    Key? snackBarKey,
    bool replaceCurrent = true,
    EdgeInsetsGeometry? margin,
  }) {
    final target = messenger;
    if (target == null || !target.mounted) return null;

    if (replaceCurrent) {
      target.hideCurrentSnackBar();
    }

    final hasAction = actionLabel != null && onAction != null;
    final resolvedDuration =
        duration ??
        (hasAction && severity.defaultDuration < kAppMessageMinActionDuration
            ? kAppMessageMinActionDuration
            : severity.defaultDuration);

    final severityColor = severity.colorOf(surface);
    final resolvedMargin = margin ?? this.margin ?? kDefaultAppMessageMargin;
    final bottomInset = resolvedMargin.resolve(textDirection).bottom;
    final messageId = _nextMessageId++;
    var actionFired = false;

    final glassWindow = AppGlassMessageSurface(
      severity: severity,
      variant: AppGlassMessageVariant.floating,
      surface: surface,
      lowPowerMode: lowPowerMode,
      padding: EdgeInsetsDirectional.fromSTEB(
        14,
        hasAction ? 6 : 12,
        hasAction ? 6 : 14,
        hasAction ? 6 : 12,
      ),
      child: Row(
        children: [
          Icon(iconOverride ?? severity.icon, size: 18, color: severityColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: surface.foreground,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (hasAction) ...[
            const SizedBox(width: 4),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: surface.accent,
                minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: () {
                if (actionFired) return;
                actionFired = true;
                onAction();
                if (target.mounted) {
                  target.hideCurrentSnackBar(
                    reason: SnackBarClosedReason.action,
                  );
                }
              },
              child: Text(
                actionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return target.showSnackBar(
      SnackBar(
        key: snackBarKey,
        behavior: SnackBarBehavior.floating,
        margin: resolvedMargin,
        padding: EdgeInsets.zero,
        duration: resolvedDuration,
        dismissDirection: DismissDirection.horizontal,
        backgroundColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(),
        clipBehavior: Clip.none,
        content: _SlidingGlassMessage(
          key: ValueKey<int>(messageId),
          bottomInset: bottomInset,
          child: glassWindow,
        ),
      ),
    );
  }
}

/// Shows a unified glass-styled floating transient message using [context].
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? showAppMessage(
  BuildContext context,
  String message, {
  AppMessageSeverity severity = AppMessageSeverity.info,
  Duration? duration,
  String? actionLabel,
  VoidCallback? onAction,
  IconData? iconOverride,
  Key? snackBarKey,
  bool replaceCurrent = true,
  EdgeInsetsGeometry? margin,
}) {
  return AppMessagePresenter.of(context).show(
    message,
    severity: severity,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    iconOverride: iconOverride,
    snackBarKey: snackBarKey,
    replaceCurrent: replaceCurrent,
    margin: margin,
  );
}

/// Converts any caught error object into a user-safe localized message string.
///
/// Never exposes raw Dart exception strings (`Instance of ...`, `DioException`,
/// stack traces, etc.) to the UI.
String localizeUserError(AppLocalizations l10n, Object error) {
  if (error is AppMessageException) {
    return l10n.resolveAppMessage(error.message);
  }
  if (error is DioException) {
    if (error.response?.statusCode == 429) {
      return l10n.errorRateLimited;
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return l10n.errorNetwork;
      default:
        return l10n.errorCommunication;
    }
  }
  return l10n.errorCommunication;
}

/// Displays a unified confirmation dialog inheriting `Theme.of(context).dialogTheme`.
///
/// Button order is fixed: cancel (`TextButton`) first, confirm (`FilledButton`) second.
/// When [destructive] is true, the confirm button uses `KotoneSurfaceTheme.destructiveBg`
/// and `KotoneSurfaceTheme.onDestructive`. Both buttons guarantee >= 44pt tap targets.
Future<bool> showAppConfirmDialog(
  BuildContext context, {
  String? title,
  required String message,
  required String confirmLabel,
  String? cancelLabel,
  bool destructive = false,
  Key? confirmButtonKey,
  bool useRootNavigator = true,
  bool autofocusCancel = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    useRootNavigator: useRootNavigator,
    builder: (dialogContext) {
      final surface = dialogContext.kotoneTheme;
      final effectiveCancel = cancelLabel ?? dialogContext.l10n.commonCancel;
      return AlertDialog(
        scrollable: true,
        title: title != null ? Text(title) : null,
        content: Text(message),
        actions: [
          TextButton(
            autofocus: autofocusCancel,
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(effectiveCancel),
          ),
          FilledButton(
            key: confirmButtonKey,
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 44),
              backgroundColor: destructive ? surface.destructiveBg : null,
              foregroundColor: destructive ? surface.onDestructive : null,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

/// Unified screen/section-level error display with semantic error icon,
/// primary message, optional localized detail, and an optional 44pt retry button.
class AppErrorState extends StatelessWidget {
  const AppErrorState({
    super.key,
    required this.message,
    this.detail,
    this.icon = Icons.error_outline_rounded,
    this.onRetry,
    this.retryTooltip,
    this.retryButtonKey,
    this.padding = const EdgeInsets.all(24),
  });

  final String message;
  final String? detail;
  final IconData icon;
  final VoidCallback? onRetry;
  final String? retryTooltip;
  final Key? retryButtonKey;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final borderColor = Color.alphaBlend(
      surface.errorColor.withValues(alpha: surface.isDark ? 0.30 : 0.24),
      surface.messageSurfaceBorder,
    );
    return Padding(
      padding: padding,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            decoration: BoxDecoration(
              color: surface.messageSurfaceBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: borderColor, width: 0.9),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 36, color: surface.errorColor),
                const SizedBox(height: 12),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: surface.foreground,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                if (detail != null && detail!.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    detail!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: surface.fg(0.68),
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ],
                if (onRetry != null) ...[
                  const SizedBox(height: 14),
                  IconButton.filledTonal(
                    key: retryButtonKey,
                    tooltip: retryTooltip ?? context.l10n.commonRetry,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Unified glass-styled inline message banner for list rows, forms, and the
/// main player error overlay.
class AppInlineMessageBanner extends StatelessWidget {
  const AppInlineMessageBanner({
    super.key,
    required this.message,
    this.severity = AppMessageSeverity.error,
    this.variant = AppGlassMessageVariant.inline,
    this.surface,
    this.lowPowerMode,
    this.iconOverride,
    this.maxLines = 2,
    this.trailing,
    this.onLongPress,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.textKey,
  });

  final String message;
  final AppMessageSeverity severity;
  final AppGlassMessageVariant variant;
  final KotoneSurfaceTheme? surface;
  final bool? lowPowerMode;
  final IconData? iconOverride;
  final int? maxLines;
  final Widget? trailing;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final resolvedSurface = surface ?? context.kotoneTheme;
    final severityColor = severity.colorOf(resolvedSurface);

    final banner = AppGlassMessageSurface(
      severity: severity,
      variant: variant,
      surface: surface,
      lowPowerMode: lowPowerMode,
      padding: padding,
      child: Row(
        children: [
          Icon(iconOverride ?? severity.icon, size: 18, color: severityColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              key: textKey,
              maxLines: maxLines,
              overflow: maxLines != null ? TextOverflow.ellipsis : null,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: resolvedSurface.foreground,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 4), trailing!],
        ],
      ),
    );

    if (onLongPress == null) return banner;
    return GestureDetector(onLongPress: onLongPress, child: banner);
  }
}
