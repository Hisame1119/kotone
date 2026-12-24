import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/app_message.dart';
import '../../../core/diagnostics/device_log.dart';
import '../../auth/domain/auth_models.dart';
import 'tv_login_crypto.dart';
import 'tv_login_discovery.dart';

final RegExp _pinPattern = RegExp(r'^\d{6}$');
final RegExp _sessionIdPattern = RegExp(r'^[A-Za-z0-9_-]{16,64}$');

/// Result of a phone-to-TV SPAKE2 credential transfer.
class TvLoginTransferResult {
  const TvLoginTransferResult.success() : errorMessage = null;
  const TvLoginTransferResult.failure(this.errorMessage);

  final AppMessage? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// Phone-side client implementing the 2-stage RFC 9382 SPAKE2 mutual
/// authentication handshake. Never transmits credentials unless the TV proves
/// knowledge of the PIN via `confirmB`.
class TvLoginClient {
  TvLoginClient({Dio? dio}) : _dio = dio ?? Dio(), _ownsDio = dio == null;

  final Dio _dio;
  final bool _ownsDio;

  Future<TvLoginTransferResult> sendCredentials({
    required String host,
    required int port,
    required String pin,
    required String rawCookieHeader,
    String? expectedSessionId,
  }) async {
    final addr = tryParseAllowedPrivateIpv4(host, allowLoopback: true);
    if (addr == null || port < 1 || port > 65535) {
      DeviceLog.write('tv-login', 'client_invalid_address');
      return const TvLoginTransferResult.failure(
        AppMessage(AppMessageKind.tvLoginInvalidAddress),
      );
    }

    final trimmedPin = pin.trim();
    if (!_pinPattern.hasMatch(trimmedPin)) {
      return const TvLoginTransferResult.failure(
        AppMessage(AppMessageKind.tvLoginInvalidPin),
      );
    }

    if (YtmAuthCredentials.parseFromCookieHeader(rawCookieHeader) == null) {
      return const TvLoginTransferResult.failure(
        AppMessage(AppMessageKind.tvLoginNotSignedIn),
      );
    }

    final baseUri = Uri(scheme: 'http', host: addr.address, port: port);
    final requestOptions = Options(
      responseType: ResponseType.json,
      sendTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
      validateStatus: (_) => true,
    );

    try {
      // Stage 1: Fetch TV challenge (`sessionId`, `salt`, `tvShare`).
      final challengeResp = await _dio.get<Object?>(
        baseUri.replace(path: '/v1/pair/challenge').toString(),
        options: requestOptions,
      );
      if (challengeResp.statusCode != 200) {
        return _mapHttpFailure(challengeResp.statusCode, 'challenge');
      }
      final challenge = _asJsonMap(challengeResp.data);
      if (challenge == null || challenge['version'] != 1) {
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginVerificationFailed),
        );
      }
      final sessionId = challenge['sessionId'];
      final saltB64 = challenge['salt'];
      final tvShareB64 = challenge['tvShare'];
      if (sessionId is! String ||
          !_sessionIdPattern.hasMatch(sessionId) ||
          saltB64 is! String ||
          tvShareB64 is! String) {
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginVerificationFailed),
        );
      }
      if (expectedSessionId != null &&
          expectedSessionId.isNotEmpty &&
          sessionId != expectedSessionId) {
        DeviceLog.write('tv-login', 'client_session_mismatch');
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginVerificationFailed),
        );
      }

      final salt = TvLoginCrypto.base64UrlDecodeSafe(saltB64, maxLength: 64);
      final pB = TvLoginCrypto.base64UrlDecodeSafe(tvShareB64, maxLength: 128);
      if (salt == null || salt.length != 16 || pB == null || pB.length != 65) {
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginVerificationFailed),
        );
      }

      final w = TvLoginCrypto.derivePasswordScalar(pin: trimmedPin, salt: salt);
      final x = TvLoginCrypto.generateScalar();
      final pA = TvLoginCrypto.computePhoneShare(x: x, w: w);
      final kBytes = TvLoginCrypto.computeSharedSecretAsPhone(
        x: x,
        w: w,
        pBBytes: pB,
      );
      if (kBytes == null) {
        DeviceLog.write('tv-login', 'client_invalid_tv_share');
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginVerificationFailed),
        );
      }

      final derived = TvLoginCrypto.deriveSessionKeys(
        idA: Uint8List.fromList(utf8.encode(tvLoginPhoneIdentity())),
        idB: Uint8List.fromList(utf8.encode(tvLoginTvIdentity(sessionId))),
        pA: pA,
        pB: pB,
        kBytes: kBytes,
        w: w,
        aad: tvLoginAad(sessionId),
        encryptionContextId: sessionId,
      );

      // Stage 2: Exchange public share and `confirmA` ONLY (no cookies yet).
      final exchangeResp = await _dio.post<Object?>(
        baseUri.replace(path: '/v1/pair/exchange').toString(),
        data: <String, Object>{
          'sessionId': sessionId,
          'phoneShare': TvLoginCrypto.base64UrlEncodeNoPad(pA),
          'confirmA': TvLoginCrypto.base64UrlEncodeNoPad(derived.confirmA),
        },
        options: requestOptions,
      );
      if (exchangeResp.statusCode != 200) {
        return _mapHttpFailure(exchangeResp.statusCode, 'exchange');
      }
      final exchange = _asJsonMap(exchangeResp.data);
      final confirmBB64 = exchange?['confirmB'];
      final exchangeToken = exchange?['exchangeToken'];
      if (confirmBB64 is! String ||
          exchangeToken is! String ||
          !_sessionIdPattern.hasMatch(exchangeToken)) {
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginVerificationFailed),
        );
      }
      final receivedConfirmB = TvLoginCrypto.base64UrlDecodeSafe(
        confirmBB64,
        maxLength: 64,
      );
      // Critical MITM defense: abort BEFORE encrypting or sending any cookie if
      // the TV cannot prove it derived the exact same session key.
      if (receivedConfirmB == null ||
          receivedConfirmB.length != 32 ||
          !TvLoginCrypto.constantTimeEquals(
            derived.confirmB,
            receivedConfirmB,
          )) {
        DeviceLog.write('tv-login', 'client_confirm_b_mismatch');
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginVerificationFailed),
        );
      }

      // Stage 3: Encrypt credentials with AES-256-GCM and send to TV.
      final plaintext = Uint8List.fromList(
        utf8.encode(jsonEncode(<String, Object>{'rawCookie': rawCookieHeader})),
      );
      final encrypted = TvLoginCrypto.encryptAes256Gcm(
        key: derived.encryptionKey,
        plaintext: plaintext,
        aad: tvLoginAad(sessionId),
      );
      final completeResp = await _dio.post<Object?>(
        baseUri.replace(path: '/v1/pair/complete').toString(),
        data: <String, Object>{
          'sessionId': sessionId,
          'exchangeToken': exchangeToken,
          'nonce': TvLoginCrypto.base64UrlEncodeNoPad(encrypted.nonce),
          'ciphertext': TvLoginCrypto.base64UrlEncodeNoPad(
            encrypted.ciphertext,
          ),
        },
        options: requestOptions,
      );
      if (completeResp.statusCode != 200) {
        return _mapHttpFailure(completeResp.statusCode, 'complete');
      }

      DeviceLog.write('tv-login', 'client_transfer_success');
      return const TvLoginTransferResult.success();
    } on DioException {
      DeviceLog.write('tv-login', 'client_network_error');
      return const TvLoginTransferResult.failure(
        AppMessage(AppMessageKind.tvLoginNetworkFailed),
      );
    } catch (_) {
      DeviceLog.write('tv-login', 'client_unexpected_error');
      return const TvLoginTransferResult.failure(
        AppMessage(AppMessageKind.tvLoginNetworkFailed),
      );
    }
  }

  TvLoginTransferResult _mapHttpFailure(int? statusCode, String stage) {
    DeviceLog.write(
      'tv-login',
      'client_http_fail stage=$stage status=$statusCode',
    );
    switch (statusCode) {
      case 403:
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginWrongPin),
        );
      case 429:
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginTooManyAttempts),
        );
      case 410:
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginSessionExpired),
        );
      case 400:
      case 422:
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginInvalidCredentials),
        );
      default:
        return const TvLoginTransferResult.failure(
          AppMessage(AppMessageKind.tvLoginNetworkFailed),
        );
    }
  }

  Map<String, Object?>? _asJsonMap(Object? data) {
    if (data is Map) return data.cast<String, Object?>();
    if (data is String) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) return decoded.cast<String, Object?>();
      } catch (_) {}
    }
    return null;
  }

  void dispose() {
    if (_ownsDio) {
      _dio.close();
    }
  }
}
