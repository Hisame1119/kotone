# 開発ガイド

スマホ版（`lib/` 等）の開発環境と iOS ビルドの手順です。PC 版は [`pc/README.md`](../pc/README.md) を参照してください。

## 開発環境セットアップ（Windows ローカル開発）

本プロジェクトは Windows 環境で UI・歌詞描画・API 通信をホットリロードで開発し、iOS `.ipa` ビルドは GitHub Actions（`macos-latest`）で自動化する構成です。

### 1. Flutter SDK のインストール（Git クローン方式）

公式の Windows 向け Git クローン手順に従って、`stable` ブランチをユーザーディレクトリ配下へ配置します。

```powershell
New-Item -ItemType Directory -Path "$env:USERPROFILE\develop" -Force | Out-Null
git clone --branch stable --single-branch https://github.com/flutter/flutter.git "$env:USERPROFILE\develop\flutter"
```

クローン後、`%USERPROFILE%\develop\flutter\bin` をユーザー環境変数 `PATH` に追加してください（PowerShell 例）。

```powershell
$bin = "$env:USERPROFILE\develop\flutter\bin"
$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if (($userPath -split ';') -notcontains $bin) {
  [Environment]::SetEnvironmentVariable("Path", "$userPath;$bin", "User")
}
```

### 2. 環境確認
新しいターミナルを開き、以下を実行してセットアップ状態を確認します。
```powershell
flutter --version
flutter doctor
```

> **Windows 実行ターゲットに関する補足**:
> - `flutter test` は Flutter SDK の導入のみで即利用できます。
> - `flutter run -d windows`（CORS 制約なしで Unison / LRCLIB / InnerTube の実 API を検証可能）を利用する場合は、Visual Studio 2022（または Build Tools）の「C++ によるデスクトップ開発」ワークロードが別途必要です。

### 3. テスト・実行
```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
flutter build windows --release
```

---

## GitHub Actions iOS ビルド＆署名

- デフォルトの GitHub Actions ワークフロー（[`.github/workflows/ios-build.yml`](../.github/workflows/ios-build.yml)）は Apple Developer 署名なしで未署名 `.ipa`（SideStore / AltStore 向け）を自動ビルドします。
- 実機向けに Ad-Hoc / Development 署名済み `.ipa` をビルドする場合は、リポジトリの GitHub Actions Secrets に以下の 5 項目を設定してください。
  - `BUILD_CERTIFICATE_BASE64`: 配布/開発用 `.p12` 証明書の Base64 文字列
  - `P12_PASSWORD`: `.p12` 証明書のパスワード
  - `PROVISIONING_PROFILE_BASE64`: `.mobileprovision` プロファイルの Base64 文字列
  - `EXPORT_OPTIONS_PLIST`: `ExportOptions.plist` 内容（または Base64）
  - `KEYCHAIN_PASSWORD`: CI 一時キーチェーン用のパスワード
