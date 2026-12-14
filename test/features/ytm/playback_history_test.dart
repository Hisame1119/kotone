import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter({
    this.statsStatus = 204,
    this.trackingUrl =
        'https://s.youtube.com/api/stats/playback?ns=yt&docid=vid1',
  });

  final String? trackingUrl;
  final int statsStatus;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.method == 'GET') {
      return ResponseBody.fromString(
        '',
        statsStatus,
        headers: statsStatus == 302
            ? {
                'location': ['https://evil.example.com/collect'],
              }
            : const {},
      );
    }
    return ResponseBody.fromString(
      jsonEncode({
        'playabilityStatus': {'status': 'OK'},
        if (trackingUrl != null)
          'playbackTracking': {
            'videostatsPlaybackUrl': {'baseUrl': trackingUrl},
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
  savedAt: DateTime.utc(2026, 12, 15),
);

YtmInnerTubeClient _client(
  _Adapter adapter, {
  YtmAuthCredentials? creds,
  bool isWeb = false,
}) => YtmInnerTubeClient(
  dio: Dio()..httpClientAdapter = adapter,
  isWeb: isWeb,
  credentialsProvider: () => creds,
);

void main() {
  test('認証済み player の再生記録 URL へ ver/c/cpn を付けて Cookie 付きで送る', () async {
    final adapter = _Adapter();
    final ok = await _client(
      adapter,
      creds: _creds,
    ).recordPlaybackHistory('vid1');
    expect(ok, isTrue);
    expect(adapter.requests, hasLength(2));

    final player = adapter.requests[0];
    expect(player.uri.path, endsWith('/player'));
    expect((player.data as Map)['videoId'], 'vid1');
    expect(player.headers['Authorization'], startsWith('SAPISIDHASH '));

    final stats = adapter.requests[1];
    expect(stats.method, 'GET');
    expect(stats.uri.host, 's.youtube.com');
    expect(stats.uri.queryParameters['docid'], 'vid1');
    expect(stats.uri.queryParameters['ver'], '2');
    expect(stats.uri.queryParameters['c'], 'WEB_REMIX');
    expect(stats.uri.queryParameters['cpn'], matches(r'^[A-Za-z0-9_-]{16}$'));
    expect(stats.headers['Cookie'], contains('SAPISID=test_sapisid'));
  });

  test('未ログインなら何も送らない', () async {
    final adapter = _Adapter();
    expect(await _client(adapter).recordPlaybackHistory('vid1'), isFalse);
    expect(adapter.requests, isEmpty);
  });

  test('Web 版では送らない', () async {
    final adapter = _Adapter();
    expect(
      await _client(
        adapter,
        creds: _creds,
        isWeb: true,
      ).recordPlaybackHistory('vid1'),
      isFalse,
    );
    expect(adapter.requests, isEmpty);
  });

  test('記録 URL が無い応答では GET しない', () async {
    final adapter = _Adapter(trackingUrl: null);
    expect(
      await _client(adapter, creds: _creds).recordPlaybackHistory('vid1'),
      isFalse,
    );
    expect(adapter.requests, hasLength(1));
  });

  test('YouTube 以外のホストや http には Cookie を送らない', () async {
    for (final url in [
      'https://evil.example.com/api/stats/playback?x=1',
      'https://youtube.com.evil.example/api',
      'http://s.youtube.com/api/stats/playback',
      'https://s.youtube.com:8443/api/stats/playback',
      'https://user:pass@s.youtube.com/api/stats/playback',
    ]) {
      final adapter = _Adapter(trackingUrl: url);
      expect(
        await _client(adapter, creds: _creds).recordPlaybackHistory('vid1'),
        isFalse,
        reason: url,
      );
      expect(adapter.requests, hasLength(1), reason: url);
    }
  });

  test('記録先のリダイレクトは追わず失敗扱いにする', () async {
    final adapter = _Adapter(statsStatus: 302);
    expect(
      await _client(adapter, creds: _creds).recordPlaybackHistory('vid1'),
      isFalse,
    );
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests[1].followRedirects, isFalse);
  });

  test('buildPlaybackStatsUri は ? の有無に応じて連結する', () {
    expect(
      YtmInnerTubeClient.buildPlaybackStatsUri(
        'https://s.youtube.com/api/stats/playback',
        cpn: 'abc',
      ).toString(),
      'https://s.youtube.com/api/stats/playback?ver=2&c=WEB_REMIX&cpn=abc',
    );
  });
}
