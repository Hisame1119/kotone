import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/domain/video_buffer_stall_detector.dart';

void main() {
  late VideoBufferStallDetector detector;
  setUp(() => detector = VideoBufferStallDetector());

  /// Checks once a second and returns the second of the first stall.
  int? firstStall(
    PlayerPlaybackStatus status, {
    int Function(int second)? position,
    int Function(int second)? buffered,
    int durationMs = 200000,
    int seconds = 20,
  }) {
    for (var i = 0; i <= seconds; i++) {
      final stall = detector.check(
        status: status,
        positionMs: position?.call(i) ?? 60000,
        bufferedMs: buffered?.call(i) ?? 60500,
        durationMs: durationMs,
        now: Duration(seconds: i),
      );
      if (stall != null) return i;
    }
    return null;
  }

  test('a frozen or paused video is found after 4 seconds, a buffering one '
      'after 8', () {
    expect(firstStall(PlayerPlaybackStatus.playing), 4);
    expect(firstStall(PlayerPlaybackStatus.paused), 4);
    expect(firstStall(PlayerPlaybackStatus.loading), 8);
  });

  test('other states are none', () {
    for (final status in [
      PlayerPlaybackStatus.idle,
      PlayerPlaybackStatus.error,
      PlayerPlaybackStatus.completed,
    ]) {
      expect(firstStall(status), isNull);
    }
  });

  test('a position outside of everything loaded counts, a start does not', () {
    expect(firstStall(PlayerPlaybackStatus.loading, buffered: (_) => 0), 8);
    expect(
      firstStall(
        PlayerPlaybackStatus.loading,
        position: (_) => 0,
        buffered: (_) => 0,
      ),
      isNull,
    );
  });

  test('moving on, even at half speed, is no stall', () {
    expect(
      firstStall(
        PlayerPlaybackStatus.playing,
        position: (s) => 60000 + s * 500,
        buffered: (s) => 60500 + s * 500,
      ),
      isNull,
    );
  });

  test('a buffer that still grows starts the time again', () {
    expect(
      firstStall(
        PlayerPlaybackStatus.loading,
        buffered: (s) => 60100 + (s ~/ 5) * 500,
      ),
      isNull,
    );
    detector.reset();
    // Too little to be a sign of life.
    expect(
      firstStall(PlayerPlaybackStatus.loading, buffered: (s) => 60100 + s * 20),
      8,
    );
  });

  test(
    'enough buffer, the last seconds and an unknown length are left out',
    () {
      expect(
        firstStall(PlayerPlaybackStatus.playing, buffered: (_) => 62001),
        isNull,
      );
      expect(
        firstStall(PlayerPlaybackStatus.playing, durationMs: 63000),
        isNull,
      );
      expect(firstStall(PlayerPlaybackStatus.playing, durationMs: 0), isNull);
    },
  );

  test('a reset starts the time again', () {
    VideoBufferStall? at(int second) => detector.check(
      status: PlayerPlaybackStatus.playing,
      positionMs: 60000,
      bufferedMs: 60000,
      durationMs: 200000,
      now: Duration(seconds: second),
    );
    at(0);
    at(3);
    detector.reset();
    expect(at(4), isNull);
    expect(at(7), isNull);
    expect(at(8), (positionMs: 60000, bufferedMs: 60000, stallMs: 4000));
  });
}
