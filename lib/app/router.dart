import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform/tv_platform.dart';
import '../core/platform/web_location.dart';
import '../core/platform/web_runtime.dart';
import '../features/auth/presentation/screens/ytm_webview_login_screen.dart';
import '../features/lyrics/presentation/providers/lyrics_providers.dart';
import '../features/lyrics/presentation/screens/lyrics_playground_screen.dart';
import '../features/player/presentation/widgets/player_overlay_host.dart';
import '../features/settings/presentation/providers/general_settings_provider.dart';
import '../features/settings/presentation/sheet/account_sheet.dart';
import '../features/settings/presentation/sheet/sheet_route.dart';
import '../features/tv/presentation/widgets/tv_back_coordinator.dart';
import '../features/ytm/presentation/screens/library_screen.dart';
import '../features/ytm/presentation/screens/ytm_collection_screen.dart';
import '../features/ytm/domain/ytm_models.dart';
import '../features/ytm/domain/ytm_web_link.dart';
import '../features/ytm/presentation/screens/ytm_artist_screen.dart';
import '../features/ytm/presentation/screens/ytm_episode_screen.dart';
import '../features/ytm/presentation/screens/ytm_podcast_show_screen.dart';
import '../l10n/app_l10n.dart';
import 'app_layout.dart';
import 'app_shell.dart';
import 'app_theme.dart';
import 'web_app_install_prompt.dart';
import '../features/settings/presentation/providers/appearance_provider.dart';

/// ルートナビゲータのキー。アップデートポップアップなど、
/// 画面遷移に依らず最前面へ出す表示で使う。
final rootNavigatorKeyProvider = Provider<GlobalKey<NavigatorState>>((ref) {
  return GlobalKey<NavigatorState>(debugLabel: 'rootNav');
});

/// ShellRoute 側ナビゲータのキー。TV の Back 一元調停でサブ画面や
/// シェル側モーダル（ワイドのステーションコメント等）を pop するために使う。
final shellNavigatorKeyProvider = Provider<GlobalKey<NavigatorState>>((ref) {
  return GlobalKey<NavigatorState>(debugLabel: 'shellNav');
});

