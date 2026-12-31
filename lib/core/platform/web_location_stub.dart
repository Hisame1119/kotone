import 'web_location.dart';

WebLocationBridge createDefaultWebLocationBridge() =>
    const _StubWebLocationBridge();

class _StubWebLocationBridge implements WebLocationBridge {
  const _StubWebLocationBridge();

  @override
  Uri currentUri() => Uri(path: '/');

  @override
  void replacePathWithHash(String hashRoute) {}
}
