### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = 좋아요 { $count }개를 취소했습니다

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = { $name }에서 재생하지 못했습니다: { $reason }
airplay-unreachable = 연결할 수 없었습니다
airplay-busy = 다른 기기에서 재생 중이라 바쁩니다
airplay-needs-pairing = 암호나 페어링을 요구하는데, 아직 지원하지 않습니다
airplay-pairing-refused = 페어링을 거부했습니다(Apple TV에서는 설정 › AirPlay 및 HomeKit › 접근 허용을 같은 네트워크의 모든 사람으로 두세요)
airplay-no-clock = 시계를 보내지 않았습니다(방화벽이 UDP 포트 319와 320을 막고 있을 수 있습니다)
airplay-clock-ports = 시계가 UDP 포트 319와 320으로 오는데, 다른 앱이 쓰고 있습니다(다른 AirPlay 앱이거나 PTP 서비스)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = 시계가 UDP 포트 319와 320으로 오는데, Linux가 root용으로 남겨 둡니다("sudo sysctl net.ipv4.ip_unprivileged_port_start=319"로 허용하거나 앱에 CAP_NET_BIND_SERVICE를 주세요). 아니면 다른 앱이 쓰고 있습니다
airplay-failed = 문제가 생겼습니다
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = AirPlay 스피커와 연결이 끊겼습니다
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = 재생을 시작하지 않습니다(스테레오 페어나 그룹에 속해 있다면 해당 그룹을 선택하세요)
cast-unreachable = 이 컴퓨터에 연결할 수 없습니다(방화벽이 차단하고 있을 수 있습니다)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Chromecast 스피커와 연결이 끊겼습니다
