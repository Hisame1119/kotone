import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/ambient_background.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';

class _ArtworkProvider extends ImageProvider<_ArtworkProvider> {
  _ArtworkProvider(this.id, this.completer);

  final String id;
  final Completer<ImageInfo> completer;

  @override
  Future<_ArtworkProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_ArtworkProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _ArtworkProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(completer.future);

  @override
  bool operator ==(Object other) => other is _ArtworkProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

Widget _app({
  ImageProvider? artwork,
  bool paused = true,
  bool lowPower = false,
  bool visible = true,
  List<Color> palette = const [Colors.red, Colors.blue, Colors.green],
}) {
  return MaterialApp(
    home: AmbientBackgroundWidget(
      palette: palette,
      artworkProvider: artwork,
      paused: paused,
      lowPowerMode: lowPower,
      visible: visible,
    ),
  );
}

AmbientShaderPainter _painter(WidgetTester tester) {
  return tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((w) => w.painter)
      .whereType<AmbientShaderPainter>()
      .single;
}

Future<void> _deliver(
  WidgetTester tester,
  Completer<ImageInfo> completer,
) async {
  final image = await tester.runAsync(
    () => createTestImage(width: 8, height: 8),
  );
  completer.complete(ImageInfo(image: image!.clone()));
  image.dispose();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 33));
  }
}

Future<int> _countFrames(WidgetTester tester, int steps) async {
  var frames = 0;
  SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 16, microseconds: 700));
  }
  return frames;
}

/// アートワークなしでシェーダーの読み込みだけを待つ。
Future<void> _loadShader(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump();
}

Matcher _sameColors(List<Color> colors) =>
    orderedEquals([for (final c in colors) isSameColorAs(c)]);

/// 静止させる端末と、動かす端末。
const _phoneAndPc = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.windows,
});

