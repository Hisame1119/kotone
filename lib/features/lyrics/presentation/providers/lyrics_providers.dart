import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FontWeight;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../app/dio_provider.dart';
import '../../../../core/platform/web_runtime.dart';
import '../../../translation/data/lyrics_translation_service.dart';
import '../../../translation/domain/translation_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../data/cache/lyrics_cache_store.dart';
import '../../data/cache/lyrics_offset_store.dart';
import '../../data/providers/amll_lyrics_provider.dart';
import '../../data/providers/buaaa_lyrics_provider.dart';
import '../../data/providers/kugou_lyrics_provider.dart';
import '../../data/providers/liriqo_lyrics_provider.dart';
import '../../data/providers/lrchub_lyrics_provider.dart';
import '../../data/providers/lrclib_lyrics_provider.dart';
import '../../data/providers/lyrics_plus_ttml_provider.dart';
import '../../data/providers/lyrics_repository.dart';
import '../../data/providers/netease_lyrics_provider.dart';
import '../../data/providers/netease_search_client.dart';
import '../../data/providers/unison_lyrics_provider.dart';
import '../../data/providers/ytm_official_lyrics_provider.dart';
import '../../domain/lyrics_models.dart';
import 'hidden_lyrics_provider.dart';
import 'unison_community_provider.dart';

export '../../../../app/dio_provider.dart';

/// ユーザー設定可能な歌詞プロバイダの既定優先順（全実行環境の和集合）。
///
/// 実際に使う並びは [defaultLyricsProviderOrder]（実行環境で使えないものを除く）。
const List<LyricsProviderType> kDefaultLyricsProviderOrder = [
  LyricsProviderType.unison,
  LyricsProviderType.amll,
  LyricsProviderType.buaaa,
  LyricsProviderType.betterLyricsCompat,
  LyricsProviderType.lrchub,
  LyricsProviderType.lrclib,
  LyricsProviderType.netease,
  LyricsProviderType.kugou,
  LyricsProviderType.liriqo,
  LyricsProviderType.ytmOfficial,
];

/// Native-only lyrics providers (proxy/CORS support is not implemented for web).
const Set<LyricsProviderType> kNativeOnlyLyricsProviders = {
  LyricsProviderType.amll,
  LyricsProviderType.buaaa,
  LyricsProviderType.liriqo,
};

/// テストで Web として振る舞わせるための上書き。null なら実際の実行環境に従う。
@visibleForTesting
bool? debugLyricsProvidersWebOverride;

bool get _isWebRuntime => debugLyricsProvidersWebOverride ?? isWebRuntime;

/// この実行環境で使える歌詞プロバイダ。
Set<LyricsProviderType> supportedLyricsProviders() {
  return {
    for (final p in kDefaultLyricsProviderOrder)
      if (!_isWebRuntime || !kNativeOnlyLyricsProviders.contains(p)) p,
  };
}

/// この実行環境での既定の並び。
List<LyricsProviderType> defaultLyricsProviderOrder() {
  final supported = supportedLyricsProviders();
  return List.unmodifiable([
    for (final p in kDefaultLyricsProviderOrder)
      if (supported.contains(p)) p,
  ]);
}

/// 保存済みの並びを、この実行環境で使えるものに絞り、並びに無いものを
/// 既定の位置に差し込む。
///
/// 差し込む位置は、既定の並びでその種類より前にあるプロバイダのうち、
/// 保存済みの並びに含まれる最も近いものの直後（無ければ先頭）。
List<LyricsProviderType> mergeLyricsProviderOrder(
  List<LyricsProviderType> saved,
) {
  final defaults = defaultLyricsProviderOrder();
  final supported = defaults.toSet();
  final result = <LyricsProviderType>[];
  for (final p in saved) {
    if (supported.contains(p) && !result.contains(p)) result.add(p);
  }
  for (var i = 0; i < defaults.length; i++) {
    final type = defaults[i];
    if (result.contains(type)) continue;
    var insertAt = 0;
    for (var j = i - 1; j >= 0; j--) {
      final anchor = result.indexOf(defaults[j]);
      if (anchor >= 0) {
        insertAt = anchor + 1;
        break;
      }
    }
    result.insert(insertAt, type);
  }
  return List.unmodifiable(result);
}

