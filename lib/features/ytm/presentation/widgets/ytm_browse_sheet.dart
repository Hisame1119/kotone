import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../domain/ytm_models.dart';
import '../screens/ytm_artist_screen.dart';
import '../screens/ytm_collection_screen.dart';

/// アルバム・プレイリスト詳細画面（Hero サムネイル遷移対応）へ移動する。
/// アーティストはアーティスト画面へ振り分ける（全ての入口がここを通る）。
Future<void> showYtmBrowseSheet(
  BuildContext context, {
  required String title,
  required String browseId,
  String? browseParams,
  String? artworkUrl,
  String? subtitle,
  Object? heroTag,
  YtmItemType? itemType,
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
  await context.push(
    '/browse',
    extra: YtmCollectionRouteArgs(
      title: title,
      browseId: browseId,
      browseParams: browseParams,
      artworkUrl: artworkUrl,
      subtitle: subtitle,
      heroTag: heroTag ?? Object(),
    ),
  );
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
