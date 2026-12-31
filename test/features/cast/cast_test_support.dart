import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/cast/data/airplay_display_bridge.dart';
import 'package:ytm_lyrics_ios/features/cast/data/cast_link.dart';
import 'package:ytm_lyrics_ios/features/cast/data/routing_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/cast/domain/cast_models.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/airplay_controller.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_controller.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

const tvA = CastDevice(id: 'tv-a', name: 'Living Room');
const tvB = CastDevice(id: 'tv-b', name: 'Bedroom');

YtmTrack song(String id, {bool explicit = false}) => YtmTrack(
  videoId: id,
  title: 'Title $id',
  artist: 'Artist',
  durationSeconds: 180,
  isExplicit: explicit,
);

const station = YtmTrack(
  videoId: 'station_1',
  title: 'Station',
  artist: 'Channel',
  liveKind: YtmLiveKind.station,
);

/// Behaves like `cast_receiver/session.js`, without lyrics drawing.
class FakeTv implements CastLink {
  final _devices = StreamController<List<CastDevice>>.broadcast();
  final _states = StreamController<CastLinkState>.broadcast();
  final _messages = StreamController<Map<String, Object?>>.broadcast();

  bool canCast = true;
  bool answers = true;
  final List<Map<String, Object?>> received = [];
  final List<CastDevice> connected = [];
  final List<bool> disconnects = [];

  Map<String, Object?>? item;
  List<Map<String, Object?>> upcoming = [];
  bool loop = false;
  int repeats = 0;
  String status = 'idle';
  int position = 0;

  @override
  CastLinkState state = CastLinkState.disconnected;

  @override
  Stream<List<CastDevice>> get devices => _devices.stream;
  @override
  Stream<CastLinkState> get stateChanges => _states.stream;
  @override
  Stream<Map<String, Object?>> get messages => _messages.stream;

  void setLink(CastLinkState next) {
    state = next;
    _states.add(next);
  }

  void find(List<CastDevice> found) => _devices.add(found);

  Iterable<Map<String, Object?>> sent(String type) =>
      received.where((m) => m['type'] == type);

  String? get videoId => videoIdOf(item);

  static String? videoIdOf(Map<String, Object?>? item) => item == null
      ? null
      : Uri.parse(item['url']! as String).queryParameters['id'];

  List<String?> get upcomingIds => [for (final i in upcoming) videoIdOf(i)];

  /// Lyrics as assembled from the chunks, by video id of the item.
  Map<String, Object?>? lyricsOf(String key) {
    final chunks = sent('lyrics').where((m) => m['key'] == key).toList();
    if (chunks.isEmpty) return null;
    final rev = chunks.last['rev'];
    final parts = chunks.where((m) => m['rev'] == rev).toList();
    expect(parts.length, parts.first['n']);
    return jsonDecode(parts.map((m) => m['data']).join())
        as Map<String, Object?>;
  }

  void report([Map<String, Object?> extra = const {}]) {
    if (state != CastLinkState.connected || !answers) return;
    _messages.add({
      'v': 1,
      'type': 'state',
      'key': item?['key'],
      'status': status,
      'pos': position,
      'dur': item?['dur'] ?? 0,
      ...extra,
    });
  }

  /// The song ends on the TV, as it does while the phone is locked.
  void finishSong() {
    if (loop) {
      final base = castBaseKey(item!['key']! as String);
      item = {...item!, 'key': '$base#${++repeats}'};
    } else if (upcoming.isEmpty) {
      position = 180000;
      status = 'ended';
      return report();
    } else {
      item = upcoming.removeAt(0);
    }
    position = 0;
    status = 'loading';
    report();
    status = 'playing';
    report();
  }

  void playTo(int ms) {
    position = ms;
    report();
  }

  @override
  Future<bool> initialize() async => canCast;
  @override
  Future<void> startDiscovery() async {}
  @override
  Future<void> stopDiscovery() async {}

  @override
  Future<bool> connect(CastDevice device) async {
    connected.add(device);
    setLink(CastLinkState.connecting);
    setLink(CastLinkState.connected);
    return true;
  }

  @override
  Future<void> disconnect({bool closeReceiver = true}) async {
    disconnects.add(closeReceiver);
    if (state != CastLinkState.disconnected) {
      setLink(CastLinkState.disconnected);
    }
  }

  @override
  Future<bool> send(Map<String, Object?> message) async {
    if (state != CastLinkState.connected) return false;
    // Goes through JSON like the real channel.
    final m = jsonDecode(jsonEncode(message)) as Map<String, Object?>;
    received.add(m);
    switch (m['type']) {
      case 'load':
        item = m['item']! as Map<String, Object?>;
        upcoming = [];
        loop = false;
        position = m['pos']! as int;
        status = 'loading';
        report();
      case 'upcoming':
        upcoming = [
          for (final i in m['items']! as List) i as Map<String, Object?>,
        ];
        loop = m['loop'] == true;
      case 'play' when item != null && status != 'ended':
        status = 'playing';
        report();
      case 'pause' when item != null && status != 'ended':
        status = 'paused';
        report();
      case 'seek':
        position = m['pos']! as int;
        if (status == 'ended') status = 'paused';
        report();
      case 'stop':
        item = null;
        upcoming = [];
        status = 'idle';
        report();
      case 'hello':
        report();
    }
    return true;
  }

