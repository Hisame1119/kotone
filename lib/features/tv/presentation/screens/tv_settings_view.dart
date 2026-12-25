import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../settings/presentation/providers/app_locale_provider.dart';
import '../../../update/domain/update_models.dart';
import '../../../update/presentation/providers/update_providers.dart';
import '../widgets/tv_focusable.dart';
import '../widgets/tv_update_dialog.dart';

/// Google TV Settings tab with D-pad navigable tiles and dialogs.
class TvSettingsView extends ConsumerStatefulWidget {
  const TvSettingsView({super.key, required this.onOpenPhoneLogin});

  final VoidCallback onOpenPhoneLogin;

  @override
  ConsumerState<TvSettingsView> createState() => _TvSettingsViewState();
}

class _TvSettingsViewState extends ConsumerState<TvSettingsView> {
  static const List<double> _fontScaleSteps = [0.85, 1.0, 1.15, 1.3, 1.5];

  bool _checkingUpdate = false;
  String? _updateStatusNotice;

  Future<void> _cycleFontScale(double current) async {
    var nextIndex = 0;
    for (var i = 0; i < _fontScaleSteps.length; i++) {
      if (_fontScaleSteps[i] > current + 0.01) {
        nextIndex = i;
        break;
      }
    }
    await ref
        .read(lyricsSettingsProvider.notifier)
        .setFontScale(_fontScaleSteps[nextIndex]);
  }

