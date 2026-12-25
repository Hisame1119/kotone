import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/player/data/audio_interruption_tracker.dart';

void main() {
  late DateTime now;
  late AudioInterruptionTracker tracker;

  setUp(() {
    now = DateTime.utc(2026, 12, 25);
    tracker = AudioInterruptionTracker(clock: () => now);
  });

  test('resumes only when it was playing and the system allows it', () {
    tracker.begin(wasPlaying: true);
    expect(tracker.isActive, isTrue);
    expect(tracker.end(mayResume: true), isTrue);
    expect(tracker.isActive, isFalse);

    tracker.begin(wasPlaying: false);
    expect(tracker.end(mayResume: true), isFalse);

    tracker.begin(wasPlaying: true);
    expect(tracker.end(mayResume: false), isFalse);
    expect(tracker.end(mayResume: true), isFalse);
  });

  test('a repeated begin keeps the first playing state', () {
    tracker.begin(wasPlaying: true);
    tracker.begin(wasPlaying: false);
    expect(tracker.end(mayResume: true), isTrue);
  });

  test('an explicit action cancels the pending resume', () {
    tracker.begin(wasPlaying: true);
    tracker.cancelResume();
    expect(tracker.end(mayResume: true), isFalse);
  });

  test('a video the OS stopped just before the report counts as playing', () {
    tracker.updateExternal(playing: true);
    tracker.updateExternal(playing: false);
    now = now.add(const Duration(milliseconds: 300));
    expect(tracker.wasExternalPlaying, isTrue);
    now = now.add(const Duration(seconds: 2));
    expect(tracker.wasExternalPlaying, isFalse);
  });

  test('a video the user stopped does not count as playing', () {
    tracker.updateExternal(playing: true);
    tracker.cancelResume();
    tracker.updateExternal(playing: false);
    expect(tracker.wasExternalPlaying, isFalse);

    tracker.updateExternal(playing: true);
    expect(tracker.wasExternalPlaying, isTrue);
    tracker.reset();
    expect(tracker.wasExternalPlaying, isFalse);
  });
}
