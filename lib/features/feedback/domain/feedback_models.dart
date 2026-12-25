/// アプリ内フィードバックフォームのモデルと送信内容の組み立て。
///
/// 受け口（`POST https://kotone.hisameria.com/api/feedback`）の
/// スキーマ（schemaVersion=1）と上限をここで一元管理し、画面の
/// 文字数表示と送信内容がサーバー側上限と一致するようにする。
library;

/// アプリ内フォームのビルド時フラグ。既定は無効で、検証用ビルドだけ
/// `--dart-define=KOTONE_FEEDBACK_FORM=true` で有効化する。
/// 通常配布では、設定「フィードバック」のフォーム入口は
/// インストール済みビルドが早期版（dev / nightly）のときだけ表示し、
/// stable（昇格後を含む）と判定不能では出さない。判定は表示側で行う。
/// 検証用トークン入力欄はこのフラグが有効なビルドだけで出す。
/// 受付開始時に全体へ有効化する場合は、この既定値の変更（または
/// ビルド時の指定）と、検証用トークン入力欄の撤去を同じ変更で行うこと。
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

/// 秘密・アカウント識別子・端末識別子として値を伏せるキー名。
///
/// `csrf_token` / `x-api-key` のような接頭辞付き、`accessToken` /
/// `clientSecret` / `delegatedSessionId` のような連結形も拾う。
const String _feedbackSensitiveKeyPattern =
    r'(?:[A-Za-z0-9]+[-_])*(?:'
    // 秘密情報
    r'password|passwd|pwd|[A-Za-z]*secret|[A-Za-z]*token|'
    r'api[-_]?key|apikey|private[-_]?key|access[-_]?key|'
    r'auth|oauth|credential|credentials|bearer|jwt|signature|'
    r'verification[-_]?code|auth[-_]?code|otp|pin|'
    r'[A-Za-z0-9]*sapisid|[A-Za-z0-9]*apisid|[A-Za-z0-9]*sid|'
    // アカウント・コンテンツ・端末の識別子
    r'account(?:[-_]?id)?|user(?:[-_]?(?:id|name))?|username|'
    r'channel(?:[-_]?id)?|video(?:[-_]?id)?|playlist(?:[-_]?id)?|'
    r'device[-_]?id|[A-Za-z]*session(?:[-_]?id)?|'
    r'installation[-_]?id|instance[-_]?id|client[-_]?id|'
    r'advertising[-_]?id|android[-_]?id|gaid|idfa|idfv|uuid|guid|'
    r'visitor(?:[-_]?(?:id|data))?|datasync[-_]?id|page[-_]?id|'
    r'gaia(?:[-_]?id)?|authuser|handle|email|'
    r'authorization|cookie'
    r')';

/// 診断ログから識別子・秘密情報を除去する。
///
/// 現行の診断ログ生成は経路名・状態・件数・時間だけを出す設計だが、
/// 将来の行追加や例外文字列の混入に備え、送信前にここで伏せる。
/// [knownSecrets] には検証用トークンなど、値が分かっている秘密を
/// 渡すと、その文字列そのものを除去する。
///
/// 除去は安全側に倒す。Cookie / Authorization ヘッダーは後続の
/// Cookie や Digest の各パラメータまで含めて行全体を伏せ、JSON の
/// クォート付きキー代入は短い値でも伏せる。URL はユーザー情報・
/// クエリ・フラグメントと、パス中のトークン状セグメントを落とす。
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
  // Cookie / Set-Cookie と Authorization は行全体を伏せる。
  // 先頭の値だけ伏せると、後続 Cookie や Basic / Digest の
  // 資格情報が残るため。
  result = result.replaceAllMapped(
    RegExp(
      r'\b(set-cookie|cookie|authorization)(\s*[:=]\s*).*$',
      caseSensitive: false,
      multiLine: true,
    ),
    (match) => '${match.group(1)}${match.group(2)}[redacted]',
  );
  // JSON 形式のクォート付きキー代入。短い値・空白を含む値・
  // 数値も伏せる。`id` は JSON の中でのみ識別子として扱う。
  result = result.replaceAllMapped(
    RegExp(
      '([\'"](?:$_feedbackSensitiveKeyPattern|id)[\'"]\\s*:\\s*)'
      r'''("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|[^\s,}\]]+)''',
      caseSensitive: false,
    ),
    (match) => '${match.group(1)}${_redactedValue(match.group(2)!)}',
  );
  // キー=値 / キー: 値 形式。クォート付きの値は空白ごと伏せる。
  result = result.replaceAllMapped(
    RegExp(
      '\\b($_feedbackSensitiveKeyPattern)(\\s*[:=]\\s*)'
      r'''("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|\S+)''',
      caseSensitive: false,
    ),
    (match) =>
        '${match.group(1)}${match.group(2)}'
        '${_redactedValue(match.group(3)!)}',
  );
  // ヘッダー名なしで現れる認証スキーム＋資格情報。
  result = result.replaceAllMapped(
    RegExp(r'\b(Bearer|ApiKey)\s+\S+', caseSensitive: false),
    (match) => '${match.group(1)} [redacted]',
  );
  result = result.replaceAllMapped(
    RegExp(
      r'\b(Basic|Digest|Token|Hmac)\s+'
      r'(?=[A-Za-z0-9._~+/=-]*[0-9+/=])[A-Za-z0-9._~+/=-]{8,}',
      caseSensitive: false,
    ),
    (match) => '${match.group(1)} [redacted]',
  );
  // URL はユーザー情報・クエリ・パス中トークンを落としたうえで
  // 退避し、後段の長い文字列の除去で経路まで壊れないようにする。
  final urls = <String>[];
  result = result.replaceAllMapped(
    RegExp(r'''(?:https?://|www\.)[^\s<>"']+''', caseSensitive: false),
    (match) {
      var url = match.group(0)!;
      var trailing = '';
      while (url.isNotEmpty && '.,;:!?)]}'.contains(url[url.length - 1])) {
        trailing = '${url[url.length - 1]}$trailing';
        url = url.substring(0, url.length - 1);
      }
      urls.add(_redactFeedbackUrl(url));
      return '\uE000${urls.length - 1}\uE001$trailing';
    },
  );
  result = result.replaceAll(
    RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'),
    '[redacted-email]',
  );
  // JWT（3 セグメント）と UUID。
  result = result.replaceAll(
    RegExp(r'\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'),
    '[redacted]',
  );
  result = result.replaceAll(
    RegExp(r'\b[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b'),
    '[redacted]',
  );
  result = result.replaceAll(
    RegExp(
      r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
      r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
    ),
    '[redacted]',
  );
  // + / = を含む Base64 状の長い文字列。
  result = result.replaceAll(
    RegExp(
      r'\b(?=[A-Za-z0-9+/=]*\+)[A-Za-z0-9+/]{12,}={0,2}'
      r'(?![A-Za-z0-9+/=])',
    ),
    '[redacted]',
  );
  result = result.replaceAll(
    RegExp(r'\b[A-Za-z0-9+/]{14,}={1,2}(?![A-Za-z0-9+/=])'),
    '[redacted]',
  );
  result = result.replaceAll(
    RegExp(
      r'\b(?=[A-Za-z0-9+/]*/)(?=[A-Za-z0-9+/]*\d)'
      r'(?=[A-Za-z0-9+/]*[A-Z])(?=[A-Za-z0-9+/]*[a-z])'
      r'[A-Za-z0-9+/]{16,}(?![A-Za-z0-9+/=])',
    ),
    '[redacted]',
  );
  // 長いトークン状の文字列（セッション ID・署名等）と長い数字列。
  result = result.replaceAll(
    RegExp(
      r'\b(?=[A-Za-z0-9_-]*\d)(?=[A-Za-z0-9_-]*[A-Za-z])'
      r'[A-Za-z0-9_-]{24,}\b',
    ),
    '[redacted]',
  );
  result = result.replaceAll(RegExp(r'\b[A-Za-z0-9_-]{32,}\b'), '[redacted]');
  result = result.replaceAll(RegExp(r'\b\d{16,}\b'), '[redacted]');
  for (var i = 0; i < urls.length; i++) {
    result = result.replaceAll('\uE000$i\uE001', urls[i]);
  }
  return result;
}

