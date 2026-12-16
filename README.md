# Kotone (`ytm-lyrics-ios`)

YouTube Music の歌詞体験を刷新するために設計された、個人開発・OSS 志向の YouTube Music クライアント。
- **モバイル版（iOS `.ipa` / Android `.apk`）**: Flutter / Impeller + Metal（MIT License）
- **PC 版（Windows `.zip` / `-setup.exe`、[`pc/`](pc/)）**: Rust + egui / rodio / wry（[`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs) ベース、**GNU GPL v3.0**）
- **Web 版**: 0.2.0 以降、公開を廃止しました。

モバイル版（`lib/` 等）は [`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs) の設計思想と **Better Lyrics / Unison** の高品位な同期歌詞体験に着想を得てゼロからクリーン設計・実装しています。PC 版（`pc/`）は `grapedjuice/ytm-rs` をフォークして Kotone PC 向けに調整した独立バイナリであり、`pc/` 配下に **GNU GPL v3.0**（[`pc/LICENSE`](pc/LICENSE) / [`pc/NOTICE`](pc/NOTICE)）が適用されます。

---

## 主な特徴

- **Better Lyrics / Unison 準拠の同期歌詞体験**
  - **マルチプロバイダ・フォールバック**:
    1. **Unison API** (`https://unison.betterlyrics.org/lyrics?v=<videoId>`): TTML 形式の `richsync`（単語・音節単位同期）を最優先取得
    2. **Better Lyrics 互換 / LRCLIB**: 行単位同期 LRC・プレーンテキスト
    3. **YouTube Music 公式歌詞**: 最終フォールバック
  - **表現力とインタラクション**: 単語単位カラオケハイライト、バックボーカル（`ttm:role="x-bg"`）・複数ボーカル（`ttm:agent`）識別、前後行の距離減衰ブラー、間奏インジケータ、手動スクロール一時停止＆行タップシーク、翻訳・ローマ字／ふりがな併記、曲別タイミングオフセット（ms）保存。
  - **翻訳・音訳・永続キャッシュ**:
    - オンデマンドバッチ翻訳＋ローマ字補完（既存 TTML 対訳／音訳の非上書き、純粋かな行向けローカルヘボン式ローマ字フォールバック、`SharedPreferences` キャッシュ）。
    - 歌詞ドキュメントの端末内 60 曲 LRU 永続キャッシュ（Unison 帰属情報を完全保持）および曲別タイミングオフセット（ms）保存。
- **軽量・省電力な Impeller / FragmentShader 描画**
  - 毎フレームの重い `ImageFilter.blur` / `BackdropFilter` 多用を避け、縮小アルバムアート＋軽量 `FragmentShader`（擬似 Kawase blur / メッシュグラデーション）で背景を描画。
  - `CustomPainter` + 事前レイアウトキャッシュ + ビューポートカリング + `RepaintBoundary` により、発熱を抑えつつ 60/120fps を維持。設定画面からリアルタイム フレーム計測オーバーレイ（FPS / UI / GPU）も表示可能。
- **YouTube Music 準拠の操作感とアカウント連携**
  - Home / Explore / Library / Search / Settings、永続ミニプレイヤー、フルスクリーンプレイヤー（「次の曲」「歌詞」「関連」タブ）を踏襲。
  - Google / YouTube Music アカウント連携（iOS `WKWebView` + `WKHTTPCookieStore` / `FlutterSecureStorage` Keychain 保存・`SAPISIDHASH` 認証、Web ガイド付き Cookie 貼り付け）によるライブラリ・いいね済み楽曲・高評価同期。
- **iOS ネイティブ再生 & サイドロード／署名ビルド対応**
  - `just_audio` + `audio_service` + `audio_session` による `AVPlayer` バックグラウンド再生・Now Playing・ロック画面操作（iOS 再生互換の `audio/mp4` AAC / HLS ストリーム優先）。
  - GitHub Actions（`macos-latest`）による未署名 `.ipa` の自動生成（SideStore / AltStore 向け。下記 Apple Developer 署名用 Secrets を設定すれば署名済み `.ipa` ビルドも可能）。

---

## ロードマップ

