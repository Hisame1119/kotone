import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/premium_stream_resolver.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_playback_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

class _FakePremiumResolver implements PremiumAudioResolver {
  _FakePremiumResolver(this._result);

  final YtmStreamInfo? _result;
  int resolveCalls = 0;
  int warmUpCalls = 0;
  final List<bool> lastResortFlags = [];

  @override
  Future<YtmStreamInfo?> resolve(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  }) async {
    resolveCalls++;
    lastResortFlags.add(lastResort);
    return _result;
  }

  @override
  Future<void> warmUp() async {
    warmUpCalls++;
  }
}

class _FakeLiveResolver extends _FakePremiumResolver
    implements SignedInLiveResolver {
  _FakeLiveResolver({this.live = true}) : super(null);

  final bool live;
  int liveCalls = 0;
  bool hang = false;
  bool ended = false;
  bool cancelled = false;

  @override
  Future<YtmStreamInfo?> resolveLiveHls(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
  }) async {
    liveCalls++;
    if (hang) {
      await cancelToken!.whenCancel;
      cancelled = true;
      throw DioException(
        requestOptions: RequestOptions(path: 'live'),
        type: DioExceptionType.cancel,
      );
    }
    if (ended) throw const YtmLiveEndedException();
    if (!live) return null;
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://manifest.example/live.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 0,
      isHls: true,
      isLive: true,
      headers: const {'User-Agent': 'ua'},
    );
  }
}

class _HangingPremiumResolver implements PremiumAudioResolver {
  bool cancelled = false;

  @override
  Future<YtmStreamInfo?> resolve(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  }) async {
    await cancelToken?.whenCancel;
    cancelled = true;
    throw DioException(
      requestOptions: RequestOptions(path: 'premium'),
      type: DioExceptionType.cancel,
    );
  }

  @override
  Future<void> warmUp() async {}
}

class _SlowPremiumResolver implements PremiumAudioResolver {
  _SlowPremiumResolver(this._delay, this._result);

  final Duration _delay;
  final YtmStreamInfo? _result;

  @override
  Future<YtmStreamInfo?> resolve(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  }) async {
    await Future<void>.delayed(_delay);
    return _result;
  }

  @override
  Future<void> warmUp() async {}
}

class _Adapter implements HttpClientAdapter {
  _Adapter({this.unplayable = false, this.answers = const {}});

  /// Playability status (String) or HTTP status (int) per client name.
  final Map<String, Object> answers;

