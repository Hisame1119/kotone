import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/app_message.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../cast/domain/cast_models.dart';
import '../../../cast/presentation/cast_controller.dart';
import '../../../cast/presentation/cast_providers.dart';
import '../../../player/data/audio_backend.dart';
import '../../../player/domain/player_models.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/playback_history_provider.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../domain/station_models.dart';
import '../providers/station_catalog_providers.dart';

/// ステーション専用プレイヤー。
///
/// 再生エンジン（`AudioBackend`）は曲用プレイヤーと共用し、再生中は
/// [playbackOwnerProvider] を [PlaybackOwner.station] にする。曲は
/// `PlayerController.suspendForStation` で一時停止し、キューは保持される。
class StationController extends Notifier<StationState> {
  /// 縦スワイプで止まってから再生を始めるまでの待ち時間。
  static const Duration settleDelay = Duration(milliseconds: 500);

  /// 音源の解決に失敗したとき、もう一度解決するまでの待ち時間（#104）。
  /// 間欠的な失敗の直後の再試行で再生できる例があるため、1 回だけ自動で再試行する。
  @visibleForTesting
  static Duration resolveRetryDelay = const Duration(milliseconds: 800);

  /// 音源の解決を試す回数（初回を含む）。
  static const int resolveAttempts = 2;

  /// 再生エラー時に同じ項目の音源を解決し直す回数の上限（#104）。
  static const int maxRecoveryAttempts = 2;

  late AudioBackend _backend;
  StreamSubscription<AudioBackendState>? _stateSub;
  StreamSubscription<void>? _skipNextSub;
  StreamSubscription<void>? _skipPrevSub;
  StreamSubscription<void>? _playRequestedSub;
  Timer? _settleTimer;

  /// 再生要求の世代（古い解決結果を捨てる）。
  int _generation = 0;

  /// 履歴へ記録済みの世代（1 回の再生につき 1 回だけ記録する）。
  int _historyRecordedGeneration = -1;

  /// 同じ項目で音源を解決し直した回数（再生エラー時に [maxRecoveryAttempts] 回まで）。
  int _recoveryAttempts = 0;

  @override
  StationState build() {
    _backend = ref.watch(audioBackendProvider);
    _bindBackend();
    ref.listen(stationCatalogProvider, (_, catalog) => _applyCatalog(catalog));
    ref.listen(playbackOwnerProvider, (_, owner) {
      // 曲用プレイヤーが再生エンジンを取り戻したら、こちらは降りる
      // （再生エンジンには触らない。曲側が新しい音源を読み込む）。
      if (owner == PlaybackOwner.song && state.isActive) _deactivate();
    });
    ref.onDispose(() {
      _settleTimer?.cancel();
      _stateSub?.cancel();
      _skipNextSub?.cancel();
      _skipPrevSub?.cancel();
      _playRequestedSub?.cancel();
    });
    return StationState(
      items: _mergeItems(null, ref.read(stationCatalogProvider)),
    );
  }

  bool get _owns => ref.read(playbackOwnerProvider) == PlaybackOwner.station;

  void _bindBackend() {
    _stateSub?.cancel();
    _skipNextSub?.cancel();
    _skipPrevSub?.cancel();
    _playRequestedSub?.cancel();
    _stateSub = _backend.stateStream.listen(_onBackendState);
    _skipNextSub = _backend.skipToNextRequestedStream.listen((_) {
      if (_owns && state.isActive) unawaited(skip(1));
    });
    _skipPrevSub = _backend.skipToPreviousRequestedStream.listen((_) {
      if (_owns && state.isActive) unawaited(skip(-1));
    });
    _playRequestedSub = _backend.playRequestedStream.listen((_) {
      if (_owns && state.isActive && !state.isPlaying) {
        unawaited(togglePlayPause());
      }
    });
  }

  void _onBackendState(AudioBackendState backendState) {
    if (!ref.mounted || !_owns || !state.isActive) return;
    if (state.status == StationPlaybackStatus.loading &&
        backendState.status != PlayerPlaybackStatus.playing &&
        backendState.status != PlayerPlaybackStatus.error) {
      // 音源の解決・読み込み中の途中経過は表示を変えない。
      return;
    }
    switch (backendState.status) {
      case PlayerPlaybackStatus.playing:
        if (state.status == StationPlaybackStatus.loading) {
          // 失敗時のログと見分けるため、音が出始めたことも残す（#104）。
          DeviceLog.write('station', 'playing recovery=$_recoveryAttempts');
        }
        state = state.copyWith(
          status: StationPlaybackStatus.playing,
          clearError: true,
        );
        _recordHistoryOnce();
      case PlayerPlaybackStatus.paused:
        state = state.copyWith(status: StationPlaybackStatus.paused);
      case PlayerPlaybackStatus.loading:
        state = state.copyWith(status: StationPlaybackStatus.loading);
      case PlayerPlaybackStatus.error:
      case PlayerPlaybackStatus.completed:
        // ライブの URL は数時間で切れ、読み込みも間欠的に失敗する。
        // 決まった回数だけ解決し直す。
        DeviceLog.write(
          'station',
          'backend ${backendState.status.name} '
              'while=${state.status.name} '
              'error=${backendState.errorMessage?.kind.name ?? '-'} '
              'recovery=$_recoveryAttempts/$maxRecoveryAttempts',
        );
        if (_recoveryAttempts < maxRecoveryAttempts) {
          _recoveryAttempts++;
          unawaited(_playIndex(state.index, recovery: true));
        } else {
          DeviceLog.write('station', 'gave up after recovery');
          state = state.copyWith(
            status: StationPlaybackStatus.error,
            errorMessage:
                backendState.errorMessage ??
                const AppMessage(AppMessageKind.streamUnavailable),
          );
        }
      case PlayerPlaybackStatus.idle:
        break;
    }
  }

