import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_availability_provider.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_hidden_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_availability_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

YtmTrack _station(int n) => YtmTrack(
  videoId: 'station_$n',
  title: 'Station $n',
  artist: 'Channel $n',
  liveKind: YtmLiveKind.station,
);

class _Api implements YtmApiClient, YtmLiveStreamApi, YtmLiveAvailabilityApi {
  final Set<String> offAir = {};
  final Set<String> unknown = {};
  final Set<String> refused = {};
  final Set<String> ended = {};
  final List<String> checks = [];
  final List<String> resolves = [];
  int running = 0;
  int mostRunning = 0;
  Duration checkDelay = Duration.zero;

  @override
  Future<YtmLiveAvailability> checkLiveAvailability(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    checks.add(videoId);
    running++;
    if (running > mostRunning) mostRunning = running;
    await Future<void>.delayed(checkDelay);
    running--;
    if (unknown.contains(videoId)) return YtmLiveAvailability.unknown;
    if (refused.contains(videoId)) return YtmLiveAvailability.refused;
    return offAir.contains(videoId)
        ? YtmLiveAvailability.offAir
        : YtmLiveAvailability.onAir;
  }

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    resolves.add(videoId);
    if (ended.contains(videoId)) throw const YtmLiveEndedException();
    if (refused.contains(videoId)) throw const YtmLiveRefusedException();
    if (offAir.contains(videoId) || unknown.contains(videoId)) return null;
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://live.invalid/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 0,
      isHls: true,
      isLive: true,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late _Api api;
  late MockAudioBackend backend;
  late ProviderContainer container;
  late List<YtmTrack> all;
  late List<YtmTrack> pinned;
  late bool online;
  late bool lowPower;
  late Duration originalRetryDelay;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    originalRetryDelay = StationController.resolveRetryDelay;
    StationController.resolveRetryDelay = Duration.zero;
    api = _Api();
    backend = MockAudioBackend();
    all = [for (var i = 1; i <= 4; i++) _station(i)];
    pinned = const [];
    online = true;
    lowPower = false;
    container = ProviderContainer(
      overrides: [
        onlineCheckerProvider.overrideWithValue(() async => online),
        effectiveLowPowerProvider.overrideWith((ref) => lowPower),
        ytmInnerTubeClientProvider.overrideWithValue(api),
        audioBackendProvider.overrideWithValue(backend),
        stationUnfilteredCatalogProvider.overrideWith((ref) => all),
        stationPinnedProvider.overrideWith((ref) => pinned),
      ],
    );
    // The list stays empty until the hidden stations are loaded.
    container.read(stationHiddenProvider);
    await _flush();
  });

  tearDown(() {
    container.dispose();
    StationController.resolveRetryDelay = originalRetryDelay;
  });

  StationAvailabilityNotifier availability() =>
      container.read(stationAvailabilityProvider.notifier);
  StationController controller() =>
      container.read(stationControllerProvider.notifier);
  StationState station() => container.read(stationControllerProvider);
  List<String> listed() => [
    for (final t in container.read(stationCatalogProvider)) t.videoId,
  ];

  group('list', () {
    test('drops off-air stations but keeps pinned ones', () async {
      pinned = [_station(1)];
      api.offAir.addAll(['station_1', 'station_2']);
      await availability().refresh([for (final t in all) t.videoId]);
      expect(listed(), ['station_1', 'station_3', 'station_4']);
    });

    test('an unclear answer drops nothing', () async {
      api.unknown.add('station_2');
      await availability().refresh([for (final t in all) t.videoId]);
      expect(listed(), hasLength(4));
    });

    test('checks again only after the result expired', () async {
      var now = DateTime(2026, 12, 29);
      availability().clock = () => now;
      api.offAir.add('station_1');
      await availability().refresh(['station_1']);
      now = now.add(const Duration(minutes: 29));
      await availability().refresh(['station_1']);
      expect(api.checks, hasLength(1));

      api.offAir.clear();
      now = now.add(const Duration(minutes: 2));
      await availability().refresh(['station_1']);
      expect(api.checks, hasLength(2));
      expect(listed(), contains('station_1'));
    });

    test('an expired result hides nothing without a new answer', () async {
      for (final recheck in ['unknown', 'offline', 'low power']) {
        var now = DateTime(2026, 12, 29);
        availability().clock = () => now;
        api.offAir.add('station_1');
        await availability().refresh(['station_1']);
        expect(listed(), isNot(contains('station_1')), reason: recheck);

        now = now.add(const Duration(minutes: 31));
        if (recheck == 'unknown') api.unknown.add('station_1');
        online = recheck != 'offline';
        lowPower = recheck == 'low power';
        container.invalidate(effectiveLowPowerProvider);
        await availability().refresh(['station_1']);
        expect(listed(), contains('station_1'), reason: recheck);

        api.unknown.clear();
        online = true;
        lowPower = false;
        container.invalidate(effectiveLowPowerProvider);
        container.invalidate(stationAvailabilityProvider);
      }
    });

    test('checks at most 4 stations, one at a time', () async {
      api.checkDelay = const Duration(milliseconds: 1);
      await availability().refresh([for (var i = 0; i < 30; i++) 's$i']);
      expect(api.checks, hasLength(4));
      expect(api.mostRunning, 1);
    });

    test('a refusal stops the checks for ten minutes', () async {
      var now = DateTime(2026, 12, 29);
      availability().clock = () => now;
      api.refused.add('station_1');
      await availability().refresh([for (final t in all) t.videoId]);
      expect(api.checks, ['station_1']);
      expect(listed(), hasLength(4));

      now = now.add(const Duration(minutes: 9));
      await availability().refresh([for (final t in all) t.videoId]);
      expect(api.checks, hasLength(1));

      api.refused.clear();
      now = now.add(const Duration(minutes: 2));
      await availability().refresh([for (final t in all) t.videoId]);
      expect(api.checks, hasLength(5));
    });

    test('gives up after unclear answers in a row', () async {
      api.unknown.addAll([for (var i = 0; i < 30; i++) 's$i']);
      await availability().refresh([for (var i = 0; i < 30; i++) 's$i']);
      expect(api.checks, hasLength(3));
    });

    test('does nothing offline or in low power mode', () async {
      online = false;
      await availability().refresh(['station_1']);
      online = true;
      lowPower = true;
      container.invalidate(effectiveLowPowerProvider);
      await availability().refresh(['station_1']);
      expect(api.checks, isEmpty);
    });

    test('stopping keeps the answers so far and starts no more', () async {
      api.checkDelay = const Duration(milliseconds: 5);
      final refresh = availability().refresh([
        for (var i = 0; i < 12; i++) 's$i',
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      availability().stopRefresh();
      await refresh;
      expect(api.checks, hasLength(1));
    });
  });

  group('playback', () {
    test('swiping onto an off-air station moves on the same way', () async {
      api.offAir.add('station_2');
      await controller().openAndPlay(_station(1));
      await _flush();
      final states = <StationState>[];
      container.listen(stationControllerProvider, (_, s) => states.add(s));

      await controller().skip(1);
      await _flush();
      expect(station().loadedVideoId, 'station_3');
      expect(station().current?.videoId, 'station_3');
      expect(station().status, StationPlaybackStatus.playing);
      expect(states.where((s) => s.errorMessage != null), isEmpty);
      // One failed attempt was enough, and it left the list.
      expect(api.resolves.where((id) => id == 'station_2'), hasLength(1));
      expect(station().items.map((t) => t.videoId), [
        'station_1',
        'station_3',
        'station_4',
      ]);

      api.offAir.add('station_1');
      await controller().skip(-1);
      await _flush();
      expect(station().loadedVideoId, 'station_4');
      expect(station().status, StationPlaybackStatus.playing);
    });

    test('a station the signed-in route calls over is passed over and leaves '
        'the list for a while (#104)', () async {
      var now = DateTime(2026, 12, 29);
      availability().clock = () => now;
      api.ended.add('station_2');
      await controller().openAndPlay(_station(1));
      await _flush();
      await controller().skip(1);
      await _flush();
      expect(station().loadedVideoId, 'station_3');
      expect(station().status, StationPlaybackStatus.playing);
      expect(api.resolves.where((id) => id == 'station_2'), hasLength(1));
      expect(api.checks, isEmpty);
      expect(listed(), ['station_1', 'station_3', 'station_4']);

      now = now.add(const Duration(minutes: 31));
      availability().markOnAir('station_3');
      expect(listed(), contains('station_2'));

      await controller().openAndPlay(_station(2));
      await _flush();
      expect(station().errorMessage?.kind, AppMessageKind.stationOffAir);
    });

    test('stops after five off-air stations in a row', () async {
      all = [for (var i = 1; i <= 9; i++) _station(i)];
      container.invalidate(stationUnfilteredCatalogProvider);
      api.offAir.addAll([for (var i = 1; i <= 9; i++) 'station_$i']);
      await controller().ensurePlayingCurrent();
      // Six stations in a row can take longer than one flush on a busy machine.
      for (
        var i = 0;
        i < 100 && station().status != StationPlaybackStatus.error;
        i++
      ) {
        await _flush();
      }
      await _flush();
      expect(api.resolves, hasLength(StationController.maxOffAirSkips + 1));
      expect(station().status, StationPlaybackStatus.error);
      expect(station().errorMessage?.kind, AppMessageKind.stationOffAir);
    });

    test('a pinned station says it is off the air', () async {
      pinned = [_station(1)];
      api.offAir.add('station_1');
      await controller().ensurePlayingCurrent();
      await _flush();
      expect(station().current?.videoId, 'station_1');
      expect(station().errorMessage?.kind, AppMessageKind.stationOffAir);
    });

    test('a station opened by name says it is off the air', () async {
      api.offAir.addAll(['station_2', 'other']);
      await controller().openAndPlay(_station(2));
      await _flush();
      expect(station().current?.videoId, 'station_2');
      expect(station().errorMessage?.kind, AppMessageKind.stationOffAir);

      await controller().openAndPlay(
        const YtmTrack(
          videoId: 'other',
          title: 'Other',
          artist: 'Channel',
          liveKind: YtmLiveKind.station,
        ),
      );
      await _flush();
      expect(station().current?.videoId, 'other');
      expect(station().errorMessage?.kind, AppMessageKind.stationOffAir);
      expect(listed(), isNot(contains('station_2')));

      // Neither stays once the user is elsewhere.
      await controller().skip(1);
      await _flush();
      expect(station().status, StationPlaybackStatus.playing);
      expect(station().items.map((t) => t.videoId), [
        'station_1',
        'station_3',
        'station_4',
      ]);
    });

    test('an unclear answer keeps the retries and the old error', () async {
      api.unknown.add('station_1');
      await controller().openAndPlay(_station(1));
      await _flush();
      expect(api.resolves, hasLength(StationController.resolveAttempts));
      expect(station().errorMessage?.kind, AppMessageKind.streamUnavailable);
      expect(listed(), contains('station_1'));
    });

    test('a refusal is retried once, without asking if it is on air', () async {
      api.refused.add('station_1');
      await controller().openAndPlay(_station(1));
      await _flush();
      expect(api.resolves, hasLength(StationController.resolveAttempts));
      expect(api.checks, isEmpty);
      expect(station().errorMessage?.kind, AppMessageKind.streamUnavailable);
      expect(listed(), contains('station_1'));

      // Nor does the page add requests now.
      await availability().refresh(['station_3']);
      expect(api.checks, isEmpty);
    });

    test('the playing station stays listed until it is left', () async {
      await controller().openAndPlay(_station(2));
      await _flush();
      api.offAir.addAll(['station_1', 'station_2']);
      await availability().check('station_1');
      await availability().check('station_2');
      await _flush();
      expect(station().current?.videoId, 'station_2');
      expect(station().loadedTrack?.videoId, 'station_2');
      expect(station().items.map((t) => t.videoId), [
        'station_2',
        'station_3',
        'station_4',
      ]);
      expect(station().status, StationPlaybackStatus.playing);

      await controller().skip(1);
      await _flush();
      expect(station().loadedVideoId, 'station_3');
      expect(station().items.map((t) => t.videoId), ['station_3', 'station_4']);
    });
  });
}
