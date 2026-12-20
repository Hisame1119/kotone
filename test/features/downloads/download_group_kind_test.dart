import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

YtmTrack _t(String id, {String? title}) => YtmTrack(
  videoId: id,
  title: title ?? 'Song $id',
  artist: 'Artist',
  durationSeconds: 180,
  artworkUrl: 'https://img.example/$id.jpg',
);

DownloadedTrackRecord _rec(String id) => DownloadedTrackRecord(
  track: _t(id, title: 'Saved $id'),
  mimeType: 'audio/mp4',
  audioSizeBytes: 3,
  downloadedAt: DateTime.utc(2026),
);

void main() {
  group('ダウンロードページのグループ種別と意匠割り当て', () {
    test('3 リストの種別が参照どおりのアセットを持つ', () {
      expect(
        DownloadedCollectionGroupKind.recentlyPlayed.artworkAsset,
        'assets/downloads/recently_played.png',
      );
      expect(
        DownloadedCollectionGroupKind.downloadMix.artworkAsset,
        'assets/downloads/download_mix.png',
      );
      expect(
        DownloadedCollectionGroupKind.downloadedSongs.artworkAsset,
        'assets/downloads/downloaded_songs.png',
      );
      expect(
        DownloadedCollectionGroupKind.savedCollection.artworkAsset,
        isNull,
      );
      expect(DownloadedCollectionGroupKind.albumGroup.artworkAsset, isNull);
    });

    test('画像解決は 3 リストで同梱アセット最優先（記録 ID の有無によらない）', () {
      const state = DownloadsState(isLoaded: true);
      for (final kind in [
        DownloadedCollectionGroupKind.recentlyPlayed,
        DownloadedCollectionGroupKind.downloadMix,
        DownloadedCollectionGroupKind.downloadedSongs,
      ]) {
        expect(
          state.collectionArtworkUrlFor(
            null,
            groupKind: kind,
            onlineArtworkUrl: 'https://img.example/online.jpg',
            memberArtworkUrls: const ['https://img.example/member.jpg'],
          ),
          kind.artworkAsset,
        );
        expect(
          state.collectionArtworkUrlFor(
            'some-record',
            groupKind: kind,
            onlineArtworkUrl: 'https://img.example/online.jpg',
            memberArtworkUrls: const ['https://img.example/member.jpg'],
          ),
          kind.artworkAsset,
        );
      }
      // ミックスは記録 ID だけでも新意匠になる（表示される場所すべて）
      expect(
        state.collectionArtworkUrlFor(
          smartOfflineMixCollectionId,
          onlineArtworkUrl: 'https://img.example/online.jpg',
          memberArtworkUrls: const ['https://img.example/member.jpg'],
        ),
        downloadMixArtworkAsset,
      );
      expect(
        state.offlineCollectionImageUrlFor(smartOfflineMixCollectionId),
        downloadMixArtworkAsset,
      );
      // 保存コレクション・アルバム集約は従来どおりオンライン／代表曲へ
      expect(
        state.collectionArtworkUrlFor(
          null,
          groupKind: DownloadedCollectionGroupKind.savedCollection,
          onlineArtworkUrl: 'https://img.example/online.jpg',
          memberArtworkUrls: const ['https://img.example/member.jpg'],
        ),
        'https://img.example/online.jpg',
      );
      expect(
        state.collectionArtworkUrlFor(
          null,
          groupKind: DownloadedCollectionGroupKind.albumGroup,
          memberArtworkUrls: const ['https://img.example/member.jpg'],
        ),
        'https://img.example/member.jpg',
      );
    });
  });

  group('最近再生リストの抽出', () {
    test('ダウンロード済みだけを最近再生順・重複なしで、曲情報は記録側', () {
      final items = {'a': _rec('a'), 'b': _rec('b'), 'c': _rec('c')};
      final result = recentlyPlayedDownloadedTracks(
        recentTracks: [_t('b'), _t('x'), _t('a'), _t('b'), _t('c')],
        items: items,
      );
      expect([for (final t in result) t.videoId], ['b', 'a', 'c']);
      expect(
        [for (final t in result) t.title],
        ['Saved b', 'Saved a', 'Saved c'],
      );
    });

    test('該当が無ければ空（リストを出さない）', () {
      expect(
        recentlyPlayedDownloadedTracks(
          recentTracks: [_t('x'), _t('y')],
          items: {'a': _rec('a')},
        ),
        isEmpty,
      );
      expect(
        recentlyPlayedDownloadedTracks(recentTracks: const [], items: const {}),
        isEmpty,
      );
    });

    test('合流後の最近再生の先頭 50 曲の範囲だけを見る', () {
      final items = {for (var i = 0; i < 60; i++) 's$i': _rec('s$i')};
      final result = recentlyPlayedDownloadedTracks(
        recentTracks: [for (var i = 0; i < 60; i++) _t('s$i')],
        items: items,
      );
      expect(result, hasLength(50));
      expect(result.last.videoId, 's49');
    });
  });
}
