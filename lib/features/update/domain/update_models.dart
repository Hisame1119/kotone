/// アップデートの受け取り方。
///
/// 設定画面のラベルでは中立な表現（通常 / 早めに受け取る）だけを使い、
/// この区分名そのものは表示しない。ただし起動時の更新通知では、
/// 早期版であることが一目で分かるようバージョン表記に
/// `-nightly` を付けて差別化する（[displayVersionForChannel]）。
enum UpdateChannel {
  /// 通常の受け取り方。初期値。
  standard,

  /// 開発中ビルドを早めに受け取る受け取り方（認証情報は不要）。
  early,
}

/// 受け取り方に応じた表示用バージョン文字列。
///
/// 早期版は `0.2.2-nightly` のように `-nightly` を付け、安定版
/// （`0.2.2`）と混同しない形にする。`nightly` はバージョン識別子
/// そのものなので翻訳せず全ロケールで原文のまま使う。末尾の
/// `(beta)` は既存の ARB 文言側に含まれているため、ここでは付けない
/// （例: `バージョン 0.2.2-nightly (beta) が公開されています。`）。
/// 配布側がすでに `-nightly` 付きで返した場合は重ねない。
String displayVersionForChannel(String version, UpdateChannel channel) {
  if (channel != UpdateChannel.early || version.endsWith('-nightly')) {
    return version;
  }
  return '$version-nightly';
}

/// インストール済みビルド自体の素性。
///
/// 受け取り方設定（[UpdateChannel]）は「次にどう受け取るか」の希望で
/// あって、入っているビルドの素性ではないため、表示の判定には使わない。
/// 配布は同一バイナリが dev / nightly / stable へ流れる形（stable 昇格は
/// dev バイナリのバイト同一コピー）のため、ビルド時点では配布先が
/// 確定しない。判定は [resolveInstalledBuildChannel] のとおり、
/// 埋め込み種別と安定版ビルド番号との照合で行い、判定できない場合は
/// [unknown]（通常表記）に倒して誤表示を避ける。
enum BuildChannel {
  /// 安定版として公開されているビルド。
  stable,

  /// まだ安定版として公開されていない早期版ビルド。
  early,

  /// 判定できない（通常表記にする）。
  unknown,
}

/// ビルドへ埋め込まれた種別（CI の `--dart-define=KOTONE_BUILD_CHANNEL=`）。
///
/// 配布先が確定しているビルド（タグビルド＝安定版）だけに埋め込む。
/// main ビルド・手動ビルドは未指定で、[BuildChannel.unknown] になる。
const String embeddedBuildChannelValue = String.fromEnvironment(
  'KOTONE_BUILD_CHANNEL',
);

/// 埋め込み文字列を [BuildChannel] へ解釈する。未知の値は不明に倒す。
BuildChannel parseEmbeddedBuildChannel(String value) {
  switch (value.trim().toLowerCase()) {
    case 'stable':
      return BuildChannel.stable;
    case 'early':
    case 'nightly':
      return BuildChannel.early;
    default:
      return BuildChannel.unknown;
  }
}

/// インストール済みビルドの素性を解決する。
///
/// 埋め込み種別が確定していればそれを使う。不明な場合は、公開中の
/// 安定版ビルド番号 [stableBuildNumber] と自ビルド番号を照合する。
/// 自ビルドが安定版より新しければ、入手経路によらず未昇格の早期版。
/// 安定版と同一なら安定版そのもの（nightly 経由でも中身は同一）。
/// 自ビルドが安定版より古い場合と、安定版情報が無い場合は判定
/// できないため [BuildChannel.unknown] を返す。
BuildChannel resolveInstalledBuildChannel({
  required BuildChannel embedded,
  required int? currentBuildNumber,
  required int? stableBuildNumber,
}) {
  if (embedded != BuildChannel.unknown) return embedded;
  if (currentBuildNumber == null ||
      stableBuildNumber == null ||
      currentBuildNumber <= 0 ||
      stableBuildNumber <= 0) {
    return BuildChannel.unknown;
  }
  if (currentBuildNumber > stableBuildNumber) return BuildChannel.early;
  if (currentBuildNumber == stableBuildNumber) return BuildChannel.stable;
  return BuildChannel.unknown;
}

/// 素性に応じた表示用バージョン文字列。早期版だけ `-nightly` を付ける。
String displayVersionForBuildChannel(String version, BuildChannel channel) {
  if (channel != BuildChannel.early || version.endsWith('-nightly')) {
    return version;
  }
  return '$version-nightly';
}

/// 1 言語分のリリースノート項目（新機能・改善・修正）。
class LocalizedReleaseNotes {
  const LocalizedReleaseNotes({
    this.newItems = const [],
    this.improvedItems = const [],
    this.fixedItems = const [],
  });

