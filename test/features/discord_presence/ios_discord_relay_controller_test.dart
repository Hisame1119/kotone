import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/ios_discord_credential_store.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/ios_discord_crypto.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/ios_discord_relay_client.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/domain/discord_presence_models.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/domain/ios_discord_relay_models.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/discord_presence_provider.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/ios_discord_relay_provider.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/widgets/discord_presence_host.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

Uint8List _fromHex(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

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
  return IosDiscordCrypto.pad384((kv + gb) % IosDiscordCrypto.groupN);
}

class _PublishedEnvelope {
  const _PublishedEnvelope({
    required this.pcHostId,
    required this.pairId,
    required this.seq,
    required this.nonce,
    required this.ct,
  });

  final String pcHostId;
  final String pairId;
  final int seq;
  final Uint8List nonce;
  final Uint8List ct;

  Map<String, dynamic> decrypt(Uint8List e2eeKey) {
    final aad = Uint8List.fromList(
      utf8.encode('kotone-discord-presence-v1|$pcHostId|$pairId|$seq'),
    );
    final cipher = pc.ChaCha20Poly1305(pc.ChaCha7539Engine(), pc.Poly1305())
      ..init(
        false,
        pc.AEADParameters(pc.KeyParameter(e2eeKey), 128, nonce, aad),
      );
    final out = Uint8List(cipher.getOutputSize(ct.length));
    final len = cipher.processBytes(ct, 0, ct.length, out, 0);
    final finalLen = cipher.doFinal(out, len);
    return Map<String, dynamic>.from(
      jsonDecode(utf8.decode(out.sublist(0, len + finalLen))) as Map,
    );
  }
}

class _FakeRelayClient implements IosDiscordRelayClient {
  int challengeCalls = 0;
  int exchangeCalls = 0;
  int clearCalls = 0;
  int revokeCalls = 0;
  final List<_PublishedEnvelope> published = <_PublishedEnvelope>[];

  IosPairChallengeResult? nextChallenge;
  IosPairExchangeResult? nextExchange;
  IosPublishResult nextPublishResult = const IosPublishResult(
    outcome: IosRelayOutcome.ok,
    pcConnected: true,
  );
  IosRelayOutcome nextClearOutcome = IosRelayOutcome.ok;
  IosRelayOutcome nextRevokeOutcome = IosRelayOutcome.ok;

  @override
  Future<IosPairChallengeResult> fetchChallenge({
    required String baseUrl,
    required String sessionCode,
  }) async {
    challengeCalls++;
    return nextChallenge ??
        const IosPairChallengeResult(outcome: IosRelayOutcome.notFound);
  }

  @override
  Future<IosPairExchangeResult> exchangePairing({
    required String baseUrl,
    required String sessionCode,
    required Uint8List aPad,
    required Uint8List m1,
  }) async {
    exchangeCalls++;
    return nextExchange ??
        const IosPairExchangeResult(outcome: IosRelayOutcome.rejected);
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
    published.add(
      _PublishedEnvelope(
        pcHostId: pcHostId,
        pairId: pairId,
        seq: seq,
        nonce: nonce,
        ct: ct,
      ),
    );
    return nextPublishResult;
  }

  @override
  Future<IosRelayOutcome> clearPresence({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  }) async {
    clearCalls++;
    return nextClearOutcome;
  }

  @override
  Future<IosRelayOutcome> revokePairing({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  }) async {
    revokeCalls++;
    return nextRevokeOutcome;
  }
}

class _FakePlayerController extends PlayerController {
  _FakePlayerController(this._initial, {int initialPosMs = 0})
    : _canonicalPosMs = initialPosMs;

  final PlayerQueueState _initial;
  int _canonicalPosMs;

  @override
  PlayerQueueState build() => _initial;

  @override
  int get canonicalPlaybackPositionMs => _canonicalPosMs;

  void setTestState(PlayerQueueState next, {int? canonicalPosMs}) {
    if (canonicalPosMs != null) {
      _canonicalPosMs = canonicalPosMs;
    }
    state = next;
  }

  void setTestPosition(int posMs) {
    _canonicalPosMs = posMs;
  }
}

