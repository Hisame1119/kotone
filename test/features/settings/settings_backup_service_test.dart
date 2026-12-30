import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/discord_presence_provider.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/ios_discord_relay_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/data/settings_backup_service.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_icon_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/audio_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/autoplay_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/general_settings_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/keep_screen_on_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/playback_history_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';

class _ControllableAppIconService implements AppIconService {
  _ControllableAppIconService({this.failOnSet = false});

  bool failOnSet;
  String? currentName;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<String?> getCurrentIconName() async => currentName;

  @override
  Future<void> setIconName(String? iconName) async {
    if (failOnSet) {
      throw PlatformException(code: 'SET_ICON_FAILED', message: 'failed');
    }
    currentName = iconName;
  }
}

void main() {
  test('エクスポート出力は許可キー集合と完全一致し、除外キー・秘密情報が一切含まれない', () async {
    SharedPreferences.setMockInitialValues({
      // 許可キーの一部
      AutoplayNotifier.prefKey: false,
      AudioQualityNotifier.prefKey: 'normal',
      VideoQualityNotifier.prefKey: 'standard',
      LyricsSettingsNotifier.fontScaleKey: 1.25,
      LyricsSettingsNotifier.globalOffsetMsKey: -150,
      StartupTabNotifier.prefKey: 'library',
      HideExplicitNotifier.prefKey: true,
      AppThemeModeNotifier.prefKey: 'light',
      AppAccentColorNotifier.prefKey: 'ocean',
      AppLocaleNotifier.prefKey: 'en',
      // 除外対象・秘密情報系キー
      'update_channel_v1': 'early',
      'ytm_player_volume_v1': 0.5,
      'ytm_liked_video_ids_v1': '["abc"]',
      'ytm_recent_tracks_v1': '[]',
      'ytm_recent_played_at_v1': '{}',
      'ytm_search_history_v1': '["query"]',
      'download_pending_queue_v1': '[]',
      'smart_download_settings_v1': '{}',
      'downloads_standalone_track_ids_v1': '[]',
      'lyrics_offset_ms::v1': 200,
      'lyrics_video_offset_ms::v1': -350,
      'update_dismissed_build': 132,
      'update_last_seen_build': 132,
      'unison_private_key_secret': 'SUPER_SECRET',
      'auth_cookie_header': 'SAPISID=SECRET',
      'ios_discord_pair_credentials_v1': '{"phone_token":"SECRET_PHONE_TOKEN"}',
    });

    final raw = await SettingsBackupService.exportToJson();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded['app'], SettingsBackupService.appId);
    expect(decoded['version'], SettingsBackupService.formatVersion);

    final settings = decoded['settings'] as Map<String, dynamic>;
    expect(settings.keys.toSet(), equals(SettingsBackupService.allowedKeys));
    expect(raw.contains('SUPER_SECRET'), isFalse);
    expect(raw.contains('SAPISID'), isFalse);
    expect(raw.contains('SECRET_PHONE_TOKEN'), isFalse);
    expect(settings.containsKey('ios_discord_pair_credentials_v1'), isFalse);
    expect(settings.containsKey('update_channel_v1'), isFalse);
    expect(settings.containsKey('ytm_player_volume_v1'), isFalse);
    expect(settings[AutoplayNotifier.prefKey], isFalse);
    expect(settings[AudioQualityNotifier.prefKey], 'normal');
    expect(settings[VideoQualityNotifier.prefKey], 'standard');
    expect(settings[LyricsSettingsNotifier.fontScaleKey], 1.25);
    expect(settings[LyricsSettingsNotifier.globalOffsetMsKey], -150);
    expect(settings[StartupTabNotifier.prefKey], 'library');
    expect(settings[HideExplicitNotifier.prefKey], isTrue);
    expect(settings[AppThemeModeNotifier.prefKey], 'light');
    expect(settings[AppAccentColorNotifier.prefKey], 'ocean');
    expect(settings[AppLocaleNotifier.prefKey], 'en');
    expect(SettingsBackupService.allowedKeys.length, 30);
    expect(settings[AutoLowPowerSettingNotifier.prefKey], isTrue);
    expect(settings[DiscordPresenceSettingNotifier.prefKey], isFalse);
    expect(settings[IosDiscordSettingNotifier.prefKey], isFalse);
    expect(settings[LyricsSettingsNotifier.textEffectsKey], isFalse);
  });

  test(
    '正常インポートは全プロバイダへ反映され、未知キーは無視し、showTranslit=false+romanOnly=true も受理する',
    () async {
      SharedPreferences.setMockInitialValues({});
      final iconService = _ControllableAppIconService();
      final container = ProviderContainer(
        overrides: [appIconServiceProvider.overrideWithValue(iconService)],
      );
      addTearDown(container.dispose);

      final jsonText = jsonEncode({
        'app': SettingsBackupService.appId,
        'version': 1,
        'settings': {
          AutoplayNotifier.prefKey: false,
          AudioQualityNotifier.prefKey: 'normal',
          VideoQualityNotifier.prefKey: 'low',
          PlaybackHistoryNotifier.prefKey: false,
          AppIconNotifier.prefKey: 'kotone_ytm_emerald',
          LyricsSettingsNotifier.showTranslitKey: false,
          LyricsSettingsNotifier.romanOnlyKey: true,
          LyricsSettingsNotifier.textEffectsKey: true,
          LyricsSettingsNotifier.fontScaleKey: 1, // int も double として受理
          LyricsSettingsNotifier.fontWeightKey: 'bold',
          LyricsSettingsNotifier.subtextScaleKey: 1.2,
          LyricsSettingsNotifier.globalOffsetMsKey: 250,
          LyricsSettingsNotifier.targetLangKey: 'en',
          KeepScreenOnNotifier.prefKey: true,
          StartupTabNotifier.prefKey: 'search',
          HideExplicitNotifier.prefKey: true,
          AppThemeModeNotifier.prefKey: 'light',
          AppAccentColorNotifier.prefKey: 'violet',
          AppLocaleNotifier.prefKey: 'en',
          DiscordPresenceSettingNotifier.prefKey: true,
          IosDiscordSettingNotifier.prefKey: true,
          'future_unknown_key_v99': 'ignored',
        },
      });

      final parsed = SettingsBackupService.parseAndValidate(jsonText);
      expect(parsed.ignoredUnknownKeys, ['future_unknown_key_v99']);
      final result = await SettingsBackupService.applyBackup(
        parsed,
        container: container,
      );
      expect(result.appliedCount, 21);
      expect(result.ignoredUnknownCount, 1);
      expect(result.warningMessage, isNull);

      expect(container.read(autoplayProvider), isFalse);
      expect(container.read(audioQualityProvider), AudioQuality.normal);
      expect(container.read(videoQualityProvider), VideoQuality.low);
      expect(container.read(playbackHistoryProvider), isFalse);
      expect(container.read(keepScreenOnProvider), isTrue);
      expect(container.read(startupTabProvider), StartupTab.search);
      expect(container.read(hideExplicitProvider), isTrue);
      expect(container.read(appThemeModeProvider), AppThemeModeOption.light);
      expect(
        container.read(appAccentColorProvider),
        AppAccentColorOption.violet,
      );
      expect(container.read(appLocaleProvider), AppLocaleOption.en);
      expect(container.read(discordPresenceSettingProvider), isTrue);
      expect(container.read(iosDiscordSettingProvider), isTrue);
      expect(
        container.read(appIconProvider).currentVariant.id,
        'kotone_ytm_emerald',
      );
      expect(iconService.currentName, 'kotone_ytm_emerald');

      final lyrics = container.read(lyricsSettingsProvider);
      expect(lyrics.showTransliteration, isFalse);
      expect(lyrics.romanOnly, isTrue);
      expect(lyrics.effectiveRomanOnly, isFalse);
      expect(lyrics.textEffects, isTrue);
      expect(lyrics.fontScale, 1.0);
      expect(lyrics.fontWeight, LyricsFontWeightOption.bold);
      expect(lyrics.subtextScale, 1.2);
      expect(lyrics.globalOffsetMs, 250);
      expect(lyrics.targetLanguage, TranslationTargetLanguage.en);
    },
  );

  test('異常系（サイズ超過・破損・別アプリ・未対応版・型違い・範囲外・重複プロバイダ）は全体拒否される', () {
    expect(
      () => SettingsBackupService.parseAndValidate(''),
      throwsA(isA<SettingsBackupException>()),
    );
    expect(
      () => SettingsBackupService.parseAndValidate('a' * 70000),
      throwsA(isA<SettingsBackupException>()),
    );
    expect(
      () => SettingsBackupService.parseAndValidate('{broken'),
      throwsA(isA<SettingsBackupException>()),
    );
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({'app': 'other', 'version': 1, 'settings': {}}),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 2,
          'settings': {},
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    // int 期待に小数
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {
            AutoplayNotifier.prefKey: false,
            LyricsSettingsNotifier.globalOffsetMsKey: 12.5,
          },
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    // double 範囲外
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {LyricsSettingsNotifier.fontScaleKey: 2.5},
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    // 無効なアイコン ID
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {AppIconNotifier.prefKey: 'kotone_invalid_color'},
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    // 重複プロバイダ名
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {
            LyricsSettingsNotifier.providerOrderKey: ['unison', 'unison'],
          },
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    // 無効なテーマモード・アクセントカラー
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {AppThemeModeNotifier.prefKey: 'sepia'},
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {AppAccentColorNotifier.prefKey: 'rainbow'},
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    // 無効な言語コード（対応言語が増えても無効なままの値を使う）
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {AppLocaleNotifier.prefKey: 'unknown_lang'},
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    expect(
      () => SettingsBackupService.parseAndValidate(
        jsonEncode({
          'app': SettingsBackupService.appId,
          'version': 1,
          'settings': {VideoQualityNotifier.prefKey: '4k'},
        }),
      ),
      throwsA(isA<SettingsBackupException>()),
    );
  });

  test('途中書き込み失敗時は全キーがロールバックされ旧値が維持される', () async {
    SharedPreferences.setMockInitialValues({
      AutoplayNotifier.prefKey: true,
      HideExplicitNotifier.prefKey: false,
    });
    final prefs = await SharedPreferences.getInstance();
    final parsed = SettingsBackupService.parseAndValidate(
      jsonEncode({
        'app': SettingsBackupService.appId,
        'version': 1,
        'settings': {
          AutoplayNotifier.prefKey: false,
          HideExplicitNotifier.prefKey: true,
        },
      }),
    );

    await expectLater(
      SettingsBackupService.applyBackup(
        parsed,
        prefs: prefs,
        writeOverrideForTest: (key, value) async {
          if (key == HideExplicitNotifier.prefKey) {
            throw StateError('disk full');
          }
        },
      ),
      throwsA(isA<SettingsBackupException>()),
    );
    expect(prefs.getBool(AutoplayNotifier.prefKey), isTrue);
    expect(prefs.getBool(HideExplicitNotifier.prefKey), isFalse);
  });

  test('アイコン切替失敗時はアイコンキーのみ旧値へ戻し、他設定は反映して警告を返す', () async {
    SharedPreferences.setMockInitialValues({
      AppIconNotifier.prefKey: 'kotone_a_rose',
      HideExplicitNotifier.prefKey: false,
    });
    final prefs = await SharedPreferences.getInstance();
    final failingIconService = _ControllableAppIconService(failOnSet: true)
      ..currentName = 'kotone_a_rose';
    final container = ProviderContainer(
      overrides: [appIconServiceProvider.overrideWithValue(failingIconService)],
    );
    addTearDown(container.dispose);

    final parsed = SettingsBackupService.parseAndValidate(
      jsonEncode({
        'app': SettingsBackupService.appId,
        'version': 1,
        'settings': {
          AppIconNotifier.prefKey: 'kotone_ytm_ocean',
          HideExplicitNotifier.prefKey: true,
        },
      }),
    );

    final result = await SettingsBackupService.applyBackup(
      parsed,
      prefs: prefs,
      container: container,
    );
    expect(result.warningMessage, isNotNull);
    expect(prefs.getBool(HideExplicitNotifier.prefKey), isTrue);
    expect(container.read(hideExplicitProvider), isTrue);
    // アイコンだけ旧値へ戻っていること
    expect(prefs.getString(AppIconNotifier.prefKey), 'kotone_a_rose');
    expect(container.read(appIconProvider).currentVariant.id, 'kotone_a_rose');
  });
}
