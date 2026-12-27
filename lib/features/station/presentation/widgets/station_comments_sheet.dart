import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';
import '../../domain/station_live_chat_models.dart';
import '../controllers/station_live_chat_controller.dart';
import 'station_chat_rows.dart';
import 'station_live_palette.dart';
import 'station_panel_button.dart';

/// Read-only live chat comments sheet for the station live screen.
///
/// Displays incoming messages without any composer, super-chat, or moderation
/// controls. Supports drag-down dismissal from the header handle/bar.
///
/// The header offers either a close button ([onClose], for the wide modal) or
/// the two views to go to ([onOpenDescription] and [onOpenVertical]).
class StationCommentsSheet extends ConsumerStatefulWidget {
  const StationCommentsSheet({
    super.key,
    this.onClose,
    this.onOpenDescription,
    this.onOpenVertical,
    this.onHeaderDragStart,
    this.onHeaderDragUpdate,
    this.onHeaderDragEnd,
    this.onHeaderDragCancel,
  }) : assert(
         (onClose == null) ==
             (onOpenDescription != null && onOpenVertical != null),
       );

  final VoidCallback? onClose;
  final VoidCallback? onOpenDescription;
  final VoidCallback? onOpenVertical;
  final GestureDragStartCallback? onHeaderDragStart;
  final GestureDragUpdateCallback? onHeaderDragUpdate;
  final GestureDragEndCallback? onHeaderDragEnd;
  final VoidCallback? onHeaderDragCancel;

  @override
  ConsumerState<StationCommentsSheet> createState() =>
      _StationCommentsSheetState();
}

class _StationCommentsSheetState extends ConsumerState<StationCommentsSheet> {
  static const double _handleHeight = 4;

  final ScrollController _scrollController = ScrollController();
  String? _videoId;
  String? _lastMessageId;

  /// Snapshot shown while the reader is scrolled away from the newest message,
  /// so incoming messages and the retention cap never move what they read.
  List<StationLiveChatMessage>? _pausedMessages;
  bool _autoScrolling = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  bool _handleScroll(ScrollNotification notification) {
    if (_autoScrolling || notification is! ScrollUpdateNotification) {
      return false;
    }
    final atBottom = notification.metrics.extentAfter <= 48.0;
    if (atBottom && _pausedMessages != null) {
      _resumeFollowing();
    } else if (!atBottom && _pausedMessages == null) {
      final messages = ref.read(stationLiveChatControllerProvider).messages;
      setState(() => _pausedMessages = messages);
    }
    return false;
  }

  void _resumeFollowing() {
    setState(() => _pausedMessages = null);
    _followNewest();
  }

