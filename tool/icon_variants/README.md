# Kotone アプリアイコン素材（6 デザイン × 12 色 = 72 バリエーション）

アプリ本体の iOS 26 `.icon` バンドル / Android Adaptive Icons (`activity-alias`) / Flutter 透過プレビュー・アプリ内バッジ（完全型抜き `cutout` 版＋内側白塗り `white_inner` 版）・ブランディング画像を単一マスター定義から決定的に再生成するためのスクリプトと素材一式です。

## 構成

- `generate_variants.py`: 全 6 系統 × 12 色の正規パレット・Light / Dark / Tinted / Cutout / Dark-Mono-White SVG・iOS 26 `.icon` レイヤーバンドルの単一マスター定義
- `generate_all_icons.py`: `generate_variants.py` を読み込み、アプリ同梱の全アイコン資産および `ios/Runner.xcodeproj/project.pbxproj` を一括再生成する統合スクリプト
- `svg/<style>/<color>.svg`: `1024×1024` フラット正方形 SVG（72 個）
- `liquid_glass/kotone_<style>_<color>.icon/`: iOS 26 Liquid Glass（Icon Composer / Xcode 26）向けレイヤー分離 `.icon` バンドル（72 個）
- 出力先のアプリ同梱資産:
  - `ios/Runner/Icons/`: `AppIcon.icon`（既定: `ytm` + `sunset`）＋全 72 種の `kotone_<style>_<color>.icon/`（非デフォルト 71 種＋アップグレード互換 `kotone_ytm_sunset.icon`）を配置し、`project.pbxproj` の `Resources` および `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`（72 件）へ自動同期
  - `android/app/src/main/res/mipmap-{anydpi-v26,night-anydpi-v26,mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/`: 本家準拠の Light `#FFFFFF` / Dark `#141418` `<background>` を維持した Adaptive Icon（非 `mono` は単一の型抜き前景 PNG、ディスク系 `mono` のダーク時のみ白内抜き前景 PNG でコントラスト `>= 4.5:1`、Android 13+ Monochrome・レガシー PNG）
  - `assets/icons/previews/<style>_<color>.png`（72 枚、RGBA 背景透過・型抜き）
  - `assets/icons/in_app/<style>_<color>.png`（72 枚、RGBA 背景透過・型抜き）
  - `assets/icons/in_app_white/<style>_<color>.png`（72 枚、RGBA 外側透過・内側白塗り）
  - `assets/branding/app_icon.png`（RGBA 型抜き）・`assets/branding/app_icon_white.png`（RGBA 外側透過・内側白塗り）・`tool/icon-master.png`（RGBA 型抜き）

### デザイン（`<style>`・6 系統）
- `ytm`: **Candy（キャンディ、既定）** — 立体グロス・光沢と完全型抜きリング＆再生三角
- `ytm_ios`: **ミュージック（iOS 風）** — iOS 26 YouTube Music 偽装アイコン（実測比率 `r=392` = 76.6%、リング `r=232, stroke=28`、正三角形 `440,626 638,512 440,398`、単色ベース＋`system-light`/`system-dark` 背景・`glass: true`・`lighting: individual`・Light/Dark/Tinted 専用ライティング）
- `ytm_flat`: **ミュージック（Android 風）** — Android 向け YouTube Music 偽装アイコン（Material 52dp キーライン＋Light/Dark Adaptive 背景維持）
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
