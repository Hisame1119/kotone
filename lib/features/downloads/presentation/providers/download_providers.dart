import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/download_models.dart';
import '../controllers/download_controller.dart';

export '../../data/offline_media_store_provider.dart'
    show offlineMediaStoreProvider;

const Set<int> _kRangeRefusalStatuses = {400, 403, 405, 416, 501};
const int _kMaxRangeChunks = 1024;
final RegExp _kContentRangePattern = RegExp(
  r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
  caseSensitive: false,
);

/// Builds a [DownloadBytesFetcher] backed by [dio].
///
/// Requests without a `Range` header (such as artwork and collection images)
/// use a plain single GET. Requests with a `Range` header stream responses,
/// verify full-length completeness for both `200` and `206` (continuing
/// partial `206` responses until EOF), and fall back once to a plain GET
/// without `Range` when the initial request is refused or carries an unusable
/// `Content-Range`.
DownloadBytesFetcher createDownloadBytesFetcher(Dio dio) {
  return (
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    final hasRangeHeader = headers.keys.any(
      (key) => key.toLowerCase() == 'range',
    );
    if (!hasRangeHeader) {
      final resp = await dio.get<List<int>>(
        url,
        options: Options(
          headers: headers.isEmpty ? null : headers,
          responseType: ResponseType.bytes,
        ),
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
      );
      final data = resp.data;
      final bytes = data is Uint8List
          ? data
          : Uint8List.fromList(data ?? const <int>[]);
      final contentType = resp.headers.value(Headers.contentTypeHeader);
      return (bytes: bytes, contentType: contentType);
    }

    return _fetchWithRange(
      dio,
      url,
      headers: headers,
      cancelToken: cancelToken,
      onReceiveProgress: onReceiveProgress,
    );
  };
}

