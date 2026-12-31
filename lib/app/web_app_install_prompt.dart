import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_l10n.dart';
import 'app_theme.dart';
import 'tap_target.dart';

/// Official Kotone download section opened from web app-install prompts.
const String kKotoneDownloadPageUrl = 'https://kotone.hisameria.com/#download';

/// Parsed [Uri] for [kKotoneDownloadPageUrl].
final Uri kKotoneDownloadPageUri = Uri.parse(kKotoneDownloadPageUrl);

/// Test hook for intercepting download-page launches in VM unit/widget tests.
@visibleForTesting
Future<bool> Function(Uri uri, {String? webOnlyWindowName})?
debugWebDownloadUrlLauncherOverride;

/// Opens the Kotone download section in a new tab on web without interrupting
/// playback.
Future<bool> launchKotoneDownloadPage() async {
  final override = debugWebDownloadUrlLauncherOverride;
  if (override != null) {
    return override(kKotoneDownloadPageUri, webOnlyWindowName: '_blank');
  }
  try {
    return await launchUrl(
      kKotoneDownloadPageUri,
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: '_blank',
    );
  } catch (_) {
    return false;
  }
}

/// Shows the modal window recommending installation of the Kotone app when a
/// web visitor uses sign-in or any account-required action.
Future<void> showWebAppInstallDialog(BuildContext context) async {
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) {
      final l10n = dialogContext.l10n;
      return AlertDialog(
        key: const Key('web_install_dialog'),
        scrollable: true,
        title: Text(l10n.webInstallDialogTitle),
        content: Text(l10n.webInstallDialogBody),
        actions: [
          TextButton(
            key: const Key('web_install_dialog_close_btn'),
            style: TextButton.styleFrom(
              minimumSize: const Size(kMinTapTarget, kMinTapTarget),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.commonClose),
          ),
          FilledButton.icon(
            key: const Key('web_install_dialog_download_btn'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(kMinTapTarget, kMinTapTarget),
              visualDensity: VisualDensity.standard,
            ),
            onPressed: () {
              unawaited(launchKotoneDownloadPage());
              Navigator.of(dialogContext).pop();
            },
            icon: const Icon(Icons.install_mobile_rounded, size: 18),
            label: Text(l10n.webGetAppAction),
          ),
        ],
      );
    },
  );
}

/// Compact icon-and-label download button shown in the Home top bar on web.
class WebHomeAppDownloadButton extends StatelessWidget {
  const WebHomeAppDownloadButton({
    super.key = const Key('home_download_app_btn'),
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    void openDownload() => unawaited(launchKotoneDownloadPage());
    return Tooltip(
      message: l10n.webGetAppAction,
      child: MinTapTarget(
        onTap: openDownload,
        semanticLabel: l10n.webGetAppAction,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 108),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface.fill(0.10),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: surface.hairline(0.16)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.install_mobile_rounded,
                      size: 16,
                      color: surface.foreground,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        l10n.webHomeAppButton,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: surface.foreground,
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
    );
  }
}

/// Icon-only download button placed next to "..." in the player top bar on web.
class WebPlayerAppDownloadButton extends StatelessWidget {
  const WebPlayerAppDownloadButton({
    super.key = const Key('player_download_app_btn'),
  });

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.webGetAppAction;
    void openDownload() => unawaited(launchKotoneDownloadPage());
    return SizedBox(
      width: kMinTapTarget,
      height: kMinTapTarget,
      child: Semantics(
        button: true,
        label: label,
        onTap: openDownload,
        excludeSemantics: true,
        child: IconButton(
          padding: EdgeInsets.zero,
          constraints: kMinTapTargetConstraints,
          tooltip: label,
          onPressed: openDownload,
          icon: Icon(
            Icons.install_mobile_rounded,
            size: 22,
            color: Colors.white.withValues(alpha: 0.88),
          ),
        ),
      ),
    );
  }
}
