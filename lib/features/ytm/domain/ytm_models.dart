import '../../lyrics/domain/lyrics_models.dart';
import 'ytm_episode_models.dart';
import 'ytm_metadata_utils.dart';

/// YouTube Music の検索対象フィルタ。
enum YtmSearchFilter {
  all(params: null),
  songs(params: 'EgWKAQIIAWoKEAMQBBAJEAoQBQ%3D%3D'),
  videos(params: 'EgWKAQIQAWoKEAMQBBAJEAoQBQ%3D%3D'),
  albums(params: 'EgWKAQIYAWoKEAMQBBAJEAoQBQ%3D%3D'),
  artists(params: 'EgWKAQIgAWoKEAMQBBAJEAoQBQ%3D%3D'),
  playlists(params: 'EgeKAQQoAEABagoQAxAEEAkQCRAF');

  const YtmSearchFilter({required this.params});

  final String? params;
}

/// 項目の種類（移動先の振り分けに使う）。
enum YtmItemType {
  song,
  video,
  album,
  playlist,
  artist,
  unknown;

  static YtmItemType? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return null;
  }

  /// browseId の接頭辞から種類を推定する（pageType が無い旧データ用）。
  static YtmItemType? fromBrowseId(String? browseId) {
    final id = browseId?.trim() ?? '';
    if (id.isEmpty) return null;
    if (id.startsWith('UC') || id.startsWith('MPLAUC')) return artist;
    if (id.startsWith('MPRE')) return album;
    if (id.startsWith('VL') || id.startsWith('PL') || id.startsWith('RD')) {
      return playlist;
    }
    return null;
  }
}

/// Raw `musicVideoType` reported by InnerTube watch endpoints.
enum YtmMusicVideoType {
  atv,
  omv,
  ugc,
  officialSourceMusic,
  podcastEpisode,
  unknown;

  /// Parses an InnerTube `musicVideoType` wire string.
  static YtmMusicVideoType? fromRaw(String? raw) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    return switch (value) {
      'MUSIC_VIDEO_TYPE_ATV' => atv,
      'MUSIC_VIDEO_TYPE_OMV' => omv,
      'MUSIC_VIDEO_TYPE_UGC' => ugc,
      'MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC' => officialSourceMusic,
      'MUSIC_VIDEO_TYPE_PODCAST_EPISODE' => podcastEpisode,
      _ => unknown,
    };
  }

  /// Parses either a serialized enum name or an InnerTube wire string.
  static YtmMusicVideoType? tryParse(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    for (final value in values) {
      if (value.name == trimmed) return value;
    }
    if (trimmed.startsWith('MUSIC_VIDEO_TYPE_')) {
      return fromRaw(trimmed);
    }
    return null;
  }
}

/// 曲やアーティストから自動生成されるミックス（ラジオ）の playlistId を返す。
///
/// `RDAMVM<videoId>` のようなミックスは browse で中身を取得できない（常に空）ため、
/// プレイリスト画面へは遷移させず、再生で扱う。`RDCLAK` で始まる公式の
/// 固定プレイリストは browse できるので対象外。先頭の `VL` は取り除いて判定する。
String? ytmDynamicMixPlaylistId(String? id) {
  var value = id?.trim() ?? '';
  if (value.startsWith('VL')) value = value.substring(2);
  if (!value.startsWith('RD') || value.startsWith('RDCLAK')) return null;
  return value;
}

/// ポッドキャストのエピソード参照（`MPED<videoId>`）から videoId を取り出す（#97）。
///
/// アーティストページの「動画」棚の項目は、エピソードページ
/// （`MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE`）への browse 参照で返ることがある。
/// The item stays a playable track; the page itself is opened through
/// [YtmTrack.episodeDetailBrowseId] (#159).
String? ytmPodcastEpisodeVideoId(String? browseId) {
  const prefix = 'MPED';
  final id = browseId?.trim() ?? '';
  if (!id.startsWith(prefix)) return null;
  final videoId = id.substring(prefix.length);
  return videoId.length == 11 ? videoId : null;
}

/// ポッドキャスト番組の参照（`MPSP<playlistId>`）を、中身を取得できる
/// プレイリストの browseId（`VL<playlistId>`）に置き換える（#97）。
///
/// Pins and downloads identify a show by this playlist ID. The show page is
/// opened with [ytmPodcastShowBrowseId] instead (#159).
String? ytmPodcastShowPlaylistBrowseId(String? browseId) {
  const prefix = 'MPSP';
  final id = browseId?.trim() ?? '';
  if (!id.startsWith(prefix)) return null;
  final playlistId = id.substring(prefix.length);
  return playlistId.isEmpty ? null : 'VL$playlistId';
}