/// クォート付きの値はクォートを残して中身だけ伏せる。
String _redactedValue(String value) {
  if (value.length >= 2 &&
      (value.startsWith('"') || value.startsWith("'")) &&
      value.endsWith(value[0])) {
    return '${value[0]}[redacted]${value[0]}';
  }
  return '[redacted]';
}

/// URL からユーザー情報・クエリ・フラグメントと、パス中の
/// トークン状セグメント（動画・チャンネル等の識別子を含む）を落とす。
String _redactFeedbackUrl(String url) {
  var result = url;
  final queryIndex = result.indexOf(RegExp(r'[?#]'));
  if (queryIndex >= 0) result = result.substring(0, queryIndex);
  result = result.replaceFirstMapped(
    RegExp(r'^(https?://)[^/@\s]+@', caseSensitive: false),
    (match) => '${match.group(1)}[redacted]@',
  );
  final schemeEnd = result.indexOf('://');
  final pathStart = schemeEnd >= 0
      ? result.indexOf('/', schemeEnd + 3)
      : result.indexOf('/');
  if (pathStart < 0) return result;
  final head = result.substring(0, pathStart);
  final segments = result.substring(pathStart + 1).split('/');
  const sensitivePrevious = {
    'token',
    'auth',
    'oauth',
    'reset',
    'verify',
    'verification',
    'session',
    'password',
    'secret',
    'key',
    'signature',
    'sig',
    'access',
    'refresh',
    'invite',
    'otp',
    'code',
    'vi',
    'shorts',
    'live',
    'embed',
    'v',
    'channel',
    'user',
    'c',
    'account',
    'playlist',
    'video',
    'watch',
  };
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    if (segment.isEmpty) continue;
    final previous = i > 0 ? segments[i - 1].toLowerCase() : '';
    if (sensitivePrevious.contains(previous) ||
        (i == 0 && head.toLowerCase().contains('youtu.be'))) {
      segments[i] = '[redacted]';
    } else if (segment.startsWith('@') && segment.length > 1) {
      segments[i] = '@[redacted]';
    } else if (_isTokenLikeSegment(segment)) {
      segments[i] = '[redacted]';
    }
  }
  return '$head/${segments.join('/')}';
}

bool _isTokenLikeSegment(String segment) {
  if (segment.length >= 24) return true;
  final hasDigit = segment.contains(RegExp(r'\d'));
  final hasUpper = segment.contains(RegExp(r'[A-Z]'));
  final hasLower = segment.contains(RegExp(r'[a-z]'));
  if (segment.length >= 16 &&
      (hasDigit ||
          segment.contains('-') ||
          segment.contains('_') ||
          (hasUpper && hasLower))) {
    return true;
  }
  if (segment.length >= 10 && hasDigit && hasUpper && hasLower) return true;
  if (segment.length >= 12 &&
      (segment.contains('+') || segment.contains('='))) {
    return true;
  }
  return false;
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
