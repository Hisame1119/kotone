import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_availability_provider.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_shelf_provider.dart';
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

  @override
  YtmAuthState build() => account('a');

  void use(String? id) => state = account(id);
}

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late _Api api;
  late ProviderContainer container;

  ProviderContainer start() {
    final c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        ytmInnerTubeClientProvider.overrideWithValue(api),
        authControllerProvider.overrideWith(_Auth.new),
      ],
    );
    c.listen(stationShelfProvider, (_, _) {});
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
    await _flush();
    expect(known(), ['s1', 's2']);

    api.home = const [_noStations];
    await container.read(ytmHomeShelvesProvider.notifier).refresh();
    await _flush();
    expect(known(), ['s1', 's2']);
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
}
