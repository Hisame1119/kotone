import 'package:flutter/foundation.dart';

import '../../ytm/domain/ytm_models.dart';

/// Whether TV casting is available in this build.
///
/// `KOTONE_TV_CAST` switches it on or off for both platforms. Without it, each
/// platform follows its own default.
bool get tvCastEnabled {
  if (kIsWeb) return false;
  final byDefault = switch (defaultTargetPlatform) {
    TargetPlatform.iOS => false,
    TargetPlatform.android => false,
    _ => null,
  };
  if (byDefault == null) return false;
  return const bool.hasEnvironment('KOTONE_TV_CAST')
      ? const bool.fromEnvironment('KOTONE_TV_CAST')
      : byDefault;
}

/// Cast application id of the receiver page. `Info.plist` lists the same id.
const String castAppId = '96BC758A';

/// Channel shared with `cast_receiver/protocol.js`.
const String castNamespace = 'urn:x-cast:kotone.player';
const int castProtocolVersion = 1;

/// Songs handed to the TV in advance. It keeps playing these on its own while
/// the phone is locked.
const int castMaxUpcoming = 10;

/// Addresses that expire sooner than this are not handed over in advance.
const Duration castMinUrlLife = Duration(minutes: 30);

/// A TV found on the network.
@immutable
class CastDevice {
  const CastDevice({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is CastDevice && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// Where songs are being played.
enum PlaybackTarget {
  phone,

  /// Connecting to a TV. The phone keeps playing until it succeeds.
  connecting,
  cast,

  /// The connection was lost. The TV may still be playing.
  reconnecting;

  /// Whether the player drives the TV instead of the phone.
  bool get isCast => this == cast || this == reconnecting;

  bool get isPhone => this == phone;
}

/// Addresses of a song that a TV can open.
@immutable
class CastSource {
  const CastSource({required this.url, required this.mimeType, this.fallback});

  /// Picks the plain audio file. Playlists (HLS) cannot be read from the
  /// receiver page. Returns null when there is no such file.
  static CastSource? of(YtmStreamInfo info) {
    final candidates = [
      if (!info.isHls) info.url,
      ?info.fallbackUrl,
      if (info.isHls) info.url,
    ].where(_isPlainAudio).toList();
    if (candidates.isEmpty) return null;
    return CastSource(
      url: candidates.first,
      mimeType: _mimeOf(candidates.first)!,
      fallback: candidates.length > 1 && candidates[1] != candidates.first
          ? candidates[1]
          : null,
    );
  }

  /// The source for a bare address handed to an audio backend.
  static CastSource? fromUrl(String url, {String? fallback}) {
    final mime = _mimeOf(url);
    if (mime == null) return null;
    return CastSource(
      url: url,
      mimeType: mime,
      fallback: fallback != null && _isPlainAudio(fallback) ? fallback : null,
    );
  }

  final String url;
  final String mimeType;
  final String? fallback;

  static bool _isPlainAudio(String url) => _mimeOf(url) != null;

  static String? _mimeOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.isScheme('https')) return null;
    if (!uri.host.endsWith('.googlevideo.com')) return null;
    if (uri.path.contains('/manifest/') || uri.path.endsWith('.m3u8')) {
      return null;
    }
    final mime = uri.queryParameters['mime'];
    if (mime == null) return 'audio/mp4';
    return mime.startsWith('audio/') ? mime : null;
  }
}

/// One song in the list handed to the TV.
class CastItem {
  const CastItem({
    required this.key,
    required this.track,
    required this.source,
    this.stream,
  });

  /// Identifies the item between phone and TV. Says nothing about the song.
  final String key;
  final YtmTrack track;
  final CastSource source;
  final YtmStreamInfo? stream;

  Map<String, Object?> toMessage() {
    final art = Uri.tryParse(track.artworkUrl ?? '');
    return {
      'key': key,
      'url': source.url,
      'alt': ?source.fallback,
      'mime': source.mimeType,
      'title': track.title,
      'artist': track.artist,
      if (art != null && art.isScheme('https')) 'art': '$art',
      'dur': stream != null && stream!.effectiveDurationMs > 0
          ? stream!.effectiveDurationMs
          : (track.durationSeconds ?? 0) * 1000,
    };
  }
}

/// The TV moved to another item by itself.
class CastItemChange {
  const CastItemChange({required this.item, required this.repeated});

  final CastItem item;

  /// The same song started over (repeat one).
  final bool repeated;
}

/// Repeats of an item are numbered `key#1`, `key#2` and so on by the TV.
String castBaseKey(String key) => key.replaceFirst(RegExp(r'#\d+$'), '');