  Future<void> _confirmSignOut() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final surface = ctx.kotoneTheme;
        return Dialog(
          backgroundColor: surface.sheetBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: surface.hairline(0.18)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.accountSignOut,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: surface.foreground,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l10n.accountSignOutConfirm,
                    style: TextStyle(fontSize: 15, color: surface.fg(0.78)),
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      TvActionButton(
                        autofocus: true,
                        icon: Icons.close_rounded,
                        label: l10n.commonCancel,
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                      TvActionButton(
                        destructive: true,
                        icon: Icons.logout_rounded,
                        label: l10n.accountSignOut,
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (confirmed == true && mounted) {
      await ref.read(authControllerProvider.notifier).signOut();
    }
  }

  Future<void> _openLanguageDialog() async {
    final current = ref.read(appLocaleProvider);
    final selected = await showDialog<AppLocaleOption>(
      context: context,
      builder: (ctx) {
        final surface = ctx.kotoneTheme;
        final l10n = ctx.l10n;
        return Dialog(
          backgroundColor: surface.sheetBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: surface.hairline(0.18)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 540),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsLanguageTitle,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: surface.foreground,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: AppLocaleOption.values.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final opt = AppLocaleOption.values[index];
                        final label =
                            opt.nativeLabel ?? l10n.settingsLanguageSystem;
                        return TvFocusable(
                          autofocus: opt == current,
                          selected: opt == current,
                          semanticLabel: label,
                          onPressed: () => Navigator.of(ctx).pop(opt),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: opt == current
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: surface.foreground,
                                  ),
                                ),
                              ),
                              if (opt == current)
                                Icon(
                                  Icons.check_rounded,
                                  color: surface.accent,
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (selected != null && mounted) {
      await ref.read(appLocaleProvider.notifier).setLocaleOption(selected);
    }
  }

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    setState(() {
      _checkingUpdate = true;
      _updateStatusNotice = null;
    });
    try {
      final info = await ref.read(packageInfoProvider.future);
      final currentBuild = int.tryParse(info.buildNumber) ?? 0;
      final checker = ref.read(updateCheckerProvider);
      final latest = await checker.fetchLatestForSelectedChannel();
      if (!mounted) return;
      if (latest == null) {
        setState(
          () => _updateStatusNotice = context.l10n.msgTvUpdateDownloadFailed,
        );
        return;
      }
      if (latest.buildNumber <= currentBuild) {
        setState(() => _updateStatusNotice = context.l10n.tvUpdateUpToDate);
        return;
      }
      await showTvUpdateDialog(
        context,
        latest: latest,
        currentBuildNumber: currentBuild,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _updateStatusNotice = context.l10n.msgTvUpdateDownloadFailed,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  Future<void> _showPrivacyDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final surface = ctx.kotoneTheme;
        final l10n = ctx.l10n;
        final sections = <(String, String)>[
          (l10n.privacyYtmTitle, l10n.privacyYtmBody),
          (l10n.privacyLyricsTitle, l10n.privacyLyricsBody),
          (l10n.privacyUnisonTitle, l10n.privacyUnisonBody),
          (l10n.privacyTvLoginTitle, l10n.privacyTvLoginBody),
          (l10n.privacyUpdateTitle, l10n.privacyUpdateBody),
          (l10n.privacyStorageTitle, l10n.privacyStorageBody),
          (l10n.privacyAnalyticsTitle, l10n.privacyAnalyticsBody),
        ];
        return Dialog(
          backgroundColor: surface.sheetBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: surface.hairline(0.18)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640, maxHeight: 580),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.privacyTitle,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: surface.foreground,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.privacyIntro,
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.5,
                              color: surface.fg(0.82),
                            ),
                          ),
                          for (final (title, body) in sections) ...[
                            const SizedBox(height: 14),
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: surface.foreground,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              body,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.5,
                                color: surface.fg(0.76),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TvActionButton(
                    autofocus: true,
                    primary: true,
                    icon: Icons.check_rounded,
                    label: l10n.commonClose,
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final authState = ref.watch(authControllerProvider);
    final lyricsSettings = ref.watch(lyricsSettingsProvider);
    final lyricsNotifier = ref.read(lyricsSettingsProvider.notifier);
    final localeOpt = ref.watch(appLocaleProvider);
    final updateChannel = ref.watch(updateChannelProvider);
    final pkgInfo = ref.watch(packageInfoProvider).asData?.value;
    final versionLabel = pkgInfo == null
        ? '—'
        : '${pkgInfo.version} (${pkgInfo.buildNumber})';

    final accountLabel = authState.isSignedIn
        ? (authState.credentials?.accountName?.isNotEmpty == true
              ? authState.credentials!.accountName!
              : l10n.accountSignedInFallback)
        : l10n.tvAccountSignedOut;

    return ListView(
      key: const Key('tv_settings_view'),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Text(
          l10n.settingsTitle,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: surface.foreground,
          ),
        ),
        const SizedBox(height: 20),
        _SectionHeader(l10n.accountTitle),
        _SettingsRow(
          key: const Key('tv_settings_phone_login_tile'),
          icon: Icons.phonelink_lock_rounded,
          title: l10n.tvLoginTitle,
          subtitle: accountLabel,
          onPressed: widget.onOpenPhoneLogin,
        ),
        if (authState.isSignedIn) ...[
          const SizedBox(height: 10),
          _SettingsRow(
            key: const Key('tv_settings_sign_out_tile'),
            icon: Icons.logout_rounded,
            title: l10n.accountSignOut,
            subtitle: authState.credentials?.accountHandle,
            destructive: true,
            onPressed: () => unawaited(_confirmSignOut()),
          ),
        ],
        const SizedBox(height: 22),
        _SectionHeader(l10n.settingsCatLyrics),
        _SettingsRow(
          key: const Key('tv_settings_font_scale_tile'),
          icon: Icons.format_size_rounded,
          title: l10n.tvSettingsLyricsSize,
          trailingText: '${(lyricsSettings.fontScale * 100).round()}%',
          onPressed: () => unawaited(_cycleFontScale(lyricsSettings.fontScale)),
        ),
        const SizedBox(height: 10),
        _SettingsRow(
          key: const Key('tv_settings_translation_tile'),
          icon: Icons.translate_rounded,
          title: l10n.settingsLyricsShowTranslationTitle,
          trailingText: lyricsSettings.showTranslation
              ? l10n.tvStateOn
              : l10n.tvStateOff,
          onPressed: lyricsNotifier.toggleTranslation,
        ),
        const SizedBox(height: 10),
        _SettingsRow(
          key: const Key('tv_settings_translit_tile'),
          icon: Icons.abc_rounded,
          title: l10n.settingsLyricsShowTranslitTitle,
          trailingText: lyricsSettings.showTransliteration
              ? l10n.tvStateOn
              : l10n.tvStateOff,
          onPressed: lyricsNotifier.toggleTransliteration,
        ),
        const SizedBox(height: 10),
        _SettingsRow(
          key: const Key('tv_settings_low_power_tile'),
          icon: Icons.battery_saver_rounded,
          title: l10n.playerLyricsLowPower,
          trailingText: lyricsSettings.lowPowerMode
              ? l10n.tvStateOn
              : l10n.tvStateOff,
          onPressed: lyricsNotifier.toggleLowPowerMode,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            TvActionButton(
              icon: Icons.remove_rounded,
              label: '${l10n.tvSettingsGlobalOffset} -50ms',
              onPressed: () =>
                  unawaited(lyricsNotifier.adjustGlobalOffsetMs(-50)),
            ),
            TvActionButton(
              icon: Icons.timer_outlined,
              label: '${lyricsSettings.globalOffsetMs}ms',
              onPressed: () => unawaited(lyricsNotifier.setGlobalOffsetMs(0)),
            ),
            TvActionButton(
              icon: Icons.add_rounded,
              label: '${l10n.tvSettingsGlobalOffset} +50ms',
              onPressed: () =>
                  unawaited(lyricsNotifier.adjustGlobalOffsetMs(50)),
            ),
          ],
        ),
        const SizedBox(height: 22),
        _SectionHeader(l10n.settingsCatGeneral),
        _SettingsRow(
          key: const Key('tv_settings_language_tile'),
          icon: Icons.language_rounded,
          title: l10n.settingsLanguageTitle,
          trailingText: localeOpt.nativeLabel ?? l10n.settingsLanguageSystem,
          onPressed: () => unawaited(_openLanguageDialog()),
        ),
        const SizedBox(height: 10),
        _SettingsRow(
          key: const Key('tv_settings_update_channel_tile'),
          icon: Icons.new_releases_outlined,
          title: l10n.settingsUpdateChannelTitle,
          trailingText: updateChannel == UpdateChannel.early
              ? l10n.settingsUpdateEarly
              : l10n.settingsUpdateStandard,
          onPressed: () {
            final next = updateChannel == UpdateChannel.early
                ? UpdateChannel.standard
                : UpdateChannel.early;
            unawaited(
              ref.read(updateChannelProvider.notifier).setChannel(next),
            );
          },
        ),
        const SizedBox(height: 10),
        _SettingsRow(
          key: const Key('tv_settings_check_update_tile'),
          icon: Icons.system_update_rounded,
          title: l10n.tvSettingsCheckUpdate,
          subtitle: _updateStatusNotice ?? versionLabel,
          trailingText: _checkingUpdate ? l10n.tvUpdateChecking : null,
          onPressed: _checkingUpdate
              ? null
              : () => unawaited(_checkForUpdate()),
        ),
        const SizedBox(height: 22),
        _SectionHeader(l10n.settingsCatAbout),
        _SettingsRow(
          key: const Key('tv_settings_privacy_tile'),
          icon: Icons.privacy_tip_outlined,
          title: l10n.privacyTitle,
          subtitle: versionLabel,
          onPressed: () => unawaited(_showPrivacyDialog()),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: context.kotoneTheme.fg(0.65),
        ),
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.destructive = false,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final bool destructive;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final fg = destructive ? surface.errorColor : surface.foreground;
    return TvFocusable(
      semanticLabel: title,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      onPressed: onPressed,
      child: Row(
        children: [
          Icon(icon, size: 22, color: fg),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: surface.fg(0.65)),
                  ),
                ],
              ],
            ),
          ),
          if (trailingText != null) ...[
            const SizedBox(width: 12),
            Text(
              trailingText!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: surface.accent,
              ),
            ),
          ],
          const SizedBox(width: 8),
          Icon(Icons.chevron_right_rounded, color: surface.fg(0.45)),
        ],
      ),
    );
  }
}
