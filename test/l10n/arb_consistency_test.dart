import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

/// 全ロケール向けの機械チェック（段階K2a基盤）。
///
/// 対象ロケールは `lib/l10n/app_*.arb` の実在ファイルから自動で決まる。
/// 言語追加時は ARB を置くだけでこのテストの対象が増える。
/// テンプレートは日本語（app_ja.arb）で、未翻訳キーは日本語（zh_Hant の
/// 場合は簡体）で埋まってしまうため、キー集合の完全一致を必須とする。

/// 英語と同一値でもよい（ロケール、キー）の許可リスト。理由必須。
///
/// キー単位で全ロケールを一括許可しない。ある言語で正当に英語と同綴りでも、
/// 他言語の未翻訳まで通してしまうため。プレースホルダのみの値も
/// ロケールごとに登録する。一時例外（未翻訳のまま英語を入れたもの）は
/// 理由に「一時例外」と解消期限を書き、報告書へ一覧化すること。
const Map<String, String> _englishIdenticalAllowlist = {
  'de:podcastFallbackTitle': 'Podcast is the usual word in this language',
  'fr:podcastFallbackTitle': 'Podcast is the usual word in this language',
  'id:podcastFallbackTitle': 'Podcast is the usual word in this language',
  'it:podcastFallbackTitle': 'Podcast is the usual word in this language',
  'pt:podcastFallbackTitle': 'Podcast is the usual word in this language',
  'tr:podcastFallbackTitle': 'Podcast is the usual word in this language',
  'vi:podcastFallbackTitle': 'Podcast is the usual word in this language',
  'fr:stationTitle': 'フランス語でもステーションは Stations（英語と同綴り）',
  'fr:stationDescriptionTitle': 'フランス語でも概要は Description（英語と同綴り）',
  'fr:tvStationsSubtitle': 'フランス語でも {count} stations は英語と同綴り',
  'ja:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'ja:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'ko:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'ko:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'ko:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'ko:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'ko:librarySortAZ': '並び替えの範囲表記 A–Z は韓国語でも同じ表記',
  'ko:librarySortZA': '並び替えの範囲表記 Z–A は韓国語でも同じ表記',
  'zh:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'zh:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'zh:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'zh:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'zh:librarySortAZ': '並び替えの範囲表記 A–Z は中国語でも同じ表記',
  'zh:librarySortZA': '並び替えの範囲表記 Z–A は中国語でも同じ表記',
  'zh_Hant:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'zh_Hant:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'zh_Hant:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'zh_Hant:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'zh_Hant:librarySortAZ': '並び替えの範囲表記 A–Z は中国語でも同じ表記',
  'zh_Hant:librarySortZA': '並び替えの範囲表記 Z–A は中国語でも同じ表記',
  'ar:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'ar:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'ar:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'ar:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'ar:librarySortAZ': '並び替えの範囲表記 A–Z はアラビア語でも同じ表記',
  'ar:librarySortZA': '並び替えの範囲表記 Z–A はアラビア語でも同じ表記',
  'es:settingsCatGeneral': 'General はスペイン語でも同じ綴りの定訳',
  'es:settingsAppIconStyleMusicIos': 'スタイル名 Candy はスペイン語でも同じ表記',
  'es:settingsAccentSakura': '色名 Sakura はスペイン語でも同じ表記',
  'es:settingsAccentMagenta': '色名 Magenta はスペイン語でも同じ表記',
  'es:settingsAudioQualityNormal': 'Normal はスペイン語でも同じ綴りの定訳',
  'es:searchFilterVideos': 'Videos は地域中立のスペイン語でも同じ綴り（vídeos は使わない）',
  'es:playerModeVideo':
      'Video matches the standard spelling in regional-neutral Spanish',
  'es:librarySortAZ': '並び替えの範囲表記 A–Z はスペイン語でも同じ表記',
  'es:librarySortZA': '並び替えの範囲表記 Z–A はスペイン語でも同じ表記',
  'es:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'es:artistRadio': 'Radio はスペイン語でも同じ綴りの定訳',
  'es:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'es:lyricsSyncInstrumental': 'Instrumental はスペイン語でも同じ綴りの定訳',
  'es:searchCategoryAnime': 'ジャンル名 Anime はスペイン語でも同じ表記',
  'es:searchCategoryJRock': 'ジャンル名 J-Rock はスペイン語でも同じ表記',
  'es:searchCategoryVocaloid': 'ジャンル名 Vocaloid はスペイン語でも同じ表記',
  'es:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'es:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'pt:commonMenu': 'Menu はポルトガル語でも同じ綴りの定訳',
  'pt:accountDownloads': 'Downloads はブラジル寄りのポルトガル語でも同じ綴りの定訳',
  'pt:settingsCatFeedback': 'Feedback はブラジル寄りのポルトガル語でも同じ綴りの定訳',
  'pt:settingsAppIconStyleMusicIos': 'スタイル名 Candy はポルトガル語でも同じ表記',
  'pt:settingsAccentSakura': '色名 Sakura はポルトガル語でも同じ表記',
  'pt:settingsAccentMagenta': '色名 Magenta はポルトガル語でも同じ表記',
  'pt:settingsAudioQualityNormal': 'Normal はポルトガル語でも同じ綴りの定訳',
  'pt:librarySortAZ': '並び替えの範囲表記 A–Z はポルトガル語でも同じ表記',
  'pt:librarySortZA': '並び替えの範囲表記 Z–A はポルトガル語でも同じ表記',
  'pt:libraryFilterDownloads': 'Downloads はブラジル寄りのポルトガル語でも同じ綴りの定訳',
  'pt:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'pt:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'pt:playerVolume': 'Volume はポルトガル語でも同じ綴りの定訳',
  'pt:lyricsSyncInstrumental': 'Instrumental はポルトガル語でも同じ綴りの定訳',
  'pt:searchCategoryAnime': 'ジャンル名 Anime はポルトガル語でも同じ表記',
  'pt:searchCategoryJRock': 'ジャンル名 J-Rock はポルトガル語でも同じ表記',
  'pt:searchCategoryVocaloid': 'ジャンル名 Vocaloid はポルトガル語でも同じ表記',
  'pt:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'pt:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'fr:commonMenu': 'Menu はフランス語でも同じ綴りの定訳',
  'fr:commonPause': 'Pause はフランス語でも同じ綴りの定訳',
  'fr:settingsAccentRose': 'Rose はフランス語でも同じ綴りの色名',
  'fr:settingsAccentSakura': '色名 Sakura はフランス語でも同じ表記',
  'fr:settingsAccentIndigo': 'Indigo はフランス語でも同じ綴りの色名',
  'fr:settingsAccentViolet': 'Violet はフランス語でも同じ綴りの色名',
  'fr:settingsAccentMagenta': 'Magenta はフランス語でも同じ綴りの色名',
  'fr:settingsAccentMono': 'Monochrome はフランス語でも同じ綴りの定訳',
  'fr:settingsAppIconStyleMusicIos': 'スタイル名 Candy はフランス語でも同じ表記',
  'fr:settingsUpdateStandard': 'Standard はフランス語でも同じ綴りの定訳',
  'fr:searchFilterAlbums': 'Albums はフランス語でも同じ綴りの定訳',
  'fr:librarySortAZ': '並び替えの範囲表記 A–Z はフランス語でも同じ表記',
  'fr:librarySortZA': '並び替えの範囲表記 Z–A はフランス語でも同じ表記',
  'fr:libraryFilterAlbums': 'Albums はフランス語でも同じ綴りの定訳',
  'fr:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'fr:collectionSuggestions': 'Suggestions はフランス語でも同じ綴りの定訳',
  'fr:artistRadio': 'Radio はフランス語でも同じ綴りの定訳',
  'fr:collectionFallbackTitle': 'Collection はフランス語でも同じ綴りの定訳',
  'fr:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'fr:playerVolume': 'Volume はフランス語でも同じ綴りの定訳',
  'fr:lyricsSyncInstrumental': 'Instrumental はフランス語でも同じ綴りの定訳',
  'fr:searchCategoryAnime': 'ジャンル名 Anime はフランス語でも同じ表記',
  'fr:searchCategoryJRock': 'ジャンル名 J-Rock はフランス語でも同じ表記',
  'fr:searchCategoryVocaloid': 'ジャンル名 Vocaloid はフランス語でも同じ表記',
  'fr:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'fr:updateReleaseNotesVersion': 'Version はフランス語でも同じ綴りの定訳',
  'fr:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'de:commonDetails': 'Details はドイツ語でも同じ綴りの定訳',
  'de:commonPause': 'Pause はドイツ語でも同じ綴りの定訳',
  'de:accountDownloads': 'Downloads はドイツ語でも同じ綴りの定訳',
  'de:settingsCatFeedback': 'Feedback はドイツ語でも同じ綴りの定訳',
  'de:settingsAppIconStyleMusicIos': 'スタイル名 Candy はドイツ語でも同じ表記',
  'de:settingsAccentSakura': '色名 Sakura はドイツ語でも同じ表記',
  'de:settingsAccentIndigo': 'Indigo はドイツ語でも同じ綴りの色名',
  'de:settingsAccentMagenta': 'Magenta はドイツ語でも同じ綴りの色名',
  'de:settingsAudioQualityNormal': 'Normal はドイツ語でも同じ綴りの定訳',
  'de:settingsThemeSystem': 'System はドイツ語でも同じ綴りの定訳',
  'de:settingsLanguageSystem': 'System はドイツ語でも同じ綴りの定訳',
  'de:settingsUpdateStandard': 'Standard はドイツ語でも同じ綴りの定訳',
  'de:settingsVideoQualityStandard':
      'Standard (720p) uses the same German spelling as English',
  'de:searchFilterSongs': 'Songs はドイツ語でも同じ綴りの定訳',
  'de:searchFilterVideos': 'Videos はドイツ語でも同じ綴りの定訳',
  'de:playerModeSong': 'Song is the standard German loanword',
  'de:playerModeVideo': 'Video is the standard German spelling',
  'de:librarySortAZ': '並び替えの範囲表記 A–Z はドイツ語でも同じ表記',
  'de:librarySortZA': '並び替えの範囲表記 Z–A はドイツ語でも同じ表記',
  'de:libraryFilterDownloads': 'Downloads はドイツ語でも同じ綴りの定訳',
  'de:libraryFilterSongs': 'Songs はドイツ語でも同じ綴りの定訳',
  'de:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'de:artistRadio': 'Radio はドイツ語でも同じ綴りの定訳',
  'de:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'de:lyricsSyncInstrumental': 'Instrumental はドイツ語でも同じ綴りの定訳',
  'de:unisonReportDetailsHint': 'Details (optional) はドイツ語でも同じ綴りの定訳',
  'de:searchCategoryAnime': 'ジャンル名 Anime はドイツ語でも同じ表記',
  'de:searchCategoryJRock': 'ジャンル名 J-Rock はドイツ語でも同じ表記',
  'de:searchCategoryVocaloid': 'ジャンル名 Vocaloid はドイツ語でも同じ表記',
  'de:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'de:updateReleaseNotesVersion': 'Version はドイツ語でも同じ綴りの定訳',
  'de:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'de:versionLineText':
      'Kotone Version {version} (beta) はドイツ語でも同じ表記（beta は小文字で統一）',
  'it:commonMenu': 'Menu はイタリア語でも同じ綴りの定訳',
  'it:navHome': 'Home はイタリア語でも同じ綴りの定訳',
  'it:accountTitle': 'Account はイタリア語でも同じ綴りの定訳',
  'it:settingsCatFeedback': 'Feedback はイタリア語でも同じ綴りの定訳',
  'it:settingsAppIconStyleMusicIos': 'スタイル名 Candy はイタリア語でも同じ表記',
  'it:settingsAccentSakura': '色名 Sakura はイタリア語でも同じ表記',
  'it:settingsAccentLime': 'Lime はイタリア語でも同じ綴りの色名',
  'it:settingsAccentMagenta': 'Magenta はイタリア語でも同じ綴りの色名',
  'it:settingsUpdateStandard': 'Standard はイタリア語でも同じ綴りの定訳',
  'it:versionBuildLineText': 'Build はイタリア語でも同じ綴りの定訳',
  'it:homeMoodRelax': 'Relax はイタリア語でも同じ綴りのムード名',
  'it:librarySortAZ': '並び替えの範囲表記 A–Z はイタリア語でも同じ表記',
  'it:librarySortZA': '並び替えの範囲表記 Z–A はイタリア語でも同じ表記',
  'it:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'it:artistRadio': 'Radio はイタリア語でも同じ綴りの定訳',
  'it:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'it:playerVolume': 'Volume はイタリア語でも同じ綴りの定訳',
  'it:playerModeVideo': 'Video is the standard Italian spelling',
  'it:searchCategoryAnime': 'ジャンル名 Anime はイタリア語でも同じ表記',
  'it:searchCategoryJRock': 'ジャンル名 J-Rock はイタリア語でも同じ表記',
  'it:searchCategoryChillRelax': 'Chill / relax はイタリア語でも同じ綴りのジャンル名',
  'it:searchCategoryVocaloid': 'ジャンル名 Vocaloid はイタリア語でも同じ表記',
  'it:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'it:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'ru:librarySortAZ': '並び替えの範囲表記 A–Z はロシア語でも同じ表記',
  'ru:librarySortZA': '並び替えの範囲表記 Z–A はロシア語でも同じ表記',
  'ru:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'ru:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'ru:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はロシア語でも同じ表記',
  'ru:searchCategoryJRock': 'ジャンル名 J-Rock はロシア語でも同じ表記',
  'ru:searchCategoryVocaloid': 'ジャンル名 Vocaloid はロシア語でも同じ表記',
  'ru:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'ru:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'uk:librarySortAZ': '並び替えの範囲表記 A–Z はウクライナ語でも同じ表記',
  'uk:librarySortZA': '並び替えの範囲表記 Z–A はウクライナ語でも同じ表記',
  'uk:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'uk:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'uk:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はウクライナ語でも同じ表記',
  'uk:searchCategoryJRock': 'ジャンル名 J-Rock はウクライナ語でも同じ表記',
  'uk:searchCategoryVocaloid': 'ジャンル名 Vocaloid はウクライナ語でも同じ表記',
  'uk:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'uk:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'hi:librarySortAZ': '並び替えの範囲表記 A–Z はヒンディー語でも同じ表記',
  'hi:librarySortZA': '並び替えの範囲表記 Z–A はヒンディー語でも同じ表記',
  'hi:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'hi:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'hi:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はヒンディー語でも同じ表記',
  'hi:searchCategoryJRock': 'ジャンル名 J-Rock はヒンディー語でも同じ表記',
  'hi:searchCategoryVocaloid': 'ジャンル名 Vocaloid はヒンディー語でも同じ表記',
  'hi:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'hi:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'id:commonMenu': 'Menu はインドネシア語でも同じ綴りの定訳',
  'id:settingsAudioQualityNormal': 'Normal はインドネシア語でも同じ綴りの定訳',
  'id:versionBuildLineText': 'Build はインドネシア語でも同じ綴りの定訳',
  'id:librarySortAZ': '並び替えの範囲表記 A–Z はインドネシア語でも同じ表記',
  'id:librarySortZA': '並び替えの範囲表記 Z–A はインドネシア語でも同じ表記',
  'id:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'id:menuEdit': 'Edit はインドネシア語でも同じ綴りの定訳',
  'id:artistRadio': 'Radio はインドネシア語でも同じ綴りの定訳',
  'id:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'id:playerVolume': 'Volume はインドネシア語でも同じ綴りの定訳',
  'id:playerModeVideo': 'Video is the standard Indonesian spelling',
  'id:lyricsSyncInstrumental': 'Instrumental はインドネシア語でも同じ綴りの定訳',
  'id:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はインドネシア語でも同じ表記',
  'id:settingsAppIconStyleMusicIos': 'スタイル名 Candy はインドネシア語でも同じ表記',
  'id:settingsAccentSakura': '色名 Sakura はインドネシア語でも同じ表記',
  'id:settingsAccentMint': 'Mint はインドネシア語でも同じ綴りの色名',
  'id:settingsAccentIndigo': 'Indigo はインドネシア語でも同じ綴りの色名',
  'id:settingsAccentMagenta': 'Magenta はインドネシア語でも同じ綴りの色名',
  'id:searchCategoryAnime': 'ジャンル名 Anime はインドネシア語でも同じ表記',
  'id:searchCategoryJRock': 'ジャンル名 J-Rock はインドネシア語でも同じ表記',
  'id:searchCategoryVocaloid': 'ジャンル名 Vocaloid はインドネシア語でも同じ表記',
  'id:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'id:playlistEditTitle': 'Edit playlist はインドネシア語でも同じ綴りの定訳',
  'id:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'id:settingsAccentViolet': 'Violet はインドネシア語でも同じ綴りの色名',
  'th:librarySortAZ': '並び替えの範囲表記 A–Z はタイ語でも同じ表記',
  'th:librarySortZA': '並び替えの範囲表記 Z–A はタイ語でも同じ表記',
  'th:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'th:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'th:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はタイ語でも同じ表記',
  'th:searchCategoryJRock': 'ジャンル名 J-Rock はタイ語でも同じ表記',
  'th:searchCategoryVocaloid': 'ジャンル名 Vocaloid はタイ語でも同じ表記',
  'th:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'th:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'vi:commonMenu': 'Menu はベトナム語でも同じ綴りの定訳',
  'vi:playerModeVideo': 'Video is the standard Vietnamese spelling',
  'vi:librarySortAZ': '並び替えの範囲表記 A–Z はベトナム語でも同じ表記',
  'vi:librarySortZA': '並び替えの範囲表記 Z–A はベトナム語でも同じ表記',
  'vi:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'vi:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'vi:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はベトナム語でも同じ表記',
  'vi:settingsAppIconStyleMusicIos': 'スタイル名 Candy はベトナム語でも同じ表記',
  'vi:searchCategoryAnime': 'ジャンル名 Anime はベトナム語でも同じ表記',
  'vi:searchCategoryJRock': 'ジャンル名 J-Rock はベトナム語でも同じ表記',
  'vi:searchCategoryVocaloid': 'ジャンル名 Vocaloid はベトナム語でも同じ表記',
  'vi:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'vi:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
  'tr:settingsAudioQualityNormal': 'Normal はトルコ語でも同じ綴りの定訳',
  'tr:playerModeVideo': 'Video is the standard Turkish spelling',
  'tr:librarySortAZ': '並び替えの範囲表記 A–Z はトルコ語でも同じ表記',
  'tr:librarySortZA': '並び替えの範囲表記 Z–A はトルコ語でも同じ表記',
  'tr:smartOfflineMixTitle': '固有名詞 Offline Mix は全ロケールで原文のまま',
  'tr:errorServerMessage': 'プレースホルダ {detail} のみで訳す文字列がない',
  'tr:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はトルコ語でも同じ表記',
  'tr:settingsAppIconStyleMusicIos': 'スタイル名 Candy はトルコ語でも同じ表記',
  'tr:settingsAccentSakura': '色名 Sakura はトルコ語でも同じ表記',
  'tr:searchCategoryAnime': 'ジャンル名 Anime はトルコ語でも同じ表記',
  'tr:searchCategoryJRock': 'ジャンル名 J-Rock はトルコ語でも同じ表記',
  'tr:searchCategoryVocaloid': 'ジャンル名 Vocaloid はトルコ語でも同じ表記',
  'tr:collectionMetaLine': 'プレースホルダ2件と区切り記号のみで訳す文字列がない',
  'tr:settingsSmartLastRefreshedOn': 'プレースホルダ {date} のみで訳す文字列がない',
};

