import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../domain/ytm_models.dart';
import '../screens/ytm_artist_screen.dart';
import '../screens/ytm_collection_screen.dart';
import '../screens/ytm_podcast_show_screen.dart';

/// アルバム・プレイリスト詳細画面へ移動する。
/// アーティストはアーティスト画面へ振り分ける（全ての入口がここを通る）。
Future<void> showYtmBrowseSheet(
  BuildContext context, {
  required String title,
  required String browseId,
  String? browseParams,
  String? artworkUrl,
  String? subtitle,
  YtmItemType? itemType,
  bool isPodcastShow = false,
}) async {
  final isArtist =
      itemType == YtmItemType.artist ||
      (itemType == null &&
          (browseParams == null || browseParams.isEmpty) &&
          YtmItemType.fromBrowseId(browseId) == YtmItemType.artist);
  if (isArtist) {
    await showYtmArtist(
      context,
      browseId: browseId,
      name: title,
      artworkUrl: artworkUrl,
    );
    return;
  }

  _collapsePlayer(context);
  if (isPodcastShow) {
    await context.push(
      '/podcast',
      extra: YtmPodcastShowRouteArgs(
        title: title,
        browseId: browseId,
        artworkUrl: artworkUrl,
        subtitle: subtitle,
      ),
    );
    return;
  }
  await context.push(
    '/browse',
    extra: YtmCollectionRouteArgs(
      title: title,
      browseId: browseId,
      browseParams: browseParams,
      artworkUrl: artworkUrl,
      subtitle: subtitle,
    ),
  );
}

/// Opens the detail page of an episode-treated item.
Future<void> showYtmEpisode(BuildContext context, YtmTrack track) async {
  _collapsePlayer(context);
  await context.push('/episode', extra: track);
}

/// アーティスト画面へ移動する。
Future<void> showYtmArtist(
  BuildContext context, {
  required String browseId,
  required String name,
  String? artworkUrl,
}) async {
  _collapsePlayer(context);
  await context.push(
    '/artist',
    extra: YtmArtistRouteArgs(
      browseId: browseId,
      name: name,
      artworkUrl: artworkUrl,
    ),
  );
}

void _collapsePlayer(BuildContext context) {
  try {
    final container = ProviderScope.containerOf(context, listen: false);
    final overlay = container.read(playerOverlayControllerProvider);
    if (overlay.isVisible) {
      overlay.collapse();
    }
  } catch (_) {
    // テスト環境等で ProviderScope 外から呼ばれた場合はそのまま遷移する
  }
}
