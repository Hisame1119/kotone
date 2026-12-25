/// Author role badge attached to a read-only live chat message.
enum StationLiveChatAuthorBadge { owner, moderator, verified, member }

/// Kind of a live chat message, mirroring its YouTube renderer.
enum StationLiveChatMessageKind { normal, paid, membership }

/// Single read-only message parsed from YouTube InnerTube `live_chat/get_live_chat`.
class StationLiveChatMessage {
  const StationLiveChatMessage({
    required this.id,
    required this.authorName,
    required this.text,
    this.authorPhotoUrl,
    this.timestampUsec,
    this.badges = const <StationLiveChatAuthorBadge>[],
    this.kind = StationLiveChatMessageKind.normal,
    this.purchaseAmountText,
    this.headerSubtext,
    this.headerBackgroundColorValue,
    this.headerTextColorValue,
    this.bodyBackgroundColorValue,
    this.bodyTextColorValue,
  });

  final String id;
  final String authorName;
  final String text; // May be empty for amount/subtext-only items.
  final String? authorPhotoUrl;
  final int? timestampUsec;
  final List<StationLiveChatAuthorBadge> badges;
  final StationLiveChatMessageKind kind;
  final String? purchaseAmountText, headerSubtext;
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
