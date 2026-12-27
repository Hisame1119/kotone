import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';

import '../../ytm/data/ytm_playback_stream_api.dart';
import '../../ytm/domain/ytm_models.dart';

/// How a playback stream URL was obtained, for latency diagnostics.
enum StreamAcquisitionOrigin { prefetch, coalesced, network, offline, override }

/// Outcome returned when foreground playback checks the prefetch manager.
class StreamPrefetchLookup {
  const StreamPrefetchLookup.miss()
    : cachedStream = null,
      promotedAttempt = null,
      origin = null;

  const StreamPrefetchLookup.hit(YtmStreamInfo this.cachedStream)
    : promotedAttempt = null,
      origin = StreamAcquisitionOrigin.prefetch;

  const StreamPrefetchLookup.promoted(
    Future<YtmStreamAttempt?> this.promotedAttempt,
  ) : cachedStream = null,
      origin = StreamAcquisitionOrigin.coalesced;

  final YtmStreamInfo? cachedStream;
  final Future<YtmStreamAttempt?>? promotedAttempt;
  final StreamAcquisitionOrigin? origin;

  bool get isHit => cachedStream != null;
  bool get isPromoted => promotedAttempt != null;
}

class _PrefetchJob {
  _PrefetchJob({
    required this.videoId,
    required this.allowPremium,
    required this.scopeKey,
    required this.token,
    required this.future,
  });

  final String videoId;
  final bool allowPremium;
  final String scopeKey;
  final CancelToken token;
  final Future<YtmStreamAttempt?> future;
  bool promotedToForeground = false;
}