| フェーズ | 主なマイルストーン | ステータス |
| :--- | :--- | :--- |
| **Phase 1** | Flutter 雛形 + GitHub Actions 未署名 `.ipa` パイプライン + TTML/LRC パーサー + 軽量シェーダー背景＆同期歌詞ビューア MVP | 完了（実装・検証済み） |
| **Phase 2** | InnerTube API（検索・ホーム・探索・関連・AAC/HLS ストリーム解決）+ `just_audio` / `audio_service` 実再生＆バックグラウンド・Now Playing | 完了（実装・検証済み） |
| **Phase 3** | Google ログイン（`WKWebView` Cookie / Keychain / `SAPISIDHASH`）+ ライブラリ・いいね同期 + 永続歌詞キャッシュ + 翻訳／ローマ字併記 + 設定・オフセット拡張 + フレーム計測オーバーレイ | 完了（実装・検証済み） |

---

## GitHub Actions iOS ビルド＆署名

- デフォルトの GitHub Actions ワークフロー（[`.github/workflows/ios-build.yml`](.github/workflows/ios-build.yml)）は Apple Developer 署名なしで未署名 `.ipa`（SideStore / AltStore 向け）を自動ビルドします。
- 実機向けに Ad-Hoc / Development 署名済み `.ipa` をビルドする場合は、リポジトリの GitHub Actions Secrets に以下の 5 項目を設定してください。
  - `BUILD_CERTIFICATE_BASE64`: 配布/開発用 `.p12` 証明書の Base64 文字列
  - `P12_PASSWORD`: `.p12` 証明書のパスワード
  - `PROVISIONING_PROFILE_BASE64`: `.mobileprovision` プロファイルの Base64 文字列
  - `EXPORT_OPTIONS_PLIST`: `ExportOptions.plist` 内容（または Base64）
  - `KEYCHAIN_PASSWORD`: CI 一時キーチェーン用のパスワード

---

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
> - `flutter test` および `flutter run -d chrome` は Flutter SDK の導入のみで即利用できます。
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

## ドキュメント

- [docs/SPEC.md](docs/SPEC.md) — 要件・ライセンス遵守・アーキテクチャ・歌詞仕様・パフォーマンス設計・フェーズ計画の詳細
- [docs/INDEX.md](docs/INDEX.md) — ドキュメント一覧

---

## クレジット & ライセンス方針

### ライセンス方針
- **モバイル版（iOS / Android、`lib/` 等）**: **MIT License**（[LICENSE](LICENSE)）の下で公開されており、`pc/` とはコードを共有・リンクしない独立したコンポーネントです。
- **PC 版（Windows、[`pc/`](pc/)）**: [`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs) をベースとした派生ソフトウェアであり、**GNU General Public License v3.0 (GPL-3.0-only)**（[`pc/LICENSE`](pc/LICENSE)・[`pc/NOTICE`](pc/NOTICE)）の下で公開されます。
- すべての歌詞機能を無償で提供します。
- **Unison Community License に関する注意**:
  - 本アプリが第一優先プロバイダとして利用する [Unison](https://unison.betterlyrics.org/) API のデータには **Unison Community License** が適用されます。
  - 利用は個人（個人利用・非営利プロジェクト）、非営利団体、教育・公共機関、およびソースコードを OSI 承認ライセンスで公開し歌詞を無料提供するオープンソースプロジェクトに限られます。**企業・営利団体による商用利用（無料アプリを含む）は禁止されています。**
  - アプリ内では、Unison 由来の歌詞を表示する画面末尾に Unison へのリンクおよび投稿者（`submitter.displayName` / キュレーターページ）のクレジットを表示します。

### 謝辞・着想元
- [grapedjuice/ytm-rs](https://github.com/grapedjuice/ytm-rs) — YouTube Music クライアント設計および同期歌詞体験の着想元
- [Better Lyrics](https://better-lyrics.boidu.dev/) / [Unison](https://unison.betterlyrics.org/) — リッチ同期 TTML 歌詞エコシステムおよびコミュニティデータ提供
- [LRCLIB](https://lrclib.net/) — 行同期・プレーン歌詞フォールバック API
