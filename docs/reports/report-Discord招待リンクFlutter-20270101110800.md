# Discord コミュニティ招待リンク（Flutter）実施報告

- Issue: #474、状態: 要確認（実機確認残件）
- 計画: docs/plans/plan-基本計画-Discord招待リンク-20270101110000.md

## 変更

- `lib/core/discord_invite.dart`: 招待 URL の設定値 1 か所と共通仕様の検証器（https、`discord.gg/<code>` / `discord.com/invite/<code>` のみ、userinfo・ポート・query・fragment 不可、空・不正は非表示）
- About 画面: Discord アイコン（Material Icons、追加アセットなし）＋「Discordコミュニティに参加」行、外部アイコン付き、テスト用差し替え口あり
- 開くのに失敗したら「リンクを開けませんでした」を一時メッセージで表示。既存の外部リンク処理は不変
- 新規文言 2 キーを 18 ロケールへ追加し生成

## 検証証跡

| 基準 | 方法 | 結果 |
| --- | --- | --- |
| 表示（設定値あり） | widget テスト | 合格 |
| 非表示（空・空白・不正） | widget テスト＋検証器テスト | 合格 |
| タップで招待 URL を開く | widget テスト（差し替え） | 合格 |
| 失敗時にメッセージ | widget テスト | 合格 |
| 18 ロケール整合・日本語直書きなし | arb_consistency / hardcoded_japanese | 合格 |
| 全体 | ai-verify.ps1（format / analyze / test） | 合格（format 16s / analyze 17s / test 338s） |
| 実機（iOS/Android/Web/TV） | 未実施 | 要確認 |

## 残件

- PC 版とサイトフッターは別 PR。#474 は全マージ後に手動クローズ
- 実機での表示・タップ・TV フォーカス確認
