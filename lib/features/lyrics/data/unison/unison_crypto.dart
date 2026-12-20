import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/api.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:pointycastle/ecc/api.dart';
import 'package:pointycastle/ecc/curves/secp256r1.dart';
import 'package:pointycastle/macs/hmac.dart';
import 'package:pointycastle/signers/ecdsa_signer.dart';

import '../../../../core/app_message.dart';
import 'unison_identity_models.dart';

/// BetterLyrics / Unison 仕様準拠の ECDSA P-256 暗号ユーティリティ。
///
/// - 署名形式: IEEE P1363 64 バイト生 `(r || s)` の Base64（WebCrypto `crypto.subtle` 互換）
/// - Key ID: `sha256(canonicalJson({crv, kty, x, y}))`（64 文字小文字 16 進）
class UnisonCrypto {
  UnisonCrypto._();

  static final ECDomainParameters _domain = ECCurve_secp256r1();
  static final BigInt _halfOrder = _domain.n >> 1;
  static final BigInt _p256Prime = BigInt.parse(
    'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
    radix: 16,
  );
  static final BigInt _p256A = BigInt.parse(
    'ffffffff00000001000000000000000000000000fffffffffffffffffffffffc',
    radix: 16,
  );
  static final BigInt _p256B = BigInt.parse(
    '5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b',
    radix: 16,
  );
  static final RegExp _hex64Pattern = RegExp(r'^[0-9a-f]{64}$');

