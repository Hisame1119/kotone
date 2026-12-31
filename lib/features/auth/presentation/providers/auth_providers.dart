import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/dio_provider.dart';
import '../../../../core/app_message.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../data/auth_credential_store.dart';
import '../../data/web_server_auth_client.dart';
import '../../domain/auth_models.dart';

/// プラットフォームに適した認証ストアプロバイダ。
final authCredentialStoreProvider = Provider<AuthCredentialStore>((ref) {
  return createAuthCredentialStore();
});

/// Web 版のローカルプロキシ認証連携クライアントプロバイダ。
final webServerAuthClientProvider = Provider<WebServerAuthClient>((ref) {
  return WebServerAuthClient(dio: ref.watch(dioProvider));
});

/// Google / YouTube Music 認証状態およびログイン・ログアウト操作を担うコントローラ。
class AuthController extends Notifier<YtmAuthState> {
  late AuthCredentialStore _store;
  late WebServerAuthClient _webAuth;
  bool _serverAuthAvailable = false;
  Completer<YtmAuthState> _initialLoadCompleter = Completer<YtmAuthState>();
  int _feedRevision = 0;

  Future<YtmAuthState> ensureInitialized() => _initialLoadCompleter.future;

  @override
  YtmAuthState build() {
    _store = ref.watch(authCredentialStoreProvider);
    _webAuth = ref.watch(webServerAuthClientProvider);
    _feedRevision = 0;
    final completer = Completer<YtmAuthState>();
    _initialLoadCompleter = completer;
    unawaited(_loadInitialCredentials(completer));
    return const YtmAuthState(isLoading: true);
  }

  YtmAuthCredentials _credsFromServerStatus(WebServerAuthStatus status) {
    return YtmAuthCredentials(
      rawCookie: '',
      sapisid: '',
      savedAt: status.savedAt ?? DateTime.now().toUtc(),
      accountName: status.accountName,
      accountHandle: status.accountHandle,
      avatarUrl: status.avatarUrl,
      isServerManaged: true,
    );
  }

  Future<void> _loadInitialCredentials(
    Completer<YtmAuthState> completer,
  ) async {
    try {
      if (isWebRuntime) {
        YtmAuthCredentials? existing;
        try {
          existing = await _store.load();
        } catch (_) {
          existing = null;
        }
        if (existing != null && existing.isValid) {
          final prevScope = YtmAuthState(credentials: existing).feedCacheScope;
          try {
            await ref.read(ytmFeedCacheStoreProvider).clearScope(prevScope);
          } catch (_) {}
        }
        try {
          await _store.clear();
        } catch (_) {}
        if (!ref.mounted) return;
        state = YtmAuthState(
          credentials: null,
          isLoading: false,
          feedRevision: _feedRevision,
        );
        return;
      }

      final serverStatus = await _webAuth.fetchSession();
      if (!ref.mounted) return;
      _serverAuthAvailable = serverStatus.available;
      if (serverStatus.available && serverStatus.signedIn) {
        final serverCreds = _credsFromServerStatus(serverStatus);
        state = YtmAuthState(
          credentials: serverCreds,
          isLoading: false,
          feedRevision: _feedRevision,
        );
        if (serverCreds.accountName?.isEmpty ?? true) {
          unawaited(_refreshProfileSilently(serverCreds));
        }
        return;
      }

      final creds = await _store.load();
      if (!ref.mounted) return;
      state = YtmAuthState(
        credentials: creds,
        isLoading: false,
        feedRevision: _feedRevision,
      );
      if (creds != null && creds.isValid) {
        if (creds.accountName?.isEmpty ?? true) {
          unawaited(_refreshProfileSilently(creds));
        }
      }
    } catch (_) {
      if (!ref.mounted) return;
      state = YtmAuthState(isLoading: false, feedRevision: _feedRevision);
    } finally {
      if (!completer.isCompleted) {
        completer.complete(state);
      }
    }
  }

