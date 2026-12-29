import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../ytm/data/ytm_innertube_client.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../data/station_history_store.dart';
import '../../domain/station_identity.dart';
import 'station_availability_provider.dart';
import 'station_hidden_provider.dart';
import 'station_shelf_provider.dart';

/// ステーションページの一覧を、固定 → 「一緒に聴く」の棚（覚えた局を含む）→ 自分で開いた局 → 検索の順に、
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

/// 自分で選んで開いたステーションの履歴。
class StationHistoryNotifier extends Notifier<List<YtmTrack>> {
  bool _loaded = false;
  Future<void> _historyLoaded = Future.value();
  final List<YtmTrack> _pendingBeforeLoad = [];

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

  /// 開いて再生が始まったステーションを先頭へ入れる。ステーション以外は入れない。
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

  /// Removes [videoId] from the history. Playback is not affected.
  Future<void> remove(String videoId) async {
    await _historyLoaded;
    if (!ref.mounted || !state.any((t) => t.videoId == videoId)) return;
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
/// 棚にも固定にも局が無い時だけ使う。アプリ起動時には取得しない。
/// ステーションページを表示するたびに [ensureNeeded] を呼ぶ。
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

  /// Looks for the shelf of the current account, and searches only when there
  /// is neither a shelf nor a pinned station. With [force] nothing cached is
  /// used.
  Future<void> ensureNeeded({bool force = false}) async {
    await ref.read(stationShelfProvider.notifier).ensureFetched(force: force);
    if (!ref.mounted || !ref.read(stationSearchNeededProvider)) return;
    if (force) _retryAfter = null;
    await ensureFetched();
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
String? _lastListLogSummary;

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

/// Every known station once, without those off the air.
final _mergedStationsProvider = Provider<List<YtmTrack>>(
  (ref) => mergeStations(
    ref.watch(stationUnfilteredCatalogProvider),
    offAir: ref.watch(stationAvailabilityProvider),
    pinnedIds: {for (final t in ref.watch(stationPinnedProvider)) t.videoId},
  ),
);

/// ステーションページの一覧（一時項目を除く）。同じ局は 1 つにまとめ、
/// 配信していない局は固定したものだけ残し、表示しない局を外す。
final stationCatalogProvider = Provider<List<YtmTrack>>((ref) {
  final all = ref.watch(stationUnfilteredCatalogProvider);
  final hidden = ref.watch(stationHiddenProvider);
  // Nothing hidden may show up, not even for a moment.
  if (hidden == null) return const [];
  final merged = ref.watch(_mergedStationsProvider);
  final listed = [
    for (final t in merged)
      if (!hidden.any((h) => isSameStation(h, t))) t,
  ];
  final summary =
      'listed total=${listed.length} known=${all.length} '
      'merged=${all.length - merged.length} '
      'hidden=${merged.length - listed.length}';
  if (summary != _lastListLogSummary) {
    _lastListLogSummary = summary;
    DeviceLog.write('station', summary);
  }
  return listed;
});

/// Whether there are stations, but the user hides them all.
final stationAllHiddenProvider = Provider<bool>((ref) {
  final hidden = ref.watch(stationHiddenProvider);
  if (hidden == null || hidden.isEmpty) return false;
  final merged = ref.watch(_mergedStationsProvider);
  return merged.isNotEmpty &&
      merged.every((t) => hidden.any((h) => isSameStation(h, t)));
});

/// Whether the list has to be filled from the search: nothing is pinned and the
/// shelf has no station on the air. Hidden stations count, so that hiding them
/// all does not bring in unknown ones.
final stationSearchNeededProvider = Provider<bool>((ref) {
  if (ref.watch(stationPinnedProvider).any(_isListable)) return false;
  final offAir = ref.watch(stationAvailabilityProvider);
  return ![
    ..._homeStations(ref),
    ...ref.watch(stationShelfProvider),
  ].any((t) => !offAir.contains(t.videoId));
});

bool _isListable(YtmTrack track) => track.isStation && track.videoId.isNotEmpty;

/// Stations in the "Listen together" shelf of the shown home page.
List<YtmTrack> _homeStations(Ref ref) => [
  for (final shelf in ref.watch(ytmHomeShelvesProvider).value ?? const [])
    if (shelf.isListenTogether) ...shelf.items.where(_isListable),
];

/// Checks which listed stations are still on the air: pinned ones first, then
/// history, then the rest. Recent search results carry a current live badge
/// already.
Future<void> refreshStationAvailability(WidgetRef ref) {
  final search = ref.read(stationSearchDiscoveryProvider);
  final searched = {
    if (ref.read(stationSearchDiscoveryProvider.notifier).isRecent)
      for (final t in search) t.videoId,
  };
  final hidden = ref.read(stationHiddenProvider) ?? const [];
  final candidates = buildStationCatalog(
    pinned: ref.read(stationPinnedProvider),
    home: ref.read(stationHistoryProvider),
    history: ref.read(stationUnfilteredCatalogProvider),
  );
  return ref.read(stationAvailabilityProvider.notifier).refresh([
    for (final t in candidates)
      if (!searched.contains(t.videoId) &&
          !hidden.any((h) => isSameStation(h, t)))
        t.videoId,
  ]);
}

/// All known stations, whether on the air or not.
final stationUnfilteredCatalogProvider = Provider<List<YtmTrack>>((ref) {
  final shelves = ref.watch(ytmHomeShelvesProvider).value ?? const [];
  final homeItems = [for (final shelf in shelves) ...shelf.items];
  final pinned = ref.watch(stationPinnedProvider);
  final shelf = ref.watch(stationShelfProvider);
  final history = ref.watch(stationHistoryProvider);
  final searchNeeded = ref.watch(stationSearchNeededProvider);
  final search = searchNeeded
      ? ref.watch(stationSearchDiscoveryProvider)
      : const <YtmTrack>[];
  final catalog = buildStationCatalog(
    pinned: pinned,
    home: [..._homeStations(ref), ...shelf],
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
      'searchNeeded=$searchNeeded '
      'search=${search.length}/${stationsIn(search)}';
  if (summary != _lastCatalogLogSummary) {
    _lastCatalogLogSummary = summary;
    DeviceLog.write('station', summary);
  }
  return catalog;
});
