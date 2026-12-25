import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// アルバムアート事前ブラー加工テクスチャ + 軽量 FragmentShader による動的アンビエント背景。
///
/// 毎フレーム `ImageFilter.blur` を生成せず、曲切替時のみ 1 度オフスクリーンブラーを焼き込んだ
/// 256×256 テクスチャと手動バイリニア補間シェーダーで描画する。
/// 動きが遅い背景のため更新は約 30Hz に間引き（[frameInterval]）、
/// 一時停止中・省電力時はタイマー自体を止めてフレーム描画を発生させない。
/// [externalTickMs] が渡された場合は独自タイマーを作らず、呼び出し側の単一クロックへ同期する。
class AmbientBackgroundWidget extends StatefulWidget {
  const AmbientBackgroundWidget({
    super.key,
    required this.palette,
    this.artworkProvider,
    this.lowPowerMode = false,
    this.paused = false,
    this.externalTickMs,
  });

  /// アンビエント更新間隔。60/120Hz の表示でも約 30Hz までに抑える。
  static const Duration frameInterval = Duration(milliseconds: 33);

  final List<Color> palette;
  final ImageProvider? artworkProvider;
  final bool lowPowerMode;
  final bool paused;

  /// 外部の単一フレームクロック（単調増加する経過 ms）。
  ///
  /// 非 null のときは内部 [Timer] を生成せず、この通知から [frameInterval] 相当の
  /// 間隔で背景を進める。
  final ValueListenable<int>? externalTickMs;

  @override
  State<AmbientBackgroundWidget> createState() =>
      _AmbientBackgroundWidgetState();
}

