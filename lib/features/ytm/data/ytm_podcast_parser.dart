import '../domain/ytm_episode_models.dart';
import '../domain/ytm_models.dart';
import 'ytm_innertube_parser.dart';

/// Parses podcast episodes and shows from InnerTube responses.
///
/// Requests are always sent with `hl: ja`, so the labels compared here are the
/// Japanese ones regardless of the display language.
class YtmPodcastParser {
  const YtmPodcastParser._();

  /// Playlist ID of "Episodes to watch later".
  static const String watchLaterPlaylistId = 'SE';

  /// Parses an episode page. Returns null when it has no usable header.
  static YtmEpisodeDetail? parseEpisodeDetail(
    Map<String, dynamic> json, {
    required String videoId,
  }) {
    final columns = _map(
      _map(json['contents'])?['twoColumnBrowseResultsRenderer'],
    );
    final header = _responsiveHeader(columns);
    final title = _text(header?['title'])?.trim() ?? '';
    if (header == null || title.isEmpty) return null;

    final progress = _progress(header['progress']);
    final artists = YtmInnerTubeParser.artistRefsOf([
      header['straplineTextOne'],
    ]);
    final save = _saveState(header['buttons']);
    YtmMusicVideoType? videoType;
    for (final button in _list(header['buttons'])) {
      final play = _map(_map(button)?['musicPlayButtonRenderer']);
      final watch = _map(
        _map(play?['playNavigationEndpoint'])?['watchEndpoint'],
      );
      videoType ??= _videoTypeOf(watch);
    }
    final runs = <YtmDescriptionRun>[];
    final sections = _list(
      _map(
        _map(columns?['secondaryContents'])?['sectionListRenderer'],
      )?['contents'],
    );
    for (final section in sections) {
      final shelf = _map(_map(section)?['musicDescriptionShelfRenderer']);
      if (shelf == null) continue;
      runs.addAll(parseDescriptionRuns(shelf['description']));
      break;
    }
    final description = runs.map((r) => r.text).join();
    return YtmEpisodeDetail(
      descriptionRuns: runs,
      episode: YtmEpisode(
        track: YtmTrack(
          videoId: videoId,
          title: title,
          artist: artists.isNotEmpty
              ? artists.map((a) => a.name).join('、')
              : (_text(header['straplineTextOne'])?.trim() ?? ''),
          artists: artists,
          durationSeconds: progress.durationSeconds,
          artworkUrl: YtmInnerTubeParser.extractBestThumbnailUrl(
            header['thumbnail'],
          ),
          itemType: YtmItemType.video,
          musicVideoType: videoType ?? YtmMusicVideoType.podcastEpisode,
          episodeBrowseId: 'MPED$videoId',
        ),
        metaText: _nonEmpty(_text(header['subtitle'])),
        description: _nonEmpty(description),
        progress: progress,
        isSavedForLater: save.saved,
        markUnplayedToken: save.markUnplayedToken,
      ),
    );
  }

  /// Splits a description into plain text, links, and hashtags. Only http(s)
  /// URLs become links.
  static List<YtmDescriptionRun> parseDescriptionRuns(Object? text) {
    final result = <YtmDescriptionRun>[];
    for (final raw in _list(_map(text)?['runs'])) {
      final run = _map(raw);
      final value = run?['text'];
      if (value is! String || value.isEmpty) continue;
      final endpoint = _map(run?['navigationEndpoint']);
      final rawUrl = _map(endpoint?['urlEndpoint'])?['url'];
      final uri = rawUrl is String ? Uri.tryParse(rawUrl) : null;
      final query = _map(endpoint?['searchEndpoint'])?['query'];
      result.add(
        YtmDescriptionRun(
          value,
          url:
              uri != null &&
                  (uri.scheme == 'https' || uri.scheme == 'http') &&
                  uri.host.isNotEmpty
              ? uri
              : null,
          searchQuery: query is String && query.trim().isNotEmpty
              ? query.trim()
              : null,
        ),
      );
    }
    return result;
  }

