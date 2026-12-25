import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/router.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../settings/presentation/providers/app_locale_provider.dart';
import '../../../tv/presentation/widgets/tv_update_dialog.dart';
import '../../data/update_checker.dart';
import '../../domain/update_models.dart';
import '../providers/update_providers.dart';

/// 起動時に1回だけ最新版を確認し、新しければポップアップを出すホスト。
///
/// 更新後の初回起動では更新報告を先に表示する。Web 版は再デプロイで
/// 常に最新になるため対象外。取得失敗時は沈黙する。
class UpdateCheckHost extends ConsumerStatefulWidget {
  const UpdateCheckHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<UpdateCheckHost> createState() => _UpdateCheckHostState();

  @visibleForTesting
  static void resetCheckedForTest() => _UpdateCheckHostState._checked = false;

  /// テスト（debug 実行）でも確認を有効にする。
  @visibleForTesting
  static void enableCheckForTest({bool enabled = true}) =>
      _UpdateCheckHostState._checkEnabled = enabled;
}

class _UpdateCheckHostState extends ConsumerState<UpdateCheckHost> {
  /// 起動1回に留めるガード。再生成されても再確認しない。
  static bool _checked = false;

  /// 確認を行うビルドか。テストでは有効化する。
  static bool _checkEnabled = !kDebugMode;

