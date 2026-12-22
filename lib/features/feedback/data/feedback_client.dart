import 'dart:convert';

import 'package:dio/dio.dart';

import '../domain/feedback_models.dart';

/// フィードバック受け口。
const String feedbackEndpointUrl = 'https://kotone.hisameria.com/api/feedback';

/// 検証用トークンを送る専用ヘッダー名。
const String feedbackVerificationTokenHeader = 'X-Feedback-Verification-Token';

/// 送信処理。HTTP ステータスコードを返し、通信失敗は例外で表す。
/// テストでは差し替える。
typedef FeedbackPoster = Future<int> Function(
  Map<String, Object?> payload,
  String? token,
);

/// 受け口への送信。成功は null、失敗は種別を返す。
///
/// 検証用トークンはこのリクエストのヘッダーにだけ載せ、共有
/// クライアントの既定ヘッダーには入れない。送信内容とトークンは
/// ログへ出さない。
class FeedbackClient {
  FeedbackClient({required Dio dio, FeedbackPoster? poster})
    : _poster = poster ?? ((payload, token) => _post(dio, payload, token));

  final FeedbackPoster _poster;

  static Future<int> _post(
    Dio dio,
    Map<String, Object?> payload,
    String? token,
  ) async {
    final response = await dio.post<Object?>(
      feedbackEndpointUrl,
      data: jsonEncode(payload),
      options: Options(
        contentType: 'application/json',
        responseType: ResponseType.plain,
        connectTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        validateStatus: (_) => true,
        headers: (token == null || token.isEmpty)
            ? null
            : {feedbackVerificationTokenHeader: token},
      ),
    );
    return response.statusCode ?? 0;
  }

  /// 送信する。[verificationToken] は検証時だけ渡す。通常投稿では
  /// null のまま送る。
  Future<FeedbackSubmitError?> submit(
    FeedbackSubmission submission, {
    String? verificationToken,
  }) async {
    final token = verificationToken?.trim();
    final int statusCode;
    try {
      statusCode = await _poster(
        submission.toPayload(),
        (token == null || token.isEmpty) ? null : token,
      );
    } on DioException catch (error) {
      final code = error.response?.statusCode;
      return code == null ? FeedbackSubmitError.network : _errorForStatus(code);
    } catch (_) {
      return FeedbackSubmitError.network;
    }
    return _errorForStatus(statusCode);
  }

  static FeedbackSubmitError? _errorForStatus(int statusCode) {
    if (statusCode == 200 || statusCode == 201) return null;
    return switch (statusCode) {
      429 => FeedbackSubmitError.rateLimited,
      413 => FeedbackSubmitError.tooLarge,
      401 || 403 => FeedbackSubmitError.unauthorized,
      503 => FeedbackSubmitError.closed,
      >= 500 => FeedbackSubmitError.server,
      >= 400 => FeedbackSubmitError.invalid,
      _ => FeedbackSubmitError.server,
    };
  }
}
