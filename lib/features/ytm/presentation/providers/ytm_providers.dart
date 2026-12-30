import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/dio_provider.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../auth/domain/auth_models.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../data/quick_access_hidden_store.dart';
import '../../data/ytm_feed_cache_store.dart';
import '../../data/ytm_innertube_client.dart';
import '../../data/ytm_live_chat_api.dart';
import '../../data/ytm_live_availability_api.dart';
import '../../data/ytm_live_stream_api.dart';
import '../../data/ytm_playlist_api.dart';
import '../../data/ytm_podcast_api.dart';
import '../../data/ytm_quick_access_store.dart';
import '../../data/ytm_url_resolve_api.dart';
import '../../data/ytm_video_api.dart';
import '../../domain/ytm_episode_models.dart';
import '../../domain/ytm_models.dart';
import '../../../downloads/data/offline_media_store_provider.dart';
import '../../../downloads/presentation/providers/duration_backfill_providers.dart';
import '../../../player/domain/duration_resolution.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/audio_quality_provider.dart';
import 'quick_access_hidden_provider.dart';

/// 端末ストレージへの YTM フィード永続キャッシュプロバイダ。
final ytmFeedCacheStoreProvider = Provider<YtmFeedCacheStore>((_) {
  return YtmFeedCacheStore();
});

/// 端末ストレージへのクイックアクセス（3×3 ピン止め）永続ストアプロバイダ。
final ytmQuickAccessStoreProvider = Provider<YtmQuickAccessStore>((_) {
  return YtmQuickAccessStore();
});

/// YouTube Music InnerTube API クライアントプロバイダ。
final ytmInnerTubeClientProvider = Provider<YtmApiClient>((ref) {
  final dio = ref.watch(dioProvider);
  final client = YtmInnerTubeClient(
    dio: dio,
    credentialsProvider: () => ref.read(authControllerProvider).credentials,
    // 音質設定の保存値読み込みが済むまでは高音質として扱わない
    // （保存値 normal でも初期値 high の間に Premium 経路が走る競合対策）。
    // Web 版では常に標準音質とする。
    highQualityAudioProvider: () =>
        !isWebRuntime &&
        ref.read(audioQualityProvider.notifier).isEffectivelyHighQuality,
  );
  // ログイン確認後と高音質への切替時に、Premium 経路を先行初期化する。
  // warmUp 自体も実効判定を通るため、読み込み前は no-op になる。
  ref.listen(authControllerProvider.select((s) => s.isSignedIn), (prev, next) {
    if (next) client.warmUpPremiumAudio();
  });
  ref.listen(authControllerProvider.select((s) => s.feedCacheScope), (
    prev,
    next,
  ) {
    if (prev != null && prev != next) {
      client.clearPairingCache();
    }
  });
  ref.listen(audioQualityProvider, (prev, next) {
    if (ref.read(audioQualityProvider.notifier).isEffectivelyHighQuality) {
      client.warmUpPremiumAudio();
    }
  });
  // 起動時点でログイン済みなら即ウォームアップする（実効判定が通る場合のみ）。
  if (ref.read(authControllerProvider).isSignedIn) {
    client.warmUpPremiumAudio();
  }
  // 保存値が high の場合は読み込み完了時に state が変化せずリスナーが
  // 発火しないため、読み込み完了を別途受けてウォームアップする。
  unawaited(
    ref.read(audioQualityProvider.notifier).whenLoaded.then((_) {
      if (!ref.mounted) return;
      if (ref.read(authControllerProvider).isSignedIn) {
        client.warmUpPremiumAudio();
      }
    }),
  );
  ref.onDispose(client.dispose);
  return client;
});

abstract class _CachedFeedNotifier<T> extends AsyncNotifier<List<T>> {
  int _generation = 0;

  String get feedKey;

  bool get requiresAuth => false;

  Future<List<T>> fetchRemote(YtmApiClient client);

  Future<List<T>?> loadFromCache(YtmFeedCacheStore store, String scope);

  Future<void> saveToCache(
    YtmFeedCacheStore store,
    String scope,
    List<T> items,
  );

