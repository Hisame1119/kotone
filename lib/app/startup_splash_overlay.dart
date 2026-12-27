import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform/tv_platform.dart';
import '../features/auth/presentation/providers/auth_providers.dart';
import '../features/settings/presentation/providers/general_settings_provider.dart';
import '../features/settings/presentation/widgets/app_icon_badge.dart';
import '../features/ytm/presentation/providers/ytm_providers.dart';
import 'app_theme.dart';
import 'ui_motion.dart';

/// Lifecycle phase of the cold-launch startup splash overlay.
enum StartupSplashPhase { active, fadingOut, dismissed }

/// Whether the in-app startup splash screen is enabled for the current target.
///
/// Only iOS and Android (excluding Web and TV mode) show the splash screen.
final startupSplashEnabledProvider = Provider<bool>((ref) {
  if (kIsWeb) return false;
  if (ref.watch(isTvModeProvider)) return false;
  return defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;
});

/// Maximum overall time the splash screen may remain visible before force-opening.
final startupSplashTimeoutProvider = Provider<Duration>((ref) {
  return const Duration(seconds: 10);
});

/// Maximum extra wait after startup-tab data is ready for first-view thumbnails
/// to finish loading (always bounded by [startupSplashTimeoutProvider]).
final startupSplashThumbnailTimeoutProvider = Provider<Duration>((ref) {
  return const Duration(seconds: 3);
});

/// Short grace period after data becomes ready when visible thumbnails exist,
/// allowing `SmoothContentSwitcher` (220ms) plus a few 60Hz frames to finish
/// unmounting outgoing loading-body thumbnails before threshold evaluation.
final startupSplashSwitchSettleProvider = Provider<Duration>((ref) {
  return const Duration(milliseconds: 280);
});

/// Registration handle for a single mounted `YtmArtwork` instance.
class StartupSplashThumbnailHandle {
  StartupSplashThumbnailHandle({
    required this.url,
    required this.contextGetter,
  });

  final String url;
  final BuildContext Function() contextGetter;
  bool settled = false;
}

/// Tracks mounted first-view `YtmArtwork` widgets during cold launch so the
/// startup splash waits until most visible thumbnails have painted or failed.
class StartupSplashThumbnailTracker {
  StartupSplashThumbnailTracker({required bool initiallyTracking})
    : _isTracking = initiallyTracking;

  static const int maxTracked = 12;
  static const double readyRatio = 0.8;

  bool _isTracking;
  final Set<StartupSplashThumbnailHandle> _handles =
      <StartupSplashThumbnailHandle>{};
  VoidCallback? _onChanged;
  bool _notifyScheduled = false;

  bool get isTracking => _isTracking;

  StartupSplashThumbnailHandle? register({
    required String url,
    required BuildContext Function() contextGetter,
  }) {
    if (!_isTracking) return null;
    final handle = StartupSplashThumbnailHandle(
      url: url,
      contextGetter: contextGetter,
    );
    _handles.add(handle);
    return handle;
  }

  void markSettled(StartupSplashThumbnailHandle handle) {
    if (!_isTracking || !_handles.contains(handle) || handle.settled) return;
    handle.settled = true;
    _scheduleNotify();
  }

  void unregister(StartupSplashThumbnailHandle handle) {
    final removed = _handles.remove(handle);
    if (removed && _isTracking) {
      _scheduleNotify();
    }
  }

  void attachListener(VoidCallback listener) {
    if (!_isTracking) return;
    _onChanged = listener;
  }

  /// Collects currently visible mounted thumbnails intersecting the viewport,
  /// ordered top-to-bottom then left-to-right, deduplicated by resolved URL,
  /// capped at [maxTracked].
  List<({String url, bool settled})> _collectVisibleUniqueUrls() {
    final visibleEntries =
        <({double top, double left, String url, bool settled})>[];

    for (final handle in _handles) {
      final ctx = handle.contextGetter();
      if (!ctx.mounted) continue;
      final renderObject = ctx.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize) {
        continue;
      }
      final size = renderObject.size;
      if (size.width <= 0 || size.height <= 0) continue;
      final screenSize = MediaQuery.maybeSizeOf(ctx);
      if (screenSize == null ||
          screenSize.width <= 0 ||
          screenSize.height <= 0) {
        continue;
      }
      final topLeft = renderObject.localToGlobal(Offset.zero);
      final rect = topLeft & size;
      final viewport = Offset.zero & screenSize;
      if (!rect.overlaps(viewport)) continue;

      visibleEntries.add((
        top: rect.top,
        left: rect.left,
        url: handle.url,
        settled: handle.settled,
      ));
    }

