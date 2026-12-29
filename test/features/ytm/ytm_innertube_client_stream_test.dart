import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/premium_stream_resolver.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_availability_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

class _PlayerTestAdapter implements HttpClientAdapter {
  _PlayerTestAdapter(this._responder);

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
    if (result is DioException) {
      throw result;
    }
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

Map<String, dynamic> _clientOf(Map<String, dynamic> body) {
  return (body['context'] as Map)['client'] as Map<String, dynamic>;
}

String _clientNameOf(Map<String, dynamic> body) {
  return _clientOf(body)['clientName'] as String;
}

Map<String, dynamic> _statusResponse(String status) {
  return {
    'playabilityStatus': {'status': status},
  };
}

final _testCredentials = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 10),
);

Map<String, dynamic> _playableAudioResponse(String tag) {
  return {
    'playabilityStatus': {'status': 'OK'},
    'videoDetails': {'lengthSeconds': '210'},
    'streamingData': {
      'adaptiveFormats': [
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 129000,
          'url': 'https://rr1---sn-test.googlevideo.com/videoplayback?tag=$tag',
        },
      ],
    },
  };
}

void main() {
  test(
    'resolveAudioStream tries VISIONOS client first with Safari UA',
    () async {
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_test_123'},
          };
        }
        final client =
            (body['context'] as Map)['client'] as Map<String, dynamic>;
        expect(client['clientName'], 'VISIONOS');
        expect(client['clientVersion'], '1.02');
        expect(
          client['clientVersion'],
          YtmInnerTubeClient.visionOsClientVersion,
        );
        expect(client['deviceMake'], 'Apple');
        expect(client['deviceModel'], 'RealityDevice17,1');
        expect(client['osName'], 'visionOS');
        expect(client['osVersion'], '26.5.23O471');
        expect(client.containsKey('userAgent'), isFalse);
        expect(options.headers['X-YouTube-Client-Name'], '101');
        expect(
          options.headers['User-Agent'],
          YtmInnerTubeClient.visionOsUserAgent,
        );
        return _playableAudioResponse('visionos');
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final nativeClient = YtmInnerTubeClient(dio: dio, isWeb: false);
      final info = await nativeClient.resolveAudioStream('vid_123');

      expect(info, isNotNull);
      expect(info!.url, contains('tag=visionos'));
      expect(info.headers['User-Agent'], YtmInnerTubeClient.visionOsUserAgent);
      expect(
        adapter.calls.where((c) => c.options.path.contains('player')),
        hasLength(1),
      );

      // Web mode delegates target UA via X-Ytm-Target-Ua and leaves stream headers empty
      final webAdapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_web'},
          };
        }
        expect(
          options.headers['X-Ytm-Target-Ua'],
          YtmInnerTubeClient.visionOsUserAgent,
        );
        return _playableAudioResponse('visionos_web');
      });
      final webClient = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = webAdapter,
        isWeb: true,
      );
      final webInfo = await webClient.resolveAudioStream('vid_456');
      expect(webInfo, isNotNull);
      expect(webInfo!.headers, isEmpty);
    },
  );

  test(
    'resolveAudioStream falls back to IOS when VISIONOS fails or is unplayable',
    () async {
      final seenClients = <String>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_fb'},
          };
        }
        final clientName =
            ((body['context'] as Map)['client'] as Map)['clientName'] as String;
        seenClients.add(clientName);
        if (clientName == 'VISIONOS') {
          return {
            'playabilityStatus': {'status': 'UNPLAYABLE'},
          };
        }
        expect(clientName, 'IOS');
        expect(options.headers['X-YouTube-Client-Name'], '5');
        return _playableAudioResponse('ios_fallback');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream('vid_fallback');

      expect(seenClients, ['VISIONOS', 'IOS']);
      expect(info, isNotNull);
      expect(info!.url, contains('tag=ios_fallback'));
      expect(info.headers['User-Agent'], YtmInnerTubeClient.iosUserAgent);
    },
  );

  test(
    'web resolveAudioStream tries IOS_PRODUCER second and IOS third',
    () async {
      for (final visionOsFailsWithError in [false, true]) {
        final seenClients = <String>[];
        final adapter = _PlayerTestAdapter((options, body) {
          if (options.path.contains('browse')) {
            return {
              'responseContext': {'visitorData': 'vd_web_order'},
            };
          }
          final clientName = _clientNameOf(body);
          seenClients.add(clientName);
          if (clientName == 'VISIONOS') {
            return visionOsFailsWithError
                ? DioException(
                    requestOptions: options,
                    type: DioExceptionType.badResponse,
                  )
                : _statusResponse('UNPLAYABLE');
          }
          if (clientName == 'IOS_PRODUCER') {
            return _statusResponse('LOGIN_REQUIRED');
          }
          return _playableAudioResponse('ios_third');
        });
        final client = YtmInnerTubeClient(
          dio: Dio()..httpClientAdapter = adapter,
          isWeb: true,
        );
        final info = await client.resolveAudioStream('vid_web_order');
        expect(seenClients, ['VISIONOS', 'IOS_PRODUCER', 'IOS']);
        expect(info?.url, contains('tag=ios_third'));
      }

      // Producer success stops before IOS.
      final seenClients = <String>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_web_producer'},
          };
        }
        final clientName = _clientNameOf(body);
        seenClients.add(clientName);
        if (clientName == 'VISIONOS') {
          return _statusResponse('LOGIN_REQUIRED');
        }
        return _playableAudioResponse('producer_second');
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: true,
      );
      final info = await client.resolveAudioStream('vid_web_producer');
      expect(seenClients, ['VISIONOS', 'IOS_PRODUCER']);
      expect(info?.url, contains('tag=producer_second'));
    },
  );

  group('checkLiveAvailability', () {
    Map<String, dynamic> okResponse({required bool live}) => {
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {'lengthSeconds': '0', if (live) 'isLive': true},
      'streamingData': {
        'hlsManifestUrl': 'https://manifest.googlevideo.com/live.m3u8',
        'adaptiveFormats': [
          {
            'itag': 140,
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 129000,
            'url': 'https://rr1---sn-test.googlevideo.com/videoplayback',
          },
        ],
      },
    };

    Future<(YtmLiveAvailability, List<String>)> run(
      Map<String, dynamic> answers,
    ) async {
      final seen = <String>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd'},
          };
        }
        final name = _clientNameOf(body);
        seen.add(name);
        final answer = answers[name];
        return answer is int
            ? DioException(
                requestOptions: options,
                response: Response(requestOptions: options, statusCode: answer),
                type: DioExceptionType.badResponse,
              )
            : answer;
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      return (await client.checkLiveAvailability('vid'), seen);
    }

    test('is on the air as soon as one route streams it live', () async {
      final (first, seen) = await run({'VISIONOS': okResponse(live: true)});
      expect(first, YtmLiveAvailability.onAir);
      expect(seen, ['VISIONOS']);

      final (second, _) = await run({
        'VISIONOS': _statusResponse('UNPLAYABLE'),
        'IOS': okResponse(live: true),
      });
      expect(second, YtmLiveAvailability.onAir);
    });

    test('is off the air only when every route says so', () async {
      final (result, seen) = await run({
        'VISIONOS': _statusResponse('UNPLAYABLE'),
        'IOS': _statusResponse('LIVE_STREAM_OFFLINE'),
        'IOS_PRODUCER': _statusResponse('ERROR'),
      });
      expect(result, YtmLiveAvailability.offAir);
      expect(seen, ['VISIONOS', 'IOS', 'IOS_PRODUCER']);

      final (recording, _) = await run({
        for (final name in ['VISIONOS', 'IOS', 'IOS_PRODUCER'])
          name: okResponse(live: false),
      });
      expect(recording, YtmLiveAvailability.offAir);
    });

    test('any unclear answer settles it', () async {
      for (final unclear in <Object>[
        _statusResponse('LOGIN_REQUIRED'),
        _statusResponse('SOMETHING_NEW'),
        // Playable, but nothing to play.
        _statusResponse('OK'),
        <String, dynamic>{},
        429,
        503,
      ]) {
        for (final position in ['VISIONOS', 'IOS', 'IOS_PRODUCER']) {
          final (result, seen) = await run({
            for (final name in ['VISIONOS', 'IOS', 'IOS_PRODUCER'])
              name: name == position ? unclear : _statusResponse('UNPLAYABLE'),
          });
          expect(
            result,
            unclear is Map &&
                    (unclear['playabilityStatus'] as Map?)?['status'] ==
                        'LOGIN_REQUIRED'
                ? YtmLiveAvailability.refused
                : YtmLiveAvailability.unknown,
            reason: '$position $unclear',
          );
          // The routes after it are left alone.
          expect(seen.last, position);
        }
      }
    });
  });

  test('web live resolution keeps the native route order', () async {
    final seenClients = <String>[];
    final adapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_web_live'},
        };
      }
      final clientName = _clientNameOf(body);
      seenClients.add(clientName);
      if (clientName == 'VISIONOS') {
        return _statusResponse('UNPLAYABLE');
      }
      return {
        'playabilityStatus': {'status': 'OK'},
        'videoDetails': {'lengthSeconds': '0', 'isLive': true},
        'streamingData': {
          'hlsManifestUrl':
              'https://manifest.googlevideo.com/live.m3u8?tag=live',
          'adaptiveFormats': [
            {
              'itag': 140,
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 129000,
              'url': 'https://rr1---sn-test.googlevideo.com/videoplayback?tag=live',
            },
          ],
        },
      };
    });
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: true,
    );
    final info = await client.resolveLiveAudioStream('vid_web_live');
    expect(seenClients, ['VISIONOS', 'IOS']);
    expect(info, isNotNull);
    expect(info!.isLive, isTrue);
  });

  test('resolveAudioStream falls back to IOS after non-cancel VISIONOS DioException', () async {
    final seenClients = <String>[];
    final adapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_err'},
        };
      }
      final clientName =
          ((body['context'] as Map)['client'] as Map)['clientName'] as String;
      seenClients.add(clientName);
      if (clientName == 'VISIONOS') {
        return DioException(
          requestOptions: options,
          type: DioExceptionType.badResponse,
        );
      }
      return _playableAudioResponse('ios_recovered');
    });

    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
    );
    final info = await client.resolveAudioStream('vid_err');

    expect(seenClients, ['VISIONOS', 'IOS']);
    expect(info?.url, contains('tag=ios_recovered'));
  });

  test('preferNativeHls resolves GROUP-ID="234" audio playlist and falls back to itag 140 on error', () async {
    final okAdapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_hls'},
        };
      }
      if (options.path.contains('master.m3u8')) {
        expect(
          options.headers['User-Agent'],
          YtmInnerTubeClient.visionOsUserAgent,
        );
        return '''
#EXTM3U
#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/audio_233.m3u8",TYPE=AUDIO,GROUP-ID="233",DEFAULT=YES
#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/expire/1900000999/audio_234.m3u8",TYPE=AUDIO,GROUP-ID="234",DEFAULT=NO
''';
      }
      return {
        'playabilityStatus': {'status': 'OK'},
        'videoDetails': {'lengthSeconds': '239'},
        'streamingData': {
          'hlsManifestUrl':
              'https://manifest.googlevideo.com/expire/1900000888/master.m3u8',
          'adaptiveFormats': [
            {
              'itag': 140,
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 131072,
              'approxDurationMs': '239373',
              'url': 'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140',
            },
          ],
        },
      };
    });

    final hlsClient = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = okAdapter,
      isWeb: false,
      preferNativeHls: true,
    );
    final hlsInfo = await hlsClient.resolveAudioStream('vid_hls_native');
    expect(hlsInfo, isNotNull);
    expect(hlsInfo!.isHls, isTrue);
    expect(
      hlsInfo.url,
      'https://manifest.googlevideo.com/expire/1900000999/audio_234.m3u8',
    );
    expect(
      hlsInfo.fallbackUrl,
      'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140',
    );
    expect(hlsInfo.durationMs, 239373);
    expect(hlsInfo.durationSeconds, 239);

    // Master playlist fetch fails -> gracefully falls back to itag 140
    final failAdapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_hls_fb'},
        };
      }
      if (options.path.contains('master.m3u8')) {
        return DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      return {
        'playabilityStatus': {'status': 'OK'},
        'videoDetails': {'lengthSeconds': '239'},
        'streamingData': {
          'hlsManifestUrl':
              'https://manifest.googlevideo.com/expire/1900000888/master.m3u8',
          'adaptiveFormats': [
            {
              'itag': 140,
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 131072,
              'approxDurationMs': '239373',
              'url': 'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140',
            },
          ],
        },
      };
    });
    final fbClient = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = failAdapter,
      isWeb: false,
      preferNativeHls: true,
    );
    final fbInfo = await fbClient.resolveAudioStream('vid_hls_fb');
    expect(fbInfo, isNotNull);
    expect(fbInfo!.isHls, isFalse);
    expect(fbInfo.url, contains('itag=140'));
    expect(fbInfo.durationMs, 239373);

    expect(
      YtmInnerTubeClient.resolveHlsPlaybackUrl(
        'https://manifest.googlevideo.com/master.m3u8?a=1',
        isWeb: true,
      ),
      '/api/hls-proxy/audio.m3u8?url=https%3A%2F%2Fmanifest.googlevideo.com%2Fmaster.m3u8%3Fa%3D1',
    );
  });

  test(
    'player requests use anonymous visitorData, never the authed browse one',
    () async {
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('music.youtube.com') &&
            options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_authed'},
          };
        }
        if (options.path.contains('www.youtube.com') &&
            options.path.contains('browse')) {
          // 匿名取得は www ホスト宛てで認証ヘッダーが付かない
          expect(options.headers.containsKey('Cookie'), isFalse);
          expect(options.headers.containsKey('Authorization'), isFalse);
          expect(_clientOf(body)['clientName'], 'WEB');
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        final client = _clientOf(body);
        expect(client['clientName'], 'VISIONOS');
        expect(client['visitorData'], 'vd_anon');
        expect(options.headers['X-Goog-Visitor-Id'], 'vd_anon');
        expect(options.headers.containsKey('Cookie'), isFalse);
        expect(options.headers.containsKey('Authorization'), isFalse);
        return _playableAudioResponse('anon_vd');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        credentialsProvider: () => _testCredentials,
      );
      // 認証済み閲覧で vd_authed を取り込んでから再生解決する
      await client.fetchExplore();
      final info = await client.resolveAudioStream('vid_anon');

      expect(info?.url, contains('tag=anon_vd'));
    },
  );

  test(
    'visitorData is reacquired before the next route after UNPLAYABLE',
    () async {
      var anonFetchCount = 0;
      var visionOsCount = 0;
      final iosVisitorData = <Object?>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          anonFetchCount++;
          return {
            'responseContext': {'visitorData': 'vd_anon_$anonFetchCount'},
          };
        }
        final client = _clientOf(body);
        if (client['clientName'] == 'VISIONOS') {
          visionOsCount++;
          if (visionOsCount == 1) {
            expect(client['visitorData'], 'vd_anon_1');
            return {
              'playabilityStatus': {'status': 'UNPLAYABLE'},
            };
          }
          expect(client['visitorData'], 'vd_anon_2');
          return _playableAudioResponse('visionos_second');
        }
        iosVisitorData.add(client['visitorData']);
        return _playableAudioResponse('ios_reacquired_vd');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final first = await client.resolveAudioStream('vid_first');
      expect(first?.url, contains('tag=ios_reacquired_vd'));
      // 無効化したまま後段へ進めず、IOS の前に再取得した値を使う
      expect(iosVisitorData, ['vd_anon_2']);
      expect(anonFetchCount, 2);

      final second = await client.resolveAudioStream('vid_second');
      expect(second?.url, contains('tag=visionos_second'));
      // 再取得済みの値はキャッシュされ、次回解決では取得し直さない
      expect(anonFetchCount, 2);
    },
  );

  test(
    'visitorData reacquisition failure continues without visitorData',
    () async {
      var anonFetchCount = 0;
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          anonFetchCount++;
          if (anonFetchCount == 1) {
            return {
              'responseContext': {'visitorData': 'vd_first'},
            };
          }
          return DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        final client = _clientOf(body);
        if (client['clientName'] == 'VISIONOS') {
          expect(client['visitorData'], 'vd_first');
          return _statusResponse('UNPLAYABLE');
        }
        expect(client['clientName'], 'IOS');
        expect(client['visitorData'], isNull);
        return _playableAudioResponse('ios_after_failed_reacquire');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream('vid_reacquire_fail');
      expect(info?.url, contains('tag=ios_after_failed_reacquire'));
      expect(anonFetchCount, 2);
    },
  );

  test(
    'UNPLAYABLE with track metadata falls back to alternative video',
    () async {
      final searchedQueries = <String>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          searchedQueries.add(body['query'] as String);
          expect(body['params'], YtmSearchFilter.videos.params);
          return _searchResponse([
            _searchItem(
              videoId: 'mv_fortune',
              title: 'fortune / はしメロ：Music Video',
              artist: 'はしメロ',
              duration: '2:40',
            ),
          ]);
        }
        final videoId = body['videoId'];
        if (videoId == 'mv_fortune') {
          return _playableAudioResponse('mv');
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream(
        'atv_fortune',
        track: const YtmTrack(
          videoId: 'atv_fortune',
          title: 'fortune',
          artist: 'はしメロ - Topic',
          durationSeconds: 160,
        ),
      );

      expect(info?.url, contains('tag=mv'));
      expect(info?.videoId, 'mv_fortune');
      expect(searchedQueries, ['fortune はしメロ - Topic']);
    },
  );

  test(
    'alternative matches artist tokens in candidate title when channel differs',
    () async {
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          return _searchResponse([
            // アーティストのトークンが一部欠けた候補は拾わない
            _searchItem(
              videoId: 'cand_partial',
              title: 'SawanoHiroyuki - ViEW',
              artist: 'some channel',
              duration: '3:30',
            ),
            // チャンネル名は違うがタイトルにアーティスト表記がある候補
            _searchItem(
              videoId: 'cand_view',
              title: 'SawanoHiroyuki[nZk] Feat. mizuki - ViEW「2V-ALK」',
              artist: 'Melodic Star',
              duration: '3:30',
            ),
          ]);
        }
        if (body['videoId'] == 'cand_view') {
          return _playableAudioResponse('view_alt');
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream(
        'atv_view',
        track: const YtmTrack(
          videoId: 'atv_view',
          title: 'ViEW',
          artist: 'SawanoHiroyuki[nZk]:mizuki',
          durationSeconds: 210,
        ),
      );

      expect(info?.url, contains('tag=view_alt'));
      expect(info?.videoId, 'cand_view');
    },
  );
  test(
    'alternative candidates must match title, artist, duration and exclusions',
    () async {
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          return _searchResponse([
            // タイトル不一致
            _searchItem(
              videoId: 'cand_title',
              title: 'another song',
              artist: 'はしメロ',
              duration: '2:40',
            ),
            // アーティスト不一致
            _searchItem(
              videoId: 'cand_artist',
              title: 'fortune',
              artist: 'someone else',
              duration: '2:40',
            ),
            // 再生時間不一致
            _searchItem(
              videoId: 'cand_duration',
              title: 'fortune',
              artist: 'はしメロ',
              duration: '3:30',
            ),
            // 除外語（歌ってみた）
            _searchItem(
              videoId: 'cand_cover',
              title: 'fortune 歌ってみた',
              artist: 'はしメロ',
              duration: '2:40',
            ),
            // 除外語（live、単語境界）
            _searchItem(
              videoId: 'cand_live',
              title: 'fortune (Live)',
              artist: 'はしメロ',
              duration: '2:40',
            ),
            // 自分自身
            _searchItem(
              videoId: 'atv_fortune',
              title: 'fortune',
              artist: 'はしメロ',
              duration: '2:40',
            ),
          ]);
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream(
        'atv_fortune',
        track: const YtmTrack(
          videoId: 'atv_fortune',
          title: 'fortune',
          artist: 'はしメロ',
          durationSeconds: 160,
        ),
      );

      expect(info, isNull);
      // 候補の player リクエストは元の曲の3回
      // （VISIONOS / IOS / IOS_PRODUCER）だけ
      expect(
        adapter.calls.where((c) => c.options.path.contains('player')),
        hasLength(3),
      );
    },
  );

  test('no alternative search without UNPLAYABLE or track metadata', () async {
    var searchCount = 0;
    _PlayerTestAdapter makeAdapter(dynamic Function() playerResult) {
      return _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          searchCount++;
          return _searchResponse(const []);
        }
        return playerResult();
      });
    }

    const track = YtmTrack(
      videoId: 'atv_x',
      title: 'fortune',
      artist: 'はしメロ',
      durationSeconds: 160,
    );

    // ネットワークエラーだけの失敗では検索しない（IOS 例外を再送出）
    final errorAdapter = makeAdapter(
      () => DioException(
        requestOptions: RequestOptions(path: '/player'),
        type: DioExceptionType.connectionError,
        message: 'offline',
      ),
    );
    final errorClient = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = errorAdapter,
      isWeb: false,
    );
    await expectLater(
      errorClient.resolveAudioStream('atv_x', track: track),
      throwsA(isA<DioException>()),
    );
    expect(searchCount, 0);

    // メタデータなしでは検索しない
    final unplayableAdapter = makeAdapter(
      () => {
        'playabilityStatus': {'status': 'UNPLAYABLE'},
      },
    );
    final unplayableClient = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = unplayableAdapter,
      isWeb: false,
    );
    expect(await unplayableClient.resolveAudioStream('atv_x'), isNull);
    expect(searchCount, 0);

    // 曲名・アーティストが空でも検索しない
    expect(
      await unplayableClient.resolveAudioStream(
        'atv_x',
        track: const YtmTrack(videoId: 'atv_x', title: '', artist: 'はしメロ'),
      ),
      isNull,
    );
    expect(
      await unplayableClient.resolveAudioStream(
        'atv_x',
        track: const YtmTrack(videoId: 'atv_x', title: 'fortune', artist: ' '),
      ),
      isNull,
    );
    expect(searchCount, 0);
  });

  test(
    'alternative search tries at most 3 candidates, second can succeed',
    () async {
      final triedVideoIds = <String>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          return _searchResponse([
            for (var i = 1; i <= 5; i++)
              _searchItem(
                videoId: 'cand_$i',
                title: 'fortune',
                artist: 'はしメロ',
                duration: '2:40',
              ),
          ]);
        }
        final videoId = body['videoId'] as String;
        if (videoId.startsWith('cand_')) {
          triedVideoIds.add(videoId);
          if (videoId == 'cand_2') {
            return _playableAudioResponse('cand2');
          }
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream(
        'atv_fortune',
        track: const YtmTrack(
          videoId: 'atv_fortune',
          title: 'fortune',
          artist: 'はしメロ',
          durationSeconds: 160,
        ),
      );

      expect(info?.url, contains('tag=cand2'));
      // cand_1 は3経路とも不可、cand_2 は VISIONOS で成功
      expect(triedVideoIds, ['cand_1', 'cand_1', 'cand_1', 'cand_2']);
    },
  );

  test(
    'cached alternative runs after same videoId and is evicted on failure',
    () async {
      var searchCount = 0;
      var mvPlayable = true;
      var originalPlayable = false;
      final playerVideoIds = <String>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          searchCount++;
          return _searchResponse([
            _searchItem(
              videoId: 'mv_fortune',
              title: 'fortune / はしメロ：Music Video',
              artist: 'はしメロ',
              duration: '2:40',
            ),
          ]);
        }
        final videoId = body['videoId'] as String;
        playerVideoIds.add(videoId);
        if (videoId == 'atv_fortune' && originalPlayable) {
          return _playableAudioResponse('original');
        }
        if (videoId == 'mv_fortune' && mvPlayable) {
          return _playableAudioResponse('mv');
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      const track = YtmTrack(
        videoId: 'atv_fortune',
        title: 'fortune',
        artist: 'はしメロ',
        durationSeconds: 160,
      );

      final first = await client.resolveAudioStream(
        'atv_fortune',
        track: track,
      );
      expect(first?.videoId, 'mv_fortune');
      expect(searchCount, 1);

      // 2回目も同一 videoId の3経路を先に試し、代替フェーズ先頭で
      // キャッシュ済み代替を使う。検索はしない
      playerVideoIds.clear();
      final second = await client.resolveAudioStream(
        'atv_fortune',
        track: track,
      );
      expect(second?.videoId, 'mv_fortune');
      expect(searchCount, 1);
      expect(playerVideoIds, [
        'atv_fortune',
        'atv_fortune',
        'atv_fortune',
        'mv_fortune',
      ]);

      // 同一 videoId が再生できるようになったら代替より優先する
      originalPlayable = true;
      playerVideoIds.clear();
      final recovered = await client.resolveAudioStream(
        'atv_fortune',
        track: track,
      );
      expect(recovered?.videoId, 'atv_fortune');
      expect(playerVideoIds, ['atv_fortune']);
      expect(searchCount, 1);
      originalPlayable = false;

      // 代替が再生できなくなったら破棄して再検索する
      mvPlayable = false;
      final third = await client.resolveAudioStream(
        'atv_fortune',
        track: track,
      );
      expect(third, isNull);
      // 動画検索で候補が再生できなければ、曲検索も試す
      expect(searchCount, 3);
    },
  );

  test(
    'search and candidate errors are absorbed into the existing contract',
    () async {
      const track = YtmTrack(
        videoId: 'atv_fortune',
        title: 'fortune',
        artist: 'はしメロ',
        durationSeconds: 160,
      );

      // 検索が HTTP エラーでも null（IOS 例外なしの場合）
      final searchErrorAdapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          return DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            message: 'search_http_error',
          );
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });
      final searchErrorClient = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = searchErrorAdapter,
        isWeb: false,
      );
      expect(
        await searchErrorClient.resolveAudioStream('atv_fortune', track: track),
        isNull,
      );

      // VISIONOS UNPLAYABLE + IOS 例外の混合でも発火し、成功すれば返す
      final mixedAdapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          return _searchResponse([
            _searchItem(
              videoId: 'mv_fortune',
              title: 'fortune / はしメロ：Music Video',
              artist: 'はしメロ',
              duration: '2:40',
            ),
          ]);
        }
        final clientName = _clientOf(body)['clientName'];
        if (body['videoId'] == 'mv_fortune') {
          return _playableAudioResponse('mv_mixed');
        }
        if (clientName == 'IOS') {
          return DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            message: 'ios_http_error',
          );
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });
      final mixedClient = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = mixedAdapter,
        isWeb: false,
      );
      final mixedInfo = await mixedClient.resolveAudioStream(
        'atv_fortune',
        track: track,
      );
      expect(mixedInfo?.url, contains('tag=mv_mixed'));

      // 代替も失敗したら元の IOS 例外を再送出する
      final failAdapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          return _searchResponse(const []);
        }
        final clientName = _clientOf(body)['clientName'];
        if (clientName == 'IOS') {
          return DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            message: 'ios_http_error',
          );
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });
      final failClient = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = failAdapter,
        isWeb: false,
      );
      await expectLater(
        failClient.resolveAudioStream('atv_fortune', track: track),
        throwsA(
          isA<DioException>().having(
            (e) => e.message,
            'message',
            'ios_http_error',
          ),
        ),
      );

      // 候補1件目の IOS 例外で2件目を試す
      final candidateErrorAdapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          return _searchResponse([
            _searchItem(
              videoId: 'cand_1',
              title: 'fortune',
              artist: 'はしメロ',
              duration: '2:40',
            ),
            _searchItem(
              videoId: 'cand_2',
              title: 'fortune',
              artist: 'はしメロ',
              duration: '2:40',
            ),
          ]);
        }
        final clientName = _clientOf(body)['clientName'];
        if (body['videoId'] == 'cand_2') {
          return _playableAudioResponse('cand2_after_error');
        }
        if (body['videoId'] == 'cand_1' && clientName == 'IOS') {
          return DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            message: 'cand1_ios_error',
          );
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });
      final candidateErrorClient = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = candidateErrorAdapter,
        isWeb: false,
      );
      final candidateInfo = await candidateErrorClient.resolveAudioStream(
        'atv_fortune',
        track: track,
      );
      expect(candidateInfo?.url, contains('tag=cand2_after_error'));
    },
  );

  test('cancel rethrows immediately without further attempts', () async {
    // 匿名取得でのキャンセル
    final cancelAdapter = _PlayerTestAdapter((options, body) {
      return DioException(
        requestOptions: options,
        type: DioExceptionType.cancel,
      );
    });
    final cancelClient = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = cancelAdapter,
      isWeb: false,
      credentialsProvider: () => _testCredentials,
    );
    await expectLater(
      cancelClient.resolveAudioStream('vid_cancel'),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(cancelAdapter.calls, hasLength(1));

    // 代替検索段階でのキャンセルも再送出される
    final searchCancelAdapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_anon'},
        };
      }
      if (options.path.contains('search')) {
        return DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
        );
      }
      return {
        'playabilityStatus': {'status': 'UNPLAYABLE'},
      };
    });
    final searchCancelClient = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = searchCancelAdapter,
      isWeb: false,
    );
    await expectLater(
      searchCancelClient.resolveAudioStream(
        'atv_fortune',
        track: const YtmTrack(
          videoId: 'atv_fortune',
          title: 'fortune',
          artist: 'はしメロ',
          durationSeconds: 160,
        ),
      ),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
  });

  test(
    'anonymous visitorData fetch failure still tries IOS without visitorData',
    () async {
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        final client = _clientOf(body);
        if (client['clientName'] == 'VISIONOS') {
          return {
            'playabilityStatus': {'status': 'UNPLAYABLE'},
          };
        }
        expect(client['clientName'], 'IOS');
        expect(client['visitorData'], isNull);
        return _playableAudioResponse('ios_no_anon_vd');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream('vid_no_anon_vd');
      expect(info?.url, contains('tag=ios_no_anon_vd'));
    },
  );

  test(
    'IOS_PRODUCER runs third only when both routes are unavailable',
    () async {
      var anonFetchCount = 0;
      final seen = <({String client, Object? visitorData})>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          anonFetchCount++;
          return {
            'responseContext': {'visitorData': 'vd_$anonFetchCount'},
          };
        }
        final client = _clientOf(body);
        seen.add((
          client: client['clientName'] as String,
          visitorData: client['visitorData'],
        ));
        if (client['clientName'] == 'IOS_PRODUCER') {
          expect(client['clientVersion'], '0.147.945');
          expect(client['deviceMake'], 'Apple');
          expect(client['deviceModel'], 'iPhone16,2');
          expect(client['osName'], 'iPhone');
          expect(client['osVersion'], '18.3.2.22D82');
          expect(options.headers['X-YouTube-Client-Name'], '92');
          expect(
            options.headers['User-Agent'],
            YtmInnerTubeClient.iosProducerUserAgent,
          );
          return _playableAudioResponse('producer');
        }
        return _statusResponse(
          client['clientName'] == 'VISIONOS' ? 'LOGIN_REQUIRED' : 'UNPLAYABLE',
        );
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream('vid_producer');

      expect(info?.url, contains('tag=producer'));
      expect(info?.mimeType, contains('audio/mp4'));
      expect(info?.fallbackUrl, isNull);
      expect(
        info?.headers['User-Agent'],
        YtmInnerTubeClient.iosProducerUserAgent,
      );
      // 不可のたびに visitorData を再取得して後段へ渡す
      expect(seen, [
        (client: 'VISIONOS', visitorData: 'vd_1'),
        (client: 'IOS', visitorData: 'vd_2'),
        (client: 'IOS_PRODUCER', visitorData: 'vd_3'),
      ]);
    },
  );

  test(
    'IOS_PRODUCER does not run on network error or OK without format',
    () async {
      Future<List<String>> runCase(
        dynamic Function(String clientName, RequestOptions options) respond,
      ) async {
        final seenClients = <String>[];
        final adapter = _PlayerTestAdapter((options, body) {
          if (options.path.contains('browse')) {
            return {
              'responseContext': {'visitorData': 'vd_gate'},
            };
          }
          final clientName = _clientNameOf(body);
          seenClients.add(clientName);
          return respond(clientName, options);
        });
        final client = YtmInnerTubeClient(
          dio: Dio()..httpClientAdapter = adapter,
          isWeb: false,
        );
        try {
          await client.resolveAudioStream('vid_gate');
        } on DioException {
          // IOS 例外の契約は別テストで固定する
        }
        return seenClients;
      }

      // VISIONOS ネットワークエラー + IOS 不可
      expect(
        await runCase(
          (clientName, options) => clientName == 'VISIONOS'
              ? DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                )
              : _statusResponse('UNPLAYABLE'),
        ),
        ['VISIONOS', 'IOS'],
      );
      // VISIONOS 不可 + IOS ネットワークエラー
      expect(
        await runCase(
          (clientName, options) => clientName == 'IOS'
              ? DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                )
              : _statusResponse('UNPLAYABLE'),
        ),
        ['VISIONOS', 'IOS'],
      );
      // VISIONOS OK だが format なし + IOS 不可
      expect(
        await runCase(
          (clientName, options) => clientName == 'VISIONOS'
              ? _statusResponse('OK')
              : _statusResponse('UNPLAYABLE'),
        ),
        ['VISIONOS', 'IOS'],
      );
      // VISIONOS 不可 + IOS OK だが format なし
      expect(
        await runCase(
          (clientName, options) => clientName == 'IOS'
              ? _statusResponse('OK')
              : _statusResponse('UNPLAYABLE'),
        ),
        ['VISIONOS', 'IOS'],
      );
      // status が無い応答は再生不可系に含めない
      expect(
        await runCase(
          (clientName, options) => clientName == 'VISIONOS'
              ? <String, dynamic>{}
              : _statusResponse('UNPLAYABLE'),
        ),
        ['VISIONOS', 'IOS'],
      );
    },
  );

  test('alternative search runs only after IOS_PRODUCER also fails', () async {
    final events = <String>[];
    final adapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_alt_order'},
        };
      }
      if (options.path.contains('search')) {
        events.add('search');
        return _searchResponse([
          _searchItem(
            videoId: 'mv_fortune',
            title: 'fortune / はしメロ：Music Video',
            artist: 'はしメロ',
            duration: '2:40',
          ),
        ]);
      }
      events.add('${body['videoId']}:${_clientNameOf(body)}');
      if (body['videoId'] == 'mv_fortune') {
        return _playableAudioResponse('mv_after_producer');
      }
      return _statusResponse('UNPLAYABLE');
    });

    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
    );
    final info = await client.resolveAudioStream(
      'atv_fortune',
      track: const YtmTrack(
        videoId: 'atv_fortune',
        title: 'fortune',
        artist: 'はしメロ',
        durationSeconds: 160,
      ),
    );

    expect(info?.url, contains('tag=mv_after_producer'));
    expect(events, [
      'atv_fortune:VISIONOS',
      'atv_fortune:IOS',
      'atv_fortune:IOS_PRODUCER',
      'search',
      'mv_fortune:VISIONOS',
    ]);
  });

  test('web producer UNPLAYABLE alone triggers alternative search', () async {
    final events = <String>[];
    final adapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_web_alt'},
        };
      }
      if (options.path.contains('search')) {
        events.add('search');
        return _searchResponse([
          _searchItem(
            videoId: 'mv_fortune',
            title: 'fortune / はしメロ：Music Video',
            artist: 'はしメロ',
            duration: '2:40',
          ),
        ]);
      }
      final clientName = _clientNameOf(body);
      events.add('${body['videoId']}:$clientName');
      if (body['videoId'] == 'mv_fortune') {
        return _playableAudioResponse('mv_web_alt');
      }
      if (clientName == 'IOS_PRODUCER') {
        return _statusResponse('UNPLAYABLE');
      }
      return DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
      );
    });
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: true,
    );
    final info = await client.resolveAudioStream(
      'atv_fortune',
      track: const YtmTrack(
        videoId: 'atv_fortune',
        title: 'fortune',
        artist: 'はしメロ',
        durationSeconds: 160,
      ),
    );
    expect(info?.url, contains('tag=mv_web_alt'));
    expect(events, [
      'atv_fortune:VISIONOS',
      'atv_fortune:IOS_PRODUCER',
      'atv_fortune:IOS',
      'search',
      'mv_fortune:VISIONOS',
    ]);
  });

  test('web IOS_PRODUCER keeps stream headers empty', () async {
    final adapter = _PlayerTestAdapter((options, body) {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_web_producer'},
        };
      }
      if (_clientNameOf(body) == 'IOS_PRODUCER') {
        expect(
          options.headers['X-Ytm-Target-Ua'],
          YtmInnerTubeClient.iosProducerUserAgent,
        );
        return _playableAudioResponse('producer_web');
      }
      return _statusResponse('UNPLAYABLE');
    });

    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: true,
    );
    final info = await client.resolveAudioStream('vid_producer_web');
    expect(info?.url, contains('tag=producer_web'));
    expect(info?.headers, isEmpty);
  });
  test('anonymous timeout constants are 25s total and 10s per attempt', () {
    expect(
      YtmInnerTubeClient.anonymousResolveTimeout,
      const Duration(seconds: 25),
    );
    expect(
      YtmInnerTubeClient.anonymousAttemptTimeout,
      const Duration(seconds: 10),
    );
    expect(
      YtmInnerTubeClient.premiumResolveTimeout,
      const Duration(seconds: 10),
    );
  });

  test(
    'attempt timeout moves to IOS, cancels child, and skips producer',
    () async {
      final seenClients = <String>[];
      CancelToken? visionOsToken;
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_timeout'},
          };
        }
        final clientName = _clientNameOf(body);
        seenClients.add(clientName);
        if (clientName == 'VISIONOS') {
          visionOsToken = options.cancelToken;
          await Future<void>.delayed(const Duration(milliseconds: 120));
          return _playableAudioResponse('too_late');
        }
        if (clientName == 'IOS') {
          return _statusResponse('UNPLAYABLE');
        }
        return _playableAudioResponse('producer_should_not_run');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        anonymousTimeout: const Duration(seconds: 5),
        attemptTimeout: const Duration(milliseconds: 30),
      );
      final info = await client.resolveAudioStream('vid_attempt_timeout');

      // 1 試行タイムアウトはネットワークエラー分類で、両方再生不可系では
      // ないため IOS_PRODUCER は発火しない
      expect(info, isNull);
      expect(seenClients, ['VISIONOS', 'IOS']);
      expect(visionOsToken?.isCancelled, isTrue);
    },
  );

  test('IOS attempt timeout is kept as the IOS error', () async {
    final seenClients = <String>[];
    final adapter = _PlayerTestAdapter((options, body) async {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_ios_timeout'},
        };
      }
      final clientName = _clientNameOf(body);
      seenClients.add(clientName);
      if (clientName == 'IOS') {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        return _playableAudioResponse('too_late');
      }
      return _statusResponse('UNPLAYABLE');
    });

    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      anonymousTimeout: const Duration(seconds: 5),
      attemptTimeout: const Duration(milliseconds: 30),
    );
    await expectLater(
      client.resolveAudioStream('vid_ios_timeout'),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.receiveTimeout,
        ),
      ),
    );
    expect(seenClients, ['VISIONOS', 'IOS']);
  });

  // The deadline is measured with a real Stopwatch, which fake time does not
  // move, while its timer runs on fake time. With a deadline of minutes, real
  // delays cannot use it up before the stalled request starts, and elapsing
  // fake time then fires the timer without waiting.
  const longDeadline = Duration(minutes: 10);

  test('deadline truncates the attempt and starts no later route', () {
    fakeAsync((async) {
      final seenClients = <String>[];
      CancelToken? visionOsToken;
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_deadline'},
          };
        }
        final clientName = _clientNameOf(body);
        seenClients.add(clientName);
        if (clientName == 'VISIONOS') {
          visionOsToken = options.cancelToken;
          // Cut off by the remaining deadline, not by the attempt limit.
          return Completer<Map<String, dynamic>>().future;
        }
        return _playableAudioResponse('later_should_not_run');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        anonymousTimeout: longDeadline,
        attemptTimeout: longDeadline * 2,
      );
      var completed = false;
      YtmStreamInfo? info;
      unawaited(
        client.resolveAudioStream('vid_deadline').then((value) {
          completed = true;
          info = value;
        }),
      );
      async.elapse(Duration.zero);
      expect(seenClients, ['VISIONOS']);
      expect(completed, isFalse);

      async.elapse(longDeadline);
      expect(completed, isTrue);
      expect(info, isNull);
      expect(seenClients, ['VISIONOS']);
      expect(visionOsToken?.isCancelled, isTrue);
    });
  });

  test('deadline during alternative search keeps the held IOS error', () {
    fakeAsync((async) {
      var searchCalls = 0;
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_deadline_alt'},
          };
        }
        if (options.path.contains('search')) {
          searchCalls++;
          return Completer<Map<String, dynamic>>().future;
        }
        if (_clientNameOf(body) == 'IOS') {
          return DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            message: 'ios_http_error',
          );
        }
        return _statusResponse('UNPLAYABLE');
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        anonymousTimeout: longDeadline,
        attemptTimeout: longDeadline * 2,
      );
      Object? error;
      unawaited(
        client
            .resolveAudioStream(
              'atv_fortune',
              track: const YtmTrack(
                videoId: 'atv_fortune',
                title: 'fortune',
                artist: 'はしメロ',
                durationSeconds: 160,
              ),
            )
            .then<void>((_) {}, onError: (Object e) => error = e),
      );
      async.elapse(Duration.zero);
      expect(searchCalls, 1);
      expect(error, isNull);

      async.elapse(longDeadline);
      expect(searchCalls, 1);
      expect(
        error,
        isA<DioException>().having(
          (e) => e.message,
          'message',
          'ios_http_error',
        ),
      );
    });
  });

  test('outer cancel during a route starts no later route', () async {
    final seenClients = <String>[];
    final visionOsStarted = Completer<void>();
    final adapter = _PlayerTestAdapter((options, body) async {
      if (options.path.contains('browse')) {
        return {
          'responseContext': {'visitorData': 'vd_cancel'},
        };
      }
      final clientName = _clientNameOf(body);
      seenClients.add(clientName);
      if (clientName == 'VISIONOS') {
        if (!visionOsStarted.isCompleted) {
          visionOsStarted.complete();
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return _playableAudioResponse('too_late');
      }
      return _playableAudioResponse('later_should_not_run');
    });

    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
    );
    final cancelToken = CancelToken();
    final future = client.resolveAudioStream(
      'vid_outer_cancel',
      cancelToken: cancelToken,
    );
    await visionOsStarted.future;
    cancelToken.cancel('test cancel');
    await expectLater(
      future,
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(seenClients, ['VISIONOS']);
  });

  test(
    'songs search finds a same-title release when no video matches',
    () async {
      final searchedParams = <Object?>[];
      final searchedQueries = <String>[];
      final adapter = _PlayerTestAdapter((options, body) {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_anon'},
          };
        }
        if (options.path.contains('search')) {
          searchedParams.add(body['params']);
          searchedQueries.add(body['query'] as String);
          if (body['params'] == YtmSearchFilter.videos.params) {
            // ファンのアップロード等、曲名が一致しない動画だけ
            return _searchResponse([
              _searchItem(
                videoId: 'fan_upload',
                title: 'AVID - SawanoHiroyuki[nZk]:mizuki ( Ending 86 )',
                artist: 'ShiRo',
                duration: '4:11',
              ),
            ]);
          }
          return _searchResponse([
            _searchItem(
              videoId: 'single_avid',
              title: 'Avid（feat. mizuki）',
              artist: 'SawanoHiroyuki[nZk]',
              duration: '4:11',
            ),
          ]);
        }
        if (body['videoId'] == 'single_avid') {
          return _playableAudioResponse('single');
        }
        return {
          'playabilityStatus': {'status': 'UNPLAYABLE'},
        };
      });

      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );
      final info = await client.resolveAudioStream(
        'atv_avid',
        track: const YtmTrack(
          videoId: 'atv_avid',
          title: 'Avid（feat. mizuki）',
          artist: 'SawanoHiroyuki[nZk]',
          durationSeconds: 248,
        ),
      );

      expect(info?.videoId, 'single_avid');
      expect(searchedParams, [
        YtmSearchFilter.videos.params,
        YtmSearchFilter.songs.params,
      ]);
      // 曲検索は曲名だけ・全角括弧は空白（アーティストを足すと落ちるため）
      expect(searchedQueries, [
        'Avid（feat. mizuki） SawanoHiroyuki[nZk]',
        'Avid feat. mizuki',
      ]);
    },
  );

  group('visitorData warm-up and HLS manifest cap (#229)', () {
    test('warmUpPlayerVisitorData deduplicates calls and avoids browse RTT on resolve', () async {
      var browseCalls = 0;
      final gate = Completer<void>();
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          browseCalls++;
          await gate.future;
          return {
            'responseContext': {'visitorData': 'vd_warm_1'},
          };
        }
        expect(_clientOf(body)['visitorData'], 'vd_warm_1');
        return _playableAudioResponse('warmed');
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );

      final w1 = client.warmUpPlayerVisitorData();
      final w2 = client.warmUpPlayerVisitorData();
      gate.complete();
      await Future.wait([w1, w2]);
      expect(browseCalls, 1);

      final stream = await client.resolveAudioStream('vid_after_warm');
      expect(stream?.url, contains('tag=warmed'));
      expect(browseCalls, 1);
    });

    test('failed warmUpPlayerVisitorData clears in-flight future so next call retries', () async {
      var browseCalls = 0;
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          browseCalls++;
          if (browseCalls == 1) {
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
            );
          }
          return {
            'responseContext': {'visitorData': 'vd_recovered'},
          };
        }
        expect(_clientOf(body)['visitorData'], 'vd_recovered');
        return _playableAudioResponse('recovered');
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );

      await client.warmUpPlayerVisitorData();
      expect(browseCalls, 1);

      await client.warmUpPlayerVisitorData();
      expect(browseCalls, 2);

      final stream = await client.resolveAudioStream('vid_after_retry');
      expect(stream?.url, contains('tag=recovered'));
      expect(browseCalls, 2);
    });

    test('cancelling a caller joining warm-up does not abort warm-up for concurrent download', () async {
      var browseCalls = 0;
      final gate = Completer<void>();
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          browseCalls++;
          await gate.future;
          return {
            'responseContext': {'visitorData': 'vd_shared'},
          };
        }
        expect(_clientOf(body)['visitorData'], 'vd_shared');
        return _playableAudioResponse('shared_ok');
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );

      unawaited(client.warmUpPlayerVisitorData());
      final cancelA = CancelToken();
      final playbackFuture = client.resolveAudioStream(
        'vid_cancelled',
        cancelToken: cancelA,
      );
      final downloadFuture = client.resolveAudioStream('vid_download');

      cancelA.cancel('track switched');
      await expectLater(playbackFuture, throwsA(isA<DioException>()));

      gate.complete();
      final dlStream = await downloadFuture;
      expect(dlStream?.url, contains('tag=shared_ok'));
      expect(browseCalls, 1);
    });

    test('hlsManifestTimeout is 1.2s and slow HLS manifest falls back to direct stream', () async {
      expect(
        YtmInnerTubeClient.hlsManifestTimeout,
        const Duration(milliseconds: 1200),
      );
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          return {
            'responseContext': {'visitorData': 'vd_hls_cap'},
          };
        }
        if (options.path.contains('master.m3u8')) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return '#EXTM3U\n';
        }
        return {
          'playabilityStatus': {'status': 'OK'},
          'videoDetails': {'lengthSeconds': '200'},
          'streamingData': {
            'hlsManifestUrl': 'https://manifest.googlevideo.com/master.m3u8',
            'adaptiveFormats': [
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 129000,
                'url': 'https://rr1---sn-test.googlevideo.com/videoplayback?tag=direct_fallback',
              },
            ],
          },
        };
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        preferNativeHls: true,
        attemptTimeout: const Duration(milliseconds: 50),
      );

      final stream = await client.resolveAudioStream('vid_slow_hls');
      expect(stream?.url, contains('tag=direct_fallback'));
      expect(stream?.isHls, isFalse);
    });

    test('playabilityUnavailable invalidation performs direct visitorData reacquire '
        'instead of joining warm-up', () async {
      var browseCalls = 0;
      final seenVds = <String?>[];
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          browseCalls++;
          return {
            'responseContext': {'visitorData': 'vd_$browseCalls'},
          };
        }
        final clientName = _clientNameOf(body);
        seenVds.add(_clientOf(body)['visitorData'] as String?);
        if (clientName == 'VISIONOS') {
          return _statusResponse('UNPLAYABLE');
        }
        return _playableAudioResponse('ios_after_reacquire');
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
      );

      await client.warmUpPlayerVisitorData();
      expect(browseCalls, 1);

      final stream = await client.resolveAudioStream('vid_reacquire_vd');
      expect(stream?.url, contains('tag=ios_after_reacquire'));
      expect(browseCalls, 2);
      expect(seenVds, ['vd_1', 'vd_2']);
    });

    test('Premium attempt warms visitorData in parallel so anonymous fallback reuses it', () async {
      var browseCalls = 0;
      final adapter = _PlayerTestAdapter((options, body) async {
        if (options.path.contains('browse')) {
          browseCalls++;
          return {
            'responseContext': {'visitorData': 'vd_parallel_premium'},
          };
        }
        expect(_clientOf(body)['visitorData'], 'vd_parallel_premium');
        return _playableAudioResponse('anon_after_premium');
      });
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        credentialsProvider: () => _testCredentials,
        highQualityAudioProvider: () => true,
        premiumResolver: _NullPremiumResolverForTest(),
      );

      final stream = await client.resolveAudioStream('vid_premium_fallback');
      expect(stream?.url, contains('tag=anon_after_premium'));
      expect(browseCalls, 1);
    });
  });
}

class _NullPremiumResolverForTest implements PremiumAudioResolver {
  @override
  Future<YtmStreamInfo?> resolve(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return null;
  }

  @override
  Future<void> warmUp() async {}
}

Map<String, dynamic> _searchItem({
  required String videoId,
  required String title,
  required String artist,
  required String duration,
}) {
  return {
    'musicResponsiveListItemRenderer': {
      'flexColumns': [
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {
                  'text': title,
                  'navigationEndpoint': {
                    'watchEndpoint': {'videoId': videoId},
                  },
                },
              ],
            },
          },
        },
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': '動画'},
                {'text': ' • '},
                {'text': artist},
                {'text': ' • '},
                {'text': duration},
              ],
            },
          },
        },
      ],
    },
  };
}

Map<String, dynamic> _searchResponse(List<Map<String, dynamic>> items) {
  return {
    'contents': {
      'tabbedSearchResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'selected': true,
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'musicShelfRenderer': {'contents': items},
                    },
                  ],
                },
              },
            },
          },
        ],
      },
    },
  };
}
