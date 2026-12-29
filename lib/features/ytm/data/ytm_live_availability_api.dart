import 'package:dio/dio.dart';

/// Whether a live stream is being broadcast right now.
enum YtmLiveAvailability {
  /// A route returned a live stream.
  onAir,

  /// Every route said there is no live stream to play.
  offAir,

  /// No definite answer: rate limited, network error, and so on. Never a
  /// reason to hide a stream.
  unknown,

  /// The service refuses requests for now (`LOGIN_REQUIRED`). No answer either,
  /// and asking again soon is pointless.
  refused,
}

/// Tells an ended broadcast from a temporary failure.
abstract interface class YtmLiveAvailabilityApi {
  /// Checks [videoId]. Only a cancellation is thrown.
  Future<YtmLiveAvailability> checkLiveAvailability(
    String videoId, {
    CancelToken? cancelToken,
  });
}
