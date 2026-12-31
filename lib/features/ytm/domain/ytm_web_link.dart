import 'ytm_models.dart';

/// Result of parsing the browser's initial URL for the web edition.
sealed class YtmWebLinkParseResult {
  const YtmWebLinkParseResult();
}

/// Normal app entry (`/`, `/index.html`, or an existing app route / `/#/...`).
final class YtmWebLinkNone extends YtmWebLinkParseResult {
  const YtmWebLinkNone();
}

/// An unrecognized, malformed, or unsupported link path; fall back to Home.
final class YtmWebLinkUnsupported extends YtmWebLinkParseResult {
  const YtmWebLinkUnsupported();
}

/// A recognized YouTube / YouTube Music link target.
final class YtmWebLinkMatched extends YtmWebLinkParseResult {
  const YtmWebLinkMatched(this.target);

  final YtmWebLinkTarget target;
}

/// Kind of link that requires `navigation/resolve_url` before opening.
enum YtmWebLinkResolveKind { handle, albumPlaylist }

/// Concrete destination extracted from a web link.
sealed class YtmWebLinkTarget {
  const YtmWebLinkTarget();
}

/// Song or video target (`/watch?v=`, `/<id>`, `/shorts/<id>`, `/live/<id>`, `/embed/<id>`).
final class YtmWebLinkSong extends YtmWebLinkTarget {
  const YtmWebLinkSong({
    required this.videoId,
    this.playlistId,
    this.startSeconds = 0,
  });

  final String videoId;

  /// Shareable playlist ID without any leading `VL` prefix, ready for `watch-next`.
  final String? playlistId;

  /// Start offset in whole seconds (`0` when unset or invalid).
  final int startSeconds;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmWebLinkSong &&
          videoId == other.videoId &&
          playlistId == other.playlistId &&
          startSeconds == other.startSeconds;

  @override
  int get hashCode => Object.hash(videoId, playlistId, startSeconds);
}

/// Album or playlist target opened on `/browse`.
final class YtmWebLinkCollection extends YtmWebLinkTarget {
  const YtmWebLinkCollection({required this.browseId, required this.itemType});

  final String browseId;
  final YtmItemType itemType;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmWebLinkCollection &&
          browseId == other.browseId &&
          itemType == other.itemType;

  @override
  int get hashCode => Object.hash(browseId, itemType);
}

/// Artist target opened on `/artist`.
final class YtmWebLinkArtist extends YtmWebLinkTarget {
  const YtmWebLinkArtist({required this.browseId});

  final String browseId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmWebLinkArtist && browseId == other.browseId;

  @override
  int get hashCode => browseId.hashCode;
}

/// Podcast show target opened on `/podcast`.
final class YtmWebLinkPodcastShow extends YtmWebLinkTarget {
  const YtmWebLinkPodcastShow({required this.browseId});

  /// Playlist browse ID (`VL<playlistId>`) matching [YtmPodcastShowRouteArgs].
  final String browseId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmWebLinkPodcastShow && browseId == other.browseId;

  @override
  int get hashCode => browseId.hashCode;
}

/// Podcast episode target opened on `/episode`.
final class YtmWebLinkPodcastEpisode extends YtmWebLinkTarget {
  const YtmWebLinkPodcastEpisode({
    required this.videoId,
    required this.episodeBrowseId,
  });

  final String videoId;
  final String episodeBrowseId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmWebLinkPodcastEpisode &&
          videoId == other.videoId &&
          episodeBrowseId == other.episodeBrowseId;

  @override
  int get hashCode => Object.hash(videoId, episodeBrowseId);
}

/// Target that must be resolved via InnerTube `navigation/resolve_url`.
final class YtmWebLinkResolve extends YtmWebLinkTarget {
  const YtmWebLinkResolve({required this.resolveUri, required this.kind});

  final Uri resolveUri;
  final YtmWebLinkResolveKind kind;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmWebLinkResolve &&
          resolveUri == other.resolveUri &&
          kind == other.kind;

  @override
  int get hashCode => Object.hash(resolveUri, kind);
}

final RegExp _videoIdRe = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _ytmIdRe = RegExp(r'^[A-Za-z0-9_-]+$');
final RegExp _asciiControlOrSpaceRe = RegExp(r'[\u0000-\u0020\u007F]');
final RegExp _plainDigitsRe = RegExp(r'^\d+$');
final RegExp _hmsRe = RegExp(
  r'^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s?)?$',
  caseSensitive: false,
);

/// Maximum accepted start offset in seconds (7 days) to reject overflows.
const int _maxStartSeconds = 7 * 86400;

const Set<String> _appSingleSegmentRoutes = {
  'index.html',
  'home',
  'search',
  'library',
  'station',
  'browse',
  'artist',
  'episode',
  'podcast',
  'settings',
  'playground',
  'explore',
  'player',
};

