import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../ytm/data/ytm_innertube_client.dart';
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

  /// 0 件で成功したときの保持時間。0 件を [cacheTtl] 保持すると、その間
  /// 再試行できず一覧が痩せたままになる（#112 候補4）ため短くする。
  static const Duration emptyCacheTtl = Duration(minutes: 10);

  /// 検索語（クエリは表示言語にかかわらず固定）。
  static const List<String> queries = ['ステーション', 'Station'];

  DateTime? _retryAfter;
  Future<void>? _inFlight;

  /// テスト用の現在時刻。
  DateTime Function() clock = DateTime.now;

  @override
  List<YtmTrack> build() => const [];

  Future<void> ensureFetched() {
    final retryAfter = _retryAfter;
    if (retryAfter != null && clock().isBefore(retryAfter)) {
      return Future.value();
    }
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetch() async {
    final api = ref.read(ytmInnerTubeClientProvider);
    final found = <YtmTrack>[];
    var anySucceeded = false;
    for (var i = 0; i < queries.length; i++) {
      try {
        final results = await api.search(
          queries[i],
          filter: YtmSearchFilter.all,
        );
        anySucceeded = true;
        final stations = results.where((t) => t.isStation).toList();
        found.addAll(stations);
        DeviceLog.write(
          'station',
          'search q$i raw=${results.length} stations=${stations.length}',
        );
      } catch (e) {
        DeviceLog.write('station', 'search failed kind=${e.runtimeType}');
      }
      if (!ref.mounted) return;
    }
    if (!anySucceeded) return;
    final catalog = buildStationCatalog(search: found);
    _retryAfter = clock().add(catalog.isEmpty ? emptyCacheTtl : cacheTtl);
    DeviceLog.write(
      'station',
      'search done stations=${catalog.length} '
          'cache=${catalog.isEmpty ? 'empty-short' : 'full'}',
    );
    state = catalog;
  }
}

final stationSearchDiscoveryProvider =
    NotifierProvider<StationSearchDiscoveryNotifier, List<YtmTrack>>(
      StationSearchDiscoveryNotifier.new,
    );

/// 直近に出した一覧診断ログの要約（同じ内容を繰り返し出さないため）。
String? _lastCatalogLogSummary;

/// ステーションページの一覧（一時項目を除く）。
final stationCatalogProvider = Provider<List<YtmTrack>>((ref) {
  final pins = ref.watch(ytmQuickAccessPinsProvider).value ?? const [];
  final shelves = ref.watch(ytmHomeShelvesProvider).value ?? const [];
  final homeItems = [for (final shelf in shelves) ...shelf.items];
  final pinned = [
    ...pins,
    for (final t in homeItems)
      if (t.isPinned) t,
  ];
  final history = ref.watch(stationHistoryProvider);
  final search = ref.watch(stationSearchDiscoveryProvider);
  final catalog = buildStationCatalog(
    pinned: pinned,
    home: homeItems,
    history: history,
    search: search,
  );
  // 恒常の診断ログ（#112）: 取得元ごとの件数を、ステーション判定の
  // 前後で残す。件数と棚タイトルだけを出し、曲名・videoId・URL は出さない。
  int stationsIn(List<YtmTrack> items) =>
      items.where((t) => t.isStation && t.videoId.isNotEmpty).length;
  final summary =
      'catalog total=${catalog.length} '
      'pinned=${pinned.length}/${stationsIn(pinned)} '
      'home=${homeItems.length}/${stationsIn(homeItems)} '
      'homeShelves=${shelves.length} '
      'homeLive=${homeItems.where((t) => t.liveKind == YtmLiveKind.live).length} '
      'homeStationNoId=${homeItems.where((t) => t.isStation && t.videoId.isEmpty).length} '
      'history=${history.length}/${stationsIn(history)} '
      'search=${search.length}/${stationsIn(search)} '
      'titles=${YtmInnerTubeClient.shelfTitlesForLog(shelves)}';
  if (summary != _lastCatalogLogSummary) {
    _lastCatalogLogSummary = summary;
    DeviceLog.write('station', summary);
  }
  return catalog;
});