  @override
  Future<List<T>> build() async {
    final gen = ++_generation;
    final authReady = ref.watch(
      authControllerProvider.select((s) => !s.isLoading),
    );
    final scope = ref.watch(
      authControllerProvider.select((s) => s.feedCacheScope),
    );
    final signedIn = ref.watch(
      authControllerProvider.select((s) => s.isSignedIn),
    );
    ref.watch(authControllerProvider.select((s) => s.feedRevision));
    final client = ref.watch(ytmInnerTubeClientProvider);
    final cacheStore = ref.watch(ytmFeedCacheStoreProvider);

    if (!authReady) {
      // 認証読み込み完了時は authReady 変化で build() が自動再実行される
      return Completer<List<T>>().future;
    }

    return _loadWithAuth(
      client: client,
      cacheStore: cacheStore,
      scope: scope,
      signedIn: signedIn,
      gen: gen,
    );
  }

  /// リモート取得が成功した直後に呼ばれるフック（既定は何もしない）。
  void onRemoteFetched(List<T> items) {}

  Future<List<T>> _loadWithAuth({
    required YtmApiClient client,
    required YtmFeedCacheStore cacheStore,
    required String scope,
    required bool signedIn,
    required int gen,
  }) async {
    if (requiresAuth && !signedIn) {
      return const [];
    }

    final cached = await loadFromCache(cacheStore, scope);
    if (!ref.mounted || gen != _generation) {
      return cached ?? const [];
    }

    if (cached != null && cached.isNotEmpty) {
      unawaited(
        _revalidateSilently(
          client: client,
          cacheStore: cacheStore,
          scope: scope,
          previous: cached,
          gen: gen,
        ),
      );
      return cached;
    }

    final fresh = await fetchRemote(client);
    if (!ref.mounted || gen != _generation) {
      return fresh;
    }
    onRemoteFetched(fresh);
    unawaited(saveToCache(cacheStore, scope, fresh));
    return fresh;
  }

  Future<void> _revalidateSilently({
    required YtmApiClient client,
    required YtmFeedCacheStore cacheStore,
    required String scope,
    required List<T> previous,
    required int gen,
  }) async {
    try {
      final fresh = await fetchRemote(client);
      if (!ref.mounted || gen != _generation) return;
      onRemoteFetched(fresh);
      unawaited(saveToCache(cacheStore, scope, fresh));
      if (!listEquals(previous, fresh)) {
        state = AsyncData(fresh);
      }
    } catch (_) {
      // オフラインや一時的エラー時はキャッシュ表示を維持する
    }
  }

  /// キャッシュを経由せず最新データを再取得してストレージへ保存する。
  Future<void> refresh() async {
    final gen = ++_generation;
    final YtmAuthState authState;
    if (ref.read(authControllerProvider).isLoading) {
      authState = await ref
          .read(authControllerProvider.notifier)
          .ensureInitialized();
      if (!ref.mounted || gen != _generation) return;
    } else {
      authState = ref.read(authControllerProvider);
    }

    if (requiresAuth && !authState.isSignedIn) {
      state = const AsyncData([]);
      return;
    }

    final client = ref.read(ytmInnerTubeClientProvider);
    final cacheStore = ref.read(ytmFeedCacheStoreProvider);
    final hadValue = state.hasValue;
    if (!hadValue) {
      state = const AsyncLoading();
    }

    try {
      final fresh = await fetchRemote(client);
      if (!ref.mounted || gen != _generation) return;
      onRemoteFetched(fresh);
      await saveToCache(cacheStore, authState.feedCacheScope, fresh);
      if (!ref.mounted || gen != _generation) return;
      state = AsyncData(fresh);
    } catch (e, st) {
      if (!ref.mounted || gen != _generation) return;
      if (!hadValue) {
        state = AsyncError(e, st);
      }
    }
  }
}

class YtmHomeShelvesNotifier extends _CachedFeedNotifier<YtmShelf> {
  @override
  String get feedKey => 'home';

  @override
  Future<List<YtmShelf>> fetchRemote(YtmApiClient client) {
    if (client is YtmInnerTubeClient) {
      unawaited(client.warmUpPlayerVisitorData());
    }
    return client.fetchHome();
  }

