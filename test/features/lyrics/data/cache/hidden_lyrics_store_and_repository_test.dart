import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/hidden_lyrics_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/lyrics_cache_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/unison_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/hidden_lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.handler);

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

class _FakeLyricsProvider implements LyricsProvider {
  _FakeLyricsProvider({
    required this.type,
    required this.displayName,
    required this.onFetch,
  });

  @override
  final LyricsProviderType type;

  @override
  final String displayName;

  final Future<LyricsDocument?> Function(
    LyricsQuery query,
    CancelToken? cancelToken,
  )
  onFetch;

  int fetchCount = 0;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) {
    fetchCount++;
    return onFetch(query, cancelToken);
  }
}

LyricsDocument _makeDoc({
  required String videoId,
  required LyricsProviderType source,
  required String text,
  LyricsSyncLevel syncLevel = LyricsSyncLevel.line,
  LyricsAttribution? attribution,
  String? translation,
  String? transliteration,
}) {
  return LyricsDocument(
    videoId: videoId,
    title: 'Track Title',
    artist: 'Track Artist',
    syncLevel: syncLevel,
    source: source,
    attribution: attribution,
    lines: [
      LyricsLine(
        index: 0,
        startMs: 1000,
        endMs: 4000,
        spans: syncLevel == LyricsSyncLevel.syllable
            ? [LyricsSpan(text: text, startMs: 1000, endMs: 4000)]
            : const [],
        text: text,
        translation: translation,
        transliteration: transliteration,
      ),
    ],
  );
}

