import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/update_models.dart';
import 'update_channel_store.dart';

/// 最新版情報の取得先（通常）。iOS / Android 共通。
const String latestVersionUrl = 'https://kotone.hisameria.com/version.json';

/// 最新版情報の取得先（早めに受け取る場合）。認証が必要。
const String earlyLatestVersionUrl =
    'https://kotone.hisameria.com/early/version.json';

/// ダウンロードボタンで開く配布ページ（通常）。
const String downloadPageUrl = 'https://kotone.hisameria.com/';

/// ダウンロードボタンで開く配布ページ（早めに受け取る場合）。
const String earlyDownloadPageUrl = 'https://kotone.hisameria.com/early/';

/// 更新内容の一覧ページ。
const String changelogUrl = 'https://kotone.hisameria.com/changelog';

/// 「二度と表示しない」を選んだビルド番号を記憶するキー（通常）。
///
/// 既存ユーザーの記録を引き継ぐため、従来のキー名をそのまま使う。
const String dismissedBuildKey = 'update_dismissed_build';

/// 「二度と表示しない」を選んだビルド番号を記憶するキー（早め）。
const String earlyDismissedBuildKey = 'update_dismissed_build_early';

/// 前回起動時のビルド番号を記憶するキー（通常）。
///
/// 既存ユーザーの記録を引き継ぐため、従来のキー名をそのまま使う。
const String lastSeenBuildKey = 'update_last_seen_build';

/// 前回起動時のビルド番号を記憶するキー（早め）。
const String earlyLastSeenBuildKey = 'update_last_seen_build_early';

/// 受け取り方ごとの「二度と表示しない」記録キー。
String dismissedBuildKeyFor(UpdateChannel channel) =>
    channel == UpdateChannel.early ? earlyDismissedBuildKey : dismissedBuildKey;

/// 受け取り方ごとの前回起動ビルド記録キー。
String lastSeenBuildKeyFor(UpdateChannel channel) =>
    channel == UpdateChannel.early ? earlyLastSeenBuildKey : lastSeenBuildKey;

/// 受け取り方ごとの最新版情報の取得先。
String latestVersionUrlFor(UpdateChannel channel) =>
    channel == UpdateChannel.early ? earlyLatestVersionUrl : latestVersionUrl;

/// 受け取り方ごとの配布ページ。
String downloadPageUrlFor(UpdateChannel channel) =>
    channel == UpdateChannel.early ? earlyDownloadPageUrl : downloadPageUrl;

/// `version.json` の取得処理。テストでは差し替える。
///
/// 認証失敗（401 / 403）は例外として投げ、呼び出し側で通常の
/// 判定へ戻す。それ以外の取得失敗も例外でよい。
typedef LatestVersionFetcher =
    Future<LatestVersion?> Function(
      UpdateChannel channel,
      UpdateCredential? credential,
    );

/// 起動時のアップデート確認。
///
/// 取得失敗・不正な応答はすべて null として扱い、呼び出し側は沈黙する。
/// 早めの受け取り方で認証に失敗した場合（認証情報なし・401・403）は、
/// 通常の受け取り方で判定し直す。
class UpdateChecker {
  UpdateChecker({
    required Dio dio,
    LatestVersionFetcher? fetcher,
    UpdateChannelStore? channelStore,
  }) : _fetcher =
           fetcher ??
           ((channel, credential) => _fetch(dio, channel, credential)),
       _channelStore = channelStore ?? UpdateChannelStore();

  final LatestVersionFetcher _fetcher;
  final UpdateChannelStore _channelStore;

  static Future<LatestVersion?> _fetch(
    Dio dio,
    UpdateChannel channel,
    UpdateCredential? credential,
  ) async {
    final response = await dio.get<Object?>(
      latestVersionUrlFor(channel),
      options: Options(
        responseType: ResponseType.json,
        connectTimeout: const Duration(seconds: 5),
        sendTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        // 認証ヘッダーはこのリクエストにだけ載せる。共有クライアントの
        // 既定ヘッダーには入れないため、他の通信へは漏れない。
        headers: credential == null
            ? null
            : {'Authorization': credential.authorizationHeader},
      ),
    );
    return LatestVersion.tryParse(response.data);
  }

