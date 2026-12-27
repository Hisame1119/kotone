import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

/// 必要な関数だけを実装した偽の API（それ以外は呼ばれない）。
class _Api implements YtmApiClient {
  List<YtmTrack> likedSongs = const [];
  List<YtmShelf> libraryShelves = const [];
  Map<String, List<YtmTrack>> browseTracks = const {};
  List<YtmTrack>? playbackHistory;
  bool likedFails = false;
  bool libraryFails = false;
  bool historyFails = false;
  final Set<String> browseFails = {};
  Completer<void>? likedGate;
  Completer<void>? libraryGate;
  Completer<void>? historyGate;
  Completer<void>? browseGate;
  int likedCalls = 0;
  int libraryCalls = 0;
  int historyCalls = 0;
  final List<String> fetchedBrowseIds = [];

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://rr1.googlevideo.com/audio/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 200,
  );

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async {
    historyCalls++;
    final gate = historyGate;
    if (gate != null) await gate.future;
    if (historyFails) throw StateError('history failed');
    return playbackHistory;
  }

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async {
    likedCalls++;
    final gate = likedGate;
    if (gate != null) await gate.future;
    if (likedFails) throw StateError('liked failed');
    return likedSongs;
  }

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    libraryCalls++;
    final gate = libraryGate;
    if (gate != null) await gate.future;
    if (libraryFails) throw StateError('library failed');
    return libraryShelves;
  }

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async {
    fetchedBrowseIds.add(browseId);
    final gate = browseGate;
    if (gate != null) await gate.future;
    if (browseFails.contains(browseId)) {
      throw StateError('browse failed $browseId');
    }
    return browseTracks[browseId] ?? const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 取得の偽物。音声・画像の URL ごとに止めたり失敗させたりできる。
class _Fetcher {
  final Map<String, Completer<void>> gates = {};
  final Set<String> failing = {};
  final List<String> requested = [];

  Future<({Uint8List bytes, String? contentType})> call(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    requested.add(url);
    for (final entry in gates.entries) {
      if (url.contains(entry.key)) await entry.value.future;
    }
    if (cancelToken?.isCancelled ?? false) {
      throw DioException(
        requestOptions: RequestOptions(path: url),
        type: DioExceptionType.cancel,
      );
    }
    if (failing.any(url.contains)) throw StateError('failed $url');
    final isImage = url.contains('img.example');
    return (
      bytes: Uint8List.fromList([1, 2, 3]),
      contentType: isImage ? 'image/jpeg' : 'audio/mp4',
    );
  }
}

/// Store whose track deletion can be held.
class _GatedDeleteStore extends InMemoryOfflineMediaStore {
  Completer<void>? deleteGate;
  bool deleteEntered = false;

  @override
  Future<void> deleteTrack(String videoId) async {
    deleteEntered = true;
    await deleteGate?.future;
    await super.deleteTrack(videoId);
  }
}

YtmTrack _t(String id) => YtmTrack(
  videoId: id,
  title: 'Song $id',
  artist: 'Artist',
  durationSeconds: 180,
  artworkUrl: 'https://img.example/$id.jpg',
);

final _cookieCreds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 16),
);

final _serverCreds = YtmAuthCredentials(
  rawCookie: '',
  sapisid: '',
  savedAt: DateTime.utc(2026, 12, 16),
  isServerManaged: true,
);

class _TestAuth extends AuthController {
  _TestAuth(this.initial);
  final YtmAuthState initial;

  @override
  YtmAuthState build() => initial;

  void setAuth(YtmAuthState next) => state = next;
}

ProviderContainer _container(
  InMemoryOfflineMediaStore store,
  _Api api,
  _Fetcher fetcher, {
  YtmAuthState? authState,
}) {
  // 作成と同時にコントローラーを作り、起動時の読み込みを始める
  final container = ProviderContainer(
    overrides: [
      authControllerProvider.overrideWith(
        () => _TestAuth(authState ?? YtmAuthState(credentials: _cookieCreds)),
      ),
      offlineMediaStoreProvider.overrideWithValue(store),
      ytmInnerTubeClientProvider.overrideWithValue(api),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: const [], missCacheTtl: Duration.zero),
      ),
      downloadBytesFetcherProvider.overrideWithValue(fetcher.call),
    ],
  );
  container.read(downloadControllerProvider);
  return container;
}

