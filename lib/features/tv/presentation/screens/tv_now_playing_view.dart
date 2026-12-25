import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';
import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../lyrics/presentation/widgets/ambient_background.dart';
import '../../../lyrics/presentation/widgets/lyrics_view.dart';
import '../../../player/domain/player_models.dart';
import '../../../player/presentation/providers/playback_owner_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../player/presentation/widgets/auto_scroll_text.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../station/domain/station_models.dart';
import '../../../station/presentation/controllers/station_controller.dart';
import '../../../station/presentation/widgets/station_live_badge.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../widgets/tv_focusable.dart';
import '../widgets/tv_unison_attribution_bar.dart';

/// Google TV Now Playing view supporting both live stations (with explicit
/// previous/play-pause/next buttons) and song playback with a 10-foot 2-pane
/// synchronized lyrics view + fullscreen lyrics toggle.
class TvNowPlayingView extends ConsumerStatefulWidget {
  const TvNowPlayingView({
    super.key,
    required this.lyricsFullscreen,
    required this.onLyricsFullscreenChanged,
    required this.onGoToStations,
    required this.onGoToHome,
  });

  final bool lyricsFullscreen;
  final ValueChanged<bool> onLyricsFullscreenChanged;
  final VoidCallback onGoToStations;
  final VoidCallback onGoToHome;

  @override
  ConsumerState<TvNowPlayingView> createState() => _TvNowPlayingViewState();
}