/// 歌詞の字の太さプリセット（PC 版と共通の 7 段階）。
enum LyricsFontWeightOption {
  themeDefault('themeDefault', null, null),
  light('light', FontWeight.w300, FontWeight.w300),
  regular('regular', FontWeight.w400, FontWeight.w300),
  medium('medium', FontWeight.w500, FontWeight.w400),
  semiBold('semiBold', FontWeight.w600, FontWeight.w500),
  bold('bold', FontWeight.w700, FontWeight.w600),
  extraBold('extraBold', FontWeight.w800, FontWeight.w700);

  const LyricsFontWeightOption(
    this.storageValue,
    this.mainWeight,
    this.backgroundWeight,
  );

  final String storageValue;
  final FontWeight? mainWeight;
  final FontWeight? backgroundWeight;

  static LyricsFontWeightOption fromStorage(String? raw) {
    if (raw == null || raw.isEmpty) return LyricsFontWeightOption.themeDefault;
    for (final option in values) {
      if (option.storageValue == raw) return option;
    }
    return LyricsFontWeightOption.themeDefault;
  }

  static LyricsFontWeightOption? tryParse(String? raw) {
    if (raw == null) return null;
    for (final option in values) {
      if (option.storageValue == raw) return option;
    }
    return null;
  }
}

class LyricsSettingsState {
  static const double minFontScale = 0.70;
  static const double maxFontScale = 1.50;
  static const double minSubtextScale = 0.70;
  static const double maxSubtextScale = 1.50;

  // The slider ranges differ on purpose: the global offset absorbs large
  // device or output latency, while the per-track offset is a fine correction
  // for one song. Per-track values may be stored beyond the slider range (step
  // buttons, older versions), so the UI must show them without clamping.
  static const int minGlobalOffsetMs = -5000;
  static const int maxGlobalOffsetMs = 5000;
  static const int minTrackOffsetSliderMs = -2000;
  static const int maxTrackOffsetSliderMs = 2000;
  static const int minTrackOffsetMs = -10000;
  static const int maxTrackOffsetMs = 10000;
  static const int minEffectiveOffsetMs = -15000;
  static const int maxEffectiveOffsetMs = 15000;

  const LyricsSettingsState({
    this.showTranslation = true,
    this.showTransliteration = true,
    this.lowPowerMode = false,
    this.offsetMs = 0,
    this.videoOffsetMs,
    this.globalOffsetMs = 0,
    this.activeTrackKey = '',
    this.targetLanguage = TranslationTargetLanguage.ja,
    this.autoTransliterate = true,
    this.showPerformanceOverlay = false,
    this.landscapeLayout,
    this.prefsLoaded = false,
    this.providerOrder = kDefaultLyricsProviderOrder,
    this.disabledProviders = const {},
    this.fontScale = 1.0,
    this.fontWeight = LyricsFontWeightOption.themeDefault,
    this.subtextScale = 1.0,
    this.romanOnly = false,
    this.textEffects = false,
  });

  final bool showTranslation;
  final bool showTransliteration;
  final bool lowPowerMode;

  /// 曲別のタイミング調整（ms、-10000〜+10000）。
  final int offsetMs;

  /// Video-mode per-track timing offset (ms, -10000..+10000), or `null` when
  /// not yet saved (falls back to [offsetMs]).
  final int? videoOffsetMs;

  /// 全体のタイミング調整（ms、-5000〜+5000）。
  final int globalOffsetMs;

  final String activeTrackKey;
  final TranslationTargetLanguage targetLanguage;
  final bool autoTransliterate;
  final bool showPerformanceOverlay;

  /// 横画面レイアウトの保存値。`null` は端末の初期値に従う。
  final bool? landscapeLayout;

  /// 保存値の読み込みが済んだかどうか。向きの固定はこれが true になってから行う。
  final bool prefsLoaded;

  /// 歌詞プロバイダの優先順（この実行環境で使える全プロバイダを含む）。
  final List<LyricsProviderType> providerOrder;

  /// 自動取得から除外する歌詞プロバイダ集合。
  final Set<LyricsProviderType> disabledProviders;

  /// 歌詞の文字サイズ倍率（0.70〜1.50）。
  final double fontScale;