/// Returns whether [value] is a valid 11-character YouTube video ID.
bool isValidYtmVideoId(String? value) =>
    value != null && _videoIdRe.hasMatch(value);

/// Returns whether [value] contains only safe YouTube ID characters.
bool isValidYtmId(String? value) =>
    value != null && value.isNotEmpty && _ytmIdRe.hasMatch(value);

/// Parses YouTube start-time strings (`90`, `90s`, `1m30s`, `1h2m3s`).
///
/// Returns `0` for empty, zero, negative, malformed, or unreasonably large values.
int parseYtmStartSeconds(String? raw) {
  if (raw == null) return 0;
  final value = raw.trim();
  if (value.isEmpty) return 0;
  if (_plainDigitsRe.hasMatch(value)) {
    final parsed = int.tryParse(value);
    if (parsed == null || parsed <= 0 || parsed > _maxStartSeconds) return 0;
    return parsed;
  }
  final match = _hmsRe.firstMatch(value);
  if (match == null) return 0;
  final hRaw = match.group(1);
  final mRaw = match.group(2);
  final sRaw = match.group(3);
  if (hRaw == null && mRaw == null && sRaw == null) return 0;

  var total = 0;
  if (hRaw != null) {
    final h = int.tryParse(hRaw);
    if (h == null || h > _maxStartSeconds ~/ 3600) return 0;
    total += h * 3600;
  }
  if (mRaw != null) {
    final m = int.tryParse(mRaw);
    if (m == null || m > _maxStartSeconds ~/ 60) return 0;
    total += m * 60;
  }
  if (sRaw != null) {
    final s = int.tryParse(sRaw);
    if (s == null || s > _maxStartSeconds) return 0;
    total += s;
  }
  if (total <= 0 || total > _maxStartSeconds) return 0;
  return total;
}

/// Filters `list=` on a song link to shareable lists (`PL`, `OLAK5uy_`, `RDCLAK5uy_`),
/// stripping any leading `VL` prefix so the ID can be passed to `watch-next`.
String? filterShareableSongPlaylistId(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final bare = raw.startsWith('VL') ? raw.substring(2) : raw;
  if (!isValidYtmId(bare)) return null;
  if (_isShareablePlaylistId(bare) || _isAlbumPlaylistId(bare)) {
    return bare;
  }
  return null;
}

bool _isAlbumPlaylistId(String id) =>
    id.startsWith('OLAK5uy_') && id.length > 'OLAK5uy_'.length;

bool _isShareablePlaylistId(String id) =>
    (id.startsWith('PL') && id.length > 2) ||
    (id.startsWith('RDCLAK5uy_') && id.length > 'RDCLAK5uy_'.length);

bool _isArtistBrowseId(String id) =>
    (id.startsWith('UC') && id.length > 2) ||
    (id.startsWith('MPLAUC') && id.length > 6);

bool _isAppInternalPath(List<String> segments) {
  if (segments.isEmpty) return true;
  if (segments.length == 1 && _appSingleSegmentRoutes.contains(segments[0])) {
    return true;
  }
  if (segments.length == 2 &&
      ((segments[0] == 'library' && segments[1] == 'history') ||
          (segments[0] == 'auth' && segments[1] == 'login'))) {
    return true;
  }
  return false;
}

YtmWebLinkParseResult _parsePlaylistTarget(String? rawList) {
  if (rawList == null || rawList.isEmpty) {
    return const YtmWebLinkUnsupported();
  }
  final bare = rawList.startsWith('VL') ? rawList.substring(2) : rawList;
  if (!isValidYtmId(bare)) {
    return const YtmWebLinkUnsupported();
  }
  if (_isAlbumPlaylistId(bare)) {
    return YtmWebLinkMatched(
      YtmWebLinkResolve(
        resolveUri: Uri.https('music.youtube.com', '/playlist', {'list': bare}),
        kind: YtmWebLinkResolveKind.albumPlaylist,
      ),
    );
  }
  if (_isShareablePlaylistId(bare)) {
    return YtmWebLinkMatched(
      YtmWebLinkCollection(browseId: 'VL$bare', itemType: YtmItemType.playlist),
    );
  }
  return const YtmWebLinkUnsupported();
}

