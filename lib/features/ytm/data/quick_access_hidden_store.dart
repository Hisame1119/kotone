import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/ytm_models.dart';

/// Key of an item marked "Not interested". Unlike the pin key it leaves out
/// the title, which can change.
String quickAccessHiddenKey(YtmTrack track) {
  if (!track.isCollection && track.videoId.isNotEmpty) {
    return 'v:${track.videoId}';
  }
  return quickAccessHiddenCollectionKey(track.browseId ?? '');
}

String quickAccessHiddenCollectionKey(String browseId) =>
    'b:${browseId.trim()}';

/// An item kept out of quick access.
class HiddenQuickAccessItem {
  const HiddenQuickAccessItem({
    required this.key,
    required this.hiddenAtMs,
    this.hasBaseline = false,
    this.seenUnpinned = false,
  });

  final String key;
  final int hiddenAtMs;

  /// Whether the account history was fetched after hiding. Plays are only
  /// detected against such a fetch.
  final bool hasBaseline;

  /// Whether the server reported it as not pinned since. Until then a pinned
  /// report is an old answer.
  final bool seenUnpinned;

  HiddenQuickAccessItem copyWith({bool? hasBaseline, bool? seenUnpinned}) =>
      HiddenQuickAccessItem(
        key: key,
        hiddenAtMs: hiddenAtMs,
        hasBaseline: hasBaseline ?? this.hasBaseline,
        seenUnpinned: seenUnpinned ?? this.seenUnpinned,
      );
}

/// Hidden items of one account, oldest first, and the last known order of its
/// watch history.
class QuickAccessHidden {
  const QuickAccessHidden({
    this.items = const {},
    this.historyOrder = const [],
  });

  final Map<String, HiddenQuickAccessItem> items;
  final List<String> historyOrder;

  bool contains(YtmTrack track) =>
      items.containsKey(quickAccessHiddenKey(track));
}

/// Songs of [candidates] (videoId to hiding time) that were played again
/// between two fetches of the account history, newest first.
///
/// The history has no play times, but a play moves a song to the top. So a
/// song was played when it is now ahead of another one that was ahead of it
/// before. Songs missing from either list prove nothing: they may have been
/// removed. A song that was not listed before counts only once the play that
/// preceded hiding can no longer be arriving late.
Set<String> replayedSongs({
  required List<String> before,
  required List<String> now,
  required Map<String, int> candidates,
  required int nowMs,
  required Duration lateWindow,
}) {
  final oldRank = {for (var i = 0; i < before.length; i++) before[i]: i};
  final result = <String>{};
  for (var i = 0; i < now.length; i++) {
    final id = now[i];
    final hiddenAt = candidates[id];
    if (hiddenAt == null) continue;
    final old = oldRank[id];
    if (old == null && nowMs - hiddenAt < lateWindow.inMilliseconds) continue;
    final overtook = now.skip(i + 1).any((other) {
      final rank = oldRank[other];
      return rank != null && (old == null || rank < old);
    });
    if (overtook) result.add(id);
  }
  return result;
}

/// Keeps [QuickAccessHidden] per account on the device.
class QuickAccessHiddenStore {
  const QuickAccessHiddenStore();

  static const String _keyPrefix = 'ytm_quick_access_hidden_v1_';
  static const int maxItems = 200;

  Future<QuickAccessHidden> load(String scope) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final decoded = jsonDecode(prefs.getString('$_keyPrefix$scope') ?? '{}');
      if (decoded is! Map) return const QuickAccessHidden();
      final items = <String, HiddenQuickAccessItem>{};
      final rawItems = decoded['items'];
      if (rawItems is List) {
        for (final raw in rawItems) {
          if (raw is! Map) continue;
          final key = raw['key'];
          final hiddenAt = raw['hiddenAt'];
          if (key is! String || hiddenAt is! int) continue;
          items[key] = HiddenQuickAccessItem(
            key: key,
            hiddenAtMs: hiddenAt,
            hasBaseline: raw['baseline'] == true,
            seenUnpinned: raw['unpinned'] == true,
          );
        }
      }
      final order = decoded['order'];
      return QuickAccessHidden(
        items: items,
        historyOrder: [
          if (order is List)
            for (final id in order)
              if (id is String) id,
        ],
      );
    } catch (_) {
      return const QuickAccessHidden();
    }
  }

  Future<void> save(String scope, QuickAccessHidden hidden) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (hidden.items.isEmpty) {
        await prefs.remove('$_keyPrefix$scope');
        return;
      }
      await prefs.setString(
        '$_keyPrefix$scope',
        jsonEncode({
          'items': [
            for (final item in hidden.items.values)
              {
                'key': item.key,
                'hiddenAt': item.hiddenAtMs,
                if (item.hasBaseline) 'baseline': true,
                if (item.seenUnpinned) 'unpinned': true,
              },
          ],
          'order': hidden.historyOrder,
        }),
      );
    } catch (_) {
      // Without storage the items stay hidden until the app is closed.
    }
  }
}
