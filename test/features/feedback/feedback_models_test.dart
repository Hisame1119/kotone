import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/feedback/domain/feedback_models.dart';

void main() {
  group('送信内容の組み立て', () {
    test('許可フィールドだけを schemaVersion=1 で組み立てる', () {
      const submission = FeedbackSubmission(
        type: FeedbackType.bug,
        body: '  再生できない  ',
        contact: ' user@example.com ',
        environment: FeedbackEnvironment(
          appVersion: '0.2.2',
          buildNumber: 215,
          platform: 'ios',
          osVersion: 'Version 26.2 (Build 23C55)',
        ),
        diagnostics: '12:00:00.000 [player] stream unavailable',
      );
      expect(submission.toPayload(), {
        'schemaVersion': 1,
        'type': 'bug',
        'body': '再生できない',
        'contact': 'user@example.com',
        'appVersion': '0.2.2',
        'buildNumber': 215,
        'platform': 'ios',
        'osVersion': 'Version 26.2 (Build 23C55)',
        'diagnostics': '12:00:00.000 [player] stream unavailable',
      });
    });

    test('空の任意項目は送らない', () {
      const submission = FeedbackSubmission(
        type: FeedbackType.other,
        body: '本文',
        contact: '  ',
        diagnostics: ' ',
      );
      expect(submission.toPayload(), {
        'schemaVersion': 1,
        'type': 'other',
        'body': '本文',
      });
    });

    test('短い項目は64文字で切り詰める', () {
      final submission = FeedbackSubmission(
        type: FeedbackType.feature,
        body: '本文',
        environment: FeedbackEnvironment(osVersion: 'x' * 100),
      );
      expect(
        (submission.toPayload()['osVersion']! as String).length,
        feedbackShortMaxChars,
      );
    });
  });

  group('診断ログの除去と切り詰め', () {
    test('識別子入りサンプルからトークン・アカウント識別子等を除去する', () {
      const sample =
          '12:00:00.000 [ytm] mail user@example.com '
          'Bearer abc.def.ghi '
          'token=secret-token-value '
          'Authorization: Bearer xyz '
          'cookie=SID=abc123 '
          'visitorData=Cgtvisitorvalue '
          'account_id=123456789 '
          'https://music.youtube.com/watch?v=abcdefghijk&token=zzz '
          'session abcdefghijklmnopqrstuvwxyz0123456789 '
          'verification-token-value';
      final prepared = prepareFeedbackDiagnostics(
        sample,
        knownSecrets: const ['verification-token-value'],
      )!;
      expect(prepared, isNot(contains('user@example.com')));
      expect(prepared, isNot(contains('abc.def.ghi')));
      expect(prepared, isNot(contains('secret-token-value')));
      expect(prepared, isNot(contains('SID=abc123')));
      expect(prepared, isNot(contains('Cgtvisitorvalue')));
      expect(prepared, isNot(contains('123456789')));
      expect(prepared, isNot(contains('abcdefghijk')));
      expect(prepared, isNot(contains('abcdefghijklmnopqrstuvwxyz0123456789')));
      expect(prepared, isNot(contains('verification-token-value')));
      // 経路名・状態などの診断として有用な部分は残る。
      expect(prepared, contains('[ytm]'));
      expect(prepared, contains('https://music.youtube.com/watch'));
    });

    test('上限を超える診断ログは末尾を切り詰めて上限内に収める', () {
      final prepared = prepareFeedbackDiagnostics(
        '12:00:00.000 [player] stream unavailable\n' * 2000,
      )!;
      expect(prepared.length, feedbackDiagnosticsMaxChars);
    });

    test('空の診断ログは送らない', () {
      expect(prepareFeedbackDiagnostics('  \n '), isNull);
    });
  });

  group('下書き', () {
    test('診断ログと検証用トークンを含まない形で往復する', () {
      final draft = FeedbackDraft(
        type: FeedbackType.improvement,
        body: '本文',
        contact: 'user@example.com',
        includeDiagnostics: false,
        savedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final json = draft.toJson();
      expect(json.keys, isNot(contains('diagnostics')));
      expect(json.keys, isNot(contains('token')));
      final restored = FeedbackDraft.tryParse(json)!;
      expect(restored.type, FeedbackType.improvement);
      expect(restored.body, '本文');
      expect(restored.contact, 'user@example.com');
      expect(restored.includeDiagnostics, isFalse);
    });

    test('30日を過ぎた下書きは期限切れになる', () {
      final savedAt = DateTime(2026, 12, 1);
      final draft = FeedbackDraft(
        type: FeedbackType.bug,
        body: '本文',
        contact: '',
        includeDiagnostics: true,
        savedAt: savedAt,
      );
      expect(draft.isExpired(savedAt.add(const Duration(days: 30))), isFalse);
      expect(
        draft.isExpired(savedAt.add(const Duration(days: 30, seconds: 1))),
        isTrue,
      );
    });
  });

  test('機能フラグは既定で無効', () {
    // --dart-define を付けない通常ビルド・テストでは入口を出さない。
    expect(feedbackFormEnabled, isFalse);
  });
}
