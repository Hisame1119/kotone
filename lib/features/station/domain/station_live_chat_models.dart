import 'package:flutter/foundation.dart';

/// Author role badge attached to a read-only live chat message.
enum StationLiveChatAuthorBadge { owner, moderator, verified, member }

/// Kind of a live chat message, mirroring its YouTube renderer.
enum StationLiveChatMessageKind { normal, paid, membership, sticker }

/// Structured run inside a live chat message body (plain text or custom emoji).
@immutable
class StationLiveChatRun {
  const StationLiveChatRun({required this.text, this.imageUrl});

  /// Plain text content, or shortcode/ID fallback text when [imageUrl] is set.
  final String text;

  /// Validated HTTPS thumbnail URL for a custom emoji, or null for plain text.
  final String? imageUrl;

  bool get isEmojiImage => imageUrl != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StationLiveChatRun &&
          other.text == text &&
          other.imageUrl == imageUrl;

  @override
  int get hashCode => Object.hash(text, imageUrl);
}

/// Single read-only message parsed from YouTube InnerTube `live_chat/get_live_chat`.
class StationLiveChatMessage {
  const StationLiveChatMessage({
    required this.id,
    required this.authorName,
    required this.text,
    this.runs = const <StationLiveChatRun>[],
    this.authorPhotoUrl,
    this.timestampUsec,
    this.badges = const <StationLiveChatAuthorBadge>[],
    this.memberBadgeImageUrl,
    this.kind = StationLiveChatMessageKind.normal,
    this.purchaseAmountText,
    this.headerSubtext,
    this.stickerImageUrl,
    this.stickerLabel,
    this.headerBackgroundColorValue,
    this.headerTextColorValue,
    this.bodyBackgroundColorValue,
    this.bodyTextColorValue,
  });

  final String id;
  final String authorName;

  /// Flattened body text (for stickers, mirrors [stickerLabel] or empty).
  final String text;

  /// Structured runs preserving custom emoji image URLs and text fallbacks.
  /// When empty, renderers fall back to [text].
  final List<StationLiveChatRun> runs;
  final String? authorPhotoUrl;
  final int? timestampUsec;
  final List<StationLiveChatAuthorBadge> badges;

  /// Validated HTTPS image of the channel's own member badge, or null.
  final String? memberBadgeImageUrl;
  final StationLiveChatMessageKind kind;
  final String? purchaseAmountText, headerSubtext;

  /// Validated HTTPS sticker thumbnail URL for [StationLiveChatMessageKind.sticker].
  final String? stickerImageUrl;

  /// Accessibility/fallback label for [StationLiveChatMessageKind.sticker].
  final String? stickerLabel;

  // ARGB card colors from YouTube; background/text adopted as pairs.
  final int? headerBackgroundColorValue, headerTextColorValue;
  final int? bodyBackgroundColorValue, bodyTextColorValue;
  bool get isHighlighted => kind != StationLiveChatMessageKind.normal;
}

/// Broadcast details read from the signed-out InnerTube `next` response that
/// live chat and the description panel already request.
@immutable
class StationStreamDetails {
  const StationStreamDetails({
    this.description,
    this.viewerCount,
    this.channelAvatarUrl,
    this.fetchedAt,
  });

  /// How long a concurrent viewer count stays presentable. Polling never
  /// refreshes it, so older snapshots are hidden instead of shown as current.
  static const Duration viewerCountTtl = Duration(minutes: 10);

  /// Plain-text stream description, or null when absent.
  final String? description;

  /// Concurrent viewers at [fetchedAt], or null when unknown.
  final int? viewerCount;

  /// Validated HTTPS channel avatar URL, or null.
  final String? channelAvatarUrl;

  /// When the `next` response was received (stamped by the controllers).
  final DateTime? fetchedAt;

  StationStreamDetails fetchedNow(DateTime now) => StationStreamDetails(
    description: description,
    viewerCount: viewerCount,
    channelAvatarUrl: channelAvatarUrl,
    fetchedAt: now,
  );

  /// [viewerCount] when it is still recent at [now], otherwise null.
  int? viewerCountAt(DateTime now) {
    final fetched = fetchedAt;
    if (fetched == null || now.difference(fetched) > viewerCountTtl) {
      return null;
    }
    return viewerCount;
  }
}

/// One page returned from initial live chat resolution or continuation polling.
class StationLiveChatPage {
  const StationLiveChatPage({
    this.messages = const <StationLiveChatMessage>[],
    this.nextContinuation,
    this.pollIntervalMs = defaultPollIntervalMs,
    this.unavailable = false,
    this.streamDetails,
  });

  const StationLiveChatPage.unavailable({this.streamDetails})
    : messages = const <StationLiveChatMessage>[],
      nextContinuation = null,
      pollIntervalMs = defaultPollIntervalMs,
      unavailable = true;

  static const int minPollIntervalMs = 2000;
  static const int defaultPollIntervalMs = 5000;
  static const int maxPollIntervalMs = 15000;

  final List<StationLiveChatMessage> messages;
  final String? nextContinuation;
  final int pollIntervalMs;
  final bool unavailable;

  /// Details from the initial `next` response, or null when this page did not
  /// include one (continuation polling).
  final StationStreamDetails? streamDetails;

  StationLiveChatPage withStreamDetails(StationStreamDetails details) =>
      StationLiveChatPage(
        messages: messages,
        nextContinuation: nextContinuation,
        pollIntervalMs: pollIntervalMs,
        unavailable: unavailable,
        streamDetails: details,
      );
}
