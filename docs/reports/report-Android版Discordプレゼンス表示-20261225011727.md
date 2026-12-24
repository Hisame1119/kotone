# Android 版 Discord Rich Presence 直接表示 実施報告

- Issue: #176 / ブランチ: `feat/176-android-discord-presence`
- 計画: [plan-基本計画-Android版Discordプレゼンス表示-20261225000500.md](../plans/plan-基本計画-Android版Discordプレゼンス表示-20261225000500.md)
- 状態: **要確認**（Discord アプリを入れた Android 実機での A2〜A5 が未検証）

## 実施内容

- 設定 > 連携に「Discord」のトグルを追加（既定オフ、Android かつ SDK 同梱ビルドのみ表示）。再生状態の同期、設定バックアップ、プライバシー説明、18 ロケールの文言を追加した。
- Discord Social SDK 1.11 を使うネイティブ層を追加。アカウント連携は使わない。
- SDK 本体は公開リポジトリに含めず、未配置なら no-op スタブでビルドする。
- Application ID（公開情報）はコードの既定値とし、`KOTONE_DISCORD_APP_ID` で上書きできる。

## Step 0（SDK 実物の確認結果）

| 項目 | 結果 |
| :--- | :--- |
| Prefab | `discord_partner_sdk::discord_partner_sdk`、STL は none（C ABI） |
| ABI | arm64-v8a / armeabi-v7a / x86 / x86_64。Flutter に合わせ x86 は対象外 |
| 時刻の単位 | Unix エポックからのミリ秒 |
| 種別・表示名 | `SetType` / `SetName` / `SetStatusDisplayType` あり。SDK 内の説明は「実質 Playing 向け」で、Listening の表示は実機確認が必要 |
| 初期化 | `DiscordSocialSdkInit.setEngineActivity(activity)`。呼ぶとネイティブライブラリを読み込む |
| マニフェスト | マイク・Bluetooth・音声設定の権限、外部公開の OAuth 画面、マイク用サービスを持ち込む |
| 使用した `.aar` | release 版、SHA-256 `4001d396ee59ee5883440811c965993e63b0c4b7c0010f0d164b84e8508ed978` |

## 計画からの変更点

- 不要な権限・画面・サービスをマニフェストで除去した（計画時は未把握）。公式ドキュメントも、音声機能を使わない場合の権限の除去を認めている。
- コールバック処理は専用スレッドではなくメインスレッドで 200ms ごとに行う。SDK の呼び出しが 1 スレッドにそろい、排他制御が要らないため。
- SDK の読み込みは最初の送信時まで遅らせた。オフの利用者には影響しない。
- 送信失敗時と消去の 3 秒後に接続を解放し、次の送信でつなぎ直す。
- Flutter エンジンの終了時は Dart 側から消去できないため、ネイティブ側で消去する。
- 曲 B の送信中に曲 A へ戻ると B のカードが残る競合を、再現テストを先に書いて修正した。
- 監査 Round 1 の指摘（送信前の記録を待つ間に設定をオフにすると 1 回送信される）も、再現テストを追加して修正した。

## 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A1 | トグルの既定オフ・保存・オフ時は送信なし | 単体・ウィジェットテスト、エミュレーターで切替後に再起動 | PASS | 再起動後もオンを保持 |
| A2 | Discord プロフィールへの表示 | Android 実機 | 未検証 | Discord 導入済みの端末が必要 |
| A3 | 連携フローなし・Discord 未導入でも継続 | APK のマニフェスト確認、エミュレーターで送信と消去を反復（リリースビルド） | 一部 PASS | 失敗を返すだけで異常終了なし。再生中の確認は未検証 |
| A4 | 一時停止・再開・シーク・曲変更・停止 | 単体テスト | 一部 PASS | 実機は未検証 |
| A5 | バックグラウンドと残ったカードの解消 | 単体テスト | 一部 PASS | 実機は未検証 |
| A6 | プライバシー説明 | ウィジェットテスト・18 ロケール整合テスト | PASS | `test/features/settings/`・`test/l10n/` |
| A7 | 整形・解析・全テスト、APK ビルド | `ai-verify.ps1`、SDK あり（debug / release）・なし（release）、必須指定で未配置なら失敗 | PASS | ビルド 3 通り成功、必須指定時は想定どおり停止 |
| R1 | 360pt・RTL・文字 1.3 倍・横画面 | ウィジェットテスト | PASS | `settings_account_integration_test.dart` |
| R2 | 他プラットフォームの回帰なし | 全テスト | PASS | iOS / Windows の実ビルドは未実施 |

- APK の権限は SDK あり・なしで同一（追加なし）。
- APK サイズ（release、全 ABI）: 83.6MB → 108.0MB（+24.4MB）。

## 残件

- Android 実機での A2〜A5（マージ前に必須）。
- リリースタグの前に、CI 用の Secrets `DISCORD_SOCIAL_SDK_AAR_URL` と `DISCORD_SOCIAL_SDK_AAR_SHA256`（必要なら `DISCORD_SOCIAL_SDK_AAR_TOKEN`）を登録する。未登録のままタグを打つと Android ビルドが失敗する。
- CI の変更は未実行。
- 公式サイトのプライバシーページへの追記（別リポジトリ）。
