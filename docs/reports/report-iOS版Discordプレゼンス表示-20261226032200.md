# 実施報告: iOS 版再生状態の PC 経由 Discord Rich Presence 表示

- **Issue**: #177
- **基本計画**: [plan-基本計画-iOS版Discordプレゼンス表示-20261226015500.md](../plans/plan-基本計画-iOS版Discordプレゼンス表示-20261226015500.md)
- **PR 分割**:
  - PR 1（リレー＆基本計画）: #222（`feat/177-ios-discord-relay`、マージ済み）
  - PR 2（PC 側 Rust 実装）: #226（`feat/177-pc-ios-discord-presence`、`pc/` のみ、マージ済み）
  - PR 3（モバイル側 Flutter / iOS 実装）: 本 PR（`feat/177-ios-discord-presence`、`pc/` 非変更）
- **状態**: **要確認**（自動検証・共通暗号テストベクターは全通過。Cloudflare Workers リレー本番デプロイおよび実機 iPhone＋PC Kotone＋Discord による A3〜A6 目視確認が残件）

---

## 1. 実装概要

### PR 1（#222、マージ済み）: 専用 E2EE リレーサーバー（`relay/`）
- Cloudflare Workers + SQLite Durable Objects（`PcRelayDO`・`PairingSessionDO`）を新規実装。
- `pc_host_id` 単位で単一 `active_pair` を原子的に置換・失効（旧ペアへ即 `410 Gone`）、PC 単位の永続ペアリングレート制限と指数バックオフ、IP 非依存の試行上限・均一エラー応答（`404`/`403`）・150ms 下限を実装。
- 再生暗号文はメモリ上に最大 90 秒間のみ保持（永続保存なし）、再接続時は `remaining_ttl_ms` を付与し `age_ms >= 90_000` は配信せず破棄。

### PR 2（#226、マージ済み）: PC 側実装（`pc/`）
- 既定 Discord Application ID を `1585672125065199778`、既定表示名を `"Kotone"` へ統一し、カスタム表示名を PC 再生・iOS 共有カードの双方へ適用（A6）。
- `pc/src/ios_presence.rs` に Kotone SRP-6a-3072-SHA512（RFC 5054 3072-bit 群パラメータ）＋ HKDF-SHA256 ＋ ChaCha20-Poly1305、ペアリング WS／常時接続リレー WS、QR コード描画（`kotone://app/discord-pair?c=XXXX-XXXX`）、`vault` 保存・解除、`remaining_ttl_ms` に基づく有界クリア（トレイ格納中の `hidden_wait()` 起床含む）を実装。
- `resolve_effective_card()` で PC 再生優先・一時停止維持設定・Discord 無効時の iOS 非表示・90 秒／`end_ms + 15s`（尺不明時は 90 秒）自動クリアを統合し、`pc/locales/` と `pc/PRIVACY.md` を更新。

### PR 3（本 PR）: モバイル側実装（`lib/`・`ios/`・`test/`・ドキュメント）
- **暗号・モデル・リレー通信**:
  - `lib/features/discord_presence/domain/ios_discord_relay_models.dart`: `IosDiscordRelayConfig`（既定 `https://kotone-presence.hisameria.com`、`KOTONE_PRESENCE_RELAY_URL` 上書き可、HTTPS／ループバック検証）、8 文字コード正規化（`XXXX-XXXX`）、`kotone://app/discord-pair?c=XXXX-XXXX` 厳格パース、`IosDiscordPairingCredentials`、`IosDiscordPresencePayload`。
  - `lib/features/discord_presence/data/ios_discord_crypto.dart`: Kotone SRP-6a-3072-SHA512 クライアント側鍵交換・`M2` 定数時間検証・ChaCha20-Poly1305 復号／暗号化（`pc/src/ios_presence.rs` と同一の固定テストベクター 9 項目でバイト完全一致を検証）。
  - `lib/features/discord_presence/data/ios_discord_credential_store.dart`: iOS Keychain（`KeychainAccessibility.first_unlock`、`ios_discord_pair_credentials_v1`）専用保存（`SharedPreferences`・設定バックアップへ一切出さない、`dart:io` 非依存で Web ビルド互換）。
  - `lib/features/discord_presence/data/ios_discord_relay_client.dart`: `dio` ベースのリレークライアント（非 PII ログ `DeviceLog.write('discord_relay', ...)` のみ）。