  static bool _isAuthFailure(Object error) {
    if (error is! DioException) return false;
    final statusCode = error.response?.statusCode;
    return statusCode == 401 || statusCode == 403;
  }

  /// 通知すべき最新版があれば返す。なければ null。
  /// 取得失敗（オフライン・503 等）も null として扱う。
  Future<LatestVersion?> check({required int currentBuildNumber}) async {
    var channel = await _channelStore.loadChannel();
    LatestVersion? latest;
    try {
      if (channel == UpdateChannel.early) {
        final credential = await _channelStore.loadCredential();
        if (credential == null) {
          // 認証情報がなければ早めの判定はできないため通常へ戻す。
          channel = UpdateChannel.standard;
          latest = await _fetcher(channel, null);
        } else {
          try {
            latest = await _fetcher(channel, credential);
          } catch (error) {
            if (!_isAuthFailure(error)) rethrow;
            // 認証失敗時は通常の判定へ戻す。記録キーも通常側を使う。
            channel = UpdateChannel.standard;
            latest = await _fetcher(channel, null);
          }
        }
      } else {
        latest = await _fetcher(channel, null);
      }
    } catch (_) {
      return null;
    }
    if (latest == null) return null;
    final effectiveLatest = latest.copyWith(channel: channel);
    final key = dismissedBuildKeyFor(channel);
    int? dismissed;
    try {
      final prefs = await SharedPreferences.getInstance();
      try {
        dismissed = prefs.getInt(key);
      } catch (_) {
        // 型破損した記録は削除して自己修復する。
        await prefs.remove(key);
      }
    } catch (_) {
      return null;
    }
    final notify = shouldNotifyUpdate(
      currentBuildNumber: currentBuildNumber,
      latestBuildNumber: effectiveLatest.buildNumber,
      dismissedBuildNumber: dismissed,
    );
    return notify ? effectiveLatest : null;
  }

  /// 「このバージョンでは二度と表示しない」を選んだビルド番号を記憶する。
  ///
  /// [channel] は通知を取得した受け取り方。認証失敗で通常へ戻した
  /// 通知は通常側へ記録される。
  Future<void> recordDismissed(
    int buildNumber, {
    UpdateChannel channel = UpdateChannel.standard,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(dismissedBuildKeyFor(channel), buildNumber);
  }

  /// 更新報告ポップアップを出すべきか判定し、現在ビルドを記録する。
  ///
  /// ローカル比較のみで完結し、ネットワーク成否に依存しない。
  /// 記録は選択中の受け取り方ごとに分ける。前回記録があり現在が
  /// 大きい場合のみ true。記録は表示前に済ませるため、表示中に
  /// 終了しても再表示しない。初回インストール（記録なし）と
  /// ダウングレード時は false で、現在値へ同期するだけ。
  Future<bool> consumeUpdateReport({
    required int currentBuildNumber,
    UpdateChannel? channel,
  }) async {
    try {
      final effectiveChannel = channel ?? await _channelStore.loadChannel();
      final key = lastSeenBuildKeyFor(effectiveChannel);
      final prefs = await SharedPreferences.getInstance();
      int? lastSeen;
      try {
        lastSeen = prefs.getInt(key);
      } catch (_) {
        // 型破損した記録は削除して自己修復する（初回扱いになる）。
        await prefs.remove(key);
      }
      if (lastSeen != currentBuildNumber) {
        await prefs.setInt(key, currentBuildNumber);
      }
      return lastSeen != null && currentBuildNumber > lastSeen;
    } catch (_) {
      return false;
    }
  }
}
