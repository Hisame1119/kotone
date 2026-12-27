import '../domain/station_live_chat_models.dart';
import 'live_chat_image_cache.dart';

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

  /// Extracts everything the station screens show from an InnerTube `next`
  /// response. Every field is optional and null when absent or invalid.
  static StationStreamDetails extractStreamDetails(
    Map<String, dynamic> nextJson,
  ) {
    int? viewerCount;
    String? avatarUrl;
    for (final item in _watchNextItems(nextJson)) {
      if (item is! Map) continue;
      viewerCount ??= _extractViewerCount(item['videoPrimaryInfoRenderer']);
      final secondary = item['videoSecondaryInfoRenderer'];
      final owner = secondary is Map ? secondary['owner'] : null;
      final renderer = owner is Map ? owner['videoOwnerRenderer'] : null;
      if (renderer is Map) {
        avatarUrl ??= _extractBestValidatedThumbnailUrl(renderer['thumbnail']);
      }
    }
    return StationStreamDetails(
      description: extractStreamDescription(nextJson),
      viewerCount: viewerCount,
      channelAvatarUrl: avatarUrl,
    );
  }

  /// Concurrent viewers from the numeric `originalViewCount` of a live
  /// broadcast. Localized display text is never parsed.
  static int? _extractViewerCount(dynamic primary) {
    final outer = primary is Map ? primary['viewCount'] : null;
    final renderer = outer is Map ? outer['videoViewCountRenderer'] : null;
    if (renderer is! Map || renderer['isLive'] != true) return null;
    final raw = renderer['originalViewCount'];
    final count = raw is int
        ? raw
        : raw is String
        ? int.tryParse(raw.trim())
        : null;
    return count != null && count > 0 ? count : null;
  }

  static List<dynamic> _watchNextItems(Map<String, dynamic> nextJson) {
    dynamic node = nextJson['contents'];
    for (final key in const [
      'twoColumnWatchNextResults',
      'results',
      'results',
      'contents',
    ]) {
      node = node is Map ? node[key] : null;
    }
    return node is List ? node : const <dynamic>[];
  }

  /// Extracts the plain-text stream description from an InnerTube `next`
  /// response, returning null when absent or blank.
  ///
  /// Checks `videoSecondaryInfoRenderer` first (`attributedDescription.content`
  /// then legacy `description`), then falls back to `engagementPanels`'
  /// `structuredDescriptionContentRenderer`.
  static String? extractStreamDescription(Map<String, dynamic> nextJson) {
    for (final item in _watchNextItems(nextJson)) {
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
    final stickerRenderer = item['liveChatPaidStickerRenderer'];
    if (stickerRenderer is Map) {
      return _parseStickerRenderer(stickerRenderer);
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
    final runs = _extractMessageRuns(renderer['message']);
    final text = _flattenRuns(runs);
    // Only paid/membership renderers carry these fields; the UI picks by kind.
    final purchaseAmount = _extractText(renderer['purchaseAmountText']).trim();
    final headerSubtext = _flattenRuns(
      _extractMessageRuns(renderer['headerSubtext']),
    );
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
      runs: List<StationLiveChatRun>.unmodifiable(runs),
      authorPhotoUrl: photoUrl,
      timestampUsec: timestampUsec,
      badges: List<StationLiveChatAuthorBadge>.unmodifiable(badges),
      memberBadgeImageUrl: _extractMemberBadgeUrl(renderer['authorBadges']),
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

  static StationLiveChatMessage? _parseStickerRenderer(
    Map<dynamic, dynamic> renderer,
  ) {
    final idRaw = renderer['id'];
    final id = idRaw is String ? idRaw.trim() : '';
    if (id.isEmpty) return null;

    final authorName = _extractText(renderer['authorName']).trim();
    final purchaseAmount = _extractText(renderer['purchaseAmountText']).trim();
    final stickerNode = renderer['sticker'];
    final stickerImageUrl = _extractBestValidatedThumbnailUrl(stickerNode);
    final stickerLabel = _extractAccessibilityLabel(stickerNode);
    if (stickerImageUrl == null &&
        stickerLabel == null &&
        purchaseAmount.isEmpty) {
      return null;
    }

    final photoUrl = _extractBestThumbnailUrl(renderer['authorPhoto']);
    final timestampUsec = _parseTimestampUsec(renderer['timestampUsec']);
    final badges = _parseBadges(renderer['authorBadges']);

    return StationLiveChatMessage(
      id: id,
      authorName: authorName.isEmpty ? 'YouTube' : authorName,
      text: stickerLabel ?? '',
      runs: const <StationLiveChatRun>[],
      authorPhotoUrl: photoUrl,
      timestampUsec: timestampUsec,
      badges: List<StationLiveChatAuthorBadge>.unmodifiable(badges),
      memberBadgeImageUrl: _extractMemberBadgeUrl(renderer['authorBadges']),
      kind: _Kind.sticker,
      purchaseAmountText: purchaseAmount.isEmpty ? null : purchaseAmount,
      stickerImageUrl: stickerImageUrl,
      stickerLabel: stickerLabel,
      headerBackgroundColorValue: _parseColorValue(
        renderer['moneyChipBackgroundColor'],
      ),
      headerTextColorValue: _parseColorValue(renderer['moneyChipTextColor']),
      bodyBackgroundColorValue: _parseColorValue(renderer['backgroundColor']),
      bodyTextColorValue: _parseColorValue(renderer['authorNameTextColor']),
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

  static String _flattenRuns(List<StationLiveChatRun> runs) {
    if (runs.isEmpty) return '';
    final buffer = StringBuffer();
    for (final run in runs) {
      buffer.write(run.text);
    }
    return buffer.toString();
  }

  /// Parses structured message runs, merging adjacent plain-text runs and
  /// trimming leading/trailing whitespace across the whole sequence.
  static List<StationLiveChatRun> _extractMessageRuns(dynamic messageNode) {
    if (messageNode is! Map) return const <StationLiveChatRun>[];
    final simple = messageNode['simpleText'];
    if (simple is String) {
      final trimmed = simple.trim();
      return trimmed.isEmpty
          ? const <StationLiveChatRun>[]
          : <StationLiveChatRun>[StationLiveChatRun(text: trimmed)];
    }
    final rawRuns = messageNode['runs'];
    if (rawRuns is! List) return const <StationLiveChatRun>[];

    final result = <StationLiveChatRun>[];
    final textBuffer = StringBuffer();

    void flushText() {
      if (textBuffer.isEmpty) return;
      result.add(StationLiveChatRun(text: textBuffer.toString()));
      textBuffer.clear();
    }

    for (final run in rawRuns) {
      if (run is! Map) continue;
      final text = run['text'];
      if (text is String) {
        textBuffer.write(text);
        continue;
      }
      final emoji = run['emoji'];
      if (emoji is Map) {
        final isCustom = emoji['isCustomEmoji'] == true;
        final fallback = _extractEmojiFallbackText(emoji, isCustom: isCustom);
        if (fallback == null) continue;
        if (isCustom) {
          final imageUrl = _extractBestValidatedThumbnailUrl(emoji['image']);
          if (imageUrl != null) {
            flushText();
            result.add(StationLiveChatRun(text: fallback, imageUrl: imageUrl));
            continue;
          }
        }
        textBuffer.write(fallback);
      }
    }
    flushText();

    // Trim leading whitespace from leading text runs.
    while (result.isNotEmpty && !result.first.isEmojiImage) {
      final trimmed = result.first.text.trimLeft();
      if (trimmed.isEmpty) {
        result.removeAt(0);
      } else {
        if (trimmed != result.first.text) {
          result[0] = StationLiveChatRun(text: trimmed);
        }
        break;
      }
    }
    // Trim trailing whitespace from trailing text runs.
    while (result.isNotEmpty && !result.last.isEmojiImage) {
      final trimmed = result.last.text.trimRight();
      if (trimmed.isEmpty) {
        result.removeLast();
      } else {
        if (trimmed != result.last.text) {
          result[result.length - 1] = StationLiveChatRun(text: trimmed);
        }
        break;
      }
    }

    return result;
  }

  static String? _extractEmojiFallbackText(
    Map<dynamic, dynamic> emoji, {
    required bool isCustom,
  }) {
    final shortcuts = emoji['shortcuts'];
    if (isCustom && shortcuts is List && shortcuts.isNotEmpty) {
      final first = shortcuts.first;
      if (first is String && first.isNotEmpty) {
        return first;
      }
    }
    final emojiId = emoji['emojiId'];
    if (emojiId is String && emojiId.isNotEmpty) {
      return emojiId;
    }
    if (shortcuts is List && shortcuts.isNotEmpty) {
      final first = shortcuts.first;
      if (first is String && first.isNotEmpty) {
        return first;
      }
    }
    return null;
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

  static String? _extractBestValidatedThumbnailUrl(dynamic node) {
    if (node is! Map) return null;
    final thumbs = node['thumbnails'];
    if (thumbs is! List || thumbs.isEmpty) return null;
    for (var i = thumbs.length - 1; i >= 0; i--) {
      final item = thumbs[i];
      if (item is Map) {
        final rawUrl = item['url'];
        if (rawUrl is String) {
          final normalized = LiveChatImageUrl.normalize(rawUrl);
          if (normalized != null) return normalized;
        }
      }
    }
    return null;
  }

  static String? _extractAccessibilityLabel(dynamic node) {
    if (node is! Map) return null;
    final accessibility = node['accessibility'];
    if (accessibility is! Map) return null;
    final data = accessibility['accessibilityData'];
    if (data is! Map) return null;
    final label = data['label'];
    if (label is! String) return null;
    final trimmed = label.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int? _parseTimestampUsec(dynamic raw) {
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static String? _extractMemberBadgeUrl(dynamic rawBadges) {
    if (rawBadges is! List) return null;
    for (final entry in rawBadges) {
      final renderer = entry is Map
          ? entry['liveChatAuthorBadgeRenderer']
          : null;
      if (renderer is! Map) continue;
      final url = _extractBestValidatedThumbnailUrl(
        renderer['customThumbnail'],
      );
      if (url != null) return url;
    }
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
