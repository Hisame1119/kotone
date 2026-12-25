import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/app_message.dart';

/// アプリアイコンのデザイン系統（6 系統）。
enum AppIconStyle {
  current('current'),
  a('a'),
  k3('k3'),
  ytm('ytm'),
  ytmIos('ytm_ios'),
  ytmFlat('ytm_flat');

  const AppIconStyle(this.assetKey);

  final String assetKey;
}

/// アプリアイコンのカラーバリエーション（12 色）。
enum AppIconColor {
  rose,
  sunset,
  sakura,
  amber,
  lime,
  emerald,
  mint,
  ocean,
  indigo,
  violet,
  magenta,
  mono,
}

/// アプリアイコンの 1 バリエーション（6 デザイン × 12 色 = 72 種）。
class AppIconVariant {
  const AppIconVariant({required this.style, required this.color});

  final AppIconStyle style;
  final AppIconColor color;

  static const AppIconVariant defaultVariant = AppIconVariant(
    style: AppIconStyle.ytm,
    color: AppIconColor.sunset,
  );

  /// 設定画面での表示順（既定の Candy と純粋 iOS 風を先頭に配置）。
  static const List<AppIconStyle> displayStyleOrder = [
    AppIconStyle.ytm,
    AppIconStyle.ytmIos,
    AppIconStyle.ytmFlat,
    AppIconStyle.current,
    AppIconStyle.a,
    AppIconStyle.k3,
  ];

  /// 設定画面でのカラー表示順（既定の Sunset を先頭に色相順＋モノクロ）。
  static const List<AppIconColor> displayColorOrder = [
    AppIconColor.sunset,
    AppIconColor.rose,
    AppIconColor.sakura,
    AppIconColor.amber,
    AppIconColor.lime,
    AppIconColor.emerald,
    AppIconColor.mint,
    AppIconColor.ocean,
    AppIconColor.indigo,
    AppIconColor.violet,
    AppIconColor.magenta,
    AppIconColor.mono,
  ];

  static final List<AppIconVariant> all = List<AppIconVariant>.unmodifiable([
    for (final style in AppIconStyle.values)
      for (final color in AppIconColor.values)
        AppIconVariant(style: style, color: color),
  ]);

  static List<AppIconVariant> forStyle(AppIconStyle style) => [
    for (final color in displayColorOrder)
      AppIconVariant(style: style, color: color),
  ];

  /// ネイティブ側（iOS Asset Catalog / Android alias マップ）と共通の識別子。
  String get id => 'kotone_${style.assetKey}_${color.name}';

  bool get isDefault =>
      style == AppIconStyle.ytm && color == AppIconColor.sunset;

  /// ディスク系アイコン（Candy / 純粋 iOS 風 / Android 風）かどうか。
  bool get isDiscStyle =>
      style == AppIconStyle.ytm ||
      style == AppIconStyle.ytmIos ||
      style == AppIconStyle.ytmFlat;

  /// ネイティブ API へ渡すアイコン名（既定アイコンは `null`）。
  String? get nativeIconName => isDefault ? null : id;

  /// 設定画面のプレビュー表示に使う背景透過（型抜き）アセットパス。
  String get previewAssetPath =>
      'assets/icons/previews/${style.assetKey}_${color.name}.png';

  /// アプリ内表示（ホーム・設定・About のバッジ）に使う完全透過（型抜き）アセットパス。
  String get inAppAssetPath =>
      'assets/icons/in_app/${style.assetKey}_${color.name}.png';

  /// 外側透過・内側白塗り版のアセットパス（暗背景上の mono や白シンボル必須場面向け）。
  String get inAppWhiteAssetPath =>
      'assets/icons/in_app_white/${style.assetKey}_${color.name}.png';

  /// 表示テーマと用途に応じて型抜き版または内側白塗り版のアプリ内アセットパスを返す。
  String resolveInAppAssetPath({
    required bool isDark,
    bool preferWhiteInner = false,
  }) {
    if (preferWhiteInner ||
        (isDark && isDiscStyle && color == AppIconColor.mono)) {
      return inAppWhiteAssetPath;
    }
    return inAppAssetPath;
  }

  /// 設定プレビュー表示用のアセットパスを返す（ダークテーマ時のディスク系 mono のみ白内抜き）。
  String resolvePreviewAssetPath({required bool isDark}) {
    if (isDark && isDiscStyle && color == AppIconColor.mono) {
      return inAppWhiteAssetPath;
    }
    return previewAssetPath;
  }

  /// ネイティブ名または保存 ID から対応するバリエーションを復元する。
  static AppIconVariant fromNativeName(String? name) {
    if (name == null || name.isEmpty) return defaultVariant;
    for (final variant in all) {
      if (variant.id == name) return variant;
    }
    return defaultVariant;
  }

  @override
  bool operator ==(Object other) =>
      other is AppIconVariant && other.style == style && other.color == color;

  @override
  int get hashCode => Object.hash(style, color);
}

/// ネイティブの動的アプリアイコン切替ブリッジ。
abstract class AppIconService {
  Future<bool> isSupported();
  Future<String?> getCurrentIconName();
  Future<void> setIconName(String? iconName);
}

