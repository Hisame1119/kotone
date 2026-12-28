import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Why a stream could not be wrapped in a playlist. Only these names are ever
/// logged: the URL is signed and must not leak.
enum FragmentedPlaylistFailure {
  network,
  timeout,
  cancelled,

  /// Not a `206`, or no usable total length in `Content-Range`.
  response,

  /// Not a fragmented MP4 with a flat index within the first bytes.
  structure,

  /// The index does not cover the file exactly.
  range,

  /// The playlist would be too large.
  size,
}

class FragmentedPlaylistException implements Exception {
  const FragmentedPlaylistException(this.reason);

  final FragmentedPlaylistFailure reason;

  @override
  String toString() => 'FragmentedPlaylistException(${reason.name})';
}

/// One media segment of a fragmented MP4 file.
class FragmentedAudioSegment {
  const FragmentedAudioSegment({
    required this.offset,
    required this.length,
    required this.seconds,
  });

  final int offset;
  final int length;
  final double seconds;
}

/// The layout of a fragmented MP4 file, read from its first bytes.
class FragmentedAudioIndex {
  const FragmentedAudioIndex({
    required this.initLength,
    required this.segments,
  });

  /// Bytes from the start of the file to the end of `moov`.
  final int initLength;
  final List<FragmentedAudioSegment> segments;

  static const _structure = FragmentedPlaylistException(
    FragmentedPlaylistFailure.structure,
  );

  /// Parses `ftyp`, `moov` and `sidx` from [head], the first bytes of a file
  /// of [totalLength] bytes. Throws [FragmentedPlaylistException] for anything
  /// but a flat index that covers the file exactly.
  static FragmentedAudioIndex parse(
    Uint8List head, {
    required int totalLength,
  }) {
    final data = ByteData.sublistView(head);
    var offset = 0;
    int? initLength;
    while (offset + 8 <= head.length) {
      var size = data.getUint32(offset);
      final type = ascii.decode(
        Uint8List.sublistView(head, offset + 4, offset + 8),
        allowInvalid: true,
      );
      var headerLength = 8;
      if (size == 1) {
        if (offset + 16 > head.length) throw _structure;
        size = _uint64(data, offset + 8);
        headerLength = 16;
      }
      if (offset == 0 && type != 'ftyp') throw _structure;
      // Also rejects size 0, "up to the end of the file".
      if (size < headerLength) throw _structure;
      final end = offset + size;
      if (end > head.length) throw _structure;
      if (type == 'moov') initLength = end;
      if (type == 'sidx') {
        if (initLength == null) throw _structure;
        return FragmentedAudioIndex(
          initLength: initLength,
          segments: _parseSidx(
            ByteData.sublistView(head, offset + headerLength, end),
            sidxEnd: end,
            totalLength: totalLength,
          ),
        );
      }
      offset = end;
    }
    throw _structure;
  }

  static List<FragmentedAudioSegment> _parseSidx(
    ByteData box, {
    required int sidxEnd,
    required int totalLength,
  }) {
    if (box.lengthInBytes < 4) throw _structure;
    final version = box.getUint8(0);
    if (version > 1) throw _structure;
    // version/flags, reference_ID, timescale, two times, reserved, count.
    final entriesStart = version == 0 ? 24 : 32;
    if (box.lengthInBytes < entriesStart) throw _structure;
    final timescale = box.getUint32(8);
    final firstOffset = version == 0 ? box.getUint32(16) : _uint64(box, 20);
    final count = box.getUint16(entriesStart - 2);
    if (timescale == 0 ||
        count == 0 ||
        box.lengthInBytes < entriesStart + count * 12) {
      throw _structure;
    }
    final segments = <FragmentedAudioSegment>[];
    var offset = sidxEnd + firstOffset;
    for (var i = 0; i < count; i++) {
      final entry = entriesStart + i * 12;
      final reference = box.getUint32(entry);
      final duration = box.getUint32(entry + 4);
      final length = reference & 0x7fffffff;
      // The top bit marks a reference to another index.
      if (reference != length || length == 0 || duration == 0) {
        throw _structure;
      }
      segments.add(
        FragmentedAudioSegment(
          offset: offset,
          length: length,
          seconds: duration / timescale,
        ),
      );
      offset += length;
    }
    // A shorter index would silently cut the song.
    if (offset != totalLength) {
      throw const FragmentedPlaylistException(FragmentedPlaylistFailure.range);
    }
    return segments;
  }

  /// Not `getUint64`: larger values than a file can have are rejected instead
  /// of turning negative.
  static int _uint64(ByteData data, int offset) {
    final high = data.getUint32(offset);
    if (high > 0xffff) throw _structure;
    return high * 0x100000000 + data.getUint32(offset + 4);
  }
}

