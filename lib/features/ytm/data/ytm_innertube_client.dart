import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/diagnostics/device_log.dart';
import '../../auth/data/sapisid_hash.dart';
import '../../auth/domain/auth_models.dart';
import '../../station/data/station_live_chat_parser.dart';
import '../../station/domain/station_live_chat_models.dart';
import '../domain/video_pairing_models.dart';
import '../domain/ytm_episode_models.dart';
import '../domain/ytm_models.dart';
import 'premium_stream_resolver.dart';
import 'ytm_feedback_api.dart';
import 'ytm_innertube_parser.dart';
import 'ytm_live_chat_api.dart';
import 'ytm_live_availability_api.dart';
import 'ytm_live_stream_api.dart';
import 'ytm_pairing_matcher.dart';
import 'ytm_playback_stream_api.dart';
import 'ytm_playlist_api.dart';
import 'ytm_podcast_api.dart';
import 'ytm_podcast_parser.dart';
import 'ytm_url_resolve_api.dart';
import 'ytm_video_api.dart';

/// 再生履歴の 1 再生分のセッション（再生時間の報告に使う）。
class YtmPlaybackHistorySession {
  const YtmPlaybackHistorySession({
    required this.cpn,
    required this.credentials,
    this.watchtimeUrl,
  });

  /// 再生セッション識別子（記録と再生時間の報告で共通）。
  final String cpn;

  /// 記録時の認証情報（報告時にログアウト・切替していても同じアカウントへ）。
  final YtmAuthCredentials credentials;

  /// 再生時間の報告先（応答に無ければ null で報告しない）。
  final String? watchtimeUrl;
}

/// 認証が必要な操作を未ログイン状態で呼んだ。
class YtmAuthRequiredException implements Exception {
  const YtmAuthRequiredException([this.operation = '']);

  final String operation;

  @override
  String toString() => 'YtmAuthRequiredException($operation)';
}

/// アーティストの登録・解除に失敗した（公式が成功の確認アクションを返さなかった）。
class YtmSubscriptionException implements Exception {
  const YtmSubscriptionException(this.reason);

  final String reason;

  @override
  String toString() => 'YtmSubscriptionException($reason)';
}

/// YouTube Music InnerTube API クライアントの抽象インターフェース。
abstract interface class YtmApiClient {
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken});

  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken});

  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  });

  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  });

  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  });

  /// 楽曲一覧（プレイリスト・アルバム等）を全ページ取得する。
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  });

  /// 楽曲一覧を、最初のページから順に累積で流す（先頭ページを先に表示し、
  /// 続きを後から足すため）。
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  });

  /// アルバム・プレイリスト画面の見出しと曲（またはカード）を、最初の
  /// ページから順に累積で流す。続きの取得に失敗したらそこまでで終える。
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  });

  /// アーティスト画面（見出しと棚）を取得する。
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  });

  /// アーティスト画面の新曲・注目カードを匿名 IOS_MUSIC で取得する。
  /// Web 版では通信せず空リストを返す。
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  });

  /// アーティストのチャンネル登録・解除を行う（ログイン時のみ）。
  Future<void> setArtistSubscription(
    String channelId, {
    required bool subscribed,
    CancelToken? cancelToken,
  });

  /// ログイン中のアカウントの YouTube Music 再生履歴に [videoId] の再生を
  /// 記録し（Recap の集計元）、再生時間の報告に使うセッションを返す。
  /// 記録できなければ null。失敗は例外にしない（キャンセルのみ再送出）。
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  });

  /// [session] の再生で実際に聴いた区間（曲内の秒）を報告する。
  /// 報告できたら true。失敗は例外にしない。
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  });

  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  });

  /// 音声ストリームを解決する。
  ///
  /// [track] が渡され、同一 videoId の匿名経路が UNPLAYABLE
  /// （Music Premium 限定曲など）の場合は、曲名・アーティスト・再生時間が
  /// 一致する代替動画（MV 等）を検索して音源だけ差し替える
  /// フォールバックが働く。キャッシュ済みの代替も同一 videoId の経路を
  /// 試した後の代替フェーズで最初に試す。
  ///
  /// [allowPremium] が false の場合は Premium 経路を使わず、匿名経路のみで
  /// 解決する（再生失敗時の回復など、Premium 経路の再試行を避けたい場合）。
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  });

  Future<YtmAccountInfo?> fetchAccountInfo({
    YtmAuthCredentials? overrideCredentials,
    CancelToken? cancelToken,
  });

  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken});

  /// ライブラリ画面（既定・各フィルタタブ・ソート reload continuation）を取得する。
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  });

  /// YouTube Music の feedbackEndpoint（ピン留め／解除など）を送信する（ログイン時のみ）。
  Future<bool> sendFeedback(String feedbackToken, {CancelToken? cancelToken});

  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken});

  /// ログイン中のアカウントの YouTube Music 再生履歴（新しい順、最初の
  /// 1 ページ、最大 [YtmInnerTubeClient.maxPlaybackHistoryTracks] 曲）。
  /// 未ログイン・Web 版・認証停止中など取得できない場合は通信せず null。
  /// 通信や解析の失敗は例外として返す。
  Future<List<YtmTrack>?> fetchPlaybackHistory({CancelToken? cancelToken});

  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  });
}

/// 曲クレジット取得に対応するクライアント。
abstract interface class YtmCreditsApi {
  Future<List<YtmSongCredit>> fetchSongCredits(
    String videoId, {
    CancelToken? cancelToken,
  });
}

/// Optional interface for fetching a track's exact numeric like count.
abstract interface class YtmTrackLikeCountApi {
  Future<int?> fetchTrackLikeCount(String videoId, {CancelToken? cancelToken});
}

/// Searches without the account, so that results are not personalised.
abstract interface class YtmSignedOutSearchApi {
  /// Always empty on the web, where the proxy adds the account.
  Future<List<YtmTrack>> searchSignedOut(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  });
}

/// Paginated YouTube Music search API.
abstract interface class YtmSearchPageApi {
  Future<YtmSearchPage> searchPage(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  });

  Future<YtmSearchPage> fetchSearchContinuation(
    String continuation, {
    CancelToken? cancelToken,
  });
}

