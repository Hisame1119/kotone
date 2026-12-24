import 'package:dio/dio.dart';

import '../domain/ytm_episode_models.dart';

/// The response did not contain a usable episode or show.
class YtmPodcastParseException implements Exception {
  const YtmPodcastParseException(this.operation);

  final String operation;

  @override
  String toString() => 'YtmPodcastParseException($operation)';
}

/// Episode detail pages and podcast shows.
abstract interface class YtmPodcastApi {
  /// Loads an episode page (`MPED<videoId>`).
  Future<YtmEpisodeDetail> fetchEpisode(
    String episodeBrowseId, {
    CancelToken? cancelToken,
  });

  /// Loads a show page (`MPSP<playlistId>`).
  Future<YtmPodcastShowPage> fetchPodcastShow(
    String showBrowseId, {
    CancelToken? cancelToken,
  });

  /// Loads the next page, or the list for a sort or filter token.
  Future<YtmEpisodeList> fetchPodcastEpisodes(
    String token, {
    CancelToken? cancelToken,
  });

  /// Adds to or removes from "Episodes to watch later" (signed-in only).
  ///
  /// [markUnplayedToken] is sent first when saving, as the official app does
  /// for already played episodes.
  Future<void> setEpisodeSavedForLater(
    String videoId, {
    required bool saved,
    String? markUnplayedToken,
    CancelToken? cancelToken,
  });
}
