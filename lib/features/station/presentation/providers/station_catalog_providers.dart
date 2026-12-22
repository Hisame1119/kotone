import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../data/station_history_store.dart';

/// ステーションページの一覧を、固定 → ホーム → 履歴 → 検索の順に、
/// videoId で重複を除いて組み立てる。ステーション以外は含めない。
List<YtmTrack> buildStationCatalog({
  List<YtmTrack> pinned = const [],
  List<YtmTrack> home = const [],
  List<YtmTrack> history = const [],
  List<YtmTrack> search = const [],
}) {
  final seen = <String>{};
  final result = <YtmTrack>[];
  for (final source in [pinned, home, history, search]) {
    for (final track in source) {
      if (!track.isStation || track.videoId.isEmpty) continue;
      if (!seen.add(track.videoId)) continue;
      result.add(track);
    }
  }
  return result;
}

final stationHistoryStoreProvider = Provider<StationHistoryStore>(
  (_) => const StationHistoryStore(),
);

/// 再生したステーションの履歴。
class StationHistoryNotifier extends Notifier<List<YtmTrack>> {
  bool _loaded = false;
  final List<YtmTrack> _pendingBeforeLoad = [];

  @override
  List<YtmTrack> build() {
    unawaited(_load());
    return const [];
  }

  Future<void> _load() async {
    final stored = await ref.read(stationHistoryStoreProvider).load();
    if (!ref.mounted) return;
    var merged = stored;
    for (final track in _pendingBeforeLoad.reversed) {
      merged = StationHistoryStore.prepend(merged, track);
    }
    _pendingBeforeLoad.clear();
    _loaded = true;
    state = merged;
    if (merged != stored) {
      unawaited(ref.read(stationHistoryStoreProvider).save(merged));
    }
  }

  /// 再生を始めたステーションを先頭へ入れる。ステーション以外は入れない。
  void record(YtmTrack track) {
    if (!track.isStation || track.videoId.isEmpty) return;
    final clean = track.copyWith(clearDurationSeconds: true);
    if (!_loaded) {
      _pendingBeforeLoad.insert(0, clean);
      state = StationHistoryStore.prepend(state, clean);
      return;
    }
    state = StationHistoryStore.prepend(state, clean);
    unawaited(ref.read(stationHistoryStoreProvider).save(state));
  }
}

final stationHistoryProvider =
    NotifierProvider<StationHistoryNotifier, List<YtmTrack>>(
      StationHistoryNotifier.new,
    );

/// 検索で見つけたステーション（メモリに [cacheTtl] だけ保持）。
///
/// アプリ起動時には取得しない。ステーションページを初めて表示したときに
/// [ensureFetched] を呼ぶ。
class StationSearchDiscoveryNotifier extends Notifier<List<YtmTrack>> {
  static const Duration cacheTtl = Duration(hours: 6);

  /// 検索語（クエリは表示言語にかかわらず固定）。
  static const List<String> queries = ['ステーション', 'Station'];

  DateTime? _fetchedAt;
  Future<void>? _inFlight;

  /// テスト用の現在時刻。
  DateTime Function() clock = DateTime.now;

  @override
  List<YtmTrack> build() => const [];

  Future<void> ensureFetched() {
    final fetchedAt = _fetchedAt;
    if (fetchedAt != null && clock().difference(fetchedAt) < cacheTtl) {
      return Future.value();
    }
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetch() async {
    final api = ref.read(ytmInnerTubeClientProvider);
    final found = <YtmTrack>[];
    var anySucceeded = false;
    for (final query in queries) {
      try {
        final results = await api.search(query, filter: YtmSearchFilter.all);
        anySucceeded = true;
        found.addAll(results.where((t) => t.isStation));
      } catch (e) {
        DeviceLog.write('station', 'search failed kind=${e.runtimeType}');
      }
      if (!ref.mounted) return;
    }
    if (!anySucceeded) return;
    _fetchedAt = clock();
    state = buildStationCatalog(search: found);
  }
}

final stationSearchDiscoveryProvider =
    NotifierProvider<StationSearchDiscoveryNotifier, List<YtmTrack>>(
      StationSearchDiscoveryNotifier.new,
    );

/// ステーションページの一覧（一時項目を除く）。
final stationCatalogProvider = Provider<List<YtmTrack>>((ref) {
  final pins = ref.watch(ytmQuickAccessPinsProvider).value ?? const [];
  final shelves = ref.watch(ytmHomeShelvesProvider).value ?? const [];
  final homeItems = [for (final shelf in shelves) ...shelf.items];
  return buildStationCatalog(
    pinned: [
      ...pins,
      for (final t in homeItems)
        if (t.isPinned) t,
    ],
    home: homeItems,
    history: ref.watch(stationHistoryProvider),
    search: ref.watch(stationSearchDiscoveryProvider),
  );
});
