import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;

/// Kotone SRP-6a-3072-SHA512 + HKDF-SHA256 + ChaCha20-Poly1305 crypto primitives.
///
/// Mirrors `pc/src/ios_presence.rs` byte-for-byte using RFC 5054 Appendix A
/// 3072-bit group parameters (`N`, `g = 5`) with SHA-512, HKDF-SHA256, and
/// HMAC-SHA256 (Kotone custom profile, verified by shared fixed test vectors).
abstract final class IosDiscordCrypto {
  static const int srpLen = 384;
  static const int maxPlaintextBytes = 2048;

  static const String _n3072Hex =
      'FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD'
      'EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED'
      'EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F'
      '83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B'
      'E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE515D2261898FA0510'
      '15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7'
      'ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864D87602733EC86A64521F2B18177B200C'
      'BBE117577A615D6C770988C0BAD946E208E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF';

  static final BigInt groupN = BigInt.parse(_n3072Hex, radix: 16);
  static final BigInt groupG = BigInt.from(5);
  static final BigInt groupK = _computeK();

  static final Uint8List _srpUserPrefix = Uint8List.fromList(
    utf8.encode('kotone-discord-pair-v1:'),
  );
  static final Uint8List _srpM1Prefix = Uint8List.fromList(
    utf8.encode('kotone-discord-m1-v1|'),
  );
  static final Uint8List _srpM2Prefix = Uint8List.fromList(
    utf8.encode('kotone-discord-m2-v1|'),
  );
  static final Uint8List _hkdfWrapPrefix = Uint8List.fromList(
    utf8.encode('kotone-discord-pair-wrap-v1|'),
  );
  static final Uint8List _hkdfE2eePrefix = Uint8List.fromList(
    utf8.encode('kotone-discord-e2ee-v1|'),
  );

  static BigInt _computeK() {
    final digest = _sha512([pad384(groupN), pad384(groupG)]);
    return bytesToBigInt(digest) % groupN;
  }

