// Pure helpers for classifying, parsing, and sanitizing YouTube Music
// subtitle metadata tokens (like counts, view counts, release years) so
// non-album metadata never leaks into `YtmTrack.album`.

const Set<String> ytmMediaTypeTokens = {
  '曲',
  '動画',
  'ビデオ',
  'アルバム',
  'プレイリスト',
  'シングル',
  'ポッドキャスト',
  'エピソード',
  'ep',
  'song',
  'video',
  'album',
  'playlist',
  'single',
  'podcast',
  'episode',
};

final RegExp _subtitleSplitPattern = RegExp(r'\s*[•·・|]\s*');
final RegExp _edgePunctuationPattern = RegExp(r'^[\s、,・･•·|]+|[\s、,・･•·|]+$');
final RegExp _punctuationOnlyPattern = RegExp(r'^[\s、,&・･•·|/\-]+$');
final RegExp _durationPattern = RegExp(r'^(\d+:)?(\d{1,2}):(\d{2})$');

// Japanese like-count tokens observed in live InnerTube responses (hl: ja),
// e.g. "高評価 514万 件", "高評価 2.1万 件", "高評価 2648 件", "高評価 0 件",
// plus non-numeric placeholders such as "高評価 多数" and reversed forms.
final RegExp _jaLikePrefixTokenPattern = RegExp(
  r'^(?:高評価|いいね数?)(?:[\s:：]+\S.*|[\s:：]*\d[\d,]*(?:\.\d+)?\s*[万億千]?\s*件?)$',
);
final RegExp _jaLikeSuffixTokenPattern = RegExp(
  r'^\d[\d,]*(?:\.\d+)?\s*[万億千]?\s*(?:件の)?(?:高評価|いいね)$',
);

// English like-count tokens observed in live InnerTube responses (hl: en),
// e.g. "5.1M likes", "336K likes", "21K likes", "1 like", "2,648 likes",
// plus unparseable placeholder forms. Does NOT match album titles like
// "Like a Virgin" or "Feels Like Home".
final RegExp _enLikeNumericTokenPattern = RegExp(
  r'^\d[\d,]*(?:\.\d+)?\s*[KMBT]?\s*likes?$',
  caseSensitive: false,
);
final RegExp _enLikePlaceholderTokenPattern = RegExp(
  r'^(?:--|—|n/a|\?+)\s*likes?$',
  caseSensitive: false,
);

// Numeric extraction inside a confirmed like-count token.
final RegExp _jaLikeNumberPattern = RegExp(r'(\d[\d,]*(?:\.\d+)?)\s*([千万億])?');
final RegExp _enLikeNumberPattern = RegExp(
  r'(\d[\d,]*(?:\.\d+)?)\s*([KMBT])?\s*likes?$',
  caseSensitive: false,
);

final RegExp _jaYearTokenPattern = RegExp(r'^\d{4}年$');
final RegExp _bareYearTokenPattern = RegExp(r'^(?:19|20)\d{2}$');

/// Returns true if [token] looks like a view/play/subscriber count metadata
/// segment (e.g. "7億回視聴", "再生回数 11億 回", "33M views").
bool ytmLooksLikeViewCountToken(String token) {
  final lower = token.trim().toLowerCase();
  return lower.contains('再生') ||
      lower.contains('視聴') ||
      lower.contains('view') ||
      lower.contains('plays') ||
      lower.contains('subscribers');
}

/// Returns true if [token] looks like a like-count metadata segment
/// (e.g. "高評価 514万 件", "高評価 2648 件", "5.1M likes", "1 like").
bool ytmLooksLikeLikeCountToken(String token) {
  final trimmed = token.trim();
  if (trimmed.isEmpty) return false;
  return _jaLikePrefixTokenPattern.hasMatch(trimmed) ||
      _jaLikeSuffixTokenPattern.hasMatch(trimmed) ||
      _enLikeNumericTokenPattern.hasMatch(trimmed) ||
      _enLikePlaceholderTokenPattern.hasMatch(trimmed);
}

/// Parses a like-count metadata token into a non-negative integer, or returns
/// `null` if [token] is not a like-count token or cannot be turned into a
/// number (e.g. "高評価 多数").
int? ytmParseLikeCountToken(String token) {
  final trimmed = token.trim();
  if (!ytmLooksLikeLikeCountToken(trimmed)) return null;

  final enMatch = _enLikeNumberPattern.firstMatch(trimmed);
  if (enMatch != null) {
    final rawNum = enMatch.group(1)!.replaceAll(',', '');
    final value = double.tryParse(rawNum);
    if (value == null || !value.isFinite || value < 0) return null;
    final multiplier = switch (enMatch.group(2)?.toUpperCase()) {
      'K' => 1000.0,
      'M' => 1000000.0,
      'B' => 1000000000.0,
      'T' => 1000000000000.0,
      _ => 1.0,
    };
    return (value * multiplier).round();
  }

  final jaMatch = _jaLikeNumberPattern.firstMatch(trimmed);
  if (jaMatch != null) {
    final rawNum = jaMatch.group(1)!.replaceAll(',', '');
    final value = double.tryParse(rawNum);
    if (value == null || !value.isFinite || value < 0) return null;
    final multiplier = switch (jaMatch.group(2)) {
      '千' => 1000.0,
      '万' => 10000.0,
      '億' => 100000000.0,
      _ => 1.0,
    };
    return (value * multiplier).round();
  }

  return null;
}

