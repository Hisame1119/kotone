import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;

/// RFC 9382 Table 1 fixed points M and N for NIST P-256 (secp256r1).
const String _kRfc9382P256MHex =
    '02886e2f97ace46e55ba9dd7242579f2993b64e16ef3dcab95afd497333d8fa12f';
const String _kRfc9382P256NHex =
    '03d8bbd6c639c62937b04d997f38c3770719c629d7014d49a24b4f98baa1292b49';

const int _kPbkdf2Iterations = 10000;
const int _kPbkdf2ScalarBytes = 40;
const int _kAesGcmNonceBytes = 12;
const int _kAesGcmTagBits = 128;

/// Role identifiers used in Kotone TV LAN pairing transcripts.
String tvLoginPhoneIdentity() => 'kotone-phone-v1';
String tvLoginTvIdentity(String sessionId) => 'kotone-tv-v1:$sessionId';
Uint8List tvLoginAad(String sessionId) =>
    Uint8List.fromList(utf8.encode('kotone-tv-login-aad-v1|$sessionId'));

/// Derived RFC 9382 SPAKE2 session keys and confirmation MAC tags.
class Spake2DerivedKeys {
  const Spake2DerivedKeys({
    required this.transcript,
    required this.ke,
    required this.ka,
    required this.kcA,
    required this.kcB,
    required this.confirmA,
    required this.confirmB,
    required this.encryptionKey,
  });

  final Uint8List transcript;
  final Uint8List ke;
  final Uint8List ka;
  final Uint8List kcA;
  final Uint8List kcB;
  final Uint8List confirmA;
  final Uint8List confirmB;
  final Uint8List encryptionKey;
}

/// Cryptographic primitives for RFC 9382 SPAKE2 (P-256 / SHA-256 / HKDF-SHA256
/// / HMAC-SHA256) plus domain-separated AES-256-GCM payload encryption.
class TvLoginCrypto {
  TvLoginCrypto._();

  static final pc.ECDomainParameters _domain = pc.ECCurve_secp256r1();
  static final pc.ECPoint _pointM = _decodeRequiredConstant(_kRfc9382P256MHex);
  static final pc.ECPoint _pointN = _decodeRequiredConstant(_kRfc9382P256NHex);

  static pc.ECPoint _decodeRequiredConstant(String hex) {
    final point = _domain.curve.decodePoint(hexToBytes(hex));
    if (point == null || point.isInfinity) {
      throw StateError('Invalid RFC 9382 P-256 generator constant');
    }
    return point;
  }

