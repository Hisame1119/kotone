# Kotone 技術仕様書 (SPEC)

- 作成日: 2026-12-05
- ステータス: 現行仕様（v0.2.0）
- 対象プラットフォーム: iOS 16.0+（IPA / Flutter）、Android（APK / Flutter）、Windows PC（[`pc/`](../pc/)、Rust + egui/rodio/wry、`grapedjuice/ytm-rs` ベースの独立 GPL-3.0 バイナリ）、Web 版（リンク限定・公開配布や外部リンクなし。ダウンロード・再生履歴・Premium 高音質・共有は対象外、サーバー側セッション無効＋訪問者ごとのブラウザ内完結 Cookie 認証）。

---

## 1. 概要・目的

`Kotone` は、YouTube Music 公式 iOS アプリの貧弱な歌詞表示体験（プレーンテキスト中心・単語同期非対応・視覚的没入感の欠如）を解決することを目的とした、個人開発・OSS 志向の YouTube Music iOS クライアントである。

### 設計方針の原点
- **思想的ベース**: `grapedjuice/ytm-rs` の設計思想（特に Better Lyrics / Unison を軸とした高品質な同期歌詞体験、マルチプロバイダ・フォールバック、ローマ字／翻訳・オフセット調整の統合）に着想を得ている。
- **クリーン実装**: `ytm-rs` のコードをそのまま移植するのではなく、iOS（Flutter + Impeller / Metal + `AVPlayer`）の特性と省電力制約に合わせてゼロからクリーンに再設計・実装する。
- **ターゲット配布形態**:
  - 基本配布: SideStore / AltStore 等のサイドロードツール向け **未署名 `.ipa`**（GitHub Actions `macos-latest` で自動生成）。
  - 将来拡張: 有償 Apple Developer Program アカウントを用いた署名済み `.ipa` / TestFlight ビルドにも設定追加のみで拡張可能な CI 構成とする。

---

## 2. ライセンスおよび Unison Community License 遵守事項

