import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/ui_glass.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/ambient_background.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/auto_scroll_text.dart';

/// 16.7ms 刻みで [steps] 回進め、その間に描画されたフレーム数を数える。
Future<int> _countFrames(WidgetTester tester, int steps) async {
  var frames = 0;
  void callback(Duration _) => frames++;
  SchedulerBinding.instance.addPersistentFrameCallback(callback);
  // addPersistentFrameCallback には解除 API が無いため、このテストファイル内
  // では数えた後に増分だけを見る（frames はローカルに閉じる）。
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 16, microseconds: 700));
  }
  return frames;
}

void main() {
  group('アンビエント背景の間引き', () {
    testWidgets('再生中でも約 30Hz までに抑える', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AmbientBackgroundWidget(
            palette: [Colors.red, Colors.blue, Colors.green],
          ),
        ),
      );
      await tester.pump();
      // 2 秒ぶん（120 ステップ）で目標 60 フレーム以下（対策前は 120）。
      final frames = await _countFrames(tester, 120);
      expect(frames, lessThanOrEqualTo(65));
      expect(frames, greaterThan(30));
    });

    testWidgets('一時停止中はフレーム描画が発生しない', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AmbientBackgroundWidget(
            palette: [Colors.red, Colors.blue, Colors.green],
            paused: true,
          ),
        ),
      );
      await tester.pump();
      final frames = await _countFrames(tester, 120);
      expect(frames, 0);
    });

    testWidgets('省電力時はフレーム描画が発生しない', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AmbientBackgroundWidget(
            palette: [Colors.red, Colors.blue, Colors.green],
            lowPowerMode: true,
          ),
        ),
      );
      await tester.pump();
      final frames = await _countFrames(tester, 120);
      expect(frames, 0);
    });

    testWidgets('一時停止から再生へ戻ると更新が再開する', (tester) async {
      Widget app({required bool paused}) => MaterialApp(
        home: AmbientBackgroundWidget(
          palette: const [Colors.red, Colors.blue, Colors.green],
          paused: paused,
        ),
      );
      await tester.pumpWidget(app(paused: true));
      await tester.pump();
      expect(await _countFrames(tester, 30), 0);
      await tester.pumpWidget(app(paused: false));
      await tester.pump();
      expect(await _countFrames(tester, 60), greaterThan(10));
    });

    testWidgets('バックグラウンドでは止まり、前面に戻ると再開する', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AmbientBackgroundWidget(
            palette: [Colors.red, Colors.blue, Colors.green],
          ),
        ),
      );
      await tester.pump();
      expect(await _countFrames(tester, 30), greaterThan(5));

      // Timer はバックグラウンドでも発火するため、ライフサイクルで止める。
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(await _countFrames(tester, 60), 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(await _countFrames(tester, 60), greaterThan(10));
    });
  });

  group('ガラスの BackdropFilter', () {
    testWidgets('Liquid Glass でも sigma は上限以下', (tester) async {
      AppGlass.debugOverrideLiquidGlass = true;
      addTearDown(() => AppGlass.debugOverrideLiquidGlass = null);
      await tester.pumpWidget(
        const MaterialApp(
          home: FrostedGlassSurface(
            borderRadius: BorderRadius.all(Radius.circular(20)),
            blurSigma: 26,
            child: SizedBox(width: 100, height: 100),
          ),
        ),
      );
      final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
      expect(
        filter.filter.toString(),
        contains('ImageFilter.blur(${FrostedGlassSurface.maxBlurSigma}'),
      );
    });

    testWidgets('省電力時は BackdropFilter を作らない', (tester) async {
      AppGlass.debugOverrideLiquidGlass = true;
      addTearDown(() => AppGlass.debugOverrideLiquidGlass = null);
      await tester.pumpWidget(
        const MaterialApp(
          home: FrostedGlassSurface(
            borderRadius: BorderRadius.all(Radius.circular(20)),
            blurSigma: 26,
            lowPowerMode: true,
            child: SizedBox(width: 100, height: 100),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('タイトルロール', () {
    testWidgets('先頭停止中はフレーム描画が発生しない', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 120,
                child: AutoScrollText(
                  text: 'とても長いタイトルで表示幅に収まらない曲名のテストです',
                  style: TextStyle(fontSize: 20),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      // 停止 1.2 秒のうち 1.1 秒ぶん（対策前は 66 フレーム）。
      final frames = await _countFrames(tester, 66);
      expect(frames, 0);
    });
  });

  group('歌詞ブラー', () {
    double sigma(int delta, {bool lowPower = false}) => lyricsLineBlurSigma(
      signedDelta: delta,
      isActive: false,
      isHovered: false,
      isUserScrolling: false,
      lowPowerMode: lowPower,
    );

    test('距離に応じて段階的に減らし上限を抑える', () {
      expect(sigma(1), 1.0);
      expect(sigma(-1), 1.6);
      expect(sigma(2), 2.0);
      expect(sigma(-2), 2.0);
      expect(sigma(4), 2.4);
      expect(sigma(-4), 2.4);
      // 遠い行はブラー自体を作らない。
      expect(sigma(5), 0.0);
      expect(sigma(-8), 0.0);
    });

    test('アクティブ・ホバー・スクロール中・省電力では 0', () {
      expect(
        lyricsLineBlurSigma(
          signedDelta: 3,
          isActive: true,
          isHovered: false,
          isUserScrolling: false,
          lowPowerMode: false,
        ),
        0.0,
      );
      expect(sigma(3, lowPower: true), 0.0);
    });
  });

  group('位置同期の間引き', () {
    test('用途別の間隔', () {
      expect(
        PositionSyncPolicy.intervalFor(
          lyricsVisible: true,
          fullPlayerVisible: true,
          lowPowerMode: false,
        ),
        PositionSyncPolicy.lyricsInterval,
      );
      expect(
        PositionSyncPolicy.intervalFor(
          lyricsVisible: true,
          fullPlayerVisible: true,
          lowPowerMode: true,
        ),
        PositionSyncPolicy.playerInterval,
      );
      expect(
        PositionSyncPolicy.intervalFor(
          lyricsVisible: false,
          fullPlayerVisible: true,
          lowPowerMode: false,
        ),
        PositionSyncPolicy.playerInterval,
      );
      expect(
        PositionSyncPolicy.intervalFor(
          lyricsVisible: false,
          fullPlayerVisible: false,
          lowPowerMode: false,
        ),
        PositionSyncPolicy.miniInterval,
      );
    });

    test('二重書き込みは最小間隔で間引かれる', () {
      var now = 0;
      final notifier = PlayerPositionNotifier(nowMs: () => now);
      addTearDown(notifier.dispose);
      notifier.minInterval = PositionSyncPolicy.playerInterval;
      var notifications = 0;
      notifier.addListener(() => notifications++);

      // ストリームとタイマーが交互に書いても 33ms 以内は 1 回だけ。
      expect(notifier.update(100), isTrue);
      now = 8;
      expect(notifier.update(108), isFalse);
      now = 16;
      expect(notifier.update(116), isFalse);
      now = 40;
      expect(notifier.update(140), isTrue);
      expect(notifier.value, 140);
      expect(notifications, 2);
    });

    test('シーク相当の大きな跳びと即時反映は間引かない', () {
      var now = 0;
      final notifier = PlayerPositionNotifier(nowMs: () => now);
      addTearDown(notifier.dispose);
      notifier.minInterval = PositionSyncPolicy.miniInterval;
      expect(notifier.update(1000), isTrue);
      now = 10;
      expect(notifier.update(60000), isTrue);
      now = 20;
      notifier.setImmediate(0);
      expect(notifier.value, 0);
    });
  });
}
