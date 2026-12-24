import 'ytm_models.dart';

/// How much of an episode has been played.
///
/// YouTube Music only reports an integer percentage, never a position in
/// seconds, and always reports 0 for signed-out users.
class YtmEpisodeProgress {
  const YtmEpisodeProgress({this.percent = 0, this.durationSeconds});

  /// 0 to 100.
  final int percent;
  final int? durationSeconds;

  /// Whether there is anything worth showing.
  bool get isVisible => percent > 0;

  bool get isFinished => percent >= 100;

  /// Where to resume. Unplayed, finished, and unknown-length episodes start
  /// from the beginning.
  int get resumePositionMs {
    final seconds = durationSeconds ?? 0;
    if (percent <= 0 || percent >= 100 || seconds <= 0) return 0;
    return seconds * 1000 * percent ~/ 100;
  }

  /// Seconds left to play, or null when the length is unknown.
  int? get remainingSeconds {
    final seconds = durationSeconds ?? 0;
    if (seconds <= 0) return null;
    return seconds - seconds * percent.clamp(0, 100) ~/ 100;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmEpisodeProgress &&
          percent == other.percent &&
          durationSeconds == other.durationSeconds;

  @override
  int get hashCode => Object.hash(percent, durationSeconds);
}

/// An episode row: the playable track plus the details shown around it.
class YtmEpisode {
  const YtmEpisode({
    required this.track,
    this.metaText,
    this.description,
    this.progress = const YtmEpisodeProgress(),
    this.isSavedForLater = false,
    this.markUnplayedToken,
  });

  final YtmTrack track;

  /// View count and date exactly as YouTube Music returns them.
  final String? metaText;
  final String? description;
  final YtmEpisodeProgress progress;

  /// Whether it is in "Episodes to watch later".
  final bool isSavedForLater;

  /// Sent before saving an already played episode, as the official app does.
  /// Short-lived, so it is never persisted.
  final String? markUnplayedToken;

  /// Fields stored next to the track. The track itself is stored only once,
  /// in the shelf items.
  Map<String, dynamic> toExtrasJson() => {
    'videoId': track.videoId,
    if (metaText != null) 'metaText': metaText,
    if (description != null) 'description': description,
    if (progress.percent > 0) 'percent': progress.percent,
    if (progress.durationSeconds != null)
      'durationSeconds': progress.durationSeconds,
    if (isSavedForLater) 'isSavedForLater': true,
  };

  /// Restores the extras for [track], or null if they belong to another item.
  static YtmEpisode? tryFromExtrasJson(Object? raw, YtmTrack track) {
    if (raw is! Map || raw['videoId'] != track.videoId) return null;
    final meta = raw['metaText'];
    final description = raw['description'];
    final percent = raw['percent'];
    final duration = raw['durationSeconds'];
    return YtmEpisode(
      track: track,
      metaText: meta is String ? meta : null,
      description: description is String ? description : null,
      progress: YtmEpisodeProgress(
        percent: percent is num ? percent.toInt().clamp(0, 100) : 0,
        durationSeconds: duration is num ? duration.toInt() : null,
      ),
      isSavedForLater: raw['isSavedForLater'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmEpisode &&
          track == other.track &&
          metaText == other.metaText &&
          description == other.description &&
          progress == other.progress &&
          isSavedForLater == other.isSavedForLater;

  @override
  int get hashCode =>
      Object.hash(track, metaText, description, progress, isSavedForLater);
}

/// A piece of the episode description. At most one of [url] and [searchQuery]
/// is set.
class YtmDescriptionRun {
  const YtmDescriptionRun(this.text, {this.url, this.searchQuery});

  final String text;
  final Uri? url;

  /// Query of a hashtag, which opens the in-app search.
  final String? searchQuery;

  bool get isLink => url != null || searchQuery != null;
}

/// Contents of the episode detail page.
class YtmEpisodeDetail {
  const YtmEpisodeDetail({
    required this.episode,
    this.descriptionRuns = const [],
  });

  final YtmEpisode episode;
  final List<YtmDescriptionRun> descriptionRuns;
}

/// Sort orders of a podcast show.
enum YtmEpisodeSort { newest, oldest, popular, creator, unknown }

/// Filters of a podcast show that are applied by the server.
enum YtmEpisodeFilter { inProgress, unplayed }

class YtmEpisodeSortOption {
  const YtmEpisodeSortOption({
    required this.sort,
    required this.label,
    required this.token,
    this.isSelected = false,
  });

  final YtmEpisodeSort sort;

  /// Label from the response, shown as is for [YtmEpisodeSort.unknown].
  final String label;
  final String token;
  final bool isSelected;
}

/// One page of a show's episodes, with the tokens for what comes next.
class YtmEpisodeList {
  const YtmEpisodeList({
    this.episodes = const [],
    this.continuation,
    this.sortOptions = const [],
    this.filterTokens = const {},
  });

  final List<YtmEpisode> episodes;
  final String? continuation;

  /// Empty for follow-up pages, which carry no controls.
  final List<YtmEpisodeSortOption> sortOptions;

  /// Filter tokens. They keep the sort order of the response they came with.
  final Map<YtmEpisodeFilter, String> filterTokens;
}

/// A podcast show page.
class YtmPodcastShowPage {
  const YtmPodcastShowPage({
    required this.header,
    required this.list,
    this.isSaved = false,
  });

  final YtmCollectionHeader header;
  final YtmEpisodeList list;

  /// Whether the show is saved to the library.
  final bool isSaved;
}
