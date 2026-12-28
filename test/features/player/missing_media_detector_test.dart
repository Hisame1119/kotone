import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/player/domain/missing_media_detector.dart';
import 'package:ytm_lyrics_ios/features/player/domain/native_audio_source_kind.dart';
import 'package:ytm_lyrics_ios/features/player/domain/playback_error_text.dart';

void main() {
  late MissingMediaDetector detector;

  void start({
    NativeAudioSourceKind kind = NativeAudioSourceKind.packaged,
    bool isLive = false,
    int generation = 1,
  }) => detector.start(
    generation: generation,
    kind: kind,
    isLive: isLive,
    bufferedEndMs: 20000,
  );

  int? at(
    int seconds,
    int positionMs, {
    bool playing = true,
    int generation = 1,
  }) => detector.onPosition(
    generation: generation,
    positionMs: positionMs,
    durationMs: 180000,
    readyAndPlaying: playing,
    now: Duration(seconds: seconds),
  );

  setUp(() {
    detector = MissingMediaDetector();
    start();
  });

  test('reports the buffered end once after two seconds past it', () {
    expect(at(0, 20900), isNull);
    expect(at(1, 21000), isNull);
    expect(at(2, 22000), isNull);
    expect(at(3, 23000), 20000);
    expect(at(6, 26000), isNull);
  });

  test('a new buffered end starts the measurement over', () {
    at(0, 21000);
    detector.onBuffered(20500);
    expect(at(3, 24000), isNull);
    expect(at(5, 26000), 20500);
    start();
    at(0, 21000);
    detector.onBuffered(60000);
    expect(at(30, 50000), isNull);
  });

  test('buffering, a pause or a seek starts the measurement over', () {
    at(0, 21000);
    expect(at(1, 21000, playing: false), isNull);
    expect(at(2, 23000), isNull);
    expect(at(3, 24000), isNull);
    detector.resetMeasurement();
    expect(at(4, 25000), isNull);
    expect(at(6, 27000), 20000);
  });

  test('another generation, a new start and stop end the measurement', () {
    at(0, 21000);
    expect(at(5, 26000, generation: 2), isNull);
    start(generation: 2);
    expect(at(5, 26000, generation: 2), isNull);
    detector.stop();
    expect(at(9, 30000, generation: 2), isNull);
  });

  test('leaves the last two seconds of a song alone', () {
    detector.onBuffered(177500);
    at(0, 178600);
    expect(at(5, 178600), isNull);
  });

  test('judges only packaged and manifest songs', () {
    for (final kind in NativeAudioSourceKind.values) {
      for (final isLive in [false, true]) {
        start(kind: kind, isLive: isLive);
        at(0, 21000);
        final judged =
            !isLive &&
            (kind == NativeAudioSourceKind.packaged ||
                kind == NativeAudioSourceKind.manifest);
        expect(
          at(2, 23000),
          judged ? 20000 : isNull,
          reason: '${kind.name} live=$isLive',
        );
      }
    }
  });

  test('playbackErrorTextWithoutUris removes every kind of URI', () {
    for (final uri in [
      'https://r1.example.com/v?sig=SECRET',
      'HTTP://example.com/SECRET',
      'file:///var/mobile/SECRET.m4a',
      'content://media/SECRET',
      'data:application/vnd.apple.mpegurl;base64,SECRET==',
    ]) {
      expect(
        playbackErrorTextWithoutUris('Cannot open "$uri" now: code 5'),
        'Cannot open " now: code 5',
      );
      expect(playbackErrorTextWithoutUris('($uri)'), isNull);
    }
    expect(
      playbackErrorTextWithoutUris('metadata: broken'),
      'metadata: broken',
    );
    expect(playbackErrorTextWithoutUris(''), isNull);
    expect(playbackErrorTextWithoutUris(null), isNull);
  });
}