/// 匿名ゲストおよび Google アカウント連携で動作する YouTube Music InnerTube API クライアント。
class YtmInnerTubeClient
    implements
        YtmApiClient,
        YtmPlaylistApi,
        YtmCreditsApi,
        YtmTrackLikeCountApi,
        YtmLiveStreamApi,
        YtmLiveAvailabilityApi,
        YtmPlaybackStreamApi,
        YtmLiveChatApi,
        YtmPairingApi,
        YtmFeedbackApi,
        YtmPodcastApi,
        YtmSignedOutSearchApi,
        YtmSearchPageApi,
        YtmUrlResolveApi,
        YtmVideoStreamApi {
  /// 再生履歴として読む最大曲数。
  static const int maxPlaybackHistoryTracks = 50;

  static const int _maxPairingCacheEntries = 128;

  YtmInnerTubeClient({
    Dio? dio,
    bool? isWeb,
    bool? isIos,
    bool? preferNativeHls,
    this._credentialsProvider,
    this._highQualityAudioProvider,
    PremiumAudioResolver? premiumResolver,
    Duration? premiumTimeout,
    Duration? lastResortTimeout,
    Duration? anonymousTimeout,
    Duration? attemptTimeout,
  }) : _premiumTimeout = premiumTimeout ?? premiumResolveTimeout,
       _lastResortTimeout = lastResortTimeout ?? premiumLastResortTimeout,
       _anonymousTimeout = anonymousTimeout ?? anonymousResolveTimeout,
       _anonymousAttemptTimeout = attemptTimeout ?? anonymousAttemptTimeout,
       _dio = dio ?? Dio(),
       _isWeb = isWeb ?? kIsWeb,
       _isIos =
           isIos ??
           (!(isWeb ?? kIsWeb) && defaultTargetPlatform == TargetPlatform.iOS),
       _preferNativeHls =
           preferNativeHls ??
           (isIos ??
               (!(isWeb ?? kIsWeb) &&
                   defaultTargetPlatform == TargetPlatform.iOS)) {
    // Premium 経路は音質設定が配線されている場合のみ有効化する。
    // （テスト等で認証情報だけ渡された場合は匿名経路のみになる）
    // iOS も Android と同じく高音質設定なら第一候補・ウォームアップする
    // （0.1.42 の iOS 全曲再生不可は解読用 WebView が about:blank を
    // 読み込めなかったことが原因で、2026-12-14 に修正済み）。
    if (!_isWeb &&
        _credentialsProvider != null &&
        _highQualityAudioProvider != null) {
      _premiumResolver =
          premiumResolver ??
          PremiumStreamResolver(
            dio: _dio,
            credentialsProvider: _credentialsProvider,
            isIos: _isIos,
          );
    }
  }

  /// Premium 経路全体のタイムアウト予算。超えたら匿名経路へ落とす。
  /// ウォームアップ済みなら通常 1〜3 秒で解決する。
  static const Duration premiumResolveTimeout = Duration(seconds: 10);

  /// 匿名で再生できない曲の最後の手段としての認証経路の予算。
  /// iOS はウォームアップしないため、初回は解読器の準備（プレイヤー JS の
  /// 前処理）を含めて十数秒かかる。他に再生手段がないため長めに待つ。
  /// 匿名フェーズのデッドラインはこの間止める（Premium 経路は別枠）。
  static const Duration premiumLastResortTimeout = Duration(seconds: 25);

  /// 匿名解決フェーズ全体（visitorData 確保・同一 videoId の各経路・
  /// native HLS・キャッシュ済み代替・代替検索と候補解決）の総上限。
  /// Premium 経路の上限（[premiumResolveTimeout]）とは別枠で、解決全体の
  /// 最悪待ちは約 35 秒になる。
  static const Duration anonymousResolveTimeout = Duration(seconds: 25);

  /// 匿名解決フェーズ内の 1 試行（player／検索／native HLS 取得等）の上限。
  /// 実際の試行上限は総上限の残り時間で切り詰める。
  static const Duration anonymousAttemptTimeout = Duration(seconds: 10);

  /// Upper bound for the optional iOS native HLS manifest fetch once a direct
  /// progressive stream is already available. Kept short (#263 follow-up):
  /// this fetch sits sequentially between stream resolution and the first
  /// audio, so a slow manifest must fall back to the direct stream quickly
  /// instead of holding the spinner for up to 3 seconds.
  static const Duration hlsManifestTimeout = Duration(milliseconds: 1200);

  /// Upper bound for checking whether a direct stream is served to its end
  /// (#418). Runs alongside the HLS manifest fetch, so both share one wait.
  static const Duration rangeCheckTimeout = Duration(milliseconds: 1200);

  static const String webRemixClientVersion = '1.20250101.01.00';
  static const String webRemixUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';

  static const String iosClientVersion = '20.10.4';
  static const String iosUserAgent =
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

  static const String visionOsClientVersion = '1.02';
  static const String visionOsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String iosProducerClientVersion = '0.147.945';
  static const String iosProducerUserAgent =
      'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

  static const String iosMusicClientVersion = '8.49.3';
  static const String iosMusicUserAgent =
      'com.google.ios.youtubemusic/8.49.3 (iPhone16,2; U; CPU iOS 18_0 like Mac OS X;)';
  static const Duration artistHighlightsReceiveTimeout = Duration(seconds: 10);

  static const String webClientVersion = '2.20250101.01.00';
  static const String webLiveChatClientVersion = '2.20260401.00.00';
  static const Duration trackLikeCountReceiveTimeout = Duration(seconds: 8);

  final Dio _dio;
  final bool _isWeb;
  final bool _isIos;
  final bool _preferNativeHls;
  final YtmAuthCredentials? Function()? _credentialsProvider;
  final bool Function()? _highQualityAudioProvider;
  PremiumAudioResolver? _premiumResolver;
  final Duration _premiumTimeout;
  final Duration _lastResortTimeout;
  final Duration _anonymousTimeout;
  final Duration _anonymousAttemptTimeout;

  /// Premium 経路のソルバー／プレイヤーを先行取得する。
  /// 高音質設定が有効な場合のみ動作し、再生をブロックしない。
  void warmUpPremiumAudio() {
    final resolver = _premiumResolver;
    if (resolver == null) return;
    if (!(_highQualityAudioProvider?.call() ?? false)) return;
    // ignore: discarded_futures
    resolver.warmUp();
  }

  String? _visitorData;
  String? _visitorAuthKey;

  /// 再生リクエスト専用の匿名 visitorData。
  ///
  /// 認証済みセッションの visitorData を認証ヘッダーなしで再生リクエストに
  /// 付けると特定の曲で弾かれるため、閲覧系の [_visitorData] と分離する。
  String? _playerVisitorData;

  /// Shared in-flight warm-up request for [_playerVisitorData].
  /// Always cleared in `finally` so failed warm-ups are never reused.
  Future<String?>? _visitorDataWarmUpFuture;
  CancelToken? _visitorDataWarmUpToken;
  Timer? _visitorDataWarmUpTimer;

  /// Cancels any background warm-up work owned by this client.
  void dispose() {
    _visitorDataWarmUpTimer?.cancel();
    _visitorDataWarmUpTimer = null;
    if (_visitorDataWarmUpToken != null &&
        !_visitorDataWarmUpToken!.isCancelled) {
      _visitorDataWarmUpToken!.cancel('client disposed');
    }
    _visitorDataWarmUpToken = null;
  }

  /// Pre-fetches anonymous [_playerVisitorData] in the background so the first
  /// anonymous playback (or Premium fallback) avoids a sequential browse RTT.
  /// Deduplicates concurrent calls, never throws, and retries on next call if
  /// a previous attempt returned null.
  Future<void> warmUpPlayerVisitorData() {
    final cached = _playerVisitorData;
    if (cached != null && cached.isNotEmpty) {
      return Future<void>.value();
    }
    final existing = _visitorDataWarmUpFuture;
    if (existing != null) {
      return existing.then((_) {});
    }
    final future = _fetchWarmUpPlayerVisitorData();
    _visitorDataWarmUpFuture = future;
    return future.then((_) {});
  }

  Future<String?> _fetchWarmUpPlayerVisitorData() async {
    final token = CancelToken();
    _visitorDataWarmUpToken = token;
    final timer = Timer(_anonymousAttemptTimeout, () {
      if (!token.isCancelled) token.cancel('visitorData warm-up timeout');
    });
    _visitorDataWarmUpTimer = timer;
    try {
      final vd = await _requestAnonymousVisitorData(token);
      if (vd != null && vd.isNotEmpty) {
        _playerVisitorData ??= vd;
      }
      return vd;
    } catch (_) {
      return null;
    } finally {
      timer.cancel();
      if (identical(_visitorDataWarmUpTimer, timer)) {
        _visitorDataWarmUpTimer = null;
      }
      if (identical(_visitorDataWarmUpToken, token)) {
        _visitorDataWarmUpToken = null;
      }
      _visitorDataWarmUpFuture = null;
    }
  }

  /// 代替 videoId のセッション内キャッシュ（元の videoId → 代替 videoId）。
  ///
  /// Premium 限定曲などで匿名経路が再生不可の場合に、検索で見つけた
  /// 代替（MV 等）を次回から使う。ただし同一 videoId の経路より前に
  /// 直行させず、代替フェーズで最初に試す。成功時のみ格納し、永続化しない。
  final Map<String, String> _alternativeVideoIds = {};

  /// Session-scoped LRU cache for resolved song/video pairings.
  final LinkedHashMap<String, YtmTrackPairing> _pairingCache =
      LinkedHashMap<String, YtmTrackPairing>();
  String? _pairingCacheAuthKey;

  /// 音声ストリーム URL を Web 実行時のみ同一オリジン Range プロキシへ変換する。
  static String resolvePlaybackUrl(String rawUrl, {bool isWeb = kIsWeb}) {
    final trimmed = rawUrl.trim();
    if (!isWeb || trimmed.isEmpty) {
      return trimmed;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https') {
      return trimmed;
    }
    final host = uri.host.toLowerCase();
    if (host == 'googlevideo.com' || host.endsWith('.googlevideo.com')) {
      return '/api/stream-proxy?url=${Uri.encodeQueryComponent(trimmed)}';
    }
    return trimmed;
  }

  /// HLS マスタープレイリスト URL を Web 実行時のみ音声専用 HLS プロキシへ変換する。
  static String resolveHlsPlaybackUrl(String rawUrl, {bool isWeb = kIsWeb}) {
    final trimmed = rawUrl.trim();
    if (!isWeb || trimmed.isEmpty) {
      return trimmed;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https') {
      return trimmed;
    }
    final host = uri.host.toLowerCase();
    if (host == 'googlevideo.com' || host.endsWith('.googlevideo.com')) {
      return '/api/hls-proxy/audio.m3u8?url=${Uri.encodeQueryComponent(trimmed)}';
    }
    return trimmed;
  }

  /// アートワーク URL を Web CanvasKit / Skwasm 向けにプロキシ経由へ変換する。
  static String? resolveArtworkUrl(String? rawUrl, {bool isWeb = kIsWeb}) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    if (!isWeb) {
      return trimmed;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https') {
      return trimmed;
    }
    final host = uri.host.toLowerCase();
    if (host == 'ytimg.com' ||
        host.endsWith('.ytimg.com') ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com') ||
        host == 'gstatic.com' ||
        host.endsWith('.gstatic.com') ||
        host == 'ggpht.com' ||
        host.endsWith('.ggpht.com')) {
      return '/api/stream-proxy?url=${Uri.encodeQueryComponent(trimmed)}';
    }
    return trimmed;
  }

  /// ホームの続き取得の上限ページ数。「一緒に聴く」棚が続き側にあると
  /// ステーション一覧に入らなかったため（#112）、初回応答の棚数によらず
  /// 続きを辿る。際限なく辿るとホーム表示が重くなるので、対象棚が
  /// 見つかった時点で止め、見つからなくてもこのページ数で打ち切る。
  static const int maxHomeContinuationPages = 4;

  /// ホーム棚の総数の上限（続きを辿っても際限なく増やさない）。
  static const int maxHomeShelves = 24;

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async {
    final json = await _postWebRemix(
      'browse',
      body: {'browseId': 'FEmusic_home'},
      cancelToken: cancelToken,
    );
    final shelves = [...YtmInnerTubeParser.parseBrowseShelves(json)];
    final firstPageShelves = shelves.length;
    var token = YtmInnerTubeParser.extractContinuationToken(json);
    final continuationAvailable = token != null;
    var continuationPages = 0;
    var continuationFailed = false;
    final seenTokens = <String>{};
    while (token != null &&
        continuationPages < maxHomeContinuationPages &&
        shelves.length < maxHomeShelves &&
        seenTokens.add(token) &&
        !shelves.any((s) => s.isListenTogether)) {
      final Map<String, dynamic> contJson;
      try {
        contJson = await _postWebRemix(
          'browse',
          body: {'continuation': token},
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        continuationFailed = true;
        break;
      } catch (_) {
        continuationFailed = true;
        break;
      }
      continuationPages++;
      try {
        shelves.addAll(YtmInnerTubeParser.parseBrowseShelves(contJson));
        token = YtmInnerTubeParser.extractContinuationToken(contJson);
      } catch (_) {
        // 続き応答の解析に失敗しても、取得済みの棚でホームを表示する。
        continuationFailed = true;
        break;
      }
    }
    final stationItems = shelves
        .expand((shelf) => shelf.items)
        .where((t) => t.isStation)
        .length;
    DeviceLog.write(
      'home',
      'shelves first=$firstPageShelves total=${shelves.length} '
          'contAvailable=$continuationAvailable contPages=$continuationPages '
          'contFailed=$continuationFailed '
          'listenTogether=${shelves.any((s) => s.isListenTogether)} '
          'more=${shelves.any((s) => s.isListenTogether && s.browseId != null)} '
          // 棚タイトルは出さない（個人化棚では曲名・アーティスト名・
          // 表示名が入り得るため）。件数と真偽値だけを残す。
          'stationItems=$stationItems',
    );
    return shelves;
  }

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async {
    final json = await _postWebRemix(
      'browse',
      body: {'browseId': 'FEmusic_explore'},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseBrowseShelves(json);
  }

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async {
    final page = await searchPage(
      query,
      filter: filter,
      cancelToken: cancelToken,
    );
    return page.items;
  }

  @override
  Future<YtmSearchPage> searchPage(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const YtmSearchPage();
    }
    final body = <String, dynamic>{
      'query': trimmed,
      if (filter.params != null) 'params': filter.params,
    };
    final json = await _postWebRemix(
      'search',
      body: body,
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseSearchPage(
      json,
      allowShelfContinuation: filter != YtmSearchFilter.all,
    );
  }

  @override
  Future<YtmSearchPage> fetchSearchContinuation(
    String continuation, {
    CancelToken? cancelToken,
  }) async {
    final trimmed = continuation.trim();
    if (trimmed.isEmpty) {
      return const YtmSearchPage();
    }
    final json = await _postWebRemix(
      'search',
      body: {'continuation': trimmed},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseSearchPage(json);
  }

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async {
    final body = <String, dynamic>{
      if (videoId.isNotEmpty) 'videoId': videoId,
      'isAudioOnly': true,
      'enablePersistentPlaylistPanel': true,
      if (playlistId != null && playlistId.isNotEmpty) 'playlistId': playlistId,
      if (params != null && params.isNotEmpty) 'params': params,
    };
    final json = await _postWebRemix(
      'next',
      body: body,
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseWatchNext(json);
  }

  /// Searches YouTube Music without any account credentials or signed-in
  /// visitor data so pairing lookups never pollute search history.
  @override
  Future<List<YtmTrack>> searchSignedOut(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    String hl = 'ja',
    String gl = 'JP',
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (_isWeb || trimmed.isEmpty) {
      return const [];
    }
    final body = <String, dynamic>{
      'query': trimmed,
      if (filter.params != null) 'params': filter.params,
    };
    final json = await _postWebRemixSignedOut(
      'search',
      body: body,
      hl: hl,
      gl: gl,
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseSearchResults(json);
  }

  @override
  void clearPairingCache() {
    _pairingCache.clear();
  }

  String _currentPairingAuthKey() {
    final creds = _credentialsProvider?.call();
    return (creds != null && creds.isValid)
        ? (creds.isServerManaged ? 'server' : creds.sapisid)
        : 'guest';
  }

  String _pairingCacheKey(String videoId, bool hideExplicit) =>
      '$videoId:${hideExplicit ? 1 : 0}';

  YtmTrackPairing? _getCachedPairing(String videoId, bool hideExplicit) {
    final authKey = _currentPairingAuthKey();
    if (_pairingCacheAuthKey != authKey) {
      _pairingCacheAuthKey = authKey;
      _pairingCache.clear();
      return null;
    }
    final key = _pairingCacheKey(videoId, hideExplicit);
    final hit = _pairingCache.remove(key);
    if (hit != null) {
      _pairingCache[key] = hit;
    }
    return hit;
  }

  void _putCachedPairing(
    YtmTrackPairing pairing, {
    required bool hideExplicit,
    String? extraVideoId,
  }) {
    final authKey = _currentPairingAuthKey();
    if (_pairingCacheAuthKey != authKey) {
      _pairingCacheAuthKey = authKey;
      _pairingCache.clear();
    }
    void store(String id) {
      if (id.isEmpty) return;
      final key = _pairingCacheKey(id, hideExplicit);
      _pairingCache.remove(key);
      _pairingCache[key] = pairing;
      while (_pairingCache.length > _maxPairingCacheEntries) {
        _pairingCache.remove(_pairingCache.keys.first);
      }
    }

    store(pairing.canonicalTrack.videoId);
    if (pairing.videoTrack != null) {
      store(pairing.videoTrack!.videoId);
    }
    if (extraVideoId != null) {
      store(extraVideoId);
    }
  }

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async {
    if (track.videoId.isEmpty) {
      return track.isVideoTrack
          ? YtmTrackPairing.videoOnly(track)
          : YtmTrackPairing.songOnly(track);
    }
    if (track.isLiveStream) {
      return YtmTrackPairing.videoOnly(track);
    }

    final cached = _getCachedPairing(track.videoId, hideExplicit);
    if (cached != null) return cached;

    var resolvedWatchNext = watchNext;
    if (resolvedWatchNext == null && _hasUsableCredentials()) {
      try {
        resolvedWatchNext = await fetchWatchNext(
          track.videoId,
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        resolvedWatchNext = null;
      } catch (_) {
        resolvedWatchNext = null;
      }
    }

    if (resolvedWatchNext != null) {
      final pair = resolvedWatchNext.counterpartsByPrimaryId[track.videoId];
      if (pair != null) {
        final pairing = _buildCounterpartPairing(track, pair);
        if (pairing != null) {
          _putCachedPairing(
            pairing,
            hideExplicit: hideExplicit,
            extraVideoId: track.videoId,
          );
          return pairing;
        }
      }

      final suppressFallback =
          (resolvedWatchNext.panelPrimaryVideoIds.contains(track.videoId) &&
              resolvedWatchNext.panelHasCounterpartSupport) ||
          resolvedWatchNext.wrappedPrimaryVideoIds.contains(track.videoId);
      if (suppressFallback) {
        final fallback = track.isVideoTrack
            ? YtmTrackPairing.videoOnly(track)
            : YtmTrackPairing.songOnly(track);
        _putCachedPairing(fallback, hideExplicit: hideExplicit);
        return fallback;
      }
    }

    // Signed-out search fallback (non-Premium, guest, or missing panel entry).
    if (track.isSongTrack) {
      final artists = YtmPairingMatcher.effectiveArtists(track);
      if (track.durationSeconds != null &&
          track.durationSeconds! > 0 &&
          artists.isNotEmpty) {
        try {
          final hits = await searchSignedOut(
            '${track.title} ${artists.first.name}',
            filter: YtmSearchFilter.videos,
            cancelToken: cancelToken,
          );
          final matched = YtmPairingMatcher.pickSureVideo(track, hits);
          if (matched != null) {
            final pairing = YtmTrackPairing.paired(
              songTrack: track,
              videoTrack: matched,
              videoOffsetMs: 0,
              fromOfficialCounterpart: false,
            );
            _putCachedPairing(pairing, hideExplicit: hideExplicit);
            return pairing;
          }
          final songOnly = YtmTrackPairing.songOnly(track);
          _putCachedPairing(songOnly, hideExplicit: hideExplicit);
          return songOnly;
        } on DioException catch (e) {
          if (e.type == DioExceptionType.cancel) rethrow;
          return YtmTrackPairing.songOnly(track);
        } catch (_) {
          return YtmTrackPairing.songOnly(track);
        }
      }
      final songOnly = YtmTrackPairing.songOnly(track);
      _putCachedPairing(songOnly, hideExplicit: hideExplicit);
      return songOnly;
    }

    if (track.isOfficialMusicVideo) {
      final artists = YtmPairingMatcher.effectiveArtists(track);
      final strippedTitle = YtmPairingMatcher.withoutArtistPrefix(
        YtmPairingMatcher.stripVideoMarkers(track.title),
        track,
      );
      if (strippedTitle.isNotEmpty && artists.isNotEmpty) {
        try {
          final hits = await searchSignedOut(
            '$strippedTitle ${artists.first.name}',
            filter: YtmSearchFilter.songs,
            hl: 'en',
            gl: 'US',
            cancelToken: cancelToken,
          );
          final matched = YtmPairingMatcher.pickSureSong(
            track,
            hits,
            hideExplicit: hideExplicit,
          );
          if (matched != null) {
            final pairing = YtmTrackPairing.paired(
              songTrack: matched,
              videoTrack: track,
              videoOffsetMs: 0,
              fromOfficialCounterpart: false,
            );
            _putCachedPairing(pairing, hideExplicit: hideExplicit);
            return pairing;
          }
          final videoOnly = YtmTrackPairing.videoOnly(track);
          _putCachedPairing(videoOnly, hideExplicit: hideExplicit);
          return videoOnly;
        } on DioException catch (e) {
          if (e.type == DioExceptionType.cancel) rethrow;
          return YtmTrackPairing.videoOnly(track);
        } catch (_) {
          return YtmTrackPairing.videoOnly(track);
        }
      }
      final videoOnly = YtmTrackPairing.videoOnly(track);
      _putCachedPairing(videoOnly, hideExplicit: hideExplicit);
      return videoOnly;
    }

    // UGC, official source music, podcast episodes, and other videos stay video-only.
    final videoOnly = YtmTrackPairing.videoOnly(track);
    _putCachedPairing(videoOnly, hideExplicit: hideExplicit);
    return videoOnly;
  }

  YtmTrackPairing? _buildCounterpartPairing(
    YtmTrack primary,
    YtmCounterpartPair pair,
  ) {
    if (primary.isSongTrack && pair.counterpart.isOfficialMusicVideo) {
      return YtmTrackPairing.paired(
        songTrack: primary,
        videoTrack: pair.counterpart,
        videoOffsetMs: pair.rawOffsetMs,
        fromOfficialCounterpart: true,
      );
    }
    if (primary.isVideoTrack &&
        pair.counterpart.musicVideoType == YtmMusicVideoType.atv) {
      return YtmTrackPairing.paired(
        songTrack: pair.counterpart,
        videoTrack: primary,
        videoOffsetMs: -pair.rawOffsetMs,
        fromOfficialCounterpart: true,
      );
    }
    return null;
  }

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    if (browseId.trim().isEmpty) {
      return const [];
    }
    final json = await _postWebRemix(
      'browse',
      body: {'browseId': browseId},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseBrowseShelves(json);
  }

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    // Web 版はプロキシ経由で Cookie を直接送れないため対象外。
    if (_isWeb || videoId.trim().isEmpty || !_hasUsableCredentials()) {
      return null;
    }
    final creds = _credentialsProvider!.call()!;
    try {
      // 認証済み WEB_REMIX の player 応答に、このアカウント用の記録 URL
      // （playbackTracking.videostatsPlaybackUrl / videostatsWatchtimeUrl）が入る。
      final json = await _postWebRemix(
        'player',
        body: {'videoId': videoId, 'contentCheckOk': true, 'racyCheckOk': true},
        cancelToken: cancelToken,
      );
      final session = YtmPlaybackHistorySession(
        cpn: _generateCpn(),
        credentials: creds,
        watchtimeUrl: YtmInnerTubeParser.extractStatsUrl(
          json,
          'videostatsWatchtimeUrl',
        ),
      );
      final playback = buildPlaybackStatsUri(
        YtmInnerTubeParser.extractStatsUrl(json, 'videostatsPlaybackUrl'),
        {..._statsCommonParams(session.cpn), 'cmt': '0'},
      );
      if (playback == null) {
        DeviceLog.write('history', 'no tracking url');
        return null;
      }
      await _sendStatsPing(playback, creds, cancelToken: cancelToken);
      DeviceLog.write('history', 'recorded');
      return session;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      DeviceLog.write(
        'history',
        'failed status=${e.response?.statusCode} type=${e.type.name}',
      );
      return null;
    } catch (e) {
      DeviceLog.write('history', 'failed error=${e.runtimeType}');
      return null;
    }
  }

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async {
    if (endSeconds <= startSeconds) return false;
    final st = startSeconds.toStringAsFixed(3);
    final et = endSeconds.toStringAsFixed(3);
    final target = buildPlaybackStatsUri(session.watchtimeUrl, {
      ..._statsCommonParams(session.cpn),
      'cmt': et,
      'st': st,
      'et': et,
    });
    if (target == null) return false;
    try {
      await _sendStatsPing(target, session.credentials);
      DeviceLog.write('history', 'watchtime sent');
      return true;
    } catch (e) {
      DeviceLog.write('history', 'watchtime failed error=${e.runtimeType}');
      return false;
    }
  }

  /// 公式 Web クライアントと同じ共通パラメータ（el は既定だと
  /// ショート扱いになるため detailpage を指定）。
  static Map<String, String> _statsCommonParams(String cpn) => {
    'ver': '2',
    'c': 'WEB_REMIX',
    'cpn': cpn,
    'el': 'detailpage',
  };

  Future<void> _sendStatsPing(
    Uri target,
    YtmAuthCredentials creds, {
    CancelToken? cancelToken,
  }) async {
    await _dio.getUri<void>(
      target,
      options: Options(
        headers: {
          ...SapisidHashGenerator.buildAuthHeaders(
            credentials: creds,
            isWeb: false,
          ),
          'User-Agent': webRemixUserAgent,
          'Origin': 'https://music.youtube.com',
          'Referer': 'https://music.youtube.com/',
        },
        responseType: ResponseType.bytes,
        // リダイレクト先へ Cookie・認証ヘッダーを渡さない（許可リストは
        // 最初の URL にしか効かないため、30x は失敗扱い）。
        followRedirects: false,
        validateStatus: (status) => status != null && status < 300,
      ),
      cancelToken: cancelToken,
    );
  }

  /// 再生記録 URL に公式クライアントと同じ追加パラメータを付ける。
  /// Cookie を送るため、https の YouTube ドメイン以外は拒否する。
  @visibleForTesting
  static Uri? buildPlaybackStatsUri(
    String? baseUrl,
    Map<String, String> params,
  ) {
    if (baseUrl == null || baseUrl.isEmpty) return null;
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || uri.scheme != 'https') return null;
    if (uri.userInfo.isNotEmpty || (uri.hasPort && uri.port != 443)) {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (host != 'youtube.com' && !host.endsWith('.youtube.com')) return null;
    // 既存のクエリ（同名キーの複数値も）を保ち、指定キーだけ上書きする。
    final merged = <String, List<String>>{
      for (final e in uri.queryParametersAll.entries) e.key: e.value,
      for (final e in params.entries) e.key: [e.value],
    };
    return uri.replace(queryParameters: merged);
  }

  static const String _cpnAlphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

  /// 再生セッション識別子（client playback nonce、16 文字）。
  static String _generateCpn() {
    final random = Random.secure();
    return String.fromCharCodes(
      List.generate(
        16,
        (_) => _cpnAlphabet.codeUnitAt(random.nextInt(_cpnAlphabet.length)),
      ),
    );
  }

  /// 楽曲一覧の取得上限（曲数・ページ数）。巨大なプレイリストで
  /// 際限なく取得し続けないための安全弁。
  static const int maxBrowseTracks = 5000;
  static const int maxBrowsePages = 60;

  @override
  Future<List<YtmTrack>> fetchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async {
    var tracks = const <YtmTrack>[];
    await for (final page in watchBrowseTracks(
      browseId,
      params: params,
      cancelToken: cancelToken,
    )) {
      tracks = page;
    }
    return tracks;
  }

  @override
  Stream<List<YtmTrack>> watchBrowseTracks(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) {
    if (browseId.trim().isEmpty) {
      return Stream.value(const []);
    }
    return _watchPagedBrowseTracks({
      'browseId': browseId,
      if (params != null && params.isNotEmpty) 'params': params,
    }, cancelToken: cancelToken);
  }

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) {
    if (browseId.trim().isEmpty) {
      return Stream.value(
        const YtmCollectionPage(header: YtmCollectionHeader(), items: []),
      );
    }
    return _watchPagedBrowse(
      {
        'browseId': browseId,
        if (params != null && params.isNotEmpty) 'params': params,
      },
      browseId: browseId,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<YtmArtistPage> fetchArtist(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    final json = await _postWebRemix(
      'browse',
      body: {'browseId': browseId},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseArtistPage(json, browseId: browseId);
  }

  /// 曲のクレジット（作詞・作曲など）を取得する。クレジットページが
  /// 無い曲（MV・アップロード等）は空リスト。
  @override
  Future<List<YtmSongCredit>> fetchSongCredits(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    final id = videoId.trim();
    if (id.isEmpty) return const [];
    try {
      final json = await _postWebRemix(
        'browse',
        body: {'browseId': 'MPTC$id'},
        cancelToken: cancelToken,
      );
      return parseSongCredits(json);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return const [];
      rethrow;
    }
  }

  /// クレジット応答の解析（dismissableDialogRenderer の sections）。
  static List<YtmSongCredit> parseSongCredits(Map<String, dynamic> json) {
    Map<dynamic, dynamic>? dialog;
    void visit(Object? node) {
      if (dialog != null) return;
      if (node is Map) {
        final found = node['dismissableDialogRenderer'];
        if (found is Map) {
          dialog = found;
          return;
        }
        for (final value in node.values) {
          visit(value);
          if (dialog != null) return;
        }
      } else if (node is List) {
        for (final value in node) {
          visit(value);
          if (dialog != null) return;
        }
      }
    }

    visit(json);
    final sections = dialog?['sections'];
    if (sections is! List) return const [];
    String textOf(Object? node) {
      if (node is Map) {
        final simple = node['simpleText'];
        if (simple is String) return simple;
        final runs = node['runs'];
        if (runs is List) {
          return runs
              .whereType<Map>()
              .map((r) => r['text'])
              .whereType<String>()
              .join();
        }
      }
      return '';
    }

    final credits = <YtmSongCredit>[];
    for (final raw in sections) {
      if (raw is! Map) continue;
      final section = raw['dismissableDialogContentSectionRenderer'];
      if (section is! Map) continue;
      final names = textOf(section['subtitle'])
          .split('\n')
          .map((n) => n.trim())
          .where((n) => n.isNotEmpty)
          .toList();
      if (names.isEmpty) continue;
      credits.add(
        YtmSongCredit(role: textOf(section['title']).trim(), names: names),
      );
    }
    return credits;
  }

  @override
  Future<List<YtmArtistHighlight>> fetchArtistHighlights(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    final id = browseId.trim();
    if (_isWeb || id.isEmpty) return const [];
    final json = await _postMusicAppBrowse(id, cancelToken: cancelToken);
    return YtmInnerTubeParser.parseArtistHighlights(json);
  }

  @override
  Future<void> setArtistSubscription(
    String channelId, {
    required bool subscribed,
    CancelToken? cancelToken,
  }) async {
    final creds = _credentialsProvider?.call();
    if (creds == null || !creds.isValid) {
      throw const YtmAuthRequiredException('subscription');
    }
    final id = channelId.trim();
    if (id.isEmpty) {
      throw const YtmSubscriptionException('empty_channel_id');
    }
    final endpoint = subscribed
        ? 'subscription/subscribe'
        : 'subscription/unsubscribe';
    final json = await _postWebRemix(
      endpoint,
      body: {
        'channelIds': [id],
      },
      cancelToken: cancelToken,
    );
    if (json['error'] != null) {
      DeviceLog.write('artist', 'subscription failed api_error');
      throw const YtmSubscriptionException('api_error');
    }
    final actions = json['actions'];
    var confirmed = false;
    if (actions is List) {
      for (final rawAction in actions) {
        if (rawAction is! Map) continue;
        final update =
            rawAction['updateSubscribeButtonAction'] ??
            rawAction['updateSubscribeButtonCommand'];
        if (update is Map && update['subscribed'] == subscribed) {
          confirmed = true;
          break;
        }
      }
    }
    if (!confirmed) {
      DeviceLog.write('artist', 'subscription failed missing_confirmation');
      throw const YtmSubscriptionException('missing_confirmation');
    }
    DeviceLog.write('artist', 'subscription ok subscribed=$subscribed');
  }

  /// 公式アプリ（IOS_MUSIC）向けの匿名 browse 問い合わせ（新曲カード用）。
  Future<Map<String, dynamic>> _postMusicAppBrowse(
    String browseId, {
    CancelToken? cancelToken,
  }) async {
    final url = _buildEndpointUrl(hostAlias: 'music', endpoint: 'browse');
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'IOS_MUSIC',
          'clientVersion': iosMusicClientVersion,
          'hl': 'ja',
          'gl': 'JP',
        },
      },
      'browseId': browseId,
    };
    final response = await _dio.post<Map<String, dynamic>>(
      url,
      data: payload,
      options: Options(
        headers: const {
          'Content-Type': 'application/json',
          'User-Agent': iosMusicUserAgent,
          'X-YouTube-Client-Name': '26',
          'X-YouTube-Client-Version': iosMusicClientVersion,
        },
        receiveTimeout: artistHighlightsReceiveTimeout,
      ),
      cancelToken: cancelToken,
    );
    return response.data ?? const <String, dynamic>{};
  }

  /// 最初のページを取得して流し、棚の continuation を辿って続きを
  /// 累積で流す。続きの取得に失敗した場合はそこまでで打ち切る
  /// （先頭ページの失敗だけを呼び出し側へ伝える）。
  ///
  /// [strict] では続きの取得失敗も例外として伝える（キャッシュへ書く
  /// いいね一覧が、部分結果を完全な結果として保存しないため）。
  Stream<List<YtmTrack>> _watchPagedBrowseTracks(
    Map<String, dynamic> body, {
    CancelToken? cancelToken,
    bool strict = false,
  }) {
    return _watchPagedBrowse(
      body,
      cancelToken: cancelToken,
      strict: strict,
    ).map((page) => page.items);
  }

  Stream<YtmCollectionPage> _watchPagedBrowse(
    Map<String, dynamic> body, {
    String? browseId,
    CancelToken? cancelToken,
    bool strict = false,
  }) async* {
    final json = await _postWebRemix(
      'browse',
      body: body,
      cancelToken: cancelToken,
    );
    final header = YtmInnerTubeParser.parseCollectionHeader(json);
    List<YtmTrack> withContext(List<YtmTrack> tracks) => browseId == null
        ? tracks
        : YtmInnerTubeParser.applyCollectionContext(
            tracks,
            browseId: browseId,
            header: header,
          );
    final tracks = [...withContext(YtmInnerTubeParser.parseBrowseTracks(json))];
    var token = YtmInnerTubeParser.extractBrowseTracksContinuation(json);
    YtmCollectionPage page({required bool complete}) => YtmCollectionPage(
      header: header,
      items: List.unmodifiable(tracks),
      isComplete: complete,
      isTruncated: complete && token != null,
    );
    if (token == null) {
      yield page(complete: true);
      return;
    }
    yield page(complete: false);

    final seenTokens = <String>{};
    var pages = 1;
    while (token != null &&
        tracks.length < maxBrowseTracks &&
        pages < maxBrowsePages &&
        seenTokens.add(token)) {
      final ({List<YtmTrack> tracks, String? continuation}) next;
      try {
        final json = await _postWebRemix(
          'browse',
          body: {'continuation': token},
          cancelToken: cancelToken,
        );
        next = YtmInnerTubeParser.parseBrowseTracksContinuation(json);
      } on DioException catch (e) {
        if (strict || e.type == DioExceptionType.cancel) rethrow;
        yield page(complete: true);
        return;
      } catch (_) {
        if (strict) rethrow;
        yield page(complete: true);
        return;
      }
      if (next.tracks.isEmpty) {
        token = null;
        break;
      }
      tracks.addAll(withContext(next.tracks));
      pages++;
      token = next.continuation;
      if (token != null &&
          tracks.length < maxBrowseTracks &&
          pages < maxBrowsePages &&
          !seenTokens.contains(token)) {
        yield page(complete: false);
      }
    }
    yield page(complete: true);
  }

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    if (videoId.trim().isEmpty) {
      return null;
    }
    final watchNext = await fetchWatchNext(videoId, cancelToken: cancelToken);
    final lyricsBrowseId = watchNext.lyricsBrowseId;
    if (lyricsBrowseId == null || lyricsBrowseId.isEmpty) {
      return null;
    }
    final json = await _postWebRemix(
      'browse',
      body: {'browseId': lyricsBrowseId},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseOfficialLyrics(json);
  }

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) => _resolveAudioStream(
    videoId,
    cancelToken: cancelToken,
    track: track,
    allowPremium: allowPremium,
  );

  @override
  Future<YtmStreamAttempt> resolvePlaybackStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async {
    final diagnosis = _StreamDiagnosis();
    Object? error;
    try {
      final stream = await _resolveAudioStream(
        videoId,
        cancelToken: cancelToken,
        track: track,
        allowPremium: allowPremium,
        diagnosis: diagnosis,
      );
      if (stream != null) return YtmStreamAttempt.success(stream);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      error = e;
    } catch (e) {
      error = e;
      diagnosis.inconclusive = true;
    }
    return YtmStreamAttempt.failed(diagnosis.failure, error ?? diagnosis.error);
  }

  /// [diagnosis] is given for playback only. It collects why every route
  /// failed, and widens when the signed-in route is tried as the last resort.
  Future<YtmStreamInfo?> _resolveAudioStream(
    String videoId, {
    required CancelToken? cancelToken,
    required YtmTrack? track,
    required bool allowPremium,
    _StreamDiagnosis? diagnosis,
  }) async {
    if (videoId.trim().isEmpty) {
      return null;
    }
    final metadata = _AlternativeMetadata.fromTrack(track);
    final diagCreds = _credentialsProvider?.call();
    DeviceLog.write(
      'ytm-stream',
      'resolve start allowPremium=$allowPremium '
          'resolver=${_premiumResolver != null} ios=$_isIos '
          'hq=${_highQualityAudioProvider?.call()} '
          'creds=${diagCreds != null} valid=${diagCreds?.isValid} '
          'serverManaged=${diagCreds?.isServerManaged} '
          'metadata=${metadata != null}',
    );

    // 認証済み WEB_REMIX 経路（Premium 高音質）を第一候補とする。
    // 失敗・タイムアウト時は従来の匿名経路へフォールバックする。
    final premiumResolver = _premiumResolver;
    var premiumTried = false;
    if (allowPremium &&
        premiumResolver != null &&
        (_highQualityAudioProvider?.call() ?? false)) {
      if ((_playerVisitorData == null || _playerVisitorData!.isEmpty) &&
          _visitorDataWarmUpFuture == null) {
        unawaited(warmUpPlayerVisitorData());
      }
      premiumTried = true;
      final premium = await _tryPremium(
        premiumResolver,
        videoId,
        cancelToken: cancelToken,
      );
      if (premium != null) {
        return premium;
      }
    }

    // 匿名解決フェーズ全体に総上限のデッドラインを置く。Premium 経路は
    // 従来どおり別枠（全体 10 秒）で、本デッドラインの外にある。
    // visitorData や残り時間は解決単位の値として持ち、同時解決
    // （再生とダウンロード）で競合させない。
    final resolution = _AnonymousResolution(
      totalTimeout: _anonymousTimeout,
      attemptTimeout: _anonymousAttemptTimeout,
      outerCancelToken: cancelToken,
      visitorData: _playerVisitorData,
      diagnosis: diagnosis,
    );
    DioException? iosError;
    try {
      final result = await _resolveAnonymousStream(videoId, resolution);
      iosError = result.iosError;
      if (result.stream != null) {
        return result.stream;
      }
      diagnosis?.trackUnavailable = result.trackUnavailable;

      // 匿名では全経路が再生不可（Premium 限定曲など）の場合、ログイン済み
      // なら認証経路を最後の手段として試す（音質設定・プラットフォームに
      // よらず、まだ試していない場合のみ）。本来の曲を優先するため、
      // 別アップロードへの差し替えより先に試す。
      DeviceLog.write(
        'ytm-stream',
        'anonymous done stream=false unplayable=${result.unplayable} '
            'premiumTried=$premiumTried',
      );
      // 再生用の取得（diagnosis あり）では、LOGIN_REQUIRED だけの場合と、
      // 先の Premium 試行（標準音質を受け入れない）が空振りした場合も試す。
      final useLastResort = diagnosis == null
          ? result.unplayable && !premiumTried
          : result.allRoutesRefused;
      if (useLastResort &&
          allowPremium &&
          premiumResolver != null &&
          _hasUsableCredentials()) {
        resolution.pauseDeadline();
        final YtmStreamInfo? lastResortStream;
        try {
          lastResortStream = await _tryPremium(
            premiumResolver,
            videoId,
            cancelToken: cancelToken,
            lastResort: true,
          );
        } finally {
          resolution.resumeDeadline();
        }
        if (lastResortStream != null) {
          return lastResortStream;
        }
        // The resolver returns null for its own transient failures too, so
        // only a missing video (ERROR on every route) stays conclusive.
        if (!result.videoMissing) diagnosis?.inconclusive = true;
      }

      // Premium 限定曲など UNPLAYABLE の場合のみ、代替フェーズへ進む。
      // ネットワークエラーだけの失敗では代替を試さない。キャッシュ済みの
      // 代替も同一 videoId より前に直行させず、代替フェーズの先頭で試す。
      if (result.unplayable && metadata != null) {
        final alternative = await _resolveAlternativeStream(
          videoId,
          metadata,
          resolution,
          cachedAlternative: _alternativeVideoIds[videoId],
        );
        if (alternative != null) {
          _alternativeVideoIds[videoId] = alternative.videoId;
          return alternative;
        }
      }
    } on _AnonymousAttemptTimeout catch (e) {
      // 1 試行のタイムアウトは各試行箇所で分類済みで、ここへ来るのは
      // デッドライン到達のみ。到達後は後段の試行を開始せず、従来契約
      // （保持済みの IOS 例外があれば送出、なければ null）へ戻す。
      if (!e.deadlineExceeded) {
        rethrow;
      }
      diagnosis?.recordError(_anonymousTimeoutError('anonymous deadline'));
      _logAnonymousAttempt(
        route: 'deadline',
        outcome: 'timeout',
        resolution: resolution,
      );
    }
    if (iosError != null) {
      throw iosError;
    }
    return null;
  }

  static DioException _anonymousTimeoutError(String message) => DioException(
    requestOptions: RequestOptions(path: 'player'),
    type: DioExceptionType.receiveTimeout,
    message: message,
  );

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    if (videoId.trim().isEmpty) return null;
    final resolution = _AnonymousResolution(
      totalTimeout: _anonymousTimeout,
      attemptTimeout: _anonymousAttemptTimeout,
      outerCancelToken: cancelToken,
      visitorData: _playerVisitorData,
    );
    try {
      final result = await _resolveAnonymousStream(
        videoId,
        resolution,
        forLive: true,
      );
      final stream = result.stream;
      if (stream == null && resolution.loginRequired) {
        final signedIn = await _resolveSignedInLive(
          videoId,
          resolution,
          cancelToken,
        );
        return signedIn ?? (throw const YtmLiveRefusedException());
      }
      if (stream == null || !stream.isLive) {
        DeviceLog.write(
          'ytm-live',
          'resolve stream=${stream != null} live=${stream?.isLive}',
        );
        return null;
      }
      if (_isWeb) {
        final hlsSource = (stream.isHls ? stream.url : stream.hlsUrl)?.trim();
        if (hlsSource == null || hlsSource.isEmpty) return null;
        final proxied = YtmInnerTubeClient.resolveHlsPlaybackUrl(
          hlsSource,
          isWeb: true,
        );
        return YtmStreamInfo(
          videoId: stream.videoId,
          url: proxied,
          mimeType: 'application/x-mpegURL',
          bitrate: stream.bitrate,
          hlsUrl: proxied,
          expiresAt: YtmInnerTubeParser.parseStreamExpiry(hlsSource),
          isHls: true,
          isLive: true,
          headers: const {},
        );
      }
      // iOS は匿名経路が既に音声だけの HLS を返す。
      if (stream.isHls) return stream;
      // ライブの adaptiveFormats は分割配信で単独では再生できないため、
      // HLS マスターから音声だけのプレイリストを選ぶ。無ければマスターを使う。
      final master = stream.hlsUrl;
      if (master == null || master.isEmpty) return null;
      final audio = await _resolveNativeHlsAudioStream(stream, resolution);
      if (audio != null) return audio;
      return YtmStreamInfo(
        videoId: stream.videoId,
        url: master,
        mimeType: 'application/x-mpegURL',
        bitrate: 0,
        hlsUrl: master,
        expiresAt: YtmInnerTubeParser.parseStreamExpiry(master),
        isHls: true,
        isLive: true,
        headers: stream.headers,
      );
    } on _AnonymousAttemptTimeout catch (e) {
      if (!e.deadlineExceeded) rethrow;
      DeviceLog.write('ytm-live', 'resolve deadline');
      return null;
    }
  }

  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    if (videoId.trim().isEmpty) return null;
    final resolution = _AnonymousResolution(
      totalTimeout: _anonymousTimeout,
      attemptTimeout: _anonymousAttemptTimeout,
      outerCancelToken: cancelToken,
      visitorData: _playerVisitorData,
    );
    try {
      return await _resolveAnonymousVideoStream(
        videoId,
        resolution,
        requireLive: false,
      );
    } on _AnonymousAttemptTimeout catch (e) {
      if (!e.deadlineExceeded) rethrow;
      DeviceLog.write('ytm-video', 'resolve deadline');
      return null;
    }
  }

  @override
  Future<YtmStreamInfo?> resolveLiveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    if (videoId.trim().isEmpty) return null;
    final resolution = _AnonymousResolution(
      totalTimeout: _anonymousTimeout,
      attemptTimeout: _anonymousAttemptTimeout,
      outerCancelToken: cancelToken,
      visitorData: _playerVisitorData,
    );
    try {
      final anonymous = await _resolveAnonymousVideoStream(
        videoId,
        resolution,
        requireLive: true,
      );
      if (anonymous != null || !resolution.loginRequired) return anonymous;
      final signedIn = await _resolveSignedInLive(
        videoId,
        resolution,
        cancelToken,
      );
      if (signedIn == null) throw const YtmLiveRefusedException();
      return _liveVideoCandidate(signedIn);
    } on _AnonymousAttemptTimeout catch (e) {
      if (!e.deadlineExceeded) rethrow;
      DeviceLog.write('ytm-live-video', 'resolve deadline');
      return null;
    }
  }

  /// The last resort for a broadcast the anonymous routes were refused for.
  Future<YtmStreamInfo?> _resolveSignedInLive(
    String videoId,
    _AnonymousResolution resolution,
    CancelToken? cancelToken,
  ) async {
    final resolver = _premiumResolver;
    if (resolver is! SignedInLiveResolver || !_hasUsableCredentials()) {
      return null;
    }
    final live = resolver as SignedInLiveResolver;
    resolution.pauseDeadline();
    try {
      return await _runSignedIn(
        label: 'signed-in live',
        timeout: _lastResortTimeout,
        cancelToken: cancelToken,
        run: (token) => live.resolveLiveHls(
          videoId,
          visitorData: _visitorData,
          cancelToken: token,
        ),
      );
    } finally {
      resolution.resumeDeadline();
    }
  }

  Future<YtmStreamInfo?> _resolveAnonymousVideoStream(
    String videoId,
    _AnonymousResolution resolution, {
    required bool requireLive,
  }) async {
    await _ensurePlayerVisitorData(resolution);

    final visionOs = await _tryPlayerRoute(
      videoId: videoId,
      clientName: 'VISIONOS',
      clientVersion: visionOsClientVersion,
      clientId: '101',
      userAgent: visionOsUserAgent,
      extraClientContext: const {
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
      },
      resolution: resolution,
      forVideo: true,
    );
    if (visionOs.stream != null) {
      final verified = await _finalizeVideoCandidate(
        visionOs.stream!,
        resolution,
        requireLive: requireLive,
      );
      if (verified != null) return verified;
    }

    await _ensurePlayerVisitorData(resolution);
    final ios = await _tryPlayerRoute(
      videoId: videoId,
      clientName: 'IOS',
      clientVersion: iosClientVersion,
      clientId: '5',
      userAgent: iosUserAgent,
      extraClientContext: const {
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '18.3.2.22D82',
      },
      resolution: resolution,
      forVideo: true,
    );
    if (ios.stream != null) {
      final verified = await _finalizeVideoCandidate(
        ios.stream!,
        resolution,
        requireLive: requireLive,
      );
      if (verified != null) return verified;
    }

    // Proceed to IOS_PRODUCER whenever neither VISIONOS nor IOS yielded a
    // verified video stream (including OK responses with audio-only HLS).
    await _ensurePlayerVisitorData(resolution);
    final producer = await _tryPlayerRoute(
      videoId: videoId,
      clientName: 'IOS_PRODUCER',
      clientVersion: iosProducerClientVersion,
      clientId: '92',
      userAgent: iosProducerUserAgent,
      extraClientContext: const {
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '18.3.2.22D82',
      },
      resolution: resolution,
      forVideo: true,
    );
    if (producer.stream != null) {
      final verified = await _finalizeVideoCandidate(
        producer.stream!,
        resolution,
        requireLive: requireLive,
      );
      if (verified != null) return verified;
    }

    return null;
  }

  /// Accepts a broadcast without reading its master playlist: the player loads
  /// the same one again, so checking it here only delays the start.
  YtmStreamInfo? _liveVideoCandidate(YtmStreamInfo candidate) {
    if (!candidate.isLive || !candidate.isHls) return null;
    return YtmStreamInfo(
      videoId: candidate.videoId,
      url: candidate.url,
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: candidate.bitrate,
      hlsUrl: candidate.hlsUrl,
      expiresAt: candidate.expiresAt,
      isHls: true,
      isLive: true,
      hasVideo: true,
      headers: candidate.headers,
    );
  }

  Future<YtmStreamInfo?> _finalizeVideoCandidate(
    YtmStreamInfo candidate,
    _AnonymousResolution resolution, {
    required bool requireLive,
  }) async {
    if (requireLive) return _liveVideoCandidate(candidate);
    if (!candidate.isHls) return candidate.hasVideo ? candidate : null;

    try {
      final response = await resolution.attempt(
        (childToken) => _dio.get<String>(
          candidate.url,
          options: Options(
            headers: candidate.headers,
            responseType: ResponseType.plain,
          ),
          cancelToken: childToken,
        ),
      );
      final body = response.data;
      if (body != null && body.isNotEmpty) {
        final inspection = YtmInnerTubeParser.inspectHlsVideoMaster(body);
        if (inspection.hasVideo) {
          return YtmStreamInfo(
            videoId: candidate.videoId,
            url: candidate.url,
            mimeType: 'application/vnd.apple.mpegurl',
            bitrate: candidate.bitrate,
            durationSeconds: candidate.durationSeconds,
            durationMs: candidate.durationMs,
            hlsUrl: candidate.hlsUrl,
            fallbackUrl: candidate.fallbackUrl,
            expiresAt: candidate.expiresAt,
            isHls: true,
            isLive: candidate.isLive,
            hasVideo: true,
            videoWidth: inspection.width ?? candidate.videoWidth,
            videoHeight: inspection.height ?? candidate.videoHeight,
            headers: candidate.headers,
          );
        }
      }
    } on _AnonymousAttemptTimeout catch (e) {
      if (e.deadlineExceeded) rethrow;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
    } catch (_) {}

    // Audio-only HLS or manifest fetch failure: fall back to muxed MP4 for VOD.
    final fallbackUrl = candidate.fallbackUrl;
    if (fallbackUrl != null && fallbackUrl.isNotEmpty) {
      return YtmStreamInfo(
        videoId: candidate.videoId,
        url: fallbackUrl,
        mimeType: 'video/mp4',
        bitrate: candidate.bitrate,
        durationSeconds: candidate.durationSeconds,
        durationMs: candidate.durationMs,
        expiresAt:
            YtmInnerTubeParser.parseStreamExpiry(fallbackUrl) ??
            candidate.expiresAt,
        isHls: false,
        isLive: false,
        hasVideo: true,
        videoWidth: candidate.videoWidth,
        videoHeight: candidate.videoHeight,
        headers: candidate.headers,
      );
    }
    return null;
  }

  /// 認証済み WEB_REMIX 経路で解決する。全体を [_premiumTimeout] で打ち切り、
  /// タイムアウト時は子 CancelToken を切って裏処理も止める。外側のキャンセル
  /// も子へ伝播させる。失敗・タイムアウトは null（外側のキャンセルは再送出）。
  /// 認証経路を使えるログイン状態か（サーバ管理セッションは対象外）。
  bool _hasUsableCredentials() {
    final creds = _credentialsProvider?.call();
    return creds != null && creds.isValid && !creds.isServerManaged;
  }

  Future<YtmStreamInfo?> _tryPremium(
    PremiumAudioResolver premiumResolver,
    String videoId, {
    CancelToken? cancelToken,
    bool lastResort = false,
  }) => _runSignedIn(
    label: 'premium lastResort=$lastResort',
    timeout: lastResort ? _lastResortTimeout : _premiumTimeout,
    cancelToken: cancelToken,
    run: (token) => premiumResolver.resolve(
      videoId,
      visitorData: _visitorData,
      cancelToken: token,
      lastResort: lastResort,
    ),
  );

  /// Runs a signed-in request within [timeout]. Null on failure; only a
  /// cancellation by the caller and [YtmLiveEndedException] are thrown.
  Future<YtmStreamInfo?> _runSignedIn({
    required String label,
    required Duration timeout,
    required CancelToken? cancelToken,
    required Future<YtmStreamInfo?> Function(CancelToken token) run,
  }) async {
    final premiumToken = CancelToken();
    StreamSubscription<dynamic>? cancelSub;
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        premiumToken.cancel('cancelled');
      } else {
        cancelSub = cancelToken.whenCancel.asStream().listen((_) {
          if (!premiumToken.isCancelled) premiumToken.cancel('cancelled');
        });
      }
    }
    final stopwatch = Stopwatch()..start();
    void diag(String outcome) => DeviceLog.write(
      'ytm-stream',
      '$label outcome=$outcome '
          'elapsedMs=${stopwatch.elapsedMilliseconds}',
    );
    try {
      var timedOut = false;
      final stream = await run(premiumToken).timeout(
        timeout,
        onTimeout: () {
          timedOut = true;
          if (!premiumToken.isCancelled) {
            premiumToken.cancel('premium timeout');
          }
          return null;
        },
      );
      diag(timedOut ? 'timeout' : (stream != null ? 'ok' : 'null'));
      return stream;
    } on YtmLiveEndedException {
      diag('ended');
      rethrow;
    } on DioException catch (e) {
      diag('dio-${e.type.name}');
      if (e.type == DioExceptionType.cancel &&
          (cancelToken?.isCancelled ?? false)) {
        rethrow;
      }
      return null;
    } catch (e) {
      diag('error-${e.runtimeType}');
      // タイムアウト等は呼び出し側の次の手段へ落とす。
      return null;
    } finally {
      await cancelSub?.cancel();
    }
  }

  /// 匿名経路で同一 videoId のストリームを解決する。
  ///
  /// 順序は通常 VISIONOS → IOS で、IOS_PRODUCER は両方が再生不可系応答
  /// （UNPLAYABLE 等の playability 不可）でストリーム無しの場合のみ試す。
  /// ネットワーク／HTTP エラー、タイムアウト、OK だが format なしだけでは
  /// 発火させない。
  ///
  /// Web の通常解決（ライブ以外）だけは VISIONOS → IOS_PRODUCER → IOS の
  /// 順で、VISIONOS で得られなければ playability の種類によらず
  /// IOS_PRODUCER を試す。IOS 経路のストリーム URL は同一オリジン
  /// 中継経由では先頭 1MiB までしか Range 取得できず（開始位置 1MiB 以上
  /// が 403）、途中で再生が止まるため。IOS_PRODUCER の URL は連続 Range
  /// 取得ができる。ライブ解決は従来順序のまま。
  ///
  /// VISIONOS の直接 URL は、匿名セッションによっては先頭約 1MiB より先が
  /// 403 になる（#418）。ライブ以外では返す前に末尾 1 バイトを確認し、
  /// 断られたら IOS を飛ばして IOS_PRODUCER へ切り替える。切り替え先でも
  /// 得られなければ VISIONOS の結果を返す。
  ///
  /// UNPLAYABLE の有無と IOS の例外は戻り値で受け渡す
  /// （インスタンスフィールドだと再生とダウンロードの同時解決で競合する
  /// ため）。失敗分類（allRoutesRefused 等）は実際に試した経路集合で
  /// 判定する。キャンセルとデッドライン到達は即座に再送出する。
  Future<_AnonymousResult> _resolveAnonymousStream(
    String videoId,
    _AnonymousResolution resolution, {
    bool forLive = false,
  }) async {
    Future<_PlayerRouteResult> tryRoute(String clientName) =>
        _tryAudioRoute(videoId, clientName, resolution);

    await _ensurePlayerVisitorData(resolution);
    final visionOs = await tryRoute('VISIONOS');
    final visionOsStream = visionOs.stream;
    if (visionOsStream != null) {
      final refusedCheck = forLive
          ? Future.value(false)
          : _isDirectStreamRefused(visionOsStream, resolution);
      // Awaited below; ignored only if the HLS step throws first.
      refusedCheck.ignore();
      final hlsAudio = await _preferredHlsAudio(visionOsStream, resolution);
      if (await refusedCheck) {
        _logAnonymousAttempt(
          route: 'VISIONOS',
          outcome: 'range_refused',
          resolution: resolution,
        );
        final producer = await _producerStreamAfterRefusal(videoId, resolution);
        if (producer != null) return _AnonymousResult(stream: producer);
      }
      return _AnonymousResult(stream: hlsAudio ?? visionOsStream);
    }

    final routes = <_PlayerRouteResult>[visionOs];
    _PlayerRouteResult? ios;
    final webProducerSecond = _isWeb && !forLive;
    final order = webProducerSecond
        ? const ['IOS_PRODUCER', 'IOS']
        : const ['IOS'];
    for (final clientName in order) {
      // 再生不可で visitorData を無効化した場合は、後段の前に再取得を
      // 試みる。再取得に失敗したら visitorData なしで続行する。
      await _ensurePlayerVisitorData(resolution);
      final result = await tryRoute(clientName);
      routes.add(result);
      if (clientName == 'IOS') ios = result;
      if (result.stream != null) {
        return _AnonymousResult(stream: result.stream);
      }
    }

    if (!webProducerSecond &&
        visionOs.playabilityUnavailable &&
        (ios?.playabilityUnavailable ?? false)) {
      await _ensurePlayerVisitorData(resolution);
      final producer = await tryRoute('IOS_PRODUCER');
      routes.add(producer);
      if (producer.stream != null) {
        return _AnonymousResult(stream: producer.stream);
      }
    }
    return _AnonymousResult(
      unplayable: routes.any((r) => r.unplayable),
      iosError: ios?.error,
      allRoutesRefused: routes.every((r) => r.playabilityUnavailable),
      trackUnavailable: routes.every((r) => r.unplayable || r.videoMissing),
      videoMissing: routes.every((r) => r.videoMissing),
    );
  }

  /// One audio attempt through the anonymous route [clientName].
  Future<_PlayerRouteResult> _tryAudioRoute(
    String videoId,
    String clientName,
    _AnonymousResolution resolution,
  ) {
    return switch (clientName) {
      'VISIONOS' => _tryPlayerRoute(
        videoId: videoId,
        clientName: 'VISIONOS',
        clientVersion: visionOsClientVersion,
        clientId: '101',
        userAgent: visionOsUserAgent,
        extraClientContext: const {
          'deviceMake': 'Apple',
          'deviceModel': 'RealityDevice17,1',
          'osName': 'visionOS',
          'osVersion': '26.5.23O471',
        },
        resolution: resolution,
      ),
      'IOS_PRODUCER' => _tryPlayerRoute(
        videoId: videoId,
        clientName: 'IOS_PRODUCER',
        clientVersion: iosProducerClientVersion,
        clientId: '92',
        userAgent: iosProducerUserAgent,
        extraClientContext: const {
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'osName': 'iPhone',
          'osVersion': '18.3.2.22D82',
        },
        resolution: resolution,
      ),
      _ => _tryPlayerRoute(
        videoId: videoId,
        clientName: 'IOS',
        clientVersion: iosClientVersion,
        clientId: '5',
        userAgent: iosUserAgent,
        extraClientContext: const {
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'osName': 'iPhone',
          'osVersion': '18.3.2.22D82',
        },
        resolution: resolution,
      ),
    };
  }

  @override
  Future<YtmLiveAvailability> checkLiveAvailability(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    if (videoId.trim().isEmpty) return YtmLiveAvailability.unknown;
    final resolution = _AnonymousResolution(
      totalTimeout: _anonymousTimeout,
      attemptTimeout: _anonymousAttemptTimeout,
      outerCancelToken: cancelToken,
      visitorData: _playerVisitorData,
    );
    try {
      // Off the air only when every route agrees. The first unclear answer
      // settles it.
      for (final clientName in const ['VISIONOS', 'IOS', 'IOS_PRODUCER']) {
        await _ensurePlayerVisitorData(resolution);
        final result = await _tryAudioRoute(videoId, clientName, resolution);
        if (result.stream?.isLive ?? false) return YtmLiveAvailability.onAir;
        if (resolution.loginRequired) return YtmLiveAvailability.refused;
        if (!result.saysOffAir) return YtmLiveAvailability.unknown;
      }
      return YtmLiveAvailability.offAir;
    } on _AnonymousAttemptTimeout {
      return YtmLiveAvailability.unknown;
    }
  }

  /// 1 経路分の player 試行。ネットワーク／HTTP エラーと 1 試行の
  /// タイムアウトは結果の [error] に分類して返し、キャンセルと
  /// デッドライン到達は再送出する。
  Future<_PlayerRouteResult> _tryPlayerRoute({
    required String videoId,
    required String clientName,
    required String clientVersion,
    required String clientId,
    required String userAgent,
    required Map<String, dynamic> extraClientContext,
    required _AnonymousResolution resolution,
    bool forVideo = false,
  }) async {
    try {
      return await _requestPlayerStream(
        videoId: videoId,
        clientName: clientName,
        clientVersion: clientVersion,
        clientId: clientId,
        userAgent: userAgent,
        extraClientContext: extraClientContext,
        resolution: resolution,
        forVideo: forVideo,
      );
    } on _AnonymousAttemptTimeout catch (e) {
      if (e.deadlineExceeded) {
        rethrow;
      }
      final error = _anonymousTimeoutError('anonymous attempt timeout');
      resolution.diagnosis?.recordError(error);
      return _PlayerRouteResult(error: error);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        rethrow;
      }
      resolution.diagnosis?.recordError(e);
      return _PlayerRouteResult(error: e);
    }
  }

  /// UNPLAYABLE だった曲の代替動画（MV 等）を解決する。
  ///
  /// 同一 videoId の全経路が失敗した後の代替フェーズとしてだけ呼ばれ、
  /// キャッシュ済みの代替を先頭で試し、失敗したら破棄して検索へ進む。
  /// 曲名・アーティスト・再生時間の三点一致を通った候補だけを試し、
  /// 自信のある候補がなければ null を返す（誤った曲を再生しない）。
  /// 検索・候補解決のエラー（キャンセルとデッドライン到達以外）は
  /// 吸収する。候補の解決から再帰的に代替フォールバックは発火させない。
  Future<YtmStreamInfo?> _resolveAlternativeStream(
    String videoId,
    _AlternativeMetadata metadata,
    _AnonymousResolution resolution, {
    String? cachedAlternative,
  }) async {
    if (cachedAlternative != null) {
      final cached = await _resolveAnonymousStream(
        cachedAlternative,
        resolution,
      );
      if (cached.stream != null) {
        return cached.stream;
      }
      _alternativeVideoIds.remove(videoId);
    }

    // 動画（MV・公式アップロード）を先に、見つからなければ曲（別リリースの
    // 同名曲など）を探す。曲検索は曲名だけ（全角括弧等は空白に置換）で
    // 引く: アーティスト名を足したり全角括弧のままだと、同名の別リリースが
    // 検索結果から落ちることがあるため。候補には同じ三点一致と除外語を課す。
    final tried = <String>{};
    final searches = [
      (
        query: '${metadata.title} ${metadata.artist}',
        filter: YtmSearchFilter.videos,
      ),
      (
        query: _AlternativeMetadata.searchableTitle(metadata.title),
        filter: YtmSearchFilter.songs,
      ),
    ];
    for (final (:query, :filter) in searches) {
      if (query.isEmpty) continue;
      final List<YtmTrack> results;
      try {
        results = await resolution.attempt(
          (childToken) =>
              search(query, filter: filter, cancelToken: childToken),
        );
      } on _AnonymousAttemptTimeout catch (e) {
        if (e.deadlineExceeded) {
          rethrow;
        }
        resolution.diagnosis?.inconclusive = true;
        continue;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        resolution.diagnosis?.inconclusive = true;
        continue;
      } catch (_) {
        resolution.diagnosis?.inconclusive = true;
        continue;
      }

      final candidates = results
          .where((candidate) => metadata.matches(videoId, candidate))
          .where((candidate) => tried.add(candidate.videoId))
          .take(metadata.durationSeconds == null ? 1 : 3)
          .toList();
      DeviceLog.write(
        'ytm-stream',
        'alternative filter=${filter.name} results=${results.length} '
            'matched=${candidates.length}',
      );
      for (final candidate in candidates) {
        final result = await _resolveAnonymousStream(
          candidate.videoId,
          resolution,
        );
        if (result.stream != null) {
          return result.stream;
        }
      }
    }
    return null;
  }

  /// Audio-only HLS made from [direct] where native playback prefers it.
  Future<YtmStreamInfo?> _preferredHlsAudio(
    YtmStreamInfo direct,
    _AnonymousResolution resolution,
  ) async {
    if (!_preferNativeHls || direct.isHls || direct.hlsUrl == null) return null;
    return _resolveNativeHlsAudioStream(direct, resolution);
  }

  /// Whether upstream refuses the end of [stream] (#418).
  ///
  /// Some anonymous sessions get URLs that are served only up to about 1 MiB.
  /// A small range right after 1 MiB is still served there, so the last byte is
  /// requested. Only a 403 counts: any other answer, an error or a timeout
  /// leaves the stream in use. Throws only for a cancellation by the caller.
  Future<bool> _isDirectStreamRefused(
    YtmStreamInfo stream,
    _AnonymousResolution resolution,
  ) async {
    if (stream.isLive || stream.isHls) return false;
    final uri = Uri.tryParse(stream.url.trim());
    if (uri == null || uri.scheme != 'https' || uri.path != '/videoplayback') {
      return false;
    }
    final host = uri.host.toLowerCase();
    if (host != 'googlevideo.com' && !host.endsWith('.googlevideo.com')) {
      return false;
    }
    final length = int.tryParse(uri.queryParameters['clen'] ?? '') ?? 0;
    if (length <= 0) return false;
    final last = length - 1;
    try {
      final status = await resolution.attempt((childToken) async {
        final response = await _dio.get<ResponseBody>(
          resolvePlaybackUrl(stream.url, isWeb: _isWeb),
          options: Options(
            headers: {...stream.headers, 'Range': 'bytes=$last-$last'},
            responseType: ResponseType.stream,
            validateStatus: (_) => true,
          ),
          cancelToken: childToken,
        );
        // Only the status matters. A server that ignores the range would send
        // the whole file, so the transfer is stopped here. In dio only the
        // token does that; the listener takes the resulting error.
        response.data?.stream.listen((_) {}, onError: (Object _) {});
        childToken.cancel('range checked');
        return response.statusCode;
      }, maxDuration: rangeCheckTimeout);
      return status == 403;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return false;
    } catch (_) {
      return false;
    }
  }

  /// The IOS_PRODUCER stream used instead of a refused VISIONOS one, or null if
  /// there is none in time. Throws only for a cancellation by the caller.
  Future<YtmStreamInfo?> _producerStreamAfterRefusal(
    String videoId,
    _AnonymousResolution resolution,
  ) async {
    try {
      await _ensurePlayerVisitorData(resolution);
      final producer = await _tryAudioRoute(
        videoId,
        'IOS_PRODUCER',
        resolution,
      );
      final stream = producer.stream;
      if (stream == null) return null;
      return await _preferredHlsAudio(stream, resolution) ?? stream;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<YtmStreamInfo?> _resolveNativeHlsAudioStream(
    YtmStreamInfo visionOs,
    _AnonymousResolution resolution,
  ) async {
    final masterUrl = visionOs.hlsUrl?.trim();
    if (masterUrl == null || masterUrl.isEmpty) {
      return null;
    }
    try {
      // 成功した経路と同じヘッダーで取得する（Web では空のまま）。
      // 既に直接ストリームがあるため短い上限で打ち切り、遅延時は直接へ落とす。
      final response = await resolution.attempt(
        (childToken) => _dio.get<String>(
          masterUrl,
          options: Options(
            headers: visionOs.headers,
            responseType: ResponseType.plain,
          ),
          cancelToken: childToken,
        ),
        maxDuration: hlsManifestTimeout,
      );
      final body = response.data;
      if (body == null || body.isEmpty) {
        return null;
      }
      final audioUrl = YtmInnerTubeParser.extractBestHlsAudioPlaylistUrl(
        body,
        baseUrl: masterUrl,
      );
      if (audioUrl == null || audioUrl.isEmpty) {
        return null;
      }
      return YtmStreamInfo(
        videoId: visionOs.videoId,
        url: audioUrl,
        mimeType: 'application/vnd.apple.mpegurl',
        bitrate: visionOs.bitrate,
        durationSeconds: visionOs.durationSeconds,
        durationMs: visionOs.durationMs,
        hlsUrl: audioUrl,
        fallbackUrl: visionOs.url,
        expiresAt:
            YtmInnerTubeParser.parseStreamExpiry(audioUrl) ??
            visionOs.expiresAt,
        isHls: true,
        isLive: visionOs.isLive,
        headers: visionOs.headers,
      );
    } on _AnonymousAttemptTimeout {
      // 既に直接ストリームを確保済みのため、デッドライン到達でも
      // 直接ストリームへ落として返す。
      return null;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<_PlayerRouteResult> _requestPlayerStream({
    required String videoId,
    required String clientName,
    required String clientVersion,
    required String clientId,
    required String userAgent,
    required Map<String, dynamic> extraClientContext,
    required _AnonymousResolution resolution,
    bool forVideo = false,
  }) async {
    final url = _buildEndpointUrl(hostAlias: 'www', endpoint: 'player');
    const origin = 'https://www.youtube.com';
    final visitorData = resolution.visitorData;
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': clientName,
          'clientVersion': clientVersion,
          ...extraClientContext,
          'hl': 'ja',
          'gl': 'JP',
          'visitorData': ?visitorData,
        },
      },
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-YouTube-Client-Name': clientId,
      'X-YouTube-Client-Version': clientVersion,
      'X-Goog-Visitor-Id': ?visitorData,
      if (_isWeb)
        'X-Ytm-Target-Ua': userAgent
      else ...{
        'User-Agent': userAgent,
        'Origin': origin,
        'Referer': '$origin/',
      },
    };

    try {
      final response = await resolution.attempt(
        (childToken) => _dio.post<Map<String, dynamic>>(
          url,
          data: payload,
          options: Options(headers: headers),
          cancelToken: childToken,
        ),
      );

      final data = response.data;
      if (data == null) {
        _logAnonymousAttempt(
          route: clientName,
          outcome: 'no_data',
          resolution: resolution,
          visitorDataPresent: visitorData != null,
        );
        return const _PlayerRouteResult();
      }
      final playability = data['playabilityStatus'];
      final status = playability is Map ? playability['status'] : null;
      final statusName = status is String ? status : null;
      // OK 以外の playability status は再生不可系として分類する
      // （UNPLAYABLE、LOGIN_REQUIRED 等）。status が無い応答や
      // OK だが format が無い応答は再生不可系に含めない。
      final playabilityUnavailable = statusName != null && statusName != 'OK';
      if (statusName == 'LOGIN_REQUIRED') resolution.loginRequired = true;
      if (playabilityUnavailable) {
        // 不可応答の visitorData は取り込まず、後段の前に再取得させる。
        _invalidatePlayerVisitorData(resolution, visitorData);
      } else {
        final vd = _extractVisitorData(data);
        if (vd != null) {
          _capturePlayerVisitorData(resolution, visitorData, vd);
        }
      }

      final stream = forVideo
          ? YtmInnerTubeParser.parsePlayerVideoStream(
              data,
              requestedVideoId: videoId,
              headers: _isWeb ? const {} : {'User-Agent': userAgent},
            )
          : YtmInnerTubeParser.parsePlayerStream(
              data,
              requestedVideoId: videoId,
              headers: _isWeb ? const {} : {'User-Agent': userAgent},
            );
      _logAnonymousAttempt(
        route: clientName,
        outcome: stream != null
            ? 'stream'
            : playabilityUnavailable
            ? 'playability_unavailable'
            : statusName == 'OK'
            ? 'ok_no_format'
            : 'no_status',
        resolution: resolution,
        status: statusName,
        visitorDataPresent: visitorData != null,
        mimeType: stream?.mimeType,
      );
      return _PlayerRouteResult(
        stream: stream,
        unplayable: statusName == 'UNPLAYABLE',
        videoMissing: statusName == 'ERROR',
        liveOffline: statusName == 'LIVE_STREAM_OFFLINE',
        playabilityUnavailable: playabilityUnavailable && stream == null,
      );
    } on _AnonymousAttemptTimeout catch (e) {
      _logAnonymousAttempt(
        route: clientName,
        outcome: e.deadlineExceeded ? 'deadline' : 'attempt_timeout',
        resolution: resolution,
        visitorDataPresent: visitorData != null,
      );
      rethrow;
    } on DioException catch (e) {
      _logAnonymousAttempt(
        route: clientName,
        outcome: e.type == DioExceptionType.cancel ? 'cancel' : 'network',
        resolution: resolution,
        visitorDataPresent: visitorData != null,
      );
      rethrow;
    }
  }

  /// 解決単位の visitorData を無効化し、後段の前に再取得させる。
  /// 共有キャッシュは、自分が使った値のままの場合のみ消す
  /// （同時解決が取り込んだ新しい値を壊さない）。
  void _invalidatePlayerVisitorData(
    _AnonymousResolution resolution,
    String? usedVisitorData,
  ) {
    resolution.visitorData = null;
    resolution.visitorDataNeedsReacquire = true;
    if (usedVisitorData != null && _playerVisitorData == usedVisitorData) {
      _playerVisitorData = null;
    }
  }

  /// 応答の visitorData を解決単位の値として取り込む。共有キャッシュは
  /// 自分が使った値のままの場合のみ更新する。
  void _capturePlayerVisitorData(
    _AnonymousResolution resolution,
    String? usedVisitorData,
    String newVisitorData,
  ) {
    resolution.visitorData = newVisitorData;
    if (_playerVisitorData == usedVisitorData) {
      _playerVisitorData = newVisitorData;
    }
  }

  /// 匿名解決の診断内訳。経路名・status 分類・visitorData の有無・
  /// format の mime 区分・経過時間だけを残し、曲名・videoId・
  /// visitorData・URL・reason 原文は残さない。
  void _logAnonymousAttempt({
    required String route,
    required String outcome,
    required _AnonymousResolution resolution,
    String? status,
    bool? visitorDataPresent,
    String? mimeType,
  }) {
    final safeStatus = status != null && RegExp(r'^[A-Z_]+$').hasMatch(status)
        ? status
        : status == null
        ? '-'
        : 'other';
    final mimeCategory = mimeType == null
        ? '-'
        : mimeType.split(';').first.trim();
    final line =
        'route=$route outcome=$outcome status=$safeStatus '
        'vd=${visitorDataPresent == null
            ? '-'
            : visitorDataPresent
            ? 'present'
            : 'absent'} '
        'mime=$mimeCategory elapsedMs=${resolution.elapsed.inMilliseconds}';
    DeviceLog.write('ytm-stream', line);
    if (kDebugMode) debugPrint('[ytm-stream] $line');
  }

  /// 再生リクエスト用の匿名 visitorData を確保する。
  ///
  /// www ホスト宛てに認証ヘッダーなしで取得する。music ホスト経由だと
  /// Web 版でプロキシがサーバー認証を注入し、匿名にならないため。
  /// 認証済みセッションの visitorData は流用しない。取得に失敗しても
  /// 再生解決自体は諦めず、visitorData なしで続行する。再生不可で
  /// 無効化された場合は後段の前に再取得を試みる。
  Future<void> _ensurePlayerVisitorData(_AnonymousResolution resolution) async {
    final current = resolution.visitorData;
    if (current != null && current.isNotEmpty) {
      return;
    }
    if (resolution.visitorDataFetchAttempted &&
        !resolution.visitorDataNeedsReacquire) {
      return;
    }
    final needsReacquire = resolution.visitorDataNeedsReacquire;
    resolution.visitorDataFetchAttempted = true;
    resolution.visitorDataNeedsReacquire = false;
    final warmUp = !needsReacquire ? _visitorDataWarmUpFuture : null;
    if (warmUp != null) {
      try {
        // Join the shared warm-up bounded by this resolution's own cancelToken
        // and remaining deadline without aborting the warm-up for other callers.
        final vd = await resolution.attempt((_) => warmUp);
        if (vd != null && vd.isNotEmpty) {
          resolution.visitorData = vd;
          _playerVisitorData ??= vd;
        }
      } on _AnonymousAttemptTimeout catch (e) {
        if (e.deadlineExceeded) {
          rethrow;
        }
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
      } catch (_) {}
      return;
    }
    try {
      final vd = await resolution.attempt(_requestAnonymousVisitorData);
      if (vd != null) {
        resolution.visitorData = vd;
        _playerVisitorData ??= vd;
      }
    } on _AnonymousAttemptTimeout catch (e) {
      if (e.deadlineExceeded) {
        rethrow;
      }
      // 1 試行のタイムアウトでは visitorData なしで続行する。
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
    } catch (_) {}
  }

  Future<String?> _requestAnonymousVisitorData(CancelToken cancelToken) async {
    final url = _buildEndpointUrl(hostAlias: 'www', endpoint: 'browse');
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': webClientVersion,
          'hl': 'ja',
          'gl': 'JP',
        },
      },
      'browseId': 'FEwhat_to_watch',
    };
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-YouTube-Client-Name': '1',
      'X-YouTube-Client-Version': webClientVersion,
      if (_isWeb)
        'X-Ytm-Target-Ua': webRemixUserAgent
      else ...{
        'User-Agent': webRemixUserAgent,
        'Origin': 'https://www.youtube.com',
        'Referer': 'https://www.youtube.com/',
      },
    };
    final response = await _dio.post<Map<String, dynamic>>(
      url,
      data: payload,
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );
    final data = response.data;
    return data == null ? null : _extractVisitorData(data);
  }

  @override
  Future<YtmAccountInfo?> fetchAccountInfo({
    YtmAuthCredentials? overrideCredentials,
    CancelToken? cancelToken,
  }) async {
    final json = await _postWebRemix(
      'account/account_menu',
      body: const {'deviceTheme': 'DEVICE_THEME_SUPPORTED'},
      overrideCredentials: overrideCredentials,
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseAccountInfo(json);
  }

  @override
  Future<List<YtmShelf>> fetchLibrary({CancelToken? cancelToken}) async {
    final json = await _postWebRemix(
      'browse',
      body: const {'browseId': 'FEmusic_library_landing'},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseBrowseShelves(json);
  }

  @override
  Future<YtmLibraryPage> fetchLibraryPage({
    String browseId = 'FEmusic_library_landing',
    String? continuation,
    CancelToken? cancelToken,
  }) async {
    final cont = continuation?.trim();
    final body = (cont != null && cont.isNotEmpty)
        ? <String, dynamic>{'continuation': cont}
        : <String, dynamic>{'browseId': browseId};
    final json = await _postWebRemix(
      'browse',
      body: body,
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseLibraryPage(json);
  }

  @override
  Future<bool> sendFeedback(
    String feedbackToken, {
    CancelToken? cancelToken,
  }) async {
    final results = await sendFeedbackTokens([
      feedbackToken,
    ], cancelToken: cancelToken);
    return results.single;
  }

  @override
  Future<List<bool>> sendFeedbackTokens(
    List<String> feedbackTokens, {
    CancelToken? cancelToken,
  }) async {
    final creds = _credentialsProvider?.call();
    if (creds == null || !creds.isValid) {
      throw const YtmAuthRequiredException('feedback');
    }
    final tokens = [for (final t in feedbackTokens) t.trim()];
    final rejected = List.filled(tokens.length, false);
    if (tokens.isEmpty || tokens.any((t) => t.isEmpty)) return rejected;
    final json = await _postWebRemix(
      'feedback',
      body: {'feedbackTokens': tokens},
      cancelToken: cancelToken,
    );
    if (json['error'] != null) {
      DeviceLog.write('ytm', 'feedback failed api_error');
      return rejected;
    }
    // Answered in the order of the tokens.
    final responses = json['feedbackResponses'];
    if (responses is! List) return rejected;
    return [
      for (var i = 0; i < tokens.length; i++)
        if (i < responses.length && responses[i] is Map)
          (responses[i] as Map)['isProcessed'] == true
        else
          false,
    ];
  }

  @override
  Future<bool?> removeFromPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    if (_isWeb || !_hasUsableCredentials()) return null;
    final json = await _postWebRemix(
      'browse',
      body: const {'browseId': 'FEmusic_history'},
      cancelToken: cancelToken,
    );
    // Without a history in the answer nothing is known about the song.
    if (json['error'] != null || json['contents'] == null) {
      DeviceLog.write('history', 'remove failed history_unavailable');
      return false;
    }
    final found = YtmInnerTubeParser.parseHistoryRemovalTokens(json, videoId);
    if (found.rows == 0) return true;
    if (found.tokens.length < found.rows) {
      DeviceLog.write(
        'history',
        'remove without token rows=${found.rows} tokens=${found.tokens.length}',
      );
      return false;
    }
    final results = await sendFeedbackTokens(
      found.tokens,
      cancelToken: cancelToken,
    );
    return results.every((ok) => ok);
  }

  @override
  Future<List<YtmTrack>> fetchLikedSongs({CancelToken? cancelToken}) async {
    var tracks = const <YtmTrack>[];
    await for (final page in _watchPagedBrowseTracks(
      const {'browseId': 'FEmusic_liked_videos'},
      cancelToken: cancelToken,
      strict: true,
    )) {
      tracks = page;
    }
    return tracks;
  }

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async {
    // 記録と同じく、Cookie を直接送れる端末内の認証情報がある時だけ。
    if (_isWeb || !_hasUsableCredentials()) return null;
    final json = await _postWebRemix(
      'browse',
      body: const {'browseId': 'FEmusic_history'},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parsePlaybackHistory(
      json,
      limit: maxPlaybackHistoryTracks,
    );
  }

  @override
  Future<int?> fetchTrackLikeCount(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    final id = videoId.trim();
    if (id.isEmpty) return null;
    final url = _buildEndpointUrl(hostAlias: 'www', endpoint: 'player');
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': webClientVersion,
          'hl': 'ja',
          'gl': 'JP',
        },
      },
      'videoId': id,
      'contentCheckOk': true,
      'racyCheckOk': true,
    };
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-YouTube-Client-Name': '1',
      'X-YouTube-Client-Version': webClientVersion,
      if (_isWeb)
        'X-Ytm-Target-Ua': webRemixUserAgent
      else ...{
        'User-Agent': webRemixUserAgent,
        'Origin': 'https://www.youtube.com',
        'Referer': 'https://www.youtube.com/',
      },
    };
    final response = await _dio.post<Map<String, dynamic>>(
      url,
      data: payload,
      options: Options(
        headers: headers,
        receiveTimeout: trackLikeCountReceiveTimeout,
      ),
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data == null) return null;
    return YtmInnerTubeParser.parseWebPlayerLikeCount(data);
  }

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {
    if (videoId.trim().isEmpty) return;
    await _postWebRemix(
      liked ? 'like/like' : 'like/removelike',
      body: {
        'target': {'videoId': videoId},
      },
      cancelToken: cancelToken,
    );
  }

  // ---- Episodes and podcast shows (YtmPodcastApi) ----

  @override
  Future<YtmEpisodeDetail> fetchEpisode(
    String episodeBrowseId, {
    CancelToken? cancelToken,
  }) async {
    final videoId = ytmPodcastEpisodeVideoId(episodeBrowseId);
    if (videoId == null) throw const YtmPodcastParseException('episode id');
    final json = await _postWebRemix(
      'browse',
      body: {'browseId': episodeBrowseId},
      cancelToken: cancelToken,
    );
    final detail = YtmPodcastParser.parseEpisodeDetail(json, videoId: videoId);
    if (detail == null) throw const YtmPodcastParseException('episode');
    return detail;
  }

  @override
  Future<YtmPodcastShowPage> fetchPodcastShow(
    String showBrowseId, {
    CancelToken? cancelToken,
  }) async {
    final json = await _postWebRemix(
      'browse',
      body: {'browseId': showBrowseId},
      cancelToken: cancelToken,
    );
    final page = YtmPodcastParser.parseShow(json);
    if (page == null) throw const YtmPodcastParseException('show');
    return page;
  }

  @override
  Future<YtmEpisodeList> fetchPodcastEpisodes(
    String token, {
    CancelToken? cancelToken,
  }) async {
    final json = await _postWebRemix(
      'browse',
      body: {'continuation': token},
      cancelToken: cancelToken,
    );
    if (json['continuationContents'] is! Map) {
      throw const YtmPodcastParseException('episodes');
    }
    return YtmPodcastParser.parseEpisodeList(json);
  }

  @override
  Future<void> setEpisodeSavedForLater(
    String videoId, {
    required bool saved,
    String? markUnplayedToken,
    CancelToken? cancelToken,
  }) async {
    const cleanUp = {'action': 'ACTION_REMOVE_WATCHED_VIDEOS'};
    if (saved && markUnplayedToken != null) {
      // Otherwise the clean-up below would drop the episode again.
      await sendFeedback(markUnplayedToken, cancelToken: cancelToken);
    }
    await _editPlaylist(
      saved ? 'save episode' : 'unsave episode',
      YtmPodcastParser.watchLaterPlaylistId,
      saved
          ? [
              cleanUp,
              {
                'action': 'ACTION_ADD_VIDEO',
                'addedVideoId': videoId,
                'dedupeOption': 'DEDUPE_OPTION_CHECK',
                'addedVideoPositionIfManualSort': 0,
              },
            ]
          : [
              {
                'action': 'ACTION_REMOVE_VIDEO_BY_VIDEO_ID',
                'removedVideoId': videoId,
              },
              cleanUp,
            ],
      cancelToken: cancelToken,
    );
  }

  // ---- プレイリストの作成・編集（YtmPlaylistApi） ----

  void _requirePlaylistAuth(String operation) {
    final creds = _credentialsProvider?.call();
    if (creds == null || !creds.isValid) {
      throw YtmPlaylistException(operation);
    }
  }

  Future<Map<String, dynamic>> _editPlaylist(
    String operation,
    String playlistId,
    List<Map<String, dynamic>> actions, {
    CancelToken? cancelToken,
  }) async {
    _requirePlaylistAuth(operation);
    final json = await _postWebRemix(
      'browse/edit_playlist',
      body: {'playlistId': bareYtmPlaylistId(playlistId), 'actions': actions},
      cancelToken: cancelToken,
    );
    if (json['status'] != 'STATUS_SUCCEEDED') {
      DeviceLog.write('playlist', '$operation failed status');
      throw YtmPlaylistException(operation);
    }
    DeviceLog.write('playlist', '$operation ok');
    return json;
  }

  @override
  Future<List<YtmPlaylistOption>> fetchAddToPlaylistOptions(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    _requirePlaylistAuth('options');
    final json = await _postWebRemix(
      'playlist/get_add_to_playlist',
      body: {
        'videoIds': [videoId],
      },
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parseAddToPlaylistOptions(json);
  }

  @override
  Future<String> createPlaylist({
    required String title,
    String description = '',
    YtmPlaylistPrivacy privacy = YtmPlaylistPrivacy.private,
    List<String> videoIds = const [],
    CancelToken? cancelToken,
  }) async {
    _requirePlaylistAuth('create');
    final json = await _postWebRemix(
      'playlist/create',
      body: {
        'title': title,
        'description': description,
        'privacyStatus': privacy.apiValue,
        if (videoIds.isNotEmpty) 'videoIds': videoIds,
      },
      cancelToken: cancelToken,
    );
    final id = json['playlistId'];
    if (id is! String || id.isEmpty) {
      DeviceLog.write('playlist', 'create failed');
      throw const YtmPlaylistException('create');
    }
    DeviceLog.write('playlist', 'create ok');
    return bareYtmPlaylistId(id);
  }

  @override
  Future<String?> addToPlaylist(
    String playlistId,
    String videoId, {
    bool allowDuplicate = false,
    CancelToken? cancelToken,
  }) async => YtmInnerTubeParser.extractAddedSetVideoId(
    await _editPlaylist('add', playlistId, [
      {
        'action': 'ACTION_ADD_VIDEO',
        'addedVideoId': videoId,
        // 公式は重複を判定しないため、重複は追加前に中身を読んで確認する。
        // 承知で入れる時は重複処理の指定を送らない（SKIP は「重複を入れない」）。
        if (!allowDuplicate) 'dedupeOption': 'DEDUPE_OPTION_CHECK',
      },
    ], cancelToken: cancelToken),
  );

  @override
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  }) async {
    _requirePlaylistAuth('suggestions');
    var token = reloadToken;
    if (token == null) {
      // おすすめは、プレイリストの応答の 2 列目のセクション一覧の続きにある。
      final page = await _postWebRemix(
        'browse',
        body: {'browseId': ytmPlaylistBrowseId(playlistId)},
        cancelToken: cancelToken,
      );
      token = YtmInnerTubeParser.extractPlaylistSuggestionsToken(page);
      if (token == null) return const YtmPlaylistSuggestions(tracks: []);
    }
    final json = await _postWebRemix(
      'browse',
      body: {'continuation': token},
      cancelToken: cancelToken,
    );
    return YtmInnerTubeParser.parsePlaylistSuggestions(json);
  }

  @override
  Future<void> removeFromPlaylist(
    String playlistId, {
    required String videoId,
    required String setVideoId,
    CancelToken? cancelToken,
  }) async => _editPlaylist('remove', playlistId, [
    {
      'action': 'ACTION_REMOVE_VIDEO',
      'removedVideoId': videoId,
      'setVideoId': setVideoId,
    },
  ], cancelToken: cancelToken);

  @override
  Future<void> movePlaylistItem(
    String playlistId, {
    required String setVideoId,
    String? beforeSetVideoId,
    CancelToken? cancelToken,
  }) async => _editPlaylist('move', playlistId, [
    {
      'action': 'ACTION_MOVE_VIDEO_BEFORE',
      'setVideoId': setVideoId,
      'movedSetVideoIdSuccessor': ?beforeSetVideoId,
    },
  ], cancelToken: cancelToken);

  @override
  Future<void> editPlaylistDetails(
    String playlistId, {
    String? title,
    String? description,
    YtmPlaylistPrivacy? privacy,
    CancelToken? cancelToken,
  }) {
    final actions = <Map<String, dynamic>>[
      if (title != null)
        {'action': 'ACTION_SET_PLAYLIST_NAME', 'playlistName': title},
      if (description != null)
        {
          'action': 'ACTION_SET_PLAYLIST_DESCRIPTION',
          'playlistDescription': description,
        },
      if (privacy != null)
        {
          'action': 'ACTION_SET_PLAYLIST_PRIVACY',
          'playlistPrivacy': privacy.apiValue,
        },
    ];
    if (actions.isEmpty) return Future.value();
    return _editPlaylist(
      'edit',
      playlistId,
      actions,
      cancelToken: cancelToken,
    ).then((_) {});
  }

  @override
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  }) async {
    _requirePlaylistAuth(saved ? 'library_save' : 'library_remove');
    final id = bareYtmPlaylistId(playlistId.trim());
    if (id.isEmpty) throw YtmPlaylistException('library_save');
    final json = await _postWebRemix(
      saved ? 'like/like' : 'like/removelike',
      body: {
        'target': {'playlistId': id},
      },
      cancelToken: cancelToken,
    );
    // HTTP 200 でも処理に失敗した応答（error・成功以外の status）は失敗とする
    final status = json['status'];
    if (json['error'] != null ||
        (status != null && status != 'STATUS_SUCCEEDED')) {
      DeviceLog.write('playlist', 'library save failed status');
      throw YtmPlaylistException(saved ? 'library_save' : 'library_remove');
    }
  }

  @override
  Future<void> deletePlaylist(
    String playlistId, {
    CancelToken? cancelToken,
  }) async {
    _requirePlaylistAuth('delete');
    final json = await _postWebRemix(
      'playlist/delete',
      body: {'playlistId': bareYtmPlaylistId(playlistId)},
      cancelToken: cancelToken,
    );
    final status = json['status'];
    if (status != null && status != 'STATUS_SUCCEEDED') {
      DeviceLog.write('playlist', 'delete failed status');
      throw const YtmPlaylistException('delete');
    }
    DeviceLog.write('playlist', 'delete ok');
  }

  Future<Map<String, dynamic>> _postWebRemix(
    String endpoint, {
    required Map<String, dynamic> body,
    YtmAuthCredentials? overrideCredentials,
    CancelToken? cancelToken,
  }) async {
    final creds = overrideCredentials ?? _credentialsProvider?.call();
    final authKey = (creds != null && creds.isValid)
        ? (creds.isServerManaged ? 'server' : creds.sapisid)
        : 'guest';
    if (overrideCredentials == null && _visitorAuthKey != authKey) {
      _visitorAuthKey = authKey;
      _visitorData = null;
    }

    final url = _buildEndpointUrl(hostAlias: 'music', endpoint: endpoint);
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': webRemixClientVersion,
          'hl': 'ja',
          'gl': 'JP',
          'visitorData': ?_visitorData,
        },
      },
      ...body,
    };

    final authHeaders = (creds != null && creds.isValid)
        ? SapisidHashGenerator.buildAuthHeaders(
            credentials: creds,
            isWeb: _isWeb,
          )
        : const <String, String>{};

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-YouTube-Client-Name': '67',
      'X-YouTube-Client-Version': webRemixClientVersion,
      'X-Goog-Visitor-Id': ?_visitorData,
      ...authHeaders,
      if (_isWeb)
        'X-Ytm-Target-Ua': webRemixUserAgent
      else ...{
        'User-Agent': webRemixUserAgent,
        'Origin': 'https://music.youtube.com',
        'Referer': 'https://music.youtube.com/',
      },
    };

    final response = await _dio.post<Map<String, dynamic>>(
      url,
      data: payload,
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );

    final data = response.data ?? const <String, dynamic>{};
    _captureVisitorData(data);
    return data;
  }

  /// Sends a strictly signed-out WEB_REMIX request without reading or writing
  /// account credentials or signed-in visitor data.
  Future<Map<String, dynamic>> _postWebRemixSignedOut(
    String endpoint, {
    required Map<String, dynamic> body,
    String hl = 'ja',
    String gl = 'JP',
    CancelToken? cancelToken,
  }) async {
    final url = _buildEndpointUrl(hostAlias: 'music', endpoint: endpoint);
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': webRemixClientVersion,
          'hl': hl,
          'gl': gl,
        },
      },
      ...body,
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-YouTube-Client-Name': '67',
      'X-YouTube-Client-Version': webRemixClientVersion,
      'User-Agent': webRemixUserAgent,
      'Origin': 'https://music.youtube.com',
      'Referer': 'https://music.youtube.com/',
    };

    final response = await _dio.post<Map<String, dynamic>>(
      url,
      data: payload,
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );
    return response.data ?? const <String, dynamic>{};
  }

  /// Sends a strictly signed-out YouTube WEB request without account cookies
  /// or authorization headers (used by read-only live chat).
  Future<Map<String, dynamic>> _postYouTubeWeb(
    String endpoint, {
    required Map<String, dynamic> body,
    CancelToken? cancelToken,
  }) async {
    final url = _buildEndpointUrl(hostAlias: 'www', endpoint: endpoint);
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': webLiveChatClientVersion,
          'hl': 'en',
          'gl': 'US',
        },
      },
      ...body,
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-YouTube-Client-Name': '1',
      'X-YouTube-Client-Version': webLiveChatClientVersion,
      'User-Agent': webRemixUserAgent,
      'Origin': 'https://www.youtube.com',
      'Referer': 'https://www.youtube.com/',
    };

    final response = await _dio.post<Map<String, dynamic>>(
      url,
      data: payload,
      options: Options(headers: headers),
      cancelToken: cancelToken,
    );
    return response.data ?? const <String, dynamic>{};
  }

  @override
  Future<StationLiveChatPage> fetchInitialLiveChat(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    final trimmed = videoId.trim();
    if (_isWeb || trimmed.isEmpty) {
      return const StationLiveChatPage.unavailable();
    }
    final nextJson = await _postYouTubeWeb(
      'next',
      body: {'videoId': trimmed},
      cancelToken: cancelToken,
    );
    final details = StationLiveChatParser.extractStreamDetails(nextJson);
    final continuation = StationLiveChatParser.extractInitialContinuation(
      nextJson,
    );
    if (continuation == null || continuation.isEmpty) {
      return StationLiveChatPage.unavailable(streamDetails: details);
    }
    final page = await fetchLiveChatContinuation(
      continuation,
      cancelToken: cancelToken,
    );
    return page.withStreamDetails(details);
  }

  @override
  Future<StationLiveChatPage> fetchLiveChatContinuation(
    String continuation, {
    CancelToken? cancelToken,
  }) async {
    final trimmed = continuation.trim();
    if (_isWeb || trimmed.isEmpty) {
      return const StationLiveChatPage.unavailable();
    }
    final chatJson = await _postYouTubeWeb(
      'live_chat/get_live_chat',
      body: {'continuation': trimmed},
      cancelToken: cancelToken,
    );
    return StationLiveChatParser.parseLiveChatResponse(chatJson);
  }

  @override
  Future<StationStreamDetails?> fetchStreamDetails(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    final trimmed = videoId.trim();
    if (_isWeb || trimmed.isEmpty) {
      return null;
    }
    final nextJson = await _postYouTubeWeb(
      'next',
      body: {'videoId': trimmed},
      cancelToken: cancelToken,
    );
    return StationLiveChatParser.extractStreamDetails(nextJson);
  }

  @override
  Future<YtmResolvedBrowseTarget?> resolveUrl(
    Uri url, {
    CancelToken? cancelToken,
  }) async {
    final json = await _postWebRemix(
      'navigation/resolve_url',
      body: {'url': url.toString()},
      cancelToken: cancelToken,
    );
    return parseResolvedBrowseTarget(json);
  }

  String _buildEndpointUrl({
    required String hostAlias,
    required String endpoint,
  }) {
    if (_isWeb) {
      return '/api/ytm-proxy/$hostAlias/youtubei/v1/$endpoint?prettyPrint=false';
    }
    final origin = hostAlias == 'music'
        ? 'https://music.youtube.com'
        : 'https://www.youtube.com';
    return '$origin/youtubei/v1/$endpoint?prettyPrint=false';
  }

  void _captureVisitorData(Map<String, dynamic> json) {
    final vd = _extractVisitorData(json);
    if (vd != null) {
      _visitorData = vd;
    }
  }

  String? _extractVisitorData(Map<String, dynamic> json) {
    final ctx = json['responseContext'];
    if (ctx is Map) {
      final vd = ctx['visitorData'];
      if (vd is String && vd.isNotEmpty) {
        return vd;
      }
    }
    return null;
  }
}

