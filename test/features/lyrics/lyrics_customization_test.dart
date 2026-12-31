import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/lyrics_offset_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/painters/lyrics_line_painter.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('LyricsSettingsState / LyricsSettingsNotifier カスタマイズ設定', () {
    test('文字サイズ・字の太さ・訳サイズ・ローマ字のみ・全体オフセットが永続化・復元される', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(lyricsSettingsProvider.notifier);
      await notifier.setFontScale(1.35);
      await notifier.setFontWeight(LyricsFontWeightOption.extraBold);
      await notifier.setSubtextScale(0.80);
      await notifier.setRomanOnly(true);
      expect(container.read(lyricsSettingsProvider).textEffects, isFalse);
      await notifier.setTextEffects(true);
      await notifier.setGlobalOffsetMs(350);

      final state = container.read(lyricsSettingsProvider);
      expect(state.fontScale, closeTo(1.35, 0.001));
      expect(state.fontWeight, LyricsFontWeightOption.extraBold);
      expect(state.subtextScale, closeTo(0.80, 0.001));
      expect(state.romanOnly, isTrue);
      expect(state.effectiveRomanOnly, isTrue);
      expect(state.globalOffsetMs, 350);

      // 境界クランプ・NaN 防御
      await notifier.setFontScale(9.9);
      expect(
        container.read(lyricsSettingsProvider).fontScale,
        LyricsSettingsState.maxFontScale,
      );
      await notifier.setFontScale(0.1);
      expect(
        container.read(lyricsSettingsProvider).fontScale,
        LyricsSettingsState.minFontScale,
      );
      await notifier.setFontScale(double.nan);
      expect(
        container.read(lyricsSettingsProvider).fontScale,
        LyricsSettingsState.minFontScale,
      );
      await notifier.setGlobalOffsetMs(99999);
      expect(
        container.read(lyricsSettingsProvider).globalOffsetMs,
        LyricsSettingsState.maxGlobalOffsetMs,
      );
      await notifier.resetGlobalOffsetMs();
      expect(container.read(lyricsSettingsProvider).globalOffsetMs, 0);

      // 新しいコンテナで復元確認
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      container2.read(lyricsSettingsProvider);
      await container2.read(lyricsSettingsProvider.notifier).reloadFromPrefs();
      final restored = container2.read(lyricsSettingsProvider);
      expect(restored.fontScale, closeTo(0.70, 0.001));
      expect(restored.fontWeight, LyricsFontWeightOption.extraBold);
      expect(restored.subtextScale, closeTo(0.80, 0.001));
      expect(restored.romanOnly, isTrue);
      expect(restored.textEffects, isTrue);
      expect(restored.globalOffsetMs, 0);
    });

    test('showTransliteration OFF 時は romanOnly の保存値を保持しつつ描画は原文になる', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(lyricsSettingsProvider.notifier);
      await notifier.setRomanOnly(true);
      expect(container.read(lyricsSettingsProvider).effectiveRomanOnly, isTrue);

      notifier.toggleTransliteration();
      final afterOff = container.read(lyricsSettingsProvider);
      expect(afterOff.showTransliteration, isFalse);
      expect(afterOff.romanOnly, isTrue);
      expect(afterOff.effectiveRomanOnly, isFalse);

      notifier.toggleTransliteration();
      final afterOn = container.read(lyricsSettingsProvider);
      expect(afterOn.showTransliteration, isTrue);
      expect(afterOn.romanOnly, isTrue);
      expect(afterOn.effectiveRomanOnly, isTrue);
    });

    test('effectiveOffsetMs は全体オフセットと曲別オフセットを合算・±15000ms クランプする', () async {
      const s1 = LyricsSettingsState(globalOffsetMs: 400, offsetMs: -150);
      expect(s1.effectiveOffsetMs, 250);

      const s2 = LyricsSettingsState(globalOffsetMs: -5000, offsetMs: -10000);
      expect(s2.effectiveOffsetMs, -15000);

      const s3 = LyricsSettingsState(globalOffsetMs: 5000, offsetMs: 12000);
      expect(s3.effectiveOffsetMs, 15000);

      // Video offset inherits song offset when null, otherwise uses videoOffsetMs.
      const inherited = LyricsSettingsState(globalOffsetMs: 200, offsetMs: 300);
      expect(inherited.resolvedVideoOffsetMs, 300);
      expect(inherited.trackOffsetMsFor(video: false), 300);
      expect(inherited.trackOffsetMsFor(video: true), 300);
      expect(inherited.effectiveOffsetMsFor(video: false), 500);
      expect(inherited.effectiveOffsetMsFor(video: true), 500);

      const separate = LyricsSettingsState(
        globalOffsetMs: 200,
        offsetMs: 300,
        videoOffsetMs: -450,
      );
      expect(separate.resolvedVideoOffsetMs, -450);
      expect(separate.trackOffsetMsFor(video: false), 300);
      expect(separate.trackOffsetMsFor(video: true), -450);
      expect(separate.effectiveOffsetMs, 500);
      expect(separate.effectiveOffsetMsFor(video: false), 500);
      expect(separate.effectiveOffsetMsFor(video: true), -250);

      const explicitZero = LyricsSettingsState(
        globalOffsetMs: 200,
        offsetMs: 300,
        videoOffsetMs: 0,
      );
      expect(explicitZero.resolvedVideoOffsetMs, 0);
      expect(explicitZero.effectiveOffsetMsFor(video: true), 200);

      const clampedHigh = LyricsSettingsState(
        globalOffsetMs: 5000,
        offsetMs: 0,
        videoOffsetMs: 12000,
      );
      expect(clampedHigh.effectiveOffsetMsFor(video: true), 15000);
      const clampedLow = LyricsSettingsState(
        globalOffsetMs: -5000,
        offsetMs: 0,
        videoOffsetMs: -12000,
      );
      expect(clampedLow.effectiveOffsetMsFor(video: true), -15000);
    });

    test('video per-track offset inherits song while unset, then persists independently across reloads', () async {
      SharedPreferences.setMockInitialValues({'lyrics_offset_ms::v1': 300});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(lyricsSettingsProvider.notifier);
      await notifier.loadOffsetForTrack('v1');

      var state = container.read(lyricsSettingsProvider);
      expect(state.offsetMs, 300);
      expect(state.videoOffsetMs, isNull);
      expect(state.resolvedVideoOffsetMs, 300);

      // Adjusting video starts from inherited song value and leaves song untouched.
      await notifier.adjustVideoOffsetMs(10);
      state = container.read(lyricsSettingsProvider);
      expect(state.offsetMs, 300);
      expect(state.videoOffsetMs, 310);
      expect(state.resolvedVideoOffsetMs, 310);

      // Changing song afterwards does not affect saved video offset.
      await notifier.setOffsetMs(-120);
      state = container.read(lyricsSettingsProvider);
      expect(state.offsetMs, -120);
      expect(state.videoOffsetMs, 310);

      // Resetting video saves explicit 0 instead of falling back to song (-120).
      await notifier.resetVideoOffsetMs();
      state = container.read(lyricsSettingsProvider);
      expect(state.offsetMs, -120);
      expect(state.videoOffsetMs, 0);
      expect(state.resolvedVideoOffsetMs, 0);

      // Changing song again still leaves explicit 0 untouched.
      await notifier.setOffsetMs(450);
      expect(container.read(lyricsSettingsProvider).videoOffsetMs, 0);

      // Reload in a fresh container (simulating app restart).
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      await container2
          .read(lyricsSettingsProvider.notifier)
          .loadOffsetForTrack('v1');
      var restored = container2.read(lyricsSettingsProvider);
      expect(restored.offsetMs, 450);
      expect(restored.videoOffsetMs, 0);

      await container2
          .read(lyricsSettingsProvider.notifier)
          .setVideoOffsetMs(-250);
      final container3 = ProviderContainer();
      addTearDown(container3.dispose);
      await container3
          .read(lyricsSettingsProvider.notifier)
          .loadOffsetForTrack('v1');
      restored = container3.read(lyricsSettingsProvider);
      expect(restored.offsetMs, 450);
      expect(restored.videoOffsetMs, -250);
    });

    test('editing one side during async load preserves the other side from storage', () async {
      final gate1 = Completer<({int songOffsetMs, int? videoOffsetMs})>();
      final gate2 = Completer<({int songOffsetMs, int? videoOffsetMs})>();
      final store = _DelayedLyricsOffsetStore({
        'track_a': gate1.future,
        'track_b': gate2.future,
      });
      final container = ProviderContainer(
        overrides: [lyricsOffsetStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(lyricsSettingsProvider.notifier);

      // Direction 1: edit song while load is in flight -> video offset still loads.
      final loadA = notifier.loadOffsetForTrack('track_a');
      await notifier.setOffsetMs(150);
      gate1.complete((songOffsetMs: 300, videoOffsetMs: -400));
      await loadA;
      var state = container.read(lyricsSettingsProvider);
      expect(state.offsetMs, 150);
      expect(state.videoOffsetMs, -400);

      // Direction 2: edit video while load is in flight -> song offset still loads.
      final loadB = notifier.loadOffsetForTrack('track_b');
      await notifier.setVideoOffsetMs(600);
      gate2.complete((songOffsetMs: -220, videoOffsetMs: 50));
      await loadB;
      state = container.read(lyricsSettingsProvider);
      expect(state.offsetMs, -220);
      expect(state.videoOffsetMs, 600);
    });

    test('relative adjust during async load waits for stored values and drops stale track switches', () async {
      final gateA = Completer<({int songOffsetMs, int? videoOffsetMs})>();
      final gateB = Completer<({int songOffsetMs, int? videoOffsetMs})>();
      final gateC = Completer<({int songOffsetMs, int? videoOffsetMs})>();
      final store = _DelayedLyricsOffsetStore({
        'track_a': gateA.future,
        'track_b': gateB.future,
        'track_c': gateC.future,
      });
      final container = ProviderContainer(
        overrides: [lyricsOffsetStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(lyricsSettingsProvider.notifier);

      // Relative +10 / -10 before load finishes adds to loaded values (not 0).
      final loadA = notifier.loadOffsetForTrack('track_a');
      final adjSong = notifier.adjustOffsetMs(10);
      final adjVideo = notifier.adjustVideoOffsetMs(-10);
      gateA.complete((songOffsetMs: 200, videoOffsetMs: 500));
      await Future.wait([loadA, adjSong, adjVideo]);
      var state = container.read(lyricsSettingsProvider);
      expect(state.offsetMs, 210);
      expect(state.videoOffsetMs, 490);

      // Switching track mid-load cancels the pending relative adjust for track_b.
      final loadB = notifier.loadOffsetForTrack('track_b');
      final staleAdj = notifier.adjustVideoOffsetMs(10);
      final loadC = notifier.loadOffsetForTrack('track_c');
      gateB.complete((songOffsetMs: 100, videoOffsetMs: 100));
      gateC.complete((songOffsetMs: -50, videoOffsetMs: -80));
      await Future.wait([loadB, staleAdj, loadC]);
      state = container.read(lyricsSettingsProvider);
      expect(state.activeTrackKey, 'track_c');
      expect(state.offsetMs, -50);
      expect(state.videoOffsetMs, -80);
    });
  });

  group('LyricsLineLayoutCache 描画カスタマイズ', () {
    const lineWithRoman = LyricsLine(
      index: 0,
      startMs: 0,
      endMs: 4000,
      text: '夜に駆ける',
      spans: [],
      transliteration: 'Yoru ni kakeru',
      translation: 'Racing into the night',
    );
    const lineWithoutRoman = LyricsLine(
      index: 1,
      startMs: 4000,
      endMs: 8000,
      text: 'Instrumental line',
      spans: [],
    );

    test('文字サイズ・太さ・訳サイズ・ローマ字のみ表示がレイアウトキャッシュへ反映される', () {
      final normal = LyricsLineLayoutCache(
        line: lineWithRoman,
        maxWidth: 320,
        fontSize: 27,
        textAlign: TextAlign.left,
        showTranslation: true,
        showTransliteration: true,
        baseAlpha: 0.32,
        enableGlow: false,
      );
      addTearDown(normal.dispose);

      expect(normal.displayedMainText, '夜に駆ける');
      expect(normal.effectiveMainWeight, FontWeight.w700);
      expect(normal.effectiveTranslitFontSize, greaterThan(0));
      expect(normal.effectiveTranslationFontSize, greaterThan(0));

      final custom = LyricsLineLayoutCache(
        line: lineWithRoman,
        maxWidth: 320,
        fontSize: 27 * 1.4,
        textAlign: TextAlign.left,
        showTranslation: true,
        showTransliteration: true,
        baseAlpha: 0.32,
        enableGlow: false,
        mainFontWeightOverride: FontWeight.w300,
        bgFontWeightOverride: FontWeight.w300,
        subtextScale: 1.3,
        romanOnly: true,
      );
      addTearDown(custom.dispose);

      expect(custom.displayedMainText, 'Yoru ni kakeru');
      expect(custom.effectiveMainWeight, FontWeight.w300);
      // romanOnly 時はピルの重複表示を省く
      expect(custom.effectiveTranslitFontSize, 0);
      expect(
        custom.effectiveTranslationFontSize,
        greaterThan(normal.effectiveTranslationFontSize),
      );
      expect(
        custom.matches(
          line: lineWithRoman,
          maxWidth: 320,
          fontSize: 27 * 1.4,
          textAlign: TextAlign.left,
          showTranslation: true,
          showTransliteration: true,
          baseAlpha: 0.32,
          enableGlow: false,
          mainFontWeightOverride: FontWeight.w400,
          bgFontWeightOverride: FontWeight.w300,
          subtextScale: 1.3,
          romanOnly: true,
        ),
        isFalse,
      );

      // ローマ字が無い行は原文フォールバック
      final fallback = LyricsLineLayoutCache(
        line: lineWithoutRoman,
        maxWidth: 320,
        fontSize: 27,
        textAlign: TextAlign.left,
        showTranslation: true,
        showTransliteration: true,
        baseAlpha: 0.32,
        enableGlow: false,
        romanOnly: true,
      );
      addTearDown(fallback.dispose);
      expect(fallback.displayedMainText, 'Instrumental line');

      // showTransliteration が false なら romanOnly でも原文表示
      final disabledTranslit = LyricsLineLayoutCache(
        line: lineWithRoman,
        maxWidth: 320,
        fontSize: 27,
        textAlign: TextAlign.left,
        showTranslation: true,
        showTransliteration: false,
        baseAlpha: 0.32,
        enableGlow: false,
        romanOnly: true,
      );
      addTearDown(disabledTranslit.dispose);
      expect(disabledTranslit.displayedMainText, '夜に駆ける');
    });

    testWidgets('プレーン歌詞でも romanOnly とフォールバックが動作する', (tester) async {
      final doc = LyricsDocument(
        videoId: 'v1',
        title: 'Test Song',
        artist: 'Test Artist',
        source: LyricsProviderType.lrclib,
        syncLevel: LyricsSyncLevel.plain,
        lines: const [lineWithRoman, lineWithoutRoman],
      );
      final pos = ValueNotifier<int>(0);
      addTearDown(pos.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricsView(
              document: doc,
              positionMsListenable: pos,
              showTransliteration: true,
              romanOnly: true,
              fontScale: 1.2,
              subtextScale: 0.9,
              mainFontWeight: FontWeight.w800,
            ),
          ),
        ),
      );

      expect(find.text('Yoru ni kakeru'), findsOneWidget);
      expect(find.text('夜に駆ける'), findsNothing);
      expect(find.text('Instrumental line'), findsOneWidget);
    });
  });
}

class _DelayedLyricsOffsetStore extends LyricsOffsetStore {
  _DelayedLyricsOffsetStore(this._loads);

  final Map<String, Future<({int songOffsetMs, int? videoOffsetMs})>> _loads;

  @override
  Future<({int songOffsetMs, int? videoOffsetMs})> loadOffsets(
    String trackKey,
  ) {
    return _loads[trackKey.trim()] ??
        Future.value((songOffsetMs: 0, videoOffsetMs: null));
  }
}
