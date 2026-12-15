import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../data/ytm_innertube_client.dart';
import '../../domain/ytm_models.dart';
import 'ytm_providers.dart';

/// アーティスト画面の新曲・注目カードを 10 分間記憶するキャッシュ。
///
/// - 空の結果も記憶する（無いアーティストへ何度も問い合わせない）
/// - 失敗（通信エラー・タイムアウト等）は記憶せず空リストを返す
/// - 同じ browseId の同時取得は 1 回の問い合わせを共有する
/// - 共有取得自体は呼び出し元のキャンセルで止めない
class ArtistHighlightsCache {
  ArtistHighlightsCache({
    required this.client,
    DateTime Function()? clock,
    this.ttl = const Duration(minutes: 10),
  }) : _clock = clock ?? DateTime.now;

  final YtmApiClient client;
  final DateTime Function() _clock;
  final Duration ttl;

  final Map<String, _HighlightCacheEntry> _cache = {};
  final Map<String, Future<List<YtmArtistHighlight>>> _inFlight = {};

  /// [browseId] の新曲・注目カードを返す。
  Future<List<YtmArtistHighlight>> fetch(String browseId) {
    final key = browseId.trim();
    if (key.isEmpty) return Future.value(const []);

    final cached = _cache[key];
    if (cached != null && _clock().difference(cached.fetchedAt) < ttl) {
      return Future.value(cached.items);
    }

    final running = _inFlight[key];
    if (running != null) {
      return running;
    }

    final future = _fetchAndCache(key);
    _inFlight[key] = future;
    return future;
  }

  Future<List<YtmArtistHighlight>> _fetchAndCache(String key) async {
    try {
      final items = List<YtmArtistHighlight>.unmodifiable(
        await client.fetchArtistHighlights(key),
      );
      _cache[key] = _HighlightCacheEntry(items: items, fetchedAt: _clock());
      return items;
    } catch (e) {
      DeviceLog.write('artist', 'highlights failed kind=${e.runtimeType}');
      return const [];
    } finally {
      _inFlight.remove(key);
    }
  }
}

class _HighlightCacheEntry {
  const _HighlightCacheEntry({required this.items, required this.fetchedAt});

  final List<YtmArtistHighlight> items;
  final DateTime fetchedAt;
}

/// アプリ全体で 1 つのアーティスト新曲カードキャッシュプロバイダ。
final artistHighlightsProvider = Provider<ArtistHighlightsCache>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return ArtistHighlightsCache(client: client);
});
