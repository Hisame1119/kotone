import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/router.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/web_location.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../station/presentation/controllers/station_controller.dart';
import '../../domain/ytm_models.dart';
import '../../domain/ytm_web_link.dart';
import '../providers/ytm_providers.dart';
import 'ytm_browse_sheet.dart';

/// Page-load one-shot guard so an incoming web link is handled at most once
/// per page load, even if widgets rebuild or remount.
bool _handledForPageLoad = false;

/// Resets the page-load guard between unit/widget tests.
@visibleForTesting
void resetWebLinkLaunchGuardForTest() {
  _handledForPageLoad = false;
}

/// Finds [videoId] in [watchNext], checking both primary queue items and
/// counterpart pairs (`counterpartsByPrimaryId`), and returns the matched track
/// together with the queue aligned so [playTrack] can locate it directly.
({YtmTrack track, List<YtmTrack> queue})? matchWatchNextTrackForLink(
  YtmWatchNextResult watchNext,
  String videoId, {
  required bool useQueue,
}) {
  if (watchNext.queue.isEmpty) return null;

  for (final item in watchNext.queue) {
    if (item.videoId == videoId) {
      return (track: item, queue: useQueue ? watchNext.queue : [item]);
    }
  }

  for (final pair in watchNext.counterpartsByPrimaryId.values) {
    if (pair.counterpart.videoId == videoId) {
      final matched = pair.counterpart;
      if (!useQueue) {
        return (track: matched, queue: [matched]);
      }
      final alignedQueue = [
        for (final item in watchNext.queue)
          if (item.videoId == pair.primaryVideoId) matched else item,
      ];
      return (track: matched, queue: alignedQueue);
    }
  }

  return null;
}

/// Handles incoming YouTube / YouTube Music links on the web edition when the
/// visitor replaced only the domain with the web edition's host.
///
/// Runs at most once per page load on [isWebRuntime], normalizes the browser
/// address bar via [WebLocationBridge.replacePathWithHash] while preserving
/// Flutter's `history.state`, and discards late async results if the user
/// navigated or started playback in the meantime.
class WebLinkLaunchHost extends ConsumerStatefulWidget {
  const WebLinkLaunchHost({
    required this.child,
    this.navigatorContextResolver,
    super.key,
  });

  final Widget child;

  @visibleForTesting
  final BuildContext? Function()? navigatorContextResolver;

  @override
  ConsumerState<WebLinkLaunchHost> createState() => _WebLinkLaunchHostState();
}

