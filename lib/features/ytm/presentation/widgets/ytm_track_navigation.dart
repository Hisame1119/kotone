import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/ui_glass.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../l10n/app_l10n.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';
import 'ytm_browse_sheet.dart';

/// ID の補完中か（同時に 1 件だけ動かし、連打で移動が重ならないように）。
bool _resolving = false;

/// 曲にアーティスト・アルバムの ID が無ければ、watch-next の自分の項目から
/// 補う（端末の履歴から復元した曲など）。取れなければ元の曲を返す。
/// 補完のため通信する間は [presenter]（未指定時は [messenger]）に読み込み中を出す。
Future<YtmTrack> resolveTrackRefs(
  WidgetRef ref,
  YtmTrack track, {
  ScaffoldMessengerState? messenger,
  AppMessagePresenter? presenter,
  required String loadingMessage,
}) async {
  final hasArtist = track.artists.any((a) => a.hasPage);
  if ((hasArtist && track.albumBrowseId != null) || track.videoId.isEmpty) {
    return track;
  }
  final resolvedPresenter =
      presenter ?? AppMessagePresenter.fromMessenger(messenger);
  final loading = resolvedPresenter.show(
    loadingMessage,
    severity: AppMessageSeverity.info,
    duration: const Duration(seconds: 10),
    snackBarKey: const Key('navigate_resolving_snackbar'),
  );
  try {
    final result = await ref
        .read(ytmInnerTubeClientProvider)
        .fetchWatchNext(track.videoId);
    final source = result.queue
        .where((t) => t.videoId == track.videoId)
        .firstOrNull;
    if (source == null) return track;
    return track.copyWith(
      artists: hasArtist ? null : source.artists,
      albumBrowseId: track.albumBrowseId ?? source.albumBrowseId,
      album: track.album ?? source.album,
      albumVerified: track.album == null && source.album != null
          ? source.albumVerified
          : null,
    );
  } catch (e) {
    DeviceLog.write('navigate', 'resolve failed kind=${e.runtimeType}');
    return track;
  } finally {
    closeAppMessageController(loading);
  }
}

void _notFound(AppMessagePresenter presenter, String message) {
  presenter.show(message, severity: AppMessageSeverity.info);
}

/// 曲のアーティスト画面へ移動する。[artist] を指定するとその人へ、
/// 複数いる時は選択シートで選ぶ。
Future<void> goToTrackArtist(
  BuildContext context,
  WidgetRef ref,
  YtmTrack track, {
  YtmArtistRef? artist,
}) async {
  final presenter = AppMessagePresenter.of(context);
  if (artist != null && artist.hasPage) {
    await showYtmArtist(context, browseId: artist.browseId!, name: artist.name);
    return;
  }
  if (_resolving) return;
  _resolving = true;
  final YtmTrack resolved;
  try {
    resolved = await resolveTrackRefs(
      ref,
      track,
      presenter: presenter,
      loadingMessage: context.l10n.menuNavigateResolving,
    );
  } finally {
    _resolving = false;
  }
  if (!context.mounted) return;
  final artists = [
    for (final a in resolved.artists)
      if (a.hasPage) a,
  ];
  if (artists.isEmpty) {
    _notFound(presenter, context.l10n.menuNavigateNotFound);
    return;
  }
  final target = artists.length == 1
      ? artists.single
      : await showLiquidGlassSheet<YtmArtistRef>(
          context: context,
          builder: (sheetContext) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    sheetContext.l10n.menuSelectArtist,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              for (var i = 0; i < artists.length; i++)
                ListTile(
                  key: Key('artist_choice_$i'),
                  leading: const Icon(Icons.person_rounded),
                  title: Text(artists[i].name),
                  onTap: () => Navigator.of(sheetContext).pop(artists[i]),
                ),
            ],
          ),
        );
  if (target == null || !context.mounted) return;
  await showYtmArtist(context, browseId: target.browseId!, name: target.name);
}

/// 曲が収録されているアルバム（シングル）の画面へ移動する。
Future<void> goToTrackAlbum(
  BuildContext context,
  WidgetRef ref,
  YtmTrack track,
) async {
  final presenter = AppMessagePresenter.of(context);
  if (_resolving) return;
  _resolving = true;
  final YtmTrack resolved;
  try {
    resolved = await resolveTrackRefs(
      ref,
      track,
      presenter: presenter,
      loadingMessage: context.l10n.menuNavigateResolving,
    );
  } finally {
    _resolving = false;
  }
  if (!context.mounted) return;
  final albumId = resolved.albumBrowseId;
  if (albumId == null || albumId.isEmpty) {
    _notFound(presenter, context.l10n.menuNavigateNotFound);
    return;
  }
  await showYtmBrowseSheet(
    context,
    title: resolved.album ?? resolved.title,
    browseId: albumId,
    artworkUrl: resolved.artworkUrl,
    itemType: YtmItemType.album,
  );
}
