import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/ios_discord_crypto.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/domain/ios_discord_relay_models.dart';

String _hex(Uint8List bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

Uint8List _fromHex(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

Uint8List _sha256(Uint8List data) =>
    Uint8List.fromList(crypto.sha256.convert(data).bytes);

Uint8List _computeServerB({
  required String sessionCode,
  required String pin,
  required Uint8List salt,
  required Uint8List bBytes,
}) {
  final inner = Uint8List.fromList(
    crypto.sha512
        .convert(utf8.encode('kotone-discord-pair-v1:$sessionCode:$pin'))
        .bytes,
  );
  final xInput = Uint8List(salt.length + inner.length)
    ..setRange(0, salt.length, salt)
    ..setRange(salt.length, salt.length + inner.length, inner);
  final x = IosDiscordCrypto.bytesToBigInt(
    Uint8List.fromList(crypto.sha512.convert(xInput).bytes),
  );
  final v = IosDiscordCrypto.groupG.modPow(x, IosDiscordCrypto.groupN);
  final b = IosDiscordCrypto.bytesToBigInt(bBytes);
  final kv = (IosDiscordCrypto.groupK * v) % IosDiscordCrypto.groupN;
  final gb = IosDiscordCrypto.groupG.modPow(b, IosDiscordCrypto.groupN);
  final bPub = (kv + gb) % IosDiscordCrypto.groupN;
  return IosDiscordCrypto.pad384(bPub);
}

void main() {
  group('Kotone SRP-6a-3072-SHA512 + ChaCha20-Poly1305 shared vectors', () {
    // Locked byte-for-byte against `pc/src/ios_presence.rs:1245-1255`.
    const sessionCode = 'AB23';
    const pin = 'CD45';
    final salt = Uint8List.fromList(List<int>.filled(16, 0x11));
    final bBytes = Uint8List.fromList(List<int>.filled(32, 0x22));
    final aBytes = Uint8List.fromList(List<int>.filled(32, 0x33));
    final wrapNonce = Uint8List.fromList(List<int>.filled(12, 0x44));
    const pcHostId = '11111111-1111-4111-8111-111111111111';
    const pairId = '22222222-2222-4222-8222-222222222222';
    const phoneToken = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    const seq = 1766700000001;
    const payloadJson =
        '{"v":1,"active":true,"title":"Night Dancer","artist":"imase","album":"BONSAI","artwork_url":"https://lh3.googleusercontent.com/cover=w544-h544","position_ms":42000,"duration_ms":210000}';

    const expectedSha256K =
        '71c31d8f1b21f90668b67850a1aab87bbd8962c6f539e986d3fdad57ab020f5e';
    const expectedSha256B =
        'd4e756dc4a5a06f07ecdc7b7f8da3f82bfc602a43d89c44b3870f1985c29201b';
    const expectedSha256A =
        'da540d4708d56eb2b124d9de2065dccb02234007dba0a790248023f233520b64';
    const expectedM1 =
        '08e1696fd7ec8571aa7122686f5dfba3c65380cbbddfa775a3a7a30eddd74cb6';
    const expectedWrapKey =
        'c29492744fbc1f23e4cf3a68606e56ee3970b123215406f3e0934d46d3c4dfb1';
    const expectedE2eeKey =
        'd26db6e0cab1b32776176422546306f0c304d1000ca83cb313fc50af1cea0596';
    const expectedM2 =
        '12a00270267145896af0d2614a52f3218c69c9d9fa4cd034ebfc74f51cf5f8db';
    const expectedWrapCt =
        '733062b84362bf3bf955b136831dfac1d13f7edd3c27ee565f799a6b23e5fda7'
        '6592ad7c487a786a17dbc24e30561dbd8b5f532d788006a7c05b7991ccd0b5cd'
        '6f03b81d28dcaaaefd2a26c66de3540ac4e1e210fc44d620d6441b671d8ab785'
        'c9c9685cd09bf70ca1b4f0957f598cfa9fd6f0aa9ce7c4bd0007d9c6dd948d6d'
        '2b68bba8ec327a3c922a81bf6a8b45200f19888d08f960bf78c027db9ae6760e'
        '744be6eb40a65cdcb729321d0b435e8436d3';
    const expectedPresenceCt =
        '7cb25e043f319da29a3a8f3d95c520eafa72d611ca6259f562c6b6203b447fb1'
        'df7d4fcb136845161795b0c39c5f7d8dd07441af5d03bc86622c599c638b7ac5'
        'dee49bad9231d8bb752f73a4844d1a73569b9f7314200277eba2abfcad06978b'
        'bcf4a26022c34c51089c37000254eed077cfe2f3a2b234b3e7ccf441b6faa209'
        'a226b507766d5506a4d12dd7a8e23dea25fc60453e8c333d4a331e2f99f4cf91'
        'cbac6c102d04592a1f7c394056fcedf86df3ecf0f39ff08610b6cbf8b2dc4e52'
        '009883ae895ff9e9c7';

    test('matches Rust PC test vectors byte-for-byte', () {
      expect(
        _hex(_sha256(IosDiscordCrypto.pad384(IosDiscordCrypto.groupK))),
        expectedSha256K,
      );

      final bPubPad = _computeServerB(
        sessionCode: sessionCode,
        pin: pin,
        salt: salt,
        bBytes: bBytes,
      );
      expect(_hex(_sha256(bPubPad)), expectedSha256B);

      final srp = IosDiscordCrypto.srpClientBegin(
        sessionCode: sessionCode,
        pin: pin,
        salt: salt,
        bPubPad: bPubPad,
        aBytesOverride: aBytes,
      );
      expect(srp, isNotNull);
      expect(_hex(_sha256(srp!.aPad)), expectedSha256A);
      expect(_hex(srp.m1), expectedM1);
      expect(_hex(srp.wrapKey), expectedWrapKey);
      expect(_hex(srp.e2eeKey), expectedE2eeKey);

      final unwrapped = IosDiscordCrypto.verifyAndUnwrapCredentials(
        session: srp,
        m2: _fromHex(expectedM2),
        wrapNonce: wrapNonce,
        wrapCt: _fromHex(expectedWrapCt),
      );
      expect(unwrapped, isNotNull);
      expect(unwrapped!['pc_host_id'], pcHostId);
      expect(unwrapped['pair_id'], pairId);
      expect(unwrapped['phone_token'], phoneToken);

      final payload = const IosDiscordPresencePayload(
        active: true,
        title: 'Night Dancer',
        artist: 'imase',
        album: 'BONSAI',
        artworkUrl: 'https://lh3.googleusercontent.com/cover=w544-h544',
        positionMs: 42000,
        durationMs: 210000,
      );
      final encodedJson = jsonEncode(payload.toWireJson());
      expect(encodedJson, payloadJson);

      final enc = IosDiscordCrypto.encryptPresence(
        e2eeKey: srp.e2eeKey,
        pcHostId: pcHostId,
        pairId: pairId,
        seq: seq,
        plaintextUtf8: Uint8List.fromList(utf8.encode(encodedJson)),
      );
      expect(_hex(enc.ct), expectedPresenceCt);
      expect(enc.nonce.length, 12);
      expect(enc.nonce.sublist(0, 4), [0, 0, 0, 0]);
    });

    test('rejects invalid SRP inputs, wrong PIN, and tampered M2/wrapCt', () {
      final bPubPad = _computeServerB(
        sessionCode: sessionCode,
        pin: pin,
        salt: salt,
        bBytes: bBytes,
      );

      // B == 0
      expect(
        IosDiscordCrypto.srpClientBegin(
          sessionCode: sessionCode,
          pin: pin,
          salt: salt,
          bPubPad: Uint8List(384),
          aBytesOverride: aBytes,
        ),
        isNull,
      );

      // B == N
      expect(
        IosDiscordCrypto.srpClientBegin(
          sessionCode: sessionCode,
          pin: pin,
          salt: salt,
          bPubPad: IosDiscordCrypto.pad384(IosDiscordCrypto.groupN),
          aBytesOverride: aBytes,
        ),
        isNull,
      );

      // Wrong B length / salt length
      expect(
        IosDiscordCrypto.srpClientBegin(
          sessionCode: sessionCode,
          pin: pin,
          salt: Uint8List(15),
          bPubPad: bPubPad,
          aBytesOverride: aBytes,
        ),
        isNull,
      );
      expect(
        IosDiscordCrypto.srpClientBegin(
          sessionCode: sessionCode,
          pin: pin,
          salt: salt,
          bPubPad: Uint8List(383),
          aBytesOverride: aBytes,
        ),
        isNull,
      );

      // Wrong PIN produces wrong M1 and fails M2 verification
      final wrongPinSrp = IosDiscordCrypto.srpClientBegin(
        sessionCode: sessionCode,
        pin: 'ZZ99',
        salt: salt,
        bPubPad: bPubPad,
        aBytesOverride: aBytes,
      )!;
      expect(_hex(wrongPinSrp.m1), isNot(expectedM1));
      expect(
        IosDiscordCrypto.verifyAndUnwrapCredentials(
          session: wrongPinSrp,
          m2: _fromHex(expectedM2),
          wrapNonce: wrapNonce,
          wrapCt: _fromHex(expectedWrapCt),
        ),
        isNull,
      );

      // Tampered M2 rejected before decryption
      final validSrp = IosDiscordCrypto.srpClientBegin(
        sessionCode: sessionCode,
        pin: pin,
        salt: salt,
        bPubPad: bPubPad,
        aBytesOverride: aBytes,
      )!;
      final badM2 = _fromHex(expectedM2);
      badM2[0] ^= 0x01;
      expect(
        IosDiscordCrypto.verifyAndUnwrapCredentials(
          session: validSrp,
          m2: badM2,
          wrapNonce: wrapNonce,
          wrapCt: _fromHex(expectedWrapCt),
        ),
        isNull,
      );

      // Tampered wrapCt rejected
      final badCt = _fromHex(expectedWrapCt);
      badCt[0] ^= 0x01;
      expect(
        IosDiscordCrypto.verifyAndUnwrapCredentials(
          session: validSrp,
          m2: _fromHex(expectedM2),
          wrapNonce: wrapNonce,
          wrapCt: badCt,
        ),
        isNull,
      );

      // seq <= 0 and oversized plaintext rejected
      expect(() => IosDiscordCrypto.presenceNonce(0), throwsArgumentError);
      expect(
        () => IosDiscordCrypto.encryptPresence(
          e2eeKey: validSrp.e2eeKey,
          pcHostId: pcHostId,
          pairId: pairId,
          seq: 1,
          plaintextUtf8: Uint8List(IosDiscordCrypto.maxPlaintextBytes + 1),
        ),
        throwsArgumentError,
      );
    });
  });

  group('Pairing code, deep link, and relay URL validation', () {
    test('normalizes valid pairing codes and rejects ambiguous/short ones', () {
      final parsed = IosDiscordPairingCode.tryParse(' ab23 - cd45 ');
      expect(parsed, isNotNull);
      expect(parsed!.sessionCode, 'AB23');
      expect(parsed.pin, 'CD45');
      expect(parsed.formatted, 'AB23-CD45');

      // Ambiguous chars (0, 1, I, L, O) rejected
      expect(IosDiscordPairingCode.tryParse('AB03-CD45'), isNull);
      expect(IosDiscordPairingCode.tryParse('AB13-CD45'), isNull);
      expect(IosDiscordPairingCode.tryParse('ABI3-CD45'), isNull);
      expect(IosDiscordPairingCode.tryParse('ABL3-CD45'), isNull);
      expect(IosDiscordPairingCode.tryParse('ABO3-CD45'), isNull);
      expect(IosDiscordPairingCode.tryParse('AB23-CD4'), isNull);
    });

    test('parses kotone://app/discord-pair?c=XXXX-XXXX strictly', () {
      final link = IosDiscordPairDeepLink.tryParse(
        'kotone://app/discord-pair?c=ab23-cd45',
      );
      expect(link, isNotNull);
      expect(link!.code.formatted, 'AB23-CD45');

      expect(
        IosDiscordPairDeepLink.tryParse(
          'https://example.com/discord-pair?c=AB23-CD45',
        ),
        isNull,
      );
      expect(
        IosDiscordPairDeepLink.tryParse('kotone://app/tv-login?c=AB23-CD45'),
        isNull,
      );
      expect(
        IosDiscordPairDeepLink.tryParse('kotone://app/discord-pair?c=INVALID'),
        isNull,
      );
      expect(
        IosDiscordPairDeepLink.tryParse('kotone://app/discord-pair'),
        isNull,
      );
    });

    test('allows https and loopback http relay URLs only', () {
      expect(
        IosDiscordRelayConfig.isAllowedRelayUrl(
          'https://presence.kotone.hisameria.com',
        ),
        isTrue,
      );
      expect(
        IosDiscordRelayConfig.isAllowedRelayUrl('http://127.0.0.1:8787'),
        isTrue,
      );
      expect(
        IosDiscordRelayConfig.isAllowedRelayUrl('http://localhost:8787'),
        isTrue,
      );
      expect(
        IosDiscordRelayConfig.isAllowedRelayUrl('http://example.com'),
        isFalse,
      );
      expect(IosDiscordRelayConfig.isAllowedRelayUrl(''), isFalse);
    });
  });
}
