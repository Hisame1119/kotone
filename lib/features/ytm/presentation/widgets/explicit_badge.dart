import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';

/// Compact "E" badge displayed on explicit songs across lists, cards, and tiles.
///
/// Screen readers announce [AppLocalizations.explicitBadgeLabel] rather than
/// the single letter "E".
class ExplicitBadge extends StatelessWidget {
  const ExplicitBadge({
    super.key,
    this.size = 13,
    this.backgroundColor,
    this.foregroundColor,
  });

  final double size;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final bg = backgroundColor ?? surface.fg(0.65);
    final fg = foregroundColor ?? surface.scaffoldBg;
    return Semantics(
      label: context.l10n.explicitBadgeLabel,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(3),
          ),
          child: Center(
            child: Text(
              'E',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: size * 0.68,
                fontWeight: FontWeight.w800,
                height: 1.0,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
