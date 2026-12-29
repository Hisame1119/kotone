import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../l10n/app_l10n.dart';
import '../providers/playback_owner_provider.dart';
import '../providers/player_providers.dart';
import 'player_more_sheet.dart';

/// Value of the sleep timer in words ("12 mins left", "At end of this track"),
/// or null when none is set.
String? sleepTimerValueLabel(
  AppLocalizations l10n, {
  required bool atTrackEnd,
  required Duration? remaining,
}) {
  if (atTrackEnd) return l10n.menuSleepTimerEndOfTrack;
  if (remaining == null) return null;
  return remaining.inMinutes >= 1
      ? l10n.menuSleepTimerRemainingMinutes(remaining.inMinutes)
      : l10n.menuSleepTimerRemainingSeconds(remaining.inSeconds);
}

/// Opens the sheet that sets, changes and turns off the sleep timer.
Future<void> showSleepTimerSheet(BuildContext context) => showPlayerMoreSheet(
  context,
  title: context.l10n.menuSleepTimer,
  titleOnlyHeader: true,
  itemsBuilder: (sheetContext, sheetRef) {
    final l10n = sheetContext.l10n;
    final controller = sheetRef.read(playerControllerProvider.notifier);
    final (:atTrackEnd, :isSet) = sheetRef.watch(
      playerControllerProvider.select(
        (s) => (atTrackEnd: s.sleepTimerAtTrackEnd, isSet: s.hasSleepTimer),
      ),
    );
    // A station has no end to wait for.
    final onStation =
        sheetRef.watch(playbackOwnerProvider) == PlaybackOwner.station;
    return [
      for (final minutes in const [5, 10, 15, 30, 60])
        PlayerMoreSheetItem(
          key: Key('sleep_timer_$minutes'),
          icon: Icons.timer_outlined,
          label: l10n.menuSleepTimerMinutes(minutes),
          onTap: () => controller.setSleepTimer(Duration(minutes: minutes)),
        ),
      if (!onStation)
        PlayerMoreSheetItem(
          key: const Key('sleep_timer_end_of_track'),
          icon: Icons.skip_next_outlined,
          label: l10n.menuSleepTimerEndOfTrack,
          selected: atTrackEnd,
          onTap: controller.setSleepTimerAtTrackEnd,
        ),
      if (isSet)
        PlayerMoreSheetItem(
          key: const Key('sleep_timer_off'),
          icon: Icons.timer_off_outlined,
          label: l10n.menuSleepTimerOff,
          onTap: controller.clearSleepTimer,
        ),
    ];
  },
);

/// Tells the user when moving to another song or station turned off "at end of
/// this track". Call it from the build method of a widget that is always there.
void listenSleepTimerMessages(BuildContext context, WidgetRef ref) {
  ref.listen(playerControllerProvider.select((s) => s.sleepTimerCancelNotice), (
    previous,
    next,
  ) {
    if (previous == null || next <= previous) return;
    showAppMessage(
      context,
      context.l10n.sleepTimerCancelledByTrackChange,
      severity: AppMessageSeverity.info,
      iconOverride: Icons.bedtime_off_outlined,
      snackBarKey: const Key('sleep_timer_cancelled_notice'),
    );
  });
}
