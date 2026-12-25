<p align="center">
  <img src="assets/branding/readme_header.png" alt="Kotone — See the sound behind the lyrics. A lyrics-first YouTube Music client for iOS, Android, and Windows" width="100%">
</p>

<p align="center">
  <a href="README.md">English</a> ｜ <strong>日本語</strong>
</p>

<h1><img src="assets/branding/app_icon.png" alt="" width="40" align="absmiddle"> Kotone</h1>

**歌詞の向こうに、音が見える。**

歌詞を主役にした、YouTube Music のための非公式クライアントです。歌に合わせて歌詞が単語ごとに光り、翻訳とローマ字も並べて表示できます。

無料 ・ オープンソース ・ 広告なし ・ **現在ベータ版**

**[公式サイト](https://kotone.hisameria.com)** ｜ **[ダウンロード](https://kotone.hisameria.com/#download)** ｜ **[入れ方ガイド](https://kotone.hisameria.com/guide)** ｜ **[よくある質問](https://kotone.hisameria.com/#faq)**

| 対応環境 | バージョン |
| :--- | :--- |
| iPhone / iPad | iOS 16.0 以降 |
| Android | Android 7.0 以降 |
| Windows | Windows 10 / 11（64 ビット） |

> Kotone は個人が開発している非公式のアプリで、YouTube / Google とは関係ありません。YouTube 側の変更で、再生・ログイン・歌詞が一時的に使えなくなることがあります。

## できること

- **単語単位の同期歌詞** — 歌っている単語が光ります。バックボーカルや掛け合いも分けて表示します。
- **翻訳とローマ字** — 元の歌詞の下に並べて表示します。スマホ版の翻訳は、歌詞に含まれている場合に日本語・英語・韓国語・中国語から選んだ言語で表示します。PC 版は、含まれていない翻訳も補えます。
- **複数の歌詞ソース** — スマホ版は 10 系統、PC 版は 5 系統から探します（[一覧](#歌詞ソース)）。
- **軽くてなめらか** — アルバムアートの色を使った背景を軽量に描画します。スマホ版は画面に合わせて最大 120fps で動きます。
- **オフライン再生** — 曲を端末に保存しておけば、通信のない場所でも再生できます。
- **バックグラウンド再生** — スマホ版は、ロック画面やコントロールセンターから操作できます。
- **ライブラリと同期** — YouTube Music のアカウントでログインすると、ライブラリや高評価した曲を使えます。
- **Windows PC でも** — 同期歌詞をそのままに、キーボードやメディアキーで操作できます。

### 歌詞ソース

| 版 | 系統数 | ソース |
| :--- | :--- | :--- |
| スマホ版（iOS / Android） | 10 | Unison、AMLL TTML Database、BuaaaBot、LyricsPlus、LRCHub、LRCLIB、NetEase Cloud Music、KuGou、LiriQo、YouTube Music |
| PC 版（Windows） | 5 | Better Lyrics、Unison、LRCLIB、NetEase Cloud Music（初期設定はオフ）、YouTube Music |

使うソースと優先順は設定で変えられます。どのソースにも歌詞がない曲や、行単位でしか同期しない曲もあります。

## 入手方法

公開ダウンロードは **[公式サイト](https://kotone.hisameria.com/#download)** で配布しています。App Store と Google Play では配布していません。ファイルが本物かどうかは、ダウンロード欄の SHA-256 で確かめられます。

| 環境 | 形式 | 入れ方 |
| :--- | :--- | :--- |
| iPhone / iPad | 未署名の IPA | 基本的に PC が必要です。USB でつなぎ、自分の Apple ID で署名して入れます。無料の Apple ID では署名が 7 日で切れるため、期限前に再署名します。→ [入れ方ガイド](https://kotone.hisameria.com/guide) |
| Android | APK | ダウンロードして開きます。「提供元不明のアプリ」と表示されたら、使っているブラウザにインストールを許可します。→ [Android の手順](https://kotone.hisameria.com/guide/android) |
| Windows | インストーラ / ZIP | インストーラを実行するか、ZIP を展開して起動します。未署名のため、SmartScreen の警告が出ることがあります。 |

- **SideStore（オプション）**: すでに SideStore を使っている場合は、IPA を手動で取り込む方法もあります。ただし、**この方法は実機では未検証です**。SideStore の初回設定にも PC が必要です。→ [SideStore の手順](https://kotone.hisameria.com/guide/sidestore)
- **nightly**: 開発中のビルドの早期アクセスです。不具合やデータの不整合が起きることがあります。ふだん使いには安定版をおすすめします。

## 使い方の要点

- 検索と再生は、ログインも YouTube Premium もなしで使えます。
- 歌詞の行をタップ（クリック）すると、その位置から再生します。
- 歌詞がずれている曲は、曲ごとにタイミングを調整できます。調整した値は保存されます。
- 新しいバージョンが出ると、アプリの起動時にお知らせします。変更点は[更新履歴](https://kotone.hisameria.com/changelog)で確認できます。

## 困ったときは

- [よくある質問](https://kotone.hisameria.com/#faq)
- [入れ方ガイドのよくある質問](https://kotone.hisameria.com/guide/faq)
- [不具合の報告・要望（GitHub Issues）](https://github.com/Hisame1119/kotone/issues)

Web 版は一般公開・配布リンクの対象外です。URL を知る利用者向けのリンク限定版として保守しており、ダウンロード／オフライン再生・再生履歴・Premium 高音質・共有は対象外（ログインはサーバー側セッション無効・ブラウザ内完結の Cookie 認証）です。

## プライバシー

アプリに広告や解析ツールは入っていません。ただし、機能に必要な範囲で外部のサービスと通信します。

- 歌詞を探すときは曲名やアーティスト名などを歌詞ソースへ、ローマ字や翻訳を補うときは歌詞の行を翻訳サービスなどへ送ります。
- ログイン中に再生した曲は、YouTube の再生履歴に記録されます。スマホ版は設定でオフにできますが、PC 版にはオフにする設定がありません。
- PC 版は、再生中の曲を Discord に表示する機能が初期設定でオンです。設定でオフにできます。Android 版は初期設定でオフで、対応ビルドでは設定の「連携」からオンにできます。iOS 版は初期設定でオフで、設定の「連携」で PC 版 Kotone とペアリングしてオンにした場合のみ、再生情報を端末間で暗号化してリレーサーバー（メモリ上最大 90 秒保持・復号不可）経由で PC 版 Kotone へ送り Discord に表示します（Discord アカウントの連携は行いません）。

詳しくは[プライバシーについて](https://kotone.hisameria.com/privacy)と、[PC 版のプライバシー説明](pc/PRIVACY.md)（英語）を見てください。

---

## 開発者向け

| 版 | 場所 | 技術 | ライセンス |
| :--- | :--- | :--- | :--- |
| スマホ版（iOS / Android） | `lib/` ほか | Flutter | MIT |
| PC 版（Windows） | [`pc/`](pc/) | Rust（[`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs) のフォーク） | GPL-3.0-only |

スマホ版は独自に設計・実装したもので、PC 版とはコードを共有していません。スマホ版を Windows 上で動かす最短の手順は次のとおりです。

```powershell
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
flutter run -d windows
```

- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) — 開発環境のセットアップ、iOS ビルドと署名
- [docs/SPEC.md](docs/SPEC.md) — 要件・アーキテクチャ・歌詞仕様・パフォーマンス設計
- [docs/COMMON_SPEC.md](docs/COMMON_SPEC.md) — 実装時に守る共通仕様
- [docs/INDEX.md](docs/INDEX.md) — ドキュメント一覧
- [pc/README.md](pc/README.md) — PC 版のビルド手順（英語）

## ライセンスとクレジット

### ライセンス

- **スマホ版（iOS / Android、`lib/` 等）**: **MIT License**（[LICENSE](LICENSE)）の下で公開しています。`pc/` とはコードを共有・リンクしない独立したコンポーネントです。
- **PC 版（Windows、[`pc/`](pc/)）**: [`grapedjuice/ytm-rs`](https://github.com/grapedjuice/ytm-rs) をベースとした派生ソフトウェアで、**GNU General Public License v3.0 (GPL-3.0-only)**（[`pc/LICENSE`](pc/LICENSE)・[`pc/NOTICE`](pc/NOTICE)）の下で公開しています。
- すべての歌詞機能を無償で提供します。
- **Unison Community License に関する注意**:
  - 本アプリが利用する [Unison](https://unison.betterlyrics.org/) API のデータには **Unison Community License** が適用されます。
  - 利用は個人（個人利用・非営利プロジェクト）、非営利団体、教育・公共機関、およびソースコードを OSI 承認ライセンスで公開し歌詞を無料提供するオープンソースプロジェクトに限られます。**企業・営利団体による商用利用（無料アプリを含む）は禁止されています。**
  - アプリ内では、Unison 由来の歌詞を表示する画面末尾に Unison へのリンクおよび投稿者（`submitter.displayName` / キュレーターページ）のクレジットを表示します。

歌詞の権利は、それぞれの権利者に帰属します。

### 謝辞・着想元

- [flutter_chrome_cast](https://github.com/felnanuke2/flutter_google_cast) — Google Cast 用プラグイン（BSD-3-Clause、写しは [`third_party/`](third_party/flutter_chrome_cast/)）。Google Cast SDK を使い、SDK には Google の利用条件が適用されます
- [grapedjuice/ytm-rs](https://github.com/grapedjuice/ytm-rs) — YouTube Music クライアント設計および同期歌詞体験の着想元、PC 版のベース
- [Better Lyrics](https://better-lyrics.boidu.dev/) / [Unison](https://unison.betterlyrics.org/) — リッチ同期 TTML 歌詞エコシステムおよびコミュニティデータ提供
- [LRCLIB](https://lrclib.net/) — 行同期・プレーン歌詞 API