void main() {
  testWidgets('A1: 旧→新テクスチャをクロスフェードし完了後に前を外す', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('a', a)));
    await _deliver(tester, a);
    await _settle(tester);
    expect(
      _painter(tester).textureWeight,
      AmbientBackgroundWidget.maxTextureWeight,
    );
    expect(_painter(tester).previousTexture, isNull);
    final firstTexture = _painter(tester).artworkTexture;
    expect(firstTexture, isNotNull);

    final b = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('b', b)));
    await _deliver(tester, b);
    var painter = _painter(tester);
    expect(painter.previousTexture, same(firstTexture));
    expect(painter.artworkTexture, isNotNull);
    expect(painter.textureMix, 0.0);
    expect(painter.textureWeight, AmbientBackgroundWidget.maxTextureWeight);

    var lastMix = 0.0;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 33));
      painter = _painter(tester);
      expect(painter.textureMix, greaterThan(lastMix));
      expect(painter.textureMix, lessThan(1.0));
      lastMix = painter.textureMix;
    }
    await _settle(tester);
    painter = _painter(tester);
    expect(painter.textureMix, 1.0);
    expect(painter.previousTexture, isNull);
    expect(firstTexture!.debugDisposed, isTrue);
  });

  testWidgets('A2: 初回フェードイン・削除フェードアウト・シェーダー到着フェード', (tester) async {
    await tester.pumpWidget(_app());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await _settle(tester);
    expect(_painter(tester).introAlpha, 1.0);
    expect(find.byType(DecoratedBox), findsNothing);

    final a = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('a', a)));
    await _deliver(tester, a);
    expect(_painter(tester).textureWeight, 0.0);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    final midWeight = _painter(tester).textureWeight;
    expect(midWeight, greaterThan(0.0));
    expect(midWeight, lessThan(AmbientBackgroundWidget.maxTextureWeight));
    await _settle(tester);
    expect(
      _painter(tester).textureWeight,
      AmbientBackgroundWidget.maxTextureWeight,
    );

    await tester.pumpWidget(_app());
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    final fadingWeight = _painter(tester).textureWeight;
    expect(fadingWeight, greaterThan(0.0));
    expect(fadingWeight, lessThan(AmbientBackgroundWidget.maxTextureWeight));
    expect(_painter(tester).artworkTexture, isNotNull);
    await _settle(tester);
    expect(_painter(tester).textureWeight, 0.0);
    expect(_painter(tester).artworkTexture, isNull);
    expect(_painter(tester).previousTexture, isNull);
  });

  testWidgets('A3: paused/省電力でも遷移が進んで止まり、完了後はフレーム0', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(
      _app(artwork: _ArtworkProvider('a', a), lowPower: true),
    );
    await _deliver(tester, a);
    await _settle(tester);
    expect(
      _painter(tester).textureWeight,
      AmbientBackgroundWidget.maxTextureWeight,
    );
    expect(await _countFrames(tester, 60), 0);
  });

  testWidgets('A3: 背面では遷移が止まり前面復帰で完了する', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('a', a)));
    await _deliver(tester, a);
    await _settle(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final b = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('b', b)));
    await _deliver(tester, b);
    final frozenMix = _painter(tester).textureMix;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    expect(_painter(tester).textureMix, frozenMix);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(_painter(tester).textureMix, 1.0);
    expect(_painter(tester).previousTexture, isNull);
  });

  testWidgets('A3: 非表示中は遷移が進まずフレーム0、表示で再開する', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(
      _app(artwork: _ArtworkProvider('a', a), visible: false),
    );
    await _deliver(tester, a);
    // シェーダー到着フェードもテクスチャフェードインも非表示中は進まない。
    expect(await _countFrames(tester, 60), 0);
    expect(_painter(tester).introAlpha, 0.0);
    expect(_painter(tester).textureWeight, 0.0);

    await tester.pumpWidget(
      _app(artwork: _ArtworkProvider('a', a), visible: true),
    );
    await _settle(tester);
    expect(_painter(tester).introAlpha, 1.0);
    expect(
      _painter(tester).textureWeight,
      AmbientBackgroundWidget.maxTextureWeight,
    );
  });

  testWidgets('A4: 遷移中の連続切替と削除で最新が残り不要分が捨てられる', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('a', a)));
    await _deliver(tester, a);
    await _settle(tester);

    final b = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('b', b)));
    await _deliver(tester, b);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    expect(_painter(tester).textureMix, inInclusiveRange(0.01, 0.99));

    final c = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('c', c)));
    await _deliver(tester, c);
    expect(_painter(tester).previousTexture, isNotNull);
    expect(_painter(tester).artworkTexture, isNotNull);
    final latest = _painter(tester).artworkTexture;
    await _settle(tester);
    expect(_painter(tester).artworkTexture, same(latest));
    expect(_painter(tester).previousTexture, isNull);

    // 削除中の新到着（mix=1 で weight だけ移動中を含む）と繰り返し削除。
    await tester.pumpWidget(_app());
    await tester.pumpWidget(_app());
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    final d = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('d', d)));
    await _deliver(tester, d);
    await _settle(tester);
    expect(
      _painter(tester).textureWeight,
      AmbientBackgroundWidget.maxTextureWeight,
    );
    expect(_painter(tester).previousTexture, isNull);
  });

  test('A7: 背景の定常間隔は約 30Hz、歌詞の位置同期は Web だけ間引く', () {
    expect(
      AmbientBackgroundWidget.frameInterval,
      const Duration(milliseconds: 33),
    );
    Duration lyrics({required bool isWeb, bool lowPower = false}) =>
        PositionSyncPolicy.intervalFor(
          lyricsVisible: true,
          fullPlayerVisible: true,
          lowPowerMode: lowPower,
          isWeb: isWeb,
        );
    expect(lyrics(isWeb: true), const Duration(milliseconds: 33));
    expect(lyrics(isWeb: false), const Duration(milliseconds: 16));
    expect(
      lyrics(isWeb: true, lowPower: true),
      const Duration(milliseconds: 33),
    );
    expect(
      lyrics(isWeb: false, lowPower: true),
      const Duration(milliseconds: 33),
    );
  });

  testWidgets('A4: フェードイン中削除で weight 0 後に旧混合が復活しない', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('a', a)));
    await _deliver(tester, a);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    final textureA = _painter(tester).artworkTexture;
    expect(_painter(tester).textureWeight, greaterThan(0.0));
    expect(
      _painter(tester).textureWeight,
      lessThan(AmbientBackgroundWidget.maxTextureWeight),
    );

    final b = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('b', b)));
    await _deliver(tester, b);
    final textureB = _painter(tester).artworkTexture;
    expect(_painter(tester).previousTexture, same(textureA));
    expect(_painter(tester).textureMix, 0.0);

    // 混合の途中で削除し、weight が 0 に達するまで進める（mix は 1 未満）。
    await tester.pumpWidget(_app());
    for (var i = 0; i < 10 && _painter(tester).textureWeight > 0; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    expect(_painter(tester).textureWeight, 0.0);
    expect(_painter(tester).previousTexture, isNull);
    expect(_painter(tester).artworkTexture, isNull);
    expect(_painter(tester).textureMix, 1.0);
    expect(textureA!.debugDisposed, isTrue);
    expect(textureB!.debugDisposed, isTrue);

    // 新到着は空からフェードインし、旧混合を前テクスチャにしない。
    final c = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('c', c)));
    await _deliver(tester, c);
    expect(_painter(tester).previousTexture, isNull);
    expect(_painter(tester).textureMix, 1.0);
    expect(_painter(tester).textureWeight, 0.0);
    await _settle(tester);
    expect(
      _painter(tester).textureWeight,
      AmbientBackgroundWidget.maxTextureWeight,
    );
  });

  testWidgets('A7: 定常の動きの有無によらず遷移は 33ms 刻みで進み、完了で止まる', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(
      _app(artwork: _ArtworkProvider('a', a), paused: false),
    );
    await _deliver(tester, a);
    await _settle(tester);
    final b = Completer<ImageInfo>();
    await tester.pumpWidget(
      _app(artwork: _ArtworkProvider('b', b), paused: false),
    );
    await _deliver(tester, b);
    await tester.pump(const Duration(milliseconds: 33));
    expect(_painter(tester).textureMix, inExclusiveRange(0.0, 1.0));
    await _settle(tester);
    expect(_painter(tester).textureMix, 1.0);
    expect(_painter(tester).previousTexture, isNull);
    final frames = await _countFrames(tester, 60);
    if (AmbientBackgroundWidget.hasSteadyMotion) {
      expect(frames, greaterThan(20));
    } else {
      expect(frames, 0);
    }
  }, variant: _phoneAndPc);

  testWidgets('#388: 配色の変更も約 0.6 秒で連続に遷移し、完了で止まる', (tester) async {
    const next = [Colors.yellow, Colors.pink, Colors.cyan];
    await tester.pumpWidget(_app(paused: false));
    await _loadShader(tester);
    await _settle(tester);
    final from = _painter(tester).palette.first;

    await tester.pumpWidget(_app(paused: false, palette: next));
    expect(_painter(tester).palette.first, from);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    final mid = _painter(tester).palette.first;
    expect(mid, isNot(from));
    expect(mid, isNot(next.first));
    await _settle(tester);
    expect(_painter(tester).palette, _sameColors(next));
    if (!AmbientBackgroundWidget.hasSteadyMotion) {
      expect(await _countFrames(tester, 60), 0);
    }
  }, variant: _phoneAndPc);

  testWidgets('#388: 一時停止・省電力では配色を即時に反映し遷移を動かさない', (tester) async {
    const next = [Colors.yellow, Colors.pink, Colors.cyan];
    await tester.pumpWidget(_app());
    await _loadShader(tester);
    await _settle(tester);
    await tester.pumpWidget(_app(palette: next));
    expect(_painter(tester).palette, _sameColors(next));
    expect(await _countFrames(tester, 60), 0);

    // 遷移の途中で省電力へ切り替えても、その場で完了して止まる。
    await tester.pumpWidget(_app(paused: false));
    await tester.pump(const Duration(milliseconds: 33));
    await tester.pumpWidget(_app(paused: false, lowPower: true));
    expect(
      _painter(tester).palette,
      _sameColors(const [Colors.red, Colors.blue, Colors.green]),
    );
    expect(await _countFrames(tester, 60), 0);
  });

  testWidgets('#388: シェーダーは 1 個を使い回す', (tester) async {
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(
      _app(artwork: _ArtworkProvider('a', a), paused: false),
    );
    await _deliver(tester, a);
    final shader = _painter(tester).shader;
    await _settle(tester);
    expect(_painter(tester).shader, same(shader));

    // 曲の切替・一時停止・省電力・非表示のあとも作り直さず、破棄もしない。
    final b = Completer<ImageInfo>();
    final artB = _ArtworkProvider('b', b);
    await tester.pumpWidget(_app(artwork: artB, paused: false));
    await _deliver(tester, b);
    await _settle(tester);
    await tester.pumpWidget(_app(artwork: artB, lowPower: true));
    await tester.pumpWidget(_app(artwork: artB, visible: false));
    await tester.pumpWidget(_app(artwork: artB, paused: false));
    await _settle(tester);
    expect(_painter(tester).shader, same(shader));
    expect(shader.debugDisposed, isFalse);
  }, variant: _phoneAndPc);

  testWidgets('A1: 静止端末の確定後は実画面比で焼き込み、比率変化で再焼き込み＆旧破棄する', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final a = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('a', a)));
    await _deliver(tester, a);
    await _settle(tester);

    final firstBaked = _painter(tester).bakedFrame;
    expect(firstBaked, isNotNull);
    expect(firstBaked!.width, 256);
    expect(firstBaked.height, 144);
    expect(await _countFrames(tester, 60), 0);

    // 4:3 タブレット相当へリサイズすると実画面比（256x192）で再焼き込みされ旧画像は破棄される。
    tester.view.physicalSize = const Size(800, 600);
    await tester.pump();
    await tester.pump();
    final tabletBaked = _painter(tester).bakedFrame;
    expect(tabletBaked, isNotNull);
    expect(tabletBaked, isNot(same(firstBaked)));
    expect(tabletBaked!.width, 256);
    expect(tabletBaked.height, 192);
    expect(firstBaked.debugDisposed, isTrue);

    // 縦長スマホ（390x844）では長辺 256 の縦比率（120x256）になる。
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    await tester.pump();
    final phoneBaked = _painter(tester).bakedFrame;
    expect(phoneBaked, isNotNull);
    expect(phoneBaked!.width, 120);
    expect(phoneBaked.height, 256);
    expect(tabletBaked.debugDisposed, isTrue);
  });

  testWidgets('A1: 一時停止中の配色即時変更で焼き込み画像が更新され旧画像が破棄される', (tester) async {
    await tester.pumpWidget(_app(paused: true));
    await _loadShader(tester);
    await _settle(tester);

    final before = _painter(tester).bakedFrame;
    expect(before, isNotNull);

    await tester.pumpWidget(
      _app(
        paused: true,
        palette: const [Colors.yellow, Colors.pink, Colors.cyan],
      ),
    );
    await tester.pump();
    final after = _painter(tester).bakedFrame;
    expect(after, isNotNull);
    expect(after, isNot(same(before)));
    expect(before!.debugDisposed, isTrue);
    expect(await _countFrames(tester, 60), 0);
  });

  testWidgets('A1: PC は一時停止（非省電力）で焼き込みせず、省電力解除で再生中・一時停止中とも焼き込みを即時破棄する', (
    tester,
  ) async {
    // PC 一時停止（lowPower: false）では現行ライブシェーダー経路を維持する。
    await tester.pumpWidget(_app(paused: true, lowPower: false));
    await _loadShader(tester);
    await _settle(tester);
    expect(_painter(tester).bakedFrame, isNull);

    // PC 一時停止＋省電力 ON で焼き込み生成 → 省電力 OFF で即座に破棄される。
    await tester.pumpWidget(_app(paused: true, lowPower: true));
    await tester.pump();
    final pausedBaked = _painter(tester).bakedFrame;
    expect(pausedBaked, isNotNull);

    await tester.pumpWidget(_app(paused: true, lowPower: false));
    await tester.pump();
    expect(_painter(tester).bakedFrame, isNull);
    expect(pausedBaked!.debugDisposed, isTrue);

    // PC 再生中＋省電力 ON で焼き込み生成 → 省電力 OFF で破棄し 30Hz 動的更新へ復帰する。
    await tester.pumpWidget(_app(paused: false, lowPower: true));
    await tester.pump();
    final playingBaked = _painter(tester).bakedFrame;
    expect(playingBaked, isNotNull);

    await tester.pumpWidget(_app(paused: false, lowPower: false));
    await tester.pump();
    expect(_painter(tester).bakedFrame, isNull);
    expect(playingBaked!.debugDisposed, isTrue);
    expect(await _countFrames(tester, 60), greaterThan(20));
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets(
    'A1: shouldRepaint は bakedFrame / previousBakedFrame / bakedMix / preferStaticBake の変化を検知する',
    (tester) async {
      await tester.pumpWidget(_app());
      await _loadShader(tester);
      await _settle(tester);
      final base = _painter(tester);
      final imgA = await tester.runAsync(
        () => createTestImage(width: 8, height: 8),
      );
      final imgB = await tester.runAsync(
        () => createTestImage(width: 8, height: 8),
      );
      addTearDown(() {
        imgA?.dispose();
        imgB?.dispose();
      });

      AmbientShaderPainter make({
        dynamic baked,
        dynamic prevBaked,
        double bakedMix = 1.0,
        bool preferStaticBake = false,
      }) {
        return AmbientShaderPainter(
          shader: base.shader,
          timeNotifier: base.timeNotifier,
          palette: base.palette,
          dummyTexture: base.dummyTexture,
          previousTexture: base.previousTexture,
          artworkTexture: base.artworkTexture,
          textureMix: base.textureMix,
          textureWeight: base.textureWeight,
          introAlpha: base.introAlpha,
          lowPowerMode: base.lowPowerMode,
          bakedFrame: baked,
          previousBakedFrame: prevBaked,
          bakedMix: bakedMix,
          preferStaticBake: preferStaticBake,
        );
      }

      final p0 = make(baked: imgA);
      expect(make(baked: imgA).shouldRepaint(p0), isFalse);
      expect(make(baked: imgB).shouldRepaint(p0), isTrue);
      expect(make(baked: imgA, prevBaked: imgB).shouldRepaint(p0), isTrue);
      expect(make(baked: imgA, bakedMix: 0.5).shouldRepaint(p0), isTrue);
      expect(
        make(baked: imgA, preferStaticBake: true).shouldRepaint(p0),
        isTrue,
      );
    },
  );
}
