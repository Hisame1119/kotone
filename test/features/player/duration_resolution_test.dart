import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/player/domain/duration_resolution.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

void main() {
  group('resolveDuration', () {
    test('優先順位はストリーム、記録 ms、記録の秒数、入口の秒数の順', () {
      var resolved = resolveDuration(
        streamDurationMs: 150500,
        recordDurationMs: 160000,
        recordDurationSeconds: 170,
        entryDurationSeconds: 300,
      );
      expect(resolved.durationMs, 150500);
      expect(resolved.source, DurationSource.stream);

      resolved = resolveDuration(
        recordDurationMs: 160000,
        recordDurationSeconds: 170,
        entryDurationSeconds: 300,
      );
      expect(resolved.durationMs, 160000);
      expect(resolved.source, DurationSource.recordMs);

      // 旧記録（durationMs なし）は記録の秒数を使う
      resolved = resolveDuration(
        recordDurationSeconds: 170,
        entryDurationSeconds: 340,
      );
      expect(resolved.durationMs, 170000);
      expect(resolved.source, DurationSource.recordSeconds);

      resolved = resolveDuration(entryDurationSeconds: 180);
      expect(resolved.durationMs, 180000);
      expect(resolved.source, DurationSource.entrySeconds);
    });

    test('記録がある曲では入口の汚れた尺へ戻さない', () {
      final resolved = resolveDuration(
        entryDurationSeconds: 450,
        allowEntryFallback: false,
      );
      expect(resolved.hasDuration, isFalse);
      expect(resolved.source, DurationSource.none);
      expect(resolved.overrunToleranceMs, isNull);
    });

    test('尺がどこにも無ければ推測で作らない', () {
      final resolved = resolveDuration(
        streamDurationMs: 0,
        recordDurationMs: null,
        recordDurationSeconds: 0,
        entryDurationSeconds: null,
      );
      expect(resolved.durationMs, 0);
      expect(resolved.durationSeconds, isNull);
    });

    test('記録の ms と秒数が大きく食い違う場合は印を付けて ms を使う', () {
      final resolved = resolveDuration(
        recordDurationMs: 150000,
        recordDurationSeconds: 300,
      );
      expect(resolved.durationMs, 150000);
      expect(resolved.recordValuesDisagree, isTrue);

      final close = resolveDuration(
        recordDurationMs: 150500,
        recordDurationSeconds: 150,
      );
      expect(close.recordValuesDisagree, isFalse);
    });

    test('超過許容は出所で変わる', () {
      expect(resolveDuration(streamDurationMs: 1000).overrunToleranceMs, 700);
      expect(resolveDuration(recordDurationMs: 1000).overrunToleranceMs, 700);
      expect(
        resolveDuration(recordDurationSeconds: 10).overrunToleranceMs,
        1500,
      );
      expect(
        resolveDuration(entryDurationSeconds: 10).overrunToleranceMs,
        1500,
      );
    });
  });

  group('applyResolvedDuration / applyRecordDurations', () {
    const polluted = YtmTrack(
      videoId: 'a',
      title: 'A',
      artist: 'X',
      durationSeconds: 450,
    );

    test('確定尺で上書きし、尺なしでは秒数を消す', () {
      expect(
        applyResolvedDuration(
          polluted,
          resolveDuration(recordDurationMs: 150500),
        ).durationSeconds,
        151,
      );
      expect(
        applyResolvedDuration(
          polluted,
          const ResolvedDuration.none(),
        ).durationSeconds,
        isNull,
      );
    });

    test('記録と照合できる曲だけ上書きし、他は残す', () {
      const other = YtmTrack(
        videoId: 'b',
        title: 'B',
        artist: 'X',
        durationSeconds: 200,
      );
      const noDurationRecord = YtmTrack(
        videoId: 'c',
        title: 'C',
        artist: 'X',
        durationSeconds: 210,
      );
      final cleaned = applyRecordDurations(
        [polluted, other, noDurationRecord],
        {
          'a': resolveDuration(recordDurationSeconds: 150),
          'c': const ResolvedDuration.none(),
        },
      );
      expect(cleaned.map((t) => t.durationSeconds), [150, 200, 210]);
    });
  });

  test('reconcileDurationMs は 3 倍報告も棄却する', () {
    expect(reconcileDurationMs(expectedMs: 150000, reportedMs: 450000), 150000);
    expect(reconcileDurationMs(expectedMs: 150000, reportedMs: 300000), 150000);
  });

  test('audibleEndMs finds where a partly loaded stream ends', () {
    int? end(int raw, [int declared = 205999]) =>
        audibleEndMs(declaredMs: declared, rawMs: raw);
    // Values from the report in #221.
    expect(end(275844), 69845);
    // Complete: once, twice (less the encoder delay) or three times the length.
    for (final raw in [0, 205999, 206000, 411998, 411952, 617997]) {
      expect(end(raw), isNull, reason: '$raw');
    }
    expect(end(275844, 0), isNull);
    // Limits: 2 s from either end.
    expect(end(102000, 100000), isNull);
    expect(end(102001, 100000), 2001);
    expect(end(197999, 100000), 97999);
    expect(end(198000, 100000), isNull);
  });
}