/// 非ラテン文字ロケールで、その文字体系の文字を含まなくてもよい
/// （ロケール、キー）の許可リスト。理由必須。固有名詞・数字・
/// プレースホルダのみの値は自動で除くため、ここには単位表記など
/// ラテン文字だけが正当な値を登録する。
const Map<String, String> _scriptAllowlist = {
  'ko:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'ko:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'zh:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'zh:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'zh_Hant:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'zh_Hant:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'ar:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'ar:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'ru:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'ru:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'ru:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はラテン文字のみが正当',
  'ru:searchCategoryJRock': 'ジャンル名 J-Rock はラテン文字のみが正当',
  'ru:searchCategoryVocaloid': 'ジャンル名 Vocaloid はラテン文字のみが正当',
  'uk:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'uk:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'uk:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はラテン文字のみが正当',
  'uk:searchCategoryJRock': 'ジャンル名 J-Rock はラテン文字のみが正当',
  'uk:searchCategoryVocaloid': 'ジャンル名 Vocaloid はラテン文字のみが正当',
  'hi:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'hi:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'hi:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はラテン文字のみが正当',
  'hi:searchCategoryJRock': 'ジャンル名 J-Rock はラテン文字のみが正当',
  'hi:searchCategoryVocaloid': 'ジャンル名 Vocaloid はラテン文字のみが正当',
  'th:librarySortAZ': '並び替えの範囲表記 A–Z はラテン文字のみが正当',
  'th:librarySortZA': '並び替えの範囲表記 Z–A はラテン文字のみが正当',
  'th:settingsAppIconStyleAmbientK': 'スタイル名 Ambient K はラテン文字のみが正当',
  'th:searchCategoryJRock': 'ジャンル名 J-Rock はラテン文字のみが正当',
  'th:searchCategoryVocaloid': 'ジャンル名 Vocaloid はラテン文字のみが正当',
};

