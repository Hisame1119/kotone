import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_glass.dart';
import '../../../../l10n/app_l10n.dart';
import '../providers/thermal_power_provider.dart';
import '../providers/video_quality_provider.dart';

/// Returns the localized display label for a [VideoQuality] preset.
String videoQualityLabel(AppLocalizations l10n, VideoQuality quality) {
  return switch (quality) {
    VideoQuality.auto => l10n.settingsVideoQualityAuto,
    VideoQuality.low => l10n.settingsVideoQualityLow,
    VideoQuality.standard => l10n.settingsVideoQualityStandard,
    VideoQuality.high => l10n.settingsVideoQualityHigh,
  };
}

/// Opens the unified single-choice bottom sheet for selecting video quality.
Future<void> showVideoQualitySheet(BuildContext context, WidgetRef ref) async {
  final l10n = context.l10n;
  final current = ref.read(videoQualityProvider);
  final lowPower = ref.read(effectiveLowPowerProvider);
  final picked = await showLiquidGlassOptionSheet<VideoQuality>(
    context: context,
    sheetKey: const Key('video_quality_sheet'),
    title: l10n.settingsVideoQualitySection,
    lowPowerMode: lowPower,
    options: [
      LiquidGlassOptionItem<VideoQuality>(
        key: const Key('video_quality_option_auto'),
        value: VideoQuality.auto,
        label: videoQualityLabel(l10n, VideoQuality.auto),
        selected: current == VideoQuality.auto,
      ),
      LiquidGlassOptionItem<VideoQuality>(
        key: const Key('video_quality_option_low'),
        value: VideoQuality.low,
        label: videoQualityLabel(l10n, VideoQuality.low),
        selected: current == VideoQuality.low,
      ),
      LiquidGlassOptionItem<VideoQuality>(
        key: const Key('video_quality_option_standard'),
        value: VideoQuality.standard,
        label: videoQualityLabel(l10n, VideoQuality.standard),
        selected: current == VideoQuality.standard,
      ),
      LiquidGlassOptionItem<VideoQuality>(
        key: const Key('video_quality_option_high'),
        value: VideoQuality.high,
        label: videoQualityLabel(l10n, VideoQuality.high),
        selected: current == VideoQuality.high,
      ),
    ],
  );
  if (picked == null || !context.mounted) return;
  await ref.read(videoQualityProvider.notifier).setQuality(picked);
}
