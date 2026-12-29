import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/quick_access_hidden_provider.dart';

/// Marks the songs below it as entries of the play history, so that their menu
/// offers to remove them from it.
///
/// Rows and cards need no knowledge of it: the menu looks it up from the
/// context it was opened with.
class YtmHistoryScope extends InheritedWidget {
  const YtmHistoryScope({super.key, required this.title, required super.child});

  /// Name of the list as shown on screen.
  final String title;

  static String? titleOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<YtmHistoryScope>()?.title;

  @override
  bool updateShouldNotify(YtmHistoryScope oldWidget) =>
      title != oldWidget.title;
}

/// Marks the songs below it as part of a collection or artist page.
class YtmPlaySourceScope extends InheritedWidget {
  const YtmPlaySourceScope({
    super.key,
    required this.browseId,
    required super.child,
  });

  final String browseId;

  /// To be called when a song below the scope is played: the page then counts
  /// as played for quick access.
  static void notePlayed(BuildContext context, WidgetRef ref) {
    final browseId = context
        .getInheritedWidgetOfExactType<YtmPlaySourceScope>()
        ?.browseId;
    if (browseId == null || browseId.isEmpty) return;
    ref.read(quickAccessHiddenProvider.notifier).onCollectionPlayed(browseId);
  }

  @override
  bool updateShouldNotify(YtmPlaySourceScope oldWidget) =>
      browseId != oldWidget.browseId;
}
