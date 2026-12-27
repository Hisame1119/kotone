import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/live_chat_image_cache.dart';
import '../../domain/station_live_chat_models.dart';

/// Optional test hook to supply deterministic [ImageProvider] instances for
/// live chat custom emoji and sticker URLs in widget tests.
@visibleForTesting
ImageProvider Function(String url, int maxDecodePx)?
debugLiveChatImageProviderBuilder;

/// Creates an [ImageProvider] for a validated live chat emoji or sticker URL.
ImageProvider buildLiveChatImageProvider(
  String url, {
  required int maxDecodePx,
  LiveChatImageCache? cache,
}) {
  final override = debugLiveChatImageProviderBuilder;
  if (override != null) {
    return override(url, maxDecodePx);
  }
  return LiveChatImageProvider(
    url,
    maxDecodePx: maxDecodePx,
    cache: cache ?? LiveChatImageCache.instance,
  );
}

/// First-frame-only [ImageProvider] backed by [LiveChatImageCache].
///
/// Decodes at most one frame via [OneFrameImageStreamCompleter] (no continuous
/// animation), enforces source dimension and target decode caps to guard
/// against decompression bombs, disposes native codec/descriptor/buffer
/// resources in `finally` on every path, and evicts failed keys from
/// Flutter's in-memory [ImageCache].
class LiveChatImageProvider extends ImageProvider<LiveChatImageProvider> {
  LiveChatImageProvider(
    this.url, {
    required int maxDecodePx,
    LiveChatImageCache? cache,
  }) : maxDecodePx = maxDecodePx.clamp(1, maxTargetDecodePx),
       cache = cache ?? LiveChatImageCache.instance;

  static const int maxSourceDimension = 2048;
  static const int maxSourcePixels = 2048 * 2048;
  static const int maxTargetDecodePx = 256;

  final String url;
  final int maxDecodePx;
  final LiveChatImageCache cache;

  /// Computes an aspect-preserving decode size bounded by [maxExtent] without
  /// upscaling smaller source images.
  @visibleForTesting
  static ui.TargetImageSize computeTargetSize(
    int width,
    int height,
    int maxExtent,
  ) {
    if (width <= 0 || height <= 0) {
      return const ui.TargetImageSize(width: 1, height: 1);
    }
    if (width <= maxExtent && height <= maxExtent) {
      return ui.TargetImageSize(width: width, height: height);
    }
    if (width >= height) {
      final scaledHeight = (height * maxExtent / width).round().clamp(
        1,
        maxExtent,
      );
      return ui.TargetImageSize(width: maxExtent, height: scaledHeight);
    }
    final scaledWidth = (width * maxExtent / height).round().clamp(
      1,
      maxExtent,
    );
    return ui.TargetImageSize(width: scaledWidth, height: maxExtent);
  }

  @override
  Future<LiveChatImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<LiveChatImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    LiveChatImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(_loadAsync(key, decode));
  }

  Future<ImageInfo> _loadAsync(
    LiveChatImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    var bytesLoaded = false;
    try {
      final bytes = await key.cache.load(key.url);
      bytesLoaded = true;
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final srcW = descriptor.width;
      final srcH = descriptor.height;
      if (srcW <= 0 ||
          srcH <= 0 ||
          srcW > maxSourceDimension ||
          srcH > maxSourceDimension ||
          srcW * srcH > maxSourcePixels) {
        unawaited(key.cache.invalidate(key.url));
        throw const LiveChatImageException(LiveChatImageErrorKind.invalidImage);
      }

      final target = computeTargetSize(srcW, srcH, key.maxDecodePx);
      codec = await descriptor.instantiateCodec(
        targetWidth: target.width,
        targetHeight: target.height,
      );
      final frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image, scale: 1.0);
    } catch (error) {
      if (bytesLoaded && error is! LiveChatImageException) {
        unawaited(key.cache.invalidate(key.url));
      }
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      if (error is LiveChatImageException) {
        rethrow;
      }
      throw const LiveChatImageException(LiveChatImageErrorKind.invalidImage);
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LiveChatImageProvider &&
          other.url == url &&
          other.maxDecodePx == maxDecodePx &&
          identical(other.cache, cache);

  @override
  int get hashCode => Object.hash(url, maxDecodePx, identityHashCode(cache));
}

/// Custom emoji edge relative to the message font size, as on YouTube.
const double _emojiScale = 1.5;

