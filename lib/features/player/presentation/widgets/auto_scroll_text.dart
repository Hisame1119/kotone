import 'package:material_ui/material_ui.dart';

/// 1 行固定で、表示幅を超える場合だけ横に無限ロールするテキスト。
///
/// 動きは「先頭で [startPause] 停止 → [scrollSpeed] px/秒で左へ流れ続け、
/// 複製した先頭が元の位置に来たら継ぎ目なく 0 へ戻る」の繰り返し。
/// 末尾での停止は無く、先頭が右から再び入ってくる。収まる場合は静止表示し、
/// 低電力モード（[lowPowerMode]）と OS のアニメーション無効設定では
/// スクロールせず省略表示にする。読み上げ用には全文を一度だけ出す。
class AutoScrollText extends StatefulWidget {
  const AutoScrollText({
    super.key,
    required this.text,
    this.style,
    this.textAlign = TextAlign.start,
    this.lowPowerMode = false,
  });

  /// 先頭で止まる時間。
  static const Duration startPause = Duration(milliseconds: 1200);

  /// 複製との間隔（px）。
  static const double gap = 48;

  /// スクロール速度（px/秒）。
  static const double scrollSpeed = 40;

  final String text;
  final TextStyle? style;
  final TextAlign textAlign;

  /// 省電力時はスクロールせず省略表示にする。
  final bool lowPowerMode;

  @override
  State<AutoScrollText> createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<AutoScrollText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// 現在アニメーションに設定済みのスクロール距離（px）。0 は未設定・静止。
  double _configuredDistance = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
  }

  @override
  void didUpdateWidget(AutoScrollText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.style != widget.style ||
        oldWidget.lowPowerMode != widget.lowPowerMode) {
      // 曲変更などで内容が変わったら先頭位置からやり直す。
      _configuredDistance = 0;
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 測った距離に合わせてアニメーション周期を設定する（build 中には触らない）。
  void _scheduleConfigure(double distance) {
    if ((distance - _configuredDistance).abs() < 0.5 &&
        (distance <= 0 || _controller.isAnimating)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if ((distance - _configuredDistance).abs() < 0.5 &&
          (distance <= 0 || _controller.isAnimating)) {
        return;
      }
      _configuredDistance = distance;
      if (distance <= 0) {
        _controller
          ..stop()
          ..value = 0;
        return;
      }
      final scrollMs = (distance / AutoScrollText.scrollSpeed * 1000).round();
      _controller
        ..duration =
            AutoScrollText.startPause + Duration(milliseconds: scrollMs)
        ..value = 0
        ..repeat();
    });
  }

  double _offsetAt(double t) {
    final distance = _configuredDistance;
    if (distance <= 0) return 0;
    final scrollSeconds = distance / AutoScrollText.scrollSpeed;
    final totalSeconds =
        AutoScrollText.startPause.inMilliseconds / 1000 + scrollSeconds;
    final elapsed = t * totalSeconds;
    final startSeconds = AutoScrollText.startPause.inMilliseconds / 1000;
    if (elapsed <= startSeconds) return 0;
    final scrolled = (elapsed - startSeconds) * AutoScrollText.scrollSpeed;
    // 周期（本文幅＋間隔）で割った余り。複製位置で 0 と見た目が一致する。
    return scrolled % distance;
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    Widget staticText() => Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.textAlign,
      style: style,
    );

    if (widget.lowPowerMode || disableAnimations) {
      _scheduleConfigure(0);
      return staticText();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) {
          _scheduleConfigure(0);
          return staticText();
        }
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
        )..layout();
        if (painter.width - constraints.maxWidth <= 0.5) {
          _scheduleConfigure(0);
          return staticText();
        }
        _scheduleConfigure(painter.width + AutoScrollText.gap);
        return Semantics(
          label: widget.text,
          child: ExcludeSemantics(
            child: ClipRect(
              child: SizedBox(
                width: constraints.maxWidth,
                height: painter.height,
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) => Transform.translate(
                    offset: Offset(-_offsetAt(_controller.value), 0),
                    child: child,
                  ),
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.text,
                          maxLines: 1,
                          softWrap: false,
                          style: style,
                        ),
                        const SizedBox(width: AutoScrollText.gap),
                        Text(
                          widget.text,
                          maxLines: 1,
                          softWrap: false,
                          style: style,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
