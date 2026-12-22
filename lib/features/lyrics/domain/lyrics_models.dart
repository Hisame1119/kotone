/// 言語コードを比較・格納用に小文字ハイフン区切りへ正規化する。
String normalizeLyricsLangCode(String? raw) {
  if (raw == null) return '';
  return raw.trim().toLowerCase().replaceAll('_', '-');
}

String _canonicalLangAlias(String normalized) {
  switch (normalized) {
    case 'zh-cn':
    case 'zh-hans':
    case 'zh-sg':
    case 'zh-chs':
    case 'zh-hans-cn':
    case 'zh-hans-sg':
      return 'zh-hans';
    case 'zh-tw':
    case 'zh-hant':
    case 'zh-hk':
    case 'zh-mo':
    case 'zh-cht':
    case 'zh-hant-tw':
    case 'zh-hant-hk':
      return 'zh-hant';
    default:
      return normalized;
  }
}

/// 歌詞データの同期精度レベル。
enum LyricsSyncLevel {
  syllable(priority: 4),
  line(priority: 3),
  plain(priority: 2),
  instrumental(priority: 1),
  none(priority: 0);

  const LyricsSyncLevel({required this.priority});

  /// プロバイダ間の品質比較に用いる優先度（大きいほど高精度）。
  final int priority;

  /// 時間同期情報を持つかどうか。
  bool get isSynced => this == syllable || this == line;
}

/// 歌詞の取得元プロバイダ種別。
enum LyricsProviderType {
  unison(displayName: 'Unison'),

  /// LyricsPlus 共用サーバー（`lyricsplus.prjktla.my.id`）。保存済みの設定・キャッシュとの
  /// 互換のため、識別子は旧称（Better Lyrics 互換）のまま。
  betterLyricsCompat(displayName: 'LyricsPlus'),
  amll(displayName: 'AMLL TTML Database'),
  buaaa(displayName: 'BuaaaBot'),
  liriqo(displayName: 'LiriQo'),
  lrchub(displayName: 'LRCHub'),
  netease(displayName: 'NetEase Cloud Music'),
  kugou(displayName: 'KuGou'),
  lrclib(displayName: 'LRCLIB'),
  ytmOfficial(displayName: 'YouTube Music'),
  sample(displayName: 'Sample');

  const LyricsProviderType({required this.displayName});

  final String displayName;
}

/// 歌詞データの帰属表示・クレジット情報。
class LyricsAttribution {
  const LyricsAttribution({
    required this.providerName,
    required this.providerUrl,
    this.songPageUrl,
    this.submitterDisplayName,
    this.submitterKeyId,
    this.unisonLyricsId,
    this.unisonScore,
    this.unisonVoteCount,
    this.unisonUserVote,
  });

  final String providerName;
  final String providerUrl;
  final String? songPageUrl;
  final String? submitterDisplayName;
  final String? submitterKeyId;
  final int? unisonLyricsId;
  final int? unisonScore;
  final int? unisonVoteCount;
  final int? unisonUserVote;

  bool get isUnison => providerName.toLowerCase() == 'unison';

  /// Unison の曲ページ URL（Better Lyrics 指定のクレジットリンク先）。
  static String unisonSongUrl(String videoId) =>
      'https://unison.betterlyrics.org/song/${Uri.encodeComponent(videoId)}';

  /// クレジットのリンク先。Unison は保存済みの旧リンク（`/lyrics/<id>`）でも
  /// 常に `/song/<videoId>` を開く。videoId が無いときと他プロバイダは従来どおり。
  String creditUrl({String? videoId}) {
    final id = videoId?.trim();
    if (isUnison && id != null && id.isNotEmpty) {
      return unisonSongUrl(id);
    }
    return songPageUrl ?? providerUrl;
  }

