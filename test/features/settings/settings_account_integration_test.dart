import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/auth/data/auth_credential_store.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/ios_discord_credential_store.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/domain/ios_discord_relay_models.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/discord_presence_provider.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/ios_discord_relay_provider.dart';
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

  testWidgets(
    '設定トップの並びはアカウントカード→再生と品質→歌詞→一般→外観→ダウンロード→連携→フィードバック→Kotoneについて→ログアウト',
    (tester) async {
      await tester.pumpWidget(
        _app(authStore: _MemoryAuthCredentialStore(_signedInCreds())),
      );
      await _openSheet(tester);

      // 旧セクション見出しは無い
      expect(find.text('リスニング'), findsNothing);
      expect(find.text('外観・アプリ'), findsNothing);
      // 先頭のアカウントカードに要約（名前・ハンドル）が出る
      expect(find.byKey(const Key('settings_account_card')), findsOneWidget);
      expect(find.text('Test Listener'), findsOneWidget);
      expect(find.text('@testlistener'), findsOneWidget);

      // カテゴリの並び（画面外のものはスクロールしながら位置を記録する）
      const order = [
        'settings_account_card',
        'settings_category_audio',
        'settings_category_lyrics',
        'settings_category_general',
        'settings_category_display',
        'settings_category_downloads',
        'settings_category_connections',
        'settings_category_feedback',
        'settings_category_about',
        'settings_sign_out_tile',
      ];
      final scrollable = find.byType(Scrollable).last;
      final tops = <String, double>{};
      var scrollOffset = 0.0;
      for (final keyName in order) {
        final finder = find.byKey(Key(keyName));
        await tester.scrollUntilVisible(finder, 200, scrollable: scrollable);
        await tester.pumpAndSettle();
        final state = tester.state<ScrollableState>(scrollable);
        scrollOffset = state.position.pixels;
        tops[keyName] = tester.getTopLeft(finder).dy + scrollOffset;
      }
      for (var i = 1; i < order.length; i++) {
        expect(
          tops[order[i - 1]],
          lessThan(tops[order[i]]!),
          reason: '${order[i - 1]} は ${order[i]} より上',
        );
      }
      // ダウンロードには保存件数の要約が出る
      expect(find.textContaining('曲・'), findsOneWidget);
      // 更新履歴・バージョン行の重複入口はトップに無い
      expect(find.byKey(const Key('settings_changelog_tile')), findsNothing);
      expect(find.byKey(const Key('settings_version_line')), findsNothing);
      // ログアウトは最下部に1つだけ
      expect(find.byKey(const Key('settings_sign_out_tile')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('未ログインでは設定トップにログアウトが出ず、カードは案内文の要約になる', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    expect(find.textContaining('ログインすると'), findsOneWidget);
    // ログイン操作は設定トップには出ない（アカウント画面側）
    expect(find.text('Google でログイン'), findsNothing);
    expect(find.text('Cookie を貼り付け'), findsNothing);

    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_category_about')),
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
    // アカウント画面にダウンロード・更新履歴・ログアウトの入口は無い
    expect(find.byKey(const Key('settings_category_downloads')), findsNothing);
    expect(find.byKey(const Key('settings_changelog_tile')), findsNothing);
    expect(find.byKey(const Key('settings_sign_out_tile')), findsNothing);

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
    // U3: 戻るは塗りあり、閉じるは塗りなしで重みを変える
    expect(
      tester
          .widget<SheetCircleButton>(
            find.ancestor(of: back, matching: find.byType(SheetCircleButton)),
          )
          .filled,
      isTrue,
    );
    expect(
      tester
          .widget<SheetCircleButton>(
            find.ancestor(of: close, matching: find.byType(SheetCircleButton)),
          )
          .filled,
      isFalse,
    );
    // タップ領域は 44、見た目の円（34）の端が左右端から 12
    expect(backRect.width, closeTo(kMinTapTarget, 0.5));
    expect(closeRect.width, closeTo(kMinTapTarget, 0.5));
    expect(backRect.left - pageRect.left, closeTo(_headerVisualInset, 0.5));
    expect(pageRect.right - closeRect.right, closeTo(_headerVisualInset, 0.5));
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

  testWidgets('ダウンロードが設定トップから開け、更新履歴はフィードバック内にある', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    final scrollable = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_category_downloads')),
      200,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_category_downloads')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_downloads_page')), findsOneWidget);
    // 端末内キャッシュも同じページに統合されている
    expect(find.byKey(const Key('settings_clear_cache_btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('sheet_page_back_btn')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings_category_feedback')),
      200,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_category_feedback')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_feedback_page')), findsOneWidget);
    expect(
      find.byKey(const Key('settings_copy_device_log_tile')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('settings_feedback_report_tile')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('settings_changelog_tile')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('選択項目はタップで選択ページへ進み、チェックマークで選べて現在値表示が更新される', (tester) async {
    await tester.pumpWidget(_app(authStore: _MemoryAuthCredentialStore()));
    await _openSheet(tester);

    await tester.tap(find.byKey(const Key('settings_category_lyrics')));
    await tester.pumpAndSettle();
    // 入口行の右に現在値（日本語）が出る。横並びチップは無い
    expect(find.byType(ChoiceChip), findsNothing);
    final tile = find.byKey(const Key('settings_lyrics_target_lang_tile'));
    expect(
      find.descendant(of: tile, matching: find.text('日本語')),
      findsOneWidget,
    );

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings_lyrics_target_lang_tile_page')),
      findsOneWidget,
    );
    // 現在値の候補にだけチェックマークが付く
    expect(
      find.descendant(
        of: find.byKey(const Key('settings_lyrics_target_lang_ja')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('settings_lyrics_target_lang_en')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('settings_lyrics_target_lang_en')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('settings_lyrics_target_lang_en')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: tile, matching: find.text('English')),
      findsOneWidget,
    );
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
    expect(leadingRect.left, closeTo(_headerVisualInset, 0.5));
    expect(800 - trailingRect.right, closeTo(_headerVisualInset, 0.5));
    expect(titleRect.center.dx, closeTo(400, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '連携ページで Android 利用可能時に Discord トグルが既定オフで永続化され、非利用可能時は非表示 (A1/A3)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discordPresenceAvailableProvider.overrideWithValue(false),
          ],
          child: const MaterialApp(
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('ja'),
            home: Scaffold(body: ConnectionsSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings_discord_presence_switch')),
        findsNothing,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [discordPresenceAvailableProvider.overrideWithValue(true)],
          child: const MaterialApp(
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('ja'),
            home: Scaffold(body: ConnectionsSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggleTile = find.byKey(
        const Key('settings_discord_presence_switch'),
      );
      expect(toggleTile, findsOneWidget);
      expect(
        tester.getSize(toggleTile).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(find.textContaining('Discord アプリがインストールされ'), findsOneWidget);

      await tester.tap(toggleTile);
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(DiscordPresenceSettingNotifier.prefKey), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('連携ページの Discord トグルが狭幅 360pt・RTL・文字倍率 1.3・横画面で崩れない (R1)', (
    tester,
  ) async {
    for (final spec in <(Size, Locale, double)>[
      (const Size(360, 640), const Locale('ja'), 1.3),
      (const Size(360, 640), const Locale('ar'), 1.3),
      (const Size(915, 412), const Locale('en'), 1.0),
    ]) {
      final (size, locale, scale) = spec;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [discordPresenceAvailableProvider.overrideWithValue(true)],
          child: MaterialApp(
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: locale,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const Scaffold(body: ConnectionsSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings_discord_presence_switch')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    '連携ページで iOS 利用可能時に Discord トグルとペアリング／解除導線が表示され、既定オフで永続化される (A1/A2/A7)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = InMemoryIosDiscordCredentialStore(
        const IosDiscordPairingCredentials(
          pcHostId: '11111111-1111-4111-8111-111111111111',
          pairId: '22222222-2222-4222-8222-222222222222',
          phoneToken: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          e2eeKeyBase64: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discordPresenceAvailableProvider.overrideWithValue(false),
            iosDiscordAvailableProvider.overrideWithValue(true),
            iosDiscordCredentialStoreProvider.overrideWithValue(store),
          ],
          child: const MaterialApp(
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('ja'),
            home: Scaffold(body: ConnectionsSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggleTile = find.byKey(
        const Key('settings_ios_discord_presence_switch'),
      );
      final pairTile = find.byKey(const Key('settings_ios_discord_pair_tile'));
      expect(toggleTile, findsOneWidget);
      expect(pairTile, findsOneWidget);
      expect(
        tester.getSize(toggleTile).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(
        tester.getSize(pairTile).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );
      expect(find.textContaining('PC 版 Kotone を経由して'), findsOneWidget);

      await tester.tap(toggleTile);
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(IosDiscordSettingNotifier.prefKey), isTrue);

      // Tapping paired tile opens destructive confirmation dialog before unpairing.
      await tester.tap(pairTile);
      await tester.pumpAndSettle();
      final confirmBtn = find.byKey(
        const Key('ios_discord_unpair_confirm_btn'),
      );
      expect(confirmBtn, findsOneWidget);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();
      expect(await store.load(), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('連携ページの iOS Discord セクションが狭幅 360pt・RTL・文字倍率 1.3・横画面で崩れない (R1)', (
    tester,
  ) async {
    for (final spec in <(Size, Locale, double)>[
      (const Size(360, 640), const Locale('ja'), 1.3),
      (const Size(360, 640), const Locale('ar'), 1.3),
      (const Size(915, 412), const Locale('en'), 1.0),
    ]) {
      final (size, locale, scale) = spec;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discordPresenceAvailableProvider.overrideWithValue(false),
            iosDiscordAvailableProvider.overrideWithValue(true),
            iosDiscordCredentialStoreProvider.overrideWithValue(
              InMemoryIosDiscordCredentialStore(),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: locale,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const Scaffold(body: ConnectionsSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings_ios_discord_presence_switch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings_ios_discord_pair_tile')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });
}

/// ヘッダーの両端ボタンの置き位置。見た目の円（34）の端を 12 に置くため、
/// タップ領域（44）の端は 12 − 5 = 7。
const double _headerVisualInset =
    12 - (kMinTapTarget - SheetCircleButton.visualSize) / 2;
