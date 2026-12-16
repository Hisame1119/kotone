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

/// アカウントシートを下から開く（アカウント → 設定 → カテゴリ）。
///
/// [openSettings] が true なら、設定トップを開いた状態で始める（`/settings` からの導線）。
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
          _sheetPageRoute((_) => const AccountPage()),
          if (widget.openSettings || widget.openLyricsProviderOrder)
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
                          tooltip: '閉じる',
                          onPressed: () =>
                              StackedSheetRoute.maybeOf(context)?.close(),
                        )
                      : SheetCircleButton(
                          buttonKey: const Key('sheet_page_back_btn'),
                          icon: Icons.arrow_back_ios_new_rounded,
                          tooltip: '戻る',
                          onPressed: () => Navigator.of(context).maybePop(),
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
// アカウント（1 枚目）
// ---------------------------------------------------------------------------

class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final downloads = ref.watch(downloadControllerProvider);

    return _SheetPage(
      pageKey: const Key('account_sheet_page'),
      title: 'アカウント',
      isRoot: true,
      children: [
        const _AccountCard(),
        SettingsGroup(
          children: [
            SettingsTile(
              key: const Key('account_downloads_tile'),
              leadingIcon: Icons.download_for_offline_outlined,
              title: 'ダウンロード',
              trailingText:
                  '${downloads.count} 曲・${downloads.formattedTotalSize}',
              showChevron: true,
              onTap: () =>
                  _pushSheetPage(context, (_) => const DownloadsSettingsPage()),
            ),
            SettingsTile(
              key: const Key('account_changelog_tile'),
              leadingIcon: Icons.history_rounded,
              title: '更新履歴',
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
          children: [
            SettingsTile(
              key: const Key('account_settings_tile'),
              leadingIcon: Icons.settings_outlined,
              title: '設定',
              showChevron: true,
              onTap: () =>
                  _pushSheetPage(context, (_) => const SettingsTopPage()),
            ),
          ],
        ),
        if (authState.isSignedIn)
          SettingsGroup(
            children: [
              SettingsTile(
                key: const Key('account_sign_out_tile'),
                title: 'ログアウト',
                destructive: true,
                onTap: () => unawaited(_confirmSignOut(context, ref)),
              ),
            ],
          ),
        const Center(child: VersionLine()),
      ],
    );
  }

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final ok = await _confirm(
      context,
      title: 'ログアウト',
      message: 'YouTube Music アカウントとの連携を解除します。ダウンロード済みの曲と設定は残ります。',
      confirmLabel: 'ログアウト',
      destructive: true,
    );
    if (ok) {
      await ref.read(authControllerProvider.notifier).signOut();
    }
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    final creds = authState.credentials;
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
                    if (authState.isSignedIn)
                      Row(
                        children: [
                          YtmArtwork(
                            artworkUrl: creds?.avatarUrl,
                            size: 52,
                            borderRadius: BorderRadius.circular(26),
                            fallbackIcon: Icons.person_rounded,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  creds?.accountName?.isNotEmpty == true
                                      ? creds!.accountName!
                                      : 'YouTube Music 連携済み',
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
                                      'PC サーバ連携中',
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
                            ),
                          ),
                        ],
                      )
                    else ...[
                      Text(
                        'ログインするとライブラリ・いいね済み楽曲・高評価操作を YouTube Music と同期できます。',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: surface.fg(0.70),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () => context.push('/auth/login'),
                            icon: const Icon(Icons.login_rounded, size: 18),
                            label: const Text('Google でログイン'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () =>
                                unawaited(_showCookieSheet(context, ref)),
                            icon: const Icon(Icons.key_rounded, size: 18),
                            label: const Text('Cookie を貼り付け'),
                          ),
                        ],
                      ),
                    ],
                    if (authState.errorMessage != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        authState.errorMessage!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFF87171),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showCookieSheet(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final rawCookie = await showStackedSheet<String>(
      context,
      builder: (_) => const _CookieSignInSheet(),
    );
    if (rawCookie == null || rawCookie.isEmpty || !context.mounted) return;

    if (YtmAuthCredentials.parseFromCookieHeader(rawCookie) == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('SAPISID / __Secure-3PAPISID が見つかりません')),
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
              ? 'YouTube Music アカウントと連携しました'
              : (ref.read(authControllerProvider).errorMessage ??
                    'サインインに失敗しました'),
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
    return StackedSheetPage(
      key: const Key('cookie_sign_in_sheet'),
      title: 'Cookie ヘッダでサインイン',
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('cookie_sign_in_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('サインイン'),
        ),
      ],
      children: [
        Text(
          'YouTube Music のリクエストに含まれる Cookie 文字列（SAPISID または __Secure-3PAPISID を含む値）を貼り付けてください。端末内のみに保存されます。',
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

class SettingsTopPage extends StatelessWidget {
  const SettingsTopPage({super.key});

  @override
  Widget build(BuildContext context) {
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

    return _SheetPage(
      pageKey: const Key('settings_top_page'),
      title: '設定',
      children: [
        SettingsGroup(
          header: 'リスニング',
          children: [
            category(
              keyName: 'settings_category_audio',
              icon: Icons.graphic_eq_rounded,
              title: '再生と音質',
              page: (_) => const AudioSettingsPage(),
            ),
            category(
              keyName: 'settings_category_lyrics',
              icon: Icons.lyrics_outlined,
              title: '歌詞と対訳',
              page: (_) => const LyricsSettingsPage(),
            ),
          ],
        ),
        SettingsGroup(
          header: '外観・アプリ',
          children: [
            category(
              keyName: 'settings_category_display',
              icon: Icons.tune_rounded,
              title: '外観と表示',
              page: (_) => const DisplaySettingsPage(),
            ),
            category(
              keyName: 'settings_category_storage',
              icon: Icons.sd_storage_outlined,
              title: 'ストレージとダウンロード',
              page: (_) => const StorageSettingsPage(),
            ),
            category(
              keyName: 'settings_category_unison',
              icon: Icons.settings_applications_outlined,
              title: '一般・連携',
              page: (_) => const UnisonSettingsPage(),
            ),
            category(
              keyName: 'settings_category_about',
              icon: Icons.info_outline_rounded,
              title: 'Kotone について',
              page: (_) => const AboutSettingsPage(),
            ),
          ],
        ),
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

    final enabled = settings.enabledProviders;
    final orderSubtitle = enabled.isEmpty
        ? 'すべてオフ（手動切替のみ）'
        : '${enabled.length}/${settings.providerOrder.length} 件有効・先頭: ${enabled.first.displayName}';

    return _SheetPage(
      pageKey: const Key('settings_lyrics_page'),
      title: '歌詞と対訳',
      children: [
        SettingsGroup(
          header: '歌詞の取得',
          children: [
            SettingsTile(
              key: const Key('settings_lyrics_provider_order_tile'),
              leadingIcon: Icons.format_list_numbered_rounded,
              title: '歌詞の取得順序',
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
          header: '優先する歌詞対訳の言語',
          footer: '自動翻訳は使わず、歌詞に付属する対訳を採用します（複数言語がある場合は選択言語を優先）。',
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
          header: '対訳・ローマ字',
          children: [
            SettingsSwitchTile(
              title: '対訳を表示',
              subtitle: '歌詞データに付属する対訳を表示します',
              value: settings.showTranslation,
              onChanged: (_) => notifier.toggleTranslation(),
            ),
            SettingsSwitchTile(
              title: '読み仮名・ローマ字を表示',
              value: settings.showTransliteration,
              onChanged: (_) => notifier.toggleTransliteration(),
            ),
            SettingsSwitchTile(
              key: const Key('settings_lyrics_roman_only_switch'),
              title: 'ローマ字歌詞のみ表示',
              subtitle: '原文の代わりにローマ字・読み仮名を表示します（データがない行は原文を表示）',
              value: settings.romanOnly,
              onChanged: settings.showTransliteration
                  ? (value) => unawaited(notifier.setRomanOnly(value))
                  : null,
            ),
            SettingsSwitchTile(
              title: '自動ローマ字・音訳を有効化',
              subtitle: '日本語かな変換と外国語発音ガイドを補完します',
              value: settings.autoTransliterate,
              onChanged: (_) {
                notifier.toggleAutoTransliterate();
                refreshLyrics();
              },
            ),
          ],
        ),
        SettingsGroup(
          header: '歌詞の見た目',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '文字サイズ',
                          style: TextStyle(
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
                          tooltip: '100% に戻す',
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
                  const Text(
                    '字の太さ',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
                          label: Text(option.label),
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
                      const Expanded(
                        child: Text(
                          '訳・ローマ字の大きさ',
                          style: TextStyle(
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
                          tooltip: '100% に戻す',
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
          header: '歌詞の同期',
          footer: 'すべての曲に共通で適用するタイミング調整です。曲別の調整と合算されます（+ で遅く、- で早く）。',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '全体のタイミング調整',
                          style: TextStyle(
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
                        child: const Text('0 に戻す'),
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

  static String _providerDescription(LyricsProviderType type) {
    return switch (type) {
      LyricsProviderType.unison => '単語同期対応・BetterLyrics コミュニティ',
      LyricsProviderType.betterLyricsCompat =>
        'Apple / Musixmatch / Spotify 由来の TTML（共用サーバー）',
      LyricsProviderType.amll => '有志が手で付けた単語同期（CC0・収録は少なめ）',
      LyricsProviderType.buaaa => '日本語の曲が中心の単語同期',
      LyricsProviderType.liriqo => 'Apple Music などを束ねた API（応答が遅め・最後の手段向き）',
      LyricsProviderType.lrchub => '単語・行同期対応（サイトで直接編集可）',
      LyricsProviderType.lrclib => '行同期 LRC コミュニティ',
      LyricsProviderType.netease => '単語同期 (YRC) / 行同期',
      LyricsProviderType.kugou => '行同期 LRC',
      LyricsProviderType.ytmOfficial => 'YouTube Music 公式歌詞',
      LyricsProviderType.sample => 'ローカルサンプル',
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

    return _SheetPage(
      pageKey: const Key('settings_lyrics_order_page'),
      title: '歌詞の取得順序',
      children: [
        SettingsGroup(
          header: 'ドラッグで優先順を変更・スイッチでオン/オフ',
          footer: '上にあるプロバイダほど優先されます（同じ同期精度の場合）。単語同期が見つかると確定します。オフにしたプロバイダは自動取得から除外されますが、歌詞画面の左上メニューから個別に選択できます。',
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
                                  _providerDescription(type),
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
              title: '初期順序に戻す',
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
    return _SheetPage(
      pageKey: const Key('settings_audio_page'),
      title: '再生と音質',
      children: [
        SettingsGroup(
          header: '再生',
          children: [
            SettingsSwitchTile(
              key: const Key('settings_autoplay_switch'),
              title: '自動再生',
              subtitle: '再生キューが終わったら、似た曲を続けて再生します',
              value: autoplay,
              onChanged: (value) => unawaited(
                ref.read(autoplayProvider.notifier).setEnabled(value),
              ),
            ),
            SettingsTile(
              key: const Key('settings_playback_speed_tile'),
              leadingIcon: Icons.speed_rounded,
              title: '再生速度',
              subtitle:
                  '${formatPlaybackSpeed(playbackSpeed)}（アプリ起動ごとに 1.0x に戻ります）',
              showChevron: true,
              onTap: () => unawaited(showPlaybackSpeedSheet(context)),
            ),
            if (!kIsWeb)
              SettingsSwitchTile(
                key: const Key('settings_keep_screen_on_switch'),
                title: '音楽の再生中は画面をオンに保つ',
                subtitle: '再生中に画面が自動でスリープしないようにします',
                value: keepScreenOn,
                onChanged: (value) => unawaited(
                  ref.read(keepScreenOnProvider.notifier).setEnabled(value),
                ),
              ),
          ],
        ),
        SettingsGroup(
          header: '音質',
          footer: kIsWeb
              ? 'Web 版は通常音質で再生します。高音質はアプリ版（Premium アカウント）で利用できます。'
              : '高音質は Premium アカウントで約256kbps になります。取得できない場合は自動で通常音質に切り替わります。',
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
                      label: const Text('高音質（Premium）'),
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
                      label: const Text('通常'),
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
            header: '再生履歴',
            footer: 'ログイン中にアプリで再生した曲を、YouTube Music の再生履歴（Recap の集計対象）に記録します。ダウンロード済みの曲のオフライン再生は記録しません。',
            children: [
              SettingsSwitchTile(
                key: const Key('settings_playback_history_switch'),
                title: '再生履歴に記録',
                value: recordHistory,
                onChanged: (value) => unawaited(
                  ref.read(playbackHistoryProvider.notifier).setEnabled(value),
                ),
              ),
            ],
          ),
        SettingsGroup(
          header: 'コンテンツ',
          footer: 'E マークの付いた曲を一覧、検索、再生キュー、自動再生から除外します。再生中の曲は最後まで流れます。ダウンロード済みの曲は除外されません。',
          children: [
            SettingsSwitchTile(
              key: const Key('settings_hide_explicit_switch'),
              title: '露骨な表現を含む曲を非表示',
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
    return _SheetPage(
      pageKey: const Key('settings_display_page'),
      title: '外観と表示',
      children: [
        SettingsGroup(
          header: '外観',
          footer: '全画面プレイヤーと歌詞画面は視認性のためダーク表示を維持します。',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'テーマ',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
                          label: Text(option.label),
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
                      const Expanded(
                        child: Text(
                          'アクセントカラー',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        accentOption.label,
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
                title: 'アプリアイコン',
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
              title: '省電力モード',
              subtitle: '背景ぼかし・グロー演出を軽量化します',
              value: settings.lowPowerMode,
              onChanged: (_) => notifier.toggleLowPowerMode(),
            ),
            SettingsSwitchTile(
              key: const Key('settings_landscape_layout_switch'),
              title: '横画面レイアウト',
              subtitle:
                  '横向きのときにワイドレイアウトを使います'
                  '（この端末の初期値: ${deviceDefault ? 'オン' : 'オフ'}）',
              value: AppLayout.effectiveLandscape(
                settings,
                deviceDefaultLandscape: deviceDefault,
              ),
              onChanged: notifier.setLandscapeLayout,
            ),
            SettingsSwitchTile(
              title: 'フレームタイミング計測（FPS / UI / GPU）',
              subtitle: '画面上部に直近 30 フレームの描画負荷を表示します',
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

    Future<void> handleSelect(AppIconVariant variant) async {
      final ok = await notifier.selectVariant(variant);
      if (!context.mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (ok) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              isAndroid
                  ? 'アプリアイコンを「${variant.displayName}」へ変更しました（ホーム画面の反映まで数秒かかる場合があります）'
                  : 'アプリアイコンを「${variant.displayName}」へ変更しました',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        final msg = ref.read(appIconProvider).errorMessage ?? 'アイコンの変更に失敗しました';
        messenger?.showSnackBar(
          SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
        );
      }
    }

    return _SheetPage(
      pageKey: const Key('settings_app_icon_page'),
      title: 'アプリアイコン',
      children: [
        if (!iconState.isSupported)
          const SettingsGroup(
            children: [
              SettingsTile(
                title: 'この端末ではアイコン変更を利用できません',
                subtitle: 'iOS または Android 端末のアプリから変更できます',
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
              ? 'Android の仕様上、アイコンを切り替えるとホーム画面の更新に伴いアプリが一時的に閉じることがあります。'
              : 'iOS では変更後にシステムの確認ダイアログが表示されます。',
          children: [
            SettingsTile(
              key: const Key('settings_app_icon_reset_btn'),
              title: 'デフォルトのアイコンに戻す',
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
      label: option.label,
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
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('歌詞・翻訳キャッシュを消去しました')));
      }
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetPage(
      pageKey: const Key('settings_storage_page'),
      title: 'ストレージとダウンロード',
      children: [
        SettingsGroup(
          header: '端末内歌詞キャッシュ',
          children: [
            SettingsTile(
              title: '保存済み: $_cachedCount 曲',
              subtitle: '最大 60 曲を保持します（古いものから入れ替え）',
              trailing: OutlinedButton(
                key: const Key('settings_clear_cache_btn'),
                onPressed: _clearingCache ? null : _clearCaches,
                child: _clearingCache
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('消去'),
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
    return const _SheetPage(
      pageKey: Key('settings_downloads_page'),
      title: 'ダウンロード',
      children: [_DownloadsGroup()],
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
    final ok = await _confirm(
      context,
      title: 'ダウンロードをすべて削除',
      message: 'オフライン保存した曲をすべて端末から削除します。この操作は取り消せません。',
      confirmLabel: 'すべて削除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _clearing = true);
    try {
      await ref.read(downloadControllerProvider.notifier).clearAllDownloads();
      messenger.showSnackBar(
        const SnackBar(content: Text('オフラインダウンロードをすべて削除しました')),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('オフラインダウンロードの削除に失敗しました: $e')),
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  String _formatLastRefreshed(DateTime? dt) {
    if (dt == null) return '未更新';
    final diff = DateTime.now().toUtc().difference(dt.toUtc());
    if (diff.inMinutes < 1) return 'たった今';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分前';
    if (diff.inHours < 24) return '${diff.inHours} 時間前';
    return '${diff.inDays} 日前';
  }

  @override
  Widget build(BuildContext context) {
    final downloads = ref.watch(downloadControllerProvider);
    final smart = downloads.smartSettings;
    final notifier = ref.read(downloadControllerProvider.notifier);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsGroup(
          header: 'スマートダウンロード',
          footer: 'アプリ起動時にお気に入りの曲やプレイリストを自動でオフライン保存します。手動ダウンロードした曲は自動削除されません。',
          children: [
            SettingsTile(
              title: 'スマートダウンロード',
              subtitle: smart.enabled
                  ? '${smart.maxTracks} 曲（約 ${smart.estimatedSizeMb.round()} MB）・最終更新: ${_formatLastRefreshed(smart.lastRefreshedAt)}'
                  : 'オフ',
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
                title: '最近再生した曲',
                subtitle: '最近再生した曲を最大 20 曲まで自動ダウンロードします',
                trailing: Switch(
                  key: const Key('settings_smart_recent_switch'),
                  value: smart.includeRecentlyPlayed,
                  onChanged: (value) =>
                      unawaited(notifier.setSmartIncludeRecentlyPlayed(value)),
                ),
              ),
              SettingsTile(
                title: '今すぐ更新',
                subtitle: downloads.isSmartRefreshing
                    ? '候補を取得中...'
                    : 'スマートダウンロードの候補を再取得して補充します',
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
                      : const Text('更新'),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SettingsGroup(
          header: 'オフラインダウンロード',
          footer: 'ダウンロードした曲は、通信がなくても再生できます。',
          children: [
            SettingsTile(
              title:
                  '保存済み: ${downloads.count} 曲（${downloads.formattedTotalSize}）',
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
                    : const Text('すべて削除'),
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
    return _SheetPage(
      pageKey: const Key('settings_unison_page'),
      title: '一般・連携',
      children: [
        SettingsGroup(
          header: '一般',
          footer: '次回の起動時に最初に開くタブを選びます。',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '起動時のページ',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
                          label: Text(tab.label),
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
          header: '設定のバックアップ',
          footer: 'アプリの表示・再生・歌詞などの設定を JSON 形式で書き出します。ログイン情報・Unison 秘密鍵・キャッシュは含まれません。',
          children: [
            SettingsTile(
              key: const Key('settings_backup_export_tile'),
              leadingIcon: Icons.upload_rounded,
              title: '設定をエクスポート',
              showChevron: true,
              onTap: () => unawaited(_exportSettings(context)),
            ),
            SettingsTile(
              key: const Key('settings_backup_import_tile'),
              leadingIcon: Icons.download_rounded,
              title: '設定をインポート',
              showChevron: true,
              onTap: () => unawaited(_importSettings(context, ref)),
            ),
          ],
        ),
        SettingsGroup(
          header: 'Unison / BetterLyrics',
          footer: 'Unison 歌詞への投票・歌詞リクエスト・問題報告に使う匿名 ECDSA P-256 鍵ペアです。BetterLyrics ブラウザ拡張と JSON 形式で相互に引き継げます。',
          children: [
            SettingsTile(
              title: '現在の Key ID',
              trailing: unisonState.keyId == null
                  ? null
                  : _UnisonKeyBadge(registered: unisonState.isKeyRegistered),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  unisonState.shortKeyId ?? '未生成（初回投票・リクエスト・エクスポート時に自動作成）',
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
              title: 'ID をエクスポート',
              showChevron: true,
              onTap: unisonState.isLoadingIdentity
                  ? null
                  : () => unawaited(_exportIdentity(context, ref)),
            ),
            SettingsTile(
              key: const Key('settings_unison_import_btn'),
              leadingIcon: Icons.download_rounded,
              title: 'ID をインポート',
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
    try {
      final exportedJson = await SettingsBackupService.exportToJson();
      if (!context.mounted) return;
      final copied = await showStackedSheet<bool>(
        context,
        builder: (sheetContext) => StackedSheetPage(
          key: const Key('settings_backup_export_sheet'),
          title: '設定のエクスポート',
          actions: [
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(false),
              child: const Text('閉じる'),
            ),
            if (!kIsWeb)
              OutlinedButton.icon(
                key: const Key('settings_backup_share_btn'),
                onPressed: () async {
                  await SharePlus.instance.share(
                    ShareParams(text: exportedJson, subject: 'Kotone 設定バックアップ'),
                  );
                },
                icon: const Icon(Icons.share_rounded, size: 16),
                label: const Text('共有'),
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
              label: const Text('コピー'),
            ),
          ],
          children: [
            Text(
              'ログイン情報・Unison 秘密鍵・ダウンロードやキャッシュは含まれません。',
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
          const SnackBar(content: Text('設定 JSON をクリップボードにコピーしました')),
        );
      }
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('設定のエクスポートに失敗しました: $e')));
    }
  }

  Future<void> _importSettings(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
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
        : '\n（未対応の ${parsed.ignoredUnknownKeys.length} 件のキーは無視されます）';
    final confirmed = await _confirm(
      context,
      title: '設定をインポート',
      message: '${parsed.applicableCount} 件の設定を適用します。よろしいですか？$ignoredNote',
      confirmLabel: '適用する',
    );
    if (!confirmed || !context.mounted) return;
    try {
      final result = await SettingsBackupService.applyBackup(parsed, ref: ref);
      final summary = result.warningMessage != null
          ? '${result.appliedCount} 件を適用しました（注意: ${result.warningMessage}）'
          : '${result.appliedCount} 件の設定をインポートしました';
      messenger?.showSnackBar(SnackBar(content: Text(summary)));
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('設定のインポートに失敗しました: $e')));
    }
  }

  Future<void> _exportIdentity(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final exportedJson = await ref
          .read(unisonCommunityProvider.notifier)
          .exportIdentityJson();
      if (!context.mounted) return;
      final copied = await showStackedSheet<bool>(
        context,
        builder: (sheetContext) => StackedSheetPage(
          key: const Key('unison_export_sheet'),
          title: 'BetterLyrics / Unison ID エクスポート',
          actions: [
            TextButton(
              onPressed: () => Navigator.of(sheetContext).pop(false),
              child: const Text('閉じる'),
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
              label: const Text('コピー'),
            ),
          ],
          children: [
            Text(
              'BetterLyrics ブラウザ拡張と互換性のある JSON です。秘密鍵が含まれるため、第三者には共有しないでください。',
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
          const SnackBar(content: Text('Unison ID（JSON）をクリップボードにコピーしました')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Unison ID のエクスポートに失敗しました: $e')),
      );
    }
  }

  Future<void> _importIdentity(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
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
        SnackBar(content: Text('Unison ID（$shortId）をインポートしました')),
      );
    } on FormatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Unison ID のインポートに失敗しました: $e')),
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
        registered ? 'Unison 登録済み' : 'ローカル作成済み',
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
    return StackedSheetPage(
      key: const Key('settings_backup_import_sheet'),
      title: '設定のインポート',
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('settings_backup_import_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('確認してインポート'),
        ),
      ],
      children: [
        Text(
          'Kotone モバイル設定からエクスポートした JSON（version: 1）を貼り付けてください。',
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
    return StackedSheetPage(
      key: const Key('unison_import_sheet'),
      title: 'BetterLyrics / Unison ID インポート',
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: const Key('settings_unison_import_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('インポート'),
        ),
      ],
      children: [
        Text(
          'BetterLyrics 拡張機能または別端末からエクスポートした Identity JSON（version: 1）を貼り付けてください。現在の端末 ID は上書きされます。',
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
    return _SheetPage(
      pageKey: const Key('settings_about_page'),
      title: 'Kotone について',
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
          header: 'ライセンス・帰属表示',
          footer: '最優先歌詞プロバイダとして利用する Unison には Unison Community License が適用されます（個人利用・非営利・OSS 限定）。歌詞表示画面の末尾に Unison および投稿キュレーターのクレジットを表示しています。',
          children: [
            const SettingsTile(
              title: 'Kotone は MIT License の下で開発されているオープンソース・クライアントです。',
            ),
            const SettingsTile(
              title: '高音質再生の署名解読には yt-dlp/ejs の EJS ソルバー（Unlicense）を使用します。同梱ライブラリは meriyah（ISC License）および astring（MIT License）です。',
            ),
            SettingsTile(
              title: 'Unison を開く',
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
              title: '更新履歴',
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
          header: '診断',
          children: [
            SettingsTile(
              key: const Key('settings_copy_device_log_tile'),
              title: '診断ログをコピー',
              subtitle: '直近の再生・自動再生ログをクリップボードへコピーします',
              trailing: Icon(
                Icons.copy_rounded,
                size: 18,
                color: context.kotoneTheme.fg(0.45),
              ),
              onTap: () {
                final text = DeviceLog.dump();
                unawaited(
                  Clipboard.setData(
                    ClipboardData(text: text.isEmpty ? '(ログなし)' : text),
                  ),
                );
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(
                    content: Text('診断ログをコピーしました'),
                    duration: Duration(seconds: 2),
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
    final credential = UpdateCredential(
      username: _usernameController.text.trim(),
      password: _passwordController.text,
    );
    if (!credential.isValid) {
      setState(() => _message = 'ユーザー名とパスワードを入力してください');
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
        _message = '保存しました';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _message = '保存できませんでした');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearCredential() async {
    try {
      await ref.read(updateChannelStoreProvider).clearCredential();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _hasSavedCredential = false;
      _usernameController.clear();
      _passwordController.clear();
      _message = '削除しました';
    });
  }

  @override
  Widget build(BuildContext context) {
    final channel = ref.watch(updateChannelProvider);
    final isEarly = channel == UpdateChannel.early;
    return SettingsGroup(
      header: 'アップデート',
      footer: isEarly
          ? '案内された認証情報を入力すると、新しいバージョンを早めに受け取れます。認証できない場合は通常の受け取り方で確認します。'
          : '新しいバージョンが公開されたときに通知します。',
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
                  label: const Text('通常'),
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
                  label: const Text('早めに受け取る'),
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
                  decoration: const InputDecoration(
                    labelText: 'ユーザー名',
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
                    labelText: 'パスワード',
                    hintText: _hasSavedCredential ? '保存済み' : null,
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
                      child: const Text('保存'),
                    ),
                    if (_hasSavedCredential) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        key: const Key('update_credential_clear_btn'),
                        onPressed: () => unawaited(_clearCredential()),
                        child: const Text('認証情報を削除'),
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
          child: const Text('キャンセル'),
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