  /// Parses a show page. Returns null when it has no usable header.
  static YtmPodcastShowPage? parseShow(Map<String, dynamic> json) {
    final columns = _map(
      _map(json['contents'])?['twoColumnBrowseResultsRenderer'],
    );
    final rawHeader = _responsiveHeader(columns);
    final header = YtmInnerTubeParser.parseCollectionHeader(json);
    if (rawHeader == null || (header.title?.isEmpty ?? true)) return null;
    final sectionList = _map(
      _map(columns?['secondaryContents'])?['sectionListRenderer'],
    );
    final rows = <Object?>[];
    String? continuation;
    for (final section in _list(sectionList?['contents'])) {
      final shelf = _map(_map(section)?['musicShelfRenderer']);
      if (shelf == null) continue;
      rows.addAll(_list(shelf['contents']));
      continuation ??= _nextToken(shelf['continuations']);
    }
    var isSaved = false;
    for (final button in _list(rawHeader['buttons'])) {
      final toggle = _map(_map(button)?['toggleButtonRenderer']);
      if (toggle == null) continue;
      isSaved = toggle['isToggled'] == true;
      break;
    }
    final artist = header.artists.map((a) => a.name).join('、');
    return YtmPodcastShowPage(
      header: header,
      isSaved: isSaved,
      list: _episodeList(
        rows,
        continuation: continuation,
        header: sectionList?['header'],
        fallbackArtist: artist,
        fallbackArtists: header.artists,
      ),
    );
  }

  /// Parses the response for a follow-up page, a sort order, or a filter.
  static YtmEpisodeList parseEpisodeList(Map<String, dynamic> json) {
    final contents = _map(json['continuationContents']);
    final shelf = _map(contents?['musicShelfContinuation']);
    return _episodeList(
      _list(shelf?['contents']),
      continuation: _nextToken(shelf?['continuations']),
      header: _map(contents?['sectionListContinuation'])?['header'],
    );
  }

  static YtmEpisodeList _episodeList(
    List<Object?> rows, {
    required String? continuation,
    required Object? header,
    String fallbackArtist = '',
    List<YtmArtistRef> fallbackArtists = const [],
  }) {
    final sorts = <YtmEpisodeSortOption>[];
    final filters = <YtmEpisodeFilter, String>{};
    final chips = _list(_map(_map(header)?['chipCloudRenderer'])?['chips']);
    for (final raw in chips) {
      final chip = _map(_map(raw)?['chipCloudChipRenderer']);
      final endpoint = _map(chip?['navigationEndpoint']);
      final popup = _map(
        _map(
          _map(endpoint?['openPopupAction'])?['popup'],
        )?['menuPopupRenderer'],
      );
      if (popup != null) {
        for (final rawItem in _list(popup['items'])) {
          final item = _map(_map(rawItem)?['menuNavigationItemRenderer']);
          final label = _text(item?['text'])?.trim() ?? '';
          final token = _reloadToken(item?['navigationEndpoint']);
          if (label.isEmpty || token == null) continue;
          sorts.add(
            YtmEpisodeSortOption(
              sort: switch (label) {
                '新しい順' => YtmEpisodeSort.newest,
                '古い順' => YtmEpisodeSort.oldest,
                '人気順' => YtmEpisodeSort.popular,
                'クリエイターが指定した順序' => YtmEpisodeSort.creator,
                _ => YtmEpisodeSort.unknown,
              },
              label: label,
              token: token,
              isSelected: _map(item?['icon'])?['iconType'] == 'CHECK',
            ),
          );
        }
        continue;
      }
      final token = _reloadToken(endpoint);
      if (token == null) continue;
      switch (_text(chip?['text'])?.trim()) {
        case '再生途中':
          filters[YtmEpisodeFilter.inProgress] = token;
        case '未再生':
          filters[YtmEpisodeFilter.unplayed] = token;
      }
    }
    return YtmEpisodeList(
      episodes: [
        for (final row in rows)
          if (parseEpisodeItem(row) case final episode?)
            withFallbackArtist(episode, fallbackArtist, fallbackArtists),
      ],
      continuation: continuation,
      sortOptions: sorts,
      filterTokens: filters,
    );
  }