  /// 一覧に一時項目を加えた並びを作る（一時項目が先頭、重複なし）。
  static List<YtmTrack> _mergeItems(
    YtmTrack? temporary,
    List<YtmTrack> catalog,
  ) {
    if (temporary == null) return catalog;
    return [
      temporary,
      for (final t in catalog)
        if (t.videoId != temporary.videoId) t,
    ];
  }

  void _applyCatalog(List<YtmTrack> catalog) {
    final currentId = state.current?.videoId;
    final items = _mergeItems(state.temporary, catalog);
    var index = currentId == null
        ? 0
        : items.indexWhere((t) => t.videoId == currentId);
    if (index < 0) {
      index = state.index.clamp(0, items.isEmpty ? 0 : items.length - 1);
    }
    state = state.copyWith(items: items, index: index);
  }

  /// ライブ配信を開いてすぐ再生する（一覧・検索・履歴などからの明示操作）。
  /// 一覧に無ければ先頭に一時項目として置く（前の一時項目と入れ替える）。
  Future<void> openAndPlay(YtmTrack track) async {
    if (!track.isLiveStream || track.videoId.isEmpty) return;
    final catalog = ref.read(stationCatalogProvider);
    final inCatalog = catalog.any((t) => t.videoId == track.videoId);
    final temporary = inCatalog ? state.temporary : track;
    final items = _mergeItems(temporary, catalog);
    final index = items.indexWhere((t) => t.videoId == track.videoId);
    _settleTimer?.cancel();
    state = state.copyWith(
      items: items,
      index: index < 0 ? 0 : index,
      temporary: temporary,
      clearTemporary: temporary == null,
      autoPlayArmed: true,
    );
    if (state.loadedVideoId == track.videoId && _owns) {
      // すでに読み込み済みなら続きを再生するだけ。
      if (!state.isPlaying) await _backend.play();
      return;
    }
    await _playIndex(state.index, chosenByUser: true);
  }

  /// 縦スワイプで表示位置が変わったとき。止まってから [settleDelay] 後に、
  /// 再生ボタンを一度押した後なら自動で再生する。
  void onPageChanged(int index) {
    if (index < 0 || index >= state.items.length) return;
    _settleTimer?.cancel();
    state = state.copyWith(index: index);
    if (!state.autoPlayArmed) return;
    _settleTimer = Timer(settleDelay, () {
      if (!ref.mounted || state.index != index) return;
      final target = state.items[index];
      if (state.loadedVideoId == target.videoId && _owns) return;
      unawaited(_playIndex(index));
    });
  }

  /// 表示中のステーションの再生・一時停止。
  Future<void> togglePlayPause() async {
    final current = state.current;
    if (current == null) return;
    if (state.loadedVideoId == current.videoId && _owns) {
      if (state.isPlaying) {
        await _backend.pause();
      } else if (state.status == StationPlaybackStatus.error) {
        _recoveryAttempts = 0;
        await _playIndex(state.index);
      } else {
        await _backend.play();
      }
      return;
    }
    state = state.copyWith(autoPlayArmed: true);
    await _playIndex(state.index, chosenByUser: true);
  }

  /// 再生中のステーションの再生・一時停止（ミニプレイヤー用）。
  Future<void> toggleLoadedPlayPause() async {
    if (!state.isActive || !_owns) return;
    if (state.isPlaying) {
      await _backend.pause();
    } else if (state.status == StationPlaybackStatus.error) {
      _recoveryAttempts = 0;
      final loadedIndex = state.items.indexWhere(
        (t) => t.videoId == state.loadedVideoId,
      );
      if (loadedIndex >= 0) await _playIndex(loadedIndex);
    } else {
      await _backend.play();
    }
  }

  /// ロック画面の次へ／前へ。一覧の前後のステーションへすぐ切り替える。
  Future<void> skip(int delta) async {
    final next = state.index + delta;
    if (next < 0 || next >= state.items.length) return;
    _settleTimer?.cancel();
    state = state.copyWith(index: next, autoPlayArmed: true);
    await _playIndex(next);
  }