  /// Generates cryptographically secure random bytes.
  static Uint8List randomBytes(int length) {
    final random = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = random.nextInt(256);
    }
    return out;
  }

  /// Generates a 6-digit numeric PIN (`000000`–`999999`) using CSPRNG.
  static String generatePin() {
    final random = Random.secure();
    return random.nextInt(1000000).toString().padLeft(6, '0');
  }

  /// Generates a 128-bit URL-safe session or exchange token using CSPRNG.
  static String generateToken([int bytes = 16]) {
    return base64UrlEncodeNoPad(randomBytes(bytes));
  }

  /// Generates a random non-zero P-256 scalar in `[1, n - 1]`.
  static BigInt generateScalar() {
    final orderMinusOne = _domain.n - BigInt.one;
    final raw = bytesToBigInt(randomBytes(40));
    return (raw % orderMinusOne) + BigInt.one;
  }

  /// Derives the SPAKE2 password scalar `w` from a 6-digit PIN and salt using
  /// PBKDF2-HMAC-SHA256 (10,000 iterations, 40 bytes reduced mod `n - 1` + 1).
  static BigInt derivePasswordScalar({
    required String pin,
    required Uint8List salt,
  }) {
    final derivator = pc.PBKDF2KeyDerivator(
      pc.HMac(pc.SHA256Digest(), 64),
    )..init(pc.Pbkdf2Parameters(salt, _kPbkdf2Iterations, _kPbkdf2ScalarBytes));
    final derived = derivator.process(Uint8List.fromList(utf8.encode(pin)));
    final orderMinusOne = _domain.n - BigInt.one;
    return (bytesToBigInt(derived) % orderMinusOne) + BigInt.one;
  }

  /// Computes Phone (role A) public share `pA = x*G + w*M` (65-byte SEC1).
  static Uint8List computePhoneShare({required BigInt x, required BigInt w}) {
    final xG = (_domain.G * x)!;
    final wM = (_pointM * w)!;
    final pA = (xG + wM)!;
    return encodeUncompressedPoint(pA);
  }

  /// Computes TV (role B) public share `pB = y*G + w*N` (65-byte SEC1).
  static Uint8List computeTvShare({required BigInt y, required BigInt w}) {
    final yG = (_domain.G * y)!;
    final wN = (_pointN * w)!;
    final pB = (yG + wN)!;
    return encodeUncompressedPoint(pB);
  }

  /// Computes the shared element `K = h*x*(pB - w*N)` on Phone (role A).
  /// Returns null if `pBBytes` is invalid or `K` is the point at infinity.
  static Uint8List? computeSharedSecretAsPhone({
    required BigInt x,
    required BigInt w,
    required Uint8List pBBytes,
  }) {
    final pB = decodeAndValidateUncompressedPoint(pBBytes);
    if (pB == null) return null;
    final wN = (_pointN * w)!;
    final diff = pB + (-wN);
    if (diff == null || diff.isInfinity) return null;
    // P-256 cofactor h = 1.
    final kPoint = diff * x;
    if (kPoint == null || kPoint.isInfinity) return null;
    return encodeUncompressedPoint(kPoint);
  }

  /// Computes the shared element `K = h*y*(pA - w*M)` on TV (role B).
  /// Returns null if `pABytes` is invalid or `K` is the point at infinity.
  static Uint8List? computeSharedSecretAsTv({
    required BigInt y,
    required BigInt w,
    required Uint8List pABytes,
  }) {
    final pA = decodeAndValidateUncompressedPoint(pABytes);
    if (pA == null) return null;
    final wM = (_pointM * w)!;
    final diff = pA + (-wM);
    if (diff == null || diff.isInfinity) return null;
    // P-256 cofactor h = 1.
    final kPoint = diff * y;
    if (kPoint == null || kPoint.isInfinity) return null;
    return encodeUncompressedPoint(kPoint);
  }

  /// Computes the RFC 9382 §3.3 transcript and §4 key schedule (`Ke`, `Ka`,
  /// `KcA`, `KcB`, `cA`, `cB`), plus a separate domain-separated 32-byte
  /// AES-256-GCM key derived from `Ke`.
  static Spake2DerivedKeys deriveSessionKeys({
    required Uint8List idA,
    required Uint8List idB,
    required Uint8List pA,
    required Uint8List pB,
    required Uint8List kBytes,
    required BigInt w,
    required Uint8List aad,
    String? encryptionContextId,
  }) {
    final wBytes = bigIntToFixedBytes(w, 32);
    final transcript = buildTranscript(
      idA: idA,
      idB: idB,
      pA: pA,
      pB: pB,
      kBytes: kBytes,
      wBytes: wBytes,
    );

    final hashBytes = Uint8List.fromList(
      crypto.sha256.convert(transcript).bytes,
    );
    final ke = Uint8List.sublistView(hashBytes, 0, 16);
    final ka = Uint8List.sublistView(hashBytes, 16, 32);

    final confInfo = Uint8List.fromList(<int>[
      ...utf8.encode('ConfirmationKeys'),
      ...aad,
    ]);
    final prkConf = hkdfExtractSha256(salt: Uint8List(32), ikm: ka);
    final okmConf = hkdfExpandSha256(prk: prkConf, info: confInfo, length: 32);
    final kcA = Uint8List.sublistView(okmConf, 0, 16);
    final kcB = Uint8List.sublistView(okmConf, 16, 32);

    final confirmA = hmacSha256(kcA, transcript);
    final confirmB = hmacSha256(kcB, transcript);

    final encInfo = Uint8List.fromList(
      utf8.encode('kotone-tv-login-enc-v1|${encryptionContextId ?? ''}'),
    );
    final prkEnc = hkdfExtractSha256(salt: Uint8List(32), ikm: ke);
    final encryptionKey = hkdfExpandSha256(
      prk: prkEnc,
      info: encInfo,
      length: 32,
    );

    return Spake2DerivedKeys(
      transcript: transcript,
      ke: Uint8List.fromList(ke),
      ka: Uint8List.fromList(ka),
      kcA: Uint8List.fromList(kcA),
      kcB: Uint8List.fromList(kcB),
      confirmA: confirmA,
      confirmB: confirmB,
      encryptionKey: encryptionKey,
    );
  }

  /// Builds the RFC 9382 §3.3 length-prefixed transcript `TT` using 8-byte
  /// unsigned little-endian length prefixes.
  static Uint8List buildTranscript({
    required Uint8List idA,
    required Uint8List idB,
    required Uint8List pA,
    required Uint8List pB,
    required Uint8List kBytes,
    required Uint8List wBytes,
  }) {
    final builder = BytesBuilder(copy: false);
    void append(Uint8List part) {
      final lenBuf = ByteData(8)..setUint64(0, part.length, Endian.little);
      builder.add(lenBuf.buffer.asUint8List());
      builder.add(part);
    }

    append(idA);
    append(idB);
    append(pA);
    append(pB);
    append(kBytes);
    append(wBytes);
    return builder.takeBytes();
  }

  /// Encrypts [plaintext] with AES-256-GCM using a fresh 12-byte CSPRNG nonce.
  static ({Uint8List nonce, Uint8List ciphertext}) encryptAes256Gcm({
    required Uint8List key,
    required Uint8List plaintext,
    required Uint8List aad,
    Uint8List? nonceOverride,
  }) {
    if (key.length != 32) {
      throw ArgumentError.value(key.length, 'key', 'Expected 32-byte AES key');
    }
    final nonce = nonceOverride ?? randomBytes(_kAesGcmNonceBytes);
    if (nonce.length != _kAesGcmNonceBytes) {
      throw ArgumentError.value(
        nonce.length,
        'nonce',
        'Expected 12-byte nonce',
      );
    }
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        true,
        pc.AEADParameters(pc.KeyParameter(key), _kAesGcmTagBits, nonce, aad),
      );
    final ciphertext = cipher.process(plaintext);
    return (nonce: nonce, ciphertext: ciphertext);
  }

  /// Decrypts [ciphertext] (including trailing 16-byte GCM tag) with
  /// AES-256-GCM. Returns null if authentication fails.
  static Uint8List? decryptAes256Gcm({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertext,
    required Uint8List aad,
  }) {
    if (key.length != 32 || nonce.length != _kAesGcmNonceBytes) return null;
    if (ciphertext.length < 16) return null;
    try {
      final cipher = pc.GCMBlockCipher(pc.AESEngine())
        ..init(
          false,
          pc.AEADParameters(pc.KeyParameter(key), _kAesGcmTagBits, nonce, aad),
        );
      return cipher.process(ciphertext);
    } catch (_) {
      return null;
    }
  }

  /// Decodes a 65-byte uncompressed SEC1 P-256 point and verifies it lies on
  /// secp256r1 and is not the point at infinity.
  static pc.ECPoint? decodeAndValidateUncompressedPoint(Uint8List bytes) {
    if (bytes.length != 65 || bytes[0] != 0x04) return null;
    try {
      final point = _domain.curve.decodePoint(bytes);
      if (point == null || point.isInfinity) return null;
      final x = point.x?.toBigInteger();
      final y = point.y?.toBigInteger();
      if (x == null || y == null) return null;
      final curve = _domain.curve;
      final q = (curve as dynamic).q as BigInt;
      final a = curve.a!.toBigInteger()!;
      final b = curve.b!.toBigInteger()!;
      if (x < BigInt.zero || x >= q || y < BigInt.zero || y >= q) return null;
      final lhs = (y * y) % q;
      final rhs = (x * x * x + a * x + b) % q;
      if (lhs != rhs) return null;
      return point;
    } catch (_) {
      return null;
    }
  }

  static Uint8List encodeUncompressedPoint(pc.ECPoint point) {
    final encoded = point.getEncoded(false);
    if (encoded.length != 65 || encoded[0] != 0x04) {
      throw StateError('Unexpected SEC1 uncompressed point length');
    }
    return Uint8List.fromList(encoded);
  }

  static Uint8List hmacSha256(Uint8List key, Uint8List data) {
    final hmac = crypto.Hmac(crypto.sha256, key);
    return Uint8List.fromList(hmac.convert(data).bytes);
  }

  static Uint8List hkdfExtractSha256({
    required Uint8List salt,
    required Uint8List ikm,
  }) {
    final effectiveSalt = salt.isEmpty ? Uint8List(32) : salt;
    return hmacSha256(effectiveSalt, ikm);
  }

  static Uint8List hkdfExpandSha256({
    required Uint8List prk,
    required Uint8List info,
    required int length,
  }) {
    if (length <= 0 || length > 255 * 32) {
      throw ArgumentError.value(length, 'length', 'Invalid HKDF output length');
    }
    final out = BytesBuilder(copy: false);
    var previous = Uint8List(0);
    var counter = 1;
    while (out.length < length) {
      final blockInput = Uint8List(previous.length + info.length + 1)
        ..setRange(0, previous.length, previous)
        ..setRange(previous.length, previous.length + info.length, info)
        ..[previous.length + info.length] = counter;
      previous = hmacSha256(prk, blockInput);
      out.add(previous);
      counter++;
    }
    return Uint8List.sublistView(out.takeBytes(), 0, length);
  }

  /// Constant-time equality comparison for MAC tags and tokens.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static String base64UrlEncodeNoPad(Uint8List bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List? base64UrlDecodeSafe(String input, {int maxLength = 256}) {
    if (input.isEmpty || input.length > maxLength) return null;
    try {
      final normalized = base64Url.normalize(input);
      return Uint8List.fromList(base64Url.decode(normalized));
    } catch (_) {
      return null;
    }
  }

  static Uint8List hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'\s+'), '');
    if (clean.length.isOdd) {
      throw ArgumentError('Hex string must have even length');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static String bytesToHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static BigInt bytesToBigInt(Uint8List bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static Uint8List bigIntToFixedBytes(BigInt value, int length) {
    if (value.isNegative) {
      throw ArgumentError('Expected non-negative BigInt');
    }
    final out = Uint8List(length);
    var v = value;
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v = v >> 8;
    }
    if (v != BigInt.zero) {
      throw ArgumentError('BigInt does not fit in $length bytes');
    }
    return out;
  }
}