- **状態制御・ホスト・ディープリンク**:
  - `lib/features/discord_presence/presentation/providers/ios_discord_relay_provider.dart`: 既定オフ設定 `IosDiscordSettingNotifier`（`ios_discord_presence_enabled_v1`）、`iosDiscordAvailableProvider`（iOS＋許可 URL）、`IosDiscordRelayController`（ペアリング、ローカル即時解除＋リレー失効、直列送信、単調 `seq` 永続化、`401`/`410` 受信時の自動資格情報破棄、非ブロッキングエラー処理）。
  - `lib/features/discord_presence/presentation/widgets/discord_presence_host.dart`: Android 直接 SDK 経路を無変更で維持しつつ、iOS では `listenManual` 駆動・400ms デバウンス・2000ms シーク検知・30 秒ハートビート・一時停止／停止／ステーション／トグルオフ時の即時クリア・`resumed` 再同期・オフ／未ペア時無通信（A1）を実装。
  - `ios/Runner/AppDelegate.swift`・`ios/Runner/SceneDelegate.swift`・`lib/features/discord_presence/presentation/widgets/ios_discord_pair_link_host.dart`・`ios_discord_pair_sheet.dart`: `kotone://app/discord-pair?c=XXXX-XXXX` でコード入力済みのペアリングシートを開く（自動送信なし、明示タップ必須、44pt 以上タップ領域）。
- **設定・バックアップ・プライバシー・18 ロケール**:
  - `account_sheet.dart`（`ConnectionsSettingsPage`）に iOS 向け Discord セクション（共有トグル・状態表示・ペアリング／破壊的確認ダイアログ付き解除）、`settings_backup_service.dart` に `ios_discord_presence_enabled_v1` 追加（資格情報は除外）、`privacy_page.dart` に iOS 向け E2EE リレー説明と Discord Privacy Policy リンクを追加。
  - `lib/core/app_message.dart`・`lib/l10n/app_message_l10n.dart`・18 ロケール ARB（新規 23 キー）・`lib/l10n/glossary.md`・`README.md`・`README.ja.md`・`docs/COMMON_SPEC.md` を更新。

---

## 2. 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A1 | iOS 共有トグル（既定オフ・永続化・バックアップ対応・オフ／未ペア時無通信） | 単体／ウィジェットテスト（`ios_discord_relay_controller_test.dart`, `settings_account_integration_test.dart`, `settings_backup_service_test.dart`） | PASS | `docs/verifications/verify-20261226033906.md` |
| A2 | 双方向明示ペアリング（ディープリンク非自動送信）・同一 PC 再ペアリング原子的置換・双方失効・未ペア／失効拒否・共通暗号ベクター | Vitest（`relay/test/relay.test.ts` 7 件）、Cargo test（`pc/src/ios_presence.rs`）、Dart テスト（`ios_discord_crypto_test.dart`, `ios_discord_relay_controller_test.dart`, `ios_discord_pair_sheet_test.dart`） | PASS | PR #222・PR #226・`docs/verifications/verify-20261226033906.md` |
| A3 | 共有オン・ペア済み・PC 稼働（非再生）・iPhone 再生中（別回線含む）で Discord プロフィールに `"Listening to Kotone"` 等を表示 | 実機手動確認（iPhone＋PC Kotone＋デプロイ済みリレー＋別アカウント／別端末） | **未検証** | 実機確認残件（下記 §4） |
| A4 | PC 再生優先・一時停止維持設定・PC 側 Discord オフ時の非表示 | Rust 単体テスト（`pc/src/discord.rs` `resolve_effective_card` 全組み合わせ）＋実機手動確認 | 自動 PASS / 実機 **未検証** | PR #226（`cargo test --locked` 1,581 件 PASS）／実機確認残件 |
| A5 | iPhone 一時停止／再開／シーク／曲変更／尺不明曲／ステーション除外・有界クリア（90 秒／曲終端+15 秒）・PC 終了／再起動時の非復活 | Vitest・Cargo test・Dart テスト（`ios_discord_relay_controller_test.dart`）＋実機手動確認（長時間バックグラウンド再生・機内モード・強制終了含む） | 自動 PASS / 実機 **未検証** | PR #222・PR #226・`docs/verifications/verify-20261226033906.md`／実機確認残件 |
| A6 | PC 既定表示名 `"Kotone"`・カスタム表示名の PC／iPhone 双方適用 | Rust 単体テスト（`pc/src/discord.rs`）＋PC 実機目視確認 | 自動 PASS / 実機 **未検証** | PR #226／実機確認残件 |
| A7 | 共有失敗（PC オフライン・リレー不通・失効）が再生を中断せず設定画面に状態表示 | Dart テスト（`ios_discord_relay_controller_test.dart`, `settings_account_integration_test.dart`） | PASS | `docs/verifications/verify-20261226033906.md` |
| A8 | アプリ内プライバシー説明（18 ロケール）・`README.md`・`README.ja.md`・`pc/PRIVACY.md` の記載 | `privacy_settings_widget_test.dart`・`test/l10n/` 一式（`arb_consistency_test.dart`, `hardcoded_japanese_test.dart`, `locale_final_acceptance_test.dart`, `rtl_layout_test.dart`） | PASS | `docs/verifications/verify-20261226033906.md` |
| A9 | 既存・新規テスト全通過 | PR 1: `npm test` (7/7)・`typecheck`、PR 2: `cargo test --locked` (1,581 passed)、PR 3: `ai-verify.ps1`（format・analyze・`flutter test` 全件） | PASS | PR #222・PR #226・`docs/verifications/verify-20261226033906.md` |
| R1 | 狭幅 360pt・RTL（ar）・文字倍率 1.3・横画面（915×412）・タップ領域 44pt 以上 | `ios_discord_pair_sheet_test.dart`, `settings_account_integration_test.dart`, `test/l10n/` レイアウト一式 | PASS | `docs/verifications/verify-20261226033906.md` |
| R2 | Android 直接 Discord Presence（#176）・動画・ステーション・TV キャスト非回帰 | `discord_presence_host_test.dart` および `flutter test` 全件 | PASS | `docs/verifications/verify-20261226033906.md` |