  final List<String> newItems;
  final List<String> improvedItems;
  final List<String> fixedItems;

  bool get isEmpty =>
      newItems.isEmpty && improvedItems.isEmpty && fixedItems.isEmpty;

  bool get isNotEmpty => !isEmpty;

  static LocalizedReleaseNotes? tryParse(Object? json) {
    if (json is! Map) return null;
    return LocalizedReleaseNotes(
      newItems: _parseStringList(json['new']),
      improvedItems: _parseStringList(json['improved']),
      fixedItems: _parseStringList(json['fixed']),
    );
  }

  static List<String> _parseStringList(Object? raw) {
    if (raw is! List) return const [];
    final result = <String>[];
    for (final item in raw) {
      if (item is String && item.trim().isNotEmpty) {
        result.add(item);
      }
    }
    return List.unmodifiable(result);
  }
}

/// 日英のリリースノート。
class BilingualReleaseNotes {
  const BilingualReleaseNotes({this.ja, this.en});

  final LocalizedReleaseNotes? ja;
  final LocalizedReleaseNotes? en;

  /// アプリの表示言語が日本語なら `ja`、それ以外は `en` を返す。
  LocalizedReleaseNotes? forLanguageCode(String languageCode) {
    return languageCode.toLowerCase() == 'ja' ? ja : en;
  }

  static BilingualReleaseNotes? tryParse(Object? json) {
    if (json is! Map) return null;
    final ja = LocalizedReleaseNotes.tryParse(json['ja']);
    final en = LocalizedReleaseNotes.tryParse(json['en']);
    if (ja == null && en == null) return null;
    return BilingualReleaseNotes(ja: ja, en: en);
  }
}

/// 早期版 `/early/version.json` に含まれる `releaseNotes`。
class EarlyReleaseNotes {
  const EarlyReleaseNotes({required this.version, required this.notes});

  final String version;
  final BilingualReleaseNotes notes;

  static EarlyReleaseNotes? tryParse(Object? json) {
    if (json is! Map) return null;
    final version = json['version'];
    if (version is! String || version.isEmpty) return null;
    final notes = BilingualReleaseNotes.tryParse(json['notes']);
    if (notes == null) return null;
    return EarlyReleaseNotes(version: version, notes: notes);
  }
}

/// `/changelog.json` の 1 バージョン分のエントリ。
class ChangelogVersionEntry {
  const ChangelogVersionEntry({
    required this.version,
    required this.buildNumber,
    required this.notes,
    this.legacySummary = false,
  });

  final String version;
  final int buildNumber;
  final BilingualReleaseNotes notes;
  final bool legacySummary;

  static ChangelogVersionEntry? tryParse(Object? json) {
    if (json is! Map) return null;
    final version = json['version'];
    final buildNumber = json['buildNumber'];
    if (version is! String || version.isEmpty) return null;
    if (buildNumber is! int || buildNumber <= 0) return null;
    final notes = BilingualReleaseNotes.tryParse(json['notes']);
    if (notes == null) return null;
    final legacySummary = json['legacySummary'] == true;
    return ChangelogVersionEntry(
      version: version,
      buildNumber: buildNumber,
      notes: notes,
      legacySummary: legacySummary,
    );
  }
}

/// `/changelog.json` 全体のパース結果。
class ChangelogFeed {
  const ChangelogFeed({required this.format, required this.versions});

  final int format;
  final List<ChangelogVersionEntry> versions;

  static ChangelogFeed? tryParse(Object? json) {
    if (json is! Map) return null;
    final format = json['format'];
    final rawVersions = json['versions'];
    if (format is! int || rawVersions is! List) return null;
    final parsed = <ChangelogVersionEntry>[];
    for (final entry in rawVersions) {
      final item = ChangelogVersionEntry.tryParse(entry);
      if (item != null) {
        parsed.add(item);
      }
    }
    return ChangelogFeed(format: format, versions: List.unmodifiable(parsed));
  }
}

/// 更新のお知らせダイアログに表示する 1 バージョン分のデータ。
class UpdateNotesEntry {
  const UpdateNotesEntry({
    required this.version,
    required this.notes,
    this.buildNumber,
    this.legacySummary = false,
    this.channel = UpdateChannel.standard,
  });

  final String version;
  final int? buildNumber;
  final bool legacySummary;
  final LocalizedReleaseNotes notes;

  /// この版の受け取り方。早期版のリリースノートだけが
  /// [UpdateChannel.early] になり、changelog 由来の版は通常のまま。
  final UpdateChannel channel;

  /// 見出し表示用バージョン。早期版は `0.2.2-nightly` になる。
  String get displayVersion => displayVersionForChannel(version, channel);
}