/// Builds inline [TextSpan] / [WidgetSpan] runs for a live chat message body.
///
/// Flutter's [WidgetSpan] wraps its child in `_AutoScaleInlineWidget`, which
/// automatically scales layout and paint by `textScaler.scale(fontSize) / fontSize`.
/// Therefore the logical box uses unscaled `baseFontSize * _emojiScale`
/// (avoiding double scaling), while [maxDecodePx] accounts for [MediaQuery.textScalerOf] so the
/// decoded bitmap remains crisp at larger text scales.
List<InlineSpan> liveChatMessageSpans(
  BuildContext context,
  StationLiveChatMessage message,
  TextStyle style, {
  bool includeSemantics = true,
}) {
  if (message.runs.isEmpty) {
    return <InlineSpan>[TextSpan(text: message.text, style: style)];
  }
  final baseFontSize = style.fontSize ?? 13.5;
  final emojiSize = baseFontSize * _emojiScale;
  final scaledVisualSize =
      MediaQuery.textScalerOf(context).scale(baseFontSize) * _emojiScale;
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final maxDecodePx = (scaledVisualSize * dpr).ceil().clamp(
    1,
    LiveChatImageProvider.maxTargetDecodePx,
  );

  return <InlineSpan>[
    for (final run in message.runs)
      if (run.isEmojiImage)
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          style: style.copyWith(height: 1.0),
          child: LiveChatInlineEmoji(
            url: run.imageUrl!,
            fallbackText: run.text,
            size: emojiSize,
            maxDecodePx: maxDecodePx,
            textStyle: style,
            includeSemantics: includeSemantics,
          ),
        )
      else
        TextSpan(text: run.text, style: style),
  ];
}

/// Inline custom emoji widget with fixed-size loading placeholder and
/// unconstrained text fallback on async load failure.
class LiveChatInlineEmoji extends StatelessWidget {
  const LiveChatInlineEmoji({
    super.key,
    required this.url,
    required this.fallbackText,
    required this.size,
    required this.maxDecodePx,
    required this.textStyle,
    this.includeSemantics = true,
  });

  final String url;
  final String fallbackText;
  final double size;
  final int maxDecodePx;
  final TextStyle textStyle;
  final bool includeSemantics;

  @override
  Widget build(BuildContext context) {
    final provider = buildLiveChatImageProvider(url, maxDecodePx: maxDecodePx);
    return Image(
      image: provider,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        final box = SizedBox(
          width: size,
          height: size,
          child: (wasSynchronouslyLoaded || frame != null) ? child : null,
        );
        if (includeSemantics && fallbackText.isNotEmpty) {
          return Semantics(label: fallbackText, image: true, child: box);
        }
        return box;
      },
      errorBuilder: (context, error, stackTrace) {
        // WidgetSpan's _AutoScaleInlineWidget already scales its child by
        // textScaleFactor, so disable MediaQuery scaling here to prevent double
        // scaling of the fallback shortcode text.
        return Text(
          fallbackText,
          style: textStyle,
          textScaler: TextScaler.noScaling,
        );
      },
    );
  }
}

/// Sticker image widget with fixed-size placeholder during load and text/empty
/// fallback on failure without duplicate semantics announcements.
class LiveChatStickerImage extends StatelessWidget {
  const LiveChatStickerImage({
    super.key,
    required this.url,
    required this.size,
    required this.textStyle,
    this.fallbackLabel,
    this.maxFallbackLines,
    this.includeSemantics = true,
  });

  final String url;
  final double size;
  final TextStyle textStyle;
  final String? fallbackLabel;
  final int? maxFallbackLines;
  final bool includeSemantics;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final maxDecodePx = (size * dpr).ceil().clamp(
      1,
      LiveChatImageProvider.maxTargetDecodePx,
    );
    final provider = buildLiveChatImageProvider(url, maxDecodePx: maxDecodePx);
    final label = fallbackLabel?.trim();
    final hasLabel = label != null && label.isNotEmpty;

    return Image(
      image: provider,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        final box = SizedBox(
          width: size,
          height: size,
          child: (wasSynchronouslyLoaded || frame != null) ? child : null,
        );
        if (includeSemantics && hasLabel) {
          return Semantics(label: label, image: true, child: box);
        }
        return box;
      },
      errorBuilder: (context, error, stackTrace) {
        if (!hasLabel) {
          return const SizedBox.shrink();
        }
        return Text(
          label,
          style: textStyle,
          maxLines: maxFallbackLines,
          overflow: maxFallbackLines != null ? TextOverflow.ellipsis : null,
        );
      },
    );
  }
}

/// Channel member badge image, or [fallback] while it is missing or failed.
/// Decorative: the author's role is conveyed by color, not announced.
class LiveChatBadgeImage extends StatelessWidget {
  const LiveChatBadgeImage({
    super.key,
    required this.url,
    required this.size,
    required this.fallback,
  });

  final String? url;
  final double size;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final imageUrl = url;
    if (imageUrl == null) return fallback;
    final decodePx =
        MediaQuery.textScalerOf(context).scale(size) *
        MediaQuery.devicePixelRatioOf(context);
    return Image(
      image: buildLiveChatImageProvider(
        imageUrl,
        maxDecodePx: decodePx.ceil().clamp(
          1,
          LiveChatImageProvider.maxTargetDecodePx,
        ),
      ),
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
          SizedBox.square(
            dimension: size,
            child: wasSynchronouslyLoaded || frame != null ? child : null,
          ),
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
