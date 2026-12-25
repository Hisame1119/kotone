import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/dio_provider.dart';
import '../../../../core/app_message.dart';
import '../../data/ios_discord_credential_store.dart';
import '../../data/ios_discord_crypto.dart';
import '../../data/ios_discord_relay_client.dart';
import '../../domain/discord_presence_models.dart';
import '../../domain/ios_discord_relay_models.dart';

/// User toggle for iOS-to-PC Discord Presence sharing (default OFF).
class IosDiscordSettingNotifier extends Notifier<bool> {
  static const String prefKey = 'ios_discord_presence_enabled_v1';

  bool _userChanged = false;
  final Completer<void> _loaded = Completer<void>();

  void _markLoaded() {
    if (!_loaded.isCompleted) _loaded.complete();
  }

  Future<bool> isEnabledAfterLoad() async {
    await _loaded.future;
    return ref.mounted && state;
  }

  @override
  bool build() {
    unawaited(_loadPrefs());
    return false;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      final saved = prefs.getBool(prefKey);
      if (saved != null) {
        state = saved;
      } else if (forceOverwrite) {
        state = false;
      }
    } catch (_) {
    } finally {
      _markLoaded();
    }
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setEnabled(bool enabled) async {
    _userChanged = true;
    _markLoaded();
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {}
  }
}

final iosDiscordSettingProvider =
    NotifierProvider<IosDiscordSettingNotifier, bool>(
      IosDiscordSettingNotifier.new,
    );

final iosDiscordRelayUrlProvider = Provider<String>(
  (ref) => IosDiscordRelayConfig.defaultRelayUrl,
);

/// Single source of truth for whether iOS PC-relay Discord Presence is offered.
final iosDiscordAvailableProvider = Provider<bool>((ref) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
    return false;
  }
  final url = ref.watch(iosDiscordRelayUrlProvider);
  return IosDiscordRelayConfig.isAllowedRelayUrl(url);
});

final iosDiscordCredentialStoreProvider = Provider<IosDiscordCredentialStore>(
  (ref) => SecureIosDiscordCredentialStore(),
);

final iosDiscordRelayClientProvider = Provider<IosDiscordRelayClient>(
  (ref) => DioIosDiscordRelayClient(dio: ref.watch(dioProvider)),
);

@immutable
class IosDiscordRelayState {
  const IosDiscordRelayState({
    this.loaded = false,
    this.paired = false,
    this.status = IosDiscordShareStatus.unpaired,
    this.pcConnected = false,
    this.lastError,
  });

  final bool loaded;
  final bool paired;
  final IosDiscordShareStatus status;
  final bool pcConnected;
  final AppMessage? lastError;

