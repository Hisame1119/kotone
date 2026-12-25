import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/diagnostics/device_log.dart';
import '../domain/ios_discord_relay_models.dart';
import 'ios_discord_crypto.dart';

enum IosRelayOutcome {
  ok,
  revoked,
  rateLimited,
  rejected,
  notFound,
  networkError,
}

class IosPairChallengeResult {
  const IosPairChallengeResult({
    required this.outcome,
    this.salt,
    this.bPubPad,
  });

  final IosRelayOutcome outcome;
  final Uint8List? salt;
  final Uint8List? bPubPad;
}

class IosPairExchangeResult {
  const IosPairExchangeResult({
    required this.outcome,
    this.m2,
    this.wrapNonce,
    this.wrapCt,
  });

  final IosRelayOutcome outcome;
  final Uint8List? m2;
  final Uint8List? wrapNonce;
  final Uint8List? wrapCt;
}

class IosPublishResult {
  const IosPublishResult({required this.outcome, this.pcConnected = false});

  final IosRelayOutcome outcome;
  final bool pcConnected;
}

/// HTTPS client for talking to the Kotone Discord Presence Relay (`relay/`).
abstract class IosDiscordRelayClient {
  Future<IosPairChallengeResult> fetchChallenge({
    required String baseUrl,
    required String sessionCode,
  });

  Future<IosPairExchangeResult> exchangePairing({
    required String baseUrl,
    required String sessionCode,
    required Uint8List aPad,
    required Uint8List m1,
  });

  Future<IosPublishResult> publishPresence({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
    required int seq,
    required Uint8List nonce,
    required Uint8List ct,
  });

  Future<IosRelayOutcome> clearPresence({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  });

  Future<IosRelayOutcome> revokePairing({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  });
}

class DioIosDiscordRelayClient implements IosDiscordRelayClient {
  DioIosDiscordRelayClient({required this.dio});

  final Dio dio;

  static const Duration _timeout = Duration(seconds: 8);
  static const Duration _exchangeTimeout = Duration(seconds: 18);

  Options _options({String? bearerToken, Duration timeout = _timeout}) =>
      Options(
        contentType: 'application/json',
        responseType: ResponseType.plain,
        connectTimeout: timeout,
        sendTimeout: timeout,
        receiveTimeout: timeout,
        validateStatus: (_) => true,
        headers: bearerToken == null
            ? null
            : <String, Object>{'Authorization': 'Bearer $bearerToken'},
      );

