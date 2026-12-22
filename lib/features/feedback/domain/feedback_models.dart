/// アプリ内フィードバックフォームのモデルと送信内容の組み立て。
///
/// 受け口（`POST https://kotone.hisameria.com/api/feedback`）の
/// スキーマ（schemaVersion=1）と上限をここで一元管理し、画面の
/// 文字数表示と送信内容がサーバー側上限と一致するようにする。
library;

/// アプリ内フォームの機能フラグ。既定は無効で、設定「フィードバック」に
/// フォーム入口を出さない。検証用ビルドだけ
/// `--dart-define=KOTONE_FEEDBACK_FORM=true` で有効化する。
/// 受付開始時に有効化する場合は、この既定値の変更（またはビルド時の
/// 指定）と、検証用トークン入力欄の撤去を同じ変更で行うこと。
const bool feedbackFormEnabled = bool.fromEnvironment(
  'KOTONE_FEEDBACK_FORM',
  defaultValue: false,
);

/// 本文の文字数上限（受け口と一致）。
const int feedbackBodyMaxChars = 4000;

/// 連絡先の文字数上限（受け口と一致）。
const int feedbackContactMaxChars = 254;

/// 診断ログの文字数上限（受け口と一致）。超える分は末尾を切り詰める。
const int feedbackDiagnosticsMaxChars = 32768;

/// アプリバージョン・OS バージョン等の短い項目の文字数上限。
const int feedbackShortMaxChars = 64;

/// 下書きの保持期間。過ぎた下書きは読み込み時に削除する。
const Duration feedbackDraftRetention = Duration(days: 30);

/// フィードバックの種別。値は受け口の許可リストと一致させる。
enum FeedbackType {
  bug('bug'),
  feature('feature'),
  improvement('improvement'),
  other('other');

  const FeedbackType(this.apiValue);

  final String apiValue;

  static FeedbackType fromApiValue(Object? value) {
    for (final type in FeedbackType.values) {
      if (type.apiValue == value) return type;
    }
    return FeedbackType.other;
  }
}

/// 自動添付する環境情報。送信前に画面で確認できる形にする。
class FeedbackEnvironment {
  const FeedbackEnvironment({
    this.appVersion,
    this.buildNumber,
    this.platform,
    this.osVersion,
  });

  final String? appVersion;
  final int? buildNumber;

  /// 受け口の許可リスト値（ios / android / windows / linux / macos / other）。
  final String? platform;
  final String? osVersion;

  /// 画面表示用のプラットフォーム名。識別子そのものは訳さない。
  String? get platformLabel => switch (platform) {
    'ios' => 'iOS',
    'android' => 'Android',
    'windows' => 'Windows',
    'linux' => 'Linux',
    'macos' => 'macOS',
    'other' => 'Other',
    _ => null,
  };
}

/// 端末内に保持する下書き。診断ログと検証用トークンは含めない
/// （診断ログは送信時に生成し直し、トークンはメモリのみ）。
class FeedbackDraft {
  const FeedbackDraft({
    required this.type,
    required this.body,
    required this.contact,
    required this.includeDiagnostics,
    required this.savedAt,
  });

  final FeedbackType type;
  final String body;
  final String contact;
  final bool includeDiagnostics;
  final DateTime savedAt;

  bool get isEmpty => body.trim().isEmpty && contact.trim().isEmpty;

  bool isExpired(DateTime now) =>
      now.difference(savedAt) > feedbackDraftRetention;

  Map<String, Object?> toJson() => {
    'type': type.apiValue,
    'body': body,
    'contact': contact,
    'includeDiagnostics': includeDiagnostics,
    'savedAtMs': savedAt.millisecondsSinceEpoch,
  };

  static FeedbackDraft? tryParse(Object? json) {
    if (json is! Map) return null;
    final body = json['body'];
    final contact = json['contact'];
    final savedAtMs = json['savedAtMs'];
    if (body is! String || contact is! String || savedAtMs is! int) {
      return null;
    }
    return FeedbackDraft(
      type: FeedbackType.fromApiValue(json['type']),
      body: body,
      contact: contact,
      includeDiagnostics: json['includeDiagnostics'] != false,
      savedAt: DateTime.fromMillisecondsSinceEpoch(savedAtMs),
    );
  }
}

/// 送信失敗の種別。画面文言は表示時に翻訳する。
enum FeedbackSubmitError {
  /// 429: 混み合っているため時間をおいて再送。
  rateLimited,

  /// 413: 内容が大きすぎる。診断ログを外す案内を出す。
  tooLarge,

  /// 400 / 415 等: 入力内容の確認。
  invalid,

  /// 401 / 403: 検証用トークンが合わない（検証時のみ起こる）。
  unauthorized,