/// アプリ全体の [GoRouter] 設定プロバイダ。
final appRouterProvider = Provider<GoRouter>((ref) {
  final rootNavigatorKey = ref.watch(rootNavigatorKeyProvider);
  final shellNavigatorKey = ref.watch(shellNavigatorKeyProvider);
  final isTvMode = ref.watch(isTvModeProvider);
  final hasIncomingWebLink =
      isWebRuntime &&
      parseYtmWebLink(ref.read(webLocationBridgeProvider).currentUri())
          is! YtmWebLinkNone;
  final initialLocation = hasIncomingWebLink
      ? '/home'
      : (isTvMode ? '/station' : ref.read(initialStartupTabProvider).routePath);

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialLocation,
    observers: [_KeyboardDismissNavigatorObserver(isTvMode: isTvMode)],
    routes: [
      ShellRoute(
        navigatorKey: shellNavigatorKey,
        observers: [
          MaterialApp.createMaterialHeroController(),
          _KeyboardDismissNavigatorObserver(isTvMode: isTvMode),
        ],
        builder: (context, state, child) {
          // アカウントシートが開いている間、プレイヤーを含むアプリ全体を奥へ縮める。
          // 横画面レイアウトがオフで向きを固定できない横長画面では、
          // ナビ・ミニプレイヤー・全画面プレイヤーを含む全体を中央寄せする
          return _CenteredPortraitHost(
            child: SheetBackdropScaler(
              child: TvBackHost(
                child: PlayerOverlayHost(
                  location: state.uri.path,
                  routeExtra: state.extra,
                  child: child,
                ),
              ),
            ),
          );
        },
        routes: [
          // ステーションページ（ホームの左隣。下のタブには置かない）。
          GoRoute(
            path: '/station',
            pageBuilder: (context, state) =>
                _buildMainTabsPage(AppShell.stationTabIndex),
          ),
          GoRoute(
            path: '/home',
            pageBuilder: (context, state) => _buildMainTabsPage(0),
          ),
          GoRoute(
            path: '/search',
            pageBuilder: (context, state) => _buildMainTabsPage(1),
          ),
          GoRoute(
            path: '/library',
            pageBuilder: (context, state) => _buildMainTabsPage(2),
          ),
          GoRoute(
            path: '/browse',
            pageBuilder: (context, state) {
              final args = state.extra is YtmCollectionRouteArgs
                  ? state.extra as YtmCollectionRouteArgs
                  : YtmCollectionRouteArgs(
                      title: context.l10n.collectionFallbackTitle,
                      browseId: '',
                    );
              return CupertinoPage<void>(
                key: state.pageKey,
                child: YtmCollectionScreen(args: args),
              );
            },
          ),
          GoRoute(
            path: '/artist',
            pageBuilder: (context, state) {
              final args = state.extra is YtmArtistRouteArgs
                  ? state.extra as YtmArtistRouteArgs
                  : YtmArtistRouteArgs(
                      browseId: '',
                      name: context.l10n.artistFallbackTitle,
                    );
              return CupertinoPage<void>(
                key: state.pageKey,
                child: YtmArtistScreen(args: args),
              );
            },
          ),
          GoRoute(
            path: '/episode',
            pageBuilder: (context, state) => CupertinoPage<void>(
              key: state.pageKey,
              child: YtmEpisodeScreen(
                track: state.extra is YtmTrack
                    ? state.extra! as YtmTrack
                    : const YtmTrack(videoId: '', title: '', artist: ''),
              ),
            ),
          ),
          GoRoute(
            path: '/podcast',
            pageBuilder: (context, state) => CupertinoPage<void>(
              key: state.pageKey,
              child: YtmPodcastShowScreen(
                args: state.extra is YtmPodcastShowRouteArgs
                    ? state.extra! as YtmPodcastShowRouteArgs
                    : YtmPodcastShowRouteArgs(
                        title: context.l10n.podcastFallbackTitle,
                        browseId: '',
                      ),
              ),
            ),
          ),
          GoRoute(
            path: LibraryHistoryScreen.routePath,
            redirect: (_, _) => isWebRuntime ? '/library' : null,
            pageBuilder: (context, state) => CupertinoPage<void>(
              key: state.pageKey,
              child: const LibraryHistoryScreen(),
            ),
          ),
          GoRoute(
            path: '/playground',
            pageBuilder: (context, state) => CupertinoPage<void>(
              key: state.pageKey,
              child: const _PlaygroundRouteScreen(),
            ),
          ),
          // 旧設定画面へのリンク用。ホームへ置き換えてから設定シートを開く
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: const _SettingsSheetLauncher(),
            ),
          ),
        ],
      ),
      GoRoute(path: '/explore', redirect: (_, _) => '/search'),
      GoRoute(path: '/player', redirect: (_, _) => '/home'),
      GoRoute(
        path: '/auth/login',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => isWebRuntime
            ? NoTransitionPage<void>(
                key: state.pageKey,
                child: const _WebAuthLoginRedirect(),
              )
            : CupertinoPage<void>(
                key: state.pageKey,
                fullscreenDialog: true,
                child: const YtmWebViewLoginScreen(),
              ),
      ),
    ],
  );

  ref.onDispose(router.dispose);
  return router;
});

Page<void> _buildMainTabsPage(int targetTabIndex) {
  return CustomTransitionPage<void>(
    key: const ValueKey('main_tabs_page'),
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    child: AppShell(targetTabIndex: targetTabIndex),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return CupertinoPageTransition(
        primaryRouteAnimation: kAlwaysCompleteAnimation,
        secondaryRouteAnimation: secondaryAnimation,
        linearTransition: ModalRoute.of(context)?.popGestureInProgress ?? false,
        child: child,
      );
    },
  );
}

/// `/settings` を開いたとき、最初のフレームの後にホームへ置き換えて設定シートを開く。
/// `redirect` の中で状態を変えないため、ここで行う。
class _SettingsSheetLauncher extends ConsumerStatefulWidget {
  const _SettingsSheetLauncher();

