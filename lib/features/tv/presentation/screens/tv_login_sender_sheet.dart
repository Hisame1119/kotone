import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../core/app_message.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../settings/presentation/sheet/sheet_route.dart';
import '../../auth/tv_login_discovery.dart';
import '../../auth/tv_login_link.dart';
import '../../auth/tv_login_providers.dart';

/// Opens the phone-side sheet to sign in to a Kotone Google TV app over LAN.
Future<void> showTvLoginSenderSheet(
  BuildContext context, {
  TvLoginDeepLink? initialTarget,
}) {
  return showStackedSheet<void>(
    context,
    builder: (_) => TvLoginSenderSheet(initialTarget: initialTarget),
  );
}

/// Phone-side sheet for sending YouTube Music credentials to a Google TV over
/// the same Wi-Fi via RFC 9382 SPAKE2 mutual authentication.
class TvLoginSenderSheet extends ConsumerStatefulWidget {
  const TvLoginSenderSheet({super.key, this.initialTarget});

  final TvLoginDeepLink? initialTarget;

  @override
  ConsumerState<TvLoginSenderSheet> createState() => _TvLoginSenderSheetState();
}

class _TvLoginSenderSheetState extends ConsumerState<TvLoginSenderSheet> {
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();

  List<DiscoveredTvLoginDevice> _devices = const [];
  String? _expectedSessionId;
  bool _scanning = false;
  bool _sending = false;
  bool _sentSuccess = false;
  AppMessage? _errorMessage;

  @override
  void initState() {
    super.initState();
    final target = widget.initialTarget;
    if (target != null) {
      _addressController.text = '${target.host}:${target.port}';
      _expectedSessionId = target.sessionId;
    } else if (supportsLanBroadcastDiscovery) {
      unawaited(_scanLan());
    }
  }

  @override
  void dispose() {
    _addressController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _scanLan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final scanner = ref.read(tvLoginDiscoveryScannerProvider);
      final found = await scanner.scan();
      if (!mounted) return;
      setState(() {
        _devices = found;
        if (_addressController.text.trim().isEmpty && found.length == 1) {
          _addressController.text = found.first.addressLabel;
          _expectedSessionId = found.first.sessionId;
        }
      });
    } finally {
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  ({String host, int port})? _parseAddress(String raw) {
    final trimmed = raw.trim();
    final colon = trimmed.lastIndexOf(':');
    if (colon <= 0 || colon >= trimmed.length - 1) return null;
    final host = trimmed.substring(0, colon).trim();
    final port = int.tryParse(trimmed.substring(colon + 1).trim());
    if (port == null || port < 1 || port > 65535) return null;
    if (tryParseAllowedPrivateIpv4(host, allowLoopback: true) == null) {
      return null;
    }
    return (host: host, port: port);
  }

  Future<void> _submit() async {
    if (_sending) return;
    final authState = ref.read(authControllerProvider);
    final creds = authState.credentials;
    if (!authState.isSignedIn || creds == null || creds.isServerManaged) {
      setState(() {
        _errorMessage = const AppMessage(AppMessageKind.tvLoginNotSignedIn);
      });
      return;
    }

    final parsed = _parseAddress(_addressController.text);
    if (parsed == null) {
      setState(() {
        _errorMessage = const AppMessage(AppMessageKind.tvLoginInvalidAddress);
      });
      return;
    }

    setState(() {
      _sending = true;
      _sentSuccess = false;
      _errorMessage = null;
    });

    final client = ref.read(tvLoginClientProvider);
    final result = await client.sendCredentials(
      host: parsed.host,
      port: parsed.port,
      pin: _pinController.text,
      rawCookieHeader: creds.rawCookie,
      expectedSessionId: _expectedSessionId,
    );

    if (!mounted) return;
    setState(() {
      _sending = false;
      _sentSuccess = result.isSuccess;
      _errorMessage = result.errorMessage;
    });
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final authState = ref.watch(authControllerProvider);
    final canSend =
        authState.isSignedIn &&
        authState.credentials != null &&
        !authState.credentials!.isServerManaged;

    return StackedSheetPage(
      title: l10n.tvLoginSenderTitle,
      actions: [
        if (canSend && !_sentSuccess)
          FilledButton.icon(
            key: const Key('tv_login_sender_submit_btn'),
            style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: _sending ? null : () => unawaited(_submit()),
            icon: _sending
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded, size: 18),
            label: Text(l10n.tvLoginSenderSendButton),
          ),
      ],
      children: [
        if (!canSend)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: surface.cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: surface.hairline(0.14)),
            ),
            child: Text(
              l10n.msgTvLoginNotSignedIn,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: surface.fg(0.85),
              ),
            ),
          )
        else if (_sentSuccess)
          Container(
            key: const Key('tv_login_sender_success'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: surface.successColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: surface.successColor.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: surface.successColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.tvLoginSenderSuccess,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: surface.foreground,
                    ),
                  ),
                ),
              ],
            ),
          )
        else ...[
          Text(
            supportsLanBroadcastDiscovery
                ? l10n.tvLoginSenderDescription
                : l10n.tvLoginSenderDescriptionManual,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.5,
              color: surface.fg(0.76),
            ),
          ),
          if (supportsLanBroadcastDiscovery) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.tvLoginSenderNearbySection,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: surface.fg(0.70),
                    ),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                  onPressed: _scanning ? null : () => unawaited(_scanLan()),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l10n.commonRefresh),
                ),
              ],
            ),
            if (_scanning)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: LinearProgressIndicator(),
              )
            else if (_devices.isNotEmpty)
              SettingsGroup(
                children: [
                  for (final dev in _devices)
                    SettingsTile(
                      leadingIcon: Icons.tv_rounded,
                      title: dev.deviceName,
                      subtitle: dev.addressLabel,
                      onTap: () {
                        setState(() {
                          _addressController.text = dev.addressLabel;
                          _expectedSessionId = dev.sessionId;
                        });
                      },
                    ),
                ],
              ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('tv_login_sender_address_field'),
            controller: _addressController,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: l10n.tvLoginSenderAddressLabel,
              hintText: '192.168.1.10:45762',
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => _expectedSessionId = null,
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('tv_login_sender_pin_field'),
            controller: _pinController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: l10n.tvLoginCodeLabel,
              hintText: '000000',
              border: const OutlineInputBorder(),
            ),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 10),
            Text(
              l10n.resolveAppMessage(_errorMessage!),
              key: const Key('tv_login_sender_error'),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: surface.errorColor,
              ),
            ),
          ],
        ],
      ],
    );
  }
}
