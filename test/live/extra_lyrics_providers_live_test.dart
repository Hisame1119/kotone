/// 実サーバーに問い合わせる確認用テスト（手動実行）。
///
/// 通常の `flutter test` では飛ばす。実行するには:
///   LIVE_LYRICS=1 flutter test test/live/extra_lyrics_providers_live_test.dart
@Tags(['live'])
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/amll_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/buaaa_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/liriqo_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/netease_search_client.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';

void main() {
  final live = Platform.environment['LIVE_LYRICS'] == '1';
  final skip = live ? false : 'LIVE_LYRICS=1 のときだけ実行する';

  void report(String name, LyricsDocument? doc) {
    // ignore: avoid_print
    print(
      '[$name] ${doc == null ? 'なし' : '${doc.source.name} ${doc.syncLevel.name} '
                '${doc.lines.length}行 先頭${doc.lines.first.startMs}ms '
                '語${doc.lines.first.spans.length} 帰属=${doc.attribution?.providerName}'}',
    );
  }

  test('AMLL TTML Database: Lemon / 米津玄師', () async {
    final dio = Dio();
    final doc =
        await AmllLyricsProvider(
          dio: dio,
          searchClient: NeteaseSearchClient(dio: dio),
        ).fetchLyrics(
          const LyricsQuery(
            videoId: 'SX_ViT4Ra7k',
            title: 'Lemon',
            artist: '米津玄師',
            durationSeconds: 256,
          ),
        );
    report('AMLL', doc);
    expect(doc?.syncLevel, LyricsSyncLevel.syllable);
  }, skip: skip);

  test('BuaaaBot: 動画 ID（説明ページの例）', () async {
    final doc = await BuaaaLyricsProvider(dio: Dio()).fetchLyrics(
      const LyricsQuery(
        videoId: 'DjNbcHCxVD4',
        title: '青と夏',
        artist: 'あくび・でもんすぺーど',
        durationSeconds: 246,
      ),
    );
    report('BuaaaBot(id)', doc);
    expect(doc?.syncLevel, LyricsSyncLevel.syllable);
  }, skip: skip);

  test('BuaaaBot: 曲名検索（未登録の動画 ID）', () async {
    final doc = await BuaaaLyricsProvider(dio: Dio()).fetchLyrics(
      const LyricsQuery(
        videoId: 'zzzzzzzzzzz',
        title: 'Lemon',
        artist: '米津玄師',
        durationSeconds: 256,
      ),
    );
    report('BuaaaBot(title)', doc);
    expect(doc?.syncLevel, LyricsSyncLevel.syllable);
  }, skip: skip);

  test(
    'LiriQo: アイドル / YOASOBI',
    () async {
      final doc =
          await LiriqoLyricsProvider(
            dio: Dio(),
            appVersion: () async => '0.2.0',
          ).fetchLyrics(
            const LyricsQuery(
              videoId: 'ZRtdQ81jPUQ',
              title: 'アイドル',
              artist: 'YOASOBI',
              durationSeconds: 211,
            ),
          );
      report('LiriQo', doc);
      expect(doc, isNotNull);
      expect(doc!.syncLevel.isSynced, isTrue);
    },
    timeout: const Timeout(Duration(seconds: 40)),
    skip: skip,
  );
}
