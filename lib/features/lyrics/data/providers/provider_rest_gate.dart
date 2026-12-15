import 'package:dio/dio.dart';

/// 無料で開いている歌詞サーバーを叩きすぎないための休止管理。
///
/// - 429 / 403: 相手が明確に断っている → [rateLimitedRest]（`Retry-After` があれば
///   それを優先し、[maxRest] で頭打ち）
/// - 5xx / 接続失敗 / タイムアウト / 壊れた応答: [unavailableRest]
/// - 404 は「その曲が無い」だけなので数えない（呼び出し側で null にする）
///
/// 状態はアプリの実行中だけ覚える（保存しない）。
class ProviderRestGate {
  ProviderRestGate({
    DateTime Function()? clock,
    this.rateLimitedRest = const Duration(minutes: 10),
    this.unavailableRest = const Duration(minutes: 3),
    this.maxRest = const Duration(minutes: 30),
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration rateLimitedRest;
  final Duration unavailableRest;
  final Duration maxRest;

  final Map<String, DateTime> _restUntil = {};

  bool isResting(String key) {
    final until = _restUntil[key];
    return until != null && _clock().isBefore(until);
  }

  void rest(String key, Duration duration) {
    final capped = duration > maxRest ? maxRest : duration;
    final until = _clock().add(capped);
    final current = _restUntil[key];
    if (current == null || until.isAfter(current)) {
      _restUntil[key] = until;
    }
  }

  /// HTTP ステータスに応じて休止させる。404 などは休止しない。
  /// 休止させたら true。
  bool restForStatus(String key, int? status, {Headers? headers}) {
    if (status == null) return false;
    if (status == 429 || status == 403) {
      rest(key, _retryAfter(headers) ?? rateLimitedRest);
      return true;
    }
    if (status >= 500) {
      rest(key, _retryAfter(headers) ?? unavailableRest);
      return true;
    }
    return false;
  }

  /// 通信失敗・タイムアウト・壊れた応答として休止させる。
  void restUnavailable(String key) => rest(key, unavailableRest);

  Duration? _retryAfter(Headers? headers) {
    final raw = headers?.value('retry-after')?.trim();
    if (raw == null || raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds);
    }
    return null;
  }
}

/// [DioException] が「相手の 404（収録なし）」かどうか。
bool isNotFoundResponse(DioException e) => e.response?.statusCode == 404;