  @override
  void onRemoteFetched(List<YtmShelf> items) {
    unawaited(
      ref.read(ytmQuickAccessPinsProvider.notifier).syncFromRemoteItems([
        for (final s in items) ...s.items,
      ]),
    );
  }

  @override
  Future<List<YtmShelf>?> loadFromCache(
    YtmFeedCacheStore store,
    String scope,
  ) => store.loadShelves(scope, feedKey);

  @override
  Future<void> saveToCache(
    YtmFeedCacheStore store,
    String scope,
    List<YtmShelf> items,
  ) => store.saveShelves(scope, feedKey, items);
}

class YtmExploreShelvesNotifier extends _CachedFeedNotifier<YtmShelf> {
  @override
  String get feedKey => 'explore';

  @override
  Future<List<YtmShelf>> fetchRemote(YtmApiClient client) =>
      client.fetchExplore();

  @override
  Future<List<YtmShelf>?> loadFromCache(
    YtmFeedCacheStore store,
    String scope,
  ) => store.loadShelves(scope, feedKey);

  @override
  Future<void> saveToCache(
    YtmFeedCacheStore store,
    String scope,
    List<YtmShelf> items,
  ) => store.saveShelves(scope, feedKey, items);
}

class YtmAccountLibraryNotifier extends _CachedFeedNotifier<YtmShelf> {
  @override
  String get feedKey => 'library';

  @override
  bool get requiresAuth => true;

  @override
  Future<List<YtmShelf>> fetchRemote(YtmApiClient client) =>
      client.fetchLibrary();

  @override
  void onRemoteFetched(List<YtmShelf> items) {
    unawaited(
      ref.read(ytmQuickAccessPinsProvider.notifier).syncFromRemoteItems([
        for (final s in items) ...s.items,
      ]),
    );
  }

  @override
  Future<List<YtmShelf>?> loadFromCache(
    YtmFeedCacheStore store,
    String scope,
  ) => store.loadShelves(scope, feedKey);

  @override
  Future<void> saveToCache(
    YtmFeedCacheStore store,
    String scope,
    List<YtmShelf> items,
  ) => store.saveShelves(scope, feedKey, items);
}

class YtmAccountLikedSongsNotifier extends _CachedFeedNotifier<YtmTrack> {
  @override
  String get feedKey => 'liked';

  @override
  bool get requiresAuth => true;

  @override
  Future<List<YtmTrack>> fetchRemote(YtmApiClient client) =>
      client.fetchLikedSongs();

  @override
  void onRemoteFetched(List<YtmTrack> items) {
    // アカウント側で付けたいいねをローカルのいいね表示へ取り込む。
    ref
        .read(playerControllerProvider.notifier)
        .mergeRemoteLikedVideoIds(items.map((track) => track.videoId));
  }

  @override
  Future<List<YtmTrack>?> loadFromCache(
    YtmFeedCacheStore store,
    String scope,
  ) => store.loadTracks(scope, feedKey);

  @override
  Future<void> saveToCache(
    YtmFeedCacheStore store,
    String scope,
    List<YtmTrack> items,
  ) => store.saveTracks(scope, feedKey, items);
}

/// Home フィード棚一覧プロバイダ（認証同期待機＋永続キャッシュ SWR）。
final ytmHomeShelvesProvider =
    AsyncNotifierProvider<YtmHomeShelvesNotifier, List<YtmShelf>>(
      YtmHomeShelvesNotifier.new,
    );

/// Explore フィード棚一覧プロバイダ（永続キャッシュ SWR）。
final ytmExploreShelvesProvider =
    AsyncNotifierProvider<YtmExploreShelvesNotifier, List<YtmShelf>>(
      YtmExploreShelvesNotifier.new,
    );

/// サインイン中アカウントのライブラリ棚一覧プロバイダ（永続キャッシュ SWR）。
final ytmAccountLibraryProvider =
    AsyncNotifierProvider<YtmAccountLibraryNotifier, List<YtmShelf>>(
      YtmAccountLibraryNotifier.new,
    );

/// サインイン中アカウントの高評価した曲一覧プロバイダ（永続キャッシュ SWR）。
final ytmAccountLikedSongsProvider =
    AsyncNotifierProvider<YtmAccountLikedSongsNotifier, List<YtmTrack>>(
      YtmAccountLikedSongsNotifier.new,
    );