    visibleEntries.sort((a, b) {
      final byTop = a.top.compareTo(b.top);
      if (byTop != 0) return byTop;
      return a.left.compareTo(b.left);
    });

    final settledByUrl = <String, bool>{};
    final orderedUrls = <String>[];
    for (final entry in visibleEntries) {
      final existing = settledByUrl[entry.url];
      if (existing != null) {
        if (entry.settled && !existing) {
          settledByUrl[entry.url] = true;
        }
        continue;
      }
      if (orderedUrls.length >= maxTracked) continue;
      orderedUrls.add(entry.url);
      settledByUrl[entry.url] = entry.settled;
    }

    return [
      for (final url in orderedUrls) (url: url, settled: settledByUrl[url]!),
    ];
  }

  bool get hasVisibleThumbnails => _collectVisibleUniqueUrls().isNotEmpty;

  bool get isThresholdMet {
    final visible = _collectVisibleUniqueUrls();
    if (visible.isEmpty) return true;
    final settledCount = visible.where((e) => e.settled).length;
    final requiredCount = (visible.length * readyRatio).ceil();
    return settledCount >= requiredCount;
  }

  void _scheduleNotify() {
    if (!_isTracking || _onChanged == null || _notifyScheduled) return;
    _notifyScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _notifyScheduled = false;
      final callback = _onChanged;
      if (!_isTracking || callback == null) return;
      callback();
    });
    binding.ensureVisualUpdate();
  }

  void stopTracking() {
    _isTracking = false;
    _handles.clear();
    _onChanged = null;
    _notifyScheduled = false;
  }
}

final startupSplashThumbnailTrackerProvider =
    Provider<StartupSplashThumbnailTracker>((ref) {
      final enabled = ref.read(startupSplashEnabledProvider);
      final tracker = StartupSplashThumbnailTracker(initiallyTracking: enabled);
      ref.onDispose(tracker.stopTracking);
      return tracker;
    });

/// Exposes [StartupSplashThumbnailTracker] to `YtmArtwork` without rebuilding
/// artwork widgets when splash state changes.
class StartupSplashThumbnailScope extends InheritedWidget {
  const StartupSplashThumbnailScope({
    super.key,
    required this.tracker,
    required super.child,
  });

  final StartupSplashThumbnailTracker tracker;

  static StartupSplashThumbnailTracker? maybeOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<StartupSplashThumbnailScope>()
        ?.tracker;
  }

  @override
  bool updateShouldNotify(covariant StartupSplashThumbnailScope oldWidget) =>
      oldWidget.tracker != tracker;
}

/// Tracks the initial remote page fetch inside `LibraryScreen`.
typedef LibraryInitialRemoteStatus = ({bool settled, bool loading});

class LibraryInitialRemoteStatusNotifier
    extends Notifier<LibraryInitialRemoteStatus> {
  @override
  LibraryInitialRemoteStatus build() => (settled: false, loading: false);

  void markLoading() {
    if (!state.loading) {
      state = (settled: state.settled, loading: true);
    }
  }

  void markSettled() {
    if (!state.settled || state.loading) {
      state = (settled: true, loading: false);
    }
  }

  void clearLoading() {
    if (state.loading) {
      state = (settled: state.settled, loading: false);
    }
  }
}

final libraryInitialRemoteStatusProvider =
    NotifierProvider<
      LibraryInitialRemoteStatusNotifier,
      LibraryInitialRemoteStatus
    >(LibraryInitialRemoteStatusNotifier.new);

/// Whether the configured startup tab can render its content (or error state).
///
/// Uses `hasValue || hasError` rather than `!isLoading` because Riverpod 3.x
/// retries failed `AsyncNotifier`s automatically (`AsyncLoading` with
/// `hasError == true`), ensuring failures still dismiss immediately.
final startupTabReadyProvider = Provider<bool>((ref) {
  final authReady = ref.watch(
    authControllerProvider.select((s) => !s.isLoading),
  );
  if (!authReady) return false;

  final startupTab = ref.watch(initialStartupTabProvider);
  switch (startupTab) {
    case StartupTab.home:
      final homeAsync = ref.watch(ytmHomeShelvesProvider);
      return homeAsync.hasValue || homeAsync.hasError;
    case StartupTab.search:
      final exploreAsync = ref.watch(ytmExploreShelvesProvider);
      return exploreAsync.hasValue || exploreAsync.hasError;
    case StartupTab.library:
      final signedIn = ref.watch(
        authControllerProvider.select((s) => s.isSignedIn),
      );
      if (!signedIn) return true;
      final accountLibraryAsync = ref.watch(ytmAccountLibraryProvider);
      final shelves = accountLibraryAsync.asData?.value;
      if (shelves != null && shelves.any((shelf) => shelf.items.isNotEmpty)) {
        return true;
      }
      final remoteStatus = ref.watch(libraryInitialRemoteStatusProvider);
      return (accountLibraryAsync.hasValue || accountLibraryAsync.hasError) &&
          remoteStatus.settled &&
          !remoteStatus.loading;
  }
});

