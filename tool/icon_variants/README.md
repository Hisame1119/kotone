# Kotone アプリアイコン素材（4 デザイン × 7 色）

今後のアプリアイコン切り替え機能（iOS Alternate App Icons / Android `activity-alias`）や比較検討に使うためのマスター素材一式です。`tool/` 配下のみのため、現在のアプリビルドには含まれません。

## 構成

- `generate_variants.py`: 全素材およびプレビュー HTML を再生成するスクリプト
- `svg/<style>/<color>.svg`: `1024×1024` フルブリード正方形のフラット SVG（28 個。Android / Web / 従来 PNG 変換用）
- `liquid_glass/kotone_<style>_<color>.icon/`: iOS 26 Liquid Glass（Icon Composer / Xcode 26）対応の `.icon` バンドル（28 個）
  - 各バンドル内に `icon.json` と背景・前景を分離した透過レイヤー SVG（`Assets/*.svg`）を格納しています。

### デザイン（`<style>`）
- `a`: 案 A（ガラスと歌詞）
- `k3`: 案 K-3（アンビエント K。ダークモードは黒地＋テーマカラーのスイープ K）
- `current`: 現行アイコン（パステル斜めグラデ＋3 本バー＆八分音符）
- `ytm`: YouTube Music 風（外円・内円リング・再生三角の 3 グループ分離、カラーグロウ・立体ベベル対応）

### カラー（`<color>`）
`rose`（標準） / `sunset` / `amber` / `emerald` / `ocean` / `violet` / `mono`

## 再生成

```bash
python tool/icon_variants/generate_variants.py
```

実行すると `svg/`、`liquid_glass/` に加えて、確認用の `index.html` と `web_preview.html`（`https://kotone.hisameria.com/proposals/icons-variants.html` 向け）も出力されます。