---

## 3. 監査記録

- 基本計画監査: 外部監査 Round 4 **APPROVE**（ユーザー承認済み）
- PR 1（#222、`relay/`）監査: Round 4 **APPROVE**（`ai-audit check` PASS・マージ済み）
- PR 2（#226、`pc/`）監査: Round 1 **APPROVE**（`ai-audit check` PASS・マージ済み）
- PR 3（本 PR、`lib/`・`ios/`・`test/` 等）監査: PR 作成後に実施・記録

---

## 4. 実機確認 残件・デプロイ手順・後続事項

### Cloudflare Workers リレーデプロイ（完了）
- `relay/wrangler.toml` で 1 階層サブドメイン `kotone-presence.hisameria.com`（`custom_domain = true`、Cloudflare 無料 Universal SSL 対応）を紐付け、`wrangler deploy` を実施。`GET https://kotone-presence.hisameria.com/v1/health` が `HTTP/1.1 200 OK {"ok":true}` を返すことを確認済み（2 階層サブドメイン `presence.kotone.hisameria.com` は無料 Universal SSL 非対応のため変更）。

### 実機確認 残件（A3〜A6）
1. **ペアリング（A2）**: PC 版 Kotone の Settings › Discord › iPhone / iPad (iOS) でコード＆QR を表示し、iOS 実機のカメラ（`kotone://app/discord-pair?c=...`）でシートが開き自動送信されないこと、明示タップでペアリング完了することを確認。
2. **Discord 表示（A3・A6）**: 共有オン・PC 非再生・iPhone 再生中（Wi-Fi およびモバイル回線）で、別アカウント／別端末から Discord プロフィールに `"Listening to Kotone"` と曲名・アーティスト・カバーアート・進捗（ボタンなし）が出ること、PC 自身の再生およびカスタム表示名上書きも反映されることを確認。
3. **優先順位（A4）**: PC 再生開始で PC 曲が優先し、PC 停止または一時停止（非表示設定）で再生中 iPhone 曲へ戻ること、PC の Discord オフで iPhone 共有も非表示になることを確認。
4. **状態追従・長時間バックグラウンド・有界クリア（A5）**:
   - iPhone 一時停止で即時消去、再開・シーク・曲変更で更新、尺不明曲でも 30 秒ハートビートで維持されること。
   - 画面ロックでの長時間バックグラウンド再生・複数曲遷移の継続性。
   - 機内モード／iOS 強制終了後に PC 稼働中かつリレー稼働中なら最大 90 秒（または曲終端 + 15 秒の短い方）以内に消去されること。
   - PC 終了で Discord 側から消去され、90 秒以上経過後の PC 再起動で古いカードが復活しないこと。
5. **再ペアリング・解除（A2・A7）**: 同一 PC で再ペアリングすると旧ペア側が自動で未連携（`revoked`）になり、解除・オフライン・リレー不通時も iPhone 再生が一切止まらないこと。

### 別リポジトリ残件（リポジトリ反映済み・本番切替待ち）
- 公式サイトリポジトリ（`Hisame1119/ytm-lyrics-site` PR #45・#47）にて `/privacy`（日英）へ iOS Discord 共有・`kotone-presence.hisameria.com` E2EE リレー記載をマージ済み（本番サーバーへのデプロイ切替は別途実施）。