  @override
  ConsumerState<_SettingsSheetLauncher> createState() =>
      _SettingsSheetLauncherState();
}

class _SettingsSheetLauncherState
    extends ConsumerState<_SettingsSheetLauncher> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rootContext = ref.read(rootNavigatorKeyProvider).currentContext;
      GoRouter.of(context).go('/home');
      if (rootContext != null && rootContext.mounted) {
        showAccountSheet(rootContext, openSettings: true);
      }
    });
  }

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: context.kotoneTheme.scaffoldBg);
}

/// On web, `/auth/login` never reaches the manual cookie form: it navigates to
/// `/home` and opens the app-install dialog on the next frame once `/home` is
/// committed to the root navigator.
class _WebAuthLoginRedirect extends ConsumerStatefulWidget {
  const _WebAuthLoginRedirect();

  @override
  ConsumerState<_WebAuthLoginRedirect> createState() =>
      _WebAuthLoginRedirectState();
}

class _WebAuthLoginRedirectState extends ConsumerState<_WebAuthLoginRedirect> {
  @override
  void initState() {
    super.initState();
    final rootNavigatorKey = ref.read(rootNavigatorKeyProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      GoRouter.of(context).go('/home');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final rootContext = rootNavigatorKey.currentContext;
        if (rootContext != null && rootContext.mounted) {
          unawaited(showWebAppInstallDialog(rootContext));
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: context.kotoneTheme.scaffoldBg);
}

class _KeyboardDismissNavigatorObserver extends NavigatorObserver {
  _KeyboardDismissNavigatorObserver({required this.isTvMode});

  final bool isTvMode;

  void _unfocus() {
    if (isTvMode) return;
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _unfocus();
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _unfocus();
    super.didPop(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _unfocus();
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }
}

class _PlaygroundRouteScreen extends ConsumerWidget {
  const _PlaygroundRouteScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(appAccentColorProvider);
    final darkTheme = buildYtmDarkTheme(accent: accent);
    final darkSurface = KotoneSurfaceTheme.dark(accent);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: darkSurface.systemUiOverlayStyle,
      child: Theme(
        data: darkTheme,
        child: Scaffold(
          appBar: AppBar(title: Text(context.l10n.playgroundTitle)),
          body: const LyricsPlaygroundScreen(),
        ),
      ),
    );
  }
}

/// 横画面レイアウトがオフで、向きを固定できない環境（Web・デスクトップの窓・
/// iPad の分割表示）で横長になったとき、縦レイアウトを最大幅 600dp で
/// 中央に置く。左右の余白は背景色で埋める。
class _CenteredPortraitHost extends ConsumerStatefulWidget {
  const _CenteredPortraitHost({required this.child});

  final Widget child;

  @override
  ConsumerState<_CenteredPortraitHost> createState() =>
      _CenteredPortraitHostState();
}

class _CenteredPortraitHostState extends ConsumerState<_CenteredPortraitHost> {
  bool _wasCentered = false;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(lyricsSettingsProvider);
    final isTvMode = ref.watch(isTvModeProvider);
    final windowSize = MediaQuery.sizeOf(context);
    final shouldCenter = AppLayout.shouldCenterPortrait(
      windowSize: windowSize,
      settings: settings,
      canLockOrientation: AppLayout.canLockOrientation(windowSize: windowSize),
      forceLandscape: isTvMode,
    );
    final targetWidth = shouldCenter
        ? AppLayout.centeredPortraitMaxWidth
        : windowSize.width;
    // 中央寄せの出入りだけアニメーションし、窓のリサイズには即追従する
    final animate = shouldCenter || _wasCentered;
    if (_wasCentered != shouldCenter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _wasCentered = shouldCenter;
      });
    }
    return ColoredBox(
      color: context.kotoneTheme.scaffoldBg,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: targetWidth),
        duration: animate ? const Duration(milliseconds: 240) : Duration.zero,
        curve: Curves.easeOutCubic,
        builder: (context, maxWidth, child) {
          return Center(
            child: ConstrainedBox(
              key: const Key('centered_portrait_container'),
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}
