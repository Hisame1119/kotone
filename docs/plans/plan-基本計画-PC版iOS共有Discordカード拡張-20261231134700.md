# PC 版 iOS 共有 Discord カード拡張 基本計画

- Issue: #455
- 作成: 2026-12-31
- 対象: `pc/`（`lib/` および `relay/` は変更しない）

## 目的

ペアリング済み iOS 版 Kotone から E2EE 中継で届く任意項目（`badge_url`, `badge_text`, `song_url`, `artist_url`）を PC 版 Kotone で読み取り、iOS 再生時の Discord Rich Presence カードにもバッジ・テキストリンク・ボタンを表示できるようにする。これらの項目が無い旧ペイロードでは現行と完全に同じカードを維持する。

## 調査で確認したこと

ベースコミット（`5923ed5d`）から現 `HEAD`（`d8e5e980`）まで対象ファイルに変更はなく、すべて実コードで確認済み。

- `pc/src/ios_presence.rs:274-290`: `DecryptedPresence` は `v`, `active`, `title`, `artist`, `album`, `artwork_url`, `position_ms`, `duration_ms` のみを持つ。`deny_unknown_fields` は無いため未知フィールドは無視される。
- `pc/src/ios_presence.rs:1281-1315`: Dart 側と共有する固定テストベクタ（`DecryptedPresence` を `serde_json::to_vec` で直列化して暗号文 `p_ct` を照合）がある。新フィールドには `#[serde(default, skip_serializing_if = "Option::is_none")]` を付けないと既存 JSON バイト列が崩れる。
- `pc/src/ios_presence.rs:320-361`: `build_phone_presence` が `DecryptedPresence` を `PhonePresence` に変換する。
- `pc/src/ios_presence.rs:41,308`・`lib/features/discord_presence/data/ios_discord_crypto.dart:15,310-311`・`relay/src/types.ts:14-15`: PC 側（`MAX_PLAINTEXT_BYTES = 2048`）および iOS 側（`maxPlaintextBytes = 2048`、超過時 `ArgumentError`）の上限に対し、中継サーバーは `MAX_CIPHERTEXT_BYTES = 2500`（Poly1305 タグ 16 バイトを除いた平文最大 `2484` バイト、`MAX_BODY_BYTES = 4096`）。公開済み PC 版は 2048 バイト超の平文を破棄する。
- `pc/src/discord.rs:248-259`, `:378-405`: `PhonePresence` と `Card::from_phone` は現在リンク・バッジ・ボタンを持たない。
- `pc/src/discord.rs:263-276`: `sanitize_https_artwork_url` が HTTPS・非空ホスト・256 バイト上限・ASCII 制御/空白文字禁止を検証している。ただし `url::Url::parse` は `https:example.com`（`//` 無し）も `scheme == "https"` として受理し元文字列をそのまま返すため、`https://` 接頭辞の確認を追加するとより安全。
- `pc/src/discord.rs:413-432`: `Card::same` は `lines`（`Line` の `text`・`url` とも比較）・`badge`（`Badge` の `name`・`url` とも比較）・`buttons` をすでに比較対象に含めており、`pc/src/ui/integrations.rs:73-84` の `sync_discord` が差分検出して Discord へ送信する。
- `pc/src/discord.rs:559-561`, `:574-580`: `activity()` は `c.badge` があるとき無条件に `.small_text(field(&b.name))` を呼び、`field("")` が 2 文字未満を点字空白 `"\u{2800}\u{2800}"` で埋める。
- `pc/locales/*/presence.ftl`（23 ロケール）: `"Listen on Kotone"` 文言が未定義。`"View artist"`（`discord-view-artist`）は `pc/locales/*/status-details.ftl` に全 23 ロケール分が定義済み。`pc/src/i18n.rs:389` は全キーの使用を検査し、`:629` は Kotone ブランド文言の全ロケール検査を行う。また `pc/src/i18n.rs:332` に `#[cfg(test)] pub(crate) fn in_every_language` がある。ボタンラベルは Discord 上限の 32 文字以内（`pc/src/discord.rs:733`）。
- `pc/PRIVACY.md:129-145`: `iOS Presence Relay` の項に現在の受信項目（曲名・アーティスト・アルバム・カバーアート URL・再生位置）が記載されている。

