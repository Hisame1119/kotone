import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_message.dart';
import '../features/settings/presentation/providers/appearance_provider.dart';
import '../l10n/app_l10n.dart';
import '../l10n/app_message_l10n.dart';
import 'app_theme.dart';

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
/// - Sub-routes under the shell (Collection / Artist) set margin above mini-player only.
/// - FullScreenPlayerScreen resets margin back to [kDefaultAppMessageMargin].
/// - Station screen, modal sheets, and login screens omit this widget and use default.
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

/// Computes the floating SnackBar margin for main-tab routes (Home/Search/Library).
EdgeInsets appMainTabMessageMargin({
  required bool hasTrack,
  required bool navCollapsed,
}) {
  final chromeHeight = (hasTrack && !navCollapsed) ? 168.0 : 88.0;
  return EdgeInsets.fromLTRB(16, 0, 16, chromeHeight + 8);
}

/// Computes the floating SnackBar margin for pushed shell routes (Collection/Artist)
/// that sit under the mini-player without a bottom tab bar.
EdgeInsets appSubRouteMessageMargin({required bool hasTrack}) {
  return EdgeInsets.fromLTRB(16, 0, 16, hasTrack ? 88.0 : 16.0);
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

/// Snapshot of [ScaffoldMessengerState], [KotoneSurfaceTheme], and floating
/// inset margin captured before an `await` so transient messages can still be
/// displayed safely after a sheet or screen closes.
///
/// If the underlying [ScaffoldMessengerState] is null or unmounted when [show]
/// is called, it safely no-ops and returns `null`.
class AppMessagePresenter {
  const AppMessagePresenter._({
    required this.messenger,
    required this.surface,
    this.margin,
  });

  factory AppMessagePresenter.of(
    BuildContext context, {
    EdgeInsetsGeometry? margin,
  }) {
    return AppMessagePresenter._(
      messenger: ScaffoldMessenger.maybeOf(context),
      surface: context.kotoneTheme,
      margin: margin ?? AppMessageInsets.readMarginOf(context),
    );
  }

  /// Creates a presenter from a pre-captured [ScaffoldMessengerState].
  ///
  /// When [surface] is omitted and [messenger] is mounted, resolves the live
  /// [KotoneSurfaceTheme] from `messenger.context`.
  factory AppMessagePresenter.fromMessenger(
    ScaffoldMessengerState? messenger, {
    KotoneSurfaceTheme? surface,
    EdgeInsetsGeometry? margin,
  }) {
    final resolvedSurface =
        surface ??
        ((messenger != null && messenger.mounted)
            ? messenger.context.kotoneTheme
            : KotoneSurfaceTheme.dark(AppAccentColorOption.defaultOption));
    final resolvedMargin =
        margin ??
        ((messenger != null && messenger.mounted)
            ? AppMessageInsets.readMarginOf(messenger.context)
            : null);
    return AppMessagePresenter._(
      messenger: messenger,
      surface: resolvedSurface,
      margin: resolvedMargin,
    );
  }

  final ScaffoldMessengerState? messenger;
  final KotoneSurfaceTheme surface;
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
    final borderColor = Color.alphaBlend(
      severityColor.withValues(alpha: surface.isDark ? 0.35 : 0.28),
      surface.messageSurfaceBorder,
    );
    final resolvedMargin = margin ?? this.margin ?? kDefaultAppMessageMargin;

    return target.showSnackBar(
      SnackBar(
        key: snackBarKey,
        behavior: SnackBarBehavior.floating,
        margin: resolvedMargin,
        duration: resolvedDuration,
        dismissDirection: DismissDirection.horizontal,
        backgroundColor: surface.messageSurfaceBg,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor, width: 0.9),
        ),
        content: Row(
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
          ],
        ),
        action: hasAction
            ? SnackBarAction(
                label: actionLabel,
                textColor: surface.accent,
                onPressed: onAction,
              )
            : null,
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
