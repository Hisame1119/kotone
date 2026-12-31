import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/web_app_install_prompt.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../downloads/domain/download_models.dart';
import '../../../downloads/presentation/providers/download_providers.dart';
import '../../../player/presentation/controllers/player_controller.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';
import '../../../player/presentation/providers/player_providers.dart';
import '../../../player/presentation/widgets/queue_add_feedback.dart';
import '../../../station/presentation/widgets/station_mini_player.dart';
import '../../data/ytm_playlist_api.dart';
import '../../domain/ytm_models.dart';
import '../providers/quick_access_hidden_provider.dart';
import '../providers/ytm_providers.dart';
import '../screens/ytm_collection_screen.dart';
import 'mix_icon.dart';
import 'ytm_browse_sheet.dart';
import 'ytm_item_removal.dart';
import 'ytm_menu_sheet.dart';
import 'ytm_playlist_actions.dart';
import 'ytm_track_tile.dart';

/// ライブラリの 3 点メニューを出すまとまりの種類。
enum LibraryCollectionKind {
  album,
  playlist,
  artist,

  /// 本家に無い自動のまとまり（「ダウンロードした曲」・スマートダウンロード・
  /// 保存した曲から作ったアルバムのまとまり）。
  auto,
}

/// 3 点メニューの対象。
class LibraryCollectionTarget {
  const LibraryCollectionTarget({
    required this.kind,
    required this.title,
    this.browseId = '',
    this.subtitle,
    this.artworkUrl,
    this.item,
    this.downloadedCollectionId,
    this.localTrackIds = const [],
    this.fromDownloads = false,
    this.isSmart = false,
    this.downloadedGroupKind,
    this.isCollectionHeaderMenu = false,
    this.inLibrary = false,
    this.isOwnPlaylist,
    this.header,
    this.knownTracks,
    this.artistSubscribed,
    this.artistSubscriptionEnabled = true,
    this.onToggleArtistSubscription,
    this.onPlaylistChanged,
    this.onLibraryChanged,
  });

  /// ライブラリの一覧の項目から作る。
  factory LibraryCollectionTarget.fromLibraryItem(
    YtmTrack item, {
    bool inLibrary = true,
  }) {
    final browseId = item.browseId?.trim() ?? '';
    final type = item.itemType;
    final kind =
        item.isArtist ||
            YtmItemType.fromBrowseId(browseId) == YtmItemType.artist
        ? LibraryCollectionKind.artist
        : (type == YtmItemType.album ||
              YtmItemType.fromBrowseId(browseId) == YtmItemType.album)
        ? LibraryCollectionKind.album
        : LibraryCollectionKind.playlist;
    return LibraryCollectionTarget(
      kind: kind,
      title: item.title,
      browseId: browseId,
      subtitle: item.artist.isNotEmpty ? item.artist : item.subtitle,
      artworkUrl: item.artworkUrl,
      item: item,
      inLibrary: inLibrary,
    );
  }

  final LibraryCollectionKind kind;
  final String title;

  /// 本家の browseId（自動のまとまりは空）。
  final String browseId;
  final String? subtitle;
  final String? artworkUrl;

  /// ピン止めに使う項目（無ければ見出しから作る）。
  final YtmTrack? item;

  /// 「ダウンロード」タブの保存の記録の ID。
  final String? downloadedCollectionId;

  /// 「ダウンロード」タブで、このまとまりに入っている保存済みの曲。
  final List<String> localTrackIds;

  /// 「ダウンロード」タブのまとまりか（再生などは保存済みの曲だけを使う）。
  final bool fromDownloads;
  final bool isSmart;

  /// ダウンロードページのグループ種別（最近再生・ミックス・
  /// ダウンロードした曲・保存コレクション・アルバム集約）。
  /// 開いた先のコレクション画面の…メニューまで持ち回る。
  final DownloadedCollectionGroupKind? downloadedGroupKind;

  /// 開いた先のコレクション画面の…メニューか（ダウンロードページ側の
  /// 行メニュー／グリッド長押しと出し分けを変える。最近再生はページ側
  /// では開く操作のみ、開いた先では明示操作を出す）。
  final bool isCollectionHeaderMenu;

  /// ライブラリの一覧から開いた（本家のライブラリに入っている）か。
  final bool inLibrary;

  /// 自分で作成したプレイリストか（null は未判定で、メニューを開く前に
  /// 見出しを取得して判定する）。
  final bool? isOwnPlaylist;