  @override
  void initState() {
    super.initState();
    // Web は再デプロイで常に最新。開発ビルド（flutter run 等）はビルド番号が
    // 1 のままで毎回「新しい版」と判定されるため、リリースビルドのみ確認する。
    if (isWebRuntime || !_checkEnabled || _checked) return;
    _checked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    try {
      final info = await ref.read(packageInfoProvider.future);
      final currentBuild = int.tryParse(info.buildNumber);
      if (currentBuild == null) return;
      final checker = ref.read(updateCheckerProvider);

      // 更新報告はローカル判定のみで、オフラインでも表示する。
      // 判定すると記録が進むため、表示先（ナビゲータ）が用意できている
      // ときだけ判定する。用意できていなければ次回起動へ持ち越す。
      final reportContext = _navigatorContext();
      final previousBuild = reportContext == null
          ? null
          : await checker.consumeUpdateReportPreviousBuild(
              currentBuildNumber: currentBuild,
            );
      // 取得した changelog は、このあとの新版通知でも使い回す。
      ChangelogFeed? changelog;
      var changelogFetched = false;
      // 更新情報は日英のみ。解決済みロケールが日本語のときだけ日本語版、
      // それ以外（ko 等を含む）は英語版を出す。ダイアログのUI文言は
      // 表示言語のままなので、本文だけ英語になる混在を許容する。
      final resolvedLocale = ref
          .read(appLocaleProvider)
          .effectiveLocale(
            platformLocales: WidgetsBinding.instance.platformDispatcher.locales,
            supportedLocales: AppLocalizations.supportedLocales,
          );
      final languageCode = resolvedLocale.languageCode == 'ja' ? 'ja' : 'en';
      // 安定版ビルド番号は、入っているビルドの素性判定と記録の更新に使う。
      var stableFetched = false;
      if (previousBuild != null) {
        // 取れなければ（オフラインなど）更新内容なしで報告だけ出す。
        // 安定版情報も並行取得し、安定版へ更新した直後に古い記録で
        // 早期版と誤表示しないよう、報告の判定は取得直後の値だけを使う
        // （取れなければ不明＝通常表記。記録へは倒さない）。
        final fetched = await Future.wait<Object?>([
          checker.fetchChangelog(),
          checker.fetchStableBuildNumber(),
        ]);
        changelog = fetched[0] as ChangelogFeed?;
        final stableBuild = fetched[1] as int?;
        stableFetched = true;
        // 記録が更新されたので、取得前に古い記録で判定済みの
        // バージョン行も再判定させる（再起動まで誤表示が残らないように）。
        if (mounted) ref.invalidate(installedBuildChannelProvider);
        changelogFetched = true;
        final installedChannel = resolveInstalledBuildChannel(
          embedded: ref.read(embeddedBuildChannelProvider),
          currentBuildNumber: currentBuild,
          stableBuildNumber: stableBuild,
        );
        final installedNotes = selectReleaseNotesSinceUpdate(
          previousBuildNumber: previousBuild,
          currentBuildNumber: currentBuild,
          languageCode: languageCode,
          changelog: changelog,
        );
        final context = _navigatorContext();
        if (context != null && context.mounted) {
          final viewChangelog = await showDialog<bool>(
            context: context,
            builder: (context) => _UpdatedDialog(
              version: displayVersionForBuildChannel(
                info.version,
                installedChannel,
              ),
              releaseNotes: installedNotes,
            ),
          );
          if (viewChangelog == true) {
            // ブラウザ起動に失敗しても新版通知の確認は続ける。
            try {
              await launchUrl(
                Uri.parse(changelogUrl),
                mode: LaunchMode.externalApplication,
              );
            } catch (_) {}
          }
        }
      }

      // 早めの受け取り方でも安定版ビルド番号の記録を最新化し、
      // 設定のバージョン行の素性判定が古い記録に引きずられないようにする。
      final checked = await Future.wait<Object?>([
        checker.check(currentBuildNumber: currentBuild),
        if (!stableFetched) checker.fetchStableBuildNumber(),
      ]);
      final latest = checked[0] as LatestVersion?;
      // 通常の確認・安定版取得のどちらでも記録が更新され得るため、
      // 取得前に古い記録で判定済みのバージョン行を再判定させる。
      if (mounted) ref.invalidate(installedBuildChannelProvider);
      if (latest == null) return;
      if (!changelogFetched || changelog == null) {
        changelog = await checker.fetchChangelog();
      }
      final context = _navigatorContext();
      if (context == null || !context.mounted) return;
      final releaseNotes = selectReleaseNotesForUpdate(
        latest: latest,
        currentBuildNumber: currentBuild,
        languageCode: languageCode,
        changelog: changelog,
      );
      // 背景タップ・戻るボタンでは pop 結果が null になるため、
      // チェック状態はダイアログ外で保持する。
      var dontShowAgain = false;
      final download = await showDialog<bool>(
        context: context,
        builder: (context) => _UpdateDialog(
          latest: latest,
          releaseNotes: releaseNotes,
          onDontShowAgainChanged: (value) => dontShowAgain = value,
        ),
      );
      if (dontShowAgain) {
        // 記憶に失敗してもダウンロード遷移は止めない。
        try {
          await checker.recordDismissed(
            latest.buildNumber,
            channel: latest.channel,
          );
        } catch (_) {}
      }
      if (download == true) {
        if (ref.read(isTvModeProvider) && context.mounted) {
          await showTvUpdateDialog(
            context,
            latest: latest,
            currentBuildNumber: currentBuild,
          );
        } else {
          await launchUrl(
            Uri.parse(downloadPageUrlFor(latest.channel)),
            mode: LaunchMode.externalApplication,
          );
        }
      }
    } catch (_) {
      // 確認の失敗で起動体験を壊さない。
    }
  }

  BuildContext? _navigatorContext() {
    final context = ref.read(rootNavigatorKeyProvider).currentContext;
    if (context == null || !context.mounted) return null;
    return context;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _UpdatedDialog extends StatelessWidget {
  const _UpdatedDialog({required this.version, required this.releaseNotes});

  final String version;
  final List<UpdateNotesEntry> releaseNotes;

  @override
  Widget build(BuildContext context) {
    final notes = releaseNotes;
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.updateUpdatedTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.updateUpdatedMessage(version),
            style: TextStyle(fontSize: 13, color: surface.fg(0.70)),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            _ReleaseNotesList(notes: notes),
          ],
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonClose),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.commonDetails),
        ),
      ],
    );
  }
}

/// 版ごとの更新内容の一覧（高さを抑えてスクロールする）。
class _ReleaseNotesList extends StatelessWidget {
  const _ReleaseNotesList({required this.notes});