  /// Unison キュレータープロフィール URL。
  String? get submitterProfileUrl {
    final key = submitterKeyId?.trim();
    if (key == null || key.isEmpty) {
      return null;
    }
    return 'https://unison.betterlyrics.org/curator/$key';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsAttribution &&
          runtimeType == other.runtimeType &&
          providerName == other.providerName &&
          providerUrl == other.providerUrl &&
          songPageUrl == other.songPageUrl &&
          submitterDisplayName == other.submitterDisplayName &&
          submitterKeyId == other.submitterKeyId &&
          unisonLyricsId == other.unisonLyricsId &&
          unisonScore == other.unisonScore &&
          unisonVoteCount == other.unisonVoteCount &&
          unisonUserVote == other.unisonUserVote;

  @override
  int get hashCode => Object.hash(
    providerName,
    providerUrl,
    songPageUrl,
    submitterDisplayName,
    submitterKeyId,
    unisonLyricsId,
    unisonScore,
    unisonVoteCount,
    unisonUserVote,
  );

  Map<String, dynamic> toJson() {
    return {
      'providerName': providerName,
      'providerUrl': providerUrl,
      if (songPageUrl != null) 'songPageUrl': songPageUrl,
      if (submitterDisplayName != null)
        'submitterDisplayName': submitterDisplayName,
      if (submitterKeyId != null) 'submitterKeyId': submitterKeyId,
      if (unisonLyricsId != null) 'unisonLyricsId': unisonLyricsId,
      if (unisonScore != null) 'unisonScore': unisonScore,
      if (unisonVoteCount != null) 'unisonVoteCount': unisonVoteCount,
      if (unisonUserVote != null) 'unisonUserVote': unisonUserVote,
    };
  }

  factory LyricsAttribution.fromJson(Map<String, dynamic> json) {
    final rawUserVote = (json['unisonUserVote'] as num?)?.toInt();
    return LyricsAttribution(
      providerName: json['providerName'] as String? ?? '',
      providerUrl: json['providerUrl'] as String? ?? '',
      songPageUrl: json['songPageUrl'] as String?,
      submitterDisplayName: json['submitterDisplayName'] as String?,
      submitterKeyId: json['submitterKeyId'] as String?,
      unisonLyricsId: (json['unisonLyricsId'] as num?)?.toInt(),
      unisonScore: (json['unisonScore'] as num?)?.toInt(),
      unisonVoteCount: (json['unisonVoteCount'] as num?)?.toInt(),
      unisonUserVote: (rawUserVote == 1 || rawUserVote == -1)
          ? rawUserVote
          : null,
    );
  }
}

/// 単語または音節単位の同期スパン。
class LyricsSpan {
  const LyricsSpan({
    required this.text,
    required this.startMs,
    required this.endMs,
    this.hasTrailingSpace = false,
    this.isBackgroundVocal = false,
  });

  final String text;
  final int startMs;
  final int endMs;
  final bool hasTrailingSpace;
  final bool isBackgroundVocal;

  String get displayText => hasTrailingSpace ? '$text ' : text;