class _TvNowPlayingViewState extends ConsumerState<TvNowPlayingView>
    with WidgetsBindingObserver {
  static const List<Color> _defaultPalette = [
    Color(0xFF1A1B2E),
    Color(0xFF121320),
    Color(0xFF0A0B12),
  ];

  Timer? _positionSyncTimer;
  PlayerPositionNotifier? _positionNotifier;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _configurePositionSync();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_appResumed == resumed) return;
    _appResumed = resumed;
    _configurePositionSync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _positionSyncTimer?.cancel();
    _positionSyncTimer = null;
    if (_positionNotifier != null) {
      _positionNotifier!.minInterval = PositionSyncPolicy.miniInterval;
    }
    super.dispose();
  }

  void _configurePositionSync() {
    _positionSyncTimer?.cancel();
    _positionSyncTimer = null;
    if (!mounted) return;
    final lowPower = ref.read(effectiveLowPowerProvider);
    final interval = PositionSyncPolicy.intervalFor(
      lyricsVisible: true,
      fullPlayerVisible: true,
      lowPowerMode: lowPower,
    );
    final notifier = ref.read(playerPositionNotifierProvider);
    _positionNotifier = notifier;
    notifier.minInterval = interval;

    if (!_appResumed) return;
    final owner = ref.read(playbackOwnerProvider);
    final isPlaying = ref.read(playerControllerProvider).isPlaying;
    if (owner != PlaybackOwner.song || !isPlaying) return;

    final backend = ref.read(audioBackendProvider);
    _positionSyncTimer = Timer.periodic(interval, (_) {
      if (!mounted || !_appResumed) return;
      final state = ref.read(playerControllerProvider);
      if (ref.read(playbackOwnerProvider) != PlaybackOwner.song ||
          !state.isPlaying) {
        return;
      }
      notifier.update(backend.currentPositionMs);
    });
  }

  String _formatDuration(int ms) {
    final totalSeconds = (ms / 1000).floor().clamp(0, 359999);
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(playbackOwnerProvider);
    final stationState = ref.watch(stationControllerProvider);
    final playerState = ref.watch(playerControllerProvider);
    final lowPower = ref.watch(effectiveLowPowerProvider);

    ref.listen<bool>(
      playerControllerProvider.select((s) => s.isPlaying),
      (_, _) => _configurePositionSync(),
    );
    ref.listen<PlaybackOwner>(
      playbackOwnerProvider,
      (_, _) => _configurePositionSync(),
    );
    ref.listen<bool>(
      effectiveLowPowerProvider,
      (_, _) => _configurePositionSync(),
    );

    final bool showStation =
        owner == PlaybackOwner.station &&
        (stationState.isActive || stationState.current != null);
    final YtmTrack? activeTrack = showStation
        ? (stationState.loadedTrack ?? stationState.current)
        : playerState.currentTrack;

    final artworkProvider = activeTrack == null
        ? null
        : resolveArtworkImageProvider(activeTrack.artworkUrl, targetSize: 360);
    final isPlaying = showStation
        ? stationState.isPlaying
        : playerState.isPlaying;

    return ClipRRect(
      key: const Key('tv_now_playing_view'),
      borderRadius: BorderRadius.circular(20),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: AmbientBackgroundWidget(
              palette: _defaultPalette,
              artworkProvider: artworkProvider,
              lowPowerMode: lowPower,
              paused: !isPlaying,
            ),
          ),
          Positioned.fill(
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
          ),
          Padding(
            padding: const EdgeInsets.all(24),
            child: showStation
                ? _buildStationPlayer(context, stationState, lowPower)
                : playerState.currentTrack != null
                ? _buildSongPlayer(context, playerState, lowPower)
                : _buildEmptyPlayer(context),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyPlayer(BuildContext context) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.music_note_rounded, size: 60, color: surface.fg(0.45)),
          const SizedBox(height: 16),
          Text(
            l10n.playerNothingPlaying,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 19, color: surface.fg(0.82)),
          ),
          const SizedBox(height: 22),
          Wrap(
            spacing: 14,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              TvActionButton(
                autofocus: true,
                primary: true,
                icon: Icons.radio_rounded,
                label: l10n.stationTitle,
                onPressed: widget.onGoToStations,
              ),
              TvActionButton(
                icon: Icons.home_rounded,
                label: l10n.navHome,
                onPressed: widget.onGoToHome,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStationPlayer(
    BuildContext context,
    StationState stationState,
    bool lowPower,
  ) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final controller = ref.read(stationControllerProvider.notifier);
    final track = stationState.loadedTrack ?? stationState.current;
    final canPrev = stationState.index > 0;
    final canNext = stationState.index < stationState.items.length - 1;
    final positionLabel = stationState.items.isNotEmpty
        ? '${stationState.index + 1} / ${stationState.items.length}'
        : '';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: SingleChildScrollView(
          child: Column(
            key: const Key('tv_station_now_playing'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      YtmArtwork(
                        artworkUrl: track?.artworkUrl,
                        size: 544,
                        borderRadius: BorderRadius.circular(18),
                        fallbackIcon: Icons.radio_rounded,
                      ),
                      const PositionedDirectional(
                        top: 14,
                        start: 14,
                        child: StationLiveBadge(),
                      ),
                      if (positionLabel.isNotEmpty)
                        PositionedDirectional(
                          top: 14,
                          end: 14,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                positionLabel,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              AutoScrollText(
                text: track?.title ?? l10n.stationTitle,
                textAlign: TextAlign.center,
                lowPowerMode: lowPower,
                paused: stationState.status == StationPlaybackStatus.paused,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: surface.foreground,
                ),
              ),
              if (track != null && track.artist.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, color: surface.fg(0.75)),
                ),
              ],
              if (stationState.status == StationPlaybackStatus.loading) ...[
                const SizedBox(height: 12),
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ],
              if (stationState.errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  l10n.resolveAppMessage(stationState.errorMessage!),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: surface.errorColor),
                ),
              ],
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  TvActionButton(
                    key: const Key('tv_station_prev_btn'),
                    icon: Icons.skip_previous_rounded,
                    label: l10n.tvStationPrevious,
                    onPressed: canPrev ? () => controller.skip(-1) : null,
                  ),
                  TvActionButton(
                    key: const Key('tv_station_play_pause_btn'),
                    autofocus: true,
                    primary: true,
                    icon: stationState.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    label: stationState.isPlaying
                        ? l10n.commonPause
                        : l10n.commonPlay,
                    onPressed: () => unawaited(controller.togglePlayPause()),
                  ),
                  TvActionButton(
                    key: const Key('tv_station_next_btn'),
                    icon: Icons.skip_next_rounded,
                    label: l10n.tvStationNext,
                    onPressed: canNext ? () => controller.skip(1) : null,
                  ),
                  TvActionButton(
                    key: const Key('tv_station_list_btn'),
                    icon: Icons.grid_view_rounded,
                    label: l10n.tvBackToStations,
                    onPressed: widget.onGoToStations,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSongPlayer(
    BuildContext context,
    PlayerQueueState playerState,
    bool lowPower,
  ) {
    final settings = ref.watch(lyricsSettingsProvider);
    final settingsNotifier = ref.read(lyricsSettingsProvider.notifier);
    final controller = ref.read(playerControllerProvider.notifier);
    final positionNotifier = ref.watch(playerPositionNotifierProvider);
    final track = playerState.currentTrack!;
    final outcome = playerState.lyricsOutcome;
    final LyricsDocument? doc = outcome?.document;

    if (widget.lyricsFullscreen) {
      return _buildLyricsFullscreen(
        context,
        playerState: playerState,
        settings: settings,
        positionNotifier: positionNotifier,
        doc: doc,
        lowPower: lowPower,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 700;
        final leftPane = _buildSongLeftPane(
          context,
          track: track,
          playerState: playerState,
          settings: settings,
          settingsNotifier: settingsNotifier,
          controller: controller,
          positionNotifier: positionNotifier,
          lowPower: lowPower,
        );
        final rightPane = _buildLyricsPane(
          context,
          track: track,
          playerState: playerState,
          settings: settings,
          positionNotifier: positionNotifier,
          doc: doc,
          lowPower: lowPower,
        );

        if (!isWide) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                leftPane,
                const SizedBox(height: 16),
                SizedBox(height: 420, child: rightPane),
              ],
            ),
          );
        }

        return Row(
          key: const Key('tv_song_two_pane'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 38, child: leftPane),
            const SizedBox(width: 24),
            Expanded(flex: 62, child: rightPane),
          ],
        );
      },
    );
  }

  Widget _buildSongLeftPane(
    BuildContext context, {
    required YtmTrack track,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required LyricsSettingsNotifier settingsNotifier,
    required dynamic controller,
    required PlayerPositionNotifier positionNotifier,
    required bool lowPower,
  }) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final durationMs = playerState.durationMs;

    void seekRelative(int deltaMs) {
      final current = positionNotifier.value;
      final maxMs = durationMs > 0 ? durationMs : current + deltaMs.abs();
      final target = (current + deltaMs).clamp(0, maxMs);
      unawaited(controller.seekToMs(target));
    }

    final screenHeight = MediaQuery.sizeOf(context).height;
    final artworkSize = screenHeight < 820 ? 148.0 : 210.0;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: YtmArtwork(
              artworkUrl: track.artworkUrl,
              size: artworkSize,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          const SizedBox(height: 16),
          AutoScrollText(
            text: track.title,
            lowPowerMode: lowPower,
            paused: playerState.status == PlayerPlaybackStatus.paused,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: surface.foreground,
            ),
          ),
          if (track.artist.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, color: surface.fg(0.72)),
            ),
          ],
          const SizedBox(height: 14),
          Directionality(
            textDirection: TextDirection.ltr,
            child: ValueListenableBuilder<int>(
              valueListenable: positionNotifier,
              builder: (context, posMs, _) {
                final fraction = durationMs > 0
                    ? (posMs / durationMs).clamp(0.0, 1.0)
                    : 0.0;
                return Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: fraction,
                        minHeight: 6,
                        backgroundColor: surface.fill(0.18),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          surface.accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(posMs),
                          style: TextStyle(
                            fontSize: 13,
                            color: surface.fg(0.70),
                          ),
                        ),
                        Text(
                          _formatDuration(durationMs),
                          style: TextStyle(
                            fontSize: 13,
                            color: surface.fg(0.70),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          // Transport controls stay LTR regardless of UI locale (COMMON_SPEC §1.1).
          Directionality(
            textDirection: TextDirection.ltr,
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                TvActionButton(
                  key: const Key('tv_player_prev_btn'),
                  icon: Icons.skip_previous_rounded,
                  label: l10n.commonPrevious,
                  iconOnly: true,
                  onPressed: () => unawaited(controller.skipToPrevious()),
                ),
                TvActionButton(
                  key: const Key('tv_player_seek_back_btn'),
                  icon: Icons.replay_10_rounded,
                  label: l10n.tvSeekBack10s,
                  iconOnly: true,
                  onPressed: () => seekRelative(-10000),
                ),
                TvActionButton(
                  key: const Key('tv_player_play_pause_btn'),
                  autofocus: true,
                  primary: true,
                  icon: playerState.isPlaying
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  label: playerState.isPlaying
                      ? l10n.commonPause
                      : l10n.commonPlay,
                  iconOnly: true,
                  onPressed: () => unawaited(controller.togglePlayPause()),
                ),
                TvActionButton(
                  key: const Key('tv_player_seek_fwd_btn'),
                  icon: Icons.forward_10_rounded,
                  label: l10n.tvSeekForward10s,
                  iconOnly: true,
                  onPressed: () => seekRelative(10000),
                ),
                TvActionButton(
                  key: const Key('tv_player_next_btn'),
                  icon: Icons.skip_next_rounded,
                  label: l10n.commonNext,
                  iconOnly: true,
                  onPressed: () => unawaited(controller.skipToNext()),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              TvActionButton(
                key: const Key('tv_lyrics_offset_minus_btn'),
                icon: Icons.remove_rounded,
                label: '-50ms',
                onPressed: () =>
                    unawaited(settingsNotifier.adjustOffsetMs(-50)),
              ),
              TvActionButton(
                key: const Key('tv_lyrics_offset_reset_btn'),
                icon: Icons.timer_outlined,
                label: '${settings.effectiveOffsetMs}ms',
                onPressed: () => unawaited(settingsNotifier.resetOffsetMs()),
              ),
              TvActionButton(
                key: const Key('tv_lyrics_offset_plus_btn'),
                icon: Icons.add_rounded,
                label: '+50ms',
                onPressed: () => unawaited(settingsNotifier.adjustOffsetMs(50)),
              ),
              TvActionButton(
                key: const Key('tv_lyrics_translation_btn'),
                icon: Icons.translate_rounded,
                label: l10n.playerLyricsTranslation,
                selected: settings.showTranslation,
                onPressed: () {
                  settingsNotifier.toggleTranslation();
                  unawaited(controller.retryCurrentLyrics());
                },
              ),
              TvActionButton(
                key: const Key('tv_lyrics_translit_btn'),
                icon: Icons.abc_rounded,
                label: l10n.playerLyricsTransliteration,
                selected: settings.showTransliteration,
                onPressed: () {
                  settingsNotifier.toggleTransliteration();
                  unawaited(controller.retryCurrentLyrics());
                },
              ),
              TvActionButton(
                key: const Key('tv_lyrics_fullscreen_btn'),
                icon: Icons.fullscreen_rounded,
                label: l10n.tvLyricsFullscreen,
                onPressed: () => widget.onLyricsFullscreenChanged(true),
              ),
              TvActionButton(
                key: const Key('tv_lyrics_retry_btn'),
                icon: Icons.refresh_rounded,
                label: l10n.playerLyricsRetry,
                onPressed: () => unawaited(controller.retryCurrentLyrics()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLyricsPane(
    BuildContext context, {
    required YtmTrack track,
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required PlayerPositionNotifier positionNotifier,
    required LyricsDocument? doc,
    required bool lowPower,
  }) {
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    final tvFontScale = (settings.fontScale * 1.35).clamp(1.0, 2.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: playerState.isLoadingLyrics && doc == null
              ? const Center(child: CircularProgressIndicator())
              : doc == null || doc.lines.isEmpty
              ? Center(
                  child: Text(
                    l10n.playerLyricsSourceNone,
                    style: TextStyle(fontSize: 18, color: surface.fg(0.70)),
                  ),
                )
              : LyricsView(
                  document: doc,
                  positionMsListenable: positionNotifier,
                  offsetMs: settings.effectiveOffsetMs,
                  showTranslation: settings.showTranslation,
                  showTransliteration: settings.showTransliteration,
                  lowPowerMode: lowPower,
                  fontScale: tvFontScale,
                  mainFontWeight: settings.fontWeight.mainWeight,
                  bgFontWeight: settings.fontWeight.backgroundWeight,
                  subtextScale: settings.subtextScale,
                  romanOnly: settings.romanOnly,
                  onSeekToMs: (ms) => unawaited(
                    ref.read(playerControllerProvider.notifier).seekToMs(ms),
                  ),
                ),
        ),
        if (doc != null) ...[
          const SizedBox(height: 8),
          TvUnisonAttributionBar(
            source: doc.source,
            attribution: doc.attribution,
            videoId: track.videoId,
          ),
        ],
      ],
    );
  }

  Widget _buildLyricsFullscreen(
    BuildContext context, {
    required PlayerQueueState playerState,
    required LyricsSettingsState settings,
    required PlayerPositionNotifier positionNotifier,
    required LyricsDocument? doc,
    required bool lowPower,
  }) {
    final l10n = context.l10n;
    final track = playerState.currentTrack!;
    final controller = ref.read(playerControllerProvider.notifier);

    return Column(
      key: const Key('tv_lyrics_fullscreen_view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _buildLyricsPane(
            context,
            track: track,
            playerState: playerState,
            settings: settings,
            positionNotifier: positionNotifier,
            doc: doc,
            lowPower: lowPower,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            TvActionButton(
              key: const Key('tv_lyrics_fullscreen_play_pause_btn'),
              autofocus: true,
              primary: true,
              icon: playerState.isPlaying
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              label: playerState.isPlaying ? l10n.commonPause : l10n.commonPlay,
              onPressed: () => unawaited(controller.togglePlayPause()),
            ),
            TvActionButton(
              key: const Key('tv_lyrics_fullscreen_exit_btn'),
              icon: Icons.fullscreen_exit_rounded,
              label: l10n.commonBack,
              onPressed: () => widget.onLyricsFullscreenChanged(false),
            ),
          ],
        ),
      ],
    );
  }
}
