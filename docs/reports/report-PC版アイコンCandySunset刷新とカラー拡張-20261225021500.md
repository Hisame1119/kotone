# PC 版アプリアイコン Candy + Sunset 刷新・6 系統×12 色（72 種）拡張・Sunset アクセント統一 実施報告

- **対象 Issue**: #142（`Hisame1119/kotone`、PC 版同期・`Refs #142`）
- **ブランチ**: `feat/142-pc-candy-sunset-icons`
- **関連計画**: [docs/plans/plan-基本計画-PC版アイコンCandySunset刷新とカラー拡張-20261225015500.md](../plans/plan-基本計画-PC版アイコンCandySunset刷新とカラー拡張-20261225015500.md)
- **状態**: **要確認**（Windows 実機での 6 系統×12 色切替・タスクバー／トレイ／ショートカット・Sunset アクセントの目視確認が残件のため）
- **作成日**: 2026-12-25

---

## 1. 変更概要

モバイル版（#142・PR #160 / #165）のアイコン体系および Sunset 基調を PC 版（`pc/`）へ統一した。

1. **既定アイコンを Candy + Sunset に統一（`pc/src/appicon.rs`）**:
   - `CLASSIC`（`ALL[0]`）を `Style::Ytm`（Candy）＋ Sunset に変更し、実行ファイル・インストーラと同一の `pc/assets/icon/kotone.ico` および `pc/site/badge/classic.png` を参照するよう統一した。
   - 旧既定の Classic（Note Line）Rose は `Style::Current` 配下の `kotone_current_rose` として維持し、`pc/assets/icon/icon.ico` を参照させることで `pc/installer/verify_installer.py` の旧アイコン区別検証もそのまま維持した。
   - 既存保存値 `"kotone_ytm_sunset"` は `appicon::get` で `&ALL[0]`（`CLASSIC`）へ透過マップするよう変更し、旧 `kotone_ytm_sunset.{ico,png}` を削除した。
2. **6 系統×12 色＝72 種へ拡張（`pc/src/appicon.rs`・`pc/scripts/generate_app_icons.py`・`pc/installer/generate_assets.py`）**:
   - `Style::YtmIos`（Music (iOS Style)）を追加し、`Style::ALL` の並びをモバイルと揃えて `[Ytm, YtmIos, YtmFlat, Current, A, K3]`、各系統のカラー順を 12 色（`sunset`, `rose`, `sakura`, `amber`, `lime`, `emerald`, `mint`, `ocean`, `indigo`, `violet`, `magenta`, `mono`）へ拡張した。
   - `pc/installer/generate_assets.py` に `clamp_gb_min_1`（全ピクセルで `G >= 1, B >= 1` を保証）を追加し、Windows タスクバーの黒欠け防止条件を `kotone.ico`・`kotone.png` および全バリアント ICO へ適用した。
   - `pc/scripts/generate_app_icons.py` を新設し、`tool/icon_variants/generate_variants.py` から全 70 件の非既定 `.ico`・72 件の Discord バッジ（`pc/site/badge/*.png`）・`pc/assets/branding/app_icon.png`・`kotone.ico`/`kotone.png`/インストーラ画像を決定論的に再生成した。
   - `pc/assets/icon/icon-macos.png` を `regenerate_the_bundle_icon` で Candy + Sunset ベースへ再生成した。
3. **UI・ロケール・Sunset テーマアクセント統一**:
   - `pc/src/ui/pages.rs` の `app_icons` グリッドを 12 色で整う `6 / 4 / 2` 列へ更新した。
   - `pc/locales/en-US/settings.ftl`・`pc/locales/ja-JP/settings.ftl` の系統名（Candy / キャンディ、Music (iOS Style) / ミュージック（iOS 風）、Classic (Note Line) / クラシック（音符ライン））および新規 5 色（Sakura / Lime / Mint / Indigo / Magenta）を更新・追加した。
   - `pc/assets/themes/presets/kotone.json` の `"accent"` を `"#ff4f79"` から `"#ff6b35"`（Sunset）へ変更した（`theme::RED` はエラー・高評価ハート用途のため維持）。

---

## 2. 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A1 | 6 系統×12 色＝72 種、`CLASSIC` = Candy+Sunset、`kotone_ytm_sunset` 互換、`kotone_current_rose` 選択可能 | `pc/src/appicon.rs` 単体テスト | PASS | `cargo test --manifest-path pc/Cargo.toml --locked`：`picks_the_smallest_entry_that_fits` ほか全 1567 件 PASS（0 failed） |
| A2 | 全 72 種 ICO（BMP+mask / PNG）・`G>=1, B>=1`・Discord バッジ 72 件・`icon-macos.png` 一致 | `appicon::tests::*`・`discord::tests::every_app_icon_has_its_badge_on_the_website` | PASS | 全件 PASS（`the_red_icons_have_no_zero_green_or_blue`・`the_bundle_icon_is_the_classic_icon_inset_for_the_dock`・`classic_and_the_others_are_about_as_wide_in_the_dock` 含む） |
| A3 | インストーラ・パッケージ整合性（`kotone.ico != icon.ico`・20 言語・画像形式） | `python pc/installer/verify_installer.py` | PASS | `Installer and packaging checks passed (20 languages).` |
| A4 | `kotone.json` アクセント `#ff6b35`・変更ファイル警告ゼロ | `RUSTFLAGS="-D warnings" cargo check --manifest-path pc/Cargo.toml --locked --all-targets` | PASS | 変更ファイル（`appicon.rs` / `pages.rs`）警告 0 件（既存の `src/lyrics.rs` `QrcLine` 10 件のみ） |
| A5 | `main` の `tool/icon_variants` から決定論的に再生成・`lib/`/`tool/` 非混在 | `generate_app_icons.py` 再実行＋`git diff` 確認 | PASS | 変更範囲は `pc/` と `docs/` のみ |
| A6 | Windows 実機での設定画面・切替・タスクバー／トレイ／ショートカット・Sunset アクセント目視確認 | 実機確認 | 未検証（残件） | 下記「実機確認 残件」へ記録 |

---

## 3. 実機確認 残件（要確認）

- [ ] **Windows 実機**: 設定 › アプリアイコンに 6 系統×12 色（72 種）が整列表示され、既定（Candy / Sunset）および `Music (iOS Style)` を含む他バリアントへ切り替えてウィンドウ・タスクバー・トレイ・ショートカットが正しく反映されること（小サイズで黒欠けが出ないこと）
- [ ] **Windows 実機**: 既定テーマ（Kotone）のアクセントカラーが Sunset（`#ff6b35`）として表示されること

---

## 4. 監査記録

- **PR 差分監査**: PR 作成後に独立レビュアー（中程度推論）へ依頼し、PR 上に記録予定

---

## 5. ロールバック手順

本 PR のマージコミットを `git revert` することで、従来の 5 系統×7 色・Rose アクセント状態へ安全に復元できる。
