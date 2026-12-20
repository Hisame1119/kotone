import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store_io.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

const _track = YtmTrack(
  videoId: 'store_1',
  title: 'Song',
  artist: 'A',
  durationSeconds: 300,
);

DownloadedTrackRecord _record({
  bool hasLyrics = false,
  int artwork = 0,
  int? durationMs,
  DateTime? downloadedAt,
  YtmTrack track = _track,
}) {
  return DownloadedTrackRecord(
    track: track,
    mimeType: 'audio/mp4',
    audioSizeBytes: 4,
    artworkSizeBytes: artwork,
    artworkMimeType: artwork > 0 ? 'image/jpeg' : null,
    hasLyrics: hasLyrics,
    durationMs: durationMs,
    downloadedAt: downloadedAt ?? DateTime.utc(2026, 12, 18),
  );
}

const _lyrics = LyricsFetchOutcome(
  document: LyricsDocument(
    videoId: 'store_1',
    title: 'Song',
    artist: 'A',
    source: LyricsProviderType.unison,
    syncLevel: LyricsSyncLevel.line,
    lines: [
      LyricsLine(index: 0, startMs: 0, endMs: 1000, spans: [], text: 'line'),
    ],
  ),
  attemptedProviders: ['Unison'],
  fromCache: true,
);