  /// JS 版 Unison / BetterLyrics の `canonicalJson` と完全一致する正規化 JSON 文字列を生成する。
  static String canonicalJson(Object? value) {
    if (value == null || value is bool || value is num || value is String) {
      return jsonEncode(value);
    }
    if (value is List) {
      return '[${value.map(canonicalJson).join(',')}]';
    }
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      final parts = <String>[];
      for (final key in keys) {
        parts.add('${jsonEncode(key)}:${canonicalJson(value[key])}');
      }
      return '{${parts.join(',')}}';
    }
    throw ArgumentError(
      'Unsupported type for canonicalJson: ${value.runtimeType}',
    );
  }

  /// 公開鍵 JWK から Unison の 64 文字 16 進 `keyId` を算出する。
  static String hashPublicKey(Map<String, dynamic> publicKeyJwk) {
    final normalized = <String, dynamic>{
      'crv': publicKeyJwk['crv'],
      'kty': publicKeyJwk['kty'],
      'x': publicKeyJwk['x'],
      'y': publicKeyJwk['y'],
    };
    final canonical = canonicalJson(normalized);
    return crypto.sha256.convert(utf8.encode(canonical)).toString();
  }

  /// 新規 ECDSA P-256 鍵ペアと `UnisonKeyIdentity` を生成する。
  static UnisonKeyIdentity generateKeyIdentity({Random? random}) {
    final rng = random ?? Random.secure();
    final n = _domain.n;
    late BigInt d;
    ECPoint? q;
    while (true) {
      final bytes = _randomBytes(32, rng);
      final candidate = _bytesToBigInt(bytes);
      if (candidate < BigInt.one || candidate >= n) {
        continue;
      }
      final point = _domain.G * candidate;
      if (point == null || point.isInfinity) {
        continue;
      }
      d = candidate;
      q = point;
      break;
    }

    final xBytes = _bigIntToFixedBytes(q.x!.toBigInteger()!, 32);
    final yBytes = _bigIntToFixedBytes(q.y!.toBigInteger()!, 32);
    final dBytes = _bigIntToFixedBytes(d, 32);

    final x = _base64UrlNoPad(xBytes);
    final y = _base64UrlNoPad(yBytes);
    final dEncoded = _base64UrlNoPad(dBytes);

    final publicKey = <String, dynamic>{
      'crv': 'P-256',
      'ext': true,
      'key_ops': ['verify'],
      'kty': 'EC',
      'x': x,
      'y': y,
    };
    final privateKey = <String, dynamic>{
      'crv': 'P-256',
      'd': dEncoded,
      'ext': true,
      'key_ops': ['sign'],
      'kty': 'EC',
      'x': x,
      'y': y,
    };

    return UnisonKeyIdentity(
      keyId: hashPublicKey(publicKey),
      publicKey: publicKey,
      privateKey: privateKey,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 任意データへ `timestamp` / `nonce` / `keyId` を付与し、ECDSA P-256 (SHA-256 / IEEE P1363) で署名する。
  static UnisonSignedEnvelope signPayload(
    UnisonKeyIdentity identity,
    Map<String, dynamic> data, {
    int? timestamp,
    String? nonce,
    Random? random,
  }) {
    final payload = <String, dynamic>{
      ...data,
      'timestamp': timestamp ?? DateTime.now().millisecondsSinceEpoch,
      'nonce': nonce ?? generateNonce(random: random),
      'keyId': identity.keyId,
    };

    final d = _decodeCoordinate(identity.privateKey['d']);
    if (d == null || d < BigInt.one || d >= _domain.n) {
      throw const FormatException('Invalid ECDSA private key');
    }

    final payloadBytes = Uint8List.fromList(
      utf8.encode(canonicalJson(payload)),
    );
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64));
    signer.init(
      true,
      PrivateKeyParameter<ECPrivateKey>(ECPrivateKey(d, _domain)),
    );
    final sig = signer.generateSignature(payloadBytes) as ECSignature;
    final normalizedS = sig.s > _halfOrder ? (_domain.n - sig.s) : sig.s;

    final rawSig = Uint8List(64);
    rawSig.setRange(0, 32, _bigIntToFixedBytes(sig.r, 32));
    rawSig.setRange(32, 64, _bigIntToFixedBytes(normalizedS, 32));

    return UnisonSignedEnvelope(
      payload: payload,
      signature: base64Encode(rawSig),
      publicKey: Map<String, dynamic>.from(identity.publicKey),
    );
  }

  /// IEEE P1363 64 バイト Base64 署名を公開鍵 JWK で検証する。
  static bool verifySignature({
    required Map<String, dynamic> payload,
    required String signatureBase64,
    required Map<String, dynamic> publicKeyJwk,
  }) {
    try {
      final rawSig = base64Decode(signatureBase64);
      if (rawSig.length != 64) return false;

      final point = _decodePublicPoint(publicKeyJwk);
      if (point == null) return false;

      final r = _bytesToBigInt(rawSig.sublist(0, 32));
      final s = _bytesToBigInt(rawSig.sublist(32, 64));
      if (r < BigInt.one ||
          r >= _domain.n ||
          s < BigInt.one ||
          s >= _domain.n) {
        return false;
      }

      final payloadBytes = Uint8List.fromList(
        utf8.encode(canonicalJson(payload)),
      );
      final verifier = ECDSASigner(SHA256Digest());
      verifier.init(
        false,
        PublicKeyParameter<ECPublicKey>(ECPublicKey(point, _domain)),
      );
      return verifier.verifySignature(payloadBytes, ECSignature(r, s));
    } catch (_) {
      return false;
    }
  }

  /// BetterLyrics 拡張互換のエクスポート JSON を検証して `UnisonKeyIdentity` へ復元する。
  static UnisonKeyIdentity parseAndValidateExportJson(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityJsonInvalid),
      );
    }

    if (decoded is! Map) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityExportInvalid),
      );
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['version'] != 1) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityExportVersionUnsupported),
      );
    }

    final keyId = map['keyId'];
    final exportedAt = map['exportedAt'];
    final rawPub = map['publicKey'];
    final rawPriv = map['privateKey'];
    if (keyId is! String ||
        !_hex64Pattern.hasMatch(keyId) ||
        exportedAt is! num ||
        rawPub is! Map ||
        rawPriv is! Map) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityExportMissingFields),
      );
    }

    final publicKey = Map<String, dynamic>.from(rawPub);
    final privateKey = Map<String, dynamic>.from(rawPriv);
    final cert = map['certificate'];
    if (cert != null && cert is! String) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityCertificateInvalid),
      );
    }

    final identity = UnisonKeyIdentity(
      keyId: keyId,
      publicKey: publicKey,
      privateKey: privateKey,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      certificate: cert as String?,
    );

    if (!isValidIdentity(identity)) {
      throw const AppMessageException(
        AppMessage(AppMessageKind.unisonIdentityKeyMismatch),
      );
    }
    return identity;
  }

  /// `UnisonKeyIdentity` の構造・曲線上の点・秘密鍵との対応・`keyId` をすべて検証する。
  static bool isValidIdentity(UnisonKeyIdentity identity) {
    if (!_hex64Pattern.hasMatch(identity.keyId)) {
      return false;
    }
    final pubPoint = _decodePublicPoint(identity.publicKey);
    if (pubPoint == null) {
      return false;
    }
    if (identity.privateKey['kty'] != 'EC' ||
        identity.privateKey['crv'] != 'P-256' ||
        identity.privateKey['x'] != identity.publicKey['x'] ||
        identity.privateKey['y'] != identity.publicKey['y']) {
      return false;
    }

    final d = _decodeCoordinate(identity.privateKey['d']);
    if (d == null || d < BigInt.one || d >= _domain.n) {
      return false;
    }

    final derived = _domain.G * d;
    if (derived == null || derived.isInfinity) {
      return false;
    }
    if (derived.x?.toBigInteger() != pubPoint.x?.toBigInteger() ||
        derived.y?.toBigInteger() != pubPoint.y?.toBigInteger()) {
      return false;
    }

    return hashPublicKey(identity.publicKey) == identity.keyId;
  }

  /// 暗号論的に安全な UUID v4 文字列（36 文字）を生成する。
  static String generateNonce({Random? random}) {
    final rng = random ?? Random.secure();
    final bytes = _randomBytes(16, rng);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  static ECPoint? _decodePublicPoint(Map<String, dynamic> jwk) {
    if (jwk['kty'] != 'EC' || jwk['crv'] != 'P-256') {
      return null;
    }
    final x = _decodeCoordinate(jwk['x']);
    final y = _decodeCoordinate(jwk['y']);
    if (x == null || y == null) {
      return null;
    }
    if (x < BigInt.zero ||
        x >= _p256Prime ||
        y < BigInt.zero ||
        y >= _p256Prime) {
      return null;
    }
    // NIST P-256 曲線方程式: y^2 ≡ x^3 + a*x + b (mod p)
    final lhs = (y * y) % _p256Prime;
    final rhs =
        (x.modPow(BigInt.from(3), _p256Prime) + _p256A * x + _p256B) %
        _p256Prime;
    if (lhs != rhs) {
      return null;
    }
    try {
      final encoded = Uint8List(65);
      encoded[0] = 0x04;
      encoded.setRange(1, 33, _bigIntToFixedBytes(x, 32));
      encoded.setRange(33, 65, _bigIntToFixedBytes(y, 32));
      final point = _domain.curve.decodePoint(encoded);
      if (point == null || point.isInfinity) {
        return null;
      }
      return point;
    } catch (_) {
      return null;
    }
  }

  static BigInt? _decodeCoordinate(Object? raw) {
    if (raw is! String || raw.isEmpty) {
      return null;
    }
    try {
      final bytes = base64Url.decode(base64Url.normalize(raw));
      if (bytes.length != 32) {
        return null;
      }
      return _bytesToBigInt(bytes);
    } catch (_) {
      return null;
    }
  }

  static Uint8List _randomBytes(int length, Random random) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = random.nextInt(256);
    }
    return out;
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b & 0xff);
    }
    return result;
  }

  static Uint8List _bigIntToFixedBytes(BigInt value, int length) {
    final out = Uint8List(length);
    var v = value;
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v = v >> 8;
    }
    if (v != BigInt.zero) {
      throw RangeError('BigInt does not fit in $length bytes');
    }
    return out;
  }

  static String _base64UrlNoPad(Uint8List bytes) {
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}
