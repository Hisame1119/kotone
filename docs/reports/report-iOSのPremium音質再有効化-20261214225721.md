# iOS の Premium 音質再有効化 実施報告

- 作成: 2026-12-14
- 状態: 完了
- 公開範囲: dev（早め）ビルドのみ。本番（stable）は build 48 に固定したまま更新しない。

## 背景
0.1.42 で iPhone が全曲再生不可になったため、iOS では Premium 経路（認証 WEB_REMIX）を第一候補から外し、ウォームアップも止めていた。2026-12-14 に原因（解読用 WebView が初回の about:blank 読み込みまでナビゲーション禁止で拒否し、解読器が初期化できなかった）を修正し、iPhone 実機で Premium 限定曲（Avid）の再生を確認した。

## 変更
- `ytm_innertube_client.dart`: Premium 経路の第一候補とウォームアップから iOS 除外条件を削除（高音質設定時のみ、Android と同条件）。iOS のフォーマット優先順位は従来どおり 141 → 140。
- 再生失敗時は従来どおり匿名経路のみで再解決する（AVPlayer が itag 141 を再生できない場合の保険）。
- SPEC の iOS 無効化の記述を更新。

## 検証証跡
| 基準 | 方法 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- |
| iOS・高音質で Premium を第一候補にしウォームアップする | 単体テスト | 合格 | premium_fallback_test.dart「iOS also uses premium path first…」 |
| iOS・通常音質では第一候補にもウォームアップにも使わない | 単体テスト | 合格 | 同「iOS with normal quality…」 |
| 最後の手段（匿名全経路不可）は通常音質でも動く | 単体テスト | 合格 | 同グループ |
| 回帰 | flutter analyze / flutter test 全件 | 合格（309 件） | ローカル実行 |
| iPhone 実機で通常曲と Premium 限定曲（Avid）が再生される | dev build 71 を実機で再生 | 合格 | ユーザー確認（2026-12-15、再生開始が早くなった体感あり。itag の実測は未取得） |

監査省略（小規模）: 本体 1 ファイル・数行の条件削除。
