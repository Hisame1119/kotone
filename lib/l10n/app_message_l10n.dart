import '../core/app_message.dart';
import 'app_l10n.dart';

/// [AppMessage] を表示ロケールの文言へ解決する。
extension AppMessageL10n on AppLocalizations {
  String resolveAppMessage(AppMessage message) {
    return switch (message.kind) {
      AppMessageKind.serverMessage => errorServerMessage(message.detail ?? ''),
      AppMessageKind.networkError => errorNetwork,
      AppMessageKind.communicationError => errorCommunication,
      AppMessageKind.rateLimited => errorRateLimited,
      AppMessageKind.clockSkewAuth => errorClockSkewAuth,
      AppMessageKind.alreadyDoneOrUnavailable => errorAlreadyDoneOrUnavailable,
      AppMessageKind.pcEmptyResponse => authPcEmptyResponse,
      AppMessageKind.pcBrowserLaunchFailed => authPcBrowserLaunchFailed,
      AppMessageKind.pcServerCommunicationFailed =>
        authPcServerCommunicationFailed,
      AppMessageKind.pcBrowserLoginStartFailed => authPcBrowserLoginStartFailed,
      AppMessageKind.invalidSapisidCookie => authInvalidSapisidCookie,
      AppMessageKind.explicitSkipped => playerExplicitSkipped,
      AppMessageKind.streamUnavailable => playerStreamUnavailable,
      AppMessageKind.stationOffAir => stationOffAir,
      AppMessageKind.castPlaybackFailed => castPlaybackFailed,
      AppMessageKind.streamLoadFailed => playerStreamLoadFailed(
        message.detail ?? '',
      ),
      AppMessageKind.playbackStartFailed => playerStartFailed(
        message.detail ?? '',
      ),
      AppMessageKind.streamRefetchFailed => playerStreamRefetchFailed,
      AppMessageKind.streamRefetchFailedDetail =>
        playerStreamRefetchFailedDetail(message.detail ?? ''),
      AppMessageKind.nativePlaybackErrorCode => playerNativeErrorCode(
        message.code ?? 0,
      ),
      AppMessageKind.audioFetchHttpFailed => playerAudioFetchHttpFailed(
        message.status ?? 0,
      ),
      AppMessageKind.audioDecodePrepareFailed => playerAudioDecodePrepareFailed(
        message.detail ?? '',
      ),
      AppMessageKind.autoplayBlocked => playerAutoplayBlocked,
      AppMessageKind.playbackFailedDetail => playerPlaybackFailedDetail(
        message.detail ?? '',
      ),
      AppMessageKind.audioLoadOrPlaybackFailed =>
        playerAudioLoadOrPlaybackFailed,
      AppMessageKind.audioErrorCode => playerAudioErrorCode(
        message.codeLabel ?? '',
      ),
      AppMessageKind.audioErrorCodeDetail => playerAudioErrorCodeDetail(
        message.codeLabel ?? '',
        message.detail ?? '',
      ),
      AppMessageKind.downloadStreamUnavailable => downloadStreamUnavailable,
      AppMessageKind.downloadNoAudioFormat => downloadNoAudioFormat,
      AppMessageKind.downloadAudioDataEmpty => downloadAudioDataEmpty,
      AppMessageKind.downloadFailedDetail => downloadFailedDetail(
        message.detail ?? '',
      ),
      AppMessageKind.downloadOfflineStorageUnavailable =>
        downloadOfflineStorageUnavailable,
      AppMessageKind.unisonInvalidVote => unisonInvalidVote,
      AppMessageKind.unisonVoteAcceptedDelayed => unisonVoteAcceptedDelayed,
      AppMessageKind.unisonVoteUpSent => unisonVoteUpSent,
      AppMessageKind.unisonVoteDownSent => unisonVoteDownSent,
      AppMessageKind.unisonVoteSendFailed => unisonVoteSendFailed,
      AppMessageKind.unisonVoteRemoved => unisonVoteRemoved,
      AppMessageKind.unisonVoteRemoveFailed => unisonVoteRemoveFailed,
      AppMessageKind.unisonRequestMissingTrackInfo =>
        unisonRequestMissingTrackInfo,
      AppMessageKind.unisonRequestAlreadyAvailable =>
        unisonRequestAlreadyAvailable,
      AppMessageKind.unisonRequestAlreadyRequested =>
        message.count != null
            ? unisonRequestAlreadyRequestedCount(message.count!)
            : unisonRequestAlreadyRequested,
      AppMessageKind.unisonRequestSent =>
        message.count != null
            ? unisonRequestSentCount(message.count!)
            : unisonRequestSent,
      AppMessageKind.unisonRequestSendFailed => unisonRequestSendFailed,
      AppMessageKind.unisonReportSent => unisonReportSent,
      AppMessageKind.unisonReportSendFailed => unisonReportSendFailed,
      AppMessageKind.unisonSending => unisonSending,
      AppMessageKind.unisonRequestSending => unisonRequestSending,
      AppMessageKind.unisonIdentityJsonInvalid => unisonIdentityJsonInvalid,
      AppMessageKind.unisonIdentityExportInvalid => unisonIdentityExportInvalid,
      AppMessageKind.unisonIdentityExportVersionUnsupported =>
        unisonIdentityExportVersionUnsupported,
      AppMessageKind.unisonIdentityExportMissingFields =>
        unisonIdentityExportMissingFields,
      AppMessageKind.unisonIdentityCertificateInvalid =>
        unisonIdentityCertificateInvalid,
      AppMessageKind.unisonIdentityKeyMismatch => unisonIdentityKeyMismatch,
      AppMessageKind.unisonIdentityStoredLoadFailed =>
        unisonIdentityStoredLoadFailed,
      AppMessageKind.unisonIdentityStoredInvalid => unisonIdentityStoredInvalid,
      AppMessageKind.unisonIdentityStoredCorrupt => unisonIdentityStoredCorrupt,
      AppMessageKind.settingsBackupEmptyJson => settingsBackupEmptyJson,
      AppMessageKind.settingsBackupTooLarge => settingsBackupTooLarge,
      AppMessageKind.settingsBackupJsonInvalid => settingsBackupJsonInvalid,
      AppMessageKind.settingsBackupRootMustBeObject =>
        settingsBackupRootMustBeObject,
      AppMessageKind.settingsBackupNotKotone => settingsBackupNotKotone,
      AppMessageKind.settingsBackupVersionFieldInvalid =>
        settingsBackupVersionFieldInvalid,
      AppMessageKind.settingsBackupVersionUnsupported =>
        settingsBackupVersionUnsupported(message.version ?? 0),
      AppMessageKind.settingsBackupSettingsFieldInvalid =>
        settingsBackupSettingsFieldInvalid,
      AppMessageKind.settingsBackupSettingsKeyNotString =>
        settingsBackupSettingsKeyNotString,
      AppMessageKind.settingsBackupKeyMustBeBool => settingsBackupKeyMustBeBool(
        message.keyName ?? '',
      ),
      AppMessageKind.settingsBackupKeyMustBeBoolOrNull =>
        settingsBackupKeyMustBeBoolOrNull(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyValueInvalid =>
        settingsBackupKeyValueInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyIconIdInvalid =>
        settingsBackupKeyIconIdInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyLanguageCodeInvalid =>
        settingsBackupKeyLanguageCodeInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyMustBeArray =>
        settingsBackupKeyMustBeArray(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyInvalidProvider =>
        settingsBackupKeyInvalidProvider(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyDuplicateProvider =>
        settingsBackupKeyDuplicateProvider(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyFontWeightInvalid =>
        settingsBackupKeyFontWeightInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyMustBeInteger =>
        settingsBackupKeyMustBeInteger(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyOutOfRange => settingsBackupKeyOutOfRange(
        message.keyName ?? '',
      ),
      AppMessageKind.settingsBackupKeyStartupTabInvalid =>
        settingsBackupKeyStartupTabInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyThemeModeInvalid =>
        settingsBackupKeyThemeModeInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyAccentColorInvalid =>
        settingsBackupKeyAccentColorInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyDisplayLanguageInvalid =>
        settingsBackupKeyDisplayLanguageInvalid(message.keyName ?? ''),
      AppMessageKind.settingsBackupUnsupportedKey =>
        settingsBackupUnsupportedKey(message.keyName ?? ''),
      AppMessageKind.settingsBackupKeyMustBeNumber =>
        settingsBackupKeyMustBeNumber(message.keyName ?? ''),
      AppMessageKind.settingsBackupSaveRolledBack =>
        settingsBackupSaveRolledBack(
          (message.detail != null && message.detail!.trim().isNotEmpty)
              ? message.detail!
              : errorCommunication,
        ),
      AppMessageKind.settingsBackupIconSwitchRolledBack =>
        settingsBackupIconSwitchRolledBack,
      AppMessageKind.appIconChangeFailed => settingsAppIconChangeFailed,
      AppMessageKind.appIconChangeFailedDetail =>
        settingsAppIconChangeFailedDetail(message.detail ?? ''),
      AppMessageKind.tvLoginInvalidAddress => msgTvLoginInvalidAddress,
      AppMessageKind.tvLoginInvalidPin => msgTvLoginInvalidPin,
      AppMessageKind.tvLoginWrongPin => msgTvLoginWrongPin,
      AppMessageKind.tvLoginTooManyAttempts => msgTvLoginTooManyAttempts,
      AppMessageKind.tvLoginSessionExpired => msgTvLoginSessionExpired,
      AppMessageKind.tvLoginVerificationFailed => msgTvLoginVerificationFailed,
      AppMessageKind.tvLoginNetworkFailed => msgTvLoginNetworkFailed,
      AppMessageKind.tvLoginNotSignedIn => msgTvLoginNotSignedIn,
      AppMessageKind.tvLoginInvalidCredentials => msgTvLoginInvalidCredentials,
      AppMessageKind.tvLoginServerStartFailed => msgTvLoginServerStartFailed,
      AppMessageKind.tvUpdateMetadataUnavailable =>
        msgTvUpdateMetadataUnavailable,
      AppMessageKind.tvUpdateNoNewerVersion => msgTvUpdateNoNewerVersion,
      AppMessageKind.tvUpdatePermissionRequired =>
        msgTvUpdatePermissionRequired,
      AppMessageKind.tvUpdateStorageUnavailable =>
        msgTvUpdateStorageUnavailable,
      AppMessageKind.tvUpdateDownloadFailed => msgTvUpdateDownloadFailed,
      AppMessageKind.tvUpdateVerificationFailed =>
        msgTvUpdateVerificationFailed,
      AppMessageKind.tvUpdateInstallFailed => msgTvUpdateInstallFailed,
      AppMessageKind.discordPairInvalidCode => msgDiscordPairInvalidCode,
      AppMessageKind.discordPairFailed => msgDiscordPairFailed,
      AppMessageKind.discordPairRateLimited => msgDiscordPairRateLimited,
      AppMessageKind.discordPairNetworkFailed => msgDiscordPairNetworkFailed,
    };
  }
}
