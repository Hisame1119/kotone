import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ytm/domain/ytm_models.dart';

/// 共用の再生エンジン（`AudioBackend`）をいま使っている側。
///
/// 曲用プレイヤー（`PlayerController`）とステーション専用プレイヤー
/// （`StationController`）は同じ再生エンジンを使う。バックエンドからの
/// イベント（状態・位置・完了・OS のメディア操作）は所有者だけが処理する。
enum PlaybackOwner {
  /// 曲用プレイヤー（既定）。
  song,

  /// ステーション専用プレイヤー。
  station,
}

class PlaybackOwnerNotifier extends Notifier<PlaybackOwner> {
  @override
  PlaybackOwner build() => PlaybackOwner.song;

  void set(PlaybackOwner owner) {
    if (state != owner) state = owner;
  }
}

final playbackOwnerProvider =
    NotifierProvider<PlaybackOwnerNotifier, PlaybackOwner>(
      PlaybackOwnerNotifier.new,
    );

/// ライブ配信（ステーション・配信中ライブ）を開く要求。
class StationOpenRequest {
  const StationOpenRequest(this.track, this.serial);

  final YtmTrack track;

  /// 同じ項目を続けて開いても通知されるよう、要求ごとに増やす。
  final int serial;
}

/// 曲用プレイヤーの再生入口でライブ配信が選ばれたとき、曲の状態に触れずに
/// ここへ要求を出す。ステーション側が受け取って再生し、画面を移す。
class StationOpenRequestNotifier extends Notifier<StationOpenRequest?> {
  int _serial = 0;

  @override
  StationOpenRequest? build() => null;

  void request(YtmTrack track) {
    state = StationOpenRequest(track, ++_serial);
  }
}

final stationOpenRequestProvider =
    NotifierProvider<StationOpenRequestNotifier, StationOpenRequest?>(
      StationOpenRequestNotifier.new,
    );
