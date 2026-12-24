import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/diagnostics/device_log.dart';
import '../../lyrics/domain/lyrics_models.dart';
import '../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../player/presentation/providers/player_providers.dart';
import '../../settings/presentation/providers/autoplay_provider.dart';
import '../../settings/presentation/providers/general_settings_provider.dart';
import '../../ytm/domain/ytm_models.dart';
import '../../ytm/presentation/providers/ytm_providers.dart';
import '../data/cast_audio_backend.dart';
import '../data/cast_link.dart';
import '../domain/cast_models.dart';
import 'cast_providers.dart';

/// Keeps the TV supplied with the next songs, lyrics and the sleep timer while
/// casting. The phone cannot send anything once it is locked, so everything is
/// handed over as early as possible.
class CastQueueSync {
  CastQueueSync(this._ref, this._link, this._tv);

  /// Queue edits often come in bursts.
  static const Duration _debounce = Duration(milliseconds: 300);

  /// Checks for addresses that are about to expire.
  static const Duration _refreshInterval = Duration(minutes: 5);

  /// Characters per lyrics message. A Cast message is limited to 64 KB and one
  /// character can take up to three bytes.
  static const int _chunkChars = 16000;

  final Ref _ref;
  final CastLink _link;
  final CastAudioBackend _tv;

  final _listeners = <ProviderSubscription<Object?>>[];
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _debounceTimer;
  Timer? _refreshTimer;
  int _serial = 0;
  int _rev = 0;
  bool _running = false;
  List<CastItem> _items = const [];
  String? _sentList;

  /// Lyrics and timing already on the TV, by item key.
  final Map<String, LyricsDocument> _sentLyrics = {};
  final Map<String, int> _sentOffsets = {};

  void start() {
    if (_running) return;
    _running = true;
    _subs
      ..add(_tv.loads.listen((_) => _onSongChanged(loaded: true)))
      ..add(_tv.itemChanges.listen((_) => _onSongChanged(loaded: false)));
    final player = playerControllerProvider;
    _listeners
      ..add(
        _ref.listen(
          player.select(
            (s) => (
              s.queue,
              s.currentIndex,
              s.repeatMode,
              s.shuffle,
              s.autoplayTracks,
              s.sleepTimerAtTrackEnd,
            ),
          ),
          (_, _) => _schedule(),
        ),
      )
      ..add(_ref.listen(autoplayProvider, (_, _) => _schedule()))
      ..add(_ref.listen(hideExplicitProvider, (_, _) => _schedule()))
      ..add(
        _ref.listen(
          player.select((s) => (s.lyricsOutcome, s.isLoadingLyrics)),
          (_, _) => unawaited(_sendCurrentLyrics()),
        ),
      )
      ..add(
        _ref.listen(
          lyricsSettingsProvider.select(
            (s) => (s.effectiveOffsetMs, s.globalOffsetMs, s.activeTrackKey),
          ),
          (_, _) => unawaited(_sendOffsets()),
        ),
      )
      ..add(
        _ref.listen(
          player.select((s) => s.sleepTimerEndsAt),
          (_, _) => _sendSleep(),
        ),
      );
    _refreshTimer = Timer.periodic(_refreshInterval, (_) => _schedule());
    _sendSleep();
  }

  void stop() {
    if (!_running) return;
    _running = false;
    _serial++;
    _debounceTimer?.cancel();
    _refreshTimer?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    for (final sub in _listeners) {
      sub.close();
    }
    _listeners.clear();
    _forget();
    _items = const [];
  }

  /// Sends everything again, for example after the connection came back.
  void resend() {
    if (!_running) return;
    _forget();
    _sendSleep();
    unawaited(_sendCurrentLyrics());
    _schedule();
  }

  void _forget() {
    _sentList = null;
    _sentLyrics.clear();
    _sentOffsets.clear();
  }

  void _onSongChanged({required bool loaded}) {
    if (loaded) _forget();
    unawaited(_sendCurrentLyrics());
    _schedule();
  }

