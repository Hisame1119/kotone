import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/widgets/update_check_host.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/widgets/version_line.dart';

const _latest39 = LatestVersion(
  version: '0.1.39',
  buildNumber: 39,
  commitTitle: 'feat: something',
);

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

Widget _harness({
  required LatestVersionFetcher fetcher,
  ChangelogFetcher? changelogFetcher,
  bool attachNavigator = true,
  UpdateChannelStore? channelStore,
  Widget homeChild = const Text('home'),
}) {
  return ProviderScope(
    overrides: [
      packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'Kotone',
          packageName: 'io.github.hisame1119.ytm_lyrics',
          version: '0.1.38',
          buildNumber: '38',
          buildSignature: '',
        ),
      ),
      updateCheckerProvider.overrideWith(
        (ref) => UpdateChecker(
          dio: Dio(),
          fetcher: fetcher,
          changelogFetcher: changelogFetcher ?? () async => null,
          channelStore: channelStore,
        ),
      ),
    ],
    child: Consumer(
      builder: (context, ref, _) {
        return MaterialApp(
          // attachNavigator=false でナビゲータ未準備（キー未接続）を再現する
          navigatorKey: attachNavigator
              ? ref.watch(rootNavigatorKeyProvider)
              : null,
          home: UpdateCheckHost(child: Scaffold(body: homeChild)),
        );
      },
    ),
  );
}

