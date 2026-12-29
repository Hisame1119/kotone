import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/auth/data/auth_credential_store.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_availability_provider.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_shelf_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feed_cache_store.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_availability_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

YtmTrack _station(String id) => YtmTrack(
  videoId: id,
  title: id,
  artist: 'Channel',
  liveKind: YtmLiveKind.station,
);

const _song = YtmTrack(videoId: 'song', title: 'Song', artist: 'Artist');

YtmShelf _shelf(Iterable<String> ids) =>
    YtmShelf(title: '一緒に聴く', items: [for (final id in ids) _station(id)]);

const _noStations = YtmShelf(title: 'Songs', items: [_song]);

class _Api implements YtmApiClient, YtmLiveAvailabilityApi {
  List<YtmShelf> home = const [_noStations];
  int homeCalls = 0;
  Completer<void>? gate;
  final Set<String> offAir = {};

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async {
    homeCalls++;
    final answer = home;
    await gate?.future;
    return answer;
  }

  @override
  Future<YtmLiveAvailability> checkLiveAvailability(
    String videoId, {
    CancelToken? cancelToken,
  }) async => offAir.contains(videoId)
      ? YtmLiveAvailability.offAir
      : YtmLiveAvailability.onAir;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _SlowClearStore extends YtmFeedCacheStore {
  Future<void> Function()? afterClear;
  Completer<void>? loadGate;
  int trackSaves = 0;

  @override
  Future<void> clearScope(String scope) async {
    await super.clearScope(scope);
    final run = afterClear;
    afterClear = null;
    await run?.call();
  }

  @override
  Future<List<YtmTrack>?> loadTracks(
    String scope,
    String feedKey, {
    Duration maxAge = const Duration(days: 7),
  }) async {
    if (feedKey == 'stations_v2') await loadGate?.future;
    return super.loadTracks(scope, feedKey, maxAge: maxAge);
  }

  @override
  Future<void> saveTracks(String scope, String feedKey, List<YtmTrack> tracks) {
    if (feedKey == 'stations_v2') trackSaves++;
    return super.saveTracks(scope, feedKey, tracks);
  }
}

class _AuthStore implements AuthCredentialStore {
  @override
  Future<YtmAuthCredentials?> load() async => _Auth.account('a').credentials;

  @override
  Future<void> save(YtmAuthCredentials credentials) async {}

  @override
  Future<void> clear() async {}
}

class _Auth extends AuthController {
  static YtmAuthState account(String? id) => YtmAuthState(
    credentials: id == null
        ? null
        : YtmAuthCredentials(
            rawCookie: 'SAPISID=$id; SID=$id',
            sapisid: id,
            savedAt: DateTime.utc(2026, 12, 29),
          ),
    isLoading: false,
  );

  void use(String? id) => state = account(id);

  /// Another account behind the same scope, as on the web.
  void switchServerAccount() =>
      state = state.copyWith(feedRevision: state.feedRevision + 1);
}

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late _Api api;
  late ProviderContainer container;

