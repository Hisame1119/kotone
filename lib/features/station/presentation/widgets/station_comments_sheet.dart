import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_live_chat_models.dart';
import '../controllers/station_live_chat_controller.dart';
import 'live_chat_image.dart';

/// Read-only live chat comments sheet for the station live screen.
///
/// Displays incoming messages without any composer, super-chat, or moderation
/// controls. Supports drag-down dismissal from the header handle/bar.
class StationCommentsSheet extends ConsumerStatefulWidget {
  const StationCommentsSheet({
    super.key,
    required this.onClose,
    this.onHeaderDragStart,
    this.onHeaderDragUpdate,
    this.onHeaderDragEnd,
    this.onHeaderDragCancel,
  });

  final VoidCallback onClose;
  final GestureDragStartCallback? onHeaderDragStart;
  final GestureDragUpdateCallback? onHeaderDragUpdate;
  final GestureDragEndCallback? onHeaderDragEnd;
  final VoidCallback? onHeaderDragCancel;

  @override
  ConsumerState<StationCommentsSheet> createState() =>
      _StationCommentsSheetState();
}

class _StationCommentsSheetState extends ConsumerState<StationCommentsSheet> {
  final ScrollController _scrollController = ScrollController();
  bool _followBottom = true;
  int _lastMessageCount = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    _followBottom = (pos.maxScrollExtent - pos.pixels) <= 48.0;
  }

  void _scrollToBottomIfFollowing() {
    if (!_followBottom || !_scrollController.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients || !_followBottom) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(stationLiveChatControllerProvider);
    final l10n = context.l10n;
    final surface = context.kotoneTheme;

    if (chatState.messages.length != _lastMessageCount) {
      _lastMessageCount = chatState.messages.length;
      if (_lastMessageCount > 0) {
        _scrollToBottomIfFollowing();
      }
    }

    return DecoratedBox(
      key: const Key('station_comments_sheet'),
      decoration: BoxDecoration(
        color: const Color(0xEB10111A),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        child: Column(
          children: [
            GestureDetector(
              key: const Key('station_comments_drag_header'),
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: widget.onHeaderDragStart,
              onVerticalDragUpdate: widget.onHeaderDragUpdate,
              onVerticalDragEnd: widget.onHeaderDragEnd,
              onVerticalDragCancel: widget.onHeaderDragCancel,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.stationLiveChat,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        Semantics(
                          container: true,
                          button: true,
                          label: l10n.commonClose,
                          excludeSemantics: true,
                          child: SizedBox(
                            width: kMinTapTarget,
                            height: kMinTapTarget,
                            child: IconButton(
                              key: const Key('station_comments_close_btn'),
                              tooltip: l10n.commonClose,
                              constraints: kMinTapTargetConstraints,
                              padding: EdgeInsets.zero,
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: const Size(
                                  kMinTapTarget,
                                  kMinTapTarget,
                                ),
                              ),
                              onPressed: widget.onClose,
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 22,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ],
              ),
            ),
            Expanded(child: _buildBody(context, chatState, surface)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    StationLiveChatState chatState,
    KotoneSurfaceTheme surface,
  ) {
    final l10n = context.l10n;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 12.0;

    if (chatState.status == StationLiveChatStatus.loading &&
        chatState.messages.isEmpty) {
      return Center(
        key: const Key('station_comments_loading'),
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.menuLoading,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (chatState.status == StationLiveChatStatus.unavailable) {
      return Center(
        key: const Key('station_comments_unavailable'),
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 16, 24, bottomPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.comments_disabled_outlined,
                size: 32,
                color: Colors.white.withValues(alpha: 0.56),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.stationLiveChatUnavailable,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (chatState.status == StationLiveChatStatus.error &&
        chatState.messages.isEmpty) {
      return Center(
        key: const Key('station_comments_error'),
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 16, 24, bottomPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off_rounded, size: 30, color: surface.errorColor),
              const SizedBox(height: 10),
              Text(
                l10n.errorNetwork,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: Colors.white.withValues(alpha: 0.80),
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kMinTapTarget),
                child: FilledButton.tonal(
                  key: const Key('station_comments_retry_btn'),
                  onPressed: () => unawaited(
                    ref
                        .read(stationLiveChatControllerProvider.notifier)
                        .retry(),
                  ),
                  child: Text(l10n.commonRetry),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (chatState.messages.isEmpty) {
      return Center(
        key: const Key('station_comments_empty'),
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 16, 24, bottomPad),
          child: Text(
            l10n.stationLiveChatEmpty,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ),
        ),
      );
    }

    return ListView.builder(
      key: const Key('station_comments_list'),
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(14, 10, 14, bottomPad),
      itemCount: chatState.messages.length,
      itemBuilder: (context, index) =>
          _LiveChatMessageRow(message: chatState.messages[index]),
    );
  }
}

/// One sheet row, mirroring YouTube live chat: normal messages are compact
/// single-flow inline rows; paid/membership items are colored cards.
class _LiveChatMessageRow extends StatelessWidget {
  const _LiveChatMessageRow({required this.message});

  final StationLiveChatMessage message;

  static TextStyle _style(double size, Color color, [FontWeight? weight]) =>
      TextStyle(fontSize: size, height: 1.35, fontWeight: weight, color: color);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: message.isHighlighted ? _card(context) : _inline(context),
  );

  Widget _inline(BuildContext context) {
    final badges = message.badges;
    final authorColor = badges.contains(StationLiveChatAuthorBadge.owner)
        ? const Color(0xFFFFD54F)
        : badges.contains(StationLiveChatAuthorBadge.moderator)
        ? const Color(0xFF64B5F6)
        : Colors.white.withValues(alpha: 0.72);
    final badge = _badgeIcon(badges);
    final bodyStyle = _style(13.5, Colors.white);
    return _avatarRow(
      Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: message.authorName,
              style: _style(12.5, authorColor, FontWeight.w500),
            ),
            if (badge != null)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 3),
                  child: badge,
                ),
              ),
            TextSpan(text: '  ', style: bodyStyle),
            ...liveChatMessageSpans(context, message, bodyStyle),
          ],
        ),
      ),
    );
  }

  Widget _avatarRow(Widget child) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _chatAvatar(message),
      const SizedBox(width: 8),
      Expanded(child: child),
    ],
  );

  // Fallback color pairs (teal paid / green membership, header darker).
  static const _paidHeader = (Color(0xFF00BFA5), Color(0xFF000000));
  static const _paidBody = (Color(0xFFA7FFEB), Color(0xFF000000));
  static const _memberHeader = (Color(0xFF0F9D58), Color(0xFFFFFFFF));
  static const _memberBody = (Color(0xFFB9F6CA), Color(0xFF000000));

  /// Adopts a color pair only when both halves are present.
  (Color, Color) _band(int? bg, int? fg, (Color, Color) fallback) =>
      bg == null || fg == null ? fallback : (Color(bg), Color(fg));

  Widget _card(BuildContext context) {
    final kind = message.kind;
    final isMembership = kind == StationLiveChatMessageKind.membership;
    final isSticker = kind == StationLiveChatMessageKind.sticker;
    final (headerBg, headerText) = _band(
      message.headerBackgroundColorValue,
      message.headerTextColorValue,
      isMembership ? _memberHeader : _paidHeader,
    );
    final (bodyBg, bodyText) = _band(
      message.bodyBackgroundColorValue,
      message.bodyTextColorValue,
      isMembership ? _memberBody : _paidBody,
    );
    final cardKey = switch (kind) {
      StationLiveChatMessageKind.paid => const Key(
        'station_live_chat_paid_card',
      ),
      StationLiveChatMessageKind.membership => const Key(
        'station_live_chat_member_card',
      ),
      StationLiveChatMessageKind.sticker => const Key(
        'station_live_chat_sticker_card',
      ),
      StationLiveChatMessageKind.normal => const Key(
        'station_live_chat_paid_card',
      ),
    };
    final headerLine = isMembership
        ? message.headerSubtext
        : message.purchaseAmountText;
    final hasStickerUrl =
        message.stickerImageUrl != null && message.stickerImageUrl!.isNotEmpty;
    final hasStickerLabel =
        message.stickerLabel != null && message.stickerLabel!.isNotEmpty;
    final showBody = isSticker
        ? (hasStickerUrl || hasStickerLabel)
        : (message.text.isNotEmpty && message.text != message.headerSubtext);
    const bandPadding = EdgeInsets.symmetric(horizontal: 10, vertical: 8);
    final bodyStyle = _style(13.5, bodyText);
    return ClipRRect(
      key: cardKey,
      borderRadius: BorderRadius.circular(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ColoredBox(
            color: headerBg,
            child: Padding(
              padding: bandPadding,
              child: _avatarRow(
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: message.authorName,
                        style: _style(
                          12.5,
                          headerText.withValues(alpha: 0.85),
                          FontWeight.w500,
                        ),
                      ),
                      if (headerLine != null && headerLine.isNotEmpty)
                        TextSpan(
                          text: '\n$headerLine',
                          style: _style(14, headerText, FontWeight.w700),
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
                child: isSticker
                    ? (hasStickerUrl
                          ? Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: LiveChatStickerImage(
                                key: const Key(
                                  'station_live_chat_sticker_image',
                                ),
                                url: message.stickerImageUrl!,
                                size: 72,
                                fallbackLabel: message.stickerLabel,
                                textStyle: bodyStyle,
                              ),
                            )
                          : Text(message.stickerLabel!, style: bodyStyle))
                    : Text.rich(
                        TextSpan(
                          children: liveChatMessageSpans(
                            context,
                            message,
                            bodyStyle,
                          ),
                        ),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

Widget _chatAvatar(StationLiveChatMessage message) {
  final provider = resolveArtworkImageProvider(
    message.authorPhotoUrl,
    targetSize: 64,
  );
  final initial = message.authorName.isEmpty
      ? '?'
      : message.authorName.characters.first.toUpperCase();
  return ClipOval(
    child: SizedBox(
      width: 24,
      height: 24,
      child: provider != null
          ? Image(
              image: provider,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _InitialAvatar(initial: initial),
            )
          : _InitialAvatar(initial: initial),
    ),
  );
}

/// Inline role badge icon (owner/moderator first), or null if none.
Widget? _badgeIcon(List<StationLiveChatAuthorBadge> badges) {
  for (final badge in StationLiveChatAuthorBadge.values) {
    if (!badges.contains(badge)) continue;
    return switch (badge) {
      StationLiveChatAuthorBadge.owner => const Icon(
        Icons.star_rounded,
        size: 13,
        color: Color(0xFFFFD54F),
      ),
      StationLiveChatAuthorBadge.moderator => const Icon(
        Icons.shield_rounded,
        size: 13,
        color: Color(0xFF64B5F6),
      ),
      StationLiveChatAuthorBadge.verified => Icon(
        Icons.verified_rounded,
        size: 13,
        color: Colors.white.withValues(alpha: 0.72),
      ),
      StationLiveChatAuthorBadge.member => const Icon(
        Icons.card_membership_rounded,
        size: 13,
        color: Color(0xFF69F0AE),
      ),
    };
  }
  return null;
}

/// Compact top-faded live chat overlay shown over the lower portion of the
/// vertical station player, matching YouTube's mobile vertical live feed.
class StationLiveChatOverlay extends StatefulWidget {
  const StationLiveChatOverlay({
    super.key,
    required this.messages,
    required this.maxHeight,
    required this.onTap,
  });

  final List<StationLiveChatMessage> messages;
  final double maxHeight;
  final VoidCallback onTap;

  @override
  State<StationLiveChatOverlay> createState() => _StationLiveChatOverlayState();
}

class _StationLiveChatOverlayState extends State<StationLiveChatOverlay> {
  final ScrollController _scrollController = ScrollController();
  int _lastMessageCount = 0;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (widget.messages.length != _lastMessageCount) {
      _lastMessageCount = widget.messages.length;
      if (_lastMessageCount > 0) {
        _scrollToBottom();
      }
    }

    return Semantics(
      container: true,
      button: true,
      label: l10n.stationLiveChat,
      excludeSemantics: true,
      child: GestureDetector(
        key: const Key('station_live_chat_overlay'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: kMinTapTarget,
            maxHeight: widget.maxHeight,
          ),
          child: ShaderMask(
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.white, Colors.white],
              stops: [0.0, 0.28, 1.0],
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            child: ListView.builder(
              controller: _scrollController,
              physics: const NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: 18, bottom: 2),
              itemCount: widget.messages.length,
              itemBuilder: (context, index) =>
                  _LiveChatOverlayRow(message: widget.messages[index]),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveChatOverlayRow extends StatelessWidget {
  const _LiveChatOverlayRow({required this.message});

  final StationLiveChatMessage message;

  static const List<Shadow> _textShadows = [
    Shadow(color: Color(0xB8000000), blurRadius: 4, offset: Offset(0, 1)),
  ];

  @override
  Widget build(BuildContext context) {
    final isOwner = message.badges.contains(StationLiveChatAuthorBadge.owner);
    final isMod = message.badges.contains(StationLiveChatAuthorBadge.moderator);
    final isVerified = message.badges.contains(
      StationLiveChatAuthorBadge.verified,
    );
    final authorColor = isOwner
        ? const Color(0xFFFFD54F)
        : isMod
        ? const Color(0xFF64B5F6)
        : Colors.white.withValues(alpha: 0.78);
    final avatarProvider = resolveArtworkImageProvider(
      message.authorPhotoUrl,
      targetSize: 56,
    );
    final initial = message.authorName.isEmpty
        ? '?'
        : message.authorName.characters.first.toUpperCase();

    const overlayBodyStyle = TextStyle(
      fontSize: 13,
      height: 1.32,
      fontWeight: FontWeight.w500,
      color: Colors.white,
      shadows: _textShadows,
    );
    final authorPrefixSpans = <InlineSpan>[
      TextSpan(
        text: message.authorName,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.32,
          fontWeight: FontWeight.w700,
          color: authorColor,
          shadows: _textShadows,
        ),
      ),
      if (isOwner)
        const WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: 3),
            child: Icon(Icons.star_rounded, size: 13, color: Color(0xFFFFD54F)),
          ),
        )
      else if (isMod)
        const WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: 3),
            child: Icon(
              Icons.shield_rounded,
              size: 13,
              color: Color(0xFF64B5F6),
            ),
          ),
        )
      else if (isVerified)
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 3),
            child: Icon(
              Icons.verified_rounded,
              size: 13,
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
        ),
    ];

    Widget content;
    if (message.kind == StationLiveChatMessageKind.sticker) {
      final hasAmount =
          message.purchaseAmountText != null &&
          message.purchaseAmountText!.isNotEmpty;
      final hasStickerUrl =
          message.stickerImageUrl != null &&
          message.stickerImageUrl!.isNotEmpty;
      final hasStickerLabel =
          message.stickerLabel != null && message.stickerLabel!.isNotEmpty;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text.rich(
            TextSpan(
              children: [
                ...authorPrefixSpans,
                if (hasAmount)
                  TextSpan(
                    text: '  ${message.purchaseAmountText}',
                    style: overlayBodyStyle,
                  ),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (hasStickerUrl)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LiveChatStickerImage(
                key: const Key('station_live_chat_overlay_sticker_image'),
                url: message.stickerImageUrl!,
                size: 40,
                fallbackLabel: message.stickerLabel,
                textStyle: overlayBodyStyle,
                maxFallbackLines: 2,
                includeSemantics: false,
              ),
            )
          else if (hasStickerLabel)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                message.stickerLabel!,
                style: overlayBodyStyle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      );
    } else {
      final bodySpans = message.runs.isNotEmpty
          ? liveChatMessageSpans(
              context,
              message,
              overlayBodyStyle,
              includeSemantics: false,
            )
          : <InlineSpan>[
              TextSpan(
                text: message.text.isNotEmpty
                    ? message.text
                    : (message.purchaseAmountText ??
                          message.headerSubtext ??
                          ''),
                style: overlayBodyStyle,
              ),
            ];
      content = Text.rich(
        TextSpan(
          children: [
            ...authorPrefixSpans,
            const TextSpan(text: '  ', style: overlayBodyStyle),
            ...bodySpans,
          ],
        ),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipOval(
            child: SizedBox(
              width: 24,
              height: 24,
              child: avatarProvider != null
                  ? Image(
                      image: avatarProvider,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          _InitialAvatar(initial: initial),
                    )
                  : _InitialAvatar(initial: initial),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: content),
        ],
      ),
    );
  }
}

class _InitialAvatar extends StatelessWidget {
  const _InitialAvatar({required this.initial});

  final String initial;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.white.withValues(alpha: 0.16),
      child: Center(
        child: Text(
          initial,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