class _AmbientBackgroundWidgetState extends State<AmbientBackgroundWidget>
    with WidgetsBindingObserver {
  static const String _shaderAsset = 'shaders/ambient_blur.frag';
  static const int _artworkTexSize = 128;

  ui.FragmentProgram? _program;
  ui.Image? _dummyTexture;
  ui.Image? _artworkTexture;
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;
  int _artworkLoadGeneration = 0;

  Timer? _timer;
  ValueListenable<int>? _subscribedExternalTick;
  int? _lastExternalTickMs;

  /// アプリが前面にあるか。Timer は Ticker と違いバックグラウンドでも
  /// 発火し続けるため、前面でない間は止めて発熱対策を損なわない。
  bool _appResumed = true;
  final ValueNotifier<double> _timeNotifier = ValueNotifier<double>(0.0);
  double _accumulatedSec = 0.0;
  bool _disposed = false;

  late List<Color> _currentPalette;
  late List<Color> _fromPalette;
  late List<Color> _targetPalette;
  double _paletteLerp = 1.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _currentPalette = _normalizePalette(widget.palette);
    _fromPalette = _currentPalette;
    _targetPalette = _currentPalette;

    _syncTimer();

    _initResources();
    _resolveArtwork(widget.artworkProvider);
  }

  Future<void> _initResources() async {
    try {
      final dummy = await _createDummyTexture();
      if (_disposed) {
        dummy.dispose();
        return;
      }
      _dummyTexture = dummy;

      final program = await ui.FragmentProgram.fromAsset(_shaderAsset);
      if (_disposed) {
        return;
      }
      setState(() {
        _program = program;
      });
    } catch (_) {
      // シェーダー未ロード環境（ヘッドレステスト等）ではフォールバックグラデーションを描画する
    }
  }

  Future<ui.Image> _createDummyTexture() {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 1, 1),
      Paint()..color = const Color(0xFF0A0A0F),
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImage(1, 1);
    } finally {
      picture.dispose();
    }
  }

  void _resolveArtwork(ImageProvider? provider) {
    _clearArtworkStream();
    final generation = ++_artworkLoadGeneration;
    if (provider == null) {
      if (_artworkTexture != null) {
        _artworkTexture?.dispose();
        _artworkTexture = null;
        if (mounted) setState(() {});
      }
      return;
    }

    final resized = ResizeImage.resizeIfNeeded(
      _artworkTexSize,
      _artworkTexSize,
      provider,
    );
    final stream = resized.resolve(const ImageConfiguration());
    final listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        if (_disposed || generation != _artworkLoadGeneration) {
          return;
        }
        final cloned = info.image.clone();
        _applyBlurredArtwork(cloned, generation);
      },
      onError: (_, _) {
        if (!_disposed &&
            generation == _artworkLoadGeneration &&
            _artworkTexture != null) {
          _artworkTexture?.dispose();
          _artworkTexture = null;
          if (mounted) setState(() {});
        }
      },
    );
    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
  }

  Future<void> _applyBlurredArtwork(ui.Image cloned, int generation) async {
    ui.Image processed;
    try {
      processed = await _buildPreblurredArtwork(cloned);
    } catch (_) {
      processed = cloned.clone();
    } finally {
      cloned.dispose();
    }

    if (_disposed || generation != _artworkLoadGeneration) {
      processed.dispose();
      return;
    }

    _artworkTexture?.dispose();
    _artworkTexture = processed;
    if (mounted) {
      setState(() {});
    }
  }

  Future<ui.Image> _buildPreblurredArtwork(ui.Image src) async {
    const size = _artworkTexSize;
    const double pad = 24.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final srcRect = Rect.fromLTWH(
      0,
      0,
      src.width.toDouble(),
      src.height.toDouble(),
    );
    final dstRect = Rect.fromLTWH(-pad, -pad, size + pad * 2, size + pad * 2);
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..imageFilter = ui.ImageFilter.blur(
        sigmaX: 20.0,
        sigmaY: 20.0,
        tileMode: TileMode.clamp,
      );
    canvas.drawImageRect(src, srcRect, dstRect, paint);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(size, size);
    } finally {
      picture.dispose();
    }
  }

  void _clearArtworkStream() {
    if (_imageStream != null && _imageStreamListener != null) {
      _imageStream!.removeListener(_imageStreamListener!);
    }
    _imageStream = null;
    _imageStreamListener = null;
  }

  bool get _shouldAnimate =>
      _appResumed && !widget.lowPowerMode && !widget.paused;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _syncTimer();
  }

  void _unsubscribeExternalTick() {
    _subscribedExternalTick?.removeListener(_onExternalTick);
    _subscribedExternalTick = null;
    _lastExternalTickMs = null;
  }

  void _onExternalTick() {
    if (_disposed || !_shouldAnimate) return;
    final tick = _subscribedExternalTick;
    if (tick == null) return;
    final nowMs = tick.value;
    final prev = _lastExternalTickMs;
    if (prev == null) {
      _lastExternalTickMs = nowMs;
      _advance(AmbientBackgroundWidget.frameInterval);
      return;
    }
    final deltaMs = nowMs - prev;
    if (deltaMs < AmbientBackgroundWidget.frameInterval.inMilliseconds - 2) {
      return;
    }
    _lastExternalTickMs = nowMs;
    _advance(Duration(milliseconds: deltaMs.clamp(1, 100)));
  }

  void _syncTimer() {
    final externalTick = widget.externalTickMs;
    if (externalTick != null) {
      _timer?.cancel();
      _timer = null;
      if (_shouldAnimate) {
        if (!identical(_subscribedExternalTick, externalTick)) {
          _unsubscribeExternalTick();
          _subscribedExternalTick = externalTick;
          _lastExternalTickMs = null;
          externalTick.addListener(_onExternalTick);
        }
      } else {
        _unsubscribeExternalTick();
      }
      return;
    }

    _unsubscribeExternalTick();
    if (_shouldAnimate) {
      _timer ??= Timer.periodic(
        AmbientBackgroundWidget.frameInterval,
        (_) => _advance(AmbientBackgroundWidget.frameInterval),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _advance(Duration step) {
    final dtSec = step.inMicroseconds / 1000000.0;
    _accumulatedSec += dtSec;

    if (_paletteLerp < 1.0) {
      _paletteLerp = (_paletteLerp + dtSec / 0.6).clamp(0.0, 1.0);
      _currentPalette = [
        Color.lerp(_fromPalette[0], _targetPalette[0], _paletteLerp)!,
        Color.lerp(_fromPalette[1], _targetPalette[1], _paletteLerp)!,
        Color.lerp(_fromPalette[2], _targetPalette[2], _paletteLerp)!,
      ];
    }

    _timeNotifier.value = _accumulatedSec;
  }

  @override
  void didUpdateWidget(covariant AmbientBackgroundWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_listColorEquals(oldWidget.palette, widget.palette)) {
      _fromPalette = List<Color>.from(_currentPalette);
      _targetPalette = _normalizePalette(widget.palette);
      if (widget.lowPowerMode || widget.paused) {
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
      } else {
        _paletteLerp = 0.0;
      }
    }

    if (oldWidget.artworkProvider != widget.artworkProvider) {
      _resolveArtwork(widget.artworkProvider);
    }

    if (oldWidget.lowPowerMode != widget.lowPowerMode ||
        oldWidget.paused != widget.paused ||
        oldWidget.externalTickMs != widget.externalTickMs) {
      if (widget.lowPowerMode) {
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
        _timeNotifier.value = _accumulatedSec;
      }
      _syncTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _artworkLoadGeneration++;
    _timer?.cancel();
    _unsubscribeExternalTick();
    _clearArtworkStream();
    _dummyTexture?.dispose();
    _artworkTexture?.dispose();
    _timeNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final program = _program;
    final dummy = _dummyTexture;
    if (program == null || dummy == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _currentPalette[0].withValues(alpha: 0.72),
              _currentPalette[1].withValues(alpha: 0.56),
              const Color(0xFF0A0A0F),
            ],
          ),
        ),
        child: const SizedBox.expand(),
      );
    }

    return RepaintBoundary(
      child: CustomPaint(
        painter: _AmbientShaderPainter(
          program: program,
          timeNotifier: _timeNotifier,
          palette: List<Color>.of(_currentPalette),
          dummyTexture: dummy,
          artworkTexture: _artworkTexture,
          lowPowerMode: widget.lowPowerMode,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  List<Color> _normalizePalette(List<Color> raw) {
    if (raw.isEmpty) {
      return const [Color(0xFF1E3A8A), Color(0xFF6D28D9), Color(0xFF0F766E)];
    }
    if (raw.length == 1) {
      return [raw[0], raw[0], raw[0]];
    }
    if (raw.length == 2) {
      return [raw[0], raw[1], raw[0]];
    }
    return raw.take(3).toList();
  }

  bool _listColorEquals(List<Color> a, List<Color> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _AmbientShaderPainter extends CustomPainter {
  _AmbientShaderPainter({
    required this.program,
    required this.timeNotifier,
    required this.palette,
    required this.dummyTexture,
    required this.artworkTexture,
    required this.lowPowerMode,
  }) : super(repaint: timeNotifier);

  final ui.FragmentProgram program;
  final ValueNotifier<double> timeNotifier;
  final List<Color> palette;
  final ui.Image dummyTexture;
  final ui.Image? artworkTexture;
  final bool lowPowerMode;

  @override
  void paint(Canvas canvas, Size size) {
    final shader = program.fragmentShader();
    final cA = palette[0];
    final cB = palette[1];
    final cC = palette[2];

    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, timeNotifier.value);
    shader.setFloat(3, lowPowerMode ? 0.0 : 1.0);
    shader.setFloat(4, cA.r);
    shader.setFloat(5, cA.g);
    shader.setFloat(6, cA.b);
    shader.setFloat(7, cB.r);
    shader.setFloat(8, cB.g);
    shader.setFloat(9, cB.b);
    shader.setFloat(10, cC.r);
    shader.setFloat(11, cC.g);
    shader.setFloat(12, cC.b);
    shader.setFloat(13, artworkTexture != null ? 1.0 : 0.0);

    shader.setImageSampler(0, artworkTexture ?? dummyTexture);

    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _AmbientShaderPainter oldDelegate) {
    // 一時停止中にパレットだけ変わった場合も再描画する
    // （timeNotifier が進まないため shouldRepaint で拾う必要がある）。
    return oldDelegate.program != program ||
        oldDelegate.artworkTexture != artworkTexture ||
        oldDelegate.lowPowerMode != lowPowerMode ||
        !_samePalette(oldDelegate.palette, palette);
  }

  static bool _samePalette(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
