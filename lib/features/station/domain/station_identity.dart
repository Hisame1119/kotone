import '../../ytm/domain/ytm_models.dart';

/// Title and channel of a station, or null when one of them is missing.
String? _nameKey(YtmTrack track) {
  final title = track.title.trim().toLowerCase();
  final channel = track.artist.trim().toLowerCase();
  if (title.isEmpty || channel.isEmpty) return null;
  return '$title\n$channel';
}

/// Whether both are the same station. A restarted broadcast has a new video ID,
/// so the title and the channel name are compared too.
bool isSameStation(YtmTrack a, YtmTrack b) {
  if (a.videoId == b.videoId) return true;
  final key = _nameKey(a);
  return key != null && key == _nameKey(b);
}

/// Lists every station of [tracks] once, in order, without other items.
///
/// Of several broadcasts of one station the first not in [offAir] is kept, at
/// the place of the first one. When all are off the air, the station is left
/// out unless one of them is in [pinnedIds].
List<YtmTrack> mergeStations(
  Iterable<YtmTrack> tracks, {
  Set<String> offAir = const {},
  Set<String> pinnedIds = const {},
}) {
  final seen = <String>{};
  final groups = <String, List<YtmTrack>>{};
  for (final track in tracks) {
    if (!track.isStation || track.videoId.isEmpty) continue;
    if (!seen.add(track.videoId)) continue;
    // A name key always has a line break, a video ID never.
    (groups[_nameKey(track) ?? track.videoId] ??= []).add(track);
  }
  return [
    for (final group in groups.values)
      ?_firstWhere(group, (t) => !offAir.contains(t.videoId)) ??
          _firstWhere(group, (t) => pinnedIds.contains(t.videoId)),
  ];
}

YtmTrack? _firstWhere(List<YtmTrack> tracks, bool Function(YtmTrack) test) {
  for (final track in tracks) {
    if (test(track)) return track;
  }
  return null;
}
