# 実施報告: PC 版から SponsorBlock を削除（#141 PR 1/4）

- 作成: 2026-12-24
- 状態: **要確認**（全 4 PR 完了後の Windows 実画面確認が残件のため）
- 計画: `docs/plans/plan-基本計画-PC版不要機能削除-20261224003302.md`（別担当計画監査 REVISE 1 回反映→2 回目 APPROVE、利用者承認後に着工）

## 変更内容

- `pc/src/sponsorblock.rs` を削除し、`pc/src/main.rs` から `mod sponsorblock;` を削除。
- `pc/src/backend.rs`: `Req::Segments` / `Resp::Segments` と `sponsorblock::segments` 呼び出し、関連コメントを削除。
- `pc/src/ui/mod.rs`・`pc/src/ui/playback.rs`・`pc/src/ui/responses.rs`・`pc/src/ui/ab_loop.rs`・`pc/src/media.rs`: `sponsorblock` 設定フィールド、`segments` / `segment_skipped`、`SKIP_SETTLE`、`segments_for`、`request_segments`、`skip_segments`、`Resp::Segments` ハンドラ、SponsorBlock 専用テスト 2 件および関連コメントを削除（`song_lookup`・A-B ループ・Jam・EQ は維持）。
- `pc/src/ui/pages.rs`: 動画設定セクションから「音楽以外の部分をスキップ（SponsorBlock）」行と直前の区切り線を削除。
- `pc/src/ui/settings_file.rs`: `KEYS` から `"sponsorblock"` を削除し、旧エクスポート設定ファイルに `"sponsorblock"` が含まれていても残りの有効設定がエラーなく取り込める回帰テスト `an_older_file_with_sponsorblock_still_imports` を追加。
- `pc/locales/*/settings.ftl`（全 23 ロケール）: `settings-skip-non-music-parts` と `settings-skip-non-music-parts-desc` を削除。
- `pc/PRIVACY.md`: Other services から SponsorBlock（`sponsor.ajay.app`）の記載を削除。

モバイル版（`lib/`）・EQ・Jam・Discord・Stream Deck 等は変更なし。

## 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A1 | SponsorBlock モジュール・スキップ処理・設定・`Req::Segments`・23 ロケール i18n・`PRIVACY.md` 記載が削除され、`sponsor.ajay.app` が残らない | `pc/src/`・`pc/locales/`・`pc/PRIVACY.md` の grep 確認（本番コード・ロケール・プライバシー文書で 0 件、回帰テスト名のみ） | PASS | 下記コマンド結果 |
| A2 | `sponsorblock` が `settings_file::KEYS` から外れ、旧設定ファイルのインポートがエラーにならない | `settings_file::tests::an_older_file_with_sponsorblock_still_imports` + `every_preference_is_one_the_app_saves` | PASS | `cargo test --locked`（1597 passed, 0 failed） |
| A8 | 既存機能・23 ロケール i18n 整合・新規警告ゼロ | `cargo check --locked --all-targets --manifest-path pc/Cargo.toml`（変更ファイル警告 0 件。既存の `pc/src/lyrics.rs` QRC 未参照警告 10 件のみ不変）＋ `cargo test --locked --manifest-path pc/Cargo.toml`（`i18n` 整合テスト含む 1597 passed, 0 failed, 50 ignored） | PASS | 上記実行ログ |
| A9 | Windows 実画面確認（動画設定に SponsorBlock 行がないこと、EQ・Jam 等が正常であること） | 全 4 PR マージ後の Windows 実画面確認 | 未検証 | 残件（Issue #141 は開いたまま） |

## 監査

- 計画監査: 別担当による計画監査（中負荷、REVISE 1 回反映→2 回目 APPROVE）
- PR 差分監査: PR 作成後に別担当が PR コメントへ記録予定

## 残件

- PR 2/4（Last.fm + ListenBrainz）、PR 3/4（Shazam 認識）、PR 4/4（Comments）を順次実施する。
- 全 4 PR マージ後、Windows 実画面で設定各ページ・再生中画面・コマンドパレット・トレイ・ホットキー・EQ・Jam を確認して Issue #141 を手動クローズする（stable 昇格なし）。
