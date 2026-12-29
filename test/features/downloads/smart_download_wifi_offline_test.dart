import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/core/network/network_status.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _FakeNetworkStatusService implements NetworkStatusService {
  _FakeNetworkStatusService(this.initialStatus);

  @override
  final NetworkStatus initialStatus;

  final StreamController<NetworkStatus> controller =
      StreamController<NetworkStatus>.broadcast();

  void emit(NetworkStatus status) => controller.add(status);

  @override
  Stream<NetworkStatus> get states => controller.stream;
}

class _FakeYtmApi implements YtmApiClient {
  final List<String> resolvedIds = [];
  final Set<String> nullResolveIds = {};
  final Map<String, Object> resolveErrors = {};
  List<YtmTrack> likedSongs = const [];
  List<YtmTrack> playbackHistory = const [];
  List<YtmShelf> libraryShelves = const [];
  Map<String, List<YtmTrack>> browseTracks = const {};

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    resolvedIds.add(videoId);
    final err = resolveErrors[videoId];
    if (err != null) throw err;
    if (nullResolveIds.contains(videoId)) return null;
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://rr1.googlevideo.com/audio/$videoId.m4a',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: 180,
      durationMs: 180000,
    );
  }

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      likedSongs;

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => playbackHistory.isEmpty ? null : playbackHistory;

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async =>
      libraryShelves;

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => browseTracks[browseId] ?? const [];

  @override
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield await fetchBrowseTracks(browseId);
  }

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield YtmCollectionPage(
      header: const YtmCollectionHeader(),
      items: await fetchBrowseTracks(browseId),
      isComplete: true,
    );
  }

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
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const YtmArtistPage(name: 'Artist');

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
  }) async {}

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {}
}

class _RecordingLyricsProvider implements LyricsProvider {
  final List<String> fetchedIds = [];
  final Map<String, Completer<void>> gates = {};
  final Map<String, Completer<void>> started = {};

  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    final id = query.videoId;
    fetchedIds.add(id);
    started[id]?.complete();
    final gate = gates[id];
    if (gate != null) {
      await Future.any<void>([
        gate.future,
        if (cancelToken != null) cancelToken.whenCancel.then((_) {}),
      ]);
      if (cancelToken?.isCancelled == true) {
        throw DioException(
          requestOptions: RequestOptions(path: 'lyrics/$id'),
          type: DioExceptionType.cancel,
        );
      }
    }
    return LyricsDocument(
      videoId: id,
      title: query.title,
      artist: query.artist,
      source: LyricsProviderType.unison,
      syncLevel: LyricsSyncLevel.line,
      lines: [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 3000,
          spans: const [],
          text: 'Synced lyrics for $id',
        ),
      ],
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

class _SignedInAuth extends AuthController {
  @override
  YtmAuthState build() => YtmAuthState(
    credentials: YtmAuthCredentials(
      rawCookie: 'SAPISID=test; SID=test',
      sapisid: 'test',
      savedAt: DateTime.utc(2026, 12, 29),
    ),
  );
}

class _RecordingBytesFetcher {
  final List<String> audioUrls = [];
  final List<String> imageUrls = [];
  final Map<String, Completer<void>> audioGates = {};
  final Map<String, Completer<void>> audioStarted = {};
  final Map<String, Completer<void>> artworkGates = {};
  final Map<String, Completer<void>> artworkStarted = {};
  final Map<String, Object> audioErrors = {};
  int audioInFlight = 0;
  int audioMaxInFlight = 0;

  Future<({Uint8List bytes, String? contentType})> call(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    final isAudio = url.contains('/audio/');
    if (isAudio) {
      audioUrls.add(url);
      audioInFlight++;
      if (audioInFlight > audioMaxInFlight) {
        audioMaxInFlight = audioInFlight;
      }
      final id = url.split('/').last.replaceAll('.m4a', '');
      audioStarted[id]?.complete();
      try {
        final gate = audioGates[id];
        if (gate != null) {
          await Future.any<void>([
            gate.future,
            if (cancelToken != null) cancelToken.whenCancel.then((_) {}),
          ]);
        }
        if (cancelToken?.isCancelled == true) {
          throw DioException(
            requestOptions: RequestOptions(path: url),
            type: DioExceptionType.cancel,
          );
        }
        final err = audioErrors[id];
        if (err != null) throw err;
        onReceiveProgress?.call(4, 4);
        return (
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          contentType: 'audio/mp4',
        );
      } finally {
        audioInFlight--;
      }
    }
    imageUrls.add(url);
    final artKey = artworkGates.keys.cast<String?>().firstWhere(
      (k) => k != null && url.contains(k),
      orElse: () => null,
    );
    if (artKey != null) {
      artworkStarted[artKey]?.complete();
      final gate = artworkGates[artKey]!;
      await Future.any<void>([
        gate.future,
        if (cancelToken != null) cancelToken.whenCancel.then((_) {}),
      ]);
      if (cancelToken?.isCancelled == true) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
        );
      }
    }
    return (bytes: Uint8List.fromList([9, 8, 7, 6]), contentType: 'image/jpeg');
  }
}

YtmTrack _track(String id) => YtmTrack(
  videoId: id,
  title: 'Song $id',
  artist: 'Artist',
  durationSeconds: 180,
  artworkUrl: 'https://lh3.googleusercontent.com/art_$id=w120-h120',
);