/// A pin taken out locally, with what is needed to put it back.
typedef DetachedPin = ({
  YtmTrack track,
  int index,
  String scope,
  String? pinToken,
  String? unpinToken,
});

class YtmQuickAccessPinsNotifier extends AsyncNotifier<List<YtmTrack>> {
  final Map<String, ({String? pinToken, String? unpinToken})> _tokenCache = {};
  final Set<String> _confirmedServerPinnedKeys = {};
  int _generation = 0;

  @override
  Future<List<YtmTrack>> build() async {
    _generation++;
    final gen = _generation;
    final authReady = ref.watch(
      authControllerProvider.select((s) => !s.isLoading),
    );
    final scope = ref.watch(
      authControllerProvider.select((s) => s.feedCacheScope),
    );
    _tokenCache.clear();
    _confirmedServerPinnedKeys.clear();
    // ダウンロード記録の追加・補完で、ピンの尺を掃除し直す。
    ref.listen(downloadedRecordsRevisionProvider, (_, _) {
      scheduleMicrotask(() {
        if (ref.mounted) unawaited(_recleanPins());
      });
    });
    if (!authReady) {
      return Completer<List<YtmTrack>>().future;
    }
    final store = ref.read(ytmQuickAccessStoreProvider);
    final pins = await store.loadPins(scope);
    final cleaned = await _cleanPinDurations(pins);
    if (!trackListsEqual(cleaned, pins) &&
        ref.mounted &&
        gen == _generation &&
        ref.read(authControllerProvider).feedCacheScope == scope) {
      await store.savePins(scope, cleaned);
    }
    _publishPinPriority(cleaned);
    return cleaned;
  }

  /// ピンの尺を、ダウンロード記録と照合できる曲だけ記録側へ上書きする。
  /// 記録が読めない環境ではピンをそのまま返す。
  Future<List<YtmTrack>> _cleanPinDurations(List<YtmTrack> pins) async {
    if (pins.isEmpty) return pins;
    try {
      final records = await ref.read(offlineMediaStoreProvider).listRecords();
      return applyRecordDurations(pins, {
        for (final record in records)
          record.videoId: resolveDuration(
            recordDurationMs: record.durationMs,
            recordDurationSeconds: record.track.durationSeconds,
            allowEntryFallback: false,
          ),
      });
    } catch (_) {
      return pins;
    }
  }

  /// メタデータ補完の優先対象としてピンの曲 ID を公開する。
  void _publishPinPriority(List<YtmTrack> pins) {
    try {
      ref.read(durationBackfillPriorityProvider.notifier).setPinIds([
        for (final t in pins) t.videoId,
      ]);
    } catch (_) {}
  }

  Future<void> _recleanPins() async {
    final current = state.asData?.value;
    if (current == null) return;
    final gen = _generation;
    final scope = ref.read(authControllerProvider).feedCacheScope;
    final cleaned = await _cleanPinDurations(current);
    if (!ref.mounted ||
        gen != _generation ||
        ref.read(authControllerProvider).feedCacheScope != scope ||
        !identical(state.asData?.value, current)) {
      return;
    }
    if (!trackListsEqual(cleaned, current)) {
      state = AsyncData(List<YtmTrack>.unmodifiable(cleaned));
      await ref.read(ytmQuickAccessStoreProvider).savePins(scope, cleaned);
    }
    _publishPinPriority(cleaned);
  }

  bool isPinned(YtmTrack track) {
    final current = state.asData?.value ?? const <YtmTrack>[];
    final key = quickAccessTrackKey(track);
    return current.any((t) => quickAccessTrackKey(t) == key);
  }

