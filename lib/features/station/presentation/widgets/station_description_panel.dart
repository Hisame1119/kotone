import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../l10n/app_l10n.dart';
import '../controllers/station_live_chat_controller.dart';

/// Lower panel displayed beneath the 16:9 station video after closing the live
/// chat sheet. Shows the plain-text YouTube stream description with an entry
/// button to reopen live chat.
class StationDescriptionPanel extends ConsumerWidget {
  const StationDescriptionPanel({super.key, required this.onOpenLiveChat});

  final VoidCallback onOpenLiveChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final descState = ref.watch(stationDescriptionControllerProvider);
    final l10n = context.l10n;
    final surface = context.kotoneTheme;

    return DecoratedBox(
      key: const Key('station_description_panel'),
      decoration: BoxDecoration(
        color: const Color(0xEB10111A),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final maxButtonWidth = math.max(
                    kMinTapTarget,
                    constraints.maxWidth * 0.65,
                  );
                  return Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.stationDescriptionTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        container: true,
                        button: true,
                        label: l10n.stationOpenLiveChat,
                        excludeSemantics: true,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: kMinTapTarget,
                            minWidth: kMinTapTarget,
                            maxWidth: maxButtonWidth,
                          ),
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              key: const Key('station_reopen_chat_btn'),
                              borderRadius: BorderRadius.circular(999),
                              onTap: onOpenLiveChat,
                              child: Center(
                                widthFactor: 1.0,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.18,
                                      ),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.chat_bubble_outline_rounded,
                                          size: 16,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            l10n.stationOpenLiveChat,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: Colors.white.withValues(alpha: 0.08),
            ),
            Expanded(child: _buildBody(context, ref, descState, surface)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    StationDescriptionState descState,
    KotoneSurfaceTheme surface,
  ) {
    final l10n = context.l10n;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 16.0;

    if (descState.status == StationDescriptionStatus.loading) {
      return Center(
        key: const Key('station_description_loading'),
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.menuLoading,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (descState.status == StationDescriptionStatus.error) {
      return Center(
        key: const Key('station_description_error'),
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 16, 24, bottomPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off_rounded, size: 30, color: surface.errorColor),
              const SizedBox(height: 10),
              Text(
                l10n.errorNetwork,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: Colors.white.withValues(alpha: 0.80),
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kMinTapTarget),
                child: FilledButton.tonal(
                  key: const Key('station_description_retry_btn'),
                  onPressed: () => unawaited(
                    ref
                        .read(stationDescriptionControllerProvider.notifier)
                        .retry(),
                  ),
                  child: Text(l10n.commonRetry),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final text = descState.description;
    if (descState.status != StationDescriptionStatus.ready ||
        text == null ||
        text.isEmpty) {
      return Center(
        key: const Key('station_description_empty'),
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 16, 24, bottomPad),
          child: Text(
            l10n.stationDescriptionEmpty,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      key: const Key('station_description_scroll'),
      padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: Text(
          text,
          key: const Key('station_description_text'),
          style: TextStyle(
            fontSize: 14,
            height: 1.5,
            color: Colors.white.withValues(alpha: 0.88),
          ),
        ),
      ),
    );
  }
}