/// Builds an HLS playlist that plays the file at [url] by byte ranges.
String buildFragmentedAudioPlaylist({
  required String url,
  required FragmentedAudioIndex index,
}) {
  final target = index.segments.map((s) => s.seconds).reduce(math.max).ceil();
  final buffer = StringBuffer()
    ..writeln('#EXTM3U')
    ..writeln('#EXT-X-VERSION:7')
    ..writeln('#EXT-X-TARGETDURATION:$target')
    ..writeln('#EXT-X-PLAYLIST-TYPE:VOD')
    ..writeln('#EXT-X-INDEPENDENT-SEGMENTS')
    ..writeln('#EXT-X-MAP:URI="$url",BYTERANGE="${index.initLength}@0"');
  for (final segment in index.segments) {
    buffer
      ..writeln('#EXTINF:${segment.seconds.toStringAsFixed(5)},')
      ..writeln('#EXT-X-BYTERANGE:${segment.length}@${segment.offset}')
      ..writeln(url);
  }
  buffer.writeln('#EXT-X-ENDLIST');
  return buffer.toString();
}

/// Wraps a fragmented MP4 stream in a playlist (#263).
///
/// Given such a file directly, AVPlayer walks through every fragment to the
/// end before it starts. A playlist tells it where the segments are, so it
/// starts after the first ones.
class FragmentedAudioPackager {
  FragmentedAudioPackager({Dio? dio, this.timeout = defaultTimeout})
    : _dio = dio ?? Dio();

  static const int headLength = 16 * 1024;
  static const int maxPlaylistLength = 1024 * 1024;
  static const Duration defaultTimeout = Duration(milliseconds: 800);

  final Dio _dio;
  final Duration timeout;

  /// Returns a `data:` URL of the playlist for [url]. Throws only
  /// [FragmentedPlaylistException], which never carries the URL.
  Future<String> package(
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    var timedOut = false;
    // Separate from the caller's token, which stays usable after a timeout.
    final requestToken = CancelToken();
    final timer = Timer(timeout, () {
      timedOut = true;
      requestToken.cancel();
    });
    unawaited(cancelToken.whenCancel.then((_) => requestToken.cancel()));
    try {
      return await Future.any([
        _package(url, headers, requestToken),
        // Dio does not end a body that is already being read.
        requestToken.whenCancel.then<String>((e) => throw e),
      ]);
    } catch (err) {
      if (cancelToken.isCancelled) {
        throw const FragmentedPlaylistException(
          FragmentedPlaylistFailure.cancelled,
        );
      }
      if (timedOut) {
        throw const FragmentedPlaylistException(
          FragmentedPlaylistFailure.timeout,
        );
      }
      if (err is FragmentedPlaylistException) rethrow;
      throw const FragmentedPlaylistException(
        FragmentedPlaylistFailure.network,
      );
    } finally {
      timer.cancel();
      // Drops the rest of a body that was not read to its end.
      if (!requestToken.isCancelled) requestToken.cancel();
    }
  }

  Future<String> _package(
    String url,
    Map<String, String> headers,
    CancelToken token,
  ) async {
    if (token.isCancelled) throw token.cancelError!;
    final playlistUrl = Uri.parse(url).toString();
    final response = await _dio.get<ResponseBody>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        headers: {...headers, 'Range': 'bytes=0-${headLength - 1}'},
        validateStatus: (_) => true,
      ),
    );
    final total = _totalLength(response);
    final head = await _readHead(response.data!.stream);
    final index = FragmentedAudioIndex.parse(head, totalLength: total);
    // Checked before building: a long recording repeats a long URL per segment.
    if (index.segments.length * playlistUrl.length > maxPlaylistLength) {
      throw const FragmentedPlaylistException(FragmentedPlaylistFailure.size);
    }
    final playlist = buildFragmentedAudioPlaylist(
      url: playlistUrl,
      index: index,
    );
    if (playlist.length > maxPlaylistLength) {
      throw const FragmentedPlaylistException(FragmentedPlaylistFailure.size);
    }
    return 'data:application/vnd.apple.mpegurl;base64,'
        '${base64.encode(utf8.encode(playlist))}';
  }

  static final _contentRange = RegExp(r'^bytes 0-\d+/(\d+)$');

  static int _totalLength(Response<ResponseBody> response) {
    final range = response.headers.value('content-range');
    final match = range == null ? null : _contentRange.firstMatch(range.trim());
    final total = match == null ? null : int.tryParse(match.group(1)!);
    if (response.statusCode != 206 || total == null) {
      throw const FragmentedPlaylistException(
        FragmentedPlaylistFailure.response,
      );
    }
    return total;
  }

  static Future<Uint8List> _readHead(Stream<Uint8List> body) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body) {
      bytes.add(chunk);
      if (bytes.length >= headLength) break;
    }
    final head = bytes.takeBytes();
    return head.length <= headLength
        ? head
        : Uint8List.sublistView(head, 0, headLength);
  }
}