  /// Fills in the artist of a row that names none.
  static YtmEpisode withFallbackArtist(
    YtmEpisode episode,
    String artist,
    List<YtmArtistRef> artists,
  ) {
    if (artist.isEmpty || episode.track.artist.isNotEmpty) return episode;
    return YtmEpisode(
      track: episode.track.copyWith(artist: artist, artists: artists),
      metaText: episode.metaText,
      description: episode.description,
      progress: episode.progress,
      isSavedForLater: episode.isSavedForLater,
      markUnplayedToken: episode.markUnplayedToken,
    );
  }

  /// Parses a `musicMultiRowListItemRenderer` wrapper. Returns null for any
  /// other item.
  static YtmEpisode? parseEpisodeItem(Object? raw) {
    final item = _map(_map(raw)?['musicMultiRowListItemRenderer']);
    if (item == null) return null;
    final title = _text(item['title'])?.trim() ?? '';
    if (title.isEmpty) return null;

    String? episodeId;
    for (final run in _list(_map(item['title'])?['runs'])) {
      final browse = _map(
        _map(_map(run)?['navigationEndpoint'])?['browseEndpoint'],
      );
      final id = browse?['browseId'];
      if (id is String && ytmPodcastEpisodeVideoId(id) != null) {
        episodeId = id;
        break;
      }
    }
    final overlay = _map(
      _map(
        _map(
          _map(item['overlay'])?['musicItemThumbnailOverlayRenderer'],
        )?['content'],
      )?['musicPlayButtonRenderer'],
    );
    final watch =
        _map(_map(overlay?['playNavigationEndpoint'])?['watchEndpoint']) ??
        _map(_map(item['onTap'])?['watchEndpoint']);
    final watchId = watch?['videoId'];
    final videoId = watchId is String && watchId.isNotEmpty
        ? watchId
        : ytmPodcastEpisodeVideoId(episodeId);
    if (videoId == null) return null;

    final artists = YtmInnerTubeParser.artistRefsOf([
      item['secondTitle'],
      item['subtitle'],
    ]);
    final menuArtists = artists.isEmpty
        ? _menuArtistId(item['menu'])
        : const <String>[];
    final progress = _progress(item['playbackProgress']);
    final menuItems = _list(
      _map(_map(item['menu'])?['menuRenderer'])?['items'],
    );
    final save = _saveState(menuItems);
    final secondTitle = _text(item['secondTitle'])?.trim() ?? '';
    return YtmEpisode(
      track: YtmTrack(
        videoId: videoId,
        title: title,
        artist: artists.isNotEmpty
            ? artists.map((a) => a.name).join('、')
            : secondTitle,
        artists: artists.isEmpty && secondTitle.isNotEmpty
            ? [
                for (final id in menuArtists)
                  YtmArtistRef(name: secondTitle, browseId: id),
              ]
            : artists,
        durationSeconds: progress.durationSeconds,
        artworkUrl: YtmInnerTubeParser.extractBestThumbnailUrl(
          item['thumbnail'],
        ),
        itemType: YtmItemType.video,
        musicVideoType: _videoTypeOf(watch) ?? YtmMusicVideoType.podcastEpisode,
        episodeBrowseId: episodeId ?? 'MPED$videoId',
      ),
      metaText: _nonEmpty(_text(item['subtitle'])),
      description: _nonEmpty(_text(item['description'])),
      progress: progress,
      isSavedForLater: save.saved,
      markUnplayedToken: save.markUnplayedToken,
    );
  }

  /// Channel ID behind the "Go to artist" menu item.
  static List<String> _menuArtistId(Object? menu) {
    for (final raw in _list(_map(_map(menu)?['menuRenderer'])?['items'])) {
      final item = _map(_map(raw)?['menuNavigationItemRenderer']);
      if (_map(item?['icon'])?['iconType'] != 'ARTIST') continue;
      final id = _map(
        _map(item?['navigationEndpoint'])?['browseEndpoint'],
      )?['browseId'];
      if (id is String && id.isNotEmpty) return [id];
    }
    return const [];
  }