/// 訳さない固有名詞・技術用語（lib/l10n/glossary.md と同期させる）。
/// 文字体系チェックではこれらを取り除いてから判定する。
const List<String> _properNouns = [
  'YouTube Music',
  'Better Lyrics',
  'BetterLyrics',
  'Offline Mix',
  'Kotone',
  'Unison',
  'YouTube',
  'Google',
  'Premium',
  'Recap',
  'Cookie',
  'JSON',
  'ECDSA',
  'P-256',
  'yt-dlp/ejs',
  'EJS',
  'meriyah',
  'astring',
  'Unlicense',
  'ISC',
  'MIT',
  'iOS',
  'Android',
  'Windows',
  'PC',
  'Web',
];

/// 言語ごとの複数形カテゴリ必須集合。`=0` / `=1` / `=2` の明示指定は
/// zero / one / two の充足として数える。新しい言語を足すときは
/// ここへ規則を追加すること（無い言語はテストが失敗する）。
const Map<String, Set<String>> _requiredPluralCategories = {
  'ar': {'zero', 'one', 'two', 'few', 'many', 'other'},
  'ru': {'one', 'few', 'many', 'other'},
  'uk': {'one', 'few', 'many', 'other'},
  'es': {'one', 'many', 'other'},
  'fr': {'one', 'many', 'other'},
  'it': {'one', 'many', 'other'},
  'pt': {'one', 'many', 'other'},
  'en': {'one', 'other'},
  'de': {'one', 'other'},
  'hi': {'one', 'other'},
  'tr': {'one', 'other'},
  'ja': {'other'},
  'ko': {'other'},
  'zh': {'other'},
  'id': {'other'},
  'th': {'other'},
  'vi': {'other'},
};

