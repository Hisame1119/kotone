import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/app_messages.dart';
import '../../../app/app_theme.dart';
import '../../../app/tap_target.dart';
import '../../../app/ui_glass.dart';
import '../../../l10n/app_l10n.dart';
import '../../lyrics/presentation/widgets/lyrics_offset_control.dart';
import '../../settings/presentation/sheet/sheet_route.dart';
import '../domain/cast_models.dart';
import 'airplay_probe.dart';
import 'cast_controller.dart';
import 'cast_providers.dart';

/// Whether to offer casting. Hidden once this device turned out not to support
/// it.
final castOfferedProvider = Provider<bool>(
  (ref) =>
      ref.watch(tvCastEnabledProvider) &&
      ref.watch(castControllerProvider.select((s) => s.available)) != false,
);

/// Opens the list of TVs. It has one line per TV while disconnected, and the
/// controls of the TV in use while connected.
Future<void> showCastSheet(BuildContext context) => showLiquidGlassSheet<void>(
  context: context,
  maxWidth: 600,
  builder: (_) => const CastSheetBody(key: Key('cast_sheet')),
);

/// Cast button of the player's top bar.
class CastButton extends ConsumerStatefulWidget {
  const CastButton({super.key});

  @override
  ConsumerState<CastButton> createState() => _CastButtonState();
}

class _CastButtonState extends ConsumerState<CastButton> {
  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform != TargetPlatform.android) return;
    // Finds out whether Google Play services are there. Shows no prompt.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(castControllerProvider.notifier).prepare());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final target = ref.watch(playbackTargetProvider);
    final device = ref.watch(castControllerProvider.select((s) => s.device));
    final l10n = context.l10n;
    final label = target.isCast && device != null
        ? l10n.castPlayingOn(device.name)
        : l10n.castButton;
    return Semantics(
      label: label,
      button: true,
      excludeSemantics: true,
      onTap: () => unawaited(showCastSheet(context)),
      child: IconButton(
        key: const Key('player_cast_btn'),
        padding: EdgeInsets.zero,
        constraints: kMinTapTargetConstraints,
        tooltip: label,
        onPressed: () => unawaited(showCastSheet(context)),
        icon: Icon(
          target.isCast ? Icons.cast_connected_rounded : Icons.cast_rounded,
          size: 24,
          color: Colors.white.withValues(alpha: target.isCast ? 1 : 0.88),
        ),
      ),
    );
  }
}

/// Shows cast messages and the question about stations. Call it from the build
/// method of a widget that is always there.
void listenCastMessages(BuildContext context, WidgetRef ref) {
  ref.listen(airPlayProbeProvider, (_, _) {});
  ref.listen(castControllerProvider.select((s) => s.notice), (_, notice) {
    if (notice == null) return;
    final l10n = context.l10n;
    showAppMessage(context, switch (notice.kind) {
      CastNoticeKind.connectFailed => l10n.castConnectFailed,
      CastNoticeKind.lost => l10n.castLost,
    }, severity: AppMessageSeverity.error);
  });
  ref.listen(castStationPromptProvider, (_, prompt) async {
    if (prompt == null) return;
    final l10n = context.l10n;
    final leave = await showAppConfirmDialog(
      context,
      title: l10n.castStationTitle,
      message: l10n.castStationMessage,
      confirmLabel: l10n.castStationConfirm,
      confirmButtonKey: const Key('cast_station_confirm'),
    );
    if (!context.mounted) return;
    // A newer question may have replaced this one.
    if (identical(ref.read(castStationPromptProvider), prompt)) {
      ref.read(castStationPromptProvider.notifier).answer(leave);
    }
  });
}

class CastSheetBody extends ConsumerStatefulWidget {
  const CastSheetBody({super.key});

  /// After this long without a TV, the sheet explains what to check. The
  /// search goes on.
  static const Duration searchHintDelay = Duration(seconds: 6);

  @override
  ConsumerState<CastSheetBody> createState() => _CastSheetBodyState();
}

class _CastSheetBodyState extends ConsumerState<CastSheetBody> {
  late final CastController _controller = ref.read(
    castControllerProvider.notifier,
  );
  Timer? _hintTimer;
  bool _showHint = false;

