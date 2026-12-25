import 'package:material_ui/material_ui.dart';

import 'artwork_image_provider_stub.dart'
    if (dart.library.io) 'artwork_image_provider_io.dart';

/// Optional test hook to supply deterministic [ImageProvider] instances for
/// resolved artwork URLs in widget tests.
@visibleForTesting
ImageProvider Function(String resolvedUrl)? debugArtworkImageProviderBuilder;

/// `file://` ローカルファイルと HTTP/Blob URL の双方に対応する [ImageProvider] を生成する。
ImageProvider buildArtworkImageProvider(String resolvedUrl) {
  final override = debugArtworkImageProviderBuilder;
  if (override != null) {
    return override(resolvedUrl);
  }
  return createPlatformArtworkImageProvider(resolvedUrl);
}
