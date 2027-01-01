import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_layout.dart';
import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_motion.dart';
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/app_message.dart';
import '../../../../core/discord_invite.dart';
import '../../../../core/network/network_status.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../../../l10n/locale_format.dart';
import '../../../auth/domain/auth_models.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../discord_presence/domain/ios_discord_relay_models.dart';
import '../../../discord_presence/presentation/providers/discord_presence_provider.dart';
import '../../../discord_presence/presentation/providers/ios_discord_relay_provider.dart';
import '../../../discord_presence/presentation/widgets/ios_discord_pair_sheet.dart';
import '../../../tv/presentation/screens/tv_login_sender_sheet.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/download_queue_labels.dart';
import '../../../tv/presentation/screens/tv_phone_login_view.dart';
import '../../../tv/presentation/widgets/tv_update_dialog.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../feedback/domain/feedback_models.dart';
import '../../../feedback/presentation/feedback_form_page.dart';
import '../../../feedback/presentation/providers/feedback_providers.dart';
import '../../../lyrics/domain/hidden_lyrics_models.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/hidden_lyrics_provider.dart';
import '../../../station/presentation/providers/station_hidden_provider.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/providers/unison_community_provider.dart';
import '../../../lyrics/presentation/widgets/lyrics_offset_control.dart';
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
import '../providers/thermal_power_provider.dart';
import '../providers/video_quality_provider.dart';
import '../widgets/app_icon_badge.dart';
import '../widgets/playback_speed_sheet.dart';
import '../widgets/video_quality_sheet.dart';
import 'privacy_page.dart';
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
          sheetPageRoute((_) => const SettingsTopPage()),
          if (widget.openLyricsProviderOrder) ...[
            sheetPageRoute((_) => const LyricsSettingsPage()),
            sheetPageRoute((_) => const LyricsProviderOrderPage()),
          ],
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
    final l10n = context.l10n;
    final authState = ref.watch(authControllerProvider);
    final isTvMode = ref.watch(isTvModeProvider);
    final showTvLoginEntry =
        !isWebRuntime &&
        !isTvMode &&
        authState.isSignedIn &&
        authState.credentials != null &&
        !authState.credentials!.isServerManaged;

    // ログアウトは設定トップ最下部のみに置く（ここには重複させない）。
    return SheetPage(
      pageKey: const Key('account_sheet_page'),
      title: l10n.accountTitle,
      children: [
        const _AccountCard(showActions: true),
        if (showTvLoginEntry)
          SettingsGroup(
            children: [
              SettingsTile(
                key: const Key('account_sign_in_tv_tile'),
                leadingIcon: Icons.tv_rounded,
                title: l10n.tvLoginAccountEntryTitle,
                subtitle: l10n.tvLoginAccountEntrySubtitle,
                showChevron: true,
                onTap: () => unawaited(showTvLoginSenderSheet(context)),
              ),
            ],
          ),
      ],
    );
  }
}

/// ログアウト確認（設定トップ最下部）。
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
                  isWebRuntime
                      ? context.l10n.webAccountAppOnlyNotice
                      : context.l10n.accountSignInPrompt,
                  style: TextStyle(fontSize: 12.5, color: surface.fg(0.70)),
                ),
        ),
        if (showChevron)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 6),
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

  Future<void> _openTvPhoneLogin(BuildContext context) async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (routeContext) => Scaffold(
          backgroundColor: routeContext.kotoneTheme.scaffoldBg,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: TvPhoneLoginView(
                onCompleted: () => Navigator.of(routeContext).pop(),
                onCancel: () => Navigator.of(routeContext).pop(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final isTvMode = ref.watch(isTvModeProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!authState.isSignedIn) ...[
          const SizedBox(height: 12),
          if (isTvMode)
            FilledButton.icon(
              key: const Key('account_tv_phone_login_btn'),
              onPressed: () => unawaited(_openTvPhoneLogin(context)),
              icon: const Icon(Icons.phonelink_lock_rounded, size: 18),
              label: Text(context.l10n.tvLoginTitle),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (isWebRuntime)
                  FilledButton.icon(
                    key: const Key('account_web_sign_in_btn'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                      visualDensity: VisualDensity.standard,
                    ),
                    onPressed: () =>
                        unawaited(showWebAppInstallDialog(context)),
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: Text(context.l10n.accountSignIn),
                  )
                else ...[
                  FilledButton.icon(
                    onPressed: () => context.push('/auth/login'),
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: Text(context.l10n.accountSignInGoogle),
                  ),
                  OutlinedButton.icon(
                    key: const Key('account_paste_cookie_btn'),
                    onPressed: () => unawaited(_showCookieSheet(context, ref)),
                    icon: const Icon(Icons.key_rounded, size: 18),
                    label: Text(context.l10n.accountPasteCookie),
                  ),
                ],
              ],
            ),
        ],
        if (authState.errorMessage != null) ...[
          const SizedBox(height: 8),
          Text(
            context.l10n.resolveAppMessage(authState.errorMessage!),
            style: const TextStyle(fontSize: 12, color: Color(0xFFF87171)),
          ),
        ],
      ],
    );
  }

  Future<void> _showCookieSheet(BuildContext context, WidgetRef ref) async {
    if (isWebRuntime) {
      await showWebAppInstallDialog(context);
      return;
    }
    final presenter = AppMessagePresenter.of(context);
    final l10n = context.l10n;
    final rawCookie = await showStackedSheet<String>(
      context,
      builder: (_) => const _CookieSignInSheet(),
    );
    if (rawCookie == null || rawCookie.isEmpty || !context.mounted) return;

    if (YtmAuthCredentials.parseFromCookieHeader(rawCookie) == null) {
      presenter.show(
        l10n.accountCookieMissing,
        severity: AppMessageSeverity.warning,
      );
      return;
    }
    final ok = await ref
        .read(authControllerProvider.notifier)
        .signInWithCookieHeader(rawCookie);
    presenter.show(
      ok
          ? l10n.accountSignInSuccess
          : (ref.read(authControllerProvider).errorMessage != null
                ? l10n.resolveAppMessage(
                    ref.read(authControllerProvider).errorMessage!,
                  )
                : l10n.accountSignInFailed),
      severity: ok ? AppMessageSeverity.success : AppMessageSeverity.error,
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
      String? trailingText,
    }) {
      return SettingsTile(
        key: Key(keyName),
        leadingIcon: icon,
        title: title,
        trailingText: trailingText,
        showChevron: true,
        onTap: () => pushSheetPage(context, page),
      );
    }

    final l10n = context.l10n;
    final authState = ref.watch(authControllerProvider);
    final downloads = ref.watch(downloadControllerProvider);
    return SheetPage(
      pageKey: const Key('settings_top_page'),
      title: l10n.settingsTitle,
      isRoot: true,
      children: [
        _AccountCard(
          key: const Key('settings_account_card'),
          onTap: () => pushSheetPage(context, (_) => const AccountPage()),
        ),
        SettingsGroup(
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
            category(
              keyName: 'settings_category_general',
              icon: Icons.settings_outlined,
              title: l10n.settingsCatGeneral,
              page: (_) => const GeneralSettingsPage(),
            ),
            category(
              keyName: 'settings_category_display',
              icon: Icons.palette_outlined,
              title: l10n.settingsCatDisplay,
              page: (_) => const DisplaySettingsPage(),
            ),
            if (!isWebRuntime)
              category(
                keyName: 'settings_category_downloads',
                icon: Icons.download_for_offline_outlined,
                title: l10n.accountDownloads,
                trailingText: l10n.accountDownloadsSummary(
                  downloads.count,
                  downloads.formattedTotalSize(l10n.localeName),
                ),
                page: (_) => const DownloadsSettingsPage(),
              ),
            category(
              keyName: 'settings_category_connections',
              icon: Icons.link_rounded,
              title: l10n.settingsCatConnections,
              page: (_) => const ConnectionsSettingsPage(),
            ),
            category(
              keyName: 'settings_category_feedback',
              icon: Icons.feedback_outlined,
              title: l10n.settingsCatFeedback,
              page: (_) => const FeedbackSettingsPage(),
            ),
            category(
              keyName: 'settings_category_about',
              icon: Icons.info_outline_rounded,
              title: l10n.settingsCatAbout,
              page: (_) => const AboutSettingsPage(),
            ),
          ],
        ),
        if (authState.isSignedIn)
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
    );
  }
}

