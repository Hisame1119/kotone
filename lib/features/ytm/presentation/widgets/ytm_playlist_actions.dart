import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_glass.dart';
import '../../../../app/web_app_install_prompt.dart';

import '../../../../core/diagnostics/device_log.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../settings/presentation/providers/thermal_power_provider.dart';
import '../../data/ytm_playlist_api.dart';
import '../../domain/ytm_models.dart';
import '../providers/ytm_providers.dart';

/// プレイリストの操作を出してよいか（ログイン中で、対応するクライアント）。
/// build の中で使う（依存を登録する）。
bool canEditYtmPlaylists(WidgetRef ref) =>
    ref.watch(authControllerProvider.select((s) => s.isSignedIn)) &&
    ref.watch(ytmPlaylistApiProvider) != null;

/// 操作の処理の中で使う版（依存を登録しない）。
bool canEditYtmPlaylistsNow(WidgetRef ref) =>
    ref.read(authControllerProvider).isSignedIn &&
    ref.read(ytmPlaylistApiProvider) != null;

/// プレイリスト追加・新規作成・ライブラリ保存などの入口を表示してよいか。
/// Web 版ではログイン不要で表示し、タップ時にアプリ導入案内を開く。
bool showsYtmPlaylistAddActions(WidgetRef ref) =>
    isWebRuntime || canEditYtmPlaylists(ref);

/// [showsYtmPlaylistAddActions] の非購読版（イベント処理用）。
bool showsYtmPlaylistAddActionsNow(WidgetRef ref) =>
    isWebRuntime || canEditYtmPlaylistsNow(ref);

void _toast(
  AppMessagePresenter presenter,
  String text, {
  AppMessageSeverity severity = AppMessageSeverity.info,
  EdgeInsetsGeometry? margin,
}) {
  presenter.show(text, severity: severity, margin: margin);
}

/// 画面が先に破棄されても使えるよう、await の前に取っておく。
ProviderContainer _containerOf(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false);

/// ライブラリのプレイリスト一覧を取り直す（端末のキャッシュも更新）。
void refreshYtmLibrary(ProviderContainer container) {
  unawaited(container.read(ytmAccountLibraryProvider.notifier).refresh());
}

/// 入力内容（名前・説明・公開設定）。
class YtmPlaylistDraft {
  const YtmPlaylistDraft({
    required this.title,
    required this.description,
    required this.privacy,
  });

  final String title;
  final String description;
  final YtmPlaylistPrivacy privacy;
}

/// 名前・説明・公開設定の入力ダイアログ（作成・編集で共通）。
Future<YtmPlaylistDraft?> showPlaylistDraftDialog(
  BuildContext context, {
  required String heading,
  required String confirmLabel,
  String initialTitle = '',
  String initialDescription = '',
  YtmPlaylistPrivacy initialPrivacy = YtmPlaylistPrivacy.private,
}) {
  return showDialog<YtmPlaylistDraft>(
    context: context,
    useRootNavigator: true,
    builder: (_) => _PlaylistDraftDialog(
      heading: heading,
      confirmLabel: confirmLabel,
      initialTitle: initialTitle,
      initialDescription: initialDescription,
      initialPrivacy: initialPrivacy,
    ),
  );
}

class _PlaylistDraftDialog extends StatefulWidget {
  const _PlaylistDraftDialog({
    required this.heading,
    required this.confirmLabel,
    required this.initialTitle,
    required this.initialDescription,
    required this.initialPrivacy,
  });

  final String heading;
  final String confirmLabel;
  final String initialTitle;
  final String initialDescription;
  final YtmPlaylistPrivacy initialPrivacy;

  @override
  State<_PlaylistDraftDialog> createState() => _PlaylistDraftDialogState();
}