YtmTrack _song(String id, String title, {int? durationSeconds = 200}) =>
    YtmTrack(
      videoId: id,
      title: title,
      artist: 'Artist $id',
      album: 'Album $id',
      durationSeconds: durationSeconds,
      artworkUrl: 'https://example.com/$id.jpg',
    );

IosDiscordPairingCredentials _sampleCreds() => IosDiscordPairingCredentials(
  pcHostId: '11111111-1111-4111-8111-111111111111',
  pairId: '22222222-2222-4222-8222-222222222222',
  phoneToken: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
  e2eeKeyBase64: IosDiscordCrypto.base64UrlNoPadEncode(
    Uint8List.fromList(List<int>.filled(32, 0x55)),
  ),
);

class _FailingSaveCredentialStore implements IosDiscordCredentialStore {
  _FailingSaveCredentialStore(this._credentials);

  IosDiscordPairingCredentials? _credentials;
  bool failSave = false;
  int saveAttempts = 0;
  Completer<void>? saveGate;
  Completer<void>? saveEntered;
  final List<String> ops = <String>[];

  @override
  Future<IosDiscordPairingCredentials?> load() async => _credentials;

  @override
  Future<void> save(IosDiscordPairingCredentials credentials) async {
    saveAttempts++;
    ops.add('save:${credentials.pairId}:${credentials.lastSeq}');
    if (saveEntered != null && !saveEntered!.isCompleted) {
      saveEntered!.complete();
    }
    if (saveGate != null) {
      await saveGate!.future;
    }
    if (failSave) {
      throw StateError('keychain write failed');
    }
    _credentials = credentials;
  }

