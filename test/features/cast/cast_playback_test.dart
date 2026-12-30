import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/features/cast/data/cast_link.dart';
import 'package:ytm_lyrics_ios/features/cast/domain/cast_models.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_controller.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';

import 'cast_test_support.dart';

void main() {
  final a = song('a'), b = song('b'), c = song('c');

  group('connecting', () {
    castTest('moves a playing song to the TV at the same position', (t) async {
      unawaited(t.player.playQueue([a, b]));
      await t.wait();
      await t.phone.seek(42000);
      await t.connect();

      expect(t.target, PlaybackTarget.cast);
      expect(t.tv.videoId, 'a');
      expect(t.tv.status, 'playing');
      expect(t.tv.sent('load').single['pos'], 42000);
      expect(t.state.isPlaying, isTrue);
      // The same playback goes on, so it is recorded once.
      expect(t.api.history.where((id) => id == 'a').length, lessThan(2));
    });

    castTest('a paused song stays paused until play is pressed', (t) async {
      unawaited(t.player.playQueue([a, b]));
      await t.wait();
      await t.player.togglePlayPause();
      await t.connect();
      expect(t.tv.sent('load'), isEmpty);
      unawaited(t.player.togglePlayPause());
      await t.wait();
      expect(t.tv.videoId, 'a');
      expect(t.tv.status, 'playing');
    });

    castTest('a TV that does not answer leaves the phone playing', (t) async {
      unawaited(t.player.playQueue([a, b]));
      await t.wait();
      t.tv.answers = false;
      await t.connect();
      expect(t.target, PlaybackTarget.connecting);
      expect(t.state.isPlaying, isTrue);
      await t.wait(CastController.connectTimeout);
      expect(t.target, PlaybackTarget.phone);
      expect(t.state.isPlaying, isTrue);
      expect(t.castState.notice?.kind, CastNoticeKind.connectFailed);
      expect(t.tv.sent('load'), isEmpty);
    });

    castTest('cancelling while connecting changes nothing', (t) async {
      unawaited(t.player.playQueue([a, b]));
      await t.wait();
      t.tv.answers = false;
      await t.connect();
      await t.cast.disconnect();
      await t.wait(CastController.connectTimeout);
      expect(t.target, PlaybackTarget.phone);
      expect(t.state.isPlaying, isTrue);
      expect(t.castState.notice, isNull);
    });

    castTest('a cancelled attempt ends at once and does not block the next', (
      t,
    ) async {
      t.tv.answers = false;
      await t.cast.startSearch();
      var ended = false;
      unawaited(t.cast.connect(tvA).then((_) => ended = true));
      await t.wait();
      expect(ended, isFalse);
      await t.cast.disconnect();
      await t.wait(const Duration(milliseconds: 100));
      expect(ended, isTrue);
      t.tv.answers = true;
      await t.connect(tvB);
      expect(t.target, PlaybackTarget.cast);
      expect(t.castState.device, tvB);
    });

    castTest('a device without Cast support is reported', (t) async {
      t.tv.canCast = false;
      await t.cast.startSearch();
      expect(t.castState.available, isFalse);
    });

    castTest('disconnecting pauses the phone at the same position', (t) async {
      await t.playAndConnect([a, b]);
      t.tv.playTo(63000);
      await t.wait(const Duration(milliseconds: 50));
      unawaited(t.cast.disconnect());
      await t.wait();
      expect(t.target, PlaybackTarget.phone);
      expect(t.tv.disconnects.last, isTrue);
      expect(t.state.isPlaying, isFalse);
      expect(t.state.positionMs, closeTo(63000, 500));
      unawaited(t.player.togglePlayPause());
      await t.wait();
      expect(t.state.isPlaying, isTrue);
      expect(t.phone.currentPositionMs, closeTo(63000, 500));
    });
  });

  group('start position (#159)', () {
    castTest('a resumed item starts there on the TV', (t) async {
      await t.playAndConnect([a]);
      // A downloaded copy cannot be used by the TV.
      await t.store.saveTrack(
        record: DownloadedTrackRecord(
          track: b,
          mimeType: 'audio/mp4',
          audioSizeBytes: 3,
          durationMs: 180000,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3]),
      );
      unawaited(t.player.playTrack(b, queue: [b], startPositionMs: 70000));
      await t.wait();
      expect(t.tv.videoId, 'b');
      expect(t.tv.sent('load').last['pos'], 70000);
      expect(t.api.resolved, contains('b'));

      unawaited(t.cast.disconnect());
      await t.wait();
      unawaited(t.player.togglePlayPause());
      await t.wait();
      expect(t.phone.currentPositionMs, closeTo(70000, 1000));

      await t.connect();
      expect(t.tv.sent('load').last['pos'], closeTo(70000, 2000));
    });

    castTest('is kept when the target changes before any sound', (t) async {
      t.api.broken.add('a');
      unawaited(t.player.playTrack(a, queue: [a], startPositionMs: 70000));
      await t.wait();
      expect(t.state.status, PlayerPlaybackStatus.loading);
      t.api.broken.clear();
      await t.connect();
      await t.wait(const Duration(seconds: 2));
      expect(t.tv.videoId, 'a');
      expect(t.tv.sent('load').last['pos'], 70000);
    });
  });

  group('songs', () {
    castTest('the TV gets the next ten songs in order', (t) async {
      final queue = [for (var i = 0; i < 15; i++) song('s$i')];
      await t.playAndConnect(queue);
      await t.wait(const Duration(seconds: 2));
      expect(t.tv.upcomingIds, [for (var i = 1; i <= 10; i++) 's$i']);
    });

    castTest('the phone follows when the TV moves on', (t) async {
      await t.playAndConnect([a, b, c]);
      await t.wait();
      final loads = t.tv.sent('load').length;
      t.tv.finishSong();
      await t.wait();
      expect(t.state.currentIndex, 1);
      expect(t.state.currentTrack?.videoId, 'b');
      expect(t.state.isPlaying, isTrue);
      expect(t.state.lyricsOutcome?.document.videoId, 'b');
      // Nothing was loaded again, and no song was skipped.
      expect(t.tv.sent('load').length, loads);
      expect(t.tv.upcomingIds, ['c']);
    });

    castTest('after the last song playback stops', (t) async {
      await t.playAndConnect([a]);
      t.tv.finishSong();
      await t.wait();
      expect(t.state.currentTrack?.videoId, 'a');
      expect(t.state.isPlaying, isFalse);
      expect(t.tv.sent('load').length, 1);
    });

    castTest(
      'a song that ends before the next one is ready is followed by it',
      (t) async {
        t.api.broken.add('b');
        await t.playAndConnect([a, b]);
        await t.wait();
        expect(t.tv.upcoming, isEmpty);
        t.api.broken.clear();
        t.tv.finishSong();
        await t.wait();
        expect(t.state.currentTrack?.videoId, 'b');
        expect(t.tv.videoId, 'b');
        expect(t.tv.status, 'playing');
      },
    );

    castTest('queue edits reach the TV', (t) async {
      await t.playAndConnect([a, b, c]);
      await t.wait();
      expect(t.tv.upcomingIds, ['b', 'c']);
      t.player.enqueueNext(song('n'));
      await t.wait();
      expect(t.tv.upcomingIds, ['n', 'b', 'c']);
      t.player.addToQueue(song('z'));
      await t.wait();
      expect(t.tv.upcomingIds, ['n', 'b', 'c', 'z']);
      t.player.clearUpcomingQueue();
      await t.wait();
      expect(t.tv.upcomingIds, isNot(contains('b')));
      unawaited(t.player.playTrack(c, queue: [a, b, c]));
      await t.wait();
      expect(t.tv.videoId, 'c');
    });

    castTest('a song prepared in advance is not looked up again', (t) async {
      await t.playAndConnect([a, b, c]);
      await t.wait();
      unawaited(t.player.skipToNext());
      await t.wait();
      expect(t.tv.videoId, 'b');
      expect(t.api.resolved.where((id) => id == 'b').length, 1);
    });

    castTest('a removed song that the TV just started is skipped', (t) async {
      await t.playAndConnect([a, b, c]);
      await t.wait();
      final list = [...t.tv.upcoming];
      unawaited(t.player.playTrack(a, queue: [a, c]));
      await t.wait();
      t.player.enqueueNext(b);
      await t.wait();
      expect(t.tv.upcomingIds, ['b', 'c']);
      expect(list, isNotEmpty);
      final before = [...t.tv.upcoming];
      t.player.clearUpcomingQueue();
      t.player
        ..addToQueue(c)
        ..addToQueue(song('d'));
      final loads = t.tv.sent('load').length;
      // The TV still had the old list when the song ended.
      t.tv.upcoming = before;
      t.tv.finishSong();
      await t.wait();
      // One step from the last song, loaded once: neither 'b' nor a skip to 'd'.
      expect(t.state.currentTrack?.videoId, 'c');
      expect(t.tv.videoId, 'c');
      expect(t.tv.sent('load').length, loads + 1);
      expect(t.api.history, isNot(contains('b')));
      expect(t.tv.upcomingIds, ['d']);
    });

    castTest('repeat one repeats on the TV and is recorded each time', (
      t,
    ) async {
      await t.playAndConnect([a, b]);
      t.player
        ..cycleRepeatMode()
        ..cycleRepeatMode();
      await t.wait();
      expect(t.state.repeatMode, PlayerRepeatMode.one);
      expect(t.tv.loop, isTrue);
      t.tv.finishSong();
      await t.wait();
      expect(t.state.currentTrack?.videoId, 'a');
      expect(t.state.isPlaying, isTrue);
      expect(t.state.positionMs, lessThan(2000));
      t.player.cycleRepeatMode();
      await t.wait();
      expect(t.tv.loop, isFalse);
    });

    castTest('repeat all wraps around', (t) async {
      await t.playAndConnect([a, b], index: 1);
      t.player.cycleRepeatMode();
      await t.wait(const Duration(seconds: 1));
      expect(t.tv.upcomingIds.take(3), ['a', 'b', 'a']);
      expect(t.tv.upcoming.length, castMaxUpcoming);
      t.tv.finishSong();
      await t.wait();
      expect(t.state.currentIndex, 0);
    });

    castTest('explicit songs are left out when hidden', (t) async {
      await t.container.read(hideExplicitProvider.notifier).setEnabled(true);
      await t.playAndConnect([a, song('x', explicit: true), c]);
      await t.wait();
      expect(t.tv.upcomingIds, ['c']);
    });

    castTest('autoplay songs move into the queue as the TV plays them', (
      t,
    ) async {
      t.api.watchNext = [a, song('r1'), song('r2')];
      await t.playAndConnect([a]);
      await t.wait();
      expect(t.tv.upcomingIds, ['r1', 'r2']);
      t.tv.finishSong();
      await t.wait();
      expect(t.state.queue.map((s) => s.videoId), ['a', 'r1']);
      expect(t.state.currentIndex, 1);
      expect(t.state.autoplayTracks.map((s) => s.videoId), contains('r2'));
    });

    castTest('addresses that expire soon are not handed over', (t) async {
      t.api.life = const Duration(minutes: 20);
      await t.playAndConnect([a, b]);
      await t.wait();
      expect(t.tv.videoId, 'a');
      expect(t.tv.upcoming, isEmpty);
    });

    castTest('a broken song is retried once and then reported', (t) async {
      await t.playAndConnect([a, b]);
      t.tv.status = 'error';
      t.tv.report();
      await t.wait();
      expect(t.tv.sent('load').length, 2);
      expect(t.tv.status, 'playing');
      t.tv.status = 'error';
      t.tv.report();
      await t.wait();
      expect(t.tv.sent('load').length, 2);
      expect(t.state.status, PlayerPlaybackStatus.error);
      expect(t.state.errorMessage?.kind, AppMessageKind.castPlaybackFailed);
    });

    castTest('acquisition for the TV persists', (t) async {
      t.api.broken.add('b');
      await t.playAndConnect([a, b]);
      unawaited(t.player.skipToNext());
      await t.wait(const Duration(seconds: 2));
      expect(t.state.status, PlayerPlaybackStatus.loading);
      t.api.broken.clear();
      await t.wait(const Duration(seconds: 3));
      expect(t.tv.videoId, 'b');
      expect(t.state.isPlaying, isTrue);
    });

    castTest('a prepared address is not used again for a retry', (t) async {
      await t.playAndConnect([a, b]);
      await t.wait();
      unawaited(t.player.skipToNext());
      await t.wait();
      expect(t.api.resolved.where((id) => id == 'b').length, 1);
      t.tv.status = 'error';
      t.tv.report();
      await t.wait();
      expect(t.api.resolved.where((id) => id == 'b').length, 2);
      expect(t.tv.status, 'playing');
    });

    castTest('no local address is ever sent', (t) async {
      await t.playAndConnect([a, b, c]);
      await t.wait();
      final items = [
        for (final m in t.tv.sent('load')) m['item']! as Map<String, Object?>,
        for (final m in t.tv.sent('upcoming'))
          for (final i in m['items']! as List) i as Map<String, Object?>,
      ];
      expect(items, isNotEmpty);
      for (final item in items) {
        expect(item['url'], startsWith('https://r1.googlevideo.com/'));
        expect(item.keys, isNot(contains('headers')));
      }
    });
  });

  group('history and downloads', () {
    castTest('each song is recorded once, with the time heard', (t) async {
      await t.playAndConnect([a, b]);
      t.tv.playTo(60000);
      await t.wait(const Duration(milliseconds: 100));
      t.tv.finishSong();
      await t.wait(const Duration(seconds: 2));
      expect(t.api.history, ['a', 'b']);
      final heard = t.api.watched.where((w) => w.$1 == 'a').toList();
      expect(heard, isNotEmpty);
      // Closed at the last position of the old song, not at that of the new.
      expect(heard.last.$3, closeTo(60, 1));
      expect(t.api.watched.where((w) => w.$1 == 'b'), isEmpty);
    });

    castTest('each repeat is recorded', (t) async {
      await t.playAndConnect([a]);
      t.player
        ..cycleRepeatMode()
        ..cycleRepeatMode();
      await t.wait();
      t.tv.finishSong();
      await t.wait();
      expect(t.api.history, ['a', 'a']);
    });

    castTest('a downloaded song is streamed on the TV', (t) async {
      for (final track in [a, b]) {
        await t.store.saveTrack(
          record: DownloadedTrackRecord(
            track: track,
            mimeType: 'audio/mp4',
            audioSizeBytes: 4,
            durationMs: 180000,
            downloadedAt: DateTime.utc(2026),
          ),
          audioBytes: Uint8List.fromList([0, 1, 2, 3]),
        );
      }
      unawaited(t.player.playQueue([a, b]));
      await t.wait();
      expect(t.api.resolved, isEmpty);
      await t.connect();
      await t.wait();
      expect(t.tv.item!['url'], startsWith('https://r1.googlevideo.com/'));
      expect(t.tv.upcomingIds, ['b']);
      unawaited(t.cast.disconnect());
      await t.wait();
      unawaited(t.player.togglePlayPause());
      await t.wait();
      expect(t.phone.lastLoadedUrl, isNot(contains('googlevideo')));
    });
  });

  group('timers and lyrics', () {
    castTest('stopping after this song holds back the rest', (t) async {
      await t.playAndConnect([a, b]);
      await t.wait();
      t.player.setSleepTimerAtTrackEnd();
      await t.wait();
      expect(t.tv.upcoming, isEmpty);
      t.tv.finishSong();
      await t.wait();
      expect(t.state.currentTrack?.videoId, 'a');
      expect(t.state.isPlaying, isFalse);
      expect(t.state.sleepTimerAtTrackEnd, isFalse);
    });

    castTest('the sleep timer also runs on the TV', (t) async {
      await t.playAndConnect([a, b]);
      t.player.setSleepTimer(const Duration(minutes: 10));
      await t.wait();
      expect(t.tv.sent('sleep').last['ms'], closeTo(600000, 2000));
      t.player.clearSleepTimer();
      await t.wait();
      expect(t.tv.sent('sleep').last['ms'], isNull);
    });

    castTest('lyrics of the next songs use the timing of the phone', (t) async {
      final store = t.container.read(lyricsOffsetStoreProvider);
      await store.saveOffsetMs('b', 250);
      await t.playAndConnect([a, b]);
      final settings = t.container.read(lyricsSettingsProvider.notifier);
      await settings.setGlobalOffsetMs(100);
      await t.wait();

      final keyA = t.tv.item!['key']! as String;
      final keyB = t.tv.upcoming.first['key']! as String;
      int offsetOf(String key) {
        final changes = t.tv.sent('offset').where((m) => m['key'] == key);
        return (changes.isEmpty
                ? t.tv.lyricsOf(key)!['offset']
                : changes.last['ms'])!
            as int;
      }

      // The offset inside the lyrics file (700) is not used on the phone, so
      // it must not be used here.
      expect(offsetOf(keyA), 100);
      expect(offsetOf(keyB), 350);
      expect(t.tv.lyricsOf(keyB)!['sync'], 'line');
      await settings.setOffsetMs(-50);
      await t.wait();
      expect(offsetOf(keyA), 50);
      expect(offsetOf(keyB), 350);

      // Video-mode offsets are stored separately and must never alter TV cast
      // offsets (which always play song audio).
      await store.saveVideoOffsetMs('b', -900);
      await settings.setVideoOffsetMs(600);
      await t.wait();
      expect(offsetOf(keyA), 50);
      expect(offsetOf(keyB), 350);
    });

    castTest('each TV keeps its own timing', (t) async {
      await t.playAndConnect([a]);
      await t.cast.setTvOffsetMs(300);
      expect(t.tv.sent('tvOffset').last['ms'], 300);
      unawaited(t.cast.connect(tvB));
      await t.wait();
      expect(t.castState.device, tvB);
      expect(t.castState.tvOffsetMs, 0);
      expect(t.tv.sent('tvOffset').last['ms'], 0);
      unawaited(t.cast.connect(tvA));
      await t.wait();
      expect(t.castState.tvOffsetMs, 300);
      expect(t.tv.sent('tvOffset').last['ms'], 300);
      // The phone is not affected.
      expect(t.container.read(lyricsSettingsProvider).effectiveOffsetMs, 0);
    });
  });

  group('losing the connection', () {
    castTest('locking the phone is not an error and catches up later', (
      t,
    ) async {
      await t.playAndConnect([a, b, c]);
      await t.wait();
      t.cast.onLifecycle(AppLifecycleState.paused);
      t.tv.setLink(CastLinkState.disconnected);
      await t.wait(const Duration(minutes: 1));
      expect(t.target, PlaybackTarget.reconnecting);
      expect(t.castState.notice, isNull);
      expect(t.state.currentTrack?.videoId, 'a');

      t.tv
        ..finishSong()
        ..finishSong()
        ..position = 30000;
      t.cast.onLifecycle(AppLifecycleState.resumed);
      t.tv.setLink(CastLinkState.connected);
      await t.wait();
      expect(t.target, PlaybackTarget.cast);
      expect(t.state.currentTrack?.videoId, 'c');
      expect(t.state.isPlaying, isTrue);
      expect(t.player.currentPlaybackPositionMs, closeTo(30000, 1500));
      expect(t.tv.sent('load').length, 1);
    });

    castTest('the same song goes on after a short lock', (t) async {
      await t.playAndConnect([a, b]);
      await t.wait();
      final recorded = [...t.api.history];
      t.cast.onLifecycle(AppLifecycleState.paused);
      t.tv.setLink(CastLinkState.disconnected);
      await t.wait();
      t.tv.position = 50000;
      t.cast.onLifecycle(AppLifecycleState.resumed);
      t.tv.setLink(CastLinkState.connected);
      await t.wait();
      expect(t.state.currentTrack?.videoId, 'a');
      expect(t.player.currentPlaybackPositionMs, closeTo(50000, 1500));
      expect(t.api.history, recorded);
    });

    castTest('when the list ran out, play goes on with the next song', (
      t,
    ) async {
      final queue = [for (var i = 0; i < 13; i++) song('s$i')];
      await t.playAndConnect(queue);
      await t.wait(const Duration(seconds: 2));
      t.cast.onLifecycle(AppLifecycleState.paused);
      t.tv.setLink(CastLinkState.disconnected);
      await t.wait();
      for (var i = 0; i < 11; i++) {
        t.tv.finishSong();
      }
      t.cast.onLifecycle(AppLifecycleState.resumed);
      t.tv.setLink(CastLinkState.connected);
      await t.wait();
      expect(t.state.currentTrack?.videoId, 's10');
      expect(t.state.isPlaying, isFalse);
      unawaited(t.player.togglePlayPause());
      await t.wait();
      expect(t.state.currentTrack?.videoId, 's11');
      expect(t.tv.videoId, 's11');
      expect(t.state.isPlaying, isTrue);
    });

    castTest('giving up pauses the phone at the last position', (t) async {
      await t.playAndConnect([a, b]);
      t.tv.playTo(70000);
      await t.wait(const Duration(milliseconds: 50));
      t.tv.setLink(CastLinkState.disconnected);
      await t.wait();
      expect(t.target, PlaybackTarget.reconnecting);
      expect(t.state.errorMessage, isNull);
      await t.wait(CastController.reconnectTimeout);
      expect(t.target, PlaybackTarget.phone);
      expect(t.state.isPlaying, isFalse);
      expect(t.state.positionMs, closeTo(70000, 500));
      expect(t.castState.notice?.kind, CastNoticeKind.lost);
      // A late reconnect must not leave the TV playing by itself.
      t.tv.setLink(CastLinkState.connected);
      await t.wait();
      expect(t.tv.state, CastLinkState.disconnected);
    });

    castTest('another phone taking over the TV is left alone', (t) async {
      await t.playAndConnect([a, b]);
      t.tv.setLink(CastLinkState.disconnected);
      await t.wait();
      t.tv.item = {'key': 'other-1', 'dur': 1000, 'url': 'https://x/?id=o'};
      t.tv.setLink(CastLinkState.connected);
      await t.wait();
      expect(t.target, PlaybackTarget.phone);
      expect(t.tv.disconnects.last, isFalse);
      expect(t.tv.item!['key'], 'other-1');
    });

    castTest('a TV that lost its song gets it back', (t) async {
      await t.playAndConnect([a, b]);
      t.tv.playTo(20000);
      await t.wait(const Duration(milliseconds: 50));
      t.tv.setLink(CastLinkState.disconnected);
      t.tv
        ..item = null
        ..status = 'idle';
      await t.wait();
      t.tv.setLink(CastLinkState.connected);
      await t.wait();
      expect(t.target, PlaybackTarget.cast);
      expect(t.tv.videoId, 'a');
      expect(t.tv.sent('load').last['pos'], closeTo(20000, 500));
      expect(t.tv.status, 'playing');
    });
  });

  group('stations', () {
    StationController stations(CastBench t) =>
        t.container.read(stationControllerProvider.notifier);
    PlaybackOwner owner(CastBench t) => t.container.read(playbackOwnerProvider);

    castTest('choosing one asks first, and no keeps the TV playing', (t) async {
      await t.playAndConnect([a, b]);
      unawaited(stations(t).openAndPlay(station));
      await t.wait();
      expect(t.container.read(castStationPromptProvider), isNotNull);
      expect(t.state.isPlaying, isTrue);
      t.container.read(castStationPromptProvider.notifier).answer(false);
      await t.wait();
      expect(t.target, PlaybackTarget.cast);
      expect(owner(t), PlaybackOwner.song);
      expect(t.tv.status, 'playing');
    });

    castTest('yes disconnects and plays it on the phone', (t) async {
      await t.playAndConnect([a, b]);
      unawaited(stations(t).openAndPlay(station));
      await t.wait();
      t.container.read(castStationPromptProvider.notifier).answer(true);
      await t.wait();
      expect(t.target, PlaybackTarget.phone);
      expect(owner(t), PlaybackOwner.station);
      expect(t.phone.lastIsLive, isTrue);
      expect(t.container.read(stationControllerProvider).isPlaying, isTrue);
    });

    castTest('swiping never asks and never starts one', (t) async {
      await t.playAndConnect([a, b]);
      unawaited(stations(t).togglePlayPause());
      await t.wait();
      t.container.read(castStationPromptProvider.notifier).answer(false);
      await t.wait();
      stations(t).onPageChanged(0);
      await t.wait(const Duration(seconds: 1));
      expect(t.container.read(castStationPromptProvider), isNull);
      expect(owner(t), PlaybackOwner.song);
    });

    castTest('connecting while one plays moves the song to the TV', (t) async {
      unawaited(t.player.playQueue([a, b]));
      await t.wait();
      unawaited(stations(t).openAndPlay(station));
      await t.wait();
      expect(owner(t), PlaybackOwner.station);
      await t.connect();
      expect(t.target, PlaybackTarget.cast);
      expect(owner(t), PlaybackOwner.song);
      expect(t.tv.videoId, 'a');
      expect(t.container.read(stationControllerProvider).isActive, isFalse);
    });

    castTest('a failed connection leaves the station playing', (t) async {
      unawaited(stations(t).openAndPlay(station));
      await t.wait();
      t.tv.answers = false;
      await t.connect();
      await t.wait(CastController.connectTimeout);
      expect(owner(t), PlaybackOwner.station);
      expect(t.container.read(stationControllerProvider).isPlaying, isTrue);
    });
  });

  group('external (video) media session (#193)', () {
    castTest('is ignored while the TV plays and works again afterwards', (
      t,
    ) async {
      final routing = t.container.read(audioBackendProvider);
      Future<void> sync() => routing.syncExternalPlayback(
        track: a,
        status: PlayerPlaybackStatus.playing,
        positionMs: 0,
        durationMs: 180000,
        speed: 1,
      );
      final seeks = <int>[];
      final ducks = <bool>[];
      final subs = [
        routing.seekRequestedStream.listen(seeks.add),
        routing.audioDuckingStream.listen(ducks.add),
      ];

      await t.playAndConnect([a]);
      await sync();
      t.phone.simulateRemoteSeekRequest(1000);
      t.phone.simulateAudioDucking(true);
      await t.wait();
      expect(t.phone.externalSyncCallCount, 0);
      expect(seeks, isEmpty);
      expect(ducks, isEmpty);

      unawaited(t.cast.disconnect());
      await t.wait();
      await sync();
      expect(t.phone.externalPlaybackActive, isTrue);
      t.phone.simulateRemoteSeekRequest(2000);
      t.phone.simulateAudioDucking(true);
      await t.wait();
      expect(seeks, [2000]);
      expect(ducks, [true]);

      routing.clearExternalPlayback();
      routing.clearExternalPlayback();
      expect(t.phone.externalPlaybackActive, isFalse);
      for (final sub in subs) {
        unawaited(sub.cancel());
      }
    });
  });
}
