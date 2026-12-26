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

/// One page returned from initial live chat resolution or continuation polling.
class StationLiveChatPage {
  const StationLiveChatPage({
    this.messages = const <StationLiveChatMessage>[],
    this.nextContinuation,
    this.pollIntervalMs = defaultPollIntervalMs,
    this.unavailable = false,
    this.streamDescription,
    this.hasStreamDescription = false,
  });

  const StationLiveChatPage.unavailable({
    this.streamDescription,
    this.hasStreamDescription = false,
  }) : messages = const <StationLiveChatMessage>[],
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

  /// Plain-text stream description extracted from the initial InnerTube `next`
  /// response when available.
  final String? streamDescription;

  /// Whether [streamDescription] was inspected on the `next` payload (distinguishes
  /// "not fetched yet" from "fetched and empty").
  final bool hasStreamDescription;

  StationLiveChatPage copyWith({
    List<StationLiveChatMessage>? messages,
    String? nextContinuation,
    bool clearNextContinuation = false,
    int? pollIntervalMs,
    bool? unavailable,
    String? streamDescription,
    bool clearStreamDescription = false,
    bool? hasStreamDescription,
  }) {
    return StationLiveChatPage(
      messages: messages ?? this.messages,
      nextContinuation: clearNextContinuation
          ? null
          : (nextContinuation ?? this.nextContinuation),
      pollIntervalMs: pollIntervalMs ?? this.pollIntervalMs,
      unavailable: unavailable ?? this.unavailable,
      streamDescription: clearStreamDescription
          ? null
          : (streamDescription ?? this.streamDescription),
      hasStreamDescription: hasStreamDescription ?? this.hasStreamDescription,
    );
  }
}
