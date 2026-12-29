import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

const _station = YtmTrack(
  videoId: 'station_1',
  title: 'Station One',
  artist: 'Channel One',
  liveKind: YtmLiveKind.station,
);

class _SearchApi implements YtmApiClient, YtmSignedOutSearchApi {
  int searchCalls = 0;
  final Set<YtmSearchFilter> filters = {};
  final Set<String> words = {};
  List<YtmTrack> results = const [];

  @override
  Future<List<YtmTrack>> searchSignedOut(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async {
    searchCalls++;
    filters.add(filter);
    words.add(query);
    return results;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  setUp(DeviceLog.clearForTest);

  group('検索発見の保持時間（#112）', () {
    late _SearchApi api;
    late ProviderContainer container;
    late DateTime now;

    setUp(() {
      api = _SearchApi();
      now = DateTime(2026, 12, 23, 2);
      container = ProviderContainer(
        overrides: [ytmInnerTubeClientProvider.overrideWithValue(api)],
      );
      container.read(stationSearchDiscoveryProvider.notifier).clock = () => now;
    });

    tearDown(() => container.dispose());

    Future<void> ensure() =>
        container.read(stationSearchDiscoveryProvider.notifier).ensureFetched();

    test('0 件成功は短時間だけ保持し、過ぎたら再試行する', () async {
      await ensure();
      expect(api.searchCalls, StationSearchDiscoveryNotifier.queries.length);
      expect(DeviceLog.dump(), contains('cache=empty-short'));

      now = now.add(const Duration(minutes: 5));
      await ensure();
      expect(api.searchCalls, StationSearchDiscoveryNotifier.queries.length);

      now = now.add(const Duration(minutes: 6));
      await ensure();
      expect(
        api.searchCalls,
        StationSearchDiscoveryNotifier.queries.length * 2,
      );
    });

    test('見つかったら 6 時間保持する', () async {
      api.results = const [_station];
      await ensure();
      expect(container.read(stationSearchDiscoveryProvider), [_station]);
      expect(DeviceLog.dump(), contains('cache=full'));
      // Unfiltered results only yield the top one (#295).
      expect(api.filters, {YtmSearchFilter.videos});
      expect(api.words, {'ステーション'});

      final discovery = container.read(stationSearchDiscoveryProvider.notifier);
      expect(discovery.isRecent, isTrue);

      now = now.add(const Duration(hours: 1));
      // The live badges are stale by now, so the stations are checked (#295).
      expect(discovery.isRecent, isFalse);
      await ensure();
      expect(api.searchCalls, StationSearchDiscoveryNotifier.queries.length);

      now = now.add(const Duration(hours: 6));
      await ensure();
      expect(
        api.searchCalls,
        StationSearchDiscoveryNotifier.queries.length * 2,
      );
    });
  });
}
