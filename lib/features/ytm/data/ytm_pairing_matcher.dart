import 'dart:math';

import 'package:flutter/foundation.dart';

import '../domain/ytm_models.dart';

/// Strict song/MV matching rules ported from the desktop implementation.
abstract final class YtmPairingMatcher {
  static const Set<String> _videoWords = {
    'official',
    'video',
    'music',
    'lyric',
    'lyrics',
    'lyrical',
    'audio',
    'visualizer',
    'visualiser',
    'hd',
    '4k',
    'hq',
    'mv',
    'clip',
    'videoclip',
    'officiel',
    'full',
    'song',
    'with',
  };

  static const List<String> _trailingMarkers = [
    'official music video',
    'official lyric video',
    'official video',
    'official audio',
    'official visualizer',
    'music video',
    'lyric video',
    'lyrical video',
    'video song',
    'full video',
  ];

  static const Set<String> _variantWords = {
    'live',
    'acoustic',
    'remix',
    'remixed',
    'cover',
    'instrumental',
    'karaoke',
    'sped',
    'slowed',
    'reverb',
    'nightcore',
    '8d',
    'demo',
    'unplugged',
    'orchestral',
    'extended',
    'version',
    'mashup',
    'rehearsal',
    'edit',
    'mix',
    'rework',
    'bootleg',
  };

  static const Set<String> _harmlessQualifierLeads = {
    'feat',
    'ft',
    'featuring',
    'with',
    'from',
    'avec',
    'con',
    'mit',
    'com',
  };

  static const List<String> _artistSeparators = [
    ' | ',
    ' & ',
    ', ',
    ' x ',
    ' feat. ',
    ' ft. ',
    ' and ',
    ' with ',
  ];

  static final RegExp _nonAlnumSpaceRe = RegExp(
    r'[^\p{L}\p{N}\s]',
    unicode: true,
  );
  static final RegExp _whitespaceRe = RegExp(r'\s+');
  static final RegExp _trailingTrimCharsRe = RegExp(r'''[\s\-–|:"']+$''');

  /// Picks the first sure official music video among the top 5 search hits.
  static YtmTrack? pickSureVideo(YtmTrack song, List<YtmTrack> hits) {
    for (final hit in hits.take(5)) {
      if (hit.isOfficialMusicVideo && isSameSong(hit, song)) {
        return hit;
      }
    }
    return null;
  }

  /// Picks the first sure audio song among the top 5 search hits.
  static YtmTrack? pickSureSong(
    YtmTrack video,
    List<YtmTrack> hits, {
    bool hideExplicit = false,
  }) {
    for (final hit in hits.take(5)) {
      if (hideExplicit && hit.isExplicit) continue;
      if (isSameSong(video, hit)) {
        return hit;
      }
    }
    return null;
  }

  /// Returns true when [video] and [song] are confidently the same recording.
  static bool isSameSong(YtmTrack video, YtmTrack song) {
    if (song.isOfficialMusicVideo) return false;
    final title = withoutArtistPrefix(stripVideoMarkers(video.title), video);
    final base = baseTitle(title);
    if (base.isEmpty || base != baseTitle(song.title)) return false;

    final vDur = video.durationSeconds;
    final sDur = song.durationSeconds;
    if (vDur == null || sDur == null || vDur <= 0 || sDur <= 0) return false;
    final fits = sDur + max(30, vDur ~/ 5) >= vDur && sDur <= vDur * 2;
    if (!fits) return false;

    if (!listEquals(titleVariants(video.title), titleVariants(song.title))) {
      return false;
    }
    if (!qualifiersAgree(title, song.title)) return false;

    final videoArtists = effectiveArtists(video);
    final songArtists = effectiveArtists(song);
    if (videoArtists.isEmpty || songArtists.isEmpty) return false;
    return videoArtists.every((a) => songArtists.any((b) => sameArtist(a, b)));
  }

  /// Returns structured artists or falls back to the plain [YtmTrack.artist].
  static List<YtmArtistRef> effectiveArtists(YtmTrack track) {
    if (track.artists.isNotEmpty) return track.artists;
    final name = track.artist.trim();
    if (name.isEmpty) return const [];
    return [YtmArtistRef(name: name)];
  }

