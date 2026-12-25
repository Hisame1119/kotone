import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_video_backend.dart';

class _FakeVideoTrackDriver implements VideoTrackDriver {
  _FakeVideoTrackDriver({this.tracks = const [], this.supported = true});

  List<VideoTrack> tracks;
  bool supported;
  Completer<List<VideoTrack>>? getTracksCompleter;
  Completer<void>? selectTrackCompleter;

  int getTracksCallCount = 0;
  final List<VideoTrack?> selectedTracks = [];

  @override
  bool get isVideoTrackSupportAvailable => supported;

  @override
  Future<List<VideoTrack>> getVideoTracks() {
    getTracksCallCount++;
    final pending = getTracksCompleter;
    if (pending != null) {
      getTracksCompleter = null;
      return pending.future;
    }
    return Future<List<VideoTrack>>.value(tracks);
  }

  @override
  Future<void> selectVideoTrack(VideoTrack? track) {
    selectedTracks.add(track);
    final pending = selectTrackCompleter;
    if (pending != null) {
      selectTrackCompleter = null;
      return pending.future;
    }
    return Future<void>.value();
  }
}

VideoTrack _track(String id, int? height, int? bitrate) =>
    VideoTrack(id: id, isSelected: false, height: height, bitrate: bitrate);

Future<void> _flushMicrotasks([int turns = 8]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  final sampleHlsTracks = [
    _track('0_0', 360, 600000),
    _track('0_1', 720, 2000000),
    _track('0_2', 1080, 4500000),
  ];

  group('VideoQualityCoordinator on iOS', () {
    test(
      'combines user cap with reduced quality and restores user cap on expand',
      () async {
        final coordinator = VideoQualityCoordinator(
          platformOverride: TargetPlatform.iOS,
          isWeb: false,
        );
        final driver = _FakeVideoTrackDriver(tracks: sampleHlsTracks);
        coordinator.onSourceAttached(1, driver);
        await _flushMicrotasks();
        expect(driver.selectedTracks, isEmpty);

        coordinator.setPreferredMaxHeight(720);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.height), [720]);

        coordinator.setReducedQuality(true);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.height), [720, 360]);

        coordinator.setReducedQuality(false);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.height), [720, 360, 720]);
      },
    );

    test(
      'changing preferred cap while collapsed applies only after expanding',
      () async {
        final coordinator = VideoQualityCoordinator(
          platformOverride: TargetPlatform.iOS,
          isWeb: false,
        );
        final driver = _FakeVideoTrackDriver(tracks: sampleHlsTracks);
        coordinator.onSourceAttached(1, driver);

        coordinator.setReducedQuality(true);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.height), [360]);

        // Effective cap stays min(1080, 360) == 360 while collapsed.
        coordinator.setPreferredMaxHeight(1080);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.height), [360]);

        coordinator.setReducedQuality(false);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.height), [360, 1080]);
      },
    );

    test('low (360) makes reduced quality toggle a no-op', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.iOS,
        isWeb: false,
      );
      final driver = _FakeVideoTrackDriver(tracks: sampleHlsTracks);
      coordinator.setPreferredMaxHeight(360, applyNow: false);
      coordinator.onSourceAttached(1, driver);
      await _flushMicrotasks();
      expect(driver.selectedTracks.map((t) => t?.height), [360]);

      coordinator.setReducedQuality(true);
      coordinator.setReducedQuality(false);
      await _flushMicrotasks();
      expect(driver.selectedTracks.length, 1);
    });

    test(
      'auto with reduced quality skips selection when no variant <= 360 exists',
      () async {
        final coordinator = VideoQualityCoordinator(
          platformOverride: TargetPlatform.iOS,
          isWeb: false,
        );
        final driver = _FakeVideoTrackDriver(
          tracks: [_track('0_0', 480, 900000), _track('0_1', 720, 2000000)],
        );
        coordinator.onSourceAttached(1, driver);
        coordinator.setReducedQuality(true);
        await _flushMicrotasks();
        expect(driver.selectedTracks, isEmpty);

        // Returning to auto clears override, then explicit low (360) falls back
        // to the lowest available (480p).
        coordinator.setReducedQuality(false);
        coordinator.setPreferredMaxHeight(360);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.height), [null, 480]);
      },
    );

    test('iOS requires positive bitrate when choosing variants', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.iOS,
        isWeb: false,
      );
      final driver = _FakeVideoTrackDriver(
        tracks: [
          _track('0_0', 360, null),
          _track('0_1', 480, 900000),
          _track('0_2', 720, 2000000),
        ],
      );
      coordinator.onSourceAttached(1, driver);
      coordinator.setPreferredMaxHeight(360);
      await _flushMicrotasks();
      expect(driver.selectedTracks.map((t) => t?.height), [480]);
    });
  });

  group('VideoQualityCoordinator on Android', () {
    test('setReducedQuality is a complete no-op', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.android,
        isWeb: false,
      );
      final driver = _FakeVideoTrackDriver(tracks: sampleHlsTracks);
      coordinator.onSourceAttached(1, driver);

      coordinator.setReducedQuality(true);
      coordinator.setReducedQuality(false);
      await _flushMicrotasks();
      expect(driver.getTracksCallCount, 0);
      expect(driver.selectedTracks, isEmpty);

      coordinator.setPreferredMaxHeight(720);
      await _flushMicrotasks();
      expect(driver.selectedTracks.map((t) => t?.height), [720]);

      coordinator.setReducedQuality(true);
      coordinator.setReducedQuality(false);
      await _flushMicrotasks();
      expect(driver.selectedTracks.length, 1);
    });

    test(
      'applies explicit caps including null-bitrate tracks and resets to auto',
      () async {
        final coordinator = VideoQualityCoordinator(
          platformOverride: TargetPlatform.android,
          isWeb: false,
        );
        final driver = _FakeVideoTrackDriver(
          tracks: [_track('0_0', 360, null), _track('0_1', 720, null)],
        );
        coordinator.onSourceAttached(1, driver);

        coordinator.setPreferredMaxHeight(360);
        await _flushMicrotasks();
        expect(driver.selectedTracks.map((t) => t?.id), ['0_0']);

        // Returning to auto clears override without fetching tracks.
        final fetchesBeforeAuto = driver.getTracksCallCount;
        coordinator.setPreferredMaxHeight(null);
        await _flushMicrotasks();
        expect(driver.getTracksCallCount, fetchesBeforeAuto);
        expect(driver.selectedTracks.last, isNull);
      },
    );
  });

  group('VideoQualityCoordinator concurrency, lifecycle, and single-track', () {
    test('applyNow: false does not touch existing driver and applies on next source', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.android,
        isWeb: false,
      );
      final oldDriver = _FakeVideoTrackDriver(tracks: sampleHlsTracks);
      coordinator.onSourceAttached(1, oldDriver);

      coordinator.setPreferredMaxHeight(360, applyNow: false);
      await _flushMicrotasks();
      expect(oldDriver.getTracksCallCount, 0);
      expect(oldDriver.selectedTracks, isEmpty);

      coordinator.onSourceClearing();
      final newDriver = _FakeVideoTrackDriver(tracks: sampleHlsTracks);
      coordinator.onSourceAttached(2, newDriver);
      await _flushMicrotasks();
      expect(oldDriver.selectedTracks, isEmpty);
      expect(newDriver.selectedTracks.map((t) => t?.height), [360]);
    });

    test('applyNow: false invalidates an in-flight getVideoTracks on the old driver', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.android,
        isWeb: false,
      );
      final pendingFetch = Completer<List<VideoTrack>>();
      final oldDriver = _FakeVideoTrackDriver(tracks: sampleHlsTracks)
        ..getTracksCompleter = pendingFetch;
      coordinator.onSourceAttached(1, oldDriver);

      // Start a live quality change whose track fetch has not finished yet.
      coordinator.setPreferredMaxHeight(360);
      await _flushMicrotasks();
      expect(oldDriver.getTracksCallCount, 1);

      // Caller prepares for an upcoming setVideoSource with applyNow: false
      // before onSourceClearing runs; the stale fetch must be discarded.
      coordinator.setPreferredMaxHeight(null, applyNow: false);
      pendingFetch.complete(sampleHlsTracks);
      await _flushMicrotasks();
      expect(oldDriver.selectedTracks, isEmpty);
    });

    test('pending selectVideoTrack does not block caller (avoids Android 5s stall)', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.android,
        isWeb: false,
      );
      final neverCompleting = Completer<void>();
      final driver = _FakeVideoTrackDriver(tracks: sampleHlsTracks)
        ..selectTrackCompleter = neverCompleting;
      coordinator.onSourceAttached(1, driver);

      // Must return synchronously without awaiting neverCompleting.
      coordinator.setPreferredMaxHeight(360);
      await _flushMicrotasks();
      expect(driver.selectedTracks.map((t) => t?.height), [360]);
      neverCompleting.complete();
    });

    test('discards stale getVideoTracks results on newer request, clear, or new generation', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.android,
        isWeb: false,
      );
      final firstFetch = Completer<List<VideoTrack>>();
      final driver1 = _FakeVideoTrackDriver(tracks: sampleHlsTracks)
        ..getTracksCompleter = firstFetch;
      coordinator.onSourceAttached(1, driver1);

      // Start 360p request (paused at getVideoTracks), then supersede with 720p.
      coordinator.setPreferredMaxHeight(360);
      await _flushMicrotasks();
      coordinator.setPreferredMaxHeight(720);
      await _flushMicrotasks();
      expect(driver1.selectedTracks.map((t) => t?.height), [720]);

      // Completing the stale 360p fetch must not overwrite 720p.
      firstFetch.complete(sampleHlsTracks);
      await _flushMicrotasks();
      expect(driver1.selectedTracks.map((t) => t?.height), [720]);

      // Start a request, then clear & attach a new source before fetch resolves.
      final staleSourceFetch = Completer<List<VideoTrack>>();
      driver1.getTracksCompleter = staleSourceFetch;
      coordinator.setPreferredMaxHeight(1080);
      await _flushMicrotasks();

      coordinator.onSourceClearing();
      final driver2 = _FakeVideoTrackDriver(tracks: sampleHlsTracks);
      coordinator.onSourceAttached(2, driver2);
      staleSourceFetch.complete(sampleHlsTracks);
      await _flushMicrotasks();

      expect(driver1.selectedTracks.map((t) => t?.height), [720]);
      expect(driver2.selectedTracks.map((t) => t?.height), [1080]);
    });

    test(
      'skips selectVideoTrack for single-track streams (MP4 fallback)',
      () async {
        final coordinator = VideoQualityCoordinator(
          platformOverride: TargetPlatform.android,
          isWeb: false,
        );
        final singleTrackDriver = _FakeVideoTrackDriver(
          tracks: [_track('0_0', 720, 1500000)],
        );
        coordinator.setPreferredMaxHeight(360, applyNow: false);
        coordinator.onSourceAttached(1, singleTrackDriver);
        await _flushMicrotasks();
        expect(singleTrackDriver.getTracksCallCount, 1);
        expect(singleTrackDriver.selectedTracks, isEmpty);
      },
    );

    test('skips when driver reports track support unavailable', () async {
      final coordinator = VideoQualityCoordinator(
        platformOverride: TargetPlatform.android,
        isWeb: false,
      );
      final unsupportedDriver = _FakeVideoTrackDriver(
        tracks: sampleHlsTracks,
        supported: false,
      );
      coordinator.onSourceAttached(1, unsupportedDriver);
      coordinator.setPreferredMaxHeight(360);
      await _flushMicrotasks();
      expect(unsupportedDriver.getTracksCallCount, 0);
      expect(unsupportedDriver.selectedTracks, isEmpty);
    });
  });
}