Future<void> _waitFor(bool Function() condition, {String label = ''}) async {
  for (var i = 0; i < 600; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('timed out waiting: $label');
}

Map<String, Object> _smartOnPrefs({bool? wifiOnly}) => {
  'smart_download_settings_v1': jsonEncode({
    'enabled': true,
    'wifiOnly': ?wifiOnly,
    'lastRefreshedAt': DateTime.now().toUtc().toIso8601String(),
  }),
};

ProviderContainer _makeContainer({
  required _FakeNetworkStatusService network,
  required _FakeYtmApi api,
  required _RecordingBytesFetcher fetcher,
  required _RecordingLyricsProvider lyrics,
  InMemoryOfflineMediaStore? store,
  OnlineChecker? onlineChecker,
}) {
  return ProviderContainer(
    overrides: [
      networkStatusServiceProvider.overrideWithValue(network),
      onlineCheckerProvider.overrideWithValue(
        onlineChecker ?? () async => true,
      ),
      authControllerProvider.overrideWith(_SignedInAuth.new),
      offlineMediaStoreProvider.overrideWithValue(
        store ?? InMemoryOfflineMediaStore(),
      ),
      ytmInnerTubeClientProvider.overrideWithValue(api),
      audioBackendProvider.overrideWithValue(MockAudioBackend()),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: [lyrics], missCacheTtl: Duration.zero),
      ),
      lyricsTranslationServiceProvider.overrideWithValue(
        _NoOpTranslationService(),
      ),
      downloadBytesFetcherProvider.overrideWithValue(fetcher.call),
    ],
  );
}

class _StaticDownloadController extends DownloadController {
  _StaticDownloadController(this.initial);
  final DownloadsState initial;
  bool? lastSetWifiOnly;

  @override
  DownloadsState build() => initial;

  @override
  Future<void> setSmartWifiOnly(bool wifiOnly) async {
    lastSetWifiOnly = wifiOnly;
    state = state.copyWith(
      smartSettings: state.smartSettings.copyWith(wifiOnly: wifiOnly),
    );
  }
}

