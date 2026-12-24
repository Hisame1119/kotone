# Windows インストーラ刷新と Linux パッケージ名整理 基本計画

- **対象 Issue**: Hisame1119/kotone#179（関連: #142）
- **ブランチ / worktree**: `feat/179-pc-installer-redesign` / `~/Developments/.worktrees/kotone/179-pc-installer-redesign`
- **作成日**: 2026-12-25
- **見込みの規模**: 約 23 ファイル、変更行数 約 1,800 行（うち Inno Setup 上流由来 `.isl` 3 ファイル約 1,080 行を除く実質変更 約 720 行、`docs/plans/`・`docs/reports/`・`docs/INDEX.md`・`docs/INDEX-archive.md` を除く）

---

## 1. 目的

PC 版 Kotone（`pc/`、GPL-3.0-only）の Windows インストーラと Linux パッケージ群について、アプリ本体の機能・UI を変更せずに以下を達成する。

1. Windows インストーラおよび Windows 実行ファイル（`kotone.exe`）のアイコンを #142 の Candy + Sunset 新アイコンへ統一する。
2. Windows インストーラのウィザードを `pc/locales/`（23 言語）に可能な限り合わせた多言語対応（ARM64 非対応アーキテクチャエラー・利用注意事項を含む）とし、カバーできない言語のフォールバックを明文化する。
3. ライセンス同意画面（GPL-3.0 英語原文・同意必須）の**前**に短い Kotone 利用注意事項ページを追加する。
4. 標準ウィザード形状を維持したまま、Kotone の Sunset ブランド画像・カラー（OS ライト／ダーク動的追従）を適用する。
5. デスクトップアイコン作成タスクを既定チェック済み（解除可能）にし、既存インストール動作（`AppId`・ユーザー単位既定・`kotone://` プロトコル・起動・アンインストール掃除）を回帰なく維持する。
6. Linux パッケージ群（`.desktop`・`rpm.sh`・`deb.sh`・`arch.sh`・`appimage.sh`・`install.sh`・`package.nix`・`portable.txt`・`flake.nix`）および CI ポータブル tarball から `YT Music` / `ytm-rs` の利用者向け残存表記を一掃し、旧名パッケージからの移行で重複や設定消失が起きないようにする。

---

## 2. 現行コード調査結果と Issue 記載との差異

現行 `main` を実コードおよび CI 実行環境で確認した結果（`file:line`）:

