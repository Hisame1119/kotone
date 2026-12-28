import 'package:dio/dio.dart';

/// Whether a live stream is being broadcast right now.
enum YtmLiveAvailability {
  /// A route returned a live stream.
  onAir,

  /// Every route said there is no live stream to play.
  offAir,

  /// No definite answer: refused as a bot, rate limited, network error, and so
  /// on. Never a reason to hide a stream.
  unknown,
}

/// Tells an ended broadcast from a temporary failure.
abstract interface class YtmLiveAvailabilityApi {
  /// Checks [videoId]. Only a cancellation is thrown.
  Future<YtmLiveAvailability> checkLiveAvailability(
    String videoId, {
    CancelToken? cancelToken,
  });
}