  /// 取得済みの見出し（編集ダイアログ用）。
  final YtmCollectionHeader? header;

  /// 読み込み済みの曲列（コレクションページから開くとき再取得を避ける）。
  final List<YtmTrack>? knownTracks;

  /// アーティストページ右上入口での登録状態（null は入口でない）。
  final bool? artistSubscribed;

  /// 登録・解除を実行できるか。アーティストページの読み込み中や
  /// 登録情報が無いときは false にして無効表示にする。
  final bool artistSubscriptionEnabled;
  final Future<void> Function()? onToggleArtistSubscription;

  /// 編集・削除が完了したときの通知（ページ側の再読み込み・戻る用）。
  final void Function({required bool deleted})? onPlaylistChanged;

  /// Called after the item was saved to or removed from the library.
  final void Function({required bool saved})? onLibraryChanged;

  LibraryCollectionTarget copyWith({
    bool? isOwnPlaylist,
    YtmCollectionHeader? header,
  }) {
    return LibraryCollectionTarget(
      kind: kind,
      title: title,
      browseId: browseId,
      subtitle: subtitle,
      artworkUrl: artworkUrl,
      item: item,
      downloadedCollectionId: downloadedCollectionId,
      localTrackIds: localTrackIds,
      fromDownloads: fromDownloads,
      isSmart: isSmart,
      downloadedGroupKind: downloadedGroupKind,
      isCollectionHeaderMenu: isCollectionHeaderMenu,
      inLibrary: inLibrary,
      isOwnPlaylist: isOwnPlaylist ?? this.isOwnPlaylist,
      header: header ?? this.header,
      knownTracks: knownTracks,
      artistSubscribed: artistSubscribed,
      artistSubscriptionEnabled: artistSubscriptionEnabled,
      onToggleArtistSubscription: onToggleArtistSubscription,
      onPlaylistChanged: onPlaylistChanged,
      onLibraryChanged: onLibraryChanged,
    );
  }

  bool get isAlbumOrPlaylist =>
      kind == LibraryCollectionKind.album ||
      kind == LibraryCollectionKind.playlist;

  /// ピン止め・ライブラリの判定に使う、まとまりの項目。
  YtmTrack get pinItem =>
      item ??
      YtmTrack(
        videoId: '',
        title: title,
        artist: subtitle ?? '',
        browseId: browseId,
        artworkUrl: artworkUrl,
        itemType: switch (kind) {
          LibraryCollectionKind.album => YtmItemType.album,
          LibraryCollectionKind.artist => YtmItemType.artist,
          _ => YtmItemType.playlist,
        },
      );
}

enum _CollectionMenuAction {
  open,
  shuffle,
  playNext,
  addToQueue,
  download,
  deleteDownload,
  saveToLibrary,
  removeFromLibrary,
  pin,
  unpin,
  edit,
  deletePlaylist,
  toggleArtistSubscription,
  artistShuffle,
  artistMix,
  share,
  notInterested,
}

/// 共有（テストでは差し替える）。
typedef YtmShareFunction = Future<void> Function(String url, {Rect? origin});

final ytmShareProvider = Provider<YtmShareFunction>((ref) {
  return (url, {origin}) async {
    await SharePlus.instance.share(
      ShareParams(uri: Uri.parse(url), sharePositionOrigin: origin),
    );
  };
});

/// アーティストの共有用 URL。
String ytmArtistShareUrl(String browseId) =>
    'https://music.youtube.com/channel/$browseId';

/// まとまりの共有用 URL（プレイリストは `playlist?list=`、ほかは browse）。
String ytmCollectionShareUrl(LibraryCollectionTarget target) {
  final id = target.browseId;
  if (target.kind == LibraryCollectionKind.artist) {
    return ytmArtistShareUrl(id);
  }
  if (id.startsWith('VL')) {
    return 'https://music.youtube.com/playlist?list=${id.substring(2)}';
  }
  return 'https://music.youtube.com/browse/$id';
}