| 項目 | 確認結果（実コード） | Issue 記載との差異・注意点 |
| :--- | :--- | :--- |
| Windows インストーラ | `pc/installer/kotone.iss:1,27` に上流名、`42` に `WizardStyle=modern`、`43` に `..\assets\icon\icon.ico`、`46` に `LicenseFile=..\LICENSE`、`48-51` に英語固定 ARM64 メッセージ、`54` に `Flags: unchecked`、`[Languages]` なし | 記載どおり。加えて Inno Setup 組み込みの `wpInfoBefore` はページ順が `wpLicense` の**後**であるため、A3 を満たすには `[Code]` で `CreateOutputMsgMemoPage(wpWelcome, ...)` を使う必要がある。 |
| Windows 実行ファイルアイコン | `pc/build.rs:3,12` が `assets/icon/icon.ico` を参照 | **重要**: `pc/src/appicon.rs:75` も `CLASSIC`（`Current + Rose`）用に `../assets/icon/icon.ico` を `include_bytes!` している。`icon.ico` を上書きするとアプリ内代替アイコンが変わるため、新アイコンは別ファイル（`pc/assets/icon/kotone.ico` / `kotone.png`）として追加し参照先を切り替える。 |
| #142 Candy + Sunset マスター | `assets/icons/in_app/ytm_sunset.png`（256×256 RGBA 透過）が `main` に存在。`assets/branding/app_icon.png` は 1024×1024 RGB 白背景（非透過） | 透過が必要な `.ico` / Linux アイコン PNG には透過 RGBA の `assets/icons/in_app/ytm_sunset.png`（および `tool/icon_variants/svg/ytm/sunset.svg`）を基準とする。 |
| CI の Inno Setup と言語 | `windows-latest` の実ログで **Inno Setup 6.7.1** を確認。`pc/locales/` は 23 言語。6.7.1 標準同梱 `.isl` は 17 言語のみ対応（`zh-CN`, `zh-TW`, `hi-IN`, `id-ID`, `ro-RO`, `vi-VN` は非同梱） | `jrsoftware/issrc` のうち `ChineseSimplified.isl`・`ChineseTraditional.isl`（Inno Setup 7 公式昇格）・`Vietnamese.isl` は 6.7.1 全 289 キー欠損ゼロ。`Indonesian.isl`（19 欠損）・`Romanian.isl`（23 欠損）・`Hindi.islu`（66 欠損）は未完。 |
| Linux パッケージ群 | `pc/linux/ytm-rs.desktop:3-12`、`rpm.sh`、`deb.sh`、`arch.sh`、`appimage.sh`、`install.sh`、`package.nix`、`portable.txt` に `ytm-rs` / `YT Music` / 上流 URL が残存 | 追加発見: ① `pc/flake.nix:19-25` にも `ytm-rs` と `/bin/ytm-rs` が残存、② `pc/Cargo.toml:2` のバイナリ名は既に `kotone` であり `arch.sh:66` の `/src/target/release/ytm-rs` は現行バイナリ名と不整合、③ `pc/src/main.rs:156,636` と `pc/src/autostart.rs:121` は既に `with_app_id("kotone")`・`~/.local/share/kotone`・`autostart/kotone.desktop` を使用（`install.sh:29,32` と `portable.txt:5` の記載が古い）。 |
| `pc/src/` 内の旧名残存 | `pc/src/update.rs:270-327`（他形式検出 `/usr/lib/ytm-rs/*.txt`・Linux 更新アセット名）と `pc/src/appicon.rs:684-688`（`ytm-rs.desktop`）に旧名あり | 本 Issue は「アプリ本体の動作変更はスコープ外」のため触らず、別 Issue 候補として明記する。 |
| CI ワークフロー | `.github/workflows/ios-build.yml:482-735` | **Issue 記載との差異**: ① `build-windows-desktop` は x64 のみで ARM64 ビルドが存在しない、② `build-windows-desktop` と `build-linux-desktop` は `pull_request` ではスキップされる、③ `pc/linux/*.sh` の構文チェックステップが存在しない。 |

---

## 3. 決定事項

1. **対応言語（20 言語対応＋3 言語英語フォールバック）**:
   - Inno Setup 6.7.1 標準同梱 17 言語（`en-US`, `ar`, `de-DE`, `es-ES`, `fr-FR`, `he-IL`, `it-IT`, `ja-JP`, `ko-KR`, `nl-NL`, `pl-PL`, `pt-BR`, `pt-PT`, `ru-RU`, `th-TH`, `tr-TR`, `uk-UA`）は `compiler:Default.isl` / `compiler:Languages\*.isl` を使用。
   - 6.7.1 の全 289 メッセージが欠損ゼロの 3 言語（`zh-CN`: `ChineseSimplified.isl`、`zh-TW`: `ChineseTraditional.isl`、`vi-VN`: `Vietnamese.isl`）は上流 `jrsoftware/issrc` から著作権表記・ライセンス条件を保持したまま `pc/installer/languages/` へ同梱（UTF-8 BOM 付きで Inno Setup 6 Unicode 互換を保証）。
   - 上流メッセージファイルが未完の 3 言語（`hi-IN`, `id-ID`, `ro-RO`）は英語（`en-US`）へフォールバックする。23 言語すべての対応表とフォールバック規則を `pc/installer/README.md` と `pc/installer/kotone.iss` のコメントに記載する。
   - `LanguageDetectionMethod=uilanguage` と `ShowLanguageDialog=auto` を設定し、OS の表示言語に一致する言語を自動選択しつつ切り替え可能にする。
