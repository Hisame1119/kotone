import '../../../core/app_message.dart';
import '../../../l10n/locale_format.dart';
import '../../ytm/domain/ytm_models.dart';

/// スマートダウンロードの Offline Mix（最近再生＋高評価）の記録 ID。
const String smartOfflineMixCollectionId = 'smart:offline-mix';

/// 「最近再生した曲」リストの生成タイル（桃〜紫＋巻き戻し矢印と音符）。
const String recentlyPlayedArtworkAsset =
    'assets/downloads/recently_played.png';

/// ダウンロードミックス（Offline Mix）の生成タイル
/// （紫〜桃＋ダウンロード矢印とディスク）。
const String downloadMixArtworkAsset = 'assets/downloads/download_mix.png';

/// 「ダウンロードした曲」リストの生成タイル（紫〜青＋白丸チェック）。
const String downloadedSongsArtworkAsset =
    'assets/downloads/downloaded_songs.png';

/// ダウンロードページのグループ種別。
///
/// 最近再生・ダウンロードミックス・ダウンロードした曲は同梱アセットを
/// 最優先で使い、代表曲ジャケットへは戻らない。最近再生は表示専用で
/// 一括削除を持たない。
enum DownloadedCollectionGroupKind {
  /// 最近再生した曲（表示専用・自動リスト）。
  recentlyPlayed,

  /// ダウンロードミックス（現行 Offline Mix）。
  downloadMix,

  /// ダウンロードした曲（単体曲の自動集約）。
  downloadedSongs,

  /// 保存コレクション（プレイリスト・アルバム等の記録）。
  savedCollection,

  /// アルバム集約（同じアルバムの単体曲のまとまり）。
  albumGroup;

  /// 同梱アセットのパス（3 リスト以外は null）。
  String? get artworkAsset => switch (this) {
    DownloadedCollectionGroupKind.recentlyPlayed => recentlyPlayedArtworkAsset,
    DownloadedCollectionGroupKind.downloadMix => downloadMixArtworkAsset,
    DownloadedCollectionGroupKind.downloadedSongs =>
      downloadedSongsArtworkAsset,
    DownloadedCollectionGroupKind.savedCollection ||
    DownloadedCollectionGroupKind.albumGroup => null,
  };
}

/// 合流後の最近再生（最大 50 曲）のうちダウンロード済みの曲だけを、
/// 最近再生順・重複なしで返す。曲情報はダウンロード記録側を使う。
/// 新規の保存記録は作らない（表示専用）。
List<YtmTrack> recentlyPlayedDownloadedTracks({
  required List<YtmTrack> recentTracks,
  required Map<String, DownloadedTrackRecord> items,
}) {
  final seen = <String>{};
  return [
    for (final track in recentTracks.take(50))
      if (seen.add(track.videoId) && items[track.videoId] != null)
        items[track.videoId]!.track,
  ];
}

/// ダウンロードの優先度。単曲手動 ＞ まとまり手動 ＞ スマートの順に実行する。
///
/// [manual] はプレイリスト・アルバム等のまとまり手動を表す。旧形式の
/// 永続化値 `manual` もこの値として読み、単曲の印がある曲だけ単曲手動へ
/// 寄せる（復元側の互換処理）。
enum DownloadPriority {
  singleManual,
  manual,
  smart;

  /// 手動（単曲・まとまり）かどうか。
  bool get isManual => this != DownloadPriority.smart;

