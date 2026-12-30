import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_glass.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/widgets/lyrics_offset_control.dart';
import '../../domain/player_models.dart';
import '../providers/player_providers.dart';

/// Whether adjusting the per-track timing has a visible effect right now:
/// time-synced lyrics are loaded.
bool canAdjustLyricsTiming(PlayerQueueState state) {
  final document = state.lyricsOutcome?.document;
  return !state.isLoadingLyrics &&
      document != null &&
      document.syncLevel.isSynced &&
      document.lines.isNotEmpty;
}

/// Label of the stream being adjusted, or `null` when song and video share
/// one timing.
String? lyricsTimingModeLabel(BuildContext context, PlayerQueueState state) {
  if (!state.hasSeparateVideoLyricsTiming) return null;
  return state.usesVideoLyricsTiming
      ? context.l10n.playerLyricsOffsetModeVideo
      : context.l10n.playerLyricsOffsetModeSong;
}

/// "Global + this track = total" line, or `null` without a global offset.
String? lyricsTimingSummary(
  BuildContext context,
  PlayerQueueState state,
  LyricsSettingsState settings,
) {
  if (settings.globalOffsetMs == 0) return null;
  final video = state.usesVideoLyricsTiming;
  String signed(int ms) => isolateOffsetText(context, formatSignedOffset(ms));
  final build = video
      ? context.l10n.playerLyricsVideoOffsetSummary
      : context.l10n.playerLyricsOffsetSummary;
  return build(
    signed(settings.globalOffsetMs),
    signed(settings.trackOffsetMsFor(video: video)),
    signed(settings.effectiveOffsetMsFor(video: video)),
  );
}

/// Low screens (phone landscape, 540pt high TVs) get the one-row control.
bool _usesCompactLayout(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.height < 560 && size.width >= 560;
}

/// Opens the per-track timing panel over the bottom of the lyrics.
///
/// The background stays undimmed so the lyrics can be watched while adjusting.
/// [onHeightChanged] reports the height the panel covers, including the drag
/// handle and the bottom safe area.
Future<void> showLyricsTimingSheet(
  BuildContext context, {
  required ValueChanged<double> onHeightChanged,
}) {
  return showLiquidGlassSheet<void>(
    context: context,
    maxWidth: _usesCompactLayout(context) ? 760 : 600,
    barrierOpacity: 0,
    onHeightChanged: onHeightChanged,
    builder: (_) => const _LyricsTimingPanel(),
  );
}

class _LyricsTimingPanel extends ConsumerStatefulWidget {
  const _LyricsTimingPanel();

  @override
  ConsumerState<_LyricsTimingPanel> createState() => _LyricsTimingPanelState();
}

class _LyricsTimingPanelState extends ConsumerState<_LyricsTimingPanel> {
  bool _closed = false;

  /// The next song has no synced lyrics: nothing left to adjust.
  void _closeAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closed) return;
      final player = ref.read(playerControllerProvider);
      if (player.isLoadingLyrics || canAdjustLyricsTiming(player)) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      _closed = true;
      Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final player = ref.watch(playerControllerProvider);
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    final video = player.usesVideoLyricsTiming;
    final enabled = canAdjustLyricsTiming(player);
    if (!enabled && !player.isLoadingLyrics) _closeAfterFrame();

    return SingleChildScrollView(
      key: const Key('lyrics_timing_sheet'),
      child: LyricsOffsetControl(
        keyPrefix: 'lyrics_offset',
        title: context.l10n.playerLyricsTrackOffsetTitle,
        compact: _usesCompactLayout(context),
        enabled: enabled,
        modeLabel: lyricsTimingModeLabel(context, player),
        modeIcon: video
            ? Icons.smart_display_rounded
            : Icons.headphones_rounded,
        valueMs: settings.trackOffsetMsFor(video: video),
        sliderMinMs: LyricsSettingsState.minTrackOffsetSliderMs,
        sliderMaxMs: LyricsSettingsState.maxTrackOffsetSliderMs,
        minMs: LyricsSettingsState.minTrackOffsetMs,
        maxMs: LyricsSettingsState.maxTrackOffsetMs,
        onChanged: (ms) => unawaited(
          video ? notifier.setVideoOffsetMs(ms) : notifier.setOffsetMs(ms),
        ),
        onAdjust: (delta) => unawaited(
          video
              ? notifier.adjustVideoOffsetMs(delta)
              : notifier.adjustOffsetMs(delta),
        ),
        onReset: () => unawaited(
          video ? notifier.resetVideoOffsetMs() : notifier.resetOffsetMs(),
        ),
        summary: lyricsTimingSummary(context, player, settings),
      ),
    );
  }
}