class MethodChannelAppIconService implements AppIconService {
  const MethodChannelAppIconService();

  static const MethodChannel _channel = MethodChannel(
    'ytm_lyrics_ios/app_icon',
  );

  bool get _isMobileNative =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<bool> isSupported() async {
    if (!_isMobileNative) return false;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<String?> getCurrentIconName() async {
    if (!_isMobileNative) return null;
    try {
      return await _channel.invokeMethod<String>('getCurrentIcon');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> setIconName(String? iconName) async {
    if (!_isMobileNative) return;
    await _channel.invokeMethod<void>('setIcon', <String, dynamic>{
      'iconName': iconName,
    });
  }
}

class AppIconState {
  const AppIconState({
    this.currentVariant = AppIconVariant.defaultVariant,
    this.isSupported = false,
    this.isApplying = false,
    this.errorMessage,
  });

  final AppIconVariant currentVariant;
  final bool isSupported;
  final bool isApplying;
  final AppMessage? errorMessage;

  AppIconState copyWith({
    AppIconVariant? currentVariant,
    bool? isSupported,
    bool? isApplying,
    AppMessage? errorMessage,
    bool clearError = false,
  }) {
    return AppIconState(
      currentVariant: currentVariant ?? this.currentVariant,
      isSupported: isSupported ?? this.isSupported,
      isApplying: isApplying ?? this.isApplying,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Initial app icon variant injected from [ProviderScope.overrides] at startup
/// so the first frame of the splash screen shows the selected icon immediately.
final initialAppIconVariantProvider = Provider<AppIconVariant>((ref) {
  return AppIconVariant.defaultVariant;
});

final appIconServiceProvider = Provider<AppIconService>(
  (ref) => const MethodChannelAppIconService(),
);

class AppIconNotifier extends Notifier<AppIconState> {
  static const String prefKey = 'app_icon_variant_v1';
  bool _hasUserSelected = false;

  @override
  AppIconState build() {
    final initial = ref.read(initialAppIconVariantProvider);
    unawaited(_loadInitial());
    return AppIconState(currentVariant: initial);
  }

  Future<void> _loadInitial() async {
    final service = ref.read(appIconServiceProvider);
    final supported = await service.isSupported();
    if (!ref.mounted) return;

    AppIconVariant resolved = AppIconVariant.defaultVariant;
    if (supported) {
      final nativeName = await service.getCurrentIconName();
      if (!ref.mounted) return;
      resolved = AppIconVariant.fromNativeName(nativeName);
    } else {
      try {
        final prefs = await SharedPreferences.getInstance();
        resolved = AppIconVariant.fromNativeName(prefs.getString(prefKey));
      } catch (_) {}
      if (!ref.mounted) return;
    }

    state = state.copyWith(
      isSupported: supported,
      currentVariant: _hasUserSelected ? state.currentVariant : resolved,
    );
  }

  /// 保存済み設定から現在のアイコン状態を再読み込みする（設定インポート後など）。
  Future<void> reloadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final resolved = AppIconVariant.fromNativeName(prefs.getString(prefKey));
      if (!ref.mounted) return;
      _hasUserSelected = true;
      state = state.copyWith(currentVariant: resolved, clearError: true);
    } catch (_) {}
  }

  /// 設定インポート時にアプリアイコンを反映する。
  ///
  /// 端末が動的アイコン切替に対応している場合はネイティブへ適用し、
  /// 失敗時は [previousVariant] に相当する保存値との乖離を防ぐため false を返す。
  Future<bool> applyImportedVariant(AppIconVariant variant) async {
    final service = ref.read(appIconServiceProvider);
    final supported = state.isSupported || await service.isSupported();
    if (!ref.mounted) return false;
    if (!supported) {
      _hasUserSelected = true;
      state = state.copyWith(
        isSupported: false,
        currentVariant: variant,
        clearError: true,
      );
      return true;
    }
    return selectVariant(variant);
  }

  Future<bool> selectVariant(AppIconVariant variant) async {
    if (state.isApplying) return false;
    if (state.currentVariant == variant && state.errorMessage == null) {
      return true;
    }
    _hasUserSelected = true;
    state = state.copyWith(isApplying: true, clearError: true);
    try {
      final service = ref.read(appIconServiceProvider);
      await service.setIconName(variant.nativeIconName);
      if (!ref.mounted) return false;
      state = state.copyWith(
        currentVariant: variant,
        isApplying: false,
        clearError: true,
      );
      unawaited(_persist(variant));
      return true;
    } on PlatformException catch (_) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isApplying: false,
        errorMessage: const AppMessage(AppMessageKind.appIconChangeFailed),
      );
      return false;
    } catch (_) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isApplying: false,
        errorMessage: const AppMessage(AppMessageKind.appIconChangeFailed),
      );
      return false;
    }
  }

  Future<void> _persist(AppIconVariant variant) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (variant.isDefault) {
        await prefs.remove(prefKey);
      } else {
        await prefs.setString(prefKey, variant.id);
      }
    } catch (_) {}
  }
}

final appIconProvider = NotifierProvider<AppIconNotifier, AppIconState>(
  AppIconNotifier.new,
);
