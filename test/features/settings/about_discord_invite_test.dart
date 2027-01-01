import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';

class _FakeLegacyCredentialCleaner implements LegacyCredentialCleaner {
  @override
  Future<void> clearLegacyCredential() async {}
}

Widget _harness(Widget child) {
  return ProviderScope(
    overrides: [
      packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'Kotone',
          packageName: 'io.github.hisame1119.ytm_lyrics',
          version: '0.2.4',
          buildNumber: '727',
          buildSignature: '',
        ),
      ),
      updateChannelStoreProvider.overrideWith(
        (ref) => UpdateChannelStore(
          legacyCredentialCleaner: _FakeLegacyCredentialCleaner(),
        ),
      ),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

Future<void> _scrollToTile(WidgetTester tester) async {
  final tile = find.byKey(const Key('settings_discord_invite_tile'));
  await tester.scrollUntilVisible(
    tile,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('About shows the Discord invite tile by default', (tester) async {
    await tester.pumpWidget(_harness(const AboutSettingsPage()));
    await tester.pumpAndSettle();
    await _scrollToTile(tester);
    expect(
      find.byKey(const Key('settings_discord_invite_tile')),
      findsOneWidget,
    );
    expect(find.text('Discordコミュニティに参加'), findsOneWidget);
    expect(find.byIcon(Icons.discord), findsOneWidget);
  });

  testWidgets('invite tile is hidden when the URL is empty or malformed', (
    tester,
  ) async {
    for (final raw in ['', '   ', 'https://example.com/abc']) {
      await tester.pumpWidget(
        _harness(AboutSettingsPage(discordInviteUrlOverride: raw)),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings_discord_invite_tile')),
        findsNothing,
        reason: raw,
      );
    }
  });

  testWidgets('tapping the invite tile opens the configured URL', (
    tester,
  ) async {
    Uri? opened;
    await tester.pumpWidget(
      _harness(
        AboutSettingsPage(
          discordInviteLauncher: (uri) async {
            opened = uri;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _scrollToTile(tester);
    await tester.tap(find.byKey(const Key('settings_discord_invite_tile')));
    await tester.pumpAndSettle();
    expect(opened.toString(), 'https://discord.gg/Jub7ESkBsH');
  });

  testWidgets('a failed open shows the localized error message', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(AboutSettingsPage(discordInviteLauncher: (uri) async => false)),
    );
    await tester.pumpAndSettle();
    await _scrollToTile(tester);
    await tester.tap(find.byKey(const Key('settings_discord_invite_tile')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('リンクを開けませんでした'), findsOneWidget);
  });
}
