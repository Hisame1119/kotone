import 'package:ytm_lyrics_ios/core/app_message.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/audio/local_demo_loader.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/autoplay_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_history_provider.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

class _FakeYtmApiClient implements YtmApiClient {
  int resolveStreamCallCount = 0;
  final List<String> historyCalls = [];
  final List<({String cpn, double start, double end})> watchTimeCalls = [];
  final List<bool> allowPremiumCalls = [];

  /// true なら履歴セッション開始が null（未ログイン相当）を返す。
  bool historySessionNull = false;

  /// 自動再生（RDAMVM）の応答と呼び出し記録。
  List<YtmTrack> autoplayQueue = const [
    YtmTrack(videoId: 'auto_c', title: 'Auto C', artist: 'X'),
    YtmTrack(videoId: 'auto_d', title: 'Auto D', artist: 'X'),
  ];
  final List<String> autoplaySeeds = [];
  Object? autoplayError;
  Completer<YtmWatchNextResult>? autoplayCompleter;

  /// watch-next のキューを差し替える（ID の補完の確認用）。
  List<YtmTrack>? watchNextQueue;

  /// 公式再生履歴の返り値（null は未ログイン相当）。
  List<YtmTrack>? playbackHistory;
  Object? playbackHistoryError;
  Completer<List<YtmTrack>?>? playbackHistoryCompleter;
  int playbackHistoryCalls = 0;
  final List<CancelToken?> playbackHistoryTokens = [];

  /// 解決したストリームの有効期限（既定 6 時間後）。期限切れの再現用。
  Duration streamExpiresIn = const Duration(hours: 6);

  /// ストリーム尺の差し替え（null は既定 180 秒）。
  int? streamDurationSecondsOverride;
  bool streamNoDuration = false;
  Completer<void>? resolveGate;
  Object? resolveError;
  Completer<YtmWatchNextResult>? delayedWatchNextCompleter;
  final Map<String, int> perTrackStreamCount = {};

  final trackA = const YtmTrack(
    videoId: 'track_a',
    title: 'Horizon One',
    artist: 'Artist Alpha',
    durationSeconds: 180,
  );
  final trackB = const YtmTrack(
    videoId: 'track_b',
    title: 'Horizon Two',
    artist: 'Artist Beta',
    durationSeconds: 200,
  );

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
  }) async => [trackA, trackB];

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    if (playlistId != null && playlistId.startsWith('RDAMVM')) {
      autoplaySeeds.add(videoId);
      final error = autoplayError;
      if (error != null) throw error;
      final pending = autoplayCompleter;
      if (pending != null) return pending.future;
      // 公式と同じく先頭は種の曲
      return YtmWatchNextResult(
        queue: [
          YtmTrack(videoId: videoId, title: 'seed', artist: 'X'),
          ...autoplayQueue,
        ],
      );
    }
    final completer = delayedWatchNextCompleter;
    if (videoId == 'track_a' && completer != null) {
      return completer.future;
    }
    return YtmWatchNextResult(
      queue: watchNextQueue ?? [trackA, trackB],
      lyricsBrowseId: 'MPLYt_$videoId',
      relatedBrowseId: 'MPTRt_$videoId',
    );
  }

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    return [
      YtmShelf(title: 'Related For $browseId', items: [trackB]),
    ];
  }

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    historyCalls.add(videoId);
    if (historySessionNull) return null;
    return YtmPlaybackHistorySession(
      cpn: 'cpn_$videoId',
      credentials: YtmAuthCredentials(
        rawCookie: 'SAPISID=x',
        sapisid: 'x',
        savedAt: DateTime.utc(2026),
      ),
      watchtimeUrl: 'https://s.youtube.com/api/stats/watchtime',
    );
  }

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async {
    watchTimeCalls.add((
      cpn: session.cpn,
      start: startSeconds,
      end: endSeconds,
    ));
    return true;
  }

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
  }) async => [trackA, trackB];

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmAccountInfo?> fetchAccountInfo({
    YtmAuthCredentials? overrideCredentials,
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
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async =>
      const [];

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
  }) async {
    playbackHistoryCalls++;
    playbackHistoryTokens.add(cancelToken);
    final completer = playbackHistoryCompleter;
    if (completer != null) return completer.future;
    final error = playbackHistoryError;
    if (error != null) throw error;
    return playbackHistory;
  }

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
    resolveStreamCallCount++;
    allowPremiumCalls.add(allowPremium);
    final gate = resolveGate;
    if (gate != null) await gate.future;
    final error = resolveError;
    if (error != null) throw error;
    final count = (perTrackStreamCount[videoId] ?? 0) + 1;
    perTrackStreamCount[videoId] = count;
    return YtmStreamInfo(
      videoId: videoId,
      url:
          'https://rr1.googlevideo.com/videoplayback?v=$videoId&attempt=$count',
      mimeType: 'audio/mp4',
      bitrate: 129000,
      durationSeconds: streamNoDuration
          ? null
          : (streamDurationSecondsOverride ?? 180),
      expiresAt: DateTime.now().add(streamExpiresIn),
    );
  }
}

class _FakeLyricsProvider implements LyricsProvider {
  Completer<LyricsDocument?>? delayedTrackACompleter;

  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    if (query.videoId == 'track_a' && delayedTrackACompleter != null) {
      return delayedTrackACompleter!.future;
    }
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      syncLevel: LyricsSyncLevel.line,
      lines: [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 5000,
          spans: const [],
          text: 'Line for ${query.videoId}',
        ),
      ],
      source: LyricsProviderType.unison,
    );
  }
}

class _NoOpLyricsTranslationService extends LyricsTranslationService {
  _NoOpLyricsTranslationService() : super(dio: Dio());

  @override
  Future<LyricsDocument> enhanceDocument(
    LyricsDocument doc, {
    required TranslationTargetLanguage targetLanguage,
    bool generateTranslation = true,
    bool generateTransliteration = true,
    CancelToken? cancelToken,
  }) async {
    return doc;
  }
}

class _TestAuth extends AuthController {
  _TestAuth(this.initial);

  final YtmAuthState initial;

  @override
  YtmAuthState build() => initial;

  void set(YtmAuthState next) => state = next;
}

YtmAuthState _signedIn(String sapisid) => YtmAuthState(
  credentials: YtmAuthCredentials(
    rawCookie: 'SAPISID=$sapisid',
    sapisid: sapisid,
    savedAt: DateTime.utc(2026),
  ),
);

Future<void> _flushMicrotasks() async {
  await Future<void>.delayed(const Duration(milliseconds: 20));
}

class _GatedOfflineMediaStore extends InMemoryOfflineMediaStore {
  final Map<String, Completer<void>> getRecordGates = {};

  @override
  Future<DownloadedTrackRecord?> getRecord(String videoId) async {
    final gate = getRecordGates[videoId];
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    return super.getRecord(videoId);
  }
}

