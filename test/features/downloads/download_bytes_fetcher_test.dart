import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';

Uint8List _patternBytes(int length) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = (i * 31 + 7) & 0xff;
  }
  return out;
}

Future<({HttpServer server, Uri baseUri})> _startServer(
  FutureOr<void> Function(HttpRequest request) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((req) async {
    try {
      await handler(req);
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  });
  return (server: server, baseUri: Uri.http('127.0.0.1:${server.port}', '/'));
}

DownloadBytesFetcher _createFetcher() {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  return container.read(downloadBytesFetcherProvider);
}

void main() {
  group('downloadBytesFetcherProvider (Range & completeness)', () {
    test('returns full bytes for 200 when server ignores Range', () async {
      final payload = _patternBytes(4096);
      final seenRanges = <String?>[];
      final seenAcceptEncoding = <String?>[];
      final (:server, :baseUri) = await _startServer((req) async {
        seenRanges.add(req.headers.value(HttpHeaders.rangeHeader));
        seenAcceptEncoding.add(
          req.headers.value(HttpHeaders.acceptEncodingHeader),
        );
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('audio', 'mp4');
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      final progress = <(int, int)>[];
      final result = await fetcher(
        baseUri.resolve('track.m4a').toString(),
        headers: const {'Range': 'bytes=0-', 'User-Agent': 'KotoneTest/1.0'},
        onReceiveProgress: (r, t) => progress.add((r, t)),
      );

      expect(seenRanges, ['bytes=0-']);
      expect(seenAcceptEncoding, ['identity']);
      expect(result.bytes, payload);
      expect(result.contentType, 'audio/mp4');
      expect(progress, isNotEmpty);
      expect(progress.last, (payload.length, payload.length));
    });

    test('accepts 200 chunked response without Content-Length', () async {
      final payload = _patternBytes(2048);
      final (:server, :baseUri) = await _startServer((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.chunkedTransferEncoding = true;
        req.response.headers.contentType = ContentType('audio', 'webm');
        req.response.add(payload.sublist(0, 1000));
        await req.response.flush();
        req.response.add(payload.sublist(1000));
        await req.response.close();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      final result = await fetcher(
        baseUri.resolve('chunked.webm').toString(),
        headers: const {'Range': 'bytes=0-'},
      );

      expect(result.bytes, payload);
      expect(result.contentType, 'audio/webm');
    });

    test(
      'returns full bytes for single 206 response covering full length',
      () async {
        final payload = _patternBytes(5000);
        final seenRanges = <String?>[];
        final seenAcceptEncoding = <String?>[];
        final (:server, :baseUri) = await _startServer((req) async {
          seenRanges.add(req.headers.value(HttpHeaders.rangeHeader));
          seenAcceptEncoding.add(
            req.headers.value(HttpHeaders.acceptEncodingHeader),
          );
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.contentType = ContentType('audio', 'mp4');
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-${payload.length - 1}/${payload.length}',
          );
          req.response.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
        });
        expect(server.port, greaterThan(0));

        final fetcher = _createFetcher();
        final progress = <(int, int)>[];
        final result = await fetcher(
          baseUri.resolve('single206.m4a').toString(),
          headers: const {'Range': 'bytes=0-'},
          onReceiveProgress: (r, t) => progress.add((r, t)),
        );

        expect(seenRanges, ['bytes=0-']);
        expect(seenAcceptEncoding, ['identity']);
        expect(result.bytes, payload);
        expect(result.contentType, 'audio/mp4');
        expect(progress, isNotEmpty);
        for (final (_, total) in progress) {
          expect(total, payload.length);
        }
        expect(progress.last.$1, payload.length);
      },
    );

    test('continues partial 206 responses until full length and emits monotonic progress', () async {
      final payload = _patternBytes(2500);
      const chunkSize = 1000;
      final seenRanges = <String?>[];
      final (:server, :baseUri) = await _startServer((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        seenRanges.add(range);
        final match = RegExp(r'^bytes=(\d+)-$').firstMatch(range ?? '');
        final start = int.parse(match!.group(1)!);
        final end = (start + chunkSize - 1).clamp(0, payload.length - 1);
        final slice = payload.sublist(start, end + 1);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.contentType = ContentType('audio', 'mp4');
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${payload.length}',
        );
        req.response.contentLength = slice.length;
        req.response.add(slice);
        await req.response.close();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      final progress = <(int, int)>[];
      final result = await fetcher(
        baseUri.resolve('multi206.m4a').toString(),
        headers: const {'Range': 'bytes=0-'},
        onReceiveProgress: (r, t) => progress.add((r, t)),
      );

      expect(seenRanges, ['bytes=0-', 'bytes=1000-', 'bytes=2000-']);
      expect(result.bytes, payload);
      expect(result.contentType, 'audio/mp4');
      expect(progress.length, greaterThanOrEqualTo(3));
      var prev = 0;
      for (final (received, total) in progress) {
        expect(received, greaterThanOrEqualTo(prev));
        expect(total, payload.length);
        prev = received;
      }
      expect(progress.last.$1, payload.length);
    });

    test('maps mid-stream disconnect on 200 to DioException connectionError with null response', () async {
      final (:server, :baseUri) = await _startServer((req) async {
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.add(
          ascii.encode(
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: audio/mp4\r\n'
            'Content-Length: 4000\r\n'
            'Connection: close\r\n'
            '\r\n',
          ),
        );
        socket.add(_patternBytes(500));
        await socket.flush();
        socket.destroy();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      await expectLater(
        () => fetcher(
          baseUri.resolve('drop200.m4a').toString(),
          headers: const {'Range': 'bytes=0-'},
        ),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.connectionError)
              .having((e) => e.response, 'response', isNull),
        ),
      );
    });

    test('maps mid-stream disconnect on 206 to DioException connectionError with null response', () async {
      final (:server, :baseUri) = await _startServer((req) async {
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.add(
          ascii.encode(
            'HTTP/1.1 206 Partial Content\r\n'
            'Content-Type: audio/mp4\r\n'
            'Content-Range: bytes 0-3999/4000\r\n'
            'Content-Length: 4000\r\n'
            'Connection: close\r\n'
            '\r\n',
          ),
        );
        socket.add(_patternBytes(600));
        await socket.flush();
        socket.destroy();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      await expectLater(
        () => fetcher(
          baseUri.resolve('drop206.m4a').toString(),
          headers: const {'Range': 'bytes=0-'},
        ),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.connectionError)
              .having((e) => e.response, 'response', isNull),
        ),
      );
    });

    test(
      'maps clean EOF short of 206 Content-Range length to connectionError',
      () async {
        final (:server, :baseUri) = await _startServer((req) async {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.chunkedTransferEncoding = true;
          req.response.headers.contentType = ContentType('audio', 'mp4');
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-999/1000',
          );
          req.response.add(_patternBytes(400));
          await req.response.close();
        });
        expect(server.port, greaterThan(0));

        final fetcher = _createFetcher();
        await expectLater(
          () => fetcher(
            baseUri.resolve('short206.m4a').toString(),
            headers: const {'Range': 'bytes=0-'},
          ),
          throwsA(
            isA<DioException>()
                .having((e) => e.type, 'type', DioExceptionType.connectionError)
                .having((e) => e.response, 'response', isNull),
          ),
        );
      },
    );

    test('fails when 206 body exceeds declared Content-Range length', () async {
      final (:server, :baseUri) = await _startServer((req) async {
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.chunkedTransferEncoding = true;
        req.response.headers.contentType = ContentType('audio', 'mp4');
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes 0-99/100',
        );
        req.response.add(_patternBytes(150));
        await req.response.close();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      await expectLater(
        () => fetcher(
          baseUri.resolve('over206.m4a').toString(),
          headers: const {'Range': 'bytes=0-'},
        ),
        throwsA(isA<DioException>()),
      );
    });

    test(
      'fails when 206 Content-Length conflicts with Content-Range',
      () async {
        final (:server, :baseUri) = await _startServer((req) async {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.contentType = ContentType('audio', 'mp4');
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-99/100',
          );
          req.response.contentLength = 120;
          req.response.add(_patternBytes(120));
          await req.response.close();
        });
        expect(server.port, greaterThan(0));

        final fetcher = _createFetcher();
        await expectLater(
          () => fetcher(
            baseUri.resolve('cl_conflict.m4a').toString(),
            headers: const {'Range': 'bytes=0-'},
          ),
          throwsA(isA<DioException>()),
        );
      },
    );

    for (final entry in <(String, String?)>[
      ('missing Content-Range', null),
      ('malformed Content-Range', 'items 0-99/100'),
      ('unknown total (*)', 'bytes 0-99/*'),
      ('non-zero start at offset 0', 'bytes 10-99/100'),
    ]) {
      test(
        'falls back once without Range when initial 206 has ${entry.$1}',
        () async {
          final payload = _patternBytes(512);
          final seenRanges = <String?>[];
          final seenAcceptEncoding = <String?>[];
          final (:server, :baseUri) = await _startServer((req) async {
            final range = req.headers.value(HttpHeaders.rangeHeader);
            seenRanges.add(range);
            seenAcceptEncoding.add(
              req.headers.value(HttpHeaders.acceptEncodingHeader),
            );
            if (range != null) {
              req.response.statusCode = HttpStatus.partialContent;
              if (entry.$2 != null) {
                req.response.headers.set(
                  HttpHeaders.contentRangeHeader,
                  entry.$2!,
                );
              }
              req.response.contentLength = 100;
              req.response.add(_patternBytes(100));
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType('audio', 'mp4');
            req.response.contentLength = payload.length;
            req.response.add(payload);
            await req.response.close();
          });
          expect(server.port, greaterThan(0));

          final fetcher = _createFetcher();
          final result = await fetcher(
            baseUri.resolve('bad_initial_206.m4a').toString(),
            headers: const {'Range': 'bytes=0-'},
          );

          expect(seenRanges, ['bytes=0-', null]);
          expect(seenAcceptEncoding, ['identity', 'identity']);
          expect(result.bytes, payload);
        },
      );
    }

    test(
      'fails without fallback when continuation 206 changes total or start',
      () async {
        final payload = _patternBytes(2000);
        var requests = 0;
        final (:server, :baseUri) = await _startServer((req) async {
          requests++;
          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range == 'bytes=0-') {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes 0-999/2000',
            );
            req.response.contentLength = 1000;
            req.response.add(payload.sublist(0, 1000));
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 1000-1999/2500',
          );
          req.response.contentLength = 1000;
          req.response.add(payload.sublist(1000, 2000));
          await req.response.close();
        });
        expect(server.port, greaterThan(0));

        final fetcher = _createFetcher();
        await expectLater(
          () => fetcher(
            baseUri.resolve('total_shift.m4a').toString(),
            headers: const {'Range': 'bytes=0-'},
          ),
          throwsA(isA<DioException>()),
        );
        expect(requests, 2);
      },
    );

    test('replaces buffer on 200 during continuation while keeping progress monotonic', () async {
      final payload = _patternBytes(2000);
      final seenRanges = <String?>[];
      final (:server, :baseUri) = await _startServer((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        seenRanges.add(range);
        if (range == 'bytes=0-') {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.contentType = ContentType('audio', 'mp4');
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-999/2000',
          );
          req.response.contentLength = 1000;
          req.response.add(payload.sublist(0, 1000));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('audio', 'mp4');
        req.response.contentLength = payload.length;
        req.response.add(payload.sublist(0, 500));
        await req.response.flush();
        req.response.add(payload.sublist(500));
        await req.response.close();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      final progress = <(int, int)>[];
      final result = await fetcher(
        baseUri.resolve('reset200.m4a').toString(),
        headers: const {'Range': 'bytes=0-'},
        onReceiveProgress: (r, t) => progress.add((r, t)),
      );

      expect(seenRanges, ['bytes=0-', 'bytes=1000-']);
      expect(result.bytes, payload);
      expect(progress.length, greaterThanOrEqualTo(2));
      var prev = 0;
      for (final (received, total) in progress) {
        expect(received, greaterThanOrEqualTo(prev));
        expect(total, greaterThanOrEqualTo(received));
        prev = received;
      }
      // 1000 bytes from chunk 1 + 2000 bytes from replacement 200 = 3000.
      expect(progress.last.$1, 3000);
    });

    test(
      'preserves Range header across 302 redirect and completes with 206',
      () async {
        final payload = _patternBytes(1500);
        final seenRanges = <String?>[];
        final (:server, :baseUri) = await _startServer((req) async {
          seenRanges.add(req.headers.value(HttpHeaders.rangeHeader));
          if (req.uri.path == '/start') {
            req.response.statusCode = HttpStatus.found;
            req.response.headers.set(HttpHeaders.locationHeader, '/edge');
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.contentType = ContentType('audio', 'mp4');
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-${payload.length - 1}/${payload.length}',
          );
          req.response.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
        });
        expect(server.port, greaterThan(0));

        final fetcher = _createFetcher();
        final result = await fetcher(
          baseUri.resolve('start').toString(),
          headers: const {'Range': 'bytes=0-'},
        );

        expect(seenRanges, ['bytes=0-', 'bytes=0-']);
        expect(result.bytes, payload);
      },
    );

    for (final status in const [416, 400, 403, 405, 501]) {
      test(
        'falls back once without Range when initial request returns $status',
        () async {
          final payload = _patternBytes(1024);
          final seenRanges = <String?>[];
          final seenUserAgents = <String?>[];
          final (:server, :baseUri) = await _startServer((req) async {
            final range = req.headers.value(HttpHeaders.rangeHeader);
            seenRanges.add(range);
            seenUserAgents.add(req.headers.value(HttpHeaders.userAgentHeader));
            if (range != null) {
              req.response.statusCode = status;
              req.response.write('range refused');
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType('audio', 'mp4');
            req.response.contentLength = payload.length;
            req.response.add(payload);
            await req.response.close();
          });
          expect(server.port, greaterThan(0));

          final fetcher = _createFetcher();
          final result = await fetcher(
            baseUri.resolve('refuse_$status.m4a').toString(),
            headers: const {
              'Range': 'bytes=0-',
              'User-Agent': 'KotoneTest/1.0',
            },
          );

          expect(seenRanges, ['bytes=0-', null]);
          expect(seenUserAgents, ['KotoneTest/1.0', 'KotoneTest/1.0']);
          expect(result.bytes, payload);
        },
      );
    }

    test(
      'propagates statusCode when fallback without Range also returns 403',
      () async {
        var requests = 0;
        final (:server, :baseUri) = await _startServer((req) async {
          requests++;
          req.response.statusCode = HttpStatus.forbidden;
          req.response.write('forbidden');
          await req.response.close();
        });
        expect(server.port, greaterThan(0));

        final fetcher = _createFetcher();
        await expectLater(
          () => fetcher(
            baseUri.resolve('always403.m4a').toString(),
            headers: const {'Range': 'bytes=0-'},
          ),
          throwsA(
            isA<DioException>().having(
              (e) => e.response?.statusCode,
              'statusCode',
              HttpStatus.forbidden,
            ),
          ),
        );
        expect(requests, 2);
      },
    );

    for (final status in const [429, 404, 500]) {
      test('does not fall back on $status and preserves statusCode', () async {
        var requests = 0;
        final (:server, :baseUri) = await _startServer((req) async {
          requests++;
          req.response.statusCode = status;
          req.response.write('error $status');
          await req.response.close();
        });
        expect(server.port, greaterThan(0));

        final fetcher = _createFetcher();
        await expectLater(
          () => fetcher(
            baseUri.resolve('err_$status.m4a').toString(),
            headers: const {'Range': 'bytes=0-'},
          ),
          throwsA(
            isA<DioException>().having(
              (e) => e.response?.statusCode,
              'statusCode',
              status,
            ),
          ),
        );
        expect(requests, 1);
      });
    }

    test('cancels immediately mid-stream when CancelToken fires', () async {
      final firstChunkSent = Completer<void>();
      final serverHold = Completer<void>();
      addTearDown(() {
        if (!serverHold.isCompleted) serverHold.complete();
      });
      final (:server, :baseUri) = await _startServer((req) async {
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.contentType = ContentType('audio', 'mp4');
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes 0-9999/10000',
        );
        req.response.contentLength = 10000;
        req.response.add(_patternBytes(500));
        await req.response.flush();
        if (!firstChunkSent.isCompleted) firstChunkSent.complete();
        await serverHold.future;
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      final token = CancelToken();
      final future = fetcher(
        baseUri.resolve('stall.m4a').toString(),
        headers: const {'Range': 'bytes=0-'},
        cancelToken: token,
      );
      await firstChunkSent.future;
      token.cancel('user cancelled');

      await expectLater(
        future.timeout(const Duration(seconds: 3)),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
    });

    test('cancels between partial 206 chunks when CancelToken fires', () async {
      final payload = _patternBytes(2000);
      var requests = 0;
      final (:server, :baseUri) = await _startServer((req) async {
        requests++;
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.contentType = ContentType('audio', 'mp4');
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes 0-999/2000',
        );
        req.response.contentLength = 1000;
        req.response.add(payload.sublist(0, 1000));
        await req.response.close();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      final token = CancelToken();
      await expectLater(
        fetcher(
          baseUri.resolve('cancel_between.m4a').toString(),
          headers: const {'Range': 'bytes=0-'},
          cancelToken: token,
          onReceiveProgress: (received, _) {
            if (received >= 1000 && !token.isCancelled) {
              token.cancel('stop before chunk 2');
            }
          },
        ),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(requests, 1);
    });

    test('does not add Range header for non-Range requests', () async {
      final payload = _patternBytes(256);
      final seenRanges = <String?>[];
      final (:server, :baseUri) = await _startServer((req) async {
        seenRanges.add(req.headers.value(HttpHeaders.rangeHeader));
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('image', 'jpeg');
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });
      expect(server.port, greaterThan(0));

      final fetcher = _createFetcher();
      final result = await fetcher(
        baseUri.resolve('art.jpg').toString(),
        headers: const {},
      );

      expect(seenRanges, [null]);
      expect(result.bytes, payload);
      expect(result.contentType, 'image/jpeg');
    });
  });
}
