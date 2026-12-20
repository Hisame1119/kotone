import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/locale_format.dart';
import '../../../ytm/domain/ytm_models.dart';
import 'horizontal_track_swipe.dart';
import 'scrub_seek.dart';

/// キューシート全展開時に上部へ出るミニプレイヤー。
///
/// モバイル・ワイド・歌詞ページで同じ部品を使う。右側は高評価 →
/// 再生／一時停止の並び（次へは置かない）。下端 12px はスクラブ専用
/// 領域で、タップと横ドラッグでシークできる。その領域では閉じる
/// タップ・横スワイプ曲送り・シート縦ドラッグを受け付けない。
///
/// アートワークは呼び出し側が渡す。モバイルは別レイヤーのモーフ
/// アートワークと位置合わせするため、[artwork] を渡さず 40px の
/// 空きだけを確保する（左端 14px・上端から 10px・40px 角）。
class QueueMiniBar extends StatefulWidget {
  const QueueMiniBar({
    super.key,
    required this.track,
    required this.isPlaying,
    this.isLoading = false,
    required this.durationMs,
    required this.positionNotifier,
    required this.likeButton,
    this.artwork,
    required this.swipeKey,
    required this.swipeOffset,
    required this.onSwipe,
    required this.willChangeTrack,
    required this.onTap,
    required this.onTogglePlayPause,
    required this.onSeekToMs,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragCancel,
    this.showScrubStrip = true,
  });

  /// ミニバー全体の高さ（内容 60 + スクラブ領域 12）。
  static const double height = 72.0;

  /// 下端のスクラブ専用領域の高さ。
  static const double scrubHeight = 12.0;

  static const double _horizontalPadding = 14.0;

  final YtmTrack track;
  final bool isPlaying;
  final bool isLoading;
  final int durationMs;
  final ValueListenable<int> positionNotifier;

  /// 高評価ボタン（呼び出し側の共通部品をそのまま置く）。
  final Widget likeButton;

  /// アートワーク。null のときはモーフ用に 40px の空きだけ確保する。
  final Widget? artwork;

  final Key swipeKey;
  final ValueNotifier<double> swipeOffset;
  final void Function(TrackSwipeDirection direction) onSwipe;
  final bool Function(TrackSwipeDirection direction) willChangeTrack;

  /// スクラブ領域以外をタップしたとき（シートを閉じる）。
  final VoidCallback onTap;
  final VoidCallback onTogglePlayPause;
  final void Function(int positionMs) onSeekToMs;

  /// シートの縦ドラッグ（ワイド用。モバイルは外側のジェスチャーが受ける）。
  final GestureDragStartCallback? onVerticalDragStart;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;
  final GestureDragCancelCallback? onVerticalDragCancel;

  /// 下端スクラブ帯を出すか。モバイルは独立レイヤーのシークバーが
  /// その役割を担うため false にする（ワイドは従来どおり出す）。
  final bool showScrubStrip;

  @override
  State<QueueMiniBar> createState() => _QueueMiniBarState();
}

class _QueueMiniBarState extends State<QueueMiniBar> {
  double? _dragRatio;

  double _ratioFor(Offset localPosition, double width) => scrubRatioForLocalX(
    localX: localPosition.dx,
    width: width,
    inset: QueueMiniBar._horizontalPadding,
  );

