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
}) {
  return MaterialApp(
    home: AmbientBackgroundWidget(
      palette: const [Colors.red, Colors.blue, Colors.green],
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

void main() {
  tearDown(() {
    AmbientBackgroundWidget.debugFrameIntervalOverride = null;
  });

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

  test('A7: Web の定常間隔だけを間引きネイティブは従来どおり', () {
    expect(
      AmbientBackgroundWidget.frameIntervalFor(isWeb: true),
      const Duration(milliseconds: 100),
    );
    expect(
      AmbientBackgroundWidget.frameIntervalFor(isWeb: false),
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

  testWidgets('A7: Web 間引き設定でも遷移は 33ms 刻みで進む', (tester) async {
    AmbientBackgroundWidget.debugFrameIntervalOverride = const Duration(
      milliseconds: 100,
    );
    final a = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('a', a)));
    await _deliver(tester, a);
    await _settle(tester);
    final b = Completer<ImageInfo>();
    await tester.pumpWidget(_app(artwork: _ArtworkProvider('b', b)));
    await _deliver(tester, b);
    await tester.pump(const Duration(milliseconds: 33));
    expect(_painter(tester).textureMix, greaterThan(0.0));
    await _settle(tester);
  });
}
