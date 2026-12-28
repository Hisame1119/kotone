import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/player/data/fragmented_audio_playlist.dart';

import 'fragmented_audio_fixture.dart';

Matcher failsWith(FragmentedPlaylistFailure reason) => throwsA(
  isA<FragmentedPlaylistException>().having((e) => e.reason, 'reason', reason),
);

void main() {
  FragmentedAudioIndex parse(FragmentedFile file, {int? total}) =>
      FragmentedAudioIndex.parse(
        file.head,
        totalLength: total ?? file.totalLength,
      );

  group('index', () {
    for (final version in [0, 1]) {
      test('reads a version $version sidx', () {
        final file = fragmentedFile(version: version, firstOffset: 40);
        final index = parse(file);
        expect(index.initLength, file.initLength);
        expect(index.segments.map((s) => s.length), [1000, 2000, 500]);
        expect(index.segments.map((s) => s.offset), [
          file.head.length + 40,
          file.head.length + 1040,
          file.head.length + 3040,
        ]);
        expect(index.segments.map((s) => s.seconds), [10.0, 10.0, 2.5]);
      });
    }

    test('refuses anything it cannot trust', () {
      const structure = FragmentedPlaylistFailure.structure;
      final file = fragmentedFile();
      for (var length = 0; length < file.head.length; length++) {
        expect(
          () => FragmentedAudioIndex.parse(
            Uint8List.sublistView(file.head, 0, length),
            totalLength: file.totalLength,
          ),
          failsWith(structure),
          reason: 'cut at $length',
        );
      }
      for (final broken in [
        fragmentedFile(hierarchical: true),
        fragmentedFile(timescale: 0),
        fragmentedFile(segments: const []),
        fragmentedFile(segments: const [(0, 10000)]),
        fragmentedFile(segments: const [(1000, 0)]),
        fragmentedFile(version: 2),
        fragmentedFile(withMoov: false),
        fragmentedFile(firstBox: 'free'),
      ]) {
        expect(() => parse(broken), failsWith(structure));
      }
      const range = FragmentedPlaylistFailure.range;
      expect(() => parse(file, total: file.totalLength - 1), failsWith(range));
      expect(() => parse(file, total: file.totalLength + 1), failsWith(range));
    });
  });

  test('the playlist lists the ranges and the longest duration', () {
    final file = fragmentedFile();
    final start = file.head.length;
    expect(
      buildFragmentedAudioPlaylist(url: 'https://e.com/a', index: parse(file)),
      '#EXTM3U\n'
      '#EXT-X-VERSION:7\n'
      '#EXT-X-TARGETDURATION:10\n'
      '#EXT-X-PLAYLIST-TYPE:VOD\n'
      '#EXT-X-INDEPENDENT-SEGMENTS\n'
      '#EXT-X-MAP:URI="https://e.com/a",BYTERANGE="${file.initLength}@0"\n'
      '#EXTINF:10.00000,\n#EXT-X-BYTERANGE:1000@$start\nhttps://e.com/a\n'
      '#EXTINF:10.00000,\n#EXT-X-BYTERANGE:2000@${start + 1000}\n'
      'https://e.com/a\n'
      '#EXTINF:2.50000,\n#EXT-X-BYTERANGE:500@${start + 3000}\n'
      'https://e.com/a\n'
      '#EXT-X-ENDLIST\n',
    );
  });

  group('packager', () {
    late HttpServer server;
    late void Function(HttpRequest request) handler;
    late String url;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      url = 'http://127.0.0.1:${server.port}/v?id=x&sig=SECRET';
      server.listen((request) => handler(request));
    });
    tearDown(() => server.close(force: true));

    Future<String> package({CancelToken? token, String? from}) =>
        FragmentedAudioPackager().package(
          from ?? url,
          headers: const {'User-Agent': 'agent'},
          cancelToken: token ?? CancelToken(),
        );

    void respond(
      HttpRequest request,
      List<int> body, {
      int status = 206,
      String? range,
    }) {
      request.response.statusCode = status;
      if (range != null) request.response.headers.set('Content-Range', range);
      request.response.add(body);
      unawaited(request.response.close().catchError((Object _) {}));
    }

    test('asks for the first 16 KiB with the headers of the stream', () async {
      final file = fragmentedFile();
      String? range;
      String? agent;
      handler = (request) {
        range = request.headers.value('range');
        agent = request.headers.value('user-agent');
        final body = Uint8List(16384)..setAll(0, file.head);
        respond(request, body, range: 'bytes 0-16383/${file.totalLength}');
      };
      final result = await package();
      expect(range, 'bytes=0-16383');
      expect(agent, 'agent');
      const prefix = 'data:application/vnd.apple.mpegurl;base64,';
      expect(result, startsWith(prefix));
      expect(Uri.parse(result).toString(), result);
      final playlist = utf8.decode(
        base64.decode(result.substring(prefix.length)),
      );
      expect(playlist, contains('\n$url\n'));
    });

    test('refuses unusable answers without naming the URL', () async {
      final file = fragmentedFile();
      final total = file.totalLength;
      final cases = <(FragmentedPlaylistFailure, void Function(HttpRequest))>[
        (
          FragmentedPlaylistFailure.response,
          (r) => respond(r, file.head, status: 200),
        ),
        (
          FragmentedPlaylistFailure.response,
          (r) => respond(r, const [], status: 403),
        ),
        (FragmentedPlaylistFailure.response, (r) => respond(r, file.head)),
        (
          FragmentedPlaylistFailure.response,
          (r) => respond(r, file.head, range: 'bytes 0-16383/*'),
        ),
        (
          FragmentedPlaylistFailure.range,
          (r) => respond(r, file.head, range: 'bytes 0-16383/${total + 9}'),
        ),
        (
          FragmentedPlaylistFailure.structure,
          (r) {
            final big = fragmentedFile(moovPadding: 20000);
            respond(
              r,
              Uint8List.sublistView(big.head, 0, 16384),
              range: 'bytes 0-16383/${big.totalLength}',
            );
          },
        ),
      ];
      for (final (reason, respondWith) in cases) {
        handler = respondWith;
        await expectLater(package(), failsWith(reason));
      }
      handler = (request) => unawaited(
        request.response
            .detachSocket(writeHeaders: false)
            .then((socket) => socket.destroy()),
      );
      try {
        await package();
        fail('must throw');
      } on FragmentedPlaylistException catch (err) {
        expect(err.reason, FragmentedPlaylistFailure.network);
        expect(err.toString(), isNot(contains('SECRET')));
        expect(err.toString(), isNot(contains('127.0.0.1')));
      }
    });

    test('refuses a playlist over 1 MiB', () async {
      final file = fragmentedFile(
        segments: [for (var i = 0; i < 1000; i++) (100, 10000)],
      );
      handler = (request) => respond(
        request,
        file.head,
        range: 'bytes 0-16383/${file.totalLength}',
      );
      await expectLater(
        package(from: '$url&n=${'x' * 1100}'),
        failsWith(FragmentedPlaylistFailure.size),
      );
      await expectLater(package(), completes);
    });

    test('gives up after 800 ms, also in the middle of the body', () async {
      for (final sendsHead in [false, true]) {
        handler = (request) {
          if (!sendsHead) return;
          request.response
            ..statusCode = 206
            ..headers.set('Content-Range', 'bytes 0-16383/99999')
            ..contentLength = 16384
            ..add(List.filled(100, 0));
          unawaited(request.response.flush().catchError((Object _) {}));
        };
        final stopwatch = Stopwatch()..start();
        await expectLater(
          package(),
          failsWith(FragmentedPlaylistFailure.timeout),
        );
        expect(stopwatch.elapsedMilliseconds, inInclusiveRange(700, 2000));
      }
    });

    test('stops at once when cancelled', () async {
      handler = (_) {};
      final token = CancelToken();
      final result = package(token: token);
      Timer(const Duration(milliseconds: 50), token.cancel);
      final stopwatch = Stopwatch()..start();
      await expectLater(result, failsWith(FragmentedPlaylistFailure.cancelled));
      expect(stopwatch.elapsedMilliseconds, lessThan(500));
    });
  });
}