// ---------------------------------------------------------------------------
// 歌詞
// ---------------------------------------------------------------------------

/// 歌詞設定ページ。設定画面の「歌詞」と、プレイヤーの歌詞設定シートの
/// 先頭ページで共有する。プレイヤー側は [isRoot] と曲別項目
/// （[leadingChildren]）を渡し、共通項目の重複を持たない。
class LyricsSettingsPage extends ConsumerWidget {
  const LyricsSettingsPage({
    super.key,
    this.isRoot = false,
    this.title,
    this.pageKey = const Key('settings_lyrics_page'),
    this.rootCloseButtonKey = const Key('account_sheet_close_btn'),
    this.leadingChildren = const [],
  });

  final bool isRoot;
  final String? title;
  final Key pageKey;
  final Key rootCloseButtonKey;

  /// 共通項目の前に置く曲別項目（プレイヤー側の提供元・オフセット等）。
  final List<Widget> leadingChildren;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lyricsSettingsProvider);
    final hiddenLyrics = ref.watch(hiddenLyricsProvider);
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
    final hiddenSubtitle = hiddenLyrics.count == 0
        ? l10n.settingsLyricsHiddenEmptySummary
        : l10n.settingsLyricsHiddenCount(hiddenLyrics.count);

    return SheetPage(
      pageKey: pageKey,
      title: title ?? l10n.settingsCatLyrics,
      isRoot: isRoot,
      rootCloseButtonKey: rootCloseButtonKey,
      children: [
        ...leadingChildren,
        SettingsGroup(
          header: l10n.settingsLyricsFetchSection,
          children: [
            SettingsTile(
              key: const Key('settings_lyrics_provider_order_tile'),
              leadingIcon: Icons.format_list_numbered_rounded,
              title: l10n.settingsLyricsProviderOrderTitle,
              subtitle: orderSubtitle,
              showChevron: true,
              onTap: () => pushSheetPage(
                context,
                (_) => const LyricsProviderOrderPage(),
              ),
            ),
            SettingsTile(
              key: const Key('settings_lyrics_hidden_tile'),
              leadingIcon: Icons.visibility_off_outlined,
              title: l10n.settingsLyricsHiddenTitle,
              subtitle: hiddenSubtitle,
              showChevron: true,
              onTap: () =>
                  pushSheetPage(context, (_) => const HiddenLyricsPage()),
            ),
          ],
        ),
        SettingsGroup(
          footer: l10n.settingsLyricsTargetLangFooter,
          children: [
            SettingsSelectionTile<TranslationTargetLanguage>(
              tileKeyName: 'settings_lyrics_target_lang_tile',
              titleBuilder: (context) =>
                  context.l10n.settingsLyricsTargetLangSection,
              optionsBuilder: (_) => [
                for (final lang in TranslationTargetLanguage.values)
                  SettingsSelectionOption(
                    value: lang,
                    label: lang.label,
                    keyName: 'settings_lyrics_target_lang_${lang.name}',
                  ),
              ],
              selectedValue: settings.targetLanguage,
              onSelected: (lang) async {
                await notifier.setTargetLanguage(lang);
                refreshLyrics();
              },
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
              onChanged: (_) {
                notifier.toggleTranslation();
                refreshLyrics();
              },
            ),
            SettingsSwitchTile(
              title: l10n.settingsLyricsShowTranslitTitle,
              value: settings.showTransliteration,
              // ローマ字生成は取得時の設定で決まるため、切り替えたら
              // 現在の歌詞へ再適用する（…シートの切替項目と同じ）。
              onChanged: (_) {
                notifier.toggleTransliteration();
                refreshLyrics();
              },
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
                        formatLocalePercent(
                          l10n.localeName,
                          settings.fontScale,
                        ),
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
                    label: formatLocalePercent(
                      l10n.localeName,
                      settings.fontScale,
                    ),
                    onChanged: (v) => unawaited(notifier.setFontScale(v)),
                  ),
                ],
              ),
            ),
            SettingsSelectionTile<LyricsFontWeightOption>(
              tileKeyName: 'settings_lyrics_font_weight_tile',
              titleBuilder: (context) => context.l10n.settingsLyricsFontWeight,
              optionsBuilder: (context) => [
                for (final option in LyricsFontWeightOption.values)
                  SettingsSelectionOption(
                    value: option,
                    label: _fontWeightLabel(context.l10n, option),
                    keyName: 'settings_lyrics_weight_${option.storageValue}',
                  ),
              ],
              selectedValue: settings.fontWeight,
              onSelected: (option) => notifier.setFontWeight(option),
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
                        formatLocalePercent(
                          l10n.localeName,
                          settings.subtextScale,
                        ),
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
                    label: formatLocalePercent(
                      l10n.localeName,
                      settings.subtextScale,
                    ),
                    onChanged: (v) => unawaited(notifier.setSubtextScale(v)),
                  ),
                ],
              ),
            ),
            SettingsSwitchTile(
              key: const Key('settings_lyrics_text_effects_switch'),
              title: l10n.settingsLyricsTextEffectsTitle,
              subtitle: l10n.settingsLyricsTextEffectsSubtitle,
              value: settings.textEffects,
              onChanged: (value) => unawaited(notifier.setTextEffects(value)),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.settingsLyricsSyncSection,
          footer: l10n.settingsLyricsGlobalOffsetFooter,
          children: [
            LyricsOffsetControl(
              keyPrefix: 'settings_lyrics_global_offset',
              title: l10n.settingsLyricsGlobalOffsetTitle,
              valueMs: settings.globalOffsetMs,
              sliderMinMs: LyricsSettingsState.minGlobalOffsetMs,
              sliderMaxMs: LyricsSettingsState.maxGlobalOffsetMs,
              minMs: LyricsSettingsState.minGlobalOffsetMs,
              maxMs: LyricsSettingsState.maxGlobalOffsetMs,
              onChanged: (ms) => unawaited(notifier.setGlobalOffsetMs(ms)),
              onAdjust: (delta) =>
                  unawaited(notifier.adjustGlobalOffsetMs(delta)),
              onReset: () => unawaited(notifier.resetGlobalOffsetMs()),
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
    return SheetPage(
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

/// Settings page listing lyrics hidden by downvote with per-item and bulk unhide.
class HiddenLyricsPage extends ConsumerWidget {
  const HiddenLyricsPage({super.key});

  String _subtitleFor(HiddenLyricsEntry entry) {
    final parts = <String>[
      if (entry.trackArtist.isNotEmpty) entry.trackArtist,
      entry.provider.displayName,
      if (entry.submitterDisplayName != null &&
          entry.submitterDisplayName!.isNotEmpty)
        entry.submitterDisplayName!,
    ];
    return parts.join(' · ');
  }

  Future<void> _confirmClearAll(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final ok = await _confirm(
      context,
      title: l10n.settingsLyricsHiddenClearAllConfirmTitle,
      message: l10n.settingsLyricsHiddenClearAllConfirmMessage,
      confirmLabel: l10n.settingsLyricsHiddenClearAll,
      destructive: true,
    );
    if (!ok) return;
    await ref.read(playerControllerProvider.notifier).clearAllHiddenLyrics();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hiddenState = ref.watch(hiddenLyricsProvider);
    final entries = hiddenState.entries;
    final l10n = context.l10n;
    final surface = context.kotoneTheme;

    return SheetPage(
      pageKey: const Key('settings_lyrics_hidden_page'),
      title: l10n.settingsLyricsHiddenTitle,
      children: [
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
            child: Center(
              child: Text(
                l10n.settingsLyricsHiddenEmptyDesc,
                key: const Key('settings_lyrics_hidden_empty_text'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: surface.fg(0.62)),
              ),
            ),
          )
        else ...[
          SettingsGroup(
            children: [
              for (final entry in entries)
                SettingsTile(
                  key: ValueKey<String>('hidden_lyrics_tile_${entry.entryKey}'),
                  leadingIcon: Icons.music_note_rounded,
                  title: entry.trackTitle.isNotEmpty
                      ? entry.trackTitle
                      : entry.videoId,
                  subtitle: _subtitleFor(entry),
                  trailing: Semantics(
                    container: true,
                    button: true,
                    enabled: true,
                    label: l10n.settingsLyricsHiddenRestore,
                    onTap: () => unawaited(
                      ref
                          .read(playerControllerProvider.notifier)
                          .unhideAndRestoreLyrics(entry),
                    ),
                    excludeSemantics: true,
                    child: IconButton(
                      key: ValueKey<String>(
                        'hidden_lyrics_restore_${entry.entryKey}',
                      ),
                      tooltip: l10n.settingsLyricsHiddenRestore,
                      constraints: kMinTapTargetConstraints,
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(kMinTapTarget, kMinTapTarget),
                      ),
                      onPressed: () => unawaited(
                        ref
                            .read(playerControllerProvider.notifier)
                            .unhideAndRestoreLyrics(entry),
                      ),
                      icon: Icon(
                        Icons.restore_rounded,
                        color: surface.fg(0.78),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SettingsGroup(
            children: [
              SettingsTile(
                key: const Key('settings_lyrics_hidden_clear_all_btn'),
                leadingIcon: Icons.delete_sweep_outlined,
                title: l10n.settingsLyricsHiddenClearAll,
                destructive: true,
                onTap: () => unawaited(_confirmClearAll(context, ref)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Settings page listing the stations hidden from the station list.
class HiddenStationsPage extends ConsumerWidget {
  const HiddenStationsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stations = ref.watch(stationHiddenProvider) ?? const [];
    final l10n = context.l10n;
    final surface = context.kotoneTheme;

    return SheetPage(
      pageKey: const Key('settings_hidden_stations_page'),
      title: l10n.settingsHiddenStationsTitle,
      children: [
        if (stations.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
            child: Center(
              child: Text(
                l10n.settingsHiddenStationsEmpty,
                key: const Key('settings_hidden_stations_empty_text'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: surface.fg(0.62)),
              ),
            ),
          )
        else
          SettingsGroup(
            children: [
              for (final station in stations)
                SettingsTile(
                  key: ValueKey('hidden_station_tile_${station.videoId}'),
                  leadingIcon: Icons.sensors_rounded,
                  title: station.title,
                  subtitle: station.artist.isEmpty ? null : station.artist,
                  trailing: IconButton(
                    key: ValueKey('hidden_station_restore_${station.videoId}'),
                    tooltip: l10n.settingsLyricsHiddenRestore,
                    constraints: kMinTapTargetConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: () => unawaited(
                      ref.read(stationHiddenProvider.notifier).unhide(station),
                    ),
                    icon: Icon(Icons.restore_rounded, color: surface.fg(0.78)),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 再生と品質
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
    final videoQuality = ref.watch(videoQualityProvider);
    final videoSupported = ref.watch(videoBackendProvider).isSupported;
    final recordHistory = ref.watch(playbackHistoryProvider);
    final l10n = context.l10n;
    return SheetPage(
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
                formatPlaybackSpeed(l10n.localeName, playbackSpeed),
              ),
              showChevron: true,
              onTap: () => unawaited(showPlaybackSpeedSheet(context)),
            ),
            if (!isWebRuntime)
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
        if (!isWebRuntime)
          SettingsGroup(
            footer: l10n.settingsAudioQualityFooterNative,
            children: [
              SettingsSelectionTile<AudioQuality>(
                tileKeyName: 'settings_audio_quality_tile',
                titleBuilder: (context) =>
                    context.l10n.settingsAudioQualitySection,
                optionsBuilder: (context) => [
                  SettingsSelectionOption(
                    value: AudioQuality.high,
                    label: context.l10n.settingsAudioQualityHigh,
                    keyName: 'settings_audio_quality_high',
                  ),
                  SettingsSelectionOption(
                    value: AudioQuality.normal,
                    label: context.l10n.settingsAudioQualityNormal,
                    keyName: 'settings_audio_quality_normal',
                  ),
                ],
                selectedValue: audioQuality,
                onSelected: (quality) =>
                    ref.read(audioQualityProvider.notifier).setQuality(quality),
              ),
            ],
          ),
        if (!isWebRuntime && videoSupported)
          SettingsGroup(
            footer: l10n.settingsVideoQualityFooter,
            children: [
              SettingsSelectionTile<VideoQuality>(
                tileKeyName: 'settings_video_quality_tile',
                titleBuilder: (context) =>
                    context.l10n.settingsVideoQualitySection,
                optionsBuilder: (context) => [
                  SettingsSelectionOption(
                    value: VideoQuality.auto,
                    label: videoQualityLabel(context.l10n, VideoQuality.auto),
                    keyName: 'settings_video_quality_auto',
                  ),
                  SettingsSelectionOption(
                    value: VideoQuality.low,
                    label: videoQualityLabel(context.l10n, VideoQuality.low),
                    subtitle: context.l10n.settingsVideoQualityLowSubtitle,
                    keyName: 'settings_video_quality_low',
                  ),
                  SettingsSelectionOption(
                    value: VideoQuality.standard,
                    label: videoQualityLabel(
                      context.l10n,
                      VideoQuality.standard,
                    ),
                    keyName: 'settings_video_quality_standard',
                  ),
                  SettingsSelectionOption(
                    value: VideoQuality.high,
                    label: videoQualityLabel(context.l10n, VideoQuality.high),
                    keyName: 'settings_video_quality_high',
                  ),
                ],
                selectedValue: videoQuality,
                footerBuilder: (context) =>
                    context.l10n.settingsVideoQualityFooter,
                onSelected: (quality) =>
                    ref.read(videoQualityProvider.notifier).setQuality(quality),
              ),
            ],
          ),
        // Web 版は再生履歴機能を提供しない（設定も出さない）。
        if (!isWebRuntime)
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
            SettingsTile(
              key: const Key('settings_hidden_stations_tile'),
              leadingIcon: Icons.visibility_off_outlined,
              title: l10n.settingsHiddenStationsTitle,
              showChevron: true,
              onTap: () =>
                  pushSheetPage(context, (_) => const HiddenStationsPage()),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 外観
// ---------------------------------------------------------------------------

class DisplaySettingsPage extends ConsumerWidget {
  const DisplaySettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    final isTvMode = ref.watch(isTvModeProvider);
    // 折りたたみの開閉で端末初期値が変わったら説明文も追従させる
    MediaQuery.sizeOf(context);
    final deviceDefault = isTvMode ? true : AppLayout.deviceDefaultLandscape();
    final appIconState = ref.watch(appIconProvider);
    final themeModeOption = ref.watch(appThemeModeProvider);
    final accentOption = ref.watch(appAccentColorProvider);
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    return SheetPage(
      pageKey: const Key('settings_display_page'),
      title: l10n.settingsCatDisplay,
      children: [
        SettingsGroup(
          footer: l10n.settingsAppearanceFooter,
          children: [
            SettingsSelectionTile<AppThemeModeOption>(
              tileKeyName: 'settings_theme_mode_tile',
              titleBuilder: (context) => context.l10n.settingsThemeTitle,
              optionsBuilder: (context) => [
                for (final option in AppThemeModeOption.values)
                  SettingsSelectionOption(
                    value: option,
                    label: _themeModeLabel(context.l10n, option),
                    keyName: 'settings_theme_mode_${option.storageKey}',
                  ),
              ],
              selectedValue: themeModeOption,
              onSelected: (option) =>
                  ref.read(appThemeModeProvider.notifier).setThemeMode(option),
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
                    // 各見本はタップ領域 44（見た目の円 34＋余白 5）。円と円の
                    // 見た目の間隔は従来どおり 14 にする。
                    spacing: 4,
                    runSpacing: 4,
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
            if (!isWebRuntime)
              SettingsTile(
                key: const Key('settings_app_icon_tile'),
                title: l10n.settingsAppIconTitle,
                subtitle: _appIconVariantName(
                  l10n,
                  appIconState.currentVariant,
                ),
                trailing: const AppIconBadge(
                  key: Key('settings_app_icon_preview_badge'),
                  size: 30,
                  borderRadius: 8,
                  semanticLabel: null,
                ),
                showChevron: true,
                onTap: () =>
                    pushSheetPage(context, (_) => const AppIconSettingsPage()),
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
            if (!isWebRuntime)
              Consumer(
                builder: (context, ref, _) {
                  final autoEnabled = ref.watch(autoLowPowerSettingProvider);
                  final autoActive = ref.watch(thermalAutoLowPowerProvider);
                  final thermalLevel = ref.watch(
                    devicePowerStateProvider.select((s) => s.thermalLevel),
                  );
                  // 発熱段階を検知できなければ自動省電力は働かない
                  // （API 28 以下等）。充電状態は問わない。
                  final unsupported = thermalLevel == ThermalLevel.unknown;
                  return SettingsSwitchTile(
                    key: const Key('settings_auto_low_power_switch'),
                    title: l10n.settingsAutoLowPowerTitle,
                    subtitle: autoActive
                        ? l10n.settingsAutoLowPowerActiveSubtitle
                        : unsupported
                        ? l10n.settingsAutoLowPowerUnsupportedSubtitle
                        : l10n.settingsAutoLowPowerSubtitle,
                    value: autoEnabled,
                    onChanged: (value) => unawaited(
                      ref
                          .read(autoLowPowerSettingProvider.notifier)
                          .setEnabled(value),
                    ),
                  );
                },
              ),
            if (!isTvMode)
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
      if (ok) {
        showAppMessage(
          context,
          isAndroid
              ? l10n.settingsAppIconChangedAndroid(
                  _appIconVariantName(l10n, variant),
                )
              : l10n.settingsAppIconChangedIos(
                  _appIconVariantName(l10n, variant),
                ),
          severity: AppMessageSeverity.success,
          duration: const Duration(seconds: 2),
        );
      } else {
        final iconError = ref.read(appIconProvider).errorMessage;
        final msg = iconError != null
            ? l10n.resolveAppMessage(iconError)
            : l10n.settingsAppIconChangeFailed;
        showAppMessage(
          context,
          msg,
          severity: AppMessageSeverity.error,
          duration: const Duration(seconds: 3),
        );
      }
    }

    return SheetPage(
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
        for (final style in AppIconVariant.displayStyleOrder)
          SettingsGroup(
            header: _appIconStyleLabel(l10n, style),
            footer: _appIconStyleDescription(l10n, style),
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
                        variant.resolvePreviewAssetPath(isDark: surface.isDark),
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
                _appIconColorLabel(context.l10n, variant.color),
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

  /// 見た目の円の直径。タップ領域は [kMinTapTarget]。
  static const double _circleSize = 34;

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
          padding: const EdgeInsets.all(
            (kMinTapTarget - _AccentColorSwatch._circleSize) / 2,
          ),
          child: AnimatedContainer(
            duration: AppMotion.fast,
            width: _circleSize,
            height: _circleSize,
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
// ダウンロード（端末内キャッシュ・スマート／オフラインダウンロード）
// ---------------------------------------------------------------------------

class DownloadsSettingsPage extends ConsumerStatefulWidget {
  const DownloadsSettingsPage({super.key});

  @override
  ConsumerState<DownloadsSettingsPage> createState() =>
      _DownloadsSettingsPageState();
}

class _DownloadsSettingsPageState extends ConsumerState<DownloadsSettingsPage> {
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
        showAppMessage(
          context,
          context.l10n.settingsCacheCleared,
          severity: AppMessageSeverity.success,
        );
      }
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SheetPage(
      pageKey: const Key('settings_downloads_page'),
      title: l10n.accountDownloads,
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
    final presenter = AppMessagePresenter.of(context);
    setState(() => _clearing = true);
    try {
      await ref.read(downloadControllerProvider.notifier).clearAllDownloads();
      presenter.show(
        l10n.settingsDownloadsCleared,
        severity: AppMessageSeverity.success,
      );
    } catch (e) {
      presenter.show(
        l10n.settingsDownloadsClearFailed(localizeUserError(l10n, e)),
        severity: AppMessageSeverity.error,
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
    if (diff.inDays <= 30) {
      return l10n.settingsSmartLastRefreshedDaysAgo(diff.inDays);
    }
    return l10n.settingsSmartLastRefreshedOn(
      formatLocaleDate(l10n.localeName, dt),
    );
  }

  @override
  Widget build(BuildContext context) {
    final downloads = ref.watch(downloadControllerProvider);
    final smart = downloads.smartSettings;
    final notifier = ref.read(downloadControllerProvider.notifier);
    final networkStatus = ref.watch(networkStatusProvider);
    final highQuality = ref.watch(audioQualityProvider) == AudioQuality.high;
    final smartUsage = downloads.smartUsage;
    final smartWaitingCount = downloads.downloadQueue
        .where((entry) => entry.priority == DownloadPriority.smart)
        .length;
    final l10n = context.l10n;
    final holdLabel = smartDownloadHoldLabel(
      l10n,
      count: smartWaitingCount,
      holdReason: downloads.smartHold,
    );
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
                      formatStorageBytes(
                        l10n.localeName,
                        downloads.estimateOfflineMixBytes(
                          maxTracks: smart.maxTracks,
                          highQuality: highQuality,
                        ),
                      ),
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
            // オフにしても保存済みの曲が残っている間は使用量を出す
            if (smart.enabled || smartUsage.count > 0)
              SettingsTile(
                key: const Key('settings_smart_downloads_usage_row'),
                title: l10n.smartDownloadsUsage(
                  smartUsage.count,
                  formatStorageBytes(l10n.localeName, smartUsage.bytes),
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
              if (networkStatus != NetworkStatus.unsupported)
                SettingsTile(
                  title: l10n.settingsSmartDownloadsWifiOnlyTitle,
                  subtitle: l10n.settingsSmartDownloadsWifiOnlySubtitle,
                  trailing: Switch(
                    key: const Key('settings_smart_wifi_only_switch'),
                    value: smart.wifiOnly,
                    onChanged: (value) =>
                        unawaited(notifier.setSmartWifiOnly(value)),
                  ),
                ),
              if (holdLabel != null)
                SettingsTile(
                  key: const Key('settings_smart_downloads_hold_row'),
                  leadingIcon:
                      downloads.smartHold ==
                          SmartDownloadHoldReason.waitingForWifi
                      ? Icons.wifi_rounded
                      : Icons.wifi_off_rounded,
                  title: holdLabel,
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
                downloads.formattedTotalSize(l10n.localeName),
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
// 一般（表示言語・起動時のページ・設定バックアップ）
// ---------------------------------------------------------------------------

class GeneralSettingsPage extends ConsumerWidget {
  const GeneralSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final startupTab = ref.watch(startupTabProvider);
    final localeOption = ref.watch(appLocaleProvider);
    final isTvMode = ref.watch(isTvModeProvider);
    final l10n = context.l10n;
    return SheetPage(
      pageKey: const Key('settings_general_page'),
      title: l10n.settingsCatGeneral,
      children: [
        SettingsGroup(
          footer: l10n.settingsGeneralFooter,
          children: [
            SettingsSelectionTile<AppLocaleOption>(
              tileKeyName: 'settings_app_locale_tile',
              titleBuilder: (context) => context.l10n.settingsLanguageTitle,
              optionsBuilder: (context) => [
                for (final option in AppLocaleOption.values)
                  SettingsSelectionOption(
                    value: option,
                    label: _localeOptionLabel(context.l10n, option),
                    keyName: 'settings_app_locale_${option.storageKey}',
                  ),
              ],
              selectedValue: localeOption,
              onSelected: (option) =>
                  ref.read(appLocaleProvider.notifier).setLocaleOption(option),
            ),
            if (!isTvMode)
              SettingsSelectionTile<StartupTab>(
                tileKeyName: 'settings_startup_tab_tile',
                titleBuilder: (context) => context.l10n.settingsStartupTabTitle,
                optionsBuilder: (context) => [
                  for (final tab in StartupTab.values)
                    SettingsSelectionOption(
                      value: tab,
                      label: _startupTabLabel(context.l10n, tab),
                      keyName: 'settings_startup_tab_${tab.storageValue}',
                    ),
                ],
                selectedValue: startupTab,
                onSelected: (tab) =>
                    ref.read(startupTabProvider.notifier).setTab(tab),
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
              onTap: () => unawaited(_exportSettingsBackup(context)),
            ),
            SettingsTile(
              key: const Key('settings_backup_import_tile'),
              leadingIcon: Icons.download_rounded,
              title: l10n.settingsBackupImport,
              showChevron: true,
              onTap: () => unawaited(_importSettingsBackup(context, ref)),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 連携（Unison / BetterLyrics ID）
// ---------------------------------------------------------------------------

class ConnectionsSettingsPage extends ConsumerWidget {
  const ConnectionsSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unisonState = ref.watch(unisonCommunityProvider);
    final discordAvailable = ref.watch(discordPresenceAvailableProvider);
    final discordEnabled = ref.watch(discordPresenceSettingProvider);
    final iosDiscordAvailable = ref.watch(iosDiscordAvailableProvider);
    final iosDiscordEnabled = ref.watch(iosDiscordSettingProvider);
    final iosRelayState = iosDiscordAvailable
        ? ref.watch(iosDiscordRelayControllerProvider)
        : const IosDiscordRelayState();
    final l10n = context.l10n;
    return SheetPage(
      pageKey: const Key('settings_connections_page'),
      title: l10n.settingsCatConnections,
      children: [
        if (discordAvailable)
          SettingsGroup(
            header: 'Discord',
            footer: l10n.settingsDiscordPresenceFooter,
            children: [
              SettingsSwitchTile(
                key: const Key('settings_discord_presence_switch'),
                title: l10n.settingsDiscordPresenceTitle,
                value: discordEnabled,
                onChanged: (value) => unawaited(
                  ref
                      .read(discordPresenceSettingProvider.notifier)
                      .setEnabled(value),
                ),
              ),
            ],
          ),
        if (iosDiscordAvailable)
          SettingsGroup(
            header: 'Discord',
            footer: l10n.settingsIosDiscordPresenceFooter,
            children: [
              SettingsSwitchTile(
                key: const Key('settings_ios_discord_presence_switch'),
                title: l10n.settingsDiscordPresenceTitle,
                value: iosDiscordEnabled,
                onChanged: (value) => unawaited(
                  ref
                      .read(iosDiscordSettingProvider.notifier)
                      .setEnabled(value),
                ),
              ),
              SettingsTile(
                key: const Key('settings_ios_discord_pair_tile'),
                leadingIcon: iosRelayState.paired
                    ? Icons.desktop_windows_rounded
                    : Icons.qr_code_rounded,
                title: iosRelayState.paired
                    ? l10n.settingsIosDiscordPairedTitle
                    : l10n.settingsIosDiscordPairTitle,
                subtitle: _iosDiscordStatusLabel(l10n, iosRelayState.status),
                showChevron: !iosRelayState.paired,
                onTap: () => unawaited(
                  iosRelayState.paired
                      ? _confirmIosDiscordUnpair(context, ref)
                      : _openIosDiscordPairSheet(context),
                ),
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
                alignment: AlignmentDirectional.centerStart,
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

  Future<void> _exportIdentity(BuildContext context, WidgetRef ref) async {
    final presenter = AppMessagePresenter.of(context);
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
        presenter.show(
          l10n.settingsUnisonExportCopied,
          severity: AppMessageSeverity.success,
        );
      }
    } catch (e) {
      presenter.show(
        l10n.settingsUnisonExportFailed(localizeUserError(l10n, e)),
        severity: AppMessageSeverity.error,
      );
    }
  }

  Future<void> _importIdentity(BuildContext context, WidgetRef ref) async {
    final presenter = AppMessagePresenter.of(context);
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
      presenter.show(
        l10n.settingsUnisonImported(shortId),
        severity: AppMessageSeverity.success,
      );
    } on AppMessageException catch (e) {
      presenter.show(
        l10n.resolveAppMessage(e.message),
        severity: AppMessageSeverity.error,
      );
    } catch (e) {
      presenter.show(
        l10n.settingsUnisonImportFailed(localizeUserError(l10n, e)),
        severity: AppMessageSeverity.error,
      );
    }
  }

  String _iosDiscordStatusLabel(
    AppLocalizations l10n,
    IosDiscordShareStatus status,
  ) {
    return switch (status) {
      IosDiscordShareStatus.unpaired => l10n.settingsIosDiscordStatusUnpaired,
      IosDiscordShareStatus.disabled => l10n.settingsIosDiscordStatusDisabled,
      IosDiscordShareStatus.idle => l10n.settingsIosDiscordStatusIdle,
      IosDiscordShareStatus.sharing => l10n.settingsIosDiscordStatusSharing,
      IosDiscordShareStatus.pcOffline => l10n.settingsIosDiscordStatusPcOffline,
      IosDiscordShareStatus.error => l10n.settingsIosDiscordStatusError,
      IosDiscordShareStatus.revoked => l10n.settingsIosDiscordStatusRevoked,
    };
  }

  Future<void> _openIosDiscordPairSheet(BuildContext context) async {
    final presenter = AppMessagePresenter.of(context);
    final l10n = context.l10n;
    final paired = await showIosDiscordPairSheet(context);
    if (paired == true) {
      presenter.show(
        l10n.iosDiscordPairSuccess,
        severity: AppMessageSeverity.success,
      );
    }
  }

  Future<void> _confirmIosDiscordUnpair(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final presenter = AppMessagePresenter.of(context);
    final l10n = context.l10n;
    final confirmed = await showAppConfirmDialog(
      context,
      title: l10n.settingsIosDiscordUnpairConfirmTitle,
      message: l10n.settingsIosDiscordUnpairConfirmMessage,
      confirmLabel: l10n.settingsIosDiscordUnpairAction,
      destructive: true,
      confirmButtonKey: const Key('ios_discord_unpair_confirm_btn'),
    );
    if (!confirmed) return;
    await ref.read(iosDiscordRelayControllerProvider.notifier).unpair();
    presenter.show(
      l10n.settingsIosDiscordUnpairedMessage,
      severity: AppMessageSeverity.info,
    );
  }
}

Future<void> _exportSettingsBackup(BuildContext context) async {
  final presenter = AppMessagePresenter.of(context);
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
          if (!isWebRuntime)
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
      presenter.show(
        l10n.settingsBackupCopied,
        severity: AppMessageSeverity.success,
      );
    }
  } catch (e) {
    presenter.show(
      l10n.settingsBackupExportFailed(localizeUserError(l10n, e)),
      severity: AppMessageSeverity.error,
    );
  }
}

Future<void> _importSettingsBackup(BuildContext context, WidgetRef ref) async {
  final presenter = AppMessagePresenter.of(context);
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
    presenter.show(
      l10n.resolveAppMessage(e.message),
      severity: AppMessageSeverity.error,
    );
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
    final hasWarning = result.warningMessage != null;
    final summary = hasWarning
        ? postL10n.settingsBackupImportedWithWarning(
            result.appliedCount,
            postL10n.resolveAppMessage(result.warningMessage!),
          )
        : postL10n.settingsBackupImported(result.appliedCount);
    presenter.show(
      summary,
      severity: hasWarning
          ? AppMessageSeverity.warning
          : AppMessageSeverity.success,
    );
  } catch (e) {
    presenter.show(
      l10n.settingsBackupImportFailed(localizeUserError(l10n, e)),
      severity: AppMessageSeverity.error,
    );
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
// フィードバック
// ---------------------------------------------------------------------------

/// 問題報告の外部ページ（GitHub Issues）。
const String feedbackReportUrl = 'https://github.com/Hisame1119/kotone/issues';

class FeedbackSettingsPage extends ConsumerWidget {
  const FeedbackSettingsPage({super.key, this.formEnabled});

  /// アプリ内フォームの入口を出すか。未指定時は、ビルド時フラグが
  /// 有効な検証用ビルドか、インストール済みビルドが早期版
  /// （dev / nightly）のときに表示する。同一バイナリが stable へ
  /// 昇格した後は素性が stable になるため入口は自動で消え、
  /// 判定できない場合も出さない（外部ページへの導線だけを出す）。
  final bool? formEnabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final installedChannel = ref.watch(installedBuildChannelProvider).value;
    final formEnabled =
        this.formEnabled ??
        (feedbackFormEnabled || installedChannel == BuildChannel.early);
    final externalIcon = Icon(
      Icons.open_in_new_rounded,
      size: 18,
      color: context.kotoneTheme.fg(0.45),
    );
    return SheetPage(
      pageKey: const Key('settings_feedback_page'),
      title: l10n.settingsCatFeedback,
      children: [
        SettingsGroup(
          footer: formEnabled
              ? l10n.feedbackFormFooter
              : l10n.settingsFeedbackFooter,
          children: [
            if (formEnabled)
              SettingsTile(
                key: const Key('settings_feedback_form_tile'),
                leadingIcon: Icons.edit_note_rounded,
                title: l10n.settingsFeedbackReportTitle,
                subtitle: l10n.feedbackFormEntrySubtitle,
                showChevron: true,
                onTap: () =>
                    pushSheetPage(context, (_) => const FeedbackFormPage()),
              ),
            SettingsTile(
              key: const Key('settings_copy_device_log_tile'),
              leadingIcon: Icons.content_copy_rounded,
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
                showAppMessage(
                  context,
                  l10n.settingsCopyDiagnosticsDone,
                  severity: AppMessageSeverity.success,
                  duration: const Duration(seconds: 2),
                );
              },
            ),
            SettingsTile(
              key: const Key('settings_feedback_report_tile'),
              leadingIcon: Icons.bug_report_outlined,
              title: formEnabled
                  ? l10n.feedbackGithubTitle
                  : l10n.settingsFeedbackReportTitle,
              subtitle: l10n.settingsFeedbackReportSubtitle,
              trailing: externalIcon,
              onTap: () => unawaited(_openExternal(feedbackReportUrl)),
            ),
            SettingsTile(
              key: const Key('settings_changelog_tile'),
              leadingIcon: Icons.history_rounded,
              title: l10n.accountChangelog,
              trailing: externalIcon,
              onTap: () => unawaited(_openExternal(changelogUrl)),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Kotone について
// ---------------------------------------------------------------------------

class AboutSettingsPage extends StatelessWidget {
  const AboutSettingsPage({
    super.key,
    this.showFeedbackInternalSettings = feedbackFormEnabled,
    this.discordInviteUrlOverride,
    this.discordInviteLauncher,
  });

  /// Test seam for the Discord invite URL. Defaults to [discordInviteUrl];
  /// an empty or malformed value hides the row.
  final String? discordInviteUrlOverride;

  /// Test seam for opening the Discord invite link.
  final Future<bool> Function(Uri uri)? discordInviteLauncher;

  /// 検証用トークンの内部設定を出すか。フォームの機能フラグが
  /// 有効なビルドだけで出し、通常の配布ビルドには出さない。
  final bool showFeedbackInternalSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SheetPage(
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
                      alignment: AlignmentDirectional.centerStart,
                      child: VersionLine(showBuild: true),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!isWebRuntime) const _UpdateChannelSettings(),
        if (!isWebRuntime) const _TvCheckUpdateSettings(),
        if (showFeedbackInternalSettings) const _FeedbackInternalSettings(),
        if (validDiscordInviteUri(discordInviteUrlOverride ?? discordInviteUrl)
            case final inviteUri?)
          SettingsGroup(
            children: [
              SettingsTile(
                key: const Key('settings_discord_invite_tile'),
                leadingIcon: Icons.discord,
                title: l10n.settingsDiscordInvite,
                trailing: Icon(
                  Icons.open_in_new_rounded,
                  size: 18,
                  color: context.kotoneTheme.fg(0.45),
                ),
                onTap: () => unawaited(
                  _openDiscordInvite(
                    context,
                    inviteUri,
                    launcher: discordInviteLauncher,
                  ),
                ),
              ),
            ],
          ),
        SettingsGroup(
          children: [
            SettingsTile(
              key: const Key('settings_privacy_tile'),
              leadingIcon: Icons.privacy_tip_outlined,
              title: l10n.privacyTitle,
              subtitle: l10n.privacyTileSubtitle,
              showChevron: true,
              onTap: () =>
                  pushSheetPage(context, (_) => const PrivacySettingsPage()),
            ),
          ],
        ),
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
          ],
        ),
      ],
    );
  }
}

class _TvCheckUpdateSettings extends ConsumerStatefulWidget {
  const _TvCheckUpdateSettings();

  @override
  ConsumerState<_TvCheckUpdateSettings> createState() =>
      _TvCheckUpdateSettingsState();
}

class _TvCheckUpdateSettingsState
    extends ConsumerState<_TvCheckUpdateSettings> {
  bool _checking = false;
  String? _statusNotice;

  Future<void> _checkForUpdate() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _statusNotice = null;
    });
    try {
      final info = await ref.read(packageInfoProvider.future);
      final currentBuild = int.tryParse(info.buildNumber) ?? 0;
      final checker = ref.read(updateCheckerProvider);
      final latest = await checker.fetchLatestForSelectedChannel();
      if (!mounted) return;
      if (latest == null) {
        setState(() => _statusNotice = context.l10n.msgTvUpdateDownloadFailed);
        return;
      }
      if (latest.buildNumber <= currentBuild) {
        setState(() => _statusNotice = context.l10n.tvUpdateUpToDate);
        return;
      }
      await showTvUpdateDialog(
        context,
        latest: latest,
        currentBuildNumber: currentBuild,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _statusNotice = context.l10n.msgTvUpdateDownloadFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTvMode = ref.watch(isTvModeProvider);
    if (!isTvMode) return const SizedBox.shrink();
    final l10n = context.l10n;
    return SettingsGroup(
      children: [
        SettingsTile(
          key: const Key('settings_tv_check_update_tile'),
          leadingIcon: Icons.system_update_rounded,
          title: l10n.tvSettingsCheckUpdate,
          subtitle: _statusNotice,
          trailing: _checking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          showChevron: !_checking,
          onTap: _checking ? null : () => unawaited(_checkForUpdate()),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 共通
// ---------------------------------------------------------------------------

/// 検証用トークンの内部設定。フォームの機能フラグが有効なビルド
/// だけで表示し、入力値はメモリにだけ保持する（端末へ保存しない）。
/// 通常投稿では未設定のまま送り、トークンは不要。
class _FeedbackInternalSettings extends ConsumerStatefulWidget {
  const _FeedbackInternalSettings();

  @override
  ConsumerState<_FeedbackInternalSettings> createState() =>
      _FeedbackInternalSettingsState();
}

class _FeedbackInternalSettingsState
    extends ConsumerState<_FeedbackInternalSettings> {
  final TextEditingController _tokenController = TextEditingController();

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hasToken = ref.watch(feedbackVerificationTokenProvider) != null;
    return SettingsGroup(
      header: l10n.feedbackInternalSection,
      footer: l10n.feedbackVerificationTokenNote,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('feedback_verification_token_field'),
                controller: _tokenController,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: l10n.feedbackVerificationTokenLabel,
                  hintText: hasToken ? l10n.feedbackVerificationTokenSet : null,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  FilledButton(
                    key: const Key('feedback_verification_token_save_btn'),
                    onPressed: () {
                      ref
                          .read(feedbackVerificationTokenProvider.notifier)
                          .setToken(_tokenController.text);
                      _tokenController.clear();
                    },
                    child: Text(l10n.commonSave),
                  ),
                  if (hasToken) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      key: const Key('feedback_verification_token_clear_btn'),
                      onPressed: () {
                        ref
                            .read(feedbackVerificationTokenProvider.notifier)
                            .clear();
                        _tokenController.clear();
                      },
                      child: Text(l10n.commonDelete),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// アップデートの受け取り方の切替。
///
/// 早めの受け取り方に認証情報は不要で、切替だけで開発中ビルドの
/// 通知を受け取る。注意書きはフッターで常時示す。
class _UpdateChannelSettings extends ConsumerWidget {
  const _UpdateChannelSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channel = ref.watch(updateChannelProvider);
    final isEarly = channel == UpdateChannel.early;
    final l10n = context.l10n;
    return SettingsGroup(
      header: l10n.settingsUpdateSection,
      footer: isEarly
          ? l10n.settingsUpdateFooterEarly
          : l10n.settingsUpdateFooterStandard,
      children: [
        SettingsSelectionTile<UpdateChannel>(
          tileKeyName: 'update_channel_tile',
          titleBuilder: (context) => context.l10n.settingsUpdateChannelTitle,
          optionsBuilder: (context) => [
            SettingsSelectionOption(
              value: UpdateChannel.standard,
              label: context.l10n.settingsUpdateStandard,
              keyName: 'update_channel_standard',
            ),
            SettingsSelectionOption(
              value: UpdateChannel.early,
              label: context.l10n.settingsUpdateEarly,
              keyName: 'update_channel_early',
            ),
          ],
          selectedValue: channel,
          onSelected: (value) =>
              ref.read(updateChannelProvider.notifier).setChannel(value),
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

/// Opens the Discord invite externally; a failure is reported, never silent.
Future<void> _openDiscordInvite(
  BuildContext context,
  Uri uri, {
  Future<bool> Function(Uri uri)? launcher,
}) async {
  var opened = false;
  try {
    opened =
        await (launcher?.call(uri) ??
            launchUrl(uri, mode: LaunchMode.externalApplication));
  } catch (_) {
    opened = false;
  }
  if (!opened && context.mounted) {
    showAppMessage(
      context,
      context.l10n.msgLinkOpenFailed,
      severity: AppMessageSeverity.error,
    );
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
                  backgroundColor: sheetContext.kotoneTheme.destructiveBg,
                  foregroundColor: sheetContext.kotoneTheme.onDestructive,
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
    AppAccentColorOption.sunset => l10n.settingsAccentSunset,
    AppAccentColorOption.rose => l10n.settingsAccentRose,
    AppAccentColorOption.sakura => l10n.settingsAccentSakura,
    AppAccentColorOption.amber => l10n.settingsAccentAmber,
    AppAccentColorOption.lime => l10n.settingsAccentLime,
    AppAccentColorOption.emerald => l10n.settingsAccentEmerald,
    AppAccentColorOption.mint => l10n.settingsAccentMint,
    AppAccentColorOption.ocean => l10n.settingsAccentOcean,
    AppAccentColorOption.indigo => l10n.settingsAccentIndigo,
    AppAccentColorOption.violet => l10n.settingsAccentViolet,
    AppAccentColorOption.magenta => l10n.settingsAccentMagenta,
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
  // 言語名は自言語表記の固定ラベル（表示中ロケールで訳し替えない）。
  // 「システム」だけは表示中ロケールの文言を使う。
  return option.nativeLabel ?? l10n.settingsLanguageSystem;
}

String _appIconStyleLabel(AppLocalizations l10n, AppIconStyle style) {
  return switch (style) {
    AppIconStyle.current => l10n.settingsAppIconStyleCurrent,
    AppIconStyle.a => l10n.settingsAppIconStyleGlassLyrics,
    AppIconStyle.k3 => l10n.settingsAppIconStyleAmbientK,
    AppIconStyle.ytm => l10n.settingsAppIconStyleMusicIos,
    AppIconStyle.ytmIos => l10n.settingsAppIconStyleMusicIosLiquid,
    AppIconStyle.ytmFlat => l10n.settingsAppIconStyleMusicAndroid,
  };
}

String _appIconStyleDescription(AppLocalizations l10n, AppIconStyle style) {
  return switch (style) {
    AppIconStyle.current => l10n.settingsAppIconStyleCurrentDescription,
    AppIconStyle.a => l10n.settingsAppIconStyleGlassLyricsDescription,
    AppIconStyle.k3 => l10n.settingsAppIconStyleAmbientKDescription,
    AppIconStyle.ytm => l10n.settingsAppIconStyleMusicIosDescription,
    AppIconStyle.ytmIos => l10n.settingsAppIconStyleMusicIosLiquidDescription,
    AppIconStyle.ytmFlat => l10n.settingsAppIconStyleMusicAndroidDescription,
  };
}

String _appIconColorLabel(AppLocalizations l10n, AppIconColor color) {
  return switch (color) {
    AppIconColor.sunset => l10n.settingsAccentSunset,
    AppIconColor.rose => l10n.settingsAccentRose,
    AppIconColor.sakura => l10n.settingsAccentSakura,
    AppIconColor.amber => l10n.settingsAccentAmber,
    AppIconColor.lime => l10n.settingsAccentLime,
    AppIconColor.emerald => l10n.settingsAccentEmerald,
    AppIconColor.mint => l10n.settingsAccentMint,
    AppIconColor.ocean => l10n.settingsAccentOcean,
    AppIconColor.indigo => l10n.settingsAccentIndigo,
    AppIconColor.violet => l10n.settingsAccentViolet,
    AppIconColor.magenta => l10n.settingsAccentMagenta,
    AppIconColor.mono => l10n.settingsAccentMono,
  };
}

String _appIconVariantName(AppLocalizations l10n, AppIconVariant variant) {
  return '${_appIconStyleLabel(l10n, variant.style)} / '
      '${_appIconColorLabel(l10n, variant.color)}';
}
