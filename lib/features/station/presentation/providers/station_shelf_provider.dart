import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../ytm/data/ytm_feed_cache_store.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../domain/station_identity.dart';
import 'station_availability_provider.dart';

/// Stations seen in the "Listen together" shelf of the current account, kept on
/// the device because the shelf does not come back every time.
class StationShelfNotifier extends Notifier<List<YtmTrack>> {
  static const int maxStations = 60;

  /// How long the stations are kept after they were last saved.
  static const Duration maxAge = Duration(days: 90);

  /// Shortest time between two extra home requests.
  static const Duration refetchInterval = Duration(minutes: 30);

  static const String _feedKey = 'stations_v2';

  /// Also held stations of other shelves, so it is not read anymore.
  static const String _oldFeedKey = 'stations';

  int _generation = 0;
  bool _loaded = false;
  Future<void> _loading = Future.value();
  DateTime? _refetchedAt;
  Future<void>? _inFlight;

  /// The account the stations belong to.
  (String, int)? _account;

  /// The error the home page had when another account took over. It stays visible
  /// while the page of the new account loads, and is no answer for it.
  Object? _oldHomeError;

  /// Ends the wait for the shown home page when the provider is rebuilt.
  void Function()? _giveUpHome;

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
    ref.onDispose(() => _giveUpHome?.call());
    _offAir = ref.read(stationAvailabilityProvider);
    _store = ref.watch(ytmFeedCacheStoreProvider);
    _scope = ref.watch(authControllerProvider.select((s) => s.feedCacheScope));
    // On the web another account keeps the scope.
    final revision = ref.watch(
      authControllerProvider.select((s) => s.feedRevision),
    );
    final ready = ref.watch(authControllerProvider.select((s) => !s.isLoading));
    if (!ready) return const [];

    final account = (_scope, revision);
    if (_account != account) {
      if (_account != null) {
        _oldHomeError = ref.read(ytmHomeShelvesProvider).error;
      }
      _account = account;
    }
    ref.listen(ytmHomeShelvesProvider, (_, home) => _onHome(home));
    ref.listen(stationAvailabilityProvider, (_, offAir) {
      _offAir = offAir;
      if (_loaded) _set(state);
    });
    _loading = _load(_generation);
    return const [];
  }

  Future<void> _load(int generation) async {
    final scope = _scope;
    final stored = await _store.loadTracks(scope, _feedKey, maxAge: maxAge);
    unawaited(_store.remove(scope, _oldFeedKey));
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

  void _remember(List<YtmShelf> shelves) => _set([
    for (final shelf in shelves)
      if (shelf.isListenTogether) ...shelf.items,
    ...state,
  ]);

  void _set(List<YtmTrack> tracks, {bool save = true}) {
    final next = mergeStations(
      tracks,
      offAir: _offAir,
    ).take(maxStations).toList(growable: false);
    if (listEquals(next, state)) return;
    state = next;
    if (!save || ref.read(authControllerProvider).feedCacheScope != _scope) {
      return;
    }
    unawaited(_store.saveTracks(_scope, _feedKey, next));
  }

  /// Asks for the home page once more when the shown one has no station. Only
  /// the stations are used; the home screen stays as it is.
  ///
  /// Completes when the shelf of the current account was looked for, whether it
  /// was found or not. With [force] the home page is always asked for.
  Future<void> ensureFetched({bool force = false}) async {
    int generation;
    do {
      generation = _generation;
      if (force) {
        _giveUpHome?.call();
        await _inFlight;
      }
      if (!ref.mounted) return;
      if (generation != _generation) continue;
      await (_inFlight ??= _refetch(generation, force: force));
    } while (ref.mounted && generation != _generation);
  }

  /// The shown home page, or null when it could not be loaded. Does not wait
  /// for the automatic retries.
  Future<List<YtmShelf>?> _shownHome() {
    final result = Completer<List<YtmShelf>?>();
    void complete(List<YtmShelf>? shelves) {
      if (!result.isCompleted) result.complete(shelves);
    }

    _giveUpHome = () => complete(null);
    final subscription = ref.listen(ytmHomeShelvesProvider, (_, home) {
      if (home.hasError &&
          (!home.isLoading || !identical(home.error, _oldHomeError))) {
        complete(null);
      } else if (home.hasValue && !home.isLoading) {
        complete(home.requireValue);
      }
    }, fireImmediately: true);
    return result.future.whenComplete(subscription.close);
  }

  Future<void> _refetch(int generation, {required bool force}) async {
    bool isCurrent() => ref.mounted && generation == _generation;
    try {
      final shown = force ? null : await _shownHome();
      if (!isCurrent()) return;
      await _loading;
      if (!isCurrent()) return;
      if (!force) {
        final last = _refetchedAt;
        if (shown == null ||
            shown.any(
              (s) =>
                  s.isListenTogether &&
                  s.items.any((t) => t.isStation && t.videoId.isNotEmpty),
            ) ||
            (last != null && clock().difference(last) < refetchInterval)) {
          return;
        }
      }
      _refetchedAt = clock();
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
