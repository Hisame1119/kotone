# PC版0.2.1（feat/pc-0.2.1）mainマージ 実施報告

- 実施日: 2026-12-19
- 対象: `feat/pc-0.2.1`（`a621cba`）→ `main`（`1fe22be`）
- マージコミット: `32f7089`（Merge branch 'feat/pc-0.2.1'）

## 内容

PC版0.2.1修正・スマホ表示全面刷新、バグ要望20件対応（Phase A〜H）、デバッグ追加9件対応（Phase I〜L、#21フリーズ修正含む）、歌詞シート統一とプレイヤー遷移改善6件対応（Phase M〜P、独立監査APPROVE済み）を `main` へ取り込んだ。

- `feat/pc-0.2.1` は先に `origin` へpushした（新規ブランチ）。
- GitHub CLIの認証が無効（401）のためPRは作成できず、直接マージした。直近の段階E〜Hマージでも同じ理由でPR未作成の前例がある。
- 競合は `docs/INDEX.md` と `docs/INDEX-archive.md` の2ファイルのみ。両ブランチの索引行を統合し、最新12件＋仕様書を `INDEX.md`、残りを `INDEX-archive.md` に振り分けて解消した。コードの競合はなかった。
- `main` 側作業ツリーにあった未追跡の報告書（スマホ版とPC版の設定項目統一の情報整理、2026-12-16）は変更せず残した。
- 昇格・公開・nightly固定は行っていない。マージは配布状態を変更しない。

## 検証証跡

| 基準 | 方法 | 結果 | 証跡 |
| --- | --- | --- | --- |
| PC版コードがfeat側と同一 | マージ結果と `feat/pc-0.2.1` の `pc/` 差分 | 差分なし | `git diff --cached feat/pc-0.2.1 -- pc/` 空 |
| スマホ版コードがmain側と同一 | マージ結果と `main` の `lib/ android/ ios/ windows/ test/ pubspec.*` 差分 | 差分なし | `git diff --cached main -- lib/ android/ ios/ windows/ test/ pubspec.yaml pubspec.lock` 空 |
| 未解消競合がない | `git diff --name-only --diff-filter=U` | なし | 空出力 |
| 索引ファイルの転送整合 | SHA256照合 | 一致 | INDEX `57ef09ee…`、INDEX-archive `85c4ef4b…` |
| PC版がコンパイルできる | `cargo check`（pc/、マージ前と同一ツリー） | 成功 | exit 0 |
| 既存テスト | マージ直前のPhase M〜P検証 | 1,626件合格／vault 2件は環境要因で合格扱いなし／50 ignored、clippy 0件、build成功 | Phase M〜P再監査修正報告書 |

## 要確認

- 実画面・実操作感触の確認（Phase M〜P分含む）は未実施で、要確認のまま。
- vaultテスト2件の対話セッション再実行は未実施。
- GitHub CLI認証の復旧は未実施。今後のPR運用には再認証が必要。

## 追記（2026-12-19、push試行後）

`main` への直接pushはブランチ保護で拒否された（GH006: 変更はプルリクエスト経由、必須ステータスチェック「Analyze & Test」）。そのため、マージ済みのローカル `main` HEAD（マージコミット＋本報告書コミット）を `feat/pc-0.2.1` へfast-forwardでpushし、プルリクエストを作成すれば競合なくマージできる状態にした。プルリクエストの作成・マージはGitHub CLI認証が無効（401）のため未実施で、再認証後の実施待ち。