## 決定事項

1. **ペイロード項目（`v = 1` 維持）**: 任意フィールド `badge_url`, `badge_text`, `song_url`, `artist_url` を追加する（未指定または `null` で `None`、直列化時は `skip_serializing_if = "Option::is_none"`）。E2EE 認証済みのペア端末からのスキーマのため、数値など文字列以外の型が来た場合は既存の `album` / `artwork_url`（`pc/src/ios_presence.rs:283-286,311`）と同様にスキーマ不正として `decrypt_presence` で `None` とする。
2. **テキストリンク**: タイトル行（`lines[0]`）に `song_url`、アーティスト行（`lines[1]`）に `artist_url` を設定する。`art_url` は設定しない（`None`）。
3. **ボタン順と文言**: `song_url` 用に `"Listen on Kotone"`（新規キー `discord-listen-on-kotone`）、`artist_url` 用に `"View artist"`（既存キー `discord-view-artist`）の順で表示する。URL が無い・無効なボタンは省略する。`song_url` と `artist_url` が同一 URL の場合は `Card::new` と同様に 2 つ目を重複排除する。
4. **設定の適用範囲**: iOS カードの表示内容（バッジ・リンク・ボタン）は iOS 側から届いた内容に従い、PC 側の行・バッジ・ボタン設定は PC 再生のみに適用し続ける（PC 側の `discord_enabled` とカスタム `app_name` は従来通り適用）。
5. **ペイロードサイズ上限と iOS 側への引き継ぎ（ユーザー回答：推奨案 A）**:
   - PC 側の `MAX_PLAINTEXT_BYTES` を、中継サーバーの再デプロイ不要で受け取れる最大値 `2484` バイト（`MAX_CIPHERTEXT_BYTES (2500) - 16`）へ先行して引き上げる（`relay/` および `lib/` は本 PR では変更しない）。
   - 現行 iOS 側（`lib/features/discord_presence/data/ios_discord_crypto.dart:15,310-311`）は `2048` バイト上限であり、公開済み PC 版（`pc/src/ios_presence.rs:308`）も `2048` バイト超の平文を破棄する。したがって PC 側だけの引き上げでは 2048 バイト超は送れず、公開済み PC との互換性（#454 の「未対応の PC でもカードが表示される」）を保つため、iOS 側（#454 / #456）では「当面は 2048 バイト以内に収め、超過時は任意項目を省く／切り詰める」方針を引き継ぐ（本件の進め方で #454 / #456 へ英語コメントを追記する）。
6. **`badge_text` 欠落・空時の挙動（ユーザー回答：推奨案 A）**: カバーアートと有効な `badge_url` があるが `badge_text` が未指定または空白のみのときは、点字空白を送らず `small_text` 自体を省略してバッジ画像（`small_image`）のみ表示する。カバーアートが無い（または無効な）場合はバッジを送らない。

## 変更内容

