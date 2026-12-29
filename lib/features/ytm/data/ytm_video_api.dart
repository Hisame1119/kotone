import 'package:dio/dio.dart';

import '../domain/video_pairing_models.dart';
import '../domain/ytm_models.dart';

/// Resolves song/music-video pairing for playable tracks.
abstract interface class YtmPairingApi {
  /// Resolves whether [track] is song-only, paired (`ATV` <-> `OMV`), or video-only.
  ///
  /// When [watchNext] is provided, official `counterpart` metadata is inspected
  /// first before falling back to signed-out search.
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  });

  /// Clears in-memory pairing cache entries.
  void clearPairingCache();
}

/// Resolves video+audio streams for VOD and live video playback.
abstract interface class YtmVideoStreamApi {
  /// Resolves a playable VOD video stream (verified video HLS or muxed MP4).
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  });

  /// Resolves a playable live stream (HLS master, assumed to carry video).
  ///
  /// Throws `YtmLiveRefusedException` while the service refuses requests, and
  /// `YtmLiveEndedException` when the broadcast is known to be over.
  Future<YtmStreamInfo?> resolveLiveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  });
}