  /// ホーム・ライブラリの応答に含まれるサーバー側のピン留め状態とトークンを同期する。
  Future<void> syncFromRemoteItems(Iterable<YtmTrack> remoteItems) async {
    final auth = ref.read(authControllerProvider);
    if (!auth.isSignedIn) return;

    var serverPinned = <YtmTrack>[];
    final serverUnpinned = <YtmTrack>[];
    final serverPinnedKeys = <String>{};
    final serverUnpinnedKeys = <String>{};

    for (final item in remoteItems) {
      final key = quickAccessTrackKey(item);
      if (item.hasPinFeedbackTokens) {
        _tokenCache[key] = (
          pinToken: item.pinFeedbackToken,
          unpinToken: item.unpinFeedbackToken,
        );
      }
      if (item.isPinned) {
        if (serverPinnedKeys.add(key)) {
          serverPinned.add(item);
        }
      } else if (item.hasPinFeedbackTokens) {
        serverUnpinnedKeys.add(key);
        serverUnpinned.add(item);
      }
    }

    if (serverPinned.isEmpty && serverUnpinnedKeys.isEmpty) return;

    final gen = _generation;
    final scope = auth.feedCacheScope;
    final store = ref.read(ytmQuickAccessStoreProvider);
    // An answer from before "Not interested" must not pin the item again.
    final stale = await ref
        .read(quickAccessHiddenProvider.notifier)
        .onServerPins(pinned: serverPinned, unpinned: serverUnpinned);
    if (!ref.mounted) return;
    serverPinned = [
      for (final item in serverPinned)
        if (!stale.contains(quickAccessHiddenKey(item))) item,
    ];
    final current = List<YtmTrack>.from(
      state.asData?.value ?? await store.loadPins(scope),
    );
    if (!ref.mounted ||
        gen != _generation ||
        ref.read(authControllerProvider).feedCacheScope != scope) {
      return;
    }

    final serverPinnedByKey = <String, YtmTrack>{
      for (final item in serverPinned) quickAccessTrackKey(item): item,
    };
    for (final key in serverUnpinnedKeys) {
      if (!serverPinnedByKey.containsKey(key)) {
        _confirmedServerPinnedKeys.remove(key);
      }
    }
    _confirmedServerPinnedKeys.addAll(serverPinnedByKey.keys);

    final merged = <YtmTrack>[];
    final seen = <String>{};
    for (final item in current) {
      if (merged.length >= YtmQuickAccessStore.maxPinnedItems) break;
      final key = quickAccessTrackKey(item);
      final refreshed = serverPinnedByKey[key];
      if (refreshed == null && serverUnpinnedKeys.contains(key)) continue;
      if (seen.add(key)) {
        merged.add(refreshed ?? item);
      }
    }
    for (final item in serverPinned) {
      final key = quickAccessTrackKey(item);
      if (seen.contains(key)) continue;
      if (merged.length >= YtmQuickAccessStore.maxPinnedItems) {
        var evictIndex = merged.indexWhere((existing) {
          final existingKey = quickAccessTrackKey(existing);
          return !serverPinnedByKey.containsKey(existingKey) &&
              !_confirmedServerPinnedKeys.contains(existingKey);
        });
        if (evictIndex < 0) {
          evictIndex = merged.indexWhere(
            (existing) =>
                !serverPinnedByKey.containsKey(quickAccessTrackKey(existing)),
          );
        }
        if (evictIndex < 0) break;
        seen.remove(quickAccessTrackKey(merged.removeAt(evictIndex)));
      }
      if (seen.add(key)) {
        merged.add(item);
      }
    }

    final cleaned = await _cleanPinDurations(merged);
    if (!ref.mounted ||
        gen != _generation ||
        ref.read(authControllerProvider).feedCacheScope != scope) {
      return;
    }
    state = AsyncData(List<YtmTrack>.unmodifiable(cleaned));
    await store.savePins(scope, cleaned);
    _publishPinPriority(cleaned);
  }

  /// Takes the pin of [track] out on this device only. Null when not pinned.
  Future<DetachedPin?> detachPin(YtmTrack track) async {
    final gen = _generation;
    final scope = ref.read(authControllerProvider).feedCacheScope;
    final store = ref.read(ytmQuickAccessStoreProvider);
    final current = List<YtmTrack>.from(
      state.asData?.value ?? await store.loadPins(scope),
    );
    if (!ref.mounted || gen != _generation) return null;
    final key = quickAccessTrackKey(track);
    final index = current.indexWhere((t) => quickAccessTrackKey(t) == key);
    if (index < 0) return null;
    final pinned = current.removeAt(index);
    _confirmedServerPinnedKeys.remove(key);
    final cached = _tokenCache[key];
    state = AsyncData(List<YtmTrack>.unmodifiable(current));
    await store.savePins(scope, current);
    _publishPinPriority(current);
    return (
      track: pinned,
      index: index,
      scope: scope,
      pinToken:
          track.pinFeedbackToken ?? pinned.pinFeedbackToken ?? cached?.pinToken,
      unpinToken:
          track.unpinFeedbackToken ??
          pinned.unpinFeedbackToken ??
          cached?.unpinToken,
    );
  }