/// ライブラリ・「ダウンロード」タブのまとまりの 3 点メニューを開く
/// （長押しでも同じメニュー）。ホームの長押しと同じ形のシートで出す。
Future<void> showLibraryCollectionMenu(
  BuildContext context,
  WidgetRef ref,
  LibraryCollectionTarget target, {
  Rect? shareOrigin,
  String? notInterestedToken,
}) async {
  var resolved = target;
  // 自作プレイリスト判定はメニューを開く前に見出しを取得する。
  // 取得失敗時は通常のプレイリスト扱いにする。
  if (resolved.kind == LibraryCollectionKind.playlist &&
      resolved.isOwnPlaylist == null &&
      resolved.browseId.isNotEmpty &&
      ref.read(authControllerProvider).isSignedIn) {
    try {
      final page = await ref
          .read(ytmInnerTubeClientProvider)
          .watchBrowseCollection(resolved.browseId)
          .first;
      if (!context.mounted) return;
      resolved = resolved.copyWith(
        isOwnPlaylist: page.header.isEditable,
        header: page.header,
      );
    } catch (e) {
      DeviceLog.write(
        'library',
        'own playlist check failed kind=${e.runtimeType}',
      );
      resolved = resolved.copyWith(isOwnPlaylist: false);
    }
  }
  final (quickActions, items) = _buildItems(context, ref, resolved);
  if (quickActions.isEmpty && items.isEmpty) return;
  target = resolved;
  final recordId = target.downloadedCollectionId ?? target.browseId;
  // 3 リストは記録 ID の有無によらず同梱アセットを渡す
  final offlineArt =
      target.downloadedGroupKind?.artworkAsset ??
      (recordId.isEmpty
          ? target.artworkUrl
          : ref
                .read(downloadControllerProvider)
                .collectionArtworkUrlFor(
                  recordId,
                  groupKind: target.downloadedGroupKind,
                  onlineArtworkUrl: target.artworkUrl,
                ));
  final isArtist = target.kind == LibraryCollectionKind.artist;
  final action = await showYtmMenuSheet<_CollectionMenuAction>(
    context,
    title: target.title,
    subtitle: target.subtitle,
    artworkUrl: offlineArt,
    fallbackIcon: isArtist
        ? Icons.person_rounded
        : target.kind == LibraryCollectionKind.playlist
        ? Icons.queue_music_rounded
        : Icons.album_rounded,
    artworkShape: isArtist ? BoxShape.circle : BoxShape.rectangle,
    quickActions: quickActions,
    actions: [
      ...items,
      if (notInterestedToken != null)
        _item(
          _CollectionMenuAction.notInterested,
          Icons.not_interested_rounded,
          context.l10n.menuNotInterested,
        ),
    ],
  );
  if (action == null || !context.mounted) return;
  if (action == _CollectionMenuAction.notInterested) {
    await markYtmItemNotInterested(
      ProviderScope.containerOf(context, listen: false),
      AppMessagePresenter.of(context),
      context.l10n,
      target.pinItem,
      token: notInterestedToken!,
    );
    return;
  }
  await _runAction(context, ref, target, action, shareOrigin: shareOrigin);
}

/// 曲・まとまりの項目を長押ししたときのメニュー（曲は曲のメニュー、
/// アルバム・プレイリスト・アーティストはまとまりのメニュー）。
Future<void> showYtmItemMenu(
  BuildContext context,
  WidgetRef ref,
  YtmTrack item, {
  VoidCallback? onRemoveFromPlaylist,
  VoidCallback? onRemoveFromQueue,
  String? notInterestedToken,
}) async {
  if (item.isPlayable) {
    await showYtmTrackMenu(
      context,
      ref,
      item,
      onRemoveFromPlaylist: onRemoveFromPlaylist,
      onRemoveFromQueue: onRemoveFromQueue,
      notInterestedToken: notInterestedToken,
    );
    return;
  }
  final browseId = item.browseId?.trim() ?? '';
  if (!item.isCollection || browseId.isEmpty) return;
  final box = context.findRenderObject() as RenderBox?;
  final origin = box != null && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
  await showLibraryCollectionMenu(
    context,
    ref,
    LibraryCollectionTarget.fromLibraryItem(item, inLibrary: false),
    shareOrigin: origin,
    notInterestedToken: notInterestedToken,
  );
}

YtmMenuSheetAction<_CollectionMenuAction> _item(
  _CollectionMenuAction value,
  IconData icon,
  String label, {
  bool enabled = true,
  Widget? iconWidget,
}) {
  return YtmMenuSheetAction(
    key: Key('collection_menu_${value.name}'),
    value: value,
    icon: icon,
    iconWidget: iconWidget,
    label: label,
    enabled: enabled,
  );
}