### 2.1 本プロジェクトの OSS ライセンス方針
- モバイル版（iOS / Android、`lib/` 等）は **MIT License**（OSI 承認ライセンス、[LICENSE](../LICENSE) 参照）を採用し、全ソースコードを公開する。
- Windows PC 版（[`pc/`](../pc/)）は [`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs) に基づく独立バイナリであり、**GNU GPL v3.0**（[`pc/LICENSE`](../pc/LICENSE)・[`pc/NOTICE`](../pc/NOTICE)）の下で公開する（モバイル版とはコード共有・リンクを行わない）。
- Unison から取得した歌詞データを含め、アプリの全歌詞機能はすべてのユーザーに **無償** で提供する。

### 2.2 Unison Community License 遵守事項
歌詞の第一優先プロバイダである **Unison API**（`https://unison.betterlyrics.org`）は **Unison Community License** の下で提供されているため、本プロジェクトでは以下を厳守する。

1. **利用資格と公開要件**
   - 個人（個人利用・非営利プロジェクト）、非営利団体、教育機関・公共機関、および **全ソースコードを OSI 承認ライセンスで公開し、Unison 由来の歌詞を全ユーザーに無料提供するオープンソースプロジェクト** に限り利用可能。
   - **商用利用の全面禁止**: 企業や営利組織による利用は、アプリ自体を無料配布する場合であっても許可されない。本リポジトリの派生・再配布物にもこの制約を明記する。
2. **クレジット表示義務（Attribution）**
   - Unison 由来の歌詞を表示する際は、以下の両方をユーザーに確認可能な形で表示する（再生中の常時固定表示は不要であり、歌詞ビュー最下部フッターへの配置を標準とする）。
     - **Unison へのクレジット**: 「Lyrics from Unison」の表記と、曲ページ（`https://unison.betterlyrics.org/song/<videoId>`）へのタップ可能なリンク（2026-12-22 の Better Lyrics 側回答に合わせる）。保存済みキャッシュの旧リンク（`/lyrics/<id>`）も表示時に `/song/<videoId>` へ寄せる。videoId が無いときだけホームページ（`https://unison.betterlyrics.org/`）へリンクする。
     - **投稿者へのクレジット**: API 応答の `submitter.displayName` を表示し、キュレータープロフィール（`https://unison.betterlyrics.org/curator/<submitter.keyId>`）へリンクする。
3. **データ取扱いの透明性**
   - キャッシュ時にも `submitter` 情報および `videoId` / `id` を欠落なく保持し、オフラインキャッシュ再生時でも正しく帰属表示が行われるようにする。

---

## 3. 技術スタック・開発体制・CI/CD

### 3.1 コア技術スタック
| 領域 | 採用技術 / パッケージ方針 | 選定理由・役割 |
| :--- | :--- | :--- |
| フレームワーク | Flutter (Dart 3.x / Stable) | Windows 上での高速なホットリロード開発と iOS Impeller 描画の両立 |
| 描画エンジン | Impeller (Metal / iOS 標準) | シェーダー事前コンパイルによるジャンク抑制と高効率 GPU 描画 |
| 状態管理 / DI | `flutter_riverpod` | テスタビリティの高いプロバイダ分割と非同期ストリーム統合 |
| ルーティング | `go_router` | Home / Explore / Library / Search / Player 間の宣言的遷移 |
| HTTP / API 通信 | `dio` (+ Cookie 管理) | タイムアウト・キャンセル・リトライ・InnerTube ヘッダ制御 |
| TTML XML パース | `xml` | 名前空間付き W3C TTML / Apple Music / Better Lyrics 拡張の厳密解析 |
| 音声再生 / バックグラウンド | `just_audio` + `audio_service` + `audio_session` | iOS `AVPlayer` ネイティブ再生、バックグラウンド維持、Now Playing / Remote Commands |
| Google ログイン / 秘密情報 | `webview_flutter` + `flutter_secure_storage` | `WKWebView` 経由の Cookie 取得と iOS Keychain への安全な永続化 |
| ローカル永続化 | Phase 1: `shared_preferences` + JSON ファイルキャッシュ<br>Phase 2〜3: `drift` (SQLite) | Phase 1 の高速立ち上げと、Phase 2 以降の曲別オフセット・履歴・オフラインキャッシュ拡張 |

### 3.2 ローカル開発体制（Windows）
- 日常の UI 調整・シェーダー実装・歌詞パーサー開発は Windows マシン上で実施する。
- **ユニットテスト**: `flutter test` により TTML / LRC パーサー、プロバイダフォールバック、オフセット計算を高頻度で検証する。
- **ホットリロード検証**:
  - `flutter run -d windows`（推奨・CORS 制約なしで実 API テスト可能、Visual Studio C++ ビルドツールが必要）を用いる。
- **iOS 実機検証**: GitHub Actions でビルドした未署名 `.ipa` を SideStore / AltStore 経由で実機 iPhone へインストールして確認する。

### 3.3 GitHub Actions（`macos-latest`）CI/CD パイプライン
ワークフロー定義（`.github/workflows/ios-build.yml` 等）は以下の 2 段階で構成する。

1. **PR / Push 検証ジョブ（CI）**:
   - `flutter pub get`
   - `flutter analyze`
   - `flutter test`
2. **iOS ビルドジョブ（`macos-latest`）**:
   - **デフォルト（未署名 `.ipa` — SideStore / AltStore 向け）**:
     1. `flutter build ios --release --no-codesign` を実行し `build/ios/iphoneos/Runner.app` を生成。
     2. 一時ディレクトリに `Payload/Runner.app` をコピーし、`zip -r -y ytm-lyrics-ios-unsigned.ipa Payload` でパッケージ化。
     3. GitHub Actions Artifacts（およびタグ付与時は GitHub Releases）へアップロード。
   - **将来拡張（有償 Apple Developer 署名ビルド）**:
     - リポジトリ Secrets（`BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD`, `PROVISIONING_PROFILE_BASE64`, `KEYCHAIN_PASSWORD` 等）が設定されている場合のみ、一時 Keychain への証明書インポートと `flutter build ipa --export-options-plist=...`（`xcodebuild archive` / `-exportArchive`）へ自動分岐できる構造とする。

3. **PC 版ジョブ（Windows x64 / ARM64・Linux・梱包検査）**:
   - main への push と手動実行では常に動かす。`v*` タグでは x64 と梱包検査だけを動かす。
   - PR では、PC 版のジョブが使うファイル（`pc/`・`pubspec.yaml`・`.github/workflows/ios-build.yml`）が変わったときだけ動かす。判定は `Detect PC changes` ジョブが行い、判定できないときは動かす。
   - PC 版のジョブが `pc/` の外のファイルを新しく使うときは、このジョブの一覧にも足す。
   - 必須チェックは「Analyze & Test」だけで、すべての PR で動かす。ワークフロー全体には `paths` の絞り込みを付けない（必須チェックが報告されず、マージできなくなるため）。

### 3.4 バージョン体系とアップデート確認

- 表示バージョンの正本は `pubspec.yaml` の `version`（現在 `0.2.0`）とする。ビルド番号は CI run 番号（単調増加）で、CI が pubspec から読んだ表示バージョンを `--build-name` に、run 番号を `--build-number` に渡す。表示バージョンとビルド番号は分けて扱い、設定の詳細表示ではビルド番号を小さく添える。タグで配布する場合はタグ名が `v<表示バージョン>` と一致することを CI が確認する。
- beta であることは設定画面のバージョン行、アップデートポップアップ、配布サイトの文言で「(beta)」と明記する。バージョン文字列自体は数字のみとする（iOS の `CFBundleShortVersionString` と AltStore の解釈に合わせる）。
- アプリは起動時に1回だけ配布サイトの `/version.json`（iOS / Android 共通、両プラットフォーム公開済みのビルドのみを返す）を確認し、新しいビルドがあれば「新しいバージョンがあります」ポップアップを出す。更新がある間は起動のたびに表示し、「このバージョンでは二度と表示しない」にチェックして閉じた場合のみそのビルドを記憶して再表示しない。取得失敗時は沈黙し、Web 版は対象外（再デプロイで常に最新）。
- 設定の詳細表示ではアップデートの受け取り方を「通常」（初期値）と「早めに受け取る」から選べる。早めに受け取る場合に認証情報は不要で、切替だけで開発中ビルドの通知・ダウンロードを受け取る（注意書きを設定フッターと配布ページに常時表示）。旧版が secure storage に保存した認証情報は起動時の更新確認で削除する。配布側がまだ認証必須な移行期に認証失敗（401・403）になった場合は通常の受け取り方で判定し直す。「二度と表示しない」の記録は受け取り方ごとに分け、通常側は従来の記録キーを継続する。前回起動ビルドの記録（更新報告の判定）は端末に入っているビルドそのものの記録なので受け取り方に関係なく共通とし、従来の記録キーを使う（旧「早め」側の記録は初回に引き継いで削除する）。
- 更新後の初回起動では「バージョン 0.2.0 (beta) にアップデートしました」の報告ポップアップを一度だけ表示する（ローカル判定のみでオフラインでも表示。初回インストール時は出さない）。報告には `changelog.json` から、前回起動時の版より新しく今入っている版まで（前回 < ビルド番号 ≦ 今回）の更新内容を新しい順に載せる（取得できなければ載せない）。「詳細」で配布サイトの `/changelog`（更新履歴一覧）を開く。報告と新版通知が重なる場合は報告を先に表示する。
- CI の配布物は、タグビルドだけを平文 artifact と GitHub Release 添付にする。タグ以外のビルドは平文 artifact を公開せず、`ARTIFACT_PASSPHRASE` が設定されている場合だけ暗号化（OpenSSL `enc -aes-256-cbc -salt -pbkdf2`）した artifact を出す。未設定の場合は artifact を出さない。

---

## 4. アーキテクチャ・ディレクトリ構成

Feature-first かつ Clean Architecture 寄りのレイヤー分離（`domain` / `data` / `presentation`）を採用し、歌詞エンジンを再生や UI から独立させて単体テスト容易性を確保する。

```text
kotone/
├── .github/
│   └── workflows/               # CI (analyze/test) および macos-latest .ipa ビルド
├── docs/
│   ├── INDEX.md                 # ドキュメント索引
│   └── SPEC.md                  # 本仕様書
├── shaders/
│   └── ambient_blur.frag        # アルバムアート由来 擬似 Kawase blur / メッシュ背景シェーダー
├── lib/
│   ├── main.dart                # エントリポイント・ProviderScope・AudioService 初期化
│   ├── app/
│   │   ├── app.dart             # MaterialApp.router・テーマ（ダーク基調 YTM スタイル）
│   │   └── router.dart          # go_router ルート定義（ShellRoute + FullPlayer）
│   ├── core/
│   │   ├── config/              # API エンドポイント・タイムアウト・定数
│   │   ├── network/             # Dio クライアント・リトライ・ログインターセプタ
│   │   ├── storage/             # ローカルキャッシュ・設定・オフセット保存抽象
│   │   └── utils/               # 時刻フォーマット・言語判定（CJK/欧文）等
│   └── features/
│       ├── lyrics/              # 【最優先コア】歌詞取得・解析・同期描画
│       │   ├── domain/          # LyricsDocument, LyricsLine, LyricsSpan, LyricsSyncLevel, ProviderIF
│       │   ├── data/
│       │   │   ├── parsers/     # TtmlParser, EnhancedLrcParser, LrcParser, PlainLyricsParser
│       │   │   ├── providers/   # UnisonProvider, LrclibProvider, YtmLyricsProvider, Aggregator
│       │   │   └── cache/       # videoId 単位ローカルキャッシュ・オフセットリポジトリ
│       │   └── presentation/
│       │       ├── controllers/ # 同期位置算出（再生時刻 + オフセット）・手動スクロール制御
│       │       ├── painters/    # LyricsCustomPainter・TextPainter レイアウトキャッシュ・背景シェーダー
│       │       └── widgets/     # ImmersiveLyricsView, UnisonAttributionFooter, OffsetSheet
│       ├── player/              # 再生エンジン（Phase 2）
│       │   ├── domain/          # Track, QueueState, PlaybackState
│       │   ├── data/            # just_audio + audio_service AudioHandler, AVAudioSession 設定
│       │   └── presentation/    # MiniPlayer, FullScreenPlayer（次の曲 / 歌詞 / 関連 タブ）
│       ├── ytm/                 # YouTube Music InnerTube API（Phase 2）
│       │   ├── data/            # InnerTubeClient（browse, search, next, player）& StreamResolver
│       │   └── presentation/    # Home / Explore / Library / Search 各画面
│       ├── auth/                # Google ログイン・Cookie / SAPISIDHASH 管理（Phase 3）
│       └── translation/         # 翻訳・ローマ字／ふりがな変換・併記パイプライン（Phase 3）
├── ios/                         # Xcode プロジェクト（UIBackgroundModes: audio, Impeller 設定）
├── test/                        # 単体・ウィジェットテスト（parsers/, providers/, controllers/）
├── pubspec.yaml
└── README.md
```

---

## 5. UI / UX 設計（YouTube Music 準拠）

全体の操作体系・情報階層は YouTube Music 公式クライアントの使い勝手に準拠し、ダークテーマを基調とした直感的な音楽体験を提供する。

### 5.1 トップレベルナビゲーション
- **ボトムナビゲーションバー（3 タブ）**:
  1. **Home**: クイックピック、最近再生した曲、おすすめプレイリスト／ミックス。
  2. **Explore**: ニューリリース、チャート、ムード＆ジャンル。
  3. **Library**: いいねした曲、プレイリスト、アルバム、オフラインキャッシュ済み／最近再生履歴。
- **上部ヘッダー**:
  - 検索アイコン／バー（タップで **Search** 画面へ遷移：曲・動画・アルバム・アーティスト・プレイリスト別フィルタ＆検索履歴）。
  - アカウントアイコン（設定画面・Google ログイン状態・Unison 帰属／省電力設定への導線）。

### 5.2 永続ミニプレイヤー & フルスクリーンプレイヤー
- **ミニプレイヤー**: ボトムナビゲーション直上に常駐。左にアートワーク、中央に曲名・アーティスト名（横スワイプで曲送り／戻し対応）、右に高評価・再生/一時停止。TV へキャスト中は、アーティスト名の前に小さな印を出す（操作は全画面プレイヤー上部右のキャストボタンから）。タップまたは上スワイプでフルスクリーン展開。
- **フルスクリーンプレイヤー**:
  - 上部: ダウン chevron（最小化）、再生コンテキスト表示（例:「〇〇から再生中」）、動画/アート切替、メニュー（オフセット調整・歌詞再取得・曲情報）。
  - 中央: 大判アルバムアートワーク（歌詞フォーカス時は縮小ヘッダー化または背景へ溶け込む遷移）、いいね／低評価、タイトル・アーティスト名、シークバー、再生／一時停止／前後トラック／シャッフル／リピート。
  - 下部 3 タブ構成（YouTube Music 準拠）:
    1. **「次の曲」（Up Next）**: 再生キュー一覧とオートプレイ候補。各曲の右端のつまみでドラッグ並べ替えができる（再生中の曲も再生を途切れさせず移動可能。Google TV ではつまみを出さない）。曲メニュー（3 点・長押し）の「キューから削除」で 1 曲ずつ外せる（再生中の曲には出さず、ダウンロード済み音源は消さない）。シャッフル中の並べ替えは現在の再生順だけに効き、解除時は元の順へ戻る（外した曲は戻らない）。オートプレイ候補は並べ替え・削除の対象外。閉じた状態から開いた時や他タブから戻った時は再生中の曲が見える位置で開き、表示中の曲送りではスクロール位置を動かさない。
    2. **「歌詞」（Lyrics）**: 本アプリの主役となる同期歌詞ビューア（タップまたは上展開で没入型フルスクリーン歌詞モードへ移行）。
    3. **「関連」（Related）**: 類似曲・関連アーティスト・関連アルバム（InnerTube `next` の関連タブ経由）。

### 5.3 没入型歌詞モード
- アルバムアート由来の動的アンビエント背景が画面全体を覆う。
- 上部コンパクトバー（曲名・アーティスト・再生/一時停止・戻る）と、下部ツールバー（翻訳/ローマ字トグル、タイミングオフセット調整 `±ms`、ソース表示・リロード）を備える。
- 歌詞リストの最終要素としてプロバイダ情報および Unison クレジットフッターを配置する。

### 5.4 設定・アイコン連動・利便機能（0.2.1 Phase 1）
- **アプリ内アプリアイコン連動**: ホーム画面タイトル横・「Kotone について」・外観設定のアイコン行で、`appIconProvider` が保持する選択中アイコン（6 デザイン × 12 色 = 72 種、既定は Candy `ytm` + `sunset`）を即時表示する（`AppIconBadge`）。アプリ内表示・設定プレビュー・ブランディングは基本背景透過（型抜き `cutout`）とし、白シンボルが必要な場面およびダーク時のディスク系 `mono` 向けに外側透過・内側白塗り版（`assets/icons/in_app_white/`・`assets/branding/app_icon_white.png`）も併設する。
- **設定カテゴリ（0.2.2 で再構成）**: 設定トップはアカウントカード→「再生と品質」→「歌詞」→「一般」→「外観」→「ダウンロード」→「連携」→「フィードバック」→「Kotone について」→ログアウト（ログイン時のみ・最下部のみ）の並び。選択式の設定（優先する対訳言語・字の太さ・音質・テーマ・表示言語・起動時のページ・アップデートの受け取り方）は入口行の右に現在値を表示し、タップでリスト＋チェックマークの選択ページへ進む（アクセントカラー・アプリアイコン・再生速度は従来の見た目）。既存保存キー（`*_v1`）は互換維持する。
- **歌詞表示カスタム**: 文字サイズ倍率（70〜150%）、字の太さ（7 段階）、訳・ローマ字サイズ倍率（70〜150%）、ローマ字歌詞のみ表示（`showTransliteration == false` 時は非活性＋原文表示・保存値保持）、全体タイミング調整（-5000〜+5000ms、曲別調整と合算・±15000ms クランプ）。
- **再生利便性**: 自動再生の設定画面配置（キューと双方向同期）、再生速度（0.5x〜2.0x・セッション限りで起動時 1.0x 復帰・設定画面および全画面プレイヤー双方から操作）、再生中の画面常時オン（`ytm_lyrics_ios/keep_screen_on` MethodChannel、`resumed` かつ再生中かつ設定 ON のみ有効）。
- **一般・コンテンツ**: 起動時タブ選択（ホーム / 検索 / ライブラリ、`initialStartupTabProvider` 注入）、露骨な表現（`MUSIC_EXPLICIT_BADGE`）非表示フィルタと E マーク表示（ホームの棚・ムード・読み込み中・失敗時、検索の探索棚・検索結果、ライブラリ一覧／グリッド・再生履歴、アーティスト棚、コレクション曲一覧・混在カード表示・おすすめ・「曲を追加」シート、プレイヤー関連一覧・キュー追加・自動再生へ適用。ダウンロード一覧・再生キュー既存行・プレイリスト並べ替え画面・エピソード専用行は除外し、現在再生中の曲は最後まで再生、全曲 Explicit 時は停止＋通知。該当曲 `isExplicit && isPlayable` には `ExplicitBadge` を副題先頭またはクイックアクセス曲名末尾へ表示し、読み上げ名 `explicitBadgeLabel` を 18 ロケールで付与）、設定 JSON エクスポート／インポート（`kotone-mobile-settings` v1、25 キー明示ホワイトリスト〔Phase 2 外観 2 キー・Phase 3 言語 1 キー含む〕・64KB 上限・fail-closed 検証・ロールバック・アイコン切替失敗時のみアイコンキー旧値復元）。

### 5.5 外観テーマ・アクセントカラー（0.2.1 Phase 2）
- **テーマモード切替（`appThemeModeProvider` / `appearance_theme_mode_v1`）**: 「システム / ライト / ダーク」の 3 択（既定 `dark`）を設定「外観」から即時切替・永続化する。ステータスバー／ナビバーの `SystemUiOverlayStyle` はライト時に暗色アイコン、ダーク時に明色アイコンへ自動切替する。
- **アクセントカラー 12 色（`appAccentColorProvider` / `appearance_accent_color_v1`）**: アプリアイコンの 12 色パレット（`sunset` 既定 `#FF5E1A` / `rose` / `sakura` / `amber` / `lime` / `emerald` / `mint` / `ocean` / `indigo` / `violet` / `magenta` / `mono`）に対応し、ライト・ダーク全 4 面で WCAG 2.1 AA（>= 4.5:1）を満たすアクセント色と `onAccent` 色を適用する。
- **テーマトークンと暗色固定領域（`KotoneSurfaceTheme`）**: 基盤・ガラス面・ナビバー・ミニプレイヤー・設定シート・ホーム（`KotoneWordmark` は文字を前景色・音符を選択中のアクセント色で描く）・検索・ライブラリ・コレクション・アーティスト・ログイン画面を `KotoneSurfaceTheme` へ移行し、白文字同化を防止する。全画面プレイヤー（`FullScreenPlayerScreen`）および歌詞プレイグラウンド（`_PlaygroundRouteScreen`）は視認性維持のためライトモード時でも暗色 `Theme` と明色ステータスバーアイコンを固定維持する。

### 5.6 日英多言語化（i18n）（0.2.1 Phase 3）
- **ロケール管理（`appLocaleProvider` / `general_app_locale_v1`）**: 設定「一般 › 表示言語」から「システム / 日本語 / English」（既定 `system`）を再起動なしで即時切替・永続化し、設定バックアップの許可キー（計 25 キー）へ含める。
- **ローカライズ構成（`material_ui` / `cupertino_ui` 共存対応）**: `flutter_localizations`（SDK）・`intl`・`l10n.yaml`（`lib/l10n/app_ja.arb` を基準、`lib/l10n/app_en.arb` を完全キー一致で整備、`header: "// ignore_for_file: deprecated_member_use"` を付与）を使用する。`lib/l10n/app_l10n.dart` の `kAppLocalizationsDelegates` は `GlobalMaterialLocalizations.delegate` を `material_ui` から、`GlobalCupertinoLocalizations.delegate` を `cupertino_ui` から、`GlobalWidgetsLocalizations.delegate` を `flutter_localizations` から合成して衝突を回避し、`context.l10n` は未注入テスト環境では `AppLocalizationsJa()` にフォールバックする。
- **更新通知・リリースノート連動**: `UpdateCheckHost` および `VersionLine` は `platformDispatcher.locale` 直接参照をやめ、`appLocaleProvider.effectiveLanguageCode(...)` で解決した言語に応じて更新通知ダイアログ文言および `ChangelogFeed` の日英リリースノートを切り替える。

---

## 6. 歌詞仕様（最優先コア機能 — Better Lyrics / Unison 準拠）

### 6.1 プロバイダ優先順とフォールバック戦略

楽曲再生開始（または `videoId` 指定）時、以下の優先順位で順次取得を試みる。上位プロバイダから `richsync` が得られれば即採用し、取得失敗・タイムアウト（標準 5〜8 秒）・空応答・404 の場合は透過的に次点プロバイダへフォールバックする。

1. **Priority 1: Unison API（最優先 — 単語・音節単位 `richsync` TTML）**
   - エンドポイント: `GET https://unison.betterlyrics.org/lyrics?v=<videoId>`
   - 応答スキーマ（JSON）:
     ```json
     {
       "success": true,
       "data": {
         "id": 13529,
         "videoId": "Ugr4KKK_SqY",
         "song": "Explorer",
         "artist": "Justice, Connan Mockasin",
         "album": "Hyperdrama",
         "isrc": "FR8EU2300090",
         "lyrics": "<tt xmlns=\"http://www.w3.org/ns/ttml\" ...>...</tt>",
         "format": "ttml",
         "syncType": "richsync",
         "confidence": "high",
         "submitter": {
           "keyId": "string",
           "displayName": "string"
         }
       }
     }
     ```
   - 処理方針:
     - `success == true` かつ `data.lyrics` が非空の場合に採用。
     - `format`（`ttml` / `lrc` / `plain`）および `syncType`（`richsync` / `linesync` / `plain`）に応じて適切なパーサーへ振り分ける。
     - `submitter.keyId` と `submitter.displayName`、および `data.id` / `data.videoId` をメタデータとして必ず保持し、UI フッターに帰属表示する。
2. **Priority 2: Better Lyrics 互換プロバイダ / LRCLIB（行同期 LRC・プレーン）**
   - エンドポイント（LRCLIB）:
     - 完全一致: `GET https://lrclib.net/api/get?track_name=<title>&artist_name=<artist>&album_name=<album>&duration=<seconds>`
     - 補助検索（完全一致失敗時）: `GET https://lrclib.net/api/search?track_name=<title>&artist_name=<artist>`（再生時間 ±3 秒以内を優先採用）
   - 応答項目: `instrumental` が `true` の場合はインストゥルメンタル楽曲として扱う。`syncedLyrics`（LRC / 拡張 LRC）を優先し、存在しない場合は `plainLyrics` を採用する。
   - Better Lyrics エコシステム互換エンドポイント（設定可能な追加プロバイダ枠）も同一インターフェース（`LyricsProvider`）で差し替え・併用可能にする。
3. **Priority 3: YouTube Music 公式歌詞（最終フォールバック）**
   - InnerTube `next` 応答内の歌詞タブ用 `browseId` を用いて `browse` API を呼び出し、公式歌詞テキスト（および提供されている場合は時刻同期データ）を取得する。
   - 他のプロバイダすべてで未取得だった場合の最終フォールバックとして表示する。

#### 既定の並びと追加プロバイダ（2026-12-15）
- 既定の並び: Unison → AMLL TTML Database → BuaaaBot → LyricsPlus → LRCHub → LRCLIB → NetEase → KuGou → LiriQo → YouTube Music。設定で並べ替え・オン/オフができる。並びを保存済みの端末では、保存済みの並びを保ったまま、新しく増えたプロバイダを既定の並びでの位置（前にあるプロバイダのうち保存済みの並びに含まれる最も近いものの直後）に差し込む。
- 「LyricsPlus」は共用サーバー `lyricsplus.prjktla.my.id` の TTML。内部の識別子は旧称の `betterLyricsCompat` のまま（保存済みの設定・キャッシュとの互換のため）。
- **AMLL TTML Database**（CC0 1.0）: NetEase の曲検索（NetEase の歌詞取得と共有し、同じ曲は 5 分間覚える）で曲 ID を割り出し、`ncm-lyrics/<ID>.lys`、無ければ `.ttml` を raw.githubusercontent.com → jsDelivr の順に取る。404 は未収録としてミラーを切り替えない。一時障害はミラーごとに休止する。帰属表示は「AMLL TTML Database」と GitHub リポジトリへのリンク。
- **BuaaaBot**（`buaaa.buachi.work/api/v2/lyrics/get`、LyricsPlus 互換 JSON）: `id=<videoId>` で引き、当たれば曲名・歌手の照合はしない（説明ページによると登録済み動画との直接照合で、カバー曲の時刻も解決される）。ただし空の応答と、歌詞の終わりが曲の長さ +3 秒を超えるものは捨てる。404 なら曲名・歌手・長さで引き、曲名（一致か付属物だけの違い）・長さ（曲の長さ +3 秒以内で 3/4 以上を覆う）・歌手（一致。文字の種類が違えば曲名完全一致かつ歌詞が曲の終わり 15 秒前以降まで続くこと）を照合する。歌詞 API 向けの利用規約は無く、公開の説明ページの範囲で使う。
- **LiriQo**（`api.liriqo-alfarrizi.my.id/v1/lyrics`。旧 workers.dev は停止）: `v=<videoId>`（無ければ title / artist）と duration で引き、syllable > word > line > plain の順に最も細かいトラックを使う。曲名がかすりもしないもの、歌詞が曲の長さの 3/4 に届かないものは別の曲として捨てる。利用規約に従い `User-Agent: Kotone/<バージョン>` と `X-Client-ID: kotone` だけを送り（2027-01-07 から必須）、帰属表示に取得元（`provider`）を残す。応答が遅いので受信タイムアウトは 15 秒。
- 上の 3 つはネイティブ版のみ（プロキシ・CORS 未対応のため Web 版の一覧には出さない）。
- 一時障害の扱い: 429 / 403 は 10 分（`Retry-After` 優先、上限 30 分）、5xx・接続失敗・タイムアウト・壊れた応答は 3 分、プロバイダ（AMLL はミラー）ごとに休止し、休止中は通信せずに次のプロバイダへ進む。404 では休止しない。一時障害があって最終的に歌詞なしになった結果は永続キャッシュに保存せず、メモリに 3 分だけ置く。取得中に曲送りでキャンセルされた結果は保存しない。
- プロバイダ構成の版（永続キャッシュに保存）: プロバイダを追加したら上げる（現在 2）。版の古いキャッシュのうち単語同期でないものは取り直し、単語同期のものはそのまま使う。

#### キャッシュと再取得
- 取得結果は `videoId` をキーにローカルキャッシュへ保存（成功時は TTL 7 日、全滅時は短期ネガティブキャッシュ 15 分＋手動再試行許可。一時障害による全滅は上記のとおり永続保存しない）。
- 歌詞画面から「ソース切替 / 再取得」を実行した際はキャッシュをバイパスし、取得できたプロバイダ名・`syncType`・`confidence` を確認可能にする。

### 6.2 正規化歌詞ドメインモデルとパーサー仕様

すべてのプロバイダの入力は、描画層がプロバイダ差異を意識せずに扱える統一ドメインモデルへ正規化する。

#### 正規化モデル
- `LyricsSyncLevel`:
  - `syllable`: 単語・音節単位の開始／終了時刻を持つ（TTML `richsync`、拡張 LRC）
  - `line`: 行単位の開始／終了時刻を持つ（通常 LRC、行同期 TTML）
  - `plain`: タイムスタンプなしプレーンテキスト
  - `instrumental`: 歌唱なし（`♪` 等のインスト表示）
  - `none`: 歌詞未登録
- `LyricsDocument`:
  - `syncLevel`, `lines`, `agents`（`v1`, `v2` 等の話者定義）, `source`（Unison / LRCLIB / YTM）, `attribution`（`submitterName`, `submitterKeyId`, `songId`）, `confidence`, `defaultOffsetMs`
- `LyricsLine`:
  - `index`, `startMs`, `endMs`, `spans`（`List<LyricsSpan>`）, `rawText`, `agentId`, `isBackgroundVocal` (`ttm:role="x-bg"`), `inlineTranslation`, `inlineTransliteration`
- `LyricsSpan`:
  - `text`, `startMs`, `endMs`, `hasTrailingSpace`（CJK と欧文の連結規則を反映）

#### 各パーサーの要件
1. **TTML パーサー (`TtmlParser`)**:
   - W3C TTML 名前空間および Apple Music / Better Lyrics 拡張（`itunes:timing`, `ttm:agent`, `ttm:role`）を解釈。
   - 時刻形式（`HH:MM:SS.mmm`, `MM:SS.mmm`, `SS.mmm`, `12.34s` 等）をすべて **ミリ秒整数 (`int`)** へ正規化。
   - `<p>` 要素を行として抽出し、子要素 `<span>` が時刻属性を持つ場合は `LyricsSpan` 配列として保持（`syllable` 扱い）。`<span>` に時刻がない、または `<p>` 直接テキストの場合は `line` 扱いとする。
   - **バックボーカル (`ttm:role="x-bg"`)**: 独立したサブ行または行内バックボーカルフラグ付きスパンとして分離し、メイン行よりやや小さい文字サイズ・控えめな不透明度で右寄せまたはインデント表示可能にする。
   - **複数ボーカル (`ttm:agent`)**: `v1` / `v2` / `other` 等を識別し、デュエット時に左右配置（例: `v1` 左寄せ、`v2` 右寄せ）を切り替え可能にする。
   - **空白・連結処理**: 英語・欧文の単語間スペース（`<span ...>word</span> ` のようなテキストノード空白）を壊さず、日本語・中国語・韓国語の音節分割では不要な半角スペースを挿入しない。
   - **インライン翻訳・音訳**: `<translations>` / `<transliterations>` ブロックや `x-translation` / `x-roman` 拡張タグが存在する場合は対応する行へ紐付ける。
2. **拡張 LRC パーサー (`EnhancedLrcParser`)**:
   - `[mm:ss.xx] <mm:ss.xx>word1 <mm:ss.xx>word2 ...` 形式を解析し、隣接タグから各スパンの `startMs` / `endMs` を算出して `syllable` モデルを生成する。
3. **通常 LRC パーサー (`LrcParser`)**:
   - `[mm:ss.xx]` / `[mm:ss.xxx]`（1〜3 桁小数秒）に対応。
   - 1 行に複数タイムスタンプ（`[00:12.00][01:05.00]サビ歌詞`）がある場合は各時刻へ行を展開して時系列ソートする。
   - `[offset:+/-ms]`, `[ti:]`, `[ar:]`, `[al:]` メタタグを解釈する（LRC 内の `[offset:]` は初期オフセットとして利用）。
   - 行の `endMs` が明示されない場合は次行の `startMs`（最終行は楽曲長または `+5000ms`）で補完する。
4. **グレースフル描画切替**:
   - `syllable` → 単語・音節ごとのプログレッシブカラオケスウィープ＋アクティブ行拡大（音節の浮き上がりとグローは設定でオンにしたときだけ）
   - `line` → アクティブ行全体のハイライト＋距離減衰フェード／ブラー
   - `plain` → スクロール可能なクリーンテキスト表示（アンビエント背景は維持）
   - `instrumental` / `none` → 中央ステータス表示＋代替プロバイダ再検索導線

### 6.3 描画・インタラクション仕様
- **動的アンビエント背景**:
  - 再生中楽曲のアルバムアートから抽出したカラーパレットと縮小画像を入力に、有機的に揺らぐメッシュグラデーション風の擬似 Kawase blur 背景を描画する。曲切替時は 600ms 程度で滑らかにクロスフェードする。揺らぎは PC（ブラウザを含む）だけで、スマホのブラウザと iOS / Android アプリでは静止画にする（クロスフェードは行う）。
- **歌詞行の視覚表現（Better Lyrics 風）**:
  - **アクティブ行**: スケール強調（例: `1.0` → `1.04` への滑らかな補間）、高輝度テキスト。微細なテキストグローは歌詞設定「歌詞の浮き上がりと発光」（`lyrics_pref_text_effects_v1`、既定オフ）がオンで、省電力モードでないときだけ付ける。行切替のスクロールと行の拡大・不透明度・ブラーは同じ時間・緩急（520ms・easeInOut）で動かし、スクロールだけ 340ms 先に始める。先に始めたスクロールは行の開始時にやり直さない。
  - **単語カラオケハイライト**: 現在の有効再生時刻 `effectivePosMs` に対し、単語ごとの進行率 `t = clamp((effectivePosMs - span.startMs) / (span.endMs - span.startMs), 0.0, 1.0)` を算出し、未歌唱色から歌唱済み色へのグラデーションマスクで滑らかに塗り進める。わずかな Y 方向リフトは上記の設定がオンのときだけ付ける（省電力モード中も付ける）。
  - **前後行の距離減衰（`--blyrics-line-blur` 風）**: アクティブ行からの行距離 `|index - activeIndex|` に応じて、不透明度を段階的に下げ（例: 1.0 → 0.55 → 0.32 → 0.18）、わずかな水平方向/ガウス風ブラーを与える。
  - **間奏（Instrumental Gap）インジケータ**: 長い無歌唱区間（例: 4 秒以上の空白）では、進行度に応じた 3 点パルスドットを表示し、次の歌い出しまでの待ち時間を可視化する。
- **スクロール制御 & タップシーク**:
  - アクティブ行がビューポートの上部 30〜38% 付近に収まるよう `ScrollController` で滑らかに追従アニメーションする。
  - ユーザーが手動でドラッグ・スクロールした瞬間に自動追従を一時停止し、距離減衰ブラーを一時解除して全行を鮮明に読めるようにする。画面下部に「同期に戻る」ピルボタンを表示し、一定時間（例: 4 秒）無操作またはボタンタップで現在行へ滑らかに復帰する。
  - 任意の歌詞行をタップすると、該当行の `startMs`（オフセット補正済み）へプレイヤーを即時シークする。
- **翻訳・ローマ字／ふりがな・タイミングオフセット**:
  - 翻訳行・ローマ字／ふりがな行は設定トグルで主歌詞の下に控えめなサブテキストとして併記可能。
  - オフセット調整（`-10 ms / +10 ms` ボタン＋スライダー、リセット。全体の調整と同じ部品 `LyricsOffsetControl`）は **曲ごと（`videoId` 単位）** に永続化し、同期評価時は常に `effectivePosMs = playbackPosMs + offsetMs` を使用する。 曲別の調整は、歌詞設定の行から開く画面下のパネルで行い、上に本物の歌詞を見せたまま合わせる（背景は暗くしない。低い画面では 1 段。同期歌詞が無い曲と取得中は開けない）。

### 6.4 軽量・省電力パフォーマンス設計（必須制約）

iOS デバイス（Impeller + Metal）上で **60fps（<16.6ms/frame）および ProMotion 120fps（<8.3ms/frame）** を発熱・バッテリー消耗なく維持するため、以下の設計制約を必須とする。

1. **毎フレームの大量 `ImageFilter.blur` / `BackdropFilter` 禁止**
   - 歌詞リストの全行や背景に大きな半径の `BackdropFilter` / `ImageFilter.blur` を毎フレーム適用することは禁止する（GPU レンダーパスとオフスクリーンテクスチャ生成が急増し、発熱・フレームドロップの主因になるため）。
2. **背景は低解像度テクスチャ＋軽量 `FragmentShader`（`shaders/ambient_blur.frag`）**
   - アルバムアート読み込み時に CPU/デコード側で低解像度（例: `64x64`〜`128x128` px）の `ui.Image` テクスチャへ縮小キャッシュする。
   - `CustomPainter` 経由で `shaders/ambient_blur.frag` へ「縮小テクスチャ」「時間 `uTime`」「アニメーション振幅」を渡し、1〜2 パスの軽量な擬似 Kawase サンプリングとゆっくりとした UV ドリフトを GPU 上で直接描画する。`FragmentShader` は 1 個を保持して使い回す（`docs/COMMON_SPEC.md` 1.4）。
3. **歌詞の `CustomPainter` 化と事前レイアウトキャッシュ**
   - 歌詞がロードされた時点および画面幅・フォントサイズ変更時のみ、各行・各単語の `TextPainter.layout()` と各スパンの矩形座標（`Rect`）を事前計算してキャッシュする。毎フレームのレイアウト再計算は行わない。
4. **ビューポートカリング（可視行限定処理）**
   - 現在のスクロール位置から画面内に見えている行インデックス範囲 `[firstVisible, lastVisible]` のみを描画対象とする。画面外行の描画・ブラー計算・シェーダー適用は完全にスキップする。
5. **非アクティブ行の `RepaintBoundary` / ラスタキャッシュ活用と更新局所化**
   - 毎フレーム（`Ticker`）で塗り直しが必要なのは **現在アクティブな行（および直前・直後の遷移中の行）と間奏インジケータのみ** とする。
   - 静止している非アクティブ行は、ブラー段階に応じたキャッシュ済み描画または軽量なアルファ減衰で描き、ブラーを使う場合も可視範囲内の前後数行に限定し、`RepaintBoundary` によるレイヤーキャッシュと組み合わせる。
6. **省電力モード（設定オプション）**
   - 「省電力 / 低モーション」トグルを用意し、有効時は背景シェーダーのアニメーション停止（静止グラデーション化）および非アクティブ行ブラーの無効化（アルファ減衰のみ）を行い、バッテリー消費をさらに削減できるようにする。

---

## 7. 音楽再生・YouTube Music 連携（Phase 2〜3）

### 7.1 YouTube Music InnerTube API 連携
- 使用エンドポイント群:
  - `youtubei/v1/browse`: Home / Explore / Library / プレイリスト / アルバム詳細 / 公式歌詞取得
    - 楽曲一覧（プレイリスト・アルバム・いいねした曲）は 1 ページ 100 曲で、棚末尾の `continuationItemRenderer`（旧形式は棚の `continuations`）のトークンで続きを `browse`（`continuation`）に取得する（新形式 `appendContinuationItemsAction`／旧形式 `musicPlaylistShelfContinuation` の両対応）。画面は先頭ページを即表示し、続きを届くたびに末尾へ足す。上限 5000 曲・60 ページ、同一トークンの繰り返しや続きの取得失敗はそこまでで打ち切る。
  - `youtubei/v1/search`: 検索（フィルタパラメータ切り替え、継続トークンによるページング）
  - `youtubei/v1/next`: 再生キュー、自動再生（Radio）、関連タブ、歌詞タブ `browseId` 解決
  - `youtubei/v1/player`: 音声ストリームフォーマットおよび再生メタデータ取得
- **アダプタ層による仕様変更耐性**: InnerTube の JSON 構造はネストが深く変更も入りやすいため、`YtmInnerTubeParser` 層にパース処理を閉じ込め、アプリ内部モデル（`YtmTrack`, `YtmShelf`, `YtmPlaylist` 等）へ変換してから UI に渡す。
- **YouTube Music 再生履歴への記録**: ログイン中（ネイティブ版のみ）、設定「再生と品質 › 再生履歴に記録」（初期値オン）が有効なら、曲の音が出始めた時点で 1 再生につき 1 回、認証済み WEB_REMIX の `player` 応答の `playbackTracking.videostatsPlaybackUrl` に `ver=2&c=WEB_REMIX&cpn=<16文字>&el=detailpage&cmt=0` を付けて Cookie＋SAPISIDHASH 付きで GET する（YouTube の履歴にはこれで載る）。さらに実際に聴いた区間を、一時停止・停止・シーク・曲の切り替え・曲の終了・ストリーム取り直しのたび、および再生中は 30 秒ごとに同じ cpn で `videostatsWatchtimeUrl` に `st`/`et`/`cmt`（曲内の秒）を付けて報告する（YouTube Music の履歴・Recap はこの再生時間の報告で載る。0.5 秒未満の区間は報告しない。極端に短い再生はスキップ扱いで履歴に載らないことがある）。一時停止・再開やストリーム再取得では記録を重複させず、1 曲リピート・終了後の再生で最初に戻った場合は新しい再生として記録する。ログアウト・記録オフにしたら、その時点の再生の残りは報告しない。ダウンロード済みの曲のオフライン再生・ローカル音源（デモ等）と Web 版は記録しない。Cookie を送るため記録先は https・ポート 443・userinfo なしの YouTube ドメインに限り、リダイレクトは追わない。失敗しても再生には影響させない。
- **最近再生した曲と公式履歴の統合**: ログイン中（ネイティブ版のみ、端末内の Cookie 認証）は、認証済み WEB_REMIX の `browse`（`FEmusic_history`）の最初の 1 ページから最大 50 曲を取り、ホーム・ライブラリの「最近再生した曲」に端末内の履歴とまとめて表示する。取得は起動時（認証の読み込み完了後）、前回の試行から 30 秒以上経って前面に戻った時、ホーム／ライブラリの引っ張り更新。まとめ方: 公式履歴を取り始めた後の端末内の再生と、取り始める前の再生のうち公式履歴に無い直近 15 分以内のもの（反映待ち）を、再生時刻の新しい順で先頭に重ね、その後ろに公式履歴を並べる（重複は先に出た方）。取り始める前の再生で公式履歴にある曲は公式の並びに任せ、他の端末で後から再生した曲より上に置かない。公式履歴は端末に保存しない（端末に保存するのは端末内の再生と再生時刻だけ。例外は「棚からの削除と「興味なし」」の項の並び）。ログアウト・アカウント切り替えでは取得を中断して公式履歴を捨てる。取得に失敗しても表示は保つ。「再生履歴に記録」がオフでも読み取りは行う。既知の制約: 公式に載らない再生（オフライン曲・記録オフ時・別の ID で公式に載った曲）は、再生から 15 分を過ぎると次の取得で統合表示から外れる。15 分以内かどうかは統合した時点で判定し、次の取得や再生までは並びを計算し直さない。
- **何も再生していない時のミニプレイヤー**: 起動後にまだ何も再生していない間は、統合後の「最近再生した曲」の先頭をミニプレイヤーに出す（進捗バーと次の曲ボタン、横スワイプの曲送りは無し）。その曲が公式履歴から来ていて、端末内の最後の再生と違う時は「他の端末で再生」と添える。再生ボタンまたは本体タップで、通常の曲タップと同じくその曲から再生し（続きは関連曲の自動キュー）、本体タップでは全画面プレイヤーも開く。元の端末のキューと再生位置は引き継がない。一度再生した後は、一時停止中の曲が残り、他の端末の曲には置き換わらない。
- **アーティスト・アルバムへの移動**: 曲・カード・キュー・検索結果の run にある `browseEndpoint` の `pageType`（ARTIST / USER_CHANNEL → アーティスト、ALBUM → アルバム、PLAYLIST → プレイリスト。無ければ browseId の接頭辞 UC・MPLAUC / MPRE / VL）から、曲のアーティスト（複数）とアルバムの ID、項目の種類を取り出して保存する（プレイリスト内の行 ID `setVideoId` は保存しない。接頭辞は PL・RD もプレイリストとして扱う）。入口は、全画面プレイヤーの曲名下「アーティスト • アルバム」（各名前を押すと全画面を閉じて移動）、曲の⋮メニュー「アーティストに移動」「アルバムに移動」（複数アーティストは選択シート）、アルバム画面の見出しのアーティスト名、検索の「アーティスト」フィルタと「すべて」の一番上の結果カード。ID が無い曲（端末の履歴から復元した曲など）は、その曲の watch-next の自分の項目から補う（再生中の曲は watch-next 取得時に自動で補う）。アーティストは `/artist` 画面で、全面アートワーク上に名前と月間視聴者数（`monthlyListenerCount`）、その下の行に左から登録ボタン（ログイン中のみ `subscription/subscribe` / `unsubscribe` で登録・解除、楽観更新＋解除確認ダイアログ＋失敗時ロールバック、応答 `actions[]` の `updateSubscribeButtonAction` / `updateSubscribeButtonCommand` で成功判定、未ログイン時は通知のみ、ログイン状態変化時は再取得し古い世代の結果を破棄）と右側にミックスボタン（ラジオ再生先）・丸い再生ボタン（シャッフル再生先）、続けて匿名 `IOS_MUSIC`（受信タイムアウト 10 秒、Web 版は呼ばない、完了時刻から 10 分間アプリ全体でキャッシュ、空は記憶し失敗は記憶しない、同時取得は共有）から非同期取得する新曲・注目カード（アルバム／プレイリストのみ、タップで `showYtmBrowseSheet` へ移動）、および公式が返す棚（人気曲は曲の一覧、それ以外はカード）を順に表示し、「すべて表示」は `/browse` でカードのグリッドまたは曲の一覧として開く。移動先の振り分けは全ての入口が通る `showYtmBrowseSheet` で行う。
- **棚からの削除と「興味なし」（#301）**: 曲のメニューに、履歴ページでは「履歴から削除」、ホームの「最近再生した曲」と「ダウンロード」の最近再生した曲では「最近再生した曲から削除」を出す。1 回のタップで、確認なしに端末内の記録とアカウントの再生履歴（`FEmusic_history` の `REMOVE_FROM_HISTORY`）から消し、結果を通知する。ダウンロードした曲は残す。未ログインと Web 版は端末内だけ。失敗したら元の位置へ戻す。公式履歴の 1 ページ目（確認時 200 件）より古い記録は対象外。クイックアクセスの項目には、公式と同じ「興味なし」（`NOT_INTERESTED`）を、公式が提供する項目にだけ出す。YouTube Music へ送り、固定中なら外し、再生か固定し直すまでアプリでも隠す。隠した項目と、他の端末での再生を見分けるための公式履歴の並び（videoId だけ、隠した曲がある間だけ）は、アカウント別に端末へ保存する。ステーション画面の「その他」には「ステーション履歴から削除」を出す。
- **ライブラリ画面と YTM 同期ピン止め**: ライブラリ画面の右上ヘッダーにプレイリスト作成（`+`、ログインかつ編集可能時）・履歴アイコン（タップで再生履歴画面を表示）・アカウントアイコンを並べる。ローカル検証・歌詞ツールカードおよび重複していた「高評価した曲」「いいねした曲」「最近再生した曲」セクションは廃止する。フィルタタグは「すべて」を置かず未選択を全体表示とし、`ダウンロード`・`プレイリスト`（`FEmusic_liked_playlists`）・`曲`（`FEmusic_liked_videos`）・`アルバム`（`FEmusic_liked_albums`）・`アーティスト`（`FEmusic_library_corpus_track_artists`）・`プロフィール`（`FEmusic_library_corpus_artists`）の順に並べ、選択中のタグを再タップすると未選択に戻る。「コレクション」見出しの代わりにソート選択ドロップダウン（公式 `musicMultiSelectMenuItemRenderer` の `browseSectionListReloadEndpoint` continuation 優先、無ければローカル並び替え）とリスト／グリッド切替を配置する。YouTube Music 応答のメニュー内 `KEEP` / `KEEP_OFF` トグルからピン状態と `feedbackToken` を抽出し、ホーム 3×3 とライブラリ共通の `ytmQuickAccessPinsProvider` でサーバーと同期する（ピン止め／解除時は `youtubei/v1/feedback` へ送信し、失敗時はロールバック）。同期時は既存ピンの順序を保ったまま項目情報をその場で更新し、新規ピンは末尾へ追加、サーバー側で解除されたピンは削除する（上限 9 件到達時は未確認の古いピンを優先して押し出す）。ホーム最上部の 3×3 クイックアクセスは、ピン止め項目＋「もう一度聴く」棚＋最近再生した曲＋他棚から重複なく最大 26 項目を補充し、3 ページ目の右下（27 枠目）にランダム再生用のサイコロタイル（斜め 3 点）を配置して 3 ページすべてを 3×3 満杯にする。
- **アプリアイコン単一マスター生成・iOS 26 `.icon`・Android Adaptive**: 全 6 系統（`ytm` Candy / `ytm_ios` 純粋 iOS 風 / `ytm_flat` Android 向け YT Music 偽装 / `current` クラシック / `a` グラス歌詞 / `k3` アンビエント K）× 12 色 = 72 種を `tool/icon_variants/generate_variants.py` と統合スクリプト `tool/icon_variants/generate_all_icons.py` の単一マスターから決定論的に生成する。iOS は Xcode 26 `.icon` レイヤーバンドル 73 種（`AppIcon.icon`＋非デフォルト 71 種＋互換 `kotone_ytm_sunset.icon`、`ios/Runner/Icons/` と `project.pbxproj` 同期）で透過前景と Liquid Glass を適用し、Android は本家準拠の Light `#FFFFFF` / Dark `#141418` `<background>` を維持した Adaptive Icon（`ytm_flat` は Material 52dp キーライン、非 `mono` は型抜き前景、ディスク系 `mono` ダーク時のみ白内抜き前景でコントラスト `>= 4.5:1`、Android 13+ monochrome は修正済み Tinted 輝度極性から生成）を出力する。
- **曲数の表示**: アルバム・プレイリスト画面の見出しに、公式の見出し（`secondSubtitle`）の「N 曲 • X 分」を出す（無ければ読み込んだ曲から数え、続きの読み込み中は「N+ 曲」）。一覧のカードは、公式の副題に曲数がある時だけ添える。
- **自動再生**: キュー画面の末尾に「自動再生」スイッチ（初期値オン、端末に保存）。オンで、リピートがオフ・シャッフルがオフの時、キューの残りが 2 曲以下になったら、キュー末尾の曲を種に `next`（`playlistId: RDAMVM<種>`）で関連曲を取り、種・再生中の曲・キューの曲を除いてスイッチの下に薄く並べる（最大 25 曲）。曲を選んだ直後は watch-next でキューが作り直されるのを待ってから取る。キューの最後の曲が終わる、または最後で「次へ」を押すと、関連曲の先頭をキューの末尾へ移して再生を続ける（取得中なら待ち、待つ間に別の曲を再生したら移らない。取得に失敗したら従来どおり止まる／先頭へ戻る）。薄い曲を押すとその曲までをキューへ移して再生する。種（キュー末尾）が変わると取り直し、関連曲をキューへ移した時は残りを保つ。全曲／1 曲リピート中・シャッフル中・オフでは取得せず、手元の関連曲も捨てる。キューが 1 曲でも関連曲があれば「次へ」のスワイプ演出を出す。
- **プレイリスト（ログイン時のみ、YouTube Music に保存）**: 認証済み WEB_REMIX（いいねと同じ経路、Web 版は `tool/serve_web.mjs` の許可一覧に追加）で、作成（`playlist/create`: 名前・説明・公開設定〔初期値は非公開〕・任意で最初の曲）、追加（`browse/edit_playlist` `ACTION_ADD_VIDEO`）、曲の削除（`ACTION_REMOVE_VIDEO` + `setVideoId`）、並べ替え（`ACTION_MOVE_VIDEO_BEFORE`、最後尾は後ろの行を省く）、名前・説明・公開設定の変更（`ACTION_SET_PLAYLIST_NAME` / `_DESCRIPTION` / `_PRIVACY`、変えた項目だけ）、削除（`playlist/delete`）を行う。編集・削除には `VL` を外した ID を渡し、`status` が `STATUS_SUCCEEDED` 以外は失敗とする。入口は、ライブラリの「新しいプレイリスト」（作成後にその画面を開く）、曲の⋮メニューと全画面プレイヤーの「プレイリストに追加」（`playlist/get_add_to_playlist` の自分のプレイリスト一覧と新規作成）、自分のプレイリスト画面（編集できる見出し `musicEditablePlaylistDetailHeaderRenderer` の時）の⋮メニュー「プレイリストから削除」、見出しの「並べ替え」（ドラッグ）と⋮メニュー（名前・説明・公開設定の編集、確認してから削除）。公式の応答には「曲がすでに入っているか」が無いため、追加前にそのプレイリストの中身を読み、同じ曲があれば「すでに追加されています。追加しますか？」で確認する（読めなければそのまま追加）。削除・並べ替えは続きを読み終え、上限で打ち切っていない時だけ行い、操作は 1 つずつ送る。画面を先に更新し、失敗したら公式の内容を取り直して戻す。曲を削除した後の見出しの曲数は数え直して出す。作成・変更・削除の後はライブラリの端末キャッシュを取り直し、削除したプレイリストのクイックアクセスのピンを外す。作成直後のプレイリストは公式が見出しを返すまで少しかかるため、このアプリで作ったもの（起動中のみ記憶）は見出しが無くても編集・削除できる。自分のプレイリストの画面では、本家と同じく「おすすめ」（プレイリストの応答の 2 列目のセクション一覧の続きにある棚。「更新」は棚の `reloadContinuationData`）を曲の一覧の下（空ならその位置）に並べ、＋で追加して一覧へ移す（`edit_playlist` の応答の `setVideoId` を付けるので、追加後も削除・並べ替えできる。失敗したらおすすめへ戻す）。見出しの「曲を追加」から曲を検索し、＋で続けて追加できる（閉じた時、1 曲以上追加していれば取り直す）。追加・削除・並べ替えはいずれも 1 つずつ送り、取り直す間も今の一覧を残す。重複は画面に読み込み済みの曲で判定する（読み終えていない時だけ中身を読み直す）。曲の⋮メニューと見出しの⋮メニューは最前面（root navigator）に出す。未ログインでは項目を出さない。
- **音声ストリーム解決（Premium 高音質）**: 設定の音質が「高音質（Premium）」（初期値）でログイン済みの場合、まず認証済み WEB_REMIX クライアント（Cookie＋SAPISIDHASH）で `player` を解決する。返る `signatureCipher` 形式のフォーマットは、yt-dlp/ejs の EJS ソルバー（バージョン固定＋SHA-256 検証で実行時取得、永続キャッシュ）を隔離 WebView（空白ページ、ナビゲーション禁止、JS チャンネルなし）で実行して sig / n を解読する。フォーマット優先順位は Android: itag 774（Opus 約256kbps）→ 141 → 251 → 140、iOS: 141（AAC 256kbps）→ 140（Opus 除外）。774/141 が返らない場合（非 Premium・曲依存）は解読結果を使わず匿名経路へ落とし、次曲で再試行する。認証エラー（LOGIN_REQUIRED / 401 / 403）の場合のみ同じ認証情報での再試行をセッション内抑制する。Premium 経路全体のタイムアウト予算は10秒で、超えたら匿名経路へ落とす。ソルバーとプレイヤースクリプトは永続キャッシュし（プレイヤーは12時間で失効、破損時は再取得）、ログイン確認後・高音質切替時に先行初期化して再生開始をブロックしない。解読失敗時はプレイヤーキャッシュを捨てて1回だけ再試行する。ダウンロードも同じ経路・優先順位で、保存ファイルの拡張子は実コンテナ（Opus は `.webm`、AAC は `.m4a`）に合わせる。Web 版は対象外で従来音質とし、設定画面にその旨を表示する。Cookie 値・署名済み URL はログに出さない。iOS も Android と同じく高音質設定なら Premium 経路を第一候補とし、ウォームアップも行う（2026-12-14 再有効化。0.1.42 で無効化した原因は、解読用 WebView が WKWebView で初回の about:blank 読み込みまでナビゲーション禁止に掛かり解読器が初期化できなかったことで、読み込み前の about: のみ許可して修正済み）。匿名の全経路が再生不可（Premium 限定曲など）でログイン済みの場合は、音質設定・プラットフォームによらず認証経路を最後の手段として試し（予算25秒、標準音質 251/140 も受け入れる）、その後に代替アップロードを探す。再生のための取得では、匿名の全経路が `LOGIN_REQUIRED` を含む再生不可系の応答だった場合と、先の Premium 試行が空振りした場合も、この最後の手段を試す（ダウンロードの条件は従来どおり。#171）。また、再生失敗時のストリーム再取得は Premium 経路を再試行せず匿名経路のみで再解決し、音質設定の保存値読み込みが完了するまでは高音質として扱わない（保存値が通常音質でも初期値の高音質の間に Premium 経路が走る競合の対策）。
- **音声ストリーム解決（匿名）**: Premium 経路が使えない場合、`player` リクエストは認証ヘッダーを付けず、VISIONOS → IOS クライアントの順に匿名で解決する。VISIONOS の直接 URL は、匿名セッションによっては先頭約 1MiB より先が 403 になる（#418）。そのため、ライブ以外では URL を返す前に末尾 1 バイト（`Range: bytes=<clen-1>-<clen-1>`、上限 1.2 秒、iOS は HLS マニフェスト取得と同時）を確認し、403 なら IOS を飛ばして IOS_PRODUCER の URL へ切り替える（iOS は IOS_PRODUCER の HLS を使い、直接 URL を予備にする。HLS が無いか取得できなければ直接 URL を使う）。確認の対象は `https` の `googlevideo.com` 系 `/videoplayback` で `clen` が正の整数の直接 URL だけで、HLS とそれ以外の URL は確認せずに使う。1MiB 直後の小さい Range は断られるセッションでも通るため、確認には使わない。403 以外の応答・エラー・時間切れ、または IOS_PRODUCER で得られない場合は VISIONOS の結果を使う。再生専用の匿名 `visitorData`（www ホストから認証なしで取得）を閲覧系と分離し、UNPLAYABLE 応答時は破棄して次回再取得する。Music Premium 限定曲など匿名経路が UNPLAYABLE の場合は、曲名・アーティスト・再生時間（±3 秒）の一致と除外語チェックを通った代替動画（MV 等）を動画フィルタ検索で探し、表示メタデータと歌詞は元の曲のまま音源だけ差し替える。自信のある候補がなければ従来どおりエラーとし、誤った曲を再生しない。見つけた代替はセッション内キャッシュし、再生できなくなったら破棄して再検索する。Cookie 認証は WEB_REMIX 以外の player クライアントで拒否される（HTTP 400）ため、認証付き解決は WEB_REMIX 経路に限る。
- **オフラインダウンロードの順次実行とキュー永続化**: 一括ダウンロードを含め `DownloadController` の同時実行数は 1 曲ずつ（`_maxConcurrent = 1`）とし、1 曲の中で音声取得と並行してジャケット画像・同期歌詞を取得する。実行中および待機中のダウンロードキューは `SharedPreferences`（`download_pending_queue_v1`）に永続化し、ダウンロード途中でアプリを終了しても次回起動時（`AppShell` 初期化時）に未保存の曲を先頭から自動で再ダウンロード・続行する。個別キャンセル・全削除した曲および失敗した曲は永続キューから除外する。
- **ライブラリの 3 点メニュー（2026-12-16）**: ライブラリのリスト表示のまとまり（アルバム・プレイリスト・アーティスト）は右端を縦の 3 点のボタンにし（ピン止めボタン・「>」は出さない）、リスト・グリッドとも長押しで同じメニューを開く（長押しで直接ピン止めはしない）。曲の行は曲の 3 点メニューのままで、長押しでも同じメニューを開く。項目は、アルバム: シャッフル再生／次に再生／キューに入れる／ダウンロード または ダウンロードを削除／ライブラリに保存 または ライブラリから削除（ログイン中のみ）／ピン止め または ピン止めを解除、プレイリスト: 同じ＋編集、アーティスト: シャッフル／Mix 再生／共有（`https://music.youtube.com/channel/<ID>`）、自動のまとまり（「ダウンロードした曲」・スマートダウンロード・保存した曲から作るアルバムのまとまり）: シャッフル再生／次に再生／キューに入れる／ダウンロードを削除。Web 版は共有・ダウンロード関係を出さない。「ダウンロード」タブのまとまりは保存済みの曲だけを使い、ライブラリのまとまりは本家から全曲を最後まで読んで使う（「次に再生」「キューに入れる」は全曲を順番どおりに入れる）。ダウンロードは読み込み完了時点の再生可能な全曲を手動のまとまりとして保存し、続きの取得に失敗・上限で打ち切られたときは保存しない（プレイリスト画面のダウンロードのボタンも読み込み完了まで押せない）。ライブラリに保存・削除は `like/like`・`like/removelike` に `{"target": {"playlistId": <ID>}}` を送る（プレイリストは `VL` を外した ID、アルバムは見出しの再生ボタン、無ければ microformat の正規 URL から取る `audioPlaylistId`＝`OLAK5uy_…`）。保存済みかどうかはライブラリの一覧から開いたか、アカウントのライブラリ一覧に同じ browseId があるかで判断し、成功したらライブラリ一覧を取り直す。編集はプレイリスト画面を開き、読み込み後に自分のプレイリストなら「名前・説明・公開設定を編集」を出す（自分のでない・読み込めないときは案内を出す）。
- **ダウンロードの表示と保存の記録（2026-12-16）**: 「ダウンロード」タブの行・グリッドはライブラリの行・カードと同じ寸法・文字で、副題の先頭に ✓（スマートダウンロードは ✨）を付ける。保存したまとまりはプレイリストと同じ画面（`YtmCollectionRouteArgs.downloadedCollectionId`）で開き、保存の記録の読み込みを待ってから、記録の全曲を並べて未保存の曲を灰色（不透明度 40%）にする（見出しの再生・シャッフルは保存済みの曲だけ、編集は出さず、本家にあれば「オンラインで開く」を出す）。本家にあるまとまりは裏で本家の一覧を読み、打ち切りなしで読み終えたら記録を更新する（並びは本家の順、本家から消えた保存済みの曲は末尾に残し、未保存の消えた曲は除く）。読み込みを始める前の記録の `revision` と違えば（その間に保存・削除があれば）更新しない。自動のまとまりは保存済みの曲だけを並べる。保存の記録（`download_collections_v1`）は全曲の情報（`tracks`）と `revision` を持ち、曲の情報を持つ手動のまとまりは保存に失敗・取り消しになっても自動では消さない（古い記録・スマートダウンロードの記録は、保存済み・保存中の曲が無くなったら消す）。保存のときにまとまりの画像（544px）と曲のサムネイル（120px）を端末に取っておき（キー `collection:<ID>`・`thumb:<videoId>`、4 本ずつ並行、失敗は飛ばして診断ログに件数を残す。Web 版は保存しない）、表示は曲を保存したときの画像 → 取っておいたサムネイル → ネットの画像の順に使う。サムネイルはどれかのまとまりが使う限り残し、まとまりの画像はその記録が消えたら消す。すべて削除で画像も消す。記録を変える処理（保存・曲の情報の更新・削除・スマートダウンロードの反映・曲の削除・すべて削除・単曲の印）は 1 本の順番待ちで実行し、起動時の記録の読み込みもその先頭で行う。永続化は書く時点の最新の状態を書く。スマートダウンロードの更新は候補の取得を順番待ちの外で行い、取得中に自動のまとまりの削除・すべて削除があったら反映しない。1 曲だけで保存した曲は `downloads_standalone_track_ids_v1` に記録し（すでに保存済み・保存中でも記録する。曲を削除したら外す）、まとまりの削除では、ほかのまとまり（手動・スマートとも）にも単曲にも入っていない曲だけを消し、保存中・待機中の同じ条件の曲は取り消す。自動のまとまり（スマートダウンロード）の削除は、手動のまとまり・単曲にも入っている曲を残す。この記録を入れる前に単曲で保存した曲は単曲と分からない（まとまりの削除の対象になりうる）。

### 7.2 iOS `AVPlayer` コーデック制約への対応
- **制約**: YouTube / YTM の `adaptiveFormats` には WebM / Opus（`itag 251` 等）が多数含まれるが、iOS 標準の `AVPlayer`（`just_audio` のバックエンド）は **WebM / Opus コンテナをネイティブ再生できない**。
- **解決方針（ストリーム選定ルール）**:
  1. `player` 応答の `streamingData.adaptiveFormats` から **`audio/mp4`（AAC-LC / `mp4a.40.2`、`itag 140` / `141` 相当）** の最高ビットレート音声ストリームを最優先選択する。
  2. 必要に応じて `streamingData.hlsManifestUrl`（HLS）をフォールバックとして利用する。
  3. 署名付き URL（`signatureCipher`）や Bot 対策パラメータが必要な場合は、クライアント識別コンテキストの適切な選択と必要最小限のローカル解決モジュールを `StreamResolver` 内に隔離して実装する。
  4. ストリーム URL の有効期限（通常約 6 時間）切れによる再生エラーを検知した際は、現在再生位置を保持したまま自動で再解決・復帰する。取得に失敗しても、最初の失敗から約 30 秒は間隔を空けて取り直し、その間は読み込み中の表示を保つ（#171。詳細は `COMMON_SPEC.md` §3.1）。

### 7.3 バックグラウンド再生・ロック画面連携
- `ios/Runner/Info.plist`: `<key>UIBackgroundModes</key><array><string>audio</string></array>` を設定。
- `audio_session`: `AVAudioSessionCategory.playback` を設定し、電話着信等の割り込み（Pause / Duck / Resume）とイヤホン抜去時の自動一時停止をハンドルする。
- `audio_service`: ロック画面およびコントロールセンターの Now Playing 情報（曲名、アーティスト、アルバム、アートワーク、再生時間、再生位置）の更新と、Remote Commands（再生/一時停止/次曲/前曲/シーク）を受け付ける。

### 7.4 Google ログイン（Phase 3）
- `webview_flutter`（iOS 上は `WKWebView`）を用いて Google / YouTube Music ログインページを表示し、ログイン完了後の認証 Cookie（`SAPISID`, `__Secure-3PAPISID`, `SID`, `HSID`, `SSID`, `APISID` 等）を抽出する。
- 抽出した Cookie は `flutter_secure_storage`（iOS Keychain）に暗号化保存し、InnerTube リクエスト時に `Cookie` ヘッダおよび `SAPISIDHASH <timestamp>_<sha1>` Authorization ヘッダを生成して送信する。
- 未ログイン（ゲスト）モードでも検索・再生・歌詞表示が完全に動作することを必須要件とし、ログイン機能はライブラリ・いいね・履歴同期のための拡張として提供する。

---

## 8. 開発フェーズ計画

### Phase 1: 基盤構築・CI/CD・歌詞エンジン MVP
**ゴール**: Windows 上でホットリロード開発しつつ、GitHub Actions で未署名 `.ipa` を出力でき、実 Unison / LRCLIB データを用いた 60/120fps 同期歌詞ビューアが単体で動作すること。
- Flutter プロジェクト雛形作成（iOS / Windows / Web 構成、`Info.plist` バックグラウンドオーディオ下地含む）
- GitHub Actions ワークフロー（`flutter analyze` / `flutter test` + `macos-latest` 未署名 `.ipa` 生成）
- 歌詞ドメインモデル & パーサー実装（`TtmlParser`, `EnhancedLrcParser`, `LrcParser`, `PlainLyricsParser`）＋ 網羅的ユニットテスト（`x-bg`, `ttm:agent`, CJK/欧文空白、複数タイムスタンプ、時刻境界）
- Unison API + LRCLIB プロバイダ実装 & フォールバック統合（Unison Attribution フッター含む）
- 軽量 `FragmentShader`（`shaders/ambient_blur.frag`）アンビエント背景 + `CustomPainter` ベース歌詞ビューア MVP
- Phase 1 検証用「歌詞プレイグラウンド / デモプレイヤー」（実 API 検索・再生クロックシーク・サンプルアート背景での動作確認）

### Phase 2: YouTube Music 連携・ネイティブオーディオ再生
**ゴール**: YouTube Music から楽曲を検索・探索・再生でき、iOS でバックグラウンド再生・Now Playing 操作・3 タブプレイヤーがシームレスに動くこと。
- InnerTube クライアント（`search`, `browse`, `next`, `player`）と `AVPlayer` 向け AAC/HLS ストリーム解決
- `just_audio` + `audio_service` + `audio_session` による再生キュー・バックグラウンド再生・ロック画面連動
- YTM 準拠 UI（Home / Explore / Library 骨格 / Search / 永続ミニプレイヤー / フルスクリーンプレイヤー「次の曲・歌詞・関連」タブ）
- 実再生時刻ストリームと Phase 1 歌詞エンジンの接続、YTM 公式歌詞フォールバック接続

### Phase 3: Google アカウント連携・翻訳/音訳・仕上げと実機最適化
**ゴール**: アカウント連携、外国語歌詞の翻訳・ローマ字／ふりがな表示、曲別オフセット保存、実機プロファイリングを完了し、日常利用可能な完成度へ引き上げること。
- `WKWebView` Google ログイン・Keychain Cookie 永続化・`SAPISIDHASH` 認証によるライブラリ／いいね／再生履歴同期
- 翻訳・ローマ字／ふりがなパイプライン（TTML 内蔵データの優先利用＋オンデマンド変換・キャッシュ）
- 曲別（`videoId` 単位）タイミングオフセット調整 UI ＆ `drift` (SQLite) 永続化
- iOS 実機での Impeller GPU/CPU フレームタイム計測・メモリ/バッテリー最適化、省電力オプション調整
- 有償 Apple Developer 署名ビルド向けワークフロー分岐とドキュメント整備

---

## 9. リスクと運用上の制約

1. **Unison Community License の継続遵守**
   - リポジトリの公開状態・OSI ライセンス維持・無料提供・Attribution 表示をリリースチェック項目に組み込む。
2. **YouTube / InnerTube API の仕様変動**
   - クライアントバージョンやレスポンス構造の変更に備え、InnerTube 固有の JSON パス参照を単一パーサー層に閉じ込め、テストフィクスチャで回帰検知できるようにする。
3. **iOS サイドロード（SideStore / AltStore）の制約**
   - 無料 Apple ID での再署名は 7 日ごとの更新が必要であり、App ID 上限（通常 10 個）を圧迫しないよう不要な App Extension を増やさず単一ターゲット（`Runner`）構成を維持する。
4. **Windows ローカル開発環境と iOS 固有機能の差異**
   - `just_audio` / `audio_service` / `webview_flutter` 等の iOS 依存プラグインはプラットフォーム抽象インターフェース越しに利用し、Windows 上でもモックまたはデスクトップ互換バックエンドで UI と歌詞開発がブロックされないようにする。
5. **リポジトリ名の運用（2026-12-22 リネーム）**
   - 本リポジトリは `Hisame1119/ytm-lyrics-ios` から `Hisame1119/kotone` へリネーム済み。旧 URL は新 URL へリダイレクトされるが、**旧名 `ytm-lyrics-ios` で新規リポジトリを作らない**。作ると旧 URL のリダイレクトが切れ、既存ビルドの更新確認・アプリ内リンク・外部からのリンクが壊れる。
   - 新規リポジトリが必要な場合は旧名以外の名前を使う。やむを得ず旧名を使う場合は、リダイレクトに依存する参照が残っていないことを確認し、影響範囲を Issue で合意してからにする。
   - CI 成果物名 `ytm-lyrics-ios-ipa` 等はリポジトリ名ではなく成果物名であり、この制約の対象外（同期処理が成果物名で取得するため変更しない）。
- **メニューのシートと長押し（2026-12-16）**: 曲・まとまりのメニューは小さな窓ではなく、ホームの 3×3 の長押しと同じ形の下からのシート（つまみ・画像と題名の見出し・区切り線・項目。iOS は Liquid Glass、Android は濃い色。幅は 600 まで）で出す。曲の行・まとまりの行・棚のカード・ライブラリの行とグリッドなど、曲やまとまりが出るところでは長押しでもメニューを開く。曲のメニュー: 見出しにいいね・閉じる、上に大きなボタン（次に再生／プレイリストに追加（編集できるとき）／共有 `https://music.youtube.com/watch?v=<ID>`）、その下にミックスを再生（`RDAMVM<ID>` の watch-next、その曲を先頭に）／キューに追加／ダウンロード／アルバムに移動／アーティストに移動／ピン止め／プレイリストから削除（自分のプレイリスト）。まとまりのメニュー: 上に大きなボタン（アルバム・プレイリスト: シャッフル再生／次に再生／共有、アーティスト: シャッフル／ミックスを再生／共有）、その下に残りの項目。共有の URL はプレイリストは `playlist?list=<VL を外した ID>`、アルバムは `browse/<ID>`、アーティストは `channel/<ID>`。
- **キーボードとタブ（2026-12-16）**: キーボードが出ても下のタブの位置は変えない（土台の画面はキーボードに合わせて縮めず、各画面の中身がそれぞれキーボードを避ける）。

---

## 10. Windows PC 版（`pc/`）UI/UX・ウィンドウ管理・レスポンシブ仕様（v0.2.0、2026-12-17）

- **テーマ宣言フィールドと既定テーマ（`kotone`）**: `kotone.json` の挙動はすべて `preset.rs` の宣言フィールド（`integrated_idle_secs`, `cursor_swipe`, `bar_disable_swipe`, `settings_in_topbar`, `sidebar_under_bar`, `account_menu`, `responsive_mobile`）で制御し、他テーマプリセットへは影響を与えない。
- **テーマは Kotone に固定（#88、2026-12-22）**: 内蔵テーマは `kotone.json` のみ。設定のテーマ一覧・インストール済み／コミュニティテーマ・テーマファイルの読み込み・テーマリンク（`ytm-rs://theme/…` 等）からのインストールと、歌詞設定の「歌詞の見た目」（他テーマの歌詞スタイル）は廃止。保存キー `theme` / `default_theme` / `lyric_look` と環境変数 `YTM_THEME` は読まず、Kotone 以外を保存していた環境も次回起動から Kotone で開く。設定ファイルの書き出し・取り込みからもこれらのキーを外し、旧ファイルの取り込みではそのキーだけ無視する。ライト/ダーク・アクセントカラー等の色設定は従来どおりで、設定タブ名は「カラー」（英語 Colors、`settings-colours`）。ミニプレイヤーのピルの一行歌詞は旧 Lucid の歌詞スタイルを `assets/pill_lyrics.json` として持つ（テーマではない）。ディスク上のインストール済みテーマファイルは消さず、読み込まないだけ。
- **カラーモードの既定はダーク（#378）**: 「システム / ライト / ダーク」の 3 択（保存キー `appearance`）。保存値が無い時と読めない値の時はダークで始める。保存済みの値は「システム」を含めて変えない（以前の既定値と選んだ値を区別できないため移行しない）。
- **ライトテーマのバーの濃さ（#361）**: ライトではバーにぼかしを使わないため、`bar_fill` の白い塗りはテーマの `bar_alpha` にかかわらず 92% 以上にする（`LIGHT_BAR_ALPHA`）。背後が黒でも曲名・アーティスト名・時間が 4.5:1 以上になる。対象は通常のバー、狭い画面のミニプレイヤーと下部ナビ。ダークと単色背景のときは `bar_alpha`・背景色のまま。
- **ウィンドウ管理・タイトルバー**:
  - クラシックタイトルバー（右上の標準 `— □ ×` 配置）を既定 ON（未保存時 `true`、保存値優先）とする。
  - Windhawk 検出時は `WS_CAPTION` を落とす代わりに `Strip::SystemMenu`（`WS_SYSMENU` のみ除去）を適用し、`WS_CAPTION | WS_THICKFRAME` を維持してタイル型 WM（komorebi 等）の認識・リサイズと互換にする（`YTM_CAPTION_FIX=off` で無効化可能）。
  - 最小ウィンドウサイズは `responsive_mobile == true` のテーマで `COMPACT_MIN_SIZE = [360, 480]`、それ以外のテーマで `MIN_SIZE = [760, 480]` を起動時・ミニプレイヤー復帰時に適用する（テーマは Kotone 固定のため実際は `COMPACT_MIN_SIZE`）。
- **サムネイル表示の高速化**: アルバム・検索・プレイリスト等のサムネイルはロード完了時に `0.08s`（初期アルファ `0.15` → `1.0` のイーズアウト、`anim_off` 時は即時 `1.0`）で表示し、取得待ちの再描画間隔を `33ms` とする。
- **サイドバー・トップバー・アカウントメニュー・ライブラリ**:
  - `sidebar_under_bar` 有効時は左サイドバーを画面最下部まで描画し、フローティングミニバー（最大幅 `880pt`、低評価なし、音量バー横方向インライン展開、ボタン外クリックでメインプレイヤーへ遷移しサムネイル追尾ヒーロー遷移を行う）を `Order::Middle` の `Area` として前面に重ねる。サイドバーのプレイリスト一覧末尾には `bar_height + 16pt` の余白を設け、最下段までスクロールしてミニバー上へ引き上げられるようにする。
  - 設定ボタンはサイドバー最下部からトップバーのアカウントアイコン左隣へ退避する（クラシック・ノッチ両対応）。加えて、左ナビ（アイコンレール時も同じ）の「一緒に聴く」直下にも設定の行を置き、どちらからも同じ設定シートを開く（#143）。設定の行は設定シートを開いている間だけ選択表示になり、その間は他の行の選択表示を外す。
  - アカウントアイコンからドロップダウンメニュー（ログイン時はアカウント名・履歴・アカウント設定・確認ダイアログ経由のログアウト、未ログイン時は Google でログイン・アカウント設定）を開く。
  - ライブラリ画面のタブは 1 行横スクロールとし、`ダウンロード` を上位へ配置、`履歴` はタブから除いて画面右上の履歴アイコンへ集約する。
- **メインプレイヤー（Now Playing）整理・アイドルモード・ジェスチャー**:
  - 左右ペイン間の縦区切り線、歌詞上部ツールバー、速度/エフェクトボタンを撤去し、右上ヘッダーは左から `[…]` → `[全画面表示]` 順、ダウンロードボタンは曲名行のハート左隣に配置する。メインプレイヤー展開時はミニバーを収納する。「ミニプレイヤーを常に表示」（`keep_mini_in_np`）が有効な時は、同じミニバーを幅・位置・ボタンの場所を変えずに展開中も残し、曲の部分（サムネイル・曲名・アーティスト名・ハート・曲メニュー）だけを消す。サムネイル下の操作ボタンは開閉中も含めて出さない（#379）。
  - 再生中に `3.0s` 無操作でコントロール群がフェードアウト（`0.45s`）し、`idle_t > 0.85` ではサムネイル内下縁へ表示専用の細線シークバーを重ね、曲名・アーティスト名をサムネイル左端基準の左寄せへ移動する。完全アイドル時は再描画タイマーを停止し、1px 以上のポインタ移動・キー・スクロール等で `0.20s` 復帰する（アイドル中のブラインドクリックは、サムネイル上＝復帰＋再生/一時停止、サムネイル外＝復帰のみ消費）。
  - `np_gesture.rs` によりマウス・タッチ共通で下スワイプ閉じる（ロック `8pt`・距離 `80pt` または速度 `360pt/s`・減衰 `0.65`・バネ物理 `mass=0.8, k=260, c=26`）およびサムネイル左右スワイプ曲送り（閾値 `36pt` / `240pt/s`・最大移動 `72pt`・端部抵抗 `0.35`・フェード `1.0→0.35`・`130ms` 退場 / `240ms` 入場、`Repeat::One` 隣接移動・3 秒超の前曲スワイプ頭出し対応）を提供する。
- **3 段階レスポンシブ（360pt〜Wide）**:
  - ヒステリシス `±16pt`（`624/656pt`, `944/976pt`）で **Wide**（展開サイドバー＋2 カラム NP）、**Medium**（自動アイコンレイル化・一時展開上書きは保存設定非破壊＋2 カラム NP）、**Compact**（サイドバー非表示・フローティングガラス 3 タブボトムナビ・再生中のみ表示されるモバイルミニバー・32pt クラシックウィンドウボタン帯の下 `y=36pt` に全幅トップバー・1 カラム縦型 NP `compact_integrated_body`）へ切り替わる。`360×480` 最小サイズでも全コントロールが画面内に収まる。
