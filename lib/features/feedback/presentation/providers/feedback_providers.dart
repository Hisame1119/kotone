import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/dio_provider.dart';
import '../../../update/presentation/providers/update_providers.dart';
import '../../data/feedback_client.dart';
import '../../data/feedback_draft_store.dart';
import '../../data/feedback_environment.dart';
import '../../domain/feedback_models.dart';

/// 受け口への送信クライアント。
final feedbackClientProvider = Provider<FeedbackClient>((ref) {
  return FeedbackClient(dio: ref.watch(dioProvider));
});

/// 下書きの保存先。
final feedbackDraftStoreProvider = Provider<FeedbackDraftStore>((ref) {
  return FeedbackDraftStore();
});

/// 自動添付する環境情報（バージョン・ビルド・プラットフォーム・OS）。
final feedbackEnvironmentProvider = FutureProvider<FeedbackEnvironment>((
  ref,
) async {
  final info = await ref.watch(packageInfoProvider.future);
  return currentFeedbackEnvironment(info);
});

/// 検証用トークン。内部設定から手入力し、メモリにだけ保持する。
///
/// 端末へ保存しないため、アプリを終了すれば消える。ビルド成果物・
/// ログ・診断ログ・下書きには残らない。通常投稿では未設定のまま
/// 送り、トークンは不要。
class FeedbackVerificationTokenNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setToken(String value) {
    final trimmed = value.trim();
    state = trimmed.isEmpty ? null : trimmed;
  }

  void clear() => state = null;
}

final feedbackVerificationTokenProvider =
    NotifierProvider<FeedbackVerificationTokenNotifier, String?>(
      FeedbackVerificationTokenNotifier.new,
    );