  /// Reads the "Episodes to watch later" toggle among buttons or menu items.
  /// Signed-out responses open a sign-in prompt instead, so they read as not
  /// saved.
  static ({bool saved, String? markUnplayedToken}) _saveState(Object? nodes) {
    for (final raw in _list(nodes)) {
      final node = _map(raw);
      final toggle =
          _map(node?['toggleButtonRenderer']) ??
          _map(node?['toggleMenuServiceItemRenderer']);
      final add = _map(toggle?['defaultServiceEndpoint']);
      if (toggle == null || add == null) continue;
      final commands = <Object?>[
        add,
        ..._list(_map(add['commandExecutorCommand'])?['commands']),
      ];
      var targetsWatchLater = false;
      String? token;
      for (final rawCommand in commands) {
        final command = _map(rawCommand);
        if (_map(command?['playlistEditEndpoint'])?['playlistId'] ==
            watchLaterPlaylistId) {
          targetsWatchLater = true;
        }
        final feedback = _map(command?['feedbackEndpoint'])?['feedbackToken'];
        if (feedback is String && feedback.isNotEmpty) token ??= feedback;
      }
      if (!targetsWatchLater) continue;
      return (saved: toggle['isToggled'] == true, markUnplayedToken: token);
    }
    return (saved: false, markUnplayedToken: null);
  }

  static YtmEpisodeProgress _progress(Object? raw) {
    final progress = _map(_map(raw)?['musicPlaybackProgressRenderer']);
    final percent = progress?['playbackProgressPercentage'];
    return YtmEpisodeProgress(
      percent: percent is num ? percent.toInt().clamp(0, 100) : 0,
      durationSeconds: YtmInnerTubeParser.parseDurationSeconds(
        _text(progress?['durationText'])
            ?.replaceAll(RegExp(r'^[\s•·]+|[\s•·]+$'), ''),
      ),
    );
  }

  static Map<String, dynamic>? _responsiveHeader(
    Map<String, dynamic>? columns,
  ) {
    for (final tab in _list(columns?['tabs'])) {
      final sections = _list(
        _map(
          _map(
            _map(_map(tab)?['tabRenderer'])?['content'],
          )?['sectionListRenderer'],
        )?['contents'],
      );
      for (final section in sections) {
        final header = _map(_map(section)?['musicResponsiveHeaderRenderer']);
        if (header != null) return header;
      }
    }
    return null;
  }

  static YtmMusicVideoType? _videoTypeOf(Map<String, dynamic>? watch) {
    final raw = _map(
      _map(
        watch?['watchEndpointMusicSupportedConfigs'],
      )?['watchEndpointMusicConfig'],
    )?['musicVideoType'];
    return raw is String ? YtmMusicVideoType.fromRaw(raw) : null;
  }

  static String? _nextToken(Object? continuations) {
    for (final raw in _list(continuations)) {
      final token = _map(_map(raw)?['nextContinuationData'])?['continuation'];
      if (token is String && token.isNotEmpty) return token;
    }
    return null;
  }

  static String? _reloadToken(Object? endpoint) {
    final token = _map(
      _map(
        _map(
          _map(endpoint)?['browseSectionListReloadEndpoint'],
        )?['continuation'],
      )?['reloadContinuationData'],
    )?['continuation'];
    return token is String && token.isNotEmpty ? token : null;
  }

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _text(Object? raw) {
    final map = _map(raw);
    final simple = map?['simpleText'];
    if (simple is String) return simple;
    final runs = _list(map?['runs']);
    if (runs.isEmpty) return null;
    return [
      for (final run in runs)
        if (_map(run)?['text'] case final String text) text,
    ].join();
  }

  static Map<String, dynamic>? _map(Object? value) => value is Map
      ? (value is Map<String, dynamic>
            ? value
            : Map<String, dynamic>.from(value))
      : null;

  static List<Object?> _list(Object? value) => value is List ? value : const [];
}