| ファイル | 内容 |
| --- | --- |
| `pc/src/ios_presence.rs` | `MAX_PLAINTEXT_BYTES` を `2484` に引き上げ、`DecryptedPresence` に `badge_url` / `badge_text` / `song_url` / `artist_url`（`#[serde(default, skip_serializing_if = "Option::is_none")]`）を追加。`build_phone_presence` で各 URL を `sanitize_https_url` で検証し、`badge_text` は `trim` して空文字を `None` にして `PhonePresence` へ渡す。デシリアライズ互換・型不一致拒否・上限境界（2484/2485B）・不正 URL 破棄の単体テストを追加 |
| `pc/src/discord.rs` | `sanitize_https_artwork_url` を `sanitize_https_url` に改名し（`pc/` はバイナリクレートであり外部クレートからの利用は無いため、内部呼び出しを `sanitize_https_url` に統一）、`trimmed.starts_with("https://")`（小文字の `https://` のみ許可し、`//` が欠けた `https:example.com` は拒否）を追加する。`PhonePresence` に 4 項目を追加し、`Card::from_phone` で全 URL を再検証のうえ、タイトル/アーティストのリンク・カバー有無依存のバッジ・ボタン（`discord-listen-on-kotone` → `discord-view-artist`、重複 URL 除外）を組み立てる。`activity()` で `b.name.trim().is_empty()` のとき `.small_text(...)` を省略するよう変更。各種単体テストおよび `crate::i18n::in_every_language`（`pc/src/i18n.rs:332`）を使った 23 ロケール分の両ボタン（`discord-listen-on-kotone`, `discord-view-artist`）32 文字上限テストを追加 |
| `pc/locales/*/presence.ftl`（23 ファイル） | 全 23 ロケールに `discord-listen-on-kotone` を追加（`en-US`: `Listen on Kotone`、`ja-JP`: `Kotone で聴く` ほか各言語とも `Kotone` を含み 32 文字以内・YouTube/ytm-rs を含まない訳） |
| `pc/PRIVACY.md` | `iOS Presence Relay` の項に、受信・Discord 転送する項目として任意のバッジ画像 URL・ホバーテキストおよび曲/アーティストのリンク URL を追記 |

見込みの規模: 26 ファイル、約 280 行（`docs/plans/`・`docs/reports/`・`docs/INDEX.md` を除く）

## 受け入れ条件と検証方法

| # | 受け入れ条件 | 検証方法 |
| --- | --- | --- |
| 1 | 決定事項の任意フィールド（`badge_url`, `badge_text`, `song_url`, `artist_url`）を読み取り、iOS 再生時のカードにバッジ・テキストリンク・ボタン（`Listen on Kotone` → `View artist`）を表示する | `pc/src/ios_presence.rs`・`pc/src/discord.rs` の単体テスト（`decrypt_presence` → `build_phone_presence` → `Card::from_phone` → `activity()` の JSON 出力検証） |
| 2 | これら 4 項目が無いペイロードでは現行と完全に同じカードになる（既存テストベクタ互換を含む） | `pc/src/ios_presence.rs` の固定ベクタテスト維持＋旧形式 JSON のデシリアライズ／`Card::from_phone`／`activity()` 回帰テスト |
| 3 | 受信したすべての URL（`artwork_url`, `badge_url`, `song_url`, `artist_url`）を Discord 送信前に検証（`https://` 開始・非空ホスト・256 バイト以内・制御/空白文字禁止）し、不正な URL だけを破棄してカード自体は落とさない。型不一致の追加フィールドはペイロード不正として拒否する | `build_phone_presence`・`decrypt_presence`・`Card::from_phone` の単体テスト（`http://`, `file://`, `https:example.com/a.png`, 空白入り, 制御文字, 257 バイト超、数値型フィールドの各ケース） |
| 4 | カバーアートが無い（または不正な）場合はバッジを送らない。カバーアートと有効な `badge_url` があり `badge_text` が空/未指定のときは `small_text` を省略して `small_image` のみ送る | `pc/src/discord.rs` の単体テスト（`activity()` の `assets.small_image` / `assets.small_text` を検証） |
| 5 | 4 項目のいずれかが変化したときに Discord 上のカードが更新される | `pc/src/discord.rs` の `Card::same` 単体テスト（`badge_url`, `badge_text`, `song_url`, `artist_url` 各単独変更で `false` を返すことを確認） |
| 6 | PC 側の行・バッジ・ボタン・詳細非表示設定が iOS カードへ干渉せず、`MAX_PLAINTEXT_BYTES = 2484` 境界が正しく機能する | `pc/src/discord.rs` の `resolve_effective_card` テストおよび `pc/src/ios_presence.rs` の 2484B 受理／2485B 拒否テスト |
| 7 | 全 23 ロケールで `discord-listen-on-kotone` と `discord-view-artist` が構文・Kotone ブランド・ボタン 32 文字上限を満たす | `pc/src/i18n.rs` 既存テスト全通過＋`pc/src/discord.rs` で `crate::i18n::in_every_language` を用いた 2 キー×23 ロケールの非空・`<= 32` 文字検証テスト |
| 8 | `pc/PRIVACY.md` に追加項目が記載されている | 差分目視確認 |
| 9 | 手動確認: ペアリング済み iPhone の再生で Discord に完全なカードが表示される | 実機（iPhone＋PC＋Discord）確認が必要。実施報告では残件として記載し、状態は「要確認」とする（iOS 側 #454 / #456 と合わせて確認） |