  IosDiscordRelayState copyWith({
    bool? loaded,
    bool? paired,
    IosDiscordShareStatus? status,
    bool? pcConnected,
    AppMessage? lastError,
    bool clearError = false,
  }) {
    return IosDiscordRelayState(
      loaded: loaded ?? this.loaded,
      paired: paired ?? this.paired,
      status: status ?? this.status,
      pcConnected: pcConnected ?? this.pcConnected,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Manages pairing, revocation, monotonic sequence numbers, and encrypted
/// presence publishing/clearing for iOS Kotone. Never throws into playback.
class IosDiscordRelayController extends Notifier<IosDiscordRelayState> {
  IosDiscordPairingCredentials? _credentials;
  Future<void> _serial = Future<void>.value();
  Future<void> _storeSerial = Future<void>.value();
  Future<void>? _loadFuture;
  bool _hasPublishedSinceClear = false;
  int _epoch = 0;

  Future<T> _runStoreOp<T>(Future<T> Function() op) {
    final completer = Completer<T>();
    _storeSerial = _storeSerial.then((_) async {
      try {
        final result = await op();
        if (!completer.isCompleted) completer.complete(result);
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  IosDiscordRelayState build() {
    _loadFuture = _loadCredentials();
    unawaited(_loadFuture);
    return const IosDiscordRelayState();
  }

  Future<void> _loadCredentials() async {
    final loadEpoch = _epoch;
    final store = ref.read(iosDiscordCredentialStoreProvider);
    final loaded = await _runStoreOp(() => store.load());
    if (!ref.mounted || loadEpoch != _epoch) return;
    _credentials = loaded;
    final enabled = ref.read(iosDiscordSettingProvider);
    state = IosDiscordRelayState(
      loaded: true,
      paired: loaded != null,
      status: loaded == null
          ? IosDiscordShareStatus.unpaired
          : (enabled
                ? IosDiscordShareStatus.idle
                : IosDiscordShareStatus.disabled),
    );
  }

  /// Ensures initial credentials load has settled (useful in tests & host boot).
  Future<void> ensureLoaded() async {
    if (state.loaded) return;
    await (_loadFuture ??= _loadCredentials());
  }

  Future<AppMessage?> pairWithCode(
    String rawCode, {
    Uint8List? srpAOverride,
  }) async {
    final parsed = IosDiscordPairingCode.tryParse(rawCode);
    if (parsed == null) {
      return const AppMessage(AppMessageKind.discordPairInvalidCode);
    }
    final baseUrl = ref.read(iosDiscordRelayUrlProvider);
    if (!IosDiscordRelayConfig.isAllowedRelayUrl(baseUrl)) {
      return const AppMessage(AppMessageKind.discordPairNetworkFailed);
    }

    final client = ref.read(iosDiscordRelayClientProvider);
    final challenge = await client.fetchChallenge(
      baseUrl: baseUrl,
      sessionCode: parsed.sessionCode,
    );
    if (!ref.mounted) return null;
    if (challenge.outcome != IosRelayOutcome.ok ||
        challenge.salt == null ||
        challenge.bPubPad == null) {
      return _pairErrorFor(challenge.outcome);
    }

    final srp = IosDiscordCrypto.srpClientBegin(
      sessionCode: parsed.sessionCode,
      pin: parsed.pin,
      salt: challenge.salt!,
      bPubPad: challenge.bPubPad!,
      aBytesOverride: srpAOverride,
    );
    if (srp == null) {
      return const AppMessage(AppMessageKind.discordPairFailed);
    }

    final exchange = await client.exchangePairing(
      baseUrl: baseUrl,
      sessionCode: parsed.sessionCode,
      aPad: srp.aPad,
      m1: srp.m1,
    );
    if (!ref.mounted) return null;
    if (exchange.outcome != IosRelayOutcome.ok ||
        exchange.m2 == null ||
        exchange.wrapNonce == null ||
        exchange.wrapCt == null) {
      return _pairErrorFor(exchange.outcome);
    }

    final unwrapped = IosDiscordCrypto.verifyAndUnwrapCredentials(
      session: srp,
      m2: exchange.m2!,
      wrapNonce: exchange.wrapNonce!,
      wrapCt: exchange.wrapCt!,
    );
    if (unwrapped == null) {
      return const AppMessage(AppMessageKind.discordPairFailed);
    }

    final creds = IosDiscordPairingCredentials.fromJson(<String, dynamic>{
      ...unwrapped,
      'e2ee_key': IosDiscordCrypto.base64UrlNoPadEncode(srp.e2eeKey),
      'last_seq': 0,
    });
    if (creds == null) {
      return const AppMessage(AppMessageKind.discordPairFailed);
    }

    // Exchange already committed the new pair on the relay, so bump `_epoch`
    // immediately to cancel any in-flight publish for the superseded pair.
    final pairEpoch = ++_epoch;
    final store = ref.read(iosDiscordCredentialStoreProvider);
    try {
      await _runStoreOp(() async {
        if (!ref.mounted || pairEpoch != _epoch) return;
        await store.save(creds);
        if (!ref.mounted || pairEpoch != _epoch) return;
        _credentials = creds;
        _hasPublishedSinceClear = false;
        final enabled = ref.read(iosDiscordSettingProvider);
        state = IosDiscordRelayState(
          loaded: true,
          paired: true,
          status: enabled
              ? IosDiscordShareStatus.idle
              : IosDiscordShareStatus.disabled,
        );
      });
    } catch (_) {
      return const AppMessage(AppMessageKind.discordPairFailed);
    }
    return null;
  }

  /// Unpairs locally immediately and revokes on the relay best-effort.
  Future<void> unpair() async {
    final clearEpoch = ++_epoch;
    final prev = _credentials;
    _credentials = null;
    _hasPublishedSinceClear = false;
    state = const IosDiscordRelayState(
      loaded: true,
      paired: false,
      status: IosDiscordShareStatus.unpaired,
    );

    final store = ref.read(iosDiscordCredentialStoreProvider);
    try {
      await _runStoreOp(() async {
        if (clearEpoch != _epoch) return;
        await store.clear();
      });
    } catch (_) {}
    if (!ref.mounted) return;

    if (prev != null) {
      final baseUrl = ref.read(iosDiscordRelayUrlProvider);
      if (IosDiscordRelayConfig.isAllowedRelayUrl(baseUrl)) {
        final client = ref.read(iosDiscordRelayClientProvider);
        unawaited(
          client
              .revokePairing(
                baseUrl: baseUrl,
                pcHostId: prev.pcHostId,
                pairId: prev.pairId,
                phoneToken: prev.phoneToken,
              )
              .catchError((_) => IosRelayOutcome.networkError),
        );
      }
    }
  }

  /// Reflects toggle state without performing network I/O when turning off while idle.
  void updateDisabledStatusIfUnpublished(bool enabled) {
    if (!state.loaded || _credentials == null) return;
    if (!enabled && state.status != IosDiscordShareStatus.disabled) {
      state = state.copyWith(
        status: IosDiscordShareStatus.disabled,
        pcConnected: false,
        clearError: true,
      );
    } else if (enabled && state.status == IosDiscordShareStatus.disabled) {
      state = state.copyWith(
        status: IosDiscordShareStatus.idle,
        clearError: true,
      );
    }
  }

  /// Serialized encrypted presence publish. Returns `true` if accepted by relay.
  Future<bool> publishActivity(
    DiscordPresenceActivity activity, {
    required int nowEpochMs,
  }) {
    final completer = Completer<bool>();
    final runEpoch = _epoch;
    _serial = _serial
        .then((_) async {
          final ok = await _doPublish(
            activity,
            nowEpochMs: nowEpochMs,
            runEpoch: runEpoch,
          );
          if (!completer.isCompleted) completer.complete(ok);
        })
        .catchError((_) {
          if (!completer.isCompleted) completer.complete(false);
        });
    return completer.future;
  }

  /// Serialized presence clear. Skips network I/O when nothing was published unless [force].
  Future<bool> clearActivity({bool force = false}) {
    final completer = Completer<bool>();
    final runEpoch = _epoch;
    _serial = _serial
        .then((_) async {
          final ok = await _doClear(force: force, runEpoch: runEpoch);
          if (!completer.isCompleted) completer.complete(ok);
        })
        .catchError((_) {
          if (!completer.isCompleted) completer.complete(false);
        });
    return completer.future;
  }

  Future<bool> _doPublish(
    DiscordPresenceActivity activity, {
    required int nowEpochMs,
    required int runEpoch,
  }) async {
    if (!ref.mounted || runEpoch != _epoch) return false;
    final creds = _credentials;
    if (creds == null) return false;
    if (!ref.read(iosDiscordAvailableProvider)) return false;
    if (!ref.read(iosDiscordSettingProvider)) return false;

    final baseUrl = ref.read(iosDiscordRelayUrlProvider);
    if (!IosDiscordRelayConfig.isAllowedRelayUrl(baseUrl)) return false;

    final e2eeKey = IosDiscordCrypto.base64UrlNoPadDecode(creds.e2eeKeyBase64);
    if (e2eeKey == null || e2eeKey.length != 32) return false;

    const maxSafeSeq = 9007199254740991;
    final nextSeq = nowEpochMs > creds.lastSeq
        ? nowEpochMs
        : (creds.lastSeq + 1);
    if (nextSeq <= 0 || nextSeq > maxSafeSeq) {
      state = state.copyWith(
        status: IosDiscordShareStatus.error,
        pcConnected: false,
      );
      return false;
    }

    // Fail closed: durably persist `last_seq` BEFORE encrypting or transmitting,
    // serialized on `_storeSerial` with `unpair()` / `pairWithCode()` so an
    // older publish can never resurrect cleared or replaced credentials.
    final updatedCreds = creds.copyWith(lastSeq: nextSeq);
    final store = ref.read(iosDiscordCredentialStoreProvider);
    final saved = await _runStoreOp<bool>(() async {
      if (!ref.mounted || runEpoch != _epoch) return false;
      try {
        await store.save(updatedCreds);
      } catch (_) {
        if (ref.mounted && runEpoch == _epoch) {
          state = state.copyWith(
            status: IosDiscordShareStatus.error,
            pcConnected: false,
          );
        }
        return false;
      }
      if (!ref.mounted || runEpoch != _epoch) return false;
      _credentials = updatedCreds;
      return true;
    });
    if (!saved || !ref.mounted || runEpoch != _epoch) return false;

    final payload = IosDiscordPresencePayload.fromActivity(
      activity,
      nowEpochMs: nowEpochMs,
    );
    final plaintext = Uint8List.fromList(
      utf8.encode(jsonEncode(payload.toWireJson())),
    );
    final ({Uint8List nonce, Uint8List ct}) encrypted;
    try {
      encrypted = IosDiscordCrypto.encryptPresence(
        e2eeKey: e2eeKey,
        pcHostId: updatedCreds.pcHostId,
        pairId: updatedCreds.pairId,
        seq: nextSeq,
        plaintextUtf8: plaintext,
      );
    } catch (_) {
      return false;
    }

    final client = ref.read(iosDiscordRelayClientProvider);
    final result = await client.publishPresence(
      baseUrl: baseUrl,
      pcHostId: updatedCreds.pcHostId,
      pairId: updatedCreds.pairId,
      phoneToken: updatedCreds.phoneToken,
      seq: nextSeq,
      nonce: encrypted.nonce,
      ct: encrypted.ct,
    );
    if (!ref.mounted || runEpoch != _epoch) return false;

    switch (result.outcome) {
      case IosRelayOutcome.ok:
        _hasPublishedSinceClear = true;
        state = state.copyWith(
          status: result.pcConnected
              ? IosDiscordShareStatus.sharing
              : IosDiscordShareStatus.pcOffline,
          pcConnected: result.pcConnected,
          clearError: true,
        );
        return true;
      case IosRelayOutcome.revoked:
        await _handleRemoteRevoked(runEpoch);
        return false;
      case IosRelayOutcome.networkError:
      case IosRelayOutcome.rateLimited:
      case IosRelayOutcome.rejected:
      case IosRelayOutcome.notFound:
        state = state.copyWith(
          status: IosDiscordShareStatus.error,
          pcConnected: false,
          lastError: const AppMessage(AppMessageKind.discordPairNetworkFailed),
        );
        return false;
    }
  }

  Future<bool> _doClear({required bool force, required int runEpoch}) async {
    if (!ref.mounted || runEpoch != _epoch) return true;
    final creds = _credentials;
    if (creds == null) return true;
    if (!force && !_hasPublishedSinceClear) {
      final enabled = ref.read(iosDiscordSettingProvider);
      state = state.copyWith(
        status: enabled
            ? IosDiscordShareStatus.idle
            : IosDiscordShareStatus.disabled,
        clearError: true,
      );
      return true;
    }

    final baseUrl = ref.read(iosDiscordRelayUrlProvider);
    if (!IosDiscordRelayConfig.isAllowedRelayUrl(baseUrl)) return false;

    final client = ref.read(iosDiscordRelayClientProvider);
    final outcome = await client.clearPresence(
      baseUrl: baseUrl,
      pcHostId: creds.pcHostId,
      pairId: creds.pairId,
      phoneToken: creds.phoneToken,
    );
    if (!ref.mounted || runEpoch != _epoch) return true;

    if (outcome == IosRelayOutcome.revoked) {
      await _handleRemoteRevoked(runEpoch);
      return true;
    }
    if (outcome == IosRelayOutcome.ok) {
      _hasPublishedSinceClear = false;
      final enabled = ref.read(iosDiscordSettingProvider);
      state = state.copyWith(
        status: enabled
            ? IosDiscordShareStatus.idle
            : IosDiscordShareStatus.disabled,
        clearError: true,
      );
      return true;
    }
    state = state.copyWith(
      status: IosDiscordShareStatus.error,
      lastError: const AppMessage(AppMessageKind.discordPairNetworkFailed),
    );
    return false;
  }

  Future<void> _handleRemoteRevoked(int runEpoch) async {
    if (!ref.mounted || runEpoch != _epoch) return;
    final revokedEpoch = ++_epoch;
    _credentials = null;
    _hasPublishedSinceClear = false;
    state = const IosDiscordRelayState(
      loaded: true,
      paired: false,
      status: IosDiscordShareStatus.revoked,
      pcConnected: false,
    );
    final store = ref.read(iosDiscordCredentialStoreProvider);
    try {
      await _runStoreOp(() async {
        if (revokedEpoch != _epoch) return;
        await store.clear();
      });
    } catch (_) {}
  }

  AppMessage _pairErrorFor(IosRelayOutcome outcome) {
    return switch (outcome) {
      IosRelayOutcome.rateLimited => const AppMessage(
        AppMessageKind.discordPairRateLimited,
      ),
      IosRelayOutcome.networkError => const AppMessage(
        AppMessageKind.discordPairNetworkFailed,
      ),
      IosRelayOutcome.notFound ||
      IosRelayOutcome.rejected ||
      IosRelayOutcome.revoked ||
      IosRelayOutcome.ok => const AppMessage(AppMessageKind.discordPairFailed),
    };
  }
}

final iosDiscordRelayControllerProvider =
    NotifierProvider<IosDiscordRelayController, IosDiscordRelayState>(
      IosDiscordRelayController.new,
    );
