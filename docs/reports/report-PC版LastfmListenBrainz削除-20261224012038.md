# 実施報告: PC 版から Last.fm・ListenBrainz・共通スクロブル基盤を削除（#141 PR 2/4）

- 作成: 2026-12-24
- 状態: **要確認**（全 4 PR 完了後の Windows 実画面確認が残件のため）
- 計画: `docs/plans/plan-基本計画-PC版不要機能削除-20261224003302.md`（別担当計画監査 APPROVE、利用者承認後に着工）

## 変更内容

- モジュール削除: `pc/src/lastfm.rs`、`pc/src/listenbrainz.rs`、`pc/src/scrobble_store.rs`、`pc/src/scrobble_tests.rs` を削除し、`pc/src/main.rs` からモジュール宣言を削除。
- ビルド・依存削除: `pc/build.rs` から `lastfm_key()`（`YTM_LASTFM_API_KEY` / `YTM_LASTFM_API_SECRET`）を削除、`pc/Cargo.toml` から `md-5` を削除し `pc/Cargo.lock` を更新。
- UI・状態・再生処理削除:
  - `pc/src/ui/mod.rs`: `lastfm_*`・`listenbrainz_*`・`scrobble` 状態フィールド、`scrobble_wait()`・`sync_scrobbles()` 呼び出しを削除し、起動時に `integrations::purge_removed_scrobble_data(backend.data_dir())` を呼ぶよう変更。
  - `pc/src/ui/integrations.rs`: `sync_scrobbles`、`scrobble_wait`、`lastfm_sign_in` / `lastfm_sign_out`、`listenbrainz_connect` / `listenbrainz_sign_out` を削除し、アップグレード時の起動後始末 `purge_removed_scrobble_data` と単体テストを追加（`pc/src/vault.rs` にテスト専用の `fallback_path` ヘルパーを追加し、Windows 環境でも OS ストアと `.secret` / `.secret.tmp` フォールバック両経路の削除を検証）。
  - `pc/src/ui/pages.rs`: `settings_connections` から Last.fm・ListenBrainz の行・トークン／サーバー入力欄を削除（Stream Deck 行は維持）。
  - `pc/src/ui/playback.rs`: `heard_song`・`self.scrobble` 世代引き継ぎ・関連コメントを削除。
  - `pc/src/bidi.rs`: 双方向表示テスト文字列の例示英単語を汎用名へ更新。
- i18n・文書削除: `pc/locales/*/settings.ftl`（全 23 ロケール）から Last.fm・ListenBrainz・`settings-connect`・`settings-disconnect`・`settings-user-token` を削除。`pc/PRIVACY.md` の Last.fm / ListenBrainz 記載と `pc/CONTRIBUTING.md` の Last.fm API 鍵説明を削除。

モバイル版（`lib/`）・EQ・Jam・Discord・Stream Deck・Spotify 転送等は変更なし。

## 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A3 | Last.fm・ListenBrainz・共通スクロブル基盤・`build.rs` 鍵処理・`md-5`（`Cargo.toml` / `Cargo.lock`）・23 ロケール i18n・`PRIVACY.md`・`CONTRIBUTING.md` が削除され、`ws.audioscrobbler.com` / `api.listenbrainz.org` が残らない | `pc/src/`, `pc/build.rs`, `pc/Cargo.toml`, `pc/Cargo.lock`, `pc/locales/`, `pc/PRIVACY.md`, `pc/CONTRIBUTING.md` の grep 確認（本番コード・ロックファイル・ロケール・文書で 0 件。起動時後始末と `settings_file.rs` の旧秘密キー拒否テストのみ） | PASS | 上記実行結果 |
| A4 | アップグレード起動時に `lastfm` / `listenbrainz` の認証情報（本番で OS ストア試行＋常に `.secret` フォールバック削除）および通常ファイル `lastfm_queue.json`・`listenbrainz_queue.json` が自動削除される（未存在時無害・非通常ファイル非削除） | `ui::integrations::tests::purge_removed_scrobble_data_clears_credentials_and_queues_safely`（Windows OS Credential Manager＋明示作成した `.secret` / `.secret.tmp` フォールバック＋キューファイル＋再実行無害性＋非通常ファイル非削除） | PASS | `cargo test --locked`（1581 passed, 0 failed） |
| A8 | 既存機能・23 ロケール i18n 整合・`Cargo.lock` 整合・新規警告ゼロ | `cargo check --locked --all-targets --manifest-path pc/Cargo.toml`（変更ファイル警告 0 件。既存の `pc/src/lyrics.rs` QRC 未参照警告 10 件のみ不変）＋ `cargo test --locked --manifest-path pc/Cargo.toml`（1581 passed, 0 failed, 50 ignored） | PASS | 上記実行ログ |
| A9 | Windows 実画面確認（接続設定に Last.fm / ListenBrainz がなく Stream Deck / Discord・EQ・Jam が正常） | 全 4 PR マージ後の Windows 実画面確認 | 未検証 | 残件（Issue #141 は開いたまま） |

## 監査

- 計画監査: 別担当による計画監査（APPROVE）
- PR 差分監査: Round 1 REVISE（`integrations.rs` テストで Windows 上の `.secret` / `.secret.tmp` 削除経路を明示検証する指摘）を反映し、Round 2 再監査へ提出

## 残件

- PR 3/4（Shazam 認識）、PR 4/4（Comments）を順次実施する。
- 全 4 PR マージ後の Windows 実画面確認およびビルド環境側の `YTM_LASTFM_*` 環境変数確認（利用者対応）。