/// Manages safe, cancellable next-track audio stream URL prefetching (#229).
///
/// Key invariants:
/// - Bounded LRU cache ([maxEntries]) keyed by `(videoId, allowPremium)` within
///   the current [scopeKey] (account + effective audio quality).
/// - Cached entries are only reused when `expiresAt` is known and at least
///   [minRemainingValidity] remains.
/// - At most one background prefetch job runs at a time.
/// - When foreground playback requests the same `(videoId, allowPremium)` while
///   a prefetch is in flight, ownership is **promoted (detached)** to the
///   foreground acquisition so later background prefetch cancellations (queue
///   change, thermal/low-power, offline) never abort foreground playback, while
///   foreground cancellation still cancels the underlying [CancelToken].
/// - HTTP 429 ([YtmStreamFailure.rateLimited]) triggers a [rateLimitCooldown]
///   that immediately cancels any unpromoted prefetch and suppresses new ones.
class StreamPrefetchManager {
  StreamPrefetchManager({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const int maxEntries = 6;
  static const Duration minRemainingValidity = Duration(minutes: 5);
  static const Duration rateLimitCooldown = Duration(minutes: 10);

  final DateTime Function() _clock;
  final LinkedHashMap<String, YtmStreamInfo> _cache =
      LinkedHashMap<String, YtmStreamInfo>();

  String _scopeKey = '';
  DateTime? _rateLimitedUntil;
  _PrefetchJob? _activeJob;

  static String _entryKey(String videoId, {required bool allowPremium}) =>
      '$videoId|${allowPremium ? '1' : '0'}';

  /// Current active (unpromoted) prefetch video ID, if any.
  String? get activePrefetchVideoId => _activeJob?.videoId;

  /// Whether a background (unpromoted) prefetch is currently running.
  bool get hasActivePrefetch => _activeJob != null;

  /// Number of entries currently held in cache.
  int get cacheLength => _cache.length;

  /// Updates the auth/quality scope. When it changes, all cached URLs and any
  /// unpromoted in-flight prefetch are cleared immediately.
  void setScope(String scopeKey) {
    if (_scopeKey == scopeKey) return;
    _scopeKey = scopeKey;
    clear();
  }

  /// Whether prefetching is currently suppressed due to a recent HTTP 429.
  bool get isRateLimited {
    final until = _rateLimitedUntil;
    if (until == null) return false;
    if (!_clock().isBefore(until)) {
      _rateLimitedUntil = null;
      return false;
    }
    return true;
  }

  /// Records an HTTP 429 rate-limit response, cancelling any unpromoted
  /// prefetch and suppressing new prefetches for [rateLimitCooldown].
  void recordRateLimited() {
    _rateLimitedUntil = _clock().add(rateLimitCooldown);
    cancelActive('rate-limited');
  }

  /// Whether [info] has a known expiry with at least [minRemainingValidity]
  /// remaining.
  bool isFresh(YtmStreamInfo info) {
    final expiresAt = info.expiresAt;
    return expiresAt != null &&
        expiresAt.difference(_clock()) >= minRemainingValidity;
  }

  /// Returns a fresh cached stream for [videoId] / [allowPremium], evicting
  /// expired entries on lookup.
  YtmStreamInfo? getFresh(String videoId, {required bool allowPremium}) {
    final key = _entryKey(videoId, allowPremium: allowPremium);
    final info = _cache[key];
    if (info == null) return null;
    if (!isFresh(info)) {
      _cache.remove(key);
      return null;
    }
    // Refresh LRU recency.
    _cache.remove(key);
    _cache[key] = info;
    return info;
  }

  /// Stores [info] in the bounded LRU cache if fresh and matching [scopeKey].
  void put(
    String videoId,
    YtmStreamInfo info, {
    required bool allowPremium,
    String? scopeKey,
  }) {
    if (scopeKey != null && scopeKey != _scopeKey) return;
    if (!isFresh(info)) return;
    final key = _entryKey(videoId, allowPremium: allowPremium);
    _cache.remove(key);
    _cache[key] = info;
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Evicts all cached entries for [videoId] (both premium and anonymous).
  void invalidate(String videoId) {
    _cache.remove(_entryKey(videoId, allowPremium: true));
    _cache.remove(_entryKey(videoId, allowPremium: false));
  }

  /// Cancels any unpromoted in-flight prefetch and empties the cache.
  void clear() {
    cancelActive('cleared');
    _cache.clear();
  }

  /// Cancels the currently running unpromoted prefetch, if any.
  /// Promoted foreground jobs are already detached and are unaffected.
  void cancelActive([String reason = 'prefetch cancelled']) {
    final job = _activeJob;
    if (job == null) return;
    _activeJob = null;
    if (!job.promotedToForeground && !job.token.isCancelled) {
      job.token.cancel(reason);
    }
  }

  /// Starts prefetching [videoId] in the background if not already cached,
  /// in-flight for the same key, or rate-limited.
  ///
  /// Returns `true` if a new background prefetch was started.
  bool startPrefetch({
    required String videoId,
    required bool allowPremium,
    required Future<YtmStreamAttempt?> Function(CancelToken token) resolve,
    void Function(YtmStreamAttempt? attempt)? onCompleted,
  }) {
    if (videoId.trim().isEmpty || isRateLimited) return false;
    if (getFresh(videoId, allowPremium: allowPremium) != null) {
      // Already cached; cancel any stale prefetch for a different track.
      if (_activeJob != null &&
          (_activeJob!.videoId != videoId ||
              _activeJob!.allowPremium != allowPremium)) {
        cancelActive('target already cached');
      }
      return false;
    }
    final existing = _activeJob;
    if (existing != null) {
      if (existing.videoId == videoId &&
          existing.allowPremium == allowPremium &&
          existing.scopeKey == _scopeKey &&
          !existing.token.isCancelled) {
        return false;
      }
      cancelActive('superseded by next target');
    }

    final scopeAtStart = _scopeKey;
    final token = CancelToken();
    final completer = Completer<YtmStreamAttempt?>();
    late final _PrefetchJob job;
    job = _PrefetchJob(
      videoId: videoId,
      allowPremium: allowPremium,
      scopeKey: scopeAtStart,
      token: token,
      future: completer.future,
    );
    _activeJob = job;

    unawaited(() async {
      YtmStreamAttempt? attempt;
      try {
        attempt = await resolve(token);
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || token.isCancelled) {
          attempt = null;
        } else {
          attempt = YtmStreamAttempt.fromError(e);
        }
      } catch (e) {
        attempt = token.isCancelled ? null : YtmStreamAttempt.fromError(e);
      } finally {
        if (identical(_activeJob, job)) {
          _activeJob = null;
        }
      }

      if (attempt?.failure == YtmStreamFailure.rateLimited) {
        recordRateLimited();
      } else if (attempt?.stream != null &&
          !token.isCancelled &&
          scopeAtStart == _scopeKey) {
        put(
          videoId,
          attempt!.stream!,
          allowPremium: allowPremium,
          scopeKey: scopeAtStart,
        );
      }

      if (!completer.isCompleted) {
        completer.complete(attempt);
      }
      onCompleted?.call(attempt);
    }());
    return true;
  }

  /// Checks for a fresh cached stream or promotes a matching in-flight prefetch
  /// to foreground ownership.
  ///
  /// Any non-matching in-flight prefetch is cancelled immediately so it cannot
  /// contend with foreground playback (e.g. inside `PremiumStreamResolver`).
  /// When [allowReuse] is `false` (retries, resuming, anonymous-only recovery),
  /// any unpromoted prefetch is cancelled and [StreamPrefetchLookup.miss] is
  /// returned.
  StreamPrefetchLookup takeOrJoin({
    required String videoId,
    required bool allowPremium,
    required Future<void> foregroundCancelled,
    bool allowReuse = true,
  }) {
    if (!allowReuse) {
      cancelActive('foreground priority');
      return const StreamPrefetchLookup.miss();
    }

    final cached = getFresh(videoId, allowPremium: allowPremium);
    if (cached != null) {
      // Cancel any unrelated background prefetch while foreground loads.
      if (_activeJob != null && _activeJob!.videoId != videoId) {
        cancelActive('foreground priority');
      }
      return StreamPrefetchLookup.hit(cached);
    }

    final job = _activeJob;
    if (job != null &&
        job.videoId == videoId &&
        job.allowPremium == allowPremium &&
        job.scopeKey == _scopeKey &&
        !job.token.isCancelled) {
      // Promote ownership to foreground: detach from _activeJob so background
      // prefetch cancellations can no longer abort this request.
      _activeJob = null;
      job.promotedToForeground = true;
      unawaited(
        foregroundCancelled.then((_) {
          if (!job.token.isCancelled) {
            job.token.cancel('foreground cancelled');
          }
        }),
      );
      return StreamPrefetchLookup.promoted(
        Future.any<YtmStreamAttempt?>([
          job.future,
          foregroundCancelled.then((_) => null),
        ]),
      );
    }

    // Different track or stale prefetch: cancel immediately to yield bandwidth
    // and PremiumStreamResolver's serial queue to foreground playback.
    cancelActive('foreground priority');
    return const StreamPrefetchLookup.miss();
  }
}
