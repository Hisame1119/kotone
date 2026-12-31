# 実施報告: Web 版 YouTube / YouTube Music リンク直接起動対応（#420）

- 作成日: 2026-12-30
- 対象 Issue: `Hisame1119/kotone#420`
- ブランチ: `feat/420-web-open-yt-links`
- 計画書: [plan-基本計画-Web版YouTubeリンク直接起動対応-20261230181000.md](../plans/plan-基本計画-Web版YouTubeリンク直接起動対応-20261230181000.md)
- 状態: **要確認**（本番デプロイはオーナー別途承認後のため、デプロイ後手動確認が残件）

---

## 1. 実施内容

1. **Web サーバー・プロキシ（`tool/serve_web.mjs`）**
   - `ALLOWED_INNERTUBE_ENDPOINTS` に `navigation/resolve_url` を追加。
   - `navigation/resolve_url` については `hostAlias === 'music'`・`application/json`・クエリ空または `prettyPrint=false`・ポートおよび認証情報なしの `https://music.youtube.com` / `https://www.youtube.com`・許可パス（`/@<handle>` または `/playlist?list=OLAK5uy_...`）を検証し、検証済み `{ context, url }` だけを再シリアライズして `?prettyPrint=false` 固定で転送する。
   - ドット入りハンドル（`/@t.m.revolution`, `/@a.b.c/`, `/@t.m.revolution/videos` 等、`isSpaHandlePath`）を `index.html`（`200`・`X-Robots-Tag: noindex, nofollow`）へフォールバックするよう拡張し、欠損静的アセット（`/missing.js`, `/assets/missing.png`, `/@foo/bar.js` 等）は引き続き `404` を維持した。
2. **Web リンク解析・`navigation/resolve_url` クライアント（新規 MIT 実装）**
   - `lib/features/ytm/domain/ytm_web_link.dart`: `/watch`, `/<id>`, `/shorts/<id>`, `/live/<id>`, `/embed/<id>`, `/playlist`, `/browse/<id>`, `/channel/<id>`, `/@<handle>`、`t=` 開始秒、共有可能 `list=` フィルタ（`PL`, `OLAK5uy_`, `RDCLAK5uy_`、先頭 `VL` 除去）、トラッキングパラメータ（`si`, `feature` 等）無視、`/index.html`・既存 `/#/...` の素通しを実装した。
   - `lib/features/ytm/data/ytm_url_resolve_api.dart` / `ytm_innertube_client.dart` / `ytm_providers.dart`: `YtmUrlResolveApi` と `parseResolvedBrowseTarget` を実装し、不存在ハンドルで返る `FEmusic_home` 等の非対象 `browseId` を拒否するようにした。
3. **URL ブリッジ・ルーター初期位置・起動ホスト**
   - `lib/core/platform/web_location*.dart`: Web 側で `Uri.base` の読み取りと `window.history.replaceState(window.history.state, '', '/#$hashRoute')`（既存の Flutter 履歴状態を維持）を提供するブリッジを追加した。
   - `lib/app/router.dart`: Web 版でリンクまたは未対応パスが開かれた場合は起動タブ・TV モードより優先して `initialLocation` を `/home` とし、他画面・ステーション起動との競合を防止した。
   - `lib/features/ytm/presentation/widgets/web_link_launch_host.dart` / `lib/app/app.dart`: 1 回のページ読み込みにつき 1 回限りのガードでリンクを処理し、非同期解決中のユーザー遷移・別再生時は遅延結果を破棄する。曲リンクは `fetchWatchNext`（`list=` 失敗時は単曲フォールバック、`counterpartsByPrimaryId` 照合、`!isPlayable` ガード、配信中ライブはステーション遷移）で全画面プレイヤーを開き、`OLAK5uy_` が `VL...` を返した場合のプレイリストフォールバックも実装した。既存 18 言語文言のみ再利用した。
4. **自動再生ブロック時の待機表示修正**
   - `lib/features/player/presentation/controllers/player_controller.dart` および `lib/features/station/presentation/controllers/station_controller.dart` で `AppMessageKind.autoplayBlocked` を明示処理し、読み込み固着と裏再試行タイマーを止めて一時停止＋案内表示のまま再生ボタンから開始できるようにした。
