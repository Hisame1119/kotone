# README ヘッダー Candy + Sunset 透過アイコン刷新 実施報告

- 作成日: 2026-12-25
- 関連 Issue: #142（GitHub README ヘッダー連動更新）
- 対象ブランチ: `docs/142-readme-header-sunset`
- 状態: 完了

## 1. 変更概要
- [assets/branding/readme_header.png](../../assets/branding/readme_header.png)（1600×667）の旧 Classic（Note Line）＋Rose ドットのヘッダー画像を刷新。
  - 左上ブランドアイコンを白角丸枠なしの背景透過 Candy + Sunset ディスク（`assets/branding/app_icon_white.png` 由来、直径 86px、ワードマーク `kot♪ne` との比率・左端整列に調整）＋暖色 Sunset グローへ差し替え。
  - 左下プラットフォームピル（`iOS · Android · Windows`）のインジケータドットを Rose から Sunset（`#FF6B35`）へ統一。

## 2. 検証証跡
| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| 1 | `readme_header.png` が 1600×667 の PNG で、白角丸枠なし・背景継ぎ目なし・Sunset ドットになっている | 生成画像を目視確認・寸法確認 | PASS | 1600×667 PNG、白外枠なし・透過合成済み（直径 86px、`#FF6B35` ドット） |
| 2 | 既存の静的解析・フォーマット・テストがすべて通る | `ai-verify.ps1`（`dart format` / `flutter analyze` / `flutter test`） | PASS | `docs/verifications/` に記録 |

## 3. 監査
- 監査省略（小規模）: 画像アセット 1 件と実施報告・索引の更新のみ（仕様・公開 API・依存・CI・永続化変更なし）。

## 4. 残件・ロールバック
- 残件なし（Issue #142 本体の実機確認は継続中のため Issue は開いたまま維持）。
- ロールバック: 本 PR のマージコミットを `git revert` するだけで旧 `assets/branding/readme_header.png` へ戻せる。
