import '../domain/ytm_episode_models.dart';
import '../domain/ytm_metadata_utils.dart';
import '../domain/ytm_models.dart';
import 'ytm_playlist_api.dart';
import 'ytm_podcast_parser.dart';

/// YouTube Music InnerTube API レスポンスを純粋関数で構造化するパーサー。
class YtmInnerTubeParser {
  const YtmInnerTubeParser._();

  static const Set<String> _mediaTypeTokens = {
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

  /// Home / Explore / Related 画面向けシェルフ一覧を抽出する。
  static List<YtmShelf> parseBrowseShelves(Map<String, dynamic> json) {
    final sections = _extractSectionContents(json);
    final shelves = <YtmShelf>[];

    for (final section in sections) {
      if (section is! Map<String, dynamic>) continue;

      final carousel = _asMap(section['musicCarouselShelfRenderer']);
      if (carousel != null) {
        final header = _asMap(
          _asMap(carousel['header'])?['musicCarouselShelfBasicHeaderRenderer'],
        );
        final title = _extractText(header?['title']) ?? '';
        final moreEndpoint = _asMap(
          _asMap(
            _asMap(header?['moreContentButton'])?['buttonRenderer'],
          )?['navigationEndpoint'],
        );
        final browseEndpoint = _asMap(moreEndpoint?['browseEndpoint']);
        final episodes = _parseEpisodeItems(carousel['contents']);
        if (episodes != null) {
          shelves.add(
            YtmShelf.ofEpisodes(
              title: title.isEmpty ? 'おすすめ' : title,
              episodes: episodes,
              browseId: _asString(browseEndpoint?['browseId']),
              browseParams: _asString(browseEndpoint?['params']),
            ),
          );
          continue;
        }
        final items = _parseShelfItems(carousel['contents']);
        if (items.isNotEmpty) {
          shelves.add(
            YtmShelf(
              title: title.isEmpty ? 'おすすめ' : title,
              items: items,
              browseId: _asString(browseEndpoint?['browseId']),
              browseParams: _asString(browseEndpoint?['params']),
            ),
          );
        }
        continue;
      }

      final musicShelf = _asMap(section['musicShelfRenderer']);
      if (musicShelf != null) {
        final title = _extractText(musicShelf['title']) ?? '';
        final bottomEndpoint = _asMap(musicShelf['bottomEndpoint']);
        final browseEndpoint = _asMap(bottomEndpoint?['browseEndpoint']);
        final items = _parseShelfItems(musicShelf['contents']);
        if (items.isNotEmpty) {
          shelves.add(
            YtmShelf(
              title: title.isEmpty ? 'ピックアップ' : title,
              items: items,
              browseId: _asString(browseEndpoint?['browseId']),
              browseParams: _asString(browseEndpoint?['params']),
              isTrackList: true,
            ),
          );
        }
        continue;
      }

      final grid = _asMap(section['gridRenderer']);
      if (grid != null) {
        final header = _asMap(_asMap(grid['header'])?['gridHeaderRenderer']);
        final title = _extractText(header?['title']) ?? '';
        final items = _parseShelfItems(grid['items']);
        if (items.isNotEmpty) {
          shelves.add(
            YtmShelf(title: title.isEmpty ? 'コレクション' : title, items: items),
          );
        }
      }
    }

    return shelves;
  }

  /// ライブラリ画面（`FEmusic_library_landing`・各フィルタタブ・ソート reload continuation）
  /// の項目一覧・シェルフ・ソート選択肢を抽出する。
  static YtmLibraryPage parseLibraryPage(Map<String, dynamic> json) {
    final shelves = parseBrowseShelves(json);
    final items = <YtmTrack>[for (final shelf in shelves) ...shelf.items];

    // continuation 応答が gridContinuation / musicShelfContinuation だった場合の補完
    if (items.isEmpty) {
      final cont = _asMap(json['continuationContents']);
      final gridCont = _asMap(cont?['gridContinuation']);
      if (gridCont != null) {
        items.addAll(_parseShelfItems(gridCont['items']));
      }
      final shelfCont = _asMap(cont?['musicShelfContinuation']);
      if (shelfCont != null) {
        items.addAll(_parseShelfItems(shelfCont['contents']));
      }
    }

    final sortOptions = _extractLibrarySortOptions(json);
    return YtmLibraryPage(
      items: items,
      shelves: shelves,
      sortOptions: sortOptions,
    );
  }

  static List<YtmLibrarySortOption> _extractLibrarySortOptions(
    Map<String, dynamic> json,
  ) {
    final menuItems = <Map<String, dynamic>>[];
    _collectMapsByKey(json, 'musicMultiSelectMenuItemRenderer', menuItems);
    if (menuItems.isEmpty) return const [];

    final options = <YtmLibrarySortOption>[];
    final seenLabels = <String>{};
    for (final item in menuItems) {
      final label = _extractText(item['title'])?.trim() ?? '';
      if (label.isEmpty || !seenLabels.add(label)) continue;

      String? continuationToken;
      final selectedCmd = _asMap(item['selectedCommand']);
      final directReload = _asMap(
        selectedCmd?['browseSectionListReloadEndpoint'],
      );
      if (directReload != null) {
        continuationToken = _asString(
          _asMap(
            _asMap(directReload['continuation'])?['reloadContinuationData'],
          )?['continuation'],
        )?.trim();
      }
      if (continuationToken == null || continuationToken.isEmpty) {
        final commands = _asList(
          _asMap(selectedCmd?['commandExecutorCommand'])?['commands'],
        );
        for (final rawCmd in commands) {
          final reload = _asMap(
            _asMap(rawCmd)?['browseSectionListReloadEndpoint'],
          );
          final tok = _asString(
            _asMap(
              _asMap(reload?['continuation'])?['reloadContinuationData'],
            )?['continuation'],
          )?.trim();
          if (tok != null && tok.isNotEmpty) {
            continuationToken = tok;
            break;
          }
        }
      }

      final iconType = _asString(_asMap(item['icon'])?['iconType']);
      final isSelected = item['selected'] == true || iconType == 'CHECK';
      options.add(
        YtmLibrarySortOption(
          label: label,
          continuationToken:
              (continuationToken != null && continuationToken.isNotEmpty)
              ? continuationToken
              : null,
          isSelected: isSelected,
        ),
      );
    }
    return options;
  }

  /// `edit_playlist` の応答から、追加した行の setVideoId を取り出す。
  static String? extractAddedSetVideoId(Map<String, dynamic> json) {
    for (final raw in _asList(json['playlistEditResults'])) {
      final data = _asMap(_asMap(raw)?['playlistEditVideoAddedResultData']);
      final id = _asString(data?['setVideoId']);
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  /// 自分のプレイリストの応答から、おすすめの棚への続きを取り出す
  /// （2 列目のセクション一覧の続き）。
  static String? extractPlaylistSuggestionsToken(Map<String, dynamic> json) {
    final sectionList = _asMap(
      _asMap(
        _asMap(
          _asMap(json['contents'])?['twoColumnBrowseResultsRenderer'],
        )?['secondaryContents'],
      )?['sectionListRenderer'],
    );
    for (final cont in _asList(sectionList?['continuations'])) {
      final c = _asMap(cont);
      final token = _asString(
        _asMap(c?['nextContinuationData'])?['continuation'] ??
            _asMap(c?['reloadContinuationData'])?['continuation'],
      );
      if (token != null && token.isNotEmpty) return token;
    }
    return null;
  }

  /// おすすめの続きの応答から、曲と「更新」用の続きを取り出す。
  static YtmPlaylistSuggestions parsePlaylistSuggestions(
    Map<String, dynamic> json,
  ) {
    final cc = _asMap(json['continuationContents']);
    Map<String, dynamic>? shelf = _asMap(cc?['musicShelfContinuation']);
    if (shelf == null) {
      for (final item in _asList(
        _asMap(cc?['sectionListContinuation'])?['contents'],
      )) {
        shelf ??= _asMap(_asMap(item)?['musicShelfRenderer']);
      }
    }
    if (shelf == null) return const YtmPlaylistSuggestions(tracks: []);
    String? reload;
    for (final cont in _asList(shelf['continuations'])) {
      reload ??= _asString(
        _asMap(_asMap(cont)?['reloadContinuationData'])?['continuation'],
      );
    }
    final seen = <String>{};
    return YtmPlaylistSuggestions(
      tracks: [
        for (final t in _parseShelfItems(shelf['contents']))
          if (t.isPlayable && seen.add(t.videoId)) t,
      ],
      reloadToken: reload,
    );
  }

  /// `playlist/get_add_to_playlist` から自分のプレイリストの一覧を取り出す。
  static List<YtmPlaylistOption> parseAddToPlaylistOptions(
    Map<String, dynamic> json,
  ) {
    final renderer = _findRendererRecursive(json, 'addToPlaylistRenderer');
    final options = <YtmPlaylistOption>[];
    for (final raw in _asList(renderer?['playlists'])) {
      final option = _asMap(_asMap(raw)?['playlistAddToOptionRenderer']);
      final id = _asString(option?['playlistId'])?.trim() ?? '';
      final title = _extractText(option?['title'])?.trim() ?? '';
      if (id.isEmpty || title.isEmpty) continue;
      // 応答には曲が入っているかの情報が無い（重複は追加時に中身で確認する）。
      options.add(
        YtmPlaylistOption(
          playlistId: id.startsWith('VL') ? id.substring(2) : id,
          title: title,
        ),
      );
    }
    return options;
  }

  /// アーティスト画面（`browse` の `UC...`）の見出しと棚を取り出す。
  ///
  /// Episode rows carry no artist, so they get the page's own, linked to
  /// [browseId] when given.
  static YtmArtistPage parseArtistPage(
    Map<String, dynamic> json, {
    String? browseId,
  }) {
    final headerMap = _asMap(json['header']);
    final header =
        _asMap(headerMap?['musicImmersiveHeaderRenderer']) ??
        _asMap(headerMap?['musicVisualHeaderRenderer']) ??
        _asMap(headerMap?['musicHeaderRenderer']);
    YtmWatchTarget? target(Object? button) {
      final endpoint = _asMap(
        _asMap(_asMap(button)?['buttonRenderer'])?['navigationEndpoint'],
      );
      final watch =
          _asMap(endpoint?['watchEndpoint']) ??
          _asMap(endpoint?['watchPlaylistEndpoint']);
      if (watch == null) return null;
      final t = YtmWatchTarget(
        videoId: _asString(watch['videoId']),
        playlistId: _asString(watch['playlistId']),
        params: _asString(watch['params']),
      );
      return t.isValid ? t : null;
    }

    final descriptionShelf = _findDescriptionShelfRecursive(json);
    final rawMonthlyAudience = _extractText(header?['monthlyListenerCount'])
        ?.trim();
    final monthlyAudienceText =
        (rawMonthlyAudience != null && rawMonthlyAudience.isNotEmpty)
        ? rawMonthlyAudience
        : null;

    final subRenderer = _asMap(
      _asMap(header?['subscriptionButton'])?['subscribeButtonRenderer'],
    );
    YtmArtistSubscription? subscription;
    if (subRenderer != null) {
      final channelId = _asString(subRenderer['channelId'])?.trim();
      if (channelId != null && channelId.isNotEmpty) {
        final rawCount = _extractText(subRenderer['shortSubscriberCountText'])
            ?.trim();
        subscription = YtmArtistSubscription(
          channelId: channelId,
          subscribed: subRenderer['subscribed'] == true,
          subscriberCountText: (rawCount != null && rawCount.isNotEmpty)
              ? rawCount
              : null,
        );
      }
    }

    final name = _extractText(header?['title'])?.trim() ?? '';
    return YtmArtistPage(
      name: name,
      artworkUrl:
          extractBestThumbnailUrl(header?['thumbnail']) ??
          extractBestThumbnailUrl(header?['foregroundThumbnail']),
      description:
          _extractText(_asMap(header?['description']))?.trim() ??
          _extractText(descriptionShelf?['description'])?.trim(),
      monthlyAudienceText: monthlyAudienceText,
      subscription: subscription,
      shuffle: target(header?['playButton']),
      radio: target(header?['startRadioButton']),
      shelves: [
        for (final shelf in parseBrowseShelves(json))
          if (shelf.isEpisodeShelf && name.isNotEmpty)
            YtmShelf.ofEpisodes(
              title: shelf.title,
              browseId: shelf.browseId,
              browseParams: shelf.browseParams,
              episodes: [
                for (final e in shelf.episodes)
                  YtmPodcastParser.withFallbackArtist(e, name, [
                    YtmArtistRef(name: name, browseId: browseId),
                  ]),
              ],
            )
          else
            shelf,
      ],
    );
  }

  /// IOS_MUSIC のアーティスト `browse` 応答から新曲・注目カードを取り出す。
  /// アルバム・プレイリスト以外の移動先と壊れた項目は除外する。
  static List<YtmArtistHighlight> parseArtistHighlights(
    Map<String, dynamic> json,
  ) {
    final carousels = <Map<String, dynamic>>[];
    _collectMapsByKey(json, 'musicListItemCarouselModel', carousels);
    if (carousels.isEmpty) return const [];

    final results = <YtmArtistHighlight>[];
    final seenBrowseIds = <String>{};

    for (final carousel in carousels) {
      for (final rawItem in _asList(carousel['items'])) {
        final item = _asMap(rawItem);
        if (item == null) continue;

        final title = _extractElementText(item['title']);
        if (title == null || title.isEmpty) continue;

        final browseEndpoint = _asMap(
          _asMap(_asMap(item['onTap'])?['innertubeCommand'])?['browseEndpoint'],
        );
        if (browseEndpoint == null) continue;

        final browseId = _asString(browseEndpoint['browseId'])?.trim();
        if (browseId == null || browseId.isEmpty) continue;

        final pageType = _pageTypeOf(browseEndpoint);
        final YtmItemType itemType;
        if (pageType == 'MUSIC_PAGE_TYPE_ALBUM') {
          itemType = YtmItemType.album;
        } else if (pageType == 'MUSIC_PAGE_TYPE_PLAYLIST') {
          itemType = YtmItemType.playlist;
        } else {
          continue;
        }

        if (!seenBrowseIds.add(browseId)) continue;

        final subtitle = _extractElementText(item['subtitle']);
        final browseParams = _asString(browseEndpoint['params'])?.trim();
        final thumbnailUrl = _extractElementThumbnailUrl(item['thumbnail']);

        results.add(
          YtmArtistHighlight(
            title: title,
            subtitle: (subtitle != null && subtitle.isNotEmpty)
                ? subtitle
                : null,
            thumbnailUrl: thumbnailUrl,
            browseId: browseId,
            browseParams: (browseParams != null && browseParams.isNotEmpty)
                ? browseParams
                : null,
            itemType: itemType,
          ),
        );
      }
    }

    return results;
  }

  static void _collectMapsByKey(
    dynamic node,
    String targetKey,
    List<Map<String, dynamic>> out,
  ) {
    if (node is Map) {
      final matched = _asMap(node[targetKey]);
      if (matched != null) {
        out.add(matched);
      }
      for (final value in node.values) {
        _collectMapsByKey(value, targetKey, out);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectMapsByKey(item, targetKey, out);
      }
    }
  }

  static String? _extractElementText(dynamic obj) {
    if (obj is String) {
      final trimmed = obj.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    final map = _asMap(obj);
    if (map == null) return null;
    final content = _asString(map['content'])?.trim();
    if (content != null && content.isNotEmpty) return content;
    final text = _extractText(map)?.trim();
    return (text != null && text.isNotEmpty) ? text : null;
  }

  static String? _extractElementThumbnailUrl(dynamic obj) {
    final standard = extractBestThumbnailUrl(obj);
    if (standard != null) return standard;

    final map = _asMap(obj);
    if (map == null) return null;

    final sources = _asList(map['sources']).isNotEmpty
        ? _asList(map['sources'])
        : _asList(_asMap(map['image'])?['sources']);
    if (sources.isEmpty) return null;

    String? bestUrl;
    var bestArea = -1;
    for (final entry in sources) {
      final item = _asMap(entry);
      if (item == null) continue;
      final url = _asString(item['url'])?.trim();
      if (url == null || url.isEmpty) continue;
      final width = (item['width'] as num?)?.toInt() ?? 0;
      final height = (item['height'] as num?)?.toInt() ?? 0;
      final area = width * height;
      if (bestUrl == null || area >= bestArea) {
        bestUrl = url;
        bestArea = area;
      }
    }
    if (bestUrl == null) return null;
    return upscaleThumbnailUrl(bestUrl);
  }

  /// アルバム・プレイリスト画面の見出しを取り出す。
  static YtmCollectionHeader parseCollectionHeader(Map<String, dynamic> json) {
    Map<String, dynamic>? responsive;
    Map<String, dynamic>? editable;
    final twoColumn = _asMap(
      _asMap(json['contents'])?['twoColumnBrowseResultsRenderer'],
    );
    for (final tab in _asList(twoColumn?['tabs'])) {
      final contents = _asList(
        _asMap(
          _asMap(
            _asMap(_asMap(tab)?['tabRenderer'])?['content'],
          )?['sectionListRenderer'],
        )?['contents'],
      );
      for (final item in contents) {
        final map = _asMap(item);
        responsive ??= _asMap(map?['musicResponsiveHeaderRenderer']);
        final edit = _asMap(map?['musicEditablePlaylistDetailHeaderRenderer']);
        if (edit != null) {
          editable ??= edit;
          responsive ??= _asMap(
            _asMap(edit['header'])?['musicResponsiveHeaderRenderer'],
          );
        }
      }
    }
    final headerMap = _asMap(json['header']);
    final legacyEditable = _asMap(
      headerMap?['musicEditablePlaylistDetailHeaderRenderer'],
    );
    editable ??= legacyEditable;
    final detail =
        _asMap(headerMap?['musicDetailHeaderRenderer']) ??
        _asMap(_asMap(legacyEditable?['header'])?['musicDetailHeaderRenderer']);
    final source = responsive ?? detail;
    if (source == null) return const YtmCollectionHeader();

    final editHeader = _asMap(
      _asMap(editable?['editHeader'])?['musicPlaylistEditHeaderRenderer'],
    );
    final privacy = _asString(editHeader?['privacy']);
    final descriptionShelf = _asMap(
      _asMap(source['description'])?['musicDescriptionShelfRenderer'],
    );
    final artistsSource = responsive != null
        ? responsive['straplineTextOne']
        : detail?['subtitle'];
    return YtmCollectionHeader(
      title: _extractText(source['title'])?.trim(),
      subtitle: _extractText(source['subtitle'])?.trim(),
      secondSubtitle: _extractText(source['secondSubtitle'])?.trim(),
      description:
          _extractText(descriptionShelf?['description'])?.trim() ??
          _extractText(source['description'])?.trim(),
      artworkUrl: extractBestThumbnailUrl(source['thumbnail']),
      artists: _collectRunRefs([artistsSource]).artists,
      isEditable: editable != null && editHeader != null,
      privacy: privacy,
      audioPlaylistId: _extractAudioPlaylistId(source, json),
    );
  }

  /// アルバムの再生リスト ID（`OLAK5uy_…`）を、見出しの再生ボタンから、
  /// 無ければ microformat の正規 URL の `list=` から取り出す。
  static String? _extractAudioPlaylistId(
    Map<String, dynamic> header,
    Map<String, dynamic> json,
  ) {
    bool isAudioPlaylist(String? id) => id != null && id.startsWith('OLAK5uy_');
    for (final button in _asList(header['buttons'])) {
      final play = _asMap(_asMap(button)?['musicPlayButtonRenderer']);
      final endpoint = _asMap(play?['playNavigationEndpoint']);
      final id =
          _asString(
            _asMap(endpoint?['watchPlaylistEndpoint'])?['playlistId'],
          ) ??
          _asString(_asMap(endpoint?['watchEndpoint'])?['playlistId']);
      if (isAudioPlaylist(id)) return id;
    }
    final canonical = _asString(
      _asMap(
        _asMap(json['microformat'])?['microformatDataRenderer'],
      )?['urlCanonical'],
    );
    if (canonical != null) {
      final id = Uri.tryParse(canonical)?.queryParameters['list'];
      if (isAudioPlaylist(id)) return id;
    }
    return null;
  }

  /// アルバム画面の曲に、開いたアルバムとその見出しのアーティストを補う。
  static List<YtmTrack> applyCollectionContext(
    List<YtmTrack> tracks, {
    required String browseId,
    required YtmCollectionHeader header,
  }) {
    final isAlbum = YtmItemType.fromBrowseId(browseId) == YtmItemType.album;
    if (!isAlbum) return tracks;
    final headerTitle = header.title?.trim();
    final hasHeaderTitle = headerTitle != null && headerTitle.isNotEmpty;
    return [
      for (final t in tracks)
        if (t.isCollection)
          t
        else
          () {
            if (hasHeaderTitle) {
              return t.copyWith(
                albumBrowseId: t.albumBrowseId ?? browseId,
                album: headerTitle,
                albumVerified: true,
                artists: t.artists.isEmpty ? header.artists : null,
              );
            }
            final sanitizedAlbum = ytmSanitizePersistedAlbum(
              t.album,
              albumBrowseId: t.albumBrowseId,
              albumVerified: t.albumVerified,
              isVideo: t.itemType == YtmItemType.video,
              subtitle: t.subtitle,
            );
            return t.copyWith(
              albumBrowseId: t.albumBrowseId ?? browseId,
              album: sanitizedAlbum,
              clearAlbum: sanitizedAlbum == null,
              albumVerified: sanitizedAlbum != null && t.albumVerified,
              artists: t.artists.isEmpty ? header.artists : null,
            );
          }(),
    ];
  }

  static YtmTrack _applyBrowseHeaderContext(
    YtmTrack parsed, {
    required bool isAlbumBrowse,
    required String? headerAlbumTitle,
    required String? headerArtist,
    required String? headerArtwork,
  }) {
    if (parsed.isCollection) return parsed;
    final trimmedHeaderAlbum = headerAlbumTitle?.trim();
    final hasHeaderAlbum =
        trimmedHeaderAlbum != null && trimmedHeaderAlbum.isNotEmpty;
    final sanitizedAlbum = ytmSanitizePersistedAlbum(
      parsed.album,
      albumBrowseId: parsed.albumBrowseId,
      albumVerified: parsed.albumVerified,
      isVideo: parsed.itemType == YtmItemType.video,
      subtitle: parsed.subtitle,
    );
    final String? resolvedAlbum;
    final bool resolvedVerified;
    if (isAlbumBrowse && hasHeaderAlbum && !parsed.isEpisode) {
      // On an album detail page, the header title is always canonical.
      resolvedAlbum = trimmedHeaderAlbum;
      resolvedVerified = true;
    } else if (sanitizedAlbum != null) {
      resolvedAlbum = sanitizedAlbum;
      resolvedVerified = parsed.albumVerified;
    } else {
      resolvedAlbum = null;
      resolvedVerified = false;
    }
    return parsed.copyWith(
      artist: parsed.artist.isEmpty && (headerArtist?.isNotEmpty ?? false)
          ? headerArtist
          : parsed.artist,
      album: resolvedAlbum,
      clearAlbum: resolvedAlbum == null,
      albumVerified: resolvedVerified,
      artworkUrl: parsed.artworkUrl ?? headerArtwork,
    );
  }

  /// アルバム・プレイリスト詳細 browse レスポンスから楽曲一覧を抽出する。
  static List<YtmTrack> parseBrowseTracks(Map<String, dynamic> json) {
    String? headerAlbumTitle;
    String? headerArtist;
    String? headerArtwork;

    final twoColumn = _asMap(
      _asMap(json['contents'])?['twoColumnBrowseResultsRenderer'],
    );
    if (twoColumn != null) {
      final tabContents = _asList(
        _asMap(
          _asMap(
            _asMap(_asList(twoColumn['tabs']).firstOrNull)?['tabRenderer'],
          )?['content'],
        )?['sectionListRenderer']?['contents'],
      );
      for (final item in tabContents) {
        final map = _asMap(item);
        if (map == null) continue;
        final responsiveHeader = _asMap(map['musicResponsiveHeaderRenderer']);
        if (responsiveHeader != null) {
          headerAlbumTitle ??= _extractText(responsiveHeader['title']);
          headerArtist ??= _extractArtistFromSubtitle(
            _extractRunsList(responsiveHeader['straplineTextOne']),
          );
          headerArtwork ??= extractBestThumbnailUrl(
            responsiveHeader['thumbnail'],
          );
        }
      }
    }

    final singleHeader = _asMap(
      _asMap(json['header'])?['musicDetailHeaderRenderer'],
    );
    if (singleHeader != null) {
      headerAlbumTitle ??= _extractText(singleHeader['title']);
      headerArtist ??= _extractArtistFromSubtitle(
        _extractRunsList(singleHeader['subtitle']),
      );
      headerArtwork ??= extractBestThumbnailUrl(singleHeader['thumbnail']);
    }

    final tracks = <YtmTrack>[];
    final sections = _extractSectionContents(json);
    // プレイリストの曲の棚がある時は、ほかの曲の棚（おすすめなど）を混ぜない。
    final hasPlaylistShelf = sections.any(
      (sec) => _asMap(sec)?['musicPlaylistShelfRenderer'] != null,
    );
    for (final section in sections) {
      final map = _asMap(section);
      if (map == null) continue;
      // アーティスト画面の「もっと見る」はカードのグリッドで返る。
      final grid = _asMap(map['gridRenderer']);
      if (grid != null) {
        // "More" pages of an artist: episode rows carry no artist name.
        final owner =
            _extractText(
              _asMap(_asMap(json['header'])?['musicHeaderRenderer'])?['title'],
            )?.trim() ??
            '';
        for (final t in _parseShelfItems(grid['items'])) {
          tracks.add(
            t.isEpisode && t.artist.isEmpty ? t.copyWith(artist: owner) : t,
          );
        }
        continue;
      }
      final shelf =
          (hasPlaylistShelf ? null : _asMap(map['musicShelfRenderer'])) ??
          _asMap(map['musicPlaylistShelfRenderer']);
      if (shelf == null) continue;

      for (final rawItem in _asList(shelf['contents'])) {
        final itemMap = _asMap(rawItem);
        if (itemMap == null) continue;
        final listItem = _asMap(itemMap['musicResponsiveListItemRenderer']);
        if (listItem != null) {
          final parsed = _parseResponsiveListItem(listItem);
          if (parsed != null) {
            tracks.add(
              _applyBrowseHeaderContext(
                parsed,
                isAlbumBrowse: !hasPlaylistShelf,
                headerAlbumTitle: headerAlbumTitle,
                headerArtist: headerArtist,
                headerArtwork: headerArtwork,
              ),
            );
          }
          continue;
        }
        final twoRow = _asMap(itemMap['musicTwoRowItemRenderer']);
        if (twoRow != null) {
          final parsed = _parseTwoRowItem(twoRow);
          if (parsed != null) {
            tracks.add(
              _applyBrowseHeaderContext(
                parsed,
                isAlbumBrowse: !hasPlaylistShelf,
                headerAlbumTitle: headerAlbumTitle,
                headerArtist: headerArtist,
                headerArtwork: headerArtwork,
              ),
            );
          }
          continue;
        }
        final episode = YtmPodcastParser.parseEpisodeItem(itemMap);
        if (episode != null) tracks.add(episode.track);
      }
    }

    return tracks;
  }

  /// `FEmusic_history` の応答から、日付区切りの棚（今日・昨日など）を
  /// またいで新しい順に単曲を取り出す。再生できない項目と重複は除く。
  /// プレイリスト用のヘッダー補完（アルバム名など）は行わない。
  static List<YtmTrack> parsePlaybackHistory(
    Map<String, dynamic> json, {
    int limit = 50,
  }) {
    final tracks = <YtmTrack>[];
    final seen = <String>{};
    for (final section in _extractSectionContents(json)) {
      final shelf = _asMap(_asMap(section)?['musicShelfRenderer']);
      if (shelf == null) continue;
      for (final track in _parseShelfItems(shelf['contents'])) {
        if (!track.isPlayable || !seen.add(track.videoId)) continue;
        tracks.add(track);
        if (tracks.length >= limit) return tracks;
      }
    }
    return tracks;
  }

  /// Rows of [videoId] in a `FEmusic_history` response and the tokens that
  /// remove them. Fewer tokens than rows means that some cannot be removed.
  static ({int rows, List<String> tokens}) parseHistoryRemovalTokens(
    Map<String, dynamic> json,
    String videoId,
  ) {
    var rows = 0;
    final tokens = <String>[];
    for (final section in _extractSectionContents(json)) {
      final shelf = _asMap(_asMap(section)?['musicShelfRenderer']);
      for (final raw in _asList(shelf?['contents'])) {
        final parsed = _parseShelfItems([raw]);
        if (!parsed.any((t) => t.isPlayable && t.videoId == videoId)) continue;
        rows++;
        final row = _asMap(raw);
        final item =
            _asMap(row?['musicResponsiveListItemRenderer']) ??
            _asMap(row?['musicMultiRowListItemRenderer']);
        final token = _menuFeedbackToken(item?['menu'], 'REMOVE_FROM_HISTORY');
        if (token != null) tokens.add(token);
      }
    }
    return (rows: rows, tokens: tokens);
  }

  /// 認証済み `player` 応答から再生記録 URL（履歴への記録先）を取り出す。
  static String? extractPlaybackStatsUrl(Map<String, dynamic> json) =>
      extractStatsUrl(json, 'videostatsPlaybackUrl');

  /// 認証済み `player` 応答の `playbackTracking` から [key] の記録 URL を取り出す。
  static String? extractStatsUrl(Map<String, dynamic> json, String key) {
    final tracking = _asMap(json['playbackTracking']);
    final stats = _asMap(tracking?[key]);
    final url = _asString(stats?['baseUrl'])?.trim();
    return (url == null || url.isEmpty) ? null : url;
  }

  /// `browse` の楽曲一覧の続き（2 ページ目以降）を取得するトークン。
  ///
  /// プレイリストは 1 ページ 100 曲で、棚の末尾の
  /// `continuationItemRenderer`（旧形式は棚の `continuations`）に続きの
  /// トークンが入る。セクション一覧自体の続き（別の棚）は対象外。
  static String? extractBrowseTracksContinuation(Map<String, dynamic> json) {
    for (final section in _extractSectionContents(json)) {
      final map = _asMap(section);
      if (map == null) continue;
      final shelf =
          _asMap(map['musicPlaylistShelfRenderer']) ??
          _asMap(map['musicShelfRenderer']);
      if (shelf == null) continue;
      final token =
          _continuationTokenFromItems(shelf['contents']) ??
          _legacyContinuationToken(shelf['continuations']);
      if (token != null) return token;
    }
    return null;
  }

  /// `browse`（continuation 指定）の応答から楽曲と次のトークンを抽出する。
  static ({List<YtmTrack> tracks, String? continuation})
  parseBrowseTracksContinuation(Map<String, dynamic> json) {
    final items = <Object?>[];
    String? legacyToken;
    for (final action in _asList(json['onResponseReceivedActions'])) {
      final append = _asMap(_asMap(action)?['appendContinuationItemsAction']);
      items.addAll(_asList(append?['continuationItems']));
    }
    final contents = _asMap(json['continuationContents']);
    final legacyShelf =
        _asMap(contents?['musicPlaylistShelfContinuation']) ??
        _asMap(contents?['musicShelfContinuation']);
    if (legacyShelf != null) {
      items.addAll(_asList(legacyShelf['contents']));
      legacyToken = _legacyContinuationToken(legacyShelf['continuations']);
    }

    final tracks = <YtmTrack>[];
    for (final rawItem in items) {
      final listItem = _asMap(
        _asMap(rawItem)?['musicResponsiveListItemRenderer'],
      );
      if (listItem == null) {
        final episode = YtmPodcastParser.parseEpisodeItem(rawItem);
        if (episode != null) tracks.add(episode.track);
        continue;
      }
      final parsed = _parseResponsiveListItem(listItem);
      if (parsed != null) tracks.add(parsed);
    }
    return (
      tracks: tracks,
      continuation: _continuationTokenFromItems(items) ?? legacyToken,
    );
  }

  static String? _continuationTokenFromItems(Object? items) {
    for (final item in _asList(items)) {
      final renderer = _asMap(_asMap(item)?['continuationItemRenderer']);
      if (renderer == null) continue;
      final token = _asString(
        _asMap(
          _asMap(renderer['continuationEndpoint'])?['continuationCommand'],
        )?['token'],
      )?.trim();
      if (token != null && token.isNotEmpty) return token;
    }
    return null;
  }

  static String? _legacyContinuationToken(Object? continuations) {
    for (final cont in _asList(continuations)) {
      final next = _asMap(_asMap(cont)?['nextContinuationData']);
      final token = _asString(next?['continuation'])?.trim();
      if (token != null && token.isNotEmpty) return token;
    }
    return null;
  }

  /// `search` レスポンスから楽曲・アルバム・プレイリスト一覧を抽出する。
  static List<YtmTrack> parseSearchResults(Map<String, dynamic> json) =>
      parseSearchPage(json).items;

  /// Parses one `search` response page (initial or continuation) into items
  /// and an optional next-page continuation token.
  ///
  /// When [allowShelfContinuation] is false (used for the multi-shelf
  /// `YtmSearchFilter.all` overview), per-shelf `musicShelfRenderer`
  /// continuations are ignored and only section-list continuations are read.
  static YtmSearchPage parseSearchPage(
    Map<String, dynamic> json, {
    bool allowShelfContinuation = true,
  }) {
    final results = <YtmTrack>[];
    String? continuation;

    final musicShelfCont = _asMap(
      _asMap(json['continuationContents'])?['musicShelfContinuation'],
    );
    if (musicShelfCont != null) {
      results.addAll(_parseShelfItems(musicShelfCont['contents']));
      continuation =
          _continuationTokenFromItems(musicShelfCont['contents']) ??
          _legacyContinuationToken(musicShelfCont['continuations']);
    } else {
      final sections = _extractSearchSections(json);
      String? sectionContinuation;
      for (final section in sections) {
        final map = _asMap(section);
        if (map == null) continue;
        // 「すべて」の一番上の結果（アーティスト・アルバム・曲のカード）
        final card = _asMap(map['musicCardShelfRenderer']);
        if (card != null) {
          final top = _parseTopResultCard(card);
          if (top != null) results.add(top);
          results.addAll(_parseShelfItems(card['contents']));
          continue;
        }
        final shelf = _asMap(map['musicShelfRenderer']);
        if (shelf != null) {
          results.addAll(_parseShelfItems(shelf['contents']));
          if (allowShelfContinuation) {
            continuation ??=
                _continuationTokenFromItems(shelf['contents']) ??
                _legacyContinuationToken(shelf['continuations']);
          }
          continue;
        }
        final listItem = _asMap(map['musicResponsiveListItemRenderer']);
        if (listItem != null) {
          final parsed = _parseResponsiveListItem(listItem);
          if (parsed != null) results.add(parsed);
          continue;
        }
        sectionContinuation ??= _continuationTokenFromItems([map]);
      }
      continuation ??=
          sectionContinuation ??
          _legacyContinuationToken(
            _extractSearchSectionList(json)?['continuations'],
          ) ??
          extractContinuationToken(json);
    }

    final seen = <String>{};
    final deduped = [
      for (final r in results)
        if (seen.add(r.isCollection ? 'b:${r.browseId}' : 'v:${r.videoId}')) r,
    ];
    return YtmSearchPage(items: deduped, continuation: continuation);
  }

  static YtmTrack? _parseTopResultCard(Map<String, dynamic> card) {
    final title = _extractText(card['title'])?.trim() ?? '';
    if (title.isEmpty) return null;
    final titleRun = _asMap(
      _asList(_asMap(card['title'])?['runs']).firstOrNull,
    );
    final nav =
        _asMap(titleRun?['navigationEndpoint']) ?? _asMap(card['onTap']);
    final rawBrowse = _asMap(nav?['browseEndpoint']);
    final episodeVideoId = _podcastEpisodeVideoIdOf(rawBrowse);
    final browse = episodeVideoId != null
        ? null
        : _openableBrowseEndpoint(rawBrowse);
    final watch =
        _asMap(nav?['watchEndpoint']) ??
        (episodeVideoId != null ? {'videoId': episodeVideoId} : null);
    final subtitleRuns = _extractRunsList(card['subtitle']);
    final refs = _collectRunRefs([card['subtitle']]);
    final meta = _parseMetadataTokens(
      subtitleRuns,
      linkedAlbumTitle: refs.albumTitle,
    );
    final artwork = extractBestThumbnailUrl(card['thumbnail']);
    final browseId = _asString(browse?['browseId']);
    if (browseId != null && browseId.isNotEmpty) {
      final type = _itemTypeOfBrowse(browse);
      return YtmTrack(
        videoId: '',
        isPodcastShow: _isPodcastShow(rawBrowse),
        title: title,
        artist: type == YtmItemType.artist ? '' : meta.artist,
        artworkUrl: artwork,
        browseId: browseId,
        subtitle: subtitleRuns.join(''),
        itemType: type,
        artists: refs.artists,
      );
    }
    final videoId = _asString(watch?['videoId']) ?? '';
    if (videoId.isEmpty) return null;
    return YtmTrack(
      videoId: videoId,
      episodeBrowseId: episodeVideoId == null ? null : 'MPED$episodeVideoId',
      title: title,
      artist: episodeVideoId == null
          ? meta.artist
          : _episodeArtist(meta, refs.artists),
      album: episodeVideoId == null ? meta.album : null,
      durationSeconds: meta.durationSeconds,
      artworkUrl: artwork,
      playlistId: _asString(watch?['playlistId']),
      subtitle: subtitleRuns.join(''),
      itemType: _itemTypeOfWatch(watch),
      musicVideoType: _musicVideoTypeOfWatch(watch),
      artists: refs.artists,
      albumBrowseId: refs.albumBrowseId,
      albumVerified: refs.albumTitle != null && meta.album != null,
      isExplicit: _hasExplicitBadge(card),
      liveKind: liveKindOf(card),
      likeCount: meta.likeCount,
    );
  }

  /// `next` レスポンスから再生キューと Lyrics/Related の browseId を抽出する。
  static YtmWatchNextResult parseWatchNext(Map<String, dynamic> json) {
    final watchNext = _asMap(
      _asMap(json['contents'])?['singleColumnMusicWatchNextResultsRenderer'],
    );
    final tabbed = _asMap(
      _asMap(watchNext?['tabbedRenderer'])?['watchNextTabbedResultsRenderer'],
    );
    final tabs = _asList(tabbed?['tabs']);

    final queue = <YtmTrack>[];
    final counterpartsByPrimaryId = <String, YtmCounterpartPair>{};
    final panelPrimaryVideoIds = <String>{};
    final wrappedPrimaryVideoIds = <String>{};
    var panelHasCounterpartSupport = false;
    String? lyricsBrowseId;
    String? relatedBrowseId;
    String? playlistId;

    for (var i = 0; i < tabs.length; i++) {
      final tab = _asMap(_asMap(tabs[i])?['tabRenderer']);
      if (tab == null) continue;

      final browseId = _asString(
        _asMap(_asMap(tab['endpoint'])?['browseEndpoint'])?['browseId'],
      );
      final titleLower = (_extractText(tab['title']) ?? '').toLowerCase();

      if (browseId != null) {
        if (browseId.startsWith('MPLYt_') ||
            titleLower.contains('歌詞') ||
            titleLower.contains('lyric')) {
          lyricsBrowseId ??= browseId;
        } else if (browseId.startsWith('MPTRt_') ||
            titleLower.contains('関連') ||
            titleLower.contains('related')) {
          relatedBrowseId ??= browseId;
        }
      }

      final queueContent = _asMap(
        _asMap(_asMap(tab['content'])?['musicQueueRenderer'])?['content'],
      );
      final playlistPanel = _asMap(queueContent?['playlistPanelRenderer']);
      if (playlistPanel != null) {
        playlistId ??= _asString(playlistPanel['playlistId']);
        for (final entry in _asList(playlistPanel['contents'])) {
          final entryMap = _asMap(entry);
          if (entryMap == null) continue;
          final wrapper = _asMap(entryMap['playlistPanelVideoWrapperRenderer']);
          final panelVideo =
              _asMap(entryMap['playlistPanelVideoRenderer']) ??
              _asMap(
                _asMap(
                  wrapper?['primaryRenderer'],
                )?['playlistPanelVideoRenderer'],
              );
          if (panelVideo == null) continue;
          final parsed = _parsePlaylistPanelVideo(panelVideo);
          if (parsed == null) continue;
          playlistId ??= parsed.playlistId;
          queue.add(parsed);
          panelPrimaryVideoIds.add(parsed.videoId);

          if (wrapper != null) {
            wrappedPrimaryVideoIds.add(parsed.videoId);
            final rawCounterparts = _asList(wrapper['counterpart']);
            if (rawCounterparts.isNotEmpty) {
              panelHasCounterpartSupport = true;
              final pair = _parseCounterpartPair(parsed, rawCounterparts);
              if (pair != null) {
                counterpartsByPrimaryId.putIfAbsent(parsed.videoId, () => pair);
              }
            }
          }
        }
      }
    }

    return YtmWatchNextResult(
      queue: queue,
      lyricsBrowseId: lyricsBrowseId,
      relatedBrowseId: relatedBrowseId,
      playlistId: playlistId,
      counterpartsByPrimaryId: counterpartsByPrimaryId,
      panelPrimaryVideoIds: panelPrimaryVideoIds,
      wrappedPrimaryVideoIds: wrappedPrimaryVideoIds,
      panelHasCounterpartSupport: panelHasCounterpartSupport,
      likeCount: _extractWatchNextLikeCount(json),
    );
  }

  /// Extracts an exact numeric like count from `WEB_REMIX` watch-next overlays
  /// (`segmentedLikeDislikeButtonViewModel.likeCountEntity`) when served.
  static int? _extractWatchNextLikeCount(Map<String, dynamic> json) {
    final overlays = _asMap(json['playerOverlays']);
    if (overlays == null) return null;
    final segmented = _findRendererRecursive(
      overlays,
      'segmentedLikeDislikeButtonViewModel',
    );
    if (segmented == null) return null;
    final entity = _asMap(segmented['likeCountEntity']);
    if (entity == null) return null;
    final likeStatus = _asString(
      _asMap(
        _asMap(
          _asMap(segmented['likeButtonViewModel'])?['likeButtonViewModel'],
        )?['likeStatusEntity'],
      )?['likeStatus'],
    );
    final raw = likeStatus == 'LIKED' || likeStatus == 'LIKE'
        ? (entity['likeCountIfLikedNumber'] ??
              entity['likeCountIfIndifferentNumber'])
        : (entity['likeCountIfIndifferentNumber'] ??
              entity['likeCountIfLikedNumber']);
    return _parseNonNegativeInt(raw);
  }

  /// Extracts the exact numeric like count from a `www.youtube.com` `WEB`
  /// `player` response (`microformat.playerMicroformatRenderer.likeCount`).
  static int? parseWebPlayerLikeCount(Map<String, dynamic> json) {
    final mf = _asMap(
      _asMap(json['microformat'])?['playerMicroformatRenderer'],
    );
    if (mf == null) return null;
    return _parseNonNegativeInt(mf['likeCount']);
  }

  static int? _parseNonNegativeInt(Object? raw) {
    if (raw is int) return raw >= 0 ? raw : null;
    if (raw is num) {
      final value = raw.toInt();
      return value >= 0 ? value : null;
    }
    if (raw is String) {
      final parsed = int.tryParse(raw.trim());
      return (parsed != null && parsed >= 0) ? parsed : null;
    }
    return null;
  }

  /// Extracts a matching ATV <-> OMV counterpart and its segment offset.
  static YtmCounterpartPair? _parseCounterpartPair(
    YtmTrack primary,
    List<dynamic> rawCounterparts,
  ) {
    final wantOmv = primary.isSongTrack;
    final wantAtv = primary.isVideoTrack;
    if (!wantOmv && !wantAtv) return null;

    for (final raw in rawCounterparts) {
      final entry = _asMap(raw);
      if (entry == null) continue;
      final panelVideo = _asMap(
        _asMap(entry['counterpartRenderer'])?['playlistPanelVideoRenderer'],
      );
      if (panelVideo == null) continue;
      final counterpart = _parsePlaylistPanelVideo(panelVideo);
      if (counterpart == null || counterpart.videoId == primary.videoId) {
        continue;
      }
      final matched = wantOmv
          ? counterpart.isOfficialMusicVideo
          : counterpart.musicVideoType == YtmMusicVideoType.atv;
      if (!matched) continue;

      final segments = _asList(_asMap(entry['segmentMap'])?['segment']);
      final firstSegment = segments.isNotEmpty ? _asMap(segments.first) : null;
      final counterpartStart = _parseIntValue(
        firstSegment?['counterpartVideoStartTimeMilliseconds'],
      );
      final primaryStart = _parseIntValue(
        firstSegment?['primaryVideoStartTimeMilliseconds'],
      );
      final rawOffsetMs = (counterpartStart != null && primaryStart != null)
          ? counterpartStart - primaryStart
          : 0;
      return YtmCounterpartPair(
        primaryVideoId: primary.videoId,
        counterpart: counterpart,
        rawOffsetMs: rawOffsetMs,
      );
    }
    return null;
  }

  static int? _parseIntValue(Object? raw) {
    return switch (raw) {
      int v => v,
      num v => v.toInt(),
      String s => int.tryParse(s.trim()),
      _ => null,
    };
  }

  /// `account/account_menu` レスポンスからサインイン中アカウント情報を抽出する。
  static YtmAccountInfo? parseAccountInfo(Map<String, dynamic> json) {
    final header = _findRendererRecursive(json, 'activeAccountHeaderRenderer');
    if (header == null) return null;
    final name = _extractText(header['accountName'])?.trim();
    if (name == null || name.isEmpty) return null;
    final handle = _extractText(header['channelHandle'])?.trim();
    final avatarUrl = extractBestThumbnailUrl(header['accountPhoto']);
    return YtmAccountInfo(
      name: name,
      handle: (handle == null || handle.isEmpty) ? null : handle,
      avatarUrl: avatarUrl,
    );
  }

  /// `browse(MPLYt_...)` レスポンスから YouTube Music 公式歌詞テキストを抽出する。
  static YtmOfficialLyricsData? parseOfficialLyrics(Map<String, dynamic> json) {
    final sections = _extractSectionContents(json);
    for (final section in sections) {
      final descShelf = _asMap(
        _asMap(section)?['musicDescriptionShelfRenderer'],
      );
      if (descShelf == null) continue;
      final text = _extractText(descShelf['description'])?.trim();
      if (text == null || text.isEmpty) continue;
      final footer = _extractText(descShelf['footer'])?.trim();
      return YtmOfficialLyricsData(
        text: text,
        sourceFooter: (footer == null || footer.isEmpty) ? null : footer,
      );
    }

    final fallback = _findDescriptionShelfRecursive(json);
    if (fallback != null) {
      final text = _extractText(fallback['description'])?.trim();
      if (text != null && text.isNotEmpty) {
        final footer = _extractText(fallback['footer'])?.trim();
        return YtmOfficialLyricsData(
          text: text,
          sourceFooter: (footer == null || footer.isEmpty) ? null : footer,
        );
      }
    }
    return null;
  }

  /// `player` レスポンスから playability 判定メッセージを取得する。
  static String? extractPlayabilityReason(Map<String, dynamic> json) {
    final statusMap = _asMap(json['playabilityStatus']);
    if (statusMap == null) return null;
    final status = _asString(statusMap['status']);
    if (status == 'OK') return null;
    return _asString(statusMap['reason']) ?? status;
  }

  /// `player` レスポンスから直接再生可能な音声ストリームを抽出する。
  static YtmStreamInfo? parsePlayerStream(
    Map<String, dynamic> json, {
    required String requestedVideoId,
    Map<String, String> headers = const {},
  }) {
    final playability = _asMap(json['playabilityStatus']);
    if (_asString(playability?['status']) != 'OK') {
      return null;
    }

    final streamingData = _asMap(json['streamingData']);
    if (streamingData == null) {
      return null;
    }

    final videoDetails = _asMap(json['videoDetails']);
    final isLive = videoDetails?['isLive'] == true;
    final durationSeconds = int.tryParse(
      _asString(videoDetails?['lengthSeconds']) ?? '',
    );
    final rawHls = _asString(streamingData['hlsManifestUrl'])?.trim();
    final hlsUrl = (rawHls != null && rawHls.isNotEmpty) ? rawHls : null;

    final candidates = <Map<String, dynamic>>[];
    for (final fmt in _asList(streamingData['adaptiveFormats'])) {
      final map = _asMap(fmt);
      if (map == null) continue;
      final mime = (_asString(map['mimeType']) ?? '').toLowerCase();
      final url = _asString(map['url']);
      if (url != null && url.isNotEmpty && mime.startsWith('audio/')) {
        candidates.add(map);
      }
    }

    if (candidates.isNotEmpty) {
      candidates.sort((a, b) {
        final aMime = (_asString(a['mimeType']) ?? '').toLowerCase();
        final bMime = (_asString(b['mimeType']) ?? '').toLowerCase();
        final aIsMp4 = aMime.startsWith('audio/mp4');
        final bIsMp4 = bMime.startsWith('audio/mp4');
        if (aIsMp4 != bIsMp4) {
          return aIsMp4 ? -1 : 1;
        }
        final aBitrate = (a['bitrate'] as num?)?.toInt() ?? 0;
        final bBitrate = (b['bitrate'] as num?)?.toInt() ?? 0;
        return bBitrate.compareTo(aBitrate);
      });

      final best = candidates.first;
      final url = _asString(best['url'])!;
      final rawApprox = best['approxDurationMs'];
      final approxMs = switch (rawApprox) {
        num n => n.toInt(),
        String s => int.tryParse(s.trim()),
        _ => null,
      };
      final resolvedDurationMs = (approxMs != null && approxMs > 0)
          ? approxMs
          : (durationSeconds != null && durationSeconds > 0
                ? durationSeconds * 1000
                : null);
      final resolvedDurationSeconds =
          durationSeconds ??
          (resolvedDurationMs != null
              ? (resolvedDurationMs / 1000).round()
              : null);
      return YtmStreamInfo(
        videoId: requestedVideoId,
        url: url,
        mimeType: _asString(best['mimeType']) ?? 'audio/mp4',
        bitrate: (best['bitrate'] as num?)?.toInt() ?? 0,
        durationSeconds: resolvedDurationSeconds,
        durationMs: resolvedDurationMs,
        hlsUrl: hlsUrl,
        expiresAt: parseStreamExpiry(url),
        isHls: false,
        isLive: isLive,
        headers: headers,
      );
    }

    if (hlsUrl != null) {
      final resolvedDurationMs =
          (durationSeconds != null && durationSeconds > 0)
          ? durationSeconds * 1000
          : null;
      return YtmStreamInfo(
        videoId: requestedVideoId,
        url: hlsUrl,
        mimeType: 'application/x-mpegURL',
        bitrate: 0,
        durationSeconds: durationSeconds,
        durationMs: resolvedDurationMs,
        hlsUrl: hlsUrl,
        expiresAt: parseStreamExpiry(hlsUrl),
        isHls: true,
        isLive: isLive,
        headers: headers,
      );
    }

    return null;
  }

  /// Extracts a candidate video+audio stream from a `player` response.
  ///
  /// When an HLS manifest URL is returned, [YtmStreamInfo.hasVideo] starts as
  /// `false` until the caller fetches the manifest and verifies video
  /// renditions via [inspectHlsVideoMaster] (live callers assume video
  /// instead). Any muxed `video/mp4` format is
  /// attached as [YtmStreamInfo.fallbackUrl] (or returned directly with
  /// `hasVideo: true` when no HLS manifest exists).
  static YtmStreamInfo? parsePlayerVideoStream(
    Map<String, dynamic> json, {
    required String requestedVideoId,
    Map<String, String> headers = const {},
  }) {
    final playability = _asMap(json['playabilityStatus']);
    if (_asString(playability?['status']) != 'OK') {
      return null;
    }

    final streamingData = _asMap(json['streamingData']);
    if (streamingData == null) {
      return null;
    }

    final videoDetails = _asMap(json['videoDetails']);
    final isLive = videoDetails?['isLive'] == true;
    final durationSeconds = int.tryParse(
      _asString(videoDetails?['lengthSeconds']) ?? '',
    );
    final rawHls = _asString(streamingData['hlsManifestUrl'])?.trim();
    final hlsUrl = (rawHls != null && rawHls.isNotEmpty) ? rawHls : null;

    final muxedCandidates = <Map<String, dynamic>>[];
    for (final fmt in _asList(streamingData['formats'])) {
      final map = _asMap(fmt);
      if (map == null) continue;
      final mime = (_asString(map['mimeType']) ?? '').toLowerCase();
      final url = _asString(map['url'])?.trim();
      if (url != null && url.isNotEmpty && mime.startsWith('video/mp4')) {
        muxedCandidates.add(map);
      }
    }

    Map<String, dynamic>? bestMuxed;
    if (muxedCandidates.isNotEmpty) {
      final capped = [
        for (final m in muxedCandidates)
          if (((m['height'] as num?)?.toInt() ?? 0) <= 1080) m,
      ];
      final pool = capped.isNotEmpty ? capped : muxedCandidates;
      pool.sort((a, b) {
        final ah = (a['height'] as num?)?.toInt() ?? 0;
        final bh = (b['height'] as num?)?.toInt() ?? 0;
        if (ah != bh) return bh.compareTo(ah);
        final ab = (a['bitrate'] as num?)?.toInt() ?? 0;
        final bb = (b['bitrate'] as num?)?.toInt() ?? 0;
        return bb.compareTo(ab);
      });
      bestMuxed = pool.first;
    }

    final muxedUrl = bestMuxed == null
        ? null
        : _asString(bestMuxed['url'])?.trim();
    final muxedWidth = (bestMuxed?['width'] as num?)?.toInt();
    final muxedHeight = (bestMuxed?['height'] as num?)?.toInt();
    final muxedBitrate = (bestMuxed?['bitrate'] as num?)?.toInt() ?? 0;
    final muxedMime = _asString(bestMuxed?['mimeType']) ?? 'video/mp4';
    final rawApprox = bestMuxed?['approxDurationMs'];
    final approxMs = _parseIntValue(rawApprox);
    final resolvedDurationMs = (approxMs != null && approxMs > 0)
        ? approxMs
        : (durationSeconds != null && durationSeconds > 0
              ? durationSeconds * 1000
              : null);
    final resolvedDurationSeconds =
        durationSeconds ??
        (resolvedDurationMs != null
            ? (resolvedDurationMs / 1000).round()
            : null);

    if (hlsUrl != null) {
      return YtmStreamInfo(
        videoId: requestedVideoId,
        url: hlsUrl,
        mimeType: 'application/x-mpegURL',
        bitrate: muxedBitrate,
        durationSeconds: resolvedDurationSeconds,
        durationMs: resolvedDurationMs,
        hlsUrl: hlsUrl,
        fallbackUrl: isLive ? null : muxedUrl,
        expiresAt: parseStreamExpiry(hlsUrl),
        isHls: true,
        isLive: isLive,
        hasVideo: false,
        videoWidth: muxedWidth,
        videoHeight: muxedHeight,
        headers: headers,
      );
    }

    if (!isLive && muxedUrl != null && muxedUrl.isNotEmpty) {
      return YtmStreamInfo(
        videoId: requestedVideoId,
        url: muxedUrl,
        mimeType: muxedMime,
        bitrate: muxedBitrate,
        durationSeconds: resolvedDurationSeconds,
        durationMs: resolvedDurationMs,
        expiresAt: parseStreamExpiry(muxedUrl),
        isHls: false,
        isLive: false,
        hasVideo: true,
        videoWidth: muxedWidth,
        videoHeight: muxedHeight,
        headers: headers,
      );
    }

    return null;
  }

  /// Inspects an HLS master playlist for real video renditions.
  ///
  /// Audio-only HLS manifests return `hasVideo: false`.
  static ({bool hasVideo, int? width, int? height}) inspectHlsVideoMaster(
    String masterM3u8,
  ) {
    final resRegex = RegExp(r'RESOLUTION=(\d+)x(\d+)', caseSensitive: false);
    final codecsRegex = RegExp(r'CODECS="([^"]+)"', caseSensitive: false);
    const videoCodecPrefixes = [
      'avc1',
      'avc3',
      'hev1',
      'hvc1',
      'vp09',
      'vp9',
      'av01',
      'mp4v',
    ];

    var hasVideo = false;
    int? bestWidth;
    int? bestHeight;

    for (final rawLine in masterM3u8.split('\n')) {
      final line = rawLine.trim();
      if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;

      final resMatch = resRegex.firstMatch(line);
      int? w;
      int? h;
      if (resMatch != null) {
        final parsedW = int.tryParse(resMatch.group(1) ?? '');
        final parsedH = int.tryParse(resMatch.group(2) ?? '');
        if (parsedW != null && parsedH != null && parsedW > 0 && parsedH > 0) {
          w = parsedW;
          h = parsedH;
          hasVideo = true;
        }
      }

      final codecsMatch = codecsRegex.firstMatch(line);
      if (codecsMatch != null) {
        final codecs = (codecsMatch.group(1) ?? '')
            .toLowerCase()
            .split(',')
            .map((c) => c.trim());
        if (codecs.any(
          (c) => videoCodecPrefixes.any((prefix) => c.startsWith(prefix)),
        )) {
          hasVideo = true;
        }
      }

      if (w != null && h != null) {
        if (bestHeight == null ||
            h > bestHeight ||
            (h == bestHeight && (bestWidth == null || w > bestWidth))) {
          bestWidth = w;
          bestHeight = h;
        }
      }
    }

    return (hasVideo: hasVideo, width: bestWidth, height: bestHeight);
  }

  /// HLS マスタープレイリストから音声専用メディアプレイリスト URL を抽出する。
  static String? extractBestHlsAudioPlaylistUrl(
    String masterM3u8, {
    String? baseUrl,
  }) {
    String? bestUrl;
    int? bestGroupRank;
    final uriRegex = RegExp(r'URI="([^"]+)"');
    final groupRegex = RegExp(r'GROUP-ID="([^"]+)"');

    for (final rawLine in masterM3u8.split('\n')) {
      final line = rawLine.trim();
      if (!line.startsWith('#EXT-X-MEDIA:') || !line.contains('TYPE=AUDIO')) {
        continue;
      }
      final uriMatch = uriRegex.firstMatch(line);
      if (uriMatch == null) continue;
      final rawUri = uriMatch.group(1)?.trim() ?? '';
      if (rawUri.isEmpty) continue;

      String resolved = rawUri;
      if (baseUrl != null && baseUrl.isNotEmpty) {
        final base = Uri.tryParse(baseUrl);
        if (base != null) {
          resolved = base.resolve(rawUri).toString();
        }
      }

      final groupId = groupRegex.firstMatch(line)?.group(1)?.trim();
      if (groupId == '234') {
        return resolved;
      }

      final numericGroup = groupId == null ? null : int.tryParse(groupId);
      if (numericGroup != null) {
        if (bestGroupRank == null || numericGroup >= bestGroupRank) {
          bestGroupRank = numericGroup;
          bestUrl = resolved;
        }
      } else if (bestGroupRank == null) {
        bestUrl = resolved;
      }
    }

    return bestUrl;
  }

  /// ストリーム URL の `expire` クエリまたは `/expire/<epoch>/` パスから失効時刻を復元する。
  static DateTime? parseStreamExpiry(String url) {
    final uri = Uri.tryParse(url);
    final rawExpire =
        uri?.queryParameters['expire'] ??
        RegExp(r'/expire/(\d+)').firstMatch(url)?.group(1);
    final epochSec = rawExpire == null ? null : int.tryParse(rawExpire);
    if (epochSec == null || epochSec <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(epochSec * 1000, isUtc: true);
  }

  static final RegExp _spelledDuration = RegExp(
    r'^(?:(\d+)\s*時間)?\s*(?:(\d+)\s*分)?\s*(?:(\d+)\s*秒)?$',
  );

  /// `"3:54"` や `"1:02:03"` の再生時間表記を秒数に変換する。
  /// Also reads the spelled-out form used for episodes (`4 分 44 秒`).
  static int? parseDurationSeconds(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    final spelled = _spelledDuration.firstMatch(trimmed);
    if (trimmed.isNotEmpty && spelled != null) {
      int part(int i) => int.tryParse(spelled.group(i) ?? '') ?? 0;
      return part(1) * 3600 + part(2) * 60 + part(3);
    }
    final match = RegExp(r'^(\d+:)?(\d{1,2}):(\d{2})$').firstMatch(trimmed);
    if (match == null) return null;

    final parts = trimmed.split(':').map(int.tryParse).toList();
    if (parts.any((e) => e == null)) return null;

    if (parts.length == 2) {
      return parts[0]! * 60 + parts[1]!;
    }
    if (parts.length == 3) {
      return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
    }
    return null;
  }

  /// サムネイルオブジェクトから最高解像度の URL を取り出し、`googleusercontent.com` / `ggpht.com` は高解像度化する。
  static String? extractBestThumbnailUrl(
    dynamic container, {
    int targetSize = 544,
  }) {
    final map = _asMap(container);
    if (map == null) return null;

    var thumbnails = _asList(map['thumbnails']);
    if (thumbnails.isEmpty) {
      for (final nestedKey in const [
        'thumbnail',
        'foregroundThumbnail',
        'backgroundThumbnail',
      ]) {
        final inner = _asMap(map[nestedKey]);
        if (inner == null) continue;
        final nestedUrl = extractBestThumbnailUrl(
          inner,
          targetSize: targetSize,
        );
        if (nestedUrl != null) return nestedUrl;
      }
      for (final rendererKey in const [
        'musicThumbnailRenderer',
        'croppedSquareThumbnailRenderer',
        'playlistThumbnailRenderer',
        'playlistCustomThumbnailRenderer',
        'musicMultiThumbnailRenderer',
      ]) {
        final renderer = _asMap(map[rendererKey]);
        if (renderer == null) continue;
        final nestedUrl = extractBestThumbnailUrl(
          renderer,
          targetSize: targetSize,
        );
        if (nestedUrl != null) return nestedUrl;
      }
      return null;
    }

    String? bestUrl;
    var bestArea = -1;
    for (final entry in thumbnails) {
      final item = _asMap(entry);
      if (item == null) continue;
      var url = _asString(item['url']);
      var width = (item['width'] as num?)?.toInt() ?? 0;
      var height = (item['height'] as num?)?.toInt() ?? 0;
      if ((url == null || url.isEmpty) && item.containsKey('thumbnails')) {
        final nested = extractBestThumbnailUrl(item, targetSize: targetSize);
        if (nested != null && nested.isNotEmpty) {
          url = nested;
          width = targetSize;
          height = targetSize;
        }
      }
      if (url == null || url.isEmpty) continue;
      final area = width * height;
      if (bestUrl == null || area >= bestArea) {
        bestUrl = url;
        bestArea = area;
      }
    }

    if (bestUrl == null) return null;
    return upscaleThumbnailUrl(bestUrl, targetSize: targetSize);
  }

  static String upscaleThumbnailUrl(String rawUrl, {int targetSize = 544}) {
    var url = rawUrl.trim();
    if (url.startsWith('//')) {
      url = 'https:$url';
    } else if (url.startsWith('/')) {
      url = 'https://music.youtube.com$url';
    } else if (url.startsWith('http://')) {
      url = 'https://${url.substring(7)}';
    }
    final uri = Uri.tryParse(url);
    final hostLower = uri?.host.toLowerCase() ?? '';
    if (hostLower.contains('googleusercontent.com') ||
        hostLower.contains('ggpht.com')) {
      final hasCircleCrop = RegExp(r'=s\d+-c-k').hasMatch(url);
      if (hasCircleCrop) {
        url = url.replaceFirst(RegExp(r'=s\d+'), '=s$targetSize');
      } else {
        url = url.replaceFirst(
          RegExp(r'=(w\d+-h\d+|s\d+)[^/\s]*$'),
          '=w$targetSize-h$targetSize-l90-rj',
        );
      }
    }
    return url;
  }

  static Map<String, dynamic>? _extractSectionList(Map<String, dynamic> json) {
    final contents = _asMap(json['contents']);
    if (contents != null) {
      final singleBrowse = _asMap(
        contents['singleColumnBrowseResultsRenderer'],
      );
      if (singleBrowse != null) {
        for (final tab in _asList(singleBrowse['tabs'])) {
          final sectionList = _asMap(
            _asMap(
              _asMap(_asMap(tab)?['tabRenderer'])?['content'],
            )?['sectionListRenderer'],
          );
          if (sectionList != null &&
              _asList(sectionList['contents']).isNotEmpty) {
            return sectionList;
          }
        }
      }

      final twoColumn = _asMap(contents['twoColumnBrowseResultsRenderer']);
      if (twoColumn != null) {
        final secList = _asMap(
          _asMap(twoColumn['secondaryContents'])?['sectionListRenderer'],
        );
        if (secList != null && _asList(secList['contents']).isNotEmpty) {
          return secList;
        }

        for (final tab in _asList(twoColumn['tabs'])) {
          final sectionList = _asMap(
            _asMap(
              _asMap(_asMap(tab)?['tabRenderer'])?['content'],
            )?['sectionListRenderer'],
          );
          if (sectionList != null &&
              _asList(sectionList['contents']).isNotEmpty) {
            return sectionList;
          }
        }
      }

      final directSectionList = _asMap(contents['sectionListRenderer']);
      if (directSectionList != null &&
          _asList(directSectionList['contents']).isNotEmpty) {
        return directSectionList;
      }
    }

    final continuation = _asMap(json['continuationContents']);
    final sectionCont = _asMap(continuation?['sectionListContinuation']);
    if (sectionCont != null && _asList(sectionCont['contents']).isNotEmpty) {
      return sectionCont;
    }

    return null;
  }

  static List<dynamic> _extractSectionContents(Map<String, dynamic> json) {
    final contents = _asList(_extractSectionList(json)?['contents']);
    if (contents.isNotEmpty) return contents;
    // 続き取得の新形式（appendContinuationItemsAction）では、棚そのものが
    // continuationItems に並ぶ。旧形式の sectionListContinuation と同じく
    // セクション一覧として扱う（#112: ホームの続きの棚が無言で落ちていた）。
    return _appendContinuationItems(json);
  }

  /// `onResponseReceivedActions` の appendContinuationItemsAction が運ぶ
  /// 項目一覧（新形式の続き応答）。無ければ空。
  static List<dynamic> _appendContinuationItems(Map<String, dynamic> json) {
    final items = <dynamic>[];
    for (final action in _asList(json['onResponseReceivedActions'])) {
      final append = _asMap(_asMap(action)?['appendContinuationItemsAction']);
      items.addAll(_asList(append?['continuationItems']));
    }
    return items;
  }

  /// browse / search レスポンスの continuation トークンを抽出する。
  static String? extractContinuationToken(Map<String, dynamic> json) {
    final sectionList = _extractSectionList(json);
    for (final cont in _asList(sectionList?['continuations'])) {
      final nextData = _asMap(_asMap(cont)?['nextContinuationData']);
      final token = _asString(nextData?['continuation'])?.trim();
      if (token != null && token.isNotEmpty) {
        return token;
      }
    }
    // セクションが空でも続きだけある応答（sectionListContinuation）や、
    // 新形式（appendContinuationItemsAction）の末尾の
    // continuationItemRenderer からも取る（#112）。
    final sectionCont = _asMap(
      _asMap(json['continuationContents'])?['sectionListContinuation'],
    );
    for (final cont in _asList(sectionCont?['continuations'])) {
      final nextData = _asMap(_asMap(cont)?['nextContinuationData']);
      final token = _asString(nextData?['continuation'])?.trim();
      if (token != null && token.isNotEmpty) {
        return token;
      }
    }
    for (final item in [
      ..._asList(sectionList?['contents']),
      ..._asList(sectionCont?['contents']),
      ..._appendContinuationItems(json),
    ]) {
      final renderer = _asMap(_asMap(item)?['continuationItemRenderer']);
      final cmd = _asMap(
        _asMap(renderer?['continuationEndpoint'])?['continuationCommand'],
      );
      final token = _asString(cmd?['token'])?.trim();
      if (token != null && token.isNotEmpty) {
        return token;
      }
    }
    return null;
  }

  static Map<String, dynamic>? _extractSearchSectionList(
    Map<String, dynamic> json,
  ) {
    final contents = _asMap(json['contents']);
    final tabbed = _asMap(contents?['tabbedSearchResultsRenderer']);
    if (tabbed != null) {
      for (final tab in _asList(tabbed['tabs'])) {
        final tabRenderer = _asMap(_asMap(tab)?['tabRenderer']);
        if (tabRenderer == null) continue;
        final isSelected = tabRenderer['selected'] == true;
        final sectionList = _asMap(
          _asMap(tabRenderer['content'])?['sectionListRenderer'],
        );
        final items = _asList(sectionList?['contents']);
        if (items.isNotEmpty && (isSelected || tabsCountIsOne(tabbed))) {
          return sectionList;
        }
      }
      for (final tab in _asList(tabbed['tabs'])) {
        final tabRenderer = _asMap(_asMap(tab)?['tabRenderer']);
        final sectionList = _asMap(
          _asMap(tabRenderer?['content'])?['sectionListRenderer'],
        );
        final items = _asList(sectionList?['contents']);
        if (items.isNotEmpty) return sectionList;
      }
    }
    return _extractSectionList(json);
  }

  static List<dynamic> _extractSearchSections(Map<String, dynamic> json) {
    final sectionList = _extractSearchSectionList(json);
    final items = _asList(sectionList?['contents']);
    if (items.isNotEmpty) return items;
    return _extractSectionContents(json);
  }

  static bool tabsCountIsOne(Map<String, dynamic> tabbed) {
    return _asList(tabbed['tabs']).length == 1;
  }

  static List<YtmTrack> _parseShelfItems(dynamic rawItems) {
    final items = <YtmTrack>[];
    for (final entry in _asList(rawItems)) {
      final map = _asMap(entry);
      if (map == null) continue;

      final listItem = _asMap(map['musicResponsiveListItemRenderer']);
      if (listItem != null) {
        final parsed = _parseResponsiveListItem(listItem);
        if (parsed != null) {
          items.add(parsed);
        }
        continue;
      }

      final twoRow = _asMap(map['musicTwoRowItemRenderer']);
      if (twoRow != null) {
        final parsed = _parseTwoRowItem(twoRow);
        if (parsed != null) {
          items.add(parsed);
        }
        continue;
      }

      final episode = YtmPodcastParser.parseEpisodeItem(map);
      if (episode != null) items.add(episode.track);
    }
    return items;
  }

  /// Parses a shelf made only of episode rows, or null for any other shelf.
  static List<YtmEpisode>? _parseEpisodeItems(Object? rawItems) {
    final raw = _asList(rawItems);
    if (raw.isEmpty ||
        !raw.every(
          (r) => _asMap(r)?['musicMultiRowListItemRenderer'] != null,
        )) {
      return null;
    }
    final seen = <String>{};
    final episodes = [
      for (final r in raw)
        if (YtmPodcastParser.parseEpisodeItem(r) case final episode?)
          if (seen.add(episode.track.videoId)) episode,
    ];
    return episodes.isEmpty ? null : episodes;
  }

  /// Artist references among the runs of [texts].
  static List<YtmArtistRef> artistRefsOf(List<Object?> texts) =>
      _collectRunRefs(texts).artists;

  static YtmTrack? _parseResponsiveListItem(Map<String, dynamic> item) {
    final flexColumns = _asList(item['flexColumns']);
    if (flexColumns.isEmpty) return null;

    final col0Text = _asMap(
      _asMap(flexColumns[0])?['musicResponsiveListItemFlexColumnRenderer'],
    )?['text'];
    final title = _extractText(col0Text)?.trim() ?? '';
    if (title.isEmpty) return null;

    final navMap = _asMap(item['navigationEndpoint']);
    final col0Watch = _extractWatchEndpoint(col0Text);
    final navWatch = _asMap(navMap?['watchEndpoint']);
    final playlistItemVideoId = _asString(
      _asMap(item['playlistItemData'])?['videoId'],
    );
    final rawBrowseEndpoint =
        _asMap(navMap?['browseEndpoint']) ??
        ((playlistItemVideoId == null && col0Watch == null && navWatch == null)
            ? _extractBrowseEndpoint(col0Text)
            : null);
    // Playlist and search rows link the episode page only from the title.
    final episodeVideoId =
        _podcastEpisodeVideoIdOf(rawBrowseEndpoint) ??
        _podcastEpisodeVideoIdOf(_extractBrowseEndpoint(col0Text));
    final browseEndpoint = episodeVideoId != null
        ? null
        : _openableBrowseEndpoint(rawBrowseEndpoint);
    final browseId = _asString(browseEndpoint?['browseId']);
    final isCollectionItem = browseId != null && browseId.isNotEmpty;

    final overlayWatch = _extractWatchEndpointFromOverlay(item['overlay']);
    final overlayWatchPlaylist = _extractWatchPlaylistEndpointFromOverlay(
      item['overlay'],
    );

    final String videoId;
    final String? playlistId;
    if (isCollectionItem) {
      final mixId = ytmDynamicMixPlaylistId(browseId);
      // ミックスは browse で中身が取れないので、起点の曲を再生できるようにする。
      videoId = mixId == null
          ? ''
          : (_asString(overlayWatch?['videoId']) ??
                _asString((col0Watch ?? navWatch)?['videoId']) ??
                ytmMixSeedVideoId(mixId) ??
                '');
      playlistId =
          _asString(overlayWatchPlaylist?['playlistId']) ??
          _asString(overlayWatch?['playlistId']) ??
          mixId;
    } else {
      final watchEndpoint = col0Watch ?? overlayWatch ?? navWatch;
      videoId =
          playlistItemVideoId ??
          _asString(watchEndpoint?['videoId']) ??
          episodeVideoId ??
          '';
      playlistId =
          _asString(watchEndpoint?['playlistId']) ??
          _asString(overlayWatchPlaylist?['playlistId']);
    }

    if (videoId.isEmpty && !isCollectionItem) {
      return null;
    }

    final subtitleRuns = flexColumns.length > 1
        ? _extractRunsList(
            _asMap(
              _asMap(
                flexColumns[1],
              )?['musicResponsiveListItemFlexColumnRenderer'],
            )?['text'],
          )
        : const <String>[];

    final fixedRuns = <String>[
      for (final fc in _asList(item['fixedColumns']))
        ..._extractRunsList(
          _asMap(
            _asMap(fc)?['musicResponsiveListItemFixedColumnRenderer'],
          )?['text'],
        ),
    ];

    // プレイリストの行ではアルバムが 3 列目にあるため、2 列目以降を全て見る。
    final refs = _collectRunRefs([
      for (var i = 1; i < flexColumns.length; i++)
        _asMap(
          _asMap(flexColumns[i])?['musicResponsiveListItemFlexColumnRenderer'],
        )?['text'],
    ]);
    final parsedMeta = _parseMetadataTokens(
      subtitleRuns,
      extraSegments: fixedRuns,
      linkedAlbumTitle: refs.albumTitle,
    );
    final artworkUrl = extractBestThumbnailUrl(
      item['thumbnail'] ?? item['thumbnailRenderer'],
    );
    final setVideoId = _asString(
      _asMap(item['playlistItemData'])?['playlistSetVideoId'],
    );
    final pinMeta = _extractPinMeta(item['menu']);
    final isEpisode = !isCollectionItem && episodeVideoId != null;

    return YtmTrack(
      videoId: videoId,
      episodeBrowseId: isEpisode ? 'MPED$episodeVideoId' : null,
      isPodcastShow: isCollectionItem && _isPodcastShow(rawBrowseEndpoint),
      title: title,
      artist: isEpisode
          ? _episodeArtist(parsedMeta, refs.artists)
          : parsedMeta.artist,
      album: isEpisode ? null : parsedMeta.album,
      durationSeconds: parsedMeta.durationSeconds,
      artworkUrl: artworkUrl,
      browseId: browseId,
      playlistId: playlistId,
      subtitle: subtitleRuns.join(''),
      itemType: isCollectionItem
          ? _itemTypeOfBrowse(browseEndpoint)
          : _itemTypeOfWatch(col0Watch ?? overlayWatch ?? navWatch),
      musicVideoType: isCollectionItem
          ? null
          : _musicVideoTypeOfWatch(col0Watch ?? overlayWatch ?? navWatch),
      artists: refs.artists,
      albumBrowseId: refs.albumBrowseId,
      albumVerified: refs.albumTitle != null && parsedMeta.album != null,
      itemCount: isCollectionItem ? _itemCountOf(subtitleRuns) : null,
      setVideoId: setVideoId,
      isPinned: pinMeta.isPinned,
      pinFeedbackToken: pinMeta.pinToken,
      unpinFeedbackToken: pinMeta.unpinToken,
      notInterestedToken: _menuFeedbackToken(item['menu'], 'NOT_INTERESTED'),
      isExplicit: _hasExplicitBadge(item),
      liveKind: liveKindOf(item),
      likeCount: parsedMeta.likeCount,
    );
  }

  static YtmTrack? _parseTwoRowItem(Map<String, dynamic> item) {
    final title = _extractText(item['title'])?.trim() ?? '';
    if (title.isEmpty) return null;

    final navEndpoint = _asMap(item['navigationEndpoint']);
    final navWatch = _asMap(navEndpoint?['watchEndpoint']);
    final watchPlaylist = _asMap(navEndpoint?['watchPlaylistEndpoint']);
    final rawBrowseEndpoint =
        _asMap(navEndpoint?['browseEndpoint']) ??
        (navWatch == null ? _extractBrowseEndpoint(item['title']) : null);
    final episodeVideoId = _podcastEpisodeVideoIdOf(rawBrowseEndpoint);
    final browseEndpoint = episodeVideoId != null
        ? null
        : _openableBrowseEndpoint(rawBrowseEndpoint);
    final browseId = _asString(browseEndpoint?['browseId']);
    final isCollectionItem = browseId != null && browseId.isNotEmpty;

    final overlayWatch = _extractWatchEndpointFromOverlay(
      item['thumbnailOverlay'],
    );
    final overlayWatchPlaylist = _extractWatchPlaylistEndpointFromOverlay(
      item['thumbnailOverlay'],
    );

    final String videoId;
    final String? playlistId;
    if (isCollectionItem) {
      final mixId = ytmDynamicMixPlaylistId(browseId);
      // ミックスは browse で中身が取れないので、起点の曲を再生できるようにする。
      videoId = mixId == null
          ? ''
          : (_asString(overlayWatch?['videoId']) ??
                _asString(navWatch?['videoId']) ??
                ytmMixSeedVideoId(mixId) ??
                '');
      playlistId =
          _asString(watchPlaylist?['playlistId']) ??
          _asString(overlayWatchPlaylist?['playlistId']) ??
          _asString(overlayWatch?['playlistId']) ??
          mixId;
    } else {
      final watchEndpoint = navWatch ?? overlayWatch;
      videoId = _asString(watchEndpoint?['videoId']) ?? episodeVideoId ?? '';
      playlistId =
          _asString(watchEndpoint?['playlistId']) ??
          _asString(watchPlaylist?['playlistId']) ??
          _asString(overlayWatchPlaylist?['playlistId']);
    }

    if (videoId.isEmpty &&
        !isCollectionItem &&
        (playlistId == null || playlistId.isEmpty)) {
      return null;
    }

    final subtitleRuns = _extractRunsList(item['subtitle']);
    final refs = _collectRunRefs([item['subtitle']]);
    final parsedMeta = _parseMetadataTokens(
      subtitleRuns,
      linkedAlbumTitle: refs.albumTitle,
    );
    final artworkUrl = extractBestThumbnailUrl(
      item['thumbnailRenderer'] ?? item['thumbnail'],
    );
    final pinMeta = _extractPinMeta(item['menu']);
    final isEpisode = !isCollectionItem && episodeVideoId != null;

    return YtmTrack(
      videoId: videoId,
      episodeBrowseId: isEpisode ? 'MPED$episodeVideoId' : null,
      isPodcastShow: isCollectionItem && _isPodcastShow(rawBrowseEndpoint),
      title: title,
      artist: isEpisode
          ? _episodeArtist(parsedMeta, refs.artists)
          : parsedMeta.artist,
      album: isEpisode ? null : parsedMeta.album,
      durationSeconds: parsedMeta.durationSeconds,
      artworkUrl: artworkUrl,
      browseId: browseId,
      playlistId: playlistId,
      subtitle: subtitleRuns.join(''),
      itemType: isCollectionItem
          ? _itemTypeOfBrowse(browseEndpoint)
          : (videoId.isEmpty
                ? YtmItemType.playlist
                : _itemTypeOfWatch(navWatch ?? overlayWatch)),
      musicVideoType: (isCollectionItem || videoId.isEmpty)
          ? null
          : _musicVideoTypeOfWatch(navWatch ?? overlayWatch),
      artists: refs.artists,
      albumBrowseId: refs.albumBrowseId,
      albumVerified: refs.albumTitle != null && parsedMeta.album != null,
      itemCount: isCollectionItem ? _itemCountOf(subtitleRuns) : null,
      isPinned: pinMeta.isPinned,
      pinFeedbackToken: pinMeta.pinToken,
      unpinFeedbackToken: pinMeta.unpinToken,
      notInterestedToken: _menuFeedbackToken(item['menu'], 'NOT_INTERESTED'),
      isExplicit: _hasExplicitBadge(item),
      liveKind: liveKindOf(item),
      likeCount: parsedMeta.likeCount,
    );
  }

  /// `badges` / `subtitleBadges` 等に含まれる `MUSIC_EXPLICIT_BADGE` を検出する。
  static bool _hasExplicitBadge(Map<String, dynamic> obj) {
    for (final key in const ['badges', 'subtitleBadges', 'titleBadges']) {
      for (final raw in _asList(obj[key])) {
        final badge = _asMap(_asMap(raw)?['musicInlineBadgeRenderer']);
        final iconType = _asString(_asMap(badge?['icon'])?['iconType']);
        if (iconType == 'MUSIC_EXPLICIT_BADGE') {
          return true;
        }
      }
    }
    return false;
  }

  /// ステーションの LIVE バッジのラベル。InnerTube のリクエスト言語は
  /// `hl: ja` 固定のため、この文字列で判定できる。
  static const String stationBadgeLabel = 'ステーション';

  /// 項目の LIVE バッジ（`liveBadgeRenderer` / `liveBadge`）からライブ配信の
  /// 種類を判定する。ラベルが [stationBadgeLabel] ならステーション、それ以外の
  /// LIVE バッジは配信中ライブ。メニュー・遷移先・再生ボタン（`menu` /
  /// `navigationEndpoint` / `thumbnailOverlay`）の中は見ない。
  static YtmLiveKind liveKindOf(Map<String, dynamic> obj) {
    var found = YtmLiveKind.none;
    void visit(Object? node, int depth) {
      if (found == YtmLiveKind.station || depth > 12) return;
      if (node is List) {
        for (final child in node) {
          visit(child, depth + 1);
        }
        return;
      }
      if (node is! Map) return;
      for (final entry in node.entries) {
        final key = entry.key;
        if (key == 'menu' ||
            key == 'navigationEndpoint' ||
            key == 'thumbnailOverlay') {
          continue;
        }
        if (key == 'liveBadgeRenderer' || key == 'liveBadge') {
          final badge = _asMap(entry.value);
          final label = _extractText(badge?['label'])?.trim();
          found = label == stationBadgeLabel
              ? YtmLiveKind.station
              : YtmLiveKind.live;
          if (found == YtmLiveKind.station) return;
          continue;
        }
        visit(entry.value, depth + 1);
      }
    }

    visit(obj, 0);
    return found;
  }

  /// メニュー内の `KEEP` / `KEEP_OFF` トグルから YTM 同期ピン留め状態とトークンを抽出する。
  static ({bool isPinned, String? pinToken, String? unpinToken})
  _extractPinMeta(dynamic menuObj) {
    final items = _asList(_asMap(_asMap(menuObj)?['menuRenderer'])?['items']);
    for (final raw in items) {
      final toggle = _asMap(_asMap(raw)?['toggleMenuServiceItemRenderer']);
      if (toggle == null) continue;
      final defaultIcon = _asString(_asMap(toggle['defaultIcon'])?['iconType']);
      final toggledIcon = _asString(_asMap(toggle['toggledIcon'])?['iconType']);
      if (defaultIcon != 'KEEP' &&
          defaultIcon != 'KEEP_OFF' &&
          toggledIcon != 'KEEP' &&
          toggledIcon != 'KEEP_OFF') {
        continue;
      }
      final defaultTok = _asString(
        _asMap(
          _asMap(toggle['defaultServiceEndpoint'])?['feedbackEndpoint'],
        )?['feedbackToken'],
      )?.trim();
      final toggledTok = _asString(
        _asMap(
          _asMap(toggle['toggledServiceEndpoint'])?['feedbackEndpoint'],
        )?['feedbackToken'],
      )?.trim();
      final isPinned = defaultIcon == 'KEEP_OFF';
      final pinToken = isPinned ? toggledTok : defaultTok;
      final unpinToken = isPinned ? defaultTok : toggledTok;
      return (
        isPinned: isPinned,
        pinToken: (pinToken != null && pinToken.isNotEmpty) ? pinToken : null,
        unpinToken: (unpinToken != null && unpinToken.isNotEmpty)
            ? unpinToken
            : null,
      );
    }
    return (isPinned: false, pinToken: null, unpinToken: null);
  }

  /// Feedback token of the plain menu entry with [iconType].
  static String? _menuFeedbackToken(dynamic menuObj, String iconType) {
    final items = _asList(_asMap(_asMap(menuObj)?['menuRenderer'])?['items']);
    for (final raw in items) {
      final entry = _asMap(_asMap(raw)?['menuServiceItemRenderer']);
      if (_asString(_asMap(entry?['icon'])?['iconType']) != iconType) continue;
      final token = _asString(
        _asMap(
          _asMap(entry?['serviceEndpoint'])?['feedbackEndpoint'],
        )?['feedbackToken'],
      )?.trim();
      if (token != null && token.isNotEmpty) return token;
    }
    return null;
  }

  static YtmTrack? _parsePlaylistPanelVideo(Map<String, dynamic> panel) {
    final videoId =
        _asString(panel['videoId']) ??
        _asString(
          _asMap(
            _asMap(panel['navigationEndpoint'])?['watchEndpoint'],
          )?['videoId'],
        ) ??
        '';
    final title = _extractText(panel['title'])?.trim() ?? '';
    if (videoId.isEmpty || title.isEmpty) return null;

    final bylineSource = _extractRunsList(panel['longBylineText']).isNotEmpty
        ? panel['longBylineText']
        : panel['shortBylineText'];
    final bylineRuns = _extractRunsList(bylineSource);
    final refs = _collectRunRefs([bylineSource]);
    final parsedMeta = _parseMetadataTokens(
      bylineRuns,
      linkedAlbumTitle: refs.albumTitle,
    );
    final duration =
        parseDurationSeconds(_extractText(panel['lengthText'])) ??
        parsedMeta.durationSeconds;
    final artworkUrl = extractBestThumbnailUrl(panel['thumbnail']);
    final playlistId = _asString(
      _asMap(
        _asMap(panel['navigationEndpoint'])?['watchEndpoint'],
      )?['playlistId'],
    );

    return YtmTrack(
      videoId: videoId,
      title: title,
      artist: parsedMeta.artist,
      album: parsedMeta.album,
      durationSeconds: duration,
      artworkUrl: artworkUrl,
      playlistId: playlistId,
      subtitle: bylineRuns.join(''),
      itemType: _itemTypeOfWatch(
        _asMap(_asMap(panel['navigationEndpoint'])?['watchEndpoint']),
      ),
      musicVideoType: _musicVideoTypeOfWatch(
        _asMap(_asMap(panel['navigationEndpoint'])?['watchEndpoint']),
      ),
      artists: refs.artists,
      albumBrowseId: refs.albumBrowseId,
      albumVerified: refs.albumTitle != null && parsedMeta.album != null,
      isExplicit: _hasExplicitBadge(panel),
      liveKind: liveKindOf(panel),
      likeCount: parsedMeta.likeCount,
    );
  }

  /// browseEndpoint の pageType から項目の種類を判定する（無ければ接頭辞）。
  static YtmItemType _itemTypeOfBrowse(Map<String, dynamic>? browseEndpoint) {
    final pageType = _pageTypeOf(browseEndpoint);
    switch (pageType) {
      case 'MUSIC_PAGE_TYPE_ARTIST':
      case 'MUSIC_PAGE_TYPE_USER_CHANNEL':
      case 'MUSIC_PAGE_TYPE_LIBRARY_ARTIST':
        return YtmItemType.artist;
      case 'MUSIC_PAGE_TYPE_ALBUM':
      case 'MUSIC_PAGE_TYPE_AUDIOBOOK':
        return YtmItemType.album;
      case 'MUSIC_PAGE_TYPE_PLAYLIST':
        return YtmItemType.playlist;
    }
    return YtmItemType.fromBrowseId(_asString(browseEndpoint?['browseId'])) ??
        YtmItemType.unknown;
  }

  /// ポッドキャストのエピソードページへの browse 参照なら、その videoId（#97）。
  static String? _podcastEpisodeVideoIdOf(
    Map<String, dynamic>? browseEndpoint,
  ) {
    final browseId = _asString(browseEndpoint?['browseId']);
    final pageType = _pageTypeOf(browseEndpoint);
    if (pageType != null &&
        pageType != 'MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE') {
      return null;
    }
    return ytmPodcastEpisodeVideoId(browseId);
  }

  /// browse 参照を、アプリで中身を開ける形にする。ポッドキャスト番組
  /// （`MPSP<playlistId>`）はプレイリスト（`VL<playlistId>`）に置き換える（#97）。
  static Map<String, dynamic>? _openableBrowseEndpoint(
    Map<String, dynamic>? browseEndpoint,
  ) {
    final pageType = _pageTypeOf(browseEndpoint);
    if (pageType != null &&
        pageType != 'MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE') {
      return browseEndpoint;
    }
    final playlistBrowseId = ytmPodcastShowPlaylistBrowseId(
      _asString(browseEndpoint?['browseId']),
    );
    if (playlistBrowseId == null) return browseEndpoint;
    return {
      'browseId': playlistBrowseId,
      'browseEndpointContextSupportedConfigs': {
        'browseEndpointContextMusicConfig': {
          'pageType': 'MUSIC_PAGE_TYPE_PLAYLIST',
        },
      },
    };
  }

  /// Whether a browse reference is a podcast show.
  static bool _isPodcastShow(Map<String, dynamic>? browseEndpoint) {
    final pageType = _pageTypeOf(browseEndpoint);
    return (pageType == null ||
            pageType == 'MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE') &&
        ytmPodcastShowPlaylistBrowseId(
              _asString(browseEndpoint?['browseId']),
            ) !=
            null;
  }

  static final RegExp _dateToken = RegExp(
    r'^(\d{4}[/年])?\d{1,2}[/月]\d{1,2}日?$|^\d+ ?(秒|分|時間|日|週間|か月|年)前$',
  );

  /// Artist of an episode. Its subtitle starts with a date or a length rather
  /// than a name, so links win over text.
  static String _episodeArtist(
    _ParsedMetadata meta,
    List<YtmArtistRef> artists,
  ) {
    if (artists.isNotEmpty) return artists.map((a) => a.name).join('、');
    return _dateToken.hasMatch(meta.artist) ? (meta.album ?? '') : meta.artist;
  }

  static String? _pageTypeOf(Map<String, dynamic>? browseEndpoint) {
    return _asString(
      _asMap(
        _asMap(
          browseEndpoint?['browseEndpointContextSupportedConfigs'],
        )?['browseEndpointContextMusicConfig'],
      )?['pageType'],
    );
  }

  /// watchEndpoint の musicVideoType から曲か動画かを判定する。
  static YtmItemType? _itemTypeOfWatch(Map<String, dynamic>? watchEndpoint) {
    final type = _rawMusicVideoTypeOfWatch(watchEndpoint);
    if (type == null) return null;
    return type == 'MUSIC_VIDEO_TYPE_ATV'
        ? YtmItemType.song
        : YtmItemType.video;
  }

  /// Extracts the raw [YtmMusicVideoType] from a watch endpoint.
  static YtmMusicVideoType? _musicVideoTypeOfWatch(
    Map<String, dynamic>? watchEndpoint,
  ) {
    return YtmMusicVideoType.fromRaw(_rawMusicVideoTypeOfWatch(watchEndpoint));
  }

  static String? _rawMusicVideoTypeOfWatch(
    Map<String, dynamic>? watchEndpoint,
  ) {
    return _asString(
      _asMap(
        _asMap(
          watchEndpoint?['watchEndpointMusicSupportedConfigs'],
        )?['watchEndpointMusicConfig'],
      )?['musicVideoType'],
    );
  }

  /// テキストの run からアーティスト（複数）とアルバムへのリンクを集める。
  static ({
    List<YtmArtistRef> artists,
    String? albumBrowseId,
    String? albumTitle,
  })
  _collectRunRefs(List<dynamic> textObjs) {
    final artists = <YtmArtistRef>[];
    String? albumBrowseId;
    String? albumTitle;
    for (final textObj in textObjs) {
      for (final rawRun in _asList(_asMap(textObj)?['runs'])) {
        final run = _asMap(rawRun);
        final text = _asString(run?['text'])?.trim() ?? '';
        final browse = _asMap(
          _asMap(run?['navigationEndpoint'])?['browseEndpoint'],
        );
        final id = _asString(browse?['browseId'])?.trim() ?? '';
        if (text.isEmpty || id.isEmpty) continue;
        switch (_itemTypeOfBrowse(browse)) {
          case YtmItemType.artist:
            if (!artists.any((a) => a.browseId == id)) {
              artists.add(YtmArtistRef(name: text, browseId: id));
            }
          case YtmItemType.album:
            if (albumBrowseId == null) {
              albumBrowseId = id;
              albumTitle = text;
            }
          default:
            break;
        }
      }
    }
    return (
      artists: artists,
      albumBrowseId: albumBrowseId,
      albumTitle: albumTitle,
    );
  }

  static final RegExp _itemCountPattern = RegExp(
    r'^\d[\d,.]*\s*(曲|本の動画|件|songs?|tracks?|videos?|episodes?)$',
    caseSensitive: false,
  );

  /// カードの副題から曲数の表示（例「12 曲」）を取り出す。
  static String? _itemCountOf(List<String> subtitleRuns) {
    for (final segment
        in subtitleRuns.join('').split(RegExp(r'\s*[•·・|]\s*'))) {
      final token = segment.trim();
      if (_itemCountPattern.hasMatch(token)) return token;
    }
    return null;
  }

  static _ParsedMetadata _parseMetadataTokens(
    List<String> rawRuns, {
    List<String> extraSegments = const [],
    String? linkedAlbumTitle,
  }) {
    final segments = <String>[
      if (rawRuns.isNotEmpty) rawRuns.join(''),
      ...extraSegments,
    ];
    final cleanTokens = <String>[
      for (final segment in segments) ...ytmSplitSubtitleTokens(segment),
    ];

    int? durationSeconds;
    int? likeCount;
    final filtered = <String>[];
    for (final token in cleanTokens) {
      final dur = parseDurationSeconds(token);
      if (dur != null) {
        durationSeconds ??= dur;
        continue;
      }
      if (_mediaTypeTokens.contains(token.toLowerCase())) {
        continue;
      }
      if (ytmLooksLikeLikeCountToken(token)) {
        likeCount ??= ytmParseLikeCountToken(token);
        continue;
      }
      if (ytmLooksLikeViewCountToken(token) ||
          ytmLooksLikeJapaneseYearToken(token) ||
          ytmLooksLikeBareYearToken(token)) {
        continue;
      }
      filtered.add(token);
    }

    final artist = filtered.isNotEmpty ? filtered.first : '';
    final trimmedLinkedAlbum = linkedAlbumTitle?.trim();
    final album = (trimmedLinkedAlbum != null && trimmedLinkedAlbum.isNotEmpty)
        ? trimmedLinkedAlbum
        : (filtered.length >= 2 ? filtered[1] : null);
    return _ParsedMetadata(
      artist: artist,
      album: album,
      durationSeconds: durationSeconds,
      likeCount: likeCount,
    );
  }

  static String? _extractArtistFromSubtitle(List<String> runs) {
    final meta = _parseMetadataTokens(runs);
    return meta.artist.isEmpty ? null : meta.artist;
  }

  static Map<String, dynamic>? _extractWatchEndpoint(dynamic textObj) {
    final map = _asMap(textObj);
    if (map == null) return null;
    for (final run in _asList(map['runs'])) {
      final watch = _asMap(
        _asMap(_asMap(run)?['navigationEndpoint'])?['watchEndpoint'],
      );
      if (watch != null) return watch;
    }
    return null;
  }

  static Map<String, dynamic>? _extractBrowseEndpoint(dynamic textObj) {
    final map = _asMap(textObj);
    if (map == null) return null;
    for (final run in _asList(map['runs'])) {
      final browse = _asMap(
        _asMap(_asMap(run)?['navigationEndpoint'])?['browseEndpoint'],
      );
      if (browse != null) return browse;
    }
    return null;
  }

  static Map<String, dynamic>? _extractOverlayPlayNavigationEndpoint(
    dynamic overlay,
  ) {
    final overlayMap = _asMap(overlay);
    if (overlayMap == null) return null;
    final content = _asMap(
      _asMap(overlayMap['musicItemThumbnailOverlayRenderer'])?['content'],
    );
    final playButton = _asMap(content?['musicPlayButtonRenderer']);
    return _asMap(playButton?['playNavigationEndpoint']);
  }

  static Map<String, dynamic>? _extractWatchEndpointFromOverlay(
    dynamic overlay,
  ) {
    return _asMap(
      _extractOverlayPlayNavigationEndpoint(overlay)?['watchEndpoint'],
    );
  }

  static Map<String, dynamic>? _extractWatchPlaylistEndpointFromOverlay(
    dynamic overlay,
  ) {
    return _asMap(
      _extractOverlayPlayNavigationEndpoint(overlay)?['watchPlaylistEndpoint'],
    );
  }

  static Map<String, dynamic>? _findDescriptionShelfRecursive(dynamic node) {
    return _findRendererRecursive(node, 'musicDescriptionShelfRenderer');
  }

  static Map<String, dynamic>? _findRendererRecursive(
    dynamic node,
    String rendererKey,
  ) {
    if (node is Map<String, dynamic>) {
      final found = _asMap(node[rendererKey]);
      if (found != null) return found;
      for (final value in node.values) {
        final nested = _findRendererRecursive(value, rendererKey);
        if (nested != null) return nested;
      }
    } else if (node is List) {
      for (final item in node) {
        final nested = _findRendererRecursive(item, rendererKey);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  static String? _extractText(dynamic obj) {
    final map = _asMap(obj);
    if (map == null) return null;
    final simple = _asString(map['simpleText']);
    if (simple != null) return simple;
    final runs = _extractRunsList(map);
    if (runs.isEmpty) return null;
    return runs.join('');
  }

  static List<String> _extractRunsList(dynamic obj) {
    final map = _asMap(obj);
    if (map == null) return const [];
    final runs = _asList(map['runs']);
    if (runs.isEmpty) {
      final simple = _asString(map['simpleText']);
      return simple == null ? const [] : [simple];
    }
    return [
      for (final r in runs)
        if (_asString(_asMap(r)?['text']) != null)
          _asString(_asMap(r)?['text'])!,
    ];
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static List<dynamic> _asList(dynamic value) {
    if (value is List) return value;
    return const [];
  }

  static String? _asString(dynamic value) {
    if (value is String) return value;
    return null;
  }
}

class _ParsedMetadata {
  const _ParsedMetadata({
    required this.artist,
    this.album,
    this.durationSeconds,
    this.likeCount,
  });

  final String artist;
  final String? album;
  final int? durationSeconds;
  final int? likeCount;
}
