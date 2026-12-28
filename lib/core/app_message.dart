/// 表示文言を data 層・コントローラ層で固定せず、UI 層で
/// 表示ロケールに合わせて解決するためのメッセージ種別。
///
/// 文言そのものは ARB 側に置き、ここでは種別と差し込み値だけを持つ。
enum AppMessageKind {
  serverMessage,
  networkError,
  communicationError,
  rateLimited,
  clockSkewAuth,
  alreadyDoneOrUnavailable,
  pcEmptyResponse,
  pcBrowserLaunchFailed,
  pcServerCommunicationFailed,
  pcBrowserLoginStartFailed,
  invalidSapisidCookie,
  explicitSkipped,
  streamUnavailable,
  stationOffAir,
  castPlaybackFailed,
  streamLoadFailed,
  playbackStartFailed,
  streamRefetchFailed,
  streamRefetchFailedDetail,
  nativePlaybackErrorCode,
  audioFetchHttpFailed,
  audioDecodePrepareFailed,
  autoplayBlocked,
  playbackFailedDetail,
  audioLoadOrPlaybackFailed,
  audioErrorCode,
  audioErrorCodeDetail,
  downloadStreamUnavailable,
  downloadNoAudioFormat,
  downloadAudioDataEmpty,
  downloadFailedDetail,
  downloadOfflineStorageUnavailable,
  unisonInvalidVote,
  unisonVoteAcceptedDelayed,
  unisonVoteUpSent,
  unisonVoteDownSent,
  unisonVoteSendFailed,
  unisonVoteRemoved,
  unisonVoteRemoveFailed,
  unisonRequestMissingTrackInfo,
  unisonRequestAlreadyAvailable,
  unisonRequestAlreadyRequested,
  unisonRequestSent,
  unisonRequestSendFailed,
  unisonReportSent,
  unisonReportSendFailed,
  unisonSending,
  unisonRequestSending,
  unisonIdentityJsonInvalid,
  unisonIdentityExportInvalid,
  unisonIdentityExportVersionUnsupported,
  unisonIdentityExportMissingFields,
  unisonIdentityCertificateInvalid,
  unisonIdentityKeyMismatch,
  unisonIdentityStoredLoadFailed,
  unisonIdentityStoredInvalid,
  unisonIdentityStoredCorrupt,
  settingsBackupEmptyJson,
  settingsBackupTooLarge,
  settingsBackupJsonInvalid,
  settingsBackupRootMustBeObject,
  settingsBackupNotKotone,
  settingsBackupVersionFieldInvalid,
  settingsBackupVersionUnsupported,
  settingsBackupSettingsFieldInvalid,
  settingsBackupSettingsKeyNotString,
  settingsBackupKeyMustBeBool,
  settingsBackupKeyMustBeBoolOrNull,
  settingsBackupKeyValueInvalid,
  settingsBackupKeyIconIdInvalid,
  settingsBackupKeyLanguageCodeInvalid,
  settingsBackupKeyMustBeArray,
  settingsBackupKeyInvalidProvider,
  settingsBackupKeyDuplicateProvider,
  settingsBackupKeyFontWeightInvalid,
  settingsBackupKeyMustBeInteger,
  settingsBackupKeyOutOfRange,
  settingsBackupKeyStartupTabInvalid,
  settingsBackupKeyThemeModeInvalid,
  settingsBackupKeyAccentColorInvalid,
  settingsBackupKeyDisplayLanguageInvalid,
  settingsBackupUnsupportedKey,
  settingsBackupKeyMustBeNumber,
  settingsBackupSaveRolledBack,
  settingsBackupIconSwitchRolledBack,
  appIconChangeFailed,
  appIconChangeFailedDetail,
  tvLoginInvalidAddress,
  tvLoginInvalidPin,
  tvLoginWrongPin,
  tvLoginTooManyAttempts,
  tvLoginSessionExpired,
  tvLoginVerificationFailed,
  tvLoginNetworkFailed,
  tvLoginNotSignedIn,
  tvLoginInvalidCredentials,
  tvLoginServerStartFailed,
  tvUpdateMetadataUnavailable,
  tvUpdateNoNewerVersion,
  tvUpdatePermissionRequired,
  tvUpdateStorageUnavailable,
  tvUpdateDownloadFailed,
  tvUpdateVerificationFailed,
  tvUpdateInstallFailed,
  discordPairInvalidCode,
  discordPairFailed,
  discordPairRateLimited,
  discordPairNetworkFailed,
}

/// UI 層で解決する表示メッセージ（種別＋差し込み値）。
class AppMessage {
  const AppMessage(
    this.kind, {
    this.count,
    this.detail,
    this.keyName,
    this.version,
    this.code,
    this.codeLabel,
    this.status,
  });

  const AppMessage.server(String detail)
    : this(AppMessageKind.serverMessage, detail: detail);

  final AppMessageKind kind;

  /// 件数（リクエスト件数など）。
  final int? count;

  /// 技術的詳細・サーバー文言など、そのまま差し込む文字列。
  final String? detail;

  /// 設定キー名。
  final String? keyName;

  /// バックアップ形式の版番号。
  final int? version;

  /// ネイティブ再生のエラーコード。
  final int? code;

  /// Web 音声エラーの定数名（`MEDIA_ERR_*`）。
  final String? codeLabel;

  /// HTTP ステータス。
  final int? status;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppMessage &&
          kind == other.kind &&
          count == other.count &&
          detail == other.detail &&
          keyName == other.keyName &&
          version == other.version &&
          code == other.code &&
          codeLabel == other.codeLabel &&
          status == other.status;

  @override
  int get hashCode => Object.hash(
    kind,
    count,
    detail,
    keyName,
    version,
    code,
    codeLabel,
    status,
  );

  @override
  String toString() => 'AppMessage(${kind.name})';
}

/// [AppMessage] を運ぶ例外。表示経路のある data 層エラーで使う。
class AppMessageException implements Exception {
  const AppMessageException(this.message);

  final AppMessage message;

  @override
  String toString() => message.toString();
}
