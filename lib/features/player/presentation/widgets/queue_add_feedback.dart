import '../../../../app/app_messages.dart';
import '../../../../l10n/app_l10n.dart';
import '../controllers/player_controller.dart';

/// Resolves the user-facing notification message for a queue addition result.
String queueAddFeedbackMessage(
  AppLocalizations l10n,
  QueueAddResult result, {
  required bool playNext,
}) {
  if (result.addedCount <= 0) {
    if (result.hiddenExplicit) {
      return l10n.menuNotAddedHiddenExplicit(l10n.settingsHideExplicitTitle);
    }
    return l10n.menuNoPlayableTracks;
  }
  if (playNext && !result.startedPlayback) {
    return l10n.menuPlayNextCount(result.addedCount);
  }
  return l10n.menuAddedToQueueCount(result.addedCount);
}

/// Shows the queue addition result through [presenter].
void showQueueAddFeedback(
  AppMessagePresenter presenter,
  AppLocalizations l10n,
  QueueAddResult result, {
  required bool playNext,
  Duration? duration,
}) {
  presenter.show(
    queueAddFeedbackMessage(l10n, result, playNext: playNext),
    severity: AppMessageSeverity.info,
    duration: duration,
  );
}