class _EmptyLibrary extends YtmAccountLibraryNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SmartDownloadSettings wifiOnly compatibility (#5)', () {
    test(
      'defaults to true for new and legacy saved JSON, persists false',
      () async {
        expect(const SmartDownloadSettings().wifiOnly, isTrue);
        expect(
          SmartDownloadSettings.fromJson({'enabled': true, 'maxTracks': 80})
              .wifiOnly,
          isTrue,
        );
        expect(
          SmartDownloadSettings.fromJson({'enabled': true, 'wifiOnly': false})
              .wifiOnly,
          isFalse,
        );

        SharedPreferences.setMockInitialValues(_smartOnPrefs());
        final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
        addTearDown(network.controller.close);
        final c1 = _makeContainer(
          network: network,
          api: _FakeYtmApi(),
          fetcher: _RecordingBytesFetcher(),
          lyrics: _RecordingLyricsProvider(),
        );
        addTearDown(c1.dispose);
        final ctrl1 = c1.read(downloadControllerProvider.notifier);
        await _waitFor(() => c1.read(downloadControllerProvider).isLoaded);
        expect(
          c1.read(downloadControllerProvider).smartSettings.wifiOnly,
          isTrue,
        );

        await ctrl1.setSmartWifiOnly(false);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        final c2 = _makeContainer(
          network: network,
          api: _FakeYtmApi(),
          fetcher: _RecordingBytesFetcher(),
          lyrics: _RecordingLyricsProvider(),
        );
        addTearDown(c2.dispose);
        c2.read(downloadControllerProvider);
        await _waitFor(() => c2.read(downloadControllerProvider).isLoaded);
        expect(
          c2.read(downloadControllerProvider).smartSettings.wifiOnly,
          isFalse,
        );
      },
    );

    test(
      'pre-load merge keeps saved wifiOnly unless user toggled it',
      () async {
        SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: false));
        final network = _FakeNetworkStatusService(NetworkStatus.metered);
        addTearDown(network.controller.close);
        final c = _makeContainer(
          network: network,
          api: _FakeYtmApi(),
          fetcher: _RecordingBytesFetcher(),
          lyrics: _RecordingLyricsProvider(),
        );
        addTearDown(c.dispose);
        final ctrl = c.read(downloadControllerProvider.notifier);
        // Dismiss banner before load finishes without touching wifiOnly.
        await ctrl.dismissSmartDownloadBanner();
        await _waitFor(() => c.read(downloadControllerProvider).isLoaded);
        expect(
          c.read(downloadControllerProvider).smartSettings.wifiOnly,
          isFalse,
        );
        expect(
          c.read(downloadControllerProvider).smartHold,
          SmartDownloadHoldReason.none,
        );
      },
    );
  });

  group('Wi-Fi hold for smart downloads (#1, #2, #3, #4, #6, #10, #10a)', () {
    test('metered holds smart audio/artwork/lyrics/collection images and unmetered resumes (#1)', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.metered);
      addTearDown(network.controller.close);
      final t1 = _track('smart_1');
      final api = _FakeYtmApi()
        ..likedSongs = [t1]
        ..libraryShelves = [
          YtmShelf(
            title: 'Playlists',
            items: [
              const YtmTrack(
                videoId: '',
                title: 'My Playlist',
                artist: 'Me',
                browseId: 'VLPL_SMART_1',
                artworkUrl:
                    'https://lh3.googleusercontent.com/col_smart=w544-h544',
              ),
            ],
          ),
        ]
        ..browseTracks = {
          'VLPL_SMART_1': [t1],
        };
      final fetcher = _RecordingBytesFetcher();
      final lyrics = _RecordingLyricsProvider();
      final c = _makeContainer(
        network: network,
        api: api,
        fetcher: fetcher,
        lyrics: lyrics,
      );
      addTearDown(c.dispose);

      final ctrl = c.read(downloadControllerProvider.notifier);
      await _waitFor(() => c.read(downloadControllerProvider).isLoaded);
      expect(
        c.read(downloadControllerProvider).smartHold,
        SmartDownloadHoldReason.waitingForWifi,
      );

      // Smart refresh updates the track list, but makes zero media/image/lyrics calls.
      await ctrl.refreshSmartDownloads();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final stateOnMetered = c.read(downloadControllerProvider);
      expect(stateOnMetered.collections.containsKey('VLPL_SMART_1'), isTrue);
      expect(
        stateOnMetered.activeTasks['smart_1']?.status,
        DownloadTaskStatus.queued,
      );
      expect(api.resolvedIds, isEmpty);
      expect(fetcher.audioUrls, isEmpty);
      expect(fetcher.imageUrls, isEmpty);
      expect(lyrics.fetchedIds, isEmpty);

      // Switch to unmetered Wi-Fi -> audio, artwork, lyrics, and collection images resume.
      network.emit(NetworkStatus.unmetered);
      await _waitFor(
        () =>
            c.read(downloadControllerProvider).isDownloaded('smart_1') &&
            c.read(downloadControllerProvider).items['smart_1']!.hasLyrics &&
            c
                .read(downloadControllerProvider)
                .offlineImageUrls
                .containsKey(collectionImageKey('VLPL_SMART_1')),
        label: 'smart resume on unmetered',
      );
      expect(
        c.read(downloadControllerProvider).smartHold,
        SmartDownloadHoldReason.none,
      );
      expect(api.resolvedIds, contains('smart_1'));
      expect(fetcher.audioUrls, isNotEmpty);
      expect(fetcher.imageUrls, isNotEmpty);
      expect(lyrics.fetchedIds, contains('smart_1'));
    });

    test('switching to metered mid-transfer suspends without failure or retryCount and keeps concurrency 1 (#2, #3)', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
      addTearDown(network.controller.close);
      final t1 = _track('mid_1');
      final api = _FakeYtmApi();
      final fetcher = _RecordingBytesFetcher()
        ..audioStarted['mid_1'] = Completer<void>()
        ..audioGates['mid_1'] = Completer<void>();
      final lyrics = _RecordingLyricsProvider();
      final c = _makeContainer(
        network: network,
        api: api,
        fetcher: fetcher,
        lyrics: lyrics,
      );
      addTearDown(c.dispose);

      final ctrl = c.read(downloadControllerProvider.notifier);
      await _waitFor(() => c.read(downloadControllerProvider).isLoaded);

      await ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
      await fetcher.audioStarted['mid_1']!.future;
      expect(
        c.read(downloadControllerProvider).activeTasks['mid_1']?.status,
        DownloadTaskStatus.downloading,
      );

      // Switch to metered before audio completes.
      network.emit(NetworkStatus.metered);
      await _waitFor(
        () =>
            c.read(downloadControllerProvider).smartHold ==
                SmartDownloadHoldReason.waitingForWifi &&
            c.read(downloadControllerProvider).activeTasks['mid_1']?.status ==
                DownloadTaskStatus.queued,
        label: 'smart suspended to queued',
      );

      final suspended = c
          .read(downloadControllerProvider)
          .activeTasks['mid_1']!;
      expect(suspended.retryCount, 0);
      expect(suspended.errorMessage, isNull);
      expect(suspended.progress, 0.0);

      // Switch back to unmetered -> restarts from scratch and completes.
      fetcher.audioGates.remove('mid_1');
      fetcher.audioStarted.remove('mid_1');
      network.emit(NetworkStatus.unmetered);
      await _waitFor(
        () => c.read(downloadControllerProvider).isDownloaded('mid_1'),
        label: 'smart completed after Wi-Fi return',
      );
      expect(fetcher.audioMaxInFlight, 1);
    });

    test('audioReceived track finishes saving even if connection switches to metered', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
      addTearDown(network.controller.close);
      final t1 = _track('recv_1');
      final api = _FakeYtmApi();
      final fetcher = _RecordingBytesFetcher()
        ..artworkStarted['art_recv_1'] = Completer<void>()
        ..artworkGates['art_recv_1'] = Completer<void>();
      final lyrics = _RecordingLyricsProvider();
      final c = _makeContainer(
        network: network,
        api: api,
        fetcher: fetcher,
        lyrics: lyrics,
      );
      addTearDown(c.dispose);

      final ctrl = c.read(downloadControllerProvider.notifier);
      await _waitFor(() => c.read(downloadControllerProvider).isLoaded);

      await ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
      await _waitFor(
        () =>
            c
                .read(downloadControllerProvider)
                .activeTasks['recv_1']
                ?.audioReceived ==
            true,
        label: 'audioReceived became true',
      );

      // Switching to metered now lets the received track finish saving.
      network.emit(NetworkStatus.metered);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        c.read(downloadControllerProvider).activeTasks['recv_1']?.status,
        DownloadTaskStatus.downloading,
      );
      fetcher.artworkGates['art_recv_1']!.complete();
      await _waitFor(
        () => c.read(downloadControllerProvider).isDownloaded('recv_1'),
        label: 'saved after audioReceived',
      );
    });

    test(
      'running smart track after smart disabled is cancelled on metered switch',
      () async {
        SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
        final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
        addTearDown(network.controller.close);
        final t1 = _track('off_run_1');
        final api = _FakeYtmApi();
        final fetcher = _RecordingBytesFetcher()
          ..audioStarted['off_run_1'] = Completer<void>()
          ..audioGates['off_run_1'] = Completer<void>();
        final lyrics = _RecordingLyricsProvider();
        final c = _makeContainer(
          network: network,
          api: api,
          fetcher: fetcher,
          lyrics: lyrics,
        );
        addTearDown(c.dispose);

        final ctrl = c.read(downloadControllerProvider.notifier);
        await _waitFor(() => c.read(downloadControllerProvider).isLoaded);

        await ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
        await fetcher.audioStarted['off_run_1']!.future;

        // Turn smart downloads off while t1 is still downloading.
        await ctrl.setSmartDownloadsEnabled(false);
        expect(
          c.read(downloadControllerProvider).activeTasks['off_run_1']?.status,
          DownloadTaskStatus.downloading,
        );

        // Switch to metered: t1 should be cancelled (not left waiting).
        network.emit(NetworkStatus.metered);
        await _waitFor(
          () => !c
              .read(downloadControllerProvider)
              .activeTasks
              .containsKey('off_run_1'),
          label: 'running smart cancelled on metered while smart off',
        );
      },
    );

    test('manual single, manual collection, and promoted waiting smart track download on metered (#4)', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.metered);
      addTearDown(network.controller.close);
      final smartWait = _track('sw_1');
      final smartPromote = _track('sw_2');
      final manualSingle = _track('ms_1');
      final manualColTrack = _track('mc_1');
      final api = _FakeYtmApi();
      final fetcher = _RecordingBytesFetcher();
      final lyrics = _RecordingLyricsProvider();
      final c = _makeContainer(
        network: network,
        api: api,
        fetcher: fetcher,
        lyrics: lyrics,
      );
      addTearDown(c.dispose);

      final ctrl = c.read(downloadControllerProvider.notifier);
      await _waitFor(() => c.read(downloadControllerProvider).isLoaded);

      await ctrl.downloadTracks([
        smartWait,
        smartPromote,
      ], priority: DownloadPriority.smart);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(api.resolvedIds, isEmpty);

      // Manual single downloads audio + lyrics on metered.
      await ctrl.downloadTrack(manualSingle);
      // Manual collection downloads track + lyrics + collection image on metered.
      await ctrl.saveCollection(
        id: 'VLPL_MANUAL',
        title: 'Manual PL',
        isPlaylist: true,
        tracks: [manualColTrack],
        artworkUrl: 'https://lh3.googleusercontent.com/col_manual=w544-h544',
      );
      // Promoting waiting smart track starts it immediately on metered.
      await ctrl.downloadTrack(smartPromote);

      await _waitFor(
        () =>
            c.read(downloadControllerProvider).isDownloaded('ms_1') &&
            c.read(downloadControllerProvider).items['ms_1']!.hasLyrics &&
            c.read(downloadControllerProvider).isDownloaded('mc_1') &&
            c.read(downloadControllerProvider).items['mc_1']!.hasLyrics &&
            c.read(downloadControllerProvider).isDownloaded('sw_2') &&
            c
                .read(downloadControllerProvider)
                .offlineImageUrls
                .containsKey(collectionImageKey('VLPL_MANUAL')),
        label: 'manual tracks and images complete on metered',
      );
      // Unpromoted smart track stays queued.
      expect(
        c.read(downloadControllerProvider).activeTasks['sw_1']?.status,
        DownloadTaskStatus.queued,
      );
      expect(api.resolvedIds, isNot(contains('sw_1')));
    });

    test('toggling wifiOnly off starts on metered, on suspends, and offline stays held (#6)', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.metered);
      addTearDown(network.controller.close);
      final t1 = _track('tog_1');
      final api = _FakeYtmApi();
      final fetcher = _RecordingBytesFetcher()
        ..audioStarted['tog_1'] = Completer<void>()
        ..audioGates['tog_1'] = Completer<void>();
      final lyrics = _RecordingLyricsProvider();
      final c = _makeContainer(
        network: network,
        api: api,
        fetcher: fetcher,
        lyrics: lyrics,
      );
      addTearDown(c.dispose);

      final ctrl = c.read(downloadControllerProvider.notifier);
      await _waitFor(() => c.read(downloadControllerProvider).isLoaded);

      await ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
      expect(
        c.read(downloadControllerProvider).smartHold,
        SmartDownloadHoldReason.waitingForWifi,
      );

      // Turn wifiOnly off -> starts immediately on metered.
      await ctrl.setSmartWifiOnly(false);
      await fetcher.audioStarted['tog_1']!.future;
      expect(
        c.read(downloadControllerProvider).smartHold,
        SmartDownloadHoldReason.none,
      );

      // Turn wifiOnly back on -> suspends without failure.
      await ctrl.setSmartWifiOnly(true);
      await _waitFor(
        () =>
            c.read(downloadControllerProvider).smartHold ==
                SmartDownloadHoldReason.waitingForWifi &&
            c.read(downloadControllerProvider).activeTasks['tog_1']?.status ==
                DownloadTaskStatus.queued,
        label: 're-enabled wifiOnly suspends',
      );

      // When offline, turning wifiOnly off keeps offline hold.
      network.emit(NetworkStatus.offline);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await ctrl.setSmartWifiOnly(false);
      expect(
        c.read(downloadControllerProvider).smartHold,
        SmartDownloadHoldReason.offline,
      );
    });

    test(
      'checking status holds smart downloads while allowing manual (#10)',
      () async {
        SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
        final network = _FakeNetworkStatusService(NetworkStatus.checking);
        addTearDown(network.controller.close);
        final smart = _track('chk_s');
        final manual = _track('chk_m');
        final api = _FakeYtmApi();
        final fetcher = _RecordingBytesFetcher();
        final lyrics = _RecordingLyricsProvider();
        final c = _makeContainer(
          network: network,
          api: api,
          fetcher: fetcher,
          lyrics: lyrics,
        );
        addTearDown(c.dispose);

        final ctrl = c.read(downloadControllerProvider.notifier);
        await _waitFor(() => c.read(downloadControllerProvider).isLoaded);
        expect(
          c.read(downloadControllerProvider).smartHold,
          SmartDownloadHoldReason.checking,
        );

        await ctrl.downloadTracks([smart], priority: DownloadPriority.smart);
        await ctrl.downloadTrack(manual);

        await _waitFor(
          () => c.read(downloadControllerProvider).isDownloaded('chk_m'),
          label: 'manual finishes while checking',
        );
        expect(
          c.read(downloadControllerProvider).activeTasks['chk_s']?.status,
          DownloadTaskStatus.queued,
        );
        expect(api.resolvedIds, isNot(contains('chk_s')));

        network.emit(NetworkStatus.unmetered);
        await _waitFor(
          () => c.read(downloadControllerProvider).isDownloaded('chk_s'),
          label: 'smart finishes once unmetered',
        );
      },
    );

    test('lyrics are kept when a hold starts and ends while the audio is being saved', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
      addTearDown(network.controller.close);
      final fetcher = _RecordingBytesFetcher()
        ..artworkStarted['art_keep_1'] = Completer<void>()
        ..artworkGates['art_keep_1'] = Completer<void>();
      final lyrics = _RecordingLyricsProvider()
        ..gates['keep_1'] = Completer<void>();
      final c = _makeContainer(
        network: network,
        api: _FakeYtmApi(),
        fetcher: fetcher,
        lyrics: lyrics,
      );
      addTearDown(c.dispose);
      final ctrl = c.read(downloadControllerProvider.notifier);
      DownloadsState read() => c.read(downloadControllerProvider);
      await _waitFor(() => read().isLoaded);

      await ctrl.downloadTracks([
        _track('keep_1'),
      ], priority: DownloadPriority.smart);
      await _waitFor(
        () =>
            read().activeTasks['keep_1']?.audioReceived == true &&
            lyrics.fetchedIds.contains('keep_1'),
        label: 'audio received while lyrics are running',
      );

      network.emit(NetworkStatus.metered);
      await _waitFor(
        () => read().smartHold == SmartDownloadHoldReason.waitingForWifi,
      );
      network.emit(NetworkStatus.unmetered);
      await _waitFor(() => read().smartHold == SmartDownloadHoldReason.none);
      lyrics.gates['keep_1']!.complete();
      await _waitFor(
        () => !read().lyricsTasks.containsKey('keep_1'),
        label: 'lyrics fetched before the audio is saved',
      );
      fetcher.artworkGates['art_keep_1']!.complete();
      await _waitFor(() => read().isDownloaded('keep_1'));
      expect(read().items['keep_1']!.hasLyrics, isTrue);
    });

    test('saving an already downloaded song in a manual collection starts its held lyrics', () async {
      final store = InMemoryOfflineMediaStore();
      final track = _track('own_1');
      await store.saveTrack(
        record: DownloadedTrackRecord(
          track: track,
          mimeType: 'audio/mp4',
          audioSizeBytes: 100,
          hasLyrics: false,
          downloadedAt: DateTime.utc(2026, 12, 29),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3]),
      );
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.metered);
      addTearDown(network.controller.close);
      final lyrics = _RecordingLyricsProvider();
      final c = _makeContainer(
        network: network,
        api: _FakeYtmApi(),
        fetcher: _RecordingBytesFetcher(),
        lyrics: lyrics,
        store: store,
      );
      addTearDown(c.dispose);
      final ctrl = c.read(downloadControllerProvider.notifier);
      DownloadsState read() => c.read(downloadControllerProvider);
      await _waitFor(() => read().isLoaded);

      ctrl.retryLyrics(track);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(lyrics.fetchedIds, isEmpty);
      expect(read().lyricsTasks['own_1']?.status, LyricsTaskStatus.queued);

      await ctrl.saveCollection(
        id: 'PL_manual',
        title: 'Manual',
        isPlaylist: true,
        tracks: [track],
      );
      await _waitFor(
        () => read().items['own_1']!.hasLyrics,
        label: 'held lyrics start once the song is owned manually',
      );
    });
    test('held smart lyrics stay queued while manual lyrics proceed, and running smart-only lyrics suspend and resume (#10a)', () async {
      final store = InMemoryOfflineMediaStore();
      final smartTrack = _track('lyr_smart');
      final manualTrack = _track('lyr_manual');
      await store.saveTrack(
        record: DownloadedTrackRecord(
          track: smartTrack,
          mimeType: 'audio/mp4',
          audioSizeBytes: 100,
          hasLyrics: false,
          downloadedAt: DateTime.utc(2026, 12, 29),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3]),
      );
      await store.saveTrack(
        record: DownloadedTrackRecord(
          track: manualTrack,
          mimeType: 'audio/mp4',
          audioSizeBytes: 100,
          hasLyrics: false,
          downloadedAt: DateTime.utc(2026, 12, 29),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3]),
      );
      SharedPreferences.setMockInitialValues({
        ..._smartOnPrefs(wifiOnly: true),
        'downloads_standalone_track_ids_v1': ['lyr_manual'],
        'download_collections_v1': jsonEncode([
          DownloadedCollectionRecord.withTracks(
            id: smartOfflineMixCollectionId,
            title: 'Offline Mix',
            isPlaylist: true,
            isSmart: true,
            tracks: [smartTrack],
            downloadedAt: DateTime.utc(2026, 12, 29),
          ).toJson(),
        ]),
      });

      final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
      addTearDown(network.controller.close);
      final lyrics = _RecordingLyricsProvider()
        ..started['lyr_smart'] = Completer<void>()
        ..gates['lyr_smart'] = Completer<void>();
      final c = _makeContainer(
        network: network,
        api: _FakeYtmApi(),
        fetcher: _RecordingBytesFetcher(),
        lyrics: lyrics,
        store: store,
      );
      addTearDown(c.dispose);

      final ctrl = c.read(downloadControllerProvider.notifier);
      await _waitFor(() => c.read(downloadControllerProvider).isLoaded);

      // Start smart-only lyrics on unmetered, then queue manual lyrics behind it.
      ctrl.retryLyrics(smartTrack);
      await lyrics.started['lyr_smart']!.future;
      ctrl.retryLyrics(manualTrack);
      expect(
        c.read(downloadControllerProvider).lyricsTasks['lyr_smart']?.status,
        LyricsTaskStatus.downloading,
      );
      expect(
        c.read(downloadControllerProvider).lyricsTasks['lyr_manual']?.status,
        LyricsTaskStatus.queued,
      );

      // Switch to metered: running smart-only lyrics suspends to queued,
      // manual lyrics runs and completes immediately!
      network.emit(NetworkStatus.metered);
      await _waitFor(
        () => c.read(downloadControllerProvider).items['lyr_manual']!.hasLyrics,
        label: 'manual lyrics completes on metered',
      );
      expect(
        c.read(downloadControllerProvider).lyricsTasks['lyr_smart']?.status,
        LyricsTaskStatus.queued,
      );
      expect(
        c.read(downloadControllerProvider).items['lyr_smart']!.hasLyrics,
        isFalse,
      );

      // Switch back to unmetered: smart-only lyrics resumes and saves.
      lyrics.gates.remove('lyr_smart');
      lyrics.started.remove('lyr_smart');
      network.emit(NetworkStatus.unmetered);
      await _waitFor(
        () => c.read(downloadControllerProvider).items['lyr_smart']!.hasLyrics,
        label: 'smart lyrics resumes on unmetered',
      );
    });
  });

  group('Offline failure handling (#315: #7, #8, #10b)', () {
    test('platform offline for >30 min does not spend retries and resumes on reconnect (#7)', () {
      fakeAsync((async) {
        SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
        final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
        final t1 = _track('off_plat_1');
        final api = _FakeYtmApi()..nullResolveIds.add('off_plat_1');
        final fetcher = _RecordingBytesFetcher();
        final lyrics = _RecordingLyricsProvider();
        var onlineChecks = 0;

        final c = _makeContainer(
          network: network,
          api: api,
          fetcher: fetcher,
          lyrics: lyrics,
          onlineChecker: () async {
            onlineChecks++;
            return false;
          },
        );

        final ctrl = c.read(downloadControllerProvider.notifier);
        async.flushMicrotasks();

        // Switch to offline before/as failure occurs.
        network.emit(NetworkStatus.offline);
        async.flushMicrotasks();
        ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
        async.flushMicrotasks();
        expect(
          c.read(downloadControllerProvider).smartHold,
          SmartDownloadHoldReason.offline,
        );

        // Stay offline for 45 minutes: no retries spent, no probes made.
        async.elapse(const Duration(minutes: 45));
        final waiting = c
            .read(downloadControllerProvider)
            .activeTasks['off_plat_1']!;
        expect(waiting.status, DownloadTaskStatus.queued);
        expect(waiting.retryCount, 0);
        expect(onlineChecks, 0);

        // Reconnect to unmetered Wi-Fi -> resumes and succeeds.
        api.nullResolveIds.remove('off_plat_1');
        network.emit(NetworkStatus.unmetered);
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 1));

        expect(
          c.read(downloadControllerProvider).isDownloaded('off_plat_1'),
          isTrue,
        );
        c.dispose();
        network.controller.close();
      });
    });

    test('onlineChecker offline holds smart queue for >30 min with 1/2/5m probes and resumes without spending retryCount (#7)', () {
      fakeAsync((async) {
        SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
        final network = _FakeNetworkStatusService(NetworkStatus.unsupported);
        final t1 = _track('off_probe_1');
        final api = _FakeYtmApi()..nullResolveIds.add('off_probe_1');
        final fetcher = _RecordingBytesFetcher();
        final lyrics = _RecordingLyricsProvider();
        var isOnline = false;
        final probeTimes = <Duration>[];
        var elapsed = Duration.zero;

        final c = _makeContainer(
          network: network,
          api: api,
          fetcher: fetcher,
          lyrics: lyrics,
          onlineChecker: () async {
            probeTimes.add(elapsed);
            return isOnline;
          },
        );

        final ctrl = c.read(downloadControllerProvider.notifier);
        async.flushMicrotasks();

        ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
        async.flushMicrotasks();

        // Initial failure triggered 1 check -> offline -> held with retryCount == 0.
        expect(probeTimes.length, 1);
        expect(
          c.read(downloadControllerProvider).smartHold,
          SmartDownloadHoldReason.offline,
        );
        final held = c
            .read(downloadControllerProvider)
            .activeTasks['off_probe_1']!;
        expect(held.status, DownloadTaskStatus.queued);
        expect(held.retryCount, 0);
        expect(held.retryAt, isNull);

        // Advance 38 minutes in 1-minute steps so we record exact probe times:
        // Expected periodic probes at +1m, +3m (+2m), +8m (+5m), +13m, +18m, +23m, +28m, +33m, +38m.
        for (var m = 1; m <= 38; m++) {
          elapsed = Duration(minutes: m);
          async.elapse(const Duration(minutes: 1));
        }
        expect(probeTimes, [
          Duration.zero,
          const Duration(minutes: 1),
          const Duration(minutes: 3),
          const Duration(minutes: 8),
          const Duration(minutes: 13),
          const Duration(minutes: 18),
          const Duration(minutes: 23),
          const Duration(minutes: 28),
          const Duration(minutes: 33),
          const Duration(minutes: 38),
        ]);
        expect(
          c
              .read(downloadControllerProvider)
              .activeTasks['off_probe_1']
              ?.retryCount,
          0,
        );

        // Internet returns -> next probe clears hold and downloads the song.
        isOnline = true;
        api.nullResolveIds.remove('off_probe_1');
        elapsed = const Duration(minutes: 43);
        async.elapse(const Duration(minutes: 5));
        async.flushMicrotasks();

        expect(
          c.read(downloadControllerProvider).smartHold,
          SmartDownloadHoldReason.none,
        );
        expect(
          c.read(downloadControllerProvider).isDownloaded('off_probe_1'),
          isTrue,
        );
        c.dispose();
        network.controller.close();
      });
    });

    test('does not probe onlineChecker while waitingForWifi or when no smart work is waiting (#10b)', () {
      fakeAsync((async) {
        SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
        final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
        final t1 = _track('noprobe_1');
        final api = _FakeYtmApi()..nullResolveIds.add('noprobe_1');
        final fetcher = _RecordingBytesFetcher();
        final lyrics = _RecordingLyricsProvider();
        var probeCalls = 0;

        final c = _makeContainer(
          network: network,
          api: api,
          fetcher: fetcher,
          lyrics: lyrics,
          onlineChecker: () async {
            probeCalls++;
            return false;
          },
        );

        final ctrl = c.read(downloadControllerProvider.notifier);
        async.flushMicrotasks();

        ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
        async.flushMicrotasks();
        expect(probeCalls, 1); // Initial failure check set _internetLost.
        expect(
          c.read(downloadControllerProvider).smartHold,
          SmartDownloadHoldReason.offline,
        );

        // Switch to metered (waitingForWifi): zero probes over 30 minutes.
        network.emit(NetworkStatus.metered);
        async.flushMicrotasks();
        expect(
          c.read(downloadControllerProvider).smartHold,
          SmartDownloadHoldReason.waitingForWifi,
        );
        async.elapse(const Duration(minutes: 30));
        expect(probeCalls, 1);

        // Switch back to unmetered: immediate probe fires once (+1 -> 2).
        network.emit(NetworkStatus.unmetered);
        async.flushMicrotasks();
        expect(probeCalls, 2);

        // Cancel waiting smart track -> no waiting smart work -> zero probes over 30 minutes.
        ctrl.cancelDownload('noprobe_1');
        async.flushMicrotasks();
        async.elapse(const Duration(minutes: 30));
        expect(probeCalls, 2);

        c.dispose();
        network.controller.close();
      });
    });

    test('online failure stops after 3 retries and HTTP 429 skips offline check (#8)', () {
      fakeAsync((async) {
        SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
        final prevClock = downloadRetryClock;
        final base = DateTime.utc(2026, 12, 29, 12, 0);
        var now = base;
        downloadRetryClock = () => now;
        addTearDown(() => downloadRetryClock = prevClock);

        final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
        final t429 = _track('err_429');
        final tOnlineFail = _track('err_online');
        final api = _FakeYtmApi()
          ..nullResolveIds.add('err_online')
          ..resolveErrors['err_429'] = DioException(
            requestOptions: RequestOptions(path: '/player'),
            response: Response<void>(
              requestOptions: RequestOptions(path: '/player'),
              statusCode: 429,
            ),
            type: DioExceptionType.badResponse,
          );
        final fetcher = _RecordingBytesFetcher();
        final lyrics = _RecordingLyricsProvider();
        var onlineChecks = 0;

        final c = _makeContainer(
          network: network,
          api: api,
          fetcher: fetcher,
          lyrics: lyrics,
          onlineChecker: () async {
            onlineChecks++;
            return true;
          },
        );

        final ctrl = c.read(downloadControllerProvider.notifier);
        async.flushMicrotasks();

        // 1) HTTP 429: skips onlineChecker and fails after 3 retries (4 attempts).
        ctrl.downloadTracks([t429], priority: DownloadPriority.smart);
        async.flushMicrotasks();
        for (final d in const [
          Duration(minutes: 1, seconds: 1),
          Duration(minutes: 5, seconds: 1),
          Duration(minutes: 15, seconds: 1),
        ]) {
          now = now.add(d);
          async.elapse(d);
          async.flushMicrotasks();
        }
        expect(
          c.read(downloadControllerProvider).activeTasks['err_429']?.status,
          DownloadTaskStatus.failed,
        );
        expect(onlineChecks, 0);

        // 2) Online non-HTTP failure: checks onlineChecker, still stops after 3 retries.
        ctrl.downloadTracks([tOnlineFail], priority: DownloadPriority.smart);
        async.flushMicrotasks();
        for (final d in const [
          Duration(minutes: 1, seconds: 1),
          Duration(minutes: 5, seconds: 1),
          Duration(minutes: 15, seconds: 1),
        ]) {
          now = now.add(d);
          async.elapse(d);
          async.flushMicrotasks();
        }
        expect(
          c.read(downloadControllerProvider).activeTasks['err_online']?.status,
          DownloadTaskStatus.failed,
        );
        expect(onlineChecks, 4);

        c.dispose();
        network.controller.close();
      });
    });

    test('promoting a track to manual while offline check is in flight treats it as manual failure', () async {
      SharedPreferences.setMockInitialValues(_smartOnPrefs(wifiOnly: true));
      final network = _FakeNetworkStatusService(NetworkStatus.unmetered);
      addTearDown(network.controller.close);
      final t1 = _track('promo_check_1');
      final api = _FakeYtmApi()..nullResolveIds.add('promo_check_1');
      final checkStarted = Completer<void>();
      final checkGate = Completer<bool>();
      final c = _makeContainer(
        network: network,
        api: api,
        fetcher: _RecordingBytesFetcher(),
        lyrics: _RecordingLyricsProvider(),
        onlineChecker: () {
          if (!checkStarted.isCompleted) checkStarted.complete();
          return checkGate.future;
        },
      );
      addTearDown(c.dispose);

      final ctrl = c.read(downloadControllerProvider.notifier);
      await _waitFor(() => c.read(downloadControllerProvider).isLoaded);

      await ctrl.downloadTracks([t1], priority: DownloadPriority.smart);
      await checkStarted.future;

      // Promote to manual while onlineChecker is awaiting.
      await ctrl.downloadTrack(t1);
      checkGate.complete(false);

      await _waitFor(
        () =>
            c
                .read(downloadControllerProvider)
                .activeTasks['promo_check_1']
                ?.status ==
            DownloadTaskStatus.failed,
        label: 'promoted track fails as manual',
      );
      expect(
        c
            .read(downloadControllerProvider)
            .activeTasks['promo_check_1']
            ?.priority,
        DownloadPriority.singleManual,
      );
      expect(
        c.read(downloadControllerProvider).smartHold,
        SmartDownloadHoldReason.none,
      );
    });
  });

  group('UI: Settings and Downloads page hold banners & layout (#9)', () {
    DownloadsState stateWithSmartHold(
      SmartDownloadHoldReason hold, {
      bool wifiOnly = true,
      int smartCount = 3,
    }) {
      return DownloadsState(
        isLoaded: true,
        smartHold: hold,
        smartSettings: SmartDownloadSettings(enabled: true, wifiOnly: wifiOnly),
        activeTasks: {
          for (var i = 1; i <= smartCount; i++)
            'sw_$i': DownloadProgress(
              track: _track('sw_$i'),
              status: DownloadTaskStatus.queued,
              progress: 0,
              priority: DownloadPriority.smart,
              sequence: i,
            ),
        },
      );
    }

    Future<void> pumpSettings(
      WidgetTester tester, {
      required DownloadsState downloads,
      required NetworkStatus networkStatus,
      Locale locale = const Locale('ja'),
      double textScale = 1.0,
      Size size = const Size(360, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final net = _FakeNetworkStatusService(networkStatus);
      addTearDown(net.controller.close);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            networkStatusServiceProvider.overrideWithValue(net),
            downloadControllerProvider.overrideWith(
              () => _StaticDownloadController(downloads),
            ),
            ytmAccountLibraryProvider.overrideWith(_EmptyLibrary.new),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
          ],
          child: MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: kAppLocalizationsDelegates,
            theme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: const Scaffold(body: DownloadsSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pumpDownloadsTab(
      WidgetTester tester, {
      required DownloadsState downloads,
      Locale locale = const Locale('ja'),
      double textScale = 1.0,
      Size size = const Size(360, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final net = _FakeNetworkStatusService(NetworkStatus.metered);
      addTearDown(net.controller.close);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            networkStatusServiceProvider.overrideWithValue(net),
            ytmInnerTubeClientProvider.overrideWithValue(_FakeYtmApi()),
            authControllerProvider.overrideWith(_SignedInAuth.new),
            downloadControllerProvider.overrideWith(
              () => _StaticDownloadController(downloads),
            ),
            ytmAccountLibraryProvider.overrideWith(_EmptyLibrary.new),
            audioBackendProvider.overrideWithValue(MockAudioBackend()),
            playerOverlayControllerProvider.overrideWithValue(
              PlayerOverlayController(),
            ),
          ],
          child: MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: kAppLocalizationsDelegates,
            theme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: const LibraryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library_filter_downloads')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'settings hides Wi-Fi switch on unsupported and shows switch + hold reason on mobile',
      (tester) async {
        await pumpSettings(
          tester,
          downloads: stateWithSmartHold(SmartDownloadHoldReason.none),
          networkStatus: NetworkStatus.unsupported,
        );
        expect(
          find.byKey(const Key('settings_smart_wifi_only_switch')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('settings_smart_downloads_hold_row')),
          findsNothing,
        );

        await pumpSettings(
          tester,
          downloads: stateWithSmartHold(SmartDownloadHoldReason.waitingForWifi),
          networkStatus: NetworkStatus.metered,
        );
        expect(
          find.byKey(const Key('settings_smart_wifi_only_switch')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('settings_smart_downloads_hold_row')),
          findsOneWidget,
        );
        expect(find.textContaining('Wi-Fi 接続を待っています'), findsOneWidget);

        await pumpSettings(
          tester,
          downloads: stateWithSmartHold(SmartDownloadHoldReason.offline),
          networkStatus: NetworkStatus.offline,
        );
        expect(
          find.byKey(const Key('settings_smart_downloads_hold_row')),
          findsOneWidget,
        );
        expect(find.textContaining('インターネット接続を待っています'), findsOneWidget);
      },
    );

    testWidgets(
      'downloads page shows waiting reason for Wi-Fi / offline and default while checking',
      (tester) async {
        await pumpDownloadsTab(
          tester,
          downloads: stateWithSmartHold(SmartDownloadHoldReason.waitingForWifi),
        );
        expect(
          find.byKey(const Key('download_queue_smart_summary')),
          findsOneWidget,
        );
        expect(find.textContaining('Wi-Fi 接続を待っています'), findsOneWidget);

        await pumpDownloadsTab(
          tester,
          downloads: stateWithSmartHold(SmartDownloadHoldReason.offline),
        );
        expect(find.textContaining('インターネット接続を待っています'), findsOneWidget);

        await pumpDownloadsTab(
          tester,
          downloads: stateWithSmartHold(SmartDownloadHoldReason.checking),
        );
        expect(find.textContaining('スマートダウンロード 3曲'), findsOneWidget);
      },
    );

    testWidgets(
      'no overflow at 360pt + 1.3x text scale, Arabic RTL, and 915x412 landscape',
      (tester) async {
        for (final cfg in const [
          (locale: Locale('ja'), scale: 1.3, size: Size(360, 800)),
          (locale: Locale('ar'), scale: 1.3, size: Size(360, 800)),
          (locale: Locale('de'), scale: 1.3, size: Size(915, 412)),
        ]) {
          await pumpSettings(
            tester,
            downloads: stateWithSmartHold(
              SmartDownloadHoldReason.waitingForWifi,
              smartCount: 12,
            ),
            networkStatus: NetworkStatus.metered,
            locale: cfg.locale,
            textScale: cfg.scale,
            size: cfg.size,
          );
          expect(tester.takeException(), isNull);

          await pumpDownloadsTab(
            tester,
            downloads: stateWithSmartHold(
              SmartDownloadHoldReason.offline,
              smartCount: 12,
            ),
            locale: cfg.locale,
            textScale: cfg.scale,
            size: cfg.size,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