2. **利用注意事項ページの配置と文面**:
   - `[Code]` の `InitializeWizard` で `CreateOutputMsgMemoPage(wpWelcome, ...)` を生成し、`wpWelcome` → **利用注意事項ページ** → `wpLicense`（`..\LICENSE` 英語原文・同意必須）→ `wpSelectDir` → `wpSelectTasks` → `wpReady` → `wpInstalling` → `wpFinished` の順にする。
   - 本文は UTF-16 Unicode 文字化けを防ぐため `CreateOutputMsgMemoPage` の `AMsg` 引数には空文字列を渡し、`NotesPage.RichEditViewer.Text := CustomMessage('UsageNotesBody')` で設定する（`pc/installer/messages.iss` に全 20 言語のタイトル・説明・サブキャプション・本文および ARM64 用 `WindowsVersionNotSupported` を定義）。
   - 文面は簡潔に 4 点とする: ① YouTube / YouTube Music / Google の非公式クライアントであること、② GNU GPL v3.0 ライセンスで提供され `grapedjuice/ytm-rs` をベースとしていること、③ 次画面で GPL-3.0 全文を確認・同意する必要があること、④ 不具合・要望の報告先（`https://github.com/Hisame1119/kotone/issues`）。`pc/PRIVACY.md` の同梱・リンクはスコープ外のため含めない。
3. **新アイコンアセット**:
   - `pc/assets/icon/kotone.ico`（16/20/24/32/48px 32bit DIB + AND マスク、64/128/256px PNG、計 8 サイズ。`pc/src/appicon.rs:51-53` と同じ形式）と `pc/assets/icon/kotone.png`（256×256 RGBA）を `assets/icons/in_app/ytm_sunset.png` から生成する。
   - `pc/assets/icon/icon.ico` / `icon.png` は `pc/src/appicon.rs:75` 互換のため変更・削除しない。
4. **ウィザード外観（ブランド画像・カラー）**:
   - `WizardStyle=modern dynamic`（Windows のライト／ダーク自動追従）を採用。
   - #142 正規 Sunset パレット（ライト: `#FFF7F2`〜`#FCE1C8` 背景＋`#FF5E1A` アクセント、ダーク: `#26110D`〜`#141418` 背景＋`#FF6B35` アクセント）で高 DPI PNG を生成し `pc/installer/assets/` へ配置する:
     - `wizard-banner-light.png`（328×628、164:314 比率、ライト用サイドバナー: Sunset グラデーション＋Candy Sunset アイコン＋Kotone ロゴ帯）
     - `wizard-banner-dark.png`（328×628、164:314 比率、ダーク用サイドバナー）
     - `wizard-small.png`（128×128、1:1 比率、透過 Candy Sunset アイコン）
   - `WizardImageFile` / `WizardImageFileDynamicDark` / `WizardSmallImageFile` / `WizardSmallImageFileDynamicDark` / `WizardImageStretch=yes` / `WizardImageBackColor=$F2F7FF`（BGR: `#FFF7F2`） / `WizardImageBackColorDynamicDark=$0D1126`（BGR: `#26110D`）を設定する。
5. **デスクトップアイコンと既存挙動の維持**:
   - `[Tasks]` の `desktopicon` から `Flags: unchecked` を外し既定チェック済み（解除可能）にする。`[Icons]` の `{autodesktop}\{#AppName}` は `Tasks: desktopicon` のまま維持。
   - `AppId={{9A6E4D12-5C8B-4E73-A10F-3B8E2C6D1A09}`、`PrivilegesRequired=lowest`、`PrivilegesRequiredOverridesAllowed=dialog`、`kotone://` レジストリ登録、`[Run]` インストール後起動、`[UninstallDelete]`、同梱ファイル（`kotone.exe`, `README.md`, `LICENSE`, `NOTICE`）は変更しない。
   - `AppPublisher=Kotone`、ヘッダコメントも Kotone 向けに整理（上流クレジットは `NOTICE`・`LICENSE`・`README.md`・利用注意事項に残す）。
