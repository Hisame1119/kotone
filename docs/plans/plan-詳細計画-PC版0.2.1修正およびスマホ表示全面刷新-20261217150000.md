# 詳細計画: PC版 0.2.1 修正およびスマホ表示（Compact）全面刷新（最終改訂版）

- 作成日: 2026-12-17 15:00（計画監査 1・2 回目の指摘を全反映: 2026-12-17 15:30）
- 対象リポジトリ: `ytm-lyrics-ios-pc`（ブランチ `feat/pc-0.2.1`、ベースライン `HEAD = 1919fa1`＋未コミット一次実装差分）
- 目的:
  1. 一次実装で残った 14 項目との乖離（ミニプレイヤー統一、段階的レスポンシブ余白・簡略化、ドラッグハンドル非干渉、指追従・画面遷移アニメーション等）を解消する。
  2. PC 版の**スマホ表示（`ResponsiveTier::Compact`）**を、現行**スマホ版（Flutter `lib/`）**のコードと UX に基づいて全面刷新し、デバッグ版で報告された全不具合・UX 課題を解消する。
- 用語定義:
  - **スマホ版**: 本リポジトリの Flutter モバイルアプリ（`lib/`）
  - **スマホ表示**: PC 版 Rust/egui アプリ（`pc/`）において幅が閾値を下回った際に切り替わる `ResponsiveTier::Compact` モード
  - **PC 表示**: `ResponsiveTier::Medium` / `ResponsiveTier::Wide` のデスクトップ表示モード

---

## 0. ロールバック方針（チェックポイント）

- Phase 1 着手前に、現在の未コミット一次実装差分（変更 15 ファイル＋新規追跡対象 `pc/src/unison.rs`、※グローバル除外済みの `docs/` は対象外）をブランチ `feat/pc-0.2.1` 上にローカルチェックポイントとしてコミットする（メッセージ: `checkpoint: pc 0.2.1 round-1 before responsive overhaul`）。
- 既存保護対象 `pc/src/ui/bar_swipe.rs` は本計画でも一切変更しない（完了時に `git diff 1919fa1 -- pc/src/ui/bar_swipe.rs` が空であることを検証する）。

---

## 1. スマホ版（`lib/`）コード解析から抽出した設計基準

| 対象 | スマホ版参照元（`lib/`） | 採用する定数・UX 仕様 |
| :--- | :--- | :--- |
| 折りたたみボトムナビ＆ミニプレイヤー横並び | `lib/app/nav_bar_scroll_tracker.dart:11-133`, `lib/app/floating_glass_nav_bar.dart:75-175`, `lib/features/player/presentation/providers/player_overlay_provider.dart:14-88`, `lib/features/player/presentation/widgets/player_overlay_host.dart:50-83, 313-449`, `lib/features/player/presentation/widgets/mini_player.dart:310-328` | `SIDE_MARGIN = 14.0`, `MAX_W = 520.0`, `NAV_H = 58.0`, `MINI_H = 58.0`, `BOTTOM_MARGIN = 10.0`, `V_GAP = 8.0`, `H_GAP = 10.0`。下スクロール積算 `>= 28pt` かつ `scroll_y > 36pt` でタブバーが左端 `58×58` 正円へ丸まり、ミニプレイヤーが下段（`bottom: 10pt`, `group_left + 68.0`）へ降りて横並び（折りたたみ中は「次へ」非表示）。丸ボタンタップ／上端オーバースクロール／タブ切替で再展開。サブ画面（コレクション・アーティスト）は初期折りたたみ。遷移は `320ms` + `Cubic(0.22, 1.0, 0.36, 1.0)`。 |
| タイトルバー（スマホ表示） | `lib/features/ytm/presentation/screens/home_screen.dart:165-201`, `lib/features/ytm/presentation/widgets/account_settings_button.dart:13-113`, `lib/features/ytm/presentation/screens/search_screen.dart:237-419` | 左上にアプリアイコン＋アプリ名（Kotone ワードマーク）。検索バーは検索アイコン（`🔍`）にしてアカウントアイコン（`👤`）と右並びでウィンドウ操作ボタン左隣へ配置。設定（歯車）はアカウントシート内に格納。極狭幅で左タイトルと干渉する場合は右のアイコン（アカウント → 検索）から順に 2 段目右寄せへ降ろす。検索アイコン押下でタブ上の検索（`Page::Search`）へ遷移し自動フォーカス。 |
| ホーム・検索画面 | `lib/features/ytm/presentation/screens/home_screen.dart:38-46, 202-335, 554-819, 1033-1281`, `lib/features/ytm/presentation/widgets/ytm_shelf_section.dart:21-132`, `lib/features/ytm/presentation/screens/search_screen.dart:237-853` | ①ムード／タグチップは折り返さず 1 行横スワイプ、②3×3 正方形タイル（最大 3 ページ・最終枠サイコロタイル・ドットインジケータ・横スワイプ切替）、③縦横カーソル疑似スワイプ、④上端オーバースクロール更新、⑤ホーム・検索の横シェルフでクリック左右矢印を削除。検索タブは上部に検索入力バー＋戻る／クリア／実行＋フィルタアイコン列、未検索時は履歴・発見棚を表示。 |
| ライブラリ・コレクション | `lib/features/ytm/presentation/screens/library_screen.dart:392-664, 1107-1385`, `lib/features/ytm/presentation/widgets/library_collection_row.dart:9-231`, `lib/features/ytm/presentation/screens/ytm_collection_screen.dart:140-146, 475-591, 1370-1402` | ライブラリはソート行右端にタイル⇔リスト切替ボタン（永続化）、各アイテムの縦型 `⋮` 詳細ボタンを維持。コレクション上部画像は `BoxFit.cover` 相当（`paint_cover_fill_rounded`）で引き伸ばさず、タイトルバー背後まで貫通し上下フェードグラデーションを重畳。 |
| スマホ表示メインプレイヤー＆キューシート | `lib/features/player/presentation/screens/full_screen_player_screen.dart:47-173, 1907-1951, 2357-2557, 2773-2972, 3154-3215, 3590-3702, 4448-4531, 5482-5605` | 右上全画面ボタンなし（メイン・歌詞ステージ双方）、中央ツールは `[歌詞] [次の曲] [関連]` の 3 アイコン、タイトル行右端は `[プレイリスト追加] [ダウンロード] [高評価]`、最下部はドラッグハンドル下に「次の曲」（既存 i18n キー `ui-up-next`）文字。キュー一段階（Half）上部画像は cover クロップ＋タイトルバー貫通＋上部フェード＆下部スクリム、シークバー中心線はサムネ下縁（`morph_art.bottom()`）に厳密固定、キュータブは左端からアイコンのみで `[歌詞] [次の曲] [関連]`。 |
| 画面遷移・指追従・ボトムシート | `lib/app/ui_motion.dart:8-189`, `lib/features/player/presentation/providers/player_overlay_provider.dart:430-514`, `lib/features/player/presentation/widgets/player_overlay_host.dart:233-514`, `lib/features/ytm/presentation/widgets/ytm_menu_sheet.dart:14-271` | ミニ↔メイン係数 `0.72` 指追従＋2 段階 FLIP＋背後縮小 `1.0 - 0.035*p`、キュー 3 段階（`0.0 / 0.5 / 1.0`）Y 座標 1:1 追従＋スプリングスナップ、歌詞ステージ飛行＋下スワイプ指追従閉じ、詳細メニュー全ボトムシート化（既存すりガラス `shader::frost`・角丸 `24`・ハンドル・50×50 ヘッダー・クイックアクション・リスト・下 1:1 追従＆上 0.15 抵抗）。 |