  /// Generates cryptographically secure random bytes.
  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }

  static String base64UrlNoPadEncode(Uint8List bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List? base64UrlNoPadDecode(String raw) {
    if (raw.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(raw)) {
      return null;
    }
    final rem = raw.length % 4;
    if (rem == 1) return null;
    final padded = rem == 0 ? raw : '$raw${'=' * (4 - rem)}';
    try {
      return Uint8List.fromList(base64Url.decode(padded));
    } catch (_) {
      return null;
    }
  }

  static BigInt bytesToBigInt(Uint8List bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  /// Fixed-width 384-byte big-endian unsigned integer encoding (`0 <= x <= N`).
  static Uint8List pad384(BigInt value) {
    if (value.isNegative || value > groupN) {
      throw ArgumentError('SRP integer out of range [0, N]');
    }
    final out = Uint8List(srpLen);
    var v = value;
    for (var i = srpLen - 1; i >= 0 && v > BigInt.zero; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v = v >> 8;
    }
    return out;
  }

  static Uint8List _concat(List<Uint8List> parts) {
    var total = 0;
    for (final p in parts) {
      total += p.length;
    }
    final out = Uint8List(total);
    var offset = 0;
    for (final p in parts) {
      out.setRange(offset, offset + p.length, p);
      offset += p.length;
    }
    return out;
  }

  static Uint8List _sha512(List<Uint8List> parts) {
    final digest = crypto.sha512.convert(_concat(parts));
    return Uint8List.fromList(digest.bytes);
  }

  static Uint8List _hmacSha256(Uint8List key, List<Uint8List> parts) {
    final hmac = crypto.Hmac(crypto.sha256, key);
    final digest = hmac.convert(_concat(parts));
    return Uint8List.fromList(digest.bytes);
  }

  /// Constant-time byte comparison.
  static bool constantTimeEquals(Uint8List a, Uint8List b) {
    final maxLen = a.length > b.length ? a.length : b.length;
    var diff = a.length ^ b.length;
    for (var i = 0; i < maxLen; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      diff |= av ^ bv;
    }
    return diff == 0;
  }

  static Uint8List _hkdfSha256({
    required Uint8List ikm,
    required Uint8List salt,
    required Uint8List info,
    required int length,
  }) {
    final hkdf = pc.HKDFKeyDerivator(pc.SHA256Digest())
      ..init(pc.HkdfParameters(ikm, length, salt, info));
    final out = Uint8List(length);
    hkdf.deriveKey(null, 0, out, 0);
    return out;
  }

  /// Runs the client side of Kotone SRP-6a-3072-SHA512 from server `{ salt, B }`.
  /// Returns `null` if server inputs fail strict validation (`salt != 16B`,
  /// `B != 384B`, `B == 0`, `B >= N`, `u == 0`, or `S == 0`).
  static SrpClientSession? srpClientBegin({
    required String sessionCode,
    required String pin,
    required Uint8List salt,
    required Uint8List bPubPad,
    Uint8List? aBytesOverride,
  }) {
    if (salt.length != 16 || bPubPad.length != srpLen) return null;
    final bPub = bytesToBigInt(bPubPad);
    if (bPub <= BigInt.zero || bPub >= groupN) return null;

    var aBytes = aBytesOverride ?? randomBytes(32);
    var a = bytesToBigInt(aBytes);
    if (a <= BigInt.zero) {
      if (aBytesOverride != null) return null;
      aBytes = randomBytes(32);
      a = bytesToBigInt(aBytes);
      if (a <= BigInt.zero) return null;
    }

    final aPub = groupG.modPow(a, groupN);
    if (aPub <= BigInt.zero) return null;
    final aPad = pad384(aPub);

    final u = bytesToBigInt(_sha512([aPad, bPubPad]));
    if (u <= BigInt.zero) return null;

    final sessionBytes = Uint8List.fromList(utf8.encode(sessionCode));
    final pinBytes = Uint8List.fromList(utf8.encode(pin));
    final colon = Uint8List.fromList(const [0x3a]);
    final inner = _sha512([_srpUserPrefix, sessionBytes, colon, pinBytes]);
    final x = bytesToBigInt(_sha512([salt, inner]));

    final v = groupG.modPow(x, groupN);
    final kv = (groupK * v) % groupN;
    final base = (bPub + groupN - kv) % groupN;
    final exp = a + (u * x);
    final s = base.modPow(exp, groupN);
    if (s <= BigInt.zero) return null;

    final kSrp = _sha512([pad384(s)]);
    final m1 = _hmacSha256(kSrp, [
      _srpM1Prefix,
      sessionBytes,
      salt,
      aPad,
      bPubPad,
    ]);

    final wrapKey = _hkdfSha256(
      ikm: kSrp,
      salt: salt,
      info: _concat([_hkdfWrapPrefix, sessionBytes]),
      length: 32,
    );
    final e2eeKey = _hkdfSha256(
      ikm: kSrp,
      salt: salt,
      info: _concat([_hkdfE2eePrefix, sessionBytes]),
      length: 32,
    );

    return SrpClientSession(
      sessionCode: sessionCode,
      aPad: aPad,
      m1: m1,
      kSrp: kSrp,
      wrapKey: wrapKey,
      e2eeKey: e2eeKey,
    );
  }

  static Uint8List _aeadProcess({
    required bool forEncryption,
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List aad,
    required Uint8List input,
  }) {
    final cipher = pc.ChaCha20Poly1305(pc.ChaCha7539Engine(), pc.Poly1305())
      ..init(
        forEncryption,
        pc.AEADParameters(pc.KeyParameter(key), 128, nonce, aad),
      );
    final out = Uint8List(cipher.getOutputSize(input.length));
    final len = cipher.processBytes(input, 0, input.length, out, 0);
    final finalLen = cipher.doFinal(out, len);
    return Uint8List.fromList(out.sublist(0, len + finalLen));
  }

  /// Verifies server `M2` in constant time FIRST, then decrypts wrapped credentials.
  static Map<String, dynamic>? verifyAndUnwrapCredentials({
    required SrpClientSession session,
    required Uint8List m2,
    required Uint8List wrapNonce,
    required Uint8List wrapCt,
  }) {
    if (m2.length != 32 || wrapNonce.length != 12 || wrapCt.length < 16) {
      return null;
    }
    final sessionBytes = Uint8List.fromList(utf8.encode(session.sessionCode));
    final expectedM2 = _hmacSha256(session.kSrp, [
      _srpM2Prefix,
      sessionBytes,
      session.aPad,
      session.m1,
      wrapNonce,
      wrapCt,
    ]);
    if (!constantTimeEquals(expectedM2, m2)) {
      return null;
    }

    final aad = _concat([_hkdfWrapPrefix, sessionBytes]);
    try {
      final plain = _aeadProcess(
        forEncryption: false,
        key: session.wrapKey,
        nonce: wrapNonce,
        aad: aad,
        input: wrapCt,
      );
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Builds deterministic 12-byte nonce `[0, 0, 0, 0] || big_endian_u64(seq)`.
  static Uint8List presenceNonce(int seq) {
    if (seq <= 0) {
      throw ArgumentError('seq must be positive');
    }
    final out = Uint8List(12);
    final bd = ByteData.view(out.buffer);
    // Split into high/low 32-bit words so it works identically on 64-bit & web/JS ints.
    final hi = (seq ~/ 0x100000000) & 0xffffffff;
    final lo = seq & 0xffffffff;
    bd.setUint32(4, hi, Endian.big);
    bd.setUint32(8, lo, Endian.big);
    return out;
  }

  /// Encrypts a plaintext presence JSON payload using ChaCha20-Poly1305.
  static ({Uint8List nonce, Uint8List ct}) encryptPresence({
    required Uint8List e2eeKey,
    required String pcHostId,
    required String pairId,
    required int seq,
    required Uint8List plaintextUtf8,
  }) {
    if (e2eeKey.length != 32) {
      throw ArgumentError('e2eeKey must be 32 bytes');
    }
    if (plaintextUtf8.length > maxPlaintextBytes) {
      throw ArgumentError('plaintext exceeds $maxPlaintextBytes bytes');
    }
    final nonce = presenceNonce(seq);
    final aad = Uint8List.fromList(
      utf8.encode('kotone-discord-presence-v1|$pcHostId|$pairId|$seq'),
    );
    final ct = _aeadProcess(
      forEncryption: true,
      key: e2eeKey,
      nonce: nonce,
      aad: aad,
      input: plaintextUtf8,
    );
    return (nonce: nonce, ct: ct);
  }
}

class SrpClientSession {
  const SrpClientSession({
    required this.sessionCode,
    required this.aPad,
    required this.m1,
    required this.kSrp,
    required this.wrapKey,
    required this.e2eeKey,
  });

  final String sessionCode;
  final Uint8List aPad;
  final Uint8List m1;
  final Uint8List kSrp;
  final Uint8List wrapKey;
  final Uint8List e2eeKey;
}