Future<void> _settle([int ms = 60]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

DownloadController _dl(ProviderContainer c) =>
    c.read(downloadControllerProvider.notifier);

DownloadsState _state(ProviderContainer c) =>
    c.read(downloadControllerProvider);

_TestAuth _auth(ProviderContainer c) =>
    c.read(authControllerProvider.notifier) as _TestAuth;

/// ライブラリのまとまり項目を作る。
YtmTrack _col(String browseId, {String? title}) => YtmTrack(
  videoId: '',
  title: title ?? 'Collection $browseId',
  artist: 'Me',
  browseId: browseId,
  itemType: YtmItemType.playlist,
);

List<YtmShelf> _shelves(List<YtmTrack> items) => [
  YtmShelf(title: 'Library', items: items),
];

Future<void> _enableSmart(ProviderContainer c, {int maxTracks = 20}) async {
  await _dl(c).setSmartDownloadsEnabled(true, maxTracks: maxTracks);
  await _settle(250);
}

Future<void> _save(
  ProviderContainer c,
  String id,
  List<String> trackIds, {
  String title = 'Collection',
}) => _dl(c).saveCollection(
  id: id,
  title: title,
  isPlaylist: true,
  tracks: [for (final t in trackIds) _t(t)],
  artworkUrl: 'https://img.example/col_$id.jpg',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('mergeCollectionTracks follows the online order and keeps saved '
      'tracks removed online at the end', () {
    final current = DownloadedCollectionRecord.withTracks(
      id: 'VLPL',
      title: 'P',
      isPlaylist: true,
      tracks: [_t('a'), _t('b'), _t('c'), _t('x')],
      downloadedAt: DateTime.utc(2026),
    );
    final merged = mergeCollectionTracks(
      current: current,
      online: [_t('d'), _t('c'), _t('a'), _t('a')],
      // a・b・x は保存済み、c は未保存
      keep: (id) => {'a', 'b', 'x'}.contains(id),
    );
    // 本家の順（重複は除く）→ 本家から消えた保存済みの曲（記録の順）
    expect(merged.map((t) => t.videoId), ['d', 'c', 'a', 'b', 'x']);

    // 本家にまた現れたら本家の位置へ戻る
    final again = mergeCollectionTracks(
      current: current.copyWith(tracks: merged),
      online: [_t('b'), _t('d')],
      keep: (id) => {'a', 'b', 'x'}.contains(id),
    );
    expect(again.map((t) => t.videoId), ['b', 'd', 'a', 'x']);
  });

  test('deleteCollection keeps tracks owned by other collections, smart '
      'downloads and single saves, and cancels pending saves', () async {
    final store = InMemoryOfflineMediaStore();
    final api = _Api()..likedSongs = [_t('t1')];
    final fetcher = _Fetcher();
    final c = _container(store, api, fetcher);
    addTearDown(c.dispose);
    await _settle();

    await _save(c, 'A', ['t1', 't2', 't3']);
    await _save(c, 'B', ['t3', 't4']);
    await _settle(120);
    // t2 は 1 曲だけでも保存した（保存済みでも単曲の印が付く）
    await _dl(c).downloadTrack(_t('t2'));
    // t1 はスマートダウンロード（Offline Mix）にも入る
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(120);
    expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
      't1',
    ]);
    expect(_state(c).standaloneTrackIds, {'t2'});

    await _dl(c).deleteCollection('A');
    await _settle();
    final s = _state(c);
    expect(s.collections.containsKey('A'), isFalse);
    expect(s.isDownloaded('t1'), isTrue, reason: 'スマートにも入っている');
    expect(s.isDownloaded('t2'), isTrue, reason: '単曲でも保存した');
    expect(s.isDownloaded('t3'), isTrue, reason: 'B にも入っている');
    expect(s.isDownloaded('t4'), isTrue);

    // まとまりで保存中の曲を単曲でも保存した場合も残る
    fetcher.gates['q1.m4a'] = Completer<void>();
    await _save(c, 'D', ['q1', 'q2', 'q3']);
    await _settle();
    expect(_state(c).isDownloading('q2'), isTrue);
    await _dl(c).downloadTrack(_t('q2'));
    expect(_state(c).standaloneTrackIds, contains('q2'));
    // 保存中（q1）・待機中（q3）の曲は取り消される
    await _dl(c).deleteCollection('D');
    fetcher.gates['q1.m4a']!.complete();
    await _settle(150);
    final after = _state(c);
    expect(after.collections.containsKey('D'), isFalse);
    expect(after.isDownloaded('q1'), isFalse);
    expect(after.isDownloading('q1'), isFalse);
    expect(after.isDownloaded('q3'), isFalse);
    expect(after.isDownloading('q3'), isFalse);
    expect(after.isDownloaded('q2') || after.isDownloading('q2'), isTrue);
  });

  test('deleteSmartCollection removes only that collection, keeps shared, '
      'manual and single-saved tracks, and excludes it from refresh', () async {
    final store = InMemoryOfflineMediaStore();
    final api = _Api()
      ..likedSongs = [_t('s1'), _t('s2'), _t('s3')]
      ..libraryShelves = _shelves([_col('VLPL_X')])
      ..browseTracks = {
        'VLPL_X': [_t('s3'), _t('s4')],
      };
    final c = _container(store, api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();

    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(200);
    expect(_state(c).smartOwnedTrackIds, {'s1', 's2', 's3', 's4'});
    expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
      's1',
      's2',
      's3',
    ]);
    expect(_state(c).collections['VLPL_X']?.trackIds, ['s3', 's4']);
    // s1 を単曲で、s2 を手動のまとまりで保存し直す
    await _dl(c).downloadTrack(_t('s1'));
    await _save(c, 'M', ['s2']);
    await _settle();

    await _dl(c).deleteSmartCollection(smartOfflineMixCollectionId);
    await _settle();
    final s = _state(c);
    expect(s.collections.containsKey(smartOfflineMixCollectionId), isFalse);
    expect(s.collections['VLPL_X']?.isSmart, isTrue, reason: '他のまとまりは残る');
    expect(s.isDownloaded('s1'), isTrue, reason: '単曲保存');
    expect(s.isDownloaded('s2'), isTrue, reason: '手動のまとまり');
    expect(s.isDownloaded('s3'), isTrue, reason: '共通曲');
    expect(s.isDownloaded('s4'), isTrue);
    expect(s.smartSettings.enabled, isTrue, reason: '設定は変えない');
    expect(s.smartExcludedCollectionIds, contains(smartOfflineMixCollectionId));

    // 次回更新でも復活しない
    await _dl(c).refreshSmartDownloads();
    await _settle(120);
    expect(
      _state(c).collections.containsKey(smartOfflineMixCollectionId),
      isFalse,
    );

    // 無効化→有効化で除外が消え、再び対象になる
    await _dl(c).setSmartDownloadsEnabled(false);
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(200);
    expect(_state(c).smartExcludedCollectionIds, isEmpty);
    expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
      's1',
      's2',
      's3',
    ]);
  });

  test('manual collections with track metadata survive failed or cancelled '
      'saves and can still be opened', () async {
    final store = InMemoryOfflineMediaStore();
    final fetcher = _Fetcher()..failing.addAll(['f1.m4a', 'f2.m4a']);
    final c = _container(store, _Api(), fetcher);
    addTearDown(c.dispose);
    await _settle();

    await _save(c, 'F', ['f1', 'f2']);
    await _settle(150);
    expect(_state(c).isDownloaded('f1'), isFalse);
    expect(_state(c).collections['F']?.trackIds, ['f1', 'f2']);

    fetcher.gates['g1.m4a'] = Completer<void>();
    await _save(c, 'G', ['g1']);
    await _settle();
    _dl(c).cancelDownload('g1');
    fetcher.gates['g1.m4a']!.complete();
    await _settle();
    expect(_state(c).collections['G']?.tracks.map((t) => t.title), ['Song g1']);
  });

  test('updateCollectionTracks merges online changes and rejects stale '
      'revisions so deleted or re-saved records are not overwritten', () async {
    final store = InMemoryOfflineMediaStore();
    final fetcher = _Fetcher()..failing.add('b.m4a');
    final c = _container(store, _Api(), fetcher);
    addTearDown(c.dispose);
    await _settle();

    await _save(c, 'P', ['a', 'b', 'c']);
    await _settle(150);
    final rev = _state(c).collections['P']!.revision;

    final updated = await _dl(c)
        .updateCollectionTracks('P', [_t('d'), _t('c')], baseRevision: rev);
    // b（未保存）は本家から消えたので除く。a（保存済み）は末尾に残る
    expect(updated?.trackIds, ['d', 'c', 'a']);
    expect(_state(c).collections['P']!.revision, rev + 1);

    // 古い revision での更新は拒否
    final stale = await _dl(c)
        .updateCollectionTracks('P', [_t('z')], baseRevision: rev);
    expect(stale, isNull);
    expect(_state(c).collections['P']!.trackIds, ['d', 'c', 'a']);

    // 読み込み中に保存し直した → 更新は拒否され、保存し直した内容のまま
    final base = _state(c).collections['P']!.revision;
    await _save(c, 'P', ['a', 'c']);
    expect(
      await _dl(c).updateCollectionTracks('P', [_t('y')], baseRevision: base),
      isNull,
    );
    expect(_state(c).collections['P']!.trackIds, ['a', 'c']);

    // 読み込み中に削除した → 記録は戻らない
    final base2 = _state(c).collections['P']!.revision;
    await _dl(c).deleteCollection('P');
    expect(
      await _dl(c).updateCollectionTracks('P', [_t('a')], baseRevision: base2),
      isNull,
    );
    expect(_state(c).collections.containsKey('P'), isFalse);
    await _settle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('download_collections_v1'), isNull);
  });

  test('smart refresh does not bring back records deleted while it was '
      'fetching', () async {
    for (final clearAll in [false, true]) {
      SharedPreferences.setMockInitialValues({});
      final api = _Api()..likedSongs = [_t('l1')];
      final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
      await _settle();
      await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
      await _settle(150);
      expect(
        _state(c).collections.containsKey(smartOfflineMixCollectionId),
        isTrue,
      );

      api
        ..likedSongs = [_t('l1'), _t('l2')]
        ..likedGate = Completer<void>();
      final refresh = _dl(c).refreshSmartDownloads();
      await _settle();
      if (clearAll) {
        await _dl(c).clearAllDownloads();
      } else {
        await _dl(c).deleteSmartCollection(smartOfflineMixCollectionId);
      }
      api.likedGate!.complete();
      expect(await refresh, 0);
      await _settle();
      final s = _state(c);
      expect(
        s.collections.values.where((r) => r.isSmart),
        isEmpty,
        reason: 'clearAll=$clearAll',
      );
      expect(s.smartOwnedTrackIds, isEmpty);
      expect(s.isDownloading('l2'), isFalse);
      c.dispose();
    }
  });

  test('smart downloads do not add the library liked-music playlist again '
      'next to the liked songs group', () async {
    const likedMusic = YtmTrack(
      videoId: '',
      title: '高く評価した音楽',
      artist: '',
      browseId: 'VLLM',
      itemType: YtmItemType.playlist,
    );
    const other = YtmTrack(
      videoId: '',
      title: 'Other',
      artist: 'Me',
      browseId: 'VLPL_OTHER',
      itemType: YtmItemType.playlist,
    );
    final api = _Api()
      ..likedSongs = [_t('k1'), _t('k2')]
      ..libraryShelves = const [
        YtmShelf(title: 'Library', items: [likedMusic, other]),
      ]
      ..browseTracks = {
        'VLLM': [_t('k1'), _t('k2')],
        'VLPL_OTHER': [_t('o1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(150);
    final s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['k1', 'k2']);
    expect(s.collections.containsKey('VLLM'), isFalse);
    expect(s.collections['VLPL_OTHER']?.trackIds, ['o1']);
  });

  test('a liked-music smart group made by an older version is removed on '
      'the next smart refresh', () async {
    final old = DownloadedCollectionRecord.withTracks(
      id: 'VLLM',
      title: '高く評価した音楽',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('k1')],
      downloadedAt: DateTime.utc(2026),
    );
    SharedPreferences.setMockInitialValues({
      'download_collections_v1': jsonEncode([old.toJson()]),
    });
    final store = InMemoryOfflineMediaStore();
    await store.saveTrack(
      record: DownloadedTrackRecord(
        track: _t('k1'),
        mimeType: 'audio/mp4',
        audioSizeBytes: 3,
        downloadedAt: DateTime.utc(2026),
      ),
      audioBytes: Uint8List.fromList([1, 2, 3]),
    );
    final api = _Api()..likedSongs = [_t('k1')];
    final c = _container(store, api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    expect(_state(c).collections.containsKey('VLLM'), isTrue);
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(150);
    expect(_state(c).collections.containsKey('VLLM'), isFalse);
    expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
      'k1',
    ]);
  });

  test('smart refresh does not re-add a track deleted after it was '
      'chosen', () async {
    final api = _Api()..likedSongs = [_t('k1'), _t('k2')];
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(150);
    expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
      'k1',
      'k2',
    ]);

    // 高評価の曲を選んだ後（ライブラリの取得中）に k1 を削除する
    api.libraryGate = Completer<void>();
    final refresh = _dl(c).refreshSmartDownloads();
    await _settle();
    await _dl(c).deleteDownload('k1');
    api.libraryGate!.complete();
    await refresh;
    await _settle();
    final s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['k2']);
    expect(s.isDownloaded('k1') || s.isDownloading('k1'), isFalse);
  });

  test('smart refresh does not re-queue a new candidate removed while it '
      'was refreshing', () async {
    final api = _Api()..likedSongs = [_t('n1')];
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(150);

    // n2 はまだ保存していない新しい候補。選んだ後に削除（取り消し）される
    api
      ..likedSongs = [_t('n1'), _t('n2')]
      ..libraryGate = Completer<void>();
    final refresh = _dl(c).refreshSmartDownloads();
    await _settle();
    await _dl(c).deleteDownload('n2');
    api.libraryGate!.complete();
    await refresh;
    await _settle();
    final s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['n1']);
    expect(s.smartOwnedTrackIds.contains('n2'), isFalse);
    expect(s.isDownloaded('n2') || s.isDownloading('n2'), isFalse);
  });

  test('a delete issued before startup loading finishes is not undone by '
      'the load', () async {
    final record = DownloadedCollectionRecord.withTracks(
      id: 'VLPL_OLD',
      title: 'Old',
      isPlaylist: true,
      tracks: [_t('o1')],
      downloadedAt: DateTime.utc(2026),
    );
    SharedPreferences.setMockInitialValues({
      'download_collections_v1': jsonEncode([record.toJson()]),
    });
    final store = InMemoryOfflineMediaStore();
    await store.saveTrack(
      record: DownloadedTrackRecord(
        track: _t('o1'),
        mimeType: 'audio/mp4',
        audioSizeBytes: 3,
        downloadedAt: DateTime.utc(2026),
      ),
      audioBytes: Uint8List.fromList([1, 2, 3]),
    );
    final c = _container(store, _Api(), _Fetcher());
    addTearDown(c.dispose);
    // 読み込みが終わる前に削除する（順番待ちで読み込みの後に実行される）
    final delete = _dl(c).deleteCollection('VLPL_OLD');
    await delete;
    await _settle();
    expect(_state(c).isLoaded, isTrue);
    expect(_state(c).collections.containsKey('VLPL_OLD'), isFalse);
    expect(_state(c).isDownloaded('o1'), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('download_collections_v1'), isNull);
  });

  test('single saves are remembered across restarts and cleared by '
      'clearAllDownloads', () async {
    final store = InMemoryOfflineMediaStore();
    final c1 = _container(store, _Api(), _Fetcher());
    await _settle();
    await _dl(c1).downloadTrack(_t('one'));
    await _settle(120);
    expect(_state(c1).standaloneTrackIds, {'one'});
    c1.dispose();

    final c2 = _container(store, _Api(), _Fetcher());
    addTearDown(c2.dispose);
    _state(c2); // 作成して起動時の読み込みを始める
    await _settle();
    expect(_state(c2).isLoaded, isTrue);
    expect(_state(c2).standaloneTrackIds, {'one'});

    // 曲を削除すると単曲の印も外れる
    await _dl(c2).deleteDownload('one');
    expect(_state(c2).standaloneTrackIds, isEmpty);
    await _dl(c2).downloadTrack(_t('two'));
    await _settle(120);
    await _dl(c2).clearAllDownloads();
    expect(_state(c2).standaloneTrackIds, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('downloads_standalone_track_ids_v1'), isNull);
  });

  test('saving keeps track metadata, the collection image and thumbnails; '
      'deleting removes only unused images; clearAll removes all', () async {
    final store = InMemoryOfflineMediaStore();
    final c = _container(store, _Api(), _Fetcher());
    addTearDown(c.dispose);
    await _settle();

    await _save(c, 'A', ['i1', 'i2']);
    await _save(c, 'B', ['i2', 'i3']);
    await _settle(150);
    final s = _state(c);
    expect(s.collections['A']!.tracks.map((t) => t.title), [
      'Song i1',
      'Song i2',
    ]);
    for (final key in [
      'collection:A',
      'collection:B',
      'thumb:i1',
      'thumb:i2',
      'thumb:i3',
    ]) {
      expect(store.imageBytesFor(key), isNotNull, reason: key);
      expect(s.offlineImageUrls[key], isNotNull, reason: key);
    }
    expect(s.offlineCollectionImageUrlFor('A'), isNotNull);

    await _dl(c).deleteCollection('A');
    await _settle();
    expect(store.imageBytesFor('collection:A'), isNull);
    expect(store.imageBytesFor('thumb:i1'), isNull);
    expect(store.imageBytesFor('thumb:i2'), isNotNull, reason: 'B が使う');
    expect(store.imageBytesFor('collection:B'), isNotNull);

    await _dl(c).clearAllDownloads();
    expect(await store.listImageKeys(), isEmpty);
    expect(_state(c).offlineImageUrls, isEmpty);
  });

  test('images fetched after their collection was deleted are not kept, and '
      'smart downloads keep images too', () async {
    final store = InMemoryOfflineMediaStore();
    final fetcher = _Fetcher()..gates['img.example'] = Completer<void>();
    final api = _Api()..likedSongs = [_t('sm1')];
    final c = _container(store, api, fetcher);
    addTearDown(c.dispose);
    await _settle();

    await _save(c, 'A', ['r1']);
    await _settle();
    await _dl(c).deleteCollection('A');
    fetcher.gates['img.example']!.complete();
    await _settle(150);
    expect(await store.listImageKeys(), isEmpty);
    expect(_state(c).offlineImageUrls, isEmpty);

    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(150);
    expect(store.imageBytesFor('thumb:sm1'), isNotNull);
    // Offline Mix の見出しは生成タイル固定で、代表曲ジャケットは保存しない。
    expect(
      store.imageBytesFor('collection:$smartOfflineMixCollectionId'),
      isNull,
    );
    expect(
      _state(c).offlineCollectionImageUrlFor(smartOfflineMixCollectionId),
      downloadMixArtworkAsset,
    );
  });

  test('smart downloads target every library collection with all tracks, '
      'including the sixth and beyond', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([
        for (var i = 1; i <= 7; i++) _col('VLPL_$i'),
        const YtmTrack(
          videoId: '',
          title: 'Singer',
          artist: '',
          browseId: 'UCsinger',
          itemType: YtmItemType.artist,
        ),
      ])
      ..browseTracks = {
        for (var i = 1; i <= 7; i++) 'VLPL_$i': [_t('c${i}a'), _t('c${i}b')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);
    final s = _state(c);
    for (var i = 1; i <= 7; i++) {
      expect(s.collections['VLPL_$i']?.trackIds, ['c${i}a', 'c${i}b']);
      expect(s.collections['VLPL_$i']?.isSmart, isTrue);
      expect(s.isDownloaded('c${i}b'), isTrue);
    }
    expect(
      s.collections.containsKey('UCsinger'),
      isFalse,
      reason: 'アーティストは対象外',
    );
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['k1']);
  });

  test('offline mix is recent (max 20) plus liked up to the limit, and '
      'never exceeds it including already saved tracks', () async {
    final api = _Api()
      ..playbackHistory = [for (var i = 1; i <= 25; i++) _t('r$i')]
      ..likedSongs = [for (var i = 1; i <= 10; i++) _t('k$i')];
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);
    var s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
      for (var i = 1; i <= 20; i++) 'r$i',
    ], reason: '最近再生 20 曲で上限に達し、高評価は入らない');

    // 最近再生を外すと高評価のみになり、外れた曲は整理される
    await _dl(c).setSmartIncludeRecentlyPlayed(false);
    await _settle(250);
    s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
      for (var i = 1; i <= 10; i++) 'k$i',
    ]);
    expect(s.isDownloaded('r1'), isFalse);

    // 上限を下げると既存曲も含めて上限までになる
    api
      ..playbackHistory = null
      ..likedSongs = [for (var i = 1; i <= 30; i++) _t('k$i')];
    await _dl(c).setSmartDownloadMaxTracks(30);
    await _settle(400);
    expect(
      _state(c).collections[smartOfflineMixCollectionId]?.trackIds.length,
      30,
    );
    await _dl(c).setSmartDownloadMaxTracks(20);
    await _settle(400);
    s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
      for (var i = 1; i <= 20; i++) 'k$i',
    ]);
    expect(s.isDownloaded('k25'), isFalse, reason: '上限を超えた既存曲は整理される');
  });

  test('legacy smart:recent and smart:liked move into offline mix on the '
      'first refresh without deleting shared tracks', () async {
    final recent = DownloadedCollectionRecord.withTracks(
      id: 'smart:recent',
      title: '最近再生した曲',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('r1'), _t('shared')],
      downloadedAt: DateTime.utc(2026),
    );
    final liked = DownloadedCollectionRecord.withTracks(
      id: 'smart:liked',
      title: '高評価した曲',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('shared'), _t('old')],
      downloadedAt: DateTime.utc(2026),
    );
    SharedPreferences.setMockInitialValues({
      'download_collections_v1': jsonEncode([recent.toJson(), liked.toJson()]),
    });
    final store = InMemoryOfflineMediaStore();
    for (final id in ['r1', 'shared', 'old']) {
      await store.saveTrack(
        record: DownloadedTrackRecord(
          track: _t(id),
          mimeType: 'audio/mp4',
          audioSizeBytes: 3,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3]),
      );
    }
    final api = _Api()
      ..playbackHistory = [_t('r1')]
      ..likedSongs = [_t('shared')];
    final c = _container(store, api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);
    final s = _state(c);
    expect(s.collections.containsKey('smart:recent'), isFalse);
    expect(s.collections.containsKey('smart:liked'), isFalse);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
      'r1',
      'shared',
    ]);
    expect(s.isDownloaded('shared'), isTrue);
    expect(s.isDownloaded('old'), isFalse, reason: 'どこにも入らない曲だけ消える');
  });

  test('migration removes orphan legacy smart tracks when smart is enabled '
      'and deletes the legacy key', () async {
    final smart = DownloadedCollectionRecord.withTracks(
      id: 'VLPL_A',
      title: 'A',
      isPlaylist: true,
      isSmart: true,
      tracks: [_t('a'), _t('b')],
      downloadedAt: DateTime.utc(2026),
    );
    SharedPreferences.setMockInitialValues({
      'download_collections_v1': jsonEncode([smart.toJson()]),
      'smart_download_settings_v1': jsonEncode({
        'enabled': true,
        'maxTracks': 100,
        'includeRecentlyPlayed': true,
        'bannerDismissed': false,
        'lastRefreshedAt': DateTime.now().toUtc().toIso8601String(),
      }),
      'smart_download_track_ids_v1': jsonEncode(['a', 'b', 'orphan', 's1']),
      'downloads_standalone_track_ids_v1': ['s1'],
    });
    final store = InMemoryOfflineMediaStore();
    for (final id in ['a', 'b', 'orphan', 's1']) {
      await store.saveTrack(
        record: DownloadedTrackRecord(
          track: _t(id),
          mimeType: 'audio/mp4',
          audioSizeBytes: 3,
          downloadedAt: DateTime.utc(2026),
        ),
        audioBytes: Uint8List.fromList([1, 2, 3]),
      );
    }
    final c = _container(store, _Api(), _Fetcher());
    addTearDown(c.dispose);
    await _settle(150);
    final s = _state(c);
    expect(s.isDownloaded('a'), isTrue, reason: '記録に属する曲は消えない');
    expect(s.isDownloaded('b'), isTrue);
    expect(s.isDownloaded('s1'), isTrue, reason: '単曲保存は消えない');
    expect(s.isDownloaded('orphan'), isFalse, reason: '孤立曲だけ整理される');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('smart_download_track_ids_v1'), isNull);
  });

  test('migration keeps orphan legacy smart tracks as single saves when '
      'smart is disabled', () async {
    SharedPreferences.setMockInitialValues({
      'smart_download_track_ids_v1': jsonEncode(['orphan']),
    });
    final store = InMemoryOfflineMediaStore();
    await store.saveTrack(
      record: DownloadedTrackRecord(
        track: _t('orphan'),
        mimeType: 'audio/mp4',
        audioSizeBytes: 3,
        downloadedAt: DateTime.utc(2026),
      ),
      audioBytes: Uint8List.fromList([1, 2, 3]),
    );
    final c = _container(store, _Api(), _Fetcher());
    addTearDown(c.dispose);
    await _settle(150);
    final s = _state(c);
    expect(s.isDownloaded('orphan'), isTrue);
    expect(s.standaloneTrackIds, contains('orphan'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('smart_download_track_ids_v1'), isNull);
    expect(
      prefs.getStringList('downloads_standalone_track_ids_v1'),
      contains('orphan'),
    );
  });

  test('manual record is protected at collection time', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P'), _col('VLPL_Q')])
      ..browseTracks = {
        'VLPL_P': [_t('m1'), _t('m2')],
        'VLPL_Q': [_t('q1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _save(c, 'VLPL_P', ['m1']);
    await _settle(120);
    await _enableSmart(c);
    final s = _state(c);
    expect(s.collections['VLPL_P']?.isSmart, isFalse);
    expect(s.collections['VLPL_P']?.trackIds, ['m1']);
    expect(s.isDownloaded('m2'), isFalse, reason: '手動のまとまりは収集しない');
    expect(api.fetchedBrowseIds, isNot(contains('VLPL_P')));
    expect(s.collections['VLPL_Q']?.isSmart, isTrue);
  });

  test('manual record saved during fetch is protected at apply time', () async {
    final api = _Api()..likedSongs = [_t('k1')];
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('p1'), _t('p2')],
      }
      ..browseGate = Completer<void>();
    final refresh = _dl(c).refreshSmartDownloads();
    await _settle();
    await _save(c, 'VLPL_P', ['p1']);
    api.browseGate!.complete();
    await refresh;
    await _settle(150);
    final s = _state(c);
    expect(s.collections['VLPL_P']?.isSmart, isFalse);
    expect(s.collections['VLPL_P']?.trackIds, ['p1']);
    expect(s.isDownloaded('p1'), isTrue);
    expect(s.isDownloaded('p2'), isFalse, reason: 'スマート候補は入れ直さない');
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['k1']);
  });

  test(
    'manual record is not removed by library disappearance cleanup',
    () async {
      final api = _Api()
        ..likedSongs = [_t('k1')]
        ..libraryShelves = _shelves([_col('VLPL_P'), _col('VLPL_Q')])
        ..browseTracks = {
          'VLPL_P': [_t('p1')],
          'VLPL_Q': [_t('q1')],
        };
      final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      expect(_state(c).collections['VLPL_P']?.isSmart, isTrue);

      // 一覧から P が消えた回に、取得中に P を手動保存する
      api
        ..libraryShelves = _shelves([_col('VLPL_Q')])
        ..libraryGate = Completer<void>();
      final refresh = _dl(c).refreshSmartDownloads();
      await _settle();
      await _save(c, 'VLPL_P', ['p1']);
      api.libraryGate!.complete();
      await refresh;
      await _settle(150);
      final s = _state(c);
      expect(s.collections['VLPL_P']?.isSmart, isFalse);
      expect(s.collections['VLPL_P']?.trackIds, ['p1']);
      expect(s.isDownloaded('p1'), isTrue);
      expect(s.collections['VLPL_Q']?.isSmart, isTrue);
    },
  );

  test('collection removed from the library is cleaned up, shared tracks '
      'stay', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P'), _col('VLPL_Q')])
      ..browseTracks = {
        'VLPL_P': [_t('p1'), _t('x')],
        'VLPL_Q': [_t('x'), _t('q1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api.libraryShelves = _shelves([_col('VLPL_Q')]);
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    final s = _state(c);
    expect(s.collections.containsKey('VLPL_P'), isFalse);
    expect(s.isDownloaded('p1'), isFalse, reason: '孤立曲を残さない');
    expect(s.isDownloaded('x'), isTrue, reason: 'Q にも入っている');
    expect(s.isDownloaded('q1'), isTrue);
  });

  test(
    'updated collection replaces its tracks and cleans up removed ones',
    () async {
      final api = _Api()
        ..likedSongs = [_t('k1')]
        ..libraryShelves = _shelves([_col('VLPL_P')])
        ..browseTracks = {
          'VLPL_P': [_t('a'), _t('b')],
        };
      final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);

      api.browseTracks = {
        'VLPL_P': [_t('b'), _t('c')],
      };
      await _dl(c).refreshSmartDownloads();
      await _settle(150);
      final s = _state(c);
      expect(s.collections['VLPL_P']?.trackIds, ['b', 'c']);
      expect(s.isDownloaded('a'), isFalse);
      expect(s.isDownloaded('c'), isTrue);
    },
  );

  test('excluded library collection is not revived, and manual save '
      'clears the exclusion', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P'), _col('VLPL_Q')])
      ..browseTracks = {
        'VLPL_P': [_t('p1')],
        'VLPL_Q': [_t('q1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    await _dl(c).deleteSmartCollection('VLPL_P');
    await _settle();
    expect(_state(c).isDownloaded('p1'), isFalse);
    expect(_state(c).collections['VLPL_Q']?.isSmart, isTrue);
    final fetchedBefore = api.fetchedBrowseIds.length;
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    expect(_state(c).collections.containsKey('VLPL_P'), isFalse);
    expect(
      api.fetchedBrowseIds.skip(fetchedBefore),
      isNot(contains('VLPL_P')),
      reason: '除外中は収集自体を行わない',
    );

    // 手動保存すると除外から外れる
    await _save(c, 'VLPL_P', ['p1']);
    await _settle(120);
    expect(_state(c).smartExcludedCollectionIds, isNot(contains('VLPL_P')));
    expect(_state(c).collections['VLPL_P']?.isSmart, isFalse);
    await _dl(c).deleteCollection('VLPL_P');
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    expect(_state(c).collections['VLPL_P']?.isSmart, isTrue);
  });

  test('smart track saved manually survives deletion of other smart '
      'collections', () async {
    final api = _Api()
      ..likedSongs = [_t('x')]
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('x'), _t('p1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);
    await _save(c, 'M', ['x']);
    await _settle(120);
    await _dl(c).deleteSmartCollection('VLPL_P');
    await _dl(c).deleteSmartCollection(smartOfflineMixCollectionId);
    await _settle();
    final s = _state(c);
    expect(s.isDownloaded('x'), isTrue, reason: '手動のまとまりに残る');
    expect(s.isDownloaded('p1'), isFalse);
  });

  test(
    'deleteSmartCollection cancels pending tracks of that collection',
    () async {
      final fetcher = _Fetcher()..gates['s1.m4a'] = Completer<void>();
      final api = _Api()..likedSongs = [_t('s1'), _t('s2')];
      final c = _container(InMemoryOfflineMediaStore(), api, fetcher);
      addTearDown(c.dispose);
      await _settle();
      await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
      await _settle(120);
      expect(_state(c).isDownloading('s1'), isTrue);
      await _dl(c).deleteSmartCollection(smartOfflineMixCollectionId);
      fetcher.gates['s1.m4a']!.complete();
      await _settle(150);
      final s = _state(c);
      expect(s.isDownloaded('s1'), isFalse);
      expect(s.isDownloading('s1'), isFalse);
      expect(s.isDownloaded('s2'), isFalse);
      expect(s.isDownloading('s2'), isFalse);
    },
  );

  test('empty library list keeps library collections while offline mix '
      'still updates', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('p1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api
      ..libraryShelves = const []
      ..likedSongs = [_t('k2')];
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    final s = _state(c);
    expect(s.collections['VLPL_P']?.trackIds, ['p1'], reason: '空の一覧では消さない');
    expect(s.isDownloaded('p1'), isTrue);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
      'k2',
    ], reason: 'Offline Mix の更新は続ける');
  });

  test('empty collection fetch keeps the existing collection', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('p1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api.browseTracks = {'VLPL_P': const []};
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    expect(_state(c).collections['VLPL_P']?.trackIds, ['p1']);
    expect(_state(c).isDownloaded('p1'), isTrue);
  });

  test('failed collection fetch keeps the existing collection', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('p1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api.browseFails.add('VLPL_P');
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    expect(_state(c).collections['VLPL_P']?.trackIds, ['p1']);
    expect(_state(c).isDownloaded('p1'), isTrue);
  });

  test(
    'empty liked songs keep offline mix while library still updates',
    () async {
      final api = _Api()..likedSongs = [_t('k1')];
      final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
        'k1',
      ]);

      api
        ..likedSongs = const []
        ..libraryShelves = _shelves([_col('VLPL_P')])
        ..browseTracks = {
          'VLPL_P': [_t('p1')],
        };
      await _dl(c).refreshSmartDownloads();
      await _settle(150);
      final s = _state(c);
      expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['k1']);
      expect(s.isDownloaded('k1'), isTrue);
      expect(s.collections['VLPL_P']?.trackIds, ['p1']);
    },
  );

  test('empty recently played keeps offline mix as a whole', () async {
    final api = _Api()
      ..playbackHistory = [_t('r1')]
      ..likedSongs = [_t('k1')];
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);
    expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
      'r1',
      'k1',
    ]);

    api
      ..playbackHistory = const []
      ..likedSongs = [_t('k2')];
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    final s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
      'r1',
      'k1',
    ], reason: '片方が空なら部分置換しない');
    expect(s.isDownloaded('k2'), isFalse);
  });

  test('liked fetch failure keeps offline mix while library updates', () async {
    final api = _Api()
      ..playbackHistory = [_t('r1')]
      ..likedSongs = [_t('k1')];
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api
      ..likedFails = true
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('p1')],
      };
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    final s = _state(c);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['r1', 'k1']);
    expect(s.collections['VLPL_P']?.trackIds, ['p1']);
  });

  test('library fetch failure keeps library collections while offline mix '
      'updates', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('p1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api
      ..libraryFails = true
      ..likedSongs = [_t('k2')];
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    final s = _state(c);
    expect(s.collections['VLPL_P']?.trackIds, ['p1']);
    expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['k2']);
  });

  test(
    'not signed in does not refresh at all, and refreshes after sign in',
    () async {
      final api = _Api()
        ..likedSongs = [_t('k1')]
        ..libraryShelves = _shelves([_col('VLPL_P')])
        ..browseTracks = {
          'VLPL_P': [_t('p1')],
        };
      final c = _container(
        InMemoryOfflineMediaStore(),
        api,
        _Fetcher(),
        authState: const YtmAuthState(),
      );
      addTearDown(c.dispose);
      await _settle();
      await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
      await _settle(150);
      expect(api.likedCalls, 0);
      expect(api.libraryCalls, 0);
      expect(_state(c).collections, isEmpty);

      _auth(c).setAuth(YtmAuthState(credentials: _cookieCreds));
      await _settle(250);
      final s = _state(c);
      expect(s.collections[smartOfflineMixCollectionId]?.trackIds, ['k1']);
      expect(s.collections['VLPL_P']?.trackIds, ['p1']);
    },
  );

  test(
    'auth loading does not refresh, and refreshes when loading finishes',
    () async {
      final api = _Api()..likedSongs = [_t('k1')];
      final c = _container(
        InMemoryOfflineMediaStore(),
        api,
        _Fetcher(),
        authState: const YtmAuthState(isLoading: true),
      );
      addTearDown(c.dispose);
      await _settle();
      await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
      await _settle(150);
      expect(api.likedCalls, 0);
      expect(_state(c).collections, isEmpty);

      _auth(c).setAuth(YtmAuthState(credentials: _cookieCreds));
      await _settle(250);
      expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
        'k1',
      ]);
    },
  );

  test(
    'recently played null because of sign out aborts the whole refresh',
    () async {
      final api = _Api()
        ..playbackHistory = [_t('r1')]
        ..likedSongs = [_t('k1')]
        ..libraryShelves = _shelves([_col('VLPL_P')])
        ..browseTracks = {
          'VLPL_P': [_t('p1')],
        };
      final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      final libraryCallsBefore = api.libraryCalls;

      // 最近再生の取得中にログアウトし、null が返る
      api
        ..playbackHistory = null
        ..historyGate = Completer<void>()
        ..likedSongs = [_t('k2')];
      final refresh = _dl(c).refreshSmartDownloads();
      await _settle();
      _auth(c).setAuth(const YtmAuthState());
      api.historyGate!.complete();
      expect(await refresh, 0);
      await _settle(120);
      var s = _state(c);
      expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
        'r1',
        'k1',
      ], reason: '未ログインが理由なら更新全体を行わない');
      expect(api.libraryCalls, libraryCallsBefore);

      // ログインし直すと改めて更新する
      api.playbackHistory = [_t('r1')];
      _auth(c).setAuth(YtmAuthState(credentials: _cookieCreds));
      await _settle(250);
      s = _state(c);
      expect(s.collections[smartOfflineMixCollectionId]?.trackIds, [
        'r1',
        'k2',
      ]);
    },
  );

  test(
    'server-managed session updates offline mix from liked songs only',
    () async {
      final api = _Api()
        ..playbackHistory = null
        ..likedSongs = [_t('k1'), _t('k2')];
      final c = _container(
        InMemoryOfflineMediaStore(),
        api,
        _Fetcher(),
        authState: YtmAuthState(credentials: _serverCreds),
      );
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
        'k1',
        'k2',
      ], reason: '最近再生を取得できない形態でも永久に更新されない形にしない');
    },
  );

  test('library list with no collections keeps library collections', () async {
    final api = _Api()
      ..likedSongs = [_t('k1')]
      ..libraryShelves = _shelves([_col('VLPL_P')])
      ..browseTracks = {
        'VLPL_P': [_t('p1')],
      };
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _enableSmart(c);

    api.libraryShelves = _shelves([_t('song1')]);
    await _dl(c).refreshSmartDownloads();
    await _settle(150);
    expect(_state(c).collections['VLPL_P']?.trackIds, ['p1']);
    expect(_state(c).isDownloaded('p1'), isTrue);
  });
  group('段階B2: 再試行遷移と画像後回し', () {
    void useLongRetryDelays() {
      final prev = downloadSmartRetryDelays;
      downloadSmartRetryDelays = const [
        Duration(seconds: 30),
        Duration(seconds: 30),
        Duration(seconds: 30),
      ];
      addTearDown(() => downloadSmartRetryDelays = prev);
    }

    Future<void> waitRetryWaiting(ProviderContainer c, String id) async {
      for (var i = 0; i < 1000; i++) {
        if (_state(c).activeTasks[id]?.isRetryWaiting ?? false) return;
        await _settle(10);
      }
      fail('retry waiting not reached: $id');
    }

    test('smart refresh keeps retry waiting candidate and cancels '
        'candidate that drops out', () async {
      useLongRetryDelays();
      final api = _Api()..likedSongs = [_t('s1')];
      final fetcher = _Fetcher()..failing.add('s1.m4a');
      final c = _container(InMemoryOfflineMediaStore(), api, fetcher);
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      await waitRetryWaiting(c, 's1');
      final retryAt = _state(c).activeTasks['s1']!.retryAt;

      // 候補に残るスマート更新では再開時刻を維持する
      await _dl(c).refreshSmartDownloads();
      await _settle(120);
      expect(_state(c).activeTasks['s1']?.isRetryWaiting, isTrue);
      expect(_state(c).activeTasks['s1']?.retryAt, retryAt);
      expect(_state(c).activeTasks['s1']?.retryCount, 1);

      // 候補から外れたら再試行待ちも取り消される
      api.likedSongs = [_t('s2')];
      await _dl(c).refreshSmartDownloads();
      await _settle(150);
      expect(_state(c).activeTasks.containsKey('s1'), isFalse);
      expect(_state(c).isDownloaded('s2'), isTrue);
    });

    test('deleting smart collection cancels retry waiting', () async {
      useLongRetryDelays();
      final api = _Api()..likedSongs = [_t('s1')];
      final fetcher = _Fetcher()..failing.add('s1.m4a');
      final c = _container(InMemoryOfflineMediaStore(), api, fetcher);
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      await waitRetryWaiting(c, 's1');

      await _dl(c).deleteCollection(smartOfflineMixCollectionId);
      await _settle();
      expect(_state(c).activeTasks.containsKey('s1'), isFalse);
      expect(
        _state(c).collections.containsKey(smartOfflineMixCollectionId),
        isFalse,
      );
    });

    test('exhausted smart failure is re-enqueued with reset count '
        'when smart refresh makes it a candidate again', () async {
      final prev = downloadSmartRetryDelays;
      downloadSmartRetryDelays = const [
        Duration(milliseconds: 40),
        Duration(milliseconds: 40),
        Duration(milliseconds: 40),
      ];
      addTearDown(() => downloadSmartRetryDelays = prev);
      final api = _Api()..likedSongs = [_t('s1')];
      final fetcher = _Fetcher()..failing.add('s1.m4a');
      final c = _container(InMemoryOfflineMediaStore(), api, fetcher);
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      // 再試行 3 回の連鎖を実時間で待つ。混んだ CI でも足りるよう上限は長め
      // （満たされればすぐ抜ける）。
      for (var i = 0; i < 1000; i++) {
        if (_state(c).activeTasks['s1']?.status == DownloadTaskStatus.failed) {
          break;
        }
        await _settle(10);
      }
      expect(_state(c).activeTasks['s1']?.status, DownloadTaskStatus.failed);
      expect(_state(c).activeTasks['s1']?.retryCount, 3);

      // スマート更新で再び候補に入ったら新しい試行として回数を戻す
      fetcher.failing.remove('s1.m4a');
      await _dl(c).refreshSmartDownloads();
      await _settle(200);
      expect(_state(c).isDownloaded('s1'), isTrue);
    });

    test('collection images wait while manual is active and resume '
        'when manual queue empties; single jacket is not stopped', () async {
      final store = InMemoryOfflineMediaStore();
      final fetcher = _Fetcher();
      fetcher.gates['single1.m4a'] = Completer<void>();
      final c = _container(store, _Api(), fetcher);
      addTearDown(c.dispose);
      await _settle();

      await _dl(c).downloadTrack(_t('single1'));
      await _settle();
      // 単曲手動自身のジャケット取得は止めない
      expect(fetcher.requested.any((u) => u.contains('single1.jpg')), isTrue);

      await _save(c, 'A', ['i1']);
      await _settle(120);
      // 手動が待機・実行中の間、コレクション画像の新規開始は止まる
      expect(
        fetcher.requested.any((u) => u.contains('col_A')),
        isFalse,
        reason: 'collection image must wait for manual queue',
      );
      expect(store.imageBytesFor('collection:A'), isNull);

      fetcher.gates['single1.m4a']!.complete();
      // 手動キューが空になった時点で再開し、画像が保存される
      for (var i = 0; i < 1000; i++) {
        if (store.imageBytesFor('collection:A') != null) break;
        await _settle(10);
      }
      expect(store.imageBytesFor('collection:A'), isNotNull);
      expect(store.imageBytesFor('thumb:i1'), isNotNull);
      expect(_state(c).isDownloaded('i1'), isTrue);
    });

    test('collection image fetch already running finishes current jobs '
        'but starts no new ones while manual is active', () async {
      final store = InMemoryOfflineMediaStore();
      final api = _Api()
        ..likedSongs = [_t('m1')]
        ..libraryShelves = _shelves([_col('VLPL_IMG')])
        ..browseTracks = {
          'VLPL_IMG': [for (var i = 1; i <= 8; i++) _t('img$i')],
        };
      final fetcher = _Fetcher();
      // 画像取得を途中で止めておく（並行4件が実行中になる）
      fetcher.gates['img.example'] = Completer<void>();
      final c = _container(store, api, fetcher);
      addTearDown(c.dispose);
      await _settle();
      await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
      await _settle(250);
      final imageRequestsBefore = fetcher.requested
          .where((u) => u.contains('img.example'))
          .length;
      expect(imageRequestsBefore, greaterThan(0));

      // 手動を投入してから画像ゲートを開く。実行中分は完了するが、
      // 手動が空になるまで新規の画像取得は始まらない。
      fetcher.gates['manual1.m4a'] = Completer<void>();
      await _dl(c).downloadTrack(_t('manual1'));
      await _settle();
      fetcher.gates.remove('img.example')!.complete();
      await _settle(200);
      final thumbCountDuringManual = (await store.listImageKeys())
          .where((k) => k.startsWith('thumb:img'))
          .length;
      expect(
        thumbCountDuringManual,
        lessThan(8),
        reason: 'new image jobs must wait while manual is active',
      );

      fetcher.gates['manual1.m4a']!.complete();
      for (var i = 0; i < 1000; i++) {
        final keys = await store.listImageKeys();
        if (keys.where((k) => k.startsWith('thumb:img')).length >= 8) break;
        await _settle(10);
      }
      final thumbCountAfter = (await store.listImageKeys())
          .where((k) => k.startsWith('thumb:img'))
          .length;
      expect(thumbCountAfter, 8, reason: 'deferred images resume and finish');
    });
  });

  group('turning smart downloads off during a refresh', () {
    /// Holds a refresh while it removes `old`, before it queues `new`.
    Future<({ProviderContainer c, _GatedDeleteStore store})>
    holdWhileApplying() async {
      final store = _GatedDeleteStore();
      final api = _Api()..likedSongs = [_t('old')];
      final c = _container(store, api, _Fetcher());
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      expect(_state(c).isDownloaded('old'), isTrue);

      api.likedSongs = [_t('new')];
      store.deleteGate = Completer<void>();
      unawaited(_dl(c).refreshSmartDownloads());
      await _settle();
      expect(store.deleteEntered, isTrue);
      return (c: c, store: store);
    }

    test('queues nothing when turned off while applying', () async {
      final (:c, :store) = await holdWhileApplying();
      await _dl(c).setSmartDownloadsEnabled(false);
      store.deleteGate!.complete();
      await _settle(200);
      expect(_state(c).isSmartRefreshing, isFalse);
      expect(_state(c).activeTasks, isEmpty);
      expect(_state(c).isDownloaded('new'), isFalse);
      expect(_state(c).collections, isEmpty);
    });

    test('refreshes again when turned back on while applying', () async {
      final (:c, :store) = await holdWhileApplying();
      await _dl(c).setSmartDownloadsEnabled(false);
      unawaited(_dl(c).setSmartDownloadsEnabled(true));
      store.deleteGate!.complete();
      await _settle(300);
      expect(_state(c).isSmartRefreshing, isFalse);
      expect(_state(c).isDownloaded('new'), isTrue);
      expect(_state(c).collections[smartOfflineMixCollectionId]?.trackIds, [
        'new',
      ]);
    });

    test('refreshes once more when turned back on while fetching', () async {
      final api = _Api()
        ..likedSongs = [_t('a')]
        ..likedGate = Completer<void>();
      final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
      addTearDown(c.dispose);
      await _settle();
      await _enableSmart(c);
      expect(api.likedCalls, 1);
      await _dl(c).setSmartDownloadsEnabled(false);
      await _dl(c).setSmartDownloadsEnabled(true);
      api.likedGate!.complete();
      await _settle(300);
      expect(_state(c).isDownloaded('a'), isTrue);
      expect(api.likedCalls, 2);
    });
  });
}