  /// 歌詞の字の太さ。
  final LyricsFontWeightOption fontWeight;

  /// 対訳・ローマ字の文字サイズ倍率（0.70〜1.50）。
  final double subtextScale;

  /// ローマ字歌詞のみ表示（[showTransliteration] が OFF の間は原文表示）。
  final bool romanOnly;

  /// 歌っている音節の浮き上がりと発光（発光は省電力モード中は出さない）。
  final bool textEffects;

  /// Resolved per-track video timing offset (inherits [offsetMs] while unset).
  int get resolvedVideoOffsetMs => videoOffsetMs ?? offsetMs;

  /// Per-track timing offset for song (`video: false`) or video (`video: true`).
  int trackOffsetMsFor({required bool video}) =>
      video ? resolvedVideoOffsetMs : offsetMs;

  /// 全体オフセットと曲別オフセットを合算した実効オフセット（ms）。
  int get effectiveOffsetMs => (globalOffsetMs + offsetMs).clamp(
    minEffectiveOffsetMs,
    maxEffectiveOffsetMs,
  );

  /// Combined global + per-track offset for song or video mode (clamped).
  int effectiveOffsetMsFor({required bool video}) =>
      (globalOffsetMs + trackOffsetMsFor(video: video)).clamp(
        minEffectiveOffsetMs,
        maxEffectiveOffsetMs,
      );

  /// 描画に適用されるローマ字のみ表示フラグ。
  bool get effectiveRomanOnly => showTransliteration && romanOnly;

  /// 自動取得で試行する有効なプロバイダ一覧（設定順）。
  List<LyricsProviderType> get enabledProviders => [
    for (final p in providerOrder)
      if (!disabledProviders.contains(p)) p,
  ];

  bool isProviderEnabled(LyricsProviderType type) =>
      !disabledProviders.contains(type);

  bool get isDefaultProviderConfig =>
      disabledProviders.isEmpty &&
      listEquals(providerOrder, defaultLyricsProviderOrder());

  static const Object _unset = Object();

