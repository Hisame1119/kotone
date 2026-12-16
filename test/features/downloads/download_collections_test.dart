import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  Completer<void>? likedGate;
  Completer<void>? libraryGate;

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
  }) async => null;

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async {
    final gate = likedGate;
    if (gate != null) await gate.future;
    return likedSongs;
  }

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    final gate = libraryGate;
    if (gate != null) await gate.future;
    return libraryShelves;
  }

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async => browseTracks[browseId] ?? const [];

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

YtmTrack _t(String id) => YtmTrack(
  videoId: id,
  title: 'Song $id',
  artist: 'Artist',
  durationSeconds: 180,
  artworkUrl: 'https://img.example/$id.jpg',
);

ProviderContainer _container(
  InMemoryOfflineMediaStore store,
  _Api api,
  _Fetcher fetcher,
) {
  // 作成と同時にコントローラーを作り、起動時の読み込みを始める
  final container = ProviderContainer(
    overrides: [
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
    // t1 はスマートダウンロード（高評価）にも入る
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(120);
    expect(_state(c).collections['smart:liked']?.trackIds, ['t1']);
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

  test('clearSmartDownloads keeps tracks owned by manual collections and '
      'single saves', () async {
    final store = InMemoryOfflineMediaStore();
    final api = _Api()..likedSongs = [_t('s1'), _t('s2'), _t('s3')];
    final c = _container(store, api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();

    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(150);
    expect(_state(c).smartTrackIds, {'s1', 's2', 's3'});
    // s1 を単曲で、s2 を手動のまとまりで保存し直す
    await _dl(c).downloadTrack(_t('s1'));
    await _save(c, 'M', ['s2']);
    await _settle();

    await _dl(c).clearSmartDownloads();
    final s = _state(c);
    expect(s.collections.values.where((r) => r.isSmart), isEmpty);
    expect(s.isDownloaded('s1'), isTrue);
    expect(s.isDownloaded('s2'), isTrue);
    expect(s.isDownloaded('s3'), isFalse);
    expect(s.smartSettings.enabled, isTrue, reason: '設定は変えない');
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

  test('smart refresh does not bring back records cleared while it was '
      'fetching', () async {
    for (final clearAll in [false, true]) {
      SharedPreferences.setMockInitialValues({});
      final api = _Api()..likedSongs = [_t('l1')];
      final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
      await _settle();
      await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
      await _settle(150);
      expect(_state(c).collections.containsKey('smart:liked'), isTrue);

      api
        ..likedSongs = [_t('l1'), _t('l2')]
        ..likedGate = Completer<void>();
      final refresh = _dl(c).refreshSmartDownloads();
      await _settle();
      if (clearAll) {
        await _dl(c).clearAllDownloads();
      } else {
        await _dl(c).clearSmartDownloads();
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
      expect(s.smartTrackIds, isEmpty);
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
    expect(s.collections['smart:liked']?.trackIds, ['k1', 'k2']);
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
    expect(_state(c).collections['smart:liked']?.trackIds, ['k1']);
  });

  test('smart refresh does not re-add a track deleted after it was '
      'chosen', () async {
    final api = _Api()..likedSongs = [_t('k1'), _t('k2')];
    final c = _container(InMemoryOfflineMediaStore(), api, _Fetcher());
    addTearDown(c.dispose);
    await _settle();
    await _dl(c).setSmartDownloadsEnabled(true, maxTracks: 20);
    await _settle(150);
    expect(_state(c).collections['smart:liked']?.trackIds, ['k1', 'k2']);

    // 高評価の曲を選んだ後（ライブラリの取得中）に k1 を削除する
    api.libraryGate = Completer<void>();
    final refresh = _dl(c).refreshSmartDownloads();
    await _settle();
    await _dl(c).deleteDownload('k1');
    api.libraryGate!.complete();
    await refresh;
    await _settle();
    final s = _state(c);
    expect(s.collections['smart:liked']?.trackIds, ['k2']);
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
    expect(s.collections['smart:liked']?.trackIds, ['n1']);
    expect(s.smartTrackIds.contains('n2'), isFalse);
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
    expect(store.imageBytesFor('collection:smart:liked'), isNotNull);
  });
}