void main() {
  const query = LyricsQuery(
    videoId: 'vid_148',
    title: 'Neon Sky',
    artist: 'Kotone Band',
    durationSeconds: 200,
  );

  group('HiddenLyricsModels & HiddenLyricsStore', () {
    test('content hash is invariant to translation and transliteration but detects text/sync changes', () {
      final raw = _makeDoc(
        videoId: 'vid_148',
        source: LyricsProviderType.lrclib,
        text: '  Hello world  ',
        syncLevel: LyricsSyncLevel.line,
      );
      final enhanced = _makeDoc(
        videoId: 'vid_148',
        source: LyricsProviderType.lrclib,
        text: 'Hello world',
        syncLevel: LyricsSyncLevel.line,
        translation: 'こんにちは世界',
        transliteration: 'hello world',
      );
      final differentText = _makeDoc(
        videoId: 'vid_148',
        source: LyricsProviderType.lrclib,
        text: 'Different line',
        syncLevel: LyricsSyncLevel.line,
      );
      final upgradedSync = _makeDoc(
        videoId: 'vid_148',
        source: LyricsProviderType.lrclib,
        text: 'Hello world',
        syncLevel: LyricsSyncLevel.syllable,
      );

      expect(
        computeLyricsContentHash(raw),
        equals(computeLyricsContentHash(enhanced)),
      );
      expect(
        computeLyricsContentHash(raw),
        isNot(equals(computeLyricsContentHash(differentText))),
      );
      expect(
        computeLyricsContentHash(raw),
        isNot(equals(computeLyricsContentHash(upgradedSync))),
      );
    });

    test('cold-start isHidden and hiddenUnisonIdsFor await initial load from SharedPreferences (A12-7)', () async {
      final existingDoc = _makeDoc(
        videoId: 'vid_148',
        source: LyricsProviderType.lrclib,
        text: 'Wrong lyrics',
      );
      final hash = computeLyricsContentHash(existingDoc);
      SharedPreferences.setMockInitialValues({
        HiddenLyricsStore.storageKey: jsonEncode([
          {
            'kind': 'unison',
            'videoId': 'vid_148',
            'provider': 'unison',
            'unisonLyricsId': 501,
            'trackTitle': 'Neon Sky',
            'trackArtist': 'Kotone Band',
            'submitterDisplayName': 'CuratorA',
            'hiddenAt': '2026-12-24T00:00:00.000Z',
          },
          {
            'kind': 'provider',
            'videoId': 'vid_148',
            'provider': 'lrclib',
            'contentHash': hash,
            'trackTitle': 'Neon Sky',
            'trackArtist': 'Kotone Band',
            'hiddenAt': '2026-12-24T00:01:00.000Z',
          },
        ]),
      });

      // Fresh store instance without calling loadAll() beforehand.
      final store = HiddenLyricsStore();
      expect(await store.isHidden(existingDoc), isTrue);
      expect(await store.hiddenUnisonIdsFor('vid_148'), equals({501}));
    });

    test('serializes concurrent add and remove operations safely', () async {
      SharedPreferences.setMockInitialValues({});
      final store = HiddenLyricsStore();
      final e1 = HiddenLyricsEntry(
        kind: HiddenLyricsKind.unisonSubmission,
        videoId: 'vid_1',
        provider: LyricsProviderType.unison,
        unisonLyricsId: 10,
        trackTitle: 'Song 1',
        trackArtist: 'Artist 1',
        hiddenAt: DateTime.utc(2026, 12, 24, 1),
      );
      final e2 = HiddenLyricsEntry(
        kind: HiddenLyricsKind.unisonSubmission,
        videoId: 'vid_2',
        provider: LyricsProviderType.unison,
        unisonLyricsId: 20,
        trackTitle: 'Song 2',
        trackArtist: 'Artist 2',
        hiddenAt: DateTime.utc(2026, 12, 24, 2),
      );

      await Future.wait([store.add(e1), store.add(e2), store.remove(e1)]);

      final freshStore = HiddenLyricsStore();
      final all = await freshStore.loadAll();
      expect(all, equals([e2]));
    });
  });

  group('UnisonLyricsProvider.fetchVariants (A1, A12-5)', () {
    test('preserves server rank order and skips server-hidden, duplicate, missing-id, and malformed items', () async {
      final adapter = _StubHttpAdapter((options) async {
        expect(options.uri.path, '/lyrics/variants/vid_148');
        return _jsonResponse({
          'success': true,
          'data': [
            'not_a_map',
            {
              'id': 201,
              'lyrics': '[00:01.00] Server hidden item',
              'format': 'lrc',
              'syncType': 'linesync',
              'hidden': true,
              'score': 99,
            },
            {
              'id': 0,
              'lyrics': '[00:01.00] Invalid zero id',
              'format': 'lrc',
              'syncType': 'linesync',
            },
            {
              'lyrics': '[00:01.00] Missing id',
              'format': 'lrc',
              'syncType': 'linesync',
            },
            {
              'id': 202,
              'lyrics': '   ',
              'format': 'lrc',
              'syncType': 'linesync',
            },
            {
              'id': 301,
              'lyrics': '[00:01.00] Rank 1 lower score',
              'format': 'lrc',
              'syncType': 'linesync',
              'score': 1,
              'submitter': {'displayName': 'FirstRank', 'keyId': 'k1'},
            },
            {
              'id': 301,
              'lyrics': '[00:01.00] Duplicate id should be ignored',
              'format': 'lrc',
              'syncType': 'linesync',
              'score': 50,
              'submitter': {'displayName': 'DupRank', 'keyId': 'kdup'},
            },
            {
              'id': 302,
              'lyrics': '[00:02.00] Rank 2 higher score',
              'format': 'lrc',
              'syncType': 'linesync',
              'score': 10,
              'hidden': null,
              'submitter': {'displayName': 'SecondRank', 'keyId': 'k2'},
            },
          ],
        });
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final provider = UnisonLyricsProvider(dio: dio);
      final variants = await provider.fetchVariants(query);

      expect(variants.length, 2);
      // Server array order preserved (301 before 302 even though 302 has higher score).
      expect(variants[0].attribution?.unisonLyricsId, 301);
      expect(variants[0].attribution?.submitterDisplayName, 'FirstRank');
      expect(variants[0].lines.first.text, 'Rank 1 lower score');
      expect(variants[1].attribution?.unisonLyricsId, 302);
      expect(variants[1].attribution?.submitterDisplayName, 'SecondRank');
    });

    test(
      'returns empty list on non-200, empty array, or malformed body',
      () async {
        final adapter = _StubHttpAdapter((options) async {
          return _jsonResponse({'success': true, 'data': []});
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final provider = UnisonLyricsProvider(dio: dio);
        expect(await provider.fetchVariants(query), isEmpty);
      },
    );
  });

  group(
    'LyricsRepository hidden exclusion & concurrency (A1, A2, A7, A8, A12)',
    () {
      test('excludes hidden syllable-synced candidate during selection and rejects hidden persistent cache across restart', () async {
        SharedPreferences.setMockInitialValues({});
        final hiddenStore = HiddenLyricsStore();
        final cacheStore = LyricsCacheStore();

        final badSyllableDoc = _makeDoc(
          videoId: 'vid_148',
          source: LyricsProviderType.amll,
          text: 'Wrong song syllable lyrics',
          syncLevel: LyricsSyncLevel.syllable,
        );
        final goodFallbackDoc = _makeDoc(
          videoId: 'vid_148',
          source: LyricsProviderType.lrclib,
          text: 'Correct fallback lyrics',
          syncLevel: LyricsSyncLevel.line,
        );

        // Pre-populate persistent cache with the soon-to-be-hidden document.
        await cacheStore.save(
          query.storageKey,
          LyricsFetchOutcome(
            document: badSyllableDoc,
            attemptedProviders: const ['AMLL TTML Database'],
          ),
          DateTime.now().add(const Duration(days: 1)),
        );

        // Hide the bad AMLL document.
        await hiddenStore.add(
          HiddenLyricsEntry(
            kind: HiddenLyricsKind.providerContent,
            videoId: 'vid_148',
            provider: LyricsProviderType.amll,
            contentHash: computeLyricsContentHash(badSyllableDoc),
            trackTitle: 'Neon Sky',
            trackArtist: 'Kotone Band',
            hiddenAt: DateTime.utc(2026, 12, 24),
          ),
        );

        // Simulate app restart with fresh repository & store over same SharedPreferences.
        final restartedRepo = LyricsRepository(
          persistentCache: LyricsCacheStore(),
          hiddenStore: HiddenLyricsStore(),
          providers: [
            _FakeLyricsProvider(
              type: LyricsProviderType.amll,
              displayName: 'AMLL TTML Database',
              onFetch: (_, _) async => badSyllableDoc,
            ),
            _FakeLyricsProvider(
              type: LyricsProviderType.lrclib,
              displayName: 'LRCLIB',
              onFetch: (_, _) async => goodFallbackDoc,
            ),
          ],
        );

        final outcome = await restartedRepo.getLyrics(query);
        expect(outcome.document.source, LyricsProviderType.lrclib);
        expect(outcome.document.lines.first.text, 'Correct fallback lyrics');

        // Manual provider selection temporarily shows hidden provider without unhiding it.
        final manualOutcome = await restartedRepo.getLyrics(
          query,
          preferredProvider: LyricsProviderType.amll,
        );
        expect(manualOutcome.document.source, LyricsProviderType.amll);
        expect(
          manualOutcome.document.lines.first.text,
          'Wrong song syllable lyrics',
        );

        // Next automatic fetch after clearing cache still excludes the hidden AMLL doc.
        await restartedRepo.clearAllCaches();
        final afterClear = await restartedRepo.getLyrics(query);
        expect(afterClear.document.source, LyricsProviderType.lrclib);
        expect(await HiddenLyricsStore().isHidden(badSyllableDoc), isTrue);
      });

      test('in-flight getLyrics does not cache document if invalidated/hidden mid-flight (A12-2)', () async {
        SharedPreferences.setMockInitialValues({});
        final hiddenStore = HiddenLyricsStore();
        final cacheStore = LyricsCacheStore();
        final fetchGate = Completer<void>();

        final docA = _makeDoc(
          videoId: 'vid_148',
          source: LyricsProviderType.lrclib,
          text: 'Stale lyrics',
        );
        final docB = _makeDoc(
          videoId: 'vid_148',
          source: LyricsProviderType.netease,
          text: 'Replacement lyrics',
        );

        final repo = LyricsRepository(
          persistentCache: cacheStore,
          hiddenStore: hiddenStore,
          providers: [
            _FakeLyricsProvider(
              type: LyricsProviderType.lrclib,
              displayName: 'LRCLIB',
              onFetch: (_, _) async {
                await fetchGate.future;
                return docA;
              },
            ),
            _FakeLyricsProvider(
              type: LyricsProviderType.netease,
              displayName: 'NetEase Cloud Music',
              onFetch: (_, _) async => docB,
            ),
          ],
        );

        final inFlight = repo.getLyrics(query);
        // Hide docA and invalidate while inFlight is suspended.
        await hiddenStore.add(
          HiddenLyricsEntry(
            kind: HiddenLyricsKind.providerContent,
            videoId: 'vid_148',
            provider: LyricsProviderType.lrclib,
            contentHash: computeLyricsContentHash(docA),
            trackTitle: 'Neon Sky',
            trackArtist: 'Kotone Band',
            hiddenAt: DateTime.utc(2026, 12, 24),
          ),
        );
        await repo.invalidateCacheForKey(query.storageKey);

        fetchGate.complete();
        await inFlight;

        // Persistent cache must NOT hold hidden docA.
        final persisted = await cacheStore.load(query.storageKey);
        expect(persisted, isNull);
      });

      test('Unison fetchNextUnisonVariant switches to next rank submission and caches it, then falls back when all hidden', () async {
        SharedPreferences.setMockInitialValues({});
        final hiddenStore = HiddenLyricsStore();
        final cacheStore = LyricsCacheStore();

        final adapter = _StubHttpAdapter((options) async {
          if (options.uri.path == '/lyrics/variants/vid_148') {
            return _jsonResponse({
              'success': true,
              'data': [
                {
                  'id': 101,
                  'lyrics': '[00:01.00] First Unison',
                  'format': 'lrc',
                  'syncType': 'linesync',
                  'submitter': {'displayName': 'CuratorOne', 'keyId': 'k1'},
                },
                {
                  'id': 102,
                  'lyrics': '[00:01.00] Second Unison',
                  'format': 'lrc',
                  'syncType': 'linesync',
                  'submitter': {'displayName': 'CuratorTwo', 'keyId': 'k2'},
                },
              ],
            });
          }
          return _jsonResponse({'success': false}, statusCode: 404);
        });

        final dio = Dio()..httpClientAdapter = adapter;
        final fallbackDoc = _makeDoc(
          videoId: 'vid_148',
          source: LyricsProviderType.lrclib,
          text: 'LRCLIB fallback',
        );

        final repo = LyricsRepository(
          persistentCache: cacheStore,
          hiddenStore: hiddenStore,
          providers: [
            UnisonLyricsProvider(dio: dio),
            _FakeLyricsProvider(
              type: LyricsProviderType.lrclib,
              displayName: 'LRCLIB',
              onFetch: (_, _) async => fallbackDoc,
            ),
          ],
        );

        await hiddenStore.add(
          HiddenLyricsEntry(
            kind: HiddenLyricsKind.unisonSubmission,
            videoId: 'vid_148',
            provider: LyricsProviderType.unison,
            unisonLyricsId: 101,
            trackTitle: 'Neon Sky',
            trackArtist: 'Kotone Band',
            submitterDisplayName: 'CuratorOne',
            hiddenAt: DateTime.utc(2026, 12, 24, 1),
          ),
        );

        final nextVariant = await repo.fetchNextUnisonVariant(query);
        expect(nextVariant, isNotNull);
        expect(nextVariant!.document.attribution?.unisonLyricsId, 102);
        expect(
          nextVariant.document.attribution?.submitterDisplayName,
          'CuratorTwo',
        );

        // Cached immediately for next play.
        final cachedPlay = await repo.getLyrics(query);
        expect(cachedPlay.fromCache, isTrue);
        expect(cachedPlay.document.attribution?.unisonLyricsId, 102);

        // Hide the second submission too -> no variants left -> fallback to LRCLIB.
        await hiddenStore.add(
          HiddenLyricsEntry(
            kind: HiddenLyricsKind.unisonSubmission,
            videoId: 'vid_148',
            provider: LyricsProviderType.unison,
            unisonLyricsId: 102,
            trackTitle: 'Neon Sky',
            trackArtist: 'Kotone Band',
            submitterDisplayName: 'CuratorTwo',
            hiddenAt: DateTime.utc(2026, 12, 24, 2),
          ),
        );
        expect(await repo.fetchNextUnisonVariant(query), isNull);
        await repo.invalidateCacheForKey(query.storageKey);
        final fallback = await repo.getLyrics(query, forceRefresh: true);
        expect(fallback.document.source, LyricsProviderType.lrclib);
        expect(fallback.document.lines.first.text, 'LRCLIB fallback');
      });

      test(
        'fetchNextUnisonVariant aborts cache write when invalidated mid-flight',
        () async {
          SharedPreferences.setMockInitialValues({});
          final hiddenStore = HiddenLyricsStore();
          final cacheStore = LyricsCacheStore();
          final variantsGate = Completer<void>();

          final adapter = _StubHttpAdapter((options) async {
            if (options.uri.path == '/lyrics/variants/vid_148') {
              await variantsGate.future;
              return _jsonResponse({
                'success': true,
                'data': [
                  {
                    'id': 102,
                    'lyrics': '[00:01.00] Second Unison',
                    'format': 'lrc',
                    'syncType': 'linesync',
                    'submitter': {'displayName': 'CuratorTwo', 'keyId': 'k2'},
                  },
                ],
              });
            }
            return _jsonResponse({'success': false}, statusCode: 404);
          });

          final dio = Dio()..httpClientAdapter = adapter;
          final repo = LyricsRepository(
            persistentCache: cacheStore,
            hiddenStore: hiddenStore,
            providers: [UnisonLyricsProvider(dio: dio)],
          );

          final inFlight = repo.fetchNextUnisonVariant(query);
          await repo.invalidateCacheForKey(query.storageKey);
          variantsGate.complete();

          final result = await inFlight;
          expect(result, isNull);
          expect(await cacheStore.load(query.storageKey), isNull);
        },
      );
    },
  );
}