void main() {
  late _FakeYtmApiClient fakeApi;
  late MockAudioBackend mockBackend;
  late _FakeLyricsProvider fakeLyrics;
  late ProviderContainer container;
  late InMemoryOfflineMediaStore offlineStore;

  /// オンライン判定の差し替え（既定オンライン。実DNSへ依存させない）。
  bool fakeOnline = true;
  int onlineCheckCalls = 0;
  Object? onlineCheckError;
  Completer<bool>? onlineCheckCompleter;

  Future<bool> fakeOnlineChecker() async {
    onlineCheckCalls++;
    final completer = onlineCheckCompleter;
    if (completer != null) return completer.future;
    final error = onlineCheckError;
    if (error != null) throw error;
    return fakeOnline;
  }

  Future<void> saveDownloaded(YtmTrack track, {int? durationMs}) {
    return offlineStore.saveTrack(
      record: DownloadedTrackRecord(
        track: track,
        mimeType: 'audio/mp4',
        audioSizeBytes: 4,
        durationMs: durationMs,
        downloadedAt: DateTime.utc(2026),
      ),
      audioBytes: Uint8List.fromList([0, 1, 2, 3]),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fakeApi = _FakeYtmApiClient();
    mockBackend = MockAudioBackend();
    fakeLyrics = _FakeLyricsProvider();
    offlineStore = InMemoryOfflineMediaStore();
    fakeOnline = true;
    onlineCheckCalls = 0;
    onlineCheckError = null;
    onlineCheckCompleter = null;
    container = ProviderContainer(
      overrides: [
        onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
        ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
        audioBackendProvider.overrideWithValue(mockBackend),
        offlineMediaStoreProvider.overrideWithValue(offlineStore),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: [fakeLyrics]),
        ),
        lyricsTranslationServiceProvider.overrideWithValue(
          _NoOpLyricsTranslationService(),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
  });

  test(
    'playTrack resolves audio, populates queue/related/lyrics, records recent',
    () async {
      final controller = container.read(playerControllerProvider.notifier);

      await controller.playTrack(fakeApi.trackA);
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'track_a');
      expect(state.isPlaying, isTrue);
      expect(state.queue.map((t) => t.videoId), ['track_a', 'track_b']);
      expect(state.relatedShelves, hasLength(1));
      expect(state.relatedShelves.first.title, 'Related For MPTRt_track_a');
      expect(state.lyricsOutcome?.document.videoId, 'track_a');
      expect(state.recentTracks.first.videoId, 'track_a');
    },
  );

  test(
    'skipToNext, skipToPrevious, and repeat/completion work correctly',
    () async {
      final controller = container.read(playerControllerProvider.notifier);

      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      // 3秒以上進んだ状態で「前の曲」すると先頭シークになる
      mockBackend.simulatePosition(6500);
      await controller.skipToPrevious();
      expect(mockBackend.currentPositionMs, 0);
      expect(container.read(playerControllerProvider).currentIndex, 0);

      // 「次の曲」で track_b へ進む
      await controller.skipToNext();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );

      // Repeat one 時は完了で同曲を 0ms から再再生
      controller.cycleRepeatMode(); // off -> all
      controller.cycleRepeatMode(); // all -> one
      mockBackend.simulatePosition(12000);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
      expect(mockBackend.currentPositionMs, 0);

      // Repeat all 時は末尾完了で先頭 track_a へ戻る
      controller.cycleRepeatMode(); // one -> off
      controller.cycleRepeatMode(); // off -> all
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
    },
  );

  test(
    'completion advance retries play when the backend does not start playback',
    () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.playbackStartWatchdogDelay = const Duration(milliseconds: 50);

      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
      final playCallsBefore = mockBackend.playCallCount;

      // 次曲への自動遷移で再生開始が空振りする状態を再現する
      mockBackend.playStartFailuresRemaining = 1;
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
      expect(container.read(playerControllerProvider).isPlaying, isFalse);

      // 開始確認により再生指示が再送され、再生が始まる
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();
      expect(mockBackend.playCallCount, greaterThan(playCallsBefore + 1));
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
    },
  );

  test(
    'stale completion during next track load does not skip another track',
    () async {
      final controller = container.read(playerControllerProvider.notifier);
      const trackC = YtmTrack(
        videoId: 'track_c',
        title: 'Horizon Three',
        artist: 'Artist Gamma',
        durationSeconds: 210,
      );
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB, trackC]);
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).currentIndex, 0);

      // 次曲ロード中に前曲の完了が再発行される競合を再現する。
      mockBackend.emitCompletedDuringSetAudioSource = true;
      mockBackend.simulateCompleted();
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'track_b');
      expect(state.currentIndex, 1);
    },
  );

  test('sleep timer fires and pauses, cancel prevents firing', () async {
    final controller = container.read(playerControllerProvider.notifier);
    await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
    await _flushMicrotasks();
    expect(container.read(playerControllerProvider).isPlaying, isTrue);

    controller.setSleepTimer(const Duration(milliseconds: 60));
    expect(container.read(playerControllerProvider).hasSleepTimer, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    await _flushMicrotasks();
    var state = container.read(playerControllerProvider);
    expect(state.hasSleepTimer, isFalse);
    expect(state.isPlaying, isFalse);
    expect(state.currentTrack?.videoId, 'track_a');

    await controller.togglePlayPause();
    await _flushMicrotasks();
    controller.setSleepTimer(const Duration(milliseconds: 60));
    controller.clearSleepTimer();
    await Future<void>.delayed(const Duration(milliseconds: 160));
    await _flushMicrotasks();
    state = container.read(playerControllerProvider);
    expect(state.hasSleepTimer, isFalse);
    expect(state.isPlaying, isTrue);
  });

  test(
    'sleep timer at track end does not advance; manual skip cancels',
    () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      controller.setSleepTimerAtTrackEnd();
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      var state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'track_a');
      expect(state.currentIndex, 0);
      expect(state.hasSleepTimer, isFalse);
      expect(state.isPlaying, isFalse);

      await controller.togglePlayPause();
      await _flushMicrotasks();
      controller.setSleepTimerAtTrackEnd();
      await controller.skipToNext();
      await _flushMicrotasks();
      state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'track_b');
      expect(state.hasSleepTimer, isFalse);
    },
  );

  group('sleep timer across track changes (#308)', () {
    PlayerQueueState read() => container.read(playerControllerProvider);

    /// Holds a start at its first wait (the download record of [videoId]).
    (ProviderContainer, Completer<void>) gatedContainer(String videoId) {
      final gate = Completer<void>();
      final store = _GatedOfflineMediaStore()..getRecordGates[videoId] = gate;
      final local = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
          audioBackendProvider.overrideWithValue(mockBackend),
          offlineMediaStoreProvider.overrideWithValue(store),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
        ],
      );
      addTearDown(local.dispose);
      return (local, gate);
    }

    test('a timed timer survives every manual change', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      controller.setSleepTimer(const Duration(minutes: 5));
      final endsAt = read().sleepTimerEndsAt;
      expect(endsAt, isNotNull);

      Future<void> expectKept(String videoId) async {
        await _flushMicrotasks();
        expect(read().currentTrack?.videoId, videoId);
        expect(read().sleepTimerEndsAt, endsAt);
        expect(read().sleepTimerCancelNotice, 0);
      }

      await controller.skipToNext();
      await expectKept('track_b');
      await controller.skipToPrevious();
      await expectKept('track_a');
      await controller.playQueueIndex(1);
      await expectKept('track_b');
      mockBackend.simulateSkipPreviousRequest();
      await expectKept('track_a');
      mockBackend.simulateSkipNextRequest();
      await expectKept('track_b');
      await controller.playAutoplayIndex(0);
      await expectKept('auto_c');
      await controller.playTrack(fakeApi.trackA);
      await expectKept('track_a');
      controller.clearSleepTimer();
    });

    test('moving to another song cancels "end of track" and says so', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      final moves = <Future<void> Function()>[
        controller.skipToNext,
        controller.skipToPrevious,
        () => controller.playQueueIndex(1),
        () => controller.playAutoplayIndex(0),
        () => controller.playTrack(fakeApi.trackA),
      ];
      for (final (i, move) in moves.indexed) {
        controller.setSleepTimerAtTrackEnd();
        await move();
        await _flushMicrotasks();
        expect(read().hasSleepTimer, isFalse, reason: 'move $i');
        expect(read().sleepTimerCancelNotice, i + 1, reason: 'move $i');
      }
    });

    test('next into autoplay by hand also cancels "end of track"', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      await controller.skipToNext();
      await _flushMicrotasks();
      controller.setSleepTimerAtTrackEnd();
      await controller.skipToNext();
      await _flushMicrotasks();
      expect(read().currentTrack?.videoId, 'auto_c');
      expect(read().hasSleepTimer, isFalse);
      expect(read().sleepTimerCancelNotice, 1);
    });

    test('"end of track" stays when previous only restarts the song', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      controller.setSleepTimerAtTrackEnd();
      mockBackend.simulatePosition(20000);
      await controller.skipToPrevious();
      await _flushMicrotasks();
      expect(read().currentTrack?.videoId, 'track_a');
      expect(read().sleepTimerAtTrackEnd, isTrue);

      // The natural end stops without a message.
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(read().hasSleepTimer, isFalse);
      expect(read().isPlaying, isFalse);
      expect(read().sleepTimerCancelNotice, 0);
    });

    test('running out while a song starts leaves it paused', () async {
      final (local, gate) = gatedContainer('track_b');
      final controller = local.read(playerControllerProvider.notifier);
      PlayerQueueState state() => local.read(playerControllerProvider);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      final plays = mockBackend.playCallCount;

      controller.setSleepTimer(const Duration(milliseconds: 20));
      final skip = controller.skipToNext();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(state().hasSleepTimer, isFalse);
      gate.complete();
      await skip;
      await _flushMicrotasks();

      expect(state().currentTrack?.videoId, 'track_b');
      expect(state().status, PlayerPlaybackStatus.paused);
      expect(state().isLoadingStream, isFalse);
      expect(mockBackend.playCallCount, plays);

      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(state().isPlaying, isTrue);
      expect(state().currentTrack?.videoId, 'track_b');
    });

    test(
      'running out while a downloaded song starts keeps it paused',
      () async {
        final (local, gate) = gatedContainer('track_b');
        offlineStore =
            local.read(offlineMediaStoreProvider) as InMemoryOfflineMediaStore;
        await saveDownloaded(fakeApi.trackB, durationMs: 180000);
        final controller = local.read(playerControllerProvider.notifier);
        PlayerQueueState state() => local.read(playerControllerProvider);
        await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
        await _flushMicrotasks();
        final plays = mockBackend.playCallCount;

        controller.setSleepTimer(const Duration(milliseconds: 20));
        final skip = controller.skipToNext();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        gate.complete();
        await skip;
        await _flushMicrotasks();

        expect(state().status, PlayerPlaybackStatus.paused);
        expect(state().isLoadingStream, isFalse);
        expect(mockBackend.lastEagerPlay, isFalse);
        expect(mockBackend.playCallCount, plays);
        await controller.togglePlayPause();
        await _flushMicrotasks();
        expect(state().isPlaying, isTrue);
      },
    );

    test('running out while repeat-one rewinds does not replay', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      while (read().repeatMode != PlayerRepeatMode.one) {
        controller.cycleRepeatMode();
      }
      final plays = mockBackend.playCallCount;
      controller.setSleepTimer(const Duration(milliseconds: 20));
      mockBackend.seekDelays.add(const Duration(milliseconds: 80));
      mockBackend.simulateCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 140));
      await _flushMicrotasks();
      expect(read().currentTrack?.videoId, 'track_a');
      expect(read().isPlaying, isFalse);
      expect(mockBackend.playCallCount, plays);

      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(read().isPlaying, isTrue);
    });

    test('running out while autoplay is fetched stays on the song', () async {
      final controller = container.read(playerControllerProvider.notifier);
      final fetch = fakeApi.autoplayCompleter = Completer<YtmWatchNextResult>();
      await controller.playTrack(fakeApi.trackB, queue: [fakeApi.trackB]);
      await _flushMicrotasks();

      controller.setSleepTimer(const Duration(milliseconds: 20));
      mockBackend.simulateCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      fetch.complete(
        YtmWatchNextResult(queue: [fakeApi.trackB, fakeApi.trackA]),
      );
      await _flushMicrotasks();
      expect(read().currentTrack?.videoId, 'track_b');
      expect(read().isPlaying, isFalse);
      expect(read().isLoadingStream, isFalse);

      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(read().isPlaying, isTrue);
    });
  });
  test('timed sleep timer survives natural completion into autoplay', () async {
    final controller = container.read(playerControllerProvider.notifier);
    await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
    await _flushMicrotasks();
    await controller.skipToNext();
    await _flushMicrotasks();
    controller.setSleepTimer(const Duration(minutes: 5));

    mockBackend.simulateCompleted();
    await _flushMicrotasks();

    final state = container.read(playerControllerProvider);
    expect(state.currentTrack?.videoId, 'auto_c');
    expect(state.hasSleepTimer, isTrue);
    controller.clearSleepTimer();
  });

  test('clearQueueAndStop clears current and upcoming playback', () async {
    final controller = container.read(playerControllerProvider.notifier);
    await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
    await _flushMicrotasks();
    controller.setSleepTimer(const Duration(minutes: 5));
    // 429 は取り直さずに諦めるので、エラー表示が残る。
    fakeApi.resolveError = DioException(
      requestOptions: RequestOptions(),
      type: DioExceptionType.badResponse,
      response: Response(requestOptions: RequestOptions(), statusCode: 429),
    );
    mockBackend.simulateError(const AppMessage.server('HTTP 403 Forbidden'));
    await _flushMicrotasks();
    fakeApi.resolveError = null;
    expect(container.read(playerControllerProvider).errorMessage, isNotNull);

    await controller.clearQueueAndStop();
    await _flushMicrotasks();

    final state = container.read(playerControllerProvider);
    expect(state.queue, isEmpty);
    expect(state.currentIndex, -1);
    expect(state.currentTrack, isNull);
    expect(state.autoplayTracks, isEmpty);
    expect(state.hasSleepTimer, isFalse);
    expect(state.isPlaying, isFalse);
    // 履歴は消さないが、再開候補としてミニプレイヤーは復活しない。
    expect(state.recentTracks.map((t) => t.videoId), contains('track_a'));
    expect(state.resumeCandidate, isNull);
    expect(state.hasMiniPlayerContent, isFalse);
    expect(state.errorMessage, isNull);

    // 新しい曲を再生したら候補表示は通常に戻る。
    await controller.playTrack(fakeApi.trackB, fetchWatchNextContext: false);
    await _flushMicrotasks();
    await controller.clearQueueAndStop();
    await _flushMicrotasks();
    // 閉じた直後は候補を出さないが、再生で解除された状態から
    // 再び閉じた分だけが効いていることを確認する。
    expect(container.read(playerControllerProvider).resumeCandidate, isNull);
    await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
    await _flushMicrotasks();
    final replayed = container.read(playerControllerProvider);
    expect(replayed.currentTrack?.videoId, 'track_a');
    expect(replayed.resumeCandidateDismissed, isFalse);
    expect(replayed.hasMiniPlayerContent, isTrue);
  });

  test('song credits parse dismissable dialog sections', () {
    final credits = YtmInnerTubeClient.parseSongCredits({
      'contents': {
        'dismissableDialogRenderer': {
          'sections': [
            {
              'dismissableDialogContentSectionRenderer': {
                'title': {'simpleText': 'Written by'},
                'subtitle': {'simpleText': 'Alice\nBob'},
              },
            },
            {
              'dismissableDialogContentSectionRenderer': {
                'title': {
                  'runs': [
                    {'text': 'Produced by'},
                  ],
                },
                'subtitle': {'simpleText': 'Carol'},
              },
            },
            {
              'dismissableDialogContentSectionRenderer': {
                'title': {'simpleText': 'Empty'},
                'subtitle': {'simpleText': ''},
              },
            },
          ],
        },
      },
    });
    expect(credits, hasLength(2));
    expect(credits[0].role, 'Written by');
    expect(credits[0].names, ['Alice', 'Bob']);
    expect(credits[1].role, 'Produced by');
    expect(credits[1].names, ['Carol']);
    expect(YtmInnerTubeClient.parseSongCredits(const {}), isEmpty);
  });

  test('watchdog stays quiet when playback starts normally', () async {
    final controller = container.read(playerControllerProvider.notifier);
    controller.playbackStartWatchdogDelay = const Duration(milliseconds: 50);

    await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
    await _flushMicrotasks();
    expect(container.read(playerControllerProvider).isPlaying, isTrue);
    final playCallsBefore = mockBackend.playCallCount;

    await Future<void>.delayed(const Duration(milliseconds: 250));
    await _flushMicrotasks();
    expect(mockBackend.playCallCount, playCallsBefore);
    expect(container.read(playerControllerProvider).isPlaying, isTrue);
  });

  test(
    'watchdog does not retry when playback start is paused from media controls',
    () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.playbackStartWatchdogDelay = const Duration(milliseconds: 50);

      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
      final playCallsBefore = mockBackend.playCallCount;

      // 次曲への自動遷移で再生開始が空振りする状態を再現する
      mockBackend.playStartFailuresRemaining = 1;
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
      expect(container.read(playerControllerProvider).isPlaying, isFalse);

      // 開始確認が発火する前に、メディア操作から一時停止される
      mockBackend.simulatePauseRequest();
      await _flushMicrotasks();

      // 一時停止の意図が優先され、再生指示は再送されない
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();
      expect(mockBackend.playCallCount, playCallsBefore + 1);
      expect(container.read(playerControllerProvider).isPlaying, isFalse);
    },
  );

  group('再生履歴への記録', () {
    test('再生開始で 1 再生 1 回だけ記録し、次の曲でまた記録する', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);

      // 一時停止→再開は同じ再生なので記録しない
      await controller.togglePlayPause();
      await _flushMicrotasks();
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);

      await controller.playTrack(fakeApi.trackB, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a', 'track_b']);
    });

    test('同じ再生で playing が重ねて届いても 1 回だけ記録する', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      mockBackend.simulatePosition(1000);
      await controller.seekToMs(500);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);
    });

    test('聴いた区間を一時停止・シーク・曲送りで区切って報告する', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      // 0→30 秒聴いて一時停止
      mockBackend.simulatePosition(30000);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, [
        (cpn: 'cpn_track_a', start: 0.0, end: 30.0),
      ]);

      // 再開して 40 秒まで聴き、60 秒へシーク、70 秒まで聴いて次の曲へ
      await controller.togglePlayPause();
      await _flushMicrotasks();
      mockBackend.simulatePosition(40000);
      await controller.seekToMs(60000);
      await _flushMicrotasks();
      mockBackend.simulatePosition(70000);
      await controller.playTrack(fakeApi.trackB, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, [
        (cpn: 'cpn_track_a', start: 0.0, end: 30.0),
        (cpn: 'cpn_track_a', start: 30.0, end: 40.0),
        (cpn: 'cpn_track_a', start: 60.0, end: 70.0),
      ]);
      expect(fakeApi.historyCalls, ['track_a', 'track_b']);
    });

    test('曲の終わりまで聴いたら曲の長さまでを報告する', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      final durationMs = container.read(playerControllerProvider).durationMs;
      mockBackend.simulatePosition(durationMs);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls.first.start, 0.0);
      expect(fakeApi.watchTimeCalls.first.end, durationMs / 1000);
    });

    test('聴き続けている間も 30 秒ごとに区切って報告する', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      mockBackend.simulatePosition(20000);
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, isEmpty);
      mockBackend.simulatePosition(31000);
      await _flushMicrotasks();
      mockBackend.simulatePosition(62000);
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, [
        (cpn: 'cpn_track_a', start: 0.0, end: 31.0),
        (cpn: 'cpn_track_a', start: 31.0, end: 62.0),
      ]);
    });

    test('1 曲リピートで最初に戻ったら新しい再生として記録する', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      controller.cycleRepeatMode();
      controller.cycleRepeatMode();
      expect(
        container.read(playerControllerProvider).repeatMode,
        PlayerRepeatMode.one,
      );
      mockBackend.simulatePosition(25000);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a', 'track_a']);
      expect(fakeApi.watchTimeCalls.first.end, 25.0);
    });

    test('再生中に記録をオフにしたら残りの区間は報告しない', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      mockBackend.simulatePosition(20000);
      await container.read(playbackHistoryProvider.notifier).setEnabled(false);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, isEmpty);
    });

    test('アプリ外からの巻き戻しでは直前位置で区間を区切る', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      mockBackend.simulatePosition(20000);
      await _flushMicrotasks();
      // 通知からの seek を想定（seekToMs を通らない）
      mockBackend.simulatePosition(5000);
      await _flushMicrotasks();
      mockBackend.simulatePosition(15000);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, [
        (cpn: 'cpn_track_a', start: 0.0, end: 20.0),
        (cpn: 'cpn_track_a', start: 5.0, end: 15.0),
      ]);
    });

    test('0.5 秒未満の区間は報告しない', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      mockBackend.simulatePosition(300);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, isEmpty);
    });

    test('設定オフ（保存値）なら記録しない', () async {
      SharedPreferences.setMockInitialValues({
        'record_playback_history_v1': false,
      });
      final offContainer = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
        ],
      );
      addTearDown(offContainer.dispose);
      final controller = offContainer.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(offContainer.read(playerControllerProvider).isPlaying, isTrue);
      expect(fakeApi.historyCalls, isEmpty);
    });

    test('設定で切り替えると以降の再生に反映される', () async {
      await container.read(playbackHistoryProvider.notifier).setEnabled(false);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);
    });

    test('ダウンロード流用・オンラインなら記録し、区間も報告する', () async {
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 1);
      expect(fakeApi.historyCalls, ['track_a']);

      mockBackend.simulatePosition(20000);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, [
        (cpn: 'cpn_track_a', start: 0.0, end: 20.0),
      ]);

      // 再開しても二重記録しない
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);
      expect(onlineCheckCalls, 1);
    });

    test('ダウンロード流用・オフラインなら記録しない', () async {
      fakeOnline = false;
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 1);
      expect(fakeApi.historyCalls, isEmpty);

      mockBackend.simulatePosition(20000);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, isEmpty);

      // 一時停止・再開でも再確認しない
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(onlineCheckCalls, 1);
      expect(fakeApi.historyCalls, isEmpty);
    });

    test('オンライン確認が例外・タイムアウトなら記録しない', () async {
      await saveDownloaded(fakeApi.trackA);
      await saveDownloaded(fakeApi.trackB);
      final controller = container.read(playerControllerProvider.notifier);

      onlineCheckError = StateError('dns failed');
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);

      onlineCheckError = TimeoutException('dns timeout');
      await controller.playTrack(fakeApi.trackB, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);
      expect(fakeApi.watchTimeCalls, isEmpty);
    });

    test('ストリーミング再生ではオンライン確認をしない', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 0);
      expect(fakeApi.historyCalls, ['track_a']);
    });

    test('ダウンロード流用・記録オフなら確認も記録もしない', () async {
      await saveDownloaded(fakeApi.trackA);
      await container.read(playbackHistoryProvider.notifier).setEnabled(false);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 0);
      expect(fakeApi.historyCalls, isEmpty);
    });

    test('セッション開始が null（未ログイン相当）なら区間報告しない', () async {
      fakeApi.historySessionNull = true;
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      mockBackend.simulatePosition(20000);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, isEmpty);
    });

    test('override URL では記録せずオンライン確認もしない', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(
        fakeApi.trackA,
        fetchWatchNextContext: false,
        overrideStreamUrl: 'file:///tmp/demo.m4a',
      );
      await _flushMicrotasks();
      expect(onlineCheckCalls, 0);
      expect(fakeApi.historyCalls, isEmpty);
    });

    test('オフライン見送り後にストリーミング回復したら記録する', () async {
      fakeOnline = false;
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);

      mockBackend.simulatePosition(10000);
      mockBackend.simulateError(const AppMessage.server('local file broken'));
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);

      // 回復後の区間は再開位置から報告される
      mockBackend.simulatePosition(30000);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, [
        (cpn: 'cpn_track_a', start: 10.0, end: 30.0),
      ]);

      // 一時停止・再開を挟んでも二重記録しない
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);
    });

    test('確認中にストリーミング回復し確認が false でも記録する', () async {
      onlineCheckCompleter = Completer<bool>();
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 1);
      expect(fakeApi.historyCalls, isEmpty);

      mockBackend.simulatePosition(10000);
      mockBackend.simulateError(const AppMessage.server('local file broken'));
      await _flushMicrotasks();

      onlineCheckCompleter!.complete(false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);
    });

    test('確認中に記録オフ→オンへ戻しても古い試行は記録しない', () async {
      onlineCheckCompleter = Completer<bool>();
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();

      final settings = container.read(playbackHistoryProvider.notifier);
      await settings.setEnabled(false);
      await settings.setEnabled(true);
      onlineCheckCompleter!.complete(true);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);

      mockBackend.simulatePosition(20000);
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(fakeApi.watchTimeCalls, isEmpty);
    });

    test('確認中に曲送りしても旧曲・新曲とも1回ずつ記録する', () async {
      onlineCheckCompleter = Completer<bool>();
      await saveDownloaded(fakeApi.trackA);
      await saveDownloaded(fakeApi.trackB);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      await controller.playTrack(fakeApi.trackB, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 2);

      onlineCheckCompleter!.complete(true);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a', 'track_b']);
    });

    test('オフライン見送り後にオンライン化してリピートしたら記録する', () async {
      fakeOnline = false;
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);

      controller.cycleRepeatMode();
      controller.cycleRepeatMode();
      fakeOnline = true;
      mockBackend.simulatePosition(25000);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);
    });

    test('確認中にリピートしても二重記録しない', () async {
      onlineCheckCompleter = Completer<bool>();
      await saveDownloaded(fakeApi.trackA);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 1);

      controller.cycleRepeatMode();
      controller.cycleRepeatMode();
      mockBackend.simulatePosition(25000);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();

      // 旧試行の確認が true で返っても、記録は新しい再生の1回だけ
      onlineCheckCompleter!.complete(true);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);
    });

    test('保存値オフ・ダウンロード流用では確認も記録もしない', () async {
      SharedPreferences.setMockInitialValues({
        'record_playback_history_v1': false,
      });
      await saveDownloaded(fakeApi.trackA);
      final offContainer = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
          audioBackendProvider.overrideWithValue(mockBackend),
          offlineMediaStoreProvider.overrideWithValue(offlineStore),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
        ],
      );
      addTearDown(offContainer.dispose);
      final controller = offContainer.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(onlineCheckCalls, 0);
      expect(fakeApi.historyCalls, isEmpty);
    });

    test('確認中に認証読み込みが完了しても記録する', () async {
      onlineCheckCompleter = Completer<bool>();
      await saveDownloaded(fakeApi.trackA);
      final auth = _TestAuth(const YtmAuthState(isLoading: true));
      final c = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
          audioBackendProvider.overrideWithValue(mockBackend),
          offlineMediaStoreProvider.overrideWithValue(offlineStore),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
          authControllerProvider.overrideWith(() => auth),
        ],
      );
      addTearDown(c.dispose);
      final controller = c.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();

      auth.set(_signedIn('s1'));
      onlineCheckCompleter!.complete(true);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, ['track_a']);
    });

    test('確認中のログアウト・アカウント切替では記録しない', () async {
      onlineCheckCompleter = Completer<bool>();
      await saveDownloaded(fakeApi.trackA);
      await saveDownloaded(fakeApi.trackB);
      final auth = _TestAuth(_signedIn('s1'));
      final c = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
          audioBackendProvider.overrideWithValue(mockBackend),
          offlineMediaStoreProvider.overrideWithValue(offlineStore),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
          authControllerProvider.overrideWith(() => auth),
        ],
      );
      addTearDown(c.dispose);
      final controller = c.read(playerControllerProvider.notifier);

      // ログアウト→同一アカウント再ログインでも古い試行は復活しない
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      auth.set(const YtmAuthState());
      auth.set(_signedIn('s1'));
      onlineCheckCompleter!.complete(true);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);

      // アカウント切替でも記録しない
      onlineCheckCompleter = Completer<bool>();
      await controller.playTrack(fakeApi.trackB, fetchWatchNextContext: false);
      await _flushMicrotasks();
      auth.set(_signedIn('s2'));
      onlineCheckCompleter!.complete(true);
      await _flushMicrotasks();
      expect(fakeApi.historyCalls, isEmpty);
    });
  });

  test('resuming a paused track with an expired URL re-resolves with Premium allowed', () async {
    final controller = container.read(playerControllerProvider.notifier);

    // 解決直後から期限切れ扱いになるストリームを返す
    fakeApi.streamExpiresIn = const Duration(minutes: -5);
    await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
    await _flushMicrotasks();
    mockBackend.simulatePosition(30000);
    await controller.togglePlayPause();
    await _flushMicrotasks();
    expect(container.read(playerControllerProvider).isPlaying, isFalse);

    // 再開時は期限切れのため再解決するが、再生エラーではないので
    // Premium 経路を許可する（黙って通常音質へ落とさない）
    fakeApi.streamExpiresIn = const Duration(hours: 6);
    await controller.togglePlayPause();
    await _flushMicrotasks();
    expect(fakeApi.perTrackStreamCount['track_a'], 2);
    expect(fakeApi.allowPremiumCalls, [true, true]);
    expect(mockBackend.currentPositionMs, 30000);
  });

  test(
    'stream error re-resolves at once, a quick second one waits first',
    () async {
      final controller = container.read(playerControllerProvider.notifier);

      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(fakeApi.perTrackStreamCount['track_a'], 1);

      mockBackend.simulatePosition(42000);
      mockBackend.simulateError(const AppMessage.server('HTTP 403 Forbidden'));
      await _flushMicrotasks();

      expect(fakeApi.perTrackStreamCount['track_a'], 2);
      // ストリーミング起点の回復では履歴を二重記録しない。
      expect(fakeApi.historyCalls, ['track_a']);
      // 回復時の再解決は Premium 経路を使わない（匿名のみ）。
      expect(fakeApi.allowPremiumCalls, [true, false]);
      expect(mockBackend.lastLoadedUrl, contains('attempt=2'));
      expect(mockBackend.currentPositionMs, 42000);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);

      // 直後の再失敗は、間隔を空けて取り直す（詳細は stream_retry_test）。
      mockBackend.simulateError(
        const AppMessage.server('HTTP 403 Forbidden again'),
      );
      await _flushMicrotasks();
      expect(fakeApi.perTrackStreamCount['track_a'], 2);
      expect(
        container.read(playerControllerProvider).status,
        PlayerPlaybackStatus.loading,
      );
    },
  );

  test('fast skip discards stale lyrics and watchNext responses', () async {
    fakeLyrics.delayedTrackACompleter = Completer<LyricsDocument?>();
    fakeApi.delayedWatchNextCompleter = Completer<YtmWatchNextResult>();

    final controller = container.read(playerControllerProvider.notifier);

    // track_a 開始（歌詞と watchNext が遅延中）
    final firstPlayFuture = controller.playTrack(fakeApi.trackA);
    // すかさず track_b へスキップ
    await controller.playTrack(fakeApi.trackB);
    await _flushMicrotasks();

    // track_a 側の遅延結果を後から完了させる
    fakeLyrics.delayedTrackACompleter!.complete(
      const LyricsDocument(
        videoId: 'track_a',
        title: 'Stale A',
        artist: 'Artist Alpha',
        syncLevel: LyricsSyncLevel.line,
        lines: [],
        source: LyricsProviderType.unison,
      ),
    );
    fakeApi.delayedWatchNextCompleter!.complete(
      YtmWatchNextResult(
        queue: [fakeApi.trackA],
        relatedBrowseId: 'MPTRt_stale',
      ),
    );
    await firstPlayFuture;
    await _flushMicrotasks();

    final state = container.read(playerControllerProvider);
    expect(state.currentTrack?.videoId, 'track_b');
    expect(state.lyricsOutcome?.document.videoId, 'track_b');
    expect(state.relatedShelves.first.title, 'Related For MPTRt_track_b');
  });

  test('toggleLike and searchHistory persist cleanly', () async {
    final controller = container.read(playerControllerProvider.notifier);

    await controller.toggleLike(fakeApi.trackA);
    await controller.addSearchQuery('cyberpunk synth');
    await controller.addSearchQuery('lo-fi beats');

    final state = container.read(playerControllerProvider);
    expect(state.likedVideoIds, {'track_a'});
    expect(state.searchHistory, ['lo-fi beats', 'cyberpunk synth']);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('ytm_liked_video_ids_v1'), ['track_a']);
    expect(prefs.getStringList('ytm_search_history_v1'), [
      'lo-fi beats',
      'cyberpunk synth',
    ]);
  });

  test(
    'mergeRemoteLikedVideoIds unions remote likes without removing local',
    () async {
      final controller = container.read(playerControllerProvider.notifier);

      await controller.toggleLike(fakeApi.trackA);
      controller.mergeRemoteLikedVideoIds(['track_b', 'track_c', '']);
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.likedVideoIds, {'track_a', 'track_b', 'track_c'});

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('ytm_liked_video_ids_v1')?.toSet(), {
        'track_a',
        'track_b',
        'track_c',
      });

      // A smaller remote set must never remove local likes.
      controller.mergeRemoteLikedVideoIds(['track_b']);
      expect(container.read(playerControllerProvider).likedVideoIds, {
        'track_a',
        'track_b',
        'track_c',
      });
    },
  );

  test('reconcileDurationMs rejects bogus fragment or 2x container durations', () {
    // Expect ~239s (239373ms) -> reject 10s fragment & 2x 478s double duration
    expect(reconcileDurationMs(expectedMs: 239373, reportedMs: 10000), 239373);
    expect(reconcileDurationMs(expectedMs: 239373, reportedMs: 478746), 239373);
    expect(reconcileDurationMs(expectedMs: 239373, reportedMs: 0), 239373);
    // Accept close container duration within +-5s / +-15%
    expect(reconcileDurationMs(expectedMs: 239373, reportedMs: 239360), 239360);
    // When no API expectation (e.g. local demo), accept reported container duration
    expect(reconcileDurationMs(expectedMs: 0, reportedMs: 194500), 194500);
  });

  test('playTrack backfills Home track duration from streamInfo and ignores bogus backend durations', () async {
    final homeFakeApi = _HomeDurationFakeYtmApiClient();
    final homeMockBackend = MockAudioBackend();
    final homeContainer = ProviderContainer(
      overrides: [
        onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
        ytmInnerTubeClientProvider.overrideWithValue(homeFakeApi),
        audioBackendProvider.overrideWithValue(homeMockBackend),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: [fakeLyrics]),
        ),
        lyricsTranslationServiceProvider.overrideWithValue(
          _NoOpLyricsTranslationService(),
        ),
      ],
    );
    addTearDown(homeContainer.dispose);

    const homeTrack = YtmTrack(
      videoId: 'home_vid',
      title: 'Home Pick',
      artist: 'Home Artist',
    );
    final controller = homeContainer.read(playerControllerProvider.notifier);

    await controller.playTrack(homeTrack, fetchWatchNextContext: false);
    await _flushMicrotasks();

    var state = homeContainer.read(playerControllerProvider);
    expect(state.durationMs, 239373);
    expect(state.currentTrack?.durationSeconds, 239);

    // Bogus 10s fragment and 480s 2x durations must be ignored
    homeMockBackend.simulateDuration(10000);
    await _flushMicrotasks();
    expect(homeContainer.read(playerControllerProvider).durationMs, 239373);

    homeMockBackend.simulateDuration(480000);
    await _flushMicrotasks();
    expect(homeContainer.read(playerControllerProvider).durationMs, 239373);

    // Plausible exact VOD duration (239.36s) should refine cleanly
    homeMockBackend.simulateDuration(239360);
    await _flushMicrotasks();
    state = homeContainer.read(playerControllerProvider);
    expect(state.durationMs, 239360);
  });

  test(
    'playTrack forwards native HLS fallbackUrl to audio backend setAudioSource',
    () async {
      final hlsApi = _HlsWithFallbackYtmApiClient();
      final hlsMockBackend = MockAudioBackend();
      final hlsContainer = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(hlsApi),
          audioBackendProvider.overrideWithValue(hlsMockBackend),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
        ],
      );
      addTearDown(hlsContainer.dispose);

      await hlsContainer
          .read(playerControllerProvider.notifier)
          .playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();

      expect(
        hlsMockBackend.lastLoadedUrl,
        'https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/index.m3u8',
      );
      expect(
        hlsMockBackend.lastFallbackUrl,
        'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140',
      );
      expect(
        hlsMockBackend.lastHeaders['User-Agent'],
        YtmInnerTubeClient.visionOsUserAgent,
      );
    },
  );

  test('never enables automatic translation even with legacy SharedPreferences key and switches embedded translation languages cleanly', () async {
    SharedPreferences.setMockInitialValues({
      'lyrics_pref_auto_translate_v1': true,
    });

    final spyTranslator = _SpyLyricsTranslationService();
    final bilingualProvider = _BilingualLyricsProvider();
    final spyContainer = ProviderContainer(
      overrides: [
        onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
        ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
        audioBackendProvider.overrideWithValue(MockAudioBackend()),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: [bilingualProvider]),
        ),
        lyricsTranslationServiceProvider.overrideWithValue(spyTranslator),
      ],
    );
    addTearDown(spyContainer.dispose);

    final controller = spyContainer.read(playerControllerProvider.notifier);
    final settingsNotifier = spyContainer.read(lyricsSettingsProvider.notifier);

    await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
    await _flushMicrotasks();

    expect(spyTranslator.recordedGenerateTranslationFlags, isNotEmpty);
    expect(
      spyTranslator.recordedGenerateTranslationFlags,
      everyElement(isFalse),
    );
    expect(
      spyContainer
          .read(playerControllerProvider)
          .lyricsOutcome
          ?.document
          .lines
          .first
          .translation,
      'こんにちは',
    );

    await settingsNotifier.setTargetLanguage(TranslationTargetLanguage.ko);
    await controller.refreshCurrentLyricsEnhancement();
    await _flushMicrotasks();

    expect(
      spyTranslator.recordedGenerateTranslationFlags,
      everyElement(isFalse),
    );
    expect(
      spyContainer
          .read(playerControllerProvider)
          .lyricsOutcome
          ?.document
          .lines
          .first
          .translation,
      '안녕하세요',
    );
  });

  test(
    'enqueueNextAll and addAllToQueue insert several tracks in order',
    () async {
      final controller = container.read(playerControllerProvider.notifier);
      const c = YtmTrack(videoId: 'track_c', title: 'C', artist: 'X');
      const d = YtmTrack(videoId: 'track_d', title: 'D', artist: 'X');
      const e = YtmTrack(videoId: 'track_e', title: 'E', artist: 'X');
      const f = YtmTrack(videoId: 'track_f', title: 'F', artist: 'X');
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      // 次に再生: 現在の曲の直後へ、順番どおりに入る（逆順にならない）
      controller.enqueueNextAll([c, d]);
      // キューに追加: 末尾へ順番どおり。再生できない項目は入れない
      controller.addAllToQueue([
        e,
        const YtmTrack(
          videoId: '',
          title: 'Album',
          artist: 'X',
          browseId: 'MPREb_x',
        ),
        f,
      ]);
      expect(
        container
            .read(playerControllerProvider)
            .queue
            .map((t) => t.videoId)
            .toList(),
        ['track_a', 'track_c', 'track_d', 'track_b', 'track_e', 'track_f'],
      );
    },
  );

  test(
    'clearUpcomingQueue keeps tracks up to currentIndex and drops remaining',
    () async {
      final controller = container.read(playerControllerProvider.notifier);

      // 空キューでの呼び出しは無害な no-op
      controller.clearUpcomingQueue();
      expect(container.read(playerControllerProvider).queue, isEmpty);

      const trackC = YtmTrack(
        videoId: 'track_c',
        title: 'Track C',
        artist: 'Artist Gamma',
        durationSeconds: 180,
      );
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      controller.addToQueue(trackC);

      await controller.skipToNext();
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).currentIndex, 1);
      expect(container.read(playerControllerProvider).queue.length, 3);

      controller.clearUpcomingQueue();
      final state = container.read(playerControllerProvider);
      expect(state.currentIndex, 1);
      expect(state.queue.map((t) => t.videoId).toList(), [
        'track_a',
        'track_b',
      ]);

      // 末尾にいる状態で再度呼んでも変化しない
      controller.clearUpcomingQueue();
      expect(
        container
            .read(playerControllerProvider)
            .queue
            .map((t) => t.videoId)
            .toList(),
        ['track_a', 'track_b'],
      );
    },
  );

  group('moveQueueItem and removeFromQueue (#321)', () {
    const trackC = YtmTrack(
      videoId: 'track_c',
      title: 'Track C',
      artist: 'Artist Gamma',
      durationSeconds: 180,
    );
    const trackD = YtmTrack(
      videoId: 'track_d',
      title: 'Track D',
      artist: 'Artist Delta',
      durationSeconds: 180,
    );

    List<String> ids() => [
      for (final t in container.read(playerControllerProvider).queue) t.videoId,
    ];

    test('moveQueueItem reorders forward/backward/current/duplicates without interrupting playback', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([
        fakeApi.trackA,
        fakeApi.trackB,
        trackC,
        trackD,
      ]);
      await _flushMicrotasks();
      await controller.skipToNext(); // playing track_b (index 1)
      await _flushMicrotasks();

      final setsBefore = mockBackend.setSourceCallCount;
      final playsBefore = mockBackend.playCallCount;
      final pausesBefore = mockBackend.pauseCallCount;
      final seeksBefore = mockBackend.seekCallCount;

      // Out-of-bounds and same-index calls are no-ops.
      controller.moveQueueItem(-1, 1);
      controller.moveQueueItem(1, 4);
      controller.moveQueueItem(2, 2);
      expect(ids(), ['track_a', 'track_b', 'track_c', 'track_d']);
      expect(container.read(playerControllerProvider).currentIndex, 1);

      // Move item before current to after current: currentIndex decrements.
      controller.moveQueueItem(0, 2);
      expect(ids(), ['track_b', 'track_c', 'track_a', 'track_d']);
      expect(container.read(playerControllerProvider).currentIndex, 0);

      // Move currently playing track forward: currentIndex follows to target.
      controller.moveQueueItem(0, 2);
      expect(ids(), ['track_c', 'track_a', 'track_b', 'track_d']);
      expect(container.read(playerControllerProvider).currentIndex, 2);

      // Move item after current to before current: currentIndex increments.
      controller.moveQueueItem(3, 1);
      expect(ids(), ['track_c', 'track_d', 'track_a', 'track_b']);
      expect(container.read(playerControllerProvider).currentIndex, 3);

      // Move currently playing track backward: currentIndex follows to target.
      controller.moveQueueItem(3, 1);
      expect(ids(), ['track_c', 'track_b', 'track_d', 'track_a']);
      expect(container.read(playerControllerProvider).currentIndex, 1);

      // Duplicate tracks: currentIndex is tracked by index, not videoId.
      controller.addToQueue(fakeApi.trackB);
      expect(ids(), ['track_c', 'track_b', 'track_d', 'track_a', 'track_b']);
      controller.moveQueueItem(4, 0);
      expect(ids(), ['track_b', 'track_c', 'track_b', 'track_d', 'track_a']);
      expect(container.read(playerControllerProvider).currentIndex, 2);

      // Playback engine was never touched.
      expect(mockBackend.setSourceCallCount, setsBefore);
      expect(mockBackend.playCallCount, playsBefore);
      expect(mockBackend.pauseCallCount, pausesBefore);
      expect(mockBackend.seekCallCount, seeksBefore);
    });

    test('removeFromQueue removes before/after current, ignores current/mismatch/oob, and keeps playback uninterrupted', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([
        fakeApi.trackA,
        fakeApi.trackB,
        trackC,
        trackD,
      ]);
      await _flushMicrotasks();
      await controller.skipToNext(); // playing track_b (index 1)
      await _flushMicrotasks();

      final setsBefore = mockBackend.setSourceCallCount;
      final playsBefore = mockBackend.playCallCount;

      // Current track cannot be removed.
      controller.removeFromQueue(1, videoId: 'track_b');
      expect(ids(), ['track_a', 'track_b', 'track_c', 'track_d']);

      // Mismatched videoId is ignored (stale menu guard).
      controller.removeFromQueue(2, videoId: 'track_d');
      expect(ids(), ['track_a', 'track_b', 'track_c', 'track_d']);

      // Out-of-bounds is ignored.
      controller.removeFromQueue(-1, videoId: 'track_a');
      controller.removeFromQueue(99, videoId: 'track_d');
      expect(ids(), ['track_a', 'track_b', 'track_c', 'track_d']);

      // Removing after current keeps currentIndex unchanged.
      controller.removeFromQueue(2, videoId: 'track_c');
      expect(ids(), ['track_a', 'track_b', 'track_d']);
      expect(container.read(playerControllerProvider).currentIndex, 1);

      // Removing before current decrements currentIndex.
      controller.removeFromQueue(0, videoId: 'track_a');
      expect(ids(), ['track_b', 'track_d']);
      expect(container.read(playerControllerProvider).currentIndex, 0);

      expect(mockBackend.setSourceCallCount, setsBefore);
      expect(mockBackend.playCallCount, playsBefore);
    });

    test('skipToNext, track completion, and castUpcoming follow the edited queue order', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([
        fakeApi.trackA,
        fakeApi.trackB,
        trackC,
        trackD,
      ]);
      await _flushMicrotasks();

      // Move track_d right after track_a and remove track_b.
      controller.moveQueueItem(3, 1);
      controller.removeFromQueue(2, videoId: 'track_b');
      expect(ids(), ['track_a', 'track_d', 'track_c']);

      // Cast upcoming matches edited order.
      final castPlan = controller.castUpcoming(5);
      expect(castPlan.tracks.map((t) => t.videoId).toList(), [
        'track_d',
        'track_c',
      ]);

      // Manual next follows edited order.
      await controller.skipToNext();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_d',
      );

      // Natural completion follows edited order.
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_c',
      );
    });

    test('shuffle reorder/remove restores original order without removed tracks when unshuffled', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([
        fakeApi.trackA,
        fakeApi.trackB,
        trackC,
        trackD,
      ]);
      await _flushMicrotasks();

      controller.toggleShuffle();
      expect(container.read(playerControllerProvider).shuffle, isTrue);

      // Remove track_c from the shuffled queue and move track_a (current) to index 1.
      final shuffled = container.read(playerControllerProvider).queue;
      final cIdx = shuffled.indexWhere((t) => t.videoId == 'track_c');
      expect(cIdx, greaterThan(0));
      controller.removeFromQueue(cIdx, videoId: 'track_c');
      controller.moveQueueItem(0, 1);
      expect(container.read(playerControllerProvider).currentIndex, 1);
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );

      // Turning shuffle off restores original order [track_a, track_b, track_d] without track_c.
      controller.toggleShuffle();
      final restored = container.read(playerControllerProvider);
      expect(restored.shuffle, isFalse);
      expect(ids(), ['track_a', 'track_b', 'track_d']);
      expect(restored.currentIndex, 0);
      expect(restored.currentTrack?.videoId, 'track_a');
    });

    test(
      'repeat all wraps to edited head and repeat one stays unchanged',
      () async {
        final controller = container.read(playerControllerProvider.notifier);
        await controller.playQueue([fakeApi.trackA, fakeApi.trackB, trackC]);
        await _flushMicrotasks();

        // Repeat all: move track_c to head and track_a to tail.
        controller.cycleRepeatMode(); // all
        controller.moveQueueItem(2, 0); // [track_c, track_a, track_b]
        controller.removeFromQueue(2, videoId: 'track_b'); // [track_c, track_a]
        expect(container.read(playerControllerProvider).currentIndex, 1);

        mockBackend.simulateCompleted();
        await _flushMicrotasks();
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'track_c',
        );

        // Repeat one: reorder/remove does not change repeat-one behavior.
        controller.cycleRepeatMode(); // one
        controller.moveQueueItem(0, 1); // [track_a, track_c], currentIndex = 1
        mockBackend.simulateCompleted();
        await _flushMicrotasks();
        expect(
          container.read(playerControllerProvider).currentTrack?.videoId,
          'track_c',
        );
      },
    );

    test('changing the queue tail refreshes autoplay suggestions', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB, trackC]);
      await _flushMicrotasks();
      expect(fakeApi.autoplaySeeds, ['track_c']);

      // Move track_b to the tail: autoplay re-fetches with track_b as seed.
      controller.moveQueueItem(1, 2);
      await _flushMicrotasks();
      expect(fakeApi.autoplaySeeds, ['track_c', 'track_b']);

      // Remove the tail track_b: tail becomes track_c again and re-fetches.
      controller.removeFromQueue(2, videoId: 'track_b');
      await _flushMicrotasks();
      expect(fakeApi.autoplaySeeds, ['track_c', 'track_b', 'track_c']);
    });
  });

  group('Queue with the same song twice (#348)', () {
    PlayerQueueState read() => container.read(playerControllerProvider);
    PlayerController controller() =>
        container.read(playerControllerProvider.notifier);
    List<String> titles() => [for (final t in read().queue) t.title];

    // The title tells the copies of one song apart.
    YtmTrack song(
      String id,
      String title, {
      YtmLiveKind liveKind = YtmLiveKind.none,
    }) => YtmTrack(
      videoId: id,
      title: title,
      artist: 'Test Artist',
      durationSeconds: 180,
      liveKind: liveKind,
    );
    List<YtmTrack> abac() => [
      song('track_a', 'A1'),
      song('track_b', 'B'),
      song('track_a', 'A2'),
      song('track_c', 'C'),
    ];

    Future<void> playAt(List<YtmTrack> tracks, int index) async {
      await controller().playQueue(tracks, initialIndex: index);
      await _flushMicrotasks();
    }

    Future<void> playIndex(int index) async {
      await controller().playQueueIndex(index);
      await _flushMicrotasks();
    }

    void expectCurrent(int index, String title) {
      expect(read().currentIndex, index);
      expect(read().currentTrack?.title, title);
    }

    setUp(() async {
      // Keep the queue as it is at its end.
      await container.read(autoplayProvider.notifier).setEnabled(false);
    });

    test('next goes on from the copy that plays', () async {
      await playAt([
        song('track_a', 'A1'),
        song('track_b', 'B'),
        song('track_c', 'C'),
      ], 1);
      controller().enqueueNext(song('track_a', 'A2'));
      expect(titles(), ['A1', 'B', 'A2', 'C']);
      await controller().skipToNext();
      await _flushMicrotasks();
      expectCurrent(2, 'A2');
      await controller().skipToNext();
      await _flushMicrotasks();
      expectCurrent(3, 'C');
    });

    test('the end of a song goes on from the copy that plays', () async {
      await playAt(abac(), 1);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expectCurrent(2, 'A2');
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expectCurrent(3, 'C');
    });

    test('previous and a tapped row use the selected position', () async {
      await playAt(abac(), 0);
      await playIndex(3);
      expectCurrent(3, 'C');
      await controller().skipToPrevious();
      await _flushMicrotasks();
      expectCurrent(2, 'A2');
      await playIndex(0);
      expectCurrent(0, 'A1');
      await playIndex(2);
      expectCurrent(2, 'A2');
    });

    test(
      'songs left out before the selected copy shift its position',
      () async {
        const deleted = YtmTrack(videoId: '', title: 'Gone', artist: 'X');
        expect(deleted.isPlayable, isFalse);
        final tracks = [
          deleted,
          song('live_1', 'Live', liveKind: YtmLiveKind.live),
          ...abac(),
        ];
        await playAt(tracks, 4);
        expect(titles(), ['A1', 'B', 'A2', 'C']);
        expectCurrent(2, 'A2');

        await controller().playTrack(tracks[4], queue: tracks);
        await _flushMicrotasks();
        expect(titles(), ['A1', 'B', 'A2', 'C']);
        expectCurrent(2, 'A2');
      },
    );

    test(
      'a live stream and an unplayable copy that stay in the queue count',
      () async {
        const unplayable = YtmTrack(
          videoId: 'track_a',
          title: 'A0',
          artist: 'X',
          itemType: YtmItemType.album,
          browseId: 'MPREb_a',
        );
        expect(unplayable.isPlayable, isFalse);
        final tracks = [
          unplayable,
          song('live_1', 'Live', liveKind: YtmLiveKind.live),
          ...abac(),
        ];
        await controller().playTrack(
          tracks[4],
          queue: tracks,
          routeLiveToStation: false,
        );
        await _flushMicrotasks();
        expect(titles(), ['A0', 'Live', 'A1', 'B', 'A2', 'C']);
        expectCurrent(4, 'A2');
        await controller().skipToNext();
        await _flushMicrotasks();
        expect(read().currentTrack?.title, 'C');
      },
    );

    test('a list starts at the chosen copy', () async {
      await playAt(abac(), 2);
      expectCurrent(2, 'A2');

      // The very same object twice.
      final a = song('track_a', 'A');
      await playAt([a, song('track_b', 'B'), a], 2);
      expectCurrent(2, 'A');

      final tracks = abac();
      await controller().playTrack(tracks[2], queue: tracks);
      await _flushMicrotasks();
      expectCurrent(2, 'A2');
    });

    test('a list starts at the chosen copy when the download record changes '
        'the duration', () async {
      await saveDownloaded(
        song('track_a', 'A').copyWith(durationSeconds: 200),
        durationMs: 200000,
      );
      final tracks = abac();
      await controller().playTrack(tracks[2], queue: tracks);
      await _flushMicrotasks();
      expectCurrent(2, 'A2');
      expect(read().currentTrack?.durationSeconds, 200);
    });

    test(
      'turning shuffle off keeps the position of the current copy',
      () async {
        await playAt(abac(), 2);
        controller().toggleShuffle();
        expectCurrent(0, 'A2');
        controller().toggleShuffle();
        expect(titles(), ['A1', 'B', 'A2', 'C']);
        expectCurrent(2, 'A2');
      },
    );

    test(
      'moving to another copy while shuffled restores its position',
      () async {
        await playAt(abac(), 2);
        for (final title in ['A1', 'A2', 'C']) {
          controller().toggleShuffle();
          await playIndex(titles().indexOf(title));
          expect(read().currentTrack?.title, title);
          controller().toggleShuffle();
          expect(titles(), ['A1', 'B', 'A2', 'C']);
          expect(read().currentTrack?.title, title);
        }
      },
    );

    test('moves, removals and additions while shuffled are kept', () async {
      await playAt(abac(), 2);
      controller().toggleShuffle();
      controller().moveQueueItem(0, 3);
      controller().removeFromQueue(titles().indexOf('B'), videoId: 'track_b');
      controller().enqueueNext(song('track_d', 'D'));
      controller().addToQueue(song('track_e', 'E'));
      controller().enqueueNextAll([song('track_f', 'F')]);
      controller().addAllToQueue([song('track_g', 'G')]);
      expect(read().currentTrack?.title, 'A2');
      controller().toggleShuffle();
      expect(titles(), ['A1', 'A2', 'C', 'F', 'D', 'E', 'G']);
      expectCurrent(1, 'A2');
    });

    test('clearing the upcoming songs while shuffled is kept', () async {
      await playAt(abac(), 2);
      controller().toggleShuffle();
      controller().moveQueueItem(titles().indexOf('A1'), 0);
      expectCurrent(1, 'A2');
      controller().clearUpcomingQueue();
      controller().toggleShuffle();
      expect(titles(), ['A1', 'A2']);
      expectCurrent(1, 'A2');
    });

    test(
      'a copy added while shuffled takes the free place of its song',
      () async {
        await playAt(abac(), 1);
        controller().toggleShuffle();
        controller().removeFromQueue(
          titles().indexOf('A1'),
          videoId: 'track_a',
        );
        controller().addToQueue(song('track_a', 'A3'));
        await playIndex(titles().indexOf('A3'));
        controller().toggleShuffle();
        expect(titles(), ['A3', 'B', 'A2', 'C']);
        expectCurrent(0, 'A3');
      },
    );

    test('a list started while shuffled does not use old positions', () async {
      await playAt(abac(), 2);
      controller().toggleShuffle();
      final other = [
        song('track_c', 'C'),
        song('track_a', 'A1'),
        song('track_a', 'A2'),
        song('track_b', 'B'),
      ];
      await controller().playTrack(other[2], queue: other);
      await _flushMicrotasks();
      expectCurrent(2, 'A2');
      controller().toggleShuffle();
      expect(titles().toSet(), {'A1', 'A2', 'B', 'C'});
      expect(read().currentTrack?.title, 'A2');
    });
  });

  group('自動再生', () {
    Future<PlayerController> playAB() async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      return controller;
    }

    List<String> ids(List<YtmTrack> tracks) => [
      for (final t in tracks) t.videoId,
    ];

    test('キューの残りが少なければキュー末尾を種に関連曲を取り、種とキューの曲を除く', () async {
      await playAB();
      final state = container.read(playerControllerProvider);
      expect(fakeApi.autoplaySeeds, ['track_b']);
      expect(ids(state.autoplayTracks), ['auto_c', 'auto_d']);
    });

    test('最後の曲が終わると自動再生の曲をキューへ移して続ける', () async {
      final controller = await playAB();
      await controller.skipToNext();
      await _flushMicrotasks();
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'auto_c');
      expect(ids(state.queue), ['track_a', 'track_b', 'auto_c']);
      expect(ids(state.autoplayTracks), contains('auto_d'));
    });

    test('キュー画面の薄い曲を押すとその曲までをキューへ移して再生する', () async {
      final controller = await playAB();
      await controller.playAutoplayIndex(1);
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'auto_d');
      expect(ids(state.queue), ['track_a', 'track_b', 'auto_c', 'auto_d']);
    });

    test('リピート中・シャッフル中は取得せず、手元の曲も捨てる', () async {
      final controller = await playAB();
      expect(
        container.read(playerControllerProvider).autoplayTracks,
        isNotEmpty,
      );
      controller.cycleRepeatMode(); // 全曲リピート
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).autoplayTracks, isEmpty);
      controller.cycleRepeatMode(); // 1 曲リピート
      controller.cycleRepeatMode(); // オフ
      controller.toggleShuffle();
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).autoplayTracks, isEmpty);
      expect(fakeApi.autoplaySeeds, ['track_b']);
    });

    test('設定オフなら取得せず、最後の手動の次へは従来どおり先頭へ', () async {
      await container.read(autoplayProvider.notifier).setEnabled(false);
      final controller = await playAB();
      expect(fakeApi.autoplaySeeds, isEmpty);
      await controller.skipToNext();
      await _flushMicrotasks();
      await controller.skipToNext();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
    });

    test('設定をオフにすると手元の自動再生の曲を捨てる', () async {
      await playAB();
      await container.read(autoplayProvider.notifier).setEnabled(false);
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).autoplayTracks, isEmpty);
    });

    test('取得に失敗したら最後の曲で止まる', () async {
      fakeApi.autoplayError = DioException(
        requestOptions: RequestOptions(path: '/next'),
        type: DioExceptionType.connectionError,
      );
      final controller = await playAB();
      await controller.skipToNext();
      await _flushMicrotasks();
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'track_b');
      expect(state.isPlaying, isFalse);
    });

    test('取得を待つ間に別の曲を再生したら自動再生へ移らない', () async {
      final pending = Completer<YtmWatchNextResult>();
      fakeApi.autoplayCompleter = pending;
      final controller = await playAB();
      await controller.skipToNext();
      await _flushMicrotasks();
      final waiting = controller.skipToNext();
      await _flushMicrotasks();
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      pending.complete(YtmWatchNextResult(queue: [...fakeApi.autoplayQueue]));
      await waiting;
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
    });

    test('曲の終了時に取得中なら待ってから移る', () async {
      final pending = Completer<YtmWatchNextResult>();
      fakeApi.autoplayCompleter = pending;
      final controller = await playAB();
      await controller.skipToNext();
      await _flushMicrotasks();
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
      pending.complete(YtmWatchNextResult(queue: [...fakeApi.autoplayQueue]));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'auto_c',
      );
    });

    test('移した後に残りが少なければ新しい種で追加で取る', () async {
      final controller = await playAB();
      fakeApi.autoplayQueue = const [
        YtmTrack(videoId: 'auto_e', title: 'Auto E', artist: 'X'),
      ];
      await controller.playAutoplayIndex(1);
      await _flushMicrotasks();
      expect(fakeApi.autoplaySeeds, ['track_b', 'auto_d']);
      expect(ids(container.read(playerControllerProvider).autoplayTracks), [
        'auto_e',
      ]);
    });

    test('取得後に「次に再生」で入れた曲は二重にキューへ入れない', () async {
      final controller = await playAB();
      controller.enqueueNext(fakeApi.autoplayQueue.first); // auto_c
      await _flushMicrotasks();
      await controller.playAutoplayIndex(0);
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.queue.where((t) => t.videoId == 'auto_c'), hasLength(1));
      expect(state.currentTrack?.videoId, 'auto_c');
    });

    test('終了後に自動再生の取得を待つ間、状態が変わっても関連曲へ進む', () async {
      final pending = Completer<YtmWatchNextResult>();
      fakeApi.autoplayCompleter = pending;
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(
        fakeApi.trackA,
        queue: [fakeApi.trackA],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();
      expect(fakeApi.autoplaySeeds, ['track_a']);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      // iOS は終了後に曲の長さを通知し直し、状態が「読み込み中」に変わることがある
      mockBackend.simulateStateOnly(PlayerPlaybackStatus.loading);
      await _flushMicrotasks();
      pending.complete(YtmWatchNextResult(queue: [...fakeApi.autoplayQueue]));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'auto_c',
      );
    });

    test('終了後の待ちの間に同じ曲を再生し直したら関連曲へ移らない', () async {
      final pending = Completer<YtmWatchNextResult>();
      fakeApi.autoplayCompleter = pending;
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(
        fakeApi.trackA,
        queue: [fakeApi.trackA],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      await controller.togglePlayPause(); // 最初から再生し直す
      await _flushMicrotasks();
      pending.complete(YtmWatchNextResult(queue: [...fakeApi.autoplayQueue]));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
    });

    test('キューが 1 曲でも自動再生の曲があれば次へ進める', () async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, queue: [fakeApi.trackA]);
      await _flushMicrotasks();
      expect(controller.canSkipToNextTrack, isTrue);
    });

    test('playAutoplayIndex updates queue, currentIndex, and autoplayTracks atomically without intermediate shrink', () async {
      final gatedStore = _GatedOfflineMediaStore();
      final localApi = _FakeYtmApiClient()
        ..autoplayQueue = const [
          YtmTrack(videoId: 'auto_c', title: 'Auto C', artist: 'X'),
        ];
      final localContainer = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(localApi),
          audioBackendProvider.overrideWithValue(mockBackend),
          offlineMediaStoreProvider.overrideWithValue(gatedStore),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
        ],
      );
      addTearDown(localContainer.dispose);

      final controller = localContainer.read(playerControllerProvider.notifier);
      await controller.playTrack(
        localApi.trackA,
        queue: [localApi.trackA],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();
      expect(
        ids(localContainer.read(playerControllerProvider).autoplayTracks),
        ['auto_c'],
      );

      final observed = <({int queueLen, int index, int autoLen})>[];
      localContainer.listen(playerControllerProvider, (_, next) {
        observed.add((
          queueLen: next.queue.length,
          index: next.currentIndex,
          autoLen: next.autoplayTracks.length,
        ));
      });

      final gate = Completer<void>();
      gatedStore.getRecordGates['auto_c'] = gate;
      final future = controller.playAutoplayIndex(0);
      await _flushMicrotasks();

      // During getRecord await, autoplayTracks must not shrink before queue grows.
      final mid = localContainer.read(playerControllerProvider);
      expect(ids(mid.queue), ['track_a']);
      expect(mid.currentIndex, 0);
      expect(ids(mid.autoplayTracks), ['auto_c']);
      expect(observed.any((s) => s.queueLen == 1 && s.autoLen == 0), isFalse);

      gate.complete();
      await future;
      await _flushMicrotasks();

      final after = localContainer.read(playerControllerProvider);
      expect(ids(after.queue), ['track_a', 'auto_c']);
      expect(after.currentIndex, 1);
      expect(after.autoplayTracks.any((t) => t.videoId == 'auto_c'), isFalse);
      expect(observed.any((s) => s.queueLen == 1 && s.autoLen == 0), isFalse);
    });

    test(
      'playAutoplayIndex preserves candidates fetched while awaiting getRecord',
      () async {
        final gatedStore = _GatedOfflineMediaStore();
        final localApi = _FakeYtmApiClient()
          ..autoplayQueue = const [
            YtmTrack(videoId: 'auto_c', title: 'Auto C', artist: 'X'),
            YtmTrack(videoId: 'auto_d', title: 'Auto D', artist: 'X'),
          ];
        final localContainer = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
            ytmInnerTubeClientProvider.overrideWithValue(localApi),
            audioBackendProvider.overrideWithValue(mockBackend),
            offlineMediaStoreProvider.overrideWithValue(gatedStore),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: [fakeLyrics]),
            ),
            lyricsTranslationServiceProvider.overrideWithValue(
              _NoOpLyricsTranslationService(),
            ),
          ],
        );
        addTearDown(localContainer.dispose);

        final controller = localContainer.read(
          playerControllerProvider.notifier,
        );
        await controller.playTrack(
          localApi.trackA,
          queue: [localApi.trackA],
          fetchWatchNextContext: false,
        );
        await _flushMicrotasks();

        // Pause the prefetch that runs after promoting auto_c.
        final prefetchCompleter = Completer<YtmWatchNextResult>();
        localApi.autoplayCompleter = prefetchCompleter;
        await controller.playAutoplayIndex(0);
        await _flushMicrotasks();
        expect(
          ids(localContainer.read(playerControllerProvider).autoplayTracks),
          ['auto_d'],
        );

        // Start promoting auto_d while gating its getRecord.
        final gate = Completer<void>();
        gatedStore.getRecordGates['auto_d'] = gate;
        final future = controller.playAutoplayIndex(0);
        await _flushMicrotasks();

        // Complete the in-flight prefetch while getRecord is still pending.
        prefetchCompleter.complete(
          const YtmWatchNextResult(
            queue: [
              YtmTrack(videoId: 'auto_c', title: 'seed', artist: 'X'),
              YtmTrack(videoId: 'auto_e', title: 'Auto E', artist: 'X'),
              YtmTrack(videoId: 'auto_f', title: 'Auto F', artist: 'X'),
            ],
          ),
        );
        await _flushMicrotasks();
        expect(
          ids(localContainer.read(playerControllerProvider).autoplayTracks),
          ['auto_d', 'auto_e', 'auto_f'],
        );

        // Release getRecord and verify auto_e / auto_f are preserved.
        localApi.autoplayCompleter = null;
        localApi.autoplayQueue = const [];
        gate.complete();
        await future;
        await _flushMicrotasks();

        final after = localContainer.read(playerControllerProvider);
        expect(ids(after.queue), ['track_a', 'auto_c', 'auto_d']);
        expect(after.currentIndex, 2);
        expect(ids(after.autoplayTracks), ['auto_e', 'auto_f']);
      },
    );

    test('playAutoplayIndex recomputes queue from live state and respects eligibility changes during getRecord', () async {
      final gatedStore = _GatedOfflineMediaStore();
      final localApi = _FakeYtmApiClient()
        ..autoplayQueue = const [
          YtmTrack(videoId: 'auto_c', title: 'Auto C', artist: 'X'),
          YtmTrack(videoId: 'auto_d', title: 'Auto D', artist: 'X'),
        ];
      final localContainer = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(localApi),
          audioBackendProvider.overrideWithValue(mockBackend),
          offlineMediaStoreProvider.overrideWithValue(gatedStore),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
        ],
      );
      addTearDown(localContainer.dispose);

      final controller = localContainer.read(playerControllerProvider.notifier);
      await controller.playTrack(
        localApi.trackA,
        queue: [localApi.trackA],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();

      // (1) Queue addition during getRecord is preserved.
      final gate1 = Completer<void>();
      gatedStore.getRecordGates['auto_c'] = gate1;
      final future1 = controller.playAutoplayIndex(0);
      await _flushMicrotasks();
      controller.addToQueue(localApi.trackB);
      gate1.complete();
      await future1;
      await _flushMicrotasks();

      var state = localContainer.read(playerControllerProvider);
      expect(ids(state.queue), ['track_a', 'track_b', 'auto_c']);
      expect(state.currentIndex, 2);
      expect(ids(state.autoplayTracks), contains('auto_d'));

      // (2) Ineligibility toggle during getRecord does not resurrect autoplayTracks.
      final gate2 = Completer<void>();
      gatedStore.getRecordGates['auto_d'] = gate2;
      final future2 = controller.playAutoplayIndex(0);
      await _flushMicrotasks();
      controller.cycleRepeatMode(); // PlayerRepeatMode.all
      await _flushMicrotasks();
      gate2.complete();
      await future2;
      await _flushMicrotasks();

      state = localContainer.read(playerControllerProvider);
      expect(ids(state.queue), ['track_a', 'track_b', 'auto_c', 'auto_d']);
      expect(state.currentIndex, 3);
      expect(state.autoplayTracks, isEmpty);
    });

    test(
      'playAutoplayIndex deduplicates track added to queue during getRecord',
      () async {
        final gatedStore = _GatedOfflineMediaStore();
        const autoC = YtmTrack(videoId: 'auto_c', title: 'Auto C', artist: 'X');
        const autoD = YtmTrack(videoId: 'auto_d', title: 'Auto D', artist: 'X');
        final localApi = _FakeYtmApiClient()..autoplayQueue = [autoC, autoD];
        final localContainer = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
            ytmInnerTubeClientProvider.overrideWithValue(localApi),
            audioBackendProvider.overrideWithValue(mockBackend),
            offlineMediaStoreProvider.overrideWithValue(gatedStore),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: [fakeLyrics]),
            ),
            lyricsTranslationServiceProvider.overrideWithValue(
              _NoOpLyricsTranslationService(),
            ),
          ],
        );
        addTearDown(localContainer.dispose);

        final controller = localContainer.read(
          playerControllerProvider.notifier,
        );
        await controller.playTrack(
          localApi.trackA,
          queue: [localApi.trackA],
          fetchWatchNextContext: false,
        );
        await _flushMicrotasks();

        final gate = Completer<void>();
        gatedStore.getRecordGates['auto_c'] = gate;
        final future = controller.playAutoplayIndex(0);
        await _flushMicrotasks();
        // Add a distinct YtmTrack instance with the same videoId as autoC.
        final distinctAutoC = YtmTrack(
          videoId: 'auto_c',
          title: 'Auto C (queue copy)',
          artist: 'X',
          durationSeconds: 180,
        );
        expect(identical(distinctAutoC, autoC), isFalse);
        controller.addToQueue(distinctAutoC);
        gate.complete();
        await future;
        await _flushMicrotasks();

        final state = localContainer.read(playerControllerProvider);
        expect(ids(state.queue), ['track_a', 'auto_c']);
        expect(state.currentIndex, 1);
        expect(state.currentTrack?.videoId, 'auto_c');
      },
    );
  });

  group('1 曲だけの明示キュー（ホーム・最近再生から選んだ場合）', () {
    Future<PlayerController> playSingle() async {
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA, queue: [fakeApi.trackA]);
      await _flushMicrotasks();
      return controller;
    }

    List<String> ids(List<YtmTrack> tracks) => [
      for (final t in tracks) t.videoId,
    ];

    test('キューは選んだ 1 曲のまま、選んだ曲を種に自動再生へ流れる', () async {
      await playSingle();
      var state = container.read(playerControllerProvider);
      expect(ids(state.queue), ['track_a']);
      expect(fakeApi.autoplaySeeds, ['track_a']);
      expect(ids(state.autoplayTracks), isNotEmpty);
      expect(state.autoplayTracks.any((t) => t.videoId == 'track_a'), isFalse);
      final firstAutoplay = state.autoplayTracks.first.videoId;

      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, firstAutoplay);
      expect(ids(state.queue), ['track_a', firstAutoplay]);
    });

    test('自動再生オフなら 1 曲で終わる', () async {
      await container.read(autoplayProvider.notifier).setEnabled(false);
      await playSingle();
      expect(fakeApi.autoplaySeeds, isEmpty);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(ids(state.queue), ['track_a']);
      expect(state.currentTrack?.videoId, 'track_a');
      expect(state.isPlaying, isFalse);
    });

    test('取得に失敗しても選んだ曲は再生し、1 曲で終わる', () async {
      fakeApi.autoplayError = DioException(
        requestOptions: RequestOptions(path: '/next'),
        type: DioExceptionType.connectionError,
      );
      await playSingle();
      var state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'track_a');
      expect(state.isPlaying, isTrue);
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      state = container.read(playerControllerProvider);
      expect(ids(state.queue), ['track_a']);
      expect(state.currentTrack?.videoId, 'track_a');
      expect(state.isPlaying, isFalse);
    });

    test('リピート・シャッフル中は自動再生を取らない（キューは 1 曲のまま）', () async {
      final controller = await playSingle();
      controller.cycleRepeatMode(); // 全曲リピート
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).autoplayTracks, isEmpty);
      controller.cycleRepeatMode(); // 1 曲リピート
      controller.cycleRepeatMode(); // オフ
      controller.toggleShuffle();
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.autoplayTracks, isEmpty);
      expect(ids(state.queue), ['track_a']);
    });

    test('キューを閉じるとキューと自動再生候補の両方が消えて止まる', () async {
      final controller = await playSingle();
      expect(
        container.read(playerControllerProvider).autoplayTracks,
        isNotEmpty,
      );
      await controller.clearQueueAndStop();
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.queue, isEmpty);
      expect(state.autoplayTracks, isEmpty);
      expect(state.currentTrack, isNull);
      expect(state.isPlaying, isFalse);
    });
  });

  group('ホームのミックス（#81）', () {
    test('queue を渡さずミックスの曲を再生すると、ミックスの曲群がキューに入る', () async {
      fakeApi.autoplayQueue = [
        fakeApi.trackB,
        const YtmTrack(videoId: 'track_c', title: 'C', artist: 'Z'),
      ];
      const mix = YtmTrack(
        videoId: 'track_a',
        title: 'Horizon One',
        artist: 'Artist Alpha',
        playlistId: 'RDAMVMtrack_a',
      );
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(mix);
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      // ミックス（RDAMVM）で watch-next を取り、その曲群でキューを作り直す
      expect(fakeApi.autoplaySeeds, contains('track_a'));
      expect(
        [for (final t in state.queue) t.videoId],
        ['track_a', 'track_b', 'track_c'],
      );
      expect(state.currentTrack?.videoId, 'track_a');
    });
  });

  group('再生中の曲のアーティスト・アルバムの補完', () {
    const refsA = YtmTrack(
      videoId: 'track_a',
      title: 'Horizon One',
      artist: 'Artist Alpha',
      album: 'Album A',
      artists: [YtmArtistRef(name: 'Artist Alpha', browseId: 'UCalpha')],
      albumBrowseId: 'MPREb_a',
    );

    test('watch-next の自分の項目から ID とアルバム名を補い、端末の履歴にも残す', () async {
      fakeApi.watchNextQueue = [refsA, fakeApi.trackB];
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(fakeApi.trackA);
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.artists.single.browseId, 'UCalpha');
      expect(state.currentTrack?.albumBrowseId, 'MPREb_a');
      expect(state.currentTrack?.album, 'Album A');
      expect(state.localRecentTracks.first.albumBrowseId, 'MPREb_a');
    });

    test('watch-next が届く前に別の曲を再生したら補わない', () async {
      final delayed = Completer<YtmWatchNextResult>();
      fakeApi.delayedWatchNextCompleter = delayed;
      final controller = container.read(playerControllerProvider.notifier);
      unawaited(controller.playTrack(fakeApi.trackA));
      await _flushMicrotasks();
      await controller.playTrack(fakeApi.trackB, fetchWatchNextContext: false);
      await _flushMicrotasks();
      delayed.complete(const YtmWatchNextResult(queue: [refsA]));
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.videoId, 'track_b');
      expect(state.queue.any((t) => t.albumBrowseId != null), isFalse);
    });
  });

  group('公式再生履歴との統合', () {
    late _TestAuth auth;
    final base = DateTime.utc(2026, 12, 15, 12);

    ProviderContainer makeContainer(YtmAuthState initial) {
      auth = _TestAuth(initial);
      final c = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
          authControllerProvider.overrideWith(() => auth),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    PlayerController start(ProviderContainer c, {DateTime? now}) {
      final controller = c.read(playerControllerProvider.notifier);
      controller.clock = () => now ?? base;
      return controller;
    }

    test('起動時にログイン中なら取得し、候補は他の端末の曲になる', () async {
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(_signedIn('s1'));
      start(c);
      await _flushMicrotasks();

      final state = c.read(playerControllerProvider);
      expect(fakeApi.playbackHistoryCalls, 1);
      expect(state.recentTracks.map((t) => t.videoId), ['track_b']);
      expect(state.resumeCandidate?.videoId, 'track_b');
      expect(state.resumeFromOtherDevice, isTrue);
      expect(state.hasMiniPlayerContent, isTrue);
    });

    test('認証の読み込みが終わってから取得する', () async {
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(const YtmAuthState(isLoading: true));
      start(c);
      await _flushMicrotasks();
      expect(fakeApi.playbackHistoryCalls, 0);

      auth.set(_signedIn('s1'));
      await _flushMicrotasks();
      expect(fakeApi.playbackHistoryCalls, 1);
      expect(
        c.read(playerControllerProvider).recentTracks.single.videoId,
        'track_b',
      );
    });

    test('復帰時は前回の試行から 30 秒以上経っていれば取り直す', () async {
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(_signedIn('s1'));
      final controller = start(c);
      await _flushMicrotasks();
      expect(fakeApi.playbackHistoryCalls, 1);

      controller.clock = () => base.add(const Duration(seconds: 10));
      controller.handleAppResumed();
      await _flushMicrotasks();
      expect(fakeApi.playbackHistoryCalls, 1);

      controller.clock = () => base.add(const Duration(seconds: 31));
      controller.handleAppResumed();
      await _flushMicrotasks();
      expect(fakeApi.playbackHistoryCalls, 2);
    });

    test('ログアウトで走っている取得を中断し、公式履歴を捨てる', () async {
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(_signedIn('s1'));
      final controller = start(c);
      await _flushMicrotasks();
      expect(c.read(playerControllerProvider).remoteHistoryIds, {'track_b'});

      // 次の取得を保留にしておき、その間にログアウトする
      final pending = Completer<List<YtmTrack>?>();
      fakeApi.playbackHistoryCompleter = pending;
      unawaited(controller.refreshPlaybackHistory());
      await _flushMicrotasks();
      final inflightToken = fakeApi.playbackHistoryTokens.last;

      fakeApi.playbackHistoryCompleter = null;
      fakeApi.playbackHistory = null;
      auth.set(const YtmAuthState());
      await _flushMicrotasks();
      expect(inflightToken?.isCancelled, isTrue);

      // 古い認証の結果が後から届いても使わない
      pending.complete([fakeApi.trackA]);
      await _flushMicrotasks();
      final state = c.read(playerControllerProvider);
      expect(state.remoteHistoryIds, isEmpty);
      expect(state.recentTracks, isEmpty);
      expect(state.hasMiniPlayerContent, isFalse);
    });

    test('アカウントを切り替えると前のアカウントの履歴を捨てて取り直す', () async {
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(_signedIn('s1'));
      start(c);
      await _flushMicrotasks();

      fakeApi.playbackHistory = [fakeApi.trackA];
      auth.set(_signedIn('s2'));
      await _flushMicrotasks();
      expect(fakeApi.playbackHistoryCalls, 2);
      expect(
        c.read(playerControllerProvider).recentTracks.map((t) => t.videoId),
        ['track_a'],
      );
    });

    test('取得に失敗しても表示を保つ', () async {
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(_signedIn('s1'));
      final controller = start(c);
      await _flushMicrotasks();

      fakeApi.playbackHistoryError = DioException(
        requestOptions: RequestOptions(path: '/browse'),
        type: DioExceptionType.connectionError,
      );
      await controller.refreshPlaybackHistory();
      expect(
        c.read(playerControllerProvider).recentTracks.map((t) => t.videoId),
        ['track_b'],
      );
    });

    test('端末内の読み込みより取得が先でも統合し、公式の曲は保存しない', () async {
      final localPlayedAt = base
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'ytm_recent_tracks_v1': jsonEncode([fakeApi.trackA.toJson()]),
        'ytm_recent_played_at_v1': jsonEncode({
          'track_a': localPlayedAt,
          'stale_id': 1,
        }),
      });
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(_signedIn('s1'));
      final controller = start(c);
      await _flushMicrotasks();

      var state = c.read(playerControllerProvider);
      // 直近 5 分の端末内の再生は未反映分として先頭
      expect(state.recentTracks.map((t) => t.videoId), ['track_a', 'track_b']);
      expect(state.resumeCandidate?.videoId, 'track_a');
      expect(state.resumeFromOtherDevice, isFalse);

      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      final prefs = await SharedPreferences.getInstance();
      final saved =
          jsonDecode(prefs.getString('ytm_recent_tracks_v1')!) as List;
      expect(saved.map((e) => (e as Map)['videoId']), ['track_a']);
      final savedAt =
          jsonDecode(prefs.getString('ytm_recent_played_at_v1')!) as Map;
      expect(savedAt.keys, ['track_a']);
      state = c.read(playerControllerProvider);
      expect(state.resumeCandidate, isNull);
    });

    test('端末の最後の曲と公式の先頭が違えば「他の端末で再生」', () async {
      SharedPreferences.setMockInitialValues({
        'ytm_recent_tracks_v1': jsonEncode([fakeApi.trackA.toJson()]),
        'ytm_recent_played_at_v1': jsonEncode({
          'track_a': base
              .subtract(const Duration(hours: 2))
              .millisecondsSinceEpoch,
        }),
      });
      fakeApi.playbackHistory = [fakeApi.trackB, fakeApi.trackA];
      final c = makeContainer(_signedIn('s1'));
      start(c);
      await _flushMicrotasks();
      var state = c.read(playerControllerProvider);
      expect(state.resumeCandidate?.videoId, 'track_b');
      expect(state.resumeFromOtherDevice, isTrue);

      fakeApi.playbackHistory = [fakeApi.trackA, fakeApi.trackB];
      await c.read(playerControllerProvider.notifier).refreshPlaybackHistory();
      state = c.read(playerControllerProvider);
      expect(state.resumeCandidate?.videoId, 'track_a');
      expect(state.resumeFromOtherDevice, isFalse);
    });

    test('この端末の再生は取得まで先頭、取得後は他の端末の新しい再生が上', () async {
      fakeApi.playbackHistory = [fakeApi.trackB];
      final c = makeContainer(_signedIn('s1'));
      final controller = start(c);
      await _flushMicrotasks();

      controller.clock = () => base.add(const Duration(minutes: 1));
      await controller.playTrack(fakeApi.trackA, fetchWatchNextContext: false);
      await _flushMicrotasks();
      expect(
        c.read(playerControllerProvider).recentTracks.map((t) => t.videoId),
        ['track_a', 'track_b'],
      );

      // その後、他の端末で track_b を再生し、公式は [track_b, track_a]
      controller.clock = () => base.add(const Duration(minutes: 3));
      fakeApi.playbackHistory = [fakeApi.trackB, fakeApi.trackA];
      await controller.refreshPlaybackHistory();
      expect(
        c.read(playerControllerProvider).recentTracks.map((t) => t.videoId),
        ['track_b', 'track_a'],
      );
    });

    group('history recording off (#345)', () {
      List<String> shown(ProviderContainer c) => [
        for (final t in c.read(playerControllerProvider).recentTracks)
          t.videoId,
      ];
      const other = YtmTrack(videoId: 'other', title: 'O', artist: 'o');

      Map<String, Object> savedPlays() => {
        'ytm_recent_tracks_v1': jsonEncode([
          fakeApi.trackB.toJson(),
          fakeApi.trackA.toJson(),
        ]),
        'ytm_recent_played_at_v1': jsonEncode({
          for (final (id, hours) in [('track_b', 1), ('track_a', 2)])
            id: base.subtract(Duration(hours: hours)).millisecondsSinceEpoch,
        }),
      };

      test('the latest play stays first after the history is refetched, '
          'and nothing is sent', () async {
        SharedPreferences.setMockInitialValues({
          PlaybackHistoryNotifier.prefKey: false,
        });
        fakeApi.playbackHistory = [other, fakeApi.trackA];
        final c = makeContainer(_signedIn('s1'));
        final controller = start(c);
        await _flushMicrotasks();
        expect(shown(c), ['other', 'track_a']);

        await controller.playTrack(
          fakeApi.trackB,
          fetchWatchNextContext: false,
        );
        await _flushMicrotasks();
        controller.clock = () => base.add(const Duration(minutes: 5));
        await controller.playTrack(
          fakeApi.trackA,
          fetchWatchNextContext: false,
        );
        await _flushMicrotasks();
        expect(shown(c), ['track_a', 'track_b', 'other']);

        // Past the 15 minutes in which a recorded play may still be missing.
        controller.clock = () => base.add(const Duration(hours: 1));
        await controller.refreshPlaybackHistory();
        expect(shown(c), ['track_a', 'track_b', 'other']);
        expect(fakeApi.historyCalls, isEmpty);
        expect(fakeApi.watchTimeCalls, isEmpty);
      });

      test(
        'a saved "off" that loads after the history rebuilds the list',
        () async {
          SharedPreferences.setMockInitialValues(savedPlays());
          fakeApi.playbackHistory = [other, fakeApi.trackA];
          final c = makeContainer(_signedIn('s1'));
          start(c);
          await _flushMicrotasks();
          expect(shown(c), ['other', 'track_a']);

          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool(PlaybackHistoryNotifier.prefKey, false);
          await c.read(playbackHistoryProvider.notifier).reloadFromPrefs();
          await _flushMicrotasks();
          expect(shown(c), ['track_b', 'track_a', 'other']);
        },
      );

      test('starting with recording off lists the saved plays first', () async {
        SharedPreferences.setMockInitialValues({
          ...savedPlays(),
          PlaybackHistoryNotifier.prefKey: false,
        });
        fakeApi.playbackHistory = [other, fakeApi.trackA];
        final c = makeContainer(_signedIn('s1'));
        start(c);
        await _flushMicrotasks();
        expect(shown(c), ['track_b', 'track_a', 'other']);
        final state = c.read(playerControllerProvider);
        expect(state.resumeCandidate?.videoId, 'track_b');
        expect(state.resumeFromOtherDevice, isFalse);
      });

      test('switching the setting rebuilds the list both ways', () async {
        SharedPreferences.setMockInitialValues(savedPlays());
        fakeApi.playbackHistory = [other, fakeApi.trackA];
        final c = makeContainer(_signedIn('s1'));
        start(c);
        await _flushMicrotasks();
        final setting = c.read(playbackHistoryProvider.notifier);

        await setting.setEnabled(false);
        await _flushMicrotasks();
        expect(shown(c), ['track_b', 'track_a', 'other']);

        await setting.setEnabled(true);
        await _flushMicrotasks();
        expect(shown(c), ['other', 'track_a']);
      });
    });

    test('ローカル音源（デモ）の再生も再生時刻を記録する', () async {
      final c = makeContainer(const YtmAuthState());
      final controller = start(c);
      await _flushMicrotasks();
      await controller.playLocalDemo(
        const LoadedLocalDemo(
          manifest: LocalDemoManifest(
            videoId: 'demo_1',
            title: 'Demo',
            artist: 'Demo Artist',
            audioPath: 'assets/demo.m4a',
            lyricsPath: 'assets/demo.lrc',
            format: 'lrc',
          ),
          rawLyrics: '[00:01.00]hello',
        ),
      );
      await _flushMicrotasks();
      final prefs = await SharedPreferences.getInstance();
      final savedAt =
          jsonDecode(prefs.getString('ytm_recent_played_at_v1')!) as Map;
      expect(savedAt['demo_1'], base.millisecondsSinceEpoch);
    });

    test('未ログインでは端末内の最後の曲が候補（ラベルなし）', () async {
      SharedPreferences.setMockInitialValues({
        'ytm_recent_tracks_v1': jsonEncode([fakeApi.trackA.toJson()]),
      });
      final c = makeContainer(const YtmAuthState());
      start(c);
      await _flushMicrotasks();
      final state = c.read(playerControllerProvider);
      expect(state.resumeCandidate?.videoId, 'track_a');
      expect(state.resumeFromOtherDevice, isFalse);
    });
  });

  group('尺の正本一本化', () {
    YtmTrack pollutedA([int seconds = 450]) =>
        fakeApi.trackA.copyWith(durationSeconds: seconds);

    Future<List<dynamic>> savedRecentJson() async {
      final prefs = await SharedPreferences.getInstance();
      return jsonDecode(prefs.getString('ytm_recent_tracks_v1')!) as List;
    }

    test('旧記録は入口の 3 倍尺ではなく記録の秒数で再生し最近再生へも残す', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      final controller = container.read(playerControllerProvider.notifier);
      final polluted = pollutedA();
      await controller.playTrack(
        polluted,
        queue: [polluted, fakeApi.trackB, polluted],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();

      var state = container.read(playerControllerProvider);
      expect(state.durationMs, 150000);
      expect(
        state.queue
            .where((t) => t.videoId == 'track_a')
            .map((t) => t.durationSeconds),
        [150, 150],
      );
      expect(state.localRecentTracks.first.durationSeconds, 150);
      expect(state.recentTracks.first.durationSeconds, 150);
      final saved = await savedRecentJson();
      expect((saved.first as Map)['durationSeconds'], 150);

      // バックエンドが 3 倍のコンテナ長を報告しても表示尺は戻らない
      mockBackend.simulateDuration(450000);
      await _flushMicrotasks();
      state = container.read(playerControllerProvider);
      expect(state.durationMs, 150000);
    });

    test('新記録は durationMs を入口より優先し入口が違っても同じ尺', () async {
      await saveDownloaded(
        fakeApi.trackA.copyWith(durationSeconds: 300),
        durationMs: 150500,
      );
      final controller = container.read(playerControllerProvider.notifier);

      await controller.playTrack(
        fakeApi.trackA.copyWith(durationSeconds: 151),
        queue: [fakeApi.trackA, fakeApi.trackB],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();
      final fromRecordPage = container
          .read(playerControllerProvider)
          .durationMs;
      expect(fromRecordPage, closeTo(150500, 500));

      await controller.playTrack(
        pollutedA(),
        queue: [pollutedA(), fakeApi.trackB],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();
      final state = container.read(playerControllerProvider);
      expect(state.durationMs, fromRecordPage);
      expect(state.currentTrack?.durationSeconds, 151);
      expect(state.localRecentTracks.first.durationSeconds, 151);
    });

    test('記録に尺が無ければ入口の尺を正本化せず尺なしで残す', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(clearDurationSeconds: true));
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(
        pollutedA(),
        queue: [pollutedA(), fakeApi.trackB],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.durationSeconds, isNull);
      expect(state.localRecentTracks.first.durationSeconds, isNull);
      expect(state.durationMs, isNot(450000));
      final saved = await savedRecentJson();
      expect((saved.first as Map).containsKey('durationSeconds'), isFalse);
    });

    test('記録が無ければストリーム尺でキュー全項目と最近再生を確定する', () async {
      fakeApi.streamDurationSecondsOverride = 150;
      final controller = container.read(playerControllerProvider.notifier);
      final polluted = pollutedA();
      await controller.playTrack(
        polluted,
        queue: [polluted, fakeApi.trackB, polluted],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.durationMs, 150000);
      expect(
        state.queue
            .where((t) => t.videoId == 'track_a')
            .map((t) => t.durationSeconds),
        [150, 150],
      );
      expect(state.localRecentTracks.first.durationSeconds, 150);
      final saved = await savedRecentJson();
      expect((saved.first as Map)['durationSeconds'], 150);
    });

    test('尺がどこにも無ければ報告尺を表示し尺を捏造しない', () async {
      fakeApi.streamNoDuration = true;
      final controller = container.read(playerControllerProvider.notifier);
      final noDuration = fakeApi.trackA.copyWith(clearDurationSeconds: true);
      await controller.playTrack(
        noDuration,
        queue: [noDuration, fakeApi.trackB],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();
      mockBackend.simulateDuration(123000);
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.durationMs, 123000);
      expect(state.currentTrack?.durationSeconds, isNull);
      expect(state.localRecentTracks.first.durationSeconds, isNull);
    });

    test('汚染した端末内最近再生は記録と照合できる曲だけ掃除する', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      SharedPreferences.setMockInitialValues({
        'ytm_recent_tracks_v1': jsonEncode([
          pollutedA().toJson(),
          fakeApi.trackB.toJson(),
        ]),
        'ytm_recent_played_at_v1': jsonEncode({
          'track_a': DateTime.utc(2026, 12, 20).millisecondsSinceEpoch,
          'track_b': DateTime.utc(2026, 12, 19).millisecondsSinceEpoch,
        }),
      });
      container.read(playerControllerProvider.notifier);
      await _flushMicrotasks();
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.localRecentTracks.map((t) => t.durationSeconds), [150, 200]);
      final saved = await savedRecentJson();
      expect((saved.first as Map)['durationSeconds'], 150);
    });

    test('公式履歴表示の汚染尺も記録で掃除し公式側は保存しない', () async {
      await saveDownloaded(fakeApi.trackB.copyWith(durationSeconds: 200));
      fakeApi.playbackHistory = [fakeApi.trackB.copyWith(durationSeconds: 600)];
      final c = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(fakeOnlineChecker),
          ytmInnerTubeClientProvider.overrideWithValue(fakeApi),
          audioBackendProvider.overrideWithValue(MockAudioBackend()),
          offlineMediaStoreProvider.overrideWithValue(offlineStore),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: [fakeLyrics]),
          ),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpLyricsTranslationService(),
          ),
          authControllerProvider.overrideWith(() => _TestAuth(_signedIn('s1'))),
        ],
      );
      addTearDown(c.dispose);
      c.read(playerControllerProvider.notifier);
      await _flushMicrotasks();
      await _flushMicrotasks();

      final state = c.read(playerControllerProvider);
      expect(state.recentTracks.single.durationSeconds, 200);
      expect(state.localRecentTracks, isEmpty);
    });

    test('watch-next 補完で汚染尺が戻らない', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      fakeApi.watchNextQueue = [
        pollutedA().copyWith(albumBrowseId: 'MPREb_a', album: 'Album A'),
        fakeApi.trackB,
      ];
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(pollutedA());
      await _flushMicrotasks();

      final state = container.read(playerControllerProvider);
      expect(state.currentTrack?.durationSeconds, 150);
      expect(state.currentTrack?.albumBrowseId, 'MPREb_a');
      expect(state.localRecentTracks.first.durationSeconds, 150);
    });

    test('シャッフル中に確定した尺は解除後も戻らない', () async {
      final gate = Completer<void>();
      fakeApi.resolveGate = gate;
      final controller = container.read(playerControllerProvider.notifier);
      final polluted = pollutedA();
      final playing = controller.playTrack(
        polluted,
        queue: [
          polluted,
          fakeApi.trackB,
          fakeApi.trackA.copyWith(
            videoId: 'track_c',
            title: 'Horizon Three',
            durationSeconds: 210,
          ),
        ],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();
      controller.toggleShuffle();
      expect(container.read(playerControllerProvider).shuffle, isTrue);
      gate.complete();
      await playing;
      await _flushMicrotasks();
      var state = container.read(playerControllerProvider);
      expect(
        state.queue.firstWhere((t) => t.videoId == 'track_a').durationSeconds,
        180,
      );

      controller.toggleShuffle();
      state = container.read(playerControllerProvider);
      expect(state.shuffle, isFalse);
      expect(
        state.queue.firstWhere((t) => t.videoId == 'track_a').durationSeconds,
        180,
      );
      expect(state.localRecentTracks.first.durationSeconds, 180);
    });

    test('超過許容は記録 ms で 700ms、記録の秒数で 1500ms', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 50);

      // 記録の秒数由来: 許容 1500ms 未満の超過ではまだ進まない
      // （位置を少しずつ進めて、停止判定ではなく超過判定だけを見る）
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();
      for (final pos in [150800, 151100, 151400]) {
        mockBackend.simulatePosition(pos);
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
      mockBackend.simulatePosition(151600);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('記録 ms 由来は +800ms の超過で次へ進む', () async {
      await saveDownloaded(
        fakeApi.trackA.copyWith(durationSeconds: 150),
        durationMs: 150000,
      );
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 50);
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();
      mockBackend.simulatePosition(150800);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('確定尺が無ければ位置が表示尺を超えて進み続けても切らない', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(clearDurationSeconds: true));
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 100);
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();
      for (var i = 0; i < 6; i++) {
        mockBackend.simulatePosition(190000 + i * 1000);
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
    });

    test('オフライン停止は確定尺ありで 2 秒相当、なしで従来どおり長め', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);

      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();
      mockBackend.simulatePosition(60000);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('確定尺なしのオフライン停止はすぐには進まない', () {
      // The end watch is a periodic timer. A fake clock fixes the number of
      // ticks, so a slow machine cannot fit extra ones before the first check.
      fakeAsync((async) {
        String? currentId() =>
            container.read(playerControllerProvider).currentTrack?.videoId;

        unawaited(
          saveDownloaded(fakeApi.trackA.copyWith(clearDurationSeconds: true)),
        );
        async.flushMicrotasks();
        final controller = container.read(playerControllerProvider.notifier);
        unawaited(controller.playQueue([pollutedA(), fakeApi.trackB]));
        async.flushMicrotasks();
        expect(currentId(), 'track_a');
        expect(container.read(playerControllerProvider).isPlaying, isTrue);
        mockBackend.simulatePosition(60000);

        // Tick 1 records the position and ticks 2-5 count the stall, so the
        // four-tick threshold is reached on the fifth tick.
        async.elapse(controller.endWatchInterval * 4);
        expect(currentId(), 'track_a');
        async.elapse(controller.endWatchInterval);
        expect(currentId(), 'track_b');
      });
    });

    test('利用者シーク後は猶予 1 秒の後に停止 1 秒相当で進む', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      var now = DateTime.utc(2026, 12, 20, 12);
      controller.clock = () => now;
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();

      await controller.seekToMs(60000);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );

      now = now.add(const Duration(milliseconds: 1100));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('内部シークには猶予を適用しない', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      var now = DateTime.utc(2026, 12, 20, 12);
      controller.clock = () => now;
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();

      await controller.seekToMs(60000, userSeek: false);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('超過型の診断ログに型・起算・無音時間が残り識別情報は出ない', () async {
      await saveDownloaded(
        fakeApi.trackA.copyWith(durationSeconds: 150),
        durationMs: 150000,
      );
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();
      DeviceLog.clearForTest();

      mockBackend.simulatePosition(150800);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();

      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
      final log = DeviceLog.dump();
      expect(
        log,
        contains(
          'end detected type=overrun origin=confirmed-duration '
          'silenceMs=800',
        ),
      );
      expect(log, contains('confirmedMs=150000'));
      expect(
        log,
        contains('track completed source=watch-overrun type=overrun'),
      );
      expect(log, isNot(contains('track_a')));
      expect(log, isNot(contains('Horizon')));
    });

    test('停止型の診断ログに型・起算・無音時間が残る', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();
      DeviceLog.clearForTest();

      mockBackend.simulatePosition(60000);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();

      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
      final log = DeviceLog.dump();
      expect(
        log,
        contains('end detected type=stall origin=position-stall silenceMs=40'),
      );
      expect(
        log,
        contains('track completed source=watch-offline-stall type=stall'),
      );
      expect(log, isNot(contains('track_a')));
    });

    test('利用者シーク起因の停止はシーク完了を起算として記録する', () async {
      await saveDownloaded(fakeApi.trackA.copyWith(durationSeconds: 150));
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      var now = DateTime.utc(2026, 12, 20, 12);
      controller.clock = () => now;
      await controller.playQueue([pollutedA(), fakeApi.trackB]);
      await _flushMicrotasks();
      DeviceLog.clearForTest();

      await controller.seekToMs(60000);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      await _flushMicrotasks();
      expect(
        DeviceLog.dump(),
        contains('seek target=60000 clamped=60000 dur=150000'),
      );
      expect(DeviceLog.dump(), contains('userSeek=true'));

      now = now.add(const Duration(milliseconds: 1100));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _flushMicrotasks();

      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
      expect(
        DeviceLog.dump(),
        contains(
          'end detected type=stall origin=user-seek-complete '
          'silenceMs=1100',
        ),
      );
    });
  });

  group('iOS 終わり際停止の見張り', () {
    Future<void> waitTicks([int ms = 120]) async {
      await Future<void>.delayed(Duration(milliseconds: ms));
      await _flushMicrotasks();
    }

    test('再生中のまま終わり際で位置が止まると合図がなくても次の曲へ進む', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      final duration = container.read(playerControllerProvider).durationMs;
      expect(duration, greaterThan(1500));

      // 終わり際へシークすると duration - 500ms までに収まり、そのまま進まなければ次へ進む
      await controller.seekToMs(duration);
      expect(
        container.read(playerControllerProvider).positionMs,
        duration - 500,
      );

      await waitTicks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('補間位置が曲長を超過して進み続けても（duration 未確定時）次の曲へ進む', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      final duration = container.read(playerControllerProvider).durationMs;
      // just_audio の playbackEvent.duration == null で位置が曲長を超えて
      // 増え続けるケースを再現（stalled にならなくても超過で次曲へ進む）
      mockBackend.simulatePosition(duration + 1600);
      await _flushMicrotasks();

      await waitTicks(60);
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('メタデータ曲長より 2.5 秒手前で位置が止まっても次の曲へ進む', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      final duration = container.read(playerControllerProvider).durationMs;
      mockBackend.simulatePosition(duration - 2500);
      await _flushMicrotasks();

      await waitTicks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('再生開始後に終わり際で buffering (loading) へ移って止まっても次の曲へ進む', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      final duration = container.read(playerControllerProvider).durationMs;
      // iOS just_audio の enterBuffering("stalling") を再現:
      // 再生中 -> 終わり際 (-0:00) -> loading (buffering) で位置が止まる
      mockBackend.simulatePosition(duration - 300);
      mockBackend.simulateStateOnly(PlayerPlaybackStatus.loading);
      await _flushMicrotasks();

      await waitTicks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('一時停止中および一時停止中のシーク読込では終わり際でも進まない', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      final duration = container.read(playerControllerProvider).durationMs;
      await controller.togglePlayPause(); // paused
      await _flushMicrotasks();
      await controller.seekToMs(duration);
      mockBackend.simulateStateOnly(PlayerPlaybackStatus.loading);
      await _flushMicrotasks();

      await waitTicks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
    });

    test('曲の途中で位置が止まっても見張りで次へ進まない', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      await controller.seekToMs(60000);
      mockBackend.simulateStateOnly(PlayerPlaybackStatus.loading);
      await _flushMicrotasks();

      await waitTicks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
    });

    test('ダウンロード済み曲が曲長より手前で止まり続けたら次の曲へ進む', () async {
      // 実音声がコンテナ／メタデータの長さより短く終わり、終了の合図も
      // 来ない状態（シークバー途中で止まる）を再現する。
      await offlineStore.saveTrack(
        record: DownloadedTrackRecord(
          track: fakeApi.trackA,
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );

      // 曲長 180 秒の途中（60 秒）で位置が止まったままにする
      mockBackend.simulatePosition(60000);
      await _flushMicrotasks();

      await waitTicks(300);
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('オフライン再生では記録の曲長をキュー側メタデータより優先する', () async {
      await offlineStore.saveTrack(
        record: DownloadedTrackRecord(
          track: fakeApi.trackA,
          mimeType: 'audio/mp4',
          audioSizeBytes: 4,
          durationMs: 150500,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([0, 1, 2, 3]),
      );
      final controller = container.read(playerControllerProvider.notifier);
      // キュー側 trackA は 180 秒。記録の 150.5 秒が曲長になること。
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      // バックエンド報告は秒丸めのため 500ms 以内の誤差を許容する。
      // キュー側 180 秒ではなく記録側の長さになっていることが要点。
      expect(
        container.read(playerControllerProvider).durationMs,
        closeTo(150500, 500),
      );
    });

    test('完了イベントが来なくても completed 状態で次の曲へ進む', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();

      mockBackend.simulateStateOnly(PlayerPlaybackStatus.completed);
      await _flushMicrotasks();

      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('1曲リピートでは完了の状態とイベントが重なっても再開は1回だけ', () async {
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB]);
      await _flushMicrotasks();
      controller.cycleRepeatMode(); // all
      controller.cycleRepeatMode(); // one
      final playCallsBefore = mockBackend.playCallCount;

      // ネイティブと同じく completed 状態 → 完了イベントの順で届く
      mockBackend.simulateCompleted();
      await _flushMicrotasks();
      await waitTicks(60);

      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
      expect(mockBackend.currentPositionMs, 0);
      expect(mockBackend.playCallCount, playCallsBefore + 1);
    });

    test('完了イベントと見張りが重なっても二重に曲送りしない', () async {
      const trackC = YtmTrack(
        videoId: 'track_c',
        title: 'Track C',
        artist: 'Artist C',
        durationSeconds: 180,
      );
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playQueue([fakeApi.trackA, fakeApi.trackB, trackC]);
      await _flushMicrotasks();

      final duration = container.read(playerControllerProvider).durationMs;
      mockBackend.simulatePosition(duration - 200);
      mockBackend.simulateCompleted();
      await waitTicks();

      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_b',
      );
    });

    test('見張りによる終了後、末尾停止からの再生再開と 1 曲リピートが機能する', () async {
      await container.read(autoplayProvider.notifier).setEnabled(false);
      final controller = container.read(playerControllerProvider.notifier);
      controller.endWatchInterval = const Duration(milliseconds: 20);
      await controller.playTrack(
        fakeApi.trackA,
        queue: [fakeApi.trackA],
        fetchWatchNextContext: false,
      );
      await _flushMicrotasks();

      final duration = container.read(playerControllerProvider).durationMs;
      await controller.seekToMs(duration);
      await waitTicks();

      // 自動再生オフの末尾なので見張りにより一時停止される
      expect(container.read(playerControllerProvider).isPlaying, isFalse);

      // 再生ボタンで先頭 (0ms) から再生し直せる
      await controller.togglePlayPause();
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).positionMs, 0);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);

      // 1 曲リピート時は見張りで先頭へ戻って再生を続ける
      controller.cycleRepeatMode(); // all
      controller.cycleRepeatMode(); // one
      await controller.seekToMs(duration);
      await waitTicks();
      expect(
        container.read(playerControllerProvider).currentTrack?.videoId,
        'track_a',
      );
      expect(container.read(playerControllerProvider).positionMs, 0);
      expect(container.read(playerControllerProvider).isPlaying, isTrue);
    });
  });

  group('PlayerController like count (#155)', () {
    test('prefers exact numeric route over subtitle fallback and updates ±1 on toggle', () async {
      final api = _LikeCountFakeYtmApiClient(
        countsByVideoId: {'track_a': 1000, 'track_b': 0},
      );
      final mockBackend = MockAudioBackend();
      final container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(mockBackend),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(playerControllerProvider.notifier);
      // Track also has a coarse subtitle likeCount (12000), but exact 1000 wins.
      await controller.playTrack(
        const YtmTrack(
          videoId: 'track_a',
          title: 'Track A',
          artist: 'Artist A',
          album: 'Album A',
          likeCount: 12000,
        ),
        queue: const [
          YtmTrack(
            videoId: 'track_a',
            title: 'Track A',
            artist: 'Artist A',
            album: 'Album A',
            likeCount: 12000,
          ),
          YtmTrack(videoId: 'track_b', title: 'Track B', artist: 'Artist B'),
        ],
      );
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        1000,
      );

      // Toggle like on current track -> +1 immediately; unlike -> -1 immediately.
      final trackA = container.read(playerControllerProvider).currentTrack!;
      await controller.toggleLike(trackA);
      expect(container.read(playerControllerProvider).isCurrentLiked, isTrue);
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        1001,
      );

      // Toggling a different track in the queue does not affect currentTrackLikeCount.
      await controller.toggleLike(api.trackB);
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        1001,
      );

      await controller.toggleLike(trackA);
      expect(container.read(playerControllerProvider).isCurrentLiked, isFalse);
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        1000,
      );

      // Zero count: unliking an already-liked 0-count track clamps at 0;
      // liking an unliked 0-count track moves 0 -> 1, unliking moves 1 -> 0.
      await controller.playTrack(api.trackB, queue: [api.trackB]);
      await _flushMicrotasks();
      expect(container.read(playerControllerProvider).currentTrackLikeCount, 0);
      // trackB was liked while trackA was playing -> first toggle unlikes (clamped at 0).
      await controller.toggleLike(api.trackB);
      expect(container.read(playerControllerProvider).isCurrentLiked, isFalse);
      expect(container.read(playerControllerProvider).currentTrackLikeCount, 0);
      // Second toggle likes -> 0 -> 1, third toggle unlikes -> 1 -> 0.
      await controller.toggleLike(api.trackB);
      expect(container.read(playerControllerProvider).isCurrentLiked, isTrue);
      expect(container.read(playerControllerProvider).currentTrackLikeCount, 1);
      await controller.toggleLike(api.trackB);
      expect(container.read(playerControllerProvider).isCurrentLiked, isFalse);
      expect(container.read(playerControllerProvider).currentTrackLikeCount, 0);
    });

    test(
      'falls back to live subtitle likeCount when numeric route returns null',
      () async {
        final api = _LikeCountFakeYtmApiClient(
          countsByVideoId: {'track_a': null},
        );
        final mockBackend = MockAudioBackend();
        final container = ProviderContainer(
          overrides: [
            ytmInnerTubeClientProvider.overrideWithValue(api),
            audioBackendProvider.overrideWithValue(mockBackend),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final controller = container.read(playerControllerProvider.notifier);
        await controller.playTrack(
          const YtmTrack(
            videoId: 'track_a',
            title: 'With Both',
            artist: 'Artist A',
            album: 'Real Album',
            likeCount: 21000,
          ),
          queue: const [
            YtmTrack(
              videoId: 'track_a',
              title: 'With Both',
              artist: 'Artist A',
              album: 'Real Album',
              likeCount: 21000,
            ),
          ],
        );
        await _flushMicrotasks();
        expect(
          container.read(playerControllerProvider).currentTrack?.album,
          'Real Album',
        );
        expect(
          container.read(playerControllerProvider).currentTrackLikeCount,
          21000,
        );
      },
    );

    test('rapid skip clears old count immediately, ignores stale response, and cancel does not pollute next track', () async {
      final completerA = Completer<int?>();
      final completerB = Completer<int?>();
      final api = _LikeCountFakeYtmApiClient(
        completersByVideoId: {'track_a': completerA, 'track_b': completerB},
      );
      final mockBackend = MockAudioBackend();
      final container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(mockBackend),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(playerControllerProvider.notifier);
      // Start track A (fetch stays pending)
      final playA = controller.playTrack(
        api.trackA,
        queue: [api.trackA, api.trackB],
      );
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        isNull,
      );

      // Skip to track B before A finishes
      final playB = controller.playTrack(
        const YtmTrack(
          videoId: 'track_b',
          title: 'Track B',
          artist: 'Artist B',
          likeCount: 500,
        ),
        queue: const [
          YtmTrack(
            videoId: 'track_b',
            title: 'Track B',
            artist: 'Artist B',
            likeCount: 500,
          ),
        ],
      );
      await _flushMicrotasks();

      // Track A completes late with a cancel error AND/OR value — must not affect track B.
      completerA.completeError(
        DioException(
          requestOptions: RequestOptions(path: 'player'),
          type: DioExceptionType.cancel,
        ),
      );
      await playA;
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        isNull,
      );

      // Track B resolves to null -> falls back cleanly to B's subtitle count (500)
      // proving A's cancel did NOT set _likeCountFetchFailed on B.
      completerB.complete(null);
      await playB;
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        500,
      );

      // Toggling before fetch completes applies delta once the exact count arrives.
      final completerC = Completer<int?>();
      api.completersByVideoId['track_c'] = completerC;
      const trackC = YtmTrack(
        videoId: 'track_c',
        title: 'C',
        artist: 'Artist C',
      );
      final playC = controller.playTrack(trackC, queue: [trackC]);
      await _flushMicrotasks();
      // Previous track's count (500) was immediately cleared on switch.
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        isNull,
      );
      await controller.toggleLike(trackC);
      completerC.complete(100);
      await playC;
      await _flushMicrotasks();
      expect(
        container.read(playerControllerProvider).currentTrackLikeCount,
        101,
      );
    });

    test(
      'fetch failure and offline playback show no stale count and no error UI',
      () async {
        final api = _LikeCountFakeYtmApiClient(throwOnFetch: true);
        final mockBackend = MockAudioBackend();
        final offlineStore = InMemoryOfflineMediaStore();
        // Simulate track persisted before update with contaminated album; fromJson
        // sanitizes album and does not persist likeCount.
        final restored = YtmTrack.fromJson({
          'videoId': 'dl_1',
          'title': 'Offline Track',
          'artist': 'Artist Off',
          'album': '高評価 33万 件',
        });
        await offlineStore.saveTrack(
          record: DownloadedTrackRecord(
            track: restored,
            mimeType: 'audio/mp4',
            audioSizeBytes: 4,
            durationMs: 180000,
            downloadedAt: DateTime.utc(2026),
          ),
          audioBytes: Uint8List.fromList([0, 1, 2, 3]),
        );

        final container = ProviderContainer(
          overrides: [
            ytmInnerTubeClientProvider.overrideWithValue(api),
            audioBackendProvider.overrideWithValue(mockBackend),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
            offlineMediaStoreProvider.overrideWithValue(offlineStore),
          ],
        );
        addTearDown(container.dispose);

        final controller = container.read(playerControllerProvider.notifier);
        await controller.playTrack(restored, queue: [restored]);
        await _flushMicrotasks();

        final st = container.read(playerControllerProvider);
        expect(st.currentTrack?.album, isNull);
        expect(st.currentTrackLikeCount, isNull);
        expect(st.errorMessage, isNull);
      },
    );
  });
}

