import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';

const _host = 'https://rr1---sn-test.googlevideo.com/videoplayback';
const _clen = 4367988;

/// Fakes the player routes, the last-byte check and the HLS manifests (#418).
class _Upstream implements HttpClientAdapter {
  _Upstream({
    this.visionOsUrl = '$_host?c=VISIONOS&clen=$_clen',
    this.checkStatus = 403,
    this.checkError,
    this.checkGate,
    this.hls = false,
    this.isLive = false,
    this.producerStatus = 'OK',
    this.producerGate,
    this.manifestGate,
    this.failingManifests = const {},
    this.onCheck,
    this.onProducer,
  });

  final String visionOsUrl;
  final int checkStatus;
  final DioExceptionType? checkError;
  final Future<void>? checkGate;
  final bool hls;
  final bool isLive;
  final String producerStatus;
  final Future<void>? producerGate;
  final Future<void>? manifestGate;
  final Set<String> failingManifests;
  final void Function()? onCheck;
  final void Function()? onProducer;

  final clients = <String>[];
  final checks = <RequestOptions>[];
  final manifests = <String>[];
  var bodyCancelled = false;

  ResponseBody _json(Object value) => ResponseBody.fromString(
    jsonEncode(value),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    if (url.contains('/browse')) {
      return _json({
        'responseContext': {'visitorData': 'vd_secret'},
      });
    }
    if (url.contains('.m3u8')) {
      final name = url.contains('VISIONOS') ? 'VISIONOS' : 'IOS_PRODUCER';
      manifests.add(name);
      await manifestGate;
      if (failingManifests.contains(name)) {
        return ResponseBody.fromString('', 500);
      }
      return ResponseBody.fromString(
        '#EXTM3U\n'
        '#EXT-X-MEDIA:URI="https://hls.example/$name-audio.m3u8",TYPE=AUDIO,'
        'GROUP-ID="234",NAME="Default",DEFAULT=YES,AUTOSELECT=YES\n',
        200,
      );
    }
    if (options.headers.containsKey('Range')) {
      checks.add(options);
      onCheck?.call();
      await checkGate;
      final error = checkError;
      if (error != null) {
        throw DioException(requestOptions: options, type: error);
      }
      final body = StreamController<Uint8List>(
        onCancel: () => bodyCancelled = true,
      );
      return ResponseBody(body.stream, checkStatus);
    }
    final client =
        ((options.data as Map)['context'] as Map)['client']
            as Map<String, dynamic>;
    final name = client['clientName'] as String;
    clients.add(name);
    if (name != 'VISIONOS') {
      onProducer?.call();
      await producerGate;
      if (producerStatus != 'OK') {
        return _json({
          'playabilityStatus': {'status': producerStatus},
        });
      }
    }
    return _json({
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {'lengthSeconds': '210', 'isLive': isLive},
      'streamingData': {
        if (hls) 'hlsManifestUrl': 'https://hls.example/$name.m3u8',
        'adaptiveFormats': [
          {
            'itag': 140,
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 129000,
            'url': name == 'VISIONOS'
                ? visionOsUrl
                : '$_host?c=$name&clen=$_clen',
          },
        ],
      },
    });
  }

  @override
  void close({bool force = false}) {}
}

YtmInnerTubeClient _client(
  _Upstream upstream, {
  bool isWeb = false,
  bool ios = false,
  Duration? anonymousTimeout,
  Duration? attemptTimeout,
}) => YtmInnerTubeClient(
  dio: Dio()..httpClientAdapter = upstream,
  isWeb: isWeb,
  preferNativeHls: ios,
  anonymousTimeout: anonymousTimeout,
  attemptTimeout: attemptTimeout,
);