/// 手動のまとまりの記録があり、その全曲が保存済みなら「ダウンロードを削除」。
bool _showsDeleteDownload(DownloadsState dl, LibraryCollectionTarget target) {
  // 最近再生は表示専用で一括削除を出さない
  if (target.downloadedGroupKind ==
      DownloadedCollectionGroupKind.recentlyPlayed) {
    return false;
  }
  if (target.kind == LibraryCollectionKind.auto) return true;
  final recordId = target.downloadedCollectionId ?? target.browseId;
  return recordId.isNotEmpty && dl.isCollectionFullyDownloaded(recordId);
}

bool _isInAccountLibrary(WidgetRef ref, LibraryCollectionTarget target) {
  if (target.inLibrary) return true;
  final shelves =
      ref.read(ytmAccountLibraryProvider).asData?.value ?? const <YtmShelf>[];
  return shelves.any(
    (shelf) => shelf.items.any((i) => i.browseId == target.browseId),
  );
}

/// 対象別の大3つとリスト側（順序固定）。大3つが欠ける条件では省略し、
/// 残りのタイルで横幅を分ける。
(
  List<YtmMenuSheetAction<_CollectionMenuAction>>,
  List<YtmMenuSheetAction<_CollectionMenuAction>>,
)
_buildItems(
  BuildContext context,
  WidgetRef ref,
  LibraryCollectionTarget target,
) {
  final l10n = context.l10n;
  final hasBrowseId = target.browseId.isNotEmpty;
  final isPinned =
      hasBrowseId &&
      ref.read(ytmQuickAccessPinsProvider.notifier).isPinned(target.pinItem);
  YtmMenuSheetAction<_CollectionMenuAction> pinItem() => isPinned
      ? _item(
          _CollectionMenuAction.unpin,
          Icons.push_pin_rounded,
          l10n.menuUnpin,
        )
      : _item(
          _CollectionMenuAction.pin,
          Icons.push_pin_outlined,
          l10n.menuPinQuickAccess,
        );

  if (target.kind == LibraryCollectionKind.artist) {
    return (
      [
        _item(
          _CollectionMenuAction.artistShuffle,
          Icons.shuffle_rounded,
          l10n.menuShufflePlay,
        ),
        _item(
          _CollectionMenuAction.artistMix,
          Icons.radio_rounded,
          l10n.menuStartMix,
          // The mix drawing reaches its box edges while the neighbouring
          // standard icons (size 26 in the tile) keep inner padding, so
          // size 21 matches their visual width (#166). If the tile icon
          // size changes, adjust this with it.
          iconWidget: const MixIcon(size: 21),
        ),
        if (!isWebRuntime && hasBrowseId)
          _item(
            _CollectionMenuAction.share,
            Icons.share_rounded,
            l10n.commonShare,
          ),
      ],
      [
        if (target.artistSubscribed != null)
          _item(
            _CollectionMenuAction.toggleArtistSubscription,
            target.artistSubscribed!
                ? Icons.notifications_off_outlined
                : Icons.notifications_none_rounded,
            target.artistSubscribed!
                ? l10n.menuUnregister
                : l10n.artistSubscribe,
            enabled:
                target.artistSubscriptionEnabled &&
                (isWebRuntime || ref.read(authControllerProvider).isSignedIn),
          ),
        if (hasBrowseId) pinItem(),
      ],
    );
  }

  final dl = ref.read(downloadControllerProvider);
  final loaded = dl.isLoaded;
  final playNext = _item(
    _CollectionMenuAction.playNext,
    Icons.playlist_play_rounded,
    l10n.menuPlayNext,
  );
  final shuffle = _item(
    _CollectionMenuAction.shuffle,
    Icons.shuffle_rounded,
    l10n.menuShufflePlay,
  );
  final addToQueue = _item(
    _CollectionMenuAction.addToQueue,
    Icons.queue_music_rounded,
    l10n.menuAddToQueue,
  );

  if (target.downloadedGroupKind ==
      DownloadedCollectionGroupKind.recentlyPlayed) {
    // ダウンロードページ側は開く操作のみ（ピン・一括削除なし）。
    // 開いた先の…メニューは明示操作としてリスト全体を対象にし、
    // 一括削除は出さない。
    if (!target.isCollectionHeaderMenu) {
      return (
        [
          _item(
            _CollectionMenuAction.open,
            Icons.open_in_new_rounded,
            l10n.menuOpen,
          ),
        ],
        const [],
      );
    }
    return ([playNext], [shuffle, addToQueue]);
  }

  if (target.kind == LibraryCollectionKind.auto) {
    return (
      [playNext],
      [
        shuffle,
        addToQueue,
        if (!isWebRuntime)
          _item(
            _CollectionMenuAction.deleteDownload,
            Icons.delete_outline_rounded,
            l10n.menuRemoveDownload,
            enabled: loaded,
          ),
      ],
    );
  }

  final signedIn = ref.read(authControllerProvider).isSignedIn;
  final hasApi = ref.read(ytmPlaylistApiProvider) != null;
  final isOwn = target.isOwnPlaylist == true;
  final inLibrary = _isInAccountLibrary(ref, target);
  final downloadItem = !isWebRuntime
      ? (_showsDeleteDownload(dl, target)
            ? _item(
                _CollectionMenuAction.deleteDownload,
                Icons.delete_outline_rounded,
                l10n.menuRemoveDownload,
                enabled: loaded,
              )
            : _item(
                _CollectionMenuAction.download,
                Icons.download_rounded,
                l10n.menuDownload,
                enabled: loaded && hasBrowseId,
              ))
      : null;

  return (
    [
      playNext,
      // 自作プレイリストは保存の対象外（大は次に再生／共有の2つ）。
      if (!isOwn && (isWebRuntime || (signedIn && hasApi)) && hasBrowseId)
        (!isWebRuntime && inLibrary)
            ? _item(
                _CollectionMenuAction.removeFromLibrary,
                Icons.library_add_check_rounded,
                l10n.menuSaved,
              )
            : _item(
                _CollectionMenuAction.saveToLibrary,
                Icons.library_add_rounded,
                l10n.menuSave,
              ),
      if (!isWebRuntime && hasBrowseId)
        _item(
          _CollectionMenuAction.share,
          Icons.share_rounded,
          l10n.commonShare,
        ),
    ],
    [
      shuffle,
      addToQueue,
      ?downloadItem,
      if (hasBrowseId) pinItem(),
      if (isOwn && hasBrowseId) ...[
        _item(_CollectionMenuAction.edit, Icons.edit_rounded, l10n.menuEdit),
        _item(
          _CollectionMenuAction.deletePlaylist,
          Icons.delete_outline_rounded,
          l10n.menuDeletePlaylist,
        ),
      ],
    ],
  );
}

