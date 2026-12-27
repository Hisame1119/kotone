import 'package:material_ui/material_ui.dart';

import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_live_chat_models.dart';
import 'live_chat_image.dart';
import 'station_channel_row.dart';
import 'station_live_palette.dart';

const double _authorFontSize = 13;
const double _bodyFontSize = 14;
const double _lineHeight = 1.35;
const double _badgeSize = 16;

// Fallback card colors as (background, text) when YouTube sends none.
const _paidHeader = (Color(0xFF00BFA5), Color(0xFF000000));
const _paidBody = (Color(0xFFA7FFEB), Color(0xFF000000));
const _memberHeader = (Color(0xFF0F9D58), Color(0xFFFFFFFF));
const _memberBody = (Color(0xFFB9F6CA), Color(0xFF000000));

/// Adopts a color pair only when both halves are present.
(Color, Color) _band(int? bg, int? fg, (Color, Color) fallback) =>
    bg == null || fg == null ? fallback : (Color(bg), Color(fg));

(Color, Color) _headerColors(StationLiveChatMessage message) => _band(
  message.headerBackgroundColorValue,
  message.headerTextColorValue,
  message.kind == StationLiveChatMessageKind.membership
      ? _memberHeader
      : _paidHeader,
);

bool _has(String? value) => value != null && value.isNotEmpty;

Widget _chatAvatar(StationLiveChatMessage message, double size) {
  final provider = resolveArtworkImageProvider(
    message.authorPhotoUrl,
    targetSize: 64,
  );
  final initial = StationInitialAvatar(name: message.authorName, size: size);
  return ExcludeSemantics(
    child: ClipOval(
      child: SizedBox.square(
        dimension: size,
        child: provider == null
            ? initial
            : Image(
                image: provider,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => initial,
              ),
      ),
    ),
  );
}

/// Inline spans for the author: colored name (an owner is a yellow pill)
/// followed by role badges, as in YouTube live chat.
List<InlineSpan> _authorSpans(
  BuildContext context,
  StationLiveChatMessage message, {
  required Color defaultColor,
  FontWeight weight = FontWeight.w500,
  List<Shadow>? shadows,
}) {
  final badges = message.badges;
  final isOwner = badges.contains(StationLiveChatAuthorBadge.owner);
  final isModerator = badges.contains(StationLiveChatAuthorBadge.moderator);
  final isMember = badges.contains(StationLiveChatAuthorBadge.member);
  final style = TextStyle(
    fontSize: _authorFontSize,
    height: _lineHeight,
    fontWeight: weight,
    color: isModerator
        ? StationLivePalette.moderator
        : isMember
        ? StationLivePalette.member
        : defaultColor,
    shadows: shadows,
  );

  // WidgetSpan already scales its child with the text, so children opt out of
  // text scaling themselves.
  WidgetSpan inline(Widget child, {double start = 4}) => WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    style: style.copyWith(height: 1.0),
    child: Padding(
      padding: EdgeInsetsDirectional.only(start: start),
      child: child,
    ),
  );

  return [
    if (isOwner)
      inline(
        DecoratedBox(
          key: const Key('station_live_chat_owner_pill'),
          decoration: BoxDecoration(
            color: StationLivePalette.owner,
            borderRadius: BorderRadius.circular(3),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            child: Text(
              message.authorName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: TextScaler.noScaling,
              style: const TextStyle(
                fontSize: _authorFontSize,
                height: 1.15,
                fontWeight: FontWeight.w600,
                color: StationLivePalette.onOwner,
              ),
            ),
          ),
        ),
        start: 0,
      )
    else
      TextSpan(text: message.authorName, style: style),
    if (badges.contains(StationLiveChatAuthorBadge.verified))
      inline(
        Icon(
          Icons.verified_rounded,
          size: 13,
          color: defaultColor,
          shadows: shadows,
        ),
      ),
    if (isModerator)
      inline(
        Icon(
          Icons.build_rounded,
          size: 13,
          color: StationLivePalette.moderator,
          shadows: shadows,
        ),
      ),
    if (isMember)
      inline(
        LiveChatBadgeImage(
          url: message.memberBadgeImageUrl,
          size: _badgeSize,
          fallback: Icon(
            Icons.card_membership_rounded,
            size: 13,
            color: StationLivePalette.member,
            shadows: shadows,
          ),
        ),
      ),
  ];
}

/// One live chat sheet row, mirroring YouTube live chat: normal messages are
/// compact single-flow inline rows; paid/membership items are colored cards.
class StationLiveChatRow extends StatelessWidget {
  const StationLiveChatRow({super.key, required this.message});

