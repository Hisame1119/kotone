import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../settings/presentation/sheet/account_sheet.dart';
import 'ytm_artwork.dart';

/// アカウントアイコン（設定・アカウント画面導線・ホーム／検索／ライブラリ共通）。
class AccountSettingsButton extends ConsumerWidget {
  const AccountSettingsButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(
      authControllerProvider.select(
        (s) => (
          signedIn: s.isSignedIn,
          avatarUrl: s.credentials?.avatarUrl,
          accountName: s.credentials?.accountName,
        ),
      ),
    );
    final trimmedName = account.accountName?.trim() ?? '';
    final initial = trimmedName.isNotEmpty
        ? String.fromCharCode(trimmedName.runes.first).toUpperCase()
        : '';
    final surface = context.kotoneTheme;

    return IconButton(
      key: const Key('account_avatar_button'),
      tooltip: context.l10n.accountSettingsTooltip,
      onPressed: () => unawaited(showAccountSheet(context)),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          if (account.signedIn && (account.avatarUrl?.isNotEmpty ?? false))
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: surface.hairline(0.24), width: 1),
              ),
              child: Padding(
                padding: const EdgeInsets.all(1),
                child: YtmArtwork(
                  artworkUrl: account.avatarUrl,
                  size: 28,
                  borderRadius: BorderRadius.circular(999),
                  fallbackIcon: Icons.person_rounded,
                ),
              ),
            )
          else if (account.signedIn)
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFFFF2D55).withValues(alpha: 0.72),
                    const Color(0xFF7C3AED).withValues(alpha: 0.72),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
              ),
              alignment: Alignment.center,
              child: initial.isNotEmpty
                  ? Text(
                      initial,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.0,
                      ),
                    )
                  : const Icon(
                      Icons.person_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
            )
          else
            Icon(
              Icons.account_circle_outlined,
              size: 26,
              color: surface.fg(0.88),
            ),
          if (account.signedIn)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: const Color(0xFF4ADE80),
                  shape: BoxShape.circle,
                  border: Border.all(color: surface.scaffoldBg, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
