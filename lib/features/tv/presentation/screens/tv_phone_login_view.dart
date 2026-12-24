import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../core/app_message.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../auth/tv_login_discovery.dart';
import '../../auth/tv_login_link.dart';
import '../../auth/tv_login_server.dart';
import '../widgets/tv_focusable.dart';
import '../widgets/tv_qr_code.dart';

/// Google TV pairing screen that lets the user sign in from Kotone on their
/// phone over the same Wi-Fi without typing on the TV remote.
class TvPhoneLoginView extends ConsumerStatefulWidget {
  const TvPhoneLoginView({
    super.key,
    required this.onCompleted,
    required this.onCancel,
  });

  final VoidCallback onCompleted;
  final VoidCallback onCancel;

  @override
  ConsumerState<TvPhoneLoginView> createState() => _TvPhoneLoginViewState();
}

class _TvPhoneLoginViewState extends ConsumerState<TvPhoneLoginView> {
  TvLoginServer? _server;
  StreamSubscription<TvLoginServerEvent>? _eventSub;
  Timer? _countdownTimer;

  String? _lanIp;
  int _remainingSeconds = 0;
  bool _starting = true;
  bool _completed = false;
  AppMessage? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_startNewSession());
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    unawaited(_eventSub?.cancel());
    unawaited(_server?.stop());
    super.dispose();
  }

  Future<void> _startNewSession() async {
    _countdownTimer?.cancel();
    await _eventSub?.cancel();
    await _server?.stop();
    _server = null;

    if (!mounted) return;
    setState(() {
      _starting = true;
      _completed = false;
      _errorMessage = null;
    });

    try {
      final platform = ref.read(tvPlatformServiceProvider);
      final deviceName = await platform.getDeviceName();
      final lanIp = await resolveLocalLanIpv4();

      final server = TvLoginServer(
        deviceName: deviceName,
        onCredentialsReceived: (rawCookie) async {
          return ref
              .read(authControllerProvider.notifier)
              .signInWithCookieHeader(rawCookie);
        },
      );
      await server.start();
      if (!mounted) {
        await server.stop();
        return;
      }

      _server = server;
      _lanIp = lanIp;
      _eventSub = server.events.listen(_onServerEvent);
      _updateCountdown();
      _countdownTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _updateCountdown(),
      );

      setState(() {
        _starting = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _errorMessage = const AppMessage(
          AppMessageKind.tvLoginServerStartFailed,
        );
      });
    }
  }

  void _onServerEvent(TvLoginServerEvent event) {
    if (!mounted) return;
    switch (event) {
      case TvLoginServerEvent.completed:
        _countdownTimer?.cancel();
        setState(() {
          _completed = true;
          _errorMessage = null;
        });
        Future<void>.delayed(const Duration(milliseconds: 900), () {
          if (mounted) widget.onCompleted();
        });
      case TvLoginServerEvent.expired:
        _countdownTimer?.cancel();
        setState(() {
          _remainingSeconds = 0;
          _errorMessage = const AppMessage(
            AppMessageKind.tvLoginSessionExpired,
          );
        });
      case TvLoginServerEvent.lockedOut:
        _countdownTimer?.cancel();
        setState(() {
          _remainingSeconds = 0;
          _errorMessage = const AppMessage(
            AppMessageKind.tvLoginTooManyAttempts,
          );
        });
      case TvLoginServerEvent.stopped:
        break;
    }
  }

  void _updateCountdown() {
    final server = _server;
    if (server == null || !mounted) return;
    final remaining = server.expiresAt
        .difference(DateTime.now())
        .inSeconds
        .clamp(0, 3600);
    if (remaining != _remainingSeconds) {
      setState(() => _remainingSeconds = remaining);
    }
  }

  String _formatCountdown(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String _formatPin(String pin) {
    if (pin.length != 6) return pin;
    return '${pin.substring(0, 3)} ${pin.substring(3)}';
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final server = _server;
    final qrPayload = (server != null && _lanIp != null && server.port > 0)
        ? TvLoginDeepLink(
            host: _lanIp!,
            port: server.port,
            sessionId: server.sessionId,
          ).toUriString()
        : null;

    return SingleChildScrollView(
      key: const Key('tv_phone_login_view'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TvActionButton(
                key: const Key('tv_phone_login_cancel_btn'),
                icon: Icons.arrow_back_rounded,
                label: l10n.commonCancel,
                onPressed: widget.onCancel,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  l10n.tvLoginTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: surface.foreground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            l10n.tvLoginInstructions,
            style: TextStyle(
              fontSize: 16,
              height: 1.5,
              color: surface.fg(0.82),
            ),
          ),
          const SizedBox(height: 24),
          if (_starting)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(40),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_completed)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: surface.successColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: surface.successColor.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 36,
                    color: surface.successColor,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      l10n.accountSignInSuccess,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: surface.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Wrap(
              spacing: 28,
              runSpacing: 20,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (qrPayload != null)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TvQrCode(data: qrPayload, size: 220),
                      const SizedBox(height: 10),
                      Text(
                        l10n.tvLoginScanQrHint,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: surface.fg(0.72),
                        ),
                      ),
                    ],
                  ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (server != null && server.isRunning) ...[
                        Text(
                          l10n.tvLoginCodeLabel,
                          style: TextStyle(
                            fontSize: 15,
                            color: surface.fg(0.70),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Container(
                            key: const Key('tv_phone_login_pin'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: surface.elevatedBg,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: surface.hairline(0.18)),
                            ),
                            child: Text(
                              _formatPin(server.pin),
                              style: TextStyle(
                                fontSize: 40,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 6,
                                color: surface.foreground,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l10n.tvLoginExpiresIn(
                            _formatCountdown(_remainingSeconds),
                          ),
                          style: TextStyle(
                            fontSize: 14.5,
                            color: surface.fg(0.72),
                          ),
                        ),
                        if (_lanIp != null && server.port > 0) ...[
                          const SizedBox(height: 8),
                          // Documented non-error UI exception: show local
                          // private IPv4:port as manual fallback when UDP
                          // discovery or QR scanning is unavailable.
                          Text(
                            l10n.tvLoginManualAddressLabel(
                              '$_lanIp:${server.port}',
                            ),
                            style: TextStyle(
                              fontSize: 14,
                              color: surface.fg(0.65),
                            ),
                          ),
                        ],
                      ],
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          l10n.resolveAppMessage(_errorMessage!),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: surface.errorColor,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      TvActionButton(
                        key: const Key('tv_phone_login_regenerate_btn'),
                        autofocus: true,
                        primary: true,
                        icon: Icons.refresh_rounded,
                        label: l10n.tvLoginRegenerateCode,
                        onPressed: () => unawaited(_startNewSession()),
                      ),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