  /// 503: 現在受け付けていない。
  closed,

  /// 5xx: 時間をおいて再送。
  server,

  /// 通信失敗: 時間をおいて再送。
  network,
}

/// 送信内容。受け口の未知フィールド拒否に合わせ、許可された
/// フィールドだけを組み立てる。
class FeedbackSubmission {
  const FeedbackSubmission({
    required this.type,
    required this.body,
    this.contact,
    this.environment = const FeedbackEnvironment(),
    this.diagnostics,
  });

  final FeedbackType type;
  final String body;
  final String? contact;
  final FeedbackEnvironment environment;

  /// 除去・切り詰め済みの診断ログ。送らない場合は null。
  final String? diagnostics;

  Map<String, Object?> toPayload() {
    final payload = <String, Object?>{
      'schemaVersion': 1,
      'type': type.apiValue,
      'body': body.trim(),
    };
    final contact = this.contact?.trim();
    if (contact != null && contact.isNotEmpty) {
      payload['contact'] = contact;
    }
    final appVersion = _short(environment.appVersion);
    if (appVersion != null) payload['appVersion'] = appVersion;
    final buildNumber = environment.buildNumber;
    if (buildNumber != null && buildNumber >= 0) {
      payload['buildNumber'] = buildNumber;
    }
    final platform = environment.platform;
    if (platform != null && platform.isNotEmpty) {
      payload['platform'] = platform;
    }
    final osVersion = _short(environment.osVersion);
    if (osVersion != null) payload['osVersion'] = osVersion;
    final diagnostics = this.diagnostics;
    if (diagnostics != null && diagnostics.trim().isNotEmpty) {
      payload['diagnostics'] = diagnostics;
    }
    return payload;
  }

  static String? _short(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return truncateFeedbackText(trimmed, feedbackShortMaxChars);
  }
}

/// 文字数上限内に末尾を切り詰める。サロゲートペアを割らないよう
/// コードポイント単位で数える。
String truncateFeedbackText(String text, int maxChars) {
  if (text.length <= maxChars) return text;
  final buffer = StringBuffer();
  var length = 0;
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (length + char.length > maxChars) break;
    buffer.write(char);
    length += char.length;
  }
  return buffer.toString();
}

/// 診断ログから識別子・秘密情報を除去する。
///
/// 現行の診断ログ生成は経路名・状態・件数・時間だけを出す設計だが、
/// 将来の行追加や例外文字列の混入に備え、送信前にここで伏せる。
/// [knownSecrets] には検証用トークンなど、値が分かっている秘密を
/// 渡すと、その文字列そのものを除去する。
String redactFeedbackDiagnostics(
  String text, {
  List<String> knownSecrets = const [],
}) {
  var result = text;
  for (final secret in knownSecrets) {
    if (secret.isNotEmpty) {
      result = result.replaceAll(secret, '[redacted]');
    }
  }
  result = result.replaceAll(
    RegExp(r'\bBearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
    'Bearer [redacted]',
  );
  result = result.replaceAllMapped(
    RegExp(
      r'\b(authorization|cookie|password|passwd|secret|token|api[-_]?key|'
      r'access[-_]?token|refresh[-_]?token|sapisid|visitor[-_]?id|'
      r'visitorData|account[-_]?id|user[-_]?id|channel[-_]?id)\b'
      r'(\s*[:=]\s*)\S+',
      caseSensitive: false,
    ),
    (match) => '${match.group(1)}${match.group(2)}[redacted]',
  );
  result = result.replaceAll(
    RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'),
    '[redacted-email]',
  );
  // URL はクエリ・フラグメント（トークン等が乗りやすい）を落とす。
  result = result.replaceAllMapped(
    RegExp(r'https?://[^\s?#]+(?:\?[^\s#]*)?(?:#[^\s]*)?'),
    (match) {
      final url = match.group(0)!;
      final queryIndex = url.indexOf(RegExp(r'[?#]'));
      return queryIndex < 0 ? url : url.substring(0, queryIndex);
    },
  );
  // 長いトークン状の文字列（セッション ID・署名等）を伏せる。
  result = result.replaceAll(RegExp(r'\b[A-Za-z0-9_-]{32,}\b'), '[redacted]');
  return result;
}

/// 送信する診断ログを組み立てる。除去してから上限内に末尾を
/// 切り詰める。空なら null（送らない）。
String? prepareFeedbackDiagnostics(
  String raw, {
  List<String> knownSecrets = const [],
}) {
  final redacted = redactFeedbackDiagnostics(
    raw,
    knownSecrets: knownSecrets,
  ).trim();
  if (redacted.isEmpty) return null;
  return truncateFeedbackText(redacted, feedbackDiagnosticsMaxChars);
}