/// Metadata for the downloadable Android APK asset in `version.json`.
class AndroidApkAsset {
  const AndroidApkAsset({
    required this.file,
    required this.buildNumber,
    required this.size,
    required this.sha256,
  });

  final String file;
  final int buildNumber;
  final int size;
  final String sha256;

  static AndroidApkAsset? tryParse(Object? json) {
    if (json is! Map) return null;
    final file = json['file'];
    final buildNumber = json['buildNumber'];
    final size = json['size'];
    final sha256 = json['sha256'];
    if (file is! String ||
        buildNumber is! int ||
        size is! int ||
        sha256 is! String) {
      return null;
    }
    return AndroidApkAsset(
      file: file.trim(),
      buildNumber: buildNumber,
      size: size,
      sha256: sha256.trim(),
    );
  }
}

/// Allowed host for in-app TV APK self-updates.
const String kTvUpdateAllowedHost = 'kotone.hisameria.com';

/// Maximum accepted APK download size (300 MiB) to bound disk/memory usage.
const int kTvUpdateMaxApkBytes = 300 * 1024 * 1024;

final RegExp _apkFileNamePattern = RegExp(r'^[A-Za-z0-9._-]+\.apk$');
final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');

enum TvApkValidationFailure { notNewer, metadataUnavailable, invalidMetadata }

/// Verified Android APK self-update descriptor ready for download.
class ValidatedAndroidApkUpdate {
  const ValidatedAndroidApkUpdate({
    required this.downloadUri,
    required this.buildNumber,
    required this.expectedSize,
    required this.expectedSha256Lower,
    required this.fileName,
  });

  final Uri downloadUri;
  final int buildNumber;
  final int expectedSize;
  final String expectedSha256Lower;
  final String fileName;
}

/// Result of fail-closed validation before starting a TV APK self-update.
class TvApkValidationResult {
  const TvApkValidationResult.valid(this.update) : failure = null;
  const TvApkValidationResult.invalid(this.failure) : update = null;

  final ValidatedAndroidApkUpdate? update;
  final TvApkValidationFailure? failure;

  bool get isValid => update != null;
}

/// Validates [latest] against [currentBuildNumber] before downloading an APK.
///
/// Enforces:
/// 1. Strict build increase (`latest.buildNumber > currentBuildNumber`).
/// 2. Presence and strict format of `file`, `buildNumber`, `size`, and `sha256`.
/// 3. Resolved download URI restricted to `https://kotone.hisameria.com`.
TvApkValidationResult validateAndroidApkForSelfUpdate({
  required LatestVersion latest,
  required int currentBuildNumber,
}) {
  if (latest.buildNumber <= currentBuildNumber) {
    return const TvApkValidationResult.invalid(TvApkValidationFailure.notNewer);
  }
  final asset = latest.androidAsset;
  if (asset == null) {
    return const TvApkValidationResult.invalid(
      TvApkValidationFailure.metadataUnavailable,
    );
  }
  if (!_apkFileNamePattern.hasMatch(asset.file) ||
      asset.file.contains('..') ||
      asset.file.contains('/') ||
      asset.file.contains('\\')) {
    return const TvApkValidationResult.invalid(
      TvApkValidationFailure.invalidMetadata,
    );
  }
  if (asset.buildNumber != latest.buildNumber) {
    return const TvApkValidationResult.invalid(
      TvApkValidationFailure.invalidMetadata,
    );
  }
  if (asset.size <= 0 || asset.size > kTvUpdateMaxApkBytes) {
    return const TvApkValidationResult.invalid(
      TvApkValidationFailure.invalidMetadata,
    );
  }
  if (!_sha256HexPattern.hasMatch(asset.sha256)) {
    return const TvApkValidationResult.invalid(
      TvApkValidationFailure.invalidMetadata,
    );
  }
  final path = latest.channel == UpdateChannel.early
      ? '/early/${asset.file}'
      : '/${asset.file}';
  final uri = Uri.https(kTvUpdateAllowedHost, path);
  if (uri.scheme != 'https' || uri.host != kTvUpdateAllowedHost) {
    return const TvApkValidationResult.invalid(
      TvApkValidationFailure.invalidMetadata,
    );
  }
  return TvApkValidationResult.valid(
    ValidatedAndroidApkUpdate(
      downloadUri: uri,
      buildNumber: asset.buildNumber,
      expectedSize: asset.size,
      expectedSha256Lower: asset.sha256.toLowerCase(),
      fileName: asset.file,
    ),
  );
}