  void _sendSleep() {
    final endsAt = _ref.read(playerControllerProvider).sleepTimerEndsAt;
    final left = endsAt?.difference(DateTime.now()).inMilliseconds;
    unawaited(
      _link.send({
        'type': 'sleep',
        'ms': left == null || left < 0 ? null : left,
      }),
    );
  }

  void _schedule() {
    if (!_running) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounce, () => unawaited(_run()));
  }

  bool _isStale(int serial) =>
      !_running || serial != _serial || _tv.currentItem == null;

  Future<void> _run() async {
    final serial = ++_serial;
    if (_isStale(serial)) return;
    final plan = _ref
        .read(playerControllerProvider.notifier)
        .castUpcoming(castMaxUpcoming);
    final cache = _ref.read(castStreamCacheProvider);
    final reusable = [
      for (final item in _items)
        if (item.key != _tv.currentItem?.key &&
            item.stream != null &&
            cache.isFresh(item.stream!))
          item,
    ];
    final items = <CastItem>[];
    var lookedUp = false;
    for (final track in plan.tracks) {
      final at = reusable.indexWhere((i) => i.track.videoId == track.videoId);
      if (at >= 0) {
        items.add(reusable.removeAt(at));
        continue;
      }
      if (!lookedUp) {
        // Take removed songs off the TV before the slow lookups.
        lookedUp = true;
        await _sendList(items, loop: plan.loop);
        if (_isStale(serial)) return;
      }
      final item = await _resolve(track);
      if (_isStale(serial)) return;
      if (item == null) break;
      items.add(item);
      await _sendList(items, loop: plan.loop);
      if (_isStale(serial)) return;
    }
    await _sendList(items, loop: plan.loop);
    for (final item in items) {
      if (_isStale(serial)) return;
      await _sendUpcomingLyrics(item, serial);
    }
  }

  Future<CastItem?> _resolve(YtmTrack track) async {
    final cache = _ref.read(castStreamCacheProvider);
    try {
      final stream =
          cache.fresh(track.videoId) ??
          await _ref
              .read(ytmInnerTubeClientProvider)
              .resolveAudioStream(track.videoId, track: track);
      if (stream == null || !cache.isFresh(stream)) return null;
      final source = CastSource.of(stream);
      if (source == null) return null;
      cache.put(track.videoId, stream);
      return CastItem(
        key: CastAudioBackend.newKey(),
        track: track,
        source: source,
        stream: stream,
      );
    } catch (e) {
      DeviceLog.write('cast', 'next song failed kind=${e.runtimeType}');
      return null;
    }
  }

  Future<void> _sendList(List<CastItem> items, {required bool loop}) async {
    _items = [...items];
    final current = _tv.currentItem?.key;
    final signature = '$current|$loop|${items.map((i) => i.key).join(',')}';
    if (signature == _sentList) return;
    // The TV drops lyrics of songs that are not on the list.
    final keep = {current, for (final i in items) i.key};
    _sentLyrics.removeWhere((key, _) => !keep.contains(key));
    _sentOffsets.removeWhere((key, _) => !keep.contains(key));
    if (await _tv.setUpcoming(items, loop: loop)) {
      _sentList = signature;
      DeviceLog.write('cast', 'upcoming count=${items.length} loop=$loop');
    }
  }

  Future<void> _sendCurrentLyrics() async {
    final item = _tv.currentItem;
    final player = _ref.read(playerControllerProvider);
    if (!_running ||
        item == null ||
        player.isLoadingLyrics ||
        player.currentTrack?.videoId != item.track.videoId) {
      return;
    }
    final document = player.lyricsOutcome?.document;
    if (document == null) return;
    final settings = _ref.read(lyricsSettingsProvider);
    await _sendLyrics(item, document, settings.effectiveOffsetMs);
  }

  Future<void> _sendUpcomingLyrics(CastItem item, int serial) async {
    if (_sentLyrics.containsKey(item.key)) return;
    try {
      final outcome = await _ref
          .read(playerControllerProvider.notifier)
          .fetchLyricsForCast(item.track);
      final offset = await _upcomingOffset(item);
      if (_isStale(serial) || _sentLyrics.containsKey(item.key)) return;
      await _sendLyrics(item, outcome.document, offset);
    } catch (e) {
      DeviceLog.write('cast', 'next lyrics failed kind=${e.runtimeType}');
    }
  }

  Future<int> _upcomingOffset(CastItem item) async {
    final own = await _ref
        .read(lyricsOffsetStoreProvider)
        .loadOffsetMs(item.track.videoId);
    final global = _ref.read(lyricsSettingsProvider).globalOffsetMs;
    return (own + global).clamp(
      LyricsSettingsState.minEffectiveOffsetMs,
      LyricsSettingsState.maxEffectiveOffsetMs,
    );
  }

  Future<void> _sendOffsets() async {
    final current = _tv.currentItem;
    if (!_running || current == null) return;
    final settings = _ref.read(lyricsSettingsProvider);
    if (settings.activeTrackKey == current.track.videoId) {
      await _sendOffset(current.key, settings.effectiveOffsetMs);
    }
    for (final item in [..._items]) {
      if (item.key == current.key) continue;
      await _sendOffset(item.key, await _upcomingOffset(item));
    }
  }

  Future<void> _sendOffset(String key, int offsetMs) async {
    if (!_sentLyrics.containsKey(key) || _sentOffsets[key] == offsetMs) return;
    _sentOffsets[key] = offsetMs;
    await _link.send({'type': 'offset', 'key': key, 'ms': offsetMs});
  }

  Future<void> _sendLyrics(
    CastItem item,
    LyricsDocument document,
    int offsetMs,
  ) async {
    if (_sentLyrics[item.key] == document) {
      return _sendOffset(item.key, offsetMs);
    }
    _sentLyrics[item.key] = document;
    _sentOffsets[item.key] = offsetMs;
    final data = jsonEncode(
      castLyricsPayload(
        document,
        videoId: item.track.videoId,
        offsetMs: offsetMs,
      ),
    );
    final rev = ++_rev;
    final count = (data.length / _chunkChars).ceil();
    for (var i = 0; i < count; i++) {
      final start = i * _chunkChars;
      final end = start + _chunkChars;
      final sent = await _link.send({
        'type': 'lyrics',
        'key': item.key,
        'rev': rev,
        'i': i,
        'n': count,
        'data': data.substring(start, end < data.length ? end : data.length),
      });
      if (!sent) {
        _sentLyrics.remove(item.key);
        return;
      }
    }
  }
}

