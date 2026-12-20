import 'package:dio/dio.dart';

import '../../../../core/app_message.dart';

import 'unison_identity_manager.dart';

/// Unison 問題報告の理由コード（`better-lyrics/unison` の `VALID_REPORT_REASONS` 準拠）。
enum UnisonReportReason {
  wrongSong(apiValue: 'wrong_song'),
  badSync(apiValue: 'bad_sync'),
  offensive(apiValue: 'offensive'),
  spam(apiValue: 'spam'),
  other(apiValue: 'other');

  const UnisonReportReason({required this.apiValue});

  final String apiValue;
}

/// Unison 歌詞リクエスト API の結果ステータス。
enum UnisonRequestStatus { created, alreadyRequested, alreadyAvailable }

/// Unison 投票 API の実行結果。
class UnisonVoteResponse {
  const UnisonVoteResponse({
    required this.success,
    required this.message,
    this.counted = true,
    this.errorCode,
    this.statusCode,
  });

  final bool success;
  final AppMessage message;
  final bool counted;
  final String? errorCode;
  final int? statusCode;
}

/// Unison 歌詞リクエスト API の実行結果。
class UnisonLyricsRequestResponse {
  const UnisonLyricsRequestResponse({
    required this.success,
    required this.message,
    this.status,
    this.requestCount,
    this.errorCode,
    this.statusCode,
  });

  final bool success;
  final AppMessage message;
  final UnisonRequestStatus? status;
  final int? requestCount;
  final String? errorCode;
  final int? statusCode;
}

/// Unison 問題報告 API の実行結果。
class UnisonReportResponse {
  const UnisonReportResponse({
    required this.success,
    required this.message,
    this.errorCode,
    this.statusCode,
  });

  final bool success;
  final AppMessage message;
  final String? errorCode;
  final int? statusCode;
}

/// サーバーから取得した Unison 歌詞の最新投票スナップショット。
class UnisonVoteSnapshot {
  const UnisonVoteSnapshot({
    required this.lyricsId,
    required this.score,
    required this.voteCount,
    required this.userVote,
  });

  final int lyricsId;
  final int score;
  final int voteCount;
  final int? userVote;
}

/// BetterLyrics / Unison コミュニティ API（投票・リクエスト・報告）クライアント。
class UnisonCommunityService {
  UnisonCommunityService({
    required this.dio,
    required this.identityManager,
    this.baseUrl = 'https://unison.betterlyrics.org',
  });

  final Dio dio;
  final UnisonIdentityManager identityManager;
  final String baseUrl;