/// One-shot cold-launch splash controller scoped to the root [ProviderScope].
///
/// Once dismissed, warm resumes and widget rebuilds never re-show the splash.
class StartupSplashController extends Notifier<StartupSplashPhase> {
  late StartupSplashThumbnailTracker _tracker;
  Timer? _timeoutTimer;
  Timer? _thumbnailTimeoutTimer;
  Timer? _switchSettleTimer;
  ProviderSubscription<bool>? _readySubscription;
  bool _dataReady = false;
  bool _switchSettled = false;

  @override
  StartupSplashPhase build() {
    _tracker = ref.read(startupSplashThumbnailTrackerProvider);
    ref.onDispose(_cleanup);
    final enabled = ref.read(startupSplashEnabledProvider);
    if (!enabled) {
      _tracker.stopTracking();
      return StartupSplashPhase.dismissed;
    }

    final timeout = ref.read(startupSplashTimeoutProvider);
    _timeoutTimer = Timer(timeout, beginDismiss);

    if (ref.read(startupTabReadyProvider)) {
      _onDataReady();
    } else {
      _readySubscription = ref.listen<bool>(startupTabReadyProvider, (
        _,
        ready,
      ) {
        if (ready) {
          _onDataReady();
        }
      });
    }
    return StartupSplashPhase.active;
  }

  void _onDataReady() {
    if (_dataReady) return;
    _dataReady = true;
    _readySubscription?.close();
    _readySubscription = null;

    final thumbnailTimeout = ref.read(startupSplashThumbnailTimeoutProvider);
    _thumbnailTimeoutTimer = Timer(thumbnailTimeout, beginDismiss);
    _tracker.attachListener(_evaluateThumbnails);

    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) => _onFirstPostFrameAfterDataReady());
    binding.ensureVisualUpdate();
  }

  void _onFirstPostFrameAfterDataReady() {
    if (!ref.mounted || state != StartupSplashPhase.active) return;
    if (!_tracker.hasVisibleThumbnails) {
      beginDismiss();
      return;
    }
    final settleDelay = ref.read(startupSplashSwitchSettleProvider);
    if (settleDelay <= Duration.zero) {
      _switchSettled = true;
      _evaluateThumbnails();
      return;
    }
    _switchSettleTimer = Timer(settleDelay, () {
      if (!ref.mounted || state != StartupSplashPhase.active) return;
      _switchSettled = true;
      _evaluateThumbnails();
    });
  }

  void _evaluateThumbnails() {
    if (!ref.mounted ||
        state != StartupSplashPhase.active ||
        !_dataReady ||
        !_switchSettled) {
      return;
    }
    if (_tracker.isThresholdMet) {
      beginDismiss();
    }
  }

  void beginDismiss() {
    if (!ref.mounted || state != StartupSplashPhase.active) return;
    _cleanup();
    state = StartupSplashPhase.fadingOut;
  }

  void completeDismiss() {
    if (!ref.mounted || state == StartupSplashPhase.dismissed) return;
    _cleanup();
    state = StartupSplashPhase.dismissed;
  }

  void _cleanup() {
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    _thumbnailTimeoutTimer?.cancel();
    _thumbnailTimeoutTimer = null;
    _switchSettleTimer?.cancel();
    _switchSettleTimer = null;
    _readySubscription?.close();
    _readySubscription = null;
    _tracker.stopTracking();
  }
}

final startupSplashControllerProvider =
    NotifierProvider<StartupSplashController, StartupSplashPhase>(
      StartupSplashController.new,
    );

/// Full-screen cold-launch splash overlay with a centred app icon on the
/// current theme's scaffold background.
///
/// The OS-drawn launch screen before the first frame is always dark because it
/// cannot follow the in-app theme. The intro therefore starts from
/// [launchBackground] and moves to the theme background while the icon fades in.
class StartupSplashOverlay extends ConsumerStatefulWidget {
  const StartupSplashOverlay({super.key});