5. **仕様書・テスト**
   - `docs/COMMON_SPEC.md`（§3.1・§5・Web 版節）を更新した。
   - `tool/serve_web.test.mjs`、`test/features/web/ytm_web_link_test.dart`、`test/features/player/player_autoplay_blocked_test.dart` を追加した。

---

## 2. 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| --- | --- | --- | --- | --- |
| 1 | `/watch?v=<id>`, `/<id>`, `/shorts/<id>`, `/live/<id>` で曲・動画が開く | 単体・Widget テスト `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md`（27 件合格） |
| 2 | `/playlist?list=<id>` でプレイリスト、`OLAK5uy_...` でアルバムが開く | 単体・Widget テスト `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md` |
| 3 | `/browse/<id>` でアルバム・プレイリスト・アーティスト・ポッドキャスト番組、`/channel/<id>` でアーティストが開く | 単体・Widget テスト `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md` |
| 4 | `/@<handle>`（ドット入り含む）でアーティストが開く | Node テスト `tool/serve_web.test.mjs`＋Dart テスト `test/features/web/ytm_web_link_test.dart` | PASS | Node 19/19 合格、`docs/verifications/verify-20261231113332.md` |
| 5 | 曲リンクは全画面プレイヤーを開き再生を試み、自動再生ブロック時は曲を表示したまま再生ボタンで開始できる | 単体・Widget テスト `test/features/player/player_autoplay_blocked_test.dart`, `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md`（曲・ステーション両方で検証） |
| 6 | `t=`（`90`, `90s`, `1m30s`, `1h2m3s`）で開始位置設定、曲＋`list=` でそのリストをキュー使用 | 単体・Widget テスト `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md` |
| 7 | `si`・`feature` 等のトラッキングパラメータ無視 | 単体テスト `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md` |
| 8 | 未対応・不正・取得不可リンクで白画面にならずホーム（または対象画面の通常エラー）で操作可能 | Widget テスト `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md` |
| 9 | リンク無し・既存 `/#/...` は従来どおり、1 回のページ読み込みでリンクは 1 回だけ処理 | Widget テスト `test/features/web/ytm_web_link_test.dart` | PASS | `docs/verifications/verify-20261231113332.md` |
| 10 | 任意アドレス取得に悪用不可、全応答に `noindex, nofollow` 維持 | Node テスト `tool/serve_web.test.mjs` | PASS | Node 19/19 合格（`resolve_url` 再構築・余分キー除去・protobuf／`?url=`／ポート／外部ホスト拒否・3xx 遮断・全応答 `X-Robots-Tag`） |
| 11 | 品質ゲート一式通過（`dart format`・`flutter analyze`・全件 `flutter test`・Node テスト） | `pwsh ~/Developments/.ai/scripts/ai-verify.ps1`＋`node --test tool/hls_proxy.test.mjs tool/lyrics_proxy.test.mjs tool/serve_web.test.mjs` | PASS | `docs/verifications/verify-20261231113332.md`（全項目 PASS）・Node 19/19 PASS |
| 12 | デプロイ後手動確認（デスクトップ Chrome / iPhone Safari、未ログイン、各種別 1 件ずつ） | 手動確認（本番デプロイ後） | **未検証** | 本番デプロイはオーナー別途承認後のため残件 |

---

## 3. 監査

- 計画監査: 監査役による 2 ラウンド監査で `APPROVE`（Round 1 の中 3 件・軽微 9 件をすべて計画書・実装へ反映済み）。
- コード監査: Round 1 指摘 3 件（不正パーセントエンコード捕捉、`push` 遷移検知、空セグメント扱い統一）を反映・再検証済み。Round 2 再監査を PR 上に記録。

---

## 4. 残件（実機・本番確認）

- [ ] オーナー承認後の本番 Web 版（`music.hisameria.com`）デプロイ実施
- [ ] 本番デプロイ後、デスクトップ Chrome および iPhone Safari（未ログイン）で各種別リンク（`/watch?v=`、短形式、`/shorts/`、`/live/`、`/playlist?list=`、`OLAK5uy_`、`/browse/`、`/channel/`、`/@handle` ドット入り、`t=`、`list=`、自動再生ブロック復帰、不正リンク）を手動確認
