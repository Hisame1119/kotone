import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';

class _FakeCredentialStore implements UpdateCredentialStore {
  UpdateCredential? credential;

  @override
  Future<UpdateCredential?> load() async => credential;

  @override
  Future<void> save(UpdateCredential value) async {
    credential = value;
  }

  @override
  Future<void> clear() async {
    credential = null;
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
        (ref) => UpdateChannelStore(credentialStore: _FakeCredentialStore()),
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
  });
}