  /// 小さいほど先に実行する。
  int get rank => index;
}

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
    this.sequence = 0,
    this.audioReceived = false,
    this.retryAt,
    this.retryCount = 0,
  });

  final YtmTrack track;
  final DownloadTaskStatus status;
  final double progress;
  final AppMessage? errorMessage;
  final DownloadPhase phase;

  /// 投入種別。単曲手動 ＞ まとまり手動 ＞ スマート。
  final DownloadPriority priority;

  /// 同じ優先度内での投入順（小さいほど先）。昇格時はその時点の順序へ
  /// 移し、永続化して再起動後も順序を保つ。
  final int sequence;

  /// 音声受信が完了したか。割り込み可否の境界で、局面表示とは分けて持つ。
  /// 実行開始時に必ず落とし、再実行・待機へ戻す遷移でも引き継がない。
  final bool audioReceived;

  /// スマート自動再試行の再開時刻。再試行待ち（待機状態の一種）のときだけ
  /// 非 null で、ポンプはこの時刻を過ぎるまで起動しない。手動タスクと
  /// 通常の待機・実行中では null。
  final DateTime? retryAt;

  /// スマート自動再試行の試行回数（0〜3）。再試行待ちでは次に実行する
  /// 試行の番号、実行中はその試行の番号、上限到達後の失敗では 3。
  /// 手動投入・スマート更新での再候補では 0 に戻る。
  final int retryCount;

  /// 再試行待ちかどうか。
  bool get isRetryWaiting =>
      status == DownloadTaskStatus.queued && retryAt != null;

  DownloadProgress copyWith({
    DownloadTaskStatus? status,
    double? progress,
    AppMessage? errorMessage,
    bool clearError = false,
    DownloadPhase? phase,
    DownloadPriority? priority,
    int? sequence,
    bool? audioReceived,
    DateTime? retryAt,
    bool clearRetryAt = false,
    int? retryCount,
  }) {
    return DownloadProgress(
      track: track,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      phase: phase ?? this.phase,
      priority: priority ?? this.priority,
      sequence: sequence ?? this.sequence,
      audioReceived: audioReceived ?? this.audioReceived,
      retryAt: clearRetryAt ? null : (retryAt ?? this.retryAt),
      retryCount: retryCount ?? this.retryCount,
    );
  }
}

/// 公開するダウンロードキューの 1 要素。実行中が先頭、待機中は実効順序
/// （優先順位、次に投入順）で並ぶ。歌詞タスクと失敗は含めない。
class DownloadQueueEntry {
  const DownloadQueueEntry({required this.task, this.waitingPosition});

  final DownloadProgress task;

  /// 待機中の順序（1 から）。実行中は null で順序に含めない。
  final int? waitingPosition;

  YtmTrack get track => task.track;
  DownloadPriority get priority => task.priority;
  DownloadTaskStatus get status => task.status;
  DownloadPhase get phase => task.phase;
  double get progress => task.progress;
  bool get isRunning => task.status == DownloadTaskStatus.downloading;
  bool get isWaiting => task.status == DownloadTaskStatus.queued;
}

/// 容量目安の 1 曲あたりの初期値（4 分の曲とジャケットを想定）。
/// 高音質は約 256kbps、標準は約 128kbps。
const int smartEstimateHighQualityTrackBytes = 7864320; // 7.5 MiB
const int smartEstimateNormalQualityTrackBytes = 3984589; // 3.8 MiB

/// 容量目安で初期値に持たせる重み（曲数）。保存済みの曲が少ない間に
/// 目安が大きく振れるのを抑える。
const int smartEstimateBaselineWeight = 10;

/// Reason why smart downloads are currently waiting instead of starting.
enum SmartDownloadHoldReason { none, checking, waitingForWifi, offline }

/// スマートダウンロードの設定。[SmartDownloadSettings.maxTracks] は
/// Offline Mix の上限曲数で、ライブラリのまとまりには適用しない。
class SmartDownloadSettings {
  const SmartDownloadSettings({
    this.enabled = false,
    this.maxTracks = 100,
    this.includeRecentlyPlayed = true,
    this.wifiOnly = true,
    this.bannerDismissed = false,
    this.lastRefreshedAt,
  });

  factory SmartDownloadSettings.fromJson(Map<String, dynamic> json) {
    final rawMax = (json['maxTracks'] as num?)?.toInt() ?? 100;
    return SmartDownloadSettings(
      enabled: json['enabled'] == true,
      maxTracks: rawMax.clamp(20, 500),
      includeRecentlyPlayed: json['includeRecentlyPlayed'] != false,
      wifiOnly: json['wifiOnly'] != false,
      bannerDismissed: json['bannerDismissed'] == true,
      lastRefreshedAt: DateTime.tryParse(
        json['lastRefreshedAt'] as String? ?? '',
      ),
    );
  }

  final bool enabled;
  final int maxTracks;
  final bool includeRecentlyPlayed;
  final bool wifiOnly;
  final bool bannerDismissed;
  final DateTime? lastRefreshedAt;

