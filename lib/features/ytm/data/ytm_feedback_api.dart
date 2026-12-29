import 'package:dio/dio.dart';

/// Removes watch history entries and sends several feedback tokens at once.
abstract interface class YtmFeedbackApi {
  /// Removes every entry of [videoId] from the account watch history.
  ///
  /// True when nothing of it is left. Null, without any request, where the
  /// account history cannot be reached (signed out, web). Failures throw.
  Future<bool?> removeFromPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  });

  /// Sends [feedbackTokens] in one request. The result says for each token
  /// whether it was accepted.
  Future<List<bool>> sendFeedbackTokens(
    List<String> feedbackTokens, {
    CancelToken? cancelToken,
  });
}
