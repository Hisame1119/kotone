import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../l10n/app_locale_resolution.dart';

/// アプリの表示言語設定（システム追随＋実装済み言語）。
///
/// 宣言順がそのまま表示言語の選択ページの並びになる。言語追加時は
/// ARB・生成物・iOS対応言語宣言と合わせて、計画の並び位置へ enum 値を
/// 1つ足すだけで選択UI・保存・設定バックアップ検証へ載る。
/// 未実装言語の enum 値や保存キーを先に足さないこと
/// （選べても表示できない中間状態を作らない）。
///
/// [storageKey] は保存値であり、既存の `system` / `ja` / `en` は不変。
/// 追加分はロケール表記そのまま（例: `ko`、`zh`、`zh_Hant`）。
/// [nativeLabel] は自言語表記の固定ラベルで、表示中ロケールで訳し替えない。
/// 「システム」のラベルだけは表示中ロケールの ARB 文言を使うため null。
enum AppLocaleOption {
  system('system', null, null),
  ja('ja', Locale('ja'), '日本語'),
  en('en', Locale('en'), 'English'),
  ko('ko', Locale('ko'), '한국어'),
  zh('zh', Locale('zh'), '简体中文'),
  zhHant(
    'zh_Hant',
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    '繁體中文',
  ),
  es('es', Locale('es'), 'Español'),
  pt('pt', Locale('pt'), 'Português'),
  fr('fr', Locale('fr'), 'Français'),
  de('de', Locale('de'), 'Deutsch'),
  it('it', Locale('it'), 'Italiano'),
  ru('ru', Locale('ru'), 'Русский'),
  uk('uk', Locale('uk'), 'Українська'),
  ar('ar', Locale('ar'), 'العربية'),
  hi('hi', Locale('hi'), 'हिन्दी'),
  id('id', Locale('id'), 'Bahasa Indonesia'),
  th('th', Locale('th'), 'ไทย'),
  vi('vi', Locale('vi'), 'Tiếng Việt'),
  tr('tr', Locale('tr'), 'Türkçe');

  const AppLocaleOption(this.storageKey, this.locale, this.nativeLabel);

  final String storageKey;
  final Locale? locale;
  final String? nativeLabel;

  static const AppLocaleOption defaultOption = AppLocaleOption.system;

  /// 実際に表示へ使う解決済みロケールを返す。
  ///
  /// 明示選択時はそのロケールをそのまま返し、`system` の場合は
  /// OS の優先ロケール一覧を [resolveAppLocale] で解決する。
  /// 更新情報の日英選択など、表示言語そのものが必要な箇所は
  /// 言語コードではなくこの解決済みロケールで判定する。
  Locale effectiveLocale({
    required List<Locale> platformLocales,
    required Iterable<Locale> supportedLocales,
  }) {
    final explicit = locale;
    if (explicit != null) return explicit;
    return resolveAppLocale(platformLocales, supportedLocales);
  }

  /// 保存値から復元する。未知の値（旧バージョンへ戻した場合など）は
  /// system へフォールバックする。設定バックアップの取り込みは
  /// [tryParse] による厳格検証のため、未対応言語を含むバックアップは
  /// 旧バージョンでは全体が拒否される（読み込みとは別扱い）。
  static AppLocaleOption fromStorage(String? raw) {
    return tryParse(raw) ?? defaultOption;
  }

  static AppLocaleOption? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final option in values) {
      if (option.storageKey == raw) return option;
    }
    return null;
  }
}

class AppLocaleNotifier extends Notifier<AppLocaleOption> {
  static const String prefKey = 'general_app_locale_v1';

  bool _userModified = false;

  @override
  AppLocaleOption build() {
    unawaited(_load());
    return AppLocaleOption.defaultOption;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = AppLocaleOption.fromStorage(prefs.getString(prefKey));
      if (ref.mounted && !_userModified) {
        state = saved;
      }
    } catch (_) {
      // 読み込み失敗時は既定値（system）のまま継続する
    }
  }

  Future<void> reloadFromPrefs() async {
    _userModified = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ref.mounted) {
        state = AppLocaleOption.fromStorage(prefs.getString(prefKey));
      }
    } catch (_) {}
  }

  Future<void> setLocaleOption(AppLocaleOption option) async {
    _userModified = true;
    state = option;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, option.storageKey);
    } catch (_) {}
  }
}

final appLocaleProvider = NotifierProvider<AppLocaleNotifier, AppLocaleOption>(
  AppLocaleNotifier.new,
);