  LyricsSpan copyWith({
    String? text,
    int? startMs,
    int? endMs,
    bool? hasTrailingSpace,
    bool? isBackgroundVocal,
  }) {
    return LyricsSpan(
      text: text ?? this.text,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      hasTrailingSpace: hasTrailingSpace ?? this.hasTrailingSpace,
      isBackgroundVocal: isBackgroundVocal ?? this.isBackgroundVocal,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsSpan &&
          runtimeType == other.runtimeType &&
          text == other.text &&
          startMs == other.startMs &&
          endMs == other.endMs &&
          hasTrailingSpace == other.hasTrailingSpace &&
          isBackgroundVocal == other.isBackgroundVocal;

  @override
  int get hashCode =>
      Object.hash(text, startMs, endMs, hasTrailingSpace, isBackgroundVocal);

  Map<String, dynamic> toJson() {
    return {
      'text': text,
      'startMs': startMs,
      'endMs': endMs,
      'hasTrailingSpace': hasTrailingSpace,
      'isBackgroundVocal': isBackgroundVocal,
    };
  }

  factory LyricsSpan.fromJson(Map<String, dynamic> json) {
    return LyricsSpan(
      text: json['text'] as String? ?? '',
      startMs: (json['startMs'] as num?)?.toInt() ?? 0,
      endMs: (json['endMs'] as num?)?.toInt() ?? 0,
      hasTrailingSpace: json['hasTrailingSpace'] as bool? ?? false,
      isBackgroundVocal: json['isBackgroundVocal'] as bool? ?? false,
    );
  }
}

/// 正規化された 1 行分の歌詞モデル。
class LyricsLine {
  const LyricsLine({
    required this.index,
    required this.startMs,
    required this.endMs,
    required this.spans,
    required this.text,
    this.agentId,
    this.isBackgroundVocal = false,
    this.backgroundVocals = const [],
    this.translation,
    this.translationsByLang = const {},
    this.transliteration,
    this.transliterationSpans = const [],
  });

  final int index;
  final int startMs;
  final int endMs;
  final List<LyricsSpan> spans;
  final String text;
  final String? agentId;
  final bool isBackgroundVocal;
  final List<LyricsSpan> backgroundVocals;
  final String? translation;
  final Map<String, String> translationsByLang;
  final String? transliteration;
  final List<LyricsSpan> transliterationSpans;

  bool get hasWordTiming => spans.isNotEmpty;

  bool get hasTransliterationTiming => transliterationSpans.isNotEmpty;

  bool get hasEmbeddedTranslation =>
      (translation != null && translation!.trim().isNotEmpty) ||
      translationsByLang.values.any((v) => v.trim().isNotEmpty);

  String? resolveEmbeddedTranslation(
    String preferredLanguageCode, {
    bool allowForeignFallback = true,
  }) {
    final normalizedLine = text.trim().toLowerCase();
    String? cleanIfDistinct(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || trimmed.toLowerCase() == normalizedLine) {
        return null;
      }
      return trimmed;
    }

    if (translationsByLang.isEmpty) {
      return translation == null ? null : cleanIfDistinct(translation!);
    }

    final preferred = normalizeLyricsLangCode(preferredLanguageCode);
    final preferredAlias = _canonicalLangAlias(preferred);
    final preferredPrimary = preferred.split('-').first;

    String? exactMatch;
    String? aliasMatch;
    String? primaryMatch;
    String? defaultMatch;
    String? fallbackMatch;
    var hasPreferredKey = false;

    for (final entry in translationsByLang.entries) {
      final key = normalizeLyricsLangCode(entry.key);
      final matchesExact = preferred.isNotEmpty && key == preferred;
      final matchesAlias =
          preferred.isNotEmpty && _canonicalLangAlias(key) == preferredAlias;
      final matchesPrimary =
          preferredPrimary.isNotEmpty &&
          key.isNotEmpty &&
          key.split('-').first == preferredPrimary;
      if (matchesExact || matchesAlias || matchesPrimary) {
        hasPreferredKey = true;
      }

      final candidate = cleanIfDistinct(entry.value);
      if (candidate == null) {
        continue;
      }
      if (matchesExact) {
        exactMatch ??= candidate;
        continue;
      }
      if (matchesAlias) {
        aliasMatch ??= candidate;
        continue;
      }
      if (matchesPrimary) {
        primaryMatch ??= candidate;
        continue;
      }
      if (key.isEmpty || key == 'und' || key == 'default') {
        defaultMatch ??= candidate;
        continue;
      }
      fallbackMatch ??= candidate;
    }

    if (hasPreferredKey || !allowForeignFallback) {
      return exactMatch ?? aliasMatch ?? primaryMatch;
    }
    return defaultMatch ?? fallbackMatch;
  }

  String get backgroundText {
    if (backgroundVocals.isEmpty) {
      return '';
    }
    return backgroundVocals.map((s) => s.displayText).join().trim();
  }

  LyricsLine copyWith({
    int? index,
    int? startMs,
    int? endMs,
    List<LyricsSpan>? spans,
    String? text,
    String? agentId,
    bool? isBackgroundVocal,
    List<LyricsSpan>? backgroundVocals,
    String? translation,
    bool clearTranslation = false,
    Map<String, String>? translationsByLang,
    String? transliteration,
    List<LyricsSpan>? transliterationSpans,
  }) {
    return LyricsLine(
      index: index ?? this.index,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      spans: spans ?? this.spans,
      text: text ?? this.text,
      agentId: agentId ?? this.agentId,
      isBackgroundVocal: isBackgroundVocal ?? this.isBackgroundVocal,
      backgroundVocals: backgroundVocals ?? this.backgroundVocals,
      translation: clearTranslation ? null : (translation ?? this.translation),
      translationsByLang: translationsByLang ?? this.translationsByLang,
      transliteration: transliteration ?? this.transliteration,
      transliterationSpans: transliterationSpans ?? this.transliterationSpans,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsLine &&
          runtimeType == other.runtimeType &&
          index == other.index &&
          startMs == other.startMs &&
          endMs == other.endMs &&
          _listEquals(spans, other.spans) &&
          text == other.text &&
          agentId == other.agentId &&
          isBackgroundVocal == other.isBackgroundVocal &&
          _listEquals(backgroundVocals, other.backgroundVocals) &&
          translation == other.translation &&
          _mapEquals(translationsByLang, other.translationsByLang) &&
          transliteration == other.transliteration &&
          _listEquals(transliterationSpans, other.transliterationSpans);

  @override
  int get hashCode => Object.hash(
    index,
    startMs,
    endMs,
    Object.hashAll(spans),
    text,
    agentId,
    isBackgroundVocal,
    Object.hashAll(backgroundVocals),
    translation,
    Object.hashAllUnordered([
      for (final e in translationsByLang.entries) Object.hash(e.key, e.value),
    ]),
    transliteration,
    Object.hashAll(transliterationSpans),
  );

  Map<String, dynamic> toJson() {
    return {
      'index': index,
      'startMs': startMs,
      'endMs': endMs,
      'spans': [for (final s in spans) s.toJson()],
      'text': text,
      if (agentId != null) 'agentId': agentId,
      'isBackgroundVocal': isBackgroundVocal,
      if (backgroundVocals.isNotEmpty)
        'backgroundVocals': [for (final b in backgroundVocals) b.toJson()],
      if (translation != null) 'translation': translation,
      if (translationsByLang.isNotEmpty)
        'translationsByLang': translationsByLang,
      if (transliteration != null) 'transliteration': transliteration,
      if (transliterationSpans.isNotEmpty)
        'transliterationSpans': [
          for (final t in transliterationSpans) t.toJson(),
        ],
    };
  }

  factory LyricsLine.fromJson(Map<String, dynamic> json) {
    return LyricsLine(
      index: (json['index'] as num?)?.toInt() ?? 0,
      startMs: (json['startMs'] as num?)?.toInt() ?? 0,
      endMs: (json['endMs'] as num?)?.toInt() ?? 0,
      spans: _parseSpanList(json['spans']),
      text: json['text'] as String? ?? '',
      agentId: json['agentId'] as String?,
      isBackgroundVocal: json['isBackgroundVocal'] as bool? ?? false,
      backgroundVocals: _parseSpanList(json['backgroundVocals']),
      translation: json['translation'] as String?,
      translationsByLang: _parseStringMap(json['translationsByLang']),
      transliteration: json['transliteration'] as String?,
      transliterationSpans: _parseSpanList(json['transliterationSpans']),
    );
  }

  static Map<String, String> _parseStringMap(dynamic raw) {
    if (raw is! Map) return const {};
    final result = <String, String>{};
    for (final entry in raw.entries) {
      if (entry.key is String && entry.value is String) {
        result[entry.key as String] = entry.value as String;
      }
    }
    return result;
  }

  static List<LyricsSpan> _parseSpanList(dynamic raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) LyricsSpan.fromJson(Map<String, dynamic>.from(item)),
    ];
  }
}

/// プロバイダ非依存の正規化歌詞ドキュメント。
class LyricsDocument {
  const LyricsDocument({
    required this.videoId,
    required this.title,
    required this.artist,
    this.album,
    required this.syncLevel,
    required this.lines,
    this.agents = const [],
    required this.source,
    this.attribution,
    this.confidence,
    this.defaultOffsetMs = 0,
    this.sourceLanguage,
  });

