import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router.dart';
import '../../../core/diagnostics/device_log.dart';
import '../../../core/platform/tv_platform.dart';
import '../presentation/screens/tv_login_sender_sheet.dart';
import 'tv_login_discovery.dart';

final RegExp _linkSessionIdPattern = RegExp(r'^[A-Za-z0-9_-]{16,64}$');

/// Parsed deep link target from `kotone://app/tv-login?h=<ip>&p=<port>&s=<id>`.
///
/// Never contains the PIN or any secret key.
class TvLoginDeepLink {
  const TvLoginDeepLink({
    required this.host,
    required this.port,
    required this.sessionId,
  });

  final String host;
  final int port;
  final String sessionId;

  String toUriString() {
    return Uri(
      scheme: 'kotone',
      host: 'app',
      path: '/tv-login',
      queryParameters: <String, String>{
        'h': host,
        'p': '$port',
        's': sessionId,
      },
    ).toString();
  }

  /// Parses and strictly validates [rawUri]. Returns null if the scheme, host,
  /// path, private IPv4 address, port, or sessionId is invalid.
  static TvLoginDeepLink? tryParse(String rawUri, {bool allowLoopback = true}) {
    final uri = Uri.tryParse(rawUri.trim());
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() != 'kotone') return null;
    if (uri.host.toLowerCase() != 'app') return null;
    if (uri.path != '/tv-login') return null;

    final host = uri.queryParameters['h']?.trim();
    final portRaw = uri.queryParameters['p']?.trim();
    final sessionId = uri.queryParameters['s']?.trim();
    if (host == null || portRaw == null || sessionId == null) return null;

    final addr = tryParseAllowedPrivateIpv4(host, allowLoopback: allowLoopback);
    if (addr == null) return null;

    final port = int.tryParse(portRaw);
    if (port == null || port < 1 || port > 65535) return null;
    if (!_linkSessionIdPattern.hasMatch(sessionId)) return null;

    return TvLoginDeepLink(
      host: addr.address,
      port: port,
      sessionId: sessionId,
    );
  }
}

/// Listens for `kotone://app/tv-login` deep links on mobile devices and opens
/// the phone-to-TV login sender sheet without ever auto-submitting credentials.
///
/// Completely disabled when running in TV mode.
class TvLoginLinkHost extends ConsumerStatefulWidget {
  const TvLoginLinkHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<TvLoginLinkHost> createState() => _TvLoginLinkHostState();
}

class _TvLoginLinkHostState extends ConsumerState<TvLoginLinkHost> {
  StreamSubscription<String>? _sub;
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(isTvModeProvider)) return;
    final platform = ref.read(tvPlatformServiceProvider);
    _sub = platform.tvLoginLinksStream.listen(_handleRawLink);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initial = await platform.takeInitialTvLoginLink();
      if (initial != null && mounted) {
        _handleRawLink(initial);
      }
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _handleRawLink(String rawLink) {
    if (!mounted || ref.read(isTvModeProvider)) return;
    final parsed = TvLoginDeepLink.tryParse(rawLink);
    if (parsed == null) {
      DeviceLog.write('tv-login', 'deeplink_rejected');
      return;
    }
    if (_sheetOpen) return;
    final navContext = ref.read(rootNavigatorKeyProvider).currentContext;
    if (navContext == null || !navContext.mounted) return;
    DeviceLog.write('tv-login', 'deeplink_open_sheet');
    _sheetOpen = true;
    unawaited(
      showTvLoginSenderSheet(
        navContext,
        initialTarget: parsed,
      ).whenComplete(() => _sheetOpen = false),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