  final List<UpdateNotesEntry> notes;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 280),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < notes.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              _ReleaseNotesVersionSection(entry: notes[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.latest,
    required this.releaseNotes,
    required this.onDontShowAgainChanged,
  });

  final LatestVersion latest;
  final List<UpdateNotesEntry> releaseNotes;
  final ValueChanged<bool> onDontShowAgainChanged;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _dontShowAgain = false;

  @override
  Widget build(BuildContext context) {
    final latest = widget.latest;
    final notes = widget.releaseNotes;
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.updateAvailableTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            // 早期版は 0.2.2-nightly (beta) と差別化して表示する。
            l10n.updateAvailableMessage(latest.displayVersion),
            style: TextStyle(fontSize: 13, color: surface.fg(0.70)),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            _ReleaseNotesList(notes: notes),
          ] else if (latest.commitTitle.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              latest.commitTitle,
              style: TextStyle(fontSize: 12, color: surface.fg(0.54)),
            ),
          ],
          const SizedBox(height: 12),
          InkWell(
            onTap: () => _setDontShowAgain(!_dontShowAgain),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: Checkbox(
                    value: _dontShowAgain,
                    onChanged: (value) => _setDontShowAgain(value ?? false),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    l10n.updateDontShowAgain,
                    style: TextStyle(fontSize: 12, color: surface.fg(0.70)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonLater),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.commonDownload),
        ),
      ],
    );
  }

  void _setDontShowAgain(bool value) {
    setState(() => _dontShowAgain = value);
    widget.onDontShowAgainChanged(value);
  }
}

class _ReleaseNotesVersionSection extends StatelessWidget {
  const _ReleaseNotesVersionSection({required this.entry});

  final UpdateNotesEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // 早期版の見出しも本文と同じく -nightly 付きで差別化する。
    final headerText = entry.legacySummary
        ? l10n.updateReleaseNotesVersionSummary(entry.displayVersion)
        : l10n.updateReleaseNotesVersion(entry.displayVersion);

    final groups = <({String label, List<String> items})>[
      if (entry.notes.newItems.isNotEmpty)
        (label: l10n.updateReleaseNotesNew, items: entry.notes.newItems),
      if (entry.notes.improvedItems.isNotEmpty)
        (
          label: l10n.updateReleaseNotesImproved,
          items: entry.notes.improvedItems,
        ),
      if (entry.notes.fixedItems.isNotEmpty)
        (label: l10n.updateReleaseNotesFixed, items: entry.notes.fixedItems),
    ];

    final surface = context.kotoneTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          headerText,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: surface.foreground,
          ),
        ),
        for (final group in groups) ...[
          const SizedBox(height: 6),
          Text(
            group.label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: surface.fg(0.70),
            ),
          ),
          const SizedBox(height: 3),
          for (final item in group.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '• ',
                    style: TextStyle(fontSize: 12, color: surface.fg(0.60)),
                  ),
                  Expanded(child: _InlineCodeText(text: item)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// 平文テキストを描画する（HTML は解釈せず、行内の `` `code` `` だけ等幅にする）。
class _InlineCodeText extends StatelessWidget {
  const _InlineCodeText({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final baseStyle = TextStyle(
      fontSize: 12,
      height: 1.35,
      color: surface.fg(0.60),
    );
    final codeStyle = TextStyle(
      fontSize: 11.5,
      height: 1.35,
      fontFamily: 'monospace',
      color: surface.fg(0.75),
    );
    final spans = _buildSpans(text, codeStyle);
    if (spans.length == 1 && spans.first.style == null) {
      return Text(text, style: baseStyle);
    }
    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }

  static List<TextSpan> _buildSpans(String input, TextStyle codeStyle) {
    final spans = <TextSpan>[];
    var cursor = 0;
    while (cursor < input.length) {
      final start = input.indexOf('`', cursor);
      if (start < 0) {
        spans.add(TextSpan(text: input.substring(cursor)));
        break;
      }
      final end = input.indexOf('`', start + 1);
      if (end < 0) {
        spans.add(TextSpan(text: input.substring(cursor)));
        break;
      }
      if (start > cursor) {
        spans.add(TextSpan(text: input.substring(cursor, start)));
      }
      final code = input.substring(start + 1, end);
      if (code.isNotEmpty) {
        spans.add(TextSpan(text: code, style: codeStyle));
      } else {
        spans.add(const TextSpan(text: '``'));
      }
      cursor = end + 1;
    }
    return spans.isEmpty ? [TextSpan(text: input)] : spans;
  }
}