void main() {
  group('a refused VISIONOS stream', () {
    test('is replaced by IOS_PRODUCER on Android', () async {
      final upstream = _Upstream();
      final stream = await _client(upstream).resolveAudioStream('vid');

      expect(stream?.url, contains('c=IOS_PRODUCER'));
      expect(
        stream?.headers['User-Agent'],
        YtmInnerTubeClient.iosProducerUserAgent,
      );
      expect(upstream.clients, ['VISIONOS', 'IOS_PRODUCER']);
      final check = upstream.checks.single;
      expect(check.method, 'GET');
      expect(check.uri.toString(), upstream.visionOsUrl);
      expect(check.headers['Range'], 'bytes=${_clen - 1}-${_clen - 1}');
      expect(check.headers['User-Agent'], YtmInnerTubeClient.visionOsUserAgent);
    });

    test('is checked through the same-origin proxy on web', () async {
      final upstream = _Upstream();
      final stream = await _client(
        upstream,
        isWeb: true,
      ).resolveAudioStream('vid');

      expect(stream?.url, contains('c=IOS_PRODUCER'));
      expect(upstream.clients, ['VISIONOS', 'IOS_PRODUCER']);
      final check = upstream.checks.single;
      expect(check.path, startsWith('/api/stream-proxy?url='));
      expect(
        Uri.parse(check.path).queryParameters['url'],
        upstream.visionOsUrl,
      );
      expect(check.headers['Range'], 'bytes=${_clen - 1}-${_clen - 1}');
      expect(check.headers.containsKey('User-Agent'), isFalse);
    });

    test('is logged without the URL, video or session', () async {
      DeviceLog.clearForTest();
      await _client(_Upstream()).resolveAudioStream('vid_secret');
      final log = DeviceLog.dump();
      expect(log, contains('route=VISIONOS outcome=range_refused'));
      expect(log, isNot(contains('googlevideo')));
      expect(log, isNot(contains('_secret')));
    });

    test('is kept when IOS_PRODUCER has no stream', () async {
      final upstream = _Upstream(producerStatus: 'UNPLAYABLE');
      final stream = await _client(upstream).resolveAudioStream('vid');
      expect(stream?.url, upstream.visionOsUrl);
      expect(upstream.clients, ['VISIONOS', 'IOS_PRODUCER']);
    });

    test('is kept when the deadline passes during IOS_PRODUCER', () async {
      final upstream = _Upstream(producerGate: Completer<void>().future);
      final stream = await _client(
        upstream,
        anonymousTimeout: const Duration(milliseconds: 300),
      ).resolveAudioStream('vid');
      expect(stream?.url, upstream.visionOsUrl);
      expect(upstream.clients, ['VISIONOS', 'IOS_PRODUCER']);
    });
  });

  group('the VISIONOS stream is used as before', () {
    for (final status in [200, 206, 416, 500]) {
      test('when the check answers $status', () async {
        final upstream = _Upstream(checkStatus: status);
        final stream = await _client(upstream).resolveAudioStream('vid');
        expect(stream?.url, upstream.visionOsUrl);
        expect(upstream.clients, ['VISIONOS']);
        expect(upstream.checks, hasLength(1));
        expect(upstream.bodyCancelled, isTrue, reason: 'body left unread');
      });
    }

    for (final url in [
      _host,
      '$_host?clen=0',
      '$_host?clen=-5',
      '$_host?clen=abc',
      'http://rr1---sn-test.googlevideo.com/videoplayback?clen=$_clen',
      'https://rr1---sn-test.googlevideo.com/other?clen=$_clen',
      'https://notgooglevideo.com/videoplayback?clen=$_clen',
    ]) {
      test('without a check for $url', () async {
        final upstream = _Upstream(visionOsUrl: url);
        final stream = await _client(upstream).resolveAudioStream('vid');
        expect(stream?.url, url);
        expect(upstream.checks, isEmpty);
        expect(upstream.clients, ['VISIONOS']);
      });
    }

    test('without a check for a broadcast', () async {
      final upstream = _Upstream(isLive: true, hls: true);
      final client = _client(upstream);
      expect((await client.resolveAudioStream('vid'))?.isLive, isTrue);
      expect((await client.resolveLiveAudioStream('vid'))?.isLive, isTrue);
      expect(upstream.checks, isEmpty);
      expect(upstream.clients, everyElement('VISIONOS'));
    });

    test('when the check fails to connect', () async {
      final upstream = _Upstream(checkError: DioExceptionType.connectionError);
      final stream = await _client(upstream).resolveAudioStream('vid');
      expect(stream?.url, upstream.visionOsUrl);
      expect(upstream.clients, ['VISIONOS']);
    });

    test('when the check times out', () async {
      final upstream = _Upstream(checkGate: Completer<void>().future);
      final stream = await _client(
        upstream,
        attemptTimeout: const Duration(milliseconds: 100),
      ).resolveAudioStream('vid');
      expect(stream?.url, upstream.visionOsUrl);
      expect(upstream.clients, ['VISIONOS']);
    });

    test('when the deadline passes during the check', () async {
      final upstream = _Upstream(checkGate: Completer<void>().future);
      final stream = await _client(
        upstream,
        anonymousTimeout: const Duration(milliseconds: 300),
      ).resolveAudioStream('vid');
      expect(stream?.url, upstream.visionOsUrl);
      expect(upstream.checks, hasLength(1));
      expect(upstream.clients, ['VISIONOS']);
    });
  });

  group('cancelling', () {
    final isCancel = throwsA(
      isA<DioException>().having(
        (e) => e.type,
        'type',
        DioExceptionType.cancel,
      ),
    );

    for (final ios in [false, true]) {
      test('during the check is passed on (HLS: $ios)', () async {
        final token = CancelToken();
        final upstream = _Upstream(
          hls: ios,
          checkGate: Completer<void>().future,
          onCheck: () => scheduleMicrotask(token.cancel),
        );
        await expectLater(
          _client(
            upstream,
            ios: ios,
          ).resolveAudioStream('vid', cancelToken: token),
          isCancel,
        );
        expect(upstream.clients, ['VISIONOS']);
      });
    }

    test('during IOS_PRODUCER is passed on', () async {
      final token = CancelToken();
      final upstream = _Upstream(
        producerGate: Completer<void>().future,
        onProducer: () => scheduleMicrotask(token.cancel),
      );
      await expectLater(
        _client(upstream).resolveAudioStream('vid', cancelToken: token),
        isCancel,
      );
      expect(upstream.clients, ['VISIONOS', 'IOS_PRODUCER']);
    });
  });

  group('iOS', () {
    test('keeps the VISIONOS HLS when nothing is refused', () async {
      final upstream = _Upstream(hls: true, checkStatus: 206);
      final stream = await _client(
        upstream,
        ios: true,
      ).resolveAudioStream('vid');
      expect(stream?.url, contains('VISIONOS-audio.m3u8'));
      expect(stream?.fallbackUrl, upstream.visionOsUrl);
      expect(upstream.clients, ['VISIONOS']);
    });

    test('takes HLS and the direct URL from IOS_PRODUCER', () async {
      final upstream = _Upstream(hls: true);
      final stream = await _client(
        upstream,
        ios: true,
      ).resolveAudioStream('vid');
      expect(stream?.url, contains('IOS_PRODUCER-audio.m3u8'));
      expect(stream?.fallbackUrl, contains('c=IOS_PRODUCER'));
    });

    test('plays the IOS_PRODUCER file when its HLS fails', () async {
      final upstream = _Upstream(hls: true, failingManifests: {'IOS_PRODUCER'});
      final stream = await _client(
        upstream,
        ios: true,
      ).resolveAudioStream('vid');
      expect(stream?.isHls, isFalse);
      expect(stream?.url, contains('c=IOS_PRODUCER'));
    });

    test('returns to the VISIONOS HLS without IOS_PRODUCER', () async {
      final upstream = _Upstream(hls: true, producerStatus: 'LOGIN_REQUIRED');
      final stream = await _client(
        upstream,
        ios: true,
      ).resolveAudioStream('vid');
      expect(stream?.url, contains('VISIONOS-audio.m3u8'));
    });

    test('runs the check and the manifest request together', () async {
      final gate = Completer<void>();
      final upstream = _Upstream(
        hls: true,
        checkStatus: 206,
        checkGate: gate.future,
        manifestGate: gate.future,
      );
      final result = _client(upstream, ios: true).resolveAudioStream('vid');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(upstream.checks, hasLength(1));
      expect(upstream.manifests, ['VISIONOS']);
      gate.complete();
      expect((await result)?.isHls, isTrue);
    });
  });
}
