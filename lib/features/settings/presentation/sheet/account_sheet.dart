import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/ui_motion.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/domain/auth_models.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/providers/unison_community_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../translation/domain/translation_models.dart';
import '../../../update/data/update_checker.dart';
import '../../../update/domain/update_models.dart';
import '../../../update/presentation/providers/update_providers.dart';
import '../../../update/presentation/widgets/version_line.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../data/settings_backup_service.dart';
import '../providers/app_icon_provider.dart';
import '../providers/app_locale_provider.dart';
import '../providers/appearance_provider.dart';
import '../providers/audio_quality_provider.dart';
import '../providers/autoplay_provider.dart';
import '../providers/general_settings_provider.dart';
import '../providers/keep_screen_on_provider.dart';
import '../providers/playback_history_provider.dart';
import '../providers/playback_speed_provider.dart';
import '../widgets/app_icon_badge.dart';
import '../widgets/playback_speed_sheet.dart';
import 'sheet_route.dart';

/// 表示中のアカウントシートのルート。二重表示の防止用。
///
/// Future ではなくルートを持ち、`isActive` で判定する。Navigator ごと
/// 破棄された場合も表示中と誤判定しない。
Route<void>? _openAccountSheetRoute;

/// 設定・アカウントシートを下から開く（設定トップが先頭、アカウントは下位ページ）。
///
/// [openSettings] は互換用に残す。先頭が設定トップのため、追加では積まない。
/// 既に表示中なら新しく開かず（[openSettings] も適用しない）、表示中の
/// シートが閉じるまでの Future を返す。
Future<void> showAccountSheet(
  BuildContext context, {
  bool openSettings = false,
  bool openLyricsProviderOrder = false,
}) {
  // /settings ランチャーとアバターボタン等、コードから続けて呼ばれても
  // シートを重ねない。表示中なら閉じるまでの Future を返す。
  final existing = _openAccountSheetRoute;
  if (existing != null && existing.isActive) {
    return existing.popped.then((_) {});
  }
  final backdrop = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(sheetBackdropProgressProvider);
  final route = StackedSheetRoute<void>(
    depth: 1,
    backdrop: backdrop,
    settings: const RouteSettings(name: 'account_sheet'),
    builder: (_) => AccountSheet(
      openSettings: openSettings,
      openLyricsProviderOrder: openLyricsProviderOrder,
    ),
  );
  _openAccountSheetRoute = route;
  return Navigator.of(context, rootNavigator: true).push<void>(route);
}

/// アカウントシートの中身。シート内の画面送りはネストした Navigator で右へスライドする。
class AccountSheet extends StatefulWidget {
  const AccountSheet({
    super.key,
    this.openSettings = false,
    this.openLyricsProviderOrder = false,
  });

  final bool openSettings;
  final bool openLyricsProviderOrder;

  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  final GlobalKey<NavigatorState> _nestedKey = GlobalKey<NavigatorState>(
    debugLabel: 'account_sheet_nav',
  );

  @override
  Widget build(BuildContext context) {
    // Android の戻る操作: 中のページが 2 段目以降なら 1 段戻り、最初のページならシートを閉じる
    return NavigatorPopHandler(
      onPopWithResult: (_) => _nestedKey.currentState?.maybePop(),
      child: Navigator(
        key: _nestedKey,
        onGenerateInitialRoutes: (navigator, initialRoute) => [
          _sheetPageRoute((_) => const SettingsTopPage()),
          if (widget.openLyricsProviderOrder) ...[
            _sheetPageRoute((_) => const LyricsSettingsPage()),
            _sheetPageRoute((_) => const LyricsProviderOrderPage()),
          ],
        ],
      ),
    );
  }
}

Route<void> _sheetPageRoute(WidgetBuilder builder) =>
    CupertinoPageRoute<void>(builder: builder);

void _pushSheetPage(BuildContext context, WidgetBuilder builder) {
  unawaited(Navigator.of(context).push(_sheetPageRoute(builder)));
}

/// シート内の 1 画面（グラバー・ヘッダー・スクロール本文）。
class _SheetPage extends StatelessWidget {
  const _SheetPage({
    required this.pageKey,
    required this.title,
    required this.children,
    this.isRoot = false,
  });

  final Key pageKey;
  final String title;
  final List<Widget> children;
  final bool isRoot;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return ColoredBox(
      key: pageKey,
      color: context.kotoneTheme.sheetBg,
      child: Column(
        children: [
          SheetDragRegion(
            child: Column(
              children: [
                const SheetGrabber(),
                SheetHeaderBar(
                  title: title,
                  leading: isRoot
                      ? SheetCircleButton(
                          buttonKey: const Key('account_sheet_close_btn'),
                          icon: Icons.close_rounded,
                          tooltip: context.l10n.commonClose,
                          onPressed: () =>
                              StackedSheetRoute.maybeOf(context)?.close(),
                        )
                      : SheetCircleButton(
                          buttonKey: const Key('sheet_page_back_btn'),
                          icon: Icons.arrow_back_ios_new_rounded,
                          tooltip: context.l10n.commonBack,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                  // 先頭ページは左が閉じるため右は出さない。下位ページは
                  // 右の閉じるでシート全体を閉じる。
                  trailing: isRoot
                      ? null
                      : SheetCircleButton(
                          buttonKey: const Key('sheet_page_close_btn'),
                          icon: Icons.close_rounded,
                          tooltip: context.l10n.commonClose,
                          onPressed: () =>
                              StackedSheetRoute.maybeOf(context)?.close(),
                        ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPad + 24),
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// アカウント（設定トップから開く下位ページ）
// ---------------------------------------------------------------------------

class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final l10n = context.l10n;

    return _SheetPage(
      pageKey: const Key('account_sheet_page'),
      title: l10n.accountTitle,
      children: [
        const _AccountCard(showActions: true),
        if (authState.isSignedIn)
          SettingsGroup(
            children: [
              SettingsTile(
                key: const Key('account_sign_out_tile'),
                title: l10n.accountSignOut,
                destructive: true,
                onTap: () => unawaited(_confirmSignOut(context, ref)),
              ),
            ],
          ),
      ],
    );
  }
}

/// ログアウト確認（設定トップ最下部とアカウント画面で共有）。
Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
  final l10n = context.l10n;
  final ok = await _confirm(
    context,
    title: l10n.accountSignOut,
    message: l10n.accountSignOutConfirm,
    confirmLabel: l10n.accountSignOut,
    destructive: true,
  );
  if (ok) {
    await ref.read(authControllerProvider.notifier).signOut();
  }
}

/// アカウントカード。要約（[_AccountSummary]）と操作（[_AccountActions]）を
/// 組み合わせ、設定トップ（要約のみ・タップでアカウント画面へ）と
/// アカウント画面（要約＋ログイン操作）で共有する。
class _AccountCard extends ConsumerWidget {
  const _AccountCard({super.key, this.onTap, this.showActions = false});

  final VoidCallback? onTap;
  final bool showActions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final surface = context.kotoneTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Material(
        color: surface.isDark ? const Color(0xFF1C1C26) : surface.cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: surface.isDark
              ? BorderSide.none
              : BorderSide(color: surface.hairline(0.08), width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: AnimatedSize(
              duration: AppMotion.medium,
              curve: AppMotion.standard,
              alignment: Alignment.topCenter,
              child: SmoothContentSwitcher(
                alignment: Alignment.topCenter,
                child: KeyedSubtree(
                  key: ValueKey<bool>(authState.isSignedIn),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _AccountSummary(showChevron: onTap != null),
                      if (showActions) const _AccountActions(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// アカウントの要約表示（アイコン・名前・ハンドル、未ログイン時は案内文）。
class _AccountSummary extends ConsumerWidget {
  const _AccountSummary({this.showChevron = false});

  final bool showChevron;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final creds = authState.credentials;
    final surface = context.kotoneTheme;
    return Row(
      children: [
        YtmArtwork(
          artworkUrl: authState.isSignedIn ? creds?.avatarUrl : null,
          size: 52,
          borderRadius: BorderRadius.circular(26),
          fallbackIcon: Icons.person_rounded,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: authState.isSignedIn
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      creds?.accountName?.isNotEmpty == true
                          ? creds!.accountName!
                          : context.l10n.accountSignedInFallback,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    if (creds?.accountHandle?.isNotEmpty == true)
                      Text(
                        creds!.accountHandle!,
                        style: TextStyle(
                          color: surface.fg(0.60),
                          fontSize: 12.5,
                        ),
                      ),
                    if (creds?.isServerManaged == true)
                      Container(
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF4ADE80)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          context.l10n.accountPcServerLinked,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: surface.isDark
                                ? const Color(0xFF4ADE80)
                                : const Color(0xFF15803D),
                          ),
                        ),
                      ),
                  ],
                )
              : Text(
                  context.l10n.accountSignInPrompt,
                  style: TextStyle(fontSize: 12.5, color: surface.fg(0.70)),
                ),
        ),
        if (showChevron)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Icon(
              Icons.chevron_right_rounded,
              size: 22,
              color: surface.fg(0.38),
            ),
          ),
      ],
    );
  }
}

/// ログイン操作（Google／Cookie貼り付け）とエラー表示。アカウント画面側に置く。
class _AccountActions extends ConsumerWidget {
  const _AccountActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!authState.isSignedIn) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => context.push('/auth/login'),
                icon: const Icon(Icons.login_rounded, size: 18),
                label: Text(context.l10n.accountSignInGoogle),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(_showCookieSheet(context, ref)),
                icon: const Icon(Icons.key_rounded, size: 18),
                label: Text(context.l10n.accountPasteCookie),
              ),
            ],
          ),
        ],
        if (authState.errorMessage != null) ...[
          const SizedBox(height: 8),
          Text(
            authState.errorMessage!,
            style: const TextStyle(fontSize: 12, color: Color(0xFFF87171)),
          ),
        ],
      ],
    );
  }

  Future<void> _showCookieSheet(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final rawCookie = await showStackedSheet<String>(
      context,
      builder: (_) => const _CookieSignInSheet(),
    );
    if (rawCookie == null || rawCookie.isEmpty || !context.mounted) return;

    if (YtmAuthCredentials.parseFromCookieHeader(rawCookie) == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.accountCookieMissing)),
      );
      return;
    }
    final ok = await ref
        .read(authControllerProvider.notifier)
        .signInWithCookieHeader(rawCookie);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? l10n.accountSignInSuccess
              : (ref.read(authControllerProvider).errorMessage ??
                    l10n.accountSignInFailed),
        ),
      ),
    );
  }
}

