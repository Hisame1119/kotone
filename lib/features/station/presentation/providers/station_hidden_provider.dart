import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ytm/domain/ytm_models.dart';
import '../../data/station_hidden_store.dart';
import '../../domain/station_identity.dart';

final stationHiddenStoreProvider = Provider<StationHiddenStore>(
  (_) => const StationHiddenStore(),
);

/// Stations hidden by the user, or null until they are loaded.
class StationHiddenNotifier extends Notifier<List<YtmTrack>?> {
  /// Loading and every later change, one after another.
  Future<void> _queue = Future.value();

  @override
  List<YtmTrack>? build() {
    _queue = _load();
    return null;
  }

  Future<void> _load() async {
    final stored = await ref.read(stationHiddenStoreProvider).load();
    if (ref.mounted) state = stored;
  }

  Future<void> hide(YtmTrack track) => _change(
    (hidden) => [
      track,
      for (final t in hidden)
        if (!isSameStation(t, track)) t,
    ].take(StationHiddenStore.maxEntries).toList(growable: false),
  );

  Future<void> unhide(YtmTrack track) => _change(
    (hidden) => [
      for (final t in hidden)
        if (!isSameStation(t, track)) t,
    ],
  );

  Future<void> _change(List<YtmTrack> Function(List<YtmTrack>) change) =>
      _queue = _queue.then((_) async {
        if (!ref.mounted) return;
        final next = change(state ?? const []);
        state = next;
        await ref.read(stationHiddenStoreProvider).save(next);
      });
}

final stationHiddenProvider =
    NotifierProvider<StationHiddenNotifier, List<YtmTrack>?>(
      StationHiddenNotifier.new,
    );