  final String videoId;
  final String title;
  final String artist;
  final String? album;
  final LyricsSyncLevel syncLevel;
  final List<LyricsLine> lines;
  final List<String> agents;
  final LyricsProviderType source;
  final LyricsAttribution? attribution;
  final String? confidence;
  final int defaultOffsetMs;
  final String? sourceLanguage;

  bool get isDuet => agents.length > 1;

  bool get hasEmbeddedTranslations =>
      lines.any((line) => line.hasEmbeddedTranslation);

  List<String> get availableTranslationLanguages {
    final langs = <String>{};
    for (final line in lines) {
      for (final key in line.translationsByLang.keys) {
        final norm = normalizeLyricsLangCode(key);
        if (norm.isNotEmpty) {
          langs.add(norm);
        }
      }
    }
    return langs.toList()..sort();
  }

  LyricsDocument resolveEmbeddedTranslations(String preferredLanguageCode) {
    final preferred = normalizeLyricsLangCode(preferredLanguageCode);
    final preferredPrimary = preferred.split('-').first;
    final docPrimary = sourceLanguage == null
        ? ''
        : normalizeLyricsLangCode(sourceLanguage!).split('-').first;
    var isSameAsPreferred =
        preferredPrimary.isNotEmpty && docPrimary == preferredPrimary;
    if (!isSameAsPreferred && preferredPrimary == 'ja') {
      final nonEmpty = lines.where((l) => l.text.trim().isNotEmpty).toList();
      if (nonEmpty.isNotEmpty) {
        final kanaPattern = RegExp(r'[\u3040-\u309F\u30A0-\u30FF]');
        final jaCount = nonEmpty
            .where((l) => kanaPattern.hasMatch(l.text))
            .length;
        if (jaCount * 2 >= nonEmpty.length) {
          isSameAsPreferred = true;
        }
      }
    }

    var changed = false;
    final updatedLines = <LyricsLine>[];
    for (final line in lines) {
      final resolved = line.resolveEmbeddedTranslation(
        preferredLanguageCode,
        allowForeignFallback: !isSameAsPreferred,
      );
      if (resolved != line.translation) {
        changed = true;
        updatedLines.add(
          line.copyWith(
            translation: resolved,
            clearTranslation: resolved == null,
          ),
        );
      } else {
        updatedLines.add(line);
      }
    }
    if (!changed) {
      return this;
    }
    return copyWith(lines: updatedLines);
  }