  @override
  void dispose() {}
}

class FakeApi implements YtmApiClient, YtmLiveStreamApi {
  final List<String> resolved = [];
  final List<String> history = [];
  final List<(String, double, double)> watched = [];
  final Set<String> broken = {};
  Duration life = const Duration(hours: 6);
  List<YtmTrack> watchNext = const [];

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    resolved.add(videoId);
    if (broken.contains(videoId)) return null;
    return YtmStreamInfo(
      videoId: videoId,
      url:
          'https://r1.googlevideo.com/videoplayback'
          '?id=$videoId&mime=audio%2Fmp4',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      durationSeconds: 180,
      expiresAt: DateTime.now().add(life),
    );
  }

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://live.invalid/$videoId.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 0,
    isHls: true,
    isLive: true,
  );

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => YtmWatchNextResult(queue: playlistId == null ? [] : watchNext);

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    history.add(videoId);
    return YtmPlaybackHistorySession(
      cpn: videoId,
      credentials: YtmAuthCredentials(
        rawCookie: '',
        sapisid: '',
        savedAt: DateTime(2026),
      ),
    );
  }

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async {
    watched.add((session.cpn, startSeconds, endSeconds));
    return true;
  }

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class FakeLyrics implements LyricsProvider {
  @override
  LyricsProviderType get type => LyricsProviderType.lrclib;

  @override
  String get displayName => 'Fake';

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async => LyricsDocument(
    videoId: query.videoId,
    title: query.title,
    artist: query.artist,
    syncLevel: LyricsSyncLevel.line,
    source: LyricsProviderType.lrclib,
    defaultOffsetMs: 700,
    lines: [
      LyricsLine(
        index: 0,
        spans: const [],
        startMs: 1000,
        endMs: 2000,
        text: 'line of ${query.videoId}',
      ),
    ],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Everything a cast test needs. Time moves only through [wait].
class CastBench {
  CastBench(
    this.tester, {
    bool? airPlaySupported,
    AirPlayDisplayBridge? airPlayBridge,
  }) {
    container = ProviderContainer(
      overrides: [
        tvCastEnabledProvider.overrideWithValue(true),
        castLinkProvider.overrideWithValue(tv),
        audioBackendProvider.overrideWith((ref) {
          final backend = RoutingAudioBackend(
            phone,
            ref.watch(castAudioBackendProvider)!,
          );
          ref.onDispose(() => unawaited(backend.dispose()));
          return backend;
        }),
        onlineCheckerProvider.overrideWithValue(() async => true),
        ytmInnerTubeClientProvider.overrideWithValue(api),
        ytmLiveStreamApiProvider.overrideWithValue(api),
        offlineMediaStoreProvider.overrideWithValue(store),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: [FakeLyrics()]),
        ),
        stationCatalogProvider.overrideWith((ref) => const [station]),
        if (airPlaySupported != null)
          airPlaySupportedProvider.overrideWithValue(airPlaySupported),
        if (airPlayBridge != null)
          airPlayDisplayBridgeProvider.overrideWithValue(airPlayBridge),
      ],
    );
  }

  final WidgetTester tester;
  final tv = FakeTv();
  final api = FakeApi();
  final phone = MockAudioBackend();
  final store = InMemoryOfflineMediaStore();
  late final ProviderContainer container;

  PlayerController get player =>
      container.read(playerControllerProvider.notifier);
  PlayerQueueState get state => container.read(playerControllerProvider);
  CastController get cast => container.read(castControllerProvider.notifier);
  CastState get castState => container.read(castControllerProvider);
  PlaybackTarget get target => container.read(playbackTargetProvider);

  Future<void> wait([Duration time = const Duration(milliseconds: 600)]) async {
    const step = Duration(milliseconds: 50);
    for (var t = Duration.zero; t < time; t += step) {
      await tester.pump(step);
    }
  }

  Future<void> connect([CastDevice device = tvA]) async {
    await cast.startSearch();
    unawaited(cast.connect(device));
    await wait();
  }

  Future<void> playAndConnect(List<YtmTrack> queue, {int index = 0}) async {
    unawaited(player.playQueue(queue, initialIndex: index));
    await wait();
    await connect();
    expect(target, PlaybackTarget.cast);
  }
}

/// Runs [body] and releases its timers before the framework looks for them.
void castTest(String name, Future<void> Function(CastBench b) body) {
  testWidgets(name, (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bench = CastBench(tester);
    try {
      await body(bench);
    } finally {
      bench.container.dispose();
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
