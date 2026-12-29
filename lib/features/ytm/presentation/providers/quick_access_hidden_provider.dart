import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../player/domain/recent_history_merge.dart';
import '../../data/quick_access_hidden_store.dart';
import '../../data/ytm_feedback_api.dart';
import '../../domain/ytm_models.dart';
import 'ytm_providers.dart';

final quickAccessHiddenStoreProvider = Provider<QuickAccessHiddenStore>(
  (_) => const QuickAccessHiddenStore(),
);

/// Items marked "Not interested" in quick access, for the current account.
///
/// They return once they are played or pinned again.
class QuickAccessHiddenNotifier extends Notifier<QuickAccessHidden> {
  String _scope = '';
  Future<void> _loaded = Future.value();
  int _generation = 0;

  /// For tests.
  DateTime Function() clock = DateTime.now;

  @override
  QuickAccessHidden build() {
    _scope = ref.watch(authControllerProvider.select((s) => s.feedCacheScope));
    _loaded = _load(_scope, ++_generation);
    return const QuickAccessHidden();
  }

  Future<void> _load(String scope, int generation) async {
    final stored = await ref.read(quickAccessHiddenStoreProvider).load(scope);
    if (!ref.mounted || generation != _generation) return;
    state = stored;
  }

  /// Waits for the saved items. False when the account changed meanwhile.
  Future<bool> _ready() async {
    final generation = _generation;
    await _loaded;
    return ref.mounted && generation == _generation;
  }

  void _set(QuickAccessHidden next) {
    state = next;
    unawaited(ref.read(quickAccessHiddenStoreProvider).save(_scope, next));
  }

  void _unhide(String key) {
    if (!state.items.containsKey(key)) return;
    _set(
      QuickAccessHidden(
        items: {...state.items}..remove(key),
        historyOrder: state.historyOrder,
      ),
    );
  }

  /// Hides [track], unpins it and tells YouTube Music with
  /// [notInterestedToken]. On failure everything is put back and the result is
  /// false.
  Future<bool> markNotInterested(
    YtmTrack track,
    String notInterestedToken,
  ) async {
    if (!await _ready()) return false;
    final generation = _generation;
    final item = HiddenQuickAccessItem(
      key: quickAccessHiddenKey(track),
      hiddenAtMs: clock().millisecondsSinceEpoch,
    );
    final items = {...state.items}..remove(item.key);
    items[item.key] = item;
    while (items.length > QuickAccessHiddenStore.maxItems) {
      items.remove(items.keys.first);
    }
    _set(QuickAccessHidden(items: items, historyOrder: state.historyOrder));

    final pin = await ref
        .read(ytmQuickAccessPinsProvider.notifier)
        .detachPin(track);
    if (!ref.mounted || generation != _generation) return false;
    final unpinToken = pin?.unpinToken;
    var unpinned = false;
    try {
      final api = ref.read(ytmInnerTubeClientProvider);
      if (api case final YtmFeedbackApi feedback) {
        final results = await feedback.sendFeedbackTokens([
          ?unpinToken,
          notInterestedToken,
        ]);
        if (results.last) return true;
        unpinned = unpinToken != null && results.first;
      }
      DeviceLog.write('quick_access', 'not interested rejected');
    } catch (e) {
      DeviceLog.write(
        'quick_access',
        'not interested failed kind=${e.runtimeType}',
      );
    }
    await _restore(generation, item, pin, repinOnServer: unpinned);
    return false;
  }