  /// PC サーバ側の最新認証状態を取得し、サインイン状態の変化があれば同期する。
  Future<WebServerAuthStatus> refreshServerSession() async {
    if (isWebRuntime) return WebServerAuthStatus.unavailable;
    final status = await _webAuth.fetchSession();
    if (!ref.mounted) return status;
    _serverAuthAvailable = status.available;
    if (!status.available) {
      return status;
    }

    final prevCreds = state.credentials;
    final prevScope = state.feedCacheScope;
    if (status.signedIn) {
      final nextCreds = _credsFromServerStatus(status);
      final changed =
          prevCreds == null ||
          !prevCreds.isServerManaged ||
          prevCreds.accountName != nextCreds.accountName ||
          prevCreds.accountHandle != nextCreds.accountHandle;
      if (changed) {
        if (prevCreds != null && prevCreds.isServerManaged) {
          await ref.read(ytmFeedCacheStoreProvider).clearScope(prevScope);
          if (!ref.mounted) return status;
        }
        ++_feedRevision;
      }
      state = YtmAuthState(
        credentials: nextCreds,
        isLoading: false,
        feedRevision: _feedRevision,
      );
    } else if (prevCreds?.isServerManaged == true) {
      await ref.read(ytmFeedCacheStoreProvider).clearScope(prevScope);
      if (!ref.mounted) return status;
      state = YtmAuthState(
        credentials: null,
        isLoading: false,
        feedRevision: ++_feedRevision,
      );
    }
    return status;
  }

  /// PC ブラウザで Google ログインウィンドウを開く。
  Future<WebServerAuthStatus> startPcBrowserLogin() async {
    if (isWebRuntime) return WebServerAuthStatus.unavailable;
    final status = await _webAuth.startPcBrowserLogin();
    if (!ref.mounted) return status;
    if (status.pcLoginStatus == 'error' && status.pcLoginMessage != null) {
      state = state.copyWith(errorMessage: status.pcLoginMessage);
    } else {
      state = state.copyWith(clearErrorMessage: true);
    }
    return status;
  }

  /// 起動中の PC ブラウザログインをキャンセルする。
  Future<WebServerAuthStatus> cancelPcBrowserLogin() async {
    if (isWebRuntime) return WebServerAuthStatus.unavailable;
    return _webAuth.cancelPcBrowserLogin();
  }

  Future<void> _refreshProfileSilently(YtmAuthCredentials creds) async {
    try {
      final info = await ref
          .read(ytmInnerTubeClientProvider)
          .fetchAccountInfo(overrideCredentials: creds);
      if (!ref.mounted || info == null) return;
      final updated = creds.copyWith(
        accountName: info.name,
        accountHandle: info.handle,
        avatarUrl: info.avatarUrl,
      );
      if (!updated.isServerManaged) {
        await _store.save(updated);
      }
      if (!ref.mounted) return;
      state = state.copyWith(credentials: updated);
    } catch (_) {
      // プロフィール取得失敗時は既存 Cookie をそのまま維持する
    }
  }

  /// 取得または入力された Cookie ヘッダ文字列を用いてサインインする。
  Future<bool> signInWithCookieHeader(String rawCookie) async {
    if (isWebRuntime) return false;
    final parsed = YtmAuthCredentials.parseFromCookieHeader(rawCookie);
    if (parsed == null) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: const AppMessage(AppMessageKind.invalidSapisidCookie),
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    YtmAccountInfo? info;
    try {
      info = await ref
          .read(ytmInnerTubeClientProvider)
          .fetchAccountInfo(overrideCredentials: parsed);
    } catch (_) {
      // アカウント情報取得に失敗しても SAPISID 自体が有効なら保存して継続する
    }

    if (!ref.mounted) return false;
    final finalCreds = info == null
        ? parsed
        : parsed.copyWith(
            accountName: info.name,
            accountHandle: info.handle,
            avatarUrl: info.avatarUrl,
          );

    await _store.save(finalCreds);
    if (_webAuth.isEnabled && _serverAuthAvailable) {
      unawaited(_webAuth.saveCookieToServer(finalCreds.rawCookie));
    }
    if (!ref.mounted) return false;
    state = YtmAuthState(
      credentials: finalCreds,
      isLoading: false,
      feedRevision: ++_feedRevision,
    );
    return true;
  }

  Future<void> signOut() async {
    final prevScope = state.feedCacheScope;
    final wasServerManaged = state.credentials?.isServerManaged == true;
    await _store.clear();
    if (wasServerManaged) {
      await _webAuth.clearServerSession();
    }
    await ref.read(ytmFeedCacheStoreProvider).clearScope(prevScope);
    if (!ref.mounted) return;
    state = YtmAuthState(
      credentials: null,
      isLoading: false,
      feedRevision: ++_feedRevision,
    );
    // A feed that arrived while the scope was being cleared may be back.
    if (state.feedCacheScope != prevScope) {
      await ref.read(ytmFeedCacheStoreProvider).clearScope(prevScope);
    }
  }
}

final authControllerProvider = NotifierProvider<AuthController, YtmAuthState>(
  AuthController.new,
);
