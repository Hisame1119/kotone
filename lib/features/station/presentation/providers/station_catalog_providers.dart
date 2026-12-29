import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../ytm/data/ytm_innertube_client.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../data/station_history_store.dart';
import 'station_availability_provider.dart';
import 'station_shelf_provider.dart';

/// ステーションページの一覧を、固定 → ホーム（覚えた棚の局を含む）→ 履歴 → 検索の順に、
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
  Future<void> _historyLoaded = Future.value();
  final List<YtmTrack> _pendingBeforeLoad = [];
  final Set<String> _removedIds = {};

  /// Stations removed since the app started and not played again.
  Set<String> get removedIds => Set.unmodifiable(_removedIds);

  @override
  List<YtmTrack> build() {
    _historyLoaded = _load();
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
    _removedIds.remove(track.videoId);
    final clean = track.copyWith(clearDurationSeconds: true);
    if (!_loaded) {
      _pendingBeforeLoad.insert(0, clean);
      state = StationHistoryStore.prepend(state, clean);
      return;
    }
    state = StationHistoryStore.prepend(state, clean);
    unawaited(ref.read(stationHistoryStoreProvider).save(state));
  }

  /// Removes [videoId] from the history. Playback is not affected.
  Future<void> remove(String videoId) async {
    await _historyLoaded;
    if (!ref.mounted || !state.any((t) => t.videoId == videoId)) return;
    // Known before the lists follow, so that the shown station can be kept.
    _removedIds.add(videoId);
    state = [
      for (final t in state)
        if (t.videoId != videoId) t,
    ];
    await ref.read(stationHistoryStoreProvider).save(state);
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

  /// 検索語（クエリは表示言語にかかわらず固定）。英語の「Station」は、なじみの
  /// ない局ばかりになるので使わない（#295）。
  static const List<String> queries = ['ステーション'];

  DateTime? _retryAfter;
  DateTime? _foundAt;
  Future<void>? _inFlight;

  /// テスト用の現在時刻。
  DateTime Function() clock = DateTime.now;

  @override
  List<YtmTrack> build() => const [];

  /// Whether the live badges of the results still say something about now.
  bool get isRecent {
    final foundAt = _foundAt;
    return foundAt != null &&
        clock().difference(foundAt) < StationAvailabilityNotifier.resultTtl;
  }

  Future<void> ensureFetched() {
    final retryAfter = _retryAfter;
    if (retryAfter != null && clock().isBefore(retryAfter)) {
      return Future.value();
    }
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetch() async {
    final api = ref.read(ytmInnerTubeClientProvider);
    // Without the account, so that a signed-in user gets the same stations.
    // The web proxy cannot leave the account out.
    final search = !isWebRuntime && api is YtmSignedOutSearchApi
        ? (api as YtmSignedOutSearchApi).searchSignedOut
        : api.search;
    final found = <YtmTrack>[];
    var anySucceeded = false;
    for (var i = 0; i < queries.length; i++) {
      try {
        final results = await search(
          queries[i],
          // The unfiltered response only yields its top result.
          filter: YtmSearchFilter.videos,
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
    _foundAt = clock();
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

/// Stations the user pinned. They stay listed while off the air.
final stationPinnedProvider = Provider<List<YtmTrack>>((ref) {
  final pins = ref.watch(ytmQuickAccessPinsProvider).value ?? const [];
  final shelves = ref.watch(ytmHomeShelvesProvider).value ?? const [];
  return [
    ...pins,
    for (final shelf in shelves)
      for (final t in shelf.items)
        if (t.isPinned) t,
  ];
});

/// ステーションページの一覧（一時項目を除く）。配信していない局は、固定した
/// ものだけ残す。
final stationCatalogProvider = Provider<List<YtmTrack>>((ref) {
  final all = ref.watch(stationUnfilteredCatalogProvider);
  final offAir = ref.watch(stationAvailabilityProvider);
  if (offAir.isEmpty) return all;
  final pinnedIds = {
    for (final t in ref.watch(stationPinnedProvider)) t.videoId,
  };
  return [
    for (final t in all)
      if (!offAir.contains(t.videoId) || pinnedIds.contains(t.videoId)) t,
  ];
});

/// Checks which listed stations are still on the air: pinned ones first, then
/// history, then the rest. Recent search results carry a current live badge
/// already.
Future<void> refreshStationAvailability(WidgetRef ref) {
  final search = ref.read(stationSearchDiscoveryProvider);
  final searched = {
    if (ref.read(stationSearchDiscoveryProvider.notifier).isRecent)
      for (final t in search) t.videoId,
  };
  final candidates = buildStationCatalog(
    pinned: ref.read(stationPinnedProvider),
    home: ref.read(stationHistoryProvider),
    history: ref.read(stationUnfilteredCatalogProvider),
  );
  return ref.read(stationAvailabilityProvider.notifier).refresh([
    for (final t in candidates)
      if (!searched.contains(t.videoId)) t.videoId,
  ]);
}

/// All known stations, whether on the air or not.
final stationUnfilteredCatalogProvider = Provider<List<YtmTrack>>((ref) {
  final shelves = ref.watch(ytmHomeShelvesProvider).value ?? const [];
  final homeItems = [for (final shelf in shelves) ...shelf.items];
  final pinned = ref.watch(stationPinnedProvider);
  final shelf = ref.watch(stationShelfProvider);
  final history = ref.watch(stationHistoryProvider);
  final search = ref.watch(stationSearchDiscoveryProvider);
  final catalog = buildStationCatalog(
    pinned: pinned,
    home: [...homeItems, ...shelf],
    history: history,
    search: search,
  );
  // 恒常の診断ログ（#112）: 取得元ごとの件数を、ステーション判定の
  // 前後で残す。件数だけを出し、棚タイトル・曲名・videoId・URL は出さない
  // （個人化棚のタイトルには曲名・アーティスト名・表示名が入り得るため）。
  int stationsIn(List<YtmTrack> items) =>
      items.where((t) => t.isStation && t.videoId.isNotEmpty).length;
  final summary =
      'catalog total=${catalog.length} '
      'pinned=${pinned.length}/${stationsIn(pinned)} '
      'home=${homeItems.length}/${stationsIn(homeItems)} '
      'homeShelves=${shelves.length} '
      'homeLive=${homeItems.where((t) => t.liveKind == YtmLiveKind.live).length} '
      'homeStationNoId=${homeItems.where((t) => t.isStation && t.videoId.isEmpty).length} '
      'shelf=${shelf.length} '
      'history=${history.length}/${stationsIn(history)} '
      'search=${search.length}/${stationsIn(search)}';
  if (summary != _lastCatalogLogSummary) {
    _lastCatalogLogSummary = summary;
    DeviceLog.write('station', summary);
  }
  return catalog;
});