6. **Linux パッケージ整理と移行（A7・A8）**:
   - `pc/linux/ytm-rs.desktop` を `pc/linux/kotone.desktop` へ改名し、`Name=Kotone`、`Exec=kotone %u`、`Icon=kotone`、`StartupWMClass=kotone`、`MimeType=x-scheme-handler/kotone;` に更新。
   - `rpm.sh`・`deb.sh`・`arch.sh`・`appimage.sh`・`install.sh`・`package.nix`・`portable.txt`・`flake.nix` のパッケージ名・インストール先（`/usr/lib/kotone/kotone`, `/usr/bin/kotone`, `~/.local/lib/kotone/kotone` 等）・アイコン（`pc/assets/icon/kotone.png` → `kotone.png`）・ライセンス配置先・URL（`https://github.com/Hisame1119/kotone`）・説明文を Kotone に統一。
   - 更新挙動マーカーファイル（`rpm.txt`, `deb.txt`, `pacman.txt`, `appimage.txt`, `install.txt`, `portable.txt`）はファイル名を維持して新バイナリ隣に配置し、本文中のアプリ名を `Kotone`（および `portable.txt` の通常保存先案内を `~/.local/share/kotone`）へ更新する。
   - 旧名 `ytm-rs` からのアップグレード置換宣言:
     - `deb.sh`: `Package: kotone`、`Replaces: ytm-rs`、`Conflicts: ytm-rs`、`Maintainer: Kotone <https://github.com/Hisame1119/kotone>`、`Homepage: https://github.com/Hisame1119/kotone`（新パッケージ名のため `ytm-rs` 由来の `2.0.*` 対策エポックは不要）。
     - `rpm.sh`: `Name: kotone`、`Obsoletes: ytm-rs`、`Conflicts: ytm-rs`（旧 `ytm-rs` の `Epoch: 1` を含む全版を置換）。
     - `arch.sh`: `pkgname=kotone`、`replaces=('ytm-rs')`、`conflicts=('ytm-rs')`、ビルド済みバイナリ参照を `/src/target/release/kotone` へ修正。
     - `install.sh`: インストール時に旧 `$data/applications/ytm-rs.desktop`・旧 `$data/icons/hicolor/256x256/apps/ytm-rs.png`・旧 `$HOME/.local/lib/ytm-rs`・旧 `$HOME/.local/bin/ytm-rs`（`$HOME/.local/lib/ytm-rs` を指すシンボリックリンクの場合のみ安全削除）・旧 autostart `ytm-rs.desktop` を掃除する。`--uninstall` では `kotone` 配置物と `autostart/kotone.desktop` を削除し、`$data/kotone`（および `$data/ytm-rs`）の設定とキーリングのサインイン情報には一切触れない。