/// The show page ID (`MPSP<playlistId>`) for a show's playlist ID.
String ytmPodcastShowBrowseId(String playlistBrowseId) {
  final id = playlistBrowseId.trim();
  if (id.startsWith('MPSP')) return id;
  return 'MPSP${id.startsWith('VL') ? id.substring(2) : id}';
}

/// 曲のミックス（`RDAMVM<videoId>`）から起点の曲の videoId を取り出す。
String? ytmMixSeedVideoId(String? playlistId) {
  const prefix = 'RDAMVM';
  final id = ytmDynamicMixPlaylistId(playlistId);
  if (id == null || !id.startsWith(prefix)) return null;
  final seed = id.substring(prefix.length);
  return seed.length == 11 ? seed : null;
}

/// 棚が「曲のミックス」か。全項目が曲で、どれも自分のミックスを再生先に持つ時だけ true。
///
/// 見出しの文言では判定しない（言語で変わるため）。
bool ytmIsSongMixShelf(List<YtmTrack> items) =>
    items.isNotEmpty && items.every((t) => t.playsOwnMix);

/// ホームで選んだ項目を、ミックスの曲群をキューにして再生するか（#81）。
///
/// ミックス項目と「曲のミックス」棚の曲だけが対象。それ以外のホームの曲は
/// 選んだ 1 曲だけの明示キュー（続きは自動再生）のまま。
bool ytmShouldQueueMix(YtmTrack item, {required bool inSongMixShelf}) =>
    item.isMixReference || (inSongMixShelf && item.playsOwnMix);

/// アーティスト画面で、選んだ 1 曲だけを明示キューにする棚か（#115）。
///
/// 対象は「トップソング」棚（曲一覧として返る棚）と「動画」棚だけ。
/// 「動画」棚の項目はエピソードページ参照で返ることがあり、項目種別では
/// ポッドキャストのエピソード棚と区別できないため、棚タイトルで判定する。
/// InnerTube リクエストは `hl: ja` 固定で、棚タイトルは表示言語によらず
/// 日本語で返る（英語表記は念のための併記）。アルバム・シングル・
/// プレイリスト・ポッドキャスト等の棚は従来どおり棚全体がキューになる。
bool ytmIsArtistSingleTrackShelf(YtmShelf shelf) {
  if (shelf.isTrackList) return true;
  return switch (shelf.title.trim()) {
    '動画' || 'Videos' || 'トップソング' || '人気曲' || 'Top songs' => true,
    _ => false,
  };
}

/// Whether this is the artist page's "Videos" shelf, whose episode-treated
/// items keep playing directly instead of opening the detail page (#159).
bool ytmIsArtistVideoShelf(YtmShelf shelf) =>
    !shelf.isEpisodeShelf &&
    switch (shelf.title.trim()) {
      '動画' || 'Videos' => true,
      _ => false,
    };

/// アーティストへの参照（表示名と browseId）。
class YtmArtistRef {
  const YtmArtistRef({required this.name, this.browseId});

  /// 壊れた値は null にする。
  static YtmArtistRef? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    if (name is! String || name.trim().isEmpty) return null;
    final id = raw['browseId'];
    return YtmArtistRef(
      name: name.trim(),
      browseId: id is String && id.trim().isNotEmpty ? id.trim() : null,
    );
  }

  final String name;
  final String? browseId;

  bool get hasPage => browseId?.isNotEmpty ?? false;

  Map<String, dynamic> toJson() => {
    'name': name,
    if (browseId != null) 'browseId': browseId,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmArtistRef && name == other.name && browseId == other.browseId;

  @override
  int get hashCode => Object.hash(name, browseId);
}

