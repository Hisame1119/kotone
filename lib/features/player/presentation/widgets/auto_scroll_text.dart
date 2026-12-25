import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// 1 行固定で、表示幅を超える場合だけ横に無限ロールするテキスト。
///
/// 動きは「先頭で [startPause] 停止 → [scrollSpeed] px/秒で左へ流れ続け、
/// 複製した先頭が元の位置に来たら継ぎ目なく 0 へ戻る」の繰り返し。
/// 末尾での停止は無く、先頭が右から再び入ってくる。収まる場合は静止表示し、
/// 低電力モード（[lowPowerMode]）と OS のアニメーション無効設定では
/// スクロールせず省略表示にする。一時停止中（[paused]）と、不透明な画面に
/// 覆われている間（`TickerMode` 無効）は先頭で止め、再開は先頭停止から
/// やり直す。読み上げ用には全文を一度だけ出す。
class AutoScrollText extends StatefulWidget {
  const AutoScrollText({
    super.key,
    required this.text,
    this.style,
    this.textAlign = TextAlign.start,
    this.lowPowerMode = false,
    this.paused = false,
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

  /// 一時停止中はロールを止めて先頭で静止する（省略表示にはしない）。
  final bool paused;

  @override
  State<AutoScrollText> createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<AutoScrollText>
    with WidgetsBindingObserver {
  /// スクロール更新間隔。40px/秒では約 30Hz で十分滑らかで、
  /// 60/120Hz のフレーム描画を常時発生させない。
  static const Duration _scrollInterval = Duration(milliseconds: 33);

  /// 先頭停止中はこのタイマーだけで待ち、フレーム描画を発生させない。
  Timer? _pauseTimer;
  Timer? _scrollTimer;

  final ValueNotifier<double> _offsetNotifier = ValueNotifier<double>(0);

  /// 現在設定済みのスクロール距離（px）。0 は未設定・静止。
  double _configuredDistance = 0;

  /// アプリが前面にあるか。Timer はバックグラウンドでも発火し続けるため、
  /// 前面でない間は止める（発熱対策）。
  bool _appResumed = true;

  /// 画面が見えているか。不透明な画面に覆われると `TickerMode` が無効に
  /// なるため、その間は止める（発熱対策）。
  bool _tickerEnabled = true;

  /// タイマーを動かしてよいか。
  bool get _canScroll => _appResumed && _tickerEnabled && !widget.paused;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled == _tickerEnabled) return;
    _tickerEnabled = enabled;
    _syncScrollState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _appResumed) return;
    _appResumed = resumed;
    _syncScrollState();
  }

  /// 実行可否の変化を反映する。止まるときは先頭へ戻し、再開は先頭停止
  /// からやり直す。距離が未設定なら build の configure 経由で始まる。
  void _syncScrollState() {
    _stopAll();
    _offsetNotifier.value = 0;
    if (_canScroll && _configuredDistance > 0) {
      _scheduleStartPause();
    }
  }

  void _scheduleStartPause() {
    // 開始経路が複数あるため、既存タイマーを両方止めて冪等にする。
    _stopAll();
    if (!_canScroll || _configuredDistance <= 0) return;
    _pauseTimer = Timer(AutoScrollText.startPause, () {
      _pauseTimer = null;
      if (!mounted || !_canScroll || _configuredDistance <= 0) return;
      _scrollTimer = Timer.periodic(_scrollInterval, (_) => _advance());
    });
  }

  void _advance() {
    final distance = _configuredDistance;
    if (distance <= 0 || !_canScroll) {
      _stopAll();
      return;
    }
    final step =
        AutoScrollText.scrollSpeed * _scrollInterval.inMilliseconds / 1000;
    final next = _offsetNotifier.value + step;
    // 周期の終わり（複製位置で先頭と一致）に達したら 0 へ戻して
    // 先頭停止に入る。1 ステップ手前で丸めても見た目は変わらない。
    if (next >= distance - step) {
      _scrollTimer?.cancel();
      _scrollTimer = null;
      _offsetNotifier.value = 0;
      _scheduleStartPause();
      return;
    }
    _offsetNotifier.value = next;
  }

  void _stopAll() {
    _pauseTimer?.cancel();
    _pauseTimer = null;
    _scrollTimer?.cancel();
    _scrollTimer = null;
  }

  @override
  void didUpdateWidget(AutoScrollText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.style != widget.style ||
        oldWidget.lowPowerMode != widget.lowPowerMode) {
      // 曲変更などで内容が変わったら先頭位置からやり直す。
      _configuredDistance = 0;
      _stopAll();
      _offsetNotifier.value = 0;
    }
    if (oldWidget.paused != widget.paused) {
      _syncScrollState();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopAll();
    _offsetNotifier.dispose();
    super.dispose();
  }

  /// 測った距離に合わせて周期を設定する（build 中には触らない）。
  bool _isConfiguredFor(double distance) =>
      (distance - _configuredDistance).abs() < 0.5 &&
      (distance <= 0 ||
          !_canScroll ||
          _pauseTimer != null ||
          _scrollTimer != null);

  void _scheduleConfigure(double distance) {
    if (_isConfiguredFor(distance)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_isConfiguredFor(distance)) {
        return;
      }
      _configuredDistance = distance;
      _stopAll();
      _offsetNotifier.value = 0;
      if (distance <= 0) {
        return;
      }
      _scheduleStartPause();
    });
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
                child: ValueListenableBuilder<double>(
                  valueListenable: _offsetNotifier,
                  // 読み方向に合わせて流す。RTL では開始側（右）から
                  // 末尾側へ向けて正方向に移動する。
                  builder: (context, offset, child) => Transform.translate(
                    offset: Offset(
                      Directionality.of(context) == TextDirection.rtl
                          ? offset
                          : -offset,
                      0,
                    ),
                    child: child,
                  ),
                  child: OverflowBox(
                    alignment: AlignmentDirectional.centerStart,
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
