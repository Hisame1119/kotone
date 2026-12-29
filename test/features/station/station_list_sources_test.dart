import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/data/settings_backup_service.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_hidden_store.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_history_store.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_identity.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_hidden_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

YtmTrack _station(String id, {String? title, String artist = 'Channel'}) =>
    YtmTrack(
      videoId: id,
      title: title ?? 'Title $id',
      artist: artist,
      liveKind: YtmLiveKind.station,
    );

YtmShelf _shelf(List<YtmTrack> items) => YtmShelf(title: '一緒に聴く', items: items);

class _Api
    implements
        YtmApiClient,
        YtmSignedOutSearchApi,
        YtmLiveStreamApi,
        YtmVideoStreamApi {
  List<YtmShelf> home = const [];
  bool homeFails = false;
  bool searchFails = false;
  int searchCalls = 0;
  final List<String> history = [];
  Completer<void>? homeGate;

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async {
    await homeGate?.future;
    if (homeFails) throw Exception('offline');
    return home;
  }

  @override
  Future<List<YtmTrack>> searchSignedOut(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async {
    searchCalls++;
    if (searchFails) throw Exception('offline');
    return [_station('found')];
  }

  YtmStreamInfo _stream(String videoId, {required bool video}) => YtmStreamInfo(
    videoId: videoId,
    url: 'https://live.invalid/$videoId.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 0,
    isHls: true,
    isLive: true,
    hasVideo: video,
  );

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => _stream(videoId, video: false);

  @override
  Future<YtmStreamInfo?> resolveLiveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => _stream(videoId, video: true);

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    history.add(videoId);
    return null;
  }

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Auth extends AuthController {
  @override
  YtmAuthState build() => _account('a');

  static YtmAuthState _account(String id, {bool isLoading = false}) =>
      YtmAuthState(
        credentials: YtmAuthCredentials(
          rawCookie: 'SAPISID=$id; SID=$id',
          sapisid: id,
          savedAt: DateTime.utc(2026, 12, 29),
        ),
        isLoading: isLoading,
      );

  void use(String id) => state = _account(id);

  void load() => state = _account('a', isLoading: true);
}

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 20));

