import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/update_models.dart';
import 'update_channel_store.dart';

/// 最新版情報の取得先（通常）。iOS / Android 共通。
const String latestVersionUrl = 'https://kotone.hisameria.com/version.json';

/// 最新版情報の取得先（早めに受け取る場合）。認証は不要。
const String earlyLatestVersionUrl =
    'https://kotone.hisameria.com/early/version.json';

/// ダウンロードボタンで開く配布ページ（通常）。
const String downloadPageUrl = 'https://kotone.hisameria.com/';

/// ダウンロードボタンで開く配布ページ（早めに受け取る場合）。
const String earlyDownloadPageUrl = 'https://kotone.hisameria.com/early/';

/// 更新内容の一覧ページ。
const String changelogUrl = 'https://kotone.hisameria.com/changelog';

/// 版ごとのリリースノート一覧 JSON（公開、認証なし）。
const String changelogJsonUrl = 'https://kotone.hisameria.com/changelog.json';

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

/// 最後に確認できた安定版のビルド番号を記録するキー。
///
/// インストール済みビルドの素性判定（安定版より新しければ早期版）に
/// 使う。起動時の更新確認で更新し、設定のバージョン行はこの記録で判定する。
const String stableBuildKey = 'update_stable_build';

/// 旧版で受け取り方「早め」用に分けていた前回起動ビルドのキー。
///
/// 前回起動ビルドの記録は受け取り方に関係なく共通（[lastSeenBuildKey]）
/// になったため、移行時の引き継ぎにだけ使う。
const String earlyLastSeenBuildKey = 'update_last_seen_build_early';

/// 受け取り方ごとの「二度と表示しない」記録キー。
String dismissedBuildKeyFor(UpdateChannel channel) =>
    channel == UpdateChannel.early ? earlyDismissedBuildKey : dismissedBuildKey;

/// 受け取り方ごとの最新版情報の取得先。
String latestVersionUrlFor(UpdateChannel channel) =>
    channel == UpdateChannel.early ? earlyLatestVersionUrl : latestVersionUrl;

/// 受け取り方ごとの配布ページ。
String downloadPageUrlFor(UpdateChannel channel) =>
    channel == UpdateChannel.early ? earlyDownloadPageUrl : downloadPageUrl;

/// `version.json` の取得処理。テストでは差し替える。
///
/// 認証失敗（401 / 403）は例外として投げ、呼び出し側で通常の
/// 判定へ戻す（移行期に配布側がまだ認証必須の場合の防御）。
/// それ以外の取得失敗も例外でよい。
typedef LatestVersionFetcher = Future<LatestVersion?> Function(
  UpdateChannel channel,
);

/// `changelog.json` の取得処理。テストでは差し替える。
typedef ChangelogFetcher = Future<ChangelogFeed?> Function();

/// 起動時のアップデート確認。
///
/// 取得失敗・不正な応答はすべて null として扱い、呼び出し側は沈黙する。
/// 早めの受け取り方で認証失敗（401・403）になった場合は、
/// 通常の受け取り方で判定し直す。
class UpdateChecker {
  UpdateChecker({
    required Dio dio,
    LatestVersionFetcher? fetcher,
    ChangelogFetcher? changelogFetcher,
    UpdateChannelStore? channelStore,
  }) : _fetcher = fetcher ?? ((channel) => _fetch(dio, channel)),
       _changelogFetcher = changelogFetcher ?? (() => _fetchChangelog(dio)),
       _channelStore = channelStore ?? UpdateChannelStore();

  final LatestVersionFetcher _fetcher;
  final ChangelogFetcher _changelogFetcher;
  final UpdateChannelStore _channelStore;

