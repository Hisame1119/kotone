import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_l10n.dart';
import 'station_live_palette.dart';

/// Trailing action column of the vertical station player: like, live chat,
/// description and more. Playback controls stay in `StationMiniPlayer` (#214).
class StationActionRail extends StatelessWidget {
  const StationActionRail({
    super.key,
    required this.isLiked,
    required this.showLabels,
    required this.enabled,
    required this.onLike,
    required this.onOpenChat,
    required this.onOpenDescription,
    required this.onMore,
  });

  static const double width = 72;

  final bool isLiked;

  /// Hidden on short screens and at large text sizes; screen reader labels are
  /// always present.
  final bool showLabels;

  /// False for neighboring pages, which stay visible but inert.
  final bool enabled;
  final VoidCallback onLike;
  final VoidCallback onOpenChat;
  final VoidCallback onOpenDescription;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SizedBox(
      key: enabled ? const Key('station_action_rail') : null,
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(
            'station_rail_like_btn',
            icon: isLiked
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            color: isLiked ? StationLivePalette.liked : Colors.white,
            label: l10n.menuLike,
            semanticLabel: isLiked ? l10n.menuUnlike : l10n.menuLike,
            onTap: onLike,
          ),
          _button(
            'station_rail_chat_btn',
            icon: Icons.chat_bubble_outline_rounded,
            label: l10n.stationLiveChat,
            semanticLabel: l10n.stationOpenLiveChat,
            onTap: onOpenChat,
          ),
          _button(
            'station_rail_description_btn',
            icon: Icons.notes_rounded,
            label: l10n.stationDescriptionTitle,
            onTap: onOpenDescription,
          ),
          _button(
            'station_more_btn',
            icon: Icons.more_horiz_rounded,
            label: l10n.playerMoreActions,
            onTap: onMore,
          ),
        ],
      ),
    );
  }

  Widget _button(
    String key, {
    required IconData icon,
    required VoidCallback onTap,
    String? label,
    String? semanticLabel,
    Color color = Colors.white,
  }) {
    final action = enabled ? onTap : null;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: semanticLabel ?? label,
      onTap: action,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkResponse(
          key: enabled ? Key(key) : null,
          onTap: action,
          radius: 32,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 28,
                  color: color,
                  shadows: StationLivePalette.onVideoShadows,
                ),
                if (showLabels && label != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3, bottom: 9),
                    // Shrink rather than wrap: Japanese and Chinese labels
                    // would otherwise break in the middle of a word.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          shadows: StationLivePalette.onVideoShadows,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
