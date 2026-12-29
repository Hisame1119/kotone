import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/discord_presence_provider.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/ios_discord_relay_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/privacy_page.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';

class _FakeLegacyCredentialCleaner implements LegacyCredentialCleaner {
  int clearCount = 0;
  bool fail = false;

  @override
  Future<void> clearLegacyCredential() async {
    clearCount++;
    if (fail) throw Exception('cleanup failed');
  }
}

Widget _harness(Widget child) {
  return ProviderScope(
    overrides: [
      packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'Kotone',
          packageName: 'io.github.hisame1119.ytm_lyrics',
          version: '0.2.0',
          buildNumber: '123',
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Kotone についてからプライバシー説明へ到達できる', (tester) async {
    // 既定（フィードバックフォームのフラグ無効）の About から開けること。
    await tester.pumpWidget(_harness(const AboutSettingsPage()));
    await tester.pumpAndSettle();

    final tile = find.byKey(const Key('settings_privacy_tile'));
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);
    expect(find.text('プライバシー'), findsOneWidget);

    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings_privacy_page')), findsOneWidget);
    expect(find.text('YouTube Music と Google'), findsOneWidget);
    expect(find.text('歌詞の取得'), findsOneWidget);

    // 下の方の章と外部リンクも表示されること。
    final unisonHeading = find.text('Unison の鍵 ID と投票など');
    await tester.scrollUntilVisible(
      unisonHeading,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(unisonHeading, findsOneWidget);

    final feedbackHeading = find.text('フィードバック');
    await tester.scrollUntilVisible(
      feedbackHeading,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(feedbackHeading, findsWidgets);

    final unisonLink = find.byKey(const Key('settings_privacy_link_unison'));
    await tester.scrollUntilVisible(
      unisonLink,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(unisonLink, findsOneWidget);
    expect(
      find.byKey(const Key('settings_privacy_link_google')),
      findsOneWidget,
    );
    // 非 Android / 利用不可時は Discord 章・リンクを出さない。
    expect(
      find.byKey(const Key('settings_privacy_link_discord')),
      findsNothing,
    );
    expect(find.text('Discord への再生中表示'), findsNothing);
  });

  testWidgets('端末内に残るものの説明に最近再生した曲の個別削除とアカウント履歴への影響が記載される', (tester) async {
    await tester.pumpWidget(_harness(const PrivacySettingsPage()));
    await tester.pumpAndSettle();

    final storageHeading = find.text('端末内に残るもの');
    await tester.scrollUntilVisible(
      storageHeading,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();

    final storageBodyFinder = find.textContaining('端末内の最近再生した曲は最大30曲');
    expect(storageBodyFinder, findsOneWidget);
    final storageBody = tester.widget<Text>(storageBodyFinder).data!;
    expect(storageBody, contains('最近再生した曲や再生履歴の一覧にある曲のメニューから 1 曲ずつ削除できます'));
    expect(storageBody, contains('ログイン中は YouTube Music の再生履歴からも削除されます'));
    expect(storageBody, contains('まとめて削除するボタンはアプリ内にありません'));
    expect(storageBody, isNot(contains('アプリ内に削除手段はありません')));
  });

  testWidgets('Android 利用可能ビルドではプライバシー説明に Discord 章とリンクが表示される (A6)', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discordPresenceAvailableProvider.overrideWithValue(true)],
        child: const MaterialApp(home: Scaffold(body: PrivacySettingsPage())),
      ),
    );
    await tester.pumpAndSettle();

    final discordHeading = find.text('Discord への再生中表示');
    await tester.scrollUntilVisible(
      discordHeading,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(discordHeading, findsOneWidget);
    expect(
      find.textContaining('曲名・アーティスト・アルバム・ジャケット画像の URL・再生位置'),
      findsOneWidget,
    );
    expect(find.textContaining('既定はオフ'), findsOneWidget);
    expect(find.textContaining('Discord アカウントの連携は行いません'), findsOneWidget);

    final discordLink = find.byKey(const Key('settings_privacy_link_discord'));
    await tester.scrollUntilVisible(
      discordLink,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(discordLink, findsOneWidget);
    expect(find.text('Discord プライバシーポリシー'), findsOneWidget);
  });

  testWidgets('iOS 利用可能時はプライバシー説明に E2EE リレー版 Discord 章とリンクが表示される (A8)', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(false),
          iosDiscordAvailableProvider.overrideWithValue(true),
        ],
        child: const MaterialApp(home: Scaffold(body: PrivacySettingsPage())),
      ),
    );
    await tester.pumpAndSettle();

    final discordHeading = find.text('Discord への再生中表示');
    await tester.scrollUntilVisible(
      discordHeading,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(discordHeading, findsOneWidget);
    expect(find.textContaining('暗号化'), findsOneWidget);
    expect(find.textContaining('最大90秒間'), findsOneWidget);
    expect(find.textContaining('既定はオフ'), findsOneWidget);
    expect(find.textContaining('Discord アカウントの連携は行いません'), findsOneWidget);

    final discordLink = find.byKey(const Key('settings_privacy_link_discord'));
    await tester.scrollUntilVisible(
      discordLink,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(discordLink, findsOneWidget);
    expect(find.text('Discord プライバシーポリシー'), findsOneWidget);
  });
}
