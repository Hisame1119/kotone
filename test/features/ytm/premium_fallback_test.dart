import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/premium_stream_resolver.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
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
  _Adapter({this.unplayable = false});

  /// true なら匿名の全経路が UNPLAYABLE を返す（Premium 限定曲の再現）。
  final bool unplayable;
  final List<String> clients = [];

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
    final body = options.data as Map;
    final clientName =
        ((body['context'] as Map)['client'] as Map)['clientName'] as String;
    clients.add(clientName);
    if (unplayable) {
      return ResponseBody.fromString(
        jsonEncode({
          'playabilityStatus': {'status': 'UNPLAYABLE'},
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
}
