import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/feedback_models.dart';

/// 下書きの保存キー。
const String feedbackDraftKey = 'feedback_draft_v1';

/// フィードバック下書きの端末内保存。
///
/// 送信失敗時の再送用に、種別・本文・連絡先・診断ログ送信可否だけを
/// 保持する。診断ログ本文と検証用トークンは保存しない。保持期限
/// （30日）を過ぎた下書きと壊れた記録は読み込み時に削除する。
/// 設定バックアップの対象にはしない。
class FeedbackDraftStore {
  FeedbackDraftStore({Future<SharedPreferences>? prefsFuture})
    : _prefsFuture = prefsFuture ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefsFuture;

  Future<FeedbackDraft?> load({DateTime? now}) async {
    try {
      final prefs = await _prefsFuture;
      final raw = prefs.getString(feedbackDraftKey);
      if (raw == null || raw.isEmpty) return null;
      final draft = FeedbackDraft.tryParse(jsonDecode(raw));
      if (draft == null ||
          draft.isEmpty ||
          draft.isExpired(now ?? DateTime.now())) {
        await prefs.remove(feedbackDraftKey);
        return null;
      }
      return draft;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(FeedbackDraft draft) async {
    try {
      final prefs = await _prefsFuture;
      if (draft.isEmpty) {
        await prefs.remove(feedbackDraftKey);
        return;
      }
      await prefs.setString(feedbackDraftKey, jsonEncode(draft.toJson()));
    } catch (_) {}
  }

  Future<void> clear() async {
    try {
      final prefs = await _prefsFuture;
      await prefs.remove(feedbackDraftKey);
    } catch (_) {}
  }
}
