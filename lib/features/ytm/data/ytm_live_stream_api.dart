import 'package:dio/dio.dart';

import '../domain/ytm_models.dart';

/// ライブ配信（ステーション・配信中ライブ）の音源を解決する API。
///
/// 曲用の [YtmApiClient.resolveAudioStream] とは別経路で、Premium・代替曲の
/// 差し替えを行わず、HLS の音声だけのプレイリストを返す。
abstract interface class YtmLiveStreamApi {
  /// [videoId] のライブ配信の音源を解決する。ライブでない・HLS が無い・
  /// 再生不可のときは null。
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  });
}
