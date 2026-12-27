import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../../../core/app_message.dart';
import 'local_audio_player.dart';
import 'ogg_opus_sanitizer.dart';

@JS('Hls')
external JSAny? get _globalHls;

@JS('Hls')
extension type _HlsJs._(JSObject _) implements JSObject {
  external factory _HlsJs(JSObject? config);
  external static bool isSupported();
  // ignore: non_constant_identifier_names
  external static _HlsEventsJs get Events;
  external void loadSource(String url);
  external void attachMedia(web.HTMLMediaElement media);
  external void on(String event, JSFunction listener);
  external void destroy();
}

@JS()
extension type _HlsEventsJs._(JSObject _) implements JSObject {
  // ignore: non_constant_identifier_names
  external String get MANIFEST_PARSED;
  // ignore: non_constant_identifier_names
  external String get ERROR;
}

@JS()
extension type _HlsErrorDataJs._(JSObject _) implements JSObject {
  external bool? get fatal;
}

class _WebLocalAudioPlayer implements LocalAudioPlayer {
  static const String _silentUnlockWav =
      'data:audio/wav;base64,UklGRigAAABXQVZFZm10IBIAAAABAAEARKwAAIhYAQACABAAAABkYXRhAgAAAAEA';

  _WebLocalAudioPlayer() {
    _audio = web.HTMLAudioElement()
      ..preload = 'auto'
      ..muted = _volume <= 0.0
      ..volume = _volume
      ..style.display = 'none';
    _audio.setAttribute('playsinline', '');
    _audio.setAttribute('webkit-playsinline', '');
    web.document.body?.appendChild(_audio);

    _onLoadedMetadataJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _syncDurationFromAudio();
      _completePendingLoad();
    }).toJS;

    _onDurationChangeJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _syncDurationFromAudio();
    }).toJS;

    _onCanPlayJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _syncDurationFromAudio();
      _completePendingLoad();
    }).toJS;

    _onPlayingJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _syncDurationFromAudio();
    }).toJS;

    _onSeekedJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _isSeeking = false;
      final t = _audio.currentTime;
      if (!t.isNaN && t.isFinite && t >= 0) {
        _lastRawAudioMs = (t * 1000).round();
        _lastRawSyncWallMs = _clockWatch.elapsedMilliseconds;
      }
    }).toJS;

    _onPlayJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _lastRawAudioMs = -1;
      onPlaybackStateChanged?.call(true);
    }).toJS;

    _onPauseJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _lastRawAudioMs = -1;
      onPlaybackStateChanged?.call(false);
    }).toJS;

    _onEndedJs = ((web.Event _) {
      if (_unlockInProgress) return;
      _isSeeking = false;
      _lastRawAudioMs = -1;
      onEnded?.call();
    }).toJS;

    _onErrorJs = ((web.Event _) {
      if (_unlockInProgress) return;
      final currentSrc = _audio.getAttribute('src');
      if (currentSrc == null || currentSrc.trim().isEmpty) {
        return;
      }
      _isSeeking = false;
      final msg = _formatMediaError(_audio.error);
      _lastErrorMessage = msg;
      _completePendingLoad();
      if (!_suppressErrorCallback) {
        onError?.call(msg);
      }
    }).toJS;

    _onUserGestureUnlockJs = ((web.Event _) {
      unawaited(_unlockAudioOnGesture());
    }).toJS;

    _audio.addEventListener('loadedmetadata', _onLoadedMetadataJs);
    _audio.addEventListener('durationchange', _onDurationChangeJs);
    _audio.addEventListener('canplay', _onCanPlayJs);
    _audio.addEventListener('playing', _onPlayingJs);
    _audio.addEventListener('seeked', _onSeekedJs);
    _audio.addEventListener('play', _onPlayJs);
    _audio.addEventListener('pause', _onPauseJs);
    _audio.addEventListener('ended', _onEndedJs);
    _audio.addEventListener('error', _onErrorJs);

    web.window.addEventListener('pointerdown', _onUserGestureUnlockJs);
    web.window.addEventListener('touchend', _onUserGestureUnlockJs);
  }

  late final web.HTMLAudioElement _audio;
  late final JSFunction _onLoadedMetadataJs;
  late final JSFunction _onDurationChangeJs;
  late final JSFunction _onCanPlayJs;
  late final JSFunction _onPlayingJs;
  late final JSFunction _onSeekedJs;
  late final JSFunction _onPlayJs;
  late final JSFunction _onPauseJs;
  late final JSFunction _onEndedJs;
  late final JSFunction _onErrorJs;
  late final JSFunction _onUserGestureUnlockJs;

  final Stopwatch _clockWatch = Stopwatch()..start();
  int _lastRawAudioMs = -1;
  int _lastRawSyncWallMs = 0;
  int _seekStartedWallMs = 0;

  bool _isLoaded = false;
  bool _disposed = false;
  bool _audioUnlocked = false;
  bool _unlockInProgress = false;
  bool _suppressErrorCallback = false;
  bool _isSeeking = false;
  int _durationMs = 0;
  double _volume = 0.85;
  int _loadGeneration = 0;
  String? _ownedBlobUrl;
  _HlsJs? _hls;
  AppMessage? _lastErrorMessage;
  Completer<void>? _pendingLoadCompleter;
  Timer? _pendingLoadTimer;

  void _removeUnlockListeners() {
    web.window.removeEventListener('pointerdown', _onUserGestureUnlockJs);
    web.window.removeEventListener('touchend', _onUserGestureUnlockJs);
  }

  Future<void> _unlockAudioOnGesture() async {
    _removeUnlockListeners();
    if (_disposed || _audioUnlocked || _isLoaded || _loadGeneration > 0) {
      _audioUnlocked = true;
      return;
    }

    final gen = _loadGeneration;
    _unlockInProgress = true;
    try {
      _audio.muted = true;
      _audio.src = _silentUnlockWav;
      await _audio.play().toDart;
      _audioUnlocked = true;
    } catch (_) {
      // まだユーザージェスチャ扱いにならない環境では後続の明示再生へ委ねる
    } finally {
      _unlockInProgress = false;
      if (!_disposed && gen == _loadGeneration) {
        _audio.pause();
        _audio.removeAttribute('src');
        _audio.volume = _volume;
        _audio.muted = _volume <= 0.0;
      }
    }
  }

  @override
  bool get isSupported => true;

  @override
  bool get isLoaded => _isLoaded;

  @override
  bool get isPlaying => _isLoaded && !_audio.paused;

  @override
  int get currentPositionMs {
    if (!_isLoaded) return 0;
    final nowWallMs = _clockWatch.elapsedMilliseconds;
    if ((_audio.seeking ||
            (_isSeeking && (nowWallMs - _seekStartedWallMs) < 1500)) &&
        _lastRawAudioMs >= 0) {
      return _lastRawAudioMs;
    }
    _isSeeking = false;

    final t = _audio.currentTime;
    if (t.isNaN || !t.isFinite || t < 0) {
      return 0;
    }
    final rawMs = (t * 1000).round();
    if (!isPlaying) {
      _lastRawAudioMs = rawMs;
      _lastRawSyncWallMs = nowWallMs;
      return rawMs;
    }

    if (_lastRawAudioMs < 0 || (rawMs - _lastRawAudioMs).abs() > 2) {
      _lastRawAudioMs = rawMs;
      _lastRawSyncWallMs = nowWallMs;
      return rawMs;
    }

    // Safari / WebKit の 100〜250ms 単位の時系列更新間を 60/120fps で滑らかに補間する
    final delta = (nowWallMs - _lastRawSyncWallMs).clamp(0, 260);
    return _lastRawAudioMs + delta;
  }

  @override
  List<({int startMs, int endMs})> get bufferedRangesMs {
    if (!_isLoaded) return const [];
    try {
      final buffered = _audio.buffered;
      final ranges = <({int startMs, int endMs})>[];
      for (var i = 0; i < buffered.length; i++) {
        final start = buffered.start(i);
        final end = buffered.end(i);
        if (start.isNaN || end.isNaN || !start.isFinite || !end.isFinite) {
          continue;
        }
        ranges.add((
          startMs: (start * 1000).round(),
          endMs: (end * 1000).round(),
        ));
      }
      return ranges;
    } catch (_) {
      return const [];
    }
  }

  @override
  int get durationMs => _durationMs;

  @override
  double get volume => _volume;

  @override
  AppMessage? get lastErrorMessage => _lastErrorMessage;

  @override
  void Function(int durationMs)? onMetadataLoaded;

  @override
  void Function(ExtractedAudioMetadata metadata)? onAudioMetadataExtracted;

  @override
  void Function(bool isPlaying)? onPlaybackStateChanged;

  @override
  void Function()? onEnded;

  @override
  void Function(AppMessage message)? onError;

  void _syncDurationFromAudio() {
    final rawDur = _audio.duration;
    if (!rawDur.isNaN && rawDur.isFinite && rawDur > 0) {
      final nextMs = (rawDur * 1000).round();
      if (nextMs != _durationMs) {
        _durationMs = nextMs;
        onMetadataLoaded?.call(_durationMs);
      }
    }
  }

  bool _isAppleWebKit() {
    final nav = web.window.navigator;
    final ua = nav.userAgent.toLowerCase();
    if (ua.contains('iphone') || ua.contains('ipad') || ua.contains('ipod')) {
      return true;
    }
    if (ua.contains('macintosh') && nav.maxTouchPoints > 1) {
      return true;
    }
    return ua.contains('safari') &&
        !ua.contains('chrome') &&
        !ua.contains('chromium') &&
        !ua.contains('edg') &&
        !ua.contains('android');
  }

  void _completePendingLoad() {
    _pendingLoadTimer?.cancel();
    _pendingLoadTimer = null;
    final c = _pendingLoadCompleter;
    _pendingLoadCompleter = null;
    if (c != null && !c.isCompleted) {
      c.complete();
    }
  }

  void _revokeOwnedBlobUrl() {
    final prev = _ownedBlobUrl;
    if (prev != null) {
      _ownedBlobUrl = null;
      web.URL.revokeObjectURL(prev);
    }
  }

  void _destroyHls() {
    final prev = _hls;
    if (prev != null) {
      _hls = null;
      try {
        prev.destroy();
      } catch (_) {}
    }
  }

  bool _isHlsJsSupported() {
    try {
      if (_globalHls == null) return false;
      return _HlsJs.isSupported();
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadHlsJsSource(String src, int generation) async {
    _destroyHls();
    final loadCompleter = Completer<void>();
    _pendingLoadCompleter = loadCompleter;
    _pendingLoadTimer = Timer(const Duration(seconds: 8), () {
      if (generation == _loadGeneration) {
        _completePendingLoad();
      }
    });

    try {
      final config = <String, Object?>{'enableWorker': false}.jsify();
      final hls = _HlsJs(
        config != null && config.isA<JSObject>() ? config as JSObject : null,
      );
      _hls = hls;
      _isLoaded = true;
      _audio.volume = _volume;
      _audio.muted = _volume <= 0.0;

      hls.on(
        _HlsJs.Events.MANIFEST_PARSED,
        ((JSAny? _, JSAny? _) {
          if (_disposed || generation != _loadGeneration) return;
          _syncDurationFromAudio();
          _completePendingLoad();
        }).toJS,
      );

      hls.on(
        _HlsJs.Events.ERROR,
        ((JSAny? _, _HlsErrorDataJs? data) {
          if (_disposed || generation != _loadGeneration) return;
          if (data?.fatal != true) return;
          _destroyHls();
          const msg = AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
          _lastErrorMessage = msg;
          _isLoaded = false;
          _completePendingLoad();
          if (!_suppressErrorCallback) {
            onError?.call(msg);
          }
        }).toJS,
      );

      hls.attachMedia(_audio);
      hls.loadSource(src);
      await loadCompleter.future;
    } catch (_) {
      _destroyHls();
      if (_disposed || generation != _loadGeneration) return;
      const msg = AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
      _lastErrorMessage = msg;
      _isLoaded = false;
      _completePendingLoad();
      if (!_suppressErrorCallback) {
        onError?.call(msg);
      }
    }
  }

  Future<void> _loadDirectSource(String src, int generation) async {
    final loadCompleter = Completer<void>();
    _pendingLoadCompleter = loadCompleter;
    _pendingLoadTimer = Timer(const Duration(seconds: 6), () {
      if (generation == _loadGeneration) {
        _completePendingLoad();
      }
    });

    _isLoaded = true;
    _audio.volume = _volume;
    _audio.muted = _volume <= 0.0;
    _audio.src = src;
    _audio.load();

    await loadCompleter.future;
  }

  @override
  Future<void> loadUrl(String url, {String? fallbackUrl}) async {
    if (_disposed) return;

    final generation = ++_loadGeneration;
    _unlockInProgress = false;
    _suppressErrorCallback = false;
    _isSeeking = false;
    _audioUnlocked = true;
    _removeUnlockListeners();
    _completePendingLoad();
    _destroyHls();
    _audio.pause();
    _audio.removeAttribute('src');
    _revokeOwnedBlobUrl();

    _lastRawAudioMs = -1;
    _durationMs = 0;
    _isLoaded = false;
    _lastErrorMessage = null;

    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      return;
    }

    final trimmedFallback = fallbackUrl?.trim();
    final lowerUrl = trimmed.toLowerCase();
    final basePath = lowerUrl.split('?').first;
    final isHlsUrl = basePath.endsWith('.m3u8');
    final canPlayNativeHls =
        _isAppleWebKit() &&
        _audio.canPlayType('application/vnd.apple.mpegurl').isNotEmpty;

    if (isHlsUrl && !canPlayNativeHls) {
      if (trimmedFallback != null && trimmedFallback.isNotEmpty) {
        await _loadDirectSource(trimmedFallback, generation);
        return;
      }
      if (_isHlsJsSupported()) {
        await _loadHlsJsSource(trimmed, generation);
        return;
      }
      const msg = AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
      _lastErrorMessage = msg;
      onError?.call(msg);
      return;
    }

    if (isHlsUrl && canPlayNativeHls) {
      if (trimmedFallback != null && trimmedFallback.isNotEmpty) {
        _suppressErrorCallback = true;
        await _loadDirectSource(trimmed, generation);
        _suppressErrorCallback = false;
        if (_lastErrorMessage != null &&
            !_disposed &&
            generation == _loadGeneration) {
          _lastErrorMessage = null;
          _completePendingLoad();
          _audio.pause();
          _audio.removeAttribute('src');
          _lastRawAudioMs = -1;
          _durationMs = 0;
          _isLoaded = false;
          await _loadDirectSource(trimmedFallback, generation);
        }
        return;
      }
      await _loadDirectSource(trimmed, generation);
      return;
    }

    final isOggOpusUrl =
        basePath.endsWith('.opus') || basePath.endsWith('.ogg');
    final isBlobUrl = lowerUrl.startsWith('blob:');
    final canPlayOggOpusReliably =
        !_isAppleWebKit() &&
        _audio.canPlayType('audio/ogg; codecs=opus') == 'probably';

    // Apple WebKit (iPhone / iPad Safari・iOS 内各ブラウザ含む) では Ogg/Opus の
    // 再生時間推定や blob: ストリーミングが不安定なため AAC/M4A へ直接切り替える
    if (isOggOpusUrl &&
        !canPlayOggOpusReliably &&
        trimmedFallback != null &&
        trimmedFallback.isNotEmpty) {
      await _loadDirectSource(trimmedFallback, generation);
      return;
    }

    // M4A やプロキシ経由の HTTP ストリームは Range リクエストのまま直接再生する
    if (!isOggOpusUrl && !isBlobUrl) {
      await _loadDirectSource(trimmed, generation);
      return;
    }

    try {
      final resp = await web.window.fetch(trimmed.toJS).toDart;
      if (_disposed || generation != _loadGeneration) return;

      if (!resp.ok) {
        final msg = AppMessage(
          AppMessageKind.audioFetchHttpFailed,
          status: resp.status,
        );
        _lastErrorMessage = msg;
        onError?.call(msg);
        return;
      }

      final buffer = await resp.arrayBuffer().toDart;
      if (_disposed || generation != _loadGeneration) return;

      final rawBytes = buffer.toDart.asUint8List();
      if (isBlobUrl && !_startsWithOggMagic(rawBytes)) {
        final mimeType = _resolveMimeType(
          sanitizedBytes: rawBytes,
          wasSanitized: false,
          headerContentType: resp.headers.get('content-type'),
          sourceUrl: trimmed,
        );
        final ownedBlob = web.Blob(
          <JSAny>[rawBytes.toJS].toJS,
          web.BlobPropertyBag(type: mimeType),
        );
        final ownedUrl = web.URL.createObjectURL(ownedBlob);
        if (_disposed || generation != _loadGeneration) {
          web.URL.revokeObjectURL(ownedUrl);
          return;
        }
        _ownedBlobUrl = ownedUrl;
        await _loadDirectSource(ownedUrl, generation);
        return;
      }
      final sanitized = OggOpusSanitizer.sanitize(rawBytes);

      if (sanitized.coverArtBytes != null ||
          sanitized.title != null ||
          sanitized.artist != null ||
          sanitized.album != null) {
        onAudioMetadataExtracted?.call(
          ExtractedAudioMetadata(
            coverArtBytes: sanitized.coverArtBytes,
            coverArtMimeType: sanitized.coverArtMimeType,
            title: sanitized.title,
            artist: sanitized.artist,
            album: sanitized.album,
          ),
        );
      }

      final mimeType = _resolveMimeType(
        sanitizedBytes: sanitized.audioBytes,
        wasSanitized: sanitized.wasSanitized,
        headerContentType: resp.headers.get('content-type'),
        sourceUrl: trimmed,
      );

      final blobParts = <JSAny>[sanitized.audioBytes.toJS].toJS;
      final blob = web.Blob(blobParts, web.BlobPropertyBag(type: mimeType));
      final blobUrl = web.URL.createObjectURL(blob);

      if (_disposed || generation != _loadGeneration) {
        web.URL.revokeObjectURL(blobUrl);
        return;
      }

      _ownedBlobUrl = blobUrl;
      final loadCompleter = Completer<void>();
      _pendingLoadCompleter = loadCompleter;
      _pendingLoadTimer = Timer(const Duration(seconds: 6), () {
        if (generation == _loadGeneration) {
          _completePendingLoad();
        }
      });

      _isLoaded = true;
      _audio.volume = _volume;
      _audio.muted = _volume <= 0.0;
      _audio.src = blobUrl;
      _audio.load();

      await loadCompleter.future;
    } catch (_) {
      if (_disposed || generation != _loadGeneration) return;
      const msg = AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
      _lastErrorMessage = msg;
      _isLoaded = false;
      onError?.call(msg);
    }
  }

  @override
  Future<bool> play() async {
    if (_disposed || !_isLoaded) {
      return false;
    }
    try {
      _audio.volume = _volume;
      _audio.muted = _volume <= 0.0;
      await _audio.play().toDart;
      _lastErrorMessage = null;
      _lastRawAudioMs = -1;
      return true;
    } catch (e) {
      final errText = e.toString();
      final errLower = errText.toLowerCase();
      final isAutoplayBlocked =
          errText.contains('NotAllowedError') ||
          errLower.contains("user didn't") ||
          errLower.contains('not allowed');
      if (isAutoplayBlocked) {
        _lastErrorMessage = const AppMessage(AppMessageKind.autoplayBlocked);
      } else {
        final mediaErr = _audio.error;
        _lastErrorMessage = mediaErr != null
            ? _formatMediaError(mediaErr)
            : const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
      }
      return false;
    }
  }

  @override
  void pause() {
    if (_disposed || !_isLoaded) return;
    _lastRawAudioMs = -1;
    _audio.pause();
  }

  @override
  void seekToMs(int ms) {
    if (_disposed || !_isLoaded) return;
    var clampedMs = ms < 0 ? 0 : ms;
    final rawDur = _audio.duration;
    if (!rawDur.isNaN && rawDur.isFinite && rawDur > 0.1) {
      final maxAudioMs = (rawDur * 1000).round();
      if (clampedMs > maxAudioMs) {
        clampedMs = maxAudioMs;
      }
    }
    _isSeeking = true;
    _seekStartedWallMs = _clockWatch.elapsedMilliseconds;
    _lastRawAudioMs = clampedMs;
    _lastRawSyncWallMs = _seekStartedWallMs;
    _audio.currentTime = clampedMs / 1000.0;
  }

  @override
  void setLooping(bool looping) {
    if (_disposed) return;
    _audio.loop = looping;
  }

  @override
  void setVolume(double volume) {
    _volume = volume.clamp(0.0, 1.0);
    if (_disposed) return;
    _audio.volume = _volume;
    _audio.muted = _volume <= 0.0;
  }

  @override
  void setPlaybackRate(double rate) {
    if (_disposed || rate.isNaN || rate.isInfinite) return;
    final clamped = rate.clamp(0.5, 2.0).toDouble();
    _audio.playbackRate = clamped;
    _audio.preservesPitch = true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _loadGeneration++;
    _unlockInProgress = false;
    _suppressErrorCallback = false;
    _isSeeking = false;
    _removeUnlockListeners();
    _completePendingLoad();
    _destroyHls();
    _isLoaded = false;
    _audio.pause();
    _audio.removeEventListener('loadedmetadata', _onLoadedMetadataJs);
    _audio.removeEventListener('durationchange', _onDurationChangeJs);
    _audio.removeEventListener('canplay', _onCanPlayJs);
    _audio.removeEventListener('playing', _onPlayingJs);
    _audio.removeEventListener('seeked', _onSeekedJs);
    _audio.removeEventListener('play', _onPlayJs);
    _audio.removeEventListener('pause', _onPauseJs);
    _audio.removeEventListener('ended', _onEndedJs);
    _audio.removeEventListener('error', _onErrorJs);
    _audio.removeAttribute('src');
    _audio.remove();
    _revokeOwnedBlobUrl();
  }

  String _resolveMimeType({
    required Uint8List sanitizedBytes,
    required bool wasSanitized,
    required String? headerContentType,
    required String sourceUrl,
  }) {
    if (wasSanitized || _startsWithOggMagic(sanitizedBytes)) {
      return 'audio/ogg; codecs=opus';
    }
    final cleanedHeader = headerContentType?.split(';').first.trim();
    if (cleanedHeader != null &&
        cleanedHeader.isNotEmpty &&
        cleanedHeader != 'application/octet-stream') {
      return cleanedHeader;
    }
    final lower = sourceUrl.toLowerCase();
    if (lower.endsWith('.opus') || lower.endsWith('.ogg')) {
      return 'audio/ogg; codecs=opus';
    }
    if (lower.endsWith('.m4a') || lower.endsWith('.mp4')) {
      return 'audio/mp4';
    }
    if (lower.endsWith('.mp3')) {
      return 'audio/mpeg';
    }
    if (lower.endsWith('.wav')) {
      return 'audio/wav';
    }
    if (lower.endsWith('.flac')) {
      return 'audio/flac';
    }
    return 'audio/ogg; codecs=opus';
  }

  bool _startsWithOggMagic(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x4F &&
        bytes[1] == 0x67 &&
        bytes[2] == 0x67 &&
        bytes[3] == 0x53;
  }

  AppMessage _formatMediaError(web.MediaError? error) {
    if (error == null) {
      return const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
    }
    final codeLabel = switch (error.code) {
      1 => 'MEDIA_ERR_ABORTED',
      2 => 'MEDIA_ERR_NETWORK',
      3 => 'MEDIA_ERR_DECODE',
      4 => 'MEDIA_ERR_SRC_NOT_SUPPORTED',
      _ => 'CODE_${error.code}',
    };
    return AppMessage(AppMessageKind.audioErrorCode, codeLabel: codeLabel);
  }
}

LocalAudioPlayer createLocalAudioPlayer() => _WebLocalAudioPlayer();
