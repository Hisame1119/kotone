import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// アプリ全体で共有するアニメーションカーブと所要時間定数。
class AppMotion {
  const AppMotion._();

  static const Curve standard = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve exit = Curves.easeInCubic;

  static const Duration fast = Duration(milliseconds: 160);
  static const Duration medium = Duration(milliseconds: 240);
  static const Duration page = Duration(milliseconds: 320);

  /// YTMImmersionMobile 準拠のシート用スプリング定数。
  static const SpringDescription sheetSpring = SpringDescription(
    mass: 0.8,
    stiffness: 260,
    damping: 26,
  );
  static const SpringDescription queueSpring = SpringDescription(
    mass: 0.7,
    stiffness: 240,
    damping: 24,
  );
}

/// 指追従ドラッグ＋上方向ラバーバンド抵抗＋スプリング復帰付きボトムシートを表示する。
///
/// [barrierOpacity] is the darkness of the background while open; 0 keeps the
/// content behind fully visible. [onHeightChanged] reports the sheet height
/// after layout, also when only its content changes size.
Future<T?> showSpringBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double barrierOpacity = 0.56,
  ValueChanged<double>? onHeightChanged,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (dialogContext, _, _) {
      return _SpringBottomSheetRouteContainer(
        builder: builder,
        barrierOpacity: barrierOpacity,
        onHeightChanged: onHeightChanged,
      );
    },
  );
}

class _SpringBottomSheetRouteContainer extends StatefulWidget {
  const _SpringBottomSheetRouteContainer({
    required this.builder,
    required this.barrierOpacity,
    this.onHeightChanged,
  });

  final WidgetBuilder builder;
  final double barrierOpacity;
  final ValueChanged<double>? onHeightChanged;

  @override
  State<_SpringBottomSheetRouteContainer> createState() =>
      _SpringBottomSheetRouteContainerState();
}