YtmWebLinkParseResult _parseBrowseTarget(String id) {
  if (!isValidYtmId(id)) {
    return const YtmWebLinkUnsupported();
  }
  if (id.startsWith('MPRE') && id.length > 4) {
    return YtmWebLinkMatched(
      YtmWebLinkCollection(browseId: id, itemType: YtmItemType.album),
    );
  }
  if (_isArtistBrowseId(id)) {
    return YtmWebLinkMatched(YtmWebLinkArtist(browseId: id));
  }
  if (id.startsWith('MPSP')) {
    final showPlaylistId = ytmPodcastShowPlaylistBrowseId(id);
    if (showPlaylistId != null && showPlaylistId.isNotEmpty) {
      return YtmWebLinkMatched(YtmWebLinkPodcastShow(browseId: showPlaylistId));
    }
    return const YtmWebLinkUnsupported();
  }
  if (id.startsWith('MPED')) {
    final videoId = ytmPodcastEpisodeVideoId(id);
    if (isValidYtmVideoId(videoId)) {
      return YtmWebLinkMatched(
        YtmWebLinkPodcastEpisode(videoId: videoId!, episodeBrowseId: id),
      );
    }
    return const YtmWebLinkUnsupported();
  }
  if (id.startsWith('VL')) {
    return _parsePlaylistTarget(id);
  }
  return const YtmWebLinkUnsupported();
}

/// Parses the browser's path and query (ignoring host and `#` fragment) into a
/// web link target.
YtmWebLinkParseResult parseYtmWebLink(Uri uri) {
  final List<String> rawSegments;
  try {
    rawSegments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  } on FormatException {
    return const YtmWebLinkUnsupported();
  } on ArgumentError {
    return const YtmWebLinkUnsupported();
  }
  if (_isAppInternalPath(rawSegments)) {
    return const YtmWebLinkNone();
  }

  final first = rawSegments[0];

  // /@<handle> or /@<handle>/<subpath> (matching server isSpaHandlePath:
  // at most 2 segments, optional 2nd segment has no dot or whitespace/control).
  if (first.startsWith('@')) {
    if (rawSegments.length > 2) return const YtmWebLinkUnsupported();
    if (first.length < 2 ||
        _asciiControlOrSpaceRe.hasMatch(first) ||
        first.contains('/') ||
        first.contains('?') ||
        first.contains('#')) {
      return const YtmWebLinkUnsupported();
    }
    if (rawSegments.length == 2) {
      final sub = rawSegments[1];
      if (sub.contains('.') || _asciiControlOrSpaceRe.hasMatch(sub)) {
        return const YtmWebLinkUnsupported();
      }
    }
    final encodedHandle = Uri.encodeComponent(first.substring(1));
    return YtmWebLinkMatched(
      YtmWebLinkResolve(
        resolveUri: Uri.parse('https://music.youtube.com/@$encodedHandle'),
        kind: YtmWebLinkResolveKind.handle,
      ),
    );
  }

  final Map<String, String> query;
  try {
    query = uri.queryParameters;
  } on FormatException {
    return const YtmWebLinkUnsupported();
  } on ArgumentError {
    return const YtmWebLinkUnsupported();
  }

  if (first == 'watch' && rawSegments.length == 1) {
    final videoId = query['v'];
    if (videoId != null && videoId.isNotEmpty) {
      if (!isValidYtmVideoId(videoId)) return const YtmWebLinkUnsupported();
      return YtmWebLinkMatched(
        YtmWebLinkSong(
          videoId: videoId,
          playlistId: filterShareableSongPlaylistId(query['list']),
          startSeconds: parseYtmStartSeconds(query['t']),
        ),
      );
    }
    return _parsePlaylistTarget(query['list']);
  }

  if (first == 'playlist' && rawSegments.length == 1) {
    return _parsePlaylistTarget(query['list']);
  }

  if ((first == 'shorts' || first == 'live' || first == 'embed') &&
      rawSegments.length == 2) {
    final videoId = rawSegments[1];
    if (!isValidYtmVideoId(videoId)) return const YtmWebLinkUnsupported();
    return YtmWebLinkMatched(
      YtmWebLinkSong(
        videoId: videoId,
        startSeconds: parseYtmStartSeconds(query['t']),
      ),
    );
  }

  if (first == 'browse' && rawSegments.length == 2) {
    return _parseBrowseTarget(rawSegments[1]);
  }

  if (first == 'channel' &&
      (rawSegments.length == 2 ||
          (rawSegments.length == 3 && !rawSegments[2].contains('.')))) {
    final id = rawSegments[1];
    if (isValidYtmId(id) && _isArtistBrowseId(id)) {
      return YtmWebLinkMatched(YtmWebLinkArtist(browseId: id));
    }
    return const YtmWebLinkUnsupported();
  }

  // Short youtu.be form: /<11-char videoId>
  if (rawSegments.length == 1 && isValidYtmVideoId(first)) {
    return YtmWebLinkMatched(
      YtmWebLinkSong(
        videoId: first,
        playlistId: filterShareableSongPlaylistId(query['list']),
        startSeconds: parseYtmStartSeconds(query['t']),
      ),
    );
  }

  return const YtmWebLinkUnsupported();
}