機械検証コマンド:
- `pc/` 配下で `cargo fmt --check`、`cargo clippy --locked --all-targets -- -D warnings`、`cargo test --locked`
- リポジトリルートで `pwsh ~/Developments/.ai/scripts/ai-verify.ps1`

## 対象外

- iOS 側で新フィールドを詰める実装および送信時サイズ調整（#454・#456）
- PC 再生時のリンク先変更（#457）
- 中継サーバー（`relay/`）の変更・デプロイ

## 進め方

1. 本計画の監査（APPROVE）取得 → 計画ファイル（`docs/plans/`・`docs/INDEX.md`・`docs/INDEX-archive.md` のみ明示ステージし、無関係な `windows/flutter/generated_*` 差分は含めない）をコミット・プッシュ → 承認待ち
2. 承認後、`pc/src/ios_presence.rs`・`pc/src/discord.rs`・`pc/locales/*/presence.ftl`・`pc/PRIVACY.md` を実装し単体テストを追加
3. `cargo fmt --check` / `cargo clippy --locked --all-targets -- -D warnings` / `cargo test --locked` および `ai-verify.ps1` を実行して全通過を確認
4. #454 および #456 へ英語コメントで、ペイロードサイズ制約（PC 側受入上限は `2484` バイトへ先行引き上げ済みだが、現行 iOS および公開済み PC は `2048` バイト上限のため、互換性維持には iOS 側で当面 `2048` バイト以内へ収め超過時は任意項目を省く／切り詰める必要がある点）を引き継ぐ
5. 実施報告（`docs/reports/`）と INDEX を更新してコミット → PR 作成 → 規模に応じた監査（APPROVE）→ CI 緑・競合無し確認後にマージ → worktree 片付け（リリース・タグ作成は行わない）

## リスク

- **PR #444 との競合**: オープン中の PR #444 も `pc/src/discord.rs` と `pc/PRIVACY.md` を変更しているため、実装・PR 作成前に `origin/main` へリベースして競合を解消し再検証する。
- **既存 iOS との段階的連携**: iOS 側の #454 / #456 が未マージの間は 4 項目が届かないが、すべて任意フィールドかつ `v = 1` 維持のため互換性上の支障はない。完全なカードのエンドツーエンド確認は iOS 側実装後の実機確認残件となる。
- **ペイロードサイズ上限と公開済み PC 互換性**: PC 側の `MAX_PLAINTEXT_BYTES` を `2484` に引き上げても、現行 iOS（`ios_discord_crypto.dart:15`）は `2048` バイト超で例外を送出し、公開済み PC 版（`ios_presence.rs:308`）も `2048` バイト超の平文を破棄する。したがって PC 側の引き上げ単独では 2048 バイト超の楽曲は届かず、iOS 側（#454 / #456）で 2048 バイト以内への切り詰め・任意項目省略を行わない限り、長い多バイト曲名等では旧 PC 互換性も保てない。この前提を #454 / #456 へ明示コメントして引き継ぐ。
