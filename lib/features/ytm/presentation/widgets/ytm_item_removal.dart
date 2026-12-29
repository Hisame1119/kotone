import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/app_messages.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../domain/ytm_models.dart';
import '../providers/quick_access_hidden_provider.dart';

/// Removes a song from the history shown under [title] and reports the result.
///
/// Takes a container because the row that opened the menu is gone by then.
Future<void> removeYtmTrackFromHistory(
  ProviderContainer container,
  AppMessagePresenter presenter,
  AppLocalizations l10n,
  YtmTrack track, {
  required String title,
}) async {
  final removed = await container
      .read(playerControllerProvider.notifier)
      .removeFromHistory(track.videoId);
  presenter.show(
    removed
        ? l10n.menuRemovedFromShelf(title)
        : l10n.menuRemoveFromShelfFailed(title),
    severity: removed ? AppMessageSeverity.info : AppMessageSeverity.error,
  );
}

/// Marks a quick access item as "Not interested" and reports the result.
Future<void> markYtmItemNotInterested(
  ProviderContainer container,
  AppMessagePresenter presenter,
  AppLocalizations l10n,
  YtmTrack item, {
  required String token,
}) async {
  final done = await container
      .read(quickAccessHiddenProvider.notifier)
      .markNotInterested(item, token);
  presenter.show(
    done ? l10n.menuNotInterestedDone : l10n.menuNotInterestedFailed,
    severity: done ? AppMessageSeverity.info : AppMessageSeverity.error,
  );
}
