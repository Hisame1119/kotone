import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../../auth/data/sapisid_hash.dart';
import '../../auth/domain/auth_models.dart';
import '../domain/ytm_models.dart';

import 'package:flutter/foundation.dart';

import '../../../core/diagnostics/device_log.dart';

import 'premium_script_cache.dart';
import 'signature_decipherer.dart';
import 'ytm_innertube_parser.dart';
import 'ytm_live_stream_api.dart';

/// 認証済み WEB_REMIX 経路で Premium 高音質ストリームを解決する。
///
/// signatureCipher 形式のフォーマットを EJS ソルバーで解読する。
/// 失敗時は null を返し、呼び出し側が匿名経路へフォールバックする。
/// Cookie 値・署名済み URL はログに出さない（itag / ビットレート /
/// 所要時間のみ）。
/// Premium 高音質ストリーム解決の抽象インターフェース。
abstract interface class PremiumAudioResolver {
  /// [lastResort] が true のときは、匿名経路で再生できない曲を救う目的で
  /// 標準音質のフォーマット（251 / 140）も受け入れる。false（高音質の
  /// 第一候補）では Premium 判定（774 / 141）に通らなければ null。
  Future<YtmStreamInfo?> resolve(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  });

  /// ソルバー／プレイヤーを先行取得・ロードする。再生をブロックしない。
  Future<void> warmUp();
}

/// Fetches a live stream as the signed-in user, for when the anonymous routes
/// are refused.
abstract interface class SignedInLiveResolver {
  /// The HLS master of the broadcast [videoId], or null. No credentials are
  /// part of the result. Throws [YtmLiveEndedException] when there is no such
  /// broadcast.
  Future<YtmStreamInfo?> resolveLiveHls(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
  });
}

