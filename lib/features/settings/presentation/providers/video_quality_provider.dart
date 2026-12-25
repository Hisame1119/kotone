import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/web_runtime.dart';

/// User-selected video resolution cap for main-player video playback.
enum VideoQuality {
  /// Automatic adaptive quality chosen by the platform player (default).
  auto(null),

  /// Data-saving resolution cap (up to 360p).
  low(360),

  /// Standard resolution cap (up to 720p).
  standard(720),

  /// High resolution cap (up to 1080p).
  high(1080);

  const VideoQuality(this.maxHeight);

  /// Maximum vertical resolution in pixels, or `null` for automatic selection.
  final int? maxHeight;

  /// Parses a stored enum name, returning `null` for invalid or missing values.
  static VideoQuality? tryParse(String? raw) {
    if (raw == null) return null;
    for (final value in VideoQuality.values) {
      if (value.name == raw) return value;
    }
    return null;
  }

  /// Parses a stored enum name with [VideoQuality.auto] as the safe fallback.
  static VideoQuality fromStorage(String? raw) =>
      tryParse(raw) ?? VideoQuality.auto;
}

/// Persisted main-player video quality preference. Defaults to [VideoQuality.auto].
class VideoQualityNotifier extends Notifier<VideoQuality> {
  static const String prefKey = 'video_quality_v1';

  /// Prevents the async initial load from overwriting an explicit user change.
  bool _userChanged = false;
  bool _loaded = false;
  final Completer<void> _loadedCompleter = Completer<void>();

  /// Whether the persisted value has been loaded (or overridden by the user).
  bool get isLoaded => _loaded;

  /// Completes once initial preferences have been loaded or overridden.
  Future<void> get whenLoaded => _loadedCompleter.future;

  void _markLoaded() {
    if (_loaded) return;
    _loaded = true;
    if (!_loadedCompleter.isCompleted) {
      _loadedCompleter.complete();
    }
  }

  @override
  VideoQuality build() {
    if (isWebRuntime) {
      _markLoaded();
      return VideoQuality.auto;
    }
    unawaited(_loadPrefs());
    return VideoQuality.auto;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    if (isWebRuntime) {
      state = VideoQuality.auto;
      _markLoaded();
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      final saved = VideoQuality.tryParse(prefs.getString(prefKey));
      if (saved != null) {
        state = saved;
      } else if (forceOverwrite) {
        state = VideoQuality.auto;
      }
    } catch (_) {
    } finally {
      if (ref.mounted) _markLoaded();
    }
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setQuality(VideoQuality quality) async {
    if (isWebRuntime) {
      _markLoaded();
      state = VideoQuality.auto;
      return;
    }
    _userChanged = true;
    _markLoaded();
    state = quality;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, quality.name);
    } catch (_) {}
  }
}

final videoQualityProvider =
    NotifierProvider<VideoQualityNotifier, VideoQuality>(
      VideoQualityNotifier.new,
    );