class _PlaylistDraftDialogState extends State<_PlaylistDraftDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.initialTitle,
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.initialDescription,
  );
  final FocusNode _titleFocus = FocusNode();
  final FocusNode _descriptionFocus = FocusNode();
  late YtmPlaylistPrivacy _privacy = widget.initialPrivacy;
  bool _privacySheetOpen = false;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _titleFocus.dispose();
    _descriptionFocus.dispose();
    super.dispose();
  }

  bool _readEffectiveLowPower(BuildContext context) {
    try {
      return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(effectiveLowPowerProvider);
    } catch (_) {
      return false;
    }
  }

  Future<void> _openPrivacySheet() async {
    if (_privacySheetOpen) return;
    _privacySheetOpen = true;
    final previousFocus = _titleFocus.hasFocus
        ? _titleFocus
        : (_descriptionFocus.hasFocus ? _descriptionFocus : null);
    final l10n = context.l10n;
    final lowPower = _readEffectiveLowPower(context);
    YtmPlaylistPrivacy? picked;
    try {
      picked = await showLiquidGlassOptionSheet<YtmPlaylistPrivacy>(
        context: context,
        sheetKey: const Key('playlist_privacy_sheet'),
        title: l10n.playlistPrivacyField,
        lowPowerMode: lowPower,
        options: [
          for (final p in YtmPlaylistPrivacy.values)
            LiquidGlassOptionItem<YtmPlaylistPrivacy>(
              key: Key('playlist_privacy_option_${p.name}'),
              value: p,
              label: _playlistPrivacyLabel(l10n, p),
              selected: p == _privacy,
            ),
        ],
      );
    } finally {
      _privacySheetOpen = false;
    }

    if (!mounted) return;
    if (picked != null && picked != _privacy) {
      setState(() => _privacy = picked!);
    }
    if (previousFocus != null && previousFocus.canRequestFocus) {
      previousFocus.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            previousFocus.canRequestFocus &&
            !previousFocus.hasFocus) {
          previousFocus.requestFocus();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = _title.text.trim().isNotEmpty;
    final privacyLabel = _playlistPrivacyLabel(context.l10n, _privacy);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.heading),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('playlist_title_field'),
            controller: _title,
            focusNode: _titleFocus,
            autofocus: true,
            maxLength: 150,
            decoration: InputDecoration(
              labelText: context.l10n.playlistTitleField,
            ),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const Key('playlist_description_field'),
            controller: _description,
            focusNode: _descriptionFocus,
            maxLength: 5000,
            maxLines: 3,
            minLines: 1,
            decoration: InputDecoration(
              labelText: context.l10n.playlistDescriptionField,
            ),
          ),
          const SizedBox(height: 8),
          Semantics(
            button: true,
            label: '${context.l10n.playlistPrivacyField}: $privacyLabel',
            excludeSemantics: true,
            child: InkWell(
              key: const Key('playlist_privacy_field'),
              canRequestFocus: false,
              borderRadius: BorderRadius.circular(8),
              onTap: () => unawaited(_openPrivacySheet()),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kMinTapTarget),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: context.l10n.playlistPrivacyField,
                    suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                  child: Text(
                    privacyLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('playlist_draft_confirm'),
          style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: canSubmit
              ? () => Navigator.of(context).pop(
                  YtmPlaylistDraft(
                    title: _title.text.trim(),
                    description: _description.text.trim(),
                    privacy: _privacy,
                  ),
                )
              : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// 新しいプレイリストを作る（[videoId] を指定するとその曲を入れて作る）。
/// 作成したプレイリスト（`VL` の無い ID と名前）を返す。
Future<({String id, String title})?> createYtmPlaylist(
  BuildContext context,
  WidgetRef ref, {
  String? videoId,
}) async {
  if (isWebRuntime) {
    await showWebAppInstallDialog(context);
    return null;
  }
  final api = ref.read(ytmPlaylistApiProvider);
  if (api == null) return null;
  final presenter = AppMessagePresenter.of(context);
  final container = _containerOf(context);
  final l10n = context.l10n;
  final draft = await showPlaylistDraftDialog(
    context,
    heading: l10n.playlistNew,
    confirmLabel: l10n.playlistCreateAction,
  );
  if (draft == null) return null;
  try {
    final id = await api.createPlaylist(
      title: draft.title,
      description: draft.description,
      privacy: draft.privacy,
      videoIds: [?videoId],
    );
    _toast(
      presenter,
      videoId == null
          ? l10n.playlistCreatedTitle(draft.title)
          : l10n.playlistCreatedAndAddedTitle(draft.title),
      severity: AppMessageSeverity.success,
    );
    container.read(ytmCreatedPlaylistsProvider.notifier).add(id);
    refreshYtmLibrary(container);
    return (id: id, title: draft.title);
  } catch (e) {
    DeviceLog.write('playlist', 'create ui failed kind=${e.runtimeType}');
    _toast(
      presenter,
      l10n.playlistCreateFailed,
      severity: AppMessageSeverity.error,
    );
    return null;
  }
}

/// 「プレイリストに追加」シート（自分のプレイリストと新規作成）。
Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  YtmTrack track,
) async {
  if (isWebRuntime) {
    await showWebAppInstallDialog(context);
    return;
  }
  final api = ref.read(ytmPlaylistApiProvider);
  if (api == null || track.videoId.isEmpty) return;
  final presenter = AppMessagePresenter.of(context);
  final container = _containerOf(context);
  final choice = await showLiquidGlassSheet<Object>(
    context: context,
    builder: (_) => _AddToPlaylistSheet(api: api, videoId: track.videoId),
  );
  if (!context.mounted || choice == null) return;
  if (choice == _newPlaylistChoice) {
    await createYtmPlaylist(context, ref, videoId: track.videoId);
    return;
  }
  if (choice is! YtmPlaylistOption) return;
  await addTrackToYtmPlaylist(
    context,
    container: container,
    api: api,
    playlistId: choice.playlistId,
    playlistTitle: choice.title,
    track: track,
    presenter: presenter,
  );
}

/// 追加の結果。
enum YtmPlaylistAddOutcome { added, cancelled, failed }

/// 重複を確かめてから [track] を追加する（シート・おすすめ・検索で共通）。
/// [knownVideoIds] を渡すと、その集合で重複を判定する（画面に読み込み済みの
/// 曲など）。null なら、そのプレイリストの中身を読んで確かめる。
/// 追加できたら [onAdded] に追加した行の setVideoId（不明なら null）を渡す。
Future<YtmPlaylistAddOutcome> addTrackToYtmPlaylist(
  BuildContext context, {
  required ProviderContainer container,
  required YtmPlaylistApi api,
  required String playlistId,
  required String playlistTitle,
  required YtmTrack track,
  Set<String>? knownVideoIds,
  void Function(String? setVideoId)? onAdded,
  bool showSuccessToast = true,
  ScaffoldMessengerState? messenger,
  AppMessagePresenter? presenter,
}) async {
  final resolvedPresenter =
      presenter ??
      (messenger != null
          ? AppMessagePresenter.fromMessenger(
              messenger,
              margin: context.mounted
                  ? AppMessageInsets.readMarginOf(context)
                  : null,
            )
          : (context.mounted
                ? AppMessagePresenter.of(context)
                : AppMessagePresenter.fromMessenger(null)));
  final l10n = context.l10n;
  bool alreadyAdded;
  if (knownVideoIds != null) {
    alreadyAdded = knownVideoIds.contains(track.videoId);
  } else {
    // 公式の応答には「すでに入っているか」が無いので、中身を読んで確かめる。
    final checking = resolvedPresenter.show(
      l10n.playlistChecking,
      severity: AppMessageSeverity.info,
      duration: const Duration(seconds: 15),
    );
    try {
      final items = await container
          .read(ytmInnerTubeClientProvider)
          .fetchBrowseTracks(ytmPlaylistBrowseId(playlistId));
      alreadyAdded = items.any((t) => t.videoId == track.videoId);
    } catch (e) {
      // 確かめられなくても追加はできる（重複は画面から削除できる）。
      DeviceLog.write(
        'playlist',
        'duplicate check failed kind=${e.runtimeType}',
      );
      alreadyAdded = false;
    } finally {
      closeAppMessageController(checking);
    }
  }
  if (alreadyAdded) {
    // 確認には画面が要る。離れていたら追加しない（重複を黙って入れない）。
    if (!context.mounted) return YtmPlaylistAddOutcome.cancelled;
    final again = await showAppConfirmDialog(
      context,
      title: context.l10n.playlistAlreadyAddedTitle,
      message: context.l10n.playlistAlreadyAddedMessage(playlistTitle),
      confirmLabel: context.l10n.playlistAddAction,
      confirmButtonKey: const Key('playlist_duplicate_confirm'),
    );
    if (!again) return YtmPlaylistAddOutcome.cancelled;
  }
  try {
    final setVideoId = await api.addToPlaylist(
      playlistId,
      track.videoId,
      allowDuplicate: alreadyAdded,
    );
    onAdded?.call(setVideoId);
    if (showSuccessToast) {
      _toast(
        resolvedPresenter,
        l10n.playlistAddedToTitle(playlistTitle),
        severity: AppMessageSeverity.success,
      );
    }
    return YtmPlaylistAddOutcome.added;
  } catch (e) {
    DeviceLog.write('playlist', 'add ui failed kind=${e.runtimeType}');
    _toast(
      resolvedPresenter,
      l10n.playlistAddFailed,
      severity: AppMessageSeverity.error,
    );
    return YtmPlaylistAddOutcome.failed;
  }
}

final Object _newPlaylistChoice = Object();

class _AddToPlaylistSheet extends StatefulWidget {
  const _AddToPlaylistSheet({required this.api, required this.videoId});

  final YtmPlaylistApi api;
  final String videoId;

  @override
  State<_AddToPlaylistSheet> createState() => _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends State<_AddToPlaylistSheet> {
  late final Future<List<YtmPlaylistOption>> _options = widget.api
      .fetchAddToPlaylistOptions(widget.videoId);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                context.l10n.playlistAddTitle,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ListTile(
              key: const Key('playlist_sheet_new'),
              leading: const Icon(Icons.add_rounded),
              title: Text(context.l10n.playlistNew),
              onTap: () => Navigator.of(context).pop(_newPlaylistChoice),
            ),
            const Divider(height: 1),
            Flexible(
              child: FutureBuilder<List<YtmPlaylistOption>>(
                future: _options,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snapshot.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(context.l10n.playlistLoadFailed),
                    );
                  }
                  final options = snapshot.data ?? const [];
                  if (options.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(context.l10n.playlistNoAddable),
                    );
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    itemCount: options.length,
                    itemBuilder: (context, i) {
                      final o = options[i];
                      return ListTile(
                        key: Key('playlist_sheet_option_$i'),
                        leading: const Icon(Icons.queue_music_rounded),
                        title: Text(o.title),
                        onTap: () => Navigator.of(context).pop(o),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 自分のプレイリストの名前・説明・公開設定を変える。変えたら true。
Future<bool> editYtmPlaylistDetails(
  BuildContext context,
  WidgetRef ref, {
  required String playlistId,
  required YtmCollectionHeader header,
  String? fallbackTitle,
}) async {
  final api = ref.read(ytmPlaylistApiProvider);
  if (api == null) return false;
  final presenter = AppMessagePresenter.of(context);
  final container = _containerOf(context);
  final l10n = context.l10n;
  final oldTitle = header.title ?? fallbackTitle ?? '';
  final oldDescription = header.description ?? '';
  final oldPrivacy =
      YtmPlaylistPrivacy.fromApi(header.privacy) ?? YtmPlaylistPrivacy.private;
  final draft = await showPlaylistDraftDialog(
    context,
    heading: l10n.playlistEditTitle,
    confirmLabel: l10n.commonSave,
    initialTitle: oldTitle,
    initialDescription: oldDescription,
    initialPrivacy: oldPrivacy,
  );
  if (draft == null) return false;
  try {
    await api.editPlaylistDetails(
      playlistId,
      title: draft.title != oldTitle ? draft.title : null,
      description: draft.description != oldDescription
          ? draft.description
          : null,
      privacy: draft.privacy != oldPrivacy ? draft.privacy : null,
    );
    _toast(
      presenter,
      l10n.playlistUpdated,
      severity: AppMessageSeverity.success,
    );
    refreshYtmLibrary(container);
    return true;
  } catch (e) {
    DeviceLog.write('playlist', 'edit ui failed kind=${e.runtimeType}');
    _toast(
      presenter,
      l10n.playlistUpdateFailed,
      severity: AppMessageSeverity.error,
    );
    return false;
  }
}

/// 確認してから自分のプレイリストを削除する。削除したら true。
///
/// 削除後に現在画面を閉じる導線（プレイリスト詳細画面など）では、戻り先の
/// 下部クローム（タブバー＋ミニプレイヤー）も避ける余白を [successMargin] で渡す。
Future<bool> deleteYtmPlaylist(
  BuildContext context,
  WidgetRef ref, {
  required String playlistId,
  required String title,
  EdgeInsetsGeometry? successMargin,
}) async {
  final api = ref.read(ytmPlaylistApiProvider);
  if (api == null) return false;
  final presenter = AppMessagePresenter.of(context);
  final container = _containerOf(context);
  final l10n = context.l10n;
  final ok = await showAppConfirmDialog(
    context,
    title: l10n.playlistDeleteConfirmTitle,
    message: l10n.playlistDeleteConfirmMessage(title),
    confirmLabel: l10n.commonDelete,
    destructive: true,
    confirmButtonKey: const Key('playlist_delete_confirm'),
  );
  if (!ok) return false;
  try {
    await api.deletePlaylist(playlistId);
    _toast(
      presenter,
      l10n.playlistDeletedTitle(title),
      severity: AppMessageSeverity.success,
      margin: successMargin,
    );
    container
        .read(ytmCreatedPlaylistsProvider.notifier)
        .remove(bareYtmPlaylistId(playlistId));
    refreshYtmLibrary(container);
    unawaited(
      container
          .read(ytmQuickAccessPinsProvider.notifier)
          .unpinBrowseId(ytmPlaylistBrowseId(playlistId)),
    );
    return true;
  } catch (e) {
    DeviceLog.write('playlist', 'delete ui failed kind=${e.runtimeType}');
    _toast(
      presenter,
      l10n.playlistDeleteFailed,
      severity: AppMessageSeverity.error,
    );
    return false;
  }
}

String _playlistPrivacyLabel(
  AppLocalizations l10n,
  YtmPlaylistPrivacy privacy,
) {
  return switch (privacy) {
    YtmPlaylistPrivacy.private => l10n.playlistPrivacyPrivate,
    YtmPlaylistPrivacy.unlisted => l10n.playlistPrivacyUnlisted,
    YtmPlaylistPrivacy.public => l10n.playlistPrivacyPublic,
  };
}
