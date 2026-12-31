import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// アルバムアート事前ブラー加工テクスチャ + 軽量 FragmentShader による動的アンビエント背景。
///
/// 毎フレーム `ImageFilter.blur` を生成せず、曲切替時のみ 1 度オフスクリーンブラーを焼き込んだ
/// 128×128 テクスチャと手動バイリニア補間シェーダーで描画する。
/// 動きが遅い背景のため定常更新は間引き（[frameInterval]、約 30Hz）、
/// 一時停止中・省電力時は定常タイマー自体を止めてフレーム描画を発生させない。
/// スマホ（アプリとブラウザ）は発熱対策で常に静止させる（[hasSteadyMotion]）。
/// [externalTickMs] が渡された場合は独自タイマーを作らず、呼び出し側の単一クロックへ同期する。
/// テクスチャ差し替え・削除・配色変更・シェーダー初回ロードは、表示中の値から連続に遷移する
/// 一回限りのクロスフェード（[transitionInterval]、約 0.6 秒）で即時切替のチラつきを防ぐ。
/// 遷移は定常クロックとは独立に進み、完了で止まる。
/// ただし [AmbientBackgroundWidget.visible] が false の間（全画面プレイヤーが
/// 閉じている等）は遷移も止め、表示に戻った時点で続きから進める。
class AmbientBackgroundWidget extends StatefulWidget {
  const AmbientBackgroundWidget({
    super.key,
    required this.palette,
    this.artworkProvider,
    this.lowPowerMode = false,
    this.paused = false,
    this.visible = true,
    this.preferStaticBake = false,
    this.externalTickMs,
  });

  /// Test-only hook to simulate `Picture.toImageSync` failures deterministically.
  @visibleForTesting
  static bool debugForceStaticBakeFailure = false;

  /// 定常アンビエント更新間隔（約 30Hz）。
  static const Duration frameInterval = Duration(milliseconds: 33);

