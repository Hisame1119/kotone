import 'package:ytm_lyrics_ios/core/app_message.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/unison_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_community_service.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_crypto.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_identity_manager.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_identity_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/unison/unison_identity_store.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/unison_community_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/unison_attribution_footer.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';

class _InMemoryIdentityStore implements UnisonIdentityStore {
  UnisonKeyIdentity? identity;
  bool registered = false;
  bool throwOnLoad = false;
  int saveCalls = 0;

  @override
  Future<UnisonKeyIdentity?> loadIdentity() async {
    if (throwOnLoad) {
      throw StateError('Simulated keychain read failure');
    }
    return identity;
  }

  @override
  Future<void> saveIdentity(UnisonKeyIdentity next) async {
    saveCalls++;
    identity = next;
  }

  @override
  Future<bool> isKeyRegistered() async => registered;

  @override
  Future<void> setKeyRegistered(bool value) async {
    registered = value;
  }
}

class _AsyncStubHttpAdapter implements HttpClientAdapter {
  _AsyncStubHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

void main() {
  group('UnisonCrypto', () {
    test('canonicalJson sorts nested object keys deterministically', () {
      final result = UnisonCrypto.canonicalJson({
        'z': 1,
        'a': {
          'd': null,
          'b': true,
          'c': [3, 2, 1],
        },
      });
      expect(result, '{"a":{"b":true,"c":[3,2,1],"d":null},"z":1}');
    });

    test('generates P-256 keypair, signs raw IEEE P1363 64-byte signature, and verifies', () {
      final identity = UnisonCrypto.generateKeyIdentity();
      expect(identity.keyId, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(UnisonCrypto.isValidIdentity(identity), isTrue);
      expect(identity.publicKey['kty'], 'EC');
      expect(identity.publicKey['crv'], 'P-256');
      expect((identity.publicKey['x'] as String).contains('='), isFalse);
      expect((identity.publicKey['y'] as String).contains('='), isFalse);

      final signed = UnisonCrypto.signPayload(identity, {'vote': 1});
      final sigBytes = base64Decode(signed.signature);
      expect(sigBytes.length, 64);

      expect(
        UnisonCrypto.verifySignature(
          payload: signed.payload,
          signatureBase64: signed.signature,
          publicKeyJwk: signed.publicKey,
        ),
        isTrue,
      );

      final tampered = Map<String, dynamic>.from(signed.payload)..['vote'] = -1;
      expect(
        UnisonCrypto.verifySignature(
          payload: tampered,
          signatureBase64: signed.signature,
          publicKeyJwk: signed.publicKey,
        ),
        isFalse,
      );
    });

    test(
      'validates BetterLyrics export JSON and rejects mismatched keypairs',
      () {
        final identity = UnisonCrypto.generateKeyIdentity();
        final withCert = UnisonKeyIdentity(
          keyId: identity.keyId,
          publicKey: identity.publicKey,
          privateKey: identity.privateKey,
          createdAt: identity.createdAt,
          certificate: 'cert-abc-123',
        );
        final exported = jsonEncode(withCert.toExportJson());
        final imported = UnisonCrypto.parseAndValidateExportJson(exported);
        expect(imported.keyId, identity.keyId);
        expect(imported.certificate, 'cert-abc-123');

        final other = UnisonCrypto.generateKeyIdentity();
        final mismatchedPriv =
            Map<String, dynamic>.from(identity.toExportJson())
              ..['privateKey'] = {
                ...identity.privateKey,
                'd': other.privateKey['d'],
              };
        expect(
          () => UnisonCrypto.parseAndValidateExportJson(
            jsonEncode(mismatchedPriv),
          ),
          throwsA(isA<AppMessageException>()),
        );

        final badKeyId = Map<String, dynamic>.from(identity.toExportJson())
          ..['keyId'] = '0' * 64;
        expect(
          () => UnisonCrypto.parseAndValidateExportJson(jsonEncode(badKeyId)),
          throwsA(isA<AppMessageException>()),
        );
      },
    );
  });

  group('UnisonIdentityManager', () {
    test('deduplicates concurrent generation and guards stale registration updates', () async {
      final store = _InMemoryIdentityStore();
      final manager = UnisonIdentityManager(store: store);

      final results = await Future.wait([
        manager.getOrCreateIdentity(),
        manager.getOrCreateIdentity(),
        manager.getOrCreateIdentity(),
      ]);
      expect(results[0].keyId, results[1].keyId);
      expect(results[1].keyId, results[2].keyId);

      final originalKeyId = results[0].keyId;
      final replacement = UnisonCrypto.generateKeyIdentity();
      await manager.importIdentityJson(jsonEncode(replacement.toExportJson()));

      // 旧キー向けの遅延 markKeyRegistered が新キーを登録済みにしないこと
      await manager.markKeyRegistered(expectedKeyId: originalKeyId);
      expect(await manager.isKeyRegistered(), isFalse);

      await manager.markKeyRegistered(expectedKeyId: replacement.keyId);
      expect(await manager.isKeyRegistered(), isTrue);
    });

    test(
      'does not overwrite existing identity when storage read fails',
      () async {
        final store = _InMemoryIdentityStore();
        final existing = UnisonCrypto.generateKeyIdentity();
        store.identity = existing;
        store.throwOnLoad = true;
        final manager = UnisonIdentityManager(store: store);

        // 読み取り専用の getStoredKeyId は安全に null を返す
        expect(await manager.getStoredKeyId(), isNull);
        // 書き込み前提の getOrCreateIdentity は例外を伝え、既存鍵を上書きしない
        await expectLater(
          manager.getOrCreateIdentity(),
          throwsA(isA<StateError>()),
        );
        expect(store.saveCalls, 0);
        expect(store.identity?.keyId, existing.keyId);
      },
    );

    test('concurrent toggleVote and reportLyrics keep both states without locking vote button', () async {
      final store = _InMemoryIdentityStore();
      final voteGate = Completer<void>();
      final reportGate = Completer<void>();

      final dio = Dio()
        ..httpClientAdapter = _AsyncStubHttpAdapter((options) async {
          if (options.path.endsWith('/vote')) {
            await voteGate.future;
            return _jsonResponse({
              'success': true,
              'data': {'message': 'ok'},
            });
          }
          if (options.path.endsWith('/report')) {
            await reportGate.future;
            return _jsonResponse({
              'success': true,
              'data': {'message': 'reported'},
            }, statusCode: 201);
          }
          return _jsonResponse({'error': 'not found'}, statusCode: 404);
        });

      final container = ProviderContainer(
        overrides: [
          unisonIdentityStoreProvider.overrideWithValue(store),
          unisonCommunityServiceProvider.overrideWith((ref) {
            return UnisonCommunityService(
              dio: dio,
              identityManager: ref.watch(unisonIdentityManagerProvider),
              baseUrl: 'https://unison.test',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(unisonCommunityProvider.notifier);
      const attr = LyricsAttribution(
        providerName: 'Unison',
        providerUrl: 'https://unison.betterlyrics.org/',
        unisonLyricsId: 55,
        unisonScore: 4,
        unisonVoteCount: 4,
      );

      final voteFuture = notifier.toggleVote(
        lyricsId: 55,
        vote: 1,
        attribution: attr,
      );
      // 投票送信中（isSubmitting == true）に並行して報告を開始
      final reportFuture = notifier.reportLyrics(
        lyricsId: 55,
        reason: UnisonReportReason.badSync,
        attribution: attr,
      );

      // 投票が先に完了し、その後で報告が完了する順序を再現
      voteGate.complete();
      await voteFuture;
      reportGate.complete();
      await reportFuture;

      final finalVoteState = container
          .read(unisonCommunityProvider)
          .voteStateFor(55, attribution: attr);
      expect(finalVoteState.isSubmitting, isFalse);
      expect(finalVoteState.userVote, 1);
      expect(finalVoteState.score, 5);
      expect(finalVoteState.hasReported, isTrue);
    });
  });

  group('UnisonCommunityService & UnisonLyricsProvider', () {
    test('signs votes, handles PUBLIC_KEY_REQUIRED retry, removeVote, requestLyrics, and reportLyrics', () async {
      final store = _InMemoryIdentityStore();
      final manager = UnisonIdentityManager(store: store);
      final calls = <Map<String, dynamic>>[];
      var voteAttempts = 0;

      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter((options) {
          final body = options.data is Map
              ? Map<String, dynamic>.from(options.data as Map)
              : <String, dynamic>{};
          calls.add({
            'method': options.method,
            'path': options.path,
            'body': body,
            'headers': Map<String, dynamic>.from(options.headers),
          });

          if (options.path.endsWith('/lyrics/42/vote') &&
              options.method == 'POST') {
            voteAttempts++;
            final payload = Map<String, dynamic>.from(body['payload'] as Map);
            final signature = body['signature'] as String;
            final pub = body['publicKey'] as Map<String, dynamic>?;
            if (voteAttempts == 1) {
              expect(pub, isNotNull);
              expect(
                UnisonCrypto.verifySignature(
                  payload: payload,
                  signatureBase64: signature,
                  publicKeyJwk: pub!,
                ),
                isTrue,
              );
              return _jsonResponse({
                'success': true,
                'data': {'message': 'Vote recorded'},
              });
            }
            if (voteAttempts == 2) {
              // 既に登録済みフラグなので最初は publicKey なし → PUBLIC_KEY_REQUIRED を返して自動再送を検証
              expect(pub, isNull);
              return _jsonResponse({
                'error': 'Public key required',
                'code': 'PUBLIC_KEY_REQUIRED',
              }, statusCode: 400);
            }
            // 3 回目は再送なので publicKey 付きかつ新しい nonce
            expect(pub, isNotNull);
            expect(
              UnisonCrypto.verifySignature(
                payload: payload,
                signatureBase64: signature,
                publicKeyJwk: pub!,
              ),
              isTrue,
            );
            return _jsonResponse({
              'success': true,
              'data': {'message': 'Vote recorded'},
            });
          }

          if (options.path.endsWith('/lyrics/42/vote') &&
              options.method == 'DELETE') {
            return _jsonResponse({
              'success': true,
              'data': {'message': 'Vote removed'},
            });
          }

          if (options.path.endsWith('/requests') && options.method == 'POST') {
            final payload = Map<String, dynamic>.from(body['payload'] as Map);
            expect(payload['videoId'], 'dQw4w9WgXcQ');
            expect(payload['song'], 'Never Gonna Give You Up');
            expect(payload['artist'], 'Rick Astley');
            return _jsonResponse({
              'success': true,
              'data': {'status': 'created', 'requestCount': 3},
            }, statusCode: 201);
          }

          if (options.path.endsWith('/lyrics/42/report') &&
              options.method == 'POST') {
            final payload = Map<String, dynamic>.from(body['payload'] as Map);
            expect(payload['reason'], 'bad_sync');
            expect(payload['details'], '2秒ずれています');
            return _jsonResponse({
              'success': true,
              'data': {'message': 'Report submitted'},
            }, statusCode: 201);
          }

          return _jsonResponse({'error': 'not found'}, statusCode: 404);
        });

      final service = UnisonCommunityService(
        dio: dio,
        identityManager: manager,
        baseUrl: 'https://unison.test',
      );

      final firstVote = await service.castVote(lyricsId: 42, vote: 1);
      expect(firstVote.success, isTrue);
      expect(await manager.isKeyRegistered(), isTrue);

      final secondVote = await service.castVote(lyricsId: 42, vote: -1);
      expect(secondVote.success, isTrue);
      expect(voteAttempts, 3);
      expect(
        (calls[1]['body']['payload'] as Map)['nonce'],
        isNot((calls[2]['body']['payload'] as Map)['nonce']),
      );

      final removed = await service.removeVote(lyricsId: 42);
      expect(removed.success, isTrue);

      final requested = await service.requestLyrics(
        videoId: 'dQw4w9WgXcQ',
        song: 'Never Gonna Give You Up',
        artist: 'Rick Astley',
        thumbnailUrl: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
      );
      expect(requested.success, isTrue);
      expect(requested.status, UnisonRequestStatus.created);
      expect(requested.requestCount, 3);

      final reported = await service.reportLyrics(
        lyricsId: 42,
        reason: UnisonReportReason.badSync,
        details: '2秒ずれています',
      );
      expect(reported.success, isTrue);
    });

    test(
      'UnisonLyricsProvider attaches X-Key-ID and parses vote metadata',
      () async {
        final identity = UnisonCrypto.generateKeyIdentity();
        String? capturedKeyHeader;

        final dio = Dio()
          ..httpClientAdapter = _StubHttpAdapter((options) {
            capturedKeyHeader = options.headers['X-Key-ID'] as String?;
            return _jsonResponse({
              'success': true,
              'data': {
                'id': 777,
                'videoId': 'vid_unison_1',
                'song': 'GHOST',
                'artist': '星街すいせい',
                'lyrics': '[00:01.00]この声が聞こえてる？\n',
                'format': 'lrc',
                'syncType': 'linesync',
                'score': 18,
                'voteCount': 20,
                'userVote': 1,
                'confidence': 'high',
                'submitter': {'displayName': 'CuratorA', 'keyId': 'a' * 64},
              },
            });
          });

        final provider = UnisonLyricsProvider(
          dio: dio,
          baseUrl: 'https://unison.test',
          keyIdResolver: () async => identity.keyId,
        );

        final doc = await provider.fetchLyrics(
          const LyricsQuery(
            videoId: 'vid_unison_1',
            title: 'GHOST',
            artist: '星街すいせい',
          ),
        );

        expect(capturedKeyHeader, identity.keyId);
        expect(doc, isNotNull);
        expect(doc!.attribution?.unisonLyricsId, 777);
        expect(doc.attribution?.unisonScore, 18);
        expect(doc.attribution?.unisonVoteCount, 20);
        expect(doc.attribution?.unisonUserVote, 1);
        expect(
          doc.attribution?.songPageUrl,
          'https://unison.betterlyrics.org/song/vid_unison_1',
        );
      },
    );
  });

  group('UI integration', () {
    test(
      'Unison credit links to /song/<videoId>, other providers unchanged',
      () {
        const unisonLegacy = LyricsAttribution(
          providerName: 'Unison',
          providerUrl: 'https://unison.betterlyrics.org/',
          songPageUrl: 'https://unison.betterlyrics.org/lyrics/777',
          submitterKeyId: 'key_1',
        );
        // 保存済みの旧リンクでも、表示時は /song/<videoId> を開く。
        expect(
          unisonLegacy.creditUrl(videoId: 'abc_123'),
          'https://unison.betterlyrics.org/song/abc_123',
        );
        expect(
          unisonLegacy.creditUrl(),
          'https://unison.betterlyrics.org/lyrics/777',
        );
        expect(
          unisonLegacy.submitterProfileUrl,
          'https://unison.betterlyrics.org/curator/key_1',
        );
        const lrclib = LyricsAttribution(
          providerName: 'LRCLIB',
          providerUrl: 'https://lrclib.net/',
        );
        expect(lrclib.creditUrl(videoId: 'abc_123'), 'https://lrclib.net/');
        const lrchub = LyricsAttribution(
          providerName: 'LRCHub',
          providerUrl: 'https://lrchub.example/',
          songPageUrl: 'https://lrchub.example/lyrics?record_id=1',
        );
        expect(
          lrchub.creditUrl(videoId: 'abc_123'),
          'https://lrchub.example/lyrics?record_id=1',
        );
      },
    );

    testWidgets(
      'UnisonAttributionFooter reads "Lyrics from Unison" only for Unison',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: ListView(
                children: const [
                  UnisonAttributionFooter(
                    source: LyricsProviderType.unison,
                    videoId: 'abc_123',
                    attribution: LyricsAttribution(
                      providerName: 'Unison',
                      providerUrl: 'https://unison.betterlyrics.org/',
                      submitterDisplayName: 'CuratorA',
                      submitterKeyId: 'key_1',
                    ),
                  ),
                  UnisonAttributionFooter(
                    source: LyricsProviderType.lrclib,
                    videoId: 'abc_123',
                    attribution: LyricsAttribution(
                      providerName: 'LRCLIB',
                      providerUrl: 'https://lrclib.net/',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        expect(find.text('Lyrics from'), findsOneWidget);
        expect(find.text('Lyrics provided by'), findsOneWidget);
        expect(find.text('Unison'), findsOneWidget);
        expect(find.text('CuratorA'), findsOneWidget);
        expect(find.byKey(const Key('footer_provider_link')), findsNWidgets(2));
      },
    );

    testWidgets(
      'UnisonAttributionFooter shows score and triggers report and request callbacks',
      (tester) async {
        var reportTapped = 0;
        var requestTapped = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: ListView(
                children: [
                  UnisonAttributionFooter(
                    source: LyricsProviderType.unison,
                    attribution: const LyricsAttribution(
                      providerName: 'Unison',
                      providerUrl: 'https://unison.betterlyrics.org/',
                      unisonLyricsId: 99,
                      unisonScore: 12,
                    ),
                    score: 12,
                    onReport: () => reportTapped++,
                  ),
                  UnisonAttributionFooter(
                    source: LyricsProviderType.lrclib,
                    attribution: const LyricsAttribution(
                      providerName: 'LRCLIB',
                      providerUrl: 'https://lrclib.net/',
                    ),
                    canRequestLyrics: true,
                    onRequestLyrics: () => requestTapped++,
                  ),
                ],
              ),
            ),
          ),
        );

        // 投票ボタンはヘッダーへ移り、フッターはスコアと報告のみ。
        expect(find.text('スコア 12'), findsOneWidget);
        expect(find.byKey(const Key('footer_unison_score')), findsOneWidget);
        await tester.tap(find.byKey(const Key('footer_unison_report_btn')));
        await tester.tap(find.byKey(const Key('footer_unison_request_btn')));
        await tester.pump();

        expect(reportTapped, 1);
        expect(requestTapped, 1);
      },
    );

    testWidgets(
      'UnisonAttributionFooter renders without overflow at 360px phone width',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                children: [
                  UnisonAttributionFooter(
                    source: LyricsProviderType.unison,
                    attribution: const LyricsAttribution(
                      providerName: 'Unison',
                      providerUrl: 'https://unison.betterlyrics.org/',
                      submitterDisplayName: 'CuratorVeryLongDisplayName',
                      unisonLyricsId: 99,
                      unisonScore: 1234,
                    ),
                    score: 1234,
                    onReport: () {},
                  ),
                  UnisonAttributionFooter(
                    source: LyricsProviderType.lrclib,
                    attribution: const LyricsAttribution(
                      providerName: 'LRCLIB',
                      providerUrl: 'https://lrclib.net/',
                    ),
                    canRequestLyrics: true,
                    onRequestLyrics: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('footer_unison_request_btn')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Unison settings page exports and imports BetterLyrics Unison ID',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final store = _InMemoryIdentityStore();
        final importedTarget = UnisonCrypto.generateKeyIdentity();
        final importedJson = jsonEncode(importedTarget.toExportJson());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [unisonIdentityStoreProvider.overrideWithValue(store)],
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: const Scaffold(body: ConnectionsSettingsPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('settings_unison_export_btn')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // エクスポートで自動生成＆ダイアログ表示
        await tester.tap(find.byKey(const Key('settings_unison_export_btn')));
        await tester.pumpAndSettle();
        expect(find.text('BetterLyrics / Unison ID エクスポート'), findsOneWidget);
        expect(store.identity, isNotNull);
        await tester.tap(find.text('閉じる'));
        await tester.pumpAndSettle();

        // インポートで別 ID に差し替え
        await tester.tap(find.byKey(const Key('settings_unison_import_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('settings_unison_import_field')),
          importedJson,
        );
        await tester.tap(
          find.byKey(const Key('settings_unison_import_confirm_btn')),
        );
        await tester.pumpAndSettle();

        expect(store.identity?.keyId, importedTarget.keyId);
        expect(find.text(importedTarget.shortKeyId), findsOneWidget);
      },
    );
  });
}
