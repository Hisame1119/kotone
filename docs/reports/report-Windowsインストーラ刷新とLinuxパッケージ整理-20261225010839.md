# Windows インストーラ刷新と Linux パッケージ名整理 実施報告

- **Issue / PR**: #179 / #181
- **計画**: [plan-基本計画-Windowsインストーラ刷新とLinuxパッケージ整理-20261225000212.md](../plans/plan-基本計画-Windowsインストーラ刷新とLinuxパッケージ整理-20261225000212.md)
- **状態**: 要確認（報告時点で Windows x64 / ARM64 と Linux の実ビルドが CI で実行中。3 つの合格をマージの条件とする）

## 実施内容

- **アイコン**: 共通の Candy + Sunset マスターから `kotone.ico` / `kotone.png` を作り、インストーラ・実行ファイル・Linux パッケージで使う。アプリ内で選べる `icon.ico` は変えていない。
- **言語**: 20 言語。`hi-IN`・`id-ID`・`ro-RO` は上流の文面が未完のため英語。対応表は `pc/installer/README.md`。
- **流れ**: 利用注意事項 → GPL-3.0（英語原文・同意必須）→ 以降は標準。デスクトップアイコンは既定でチェック済み。
- **外観**: 標準ウィザードに、Windows のライト／ダークへ追従する画像を追加。
- **Linux**: パッケージ名・パス・メニュー・URL を Kotone に統一。旧 `ytm-rs` パッケージの置換を宣言し、`install.sh` は旧配置物だけを片付ける。
- **CI**: Windows x64 / ARM64 と Linux のビルドを PR でも実行（アップロードはしない）。構文・言語・画像・`install.sh`・Nix の検査ジョブを追加。

## 計画からの変更・補足

- 再現できるように `generate_assets.py`（画像生成）と `build_installer.ps1`（Inno Setup の固定とコンパイル）を追加した。CI の x64 / ARM64 はこの 1 本を共用する。
- Inno Setup 6.7.1 がない環境では、Chocolatey ではなく公式配布物を SHA-256 で照合して一時フォルダへ展開する。
- 3 つのパッケージから、上流の番号付け事情によるエポックを外した（計画は deb のみ）。パッケージ名が変わり不要になったため。
- 各 Linux パッケージに `NOTICE` を同梱した。名前と URL から上流表記が消えるため、帰属表示を残す。
- `install.sh` は、旧フォルダに `data`（ポータブル版の設定）があればフォルダごとは消さない。旧自動起動は、旧配置先を指すときだけ消す。
- ようこそページは Inno Setup の既定どおり表示しない（従来と同じ）。サイドバナーは完了ページに出る。
- ARM64 インストーラは CI で作って検査するだけで、配布はしない。

## 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A1 | 新アイコンへ統一 | `verify_installer.py`（旧参照なし・ICO 8 サイズ）、ウィザード目視 | PASS | CI「Check PC packaging」 |
| A2 | 20 言語と英語フォールバック | 全 20 言語を 6.7.1 の `Default.isl` と照合（欠損・空欄なし）、日・アラビア・タイ・繁体字・独を目視。文面を 1 つ空にすると検査が失敗することも確認 | PASS | `verify_installer.py --inno-dir` |
| A2 | ARM64 の拒否文 | ARM64 版を x64 で起動し、日本語の案内で終了することをログで確認 | PASS | ローカル実行 |
| A3 | 注意事項 → ライセンス同意 | ウィザードを操作して順序と「同意しない」で進めないことを確認。`LICENSE` / `NOTICE` 同梱を検査 | PASS | ローカル実行、`verify_installer.py` |
| A4 | ブランド画像と色 | ライト／ダークを目視（サイドバナーは一時的に、ようこそページを出した確認用ビルドで表示） | PASS | ローカル実行 |
| A5 | デスクトップアイコン既定オン | タスクページでチェック済みを目視、ショートカットの紐付けを検査 | PASS | ローカル実行、`verify_installer.py` |
| A6 | 既存動作の維持 | `AppId`・権限・`kotone://`・起動・掃除の各行を検査 | PASS | `verify_installer.py` |
| A7 | Linux の旧名なし | `pc/linux/`・`flake.nix` の旧名検査、Nix 評価 | PASS | CI「Check PC packaging」 |
| A7 | tarball の中身 | CI で梱包後のファイルを検査 | 未検証（CI 実行中） | CI「Build Linux PC」 |
| A8 | 旧パッケージからの移行 | 置換宣言の検査。`install.sh` を使い捨てホームで 2 通り実行し、旧物の削除と設定の保持を確認 | PASS | CI「Check PC packaging」 |
| A9 | 実アプリでのインストーラ生成 | x64 / ARM64 を CI でビルド | 未検証（CI 実行中） | CI「Build Windows PC」「… ARM64」 |
| A9 | 構文・既存テスト | `sh -n` / `bash -n`、`cargo test` 1,567 件、`ai-verify`（整形・解析・Flutter テスト） | PASS | CI、ローカル実行 |

`.deb` / `.rpm` / Arch / AppImage の実ビルドは CI の対象外（Issue のスコープ外）で、構文と記述の検査までである。

## 残件

- `pc/src/update.rs` と `pc/src/appicon.rs` は、Linux で旧名のファイル（`ytm-rs-*`、`/usr/lib/ytm-rs/`、`ytm-rs.desktop`）を探す。新しい名前のパッケージでは、メニューのアイコン変更、別形式の検出、更新ファイルの照合が効かない可能性がある。アプリ本体の変更のためスコープ外とし、別 Issue の候補とする。
- PR でも PC 版をビルドするため、モバイルだけの PR でも CI が長くなる。

## 監査

結果は PR #181 のコメントに監査役が記録する。