class _LikeCountFakeYtmApiClient extends _FakeYtmApiClient
    implements YtmTrackLikeCountApi {
  _LikeCountFakeYtmApiClient({
    this.countsByVideoId = const {},
    Map<String, Completer<int?>>? completersByVideoId,
    this.throwOnFetch = false,
  }) : completersByVideoId = completersByVideoId ?? {};

  final Map<String, int?> countsByVideoId;
  final Map<String, Completer<int?>> completersByVideoId;
  final bool throwOnFetch;

  @override
  Future<int?> fetchTrackLikeCount(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    if (throwOnFetch) {
      throw DioException(
        requestOptions: RequestOptions(path: 'player'),
        type: DioExceptionType.connectionError,
      );
    }
    final completer = completersByVideoId[videoId];
    if (completer != null) return completer.future;
    return countsByVideoId[videoId];
  }
}

class _SpyLyricsTranslationService extends LyricsTranslationService {
  _SpyLyricsTranslationService() : super(dio: Dio());

  final List<bool> recordedGenerateTranslationFlags = [];

  @override
  Future<LyricsDocument> enhanceDocument(
    LyricsDocument doc, {
    required TranslationTargetLanguage targetLanguage,
    bool generateTranslation = true,
    bool generateTransliteration = true,
    CancelToken? cancelToken,
  }) async {
    recordedGenerateTranslationFlags.add(generateTranslation);
    return doc;
  }
}

