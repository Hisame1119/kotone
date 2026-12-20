import 'package:intl/intl.dart';

/// 表示ロケールに合わせた日付・数値整形。
///
/// [localeName] には解決済みロケール名（`AppLocalizations.localeName`）を渡す。
/// 再生時間の `mm:ss` 表記は全言語で固定のため、ここでは扱わない。

/// 整数をロケールの桁区切りで整形する。
String formatLocaleInt(String localeName, int value) =>
    NumberFormat.decimalPattern(localeName).format(value);

/// 小数をロケールの小数点で整形する（末尾のゼロは [fractionDigits] 桁まで残す）。
String formatLocaleDecimal(
  String localeName,
  double value, {
  required int fractionDigits,
}) {
  return NumberFormat.decimalPatternDigits(
    locale: localeName,
    decimalDigits: fractionDigits,
  ).format(value);
}

/// 割合（0.0〜1.0）をロケールのパーセント表記で整形する。
String formatLocalePercent(String localeName, double fraction) {
  final format = NumberFormat.percentPattern(localeName)
    ..maximumFractionDigits = 0;
  return format.format(fraction);
}

/// 日付をロケールの年月日表記で整形する。
String formatLocaleDate(String localeName, DateTime dateTime) =>
    DateFormat.yMMMd(localeName).format(dateTime.toLocal());