  ProviderContainer start({YtmFeedCacheStore? store, bool listen = true}) {
    final c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        ytmInnerTubeClientProvider.overrideWithValue(api),
        authControllerProvider.overrideWith(_Auth.new),
        authCredentialStoreProvider.overrideWithValue(_AuthStore()),
        if (store != null) ytmFeedCacheStoreProvider.overrideWithValue(store),
      ],
    );
    if (listen) c.listen(stationShelfProvider, (_, _) {});
    return c;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _Api();
  });
  tearDown(() => container.dispose());

  List<String> known() => [
    for (final t in container.read(stationShelfProvider)) t.videoId,
  ];
  StationShelfNotifier shelf() => container.read(stationShelfProvider.notifier);
  _Auth auth() => container.read(authControllerProvider.notifier) as _Auth;

  test('stations stay known when the shelf is missing later', () async {
    api.home = [
      _noStations,
      _shelf(['s1', 's2']),
    ];
    container = start();
    // The very first start can take longer than one flush on a busy machine.
    for (var i = 0; i < 100 && known().isEmpty; i++) {
      await _flush();
    }
    expect(known(), ['s1', 's2']);

    api.home = const [_noStations];
    await container.read(ytmHomeShelvesProvider.notifier).refresh();
    await _flush();
    expect(known(), ['s1', 's2']);
    container.read(stationCatalogProvider);
    await _flush();
    expect(container.read(stationCatalogProvider).map((t) => t.videoId), [
      's1',
      's2',
    ]);

    api.home = [
      _shelf(['s3', 's2']),
    ];
    await container.read(ytmHomeShelvesProvider.notifier).refresh();
    await _flush();
    expect(known(), ['s3', 's2', 's1']);

    // And after a restart.
    container.dispose();
    api.home = const [_noStations];
    container = start();
    await _flush();
    expect(known(), ['s3', 's2', 's1']);
  });

  test('accounts are kept apart, also while switching', () async {
    api.home = [
      _shelf(['of_a']),
    ];
    container = start();
    await _flush();
    expect(known(), ['of_a']);

    api
      ..home = [
        _shelf(['of_b']),
      ]
      ..gate = Completer<void>();
    auth().use('b');
    await _flush();
    expect(known(), isEmpty);
    api.gate!.complete();
    await _flush();
    expect(known(), ['of_b']);

    api
      ..gate = null
      ..home = const [_noStations];
    auth().use('a');
    await _flush();
    expect(known(), ['of_a']);
  });

  test('a late answer never reaches the next account', () async {
    container = start();
    await _flush();
    api
      ..home = [
        _shelf(['of_a']),
      ]
      ..gate = Completer<void>();
    final late = shelf().ensureFetched();
    await _flush();
    final gate = api.gate!;
    api
      ..gate = null
      ..home = const [_noStations];
    auth().use('b');
    await _flush();
    gate.complete();
    await late;
    await _flush();
    expect(known(), isEmpty);
    auth().use('a');
    await _flush();
    expect(known(), isEmpty);
  });

  test('asks for the shelf once in 30 minutes, home stays as it is', () async {
    container = start();
    await _flush();
    var now = DateTime(2026, 12, 29);
    shelf().clock = () => now;
    final calls = api.homeCalls;
    api.home = const [_noStations];
    await shelf().ensureFetched();
    await shelf().ensureFetched();
    expect(api.homeCalls, calls + 1);

    now = now.add(const Duration(minutes: 31));
    api.home = [
      _shelf(['s1']),
    ];
    await shelf().ensureFetched();
    expect(api.homeCalls, calls + 2);
    expect(known(), ['s1']);
    expect(container.read(ytmHomeShelvesProvider).value, [_noStations]);
  });

  test('only the "Listen together" shelf counts (#295)', () async {
    api.home = [
      YtmShelf(title: 'Listen again', items: [_station('other')]),
    ];
    container = start();
    await _flush();
    expect(known(), isEmpty);
    expect(container.read(stationCatalogProvider), isEmpty);
    api.home = [
      _shelf(['s1']),
    ];
    await shelf().ensureFetched();
    expect(known(), ['s1']);
  });

  test('stations stored from every shelf are deleted unread (#295)', () async {
    final store = YtmFeedCacheStore();
    container = start(store: store);
    await _flush();
    final scope = container.read(authControllerProvider).feedCacheScope;
    container.dispose();
    await store.saveTracks(scope, 'stations', [_station('old')]);
    container = start(store: store);
    await _flush();
    expect(known(), isEmpty);
    expect(await store.loadTracks(scope, 'stations'), isNull);
  });

  test('a forced request ignores the 30 minutes and the shown page', () async {
    api.home = [
      _shelf(['s1']),
    ];
    container = start();
    await _flush();
    final calls = api.homeCalls;
    await shelf().ensureFetched(force: true);
    await shelf().ensureFetched(force: true);
    expect(api.homeCalls, calls + 2);
  });

  test('asks nothing when the home page has stations', () async {
    api.home = [
      _shelf(['s1']),
    ];
    container = start();
    await _flush();
    final calls = api.homeCalls;
    await shelf().ensureFetched();
    expect(api.homeCalls, calls);
  });

  test('keeps at most 60 and forgets ended stations', () async {
    api.home = [
      _shelf([for (var i = 0; i < 70; i++) 's$i']),
    ];
    container = start();
    await _flush();
    expect(known(), hasLength(StationShelfNotifier.maxStations));

    api.offAir.add('s0');
    await container.read(stationAvailabilityProvider.notifier).check('s0');
    await _flush();
    expect(known(), isNot(contains('s0')));
  });

  test('signing out leaves nothing of the account behind', () async {
    api.home = [
      _shelf(['s1']),
    ];
    container = start();
    await _flush();
    final scope = container.read(authControllerProvider).feedCacheScope;
    final store = _SlowClearStore();
    container.dispose();
    container = start(store: store);
    await _flush();

    // The answer arrives after the stored stations were deleted, but before
    // the account is gone.
    store.afterClear = () async {
      api.home = [
        _shelf(['late']),
      ];
      await container.read(ytmHomeShelvesProvider.notifier).refresh();
    };
    await auth().signOut();
    await _flush();
    expect(await store.loadTracks(scope, 'stations_v2'), isNull);
    expect(await store.loadShelves(scope, 'home'), isNull);
  });

  test('another account in the same scope starts empty', () async {
    api.home = [
      _shelf(['s1']),
    ];
    container = start();
    await _flush();
    api.home = const [_noStations];
    await YtmFeedCacheStore().clearAll();
    auth().switchServerAccount();
    await _flush();
    expect(known(), isEmpty);
  });

  test('stations already known to have ended are not brought back', () async {
    api.home = [
      _shelf(['s1', 's2']),
    ];
    container = start();
    await _flush();
    container.dispose();
    api
      ..home = const [_noStations]
      ..offAir.add('s1');
    container = start(listen: false);
    await container.read(stationAvailabilityProvider.notifier).check('s1');
    container.listen(stationShelfProvider, (_, _) {});
    await _flush();
    expect(known(), ['s2']);
  });

  test('loading does not extend how long the stations are kept', () async {
    api.home = [
      _shelf(['s1']),
    ];
    container = start();
    await _flush();
    container.dispose();
    final store = _SlowClearStore();
    api.home = const [_noStations];
    container = start(store: store);
    await _flush();
    expect(known(), ['s1']);
    expect(store.trackSaves, 0);
  });

  test('an answer before the stored stations are loaded is used', () async {
    final store = _SlowClearStore()..loadGate = Completer<void>();
    container = start(store: store);
    await _flush();
    api.home = [
      _shelf(['s1']),
    ];
    final fetched = shelf().ensureFetched();
    await _flush();
    store.loadGate!.complete();
    await fetched;
    expect(known(), ['s1']);
  });
}
