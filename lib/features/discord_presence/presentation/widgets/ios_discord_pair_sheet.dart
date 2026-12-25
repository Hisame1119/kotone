import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../core/app_message.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../../settings/presentation/sheet/sheet_route.dart';
import '../../domain/ios_discord_relay_models.dart';
import '../providers/ios_discord_relay_provider.dart';

/// Opens the iOS-to-PC Discord Presence pairing sheet.
///
/// When [initialCode] is supplied (e.g. from a `kotone://app/discord-pair` deep
/// link), the field is prefilled but never submitted automatically; the user
/// must explicitly tap the Pair button (A2).
Future<bool?> showIosDiscordPairSheet(
  BuildContext context, {
  String? initialCode,
}) {
  return showStackedSheet<bool>(
    context,
    builder: (_) => IosDiscordPairSheet(initialCode: initialCode),
  );
}

class IosDiscordPairSheet extends ConsumerStatefulWidget {
  const IosDiscordPairSheet({super.key, this.initialCode});

  final String? initialCode;

  @override
  ConsumerState<IosDiscordPairSheet> createState() =>
      _IosDiscordPairSheetState();
}

class _IosDiscordPairSheetState extends ConsumerState<IosDiscordPairSheet> {
  final TextEditingController _codeController = TextEditingController();
  bool _submitting = false;
  AppMessage? _errorMessage;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCode;
    if (initial != null && initial.trim().isNotEmpty) {
      final parsed = IosDiscordPairingCode.tryParse(initial);
      _codeController.text = parsed?.formatted ?? initial.trim();
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final raw = _codeController.text;
    if (IosDiscordPairingCode.tryParse(raw) == null) {
      setState(() {
        _errorMessage = const AppMessage(AppMessageKind.discordPairInvalidCode);
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    final error = await ref
        .read(iosDiscordRelayControllerProvider.notifier)
        .pairWithCode(raw);

    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _submitting = false;
      _errorMessage = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;

    return StackedSheetPage(
      key: const Key('ios_discord_pair_sheet'),
      title: l10n.settingsIosDiscordPairTitle,
      actions: [
        TextButton(
          key: const Key('ios_discord_pair_cancel_btn'),
          style: TextButton.styleFrom(
            minimumSize: const Size(kMinTapTarget, kMinTapTarget),
          ),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton.icon(
          key: const Key('ios_discord_pair_submit_btn'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(kMinTapTarget, kMinTapTarget),
          ),
          onPressed: _submitting ? null : () => unawaited(_submit()),
          icon: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.link_rounded, size: 18),
          label: Text(l10n.iosDiscordPairSubmitButton),
        ),
      ],
      children: [
        Text(
          l10n.iosDiscordPairSheetDescription,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.5,
            color: surface.fg(0.76),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('ios_discord_pair_code_field'),
          controller: _codeController,
          enabled: !_submitting,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          maxLength: 9,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\-\s]')),
          ],
          onSubmitted: (_) => unawaited(_submit()),
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
          ),
          decoration: InputDecoration(
            labelText: l10n.iosDiscordPairCodeLabel,
            hintText: 'ABCD-2345',
            border: const OutlineInputBorder(),
            counterText: '',
          ),
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          AppInlineMessageBanner(
            textKey: const Key('ios_discord_pair_error'),
            severity: AppMessageSeverity.error,
            message: l10n.resolveAppMessage(_errorMessage!),
            maxLines: 3,
          ),
        ],
      ],
    );
  }
}