7. **CI 検証とビルド（A9）**:
   - `.github/workflows/ios-build.yml` の `build-linux-desktop` を `pc/assets/icon/kotone.png` と `pc/linux/kotone.desktop` の直接コピーに更新（`sed` 書き換え廃止）し、tarball 内の `kotone.desktop`（`Name=Kotone` / `Exec=kotone %u` / `Icon=kotone` / `StartupWMClass=kotone` / `MimeType=x-scheme-handler/kotone;`）・`kotone.png`・マーカー非混入を検査する。
   - **Windows x64 / ARM64 実ビルドとインストーラ生成**:
     - `build-windows-desktop`（`windows-latest`、x64）に加え、実 ARM64 バイナリをネイティブビルドする `build-windows-arm64-desktop`（`windows-11-arm`、ターゲット `aarch64-pc-windows-msvc`）を追加し、`cargo build --release --target aarch64-pc-windows-msvc --manifest-path pc/Cargo.toml` 後に `iscc /DArm64 "/DAppVersion=$env:DISPLAY_VERSION" pc/installer/kotone.iss` で実 ARM64 インストーラ（`kotone-setup-<version>-arm64.exe`）を生成・検証する。
     - `pull_request` イベントでも `build-windows-desktop`・`build-windows-arm64-desktop`・`build-linux-desktop` のビルドとパッケージ検証を実行し、成果物の暗号化・アップロード・GitHub Release 添付のみ `github.event_name != 'pull_request'`（およびリリースはタグ条件）でガードする。これにより PR 時点で実ビルド成果物による A9 検証を完結させる。
   - **Inno Setup 6.7.1 バージョン固定・検証**:
     - x64 / ARM64 両 Windows ジョブで `iscc` 実行前に `ISCC.exe` のバージョンを検証するステップを追加する。`ISCC.exe` が未導入（例: `windows-11-arm` イメージ構成差）の場合のみ Chocolatey 等でピン留め版 `6.7.1` を導入し、最終的に `ISCC.exe` のバージョンが `6.7.1` でない場合および `iscc` の終了コードが非 0 の場合は即座にジョブを失敗させる（従来の `Write-Warning` スキップを廃止）。
   - **プリプロセッサ `/DBinDir` 定義と検証**:
     - `pc/installer/kotone.iss` の `BinDir` 定義を `#ifndef BinDir` で保護する:
       ```iss
       #ifdef Arm64
         #define Arch "arm64"
         #define Suffix "-arm64"
         #ifndef BinDir
           #define BinDir "..\target\aarch64-pc-windows-msvc\release"
         #endif
       #else
         #define Arch "x64compatible"
         #define Suffix ""
         #ifndef BinDir
           #define BinDir "..\target\release"
         #endif
       #endif
       ```
     - CI では通常ビルド（x64: `iscc /DAppVersion=... pc/installer/kotone.iss`、ARM64: `iscc /DArm64 /DAppVersion=... pc/installer/kotone.iss`）に加えて、`/DBinDir=...` 明示指定でのコンパイルも確認し、通常経路と上書き経路の双方で衝突・未定義が起きないことを保証する。
   - **Linux スクリプト・Nix・インストーラ整合検証**:
     - `build-linux-desktop`（または専用 Ubuntu 検証ステップ）で以下を実行する:
       1. シェル構文チェック: `sh -n pc/linux/rpm.sh pc/linux/deb.sh pc/linux/appimage.sh pc/linux/install.sh` と `bash -n pc/linux/arch.sh`。
       2. Nix 構文・flake 評価検証: `cachix/install-nix-action` で Nix をセットアップし、`nix-instantiate --parse pc/flake.nix pc/linux/package.nix` および `nix flake metadata path:./pc`、`nix eval --raw path:./pc#packages.x86_64-linux.kotone.pname`（=`kotone`）、`nix eval --raw path:./pc#packages.x86_64-linux.default.meta.mainProgram`（=`kotone`）、`nix eval --raw path:./pc#apps.x86_64-linux.default.program`（末尾 `/bin/kotone`）を検証する。
       3. `python3 pc/installer/verify_installer.py` による 20 言語 `.isl` キー充足・`messages.iss` 空欄/プレースホルダ無し・アセット寸法・`pc/linux/` 旧名残存・`install.sh` サンドボックス実行検証。

---

## 4. 変更対象ファイル一覧

