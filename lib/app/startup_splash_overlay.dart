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

/// Maximum time the splash screen may remain visible before force-opening.
final startupSplashTimeoutProvider = Provider<Duration>((ref) {
  return const Duration(seconds: 10);
});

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
  Timer? _timeoutTimer;
  ProviderSubscription<bool>? _readySubscription;

  @override
  StartupSplashPhase build() {
    ref.onDispose(_cleanup);
    final enabled = ref.read(startupSplashEnabledProvider);
    if (!enabled) {
      return StartupSplashPhase.dismissed;
    }
    if (ref.read(startupTabReadyProvider)) {
      return StartupSplashPhase.fadingOut;
    }
    final timeout = ref.read(startupSplashTimeoutProvider);
    _timeoutTimer = Timer(timeout, beginDismiss);
    _readySubscription = ref.listen<bool>(startupTabReadyProvider, (_, ready) {
      if (ready) {
        beginDismiss();
      }
    });
    return StartupSplashPhase.active;
  }

  void beginDismiss() {
    if (state != StartupSplashPhase.active) return;
    _cleanup();
    state = StartupSplashPhase.fadingOut;
  }

  void completeDismiss() {
    if (state == StartupSplashPhase.dismissed) return;
    _cleanup();
    state = StartupSplashPhase.dismissed;
  }

  void _cleanup() {
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    _readySubscription?.close();
    _readySubscription = null;
  }
}

final startupSplashControllerProvider =
    NotifierProvider<StartupSplashController, StartupSplashPhase>(
      StartupSplashController.new,
    );

/// Full-screen cold-launch splash overlay with a centred app icon on the
/// current theme's scaffold background.
class StartupSplashOverlay extends ConsumerStatefulWidget {
  const StartupSplashOverlay({super.key});

  static const double iconSize = 96.0;
  static const Duration fadeOutDuration = AppMotion.medium;

  @override
  ConsumerState<StartupSplashOverlay> createState() =>
      _StartupSplashOverlayState();
}

class _StartupSplashOverlayState extends ConsumerState<StartupSplashOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fadeController;
  late final CurvedAnimation _fadeCurve;
  late final Animation<double> _opacity;
  bool _fadeStarted = false;

  @override
  void initState() {
    super.initState();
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
    if (!_fadeStarted &&
        ref.read(startupSplashControllerProvider) ==
            StartupSplashPhase.fadingOut) {
      _startFadeOut();
    }
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      ref.read(startupSplashControllerProvider.notifier).completeDismiss();
    }
  }

  void _startFadeOut() {
    if (_fadeStarted || !mounted) return;
    _fadeStarted = true;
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
                  child: ColoredBox(
                    key: const Key('startup_splash_background'),
                    color: surface.scaffoldBg,
                    child: const Center(
                      child: AppIconBadge(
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
    );
  }
}
