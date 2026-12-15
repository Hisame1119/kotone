/// 実サーバーに問い合わせてアーティスト画面の月間視聴者数・登録者数・新曲カードを確認するテスト（手動実行）。
///
/// 通常の `flutter test` では飛ばす。実行するには:
///   LIVE_YTM=1 flutter test test/live/artist_header_highlights_live_test.dart
@Tags(['live'])
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

void main() {
  final live = Platform.environment['LIVE_YTM'] == '1';
  final skip = live ? false : 'LIVE_YTM=1 のときだけ実行する';

  test('星街すいせい: 月間視聴者数・登録者数・新曲カードが取得できる', () async {
    final client = YtmInnerTubeClient(dio: Dio(), isWeb: false);
    const channelId = 'UC5CwaMl1eIgY8h02uZw7u8A';

    final page = await client.fetchArtist(channelId);
    final highlights = await client.fetchArtistHighlights(channelId);

    // ignore: avoid_print
    print(
      '[artist] name=${page.name} '
      'monthly=${page.monthlyAudienceText} '
      'sub=${page.subscription?.subscriberCountText} '
      'highlights=${highlights.length}',
    );
    for (final h in highlights) {
      // ignore: avoid_print
      print(
        '  - [${h.itemType.name}] ${h.title} (${h.subtitle}) -> ${h.browseId}',
      );
    }

    expect(page.name, isNotEmpty);
    expect(page.monthlyAudienceText, isNotNull);
    expect(page.monthlyAudienceText, isNotEmpty);
    expect(page.subscription?.channelId, channelId);
    expect(page.subscription?.subscriberCountText, isNotNull);
    expect(highlights, isNotEmpty);
    for (final h in highlights) {
      expect(h.title, isNotEmpty);
      expect(h.browseId, isNotEmpty);
      expect(h.itemType, anyOf(YtmItemType.album, YtmItemType.playlist));
    }
  }, skip: skip);
}
