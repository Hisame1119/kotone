/// Discord community invite configuration (single spot for the Flutter
/// surfaces: mobile, Google TV, and Web).
///
/// Keep this identical to the PC and site configuration values. An empty,
/// whitespace-only, or malformed value hides the entry everywhere; no
/// placeholder URL is ever shown or opened.
const String discordInviteUrl = 'https://discord.gg/Jub7ESkBsH';

/// Validates a Discord invite URL against the shared spec used on every
/// surface and returns the trimmed [Uri] to open, or null when the entry
/// must stay hidden.
///
/// Accepted: `https://discord.gg/<code>` and
/// `https://discord.com/invite/<code>` (`www.` allowed for discord.com),
/// with a non-empty code. Rejected: other schemes or hosts, userinfo,
/// explicit ports, query strings, and fragments.
Uri? validDiscordInviteUri([String raw = discordInviteUrl]) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  if (uri.scheme != 'https') return null;
  if (uri.userInfo.isNotEmpty || uri.hasPort) return null;
  if (uri.hasQuery || uri.hasFragment) return null;
  final segments = uri.pathSegments;
  final host = uri.host.toLowerCase();
  if (host == 'discord.gg') {
    if (segments.length != 1 || segments.single.isEmpty) return null;
  } else if (host == 'discord.com' || host == 'www.discord.com') {
    if (segments.length != 2 ||
        segments.first != 'invite' ||
        segments.last.isEmpty) {
      return null;
    }
  } else {
    return null;
  }
  final code = segments.last;
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(code)) return null;
  return uri;
}
