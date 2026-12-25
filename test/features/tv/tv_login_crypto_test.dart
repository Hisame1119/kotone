import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/tv/auth/tv_login_crypto.dart';

void main() {
  group('TvLoginCrypto RFC 9382 Appendix B test vectors (P256-SHA256-HKDF-HMAC)', () {
    final vectors =
        <
          ({
            String name,
            String idA,
            String idB,
            String wHex,
            String xHex,
            String pAHex,
            String yHex,
            String pBHex,
            String kHex,
            String ttHex,
            String keHex,
            String kaHex,
            String kcAHex,
            String kcBHex,
            String cAHex,
            String cBHex,
          })
        >[
          (
            name: "A='server', B='client'",
            idA: 'server',
            idB: 'client',
            wHex: '2ee57912099d31560b3a44b1184b9b4866e904c49d12ac5042c97dca461b1a5f',
            xHex: '43dd0fd7215bdcb482879fca3220c6a968e66d70b1356cac18bb26c84a78d729',
            pAHex:
                '04a56fa807caaa53a4d28dbb9853b9815c61a411118a6fe516a8798434751470'
                'f9010153ac33d0d5f2047ffdb1a3e42c9b4e6be662766e1eeb4116988ede5f912c',
            yHex: 'dcb60106f276b02606d8ef0a328c02e4b629f84f89786af5befb0bc75b6e66be',
            pBHex:
                '0406557e482bd03097ad0cbaa5df82115460d951e3451962f1eaf4367a420676'
                'd09857ccbc522686c83d1852abfa8ed6e4a1155cf8f1543ceca528afb591a1e0b7',
            kHex:
                '0412af7e89717850671913e6b469ace67bd90a4df8ce45c2af19010175e37eed'
                '69f75897996d539356e2fa6a406d528501f907e04d97515fbe83db277b715d3325',
            ttHex:
                '06000000000000007365727665720600000000000000636c69656e7441000000'
                '0000000004a56fa807caaa53a4d28dbb9853b9815c61a411118a6fe516a87984'
                '34751470f9010153ac33d0d5f2047ffdb1a3e42c9b4e6be662766e1eeb411698'
                '8ede5f912c41000000000000000406557e482bd03097ad0cbaa5df82115460d9'
                '51e3451962f1eaf4367a420676d09857ccbc522686c83d1852abfa8ed6e4a115'
                '5cf8f1543ceca528afb591a1e0b741000000000000000412af7e897178506719'
                '13e6b469ace67bd90a4df8ce45c2af19010175e37eed69f75897996d539356e2'
                'fa6a406d528501f907e04d97515fbe83db277b715d332520000000000000002e'
                'e57912099d31560b3a44b1184b9b4866e904c49d12ac5042c97dca461b1a5f',
            keHex: '0e0672dc86f8e45565d338b0540abe69',
            kaHex: '15bdf72e2b35b5c9e5663168e960a91b',
            kcAHex: '00c12546835755c86d8c0db7851ae86f',
            kcBHex: 'a9fa3406c3b781b93d804485430ca27a',
            cAHex: '58ad4aa88e0b60d5061eb6b5dd93e80d9c4f00d127c65b3b35b1b5281fee38f0',
            cBHex: 'd3e2e547f1ae04f2dbdbf0fc4b79f8ecff2dff314b5d32fe9fcef2fb26dc459b',
          ),
          (
            name: "A='', B='client'",
            idA: '',
            idB: 'client',
            wHex: '0548d8729f730589e579b0475a582c1608138ddf7054b73b5381c7e883e2efae',
            xHex: '403abbe3b1b4b9ba17e3032849759d723939a27a27b9d921c500edde18ed654b',
            pAHex:
                '04a897b769e681c62ac1c2357319a3d363f610839c4477720d24cbe32f5fd8'
                '5f44fb92ba966578c1b712be6962498834078262caa5b441ecfa9d4a9485720e918a',
            yHex: '903023b6598908936ea7c929bd761af6039577a9c3f9581064187c3049d87065',
            pBHex:
                '04e0f816fd1c35e22065d5556215c097e799390d16661c386e0ecc84593974'
                'a61b881a8c82327687d0501862970c64565560cb5671f696048050ca66ca5f8cc7fc',
            kHex:
                '048f83ec9f6e4f87cc6f9dc740bdc2769725f923364f01c84148c049a39a735e'
                'bda82eac03e00112fd6a5710682767cff5361f7e819e53d8d3c3a2922e0d837aa6',
            ttHex:
                '00000000000000000600000000000000636c69656e74410000000000000004a8'
                '97b769e681c62ac1c2357319a3d363f610839c4477720d24cbe32f5fd85f44fb'
                '92ba966578c1b712be6962498834078262caa5b441ecfa9d4a9485720e918a41'
                '0000000000000004e0f816fd1c35e22065d5556215c097e799390d16661c386e'
                '0ecc84593974a61b881a8c82327687d0501862970c64565560cb5671f6960480'
                '50ca66ca5f8cc7fc4100000000000000048f83ec9f6e4f87cc6f9dc740bdc276'
                '9725f923364f01c84148c049a39a735ebda82eac03e00112fd6a5710682767cf'
                'f5361f7e819e53d8d3c3a2922e0d837aa620000000000000000548d8729f7305'
                '89e579b0475a582c1608138ddf7054b73b5381c7e883e2efae',
            keHex: '642f05c473c2cd79909f9a841e2f30a7',
            kaHex: '0bf89b18180af97353ba198789c2b963',
            kcAHex: 'c6be376fc7cd1301fd0a13adf3e7bffd',
            kcBHex: 'b7243f4ae60440a49b3f8cab3c1fba07',
            cAHex: '47d29e6666af1b7dd450d571233085d7a9866e4d49d2645e2df975489521232b',
            cBHex: '3313c5cefc361d27fb16847a91c2a73b766ffa90a4839122a9b70a2f6bd1d6df',
          ),
        ];

    for (final v in vectors) {
      test('matches RFC 9382 vector (${v.name})', () {
        final w = TvLoginCrypto.bytesToBigInt(TvLoginCrypto.hexToBytes(v.wHex));
        final x = TvLoginCrypto.bytesToBigInt(TvLoginCrypto.hexToBytes(v.xHex));
        final y = TvLoginCrypto.bytesToBigInt(TvLoginCrypto.hexToBytes(v.yHex));

        final pA = TvLoginCrypto.computePhoneShare(x: x, w: w);
        final pB = TvLoginCrypto.computeTvShare(y: y, w: w);
        expect(TvLoginCrypto.bytesToHex(pA), v.pAHex);
        expect(TvLoginCrypto.bytesToHex(pB), v.pBHex);

        final kFromA = TvLoginCrypto.computeSharedSecretAsPhone(
          x: x,
          w: w,
          pBBytes: pB,
        )!;
        final kFromB = TvLoginCrypto.computeSharedSecretAsTv(
          y: y,
          w: w,
          pABytes: pA,
        )!;
        expect(TvLoginCrypto.bytesToHex(kFromA), v.kHex);
        expect(TvLoginCrypto.bytesToHex(kFromB), v.kHex);

        final keys = TvLoginCrypto.deriveSessionKeys(
          idA: Uint8List.fromList(utf8.encode(v.idA)),
          idB: Uint8List.fromList(utf8.encode(v.idB)),
          pA: pA,
          pB: pB,
          kBytes: kFromA,
          w: w,
          aad: Uint8List(0),
        );

        expect(TvLoginCrypto.bytesToHex(keys.transcript), v.ttHex);
        expect(TvLoginCrypto.bytesToHex(keys.ke), v.keHex);
        expect(TvLoginCrypto.bytesToHex(keys.ka), v.kaHex);
        expect(TvLoginCrypto.bytesToHex(keys.kcA), v.kcAHex);
        expect(TvLoginCrypto.bytesToHex(keys.kcB), v.kcBHex);
        expect(TvLoginCrypto.bytesToHex(keys.confirmA), v.cAHex);
        expect(TvLoginCrypto.bytesToHex(keys.confirmB), v.cBHex);
        expect(keys.encryptionKey.length, 32);
      });
    }
  });

  group('TvLoginCrypto AES-256-GCM and point validation', () {
    test('encrypts and decrypts payload with AAD and rejects tampering', () {
      final key = TvLoginCrypto.randomBytes(32);
      final aad = tvLoginAad('session_abc_12345678');
      final plaintext = Uint8List.fromList(
        utf8.encode('{"rawCookie":"SAPISID=abc123; SID=def456"}'),
      );

      final encrypted = TvLoginCrypto.encryptAes256Gcm(
        key: key,
        plaintext: plaintext,
        aad: aad,
      );
      expect(encrypted.nonce.length, 12);

      final decrypted = TvLoginCrypto.decryptAes256Gcm(
        key: key,
        nonce: encrypted.nonce,
        ciphertext: encrypted.ciphertext,
        aad: aad,
      );
      expect(decrypted, orderedEquals(plaintext));

      // Tampered ciphertext must fail authentication.
      final tampered = Uint8List.fromList(encrypted.ciphertext);
      tampered[0] ^= 0x01;
      expect(
        TvLoginCrypto.decryptAes256Gcm(
          key: key,
          nonce: encrypted.nonce,
          ciphertext: tampered,
          aad: aad,
        ),
        isNull,
      );

      // Wrong AAD must fail authentication.
      expect(
        TvLoginCrypto.decryptAes256Gcm(
          key: key,
          nonce: encrypted.nonce,
          ciphertext: encrypted.ciphertext,
          aad: tvLoginAad('different_session_999'),
        ),
        isNull,
      );
    });

    test('rejects invalid EC points', () {
      expect(
        TvLoginCrypto.decodeAndValidateUncompressedPoint(Uint8List(65)),
        isNull,
      );
      final bad = Uint8List(65)..[0] = 0x04;
      expect(TvLoginCrypto.decodeAndValidateUncompressedPoint(bad), isNull);
    });

    test(
      'domain-separated encryption key differs from Ke and depends on context',
      () {
        final salt = TvLoginCrypto.randomBytes(16);
        final w = TvLoginCrypto.derivePasswordScalar(pin: '123456', salt: salt);
        final x = TvLoginCrypto.generateScalar();
        final y = TvLoginCrypto.generateScalar();
        final pA = TvLoginCrypto.computePhoneShare(x: x, w: w);
        final pB = TvLoginCrypto.computeTvShare(y: y, w: w);
        final k = TvLoginCrypto.computeSharedSecretAsPhone(
          x: x,
          w: w,
          pBBytes: pB,
        )!;
        final k1 = TvLoginCrypto.deriveSessionKeys(
          idA: Uint8List.fromList(utf8.encode(tvLoginPhoneIdentity())),
          idB: Uint8List.fromList(utf8.encode(tvLoginTvIdentity('sess_1'))),
          pA: pA,
          pB: pB,
          kBytes: k,
          w: w,
          aad: tvLoginAad('sess_1'),
          encryptionContextId: 'sess_1',
        );
        final k2 = TvLoginCrypto.deriveSessionKeys(
          idA: Uint8List.fromList(utf8.encode(tvLoginPhoneIdentity())),
          idB: Uint8List.fromList(utf8.encode(tvLoginTvIdentity('sess_2'))),
          pA: pA,
          pB: pB,
          kBytes: k,
          w: w,
          aad: tvLoginAad('sess_2'),
          encryptionContextId: 'sess_2',
        );
        expect(k1.encryptionKey.length, 32);
        expect(k1.encryptionKey, isNot(equals(k2.encryptionKey)));
      },
    );
  });
}