---

## 2. フェーズ別 実装詳細設計

### Phase 1: PC 表示のミニプレイヤー統一・段階的レスポンシブ・タイトルバー統一・ドラッグハンドル修正

#### 1.1 メインプレイヤー表示時／非表示時のミニプレイヤー完全統一（`np_mini_bar` 置換）
- **対象**: [pc/src/ui/shell.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/shell.rs) (`floating_bar`, `player_bar`, `np_mini_bar:2325-2560`), [pc/src/ui/nowplaying.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/nowplaying.rs) (`overlay:256-282`)
- **設計**:
  - `enum BarMode { Full, NpOverlay }` を `shell.rs` に導入し、通常バーの実装本体を `fn player_bar_mode(app: &mut App, ui: &mut Ui, now: f64, mode: BarMode)` へ統合する（`pub fn player_bar` は `BarMode::Full` を呼ぶラッパー）。
  - 既存の独自描画 `np_mini_bar()`（`shell.rs:2325-2560`）の内部描画コードは**完全廃止し、`player_bar_mode(..., BarMode::NpOverlay)` 呼び出しへ置換**する。関数シグネチャ `pub fn np_mini_bar(app: &mut App, ctx: &egui::Context, screen: Rect, now: f64, open_t: f32) -> (f32, Rect)` はホバー／常時表示判定・スライドアニメーション・外枠 `Area` ラッパーとしてそのまま維持する：
    - ホバー／ピン判定：現行 `shell.rs:2346-2350`（`keep_mini_in_np || bottom_28pt_hover || bar_hover`）をそのまま維持し、`alpha` とスライド `slide_y` を算出。
    - 矩形計算：幅 `w = responsive_floating_rect(look, slot, screen, sidebar_w, rail).width().min(760.0).max(280.0)`、高さ `look.chrome.bar_height`、下余白 `look.chrome.bar_margin[1]`、中央揃え。
    - `Area` 設定：`egui::Area::new(egui::Id::unique("np-overlay-mini-bar")).order(egui::Order::Foreground).fixed_pos(r.min)` を使用し、内部で `floating_bar` と同一の背景・角丸・影・枠線（`bar_fill` / `shader::frost` / `soft_shadow`）を描画したうえで `player_bar_mode(app, ui, now, BarMode::NpOverlay)` を呼ぶ。
  - `BarMode::NpOverlay` 内の差分は以下 3 点に限定する：
    1. サムネイル・曲名・アーティスト・ハート・曲 `⋯` の描画と予約幅をスキップ（進捗バー・トランスポート・時間・ホバーインライン音量・右ツール群は `BarMode::Full` と完全同一）。
    2. `bar_swipe::swipe(...)`（`shell.rs:2811`）を呼ばない（`np_gesture` との競合防止）。
    3. サブレイヤー設定（`shell.rs:2916` の `nowplaying::layer()` 指定）をスキップし、`Order::Foreground` の `Area` 内で完結させる。
  - **Compact ガードと除外矩形配線（`nowplaying.rs:256-282`）**:
    - `nowplaying::overlay` の呼び出し箇所（`nowplaying.rs:276-281`）に `let compact = app.responsive_tier() == super::ResponsiveTier::Compact;` を導入し、`if !compact && look.now_playing.integrated_controls && eff_t >= 0.92` のときのみ `shell::np_mini_bar(...)` を呼ぶ。スマホ表示 NP では `keep_mini_in_np == true` でも一切描画されない。
    - 戻り値 `(np_mini_alpha, np_mini_rect)` を `nowplaying.rs:256-260` 相当の除外判定へ渡し、`!compact && np_mini_alpha > 0.05` のときのみ `np_mini_rect` を `np_gesture` の `excluded_rects` へ登録する。

#### 1.2 デスクトップミニプレイヤーの段階的レスポンシブ余白・簡略化
- **対象**: [pc/src/ui/shell.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/shell.rs) (`responsive_floating_rect:2010-2022`, `player_bar_mode`, `desktop_bar_compact_threshold`, テスト `L4555-4567`)
- **設計**:
  - `responsive_floating_rect(look, slot, screen, sidebar_w, rail)` を段階縮小式に刷新する：
    - `base_mx = look.chrome.bar_margin[0]`（Kotone: `20.0`）、`compact_thr = desktop_bar_compact_threshold(look, false)`、`FHD_W = 1920.0`。
    - `t = ((screen.width() - compact_thr) / (FHD_W - compact_thr)).clamp(0.0, 1.0)`
    - 展開サイドバー時（`!rail && sidebar_w > base_mx`）：`side_margin = egui::lerp(base_mx..=sidebar_w, t.powf(1.35))`（`W = 1920` で `256.0pt`／バー幅 `1408.0pt`、`W = 1440` で約 `114pt`、`W = 1280` で約 `76pt`、`W = 960` で約 `21pt`）。
    - レール時（`rail == true`）：`side_margin = egui::lerp(base_mx..=sidebar_w.max(base_mx), t)`。
    - 最終幅：`w = (screen.width() - side_margin * 2.0).min(bar_max_px).min(slot.width()).max(200.0)`。
  - バー内部は既存 `fold` 0..6（`shell.rs:3070-3157`）により、アルバム名非表示（`album_fits == false`）→ インラインホバー音量化（`free < 140 + time_w`）→ 出力・ミニプレイヤー等折りたたみ（`fold >= 1..3`）の順に段階簡略化し、`BASELINE_TITLE_W = 142.0` を維持できない幅で `ResponsiveTier::Compact` へ移行する。
  - 既存テスト `shell.rs:4555-4567` を 1920pt 揃い＋1440/1280/960pt での外側余白単調減少検証へ更新する。