/// 案内を出す（null なら今の案内を消す）。画面が閉じた後は何もしない。
typedef YtmLibraryNotify = void Function(String? text);
typedef _Notify = YtmLibraryNotify;

/// まとまりの全曲を、続きを最後まで読んで返す。失敗したら null。
/// 打ち切りがあった（続きの取得に失敗・上限）ときは `isTruncated` が true。
Future<YtmCollectionPage?> loadFullYtmCollection(
  ProviderContainer container,
  String browseId, {
  String? params,
}) async {
  YtmCollectionPage? last;
  try {
    await for (final page
        in container
            .read(ytmInnerTubeClientProvider)
            .watchBrowseCollection(browseId, params: params)) {
      last = page;
    }
  } catch (e) {
    DeviceLog.write('library', 'load collection failed kind=${e.runtimeType}');
    if (last == null) return null;
    return last.copyWith(isComplete: true, isTruncated: true);
  }
  return last?.copyWith(isComplete: true);
}

/// 「ダウンロード」タブのまとまりの保存済みの曲（まとまりの順）。
List<YtmTrack> _savedTracksOf(
  DownloadsState dl,
  LibraryCollectionTarget target,
) {
  final ids = <String>[
    ...?dl.collections[target.downloadedCollectionId]?.trackIds,
    if (dl.collections[target.downloadedCollectionId] == null)
      ...target.localTrackIds,
  ];
  return [
    for (final id in ids)
      if (dl.items[id] != null) dl.items[id]!.track,
  ];
}