/// 匿名経路 1 試行分の結果分類。
class _PlayerRouteResult {
  const _PlayerRouteResult({
    this.stream,
    this.unplayable = false,
    this.videoMissing = false,
    this.playabilityUnavailable = false,
    this.liveOffline = false,
    this.error,
  });

  final YtmStreamInfo? stream;

  /// playability status が UNPLAYABLE だったか（代替発火条件）。
  final bool unplayable;

  /// playability status が ERROR だったか（存在しない動画など）。
  final bool videoMissing;

  /// UNPLAYABLE 等の再生不可系応答でストリームが無かったか
  /// （IOS_PRODUCER の発火条件）。
  final bool playabilityUnavailable;

  /// Whether the status was LIVE_STREAM_OFFLINE.
  final bool liveOffline;

  /// Whether this route definitely has no live stream. A playable recording of
  /// an ended broadcast counts too.
  bool get saysOffAir =>
      unplayable ||
      videoMissing ||
      liveOffline ||
      (stream != null && !stream!.isLive);

  /// ネットワーク／HTTP エラーまたは 1 試行タイムアウトの例外。
  final DioException? error;
}

/// 同一 videoId を匿名の全経路で試した結果。
class _AnonymousResult {
  const _AnonymousResult({
    this.stream,
    this.unplayable = false,
    this.iosError,
    this.allRoutesRefused = false,
    this.trackUnavailable = false,
    this.videoMissing = false,
  });

