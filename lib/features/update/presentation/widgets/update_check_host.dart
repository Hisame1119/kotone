import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/router.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../settings/presentation/providers/app_locale_provider.dart';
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
    if (kIsWeb || !_checkEnabled || _checked) return;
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
      final languageCode = ref
          .read(appLocaleProvider)
          .effectiveLanguageCode(
            WidgetsBinding.instance.platformDispatcher.locale,
          );
      if (previousBuild != null) {
        // 取れなければ（オフラインなど）更新内容なしで報告だけ出す。
        changelog = await checker.fetchChangelog();
        changelogFetched = true;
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
              version: info.version,
              releaseNotes: installedNotes,
              isJapanese: languageCode.toLowerCase() == 'ja',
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

      final latest = await checker.check(currentBuildNumber: currentBuild);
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
          isJapanese: languageCode.toLowerCase() == 'ja',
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
        await launchUrl(
          Uri.parse(downloadPageUrlFor(latest.channel)),
          mode: LaunchMode.externalApplication,
        );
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
  const _UpdatedDialog({
    required this.version,
    required this.releaseNotes,
    required this.isJapanese,
  });

  final String version;
  final List<UpdateNotesEntry> releaseNotes;
  final bool isJapanese;

  @override
  Widget build(BuildContext context) {
    final notes = releaseNotes;
    final surface = context.kotoneTheme;
    final l10n = context.l10n;
    return AlertDialog(
      backgroundColor: surface.isDark
          ? const Color(0xFF17171F)
          : surface.cardBg,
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
            _ReleaseNotesList(notes: notes, isJapanese: isJapanese),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonClose),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.commonDetails),
        ),
      ],
    );
  }
}

/// 版ごとの更新内容の一覧（高さを抑えてスクロールする）。
class _ReleaseNotesList extends StatelessWidget {
  const _ReleaseNotesList({required this.notes, required this.isJapanese});

  final List<UpdateNotesEntry> notes;
  final bool isJapanese;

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
              _ReleaseNotesVersionSection(
                entry: notes[i],
                isJapanese: isJapanese,
              ),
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
    required this.isJapanese,
    required this.onDontShowAgainChanged,
  });

  final LatestVersion latest;
  final List<UpdateNotesEntry> releaseNotes;
  final bool isJapanese;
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
      backgroundColor: surface.isDark
          ? const Color(0xFF17171F)
          : surface.cardBg,
      title: Text(l10n.updateAvailableTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.updateAvailableMessage(latest.version),
            style: TextStyle(fontSize: 13, color: surface.fg(0.70)),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            _ReleaseNotesList(notes: notes, isJapanese: widget.isJapanese),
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
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonLater),
        ),
        FilledButton(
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
  const _ReleaseNotesVersionSection({
    required this.entry,
    required this.isJapanese,
  });

  final UpdateNotesEntry entry;
  final bool isJapanese;

  @override
  Widget build(BuildContext context) {
    final headerText = entry.legacySummary
        ? (isJapanese
              ? 'バージョン ${entry.version}（${entry.version} までの変更のまとめ）'
              : 'Version ${entry.version} (Summary up to ${entry.version})')
        : (isJapanese ? 'バージョン ${entry.version}' : 'Version ${entry.version}');

    final groups = <({String label, List<String> items})>[
      if (entry.notes.newItems.isNotEmpty)
        (label: isJapanese ? '新機能' : 'New', items: entry.notes.newItems),
      if (entry.notes.improvedItems.isNotEmpty)
        (
          label: isJapanese ? '改善' : 'Improved',
          items: entry.notes.improvedItems,
        ),
      if (entry.notes.fixedItems.isNotEmpty)
        (label: isJapanese ? '修正' : 'Fixed', items: entry.notes.fixedItems),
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
