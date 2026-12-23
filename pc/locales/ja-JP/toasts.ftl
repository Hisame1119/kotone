### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = 高評価を { $count } 件取り消しました

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = { $name } では再生できませんでした: { $reason }
airplay-unreachable = 届きませんでした
airplay-busy = 別の機器からの再生で使用中です
airplay-needs-pairing = パスワードかペアリングを求めていますが、まだ対応していません
airplay-pairing-refused = ペアリングを拒否しました（Apple TV では 設定 › AirPlayとHomeKit › アクセスを許可 を同じネットワーク上のすべての人にしてください）
airplay-no-clock = クロックを送りませんでした（ファイアウォールが UDP ポート 319 と 320 を塞いでいることがあります）
airplay-clock-ports = クロックは UDP ポート 319 と 320 に来ますが、別のアプリが使っています（別の AirPlay アプリ、または PTP サービス）
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = クロックは UDP ポート 319 と 320 に来ますが、Linux が root 用に取っています（"sudo sysctl net.ipv4.ip_unprivileged_port_start=319" で許可するか、アプリに CAP_NET_BIND_SERVICE を与えてください）。または別のアプリが使っています
airplay-failed = 何かがうまくいきませんでした
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = AirPlay スピーカーとの接続が切れました
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = 再生を開始できません（ステレオペアやグループに属している場合はそちらを選んでください）
cast-unreachable = このコンピューターに接続できませんでした（ファイアウォールがブロックしている可能性があります）
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Chromecast スピーカーとの接続が切れました

toast-lyrics-saved = 歌詞を保存しました
toast-lyrics-reset-failed = 歌詞をリセットできませんでした
