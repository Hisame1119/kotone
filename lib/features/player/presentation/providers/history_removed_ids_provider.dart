import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Songs removed from the history since the app started and not played again.
///
/// For lists that were opened with a fixed set of songs and do not follow the
/// history themselves.
class HistoryRemovedIdsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String videoId) {
    if (!state.contains(videoId)) state = {...state, videoId};
  }

  void remove(String videoId) {
    if (state.contains(videoId)) state = {...state}..remove(videoId);
  }
}

final historyRemovedIdsProvider =
    NotifierProvider<HistoryRemovedIdsNotifier, Set<String>>(
      HistoryRemovedIdsNotifier.new,
    );