  /// Undoes [detachPin], keeping other changes made since.
  Future<void> reattachPin(DetachedPin pin) async {
    if (ref.read(authControllerProvider).feedCacheScope != pin.scope) return;
    final current = List<YtmTrack>.from(state.asData?.value ?? const []);
    final key = quickAccessTrackKey(pin.track);
    if (current.any((t) => quickAccessTrackKey(t) == key)) return;
    current.insert(pin.index.clamp(0, current.length), pin.track);
    while (current.length > YtmQuickAccessStore.maxPinnedItems) {
      current.removeLast();
    }
    state = AsyncData(List<YtmTrack>.unmodifiable(current));
    await ref.read(ytmQuickAccessStoreProvider).savePins(pin.scope, current);
    _publishPinPriority(current);
  }

  /// 削除したプレイリストなど、[browseId] のピンを外す（無ければ何もしない）。
  Future<void> unpinBrowseId(String browseId) async {
    final scope = ref.read(authControllerProvider).feedCacheScope;
    final store = ref.read(ytmQuickAccessStoreProvider);
    final current = List<YtmTrack>.from(
      state.asData?.value ?? await store.loadPins(scope),
    );
    if (!ref.mounted) return;
    final before = current.length;
    final removedKeys = <String>[];
    current.removeWhere((t) {
      if (t.browseId != browseId) return false;
      removedKeys.add(quickAccessTrackKey(t));
      return true;
    });
    if (current.length == before) return;
    _confirmedServerPinnedKeys.removeAll(removedKeys);
    final cleaned = await _cleanPinDurations(current);
    if (!ref.mounted) return;
    state = AsyncData(List<YtmTrack>.unmodifiable(cleaned));
    await store.savePins(scope, cleaned);
    _publishPinPriority(cleaned);
  }