  final YtmStreamInfo? stream;

  /// いずれかの経路が UNPLAYABLE だったか（代替発火条件）。
  final bool unplayable;
  final DioException? iosError;

  /// 全経路が OK 以外の playability status を返したか。
  final bool allRoutesRefused;

  /// 全経路が UNPLAYABLE か ERROR を返したか。
  final bool trackUnavailable;

  /// 全経路が ERROR を返したか。
  final bool videoMissing;
}

/// Why one playback acquisition failed, collected over all routes.
class _StreamDiagnosis {
  bool rateLimited = false;
  bool trackUnavailable = false;

  /// Some step ended without a definite answer (network error, timeout).
  bool inconclusive = false;
  DioException? error;

  void recordError(DioException e) {
    error ??= e;
    inconclusive = true;
    if (e.response?.statusCode == 429) {
      rateLimited = true;
      error = e;
    }
  }

  YtmStreamFailure get failure => rateLimited
      ? YtmStreamFailure.rateLimited
      : trackUnavailable && !inconclusive
      ? YtmStreamFailure.unavailable
      : YtmStreamFailure.transient;
}

/// 匿名解決の試行タイムアウト。[deadlineExceeded] が真なら総上限到達で、
/// 後段の試行を開始しない。偽なら 1 試行の上限で、残り時間の範囲で
/// 後段を試してよい。
class _AnonymousAttemptTimeout implements Exception {
  const _AnonymousAttemptTimeout({required this.deadlineExceeded});