class _WebLinkLaunchHostState extends ConsumerState<WebLinkLaunchHost> {
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    if (!isWebRuntime || _handledForPageLoad) return;
    final bridge = ref.read(webLocationBridgeProvider);
    final parsed = parseYtmWebLink(bridge.currentUri());
    _handledForPageLoad = true;
    if (parsed is YtmWebLinkNone) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_dispatch(parsed, bridge));
    });
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    super.dispose();
  }

  BuildContext? _resolveNavContext() =>
      widget.navigatorContextResolver?.call() ??
      ref.read(shellNavigatorKeyProvider).currentContext ??
      ref.read(rootNavigatorKeyProvider).currentContext;

  Future<void> _dispatch(
    YtmWebLinkParseResult parsed,
    WebLocationBridge bridge,
  ) async {
    bridge.replacePathWithHash('/home');
    if (parsed is YtmWebLinkUnsupported) {
      DeviceLog.write('web-link', 'unsupported');
      return;
    }
    if (parsed is! YtmWebLinkMatched) return;

    final target = parsed.target;
    final navContext = _resolveNavContext();
    if (navContext == null || !navContext.mounted) return;

    switch (target) {
      case YtmWebLinkArtist():
        DeviceLog.write('web-link', 'open kind=artist');
        await showYtmArtist(
          navContext,
          browseId: target.browseId,
          name: navContext.l10n.artistFallbackTitle,
        );
      case YtmWebLinkCollection():
        DeviceLog.write('web-link', 'open kind=collection');
        await showYtmBrowseSheet(
          navContext,
          title: navContext.l10n.collectionFallbackTitle,
          browseId: target.browseId,
          itemType: target.itemType,
        );
      case YtmWebLinkPodcastShow():
        DeviceLog.write('web-link', 'open kind=podcast_show');
        await showYtmBrowseSheet(
          navContext,
          title: navContext.l10n.podcastFallbackTitle,
          browseId: target.browseId,
          isPodcastShow: true,
        );
      case YtmWebLinkPodcastEpisode():
        DeviceLog.write('web-link', 'open kind=podcast_episode');
        await showYtmEpisode(
          navContext,
          YtmTrack(
            videoId: target.videoId,
            title: navContext.l10n.podcastFallbackTitle,
            artist: '',
            episodeBrowseId: target.episodeBrowseId,
          ),
        );
      case YtmWebLinkResolve():
        await _openResolvedTarget(navContext, target);
      case YtmWebLinkSong():
        await _openSongTarget(navContext, target);
    }
  }

  ({
    String routeUri,
    int matchCount,
    String lastLocation,
    String? trackId,
    bool isPlaying,
    String? stationId,
    bool stationActive,
  })
  _captureUserSnapshot() {
    final router = ref.read(appRouterProvider);
    final config = router.routerDelegate.currentConfiguration;
    final player = ref.read(playerControllerProvider);
    final station = ref.read(stationControllerProvider);
    return (
      routeUri: config.uri.toString(),
      matchCount: config.matches.length,
      lastLocation: config.matches.isEmpty ? '' : config.last.matchedLocation,
      trackId: player.currentTrack?.videoId,
      isPlaying: player.isPlaying,
      stationId: station.loadedVideoId,
      stationActive: station.isActive,
    );
  }

  bool _isSuperseded(
    ({
      String routeUri,
      int matchCount,
      String lastLocation,
      String? trackId,
      bool isPlaying,
      String? stationId,
      bool stationActive,
    })
    snapshot,
  ) {
    if (!mounted) return true;
    final router = ref.read(appRouterProvider);
    final config = router.routerDelegate.currentConfiguration;
    final currentLast = config.matches.isEmpty
        ? ''
        : config.last.matchedLocation;
    if (config.uri.toString() != snapshot.routeUri ||
        config.matches.length != snapshot.matchCount ||
        currentLast != snapshot.lastLocation) {
      return true;
    }
    final player = ref.read(playerControllerProvider);
    if (player.currentTrack?.videoId != snapshot.trackId ||
        player.isPlaying != snapshot.isPlaying) {
      return true;
    }
    final station = ref.read(stationControllerProvider);
    if (station.loadedVideoId != snapshot.stationId ||
        station.isActive != snapshot.stationActive) {
      return true;
    }
    return false;
  }

  Future<void> _openResolvedTarget(
    BuildContext navContext,
    YtmWebLinkResolve target,
  ) async {
    final api = ref.read(ytmUrlResolveApiProvider);
    final presenter = AppMessagePresenter.of(navContext);
    if (api == null) {
      DeviceLog.write('web-link', 'resolve unavailable');
      presenter.show(
        navContext.l10n.menuNavigateNotFound,
        severity: AppMessageSeverity.info,
      );
      return;
    }

    final snapshot = _captureUserSnapshot();
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    final loading = presenter.show(
      navContext.l10n.menuNavigateResolving,
      severity: AppMessageSeverity.info,
      duration: const Duration(seconds: 10),
      snackBarKey: const Key('web_link_resolving_snackbar'),
    );
    try {
      final resolved = await api.resolveUrl(
        target.resolveUri,
        cancelToken: cancelToken,
      );
      if (cancelToken.isCancelled || _isSuperseded(snapshot)) {
        DeviceLog.write('web-link', 'resolve superseded');
        return;
      }
      final currentContext = _resolveNavContext();
      if (currentContext == null || !currentContext.mounted) return;
      final currentPresenter = AppMessagePresenter.of(currentContext);
      if (resolved == null) {
        DeviceLog.write('web-link', 'resolve not_found');
        currentPresenter.show(
          currentContext.l10n.menuNavigateNotFound,
          severity: AppMessageSeverity.info,
        );
        return;
      }

      final id = resolved.browseId;
      switch (target.kind) {
        case YtmWebLinkResolveKind.handle:
          if (id.startsWith('UC') || id.startsWith('MPLAUC')) {
            DeviceLog.write('web-link', 'open kind=handle_artist');
            await showYtmArtist(
              currentContext,
              browseId: id,
              name: currentContext.l10n.artistFallbackTitle,
            );
            return;
          }
        case YtmWebLinkResolveKind.albumPlaylist:
          if (id.startsWith('MPRE')) {
            DeviceLog.write('web-link', 'open kind=album_resolved');
            await showYtmBrowseSheet(
              currentContext,
              title: currentContext.l10n.collectionFallbackTitle,
              browseId: id,
              browseParams: resolved.browseParams,
              itemType: YtmItemType.album,
            );
            return;
          }
          if (id.startsWith('VL')) {
            DeviceLog.write('web-link', 'open kind=album_playlist_fallback');
            await showYtmBrowseSheet(
              currentContext,
              title: currentContext.l10n.collectionFallbackTitle,
              browseId: id,
              browseParams: resolved.browseParams,
              itemType: YtmItemType.playlist,
            );
            return;
          }
      }

      DeviceLog.write('web-link', 'resolve unexpected_target');
      currentPresenter.show(
        currentContext.l10n.menuNavigateNotFound,
        severity: AppMessageSeverity.info,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || _isSuperseded(snapshot)) return;
      DeviceLog.write('web-link', 'resolve failed kind=${e.runtimeType}');
      final currentContext = _resolveNavContext();
      if (currentContext != null && currentContext.mounted) {
        AppMessagePresenter.of(currentContext).show(
          currentContext.l10n.menuNavigateNotFound,
          severity: AppMessageSeverity.info,
        );
      }
    } catch (e) {
      if (_isSuperseded(snapshot)) return;
      DeviceLog.write('web-link', 'resolve failed kind=${e.runtimeType}');
      final currentContext = _resolveNavContext();
      if (currentContext != null && currentContext.mounted) {
        AppMessagePresenter.of(currentContext).show(
          currentContext.l10n.menuNavigateNotFound,
          severity: AppMessageSeverity.info,
        );
      }
    } finally {
      closeAppMessageController(loading);
    }
  }

  Future<void> _openSongTarget(
    BuildContext navContext,
    YtmWebLinkSong target,
  ) async {
    final snapshot = _captureUserSnapshot();
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    final presenter = AppMessagePresenter.of(navContext);
    final loading = presenter.show(
      navContext.l10n.menuNavigateResolving,
      severity: AppMessageSeverity.info,
      duration: const Duration(seconds: 10),
      snackBarKey: const Key('web_link_resolving_snackbar'),
    );

    try {
      final api = ref.read(ytmInnerTubeClientProvider);
      ({YtmTrack track, List<YtmTrack> queue})? matched;

      if (target.playlistId != null) {
        try {
          final withList = await api.fetchWatchNext(
            target.videoId,
            playlistId: target.playlistId,
            cancelToken: cancelToken,
          );
          matched = matchWatchNextTrackForLink(
            withList,
            target.videoId,
            useQueue: true,
          );
        } on DioException catch (e) {
          if (e.type == DioExceptionType.cancel) rethrow;
          matched = null;
        } catch (_) {
          matched = null;
        }
      }

      if (matched == null && !cancelToken.isCancelled) {
        final single = await api.fetchWatchNext(
          target.videoId,
          cancelToken: cancelToken,
        );
        matched = matchWatchNextTrackForLink(
          single,
          target.videoId,
          useQueue: false,
        );
      }

      if (cancelToken.isCancelled || _isSuperseded(snapshot)) {
        DeviceLog.write('web-link', 'song superseded');
        return;
      }

      final currentContext = _resolveNavContext();
      if (currentContext == null || !currentContext.mounted) return;
      final currentPresenter = AppMessagePresenter.of(currentContext);

      if (matched == null || !matched.track.isPlayable) {
        DeviceLog.write('web-link', 'song not_found');
        currentPresenter.show(
          currentContext.l10n.menuNavigateNotFound,
          severity: AppMessageSeverity.info,
        );
        return;
      }

      final track = matched.track;
      if (track.isLiveStream) {
        DeviceLog.write('web-link', 'open kind=live_station');
        unawaited(
          ref
              .read(playerControllerProvider.notifier)
              .playTrack(track, routeLiveToStation: true),
        );
        return;
      }

      DeviceLog.write(
        'web-link',
        'open kind=song queue=${matched.queue.length} hasStart=${target.startSeconds > 0}',
      );
      unawaited(
        ref
            .read(playerControllerProvider.notifier)
            .playTrack(
              track,
              queue: matched.queue,
              startPositionMs: target.startSeconds * 1000,
            ),
      );
      ref.read(playerOverlayControllerProvider).expand();
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || _isSuperseded(snapshot)) return;
      DeviceLog.write('web-link', 'song failed kind=${e.runtimeType}');
      final currentContext = _resolveNavContext();
      if (currentContext != null && currentContext.mounted) {
        AppMessagePresenter.of(currentContext).show(
          currentContext.l10n.menuNavigateNotFound,
          severity: AppMessageSeverity.info,
        );
      }
    } catch (e) {
      if (_isSuperseded(snapshot)) return;
      DeviceLog.write('web-link', 'song failed kind=${e.runtimeType}');
      final currentContext = _resolveNavContext();
      if (currentContext != null && currentContext.mounted) {
        AppMessagePresenter.of(currentContext).show(
          currentContext.l10n.menuNavigateNotFound,
          severity: AppMessageSeverity.info,
        );
      }
    } finally {
      closeAppMessageController(loading);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
