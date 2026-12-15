import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store_io.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

class _FakeDownloadYtmClient implements YtmApiClient {
  int resolveStreamCalls = 0;
  bool returnHlsWithFallback = false;

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(queue: []);

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async => false;

  @override
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield await fetchBrowseTracks(
      browseId,
      params: params,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmAccountInfo?> fetchAccountInfo({
    dynamic overrideCredentials,
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async => const YtmLibraryPage();

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async => false;

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) =>
      watchBrowseTracks(browseId, params: params, cancelToken: cancelToken).map(
        (items) => YtmCollectionPage(
          header: const YtmCollectionHeader(),
          items: items,
          isComplete: false,
        ),
      );

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(name: 'Test Artist');

  @override
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<void> setArtistSubscription(
    String channelId, {
    required bool subscribed,
    CancelToken? cancelToken,
  }) async {
    throw const YtmAuthRequiredException('subscription');
  }

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    resolveStreamCalls++;
    if (returnHlsWithFallback) {
      return YtmStreamInfo(
        videoId: videoId,
        url: 'https://rr1.googlevideo.com/hls/$videoId.m3u8',
        fallbackUrl: 'https://rr1.googlevideo.com/progressive/$videoId.m4a',
        mimeType: 'application/x-mpegURL',
        bitrate: 128000,
        durationSeconds: 200,
        isHls: true,
      );
    }
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://rr1.googlevideo.com/audio/$videoId.m4a',
      mimeType: 'audio/mp4; codecs="mp4a.40.2"',
      bitrate: 128000,
      durationSeconds: 200,
    );
  }
}

class _CountingLyricsProvider implements LyricsProvider {
  int fetchCalls = 0;
  bool returnNull = false;

  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    fetchCalls++;
    if (returnNull) {
      return null;
    }
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      source: LyricsProviderType.unison,
      syncLevel: LyricsSyncLevel.line,
      lines: [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 4000,
          spans: const [],
          text: 'Offline synced line for ${query.title}',
        ),
      ],
    );
  }
}

class _FailingOfflineOnceBackend extends MockAudioBackend {
  int loadAttempts = 0;

  @override
  Future<void> setAudioSource({
    required String url,
    required YtmTrack track,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
  }) async {
    loadAttempts++;
    if (url.startsWith('memory://offline/')) {
      throw StateError('Simulated corrupted offline file');
    }
    await super.setAudioSource(
      url: url,
      track: track,
      headers: headers,
      initialPositionMs: initialPositionMs,
      fallbackUrl: fallbackUrl,
    );
  }
}

class _NoOpTranslationService extends LyricsTranslationService {
  _NoOpTranslationService() : super(dio: Dio());

  @override
  Future<LyricsDocument> enhanceDocument(
    LyricsDocument document, {
    required TranslationTargetLanguage targetLanguage,
    bool generateTranslation = false,
    bool generateTransliteration = false,
    CancelToken? cancelToken,
  }) async => document;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('IoOfflineMediaStore', () {
    test('persists audio, artwork, and lyrics on disk and cleans up on delete/clear', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_offline_test');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      const track = YtmTrack(
        videoId: 'vid_disk_1',
        title: 'Offline Song',
        artist: 'Disk Artist',
        durationSeconds: 185,
      );
      final record = DownloadedTrackRecord(
        track: track,
        mimeType: 'audio/mp4',
        audioSizeBytes: 6,
        artworkSizeBytes: 4,
        artworkMimeType: 'image/jpeg',
        hasLyrics: true,
        downloadedAt: DateTime.utc(2026, 12, 10),
      );
      const lyrics = LyricsFetchOutcome(
        document: LyricsDocument(
          videoId: 'vid_disk_1',
          title: 'Offline Song',
          artist: 'Disk Artist',
          source: LyricsProviderType.unison,
          syncLevel: LyricsSyncLevel.line,
          lines: [
            LyricsLine(
              index: 0,
              startMs: 0,
              endMs: 3000,
              spans: [],
              text: 'Disk lyrics',
            ),
          ],
        ),
        attemptedProviders: ['Unison'],
        fromCache: true,
      );

      await store.saveTrack(
        record: record,
        audioBytes: Uint8List.fromList([1, 2, 3, 4, 5, 6]),
        artworkBytes: Uint8List.fromList([9, 8, 7, 6]),
        lyricsOutcome: lyrics,
      );

      // 別インスタンスで再読み込みしてもファイル・メタデータ・歌詞が復元されること
      final reopened = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      final records = await reopened.listRecords();
      expect(records, hasLength(1));
      expect(records.first.videoId, 'vid_disk_1');
      expect(records.first.totalSizeBytes, 10);

      final audioUrl = await reopened.resolvePlaybackUrl('vid_disk_1');
      final artUrl = await reopened.resolveArtworkUrl('vid_disk_1');
      final savedLyrics = await reopened.readLyrics('vid_disk_1');
      expect(audioUrl, startsWith('file://'));
      expect(artUrl, startsWith('file://'));
      expect(savedLyrics?.document.lines.first.text, 'Disk lyrics');

      await reopened.deleteTrack('vid_disk_1');
      expect(await reopened.listRecords(), isEmpty);
      expect(await reopened.resolvePlaybackUrl('vid_disk_1'), isNull);
    });

