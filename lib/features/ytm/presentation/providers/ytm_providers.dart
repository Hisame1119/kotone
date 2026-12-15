import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/dio_provider.dart';
import '../../../auth/domain/auth_models.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../data/ytm_feed_cache_store.dart';
import '../../data/ytm_innertube_client.dart';
import '../../data/ytm_playlist_api.dart';
import '../../data/ytm_quick_access_store.dart';
import '../../domain/ytm_models.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../settings/presentation/providers/audio_quality_provider.dart';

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
    highQualityAudioProvider: () =>
        ref.read(audioQualityProvider.notifier).isEffectivelyHighQuality,
  );
  // ログイン確認後と高音質への切替時に、Premium 経路を先行初期化する。
  // warmUp 自体も実効判定を通るため、読み込み前は no-op になる。
  ref.listen(authControllerProvider.select((s) => s.isSignedIn), (prev, next) {
    if (next) client.warmUpPremiumAudio();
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
  Future<List<YtmShelf>> fetchRemote(YtmApiClient client) => client.fetchHome();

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

class YtmQuickAccessPinsNotifier extends AsyncNotifier<List<YtmTrack>> {
  @override
  Future<List<YtmTrack>> build() async {
    final authReady = ref.watch(
      authControllerProvider.select((s) => !s.isLoading),
    );
    final scope = ref.watch(
      authControllerProvider.select((s) => s.feedCacheScope),
    );
    if (!authReady) {
      return Completer<List<YtmTrack>>().future;
    }
    return ref.read(ytmQuickAccessStoreProvider).loadPins(scope);
  }

  bool isPinned(YtmTrack track) {
    final current = state.asData?.value ?? const <YtmTrack>[];
    final key = quickAccessTrackKey(track);
    return current.any((t) => quickAccessTrackKey(t) == key);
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
    current.removeWhere((t) => t.browseId == browseId);
    if (current.length == before) return;
    state = AsyncData(List<YtmTrack>.unmodifiable(current));
    await store.savePins(scope, current);
  }

  /// ピン止め状態を切り替え、上限 9 枠を超えた場合は最も古いピンを押し出して保存する。
  Future<bool> togglePin(YtmTrack track) async {
    final scope = ref.read(authControllerProvider).feedCacheScope;
    final store = ref.read(ytmQuickAccessStoreProvider);
    final current = List<YtmTrack>.from(
      state.asData?.value ?? await store.loadPins(scope),
    );
    if (!ref.mounted) return false;

    final targetKey = quickAccessTrackKey(track);
    final existingIdx = current.indexWhere(
      (t) => quickAccessTrackKey(t) == targetKey,
    );
    late final bool nowPinned;
    if (existingIdx >= 0) {
      current.removeAt(existingIdx);
      nowPinned = false;
    } else {
      if (current.length >= YtmQuickAccessStore.maxPinnedItems) {
        current.removeAt(0);
      }
      current.add(track);
      nowPinned = true;
    }

    state = AsyncData(List<YtmTrack>.unmodifiable(current));
    await store.savePins(scope, current);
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
