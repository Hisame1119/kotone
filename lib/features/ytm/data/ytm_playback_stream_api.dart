import 'package:dio/dio.dart';

import '../domain/ytm_models.dart';

/// Why no stream could be acquired.
enum YtmStreamFailure {
  /// A player route answered HTTP 429. Retrying would make it worse.
  rateLimited,

  /// Every route reported the track itself as unavailable.
  unavailable,

  /// Anything else, including `LOGIN_REQUIRED` and unknown statuses.
  transient,
}

/// Result of one acquisition attempt: a stream, or the kind of failure.
class YtmStreamAttempt {
  const YtmStreamAttempt.success(YtmStreamInfo this.stream)
    : failure = null,
      error = null;

  const YtmStreamAttempt.failed(YtmStreamFailure this.failure, [this.error])
    : stream = null;

  /// Classifies the plain [YtmApiClient.resolveAudioStream] contract, where
  /// the reason for an empty result is not known.
  factory YtmStreamAttempt.fromError(Object error) => YtmStreamAttempt.failed(
    error is DioException && error.response?.statusCode == 429
        ? YtmStreamFailure.rateLimited
        : YtmStreamFailure.transient,
    error,
  );

  final YtmStreamInfo? stream;
  final YtmStreamFailure? failure;

  /// Underlying error, if there was one.
  final Object? error;
}

/// Stream acquisition for playback.
///
/// Same routes as [YtmApiClient.resolveAudioStream], but failures keep their
/// kind so that playback can decide whether to retry. Downloads and TV queue
/// handover keep using `resolveAudioStream`.
abstract interface class YtmPlaybackStreamApi {
  /// Never throws except for cancellation.
  Future<YtmStreamAttempt> resolvePlaybackStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  });
}
