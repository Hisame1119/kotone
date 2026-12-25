import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_theme.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../cast/domain/cast_models.dart';
import '../../../discord_presence/presentation/providers/discord_presence_provider.dart';
import '../../../discord_presence/presentation/providers/ios_discord_relay_provider.dart';
import 'sheet_route.dart';

/// 外部規約・プライバシー文書へのリンク先。
const String privacyGooglePolicyUrl = 'https://policies.google.com/privacy';
const String privacyYouTubeTermsUrl = 'https://www.youtube.com/t/terms';
const String privacyBetterLyricsUrl = 'https://betterlyrics.org/';
const String privacyUnisonUrl = 'https://unison.betterlyrics.org/';
const String privacyDiscordPolicyUrl = 'https://discord.com/privacy';

/// プライバシー説明ページ。
///
/// 設定「Kotone について」から、機能フラグの状態によらず通常表示で
/// 到達できる。記載は現在の実装の実態（送信先・既定値・端末内保持）に
/// 合わせる。送信先や既定値を変えたら、この画面の文言も合わせて直す。
class PrivacySettingsPage extends ConsumerWidget {
  const PrivacySettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final discordAvailable = ref.watch(discordPresenceAvailableProvider);
    final iosDiscordAvailable = ref.watch(iosDiscordAvailableProvider);
    final web = isWebRuntime;
    final sections = <(String, String)>[
      (
        l10n.privacyYtmTitle,
        web ? l10n.privacyYtmBodyWeb : l10n.privacyYtmBody,
      ),
      (
        l10n.privacyLyricsTitle,
        web ? l10n.privacyLyricsBodyWeb : l10n.privacyLyricsBody,
      ),
      (l10n.privacyUnisonTitle, l10n.privacyUnisonBody),
      (l10n.privacyTranslationTitle, l10n.privacyTranslationBody),
      if (!web) (l10n.privacyUpdateTitle, l10n.privacyUpdateBody),
      if (!web) (l10n.privacyTvLoginTitle, l10n.privacyTvLoginBody),
      if (tvCastEnabled) (l10n.privacyCastTitle, l10n.privacyCastBody),
      if (discordAvailable) (l10n.privacyDiscordTitle, l10n.privacyDiscordBody),
      if (iosDiscordAvailable)
        (l10n.privacyDiscordTitle, l10n.privacyDiscordIosBody),
      (l10n.privacyFeedbackTitle, l10n.privacyFeedbackBody),
      (
        l10n.privacyStorageTitle,
        web ? l10n.privacyStorageBodyWeb : l10n.privacyStorageBody,
      ),
      (l10n.privacyAnalyticsTitle, l10n.privacyAnalyticsBody),
    ];
    final links = <(String, String, String)>[
      (
        'settings_privacy_link_google',
        l10n.privacyLinkGoogle,
        privacyGooglePolicyUrl,
      ),
      (
        'settings_privacy_link_youtube',
        l10n.privacyLinkYouTube,
        privacyYouTubeTermsUrl,
      ),
      (
        'settings_privacy_link_better_lyrics',
        l10n.privacyLinkBetterLyrics,
        privacyBetterLyricsUrl,
      ),
      (
        'settings_privacy_link_unison',
        l10n.privacyLinkUnison,
        privacyUnisonUrl,
      ),
      if (discordAvailable || iosDiscordAvailable)
        (
          'settings_privacy_link_discord',
          l10n.privacyLinkDiscord,
          privacyDiscordPolicyUrl,
        ),
    ];
    return SheetPage(
      pageKey: const Key('settings_privacy_page'),
      title: l10n.privacyTitle,
      children: [
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Text(
                l10n.privacyIntro,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.55,
                  color: context.kotoneTheme.fg(0.85),
                ),
              ),
            ),
          ],
        ),
        for (final (title, body) in sections)
          SettingsGroup(
            header: title,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Text(
                  body,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.55,
                    color: context.kotoneTheme.fg(0.85),
                  ),
                ),
              ),
            ],
          ),
        SettingsGroup(
          header: l10n.privacyLinksTitle,
          children: [
            for (final (keyName, title, url) in links)
              SettingsTile(
                key: Key(keyName),
                title: title,
                accent: true,
                trailing: Icon(
                  Icons.open_in_new_rounded,
                  size: 18,
                  color: context.kotoneTheme.fg(0.45),
                ),
                onTap: () => unawaited(_openExternal(url)),
              ),
          ],
        ),
      ],
    );
  }
}

Future<void> _openExternal(String url) async {
  final uri = Uri.parse(url);
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
