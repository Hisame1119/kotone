import '../domain/station_live_chat_models.dart';

typedef _Kind = StationLiveChatMessageKind;

/// Pure JSON parser for YouTube InnerTube `next` and `live_chat/get_live_chat`
/// payloads used by read-only station live chat.
class StationLiveChatParser {
  const StationLiveChatParser._();

  /// Extracts the initial live chat continuation token from an InnerTube `next`
  /// response, or returns null when live chat is disabled/unavailable.
  static String? extractInitialContinuation(Map<String, dynamic> nextJson) {
    final contents = nextJson['contents'];
    if (contents is! Map) return null;
    final twoCol = contents['twoColumnWatchNextResults'];
    if (twoCol is! Map) return null;
    final conversationBar = twoCol['conversationBar'];
    if (conversationBar is! Map) return null;
    final renderer = conversationBar['liveChatRenderer'];
    if (renderer is! Map) return null;
    final continuations = renderer['continuations'];
    if (continuations is! List) return null;
    return _extractContinuationInfo(continuations).continuation;
  }

  /// Extracts the plain-text stream description from an InnerTube `next`
  /// response, returning null when absent or blank.
  ///
  /// Checks `videoSecondaryInfoRenderer` first (`attributedDescription.content`
  /// then legacy `description`), then falls back to `engagementPanels`'
  /// `structuredDescriptionContentRenderer`.
  static String? extractStreamDescription(Map<String, dynamic> nextJson) {
    final contents = nextJson['contents'];
    if (contents is Map) {
      final twoCol = contents['twoColumnWatchNextResults'];
      if (twoCol is Map) {
        final resultsOuter = twoCol['results'];
        final resultsInner = resultsOuter is Map
            ? resultsOuter['results']
            : null;
        final items = resultsInner is Map ? resultsInner['contents'] : null;
        if (items is List) {
          for (final item in items) {
            if (item is! Map) continue;
            final sec = item['videoSecondaryInfoRenderer'];
            if (sec is! Map) continue;
            final attributed = _extractAttributedContent(
              sec['attributedDescription'],
            );
            if (attributed != null) return attributed;
            final legacy = _extractText(sec['description']).trim();
            if (legacy.isNotEmpty) return legacy;
          }
        }
      }
    }

    final panels = nextJson['engagementPanels'];
    if (panels is List) {
      for (final panel in panels) {
        if (panel is! Map) continue;
        final sectionList = panel['engagementPanelSectionListRenderer'];
        if (sectionList is! Map) continue;
        final content = sectionList['content'];
        if (content is! Map) continue;
        final structured = content['structuredDescriptionContentRenderer'];
        if (structured is! Map) continue;
        final items = structured['items'];
        if (items is! List) continue;
        for (final item in items) {
          if (item is! Map) continue;
          final expandable = item['expandableVideoDescriptionBodyRenderer'];
          if (expandable is! Map) continue;
          final attributed = _extractAttributedContent(
            expandable['attributedDescriptionBodyText'],
          );
          if (attributed != null) return attributed;
          final legacy = _extractText(expandable['descriptionBodyText']).trim();
          if (legacy.isNotEmpty) return legacy;
        }
      }
    }

    return null;
  }

