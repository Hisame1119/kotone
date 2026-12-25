import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/startup_splash_overlay.dart';
import '../../data/ytm_innertube_client.dart';
import '../../data/ytm_innertube_parser.dart';
import 'artwork_image_provider.dart';

/// アートワーク URL を表示サイズに応じた解像度バケット・プロキシ解決込みの URL へ変換する。
String? resolveSizedArtworkUrl(String? rawUrl, {double? targetSize}) {
  final trimmed = rawUrl?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return null;
  }
  // 生成タイルなどの同梱アセットはそのまま通す。
  if (trimmed.startsWith('assets/')) return trimmed;
  final bucket = targetSize == null ? null : artworkBucketFor(targetSize);
  final normalized = bucket == null
      ? trimmed
      : YtmInnerTubeParser.upscaleThumbnailUrl(trimmed, targetSize: bucket);
  return YtmInnerTubeClient.resolveArtworkUrl(normalized);
}

/// 表示サイズ (論理px) から取得解像度バケット (px) を返す。
int artworkBucketFor(double targetSize) => switch (targetSize) {
  <= 80 => 160,
  <= 200 => 360,
  _ => 544,
};

/// アートワーク URL をプロキシ解決込みの取得先 URL へ変換する。
String? resolveEffectiveArtworkUrl(String? rawUrl) {
  return resolveSizedArtworkUrl(rawUrl);
}

/// 4:3 レターボックス黒帯を含みやすい ytimg 静的サムネイルかどうかを判定する。
bool isLetterboxedYtimgThumbnail(String? rawUrl) {
  final trimmed = rawUrl?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return false;
  }
  final uri = Uri.tryParse(
    trimmed.startsWith('//') ? 'https:$trimmed' : trimmed,
  );
  if (uri == null) {
    return false;
  }
  final host = uri.host.toLowerCase();
  if (host != 'ytimg.com' && !host.endsWith('.ytimg.com')) {
    return false;
  }
  final path = uri.path.toLowerCase();
  return RegExp(r'/(?:hq|sd)?default\.(?:jpg|webp)$').hasMatch(path);
}

/// 背景シェーダ等向けの [ImageProvider] を返す。
///
/// Offline Mix の生成タイルなど同梱アセット（`assets/`）は
/// [AssetImage]、それ以外はネットワーク画像として解決する。
ImageProvider? resolveArtworkImageProvider(
  String? rawUrl, {
  double? targetSize,
}) {
  final effective = resolveSizedArtworkUrl(rawUrl, targetSize: targetSize);
  if (effective == null) {
    return null;
  }
  if (effective.startsWith('assets/')) {
    return AssetImage(effective);
  }
  return buildArtworkImageProvider(effective);
}

/// YouTube Music アートワークを安全に表示するサムネイルウィジェット。
///
/// デコードサイズは表示サイズではなく取得バケットから決めるため、飛行・モーフ遷移で
/// [size] が毎フレーム変わっても画像キャッシュのキーが変わらず再デコード・ちらつきが起きない。
class YtmArtwork extends StatefulWidget {
  const YtmArtwork({
    super.key,
    required this.artworkUrl,
    this.size = 52,
    this.networkSize,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.fallbackIcon = Icons.music_note_rounded,
  });

  final String? artworkUrl;
  final double size;
  final double? networkSize;
  final BorderRadius borderRadius;
  final IconData fallbackIcon;

  @override
  State<YtmArtwork> createState() => _YtmArtworkState();
}

class _YtmArtworkState extends State<YtmArtwork> {
  /// 一度でも画像フレームを描画したか。以後の URL 切替では旧画像を残したまま差し替える。
  ///
  /// frameBuilder 内でのみ読み書きする描画用フラグのため setState は不要（再ビルドを起こさない）。
  bool _hasPaintedFrame = false;

  StartupSplashThumbnailTracker? _splashTracker;
  StartupSplashThumbnailHandle? _splashHandle;
  String? _trackedSplashUrl;
  bool _reportedSplashSettled = false;