class _CookieSignInSheet extends StatefulWidget {
  const _CookieSignInSheet();

  @override
  State<_CookieSignInSheet> createState() => _CookieSignInSheetState();
}

class _CookieSignInSheetState extends State<_CookieSignInSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return StackedSheetPage(
      key: const Key('cookie_sign_in_sheet'),
      title: l10n.accountCookieSheetTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('cookie_sign_in_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(l10n.accountSignIn),
        ),
      ],
      children: [
        Text(
          l10n.accountCookieSheetHint,
          style: TextStyle(fontSize: 12.5, color: context.kotoneTheme.fg(0.70)),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('cookie_sign_in_field'),
          controller: _controller,
          // 秘密情報なので伏せ字にする（伏せ字の入力欄は 1 行のみ）
          obscureText: true,
          decoration: const InputDecoration(
            hintText: 'SAPISID=...; SID=...;',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 設定トップ
// ---------------------------------------------------------------------------

class SettingsTopPage extends ConsumerWidget {
  const SettingsTopPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    SettingsTile category({
      required String keyName,
      required IconData icon,
      required String title,
      required WidgetBuilder page,
    }) {
      return SettingsTile(
        key: Key(keyName),
        leadingIcon: icon,
        title: title,
        showChevron: true,
        onTap: () => _pushSheetPage(context, page),
      );
    }

    final l10n = context.l10n;
    final authState = ref.watch(authControllerProvider);
    final downloads = ref.watch(downloadControllerProvider);
    return _SheetPage(
      pageKey: const Key('settings_top_page'),
      title: l10n.settingsTitle,
      isRoot: true,
      children: [
        _AccountCard(
          key: const Key('settings_account_card'),
          onTap: () => _pushSheetPage(context, (_) => const AccountPage()),
        ),
        SettingsGroup(
          header: l10n.settingsGroupListening,
          children: [
            category(
              keyName: 'settings_category_audio',
              icon: Icons.graphic_eq_rounded,
              title: l10n.settingsCatAudio,
              page: (_) => const AudioSettingsPage(),
            ),
            category(
              keyName: 'settings_category_lyrics',
              icon: Icons.lyrics_outlined,
              title: l10n.settingsCatLyrics,
              page: (_) => const LyricsSettingsPage(),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsGroupLookAndApp,
          children: [
            category(
              keyName: 'settings_category_display',
              icon: Icons.tune_rounded,
              title: l10n.settingsCatDisplay,
              page: (_) => const DisplaySettingsPage(),
            ),
            category(
              keyName: 'settings_category_storage',
              icon: Icons.sd_storage_outlined,
              title: l10n.settingsCatStorage,
              page: (_) => const StorageSettingsPage(),
            ),
            category(
              keyName: 'settings_category_unison',
              icon: Icons.settings_applications_outlined,
              title: l10n.settingsCatGeneral,
              page: (_) => const UnisonSettingsPage(),
            ),
            category(
              keyName: 'settings_category_about',
              icon: Icons.info_outline_rounded,
              title: l10n.settingsCatAbout,
              page: (_) => const AboutSettingsPage(),
            ),
          ],
        ),
        SettingsGroup(
          children: [
            SettingsTile(
              key: const Key('settings_downloads_tile'),
              leadingIcon: Icons.download_for_offline_outlined,
              title: l10n.accountDownloads,
              trailingText: l10n.accountDownloadsSummary(
                downloads.count,
                downloads.formattedTotalSize,
              ),
              showChevron: true,
              onTap: () =>
                  _pushSheetPage(context, (_) => const DownloadsSettingsPage()),
            ),
            // 更新履歴は About ページ内にも入口がある。見つけやすさのため
            // 意図して両方に置く（外部URLを開く）。
            SettingsTile(
              key: const Key('settings_changelog_tile'),
              leadingIcon: Icons.history_rounded,
              title: l10n.accountChangelog,
              trailing: Icon(
                Icons.open_in_new_rounded,
                size: 18,
                color: context.kotoneTheme.fg(0.45),
              ),
              onTap: () => unawaited(_openExternal(changelogUrl)),
            ),
          ],
        ),
        const Center(child: VersionLine()),
        if (authState.isSignedIn) ...[
          const SizedBox(height: 18),
          SettingsGroup(
            children: [
              SettingsTile(
                key: const Key('settings_sign_out_tile'),
                title: l10n.accountSignOut,
                destructive: true,
                onTap: () => unawaited(_confirmSignOut(context, ref)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 歌詞と対訳
// ---------------------------------------------------------------------------

class LyricsSettingsPage extends ConsumerWidget {
  const LyricsSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    void refreshLyrics() => unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .refreshCurrentLyricsEnhancement(),
    );

    final l10n = context.l10n;
    final enabled = settings.enabledProviders;
    final orderSubtitle = enabled.isEmpty
        ? l10n.settingsLyricsProviderOrderAllOff
        : l10n.settingsLyricsProviderOrderSummary(
            enabled.length,
            settings.providerOrder.length,
            enabled.first.displayName,
          );

    return _SheetPage(
      pageKey: const Key('settings_lyrics_page'),
      title: l10n.settingsCatLyrics,
      children: [
        SettingsGroup(
          header: l10n.settingsLyricsFetchSection,
          children: [
            SettingsTile(
              key: const Key('settings_lyrics_provider_order_tile'),
              leadingIcon: Icons.format_list_numbered_rounded,
              title: l10n.settingsLyricsProviderOrderTitle,
              subtitle: orderSubtitle,
              showChevron: true,
              onTap: () => _pushSheetPage(
                context,
                (_) => const LyricsProviderOrderPage(),
              ),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsLyricsTargetLangSection,
          footer: l10n.settingsLyricsTargetLangFooter,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final lang in TranslationTargetLanguage.values)
                    ChoiceChip(
                      label: Text(lang.label),
                      selected: settings.targetLanguage == lang,
                      onSelected: (selected) async {
                        if (!selected) return;
                        await notifier.setTargetLanguage(lang);
                        refreshLyrics();
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsLyricsSubtextSection,
          children: [
            SettingsSwitchTile(
              title: l10n.settingsLyricsShowTranslationTitle,
              subtitle: l10n.settingsLyricsShowTranslationSubtitle,
              value: settings.showTranslation,
              onChanged: (_) => notifier.toggleTranslation(),
            ),
            SettingsSwitchTile(
              title: l10n.settingsLyricsShowTranslitTitle,
              value: settings.showTransliteration,
              onChanged: (_) => notifier.toggleTransliteration(),
            ),
            SettingsSwitchTile(
              key: const Key('settings_lyrics_roman_only_switch'),
              title: l10n.settingsLyricsRomanOnlyTitle,
              subtitle: l10n.settingsLyricsRomanOnlySubtitle,
              value: settings.romanOnly,
              onChanged: settings.showTransliteration
                  ? (value) => unawaited(notifier.setRomanOnly(value))
                  : null,
            ),
            SettingsSwitchTile(
              title: l10n.settingsLyricsAutoTranslitTitle,
              subtitle: l10n.settingsLyricsAutoTranslitSubtitle,
              value: settings.autoTransliterate,
              onChanged: (_) {
                notifier.toggleAutoTransliterate();
                refreshLyrics();
              },
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsLyricsAppearanceSection,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.settingsLyricsFontSize,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${(settings.fontScale * 100).round()}%',
                        key: const Key('settings_lyrics_font_scale_value'),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: context.kotoneTheme.fg(0.70),
                        ),
                      ),
                      if ((settings.fontScale - 1.0).abs() > 0.001)
                        IconButton(
                          tooltip: l10n.settingsLyricsReset100,
                          onPressed: () =>
                              unawaited(notifier.setFontScale(1.0)),
                          icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        ),
                    ],
                  ),
                  Slider(
                    key: const Key('settings_lyrics_font_scale_slider'),
                    min: LyricsSettingsState.minFontScale,
                    max: LyricsSettingsState.maxFontScale,
                    divisions: 16,
                    value: settings.fontScale.clamp(
                      LyricsSettingsState.minFontScale,
                      LyricsSettingsState.maxFontScale,
                    ),
                    label: '${(settings.fontScale * 100).round()}%',
                    onChanged: (v) => unawaited(notifier.setFontScale(v)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsLyricsFontWeight,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    key: const Key('settings_lyrics_font_weight_chips'),
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final option in LyricsFontWeightOption.values)
                        ChoiceChip(
                          key: Key(
                            'settings_lyrics_weight_${option.storageValue}',
                          ),
                          label: Text(_fontWeightLabel(l10n, option)),
                          selected: settings.fontWeight == option,
                          onSelected: (selected) {
                            if (!selected) return;
                            unawaited(notifier.setFontWeight(option));
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.settingsLyricsSubtextSize,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${(settings.subtextScale * 100).round()}%',
                        key: const Key('settings_lyrics_subtext_scale_value'),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: context.kotoneTheme.fg(0.70),
                        ),
                      ),
                      if ((settings.subtextScale - 1.0).abs() > 0.001)
                        IconButton(
                          tooltip: l10n.settingsLyricsReset100,
                          onPressed: () =>
                              unawaited(notifier.setSubtextScale(1.0)),
                          icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        ),
                    ],
                  ),
                  Slider(
                    key: const Key('settings_lyrics_subtext_scale_slider'),
                    min: LyricsSettingsState.minSubtextScale,
                    max: LyricsSettingsState.maxSubtextScale,
                    divisions: 16,
                    value: settings.subtextScale.clamp(
                      LyricsSettingsState.minSubtextScale,
                      LyricsSettingsState.maxSubtextScale,
                    ),
                    label: '${(settings.subtextScale * 100).round()}%',
                    onChanged: (v) => unawaited(notifier.setSubtextScale(v)),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsLyricsSyncSection,
          footer: l10n.settingsLyricsGlobalOffsetFooter,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.settingsLyricsGlobalOffsetTitle,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${settings.globalOffsetMs >= 0 ? '+' : ''}${settings.globalOffsetMs} ms',
                        key: const Key('settings_lyrics_global_offset_value'),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: context.kotoneTheme.fg(0.70),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    key: const Key('settings_lyrics_global_offset_slider'),
                    min: LyricsSettingsState.minGlobalOffsetMs.toDouble(),
                    max: LyricsSettingsState.maxGlobalOffsetMs.toDouble(),
                    divisions: 200,
                    value: settings.globalOffsetMs
                        .clamp(
                          LyricsSettingsState.minGlobalOffsetMs,
                          LyricsSettingsState.maxGlobalOffsetMs,
                        )
                        .toDouble(),
                    label:
                        '${settings.globalOffsetMs >= 0 ? '+' : ''}${settings.globalOffsetMs} ms',
                    onChanged: (v) => unawaited(
                      notifier.setGlobalOffsetMs(((v / 50).round()) * 50),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton(
                        key: const Key('settings_lyrics_global_offset_minus50'),
                        onPressed: () =>
                            unawaited(notifier.adjustGlobalOffsetMs(-50)),
                        child: const Text('-50ms'),
                      ),
                      OutlinedButton(
                        key: const Key('settings_lyrics_global_offset_plus50'),
                        onPressed: () =>
                            unawaited(notifier.adjustGlobalOffsetMs(50)),
                        child: const Text('+50ms'),
                      ),
                      OutlinedButton(
                        key: const Key('settings_lyrics_global_offset_reset'),
                        onPressed: settings.globalOffsetMs == 0
                            ? null
                            : () => unawaited(notifier.resetGlobalOffsetMs()),
                        child: Text(l10n.settingsLyricsOffsetReset),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 歌詞の取得順序
// ---------------------------------------------------------------------------

class LyricsProviderOrderPage extends ConsumerWidget {
  const LyricsProviderOrderPage({super.key});

  static String _providerDescription(
    AppLocalizations l10n,
    LyricsProviderType type,
  ) {
    return switch (type) {
      LyricsProviderType.unison => l10n.lyricsProviderDescUnison,
      LyricsProviderType.betterLyricsCompat =>
        l10n.lyricsProviderDescBetterLyrics,
      LyricsProviderType.amll => l10n.lyricsProviderDescAmll,
      LyricsProviderType.buaaa => l10n.lyricsProviderDescBuaaa,
      LyricsProviderType.liriqo => l10n.lyricsProviderDescLiriqo,
      LyricsProviderType.lrchub => l10n.lyricsProviderDescLrchub,
      LyricsProviderType.lrclib => l10n.lyricsProviderDescLrclib,
      LyricsProviderType.netease => l10n.lyricsProviderDescNetease,
      LyricsProviderType.kugou => l10n.lyricsProviderDescKugou,
      LyricsProviderType.ytmOfficial => l10n.lyricsProviderDescYtmOfficial,
      LyricsProviderType.sample => l10n.lyricsProviderDescSample,
    };
  }

  void _applyAndRefresh(WidgetRef ref) {
    ref.read(lyricsRepositoryProvider).clearCache();
    final hasTrack = ref.read(playerControllerProvider).currentTrack != null;
    if (hasTrack) {
      unawaited(
        ref.read(playerControllerProvider.notifier).retryCurrentLyrics(),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    final order = settings.providerOrder;

    final l10n = context.l10n;
    return _SheetPage(
      pageKey: const Key('settings_lyrics_order_page'),
      title: l10n.settingsLyricsProviderOrderTitle,
      children: [
        SettingsGroup(
          header: l10n.settingsLyricsProviderOrderHeader,
          footer: l10n.settingsLyricsProviderOrderFooter,
          children: [
            ReorderableListView.builder(
              key: const Key('settings_lyrics_order_list'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: (child, index, animation) {
                final surface = context.kotoneTheme;
                return Material(
                  color: surface.isDark
                      ? const Color(0xFF262634)
                      : surface.elevatedBg,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(12),
                  child: child,
                );
              },
              itemCount: order.length,
              onReorderItem: (oldIndex, newIndex) async {
                await notifier.reorderProviders(oldIndex, newIndex);
                _applyAndRefresh(ref);
              },
              itemBuilder: (context, index) {
                final type = order[index];
                final enabled = settings.isProviderEnabled(type);
                final surface = context.kotoneTheme;
                return Column(
                  key: ValueKey<LyricsProviderType>(type),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (index > 0)
                      Divider(
                        height: 1,
                        thickness: 0.5,
                        indent: 48,
                        color: surface.hairline(0.08),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
                              ),
                              child: Icon(
                                Icons.drag_handle_rounded,
                                size: 20,
                                color: surface.fg(0.50),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 22,
                            child: Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: enabled
                                    ? surface.fg(0.70)
                                    : surface.fg(0.30),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  type.displayName,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: enabled
                                        ? surface.foreground
                                        : surface.fg(0.38),
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  _providerDescription(l10n, type),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: enabled
                                        ? surface.fg(0.54)
                                        : surface.fg(0.24),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            key: Key('lyrics_provider_switch_${type.name}'),
                            value: enabled,
                            onChanged: (value) async {
                              await notifier.toggleProviderEnabled(type, value);
                              _applyAndRefresh(ref);
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
        SettingsGroup(
          children: [
            SettingsTile(
              key: const Key('settings_lyrics_order_reset_btn'),
              leadingIcon: Icons.restart_alt_rounded,
              title: l10n.settingsLyricsProviderOrderReset,
              onTap: settings.isDefaultProviderConfig
                  ? null
                  : () async {
                      await notifier.resetProviderPreferences();
                      _applyAndRefresh(ref);
                    },
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 再生と音質
// ---------------------------------------------------------------------------

class AudioSettingsPage extends ConsumerWidget {
  const AudioSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final autoplay = ref.watch(autoplayProvider);
    final playbackSpeed = ref.watch(playbackSpeedProvider);
    final keepScreenOn = ref.watch(keepScreenOnProvider);
    final hideExplicit = ref.watch(hideExplicitProvider);
    final audioQuality = ref.watch(audioQualityProvider);
    final recordHistory = ref.watch(playbackHistoryProvider);
    final l10n = context.l10n;
    return _SheetPage(
      pageKey: const Key('settings_audio_page'),
      title: l10n.settingsCatAudio,
      children: [
        SettingsGroup(
          header: l10n.settingsPlaybackSection,
          children: [
            SettingsSwitchTile(
              key: const Key('settings_autoplay_switch'),
              title: l10n.settingsAutoplayTitle,
              subtitle: l10n.settingsAutoplaySubtitle,
              value: autoplay,
              onChanged: (value) => unawaited(
                ref.read(autoplayProvider.notifier).setEnabled(value),
              ),
            ),
            SettingsTile(
              key: const Key('settings_playback_speed_tile'),
              leadingIcon: Icons.speed_rounded,
              title: l10n.settingsPlaybackSpeedTitle,
              subtitle: l10n.settingsPlaybackSpeedSubtitle(
                formatPlaybackSpeed(playbackSpeed),
              ),
              showChevron: true,
              onTap: () => unawaited(showPlaybackSpeedSheet(context)),
            ),
            if (!kIsWeb)
              SettingsSwitchTile(
                key: const Key('settings_keep_screen_on_switch'),
                title: l10n.settingsKeepScreenOnTitle,
                subtitle: l10n.settingsKeepScreenOnSubtitle,
                value: keepScreenOn,
                onChanged: (value) => unawaited(
                  ref.read(keepScreenOnProvider.notifier).setEnabled(value),
                ),
              ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsAudioQualitySection,
          footer: kIsWeb
              ? l10n.settingsAudioQualityFooterWeb
              : l10n.settingsAudioQualityFooterNative,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: Text(l10n.settingsAudioQualityHigh),
                      selected: audioQuality == AudioQuality.high,
                      onSelected: kIsWeb
                          ? null
                          : (selected) {
                              if (!selected) return;
                              unawaited(
                                ref
                                    .read(audioQualityProvider.notifier)
                                    .setQuality(AudioQuality.high),
                              );
                            },
                    ),
                    ChoiceChip(
                      label: Text(l10n.settingsAudioQualityNormal),
                      selected: audioQuality == AudioQuality.normal,
                      onSelected: kIsWeb
                          ? null
                          : (selected) {
                              if (!selected) return;
                              unawaited(
                                ref
                                    .read(audioQualityProvider.notifier)
                                    .setQuality(AudioQuality.normal),
                              );
                            },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        // Web 版は Cookie を直接送れないため記録しない（設定も出さない）。
        if (!kIsWeb)
          SettingsGroup(
            header: l10n.settingsHistorySection,
            footer: l10n.settingsHistoryFooter,
            children: [
              SettingsSwitchTile(
                key: const Key('settings_playback_history_switch'),
                title: l10n.settingsHistoryTitle,
                value: recordHistory,
                onChanged: (value) => unawaited(
                  ref.read(playbackHistoryProvider.notifier).setEnabled(value),
                ),
              ),
            ],
          ),
        SettingsGroup(
          header: l10n.settingsContentSection,
          footer: l10n.settingsHideExplicitFooter,
          children: [
            SettingsSwitchTile(
              key: const Key('settings_hide_explicit_switch'),
              title: l10n.settingsHideExplicitTitle,
              value: hideExplicit,
              onChanged: (value) => unawaited(
                ref.read(hideExplicitProvider.notifier).setEnabled(value),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 表示とパフォーマンス
// ---------------------------------------------------------------------------

class DisplaySettingsPage extends ConsumerWidget {
  const DisplaySettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    // 折りたたみの開閉で端末初期値が変わったら説明文も追従させる
    MediaQuery.sizeOf(context);
    final deviceDefault = AppLayout.deviceDefaultLandscape();
    final appIconState = ref.watch(appIconProvider);
    final themeModeOption = ref.watch(appThemeModeProvider);
    final accentOption = ref.watch(appAccentColorProvider);
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    return _SheetPage(
      pageKey: const Key('settings_display_page'),
      title: l10n.settingsCatDisplay,
      children: [
        SettingsGroup(
          header: l10n.settingsAppearanceSection,
          footer: l10n.settingsAppearanceFooter,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsThemeTitle,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    key: const Key('settings_theme_mode_chips'),
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final option in AppThemeModeOption.values)
                        ChoiceChip(
                          key: Key('settings_theme_mode_${option.storageKey}'),
                          label: Text(_themeModeLabel(l10n, option)),
                          selected: themeModeOption == option,
                          onSelected: (selected) {
                            if (!selected) return;
                            unawaited(
                              ref
                                  .read(appThemeModeProvider.notifier)
                                  .setThemeMode(option),
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.settingsAccentColorTitle,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        _accentColorLabel(l10n, accentOption),
                        key: const Key('settings_accent_color_label'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: surface.fg(0.62),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    key: const Key('settings_accent_color_swatches'),
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final option in AppAccentColorOption.values)
                        _AccentColorSwatch(
                          key: Key(
                            'settings_accent_color_${option.storageKey}',
                          ),
                          option: option,
                          selected: accentOption == option,
                          onTap: () => unawaited(
                            ref
                                .read(appAccentColorProvider.notifier)
                                .setAccentColor(option),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (!kIsWeb)
              SettingsTile(
                key: const Key('settings_app_icon_tile'),
                title: l10n.settingsAppIconTitle,
                subtitle: appIconState.currentVariant.displayName,
                trailing: const AppIconBadge(
                  key: Key('settings_app_icon_preview_badge'),
                  size: 30,
                  borderRadius: 8,
                  semanticLabel: null,
                ),
                showChevron: true,
                onTap: () =>
                    _pushSheetPage(context, (_) => const AppIconSettingsPage()),
              ),
          ],
        ),
        SettingsGroup(
          children: [
            SettingsSwitchTile(
              title: l10n.settingsLowPowerTitle,
              subtitle: l10n.settingsLowPowerSubtitle,
              value: settings.lowPowerMode,
              onChanged: (_) => notifier.toggleLowPowerMode(),
            ),
            SettingsSwitchTile(
              key: const Key('settings_landscape_layout_switch'),
              title: l10n.settingsLandscapeTitle,
              subtitle: l10n.settingsLandscapeSubtitle(
                deviceDefault ? l10n.commonOn : l10n.commonOff,
              ),
              value: AppLayout.effectiveLandscape(
                settings,
                deviceDefaultLandscape: deviceDefault,
              ),
              onChanged: notifier.setLandscapeLayout,
            ),
            SettingsSwitchTile(
              title: l10n.settingsPerfOverlayTitle,
              subtitle: l10n.settingsPerfOverlaySubtitle,
              value: settings.showPerformanceOverlay,
              onChanged: (_) => notifier.togglePerformanceOverlay(),
            ),
          ],
        ),
      ],
    );
  }
}

class AppIconSettingsPage extends ConsumerWidget {
  const AppIconSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final iconState = ref.watch(appIconProvider);
    final notifier = ref.read(appIconProvider.notifier);
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    final l10n = context.l10n;

    Future<void> handleSelect(AppIconVariant variant) async {
      final ok = await notifier.selectVariant(variant);
      if (!context.mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (ok) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              isAndroid
                  ? l10n.settingsAppIconChangedAndroid(variant.displayName)
                  : l10n.settingsAppIconChangedIos(variant.displayName),
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        final msg =
            ref.read(appIconProvider).errorMessage ??
            l10n.settingsAppIconChangeFailed;
        messenger?.showSnackBar(
          SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
        );
      }
    }

    return _SheetPage(
      pageKey: const Key('settings_app_icon_page'),
      title: l10n.settingsAppIconTitle,
      children: [
        if (!iconState.isSupported)
          SettingsGroup(
            children: [
              SettingsTile(
                title: l10n.settingsAppIconUnsupportedTitle,
                subtitle: l10n.settingsAppIconUnsupportedSubtitle,
              ),
            ],
          ),
        for (final style in AppIconStyle.values)
          SettingsGroup(
            header: style.label,
            footer: style.description,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 14,
                  children: [
                    for (final variant in AppIconVariant.forStyle(style))
                      _AppIconOptionTile(
                        key: Key('app_icon_option_${variant.id}'),
                        variant: variant,
                        selected: iconState.currentVariant == variant,
                        enabled: iconState.isSupported && !iconState.isApplying,
                        onTap: () => unawaited(handleSelect(variant)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        SettingsGroup(
          footer: isAndroid
              ? l10n.settingsAppIconFooterAndroid
              : l10n.settingsAppIconFooterIos,
          children: [
            SettingsTile(
              key: const Key('settings_app_icon_reset_btn'),
              title: l10n.settingsAppIconReset,
              accent: true,
              onTap:
                  iconState.isSupported &&
                      !iconState.isApplying &&
                      !iconState.currentVariant.isDefault
                  ? () => unawaited(handleSelect(AppIconVariant.defaultVariant))
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _AppIconOptionTile extends StatelessWidget {
  const _AppIconOptionTile({
    super.key,
    required this.variant,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final AppIconVariant variant;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final accentColor = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: 68,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        behavior: HitTestBehavior.opaque,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: selected ? accentColor : surface.hairline(0.14),
                        width: selected ? 2.2 : 1.0,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: Image.asset(
                        variant.previewAssetPath,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 56,
                          height: 56,
                          color: surface.fill(0.08),
                          child: Icon(
                            Icons.music_note_rounded,
                            color: surface.fg(0.54),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: -3,
                      bottom: -3,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: accentColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: surface.cardBg, width: 1.5),
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: surface.onAccent,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                variant.color.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? surface.foreground : surface.fg(0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccentColorSwatch extends StatelessWidget {
  const _AccentColorSwatch({
    super.key,
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AppAccentColorOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final fillColor = option.resolveFor(surface.brightness);
    final checkColor = option.onAccentFor(surface.brightness);
    return Semantics(
      button: true,
      selected: selected,
      label: _accentColorLabel(context.l10n, option),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: AnimatedContainer(
            duration: AppMotion.fast,
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: fillColor,
              border: Border.all(
                color: selected ? surface.foreground : surface.hairline(0.22),
                width: selected ? 2.4 : 1.0,
              ),
            ),
            child: selected
                ? Icon(Icons.check_rounded, size: 18, color: checkColor)
                : null,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// ストレージ・ダウンロード
// ---------------------------------------------------------------------------

class StorageSettingsPage extends ConsumerStatefulWidget {
  const StorageSettingsPage({super.key});

  @override
  ConsumerState<StorageSettingsPage> createState() =>
      _StorageSettingsPageState();
}

class _StorageSettingsPageState extends ConsumerState<StorageSettingsPage> {
  int _cachedCount = 0;
  bool _clearingCache = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshCacheCount());
  }

  Future<void> _refreshCacheCount() async {
    final count = await ref.read(lyricsCacheStoreProvider).count();
    if (mounted) setState(() => _cachedCount = count);
  }

  Future<void> _clearCaches() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    try {
      await ref.read(lyricsRepositoryProvider).clearAllCaches();
      await ref.read(lyricsTranslationServiceProvider).clearCache();
      await _refreshCacheCount();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.settingsCacheCleared)),
        );
      }
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _SheetPage(
      pageKey: const Key('settings_storage_page'),
      title: l10n.settingsCatStorage,
      children: [
        SettingsGroup(
          header: l10n.settingsCacheSection,
          children: [
            SettingsTile(
              title: l10n.settingsCacheCount(_cachedCount),
              subtitle: l10n.settingsCacheSubtitle,
              trailing: OutlinedButton(
                key: const Key('settings_clear_cache_btn'),
                onPressed: _clearingCache ? null : _clearCaches,
                child: _clearingCache
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.commonClear),
              ),
            ),
          ],
        ),
        const _DownloadsGroup(),
      ],
    );
  }
}

/// アカウントから開くダウンロード詳細。ストレージのダウンロード欄と同じ部品を使う。
class DownloadsSettingsPage extends StatelessWidget {
  const DownloadsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return _SheetPage(
      pageKey: const Key('settings_downloads_page'),
      title: context.l10n.accountDownloads,
      children: const [_DownloadsGroup()],
    );
  }
}

class _DownloadsGroup extends ConsumerStatefulWidget {
  const _DownloadsGroup();

  @override
  ConsumerState<_DownloadsGroup> createState() => _DownloadsGroupState();
}

class _DownloadsGroupState extends ConsumerState<_DownloadsGroup> {
  bool _clearing = false;

  Future<void> _clearDownloads() async {
    if (_clearing) return;
    final l10n = context.l10n;
    final ok = await _confirm(
      context,
      title: l10n.settingsClearAllDownloadsTitle,
      message: l10n.settingsClearAllDownloadsMessage,
      confirmLabel: l10n.settingsClearAllDownloads,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _clearing = true);
    try {
      await ref.read(downloadControllerProvider.notifier).clearAllDownloads();
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsDownloadsCleared)),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsDownloadsClearFailed('$e'))),
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  String _formatLastRefreshed(AppLocalizations l10n, DateTime? dt) {
    if (dt == null) return l10n.settingsSmartLastRefreshedNever;
    final diff = DateTime.now().toUtc().difference(dt.toUtc());
    if (diff.inMinutes < 1) return l10n.settingsSmartLastRefreshedJustNow;
    if (diff.inMinutes < 60) {
      return l10n.settingsSmartLastRefreshedMinutesAgo(diff.inMinutes);
    }
    if (diff.inHours < 24) {
      return l10n.settingsSmartLastRefreshedHoursAgo(diff.inHours);
    }
    return l10n.settingsSmartLastRefreshedDaysAgo(diff.inDays);
  }

  @override
  Widget build(BuildContext context) {
    final downloads = ref.watch(downloadControllerProvider);
    final smart = downloads.smartSettings;
    final notifier = ref.read(downloadControllerProvider.notifier);
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsGroup(
          header: l10n.settingsSmartDownloadsSection,
          footer: l10n.settingsSmartDownloadsFooter,
          children: [
            SettingsTile(
              title: l10n.settingsSmartDownloadsSection,
              subtitle: smart.enabled
                  ? l10n.settingsSmartDownloadsSummary(
                      smart.maxTracks,
                      smart.estimatedSizeMb.round(),
                      _formatLastRefreshed(l10n, smart.lastRefreshedAt),
                    )
                  : l10n.commonOff,
              trailing: Switch(
                key: const Key('settings_smart_downloads_switch'),
                value: smart.enabled,
                onChanged: (value) =>
                    unawaited(notifier.setSmartDownloadsEnabled(value)),
              ),
            ),
            if (smart.enabled) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Slider(
                  key: const Key('settings_smart_downloads_slider'),
                  value: smart.maxTracks.toDouble(),
                  min: 20,
                  max: 500,
                  divisions: 48,
                  activeColor: const Color(0xFF4DA3FF),
                  onChanged: (v) => unawaited(
                    notifier.setSmartDownloadMaxTracks((v / 10).round() * 10),
                  ),
                ),
              ),
              SettingsTile(
                title: l10n.settingsSmartDownloadsRecentTitle,
                subtitle: l10n.settingsSmartDownloadsRecentSubtitle,
                trailing: Switch(
                  key: const Key('settings_smart_recent_switch'),
                  value: smart.includeRecentlyPlayed,
                  onChanged: (value) =>
                      unawaited(notifier.setSmartIncludeRecentlyPlayed(value)),
                ),
              ),
              SettingsTile(
                title: l10n.settingsSmartDownloadsRefreshTitle,
                subtitle: downloads.isSmartRefreshing
                    ? l10n.settingsSmartDownloadsRefreshing
                    : l10n.settingsSmartDownloadsRefreshSubtitle,
                trailing: OutlinedButton(
                  key: const Key('settings_smart_refresh_btn'),
                  onPressed: downloads.isSmartRefreshing
                      ? null
                      : () => unawaited(notifier.refreshSmartDownloads()),
                  child: downloads.isSmartRefreshing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(l10n.commonUpdate),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SettingsGroup(
          header: l10n.settingsOfflineDownloadsSection,
          footer: l10n.settingsOfflineDownloadsFooter,
          children: [
            SettingsTile(
              title: l10n.settingsOfflineDownloadsCount(
                downloads.count,
                downloads.formattedTotalSize,
              ),
              trailing: OutlinedButton(
                key: const Key('settings_clear_downloads_btn'),
                onPressed: (_clearing || downloads.count == 0)
                    ? null
                    : _clearDownloads,
                child: _clearing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.settingsClearAllDownloads),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Unison / BetterLyrics
// ---------------------------------------------------------------------------

class UnisonSettingsPage extends ConsumerWidget {
  const UnisonSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unisonState = ref.watch(unisonCommunityProvider);
    final startupTab = ref.watch(startupTabProvider);
    final localeOption = ref.watch(appLocaleProvider);
    final l10n = context.l10n;
    return _SheetPage(
      pageKey: const Key('settings_unison_page'),
      title: l10n.settingsCatGeneral,
      children: [
        SettingsGroup(
          header: l10n.settingsGeneralSection,
          footer: l10n.settingsGeneralFooter,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsLanguageTitle,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    key: const Key('settings_app_locale_chips'),
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final option in AppLocaleOption.values)
                        ChoiceChip(
                          key: Key('settings_app_locale_${option.storageKey}'),
                          label: Text(_localeOptionLabel(l10n, option)),
                          selected: localeOption == option,
                          onSelected: (selected) {
                            if (!selected) return;
                            unawaited(
                              ref
                                  .read(appLocaleProvider.notifier)
                                  .setLocaleOption(option),
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsStartupTabTitle,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    key: const Key('settings_startup_tab_chips'),
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final tab in StartupTab.values)
                        ChoiceChip(
                          key: Key('settings_startup_tab_${tab.storageValue}'),
                          label: Text(_startupTabLabel(l10n, tab)),
                          selected: startupTab == tab,
                          onSelected: (selected) {
                            if (!selected) return;
                            unawaited(
                              ref.read(startupTabProvider.notifier).setTab(tab),
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsBackupSection,
          footer: l10n.settingsBackupFooter,
          children: [
            SettingsTile(
              key: const Key('settings_backup_export_tile'),
              leadingIcon: Icons.upload_rounded,
              title: l10n.settingsBackupExport,
              showChevron: true,
              onTap: () => unawaited(_exportSettings(context)),
            ),
            SettingsTile(
              key: const Key('settings_backup_import_tile'),
              leadingIcon: Icons.download_rounded,
              title: l10n.settingsBackupImport,
              showChevron: true,
              onTap: () => unawaited(_importSettings(context, ref)),
            ),
          ],
        ),
        SettingsGroup(
          header: 'Unison / BetterLyrics',
          footer: l10n.settingsUnisonFooter,
          children: [
            SettingsTile(
              title: l10n.settingsUnisonCurrentKeyId,
              trailing: unisonState.keyId == null
                  ? null
                  : _UnisonKeyBadge(registered: unisonState.isKeyRegistered),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  unisonState.shortKeyId ?? l10n.settingsUnisonKeyNotGenerated,
                  key: const Key('settings_unison_key_id_text'),
                  style: TextStyle(
                    fontFamily: unisonState.shortKeyId != null
                        ? 'monospace'
                        : null,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: context.kotoneTheme.foreground,
                  ),
                ),
              ),
            ),
            SettingsTile(
              key: const Key('settings_unison_export_btn'),
              leadingIcon: Icons.upload_file_rounded,
              title: l10n.settingsUnisonExportId,
              showChevron: true,
              onTap: unisonState.isLoadingIdentity
                  ? null
                  : () => unawaited(_exportIdentity(context, ref)),
            ),
            SettingsTile(
              key: const Key('settings_unison_import_btn'),
              leadingIcon: Icons.download_rounded,
              title: l10n.settingsUnisonImportId,
              showChevron: true,
              onTap: unisonState.isLoadingIdentity
                  ? null
                  : () => unawaited(_importIdentity(context, ref)),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _exportSettings(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    try {
      final exportedJson = await SettingsBackupService.exportToJson();
      if (!context.mounted) return;
      final copied = await showStackedSheet<bool>(
        context,
        builder: (sheetContext) => StackedSheetPage(
          key: const Key('settings_backup_export_sheet'),
          title: sheetContext.l10n.settingsBackupExportTitle,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(false),
              child: Text(sheetContext.l10n.commonClose),
            ),
            if (!kIsWeb)
              OutlinedButton.icon(
                key: const Key('settings_backup_share_btn'),
                onPressed: () async {
                  await SharePlus.instance.share(
                    ShareParams(
                      text: exportedJson,
                      subject: sheetContext.l10n.settingsBackupShareSubject,
                    ),
                  );
                },
                icon: const Icon(Icons.share_rounded, size: 16),
                label: Text(sheetContext.l10n.commonShare),
              ),
            FilledButton.icon(
              key: const Key('settings_backup_copy_btn'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: exportedJson));
                if (sheetContext.mounted) {
                  Navigator.of(sheetContext).pop(true);
                }
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(sheetContext.l10n.commonCopy),
            ),
          ],
          children: [
            Text(
              sheetContext.l10n.settingsBackupExportNotice,
              style: TextStyle(
                fontSize: 12.5,
                color: sheetContext.kotoneTheme.fg(0.70),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: sheetContext.kotoneTheme.isDark
                    ? Colors.black.withValues(alpha: 0.35)
                    : sheetContext.kotoneTheme.elevatedBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: sheetContext.kotoneTheme.hairline(0.12),
                ),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  exportedJson,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: sheetContext.kotoneTheme.fg(0.78),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
      if (copied == true) {
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.settingsBackupCopied)),
        );
      }
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.settingsBackupExportFailed('$e'))),
      );
    }
  }

  Future<void> _importSettings(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    final raw = await showStackedSheet<String>(
      context,
      builder: (_) => const _SettingsBackupImportSheet(),
    );
    if (raw == null || raw.trim().isEmpty || !context.mounted) return;
    final ParsedSettingsBackup parsed;
    try {
      parsed = SettingsBackupService.parseAndValidate(raw);
    } on SettingsBackupException catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    final ignoredNote = parsed.ignoredUnknownKeys.isEmpty
        ? ''
        : l10n.settingsBackupIgnoredKeysNote(parsed.ignoredUnknownKeys.length);
    final confirmed = await _confirm(
      context,
      title: l10n.settingsBackupImport,
      message:
          '${l10n.settingsBackupConfirmMessage(parsed.applicableCount)}$ignoredNote',
      confirmLabel: l10n.commonApply,
    );
    if (!confirmed || !context.mounted) return;
    try {
      final result = await SettingsBackupService.applyBackup(parsed, ref: ref);
      final postL10n = context.mounted ? context.l10n : l10n;
      final summary = result.warningMessage != null
          ? postL10n.settingsBackupImportedWithWarning(
              result.appliedCount,
              result.warningMessage!,
            )
          : postL10n.settingsBackupImported(result.appliedCount);
      messenger?.showSnackBar(SnackBar(content: Text(summary)));
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.settingsBackupImportFailed('$e'))),
      );
    }
  }

  Future<void> _exportIdentity(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final exportedJson = await ref
          .read(unisonCommunityProvider.notifier)
          .exportIdentityJson();
      if (!context.mounted) return;
      final copied = await showStackedSheet<bool>(
        context,
        builder: (sheetContext) => StackedSheetPage(
          key: const Key('unison_export_sheet'),
          title: sheetContext.l10n.settingsUnisonExportTitle,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(false),
              child: Text(sheetContext.l10n.commonClose),
            ),
            FilledButton.icon(
              key: const Key('settings_unison_copy_json_btn'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: exportedJson));
                if (sheetContext.mounted) {
                  Navigator.of(sheetContext).pop(true);
                }
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(sheetContext.l10n.commonCopy),
            ),
          ],
          children: [
            Text(
              sheetContext.l10n.settingsUnisonExportWarning,
              style: TextStyle(
                fontSize: 12.5,
                color: sheetContext.kotoneTheme.isDark
                    ? const Color(0xFFFBBF24)
                    : const Color(0xFFB45309),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: sheetContext.kotoneTheme.isDark
                    ? Colors.black.withValues(alpha: 0.35)
                    : sheetContext.kotoneTheme.elevatedBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: sheetContext.kotoneTheme.hairline(0.12),
                ),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  exportedJson,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: sheetContext.kotoneTheme.fg(0.78),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
      if (copied == true) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.settingsUnisonExportCopied)),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsUnisonExportFailed('$e'))),
      );
    }
  }

  Future<void> _importIdentity(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final rawJson = await showStackedSheet<String>(
      context,
      builder: (_) => const _UnisonImportSheet(),
    );
    if (rawJson == null || rawJson.isEmpty) return;
    try {
      final newKeyId = await ref
          .read(unisonCommunityProvider.notifier)
          .importIdentityJson(rawJson);
      final shortId = newKeyId.length > 16
          ? '${newKeyId.substring(0, 8)}…${newKeyId.substring(newKeyId.length - 8)}'
          : newKeyId;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsUnisonImported(shortId))),
      );
    } on FormatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsUnisonImportFailed('$e'))),
      );
    }
  }
}

class _UnisonKeyBadge extends StatelessWidget {
  const _UnisonKeyBadge({required this.registered});

  final bool registered;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final color = registered
        ? (surface.isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D))
        : (surface.isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        registered
            ? l10n.settingsUnisonRegistered
            : l10n.settingsUnisonLocalCreated,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _SettingsBackupImportSheet extends StatefulWidget {
  const _SettingsBackupImportSheet();

  @override
  State<_SettingsBackupImportSheet> createState() =>
      _SettingsBackupImportSheetState();
}

class _SettingsBackupImportSheetState
    extends State<_SettingsBackupImportSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return StackedSheetPage(
      key: const Key('settings_backup_import_sheet'),
      title: l10n.settingsBackupImportTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('settings_backup_import_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(l10n.settingsBackupImportAction),
        ),
      ],
      children: [
        Text(
          l10n.settingsBackupImportPrompt,
          style: TextStyle(fontSize: 12.5, color: context.kotoneTheme.fg(0.70)),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('settings_backup_import_field'),
          controller: _controller,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '{"app": "kotone-mobile-settings", "version": 1, ...}',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}

class _UnisonImportSheet extends StatefulWidget {
  const _UnisonImportSheet();

  @override
  State<_UnisonImportSheet> createState() => _UnisonImportSheetState();
}

class _UnisonImportSheetState extends State<_UnisonImportSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return StackedSheetPage(
      key: const Key('unison_import_sheet'),
      title: l10n.settingsUnisonImportTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('settings_unison_import_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(l10n.settingsUnisonImportAction),
        ),
      ],
      children: [
        Text(
          l10n.settingsUnisonImportPrompt,
          style: TextStyle(fontSize: 12.5, color: context.kotoneTheme.fg(0.70)),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('settings_unison_import_field'),
          controller: _controller,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '{"version": 1, "keyId": "...", ...}',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Kotone について
// ---------------------------------------------------------------------------

class AboutSettingsPage extends StatelessWidget {
  const AboutSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return _SheetPage(
      pageKey: const Key('settings_about_page'),
      title: l10n.settingsCatAbout,
      children: [
        const SettingsGroup(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  AppIconBadge(
                    key: Key('about_brand_app_icon'),
                    size: 48,
                    borderRadius: 12,
                    semanticLabel: 'Kotone',
                  ),
                  SizedBox(width: 14),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: VersionLine(showBuild: true),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!kIsWeb) const _UpdateChannelSettings(),
        SettingsGroup(
          header: l10n.settingsLicensesSection,
          footer: l10n.settingsLicensesFooter,
          children: [
            SettingsTile(title: l10n.settingsLicenseMit),
            SettingsTile(title: l10n.settingsLicenseEjs),
            SettingsTile(
              title: l10n.settingsOpenUnison,
              accent: true,
              trailing: Icon(
                Icons.open_in_new_rounded,
                size: 18,
                color: context.kotoneTheme.fg(0.45),
              ),
              onTap: () =>
                  unawaited(_openExternal('https://unison.betterlyrics.org/')),
            ),
            SettingsTile(
              title: l10n.accountChangelog,
              accent: true,
              trailing: Icon(
                Icons.open_in_new_rounded,
                size: 18,
                color: context.kotoneTheme.fg(0.45),
              ),
              onTap: () => unawaited(_openExternal(changelogUrl)),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsDiagnosticsSection,
          children: [
            SettingsTile(
              key: const Key('settings_copy_device_log_tile'),
              title: l10n.settingsCopyDiagnosticsTitle,
              subtitle: l10n.settingsCopyDiagnosticsSubtitle,
              trailing: Icon(
                Icons.copy_rounded,
                size: 18,
                color: context.kotoneTheme.fg(0.45),
              ),
              onTap: () {
                final text = DeviceLog.dump();
                unawaited(
                  Clipboard.setData(
                    ClipboardData(text: text.isEmpty ? '(no logs)' : text),
                  ),
                );
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(
                    content: Text(l10n.settingsCopyDiagnosticsDone),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 共通
// ---------------------------------------------------------------------------

/// アップデートの受け取り方の切替と認証情報の入力。
///
/// 表示ラベルは中立なものだけを使う。認証情報は secure storage に
/// 保存し、ここでは保存済みかどうかとユーザー名だけを表示する。
class _UpdateChannelSettings extends ConsumerStatefulWidget {
  const _UpdateChannelSettings();

  @override
  ConsumerState<_UpdateChannelSettings> createState() =>
      _UpdateChannelSettingsState();
}

class _UpdateChannelSettingsState
    extends ConsumerState<_UpdateChannelSettings> {
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _hasSavedCredential = false;
  bool _saving = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCredential());
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loadCredential() async {
    final credential = await ref
        .read(updateChannelStoreProvider)
        .loadCredential();
    if (!mounted || credential == null) return;
    setState(() {
      _hasSavedCredential = true;
      if (_usernameController.text.isEmpty) {
        _usernameController.text = credential.username;
      }
    });
  }

  Future<void> _saveCredential() async {
    final l10n = context.l10n;
    final credential = UpdateCredential(
      username: _usernameController.text.trim(),
      password: _passwordController.text,
    );
    if (!credential.isValid) {
      setState(() => _message = l10n.settingsUpdateMissingCredentials);
      return;
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await ref.read(updateChannelStoreProvider).saveCredential(credential);
      if (!mounted) return;
      setState(() {
        _hasSavedCredential = true;
        _passwordController.clear();
        _message = l10n.settingsUpdateSaved;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _message = l10n.settingsUpdateSaveFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearCredential() async {
    final l10n = context.l10n;
    try {
      await ref.read(updateChannelStoreProvider).clearCredential();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _hasSavedCredential = false;
      _usernameController.clear();
      _passwordController.clear();
      _message = l10n.settingsUpdateDeleted;
    });
  }

  @override
  Widget build(BuildContext context) {
    final channel = ref.watch(updateChannelProvider);
    final isEarly = channel == UpdateChannel.early;
    final l10n = context.l10n;
    return SettingsGroup(
      header: l10n.settingsUpdateSection,
      footer: isEarly
          ? l10n.settingsUpdateFooterEarly
          : l10n.settingsUpdateFooterStandard,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  key: const Key('update_channel_standard_chip'),
                  label: Text(l10n.settingsUpdateStandard),
                  selected: !isEarly,
                  onSelected: (selected) {
                    if (!selected) return;
                    unawaited(
                      ref
                          .read(updateChannelProvider.notifier)
                          .setChannel(UpdateChannel.standard),
                    );
                  },
                ),
                ChoiceChip(
                  key: const Key('update_channel_early_chip'),
                  label: Text(l10n.settingsUpdateEarly),
                  selected: isEarly,
                  onSelected: (selected) {
                    if (!selected) return;
                    unawaited(
                      ref
                          .read(updateChannelProvider.notifier)
                          .setChannel(UpdateChannel.early),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        if (isEarly)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('update_credential_username_field'),
                  controller: _usernameController,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: l10n.settingsUpdateUsername,
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('update_credential_password_field'),
                  controller: _passwordController,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: l10n.settingsUpdatePassword,
                    hintText: _hasSavedCredential
                        ? l10n.settingsUpdatePasswordSaved
                        : null,
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton(
                      key: const Key('update_credential_save_btn'),
                      onPressed: _saving
                          ? null
                          : () => unawaited(_saveCredential()),
                      child: Text(l10n.commonSave),
                    ),
                    if (_hasSavedCredential) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        key: const Key('update_credential_clear_btn'),
                        onPressed: () => unawaited(_clearCredential()),
                        child: Text(l10n.settingsUpdateClearCredential),
                      ),
                    ],
                  ],
                ),
                if (_message != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _message!,
                    key: const Key('update_credential_message'),
                    style: TextStyle(
                      fontSize: 12,
                      color: context.kotoneTheme.fg(0.60),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

Future<void> _openExternal(String url) async {
  final uri = Uri.tryParse(url);
  if (uri != null) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// 確認用の重ねシート。確定なら true。
Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final result = await showStackedSheet<bool>(
    context,
    builder: (sheetContext) => StackedSheetPage(
      key: const Key('confirm_sheet'),
      title: title,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(sheetContext).pop(false),
          child: Text(sheetContext.l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('sheet_confirm_btn'),
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFE11D48),
                  foregroundColor: Colors.white,
                )
              : null,
          onPressed: () => Navigator.of(sheetContext).pop(true),
          child: Text(confirmLabel),
        ),
      ],
      children: [
        Text(
          message,
          style: TextStyle(
            fontSize: 13.5,
            color: sheetContext.kotoneTheme.fg(0.72),
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}

String _fontWeightLabel(AppLocalizations l10n, LyricsFontWeightOption option) {
  return switch (option) {
    LyricsFontWeightOption.themeDefault => l10n.settingsLyricsFontWeightDefault,
    LyricsFontWeightOption.light => l10n.settingsLyricsFontWeightLight,
    LyricsFontWeightOption.regular => l10n.settingsLyricsFontWeightRegular,
    LyricsFontWeightOption.medium => l10n.settingsLyricsFontWeightMedium,
    LyricsFontWeightOption.semiBold => l10n.settingsLyricsFontWeightSemiBold,
    LyricsFontWeightOption.bold => l10n.settingsLyricsFontWeightBold,
    LyricsFontWeightOption.extraBold => l10n.settingsLyricsFontWeightExtraBold,
  };
}

String _themeModeLabel(AppLocalizations l10n, AppThemeModeOption option) {
  return switch (option) {
    AppThemeModeOption.system => l10n.settingsThemeSystem,
    AppThemeModeOption.light => l10n.settingsThemeLight,
    AppThemeModeOption.dark => l10n.settingsThemeDark,
  };
}

String _accentColorLabel(AppLocalizations l10n, AppAccentColorOption option) {
  return switch (option) {
    AppAccentColorOption.rose => l10n.settingsAccentRose,
    AppAccentColorOption.sunset => l10n.settingsAccentSunset,
    AppAccentColorOption.amber => l10n.settingsAccentAmber,
    AppAccentColorOption.emerald => l10n.settingsAccentEmerald,
    AppAccentColorOption.ocean => l10n.settingsAccentOcean,
    AppAccentColorOption.violet => l10n.settingsAccentViolet,
    AppAccentColorOption.mono => l10n.settingsAccentMono,
  };
}

String _startupTabLabel(AppLocalizations l10n, StartupTab tab) {
  return switch (tab) {
    StartupTab.home => l10n.navHome,
    StartupTab.search => l10n.navSearch,
    StartupTab.library => l10n.navLibrary,
  };
}

String _localeOptionLabel(AppLocalizations l10n, AppLocaleOption option) {
  return switch (option) {
    AppLocaleOption.system => l10n.settingsLanguageSystem,
    AppLocaleOption.ja => l10n.settingsLanguageJa,
    AppLocaleOption.en => l10n.settingsLanguageEn,
  };
}
