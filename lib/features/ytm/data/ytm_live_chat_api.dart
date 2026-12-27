import 'package:dio/dio.dart';

import '../../station/domain/station_live_chat_models.dart';

/// Read-only live chat API backed by YouTube InnerTube `next` and
/// `live_chat/get_live_chat`.
abstract interface class YtmLiveChatApi {
  /// Resolves the initial live chat continuation for [videoId] via signed-out
  /// InnerTube `next` and fetches the first message batch.
  ///
  /// Returns [StationLiveChatPage.unavailable] when live chat is disabled or
  /// unavailable for the broadcast.
  Future<StationLiveChatPage> fetchInitialLiveChat(
    String videoId, {
    CancelToken? cancelToken,
  });

  /// Fetches the next live chat message batch for [continuation] via signed-out
  /// InnerTube `live_chat/get_live_chat`.
  Future<StationLiveChatPage> fetchLiveChatContinuation(
    String continuation, {
    CancelToken? cancelToken,
  });

  /// Fetches the broadcast details (description, viewer count, channel avatar)
  /// for [videoId] via signed-out InnerTube `next`, or returns null when
  /// unsupported.
  Future<StationStreamDetails?> fetchStreamDetails(
    String videoId, {
    CancelToken? cancelToken,
  });
}
