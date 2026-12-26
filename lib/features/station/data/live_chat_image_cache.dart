import 'dart:typed_data';

import 'live_chat_image_cache_stub.dart'
    if (dart.library.io) 'live_chat_image_cache_io.dart';

/// Fixed error category for live chat image fetches/decoding.
/// Never carries URLs, headers, or raw platform exceptions.
enum LiveChatImageErrorKind {
  invalidUrl,
  unsupported,
  network,
  tooLarge,
  invalidImage,
  cooldown,
}

/// Privacy-safe exception raised by [LiveChatImageCache] and image decoding.
class LiveChatImageException implements Exception {
  const LiveChatImageException(this.kind);

  final LiveChatImageErrorKind kind;

  @override
  String toString() => 'LiveChatImageException(${kind.name})';
}

/// Strict URL validator for YouTube live chat emoji and sticker thumbnails.
class LiveChatImageUrl {
  const LiveChatImageUrl._();

  static const Set<String> _allowedHostSuffixes = {
    'ggpht.com',
    'googleusercontent.com',
    'ytimg.com',
    'gstatic.com',
  };

  static final RegExp _asciiHostPattern = RegExp(
    r'^[a-z0-9-]+(\.[a-z0-9-]+)+$',
  );

  /// Normalizes and validates [raw] for live chat image fetching.
  ///
  /// Accepts protocol-relative `//...` URLs by prepending `https:`.
  /// Rejects non-HTTPS schemes, embedded userinfo, non-443 ports, and hosts
  /// outside the allowed YouTube/Google image domains.
  static String? normalize(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final candidate = trimmed.startsWith('//') ? 'https:$trimmed' : trimmed;
    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() != 'https') return null;
    if (uri.userInfo.isNotEmpty) return null;
    if (uri.hasPort && uri.port != 443) return null;

    final host = uri.host.toLowerCase();
    if (host.isEmpty || !_asciiHostPattern.hasMatch(host)) {
      return null;
    }
    if (!_isAllowedHost(host)) return null;
    return uri.toString();
  }

  static bool _isAllowedHost(String host) {
    for (final suffix in _allowedHostSuffixes) {
      if (host == suffix || host.endsWith('.$suffix')) {
        return true;
      }
    }
    return false;
  }
}

/// Validates that [bytes] begin with a supported raster image magic header
/// (PNG, JPEG, WebP, or GIF).
bool isSupportedLiveChatImageBytes(Uint8List bytes) {
  if (bytes.length < 4) return false;
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return true;
  }
  // JPEG: FF D8 FF
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
    return true;
  }
  // WebP: RIFF....WEBP
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return true;
  }
  // GIF: GIF87a or GIF89a
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
    return true;
  }
  return false;
}

/// Disk-backed cache for station live chat custom emojis and stickers.
abstract class LiveChatImageCache {
  /// Default singleton cache for the current platform.
  static final LiveChatImageCache instance = createPlatformLiveChatImageCache();

  /// Loads validated image bytes for [url], reading from disk cache when
  /// available or fetching over the network otherwise.
  ///
  /// Throws [LiveChatImageException] on validation, network, size, or format
  /// errors. Never writes to `DeviceLog`.
  Future<Uint8List> load(String url);

  /// Removes any cached disk entry for [url] (e.g. after a decode failure).
  Future<void> invalidate(String url);
}
