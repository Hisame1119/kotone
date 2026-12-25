/// Formats a track like count into a compact language-independent display
/// string (`K`, `M`, `B`, `T` suffixes; never locale-specific units).
///
/// Rules:
/// - `null` or `<= 0`: returns `null` (hidden; show heart alone).
/// - `< 1000`: plain integer (e.g. `1`, `999`).
/// - `>= 1000`: one decimal place with `.0` stripped (`1000` -> `'1K'`,
///   `1050` -> `'1.1K'`), rounded half up with carry across tiers
///   (`999,999` -> `'1M'`, `999,999,999,999` -> `'1T'`).
String? formatCompactLikeCount(int? count) {
  if (count == null || count <= 0) return null;
  if (count < 1000) return '$count';

  const suffixes = ['K', 'M', 'B', 'T'];
  const units = [1000, 1000000, 1000000000, 1000000000000];
  const tenthSteps = [100, 100000, 100000000, 100000000000];

  var tier = 0;
  for (var i = units.length - 1; i >= 0; i--) {
    if (count >= units[i]) {
      tier = i;
      break;
    }
  }

  final step = tenthSteps[tier];
  var tenths = (count + (step ~/ 2)) ~/ step;
  if (tenths >= 10000 && tier < suffixes.length - 1) {
    tier++;
    tenths = 10;
  }

  final whole = tenths ~/ 10;
  final frac = tenths % 10;
  final suffix = suffixes[tier];
  return frac == 0 ? '$whole$suffix' : '$whole.$frac$suffix';
}
