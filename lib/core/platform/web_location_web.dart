import 'package:web/web.dart' as web;

import 'web_location.dart';

WebLocationBridge createDefaultWebLocationBridge() =>
    const _BrowserWebLocationBridge();

class _BrowserWebLocationBridge implements WebLocationBridge {
  const _BrowserWebLocationBridge();

  @override
  Uri currentUri() => Uri.base;

  @override
  void replacePathWithHash(String hashRoute) {
    final normalized = hashRoute.startsWith('/') ? hashRoute : '/$hashRoute';
    web.window.history.replaceState(
      web.window.history.state,
      '',
      '/#$normalized',
    );
  }
}