  /// 指定された Unison 歌詞 ID の最新スコアと自分の投票状態を取得する。
  Future<UnisonVoteSnapshot?> fetchVoteSnapshot(int lyricsId) async {
    try {
      final keyId = await identityManager.getStoredKeyId();
      final response = await dio.get<dynamic>(
        '$baseUrl/lyrics/$lyricsId',
        options: Options(
          sendTimeout: const Duration(seconds: 7),
          receiveTimeout: const Duration(seconds: 7),
          responseType: ResponseType.json,
          headers: {if (keyId != null && keyId.isNotEmpty) 'X-Key-ID': keyId},
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      final body = response.data;
      if (body is! Map) return null;
      if (body['success'] != true) return null;
      final data = body['data'];
      if (data is! Map) return null;
      final rawUserVote = (data['userVote'] as num?)?.toInt();
      final normalizedUserVote = (rawUserVote == 1 || rawUserVote == -1)
          ? rawUserVote
          : null;
      return UnisonVoteSnapshot(
        lyricsId: (data['id'] as num?)?.toInt() ?? lyricsId,
        score: (data['score'] as num?)?.toInt() ?? 0,
        voteCount: (data['voteCount'] as num?)?.toInt() ?? 0,
        userVote: normalizedUserVote,
      );
    } catch (_) {
      return null;
    }
  }

  /// Unison 歌詞へ投票する（`vote`: `1` = 高評価, `-1` = 低評価）。
  Future<UnisonVoteResponse> castVote({
    required int lyricsId,
    required int vote,
  }) async {
    if (vote != 1 && vote != -1) {
      return const UnisonVoteResponse(
        success: false,
        message: AppMessage(AppMessageKind.unisonInvalidVote),
        errorCode: 'INVALID_VOTE',
      );
    }
    final res = await _signedRequest(
      path: '/lyrics/$lyricsId/vote',
      method: 'POST',
      data: {'vote': vote},
    );
    if (res.success) {
      final data = res.data;
      final counted = data is Map ? (data['counted'] != false) : true;
      final message = !counted
          ? const AppMessage(AppMessageKind.unisonVoteAcceptedDelayed)
          : AppMessage(
              vote == 1
                  ? AppMessageKind.unisonVoteUpSent
                  : AppMessageKind.unisonVoteDownSent,
            );
      return UnisonVoteResponse(
        success: true,
        message: message,
        counted: counted,
        statusCode: res.statusCode,
      );
    }
    return UnisonVoteResponse(
      success: false,
      message: _localizeError(
        res,
        fallback: const AppMessage(AppMessageKind.unisonVoteSendFailed),
      ),
      errorCode: res.errorCode,
      statusCode: res.statusCode,
    );
  }

  /// Unison 歌詞への自分の投票を取り消す。
  Future<UnisonVoteResponse> removeVote({required int lyricsId}) async {
    final res = await _signedRequest(
      path: '/lyrics/$lyricsId/vote',
      method: 'DELETE',
      data: const {},
    );
    if (res.success) {
      return UnisonVoteResponse(
        success: true,
        message: const AppMessage(AppMessageKind.unisonVoteRemoved),
        statusCode: res.statusCode,
      );
    }
    return UnisonVoteResponse(
      success: false,
      message: _localizeError(
        res,
        fallback: const AppMessage(AppMessageKind.unisonVoteRemoveFailed),
      ),
      errorCode: res.errorCode,
      statusCode: res.statusCode,
    );
  }

  /// Unison へ楽曲の同期歌詞をリクエストする。
  Future<UnisonLyricsRequestResponse> requestLyrics({
    required String videoId,
    required String song,
    required String artist,
    String? thumbnailUrl,
  }) async {
    final cleanVideoId = videoId.trim();
    final cleanSong = song.trim();
    final cleanArtist = artist.trim();
    if (cleanVideoId.isEmpty || cleanSong.isEmpty || cleanArtist.isEmpty) {
      return const UnisonLyricsRequestResponse(
        success: false,
        message: AppMessage(AppMessageKind.unisonRequestMissingTrackInfo),
        errorCode: 'INVALID_PAYLOAD',
      );
    }

    final payload = <String, dynamic>{
      'videoId': cleanVideoId,
      'song': cleanSong,
      'artist': cleanArtist,
      if (thumbnailUrl != null && thumbnailUrl.trim().isNotEmpty)
        'thumbnailUrl': thumbnailUrl.trim(),
    };

    final res = await _signedRequest(
      path: '/requests',
      method: 'POST',
      data: payload,
    );

    if (res.success) {
      final data = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : const <String, dynamic>{};
      final rawStatus = data['status'] is String
          ? data['status'] as String
          : null;
      final rawCount = data['requestCount'];
      final count = rawCount is num ? rawCount.toInt() : null;
      switch (rawStatus) {
        case 'already_available':
          return UnisonLyricsRequestResponse(
            success: true,
            status: UnisonRequestStatus.alreadyAvailable,
            message: const AppMessage(
              AppMessageKind.unisonRequestAlreadyAvailable,
            ),
            statusCode: res.statusCode,
          );
        case 'already_requested':
          return UnisonLyricsRequestResponse(
            success: true,
            status: UnisonRequestStatus.alreadyRequested,
            requestCount: count,
            message: AppMessage(
              AppMessageKind.unisonRequestAlreadyRequested,
              count: count,
            ),
            statusCode: res.statusCode,
          );
        default:
          return UnisonLyricsRequestResponse(
            success: true,
            status: UnisonRequestStatus.created,
            requestCount: count,
            message: AppMessage(AppMessageKind.unisonRequestSent, count: count),
            statusCode: res.statusCode,
          );
      }
    }

    return UnisonLyricsRequestResponse(
      success: false,
      message: _localizeError(
        res,
        fallback: const AppMessage(AppMessageKind.unisonRequestSendFailed),
      ),
      errorCode: res.errorCode,
      statusCode: res.statusCode,
    );
  }

  /// Unison 歌詞の問題を報告する。
  Future<UnisonReportResponse> reportLyrics({
    required int lyricsId,
    required UnisonReportReason reason,
    String? details,
  }) async {
    final trimmedDetails = details?.trim() ?? '';
    final payload = <String, dynamic>{
      'reason': reason.apiValue,
      if (trimmedDetails.isNotEmpty) 'details': trimmedDetails,
    };
    final res = await _signedRequest(
      path: '/lyrics/$lyricsId/report',
      method: 'POST',
      data: payload,
    );
    if (res.success) {
      return UnisonReportResponse(
        success: true,
        message: const AppMessage(AppMessageKind.unisonReportSent),
        statusCode: res.statusCode,
      );
    }
    return UnisonReportResponse(
      success: false,
      message: _localizeError(
        res,
        fallback: const AppMessage(AppMessageKind.unisonReportSendFailed),
      ),
      errorCode: res.errorCode,
      statusCode: res.statusCode,
    );
  }

  Future<_RawSignedResult> _signedRequest({
    required String path,
    required String method,
    required Map<String, dynamic> data,
  }) async {
    try {
      var needsRegistration = !(await identityManager.isKeyRegistered());
      var envelope = await identityManager.signPayload(data);
      final signedKeyId = envelope.payload['keyId'] as String?;
      var response = await _sendHttp(
        path: path,
        method: method,
        body: envelope.toRequestBody(includePublicKey: needsRegistration),
      );

      // サーバー側に鍵が未登録だった場合は公開鍵付きで 1 回だけ自動再送
      if (response.statusCode == 400 && !needsRegistration) {
        final code = _extractErrorCode(response.data);
        if (code == 'PUBLIC_KEY_REQUIRED') {
          await identityManager.clearKeyRegistered(expectedKeyId: signedKeyId);
          needsRegistration = true;
          envelope = await identityManager.signPayload(data);
          response = await _sendHttp(
            path: path,
            method: method,
            body: envelope.toRequestBody(includePublicKey: true),
          );
        }
      }

      final statusCode = response.statusCode ?? 0;
      final body = response.data;
      if (statusCode >= 200 && statusCode < 300) {
        if (needsRegistration) {
          final finalKeyId = envelope.payload['keyId'] as String?;
          await identityManager.markKeyRegistered(expectedKeyId: finalKeyId);
        }
        final map = body is Map ? Map<String, dynamic>.from(body) : null;
        if (map != null && map['success'] == false) {
          return _RawSignedResult(
            success: false,
            statusCode: statusCode,
            errorCode: _extractErrorCode(map),
            errorMessage: _serverMessage(_extractErrorMessage(map)),
          );
        }
        return _RawSignedResult(
          success: true,
          statusCode: statusCode,
          data: map?['data'],
        );
      }

      return _RawSignedResult(
        success: false,
        statusCode: statusCode,
        errorCode: _extractErrorCode(body),
        errorMessage: _serverMessage(_extractErrorMessage(body)),
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final body = e.response?.data;
      return _RawSignedResult(
        success: false,
        statusCode: statusCode,
        errorCode: _extractErrorCode(body),
        errorMessage:
            _serverMessage(_extractErrorMessage(body)) ??
            const AppMessage(AppMessageKind.networkError),
      );
    } catch (_) {
      return const _RawSignedResult(
        success: false,
        errorMessage: AppMessage(AppMessageKind.communicationError),
      );
    }
  }

  Future<Response<dynamic>> _sendHttp({
    required String path,
    required String method,
    required Map<String, dynamic> body,
  }) {
    return dio.request<dynamic>(
      '$baseUrl$path',
      data: body,
      options: Options(
        method: method,
        contentType: Headers.jsonContentType,
        responseType: ResponseType.json,
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        validateStatus: (status) => status != null && status < 600,
      ),
    );
  }

  String? _extractErrorCode(dynamic body) {
    if (body is Map) {
      final code = body['code'];
      if (code is String && code.isNotEmpty) return code;
    }
    return null;
  }

  String? _extractErrorMessage(dynamic body) {
    if (body is Map) {
      final err = body['error'];
      if (err is String && err.trim().isNotEmpty) return err.trim();
      final data = body['data'];
      if (data is Map) {
        final msg = data['message'];
        if (msg is String && msg.trim().isNotEmpty) return msg.trim();
      }
    }
    return null;
  }

  AppMessage? _serverMessage(String? message) {
    if (message == null || message.isEmpty) return null;
    return AppMessage.server(message);
  }

  AppMessage _localizeError(
    _RawSignedResult res, {
    required AppMessage fallback,
  }) {
    if (res.statusCode == 429 || res.errorCode == 'RATE_LIMITED') {
      return const AppMessage(AppMessageKind.rateLimited);
    }
    if (res.statusCode == 401 && res.errorCode == 'TIMESTAMP_EXPIRED') {
      return const AppMessage(AppMessageKind.clockSkewAuth);
    }
    if (res.statusCode == 409) {
      return const AppMessage(AppMessageKind.alreadyDoneOrUnavailable);
    }
    return res.errorMessage ?? fallback;
  }
}

class _RawSignedResult {
  const _RawSignedResult({
    required this.success,
    this.statusCode,
    this.data,
    this.errorCode,
    this.errorMessage,
  });

  final bool success;
  final int? statusCode;
  final dynamic data;
  final String? errorCode;
  final AppMessage? errorMessage;
}
