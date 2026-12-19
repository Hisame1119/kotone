import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/widgets/version_line.dart';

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

Widget _harness(Widget child, _FakeCredentialStore credentialStore) {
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
        (ref) => UpdateChannelStore(credentialStore: credentialStore),
      ),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('バージョンとビルド番号を分けて表示する', (tester) async {
    await tester.pumpWidget(
      _harness(const VersionLine(showBuild: true), _FakeCredentialStore()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.2.0 (beta)'), findsOneWidget);
    expect(find.text('ビルド 123'), findsOneWidget);
  });

  testWidgets('詳細表示でなければビルド番号を出さない', (tester) async {
    await tester.pumpWidget(
      _harness(const VersionLine(), _FakeCredentialStore()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.2.0 (beta)'), findsOneWidget);
    expect(find.text('ビルド 123'), findsNothing);
  });

  testWidgets('安定版より新しいビルドはバージョン行が -nightly 表記になる', (tester) async {
    // 入っているビルド 123 に対し、記録済みの安定版は 120（未昇格）。
    SharedPreferences.setMockInitialValues({stableBuildKey: 120});
    await tester.pumpWidget(
      _harness(const VersionLine(showBuild: true), _FakeCredentialStore()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.2.0-nightly (beta)'), findsOneWidget);
    expect(find.text('ビルド 123'), findsOneWidget);
  });

  testWidgets('安定版と同一ビルドはバージョン行が通常表記になる', (tester) async {
    SharedPreferences.setMockInitialValues({stableBuildKey: 123});
    await tester.pumpWidget(
      _harness(const VersionLine(showBuild: true), _FakeCredentialStore()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.2.0 (beta)'), findsOneWidget);
    expect(find.textContaining('nightly'), findsNothing);
  });

  testWidgets('埋め込み種別が早期版なら照合結果によらず -nightly 表記になる', (tester) async {
    SharedPreferences.setMockInitialValues({stableBuildKey: 123});
    await tester.pumpWidget(
      ProviderScope(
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
          embeddedBuildChannelProvider.overrideWith(
            (ref) => BuildChannel.early,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: VersionLine(showBuild: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.2.0-nightly (beta)'), findsOneWidget);
  });

  testWidgets('受け取り方は中立ラベルで切り替え、認証情報を保存できる', (tester) async {
    final credentialStore = _FakeCredentialStore();
    await tester.pumpWidget(
      _harness(const AboutSettingsPage(), credentialStore),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kotone バージョン 0.2.0 (beta)'), findsOneWidget);
    expect(find.text('ビルド 123'), findsOneWidget);
    // 入口行の右に現在値だけが出る（横並びチップは無い）
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('通常'), findsOneWidget);
    expect(find.text('早めに受け取る'), findsNothing);
    expect(find.textContaining('stable'), findsNothing);
    expect(find.textContaining('dev'), findsNothing);

    await tester.tap(find.byKey(const Key('update_channel_tile')));
    await tester.pumpAndSettle();
    expect(find.text('早めに受け取る'), findsOneWidget);
    await tester.tap(find.byKey(const Key('update_channel_early')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
    await tester.pumpAndSettle();
    expect(find.text('早めに受け取る'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('update_credential_username_field')),
      'user',
    );
    await tester.enterText(
      find.byKey(const Key('update_credential_password_field')),
      'pass',
    );
    await tester.ensureVisible(
      find.byKey(const Key('update_credential_save_btn')),
    );
    await tester.tap(find.byKey(const Key('update_credential_save_btn')));
    await tester.pumpAndSettle();

    expect(credentialStore.credential?.username, 'user');
    expect(credentialStore.credential?.password, 'pass');
    expect(find.text('保存しました'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(updateChannelKey), UpdateChannel.early.name);
  });
}
