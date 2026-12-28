import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/network/online_status.dart';
import '../../../cast/domain/cast_models.dart';
import '../../../cast/presentation/cast_providers.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../ytm/data/ytm_live_availability_api.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';

/// Video IDs of the stations known to be off the air.
///
/// Kept in memory only, so that a station can come back.
class StationAvailabilityNotifier extends Notifier<Set<String>> {
  /// How long a result is trusted before it is checked again.
  static const Duration resultTtl = Duration(minutes: 30);

  /// Most stations checked in one [refresh].
  static const int maxChecksPerRefresh = 12;
  static const int maxConcurrentChecks = 2;

  /// [refresh] gives up after this many unclear answers in a row.
  static const int maxConsecutiveUnknown = 3;

  final Map<String, ({bool offAir, DateTime at})> _results = {};
  CancelToken? _refreshToken;

  /// Current time, replaceable in tests.
  DateTime Function() clock = DateTime.now;

  @override
  Set<String> build() {
    _results.clear();
    ref.onDispose(() => _refreshToken?.cancel('disposed'));
    return const {};
  }

  /// Checks one station now and remembers a definite answer.
  Future<YtmLiveAvailability> check(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    final result = await _request(videoId, cancelToken);
    if (ref.mounted) {
      _remember(videoId, result);
      _publish();
    }
    return result;
  }

  /// Notes that [videoId] is playing.
  void markOnAir(String videoId) {
    _remember(videoId, YtmLiveAvailability.onAir);
    _publish();
  }

  /// Checks those of [videoIds] without a recent result, in order.
  ///
  /// The list changes once at the end, not after every answer.
  Future<void> refresh(Iterable<String> videoIds) async {
    _refreshToken?.cancel('restarted');
    final token = _refreshToken = CancelToken();
    if (ref.read(ytmLiveAvailabilityApiProvider) == null) return;
    if (_shouldSaveWork) return _publish();
    final now = clock();
    final targets = <String>{
      for (final id in videoIds)
        if (id.isNotEmpty && !_isFresh(id, now)) id,
    }.take(maxChecksPerRefresh).toList();
    if (targets.isEmpty) return;
    final online = await ref.read(onlineCheckerProvider)();
    if (!ref.mounted) return;
    if (!online) return _publish();

    var next = 0;
    var unknownInARow = 0;
    final counts = {for (final v in YtmLiveAvailability.values) v: 0};
    Future<void> worker() async {
      while (ref.mounted &&
          !token.isCancelled &&
          !_shouldSaveWork &&
          next < targets.length &&
          unknownInARow < maxConsecutiveUnknown) {
        final id = targets[next++];
        final result = await _request(id, token);
        if (!ref.mounted || token.isCancelled) return;
        counts[result] = counts[result]! + 1;
        unknownInARow = result == YtmLiveAvailability.unknown
            ? unknownInARow + 1
            : 0;
        _remember(id, result);
      }
    }

    await Future.wait([
      for (var i = 0; i < math.min(maxConcurrentChecks, targets.length); i++)
        worker(),
    ]);
    if (!ref.mounted) return;
    DeviceLog.write(
      'station',
      'availability targets=${targets.length} '
          'onAir=${counts[YtmLiveAvailability.onAir]} '
          'offAir=${counts[YtmLiveAvailability.offAir]} '
          'unknown=${counts[YtmLiveAvailability.unknown]} '
          'cancelled=${token.isCancelled}',
    );
    _publish();
  }

  /// Stops a running [refresh]. Answers already received are kept.
  void stopRefresh() {
    _refreshToken?.cancel('stopped');
    _refreshToken = null;
  }

  bool get _shouldSaveWork =>
      ref.read(effectiveLowPowerProvider) ||
      ref.read(devicePowerStateProvider).thermalLevel.isHot ||
      ref.read(playbackTargetProvider) != PlaybackTarget.phone;

  bool _isFresh(String videoId, DateTime now) {
    final known = _results[videoId];
    return known != null && now.difference(known.at) < resultTtl;
  }

  Future<YtmLiveAvailability> _request(
    String videoId,
    CancelToken? cancelToken,
  ) async {
    try {
      return await ref
              .read(ytmLiveAvailabilityApiProvider)
              ?.checkLiveAvailability(videoId, cancelToken: cancelToken) ??
          YtmLiveAvailability.unknown;
    } catch (_) {
      return YtmLiveAvailability.unknown;
    }
  }

  void _remember(String videoId, YtmLiveAvailability result) {
    if (result == YtmLiveAvailability.unknown) return;
    _results[videoId] = (
      offAir: result == YtmLiveAvailability.offAir,
      at: clock(),
    );
  }

  /// An expired result hides nothing, so that a station whose check stays
  /// unclear comes back.
  void _publish() {
    final now = clock();
    final offAir = {
      for (final entry in _results.entries)
        if (entry.value.offAir && _isFresh(entry.key, now)) entry.key,
    };
    if (!setEquals(offAir, state)) state = offAir;
  }
}

final stationAvailabilityProvider =
    NotifierProvider<StationAvailabilityNotifier, Set<String>>(
      StationAvailabilityNotifier.new,
    );
