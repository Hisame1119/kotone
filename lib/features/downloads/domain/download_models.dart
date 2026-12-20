import '../../../core/app_message.dart';
import '../../../l10n/locale_format.dart';
import '../../ytm/domain/ytm_models.dart';

/// スマートダウンロードの Offline Mix（最近再生＋高評価）の記録 ID。
const String smartOfflineMixCollectionId = 'smart:offline-mix';

/// Offline Mix の生成タイル（参考画像をもとに生成した画像アセット）。
const String offlineMixArtworkAsset = 'assets/downloads/offline_mix.png';

/// ダウンロードの優先度。手動はスマートより先に実行する。
enum DownloadPriority { manual, smart }

/// 旧版のスマートダウンロードのまとまり（初回更新で Offline Mix へ寄せる）。
const Set<String> legacySmartCollectionIds = {'smart:recent', 'smart:liked'};

/// ダウンロード処理の状態。
enum DownloadTaskStatus { queued, downloading, completed, failed }

/// 音声タスクの局面（進捗ラベル表示用）。
enum DownloadPhase { normal, artwork, saving }

/// 歌詞ダウンロード（別枠）の状態。
enum LyricsTaskStatus { queued, downloading, failed }

/// 歌詞だけのダウンロード枠のタスク。進捗率は持たない。
class LyricsDownloadTask {
  const LyricsDownloadTask({required this.track, required this.status});

  final YtmTrack track;
  final LyricsTaskStatus status;

  LyricsDownloadTask copyWith({LyricsTaskStatus? status}) {
    return LyricsDownloadTask(track: track, status: status ?? this.status);
  }
}

/// オフライン保存済みの楽曲メタデータ。
class DownloadedTrackRecord {
  const DownloadedTrackRecord({
    required this.track,
    required this.mimeType,
    required this.audioSizeBytes,
    this.artworkSizeBytes = 0,
    this.artworkMimeType,
    this.hasLyrics = false,
    this.durationMs,
    required this.downloadedAt,
  });