#### 1.3 PC 表示／スマホ表示のタイトルバー縦サイズ統一（全呼び出し箇所移行）
- **対象**: [pc/src/ui/titlebar.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/titlebar.rs) (`L183-197, L317-320, L396-430, L652-654, テスト L1763-1770`), [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs) (`L2982, L3063, L3140`), [pc/src/ui/nowplaying.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/nowplaying.rs) (`L1775-1785, L3116-3120`), [pc/src/ui/shell.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/shell.rs) (`L1363, L1404, L1577`)
- **設計**:
  - `titlebar.rs:191-197`: `classic_height(_ctx)` は常に `HEIGHT`（`56.0`）を返し、`classic_compact(_ctx)` は常に `false` を返すよう統一する（`32.0pt` 専用ストリップ分岐を全廃）。
  - これにより、`classic_rect`（`L317-320`）・`right_gap` / `left_gap`（`L396-430`）・ウィンドウボタン帯（`L652-654`）が PC 表示・スマホ表示で完全に同一の `HEIGHT = 56.0pt` 縦サイズとなる。
  - 呼び出し箇所の整理：
    - `mod.rs:3140`: `let content_top = titlebar::top_margin(14, 42.0);` に統一（`if compact && titlebar::classic_compact(&ctx) { 36 }` を削除）。
    - `mod.rs:2982, 3063`: `titlebar::set_compact` の呼び出しを削除または no-op 整理。
    - `nowplaying.rs:1775-1785`: `classic_compact` 分岐を削除し、`top_pad` は `if notch { 40.0 } else { 14.0 }`（ノッチ有りのみノッチ下に揃え、それ以外は PC 表示と同じ `14.0`）、`right_gap` は `titlebar::right_gap(ui.ctx(), header_band, 0.0)` で PC 表示と同一計算に統一する。
    - `shell.rs:1363, 1404, 1577`: `classic_compact` 分岐を削除し、スマホ表示 `top_bar` は Phase 3.1 の統一レイアウトを使用する。
  - 既存テスト `titlebar.rs:1763-1770` を「Compact 設定有無にかかわらず `classic_height == HEIGHT (56.0)` かつ `classic_compact == false`」のアサーションへ更新する。

#### 1.4 メインプレイヤーのドラッグハンドル配置・状態配線・クリック閉じる対応
- **対象**: [pc/src/ui/nowplaying.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/nowplaying.rs) (`overlay:205-207`, `integrated_body`, `compact_integrated_body`), [pc/src/ui/np_gesture.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/np_gesture.rs) (`Outcome:224-229`, `GestureZones:512-521`, `classify_pointer:558-565`)
- **設計**:
  - **配置座標**:
    - PC 表示（`integrated_body`）：X = **`left_pane.center().x`**（サムネイル中央上。未選択時は `glide` 連動で中央、ツール表示時は左ペイン中央に収まり右ペイン非干渉）、Y = タイトルバー帯中央付近（`area.top() + (titlebar::HEIGHT * 0.5).max(top_pad + 17.0)`）、ヒット矩形 `120×26pt`、視覚ピル `36×4pt`。
    - スマホ表示（`compact_integrated_body`）：X = `area.center().x`、Y = ヘッダー行中央、ヒット矩形 `120×26pt`、視覚ピル `36×4pt`。
  - **状態保存と `drag_area` 分割配線**:
    - `integrated_body` / `compact_integrated_body` が毎フレーム確定した `handle_rect` を `egui::Id::unique("np-handle-rect")` へ temp 保存し、次フレームの `overlay`（`nowplaying.rs:205-207`）が読み出して `titlebar::drag_area` をハンドル左右 2 帯（`[area.left()..handle.left()]` と `[handle.right()..area.right()]`）へ分割登録する。
  - **`np_gesture.rs` 優先順位とクリック判定**:
    - `classify_pointer`（`np_gesture.rs:558-565`）の判定順を **`1. in_excluded`（ただし `handle_rect` 自体は `excluded` に入れない）→ `2. on_handle` → `3. in_titlebar` → `4. on_art` → `5. body`** に整理する。これにより、タイトルバー縦帯内にある `handle_rect` が `in_titlebar` より必ず優先されつつ、既存のボタン（閉じる・`⋯`・ミニバー等）の `excluded` 優先は維持される。
    - `GestureState` に `press_on_handle: bool` と `max_travel: f32` を追加し、`Outcome` に `pub handle_clicked: bool`（`np_gesture.rs:224-229`）を追加する。`press_on_handle == true` で解放時に `max_travel < 6.0`（ドラッグ未遷移）なら `handle_clicked = true` を返し、`overlay` 側で `app.np_open = false` を実行する。`handle_rect` ホバー時は `CursorIcon::PointingHand` を設定する。

---

### Phase 2: スマホ表示メインプレイヤー・キューシート・タイトル折り返し根本修正