  /// ピン止め状態を切り替え、上限 9 枠を超えた場合は最も古いピンを押し出して保存する。
  /// ログイン中で対象に YTM 同期用の feedbackToken があればサーバーへも同期する。
  Future<bool> togglePin(YtmTrack track) async {
    final gen = _generation;
    final auth = ref.read(authControllerProvider);
    final scope = auth.feedCacheScope;
    final store = ref.read(ytmQuickAccessStoreProvider);
    final previous = List<YtmTrack>.from(
      state.asData?.value ?? await store.loadPins(scope),
    );
    if (!ref.mounted ||
        gen != _generation ||
        ref.read(authControllerProvider).feedCacheScope != scope) {
      return false;
    }

    final current = List<YtmTrack>.from(previous);
    final targetKey = quickAccessTrackKey(track);
    final existingIdx = current.indexWhere(
      (t) => quickAccessTrackKey(t) == targetKey,
    );
    final wasPinned = existingIdx >= 0;
    final nowPinned = !wasPinned;
    // Episodes can no longer be pinned, only unpinned (#159).
    if (nowPinned && track.isEpisode) return false;
    final hidden = ref.read(quickAccessHiddenProvider.notifier);
    final pinnedAtMs = hidden.clock().millisecondsSinceEpoch;

    final cachedTokens = _tokenCache[targetKey];
    final pinToken = track.pinFeedbackToken ?? cachedTokens?.pinToken;
    final unpinToken = track.unpinFeedbackToken ?? cachedTokens?.unpinToken;
    if (pinToken != null || unpinToken != null) {
      _tokenCache[targetKey] = (pinToken: pinToken, unpinToken: unpinToken);
    }

    if (existingIdx >= 0) {
      current.removeAt(existingIdx);
    } else {
      if (current.length >= YtmQuickAccessStore.maxPinnedItems) {
        current.removeAt(0);
      }
      current.add(
        track.copyWith(
          isPinned: true,
          pinFeedbackToken: pinToken,
          unpinFeedbackToken: unpinToken,
        ),
      );
    }

    final cleaned = await _cleanPinDurations(current);
    if (!ref.mounted ||
        gen != _generation ||
        ref.read(authControllerProvider).feedCacheScope != scope) {
      return false;
    }
    state = AsyncData(List<YtmTrack>.unmodifiable(cleaned));
    await store.savePins(scope, cleaned);
    _publishPinPriority(cleaned);

    final feedbackToken = nowPinned ? pinToken : unpinToken;
    if (auth.isSignedIn && feedbackToken != null && feedbackToken.isNotEmpty) {
      Future<void> rollbackSingleItem() async {
        if (!ref.mounted ||
            gen != _generation ||
            ref.read(authControllerProvider).feedCacheScope != scope) {
          return;
        }
        final latest = List<YtmTrack>.from(
          state.asData?.value ?? const <YtmTrack>[],
        );
        if (wasPinned) {
          if (!latest.any((t) => quickAccessTrackKey(t) == targetKey)) {
            if (latest.length >= YtmQuickAccessStore.maxPinnedItems) {
              latest.removeAt(0);
            }
            latest.add(
              track.copyWith(
                isPinned: true,
                pinFeedbackToken: pinToken,
                unpinFeedbackToken: unpinToken,
              ),
            );
          }
        } else {
          latest.removeWhere((t) => quickAccessTrackKey(t) == targetKey);
        }
        final cleanedLatest = await _cleanPinDurations(latest);
        if (!ref.mounted ||
            gen != _generation ||
            ref.read(authControllerProvider).feedCacheScope != scope) {
          return;
        }
        state = AsyncData(List<YtmTrack>.unmodifiable(cleanedLatest));
        await store.savePins(scope, cleanedLatest);
        _publishPinPriority(cleanedLatest);
      }

      try {
        final ok = await ref
            .read(ytmInnerTubeClientProvider)
            .sendFeedback(feedbackToken);
        if (!ok) {
          DeviceLog.write('pin', 'sync rejected nowPinned=$nowPinned');
          await rollbackSingleItem();
          return wasPinned;
        }
      } catch (e) {
        DeviceLog.write('pin', 'sync failed kind=${e.runtimeType}');
        await rollbackSingleItem();
        return wasPinned;
      }
    }

    if (!nowPinned &&
        ref.mounted &&
        gen == _generation &&
        ref.read(authControllerProvider).feedCacheScope == scope) {
      _confirmedServerPinnedKeys.remove(targetKey);
    }
    if (nowPinned &&
        ref.mounted &&
        ref.read(authControllerProvider).feedCacheScope == scope) {
      unawaited(hidden.onPinned(track, atMs: pinnedAtMs));
    }
    return nowPinned;
  }
}

/// ホーム最上部 3×3 クイックアクセスのピン止め楽曲一覧プロバイダ。
final ytmQuickAccessPinsProvider =
    AsyncNotifierProvider<YtmQuickAccessPinsNotifier, List<YtmTrack>>(
      YtmQuickAccessPinsNotifier.new,
    );

/// プレイリストの作成・編集（本体のクライアントが対応していなければ常に失敗）。
final ytmPlaylistApiProvider = Provider<YtmPlaylistApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmPlaylistApi ? client as YtmPlaylistApi : null;
});

/// Episode pages and shows (null when the client does not support them).
final ytmPodcastApiProvider = Provider<YtmPodcastApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmPodcastApi ? client as YtmPodcastApi : null;
});

/// Changes made here to "Episodes to watch later", by video ID.
///
/// Lists, the detail page, and menus read this first so they agree without
/// reloading. It is discarded when the account changes.
class SavedEpisodesNotifier extends Notifier<Map<String, bool>> {
  final Set<String> _inFlight = {};
  int _generation = 0;

  @override
  Map<String, bool> build() {
    ref.watch(authControllerProvider.select((s) => s.feedCacheScope));
    _generation++;
    _inFlight.clear();
    return const {};
  }

