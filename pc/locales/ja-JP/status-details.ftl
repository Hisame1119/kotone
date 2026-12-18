### App interface.

status-upload-complete = アップロード完了（{ $count } 件）。YouTube Music での処理に 1 分ほどかかる場合があります。
status-upload-failed = アップロードできませんでした：{ $details }
status-upload-partial = アップロード済み：{ $count } 件。失敗：{ $details }
status-upload-duplicate = { $name }（すでにアップロード済み）
status-waiting-transfer = 移行処理が高く評価した曲への追加を終えるまで待機中…
status-liking-progress = { $total } 曲中 { $done } 曲に高評価を付けました…
status-unliking-progress = { $total } 曲中 { $done } 曲の高評価を取り消しました…
status-playlist-created = プレイリストを作成しました
status-new-playlist-tracks = 新しいプレイリストに { $count } 曲を追加しました
status-playlist-added = プレイリストに追加しました
status-playlist-updated = プレイリストを更新しました
status-picture-unreadable = その画像を読み込めませんでした。JPEG、PNG、または WebP をお試しください。
status-playlist-sorted = プレイリストを並べ替えました
status-playlist-sort-failed = プレイリストを並べ替えられませんでした
status-playlist-move-failed = 曲の移動を YouTube Music が保存しませんでした
status-library-saved = ライブラリに保存しました
status-library-removed = ライブラリから削除しました
status-unsubscribed = 登録を解除しました
status-subscribe-failed = 登録できませんでした
status-unsubscribe-failed = 登録を解除できませんでした
status-like-success = { $count } 曲に高評価を付けました
status-like-refused = YouTube Music が変更を受け付けませんでした。しばらくしてから再試行してください。
status-refused-count = YouTube Music で拒否：{ $count } 件
status-removed-liked = 高く評価した曲から削除しました
status-download-batch = { $count } 曲をダウンロード中
status-download-collection = 「{ $title }」から { $count } 曲をダウンロード中
status-download-stopped = ダウンロードを停止しました{ $name }。保存済み：{ $songs }
status-download-already = ダウンロード済みです
status-download-name-already = 「{ $title }」はダウンロード済みです
status-download-done = ダウンロード済み{ $name }：{ $songs }
status-download-already-count = { $count } 件はダウンロード済み
status-download-fail-count = { $count } 件をダウンロードできませんでした（{ $details }）
status-play-premium = 「{ $title }」の再生には YouTube Music Premium が必要です
status-play-sign-in = 「{ $title }」を再生するにはログインしてください
status-age-restricted = 年齢制限があります
status-songs = { $count } 曲
status-episodes = { $count } エピソード
# { $shown } is { $count } written short: "1.2M".
status-plays = { $shown } 回再生
status-subscribers = { $shown } 人の登録者
status-download-quoted-title = 「{ $title }」
discord-view-artist = アーティストへ移動
discord-view-album = アルバムへ移動
status-kept-downloaded = ダウンロードしたまま: このプレイリストに追加された曲もダウンロードされます
status-not-kept-downloaded = ダウンロードしたままではなくなりました。ダウンロード済みの曲はそのままです
status-resumed-at = 中断したところ、{ $time } から続けます

status-added-playlists =
    { $count ->
        [one] プレイリストに追加しました
       *[other] { $count } 件のプレイリストに追加しました
    }
status-removed-playlists =
    { $count ->
        [one] プレイリストから削除しました
       *[other] { $count } 件のプレイリストから削除しました
    }
status-playlists-updated = プレイリストを更新しました
status-hidden-from-sidebar = サイドバーから非表示にしました。「ライブラリ ＞ プレイリスト」のメニューから再表示できます。
status-monthly-audience = 月間リスナー { $shown } 人
status-kept-cleaned-up = 同期プレイリストから外れた { $count } 曲を削除しました
status-settings-exported = 設定をエクスポートしました
status-settings-export-failed = 設定をエクスポートできませんでした：{ $error }
status-settings-imported = 設定をインポートしました。再起動しています…
status-settings-not-a-settings-file = このアプリの設定ファイルではないか、ファイルが破損しています。変更は行われませんでした。
status-settings-from-newer-app = より新しいバージョンの設定ファイルです。先にアプリを更新してください。変更は行われませんでした。
status-settings-file-empty = この設定ファイルには有効な設定が含まれていません。変更は行われませんでした。
status-settings-file-unreadable = ファイルを読み込めませんでした。変更は行われませんでした。
status-settings-bad-value = 設定項目「{ $setting }」に無効な値が含まれています。変更は行われませんでした。
status-pinned-quick-access = クイックアクセスにピン止めしました
status-unpinned-quick-access = ピン止めを解除しました
status-pinned-local = この端末にのみピン止めしました
status-unpinned-local = この端末でのみピン止めを解除しました
status-pin-sync-retry = ピンの同期に失敗しました。あとで再試行します
status-pin-refused = ピンの変更が拒否されたため元に戻しました
status-pin-refused-kept = ピンの変更が拒否されました
status-pin-cache-reset = 保存されたピンを読み取れなかったためリセットしました
status-download-cancelled = ダウンロードをキャンセルしました
status-lyrics-refreshed = 歌詞を再取得しました
status-lyrics-refresh-empty = 歌詞が見つからなかったため、表示中の歌詞を保持しました
status-artist-mix-unavailable = このアーティストのミックスはありません
status-playlist-not-owned = 自分のプレイリストではないため編集できません