  final bool deadlineExceeded;
}

/// 匿名解決フェーズ 1 回分の状態。総上限デッドライン（単調時計）と
/// 解決単位の visitorData を持ち、同時解決で共有しない。
class _AnonymousResolution {
  _AnonymousResolution({
    required this._totalTimeout,
    required this._attemptTimeout,
    required this._outerCancelToken,
    required this.visitorData,
    this.diagnosis,
  }) : _stopwatch = Stopwatch()..start();

  final Duration _totalTimeout;
  final Duration _attemptTimeout;
  final CancelToken? _outerCancelToken;
  final Stopwatch _stopwatch;

  /// Collects failure reasons (playback only).
  final _StreamDiagnosis? diagnosis;

  /// この解決で共有する匿名 visitorData。
  String? visitorData;

  /// 取得を試みたか。失敗時は再生不可による無効化まで再試行しない。
  bool visitorDataFetchAttempted = false;

  /// 再生不可で無効化され、後段の前に再取得が必要か。
  bool visitorDataNeedsReacquire = false;

  /// Whether a route answered LOGIN_REQUIRED.
  bool loginRequired = false;

  Duration get elapsed => _stopwatch.elapsed;

  /// 匿名フェーズ外の処理（最後の手段の認証経路）の間、デッドラインを止める。
  void pauseDeadline() => _stopwatch.stop();