#### 2.1 スマホ表示メインプレイヤー UI 刷新＋曲名「ー」折り返し根本修正
- **対象**: [pc/src/ui/nowplaying.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/nowplaying.rs) (`compact_player_layout:615-650`, `integrated_idle_geom:678-715`, `compact_integrated_body:1758-2490`, テスト `L5134-5235`)
- **設計**:
  1. **右上ボタン全分岐の整理**:
     - ノッチ版（`nowplaying.rs:1865-1887`）・非ノッチ版（`nowplaying.rs:2194-2218`）・没入歌詞ステージ（`nowplaying.rs:2082-2104`）の**全 3 箇所から全画面表示ボタンを削除**する。
     - メイン画面右上は `[⋯]`（＋Unison 歌詞 ID あり時は右に `[👍] [👎]`）のみとし、`excluded_rects`（`nowplaying.rs:1889`）の右ボタン矩形幅を実配置と一致させる。
  2. **タイトル行アクション並び替え & 単一情報源化（`compact_player_layout` シグネチャ刷新）**:
     - 定数 `const COMPACT_RIGHT_ICONS_W: f32 = 112.0;`（`[プレイリスト追加] [ダウンロード] [高評価]` 各 `32×32pt`、間隔 `4pt`、左余白 `8pt`）。
     - 中央ツール列から「共有」「プレイリスト追加」を削除し、**`[🎤 歌詞] [≡ 次の曲] [✨ 関連]`** の 3 アイコンのみとする（共有は右上 `⋯` の `MobileSheet::NowPlayingOptions` に集約）。
     - `compact_player_layout` の新シグネチャを **`fn compact_player_layout(body: Rect, controls_w: f32, max_cover: f32, title_h: f32, artist_h: f32) -> CompactPlayerLayout`** に変更し、呼び出し側で先に `let controls_w = (body.width() - 12.0).clamp(220.0, 380.0);` と `let title_max_w = (controls_w - COMPACT_RIGHT_ICONS_W).max(96.0);` を 1 回だけ確定する（旧 `est_w` / `title_g_est` / `1832` / `1857` の二重クランプを全撤廃）。
     - `integrated_idle_geom`（`nowplaying.rs:678-715`）に `allow_title_widen: bool` 引数を追加（PC 表示は `true`、Compact 表示は `false`）し、Compact ではアイドル補間中も `title_max_w` を不変に保つ。
     - 確定済み `title_max_w` で `title_g` を 1 回だけ生成し、実測 `title_g.size().y` と実測 `artist_g.size().y` を `compact_player_layout` へ渡すことで、`artist_y`・`action_cy`・`seek_cy`・`time_y`・`transport_cy`・`volume_cy`・`bottom_y` の全下流行を実測高さから一括算出する（`title_bottom < artist_top < action_top < seek_top` が数学的に常時成立）。
  3. **さらなるレスポンシブ文字縮小（クランプ撤廃）**:
     - `nowplaying.rs:1812-1813` の `.clamp(18.0, 22.0)` / `.clamp(13.0, 15.0)` を撤廃し、`fn compact_type_scale(w: f32, h: f32) -> CompactTypeScale` を導入：
       - `w >= 420.0 && h >= 720.0`: `title = 21.0, artist = 14.0, time = 11.5, peek = 12.5`
       - `w >= 360.0 && h >= 600.0`: `title = 18.5, artist = 12.5, time = 11.0, peek = 12.0`
       - それ未満（`320×480` 等）: `title = 16.0, artist = 11.5, time = 10.0, peek = 11.0`
     - 各値をタイトル・アーティスト・シーク時刻・最下部「次の曲」ラベルへ適用する。
  4. **最下部「次の曲」ピークバー**:
     - `nowplaying.rs:2473` の独立ピルを廃止し、最下部に**ドラッグハンドル（`36×4pt`）＋その下 `6pt` に「次の曲」（既存 i18n キー `crate::tr!("ui-up-next")`）の文字**を配置する。タップまたは上ドラッグでキューシート Half（`sheet_v = 0.5`）へ展開する。

#### 2.2 キューシート一段階表示（Half）・タブアイコン化・画像非歪み＆シークバー下縁固定
- **対象**: [pc/src/ui/nowplaying.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/nowplaying.rs) (`L1789-2055`), [pc/src/ui/widgets.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/widgets.rs)
- **設計**:
  1. **`widgets::paint_cover_fill_rounded` 新設**:
     - シグネチャ：`pub fn paint_cover_fill_rounded(ui: &Ui, rect: Rect, thumbs: &[Thumb], radius: f32, alpha: f32, align_y: f32)`
     - 元画像の縦横比を保持して `rect` 全面を覆う UV 範囲を算出し（`align_y = -0.15` で上寄り、`0.0` で中央）、角丸メッシュで描画する。
  2. **旧 Half ジオメトリ（`nowplaying.rs:1893-1967, 2015-2052`）の明確な置換**:
     - 削除・置換対象：旧 `full_id` / `full_t`（`L1893-1895`）→ Phase 5 の連続 `SheetSpring`（`sheet_v ∈ [0.0, 1.0]`）へ置換；旧 `half_art_r` / `paint_cover_px`（`L1901-1907`）→ 新 `half_art_r`＋`paint_cover_fill_rounded` へ置換；旧 `band_r` 内 `s_rect`（`L1920, L1927-1930`）→ `morph_art.bottom()` 中心固定の独立フル幅シークバーへ置換；旧テキストタブ `[次に再生][関連][コメント]`（`L2015-2052`）→ アイコンタブ `[🎤][≡][✨]` へ置換。
     - 新ジオメトリ計算（純粋関数 `compact_half_stage_geom(area: Rect, header_bottom: f32, sheet_v: f32) -> HalfStageGeom` としてテスト可能化）：
       - `half_controls_band_h = if area.height() < 700.0 { 68.0 } else { 78.0 }`
       - `half_sheet_top = (area.top() + (area.width() * 0.72).min(area.height() * 0.44) + half_controls_band_h).clamp(area.top() + 210.0, area.bottom() - 220.0)`
       - `half_art_h = (half_sheet_top - area.top() - half_controls_band_h).max(116.0)`
       - `half_art_r = Rect::from_min_size(pos2(area.left(), area.top()), vec2(area.width(), half_art_h))`（画面最上端からタイトルバーを貫通）
       - `full_art_r = Rect::from_min_size(pos2(area.left() + 16.0, header_bottom + 6.0), Vec2::splat(42.0))`
       - `t_half_to_full = ((sheet_v - 0.5) * 2.0).clamp(0.0, 1.0)` で `morph_art = lerp(half_art_r..=full_art_r, t_half_to_full)`。
       - 上部 `36%` に上部フェードアウトグラデーション（`shade(0.55) -> transparent`）、下部 `88pt` に下部スクリム（`transparent -> shade(0.78)`）を描画。
       - **シークバー**: `seek_rect = Rect::from_center_size(pos2(area.center().x, morph_art.bottom()), vec2(area.width(), 24.0))`。視覚トラック（高さ `4.5pt`）の中心線 Y が常に `morph_art.bottom()` と一致（誤差 `0.0pt`）。
       - **タイトル／アーティスト**: `morph_art.bottom() - 16.0` より上（左右 `16pt` パディング）に配置。
       - **トランスポート行**: `(morph_art.bottom() + 12.0)..=(half_sheet_top - 4.0)` の中央 Y に配置。
  3. **キューシートタブ＆`Comments` 導線**:
     - シート上部左端からアイコンのみで **`[🎤 歌詞]` `[≡ 次の曲]` `[✨ 関連]`**、右端に Half/Full 切替アイコン＋閉じる（`∨`）。
     - `is_drawer`（`nowplaying.rs:1792`）は `sheet_v > 0.02` で判定し、シート内タブは `UpNext | Related`（および `⋯` ボトムシートから「コメント」を選択した場合のみ `Comments` ビューをシート内で開けるようにし、PC 表示の `NpTab::Comments` および `player-comments` i18n キーを完全に維持する）。