  /// 定常の動きを付ける端末か。iOS / Android では発熱対策で静止させる。
  ///
  /// Web でも [defaultTargetPlatform] はブラウザの OS を返すため、スマホの
  /// ブラウザも静止になる。画面幅では判定しない。
  static bool get hasSteadyMotion => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.android => false,
    _ => true,
  };

  /// テクスチャ・配色遷移の刻み。定常の動きの有無によらず約 30Hz で進める。
  static const Duration transitionInterval = Duration(milliseconds: 33);

  /// テクスチャ混合重みの上限（従来の固定値）。
  static const double maxTextureWeight = 0.86;

  final List<Color> palette;
  final ImageProvider? artworkProvider;
  final bool lowPowerMode;
  final bool paused;

  /// 画面に見えているか。false の間は遷移タイマーも止めてフレームを発生させない。
  final bool visible;

  /// When true (used on Google TV), always renders via low-resolution static
  /// baked snapshots (`Picture.toImageSync`) and crossfades baked images
  /// instead of executing the full-resolution live fragment shader.
  final bool preferStaticBake;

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

  /// 使い回す唯一のシェーダー。描画のたびに作らず、明示的な dispose もしない。
  ///
  /// CanvasKit では記録済みの Picture がシェーダーの uniform 領域をコピーせずに
  /// 参照し続ける。シェーダーが先に解放（GC または dispose）されると、表示中の
  /// 背景が解放済みメモリを読んで黒や砂嵐になる（#388）。State が保持して寿命を
  /// 表示より長くし、解放は State の破棄後に GC へ任せる。
  ui.FragmentShader? _shader;
  ui.Image? _dummyTexture;
  ui.Image? _previousTexture;
  ui.Image? _artworkTexture;
  double _textureMix = 1.0;
  double _textureWeight = 0.0;
  double _textureWeightTarget = 0.0;
  double _shaderIntro = 0.0;
  bool _shaderReady = false;
  Timer? _transitionTimer;
  int _bakePendingCount = 0;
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

  ui.Image? _bakedFrame;
  ui.Image? _previousBakedFrame;
  double _bakedMix = 1.0;
  _AmbientBakeKey? _bakedKey;
  _AmbientBakeKey? _failedBakeKey;
  int _lifecycleEpoch = 0;
  bool _tvSuppressNextCrossfade = false;
  final List<ui.Image> _pendingDisposeImages = <ui.Image>[];
  bool _disposeScheduled = false;

  bool get _isTvStaticBake => !kIsWeb && widget.preferStaticBake;

  bool get _canStaticBake =>
      !kIsWeb &&
      (!AmbientBackgroundWidget.hasSteadyMotion ||
          widget.lowPowerMode ||
          widget.preferStaticBake);

  void _scheduleImageDispose(ui.Image? image) {
    if (image == null) return;
    _pendingDisposeImages.add(image);
    if (_disposeScheduled) return;
    _disposeScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _disposeScheduled = false;
      _flushPendingDisposeImages();
    });
  }

  void _flushPendingDisposeImages() {
    if (_pendingDisposeImages.isEmpty) return;
    final batch = List<ui.Image>.of(_pendingDisposeImages);
    _pendingDisposeImages.clear();
    for (final img in batch) {
      img.dispose();
    }
  }

  void _clearBakedFrames() {
    _scheduleImageDispose(_bakedFrame);
    _scheduleImageDispose(_previousBakedFrame);
    _bakedFrame = null;
    _previousBakedFrame = null;
    _bakedMix = 1.0;
    _bakedKey = null;
    _failedBakeKey = null;
  }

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
        _shader = program.fragmentShader();
        _shaderReady = true;
        if (_isTvStaticBake) {
          _shaderIntro = 1.0;
          _textureMix = 1.0;
          _paletteLerp = 1.0;
          _currentPalette = _targetPalette;
          _textureWeight = _textureWeightTarget;
        }
      });
      _syncTransitionTimer();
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
      _removeTexture();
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
        if (!_disposed && generation == _artworkLoadGeneration) {
          _removeTexture();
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

    await _installTexture(processed, generation);
  }

  /// 新テクスチャを表示中の混合から連続に差し替える。
  Future<void> _installTexture(ui.Image processed, int generation) async {
    if (_isTvStaticBake) {
      if (!mounted) {
        processed.dispose();
        return;
      }
      setState(() {
        _previousTexture?.dispose();
        _previousTexture = null;
        _artworkTexture?.dispose();
        _artworkTexture = processed;
        _textureMix = 1.0;
        _textureWeight = AmbientBackgroundWidget.maxTextureWeight;
        _textureWeightTarget = AmbientBackgroundWidget.maxTextureWeight;
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
        _shaderIntro = 1.0;
        _tvSuppressNextCrossfade = false;
      });
      _syncTransitionTimer();
      return;
    }

    if (_textureWeight == 0 && _textureWeightTarget == 0) {
      // 表示されていない旧テクスチャを復活させず、空からフェードインする。
      _previousTexture?.dispose();
      _previousTexture = null;
      _artworkTexture?.dispose();
      _artworkTexture = null;
      _textureMix = 1.0;
    }
    final prev = _previousTexture;
    final curr = _artworkTexture;
    if (prev != null && curr != null && _textureMix > 0 && _textureMix < 1) {
      // 表示中の混合を焼き込んで前とし、設置時点の表示と一致させる。
      // 焼き込み中は遷移進行と前・現の dispose を凍結する。
      _bakePendingCount++;
      _syncTransitionTimer();
      ui.Image baked;
      try {
        baked = await _bakeBlend(prev, curr, _textureMix);
      } catch (_) {
        baked = curr.clone();
      } finally {
        _bakePendingCount--;
      }
      if (_disposed || generation != _artworkLoadGeneration) {
        baked.dispose();
        processed.dispose();
        _syncTransitionTimer();
        return;
      }
      if (!mounted) {
        baked.dispose();
        processed.dispose();
        return;
      }
      setState(() {
        _previousTexture?.dispose();
        _artworkTexture?.dispose();
        _previousTexture = baked;
        _artworkTexture = processed;
        _textureMix = 0.0;
        _textureWeightTarget = AmbientBackgroundWidget.maxTextureWeight;
      });
      _syncTransitionTimer();
      return;
    }

    if (!mounted) {
      processed.dispose();
      return;
    }
    setState(() {
      if (prev != null && curr != null && _textureMix <= 0) {
        curr.dispose();
        _artworkTexture = processed;
        _textureMix = 0.0;
      } else if (prev != null && curr != null) {
        prev.dispose();
        _previousTexture = curr;
        _artworkTexture = processed;
        _textureMix = 0.0;
      } else if (curr != null) {
        _previousTexture = curr;
        _artworkTexture = processed;
        _textureMix = 0.0;
      } else if (prev != null) {
        _artworkTexture = processed;
        _textureMix = 0.0;
      } else {
        _artworkTexture = processed;
        _textureMix = 1.0;
        _textureWeight = 0.0;
      }
      _textureWeightTarget = AmbientBackgroundWidget.maxTextureWeight;
    });
    _syncTransitionTimer();
  }

  /// テクスチャ削除は重みを 0 へ落としてから捨てる。繰り返しは冪等。
  void _removeTexture() {
    if (_isTvStaticBake) {
      if (_previousTexture == null &&
          _artworkTexture == null &&
          _textureWeight == 0 &&
          _textureWeightTarget == 0) {
        return;
      }
      void reset() {
        _previousTexture?.dispose();
        _previousTexture = null;
        _artworkTexture?.dispose();
        _artworkTexture = null;
        _textureMix = 1.0;
        _textureWeight = 0.0;
        _textureWeightTarget = 0.0;
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
        _tvSuppressNextCrossfade = false;
      }

      if (mounted) {
        setState(reset);
      } else {
        reset();
      }
      _syncTransitionTimer();
      return;
    }

    if (_previousTexture == null && _artworkTexture == null) return;
    if (_textureWeight == 0 && _bakePendingCount == 0) {
      if (mounted) {
        setState(() {
          _previousTexture?.dispose();
          _previousTexture = null;
          _artworkTexture?.dispose();
          _artworkTexture = null;
          _textureMix = 1.0;
          _textureWeightTarget = 0.0;
        });
      } else {
        _previousTexture?.dispose();
        _previousTexture = null;
        _artworkTexture?.dispose();
        _artworkTexture = null;
        _textureMix = 1.0;
        _textureWeightTarget = 0.0;
      }
      _syncTransitionTimer();
      return;
    }
    _textureWeightTarget = 0.0;
    _syncTransitionTimer();
  }

  Future<ui.Image> _bakeBlend(ui.Image prev, ui.Image curr, double mix) {
    const size = _artworkTexSize;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final dst = Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
    canvas.drawImageRect(
      prev,
      Rect.fromLTWH(0, 0, prev.width.toDouble(), prev.height.toDouble()),
      dst,
      Paint(),
    );
    canvas.drawImageRect(
      curr,
      Rect.fromLTWH(0, 0, curr.width.toDouble(), curr.height.toDouble()),
      dst,
      Paint()..color = Color.fromRGBO(255, 255, 255, mix.clamp(0.0, 1.0)),
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImage(size, size);
    } finally {
      picture.dispose();
    }
  }

  bool get _transitionActive => _isTvStaticBake
      ? (_bakedFrame != null && _bakedMix < 1.0)
      : (_paletteLerp < 1 ||
            (_shaderReady &&
                (_shaderIntro < 1 ||
                    _textureMix < 1 ||
                    _textureWeight != _textureWeightTarget)));

  void _syncTransitionTimer() {
    if (_transitionActive &&
        _appResumed &&
        widget.visible &&
        !_disposed &&
        _bakePendingCount == 0) {
      _transitionTimer ??= Timer.periodic(
        AmbientBackgroundWidget.transitionInterval,
        (_) => _advanceTransition(),
      );
    } else {
      _transitionTimer?.cancel();
      _transitionTimer = null;
    }
  }

  void _advanceTransition() {
    if (_disposed || !_appResumed || !widget.visible || _bakePendingCount > 0) {
      _syncTransitionTimer();
      return;
    }
    const dtSec = 33 / 1000.0;
    if (mounted) {
      setState(() {
        if (_isTvStaticBake) {
          _bakedMix = (_bakedMix + dtSec / 0.6).clamp(0.0, 1.0);
          if (_bakedMix >= 1.0 && _previousBakedFrame != null) {
            _scheduleImageDispose(_previousBakedFrame);
            _previousBakedFrame = null;
          }
          return;
        }
        if (_paletteLerp < 1) {
          _paletteLerp = (_paletteLerp + dtSec / 0.6).clamp(0.0, 1.0);
          _currentPalette = [
            for (var i = 0; i < 3; i++)
              Color.lerp(_fromPalette[i], _targetPalette[i], _paletteLerp)!,
          ];
        }
        // シェーダー到着前は配色だけを進め、到着後のフェードを残す。
        if (!_shaderReady) return;
        _shaderIntro = (_shaderIntro + dtSec / 0.6).clamp(0.0, 1.0);
        _textureMix = (_textureMix + dtSec / 0.6).clamp(0.0, 1.0);
        final weightStep =
            AmbientBackgroundWidget.maxTextureWeight * dtSec / 0.6;
        if (_textureWeight < _textureWeightTarget) {
          _textureWeight = (_textureWeight + weightStep).clamp(
            0.0,
            _textureWeightTarget,
          );
        } else if (_textureWeight > _textureWeightTarget) {
          _textureWeight = (_textureWeight - weightStep).clamp(
            _textureWeightTarget,
            AmbientBackgroundWidget.maxTextureWeight,
          );
        }
        if (_textureWeight == 0 && _textureWeightTarget == 0) {
          // 不可視の旧混合を残さない。mix の途中でも両方捨てて空にする。
          _previousTexture?.dispose();
          _previousTexture = null;
          _artworkTexture?.dispose();
          _artworkTexture = null;
          _textureMix = 1.0;
        } else if (_textureMix >= 1 && _textureWeight == _textureWeightTarget) {
          _previousTexture?.dispose();
          _previousTexture = null;
        }
      });
    }
    _syncTransitionTimer();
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
      AmbientBackgroundWidget.hasSteadyMotion &&
      _appResumed &&
      !widget.lowPowerMode &&
      !widget.paused;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasResumed = _appResumed;
    _appResumed = state == AppLifecycleState.resumed;
    if (!wasResumed && _appResumed && _canStaticBake && mounted) {
      setState(() {
        _lifecycleEpoch++;
      });
    }
    _syncTimer();
    _syncTransitionTimer();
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
    _accumulatedSec += step.inMicroseconds / 1000000.0;
    _timeNotifier.value = _accumulatedSec;
  }

  @override
  void didUpdateWidget(covariant AmbientBackgroundWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final paletteChanged = !_listColorEquals(oldWidget.palette, widget.palette);
    final artworkChanged = oldWidget.artworkProvider != widget.artworkProvider;
    if (paletteChanged) {
      _fromPalette = List<Color>.from(_currentPalette);
      _targetPalette = _normalizePalette(widget.palette);
      if (_isTvStaticBake) {
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
        if (!artworkChanged && (widget.lowPowerMode || widget.paused)) {
          _tvSuppressNextCrossfade = true;
        } else {
          _tvSuppressNextCrossfade = false;
        }
      } else if (widget.lowPowerMode || widget.paused) {
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
      } else {
        _paletteLerp = 0.0;
      }
    }

    if (artworkChanged) {
      _tvSuppressNextCrossfade = false;
      _resolveArtwork(widget.artworkProvider);
    }

    if (oldWidget.lowPowerMode != widget.lowPowerMode ||
        oldWidget.paused != widget.paused ||
        oldWidget.preferStaticBake != widget.preferStaticBake ||
        oldWidget.externalTickMs != widget.externalTickMs) {
      if (widget.lowPowerMode) {
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
        _timeNotifier.value = _accumulatedSec;
      }
      if (_isTvStaticBake && !oldWidget.preferStaticBake) {
        _previousTexture?.dispose();
        _previousTexture = null;
        _textureMix = 1.0;
        _paletteLerp = 1.0;
        _currentPalette = _targetPalette;
        _textureWeight = _textureWeightTarget;
        if (_shaderReady) _shaderIntro = 1.0;
      }
      _syncTimer();
    }
    if (!_canStaticBake ||
        (!widget.preferStaticBake && (_shouldAnimate || _transitionActive))) {
      _clearBakedFrames();
    }
    // 表示状態・配色・省電力の変化で遷移の要否が変わる（冪等）。
    _syncTransitionTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _artworkLoadGeneration++;
    _timer?.cancel();
    _transitionTimer?.cancel();
    _unsubscribeExternalTick();
    _clearArtworkStream();
    _dummyTexture?.dispose();
    _previousTexture?.dispose();
    _artworkTexture?.dispose();
    _bakedFrame?.dispose();
    _bakedFrame = null;
    _previousBakedFrame?.dispose();
    _previousBakedFrame = null;
    _flushPendingDisposeImages();
    _timeNotifier.dispose();
    super.dispose();
  }

  (int, int)? _computeBakeSize(Size viewport) {
    if (!viewport.width.isFinite ||
        !viewport.height.isFinite ||
        viewport.width < 1.0 ||
        viewport.height < 1.0) {
      return null;
    }
    const maxLong = 256;
    if (viewport.width >= viewport.height) {
      final rawShort = (maxLong * viewport.height / viewport.width).round();
      final quantized = ((rawShort + 4) ~/ 8) * 8;
      return (maxLong, quantized.clamp(64, maxLong));
    }
    final rawShort = (maxLong * viewport.width / viewport.height).round();
    final quantized = ((rawShort + 4) ~/ 8) * 8;
    return (quantized.clamp(64, maxLong), maxLong);
  }

  ui.Image _bakeShaderToImage({
    required ui.FragmentShader shader,
    required ui.Image dummy,
    required int width,
    required int height,
  }) {
    if (AmbientBackgroundWidget.debugForceStaticBakeFailure) {
      throw StateError('Simulated static bake failure');
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final size = Size(width.toDouble(), height.toDouble());
    final painter = AmbientShaderPainter(
      shader: shader,
      timeNotifier: _timeNotifier,
      palette: List<Color>.of(_currentPalette),
      dummyTexture: dummy,
      previousTexture: null,
      artworkTexture: _artworkTexture,
      textureMix: 1.0,
      textureWeight: _textureWeight,
      introAlpha: 1.0,
      lowPowerMode: widget.lowPowerMode,
    );
    painter.paint(canvas, size);
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(width, height);
    } finally {
      picture.dispose();
    }
  }

  ui.Image _compositeVisibleTvFrame({
    required ui.Image? previous,
    required ui.Image current,
    required double mix,
    required List<Color> fallbackPalette,
    required int width,
    required int height,
  }) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final dst = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    if (previous != null) {
      canvas.drawImageRect(
        previous,
        Rect.fromLTWH(
          0,
          0,
          previous.width.toDouble(),
          previous.height.toDouble(),
        ),
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
    } else {
      canvas.drawRect(dst, Paint()..color = const Color(0xFF0A0A0F));
      canvas.drawRect(
        dst,
        Paint()..shader = _fallbackGradient(fallbackPalette).createShader(dst),
      );
    }
    final clampedMix = mix.clamp(0.0, 1.0);
    if (clampedMix > 0.0) {
      canvas.drawImageRect(
        current,
        Rect.fromLTWH(
          0,
          0,
          current.width.toDouble(),
          current.height.toDouble(),
        ),
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, clampedMix),
      );
    }
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(width, height);
    } finally {
      picture.dispose();
    }
  }

  void _syncStaticBake({
    required ui.FragmentShader shader,
    required ui.Image dummy,
    required Size viewport,
  }) {
    if (!_canStaticBake ||
        (!widget.preferStaticBake && (_shouldAnimate || _transitionActive))) {
      _clearBakedFrames();
      return;
    }
    if (!_shaderReady || !widget.visible || !_appResumed) {
      return;
    }
    final bakeSize = _computeBakeSize(viewport);
    if (bakeSize == null) return;

    final contentKey = _AmbientContentKey(
      artworkTexture: _artworkTexture,
      textureWeight: _textureWeight,
      c0: _currentPalette[0],
      c1: _currentPalette[1],
      c2: _currentPalette[2],
      lowPowerMode: widget.lowPowerMode,
      timeSec: _timeNotifier.value,
    );
    final surfaceKey = _AmbientSurfaceKey(
      bakeWidth: bakeSize.$1,
      bakeHeight: bakeSize.$2,
      lifecycleEpoch: _lifecycleEpoch,
    );
    final desiredKey = _AmbientBakeKey(
      content: contentKey,
      surface: surfaceKey,
    );
    if (_bakedKey == desiredKey || _failedBakeKey == desiredKey) {
      return;
    }

    final ui.Image baked;
    try {
      baked = _bakeShaderToImage(
        shader: shader,
        dummy: dummy,
        width: bakeSize.$1,
        height: bakeSize.$2,
      );
    } catch (_) {
      _failedBakeKey = desiredKey;
      return;
    }
    _failedBakeKey = null;

    if (!_isTvStaticBake) {
      _scheduleImageDispose(_bakedFrame);
      _scheduleImageDispose(_previousBakedFrame);
      _previousBakedFrame = null;
      _bakedFrame = baked;
      _bakedMix = 1.0;
      _bakedKey = desiredKey;
      return;
    }

    final previousKey = _bakedKey;
    final isSurfaceInvalidation =
        previousKey != null && previousKey.surface != surfaceKey;
    if (isSurfaceInvalidation || _tvSuppressNextCrossfade) {
      _scheduleImageDispose(_bakedFrame);
      _scheduleImageDispose(_previousBakedFrame);
      _previousBakedFrame = null;
      _bakedFrame = baked;
      _bakedMix = 1.0;
      _bakedKey = desiredKey;
      _tvSuppressNextCrossfade = false;
      _syncTransitionTimer();
      return;
    }

    final existing = _bakedFrame;
    if (existing == null) {
      _scheduleImageDispose(_previousBakedFrame);
      _previousBakedFrame = null;
      _bakedFrame = baked;
      _bakedMix = 0.0;
      _bakedKey = desiredKey;
      _tvSuppressNextCrossfade = false;
      _syncTransitionTimer();
      return;
    }

    if (_bakedMix < 1.0) {
      ui.Image? composite;
      try {
        composite = _compositeVisibleTvFrame(
          previous: _previousBakedFrame,
          current: existing,
          mix: _bakedMix,
          fallbackPalette: previousKey != null
              ? [
                  previousKey.content.c0,
                  previousKey.content.c1,
                  previousKey.content.c2,
                ]
              : _currentPalette,
          width: bakeSize.$1,
          height: bakeSize.$2,
        );
      } catch (_) {
        composite = null;
      }
      if (composite != null) {
        _scheduleImageDispose(_previousBakedFrame);
        _scheduleImageDispose(existing);
        _previousBakedFrame = composite;
      } else {
        _scheduleImageDispose(_previousBakedFrame);
        _previousBakedFrame = existing;
      }
      _bakedFrame = baked;
      _bakedMix = 0.0;
      _bakedKey = desiredKey;
      _tvSuppressNextCrossfade = false;
      _syncTransitionTimer();
      return;
    }

    _scheduleImageDispose(_previousBakedFrame);
    _previousBakedFrame = existing;
    _bakedFrame = baked;
    _bakedMix = 0.0;
    _bakedKey = desiredKey;
    _tvSuppressNextCrossfade = false;
    _syncTransitionTimer();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    final dummy = _dummyTexture;
    if (shader == null || dummy == null) {
      return _buildFallback();
    }

    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          _syncStaticBake(
            shader: shader,
            dummy: dummy,
            viewport: constraints.biggest,
          );
          final showFallback = _isTvStaticBake
              ? (_bakedFrame == null ||
                    (_previousBakedFrame == null && _bakedMix < 1.0))
              : _shaderIntro < 1;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (showFallback) Positioned.fill(child: _buildFallback()),
              Positioned.fill(
                child: CustomPaint(
                  painter: AmbientShaderPainter(
                    shader: shader,
                    timeNotifier: _timeNotifier,
                    palette: List<Color>.of(_currentPalette),
                    dummyTexture: dummy,
                    previousTexture: _previousTexture,
                    artworkTexture: _artworkTexture,
                    textureMix: _textureMix,
                    textureWeight: _textureWeight,
                    introAlpha: _shaderIntro,
                    lowPowerMode: widget.lowPowerMode,
                    bakedFrame: _bakedFrame,
                    previousBakedFrame: _previousBakedFrame,
                    bakedMix: _bakedMix,
                    preferStaticBake: _isTvStaticBake,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  LinearGradient _fallbackGradient(List<Color> palette) {
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        palette[0].withValues(alpha: 0.72),
        palette[1].withValues(alpha: 0.56),
        const Color(0xFF0A0A0F),
      ],
    );
  }

  Widget _buildFallback() {
    return DecoratedBox(
      decoration: BoxDecoration(gradient: _fallbackGradient(_currentPalette)),
      child: const SizedBox.expand(),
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

class _AmbientContentKey {
  const _AmbientContentKey({
    required this.artworkTexture,
    required this.textureWeight,
    required this.c0,
    required this.c1,
    required this.c2,
    required this.lowPowerMode,
    required this.timeSec,
  });

  final ui.Image? artworkTexture;
  final double textureWeight;
  final Color c0;
  final Color c1;
  final Color c2;
  final bool lowPowerMode;
  final double timeSec;

  @override
  bool operator ==(Object other) {
    return other is _AmbientContentKey &&
        identical(other.artworkTexture, artworkTexture) &&
        other.textureWeight == textureWeight &&
        other.c0 == c0 &&
        other.c1 == c1 &&
        other.c2 == c2 &&
        other.lowPowerMode == lowPowerMode &&
        other.timeSec == timeSec;
  }

  @override
  int get hashCode => Object.hash(
    identityHashCode(artworkTexture),
    textureWeight,
    c0,
    c1,
    c2,
    lowPowerMode,
    timeSec,
  );
}

class _AmbientSurfaceKey {
  const _AmbientSurfaceKey({
    required this.bakeWidth,
    required this.bakeHeight,
    required this.lifecycleEpoch,
  });

  final int bakeWidth;
  final int bakeHeight;
  final int lifecycleEpoch;

  @override
  bool operator ==(Object other) {
    return other is _AmbientSurfaceKey &&
        other.bakeWidth == bakeWidth &&
        other.bakeHeight == bakeHeight &&
        other.lifecycleEpoch == lifecycleEpoch;
  }

  @override
  int get hashCode => Object.hash(bakeWidth, bakeHeight, lifecycleEpoch);
}

class _AmbientBakeKey {
  const _AmbientBakeKey({required this.content, required this.surface});

  final _AmbientContentKey content;
  final _AmbientSurfaceKey surface;

  @override
  bool operator ==(Object other) {
    return other is _AmbientBakeKey &&
        other.content == content &&
        other.surface == surface;
  }

  @override
  int get hashCode => Object.hash(content, surface);
}

/// アンビエント背景シェーダーの painter。遷移状態をテストから観測できるよう公開する。
@visibleForTesting
class AmbientShaderPainter extends CustomPainter {
  AmbientShaderPainter({
    required this.shader,
    required this.timeNotifier,
    required this.palette,
    required this.dummyTexture,
    required this.previousTexture,
    required this.artworkTexture,
    required this.textureMix,
    required this.textureWeight,
    required this.introAlpha,
    required this.lowPowerMode,
    this.bakedFrame,
    this.previousBakedFrame,
    this.bakedMix = 1.0,
    this.preferStaticBake = false,
  }) : super(repaint: timeNotifier);

  /// State が保持するシェーダー。ここでは作らず、dispose もしない。
  final ui.FragmentShader shader;
  final ValueNotifier<double> timeNotifier;
  final List<Color> palette;
  final ui.Image dummyTexture;
  final ui.Image? previousTexture;
  final ui.Image? artworkTexture;

  /// 0 = 前テクスチャのみ、1 = 現テクスチャのみ。
  final double textureMix;

  /// テクスチャ混合重み（0〜[AmbientBackgroundWidget.maxTextureWeight]）。
  final double textureWeight;

  /// シェーダー初回ロード時のフェードイン不透明度。
  final double introAlpha;
  final bool lowPowerMode;

  /// Low-resolution baked snapshot used on static platforms and Google TV.
  final ui.Image? bakedFrame;

  /// Previous baked snapshot during Google TV crossfade transitions.
  final ui.Image? previousBakedFrame;

  /// Crossfade progress between [previousBakedFrame] and [bakedFrame] (0..1).
  final double bakedMix;

  /// When true, never executes the full-resolution live fragment shader.
  final bool preferStaticBake;

  static void _drawBakedImage(
    Canvas canvas,
    ui.Image image,
    Size size, {
    double alpha = 1.0,
  }) {
    final clamped = alpha.clamp(0.0, 1.0);
    if (clamped <= 0.0) return;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (clamped < 1.0) {
      paint.color = Color.fromRGBO(255, 255, 255, clamped);
    }
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      paint,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (preferStaticBake) {
      final curr = bakedFrame;
      final prev = previousBakedFrame;
      if (curr == null && prev == null) {
        return;
      }
      if (prev != null && bakedMix < 1.0) {
        _drawBakedImage(canvas, prev, size);
      }
      if (curr != null) {
        _drawBakedImage(
          canvas,
          curr,
          size,
          alpha: bakedMix < 1.0 ? bakedMix : 1.0,
        );
      }
      return;
    }

    final staticImage = bakedFrame;
    if (staticImage != null) {
      _drawBakedImage(canvas, staticImage, size);
      return;
    }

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
    shader.setFloat(13, textureMix);
    shader.setFloat(14, textureWeight);
    shader.setFloat(15, introAlpha);

    shader.setImageSampler(0, artworkTexture ?? dummyTexture);
    shader.setImageSampler(1, previousTexture ?? dummyTexture);

    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant AmbientShaderPainter oldDelegate) {
    // 一時停止中にパレットだけ変わった場合も再描画する
    // （timeNotifier が進まないため shouldRepaint で拾う必要がある）。
    return oldDelegate.shader != shader ||
        oldDelegate.previousTexture != previousTexture ||
        oldDelegate.artworkTexture != artworkTexture ||
        oldDelegate.textureMix != textureMix ||
        oldDelegate.textureWeight != textureWeight ||
        oldDelegate.introAlpha != introAlpha ||
        oldDelegate.lowPowerMode != lowPowerMode ||
        !identical(oldDelegate.bakedFrame, bakedFrame) ||
        !identical(oldDelegate.previousBakedFrame, previousBakedFrame) ||
        oldDelegate.bakedMix != bakedMix ||
        oldDelegate.preferStaticBake != preferStaticBake ||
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
