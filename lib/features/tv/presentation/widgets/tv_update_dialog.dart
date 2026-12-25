import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_theme.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../../update/data/tv_apk_updater.dart';
import '../../../update/data/update_checker.dart';
import '../../../update/domain/update_models.dart';
import 'tv_focusable.dart';
import 'tv_qr_code.dart';

/// Opens the D-pad navigable TV in-app APK self-update dialog.
Future<void> showTvUpdateDialog(
  BuildContext context, {
  required LatestVersion latest,
  required int currentBuildNumber,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        TvUpdateDialog(latest: latest, currentBuildNumber: currentBuildNumber),
  );
}

class TvUpdateDialog extends ConsumerStatefulWidget {
  const TvUpdateDialog({
    super.key,
    required this.latest,
    required this.currentBuildNumber,
  });

  final LatestVersion latest;
  final int currentBuildNumber;

  @override
  ConsumerState<TvUpdateDialog> createState() => _TvUpdateDialogState();
}

class _TvUpdateDialogState extends ConsumerState<TvUpdateDialog> {
  CancelToken? _cancelToken;
  TvUpdateProgress _progress = const TvUpdateProgress(
    phase: TvUpdatePhase.idle,
  );

  @override
  void initState() {
    super.initState();
    final validation = validateAndroidApkForSelfUpdate(
      latest: widget.latest,
      currentBuildNumber: widget.currentBuildNumber,
    );
    if (!validation.isValid) {
      if (validation.failure == TvApkValidationFailure.notNewer) {
        _progress = const TvUpdateProgress(phase: TvUpdatePhase.upToDate);
      } else {
        _progress = const TvUpdateProgress(
          phase: TvUpdatePhase.metadataUnavailable,
        );
      }
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('dialog_closed');
    super.dispose();
  }

  Future<void> _startDownload() async {
    _cancelToken?.cancel('restart');
    final token = CancelToken();
    _cancelToken = token;
    final updater = ref.read(tvApkUpdaterProvider);
    await updater.downloadAndInstall(
      latest: widget.latest,
      currentBuildNumber: widget.currentBuildNumber,
      cancelToken: token,
      onProgress: (progress) {
        if (!mounted) return;
        setState(() => _progress = progress);
      },
    );
  }

  Future<void> _openUnknownSources() async {
    await ref.read(tvPlatformServiceProvider).openUnknownAppSourcesSettings();
  }

  Future<void> _openFixedDownloadPage() async {
    // Only fixed compile-time download page URLs are opened here.
    final uri = Uri.parse(downloadPageUrlFor(widget.latest.channel));
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // TV devices without a browser silently ignore launch failures.
    }
  }

  void _close() {
    _cancelToken?.cancel('user_cancelled');
    Navigator.of(context).pop();
  }

  String _formatMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final phase = _progress.phase;
    final isBusy =
        phase == TvUpdatePhase.downloading || phase == TvUpdatePhase.verifying;

