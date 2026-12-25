import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/app_messages.dart';
import '../../../app/app_theme.dart';
import '../../../core/diagnostics/device_log.dart';
import '../../../l10n/app_l10n.dart';
import '../../settings/presentation/sheet/sheet_route.dart';
import '../domain/feedback_models.dart';
import 'providers/feedback_providers.dart';

/// アプリ内フィードバックフォーム。
///
/// 種別・本文（必須）・連絡先（任意）と、自動添付情報・診断ログの
/// 確認を 1 画面に置く。送信失敗時は下書きを端末内に保持して
/// 再送でき、成功時に下書きを削除する。成功表示は受け付けたこと
/// だけを伝え、Issue 化や返信は約束しない。
class FeedbackFormPage extends ConsumerStatefulWidget {
  const FeedbackFormPage({
    super.key,
    this.diagnosticsTextProvider = DeviceLog.dump,
  });

  /// 診断ログの取得処理。テストでは差し替える。
  final String Function() diagnosticsTextProvider;

  @override
  ConsumerState<FeedbackFormPage> createState() => _FeedbackFormPageState();
}

class _FeedbackFormPageState extends ConsumerState<FeedbackFormPage> {
  final TextEditingController _bodyController = TextEditingController();
  final TextEditingController _contactController = TextEditingController();

  FeedbackType _type = FeedbackType.bug;
  bool _includeDiagnostics = true;
  bool _submitting = false;
  bool _submitted = false;
  bool _draftRestored = false;
  bool _bodyTouched = false;
  FeedbackSubmitError? _error;

  /// 下書きの保存時刻。復元時は元の保存時刻を保持し、実編集の
  /// ときだけ更新する（復元しただけで30日期限が延びないように）。
  DateTime? _draftSavedAt;

  /// 下書き復元中はコントローラのリスナー発火で保存し直さない。
  bool _restoringDraft = false;

  /// 開いた時点の診断ログ。内容確認で見えるものと送信するものを
  /// 一致させるため、フォームを開いている間は固定する。
  late String _diagnosticsSnapshot;

  @override
  void initState() {
    super.initState();
    _diagnosticsSnapshot = widget.diagnosticsTextProvider();
    _bodyController.addListener(_onDraftChanged);
    _contactController.addListener(_onDraftChanged);
    unawaited(_loadDraft());
  }

  @override
  void dispose() {
    _bodyController.dispose();
    _contactController.dispose();
    super.dispose();
  }

  Future<void> _loadDraft() async {
    final draft = await ref.read(feedbackDraftStoreProvider).load();
    if (!mounted || draft == null) return;
    // 読み込み前に利用者が入力を始めていたら、その入力を優先する。
    if (_bodyController.text.isNotEmpty || _contactController.text.isNotEmpty) {
      return;
    }
    _restoringDraft = true;
    try {
      setState(() {
        _type = draft.type;
        _includeDiagnostics = draft.includeDiagnostics;
        _draftRestored = true;
        _draftSavedAt = draft.savedAt;
        _bodyController.text = draft.body;
        _contactController.text = draft.contact;
      });
    } finally {
      _restoringDraft = false;
    }
  }

  FeedbackDraft _currentDraft() => FeedbackDraft(
    type: _type,
    body: _bodyController.text,
    contact: _contactController.text,
    includeDiagnostics: _includeDiagnostics,
    savedAt: _draftSavedAt ?? DateTime.now(),
  );

  /// 実編集のときだけ保存時刻を更新する。
  void _markDraftEdited() {
    _draftSavedAt = DateTime.now();
  }

  void _onDraftChanged() {
    if (_restoringDraft) return;
    if (_submitting || _submitted) {
      // 送信中・送信済みの変更で下書きを復活させない。
      if (mounted) setState(() {});
      return;
    }
    _markDraftEdited();
    unawaited(ref.read(feedbackDraftStoreProvider).save(_currentDraft()));
    // 文字数カウンタと必須エラーの表示を入力に追従させる。
    if (mounted) setState(() {});
  }

  void _saveDraft() {
    // 送信中・送信済みは保存しない。送信失敗時の保存は、送信中
    // フラグを下ろしてから呼ぶことで残す。
    if (_submitting || _submitted) return;
    unawaited(ref.read(feedbackDraftStoreProvider).save(_currentDraft()));
  }

  String? get _preparedDiagnostics {
    if (!_includeDiagnostics) return null;
    final token = ref.read(feedbackVerificationTokenProvider);
    return prepareFeedbackDiagnostics(
      _diagnosticsSnapshot,
      knownSecrets: [?token],
    );
  }

