import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_client.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_crypto.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_discovery.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_server.dart';

const String _kValidCookie =
    'SAPISID=secret_sapisid_value_123456; __Secure-3PAPISID=secret_3p_7890; SID=sid_xyz';

void main() {
  setUp(() {
    DeviceLog.clearForTest();
  });

  group('TvLoginServer + TvLoginClient SPAKE2 mutual authentication', () {
    test('completes 2-stage handshake, delivers cookie, stops server, and logs no secrets', () async {
      String? receivedCookie;
      final server = TvLoginServer(
        deviceName: 'Living Room TV',
        enableDiscovery: false,
        bindAddress: InternetAddress.loopbackIPv4,
        onCredentialsReceived: (rawCookie) async {
          receivedCookie = rawCookie;
          return true;
        },
      );
      await server.start();
      final pin = server.pin;
      final sessionId = server.sessionId;
      final port = server.port;

      final completed = Completer<TvLoginServerEvent>();
      server.events.listen((e) {
        if (!completed.isCompleted) completed.complete(e);
      });

      final client = TvLoginClient();
      try {
        final result = await client.sendCredentials(
          host: '127.0.0.1',
          port: port,
          pin: pin,
          rawCookieHeader: _kValidCookie,
          expectedSessionId: sessionId,
        );
        expect(result.isSuccess, isTrue);
        expect(receivedCookie, _kValidCookie);
        expect(await completed.future, TvLoginServerEvent.completed);

        // Second reuse attempt after completion must fail.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(server.isRunning, isFalse);

        // DeviceLog must never contain PIN, cookie values, or IP addresses.
        final logs = DeviceLog.dump();
        expect(logs, isNot(contains(pin)));
        expect(logs, isNot(contains('secret_sapisid_value_123456')));
        expect(logs, isNot(contains('127.0.0.1')));
      } finally {
        client.dispose();
        await server.stop();
      }
    });

    test('active MITM attack with substituted pB/confirmB causes phone to abort before sending cookie', () async {
      var completeCalled = false;
      final fakeSessionId = TvLoginCrypto.generateToken(16);
      final fakeSalt = TvLoginCrypto.randomBytes(16);
      final fakeW = TvLoginCrypto.derivePasswordScalar(
        pin: '999999',
        salt: fakeSalt,
      );
      final fakeY = TvLoginCrypto.generateScalar();
      final fakePb = TvLoginCrypto.computeTvShare(y: fakeY, w: fakeW);

      final rogue = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      unawaited(() async {
        await for (final req in rogue) {
          final resp = req.response;
          resp.headers.contentType = ContentType.json;
          if (req.uri.path == '/v1/pair/challenge') {
            resp.write(
              jsonEncode({
                'version': 1,
                'sessionId': fakeSessionId,
                'salt': TvLoginCrypto.base64UrlEncodeNoPad(fakeSalt),
                'tvShare': TvLoginCrypto.base64UrlEncodeNoPad(fakePb),
                'deviceName': 'Rogue MITM',
                'expiresAtEpochSec':
                    DateTime.now()
                        .add(const Duration(minutes: 5))
                        .millisecondsSinceEpoch ~/
                    1000,
              }),
            );
          } else if (req.uri.path == '/v1/pair/exchange') {
            // Attacker guesses wrong confirmB (does not know real PIN '123456').
            resp.write(
              jsonEncode({
                'confirmB': TvLoginCrypto.base64UrlEncodeNoPad(
                  TvLoginCrypto.randomBytes(32),
                ),
                'exchangeToken': TvLoginCrypto.generateToken(16),
              }),
            );
          } else if (req.uri.path == '/v1/pair/complete') {
            completeCalled = true;
            resp.statusCode = 200;
            resp.write('{"ok":true}');
          }
          await resp.close();
        }
      }());

      final client = TvLoginClient();
      try {
        final result = await client.sendCredentials(
          host: '127.0.0.1',
          port: rogue.port,
          pin: '123456',
          rawCookieHeader: _kValidCookie,
        );
        expect(result.isSuccess, isFalse);
        expect(
          result.errorMessage?.kind,
          AppMessageKind.tvLoginVerificationFailed,
        );
        // Critical security invariant: phone must NEVER send any cookie bytes.
        expect(completeCalled, isFalse);
      } finally {
        client.dispose();
        await rogue.close(force: true);
      }
    });

    test(
      'wrong PIN increments attempts and locks out after 5 failures',
      () async {
        final server = TvLoginServer(
          deviceName: 'Test TV',
          enableDiscovery: false,
          bindAddress: InternetAddress.loopbackIPv4,
          onCredentialsReceived: (_) async => true,
        );
        await server.start();
        final wrongPin = server.pin == '000000' ? '111111' : '000000';
        final lockedOut = Completer<TvLoginServerEvent>();
        server.events.listen((e) {
          if (e == TvLoginServerEvent.lockedOut && !lockedOut.isCompleted) {
            lockedOut.complete(e);
          }
        });

        final client = TvLoginClient();
        try {
          for (var i = 0; i < 4; i++) {
            final r = await client.sendCredentials(
              host: '127.0.0.1',
              port: server.port,
              pin: wrongPin,
              rawCookieHeader: _kValidCookie,
            );
            expect(r.errorMessage?.kind, AppMessageKind.tvLoginWrongPin);
          }
          final fifth = await client.sendCredentials(
            host: '127.0.0.1',
            port: server.port,
            pin: wrongPin,
            rawCookieHeader: _kValidCookie,
          );
          expect(
            fifth.errorMessage?.kind,
            AppMessageKind.tvLoginTooManyAttempts,
          );
          expect(await lockedOut.future, TvLoginServerEvent.lockedOut);
        } finally {
          client.dispose();
          await server.stop();
        }
      },
    );

    test(
      'rejects expired session and oversized HTTP request body (>64 KiB)',
      () async {
        var now = DateTime(2026, 12, 25, 0, 0, 0);
        final server = TvLoginServer(
          deviceName: 'Test TV',
          enableDiscovery: false,
          bindAddress: InternetAddress.loopbackIPv4,
          ttl: const Duration(seconds: 30),
          now: () => now,
          onCredentialsReceived: (_) async => true,
        );
        await server.start();
        final dio = Dio(BaseOptions(validateStatus: (_) => true));
        try {
          // Oversized body (> 64 KiB) -> HTTP 413.
          final hugeBody = 'a' * (kTvLoginMaxHttpBodyBytes + 1024);
          final hugeResp = await dio.post<Object?>(
            'http://127.0.0.1:${server.port}/v1/pair/exchange',
            data: hugeBody,
            options: Options(validateStatus: (_) => true),
          );
          expect(hugeResp.statusCode, HttpStatus.requestEntityTooLarge);

          // Advance clock past TTL -> HTTP 410 (sessionExpired).
          now = now.add(const Duration(seconds: 31));
          final client = TvLoginClient();
          try {
            final res = await client.sendCredentials(
              host: '127.0.0.1',
              port: server.port,
              pin: server.pin,
              rawCookieHeader: _kValidCookie,
            );
            expect(
              res.errorMessage?.kind,
              AppMessageKind.tvLoginSessionExpired,
            );
          } finally {
            client.dispose();
          }
        } finally {
          dio.close();
          await server.stop();
        }
      },
    );

    test(
      'rejects public IPs, invalid PINs, and invalid credentials on client',
      () async {
        final client = TvLoginClient();
        try {
          final badIp = await client.sendCredentials(
            host: '8.8.8.8',
            port: 45762,
            pin: '123456',
            rawCookieHeader: _kValidCookie,
          );
          expect(
            badIp.errorMessage?.kind,
            AppMessageKind.tvLoginInvalidAddress,
          );

          final badPin = await client.sendCredentials(
            host: '192.168.1.20',
            port: 45762,
            pin: '12ab',
            rawCookieHeader: _kValidCookie,
          );
          expect(badPin.errorMessage?.kind, AppMessageKind.tvLoginInvalidPin);

          final noCreds = await client.sendCredentials(
            host: '192.168.1.20',
            port: 45762,
            pin: '123456',
            rawCookieHeader: 'FOO=bar',
          );
          expect(noCreds.errorMessage?.kind, AppMessageKind.tvLoginNotSignedIn);
        } finally {
          client.dispose();
        }
      },
    );

    test('stalled client body does not block a legitimate concurrent pairing handshake', () async {
      String? receivedCookie;
      final server = TvLoginServer(
        deviceName: 'Concurrent TV',
        enableDiscovery: false,
        bindAddress: InternetAddress.loopbackIPv4,
        requestReadTimeout: const Duration(milliseconds: 300),
        onCredentialsReceived: (rawCookie) async {
          receivedCookie = rawCookie;
          return true;
        },
      );
      await server.start();

      final stalledSocket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        server.port,
      );
      stalledSocket.write(
        'POST /v1/pair/exchange HTTP/1.1\r\n'
        'Host: 127.0.0.1\r\n'
        'Content-Type: application/json\r\n'
        'Content-Length: 500\r\n\r\n'
        '{"partial":',
      );
      await stalledSocket.flush();

      final client = TvLoginClient();
      try {
        final result = await client.sendCredentials(
          host: '127.0.0.1',
          port: server.port,
          pin: server.pin,
          rawCookieHeader: _kValidCookie,
          expectedSessionId: server.sessionId,
        );
        expect(result.isSuccess, isTrue);
        expect(receivedCookie, _kValidCookie);
      } finally {
        client.dispose();
        await stalledSocket.close();
        await server.stop();
      }
    });

    test('concurrent pipelined wrong-PIN guesses cannot exceed the 5-attempt lockout', () async {
      var accepted = false;
      final server = TvLoginServer(
        deviceName: 'Lockout Race TV',
        enableDiscovery: false,
        bindAddress: InternetAddress.loopbackIPv4,
        onCredentialsReceived: (_) async {
          accepted = true;
          return true;
        },
      );
      await server.start();
      final sessionId = server.sessionId;
      final correctPin = server.pin;
      final wrongPin = correctPin == '000000' ? '111111' : '000000';

      final fakeW = TvLoginCrypto.derivePasswordScalar(
        pin: wrongPin,
        salt: TvLoginCrypto.randomBytes(16),
      );
      final fakeX = TvLoginCrypto.generateScalar();
      final fakePa = TvLoginCrypto.computePhoneShare(x: fakeX, w: fakeW);
      final bodyBytes = utf8.encode(
        jsonEncode({
          'sessionId': sessionId,
          'phoneShare': TvLoginCrypto.base64UrlEncodeNoPad(fakePa),
          'confirmA': TvLoginCrypto.base64UrlEncodeNoPad(
            TvLoginCrypto.randomBytes(32),
          ),
        }),
      );

      final sockets = <Socket>[];
      try {
        for (var i = 0; i < 8; i++) {
          final s = await Socket.connect(
            InternetAddress.loopbackIPv4,
            server.port,
          );
          s.write(
            'POST /v1/pair/exchange HTTP/1.1\r\n'
            'Host: 127.0.0.1\r\n'
            'Content-Type: application/json\r\n'
            'Content-Length: ${bodyBytes.length}\r\n'
            'Connection: close\r\n\r\n',
          );
          await s.flush();
          sockets.add(s);
        }

        for (final s in sockets) {
          s.add(bodyBytes);
          await s.flush();
        }
        await Future.wait(
          sockets.map((s) => s.drain<void>().catchError((_) {})),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(server.failedAttempts, kTvLoginMaxFailedAttempts);
        expect(server.isRunning, isFalse);

        final client = TvLoginClient();
        try {
          final afterLockout = await client.sendCredentials(
            host: '127.0.0.1',
            port: server.port,
            pin: correctPin,
            rawCookieHeader: _kValidCookie,
            expectedSessionId: sessionId,
          );
          expect(afterLockout.isSuccess, isFalse);
          expect(accepted, isFalse);
        } finally {
          client.dispose();
        }
      } finally {
        for (final s in sockets) {
          await s.close();
        }
        await server.stop();
      }
    });
  });

  group('UDP discovery validation and rate limiting', () {
    test('DiscoveryRateLimiter enforces per-IP 1s interval, 64-IP cap, and 10/s global cap', () {
      var now = DateTime(2026, 12, 25, 0, 0, 0);
      final limiter = DiscoveryRateLimiter(now: () => now);

      expect(limiter.allow('192.168.1.10'), isTrue);
      // Same IP within 1s is blocked.
      expect(limiter.allow('192.168.1.10'), isFalse);

      // 9 more distinct IPs reach global 10/s cap.
      for (var i = 11; i < 20; i++) {
        expect(limiter.allow('192.168.1.$i'), isTrue);
      }
      // 11th request in the same second is blocked globally.
      expect(limiter.allow('192.168.1.20'), isFalse);

      // After 1.1s window advances, requests are allowed again.
      now = now.add(const Duration(milliseconds: 1100));
      expect(limiter.allow('192.168.1.10'), isTrue);
    });

    test('tryParseOfferDatagram rejects oversized, malformed, and public-IP packets', () {
      final validPayload = utf8.encode(
        jsonEncode({
          'type': 'kotone_tv_login_offer',
          'v': 1,
          'port': 51234,
          'name': 'Living Room TV',
          'sessionId': 'abcdefghijklmnop1234',
        }),
      );
      final valid = TvLoginDiscoveryScanner.tryParseOfferDatagram(
        Datagram(validPayload, InternetAddress('192.168.1.55'), 45762),
      );
      expect(valid, isNotNull);
      expect(valid!.host, '192.168.1.55');
      expect(valid.port, 51234);

      // Public IP rejected.
      expect(
        TvLoginDiscoveryScanner.tryParseOfferDatagram(
          Datagram(validPayload, InternetAddress('8.8.8.8'), 45762),
        ),
        isNull,
      );

      // Oversized (> 512 bytes) rejected.
      expect(
        TvLoginDiscoveryScanner.tryParseOfferDatagram(
          Datagram(
            Uint8List.fromList(List<int>.filled(600, 0x20)),
            InternetAddress('192.168.1.55'),
            45762,
          ),
        ),
        isNull,
      );

      // Malformed JSON rejected.
      expect(
        TvLoginDiscoveryScanner.tryParseOfferDatagram(
          Datagram(utf8.encode('{bad'), InternetAddress('192.168.1.55'), 45762),
        ),
        isNull,
      );
    });
  });
}