  /// Strips video-only markers like `(Official Video)`, `[4K]`, `| Lyric Video`.
  static String stripVideoMarkers(String title) {
    var t = title.split(' | ').first;
    final out = StringBuffer();
    var rest = t;
    while (true) {
      final open = _indexOfEither(rest, '(', '[');
      if (open < 0) break;
      final closeChar = rest[open] == '(' ? ')' : ']';
      final close = rest.indexOf(closeChar, open + 1);
      if (close < 0) break;
      final inner = rest.substring(open + 1, close);
      out.write(rest.substring(0, open));
      final innerWords = normalizeWords(inner);
      final tokens = innerWords.isEmpty
          ? const <String>['']
          : innerWords.split(' ');
      if (!tokens.every(_videoWords.contains)) {
        out.write(rest.substring(open, close + 1));
      }
      rest = rest.substring(close + 1);
    }
    out.write(rest);
    t = out.toString().trim();

    while (true) {
      final lower = t.toLowerCase();
      int? cut;
      for (final marker in _trailingMarkers) {
        if (lower.length >= marker.length && lower.endsWith(marker)) {
          cut = t.length - marker.length;
          break;
        }
      }
      if (cut == null) break;
      final shorter = t
          .substring(0, cut)
          .replaceFirst(_trailingTrimCharsRe, '');
      if (shorter.isEmpty) break;
      t = shorter;
    }
    return t;
  }

  /// Strips a leading `"Artist - "` prefix when it matches one of [video]'s artists.
  static String withoutArtistPrefix(String title, YtmTrack video) {
    final sepIndex = title.indexOf(' - ');
    if (sepIndex < 0) return title;
    final lead = normalizeWords(title.substring(0, sepIndex));
    final rest = title.substring(sepIndex + 3).trim();
    if (rest.isEmpty || lead.isEmpty) return title;
    final artists = effectiveArtists(video);
    if (artists.any((a) => normalizeWords(a.name) == lead)) {
      return rest;
    }
    return title;
  }

  /// Normalized title words with all bracketed segments removed.
  static String baseTitle(String title) {
    final out = StringBuffer();
    var depth = 0;
    for (var i = 0; i < title.length; i++) {
      final ch = title[i];
      if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        if (depth > 0) depth--;
      } else if (depth == 0) {
        out.write(ch);
      }
    }
    return normalizeWords(out.toString());
  }

  /// Sorted, deduplicated recording variant keywords present in [title].
  static List<String> titleVariants(String title) {
    final normalized = normalizeWords(title);
    if (normalized.isEmpty) return const [];
    final found = <String>{};
    for (final word in normalized.split(' ')) {
      if (_variantWords.contains(word)) {
        found.add(word);
      }
    }
    final list = found.toList()..sort();
    return list;
  }

  /// Returns true when unmatched bracketed qualifiers are recording-neutral.
  static bool qualifiersAgree(String a, String b) {
    final qa = _extractQualifiers(a);
    final qb = _extractQualifiers(b);
    bool isHarmless(String q) {
      if (q.isEmpty) return true;
      final words = q.split(' ');
      if (_harmlessQualifierLeads.contains(words.first)) return true;
      if (words.any((w) => w.startsWith('remaster'))) return true;
      return words.every(_isAsciiDigits);
    }

    for (final q in qa) {
      if (!qb.contains(q) && !isHarmless(q)) return false;
    }
    for (final q in qb) {
      if (!qa.contains(q) && !isHarmless(q)) return false;
    }
    return true;
  }

  /// Returns true when two artist references refer to the same artist.
  static bool sameArtist(YtmArtistRef a, YtmArtistRef b) {
    if ((a.browseId?.isNotEmpty ?? false) && a.browseId == b.browseId) {
      return true;
    }
    final name = normalizeWords(a.name);
    if (name.isEmpty) return false;
    final lower = b.name.toLowerCase();
    var parts = <String>[lower];
    for (final sep in _artistSeparators) {
      parts = [for (final p in parts) ...p.split(sep)];
    }
    if (normalizeWords(lower) == name) return true;
    return parts.any((p) => normalizeWords(p) == name);
  }

  /// Lowercase alphanumeric words with punctuation stripped.
  static String normalizeWords(String s) {
    final cleaned = s.toLowerCase().replaceAll(_nonAlnumSpaceRe, '').trim();
    if (cleaned.isEmpty) return '';
    return cleaned.split(_whitespaceRe).join(' ');
  }

  static List<String> _extractQualifiers(String title) {
    final out = <String>[];
    var depth = 0;
    final part = StringBuffer();
    for (var i = 0; i < title.length; i++) {
      final ch = title[i];
      if (ch == '(' || ch == '[') {
        if (depth == 0) part.clear();
        depth++;
      } else if ((ch == ')' || ch == ']') && depth > 0) {
        depth--;
        if (depth == 0) {
          out.add(normalizeWords(part.toString()));
        }
      } else if (depth > 0) {
        part.write(ch);
      }
    }
    return out;
  }

  static int _indexOfEither(String s, String a, String b) {
    final ia = s.indexOf(a);
    final ib = s.indexOf(b);
    if (ia < 0) return ib;
    if (ib < 0) return ia;
    return min(ia, ib);
  }

  static bool _isAsciiDigits(String token) {
    for (var i = 0; i < token.length; i++) {
      final unit = token.codeUnitAt(i);
      if (unit < 0x30 || unit > 0x39) return false;
    }
    return true;
  }
}