  LyricsSettingsState copyWith({
    bool? showTranslation,
    bool? showTransliteration,
    bool? lowPowerMode,
    int? offsetMs,
    Object? videoOffsetMs = _unset,
    int? globalOffsetMs,
    String? activeTrackKey,
    TranslationTargetLanguage? targetLanguage,
    bool? autoTransliterate,
    bool? showPerformanceOverlay,
    Object? landscapeLayout = _unset,
    bool? prefsLoaded,
    List<LyricsProviderType>? providerOrder,
    Set<LyricsProviderType>? disabledProviders,
    double? fontScale,
    LyricsFontWeightOption? fontWeight,
    double? subtextScale,
    bool? romanOnly,
    bool? textEffects,
  }) {
    return LyricsSettingsState(
      showTranslation: showTranslation ?? this.showTranslation,
      showTransliteration: showTransliteration ?? this.showTransliteration,
      lowPowerMode: lowPowerMode ?? this.lowPowerMode,
      offsetMs: offsetMs ?? this.offsetMs,
      videoOffsetMs: identical(videoOffsetMs, _unset)
          ? this.videoOffsetMs
          : videoOffsetMs as int?,
      globalOffsetMs: globalOffsetMs ?? this.globalOffsetMs,
      activeTrackKey: activeTrackKey ?? this.activeTrackKey,
      targetLanguage: targetLanguage ?? this.targetLanguage,
      autoTransliterate: autoTransliterate ?? this.autoTransliterate,
      showPerformanceOverlay:
          showPerformanceOverlay ?? this.showPerformanceOverlay,
      landscapeLayout: identical(landscapeLayout, _unset)
          ? this.landscapeLayout
          : landscapeLayout as bool?,
      prefsLoaded: prefsLoaded ?? this.prefsLoaded,
      providerOrder: providerOrder ?? this.providerOrder,
      disabledProviders: disabledProviders ?? this.disabledProviders,
      fontScale: fontScale ?? this.fontScale,
      fontWeight: fontWeight ?? this.fontWeight,
      subtextScale: subtextScale ?? this.subtextScale,
      romanOnly: romanOnly ?? this.romanOnly,
      textEffects: textEffects ?? this.textEffects,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsSettingsState &&
          runtimeType == other.runtimeType &&
          showTranslation == other.showTranslation &&
          showTransliteration == other.showTransliteration &&
          lowPowerMode == other.lowPowerMode &&
          offsetMs == other.offsetMs &&
          videoOffsetMs == other.videoOffsetMs &&
          globalOffsetMs == other.globalOffsetMs &&
          activeTrackKey == other.activeTrackKey &&
          targetLanguage == other.targetLanguage &&
          autoTransliterate == other.autoTransliterate &&
          showPerformanceOverlay == other.showPerformanceOverlay &&
          landscapeLayout == other.landscapeLayout &&
          prefsLoaded == other.prefsLoaded &&
          listEquals(providerOrder, other.providerOrder) &&
          setEquals(disabledProviders, other.disabledProviders) &&
          fontScale == other.fontScale &&
          fontWeight == other.fontWeight &&
          subtextScale == other.subtextScale &&
          romanOnly == other.romanOnly &&
          textEffects == other.textEffects;

  @override
  int get hashCode => Object.hash(
    showTranslation,
    showTransliteration,
    lowPowerMode,
    offsetMs,
    videoOffsetMs,
    globalOffsetMs,
    activeTrackKey,
    targetLanguage,
    autoTransliterate,
    showPerformanceOverlay,
    landscapeLayout,
    prefsLoaded,
    Object.hashAll(providerOrder),
    Object.hashAllUnordered(disabledProviders),
    fontScale,
    fontWeight,
    subtextScale,
    romanOnly,
    textEffects,
  );
}

class LyricsSettingsNotifier extends Notifier<LyricsSettingsState> {
  static const String showTranslationKey = 'lyrics_pref_show_translation_v1';
  static const String showTranslitKey = 'lyrics_pref_show_translit_v1';
  static const String lowPowerKey = 'lyrics_pref_low_power_v1';
  static const String targetLangKey = 'lyrics_pref_target_lang_v1';
  static const String autoTranslitKey = 'lyrics_pref_auto_translit_v1';
  static const String perfOverlayKey = 'lyrics_pref_perf_overlay_v1';
  static const String landscapeLayoutKey = 'lyrics_pref_landscape_layout_v1';
  static const String providerOrderKey = 'lyrics_pref_provider_order_v1';
  static const String disabledProvidersKey =
      'lyrics_pref_disabled_providers_v1';
  static const String fontScaleKey = 'lyrics_pref_font_scale_v1';
  static const String fontWeightKey = 'lyrics_pref_font_weight_v1';
  static const String subtextScaleKey = 'lyrics_pref_subtext_scale_v1';
  static const String romanOnlyKey = 'lyrics_pref_roman_only_v1';
  static const String textEffectsKey = 'lyrics_pref_text_effects_v1';
  static const String globalOffsetMsKey = 'lyrics_pref_global_offset_ms_v1';

  bool _mutatedProviderPrefs = false;
  bool _mutatedDisplayPrefs = false;
  int _trackOffsetLoadGen = 0;
  bool _songOffsetEditedSinceLoad = false;
  bool _videoOffsetEditedSinceLoad = false;
  Future<void>? _pendingTrackOffsetLoad;

  @override
  LyricsSettingsState build() {
    unawaited(_loadPrefs());
    return LyricsSettingsState(providerOrder: defaultLyricsProviderOrder());
  }

  double _readClampedDouble(
    SharedPreferences prefs,
    String key,
    double fallback,
    double min,
    double max,
  ) {
    final value = prefs.getDouble(key);
    if (value == null || value.isNaN || value.isInfinite) return fallback;
    return value.clamp(min, max).toDouble();
  }

  int _readClampedInt(
    SharedPreferences prefs,
    String key,
    int fallback,
    int min,
    int max,
  ) {
    final value = prefs.getInt(key);
    if (value == null) return fallback;
    return value.clamp(min, max);
  }

  List<LyricsProviderType> _decodeOrder(String? raw) {
    if (raw == null || raw.isEmpty) {
      return defaultLyricsProviderOrder();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return defaultLyricsProviderOrder();
      final byName = {for (final p in LyricsProviderType.values) p.name: p};
      return mergeLyricsProviderOrder([
        for (final item in decoded)
          if (item is String && byName[item] != null) byName[item]!,
      ]);
    } catch (_) {
      return defaultLyricsProviderOrder();
    }
  }

  Set<LyricsProviderType> _decodeDisabled(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const {};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      final byName = {for (final p in supportedLyricsProviders()) p.name: p};
      final result = <LyricsProviderType>{};
      for (final item in decoded) {
        if (item is! String) continue;
        final matched = byName[item];
        if (matched != null) {
          result.add(matched);
        }
      }
      return Set.unmodifiable(result);
    } catch (_) {
      return const {};
    }
  }

  Future<void> _loadPrefs({bool forceOverwrite = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final savedFontScale = _readClampedDouble(
        prefs,
        fontScaleKey,
        1.0,
        LyricsSettingsState.minFontScale,
        LyricsSettingsState.maxFontScale,
      );
      final savedSubtextScale = _readClampedDouble(
        prefs,
        subtextScaleKey,
        1.0,
        LyricsSettingsState.minSubtextScale,
        LyricsSettingsState.maxSubtextScale,
      );
      final savedFontWeight = LyricsFontWeightOption.fromStorage(
        prefs.getString(fontWeightKey),
      );
      final savedRomanOnly = prefs.getBool(romanOnlyKey) ?? false;
      final savedTextEffects = prefs.getBool(textEffectsKey) ?? false;
      final savedGlobalOffset = _readClampedInt(
        prefs,
        globalOffsetMsKey,
        0,
        LyricsSettingsState.minGlobalOffsetMs,
        LyricsSettingsState.maxGlobalOffsetMs,
      );
      state = state.copyWith(
        showTranslation: forceOverwrite
            ? (prefs.getBool(showTranslationKey) ?? true)
            : (prefs.getBool(showTranslationKey) ?? state.showTranslation),
        showTransliteration: forceOverwrite
            ? (prefs.getBool(showTranslitKey) ?? true)
            : (prefs.getBool(showTranslitKey) ?? state.showTransliteration),
        lowPowerMode: forceOverwrite
            ? (prefs.getBool(lowPowerKey) ?? false)
            : (prefs.getBool(lowPowerKey) ?? state.lowPowerMode),
        targetLanguage: prefs.getString(targetLangKey) != null
            ? TranslationTargetLanguage.fromCode(prefs.getString(targetLangKey))
            : (forceOverwrite
                  ? TranslationTargetLanguage.ja
                  : state.targetLanguage),
        autoTransliterate: forceOverwrite
            ? (prefs.getBool(autoTranslitKey) ?? true)
            : (prefs.getBool(autoTranslitKey) ?? state.autoTransliterate),
        showPerformanceOverlay: forceOverwrite
            ? (prefs.getBool(perfOverlayKey) ?? false)
            : (prefs.getBool(perfOverlayKey) ?? state.showPerformanceOverlay),
        // 読み込み前に切り替えられていたら、その値を優先する（強制再読込時は prefs を正とする）
        landscapeLayout: forceOverwrite
            ? prefs.getBool(landscapeLayoutKey)
            : (state.landscapeLayout ?? prefs.getBool(landscapeLayoutKey)),
        providerOrder: (!forceOverwrite && _mutatedProviderPrefs)
            ? state.providerOrder
            : _decodeOrder(prefs.getString(providerOrderKey)),
        disabledProviders: (!forceOverwrite && _mutatedProviderPrefs)
            ? state.disabledProviders
            : _decodeDisabled(prefs.getString(disabledProvidersKey)),
        fontScale: (!forceOverwrite && _mutatedDisplayPrefs)
            ? state.fontScale
            : savedFontScale,
        fontWeight: (!forceOverwrite && _mutatedDisplayPrefs)
            ? state.fontWeight
            : savedFontWeight,
        subtextScale: (!forceOverwrite && _mutatedDisplayPrefs)
            ? state.subtextScale
            : savedSubtextScale,
        romanOnly: (!forceOverwrite && _mutatedDisplayPrefs)
            ? state.romanOnly
            : savedRomanOnly,
        textEffects: (!forceOverwrite && _mutatedDisplayPrefs)
            ? state.textEffects
            : savedTextEffects,
        globalOffsetMs: (!forceOverwrite && _mutatedDisplayPrefs)
            ? state.globalOffsetMs
            : savedGlobalOffset,
        prefsLoaded: true,
      );
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(prefsLoaded: true);
      }
    }
  }