/// 非ラテン文字ロケールで値に含まれていなければならない文字体系。
const Map<String, String> _scriptPatterns = {
  'ko': r'[\u1100-\u11FF\u3130-\u318F\uAC00-\uD7A3]',
  'zh': r'[\u3400-\u4DBF\u4E00-\u9FFF]',
  'ru': r'[\u0400-\u04FF]',
  'uk': r'[\u0400-\u04FF]',
  'ar': r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF]',
  'hi': r'[\u0900-\u097F]',
  'th': r'[\u0E00-\u0E7F]',
};

Map<String, Map<String, dynamic>> _loadArbs() {
  final arbs = <String, Map<String, dynamic>>{};
  for (final entity in Directory('lib/l10n').listSync()) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.last;
    final match = RegExp(r'^app_([A-Za-z_]+)\.arb$').firstMatch(name);
    if (match == null) continue;
    arbs[match.group(1)!] =
        jsonDecode(entity.readAsStringSync()) as Map<String, dynamic>;
  }
  return arbs;
}

Set<String> _messageKeys(Map<String, dynamic> arb) =>
    arb.keys.where((k) => !k.startsWith('@')).toSet();

Locale _localeFromTag(String tag) {
  final parts = tag.split('_');
  String? script;
  String? country;
  for (final part in parts.skip(1)) {
    if (part.length == 4) {
      script = part;
    } else {
      country = part;
    }
  }
  return Locale.fromSubtags(
    languageCode: parts.first,
    scriptCode: script,
    countryCode: country,
  );
}

