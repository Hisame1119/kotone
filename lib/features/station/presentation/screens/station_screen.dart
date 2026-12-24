import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../lyrics/presentation/widgets/ambient_background.dart';
import '../../../player/presentation/widgets/auto_scroll_text.dart';
import '../../../player/presentation/widgets/player_more_sheet.dart';
import '../../../settings/presentation/providers/appearance_provider.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_artwork.dart';
import '../../domain/station_models.dart';
import '../controllers/station_controller.dart';
import '../providers/station_catalog_providers.dart';
import '../widgets/station_live_badge.dart';

/// ステーションページ（ホームの左隣）。ページ自体が縦スワイプで切り替わる
/// ステーション専用プレイヤー。歌詞・シークバーは無い。
class StationScreen extends ConsumerStatefulWidget {
  const StationScreen({super.key});

  /// 背景が暗いときの下地（曲用の全画面プレイヤーと同じ）。
  static const Color backgroundColor = Color(0xFF07070B);

  static const List<Color> fallbackPalette = [
    Color(0xFF421526),
    Color(0xFF1F223D),
    Color(0xFF0C0E16),
  ];

  @override
  ConsumerState<StationScreen> createState() => _StationScreenState();
}

class _StationScreenState extends ConsumerState<StationScreen> {
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: ref.read(stationControllerProvider).index,
    );
    // 検索で見つけるステーションは、このページを初めて表示したときに取る。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(stationSearchDiscoveryProvider.notifier).ensureFetched(),
      );
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _followIndex(int index) {
    if (!_pageController.hasClients) return;
    final page = _pageController.page?.round();
    if (page == index) return;
    unawaited(
      _pageController.animateToPage(
        index,
        duration: AppMotion.page,
        curve: AppMotion.standard,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // ロック画面の次へ・前へ・一覧外の項目を開いたときに、表示位置を合わせる。
    ref.listen<int>(
      stationControllerProvider.select((s) => s.index),
      (_, next) => _followIndex(next),
    );
    final state = ref.watch(stationControllerProvider);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final current = state.current;
    final l10n = context.l10n;

    return Scaffold(
      key: const Key('station_screen'),
      backgroundColor: StationScreen.backgroundColor,
      body: Semantics(
        label: l10n.stationTitle,
        container: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: AmbientBackgroundWidget(
                key: ValueKey('station_bg_${current?.videoId ?? ''}'),
                palette: StationScreen.fallbackPalette,
                artworkProvider: resolveArtworkImageProvider(
                  current?.artworkUrl,
                ),
                lowPowerMode: lowPowerMode,
                paused:
                    !state.isPlaying || state.loadedVideoId != current?.videoId,
              ),
            ),
            const Positioned.fill(child: ColoredBox(color: Color(0x38000000))),
            if (state.items.isEmpty)
              const _StationEmpty()
            else
              PageView.builder(
                key: const Key('station_page_view'),
                controller: _pageController,
                scrollDirection: Axis.vertical,
                itemCount: state.items.length,
                onPageChanged: (index) => ref
                    .read(stationControllerProvider.notifier)
                    .onPageChanged(index),
                itemBuilder: (context, index) => _StationPage(
                  track: state.items[index],
                  isCurrent: index == state.index,
                ),
              ),
            SafeArea(
              bottom: false,
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.stationTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      // 一覧の件数が分かる表示（1 件のときは 1 / 1）。
                      if (state.items.isNotEmpty)
                        Semantics(
                          label:
                              '${l10n.stationTitle} '
                              '${state.index + 1} / ${state.items.length}',
                          child: ExcludeSemantics(
                            child: Text(
                              '${state.index + 1} / ${state.items.length}',
                              key: const Key('station_position_count'),
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                          ),
                        ),
                      if (current != null)
                        IconButton(
                          key: const Key('station_more_btn'),
                          tooltip: l10n.playerMoreActions,
                          constraints: kMinTapTargetConstraints,
                          onPressed: () => _showMore(context, current),
                          icon: const Icon(
                            Icons.more_horiz_rounded,
                            color: Colors.white,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMore(BuildContext context, YtmTrack track) {
    return showPlayerMoreSheet(
      context,
      title: track.title,
      subtitle: track.artist,
      artworkUrl: track.artworkUrl,
      itemsBuilder: (context, ref) => [
        PlayerMoreSheetItem(
          key: const Key('station_open_in_youtube'),
          icon: Icons.open_in_new_rounded,
          label: context.l10n.stationOpenInYouTube,
          onTap: () => launchUrl(
            Uri.parse(
              'https://www.youtube.com/watch?v=${Uri.encodeQueryComponent(track.videoId)}',
            ),
            mode: LaunchMode.externalApplication,
          ),
        ),
      ],
    );
  }
}

/// 1 件分のページ（既存メインプレイヤーに近い並び: 画像 → 名前 → 操作）。
class _StationPage extends ConsumerWidget {
  const _StationPage({required this.track, required this.isCurrent});

  final YtmTrack track;
  final bool isCurrent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(stationControllerProvider);
    final lowPowerMode = ref.watch(effectiveLowPowerProvider);
    final loaded = state.loadedVideoId == track.videoId;
    final isPlaying = loaded && state.isPlaying;
    final isLoading = loaded && state.status == StationPlaybackStatus.loading;
    final hasError = loaded && state.status == StationPlaybackStatus.error;
    final l10n = context.l10n;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 横長・狭幅でも収まるよう、画像の幅を高さからも制限する。
          const reservedHeight = 260.0;
          final maxWidth = math.max(0.0, constraints.maxWidth - 48);
          final byHeight = math.max(
            0.0,
            (constraints.maxHeight - reservedHeight) * 16 / 9,
          );
          final artWidth = math.min(math.min(maxWidth, byHeight), 520.0);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 44),
                if (artWidth >= 80)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      width: artWidth,
                      height: artWidth * 9 / 16,
                      child: _StationArtwork(url: track.artworkUrl),
                    ),
                  ),
                const SizedBox(height: 20),
                SizedBox(
                  width: math.max(artWidth, math.min(maxWidth, 360.0)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AutoScrollText(
                        key: Key('station_title_${track.videoId}'),
                        text: track.title,
                        lowPowerMode: lowPowerMode || !isCurrent,
                        style: const TextStyle(
                          fontSize: 22,
                          height: 1.22,
                          letterSpacing: -0.3,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const StationLiveBadge(),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.25,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                TactileScaleTap(
                  pressedScale: 0.92,
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: Semantics(
                      key: Key('station_play_pause_${track.videoId}'),
                      button: true,
                      label: isLoading
                          ? l10n.menuLoading
                          : isPlaying
                          ? l10n.commonPause
                          : l10n.commonPlay,
                      excludeSemantics: true,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          padding: EdgeInsets.zero,
                          shape: const CircleBorder(),
                        ),
                        onPressed: () {
                          if (!isCurrent) return;
                          unawaited(
                            ref
                                .read(stationControllerProvider.notifier)
                                .togglePlayPause(),
                          );
                        },
                        child: isLoading
                            ? const SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.black,
                                ),
                              )
                            : Icon(
                                isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 40,
                              ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 44,
                  child: hasError
                      ? Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                AppMessageSeverity.error.icon,
                                size: 16,
                                color: KotoneSurfaceTheme.dark(
                                  AppAccentColorOption.defaultOption,
                                ).errorColor,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  l10n.stationPlaybackFailed,
                                  key: const Key('station_error_text'),
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: KotoneSurfaceTheme.dark(
                                      AppAccentColorOption.defaultOption,
                                    ).errorColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : null,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StationArtwork extends StatelessWidget {
  const _StationArtwork({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final provider = resolveArtworkImageProvider(url, targetSize: 800);
    if (provider == null) {
      return const ColoredBox(
        color: Color(0x33FFFFFF),
        child: Center(
          child: Icon(Icons.sensors_rounded, color: Colors.white70, size: 48),
        ),
      );
    }
    return Image(
      image: provider,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const ColoredBox(color: Color(0x33FFFFFF)),
    );
  }
}

class _StationEmpty extends StatelessWidget {
  const _StationEmpty();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            key: const Key('station_empty'),
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.sensors_rounded,
                color: Colors.white70,
                size: 48,
              ),
              const SizedBox(height: 16),
              Text(
                l10n.stationEmptyTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.stationEmptyHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