  Future<void> _submit() async {
    if (_submitting || _submitted) return;
    final body = _bodyController.text;
    final contact = _contactController.text;
    setState(() {
      _bodyTouched = true;
      _error = null;
    });
    if (body.trim().isEmpty) return;
    if (body.length > feedbackBodyMaxChars ||
        contact.length > feedbackContactMaxChars) {
      setState(() => _error = FeedbackSubmitError.invalid);
      _saveDraft();
      return;
    }
    _saveDraft();
    setState(() => _submitting = true);
    FeedbackEnvironment environment;
    try {
      environment = await ref.read(feedbackEnvironmentProvider.future);
    } catch (_) {
      // 環境情報が取れなくても本文は送れる。自動添付なしで送る。
      environment = const FeedbackEnvironment();
    }
    final error = await ref
        .read(feedbackClientProvider)
        .submit(
          FeedbackSubmission(
            type: _type,
            body: body,
            contact: contact,
            environment: environment,
            diagnostics: _preparedDiagnostics,
          ),
          verificationToken: ref.read(feedbackVerificationTokenProvider),
        );
    if (!mounted) return;
    if (error == null) {
      await ref.read(feedbackDraftStoreProvider).clear();
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitted = true;
        _draftSavedAt = null;
        _error = null;
      });
    } else {
      // 失敗時は下書きを残し、そのまま再送できるようにする。
      setState(() {
        _submitting = false;
        _error = error;
      });
      _saveDraft();
    }
  }

  String _errorText(AppLocalizations l10n, FeedbackSubmitError error) {
    return switch (error) {
      FeedbackSubmitError.rateLimited => l10n.feedbackErrorRateLimited,
      FeedbackSubmitError.tooLarge => l10n.feedbackErrorTooLarge,
      FeedbackSubmitError.invalid => l10n.feedbackErrorInvalid,
      FeedbackSubmitError.unauthorized => l10n.feedbackErrorUnauthorized,
      FeedbackSubmitError.closed => l10n.feedbackErrorClosed,
      FeedbackSubmitError.server => l10n.feedbackErrorServer,
      FeedbackSubmitError.network => l10n.feedbackErrorNetwork,
    };
  }

  String _typeLabel(AppLocalizations l10n, FeedbackType type) {
    return switch (type) {
      FeedbackType.bug => l10n.feedbackTypeBug,
      FeedbackType.feature => l10n.feedbackTypeFeature,
      FeedbackType.improvement => l10n.feedbackTypeImprovement,
      FeedbackType.other => l10n.feedbackTypeOther,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    if (_submitted) {
      return SheetPage(
        pageKey: const Key('settings_feedback_form_page'),
        title: l10n.settingsFeedbackReportTitle,
        children: [
          SettingsGroup(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 18,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 32,
                      color: surface.accent,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.feedbackSuccessBody,
                      key: const Key('feedback_success_text'),
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.5,
                        color: surface.foreground,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      key: const Key('feedback_success_close_btn'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: Text(l10n.commonClose),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      );
    }

    final environment = ref.watch(feedbackEnvironmentProvider);
    final bodyEmpty = _bodyController.text.trim().isEmpty;
    final showBodyError = _bodyTouched && bodyEmpty;

    return SheetPage(
      pageKey: const Key('settings_feedback_form_page'),
      title: l10n.settingsFeedbackReportTitle,
      children: [
        if (_draftRestored)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              l10n.feedbackDraftRestored,
              key: const Key('feedback_draft_restored_text'),
              style: TextStyle(fontSize: 12.5, color: surface.fg(0.60)),
            ),
          ),
        SettingsGroup(
          children: [
            SettingsSelectionTile<FeedbackType>(
              tileKeyName: 'feedback_type_tile',
              titleBuilder: (context) => context.l10n.feedbackTypeLabel,
              optionsBuilder: (context) => [
                for (final type in FeedbackType.values)
                  SettingsSelectionOption(
                    value: type,
                    label: _typeLabel(context.l10n, type),
                    keyName: 'feedback_type_${type.apiValue}',
                  ),
              ],
              selectedValue: _type,
              enabled: !_submitting,
              onSelected: (value) {
                if (_submitting || _submitted) return;
                setState(() => _type = value);
                _markDraftEdited();
                _saveDraft();
              },
            ),
          ],
        ),
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.feedbackBodyLabel,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: surface.foreground,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('feedback_body_field'),
                    controller: _bodyController,
                    enabled: !_submitting,
                    minLines: 5,
                    maxLines: 10,
                    maxLength: feedbackBodyMaxChars,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    decoration: InputDecoration(
                      hintText: l10n.feedbackBodyHint,
                      border: const OutlineInputBorder(),
                      counterText:
                          '${_bodyController.text.length} / '
                          '$feedbackBodyMaxChars',
                      errorText: showBodyError
                          ? l10n.feedbackBodyRequired
                          : null,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.feedbackContactLabel,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: surface.foreground,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('feedback_contact_field'),
                    controller: _contactController,
                    enabled: !_submitting,
                    autocorrect: false,
                    maxLength: feedbackContactMaxChars,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      counterText:
                          '${_contactController.text.length} / '
                          '$feedbackContactMaxChars',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.feedbackContactNote,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: surface.fg(0.58),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsGroup(
          header: l10n.feedbackAttachTitle,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: environment.when(
                data: (env) => Text(
                  _attachText(l10n, env),
                  key: const Key('feedback_attach_text'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: surface.fg(0.75),
                  ),
                ),
                loading: () => Text(
                  '…',
                  key: const Key('feedback_attach_loading_text'),
                  style: TextStyle(fontSize: 13, color: surface.fg(0.55)),
                ),
                error: (_, _) => Text(
                  _attachText(l10n, const FeedbackEnvironment()),
                  key: const Key('feedback_attach_error_text'),
                  style: TextStyle(fontSize: 13, color: surface.fg(0.55)),
                ),
              ),
            ),
            SettingsSwitchTile(
              key: const Key('feedback_diagnostics_switch'),
              title: l10n.feedbackDiagnosticsTitle,
              subtitle: l10n.feedbackDiagnosticsSubtitle,
              value: _includeDiagnostics,
              onChanged: _submitting
                  ? null
                  : (value) {
                      setState(() => _includeDiagnostics = value);
                      _markDraftEdited();
                      _saveDraft();
                    },
            ),
            SettingsTile(
              key: const Key('feedback_diagnostics_view_tile'),
              leadingIcon: Icons.article_outlined,
              title: l10n.feedbackDiagnosticsView,
              showChevron: true,
              onTap: () => pushSheetPage(
                context,
                (_) => _FeedbackDiagnosticsPage(
                  text: _preparedDiagnostics ?? '',
                  includeDiagnostics: _includeDiagnostics,
                ),
              ),
            ),
          ],
        ),
        SettingsGroup(
          children: [
            SettingsTile(
              key: const Key('feedback_privacy_tile'),
              leadingIcon: Icons.privacy_tip_outlined,
              title: l10n.feedbackPrivacyTitle,
              subtitle: l10n.feedbackPrivacySummary,
              showChevron: true,
              onTap: () =>
                  pushSheetPage(context, (_) => const _FeedbackPrivacyPage()),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: AppInlineMessageBanner(
              severity: AppMessageSeverity.error,
              message: _errorText(l10n, _error!),
              textKey: const Key('feedback_error_text'),
              maxLines: null,
            ),
          ),
        FilledButton(
          key: const Key('feedback_submit_btn'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: _submitting ? null : () => unawaited(_submit()),
          child: _submitting
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Text(l10n.feedbackSubmitting),
                  ],
                )
              : Text(l10n.feedbackSubmit),
        ),
      ],
    );
  }

  String _attachText(AppLocalizations l10n, FeedbackEnvironment env) {
    final lines = <String>[];
    // 表示は送信時の64文字切り詰めと一致させる。
    final appVersion = env.appVersion?.trim();
    if (appVersion != null && appVersion.isNotEmpty) {
      lines.add(
        l10n.versionLineText(
          truncateFeedbackText(appVersion, feedbackShortMaxChars),
        ),
      );
    }
    if (env.buildNumber != null) {
      lines.add(l10n.versionBuildLineText('${env.buildNumber}'));
    }
    final platform = env.platformLabel;
    final osTrimmed = env.osVersion?.trim();
    final os = (osTrimmed == null || osTrimmed.isEmpty)
        ? osTrimmed
        : truncateFeedbackText(osTrimmed, feedbackShortMaxChars);
    if (platform != null) {
      lines.add((os == null || os.isEmpty) ? platform : '$platform / $os');
    } else if (os != null && os.isNotEmpty) {
      lines.add(os);
    }
    return lines.join('\n');
  }
}

/// 送信する診断ログの内容確認。表示するのは除去・切り詰め済みの、
/// 実際に送る文字列そのもの。
class _FeedbackDiagnosticsPage extends StatelessWidget {
  const _FeedbackDiagnosticsPage({
    required this.text,
    required this.includeDiagnostics,
  });

  final String text;

  /// 送信オフのときは、ログが空のときと文言を分ける。
  final bool includeDiagnostics;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    return SheetPage(
      pageKey: const Key('feedback_diagnostics_page'),
      title: l10n.feedbackDiagnosticsView,
      children: [
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: !includeDiagnostics
                  ? Text(
                      l10n.feedbackDiagnosticsDisabled,
                      key: const Key('feedback_diagnostics_disabled_text'),
                      style: TextStyle(fontSize: 13, color: surface.fg(0.60)),
                    )
                  : text.isEmpty
                  ? Text(
                      l10n.feedbackDiagnosticsEmpty,
                      style: TextStyle(fontSize: 13, color: surface.fg(0.60)),
                    )
                  : SelectableText(
                      text,
                      key: const Key('feedback_diagnostics_text'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: surface.fg(0.80),
                      ),
                    ),
            ),
          ],
        ),
      ],
    );
  }
}

/// プライバシー説明。収集項目・目的・保持期間・公開範囲を示す。
class _FeedbackPrivacyPage extends StatelessWidget {
  const _FeedbackPrivacyPage();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final surface = context.kotoneTheme;
    return SheetPage(
      pageKey: const Key('feedback_privacy_page'),
      title: l10n.feedbackPrivacyTitle,
      children: [
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Text(
                l10n.feedbackPrivacyBody,
                key: const Key('feedback_privacy_text'),
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.6,
                  color: surface.fg(0.82),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
