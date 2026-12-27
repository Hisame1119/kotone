import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../controllers/station_live_chat_controller.dart';
import 'station_channel_row.dart';
import 'station_live_palette.dart';
import 'station_panel_button.dart';

/// Lower panel beneath the 16:9 station video while live chat is closed.
///
/// Title, channel and actions stay available in every loading state; only the
/// description card below them reflects the plain-text description request.
class StationDescriptionPanel extends ConsumerWidget {
  const StationDescriptionPanel({
    super.key,
    required this.track,
    required this.isLiked,
    required this.onToggleLike,
    required this.onOpenLiveChat,
    required this.onOpenVertical,
    required this.onOpenInYouTube,
  });

  final YtmTrack track;
  final bool isLiked;
  final VoidCallback onToggleLike;
  final VoidCallback onOpenLiveChat;
  final VoidCallback onOpenVertical;
  final VoidCallback onOpenInYouTube;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(stationDescriptionControllerProvider);
    // The controller may still hold the previous station for a frame, or while
    // the chat header is only being dragged. Never show another station's text.
    final descState = loaded.videoId == track.videoId
        ? loaded
        : const StationDescriptionState();
    final chatDetails = ref.watch(
      stationLiveChatControllerProvider.select(
        (s) => s.videoId == track.videoId ? s.streamDetails : null,
      ),
    );
    final details = descState.details ?? chatDetails;
    final l10n = context.l10n;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 16.0;

    return DecoratedBox(
      key: const Key('station_description_panel'),
      decoration: const BoxDecoration(
        color: StationLivePalette.surface,
        borderRadius: StationLivePalette.panelRadius,
      ),
      child: SingleChildScrollView(
        key: const Key('station_description_scroll'),
        padding: EdgeInsets.only(
          top: StationPanelButton.topInset,
          bottom: bottomPad,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: 16,
                end: StationPanelButton.endInset,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: kMinTapTarget,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        heightFactor: 1,
                        child: Text(
                          track.title,
                          key: const Key('station_description_track_title'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            height: 1.3,
                            fontWeight: FontWeight.w700,
                            color: StationLivePalette.primaryText,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StationPanelButton(
                    key: const Key('station_description_vertical_btn'),
                    icon: Icons.stay_current_portrait_rounded,
                    label: l10n.stationLayoutVertical,
                    onPressed: onOpenVertical,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: StationChannelRow(
                channelName: track.artist,
                avatarUrl: details?.channelAvatarUrl,
                viewerCount: details?.viewerCountAt(
                  ref.watch(stationClockProvider)(),
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _ActionPill(
                    pillKey: const Key('station_reopen_chat_btn'),
                    icon: Icons.chat_bubble_outline_rounded,
                    label: l10n.stationOpenLiveChat,
                    onTap: onOpenLiveChat,
                  ),
                  const SizedBox(width: 8),
                  _ActionPill(
                    pillKey: const Key('station_description_like_btn'),
                    icon: isLiked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    iconColor: isLiked ? StationLivePalette.liked : null,
                    label: l10n.menuLike,
                    semanticLabel: isLiked ? l10n.menuUnlike : l10n.menuLike,
                    onTap: onToggleLike,
                  ),
                  const SizedBox(width: 8),
                  _ActionPill(
                    pillKey: const Key('station_description_youtube_btn'),
                    icon: Icons.open_in_new_rounded,
                    label: l10n.stationOpenInYouTube,
                    onTap: onOpenInYouTube,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.all(12),
              constraints: const BoxConstraints(minHeight: 96),
              decoration: BoxDecoration(
                color: StationLivePalette.raised,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.stationDescriptionTitle,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                      color: StationLivePalette.primaryText,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _buildDescription(context, ref, descState),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDescription(
    BuildContext context,
    WidgetRef ref,
    StationDescriptionState descState,
  ) {
    final l10n = context.l10n;
    const secondaryStyle = TextStyle(
      fontSize: 14,
      height: 1.4,
      color: StationLivePalette.secondaryText,
    );
    switch (descState.status) {
      case StationDescriptionStatus.idle:
        return const SizedBox.shrink();
      case StationDescriptionStatus.loading:
        return Row(
          key: const Key('station_description_loading'),
          children: [
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: StationLivePalette.secondaryText,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.menuLoading, style: secondaryStyle)),
          ],
        );
      case StationDescriptionStatus.error:
        return Column(
          key: const Key('station_description_error'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.wifi_off_rounded,
                  size: 20,
                  color: context.kotoneTheme.errorColor,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(l10n.errorNetwork, style: secondaryStyle)),
              ],
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kMinTapTarget),
              child: FilledButton.tonal(
                key: const Key('station_description_retry_btn'),
                onPressed: () => unawaited(
                  ref
                      .read(stationDescriptionControllerProvider.notifier)
                      .retry(),
                ),
                child: Text(l10n.commonRetry),
              ),
            ),
          ],
        );
      case StationDescriptionStatus.empty:
        return Text(
          l10n.stationDescriptionEmpty,
          key: const Key('station_description_empty'),
          style: secondaryStyle,
        );
      case StationDescriptionStatus.ready:
        return Text(
          descState.description ?? '',
          key: const Key('station_description_text'),
          style: const TextStyle(
            fontSize: 14,
            height: 1.45,
            color: StationLivePalette.primaryText,
          ),
        );
    }
  }
}

/// Rounded YouTube-style action chip with a tap area of at least 44pt.
class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.pillKey,
    required this.icon,
    required this.label,
    required this.onTap,
    this.semanticLabel,
    this.iconColor,
  });

  final Key pillKey;
  final IconData icon;
  final Color? iconColor;
  final String label;
  final String? semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: semanticLabel ?? label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: pillKey,
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinTapTarget,
              minWidth: kMinTapTarget,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Ink(
                decoration: BoxDecoration(
                  color: StationLivePalette.raised,
                  borderRadius: BorderRadius.circular(999),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 18,
                      color: iconColor ?? StationLivePalette.primaryText,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      label,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: StationLivePalette.primaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