  final StationLiveChatMessage message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: message.isHighlighted ? _card(context) : _inline(context),
  );

  Widget _inline(BuildContext context) {
    const bodyStyle = TextStyle(
      fontSize: _bodyFontSize,
      height: _lineHeight,
      color: StationLivePalette.primaryText,
    );
    return _avatarRow(
      24,
      Text.rich(
        TextSpan(
          children: [
            ..._authorSpans(
              context,
              message,
              defaultColor: StationLivePalette.secondaryText,
            ),
            const TextSpan(text: '  ', style: bodyStyle),
            ...liveChatMessageSpans(context, message, bodyStyle),
          ],
        ),
      ),
    );
  }

  Widget _avatarRow(double avatarSize, Widget child) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _chatAvatar(message, avatarSize),
      const SizedBox(width: 12),
      Expanded(
        child: Padding(padding: const EdgeInsets.only(top: 2), child: child),
      ),
    ],
  );

  Widget _card(BuildContext context) {
    final kind = message.kind;
    final isMembership = kind == StationLiveChatMessageKind.membership;
    final isSticker = kind == StationLiveChatMessageKind.sticker;
    final (headerBg, headerText) = _headerColors(message);
    final (bodyBg, bodyText) = _band(
      message.bodyBackgroundColorValue,
      message.bodyTextColorValue,
      isMembership ? _memberBody : _paidBody,
    );
    final cardKey = Key(switch (kind) {
      StationLiveChatMessageKind.membership => 'station_live_chat_member_card',
      StationLiveChatMessageKind.sticker => 'station_live_chat_sticker_card',
      _ => 'station_live_chat_paid_card',
    });
    final headerLine = isMembership
        ? message.headerSubtext
        : message.purchaseAmountText;
    final showBody = isSticker
        ? _has(message.stickerImageUrl) || _has(message.stickerLabel)
        : message.text.isNotEmpty && message.text != message.headerSubtext;
    const bandPadding = EdgeInsets.all(12);
    final bodyStyle = TextStyle(
      fontSize: _bodyFontSize,
      height: _lineHeight,
      color: bodyText,
    );
    return ClipRRect(
      key: cardKey,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ColoredBox(
            color: headerBg,
            child: Padding(
              padding: bandPadding,
              child: _avatarRow(
                32,
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: message.authorName,
                        style: TextStyle(
                          fontSize: _authorFontSize,
                          height: _lineHeight,
                          fontWeight: FontWeight.w500,
                          color: headerText.withValues(alpha: 0.85),
                        ),
                      ),
                      if (_has(headerLine))
                        TextSpan(
                          text: '\n$headerLine',
                          style: TextStyle(
                            fontSize: 15,
                            height: _lineHeight,
                            fontWeight: FontWeight.w700,
                            color: headerText,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (showBody)
            ColoredBox(
              color: bodyBg,
              child: Padding(
                padding: bandPadding,
                child: !isSticker
                    ? Text.rich(
                        TextSpan(
                          children: liveChatMessageSpans(
                            context,
                            message,
                            bodyStyle,
                          ),
                        ),
                      )
                    : _has(message.stickerImageUrl)
                    ? Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: LiveChatStickerImage(
                          key: const Key('station_live_chat_sticker_image'),
                          url: message.stickerImageUrl!,
                          size: 72,
                          fallbackLabel: message.stickerLabel,
                          textStyle: bodyStyle,
                        ),
                      )
                    : Text(message.stickerLabel!, style: bodyStyle),
              ),
            ),
        ],
      ),
    );
  }
}

/// Transparent live chat row drawn over the vertical video. The overlay is a
/// single button for screen readers, so rows add no semantics of their own.
class StationLiveChatOverlayRow extends StatelessWidget {
  const StationLiveChatOverlayRow({super.key, required this.message});

  final StationLiveChatMessage message;

  static const TextStyle _bodyStyle = TextStyle(
    fontSize: 13.5,
    height: _lineHeight,
    fontWeight: FontWeight.w500,
    color: Colors.white,
    shadows: StationLivePalette.onVideoShadows,
  );

  @override
  Widget build(BuildContext context) {
    final isSticker = message.kind == StationLiveChatMessageKind.sticker;
    final isMembership = message.kind == StationLiveChatMessageKind.membership;
    final chipText = isMembership
        ? message.headerSubtext
        : message.purchaseAmountText;
    final showText =
        !isSticker &&
        message.text.isNotEmpty &&
        message.text != message.headerSubtext;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _chatAvatar(message, 24),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      ..._authorSpans(
                        context,
                        message,
                        defaultColor: Colors.white.withValues(alpha: 0.82),
                        weight: FontWeight.w700,
                        shadows: StationLivePalette.onVideoShadows,
                      ),
                      if (message.isHighlighted && _has(chipText)) ...[
                        const TextSpan(text: '  ', style: _bodyStyle),
                        _chip(chipText!),
                      ],
                      if (showText) ...[
                        const TextSpan(text: '  ', style: _bodyStyle),
                        ...liveChatMessageSpans(
                          context,
                          message,
                          _bodyStyle,
                          includeSemantics: false,
                        ),
                      ],
                    ],
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                if (isSticker && _has(message.stickerImageUrl))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: LiveChatStickerImage(
                      key: const Key('station_live_chat_overlay_sticker_image'),
                      url: message.stickerImageUrl!,
                      size: 40,
                      fallbackLabel: message.stickerLabel,
                      textStyle: _bodyStyle,
                      maxFallbackLines: 2,
                      includeSemantics: false,
                    ),
                  )
                else if (isSticker && _has(message.stickerLabel))
                  Text(
                    message.stickerLabel!,
                    style: _bodyStyle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Purchase amount or membership note in the card's header colors.
  InlineSpan _chip(String text) {
    final (background, foreground) = _headerColors(message);
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      style: _bodyStyle.copyWith(height: 1.0),
      child: DecoratedBox(
        key: const Key('station_live_chat_overlay_chip'),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: 12,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}