  void resumeDeadline() => _stopwatch.start();

  Duration get _remaining => _totalTimeout - _stopwatch.elapsed;

  /// 1 試行を実行する。試行上限は min（1 試行上限、デッドライン残り）
  /// で切り詰め、上限到達時は子 CancelToken を切って裏処理も止める。
  /// 残り時間が無い場合は試行を開始しない。外側キャンセルは
  /// DioException（cancel）として即座に伝播させる。
  Future<T> attempt<T>(
    Future<T> Function(CancelToken childToken) run, {
    Duration? maxDuration,
  }) async {
    final outer = _outerCancelToken;
    if (outer != null && outer.isCancelled) {
      throw DioException(
        requestOptions: RequestOptions(path: ''),
        type: DioExceptionType.cancel,
      );
    }
    final remaining = _remaining;
    if (remaining <= Duration.zero) {
      throw const _AnonymousAttemptTimeout(deadlineExceeded: true);
    }
    final effectiveCap = maxDuration != null && maxDuration < _attemptTimeout
        ? maxDuration
        : _attemptTimeout;
    final deadlineBound = remaining <= effectiveCap;
    final limit = deadlineBound ? remaining : effectiveCap;
    if (limit <= Duration.zero) {
      throw _AnonymousAttemptTimeout(deadlineExceeded: deadlineBound);
    }

    final childToken = CancelToken();
    final completer = Completer<T>();
    final timer = Timer(limit, () {
      if (!childToken.isCancelled) {
        childToken.cancel(
          deadlineBound ? 'anonymous deadline' : 'anonymous attempt timeout',
        );
      }
      if (!completer.isCompleted) {
        completer.completeError(
          _AnonymousAttemptTimeout(deadlineExceeded: deadlineBound),
        );
      }
    });
    StreamSubscription<dynamic>? cancelSub;
    if (outer != null) {
      cancelSub = outer.whenCancel.asStream().listen((_) {
        if (!childToken.isCancelled) {
          childToken.cancel('cancelled');
        }
        if (!completer.isCompleted) {
          completer.completeError(
            DioException(
              requestOptions: RequestOptions(path: ''),
              type: DioExceptionType.cancel,
            ),
          );
        }
      });
    }
    // タイムアウト・キャンセル後に裏処理が完了しても結果は捨て、
    // 遅れて出たエラーで未処理例外にしない。
    unawaited(
      Future<T>.sync(() => run(childToken)).then(
        (value) {
          if (!completer.isCompleted) {
            completer.complete(value);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!completer.isCompleted) {
            completer.completeError(error, stackTrace);
          }
        },
      ),
    );
    try {
      return await completer.future;
    } finally {
      timer.cancel();
      await cancelSub?.cancel();
    }
  }
}