Future<({Uint8List bytes, String? contentType})> _fetchWithRange(
  Dio dio,
  String url, {
  required Map<String, String> headers,
  CancelToken? cancelToken,
  void Function(int received, int total)? onReceiveProgress,
}) async {
  final baseHeaders = <String, String>{};
  var hasAcceptEncoding = false;
  for (final entry in headers.entries) {
    final lower = entry.key.toLowerCase();
    if (lower == 'range') continue;
    if (lower == 'accept-encoding') hasAcceptEncoding = true;
    baseHeaders[entry.key] = entry.value;
  }
  if (!hasAcceptEncoding) {
    baseHeaders['Accept-Encoding'] = 'identity';
  }

  var reportedReceived = 0;

  void emitProgress(int delta, int? currentTotal) {
    if (delta <= 0) return;
    reportedReceived += delta;
    if (onReceiveProgress == null) return;
    final total = (currentTotal != null && currentTotal > 0)
        ? math.max(currentTotal, reportedReceived)
        : -1;
    onReceiveProgress(reportedReceived, total);
  }

  Future<({Uint8List bytes, String? contentType})>
  fetchPlainWithoutRange() async {
    _throwIfCancelled(cancelToken, url);
    final child = _childCancelToken(cancelToken);
    Response<ResponseBody>? resp;
    var streamConsumed = false;
    try {
      resp = await dio.get<ResponseBody>(
        url,
        options: Options(
          headers: baseHeaders,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
        cancelToken: child,
      );
      _throwIfCancelled(cancelToken, url, requestOptions: resp.requestOptions);
      final status = resp.statusCode ?? 0;
      if (status != 200) {
        throw DioException.badResponse(
          statusCode: status,
          requestOptions: resp.requestOptions,
          response: resp,
        );
      }
      final contentLength = _parseContentLength(resp);
      final plainBuffer = BytesBuilder(copy: false);
      streamConsumed = true;
      final readBytes = await _readResponseStream(
        response: resp,
        childToken: child,
        parentToken: cancelToken,
        buffer: plainBuffer,
        maxBytes: contentLength,
        onBytes: (n) => emitProgress(n, contentLength),
      );
      if (contentLength != null && readBytes != contentLength) {
        throw DioException(
          requestOptions: resp.requestOptions,
          type: DioExceptionType.connectionError,
          message:
              'Incomplete download: got $readBytes of $contentLength bytes',
        );
      }
      return (
        bytes: plainBuffer.takeBytes(),
        contentType: resp.headers.value(Headers.contentTypeHeader),
      );
    } on DioException catch (e) {
      if (cancelToken?.isCancelled ?? false) {
        throw cancelToken!.cancelError ??
            DioException.requestCancelled(
              requestOptions: e.requestOptions,
              reason: 'cancelled',
            );
      }
      rethrow;
    } finally {
      if (!streamConsumed) {
        _discardStream(resp);
      }
      if (!child.isCancelled) {
        child.cancel('request done');
      }
    }
  }

  final buffer = BytesBuilder(copy: false);
  var offset = 0;
  int? expectedTotal;
  String? contentType;
  var chunks = 0;

  while (true) {
    _throwIfCancelled(cancelToken, url);
    final child = _childCancelToken(cancelToken);
    Response<ResponseBody>? resp;
    var streamConsumed = false;
    var fallbackToPlain = false;
    try {
      resp = await dio.get<ResponseBody>(
        url,
        options: Options(
          headers: <String, String>{...baseHeaders, 'Range': 'bytes=$offset-'},
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
        cancelToken: child,
      );
      _throwIfCancelled(cancelToken, url, requestOptions: resp.requestOptions);
      final status = resp.statusCode ?? 0;

      if (status == 200) {
        if (offset > 0) {
          buffer.clear();
          offset = 0;
        }
        final contentLength = _parseContentLength(resp);
        streamConsumed = true;
        final readBytes = await _readResponseStream(
          response: resp,
          childToken: child,
          parentToken: cancelToken,
          buffer: buffer,
          maxBytes: contentLength,
          onBytes: (n) => emitProgress(n, contentLength),
        );
        if (contentLength != null && readBytes != contentLength) {
          throw DioException(
            requestOptions: resp.requestOptions,
            type: DioExceptionType.connectionError,
            message:
                'Incomplete download: got $readBytes of $contentLength bytes',
          );
        }
        return (
          bytes: buffer.takeBytes(),
          contentType: resp.headers.value(Headers.contentTypeHeader),
        );
      }

      if (status == 206) {
        final parsed = _parseContentRange(resp.headers.value('content-range'));
        final total = parsed?.total;
        final validHeader =
            parsed != null &&
            total != null &&
            parsed.start == offset &&
            (expectedTotal == null || total == expectedTotal);
        if (!validHeader) {
          if (offset == 0) {
            fallbackToPlain = true;
          } else {
            throw DioException.badResponse(
              statusCode: status,
              requestOptions: resp.requestOptions,
              response: resp,
            );
          }
        } else {
          final expectedChunkLen = parsed.end - parsed.start + 1;
          final declaredCl = _parseContentLength(resp);
          if (declaredCl != null && declaredCl != expectedChunkLen) {
            throw DioException.badResponse(
              statusCode: status,
              requestOptions: resp.requestOptions,
              response: resp,
            );
          }
          expectedTotal ??= total;
          contentType ??= resp.headers.value(Headers.contentTypeHeader);
          streamConsumed = true;
          final readBytes = await _readResponseStream(
            response: resp,
            childToken: child,
            parentToken: cancelToken,
            buffer: buffer,
            maxBytes: expectedChunkLen,
            onBytes: (n) => emitProgress(n, expectedTotal),
          );
          if (readBytes != expectedChunkLen) {
            throw DioException(
              requestOptions: resp.requestOptions,
              type: DioExceptionType.connectionError,
              message:
                  'Incomplete partial download: got $readBytes of $expectedChunkLen bytes',
            );
          }
          offset += readBytes;
          chunks++;
          if (offset == expectedTotal) {
            return (bytes: buffer.takeBytes(), contentType: contentType);
          }
          if (chunks >= _kMaxRangeChunks) {
            throw DioException.badResponse(
              statusCode: status,
              requestOptions: resp.requestOptions,
              response: resp,
            );
          }
        }
      } else if (offset == 0 && _kRangeRefusalStatuses.contains(status)) {
        fallbackToPlain = true;
      } else {
        throw DioException.badResponse(
          statusCode: status,
          requestOptions: resp.requestOptions,
          response: resp,
        );
      }
    } on DioException catch (e) {
      if (cancelToken?.isCancelled ?? false) {
        throw cancelToken!.cancelError ??
            DioException.requestCancelled(
              requestOptions: e.requestOptions,
              reason: 'cancelled',
            );
      }
      rethrow;
    } finally {
      if (!streamConsumed) {
        _discardStream(resp);
      }
      if (!child.isCancelled) {
        child.cancel('request done');
      }
    }

    if (fallbackToPlain) {
      return fetchPlainWithoutRange();
    }
  }
}

void _throwIfCancelled(
  CancelToken? cancelToken,
  String url, {
  RequestOptions? requestOptions,
}) {
  if (cancelToken == null || !cancelToken.isCancelled) return;
  throw cancelToken.cancelError ??
      DioException.requestCancelled(
        requestOptions: requestOptions ?? RequestOptions(path: url),
        reason: 'cancelled',
      );
}

CancelToken _childCancelToken(CancelToken? parent) {
  final child = CancelToken();
  if (parent == null) return child;
  if (parent.isCancelled) {
    child.cancel(parent.cancelError?.error ?? 'cancelled');
    return child;
  }
  unawaited(
    parent.whenCancel.then((err) {
      if (!child.isCancelled) {
        child.cancel(err.error);
      }
    }),
  );
  return child;
}

void _discardStream(Response<ResponseBody>? resp) {
  final body = resp?.data;
  if (body == null) return;
  try {
    body.stream.listen((_) {}, onError: (Object _) {});
  } catch (_) {}
}

int? _parseContentLength(Response<ResponseBody> resp) {
  final encoding = resp.headers.value('content-encoding')?.trim().toLowerCase();
  if (encoding != null && encoding.isNotEmpty && encoding != 'identity') {
    return null;
  }
  final raw = resp.headers.value(Headers.contentLengthHeader)?.trim();
  if (raw == null || raw.isEmpty) return null;
  final parsed = int.tryParse(raw);
  if (parsed == null || parsed < 0) return null;
  return parsed;
}

({int start, int end, int? total})? _parseContentRange(String? header) {
  if (header == null) return null;
  final match = _kContentRangePattern.firstMatch(header.trim());
  if (match == null) return null;
  final start = int.tryParse(match.group(1)!);
  final end = int.tryParse(match.group(2)!);
  if (start == null || end == null || end < start) return null;
  final totalRaw = match.group(3)!;
  if (totalRaw == '*') {
    return (start: start, end: end, total: null);
  }
  final total = int.tryParse(totalRaw);
  if (total == null || total <= 0 || end >= total) return null;
  return (start: start, end: end, total: total);
}

Future<int> _readResponseStream({
  required Response<ResponseBody> response,
  required CancelToken childToken,
  required CancelToken? parentToken,
  required BytesBuilder buffer,
  required int? maxBytes,
  required void Function(int chunkLength) onBytes,
}) {
  final body = response.data;
  if (body == null) return Future<int>.value(0);
  if (parentToken != null && parentToken.isCancelled) {
    return Future<int>.error(
      parentToken.cancelError ??
          DioException.requestCancelled(
            requestOptions: response.requestOptions,
            reason: 'cancelled',
          ),
    );
  }

  final completer = Completer<int>();
  StreamSubscription<Uint8List>? subscription;
  var received = 0;
  var finished = false;

  void finishWithError(Object error, [StackTrace? stackTrace]) {
    if (finished) return;
    finished = true;
    final sub = subscription;
    subscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (!childToken.isCancelled) {
      childToken.cancel('stream aborted');
    }
    if (!completer.isCompleted) {
      completer.completeError(error, stackTrace);
    }
  }

  if (parentToken != null) {
    unawaited(
      parentToken.whenCancel.then((err) {
        finishWithError(err);
      }),
    );
  }

  subscription = body.stream.listen(
    (chunk) {
      if (finished || chunk.isEmpty) return;
      received += chunk.length;
      if (maxBytes != null && received > maxBytes) {
        finishWithError(
          DioException.badResponse(
            statusCode: response.statusCode ?? 206,
            requestOptions: response.requestOptions,
            response: response,
          ),
        );
        return;
      }
      buffer.add(chunk);
      onBytes(chunk.length);
    },
    onError: (Object error, StackTrace stackTrace) {
      if (finished) return;
      if (parentToken?.isCancelled ?? false) {
        finishWithError(
          parentToken!.cancelError ??
              DioException.requestCancelled(
                requestOptions: response.requestOptions,
                reason: 'cancelled',
              ),
          stackTrace,
        );
        return;
      }
      if (error is DioException) {
        finishWithError(error, stackTrace);
        return;
      }
      finishWithError(
        DioException(
          requestOptions: response.requestOptions,
          type: DioExceptionType.connectionError,
          error: error,
          stackTrace: stackTrace,
          message: 'Download stream interrupted: $error',
        ),
        stackTrace,
      );
    },
    onDone: () {
      if (finished) return;
      finished = true;
      subscription = null;
      if (!completer.isCompleted) {
        completer.complete(received);
      }
    },
    cancelOnError: true,
  );

  return completer.future;
}

final downloadBytesFetcherProvider = Provider<DownloadBytesFetcher>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 5),
      followRedirects: true,
    ),
  );
  ref.onDispose(dio.close);
  return createDownloadBytesFetcher(dio);
});

final downloadControllerProvider =
    NotifierProvider<DownloadController, DownloadsState>(
      DownloadController.new,
    );
