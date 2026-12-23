### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = 已移除 { $count } 個喜歡

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = 無法在 { $name } 上播放：{ $reason }
airplay-unreachable = 連不上它
airplay-busy = 它正在從別的裝置播放
airplay-needs-pairing = 它要求輸入密碼或配對，目前還不支援
airplay-pairing-refused = 它拒絕配對（Apple TV 請到「設定 › AirPlay 與 HomeKit › 允許取用」設為同一個網路上的任何人）
airplay-no-clock = 它沒有送出時鐘（可能是防火牆擋住了 UDP 連接埠 319 和 320）
airplay-clock-ports = 它的時鐘走 UDP 連接埠 319 和 320，但有別的應用程式佔用了（另一個 AirPlay 應用程式，或 PTP 服務）
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = 它的時鐘走 UDP 連接埠 319 和 320，但 Linux 把它們留給 root（用 "sudo sysctl net.ipv4.ip_unprivileged_port_start=319" 放行，或給應用程式 CAP_NET_BIND_SERVICE），也可能是別的應用程式佔用了
airplay-failed = 發生了點問題
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = 已和 AirPlay 喇叭斷線
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = 它不肯開始播放（如果它是立體聲組合或群組的一部分，請改選那個）
cast-unreachable = 它連不到這部電腦（可能是防火牆擋住了）
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = 已和 Chromecast 喇叭斷線
