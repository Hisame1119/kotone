import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/diagnostics/device_log.dart';
import '../../auth/domain/auth_models.dart';
import 'tv_login_crypto.dart';
import 'tv_login_discovery.dart';

/// Maximum HTTP request body accepted by the TV pairing server (64 KiB).
const int kTvLoginMaxHttpBodyBytes = 64 * 1024;

/// Maximum number of failed SPAKE2 confirmation attempts before lockout.
const int kTvLoginMaxFailedAttempts = 5;

/// Default lifetime of a single TV pairing session.
const Duration kTvLoginSessionTtl = Duration(minutes: 5);

/// Maximum time allowed to read a single HTTP request body before timing out.
const Duration kTvLoginRequestReadTimeout = Duration(seconds: 5);

/// Maximum concurrent HTTP requests handled simultaneously by the pairing server.
const int kTvLoginMaxConcurrentRequests = 8;

final RegExp _tvLoginSessionIdPattern = RegExp(r'^[A-Za-z0-9_-]{16,64}$');

/// Outcome reported to the TV UI when a pairing session finishes or closes.
enum TvLoginServerEvent { completed, expired, lockedOut, stopped }

/// Active TV-side pairing server implementing the 2-stage RFC 9382 SPAKE2
/// mutual-authentication handshake:
///   1. `GET /v1/pair/challenge` -> returns sessionId, salt, pB, expiry
///   2. `POST /v1/pair/exchange` -> verifies phone `confirmA`, returns `confirmB`
///      and a one-time `exchangeToken` (still no credentials transmitted)
///   3. `POST /v1/pair/complete` -> decrypts AES-256-GCM cookie payload, validates
///      credentials, invokes [onCredentialsReceived], and tears down immediately.
class TvLoginServer {
  TvLoginServer({
    required this.deviceName,
    required this.onCredentialsReceived,
    this.ttl = kTvLoginSessionTtl,
    this.requestReadTimeout = kTvLoginRequestReadTimeout,
    this.enableDiscovery = true,
    this.discoveryPort = kTvLoginDiscoveryPort,
    this.bindAddress,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final String deviceName;
  final Future<bool> Function(String rawCookieHeader) onCredentialsReceived;
  final Duration ttl;
  final Duration requestReadTimeout;
  final bool enableDiscovery;
  final int discoveryPort;
  final InternetAddress? bindAddress;
  final DateTime Function() _now;

  HttpServer? _server;
  TvLoginDiscoveryResponder? _discovery;
  Timer? _expiryTimer;
  final StreamController<TvLoginServerEvent> _events =
      StreamController<TvLoginServerEvent>.broadcast();

  String? _sessionId;
  String? _pin;
  Uint8List? _salt;
  BigInt? _w;
  BigInt? _y;
  Uint8List? _pB;
  DateTime? _expiresAt;

  // Ephemeral verified state created only after phone passes `confirmA`.
  String? _verifiedExchangeToken;
  Uint8List? _verifiedEncryptionKey;

  int _failedAttempts = 0;
  int _activeRequests = 0;
  bool _completing = false;
  bool _completed = false;
  bool _stopped = false;

  Stream<TvLoginServerEvent> get events => _events.stream;
  String get sessionId => _sessionId ?? '';
  String get pin => _pin ?? '';
  int get port => _server?.port ?? 0;
  DateTime get expiresAt => _expiresAt ?? _now();
  int get failedAttempts => _failedAttempts;
  bool get isRunning => _server != null && !_stopped;

  Future<void> start() async {
    if (_server != null) return;
    _stopped = false;
    _completed = false;
    _failedAttempts = 0;
    _verifiedExchangeToken = null;
    _verifiedEncryptionKey = null;

    final sessionId = TvLoginCrypto.generateToken(16);
    final pin = TvLoginCrypto.generatePin();
    final salt = TvLoginCrypto.randomBytes(16);
    final w = TvLoginCrypto.derivePasswordScalar(pin: pin, salt: salt);
    final y = TvLoginCrypto.generateScalar();
    final pB = TvLoginCrypto.computeTvShare(y: y, w: w);

    _sessionId = sessionId;
    _pin = pin;
    _salt = salt;
    _w = w;
    _y = y;
    _pB = pB;
    _expiresAt = _now().add(ttl);

    final server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      0,
    );
    _server = server;

    unawaited(_serveLoop(server));

    _expiryTimer = Timer(ttl, () {
      if (!_stopped && !_completed) {
        DeviceLog.write('tv-login', 'session_expired');
        _emitEvent(TvLoginServerEvent.expired);
        unawaited(stop());
      }
    });

    if (enableDiscovery) {
      final responder = TvLoginDiscoveryResponder(
        httpPort: server.port,
        deviceName: deviceName,
        sessionId: sessionId,
        port: discoveryPort,
      );
      await responder.start();
      _discovery = responder;
    }

    DeviceLog.write('tv-login', 'server_started');
  }

  Future<void> _serveLoop(HttpServer server) async {
    try {
      await for (final request in server) {
        if (_stopped) {
          unawaited(
            _writeJson(request.response, HttpStatus.gone, const {
              'error': 'session_closed',
            }),
          );
          continue;
        }
        if (_activeRequests >= kTvLoginMaxConcurrentRequests) {
          unawaited(
            _writeJson(request.response, HttpStatus.serviceUnavailable, const {
              'error': 'server_busy',
            }),
          );
          continue;
        }
        _activeRequests++;
        unawaited(
          _handleRequest(request).whenComplete(() {
            _activeRequests--;
          }),
        );
      }
    } catch (_) {
      // Server closed while waiting for connections.
    }
  }

  Future<bool> _rejectIfUnavailable(HttpResponse response) async {
    if (_completed ||
        _stopped ||
        _sessionId == null ||
        _w == null ||
        _y == null ||
        _pB == null) {
      await _writeJson(response, HttpStatus.gone, const {
        'error': 'session_closed',
      });
      return true;
    }

    if (_now().isAfter(expiresAt)) {
      DeviceLog.write('tv-login', 'reject_expired');
      await _writeJson(response, HttpStatus.gone, const {
        'error': 'session_expired',
      });
      _emitEvent(TvLoginServerEvent.expired);
      unawaited(stop());
      return true;
    }

    if (_failedAttempts >= kTvLoginMaxFailedAttempts) {
      await _writeJson(response, HttpStatus.tooManyRequests, const {
        'error': 'too_many_attempts',
      });
      return true;
    }
    return false;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    final remoteAddr = request.connectionInfo?.remoteAddress;
    if (remoteAddr == null ||
        !isAllowedPrivateIpv4(remoteAddr, allowLoopback: true)) {
      DeviceLog.write('tv-login', 'reject_remote_ip');
      await _writeJson(response, HttpStatus.forbidden, const {
        'error': 'forbidden_network',
      });
      return;
    }

    if (await _rejectIfUnavailable(response)) return;

    final path = request.uri.path;
    if (request.method == 'GET' && path == '/v1/pair/challenge') {
      await _handleChallenge(response);
      return;
    }
    if (request.method == 'POST' && path == '/v1/pair/exchange') {
      await _handleExchange(request, response);
      return;
    }
    if (request.method == 'POST' && path == '/v1/pair/complete') {
      await _handleComplete(request, response);
      return;
    }

    await _writeJson(response, HttpStatus.notFound, const {
      'error': 'not_found',
    });
  }

  Future<void> _handleChallenge(HttpResponse response) async {
    final sessionId = _sessionId;
    final salt = _salt;
    final pB = _pB;
    if (sessionId == null || salt == null || pB == null || _stopped) {
      await _writeJson(response, HttpStatus.gone, const {
        'error': 'session_closed',
      });
      return;
    }
    await _writeJson(response, HttpStatus.ok, <String, Object>{
      'version': 1,
      'sessionId': sessionId,
      'salt': TvLoginCrypto.base64UrlEncodeNoPad(salt),
      'tvShare': TvLoginCrypto.base64UrlEncodeNoPad(pB),
      'deviceName': deviceName,
      'expiresAtEpochSec': expiresAt.millisecondsSinceEpoch ~/ 1000,
    });
  }

  Future<void> _handleExchange(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final body = await _readBoundedJsonObject(request, response);
    if (body == null) return;

    // Re-check lockout, expiry, and closed state synchronously after async body
    // read so concurrent pipelined requests can never exceed 5 attempts or
    // dereference secrets wiped by stop().
    if (await _rejectIfUnavailable(response)) return;
    final sessionId = _sessionId;
    final y = _y;
    final w = _w;
    final pB = _pB;
    if (sessionId == null || y == null || w == null || pB == null) {
      await _writeJson(response, HttpStatus.gone, const {
        'error': 'session_closed',
      });
      return;
    }

    final reqSessionId = body['sessionId'];
    final phoneShareB64 = body['phoneShare'];
    final confirmAB64 = body['confirmA'];
    if (reqSessionId is! String ||
        !_tvLoginSessionIdPattern.hasMatch(reqSessionId) ||
        reqSessionId != sessionId ||
        phoneShareB64 is! String ||
        confirmAB64 is! String) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_payload',
      });
      return;
    }

    final pABytes = TvLoginCrypto.base64UrlDecodeSafe(
      phoneShareB64,
      maxLength: 128,
    );
    final receivedConfirmA = TvLoginCrypto.base64UrlDecodeSafe(
      confirmAB64,
      maxLength: 64,
    );
    if (pABytes == null ||
        pABytes.length != 65 ||
        receivedConfirmA == null ||
        receivedConfirmA.length != 32) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_payload',
      });
      return;
    }

    final kBytes = TvLoginCrypto.computeSharedSecretAsTv(
      y: y,
      w: w,
      pABytes: pABytes,
    );
    if (kBytes == null) {
      await _recordFailure(response, 'invalid_share');
      return;
    }

    final derived = TvLoginCrypto.deriveSessionKeys(
      idA: Uint8List.fromList(utf8.encode(tvLoginPhoneIdentity())),
      idB: Uint8List.fromList(utf8.encode(tvLoginTvIdentity(sessionId))),
      pA: pABytes,
      pB: pB,
      kBytes: kBytes,
      w: w,
      aad: tvLoginAad(sessionId),
      encryptionContextId: sessionId,
    );

    if (!TvLoginCrypto.constantTimeEquals(derived.confirmA, receivedConfirmA)) {
      await _recordFailure(response, 'confirm_a_mismatch');
      return;
    }

    final exchangeToken = TvLoginCrypto.generateToken(16);
    _verifiedExchangeToken = exchangeToken;
    _verifiedEncryptionKey = derived.encryptionKey;

    DeviceLog.write('tv-login', 'exchange_verified');
    await _writeJson(response, HttpStatus.ok, <String, Object>{
      'confirmB': TvLoginCrypto.base64UrlEncodeNoPad(derived.confirmB),
      'exchangeToken': exchangeToken,
    });
  }

  Future<void> _handleComplete(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final body = await _readBoundedJsonObject(request, response);
    if (body == null) return;

    // Re-check session state synchronously after async body read.
    if (await _rejectIfUnavailable(response)) return;
    if (_completing) {
      await _writeJson(response, HttpStatus.gone, const {
        'error': 'session_closed',
      });
      return;
    }
    final sessionId = _sessionId;
    if (sessionId == null) {
      await _writeJson(response, HttpStatus.gone, const {
        'error': 'session_closed',
      });
      return;
    }

    final reqSessionId = body['sessionId'];
    final exchangeToken = body['exchangeToken'];
    final nonceB64 = body['nonce'];
    final ciphertextB64 = body['ciphertext'];
    if (reqSessionId is! String ||
        reqSessionId != sessionId ||
        exchangeToken is! String ||
        !_tvLoginSessionIdPattern.hasMatch(exchangeToken) ||
        nonceB64 is! String ||
        ciphertextB64 is! String) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_payload',
      });
      return;
    }

    final expectedToken = _verifiedExchangeToken;
    final key = _verifiedEncryptionKey;
    if (expectedToken == null ||
        key == null ||
        !TvLoginCrypto.constantTimeEquals(
          utf8.encode(expectedToken),
          utf8.encode(exchangeToken),
        )) {
      await _recordFailure(response, 'invalid_exchange_token');
      return;
    }

    final nonce = TvLoginCrypto.base64UrlDecodeSafe(nonceB64, maxLength: 32);
    final ciphertext = TvLoginCrypto.base64UrlDecodeSafe(
      ciphertextB64,
      maxLength: kTvLoginMaxHttpBodyBytes,
    );
    if (nonce == null || nonce.length != 12 || ciphertext == null) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_payload',
      });
      return;
    }

    final plaintext = TvLoginCrypto.decryptAes256Gcm(
      key: key,
      nonce: nonce,
      ciphertext: ciphertext,
      aad: tvLoginAad(sessionId),
    );
    if (plaintext == null) {
      await _recordFailure(response, 'decrypt_failed');
      return;
    }

    Object? parsedPayload;
    try {
      parsedPayload = jsonDecode(utf8.decode(plaintext));
    } catch (_) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_credentials',
      });
      return;
    }
    if (parsedPayload is! Map) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_credentials',
      });
      return;
    }
    final rawCookie = parsedPayload['rawCookie'];
    if (rawCookie is! String || rawCookie.trim().isEmpty) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_credentials',
      });
      return;
    }
    final parsedCreds = YtmAuthCredentials.parseFromCookieHeader(rawCookie);
    if (parsedCreds == null) {
      DeviceLog.write('tv-login', 'reject_invalid_credentials');
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_credentials',
      });
      return;
    }

    // Consume the one-time token and mark completing before async handoff.
    _completing = true;
    _verifiedExchangeToken = null;
    _verifiedEncryptionKey = null;

    bool accepted;
    try {
      accepted = await onCredentialsReceived(rawCookie);
    } catch (_) {
      accepted = false;
    }
    if (!accepted) {
      _completing = false;
      DeviceLog.write('tv-login', 'credentials_save_failed');
      await _writeJson(response, HttpStatus.unprocessableEntity, const {
        'error': 'credentials_rejected',
      });
      return;
    }

    _completed = true;
    DeviceLog.write('tv-login', 'pairing_completed');
    await _writeJson(response, HttpStatus.ok, const {'ok': true});
    _emitEvent(TvLoginServerEvent.completed);
    unawaited(stop());
  }

  Future<void> _recordFailure(HttpResponse response, String reason) async {
    _failedAttempts++;
    // Clear any verified exchange state on any failure.
    _verifiedExchangeToken = null;
    _verifiedEncryptionKey = null;
    DeviceLog.write('tv-login', 'fail $reason attempts=$_failedAttempts');
    if (_failedAttempts >= kTvLoginMaxFailedAttempts) {
      await _writeJson(response, HttpStatus.tooManyRequests, const {
        'error': 'too_many_attempts',
      });
      _emitEvent(TvLoginServerEvent.lockedOut);
      unawaited(stop());
      return;
    }
    await _writeJson(response, HttpStatus.forbidden, const {
      'error': 'verification_failed',
    });
  }

  Future<Map<String, Object?>?> _readBoundedJsonObject(
    HttpRequest request,
    HttpResponse response,
  ) async {
    if (request.contentLength > kTvLoginMaxHttpBodyBytes) {
      await _writeJson(response, HttpStatus.requestEntityTooLarge, const {
        'error': 'payload_too_large',
      });
      return null;
    }
    final builder = BytesBuilder(copy: false);
    try {
      final deadline = _now().add(requestReadTimeout);
      await for (final chunk in request.timeout(requestReadTimeout)) {
        if (_now().isAfter(deadline)) {
          throw TimeoutException('request_body_timeout');
        }
        if (builder.length + chunk.length > kTvLoginMaxHttpBodyBytes) {
          await _writeJson(response, HttpStatus.requestEntityTooLarge, const {
            'error': 'payload_too_large',
          });
          return null;
        }
        builder.add(chunk);
      }
    } on TimeoutException {
      DeviceLog.write('tv-login', 'reject_read_timeout');
      await _writeJson(response, HttpStatus.requestTimeout, const {
        'error': 'request_timeout',
      });
      return null;
    } catch (_) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'read_failed',
      });
      return null;
    }

    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(builder.takeBytes()));
    } catch (_) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_json',
      });
      return null;
    }
    if (decoded is! Map) {
      await _writeJson(response, HttpStatus.badRequest, const {
        'error': 'invalid_json',
      });
      return null;
    }
    return decoded.cast<String, Object?>();
  }

  Future<void> _writeJson(
    HttpResponse response,
    int statusCode,
    Map<String, Object?> body,
  ) async {
    try {
      response.statusCode = statusCode;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(body));
      await response.close();
    } catch (_) {}
  }

  void _emitEvent(TvLoginServerEvent event) {
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _expiryTimer?.cancel();
    _expiryTimer = null;

    // Wipe sensitive session secrets from memory.
    _pin = null;
    _w = null;
    _y = null;
    _salt?.fillRange(0, _salt!.length, 0);
    _salt = null;
    _pB = null;
    _verifiedExchangeToken = null;
    _verifiedEncryptionKey?.fillRange(0, _verifiedEncryptionKey!.length, 0);
    _verifiedEncryptionKey = null;

    await _discovery?.stop();
    _discovery = null;
    await _server?.close(force: true);
    _server = null;
    if (!_completed) {
      _emitEvent(TvLoginServerEvent.stopped);
    }
    await _events.close();
    DeviceLog.write('tv-login', 'server_stopped');
  }
}