  static String? _extractAttributedContent(dynamic node) {
    if (node is! Map) return null;
    final content = node['content'];
    if (content is! String) return null;
    final trimmed = content.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Parses a `live_chat/get_live_chat` JSON response into messages and the
  /// next clamped polling continuation.
  static StationLiveChatPage parseLiveChatResponse(Map<String, dynamic> json) {
    final contContents = json['continuationContents'];
    if (contContents is! Map) {
      return const StationLiveChatPage.unavailable();
    }
    final liveChat = contContents['liveChatContinuation'];
    if (liveChat is! Map) {
      return const StationLiveChatPage.unavailable();
    }

    final messages = <StationLiveChatMessage>[];
    final actions = liveChat['actions'];
    if (actions is List) {
      for (final rawAction in actions) {
        if (rawAction is! Map) continue;
        final addAction = rawAction['addChatItemAction'];
        if (addAction is! Map) continue;
        final item = addAction['item'];
        if (item is! Map) continue;
        final parsed = _parseChatItem(item);
        if (parsed != null) {
          messages.add(parsed);
        }
      }
    }

    final continuations = liveChat['continuations'];
    final info = continuations is List
        ? _extractContinuationInfo(continuations)
        : (
            continuation: null,
            timeoutMs: StationLiveChatPage.defaultPollIntervalMs,
          );

    return StationLiveChatPage(
      messages: List<StationLiveChatMessage>.unmodifiable(messages),
      nextContinuation: info.continuation,
      pollIntervalMs: info.timeoutMs,
      unavailable: false,
    );
  }

  static ({String? continuation, int timeoutMs}) _extractContinuationInfo(
    List<dynamic> continuations,
  ) {
    const keys = [
      'invalidationContinuationData',
      'timedContinuationData',
      'reloadContinuationData',
      'liveChatReplayContinuationData',
    ];
    for (final entry in continuations) {
      if (entry is! Map) continue;
      for (final key in keys) {
        final data = entry[key];
        if (data is! Map) continue;
        final token = data['continuation'];
        if (token is String && token.trim().isNotEmpty) {
          final rawTimeout = data['timeoutMs'];
          final parsedTimeout = rawTimeout is num
              ? rawTimeout.round()
              : StationLiveChatPage.defaultPollIntervalMs;
          final clampedTimeout = parsedTimeout.clamp(
            StationLiveChatPage.minPollIntervalMs,
            StationLiveChatPage.maxPollIntervalMs,
          );
          return (continuation: token.trim(), timeoutMs: clampedTimeout);
        }
      }
    }
    return (
      continuation: null,
      timeoutMs: StationLiveChatPage.defaultPollIntervalMs,
    );
  }

  static StationLiveChatMessage? _parseChatItem(Map<dynamic, dynamic> item) {
    final textRenderer = item['liveChatTextMessageRenderer'];
    if (textRenderer is Map) {
      return _parseRenderer(textRenderer, kind: _Kind.normal);
    }
    final paidRenderer = item['liveChatPaidMessageRenderer'];
    if (paidRenderer is Map) {
      return _parseRenderer(paidRenderer, kind: _Kind.paid);
    }
    final memberRenderer = item['liveChatMembershipItemRenderer'];
    if (memberRenderer is Map) {
      return _parseRenderer(memberRenderer, kind: _Kind.membership);
    }
    return null;
  }

  static StationLiveChatMessage? _parseRenderer(
    Map<dynamic, dynamic> renderer, {
    required _Kind kind,
  }) {
    final idRaw = renderer['id'];
    final id = idRaw is String ? idRaw.trim() : '';
    if (id.isEmpty) return null;

    final authorName = _extractText(renderer['authorName']).trim();
    final text = _extractMessageRuns(renderer['message']).trim();
    // Only paid/membership renderers carry these fields; the UI picks by kind.
    final purchaseAmount = _extractText(renderer['purchaseAmountText']).trim();
    final headerSubtext = _extractMessageRuns(renderer['headerSubtext']).trim();
    if (text.isEmpty && purchaseAmount.isEmpty && headerSubtext.isEmpty) {
      return null;
    }

    final photoUrl = _extractBestThumbnailUrl(renderer['authorPhoto']);
    final timestampUsec = _parseTimestampUsec(renderer['timestampUsec']);
    final badges = _parseBadges(renderer['authorBadges']);
    final colors = kind == _Kind.normal ? const <dynamic, dynamic>{} : renderer;

    return StationLiveChatMessage(
      id: id,
      authorName: authorName.isEmpty ? 'YouTube' : authorName,
      text: text,
      authorPhotoUrl: photoUrl,
      timestampUsec: timestampUsec,
      badges: List<StationLiveChatAuthorBadge>.unmodifiable(badges),
      kind: kind,
      purchaseAmountText: purchaseAmount.isEmpty ? null : purchaseAmount,
      headerSubtext: headerSubtext.isEmpty ? null : headerSubtext,
      headerBackgroundColorValue: _parseColorValue(
        colors['headerBackgroundColor'],
      ),
      headerTextColorValue: _parseColorValue(colors['headerTextColor']),
      bodyBackgroundColorValue: _parseColorValue(colors['bodyBackgroundColor']),
      bodyTextColorValue: _parseColorValue(colors['bodyTextColor']),
    );
  }

  /// ARGB color, or null when absent/fully transparent (missing).
  static int? _parseColorValue(dynamic raw) {
    if (raw is! num) return null;
    final value = raw.toInt() & 0xFFFFFFFF;
    return (value >> 24) == 0 ? null : value;
  }

  static String _extractText(dynamic node) {
    if (node is! Map) return '';
    final simple = node['simpleText'];
    if (simple is String) return simple;
    final runs = node['runs'];
    if (runs is List) {
      final buffer = StringBuffer();
      for (final run in runs) {
        if (run is Map && run['text'] is String) {
          buffer.write(run['text'] as String);
        }
      }
      return buffer.toString();
    }
    return '';
  }

  static String _extractMessageRuns(dynamic messageNode) {
    if (messageNode is! Map) return '';
    final simple = messageNode['simpleText'];
    if (simple is String) return simple;
    final runs = messageNode['runs'];
    if (runs is! List) return '';
    final buffer = StringBuffer();
    for (final run in runs) {
      if (run is! Map) continue;
      final text = run['text'];
      if (text is String) {
        buffer.write(text);
        continue;
      }
      final emoji = run['emoji'];
      if (emoji is Map) {
        final isCustom = emoji['isCustomEmoji'] == true;
        final shortcuts = emoji['shortcuts'];
        if (isCustom && shortcuts is List && shortcuts.isNotEmpty) {
          final first = shortcuts.first;
          if (first is String && first.isNotEmpty) {
            buffer.write(first);
            continue;
          }
        }
        final emojiId = emoji['emojiId'];
        if (emojiId is String && emojiId.isNotEmpty) {
          buffer.write(emojiId);
          continue;
        }
        if (shortcuts is List && shortcuts.isNotEmpty) {
          final first = shortcuts.first;
          if (first is String && first.isNotEmpty) {
            buffer.write(first);
          }
        }
      }
    }
    return buffer.toString();
  }

  static String? _extractBestThumbnailUrl(dynamic photoNode) {
    if (photoNode is! Map) return null;
    final thumbs = photoNode['thumbnails'];
    if (thumbs is! List || thumbs.isEmpty) return null;
    for (var i = thumbs.length - 1; i >= 0; i--) {
      final item = thumbs[i];
      if (item is Map) {
        final url = item['url'];
        if (url is String && url.trim().isNotEmpty) {
          return url.trim();
        }
      }
    }
    return null;
  }

  static int? _parseTimestampUsec(dynamic raw) {
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static List<StationLiveChatAuthorBadge> _parseBadges(dynamic rawBadges) {
    if (rawBadges is! List) return const <StationLiveChatAuthorBadge>[];
    final result = <StationLiveChatAuthorBadge>[];
    for (final entry in rawBadges) {
      if (entry is! Map) continue;
      final renderer = entry['liveChatAuthorBadgeRenderer'];
      if (renderer is! Map) continue;
      final icon = renderer['icon'];
      final iconType = icon is Map ? icon['iconType'] as String? : null;
      if (iconType == 'OWNER') {
        result.add(StationLiveChatAuthorBadge.owner);
      } else if (iconType == 'MODERATOR') {
        result.add(StationLiveChatAuthorBadge.moderator);
      } else if (iconType == 'VERIFIED') {
        result.add(StationLiveChatAuthorBadge.verified);
      } else if (renderer['customThumbnail'] is Map) {
        result.add(StationLiveChatAuthorBadge.member);
      }
    }
    return result;
  }
}
