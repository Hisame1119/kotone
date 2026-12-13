import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';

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
}
