import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/network/network_status.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store_io.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/download_queue_labels.dart';
import 'package:ytm_lyrics_ios/l10n/generated/app_localizations.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/duration_backfill_providers.dart';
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
  int? streamDurationMs;
  Map<String, String> streamHeaders = const {};
  final List<String> resolveOrder = [];
  final Set<String> failResolveIds = {};
  final Set<String> nullResolveIds = {};
  final Set<String> noDurationIds = {};
  Completer<void>? resolveGate;
  final Set<String> resolveGateIds = {};
  int resolveInFlight = 0;
  int resolveMaxInFlight = 0;
  List<YtmTrack> likedSongs = const [];
  List<YtmTrack> playbackHistory = const [];
  List<YtmShelf> libraryShelves = const [];
  Map<String, List<YtmTrack>> browseTracks = const {};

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
  }) async => browseTracks[browseId] ?? const [];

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
      libraryShelves;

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
  }) async => playbackHistory.isEmpty ? null : playbackHistory;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      likedSongs;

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
    resolveOrder.add(videoId);
    resolveInFlight++;
    if (resolveInFlight > resolveMaxInFlight) {
      resolveMaxInFlight = resolveInFlight;
    }
    try {
      final gate = resolveGate;
      if (gate != null &&
          (resolveGateIds.isEmpty || resolveGateIds.contains(videoId))) {
        await gate.future;
      }
      if (failResolveIds.contains(videoId)) {
        throw StateError('resolve failed');
      }
      if (nullResolveIds.contains(videoId)) return null;
      return await _resolveAudioStreamInner(videoId);
    } finally {
      resolveInFlight--;
    }
  }

  Future<YtmStreamInfo?> _resolveAudioStreamInner(String videoId) async {
    if (returnHlsWithFallback) {
      return YtmStreamInfo(
        videoId: videoId,
        url: 'https://rr1.googlevideo.com/hls/$videoId.m3u8',
        fallbackUrl: 'https://rr1.googlevideo.com/progressive/$videoId.m4a',
        mimeType: 'application/x-mpegURL',
        bitrate: 128000,
        durationSeconds: 200,
        isHls: true,
        headers: streamHeaders,
      );
    }
    final noDuration = noDurationIds.contains(videoId);
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://rr1.googlevideo.com/audio/$videoId.m4a',
      mimeType: 'audio/mp4; codecs="mp4a.40.2"',
      bitrate: 128000,
      durationSeconds: noDuration ? null : 200,
      durationMs: noDuration ? null : streamDurationMs,
      headers: streamHeaders,
    );
  }
}

class _TestAuth extends AuthController {
  _TestAuth(this.initial);
  final YtmAuthState initial;

  @override
  YtmAuthState build() => initial;
}

class _CountingLyricsProvider implements LyricsProvider {
  int fetchCalls = 0;
  bool returnNull = false;
  int inFlight = 0;
  int maxInFlight = 0;
  final Map<String, Completer<void>> gates = {};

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
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      final gate = gates[query.videoId];
      if (gate != null) await gate.future;
    } finally {
      inFlight--;
    }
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
    bool isLive = false,
    bool keepExternalPlayback = false,
    bool eagerPlay = false,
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
      isLive: isLive,
      keepExternalPlayback: keepExternalPlayback,
      eagerPlay: eagerPlay,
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

/// saveTrack の途中で止められるストア（音声保存中の境界検証用）。
class _GatedSaveStore extends InMemoryOfflineMediaStore {
  Completer<void>? saveGate;
  bool saveEntered = false;

  @override
  Future<void> saveTrack({
    required DownloadedTrackRecord record,
    required Uint8List audioBytes,
    Uint8List? artworkBytes,
    LyricsFetchOutcome? lyricsOutcome,
  }) async {
    saveEntered = true;
    final gate = saveGate;
    if (gate != null) await gate.future;
    await super.saveTrack(
      record: record,
      audioBytes: audioBytes,
      artworkBytes: artworkBytes,
      lyricsOutcome: lyricsOutcome,
    );
  }
}

/// deleteTrack の途中で止められるストア（記録の順番待ち境界検証用）。
class _GatedDeleteStore extends InMemoryOfflineMediaStore {
  Completer<void>? deleteGate;
  bool deleteEntered = false;

  @override
  Future<void> deleteTrack(String videoId) async {
    deleteEntered = true;
    final gate = deleteGate;
    if (gate != null) await gate.future;
    await super.deleteTrack(videoId);
  }
}

/// 音声・ジャケット取得を曲ごとに止められる取得部品。
/// [cancelAware] のときはキャンセルで即座に失敗し、そうでないときは
/// ゲートが開くまで返らない（キャンセル完了待ちの検証用）。
class _GatedFetcher {
  final List<String> started = [];
  final Map<String, List<Completer<void>>> _gates = {};
  bool cancelAware = false;
  int inFlight = 0;
  int maxInFlight = 0;

  Completer<void> gateNext(String key) {
    final gate = Completer<void>();
    (_gates[key] ??= []).add(gate);
    return gate;
  }

  Future<({Uint8List bytes, String? contentType})> call(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    final isArtwork = url.contains('img.example');
    final id = url
        .split('/')
        .last
        .replaceAll('.m4a', '')
        .replaceAll('.jpg', '');
    if (!isArtwork) {
      started.add(id);
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
    }
    try {
      onReceiveProgress?.call(1, 2);
      final gates = _gates[isArtwork ? 'art:$id' : id];
      if (gates != null && gates.isNotEmpty) {
        final gate = gates.removeAt(0);
        if (cancelAware && cancelToken != null) {
          await Future.any<void>([
            gate.future,
            cancelToken.whenCancel.then<void>((e) => throw e),
          ]);
        } else {
          await gate.future;
        }
      }
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
        );
      }
      return (
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        contentType: isArtwork ? 'image/jpeg' : 'audio/mp4',
      );
    } finally {
      if (!isArtwork) inFlight--;
    }
  }
}

/// Fetcher whose [slow] songs trickle until they are removed from the set.
/// Other songs arrive at once; [steady] ones trickle above the speed limit.
class _TrickleFetcher {
  final Set<String> slow = {};
  final Set<String> steady = {};
  final List<String> started = [];

  int runs(String id) => started.where((e) => e == id).length;

  Future<({Uint8List bytes, String? contentType})> call(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    final isImage = url.contains('img.example');
    final id = url.split('/').last.split('.').first;
    if (!isImage) started.add(id);
    var received = 0;
    Future<void> tick(int bytes) async {
      received += bytes;
      onReceiveProgress?.call(received, -1);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
        );
      }
    }

    final trickled = !isImage && slow.contains(id);
    while (!isImage && slow.contains(id)) {
      await tick(1);
    }
    if (steady.contains(id)) {
      for (var i = 0; i < 40; i++) {
        await tick(10000);
      }
    }
    return (
      bytes: Uint8List(trickled ? 4 : 100000),
      contentType: isImage ? 'image/jpeg' : 'audio/mp4',
    );
  }
}

ProviderContainer _lyricsQueueContainer({
  required OfflineMediaStore store,
  required _CountingLyricsProvider lyricsProvider,
  required DownloadBytesFetcher fetcher,
  _FakeDownloadYtmClient? api,
  NetworkStatus? networkStatus,
}) {
  return ProviderContainer(
    overrides: [
      if (networkStatus != null)
        networkStatusServiceProvider.overrideWithValue(
          FixedNetworkStatusService(networkStatus),
        ),
      onlineCheckerProvider.overrideWithValue(() async => true),
      offlineMediaStoreProvider.overrideWithValue(store),
      ytmInnerTubeClientProvider.overrideWithValue(
        api ?? _FakeDownloadYtmClient(),
      ),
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
      downloadBytesFetcherProvider.overrideWithValue(fetcher),
    ],
  );
}

