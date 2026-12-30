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

/// 定常の動きを付ける端末と、静止させる端末（`flutter test` の既定は android）。
const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.linux,
});
const _mobile = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

void main() {
  group('アンビエント背景の間引き', () {
    testWidgets('PC では再生中に約 30Hz で動く', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AmbientBackgroundWidget(
            palette: [Colors.red, Colors.blue, Colors.green],
          ),
        ),
      );
      await tester.pump();
      // シェーダー到着の一回限りフェード（約 0.6 秒）を終えてから定常を数える。
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      // 2 秒ぶん（120 ステップ）で目標 60 フレーム以下（対策前は 120）。
      final frames = await _countFrames(tester, 120);
      expect(frames, lessThanOrEqualTo(65));
      expect(frames, greaterThan(50));
    }, variant: _desktop);

    testWidgets('スマホでは再生中でも定常フレームが発生しない', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AmbientBackgroundWidget(
            palette: [Colors.red, Colors.blue, Colors.green],
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      expect(await _countFrames(tester, 120), 0);
    }, variant: _mobile);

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
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      final frames = await _countFrames(tester, 120);
      expect(frames, 0);
    }, variant: _desktop);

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
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      final frames = await _countFrames(tester, 120);
      expect(frames, 0);
    }, variant: _desktop);

    testWidgets('一時停止から再生へ戻ると更新が再開する', (tester) async {
      Widget app({required bool paused}) => MaterialApp(
        home: AmbientBackgroundWidget(
          palette: const [Colors.red, Colors.blue, Colors.green],
          paused: paused,
        ),
      );
      await tester.pumpWidget(app(paused: true));
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      expect(await _countFrames(tester, 30), 0);
      await tester.pumpWidget(app(paused: false));
      await tester.pump();
      expect(await _countFrames(tester, 60), greaterThan(10));
    }, variant: _desktop);

    testWidgets('バックグラウンドでは止まり、前面に戻ると再開する', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AmbientBackgroundWidget(
            palette: [Colors.red, Colors.blue, Colors.green],
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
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
    }, variant: _desktop);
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
        PositionSyncPolicy.lyricsLowPowerInterval,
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
        PositionSyncPolicy.playerInterval,
        const Duration(milliseconds: 250),
      );
      expect(
        PositionSyncPolicy.lyricsLowPowerInterval,
        const Duration(milliseconds: 33),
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
      notifier.minInterval = PositionSyncPolicy.lyricsLowPowerInterval;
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

    test('外部クロック所有権は別所有者の上書き・解除を拒否しストリーム通常進行のみ抑制する', () {
      var now = 0;
      final notifier = PlayerPositionNotifier(nowMs: () => now);
      addTearDown(notifier.dispose);
      final ownerA = Object();
      final ownerB = Object();

      expect(notifier.hasExternalClock, isFalse);
      expect(
        notifier.claimExternalClock(
          ownerA,
          minInterval: PositionSyncPolicy.lyricsInterval,
        ),
        isTrue,
      );
      expect(notifier.hasExternalClock, isTrue);
      expect(notifier.isExternalClockOwnedBy(ownerA), isTrue);
      expect(notifier.minInterval, PositionSyncPolicy.lyricsInterval);

      // 別所有者の claim は拒否され、所有者・minInterval ともに上書きされない。
      expect(
        notifier.claimExternalClock(
          ownerB,
          minInterval: PositionSyncPolicy.playerInterval,
        ),
        isFalse,
      );
      expect(notifier.isExternalClockOwnedBy(ownerA), isTrue);
      expect(notifier.isExternalClockOwnedBy(ownerB), isFalse);
      expect(notifier.minInterval, PositionSyncPolicy.lyricsInterval);

      // 同一所有者の更新は許可される。
      expect(
        notifier.claimExternalClock(
          ownerA,
          minInterval: PositionSyncPolicy.playerInterval,
        ),
        isTrue,
      );
      expect(notifier.minInterval, PositionSyncPolicy.playerInterval);

      // 外部クロック有効中、バックエンドストリームの通常進行は抑制され、
      // 外部クロック自身・1000ms ジャンプ・setImmediate は通る。
      expect(notifier.update(200, fromBackendStream: true), isFalse);
      expect(notifier.value, 0);
      expect(notifier.updateFromExternalClock(ownerB, 200), isFalse);
      expect(notifier.value, 0);
      expect(notifier.updateFromExternalClock(ownerA, 200), isTrue);
      expect(notifier.value, 200);
      now = 300;
      expect(notifier.update(500, fromBackendStream: true), isFalse);
      expect(notifier.value, 200);
      expect(notifier.update(2000, fromBackendStream: true), isTrue);
      expect(notifier.value, 2000);
      notifier.setImmediate(2100);
      expect(notifier.value, 2100);

      // 別所有者からの release は無視される。
      notifier.releaseExternalClock(ownerB);
      expect(notifier.hasExternalClock, isTrue);
      expect(notifier.isExternalClockOwnedBy(ownerA), isTrue);

      // 所有者自身の release で解放され、ストリーム通常進行が再開する。
      notifier.releaseExternalClock(ownerA);
      expect(notifier.hasExternalClock, isFalse);
      expect(notifier.minInterval, PositionSyncPolicy.miniInterval);
      now = 600;
      expect(notifier.update(2300, fromBackendStream: true), isTrue);
      expect(notifier.value, 2300);
    });
  });
}
