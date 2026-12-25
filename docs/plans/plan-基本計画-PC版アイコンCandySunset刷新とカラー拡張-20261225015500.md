# PC 版アプリアイコン Candy + Sunset 刷新・6 系統×12 色（72 種）拡張・Sunset アクセント統一 基本計画

- **対象 Issue**: #142（`Hisame1119/kotone`、PC 版同期・`Refs #142`）
- **ブランチ**: `feat/142-pc-candy-sunset-icons`
- **関連モバイル PR**: PR #160・PR #165（6 系統×12 色＝72 種、Candy + Sunset 既定、`ytm_ios` iOS 26 偽装比率）
- **作成日**: 2026-12-25

---

## 1. 目的と範囲

モバイル版（#142）で刷新したアプリアイコン体系および Sunset 基調を PC 版（`pc/`）へ統一する（`AGENTS.md` §2 に従い `lib/` とは別 PR とする）。

- **デフォルトアイコン統一**:
  - `pc/src/appicon.rs` の `CLASSIC`（`ALL[0]`）を `Style::Ytm`（Candy）＋ `sunset` に切り替え、#179 で導入済みの `pc/assets/icon/kotone.ico` を参照させる。これにより、実行ファイル埋め込みアイコン・インストーラ・ショートカット・ウィンドウ・タスクバー・トレイ・macOS Dock（`icon-macos.png`）・設定画面の既定アイコンをすべて Candy + Sunset に統一する。
  - 旧既定の `kotone_current_rose`（Classic / Note Line・Rose）は `Style::Current` 配下の選択可能バリアントとして維持し、`pc/assets/icon/icon.ico` をそのまま参照する（`pc/installer/verify_installer.py` の `kotone.ico != icon.ico` 検証も維持）。
  - 既存の保存値 `"kotone_ytm_sunset"` は `appicon::get` で `&ALL[0]`（`CLASSIC`）へ透過マップする。
- **6 系統×12 色＝72 種へ拡張**:
  - `Style::YtmIos`（Music (iOS Style)）を追加し、`Style::ALL` の表示順をモバイルと揃えて `[Ytm, YtmIos, YtmFlat, Current, A, K3]` とする。
  - 各系統のカラー順をモバイルと同じ 12 色（`sunset`, `rose`, `sakura`, `amber`, `lime`, `emerald`, `mint`, `ocean`, `indigo`, `violet`, `magenta`, `mono`）に揃える。
  - `pc/scripts/generate_app_icons.py` を追加し、`tool/icon_variants/generate_variants.py` を単一マスターとして 70 件の非既定 `.ico`・72 件の Discord バッジ（`pc/site/badge/*.png`）・`pc/assets/branding/app_icon.png`・`kotone.ico`/`kotone.png`/インストーラ画像を決定論的に再生成する。
  - `pc/installer/generate_assets.py` に `G >= 1, B >= 1` クランプ（`clamp_gb_min_1`）を追加し、Windows タスクバーの黒欠け防止テスト（`the_red_icons_have_no_zero_green_or_blue`）を `kotone.ico` 含む全生成アイコンで満たす。
  - `pc/assets/icon/icon-macos.png` を `regenerate_the_bundle_icon` テストで Candy + Sunset ベースへ再生成する。
- **UI・多言語・テーマアクセント**:
  - `pc/src/ui/pages.rs` の `app_icons` グリッド列数を 12 色で整う `6 / 4 / 2` 列へ調整する。
  - `pc/locales/en-US/settings.ftl` および `pc/locales/ja-JP/settings.ftl` の系統名（Candy / キャンディ、Music (iOS Style) / ミュージック（iOS 風）、Classic (Note Line) / クラシック（音符ライン））と新規 5 色（Sakura / Lime / Mint / Indigo / Magenta）を更新・追加する。
  - `pc/assets/themes/presets/kotone.json` の `"accent"` を `"#ff4f79"` からモバイル版 Sunset ダークアクセントと同一の `"#ff6b35"` へ変更する（`theme::RED` はエラー・高評価ハート用途のため維持）。

---

## 2. 受け入れ基準

- **A1**: `pc/src/appicon.rs` が 6 系統×12 色＝72 種（`ALL.len() == 72`）を持ち、`ALL[0]`（`CLASSIC`）が Candy + Sunset（`kotone.ico` / `classic.png`）、`"kotone_ytm_sunset"` が `CLASSIC` へ解決され、`"kotone_current_rose"` が `Style::Current` として選択可能であること。
- **A2**: 全 72 種の `.ico`（16/20/24/32/48 BMP+1-bit mask、64/128/256 PNG）および `pc/site/badge/*.png`（128px RGBA）・`pc/assets/icon/icon-macos.png` が `cargo test --manifest-path pc/Cargo.toml --locked`（`appicon`・`discord` 全テスト含む）を通過し、`G >= 1, B >= 1` 制約と Dock 幅整合を満たすこと。
- **A3**: `python pc/installer/verify_installer.py` が合格すること（`kotone.ico != icon.ico`・20 言語・全画像形式検証）。
- **A4**: `pc/assets/themes/presets/kotone.json` の `"accent"` が `"#ff6b35"` であり、変更 Rust ファイルに `-D warnings` 警告がないこと。
- **A5**: `pc/scripts/generate_app_icons.py` を `main` の `tool/icon_variants/generate_variants.py` から再実行して決定論的に再現でき、`lib/` や `tool/` を本 PR に混在させないこと。
- **A6（実画面確認・残件）**: Windows 実機で設定›アプリアイコンの 6 系統×12 色表示・切替（ウィンドウ・タスクバー・トレイ・ショートカット）および Sunset アクセント表示を目視確認すること。

---

## 3. 対象範囲外

- モバイル版（`lib/` / `ios/` / `android/` / `tool/`）の変更
- `pc/src/theme.rs` の `RED` 定数および `pc/assets/branding/wordmark.png` の変更
- stable 昇格・タグ作成・GitHub Release 発行
