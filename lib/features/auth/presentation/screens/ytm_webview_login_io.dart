import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../domain/auth_models.dart';
import '../providers/auth_providers.dart';
import 'ytm_webview_login_screen.dart';

Widget buildPlatformLoginScreen(BuildContext context) {
  final useNativeWebView =
      !Platform.environment.containsKey('FLUTTER_TEST') &&
      (Platform.isIOS || Platform.isAndroid);
  if (!useNativeWebView) {
    return const YtmManualCookieLoginBody();
  }
  return const _NativeYtmWebViewLoginPage();
}

class _NativeYtmWebViewLoginPage extends ConsumerStatefulWidget {
  const _NativeYtmWebViewLoginPage();

  @override
  ConsumerState<_NativeYtmWebViewLoginPage> createState() =>
      _NativeYtmWebViewLoginPageState();
}

class _NativeYtmWebViewLoginPageState
    extends ConsumerState<_NativeYtmWebViewLoginPage> {
  static const MethodChannel _cookieChannel = MethodChannel(
    'ytm_lyrics_ios/wkwebview_cookies',
  );
  static final Uri _loginUri = Uri.parse(
    'https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F',
  );
  static const String _iosSafariUserAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_3_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1';

  late final WebViewController _webController;
  double _progress = 0.0;
  bool _finishing = false;
  bool _manualFallback = false;
  bool _completingLogin = false;
  bool _popped = false;
  Timer? _completingFallbackTimer;
  Timer? _rapidPollTimer;

  bool _isYtmDestination(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'music.youtube.com' || host.endsWith('.music.youtube.com');
  }

  void _beginCompletingOverlay() {
    if (!mounted || _popped) return;
    if (!_completingLogin) {
      setState(() => _completingLogin = true);
    }
    _completingFallbackTimer?.cancel();
    _completingFallbackTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || _popped || _finishing) return;
      if (_completingLogin) {
        setState(() => _completingLogin = false);
      }
    });
  }

  void _scheduleRapidCookiePoll() {
    _rapidPollTimer?.cancel();
    var attempts = 0;
    const delays = [120, 350, 700];
    void runNext() {
      if (!mounted || _popped || attempts >= delays.length) return;
      final waitMs = delays[attempts++];
      _rapidPollTimer = Timer(Duration(milliseconds: waitMs), () async {
        if (!mounted || _popped) return;
        await _tryCaptureCookies(silent: true);
        if (mounted && !_popped) {
          runNext();
        }
      });
    }

    runNext();
  }

  @override
  void dispose() {
    _completingFallbackTimer?.cancel();
    _rapidPollTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _webController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) {
              setState(() => _progress = p / 100.0);
            }
          },
          onNavigationRequest: (NavigationRequest request) async {
            if (request.isMainFrame && _isYtmDestination(request.url)) {
              if (_popped) {
                return NavigationDecision.prevent;
              }
              _beginCompletingOverlay();
              final nativeCookies = await _readNativeYouTubeCookies();
              if (!mounted || _popped) {
                return NavigationDecision.prevent;
              }
              if (nativeCookies != null &&
                  YtmAuthCredentials.parseFromCookieHeader(nativeCookies) !=
                      null) {
                unawaited(_completeSignIn(nativeCookies));
                return NavigationDecision.prevent;
              }
              _scheduleRapidCookiePoll();
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (url) {
            if (_isYtmDestination(url)) {
              _beginCompletingOverlay();
              unawaited(_tryCaptureCookies(silent: true));
            }
          },
          onPageFinished: (url) {
            if (_isYtmDestination(url)) {
              unawaited(_tryCaptureCookies(silent: true));
            }
          },
        ),
      );
    unawaited(_initializeWebView());
  }

  Future<void> _initializeWebView() async {
    if (Platform.isIOS) {
      await _webController.setUserAgent(_iosSafariUserAgent);
    }
    if (!mounted) return;
    await _webController.loadRequest(_loginUri);
  }

  Future<String?> _readNativeYouTubeCookies() async {
    if (!Platform.isIOS && !Platform.isAndroid) return null;
    try {
      return await _cookieChannel.invokeMethod<String>('getYouTubeCookies');
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readCombinedCookies() async {
    final nativeCookies = await _readNativeYouTubeCookies();

    String? jsCookies;
    try {
      final result = await _webController.runJavaScriptReturningResult(
        'document.cookie',
      );
      jsCookies = result.toString();
    } catch (_) {}

    if (nativeCookies != null &&
        YtmAuthCredentials.parseFromCookieHeader(nativeCookies) != null) {
      return nativeCookies;
    }
    if (jsCookies != null &&
        YtmAuthCredentials.parseFromCookieHeader(jsCookies) != null) {
      return jsCookies;
    }
    return nativeCookies ?? jsCookies;
  }

  Future<void> _completeSignIn(String rawCookies) async {
    if (_finishing || _popped) return;
    _finishing = true;
    try {
      final ok = await ref
          .read(authControllerProvider.notifier)
          .signInWithCookieHeader(rawCookies);
      if (!mounted || _popped) return;
      if (ok) {
        _popped = true;
        _completingFallbackTimer?.cancel();
        _rapidPollTimer?.cancel();
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop(true);
        }
      } else {
        setState(() => _completingLogin = false);
      }
    } finally {
      _finishing = false;
    }
  }

  Future<void> _tryCaptureCookies({required bool silent}) async {
    if (_finishing || _popped) return;
    final rawCookies = await _readCombinedCookies();
    if (!mounted || _popped) return;
    if (rawCookies == null ||
        YtmAuthCredentials.parseFromCookieHeader(rawCookies) == null) {
      if (!silent) {
        showAppMessage(
          context,
          context.l10n.authLoginIncomplete,
          severity: AppMessageSeverity.warning,
        );
      }
      return;
    }

    await _completeSignIn(rawCookies);
  }

  @override
  Widget build(BuildContext context) {
    return SmoothContentSwitcher(
      alignment: Alignment.topCenter,
      child: _manualFallback
          ? const YtmManualCookieLoginBody(key: ValueKey('manual_cookie_login'))
          : Scaffold(
              key: const ValueKey('webview_login'),
              appBar: AppBar(
                title: Text(context.l10n.accountSignInGoogle),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => _manualFallback = true),
                    child: Text(context.l10n.authCookieManualEntry),
                  ),
                  FilledButton(
                    onPressed: () =>
                        unawaited(_tryCaptureCookies(silent: false)),
                    child: Text(context.l10n.commonDone),
                  ),
                  const SizedBox(width: 8),
                ],
                bottom: _progress > 0 && _progress < 1
                    ? PreferredSize(
                        preferredSize: const Size.fromHeight(2),
                        child: LinearProgressIndicator(value: _progress),
                      )
                    : null,
              ),
              body: Stack(
                children: [
                  WebViewWidget(controller: _webController),
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: !_completingLogin,
                      child: AnimatedOpacity(
                        duration: AppMotion.fast,
                        curve: AppMotion.standard,
                        opacity: _completingLogin ? 1.0 : 0.0,
                        child: ColoredBox(
                          color: context.kotoneTheme.scaffoldBg.withValues(
                            alpha: 0.92,
                          ),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const CircularProgressIndicator(),
                                const SizedBox(height: 16),
                                Text(
                                  context.l10n.authConnectingYtm,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: context.kotoneTheme.foreground,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