/// 代替動画フォールバックの候補判定に使う元曲メタデータ。
class _AlternativeMetadata {
  _AlternativeMetadata._(this.title, this.artist, this.durationSeconds);

  final String title;
  final String artist;
  final int? durationSeconds;

  /// 曲名・アーティストが正規化後も空でない場合のみ有効。
  /// 空文字の包含判定が空虚に真になる誤爆を避ける。
  static _AlternativeMetadata? fromTrack(YtmTrack? track) {
    if (track == null) {
      return null;
    }
    final title = track.title.trim();
    final artist = track.artist.trim();
    if (_normalize(title).isEmpty || _normalize(artist).isEmpty) {
      return null;
    }
    return _AlternativeMetadata._(title, artist, track.durationSeconds);
  }

  /// 曲検索用に曲名を整える。全角の括弧・角括弧類を空白にし、空白を詰める。
  static String searchableTitle(String title) {
    return title
        .replaceAll(RegExp(r'[（）［］【】「」『』〔〕｛｝]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  bool matches(String originalVideoId, YtmTrack candidate) {
    final candidateId = candidate.videoId.trim();
    if (candidateId.isEmpty || candidateId == originalVideoId) {
      return false;
    }
    if (!_containsEitherWay(_normalize(title), _normalize(candidate.title))) {
      return false;
    }
    if (!_containsEitherWay(
          _normalize(_stripTopic(artist)),
          _normalize(_stripTopic(candidate.artist)),
        ) &&
        !_artistTokensInTitle(candidate.title)) {
      return false;
    }
    final duration = durationSeconds;
    if (duration != null) {
      final candidateDuration = candidate.durationSeconds;
      if (candidateDuration == null ||
          (candidateDuration - duration).abs() > 3) {
        return false;
      }
    }
    return !_hasExclusionWord(title, candidate.title);
  }

  /// アーティスト名の全トークンが候補タイトルに含まれるか。
  ///
  /// 「SawanoHiroyuki[nZk] Feat. mizuki - ViEW」のように、アップロード
  /// チャンネル名がアーティストと一致せず、タイトル側にアーティスト表記が
  /// ある候補を拾う。曲名一致・再生時間一致・除外語チェックと併用する。
  bool _artistTokensInTitle(String candidateTitle) {
    final tokens = _stripTopic(artist)
        .toLowerCase()
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((token) => token.length >= 3)
        .toList();
    if (tokens.isEmpty) {
      return false;
    }
    final normalizedTitle = _normalize(candidateTitle);
    return tokens.every(normalizedTitle.contains);
  }

  /// 小文字化し、文字と数字以外を取り除く（MV の装飾や記号差を吸収する）。
  static String _normalize(String value) {
    return value.toLowerCase().replaceAll(
      RegExp(r'[^\p{L}\p{N}]', unicode: true),
      '',
    );
  }

  static bool _containsEitherWay(String a, String b) {
    return a.isNotEmpty && b.isNotEmpty && (a.contains(b) || b.contains(a));
  }

  /// Topic チャンネルの「- Topic」接尾辞を比較用に外す。
  static String _stripTopic(String artist) {
    return artist.replaceAll(
      RegExp(r'\s*-\s*topic\s*$', caseSensitive: false),
      '',
    );
  }

  static const List<String> _exclusionWordsEn = [
    'cover',
    'live',
    'remix',
    'instrumental',
    'karaoke',
    'acoustic',
    'nightcore',
  ];
  static const List<String> _exclusionWordsJa = [
    'カバー',
    '歌ってみた',
    'ライブ',
    'リミックス',
    'インスト',
    'カラオケ',
    '弾いてみた',
    '叩いてみた',
    '踊ってみた',
    'アカペラ',
    'オフボーカル',
  ];

  /// 元タイトルにない除外語を候補タイトルが含むか。
  /// 英語は単語境界で判定し、"Alive" のような部分一致で誤爆しない。
  static bool _hasExclusionWord(String originalTitle, String candidateTitle) {
    final original = originalTitle.toLowerCase();
    final candidate = candidateTitle.toLowerCase();
    for (final word in _exclusionWordsEn) {
      final pattern = RegExp('\\b$word\\b');
      if (pattern.hasMatch(candidate) && !pattern.hasMatch(original)) {
        return true;
      }
    }
    for (final word in _exclusionWordsJa) {
      if (candidate.contains(word) && !original.contains(word)) {
        return true;
      }
    }
    return false;
  }
}