  @override
  Future<void> clear() async {
    ops.add('clear');
    _credentials = null;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('zero network calls while toggle is off or unpaired (A1)', (
    tester,
  ) async {
    final store = InMemoryIosDiscordCredentialStore(_sampleCreds());
    final relay = _FakeRelayClient();
    final player = _FakePlayerController(
      PlayerQueueState(
        queue: [_song('1', 'Track One')],
        currentIndex: 0,
        status: PlayerPlaybackStatus.playing,
        durationMs: 200_000,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(false),
          iosDiscordAvailableProvider.overrideWithValue(true),
          iosDiscordCredentialStoreProvider.overrideWithValue(store),
          iosDiscordRelayClientProvider.overrideWithValue(relay),
          playerControllerProvider.overrideWith(() => player),
        ],
        child: const MaterialApp(
          home: DiscordPresenceHost(
            debounceDuration: Duration.zero,
            iosHeartbeatInterval: Duration(milliseconds: 200),
            child: SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(relay.published, isEmpty);
    expect(relay.clearCalls, 0);
    expect(relay.challengeCalls, 0);
  });

  test(
    'pairing stores credentials, unpair revokes, and 410 wipes locally (A2/A7)',
    () async {
      final store = InMemoryIosDiscordCredentialStore();
      final relay = _FakeRelayClient();

      final salt = Uint8List.fromList(List<int>.filled(16, 0x11));
      final bBytes = Uint8List.fromList(List<int>.filled(32, 0x22));
      final aBytes = Uint8List.fromList(List<int>.filled(32, 0x33));
      final wrapNonce = Uint8List.fromList(List<int>.filled(12, 0x44));
      final bPubPad = _computeServerB(
        sessionCode: 'AB23',
        pin: 'CD45',
        salt: salt,
        bBytes: bBytes,
      );
      relay.nextChallenge = IosPairChallengeResult(
        outcome: IosRelayOutcome.ok,
        salt: salt,
        bPubPad: bPubPad,
      );
      relay.nextExchange = IosPairExchangeResult(
        outcome: IosRelayOutcome.ok,
        m2: _fromHex(
          '12a00270267145896af0d2614a52f3218c69c9d9fa4cd034ebfc74f51cf5f8db',
        ),
        wrapNonce: wrapNonce,
        wrapCt: _fromHex(
          '733062b84362bf3bf955b136831dfac1d13f7edd3c27ee565f799a6b23e5fda7'
          '6592ad7c487a786a17dbc24e30561dbd8b5f532d788006a7c05b7991ccd0b5cd'
          '6f03b81d28dcaaaefd2a26c66de3540ac4e1e210fc44d620d6441b671d8ab785'
          'c9c9685cd09bf70ca1b4f0957f598cfa9fd6f0aa9ce7c4bd0007d9c6dd948d6d'
          '2b68bba8ec327a3c922a81bf6a8b45200f19888d08f960bf78c027db9ae6760e'
          '744be6eb40a65cdcb729321d0b435e8436d3',
        ),
      );

      final container = ProviderContainer(
        overrides: [
          iosDiscordAvailableProvider.overrideWithValue(true),
          iosDiscordCredentialStoreProvider.overrideWithValue(store),
          iosDiscordRelayClientProvider.overrideWithValue(relay),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(iosDiscordRelayControllerProvider.notifier);
      await ctrl.ensureLoaded();
      expect(container.read(iosDiscordRelayControllerProvider).paired, isFalse);

      // Invalid code rejected without network call
      final invalidErr = await ctrl.pairWithCode('BAD');
      expect(invalidErr?.kind, AppMessageKind.discordPairInvalidCode);
      expect(relay.challengeCalls, 0);

      // Valid SRP exchange stores credentials
      final err = await ctrl.pairWithCode('AB23-CD45', srpAOverride: aBytes);
      expect(err, isNull);
      expect(container.read(iosDiscordRelayControllerProvider).paired, isTrue);
      final saved = await store.load();
      expect(saved, isNotNull);
      expect(saved!.pcHostId, '11111111-1111-4111-8111-111111111111');
      expect(saved.pairId, '22222222-2222-4222-8222-222222222222');

      // Enable setting, then simulate remote 410 Gone revocation on publish
      await container.read(iosDiscordSettingProvider.notifier).setEnabled(true);
      relay.nextPublishResult = const IosPublishResult(
        outcome: IosRelayOutcome.revoked,
      );
      final ok = await ctrl.publishActivity(
        const IosDiscordPresencePayload(
          active: true,
          title: 'Song',
          artist: 'Artist',
          positionMs: 1000,
          durationMs: 100000,
        ).letToActivity(nowEpochMs: 1_766_700_000_000),
        nowEpochMs: 1_766_700_000_000,
      );
      expect(ok, isFalse);
      expect(container.read(iosDiscordRelayControllerProvider).paired, isFalse);
      expect(
        container.read(iosDiscordRelayControllerProvider).status,
        IosDiscordShareStatus.revoked,
      );
      expect(await store.load(), isNull);

      // Re-pair and explicitly unpair -> calls revoke and clears local storage
      expect(
        await ctrl.pairWithCode('AB23-CD45', srpAOverride: aBytes),
        isNull,
      );
      await ctrl.unpair();
      expect(container.read(iosDiscordRelayControllerProvider).paired, isFalse);
      expect(
        container.read(iosDiscordRelayControllerProvider).status,
        IosDiscordShareStatus.unpaired,
      );
      expect(await store.load(), isNull);
      expect(relay.revokeCalls, 1);
    },
  );

  test('fails closed without sending when last_seq persistence fails, preventing nonce reuse across restarts', () async {
    final initial = _sampleCreds().copyWith(lastSeq: 1_766_700_000_010);
    final store = _FailingSaveCredentialStore(initial)..failSave = true;
    final relay = _FakeRelayClient();

    final container1 = ProviderContainer(
      overrides: [
        iosDiscordAvailableProvider.overrideWithValue(true),
        iosDiscordCredentialStoreProvider.overrideWithValue(store),
        iosDiscordRelayClientProvider.overrideWithValue(relay),
      ],
    );
    addTearDown(container1.dispose);

    await container1.read(iosDiscordSettingProvider.notifier).setEnabled(true);
    final ctrl1 = container1.read(iosDiscordRelayControllerProvider.notifier);
    await ctrl1.ensureLoaded();

    final activity = const IosDiscordPresencePayload(
      active: true,
      title: 'Track One',
      artist: 'Artist',
      positionMs: 1_000,
      durationMs: 180_000,
    ).letToActivity(nowEpochMs: 1_766_700_000_005);

    // Save fails -> must NOT encrypt/publish and must surface error state.
    final failedOk = await ctrl1.publishActivity(
      activity,
      nowEpochMs: 1_766_700_000_005,
    );
    expect(failedOk, isFalse);
    expect(store.saveAttempts, 1);
    expect(relay.published, isEmpty);
    expect(
      container1.read(iosDiscordRelayControllerProvider).status,
      IosDiscordShareStatus.error,
    );
    expect((await store.load())!.lastSeq, 1_766_700_000_010);

    // Once Keychain writes succeed, seq persists and a fresh container
    // (simulating app restart with an older wall clock) strictly advances seq.
    store.failSave = false;
    final ok1 = await ctrl1.publishActivity(
      activity,
      nowEpochMs: 1_766_700_000_005,
    );
    expect(ok1, isTrue);
    expect(relay.published, hasLength(1));
    expect(relay.published.single.seq, 1_766_700_000_011);
    expect((await store.load())!.lastSeq, 1_766_700_000_011);

    final container2 = ProviderContainer(
      overrides: [
        iosDiscordAvailableProvider.overrideWithValue(true),
        iosDiscordCredentialStoreProvider.overrideWithValue(store),
        iosDiscordRelayClientProvider.overrideWithValue(relay),
      ],
    );
    addTearDown(container2.dispose);

    await container2.read(iosDiscordSettingProvider.notifier).setEnabled(true);
    final ctrl2 = container2.read(iosDiscordRelayControllerProvider.notifier);
    await ctrl2.ensureLoaded();

    final ok2 = await ctrl2.publishActivity(
      activity,
      nowEpochMs: 1_766_700_000_005,
    );
    expect(ok2, isTrue);
    expect(relay.published, hasLength(2));
    expect(relay.published.last.seq, 1_766_700_000_012);
    expect(
      relay.published.last.nonce,
      isNot(equals(relay.published.first.nonce)),
    );
  });

  test('serializes credential store operations so unpair and re-pair cannot be overwritten by an in-flight publish save', () async {
    final oldCreds = _sampleCreds().copyWith(lastSeq: 100);
    final store = _FailingSaveCredentialStore(oldCreds);
    final relay = _FakeRelayClient();

    final container = ProviderContainer(
      overrides: [
        iosDiscordAvailableProvider.overrideWithValue(true),
        iosDiscordCredentialStoreProvider.overrideWithValue(store),
        iosDiscordRelayClientProvider.overrideWithValue(relay),
      ],
    );
    addTearDown(container.dispose);

    await container.read(iosDiscordSettingProvider.notifier).setEnabled(true);
    final ctrl = container.read(iosDiscordRelayControllerProvider.notifier);
    await ctrl.ensureLoaded();

    final activity = const IosDiscordPresencePayload(
      active: true,
      title: 'Track One',
      artist: 'Artist',
      positionMs: 1_000,
      durationMs: 180_000,
    ).letToActivity(nowEpochMs: 1_766_700_000_000);

    // Pause publish inside store.save() and invoke unpair() concurrently.
    final gate1 = Completer<void>();
    final entered1 = Completer<void>();
    store.saveGate = gate1;
    store.saveEntered = entered1;

    final pubFuture1 = ctrl.publishActivity(
      activity,
      nowEpochMs: 1_766_700_000_000,
    );
    await entered1.future;

    final unpairFuture = ctrl.unpair();
    expect(container.read(iosDiscordRelayControllerProvider).paired, isFalse);

    store.saveGate = null;
    gate1.complete();

    expect(await pubFuture1, isFalse);
    await unpairFuture;
    expect(relay.published, isEmpty);
    expect(await store.load(), isNull);
    expect(store.ops.last, 'clear');

    // Re-pair race: start publish on an existing pair, pause its save, then
    // pair with a fresh PC credential set and ensure new creds win on disk.
    final stalePairCreds = const IosDiscordPairingCredentials(
      pcHostId: '33333333-3333-4333-8333-333333333333',
      pairId: '44444444-4444-4444-8444-444444444444',
      phoneToken: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
      e2eeKeyBase64: 'VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVU',
      lastSeq: 50,
    );
    final store2 = _FailingSaveCredentialStore(stalePairCreds);
    final relay2 = _FakeRelayClient();
    final salt = Uint8List.fromList(List<int>.filled(16, 0x11));
    final bBytes = Uint8List.fromList(List<int>.filled(32, 0x22));
    final aBytes = Uint8List.fromList(List<int>.filled(32, 0x33));
    final wrapNonce = Uint8List.fromList(List<int>.filled(12, 0x44));
    relay2.nextChallenge = IosPairChallengeResult(
      outcome: IosRelayOutcome.ok,
      salt: salt,
      bPubPad: _computeServerB(
        sessionCode: 'AB23',
        pin: 'CD45',
        salt: salt,
        bBytes: bBytes,
      ),
    );
    relay2.nextExchange = IosPairExchangeResult(
      outcome: IosRelayOutcome.ok,
      m2: _fromHex(
        '12a00270267145896af0d2614a52f3218c69c9d9fa4cd034ebfc74f51cf5f8db',
      ),
      wrapNonce: wrapNonce,
      wrapCt: _fromHex(
        '733062b84362bf3bf955b136831dfac1d13f7edd3c27ee565f799a6b23e5fda7'
        '6592ad7c487a786a17dbc24e30561dbd8b5f532d788006a7c05b7991ccd0b5cd'
        '6f03b81d28dcaaaefd2a26c66de3540ac4e1e210fc44d620d6441b671d8ab785'
        'c9c9685cd09bf70ca1b4f0957f598cfa9fd6f0aa9ce7c4bd0007d9c6dd948d6d'
        '2b68bba8ec327a3c922a81bf6a8b45200f19888d08f960bf78c027db9ae6760e'
        '744be6eb40a65cdcb729321d0b435e8436d3',
      ),
    );

    final container2 = ProviderContainer(
      overrides: [
        iosDiscordAvailableProvider.overrideWithValue(true),
        iosDiscordCredentialStoreProvider.overrideWithValue(store2),
        iosDiscordRelayClientProvider.overrideWithValue(relay2),
      ],
    );
    addTearDown(container2.dispose);
    await container2.read(iosDiscordSettingProvider.notifier).setEnabled(true);
    final ctrl2 = container2.read(iosDiscordRelayControllerProvider.notifier);
    await ctrl2.ensureLoaded();

    final gate2 = Completer<void>();
    final entered2 = Completer<void>();
    store2.saveGate = gate2;
    store2.saveEntered = entered2;

    final stalePub = ctrl2.publishActivity(
      activity,
      nowEpochMs: 1_766_700_000_000,
    );
    await entered2.future;

    final repairFuture = ctrl2.pairWithCode('AB23-CD45', srpAOverride: aBytes);
    // Let pairWithCode reach the store queue behind gate2.
    await Future<void>.delayed(const Duration(milliseconds: 10));

    store2.saveGate = null;
    gate2.complete();

    expect(await repairFuture, isNull);
    expect(await stalePub, isFalse);
    expect(relay2.published, isEmpty);
    final finalCreds = await store2.load();
    expect(finalCreds, isNotNull);
    expect(finalCreds!.pairId, '22222222-2222-4222-8222-222222222222');
    expect(finalCreds.lastSeq, 0);
  });

  testWidgets(
    'publishes encrypted presence, sends heartbeat, handles unknown duration, seek, pause/station/off clear, and offline/error status without throwing (A5/A7)',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        IosDiscordSettingNotifier.prefKey: true,
      });
      var nowMs = 1_766_700_100_000;
      final creds = _sampleCreds();
      final keyBytes = IosDiscordCrypto.base64UrlNoPadDecode(
        creds.e2eeKeyBase64,
      )!;
      final store = InMemoryIosDiscordCredentialStore(creds);
      final relay = _FakeRelayClient();
      final player = _FakePlayerController(
        PlayerQueueState(
          queue: [
            _song('1', 'Track One'),
            _song('2', 'Live Stream', durationSeconds: null),
          ],
          currentIndex: 0,
          status: PlayerPlaybackStatus.playing,
          durationMs: 200_000,
        ),
        initialPosMs: 10_000,
      );

      final container = ProviderContainer(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(false),
          iosDiscordAvailableProvider.overrideWithValue(true),
          iosDiscordCredentialStoreProvider.overrideWithValue(store),
          iosDiscordRelayClientProvider.overrideWithValue(relay),
          playerControllerProvider.overrideWith(() => player),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: DiscordPresenceHost(
              debounceDuration: const Duration(milliseconds: 50),
              iosHeartbeatInterval: const Duration(milliseconds: 250),
              nowEpochMs: () => nowMs,
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(relay.published.length, 1);
      final firstPlain = relay.published.first.decrypt(keyBytes);
      expect(firstPlain['title'], 'Track One');
      expect(firstPlain['duration_ms'], 200_000);
      expect(
        container.read(iosDiscordRelayControllerProvider).status,
        IosDiscordShareStatus.sharing,
      );

      // Heartbeat fires while playing with strictly increasing seq
      nowMs += 30_000;
      await tester.pump(const Duration(milliseconds: 260));
      expect(relay.published.length, greaterThanOrEqualTo(2));
      expect(relay.published.last.seq, greaterThan(relay.published.first.seq));

      // Seek jump (>= 2000ms) triggers debounced publish
      final beforeSeek = relay.published.length;
      player.setTestPosition(90_000);
      container.read(playerPositionNotifierProvider).setImmediate(90_000);
      await tester.pump(const Duration(milliseconds: 80));
      expect(relay.published.length, greaterThan(beforeSeek));
      expect(relay.published.last.decrypt(keyBytes)['position_ms'], 90_000);

      // Unknown duration song sends duration_ms == 0
      player.setTestState(
        player.state.copyWith(currentIndex: 1, durationMs: 0),
        canonicalPosMs: 5_000,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final unknownDurPlain = relay.published.last.decrypt(keyBytes);
      expect(unknownDurPlain['title'], 'Live Stream');
      expect(unknownDurPlain['duration_ms'], 0);

      // PC offline reflects cleanly without throwing
      relay.nextPublishResult = const IosPublishResult(
        outcome: IosRelayOutcome.ok,
        pcConnected: false,
      );
      nowMs += 30_000;
      await tester.pump(const Duration(milliseconds: 260));
      expect(
        container.read(iosDiscordRelayControllerProvider).status,
        IosDiscordShareStatus.pcOffline,
      );

      // Relay network error reflects cleanly without throwing
      relay.nextPublishResult = const IosPublishResult(
        outcome: IosRelayOutcome.networkError,
      );
      nowMs += 30_000;
      await tester.pump(const Duration(milliseconds: 260));
      expect(
        container.read(iosDiscordRelayControllerProvider).status,
        IosDiscordShareStatus.error,
      );

      // Pause clears presence and stops heartbeat
      relay.nextPublishResult = const IosPublishResult(
        outcome: IosRelayOutcome.ok,
        pcConnected: true,
      );
      // First get a successful publish so host knows it is dirty
      nowMs += 30_000;
      await tester.pump(const Duration(milliseconds: 260));
      player.setTestState(
        player.state.copyWith(status: PlayerPlaybackStatus.paused),
      );
      await tester.pump();
      await tester.pump();
      expect(relay.clearCalls, 1);

      // Resume then switch to station -> clears presence
      player.setTestState(
        player.state.copyWith(status: PlayerPlaybackStatus.playing),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      container.read(playbackOwnerProvider.notifier).set(PlaybackOwner.station);
      await tester.pump();
      await tester.pump();
      expect(relay.clearCalls, 2);

      // Return to song, then toggle setting off -> clears presence & stops heartbeat
      container.read(playbackOwnerProvider.notifier).set(PlaybackOwner.song);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await container
          .read(iosDiscordSettingProvider.notifier)
          .setEnabled(false);
      await tester.pump();
      await tester.pump();
      expect(relay.clearCalls, 3);
      expect(
        container.read(iosDiscordRelayControllerProvider).status,
        IosDiscordShareStatus.disabled,
      );
    },
  );
}

extension on IosDiscordPresencePayload {
  DiscordPresenceActivity letToActivity({required int nowEpochMs}) {
    return DiscordPresenceActivity(
      name: 'Kotone',
      details: title,
      state: artist,
      startTimestampMs: nowEpochMs - positionMs,
      endTimestampMs: durationMs > 0
          ? nowEpochMs - positionMs + durationMs
          : null,
    );
  }
}
