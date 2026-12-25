import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_message.dart';
import '../../discord_presence/presentation/providers/discord_presence_provider.dart';
import '../../discord_presence/presentation/providers/ios_discord_relay_provider.dart';
import '../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../translation/domain/translation_models.dart';
import '../presentation/providers/app_icon_provider.dart';
import '../presentation/providers/app_locale_provider.dart';
import '../presentation/providers/appearance_provider.dart';
import '../presentation/providers/audio_quality_provider.dart';
import '../presentation/providers/autoplay_provider.dart';
import '../presentation/providers/general_settings_provider.dart';
import '../presentation/providers/keep_screen_on_provider.dart';
import '../presentation/providers/playback_history_provider.dart';
import '../presentation/providers/thermal_power_provider.dart';
import '../presentation/providers/video_quality_provider.dart';

/// 設定バックアップのパース・検証失敗時に投げる例外。
class SettingsBackupException extends AppMessageException {
  const SettingsBackupException(super.message);
}

/// 検証済みの設定インポート計画。
class ParsedSettingsBackup {
  const ParsedSettingsBackup({
    required this.values,
    required this.ignoredUnknownKeys,
  });

  /// 許可キーごとの正規化済み値（`null` はキー削除を意味する）。
  final Map<String, Object?> values;

  /// 将来版との互換のため無視した未知キー一覧。
  final List<String> ignoredUnknownKeys;

  int get applicableCount => values.length;
}

/// インポート適用結果。
class SettingsImportResult {
  const SettingsImportResult({
    required this.appliedCount,
    required this.ignoredUnknownCount,
    this.warningMessage,
  });

  final int appliedCount;
  final int ignoredUnknownCount;
  final AppMessage? warningMessage;
}

/// モバイル版 Kotone 設定の JSON エクスポート / インポートサービス。
///
/// セキュリティ保護のため `SharedPreferences.getKeys()` は走査せず、
/// [allowedKeys] の明示ホワイトリストのみを読み書きする。
class SettingsBackupService {
  static const String appId = 'kotone-mobile-settings';
  static const int formatVersion = 1;
  static const int maxImportChars = 65536;
  static const String libraryGridViewKey = 'library_grid_view_v1';

  /// Phase 1〜3 のエクスポート / インポート許可キー（完全列挙）。
  static const Set<String> allowedKeys = {
    AutoplayNotifier.prefKey,
    AudioQualityNotifier.prefKey,
    VideoQualityNotifier.prefKey,
    PlaybackHistoryNotifier.prefKey,
    AppIconNotifier.prefKey,
    libraryGridViewKey,
    LyricsSettingsNotifier.showTranslationKey,
    LyricsSettingsNotifier.showTranslitKey,
    LyricsSettingsNotifier.lowPowerKey,
    LyricsSettingsNotifier.targetLangKey,
    LyricsSettingsNotifier.autoTranslitKey,
    LyricsSettingsNotifier.perfOverlayKey,
    LyricsSettingsNotifier.landscapeLayoutKey,
    LyricsSettingsNotifier.providerOrderKey,
    LyricsSettingsNotifier.disabledProvidersKey,
    LyricsSettingsNotifier.fontScaleKey,
    LyricsSettingsNotifier.fontWeightKey,
    LyricsSettingsNotifier.subtextScaleKey,
    LyricsSettingsNotifier.romanOnlyKey,
    LyricsSettingsNotifier.textEffectsKey,
    LyricsSettingsNotifier.globalOffsetMsKey,
    KeepScreenOnNotifier.prefKey,
    AutoLowPowerSettingNotifier.prefKey,
    StartupTabNotifier.prefKey,
    HideExplicitNotifier.prefKey,
    AppThemeModeNotifier.prefKey,
    AppAccentColorNotifier.prefKey,
    AppLocaleNotifier.prefKey,
    DiscordPresenceSettingNotifier.prefKey,
    IosDiscordSettingNotifier.prefKey,
  };

  static final Set<String> _validIconIds = {
    for (final v in AppIconVariant.all) v.id,
  };

  static final Set<String> _validTargetLangCodes = {
    for (final l in TranslationTargetLanguage.values) l.code,
  };

  static final Set<String> _validProviderNames = {
    for (final p in kDefaultLyricsProviderOrder) p.name,
  };

  /// 現在の許可設定のみを JSON 文字列として書き出す。
  static Future<String> exportToJson({
    SharedPreferences? prefs,
    DateTime? now,
  }) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    final settings = <String, Object?>{};

    void putBool(String key, bool defaultValue) {
      settings[key] = store.getBool(key) ?? defaultValue;
    }