  void _followNewest() {
    _jumpToBottomAfterLayout(
      _scrollController,
      isActive: () => mounted && _pausedMessages == null,
      onJump: (jump) {
        _autoScrolling = true;
        jump();
        _autoScrolling = false;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(stationLiveChatControllerProvider);
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    final viewers = chatState.streamDetails?.viewerCountAt(
      ref.watch(stationClockProvider)(),
    );

    if (chatState.videoId != _videoId || chatState.messages.isEmpty) {
      _videoId = chatState.videoId;
      _pausedMessages = null;
    }
    final newestId = chatState.latestMessage?.id;
    if (newestId != _lastMessageId) {
      _lastMessageId = newestId;
      if (newestId != null && _pausedMessages == null) _followNewest();
    }

    return DecoratedBox(
      key: const Key('station_comments_sheet'),
      decoration: const BoxDecoration(
        color: StationLivePalette.surface,
        borderRadius: StationLivePalette.panelRadius,
      ),
      child: Column(
        children: [
          GestureDetector(
            key: const Key('station_comments_drag_header'),
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: widget.onHeaderDragStart,
            onVerticalDragUpdate: widget.onHeaderDragUpdate,
            onVerticalDragEnd: widget.onHeaderDragEnd,
            onVerticalDragCancel: widget.onHeaderDragCancel,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                16,
                StationPanelButton.topInset - _handleHeight,
                StationPanelButton.endInset,
                6,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: _handleHeight,
                    margin: const EdgeInsetsDirectional.only(end: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.24),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Row(
                    // Large text grows downwards and leaves the buttons alone.
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: kMinTapTarget,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                l10n.stationLiveChat,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18,
                                  height: 1.25,
                                  fontWeight: FontWeight.w700,
                                  color: StationLivePalette.primaryText,
                                ),
                              ),
                              if (viewers != null)
                                Text(
                                  l10n.stationViewerCount(viewers),
                                  key: const Key('station_chat_viewer_count'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.3,
                                    color: StationLivePalette.secondaryText,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (widget.onClose != null)
                        StationPanelButton(
                          key: const Key('station_comments_close_btn'),
                          icon: Icons.close_rounded,
                          label: l10n.commonClose,
                          onPressed: widget.onClose,
                        )
                      else ...[
                        StationPanelButton(
                          key: const Key('station_chat_description_btn'),
                          icon: Icons.notes_rounded,
                          label: l10n.stationDescriptionTitle,
                          onPressed: widget.onOpenDescription,
                        ),
                        StationPanelButton(
                          key: const Key('station_chat_vertical_btn'),
                          icon: Icons.stay_current_portrait_rounded,
                          label: l10n.stationLayoutVertical,
                          onPressed: widget.onOpenVertical,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          const Divider(
            height: 1,
            thickness: 1,
            color: StationLivePalette.divider,
          ),
          Expanded(child: _buildBody(context, chatState, surface)),
        ],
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

    final messages = _pausedMessages ?? chatState.messages;
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _handleScroll,
          child: ListView.builder(
            key: const Key('station_comments_list'),
            controller: _scrollController,
            padding: EdgeInsets.only(top: 8, bottom: bottomPad),
            itemCount: messages.length,
            itemBuilder: (context, index) =>
                StationLiveChatRow(message: messages[index]),
          ),
        ),
        if (_pausedMessages != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomPad,
            child: Center(
              child: IconButton(
                key: const Key('station_chat_jump_latest_btn'),
                tooltip: l10n.stationChatJumpToLatest,
                constraints: kMinTapTargetConstraints,
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  backgroundColor: StationLivePalette.primaryText,
                  elevation: 3,
                  shadowColor: Colors.black,
                ),
                onPressed: _resumeFollowing,
                icon: const Icon(
                  Icons.arrow_downward_rounded,
                  size: 22,
                  color: StationLivePalette.surface,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Jumps [controller] to its end once the pending layout is done. Lists build
/// lazily and only estimate their extent, so a jump that reveals a longer list
/// is repeated a few times.
void _jumpToBottomAfterLayout(
  ScrollController controller, {
  required bool Function() isActive,
  void Function(VoidCallback jump)? onJump,
  int attempts = 4,
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isActive() || !controller.hasClients) return;
    final position = controller.position;
    if (position.extentAfter <= 0.5) return;
    void jump() => position.jumpTo(position.maxScrollExtent);
    onJump == null ? jump() : onJump(jump);
    if (attempts > 1) {
      _jumpToBottomAfterLayout(
        controller,
        isActive: isActive,
        onJump: onJump,
        attempts: attempts - 1,
      );
    }
  });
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
  String? _lastMessageId;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final newestId = widget.messages.isEmpty ? null : widget.messages.last.id;
    if (newestId != _lastMessageId) {
      _lastMessageId = newestId;
      _jumpToBottomAfterLayout(_scrollController, isActive: () => mounted);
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
              stops: [0.0, 0.42, 1.0],
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            child: ListView.builder(
              controller: _scrollController,
              physics: const NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: 18, bottom: 2),
              itemCount: widget.messages.length,
              itemBuilder: (context, index) =>
                  StationLiveChatOverlayRow(message: widget.messages[index]),
            ),
          ),
        ),
      ),
    );
  }
}