void main() {
  group('saveLyrics', () {
    test('in-memory: saves after track, absent record returns false', () async {
      final store = InMemoryOfflineMediaStore();
      expect(await store.saveLyrics('store_1', _lyrics), isFalse);
      await store.saveTrack(
        record: _record(),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(await store.saveLyrics('store_1', _lyrics), isTrue);
      expect((await store.getRecord('store_1'))!.hasLyrics, isTrue);
      expect(
        (await store.readLyrics('store_1'))!.document.lines.first.text,
        'line',
      );
      await store.deleteTrack('store_1');
      expect(await store.saveLyrics('store_1', _lyrics), isFalse);
      expect(await store.getRecord('store_1'), isNull);
    });

    test(
      'in-memory: saveTrack without lyrics/artwork preserves existing',
      () async {
        final store = InMemoryOfflineMediaStore();
        await store.saveTrack(
          record: _record(hasLyrics: true, artwork: 2),
          audioBytes: Uint8List.fromList([1, 2, 3, 4]),
          artworkBytes: Uint8List.fromList([9, 9]),
          lyricsOutcome: _lyrics,
        );
        await store.saveTrack(
          record: _record(),
          audioBytes: Uint8List.fromList([5, 6, 7, 8]),
        );
        final rec = await store.getRecord('store_1');
        expect(rec!.hasLyrics, isTrue);
        expect(rec.artworkSizeBytes, 2);
        expect(await store.readLyrics('store_1'), isNotNull);
        expect(store.artworkBytesFor('store_1'), [9, 9]);
      },
    );

    test(
      'io: saveLyrics persists, absent returns false, delete wins',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'ytm_store_lyrics',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
        expect(await store.saveLyrics('store_1', _lyrics), isFalse);
        await store.saveTrack(
          record: _record(),
          audioBytes: Uint8List.fromList([1, 2, 3, 4]),
        );
        expect(await store.saveLyrics('store_1', _lyrics), isTrue);
        final reopened = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
        expect((await reopened.getRecord('store_1'))!.hasLyrics, isTrue);
        expect(await reopened.readLyrics('store_1'), isNotNull);
        await reopened.deleteTrack('store_1');
        expect(await reopened.saveLyrics('store_1', _lyrics), isFalse);
        expect(await reopened.getRecord('store_1'), isNull);
      },
    );

    test('io: index save failure rolls back lyrics file and index', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_store_fail');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      await store.saveTrack(
        record: _record(),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
      );
      store.debugFailNextIndexSave = true;
      await expectLater(store.saveLyrics('store_1', _lyrics), throwsStateError);
      expect((await store.getRecord('store_1'))!.hasLyrics, isFalse);
      expect(await store.readLyrics('store_1'), isNull);
      final reopened = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      expect((await reopened.getRecord('store_1'))!.hasLyrics, isFalse);
      expect(await reopened.readLyrics('store_1'), isNull);
    });

    test('io: saveTrack without lyrics/artwork preserves existing', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_store_keep');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      await store.saveTrack(
        record: _record(hasLyrics: true, artwork: 2),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
        artworkBytes: Uint8List.fromList([9, 9]),
        lyricsOutcome: _lyrics,
      );
      await store.saveTrack(
        record: _record(),
        audioBytes: Uint8List.fromList([5, 6, 7, 8]),
      );
      final rec = await store.getRecord('store_1');
      expect(rec!.hasLyrics, isTrue);
      expect(rec.artworkSizeBytes, 2);
      expect(await store.readLyrics('store_1'), isNotNull);
      expect(await store.resolveArtworkUrl('store_1'), isNotNull);
    });

    test(
      'io: saveTrack index failure preserves existing lyrics/artwork/audio',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'ytm_store_keep_fail',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
        await store.saveTrack(
          record: _record(hasLyrics: true, artwork: 2),
          audioBytes: Uint8List.fromList([1, 2, 3, 4]),
          artworkBytes: Uint8List.fromList([9, 9]),
          lyricsOutcome: _lyrics,
        );

        // 保持すべき既存歌詞・ジャケットがある状態で index 保存を失敗させる
        store.debugFailNextIndexSave = true;
        await expectLater(
          store.saveTrack(
            record: _record(),
            audioBytes: Uint8List.fromList([5, 6, 7, 8]),
          ),
          throwsStateError,
        );
        var rec = await store.getRecord('store_1');
        expect(rec!.hasLyrics, isTrue);
        expect(rec.artworkSizeBytes, 2);
        expect(await store.readLyrics('store_1'), isNotNull);
        expect(await store.resolveArtworkUrl('store_1'), isNotNull);
        final audioUrl = await store.resolvePlaybackUrl('store_1');
        expect(audioUrl, isNotNull);
        expect(await File.fromUri(Uri.parse(audioUrl!)).readAsBytes(), [
          1,
          2,
          3,
          4,
        ]);

        // 新しいジャケット・歌詞を渡した保存が失敗しても既存分が残る
        const newLyrics = LyricsFetchOutcome(
          document: LyricsDocument(
            videoId: 'store_1',
            title: 'Song',
            artist: 'A',
            source: LyricsProviderType.unison,
            syncLevel: LyricsSyncLevel.line,
            lines: [
              LyricsLine(
                index: 0,
                startMs: 0,
                endMs: 1000,
                spans: [],
                text: 'new line',
              ),
            ],
          ),
          attemptedProviders: ['Unison'],
          fromCache: true,
        );
        store.debugFailNextIndexSave = true;
        await expectLater(
          store.saveTrack(
            record: _record(hasLyrics: true, artwork: 3),
            audioBytes: Uint8List.fromList([5, 6, 7, 8]),
            artworkBytes: Uint8List.fromList([7, 7, 7]),
            lyricsOutcome: newLyrics,
          ),
          throwsStateError,
        );
        rec = await store.getRecord('store_1');
        expect(rec!.hasLyrics, isTrue);
        expect(rec.artworkSizeBytes, 2);
        expect(
          (await store.readLyrics('store_1'))!.document.lines.first.text,
          'line',
        );
        final artUrl = await store.resolveArtworkUrl('store_1');
        expect(await File.fromUri(Uri.parse(artUrl!)).readAsBytes(), [9, 9]);

        // 再オープンしても既存分が読める
        final reopened = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
        expect((await reopened.getRecord('store_1'))!.hasLyrics, isTrue);
        expect(await reopened.readLyrics('store_1'), isNotNull);
        expect(await reopened.resolveArtworkUrl('store_1'), isNotNull);
      },
    );

    test('web envelope builder preserves lyrics/artwork when omitted', () {
      final first = buildTrackEnvelope(
        record: _record(hasLyrics: true, artwork: 2),
        lyricsOutcome: _lyrics,
        hasArtworkBytes: true,
      );
      final existing = _decode(first);
      final second = _decode(
        buildTrackEnvelope(
          record: _record(),
          existingEnvelope: existing,
          hasArtworkBytes: false,
        ),
      );
      final rec = DownloadedTrackRecord.fromJson(
        Map<String, dynamic>.from(second['record'] as Map),
      );
      expect(rec.hasLyrics, isTrue);
      expect(rec.artworkSizeBytes, 2);
      expect(second['lyrics'], isNotNull);
    });
  });

  group('updateRecordDuration', () {
    test('in-memory: 尺だけを原子的に更新し他を保つ', () async {
      final store = InMemoryOfflineMediaStore();
      await store.saveTrack(
        record: _record(hasLyrics: true, artwork: 2),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
        artworkBytes: Uint8List.fromList([9, 9]),
        lyricsOutcome: _lyrics,
      );
      final ok = await store.updateRecordDuration(
        videoId: 'store_1',
        expectedDownloadedAt: DateTime.utc(2026, 12, 18),
        expectedDurationMs: null,
        expectedDurationSeconds: 300,
        durationMs: 150500,
      );
      expect(ok, isTrue);
      final rec = await store.getRecord('store_1');
      expect(rec!.durationMs, 150500);
      expect(rec.track.durationSeconds, 151);
      expect(rec.hasLyrics, isTrue);
      expect(rec.artworkSizeBytes, 2);
      expect(await store.readLyrics('store_1'), isNotNull);
      expect(store.artworkBytesFor('store_1'), [9, 9]);
      expect(await store.resolvePlaybackUrl('store_1'), isNotNull);
    });

    test('in-memory: 同定情報が合わなければ書かずに false', () async {
      final store = InMemoryOfflineMediaStore();
      await store.saveTrack(
        record: _record(),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
      );
      // 保存日時違い・現行尺違い・削除済みはすべて false
      expect(
        await store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 17),
          expectedDurationMs: null,
          expectedDurationSeconds: 300,
          durationMs: 150000,
        ),
        isFalse,
      );
      expect(
        await store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 18),
          expectedDurationMs: 123000,
          expectedDurationSeconds: 300,
          durationMs: 150000,
        ),
        isFalse,
      );
      expect(
        await store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 18),
          expectedDurationMs: null,
          expectedDurationSeconds: 150,
          durationMs: 150000,
        ),
        isFalse,
      );
      var rec = await store.getRecord('store_1');
      expect(rec!.durationMs, isNull);
      expect(rec.track.durationSeconds, 300);

      // 再保存された記録は古い同定情報では上書きできない
      await store.saveTrack(
        record: _record(
          downloadedAt: DateTime.utc(2026, 12, 19),
          durationMs: 160000,
          track: _track.copyWith(durationSeconds: 160),
        ),
        audioBytes: Uint8List.fromList([5, 6, 7, 8]),
      );
      expect(
        await store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 18),
          expectedDurationMs: null,
          expectedDurationSeconds: 300,
          durationMs: 150000,
        ),
        isFalse,
      );
      rec = await store.getRecord('store_1');
      expect(rec!.durationMs, 160000);

      await store.deleteTrack('store_1');
      expect(
        await store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 19),
          expectedDurationMs: 160000,
          expectedDurationSeconds: 160,
          durationMs: 150000,
        ),
        isFalse,
      );
    });

    test('io: 更新が再オープン後も残り、不一致では書かない', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_store_dur');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      await store.saveTrack(
        record: _record(hasLyrics: true, artwork: 2),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
        artworkBytes: Uint8List.fromList([9, 9]),
        lyricsOutcome: _lyrics,
      );
      expect(
        await store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 18),
          expectedDurationMs: null,
          expectedDurationSeconds: 999,
          durationMs: 150500,
        ),
        isFalse,
      );
      expect(
        await store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 18),
          expectedDurationMs: null,
          expectedDurationSeconds: 300,
          durationMs: 150500,
        ),
        isTrue,
      );
      final reopened = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      final rec = await reopened.getRecord('store_1');
      expect(rec!.durationMs, 150500);
      expect(rec.track.durationSeconds, 151);
      expect(rec.hasLyrics, isTrue);
      expect(await reopened.readLyrics('store_1'), isNotNull);
      expect(await reopened.resolveArtworkUrl('store_1'), isNotNull);
      final audioUrl = await reopened.resolvePlaybackUrl('store_1');
      expect(await File.fromUri(Uri.parse(audioUrl!)).readAsBytes(), [
        1,
        2,
        3,
        4,
      ]);
    });

    test('io: index 保存失敗では尺更新を巻き戻す', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'ytm_store_dur_fail',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      await store.saveTrack(
        record: _record(),
        audioBytes: Uint8List.fromList([1, 2, 3, 4]),
      );
      store.debugFailNextIndexSave = true;
      await expectLater(
        store.updateRecordDuration(
          videoId: 'store_1',
          expectedDownloadedAt: DateTime.utc(2026, 12, 18),
          expectedDurationMs: null,
          expectedDurationSeconds: 300,
          durationMs: 150500,
        ),
        throwsStateError,
      );
      var rec = await store.getRecord('store_1');
      expect(rec!.durationMs, isNull);
      expect(rec.track.durationSeconds, 300);
      final reopened = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      rec = await reopened.getRecord('store_1');
      expect(rec!.durationMs, isNull);
      expect(rec.track.durationSeconds, 300);
    });
  });
  group('PrioritizedSerialQueue', () {
    test(
      'high priority waiting jobs run before low priority, '
      'running job is not interrupted, order within priority is kept',
      () async {
        final queue = PrioritizedSerialQueue();
        final order = <String>[];
        final gate = Completer<void>();
        Future<void> job(String name, {bool high = false, bool gated = false}) {
          return queue.run(() async {
            order.add(name);
            if (gated) await gate.future;
          }, highPriority: high);
        }

        final first = job('image-running', gated: true);
        final low1 = job('image-1');
        final high1 = job('audio-1', high: true);
        final low2 = job('image-2');
        final high2 = job('delete-1', high: true);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(order, ['image-running'], reason: '実行中は止めない・直列');
        gate.complete();
        await Future.wait([first, low1, high1, low2, high2]);
        expect(order, [
          'image-running',
          'audio-1',
          'delete-1',
          'image-1',
          'image-2',
        ]);
      },
    );

    test('failure does not stop the queue', () async {
      final queue = PrioritizedSerialQueue();
      final order = <String>[];
      final failing = queue.run(() async {
        order.add('failing');
        throw StateError('boom');
      }, highPriority: true);
      final next = queue.run(() async {
        order.add('next');
        return 42;
      });
      await expectLater(failing, throwsStateError);
      expect(await next, 42);
      expect(order, ['failing', 'next']);
    });
  });
}

Map<String, dynamic> _decode(String raw) =>
    Map<String, dynamic>.from(jsonDecode(raw) as Map);
