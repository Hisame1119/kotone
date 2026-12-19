import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';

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

void main() {
  group('LatestVersion.tryParse', () {
    test('正常な JSON を読める', () {
      final latest = LatestVersion.tryParse({
        'version': '0.1.39',
        'buildNumber': 39,
        'commitTitle': 'feat: something',
        'updatedAt': '2026-12-11T04:25:06Z',
      });
      expect(latest?.version, '0.1.39');
      expect(latest?.buildNumber, 39);
      expect(latest?.commitTitle, 'feat: something');
    });

    test('commitTitle がなくても読める', () {
      final latest = LatestVersion.tryParse({
        'version': '0.1.39',
        'buildNumber': 39,
      });
      expect(latest?.commitTitle, '');
    });

    test('不正な JSON は null', () {
      expect(LatestVersion.tryParse(null), isNull);
      expect(LatestVersion.tryParse('0.1.39'), isNull);
      expect(LatestVersion.tryParse({'buildNumber': 39}), isNull);
      expect(LatestVersion.tryParse({'version': '0.1.39'}), isNull);
      expect(
        LatestVersion.tryParse({'version': '0.1.39', 'buildNumber': '39'}),
        isNull,
      );
      expect(
        LatestVersion.tryParse({'version': '', 'buildNumber': 39}),
        isNull,
      );
      expect(
        LatestVersion.tryParse({'version': '0.1.39', 'buildNumber': 0}),
        isNull,
      );
    });
  });

  group('shouldNotifyUpdate', () {
    test('新しいビルドで通知する', () {
      expect(
        shouldNotifyUpdate(
          currentBuildNumber: 38,
          latestBuildNumber: 39,
          dismissedBuildNumber: null,
        ),
        isTrue,
      );
    });

    test('同じ・古いビルドでは通知しない', () {
      expect(
        shouldNotifyUpdate(
          currentBuildNumber: 39,
          latestBuildNumber: 39,
          dismissedBuildNumber: null,
        ),
        isFalse,
      );
      expect(
        shouldNotifyUpdate(
          currentBuildNumber: 40,
          latestBuildNumber: 39,
          dismissedBuildNumber: null,
        ),
        isFalse,
      );
    });

    test('閉じたビルドでは再通知せず、さらに新しいビルドで通知する', () {
      expect(
        shouldNotifyUpdate(
          currentBuildNumber: 38,
          latestBuildNumber: 39,
          dismissedBuildNumber: 39,
        ),
        isFalse,
      );
      expect(
        shouldNotifyUpdate(
          currentBuildNumber: 38,
          latestBuildNumber: 40,
          dismissedBuildNumber: 39,
        ),
        isTrue,
      );
    });
  });

  group('UpdateChecker', () {
    UpdateChecker checkerReturning(LatestVersion? latest) {
      return UpdateChecker(dio: Dio(), fetcher: (_, _) async => latest);
    }

    const latest39 = LatestVersion(
      version: '0.1.39',
      buildNumber: 39,
      commitTitle: 'feat: something',
    );

    test('新しいビルドがあれば返す', () async {
      SharedPreferences.setMockInitialValues({});
      final result = await checkerReturning(latest39)
          .check(currentBuildNumber: 38);
      expect(result?.buildNumber, 39);
    });

    test('取得失敗（null）では返さない', () async {
      SharedPreferences.setMockInitialValues({});
      final result = await checkerReturning(null).check(currentBuildNumber: 38);
      expect(result, isNull);
    });

    test('取得が例外を投げても null を返す', () async {
      SharedPreferences.setMockInitialValues({});
      final checker = UpdateChecker(
        dio: Dio(),
        fetcher: (_, _) async => throw Exception('offline'),
      );
      final result = await checker.check(currentBuildNumber: 38);
      expect(result, isNull);
    });

    test('閉じたことを記録すると同じビルドでは返さない', () async {
      SharedPreferences.setMockInitialValues({});
      final checker = checkerReturning(latest39);
      await checker.recordDismissed(39);
      final result = await checker.check(currentBuildNumber: 38);
      expect(result, isNull);
    });

    test('通常の確認成功で安定版ビルド番号の記録を更新する', () async {
      SharedPreferences.setMockInitialValues({stableBuildKey: 37});
      await checkerReturning(latest39).check(currentBuildNumber: 38);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(stableBuildKey), 39);
    });

    test('早期版の確認では安定版ビルド番号の記録を書かない', () async {
      // 早期版の最新ビルドを安定版記録へ書くと、未昇格ビルドを
      // 安定版と誤判定するため、記録は既存値のままにする。
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
        stableBuildKey: 37,
      });
      final credentialStore = _FakeCredentialStore()
        ..credential = const UpdateCredential(
          username: 'user',
          password: 'pass',
        );
      final checker = UpdateChecker(
        dio: Dio(),
        fetcher: (_, _) async => latest39,
        channelStore: UpdateChannelStore(credentialStore: credentialStore),
      );
      final result = await checker.check(currentBuildNumber: 38);
      expect(result?.channel, UpdateChannel.early);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(stableBuildKey), 37);
    });

    test('安定版記録が0以下なら破損として null に倒して削除する', () async {
      SharedPreferences.setMockInitialValues({stableBuildKey: 0});
      final checker = checkerReturning(null);
      expect(await checker.loadCachedStableBuildNumber(), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(stableBuildKey), isNull);

      SharedPreferences.setMockInitialValues({stableBuildKey: -1});
      expect(await checker.loadCachedStableBuildNumber(), isNull);
      expect(prefs.getInt(stableBuildKey), isNull);
    });

    test('記録の型が壊れていたら削除して通常判定に戻る', () async {
      SharedPreferences.setMockInitialValues({dismissedBuildKey: 'broken'});
      final result = await checkerReturning(latest39)
          .check(currentBuildNumber: 38);
      expect(result?.buildNumber, 39);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(dismissedBuildKey), isNull);
    });
  });

  group('consumeUpdateReport', () {
    UpdateChecker checker() =>
        UpdateChecker(dio: Dio(), fetcher: (_, _) async => null);

    test('初回インストールでは出さず、現在ビルドを記録する', () async {
      SharedPreferences.setMockInitialValues({});
      final result = await checker().consumeUpdateReport(
        currentBuildNumber: 39,
      );
      expect(result, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(lastSeenBuildKey), 39);
    });

    test('更新後の初回だけ true で、次回は false', () async {
      SharedPreferences.setMockInitialValues({lastSeenBuildKey: 38});
      expect(
        await checker().consumeUpdateReport(currentBuildNumber: 39),
        isTrue,
      );
      expect(
        await checker().consumeUpdateReport(currentBuildNumber: 39),
        isFalse,
      );
    });

    test('ダウングレードでは出さず、現在値へ同期する', () async {
      SharedPreferences.setMockInitialValues({lastSeenBuildKey: 40});
      expect(
        await checker().consumeUpdateReport(currentBuildNumber: 39),
        isFalse,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(lastSeenBuildKey), 39);
    });

    test('記録の型が壊れていたら初回扱いで現在値を記録する', () async {
      SharedPreferences.setMockInitialValues({lastSeenBuildKey: 'broken'});
      expect(
        await checker().consumeUpdateReport(currentBuildNumber: 39),
        isFalse,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(lastSeenBuildKey), 39);
    });
  });

  group('ChangelogFeed.tryParse & EarlyReleaseNotes.tryParse', () {
    test('正常な changelog.json を読める', () {
      final feed = ChangelogFeed.tryParse({
        'format': 2,
        'versions': [
          {
            'version': '0.2.0',
            'buildNumber': 112,
            'builds': [107, 112],
            'notes': {
              'ja': {
                'new': ['アーティスト画面にヘッダー画像'],
                'improved': ['ダウンロードを1曲ずつに変更'],
                'fixed': ['`-0:00` で止まる不具合を修正'],
              },
              'en': {
                'new': ['Header image on artist pages'],
                'improved': ['Sequential downloads'],
                'fixed': ['Fixed `-0:00` stall'],
              },
            },
          },
          {
            'version': '0.1.48',
            'buildNumber': 48,
            'legacySummary': true,
            'notes': {
              'ja': {
                'new': ['初期機能まとめ'],
                'improved': <String>[],
                'fixed': <String>[],
              },
              'en': {
                'new': ['Initial summary'],
                'improved': <String>[],
                'fixed': <String>[],
              },
            },
          },
        ],
      });

      expect(feed, isNotNull);
      expect(feed!.format, 2);
      expect(feed.versions, hasLength(2));
      expect(feed.versions[0].version, '0.2.0');
      expect(feed.versions[0].buildNumber, 112);
      expect(feed.versions[0].legacySummary, isFalse);
      expect(feed.versions[0].notes.ja?.newItems, ['アーティスト画面にヘッダー画像']);
      expect(feed.versions[0].notes.en?.fixedItems, ['Fixed `-0:00` stall']);
      expect(feed.versions[1].legacySummary, isTrue);
    });

    test('項目欠け・リスト内の不正型・空の versions を安全に扱う', () {
      final empty = ChangelogFeed.tryParse({'format': 2, 'versions': []});
      expect(empty, isNotNull);
      expect(empty!.versions, isEmpty);

      final partial = ChangelogFeed.tryParse({
        'format': 2,
        'versions': [
          {
            'version': '0.2.0',
            'buildNumber': 112,
            'notes': {
              'ja': {
                'new': ['有効な項目', 123, '', '   ', null],
                // improved / fixed は欠落
              },
              // en は欠落
            },
          },
          // 不正なエントリはスキップされる
          {'version': '', 'buildNumber': 100, 'notes': {}},
          {'version': '0.1.0', 'buildNumber': '10', 'notes': {}},
          'not-a-map',
        ],
      });
      expect(partial, isNotNull);
      expect(partial!.versions, hasLength(1));
      expect(partial.versions.first.notes.ja?.newItems, ['有効な項目']);
      expect(partial.versions.first.notes.ja?.improvedItems, isEmpty);
      expect(partial.versions.first.notes.en, isNull);
    });

    test('トップレベルの型が不正なら null', () {
      expect(ChangelogFeed.tryParse(null), isNull);
      expect(ChangelogFeed.tryParse('invalid'), isNull);
      expect(ChangelogFeed.tryParse({'format': '2', 'versions': []}), isNull);
      expect(ChangelogFeed.tryParse({'format': 2, 'versions': {}}), isNull);
      expect(ChangelogFeed.tryParse({'format': 2}), isNull);
    });

    test(
      'LatestVersion.tryParse は early の releaseNotes を読め、不正時は null に落とす',
      () {
        final withNotes = LatestVersion.tryParse({
          'version': '0.2.0',
          'buildNumber': 115,
          'commitTitle': 'feat: early',
          'releaseNotes': {
            'version': '0.2.0',
            'notes': {
              'ja': {
                'new': ['早期版の新機能'],
                'improved': [],
                'fixed': [],
              },
              'en': {
                'new': ['Early new feature'],
                'improved': [],
                'fixed': [],
              },
            },
          },
        });
        expect(withNotes?.releaseNotes?.version, '0.2.0');
        expect(withNotes?.releaseNotes?.notes.ja?.newItems, ['早期版の新機能']);

        final nullNotes = LatestVersion.tryParse({
          'version': '0.2.0',
          'buildNumber': 115,
          'commitTitle': 'feat: early',
          'releaseNotes': null,
        });
        expect(nullNotes, isNotNull);
        expect(nullNotes!.releaseNotes, isNull);

        final brokenNotes = LatestVersion.tryParse({
          'version': '0.2.0',
          'buildNumber': 115,
          'commitTitle': 'feat: early',
          'releaseNotes': {'version': 123, 'notes': 'broken'},
        });
        expect(brokenNotes, isNotNull);
        expect(brokenNotes!.releaseNotes, isNull);
      },
    );
  });

  group('displayVersionForChannel（早期版の表記差別化）', () {
    test('通常はそのまま、早期版は -nightly を付ける', () {
      expect(
        displayVersionForChannel('0.2.2', UpdateChannel.standard),
        '0.2.2',
      );
      expect(
        displayVersionForChannel('0.2.2', UpdateChannel.early),
        '0.2.2-nightly',
      );
    });

    test('すでに -nightly 付きなら重ねない', () {
      expect(
        displayVersionForChannel('0.2.2-nightly', UpdateChannel.early),
        '0.2.2-nightly',
      );
    });

    test('LatestVersion.displayVersion は取得した受け取り方で決まる', () {
      const standard = LatestVersion(
        version: '0.2.2',
        buildNumber: 170,
        commitTitle: '',
      );
      const early = LatestVersion(
        version: '0.2.2',
        buildNumber: 170,
        commitTitle: '',
        channel: UpdateChannel.early,
      );
      expect(standard.displayVersion, '0.2.2');
      expect(early.displayVersion, '0.2.2-nightly');
    });
  });

  group('インストール済みビルドの素性判定', () {
    test('埋め込み種別は stable / early だけ確定し、他は不明に倒す', () {
      expect(parseEmbeddedBuildChannel('stable'), BuildChannel.stable);
      expect(parseEmbeddedBuildChannel('early'), BuildChannel.early);
      expect(parseEmbeddedBuildChannel('nightly'), BuildChannel.early);
      expect(parseEmbeddedBuildChannel(''), BuildChannel.unknown);
      expect(parseEmbeddedBuildChannel('dev'), BuildChannel.unknown);
    });

    test('埋め込みが確定していれば照合より優先する', () {
      expect(
        resolveInstalledBuildChannel(
          embedded: BuildChannel.stable,
          currentBuildNumber: 170,
          stableBuildNumber: 163,
        ),
        BuildChannel.stable,
      );
      expect(
        resolveInstalledBuildChannel(
          embedded: BuildChannel.early,
          currentBuildNumber: 163,
          stableBuildNumber: 163,
        ),
        BuildChannel.early,
      );
    });

    test('不明な場合は安定版ビルド番号との照合で判定する', () {
      // 安定版より新しい＝未昇格の早期版。
      expect(
        resolveInstalledBuildChannel(
          embedded: BuildChannel.unknown,
          currentBuildNumber: 170,
          stableBuildNumber: 163,
        ),
        BuildChannel.early,
      );
      // 安定版と同一＝安定版そのもの。
      expect(
        resolveInstalledBuildChannel(
          embedded: BuildChannel.unknown,
          currentBuildNumber: 163,
          stableBuildNumber: 163,
        ),
        BuildChannel.stable,
      );
      // 安定版より古い旧ビルドは判定できない。
      expect(
        resolveInstalledBuildChannel(
          embedded: BuildChannel.unknown,
          currentBuildNumber: 160,
          stableBuildNumber: 163,
        ),
        BuildChannel.unknown,
      );
      // 安定版情報が無い（オフライン等）場合は不明。
      expect(
        resolveInstalledBuildChannel(
          embedded: BuildChannel.unknown,
          currentBuildNumber: 170,
          stableBuildNumber: null,
        ),
        BuildChannel.unknown,
      );
      // 0 以下の記録値は破損として不明に倒す。
      expect(
        resolveInstalledBuildChannel(
          embedded: BuildChannel.unknown,
          currentBuildNumber: 170,
          stableBuildNumber: 0,
        ),
        BuildChannel.unknown,
      );
    });

    test('表示は早期版だけ -nightly を付け、安定版・不明は通常表記', () {
      expect(
        displayVersionForBuildChannel('0.2.2', BuildChannel.early),
        '0.2.2-nightly',
      );
      expect(
        displayVersionForBuildChannel('0.2.2', BuildChannel.stable),
        '0.2.2',
      );
      expect(
        displayVersionForBuildChannel('0.2.2', BuildChannel.unknown),
        '0.2.2',
      );
      expect(
        displayVersionForBuildChannel('0.2.2-nightly', BuildChannel.early),
        '0.2.2-nightly',
      );
    });
  });

  group('selectReleaseNotesForUpdate', () {
    const feed = ChangelogFeed(
      format: 2,
      versions: [
        ChangelogVersionEntry(
          version: '0.1.48',
          buildNumber: 48,
          legacySummary: true,
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(newItems: ['0.1.48 まとめ']),
            en: LocalizedReleaseNotes(newItems: ['0.1.48 summary']),
          ),
        ),
        ChangelogVersionEntry(
          version: '0.2.1',
          buildNumber: 120,
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(fixedItems: ['0.2.1 の修正']),
            en: LocalizedReleaseNotes(fixedItems: ['0.2.1 fix']),
          ),
        ),
        ChangelogVersionEntry(
          version: '0.2.0',
          buildNumber: 112,
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(newItems: ['0.2.0 の新機能']),
            en: LocalizedReleaseNotes(newItems: ['0.2.0 new']),
          ),
        ),
      ],
    );

    test('通常: 自ビルドより新しい版だけを新しい順に返す', () {
      const latest = LatestVersion(
        version: '0.2.1',
        buildNumber: 120,
        commitTitle: 'fix: 0.2.1',
      );
      final selected = selectReleaseNotesForUpdate(
        latest: latest,
        currentBuildNumber: 48,
        languageCode: 'ja',
        changelog: feed,
      );
      expect(selected.map((e) => e.version).toList(), ['0.2.1', '0.2.0']);
      expect(selected.first.notes.fixedItems, ['0.2.1 の修正']);
    });

    test('言語: 日本語以外は en を使う', () {
      const latest = LatestVersion(
        version: '0.2.1',
        buildNumber: 120,
        commitTitle: 'fix: 0.2.1',
      );
      final selected = selectReleaseNotesForUpdate(
        latest: latest,
        currentBuildNumber: 112,
        languageCode: 'fr',
        changelog: feed,
      );
      expect(selected, hasLength(1));
      expect(selected.first.notes.fixedItems, ['0.2.1 fix']);
    });

    test('早期版: releaseNotes を先頭に置き、同じ版を changelog から重ねない', () {
      const latest = LatestVersion(
        version: '0.2.1',
        buildNumber: 125,
        commitTitle: 'feat: early 0.2.1',
        channel: UpdateChannel.early,
        releaseNotes: EarlyReleaseNotes(
          version: '0.2.1',
          notes: BilingualReleaseNotes(
            ja: LocalizedReleaseNotes(newItems: ['早期版 0.2.1 ノート']),
            en: LocalizedReleaseNotes(newItems: ['Early 0.2.1 notes']),
          ),
        ),
      );
      final selected = selectReleaseNotesForUpdate(
        latest: latest,
        currentBuildNumber: 40,
        languageCode: 'ja',
        changelog: feed,
      );
      expect(selected.map((e) => e.version).toList(), [
        '0.2.1',
        '0.2.0',
        '0.1.48',
      ]);
      expect(selected.first.notes.newItems, ['早期版 0.2.1 ノート']);
      expect(selected.last.legacySummary, isTrue);
      // 早期版の見出しだけ -nightly 付きになり、changelog 由来は通常表記。
      expect(selected.first.channel, UpdateChannel.early);
      expect(selected.first.displayVersion, '0.2.1-nightly');
      expect(selected[1].channel, UpdateChannel.standard);
      expect(selected[1].displayVersion, '0.2.0');
      expect(selected.last.displayVersion, '0.1.48');
    });

    test('取得失敗・空・該当なしでは空リストを返す（commitTitle フォールバック用）', () {
      const latest = LatestVersion(
        version: '0.2.1',
        buildNumber: 120,
        commitTitle: 'fallback title',
      );
      expect(
        selectReleaseNotesForUpdate(
          latest: latest,
          currentBuildNumber: 48,
          languageCode: 'ja',
          changelog: null,
        ),
        isEmpty,
      );
      expect(
        selectReleaseNotesForUpdate(
          latest: latest,
          currentBuildNumber: 48,
          languageCode: 'ja',
          changelog: const ChangelogFeed(format: 2, versions: []),
        ),
        isEmpty,
      );
      expect(
        selectReleaseNotesForUpdate(
          latest: latest,
          currentBuildNumber: 120,
          languageCode: 'ja',
          changelog: feed,
        ),
        isEmpty,
      );
    });

    test('UpdateChecker.fetchChangelog は例外時に null を返す', () async {
      final checker = UpdateChecker(
        dio: Dio(),
        changelogFetcher: () async => throw Exception('offline'),
      );
      expect(await checker.fetchChangelog(), isNull);
    });
  });
}
