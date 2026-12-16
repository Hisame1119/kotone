import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/autoplay_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/keep_screen_on_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_speed_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

class _FakeKeepScreenOnService implements KeepScreenOnService {
  final List<bool> calls = [];

  @override
  Future<void> setEnabled(bool enabled) async {
    calls.add(enabled);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('再生速度（セッション限り）', () {
    test('0.5x〜2.0x でバックエンドへ反映され、曲切替・再開でも維持され、再起動で 1.0x に戻る', () async {
      final backend = MockAudioBackend();
      final container = ProviderContainer(
        overrides: [audioBackendProvider.overrideWithValue(backend)],
      );
      addTearDown(() async {
        container.dispose();
        await backend.dispose();
      });

      final notifier = container.read(playbackSpeedProvider.notifier);
      expect(container.read(playbackSpeedProvider), 1.0);

      await notifier.setSpeed(1.5);
      expect(container.read(playbackSpeedProvider), 1.5);
      expect(backend.speed, 1.5);

      const track = YtmTrack(
        videoId: 'v1',
        title: 'Song 1',
        artist: 'Artist 1',
        durationSeconds: 180,
      );
      await backend.setAudioSource(url: 'https://example.com/1', track: track);
      await backend.play();
      expect(backend.speed, 1.5);

      // 速度に応じた再生位置の進行を検証
      final streamed = <int>[];
      final sub = backend.positionMsStream.listen(streamed.add);
      addTearDown(sub.cancel);
      backend.simulateAdvanceByRealMs(1000);
      await Future<void>.delayed(Duration.zero);
      expect(backend.currentPositionMs, 1500);
      expect(streamed, contains(1500));

      // 範囲外クランプとリセット
      await notifier.setSpeed(5.0);
      expect(container.read(playbackSpeedProvider), 2.0);
      await notifier.setSpeed(0.1);
      expect(container.read(playbackSpeedProvider), 0.5);
      await notifier.reset();
      expect(container.read(playbackSpeedProvider), 1.0);

      // セッション限り: 新コンテナでは常に 1.0x
      final restarted = ProviderContainer(
        overrides: [audioBackendProvider.overrideWithValue(MockAudioBackend())],
      );
      addTearDown(restarted.dispose);
      expect(restarted.read(playbackSpeedProvider), 1.0);
    });
  });

  group('KeepScreenOnHost ライフサイクル制御', () {
    testWidgets('設定 ON・再生中・resumed のみ true、一時停止/非アクティブ/破棄で false', (
      tester,
    ) async {
      final backend = MockAudioBackend();
      final keepService = _FakeKeepScreenOnService();
      final container = ProviderContainer(
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          keepScreenOnServiceProvider.overrideWithValue(keepService),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await backend.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: KeepScreenOnHost(child: Scaffold(body: Text('body'))),
          ),
        ),
      );
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      // 設定 ON だけ（再生前）は false のまま
      await container.read(keepScreenOnProvider.notifier).setEnabled(true);
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      // 再生開始で true
      await backend.setAudioSource(
        url: 'https://example.com/a',
        track: const YtmTrack(
          videoId: 'v1',
          title: 'T',
          artist: 'A',
          durationSeconds: 100,
        ),
      );
      await backend.play();
      await tester.pump();
      expect(keepService.calls.last, isTrue);

      // inactive -> hidden -> paused -> hidden -> inactive -> resumed の正規遷移
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(keepService.calls.last, isTrue);

      // 一時停止で false
      await backend.pause();
      await tester.pump();
      expect(keepService.calls.last, isFalse);

      // 再生中に Widget 破棄で確実に false
      await backend.play();
      await tester.pump();
      expect(keepService.calls.last, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(keepService.calls.last, isFalse);
    });
  });

  group('再生と音質画面の自動再生スイッチ同期', () {
    testWidgets('設定画面から切り替えると autoplayProvider と双方向同期する', (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: AudioSettingsPage())),
        ),
      );
      await tester.pumpAndSettle();

      expect(container.read(autoplayProvider), isTrue);
      await tester.tap(find.byKey(const Key('settings_autoplay_switch')));
      await tester.pumpAndSettle();
      expect(container.read(autoplayProvider), isFalse);

      await container.read(autoplayProvider.notifier).setEnabled(true);
      await tester.pumpAndSettle();
      final sw = tester.widget<SwitchListTile>(
        find.descendant(
          of: find.byKey(const Key('settings_autoplay_switch')),
          matching: find.byType(SwitchListTile),
        ),
      );
      expect(sw.value, isTrue);
    });
  });
}
