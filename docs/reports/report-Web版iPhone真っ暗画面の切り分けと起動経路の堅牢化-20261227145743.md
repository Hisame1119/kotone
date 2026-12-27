# Web版 iPhone Safari 真っ暗画面の切り分けと起動経路の堅牢化 実施報告

- Issue: #276
- 作成: 2026-12-27
- 状態: 要確認（iPhone 実機確認と配置後確認が残件）

## 原因の切り分け

確定した単独原因は無い。候補を一括で潰すため、直ってもどれが原因だったかは分離できない可能性がある。

- 観測: 配置物はトップ・bootstrap・main.dart.js・canvaskit.wasm・SW スタブとも 200 で `no-store`。CanvasKit 本体と index.html は旧配置と同一で、差分は main.dart.js・マニフェスト・フォント・ブランディングのみ。デスクトップ Chrome（未ログイン）と iPhone UA・390x844 ヘッドレス Chromium ではホームが描画された。ただし Chromium は WebKit の証拠にならない。
- 観測: iOS Safari 実機は 2026-12-25 の Web 版再構築報告でも未確認残件で、新規退行か既存の穴か未分離。所有者報告の iOS バージョン・ブラウザ・タブ種別・待機時間・再試行・ログイン／キャッシュ状態は未確認。
- 候補1（SW 再登録と navigate 循環）: 生成 bootstrap が自己解除型 SW を毎回登録していた。対応としてカスタム bootstrap で登録をやめ、スタブは配置に残す。
- 候補2（外部 CDN からの CanvasKit 取得失敗）: 生成 bootstrap は CanvasKit を外部 CDN から読み、同梱コピーは未使用だった。対応として `--no-web-resources-cdn` で同梱コピーを使う。
- 候補3（新旧アセット混在）: ハッシュなしアセットが `public, max-age=3600`（前段経由で `max-age=14400` 観測）で配信されていた。ただし新バンドル＋旧 AssetManifest.bin のローカル再現では真っ暗にならなかった。対応として静的配信をすべて `no-store` にする。既にキャッシュ済みの旧アセットは期限切れ・再検証まで残り得る。
- 候補4（読み込み中・起動失敗の不可視）: index.html に表示が無く、圧縮後約 5MB の取得中や起動失敗時は真っ暗と区別できなかった。対応として読み込み表示と 30 秒失敗表示（再読み込みボタン付き、初回フレームで自動消去）を入れた。
- 起動経路の確認範囲: 旧配置の元コミット近傍（2026-12-25 17:39）から配置コミット `14d2d2e` までの `lib/main.dart`・`lib/app`・`web`・`pubspec.yaml` 差分。起動スプラッシュは `kIsWeb` 無効、Web 向け新規 API は再生経路の `HTMLAudioElement.buffered` のみで起動経路に無かった。

## 変更

- `web/flutter_bootstrap.js`（新規）: カスタム bootstrap。Service Worker 登録なしで `_flutter.loader.load()`。
- `web/index.html`: 読み込み表示（Kotone 表記＋スピナー、`flutter-first-frame` で消去）と 30 秒失敗表示＋再読み込みボタン。noindex・自前 hls.js・テーマ色は保持。
- `tool/serve_web.mjs`: 静的配信の Cache-Control をすべて `no-store, no-cache, must-revalidate` に統一。
- `tool/serve_web.test.mjs`: HTML と非ハッシュアセット（Range 応答含む）の no-store を固定。
- `.github/workflows/ios-build.yml`: Web ビルド確認に `--no-web-resources-cdn` を追加し、配置ビルドとフラグを揃えた。
- `docs/COMMON_SPEC.md`: Web 起動経路の仕様を追記。
- 計画書: `docs/plans/plan-基本計画-Web版iPhone真っ暗画面の切り分けと起動経路の堅牢化-20261227144448.md`（別担当計画監査 REVISE 反映後 APPROVE）。

## 検証証跡

| 基準 | 方法 | 結果 |
| --- | --- | --- |
| A1 同梱 CanvasKit | `flutter build web --release --no-web-resources-cdn --base-href /` 後、生成 bootstrap の `useLocalCanvasKit:true` と、ローカル配信の取得ログで `/canvaskit/chromium/canvaskit.wasm` 等の同梱取得を確認 | 合格 |
| A2 SW 未登録 | 同取得ログに `flutter_service_worker.js` 取得が無いこと、生成物にスタブが残ることを確認 | 新規登録なしは合格。既存登録プロファイルでの解除はヘッドレスで再現できず未確認とし、A6 実機確認へ繰り延べ |
| A3 no-store | `node --test tool/serve_web.test.mjs` 12 件合格（HTML・Range 応答の no-store 固定含む） | 合格（配置後ヘッダ確認は残件） |
| A4 読み込み／失敗表示 | ローカル配信＋ヘッドレス Chromium でホーム描画時に読み込み表示が消えること、main.dart.js 取得を止めた状態で 30 秒後に失敗表示と再読み込みボタンが出ることをスクリーンショット確認し、ボタンの自動クリックで再読み込み（2 回目のトップ取得）が起きることを取得ログで確認 | 合格 |
| A5 非退行 | `ai-verify` 全通過（format・analyze・flutter test）。ローカル配信でホーム描画と同一オリジンプロキシ取得を確認 | 合格（実ブラウザ再生は配置後確認） |
| A6 実機 | 所有者 iPhone Safari 再確認 | 未確認 |

## 残件と次の一手

1. マージ前監査（タスクモード）APPROVE と CI green の後、マージ済みコミットから `--no-web-resources-cdn` で再ビルドし、配置前バックアップと配置側だけのファイル（downloads・local_demo・compose 等）の前後比較をしてから限定公開へ反映する。ロールバックは日付付きバックアップから web／server を戻してコンテナ再起動。
2. 配置後、公開 URL で index.html・bootstrap・main.dart.js・AssetManifest.bin・CanvasKit・SW スタブ・フォント・マニフェストのヘッダとハッシュ、プロキシ疎通、未ログイン描画・再生（0:11 通過含む）を実測する。
3. 所有者に iPhone で最小手順（通常タブで開く→読み込み表示・ホーム表示までの時間・失敗表示の有無を記録→失敗時はプライベートタブで切り分け）を確認してもらう。表示できなければ Issue は開いたまま、3 状態（表示なし／失敗表示／初回フレーム後に真っ暗）で次候補へ進む。デスクトップ側に退行が出た場合のみロールバックする。
