import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';

/// D-pad / remote-control focusable surface for the 10-foot Google TV UI.
///
/// Enforces at least [kMinTapTarget] (44x44pt), high-contrast 3dp focus ring,
/// optional subtle focus scale (disabled in low-power mode), auto-scroll into
/// view on focus gain, and activation via Select / Enter / Space / GameButtonA
/// as well as pointer taps.
class TvFocusable extends ConsumerStatefulWidget {
  const TvFocusable({
    super.key,
    required this.child,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.semanticLabel,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    this.backgroundColor,
    this.focusedBackgroundColor,
    this.selectedBackgroundColor,
    this.minWidth = kMinTapTarget,
    this.minHeight = kMinTapTarget,
    this.enableScale = true,
    this.autoScrollOnFocus = false,
    this.onFocusChange,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final String? semanticLabel;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final Color? backgroundColor;
  final Color? focusedBackgroundColor;
  final Color? selectedBackgroundColor;
  final double minWidth;
  final double minHeight;
  final bool enableScale;
  final bool autoScrollOnFocus;
  final ValueChanged<bool>? onFocusChange;

  @override
  ConsumerState<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends ConsumerState<TvFocusable> {
  bool _focused = false;

  bool get _enabled => widget.onPressed != null;

  static bool _isActivationKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.space;
  }

  void _handleFocusChange(bool hasFocus) {
    if (_focused != hasFocus) {
      setState(() => _focused = hasFocus);
    }
    widget.onFocusChange?.call(hasFocus);
    if (hasFocus && widget.autoScrollOnFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final scrollable = Scrollable.maybeOf(context);
        if (scrollable != null) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.35,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!_enabled) return KeyEventResult.ignored;
    if (event is KeyDownEvent && _isActivationKey(event.logicalKey)) {
      widget.onPressed?.call();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final lowPower = ref.watch(effectiveLowPowerProvider);
    final effectiveMinWidth = widget.minWidth < kMinTapTarget
        ? kMinTapTarget
        : widget.minWidth;
    final effectiveMinHeight = widget.minHeight < kMinTapTarget
        ? kMinTapTarget
        : widget.minHeight;

    final Color bg = _focused
        ? (widget.focusedBackgroundColor ??
              surface.accent.withValues(alpha: 0.22))
        : widget.selected
        ? (widget.selectedBackgroundColor ??
              surface.accent.withValues(alpha: 0.14))
        : (widget.backgroundColor ?? surface.cardBg.withValues(alpha: 0.72));

    final Color borderColor = _focused
        ? surface.accent
        : widget.selected
        ? surface.accent.withValues(alpha: 0.50)
        : surface.hairline(0.14);

    final double borderWidth = _focused ? 3.0 : 1.0;
    final double scale = (_focused && widget.enableScale && !lowPower)
        ? 1.03
        : 1.0;

    Widget content = AnimatedContainer(
      duration: lowPower ? Duration.zero : const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
      constraints: BoxConstraints(
        minWidth: effectiveMinWidth,
        minHeight: effectiveMinHeight,
      ),
      padding: widget.padding,
      decoration: BoxDecoration(
        color: _enabled ? bg : surface.cardBg.withValues(alpha: 0.35),
        borderRadius: widget.borderRadius,
        border: Border.all(
          color: _enabled ? borderColor : surface.hairline(0.08),
          width: _enabled ? borderWidth : 1.0,
        ),
        boxShadow: (_focused && !lowPower && _enabled)
            ? [
                BoxShadow(
                  color: surface.accent.withValues(alpha: 0.28),
                  blurRadius: 16,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: Opacity(opacity: _enabled ? 1.0 : 0.45, child: widget.child),
    );

    if (widget.enableScale && !lowPower) {
      content = AnimatedScale(
        scale: scale,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        child: content,
      );
    }

    content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _enabled ? widget.onPressed : null,
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        canRequestFocus: _enabled,
        onFocusChange: _handleFocusChange,
        onKeyEvent: _handleKeyEvent,
        child: content,
      ),
    );

    return Semantics(
      button: true,
      enabled: _enabled,
      focused: _focused,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: content,
    );
  }
}

/// Compact D-pad button with icon and optional label, guaranteed >= 44x44pt.
class TvActionButton extends StatelessWidget {
  const TvActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.primary = false,
    this.destructive = false,
    this.iconOnly = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final bool primary;
  final bool destructive;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final Color fgColor = destructive
        ? surface.errorColor
        : primary
        ? surface.onAccent
        : surface.foreground;
    final Color? bgColor = primary
        ? surface.accent.withValues(alpha: 0.90)
        : destructive
        ? surface.destructiveBg.withValues(alpha: 0.22)
        : null;
    final Color? focusedBgColor = primary
        ? surface.accent
        : destructive
        ? surface.destructiveBg.withValues(alpha: 0.35)
        : null;

    return TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      selected: selected,
      semanticLabel: label,
      backgroundColor: bgColor,
      focusedBackgroundColor: focusedBgColor,
      padding: iconOnly
          ? const EdgeInsets.all(10)
          : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 22, color: fgColor),
          if (!iconOnly) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: fgColor,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
