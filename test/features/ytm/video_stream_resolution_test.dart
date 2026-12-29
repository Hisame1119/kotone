import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_parser.dart';

class _VideoStreamTestAdapter implements HttpClientAdapter {
  _VideoStreamTestAdapter(this._responder);

  final dynamic Function(RequestOptions options, Map<String, dynamic> body)
  _responder;
  final List<({RequestOptions options, Map<String, dynamic> body})> calls = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bodyMap = options.data is Map
        ? Map<String, dynamic>.from(options.data as Map)
        : <String, dynamic>{};
    calls.add((options: options, body: bodyMap));
    final result = await _responder(options, bodyMap);
    if (result is DioException) throw result;
    if (result is String) {
      return ResponseBody.fromString(
        result,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/vnd.apple.mpegurl'],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode(result),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String _clientNameOf(Map<String, dynamic> body) {
  final ctx = body['context'] as Map?;
  final client = ctx?['client'] as Map?;
  return (client?['clientName'] as String?) ?? '';
}

const _videoHlsManifest = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Default",URI="https://example.com/audio.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",AUDIO="audio"
https://example.com/720p.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",AUDIO="audio"
https://example.com/1080p.m3u8
''';

const _audioOnlyHlsManifest = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Default",URI="https://example.com/audio.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=128000,CODECS="mp4a.40.2",AUDIO="audio"
https://example.com/audio_only.m3u8
''';

void main() {
  group('inspectHlsVideoMaster & parsePlayerVideoStream (A5)', () {
    test('detects video rendition and highest resolution in HLS master', () {
      final res = YtmInnerTubeParser.inspectHlsVideoMaster(_videoHlsManifest);
      expect(res.hasVideo, isTrue);
      expect(res.width, 1920);
      expect(res.height, 1080);
    });

    test('rejects audio-only HLS manifest', () {
      final res = YtmInnerTubeParser.inspectHlsVideoMaster(
        _audioOnlyHlsManifest,
      );
      expect(res.hasVideo, isFalse);
      expect(res.width, isNull);
      expect(res.height, isNull);
    });

    test('selects best muxed video/mp4 <= 1080p', () {
      final stream = YtmInnerTubeParser.parsePlayerVideoStream({
        'playabilityStatus': {'status': 'OK'},
        'videoDetails': {'lengthSeconds': '180'},
        'streamingData': {
          'formats': [
            {
              'itag': 18,
              'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
              'width': 640,
              'height': 360,
              'bitrate': 500000,
              'url': 'https://rr1---sn.googlevideo.com/videoplayback?q=360',
            },
            {
              'itag': 22,
              'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
              'width': 1280,
              'height': 720,
              'bitrate': 1500000,
              'url': 'https://rr1---sn.googlevideo.com/videoplayback?q=720',
            },
          ],
        },
      }, requestedVideoId: 'vid_1');

      expect(stream, isNotNull);
      expect(stream!.hasVideo, isTrue);
      expect(stream.isHls, isFalse);
      expect(stream.url, contains('q=720'));
      expect(stream.videoWidth, 1280);
      expect(stream.videoHeight, 720);
    });
  });

  group('YtmInnerTubeClient video stream resolution (A5)', () {
    test('verifies HLS master has video rendition before accepting', () async {
      final adapter = _VideoStreamTestAdapter((options, body) {
        if (options.uri.path.endsWith('/browse')) {
          return {
            'responseContext': {'visitorData': 'ANON_VD'},
          };
        }
        if (options.uri.toString() == 'https://hls.example/master.m3u8') {
          return _videoHlsManifest;
        }
        if (_clientNameOf(body) == 'VISIONOS') {
          return {
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {'lengthSeconds': '210'},
            'streamingData': {
              'hlsManifestUrl': 'https://hls.example/master.m3u8',
              'formats': [
                {
                  'itag': 18,
                  'mimeType': 'video/mp4',
                  'width': 640,
                  'height': 360,
                  'bitrate': 500000,
                  'url': 'https://mp4.example/muxed.mp4',
                },
              ],
            },
          };
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(dio: dio, isWeb: false);

      final stream = await client.resolveVideoStream('mv_hls_ok');
      expect(stream, isNotNull);
      expect(stream!.isHls, isTrue);
      expect(stream.hasVideo, isTrue);
      expect(stream.url, 'https://hls.example/master.m3u8');
      expect(stream.fallbackUrl, 'https://mp4.example/muxed.mp4');
      expect(stream.videoWidth, 1920);
      expect(stream.videoHeight, 1080);
    });

    test(
      'falls back to muxed MP4 when HLS manifest is audio-only for VOD',
      () async {
        final adapter = _VideoStreamTestAdapter((options, body) {
          if (options.uri.path.endsWith('/browse')) {
            return {
              'responseContext': {'visitorData': 'ANON_VD'},
            };
          }
          if (options.uri.toString() == 'https://hls.example/audio_only.m3u8') {
            return _audioOnlyHlsManifest;
          }
          if (_clientNameOf(body) == 'VISIONOS') {
            return {
              'playabilityStatus': {'status': 'OK'},
              'videoDetails': {'lengthSeconds': '210'},
              'streamingData': {
                'hlsManifestUrl': 'https://hls.example/audio_only.m3u8',
                'formats': [
                  {
                    'itag': 22,
                    'mimeType': 'video/mp4',
                    'width': 1280,
                    'height': 720,
                    'bitrate': 1400000,
                    'url': 'https://mp4.example/720.mp4',
                  },
                ],
              },
            };
          }
          return {
            'playabilityStatus': {'status': 'UNPLAYABLE'},
          };
        });

        final dio = Dio()..httpClientAdapter = adapter;
        final client = YtmInnerTubeClient(dio: dio, isWeb: false);

        final stream = await client.resolveVideoStream('mv_audio_hls');
        expect(stream, isNotNull);
        expect(stream!.isHls, isFalse);
        expect(stream.hasVideo, isTrue);
        expect(stream.url, 'https://mp4.example/720.mp4');
        expect(stream.videoHeight, 720);
      },
    );

    test(
      '#296: resolveLiveVideoStream does not read the master beforehand',
      () async {
        final adapter = _VideoStreamTestAdapter((options, body) {
          if (options.uri.path.endsWith('/browse')) {
            return {
              'responseContext': {'visitorData': 'ANON_VD'},
            };
          }
          if (options.uri.host == 'hls.example') {
            fail('the master is left to the player');
          }
          return {
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {'isLive': true},
            'streamingData': {
              'hlsManifestUrl': 'https://hls.example/live.m3u8',
            },
          };
        });

        final dio = Dio()..httpClientAdapter = adapter;
        final client = YtmInnerTubeClient(dio: dio, isWeb: false);

        final liveOk = await client.resolveLiveVideoStream('live_1');
        expect(liveOk, isNotNull);
        expect(liveOk!.isLive, isTrue);
        expect(liveOk.isHls, isTrue);
        expect(liveOk.hasVideo, isTrue);
        expect(liveOk.url, 'https://hls.example/live.m3u8');
        expect(
          adapter.calls.where((c) => _clientNameOf(c.body) == 'VISIONOS'),
          hasLength(1),
        );
      },
    );

    test('#296: a route without a running broadcast still moves on', () async {
      final requestedClients = <String>[];
      final adapter = _VideoStreamTestAdapter((options, body) {
        if (options.uri.path.endsWith('/browse')) {
          return {
            'responseContext': {'visitorData': 'ANON_VD'},
          };
        }
        final clientName = _clientNameOf(body);
        requestedClients.add(clientName);
        return {
          'playabilityStatus': {'status': 'OK'},
          // Not live, then live without HLS, then a proper broadcast.
          'videoDetails': {'isLive': clientName != 'VISIONOS'},
          'streamingData': {
            if (clientName != 'IOS')
              'hlsManifestUrl': 'https://hls.example/$clientName.m3u8',
          },
        };
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final stream = await client.resolveLiveVideoStream('live_1');
      expect(requestedClients, ['VISIONOS', 'IOS', 'IOS_PRODUCER']);
      expect(stream?.url, 'https://hls.example/IOS_PRODUCER.m3u8');
    });

    test('tries IOS_PRODUCER even when VISIONOS and IOS return OK audio-only HLS without muxed fallback', () async {
      final requestedClients = <String>[];
      final adapter = _VideoStreamTestAdapter((options, body) {
        if (options.uri.path.endsWith('/browse')) {
          return {
            'responseContext': {'visitorData': 'ANON_VD'},
          };
        }
        if (options.uri.toString() == 'https://hls.example/audio_only.m3u8') {
          return _audioOnlyHlsManifest;
        }
        if (options.uri.toString() == 'https://hls.example/producer.m3u8') {
          return _videoHlsManifest;
        }
        final clientName = _clientNameOf(body);
        requestedClients.add(clientName);
        if (clientName == 'VISIONOS' || clientName == 'IOS') {
          return {
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {'lengthSeconds': '200'},
            'streamingData': {
              'hlsManifestUrl': 'https://hls.example/audio_only.m3u8',
            },
          };
        }
        if (clientName == 'IOS_PRODUCER') {
          return {
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {'lengthSeconds': '200'},
            'streamingData': {
              'hlsManifestUrl': 'https://hls.example/producer.m3u8',
            },
          };
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = YtmInnerTubeClient(dio: dio, isWeb: false);

      final stream = await client.resolveVideoStream('mv_producer_fallback');
      expect(requestedClients, ['VISIONOS', 'IOS', 'IOS_PRODUCER']);
      expect(stream, isNotNull);
      expect(stream!.hasVideo, isTrue);
      expect(stream.isHls, isTrue);
      expect(stream.url, 'https://hls.example/producer.m3u8');
    });
  });
}
