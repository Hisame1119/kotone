import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/auth/data/auth_credential_store.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _MemoryAuthCredentialStore implements AuthCredentialStore {
  _MemoryAuthCredentialStore([this._creds]);

  YtmAuthCredentials? _creds;

  @override
  Future<YtmAuthCredentials?> load() async => _creds;

  @override
  Future<void> save(YtmAuthCredentials credentials) async {
    _creds = credentials;
  }

  @override
  Future<void> clear() async {
    _creds = null;
  }
}

YtmAuthCredentials _signedInCreds() => YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sid; SID=abc',
  sapisid: 'test_sid',
  accountName: 'Test Listener',
  accountHandle: '@testlistener',
  savedAt: DateTime.utc(2026, 1, 1),
);

Widget _app({
  required AuthCredentialStore authStore,
  bool openSettings = false,
  bool openLyricsProviderOrder = false,
}) {
  return ProviderScope(
    overrides: [
      authCredentialStoreProvider.overrideWithValue(authStore),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'Kotone',
          packageName: 'io.github.hisame1119.ytm_lyrics',
          version: '0.2.1',
          buildNumber: '147',
          buildSignature: '',
        ),
      ),
    ],
    child: MaterialApp(
      locale: const Locale('ja', 'JP'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: kAppLocalizationsDelegates,
      theme: buildYtmLightTheme(accent: AppAccentColorOption.rose),
      darkTheme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
      themeMode: ThemeMode.dark,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAccountSheet(
              context,
              openSettings: openSettings,
              openLyricsProviderOrder: openLyricsProviderOrder,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('先頭ページは設定トップで、左の閉じるだけ・戻るも右の閉じるも無い', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
    expect(find.byKey(const Key('account_sheet_close_btn')), findsOneWidget);
    expect(find.byKey(const Key('sheet_page_back_btn')), findsNothing);
    expect(find.byKey(const Key('sheet_page_close_btn')), findsNothing);
    // アカウント画面は積まれていない
    expect(find.byKey(const Key('account_sheet_page')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('設定トップの並びはアカウントカード→カテゴリ→ダウンロード→更新履歴→バージョン→ログアウト', (tester) async {
    await tester.pumpWidget(
      _app(authStore: _MemoryAuthCredentialStore(_signedInCreds())),
    );
    await _openSheet(tester);

    double topOf(Key key) => tester.getTopLeft(find.byKey(key)).dy;
    // 先頭のアカウントカードに要約（名前・ハンドル）が出る
    expect(find.byKey(const Key('settings_account_card')), findsOneWidget);
    expect(find.text('Test Listener'), findsOneWidget);
    expect(find.text('@testlistener'), findsOneWidget);
    expect(
      topOf(const Key('settings_account_card')),
      lessThan(topOf(const Key('settings_category_audio'))),
    );
    expect(
      topOf(const Key('settings_category_audio')),
      lessThan(topOf(const Key('settings_category_lyrics'))),
    );

    // 下の方の項目はスクロールして確認する
    final scrollable = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_downloads_tile')),
      200,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('曲・'), findsOneWidget);
    expect(
      topOf(const Key('settings_category_about')),
      lessThan(topOf(const Key('settings_downloads_tile'))),
    );
    expect(
      topOf(const Key('settings_downloads_tile')),
      lessThan(topOf(const Key('settings_changelog_tile'))),
    );

    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_sign_out_tile')),
      200,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_sign_out_tile')), findsOneWidget);
    // バージョン表示の次にログアウトが最下部に来る
    expect(find.byKey(const Key('settings_version_line')), findsOneWidget);
    expect(
      topOf(const Key('settings_changelog_tile')),
      lessThan(topOf(const Key('settings_version_line'))),
    );
    expect(
      topOf(const Key('settings_version_line')),
      lessThan(topOf(const Key('settings_sign_out_tile'))),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('未ログインでは設定トップにログアウトが出ず、カードは案内文の要約になる', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    expect(find.textContaining('ログインすると'), findsOneWidget);
    // ログイン操作は設定トップには出ない（アカウント画面側）
    expect(find.text('Google でログイン'), findsNothing);
    expect(find.text('Cookie を貼り付け'), findsNothing);

    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_changelog_tile')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_sign_out_tile')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('アカウントカードを押すとアカウント画面へ移り、戻ると閉じるが左右に分かれる', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    await tester.tap(find.byKey(const Key('settings_account_card')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('account_sheet_page')), findsOneWidget);
    // ログイン操作はアカウント画面側にある
    expect(find.text('Google でログイン'), findsOneWidget);
    expect(find.text('Cookie を貼り付け'), findsOneWidget);
    // アカウント画面にダウンロード・更新履歴・設定への入口は無い
    expect(find.byKey(const Key('settings_downloads_tile')), findsNothing);
    expect(find.byKey(const Key('settings_changelog_tile')), findsNothing);

    // 下位ページは左に戻る・右に閉じるで、左右端から同じ余白
    final back = find.byKey(const Key('sheet_page_back_btn'));
    final close = find.byKey(const Key('sheet_page_close_btn'));
    expect(back, findsOneWidget);
    expect(close, findsOneWidget);
    final pageRect = tester.getRect(
      find.byKey(const Key('account_sheet_page')),
    );
    final backRect = tester.getRect(back);
    final closeRect = tester.getRect(close);
    expect(backRect.left - pageRect.left, closeTo(12, 0.5));
    expect(pageRect.right - closeRect.right, closeTo(12, 0.5));
    expect(backRect.center.dy, closeTo(closeRect.center.dy, 0.5));

    // 戻ると設定トップへ
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_sheet_page')), findsNothing);
    expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('下位ページの右の閉じるでシート全体が閉じる', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    await tester.tap(find.byKey(const Key('settings_category_lyrics')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_lyrics_page')), findsOneWidget);

    await tester.tap(find.byKey(const Key('sheet_page_close_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_lyrics_page')), findsNothing);
    expect(find.byKey(const Key('settings_top_page')), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ダウンロードと更新履歴が設定トップから開ける', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_downloads_tile')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_downloads_tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_downloads_page')), findsOneWidget);

    await tester.tap(find.byKey(const Key('sheet_page_back_btn')));
    await tester.pumpAndSettle();
    // 更新履歴タイルは外部URLを開く入口として残っている
    expect(find.byKey(const Key('settings_changelog_tile')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('openSettings でも設定トップが先頭で追加で積まれない', (tester) async {
    await tester.pumpWidget(
      _app(authStore: _MemoryAuthCredentialStore(), openSettings: true),
    );
    await _openSheet(tester);

    expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
    expect(find.byKey(const Key('sheet_page_back_btn')), findsNothing);
    expect(find.byKey(const Key('account_sheet_page')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('openLyricsProviderOrder でプロバイダ順へ直接到達し、戻ると設定トップへ戻れる', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        authStore: _MemoryAuthCredentialStore(),
        openLyricsProviderOrder: true,
      ),
    );
    await _openSheet(tester);

    expect(find.byKey(const Key('settings_lyrics_order_page')), findsOneWidget);
    expect(find.byKey(const Key('sheet_page_back_btn')), findsOneWidget);
    expect(find.byKey(const Key('sheet_page_close_btn')), findsOneWidget);

    // 戻る: 歌詞設定 → 設定トップ
    await tester.tap(find.byKey(const Key('sheet_page_back_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_lyrics_page')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sheet_page_back_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_top_page')), findsOneWidget);
    expect(find.byKey(const Key('sheet_page_back_btn')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('重ねシート（Cookie貼り付け）は左の×でそのシートだけ閉じる', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);
    await tester.tap(find.byKey(const Key('settings_account_card')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cookie を貼り付け'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cookie_sign_in_sheet')), findsOneWidget);
    // 重ねシートには右の閉じる（全体を閉じる）を置かない
    expect(
      find.descendant(
        of: find.byKey(const Key('cookie_sign_in_sheet')),
        matching: find.byKey(const Key('stacked_sheet_close_btn')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('cookie_sign_in_sheet')),
        matching: find.byKey(const Key('sheet_page_close_btn')),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('stacked_sheet_close_btn')));
    await tester.pumpAndSettle();
    // 重ねシートだけ閉じて、アカウント画面は残る
    expect(find.byKey(const Key('cookie_sign_in_sheet')), findsNothing);
    expect(find.byKey(const Key('account_sheet_page')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SheetHeaderBar は trailing を右端に固定しタイトルは中央', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SheetHeaderBar(
            title: 'タイトル',
            leading: SizedBox(key: Key('leading'), width: 34, height: 34),
            trailing: SizedBox(key: Key('trailing'), width: 34, height: 34),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final leadingRect = tester.getRect(find.byKey(const Key('leading')));
    final trailingRect = tester.getRect(find.byKey(const Key('trailing')));
    final titleRect = tester.getRect(find.text('タイトル'));
    expect(leadingRect.left, closeTo(12, 0.5));
    expect(800 - trailingRect.right, closeTo(12, 0.5));
    expect(titleRect.center.dx, closeTo(400, 0.5));
    expect(tester.takeException(), isNull);
  });
}