  /// 設定インポート後などに SharedPreferences から全設定を再読み込みする。
  Future<void> reloadFromPrefs() => _loadPrefs(forceOverwrite: true);

  Future<void> _saveProviderPrefs(
    List<LyricsProviderType> order,
    Set<LyricsProviderType> disabled,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        providerOrderKey,
        jsonEncode([for (final p in order) p.name]),
      );
      await prefs.setString(
        disabledProvidersKey,
        jsonEncode([for (final p in disabled) p.name]),
      );
    } catch (_) {}
  }

  Future<void> reorderProviders(
    int oldIndex,
    int newIndex, {
    bool adjustForRemoval = false,
  }) async {
    final current = List<LyricsProviderType>.from(state.providerOrder);
    if (oldIndex < 0 || oldIndex >= current.length) return;
    var target = newIndex;
    if (adjustForRemoval && target > oldIndex) {
      target -= 1;
    }
    target = target.clamp(0, current.length - 1);
    if (oldIndex == target) return;
    final moved = current.removeAt(oldIndex);
    current.insert(target, moved);
    final nextOrder = List<LyricsProviderType>.unmodifiable(current);
    _mutatedProviderPrefs = true;
    state = state.copyWith(providerOrder: nextOrder);
    await _saveProviderPrefs(nextOrder, state.disabledProviders);
  }

  Future<void> moveProvider(int index, int delta) async {
    final target = index + delta;
    if (index < 0 ||
        index >= state.providerOrder.length ||
        target < 0 ||
        target >= state.providerOrder.length) {
      return;
    }
    final current = List<LyricsProviderType>.from(state.providerOrder);
    final moved = current.removeAt(index);
    current.insert(target, moved);
    final nextOrder = List<LyricsProviderType>.unmodifiable(current);
    _mutatedProviderPrefs = true;
    state = state.copyWith(providerOrder: nextOrder);
    await _saveProviderPrefs(nextOrder, state.disabledProviders);
  }

  Future<void> toggleProviderEnabled(
    LyricsProviderType type,
    bool enabled,
  ) async {
    final next = Set<LyricsProviderType>.from(state.disabledProviders);
    if (enabled) {
      next.remove(type);
    } else {
      next.add(type);
    }
    if (setEquals(next, state.disabledProviders)) return;
    final nextDisabled = Set<LyricsProviderType>.unmodifiable(next);
    _mutatedProviderPrefs = true;
    state = state.copyWith(disabledProviders: nextDisabled);
    await _saveProviderPrefs(state.providerOrder, nextDisabled);
  }

  Future<void> resetProviderPreferences() async {
    _mutatedProviderPrefs = true;
    final defaults = defaultLyricsProviderOrder();
    state = state.copyWith(
      providerOrder: defaults,
      disabledProviders: const {},
    );
    await _saveProviderPrefs(defaults, const {});
  }

  Future<void> _saveBool(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {}
  }

  void toggleTranslation() {
    final next = !state.showTranslation;
    state = state.copyWith(showTranslation: next);
    unawaited(_saveBool(showTranslationKey, next));
  }

  void toggleTransliteration() {
    final next = !state.showTransliteration;
    state = state.copyWith(showTransliteration: next);
    unawaited(_saveBool(showTranslitKey, next));
  }

  void toggleLowPowerMode() {
    final next = !state.lowPowerMode;
    state = state.copyWith(lowPowerMode: next);
    unawaited(_saveBool(lowPowerKey, next));
  }

  Future<void> setTargetLanguage(TranslationTargetLanguage language) async {
    if (state.targetLanguage == language) return;
    state = state.copyWith(targetLanguage: language);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(targetLangKey, language.code);
    } catch (_) {}
  }

  void toggleAutoTransliterate() {
    final next = !state.autoTransliterate;
    state = state.copyWith(autoTransliterate: next);
    unawaited(_saveBool(autoTranslitKey, next));
  }

  void togglePerformanceOverlay() {
    final next = !state.showPerformanceOverlay;
    state = state.copyWith(showPerformanceOverlay: next);
    unawaited(_saveBool(perfOverlayKey, next));
  }

  void setLandscapeLayout(bool value) {
    if (state.landscapeLayout == value) return;
    state = state.copyWith(landscapeLayout: value);
    unawaited(_saveBool(landscapeLayoutKey, value));
  }

  Future<void> setFontScale(double scale) async {
    if (scale.isNaN || scale.isInfinite) return;
    final clamped = ((scale * 20).round() / 20.0)
        .clamp(
          LyricsSettingsState.minFontScale,
          LyricsSettingsState.maxFontScale,
        )
        .toDouble();
    _mutatedDisplayPrefs = true;
    state = state.copyWith(fontScale: clamped);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(fontScaleKey, clamped);
    } catch (_) {}
  }

  Future<void> setFontWeight(LyricsFontWeightOption weight) async {
    _mutatedDisplayPrefs = true;
    state = state.copyWith(fontWeight: weight);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(fontWeightKey, weight.storageValue);
    } catch (_) {}
  }

  Future<void> setSubtextScale(double scale) async {
    if (scale.isNaN || scale.isInfinite) return;
    final clamped = ((scale * 20).round() / 20.0)
        .clamp(
          LyricsSettingsState.minSubtextScale,
          LyricsSettingsState.maxSubtextScale,
        )
        .toDouble();
    _mutatedDisplayPrefs = true;
    state = state.copyWith(subtextScale: clamped);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(subtextScaleKey, clamped);
    } catch (_) {}
  }

  Future<void> setRomanOnly(bool value) async {
    _mutatedDisplayPrefs = true;
    state = state.copyWith(romanOnly: value);
    await _saveBool(romanOnlyKey, value);
  }

  Future<void> setTextEffects(bool value) async {
    _mutatedDisplayPrefs = true;
    state = state.copyWith(textEffects: value);
    await _saveBool(textEffectsKey, value);
  }

  Future<void> setGlobalOffsetMs(int offsetMs) async {
    final clamped = offsetMs.clamp(
      LyricsSettingsState.minGlobalOffsetMs,
      LyricsSettingsState.maxGlobalOffsetMs,
    );
    _mutatedDisplayPrefs = true;
    state = state.copyWith(globalOffsetMs: clamped);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(globalOffsetMsKey, clamped);
    } catch (_) {}
  }

  Future<void> adjustGlobalOffsetMs(int deltaMs) =>
      setGlobalOffsetMs(state.globalOffsetMs + deltaMs);

  Future<void> resetGlobalOffsetMs() => setGlobalOffsetMs(0);

  Future<void> loadOffsetForTrack(String trackKey) async {
    final normalized = trackKey.trim();
    final gen = ++_trackOffsetLoadGen;
    _songOffsetEditedSinceLoad = false;
    _videoOffsetEditedSinceLoad = false;
    state = state.copyWith(
      activeTrackKey: normalized,
      offsetMs: 0,
      videoOffsetMs: null,
    );
    if (normalized.isEmpty) {
      _pendingTrackOffsetLoad = null;
      return;
    }
    final store = ref.read(lyricsOffsetStoreProvider);
    final loadFuture = () async {
      try {
        final loaded = await store.loadOffsets(normalized);
        if (ref.mounted &&
            gen == _trackOffsetLoadGen &&
            state.activeTrackKey == normalized) {
          state = state.copyWith(
            offsetMs: _songOffsetEditedSinceLoad
                ? state.offsetMs
                : loaded.songOffsetMs,
            videoOffsetMs: _videoOffsetEditedSinceLoad
                ? state.videoOffsetMs
                : loaded.videoOffsetMs,
          );
        }
      } finally {
        if (gen == _trackOffsetLoadGen) {
          _pendingTrackOffsetLoad = null;
        }
      }
    }();
    _pendingTrackOffsetLoad = loadFuture;
    await loadFuture;
  }

  Future<void> adjustOffsetMs(int deltaMs) async {
    final gen = _trackOffsetLoadGen;
    final pending = _pendingTrackOffsetLoad;
    if (pending != null) {
      await pending;
      if (!ref.mounted || gen != _trackOffsetLoadGen) return;
    }
    await setOffsetMs(state.offsetMs + deltaMs);
  }

  Future<void> setOffsetMs(int offsetMs) async {
    final clamped = offsetMs.clamp(
      LyricsSettingsState.minTrackOffsetMs,
      LyricsSettingsState.maxTrackOffsetMs,
    );
    _songOffsetEditedSinceLoad = true;
    state = state.copyWith(offsetMs: clamped);
    if (state.activeTrackKey.isNotEmpty) {
      await ref
          .read(lyricsOffsetStoreProvider)
          .saveOffsetMs(state.activeTrackKey, clamped);
    }
  }

  Future<void> resetOffsetMs() => setOffsetMs(0);

  Future<void> adjustVideoOffsetMs(int deltaMs) async {
    final gen = _trackOffsetLoadGen;
    final pending = _pendingTrackOffsetLoad;
    if (pending != null) {
      await pending;
      if (!ref.mounted || gen != _trackOffsetLoadGen) return;
    }
    await setVideoOffsetMs(state.resolvedVideoOffsetMs + deltaMs);
  }

  Future<void> setVideoOffsetMs(int offsetMs) async {
    final clamped = offsetMs.clamp(
      LyricsSettingsState.minTrackOffsetMs,
      LyricsSettingsState.maxTrackOffsetMs,
    );
    _videoOffsetEditedSinceLoad = true;
    state = state.copyWith(videoOffsetMs: clamped);
    if (state.activeTrackKey.isNotEmpty) {
      await ref
          .read(lyricsOffsetStoreProvider)
          .saveVideoOffsetMs(state.activeTrackKey, clamped);
    }
  }

  Future<void> resetVideoOffsetMs() => setVideoOffsetMs(0);
}

