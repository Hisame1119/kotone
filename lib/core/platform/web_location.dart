import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'web_location_stub.dart'
    if (dart.library.js_interop) 'web_location_web.dart';

/// Abstraction over the browser address bar for reading the initial link URL
/// and normalizing it after handling.
abstract interface class WebLocationBridge {
  /// Returns the current page URI (path, query, fragment).
  Uri currentUri();

  /// Replaces the browser path/query with `/#<hashRoute>` while preserving the
  /// existing `history.state` managed by Flutter Web.
  void replacePathWithHash(String hashRoute);
}

final webLocationBridgeProvider = Provider<WebLocationBridge>(
  (ref) => createDefaultWebLocationBridge(),
);
