import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// アプリアイコンのデザイン系統。
enum AppIconStyle {
  current('current', '現行（音符ライン）', 'パステルグラデと音符バー'),
  a('a', 'ガラスと歌詞', '透明感のある歌詞カプセル'),
  k3('k3', 'アンビエント K', 'Kotone の頭文字 K'),
  ytm('ytm', 'ミュージック（iOS 風）', '立体グロスとリング・再生マーク'),
  ytmFlat('ytm_flat', 'ミュージック（Android 風）', 'フラットな白枠とリング・再生マーク');

  const AppIconStyle(this.assetKey, this.label, this.description);

  final String assetKey;
  final String label;
  final String description;
}

/// アプリアイコンのカラーバリエーション。
enum AppIconColor {
  rose('ローズ'),
  sunset('サンセット'),
  amber('アンバー'),
  emerald('エメラルド'),
  ocean('オーシャン'),
  violet('バイオレット'),
  mono('モノクロ');

  const AppIconColor(this.label);

  final String label;
}

/// アプリアイコンの 1 バリエーション（5 デザイン × 7 色 = 35 種）。
class AppIconVariant {
  const AppIconVariant({required this.style, required this.color});

  final AppIconStyle style;
  final AppIconColor color;

  static const AppIconVariant defaultVariant = AppIconVariant(
    style: AppIconStyle.current,
    color: AppIconColor.rose,
  );

  static final List<AppIconVariant> all = List<AppIconVariant>.unmodifiable([
    for (final style in AppIconStyle.values)
      for (final color in AppIconColor.values)
        AppIconVariant(style: style, color: color),
  ]);

  static List<AppIconVariant> forStyle(AppIconStyle style) => [
    for (final color in AppIconColor.values)
      AppIconVariant(style: style, color: color),
  ];

  /// ネイティブ側（iOS Asset Catalog / Android alias マップ）と共通の識別子。
  String get id => 'kotone_${style.assetKey}_${color.name}';

  bool get isDefault =>
      style == AppIconStyle.current && color == AppIconColor.rose;

  /// ネイティブ API へ渡すアイコン名（既定アイコンは `null`）。
  String? get nativeIconName => isDefault ? null : id;

  /// 設定画面のプレビュー表示に使うアセットパス（背景つき）。
  String get previewAssetPath =>
      'assets/icons/previews/${style.assetKey}_${color.name}.png';

  /// アプリ内表示（ホーム・設定・About のバッジ）に使う、背景を
  /// 透過にしたアセットパス。ランチャー用アイコンとは別物。
  String get inAppAssetPath =>
      'assets/icons/in_app/${style.assetKey}_${color.name}.png';

  String get displayName => '${style.label} / ${color.label}';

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
  final String? errorMessage;

  AppIconState copyWith({
    AppIconVariant? currentVariant,
    bool? isSupported,
    bool? isApplying,
    String? errorMessage,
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

final appIconServiceProvider = Provider<AppIconService>(
  (ref) => const MethodChannelAppIconService(),
);

class AppIconNotifier extends Notifier<AppIconState> {
  static const String prefKey = 'app_icon_variant_v1';
  bool _hasUserSelected = false;

  @override
  AppIconState build() {
    unawaited(_loadInitial());
    return const AppIconState();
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
    } on PlatformException catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isApplying: false,
        errorMessage: e.message ?? 'アイコンの変更に失敗しました',
      );
      return false;
    } catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isApplying: false,
        errorMessage: 'アイコンの変更に失敗しました: $e',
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