---

### Phase 3: スマホ表示シェル刷新（タイトルバー・折りたたみボトムナビ・検索タブ・設定シート）

#### 3.1 スマホ表示タイトルバー刷新＆極狭幅 2 段フォールバック
- **対象**: [pc/src/ui/shell.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/shell.rs) (`top_bar:1267-1600`), [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs)
- **設計**:
  - スマホ表示（`ResponsiveTier::Compact`）時のタイトルバー（高さは Phase 1.3 により PC 表示と統一）：
    - 左上：ルートタブ時はアプリアイコン `24×24`＋`Kotone` ワードマーク、サブ画面時は戻る `<`＋画面名。
    - 右側（ウィンドウ操作ボタン幅 `right_gap` のすぐ左隣）：検索テキストボックスを撤廃し **`[🔍 検索アイコン]` `[👤 アカウントアイコン]`** を右並びで配置。歯車（設定）ボタンはタイトルバーに出さず、`[👤]` タップで開く `MobileSheet::Account` 内に格納。
    - 極狭幅 2 段フォールバック（純粋関数 `compact_topbar_layout(total_w, left_w, right_gap) -> CompactTopbarLayout`）：
      - `avail = total_w - left_w - right_gap - 16.0`
      - `avail >= 76.0` → 1 段目に `[🔍][👤]`（`extra_row_h = 0.0`）
      - `38.0 <= avail < 76.0` → 1 段目に `[🔍]`、2 段目右寄せに `[👤]`（`extra_row_h = 38.0`）
      - `avail < 38.0` → 2 段目右寄せに `[🔍][👤]`（`extra_row_h = 38.0`）
    - `extra_row_h` を `page_insets[0]` へ加算して本文と重ならないようにする。
    - `[🔍]` 押下時：`app.go(Page::Search(app.search_query.clone()))`＋既存 **`app.search_refocus = true`**（`mod.rs:992`）でタブ内検索欄へ自動フォーカスする。

#### 3.2 スマホ表示ボトムナビ（ホーム／検索／ライブラリ）＆スクロール連動丸め横並び
- **対象**: [pc/src/ui/shell.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/shell.rs) (`compact_bottom_nav:2079`, `compact_mini_bar:2159`, 新設 `MobileNavScrollTracker`), [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs) (`L2983, L3112, L3147, L3182-3190`), [pc/src/ui/pages.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/pages.rs) (`page:40`)
- **設計**:
  - 3 タブを **`[ホーム, 検索, ライブラリ]`** に変更（探索は検索タブ未検索画面へ統合）。
  - スクロール観測：`pages::page()` の縦 `ScrollArea::show` 戻り値 `ScrollAreaOutput.state.offset.y` を毎フレーム `app.page_scroll_y` へ記録し、`app.mobile_nav_tracker.update(scroll_y, upward_overscroll, page_changed, is_sub_route)` で折りたたみ状態を更新（下積算 `>= 28.0 && scroll_y > 36.0` で折りたたみ、上端オーバースクロール・丸ボタンタップ・ルートタブ切替で展開、サブ画面遷移時は初期折りたたみ）。
  - 幾何定数（Flutter 準拠）：`SIDE_MARGIN = 14.0`, `MAX_W = 520.0`, `NAV_H = 58.0`, `MINI_H = 58.0`, `BOTTOM_MARGIN = 10.0`, `V_GAP = 8.0`, `H_GAP = 10.0`。
    - `bar_w = (screen.width() - 28.0).clamp(220.0, 520.0)`, `group_left = screen.center().x - bar_w / 2.0`
    - 折りたたみ進捗 `c ∈ [0.0, 1.0]`（`320ms`）により：
      - タブバー：`pos(group_left, screen.bottom() - 10.0 - 58.0)`, 幅 `lerp(bar_w..=58.0, c)`, 高さ `58.0`, 角丸 `999`。
      - ミニプレイヤー：`pos(group_left + 68.0 * c, screen.bottom() - 10.0 - 58.0 - 66.0 * (1.0 - c))`, 幅 `bar_w - 68.0 * c`, 高さ `58.0`。`c > 0.5` で右端「次へ」ボタンを隠す。
  - 現行 `mod.rs:2983` の固定 `compact_bottom_h`（`138.0 / 74.0`）を **`shell::compact_bottom_reserve(has_track, collapsed_t)`**（`10.0 + 58.0 + if has_track { 66.0 * (1.0 - collapsed_t) } else { 0.0 } + 8.0`）へ置換し、`mod.rs:3112`（フローティングキュー）と `mod.rs:3147`（`page_insets[1]`）の双方へ統一配線する。

#### 3.3 スマホ表示の設定画面の下部見切れ修正（レイヤー・スクリム・非対話化配線）
- **対象**: [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs) (`L3182-3239`), [pc/src/ui/pages.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/pages.rs) (`settings_sheet:2790-2865`)
- **設計**:
  - `pages::settings_sheet(app: &mut App, ctx: &egui::Context, bounds: Rect, compact_full_height: bool)` へ拡張する。
  - `mod.rs:3237-3238`: `compact == true` のとき `under_bar = 0.0`（設定シート優先、ミニバー予約を差し引かない）として **`screen` 全高**を渡し、`compact_bottom_nav`／`compact_mini_bar` の `interactable` 引数に `!self.settings_open && self.mobile_sheet.is_none()` を渡してシート展開中の背面操作を遮断する。
  - `settings_sheet` 側：
    - レイヤーは **`Order::Middle`＋`ctx.move_to_top(layer)`** を維持する（`Order::Foreground` のウィンドウボタンを絶対に塞がない）。
    - `compact_full_height == true` のとき、背景スクリムは `Rect::from_min_max(pos2(screen.left(), screen.top() + titlebar::HEIGHT), screen.max)` を覆い、シートカード本体は `top = screen.top() + titlebar::HEIGHT + 8.0` から **`bottom = screen.bottom()`（下端見切れゼロ、上角丸 `20pt`・下端密着）** まで描画し、内部スクロールと下ドラッグ閉じに対応する。