/// シャッフル再生・次に再生・キューに追加・ダウンロードで使う曲を集める。
Future<List<YtmTrack>?> _resolveTracks(
  ProviderContainer container,
  _Notify notify,
  LibraryCollectionTarget target, {
  required bool forDownload,
  required AppLocalizations l10n,
}) async {
  final known = target.knownTracks;
  if (known != null) {
    return [
      for (final t in known)
        if (t.isPlayable) t,
    ];
  }
  if (target.fromDownloads && !forDownload) {
    return _savedTracksOf(container.read(downloadControllerProvider), target);
  }
  notify(l10n.menuLoading);
  final page = await loadFullYtmCollection(container, target.browseId);
  if (page == null) {
    notify(l10n.menuLoadTracksFailed);
    return null;
  }
  final playable = [
    for (final t in page.items)
      if (t.isPlayable) t,
  ];
  if (page.isTruncated) {
    if (forDownload) {
      notify(l10n.collectionSaveIncomplete);
      return null;
    }
    notify(l10n.menuPartialTracksUsed);
  } else {
    notify(null);
  }
  return playable;
}

Future<void> _runAction(
  BuildContext context,
  WidgetRef ref,
  LibraryCollectionTarget target,
  _CollectionMenuAction action, {
  Rect? shareOrigin,
}) async {
  final presenter = AppMessagePresenter.of(context);
  final l10n = context.l10n;
  final pinSyncFailed = l10n.menuPinSyncFailed;
  final container = ProviderScope.containerOf(context, listen: false);
  void notify(String? text) {
    // await の後で画面が閉じていたら、古い画面には出さない
    if (!context.mounted) return;
    if (text == null) {
      presenter.hideCurrent();
      return;
    }
    presenter.show(
      text,
      severity: AppMessageSeverity.info,
      duration: const Duration(seconds: 2),
    );
  }

  switch (action) {
    case _CollectionMenuAction.notInterested:
      // Handled where the menu was opened, which has the token.
      return;
    case _CollectionMenuAction.open:
      if (!context.mounted) return;
      if (target.pinItem.isPodcastShow && !target.fromDownloads) {
        unawaited(
          showYtmBrowseSheet(
            context,
            title: target.title,
            browseId: target.browseId,
            artworkUrl: target.artworkUrl,
            subtitle: target.subtitle,
            isPodcastShow: true,
          ),
        );
        return;
      }
      unawaited(
        context.push(
          '/browse',
          extra: YtmCollectionRouteArgs(
            title: target.title,
            browseId: target.browseId,
            artworkUrl:
                target.downloadedGroupKind?.artworkAsset ?? target.artworkUrl,
            subtitle: target.subtitle,
            isPlaylist: target.kind != LibraryCollectionKind.album,
            downloadedCollectionId: target.downloadedCollectionId,
            downloadedTrackIds: target.downloadedCollectionId == null
                ? target.localTrackIds
                : null,
            downloadedGroupKind: target.downloadedGroupKind,
          ),
        ),
      );
    case _CollectionMenuAction.shuffle:
    case _CollectionMenuAction.playNext:
    case _CollectionMenuAction.addToQueue:
      final tracks = await _resolveTracks(
        container,
        notify,
        target,
        forDownload: false,
        l10n: l10n,
      );
      if (tracks == null) return;
      if (tracks.isEmpty) {
        if (action == _CollectionMenuAction.shuffle) {
          notify(l10n.menuNoPlayableTracks);
        } else if (context.mounted) {
          showQueueAddFeedback(
            presenter,
            l10n,
            const QueueAddResult(addedCount: 0),
            playNext: action == _CollectionMenuAction.playNext,
          );
        }
        return;
      }
      final player = container.read(playerControllerProvider.notifier);
      if (action == _CollectionMenuAction.shuffle) {
        container
            .read(quickAccessHiddenProvider.notifier)
            .onCollectionPlayed(target.browseId);
        unawaited(player.playQueue([...tracks]..shuffle()));
        container
            .read(playerOverlayControllerProvider)
            .expand(showLyrics: false);
      } else if (action == _CollectionMenuAction.playNext) {
        final result = player.enqueueNextAll(tracks);
        if (context.mounted) {
          showQueueAddFeedback(
            presenter,
            l10n,
            result,
            playNext: true,
            duration: result.addedCount > 0 ? const Duration(seconds: 2) : null,
          );
        }
      } else {
        final result = player.addAllToQueue(tracks);
        if (context.mounted) {
          showQueueAddFeedback(
            presenter,
            l10n,
            result,
            playNext: false,
            duration: result.addedCount > 0 ? const Duration(seconds: 2) : null,
          );
        }
      }
    case _CollectionMenuAction.download:
      final tracks = await _resolveTracks(
        container,
        notify,
        target,
        forDownload: true,
        l10n: l10n,
      );
      if (tracks == null) return;
      if (tracks.isEmpty) {
        notify(l10n.menuNoSavableTracks);
        return;
      }
      final added = await container
          .read(downloadControllerProvider.notifier)
          .saveCollection(
            id: target.downloadedCollectionId ?? target.browseId,
            title: target.title,
            isPlaylist: target.kind == LibraryCollectionKind.playlist,
            tracks: tracks,
            subtitle: target.subtitle,
            artworkUrl: target.artworkUrl,
          );
      notify(
        added > 0
            ? l10n.collectionDownloadStartedCount(added)
            : l10n.menuAllSaved,
      );
    case _CollectionMenuAction.deleteDownload:
      // 最近再生は表示専用で一括削除しない（防御）
      if (target.downloadedGroupKind ==
          DownloadedCollectionGroupKind.recentlyPlayed) {
        return;
      }
      if (!context.mounted) return;
      final ok = await _confirmDeleteDownload(context, target);
      if (ok != true) return;
      final dl = container.read(downloadControllerProvider.notifier);
      if (target.isSmart) {
        // スマートでも対象のまとまりだけを消し、除外リストに加える
        final smartId = target.downloadedCollectionId ?? target.browseId;
        if (smartId.isNotEmpty) {
          await dl.deleteSmartCollection(smartId);
        }
      } else if (target.downloadedCollectionId != null &&
          container
              .read(downloadControllerProvider)
              .collections
              .containsKey(target.downloadedCollectionId)) {
        await dl.deleteCollection(target.downloadedCollectionId!);
      } else if (target.kind == LibraryCollectionKind.auto) {
        await dl.deleteTracks(target.localTrackIds);
      } else {
        await dl.deleteCollection(target.browseId);
      }
      notify(l10n.menuDownloadDeletedTitle(target.title));
    case _CollectionMenuAction.saveToLibrary:
    case _CollectionMenuAction.removeFromLibrary:
      if (isWebRuntime) {
        if (context.mounted) {
          await showWebAppInstallDialog(context);
        }
        return;
      }
      final saved = action == _CollectionMenuAction.saveToLibrary;
      final changed = await setYtmCollectionInLibrary(
        container,
        notify,
        target,
        saved: saved,
        l10n: l10n,
      );
      if (changed) target.onLibraryChanged?.call(saved: saved);
    case _CollectionMenuAction.pin:
    case _CollectionMenuAction.unpin:
      final notifier = container.read(ytmQuickAccessPinsProvider.notifier);
      final wasPinned = notifier.isPinned(target.pinItem);
      final nowPinned = await notifier.togglePin(target.pinItem);
      if (nowPinned == wasPinned) {
        notify(pinSyncFailed);
        return;
      }
      notify(
        nowPinned
            ? l10n.menuPinnedTitle(target.title)
            : l10n.menuUnpinnedTitle(target.title),
      );
    case _CollectionMenuAction.edit:
      if (!context.mounted) return;
      if (target.onPlaylistChanged != null && target.header != null) {
        final changed = await editYtmPlaylistDetails(
          context,
          ref,
          playlistId: bareYtmPlaylistId(target.browseId),
          header: target.header!,
          fallbackTitle: target.title,
        );
        if (changed) target.onPlaylistChanged!(deleted: false);
      } else {
        unawaited(
          context.push(
            '/browse',
            extra: YtmCollectionRouteArgs(
              title: target.title,
              browseId: target.browseId,
              artworkUrl: target.artworkUrl,
              subtitle: target.subtitle,
              openEditOnLoad: true,
            ),
          ),
        );
      }
    case _CollectionMenuAction.deletePlaylist:
      if (!context.mounted) return;
      EdgeInsetsGeometry? successMargin;
      if (target.onPlaylistChanged != null) {
        final destinationMargin = appMainTabMessageMargin(
          miniPlayerCount: ref.read(miniPlayerCountProvider),
          navCollapsed: ref.read(appNavBarCollapsedProvider),
        );
        final currentMargin = AppMessageInsets.readMarginOf(context)
            ?.resolve(Directionality.of(context));
        successMargin =
            currentMargin != null &&
                currentMargin.bottom > destinationMargin.bottom
            ? currentMargin
            : destinationMargin;
      }
      final deleted = await deleteYtmPlaylist(
        context,
        ref,
        playlistId: bareYtmPlaylistId(target.browseId),
        title: target.title,
        successMargin: successMargin,
      );
      if (deleted) target.onPlaylistChanged?.call(deleted: true);
    case _CollectionMenuAction.toggleArtistSubscription:
      await target.onToggleArtistSubscription?.call();
    case _CollectionMenuAction.artistShuffle:
    case _CollectionMenuAction.artistMix:
      await _playArtist(
        container,
        notify,
        target,
        mix: action == _CollectionMenuAction.artistMix,
        l10n: l10n,
      );
    case _CollectionMenuAction.share:
      try {
        await container.read(ytmShareProvider)(
          ytmCollectionShareUrl(target),
          origin: shareOrigin,
        );
      } catch (e) {
        DeviceLog.write('library', 'share failed kind=${e.runtimeType}');
        notify(l10n.menuShareFailed);
      }
  }
}