/// 条件が満たされるまで実時間で待つ（満たされればすぐ返る）。
/// 再試行の連鎖など実時間の処理を待つため、混んだ CI でも足りるよう上限を
/// 長め（約 10 秒）にしている。上限を短くすると CI だけで落ちることがあった。
Future<void> _waitFor(bool Function() condition, {String label = ''}) async {
  for (var i = 0; i < 1000; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('timed out waiting: $label');
}

/// Saved settings with smart downloads on and no refresh due.
Map<String, Object> _smartOnPrefs() => {
  'smart_download_settings_v1': jsonEncode({
    'enabled': true,
    'lastRefreshedAt': DateTime.now().toUtc().toIso8601String(),
  }),
};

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
    test('保存時は一覧メタデータ秒数よりストリーム長を記録する', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient()..streamDurationMs = 150500;
      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          offlineMediaStoreProvider.overrideWithValue(store),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(
              providers: [_CountingLyricsProvider()],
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
              bytes: Uint8List.fromList(List<int>.filled(1024, 7)),
              contentType: 'audio/mp4',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      const track = YtmTrack(
        videoId: 'dl_dur',
        title: 'Duration Song',
        artist: 'Haru',
        durationSeconds: 180,
      );
      await container
          .read(downloadControllerProvider.notifier)
          .downloadTrack(track);
      await _waitFor(
        () => container.read(downloadControllerProvider).isDownloaded('dl_dur'),
        label: 'downloaded',
      );

      final record = await store.getRecord('dl_dur');
      expect(record?.durationMs, 150500);
      expect(record?.track.durationSeconds, 151);
    });

    test('記録の durationMs は JSON 往復し、旧記録では null になる', () {
      const track = YtmTrack(
        videoId: 'dl_json',
        title: 'Json Song',
        artist: 'Haru',
        durationSeconds: 151,
      );
      final record = DownloadedTrackRecord(
        track: track,
        mimeType: 'audio/mp4',
        audioSizeBytes: 10,
        durationMs: 150500,
        downloadedAt: DateTime.utc(2026),
      );
      final restored = DownloadedTrackRecord.fromJson(record.toJson());
      expect(restored.durationMs, 150500);

      final legacyJson = record.toJson()..remove('durationMs');
      expect(DownloadedTrackRecord.fromJson(legacyJson).durationMs, isNull);
    });

    test('downloads track with audio/artwork/lyrics, plays offline without network, preserves HTTP artworkUrl, and supports batch/clear', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient()..returnHlsWithFallback = true;
      final lyricsProvider = _CountingLyricsProvider();
      final backend = MockAudioBackend();
      final fetchedUrls = <String>[];

      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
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
      expect(formatStorageBytes('en', 1536 * 1024), '1.5 MB');
    });

    test('cancel followed immediately by re-download does not interfere with new task', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient();
      final lyricsProvider = _CountingLyricsProvider();
      final firstAttemptGate = Completer<void>();
      var fetchAttempt = 0;

      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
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
          onlineCheckerProvider.overrideWithValue(() async => true),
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

    test('batch download runs strictly one track at a time in order', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient();
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
      var inFlight = 0;
      var maxInFlight = 0;
      final startedOrder = <String>[];
      final gates = <String, Completer<void>>{
        'seq_1': Completer<void>(),
        'seq_2': Completer<void>(),
        'seq_3': Completer<void>(),
      };

      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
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
            final id = gates.keys.firstWhere((k) => url.contains(k));
            startedOrder.add(id);
            inFlight++;
            if (inFlight > maxInFlight) maxInFlight = inFlight;
            try {
              await gates[id]!.future;
              return (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              );
            } finally {
              inFlight--;
            }
          }),
        ],
      );
      addTearDown(container.dispose);

      final dl = container.read(downloadControllerProvider.notifier);
      const tracks = [
        YtmTrack(videoId: 'seq_1', title: 'Track 1', artist: 'Artist'),
        YtmTrack(videoId: 'seq_2', title: 'Track 2', artist: 'Artist'),
        YtmTrack(videoId: 'seq_3', title: 'Track 3', artist: 'Artist'),
      ];

      final added = await dl.downloadTracks(tracks);
      expect(added, 3);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(startedOrder, ['seq_1']);
      expect(maxInFlight, 1);

      gates['seq_1']!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(startedOrder, ['seq_1', 'seq_2']);
      expect(maxInFlight, 1);

      gates['seq_2']!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(startedOrder, ['seq_1', 'seq_2', 'seq_3']);
      expect(maxInFlight, 1);

      gates['seq_3']!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final finalState = container.read(downloadControllerProvider);
      expect(finalState.count, 3);
      expect(finalState.activeTasks, isEmpty);
      expect(maxInFlight, 1);
    });

    test(
      'persists download queue and resumes remaining tracks after app restart',
      () async {
        final store = InMemoryOfflineMediaStore();
        final api1 = _FakeDownloadYtmClient();
        final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
        final track2Gate = Completer<void>();

        final container1 = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(() async => true),
            offlineMediaStoreProvider.overrideWithValue(store),
            ytmInnerTubeClientProvider.overrideWithValue(api1),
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
              if (url.contains('res_2')) {
                await track2Gate.future;
              }
              return (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              );
            }),
          ],
        );

        final dl1 = container1.read(downloadControllerProvider.notifier);
        // 初期ロード完了を待つ
        await Future<void>.delayed(const Duration(milliseconds: 30));

        const tracks = [
          YtmTrack(videoId: 'res_1', title: 'Resume 1', artist: 'Artist'),
          YtmTrack(videoId: 'res_2', title: 'Resume 2', artist: 'Artist'),
          YtmTrack(videoId: 'res_3', title: 'Resume 3', artist: 'Artist'),
        ];
        await dl1.downloadTracks(tracks);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // res_1 は完了し、res_2 が実行中・res_3 が待機中の状態でアプリ終了を模擬
        final midState = container1.read(downloadControllerProvider);
        expect(midState.isDownloaded('res_1'), isTrue);
        expect(midState.isDownloaded('res_2'), isFalse);
        expect(midState.isDownloading('res_2'), isTrue);
        expect(midState.isDownloading('res_3'), isTrue);

        container1.dispose();
        // 進行中だった fetch を解放
        if (!track2Gate.isCompleted) {
          track2Gate.complete();
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // アプリ再起動を模擬（同じ store と SharedPreferences で新コンテナ生成）
        final resumedIds = <String>[];
        final api2 = _FakeDownloadYtmClient();
        final container2 = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(() async => true),
            offlineMediaStoreProvider.overrideWithValue(store),
            ytmInnerTubeClientProvider.overrideWithValue(api2),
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
              if (url.contains('res_1')) resumedIds.add('res_1');
              if (url.contains('res_2')) resumedIds.add('res_2');
              if (url.contains('res_3')) resumedIds.add('res_3');
              return (
                bytes: Uint8List.fromList([5, 6, 7, 8]),
                contentType: 'audio/mp4',
              );
            }),
          ],
        );
        addTearDown(container2.dispose);

        // プロバイダを読むだけで自動再開されること
        container2.read(downloadControllerProvider);
        await Future<void>.delayed(const Duration(milliseconds: 120));

        final afterRestart = container2.read(downloadControllerProvider);
        expect(afterRestart.isDownloaded('res_1'), isTrue);
        expect(afterRestart.isDownloaded('res_2'), isTrue);
        expect(afterRestart.isDownloaded('res_3'), isTrue);
        expect(afterRestart.activeTasks, isEmpty);
        // 完了済みの res_1 は再ダウンロードせず、res_2 -> res_3 の順に再開すること
        expect(resumedIds, ['res_2', 'res_3']);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('download_pending_queue_v1'), isNull);
      },
    );

    test(
      'cancelDownload and clearAllDownloads remove tracks from persisted queue',
      () async {
        final store = InMemoryOfflineMediaStore();
        final api = _FakeDownloadYtmClient();
        final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
        final gate = Completer<void>();

        final container1 = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(() async => true),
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
              await gate.future;
              return (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              );
            }),
          ],
        );

        final dl1 = container1.read(downloadControllerProvider.notifier);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        await dl1.downloadTracks(const [
          YtmTrack(videoId: 'can_1', title: 'Keep 1', artist: 'Artist'),
          YtmTrack(videoId: 'can_2', title: 'Cancel 2', artist: 'Artist'),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // can_2 をキャンセルしてから終了
        dl1.cancelDownload('can_2');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        container1.dispose();
        if (!gate.isCompleted) gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // 再起動後は can_1 のみ再開し、キャンセルした can_2 は再開しないこと
        final fetchedIds = <String>[];
        final container2 = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(() async => true),
            offlineMediaStoreProvider.overrideWithValue(store),
            ytmInnerTubeClientProvider.overrideWithValue(
              _FakeDownloadYtmClient(),
            ),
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
              if (url.contains('can_1')) fetchedIds.add('can_1');
              if (url.contains('can_2')) fetchedIds.add('can_2');
              return (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              );
            }),
          ],
        );
        addTearDown(container2.dispose);

        container2.read(downloadControllerProvider);
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(fetchedIds, ['can_1']);
        expect(
          container2.read(downloadControllerProvider).isDownloaded('can_1'),
          isTrue,
        );
        expect(
          container2.read(downloadControllerProvider).isDownloaded('can_2'),
          isFalse,
        );

        // clearAllDownloads で永続キューも空になること
        await container2
            .read(downloadControllerProvider.notifier)
            .clearAllDownloads();
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('download_pending_queue_v1'), isNull);
      },
    );

    test('smart downloads queues recent, liked, and library collections and protects manual downloads', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient()
        ..playbackHistory = const [
          YtmTrack(videoId: 'sm_rec_1', title: 'Recent 1', artist: 'A'),
        ]
        ..likedSongs = const [
          YtmTrack(videoId: 'sm_like_1', title: 'Liked 1', artist: 'B'),
        ]
        ..libraryShelves = const [
          YtmShelf(
            title: 'Playlists',
            items: [
              YtmTrack(
                videoId: '',
                title: 'Anime Mix',
                artist: 'Hisame',
                browseId: 'VLPL_ANIME',
              ),
            ],
          ),
        ]
        ..browseTracks = const {
          'VLPL_ANIME': [
            YtmTrack(videoId: 'sm_pl_1', title: 'Anime 1', artist: 'C'),
            YtmTrack(videoId: 'sm_pl_2', title: 'Anime 2', artist: 'C'),
          ],
        };
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;

      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          authControllerProvider.overrideWith(
            () => _TestAuth(
              YtmAuthState(
                credentials: YtmAuthCredentials(
                  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
                  sapisid: 'test_sapisid',
                  savedAt: DateTime.utc(2026, 12, 16),
                ),
              ),
            ),
          ),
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
            return (
              bytes: Uint8List.fromList([1, 2, 3, 4]),
              contentType: 'audio/mp4',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final dl = container.read(downloadControllerProvider.notifier);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // 先に手動で 1 曲ダウンロードしておく
      await dl.downloadTrack(
        const YtmTrack(videoId: 'manual_1', title: 'Manual Song', artist: 'M'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // スマートダウンロードをオンにする
      await dl.setSmartDownloadsEnabled(true, maxTracks: 20);
      await Future<void>.delayed(const Duration(milliseconds: 160));

      final state = container.read(downloadControllerProvider);
      expect(state.smartSettings.enabled, isTrue);
      expect(state.smartSettings.maxTracks, 20);
      expect(state.isDownloaded('manual_1'), isTrue);
      expect(state.isDownloaded('sm_rec_1'), isTrue);
      expect(state.isDownloaded('sm_like_1'), isTrue);
      expect(state.isDownloaded('sm_pl_1'), isTrue);
      expect(state.isDownloaded('sm_pl_2'), isTrue);
      expect(state.collections['VLPL_ANIME']?.isSmart, isTrue);
      // 最近再生＋高評価は Offline Mix にまとまる
      expect(state.collections[smartOfflineMixCollectionId]?.trackIds, [
        'sm_rec_1',
        'sm_like_1',
      ]);
      expect(state.smartOwnedTrackIds.contains('manual_1'), isFalse);
      expect(state.standaloneTrackIds, contains('manual_1'));

      // まとまり単位で消しても、他のスマートのまとまりと手動分は残ること
      await dl.deleteSmartCollection('VLPL_ANIME');
      final afterDelete = container.read(downloadControllerProvider);
      expect(afterDelete.isDownloaded('manual_1'), isTrue);
      expect(afterDelete.isDownloaded('sm_rec_1'), isTrue);
      expect(afterDelete.isDownloaded('sm_pl_1'), isFalse);
      expect(afterDelete.collections.containsKey('VLPL_ANIME'), isFalse);
      expect(
        afterDelete.collections.containsKey(smartOfflineMixCollectionId),
        isTrue,
      );
      expect(afterDelete.smartExcludedCollectionIds, contains('VLPL_ANIME'));

      await dl.deleteSmartCollection(smartOfflineMixCollectionId);
      final afterOffline = container.read(downloadControllerProvider);
      expect(afterOffline.isDownloaded('manual_1'), isTrue);
      expect(afterOffline.isDownloaded('sm_rec_1'), isFalse);
      expect(afterOffline.isDownloaded('sm_like_1'), isFalse);
    });
  });

  group('尺の補完と保存時の汚染防止', () {
    ProviderContainer makeContainer({
      required InMemoryOfflineMediaStore store,
      required _FakeDownloadYtmClient api,
      bool online = true,
      bool signedIn = false,
    }) {
      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => online),
          if (signedIn)
            authControllerProvider.overrideWith(
              () => _TestAuth(
                YtmAuthState(
                  credentials: YtmAuthCredentials(
                    rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
                    sapisid: 'test_sapisid',
                    savedAt: DateTime.utc(2026, 12, 16),
                  ),
                ),
              ),
            ),
          offlineMediaStoreProvider.overrideWithValue(store),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(
              providers: [_CountingLyricsProvider()..returnNull = true],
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
      return container;
    }

    Future<void> seedOld(
      InMemoryOfflineMediaStore store,
      String id, {
      int seconds = 300,
    }) {
      return store.saveTrack(
        record: DownloadedTrackRecord(
          track: YtmTrack(
            videoId: id,
            title: 'Song $id',
            artist: 'X',
            durationSeconds: seconds,
          ),
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
    }

    Future<void> waitLoaded(ProviderContainer container) {
      return _waitFor(
        () => container.read(downloadControllerProvider).isLoaded,
        label: 'loaded',
      );
    }

    test('読み込み時に旧記録の尺を補完し状態と記録を更新する', () async {
      final store = InMemoryOfflineMediaStore();
      await seedOld(store, 'old_1');
      await seedOld(store, 'old_2');
      final api = _FakeDownloadYtmClient()..streamDurationMs = 150500;
      final container = makeContainer(store: store, api: api);
      container.read(downloadControllerProvider);
      await waitLoaded(container);
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .items['old_1']
                ?.durationMs ==
            150500,
        label: 'backfilled',
      );
      final state = container.read(downloadControllerProvider);
      expect(state.items['old_1']?.track.durationSeconds, 151);
      expect(state.items['old_2']?.durationMs, 150500);
      expect((await store.getRecord('old_2'))?.durationMs, 150500);
      expect(container.read(downloadedRecordsRevisionProvider), greaterThan(0));
    });

    test('最近再生とピンの曲を優先して補完する', () async {
      final store = InMemoryOfflineMediaStore();
      await seedOld(store, 'old_a');
      await seedOld(store, 'old_b');
      await seedOld(store, 'old_c');
      final api = _FakeDownloadYtmClient();
      final container = makeContainer(store: store, api: api);
      final priority = container.read(
        durationBackfillPriorityProvider.notifier,
      );
      priority.setRecentIds(['old_c']);
      priority.setPinIds(['old_b']);
      container.read(downloadControllerProvider);
      await waitLoaded(container);
      await _waitFor(() => api.resolveOrder.length >= 3, label: 'resolved');
      expect(api.resolveOrder.take(2), containsAll(['old_c', 'old_b']));
      expect(api.resolveOrder.last, 'old_a');
    });

    test('1 回の補完は最大 20 曲で並行 2 件まで', () async {
      final store = InMemoryOfflineMediaStore();
      for (var i = 0; i < 25; i++) {
        await seedOld(store, 'old_$i');
      }
      final api = _FakeDownloadYtmClient();
      final gate = Completer<void>();
      api.resolveGate = gate;
      final container = makeContainer(store: store, api: api);
      container.read(downloadControllerProvider);
      await waitLoaded(container);
      await _waitFor(() => api.resolveOrder.length >= 2, label: 'started');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(api.resolveMaxInFlight, 2);
      expect(api.resolveOrder, hasLength(2));
      gate.complete();
      await _waitFor(() => api.resolveOrder.length >= 20, label: 'capped');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(api.resolveOrder, hasLength(20));
    });

    test('オフラインでは補完を開始しない', () async {
      final store = InMemoryOfflineMediaStore();
      await seedOld(store, 'old_1');
      final api = _FakeDownloadYtmClient();
      final container = makeContainer(store: store, api: api, online: false);
      container.read(downloadControllerProvider);
      await waitLoaded(container);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(api.resolveStreamCalls, 0);
      expect((await store.getRecord('old_1'))?.durationMs, isNull);
    });

    test('補完の失敗と尺なしは暫定のまま残し他は適用する', () async {
      final store = InMemoryOfflineMediaStore();
      await seedOld(store, 'old_fail');
      await seedOld(store, 'old_none');
      await seedOld(store, 'old_ok');
      final api = _FakeDownloadYtmClient()
        ..failResolveIds.add('old_fail')
        ..noDurationIds.add('old_none')
        ..streamDurationMs = 150500;
      final container = makeContainer(store: store, api: api);
      container.read(downloadControllerProvider);
      await waitLoaded(container);
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .items['old_ok']
                ?.durationMs ==
            150500,
        label: 'ok backfilled',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect((await store.getRecord('old_fail'))?.durationMs, isNull);
      expect((await store.getRecord('old_fail'))?.track.durationSeconds, 300);
      expect((await store.getRecord('old_none'))?.durationMs, isNull);
    });

    test('スマート更新時にも補完する', () async {
      final store = InMemoryOfflineMediaStore();
      await seedOld(store, 'old_1');
      final api = _FakeDownloadYtmClient()..streamDurationMs = 150500;
      // 読み込み時の補完を失敗させ、スマート更新で再試行させる
      api.failResolveIds.add('old_1');
      final container = makeContainer(store: store, api: api, signedIn: true);
      final dl = container.read(downloadControllerProvider.notifier);
      await waitLoaded(container);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await store.getRecord('old_1'))?.durationMs, isNull);

      api.failResolveIds.clear();
      await dl.setSmartDownloadsEnabled(true, maxTracks: 20);
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .items['old_1']
                ?.durationMs ==
            150500,
        label: 'smart backfilled',
      );
    });

    test('保存時にストリーム尺が無ければ入口の尺を記録しない', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient()..noDurationIds.add('dl_none');
      final container = makeContainer(store: store, api: api);
      final dl = container.read(downloadControllerProvider.notifier);
      await waitLoaded(container);
      await dl.downloadTrack(
        const YtmTrack(
          videoId: 'dl_none',
          title: 'No Duration',
          artist: 'X',
          durationSeconds: 450,
        ),
      );
      await _waitFor(
        () =>
            container.read(downloadControllerProvider).isDownloaded('dl_none'),
        label: 'downloaded',
      );
      final record = await store.getRecord('dl_none');
      expect(record?.durationMs, isNull);
      expect(record?.track.durationSeconds, isNull);
    });

    test('再保存でストリーム尺が無ければ既存記録の確定尺を引き継ぐ', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _FakeDownloadYtmClient()
        ..noDurationIds.addAll(['dl_keep', 'dl_keep_sec']);
      final container = makeContainer(store: store, api: api);
      final dl = container.read(downloadControllerProvider.notifier);
      await waitLoaded(container);
      // 読み込み後に記録だけがある状態を作り、再保存経路へ入れる
      await store.saveTrack(
        record: DownloadedTrackRecord(
          track: const YtmTrack(
            videoId: 'dl_keep',
            title: 'Keep',
            artist: 'X',
            durationSeconds: 151,
          ),
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          durationMs: 150500,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
      await store.saveTrack(
        record: DownloadedTrackRecord(
          track: const YtmTrack(
            videoId: 'dl_keep_sec',
            title: 'Keep Seconds',
            artist: 'X',
            durationSeconds: 151,
          ),
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
      await dl.downloadTrack(
        const YtmTrack(
          videoId: 'dl_keep',
          title: 'Keep',
          artist: 'X',
          durationSeconds: 450,
        ),
      );
      await dl.downloadTrack(
        const YtmTrack(
          videoId: 'dl_keep_sec',
          title: 'Keep Seconds',
          artist: 'X',
          durationSeconds: 450,
        ),
      );
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .isDownloaded('dl_keep') &&
            container
                .read(downloadControllerProvider)
                .isDownloaded('dl_keep_sec'),
        label: 're-saved',
      );
      var record = await store.getRecord('dl_keep');
      expect(record?.durationMs, 150500);
      expect(record?.track.durationSeconds, 151);
      record = await store.getRecord('dl_keep_sec');
      expect(record?.durationMs, isNull);
      expect(record?.track.durationSeconds, 151);
    });
  });

  group('Lyrics separate queue & artwork-first', () {
    test('slow lyrics do not block audio completion or next track', () async {
      final store = InMemoryOfflineMediaStore();
      final lyricsProvider = _CountingLyricsProvider();
      final gate = Completer<void>();
      lyricsProvider.gates['slow_1'] = gate;
      final container = _lyricsQueueContainer(
        store: store,
        lyricsProvider: lyricsProvider,
        fetcher:
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int, int)? onReceiveProgress,
            }) async {
              onReceiveProgress?.call(4, 4);
              return (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              );
            },
      );
      addTearDown(container.dispose);
      final dl = container.read(downloadControllerProvider.notifier);
      const t1 = YtmTrack(videoId: 'slow_1', title: 'Slow Lyrics', artist: 'A');
      const t2 = YtmTrack(videoId: 'slow_2', title: 'Next', artist: 'A');
      await dl.downloadTracks([t1, t2]);
      await _waitFor(
        () => container.read(downloadControllerProvider).count == 2,
        label: 'both audio saved',
      );
      final mid = container.read(downloadControllerProvider);
      expect(mid.activeTasks, isEmpty);
      expect(mid.lyricsTasks['slow_1']?.status, LyricsTaskStatus.downloading);
      expect(lyricsProvider.maxInFlight, 1);
      gate.complete();
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .items['slow_1']
                ?.hasLyrics ==
            true,
        label: 'lyrics saved',
      );
      await _waitFor(
        () => container.read(downloadControllerProvider).lyricsTasks.isEmpty,
        label: 'lyrics tasks cleared',
      );
      expect(await store.readLyrics('slow_1'), isNotNull);
    });

    test('artwork grace then deadline: audio starts after grace, save not blocked past deadline', () async {
      final prevGrace = downloadArtworkGraceDuration;
      final prevDeadline = downloadArtworkDeadlineDuration;
      downloadArtworkGraceDuration = const Duration(milliseconds: 60);
      downloadArtworkDeadlineDuration = const Duration(milliseconds: 250);
      addTearDown(() {
        downloadArtworkGraceDuration = prevGrace;
        downloadArtworkDeadlineDuration = prevDeadline;
      });
      final store = InMemoryOfflineMediaStore();
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
      DateTime? artworkStartedAt;
      DateTime? audioStartedAt;
      final never = Completer<void>();
      final container = _lyricsQueueContainer(
        store: store,
        lyricsProvider: lyricsProvider,
        fetcher:
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int, int)? onReceiveProgress,
            }) async {
              if (url.contains('artwork')) {
                artworkStartedAt = DateTime.now();
                await never.future;
                return (
                  bytes: Uint8List.fromList([9]),
                  contentType: 'image/jpeg',
                );
              }
              audioStartedAt = DateTime.now();
              return (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              );
            },
      );
      addTearDown(container.dispose);
      final dl = container.read(downloadControllerProvider.notifier);
      const track = YtmTrack(
        videoId: 'art_1',
        title: 'Art',
        artist: 'A',
        artworkUrl: 'https://example.com/artwork_1.jpg',
      );
      final sw = Stopwatch()..start();
      await dl.downloadTrack(track);
      await _waitFor(
        () => container.read(downloadControllerProvider).isDownloaded('art_1'),
        label: 'saved without artwork',
      );
      sw.stop();
      expect(artworkStartedAt, isNotNull);
      expect(
        audioStartedAt!.difference(artworkStartedAt!).inMilliseconds,
        greaterThanOrEqualTo(40),
      );
      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(
        container
            .read(downloadControllerProvider)
            .items['art_1']!
            .artworkSizeBytes,
        0,
      );
    });

    test('retryLyrics only for saved tracks without lyrics; failure stays retryable', () async {
      final store = InMemoryOfflineMediaStore();
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
      final container = _lyricsQueueContainer(
        store: store,
        lyricsProvider: lyricsProvider,
        fetcher:
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int, int)? onReceiveProgress,
            }) async => (
              bytes: Uint8List.fromList([1, 2, 3, 4]),
              contentType: 'audio/mp4',
            ),
      );
      addTearDown(container.dispose);
      final dl = container.read(downloadControllerProvider.notifier);
      const track = YtmTrack(videoId: 'retry_1', title: 'Retry', artist: 'A');
      dl.retryLyrics(track); // unsaved: no-op
      expect(lyricsProvider.fetchCalls, 0);
      await dl.downloadTrack(track);
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .lyricsTasks['retry_1']
                ?.status ==
            LyricsTaskStatus.failed,
        label: 'lyrics failed',
      );
      expect(
        container.read(downloadControllerProvider).isDownloaded('retry_1'),
        isTrue,
      );
      lyricsProvider.returnNull = false;
      dl.retryLyrics(track);
      dl.retryLyrics(track); // duplicate while running: no-op
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .items['retry_1']
                ?.hasLyrics ==
            true,
        label: 'retry saved',
      );
      final calls = lyricsProvider.fetchCalls;
      dl.retryLyrics(track); // already has lyrics: no-op
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(lyricsProvider.fetchCalls, calls);
    });

    test('deleting during lyrics fetch does not resurrect the track', () async {
      final store = InMemoryOfflineMediaStore();
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
      final container = _lyricsQueueContainer(
        store: store,
        lyricsProvider: lyricsProvider,
        fetcher:
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int, int)? onReceiveProgress,
            }) async => (
              bytes: Uint8List.fromList([1, 2, 3, 4]),
              contentType: 'audio/mp4',
            ),
      );
      addTearDown(container.dispose);
      final dl = container.read(downloadControllerProvider.notifier);
      const track = YtmTrack(videoId: 'del_1', title: 'Del', artist: 'A');
      await dl.downloadTrack(track);
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .lyricsTasks['del_1']
                ?.status ==
            LyricsTaskStatus.failed,
        label: 'failed first',
      );
      final gate = Completer<void>();
      lyricsProvider.gates['del_1'] = gate;
      lyricsProvider.returnNull = false;
      dl.retryLyrics(track);
      await _waitFor(
        () =>
            container
                .read(downloadControllerProvider)
                .lyricsTasks['del_1']
                ?.status ==
            LyricsTaskStatus.downloading,
        label: 'retry running',
      );
      await dl.deleteDownload('del_1');
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(
        container.read(downloadControllerProvider).isDownloaded('del_1'),
        isFalse,
      );
      expect(container.read(downloadControllerProvider).lyricsTasks, isEmpty);
      expect(await store.getRecord('del_1'), isNull);
      expect(await store.readLyrics('del_1'), isNull);
    });

    test(
      'restart does not auto-refetch lyrics (refetch at playback)',
      () async {
        final store = InMemoryOfflineMediaStore();
        const eligible = YtmTrack(
          videoId: 'rst_1',
          title: 'Eligible',
          artist: 'A',
        );
        await store.saveTrack(
          record: DownloadedTrackRecord(
            track: eligible,
            mimeType: 'audio/mp4',
            audioSizeBytes: 4,
            hasLyrics: false,
            downloadedAt: DateTime.utc(2026, 12, 18),
          ),
          audioBytes: Uint8List.fromList([1, 2, 3, 4]),
        );
        SharedPreferences.setMockInitialValues({
          'download_pending_lyrics_queue_v1': jsonEncode([eligible.toJson()]),
        });
        final lyricsProvider = _CountingLyricsProvider();
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: lyricsProvider,
          fetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int, int)? onReceiveProgress,
              }) async => (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              ),
        );
        addTearDown(container.dispose);
        container.read(downloadControllerProvider);
        await _waitFor(
          () => container.read(downloadControllerProvider).isLoaded,
          label: 'loaded',
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(container.read(downloadControllerProvider).lyricsTasks, isEmpty);
        expect(lyricsProvider.fetchCalls, 0);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('download_pending_lyrics_queue_v1'), isNull);
      },
    );
    test(
      'lyrics completing during audio save are flushed after save',
      () async {
        final store = _GatedSaveStore();
        final saveGate = Completer<void>();
        store.saveGate = saveGate;
        final lyricsProvider = _CountingLyricsProvider();
        final lyricsGate = Completer<void>();
        lyricsProvider.gates['save_race_1'] = lyricsGate;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: lyricsProvider,
          fetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int, int)? onReceiveProgress,
              }) async => (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              ),
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        const track = YtmTrack(
          videoId: 'save_race_1',
          title: 'Save Race',
          artist: 'A',
        );
        await dl.downloadTrack(track);
        await _waitFor(() => store.saveEntered, label: 'audio save entered');
        // 音声保存中（items 登録前）に歌詞を完了させる
        lyricsGate.complete();
        await _waitFor(
          () => container.read(downloadControllerProvider).lyricsTasks.isEmpty,
          label: 'lyrics held during save',
        );
        expect(
          container
              .read(downloadControllerProvider)
              .isDownloaded('save_race_1'),
          isFalse,
        );
        saveGate.complete();
        await _waitFor(
          () =>
              container
                  .read(downloadControllerProvider)
                  .items['save_race_1']
                  ?.hasLyrics ==
              true,
          label: 'held lyrics flushed',
        );
        expect(await store.readLyrics('save_race_1'), isNotNull);
        expect(container.read(downloadControllerProvider).lyricsTasks, isEmpty);
      },
    );

    test(
      're-download with lyrics task running reaches terminal state',
      () async {
        final store = InMemoryOfflineMediaStore();
        final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: lyricsProvider,
          fetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int, int)? onReceiveProgress,
              }) async => (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              ),
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        const track = YtmTrack(
          videoId: 'redl_1',
          title: 'Re-download',
          artist: 'A',
        );
        await dl.downloadTrack(track);
        await _waitFor(
          () =>
              container
                  .read(downloadControllerProvider)
                  .lyricsTasks['redl_1']
                  ?.status ==
              LyricsTaskStatus.failed,
          label: 'first lyrics failed',
        );
        // 歌詞再取得を実行中にしてから削除＋再ダウンロードする
        final gate = Completer<void>();
        lyricsProvider.gates['redl_1'] = gate;
        lyricsProvider.returnNull = false;
        dl.retryLyrics(track);
        await _waitFor(
          () =>
              container
                  .read(downloadControllerProvider)
                  .lyricsTasks['redl_1']
                  ?.status ==
              LyricsTaskStatus.downloading,
          label: 'retry running',
        );
        await dl.deleteDownload('redl_1');
        await dl.downloadTrack(track);
        await _waitFor(
          () =>
              container.read(downloadControllerProvider).isDownloaded('redl_1'),
          label: 're-downloaded',
        );
        gate.complete();
        await _waitFor(
          () =>
              container
                  .read(downloadControllerProvider)
                  .items['redl_1']
                  ?.hasLyrics ==
              true,
          label: 'new lyrics saved',
        );
        await _waitFor(
          () => container.read(downloadControllerProvider).lyricsTasks.isEmpty,
          label: 'lyrics task terminal',
        );
        expect(await store.readLyrics('redl_1'), isNotNull);
      },
    );

    test(
      'artwork grace expiry advances to 10% and unknown length holds it',
      () async {
        final prevGrace = downloadArtworkGraceDuration;
        final prevDeadline = downloadArtworkDeadlineDuration;
        downloadArtworkGraceDuration = const Duration(milliseconds: 60);
        downloadArtworkDeadlineDuration = const Duration(milliseconds: 250);
        addTearDown(() {
          downloadArtworkGraceDuration = prevGrace;
          downloadArtworkDeadlineDuration = prevDeadline;
        });
        final store = InMemoryOfflineMediaStore();
        final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
        final never = Completer<void>();
        final audioGate = Completer<void>();
        var audioStarted = false;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: lyricsProvider,
          fetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int, int)? onReceiveProgress,
              }) async {
                if (url.contains('artwork')) {
                  await never.future;
                  return (
                    bytes: Uint8List.fromList([9]),
                    contentType: 'image/jpeg',
                  );
                }
                audioStarted = true;
                // Content-Length 不明（total <= 0）
                onReceiveProgress?.call(2, -1);
                await audioGate.future;
                onReceiveProgress?.call(4, -1);
                return (
                  bytes: Uint8List.fromList([1, 2, 3, 4]),
                  contentType: 'audio/mp4',
                );
              },
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        const track = YtmTrack(
          videoId: 'grace_1',
          title: 'Grace',
          artist: 'A',
          artworkUrl: 'https://example.com/artwork_grace.jpg',
        );
        await dl.downloadTrack(track);
        await _waitFor(() => audioStarted, label: 'audio started');
        // 猶予切れで 10% へ進み、長さ不明の受信中はそこに留まる
        expect(
          container
              .read(downloadControllerProvider)
              .activeTasks['grace_1']
              ?.progress,
          0.10,
        );
        audioGate.complete();
        await _waitFor(
          () => container
              .read(downloadControllerProvider)
              .isDownloaded('grace_1'),
          label: 'saved after unknown length',
        );
      },
    );

    test('single manual interrupts running smart and runs before waiting collection manual', () async {
      final store = InMemoryOfflineMediaStore();
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
      final gates = <String, Completer<void>>{};
      final started = <String>[];
      final container = _lyricsQueueContainer(
        store: store,
        lyricsProvider: lyricsProvider,
        fetcher:
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int, int)? onReceiveProgress,
            }) async {
              final id = url.split('/').last.replaceAll('.m4a', '');
              started.add(id);
              final gate = gates[id];
              if (gate != null) await gate.future;
              return (
                bytes: Uint8List.fromList([1, 2, 3, 4]),
                contentType: 'audio/mp4',
              );
            },
      );
      addTearDown(container.dispose);
      final dl = container.read(downloadControllerProvider.notifier);
      YtmTrack tr(String id) => YtmTrack(videoId: id, title: id, artist: 'A');
      gates['smart_1'] = Completer<void>();
      await dl.downloadTracks([
        tr('smart_1'),
        tr('smart_2'),
      ], priority: DownloadPriority.smart);
      await _waitFor(() => started.contains('smart_1'), label: 'smart1');
      // 待機中スマートを手動で昇格し、新規手動も投入する。
      await dl.downloadTrack(tr('smart_2'));
      await dl.downloadTracks([tr('manual_1')]);
      // スマート投入では手動は降格しない。
      await dl.downloadTracks([
        tr('manual_1'),
      ], priority: DownloadPriority.smart);
      final state = container.read(downloadControllerProvider);
      expect(
        state.activeTasks['smart_2']?.priority,
        DownloadPriority.singleManual,
      );
      expect(state.activeTasks['manual_1']?.priority, DownloadPriority.manual);
      // 実行中スマートは失敗にならず待機へ戻る。取得部品はキャンセルを
      // 見ないため、旧実行が終わるまで単曲は開始しない。
      expect(state.activeTasks['smart_1']?.status, DownloadTaskStatus.queued);
      expect(state.activeTasks['smart_1']?.progress, 0.0);
      gates['smart_1']!.complete();
      await _waitFor(
        () => container.read(downloadControllerProvider).count == 3,
        label: 'all downloaded',
      );
      // 単曲手動 → まとまり手動 → 戻したスマートの順で再開する。
      expect(started, ['smart_1', 'smart_2', 'manual_1', 'smart_1']);
    });

    test('old persisted queue infers priority from ownership', () async {
      final store = InMemoryOfflineMediaStore();
      final lyricsProvider = _CountingLyricsProvider()..returnNull = true;
      YtmTrack tr(String id) => YtmTrack(videoId: id, title: id, artist: 'A');
      final gate = Completer<void>();
      SharedPreferences.setMockInitialValues({
        'download_pending_queue_v1': jsonEncode([
          tr('old_smart').toJson(),
          tr('old_manual').toJson(),
          tr('old_collection').toJson(),
        ]),
        'downloads_standalone_track_ids_v1': ['old_manual'],
        'download_collections_v1': jsonEncode([
          DownloadedCollectionRecord.withTracks(
            id: 'VLPL_OLD',
            title: 'Old',
            isPlaylist: true,
            tracks: [tr('old_collection')],
            downloadedAt: DateTime.utc(2026, 12, 18),
          ).toJson(),
        ]),
      });
      final container = _lyricsQueueContainer(
        store: store,
        lyricsProvider: lyricsProvider,
        fetcher:
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int, int)? onReceiveProgress,
            }) async {
              await gate.future;
              return (bytes: Uint8List.fromList([1]), contentType: 'audio/mp4');
            },
      );
      addTearDown(container.dispose);
      container.read(downloadControllerProvider);
      await _waitFor(
        () => container.read(downloadControllerProvider).isLoaded,
        label: 'loaded',
      );
      final tasks = container.read(downloadControllerProvider).activeTasks;
      expect(tasks['old_smart']?.priority, DownloadPriority.smart);
      expect(tasks['old_manual']?.priority, DownloadPriority.singleManual);
      expect(tasks['old_collection']?.priority, DownloadPriority.manual);
      gate.complete();
    });

    test('new persisted queue format round-trips priority and order', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs());
      YtmTrack tr(String id) => YtmTrack(videoId: id, title: id, artist: 'A');
      final gate = Completer<void>();
      DownloadBytesFetcher gatedFetcher() =>
          (
            String url, {
            Map<String, String> headers = const {},
            CancelToken? cancelToken,
            void Function(int, int)? onReceiveProgress,
          }) async {
            await gate.future;
            return (
              bytes: Uint8List.fromList([1, 2, 3]),
              contentType: 'audio/mp4',
            );
          };

      // 1つ目のコンテナでスマート実行中＋待機（スマート/手動/スマート）を
      // 作り、新形式で永続化されるまで待つ。
      final first = _lyricsQueueContainer(
        store: InMemoryOfflineMediaStore(),
        lyricsProvider: _CountingLyricsProvider()..returnNull = true,
        fetcher: gatedFetcher(),
      );
      final dl = first.read(downloadControllerProvider.notifier);
      await dl.downloadTracks([
        tr('smart_a'),
        tr('smart_b'),
      ], priority: DownloadPriority.smart);
      await dl.downloadTracks([tr('manual_c')]);
      await dl.downloadTracks([
        tr('smart_d'),
      ], priority: DownloadPriority.smart);

      List<dynamic>? persisted;
      for (var i = 0; i < 200; i++) {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString('download_pending_queue_v1');
        if (raw != null) {
          final decoded = jsonDecode(raw) as List<dynamic>;
          if (decoded.length == 4) {
            persisted = decoded;
            break;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(persisted, isNotNull, reason: 'pending queue persisted');
      final persistedEntries = [
        for (final e in persisted!)
          ((e as Map)['track']['videoId'] as String, e['priority'] as String),
      ];
      expect([
        for (final e in persisted) (e as Map)['sequence'],
      ], everyElement(isA<int>()));
      expect(persistedEntries, [
        ('smart_a', 'smart'),
        ('smart_b', 'smart'),
        ('manual_c', 'manual'),
        ('smart_d', 'smart'),
      ]);
      first.dispose();

      // 2つ目のコンテナ（再起動相当）で復元し、順序と優先度が
      // そのまま戻ること、手動が先に実行されることを確認する。
      final started = <String>[];
      final secondGate = Completer<void>();
      final second = _lyricsQueueContainer(
        store: InMemoryOfflineMediaStore(),
        lyricsProvider: _CountingLyricsProvider()..returnNull = true,
        fetcher:
            (
              String url, {
              Map<String, String> headers = const {},
              CancelToken? cancelToken,
              void Function(int, int)? onReceiveProgress,
            }) async {
              started.add(url.split('/').last.replaceAll('.m4a', ''));
              await secondGate.future;
              return (
                bytes: Uint8List.fromList([1, 2, 3]),
                contentType: 'audio/mp4',
              );
            },
      );
      addTearDown(second.dispose);
      second.read(downloadControllerProvider);
      await _waitFor(
        () => second.read(downloadControllerProvider).isLoaded,
        label: 'restored loaded',
      );
      final tasks = second.read(downloadControllerProvider).activeTasks;
      expect(tasks.keys.toList(), [
        'smart_a',
        'smart_b',
        'manual_c',
        'smart_d',
      ]);
      expect(tasks['smart_a']?.priority, DownloadPriority.smart);
      expect(tasks['smart_b']?.priority, DownloadPriority.smart);
      expect(tasks['manual_c']?.priority, DownloadPriority.manual);
      expect(tasks['smart_d']?.priority, DownloadPriority.smart);
      await _waitFor(() => started.isNotEmpty, label: 'restored started');
      expect(started.first, 'manual_c');
      secondGate.complete();
      // 1つ目の実行中ダウンロードは破棄済みコンテナのものなので、
      // ゲートは開けずに残す（再起動で消えたプロセス相当）。
    });

    test('offline mix artwork always resolves to generated tile', () {
      const state = DownloadsState(
        offlineImageUrls: {
          'collection:smart:offline-mix': 'file:///saved-jacket.jpg',
        },
      );
      expect(
        state.offlineCollectionImageUrlFor(smartOfflineMixCollectionId),
        downloadMixArtworkAsset,
      );
      expect(
        state.collectionArtworkUrlFor(
          smartOfflineMixCollectionId,
          onlineArtworkUrl: 'https://example.com/a.jpg',
          memberArtworkUrls: const ['https://example.com/b.jpg'],
        ),
        downloadMixArtworkAsset,
      );
      expect(
        state.collectionArtworkUrlFor(
          'VLPL_X',
          onlineArtworkUrl: 'https://example.com/a.jpg',
        ),
        'https://example.com/a.jpg',
      );
    });
    group('手動優先とキュー可視化（段階B1）', () {
      YtmTrack tr(String id, {String? artworkUrl}) =>
          YtmTrack(videoId: id, title: id, artist: 'A', artworkUrl: artworkUrl);

      test('割り込み: スマートは待機へ戻り単曲が先に開始し同時実行しない', () async {
        final fetcher = _GatedFetcher()..cancelAware = true;
        final lyrics = _CountingLyricsProvider()..returnNull = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: lyrics,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        final smartGate = fetcher.gateNext('smart_1');
        await dl.downloadTracks([
          tr('smart_1'),
          tr('smart_2'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => fetcher.started.contains('smart_1'),
          label: 'smart',
        );
        await dl.downloadTracks([tr('collection_1')]);
        expect(state().activeTasks['smart_1']?.progress, greaterThan(0.4));

        await dl.downloadTrack(tr('single_1'));
        // 割り込み直後: スマートは待機・進捗0・失敗でなく、歌詞は破棄済み
        final returned = state().activeTasks['smart_1']!;
        expect(returned.status, DownloadTaskStatus.queued);
        expect(returned.progress, 0.0);
        expect(returned.phase, DownloadPhase.normal);
        expect(returned.audioReceived, isFalse);
        expect(returned.errorMessage, isNull);
        expect(state().lyricsTasks.containsKey('smart_1'), isFalse);
        expect(state().standaloneTrackIds, contains('single_1'));
        // 実効順序: 単曲1番目、まとまり2番目、戻したスマートが
        // 待機スマートより先
        expect(
          [for (final e in state().downloadQueue) e.track.videoId],
          ['single_1', 'collection_1', 'smart_1', 'smart_2'],
        );
        // キャンセルが即完了する取得部品では単曲が既に実行中のこともある。
        // その場合も待機順序はまとまり→戻したスマート→待機スマート。
        expect(
          [for (final e in state().downloadQueue) e.waitingPosition],
          anyOf([
            [1, 2, 3, 4],
            [null, 1, 2, 3],
          ]),
        );
        smartGate.complete();
        await _waitFor(() => state().count == 4, label: 'all downloaded');
        expect(fetcher.started, [
          'smart_1',
          'single_1',
          'collection_1',
          'smart_1',
          'smart_2',
        ]);
        expect(fetcher.maxInFlight, 1, reason: '同時実行は1曲だけ');
      });

      test('割り込み待ち中に単曲をキャンセルしてもスマートが再開する', () async {
        final fetcher = _GatedFetcher();
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        final smartGate = fetcher.gateNext('smart_1');
        await dl.downloadTracks([
          tr('smart_1'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => fetcher.started.contains('smart_1'),
          label: 'smart',
        );
        await dl.downloadTrack(tr('single_1'));
        // 取得部品がキャンセル完了まで返らない間、単曲は開始しない
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(fetcher.started, ['smart_1']);
        dl.cancelDownload('single_1');
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(fetcher.started, ['smart_1'], reason: '旧実行の完了前に再開しない');
        smartGate.complete();
        await _waitFor(() => state().isDownloaded('smart_1'), label: 'resumed');
        expect(fetcher.started, ['smart_1', 'smart_1']);
        expect(state().isDownloaded('single_1'), isFalse);
        expect(fetcher.maxInFlight, 1);
      });

      test('保存局面では割り込まず完了直後に単曲が開始する', () async {
        final fetcher = _GatedFetcher();
        final store = _GatedSaveStore()..saveGate = Completer<void>();
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([
          tr('smart_1'),
        ], priority: DownloadPriority.smart);
        await _waitFor(() => store.saveEntered, label: 'saving');
        final saving = state().activeTasks['smart_1']!;
        expect(saving.audioReceived, isTrue);
        expect(saving.phase, DownloadPhase.saving);

        await dl.downloadTrack(tr('single_1'));
        expect(
          state().activeTasks['smart_1']?.status,
          DownloadTaskStatus.downloading,
        );
        expect(state().queueEntryFor('single_1')?.waitingPosition, 1);
        expect(fetcher.started, ['smart_1']);
        store.saveGate!.complete();
        await _waitFor(() => state().count == 2, label: 'both downloaded');
        expect(fetcher.started, ['smart_1', 'single_1']);
      });

      test('ジャケット待ち（受信完了後）では割り込まない', () async {
        final prevGrace = downloadArtworkGraceDuration;
        final prevDeadline = downloadArtworkDeadlineDuration;
        downloadArtworkGraceDuration = const Duration(milliseconds: 30);
        downloadArtworkDeadlineDuration = const Duration(seconds: 5);
        addTearDown(() {
          downloadArtworkGraceDuration = prevGrace;
          downloadArtworkDeadlineDuration = prevDeadline;
        });
        final fetcher = _GatedFetcher();
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        final artworkGate = fetcher.gateNext('art:smart_1');
        await dl.downloadTracks([
          tr('smart_1', artworkUrl: 'https://img.example/smart_1.jpg'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => state().activeTasks['smart_1']?.phase == DownloadPhase.artwork,
          label: 'artwork phase',
        );
        expect(state().activeTasks['smart_1']?.audioReceived, isTrue);
        await dl.downloadTrack(tr('single_1'));
        expect(
          state().activeTasks['smart_1']?.status,
          DownloadTaskStatus.downloading,
        );
        expect(fetcher.started, ['smart_1']);
        artworkGate.complete();
        await _waitFor(() => state().count == 2, label: 'both downloaded');
        expect(fetcher.started, ['smart_1', 'single_1']);
      });

      test('まとまり手動実行中は割り込まず単曲が残りの先頭になる', () async {
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        final gate = fetcher.gateNext('collection_1');
        await dl.downloadTracks([tr('collection_1'), tr('collection_2')]);
        await dl.downloadTracks([
          tr('smart_1'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => fetcher.started.contains('collection_1'),
          label: 'collection running',
        );
        await dl.downloadTrack(tr('single_1'));
        expect(
          state().activeTasks['collection_1']?.status,
          DownloadTaskStatus.downloading,
        );
        expect(
          [for (final e in state().downloadQueue) e.track.videoId],
          ['collection_1', 'single_1', 'collection_2', 'smart_1'],
        );
        expect(state().queueEntryFor('collection_1')?.waitingPosition, isNull);
        expect(state().queueEntryFor('single_1')?.waitingPosition, 1);
        gate.complete();
        await _waitFor(() => state().count == 4, label: 'all downloaded');
        expect(fetcher.started, [
          'collection_1',
          'single_1',
          'collection_2',
          'smart_1',
        ]);
      });

      test('遷移表: 待機・実行中の昇格と降格しない投入', () async {
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);
        DownloadPriority? priorityOf(String id) =>
            state().activeTasks[id]?.priority;

        final gate = fetcher.gateNext('blocker');
        await dl.downloadTracks([tr('blocker')]);
        await _waitFor(
          () => fetcher.started.contains('blocker'),
          label: 'blocker',
        );
        await dl.downloadTracks([
          tr('waiting_smart'),
          tr('waiting_collection'),
        ], priority: DownloadPriority.smart);
        // 待機スマート → まとまり手動 → 単曲手動
        await dl.downloadTracks([tr('waiting_smart')]);
        expect(priorityOf('waiting_smart'), DownloadPriority.manual);
        await dl.downloadTrack(tr('waiting_smart'));
        expect(priorityOf('waiting_smart'), DownloadPriority.singleManual);
        // 待機スマート（まとまり投入前）→ 単曲手動
        await dl.downloadTrack(tr('waiting_collection'));
        expect(priorityOf('waiting_collection'), DownloadPriority.singleManual);
        // スマート・まとまり投入では単曲を降格しない
        await dl.downloadTracks([
          tr('waiting_smart'),
        ], priority: DownloadPriority.smart);
        await dl.downloadTracks([tr('waiting_smart')]);
        expect(priorityOf('waiting_smart'), DownloadPriority.singleManual);
        gate.complete();
        await _waitFor(() => state().count == 3, label: 'waiting downloaded');

        // 実行中スマート（同曲）→ まとまり手動へ昇格し再起動しない。
        // その後の単曲押下では優先度はそのまま、印だけ付く。
        final smartGate = fetcher.gateNext('running_smart');
        await dl.downloadTracks([
          tr('running_smart'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => fetcher.started.contains('running_smart'),
          label: 'running smart',
        );
        await dl.downloadTracks([tr('running_smart')]);
        expect(priorityOf('running_smart'), DownloadPriority.manual);
        await dl.downloadTrack(tr('running_smart'));
        expect(priorityOf('running_smart'), DownloadPriority.manual);
        expect(state().standaloneTrackIds, contains('running_smart'));
        smartGate.complete();
        await _waitFor(
          () => state().isDownloaded('running_smart'),
          label: 'running smart saved',
        );
        expect(
          fetcher.started.where((id) => id == 'running_smart'),
          hasLength(1),
        );

        // 実行中スマート（同曲）→ 単曲手動へ昇格し再起動しない
        final smartGate2 = fetcher.gateNext('running_smart_2');
        await dl.downloadTracks([
          tr('running_smart_2'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => fetcher.started.contains('running_smart_2'),
          label: 'running smart 2',
        );
        await dl.downloadTrack(tr('running_smart_2'));
        expect(priorityOf('running_smart_2'), DownloadPriority.singleManual);
        smartGate2.complete();
        await _waitFor(
          () => state().isDownloaded('running_smart_2'),
          label: 'running smart 2 saved',
        );
        expect(
          fetcher.started.where((id) => id == 'running_smart_2'),
          hasLength(1),
        );

        // 保存済み: 単曲は印だけ、まとまりは何もしない
        await dl.downloadTrack(tr('blocker'));
        expect(state().activeTasks.containsKey('blocker'), isFalse);
        expect(state().standaloneTrackIds, contains('blocker'));
        await dl.downloadTracks([tr('waiting_smart')]);
        expect(state().activeTasks.containsKey('waiting_smart'), isFalse);
      });

      test('遷移表: 失敗の再投入と低い優先度で失敗を消さない', () async {
        SharedPreferences.setMockInitialValues(_smartOnPrefs());
        final api = _FakeDownloadYtmClient()
          ..nullResolveIds.addAll(['fail_manual', 'fail_smart']);
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
          api: api,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([tr('fail_manual')]);
        await _waitFor(
          () =>
              state().activeTasks['fail_manual']?.status ==
              DownloadTaskStatus.failed,
          label: 'manual failed',
        );
        // スマート投入では手動失敗を降格・消去しない
        await dl.downloadTracks([
          tr('fail_manual'),
        ], priority: DownloadPriority.smart);
        expect(
          state().activeTasks['fail_manual']?.status,
          DownloadTaskStatus.failed,
        );
        expect(
          state().activeTasks['fail_manual']?.priority,
          DownloadPriority.manual,
        );
        // 単曲で再投入すると新しいタスクになる
        api.nullResolveIds.remove('fail_manual');
        await dl.downloadTrack(tr('fail_manual'));
        await _waitFor(
          () => state().isDownloaded('fail_manual'),
          label: 'manual retried',
        );
        expect(state().standaloneTrackIds, contains('fail_manual'));

        await dl.downloadTracks([
          tr('fail_smart'),
        ], priority: DownloadPriority.smart);
        // スマート失敗は即時失敗表示ではなく再試行待ちになる（段階B2）
        await _waitFor(
          () => state().activeTasks['fail_smart']?.isRetryWaiting ?? false,
          label: 'smart retry waiting',
        );
        api.nullResolveIds.remove('fail_smart');
        // まとまり手動への昇格で再試行待ちを取り消して即時実行する
        await dl.downloadTracks([tr('fail_smart')]);
        await _waitFor(
          () => state().isDownloaded('fail_smart'),
          label: 'smart retried as collection',
        );
      });

      test('遷移表: 単曲失敗はまとまり投入で単曲のまま再投入されスマートでは消えない', () async {
        final api = _FakeDownloadYtmClient()..nullResolveIds.add('fail_single');
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
          api: api,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTrack(tr('fail_single'));
        await _waitFor(
          () =>
              state().activeTasks['fail_single']?.status ==
              DownloadTaskStatus.failed,
          label: 'single failed',
        );
        expect(
          state().activeTasks['fail_single']?.priority,
          DownloadPriority.singleManual,
        );
        // スマート投入では単曲失敗を消したり降格したりしない
        await dl.downloadTracks([
          tr('fail_single'),
        ], priority: DownloadPriority.smart);
        expect(
          state().activeTasks['fail_single']?.status,
          DownloadTaskStatus.failed,
        );
        expect(
          state().activeTasks['fail_single']?.priority,
          DownloadPriority.singleManual,
        );

        // まとまり手動に含めると再投入され、優先度は単曲手動のまま保たれる
        api.nullResolveIds.remove('fail_single');
        final gate = fetcher.gateNext('fail_single');
        final added = await dl.downloadTracks([tr('fail_single')]);
        expect(added, 1);
        await _waitFor(
          () => fetcher.started.contains('fail_single'),
          label: 'single retried via collection',
        );
        expect(
          state().activeTasks['fail_single']?.status,
          DownloadTaskStatus.downloading,
        );
        expect(
          state().activeTasks['fail_single']?.priority,
          DownloadPriority.singleManual,
        );
        gate.complete();
        await _waitFor(
          () => state().isDownloaded('fail_single'),
          label: 'single retry downloaded',
        );
        expect(state().standaloneTrackIds, contains('fail_single'));
      });

      test('単曲の印の予約は記録の順番待ちを待たず所有を守る', () async {
        final store = _GatedDeleteStore();
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');

        await dl.saveCollection(
          id: 'VLPL_A',
          title: 'A',
          isPlaylist: true,
          tracks: [tr('a1')],
        );
        await dl.saveCollection(
          id: 'VLPL_B',
          title: 'B',
          isPlaylist: true,
          tracks: [tr('b1')],
        );
        await _waitFor(() => state().count == 2, label: 'collections saved');

        // まとまりAの削除で記録の順番待ちを塞ぐ
        store.deleteGate = Completer<void>();
        final deleteA = dl.deleteCollection('VLPL_A');
        await _waitFor(() => store.deleteEntered, label: 'delete entered');
        // 順番待ちが塞がっていても単曲投入は即座に予約・投入される
        final singleGate = fetcher.gateNext('b1');
        await dl.downloadTrack(tr('b1'));
        expect(state().standaloneReservationIds, contains('b1'));
        expect(state().standaloneTrackIds, contains('b1'));
        // 続けてまとまりBを削除しても、予約と印がある曲は消えない
        final deleteB = dl.deleteCollection('VLPL_B');
        store.deleteGate!.complete();
        store.deleteGate = null;
        await deleteA;
        await deleteB;
        expect(state().isDownloaded('b1'), isTrue);
        expect(state().standaloneTrackIds, contains('b1'));
        expect(state().standaloneReservationIds, isNot(contains('b1')));
        singleGate.complete();
      });

      test('まとまり削除の途中で次曲へ単曲投入しても保存済み・タスク・印が残る', () async {
        final store = _GatedDeleteStore();
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');

        await dl.saveCollection(
          id: 'VLPL_DEL',
          title: 'Del',
          isPlaylist: true,
          tracks: [tr('del_first'), tr('del_saved')],
        );
        await _waitFor(() => state().count == 2, label: 'collection saved');
        // 実行中を塞いで、同じまとまりへ待機中タスクも作る
        final blockerGate = fetcher.gateNext('del_blocker');
        await dl.downloadTracks([tr('del_blocker')]);
        await _waitFor(
          () => fetcher.started.contains('del_blocker'),
          label: 'blocker running',
        );
        await dl.saveCollection(
          id: 'VLPL_DEL',
          title: 'Del',
          isPlaylist: true,
          tracks: [tr('del_first'), tr('del_saved'), tr('del_queued')],
        );
        expect(
          state().activeTasks['del_queued']?.status,
          DownloadTaskStatus.queued,
        );

        // 先頭曲の削除で止め、その間に次曲（保存済み）と待機中タスクへ
        // 単曲投入して予約を入れる
        store.deleteGate = Completer<void>();
        final deleting = dl.deleteCollection('VLPL_DEL');
        await _waitFor(() => store.deleteEntered, label: 'delete entered');
        await dl.downloadTrack(tr('del_saved'));
        await dl.downloadTrack(tr('del_queued'));
        expect(
          state().standaloneReservationIds,
          containsAll(['del_saved', 'del_queued']),
        );
        store.deleteGate!.complete();
        store.deleteGate = null;
        await deleting;

        expect(state().isDownloaded('del_first'), isFalse);
        expect(state().isDownloaded('del_saved'), isTrue);
        expect(
          state().activeTasks['del_queued']?.status,
          DownloadTaskStatus.queued,
        );
        expect(
          state().activeTasks['del_queued']?.priority,
          DownloadPriority.singleManual,
        );
        expect(
          state().standaloneTrackIds,
          containsAll(['del_saved', 'del_queued']),
        );

        // 明示的な単曲削除は従来どおり消せる
        await dl.deleteDownload('del_saved');
        expect(state().isDownloaded('del_saved'), isFalse);
        expect(state().standaloneTrackIds, isNot(contains('del_saved')));

        blockerGate.complete();
        await _waitFor(
          () => state().isDownloaded('del_queued'),
          label: 'queued single downloaded',
        );
        expect(state().standaloneTrackIds, contains('del_queued'));
      });

      test('Offline Mix上限追い出しの途中で次曲へ単曲投入しても消えない', () async {
        final store = _GatedDeleteStore();
        final tracks = [
          for (var i = 0; i < 22; i++)
            tr('evict_${i.toString().padLeft(2, '0')}'),
        ];
        for (var i = 0; i < tracks.length; i++) {
          await store.saveTrack(
            record: DownloadedTrackRecord(
              track: tracks[i],
              mimeType: 'audio/mp4',
              audioSizeBytes: 4,
              durationMs: 200000,
              downloadedAt: DateTime.utc(2026, 12, 1).add(Duration(minutes: i)),
            ),
            audioBytes: Uint8List.fromList([1, 2, 3, 4]),
          );
        }
        SharedPreferences.setMockInitialValues({
          'download_collections_v1': jsonEncode([
            DownloadedCollectionRecord.withTracks(
              id: smartOfflineMixCollectionId,
              title: 'Offline Mix',
              isPlaylist: true,
              isSmart: true,
              tracks: tracks,
              downloadedAt: DateTime.utc(2026, 12, 1),
            ).toJson(),
          ]),
          'smart_download_settings_v1': jsonEncode({
            'enabled': true,
            'maxTracks': 100,
            'includeRecentlyPlayed': true,
            'bannerDismissed': true,
            'lastRefreshedAt': DateTime.now().toUtc().toIso8601String(),
          }),
        });
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');
        expect(state().count, 22);

        // 上限を下げて古い2曲を追い出す。先頭の削除で止め、次曲へ
        // 単曲投入してから解放する
        store.deleteGate = Completer<void>();
        final evicting = dl.setSmartDownloadMaxTracks(20);
        await _waitFor(() => store.deleteEntered, label: 'evict entered');
        await dl.downloadTrack(tr('evict_01'));
        expect(state().standaloneReservationIds, contains('evict_01'));
        store.deleteGate!.complete();
        store.deleteGate = null;
        await evicting;

        expect(state().isDownloaded('evict_00'), isFalse);
        expect(state().isDownloaded('evict_01'), isTrue);
        expect(state().standaloneTrackIds, contains('evict_01'));
        expect(
          state().collections[smartOfflineMixCollectionId]?.trackIds,
          isNot(contains('evict_01')),
        );
      });

      test('スマート更新整理の途中で次曲へ単曲投入しても消えない', () async {
        final store = _GatedDeleteStore();
        for (final id in ['clean_first', 'clean_next', 'clean_keep']) {
          await store.saveTrack(
            record: DownloadedTrackRecord(
              track: tr(id),
              mimeType: 'audio/mp4',
              audioSizeBytes: 4,
              durationMs: 200000,
              downloadedAt: DateTime.utc(2026, 12, 1),
            ),
            audioBytes: Uint8List.fromList([1, 2, 3, 4]),
          );
        }
        SharedPreferences.setMockInitialValues({
          'download_collections_v1': jsonEncode([
            DownloadedCollectionRecord.withTracks(
              id: 'VLPL_SMART_CLEAN',
              title: 'Smart Clean',
              isPlaylist: true,
              isSmart: true,
              tracks: [tr('clean_first'), tr('clean_next'), tr('clean_keep')],
              downloadedAt: DateTime.utc(2026, 12, 1),
            ).toJson(),
          ]),
        });
        final api = _FakeDownloadYtmClient()
          ..libraryShelves = const [
            YtmShelf(
              title: 'Playlists',
              items: [
                YtmTrack(
                  videoId: '',
                  title: 'Smart Clean',
                  artist: 'A',
                  browseId: 'VLPL_SMART_CLEAN',
                ),
              ],
            ),
          ]
          ..browseTracks = {
            'VLPL_SMART_CLEAN': [tr('clean_keep')],
          };
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(() async => true),
            authControllerProvider.overrideWith(
              () => _TestAuth(
                YtmAuthState(
                  credentials: YtmAuthCredentials(
                    rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
                    sapisid: 'test_sapisid',
                    savedAt: DateTime.utc(2026, 12, 16),
                  ),
                ),
              ),
            ),
            offlineMediaStoreProvider.overrideWithValue(store),
            ytmInnerTubeClientProvider.overrideWithValue(api),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(
                providers: [_CountingLyricsProvider()..returnNull = true],
                missCacheTtl: Duration.zero,
              ),
            ),
            lyricsTranslationServiceProvider.overrideWithValue(
              _NoOpTranslationService(),
            ),
            downloadBytesFetcherProvider.overrideWithValue(fetcher.call),
          ],
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');
        expect(state().count, 3);

        // スマート更新で外れた曲の整理が先頭で止まる間に、次曲へ
        // 単曲投入してから解放する
        store.deleteGate = Completer<void>();
        await dl.setSmartDownloadsEnabled(true, maxTracks: 20);
        await _waitFor(() => store.deleteEntered, label: 'cleanup entered');
        await dl.downloadTrack(tr('clean_next'));
        expect(state().standaloneReservationIds, contains('clean_next'));
        store.deleteGate!.complete();
        store.deleteGate = null;
        await _waitFor(
          () =>
              !state().isSmartRefreshing &&
              !state().isDownloaded('clean_first'),
          label: 'cleanup finished',
        );

        expect(state().isDownloaded('clean_next'), isTrue);
        expect(state().standaloneTrackIds, contains('clean_next'));
        expect(state().isDownloaded('clean_keep'), isTrue);
        expect(state().collections['VLPL_SMART_CLEAN']?.trackIds, [
          'clean_keep',
        ]);
      });

      test('読み込み前の単曲投入でも永続化済みの印とキューを上書きしない', () async {
        SharedPreferences.setMockInitialValues({
          ..._smartOnPrefs(),
          'downloads_standalone_track_ids_v1': ['old_single'],
          'download_pending_queue_v1': jsonEncode([
            {'track': tr('old_single').toJson(), 'priority': 'manual'},
            {'track': tr('old_smart').toJson(), 'priority': 'smart'},
          ]),
        });
        final fetcher = _GatedFetcher()..cancelAware = true;
        fetcher.gateNext('new_single');
        fetcher.gateNext('old_single');
        fetcher.gateNext('old_smart');
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        // 読み込み完了前に単曲を投入する（合流前の状態で書かない）
        await dl.downloadTrack(tr('new_single'));
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');
        expect(
          state().standaloneTrackIds,
          containsAll(['old_single', 'new_single']),
        );
        expect(
          state().activeTasks['old_single']?.priority,
          DownloadPriority.singleManual,
        );
        expect(
          state().activeTasks['new_single']?.priority,
          DownloadPriority.singleManual,
        );
        expect(
          state().activeTasks['old_smart']?.priority,
          DownloadPriority.smart,
        );
        // 永続化にも既存分と新規分の両方が残る
        List<String>? persistedStandalone;
        List<dynamic>? persistedQueue;
        for (var i = 0; i < 200; i++) {
          final prefs = await SharedPreferences.getInstance();
          persistedStandalone = prefs.getStringList(
            'downloads_standalone_track_ids_v1',
          );
          final raw = prefs.getString('download_pending_queue_v1');
          if (raw != null) persistedQueue = jsonDecode(raw) as List<dynamic>;
          if (persistedStandalone != null &&
              persistedStandalone.length == 2 &&
              persistedQueue != null &&
              persistedQueue.length == 3) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(persistedStandalone, containsAll(['old_single', 'new_single']));
        expect(persistedQueue, isNotNull);
        expect([
          for (final e in persistedQueue!) (e as Map)['track']['videoId'],
        ], containsAll(['old_single', 'new_single', 'old_smart']));
      });

      test('旧形式キューは印の有無で単曲・まとまりを復元する', () async {
        SharedPreferences.setMockInitialValues({
          ..._smartOnPrefs(),
          'downloads_standalone_track_ids_v1': ['old_single'],
          'download_pending_queue_v1': jsonEncode([
            {'track': tr('old_single').toJson(), 'priority': 'manual'},
            {'track': tr('old_collection').toJson(), 'priority': 'manual'},
            {'track': tr('old_smart').toJson(), 'priority': 'smart'},
            {'track': tr('new_single').toJson(), 'priority': 'singleManual'},
          ]),
        });
        final fetcher = _GatedFetcher()..cancelAware = true;
        for (final id in [
          'old_single',
          'old_collection',
          'old_smart',
          'new_single',
        ]) {
          fetcher.gateNext(id);
        }
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        container.read(downloadControllerProvider);
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');
        expect(
          state().activeTasks['old_single']?.priority,
          DownloadPriority.singleManual,
        );
        expect(
          state().activeTasks['old_collection']?.priority,
          DownloadPriority.manual,
        );
        expect(
          state().activeTasks['old_smart']?.priority,
          DownloadPriority.smart,
        );
        expect(
          state().activeTasks['new_single']?.priority,
          DownloadPriority.singleManual,
        );
        // 実行中が先頭、待機は単曲（投入順）→まとまり→スマート
        expect(
          [for (final e in state().downloadQueue) e.track.videoId],
          ['old_single', 'new_single', 'old_collection', 'old_smart'],
        );
      });

      test('新形式manualは印があってもまとまり手動のまま復元する', () async {
        SharedPreferences.setMockInitialValues({
          'downloads_standalone_track_ids_v1': [
            'new_manual_marked',
            'old_manual_marked',
          ],
          'download_pending_queue_v1': jsonEncode([
            {
              'track': tr('new_manual_marked').toJson(),
              'priority': 'manual',
              'sequence': 5,
            },
            {'track': tr('old_manual_marked').toJson(), 'priority': 'manual'},
          ]),
        });
        final fetcher = _GatedFetcher()..cancelAware = true;
        fetcher.gateNext('new_manual_marked');
        fetcher.gateNext('old_manual_marked');
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        container.read(downloadControllerProvider);
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');
        // 連番ありの新形式は投入種別が確定しているため印で寄せない。
        // 連番なしの旧形式だけ印の有無で単曲手動へ寄せる
        expect(
          state().activeTasks['new_manual_marked']?.priority,
          DownloadPriority.manual,
        );
        expect(
          state().activeTasks['old_manual_marked']?.priority,
          DownloadPriority.singleManual,
        );
      });

      test('読み込み前投入の連番は復元最大値の後ろへ付け替える', () async {
        SharedPreferences.setMockInitialValues({
          'download_pending_queue_v1': jsonEncode([
            {
              'track': tr('restored_a').toJson(),
              'priority': 'manual',
              'sequence': 40,
            },
            {
              'track': tr('restored_b').toJson(),
              'priority': 'manual',
              'sequence': 41,
            },
          ]),
        });
        final fetcher = _GatedFetcher()..cancelAware = true;
        for (final id in ['pre_a', 'pre_b', 'restored_a', 'restored_b']) {
          fetcher.gateNext(id);
        }
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);
        // 読み込み完了前に投入する（小さい連番が振られる）
        await dl.downloadTracks([tr('pre_a'), tr('pre_b')]);
        await _waitFor(() => state().isLoaded, label: 'loaded');

        expect(state().activeTasks['restored_a']?.sequence, 40);
        expect(state().activeTasks['restored_b']?.sequence, 41);
        final preA = state().activeTasks['pre_a']!.sequence;
        final preB = state().activeTasks['pre_b']!.sequence;
        expect(preA, greaterThan(41));
        expect(preB, preA + 1);
        // 実行中の読み込み前投入が先頭、待機は復元分→読み込み前投入の順
        expect(
          [for (final e in state().downloadQueue) e.track.videoId],
          ['pre_a', 'restored_a', 'restored_b', 'pre_b'],
        );
      });

      test('再起動復元で昇格順序と優先順位が保たれる', () async {
        final fetcher = _GatedFetcher()..cancelAware = true;
        final first = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        final dl = first.read(downloadControllerProvider.notifier);
        fetcher.gateNext('blocker');
        await dl.downloadTracks([tr('blocker')]);
        await dl.downloadTracks([
          tr('smart_a'),
          tr('smart_b'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => fetcher.started.contains('blocker'),
          label: 'blocker',
        );
        // B → A の順に単曲へ昇格する（昇格順が実効順序になる）
        await dl.downloadTrack(tr('smart_b'));
        await dl.downloadTrack(tr('smart_a'));
        List<dynamic>? persisted;
        for (var i = 0; i < 200; i++) {
          final prefs = await SharedPreferences.getInstance();
          final raw = prefs.getString('download_pending_queue_v1');
          if (raw != null) {
            final decoded = jsonDecode(raw) as List<dynamic>;
            if (decoded.length == 3 &&
                decoded.every((e) => (e as Map)['priority'] != 'smart')) {
              persisted = decoded;
              break;
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(persisted, isNotNull, reason: 'promoted queue persisted');
        first.dispose();

        final fetcher2 = _GatedFetcher()..cancelAware = true;
        fetcher2.gateNext('blocker');
        fetcher2.gateNext('smart_a');
        fetcher2.gateNext('smart_b');
        final second = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher2.call,
        );
        addTearDown(second.dispose);
        second.read(downloadControllerProvider);
        DownloadsState state() => second.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'restored');
        expect(
          state().activeTasks['smart_a']?.priority,
          DownloadPriority.singleManual,
        );
        expect(
          state().activeTasks['smart_b']?.priority,
          DownloadPriority.singleManual,
        );
        expect(state().standaloneTrackIds, containsAll(['smart_a', 'smart_b']));
        expect(
          [for (final e in state().downloadQueue) e.track.videoId],
          ['smart_b', 'smart_a', 'blocker'],
        );
      });

      test('公開キュー状態は実行中先頭・待機順序付きで失敗と歌詞を含めない', () {
        DownloadProgress task(
          String id,
          DownloadTaskStatus status,
          DownloadPriority priority,
          int sequence, {
          DownloadPhase phase = DownloadPhase.normal,
          double progress = 0,
        }) => DownloadProgress(
          track: tr(id),
          status: status,
          priority: priority,
          sequence: sequence,
          phase: phase,
          progress: progress,
        );
        final state = DownloadsState(
          activeTasks: {
            'smart_wait': task(
              'smart_wait',
              DownloadTaskStatus.queued,
              DownloadPriority.smart,
              1,
            ),
            'failed_manual': task(
              'failed_manual',
              DownloadTaskStatus.failed,
              DownloadPriority.singleManual,
              2,
            ),
            'collection_wait': task(
              'collection_wait',
              DownloadTaskStatus.queued,
              DownloadPriority.manual,
              3,
            ),
            'running': task(
              'running',
              DownloadTaskStatus.downloading,
              DownloadPriority.smart,
              4,
              phase: DownloadPhase.saving,
              progress: 0.96,
            ),
            'single_wait': task(
              'single_wait',
              DownloadTaskStatus.queued,
              DownloadPriority.singleManual,
              5,
            ),
          },
          lyricsTasks: {
            'lyrics_wait': LyricsDownloadTask(
              track: tr('lyrics_wait'),
              status: LyricsTaskStatus.queued,
            ),
          },
        );
        final queue = state.downloadQueue;
        expect(
          [for (final e in queue) e.track.videoId],
          ['running', 'single_wait', 'collection_wait', 'smart_wait'],
        );
        expect([for (final e in queue) e.waitingPosition], [null, 1, 2, 3]);
        expect(queue.first.phase, DownloadPhase.saving);
        expect(queue.first.progress, 0.96);
        expect(state.queueEntryFor('failed_manual'), isNull);
        expect(state.queueEntryFor('lyrics_wait'), isNull);
      });

      test('状態ラベルは待機順序と局面・進捗を区別する', () async {
        final ja = await AppLocalizations.delegate.load(const Locale('ja'));
        final en = await AppLocalizations.delegate.load(const Locale('en'));
        DownloadQueueEntry entry(
          DownloadTaskStatus status, {
          DownloadPhase phase = DownloadPhase.normal,
          double progress = 0,
          int? waitingPosition,
        }) => DownloadQueueEntry(
          task: DownloadProgress(
            track: tr('x'),
            status: status,
            phase: phase,
            progress: progress,
          ),
          waitingPosition: waitingPosition,
        );
        expect(
          downloadQueueStatusLabel(
            ja,
            entry(DownloadTaskStatus.queued, waitingPosition: 2),
          ),
          '待機中（2番目）',
        );
        expect(
          downloadQueueStatusLabel(
            ja,
            entry(DownloadTaskStatus.downloading, progress: 0.5),
          ),
          contains('ダウンロード中'),
        );
        expect(
          downloadQueueStatusLabel(
            ja,
            entry(
              DownloadTaskStatus.downloading,
              phase: DownloadPhase.artwork,
              progress: 0.92,
            ),
          ),
          contains('保存中'),
        );
        expect(
          downloadQueueStatusLabel(
            en,
            entry(DownloadTaskStatus.queued, waitingPosition: 1),
          ),
          'Waiting (#1)',
        );
        expect(ja.downloadsQueueSmartSummary(3), contains('スマートダウンロード'));
        expect(en.downloadsQueueSmartSummary(1), contains('1 song'));
        expect(en.downloadsQueueSmartSummary(2), contains('2 songs'));
      });
    });
    group('期限・再試行・保存と画像の競合（段階B2）', () {
      setUp(() => SharedPreferences.setMockInitialValues(_smartOnPrefs()));

      YtmTrack tr(String id, {String? artworkUrl}) =>
          YtmTrack(videoId: id, title: id, artist: 'A', artworkUrl: artworkUrl);

      void useShortDeadlines({
        Duration resolve = const Duration(seconds: 10),
        Duration noProgress = const Duration(seconds: 10),
        Duration overall = const Duration(seconds: 10),
        Duration saveSlow = const Duration(seconds: 60),
        Duration slowWindow = const Duration(seconds: 60),
        int slowBytesPerSecond = 4000,
        List<Duration> retryDelays = const [
          Duration(seconds: 30),
          Duration(seconds: 30),
          Duration(seconds: 30),
        ],
      }) {
        final prevResolve = downloadResolveDeadlineDuration;
        final prevNoProgress = downloadAudioNoProgressDeadlineDuration;
        final prevOverall = downloadAudioOverallDeadlineDuration;
        final prevSaveSlow = downloadSaveSlowLogDuration;
        final prevRetry = downloadSmartRetryDelays;
        final prevSlowWindow = downloadSlowWindowDuration;
        final prevSlowBytes = downloadSlowBytesPerSecond;
        downloadSlowWindowDuration = slowWindow;
        downloadSlowBytesPerSecond = slowBytesPerSecond;
        downloadResolveDeadlineDuration = resolve;
        downloadAudioNoProgressDeadlineDuration = noProgress;
        downloadAudioOverallDeadlineDuration = overall;
        downloadSaveSlowLogDuration = saveSlow;
        downloadSmartRetryDelays = retryDelays;
        addTearDown(() {
          downloadResolveDeadlineDuration = prevResolve;
          downloadAudioNoProgressDeadlineDuration = prevNoProgress;
          downloadAudioOverallDeadlineDuration = prevOverall;
          downloadSaveSlowLogDuration = prevSaveSlow;
          downloadSmartRetryDelays = prevRetry;
          downloadSlowWindowDuration = prevSlowWindow;
          downloadSlowBytesPerSecond = prevSlowBytes;
        });
      }

      test('B4: 解決が返らなければ期限で枠を解放し次の手動が開始する', () async {
        useShortDeadlines(resolve: const Duration(milliseconds: 60));
        final api = _FakeDownloadYtmClient()
          ..resolveGate = Completer<void>()
          ..resolveGateIds.add('smart_stuck');
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
          api: api,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([
          tr('smart_stuck'),
        ], priority: DownloadPriority.smart);
        await dl.downloadTracks([tr('manual_next')]);
        await _waitFor(
          () => state().isDownloaded('manual_next'),
          label: 'manual after resolve deadline',
        );
        final smart = state().activeTasks['smart_stuck']!;
        expect(smart.isRetryWaiting, isTrue);
        expect(smart.retryCount, 1);
        expect(smart.retryAt!.isAfter(DateTime.now()), isTrue);
      });

      test('B4: 無進捗（同じバイト数の通知だけ）で期限切れになり次が開始する', () async {
        useShortDeadlines(noProgress: const Duration(milliseconds: 70));
        final started = <String>[];
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int, int)? onReceiveProgress,
              }) async {
                final id = url.split('/').last.replaceAll('.m4a', '');
                started.add(id);
                if (id == 'smart_stall') {
                  // Content-Length 不明で、同じバイト数の通知だけが来る
                  for (var i = 0; i < 20; i++) {
                    onReceiveProgress?.call(100, -1);
                    await Future<void>.delayed(
                      const Duration(milliseconds: 20),
                    );
                    if (cancelToken?.isCancelled ?? false) {
                      throw DioException(
                        requestOptions: RequestOptions(path: url),
                        type: DioExceptionType.cancel,
                      );
                    }
                  }
                }
                return (
                  bytes: Uint8List.fromList([1, 2, 3, 4]),
                  contentType: 'audio/mp4',
                );
              },
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([
          tr('smart_stall'),
        ], priority: DownloadPriority.smart);
        await dl.downloadTracks([tr('manual_next')]);
        await _waitFor(
          () => state().isDownloaded('manual_next'),
          label: 'manual after no-progress deadline',
        );
        expect(state().activeTasks['smart_stall']?.isRetryWaiting, isTrue);
        expect(started, containsAllInOrder(['smart_stall', 'manual_next']));
      });

      test('受信バイト数が増え続ければ無進捗期限では切れない', () async {
        useShortDeadlines(noProgress: const Duration(milliseconds: 70));
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int, int)? onReceiveProgress,
              }) async {
                var received = 0;
                for (var i = 0; i < 6; i++) {
                  received += 100;
                  onReceiveProgress?.call(received, -1);
                  await Future<void>.delayed(const Duration(milliseconds: 30));
                }
                return (
                  bytes: Uint8List.fromList([1, 2, 3, 4]),
                  contentType: 'audio/mp4',
                );
              },
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([
          tr('smart_slow'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => state().isDownloaded('smart_slow'),
          label: 'slow but progressing download',
        );
        expect(state().activeTasks.containsKey('smart_slow'), isFalse);
      });

      test('B4: 少しずつ届いても全体上限で期限切れになり次が開始する', () async {
        useShortDeadlines(
          noProgress: const Duration(seconds: 10),
          overall: const Duration(milliseconds: 90),
        );
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher:
              (
                String url, {
                Map<String, String> headers = const {},
                CancelToken? cancelToken,
                void Function(int, int)? onReceiveProgress,
              }) async {
                final id = url.split('/').last.replaceAll('.m4a', '');
                if (id == 'smart_trickle') {
                  var received = 0;
                  for (var i = 0; i < 30; i++) {
                    received += 10;
                    onReceiveProgress?.call(received, 100000);
                    await Future<void>.delayed(
                      const Duration(milliseconds: 20),
                    );
                    if (cancelToken?.isCancelled ?? false) {
                      throw DioException(
                        requestOptions: RequestOptions(path: url),
                        type: DioExceptionType.cancel,
                      );
                    }
                  }
                }
                return (
                  bytes: Uint8List.fromList([1, 2, 3, 4]),
                  contentType: 'audio/mp4',
                );
              },
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([
          tr('smart_trickle'),
        ], priority: DownloadPriority.smart);
        await dl.downloadTracks([tr('manual_next')]);
        await _waitFor(
          () => state().isDownloaded('manual_next'),
          label: 'manual after overall deadline',
        );
        expect(state().activeTasks['smart_trickle']?.isRetryWaiting, isTrue);
      });

      group('とても遅い受信（#310）', () {
        ({
          _TrickleFetcher fetcher,
          DownloadController dl,
          DownloadsState Function() state,
        })
        setUpSlow({
          Set<String> slow = const {},
          Duration retryDelay = const Duration(seconds: 30),
          NetworkStatus? networkStatus,
        }) {
          useShortDeadlines(
            slowWindow: const Duration(milliseconds: 120),
            overall: const Duration(seconds: 30),
            retryDelays: [retryDelay, retryDelay, retryDelay],
          );
          final fetcher = _TrickleFetcher()..slow.addAll(slow);
          final container = _lyricsQueueContainer(
            store: InMemoryOfflineMediaStore(),
            lyricsProvider: _CountingLyricsProvider()..returnNull = true,
            fetcher: fetcher.call,
            networkStatus: networkStatus,
          );
          addTearDown(container.dispose);
          return (
            fetcher: fetcher,
            dl: container.read(downloadControllerProvider.notifier),
            state: () => container.read(downloadControllerProvider),
          );
        }

        const settle = Duration(milliseconds: 400);

        for (final priority in [
          DownloadPriority.smart,
          DownloadPriority.manual,
        ]) {
          test('遅い曲を中断して他の曲を終え、後で取り直す（${priority.name}）', () async {
            final t = setUpSlow(
              slow: {'s'},
              retryDelay: const Duration(milliseconds: 600),
            );
            await t.dl.downloadTracks([
              tr('s'),
              tr('a'),
              tr('b'),
            ], priority: priority);
            await _waitFor(
              () => t.state().isDownloaded('a') && t.state().isDownloaded('b'),
              label: 'others while one trickles',
            );
            final task = t.state().activeTasks['s']!;
            expect(task.isRetryWaiting, isTrue);
            expect(task.retryCount, 1);
            expect(task.priority, priority);
            expect(t.fetcher.started, ['s', 'a', 'b']);

            t.fetcher.slow.clear();
            await _waitFor(
              () => t.state().isDownloaded('s'),
              label: 'slow song retried',
            );
            expect(t.fetcher.runs('s'), 2);
          });
        }

        test('3 回の再試行後も遅ければ失敗として残り、手動でやり直せる', () async {
          final t = setUpSlow(
            slow: {'s'},
            retryDelay: const Duration(milliseconds: 40),
          );
          await t.dl.downloadTracks([tr('s')]);
          for (var round = 1; round <= 4; round++) {
            await _waitFor(
              () => t.fetcher.runs('s') == round,
              label: 'run $round',
            );
            // Queued later, and finishing fast resets the slow streak.
            await t.dl.downloadTracks([tr('f$round')]);
            await _waitFor(
              () => t.state().isDownloaded('f$round'),
              label: 'fast song $round',
            );
          }
          final failed = t.state().activeTasks['s']!;
          expect(failed.status, DownloadTaskStatus.failed);
          expect(failed.errorMessage?.kind, AppMessageKind.communicationError);

          t.fetcher.slow.clear();
          await t.dl.downloadTrack(tr('s'));
          await _waitFor(
            () => t.state().isDownloaded('s'),
            label: 'manual retry after failure',
          );
        });

        test('始められる曲が無ければ中断しない（再試行待ち・Wi-Fi 待ちは数えない）', () async {
          final t = setUpSlow(
            slow: {'s'},
            networkStatus: NetworkStatus.metered,
          );
          await _waitFor(() => t.state().isLoaded, label: 'loaded');
          await t.dl.downloadTracks([
            tr('held'),
          ], priority: DownloadPriority.smart);
          await t.dl.downloadTracks([tr('s')]);
          await Future<void>.delayed(settle);
          expect(t.state().smartHold, SmartDownloadHoldReason.waitingForWifi);
          expect(t.state().isRunning('s'), isTrue);

          // 's' now waits for its retry, so it must not push out 's2'.
          t.fetcher.slow.add('s2');
          await t.dl.downloadTracks([tr('s2')]);
          await _waitFor(
            () => t.fetcher.runs('s2') == 1,
            label: 'second slow song',
          );
          expect(t.state().activeTasks['s']!.isRetryWaiting, isTrue);
          await Future<void>.delayed(settle);
          expect(t.state().isRunning('s2'), isTrue);
          expect(t.fetcher.started, ['s', 's2']);
        });

        test('下限以上の速さで届く曲は中断しない', () async {
          final t = setUpSlow();
          t.fetcher.steady.add('steady');
          await t.dl.downloadTracks([tr('steady'), tr('next')]);
          await _waitFor(
            () => t.state().isDownloaded('next'),
            label: 'next after steady',
          );
          expect(t.state().isDownloaded('steady'), isTrue);
          expect(t.fetcher.started, ['steady', 'next']);
        });

        test('3 回続けて遅ければ中断をやめ、速い完了で元に戻る', () async {
          final t = setUpSlow(slow: {'s1', 's2', 's3', 's4', 's5', 's6'});
          await t.dl.downloadTracks([
            for (final id in ['s1', 's2', 's3', 's4', 's5', 'fast', 's6'])
              tr(id),
            tr('last'),
          ]);
          await _waitFor(() => t.fetcher.runs('s4') == 1, label: 's4 started');
          await Future<void>.delayed(settle);
          expect(t.state().isRunning('s4'), isTrue);

          // A completion below the limit keeps the interruption off.
          t.fetcher.slow.remove('s4');
          await _waitFor(() => t.fetcher.runs('s5') == 1, label: 's5 started');
          expect(t.state().isDownloaded('s4'), isTrue);
          await Future<void>.delayed(settle);
          expect(t.state().isRunning('s5'), isTrue);

          t.fetcher.slow.remove('s5');
          await _waitFor(
            () => t.state().isDownloaded('last'),
            label: 'interruption is back after a fast song',
          );
          expect(t.state().isDownloaded('fast'), isTrue);
          expect(t.state().activeTasks['s6']!.isRetryWaiting, isTrue);
        });

        test('スマートがオフの間に遅さで中断したスマートは再試行しない', () async {
          final t = setUpSlow(slow: {'s'});
          await _waitFor(() => t.state().isLoaded, label: 'loaded');
          await t.dl.downloadTracks([
            tr('s'),
          ], priority: DownloadPriority.smart);
          await _waitFor(() => t.fetcher.runs('s') == 1, label: 's started');
          await t.dl.setSmartDownloadsEnabled(false);
          await t.dl.downloadTrack(tr('m'));
          await _waitFor(
            () => t.state().isDownloaded('m'),
            label: 'manual song after the slow smart one',
          );
          expect(t.state().activeTasks['s']!.status, DownloadTaskStatus.failed);
        });

        test('手動の再試行待ちは画像取得を止めず、単曲の再指定ですぐ始まる', () async {
          final t = setUpSlow(slow: {'s'});
          await t.dl.downloadTrack(tr('s'));
          await t.dl.saveCollection(
            id: 'PL_slow',
            title: 'Slow',
            isPlaylist: true,
            tracks: [tr('a')],
            artworkUrl: 'https://img.example/cover.jpg',
          );
          await _waitFor(
            () => t.state().offlineImageUrls.isNotEmpty,
            label: 'collection image while the slow song waits',
          );
          expect(t.state().activeTasks['s']!.isRetryWaiting, isTrue);

          t.fetcher.slow.clear();
          await t.dl.downloadTrack(tr('s'));
          await _waitFor(
            () => t.state().isDownloaded('s'),
            label: 'immediate restart',
          );
        });

        test('キュー表示は同じ優先順位の中で再試行待ちを後ろに置く', () {
          DownloadProgress task(String id, int sequence, {DateTime? retryAt}) =>
              DownloadProgress(
                track: tr(id),
                status: DownloadTaskStatus.queued,
                progress: 0,
                priority: DownloadPriority.manual,
                sequence: sequence,
                retryAt: retryAt,
              );
          final state = DownloadsState(
            activeTasks: {
              's': task('s', 1, retryAt: DateTime(2030)),
              'a': task('a', 2),
              'b': task('b', 3),
            },
          );
          expect(
            [for (final e in state.downloadQueue) e.task.track.videoId],
            ['a', 'b', 's'],
          );
        });
      });

      test('保存局面は期限で失敗にせず、長引けば診断ログだけ残して枠を保持する', () async {
        useShortDeadlines(saveSlow: const Duration(milliseconds: 40));
        DeviceLog.clearForTest();
        final store = _GatedSaveStore()..saveGate = Completer<void>();
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([tr('save_slow'), tr('manual_next')]);
        await _waitFor(() => store.saveEntered, label: 'save entered');
        await _waitFor(
          () => DeviceLog.dump().contains('download save slow'),
          label: 'save slow log',
        );
        // 保存中は失敗にならず、次の手動もまだ開始しない
        final task = state().activeTasks['save_slow']!;
        expect(task.status, DownloadTaskStatus.downloading);
        expect(task.phase, DownloadPhase.saving);
        expect(fetcher.started, isNot(contains('manual_next')));

        store.saveGate!.complete();
        store.saveGate = null;
        await _waitFor(
          () => state().isDownloaded('save_slow'),
          label: 'save completed',
        );
        await _waitFor(
          () => state().isDownloaded('manual_next'),
          label: 'next after save',
        );
      });

      test('B8: 再試行待ちは起床タイマーで再開し、上限後は失敗として残る', () async {
        useShortDeadlines(
          retryDelays: const [
            Duration(milliseconds: 50),
            Duration(milliseconds: 50),
            Duration(milliseconds: 50),
          ],
        );
        final api = _FakeDownloadYtmClient()..nullResolveIds.add('smart_fail');
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
          api: api,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([
          tr('smart_fail'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => state().activeTasks['smart_fail']?.isRetryWaiting ?? false,
          label: 'first retry waiting',
        );
        expect(state().activeTasks['smart_fail']!.retryCount, 1);
        // 他に何も起きなくても再開時刻到達で再試行し、最大3回で失敗確定
        await _waitFor(
          () =>
              state().activeTasks['smart_fail']?.status ==
              DownloadTaskStatus.failed,
          label: 'retry exhausted',
        );
        expect(state().activeTasks['smart_fail']!.retryCount, 3);
        expect(state().activeTasks['smart_fail']!.retryAt, isNull);
        final resolveCalls = api.resolveOrder
            .where((id) => id == 'smart_fail')
            .length;
        expect(resolveCalls, 4, reason: '初回＋再試行3回');
        await Future<void>.delayed(const Duration(milliseconds: 180));
        expect(
          api.resolveOrder.where((id) => id == 'smart_fail').length,
          resolveCalls,
          reason: '上限後は自動再試行しない',
        );
        // 失敗は永続化されず、再起動で消える形になっている
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString('download_pending_queue_v1') ?? '';
        expect(raw.contains('smart_fail'), isFalse);
        // 手動投入では即時対象になる
        api.nullResolveIds.remove('smart_fail');
        await dl.downloadTrack(tr('smart_fail'));
        await _waitFor(
          () => state().isDownloaded('smart_fail'),
          label: 'manual after exhausted',
        );
      });

      test('B8: 再試行待ちは永続化され再起動後も即時再試行にならない', () async {
        useShortDeadlines();
        final api = _FakeDownloadYtmClient()..nullResolveIds.add('smart_fail');
        final fetcher = _GatedFetcher()..cancelAware = true;
        final first = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
          api: api,
        );
        final dl = first.read(downloadControllerProvider.notifier);
        await dl.downloadTracks([
          tr('smart_fail'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () =>
              first
                  .read(downloadControllerProvider)
                  .activeTasks['smart_fail']
                  ?.isRetryWaiting ??
              false,
          label: 'retry waiting before restart',
        );
        // 永続化に再開時刻と試行回数が入るまで待つ
        final prefs = await SharedPreferences.getInstance();
        await _waitFor(
          () => (prefs.getString('download_pending_queue_v1') ?? '').contains(
            'retryAt',
          ),
          label: 'retry persisted',
        );
        final persisted =
            jsonDecode(prefs.getString('download_pending_queue_v1')!) as List;
        final entry = Map<String, dynamic>.from(persisted.single as Map);
        expect(entry['retryCount'], 1);
        expect(
          DateTime.parse(entry['retryAt'] as String).isAfter(DateTime.now()),
          isTrue,
        );
        first.dispose();

        final api2 = _FakeDownloadYtmClient()..nullResolveIds.add('smart_fail');
        final second = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: _GatedFetcher().call,
          api: api2,
        );
        addTearDown(second.dispose);
        second.read(downloadControllerProvider);
        DownloadsState state() => second.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'restored');
        final restored = state().activeTasks['smart_fail']!;
        expect(restored.isRetryWaiting, isTrue);
        expect(restored.retryCount, 1);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(api2.resolveOrder, isNot(contains('smart_fail')));
        // キャンセルで再試行待ちも取り消される
        second
            .read(downloadControllerProvider.notifier)
            .cancelDownload('smart_fail');
        expect(state().activeTasks.containsKey('smart_fail'), isFalse);
      });

      test('B8: 復元した再試行待ちは再開時刻到達で起床する', () async {
        useShortDeadlines();
        SharedPreferences.setMockInitialValues({
          ..._smartOnPrefs(),
          'download_pending_queue_v1': jsonEncode([
            {
              'track': tr('smart_wake').toJson(),
              'priority': 'smart',
              'sequence': 7,
              'retryAt': DateTime.now()
                  .add(const Duration(milliseconds: 80))
                  .toUtc()
                  .toIso8601String(),
              'retryCount': 2,
            },
            {'track': tr('old_format').toJson(), 'priority': 'smart'},
          ]),
        });
        final api = _FakeDownloadYtmClient()..nullResolveIds.add('smart_wake');
        final fetcher = _GatedFetcher()..cancelAware = true;
        final oldGate = fetcher.gateNext('old_format');
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
          api: api,
        );
        addTearDown(container.dispose);
        container.read(downloadControllerProvider);
        DownloadsState state() => container.read(downloadControllerProvider);
        await _waitFor(() => state().isLoaded, label: 'loaded');
        // 旧形式は通常待機として復元され、再試行待ちにはならない
        // （再開時刻を待たずに実行が始まっている）
        await _waitFor(
          () => fetcher.started.contains('old_format'),
          label: 'old format started immediately',
        );
        expect(state().activeTasks['old_format']?.retryAt, isNull);
        expect(state().activeTasks['old_format']?.retryCount, 0);
        oldGate.complete();
        // 再開時刻到達で起床して再試行し、失敗で回数が進む
        await _waitFor(
          () => api.resolveOrder.contains('smart_wake'),
          label: 'woke after restore',
        );
        await _waitFor(
          () => state().activeTasks['smart_wake']?.retryCount == 3,
          label: 'retry count advanced',
        );
      });

      test('B8: キャンセル・削除・すべて削除で再試行待ちが取り消される', () async {
        useShortDeadlines(
          retryDelays: const [
            Duration(milliseconds: 60),
            Duration(milliseconds: 60),
            Duration(milliseconds: 60),
          ],
        );
        final api = _FakeDownloadYtmClient()
          ..nullResolveIds.addAll(['retry_a', 'retry_b', 'retry_c']);
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: _GatedFetcher().call,
          api: api,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        Future<void> makeRetryWaiting(String id) async {
          await dl.downloadTracks([tr(id)], priority: DownloadPriority.smart);
          await _waitFor(
            () => state().activeTasks[id]?.isRetryWaiting ?? false,
            label: 'retry waiting $id',
          );
        }

        await makeRetryWaiting('retry_a');
        dl.cancelDownload('retry_a');
        expect(state().activeTasks.containsKey('retry_a'), isFalse);

        await makeRetryWaiting('retry_b');
        await dl.deleteTracks(['retry_b']);
        expect(state().activeTasks.containsKey('retry_b'), isFalse);

        await makeRetryWaiting('retry_c');
        await dl.clearAllDownloads();
        expect(state().activeTasks.containsKey('retry_c'), isFalse);

        final calls = api.resolveOrder.length;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(api.resolveOrder.length, calls, reason: '取り消し後は起床しない');
      });

      test('B8: 単曲手動への昇格で再試行待ちを取り消して即時実行する', () async {
        useShortDeadlines();
        final api = _FakeDownloadYtmClient()..nullResolveIds.add('smart_fail');
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: _GatedFetcher().call,
          api: api,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([
          tr('smart_fail'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => state().activeTasks['smart_fail']?.isRetryWaiting ?? false,
          label: 'retry waiting',
        );
        api.nullResolveIds.remove('smart_fail');
        await dl.downloadTrack(tr('smart_fail'));
        await _waitFor(
          () => state().isDownloaded('smart_fail'),
          label: 'promoted immediately',
        );
        expect(state().standaloneTrackIds, contains('smart_fail'));
      });

      group('retry wake-up timing', () {
        const microsecond = Duration(microseconds: 1);

        void useClock(DateTime Function() clock) {
          final prev = downloadRetryClock;
          downloadRetryClock = clock;
          addTearDown(() => downloadRetryClock = prev);
        }

        void useRetryDelay(Duration delay) =>
            useShortDeadlines(retryDelays: [delay, delay, delay]);

        ({
          DownloadController dl,
          DownloadsState Function() state,
          _FakeDownloadYtmClient api,
          _GatedFetcher fetcher,
        })
        setUpFailing(List<String> ids) {
          final api = _FakeDownloadYtmClient()..nullResolveIds.addAll(ids);
          final fetcher = _GatedFetcher()..cancelAware = true;
          final container = _lyricsQueueContainer(
            store: InMemoryOfflineMediaStore(),
            lyricsProvider: _CountingLyricsProvider()..returnNull = true,
            fetcher: fetcher.call,
            api: api,
          );
          addTearDown(container.dispose);
          return (
            dl: container.read(downloadControllerProvider.notifier),
            state: () => container.read(downloadControllerProvider),
            api: api,
            fetcher: fetcher,
          );
        }

        int calls(_FakeDownloadYtmClient api, String id) =>
            api.resolveOrder.where((e) => e == id).length;

        test('B8: a retry that becomes due while the queue is being pumped '
            'still starts', () async {
          useRetryDelay(const Duration(milliseconds: 20));
          final base = DateTime.now();
          useClock(() => base);
          final t = setUpFailing(['smart_gap']);
          await t.dl.downloadTracks([
            tr('smart_gap'),
          ], priority: DownloadPriority.smart);
          await _waitFor(
            () => t.state().activeTasks['smart_gap']?.isRetryWaiting ?? false,
            label: 'retry waiting',
          );

          // The next wake-up reads the clock just before the retry time;
          // every later reading is just after it.
          final retryAt = t.state().activeTasks['smart_gap']!.retryAt!;
          var reads = 0;
          downloadRetryClock = () => reads++ == 0
              ? retryAt.subtract(microsecond)
              : retryAt.add(microsecond);

          await _waitFor(
            () => calls(t.api, 'smart_gap') >= 2,
            label: 'due retry started',
          );
        });

        test('B8: cancelling another track does not drop a wake-up that is '
            'already due', () async {
          useRetryDelay(const Duration(milliseconds: 300));
          final base = DateTime.now();
          useClock(() => base);
          final t = setUpFailing(['smart_due', 'smart_other']);
          await t.dl.downloadTracks([
            tr('smart_due'),
            tr('smart_other'),
          ], priority: DownloadPriority.smart);
          await _waitFor(
            () => [
              'smart_due',
              'smart_other',
            ].every((id) => t.state().activeTasks[id]?.isRetryWaiting ?? false),
            label: 'both retry waiting',
          );

          // The retry time has passed but its timer has not fired yet.
          downloadRetryClock = () => base.add(const Duration(seconds: 1));
          t.dl.cancelDownload('smart_other');

          await _waitFor(
            () => calls(t.api, 'smart_due') >= 2,
            label: 'due retry started after cancel',
          );
          expect(calls(t.api, 'smart_other'), 1);
        });

        test(
          'B8: clearing everything does not start another due retry',
          () async {
            useRetryDelay(const Duration(milliseconds: 300));
            final base = DateTime.now();
            useClock(() => base);
            final t = setUpFailing(['smart_a', 'smart_b', 'smart_c']);
            await t.dl.downloadTracks([
              tr('smart_a'),
              tr('smart_b'),
              tr('smart_c'),
            ], priority: DownloadPriority.smart);
            await _waitFor(
              () => ['smart_a', 'smart_b', 'smart_c'].every(
                (id) => t.state().activeTasks[id]?.isRetryWaiting ?? false,
              ),
              label: 'all retry waiting',
            );

            downloadRetryClock = () => base.add(const Duration(seconds: 1));
            final before = t.api.resolveOrder.length;
            await t.dl.clearAllDownloads();
            await Future<void>.delayed(const Duration(milliseconds: 50));
            expect(t.api.resolveOrder.length, before);
            expect(t.state().activeTasks, isEmpty);
          },
        );

        test('B8: a due retry does not spin while the slot is busy and starts '
            'when it frees up', () async {
          useRetryDelay(const Duration(milliseconds: 50));
          final base = DateTime.now();
          var now = base;
          var reads = 0;
          useClock(() {
            reads++;
            return now;
          });
          final t = setUpFailing(['smart_wait']);
          await t.dl.downloadTracks([
            tr('smart_wait'),
          ], priority: DownloadPriority.smart);
          await _waitFor(
            () => t.state().activeTasks['smart_wait']?.isRetryWaiting ?? false,
            label: 'retry waiting',
          );
          final gate = t.fetcher.gateNext('manual_busy');
          await t.dl.downloadTracks([tr('manual_busy')]);
          await _waitFor(
            () => t.fetcher.started.contains('manual_busy'),
            label: 'slot busy',
          );

          now = base.add(const Duration(seconds: 1));
          // Let the pending timer fire once and settle.
          await Future<void>.delayed(const Duration(milliseconds: 150));
          final settled = reads;
          await Future<void>.delayed(const Duration(milliseconds: 150));
          expect(reads, settled, reason: 'no repeated wake-ups while busy');
          expect(calls(t.api, 'smart_wait'), 1);

          gate.complete();
          await _waitFor(
            () => calls(t.api, 'smart_wait') >= 2,
            label: 'due retry started after the slot freed up',
          );
        });
      });

      test('手動失敗は自動再試行しない', () async {
        useShortDeadlines(
          retryDelays: const [
            Duration(milliseconds: 40),
            Duration(milliseconds: 40),
            Duration(milliseconds: 40),
          ],
        );
        final api = _FakeDownloadYtmClient()..nullResolveIds.add('manual_fail');
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: _GatedFetcher().call,
          api: api,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTracks([tr('manual_fail')]);
        await _waitFor(
          () =>
              state().activeTasks['manual_fail']?.status ==
              DownloadTaskStatus.failed,
          label: 'manual failed',
        );
        await Future<void>.delayed(const Duration(milliseconds: 160));
        expect(api.resolveOrder.where((id) => id == 'manual_fail').length, 1);
        expect(state().activeTasks['manual_fail']?.retryAt, isNull);
      });

      test('割り込みで戻したスマートは再試行回数を数えない', () async {
        useShortDeadlines();
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: InMemoryOfflineMediaStore(),
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        fetcher.gateNext('smart_1');
        await dl.downloadTracks([
          tr('smart_1'),
        ], priority: DownloadPriority.smart);
        await _waitFor(
          () => fetcher.started.contains('smart_1'),
          label: 'smart started',
        );
        await dl.downloadTrack(tr('single_1'));
        await _waitFor(
          () => state().isDownloaded('single_1'),
          label: 'single done',
        );
        final smart = state().activeTasks['smart_1'];
        // スマートは失敗でも再試行待ちでもなく、通常待機か再開済み
        if (smart != null) {
          expect(smart.retryCount, 0);
          expect(smart.retryAt, isNull);
          expect(smart.status, isNot(DownloadTaskStatus.failed));
        }
        await _waitFor(
          () => state().isDownloaded('smart_1'),
          label: 'smart resumed',
        );
      });

      test('削除実行中に再投入された単曲は削除完了後に保存され印も残る', () async {
        final store = _GatedDeleteStore();
        final fetcher = _GatedFetcher()..cancelAware = true;
        final container = _lyricsQueueContainer(
          store: store,
          lyricsProvider: _CountingLyricsProvider()..returnNull = true,
          fetcher: fetcher.call,
        );
        addTearDown(container.dispose);
        final dl = container.read(downloadControllerProvider.notifier);
        DownloadsState state() => container.read(downloadControllerProvider);

        await dl.downloadTrack(tr('victim'));
        await _waitFor(() => state().isDownloaded('victim'), label: 'saved');

        store.deleteGate = Completer<void>();
        final deleting = dl.deleteDownload('victim');
        await _waitFor(() => store.deleteEntered, label: 'delete entered');
        // 削除実行中に単曲を再投入する
        await dl.downloadTrack(tr('victim'));
        expect(
          state().activeTasks['victim']?.status,
          DownloadTaskStatus.queued,
        );
        store.deleteGate!.complete();
        store.deleteGate = null;
        await deleting;
        await _waitFor(
          () => state().isDownloaded('victim'),
          label: 're-downloaded after delete',
        );
        expect(state().standaloneTrackIds, contains('victim'));
        expect(await store.getRecord('victim'), isNotNull);
      });

      group('turning smart downloads off', () {
        const queueKey = 'download_pending_queue_v1';

        ({ProviderContainer container, DownloadController dl}) start({
          required _GatedFetcher fetcher,
          _FakeDownloadYtmClient? api,
        }) {
          final container = _lyricsQueueContainer(
            store: InMemoryOfflineMediaStore(),
            lyricsProvider: _CountingLyricsProvider()..returnNull = true,
            fetcher: fetcher.call,
            api: api,
          );
          addTearDown(container.dispose);
          return (
            container: container,
            dl: container.read(downloadControllerProvider.notifier),
          );
        }

        test('cancels waiting smart tracks and keeps the running one, manual '
            'ones and saved ones', () async {
          useShortDeadlines(
            retryDelays: const [
              Duration(milliseconds: 400),
              Duration(milliseconds: 400),
              Duration(milliseconds: 400),
            ],
          );
          final api = _FakeDownloadYtmClient()..nullResolveIds.add('retrying');
          final fetcher = _GatedFetcher()..cancelAware = true;
          final (:container, :dl) = start(fetcher: fetcher, api: api);
          DownloadsState state() => container.read(downloadControllerProvider);
          await _waitFor(() => state().isLoaded, label: 'loaded');
          expect(state().smartSettings.enabled, isTrue);

          await dl.downloadTrack(tr('saved'));
          await _waitFor(() => state().isDownloaded('saved'), label: 'saved');
          await dl.downloadTracks([
            tr('retrying'),
          ], priority: DownloadPriority.smart);
          await _waitFor(
            () => state().activeTasks['retrying']?.isRetryWaiting ?? false,
            label: 'retry waiting',
          );
          final gate = fetcher.gateNext('running');
          await dl.downloadTracks([
            tr('running'),
            tr('waiting_1'),
            tr('waiting_2'),
          ], priority: DownloadPriority.smart);
          await _waitFor(
            () => fetcher.started.contains('running'),
            label: 'smart running',
          );
          await dl.downloadTracks([tr('manual')]);

          await dl.setSmartDownloadsEnabled(false);
          expect(state().activeTasks.keys, {'running', 'manual'});

          gate.complete();
          await _waitFor(
            () =>
                state().isDownloaded('running') &&
                state().isDownloaded('manual'),
            label: 'running and manual saved',
          );
          // Longer than the retry delay, so a leftover retry would show up.
          await Future<void>.delayed(const Duration(milliseconds: 500));
          expect(fetcher.started, ['saved', 'running', 'manual']);
          expect(api.resolveOrder.where((id) => id == 'retrying').length, 1);
          expect(state().items.keys, {'saved', 'running', 'manual'});
          expect(state().activeTasks, isEmpty);
          final prefs = await SharedPreferences.getInstance();
          expect(prefs.getString(queueKey), isNull);
        });

        test('lets the running smart track finish before a single manual '
            'track', () async {
          useShortDeadlines();
          final fetcher = _GatedFetcher()..cancelAware = true;
          final (:container, :dl) = start(fetcher: fetcher);
          DownloadsState state() => container.read(downloadControllerProvider);
          await _waitFor(() => state().isLoaded, label: 'loaded');
          final gate = fetcher.gateNext('running');
          await dl.downloadTracks([
            tr('running'),
          ], priority: DownloadPriority.smart);
          await _waitFor(
            () => fetcher.started.contains('running'),
            label: 'smart running',
          );

          await dl.setSmartDownloadsEnabled(false);
          await dl.downloadTrack(tr('single'));
          expect(
            state().activeTasks['running']?.status,
            DownloadTaskStatus.downloading,
          );
          gate.complete();
          await _waitFor(() => state().isDownloaded('single'), label: 'single');
          expect(state().isDownloaded('running'), isTrue);
          expect(fetcher.started, ['running', 'single']);
        });

        test('does not retry the running smart track when it fails', () async {
          useShortDeadlines(
            retryDelays: const [
              Duration(milliseconds: 30),
              Duration(milliseconds: 30),
              Duration(milliseconds: 30),
            ],
          );
          final gate = Completer<void>();
          final api = _FakeDownloadYtmClient()
            ..resolveGate = gate
            ..nullResolveIds.add('running');
          final (:container, :dl) = start(fetcher: _GatedFetcher(), api: api);
          DownloadsState state() => container.read(downloadControllerProvider);
          await _waitFor(() => state().isLoaded, label: 'loaded');
          await dl.downloadTracks([
            tr('running'),
          ], priority: DownloadPriority.smart);
          await dl.setSmartDownloadsEnabled(false);
          gate.complete();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          expect(
            state().activeTasks['running']?.status,
            DownloadTaskStatus.failed,
          );
          expect(api.resolveOrder, ['running']);
        });

        test('does not resume a smart track interrupted just before', () async {
          useShortDeadlines();
          // Not cancel aware: the interrupted run ends only when released.
          final fetcher = _GatedFetcher();
          final (:container, :dl) = start(fetcher: fetcher);
          DownloadsState state() => container.read(downloadControllerProvider);
          await _waitFor(() => state().isLoaded, label: 'loaded');
          final gate = fetcher.gateNext('interrupted');
          await dl.downloadTracks([
            tr('interrupted'),
          ], priority: DownloadPriority.smart);
          await _waitFor(
            () => fetcher.started.contains('interrupted'),
            label: 'smart running',
          );
          await dl.downloadTrack(tr('single'));
          expect(
            state().activeTasks['interrupted']?.status,
            DownloadTaskStatus.queued,
          );

          await dl.setSmartDownloadsEnabled(false);
          gate.complete();
          await _waitFor(() => state().isDownloaded('single'), label: 'single');
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(fetcher.started, ['interrupted', 'single']);
          expect(state().activeTasks, isEmpty);
          expect(state().isDownloaded('interrupted'), isFalse);
        });

        test('restores no smart tracks after a restart, but keeps manual '
            'ones', () async {
          useShortDeadlines();
          Map<String, Object?> entry(String id, int seq, [String? priority]) =>
              {
                'track': tr(id).toJson(),
                'priority': ?priority,
                if (priority != null) 'sequence': seq,
              };
          SharedPreferences.setMockInitialValues({
            queueKey: jsonEncode([
              entry('smart', 1, 'smart'),
              {
                ...entry('smart_retry', 2, 'smart'),
                'retryAt': DateTime.utc(2026).toIso8601String(),
                'retryCount': 1,
              },
              entry('manual', 3, 'manual'),
              entry('single_owned', 4, 'smart'),
              entry('collection_owned', 5, 'smart'),
              entry('old_format', 6),
            ]),
            'downloads_standalone_track_ids_v1': ['single_owned'],
            'download_collections_v1': jsonEncode([
              DownloadedCollectionRecord.withTracks(
                id: 'VLPL',
                title: 'P',
                isPlaylist: true,
                tracks: [tr('collection_owned')],
                downloadedAt: DateTime.utc(2026),
              ).toJson(),
            ]),
          });
          final fetcher = _GatedFetcher();
          final (:container, dl: _) = start(fetcher: fetcher);
          DownloadsState state() => container.read(downloadControllerProvider);
          await _waitFor(
            () => state().isLoaded && state().activeTasks.isEmpty,
            label: 'queue drained',
          );
          const kept = {
            'manual',
            'single_owned',
            'collection_owned',
            'old_format',
          };
          expect(state().items.keys.toSet(), kept);
          expect(fetcher.started.toSet(), kept);
          final prefs = await SharedPreferences.getInstance();
          await _waitFor(
            () => prefs.getString(queueKey) == null,
            label: 'persisted queue cleared',
          );
        });

        test('stays off when turned off before the saved state is '
            'loaded', () async {
          useShortDeadlines();
          SharedPreferences.setMockInitialValues({
            'smart_download_settings_v1': jsonEncode({
              'enabled': true,
              'maxTracks': 300,
              'includeRecentlyPlayed': false,
              'lastRefreshedAt': DateTime.now().toUtc().toIso8601String(),
            }),
            queueKey: jsonEncode([
              {
                'track': tr('smart').toJson(),
                'priority': 'smart',
                'sequence': 1,
              },
            ]),
          });
          final fetcher = _GatedFetcher();
          final (:container, :dl) = start(fetcher: fetcher);
          DownloadsState state() => container.read(downloadControllerProvider);
          expect(state().isLoaded, isFalse);
          await dl.setSmartDownloadsEnabled(false);
          await _waitFor(() => state().isLoaded, label: 'loaded');
          await Future<void>.delayed(const Duration(milliseconds: 100));

          expect(state().smartSettings.enabled, isFalse);
          expect(state().smartSettings.maxTracks, 300);
          expect(state().smartSettings.includeRecentlyPlayed, isFalse);
          expect(state().activeTasks, isEmpty);
          expect(fetcher.started, isEmpty);
          final prefs = await SharedPreferences.getInstance();
          final saved =
              jsonDecode(prefs.getString('smart_download_settings_v1')!) as Map;
          expect(saved['enabled'], isFalse);
          expect(saved['maxTracks'], 300);
        });
      });

      group('Range header for audio downloads (#443)', () {
        test('sends Range: bytes=0- with stream headers for audio only, not artwork or collection images', () async {
          final store = InMemoryOfflineMediaStore();
          final api = _FakeDownloadYtmClient()
            ..streamHeaders = const {'User-Agent': 'KotoneStream/1.0'};
          final seen = <String, Map<String, String>>{};
          final container = _lyricsQueueContainer(
            store: store,
            lyricsProvider: _CountingLyricsProvider()..returnNull = true,
            api: api,
            fetcher:
                (
                  url, {
                  headers = const {},
                  cancelToken,
                  onReceiveProgress,
                }) async {
                  seen[url] = Map<String, String>.from(headers);
                  final isImage = url.contains('googleusercontent.com');
                  return (
                    bytes: Uint8List.fromList(
                      isImage ? [1, 2, 3] : [4, 5, 6, 7],
                    ),
                    contentType: isImage ? 'image/jpeg' : 'audio/mp4',
                  );
                },
          );
          addTearDown(container.dispose);

          final dl = container.read(downloadControllerProvider.notifier);
          await _waitFor(
            () => container.read(downloadControllerProvider).isLoaded,
            label: 'loaded',
          );

          const track = YtmTrack(
            videoId: 'range_vid_1',
            title: 'Range Song',
            artist: 'Range Artist',
            artworkUrl: 'https://lh3.googleusercontent.com/track-art=w120-h120',
            durationSeconds: 180,
          );
          await dl.saveCollection(
            id: 'VLPL_RANGE',
            title: 'Range Playlist',
            isPlaylist: true,
            artworkUrl: 'https://lh3.googleusercontent.com/col-art=w120-h120',
            tracks: const [track],
          );

          await _waitFor(
            () =>
                container
                    .read(downloadControllerProvider)
                    .items
                    .containsKey('range_vid_1') &&
                seen.keys.any((u) => u.contains('col-art')),
            label: 'audio and images fetched',
          );

          final audioEntry = seen.entries.firstWhere(
            (e) => e.key.contains('googlevideo.com'),
          );
          expect(audioEntry.value['Range'], 'bytes=0-');
          expect(audioEntry.value['User-Agent'], 'KotoneStream/1.0');

          final imageEntries = seen.entries.where(
            (e) => e.key.contains('googleusercontent.com'),
          );
          expect(imageEntries, isNotEmpty);
          for (final entry in imageEntries) {
            expect(
              entry.value.keys.any((k) => k.toLowerCase() == 'range'),
              isFalse,
              reason: 'Image request ${entry.key} must not send Range',
            );
          }
        });

        test(
          'does not duplicate Range header when stream.headers already has one',
          () async {
            final store = InMemoryOfflineMediaStore();
            final api = _FakeDownloadYtmClient()
              ..streamHeaders = const {
                'User-Agent': 'KotoneStream/1.0',
                'range': 'bytes=128-',
              };
            Map<String, String>? audioHeaders;
            final container = _lyricsQueueContainer(
              store: store,
              lyricsProvider: _CountingLyricsProvider()..returnNull = true,
              api: api,
              fetcher:
                  (
                    url, {
                    headers = const {},
                    cancelToken,
                    onReceiveProgress,
                  }) async {
                    if (url.contains('googlevideo.com')) {
                      audioHeaders = Map<String, String>.from(headers);
                    }
                    return (
                      bytes: Uint8List.fromList([1, 2, 3, 4]),
                      contentType: 'audio/mp4',
                    );
                  },
            );
            addTearDown(container.dispose);

            final dl = container.read(downloadControllerProvider.notifier);
            await _waitFor(
              () => container.read(downloadControllerProvider).isLoaded,
              label: 'loaded',
            );

            await dl.downloadTrack(
              const YtmTrack(
                videoId: 'range_vid_existing',
                title: 'Existing Range',
                artist: 'Artist',
                durationSeconds: 180,
              ),
            );
            await _waitFor(
              () => container
                  .read(downloadControllerProvider)
                  .items
                  .containsKey('range_vid_existing'),
              label: 'existing range track saved',
            );

            expect(audioHeaders, isNotNull);
            final rangeKeys = audioHeaders!.keys
                .where((k) => k.toLowerCase() == 'range')
                .toList();
            expect(rangeKeys, ['range']);
            expect(audioHeaders!['range'], 'bytes=128-');
            expect(audioHeaders!['User-Agent'], 'KotoneStream/1.0');
          },
        );
      });
    });
  });
}