  /// ステーションを終えて、再生エンジンを曲用プレイヤーへ返す。曲は一時停止
  /// のまま表示され、再生ボタンで保存位置から続きを再生する。
  Future<void> close() async {
    _generation++;
    _settleTimer?.cancel();
    final owned = _owns;
    state = state.copyWith(
      status: StationPlaybackStatus.idle,
      clearLoaded: true,
      autoPlayArmed: false,
      clearError: true,
    );
    if (owned) {
      await _backend.stop();
      ref.read(playbackOwnerProvider.notifier).set(PlaybackOwner.song);
    }
  }

  void _deactivate() {
    _generation++;
    _settleTimer?.cancel();
    state = state.copyWith(
      status: StationPlaybackStatus.idle,
      clearLoaded: true,
      autoPlayArmed: false,
      clearError: true,
    );
  }

  /// ステーションは TV に出せない。TV へつないでいる間は、利用者が選んだ
  /// 時だけ確認し、スワイプ後の自動再生などでは始めない。
  Future<bool> _leaveTv({required bool chosenByUser}) async {
    if (!chosenByUser) return false;
    final leave = await ref.read(castStationPromptProvider.notifier).ask();
    if (!leave || !ref.mounted) return false;
    await ref.read(castControllerProvider.notifier).disconnect();
    return ref.mounted;
  }

  Future<void> _playIndex(
    int index, {
    bool recovery = false,
    bool chosenByUser = false,
  }) async {
    if (index < 0 || index >= state.items.length) return;
    if (ref.read(playbackTargetProvider) != PlaybackTarget.phone) {
      if (!await _leaveTv(chosenByUser: chosenByUser)) return;
      if (index >= state.items.length) return;
    }
    final track = state.items[index];
    final generation = ++_generation;
    if (!recovery) _recoveryAttempts = 0;

    if (!_owns) {
      await ref.read(playerControllerProvider.notifier).suspendForStation();
      if (!ref.mounted || generation != _generation) return;
      ref.read(playbackOwnerProvider.notifier).set(PlaybackOwner.station);
    }
    state = state.copyWith(
      index: index,
      status: StationPlaybackStatus.loading,
      loadedVideoId: track.videoId,
      clearError: true,
    );

    final api = ref.read(ytmLiveStreamApiProvider);
    YtmStreamInfo? stream;
    for (var attempt = 1; attempt <= resolveAttempts; attempt++) {
      final stopwatch = Stopwatch()..start();
      try {
        stream = await api?.resolveLiveAudioStream(track.videoId);
      } catch (e) {
        DeviceLog.write(
          'station',
          'resolve failed kind=${e.runtimeType} attempt=$attempt '
              'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
        stream = null;
      }
      if (!ref.mounted || generation != _generation || !_owns) return;
      if (stream != null) break;
      DeviceLog.write(
        'station',
        'resolve empty attempt=$attempt/$resolveAttempts '
            'recovery=$recovery elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      if (attempt < resolveAttempts) {
        await Future<void>.delayed(resolveRetryDelay);
        if (!ref.mounted || generation != _generation || !_owns) return;
      }
    }
    if (stream == null) {
      state = state.copyWith(
        status: StationPlaybackStatus.error,
        errorMessage: const AppMessage(AppMessageKind.streamUnavailable),
      );
      return;
    }
    try {
      await _backend.setVolume(ref.read(playerControllerProvider).volume);
      await _backend.setAudioSource(
        url: stream.url,
        track: track.copyWith(clearDurationSeconds: true),
        headers: stream.headers,
        isLive: true,
      );
      if (!ref.mounted || generation != _generation || !_owns) return;
      await _backend.play();
    } catch (e) {
      if (!ref.mounted || generation != _generation) return;
      DeviceLog.write(
        'station',
        'start failed kind=${e.runtimeType} recovery=$recovery',
      );
      state = state.copyWith(
        status: StationPlaybackStatus.error,
        errorMessage: const AppMessage(
          AppMessageKind.audioLoadOrPlaybackFailed,
        ),
      );
    }
  }

  /// 音が出始めた時点で 1 回だけ履歴へ入れる（一時停止→再開では送らない）。
  void _recordHistoryOnce() {
    if (_historyRecordedGeneration == _generation) return;
    final track = state.loadedTrack;
    if (track == null) return;
    _historyRecordedGeneration = _generation;
    ref.read(stationHistoryProvider.notifier).record(track);
    ref.read(playerControllerProvider.notifier).recordExternalRecent(track);
    final signedIn = ref.read(authControllerProvider).isSignedIn;
    if (!signedIn || !ref.read(playbackHistoryProvider)) return;
    final api = ref.read(ytmInnerTubeClientProvider);
    unawaited(() async {
      try {
        await api.startPlaybackHistory(track.videoId);
      } catch (_) {
        // 送信の失敗は再生に影響させない。
      }
    }());
  }
}

final stationControllerProvider =
    NotifierProvider<StationController, StationState>(StationController.new);