String _tagFromLocale(Locale locale) {
  final buffer = StringBuffer(locale.languageCode);
  if (locale.scriptCode != null) buffer.write('_${locale.scriptCode}');
  if (locale.countryCode != null) buffer.write('_${locale.countryCode}');
  return buffer.toString();
}

/// ICU メッセージの解析結果。
typedef _IcuMessage = ({
  Set<String> names,
  Map<String, Set<String>> plurals,
  Map<String, Set<String>> selects,
  String plainText,
});

/// ICU メッセージを解析する。構文が壊れていれば [FormatException]。
///
/// プレースホルダ `{name}`、複数形 `{name, plural, one{...} other{...}}`、
/// 選択 `{name, select, a{...} other{...}}`、アポストロフィによる
/// リテラル引用（`''` と `'{...}'`）に対応する。plainText は
/// プレースホルダ名を除いた表示文字列（分岐内の文も含む）。
_IcuMessage _parseIcu(String message, String context) {
  final names = <String>{};
  final plurals = <String, Set<String>>{};
  final selects = <String, Set<String>>{};
  final plain = StringBuffer();
  var i = 0;

  FormatException error(String detail) =>
      FormatException('$context: $detail (位置 $i)', message);

  void skipSpaces() {
    while (i < message.length && message[i] == ' ') {
      i++;
    }
  }

  String readWord() {
    final start = i;
    while (i < message.length && RegExp(r'[A-Za-z0-9_]').hasMatch(message[i])) {
      i++;
    }
    return message.substring(start, i);
  }

  late void Function() parsePlaceholder;

  // 通常テキストを読む。stopAtBrace のときは対応する '}' の手前で止まる。
  void parseText({required bool stopAtBrace}) {
    while (i < message.length) {
      final ch = message[i];
      if (ch == "'") {
        if (i + 1 < message.length && message[i + 1] == "'") {
          plain.write("'");
          i += 2;
          continue;
        }
        // '{' '}' '#' '|' の前のアポストロフィはリテラル引用の開始。
        if (i + 1 < message.length && '{}#|'.contains(message[i + 1])) {
          final end = message.indexOf("'", i + 1);
          if (end < 0) throw error('アポストロフィ引用が閉じていない');
          plain.write(message.substring(i + 1, end));
          i = end + 1;
          continue;
        }
        plain.write(ch);
        i++;
        continue;
      }
      if (ch == '}') {
        if (stopAtBrace) return;
        throw error('対応する { のない } がある');
      }
      if (ch == '{') {
        parsePlaceholder();
        continue;
      }
      plain.write(ch);
      i++;
    }
    if (stopAtBrace) throw error('} が不足している');
  }

  parsePlaceholder = () {
    // message[i] == '{'
    i++;
    skipSpaces();
    final name = readWord();
    if (name.isEmpty || !RegExp(r'^[A-Za-z]').hasMatch(name)) {
      throw error('プレースホルダ名が不正');
    }
    names.add(name);
    skipSpaces();
    if (i >= message.length) throw error('プレースホルダが閉じていない');
    if (message[i] == '}') {
      i++;
      return;
    }
    if (message[i] != ',') throw error('プレースホルダの区切りが不正');
    i++;
    skipSpaces();
    final type = readWord();
    skipSpaces();
    if (type == 'plural' || type == 'select' || type == 'selectordinal') {
      if (i >= message.length || message[i] != ',') {
        throw error('$type の分岐が無い');
      }
      i++;
      final branches = <String>{};
      while (true) {
        skipSpaces();
        if (i >= message.length) throw error('$type が閉じていない');
        if (message[i] == '}') {
          i++;
          break;
        }
        // 分岐名: =0 などの明示指定、またはカテゴリ名。
        String branch;
        if (message[i] == '=') {
          i++;
          final number = readWord();
          if (number.isEmpty) throw error('明示指定の数値が無い');
          branch = '=$number';
        } else {
          branch = readWord();
          if (branch.isEmpty) throw error('分岐名が不正');
        }
        branches.add(branch);
        skipSpaces();
        if (i >= message.length || message[i] != '{') {
          throw error('分岐 $branch の本文が無い');
        }
        i++;
        parseText(stopAtBrace: true);
        i++; // 対応する '}'
      }
      if (type == 'select') {
        selects[name] = branches;
      } else {
        plurals[name] = branches;
      }
      return;
    }
    // number / date / time などの書式付きプレースホルダは
    // 対応する '}' まで読み飛ばす。
    var depth = 1;
    while (i < message.length && depth > 0) {
      if (message[i] == '{') depth++;
      if (message[i] == '}') depth--;
      i++;
    }
    if (depth != 0) throw error('プレースホルダが閉じていない');
  };

  parseText(stopAtBrace: false);
  return (
    names: names,
    plurals: plurals,
    selects: selects,
    plainText: plain.toString(),
  );
}

