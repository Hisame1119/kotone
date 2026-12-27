import 'dart:typed_data';

import 'live_chat_image_cache.dart';

/// Web/non-IO stub that fails safely so live chat falls back to text.
class StubLiveChatImageCache implements LiveChatImageCache {
  const StubLiveChatImageCache();

  @override
  Future<Uint8List> load(String url) => Future<Uint8List>.error(
    const LiveChatImageException(LiveChatImageErrorKind.unsupported),
  );

  @override
  Future<void> invalidate(String url) async {}
}

LiveChatImageCache createPlatformLiveChatImageCache() =>
    const StubLiveChatImageCache();
