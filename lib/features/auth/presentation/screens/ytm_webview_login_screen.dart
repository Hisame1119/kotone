import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../data/web_server_auth_client.dart';
import '../../domain/auth_models.dart';
import '../providers/auth_providers.dart';
import 'ytm_webview_login_stub.dart'
    if (dart.library.io) 'ytm_webview_login_io.dart';

/// Google / YouTube Music アカウントログイン画面。
///
/// iOS / Android 実機ではアプリ内 WebView からログインして Cookie を取得し、
/// Web / デスクトップ環境では PC ブラウザ連携ログインおよび Cookie 手動設定を表示する。
class YtmWebViewLoginScreen extends StatelessWidget {
  const YtmWebViewLoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (isWebRuntime) {
      return ColoredBox(color: context.kotoneTheme.scaffoldBg);
    }
    return buildPlatformLoginScreen(context);
  }
}

/// Web / デスクトップおよびフォールバック向けのログイン画面本体。
class YtmManualCookieLoginBody extends ConsumerStatefulWidget {
  const YtmManualCookieLoginBody({super.key});

  @override
  ConsumerState<YtmManualCookieLoginBody> createState() =>
      _YtmManualCookieLoginBodyState();
}

class _YtmManualCookieLoginBodyState
    extends ConsumerState<YtmManualCookieLoginBody> {
  final TextEditingController _cookieController = TextEditingController();
  Timer? _pollTimer;
  WebServerAuthStatus _serverStatus = WebServerAuthStatus.unavailable;
  bool _checkingServer = true;
  bool _startingPcLogin = false;
  bool _awaitingPcLogin = false;
  bool _obscure = true;
  bool _submittingCookie = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshServerStatus());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _cookieController.dispose();
    super.dispose();
  }

  void _ensurePolling() {
    if (_pollTimer?.isActive ?? false) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted) {
        _pollTimer?.cancel();
        return;
      }
      unawaited(_refreshServerStatus());
    });
  }

  Future<void> _refreshServerStatus() async {
    final prevSignedIn = _serverStatus.signedIn;
    final status = await ref
        .read(authControllerProvider.notifier)
        .refreshServerSession();
    if (!mounted) return;

    setState(() {
      _checkingServer = false;
      _serverStatus = status;
    });

    if (status.pcLoginRunning) {
      _ensurePolling();
    } else {
      _pollTimer?.cancel();
    }

    if (_awaitingPcLogin &&
        status.signedIn &&
        (!prevSignedIn || status.pcLoginStatus == 'completed')) {
      _awaitingPcLogin = false;
      showAppMessage(
        context,
        context.l10n.accountSignInSuccess,
        severity: AppMessageSeverity.success,
      );
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    }
  }

  Future<void> _startPcLogin() async {
    if (_startingPcLogin) return;
    setState(() {
      _startingPcLogin = true;
      _awaitingPcLogin = true;
    });
    final status = await ref
        .read(authControllerProvider.notifier)
        .startPcBrowserLogin();
    if (!mounted) return;

    setState(() {
      _startingPcLogin = false;
      _serverStatus = status;
    });

    if (status.pcLoginRunning) {
      _ensurePolling();
    } else if (status.signedIn && status.pcLoginStatus == 'completed') {
      _awaitingPcLogin = false;
      await ref.read(authControllerProvider.notifier).refreshServerSession();
      if (!mounted) return;
      showAppMessage(
        context,
        context.l10n.accountSignInSuccess,
        severity: AppMessageSeverity.success,
      );
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    }
  }

  Future<void> _cancelPcLogin() async {
    _pollTimer?.cancel();
    _awaitingPcLogin = false;
    final status = await ref
        .read(authControllerProvider.notifier)
        .cancelPcBrowserLogin();
    if (!mounted) return;
    setState(() {
      _serverStatus = status;
    });
  }

  Future<void> _submitManualCookie() async {
    if (_submittingCookie) return;
    final raw = _cookieController.text.trim();
    if (YtmAuthCredentials.parseFromCookieHeader(raw) == null) {
      showAppMessage(
        context,
        context.l10n.authCookieInputRequired,
        severity: AppMessageSeverity.warning,
      );
      return;
    }

    setState(() => _submittingCookie = true);
    final ok = await ref
        .read(authControllerProvider.notifier)
        .signInWithCookieHeader(raw);
    if (!mounted) return;
    setState(() => _submittingCookie = false);
    if (ok) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } else {
      final errorMessage = ref.read(authControllerProvider).errorMessage;
      final err = errorMessage != null
          ? context.l10n.resolveAppMessage(errorMessage)
          : context.l10n.authLoginFailed;
      showAppMessage(context, err, severity: AppMessageSeverity.error);
    }
  }

  Widget _buildPcLoginSection(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final running = _serverStatus.pcLoginRunning;
    final status = _serverStatus.pcLoginStatus;
    final msg = _serverStatus.pcLoginMessage;

    Color accentColor = surface.fg(0.70);
    if (status == 'completed' || _serverStatus.signedIn) {
      accentColor = surface.isDark
          ? const Color(0xFF4ADE80)
          : const Color(0xFF15803D);
    } else if (status == 'running') {
      accentColor = surface.isDark
          ? const Color(0xFF60A5FA)
          : const Color(0xFF1D4ED8);
    } else if (status == 'error' || status == 'cancelled') {
      accentColor = surface.isDark
          ? const Color(0xFFF87171)
          : const Color(0xFFDC2626);
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surface.fill(0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: surface.hairline(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.desktop_windows_rounded,
                size: 20,
                color: surface.foreground,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.authPcLoginTitle,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: surface.foreground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l10n.authPcLoginDescription,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: surface.fg(0.78), height: 1.45),
          ),
          if (_serverStatus.signedIn) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF4ADE80).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF4ADE80).withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: surface.isDark
                        ? const Color(0xFF4ADE80)
                        : const Color(0xFF15803D),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.authConnectedAs(
                        _serverStatus.accountName?.isNotEmpty == true
                            ? _serverStatus.accountName!
                            : 'YouTube Music',
                      ),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: surface.foreground,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop(true);
                      }
                    },
                    child: Text(l10n.commonDone),
                  ),
                ],
              ),
            ),
          ],
          if (msg != null) ...[
            const SizedBox(height: 10),
            Text(
              l10n.resolveAppMessage(msg),
              style: TextStyle(fontSize: 12, color: accentColor, height: 1.4),
            ),
          ],
          const SizedBox(height: 14),
          AnimatedSize(
            duration: AppMotion.fast,
            curve: AppMotion.standard,
            alignment: AlignmentDirectional.topStart,
            child: SmoothContentSwitcher(
              duration: AppMotion.fast,
              beginOffset: const Offset(0, 0.04),
              alignment: AlignmentDirectional.centerStart,
              child: running
                  ? Wrap(
                      key: const ValueKey('pc_login_running'),
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        Text(
                          l10n.authPcLoginWaiting,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _refreshServerStatus,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(l10n.authCheckAgainNow),
                        ),
                        TextButton(
                          onPressed: _cancelPcLogin,
                          child: Text(l10n.commonCancel),
                        ),
                      ],
                    )
                  : FilledButton.icon(
                      key: const ValueKey('pc_login_idle'),
                      onPressed: _startingPcLogin ? null : _startPcLogin,
                      icon: _startingPcLogin
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.open_in_new_rounded, size: 18),
                      label: Text(
                        _serverStatus.signedIn
                            ? l10n.authPcLoginDifferentAccount
                            : l10n.authPcLoginOpen,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildManualCookieChildren(
    BuildContext context,
    YtmAuthCredentials? parsed,
  ) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final okColor = surface.isDark
        ? const Color(0xFF4ADE80)
        : const Color(0xFF15803D);
    return [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: surface.fill(0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: surface.hairline(0.10)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.authCookieStepsTitle,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: surface.foreground,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.authCookieSteps,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: surface.fg(0.78), height: 1.5),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _cookieController,
        obscureText: _obscure,
        maxLines: _obscure ? 1 : 4,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: l10n.authCookieHeaderLabel,
          hintText: 'SAPISID=...; __Secure-3PAPISID=...; SID=...',
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            tooltip: _obscure ? l10n.authShow : l10n.authHide,
            onPressed: () => setState(() => _obscure = !_obscure),
            icon: Icon(
              _obscure
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Icon(
            parsed != null
                ? Icons.check_circle_rounded
                : Icons.info_outline_rounded,
            size: 16,
            color: parsed != null ? okColor : surface.fg(0.56),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              parsed != null
                  ? l10n.authSapisidDetected
                  : l10n.authSapisidWaiting,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: parsed != null ? okColor : surface.fg(0.60),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: (_submittingCookie || parsed == null)
            ? null
            : _submitManualCookie,
        icon: _submittingCookie
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.login_rounded),
        label: Text(l10n.authConnectYtm),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final parsed = YtmAuthCredentials.parseFromCookieHeader(
      _cookieController.text,
    );

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.authYtmAccountLinkTitle)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_checkingServer)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_serverStatus.available) ...[
            _buildPcLoginSection(context),
            const SizedBox(height: 16),
            Material(
              color: context.kotoneTheme.cardBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: context.kotoneTheme.hairline(0.10)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  title: Text(
                    context.l10n.authCookieManualAdvanced,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _buildManualCookieChildren(context, parsed),
                    ),
                  ],
                ),
              ),
            ),
          ] else
            ..._buildManualCookieChildren(context, parsed),
        ],
      ),
    );
  }
}