---

### Phase 4: スマホ表示のホーム・検索・ライブラリ・コレクション・詳細ボトムシート刷新

#### 4.1 `widgets` 横スクロール／矢印抑止 API 整備＆スマホ表示ホーム画面刷新
- **対象**: [pc/src/ui/widgets.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/widgets.rs) (`h_scroll:2725`, `h_scroll_with:2756`, `scroll_strip:2830-2903`, `shelf_drag:2904`), [pc/src/ui/pages.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/pages.rs) (`home:657`, `page:40`)
- **設計**:
  1. **`widgets.rs` API 拡張（明示的シグネチャ）**:
     - `pub fn h_scroll_touch(ui: &mut Ui, id: &str, add: impl FnOnce(&mut Ui))` を公開新設（内部 `h_scroll_with` をプライマリドラッグ有効＋方向ロック付きで呼ぶ。タグチップ列・検索フィルタ列で使用）。
     - `scroll_strip` に引数 `touch_drag: bool`（Compact 時は `true`）を追加：`touch_drag == true` のときは `DragScroll::Always` を設定し（現行 `widgets.rs:2868` の `DragScroll::Never` 固定を分岐化）、矢印用状態更新（`widgets.rs:2889`）をスキップしてカード領域外の空白からもプライマリ横ドラッグを受け付ける。
     - `shelf_header` / `shelf_header_menu` / `shelf_header_action`（`widgets.rs:2532`）の呼び出し側（`pages.rs` のホーム・検索）では、Compact 時に `arrows: None` を渡してクリック左右矢印を完全に非表示にする。
  2. **ページ縦疑似スワイプ＆方向ロック調停＆オーバースクロール更新**:
     - `pages::page()` の Compact 縦 `ScrollArea` に方向ロック（8pt デッドゾーン・`|dy| >= |dx| * 1.2` で縦ロック）付きのプライマリドラッグ縦スクロール＋慣性コーストを追加。
     - `app.page_scroll_y <= 0.5` で下方向へ `pull_dy` を蓄積し、上部更新インジケータを表示。`pull_dy >= 64.0pt` で解放すると既存 **`app.refresh()`**（`mod.rs:2004`）を実行する。
  3. **ホーム上部ムード／タグチップ＆3×3 タイル（スピードダイアル＋サイコロタイル）**:
     - ムード／タグチップは `widgets::h_scroll_touch` で折り返さず 1 行横スワイプ化。
     - Compact ホーム最上部の Quick Picks を **3×3 正方形タイル（最大 3 ページ = 26 曲＋最終枠サイコロタイル＝シャッフル再生、`paint_cover_fill_rounded` 角丸 `10pt`＋下部黒グラデ＋左下 1 行タイトル＋下部ドットインジケータ）** として実装し、横疑似スワイプでページスナップ切替する。

#### 4.2 スマホ表示の検索画面（タブ上検索）
- **対象**: [pc/src/ui/pages.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/pages.rs) (`search:1047`), [pc/src/ui/shell.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/shell.rs) (`L1431, L1677-1946`)
- **設計**:
  - 既存 `shell.rs` の検索入力・クリア・実行ヘルパーを関数切り出しし、Compact の `Page::Search` 最上部にタブ内検索バー＋戻るボタン＋`widgets::h_scroll_touch` のフィルタアイコン列を配置する。
  - `app.search_refocus` を消費して自動フォーカスし、未検索時は検索履歴＋既存 `Explore` 棚（クリック矢印なし）を表示する。

#### 4.3 スマホ表示のライブラリ画面（タイル⇔リスト切替＋永続化＋縦型 `⋮` 維持）
- **対象**: [pc/src/ui/pages.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/pages.rs) (`library:2317`), [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs) (`App` フィールド, `App::new`, `save_to:3394-3560`), [pc/src/ui/settings_file.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/settings_file.rs)
- **設計**:
  - `App::library_grid_view: bool`（既定 `false`）を追加し、`App::new` で `get("library_grid_view").is_some_and(|v| v == "1")` 読み込み、`save_to`（`mod.rs:3394-3560`）で `"library_grid_view"` 保存、`settings_file.rs` の JSON バックアップ対象にも追加する（`reset_settings` のような非実在関数には依存しない）。
  - ライブラリ画面のフィルタチップ（`h_scroll_touch`）直下にソート＋タイル⇔リスト切替アイコンボタンを配置。リスト表示・2 列タイル表示の双方で各曲・プレイリストの縦型 `⋮` 詳細ボタンを維持し、押下で `MobileSheet` を開く。

#### 4.4 スマホ表示のアルバム／プレイリスト詳細画面（画像非歪み＆タイトルバー貫通）
- **対象**: [pc/src/ui/pages.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/pages.rs) (`collection:1599-1650`), [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs) (`L3145-3175`)
- **設計**:
  - `mod.rs:3145` で Compact の `Page::Album` / `Page::Playlist` / `Page::Artist` は常に `under_top = true` とし、`page_rect` 上端を `screen.top()` から開始する（`top_bar` は後から上に描画、ウィンドウボタンは `Order::Foreground` で最前面）。
  - `pages.rs:1610` の `paint_cover` を `widgets::paint_cover_fill_rounded(ui, hero_r, &c.thumbs, 0.0, 1.0, -0.15)` へ置換し、タイトルバー背後まで貫通するヒーロー画像＋上部フェード（`0.0..0.38`: `shade(0.45) -> transparent`）＋下部溶け込み（`0.45..0.82..1.0`）を描画する。

