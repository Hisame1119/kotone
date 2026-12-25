import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/video_position_clock.dart';

void main() {
  group('VideoPositionClock', () {
    late int now;
    late VideoPositionClock clock;

    void report(int positionMs, {bool advancing = true, double speed = 1.0}) =>
        clock.update(
          positionMs: positionMs,
          advancing: advancing,
          speed: speed,
          durationMs: 100000,
        );

    setUp(() {
      now = 0;
      clock = VideoPositionClock(nowMs: () => now);
    });

    test('moves every frame between 100 ms reports', () {
      report(1000);
      final seen = <int>{};
      for (var i = 0; i < 6; i++) {
        seen.add(clock.positionMs);
        now += 16;
      }
      expect(seen, hasLength(6));
      expect(clock.positionMs, 1096);
    });

    test('follows the playback speed', () {
      report(1000, speed: 2.0);
      now += 50;
      expect(clock.positionMs, 1100);
    });

    test('never steps back on jitter but follows a seek back', () {
      report(1000);
      now += 100;
      expect(clock.positionMs, 1100);
      report(1060);
      expect(clock.positionMs, 1100);
      now += 100;
      expect(clock.positionMs, 1160);
      report(200);
      expect(clock.positionMs, 200);
    });

    test('stands still when paused, buffering or silent for too long', () {
      report(1000);
      now += 5000;
      expect(clock.positionMs, 1000 + VideoPositionClock.maxAheadMs);
      report(1400, advancing: false);
      now += 100;
      expect(clock.positionMs, 1400);
    });

    test('repeated values do not restart the count', () {
      report(1000);
      now += 60;
      report(1000);
      expect(clock.positionMs, 1060);
    });
  });

  group('pickReducedVideoTrack', () {
    VideoTrack track(int? height, int? bitrate) => VideoTrack(
      id: '$height-$bitrate',
      isSelected: false,
      height: height,
      bitrate: bitrate,
    );

    test('takes the sharpest variant up to 360', () {
      final picked = pickReducedVideoTrack([
        track(144, 100000),
        track(360, 600000),
        track(360, 700000),
        track(720, 2000000),
      ], maxHeight: 360);
      expect(picked?.bitrate, 700000);
    });

    test('takes nothing without a usable variant', () {
      expect(pickReducedVideoTrack(const [], maxHeight: 360), isNull);
      expect(
        pickReducedVideoTrack([
          track(720, 2000000),
          track(240, null),
        ], maxHeight: 360),
        isNull,
      );
    });
  });

  group('resolveEffectiveVideoMaxHeight and pickVideoTrackForMaxHeight', () {
    VideoTrack track(int? height, int? bitrate) => VideoTrack(
      id: '$height-$bitrate',
      isSelected: false,
      height: height,
      bitrate: bitrate,
    );

    test('iOS combines preferred cap with reduced quality cap', () {
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: null,
          reducedQuality: false,
          platform: TargetPlatform.iOS,
        ),
        isNull,
      );
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: null,
          reducedQuality: true,
          platform: TargetPlatform.iOS,
        ),
        360,
      );
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: 720,
          reducedQuality: true,
          platform: TargetPlatform.iOS,
        ),
        360,
      );
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: 720,
          reducedQuality: false,
          platform: TargetPlatform.iOS,
        ),
        720,
      );
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: 240,
          reducedQuality: true,
          platform: TargetPlatform.iOS,
        ),
        240,
      );
    });

    test('Android ignores reduced quality and honors preferred cap', () {
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: null,
          reducedQuality: true,
          platform: TargetPlatform.android,
        ),
        isNull,
      );
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: 720,
          reducedQuality: true,
          platform: TargetPlatform.android,
        ),
        720,
      );
      expect(
        resolveEffectiveVideoMaxHeight(
          preferredMaxHeight: 1080,
          reducedQuality: false,
          platform: TargetPlatform.windows,
        ),
        isNull,
      );
    });

    test(
      'pickVideoTrackForMaxHeight handles null bitrate and lowest fallback',
      () {
        final tracks = [
          track(480, null),
          track(720, 2000000),
          track(1080, 4500000),
        ];
        // Android allows null bitrate and falls back to 480p when cap is 360p.
        expect(
          pickVideoTrackForMaxHeight(
            tracks,
            maxHeight: 360,
            requireBitrate: false,
            fallbackToLowest: true,
          )?.height,
          480,
        );
        // iOS requires bitrate, so falls back to 720p (lowest with bitrate).
        expect(
          pickVideoTrackForMaxHeight(
            tracks,
            maxHeight: 360,
            requireBitrate: true,
            fallbackToLowest: true,
          )?.height,
          720,
        );
        // Without fallbackToLowest, returns null when nothing is <= cap.
        expect(
          pickVideoTrackForMaxHeight(
            tracks,
            maxHeight: 360,
            requireBitrate: true,
            fallbackToLowest: false,
          ),
          isNull,
        );
      },
    );
  });
}