List<String> _ids(Iterable<YtmTrack> tracks) => [
  for (final t in tracks) t.videoId,
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DeviceLog.clearForTest();
  });

  group('same station', () {
    final old = _station('old', title: 'Radio', artist: 'Band');
    final renewed = _station('new', title: ' RADIO ', artist: 'band');

    test('a new broadcast ID is the same, another title is not', () {
      expect(isSameStation(old, renewed), isTrue);
      expect(isSameStation(old, _station('x', artist: 'Band')), isFalse);
      expect(
        isSameStation(old, _station('x', title: 'Radio', artist: 'Other')),
        isFalse,
      );
      for (final (title, artist) in [('', 'Band'), ('Radio', ' ')]) {
        expect(
          isSameStation(
            _station('a', title: title, artist: artist),
            _station('b', title: title, artist: artist),
          ),
          isFalse,
        );
      }
    });

    test('the one on the air stays, at the first place', () {
      final other = _station('other');
      expect(_ids(mergeStations([old, other, renewed])), ['old', 'other']);
      expect(_ids(mergeStations([old, other, renewed], offAir: {'old'})), [
        'new',
        'other',
      ]);
      expect(_ids(mergeStations([old, renewed], offAir: {'old', 'new'})), []);
      expect(
        _ids(
          mergeStations(
            [renewed, old],
            offAir: {'old', 'new'},
            pinnedIds: {'old'},
          ),
        ),
        ['old'],
      );
    });
  });

  group('sources', () {
    late _Api api;
    late ProviderContainer container;

    ProviderContainer start() {
      final c = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(_Auth.new),
          ytmQuickAccessPinsProvider.overrideWith(_NoPins.new),
        ],
      );
      c.listen(stationCatalogProvider, (_, _) {});
      return c;
    }

    setUp(() => api = _Api());
    tearDown(() => container.dispose());

    Future<void> ensure({bool force = false}) => container
        .read(stationSearchDiscoveryProvider.notifier)
        .ensureNeeded(force: force);
    List<String> listed() => _ids(container.read(stationCatalogProvider));

    test('a shelf keeps the search away', () async {
      api.home = [
        _shelf([_station('s1')]),
        YtmShelf(title: 'Listen again', items: [_station('elsewhere')]),
      ];
      container = start();
      await ensure();
      await _flush();
      expect(api.searchCalls, 0);
      expect(listed(), ['s1']);
    });

    test(
      'a pinned station keeps the search away, off the air or not',
      () async {
        api.home = [
          YtmShelf(
            title: 'Listen again',
            items: [_station('p1').copyWith(isPinned: true)],
          ),
        ];
        container = start();
        await ensure();
        await _flush();
        expect(api.searchCalls, 0);
        expect(listed(), ['p1']);
      },
    );

    test('without a shelf the search fills the list until one comes', () async {
      container = start();
      await ensure();
      await _flush();
      expect(listed(), ['found']);
      api.home = [
        _shelf([_station('s1')]),
      ];
      await ensure(force: true);
      await _flush();
      expect(listed(), ['s1']);
    });

    test('a failing home page still leads to the search', () async {
      api.homeFails = true;
      container = start();
      await ensure();
      await _flush();
      expect(listed(), ['found']);
    });

    test('a failure of the account before is no answer for the next', () async {
      api.homeFails = true;
      container = start();
      await _flush();
      api
        ..homeFails = false
        ..homeGate = Completer<void>()
        ..home = [
          _shelf([_station('s1')]),
        ];
      (container.read(authControllerProvider.notifier) as _Auth).use('b');
      final ensured = ensure();
      await _flush();
      expect(api.searchCalls, 0);
      api.homeGate!.complete();
      await ensured;
      await _flush();
      expect(api.searchCalls, 0);
      expect(listed(), ['s1']);
    });

    test('an own failure before the first visit is an answer', () async {
      api.homeFails = true;
      container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(_Auth.new),
          ytmQuickAccessPinsProvider.overrideWith(_NoPins.new),
        ],
      );
      // The home page fails and is retried before the station page opens.
      container.listen(ytmHomeShelvesProvider, (_, _) {});
      await _flush();
      expect(container.read(ytmHomeShelvesProvider).retrying, isTrue);
      api.homeGate = Completer<void>();
      container.listen(stationCatalogProvider, (_, _) {});
      await ensure().timeout(const Duration(milliseconds: 150));
      await _flush();
      expect(listed(), ['found']);
      api.homeGate!.complete();
    });

    test('a forced request does not wait for the slow home page', () async {
      final slow = api.homeGate = Completer<void>();
      container = start();
      unawaited(ensure());
      await _flush();
      api
        ..homeGate = null
        ..home = [
          _shelf([_station('s1')]),
        ];
      await ensure(force: true).timeout(const Duration(seconds: 2));
      expect(listed(), ['s1']);
      slow.complete();
    });

    test('a failed search is tried again on the next visit', () async {
      api.searchFails = true;
      container = start();
      await ensure();
      expect(listed(), isEmpty);
      api.searchFails = false;
      await ensure();
      await _flush();
      expect(api.searchCalls, 2);
      expect(listed(), ['found']);
    });

    test('waits for the account', () async {
      container = start();
      final auth = container.read(authControllerProvider.notifier) as _Auth;
      auth.load();
      await _flush();
      final ensured = ensure();
      await _flush();
      expect(api.searchCalls, 0);
      auth.use('b');
      await ensured;
      await _flush();
      expect(listed(), ['found']);
    });

    test('hiding every station does not bring in the search', () async {
      api.home = [
        _shelf([_station('s1')]),
      ];
      container = start();
      await _flush();
      await container.read(stationHiddenProvider.notifier).hide(_station('s1'));
      await ensure();
      await _flush();
      expect(api.searchCalls, 0);
      expect(listed(), isEmpty);
      expect(container.read(stationAllHiddenProvider), isTrue);
    });

    test('hidden stations stay hidden with a new ID and after a restart, '
        'pinned or not', () async {
      api.home = [
        _shelf([
          _station('s1', title: 'Radio').copyWith(isPinned: true),
          _station('s2'),
        ]),
      ];
      container = start();
      final hidden = container.read(stationHiddenProvider.notifier);
      // Before the stored ones are loaded.
      await hidden.hide(_station('s0', title: 'Radio'));
      await _flush();
      expect(listed(), ['s2']);
      container.dispose();
      container = start();
      await _flush();
      expect(listed(), ['s2']);
      await container
          .read(stationHiddenProvider.notifier)
          .unhide(_station('s1', title: 'Radio'));
      expect(listed(), ['s1', 's2']);
      expect(
        SettingsBackupService.allowedKeys,
        isNot(contains(StationHiddenStore.storageKey)),
      );
    });

    test('the log has counts only', () async {
      api.home = [
        _shelf([
          _station('id_a', title: 'Secret'),
          _station('id_b', title: 'Secret'),
          _station('id_c'),
        ]),
      ];
      container = start();
      await _flush();
      await container
          .read(stationHiddenProvider.notifier)
          .hide(_station('id_c'));
      container.read(stationCatalogProvider);
      final log = DeviceLog.dump();
      expect(log, contains('listed total=1 '));
      expect(log, contains('hidden=1'));
      expect(log, contains('searchNeeded=false'));
      expect(log, isNot(contains('Secret')));
      expect(log, isNot(contains('id_')));
    });
  });

  test('the old station history is deleted unread', () async {
    SharedPreferences.setMockInitialValues({
      'station_history_v1': [jsonEncode(_station('old').toJson())],
    });
    expect(await const StationHistoryStore().load(), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('station_history_v1'), isFalse);
  });

  group('playback', () {
    final a = _station('a');
    final b = _station('b');
    final c = _station('c');
    late _Api api;
    late MockAudioBackend audio;
    late MockVideoBackend video;
    late ProviderContainer container;
    late List<YtmTrack> all;

    StationController controller() =>
        container.read(stationControllerProvider.notifier);
    StationState station() => container.read(stationControllerProvider);
    List<String> opened() => _ids(container.read(stationHistoryProvider));
    List<String> recent() =>
        _ids(container.read(playerControllerProvider).recentTracks);

    void run(void Function(FakeAsync async) body) => fakeAsync((async) {
      SharedPreferences.setMockInitialValues({});
      api = _Api();
      audio = MockAudioBackend();
      video = MockVideoBackend();
      all = [a, b, c];
      container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(_Auth.new),
          audioBackendProvider.overrideWithValue(audio),
          videoBackendProvider.overrideWithValue(video),
          stationUnfilteredCatalogProvider.overrideWith((ref) => all),
          stationPinnedProvider.overrideWith((ref) => const []),
        ],
      );
      container.read(stationControllerProvider);
      async.elapse(const Duration(milliseconds: 50));
      try {
        body(async);
      } finally {
        container.dispose();
        async.flushMicrotasks();
      }
    });

    void go(FakeAsync async, Future<void> Function() action, {int ms = 50}) {
      action();
      async.elapse(Duration(milliseconds: ms));
    }

    test('a station opened by name is recorded at once', () {
      run((async) {
        go(async, () => controller().openAndPlay(b));
        expect(station().status, StationPlaybackStatus.playing);
        expect(opened(), ['b']);
        expect(recent(), ['b']);
        expect(api.history, ['b']);
        async.elapse(const Duration(minutes: 1));
        expect(api.history, ['b']);
      });
    });

    test('a station reached otherwise needs 30 seconds and is never listed '
        'as opened', () {
      for (final reach in <Future<void> Function()>[
        () => controller().ensurePlayingCurrent(),
        () => controller().togglePlayPause(),
        () => controller().skip(1),
      ]) {
        run((async) {
          go(async, reach);
          expect(station().status, StationPlaybackStatus.playing);
          async.elapse(const Duration(seconds: 28));
          expect([recent(), api.history], [isEmpty, isEmpty]);
          async.elapse(const Duration(seconds: 3));
          expect(recent(), hasLength(1));
          expect(api.history, hasLength(1));
          async.elapse(const Duration(minutes: 2));
          expect(api.history, hasLength(1));
          expect(opened(), isEmpty);
        });
      }
    });

    test('leaving or closing earlier records nothing', () {
      run((async) {
        go(async, () => controller().skip(1));
        async.elapse(const Duration(seconds: 20));
        go(async, () => controller().skip(1));
        async.elapse(const Duration(seconds: 20));
        go(async, () => controller().close());
        async.elapse(const Duration(minutes: 1));
        expect([recent(), api.history], [isEmpty, isEmpty]);
      });
    });

    test('pauses, buffering and a video in the background do not count', () {
      run((async) {
        go(async, () => controller().skip(1));
        expect(station().isUsingVideoBackend, isTrue);
        async.elapse(const Duration(seconds: 10));
        go(async, () => controller().togglePlayPause());
        async.elapse(const Duration(minutes: 1));
        go(async, () => controller().togglePlayPause());
        video.simulateStateOnly(PlayerPlaybackStatus.loading);
        async.elapse(const Duration(minutes: 1));
        video.simulateStateOnly(PlayerPlaybackStatus.playing);
        controller().setAppForeground(false);
        async.elapse(const Duration(minutes: 1));
        expect(api.history, isEmpty);
        controller().setAppForeground(true);
        async.elapse(const Duration(seconds: 21));
        expect(api.history, hasLength(1));
      });
    });

    test('a recovery goes on counting and records once', () {
      run((async) {
        go(async, () => controller().skip(1));
        async.elapse(const Duration(seconds: 20));
        video.simulateStateOnly(PlayerPlaybackStatus.error);
        async.elapse(const Duration(seconds: 12));
        expect(station().status, StationPlaybackStatus.playing);
        expect(api.history, hasLength(1));
        video.simulateStateOnly(PlayerPlaybackStatus.error);
        async.elapse(const Duration(minutes: 1));
        expect(api.history, hasLength(1));
      });
    });

    test('opening the playing station by name records it, each part once', () {
      run((async) {
        go(async, () => controller().skip(1));
        final playing = station().current!;
        go(async, () => controller().openAndPlay(playing));
        expect(opened(), [playing.videoId]);
        expect(api.history, [playing.videoId]);

        go(async, () => controller().skip(1));
        async.elapse(const Duration(seconds: 31));
        expect(api.history, hasLength(2));
        final next = station().current!;
        go(async, () => controller().openAndPlay(next));
        expect(opened().first, next.videoId);
        expect(api.history, hasLength(2));
      });
    });

    test('another account does not get the visit in its history', () {
      run((async) {
        go(async, () => controller().skip(1));
        async.elapse(const Duration(seconds: 10));
        (container.read(authControllerProvider.notifier) as _Auth).use('b');
        async.elapse(const Duration(seconds: 30));
        expect(recent(), hasLength(1));
        expect(api.history, isEmpty);
      });
    });

    test('the shown station stays when the list changes', () {
      run((async) {
        go(async, () => controller().openAndPlay(b));
        all = [c, a];
        container.invalidate(stationUnfilteredCatalogProvider);
        async.elapse(const Duration(milliseconds: 50));
        expect(station().current?.videoId, 'b');
        expect(station().loadedVideoId, 'b');
        expect(station().status, StationPlaybackStatus.playing);
      });
    });

    test('opening a new broadcast replaces the listed old one', () {
      run((async) {
        final renewed = _station('b2', title: b.title);
        go(async, () => controller().openAndPlay(renewed));
        expect(_ids(station().items), ['b2', 'a', 'c']);
        expect(station().loadedVideoId, 'b2');
      });
    });

    test('hiding while paused moves on without playing', () {
      run((async) {
        go(async, () => controller().skip(1));
        go(async, () => controller().togglePlayPause());
        expect(station().status, StationPlaybackStatus.paused);
        go(async, () => controller().hideStation(b));
        expect(_ids(station().items), ['a', 'c']);
        expect(station().current?.videoId, 'c');
        expect(station().isActive, isFalse);
        // Swiping goes on as before.
        controller().onPageChanged(0);
        async.elapse(const Duration(seconds: 1));
        expect(station().loadedVideoId, 'a');
      });
    });

    test('hiding the playing station plays the next one', () {
      run((async) {
        go(async, () => controller().skip(1));
        go(async, () => controller().hideStation(b));
        expect(_ids(station().items), ['a', 'c']);
        expect(station().loadedVideoId, 'c');
        expect(station().status, StationPlaybackStatus.playing);
      });
    });

    test('hiding does not take playback back after closing or pausing', () {
      for (final (stop, active) in [
        (() => controller().close(), false),
        (() => controller().toggleLoadedPlayPause(), true),
      ]) {
        run((async) {
          go(async, () => controller().skip(1));
          controller().hideStation(b);
          stop();
          async.elapse(const Duration(milliseconds: 50));
          expect(station().isPlaying, isFalse);
          expect(station().isActive, active);
          expect(video.setSourceCallCount, 1);
        });
      }
    });

    test('a listed new broadcast replaces an opened old one', () {
      run((async) {
        final old = _station('b0', title: b.title);
        go(async, () => controller().openAndPlay(old));
        expect(station().temporary?.videoId, 'b0');
        go(async, () => controller().openAndPlay(b));
        expect(station().loadedVideoId, 'b');
        expect(_ids(station().items), ['a', 'b', 'c']);
      });
    });

    test('a hidden station opened by name plays, goes when left and is not '
        'listed as opened', () {
      run((async) {
        go(async, () => container.read(stationHiddenProvider.notifier).hide(b));
        go(async, () => controller().openAndPlay(b));
        expect(station().loadedVideoId, 'b');
        expect(station().status, StationPlaybackStatus.playing);
        expect(api.history, ['b']);
        expect(opened(), isEmpty);
        go(async, () => controller().skip(1));
        expect(_ids(station().items), ['a', 'c']);
        expect(station().temporary, isNull);
      });
    });
  });
}

class _NoPins extends YtmQuickAccessPinsNotifier {
  @override
  Future<List<YtmTrack>> build() async => const [];
}
