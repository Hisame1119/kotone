import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_live_chat_models.dart';
import '../controllers/station_live_chat_controller.dart';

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
  });

  final VoidCallback onClose;
  final GestureDragStartCallback? onHeaderDragStart;
  final GestureDragUpdateCallback? onHeaderDragUpdate;
  final GestureDragEndCallback? onHeaderDragEnd;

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

class _LiveChatMessageRow extends StatelessWidget {
  const _LiveChatMessageRow({required this.message});

  final StationLiveChatMessage message;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final isOwner = message.badges.contains(StationLiveChatAuthorBadge.owner);
    final isMod = message.badges.contains(StationLiveChatAuthorBadge.moderator);
    final authorColor = isOwner
        ? const Color(0xFFFFD54F)
        : isMod
        ? const Color(0xFF64B5F6)
        : Colors.white.withValues(alpha: 0.72);
    final avatarProvider = resolveArtworkImageProvider(
      message.authorPhotoUrl,
      targetSize: 64,
    );
    final initial = message.authorName.isEmpty
        ? '?'
        : message.authorName.characters.first.toUpperCase();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: message.isHighlighted
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
          : EdgeInsets.zero,
      decoration: message.isHighlighted
          ? BoxDecoration(
              color: surface.accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: surface.accent.withValues(alpha: 0.30)),
            )
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipOval(
            child: SizedBox(
              width: 26,
              height: 26,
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
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      message.authorName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: authorColor,
                      ),
                    ),
                    if (isOwner)
                      const Icon(
                        Icons.star_rounded,
                        size: 13,
                        color: Color(0xFFFFD54F),
                      )
                    else if (isMod)
                      const Icon(
                        Icons.shield_rounded,
                        size: 13,
                        color: Color(0xFF64B5F6),
                      )
                    else if (message.badges.contains(
                      StationLiveChatAuthorBadge.verified,
                    ))
                      Icon(
                        Icons.verified_rounded,
                        size: 13,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  message.text,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.32,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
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