/// Lyrics in the form `cast_receiver/protocol.js` reads. The timing is the one
/// the phone uses, so `defaultOffsetMs` of the document is left out here too.
Map<String, Object?> castLyricsPayload(
  LyricsDocument document, {
  required String videoId,
  required int offsetMs,
}) {
  final credit = document.attribution;
  final withWords = document.syncLevel == LyricsSyncLevel.syllable;
  return {
    'sync': switch (document.syncLevel) {
      LyricsSyncLevel.syllable => 'word',
      LyricsSyncLevel.line => 'line',
      _ => 'none',
    },
    'offset': offsetMs,
    'source': document.source.displayName,
    'submitter': ?credit?.submitterDisplayName,
    'link': ?credit?.creditUrl(videoId: videoId),
    'lines': [
      if (document.syncLevel.isSynced)
        for (final line in document.lines)
          {
            's': line.startMs,
            'e': line.endMs,
            't': line.text,
            if (withWords)
              'w': [
                for (final w in line.spans)
                  {'t': w.displayText, 's': w.startMs, 'e': w.endMs},
              ],
          },
    ],
  };
}

final castQueueSyncProvider = Provider<CastQueueSync>((ref) {
  final sync = CastQueueSync(
    ref,
    ref.watch(castLinkProvider),
    ref.watch(castAudioBackendProvider)!,
  );
  ref.onDispose(sync.stop);
  return sync;
});