  /// Saves or removes an episode.
  ///
  /// Without [known], saving looks the episode up first, so an already saved
  /// one is not sent again and a played one can be marked unplayed. Nothing is
  /// sent, and [EpisodeSaveResult.ignored] is returned, when a change for the
  /// same episode is still running or the account changes meanwhile.
  Future<EpisodeSaveResult> setSaved(
    YtmTrack track, {
    required bool saved,
    YtmEpisode? known,
  }) async {
    final api = ref.read(ytmPodcastApiProvider);
    if (api == null) return EpisodeSaveResult.failed;
    final videoId = track.videoId;
    if (!_inFlight.add(videoId)) return EpisodeSaveResult.ignored;
    final generation = _generation;
    bool isStale() => !ref.mounted || generation != _generation;
    final previous = state[videoId];
    state = {...state, videoId: saved};
    try {
      var episode = known;
      final detailId = track.episodeDetailBrowseId;
      if (episode == null && saved && detailId != null) {
        episode = (await api.fetchEpisode(detailId)).episode;
        if (isStale()) return EpisodeSaveResult.ignored;
        if (episode.isSavedForLater) return EpisodeSaveResult.done;
      }
      await api.setEpisodeSavedForLater(
        videoId,
        saved: saved,
        markUnplayedToken: episode?.markUnplayedToken,
      );
      return isStale() ? EpisodeSaveResult.ignored : EpisodeSaveResult.done;
    } catch (e) {
      DeviceLog.write('episode', 'save failed kind=${e.runtimeType}');
      if (isStale()) return EpisodeSaveResult.ignored;
      final restored = {...state}..remove(videoId);
      if (previous != null) restored[videoId] = previous;
      state = restored;
      return EpisodeSaveResult.failed;
    } finally {
      if (generation == _generation) _inFlight.remove(videoId);
    }
  }
}

/// Outcome of a change to "Episodes to watch later".
enum EpisodeSaveResult { done, failed, ignored }

final savedEpisodesProvider =
    NotifierProvider<SavedEpisodesNotifier, Map<String, bool>>(
      SavedEpisodesNotifier.new,
    );

/// ライブ配信（ステーション）の音源解決（本体のクライアントが対応していなければ null）。
final ytmLiveStreamApiProvider = Provider<YtmLiveStreamApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmLiveStreamApi ? client as YtmLiveStreamApi : null;
});

/// Tells ended live streams from temporary failures (null when the client does
/// not support it).
final ytmLiveAvailabilityApiProvider = Provider<YtmLiveAvailabilityApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmLiveAvailabilityApi
      ? client as YtmLiveAvailabilityApi
      : null;
});

/// Song/MV pairing API provider (null when the active client does not support it).
final ytmPairingApiProvider = Provider<YtmPairingApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmPairingApi ? client as YtmPairingApi : null;
});

/// VOD/live video stream API provider (null when the active client does not support it).
final ytmVideoStreamApiProvider = Provider<YtmVideoStreamApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmVideoStreamApi ? client as YtmVideoStreamApi : null;
});

/// Read-only live chat API provider (null when the active client does not support it).
final ytmLiveChatApiProvider = Provider<YtmLiveChatApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmLiveChatApi ? client as YtmLiveChatApi : null;
});

/// URL resolution API provider for handles and `OLAK5uy_` lists (null when unsupported).
final ytmUrlResolveApiProvider = Provider<YtmUrlResolveApi?>((ref) {
  final client = ref.watch(ytmInnerTubeClientProvider);
  return client is YtmUrlResolveApi ? client as YtmUrlResolveApi : null;
});

/// このアプリで作ったプレイリスト（`VL` の無い ID）。空のプレイリストは公式が
/// 編集できる見出しを返さないため、作った直後の編集・削除の判定に使う。
class YtmCreatedPlaylistsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String playlistId) => state = {...state, playlistId};

  void remove(String playlistId) => state = {...state}..remove(playlistId);
}

final ytmCreatedPlaylistsProvider =
    NotifierProvider<YtmCreatedPlaylistsNotifier, Set<String>>(
      YtmCreatedPlaylistsNotifier.new,
    );
