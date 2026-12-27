import 'package:material_ui/material_ui.dart';

/// Fixed colors of YouTube's dark live watch page.
///
/// The station live screen always sits on video and mirrors YouTube, so these
/// intentionally do not follow the app theme (documented exception to the
/// `context.kotoneTheme` rule in `docs/COMMON_SPEC.md`).
abstract final class StationLivePalette {
  /// Opaque chat and description surface.
  static const Color surface = Color(0xFF0F0F0F);

  /// Raised card and pill on [surface].
  static const Color raised = Color(0xFF272727);

  /// Top corners of the panels beneath the video.
  static const BorderRadius panelRadius = BorderRadius.vertical(
    top: Radius.circular(12),
  );

  static const Color divider = Color(0x1FFFFFFF);
  static const Color primaryText = Color(0xFFF1F1F1);
  static const Color secondaryText = Color(0xFFAAAAAA);

  static const Color member = Color(0xFF2BA640);
  static const Color moderator = Color(0xFF5E84F1);
  static const Color owner = Color(0xFFFFD600);
  static const Color onOwner = Color(0xDE000000);

  static const Color liked = Color(0xFFFF3B5C);

  /// Keeps white text and icons readable on bright video.
  static const List<Shadow> onVideoShadows = [
    Shadow(color: Color(0xB8000000), blurRadius: 4, offset: Offset(0, 1)),
  ];
}