  void _seekToRatio(double ratio) {
    if (widget.durationMs <= 0) return;
    widget.onSeekToMs(scrubSeekMsForRatio(ratio, widget.durationMs));
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    return SizedBox(
      height: QueueMiniBar.height,
      child: Stack(
        children: [
          Positioned.fill(
            bottom: QueueMiniBar.scrubHeight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              onVerticalDragStart: widget.onVerticalDragStart,
              onVerticalDragUpdate: widget.onVerticalDragUpdate,
              onVerticalDragEnd: widget.onVerticalDragEnd,
              onVerticalDragCancel: widget.onVerticalDragCancel,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: QueueMiniBar._horizontalPadding,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: HorizontalTrackSwipe(
                        key: widget.swipeKey,
                        offset: widget.swipeOffset,
                        onSwipe: widget.onSwipe,
                        willChangeTrack: widget.willChangeTrack,
                        child: Row(
                          children: [
                            widget.artwork ??
                                const SizedBox(width: 40, height: 40),
                            const SizedBox(width: 12),
                            Expanded(
                              child: SmoothContentSwitcher(
                                duration: const Duration(milliseconds: 220),
                                beginOffset: const Offset(0.05, 0),
                                alignment: AlignmentDirectional.centerStart,
                                child: Column(
                                  key: ValueKey<String>(
                                    'drawer_meta_${track.videoId}:${track.title}',
                                  ),
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                    Text(
                                      track.artist.isEmpty
                                          ? 'YouTube Music'
                                          : track.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.white.withValues(
                                          alpha: 0.7,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    widget.likeButton,
                    TactileScaleTap(
                      pressedScale: 0.90,
                      child: IconButton(
                        key: const Key('queue_mini_play_btn'),
                        tooltip: widget.isPlaying
                            ? context.l10n.commonPause
                            : context.l10n.commonPlay,
                        constraints: const BoxConstraints.tightFor(
                          width: 40,
                          height: 40,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: widget.onTogglePlayPause,
                        icon: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          switchInCurve: AppMotion.standard,
                          switchOutCurve: const Threshold(1.0),
                          transitionBuilder: (child, animation) {
                            return FadeTransition(
                              opacity: animation,
                              child: ScaleTransition(
                                scale: Tween<double>(
                                  begin: 0.78,
                                  end: 1.0,
                                ).animate(animation),
                                child: child,
                              ),
                            );
                          },
                          child: widget.isLoading
                              ? const SizedBox(
                                  key: ValueKey('queue_mini_loading'),
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  widget.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  key: ValueKey<bool>(widget.isPlaying),
                                  color: Colors.white,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (widget.showScrubStrip)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: QueueMiniBar.scrubHeight,
              child: _buildScrubStrip(context),
            ),
        ],
      ),
    );
  }

  Widget _buildScrubStrip(BuildContext context) {
    final durationMs = widget.durationMs;
    return ValueListenableBuilder<int>(
      valueListenable: widget.positionNotifier,
      builder: (context, posMs, _) {
        final ratio =
            _dragRatio ??
            scrubRatioForPosition(positionMs: posMs, durationMs: durationMs);
        final percent = (ratio * 100).round();
        // 増減アクションは 10 秒刻み。表示値もその刻みに合わせる
        final stepPercent = durationMs > 0
            ? (10000 / durationMs * 100).round()
            : 0;
        void stepBy(int deltaMs) {
          if (durationMs <= 0) return;
          final base = scrubSeekMsForRatio(ratio, durationMs);
          widget.onSeekToMs((base + deltaMs).clamp(0, durationMs));
        }

        return Semantics(
          slider: true,
          label: context.l10n.playerSeek,
          value: formatLocalePercent(context.l10n.localeName, percent / 100),
          increasedValue: formatLocalePercent(
            context.l10n.localeName,
            (percent + stepPercent).clamp(0, 100) / 100,
          ),
          decreasedValue: formatLocalePercent(
            context.l10n.localeName,
            (percent - stepPercent).clamp(0, 100) / 100,
          ),
          onIncrease: durationMs > 0 ? () => stepBy(10000) : null,
          onDecrease: durationMs > 0 ? () => stepBy(-10000) : null,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return GestureDetector(
                key: const Key('queue_mini_scrub_bar'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) =>
                    _seekToRatio(_ratioFor(details.localPosition, width)),
                onHorizontalDragStart: (details) {
                  setState(
                    () => _dragRatio = _ratioFor(details.localPosition, width),
                  );
                },
                onHorizontalDragUpdate: (details) {
                  setState(
                    () => _dragRatio = _ratioFor(details.localPosition, width),
                  );
                },
                onHorizontalDragEnd: (_) {
                  final ratio = _dragRatio;
                  setState(() => _dragRatio = null);
                  if (ratio != null) _seekToRatio(ratio);
                },
                onHorizontalDragCancel: () {
                  setState(() => _dragRatio = null);
                },
                // 下端 12px ではシート縦ドラッグも受け付けない
                // （外側の縦ドラッグに渡さないためここで受ける）。
                onVerticalDragStart: (_) {},
                onVerticalDragUpdate: (_) {},
                onVerticalDragEnd: (_) {},
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: QueueMiniBar._horizontalPadding,
                  ),
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: SizedBox(
                        height: 3,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                            // 再生進捗は時間方向として固定する（RTL でも左から進む）。
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: ratio.clamp(0.0, 1.0),
                              child: const ColoredBox(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