  SmartDownloadSettings copyWith({
    bool? enabled,
    int? maxTracks,
    bool? includeRecentlyPlayed,
    bool? wifiOnly,
    bool? bannerDismissed,
    DateTime? lastRefreshedAt,
  }) {
    return SmartDownloadSettings(
      enabled: enabled ?? this.enabled,
      maxTracks: (maxTracks ?? this.maxTracks).clamp(20, 500),
      includeRecentlyPlayed:
          includeRecentlyPlayed ?? this.includeRecentlyPlayed,
      wifiOnly: wifiOnly ?? this.wifiOnly,
      bannerDismissed: bannerDismissed ?? this.bannerDismissed,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'enabled': enabled,
      'maxTracks': maxTracks,
      'includeRecentlyPlayed': includeRecentlyPlayed,
      'wifiOnly': wifiOnly,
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
    this.standaloneReservationIds = const {},
    this.smartSettings = const SmartDownloadSettings(),
    this.smartExcludedCollectionIds = const {},
    this.smartHold = SmartDownloadHoldReason.none,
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

  /// 単曲の印の予約（印付け確定前）。所有判定とまとまり削除は
  /// [standaloneTrackIds] とこの予約集合の両方を見る。
  final Set<String> standaloneReservationIds;
  final SmartDownloadSettings smartSettings;

  /// 削除したスマートのまとまりの ID（次回更新で再び拾わない）。
  /// スマートダウンロードを無効化→有効化すると消去される。
  final Set<String> smartExcludedCollectionIds;
  final SmartDownloadHoldReason smartHold;
  final bool isSmartRefreshing;
  final bool isLoaded;

  bool isDownloaded(String videoId) =>
      videoId.isNotEmpty && items.containsKey(videoId);

  /// Whether a download task for [videoId] is active (`queued` or
  /// `downloading`). Includes waiting tasks for cancellation and duplicate
  /// enqueue checks.
  bool isDownloading(String videoId) {
    final task = activeTasks[videoId];
    return task != null &&
        (task.status == DownloadTaskStatus.queued ||
            task.status == DownloadTaskStatus.downloading);
  }

  /// Whether a download task for [videoId] is actively running
  /// (`DownloadTaskStatus.downloading`), excluding queued/waiting tasks.
  bool isRunning(String videoId) =>
      activeTasks[videoId]?.status == DownloadTaskStatus.downloading;

  DownloadProgress? taskFor(String videoId) => activeTasks[videoId];

  /// 単曲の印またはその予約があるか（所有判定用）。
  bool isStandaloneOwned(String videoId) =>
      standaloneTrackIds.contains(videoId) ||
      standaloneReservationIds.contains(videoId);

  /// 単曲の印と予約を合わせた所有集合。
  Set<String> get standaloneOwnedIds => {
    ...standaloneTrackIds,
    ...standaloneReservationIds,
  };

  /// 実行中を先頭に、待機中を実効順序で並べたキュー状態。
  /// 失敗・完了・歌詞タスクは含めない。
  List<DownloadQueueEntry> get downloadQueue {
    final tasks = activeTasks.values.toList(growable: false);
    final indexed = <({int index, DownloadProgress task})>[
      for (var i = 0; i < tasks.length; i++)
        if (tasks[i].status == DownloadTaskStatus.downloading ||
            tasks[i].status == DownloadTaskStatus.queued)
          (index: i, task: tasks[i]),
    ];
    int compare(
      ({int index, DownloadProgress task}) a,
      ({int index, DownloadProgress task}) b,
    ) {
      final aRunning = a.task.status == DownloadTaskStatus.downloading;
      final bRunning = b.task.status == DownloadTaskStatus.downloading;
      if (aRunning != bRunning) return aRunning ? -1 : 1;
      if (!aRunning) {
        final byPriority = a.task.priority.rank.compareTo(b.task.priority.rank);
        if (byPriority != 0) return byPriority;
        final aRetryAt = a.task.retryAt;
        final bRetryAt = b.task.retryAt;
        // Songs waiting for a retry let the others of their priority go first.
        if ((aRetryAt == null) != (bRetryAt == null)) {
          return aRetryAt == null ? -1 : 1;
        }
        if (aRetryAt != null && bRetryAt != null) {
          final byRetryAt = aRetryAt.compareTo(bRetryAt);
          if (byRetryAt != 0) return byRetryAt;
        }
        final bySequence = a.task.sequence.compareTo(b.task.sequence);
        if (bySequence != 0) return bySequence;
      }
      return a.index.compareTo(b.index);
    }

    indexed.sort(compare);
    var waiting = 0;
    return [
      for (final entry in indexed)
        DownloadQueueEntry(
          task: entry.task,
          waitingPosition: entry.task.status == DownloadTaskStatus.queued
              ? ++waiting
              : null,
        ),
    ];
  }

  /// 曲のキュー要素（実行中・待機中のみ）。待機順序は
  /// [DownloadQueueEntry.waitingPosition] で分かる。
  DownloadQueueEntry? queueEntryFor(String videoId) {
    for (final entry in downloadQueue) {
      if (entry.track.videoId == videoId) return entry;
    }
    return null;
  }

  String? offlineArtworkUrlFor(String videoId) => offlineArtworkUrls[videoId];

  /// 曲の画像（保存した曲の画像 → 取っておいたサムネイル）。
  String? offlineTrackImageUrlFor(String videoId) =>
      offlineArtworkUrls[videoId] ??
      offlineImageUrls[trackThumbImageKey(videoId)];

  /// まとまりの画像（取っておいた画像）。ダウンロードミックスは生成
  /// タイルを最優先し、保存済みの代表曲ジャケットには戻らない。
  String? offlineCollectionImageUrlFor(String collectionId) =>
      collectionId == smartOfflineMixCollectionId
      ? downloadMixArtworkAsset
      : offlineImageUrls[collectionImageKey(collectionId)];

  /// まとまりの表示画像を一元解決する。最近再生・ダウンロードミックス・
  /// ダウンロードした曲は種別の同梱アセットを最優先し（記録 ID の有無に
  /// よらない）、それ以外は保存済み画像 → オンライン画像 → 代表曲の順。
  String? collectionArtworkUrlFor(
    String? collectionId, {
    DownloadedCollectionGroupKind? groupKind,
    String? onlineArtworkUrl,
    Iterable<String?> memberArtworkUrls = const [],
  }) {
    final asset = groupKind?.artworkAsset;
    if (asset != null) return asset;
    if (collectionId == smartOfflineMixCollectionId) {
      return downloadMixArtworkAsset;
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

  /// Offline Mix を上限曲数 [maxTracks] まで保存したときの容量目安。
  ///
  /// 音質別の初期値に [smartEstimateBaselineWeight] 曲分の重みを持たせ、
  /// 保存済みの全曲の実測サイズと混ぜた平均を使う。保存の記録は音質を
  /// 持たないため、実測は音質で分けない。ライブラリのまとまりは全曲対象で、
  /// この目安には含まない。
  int estimateOfflineMixBytes({
    required int maxTracks,
    required bool highQuality,
  }) {
    final baseline = highQuality
        ? smartEstimateHighQualityTrackBytes
        : smartEstimateNormalQualityTrackBytes;
    var bytes = baseline * smartEstimateBaselineWeight;
    var weight = smartEstimateBaselineWeight;
    for (final rec in items.values) {
      if (rec.audioSizeBytes <= 0) continue;
      bytes += rec.totalSizeBytes;
      weight++;
    }
    return (bytes * maxTracks / weight).round();
  }

  /// スマートのまとまりに入っている保存済みの曲の数と容量。
  ///
  /// 複数のまとまりに入る曲は 1 回だけ数え、手動でも保存した曲を含める。
  /// 未保存・保存中の曲は含めない。
  ({int count, int bytes}) get smartUsage {
    var count = 0;
    var bytes = 0;
    for (final id in smartOwnedTrackIds) {
      final rec = items[id];
      if (rec == null) continue;
      count++;
      bytes += rec.totalSizeBytes;
    }
    return (count: count, bytes: bytes);
  }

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
    Set<String>? standaloneReservationIds,
    SmartDownloadSettings? smartSettings,
    Set<String>? smartExcludedCollectionIds,
    SmartDownloadHoldReason? smartHold,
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
      standaloneReservationIds:
          standaloneReservationIds ?? this.standaloneReservationIds,
      smartSettings: smartSettings ?? this.smartSettings,
      smartExcludedCollectionIds:
          smartExcludedCollectionIds ?? this.smartExcludedCollectionIds,
      smartHold: smartHold ?? this.smartHold,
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
