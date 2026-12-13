import 'dart:convert';

/// アップデートの受け取り方。
///
/// 画面表示では中立なラベル（通常 / 早めに受け取る）だけを使い、
/// この区分名そのものは表示しない。
enum UpdateChannel {
  /// 通常の受け取り方。初期値。
  standard,

  /// 認証情報を入力した場合だけ使う、早めの受け取り方。
  early,
}

/// 早めの受け取り方で使う認証情報。
///
/// 永続化は secure storage 側で行い、通信ではリクエスト単位の
/// Authorization ヘッダーとしてだけ送る。共有クライアントの
/// 既定ヘッダーには載せない。
class UpdateCredential {
  const UpdateCredential({required this.username, required this.password});

  final String username;
  final String password;

  bool get isValid => username.isNotEmpty && password.isNotEmpty;

  /// Basic 認証の Authorization ヘッダー値。
  String get authorizationHeader =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  Map<String, String> toJson() => {
    'username': username,
    'password': password,
  };

  static UpdateCredential? tryParse(Object? json) {
    if (json is! Map) return null;
    final username = json['username'];
    final password = json['password'];
    if (username is! String || password is! String) return null;
    final credential = UpdateCredential(
      username: username,
      password: password,
    );
    return credential.isValid ? credential : null;
  }
}

/// 配布サイトの `version.json` が返す最新版情報。
class LatestVersion {
  const LatestVersion({
    required this.version,
    required this.buildNumber,
    required this.commitTitle,
    this.channel = UpdateChannel.standard,
  });

  /// 表示バージョン（例: `0.2.0`）。ビルド番号とは分けて扱う。
  final String version;

  /// ビルド番号（CI run 番号、単調増加）。
  final int buildNumber;

  /// 更新内容（コミット名）。空文字の場合がある。
  final String commitTitle;

  /// この情報を取得した受け取り方。
  ///
  /// 認証に失敗して通常の判定へ戻した場合は
  /// [UpdateChannel.standard] になる。「二度と表示しない」の
  /// 記録先を分けるために使う。
  final UpdateChannel channel;

  LatestVersion copyWith({UpdateChannel? channel}) {
    return LatestVersion(
      version: version,
      buildNumber: buildNumber,
      commitTitle: commitTitle,
      channel: channel ?? this.channel,
    );
  }

  /// JSON から生成する。必須項目が欠けている・型が違う場合は null。
  static LatestVersion? tryParse(Object? json) {
    if (json is! Map) return null;
    final version = json['version'];
    final buildNumber = json['buildNumber'];
    if (version is! String || version.isEmpty) return null;
    if (buildNumber is! int || buildNumber <= 0) return null;
    final commitTitle = json['commitTitle'];
    return LatestVersion(
      version: version,
      buildNumber: buildNumber,
      commitTitle: commitTitle is String ? commitTitle : '',
    );
  }
}

/// アップデートポップアップを出すべきかどうか。
///
/// 最新ビルドが自ビルドより新しく、かつ閉じたことを記憶したビルドより
/// 新しい場合のみ true。
bool shouldNotifyUpdate({
  required int currentBuildNumber,
  required int latestBuildNumber,
  required int? dismissedBuildNumber,
}) {
  if (latestBuildNumber <= currentBuildNumber) return false;
  if (dismissedBuildNumber != null &&
      latestBuildNumber <= dismissedBuildNumber) {
    return false;
  }
  return true;
}