bool _artistListEquals(List<YtmArtistRef> a, List<YtmArtistRef> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// ライブ配信の種類（一覧の LIVE バッジから判定）。
enum YtmLiveKind {
  /// ライブ配信ではない（通常の曲・動画・収録済みのライブ映像）。
  none,

  /// ステーション（チャンネルごとの無限 MV ライブ配信）。
  station,

  /// ステーション以外の配信中ライブ。
  live;

  /// 保存値から復元する。項目が無い旧データ・知らない値は [none]。
  static YtmLiveKind fromJson(Object? raw) {
    for (final kind in values) {
      if (kind.name == raw) return kind;
    }
    return none;
  }
}

/// YouTube Music の楽曲・アルバム・プレイリスト項目。
class YtmTrack {
  const YtmTrack({
    required this.videoId,
    required this.title,
    required this.artist,
    this.album,
    this.durationSeconds,
    this.artworkUrl,
    this.browseId,
    this.playlistId,
    this.subtitle,
    this._itemType,
    this.musicVideoType,
    this.artists = const [],
    this.albumBrowseId,
    bool albumVerified = false,
    this.itemCount,
    this.setVideoId,
    this.isPinned = false,
    this.pinFeedbackToken,
    this.unpinFeedbackToken,
    this.notInterestedToken,
    this.isExplicit = false,
    this.liveKind = YtmLiveKind.none,
    this.episodeBrowseId,
    this.isPodcastShow = false,
    this.likeCount,
  }) : albumVerified = album != null && albumVerified;

  factory YtmTrack.fromJson(Map<String, dynamic> json) {
    final rawArtists = json['artists'];
    final albumId = json['albumBrowseId'];
    final count = json['itemCount'];
    final browseId = json['browseId'] as String?;
    final episodeId = json['episodeBrowseId'];
    var videoId = (json['videoId'] as String? ?? '').trim();
    if (videoId.isEmpty) {
      // 旧データのミックス項目は videoId を持たないため、ID から補う。
      videoId = ytmMixSeedVideoId(browseId) ?? '';
    }
    final itemType = YtmItemType.tryParse(json['itemType']);
    final resolvedAlbumBrowseId = albumId is String && albumId.isNotEmpty
        ? albumId
        : null;
    final subtitle = json['subtitle'] as String?;
    final rawAlbumVerified = json['albumVerified'] == true;
    final sanitizedAlbum = ytmSanitizePersistedAlbum(
      json['album'] as String?,
      albumBrowseId: resolvedAlbumBrowseId,
      albumVerified: rawAlbumVerified,
      isVideo: itemType == YtmItemType.video,
      subtitle: subtitle,
    );
    return YtmTrack(
      itemType: itemType,
      musicVideoType: YtmMusicVideoType.tryParse(json['musicVideoType']),
      artists: [
        if (rawArtists is List)
          for (final raw in rawArtists) ?YtmArtistRef.tryFromJson(raw),
      ],
      albumBrowseId: resolvedAlbumBrowseId,
      albumVerified: sanitizedAlbum != null && rawAlbumVerified,
      itemCount: count is String && count.isNotEmpty ? count : null,
      videoId: videoId,
      title: (json['title'] as String? ?? '').trim(),
      artist: (json['artist'] as String? ?? '').trim(),
      album: sanitizedAlbum,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
      artworkUrl: json['artworkUrl'] as String?,
      browseId: browseId,
      playlistId: json['playlistId'] as String?,
      subtitle: subtitle,
      isExplicit: json['isExplicit'] == true,
      liveKind: YtmLiveKind.fromJson(json['liveKind']),
      episodeBrowseId: episodeId is String && episodeId.isNotEmpty
          ? episodeId
          : null,
      isPodcastShow: json['isPodcastShow'] == true,
    );
  }

  final String videoId;
  final String title;
  final String artist;
  final String? album;
  final int? durationSeconds;
  final String? artworkUrl;
  final String? browseId;
  final String? playlistId;
  final String? subtitle;
  final YtmItemType? _itemType;

  /// Raw `musicVideoType` from InnerTube (null for collections or legacy data).
  final YtmMusicVideoType? musicVideoType;

  /// 曲のアーティスト（複数可）。ID が無い旧データでは空。
  final List<YtmArtistRef> artists;

  /// 曲が収録されているアルバム（シングル）の browseId。
  final String? albumBrowseId;

  /// Whether [album] came from an explicit album link (`MUSIC_PAGE_TYPE_ALBUM`)
  /// or an album screen header (persisted only when true; always false when
  /// [album] is null).
  final bool albumVerified;

  /// コレクションの曲数の表示文字列（公式が返す時だけ）。
  final String? itemCount;

  /// Transient like count parsed from a live subtitle (fallback only; never
  /// persisted in JSON).
  final int? likeCount;

  /// プレイリスト内の行 ID（並べ替え・削除用）。一時的な値なので保存しない。
  final String? setVideoId;

  /// YouTube Music サーバー上のピン留め状態（Speed Dial / Listen Again）。一時的な値。
  final bool isPinned;

  /// YouTube Music サーバー上でピン留めするための feedbackToken。一時的な値。
  final String? pinFeedbackToken;

  /// YouTube Music サーバー上でピン留め解除するための feedbackToken。一時的な値。
  final String? unpinFeedbackToken;

  /// Feedback token of "Not interested". Transient like the pin tokens.
  final String? notInterestedToken;

  /// YouTube Music の Explicit（E マーク）バッジが付いているか。
  final bool isExplicit;

  /// ライブ配信の種類。ライブ配信（[isLiveStream]）は曲用プレイヤーではなく
  /// ステーション専用プレイヤーで再生する。
  final YtmLiveKind liveKind;

  /// Episode page reference (`MPED<videoId>`). [browseId] stays null so the
  /// item is still a playable track everywhere else.
  final String? episodeBrowseId;

  /// Whether this playlist reference is a podcast show.
  final bool isPodcastShow;

  /// Whether YouTube Music treats this item as an episode, not a song.
  bool get isEpisode =>
      isPlayable &&
      (episodeBrowseId != null ||
          musicVideoType == YtmMusicVideoType.podcastEpisode);

  /// The episode page to open, or null when this is not an episode.
  String? get episodeDetailBrowseId =>
      isEpisode ? (episodeBrowseId ?? 'MPED$videoId') : null;

  /// ステーションまたは配信中ライブか。
  bool get isLiveStream => liveKind != YtmLiveKind.none;

  /// ステーションか。
  bool get isStation => liveKind == YtmLiveKind.station;

  /// Whether this track is an official music video (`MUSIC_VIDEO_TYPE_OMV`).
  bool get isOfficialMusicVideo => musicVideoType == YtmMusicVideoType.omv;

  /// Whether this track represents an audio song (`ATV` or legacy `song`).
  bool get isSongTrack =>
      musicVideoType == YtmMusicVideoType.atv ||
      (musicVideoType == null && itemType == YtmItemType.song);

  /// Whether this track represents a video item (any non-`ATV` video type).
  bool get isVideoTrack =>
      (musicVideoType != null && musicVideoType != YtmMusicVideoType.atv) ||
      (musicVideoType == null && itemType == YtmItemType.video);

  /// サーバー同期ピン留め用のトークンを持つか。
  bool get hasPinFeedbackTokens =>
      (pinFeedbackToken?.isNotEmpty ?? false) ||
      (unpinFeedbackToken?.isNotEmpty ?? false);

  /// 項目の種類。解析時に分からなかった場合は browseId から推定する。
  YtmItemType get itemType =>
      _itemType ??
      YtmItemType.fromBrowseId(browseId) ??
      (browseId?.isNotEmpty ?? false ? YtmItemType.unknown : YtmItemType.song);

  bool get isArtist => itemType == YtmItemType.artist;

  /// アルバムやプレイリスト等のコレクション参照項目かどうか。
  ///
  /// 起点の曲が分かるミックスは、空のプレイリスト画面を開かないよう
  /// コレクションとして扱わず、曲として再生する。
  bool get isCollection =>
      (browseId?.isNotEmpty ?? false) &&
      !(videoId.isNotEmpty && ytmDynamicMixPlaylistId(browseId) != null);

  /// その曲自身のミックス（`RDAMVM<videoId>`）を再生先に持つ曲か。
  bool get playsOwnMix =>
      isPlayable && ytmMixSeedVideoId(playlistId) == videoId;

  /// ミックスへの参照を曲として扱っている項目か（browseId が自動生成ミックス）。
  bool get isMixReference =>
      isPlayable && ytmDynamicMixPlaylistId(browseId) != null;

  /// 次の画面（アルバム・プレイリスト）へ遷移する項目か。遷移アイコンの表示に使う。
  bool get opensCollectionPage =>
      isCollection &&
      (itemType == YtmItemType.album || itemType == YtmItemType.playlist);

  /// 直接再生可能な単曲の videoId を持つか（コレクション項目は除外）。
  bool get isPlayable => !isCollection && videoId.isNotEmpty;

  /// 再生時間（例: "3:54"）の文字列表現。
  String? get formattedDuration {
    final sec = durationSeconds;
    if (sec == null || sec <= 0) {
      return null;
    }
    final hours = sec ~/ 3600;
    final minutes = (sec % 3600) ~/ 60;
    final seconds = sec % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  LyricsQuery toLyricsQuery() {
    return LyricsQuery(
      videoId: videoId,
      title: title,
      artist: artist,
      album: album,
      durationSeconds: durationSeconds,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'videoId': videoId,
      'title': title,
      'artist': artist,
      if (album != null) 'album': album,
      if (durationSeconds != null) 'durationSeconds': durationSeconds,
      if (artworkUrl != null) 'artworkUrl': artworkUrl,
      if (browseId != null) 'browseId': browseId,
      if (playlistId != null) 'playlistId': playlistId,
      if (subtitle != null) 'subtitle': subtitle,
      if (_itemType != null) 'itemType': _itemType.name,
      if (musicVideoType != null) 'musicVideoType': musicVideoType!.name,
      if (artists.isNotEmpty) 'artists': [for (final a in artists) a.toJson()],
      if (albumBrowseId != null) 'albumBrowseId': albumBrowseId,
      if (albumVerified && album != null) 'albumVerified': true,
      if (itemCount != null) 'itemCount': itemCount,
      if (isExplicit) 'isExplicit': true,
      if (liveKind != YtmLiveKind.none) 'liveKind': liveKind.name,
      if (episodeBrowseId != null) 'episodeBrowseId': episodeBrowseId,
      if (isPodcastShow) 'isPodcastShow': true,
    };
  }

  YtmTrack copyWith({
    String? videoId,
    String? title,
    String? artist,
    String? album,
    bool clearAlbum = false,
    int? durationSeconds,
    bool clearDurationSeconds = false,
    String? artworkUrl,
    String? browseId,
    String? playlistId,
    String? subtitle,
    YtmItemType? itemType,
    YtmMusicVideoType? musicVideoType,
    List<YtmArtistRef>? artists,
    String? albumBrowseId,
    bool? albumVerified,
    String? itemCount,
    String? setVideoId,
    bool? isPinned,
    String? pinFeedbackToken,
    String? unpinFeedbackToken,
    String? notInterestedToken,
    bool? isExplicit,
    YtmLiveKind? liveKind,
    String? episodeBrowseId,
    bool? isPodcastShow,
    int? likeCount,
    bool clearLikeCount = false,
  }) {
    final nextAlbum = clearAlbum ? null : (album ?? this.album);
    final nextAlbumVerified = (clearAlbum || nextAlbum == null)
        ? false
        : (albumVerified ?? this.albumVerified);
    return YtmTrack(
      episodeBrowseId: episodeBrowseId ?? this.episodeBrowseId,
      isPodcastShow: isPodcastShow ?? this.isPodcastShow,
      liveKind: liveKind ?? this.liveKind,
      itemType: itemType ?? _itemType,
      musicVideoType: musicVideoType ?? this.musicVideoType,
      artists: artists ?? this.artists,
      albumBrowseId: albumBrowseId ?? this.albumBrowseId,
      albumVerified: nextAlbumVerified,
      itemCount: itemCount ?? this.itemCount,
      setVideoId: setVideoId ?? this.setVideoId,
      isPinned: isPinned ?? this.isPinned,
      pinFeedbackToken: pinFeedbackToken ?? this.pinFeedbackToken,
      unpinFeedbackToken: unpinFeedbackToken ?? this.unpinFeedbackToken,
      notInterestedToken: notInterestedToken ?? this.notInterestedToken,
      isExplicit: isExplicit ?? this.isExplicit,
      likeCount: clearLikeCount ? null : (likeCount ?? this.likeCount),
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: nextAlbum,
      durationSeconds: clearDurationSeconds
          ? null
          : (durationSeconds ?? this.durationSeconds),
      artworkUrl: artworkUrl ?? this.artworkUrl,
      browseId: browseId ?? this.browseId,
      playlistId: playlistId ?? this.playlistId,
      subtitle: subtitle ?? this.subtitle,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmTrack &&
          runtimeType == other.runtimeType &&
          videoId == other.videoId &&
          title == other.title &&
          artist == other.artist &&
          album == other.album &&
          durationSeconds == other.durationSeconds &&
          artworkUrl == other.artworkUrl &&
          browseId == other.browseId &&
          playlistId == other.playlistId &&
          subtitle == other.subtitle &&
          _itemType == other._itemType &&
          musicVideoType == other.musicVideoType &&
          albumBrowseId == other.albumBrowseId &&
          albumVerified == other.albumVerified &&
          itemCount == other.itemCount &&
          isExplicit == other.isExplicit &&
          liveKind == other.liveKind &&
          episodeBrowseId == other.episodeBrowseId &&
          isPodcastShow == other.isPodcastShow &&
          _artistListEquals(artists, other.artists);

  @override
  int get hashCode => Object.hash(
    videoId,
    title,
    artist,
    album,
    durationSeconds,
    artworkUrl,
    browseId,
    playlistId,
    subtitle,
    _itemType,
    musicVideoType,
    albumBrowseId,
    albumVerified,
    itemCount,
    isExplicit,
    liveKind,
    episodeBrowseId,
    isPodcastShow,
    Object.hashAll(artists),
  );
}

/// Explicit 非表示設定が有効な場合に、再生可能な Explicit 曲を除外する。
List<YtmTrack> filterExplicitTracks(
  List<YtmTrack> tracks, {
  required bool hideExplicit,
}) {
  if (!hideExplicit) return tracks;
  return [
    for (final t in tracks)
      if (!(t.isExplicit && t.isPlayable)) t,
  ];
}

/// Explicit 非表示設定が有効な場合に、棚内の再生可能な Explicit 曲を除外する。
List<YtmShelf> filterExplicitShelves(
  List<YtmShelf> shelves, {
  required bool hideExplicit,
}) {
  if (!hideExplicit) return shelves;
  final result = <YtmShelf>[];
  for (final shelf in shelves) {
    final items = filterExplicitTracks(shelf.items, hideExplicit: true);
    if (items.isEmpty) continue;
    result.add(shelf.withItems(items));
  }
  return result;
}

/// アルバム・プレイリスト画面の見出し。
class YtmCollectionHeader {
  const YtmCollectionHeader({
    this.title,
    this.subtitle,
    this.secondSubtitle,
    this.description,
    this.artworkUrl,
    this.artists = const [],
    this.isEditable = false,
    this.privacy,
    this.audioPlaylistId,
  });

  final String? title;

  /// 種類・年など（例「アルバム • 2024」）。
  final String? subtitle;

  /// 曲数と時間（例「12 曲 • 48 分」）。公式が返す時だけ。
  final String? secondSubtitle;
  final String? description;
  final String? artworkUrl;

  /// 見出しのアーティスト（アルバムの作者）。
  final List<YtmArtistRef> artists;

  /// 自分のプレイリスト（編集できる見出し）か。
  final bool isEditable;

  /// 公開設定（PRIVATE / UNLISTED / PUBLIC）。編集できる見出しの時だけ。
  final String? privacy;

  /// アルバムの再生リスト ID（`OLAK5uy_…`）。ライブラリへの保存に使う。
  final String? audioPlaylistId;
}

/// アルバム・プレイリスト画面の内容（見出し＋曲／カード）。
class YtmCollectionPage {
  const YtmCollectionPage({
    required this.header,
    required this.items,
    this.isComplete = true,
    this.isTruncated = false,
  });

  final YtmCollectionHeader header;
  final List<YtmTrack> items;

  /// 続きの読み込みが終わったか。
  final bool isComplete;

  /// 続きが残ったまま終えたか（上限・続きの取得失敗・同じ続きの繰り返し）。
  final bool isTruncated;

  YtmCollectionPage copyWith({
    List<YtmTrack>? items,
    bool? isComplete,
    bool? isTruncated,
  }) => YtmCollectionPage(
    header: header,
    items: items ?? this.items,
    isComplete: isComplete ?? this.isComplete,
    isTruncated: isTruncated ?? this.isTruncated,
  );
}

/// Home / Explore / Related 画面を構成するシェルフ（棚）。
class YtmShelf {
  const YtmShelf({
    required this.title,
    required this.items,
    this.browseId,
    this.browseParams,
    this.isTrackList = false,
    this.episodes = const [],
  });

  /// A shelf of episodes, whose [items] are the tracks of [episodes].
  YtmShelf.ofEpisodes({
    required this.title,
    required this.episodes,
    this.browseId,
    this.browseParams,
  }) : items = [for (final e in episodes) e.track],
       isTrackList = false;

  factory YtmShelf.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final parsedItems = <YtmTrack>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is Map<String, dynamic>) {
          parsedItems.add(YtmTrack.fromJson(entry));
        } else if (entry is Map) {
          parsedItems.add(YtmTrack.fromJson(Map<String, dynamic>.from(entry)));
        }
      }
    }
    return YtmShelf(
      title: (json['title'] as String? ?? '').trim(),
      items: parsedItems,
      browseId: json['browseId'] as String?,
      browseParams: json['browseParams'] as String?,
      isTrackList: json['isTrackList'] == true,
      episodes: _episodesFromJson(json['episodes'], parsedItems),
    );
  }

  /// Restores the episode details. Older data has none; details that do not
  /// line up with [items] are dropped so the shelf is shown as a plain one.
  static List<YtmEpisode> _episodesFromJson(Object? raw, List<YtmTrack> items) {
    if (raw is! List || raw.length != items.length) return const [];
    final result = <YtmEpisode>[];
    for (var i = 0; i < raw.length; i++) {
      final episode = YtmEpisode.tryFromExtrasJson(raw[i], items[i]);
      if (episode == null) return const [];
      result.add(episode);
    }
    return result;
  }

  final String title;
  final List<YtmTrack> items;
  final String? browseId;
  final String? browseParams;

  /// 曲の一覧として表示する棚か（アーティスト画面の人気曲など）。
  final bool isTrackList;

  /// Episode details for each of [items], in the same order. Empty for every
  /// other kind of shelf.
  final List<YtmEpisode> episodes;

  bool get isEpisodeShelf => episodes.isNotEmpty;

  /// Whether this is the "Listen together" shelf, which holds the stations.
  /// Requests always use `hl: ja`; the English title is only a safeguard.
  bool get isListenTogether {
    final name = title.trim().toLowerCase();
    return name.contains('一緒に聴く') || name.contains('listen together');
  }

  /// Copies this shelf with other items, usually a subset, keeping everything
  /// else. Episode details follow the order of [newItems] and are dropped when
  /// one of them has none.
  YtmShelf withItems(List<YtmTrack> newItems) {
    final byId = {for (final e in episodes) e.track.videoId: e};
    final kept = [for (final t in newItems) ?byId[t.videoId]];
    return YtmShelf(
      title: title,
      items: newItems,
      browseId: browseId,
      browseParams: browseParams,
      isTrackList: isTrackList,
      episodes: kept.length == newItems.length ? kept : const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      'items': [for (final item in items) item.toJson()],
      if (browseId != null) 'browseId': browseId,
      if (browseParams != null) 'browseParams': browseParams,
      if (isTrackList) 'isTrackList': true,
      if (episodes.isNotEmpty)
        'episodes': [for (final e in episodes) e.toExtrasJson()],
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmShelf &&
          runtimeType == other.runtimeType &&
          isTrackList == other.isTrackList &&
          title == other.title &&
          browseId == other.browseId &&
          browseParams == other.browseParams &&
          _listEquals(items, other.items) &&
          _listEquals(episodes, other.episodes);

  @override
  int get hashCode => Object.hash(
    title,
    browseId,
    browseParams,
    isTrackList,
    Object.hashAll(items),
    Object.hashAll(episodes),
  );
}

/// Official song/video counterpart entry parsed from a `next` response wrapper.
class YtmCounterpartPair {
  const YtmCounterpartPair({
    required this.primaryVideoId,
    required this.counterpart,
    this.rawOffsetMs = 0,
  });

  final String primaryVideoId;
  final YtmTrack counterpart;

  /// `counterpartVideoStartTimeMilliseconds - primaryVideoStartTimeMilliseconds`.
  final int rawOffsetMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmCounterpartPair &&
          primaryVideoId == other.primaryVideoId &&
          counterpart == other.counterpart &&
          rawOffsetMs == other.rawOffsetMs;

  @override
  int get hashCode => Object.hash(primaryVideoId, counterpart, rawOffsetMs);
}

/// `next` エンドポイントから得られるキューと周辺タブ参照。
class YtmWatchNextResult {
  const YtmWatchNextResult({
    required this.queue,
    this.lyricsBrowseId,
    this.relatedBrowseId,
    this.playlistId,
    this.counterpartsByPrimaryId = const {},
    this.panelPrimaryVideoIds = const {},
    this.wrappedPrimaryVideoIds = const {},
    this.panelHasCounterpartSupport = false,
    this.likeCount,
  });

  final List<YtmTrack> queue;
  final String? lyricsBrowseId;
  final String? relatedBrowseId;
  final String? playlistId;
  final Map<String, YtmCounterpartPair> counterpartsByPrimaryId;
  final Set<String> panelPrimaryVideoIds;
  final Set<String> wrappedPrimaryVideoIds;
  final bool panelHasCounterpartSupport;

  /// Exact numeric like count extracted from `likeCountEntity` when present in
  /// the watch-next overlay response.
  final int? likeCount;
}

/// `player` エンドポイントから解決された直接再生可能ストリーム。
class YtmStreamInfo {
  const YtmStreamInfo({
    required this.videoId,
    required this.url,
    required this.mimeType,
    required this.bitrate,
    this.durationSeconds,
    this.durationMs,
    this.hlsUrl,
    this.fallbackUrl,
    this.expiresAt,
    this.isHls = false,
    this.isLive = false,
    this.hasVideo = false,
    this.videoWidth,
    this.videoHeight,
    this.decipherMs,
    this.headers = const {},
  });

  final String videoId;
  final String url;
  final String mimeType;
  final int bitrate;
  final int? durationSeconds;
  final int? durationMs;
  final String? hlsUrl;
  final String? fallbackUrl;
  final DateTime? expiresAt;
  final bool isHls;

  /// 配信中のライブ（`videoDetails.isLive`）か。長さを持たない。
  final bool isLive;

  /// Whether this stream carries a video track. Verified for songs, assumed
  /// for live broadcasts.
  final bool hasVideo;

  /// Video width in pixels when known.
  final int? videoWidth;

  /// Video height in pixels when known.
  final int? videoHeight;

  /// Runtime-only signature/n decipher duration in ms (not persisted).
  final int? decipherMs;
  final Map<String, String> headers;

  int get effectiveDurationMs => (durationMs != null && durationMs! > 0)
      ? durationMs!
      : ((durationSeconds ?? 0) > 0 ? durationSeconds! * 1000 : 0);

  bool get isExpired {
    final exp = expiresAt;
    if (exp == null) {
      return false;
    }
    return DateTime.now().isAfter(exp.subtract(const Duration(minutes: 1)));
  }
}

/// YouTube Music 公式歌詞の取得結果。
class YtmOfficialLyricsData {
  const YtmOfficialLyricsData({required this.text, this.sourceFooter});

  final String text;
  final String? sourceFooter;
}

/// サインイン中の YouTube Music アカウントプロフィール。
class YtmAccountInfo {
  const YtmAccountInfo({required this.name, this.handle, this.avatarUrl});

  final String name;
  final String? handle;
  final String? avatarUrl;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 再生を始めるための watch エンドポイント（シャッフル・ラジオ）。
class YtmWatchTarget {
  const YtmWatchTarget({this.videoId, this.playlistId, this.params});

  final String? videoId;
  final String? playlistId;
  final String? params;

  bool get isValid =>
      (videoId?.isNotEmpty ?? false) || (playlistId?.isNotEmpty ?? false);
}

/// ライブラリのソート選択肢（公式の continuation 付きの並び替え）。
class YtmLibrarySortOption {
  const YtmLibrarySortOption({
    required this.label,
    this.continuationToken,
    this.isSelected = false,
  });

  final String label;
  final String? continuationToken;
  final bool isSelected;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmLibrarySortOption &&
          label == other.label &&
          continuationToken == other.continuationToken &&
          isSelected == other.isSelected;

  @override
  int get hashCode => Object.hash(label, continuationToken, isSelected);
}

/// ライブラリ画面（FEmusic_library_landing / 各フィルタタブ）の取得結果。
class YtmLibraryPage {
  const YtmLibraryPage({
    this.items = const [],
    this.shelves = const [],
    this.sortOptions = const [],
  });

  final List<YtmTrack> items;
  final List<YtmShelf> shelves;
  final List<YtmLibrarySortOption> sortOptions;
}

/// アーティストのチャンネル登録情報。
class YtmArtistSubscription {
  const YtmArtistSubscription({
    required this.channelId,
    required this.subscribed,
    this.subscriberCountText,
  });

  final String channelId;
  final bool subscribed;
  final String? subscriberCountText;

  YtmArtistSubscription copyWith({
    String? channelId,
    bool? subscribed,
    String? subscriberCountText,
  }) {
    return YtmArtistSubscription(
      channelId: channelId ?? this.channelId,
      subscribed: subscribed ?? this.subscribed,
      subscriberCountText: subscriberCountText ?? this.subscriberCountText,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmArtistSubscription &&
          channelId == other.channelId &&
          subscribed == other.subscribed &&
          subscriberCountText == other.subscriberCountText;

  @override
  int get hashCode => Object.hash(channelId, subscribed, subscriberCountText);
}

/// アーティスト画面の新曲・注目カード（IOS_MUSIC のハイライト枠）。
class YtmArtistHighlight {
  const YtmArtistHighlight({
    required this.title,
    this.subtitle,
    this.thumbnailUrl,
    required this.browseId,
    this.browseParams,
    required this.itemType,
  });

  final String title;
  final String? subtitle;
  final String? thumbnailUrl;
  final String browseId;
  final String? browseParams;
  final YtmItemType itemType;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmArtistHighlight &&
          title == other.title &&
          subtitle == other.subtitle &&
          thumbnailUrl == other.thumbnailUrl &&
          browseId == other.browseId &&
          browseParams == other.browseParams &&
          itemType == other.itemType;

  @override
  int get hashCode => Object.hash(
    title,
    subtitle,
    thumbnailUrl,
    browseId,
    browseParams,
    itemType,
  );
}

/// アーティスト画面の内容。
class YtmArtistPage {
  const YtmArtistPage({
    required this.name,
    this.artworkUrl,
    this.description,
    this.monthlyAudienceText,
    this.subscription,
    this.shuffle,
    this.radio,
    this.shelves = const [],
  });

  final String name;
  final String? artworkUrl;
  final String? description;
  final String? monthlyAudienceText;
  final YtmArtistSubscription? subscription;
  final YtmWatchTarget? shuffle;
  final YtmWatchTarget? radio;
  final List<YtmShelf> shelves;

  YtmArtistPage copyWith({
    String? name,
    String? artworkUrl,
    String? description,
    String? monthlyAudienceText,
    YtmArtistSubscription? subscription,
    YtmWatchTarget? shuffle,
    YtmWatchTarget? radio,
    List<YtmShelf>? shelves,
  }) {
    return YtmArtistPage(
      name: name ?? this.name,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      description: description ?? this.description,
      monthlyAudienceText: monthlyAudienceText ?? this.monthlyAudienceText,
      subscription: subscription ?? this.subscription,
      shuffle: shuffle ?? this.shuffle,
      radio: radio ?? this.radio,
      shelves: shelves ?? this.shelves,
    );
  }
}

/// 曲のクレジット1件（役割と名前の一覧）。
class YtmSongCredit {
  const YtmSongCredit({required this.role, required this.names});

  final String role;
  final List<String> names;
}

/// One page of YouTube Music search results with its optional next-page token.
class YtmSearchPage {
  const YtmSearchPage({this.items = const [], this.continuation});

  final List<YtmTrack> items;
  final String? continuation;
}
