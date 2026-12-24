# Kotone アプリアイコン素材（6 デザイン × 12 色 = 72 バリエーション）

アプリ本体の iOS Alternate App Icons / Android Adaptive Icons (`activity-alias`) / Flutter プレビュー・アプリ内バッジ・ブランディング画像を単一マスター定義から決定的に再生成するためのスクリプトと素材一式です。

## 構成

- `generate_variants.py`: 全 6 系統 × 12 色の正規パレット・Light / Dark / Tinted SVG・iOS 26 `.icon` レイヤーバンドルの単一マスター定義
- `generate_all_icons.py`: `generate_variants.py` を読み込み、アプリに同梱される全アイコン資産を一括再生成する統合スクリプト
- `svg/<style>/<color>.svg`: `1024×1024` フラット正方形 SVG（72 個）
- `liquid_glass/kotone_<style>_<color>.icon/`: iOS 26 Liquid Glass（Icon Composer / Xcode 26）向けレイヤー分離 `.icon` バンドル（72 個）
- 出力先のアプリ同梱資産:
  - `ios/Runner/Assets.xcassets/AppIcon.appiconset/`（既定: `ytm` + `sunset`）＋全 72 種の `kotone_<style>_<color>.appiconset/`（非デフォルト 71 種＋アップグレード互換 `kotone_ytm_sunset`）
  - `android/app/src/main/res/mipmap-{anydpi-v26,night-anydpi-v26,mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/`（Adaptive Icon 日中／夜間・Android 13+ Monochrome・レガシー PNG）
  - `assets/icons/previews/<style>_<color>.png`（72 枚）
  - `assets/icons/in_app/<style>_<color>.png`（72 枚、背景透過）
  - `assets/branding/app_icon.png`・`tool/icon-master.png`

### デザイン（`<style>`・6 系統）
- `ytm`: **Candy（キャンディ、既定）** — 立体グロス・カラーグロウとリング・再生マーク（Clear/Tinted も白ディスク＋黒抜き極性で Candy 光沢を維持）
- `ytm_ios`: **ミュージック（iOS 風）** — Apple 1024 グリッド比率（`r=390` = 76.2%）の純粋なフラット／レイヤー構造（焼き込み 3D ベベルなし）
- `ytm_flat`: **ミュージック（Android 風）** — iOS は Apple グリッド比率、Android は Material 52dp キーライン準拠のフラットディスク
- `current`: **クラシック（音符ライン）** — 旧デフォルト（パステル斜めグラデ＋3 本バー＆八分音符）
- `a`: **ガラスと歌詞** — アンビエント背景＋透過歌詞カプセル
- `k3`: **アンビエント K** — Kotone の頭文字 K

### カラー（`<color>`・12 色）
`sunset`（既定） / `rose` / `sakura` / `amber` / `lime` / `emerald` / `mint` / `ocean` / `indigo` / `violet` / `magenta` / `mono`

## 再生成

```bash
uv run --with pillow --with resvg-py --with numpy python tool/icon_variants/generate_all_icons.py
```

クリーンなツリーで再実行すると `git diff` は空になります（決定的生成）。