    test('serializes concurrent saveTrack calls without index corruption and cleans orphan files on clearAll', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'ytm_offline_concurrent',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      await Future.wait([
        for (var i = 0; i < 4; i++)
          store.saveTrack(
            record: DownloadedTrackRecord(
              track: YtmTrack(
                videoId: 'conc_$i',
                title: 'Track $i',
                artist: 'Haru',
              ),
              mimeType: 'audio/mp4',
              audioSizeBytes: 8,
              downloadedAt: DateTime.utc(2026, 12, 10, 0, i),
            ),
            audioBytes: Uint8List.fromList(List<int>.filled(8, i + 1)),
          ),
      ]);

      final reopened = IoOfflineMediaStore(baseDirectoryOverride: tempDir);
      final list = await reopened.listRecords();
      expect(list.map((e) => e.videoId).toSet(), {
        'conc_0',
        'conc_1',
        'conc_2',
        'conc_3',
      });

      // インデックスに無い孤立ファイルも clearAll で確実に削除されること
      final orphan = File(
        '${tempDir.path}${Platform.pathSeparator}ytm_offline${Platform.pathSeparator}audio${Platform.pathSeparator}orphan.m4a',
      );
      await orphan.writeAsBytes([1, 2, 3]);
      expect(await orphan.exists(), isTrue);

      await reopened.clearAll();
      expect(await reopened.listRecords(), isEmpty);
      expect(await orphan.exists(), isFalse);
    });
  });

  group('DownloadController & offline playback', () {
    test('downloads track with audio/artwork/lyrics, plays offline without network, preserves HTTP artworkUrl, and supports batch/clear', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient()..returnHlsWithFallback = true;
      final lyricsProvider = _CountingLyricsProvider();
      final backend = MockAudioBackend();
      final fetchedUrls = <String>[];

      final container = ProviderContainer(
        overrides: [
          offlineMediaStoreProvider.overrideWithValue(store),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(backend),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(
              providers: [lyricsProvider],
              missCacheTtl: Duration.zero,
            ),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpTranslationService(),
          ),
          downloadBytesFetcherProvider.overrideWithValue((
            String url, {
            Map<String, String> headers = const {},
            CancelToken? cancelToken,
            void Function(int received, int total)? onReceiveProgress,
          }) async {
            fetchedUrls.add(url);
            onReceiveProgress?.call(512, 1024);
            onReceiveProgress?.call(1024, 1024);
            if (url.contains('artwork')) {
              return (
                bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
                contentType: 'image/jpeg',
              );
            }
            return (
              bytes: Uint8List.fromList(List<int>.filled(1024, 7)),
              contentType: 'audio/mp4',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final dl = container.read(downloadControllerProvider.notifier);
      const trackA = YtmTrack(
        videoId: 'dl_a',
        title: 'Starlight Drive',
        artist: 'Haru',
        artworkUrl: 'https://example.com/artwork_a.jpg',
      );
      const trackB = YtmTrack(
        videoId: 'dl_b',
        title: 'Moonbeam',
        artist: 'Haru',
      );
      const albumOnly = YtmTrack(
        videoId: '',
        title: 'Haru Album',
        artist: 'Haru',
        browseId: 'MPREb_haru',
      );

      await dl.downloadTrack(trackA);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final stateAfterA = container.read(downloadControllerProvider);
      expect(stateAfterA.isDownloaded('dl_a'), isTrue);
      expect(stateAfterA.count, 1);
      expect(stateAfterA.totalBytes, 1028);
      // 永続モデルには一時的なオフラインURLではなく元のHTTP URLが維持されること
      expect(
        stateAfterA.downloadedTracks.first.artworkUrl,
        'https://example.com/artwork_a.jpg',
      );
      expect(
        stateAfterA.offlineArtworkUrlFor('dl_a'),
        'memory://offline/artwork/dl_a.jpg',
      );
      // HLS のときは progressive fallbackUrl を優先取得していること
      expect(
        fetchedUrls.any((u) => u.contains('/progressive/dl_a.m4a')),
        isTrue,
      );

      // オフライン再生: ネットワークの resolveAudioStream / lyricsProvider を一切呼ばずに再生・歌詞表示できること
      final callsBeforeOfflinePlay = api.resolveStreamCalls;
      final lyricsCallsBeforeOfflinePlay = lyricsProvider.fetchCalls;
      await container.read(playerControllerProvider.notifier).playTrack(trackA);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(api.resolveStreamCalls, callsBeforeOfflinePlay);
      expect(lyricsProvider.fetchCalls, lyricsCallsBeforeOfflinePlay);
      expect(backend.lastLoadedUrl, 'memory://offline/audio/dl_a.m4a');
      expect(
        container.read(playerControllerProvider).currentTrack?.artworkUrl,
        'https://example.com/artwork_a.jpg',
      );
      expect(
        container
            .read(playerControllerProvider)
            .lyricsOutcome
            ?.document
            .lines
            .first
            .text,
        'Offline synced line for Starlight Drive',
      );

      // 一括ダウンロード: 既存・コレクションを除外して未保存曲のみ追加
      final added = await dl.downloadTracks([trackA, trackB, albumOnly]);
      expect(added, 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(container.read(downloadControllerProvider).count, 2);

      // 個別削除と全削除
      await dl.deleteDownload('dl_a');
      expect(
        container.read(downloadControllerProvider).isDownloaded('dl_a'),
        isFalse,
      );
      expect(container.read(downloadControllerProvider).count, 1);

      await dl.clearAllDownloads();
      expect(container.read(downloadControllerProvider).count, 0);
      expect(formatStorageBytes(1536 * 1024), '1.5 MB');
    });

    test('cancel followed immediately by re-download does not interfere with new task', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient();
      final lyricsProvider = _CountingLyricsProvider();
      final firstAttemptGate = Completer<void>();
      var fetchAttempt = 0;

      final container = ProviderContainer(
        overrides: [
          offlineMediaStoreProvider.overrideWithValue(store),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(
              providers: [lyricsProvider],
              missCacheTtl: Duration.zero,
            ),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpTranslationService(),
          ),
          downloadBytesFetcherProvider.overrideWithValue((
            String url, {
            Map<String, String> headers = const {},
            CancelToken? cancelToken,
            void Function(int received, int total)? onReceiveProgress,
          }) async {
            fetchAttempt++;
            final attempt = fetchAttempt;
            if (attempt == 1) {
              // キャンセル後も非同期処理がしばらく残るレース状況を再現
              await firstAttemptGate.future;
            }
            return (
              bytes: Uint8List.fromList(List<int>.filled(64, attempt)),
              contentType: 'audio/mp4',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final dl = container.read(downloadControllerProvider.notifier);
      const track = YtmTrack(
        videoId: 'dl_race',
        title: 'Race Track',
        artist: 'Haru',
      );

      await dl.downloadTrack(track);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fetchAttempt, 1);

      // 1回目をキャンセルし、完了前に即座に再ダウンロードを要求
      dl.cancelDownload('dl_race');
      await dl.downloadTrack(track);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // 旧タスク終了前は 2 回目が並列起動しないこと
      expect(fetchAttempt, 1);

      // 旧タスクを解放すると 2 回目が起動して正常保存されること
      firstAttemptGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(fetchAttempt, 2);
      expect(
        container.read(downloadControllerProvider).isDownloaded('dl_race'),
        isTrue,
      );
      expect(await store.getRecord('dl_race'), isNotNull);
    });

    test('does not persist empty lyrics and falls back to online stream when offline audio fails', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient();
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
      final backend = _FailingOfflineOnceBackend();

      final container = ProviderContainer(
        overrides: [
          offlineMediaStoreProvider.overrideWithValue(store),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(backend),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(
              providers: [lyricsProvider],
              missCacheTtl: Duration.zero,
            ),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpTranslationService(),
          ),
          downloadBytesFetcherProvider.overrideWithValue((
            String url, {
            Map<String, String> headers = const {},
            CancelToken? cancelToken,
            void Function(int received, int total)? onReceiveProgress,
          }) async {
            return (
              bytes: Uint8List.fromList([1, 2, 3, 4]),
              contentType: 'audio/mp4',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final dl = container.read(downloadControllerProvider.notifier);
      const track = YtmTrack(
        videoId: 'dl_fallback',
        title: 'Fallback Song',
        artist: 'Haru',
      );

      await dl.downloadTrack(track);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 空の歌詞結果はオフライン歌詞として保存されないこと
      final rec = await store.getRecord('dl_fallback');
      expect(rec, isNotNull);
      expect(rec!.hasLyrics, isFalse);
      expect(await store.readLyrics('dl_fallback'), isNull);

      // 後からオンライン歌詞が利用可能になり、オフライン音声が破損していてもオンラインへ自動復旧すること
      lyricsProvider.returnNull = false;
      final streamCallsBefore = api.resolveStreamCalls;
      await container.read(playerControllerProvider.notifier).playTrack(track);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(api.resolveStreamCalls, streamCallsBefore + 1);
      expect(
        backend.lastLoadedUrl,
        'https://rr1.googlevideo.com/audio/dl_fallback.m4a',
      );
      expect(
        container
            .read(playerControllerProvider)
            .lyricsOutcome
            ?.document
            .lines
            .first
            .text,
        'Offline synced line for Fallback Song',
      );
    });
  });
}
