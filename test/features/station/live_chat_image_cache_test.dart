import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/cache/lyrics_cache_store.dart';
import 'package:ytm_lyrics_ios/features/station/data/live_chat_image_cache.dart';
import 'package:ytm_lyrics_ios/features/station/data/live_chat_image_cache_io.dart';
import 'package:ytm_lyrics_ios/features/station/data/live_chat_image_cache_stub.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/live_chat_image.dart';

/// Builds a valid RGB PNG of [width] x [height] with optional extra bytes in an
/// ancillary `tEXt` chunk to reach deterministic file sizes in cache tests.
Uint8List _buildValidPng({
  int width = 1,
  int height = 1,
  int extraTextBytes = 0,
}) {
  final out = BytesBuilder();
  out.add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  void writeChunk(String type, List<int> data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length);
    final typeBytes = ascii.encode(type);
    final crcInput = Uint8List(4 + data.length)
      ..setRange(0, 4, typeBytes)
      ..setRange(4, 4 + data.length, data);
    final crcBytes = ByteData(4)..setUint32(0, _crc32(crcInput));
    out.add(lenBytes.buffer.asUint8List());
    out.add(typeBytes);
    out.add(data);
    out.add(crcBytes.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 2) // RGB
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  writeChunk('IHDR', ihdr.buffer.asUint8List());

  if (extraTextBytes > 0) {
    writeChunk('tEXt', List<int>.filled(extraTextBytes, 0x41));
  }

  final rowSize = 1 + width * 3;
  final raw = Uint8List(rowSize * height);
  writeChunk('IDAT', zlib.encode(raw));
  writeChunk('IEND', const <int>[]);
  return out.toBytes();
}

int _crc32(Uint8List data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return crc ^ 0xFFFFFFFF;
}

/// Builds a valid PNG of exact target byte size (at least 100 bytes).
Uint8List _pngOfSize(int targetBytes) {
  final base = _buildValidPng();
  // Adding a tEXt chunk adds 12 bytes of overhead + payload bytes.
  final extra = targetBytes - base.length - 12;
  expect(extra, greaterThan(0));
  final bytes = _buildValidPng(extraTextBytes: extra);
  expect(bytes.length, targetBytes);
  return bytes;
}

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  )
  handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options, requestStream, cancelFuture);

  @override
  void close({bool force = false}) {}
}

class _MemoryLiveChatCache implements LiveChatImageCache {
  _MemoryLiveChatCache(this.bytesByUrl);

  final Map<String, Uint8List> bytesByUrl;
  final List<String> invalidatedUrls = <String>[];

  @override
  Future<Uint8List> load(String url) async {
    final data = bytesByUrl[url];
    if (data == null) {
      throw const LiveChatImageException(LiveChatImageErrorKind.network);
    }
    return data;
  }

  @override
  Future<void> invalidate(String url) async {
    invalidatedUrls.add(url);
    bytesByUrl.remove(url);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DeviceLog.clearForTest();
    tempDir = Directory.systemTemp.createTempSync('live_chat_image_cache_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  group('LiveChatImageUrl strict validation', () {
    test('accepts allowed HTTPS and protocol-relative hosts', () {
      expect(
        LiveChatImageUrl.normalize('https://yt3.ggpht.com/abc=w48-h48-c-k-nd'),
        'https://yt3.ggpht.com/abc=w48-h48-c-k-nd',
      );
      expect(
        LiveChatImageUrl.normalize('//lh3.googleusercontent.com/sticker.png'),
        'https://lh3.googleusercontent.com/sticker.png',
      );
      expect(
        LiveChatImageUrl.normalize('https://i.ytimg.com/vi/x/hq.png'),
        'https://i.ytimg.com/vi/x/hq.png',
      );
      expect(
        LiveChatImageUrl.normalize('https://fonts.gstatic.com/s/e/72.png'),
        'https://fonts.gstatic.com/s/e/72.png',
      );
      expect(
        LiveChatImageUrl.normalize('https://ggpht.com:443/root.png'),
        isNotNull,
      );
    });

    test('rejects spoofed hosts, non-HTTPS, custom ports, and userinfo', () {
      const rejected = <String?>[
        null,
        '',
        '   ',
        'http://yt3.ggpht.com/a.png',
        'https://evilggpht.com/a.png',
        'https://ggpht.com.evil.example/a.png',
        'https://user:pass@yt3.ggpht.com/a.png',
        'https://yt3.ggpht.com:8443/a.png',
        'https://127.0.0.1/a.png',
        'https://yt3.ggpht.com./a.png',
        'https://a..ggpht.com/a.png',
        'file:///etc/passwd',
        'data:image/png;base64,iVBORw0KGgo=',
      ];
      for (final raw in rejected) {
        expect(LiveChatImageUrl.normalize(raw), isNull, reason: 'raw=$raw');
      }
    });
  });