### 新規作成
- `pc/assets/icon/kotone.ico` — Candy + Sunset マルチサイズ ICO（16〜48px 32bit BMP ＋ 64〜256px PNG）
- `pc/assets/icon/kotone.png` — Candy + Sunset 256×256 透過 PNG
- `pc/installer/messages.iss` — 全 20 言語のカスタムメッセージ（利用注意事項のタイトル・説明・本文、および `#ifdef Arm64` 時の `WindowsVersionNotSupported`）
- `pc/installer/languages/ChineseSimplified.isl` — 簡体字中国語 Inno Setup メッセージ（上流 `jrsoftware/issrc` 由来・著作権表記保持・6.7.1 全 289 キー完備）
- `pc/installer/languages/ChineseTraditional.isl` — 繁体字中国語 Inno Setup メッセージ（同上）
- `pc/installer/languages/Vietnamese.isl` — ベトナム語 Inno Setup メッセージ（同上）
- `pc/installer/assets/wizard-banner-light.png` — ウィザード左バナー（328×628、ライトモード）
- `pc/installer/assets/wizard-banner-dark.png` — ウィザード左バナー（328×628、ダークモード）
- `pc/installer/assets/wizard-small.png` — ウィザード右上小アイコン（128×128、透過）
- `pc/installer/README.md` — 23 言語マッピング表・フォールバック規則・アセット仕様・ビルド手順
- `pc/installer/verify_installer.py` — インストーラ言語ファイル／アセット／Linux パッケージ表記の自動整合チェッカー
- `pc/linux/kotone.desktop` — `pc/linux/ytm-rs.desktop` からの改名・更新

### 変更・削除
- `pc/build.rs` — 埋め込みアイコンと `rerun-if-changed` を `assets/icon/kotone.ico` へ切替
- `pc/installer/kotone.iss` — 新アイコン、`WizardStyle=modern dynamic`＋ブランド画像/色、`[Languages]`（20 言語）、`#include "messages.iss"`、`[Code]` 利用注意事項ページ（`wpWelcome` 直後）、`desktopicon` 既定チェック、`AppPublisher=Kotone`、`#ifndef BinDir` による `/DBinDir` 上書き対応
- `pc/linux/ytm-rs.desktop` — 削除（`kotone.desktop` へ改名）
- `pc/linux/rpm.sh`, `pc/linux/deb.sh`, `pc/linux/arch.sh`, `pc/linux/appimage.sh`, `pc/linux/install.sh`, `pc/linux/package.nix`, `pc/linux/portable.txt`, `pc/flake.nix` — Kotone 名称・パス・アイコン・URL・マーカー本文・旧 `ytm-rs` 置換宣言の反映
- `.github/workflows/ios-build.yml` — `build-linux-desktop` の直接コピー化・シェル/Nix/整合検証追加、`build-windows-desktop` の Inno Setup 6.7.1 バージョン検証・失敗検知強化、`build-windows-arm64-desktop`（`windows-11-arm` 実 ARM64 ビルド＋インストーラ生成）追加、PR でのビルド検証有効化（成果物アップロード・公開系のみ非 PR ガード維持）

---

## 5. 受け入れ基準と検証方法

