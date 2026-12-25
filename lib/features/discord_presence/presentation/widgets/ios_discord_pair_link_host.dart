import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/router.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../domain/ios_discord_relay_models.dart';
import '../providers/ios_discord_relay_provider.dart';
import 'ios_discord_pair_sheet.dart';

/// Platform bridge for `kotone://app/discord-pair?c=XXXX-XXXX` deep links on iOS.
abstract class IosDiscordPairLinkSource {
  Future<String?> takeInitialLink();
  Stream<String> get linksStream;
}

class MethodChannelIosDiscordPairLinkSource
    implements IosDiscordPairLinkSource {
  const MethodChannelIosDiscordPairLinkSource();

  static const MethodChannel _methodChannel = MethodChannel(
    'ytm_lyrics_ios/discord_pair_link',
  );
  static const EventChannel _eventChannel = EventChannel(
    'ytm_lyrics_ios/discord_pair_links',
  );

  @override
  Future<String?> takeInitialLink() async {
    try {
      return await _methodChannel.invokeMethod<String>(
        'takeInitialDiscordPairLink',
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<String> get linksStream => _eventChannel
      .receiveBroadcastStream()
      .where((event) => event is String)
      .cast<String>();
}

final iosDiscordPairLinkSourceProvider = Provider<IosDiscordPairLinkSource>(
  (ref) => const MethodChannelIosDiscordPairLinkSource(),
);

/// Listens for `kotone://app/discord-pair?c=XXXX-XXXX` deep links on iOS and
/// opens [IosDiscordPairSheet] prefilled with the code without auto-submitting.
class IosDiscordPairLinkHost extends ConsumerStatefulWidget {
  const IosDiscordPairLinkHost({
    required this.child,
    this.navigatorContextResolver,
    super.key,
  });

  final Widget child;

  @visibleForTesting
  final BuildContext? Function()? navigatorContextResolver;

  @override
  ConsumerState<IosDiscordPairLinkHost> createState() =>
      _IosDiscordPairLinkHostState();
}

class _IosDiscordPairLinkHostState
    extends ConsumerState<IosDiscordPairLinkHost> {
  StreamSubscription<String>? _sub;
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(isTvModeProvider) || !ref.read(iosDiscordAvailableProvider)) {
      return;
    }
    final source = ref.read(iosDiscordPairLinkSourceProvider);
    _sub = source.linksStream.listen(_handleRawLink);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initial = await source.takeInitialLink();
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
    if (!mounted ||
        ref.read(isTvModeProvider) ||
        !ref.read(iosDiscordAvailableProvider)) {
      return;
    }
    final parsed = IosDiscordPairDeepLink.tryParse(rawLink);
    if (parsed == null) {
      DeviceLog.write('discord_relay', 'deeplink_rejected');
      return;
    }
    if (_sheetOpen) return;
    final navContext =
        widget.navigatorContextResolver?.call() ??
        ref.read(rootNavigatorKeyProvider).currentContext;
    if (navContext == null || !navContext.mounted) return;
    DeviceLog.write('discord_relay', 'deeplink_open_sheet');
    _sheetOpen = true;
    unawaited(
      showIosDiscordPairSheet(navContext, initialCode: parsed.code.formatted)
          .then((paired) {
            if (paired == true && navContext.mounted) {
              showAppMessage(
                navContext,
                navContext.l10n.iosDiscordPairSuccess,
                severity: AppMessageSeverity.success,
              );
            }
          })
          .whenComplete(() => _sheetOpen = false),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