    putBool(AutoplayNotifier.prefKey, true);
    final quality = store.getString(AudioQualityNotifier.prefKey);
    settings[AudioQualityNotifier.prefKey] =
        (quality == AudioQuality.normal.name)
        ? AudioQuality.normal.name
        : AudioQuality.high.name;
    settings[VideoQualityNotifier.prefKey] = VideoQuality.fromStorage(
      store.getString(VideoQualityNotifier.prefKey),
    ).name;
    putBool(PlaybackHistoryNotifier.prefKey, true);
    final iconId = store.getString(AppIconNotifier.prefKey);
    settings[AppIconNotifier.prefKey] =
        (iconId != null && _validIconIds.contains(iconId))
        ? iconId
        : AppIconVariant.defaultVariant.id;
    putBool(libraryGridViewKey, false);

    putBool(LyricsSettingsNotifier.showTranslationKey, true);
    putBool(LyricsSettingsNotifier.showTranslitKey, true);
    putBool(LyricsSettingsNotifier.lowPowerKey, false);
    final targetLang = store.getString(LyricsSettingsNotifier.targetLangKey);
    settings[LyricsSettingsNotifier.targetLangKey] =
        TranslationTargetLanguage.fromCode(targetLang).code;
    putBool(LyricsSettingsNotifier.autoTranslitKey, true);
    putBool(LyricsSettingsNotifier.perfOverlayKey, false);
    settings[LyricsSettingsNotifier.landscapeLayoutKey] = store.getBool(
      LyricsSettingsNotifier.landscapeLayoutKey,
    );
    settings[LyricsSettingsNotifier.providerOrderKey] = _readProviderList(
      store.getString(LyricsSettingsNotifier.providerOrderKey),
      fallback: [for (final p in kDefaultLyricsProviderOrder) p.name],
    );
    settings[LyricsSettingsNotifier.disabledProvidersKey] = _readProviderList(
      store.getString(LyricsSettingsNotifier.disabledProvidersKey),
      fallback: const <String>[],
    );

    final fontScale = store.getDouble(LyricsSettingsNotifier.fontScaleKey);
    settings[LyricsSettingsNotifier.fontScaleKey] =
        (fontScale != null && !fontScale.isNaN && !fontScale.isInfinite)
        ? fontScale
              .clamp(
                LyricsSettingsState.minFontScale,
                LyricsSettingsState.maxFontScale,
              )
              .toDouble()
        : 1.0;
    settings[LyricsSettingsNotifier.fontWeightKey] =
        LyricsFontWeightOption.fromStorage(
          store.getString(LyricsSettingsNotifier.fontWeightKey),
        ).storageValue;
    final subtextScale = store.getDouble(
      LyricsSettingsNotifier.subtextScaleKey,
    );
    settings[LyricsSettingsNotifier.subtextScaleKey] =
        (subtextScale != null &&
            !subtextScale.isNaN &&
            !subtextScale.isInfinite)
        ? subtextScale
              .clamp(
                LyricsSettingsState.minSubtextScale,
                LyricsSettingsState.maxSubtextScale,
              )
              .toDouble()
        : 1.0;
    putBool(LyricsSettingsNotifier.romanOnlyKey, false);
    putBool(LyricsSettingsNotifier.textEffectsKey, false);
    final globalOffset =
        store.getInt(LyricsSettingsNotifier.globalOffsetMsKey) ?? 0;
    settings[LyricsSettingsNotifier.globalOffsetMsKey] = globalOffset.clamp(
      LyricsSettingsState.minGlobalOffsetMs,
      LyricsSettingsState.maxGlobalOffsetMs,
    );

    putBool(KeepScreenOnNotifier.prefKey, false);
    putBool(AutoLowPowerSettingNotifier.prefKey, true);
    settings[StartupTabNotifier.prefKey] = StartupTab.fromStorage(
      store.getString(StartupTabNotifier.prefKey),
    ).storageValue;
    putBool(HideExplicitNotifier.prefKey, false);
    settings[AppThemeModeNotifier.prefKey] = AppThemeModeOption.fromStorage(
      store.getString(AppThemeModeNotifier.prefKey),
    ).storageKey;
    settings[AppAccentColorNotifier.prefKey] = AppAccentColorOption.fromStorage(
      store.getString(AppAccentColorNotifier.prefKey),
    ).storageKey;
    settings[AppLocaleNotifier.prefKey] = AppLocaleOption.fromStorage(
      store.getString(AppLocaleNotifier.prefKey),
    ).storageKey;
    putBool(DiscordPresenceSettingNotifier.prefKey, false);
    putBool(IosDiscordSettingNotifier.prefKey, false);