final lyricsOffsetStoreProvider = Provider<LyricsOffsetStore>((ref) {
  return LyricsOffsetStore();
});

final lyricsCacheStoreProvider = Provider<LyricsCacheStore>((ref) {
  return LyricsCacheStore();
});

final lyricsTranslationServiceProvider = Provider<LyricsTranslationService>((
  ref,
) {
  return LyricsTranslationService(dio: ref.watch(dioProvider));
});

final lyricsRepositoryProvider = Provider<LyricsRepository>((ref) {
  final dio = ref.watch(dioProvider);
  final neteaseSearch = NeteaseSearchClient(dio: dio);
  final native = !_isWebRuntime;
  final ytmClient = ref.watch(ytmInnerTubeClientProvider);
  final cacheStore = ref.watch(lyricsCacheStoreProvider);
  final hiddenStore = ref.watch(hiddenLyricsStoreProvider);
  final unisonIdentity = ref.watch(unisonIdentityManagerProvider);
  return LyricsRepository(
    persistentCache: cacheStore,
    hiddenStore: hiddenStore,
    activeProviderOrder: () =>
        ref.read(lyricsSettingsProvider).enabledProviders,
    providers: [
      UnisonLyricsProvider(
        dio: dio,
        keyIdResolver: unisonIdentity.getStoredKeyId,
      ),
      if (native) AmllLyricsProvider(dio: dio, searchClient: neteaseSearch),
      if (native) BuaaaLyricsProvider(dio: dio),
      LyricsPlusTtmlProvider(dio: dio),
      LrchubLyricsProvider(dio: dio),
      LrclibLyricsProvider(dio: dio),
      NeteaseLyricsProvider(dio: dio, searchClient: neteaseSearch),
      KugouLyricsProvider(dio: dio),
      if (native)
        LiriqoLyricsProvider(dio: dio, appVersion: _appVersionForUserAgent),
      YtmOfficialLyricsProvider(client: ytmClient),
    ],
  );
});

/// LiriQo の `User-Agent` に載せるアプリのバージョン（取れなければ空）。
Future<String> _appVersionForUserAgent() async {
  try {
    return (await PackageInfo.fromPlatform()).version;
  } catch (_) {
    return '';
  }
}

final lyricsSettingsProvider =
    NotifierProvider<LyricsSettingsNotifier, LyricsSettingsState>(
      LyricsSettingsNotifier.new,
    );
