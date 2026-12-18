// スクラブバーの位置・比率・シーク先の換算を一か所に集める。
//
// メインプレイヤーのスクラブ、上部ミニバーの細いバー、下部ミニプレイヤーの
// 進捗表示で同じ計算を使う（シークの計算を二重に書かない）。

/// 再生位置（ms）を 0..1 の比率にする。長さが不明なら 0。
double scrubRatioForPosition({
  required int positionMs,
  required int durationMs,
}) {
  if (durationMs <= 0) return 0.0;
  return (positionMs / durationMs).clamp(0.0, 1.0);
}

/// 0..1 の比率をシーク先（ms）にする。長さが不明なら 0。
int scrubSeekMsForRatio(double ratio, int durationMs) {
  if (durationMs <= 0) return 0;
  return (ratio.clamp(0.0, 1.0) * durationMs).round();
}

/// バー内のローカル x 座標を 0..1 の比率にする。
///
/// [inset] は左右の余白（バーの描画が始まる位置）で、余白の外側を
/// 触っても端に張り付く。
double scrubRatioForLocalX({
  required double localX,
  required double width,
  double inset = 0.0,
}) {
  final trackWidth = width - inset * 2;
  if (trackWidth <= 0) return 0.0;
  return ((localX - inset) / trackWidth).clamp(0.0, 1.0);
}