class PremiumStreamResolver
    implements PremiumAudioResolver, SignedInLiveResolver {
  PremiumStreamResolver({
    required this._dio,
    required this._credentialsProvider,
    required this._isIos,
    SignatureDecipherer? decipherer,
    PremiumScriptCache? scriptCache,
    DateTime Function()? clock,
  }) : _scriptCache = scriptCache ?? createPremiumScriptCache(),
       _clock = clock ?? DateTime.now {
    _decipherer =
        decipherer ??
        createSignatureDecipherer(loadSolverScripts: _loadSolverScripts);
  }

  static const String webRemixClientVersion = '1.20260707.12.00';
  static const String webRemixUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';

  /// EJS ソルバーはバージョン固定＋ハッシュ検証で取得する。
  /// 更新時はバージョンとハッシュを同時に差し替える。
  static const String ejsVersion = '0.9.0';
  static const String ejsLibUrl =
      'https://github.com/yt-dlp/ejs/releases/download/$ejsVersion/yt.solver.lib.min.js';
  static const String ejsCoreUrl =
      'https://github.com/yt-dlp/ejs/releases/download/$ejsVersion/yt.solver.core.min.js';
  static const String ejsLibSha256 =
      'e6fe4b2737342acc9d89fa5f92d396327f70e4eb440502559dd10698db4eeb92';
  static const String ejsCoreSha256 =
      '0d53402acfb7633a0cef0f7721a4c6afcaf535e69b9929b3735cd91d86b4d304';

  /// プレイヤースクリプトの永続キャッシュ有効期限。
  static const Duration playerCacheTtl = Duration(hours: 12);

  final Dio _dio;
  final YtmAuthCredentials? Function()? _credentialsProvider;
  final bool _isIos;
  final PremiumScriptCache _scriptCache;
  final DateTime Function() _clock;
  late final SignatureDecipherer _decipherer;

  /// 認証エラーが何回連続したら Premium を一時停止するか。
  /// 年齢制限曲などの曲依存 LOGIN_REQUIRED や一過性の 403 で
  /// 全曲を匿名経路へ落とさないため、1 回では止めない。
  static const int authFailureThreshold = 2;

  /// 認証エラーで一時停止した Premium を自動で再試行するまでの時間。
  static const Duration authDisableCooldown = Duration(minutes: 15);

  ({String lib, String core})? _solverScripts;
  ({String playerId, String playerJs, int sts, DateTime fetchedAt})?
  _playerMeta;
  Future<void>? _warmUpFuture;
  String? _preparedPlayerId;

  /// 認証エラー（LOGIN_REQUIRED / 401 / 403）の連続回数と、その認証情報。
  /// 成功で 0 に戻る。認証情報が変われば数え直す。
  String? _authFailureKey;
  int _authFailureCount = 0;

  /// 連続認証エラーで Premium を一時停止した認証情報と再開時刻。
  /// 認証情報が変わるか再開時刻を過ぎれば再試行する。
  String? _authDisabledKey;
  DateTime? _authDisabledUntil;

  bool _isAuthDisabled(YtmAuthCredentials creds) {
    if (_authDisabledKey != creds.sapisid) return false;
    final until = _authDisabledUntil;
    if (until != null && !_clock().isBefore(until)) {
      _authDisabledKey = null;
      _authDisabledUntil = null;
      _authFailureCount = 0;
      return false;
    }
    return true;
  }

  void _recordAuthFailure(YtmAuthCredentials creds) {
    if (_authFailureKey != creds.sapisid) {
      _authFailureKey = creds.sapisid;
      _authFailureCount = 0;
    }
    _authFailureCount += 1;
    if (_authFailureCount >= authFailureThreshold) {
      _authDisabledKey = creds.sapisid;
      _authDisabledUntil = _clock().add(authDisableCooldown);
      _log('auth failures=$_authFailureCount; premium paused');
    }
  }

  void _recordAuthSuccess(YtmAuthCredentials creds) {
    if (_authFailureKey == creds.sapisid) _authFailureCount = 0;
  }

  /// 解決処理を直列化するキュー。タイムアウト後も裏で走る解決と
  /// 次曲の解決が競合しないようにする。
  Future<void> _resolveQueue = Future<void>.value();

  @override
  Future<void> warmUp() {
    final existing = _warmUpFuture;
    if (existing != null) return existing;
    final future = () async {
      try {
        final creds = _credentialsProvider?.call();
        if (creds == null || !creds.isValid || creds.isServerManaged) {
          return;
        }
        if (_isAuthDisabled(creds)) return;
        final stopwatch = Stopwatch()..start();
        // ソルバー読み込みをプレイヤー取得と並行させる。
        final solverFuture = _loadSolverScripts().then((_) {}, onError: (_) {});
        final meta = await _ensurePlayerMeta();
        await solverFuture;
        if (meta != null) await _cleanupStaleCaches(meta.playerId);
        if (meta == null) return;
        _log('warmUp metaMs=${stopwatch.elapsedMilliseconds}');
        await _ensureDeciphererPrepared(meta);
        _log(
          'warmUp done playerId=${meta.playerId} totalMs=${stopwatch.elapsedMilliseconds}',
        );
      } catch (_) {
        // ウォームアップ失敗は再生時の通常経路で再試行される。
      } finally {
        _warmUpFuture = null;
      }
    }();
    _warmUpFuture = future;
    return future;
  }

  @override
  Future<YtmStreamInfo?> resolve(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  }) {
    final completer = Completer<YtmStreamInfo?>();
    _resolveQueue = _resolveQueue.then((_) async {
      try {
        completer.complete(
          await _resolveWithRetry(
            videoId,
            visitorData: visitorData,
            cancelToken: cancelToken,
            lastResort: lastResort,
          ),
        );
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<YtmStreamInfo?> _resolveWithRetry(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  }) async {
    _throwIfCancelled(cancelToken);
    final first = await _resolveOnce(
      videoId,
      visitorData: visitorData,
      cancelToken: cancelToken,
      lastResort: lastResort,
    );
    if (first.stream != null || !first.decipherFailed) {
      return first.stream;
    }
    // 解読失敗時はプレイヤーキャッシュを捨てて1回だけ再試行する。
    // ただしキャンセル済み（タイムアウト含む）なら予算外なので止める。
    _throwIfCancelled(cancelToken);
    _log('decipher failed; invalidating player cache and retrying once');
    await _invalidatePlayerCache();
    final second = await _resolveOnce(
      videoId,
      visitorData: visitorData,
      cancelToken: cancelToken,
      lastResort: lastResort,
    );
    return second.stream;
  }

  static void _throwIfCancelled(CancelToken? cancelToken) {
    if (cancelToken?.isCancelled ?? false) {
      throw DioException(
        requestOptions: RequestOptions(path: 'premium-resolve'),
        type: DioExceptionType.cancel,
      );
    }
  }

  Future<({YtmStreamInfo? stream, bool decipherFailed})> _resolveOnce(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
    bool lastResort = false,
  }) async {
    final creds = _credentialsProvider?.call();
    if (creds == null || !creds.isValid || creds.isServerManaged) {
      _log(
        'no usable credentials present=${creds != null} '
        'valid=${creds?.isValid} serverManaged=${creds?.isServerManaged}',
      );
      return (stream: null, decipherFailed: false);
    }
    if (_isAuthDisabled(creds)) {
      _log('auth paused after repeated failures');
      return (stream: null, decipherFailed: false);
    }
    _log('resolve start lastResort=$lastResort');
    final stopwatch = Stopwatch()..start();
    try {
      _throwIfCancelled(cancelToken);
      final meta = await _ensurePlayerMeta(cancelToken: cancelToken);
      if (meta != null) {
        unawaited(_cleanupStaleCaches(meta.playerId));
      }
      if (meta == null) {
        _log('player meta unavailable');
        return (stream: null, decipherFailed: false);
      }
      _throwIfCancelled(cancelToken);

      final data = await _postPlayer(
        videoId,
        creds: creds,
        sts: meta.sts,
        visitorData: visitorData,
        cancelToken: cancelToken,
      );
      if (data == null) return (stream: null, decipherFailed: false);

      final playability = data['playabilityStatus'];
      final status = playability is Map ? playability['status'] : null;
      if (status != 'OK') {
        _log('playability=$status');
        if (status == 'LOGIN_REQUIRED') {
          _recordAuthFailure(creds);
        } else {
          // 認証は通っている（曲依存の不可）ので連続数を戻す。
          _recordAuthSuccess(creds);
        }
        return (stream: null, decipherFailed: false);
      }

      final streamingData = data['streamingData'];
      final formats = streamingData is Map
          ? streamingData['adaptiveFormats']
          : null;
      if (formats is! List) return (stream: null, decipherFailed: false);

      final audioFormats = <Map<String, dynamic>>[];
      for (final fmt in formats) {
        if (fmt is! Map) continue;
        final map = fmt.map((k, v) => MapEntry(k.toString(), v));
        final mime = (map['mimeType'] as String? ?? '').toLowerCase();
        if (!mime.startsWith('audio/')) continue;
        if (map['signatureCipher'] is String || map['url'] is String) {
          audioFormats.add(map);
        }
      }
      _log('audio itags=${audioFormats.map((f) => f['itag']).join(',')}');

      final chosen = chooseFormat(
        audioFormats,
        isIos: _isIos,
        acceptStandardQuality: lastResort,
      );
      if (chosen == null) {
        // Premium フォーマットなし（非 Premium・曲依存等）。
        // 認証エラーではないため無効化せず、次曲で再試行する。
        _log('no premium format');
        return (stream: null, decipherFailed: false);
      }
      final itag = (chosen['itag'] as num?)?.toInt() ?? 0;
      final bitrate =
          (chosen['bitrate'] as num?)?.toInt() ??
          (chosen['averageBitrate'] as num?)?.toInt() ??
          0;

      final String url;
      int? solveMs;
      int? preprocessMs;
      int? evalMs;
      final directUrl = chosen['url'];
      if (directUrl is String && directUrl.isNotEmpty) {
        // 署名なしの直リンクでも n が付いていれば変換しないと帯域制限で
        // 再生が止まるため、n のみ解読する。
        final nChallenge = Uri.parse(directUrl).queryParameters['n'] ?? '';
        if (nChallenge.isEmpty) {
          url = directUrl;
        } else {
          _throwIfCancelled(cancelToken);
          await _ensureDeciphererPrepared(meta);
          _throwIfCancelled(cancelToken);
          final deciphered = await _decipherer.decipher(
            playerId: meta.playerId,
            playerJs: meta.playerJs,
            sigChallenge: '',
            nChallenge: nChallenge,
          );
          if (deciphered == null ||
              !isPlausibleN(n: deciphered.n, nChallenge: nChallenge)) {
            _log('n decipher failed itag=$itag');
            return (stream: null, decipherFailed: true);
          }
          solveMs = deciphered.solveMs;
          preprocessMs = deciphered.preprocessMs;
          evalMs = deciphered.evalMs;
          url = buildDecipheredUrl(
            baseUrl: directUrl,
            sig: null,
            n: deciphered.n,
          );
        }
      } else {
        final cipher = chosen['signatureCipher'] as String;
        final parts = Uri.splitQueryString(cipher);
        final sigChallenge = parts['s'];
        final sp = parts['sp'] ?? 'sig';
        final baseUrl = parts['url'];
        if (sigChallenge == null || baseUrl == null) {
          _log('cipher parse failed itag=$itag');
          return (stream: null, decipherFailed: true);
        }
        // n がないフォーマットは解読失敗ではなく、sig のみ解読する。
        final nChallenge = Uri.parse(baseUrl).queryParameters['n'] ?? '';
        _throwIfCancelled(cancelToken);
        await _ensureDeciphererPrepared(meta);
        _throwIfCancelled(cancelToken);
        final deciphered = await _decipherer.decipher(
          playerId: meta.playerId,
          playerJs: meta.playerJs,
          sigChallenge: sigChallenge,
          nChallenge: nChallenge,
        );
        if (deciphered == null) {
          _log('decipher failed itag=$itag');
          return (stream: null, decipherFailed: true);
        }
        if (!isPlausibleDeciphered(
          sig: deciphered.sig,
          n: deciphered.n,
          sigChallenge: sigChallenge,
          nChallenge: nChallenge,
        )) {
          // キャッシュ汚染等で誤った解読結果が返ると再生が止まるため、
          // 形式が怪しければ解読失敗として再取得＋匿名フォールバックへ。
          _log('decipher result implausible itag=$itag');
          return (stream: null, decipherFailed: true);
        }
        solveMs = deciphered.solveMs;
        preprocessMs = deciphered.preprocessMs;
        evalMs = deciphered.evalMs;
        url = buildDecipheredUrl(
          baseUrl: baseUrl,
          sp: sp,
          sig: deciphered.sig,
          n: deciphered.n,
        );
      }
      _recordAuthSuccess(creds);

      final videoDetails = data['videoDetails'];
      final durationSeconds = videoDetails is Map
          ? int.tryParse(videoDetails['lengthSeconds']?.toString() ?? '')
          : null;
      final approxMs = switch (chosen['approxDurationMs']) {
        num n => n.toInt(),
        String s => int.tryParse(s.trim()),
        _ => null,
      };

      _log(
        'resolved itag=$itag bitrate=$bitrate '
        'solveMs=$solveMs preprocessMs=$preprocessMs evalMs=$evalMs '
        'totalMs=${stopwatch.elapsedMilliseconds}',
      );
      return (
        stream: YtmStreamInfo(
          videoId: videoId,
          url: url,
          mimeType: chosen['mimeType'] as String? ?? 'audio/mp4',
          bitrate: bitrate,
          durationSeconds: durationSeconds,
          durationMs: approxMs,
          expiresAt: YtmInnerTubeParser.parseStreamExpiry(url),
          decipherMs: solveMs,
          headers: const {'User-Agent': webRemixUserAgent},
        ),
        decipherFailed: false,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      final status = e.response?.statusCode;
      _log('request failed status=$status type=${e.type}');
      if (status == 401 || status == 403) {
        _recordAuthFailure(creds);
      }
      return (stream: null, decipherFailed: false);
    } catch (e) {
      _log('failed error=${e.runtimeType}');
      return (stream: null, decipherFailed: false);
    }
  }

  Future<Map<String, dynamic>?> _postPlayer(
    String videoId, {
    required YtmAuthCredentials creds,
    required int sts,
    String? visitorData,
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
      data: <String, dynamic>{
        'context': {
          'client': {
            'clientName': 'WEB_REMIX',
            'clientVersion': webRemixClientVersion,
            'hl': 'ja',
            'gl': 'JP',
            'visitorData': ?visitorData,
          },
        },
        'videoId': videoId,
        'playbackContext': {
          'contentPlaybackContext': {'signatureTimestamp': sts},
        },
        'contentCheckOk': true,
        'racyCheckOk': true,
      },
      options: Options(
        headers: <String, String>{
          'Content-Type': 'application/json',
          'X-YouTube-Client-Name': '67',
          'X-YouTube-Client-Version': webRemixClientVersion,
          'X-Goog-Visitor-Id': ?visitorData,
          ...SapisidHashGenerator.buildAuthHeaders(
            credentials: creds,
            isWeb: false,
          ),
          'User-Agent': webRemixUserAgent,
          'Origin': 'https://music.youtube.com',
          'Referer': 'https://music.youtube.com/',
        },
      ),
      cancelToken: cancelToken,
    );
    return response.data;
  }

  /// Runs beside the song queue and leaves its failure count alone, so that a
  /// station can neither delay nor pause the high-quality audio of songs.
  @override
  Future<YtmStreamInfo?> resolveLiveHls(
    String videoId, {
    String? visitorData,
    CancelToken? cancelToken,
  }) async {
    final creds = _credentialsProvider?.call();
    if (creds == null ||
        !creds.isValid ||
        creds.isServerManaged ||
        _isAuthDisabled(creds)) {
      return null;
    }
    try {
      final meta = await _ensurePlayerMeta(cancelToken: cancelToken);
      if (meta == null) return null;
      _throwIfCancelled(cancelToken);
      final data = await _postPlayer(
        videoId,
        creds: creds,
        sts: meta.sts,
        visitorData: visitorData,
        cancelToken: cancelToken,
      );
      final playability = data?['playabilityStatus'];
      final status = playability is Map ? playability['status'] : null;
      final details = data?['videoDetails'];
      final live = details is Map && details['isLive'] == true;
      final streaming = data?['streamingData'];
      final master = streaming is Map ? streaming['hlsManifestUrl'] : null;
      _log('live playability=$status live=$live hls=${master is String}');
      if (status == 'ERROR' && !live && master == null) {
        throw const YtmLiveEndedException();
      }
      if (status != 'OK' || !live || master is! String || master.isEmpty) {
        return null;
      }

      // The segments answer 403 unless the `n` in the path is solved. The
      // playlists repeat the one of the master.
      final nChallenge = _hlsN.firstMatch(master)?.group(1);
      var url = master;
      if (nChallenge != null) {
        await _ensureDeciphererPrepared(meta);
        _throwIfCancelled(cancelToken);
        final solved = await _decipherer.decipher(
          playerId: meta.playerId,
          playerJs: meta.playerJs,
          sigChallenge: '',
          nChallenge: nChallenge,
        );
        if (solved == null ||
            !isPlausibleN(n: solved.n, nChallenge: nChallenge)) {
          _log('live n decipher failed');
          return null;
        }
        url = master.replaceFirst(
          '/n/$nChallenge',
          '/n/${Uri.encodeComponent(solved.n)}',
        );
      }
      return YtmStreamInfo(
        videoId: videoId,
        url: url,
        mimeType: 'application/vnd.apple.mpegurl',
        bitrate: 0,
        hlsUrl: url,
        expiresAt: YtmInnerTubeParser.parseStreamExpiry(url),
        isHls: true,
        isLive: true,
        headers: const {'User-Agent': webRemixUserAgent},
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      _log('live request failed status=${e.response?.statusCode}');
      return null;
    } on YtmLiveEndedException {
      rethrow;
    } catch (e) {
      _log('live failed error=${e.runtimeType}');
      return null;
    }
  }

  static final RegExp _hlsN = RegExp('/n/([^/]+)');

  /// プラットフォーム別に Premium フォーマットを選ぶ。
  ///
  /// 優先順位は Android: 774 → 141 → 251 → 140、iOS: 141 → 140
  /// （iOS は Opus/WebM を再生できないため除外）。
  /// ただし Premium 判定は 774/141 の実在で行い、どちらもなければ
  /// null を返して匿名経路へ落とす（251/140 の解読結果は使わない）。
  /// [acceptStandardQuality]（匿名で再生できない曲の最後の手段）では
  /// 251/140 も受け入れる。
  static Map<String, dynamic>? chooseFormat(
    List<Map<String, dynamic>> formats, {
    required bool isIos,
    bool acceptStandardQuality = false,
  }) {
    final priority = isIos ? const [141, 140] : const [774, 141, 251, 140];
    Map<String, dynamic>? chosen;
    for (final itag in priority) {
      for (final fmt in formats) {
        if ((fmt['itag'] as num?)?.toInt() == itag) {
          chosen = fmt;
          break;
        }
      }
      if (chosen != null) break;
    }
    if (acceptStandardQuality) return chosen;
    final chosenItag = (chosen?['itag'] as num?)?.toInt();
    if (chosenItag != 774 && chosenItag != 141) return null;
    return chosen;
  }

  /// 解読済み sig / n を URL へ組み込む。
  ///
  /// 他のクエリパラメータのエンコーディングを壊さないよう、
  /// 文字列置換で n を差し替え、sig を末尾に追加する。
  /// [sig] が null（署名なしの直リンク）の場合は n の差し替えのみ。
  static String buildDecipheredUrl({
    required String baseUrl,
    String sp = 'sig',
    required String? sig,
    required String n,
  }) {
    final replaced = baseUrl.replaceFirstMapped(
      RegExp(r'([?&]n=)[^&]*'),
      (m) => '${m.group(1)}${Uri.encodeQueryComponent(n)}',
    );
    if (sig == null) return replaced;
    final separator = replaced.contains('?') ? '&' : '?';
    return '$replaced$separator${Uri.encodeQueryComponent(sp)}='
        '${Uri.encodeQueryComponent(sig)}';
  }

  static final RegExp _decipheredCharset = RegExp(r'^[A-Za-z0-9\-_.~%=+/]+$');

  /// 解読結果の形式検証。汚染キャッシュ由来の誤 sig / n を弾く。
  static bool isPlausibleDeciphered({
    required String sig,
    required String n,
    required String sigChallenge,
    required String nChallenge,
  }) {
    if (sig.length < 8 || sig.length > 256) return false;
    if (!_decipheredCharset.hasMatch(sig)) return false;
    if (sig == sigChallenge) return false;
    if (nChallenge.isEmpty) return n.isEmpty;
    return isPlausibleN(n: n, nChallenge: nChallenge);
  }

  /// n 解読結果の形式検証（n チャレンジがある場合）。
  static bool isPlausibleN({required String n, required String nChallenge}) {
    if (n.length < 4 || n.length > 128) return false;
    if (!_decipheredCharset.hasMatch(n)) return false;
    if (n == nChallenge) return false;
    return true;
  }

  /// 前処理済みキャッシュの保存形式（ハッシュ行＋本体）。
  static String encodePreprocessedCache(String preprocessed) {
    final digest = sha256.convert(utf8.encode(preprocessed)).toString();
    return 'sha256:$digest\n$preprocessed';
  }

  /// ハッシュが一致する場合のみ本体を返す。旧形式・汚染は null。
  static String? decodePreprocessedCache(String raw) {
    final newline = raw.indexOf('\n');
    if (newline < 0) return null;
    final header = raw.substring(0, newline).trim();
    if (!header.startsWith('sha256:')) return null;
    final body = raw.substring(newline + 1);
    final digest = sha256.convert(utf8.encode(body)).toString();
    return digest == header.substring('sha256:'.length) ? body : null;
  }

  static String get _solverLibCacheName => 'ejs-$ejsVersion-lib.js';
  static String get _solverCoreCacheName => 'ejs-$ejsVersion-core.js';
  static const String _playerJsCacheName = 'player.js';
  static const String _playerMetaCacheName = 'player-meta.json';

  Future<({String lib, String core})> _loadSolverScripts() async {
    final cached = _solverScripts;
    if (cached != null) return cached;
    final results = await Future.wait([
      _loadVerifiedScript(
        cacheName: _solverLibCacheName,
        url: ejsLibUrl,
        expectedSha256: ejsLibSha256,
      ),
      _loadVerifiedScript(
        cacheName: _solverCoreCacheName,
        url: ejsCoreUrl,
        expectedSha256: ejsCoreSha256,
      ),
    ]);
    final scripts = (lib: results[0], core: results[1]);
    _solverScripts = scripts;
    return scripts;
  }

  /// 永続キャッシュから読み、ハッシュが合わなければ破棄して再取得する。
  Future<String> _loadVerifiedScript({
    required String cacheName,
    required String url,
    required String expectedSha256,
  }) async {
    final cached = await _scriptCache.read(cacheName);
    if (cached != null &&
        sha256.convert(utf8.encode(cached)).toString() == expectedSha256) {
      _log('solver from cache $cacheName');
      return cached;
    }
    _log('solver download $cacheName cached=${cached != null}');
    if (cached != null) {
      await _scriptCache.delete(cacheName);
    }
    final downloaded = await _downloadVerified(url, expectedSha256);
    await _scriptCache.write(cacheName, downloaded);
    return downloaded;
  }

  Future<String> _downloadVerified(String url, String expectedSha256) async {
    final response = await _dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = response.data;
    if (bytes == null || bytes.isEmpty) {
      throw StateError('empty solver script');
    }
    final digest = sha256.convert(bytes).toString();
    if (digest != expectedSha256) {
      throw StateError('solver script hash mismatch');
    }
    return utf8.decode(bytes);
  }

  Future<({String playerId, String playerJs, int sts, DateTime fetchedAt})?>
  _ensurePlayerMeta({CancelToken? cancelToken}) async {
    final cached = _playerMeta;
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < playerCacheTtl) {
      return cached;
    }
    final fromDisk = await _loadPlayerMetaFromCache();
    if (fromDisk != null) {
      _playerMeta = fromDisk;
      return fromDisk;
    }
    final apiResponse = await _dio.get<String>(
      'https://www.youtube.com/iframe_api',
      options: Options(
        headers: const {'User-Agent': webRemixUserAgent},
        responseType: ResponseType.plain,
      ),
      cancelToken: cancelToken,
    );
    final apiBody = apiResponse.data ?? '';
    final idMatch = RegExp(r'\\?/s\\?/player\\?/([A-Za-z0-9_-]+)\\?/')
        .firstMatch(apiBody);
    if (idMatch == null) {
      _log('player id not found apiLen=${apiBody.length}');
      return null;
    }
    final playerId = idMatch.group(1)!;

    final baseResponse = await _dio.get<String>(
      'https://www.youtube.com/s/player/$playerId/player_ias.vflset/en_US/base.js',
      options: Options(
        headers: const {'User-Agent': webRemixUserAgent},
        responseType: ResponseType.plain,
      ),
      cancelToken: cancelToken,
    );
    final playerJs = baseResponse.data ?? '';
    if (playerJs.isEmpty) return null;
    final stsMatch = RegExp(r'signatureTimestamp[:=](\d+)')
        .firstMatch(playerJs);
    if (stsMatch == null) {
      _log('sts not found jsLen=${playerJs.length}');
      return null;
    }
    final sts = int.parse(stsMatch.group(1)!);

    final meta = (
      playerId: playerId,
      playerJs: playerJs,
      sts: sts,
      fetchedAt: DateTime.now(),
    );
    _playerMeta = meta;
    await _scriptCache.write(_playerJsCacheName, playerJs);
    await _scriptCache.write(
      _playerMetaCacheName,
      jsonEncode({
        'playerId': playerId,
        'sts': sts,
        'fetchedAtMs': meta.fetchedAt.millisecondsSinceEpoch,
        // player.js と meta の非原子な組み合わせ検出用。
        'jsSha256': sha256.convert(utf8.encode(playerJs)).toString(),
        'jsLength': playerJs.length,
      }),
    );
    _log('player meta playerId=$playerId sts=$sts jsLen=${playerJs.length}');
    return meta;
  }

  /// 永続キャッシュのプレイヤーを読む。期限切れ・破損時は破棄して null。
  Future<({String playerId, String playerJs, int sts, DateTime fetchedAt})?>
  _loadPlayerMetaFromCache() async {
    try {
      final metaRaw = await _scriptCache.read(_playerMetaCacheName);
      final playerJs = await _scriptCache.read(_playerJsCacheName);
      if (metaRaw == null || playerJs == null) return null;
      final decoded = jsonDecode(metaRaw);
      if (decoded is! Map) throw const FormatException('meta not object');
      final playerId = decoded['playerId'];
      final sts = decoded['sts'];
      final fetchedAtMs = decoded['fetchedAtMs'];
      if (playerId is! String || sts is! int || fetchedAtMs is! int) {
        throw const FormatException('meta fields invalid');
      }
      final jsSha256 = decoded['jsSha256'];
      final jsLength = decoded['jsLength'];
      if (jsSha256 is! String ||
          jsLength is! int ||
          jsLength != playerJs.length ||
          sha256.convert(utf8.encode(playerJs)).toString() != jsSha256) {
        throw const FormatException('player js hash mismatch');
      }
      final fetchedAt = DateTime.fromMillisecondsSinceEpoch(fetchedAtMs);
      if (DateTime.now().difference(fetchedAt) >= playerCacheTtl) {
        await _invalidatePlayerCache();
        return null;
      }
      _log(
        'player meta from cache playerId=$playerId sts=$sts '
        'jsLen=${playerJs.length}',
      );
      return (
        playerId: playerId,
        playerJs: playerJs,
        sts: sts,
        fetchedAt: fetchedAt,
      );
    } catch (_) {
      await _invalidatePlayerCache();
      return null;
    }
  }

  static String _preprocessedCacheName(String playerId) =>
      'preprocessed-$playerId.js';

  /// 解読器へプレイヤーをロードする。前処理済みキャッシュがあれば
  /// プレイヤー本体（約3MB）の転送と前処理を省略する。
  Future<void> _ensureDeciphererPrepared(
    ({String playerId, String playerJs, int sts, DateTime fetchedAt}) meta,
  ) async {
    if (_preparedPlayerId == meta.playerId) return;
    final cachedRaw = await _scriptCache.read(
      _preprocessedCacheName(meta.playerId),
    );
    final cached = cachedRaw == null
        ? null
        : decodePreprocessedCache(cachedRaw);
    if (cachedRaw != null && cached == null) {
      // ハッシュ不一致・旧形式は汚染の可能性があるため破棄して再生成。
      _log('preprocessed cache hash mismatch; discarding');
      await _scriptCache.delete(_preprocessedCacheName(meta.playerId));
    }
    if (cached != null) {
      final ok = await _decipherer.preparePreprocessed(
        playerId: meta.playerId,
        preprocessed: cached,
      );
      if (ok) {
        _preparedPlayerId = meta.playerId;
        _log('decipherer prepared from preprocessed cache');
        return;
      }
      await _scriptCache.delete(_preprocessedCacheName(meta.playerId));
    }
    final preprocessed = await _decipherer.prepare(
      playerId: meta.playerId,
      playerJs: meta.playerJs,
    );
    if (preprocessed != null) {
      _preparedPlayerId = meta.playerId;
      await _scriptCache.write(
        _preprocessedCacheName(meta.playerId),
        encodePreprocessedCache(preprocessed),
      );
    }
  }

  /// 旧プレイヤーの前処理済み・旧バージョンのソルバーキャッシュを掃除する。
  Future<void> _cleanupStaleCaches(String currentPlayerId) async {
    try {
      final keep = {
        _solverLibCacheName,
        _solverCoreCacheName,
        _preprocessedCacheName(currentPlayerId),
      };
      for (final name in await _scriptCache.listNames()) {
        final stale =
            (name.startsWith('preprocessed-') || name.startsWith('ejs-')) &&
            !keep.contains(name);
        if (stale) {
          await _scriptCache.delete(name);
        }
      }
    } catch (_) {}
  }

  Future<void> _invalidatePlayerCache() async {
    final playerId = _playerMeta?.playerId ?? _preparedPlayerId;
    _playerMeta = null;
    _preparedPlayerId = null;
    _decipherer.reset();
    await _scriptCache.delete(_playerJsCacheName);
    await _scriptCache.delete(_playerMetaCacheName);
    if (playerId != null) {
      await _scriptCache.delete(_preprocessedCacheName(playerId));
    }
  }

  void _log(String message) {
    // 識別情報・秘密情報を含まない診断行のみ（経路・状態・件数・時間）。
    DeviceLog.write('premium-audio', message);
    if (kDebugMode || const bool.fromEnvironment('PREMIUM_AUDIO_LOG')) {
      // ignore: avoid_print
      print('[premium-audio] $message');
    }
  }
}