/// `=0` / `=1` / `=2` を zero / one / two へ読み替えたカテゴリ集合。
Set<String> _normalizedCategories(Set<String> branches) {
  const explicit = {'=0': 'zero', '=1': 'one', '=2': 'two'};
  return branches.map((b) => explicit[b] ?? b).toSet();
}

void main() {
  final arbs = _loadArbs();
  final template = arbs['ja']!;
  final templateKeys = _messageKeys(template);
  final parsed = <String, Map<String, _IcuMessage>>{};

  _IcuMessage parse(String tag, String key) {
    return parsed
        .putIfAbsent(tag, () => {})
        .putIfAbsent(
          key,
          () => _parseIcu(arbs[tag]![key] as String, '$tag.$key'),
        );
  }

  group('ARB 全ロケール機械チェック', () {
    test('ARB・生成物の supportedLocales・enum のロケール集合が一致する', () {
      final arbTags = arbs.keys.toSet();
      final supportedTags = AppLocalizations.supportedLocales
          .map(_tagFromLocale)
          .toSet();
      final enumTags = AppLocaleOption.values
          .where((o) => o.locale != null)
          .map((o) => _tagFromLocale(o.locale!))
          .toSet();
      expect(
        supportedTags,
        equals(arbTags),
        reason: '生成物を再生成していないか、ARB だけ追加されている',
      );
      expect(enumTags, equals(arbTags), reason: 'enum は実装済み言語だけに限る（中間状態条件）');
      for (final entry in arbs.entries) {
        expect(
          entry.value['@@locale'],
          entry.key,
          reason: 'app_${entry.key}.arb の @@locale がファイル名と一致しない',
        );
        // enum の保存キー・自言語表記がロケールと対応していること。
        final option = AppLocaleOption.values.singleWhere(
          (o) => o.locale == _localeFromTag(entry.key),
        );
        expect(option.storageKey, entry.key);
        expect(option.nativeLabel, isNotNull);
        expect(option.nativeLabel!.trim(), isNotEmpty);
      }
    });

    test('全ロケールでキー集合がテンプレートと完全一致し空文字がない', () {
      for (final entry in arbs.entries) {
        expect(
          _messageKeys(entry.value),
          equals(templateKeys),
          reason:
              '${entry.key} のキー集合がテンプレートと一致しない'
              '（欠けたキーは日本語、zh_Hant では簡体で埋まる）',
        );
        for (final key in templateKeys) {
          final value = entry.value[key];
          expect(value, isA<String>(), reason: '${entry.key}.$key が文字列でない');
          expect(
            (value as String).trim(),
            isNotEmpty,
            reason: '${entry.key}.$key が空文字',
          );
        }
      }
    });

    test('ICU構文・プレースホルダ名と型・複数形カテゴリが全ロケールで整合する', () {
      const allowedTypes = {'String', 'int', 'double', 'num', 'DateTime'};
      const validCategories = {'zero', 'one', 'two', 'few', 'many', 'other'};

      // テンプレートのプレースホルダ型（正本）。
      final templateTypes = <String, Map<String, String>>{};
      for (final key in templateKeys) {
        final message = parse('ja', key);
        final meta = template['@$key'] as Map<String, dynamic>?;
        final placeholders =
            (meta?['placeholders'] as Map<String, dynamic>?) ?? const {};
        expect(
          placeholders.keys.toSet(),
          equals(message.names),
          reason: 'ja.$key のメタデータのプレースホルダが本文と一致しない',
        );
        templateTypes[key] = {
          for (final e in placeholders.entries)
            e.key:
                (e.value as Map<String, dynamic>)['type'] as String? ??
                'String',
        };
        for (final e in templateTypes[key]!.entries) {
          expect(
            e.value,
            isIn(allowedTypes),
            reason: 'ja.$key.${e.key} の型が不正: ${e.value}',
          );
        }
        for (final name in message.plurals.keys) {
          expect(
            templateTypes[key]![name],
            isIn(['int', 'num']),
            reason: 'ja.$key.$name は複数形なので数値型でなければならない',
          );
        }
      }

      for (final tag in arbs.keys) {
        final language = tag.split('_').first;
        final required = _requiredPluralCategories[language];
        expect(required, isNotNull, reason: '$tag の複数形カテゴリ規則が未定義。規則表へ追加すること');
        for (final key in templateKeys) {
          final message = parse(tag, key);
          final templateMessage = parse('ja', key);
          expect(
            message.names,
            equals(templateMessage.names),
            reason: '$tag.$key のプレースホルダ名がテンプレートと一致しない',
          );

          // そのロケール側にメタデータがあれば型も照合する。
          final meta = arbs[tag]!['@$key'] as Map<String, dynamic>?;
          final placeholders =
              (meta?['placeholders'] as Map<String, dynamic>?) ?? const {};
          for (final e in placeholders.entries) {
            final type = (e.value as Map<String, dynamic>)['type'] as String?;
            if (type != null) {
              expect(
                type,
                templateTypes[key]![e.key],
                reason: '$tag.$key.${e.key} の型がテンプレートと一致しない',
              );
            }
          }

          // 複数形: テンプレートで複数形のものは全ロケールで複数形にし、
          // 言語の必須カテゴリを満たす。other のみの訳で済ませない。
          for (final name in templateMessage.plurals.keys) {
            final branches = message.plurals[name];
            expect(branches, isNotNull, reason: '$tag.$key.$name が複数形になっていない');
            final categories = _normalizedCategories(branches!);
            expect(
              categories.difference(validCategories),
              isEmpty,
              reason: '$tag.$key.$name に不正なカテゴリがある: $branches',
            );
            expect(
              categories,
              containsAll(required!),
              reason:
                  '$tag.$key.$name の複数形カテゴリ不足'
                  '（必須 $required、実際 $categories）',
            );
          }
          // テンプレートに無い複数形を足した場合もカテゴリ充足を課す。
          for (final e in message.plurals.entries) {
            if (templateMessage.plurals.containsKey(e.key)) continue;
            expect(
              _normalizedCategories(e.value),
              containsAll(required!),
              reason: '$tag.$key.${e.key} の複数形カテゴリ不足',
            );
          }
          for (final e in message.selects.entries) {
            expect(
              e.value,
              contains('other'),
              reason: '$tag.$key.${e.key} の select に other が無い',
            );
          }
        }
      }
    });

    test('英語と同一の値は許可リスト（ロケールとキーの組）にあるものだけ', () {
      final english = arbs['en']!;
      final actual = <String>{};
      for (final tag in arbs.keys.where((t) => t != 'en')) {
        for (final key in templateKeys) {
          if (arbs[tag]![key] == english[key]) {
            actual.add('$tag:$key');
          }
        }
      }
      expect(
        actual.difference(_englishIdenticalAllowlist.keys.toSet()),
        isEmpty,
        reason: '英語と同一の未翻訳が疑われる値。訳すか、理由つきで許可リストへ登録すること',
      );
      expect(
        _englishIdenticalAllowlist.keys.toSet().difference(actual),
        isEmpty,
        reason: '許可リストに古い項目が残っている。削除すること',
      );
      for (final reason in _englishIdenticalAllowlist.values) {
        expect(reason.trim(), isNotEmpty);
      }
    });

    test('非ラテン文字ロケールの値にその文字体系の文字が含まれる', () {
      final actual = <String>{};
      for (final tag in arbs.keys) {
        final pattern = _scriptPatterns[tag.split('_').first];
        if (pattern == null) continue;
        final script = RegExp(pattern);
        for (final key in templateKeys) {
          var text = parse(tag, key).plainText;
          // 固有名詞・技術用語を取り除いてから判定する。
          final nouns = [..._properNouns]
            ..sort((a, b) => b.length.compareTo(a.length));
          for (final noun in nouns) {
            text = text.replaceAll(noun, '');
          }
          final hasLetters = RegExp(r'[A-Za-z]').hasMatch(text);
          if (hasLetters && !script.hasMatch(text)) {
            actual.add('$tag:$key');
          }
        }
      }
      expect(
        actual.difference(_scriptAllowlist.keys.toSet()),
        isEmpty,
        reason: '別言語の訳文の貼り間違いが疑われる値。直すか、理由つきで許可リストへ登録すること',
      );
      expect(
        _scriptAllowlist.keys.toSet().difference(actual),
        isEmpty,
        reason: '許可リストに古い項目が残っている。削除すること',
      );
      for (final reason in _scriptAllowlist.values) {
        expect(reason.trim(), isNotEmpty, reason: '許可リストの理由は必須');
      }
    });

    test('用語集の定訳スポットチェック表と一致する', () {
      final glossary = File('lib/l10n/glossary.md').readAsStringSync();
      final lines = glossary.split('\n');
      final marker = lines.indexWhere(
        (l) => l.contains('<!-- spot-check-table -->'),
      );
      expect(marker, greaterThanOrEqualTo(0), reason: '用語集にスポットチェック表が無い');

      final seen = <String>{};
      var rows = 0;
      for (final line in lines.skip(marker + 1)) {
        final trimmed = line.trim();
        if (trimmed.startsWith('#')) break;
        if (!trimmed.startsWith('|')) {
          if (rows > 0) break;
          continue;
        }
        final cells = trimmed
            .split('|')
            .map((c) => c.trim())
            .where((c) => c.isNotEmpty)
            .toList();
        if (cells.length != 3) continue;
        if (cells[0] == 'キー' || cells[0].startsWith('---')) continue;
        final (key, tag, required) = (cells[0], cells[1], cells[2]);
        rows++;
        expect(
          seen.add('$tag:$key'),
          isTrue,
          reason: 'スポットチェック表に重複がある: $tag:$key',
        );
        expect(
          arbs.containsKey(tag),
          isTrue,
          reason:
              'スポットチェック表のロケール $tag の ARB が無い'
              '（翻訳と同時に表へ追加すること）',
        );
        expect(templateKeys, contains(key), reason: 'スポットチェック表のキー $key が存在しない');
        expect(
          arbs[tag]![key] as String,
          contains(required),
          reason: '$tag.$key に定訳「$required」が含まれていない',
        );
      }
      expect(rows, greaterThan(0), reason: 'スポットチェック表が空');
    });
  });
}
