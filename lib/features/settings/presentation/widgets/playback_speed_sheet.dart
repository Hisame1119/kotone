import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../providers/playback_speed_provider.dart';

/// 再生速度（0.5x〜2.0x、セッション限り）を変更する共通ボトムシートを開く。
Future<void> showPlaybackSpeedSheet(BuildContext context) {
  final surface = context.kotoneTheme;
  return showSpringBottomSheet<void>(
    context: context,
    builder: (context) => Material(
      color: surface.isDark ? const Color(0xFF14141D) : surface.sheetBg,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      clipBehavior: Clip.antiAlias,
      child: const _PlaybackSpeedSheetBody(),
    ),
  );
}

class _PlaybackSpeedSheetBody extends ConsumerWidget {
  const _PlaybackSpeedSheetBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(playbackSpeedProvider);
    final notifier = ref.read(playbackSpeedProvider.notifier);
    final surface = context.kotoneTheme;
    final l10n = context.l10n;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          key: const Key('playback_speed_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: surface.dragHandle,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Text(
              l10n.settingsPlaybackSpeedTitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.settingsPlaybackSpeedSessionNote,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: surface.fg(0.58)),
            ),
            const SizedBox(height: 14),
            Center(
              child: Text(
                formatPlaybackSpeed(l10n.localeName, speed),
                key: const Key('playback_speed_value_text'),
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 8),
            Slider(
              key: const Key('playback_speed_slider'),
              min: PlaybackSpeedNotifier.minSpeed,
              max: PlaybackSpeedNotifier.maxSpeed,
              divisions: 30,
              value: speed.clamp(
                PlaybackSpeedNotifier.minSpeed,
                PlaybackSpeedNotifier.maxSpeed,
              ),
              label: formatPlaybackSpeed(l10n.localeName, speed),
              onChanged: (value) => unawaited(notifier.setSpeed(value)),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final preset in PlaybackSpeedNotifier.presets)
                  ChoiceChip(
                    key: Key('playback_speed_preset_$preset'),
                    label: Text(formatPlaybackSpeed(l10n.localeName, preset)),
                    selected: (speed - preset).abs() < 0.001,
                    onSelected: (selected) {
                      if (!selected) return;
                      unawaited(notifier.setSpeed(preset));
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.center,
              child: TextButton.icon(
                key: const Key('playback_speed_reset_btn'),
                onPressed:
                    (speed - PlaybackSpeedNotifier.defaultSpeed).abs() < 0.001
                    ? null
                    : () => unawaited(notifier.reset()),
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: Text(l10n.settingsPlaybackSpeedReset),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