/// 配布サイトの `version.json` が返す最新版情報。
class LatestVersion {
  const LatestVersion({
    required this.version,
    required this.buildNumber,
    required this.commitTitle,
    this.channel = UpdateChannel.standard,
    this.releaseNotes,
    this.androidAsset,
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

  /// 早期版 `/early/version.json` に含まれるリリースノート（無ければ null）。
  final EarlyReleaseNotes? releaseNotes;

  /// Optional verified Android APK asset metadata from `assets.android`.
  final AndroidApkAsset? androidAsset;

  /// 更新通知の表示用バージョン。早期版は `0.2.2-nightly` になる。
  String get displayVersion => displayVersionForChannel(version, channel);

  LatestVersion copyWith({
    UpdateChannel? channel,
    EarlyReleaseNotes? releaseNotes,
    AndroidApkAsset? androidAsset,
  }) {
    return LatestVersion(
      version: version,
      buildNumber: buildNumber,
      commitTitle: commitTitle,
      channel: channel ?? this.channel,
      releaseNotes: releaseNotes ?? this.releaseNotes,
      androidAsset: androidAsset ?? this.androidAsset,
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
    final assets = json['assets'];
    final androidAsset = assets is Map
        ? AndroidApkAsset.tryParse(assets['android'])
        : null;
    return LatestVersion(
      version: version,
      buildNumber: buildNumber,
      commitTitle: commitTitle is String ? commitTitle : '',
      releaseNotes: EarlyReleaseNotes.tryParse(json['releaseNotes']),
      androidAsset: androidAsset,
    );
  }
}

/// 更新のお知らせに表示するリリースノート一覧を組み立てる。
///
/// - 通常: [changelog] のうち `buildNumber > currentBuildNumber` の版を新しい順。
/// - 早期版: `latest.releaseNotes` を先頭に置き、続けて [changelog] のうち
///   `buildNumber > currentBuildNumber` かつ `releaseNotes.version` と
///   同じ版ではないものを新しい順で並べる。
/// - 対象言語の項目がすべて空、または該当版が無い場合は空リストを返す
///   （呼び出し側で `commitTitle` へフォールバックする）。
List<UpdateNotesEntry> selectReleaseNotesForUpdate({
  required LatestVersion latest,
  required int currentBuildNumber,
  required String languageCode,
  ChangelogFeed? changelog,
}) {
  final result = <UpdateNotesEntry>[];
  String? earlyVersionToSkip;

  if (latest.channel == UpdateChannel.early && latest.releaseNotes != null) {
    final early = latest.releaseNotes!;
    earlyVersionToSkip = early.version;
    final localized = early.notes.forLanguageCode(languageCode);
    if (localized != null && localized.isNotEmpty) {
      result.add(
        UpdateNotesEntry(
          version: early.version,
          buildNumber: latest.buildNumber,
          notes: localized,
          channel: UpdateChannel.early,
        ),
      );
    }
  }

  if (changelog != null && changelog.versions.isNotEmpty) {
    final newer =
        changelog.versions
            .where(
              (entry) =>
                  entry.buildNumber > currentBuildNumber &&
                  (earlyVersionToSkip == null ||
                      entry.version != earlyVersionToSkip),
            )
            .toList()
          ..sort((a, b) => b.buildNumber.compareTo(a.buildNumber));

    for (final entry in newer) {
      final localized = entry.notes.forLanguageCode(languageCode);
      if (localized != null && localized.isNotEmpty) {
        result.add(
          UpdateNotesEntry(
            version: entry.version,
            buildNumber: entry.buildNumber,
            legacySummary: entry.legacySummary,
            notes: localized,
          ),
        );
      }
    }
  }

  return List.unmodifiable(result);
}

/// 更新後の報告に表示するリリースノート一覧を組み立てる。
///
/// [changelog] のうち `previousBuildNumber < buildNumber <= currentBuildNumber`
/// の版（前回起動時の次から、いま入っている版まで）を新しい順で返す。
/// 対象言語の項目が空の版は除く。該当が無ければ空リスト。
List<UpdateNotesEntry> selectReleaseNotesSinceUpdate({
  required int previousBuildNumber,
  required int currentBuildNumber,
  required String languageCode,
  ChangelogFeed? changelog,
}) {
  if (changelog == null) return const [];
  final installed =
      changelog.versions
          .where(
            (entry) =>
                entry.buildNumber > previousBuildNumber &&
                entry.buildNumber <= currentBuildNumber,
          )
          .toList()
        ..sort((a, b) => b.buildNumber.compareTo(a.buildNumber));
  return List.unmodifiable([
    for (final entry in installed)
      if (entry.notes.forLanguageCode(languageCode) case final localized?
          when localized.isNotEmpty)
        UpdateNotesEntry(
          version: entry.version,
          buildNumber: entry.buildNumber,
          legacySummary: entry.legacySummary,
          notes: localized,
        ),
  ]);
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