  static const double iconSize = 96.0;

  /// Background of the native launch screens. Keep in sync with the iOS
  /// `LaunchBackground` color set and Android `launch_background_color`.
  static const Color launchBackground = Color(0xFF030306);
  static const Duration fadeInDuration = AppMotion.medium;
  static const Duration fadeOutDuration = AppMotion.medium;

  @override
  ConsumerState<StartupSplashOverlay> createState() =>
      _StartupSplashOverlayState();
}

class _StartupSplashOverlayState extends ConsumerState<StartupSplashOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _introController;
  late final CurvedAnimation _introCurve;
  bool _introStarted = false;
  late final AnimationController _fadeController;
  late final CurvedAnimation _fadeCurve;
  late final Animation<double> _opacity;
  bool _fadeStarted = false;

  @override
  void initState() {
    super.initState();
    _introController = AnimationController(
      vsync: this,
      duration: StartupSplashOverlay.fadeInDuration,
    );
    _introCurve = CurvedAnimation(
      parent: _introController,
      curve: AppMotion.standard,
    );
    _fadeController = AnimationController(
      vsync: this,
      duration: StartupSplashOverlay.fadeOutDuration,
    );
    _fadeCurve = CurvedAnimation(
      parent: _fadeController,
      curve: AppMotion.exit,
    );
    _opacity = Tween<double>(begin: 1.0, end: 0.0).animate(_fadeCurve);
    _fadeController.addStatusListener(_onAnimationStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateIntro();
    if (!_fadeStarted &&
        ref.read(startupSplashControllerProvider) ==
            StartupSplashPhase.fadingOut) {
      _startFadeOut();
    }
  }

  /// Starts the one-shot intro, or completes it at once when motion is reduced
  /// or dismissal has already begun before the first frame.
  void _updateIntro() {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isActive =
        ref.read(startupSplashControllerProvider) == StartupSplashPhase.active;
    // Once dismissal begins, the intro stays frozen at its current value.
    if (_introStarted && !isActive) return;
    if (reduceMotion || !isActive) {
      _introController.value = 1.0;
    } else if (!_introStarted) {
      unawaited(_introController.forward());
    }
    _introStarted = true;
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      ref.read(startupSplashControllerProvider.notifier).completeDismiss();
    }
  }

  void _startFadeOut() {
    if (_fadeStarted || !mounted) return;
    _fadeStarted = true;
    _introController.stop();
    if (MediaQuery.disableAnimationsOf(context)) {
      _fadeController.value = 1.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(startupSplashControllerProvider.notifier).completeDismiss();
      });
      return;
    }
    unawaited(_fadeController.forward());
  }

  @override
  void dispose() {
    _introCurve.dispose();
    _introController.dispose();
    _fadeController.removeStatusListener(_onAnimationStatus);
    _fadeCurve.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<StartupSplashPhase>(startupSplashControllerProvider, (_, next) {
      if (next == StartupSplashPhase.fadingOut) {
        _startFadeOut();
      }
    });

    final phase = ref.watch(startupSplashControllerProvider);
    if (phase == StartupSplashPhase.dismissed) {
      return const SizedBox.shrink();
    }

    final isFadingOut = phase == StartupSplashPhase.fadingOut;
    final surface = context.kotoneTheme;

    return Positioned.fill(
      key: const Key('startup_splash_overlay'),
      child: IgnorePointer(
        ignoring: isFadingOut,
        child: BlockSemantics(
          blocking: !isFadingOut,
          child: FadeTransition(
            opacity: _opacity,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              child: Semantics(
                container: true,
                label: 'Kotone',
                child: ExcludeSemantics(
                  child: AnimatedBuilder(
                    animation: _introCurve,
                    builder: (context, child) => ColoredBox(
                      key: const Key('startup_splash_background'),
                      color: Color.lerp(
                        StartupSplashOverlay.launchBackground,
                        surface.scaffoldBg,
                        _introCurve.value,
                      )!,
                      child: child,
                    ),
                    child: Center(
                      child: FadeTransition(
                        key: const Key('startup_splash_icon_fade'),
                        opacity: _introCurve,
                        child: const AppIconBadge(
                          key: Key('startup_splash_icon'),
                          size: StartupSplashOverlay.iconSize,
                          semanticLabel: null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