  Map<String, dynamic>? _decodeMap(Object? data) {
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.isNotEmpty) {
      try {
        final parsed = jsonDecode(data);
        if (parsed is Map) return Map<String, dynamic>.from(parsed);
      } catch (_) {}
    }
    return null;
  }

  @override
  Future<IosPairChallengeResult> fetchChallenge({
    required String baseUrl,
    required String sessionCode,
  }) async {
    final normalized = IosDiscordRelayConfig.normalizedRelayUrl(baseUrl);
    try {
      final res = await dio.get<Object?>(
        '$normalized/v1/pair/$sessionCode',
        options: _options(),
      );
      final code = res.statusCode ?? 0;
      if (code == 200) {
        final body = _decodeMap(res.data);
        final saltRaw = body?['salt'];
        final bRaw = body?['B'];
        if (saltRaw is String && bRaw is String) {
          final salt = IosDiscordCrypto.base64UrlNoPadDecode(saltRaw);
          final bPub = IosDiscordCrypto.base64UrlNoPadDecode(bRaw);
          if (salt != null && bPub != null) {
            return IosPairChallengeResult(
              outcome: IosRelayOutcome.ok,
              salt: salt,
              bPubPad: bPub,
            );
          }
        }
        return const IosPairChallengeResult(outcome: IosRelayOutcome.rejected);
      }
      DeviceLog.write('discord_relay', 'challenge status=$code');
      if (code == 429) {
        return const IosPairChallengeResult(
          outcome: IosRelayOutcome.rateLimited,
        );
      }
      if (code == 404) {
        return const IosPairChallengeResult(outcome: IosRelayOutcome.notFound);
      }
      return const IosPairChallengeResult(outcome: IosRelayOutcome.rejected);
    } on DioException catch (e) {
      DeviceLog.write('discord_relay', 'challenge net=${e.type.name}');
      return const IosPairChallengeResult(
        outcome: IosRelayOutcome.networkError,
      );
    } catch (_) {
      return const IosPairChallengeResult(
        outcome: IosRelayOutcome.networkError,
      );
    }
  }

  @override
  Future<IosPairExchangeResult> exchangePairing({
    required String baseUrl,
    required String sessionCode,
    required Uint8List aPad,
    required Uint8List m1,
  }) async {
    final normalized = IosDiscordRelayConfig.normalizedRelayUrl(baseUrl);
    try {
      final res = await dio.post<Object?>(
        '$normalized/v1/pair/$sessionCode/exchange',
        data: jsonEncode(<String, Object>{
          'A': IosDiscordCrypto.base64UrlNoPadEncode(aPad),
          'M1': IosDiscordCrypto.base64UrlNoPadEncode(m1),
        }),
        options: _options(timeout: _exchangeTimeout),
      );
      final code = res.statusCode ?? 0;
      if (code == 200) {
        final body = _decodeMap(res.data);
        final m2Raw = body?['M2'];
        final nonceRaw = body?['wrap_nonce'];
        final ctRaw = body?['wrap_ct'];
        if (m2Raw is String && nonceRaw is String && ctRaw is String) {
          final m2 = IosDiscordCrypto.base64UrlNoPadDecode(m2Raw);
          final nonce = IosDiscordCrypto.base64UrlNoPadDecode(nonceRaw);
          final ct = IosDiscordCrypto.base64UrlNoPadDecode(ctRaw);
          if (m2 != null && nonce != null && ct != null) {
            return IosPairExchangeResult(
              outcome: IosRelayOutcome.ok,
              m2: m2,
              wrapNonce: nonce,
              wrapCt: ct,
            );
          }
        }
        return const IosPairExchangeResult(outcome: IosRelayOutcome.rejected);
      }
      DeviceLog.write('discord_relay', 'exchange status=$code');
      if (code == 429) {
        return const IosPairExchangeResult(
          outcome: IosRelayOutcome.rateLimited,
        );
      }
      return const IosPairExchangeResult(outcome: IosRelayOutcome.rejected);
    } on DioException catch (e) {
      DeviceLog.write('discord_relay', 'exchange net=${e.type.name}');
      return const IosPairExchangeResult(outcome: IosRelayOutcome.networkError);
    } catch (_) {
      return const IosPairExchangeResult(outcome: IosRelayOutcome.networkError);
    }
  }

  @override
  Future<IosPublishResult> publishPresence({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
    required int seq,
    required Uint8List nonce,
    required Uint8List ct,
  }) async {
    final normalized = IosDiscordRelayConfig.normalizedRelayUrl(baseUrl);
    try {
      final res = await dio.put<Object?>(
        '$normalized/v1/hosts/$pcHostId/pairs/$pairId/presence',
        data: jsonEncode(<String, Object>{
          'v': 1,
          'seq': seq,
          'nonce': IosDiscordCrypto.base64UrlNoPadEncode(nonce),
          'ct': IosDiscordCrypto.base64UrlNoPadEncode(ct),
        }),
        options: _options(bearerToken: phoneToken),
      );
      final code = res.statusCode ?? 0;
      if (code == 200) {
        final body = _decodeMap(res.data);
        final pcConnected = body?['pc_connected'] == true;
        return IosPublishResult(
          outcome: IosRelayOutcome.ok,
          pcConnected: pcConnected,
        );
      }
      DeviceLog.write('discord_relay', 'publish status=$code');
      if (code == 401 || code == 410) {
        return const IosPublishResult(outcome: IosRelayOutcome.revoked);
      }
      if (code == 429) {
        return const IosPublishResult(outcome: IosRelayOutcome.rateLimited);
      }
      return const IosPublishResult(outcome: IosRelayOutcome.rejected);
    } on DioException catch (e) {
      DeviceLog.write('discord_relay', 'publish net=${e.type.name}');
      return const IosPublishResult(outcome: IosRelayOutcome.networkError);
    } catch (_) {
      return const IosPublishResult(outcome: IosRelayOutcome.networkError);
    }
  }

  @override
  Future<IosRelayOutcome> clearPresence({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  }) async {
    final normalized = IosDiscordRelayConfig.normalizedRelayUrl(baseUrl);
    try {
      final res = await dio.delete<Object?>(
        '$normalized/v1/hosts/$pcHostId/pairs/$pairId/presence',
        options: _options(bearerToken: phoneToken),
      );
      final code = res.statusCode ?? 0;
      if (code == 200) return IosRelayOutcome.ok;
      DeviceLog.write('discord_relay', 'clear status=$code');
      if (code == 401 || code == 410) return IosRelayOutcome.revoked;
      return IosRelayOutcome.rejected;
    } on DioException catch (e) {
      DeviceLog.write('discord_relay', 'clear net=${e.type.name}');
      return IosRelayOutcome.networkError;
    } catch (_) {
      return IosRelayOutcome.networkError;
    }
  }

  @override
  Future<IosRelayOutcome> revokePairing({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  }) async {
    final normalized = IosDiscordRelayConfig.normalizedRelayUrl(baseUrl);
    try {
      final res = await dio.delete<Object?>(
        '$normalized/v1/hosts/$pcHostId/pairs/$pairId',
        options: _options(bearerToken: phoneToken),
      );
      final code = res.statusCode ?? 0;
      if (code == 200 || code == 410) return IosRelayOutcome.ok;
      DeviceLog.write('discord_relay', 'revoke status=$code');
      if (code == 401) return IosRelayOutcome.revoked;
      return IosRelayOutcome.rejected;
    } on DioException catch (e) {
      DeviceLog.write('discord_relay', 'revoke net=${e.type.name}');
      return IosRelayOutcome.networkError;
    } catch (_) {
      return IosRelayOutcome.networkError;
    }
  }
}