Future<bool> _confirmDeleteDownload(
  BuildContext context,
  LibraryCollectionTarget target,
) {
  final body = target.isSmart
      ? context.l10n.downloadsDeleteSmartCollectionMessage(target.title)
      : context.l10n.menuDeleteDownloadedCollectionMessage(target.title);
  return showAppConfirmDialog(
    context,
    title: context.l10n.menuDeleteDownloadTitle,
    message: body,
    confirmLabel: context.l10n.commonDelete,
    destructive: true,
    confirmButtonKey: const Key('collection_delete_download_confirm'),
  );
}

/// ライブラリに保存・削除する。アルバムは見出しの `audioPlaylistId` を使う。
/// Returns whether it worked.
Future<bool> setYtmCollectionInLibrary(
  ProviderContainer container,
  YtmLibraryNotify notify,
  LibraryCollectionTarget target, {
  required bool saved,
  required AppLocalizations l10n,
}) async {
  final api = container.read(ytmPlaylistApiProvider);
  if (api == null) return false;
  try {
    String? playlistId;
    if (target.kind == LibraryCollectionKind.album) {
      final first = await container
          .read(ytmInnerTubeClientProvider)
          .watchBrowseCollection(target.browseId)
          .first;
      playlistId = first.header.audioPlaylistId;
    } else {
      playlistId = bareYtmPlaylistId(target.browseId);
    }
    if (playlistId == null || playlistId.isEmpty) {
      throw const YtmPlaylistException('library_save');
    }
    await api.setCollectionSavedToLibrary(playlistId, saved: saved);
    unawaited(container.read(ytmAccountLibraryProvider.notifier).refresh());
    notify(
      saved
          ? l10n.menuSavedToLibraryTitle(target.title)
          : l10n.menuRemovedFromLibraryTitle(target.title),
    );
    return true;
  } catch (e) {
    DeviceLog.write('library', 'library save failed kind=${e.runtimeType}');
    notify(l10n.menuLibraryChangeFailed);
    return false;
  }
}

