import '../../ytm/domain/ytm_models.dart';

/// ダウンロード処理の状態。
enum DownloadTaskStatus { queued, downloading, completed, failed }

/// オフライン保存済みの楽曲メタデータ。
class DownloadedTrackRecord {
  const DownloadedTrackRecord({
    required this.track,
    required this.mimeType,
    required this.audioSizeBytes,
    this.artworkSizeBytes = 0,
    this.artworkMimeType,
    this.hasLyrics = false,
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
  final DateTime downloadedAt;

  String get videoId => track.videoId;

  int get totalSizeBytes => audioSizeBytes + artworkSizeBytes;

  Map<String, dynamic> toJson() {
    return {
      'track': track.toJson(),
      'mimeType': mimeType,
      'audioSizeBytes': audioSizeBytes,
      'artworkSizeBytes': artworkSizeBytes,
      if (artworkMimeType != null) 'artworkMimeType': artworkMimeType,
      'hasLyrics': hasLyrics,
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
  });

  final YtmTrack track;
  final DownloadTaskStatus status;
  final double progress;
  final String? errorMessage;

  DownloadProgress copyWith({
    DownloadTaskStatus? status,
    double? progress,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DownloadProgress(
      track: track,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// スマートダウンロードの設定。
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

  /// おおよその容量目安（1曲あたり約 3MB 換算）。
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
  });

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
    return DownloadedCollectionRecord(
      id: (json['id'] as String? ?? '').trim(),
      title: (json['title'] as String? ?? '').trim(),
      isPlaylist: json['isPlaylist'] == true,
      trackIds: List.unmodifiable(ids),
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

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'isPlaylist': isPlaylist,
      'trackIds': trackIds,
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
    this.offlineArtworkUrls = const {},
    this.collections = const {},
    this.smartSettings = const SmartDownloadSettings(),
    this.smartTrackIds = const {},
    this.isSmartRefreshing = false,
    this.isLoaded = false,
  });

  final Map<String, DownloadedTrackRecord> items;
  final Map<String, DownloadProgress> activeTasks;
  final Map<String, String> offlineArtworkUrls;
  final Map<String, DownloadedCollectionRecord> collections;
  final SmartDownloadSettings smartSettings;
  final Set<String> smartTrackIds;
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

  String get formattedTotalSize => formatStorageBytes(totalBytes);

  DownloadsState copyWith({
    Map<String, DownloadedTrackRecord>? items,
    Map<String, DownloadProgress>? activeTasks,
    Map<String, String>? offlineArtworkUrls,
    Map<String, DownloadedCollectionRecord>? collections,
    SmartDownloadSettings? smartSettings,
    Set<String>? smartTrackIds,
    bool? isSmartRefreshing,
    bool? isLoaded,
  }) {
    return DownloadsState(
      items: items ?? this.items,
      activeTasks: activeTasks ?? this.activeTasks,
      offlineArtworkUrls: offlineArtworkUrls ?? this.offlineArtworkUrls,
      collections: collections ?? this.collections,
      smartSettings: smartSettings ?? this.smartSettings,
      smartTrackIds: smartTrackIds ?? this.smartTrackIds,
      isSmartRefreshing: isSmartRefreshing ?? this.isSmartRefreshing,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

/// バイト数を人間が読みやすい容量表記（B / KB / MB / GB）へ変換する。
String formatStorageBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}
