# 実施報告: PC 版から Comments パネルとバックエンド連携を削除（#141 PR 4/4）

- 作成: 2026-12-24
- 状態: **要確認**（全 4 PR マージ後の Windows 実画面確認が残件のため）
- 計画: `docs/plans/plan-基本計画-PC版不要機能削除-20261224003302.md`（別担当計画監査 APPROVE、利用者承認後に着工）

## 変更内容

- モジュール削除: `pc/src/ui/comments.rs` を削除し、`pc/src/ui/mod.rs` から `mod comments;`・`NpTab::Comments`・`show_comments` 状態（読込／保存含む）・`YTM_NP_TAB=comments`・`comments::sweep_gifs()` を削除。
- バックエンド・API 削除:
  - `pc/src/backend.rs`: `Req::Comments`・`Req::CommentsPage`・`Req::CommentAction`・`Resp::CommentsPage` および関連ハンドラを削除。
  - `pc/src/ytm.rs`: `ytm::comments` および専用補助関数 `first_string` を削除。
  - `pc/src/ui/responses.rs`: `Resp::CommentsPage` 分岐を削除。
  - `pc/src/ui/integrations.rs`: `comments::forget_gifs()` 呼び出しを削除。
- UI・設定・シート削除:
  - `pc/src/ui/nowplaying.rs`: 統合／クラシック／コンパクト／動画ステージの各パネル・チップ・切替順序（`compact_tab_order`, `panel_scroll_id`）から `NpTab::Comments` と `show_comments` を削除し、残りタブ（Lyrics / Up next / Related / Art）の切替と番号整合を維持。`open_compact_sheet_half` をモジュール内可視へ縮小。
  - `pc/src/ui/mobile_sheet.rs`: `NowPlayingOptions`・`LyricSource`・`LyricsSettings` の `show_comments` フィールドおよびコメントメニュー行・未使用 `NpTab` import を削除。
  - `pc/src/ui/pages.rs`: 設定 › コンテンツから `settings-show-comments` トグル行と直前の `divider(ui)` を削除。
  - `pc/src/ui/actions.rs`: 既存テストのタブ列挙から `NpTab::Comments` を削除。
- 設定エクスポート／インポート互換:
  - `pc/src/ui/settings_file.rs`: `KEYS` から `"comments"` を除外し、旧設定ファイルに `"comments"` が他の有効設定と一緒に含まれていてもエラーなく取り込める回帰テスト `an_older_file_with_comments_still_imports` を追加。
- i18n・文書削除:
  - 全 23 ロケールの `pc/locales/*/features.ftl`（全行が `comment-*` キーのみ）を削除。
  - 全 23 ロケールの `pc/locales/*/player.ftl` から `player-comments`、`pc/locales/*/settings.ftl` から `settings-show-comments` / `settings-show-comments-desc` を削除。
  - `pc/TRANSLATING.md` のカタログ一覧から `comments,` を削除（`pc/PRIVACY.md` に専用記載なしを確認済み）。

モバイル版（`lib/`）・EQ・Jam・Discord・Stream Deck・Spotify 転送等は変更なし。

## 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A7 | Comments パネル・`NpTab::Comments`・モバイル表示シート・設定・バックエンド要求・`ytm::comments`・`comments` キー・23 ロケール i18n・`TRANSLATING.md` が削除され、残りタブ（Lyrics / Up next / Related / Art）が整合し、旧設定ファイル（`comments` 含む）もエラーなく取り込める | `settings_file::tests::an_older_file_with_comments_still_imports`、`actions::tests::now_playing_keeps_its_panel`、`actions::lyrics_closing_tab_tests::pc_side_lyrics_on_keeps_the_closing_tab_until_peek`、`nowplaying::tests::tab_switch_direction_shift_and_repress`、および `pc/src/`・`pc/locales/`・`pc/PRIVACY.md`・`pc/TRANSLATING.md` の grep 確認 | PASS | `cargo test --locked`（1567 passed, 0 failed） |
| A8 | 既存機能・23 ロケール i18n 整合・`Cargo.lock` 整合・新規警告ゼロ | `cargo check --locked --all-targets --manifest-path pc/Cargo.toml`（変更ファイル警告 0 件。既存の `pc/src/lyrics.rs` QRC 未参照警告 10 件のみ不変）＋ `cargo test --locked --manifest-path pc/Cargo.toml`（1567 passed, 0 failed, 47 ignored） | PASS | 上記実行ログ |
| A9 | Windows 実画面確認（設定各ページ・再生中画面通常／モバイル表示・コマンドパレット・トレイ・ホットキー設定に削除 5 機能の痕跡がなく、EQ・Jam 等が正常） | 全 4 PR マージ後の Windows 実画面確認 | 未検証 | 残件（Issue #141 は開いたまま） |

## 監査

- 計画監査: 別担当による計画監査（APPROVE）
- PR 差分監査: PR 作成後に別担当が PR コメントへ記録予定

## 残件

- 本 PR（4/4）マージ後、Windows 実画面で設定・再生中（通常／モバイル表示）・コマンドパレット・トレイ・ホットキー・EQ・Jam を確認して Issue #141 をクローズする（stable 昇格は対象外）。
- ビルド環境に `YTM_LASTFM_*` 環境変数が残っている場合は利用者側で解除する。