/// アーティストの「シャッフル」・「Mix（ラジオ）」の再生先を再生する。
Future<void> _playArtist(
  ProviderContainer container,
  _Notify notify,
  LibraryCollectionTarget target, {
  required bool mix,
  required AppLocalizations l10n,
}) async {
  try {
    final page = await container
        .read(ytmInnerTubeClientProvider)
        .fetchArtist(target.browseId);
    final watch = mix ? page.radio : page.shuffle;
    if (watch == null) {
      notify(l10n.artistNoPlayableTracks);
      return;
    }
    final result = await container
        .read(ytmInnerTubeClientProvider)
        .fetchWatchNext(
          watch.videoId ?? '',
          playlistId: watch.playlistId,
          params: watch.params,
        );
    final queue = [
      for (final t in result.queue)
        if (t.isPlayable) t,
    ];
    if (queue.isEmpty) {
      notify(l10n.artistNoPlayableTracks);
      return;
    }
    container
        .read(quickAccessHiddenProvider.notifier)
        .onCollectionPlayed(target.browseId);
    unawaited(
      container.read(playerControllerProvider.notifier).playQueue(queue),
    );
    container.read(playerOverlayControllerProvider).expand(showLyrics: false);
  } catch (e) {
    DeviceLog.write('library', 'artist play failed kind=${e.runtimeType}');
    notify(l10n.artistPlaybackStartFailed);
  }
}