  factory DownloadedTrackRecord.fromJson(Map<String, dynamic> json) {
    final rawTrack = json['track'];
    final trackMap = rawTrack is Map<String, dynamic>
        ? rawTrack
        : rawTrack is Map
        ? Map<String, dynamic>.from(rawTrack)
        : const <String, dynamic>{};
    return DownloadedTrackRecord(
      track: YtmTrack.fromJson(trackMap),
      mimeType: (json['mimeType'] as String? ?? 'audio/mp4').trim(),
      audioSizeBytes: (json['audioSizeBytes'] as num?)?.toInt() ?? 0,
      artworkSizeBytes: (json['artworkSizeBytes'] as num?)?.toInt() ?? 0,
      artworkMimeType: json['artworkMimeType'] as String?,
      hasLyrics: json['hasLyrics'] == true,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      downloadedAt:
          DateTime.tryParse(json['downloadedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  final YtmTrack track;
  final String mimeType;
  final int audioSizeBytes;
  final int artworkSizeBytes;
  final String? artworkMimeType;
  final bool hasLyrics;

  /// 保存した音声ストリーム自体の長さ（ms）。一覧メタデータの秒数より
  /// 実ファイルに近いため、オフライン再生の曲長はこちらを優先する。
  /// 旧記録では null。
  final int? durationMs;
  final DateTime downloadedAt;

  String get videoId => track.videoId;

  int get totalSizeBytes => audioSizeBytes + artworkSizeBytes;

  DownloadedTrackRecord copyWith({
    YtmTrack? track,
    bool? hasLyrics,
    int? artworkSizeBytes,
    String? artworkMimeType,
    int? durationMs,
    bool clearDurationMs = false,
  }) {
    return DownloadedTrackRecord(
      track: track ?? this.track,
      mimeType: mimeType,
      audioSizeBytes: audioSizeBytes,
      artworkSizeBytes: artworkSizeBytes ?? this.artworkSizeBytes,
      artworkMimeType: artworkMimeType ?? this.artworkMimeType,
      hasLyrics: hasLyrics ?? this.hasLyrics,
      durationMs: clearDurationMs ? null : (durationMs ?? this.durationMs),
      downloadedAt: downloadedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'track': track.toJson(),
      'mimeType': mimeType,
      'audioSizeBytes': audioSizeBytes,
      'artworkSizeBytes': artworkSizeBytes,
      if (artworkMimeType != null) 'artworkMimeType': artworkMimeType,
      'hasLyrics': hasLyrics,
      if (durationMs != null && durationMs! > 0) 'durationMs': durationMs,
      'downloadedAt': downloadedAt.toUtc().toIso8601String(),
    };
  }
}

/// 実行中または待機中のダウンロード進捗。
class DownloadProgress {
  const DownloadProgress({
    required this.track,
    required this.status,
    this.progress = 0.0,
    this.errorMessage,
    this.phase = DownloadPhase.normal,
    this.priority = DownloadPriority.smart,
  });

  final YtmTrack track;
  final DownloadTaskStatus status;
  final double progress;
  final AppMessage? errorMessage;
  final DownloadPhase phase;

  /// 手動（単曲・まとまり保存）はスマートより優先する。
  final DownloadPriority priority;

  DownloadProgress copyWith({
    DownloadTaskStatus? status,
    double? progress,
    AppMessage? errorMessage,
    bool clearError = false,
    DownloadPhase? phase,
    DownloadPriority? priority,
  }) {
    return DownloadProgress(
      track: track,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      phase: phase ?? this.phase,
      priority: priority ?? this.priority,
    );
  }
}

/// スマートダウンロードの設定。[SmartDownloadSettings.maxTracks] は
/// Offline Mix の上限曲数で、ライブラリのまとまりには適用しない。
class SmartDownloadSettings {
  const SmartDownloadSettings({
    this.enabled = false,
    this.maxTracks = 100,
    this.includeRecentlyPlayed = true,
    this.bannerDismissed = false,
    this.lastRefreshedAt,
  });

  factory SmartDownloadSettings.fromJson(Map<String, dynamic> json) {
    final rawMax = (json['maxTracks'] as num?)?.toInt() ?? 100;
    return SmartDownloadSettings(
      enabled: json['enabled'] == true,
      maxTracks: rawMax.clamp(20, 500),
      includeRecentlyPlayed: json['includeRecentlyPlayed'] != false,
      bannerDismissed: json['bannerDismissed'] == true,
      lastRefreshedAt: DateTime.tryParse(
        json['lastRefreshedAt'] as String? ?? '',
      ),
    );
  }

  final bool enabled;
  final int maxTracks;
  final bool includeRecentlyPlayed;
  final bool bannerDismissed;
  final DateTime? lastRefreshedAt;

  /// Offline Mix 分のおおよその容量目安（1曲あたり約 3MB 換算）。
  /// ライブラリのまとまりは全曲対象で、この目安には含まない。
  double get estimatedSizeMb => maxTracks * 3.0;

  SmartDownloadSettings copyWith({
    bool? enabled,
    int? maxTracks,
    bool? includeRecentlyPlayed,
    bool? bannerDismissed,
    DateTime? lastRefreshedAt,
  }) {
    return SmartDownloadSettings(
      enabled: enabled ?? this.enabled,
      maxTracks: (maxTracks ?? this.maxTracks).clamp(20, 500),
      includeRecentlyPlayed:
          includeRecentlyPlayed ?? this.includeRecentlyPlayed,
      bannerDismissed: bannerDismissed ?? this.bannerDismissed,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'enabled': enabled,
      'maxTracks': maxTracks,
      'includeRecentlyPlayed': includeRecentlyPlayed,
      'bannerDismissed': bannerDismissed,
      if (lastRefreshedAt != null)
        'lastRefreshedAt': lastRefreshedAt!.toUtc().toIso8601String(),
    };
  }
}

/// プレイリスト・アルバム単位で一括ダウンロードしたコレクションのメタデータ。
class DownloadedCollectionRecord {
  const DownloadedCollectionRecord({
    required this.id,
    required this.title,
    required this.isPlaylist,
    required this.trackIds,
    this.isSmart = false,
    this.subtitle,
    this.artworkUrl,
    required this.downloadedAt,
    this.tracks = const [],
    this.revision = 0,
  });

  /// [tracks] から重複を除いた再生可能な曲だけを残し、`trackIds` をそれと
  /// 同じ並びにした記録を作る。
  factory DownloadedCollectionRecord.withTracks({
    required String id,
    required String title,
    required bool isPlaylist,
    required List<YtmTrack> tracks,
    bool isSmart = false,
    String? subtitle,
    String? artworkUrl,
    required DateTime downloadedAt,
    int revision = 0,
  }) {
    final cleaned = dedupePlayableTracks(tracks);
    return DownloadedCollectionRecord(
      id: id,
      title: title,
      isPlaylist: isPlaylist,
      trackIds: List.unmodifiable([for (final t in cleaned) t.videoId]),
      isSmart: isSmart,
      subtitle: subtitle,
      artworkUrl: artworkUrl,
      downloadedAt: downloadedAt,
      tracks: List.unmodifiable(cleaned),
      revision: revision,
    );
  }

  factory DownloadedCollectionRecord.fromJson(Map<String, dynamic> json) {
    final rawTrackIds = json['trackIds'];
    final ids = <String>[];
    if (rawTrackIds is List) {
      for (final item in rawTrackIds) {
        if (item is String && item.trim().isNotEmpty) {
          ids.add(item.trim());
        }
      }
    }
    final tracks = <YtmTrack>[];
    final rawTracks = json['tracks'];
    if (rawTracks is List) {
      final seen = <String>{};
      for (final item in rawTracks) {
        if (item is! Map) continue;
        try {
          final track = YtmTrack.fromJson(Map<String, dynamic>.from(item));
          if (track.isPlayable && seen.add(track.videoId)) tracks.add(track);
        } catch (_) {}
      }
    }
    return DownloadedCollectionRecord(
      id: (json['id'] as String? ?? '').trim(),
      title: (json['title'] as String? ?? '').trim(),
      isPlaylist: json['isPlaylist'] == true,
      // 曲の情報があるときは、その並びを正とする
      trackIds: List.unmodifiable(
        tracks.isNotEmpty ? [for (final t in tracks) t.videoId] : ids,
      ),
      tracks: List.unmodifiable(tracks),
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      isSmart: json['isSmart'] == true,
      subtitle: (json['subtitle'] as String?)?.trim(),
      artworkUrl: (json['artworkUrl'] as String?)?.trim(),
      downloadedAt:
          DateTime.tryParse(json['downloadedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  final String id;
  final String title;
  final bool isPlaylist;
  final List<String> trackIds;
  final bool isSmart;
  final String? subtitle;
  final String? artworkUrl;
  final DateTime downloadedAt;

  /// 全曲の情報（記録の順）。古い記録・自動のまとまりの一部では空。
  final List<YtmTrack> tracks;

  /// 記録を書き換えるたびに 1 増える番号（裏の読み込みとの競合対策）。
  final int revision;

  /// 本家の browseId（自動のまとまりは空）。
  String get browseId => id.startsWith('smart:') ? '' : id;

  /// 曲の情報を持つ手動のまとまり（自動では消さない記録）。
  bool get isPersistentManual => !isSmart && tracks.isNotEmpty;

  /// まとまりの画像の保存キー。
  String get imageKey => collectionImageKey(id);

  DownloadedCollectionRecord copyWith({
    String? title,
    String? subtitle,
    String? artworkUrl,
    List<YtmTrack>? tracks,
    int? revision,
    DateTime? downloadedAt,
  }) {
    final nextTracks = tracks == null
        ? this.tracks
        : dedupePlayableTracks(tracks);
    return DownloadedCollectionRecord(
      id: id,
      title: title ?? this.title,
      isPlaylist: isPlaylist,
      trackIds: tracks == null
          ? trackIds
          : List.unmodifiable([for (final t in nextTracks) t.videoId]),
      isSmart: isSmart,
      subtitle: subtitle ?? this.subtitle,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      downloadedAt: downloadedAt ?? this.downloadedAt,
      tracks: tracks == null ? this.tracks : List.unmodifiable(nextTracks),
      revision: revision ?? this.revision,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'isPlaylist': isPlaylist,
      'trackIds': trackIds,
      if (tracks.isNotEmpty) 'tracks': [for (final t in tracks) t.toJson()],
      if (revision != 0) 'revision': revision,
      if (isSmart) 'isSmart': true,
      if (subtitle != null && subtitle!.isNotEmpty) 'subtitle': subtitle,
      if (artworkUrl != null && artworkUrl!.isNotEmpty)
        'artworkUrl': artworkUrl,
      'downloadedAt': downloadedAt.toUtc().toIso8601String(),
    };
  }
}

/// アプリ全体のダウンロード状態。
class DownloadsState {
  const DownloadsState({
    this.items = const {},
    this.activeTasks = const {},
    this.lyricsTasks = const {},
    this.offlineArtworkUrls = const {},
    this.offlineImageUrls = const {},
    this.collections = const {},
    this.standaloneTrackIds = const {},
    this.smartSettings = const SmartDownloadSettings(),
    this.smartExcludedCollectionIds = const {},
    this.isSmartRefreshing = false,
    this.isLoaded = false,
  });

  final Map<String, DownloadedTrackRecord> items;
  final Map<String, DownloadProgress> activeTasks;
  final Map<String, LyricsDownloadTask> lyricsTasks;
  final Map<String, String> offlineArtworkUrls;

  /// 取っておいた画像（キー → 表示用 URL）。キーは [collectionImageKey] /
  /// [trackThumbImageKey]。
  final Map<String, String> offlineImageUrls;
  final Map<String, DownloadedCollectionRecord> collections;

  /// 1 曲だけで保存した曲（まとまりの削除では消さない）。
  final Set<String> standaloneTrackIds;
  final SmartDownloadSettings smartSettings;

  /// 削除したスマートのまとまりの ID（次回更新で再び拾わない）。
  /// スマートダウンロードを無効化→有効化すると消去される。
  final Set<String> smartExcludedCollectionIds;
  final bool isSmartRefreshing;
  final bool isLoaded;

  bool isDownloaded(String videoId) =>
      videoId.isNotEmpty && items.containsKey(videoId);

  bool isDownloading(String videoId) {
    final task = activeTasks[videoId];
    return task != null &&
        (task.status == DownloadTaskStatus.queued ||
            task.status == DownloadTaskStatus.downloading);
  }

  DownloadProgress? taskFor(String videoId) => activeTasks[videoId];

  String? offlineArtworkUrlFor(String videoId) => offlineArtworkUrls[videoId];

  /// 曲の画像（保存した曲の画像 → 取っておいたサムネイル）。
  String? offlineTrackImageUrlFor(String videoId) =>
      offlineArtworkUrls[videoId] ??
      offlineImageUrls[trackThumbImageKey(videoId)];

  /// まとまりの画像（取っておいた画像）。Offline Mix は生成タイルを
  /// 最優先し、保存済みの代表曲ジャケットには戻らない。
  String? offlineCollectionImageUrlFor(String collectionId) =>
      collectionId == smartOfflineMixCollectionId
      ? offlineMixArtworkAsset
      : offlineImageUrls[collectionImageKey(collectionId)];

  /// まとまりの表示画像を一元解決する。Offline Mix は生成タイル、
  /// それ以外は保存済み画像 → オンライン画像 → 代表曲の順。
  String? collectionArtworkUrlFor(
    String? collectionId, {
    String? onlineArtworkUrl,
    Iterable<String?> memberArtworkUrls = const [],
  }) {
    if (collectionId == smartOfflineMixCollectionId) {
      return offlineMixArtworkAsset;
    }
    final saved = collectionId == null
        ? null
        : offlineCollectionImageUrlFor(collectionId);
    if (saved != null && saved.isNotEmpty) return saved;
    if (onlineArtworkUrl != null && onlineArtworkUrl.isNotEmpty) {
      return onlineArtworkUrl;
    }
    for (final url in memberArtworkUrls) {
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  /// スマートのまとまりが所有する曲の集合（記録から導出する）。
  Set<String> get smartOwnedTrackIds => {
    for (final rec in collections.values)
      if (rec.isSmart) ...rec.trackIds,
  };

  /// 曲が属するスマートのまとまりの一覧。
  List<DownloadedCollectionRecord> smartCollectionsForTrack(String videoId) => [
    for (final rec in collections.values)
      if (rec.isSmart && rec.trackIds.contains(videoId)) rec,
  ];

  /// 対象のまとまりの記録を、保存の記録の ID と browseId の両方で引く。
  DownloadedCollectionRecord? collectionRecordFor({
    String? downloadedCollectionId,
    String? browseId,
  }) {
    final byRecordId = downloadedCollectionId == null
        ? null
        : collections[downloadedCollectionId];
    if (byRecordId != null) return byRecordId;
    final bid = browseId?.trim() ?? '';
    return bid.isEmpty ? null : collections[bid];
  }

  /// 手動のまとまりの記録があり、その全曲が保存済みか。
  bool isCollectionFullyDownloaded(String collectionId) {
    final rec = collections[collectionId];
    if (rec == null || rec.isSmart || rec.trackIds.isEmpty) return false;
    return rec.trackIds.every(isDownloaded);
  }

  List<DownloadedTrackRecord> get sortedRecords {
    final list = items.values.toList(growable: false);
    list.sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return list;
  }

  List<YtmTrack> get downloadedTracks => [
    for (final rec in sortedRecords) rec.track,
  ];

  int get count => items.length;

  int get totalBytes =>
      items.values.fold<int>(0, (sum, rec) => sum + rec.totalSizeBytes);

  String formattedTotalSize(String localeName) =>
      formatStorageBytes(localeName, totalBytes);

  DownloadsState copyWith({
    Map<String, DownloadedTrackRecord>? items,
    Map<String, DownloadProgress>? activeTasks,
    Map<String, LyricsDownloadTask>? lyricsTasks,
    Map<String, String>? offlineArtworkUrls,
    Map<String, String>? offlineImageUrls,
    Map<String, DownloadedCollectionRecord>? collections,
    Set<String>? standaloneTrackIds,
    SmartDownloadSettings? smartSettings,
    Set<String>? smartExcludedCollectionIds,
    bool? isSmartRefreshing,
    bool? isLoaded,
  }) {
    return DownloadsState(
      items: items ?? this.items,
      activeTasks: activeTasks ?? this.activeTasks,
      lyricsTasks: lyricsTasks ?? this.lyricsTasks,
      offlineArtworkUrls: offlineArtworkUrls ?? this.offlineArtworkUrls,
      offlineImageUrls: offlineImageUrls ?? this.offlineImageUrls,
      collections: collections ?? this.collections,
      standaloneTrackIds: standaloneTrackIds ?? this.standaloneTrackIds,
      smartSettings: smartSettings ?? this.smartSettings,
      smartExcludedCollectionIds:
          smartExcludedCollectionIds ?? this.smartExcludedCollectionIds,
      isSmartRefreshing: isSmartRefreshing ?? this.isSmartRefreshing,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

/// まとまりの画像の保存キー。
String collectionImageKey(String collectionId) => 'collection:$collectionId';

/// 曲のサムネイルの保存キー。
String trackThumbImageKey(String videoId) => 'thumb:$videoId';

/// 再生可能な曲だけを、重複を除いて（最初の 1 つを残して）順に返す。
List<YtmTrack> dedupePlayableTracks(Iterable<YtmTrack> tracks) {
  final seen = <String>{};
  return [
    for (final t in tracks)
      if (t.isPlayable && seen.add(t.videoId)) t,
  ];
}

/// 裏の読み込みで得た本家の一覧 [online] と、今の記録 [current] を合わせる。
///
/// 並びは本家の順。本家から消えた曲のうち [keep] が true の曲（保存済み・
/// 保存中）は、記録での順のまま末尾に残す。それ以外の消えた曲は除く。
List<YtmTrack> mergeCollectionTracks({
  required DownloadedCollectionRecord current,
  required List<YtmTrack> online,
  required bool Function(String videoId) keep,
  YtmTrack? Function(String videoId)? fallbackTrack,
}) {
  final merged = dedupePlayableTracks(online);
  final onlineIds = {for (final t in merged) t.videoId};
  final currentById = {for (final t in current.tracks) t.videoId: t};
  for (final id in current.trackIds) {
    if (onlineIds.contains(id) || !keep(id)) continue;
    final track = currentById[id] ?? fallbackTrack?.call(id);
    if (track == null || !track.isPlayable) continue;
    if (onlineIds.add(id)) merged.add(track);
  }
  return merged;
}

/// バイト数を人間が読みやすい容量表記（B / KB / MB / GB）へ変換する。
String formatStorageBytes(String localeName, int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '${formatLocaleInt(localeName, bytes)} B';
  final kb = bytes / 1024;
  if (kb < 1024) {
    return '${formatLocaleDecimal(localeName, kb, fractionDigits: 1)} KB';
  }
  final mb = kb / 1024;
  if (mb < 1024) {
    return '${formatLocaleDecimal(localeName, mb, fractionDigits: 1)} MB';
  }
  final gb = mb / 1024;
  return '${formatLocaleDecimal(localeName, gb, fractionDigits: 2)} GB';
}