/// Returns true if [token] is a Japanese 4-digit release year ("2023年").
bool ytmLooksLikeJapaneseYearToken(String token) =>
    _jaYearTokenPattern.hasMatch(token.trim());

/// Returns true if [token] is a bare 4-digit year ("1900".."2099").
bool ytmLooksLikeBareYearToken(String token) =>
    _bareYearTokenPattern.hasMatch(token.trim());

/// Splits a raw InnerTube subtitle into cleaned non-empty tokens.
List<String> ytmSplitSubtitleTokens(String subtitle) {
  final tokens = <String>[];
  for (final part in subtitle.split(_subtitleSplitPattern)) {
    final trimmed = part.trim().replaceAll(_edgePunctuationPattern, '');
    if (trimmed.isEmpty || _punctuationOnlyPattern.hasMatch(trimmed)) {
      continue;
    }
    tokens.add(trimmed);
  }
  return tokens;
}

/// Removes like-count tokens from a raw subtitle fallback string so a like
/// count never leaks into UI subtitles even when `artist` and `album` are empty.
String ytmStripLikeCountFromSubtitle(String subtitle) {
  final trimmed = subtitle.trim();
  if (trimmed.isEmpty) return '';
  final tokens = ytmSplitSubtitleTokens(trimmed);
  if (tokens.isEmpty) return '';
  final kept = [
    for (final token in tokens)
      if (!ytmLooksLikeLikeCountToken(token)) token,
  ];
  return kept.join(' • ');
}

/// Sanitizes a persisted `album` value on load (from downloads, feed cache,
/// recent history, etc.), removing contaminated like-count, view-count, and
/// release-year values while preserving genuinely numeric album names such as
/// "1989", "21", "25", and "365".
String? ytmSanitizePersistedAlbum(
  String? rawAlbum, {
  String? albumBrowseId,
  bool albumVerified = false,
  bool isVideo = false,
  String? subtitle,
}) {
  final album = rawAlbum?.trim();
  if (album == null || album.isEmpty) return null;

  // Unambiguous non-album contamination is always dropped regardless of
  // albumBrowseId or albumVerified.
  if (ytmLooksLikeLikeCountToken(album) ||
      ytmLooksLikeViewCountToken(album) ||
      ytmLooksLikeJapaneseYearToken(album)) {
    return null;
  }

  // Bare 4-digit numbers in year range (1900..2099): distinguish genuine
  // numeric albums (e.g. "1989") from contaminated release years (e.g. "2024").
  if (ytmLooksLikeBareYearToken(album)) {
    if (albumVerified) return album;
    if (isVideo) return null;

    final hasBrowseId =
        albumBrowseId != null && albumBrowseId.trim().isNotEmpty;
    final sub = subtitle?.trim() ?? '';
    if (sub.isNotEmpty) {
      final tokens = ytmSplitSubtitleTokens(sub);
      // Video / view-count / like-count cues in subtitle mean this track came
      // from a video subtitle with no album.
      for (final token in tokens) {
        final lower = token.toLowerCase();
        if (lower == '動画' ||
            lower == 'ビデオ' ||
            lower == 'video' ||
            ytmLooksLikeViewCountToken(token) ||
            ytmLooksLikeLikeCountToken(token)) {
          return null;
        }
      }

      // Check whether the bare year appears only as a trailing metadata token
      // (with no following duration or release-year token), e.g. "Artist • 2024".
      final nonMedia = [
        for (final token in tokens)
          if (!ytmMediaTypeTokens.contains(token.toLowerCase())) token,
      ];
      final matchIdx = nonMedia.indexOf(album);
      if (matchIdx >= 0) {
        final hasFollowingYearOrDuration = nonMedia
            .skip(matchIdx + 1)
            .any(
              (t) =>
                  _durationPattern.hasMatch(t) ||
                  ytmLooksLikeJapaneseYearToken(t) ||
                  ytmLooksLikeBareYearToken(t),
            );
        if (hasFollowingYearOrDuration) {
          // e.g. "Taylor Swift • 1989 • 2014年" or "Taylor Swift • 1989 • 3:32"
          return album;
        }
        if (matchIdx == nonMedia.length - 1) {
          // Trailing bare 4-digit year with no subsequent duration/year.
          return null;
        }
      }
    }

    // Legacy record with no link and no subtitle proof of album status.
    if (!hasBrowseId) return null;
  }

  // All other names (including non-year numeric albums like "21", "19", "365")
  // survive sanitization.
  return album;
}