| 基準 | 要件 | 確認手段 |
| :--- | :--- | :--- |
| A1 | セットアップ・`kotone.exe`・スタートメニュー/デスクトップショートカット・アンインストール項目すべてが Candy + Sunset 新アイコンを使用（旧 `icon.ico` 参照残存なし、かつ `appicon.rs` の `CLASSIC` 非破壊） | `git diff`＋`verify_installer.py`（`kotone.iss` / `build.rs` に `icon.ico` 参照ゼロ、`kotone.ico` 8 サイズ構造検証）＋ `cargo test --manifest-path pc/Cargo.toml` |
| A2 | `pc/locales/` 23 言語に可能な限り対応（20 言語完備・3 言語英語フォールバック）、ARM64 非対応エラーと利用注意事項も多言語化、マッピング・フォールバック明記 | `verify_installer.py`（全 20 言語の `.isl` 全 289 キー充足・空文字/プレースホルダ無し・`messages.iss` 20 言語全キー完備・`README.md` 23 言語記載確認）＋ CI の `iscc` x64 / `/DArm64` コンパイル成功 |
| A3 | 同意フローが `wpWelcome` → Kotone 利用注意事項 → `wpLicense`（英語 GPL-3.0・同意必須）の順で、`LICENSE`・`NOTICE` が同梱一覧に残る | `git diff`（`CreateOutputMsgMemoPage(wpWelcome, ...)` と `LicenseFile=..\LICENSE`・`[Files]` 確認）＋ `verify_installer.py` |
| A4 | 標準ページ構成を維持しつつ Kotone ブランド画像・カラー（ライト／ダーク動的対応）を同梱・参照 | `git diff`＋`verify_installer.py`（PNG 寸法・比率 164:314 / 1:1 検証）＋ CI の `iscc` コンパイル成功 |
| A5 | デスクトップアイコン作成が既定チェック済みで解除可能、ショートカット紐付け維持 | `git diff`（`kotone.iss` `[Tasks]` から `unchecked` 削除、`[Icons]` の `Tasks: desktopicon` 維持）＋ `verify_installer.py` |
| A6 | 既存インストール動作（`AppId`、`PrivilegesRequired=lowest` + `dialog`、`kotone://` レジストリ、`[Run]`、`[UninstallDelete]`）が回帰しない | `git diff`＋`verify_installer.py` の不変条件アサーション |
| A7 | Linux パッケージ群・CI ポータブル tarball に利用者向け `YT Music` / `ytm-rs` 表記が残らず、マーカーファイル（`rpm.txt` 等）が新バイナリ隣に更新済み文面で配置される | `git diff`＋`verify_installer.py`（`pc/linux/*`・`pc/flake.nix` の旧名検査、例外は A8 の置換・掃除行のみ）＋ CI ポータブル tarball 内容検査 |
| A8 | 旧 `ytm-rs` パッケージからの置換宣言（deb `Conflicts`/`Replaces`、rpm `Obsoletes`/`Conflicts`、Arch `replaces`/`conflicts`）と `install.sh` 旧メニュー・コマンド掃除があり、ユーザー設定・サインインデータを移動・削除しない | `git diff`＋`verify_installer.py`＋`install.sh` のサンドボックス（一時 `HOME`/`XDG_DATA_HOME`/`XDG_CONFIG_HOME`）実行テスト（旧 `ytm-rs` 配置物を掃除し `$data/ytm-rs`・`$data/kotone` 設定を保持することを確認） |
| A9 | CI で Windows インストーラ（x64・ARM64 実ビルド）と Linux ポータブル tarball が新アセット・言語ファイルで正常ビルドされ、パッケージスクリプト構文チェック・Nix 構文/flake 評価・既存テストが通る | CI（`analyze-and-test`、`build-windows-desktop`、`build-windows-arm64-desktop`、`build-linux-desktop` での Inno Setup 6.7.1 実ビルド x64/ARM64 ＋ `/DBinDir` 検証 ＋ `sh -n`/`bash -n` ＋ `nix-instantiate --parse`/`nix eval` ＋ tarball 検査 ＋ `cargo test`）およびローカル `pwsh ~/Developments/.ai/scripts/ai-verify.ps1`、`cargo test --manifest-path pc/Cargo.toml` の全通過 |

### エッジケース・回帰確認
- **エッジケース**: RTL 言語（`ar`, `he-IL`）と CJK（`ja-JP`, `ko-KR`, `zh-CN`, `zh-TW`）・非ラテン文字（`ru-RU`, `uk-UA`, `th-TH`, `vi-VN`）で `messages.iss` が UTF-8 BOM 付きとして正しく読まれ文字化け・コンパイルエラーにならないこと。`install.sh` で `~/.local/bin/ytm-rs` が通常ファイル（ユーザー独自スクリプト）だった場合は誤削除せず、`~/.local/lib/ytm-rs` を指すシンボリックリンクのみ掃除すること。
- **回帰確認**: Flutter 側の既存検証一式（`ai-verify.ps1`）および PC 側 `cargo test --manifest-path pc/Cargo.toml`（特に `appicon` 関連テスト）が全通過すること。`pc/src/appicon.rs` の `CLASSIC`（`Current + Rose`）が変化しないこと。