  group('IoLiveChatImageCache LRU, limits, concurrency, and transport', () {
    test('hits disk without network and persists SHA-256 filenames only', () async {
      final png = _pngOfSize(300);
      const url = 'https://yt3.ggpht.com/secret-emoji-path=w48-h48-c-k-nd';
      var fetchCount = 0;

      final cache = IoLiveChatImageCache(
        directoryProvider: () async => tempDir,
        fetcher: (normalized, _) async {
          fetchCount++;
          return png;
        },
      );

      final first = await cache.load(url);
      expect(first, png);
      expect(fetchCount, 1);

      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.length, 1);
      final expectedHash = sha256.convert(utf8.encode(url)).toString();
      final actualName = files.single.uri.pathSegments.last;
      expect(actualName, expectedHash);
      expect(actualName.contains('ggpht'), isFalse);
      expect(actualName.contains('secret'), isFalse);

      final second = await cache.load(url);
      expect(second, png);
      expect(fetchCount, 1);

      // Fresh cache instance picks up existing disk entry without network call.
      final freshCache = IoLiveChatImageCache(
        directoryProvider: () async => tempDir,
        fetcher: (_, _) async {
          fetchCount++;
          return png;
        },
      );
      final third = await freshCache.load(url);
      expect(third, png);
      expect(fetchCount, 1);
    });

    test('updates LRU order on hit and never exceeds maxTotalBytes', () async {
      var now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final bytesA = _pngOfSize(400);
      final bytesB = _pngOfSize(400);
      final bytesC = _pngOfSize(400);
      const urlA = 'https://yt3.ggpht.com/a.png';
      const urlB = 'https://yt3.ggpht.com/b.png';
      const urlC = 'https://yt3.ggpht.com/c.png';
      final fetched = <String>[];

      final cache = IoLiveChatImageCache(
        directoryProvider: () async => tempDir,
        now: () => now,
        maxTotalBytes: 900,
        fetcher: (url, _) async {
          fetched.add(url);
          if (url == urlA) return bytesA;
          if (url == urlB) return bytesB;
          return bytesC;
        },
      );

      await cache.load(urlA); // t=0, disk=400
      now = now.add(const Duration(seconds: 1));
      await cache.load(urlB); // t=1, disk=800
      now = now.add(const Duration(seconds: 1));
      await cache.load(urlA); // t=2, hit touches A (order: B oldest, A newest)
      now = now.add(const Duration(seconds: 1));
      await cache.load(urlC); // t=3, disk would be 1200 -> evicts B -> 800

      int diskBytes() => tempDir.listSync().whereType<File>().fold<int>(
        0,
        (sum, f) => sum + f.lengthSync(),
      );

      expect(diskBytes(), 800);
      expect(diskBytes(), lessThanOrEqualTo(900));
      expect(fetched, [urlA, urlB, urlC]);

      // A must still be a disk hit; B was evicted and must re-fetch.
      await cache.load(urlA);
      expect(fetched.length, 3);
      now = now.add(const Duration(seconds: 1));
      await cache.load(urlB);
      expect(fetched.length, 4);
      expect(diskBytes(), lessThanOrEqualTo(900));
    });

    test(
      'startup scan removes orphan .tmp / invalid files and enforces cap',
      () async {
        final png = _pngOfSize(350);
        const url1 = 'https://yt3.ggpht.com/old1.png';
        const url2 = 'https://yt3.ggpht.com/old2.png';
        const url3 = 'https://yt3.ggpht.com/new3.png';
        final h1 = sha256.convert(utf8.encode(url1)).toString();
        final h2 = sha256.convert(utf8.encode(url2)).toString();
        final h3 = sha256.convert(utf8.encode(url3)).toString();

        File('${tempDir.path}/orphan.1.tmp').writeAsBytesSync(png);
        File('${tempDir.path}/not-a-hash.png').writeAsBytesSync(png);
        File('${tempDir.path}/$h1')
          ..writeAsBytesSync(png)
          ..setLastModifiedSync(DateTime.utc(2026, 1, 1));
        File('${tempDir.path}/$h2')
          ..writeAsBytesSync(png)
          ..setLastModifiedSync(DateTime.utc(2026, 1, 2));
        File('${tempDir.path}/$h3')
          ..writeAsBytesSync(png)
          ..setLastModifiedSync(DateTime.utc(2026, 1, 3));

        var fetches = 0;
        final cache = IoLiveChatImageCache(
          directoryProvider: () async => tempDir,
          maxTotalBytes: 750,
          fetcher: (_, _) async {
            fetches++;
            return png;
          },
        );

        // Reading url3 triggers initial scan: removes orphan/invalid and evicts h1.
        final res = await cache.load(url3);
        expect(res, png);
        expect(fetches, 0);
        expect(File('${tempDir.path}/orphan.1.tmp').existsSync(), isFalse);
        expect(File('${tempDir.path}/not-a-hash.png').existsSync(), isFalse);
        expect(File('${tempDir.path}/$h1').existsSync(), isFalse);
        expect(File('${tempDir.path}/$h2').existsSync(), isTrue);
        expect(File('${tempDir.path}/$h3').existsSync(), isTrue);
        final total = tempDir.listSync().whereType<File>().fold<int>(
          0,
          (sum, f) => sum + f.lengthSync(),
        );
        expect(total, 700);
        expect(total, lessThanOrEqualTo(750));

        // Deterministic tie-breaker when files share the exact same modified
        // timestamp: lexicographically smallest hash key is evicted first.
        final tieDir = Directory.systemTemp.createTempSync('live_chat_tie_');
        addTearDown(() => tieDir.deleteSync(recursive: true));
        final sameTime = DateTime.utc(2026, 6, 1, 0, 0, 0);
        final tieHashes = <String>[h1, h2, h3]..sort();
        for (final h in tieHashes) {
          File('${tieDir.path}/$h')
            ..writeAsBytesSync(png)
            ..setLastModifiedSync(sameTime);
        }
        final tieCache = IoLiveChatImageCache(
          directoryProvider: () async => tieDir,
          maxTotalBytes: 750,
          fetcher: (_, _) async => png,
        );
        // Trigger initial scan with a URL matching the highest hash.
        final keepUrl = [url1, url2, url3].firstWhere(
          (u) => sha256.convert(utf8.encode(u)).toString() == tieHashes.last,
        );
        await tieCache.load(keepUrl);
        expect(File('${tieDir.path}/${tieHashes[0]}').existsSync(), isFalse);
        expect(File('${tieDir.path}/${tieHashes[1]}').existsSync(), isTrue);
        expect(File('${tieDir.path}/${tieHashes[2]}').existsSync(), isTrue);
      },
    );

    test(
      'deduplicates concurrent same-URL loads and caps parallelism at 6',
      () async {
        final png = _pngOfSize(250);
        const sharedUrl = 'https://yt3.ggpht.com/dedup.png';
        var sharedCalls = 0;
        final sharedGate = Completer<void>();

        final dedupCache = IoLiveChatImageCache(
          directoryProvider: () async => tempDir,
          fetcher: (_, _) async {
            sharedCalls++;
            await sharedGate.future;
            return png;
          },
        );

        final dupFutures = List.generate(5, (_) => dedupCache.load(sharedUrl));
        await Future<void>.delayed(Duration.zero);
        sharedGate.complete();
        final dupResults = await Future.wait(dupFutures);
        expect(sharedCalls, 1);
        for (final bytes in dupResults) {
          expect(bytes, png);
        }

        // Semaphore cap of 6 concurrent fetches across 10 distinct URLs.
        var active = 0;
        var maxActive = 0;
        final semDir = Directory.systemTemp.createTempSync('live_chat_sem_');
        addTearDown(() => semDir.deleteSync(recursive: true));
        final semCache = IoLiveChatImageCache(
          directoryProvider: () async => semDir,
          maxConcurrentFetches: 6,
          fetcher: (_, _) async {
            active++;
            if (active > maxActive) maxActive = active;
            await Future<void>.delayed(const Duration(milliseconds: 15));
            active--;
            return png;
          },
        );

        await Future.wait(
          List.generate(
            10,
            (i) => semCache.load('https://yt3.ggpht.com/u$i.png'),
          ),
        );
        expect(maxActive, 6);

        // Sustained second wave after draining queued waiters still reaches
        // full configured parallelism (6) without slot drift.
        maxActive = 0;
        await Future.wait(
          List.generate(
            12,
            (i) => semCache.load('https://yt3.ggpht.com/w2_$i.png'),
          ),
        );
        expect(maxActive, 6);
        expect(active, 0);
      },
    );

    test(
      'concurrent reads and eviction-heavy writes never throw or exceed cap',
      () async {
        final png = _pngOfSize(300);
        final cache = IoLiveChatImageCache(
          directoryProvider: () async => tempDir,
          maxTotalBytes: 950,
          fetcher: (_, _) async => png,
        );

        final urls = List.generate(12, (i) => 'https://yt3.ggpht.com/r$i.png');
        await Future.wait([
          for (final url in urls) cache.load(url),
          for (var i = 0; i < 6; i++) cache.load(urls[i]),
        ]);

        final total = tempDir.listSync().whereType<File>().fold<int>(
          0,
          (sum, f) => sum + f.lengthSync(),
        );
        expect(total, lessThanOrEqualTo(950));
      },
    );

    test('Dio stream rejects 3xx redirects, Content-Length > limit, chunked > limit, non-image, and sanitizes errors', () async {
      final validPng = _pngOfSize(300);
      var chunkEmittedCount = 0;
      var chunkCancelled = false;
      var contentLengthCancelled = false;
      RequestOptions? capturedOptions;

      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpAdapter((
        options,
        _,
        cancelFuture,
      ) async {
        capturedOptions = options;
        final path = options.uri.path;
        if (path == '/redirect') {
          return ResponseBody.fromBytes(
            const <int>[],
            302,
            headers: {
              'location': ['https://evil.example/a.png'],
            },
          );
        }
        if (path == '/declared-big') {
          unawaited(cancelFuture?.then((_) => contentLengthCancelled = true));
          return ResponseBody(
            const Stream<Uint8List>.empty(),
            200,
            headers: {
              Headers.contentLengthHeader: ['5000'],
            },
          );
        }
        if (path == '/chunked-big') {
          unawaited(cancelFuture?.then((_) => chunkCancelled = true));
          final controller = StreamController<Uint8List>();
          controller.onCancel = () {
            chunkCancelled = true;
          };
          Future<void>(() async {
            for (var i = 0; i < 10; i++) {
              if (controller.isClosed || chunkCancelled) break;
              chunkEmittedCount++;
              controller.add(Uint8List.fromList(List<int>.filled(300, 0x89)));
              await Future<void>.delayed(Duration.zero);
            }
            if (!controller.isClosed) {
              await controller.close();
            }
          });
          return ResponseBody(controller.stream, 200);
        }
        if (path == '/html') {
          return ResponseBody.fromString('<html>not an image</html>', 200);
        }
        if (path == '/dio-error') {
          throw DioException(
            requestOptions: options,
            message:
                'SECRET_URL_LEAK https://yt3.ggpht.com/dio-error?token=xyz',
          );
        }
        return ResponseBody.fromBytes(validPng, 200);
      });

      final cache = IoLiveChatImageCache(
        directoryProvider: () async => tempDir,
        dio: dio,
        maxItemBytes: 1000,
      );

      // Valid load checks options (no redirects, no cookies/auth, stream).
      expect(await cache.load('https://yt3.ggpht.com/ok'), validPng);
      expect(capturedOptions?.responseType, ResponseType.stream);
      expect(capturedOptions?.followRedirects, isFalse);
      expect(capturedOptions?.maxRedirects, 0);
      expect(capturedOptions?.headers.containsKey('cookie'), isFalse);
      expect(capturedOptions?.headers.containsKey('authorization'), isFalse);

      // 302 redirect rejected without following.
      await expectLater(
        cache.load('https://yt3.ggpht.com/redirect'),
        throwsA(
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.network,
          ),
        ),
      );

      // Content-Length exceeding maxItemBytes aborts and cancels.
      await expectLater(
        cache.load('https://yt3.ggpht.com/declared-big'),
        throwsA(
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.tooLarge,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(contentLengthCancelled, isTrue);

      // Chunked transfer without Content-Length aborts mid-stream without loading all chunks.
      await expectLater(
        cache.load('https://yt3.ggpht.com/chunked-big'),
        throwsA(
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.tooLarge,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(chunkCancelled, isTrue);
      expect(chunkEmittedCount, lessThan(10));

      // Non-image HTML payload rejected by magic-byte check and not saved.
      await expectLater(
        cache.load('https://yt3.ggpht.com/html'),
        throwsA(
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.invalidImage,
          ),
        ),
      );

      // Raw DioException message/URL never escapes to caller or DeviceLog.
      Object? caught;
      try {
        await cache.load('https://yt3.ggpht.com/dio-error');
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<LiveChatImageException>());
      expect(caught.toString(), 'LiveChatImageException(network)');
      expect(caught.toString().contains('SECRET_URL_LEAK'), isFalse);
      expect(caught.toString().contains('ggpht.com'), isFalse);
      expect(DeviceLog.dump(), isEmpty);
    });

    test('enforces 60s failure cooldown, recovers after expiry, supports invalidate and unwritable disk', () async {
      var now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      final png = _pngOfSize(250);
      var attempts = 0;
      var shouldFail = true;
      const url = 'https://yt3.ggpht.com/flaky.png';

      final cache = IoLiveChatImageCache(
        directoryProvider: () async => tempDir,
        now: () => now,
        fetcher: (_, _) async {
          attempts++;
          if (shouldFail) throw StateError('boom');
          return png;
        },
      );

      await expectLater(
        cache.load(url),
        throwsA(
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.network,
          ),
        ),
      );
      expect(attempts, 1);

      // Within 60s cooldown: fails immediately without touching fetcher.
      now = now.add(const Duration(seconds: 30));
      await expectLater(
        cache.load(url),
        throwsA(
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.cooldown,
          ),
        ),
      );
      expect(attempts, 1);

      // Past 60s cooldown: retries and succeeds.
      shouldFail = false;
      now = now.add(const Duration(seconds: 31));
      expect(await cache.load(url), png);
      expect(attempts, 2);

      // invalidate removes disk entry so subsequent load fetches again.
      await cache.invalidate(url);
      expect(tempDir.listSync(), isEmpty);
      expect(await cache.load(url), png);
      expect(attempts, 3);

      // Unwritable/failing disk directory still returns network bytes cleanly.
      final disklessCache = IoLiveChatImageCache(
        directoryProvider: () async =>
            throw const FileSystemException('denied'),
        fetcher: (_, _) async => png,
      );
      expect(await disklessCache.load(url), png);
    });

    test(
      'LyricsCacheStore.clearAll() leaves live chat image cache intact',
      () async {
        final png = _pngOfSize(300);
        const url = 'https://yt3.ggpht.com/preserved.png';
        var fetches = 0;

        final imageCache = IoLiveChatImageCache(
          directoryProvider: () async => tempDir,
          fetcher: (_, _) async {
            fetches++;
            return png;
          },
        );
        await imageCache.load(url);
        expect(fetches, 1);
        expect(tempDir.listSync().whereType<File>().length, 1);

        final lyricsStore = LyricsCacheStore();
        await lyricsStore.clearAll();

        // Cached image file remains on disk and serves without network.
        expect(tempDir.listSync().whereType<File>().length, 1);
        expect(await imageCache.load(url), png);
        expect(fetches, 1);
      },
    );

    test('Web stub fails cleanly with unsupported error', () async {
      const stub = StubLiveChatImageCache();
      await expectLater(
        stub.load('https://yt3.ggpht.com/a.png'),
        throwsA(
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.unsupported,
          ),
        ),
      );
      await stub.invalidate('https://yt3.ggpht.com/a.png');
    });
  });

  group('LiveChatImageProvider decode bounds, eviction, and disposal', () {
    test('computeTargetSize preserves aspect ratio without upscaling', () {
      final s1 = LiveChatImageProvider.computeTargetSize(48, 48, 256);
      expect((s1.width, s1.height), (48, 48));
      final s2 = LiveChatImageProvider.computeTargetSize(512, 256, 256);
      expect((s2.width, s2.height), (256, 128));
      final s3 = LiveChatImageProvider.computeTargetSize(200, 400, 100);
      expect((s3.width, s3.height), (50, 100));
    });

    testWidgets(
      'decodes valid first frame, rejects >2048px bomb and corrupt data, evicts ImageCache, and logs nothing',
      (tester) async {
        const okUrl = 'https://yt3.ggpht.com/valid.png';
        const bombUrl = 'https://yt3.ggpht.com/bomb.png';
        const corruptUrl = 'https://yt3.ggpht.com/corrupt.png';

        final fakeCache = _MemoryLiveChatCache({
          okUrl: _buildValidPng(width: 4, height: 4),
          bombUrl: _buildValidPng(width: 2049, height: 1),
          // Valid PNG magic header followed by invalid payload.
          corruptUrl: Uint8List.fromList(const [
            0x89,
            0x50,
            0x4E,
            0x47,
            0x0D,
            0x0A,
            0x1A,
            0x0A,
            0x00,
            0x01,
            0x02,
          ]),
        });

        Future<Object?> resolveProvider(LiveChatImageProvider provider) async {
          final completer = Completer<Object?>();
          final stream = provider.resolve(ImageConfiguration.empty);
          late final ImageStreamListener listener;
          listener = ImageStreamListener(
            (info, _) {
              info.image.dispose();
              stream.removeListener(listener);
              if (!completer.isCompleted) completer.complete(null);
            },
            onError: (error, _) {
              stream.removeListener(listener);
              if (!completer.isCompleted) completer.complete(error);
            },
          );
          stream.addListener(listener);
          return completer.future;
        }

        // 1. Valid image decodes cleanly.
        final okProvider = LiveChatImageProvider(
          okUrl,
          maxDecodePx: 64,
          cache: fakeCache,
        );
        expect(
          await tester.runAsync(() => resolveProvider(okProvider)),
          isNull,
        );

        // 2. Oversized (>2048px) PNG is rejected, invalidated on disk, and evicted.
        final bombProvider = LiveChatImageProvider(
          bombUrl,
          maxDecodePx: 64,
          cache: fakeCache,
        );
        final bombError = await tester.runAsync(
          () => resolveProvider(bombProvider),
        );
        await tester.pump();
        expect(
          bombError,
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.invalidImage,
          ),
        );
        expect(fakeCache.invalidatedUrls, contains(bombUrl));
        expect(
          PaintingBinding.instance.imageCache
              .statusForKey(bombProvider)
              .pending,
          isFalse,
        );
        expect(
          PaintingBinding.instance.imageCache
              .statusForKey(bombProvider)
              .keepAlive,
          isFalse,
        );

        // 3. Corrupt PNG bytes fail decode, invalidate cache entry, and evict key.
        final corruptProvider = LiveChatImageProvider(
          corruptUrl,
          maxDecodePx: 64,
          cache: fakeCache,
        );
        final corruptError = await tester.runAsync(
          () => resolveProvider(corruptProvider),
        );
        await tester.pump();
        expect(
          corruptError,
          isA<LiveChatImageException>().having(
            (e) => e.kind,
            'kind',
            LiveChatImageErrorKind.invalidImage,
          ),
        );
        expect(fakeCache.invalidatedUrls, contains(corruptUrl));
        expect(
          PaintingBinding.instance.imageCache
              .statusForKey(corruptProvider)
              .keepAlive,
          isFalse,
        );
        expect(DeviceLog.dump(), isEmpty);
      },
    );
  });
}
