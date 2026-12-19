import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/floating_glass_nav_bar.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/screens/ytm_webview_login_screen.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/widgets/update_check_host.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/home_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _StubHomeShelvesNotifier extends YtmHomeShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StubExploreShelvesNotifier extends YtmExploreShelvesNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StubAccountLibraryNotifier extends YtmAccountLibraryNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

class _StaticPlayerController extends PlayerController {
  @override
  PlayerQueueState build() {
    return const PlayerQueueState(
      queue: [
        YtmTrack(
          videoId: 'v_overflow',
          title: 'A Very Long English Track Title For Overflow Checking',
          artist: 'Overflow Test Artist With A Long Name',
          durationSeconds: 180,
        ),
      ],
      currentIndex: 0,
      durationMs: 180000,
    );
  }
}

Widget _localizedApp({
  required Widget home,
  Locale? locale,
  List<dynamic> overrides = const [],
}) {
  return ProviderScope(
    overrides: [...overrides],
    child: Consumer(
      builder: (context, ref, _) {
        final appLocale = locale ?? ref.watch(appLocaleProvider).locale;
        return MaterialApp(
          locale: appLocale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: kAppLocalizationsDelegates,
          theme: buildYtmLightTheme(accent: AppAccentColorOption.rose),
          darkTheme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
          themeMode: ThemeMode.dark,
          home: home,
        );
      },
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ARB キー整合性', () {
    test('app_ja.arb と app_en.arb のメッセージキー集合が完全一致し空文字がない', () {
      final jaMap = jsonDecode(
        File('lib/l10n/app_ja.arb').readAsStringSync(),
      ) as Map<String, dynamic>;
      final enMap = jsonDecode(
        File('lib/l10n/app_en.arb').readAsStringSync(),
      ) as Map<String, dynamic>;

      final jaKeys = jaMap.keys.where((k) => !k.startsWith('@')).toSet();
      final enKeys = enMap.keys.where((k) => !k.startsWith('@')).toSet();

      expect(enKeys, equals(jaKeys));
      for (final key in jaKeys) {
        expect(
          (jaMap[key] as String).trim(),
          isNotEmpty,
          reason: 'ja key $key is empty',
        );
        expect(
          (enMap[key] as String).trim(),
          isNotEmpty,
          reason: 'en key $key is empty',
        );
      }
    });

    test('プレースホルダと複数形がテンプレートメタデータと日英で整合する', () {
      final jaMap = jsonDecode(
        File('lib/l10n/app_ja.arb').readAsStringSync(),
      ) as Map<String, dynamic>;
      final enMap = jsonDecode(
        File('lib/l10n/app_en.arb').readAsStringSync(),
      ) as Map<String, dynamic>;

      // ICU メッセージからプレースホルダ名と複数形カテゴリを取り出す。
      // 複数形は `{name, plural, one{...} other{...}}` の形で、
      // 内側の `{name}` は同じプレースホルダの再掲として扱う。
      ({Set<String> names, Map<String, Set<String>> plurals}) parseIcu(
        String message,
      ) {
        final names = <String>{};
        final plurals = <String, Set<String>>{};
        var i = 0;
        while (i < message.length) {
          if (message[i] != '{') {
            i++;
            continue;
          }
          final header = RegExp(r'^\{([A-Za-z][A-Za-z0-9_]*)(,\s*plural,)?')
              .firstMatch(message.substring(i));
          if (header == null) {
            i++;
            continue;
          }
          final name = header.group(1)!;
          names.add(name);
          if (header.group(2) == null) {
            i += header.end;
            continue;
          }
          // 複数形ブロック全体を読み、カテゴリ名を集める。
          var depth = 1;
          var j = i + header.end;
          final categories = <String>{};
          while (j < message.length && depth > 0) {
            final rest = message.substring(j);
            final category = RegExp(r'^(zero|one|two|few|many|other)\{')
                .firstMatch(rest);
            if (depth == 1 && category != null) {
              categories.add(category.group(1)!);
              j += category.end;
              depth++;
              continue;
            }
            if (message[j] == '{') {
              depth++;
              final inner = RegExp(r'^\{([A-Za-z][A-Za-z0-9_]*)\}')
                  .firstMatch(rest);
              if (inner != null) names.add(inner.group(1)!);
            }
            if (message[j] == '}') depth--;
            j++;
          }
          plurals[name] = categories;
          i = j;
        }
        return (names: names, plurals: plurals);
      }

      for (final key in jaMap.keys.where((k) => !k.startsWith('@'))) {
        final ja = parseIcu(jaMap[key] as String);
        final en = parseIcu(enMap[key] as String);
        expect(en.names, equals(ja.names), reason: '$key のプレースホルダが日英で一致しない');

        final meta = jaMap['@$key'] as Map<String, dynamic>?;
        if (ja.names.isNotEmpty) {
          expect(meta, isNotNull, reason: '$key に @メタデータが無い');
          final placeholders =
              (meta!['placeholders'] as Map<String, dynamic>?) ?? const {};
          expect(
            placeholders.keys.toSet(),
            equals(ja.names),
            reason: '$key のメタデータのプレースホルダが本文と一致しない',
          );
          for (final entry in placeholders.entries) {
            final type =
                (entry.value as Map<String, dynamic>)['type'] as String?;
            expect(
              type,
              isIn(['String', 'int', 'double', 'num', 'DateTime']),
              reason: '$key.${entry.key} の型が不正: $type',
            );
          }
        }

        // 複数形カテゴリ: 日本語は other、英語は one/other が必須。
        for (final entry in ja.plurals.entries) {
          expect(
            entry.value,
            contains('other'),
            reason: '$key.${entry.key} の日本語複数形に other が無い',
          );
          expect(
            en.plurals[entry.key],
            containsAll(['one', 'other']),
            reason: '$key.${entry.key} の英語複数形に one/other が無い',
          );
        }
        for (final name in en.plurals.keys) {
          expect(
            ja.plurals.keys,
            contains(name),
            reason: '$key.$name が英語だけ複数形になっている',
          );
        }
      }
    });
  });

  group('AppLocaleNotifier', () {
    test('既定値は system で、設定変更・永続化・再読込・不正値フォールバックが動作する', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(appLocaleProvider), AppLocaleOption.system);
      expect(
        AppLocaleOption.system.effectiveLanguageCode(const Locale('ja', 'JP')),
        'ja',
      );
      expect(
        AppLocaleOption.en.effectiveLanguageCode(const Locale('ja', 'JP')),
        'en',
      );

      await container
          .read(appLocaleProvider.notifier)
          .setLocaleOption(AppLocaleOption.en);
      expect(container.read(appLocaleProvider), AppLocaleOption.en);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppLocaleNotifier.prefKey), 'en');

      // 不正値を保存して reloadFromPrefs すると system にフォールバックする
      await prefs.setString(AppLocaleNotifier.prefKey, 'unknown_lang');
      await container.read(appLocaleProvider.notifier).reloadFromPrefs();
      expect(container.read(appLocaleProvider), AppLocaleOption.system);
    });
  });

  group('言語切替 UI と狭幅英語オーバーフロー回帰', () {
    testWidgets('一般設定から再起動なしで日本語と英語を即時切替できる', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
      tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);

      await tester.pumpWidget(
        _localizedApp(home: const Scaffold(body: GeneralSettingsPage())),
      );
      await tester.pumpAndSettle();

      expect(find.text('一般'), findsOneWidget);
      expect(find.text('表示言語'), findsOneWidget);
      expect(find.text('設定をエクスポート'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_en')));
      await tester.pumpAndSettle();

      // 選択ページ自体も英語表示に追従する
      expect(find.text('Language'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppLocaleNotifier.prefKey), 'en');

      await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
      await tester.pumpAndSettle();
      expect(find.text('General'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('Export settings'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_app_locale_tile')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_app_locale_ja')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet_page_back_btn')).last);
      await tester.pumpAndSettle();
      expect(find.text('一般'), findsOneWidget);
    });

    testWidgets('狭幅（360×800）英語ロケールで設定各画面・ナビ・主要画面がオーバーフローしない', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pages = <({String name, Widget widget})>[
        (name: 'AccountPage', widget: const Scaffold(body: AccountPage())),
        (
          name: 'SettingsTopPage',
          widget: const Scaffold(body: SettingsTopPage()),
        ),
        (
          name: 'AudioSettingsPage',
          widget: const Scaffold(body: AudioSettingsPage()),
        ),
        (
          name: 'LyricsSettingsPage',
          widget: const Scaffold(body: LyricsSettingsPage()),
        ),
        (
          name: 'DisplaySettingsPage',
          widget: const Scaffold(body: DisplaySettingsPage()),
        ),
        (
          name: 'GeneralSettingsPage',
          widget: const Scaffold(body: GeneralSettingsPage()),
        ),
        (
          name: 'DownloadsSettingsPage',
          widget: const Scaffold(body: DownloadsSettingsPage()),
        ),
        (
          name: 'ConnectionsSettingsPage',
          widget: const Scaffold(body: ConnectionsSettingsPage()),
        ),
        (
          name: 'FeedbackSettingsPage',
          widget: const Scaffold(body: FeedbackSettingsPage()),
        ),
        (
          name: 'AboutSettingsPage',
          widget: const Scaffold(body: AboutSettingsPage()),
        ),
        (
          name: 'FloatingGlassNavBar',
          widget: Scaffold(
            body: Center(
              child: FloatingGlassNavBar(
                selectedIndex: 0,
                lowPowerMode: true,
                onSelectTab: (_) {},
                onExpand: () {},
              ),
            ),
          ),
        ),
        (name: 'HomeScreen', widget: const HomeScreen()),
        (name: 'SearchScreen', widget: const SearchScreen()),
        (name: 'LibraryScreen', widget: const LibraryScreen()),
        (
          name: 'FullScreenPlayerScreen',
          widget: const FullScreenPlayerScreen(overlayProgress: 1.0),
        ),
        (
          name: 'YtmCollectionScreen',
          widget: const YtmCollectionScreen(
            args: YtmCollectionRouteArgs(
              title: 'A Very Long English Playlist Title For Overflow',
              browseId: '',
              subtitle: 'Overflow Test Artist',
            ),
          ),
        ),
        (
          name: 'YtmManualCookieLoginBody',
          widget: const YtmManualCookieLoginBody(),
        ),
      ];

      for (final page in pages) {
        await tester.pumpWidget(
          _localizedApp(
            locale: const Locale('en'),
            overrides: [
              ytmHomeShelvesProvider.overrideWith(_StubHomeShelvesNotifier.new),
              ytmExploreShelvesProvider.overrideWith(
                _StubExploreShelvesNotifier.new,
              ),
              ytmAccountLibraryProvider.overrideWith(
                _StubAccountLibraryNotifier.new,
              ),
              audioBackendProvider.overrideWithValue(MockAudioBackend()),
              playerControllerProvider.overrideWith(
                _StaticPlayerController.new,
              ),
            ],
            home: page.widget,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception in ${page.name} under English locale',
        );
      }
    });
  });

  group('UpdateCheckHost ロケール連動', () {
    setUp(() {
      UpdateCheckHost.resetCheckedForTest();
      UpdateCheckHost.enableCheckForTest();
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() => UpdateCheckHost.enableCheckForTest(enabled: false));

    testWidgets('OS が日本語でもアプリ内言語を英語にすると更新報告・リリースノートが英語になる', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      SharedPreferences.setMockInitialValues({
        lastSeenBuildKey: 37,
        AppLocaleNotifier.prefKey: 'en',
      });

      const feed = ChangelogFeed(
        format: 2,
        versions: [
          ChangelogVersionEntry(
            version: '0.2.1',
            buildNumber: 38,
            notes: BilingualReleaseNotes(
              ja: LocalizedReleaseNotes(newItems: ['日本語の新機能']),
              en: LocalizedReleaseNotes(newItems: ['English new feature']),
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            packageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'Kotone',
                packageName: 'io.github.hisame1119.ytm_lyrics',
                version: '0.2.1',
                buildNumber: '38',
                buildSignature: '',
              ),
            ),
            updateCheckerProvider.overrideWith(
              (ref) => UpdateChecker(
                dio: Dio(),
                fetcher: (_, _) async => const LatestVersion(
                  version: '0.2.2',
                  buildNumber: 39,
                  commitTitle: 'feat: next',
                ),
                changelogFetcher: () async => feed,
              ),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              final locale = ref.watch(appLocaleProvider).locale;
              return MaterialApp(
                locale: locale,
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: kAppLocalizationsDelegates,
                navigatorKey: ref.watch(rootNavigatorKeyProvider),
                home: const UpdateCheckHost(
                  child: Scaffold(body: Text('home')),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App updated'), findsOneWidget);
      expect(find.text('English new feature'), findsOneWidget);
      expect(find.text('日本語の新機能'), findsNothing);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    });

    testWidgets('OS が英語でもアプリ内言語を日本語にすると更新報告・リリースノートが日本語になる', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      SharedPreferences.setMockInitialValues({
        lastSeenBuildKey: 37,
        AppLocaleNotifier.prefKey: 'ja',
      });

      const feed = ChangelogFeed(
        format: 2,
        versions: [
          ChangelogVersionEntry(
            version: '0.2.1',
            buildNumber: 38,
            notes: BilingualReleaseNotes(
              ja: LocalizedReleaseNotes(newItems: ['日本語の新機能']),
              en: LocalizedReleaseNotes(newItems: ['English new feature']),
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            packageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'Kotone',
                packageName: 'io.github.hisame1119.ytm_lyrics',
                version: '0.2.1',
                buildNumber: '38',
                buildSignature: '',
              ),
            ),
            updateCheckerProvider.overrideWith(
              (ref) => UpdateChecker(
                dio: Dio(),
                fetcher: (_, _) async => null,
                changelogFetcher: () async => feed,
              ),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              final locale = ref.watch(appLocaleProvider).locale;
              return MaterialApp(
                locale: locale,
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: kAppLocalizationsDelegates,
                navigatorKey: ref.watch(rootNavigatorKeyProvider),
                home: const UpdateCheckHost(
                  child: Scaffold(body: Text('home')),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('アップデートしました'), findsOneWidget);
      expect(find.text('日本語の新機能'), findsOneWidget);
      expect(find.text('English new feature'), findsNothing);
    });
  });
}