  int get totalDurationMs {
    if (lines.isEmpty) {
      return 0;
    }
    var maxEnd = 0;
    for (final line in lines) {
      if (line.endMs > maxEnd) {
        maxEnd = line.endMs;
      }
      if (line.startMs > maxEnd) {
        maxEnd = line.startMs;
      }
    }
    return maxEnd;
  }

  LyricsDocument copyWith({
    String? videoId,
    String? title,
    String? artist,
    String? album,
    LyricsSyncLevel? syncLevel,
    List<LyricsLine>? lines,
    List<String>? agents,
    LyricsProviderType? source,
    LyricsAttribution? attribution,
    String? confidence,
    int? defaultOffsetMs,
    String? sourceLanguage,
  }) {
    return LyricsDocument(
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      syncLevel: syncLevel ?? this.syncLevel,
      lines: lines ?? this.lines,
      agents: agents ?? this.agents,
      source: source ?? this.source,
      attribution: attribution ?? this.attribution,
      confidence: confidence ?? this.confidence,
      defaultOffsetMs: defaultOffsetMs ?? this.defaultOffsetMs,
      sourceLanguage: sourceLanguage ?? this.sourceLanguage,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsDocument &&
          runtimeType == other.runtimeType &&
          videoId == other.videoId &&
          title == other.title &&
          artist == other.artist &&
          album == other.album &&
          syncLevel == other.syncLevel &&
          _listEquals(lines, other.lines) &&
          _listEquals(agents, other.agents) &&
          source == other.source &&
          attribution == other.attribution &&
          confidence == other.confidence &&
          defaultOffsetMs == other.defaultOffsetMs &&
          sourceLanguage == other.sourceLanguage;

  @override
  int get hashCode => Object.hash(
    videoId,
    title,
    artist,
    album,
    syncLevel,
    Object.hashAll(lines),
    Object.hashAll(agents),
    source,
    attribution,
    confidence,
    defaultOffsetMs,
    sourceLanguage,
  );

  Map<String, dynamic> toJson() {
    return {
      'videoId': videoId,
      'title': title,
      'artist': artist,
      if (album != null) 'album': album,
      'syncLevel': syncLevel.name,
      'lines': [for (final line in lines) line.toJson()],
      if (agents.isNotEmpty) 'agents': agents,
      'source': source.name,
      if (attribution != null) 'attribution': attribution!.toJson(),
      if (confidence != null) 'confidence': confidence,
      if (defaultOffsetMs != 0) 'defaultOffsetMs': defaultOffsetMs,
      if (sourceLanguage != null) 'sourceLanguage': sourceLanguage,
    };
  }

  factory LyricsDocument.fromJson(Map<String, dynamic> json) {
    final syncName = json['syncLevel'] as String?;
    final sourceName = json['source'] as String?;
    final rawLines = json['lines'];
    final rawAgents = json['agents'];
    final rawAttr = json['attribution'];

    return LyricsDocument(
      videoId: json['videoId'] as String? ?? '',
      title: json['title'] as String? ?? '',
      artist: json['artist'] as String? ?? '',
      album: json['album'] as String?,
      syncLevel: LyricsSyncLevel.values.firstWhere(
        (v) => v.name == syncName,
        orElse: () => LyricsSyncLevel.none,
      ),
      lines: rawLines is List
          ? [
              for (final item in rawLines)
                if (item is Map)
                  LyricsLine.fromJson(Map<String, dynamic>.from(item)),
            ]
          : const [],
      agents: rawAgents is List
          ? [
              for (final item in rawAgents)
                if (item is String) item,
            ]
          : const [],
      source: LyricsProviderType.values.firstWhere(
        (v) => v.name == sourceName,
        orElse: () => LyricsProviderType.ytmOfficial,
      ),
      attribution: rawAttr is Map
          ? LyricsAttribution.fromJson(Map<String, dynamic>.from(rawAttr))
          : null,
      confidence: json['confidence'] as String?,
      defaultOffsetMs: (json['defaultOffsetMs'] as num?)?.toInt() ?? 0,
      sourceLanguage: json['sourceLanguage'] as String?,
    );
  }
}

/// 歌詞取得リクエスト用クエリ。
class LyricsQuery {
  const LyricsQuery({
    required this.videoId,
    required this.title,
    required this.artist,
    this.album,
    this.durationSeconds,
  });

  final String videoId;
  final String title;
  final String artist;
  final String? album;
  final int? durationSeconds;

  String get storageKey {
    final trimmedId = videoId.trim();
    if (trimmedId.isNotEmpty) {
      return trimmedId;
    }
    return '${artist.trim().toLowerCase()}::${title.trim().toLowerCase()}';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsQuery &&
          runtimeType == other.runtimeType &&
          videoId == other.videoId &&
          title == other.title &&
          artist == other.artist &&
          album == other.album &&
          durationSeconds == other.durationSeconds;

  @override
  int get hashCode =>
      Object.hash(videoId, title, artist, album, durationSeconds);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}
