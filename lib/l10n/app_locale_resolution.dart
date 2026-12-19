import 'dart:ui' show Locale;

/// 対応ロケール一覧に対して OS の優先ロケール一覧を解決する。
///
/// 解決規則（段階K2aで確定）:
///
/// 1. 優先ロケールを先頭から順に評価し、最初に解決できたものを採用する。
///    第1希望が未対応でも第2希望が対応言語ならそちらを使う。
/// 2. 対応ロケールと完全一致（言語＋文字体系）するものはそのまま返す。
///    アプリ内で明示選択したロケールはこの経路で素通しになる。
/// 3. 中国語は文字体系を地域より優先する。`Hant` は繁体、`Hans` は簡体。
///    文字体系が無い場合は地域で振り分け、TW / HK / MO は繁体、
///    CN / SG / MY とその他の地域・地域なしは簡体とする。
///    簡体は基底ロケール `zh`、繁体は `zh_Hant` として実装する
///    （gen_l10n の制約と二重管理回避のため `zh_Hans` は作らない）。
///    該当する文字体系が未実装の場合はもう一方の文字体系へ解決せず、
///    解決失敗として次の優先ロケールへ進む（簡体だけ実装済みの状態で
///    繁体希望が簡体表示になる、といった部分実装時の取り違えを防ぐ）。
/// 4. その他の言語は言語コード一致で解決する（es-MX → es、pt-BR → pt 等）。
///    インドネシア語の旧コード `in` は `id` として扱う。
/// 5. どれも解決できなければ英語（対応一覧に英語が無い場合は先頭）を返す。
///
/// 解決対象は [supportedLocales] に含まれる実装済みロケールだけとし、
/// 未実装言語は対応言語として解決しない。言語追加時は対応一覧
/// （ARB・enum・iOS宣言）へ足すだけでこの関数の変更は不要。
Locale resolveAppLocale(
  List<Locale>? preferredLocales,
  Iterable<Locale> supportedLocales,
) {
  final supported = supportedLocales.toList(growable: false);
  if (supported.isEmpty) {
    return const Locale('en');
  }
  for (final preferred in preferredLocales ?? const <Locale>[]) {
    final resolved = _tryResolve(preferred, supported);
    if (resolved != null) return resolved;
  }
  for (final locale in supported) {
    if (locale.languageCode == 'en') return locale;
  }
  return supported.first;
}

Locale? _tryResolve(Locale preferred, List<Locale> supported) {
  // 完全一致（言語＋文字体系＋地域）。明示選択の素通しもここで成立する。
  // 地域まで見るのは、zh-TW を基底の zh と一致させず繁体へ振り分けるため。
  for (final locale in supported) {
    if (locale.languageCode == preferred.languageCode &&
        locale.scriptCode == preferred.scriptCode &&
        locale.countryCode == preferred.countryCode) {
      return locale;
    }
  }

  if (preferred.languageCode == 'zh') {
    return _resolveChinese(preferred, supported);
  }

  // 言語コード一致。旧コード in は id として扱う。
  final languageCode = preferred.languageCode == 'in'
      ? 'id'
      : preferred.languageCode;
  for (final locale in supported) {
    if (locale.languageCode == languageCode && locale.scriptCode == null) {
      return locale;
    }
  }
  return null;
}

Locale? _resolveChinese(Locale preferred, List<Locale> supported) {
  Locale? simplified;
  Locale? traditional;
  for (final locale in supported) {
    if (locale.languageCode != 'zh') continue;
    if (locale.scriptCode == 'Hant') {
      traditional = locale;
    } else if (locale.scriptCode == null || locale.scriptCode == 'Hans') {
      simplified = locale;
    }
  }
  // 文字体系が地域より優先する（zh-Hans-TW → 簡体、zh-Hant-CN → 繁体）。
  // 文字体系が無い場合は地域で振り分ける。
  const traditionalRegions = {'TW', 'HK', 'MO'};
  final wantsTraditional = switch (preferred.scriptCode) {
    'Hant' => true,
    'Hans' => false,
    _ => traditionalRegions.contains(preferred.countryCode),
  };
  // 該当文字体系が未実装なら解決失敗とし、次の優先ロケールへ進む。
  // もう一方の文字体系で代用しない。
  return wantsTraditional ? traditional : simplified;
}

/// iOS の `CFBundleLocalizations` へ宣言する表記へ変換する。
///
/// 中国語だけ文字体系を明示し、簡体は `zh-Hans`、繁体は `zh-Hant` とする。
/// 他の言語は言語コードそのまま。宣言内容と実装ロケールの対応は
/// Info.plist を読むテストで固定する。
String iosLocalizationName(Locale locale) {
  if (locale.languageCode == 'zh') {
    return locale.scriptCode == 'Hant' ? 'zh-Hant' : 'zh-Hans';
  }
  return locale.languageCode;
}
