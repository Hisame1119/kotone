import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform/tv_platform.dart';
import '../features/lyrics/presentation/providers/lyrics_providers.dart';
import '../features/player/presentation/providers/video_surface_provider.dart';
import 'app_layout.dart';

/// 横画面レイアウト設定に応じて画面の向きを固定するホスト。
///
/// `SystemChrome.setPreferredOrientations` を呼ぶきっかけは 3 つ:
/// 保存値の読み込み完了、設定の切り替え、ディスプレイ短辺が 600dp を
/// またいだとき（折りたたみの開閉）。読み込みが済むまでは何も呼ばない。
/// Web・デスクトップでは呼ばない。
class OrientationPolicyHost extends ConsumerStatefulWidget {
  const OrientationPolicyHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OrientationPolicyHost> createState() =>
      _OrientationPolicyHostState();
}

class _OrientationPolicyHostState extends ConsumerState<OrientationPolicyHost>
    with WidgetsBindingObserver {
  ProviderSubscription<LyricsSettingsState>? _settingsSubscription;
  ProviderSubscription<bool>? _fullscreenSubscription;
  double? _lastDisplayShortSide;
  bool? _lastAppliedLandscape;
  bool _lastAppliedFullscreen = false;
  bool _dependenciesReady = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastDisplayShortSide = AppLayout.displayShortSide();
    _settingsSubscription = ref.listenManual<LyricsSettingsState>(
      lyricsSettingsProvider,
      (previous, next) {
        if (ref.read(videoFullscreenActiveProvider)) return;
        final justLoaded =
            !(previous?.prefsLoaded ?? false) && next.prefsLoaded;
        final toggled =
            previous != null &&
            previous.landscapeLayout != next.landscapeLayout;
        if (justLoaded || toggled) {
          _scheduleOrApplyOrientation(next, force: true);
        }
      },
      fireImmediately: true,
    );
    _fullscreenSubscription = ref.listenManual<bool>(
      videoFullscreenActiveProvider,
      (previous, next) {
        if (previous == null && !next) return;
        if (previous != next) {
          _scheduleOrApplyOrientation(
            ref.read(lyricsSettingsProvider),
            force: true,
            fullscreenVideoOverride: next,
          );
        }
      },
      fireImmediately: true,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dependenciesReady = true;
  }

  @override
  void dispose() {
    _fullscreenSubscription?.close();
    _settingsSubscription?.close();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final shortSide = AppLayout.displayShortSide();
    final previous = _lastDisplayShortSide;
    _lastDisplayShortSide = shortSide;
    if (ref.read(videoFullscreenActiveProvider)) return;
    if (previous == null || shortSide == null) return;
    final crossed =
        (previous < AppLayout.deviceDefaultThreshold) !=
        (shortSide < AppLayout.deviceDefaultThreshold);
    if (crossed) {
      _scheduleOrApplyOrientation(
        ref.read(lyricsSettingsProvider),
        force: true,
      );
    }
  }

  void _scheduleOrApplyOrientation(
    LyricsSettingsState settings, {
    bool force = false,
    bool? fullscreenVideoOverride,
  }) {
    if (!_dependenciesReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _applyOrientation(
          ref.read(lyricsSettingsProvider),
          force: force,
          fullscreenVideoOverride: fullscreenVideoOverride,
        );
      });
      return;
    }
    _applyOrientation(
      settings,
      force: force,
      fullscreenVideoOverride: fullscreenVideoOverride,
    );
  }

  void _applyOrientation(
    LyricsSettingsState settings, {
    bool force = false,
    bool? fullscreenVideoOverride,
  }) {
    // TV devices run natively in landscape and must never be locked to portrait.
    if (ref.read(isTvModeProvider)) return;
    final bool fullscreenVideo =
        fullscreenVideoOverride ?? ref.read(videoFullscreenActiveProvider);
    final view = View.of(context);
    final windowSize = view.physicalSize / view.devicePixelRatio;
    if (!AppLayout.canLockOrientation(windowSize: windowSize)) return;

    if (fullscreenVideo) {
      if (!force && _lastAppliedFullscreen) return;
      _lastAppliedFullscreen = true;
      _lastAppliedLandscape = null;
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
      return;
    }

    // Before settings finish loading, only restore full orientations if we
    // previously locked landscape for fullscreen video.
    if (!settings.prefsLoaded) {
      if (_lastAppliedFullscreen) {
        _lastAppliedFullscreen = false;
        _lastAppliedLandscape = null;
        unawaited(
          SystemChrome.setPreferredOrientations(DeviceOrientation.values),
        );
      }
      return;
    }

    final landscape = AppLayout.effectiveLandscape(settings);
    if (!force &&
        !_lastAppliedFullscreen &&
        landscape == _lastAppliedLandscape) {
      return;
    }
    _lastAppliedFullscreen = false;
    _lastAppliedLandscape = landscape;
    unawaited(
      SystemChrome.setPreferredOrientations(
        landscape
            ? DeviceOrientation.values
            : const [DeviceOrientation.portraitUp],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