  /// true なら匿名の全経路が UNPLAYABLE を返す（Premium 限定曲の再現）。
  final bool unplayable;
  final List<String> clients = [];
  int manifestCalls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.contains('browse')) {
      return ResponseBody.fromString(
        jsonEncode({
          'responseContext': {'visitorData': 'vd_test'},
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.contains('live.m3u8')) {
      manifestCalls++;
      return ResponseBody.fromString(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360,'
        'CODECS="mp4a.40.2,avc1.4D401E"\nhttps://manifest.example/v.m3u8\n',
        200,
      );
    }
    final body = options.data as Map;
    final clientName =
        ((body['context'] as Map)['client'] as Map)['clientName'] as String;
    clients.add(clientName);
    final answer = answers[clientName] ?? (unplayable ? 'UNPLAYABLE' : null);
    if (answer is int) {
      return ResponseBody.fromString('{}', answer);
    }
    if (answer != null) {
      return ResponseBody.fromString(
        jsonEncode({
          'playabilityStatus': {'status': answer},
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString(
      jsonEncode({
        'playabilityStatus': {'status': 'OK'},
        'videoDetails': {'lengthSeconds': '200'},
        'streamingData': {
          'adaptiveFormats': [
            {
              'itag': 140,
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 129000,
              'url': 'https://example.com/videoplayback?tag=anonymous',
            },
          ],
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final _creds = YtmAuthCredentials(
  rawCookie: 'SAPISID=test_sapisid; SID=test_sid',
  sapisid: 'test_sapisid',
  savedAt: DateTime.utc(2026, 12, 11),
);

YtmStreamInfo _premiumInfo() {
  return const YtmStreamInfo(
    videoId: 'vid1',
    url: 'https://example.com/videoplayback?tag=premium',
    mimeType: 'audio/webm; codecs="opus"',
    bitrate: 270000,
  );
}

void main() {
  group('stations refused anonymously', () {
    const refused = {
      'VISIONOS': 'LOGIN_REQUIRED',
      'IOS': 'LOGIN_REQUIRED',
      'IOS_PRODUCER': 'LOGIN_REQUIRED',
    };
    YtmInnerTubeClient build(
      _Adapter adapter,
      _FakeLiveResolver resolver, {
      bool signedIn = true,
      bool isWeb = false,
    }) => YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: isWeb,
      credentialsProvider: () => signedIn ? _creds : null,
      highQualityAudioProvider: () => false,
      premiumResolver: resolver,
    );
    final throwsRefused = throwsA(isA<YtmLiveRefusedException>());

    test('are played through the signed-in route', () async {
      final adapter = _Adapter(answers: refused);
      final resolver = _FakeLiveResolver();
      final client = build(adapter, resolver);
      final video = await client.resolveLiveVideoStream('vid1');
      expect(video?.hasVideo, isTrue);
      expect(video?.isLive, isTrue);
      expect(adapter.clients, ['VISIONOS', 'IOS', 'IOS_PRODUCER']);
      // The credentials stay with the player request.
      final names = [for (final k in video!.headers.keys) k.toLowerCase()];
      expect(names, isNot(contains('cookie')));
      expect(names, isNot(contains('authorization')));
      expect(adapter.manifestCalls, 0, reason: '#296: left to the player');

      final audio = await client.resolveLiveAudioStream('vid1');
      expect(audio?.isLive, isTrue);
      expect(resolver.liveCalls, 2);
    });

    test('say so when there is no signed-in route or it fails', () async {
      final guest = _FakeLiveResolver();
      final web = _FakeLiveResolver();
      for (final client in [
        build(_Adapter(answers: refused), guest, signedIn: false),
        build(_Adapter(answers: refused), web, isWeb: true),
        build(_Adapter(answers: refused), _FakeLiveResolver(live: false)),
      ]) {
        await expectLater(client.resolveLiveVideoStream('vid1'), throwsRefused);
        await expectLater(client.resolveLiveAudioStream('vid1'), throwsRefused);
      }
      expect(guest.liveCalls + web.liveCalls, 0);
    });

    test('that are over say so', () async {
      final resolver = _FakeLiveResolver()..ended = true;
      final client = build(_Adapter(answers: refused), resolver);
      final throwsEnded = throwsA(isA<YtmLiveEndedException>());
      await expectLater(client.resolveLiveVideoStream('vid1'), throwsEnded);
      await expectLater(client.resolveLiveAudioStream('vid1'), throwsEnded);
    });

    test('other failures stay as they were', () async {
      final resolver = _FakeLiveResolver();
      final client = build(_Adapter(unplayable: true), resolver);
      expect(await client.resolveLiveVideoStream('vid1'), isNull);
      expect(await client.resolveLiveAudioStream('vid1'), isNull);
      expect(resolver.liveCalls, 0);
    });

    test('cancelling reaches the signed-in route', () async {
      final resolver = _FakeLiveResolver()..hang = true;
      final client = build(_Adapter(answers: refused), resolver);
      final token = CancelToken();
      final result = client.resolveLiveVideoStream('vid1', cancelToken: token);
      final expectation = expectLater(
        result,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      while (resolver.liveCalls == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      token.cancel();
      await expectation;
      expect(resolver.cancelled, isTrue);
    });
  });

  test('premium result wins over anonymous path', () async {
    final adapter = _Adapter();
    final premium = _FakePremiumResolver(_premiumInfo());
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      credentialsProvider: () => _creds,
      highQualityAudioProvider: () => true,
      premiumResolver: premium,
    );
    final info = await client.resolveAudioStream('vid1');
    expect(info!.url, contains('tag=premium'));
    expect(adapter.clients, isEmpty);
  });

  test('premium failure falls back to anonymous VISIONOS', () async {
    final adapter = _Adapter();
    final premium = _FakePremiumResolver(null);
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      credentialsProvider: () => _creds,
      highQualityAudioProvider: () => true,
      premiumResolver: premium,
    );
    final info = await client.resolveAudioStream('vid1');
    expect(premium.resolveCalls, 1);
    expect(adapter.clients, ['VISIONOS']);
    expect(info!.url, contains('tag=anonymous'));
  });

  test('premium timeout cancels background work and falls back', () async {
    final adapter = _Adapter();
    final premium = _HangingPremiumResolver();
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      credentialsProvider: () => _creds,
      highQualityAudioProvider: () => true,
      premiumResolver: premium,
      premiumTimeout: const Duration(milliseconds: 50),
    );
    final info = await client.resolveAudioStream('vid1');
    expect(info!.url, contains('tag=anonymous'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(premium.cancelled, isTrue);
  });

  test('normal quality skips premium path entirely', () async {
    final adapter = _Adapter();
    final premium = _FakePremiumResolver(_premiumInfo());
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      credentialsProvider: () => _creds,
      highQualityAudioProvider: () => false,
      premiumResolver: premium,
    );
    final info = await client.resolveAudioStream('vid1');
    expect(premium.resolveCalls, 0);
    expect(info!.url, contains('tag=anonymous'));
  });

  test(
    'iOS also uses premium path first and warms up with high quality',
    () async {
      final adapter = _Adapter();
      final premium = _FakePremiumResolver(_premiumInfo());
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        isIos: true,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => true,
        premiumResolver: premium,
      );
      client.warmUpPremiumAudio();
      final info = await client.resolveAudioStream('vid1');
      expect(premium.warmUpCalls, 1);
      expect(premium.resolveCalls, 1);
      expect(premium.lastResortFlags, [false]);
      expect(adapter.clients, isEmpty);
      expect(info!.url, contains('tag=premium'));
    },
  );

  test(
    'iOS with normal quality neither warms up nor uses premium first',
    () async {
      final adapter = _Adapter();
      final premium = _FakePremiumResolver(_premiumInfo());
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        isIos: true,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => false,
        premiumResolver: premium,
      );
      client.warmUpPremiumAudio();
      final info = await client.resolveAudioStream('vid1');
      expect(premium.warmUpCalls, 0);
      expect(premium.resolveCalls, 0);
      expect(adapter.clients, ['VISIONOS']);
      expect(info!.url, contains('tag=anonymous'));
    },
  );

  test('allowPremium false resolves via anonymous path only', () async {
    final adapter = _Adapter();
    final premium = _FakePremiumResolver(_premiumInfo());
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      isIos: false,
      credentialsProvider: () => _creds,
      highQualityAudioProvider: () => true,
      premiumResolver: premium,
    );
    final info = await client.resolveAudioStream('vid1', allowPremium: false);
    expect(premium.resolveCalls, 0);
    expect(adapter.clients, ['VISIONOS']);
    expect(info!.url, contains('tag=anonymous'));
  });

  test('without quality wiring premium path stays disabled', () async {
    final adapter = _Adapter();
    final client = YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      credentialsProvider: () => _creds,
    );
    final info = await client.resolveAudioStream('vid1');
    expect(adapter.clients, ['VISIONOS']);
    expect(info!.url, contains('tag=anonymous'));
  });

  group('Premium 限定曲（匿名が全経路 UNPLAYABLE）の最後の手段', () {
    test('iOS・通常音質でも匿名の全経路の後に認証経路で解決する', () async {
      final adapter = _Adapter(unplayable: true);
      final premium = _FakePremiumResolver(_premiumInfo());
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = adapter,
        isWeb: false,
        isIos: true,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => false,
        premiumResolver: premium,
      );
      client.warmUpPremiumAudio();
      final info = await client.resolveAudioStream('vid1');
      expect(premium.warmUpCalls, 0);
      expect(premium.resolveCalls, 1);
      // 匿名の全経路を試した後に認証経路へ進む
      expect(premium.lastResortFlags, [true]);
      expect(adapter.clients, ['VISIONOS', 'IOS', 'IOS_PRODUCER']);
      expect(info!.url, contains('tag=premium'));
    });

    test('通常音質でも認証経路で解決する', () async {
      final premium = _FakePremiumResolver(_premiumInfo());
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = _Adapter(unplayable: true),
        isWeb: false,
        isIos: false,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => false,
        premiumResolver: premium,
      );
      final info = await client.resolveAudioStream('vid1');
      expect(premium.resolveCalls, 1);
      expect(info!.url, contains('tag=premium'));
    });

    test('高音質で第一候補として失敗済みなら二度試さない', () async {
      final premium = _FakePremiumResolver(null);
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = _Adapter(unplayable: true),
        isWeb: false,
        isIos: false,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => true,
        premiumResolver: premium,
      );
      expect(await client.resolveAudioStream('vid1'), isNull);
      expect(premium.resolveCalls, 1);
    });

    test('allowPremium false（再生エラーからの回復）では使わない', () async {
      final premium = _FakePremiumResolver(_premiumInfo());
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = _Adapter(unplayable: true),
        isWeb: false,
        isIos: true,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => true,
        premiumResolver: premium,
      );
      expect(
        await client.resolveAudioStream('vid1', allowPremium: false),
        isNull,
      );
      expect(premium.resolveCalls, 0);
    });

    test('最後の手段は通常より長い予算で待つ（初回の解読器準備のため）', () async {
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = _Adapter(unplayable: true),
        isWeb: false,
        isIos: true,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => false,
        premiumResolver: _SlowPremiumResolver(
          const Duration(milliseconds: 150),
          _premiumInfo(),
        ),
        premiumTimeout: const Duration(milliseconds: 50),
        lastResortTimeout: const Duration(seconds: 2),
      );
      final info = await client.resolveAudioStream('vid1');
      expect(info!.url, contains('tag=premium'));
    });

    test('最後の手段も予算を超えたら打ち切る', () async {
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = _Adapter(unplayable: true),
        isWeb: false,
        isIos: true,
        credentialsProvider: () => _creds,
        highQualityAudioProvider: () => false,
        premiumResolver: _SlowPremiumResolver(
          const Duration(milliseconds: 300),
          _premiumInfo(),
        ),
        lastResortTimeout: const Duration(milliseconds: 50),
      );
      expect(await client.resolveAudioStream('vid1'), isNull);
    });

    test('未ログインなら最後の手段を試さない', () async {
      final premium = _FakePremiumResolver(_premiumInfo());
      final client = YtmInnerTubeClient(
        dio: Dio()..httpClientAdapter = _Adapter(unplayable: true),
        isWeb: false,
        isIos: true,
        credentialsProvider: () => null,
        highQualityAudioProvider: () => false,
        premiumResolver: premium,
      );
      expect(await client.resolveAudioStream('vid1'), isNull);
      expect(premium.resolveCalls, 0);
    });
  });

  group('resolvePlaybackStream', () {
    Map<String, Object> all(Object answer) => {
      for (final c in ['VISIONOS', 'IOS', 'IOS_PRODUCER']) c: answer,
    };

    YtmInnerTubeClient client(
      _Adapter adapter, {
      PremiumAudioResolver? premium,
      bool highQuality = false,
    }) => YtmInnerTubeClient(
      dio: Dio()..httpClientAdapter = adapter,
      isWeb: false,
      isIos: true,
      credentialsProvider: () => premium == null ? null : _creds,
      highQualityAudioProvider: () => highQuality,
      premiumResolver: premium,
    );

    final kinds = <String, (Map<String, Object>, YtmStreamFailure)>{
      'all 429': (all(429), YtmStreamFailure.rateLimited),
      '429 hidden by LOGIN_REQUIRED': (
        {'VISIONOS': 429, 'IOS': 'LOGIN_REQUIRED'},
        YtmStreamFailure.rateLimited,
      ),
      '503 hidden by UNPLAYABLE': (
        {'VISIONOS': 503, 'IOS': 'UNPLAYABLE'},
        YtmStreamFailure.transient,
      ),
      'all LOGIN_REQUIRED': (all('LOGIN_REQUIRED'), YtmStreamFailure.transient),
      'one LOGIN_REQUIRED': (
        {...all('UNPLAYABLE'), 'IOS': 'LOGIN_REQUIRED'},
        YtmStreamFailure.transient,
      ),
      'unknown status': (all('SOMETHING_NEW'), YtmStreamFailure.transient),
      'OK without formats': (all('OK'), YtmStreamFailure.transient),
      'all UNPLAYABLE': (all('UNPLAYABLE'), YtmStreamFailure.unavailable),
      'all ERROR': (all('ERROR'), YtmStreamFailure.unavailable),
    };
    kinds.forEach((name, expected) {
      test('$name is ${expected.$2.name}', () async {
        final attempt = await client(_Adapter(answers: expected.$1))
            .resolvePlaybackStream('vid1');
        expect(attempt.stream, isNull);
        expect(attempt.failure, expected.$2);
      });
    });

    test('LOGIN_REQUIRED on every route reaches the signed-in route', () async {
      final premium = _FakePremiumResolver(_premiumInfo());
      final adapter = _Adapter(answers: all('LOGIN_REQUIRED'));
      final attempt = await client(
        adapter,
        premium: premium,
      ).resolvePlaybackStream('vid1');
      expect(attempt.stream?.url, contains('tag=premium'));
      expect(premium.lastResortFlags, [true]);

      // The plain API used by downloads keeps its condition.
      expect(
        await client(adapter, premium: premium).resolveAudioStream('vid1'),
        isNull,
      );
      expect(premium.resolveCalls, 1);
    });

    test('high quality still gets the last resort', () async {
      final premium = _FakePremiumResolver(null);
      final attempt = await client(
        _Adapter(unplayable: true),
        premium: premium,
        highQuality: true,
      ).resolvePlaybackStream('vid1');
      expect(premium.lastResortFlags, [false, true]);
      // The signed-in route does not say why it returned nothing.
      expect(attempt.failure, YtmStreamFailure.transient);
    });

    test('a missing video stays unavailable when signed in', () async {
      final attempt = await client(
        _Adapter(answers: all('ERROR')),
        premium: _FakePremiumResolver(null),
      ).resolvePlaybackStream('vid1');
      expect(attempt.failure, YtmStreamFailure.unavailable);
    });

    test('the signed-in route is not used without permission or after a '
        'network error', () async {
      final premium = _FakePremiumResolver(_premiumInfo());
      await client(
        _Adapter(answers: all('LOGIN_REQUIRED')),
        premium: premium,
      ).resolvePlaybackStream('vid1', allowPremium: false);
      await client(
        _Adapter(answers: {'VISIONOS': 503, 'IOS': 'LOGIN_REQUIRED'}),
        premium: premium,
      ).resolvePlaybackStream('vid1');
      expect(premium.resolveCalls, 0);
    });
  });
}
