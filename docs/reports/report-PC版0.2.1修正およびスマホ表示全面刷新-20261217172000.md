# PC版 0.2.1 修正およびスマホ表示（Compact）全面刷新 実施報告

- 作成日: 2026-12-17
- 対象ブランチ: `feat/pc-0.2.1`（チェックポイント `fe4ec1a` 上の差分）
- 参照計画書: [plan-詳細計画-PC版0.2.1修正およびスマホ表示全面刷新-20261217150000.md](../plans/plan-詳細計画-PC版0.2.1修正およびスマホ表示全面刷新-20261217150000.md)

## 1. 実施概要

一次実装のチェックポイント（`fe4ec1a`）をベースに、デスクトップ表示のミニプレイヤー統一・段階的レスポンシブ余白・タイトルバー縦統一・ドラッグハンドル非干渉化に加え、Compact（スマホ表示）モードをスマホ版（`lib/`）の UX・遷移仕様へ忠実に準拠させて全面刷新しました。

## 2. 主な変更内容

### Phase 1: デスクトップ表示・タイトルバー・ハンドル統一
- **メインプレイヤー内ミニプレイヤーの完全流用化** (`pc/src/ui/shell.rs`, `pc/src/ui/nowplaying.rs`)
  - `BarMode::{Full, NpOverlay}` と `player_bar_mode` を導入し、メインプレイヤー下部に表示されるミニプレイヤーを通常ミニプレイヤーと同一コードで描画（サムネイル・タイトルのみ除外、`bar_swipe` 非呼出）。
  - Compact（スマホ表示）では `keep_mini_in_np` が ON でもデスクトップ用ミニプレイヤーを出さないガードを適用。
- **段階的レスポンシブ余白** (`pc/src/ui/shell.rs`)
  - `responsive_floating_rect` を `t.powf(1.35)` の滑らかな補間へ刷新。FHD（1920pt）で展開サイドバー右端に揃えつつ、幅が狭まるにつれ外側余白を徐々に `bar_margin[0]` まで縮小。
- **タイトルバー縦サイズの 56pt 統一** (`pc/src/ui/titlebar.rs`, `pc/src/ui/mod.rs`, `pc/src/ui/nowplaying.rs`)
  - Compact 時の 32pt 縮小分岐を廃止し、PC 表示・スマホ表示ともに `titlebar::HEIGHT`（56pt）で統一。
- **ドラッグハンドル非干渉化とクリック閉じ** (`pc/src/ui/nowplaying.rs`, `pc/src/ui/np_gesture.rs`)
  - デスクトップ NP のドラッグハンドルを左ペインのサムネイル上部中央（`left_pane.center().x`）へ配置し、右ペイン（歌詞・キュー）との干渉を解消。
  - `np-handle-rect` を避けて `titlebar::drag_area` を左右分割し、ハンドル押下の `<6pt` クリックで Now Playing を閉じる動作（`handle_clicked`）を実装。極狭幅（360px）ではハンドルをタイトルバー直下へ退避させ `⋮` との接触を防止。

### Phase 2: スマホ表示（Compact）メインプレイヤー＆キューシート刷新
- **ボタン再配置・全画面ボタン廃止** (`pc/src/ui/nowplaying.rs`)
  - ノッチ版・通常ヘッダー・歌詞ステージの 3 箇所すべてから全画面表示ボタンを削除。
  - タイトル行右側を `[プレイリスト追加][ダウンロード][高評価]`（`COMPACT_RIGHT_ICONS_W = 112.0`）へ再配置し、中央ツール行を `[歌詞][次の曲][関連]` の 3 アイコンへ整理（共有は `⋯` ボトムシートへ集約）。
- **文字縮小＆日本語「ー」折り返し重なりの根治** (`pc/src/ui/nowplaying.rs`)
  - `compact_type_scale` により 360×480 まで文字サイズを段階縮小。
  - `controls_w` と `title_max_w` を単一情報源化し、実測した `title_g.size().y` / `sub_g.size().y` を `compact_player_layout` へ渡す構造へ刷新。Compact ではアイドル時のタイトル拡幅を無効化（`allow_title_widen = false`）。
- **下部「次の曲」ピークバー・3 段階キューシート・イマーシブ歌詞** (`pc/src/ui/nowplaying.rs`, `pc/src/ui/widgets.rs`)
  - 最下部にドラッグハンドル＋「次の曲」（`tr!("ui-up-next")`）を配置。
  - 連続バネ `SheetSpring`（Peek `0.0` / Half `0.5` / Full `1.0`）と `compact_half_stage_geom` を導入。Half ステージ上部画像は `paint_cover_fill_rounded` でアスペクト比を維持しつつタイトルバー領域まで貫通・上部フェードアウトさせ、シークバーをサムネイル下縁（`morph_art.bottom()`）に画面比率非依存で吸着。
  - シート上部タブを左寄せアイコン `[🎤][≡][✨]` 化（`🎤` を左端配置）。コメントは `⋯` シートから呼び出し可能に維持。

### Phase 3: スマホ表示シェル・タイトルバー・ボトムナビ・設定シート
- **モバイルタイトルバー＆ 2 段フォールバック** (`pc/src/ui/shell.rs`, `pc/src/ui/mod.rs`)
  - 左上に Kotone アイコン＋ロゴ（サブ画面では戻る `<`）、右側に `[🔍][👤]`（設定はアカウントシート内へ集約）。極狭幅では右アイコンから順に 2 段目右寄せへ退避し、`compact_topbar_extra_h_for` で同一フレーム内に余白を反映。スクロール時はすりガラス背景をフェードインして本文の文字透けを防止。
