import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';

/// The "kot♪ne" wordmark. The letters use the theme foreground and the note uses
/// the selected accent color, so both follow Settings › Appearance immediately.
/// The two images share one canvas and are drawn on top of each other.
class KotoneWordmark extends StatelessWidget {
  const KotoneWordmark({
    super.key,
    required this.height,
    this.semanticLabel = 'Kotone',
  });

  static const lettersAsset = 'assets/branding/wordmark_letters.png';
  static const noteAsset = 'assets/branding/wordmark_note.png';

  final double height;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return Stack(
      children: [
        Image.asset(
          lettersAsset,
          height: height,
          color: surface.foreground,
          colorBlendMode: BlendMode.srcIn,
          semanticLabel: semanticLabel,
        ),
        Image.asset(
          noteAsset,
          height: height,
          color: surface.accent,
          colorBlendMode: BlendMode.srcIn,
          excludeFromSemantics: true,
        ),
      ],
    );
  }
}