#### 4.5 スマホ表示の詳細メニュー全ボトムシート化＆入力遮断配線
- **対象**: 新規 [pc/src/ui/mobile_sheet.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mobile_sheet.rs), [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs), [pc/src/ui/widgets.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/widgets.rs), [pc/src/ui/pages.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/pages.rs), [pc/src/ui/nowplaying.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/nowplaying.rs) (`L772, L823, L4745`), [pc/src/ui/np_gesture.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/np_gesture.rs) (`L569`)
- **設計**:
  - `App::mobile_sheet: Option<mobile_sheet::MobileSheet>` を追加し、Compact 時の全詳細メニュー 4 種（`Song` / `Collection・Artist` / `Account`[設定項目含む] / `NowPlayingOptions`[共有・コメント・歌詞設定・スリープタイマー等含む]）を既存すりガラス `shader::frost` ボトムシート（角丸 `24pt`、ハンドル `38×4`、`50×50` ヘッダー、クイックアクション列、内部スクロール、下 1:1 追従閉じ・上 `0.15` 抵抗）へ統一する（PC 表示は従来ポップアップ維持）。
  - **ポップアップ／シート共通遮断配線**:
    - `pub fn modal_or_popup_open(ctx: &egui::Context) -> bool` を新設（`egui::Popup::is_any_open(ctx)` に加え、`ctx.data(|d| d.get_temp::<bool>(Id::unique("mobile-sheet-open")).unwrap_or(false))` を統合判定）。
    - `mod.rs` で毎フレーム `mobile-sheet-open` を `self.mobile_sheet.is_some()` で更新し、`np_gesture.rs:569`・`nowplaying.rs:823`・`update_idle_state`（`nowplaying.rs:772`）の全 3 箇所を `modal_or_popup_open(ctx)` に切り替えることで、ボトムシート表示中の背面スワイプ・アイドル遷移を確実に遮断する。

---

### Phase 5: 全画面遷移のカーソル疑似スワイプ指追従＆アニメーション刷新（全参照箇所移行）