  @override
  void initState() {
    super.initState();
    _hintTimer = Timer(CastSheetBody.searchHintDelay, () {
      if (mounted) setState(() => _showHint = true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_controller.startSearch());
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    unawaited(Future.microtask(_controller.stopSearch));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(castControllerProvider);
    final target = ref.watch(playbackTargetProvider);
    final others = [
      for (final d in state.devices)
        if (d.id != state.device?.id) d,
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 14),
            child: Text(
              l10n.castSheetTitle,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          if (state.device case final device?) _buildCurrent(state, device),
          if (others.isNotEmpty)
            SettingsGroup(
              children: [
                for (final device in others)
                  SettingsTile(
                    key: ValueKey('cast_device_${device.id}'),
                    leadingIcon: Icons.tv_rounded,
                    title: device.name,
                    onTap: () => unawaited(_controller.connect(device)),
                  ),
              ],
            )
          else if (target.isPhone)
            _buildSearching(available: state.available != false),
          if (target.isPhone && defaultTargetPlatform == TargetPlatform.iOS)
            SettingsGroup(
              header: 'AirPlay check',
              children: [
                SettingsTile(
                  key: const Key('airplay_probe_route'),
                  leadingIcon: Icons.airplay_rounded,
                  title: 'AirPlay & Bluetooth devices',
                  onTap: () => unawaited(
                    ref.read(airPlayProbeProvider.notifier).openRoutePicker(),
                  ),
                ),
                SettingsTile(
                  key: const Key('airplay_probe_screen'),
                  leadingIcon: Icons.tv_rounded,
                  title: 'Lyrics screen on TV',
                  subtitle: ref.watch(airPlayProbeProvider)
                      ? 'Showing'
                      : 'Not showing (start Screen Mirroring)',
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCurrent(CastState state, CastDevice device) {
    final l10n = context.l10n;
    final target = ref.watch(playbackTargetProvider);
    return SettingsGroup(
      footer: target == PlaybackTarget.cast
          ? l10n.castLockHint(castMaxUpcoming)
          : null,
      children: [
        SettingsTile(
          key: const Key('cast_current_device'),
          leadingIcon: Icons.cast_connected_rounded,
          title: device.name,
          subtitle: switch (target) {
            PlaybackTarget.connecting => l10n.castConnecting,
            PlaybackTarget.reconnecting => l10n.castReconnecting,
            _ => l10n.castPlayingOn(device.name),
          },
        ),
        if (target == PlaybackTarget.cast)
          LyricsOffsetControl(
            keyPrefix: 'cast_offset',
            title: l10n.castLyricsTiming,
            valueMs: state.tvOffsetMs,
            sliderMinMs: CastController.minTvOffsetMs,
            sliderMaxMs: CastController.maxTvOffsetMs,
            minMs: CastController.minTvOffsetMs,
            maxMs: CastController.maxTvOffsetMs,
            onChanged: _controller.setTvOffsetMs,
            onAdjust: (delta) =>
                _controller.setTvOffsetMs(state.tvOffsetMs + delta),
            onReset: () => _controller.setTvOffsetMs(0),
          ),
        SettingsTile(
          key: const Key('cast_disconnect'),
          title: l10n.castDisconnect,
          destructive: true,
          onTap: () => unawaited(_controller.disconnect()),
        ),
      ],
    );
  }

  Widget _buildSearching({required bool available}) {
    final l10n = context.l10n;
    final isIos = defaultTargetPlatform == TargetPlatform.iOS;
    final style = TextStyle(
      fontSize: 13.5,
      height: 1.5,
      color: context.kotoneTheme.fg(0.70),
    );
    if (!available) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 20),
        child: Text(l10n.castUnavailable, style: style),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(l10n.castSearching, style: style)),
            ],
          ),
          if (_showHint) ...[
            const SizedBox(height: 12),
            Text(
              l10n.castNotFound,
              key: const Key('cast_not_found'),
              style: style,
            ),
            if (isIos) ...[
              const SizedBox(height: 8),
              Text(l10n.castLocalNetworkHint, style: style),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const Key('cast_open_settings'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: () =>
                      unawaited(launchUrl(Uri.parse('app-settings:'))),
                  child: Text(l10n.castOpenSettings),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
