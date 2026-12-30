import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/lyrics_offset_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lrclib_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_plus_ttml_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/lyrics_cache_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/unison_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/ytm_official_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';

class _StubHttpClientAdapter implements HttpClientAdapter {
  _StubHttpClientAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<Uri> requestedUris = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requestedUris.add(options.uri);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  const sampleQuery = LyricsQuery(
    videoId: 'Ugr4KKK_SqY',
    title: 'Explorer',
    artist: 'Justice, Connan Mockasin',
    album: 'Hyperdrama',
    durationSeconds: 250,
  );

  group('LyricsRepository & Providers', () {
    test(
      'refetches a cached Unison document that lacks unisonLyricsId',
      () async {
        SharedPreferences.setMockInitialValues({});
        final cacheStore = LyricsCacheStore();
        final staleDoc = LyricsDocument(
          videoId: sampleQuery.videoId,
          title: sampleQuery.title,
          artist: sampleQuery.artist,
          album: sampleQuery.album,
          syncLevel: LyricsSyncLevel.line,
          lines: const [
            LyricsLine(
              index: 0,
              startMs: 0,
              endMs: 1000,
              spans: [],
              text: 'stale line',
            ),
          ],
          source: LyricsProviderType.unison,
          attribution: const LyricsAttribution(
            providerName: 'Unison',
            providerUrl: 'https://unison.betterlyrics.org',
          ),
        );
        await cacheStore.save(
          sampleQuery.storageKey,
          LyricsFetchOutcome(
            document: staleDoc,
            attemptedProviders: const ['Unison'],
            fromCache: true,
          ),
          DateTime.now().add(const Duration(days: 1)),
        );

        var unisonRequests = 0;
        final adapter = _StubHttpClientAdapter((options) async {
          if (options.uri.host == 'unison.betterlyrics.org') {
            unisonRequests++;
            return _jsonResponse({
              'success': true,
              'data': {
                'id': 13529,
                'videoId': 'Ugr4KKK_SqY',
                'song': 'Explorer',
                'artist': 'Justice, Connan Mockasin',
                'album': 'Hyperdrama',
                'lyrics':
                    '<tt xmlns="http://www.w3.org/ns/ttml"><body><div>'
                    '<p begin="00:05.000" end="00:08.000">'
                    '<span begin="00:05.000" end="00:06.500">Deep</span> '
                    '<span begin="00:06.500" end="00:08.000">space</span>'
                    '</p></div></body></tt>',
                'format': 'ttml',
                'syncType': 'richsync',
                'confidence': 'high',
                'submitter': {
                  'keyId': 'curator_42',
                  'displayName': 'SyncMaster',
                },
              },
            });
          }
          return _jsonResponse({'message': 'unexpected'}, statusCode: 500);
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final repository = LyricsRepository(
          providers: [UnisonLyricsProvider(dio: dio)],
          persistentCache: cacheStore,
        );

        final outcome = await repository.getLyrics(sampleQuery);
        expect(unisonRequests, 1);
        expect(outcome.fromCache, isFalse);
        expect(outcome.document.attribution?.unisonLyricsId, 13529);

        // The healed document is now cached with its ID: no second fetch.
        final second = await repository.getLyrics(sampleQuery);
        expect(unisonRequests, 1);
        expect(second.document.attribution?.unisonLyricsId, 13529);
      },
    );

    test('returns Unison richsync TTML with submitter attribution and skips LRCLIB', () async {
      final adapter = _StubHttpClientAdapter((options) async {
        if (options.uri.host == 'unison.betterlyrics.org') {
          return _jsonResponse({
            'success': true,
            'data': {
              'id': 13529,
              'videoId': 'Ugr4KKK_SqY',
              'song': 'Explorer',
              'artist': 'Justice, Connan Mockasin',
              'album': 'Hyperdrama',
              'lyrics':
                  '<tt xmlns="http://www.w3.org/ns/ttml"><body><div>'
                  '<p begin="00:05.000" end="00:08.000">'
                  '<span begin="00:05.000" end="00:06.500">Deep</span> '
                  '<span begin="00:06.500" end="00:08.000">space</span>'
                  '</p></div></body></tt>',
              'format': 'ttml',
              'syncType': 'richsync',
              'confidence': 'high',
              'submitter': {'keyId': 'curator_42', 'displayName': 'SyncMaster'},
            },
          });
        }
        return _jsonResponse({'message': 'unexpected'}, statusCode: 500);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final repo = LyricsRepository(
        providers: [
          UnisonLyricsProvider(dio: dio),
          LrclibLyricsProvider(dio: dio),
          const YtmOfficialLyricsProvider(),
        ],
      );

      final first = await repo.getLyrics(sampleQuery);
      expect(first.fromCache, isFalse);
      expect(first.attemptedProviders, ['Unison']);
      expect(first.document.source, LyricsProviderType.unison);
      expect(first.document.syncLevel, LyricsSyncLevel.syllable);
      expect(first.document.confidence, 'high');
      expect(first.document.attribution?.submitterDisplayName, 'SyncMaster');
      expect(
        first.document.attribution?.submitterProfileUrl,
        'https://unison.betterlyrics.org/curator/curator_42',
      );
      expect(adapter.requestedUris.length, 1);

      // キャッシュヒット確認
      final second = await repo.getLyrics(sampleQuery);
      expect(second.fromCache, isTrue);
      expect(adapter.requestedUris.length, 1);
    });

    test('falls back from Unison 404 to LRCLIB /api/get synced LRC', () async {
      final adapter = _StubHttpClientAdapter((options) async {
        if (options.uri.host == 'unison.betterlyrics.org') {
          return _jsonResponse({'success': false}, statusCode: 404);
        }
        if (options.uri.host == 'lrclib.net' &&
            options.uri.path == '/api/get') {
          return _jsonResponse({
            'id': 1,
            'trackName': 'Explorer',
            'artistName': 'Justice',
            'instrumental': false,
            'syncedLyrics': '[00:10.00] Fallback line\n[00:15.00] Next line',
            'plainLyrics': 'Fallback line\nNext line',
          });
        }
        return _jsonResponse({}, statusCode: 404);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final repo = LyricsRepository(
        providers: [
          UnisonLyricsProvider(dio: dio),
          LrclibLyricsProvider(dio: dio),
          const YtmOfficialLyricsProvider(),
        ],
      );

      final outcome = await repo.getLyrics(sampleQuery);
      expect(outcome.attemptedProviders, ['Unison', 'LRCLIB', 'YouTube Music']);
      expect(outcome.document.source, LyricsProviderType.lrclib);
      expect(outcome.document.syncLevel, LyricsSyncLevel.line);
      expect(outcome.document.lines.first.text, 'Fallback line');
    });

    test(
      'uses LRCLIB /api/search with duration filter when /api/get misses',
      () async {
        final adapter = _StubHttpClientAdapter((options) async {
          if (options.uri.host == 'unison.betterlyrics.org') {
            return _jsonResponse({'success': false}, statusCode: 404);
          }
          if (options.uri.path == '/api/get') {
            return _jsonResponse({}, statusCode: 404);
          }
          if (options.uri.path == '/api/search') {
            return _jsonResponse([
              {
                'trackName': 'Explorer',
                'artistName': 'Justice',
                'duration': 180,
                'syncedLyrics': '[00:01.00] Wrong duration edit',
              },
              {
                'trackName': 'Explorer',
                'artistName': 'Justice',
                'duration': 251,
                'syncedLyrics': '[00:02.00] Exact duration match',
              },
            ]);
          }
          return _jsonResponse({}, statusCode: 404);
        });

        final dio = Dio()..httpClientAdapter = adapter;
        final repo = LyricsRepository(
          providers: [
            UnisonLyricsProvider(dio: dio),
            LrclibLyricsProvider(dio: dio),
          ],
        );

        final outcome = await repo.getLyrics(sampleQuery);
        expect(outcome.document.syncLevel, LyricsSyncLevel.line);
        expect(outcome.document.lines.first.text, 'Exact duration match');
      },
    );

    test('handles LRCLIB instrumental flag cleanly', () async {
      final adapter = _StubHttpClientAdapter((options) async {
        if (options.uri.host == 'lrclib.net') {
          return _jsonResponse({
            'id': 99,
            'trackName': 'Genesis',
            'artistName': 'Justice',
            'instrumental': true,
            'syncedLyrics': null,
            'plainLyrics': null,
          });
        }
        return _jsonResponse({'success': false}, statusCode: 404);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final repo = LyricsRepository(
        providers: [
          UnisonLyricsProvider(dio: dio),
          LrclibLyricsProvider(dio: dio),
        ],
      );

      final outcome = await repo.getLyrics(sampleQuery);
      expect(outcome.document.syncLevel, LyricsSyncLevel.instrumental);
      expect(outcome.document.lines, isEmpty);
    });

    test('LyricsPlusTtmlProvider parses Apple TTML translations, handles 404, and retries on >15s duration mismatch', () async {
      final adapter = _StubHttpClientAdapter((options) async {
        if (options.uri.path == '/v1/ttml/get') {
          final hasDuration = options.uri.queryParameters.containsKey(
            'duration',
          );
          if (!hasDuration) {
            return _jsonResponse({
              'processingTime': {
                'winnerSource': 'apple',
                'selectedSongMetadata': {'duration': 420.0},
              },
              'ttml':
                  '<tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal">'
                  '<head><metadata><iTunesMetadata><translations><translation xml:lang="ja">'
                  '<text for="L1">誤った尺の曲</text>'
                  '</translation></translations></iTunesMetadata></metadata></head>'
                  '<body><div><p begin="00:01.000" end="00:04.000" itunes:key="L1"><span begin="00:01.000" end="00:04.000">Wrong</span></p></div></body></tt>',
            });
          }
          return _jsonResponse({
            'processingTime': {
              'winnerSource': 'apple',
              'selectedSongMetadata': {'duration': 250.2},
            },
            'ttml':
                '<tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal">'
                '<head><metadata><iTunesMetadata><translations><translation type="subtitle" xml:lang="ja">'
                '<text for="L1">探検者</text>'
                '</translation></translations></iTunesMetadata></metadata></head>'
                '<body><div><p begin="00:01.000" end="00:04.000" itunes:key="L1"><span begin="00:01.000" end="00:04.000">Explorer</span></p></div></body></tt>',
          });
        }
        return _jsonResponse({'error': 'not found'}, statusCode: 404);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final provider = LyricsPlusTtmlProvider(dio: dio);

      final doc = await provider.fetchLyrics(sampleQuery);
      expect(adapter.requestedUris.length, 2);
      expect(adapter.requestedUris[1].queryParameters['duration'], '250');
      expect(doc, isNotNull);
      expect(doc!.source, LyricsProviderType.betterLyricsCompat);
      expect(doc.attribution?.providerName, 'LyricsPlus (apple)');
      expect(doc.syncLevel, LyricsSyncLevel.syllable);
      expect(doc.lines.single.text, 'Explorer');
      expect(doc.lines.single.translationsByLang['ja'], '探検者');

      // 404 handling
      final notFoundAdapter = _StubHttpClientAdapter(
        (_) async => _jsonResponse({'status': 404}, statusCode: 404),
      );
      final notFoundProvider = LyricsPlusTtmlProvider(
        dio: Dio()..httpClientAdapter = notFoundAdapter,
      );
      expect(await notFoundProvider.fetchLyrics(sampleQuery), isNull);
    });

    test('LyricsRepository falls back from Unison 404 to LyricsPlus TTML with translations and prefers equal-tier embedded translations', () async {
      final adapter = _StubHttpClientAdapter((options) async {
        if (options.uri.host == 'unison.betterlyrics.org') {
          return _jsonResponse({'success': false}, statusCode: 404);
        }
        if (options.uri.host == 'lyricsplus.prjktla.my.id') {
          return _jsonResponse({
            'processingTime': {
              'winnerSource': 'apple',
              'selectedSongMetadata': {'duration': 250},
            },
            'ttml':
                '<tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal">'
                '<head><metadata><iTunesMetadata><translations><translation type="subtitle" xml:lang="en-US">'
                '<text for="L1">Into the galaxy</text>'
                '</translation></translations></iTunesMetadata></metadata></head>'
                '<body><div><p begin="00:02.000" end="00:05.000" itunes:key="L1">'
                '<span begin="00:02.000" end="00:05.000">銀河へ</span></p></div></body></tt>',
          });
        }
        return _jsonResponse({'unexpected': true}, statusCode: 500);
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final repo = LyricsRepository(
        providers: [
          UnisonLyricsProvider(dio: dio),
          LyricsPlusTtmlProvider(dio: dio),
          LrclibLyricsProvider(dio: dio),
        ],
      );

      final outcome = await repo.getLyrics(sampleQuery);
      expect(outcome.attemptedProviders, ['Unison', 'LyricsPlus']);
      expect(outcome.document.syncLevel, LyricsSyncLevel.syllable);
      expect(outcome.document.hasEmbeddedTranslations, isTrue);
      expect(
        outcome.document
            .resolveEmbeddedTranslations('en')
            .lines
            .first
            .translation,
        'Into the galaxy',
      );

      // Equal syncLevel: prefer line-synced provider with embedded translations
      final lineOnlyAdapter = _StubHttpClientAdapter((options) async {
        if (options.uri.host == 'unison.betterlyrics.org') {
          return _jsonResponse({
            'success': true,
            'data': {
              'lyrics': '[00:01.00] Plain line',
              'format': 'lrc',
              'syncType': 'linesync',
            },
          });
        }
        if (options.uri.host == 'lrclib.net' &&
            options.uri.path == '/api/get') {
          return _jsonResponse({
            'id': 2,
            'trackName': 'Explorer',
            'artistName': 'Justice',
            'instrumental': false,
            'syncedLyrics': '[00:01.00] Plain line\n[00:01.00] 対訳つき行\n[00:04.00] Next line\n[00:04.00] 次の行',
          });
        }
        return _jsonResponse({}, statusCode: 404);
      });

      final repoEqual = LyricsRepository(
        providers: [
          UnisonLyricsProvider(dio: Dio()..httpClientAdapter = lineOnlyAdapter),
          LrclibLyricsProvider(dio: Dio()..httpClientAdapter = lineOnlyAdapter),
        ],
      );
      final equalOutcome = await repoEqual.getLyrics(sampleQuery);
      expect(equalOutcome.document.source, LyricsProviderType.lrclib);
      expect(equalOutcome.document.lines.first.translation, '対訳つき行');
    });

    test('LrclibLyricsProvider /api/search prefers bilingual candidate over translation-less candidate at same sync level', () async {
      final adapter = _StubHttpClientAdapter((options) async {
        if (options.uri.path == '/api/get') {
          return _jsonResponse({}, statusCode: 404);
        }
        if (options.uri.path == '/api/search') {
          return _jsonResponse([
            {
              'trackName': 'Explorer',
              'artistName': 'Justice',
              'duration': 250,
              'syncedLyrics': '[00:01.00] First line\n[00:04.00] Second line',
            },
            {
              'trackName': 'Explorer',
              'artistName': 'Justice',
              'duration': 251,
              'syncedLyrics': '[00:01.00] First line\n[00:01.00] 最初の行\n[00:04.00] Second line\n[00:04.00] 次の行',
            },
          ]);
        }
        return _jsonResponse({}, statusCode: 404);
      });

      final provider = LrclibLyricsProvider(
        dio: Dio()..httpClientAdapter = adapter,
      );
      final doc = await provider.fetchLyrics(sampleQuery);
      expect(doc, isNotNull);
      expect(doc!.lines.first.translation, '最初の行');
    });
  });

  group('LyricsOffsetStore', () {
    test('persists, loads, and resets offset per track key', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LyricsOffsetStore();

      expect(await store.loadOffsetMs('track_A'), 0);
      await store.saveOffsetMs('track_A', -350);
      await store.saveOffsetMs('track_B', 200);

      expect(await store.loadOffsetMs('track_A'), -350);
      expect(await store.loadOffsetMs('track_B'), 200);

      await store.resetOffsetMs('track_A');
      expect(await store.loadOffsetMs('track_A'), 0);
      expect(await store.loadOffsetMs('track_B'), 200);
    });

    test('persists song and video offsets separately and distinguishes unset null from explicit 0', () async {
      SharedPreferences.setMockInitialValues({
        'lyrics_offset_ms::track_A': 300,
      });
      final store = LyricsOffsetStore();

      expect(await store.loadOffsetMs('track_A'), 300);
      expect(await store.loadVideoOffsetMs('track_A'), isNull);
      expect(await store.loadOffsets('track_A'), (
        songOffsetMs: 300,
        videoOffsetMs: null,
      ));

      await store.saveVideoOffsetMs('track_A', -450);
      expect(await store.loadOffsetMs('track_A'), 300);
      expect(await store.loadVideoOffsetMs('track_A'), -450);
      expect(await store.loadOffsets('track_A'), (
        songOffsetMs: 300,
        videoOffsetMs: -450,
      ));

      await store.saveOffsetMs('track_A', 120);
      expect(await store.loadOffsetMs('track_A'), 120);
      expect(await store.loadVideoOffsetMs('track_A'), -450);

      // Resetting video offset stores 0 explicitly rather than removing the key.
      await store.resetVideoOffsetMs('track_A');
      expect(await store.loadVideoOffsetMs('track_A'), 0);
      expect(await store.loadOffsetMs('track_A'), 120);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('lyrics_video_offset_ms::track_A'), isTrue);
      expect(prefs.getInt('lyrics_video_offset_ms::track_A'), 0);

      // Empty keys return defaults without writing.
      expect(await store.loadVideoOffsetMs('   '), isNull);
      expect(await store.loadOffsets(''), (
        songOffsetMs: 0,
        videoOffsetMs: null,
      ));
    });
  });
}
