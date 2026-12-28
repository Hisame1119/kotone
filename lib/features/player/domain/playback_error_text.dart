final _uri = RegExp(
  r'(?:[a-z][a-z0-9+.\-]*://|\b(?:https?|file|data):)\S+',
  caseSensitive: false,
);
final _readable = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Removes every URI from an engine error before it is shown or logged: stream
/// URLs are signed, and a `data:` source contains them. Returns null if nothing
/// readable is left.
String? playbackErrorTextWithoutUris(String? text) {
  if (text == null) return null;
  final stripped = text
      .replaceAll(_uri, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return _readable.hasMatch(stripped) ? stripped : null;
}
