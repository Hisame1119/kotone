import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';
import '../providers/player_providers.dart';
import 'sleep_timer_sheet.dart';

/// Shows that a sleep timer is set. Takes no space while none is.
class SleepTimerIndicator extends ConsumerStatefulWidget {
  /// Button that opens the sleep timer sheet, for the top bars.
  const SleepTimerIndicator.button({super.key})
    : isButton = true,
      size = 22,
      color = Colors.white;

  /// Small icon among the text of a mini player.
  const SleepTimerIndicator.badge({required this.color, super.key})
    : isButton = false,
      size = 12;

  final bool isButton;
  final double size;
  final Color color;

  @override
  ConsumerState<SleepTimerIndicator> createState() =>
      _SleepTimerIndicatorState();
}

class _SleepTimerIndicatorState extends ConsumerState<SleepTimerIndicator> {
  Timer? _labelTimer;

  @override
  void dispose() {
    _labelTimer?.cancel();
    super.dispose();
  }

  /// Keeps the spoken time left current. Runs only while a timed timer is set.
  void _scheduleLabelUpdate(Duration? remaining) {
    _labelTimer?.cancel();
    _labelTimer = null;
    if (remaining == null || remaining == Duration.zero) return;
    const minute = Duration(minutes: 1);
    final delay = remaining > minute
        ? Duration(
            microseconds: remaining.inMicroseconds % minute.inMicroseconds + 1,
          )
        : const Duration(seconds: 10);
    _labelTimer = Timer(delay, () {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final (:atTrackEnd, endsAt: _) = ref.watch(
      playerControllerProvider.select(
        (s) => (atTrackEnd: s.sleepTimerAtTrackEnd, endsAt: s.sleepTimerEndsAt),
      ),
    );
    final remaining = ref
        .read(playerControllerProvider.notifier)
        .sleepTimerRemaining;
    _scheduleLabelUpdate(remaining);
    final l10n = context.l10n;
    final value = sleepTimerValueLabel(
      l10n,
      atTrackEnd: atTrackEnd,
      remaining: remaining,
    );
    if (value == null) return const SizedBox.shrink();
    final label = '${l10n.menuSleepTimer}, $value';
    final icon = Icon(
      Icons.bedtime_rounded,
      size: widget.size,
      color: widget.color,
    );
    if (!widget.isButton) {
      return Semantics(
        label: label,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 4),
          child: icon,
        ),
      );
    }
    void open() => unawaited(showSleepTimerSheet(context));
    return Semantics(
      container: true,
      label: label,
      button: true,
      excludeSemantics: true,
      onTap: open,
      child: IconButton(
        padding: EdgeInsets.zero,
        constraints: kMinTapTargetConstraints,
        tooltip: label,
        onPressed: open,
        icon: icon,
      ),
    );
  }
}
