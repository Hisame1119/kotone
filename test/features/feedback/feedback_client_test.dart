import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/feedback/data/feedback_client.dart';
import 'package:ytm_lyrics_ios/features/feedback/data/feedback_draft_store.dart';
import 'package:ytm_lyrics_ios/features/feedback/domain/feedback_models.dart';

const _submission = FeedbackSubmission(type: FeedbackType.bug, body: '本文');

FeedbackClient _clientWithStatus(int statusCode) {
  return FeedbackClient(
    dio: Dio(),
    poster: (payload, token) async => statusCode,
  );
}

void main() {
  group('送信結果の判定', () {
    test('201 は成功', () async {
      expect(await _clientWithStatus(201).submit(_submission), isNull);
    });

    test('ステータスごとにエラー種別を分ける', () async {
      final cases = <int, FeedbackSubmitError>{
        429: FeedbackSubmitError.rateLimited,
        413: FeedbackSubmitError.tooLarge,
        400: FeedbackSubmitError.invalid,
        415: FeedbackSubmitError.invalid,
        401: FeedbackSubmitError.unauthorized,
        503: FeedbackSubmitError.closed,
        500: FeedbackSubmitError.server,
        502: FeedbackSubmitError.server,
      };
      for (final entry in cases.entries) {
        expect(
          await _clientWithStatus(entry.key).submit(_submission),
          entry.value,
          reason: 'status ${entry.key}',
        );
      }
    });

    test('通信失敗は network になる', () async {
      final client = FeedbackClient(
        dio: Dio(),
        poster: (payload, token) async => throw Exception('offline'),
      );
      expect(await client.submit(_submission), FeedbackSubmitError.network);
    });

    test('検証用トークンは渡したときだけ poster へ渡る', () async {
      String? seenToken = 'unset';
      final client = FeedbackClient(
        dio: Dio(),
        poster: (payload, token) async {
          seenToken = token;
          return 201;
        },
      );
      await client.submit(_submission);
      expect(seenToken, isNull);
      await client.submit(_submission, verificationToken: '  token-value  ');
      expect(seenToken, 'token-value');
      await client.submit(_submission, verificationToken: '   ');
      expect(seenToken, isNull);
    });
  });

  group('下書き保存', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('保存した下書きを読み戻せる', () async {
      final store = FeedbackDraftStore();
      await store.save(
        FeedbackDraft(
          type: FeedbackType.feature,
          body: '要望本文',
          contact: '',
          includeDiagnostics: true,
          savedAt: DateTime.now(),
        ),
      );
      final loaded = await store.load();
      expect(loaded?.type, FeedbackType.feature);
      expect(loaded?.body, '要望本文');
    });

    test('期限切れの下書きは削除して null を返す', () async {
      final store = FeedbackDraftStore();
      final savedAt = DateTime(2026, 11, 1);
      await store.save(
        FeedbackDraft(
          type: FeedbackType.bug,
          body: '古い本文',
          contact: '',
          includeDiagnostics: true,
          savedAt: savedAt,
        ),
      );
      final loaded = await store.load(
        now: savedAt.add(const Duration(days: 31)),
      );
      expect(loaded, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(feedbackDraftKey), isFalse);
    });

    test('空の下書きは保存せず、clear で消える', () async {
      final store = FeedbackDraftStore();
      await store.save(
        FeedbackDraft(
          type: FeedbackType.bug,
          body: '本文',
          contact: '',
          includeDiagnostics: true,
          savedAt: DateTime.now(),
        ),
      );
      await store.clear();
      expect(await store.load(), isNull);
    });
  });
}
