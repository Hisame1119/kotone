import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'lyrics_models.dart';

/// Category of a locally hidden lyrics entry.
enum HiddenLyricsKind {
  /// A specific Unison submission identified by videoId + submission ID.
  unisonSubmission('unison'),

  /// A non-Unison lyrics document identified by trackKey + provider + content hash.
  providerContent('provider');

  const HiddenLyricsKind(this.storageValue);

  final String storageValue;

  static HiddenLyricsKind? tryParse(String? raw) {
    if (raw == null) return null;
    for (final value in values) {
      if (value.storageValue == raw) return value;
    }
    return null;
  }
}

/// Normalizes a track key consistently with [LyricsQuery.storageKey].
String hiddenLyricsTrackKey(
  String videoId, {
  String artist = '',
  String title = '',
}) {
  final trimmedId = videoId.trim();
  if (trimmedId.isNotEmpty) {
    return trimmedId;
  }
  return '${artist.trim().toLowerCase()}::${title.trim().toLowerCase()}';
}

/// Computes a deterministic SHA-256 content hash for a [LyricsDocument].
///
/// Only [LyricsDocument.syncLevel] and the normalized original line texts
/// ([LyricsLine.text]) are included so the hash stays identical before and
/// after embedded translation resolution or automatic transliteration.
String computeLyricsContentHash(LyricsDocument document) {
  final normalizedLines = <String>[];
  for (final line in document.lines) {
    final normalized = line.text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .join('\n');
    if (normalized.isNotEmpty) {
      normalizedLines.add(normalized);
    }
  }
  final payload = '${document.syncLevel.name}\n${normalizedLines.join('\n')}';
  return sha256.convert(utf8.encode(payload)).toString();
}

/// Persistent record of a lyrics submission/document hidden by the user.
class HiddenLyricsEntry {
  const HiddenLyricsEntry({
    required this.kind,
    required this.videoId,
    required this.provider,
    required this.trackTitle,
    required this.trackArtist,
    required this.hiddenAt,
    this.unisonLyricsId,
    this.contentHash,
    this.submitterDisplayName,
  });

  final HiddenLyricsKind kind;

  /// Normalized track key (usually videoId, matching [LyricsQuery.storageKey]).
  final String videoId;
  final LyricsProviderType provider;
  final int? unisonLyricsId;
  final String? contentHash;
  final String trackTitle;
  final String trackArtist;
  final String? submitterDisplayName;
  final DateTime hiddenAt;

  /// Unique deduplication key for this hidden rule.
  String get entryKey {
    switch (kind) {
      case HiddenLyricsKind.unisonSubmission:
        return 'unison::$videoId::${unisonLyricsId ?? ''}';
      case HiddenLyricsKind.providerContent:
        return 'provider::$videoId::${provider.name}::${contentHash ?? ''}';
    }
  }

  /// Whether this entry hides [document].
  bool matchesDocument(LyricsDocument document) {
    if (document.syncLevel == LyricsSyncLevel.none ||
        document.lines.isEmpty ||
        document.source == LyricsProviderType.sample) {
      return false;
    }
    final docTrackKey = hiddenLyricsTrackKey(
      document.videoId,
      artist: document.artist,
      title: document.title,
    );
    if (docTrackKey != videoId) {
      return false;
    }
    switch (kind) {
      case HiddenLyricsKind.unisonSubmission:
        if (document.source != LyricsProviderType.unison) return false;
        final id = document.attribution?.unisonLyricsId;
        return id != null && id == unisonLyricsId;
      case HiddenLyricsKind.providerContent:
        if (document.source != provider) return false;
        final hash = contentHash;
        if (hash == null || hash.isEmpty) return false;
        return computeLyricsContentHash(document) == hash;
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'kind': kind.storageValue,
      'videoId': videoId,
      'provider': provider.name,
      if (unisonLyricsId != null) 'unisonLyricsId': unisonLyricsId,
      if (contentHash != null) 'contentHash': contentHash,
      'trackTitle': trackTitle,
      'trackArtist': trackArtist,
      if (submitterDisplayName != null && submitterDisplayName!.isNotEmpty)
        'submitterDisplayName': submitterDisplayName,
      'hiddenAt': hiddenAt.toUtc().toIso8601String(),
    };
  }

  static HiddenLyricsEntry? tryFromJson(Map<String, dynamic> json) {
    final kind = HiddenLyricsKind.tryParse(json['kind'] as String?);
    final videoId = (json['videoId'] as String?)?.trim() ?? '';
    final rawProvider = json['provider'] as String?;
    if (kind == null || videoId.isEmpty || rawProvider == null) {
      return null;
    }
    LyricsProviderType? provider;
    for (final p in LyricsProviderType.values) {
      if (p.name == rawProvider) {
        provider = p;
        break;
      }
    }
    if (provider == null) {
      return null;
    }

    final unisonId = (json['unisonLyricsId'] as num?)?.toInt();
    final contentHash = (json['contentHash'] as String?)?.trim();
    if (kind == HiddenLyricsKind.unisonSubmission &&
        (unisonId == null || unisonId <= 0)) {
      return null;
    }
    if (kind == HiddenLyricsKind.providerContent &&
        (contentHash == null || contentHash.isEmpty)) {
      return null;
    }

    final rawHiddenAt = json['hiddenAt'] as String?;
    final hiddenAt =
        DateTime.tryParse(rawHiddenAt ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rawSubmitter = (json['submitterDisplayName'] as String?)?.trim();

    return HiddenLyricsEntry(
      kind: kind,
      videoId: videoId,
      provider: provider,
      unisonLyricsId: kind == HiddenLyricsKind.unisonSubmission
          ? unisonId
          : null,
      contentHash: kind == HiddenLyricsKind.providerContent
          ? contentHash
          : null,
      trackTitle: (json['trackTitle'] as String?)?.trim() ?? '',
      trackArtist: (json['trackArtist'] as String?)?.trim() ?? '',
      submitterDisplayName: (rawSubmitter != null && rawSubmitter.isNotEmpty)
          ? rawSubmitter
          : null,
      hiddenAt: hiddenAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HiddenLyricsEntry &&
          runtimeType == other.runtimeType &&
          entryKey == other.entryKey;

  @override
  int get hashCode => entryKey.hashCode;
}