    return PopScope(
      canPop: !isBusy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isBusy) {
          _cancelToken?.cancel('back_pressed');
        }
      },
      child: Dialog(
        backgroundColor: surface.sheetBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: surface.hairline(0.18)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.tvUpdateDialogTitle,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: surface.foreground,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  l10n.updateAvailableMessage(widget.latest.displayVersion),
                  style: TextStyle(fontSize: 16, color: surface.fg(0.82)),
                ),
                const SizedBox(height: 20),
                _buildBody(context, surface, l10n),
                const SizedBox(height: 24),
                _buildActions(context, l10n),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    KotoneSurfaceTheme surface,
    AppLocalizations l10n,
  ) {
    switch (_progress.phase) {
      case TvUpdatePhase.idle:
        return Text(
          l10n.tvUpdateReadyDescription,
          style: TextStyle(fontSize: 15, height: 1.5, color: surface.fg(0.75)),
        );
      case TvUpdatePhase.checking:
        return Row(
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                l10n.tvUpdateChecking,
                style: TextStyle(fontSize: 15, color: surface.fg(0.85)),
              ),
            ),
          ],
        );
      case TvUpdatePhase.downloading:
        final fraction = _progress.fraction;
        final percent = fraction == null ? 0 : (fraction * 100).round();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.tvUpdateDownloading(percent),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: surface.foreground,
              ),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 10,
                backgroundColor: surface.fill(0.14),
                valueColor: AlwaysStoppedAnimation<Color>(surface.accent),
              ),
            ),
            if (_progress.totalBytes > 0) ...[
              const SizedBox(height: 8),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  '${_formatMb(_progress.receivedBytes)} / ${_formatMb(_progress.totalBytes)}',
                  style: TextStyle(fontSize: 13.5, color: surface.fg(0.68)),
                ),
              ),
            ],
          ],
        );
      case TvUpdatePhase.verifying:
        return Row(
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                l10n.tvUpdateVerifying,
                style: TextStyle(fontSize: 15, color: surface.fg(0.85)),
              ),
            ),
          ],
        );
      case TvUpdatePhase.readyToInstall:
        return Text(
          l10n.tvUpdateInstallerLaunched,
          style: TextStyle(
            fontSize: 15,
            height: 1.5,
            color: surface.successColor,
          ),
        );
      case TvUpdatePhase.permissionRequired:
        return Text(
          l10n.tvUpdatePermissionGuide,
          style: TextStyle(
            fontSize: 15,
            height: 1.5,
            color: surface.warningColor,
          ),
        );
      case TvUpdatePhase.metadataUnavailable:
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TvQrCode(
              data: downloadPageUrlFor(widget.latest.channel),
              size: 148,
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Text(
                l10n.tvUpdateMetadataUnavailableGuide,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.5,
                  color: surface.fg(0.82),
                ),
              ),
            ),
          ],
        );
      case TvUpdatePhase.upToDate:
        return Text(
          l10n.tvUpdateUpToDate,
          style: TextStyle(fontSize: 15, color: surface.fg(0.80)),
        );
      case TvUpdatePhase.cancelled:
        return Text(
          l10n.tvUpdateCancelled,
          style: TextStyle(fontSize: 15, color: surface.fg(0.75)),
        );
      case TvUpdatePhase.error:
        final text = _progress.message != null
            ? l10n.resolveAppMessage(_progress.message!)
            : l10n.msgTvUpdateDownloadFailed;
        return Text(
          text,
          style: TextStyle(
            fontSize: 15,
            height: 1.5,
            color: surface.errorColor,
          ),
        );
    }
  }

  Widget _buildActions(BuildContext context, AppLocalizations l10n) {
    switch (_progress.phase) {
      case TvUpdatePhase.idle:
      case TvUpdatePhase.cancelled:
      case TvUpdatePhase.error:
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            TvActionButton(
              autofocus: true,
              primary: true,
              icon: Icons.system_update_rounded,
              label: l10n.tvUpdateInstallNow,
              onPressed: () => unawaited(_startDownload()),
            ),
            TvActionButton(
              icon: Icons.close_rounded,
              label: l10n.commonClose,
              onPressed: _close,
            ),
          ],
        );
      case TvUpdatePhase.downloading:
      case TvUpdatePhase.verifying:
      case TvUpdatePhase.checking:
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            TvActionButton(
              autofocus: true,
              icon: Icons.cancel_outlined,
              label: l10n.commonCancel,
              onPressed: () => _cancelToken?.cancel('user_cancelled'),
            ),
          ],
        );
      case TvUpdatePhase.permissionRequired:
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            TvActionButton(
              autofocus: true,
              primary: true,
              icon: Icons.settings_rounded,
              label: l10n.tvUpdateOpenSettings,
              onPressed: () => unawaited(_openUnknownSources()),
            ),
            TvActionButton(
              icon: Icons.refresh_rounded,
              label: l10n.tvUpdateRecheckPermission,
              onPressed: () => unawaited(_startDownload()),
            ),
            TvActionButton(
              icon: Icons.close_rounded,
              label: l10n.commonClose,
              onPressed: _close,
            ),
          ],
        );
      case TvUpdatePhase.metadataUnavailable:
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            TvActionButton(
              autofocus: true,
              primary: true,
              icon: Icons.open_in_new_rounded,
              label: l10n.tvUpdateOpenDownloadPage,
              onPressed: () => unawaited(_openFixedDownloadPage()),
            ),
            TvActionButton(
              icon: Icons.close_rounded,
              label: l10n.commonClose,
              onPressed: _close,
            ),
          ],
        );
      case TvUpdatePhase.readyToInstall:
      case TvUpdatePhase.upToDate:
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            TvActionButton(
              autofocus: true,
              primary: true,
              icon: Icons.check_rounded,
              label: l10n.commonClose,
              onPressed: _close,
            ),
          ],
        );
    }
  }
}