class _BilingualLyricsProvider implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.unison;

  @override
  String get displayName => 'Unison';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      syncLevel: LyricsSyncLevel.line,
      source: LyricsProviderType.unison,
      sourceLanguage: 'en',
      lines: const [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 5000,
          spans: [],
          text: 'Hello',
          translation: 'Hello',
          translationsByLang: {'ja': 'こんにちは', 'ko': '안녕하세요'},
        ),
      ],
    );
  }
}

class _HlsWithFallbackYtmApiClient extends _FakeYtmApiClient {
  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/index.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 131072,
      durationSeconds: 180,
      durationMs: 180000,
      hlsUrl: 'https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/index.m3u8',
      fallbackUrl:
          'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140',
      expiresAt: DateTime.now().add(const Duration(hours: 6)),
      isHls: true,
      headers: const {'User-Agent': YtmInnerTubeClient.visionOsUserAgent},
    );
  }
}

class _HomeDurationFakeYtmApiClient extends _FakeYtmApiClient {
  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://rr1.googlevideo.com/videoplayback?v=$videoId',
      mimeType: 'audio/mp4',
      bitrate: 131072,
      durationSeconds: 239,
      durationMs: 239373,
      expiresAt: DateTime.now().add(const Duration(hours: 6)),
    );
  }
}