  Future<void> _restore(
    int generation,
    HiddenQuickAccessItem item,
    DetachedPin? pin, {
    required bool repinOnServer,
  }) async {
    if (!ref.mounted || generation != _generation) return;
    // Hidden once more meanwhile: that attempt decides.
    if (state.items[item.key]?.hiddenAtMs == item.hiddenAtMs) {
      _unhide(item.key);
    }
    if (pin == null) return;
    await ref.read(ytmQuickAccessPinsProvider.notifier).reattachPin(pin);
    final pinToken = pin.pinToken;
    if (!repinOnServer || pinToken == null || !ref.mounted) return;
    try {
      await ref.read(ytmInnerTubeClientProvider).sendFeedback(pinToken);
    } catch (e) {
      // The next sync takes over the state of the server.
      DeviceLog.write('quick_access', 'repin failed kind=${e.runtimeType}');
    }
  }

  /// A song started playing on this device.
  void onSongPlayed(String videoId) => unawaited(_onPlayed('v:$videoId'));

  /// Playback was started from the page or menu of a collection or artist.
  void onCollectionPlayed(String browseId) =>
      unawaited(_onPlayed(quickAccessHiddenCollectionKey(browseId)));

  Future<void> _onPlayed(String key) =>
      _unhideUnlessNewer(key, clock().millisecondsSinceEpoch);

  /// The user pinned [track] on this device at [atMs]. Only to be called once
  /// the pin holds: a refused one must leave the item hidden.
  Future<void> onPinned(YtmTrack track, {required int atMs}) =>
      _unhideUnlessNewer(quickAccessHiddenKey(track), atMs);

  /// Shows [key] again unless it was hidden after [atMs].
  Future<void> _unhideUnlessNewer(String key, int atMs) async {
    if (!await _ready()) return;
    final hiddenAt = state.items[key]?.hiddenAtMs;
    if (hiddenAt != null && hiddenAt <= atMs) _unhide(key);
  }

  /// Takes the pin state reported by the server. Returns the keys whose
  /// "pinned" is an old answer and must not pin the item again.
  Future<Set<String>> onServerPins({
    required Iterable<YtmTrack> pinned,
    required Iterable<YtmTrack> unpinned,
  }) async {
    if (!await _ready() || state.items.isEmpty) return const {};
    final items = {...state.items};
    final stale = <String>{};
    var changed = false;
    for (final track in pinned) {
      final key = quickAccessHiddenKey(track);
      final item = items[key];
      if (item == null) continue;
      if (item.seenUnpinned) {
        // Pinned again on another device.
        items.remove(key);
        changed = true;
      } else {
        stale.add(key);
      }
    }
    for (final track in unpinned) {
      final key = quickAccessHiddenKey(track);
      final item = items[key];
      if (item == null || item.seenUnpinned) continue;
      items[key] = item.copyWith(seenUnpinned: true);
      changed = true;
    }
    if (changed) {
      _set(QuickAccessHidden(items: items, historyOrder: state.historyOrder));
    }
    return stale;
  }

  /// Compares the account history (newest first, fetched from [startedAtMs])
  /// with the previous one, to notice plays on other devices.
  Future<void> onHistoryFetched(
    List<String> videoIds, {
    required int startedAtMs,
  }) async {
    if (!await _ready()) return;
    if (!state.items.keys.any((key) => key.startsWith('v:'))) return;
    final played = replayedSongs(
      before: state.historyOrder,
      now: videoIds,
      candidates: {
        for (final item in state.items.values)
          if (item.hasBaseline && item.key.startsWith('v:'))
            item.key.substring(2): item.hiddenAtMs,
      },
      nowMs: clock().millisecondsSinceEpoch,
      lateWindow: recentHistoryPendingWindow,
    );
    final items = {...state.items}
      ..removeWhere((key, _) => played.any((id) => key == 'v:$id'))
      ..updateAll(
        (_, item) => startedAtMs > item.hiddenAtMs
            ? item.copyWith(hasBaseline: true)
            : item,
      );
    _set(
      QuickAccessHidden(
        items: items,
        historyOrder: List.unmodifiable(videoIds),
      ),
    );
  }
}

final quickAccessHiddenProvider =
    NotifierProvider<QuickAccessHiddenNotifier, QuickAccessHidden>(
      QuickAccessHiddenNotifier.new,
    );