  void _syncSplashTracking(String? effectiveUrl) {
    final tracker = StartupSplashThumbnailScope.maybeOf(context);
    // Bundled local assets (`assets/`) paint almost immediately and are not
    // network thumbnails; skip tracking them so they never hold the splash.
    if (tracker == null ||
        !tracker.isTracking ||
        effectiveUrl == null ||
        effectiveUrl.startsWith('assets/')) {
      _unregisterSplashHandle();
      return;
    }
    if (_splashTracker == tracker &&
        _trackedSplashUrl == effectiveUrl &&
        _splashHandle != null) {
      return;
    }
    _unregisterSplashHandle();
    _splashTracker = tracker;
    _trackedSplashUrl = effectiveUrl;
    _reportedSplashSettled = false;
    _splashHandle = tracker.register(
      url: effectiveUrl,
      contextGetter: () => context,
    );
  }

  void _unregisterSplashHandle() {
    final handle = _splashHandle;
    if (handle != null) {
      _splashTracker?.unregister(handle);
    }
    _splashHandle = null;
    _splashTracker = null;
    _trackedSplashUrl = null;
    _reportedSplashSettled = false;
  }

  void _reportSplashSettled() {
    if (_reportedSplashSettled) return;
    final handle = _splashHandle;
    if (handle == null) return;
    _reportedSplashSettled = true;
    _splashTracker?.markSettled(handle);
  }

  @override
  void dispose() {
    _unregisterSplashHandle();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final targetSize = widget.networkSize ?? size;
    final effective = resolveSizedArtworkUrl(
      widget.artworkUrl,
      targetSize: targetSize,
    );
    final cropLetterbox = isLetterboxedYtimgThumbnail(widget.artworkUrl);
    if (effective == null) {
      _hasPaintedFrame = false;
    }
    _syncSplashTracking(effective);

    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _ArtworkPlaceholder(size: size, icon: widget.fallbackIcon),
            if (effective != null)
              Transform.scale(
                scale: cropLetterbox ? 1.36 : 1.0,
                child: Image(
                  // 取得バケット (=元画像の解像度) でデコードし、同一 URL は常に同一キャッシュキーにする
                  image: ResizeImage.resizeIfNeeded(
                    null,
                    artworkBucketFor(targetSize),
                    resolveArtworkImageProvider(
                      widget.artworkUrl,
                      targetSize: targetSize,
                    )!,
                  ),
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  frameBuilder:
                      (context, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded) {
                          _hasPaintedFrame = true;
                          _reportSplashSettled();
                          return child;
                        }
                        // gaplessPlayback で旧画像が残っている間は透明に戻さない
                        final visible = frame != null || _hasPaintedFrame;
                        if (frame != null) {
                          _hasPaintedFrame = true;
                          _reportSplashSettled();
                        }
                        return AnimatedOpacity(
                          opacity: visible ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOut,
                          child: child,
                        );
                      },
                  errorBuilder: (_, _, _) {
                    // 失敗後の次 URL は旧画像が無いのでフェードインから始める
                    _hasPaintedFrame = false;
                    _reportSplashSettled();
                    return const SizedBox.shrink();
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ArtworkPlaceholder extends StatelessWidget {
  const _ArtworkPlaceholder({required this.size, required this.icon});

  final double size;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: surface.isDark
              ? [
                  Colors.white.withValues(alpha: 0.14),
                  surface.accent.withValues(alpha: 0.18),
                  Colors.white.withValues(alpha: 0.05),
                ]
              : [
                  surface.artworkPlaceholderBg,
                  surface.accent.withValues(alpha: 0.14),
                  surface.elevatedBg,
                ],
        ),
      ),
      child: Center(
        child: Icon(
          icon,
          size: (size * 0.44).clamp(16.0, 48.0),
          color: surface.fg(0.62),
        ),
      ),
    );
  }
}
