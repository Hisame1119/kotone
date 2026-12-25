import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/tv_platform.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../station/presentation/controllers/station_controller.dart';

/// 再生中の画面常時オン（スリープ抑止）のネイティブブリッジ。
abstract class KeepScreenOnService {
  Future<void> setEnabled(bool enabled);
}

class MethodChannelKeepScreenOnService implements KeepScreenOnService {
  const MethodChannelKeepScreenOnService();

  static const MethodChannel _channel = MethodChannel(
    'ytm_lyrics_ios/keep_screen_on',
  );

  bool get _isMobileNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<void> setEnabled(bool enabled) async {
    if (!_isMobileNative) return;
    try {
      await _channel.invokeMethod<void>('setEnabled', <String, dynamic>{
        'enabled': enabled,
      });
    } on PlatformException {
      // ネイティブ側エラーは無視し再生を妨げない。
    } on MissingPluginException {
      // テスト・非対応プラットフォームでは No-op。
    }
  }
}

final keepScreenOnServiceProvider = Provider<KeepScreenOnService>(
  (ref) => const MethodChannelKeepScreenOnService(),
);

/// 「音楽の再生中は画面をオンに保つ」設定プロバイダ（既定 OFF）。
class KeepScreenOnNotifier extends Notifier<bool> {
  static const String prefKey = 'playback_keep_screen_on_v1';

  bool _userChanged = false;

  @override
  bool build() {
    unawaited(_loadPrefs());
    return false;
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      if (!forceOverwrite && _userChanged) return;
      state = prefs.getBool(prefKey) ?? false;
    } catch (_) {}
  }

  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> setEnabled(bool enabled) async {
    _userChanged = true;
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {}
  }
}

final keepScreenOnProvider = NotifierProvider<KeepScreenOnNotifier, bool>(
  KeepScreenOnNotifier.new,
);

/// 再生状態・設定・アプリライフサイクルに応じて画面常時オンを制御するホスト。
///
/// 設定 ON かつ再生中かつ `AppLifecycleState.resumed` のときのみ有効にし、
/// `inactive` / `hidden` / `paused` / `detached`・一時停止・停止・破棄時は
/// 確実に解除する。
class KeepScreenOnHost extends ConsumerStatefulWidget {
  const KeepScreenOnHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<KeepScreenOnHost> createState() => _KeepScreenOnHostState();
}

class _KeepScreenOnHostState extends ConsumerState<KeepScreenOnHost>
    with WidgetsBindingObserver {
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;
  KeepScreenOnService? _service;
  bool? _lastApplied;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycleState =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (!mounted) return;
    final isTvMode = ref.read(isTvModeProvider);
    final isPlaying =
        isTvMode && ref.read(playbackOwnerProvider) == PlaybackOwner.station
        ? ref.read(stationControllerProvider).isPlaying
        : ref.read(playerControllerProvider).isPlaying;
    _sync(
      keepScreenOn: isTvMode || ref.read(keepScreenOnProvider),
      isPlaying: isPlaying,
    );
  }

  void _sync({required bool keepScreenOn, required bool isPlaying}) {
    final desired =
        keepScreenOn &&
        isPlaying &&
        _lifecycleState == AppLifecycleState.resumed;
    if (_lastApplied == desired) return;
    _lastApplied = desired;
    final KeepScreenOnService service =
        _service ?? ref.read(keepScreenOnServiceProvider);
    _service = service;
    unawaited(service.setEnabled(desired));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_lastApplied == true) {
      _lastApplied = false;
      final service = _service;
      if (service != null) {
        unawaited(service.setEnabled(false));
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _service = ref.watch(keepScreenOnServiceProvider);
    final isTvMode = ref.watch(isTvModeProvider);
    final keepScreenOn = isTvMode || ref.watch(keepScreenOnProvider);
    final isPlaying =
        isTvMode && ref.watch(playbackOwnerProvider) == PlaybackOwner.station
        ? ref.watch(stationControllerProvider.select((s) => s.isPlaying))
        : ref.watch(playerControllerProvider.select((s) => s.isPlaying));
    _sync(keepScreenOn: keepScreenOn, isPlaying: isPlaying);
    return widget.child;
  }
}