---

## 6. ロールアウト

- 既存の `AppId={{9A6E4D12-5C8B-4E73-A10F-3B8E2C6D1A09}}` を維持するため、既存 Windows インストール環境では上書きアップグレードでそのまま新アイコン・新構成へ移行される。
- Linux パッケージは各パッケージマネージャの置換宣言により、既存の `ytm-rs` パッケージから `kotone` へ重複なく移行される。`install.sh` は旧 `ytm-rs` 配置物を自動掃除し、ユーザー設定（`$data/kotone` / `$data/ytm-rs`）およびキーリングはそのまま保持する。
- 本 Issue の完了条件は `main` へのマージまで（公開・リリース・タグ付け・実機検証はスコープ外）。

---

## 7. リスクと対策

| リスク | 影響 | 対策 |
| :--- | :--- | :--- |
| 同梱した 3 言語の `.isl` ファイルに Inno Setup 6.7.1 未対応キーや文字コード不整合がある | `iscc` コンパイルエラーまたは文字化け | 上流 `jrsoftware/issrc` から 6.7.1 の `Default.isl`（289 キー）と機械照合して欠損・未知キー 0 件を確認し、UTF-8 BOM 付きで保存した上で CI の `iscc`（6.7.1）で実コンパイル検証する。 |
| `CreateOutputMsgMemoPage` の第 5 引数 `AMsg` に直接非 ASCII 文字を渡す | Unicode Inno Setup で `AnsiString` 変換により CJK / Arabic 等が文字化けする | `AMsg` には `''` を渡し、`NotesPage.RichEditViewer.Text := CustomMessage('UsageNotesBody')` で UTF-16 `String` を直接設定する。 |
| `pc/assets/icon/icon.ico` を誤って上書きする | アプリ内 `CLASSIC` アイコン（`Current + Rose`）が意図せず変わる | `kotone.ico` / `kotone.png` を新設し、`icon.ico` / `icon.png` には一切触れない。 |
| `install.sh` の旧掃除がユーザー設定や無関係なファイルを消す | データ消失 | 削除対象を `~/.local/lib/ytm-rs`・`applications/ytm-rs.desktop`・`icons/.../ytm-rs.png`・`autostart/ytm-rs.desktop` および `~/.local/lib/ytm-rs` を指す `~/.local/bin/ytm-rs` シンボリックリンクに厳格限定し、一時ディレクトリでテストする。 |
| `windows-11-arm` ランナー上に Inno Setup 6.7.1 が未導入またはバージョン差異がある | ARM64 インストーラビルドの失敗または言語ファイル不整合 | `iscc` 実行前にバージョン `6.7.1` を検証し、未導入時はピン留め版 `6.7.1` を導入した上で `6.7.1` 一致をアサートする（不一致なら即失敗）。 |
| Nix 構文・flake 評価の記述ミス（`flake.nix` / `package.nix`） | Nix 利用環境でのビルド失敗 | CI の Ubuntu ジョブで `nix-instantiate --parse` および `nix flake metadata` / `nix eval`（`pname`, `mainProgram`, `apps.default.program`）を毎回実行して検証する。 |

---

## 8. スコープ外・後続残件

- `pc/src/update.rs:270-327`（Linux 他形式インストール検出パス `/usr/lib/ytm-rs/*.txt` および更新ファイル名 `ytm-rs-*`）および `pc/src/appicon.rs:684-688`（Linux 動的アイコン変更対象 `ytm-rs.desktop`）はアプリ本体の Rust 実装変更となるため本 Issue のスコープ外とし、必要であれば別 Issue で対応する。
- macOS パッケージ、モバイル／Web 版、GPL-3.0 翻訳、`pc/PRIVACY.md` の同梱・リンク、自動起動オプション追加、`.rpm`/`.deb`/Arch/AppImage の CI ビルド追加、リリース公開・タグ付けはスコープ外。
