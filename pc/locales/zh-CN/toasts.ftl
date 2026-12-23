### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = 已取消 { $count } 个赞

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = 无法在 { $name } 上播放：{ $reason }
airplay-unreachable = 无法连接
airplay-busy = 正忙着播放另一台设备的内容
airplay-needs-pairing = 它要求密码或配对，目前还不支持
airplay-pairing-refused = 它拒绝配对（Apple TV 上需将 设置 › AirPlay 与 HomeKit › 允许访问 设为同一网络中的任何人）
airplay-no-clock = 它没有发送时钟（防火墙可能拦住了 UDP 端口 319 和 320）
airplay-clock-ports = 它的时钟走 UDP 端口 319 和 320，而另一个应用正在占用（另一个 AirPlay 应用，或 PTP 服务）
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = 它的时钟走 UDP 端口 319 和 320，而 Linux 把它们留给 root（用 "sudo sysctl net.ipv4.ip_unprivileged_port_start=319" 放开，或给应用 CAP_NET_BIND_SERVICE），也可能是另一个应用在占用
airplay-failed = 出了点问题
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = AirPlay 音箱断开了
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = 无法开始播放（如果它属于立体声配对或群组，请改选该群组）
cast-unreachable = 无法连接到此电脑（防火墙可能阻止了连接）
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = 与 Chromecast 扬声器的连接已断开
