import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../ytm/data/ytm_feed_cache_store.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import 'station_availability_provider.dart';

/// Stations seen in the home shelves of the current account, kept on the
/// device because the "Listen together" shelf does not come back every time.
class StationShelfNotifier extends Notifier<List<YtmTrack>> {
  static const int maxStations = 60;

  /// How long the stations are kept after they were last saved.
  static const Duration maxAge = Duration(days: 90);

  /// Shortest time between two extra home requests.
  static const Duration refetchInterval = Duration(minutes: 30);

  static const String _feedKey = 'stations';

  int _generation = 0;
  bool _loaded = false;
  Future<void> _loading = Future.value();
  DateTime? _refetchedAt;
  Future<void>? _inFlight;

  /// Stations known to have ended.
  Set<String> _offAir = const {};

  late YtmFeedCacheStore _store;
  late String _scope;

  /// Current time, replaceable in tests.
  DateTime Function() clock = DateTime.now;

  @override
  List<YtmTrack> build() {
    _generation++;
    _loaded = false;
    _refetchedAt = null;
    _inFlight = null;
    _offAir = ref.read(stationAvailabilityProvider);
    _store = ref.watch(ytmFeedCacheStoreProvider);
    _scope = ref.watch(authControllerProvider.select((s) => s.feedCacheScope));
    // On the web another account keeps the scope.
    ref.watch(authControllerProvider.select((s) => s.feedRevision));
    final ready = ref.watch(authControllerProvider.select((s) => !s.isLoading));
    if (!ready) return const [];

    ref.listen(ytmHomeShelvesProvider, (_, home) => _onHome(home));
    ref.listen(stationAvailabilityProvider, (_, offAir) {
      _offAir = offAir;
      if (_loaded) _set(state);
    });
    _loading = _load(_generation);
    return const [];
  }

  Future<void> _load(int generation) async {
    final stored = await _store.loadTracks(_scope, _feedKey, maxAge: maxAge);
    if (!ref.mounted || generation != _generation) return;
    _loaded = true;
    // Not saved again: that would extend [maxAge].
    _set(stored ?? const [], save: false);
    _onHome(ref.read(ytmHomeShelvesProvider));
  }

  void _onHome(AsyncValue<List<YtmShelf>> home) {
    // While another account is loading, the value is still the previous one.
    if (!_loaded || home.isLoading || !home.hasValue) return;
    _remember(home.requireValue);
  }

  void _remember(List<YtmShelf> shelves) =>
      _set([for (final shelf in shelves) ...shelf.items, ...state]);

  void _set(List<YtmTrack> tracks, {bool save = true}) {
    final seen = <String>{};
    final next = [
      for (final t in tracks)
        if (t.isStation &&
            t.videoId.isNotEmpty &&
            !_offAir.contains(t.videoId) &&
            seen.add(t.videoId))
          t,
    ].take(maxStations).toList(growable: false);
    if (listEquals(next, state)) return;
    state = next;
    if (!save || ref.read(authControllerProvider).feedCacheScope != _scope) {
      return;
    }
    unawaited(_store.saveTracks(_scope, _feedKey, next));
  }

  /// Asks for the home page once more when the shown one has no station. Only
  /// the stations are used; the home screen stays as it is.
  Future<void> ensureFetched() {
    final last = _refetchedAt;
    if (last != null && clock().difference(last) < refetchInterval) {
      return Future.value();
    }
    return _inFlight ??= _refetch(_generation);
  }

  Future<void> _refetch(int generation) async {
    bool isCurrent() => ref.mounted && generation == _generation;
    try {
      final shown = await ref.read(ytmHomeShelvesProvider.future);
      if (!isCurrent()) return;
      if (shown.any((shelf) => shelf.items.any((t) => t.isStation))) return;
      _refetchedAt = clock();
      await _loading;
      if (!isCurrent()) return;
      final fresh = await ref.read(ytmInnerTubeClientProvider).fetchHome();
      if (!isCurrent()) return;
      final before = state.length;
      _remember(fresh);
      DeviceLog.write(
        'station',
        'shelf refetch added=${state.length - before} known=${state.length}',
      );
    } catch (e) {
      if (!isCurrent()) return;
      _refetchedAt = null;
      DeviceLog.write('station', 'shelf refetch failed kind=${e.runtimeType}');
    } finally {
      if (isCurrent()) _inFlight = null;
    }
  }
}

final stationShelfProvider =
    NotifierProvider<StationShelfNotifier, List<YtmTrack>>(
      StationShelfNotifier.new,
    );
