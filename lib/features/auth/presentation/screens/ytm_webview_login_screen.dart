import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('YouTube Music アカウントと連携しました')),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('YouTube Music アカウントと連携しました')),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('SAPISID または __Secure-3PAPISID を含む Cookie を入力してください'),
        ),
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
      final err =
          ref.read(authControllerProvider).errorMessage ?? 'ログインに失敗しました';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Widget _buildPcLoginSection(BuildContext context) {
    final surface = context.kotoneTheme;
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
                  'PC ブラウザで Google ログイン（かんたん連携）',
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
            'PC 上に公式の Google ログイン画面を開き、ログイン完了後に認証を自動連携します（iPhone / PC 両方で同期されます）。',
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
                      '連携済み: ${_serverStatus.accountName?.isNotEmpty == true ? _serverStatus.accountName! : 'YouTube Music'}',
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
                    child: const Text('完了'),
                  ),
                ],
              ),
            ),
          ],
          if (msg != null && msg.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              msg,
              style: TextStyle(fontSize: 12, color: accentColor, height: 1.4),
            ),
          ],
          const SizedBox(height: 14),
          AnimatedSize(
            duration: AppMotion.fast,
            curve: AppMotion.standard,
            alignment: Alignment.topLeft,
            child: SmoothContentSwitcher(
              duration: AppMotion.fast,
              beginOffset: const Offset(0, 0.04),
              alignment: Alignment.centerLeft,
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
                        const Text(
                          'ログイン完了を待機中...',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _refreshServerStatus,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('今すぐ再確認'),
                        ),
                        TextButton(
                          onPressed: _cancelPcLogin,
                          child: const Text('キャンセル'),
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
                            ? 'PC で別アカウントにログインし直す'
                            : 'PC で Google ログイン画面を開く',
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
              'Cookie を使ったログイン手順',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: surface.foreground,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '1. ブラウザで https://music.youtube.com にログインします。\n'
              '2. 開発者ツールの Network タブで任意のリクエスト（例: browse）を開き、Cookie ヘッダ値全体をコピーします。\n'
              '3. 下の欄へ貼り付けて「連携する」を押します（SAPISID と認証 Cookie が安全に保存されます）。',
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
          labelText: 'YouTube Music Cookie ヘッダ',
          hintText: 'SAPISID=...; __Secure-3PAPISID=...; SID=...',
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            tooltip: _obscure ? '表示する' : '隠す',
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
          Text(
            parsed != null
                ? 'SAPISID を検出しました'
                : 'SAPISID / __Secure-3PAPISID を待機中',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: parsed != null ? okColor : surface.fg(0.60)),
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
        label: const Text('YouTube Music と連携する'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final parsed = YtmAuthCredentials.parseFromCookieHeader(
      _cookieController.text,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('YouTube Music アカウント連携')),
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
                  title: const Text(
                    '上級者向け: Cookie ヘッダを手動貼り付け',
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