void main() {
  setUp(() {
    UpdateCheckHost.resetCheckedForTest();
    UpdateCheckHost.enableCheckForTest();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() => UpdateCheckHost.enableCheckForTest(enabled: false));

  testWidgets('開発ビルド（確認無効）では確認もポップアップもしない', (tester) async {
    UpdateCheckHost.enableCheckForTest(enabled: false);
    var fetched = false;
    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) async {
          fetched = true;
          return _latest39;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(fetched, isFalse);
    expect(find.text('新しいバージョンがあります'), findsNothing);
  });

  testWidgets('表示先が未準備なら更新報告を記録せず次回へ持ち越す', (tester) async {
    SharedPreferences.setMockInitialValues({lastSeenBuildKey: 37});
    await tester.pumpWidget(
      _harness(fetcher: (_, _) async => null, attachNavigator: false),
    );
    await tester.pumpAndSettle();
    expect(find.text('アップデートしました'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(lastSeenBuildKey), 37);
  });

  testWidgets('新しいビルドがあるとポップアップが出る', (tester) async {
    await tester.pumpWidget(_harness(fetcher: (_, _) async => _latest39));
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsOneWidget);
    expect(find.textContaining('0.1.39 (beta)'), findsOneWidget);
    // 通常の受け取り方では -nightly を付けない。
    expect(find.textContaining('nightly'), findsNothing);
    expect(find.text('このバージョンでは二度と表示しない'), findsOneWidget);
    expect(find.text('あとで'), findsOneWidget);
    expect(find.text('ダウンロード'), findsOneWidget);
  });

  testWidgets('早期版の更新通知は 0.2.2-nightly (beta) と差別化される', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
    tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    SharedPreferences.setMockInitialValues({
      updateChannelKey: UpdateChannel.early.name,
    });
    const latest = LatestVersion(
      version: '0.2.2',
      buildNumber: 170,
      commitTitle: 'feat: early 0.2.2',
      releaseNotes: EarlyReleaseNotes(
        version: '0.2.2',
        notes: BilingualReleaseNotes(
          ja: LocalizedReleaseNotes(newItems: ['早期版の新機能']),
          en: LocalizedReleaseNotes(newItems: ['Early feature']),
        ),
      ),
    );
    const feed = ChangelogFeed(
      format: 2,
      versions: [
        ChangelogVersionEntry(
          version: '0.2.1',
          buildNumber: 163,
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(fixedItems: ['安定版の修正']),
            en: LocalizedReleaseNotes(fixedItems: ['Stable fix']),
          ),
        ),
      ],
    );
    final credentialStore = _FakeCredentialStore()
      ..credential = const UpdateCredential(username: 'user', password: 'pass');
    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) async => latest,
        changelogFetcher: () async => feed,
        channelStore: UpdateChannelStore(credentialStore: credentialStore),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('新しいバージョンがあります'), findsOneWidget);
    // 本文は早期版と分かる表記、安定版の素の表記とは混同しない。
    expect(find.text('バージョン 0.2.2-nightly (beta) が公開されています。'), findsOneWidget);
    expect(find.textContaining('バージョン 0.2.2 (beta)'), findsNothing);
    // 早期版リリースノートの見出しも -nightly 付き。
    expect(find.text('バージョン 0.2.2-nightly'), findsOneWidget);
    expect(find.text('早期版の新機能'), findsOneWidget);
    // changelog 由来の安定版見出しは通常表記のまま。
    expect(find.text('バージョン 0.2.1'), findsOneWidget);
    expect(find.text('安定版の修正'), findsOneWidget);
  });

  testWidgets('未チェックで閉じると記録されず、次回も表示される', (tester) async {
    await tester.pumpWidget(_harness(fetcher: (_, _) async => _latest39));
    await tester.pumpAndSettle();
    await tester.tap(find.text('あとで'));
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(dismissedBuildKey), isNull);

    // 次回起動相当: ガードを戻して再マウントする。
    UpdateCheckHost.resetCheckedForTest();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_harness(fetcher: (_, _) async => _latest39));
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsOneWidget);
  });

  testWidgets('チェックして背景タップで閉じると記録される', (tester) async {
    await tester.pumpWidget(_harness(fetcher: (_, _) async => _latest39));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(dismissedBuildKey), 39);
  });

  testWidgets('チェックして戻るボタンで閉じても記録される', (tester) async {
    await tester.pumpWidget(_harness(fetcher: (_, _) async => _latest39));
    await tester.pumpAndSettle();
    await tester.tap(find.text('このバージョンでは二度と表示しない'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(dismissedBuildKey), 39);
  });

  testWidgets('取得失敗では通知ポップアップが出ない', (tester) async {
    await tester.pumpWidget(
      _harness(fetcher: (_, _) async => throw Exception('offline')),
    );
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('最新版でなければポップアップが出ない', (tester) async {
    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) async => const LatestVersion(
          version: '0.1.38',
          buildNumber: 38,
          commitTitle: '',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsNothing);
  });

  testWidgets('更新後の初回起動で報告が出て、通知より先に表示される', (tester) async {
    SharedPreferences.setMockInitialValues({lastSeenBuildKey: 37});
    await tester.pumpWidget(_harness(fetcher: (_, _) async => _latest39));
    await tester.pumpAndSettle();
    expect(find.text('アップデートしました'), findsOneWidget);
    expect(find.text('バージョン 0.1.38 (beta) にアップデートしました。'), findsOneWidget);
    expect(find.text('詳細'), findsOneWidget);
    expect(find.text('新しいバージョンがあります'), findsNothing);

    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsOneWidget);
  });

  testWidgets('更新報告に、前回から今回までの版の更新内容を新しい順に載せる', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
    tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    SharedPreferences.setMockInitialValues({lastSeenBuildKey: 36});
    ChangelogVersionEntry entry(String version, int build, String item) =>
        ChangelogVersionEntry(
          version: version,
          buildNumber: build,
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(newItems: [item]),
            en: LocalizedReleaseNotes(newItems: ['en $item']),
          ),
        );
    final feed = ChangelogFeed(
      format: 2,
      versions: [
        entry('0.1.39', 39, 'まだ入っていない版'),
        entry('0.1.38', 38, '今回の版の変更'),
        entry('0.1.37', 37, '間の版の変更'),
        entry('0.1.36', 36, '前回の版の変更'),
      ],
    );
    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) async => null,
        changelogFetcher: () async => feed,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('アップデートしました'), findsOneWidget);
    expect(find.text('今回の版の変更'), findsOneWidget);
    expect(find.text('間の版の変更'), findsOneWidget);
    expect(find.text('前回の版の変更'), findsNothing);
    expect(find.text('まだ入っていない版'), findsNothing);
    expect(
      tester.getTopLeft(find.text('バージョン 0.1.38')).dy,
      lessThan(tester.getTopLeft(find.text('バージョン 0.1.37')).dy),
    );
    expect(find.text('詳細'), findsOneWidget);
    expect(find.text('更新内容を見る'), findsNothing);
  });

  testWidgets('オフラインでも更新報告だけは表示される', (tester) async {
    SharedPreferences.setMockInitialValues({lastSeenBuildKey: 37});
    await tester.pumpWidget(
      _harness(fetcher: (_, _) async => throw Exception('offline')),
    );
    await tester.pumpAndSettle();
    expect(find.text('アップデートしました'), findsOneWidget);
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンがあります'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('早期版へ更新した直後の更新報告は -nightly 表記になる', (tester) async {
    SharedPreferences.setMockInitialValues({lastSeenBuildKey: 37});
    // 入っているビルド 38 に対し、公開中の安定版は 37（未昇格）。
    const stable37 = LatestVersion(
      version: '0.1.37',
      buildNumber: 37,
      commitTitle: '',
    );
    await tester.pumpWidget(_harness(fetcher: (_, _) async => stable37));
    await tester.pumpAndSettle();
    expect(find.text('アップデートしました'), findsOneWidget);
    expect(
      find.text('バージョン 0.1.38-nightly (beta) にアップデートしました。'),
      findsOneWidget,
    );
    // 安定版ビルド番号の記録も更新される。
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(stableBuildKey), 37);
  });

  testWidgets('安定版へ更新した直後の更新報告は通常表記になる', (tester) async {
    // 古い記録（安定版 37）が残っていても、取得直後の安定版 38 で判定する。
    SharedPreferences.setMockInitialValues({
      lastSeenBuildKey: 37,
      stableBuildKey: 37,
    });
    const stable38 = LatestVersion(
      version: '0.1.38',
      buildNumber: 38,
      commitTitle: '',
    );
    await tester.pumpWidget(_harness(fetcher: (_, _) async => stable38));
    await tester.pumpAndSettle();
    expect(find.text('アップデートしました'), findsOneWidget);
    expect(find.text('バージョン 0.1.38 (beta) にアップデートしました。'), findsOneWidget);
    expect(find.textContaining('nightly'), findsNothing);
  });

  testWidgets('旧記録で一度読んだバージョン行は安定版取得完了で通常表記へ戻る', (tester) async {
    // 記録は安定版 37 のまま、自ビルド 38 へ更新して起動した直後を再現する。
    // 取得完了前にバージョン行を開くと旧記録で -nightly と出るが、
    // 取得完了（安定版 38）後は再起動なしで通常表記へ戻ること。
    SharedPreferences.setMockInitialValues({stableBuildKey: 37});
    final gate = Completer<LatestVersion?>();
    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) => gate.future,
        homeChild: const VersionLine(showBuild: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.1.38-nightly (beta)'), findsOneWidget);

    gate.complete(
      const LatestVersion(version: '0.1.38', buildNumber: 38, commitTitle: ''),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.1.38 (beta)'), findsOneWidget);
    expect(find.textContaining('nightly'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(stableBuildKey), 38);
  });

  testWidgets('旧記録で通常表記だったバージョン行は安定版取得完了で -nightly へ変わる', (tester) async {
    // 逆向き: 記録が安定版 38（自ビルドと同一）で通常表記だったが、
    // 取得した安定版が 37 なら未昇格の早期版として再判定されること。
    SharedPreferences.setMockInitialValues({stableBuildKey: 38});
    final gate = Completer<LatestVersion?>();
    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) => gate.future,
        homeChild: const VersionLine(showBuild: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.1.38 (beta)'), findsOneWidget);
    expect(find.textContaining('nightly'), findsNothing);

    gate.complete(
      const LatestVersion(version: '0.1.37', buildNumber: 37, commitTitle: ''),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kotone バージョン 0.1.38-nightly (beta)'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(stableBuildKey), 37);
  });

  testWidgets('安定版取得失敗時の更新報告は古い記録へ倒さず通常表記になる', (tester) async {
    // 古い記録（安定版 37）が残っていても、取得できなければ
    // 判定不能として通常表記で報告する。
    SharedPreferences.setMockInitialValues({
      lastSeenBuildKey: 37,
      stableBuildKey: 37,
    });
    await tester.pumpWidget(
      _harness(fetcher: (_, _) async => throw Exception('offline')),
    );
    await tester.pumpAndSettle();
    expect(find.text('アップデートしました'), findsOneWidget);
    expect(find.text('バージョン 0.1.38 (beta) にアップデートしました。'), findsOneWidget);
    expect(find.textContaining('nightly'), findsNothing);
  });

  testWidgets('初回インストールでは更新報告が出ない', (tester) async {
    await tester.pumpWidget(_harness(fetcher: (_, _) async => null));
    await tester.pumpAndSettle();
    expect(find.text('アップデートしました'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(lastSeenBuildKey), 38);
  });

  testWidgets('changelog.json の複数版を日本語で新しい順に表示し、空カテゴリを出さない', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('ja', 'JP');
    tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    const latest = LatestVersion(
      version: '0.2.0',
      buildNumber: 112,
      commitTitle: 'fallback commit title',
    );
    const feed = ChangelogFeed(
      format: 2,
      versions: [
        ChangelogVersionEntry(
          version: '0.2.0',
          buildNumber: 112,
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(
              newItems: ['アーティスト画面にヘッダー画像'],
              fixedItems: ['`-0:00` で止まる不具合を修正'],
            ),
            en: LocalizedReleaseNotes(
              newItems: ['Header image on artist pages'],
              fixedItems: ['Fixed `-0:00` stall'],
            ),
          ),
        ),
        ChangelogVersionEntry(
          version: '0.1.48',
          buildNumber: 48,
          legacySummary: true,
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(improvedItems: ['0.1.48 までの改善']),
            en: LocalizedReleaseNotes(improvedItems: ['Summary improvements']),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) async => latest,
        changelogFetcher: () async => feed,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('バージョン 0.2.0'), findsOneWidget);
    expect(find.text('新機能'), findsOneWidget);
    expect(find.text('修正'), findsOneWidget);
    expect(find.text('アーティスト画面にヘッダー画像'), findsOneWidget);
    expect(find.textContaining('-0:00'), findsOneWidget);
    expect(find.text('バージョン 0.1.48（0.1.48 までの変更のまとめ）'), findsOneWidget);
    expect(find.text('0.1.48 までの改善'), findsOneWidget);
    // changelog が表示されているときは commitTitle へフォールバックしない
    expect(find.text('fallback commit title'), findsNothing);
  });

  testWidgets('changelog 取得失敗時は commitTitle を表示する', (tester) async {
    await tester.pumpWidget(
      _harness(
        fetcher: (_, _) async => _latest39,
        changelogFetcher: () async => throw Exception('network error'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('新しいバージョンがあります'), findsOneWidget);
    expect(find.text('feat: something'), findsOneWidget);
  });
}