    final payload = <String, Object?>{
      'app': appId,
      'version': formatVersion,
      'exportedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'settings': settings,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static List<String> _readProviderList(
    String? raw, {
    required List<String> fallback,
  }) {
    if (raw == null || raw.isEmpty) return fallback;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return fallback;
      final out = <String>[];
      for (final item in decoded) {
        if (item is String &&
            _validProviderNames.contains(item) &&
            !out.contains(item)) {
          out.add(item);
        }
      }
      return out;
    } catch (_) {
      return fallback;
    }
  }

  /// インポート JSON を fail-closed で検証する。
  ///
  /// 1 キーでも型または値域違反があれば [SettingsBackupException] を投げる。
  static ParsedSettingsBackup parseAndValidate(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupEmptyJson),
      );
    }
    if (trimmed.length > maxImportChars) {
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupTooLarge),
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupJsonInvalid),
      );
    }
    if (decoded is! Map) {
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupRootMustBeObject),
      );
    }
    if (decoded['app'] != appId) {
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupNotKotone),
      );
    }
    final version = decoded['version'];
    if (version is! int) {
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupVersionFieldInvalid),
      );
    }
    if (version != formatVersion) {
      throw SettingsBackupException(
        AppMessage(
          AppMessageKind.settingsBackupVersionUnsupported,
          version: version,
        ),
      );
    }
    final rawSettings = decoded['settings'];
    if (rawSettings is! Map) {
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupSettingsFieldInvalid),
      );
    }

    final validated = <String, Object?>{};
    final ignored = <String>[];

    for (final entry in rawSettings.entries) {
      final key = entry.key;
      if (key is! String) {
        throw const SettingsBackupException(
          AppMessage(AppMessageKind.settingsBackupSettingsKeyNotString),
        );
      }
      if (!allowedKeys.contains(key)) {
        ignored.add(key);
        continue;
      }
      validated[key] = _validateValue(key, entry.value);
    }

    return ParsedSettingsBackup(
      values: Map<String, Object?>.unmodifiable(validated),
      ignoredUnknownKeys: List<String>.unmodifiable(ignored),
    );
  }

  static Object? _validateValue(String key, Object? value) {
    switch (key) {
      case AutoplayNotifier.prefKey:
      case PlaybackHistoryNotifier.prefKey:
      case libraryGridViewKey:
      case LyricsSettingsNotifier.showTranslationKey:
      case LyricsSettingsNotifier.showTranslitKey:
      case LyricsSettingsNotifier.lowPowerKey:
      case LyricsSettingsNotifier.autoTranslitKey:
      case LyricsSettingsNotifier.perfOverlayKey:
      case LyricsSettingsNotifier.romanOnlyKey:
      case LyricsSettingsNotifier.textEffectsKey:
      case KeepScreenOnNotifier.prefKey:
      case AutoLowPowerSettingNotifier.prefKey:
      case HideExplicitNotifier.prefKey:
      case DiscordPresenceSettingNotifier.prefKey:
      case IosDiscordSettingNotifier.prefKey:
        if (value is! bool) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyMustBeBool,
              keyName: key,
            ),
          );
        }
        return value;

      case LyricsSettingsNotifier.landscapeLayoutKey:
        if (value != null && value is! bool) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyMustBeBoolOrNull,
              keyName: key,
            ),
          );
        }
        return value;

      case AudioQualityNotifier.prefKey:
        if (value is! String ||
            (value != AudioQuality.high.name &&
                value != AudioQuality.normal.name)) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyValueInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case VideoQualityNotifier.prefKey:
        if (value is! String || VideoQuality.tryParse(value) == null) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyValueInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case AppIconNotifier.prefKey:
        if (value is! String || !_validIconIds.contains(value)) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyIconIdInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case LyricsSettingsNotifier.targetLangKey:
        if (value is! String || !_validTargetLangCodes.contains(value)) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyLanguageCodeInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case LyricsSettingsNotifier.providerOrderKey:
        if (value is! List) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyMustBeArray,
              keyName: key,
            ),
          );
        }
        final list = <String>[];
        for (final item in value) {
          if (item is! String || !_validProviderNames.contains(item)) {
            throw SettingsBackupException(
              AppMessage(
                AppMessageKind.settingsBackupKeyInvalidProvider,
                keyName: key,
              ),
            );
          }
          if (list.contains(item)) {
            throw SettingsBackupException(
              AppMessage(
                AppMessageKind.settingsBackupKeyDuplicateProvider,
                keyName: key,
              ),
            );
          }
          list.add(item);
        }
        return list;

      case LyricsSettingsNotifier.disabledProvidersKey:
        if (value is! List) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyMustBeArray,
              keyName: key,
            ),
          );
        }
        final list = <String>[];
        for (final item in value) {
          if (item is! String || !_validProviderNames.contains(item)) {
            throw SettingsBackupException(
              AppMessage(
                AppMessageKind.settingsBackupKeyInvalidProvider,
                keyName: key,
              ),
            );
          }
          if (!list.contains(item)) {
            list.add(item);
          }
        }
        return list;

      case LyricsSettingsNotifier.fontScaleKey:
        return _validateDoubleRange(
          key,
          value,
          LyricsSettingsState.minFontScale,
          LyricsSettingsState.maxFontScale,
        );

      case LyricsSettingsNotifier.subtextScaleKey:
        return _validateDoubleRange(
          key,
          value,
          LyricsSettingsState.minSubtextScale,
          LyricsSettingsState.maxSubtextScale,
        );

      case LyricsSettingsNotifier.fontWeightKey:
        if (value is! String ||
            LyricsFontWeightOption.tryParse(value) == null) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyFontWeightInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case LyricsSettingsNotifier.globalOffsetMsKey:
        if (value is! int) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyMustBeInteger,
              keyName: key,
            ),
          );
        }
        if (value < LyricsSettingsState.minGlobalOffsetMs ||
            value > LyricsSettingsState.maxGlobalOffsetMs) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyOutOfRange,
              keyName: key,
            ),
          );
        }
        return value;

      case StartupTabNotifier.prefKey:
        if (value is! String || StartupTab.tryParse(value) == null) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyStartupTabInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case AppThemeModeNotifier.prefKey:
        if (value is! String || AppThemeModeOption.tryParse(value) == null) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyThemeModeInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case AppAccentColorNotifier.prefKey:
        if (value is! String || AppAccentColorOption.tryParse(value) == null) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyAccentColorInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      case AppLocaleNotifier.prefKey:
        if (value is! String || AppLocaleOption.tryParse(value) == null) {
          throw SettingsBackupException(
            AppMessage(
              AppMessageKind.settingsBackupKeyDisplayLanguageInvalid,
              keyName: key,
            ),
          );
        }
        return value;

      default:
        throw SettingsBackupException(
          AppMessage(AppMessageKind.settingsBackupUnsupportedKey, keyName: key),
        );
    }
  }

  static double _validateDoubleRange(
    String key,
    Object? value,
    double min,
    double max,
  ) {
    if (value is! num) {
      throw SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupKeyMustBeNumber, keyName: key),
      );
    }
    final d = value.toDouble();
    if (d.isNaN || d.isInfinite || d < min || d > max) {
      throw SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupKeyOutOfRange, keyName: key),
      );
    }
    return d;
  }

  /// 検証済み設定を SharedPreferences へ書き込み、途中失敗時はロールバックする。
  ///
  /// [ref] を渡すと対象プロバイダを再読み込みし、アプリアイコンのネイティブ切替も行う。
  static Future<SettingsImportResult> applyBackup(
    ParsedSettingsBackup backup, {
    SharedPreferences? prefs,
    WidgetRef? ref,
    ProviderContainer? container,
    @visibleForTesting
    Future<void> Function(String key, Object? value)? writeOverrideForTest,
  }) async {
    final store = prefs ?? await SharedPreferences.getInstance();

    // 現行の許可キー値を退避して、途中失敗時のロールバックに備える。
    final snapshot = <String, Object?>{
      for (final key in backup.values.keys) key: store.get(key),
    };

    Future<void> writeKey(String key, Object? value) async {
      if (writeOverrideForTest != null) {
        await writeOverrideForTest(key, value);
      }
      if (key == AppIconNotifier.prefKey) {
        final variant = AppIconVariant.fromNativeName(value as String?);
        if (variant.isDefault) {
          await store.remove(key);
        } else {
          await store.setString(key, variant.id);
        }
        return;
      }
      if (key == LyricsSettingsNotifier.providerOrderKey ||
          key == LyricsSettingsNotifier.disabledProvidersKey) {
        await store.setString(key, jsonEncode(value as List<String>));
        return;
      }
      if (value == null) {
        await store.remove(key);
      } else if (value is bool) {
        await store.setBool(key, value);
      } else if (value is int) {
        await store.setInt(key, value);
      } else if (value is double) {
        await store.setDouble(key, value);
      } else if (value is String) {
        await store.setString(key, value);
      }
    }

    Future<void> restoreRawKey(String key, Object? rawValue) async {
      if (rawValue == null) {
        await store.remove(key);
      } else if (rawValue is bool) {
        await store.setBool(key, rawValue);
      } else if (rawValue is int) {
        await store.setInt(key, rawValue);
      } else if (rawValue is double) {
        await store.setDouble(key, rawValue);
      } else if (rawValue is String) {
        await store.setString(key, rawValue);
      }
    }

    try {
      for (final entry in backup.values.entries) {
        await writeKey(entry.key, entry.value);
      }
    } catch (e) {
      for (final entry in snapshot.entries) {
        try {
          await restoreRawKey(entry.key, entry.value);
        } catch (_) {}
      }
      throw const SettingsBackupException(
        AppMessage(AppMessageKind.settingsBackupSaveRolledBack),
      );
    }

    AppMessage? warningMessage;
    Future<void> reloadAll({required bool skipIconReload}) async {
      if (ref != null) {
        await Future.wait<void>([
          ref.read(autoplayProvider.notifier).reloadFromPrefs(),
          ref.read(audioQualityProvider.notifier).reloadFromPrefs(),
          ref.read(videoQualityProvider.notifier).reloadFromPrefs(),
          ref.read(playbackHistoryProvider.notifier).reloadFromPrefs(),
          ref.read(lyricsSettingsProvider.notifier).reloadFromPrefs(),
          ref.read(keepScreenOnProvider.notifier).reloadFromPrefs(),
          ref.read(autoLowPowerSettingProvider.notifier).reloadFromPrefs(),
          ref.read(startupTabProvider.notifier).reloadFromPrefs(),
          ref.read(hideExplicitProvider.notifier).reloadFromPrefs(),
          ref.read(appThemeModeProvider.notifier).reloadFromPrefs(),
          ref.read(appAccentColorProvider.notifier).reloadFromPrefs(),
          ref.read(appLocaleProvider.notifier).reloadFromPrefs(),
          ref.read(discordPresenceSettingProvider.notifier).reloadFromPrefs(),
          ref.read(iosDiscordSettingProvider.notifier).reloadFromPrefs(),
          if (!skipIconReload)
            ref.read(appIconProvider.notifier).reloadFromPrefs(),
        ]);
      } else if (container != null) {
        await Future.wait<void>([
          container.read(autoplayProvider.notifier).reloadFromPrefs(),
          container.read(audioQualityProvider.notifier).reloadFromPrefs(),
          container.read(videoQualityProvider.notifier).reloadFromPrefs(),
          container.read(playbackHistoryProvider.notifier).reloadFromPrefs(),
          container.read(lyricsSettingsProvider.notifier).reloadFromPrefs(),
          container.read(keepScreenOnProvider.notifier).reloadFromPrefs(),
          container
              .read(autoLowPowerSettingProvider.notifier)
              .reloadFromPrefs(),
          container.read(startupTabProvider.notifier).reloadFromPrefs(),
          container.read(hideExplicitProvider.notifier).reloadFromPrefs(),
          container.read(appThemeModeProvider.notifier).reloadFromPrefs(),
          container.read(appAccentColorProvider.notifier).reloadFromPrefs(),
          container.read(appLocaleProvider.notifier).reloadFromPrefs(),
          container
              .read(discordPresenceSettingProvider.notifier)
              .reloadFromPrefs(),
          container.read(iosDiscordSettingProvider.notifier).reloadFromPrefs(),
          if (!skipIconReload)
            container.read(appIconProvider.notifier).reloadFromPrefs(),
        ]);
      }
    }

    if (ref != null || container != null) {
      final hasIconUpdate = backup.values.containsKey(AppIconNotifier.prefKey);
      await reloadAll(skipIconReload: hasIconUpdate);
      if (hasIconUpdate) {
        final targetVariant = AppIconVariant.fromNativeName(
          backup.values[AppIconNotifier.prefKey] as String?,
        );
        final iconNotifier = ref != null
            ? ref.read(appIconProvider.notifier)
            : container!.read(appIconProvider.notifier);
        final iconOk = await iconNotifier.applyImportedVariant(targetVariant);
        if (!iconOk) {
          // ネイティブ切替失敗時は保存値と実アイコンの乖離を防ぐためアイコンキーだけ旧値へ戻す。
          await restoreRawKey(
            AppIconNotifier.prefKey,
            snapshot[AppIconNotifier.prefKey],
          );
          await iconNotifier.reloadFromPrefs();
          warningMessage = const AppMessage(
            AppMessageKind.settingsBackupIconSwitchRolledBack,
          );
        }
      }
    }

    return SettingsImportResult(
      appliedCount: backup.applicableCount,
      ignoredUnknownCount: backup.ignoredUnknownKeys.length,
      warningMessage: warningMessage,
    );
  }
}
