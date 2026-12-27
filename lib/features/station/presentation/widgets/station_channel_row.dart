import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_l10n.dart';
import 'live_chat_image.dart';
import 'station_live_badge.dart';
import 'station_live_palette.dart';

/// Round channel avatar that falls back to the channel's initial while loading
/// and when the image is missing, rejected or fails to load.
class StationChannelAvatar extends StatelessWidget {
  const StationChannelAvatar({
    super.key,
    required this.channelName,
    required this.imageUrl,
    required this.size,
  });

  final String channelName;
  final String? imageUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initial = StationInitialAvatar(name: channelName, size: size);
    final url = imageUrl;
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: size,
          child: url == null
              ? initial
              : Image(
                  image: buildLiveChatImageProvider(
                    url,
                    maxDecodePx: (size * MediaQuery.devicePixelRatioOf(context))
                        .ceil(),
                  ),
                  fit: BoxFit.cover,
                  frameBuilder: (_, child, frame, sync) =>
                      sync || frame != null ? child : initial,
                  errorBuilder: (_, _, _) => initial,
                ),
        ),
      ),
    );
  }
}

/// First letter of [name] on a neutral disc.
class StationInitialAvatar extends StatelessWidget {
  const StationInitialAvatar({
    super.key,
    required this.name,
    required this.size,
  });

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF4A4A4A),
      child: Center(
        child: Text(
          name.isEmpty ? '?' : name.characters.first.toUpperCase(),
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * 0.48,
            height: 1.0,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

/// Channel avatar, name, LIVE badge and (when recent) the viewer count.
class StationChannelRow extends StatelessWidget {
  const StationChannelRow({
    super.key,
    required this.channelName,
    required this.avatarUrl,
    required this.viewerCount,
    this.avatarSize = 36,
    this.shadows,
  });

  final String channelName;
  final String? avatarUrl;
  final int? viewerCount;
  final double avatarSize;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final viewers = viewerCount;
    return Row(
      children: [
        StationChannelAvatar(
          channelName: channelName,
          imageUrl: avatarUrl,
          size: avatarSize,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                channelName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: StationLivePalette.primaryText,
                  shadows: shadows,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  const StationLiveBadge(compact: true),
                  if (viewers != null) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        context.l10n.stationViewerCount(viewers),
                        key: const Key('station_viewer_count'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.25,
                          color: shadows == null
                              ? StationLivePalette.secondaryText
                              : Colors.white.withValues(alpha: 0.9),
                          shadows: shadows,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
