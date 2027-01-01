# Discord コミュニティ招待リンク（PC）実施報告

- Issue: #474、状態: 要確認（Windows 実画面確認残件）
- 計画: docs/plans/plan-基本計画-Discord招待リンク-20270101110000.md（Flutter PR 側）

## 変更

- `pc/src/discord_invite.rs`: 設定値 1 か所、共通仕様の検証器、結果を返す opener（Windows/macOS/Linux、spawn 失敗はトースト）
- Settings › About: Discord 行＋「Discordコミュニティに参加」ピル（設定検索・キーボードフォーカス・読み上げ名は既存ピルの仕組み）
- ftl ja/en に 3 キー追加、他ロケールは en フォールバック

## 検証証跡

| 基準 | 方法 | 結果 |
| --- | --- | --- |
| 検証器（表示／非表示） | cargo test discord_invite（3 件） | 合格 |
| i18n 整合 | cargo test i18n（14 件） | 合格 |
| Windows 実画面・実クリック | 未実施 | 要確認 |

## 残件

- Windows 実画面確認、サイトフッターは別リポジトリ PR