- **対象**: [pc/src/ui/nowplaying.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/nowplaying.rs) (`L137-191, L229-336, L1893-2055, L3493`), [pc/src/ui/np_gesture.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/np_gesture.rs) (`L601-606`), [pc/src/ui/shell.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/shell.rs) (`L2194-2228`), [pc/src/ui/mod.rs](file:///C:/Users/hisame/Developments/personal/ytm-lyrics-ios-pc/pc/src/ui/mod.rs) (`L2756-2763, L2825`)
- **設計**:
  1. **統一開閉状態マシン `NpTransitionState` と全参照箇所の一括移行**:
     - `pub(super) struct NpTransitionState { progress: f32, phase: NpTransPhase }`（`Closed | DraggingOpen | DraggingClose | Animating { from, to, start_t, dur } | Open`）を `nowplaying.rs` に定義し、共通アクセサ `nowplaying::transition_progress(ctx, want_open, dur_secs, now) -> (f32, bool)` を提供する。
     - **現行の全 `"np-open"` 参照・書込箇所を一括置換**：
       - `mod.rs:2756-2763`（`np_progress` / `np_transition`）→ `nowplaying::peek_transition(ctx)`
       - `mod.rs:2825`（`np`）→ `nowplaying::transition_progress(...)`
       - `nowplaying.rs:137, 141`（`overlay` の `t`）→ 同 `progress`
       - `nowplaying.rs:3493`（`np-cover-open`）→ `app.np_open || progress > 0.01`
       - `np_gesture.rs:601-606`（閉じ引き継ぎの `"np-open"` 直接書込）→ `nowplaying::handoff_transition(ctx, progress, target, now)` へ置換
     - **ポインター捕捉保持とゲート整合**:
       - `compact_mini_bar` 上ドラッグ中：`phase = DraggingOpen` で `progress = (progress - dy * 0.72 / screen_h).clamp(0.0, 1.0)` を更新。この間 `overlay` は `interactable(false)` のままなので `compact_mini_bar` が離すまでポインターを失わない。
       - `np_gesture` 下ドラッグ中：`phase = DraggingClose` で `progress = (1.0 - dy * 0.72 / screen_h).clamp(0.0, 1.0)` を更新。**`overlay` の `interactable` 条件を `progress >= 0.999 || phase == DraggingClose`** とし、`np_gesture::poll` の実行条件も同様に **`(progress >= 0.999 || phase == DraggingClose) && cursor_swipe`** とすることで、下ドラッグ中に `progress` が `0.999` を下回ってもポインター捕捉が途中で切れずに最後まで指追従できる！
       - リセット条件（`nowplaying.rs:143-153`）は `progress <= 0.001 && phase == Closed` に統一し、ミニバー条件（`nowplaying.rs:276`）は `progress >= 0.92 && phase == Open` とする。
       - 背後ページの微縮小（`1.0 - 0.035 * progress`）・2 段階 FLIP アートワーク飛行・本体フェード（`overlayFade = (1 - dismiss / 0.45).clamp(0, 1)`）・下降（`dismiss * 28.0`）をすべてこの単一 `progress` から連続駆動する。
  2. **キューシート 3 段階連続物理 `SheetSpring`**:
     - `SheetSpring { v: f32, vel: f32, target: f32, dragging: bool, start_stage: f32 }`（`0.0 = Peek`, `0.5 = Half`, `1.0 = Full`、ばね定数 `k = 240.0, d = 24.0`）で旧 `full_id` と蓄積ドラッグ（`nowplaying.rs:1893-2013`）を置換。ドラッグ中は画面 Y に 1:1 追従し、離すと開始段階別閾値・速度 `±240pt/s` でバネ着地する。
  3. **没入歌詞ステージ `lyrics_t ∈ [0.0, 1.0]`**:
     - `340ms` `Cubic(0.22, 1.0, 0.36, 1.0)` でアートワークが `peek_art_rect ↔ 48×48 ヘッダー` へ飛行し、歌詞表示中のヘッダー／下部ドック下ドラッグで `lyrics_t` を指追従させ、閾値（`vy > 480` または `lyrics_t < 0.7`）でバネ閉じする。
  4. **ページ遷移・タブ選択ピル**:
     - ページ遷移時に `220ms` フェード＋スライド（`16pt`）、スマホ表示ボトムナビの選択ピルに連続スライド補間を適用する。

---

## 3. 受け入れ条件・検証計画

| # | 要件 | 受け入れ条件（期待結果） | 確認手段 |
| :--- | :--- | :--- | :--- |
| 1 | ミニプレイヤー統一＆スマホ表示 NP 非表示 | PC 表示 NP の下部ミニバーが `player_bar_mode(..., BarMode::NpOverlay)` で通常バーと同一外観・操作（タイトル・サムネ除去、`bar_swipe` 非呼出）、スマホ表示 NP では `keep_mini_in_np=ON` でも非描画 | 単体テスト＋スクリーンショット（1600×900 / 440×840） |
| 2 | デスクトップミニバーの段階的レスポンシブ余白 | FHD 1920pt でサイドバー右端揃い（幅 1408pt）、1440→1280→960pt と外側横余白が単調減少、142pt 維持不可幅で Compact 移行 | 単体テスト `shell.rs:4555` 更新＋スクリーンショット（1920 / 1280） |
| 3 | タイトルバー縦サイズ統一＆スマホ表示構成 | PC／スマホ表示でタイトルバー高さ一致（`titlebar.rs:1763` 更新）。スマホ表示はカスタム・クラシック双方で左上アイコン＋アプリ名、ウィンドウボタン左隣に `[🔍][👤]`、設定はアカウントシート内、極狭幅（360pt/300pt）で右アイコンから 2 段目右寄せ、🔍押下で検索タブ遷移＋`search_refocus` 発火 | 単体テスト `compact_topbar_layout`（440/380/360/300pt）＋`titlebar.rs` テスト＋スクリーンショット（カスタム・クラシック両確認） |
| 4 | ドラッグハンドル非干渉＆クリック閉じ | PC 表示（歌詞展開時）ハンドルが左ペイン中央上かつタイトルバー付近に収まり右ペイン非干渉。`drag_area` 分割＋`on_handle` 優先でスワイプ受付、`6pt` 未満クリックで `Outcome::HandleClicked` → NP 閉じ | `np_gesture` 単体テスト（タイトルバー帯内ハンドル押下・クリック閉じ）＋スクリーンショット |
| 5 | スマホ表示 NP レイアウト＆文字縮小＆「ー」折り返し根本修正 | メイン・歌詞ステージ双方で全画面ボタン無し、中央ツール `[歌詞][次の曲][関連]`、タイトル行右端 `[プレイリスト追加][DL][高評価]`（確保幅 `112pt`）、`compact_type_scale` で `320×480` まで縮小、最下部ハンドル＋`ui-up-next`、長文日本語「ー」折り返し時に `title_bottom < artist_top < action_top < seek_top` 成立 | 単体テスト（320×480 / 360×640 / 440×840＋「ー」折り返し回帰＋全下流行非重複）＋スクリーンショット（440×840 / 320×480） |
| 6 | コレクション＆キュー一段階目の画像非歪み＆シークバー下縁固定 | `paint_cover_fill_rounded` により縦横比維持＋上部グラデがタイトルバー貫通。キュー一段階目シークバー中心 Y が任意の縦横比（440×840 / 360×640 / 480×520）で `morph_art.bottom()` と一致（誤差 `<= 0.5pt`）。キュータブ左端からアイコンのみで `[歌詞][次の曲][関連]` | 単体テスト `compact_half_stage_geom`（複数縦横比シークバー座標検証）＋スクリーンショット（コレクション・Half/Full キュー） |
| 7 | 折りたたみボトムナビ＆ミニプレイヤー横並び | 下スクロール（積算 `>=28pt`, `y>36pt`）でタブバーが左 `58×58` 正円・ミニバーが下段 `group_left + 68pt` 横並び（次へ非表示）、丸ボタンタップ／上端オーバースクロールで再展開、サブ画面は初期折りたたみ | 単体テスト `MobileNavScrollTracker` 状態遷移＆矩形計算＋スクリーンショット |
| 8 | ホーム（疑似スワイプ・非折り返しタグ・3×3・更新・矢印削除）＆検索＆ライブラリ切替 | タグ 1 行横スワイプ、3×3 正方形タイル＋サイコロタイル表示、上端下引き `>=64pt` で `app.refresh()` 発火、ホーム・検索でクリック矢印非表示、ライブラリでタイル⇔リスト切替＆`library_grid_view` 永続化＆縦型 `⋮` 維持 | 単体テスト（3×3 ページ/サイコロ計算・Pull-to-refresh 閾値・`library_grid_view` 永続化）＋スクリーンショット |
| 9 | スマホ表示ボトムシート統一＆設定画面見切れ解消 | 曲・コレクション・アカウント・NP `⋯` がすべてすりガラス `MobileSheet` で開き下ドラッグ閉じ＋`modal_or_popup_open` 背面遮断。設定シートがスマホ表示でも `screen.bottom()` まで見切れず描画されウィンドウボタンを塞がない | 単体テスト（シートドラッグ閉じ・抵抗計算）＋スクリーンショット（ボトムシート開・設定開） |
| 10 | 全遷移指追従＆回帰テスト | `NpTransitionState`（0.72 係数・閉じドラッグ中捕捉保持）・`SheetSpring`（3 段階）・`lyrics_t` 指追従、ゆっくり横ドラッグ戻し非誤発火、`bar_swipe.rs` 差分 0、`i18n.rs:382` 全合格、`mod.rs:4414` レスポンシブヒステリシス合格、`cargo clippy --all-targets -- -D warnings` 警告 0、`cargo test` 全合格 | `cargo clippy`＋`cargo test`＋`git diff 1919fa1 -- pc/src/ui/bar_swipe.rs`＋視覚キャプチャ |

---

## 4. 検証・監査・引き継ぎフロー

1. 最終改訂版計画書の再監査（監査役による高 effort 審査）→ `VERDICT: APPROVE` 取得後にユーザー承認を得る。
2. 承認後、チェックポイントコミット作成 → Phase 1〜5 実装。
3. 機械検証（`cargo clippy --manifest-path pc/Cargo.toml --offline --all-targets -- -D warnings`、`cargo test --manifest-path pc/Cargo.toml --offline`）＋実バイナリ起動によるスクリーンショット撮影（`docs/verifications/shots/` 保存＆全項目目視確認）。
4. 監査役による最終差分監査（`VERDICT: APPROVE`）。
5. 実施報告書（検証証跡表付き）作成、`docs/INDEX.md`・`docs/HANDOFF.md` 更新。
