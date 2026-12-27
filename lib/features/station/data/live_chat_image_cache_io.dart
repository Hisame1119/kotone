import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'live_chat_image_cache.dart';

typedef LiveChatImageFetcher = Future<Uint8List> Function(
  String normalizedUrl,
  CancelToken cancelToken,
);

class _DiskEntry {
  _DiskEntry({required this.size, required this.lastAccessedMs});

  final int size;
  final int lastAccessedMs;
}

/// Bounded LRU disk cache for station live chat emoji and sticker images.
///
/// Stores files under `getApplicationCacheDirectory()/live_chat_images/` using
/// SHA-256 hashes of normalized URLs so no raw URLs persist on disk.
/// All disk index updates and file operations are serialized through a single
/// async queue to eliminate read/write/eviction races and uphold the size cap.
class IoLiveChatImageCache implements LiveChatImageCache {
  IoLiveChatImageCache({
    Future<Directory> Function()? directoryProvider,
    LiveChatImageFetcher? fetcher,
    Dio? dio,
    DateTime Function()? now,
    this.maxTotalBytes = defaultMaxTotalBytes,
    this.maxItemBytes = defaultMaxItemBytes,
    this.maxConcurrentFetches = defaultMaxConcurrentFetches,
    this.failureCooldown = defaultFailureCooldown,
    this.maxFailureEntries = defaultMaxFailureEntries,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectoryProvider,
       _customFetcher = fetcher,
       _providedDio = dio,
       _now = now ?? DateTime.now;

  static const int defaultMaxTotalBytes = 20 * 1024 * 1024;
  static const int defaultMaxItemBytes = 1024 * 1024;
  static const int defaultMaxConcurrentFetches = 6;
  static const Duration defaultFailureCooldown = Duration(seconds: 60);
  static const int defaultMaxFailureEntries = 200;
  static const Duration _requestTimeout = Duration(seconds: 10);
  static final RegExp _sha256HexPattern = RegExp(r'^[0-9a-f]{64}$');

  final Future<Directory> Function() _directoryProvider;
  final LiveChatImageFetcher? _customFetcher;
  final Dio? _providedDio;
  Dio? _lazyDio;
  final DateTime Function() _now;

  final int maxTotalBytes;
  final int maxItemBytes;
  final int maxConcurrentFetches;
  final Duration failureCooldown;
  final int maxFailureEntries;

  // Serializes all disk index and file I/O operations.
  Future<void> _diskTail = Future<void>.value();
  bool _initialized = false;
  bool _diskAvailable = false;
  Directory? _cacheDir;
  final LinkedHashMap<String, _DiskEntry> _entries =
      LinkedHashMap<String, _DiskEntry>();
  int _totalBytes = 0;
  int _tmpSeq = 0;

  // In-flight deduplication and concurrency throttling (outside _diskTail).
  final Map<String, Future<Uint8List>> _inFlight =
      <String, Future<Uint8List>>{};
  int _activeFetches = 0;
  final Queue<Completer<void>> _fetchWaiters = Queue<Completer<void>>();
  final LinkedHashMap<String, DateTime> _failedAt =
      LinkedHashMap<String, DateTime>();

  static Future<Directory> _defaultDirectoryProvider() async {
    final base = await getApplicationCacheDirectory();
    return Directory('${base.path}${Platform.pathSeparator}live_chat_images');
  }

  Dio _ensureDio() {
    return _providedDio ??
        (_lazyDio ??= Dio(
          BaseOptions(
            connectTimeout: _requestTimeout,
            receiveTimeout: _requestTimeout,
            sendTimeout: _requestTimeout,
            followRedirects: false,
            maxRedirects: 0,
          ),
        ));
  }

  static String _hashUrl(String normalizedUrl) =>
      sha256.convert(utf8.encode(normalizedUrl)).toString();

  Future<T> _runDiskOp<T>(Future<T> Function() action) async {
    final completer = Completer<void>();
    final previous = _diskTail;
    _diskTail = completer.future;
    await previous;
    try {
      return await action();
    } finally {
      completer.complete();
    }
  }

  Future<void> _ensureInitializedLocked() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final dir = await _directoryProvider();
      await dir.create(recursive: true);
      _cacheDir = dir;
      _diskAvailable = true;

      final discovered = <({String key, int size, int modifiedMs})>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isEmpty
            ? ''
            : entity.uri.pathSegments.last;
        if (name.endsWith('.tmp') || !_sha256HexPattern.hasMatch(name)) {
          await _deleteQuietly(entity);
          continue;
        }
        try {
          final stat = await entity.stat();
          if (stat.size <= 0 || stat.size > maxItemBytes) {
            await _deleteQuietly(entity);
            continue;
          }
          discovered.add((
            key: name,
            size: stat.size,
            modifiedMs: stat.modified.millisecondsSinceEpoch,
          ));
        } catch (_) {
          await _deleteQuietly(entity);
        }
      }

      discovered.sort((a, b) {
        final cmp = a.modifiedMs.compareTo(b.modifiedMs);
        return cmp != 0 ? cmp : a.key.compareTo(b.key);
      });
      _entries.clear();
      _totalBytes = 0;
      for (final item in discovered) {
        _entries[item.key] = _DiskEntry(
          size: item.size,
          lastAccessedMs: item.modifiedMs,
        );
        _totalBytes += item.size;
      }
      await _evictOverflowLocked();
    } catch (_) {
      _diskAvailable = false;
      _cacheDir = null;
      _entries.clear();
      _totalBytes = 0;
    }
  }

  File _fileForKey(String key) =>
      File('${_cacheDir!.path}${Platform.pathSeparator}$key');

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup; never surface raw filesystem paths.
    }
  }

  Future<void> _evictOverflowLocked({String? protectedKey}) async {
    if (!_diskAvailable || _cacheDir == null) return;
    while (_totalBytes > maxTotalBytes && _entries.isNotEmpty) {
      String? victimKey;
      for (final candidate in _entries.keys) {
        if (candidate != protectedKey) {
          victimKey = candidate;
          break;
        }
      }
      if (victimKey == null) break;
      final removed = _entries.remove(victimKey);
      if (removed != null) {
        _totalBytes = (_totalBytes - removed.size).clamp(0, 1 << 62);
      }
      await _deleteQuietly(_fileForKey(victimKey));
    }
  }

  Future<Uint8List?> _readFromDisk(String key) {
    return _runDiskOp<Uint8List?>(() async {
      await _ensureInitializedLocked();
      if (!_diskAvailable || _cacheDir == null) return null;
      final existing = _entries[key];
      if (existing == null) return null;

      final file = _fileForKey(key);
      Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (_) {
        _entries.remove(key);
        _totalBytes = (_totalBytes - existing.size).clamp(0, 1 << 62);
        return null;
      }

      if (bytes.isEmpty ||
          bytes.length > maxItemBytes ||
          !isSupportedLiveChatImageBytes(bytes)) {
        _entries.remove(key);
        _totalBytes = (_totalBytes - existing.size).clamp(0, 1 << 62);
        await _deleteQuietly(file);
        return null;
      }

      final now = _now();
      _entries.remove(key);
      _totalBytes = (_totalBytes - existing.size).clamp(0, 1 << 62);
      _entries[key] = _DiskEntry(
        size: bytes.length,
        lastAccessedMs: now.millisecondsSinceEpoch,
      );
      _totalBytes += bytes.length;

      try {
        await file.setLastModified(now);
      } catch (_) {
        // Best-effort mtime update; in-memory LinkedHashMap remains authoritative.
      }
      await _evictOverflowLocked(protectedKey: key);
      return bytes;
    });
  }

  Future<void> _writeToDisk(String key, Uint8List bytes) {
    return _runDiskOp<void>(() async {
      await _ensureInitializedLocked();
      if (!_diskAvailable || _cacheDir == null) return;
      if (bytes.isEmpty ||
          bytes.length > maxItemBytes ||
          bytes.length > maxTotalBytes) {
        return;
      }

      final tmpFile = File(
        '${_cacheDir!.path}${Platform.pathSeparator}$key.${++_tmpSeq}.tmp',
      );
      final targetFile = _fileForKey(key);
      try {
        await tmpFile.writeAsBytes(bytes, flush: true);
        await tmpFile.rename(targetFile.path);
      } catch (_) {
        await _deleteQuietly(tmpFile);
        return;
      }

      final now = _now();
      final previous = _entries.remove(key);
      if (previous != null) {
        _totalBytes = (_totalBytes - previous.size).clamp(0, 1 << 62);
      }
      _entries[key] = _DiskEntry(
        size: bytes.length,
        lastAccessedMs: now.millisecondsSinceEpoch,
      );
      _totalBytes += bytes.length;
      try {
        await targetFile.setLastModified(now);
      } catch (_) {
        // Ignore mtime failure.
      }
      await _evictOverflowLocked(protectedKey: key);
    });
  }

  bool _isInCooldown(String normalizedUrl) {
    final failedAt = _failedAt[normalizedUrl];
    if (failedAt == null) return false;
    final elapsed = _now().difference(failedAt);
    if (elapsed < failureCooldown) {
      return true;
    }
    _failedAt.remove(normalizedUrl);
    return false;
  }

  void _recordFailure(String normalizedUrl) {
    _failedAt.remove(normalizedUrl);
    _failedAt[normalizedUrl] = _now();
    while (_failedAt.length > maxFailureEntries) {
      _failedAt.remove(_failedAt.keys.first);
    }
  }

  Future<void> _acquireFetchSlot() async {
    while (_activeFetches >= maxConcurrentFetches) {
      final waiter = Completer<void>();
      _fetchWaiters.addLast(waiter);
      await waiter.future;
    }
    _activeFetches++;
  }

  void _releaseFetchSlot() {
    if (_activeFetches > 0) {
      _activeFetches--;
    }
    if (_fetchWaiters.isNotEmpty) {
      _fetchWaiters.removeFirst().complete();
    }
  }

  Future<Uint8List> _fetchWithDio(
    String normalizedUrl,
    CancelToken cancelToken,
  ) async {
    final dio = _ensureDio();
    try {
      final response = await dio.get<ResponseBody>(
        normalizedUrl,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          maxRedirects: 0,
          validateStatus: (status) => status == 200,
          headers: const <String, Object?>{},
        ),
      );
      final body = response.data;
      if (body == null) {
        throw const LiveChatImageException(LiveChatImageErrorKind.network);
      }

      final contentLengthHeader = response.headers.value(
        Headers.contentLengthHeader,
      );
      final declaredLength = contentLengthHeader != null
          ? int.tryParse(contentLengthHeader.trim())
          : null;
      if (declaredLength != null && declaredLength > maxItemBytes) {
        if (!cancelToken.isCancelled) {
          cancelToken.cancel('too_large');
        }
        unawaited(body.stream.listen(null, onError: (Object _) {}).cancel());
        throw const LiveChatImageException(LiveChatImageErrorKind.tooLarge);
      }

      final builder = BytesBuilder(copy: false);
      var received = 0;
      await for (final chunk in body.stream) {
        if (received + chunk.length > maxItemBytes) {
          if (!cancelToken.isCancelled) {
            cancelToken.cancel('too_large');
          }
          throw const LiveChatImageException(LiveChatImageErrorKind.tooLarge);
        }
        builder.add(chunk);
        received += chunk.length;
      }
      return builder.takeBytes();
    } on LiveChatImageException {
      rethrow;
    } catch (_) {
      throw const LiveChatImageException(LiveChatImageErrorKind.network);
    }
  }

  Future<Uint8List> _loadNetworkAndCache(
    String normalizedUrl,
    String key,
  ) async {
    await _acquireFetchSlot();
    final cancelToken = CancelToken();
    try {
      Uint8List bytes;
      if (_customFetcher != null) {
        try {
          bytes = await _customFetcher(normalizedUrl, cancelToken);
        } on LiveChatImageException {
          rethrow;
        } catch (_) {
          throw const LiveChatImageException(LiveChatImageErrorKind.network);
        }
      } else {
        bytes = await _fetchWithDio(normalizedUrl, cancelToken);
      }

      if (bytes.length > maxItemBytes) {
        throw const LiveChatImageException(LiveChatImageErrorKind.tooLarge);
      }
      if (bytes.isEmpty || !isSupportedLiveChatImageBytes(bytes)) {
        throw const LiveChatImageException(LiveChatImageErrorKind.invalidImage);
      }

      _failedAt.remove(normalizedUrl);
      await _writeToDisk(key, bytes);
      return bytes;
    } catch (error) {
      _recordFailure(normalizedUrl);
      if (error is LiveChatImageException) rethrow;
      throw const LiveChatImageException(LiveChatImageErrorKind.network);
    } finally {
      _releaseFetchSlot();
    }
  }

  @override
  Future<Uint8List> load(String url) async {
    final normalized = LiveChatImageUrl.normalize(url);
    if (normalized == null) {
      throw const LiveChatImageException(LiveChatImageErrorKind.invalidUrl);
    }
    if (_isInCooldown(normalized)) {
      throw const LiveChatImageException(LiveChatImageErrorKind.cooldown);
    }

    final existingInFlight = _inFlight[normalized];
    if (existingInFlight != null) {
      return existingInFlight;
    }

    final key = _hashUrl(normalized);
    final future = () async {
      final cached = await _readFromDisk(key);
      if (cached != null) {
        return cached;
      }
      return _loadNetworkAndCache(normalized, key);
    }();

    _inFlight[normalized] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[normalized], future)) {
        _inFlight.remove(normalized);
      }
    }
  }

  @override
  Future<void> invalidate(String url) async {
    final normalized = LiveChatImageUrl.normalize(url);
    if (normalized == null) return;
    final key = _hashUrl(normalized);
    await _runDiskOp<void>(() async {
      await _ensureInitializedLocked();
      if (!_diskAvailable || _cacheDir == null) return;
      final removed = _entries.remove(key);
      if (removed != null) {
        _totalBytes = (_totalBytes - removed.size).clamp(0, 1 << 62);
      }
      await _deleteQuietly(_fileForKey(key));
    });
  }
}

LiveChatImageCache createPlatformLiveChatImageCache() => IoLiveChatImageCache();
