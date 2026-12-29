import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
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
  Future<void> Function()? _stationRelease;
  Future<void> Function()? _stationPause;
  Future<bool>? _pendingTakeForSong;

  @override
  PlaybackOwner build() {
    _stationRelease = null;
    _stationPause = null;
    _pendingTakeForSong = null;
    return PlaybackOwner.song;
  }

  void set(PlaybackOwner owner) {
    if (state != owner) state = owner;
  }

  /// Registers the single station backend-release callback idempotently.
  void registerStationRelease(Future<void> Function() callback) {
    _stationRelease = callback;
  }

  /// Unregisters [callback] only if it is still the active registration.
  void unregisterStationRelease(Future<void> Function() callback) {
    if (identical(_stationRelease, callback)) {
      _stationRelease = null;
    }
  }

  /// Registers how to stop a playing or starting station without giving up
  /// ownership.
  void registerStationPause(Future<void> Function() callback) {
    _stationPause = callback;
  }

  /// Unregisters [callback] only if it is still the active registration.
  void unregisterStationPause(Future<void> Function() callback) {
    if (identical(_stationPause, callback)) {
      _stationPause = null;
    }
  }

  /// Stops the station for the sleep timer, also one that is still starting.
  Future<void> pauseStation() async {
    try {
      await _stationPause?.call();
    } catch (e) {
      DeviceLog.write(
        'playback_owner',
        'station pause failed kind=${e.runtimeType}',
      );
    }
  }

  /// Serializes ownership handoff from station back to song, awaiting full
  /// backend stop on the station side before flipping ownership to song.
  /// Concurrent calls coalesce onto the same in-flight Future.
  ///
  /// Returns `true` when ownership is confirmed as [PlaybackOwner.song].
  /// Fails closed (keeps [PlaybackOwner.station] and returns `false`) if the
  /// registered station release callback throws or the notifier is disposed.
  Future<bool> takeForSong() {
    final pending = _pendingTakeForSong;
    if (pending != null) return pending;
    if (state == PlaybackOwner.song) return Future<bool>.value(true);
    final future = _runTakeForSong();
    _pendingTakeForSong = future;
    return future;
  }

  Future<bool> _runTakeForSong() async {
    try {
      final release = _stationRelease;
      if (release != null) {
        try {
          await release();
        } catch (e) {
          DeviceLog.write(
            'playback_owner',
            'station release failed kind=${e.runtimeType}',
          );
          return false;
        }
      }
      if (!ref.mounted) return false;
      if (state != PlaybackOwner.song) {
        state = PlaybackOwner.song;
      }
      return state == PlaybackOwner.song;
    } finally {
      _pendingTakeForSong = null;
    }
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