class _SpringBottomSheetRouteContainerState
    extends State<_SpringBottomSheetRouteContainer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _translateController;
  double _sheetHeight = 360.0;
  bool _closing = false;
  bool _isScrollableDragging = false;
  bool _draggingFromOverscroll = false;

  @override
  void initState() {
    super.initState();
    _translateController = AnimationController.unbounded(
      vsync: this,
      value: 420.0,
    );
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _translateController.value = 0.0;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _closing) return;
        _animateSpringTo(0.0);
      });
    }
  }

  @override
  void dispose() {
    _translateController.dispose();
    super.dispose();
  }

  void _animateSpringTo(double target, {double velocity = 0.0}) {
    final simulation = SpringSimulation(
      AppMotion.sheetSpring,
      _translateController.value,
      target,
      velocity,
    );
    _translateController.animateWith(simulation);
  }

  Future<void> _dismiss({double startVelocity = 0.0}) async {
    if (_closing) return;
    _closing = true;
    final target = math.max(_sheetHeight + 48.0, 380.0);
    final remaining = ((target - _translateController.value) / target).clamp(
      0.2,
      1.0,
    );
    final durationMs = (180 * remaining).clamp(120, 220).round();
    await _translateController.animateTo(
      target,
      duration: Duration(milliseconds: durationMs),
      curve: AppMotion.exit,
    );
    if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) {
        _isScrollableDragging = true;
      }
      return false;
    }
    if (notification is OverscrollNotification) {
      if (!_closing &&
          notification.dragDetails != null &&
          notification.overscroll < 0 &&
          notification.metrics.pixels <= 0.5) {
        _draggingFromOverscroll = true;
        _translateController.value =
            (_translateController.value - notification.overscroll).clamp(
              0.0,
              double.infinity,
            );
      }
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      if (!_closing &&
          _draggingFromOverscroll &&
          _translateController.value > 0 &&
          (notification.scrollDelta ?? 0.0) > 0) {
        _translateController.value =
            (_translateController.value - notification.scrollDelta!).clamp(
              0.0,
              double.infinity,
            );
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      _isScrollableDragging = false;
      if (_draggingFromOverscroll) {
        _draggingFromOverscroll = false;
        if (!_closing) {
          final vy = -(notification.dragDetails?.primaryVelocity ?? 0.0);
          if (_translateController.value > 70.0 || vy > 450.0) {
            unawaited(_dismiss(startVelocity: vy));
          } else {
            _animateSpringTo(0.0, velocity: vy * 0.25);
          }
        }
      }
      return false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _translateController,
            builder: (context, _) {
              final progress =
                  (1.0 -
                          (_translateController.value /
                              math.max(_sheetHeight, 240.0)))
                      .clamp(0.0, 1.0);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _dismiss,
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: widget.barrierOpacity * progress,
                  ),
                ),
              );
            },
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedBuilder(
              animation: _translateController,
              builder: (context, child) {
                return Transform.translate(
                  offset: Offset(0, _translateController.value),
                  child: child,
                );
              },
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragUpdate: (details) {
                  if (_closing || _isScrollableDragging) return;
                  final next = _translateController.value + details.delta.dy;
                  _translateController.value = next < 0 ? next * 0.15 : next;
                },
                onVerticalDragEnd: (details) {
                  if (_closing || _isScrollableDragging) return;
                  final vy = details.primaryVelocity ?? 0.0;
                  if (_translateController.value > 70.0 || vy > 450.0) {
                    unawaited(_dismiss(startVelocity: vy));
                  } else {
                    _animateSpringTo(0.0, velocity: vy * 0.25);
                  }
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleScrollNotification,
                  child: _MeasureSizeBox(
                    onSize: (size) {
                      if (size.height <= 0) return;
                      _sheetHeight = size.height;
                      widget.onHeightChanged?.call(size.height);
                    },
                    child: widget.builder(context),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MeasureSizeBox extends StatefulWidget {
  const _MeasureSizeBox({required this.onSize, required this.child});

  final ValueChanged<Size> onSize;
  final Widget child;

  @override
  State<_MeasureSizeBox> createState() => _MeasureSizeBoxState();
}

class _MeasureSizeBoxState extends State<_MeasureSizeBox> {
  Size? _last;

  void _measureAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final size = context.size;
      if (size != null && size != _last) {
        _last = size;
        widget.onSize(size);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _measureAfterLayout();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _measureAfterLayout();
        return true;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}

/// タイマーを使わずにリスト／カード要素を順番にフェード＋スライドインさせるラッパー。
class StaggeredFadeSlide extends StatefulWidget {
  const StaggeredFadeSlide({
    super.key,
    required this.index,
    required this.child,
    this.beginOffset = const Offset(0, 0.06),
  });

  final int index;
  final Widget child;
  final Offset beginOffset;

  @override
  State<StaggeredFadeSlide> createState() => _StaggeredFadeSlideState();
}

class _StaggeredFadeSlideState extends State<StaggeredFadeSlide>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final CurvedAnimation _curved;
  late Animation<Offset> _offset;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    final delayMs = (widget.index * 35).clamp(0, 210);
    final totalMs = 260 + delayMs;
    final startFraction = delayMs / totalMs;

    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: totalMs),
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(startFraction, 1.0, curve: AppMotion.standard),
    );
    _opacity = Tween<double>(begin: 0.0, end: 1.0).animate(_curved);
    _offset = Tween<Offset>(
      begin: widget.beginOffset,
      end: Offset.zero,
    ).animate(_curved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      // 横スライドは開始側・末尾側の向きに合わせ、RTL では反転する。
      final begin = Directionality.of(context) == TextDirection.rtl
          ? Offset(-widget.beginOffset.dx, widget.beginOffset.dy)
          : widget.beginOffset;
      _offset = Tween<Offset>(begin: begin, end: Offset.zero).animate(_curved);
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _offset, child: widget.child),
    );
  }
}

/// 子のタップ判定を奪わずに押し込みスケールフィードバックを与えるラッパー。
class TactileScaleTap extends StatefulWidget {
  const TactileScaleTap({
    super.key,
    required this.child,
    this.pressedScale = 0.96,
  });

  final Widget child;
  final double pressedScale;

  @override
  State<TactileScaleTap> createState() => _TactileScaleTapState();
}

class _TactileScaleTapState extends State<TactileScaleTap> {
  bool _pressed = false;

  void _setPressed(bool value) {
    // タップで自身がツリーから外れるボタン（シートを閉じる等）では
    // pointer up が dispose 後に届くことがある
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// ロード中・空表示・結果表示を滑らかなフェード＋微スライドで切り替えるスイッチャー。
class SmoothContentSwitcher extends StatelessWidget {
  const SmoothContentSwitcher({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
    this.beginOffset = const Offset(0, 0.025),
    this.alignment = Alignment.center,
  });

  final Widget child;
  final Duration duration;
  final Offset beginOffset;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    // 横スライドは開始側・末尾側の向きに合わせ、RTL では反転する。
    final effectiveBeginOffset = Directionality.of(context) == TextDirection.rtl
        ? Offset(-beginOffset.dx, beginOffset.dy)
        : beginOffset;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: AppMotion.standard,
      switchOutCurve: AppMotion.exit,
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: alignment,
          children: [...previousChildren, ?currentChild],
        );
      },
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: effectiveBeginOffset,
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}