  static Future<ChangelogFeed?> _fetchChangelog(Dio dio) async {
    final response = await dio.get<Object?>(
      changelogJsonUrl,
      options: Options(
        responseType: ResponseType.json,
        connectTimeout: const Duration(seconds: 5),
        sendTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
    var data = response.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    return ChangelogFeed.tryParse(data);
  }

  /// `/changelog.json` を取得する。失敗時は null を返す。
  Future<ChangelogFeed?> fetchChangelog() async {
    try {
      return await _changelogFetcher();
    } catch (_) {
      return null;
    }
  }

  /// 公開中の安定版ビルド番号を取得し、記録して返す。
  ///
  /// 受け取り方によらず通常の `version.json`（認証なし）を見る。
  /// 取得できなければ null（判定は不明＝通常表記に倒す）。
  Future<int?> fetchStableBuildNumber() async {
    try {
      final latest = await _fetcher(UpdateChannel.standard);
      if (latest == null) return null;
      await _cacheStableBuildNumber(latest.buildNumber);
      return latest.buildNumber;
    } catch (_) {
      return null;
    }
  }

  /// 記録済みの安定版ビルド番号。無ければ null。
  Future<int?> loadCachedStableBuildNumber() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return _readBuild(prefs, stableBuildKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> _cacheStableBuildNumber(int buildNumber) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(stableBuildKey, buildNumber);
    } catch (_) {}
  }

  static Future<LatestVersion?> _fetch(Dio dio, UpdateChannel channel) async {
    final response = await dio.get<Object?>(
      latestVersionUrlFor(channel),
      options: Options(
        responseType: ResponseType.json,
        connectTimeout: const Duration(seconds: 5),
        sendTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
    // 配布サイトが JSON 以外の Content-Type で返すと Dio は文字列のまま
    // 渡すため、自前でデコードする（失敗時は null で沈黙）。
    var data = response.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    return LatestVersion.tryParse(data);
  }

  static bool _isAuthFailure(Object error) {
    if (error is! DioException) return false;
    final statusCode = error.response?.statusCode;
    return statusCode == 401 || statusCode == 403;
  }

  /// 通知すべき最新版があれば返す。なければ null。
  /// 取得失敗（オフライン・503 等）も null として扱う。
  Future<LatestVersion?> check({required int currentBuildNumber}) async {
    // 旧版が保存した認証情報の後始末。受け取り方によらず毎回試行するが、
    // 更新確認は待たせない。失敗しても次回起動で再試行する。
    unawaited(_channelStore.clearLegacyCredential());
    var channel = await _channelStore.loadChannel();
    LatestVersion? latest;
    try {
      if (channel == UpdateChannel.early) {
        try {
          latest = await _fetcher(channel);
        } catch (error) {
          if (!_isAuthFailure(error)) rethrow;
          // 配布側がまだ認証必須な移行期は通常の判定へ戻す。
          // 記録キーも通常側を使う。
          channel = UpdateChannel.standard;
          latest = await _fetcher(channel);
        }
      } else {
        latest = await _fetcher(channel);
      }
    } catch (_) {
      return null;
    }
    if (latest == null) return null;
    if (channel == UpdateChannel.standard) {
      await _cacheStableBuildNumber(latest.buildNumber);
    }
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

  /// Fetches the latest version for the user's selected update channel without
  /// applying the "don't show again" filter. Used for manual update checks.
  Future<LatestVersion?> fetchLatestForSelectedChannel() async {
    var channel = await _channelStore.loadChannel();
    LatestVersion? latest;
    try {
      if (channel == UpdateChannel.early) {
        try {
          latest = await _fetcher(channel);
        } catch (error) {
          if (!_isAuthFailure(error)) rethrow;
          channel = UpdateChannel.standard;
          latest = await _fetcher(channel);
        }
      } else {
        latest = await _fetcher(channel);
      }
    } catch (_) {
      return null;
    }
    if (latest == null) return null;
    if (channel == UpdateChannel.standard) {
      await _cacheStableBuildNumber(latest.buildNumber);
    }
    return latest.copyWith(channel: channel);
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
  /// 記録は端末に入っているビルドの記録なので受け取り方に関係なく共通
  /// （受け取り方を切り替えても同じ更新を二度報告しない）。前回記録が
  /// あり現在が大きい場合のみ true。記録は表示前に済ませるため、表示中に
  /// 終了しても再表示しない。初回インストール（記録なし）と
  /// ダウングレード時は false で、現在値へ同期するだけ。
  Future<bool> consumeUpdateReport({required int currentBuildNumber}) async {
    final previous = await consumeUpdateReportPreviousBuild(
      currentBuildNumber: currentBuildNumber,
    );
    return previous != null;
  }

  /// [consumeUpdateReport] と同じ判定・記録をし、更新報告を出すときは
  /// 前回起動時のビルド番号（出さないときは null）を返す。
  /// 前回から今回までの版の更新内容を選ぶのに使う。
  Future<int?> consumeUpdateReportPreviousBuild({
    required int currentBuildNumber,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final common = _readBuild(prefs, lastSeenBuildKey);
      final legacyEarly = _readBuild(prefs, earlyLastSeenBuildKey);
      // 旧版で両方に記録がある場合は、端末に入っていた新しい方を採る。
      final lastSeen = (common != null && legacyEarly != null)
          ? (common > legacyEarly ? common : legacyEarly)
          : (common ?? legacyEarly);
      if (prefs.containsKey(earlyLastSeenBuildKey)) {
        // 旧版の「早め」側の記録は共通キーへ引き継いで削除する。
        await prefs.remove(earlyLastSeenBuildKey);
      }
      // 引き継ぎ直後（共通キーなし）は値が同じでも書き込み、記録を失わない。
      if (lastSeen != currentBuildNumber || common != currentBuildNumber) {
        await prefs.setInt(lastSeenBuildKey, currentBuildNumber);
      }
      return lastSeen != null && currentBuildNumber > lastSeen
          ? lastSeen
          : null;
    } catch (_) {
      return null;
    }
  }

  /// 記録済みビルド番号を読む。型破損した記録は削除して null（初回扱い）。
  /// 0 以下の値も破損として同じく削除し、null に倒す。
  static int? _readBuild(SharedPreferences prefs, String key) {
    try {
      final value = prefs.getInt(key);
      if (value != null && value <= 0) {
        unawaited(prefs.remove(key));
        return null;
      }
      return value;
    } catch (_) {
      unawaited(prefs.remove(key));
      return null;
    }
  }
}