- **スクロール連動折りたたみボトムナビ＆横並びミニバー** (`pc/src/ui/shell.rs`, `pc/src/ui/mod.rs`, `pc/src/ui/pages.rs`)
  - `[ホーム][検索][ライブラリ]` の 3 タブ＋スライドピルを実装。下スクロールで左端 `58×58` 円形ボタンへ縮小し、ミニプレイヤーが同段横並び（`Next` 非表示）へ滑らかに遷移。サブ画面は初期折りたたみ、タップ・上端オーバースクロールで再展開。
  - ミニバー上スワイプで `NpTransitionState` によるリアルタイム指追従遷移を実装。
- **設定シート全高化** (`pc/src/ui/pages.rs`, `pc/src/ui/mod.rs`)
  - Compact 時は `under_bar = 0.0`・`compact_full_height = true` として画面最下部まで見切れなく描画。スクリムは 56pt タイトルバー下から開始し、上部ハンドルの下ドラッグで閉じられるよう実装。

### Phase 4: モバイル各ページ＆共通すりガラスボトムシート
- **ホーム画面の疑似スワイプ・非折り返しタグ・3×3 タイル・オーバースクロール更新** (`pc/src/ui/pages.rs`, `pc/src/ui/widgets.rs`)
  - タグチップを `h_scroll_touch` で単一行横スクロール化。ホーム・検索のクリック用 `<` `>` スクロール矢印を非表示化。
  - ページ縦疑似スワイプ（8pt デッドゾーン・`|dy| >= |dx| * 1.2` 軸ロック・慣性コースト・入れ子横スワイプとの排他連携）と、先頭からの生距離 `>= 64pt` 引き下げによる Pull-to-refresh（`app.refresh()`）を実装。
  - スピードダイアルをスマホ版同様の 3×3 正方形タイル（最大 3 ページ・26 曲＋シャッフルタイル・ドットインジケータ・水平スワイプ切替）へ刷新。
- **検索タブ・ライブラリ（タイル/リスト切替）・コレクション貫通ヒーロー** (`pc/src/ui/pages.rs`, `pc/src/ui/settings_file.rs`)
  - 検索アイコンから `Page::Search` へ遷移しページ内検索バーに自動フォーカス（空クエリ時は履歴＋探索を表示）。
  - ライブラリにタイル／リスト表示切替（`library_grid_view` 永続化）を追加し、両表示で縦型 `⋮` を維持。
  - コレクション／アーティスト画面のヒーロー画像を `paint_cover_fill_rounded` で非引き延ばし・タイトルバー貫通＋上部フェードアウトへ改修。
- **全詳細メニューのすりガラスボトムシート化** (`pc/src/ui/mobile_sheet.rs`, `pc/src/ui/widgets.rs`)
  - 新規モジュール `mobile_sheet.rs` を実装し、曲・コレクション・アーティスト・アカウント・NP `⋯` の詳細ボタンすべてをすりガラスボトムシート（下ドラッグ閉じ対応）へ統一。

## 3. 検証証跡

| 項目 | 実行コマンド / 手順 | 結果 | 実施担当 |
| :--- | :--- | :--- | :--- |
| 計画監査 | 承認済み計画書の独立監査（1回目 REVISE → 2回目 REVISE → 3回目 APPROVE） | `VERDICT: APPROVE` | 監査役 |
| 静的解析 | `cargo clippy --manifest-path pc/Cargo.toml --offline --all-targets -- -D warnings` | 合格（警告 0・エラー 0） | 実装 |
| 単体テスト | `cargo test --manifest-path pc/Cargo.toml --offline` | 合格（1,457 passed / 0 failed / 50 ignored） | 実装 |
| デバッグビルド | `cargo build --manifest-path pc/Cargo.toml --offline` | 合格（`pc/target/debug/kotone.exe` 生成） | 実装 |
| 不変制約確認 | `git diff 1919fa1 -- pc/src/ui/bar_swipe.rs` | 合格（差分なし） | 実装・監査役 |
| 実画面目視確認 | `YTM_BACKGROUND=1`＋`YTM_SCRIPT` で 11 画面（`1600×900` / `440×840` / `360×480`）を `docs/verifications/shots/` に撮影し全枚確認 | 合格（スクロール時ヘッダー文字透け・360px NP ハンドル干渉を検出・修正後に再撮影し解消確認） | 実装 |
| 最終差分監査 | 1回目監査（`VERDICT: REVISE`・指摘 7 件）→ 全 7 件修正・再テスト → 再監査 | `VERDICT: APPROVE` | 監査役 |

## 4. 変更ファイル一覧

- `pc/src/ui/mobile_sheet.rs`（新規）
- `pc/src/ui/mod.rs`
- `pc/src/ui/nowplaying.rs`
- `pc/src/ui/np_gesture.rs`
- `pc/src/ui/pages.rs`
- `pc/src/ui/settings_file.rs`
- `pc/src/ui/shell.rs`
- `pc/src/ui/titlebar.rs`
- `pc/src/ui/widgets.rs`

## 5. 実機・ユーザー手元での要確認事項

- マウス／タッチパッド実操作による連続疑似スワイプの感触（縦スクロール慣性、横棚／チップ／3×3 スピードダイアルの軸ロック、ミニバー上スワイプの指追従、キューシート 3 段階スナップ、Pull-to-refresh の引き心地）
- 実ウィンドウでの FHD 最大化〜最小幅（360pt）の動的リサイズ時のミニバー余白変化とスマホ表示切替タイミング
- ログイン済み環境でのスピードダイアル 3×3 ページ切替、ライブラリ タイル/リスト切替永続化、BetterLyrics 投票ボタン動作
