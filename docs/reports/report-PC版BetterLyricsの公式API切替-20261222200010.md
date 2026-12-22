# PC版 Better Lyrics の公式 API 切替 実施報告

- Issue: #99
- 状態: 要確認（dev ビルドの実機確認が残件）
- 作成: 2026-12-22

## 背景
Better Lyrics 側から、内部 API（プロキシ経由・直接接続とも）の利用不可と削除依頼、公式 API `api.betterlyrics.org` への切替許可の回答があった（Issue 本文）。

## Issue 記載の確認（現行コード）
- `pc/src/lyrics.rs` の内部 API 定数・中継プロキシ定数・`YTM_LYRICS_DIRECT` / `YTM_LYRICS_SERVER`・Turnstile による JWT 取得（`pc/src/turnstile.rs`）はすべて記載どおり存在した。
- 追加で見つかったもの: Turnstile 子プロセス起動分岐（`pc/src/main.rs`）、確認ウィンドウ題の文言 `login-lyrics`（23 ロケール）、JWT 保存ファイル `lyrics_jwt`。

## 公式 API の仕様（docs.betterlyrics.org で確認）
- `GET https://api.betterlyrics.org/getLyrics?s=<曲名>&a=<アーティスト>&al=<アルバム>&d=<秒>`。4 つとも常に送る（キャッシュキー）。
- 応答 `{"ttml": "...", "score": 0.97}`。TTML のみ（単語同期あり）。プロバイダ別の値は返らない。
- API キーは現在発行されていない。キャッシュ済みの曲はキーなしで取得でき、未キャッシュは 401（実測でも 401 を確認）。
- 429 は `Retry-After` を見て待つ。

## 変更点
- Better Lyrics の取得を公式 API の `getLyrics` だけにした（`fetch_better_lyrics`）。TTML を既存の `parse_ttml` で読み、単語同期なら `bLyrics-richsynced`、行同期なら `bLyrics-synced`。
- 応答の扱い: 200=歌詞（空なら無し）、404=無し（確定）、429/5xx=`Retry-After`（無ければ 60 秒、上限 15 分）だけ問い合わせを止める、401/400 等=その曲は取得しない（ディスクに「無し」として確定保存しない）。どの場合も内部 API へは接続しない。Unison・LRCLib・NetEase・YouTube Music へのフォールバックは従来どおり。
- 内部 API・中継プロキシ・環境変数 2 つ・Turnstile（`turnstile.rs` 削除、子プロセス分岐、JWT 処理、`login-lyrics` 文言）をコードから削除。起動時に旧 `lyrics_jwt` を削除する。
- `pc/PRIVACY.md` の送信先を公式 API と Unison に分けて書き直した。
- テスト: 旧経路の判定テストを削除し、問い合わせの組み立て・応答の扱い・TTML 読み取り・旧経路の文字列が残っていないことのテストを追加。

## 影響（利用者に見える変化）
- 旧ストリームで来ていた BiniLyrics・Legato（KuGou）・Portato（QQ）・ストリーム経由の LRCLib は来なくなる。LRCLib は従来どおり直接問い合わせる。
- 公式 API は未キャッシュの曲に 401 を返すため、Better Lyrics の歌詞が出る曲は「既に誰かが取得済み」の曲に限られる。出ない曲は他プロバイダで表示される。取得範囲の扱いは Issue の対象範囲外（別途判断）。

## 検証証跡
| 受け入れ基準 | 方法 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- |
| 公式 API 経由で取得 | コード確認・単体テスト・実 API 呼び出し | 合格 | `BETTER_LYRICS_API` テスト、実 API で 200（x-cache-status: HIT）と TTML を確認 |
| 内部 API 参照なし | grep・単体テスト（ソース内に該当文字列が無いこと） | 合格 | `only_the_public_api_is_asked_for_better_lyrics` |
| 中継プロキシ参照なし | 同上 | 合格 | 同上（歌詞経路。jam 用の別 Worker は対象外） |
| 環境変数で復活不可 | 同上 | 合格 | 同上 |
| 公式 API で同期歌詞表示（実機） | dev ビルド実機 | 未検証 | 実機確認 残件 |
| 取得不可時は他プロバイダへ・内部 API へ接続しない | コード確認・単体テスト | 合格 | `the_public_apis_answers`（401/429/5xx でも内部経路なし） |
| プライバシー説明一致 | 差分確認 | 合格 | `pc/PRIVACY.md` |
| 既存テスト通過 | `cargo test`（pc/） | 合格 | 1622 合格・0 失敗・50 無視 |

- ai-verify（モバイル用 `flutter` 検査）は pc/ のみの変更のため対象外。pc/ は `cargo test` で確認。
- 監査: 別担当（監査役）による PR 差分監査。

## 残件
- dev ビルドの実機で、公式 API にキャッシュのある曲が同期歌詞で表示されることの確認。
- Issue #99・#100 両方の完了後、Better Lyrics 側への完了連絡（Issue の受け入れ基準どおり、利用者判断で実施）。
