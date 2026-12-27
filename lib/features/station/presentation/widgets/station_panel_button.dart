import 'package:material_ui/material_ui.dart';

import '../../../../app/tap_target.dart';
import 'station_live_palette.dart';

/// Icon button in the first row of the live chat and description panels.
///
/// Both panels place their outermost button at [topInset] and [endInset], so it
/// stays under the finger when one panel replaces the other.
class StationPanelButton extends StatelessWidget {
  const StationPanelButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  static const double topInset = 12;
  static const double endInset = 6;

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: label,
      constraints: kMinTapTargetConstraints,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 24, color: StationLivePalette.primaryText),
    );
  }
}
