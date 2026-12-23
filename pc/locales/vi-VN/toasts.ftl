### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = Đã bỏ thích { $count } mục

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Không phát được trên { $name }: { $reason }
airplay-unreachable = không liên lạc được
airplay-busy = đang bận phát từ thiết bị khác
airplay-needs-pairing = nó muốn mật khẩu hoặc ghép nối, chưa được hỗ trợ
airplay-pairing-refused = nó không chịu ghép nối (trên Apple TV, Cài đặt › AirPlay và HomeKit › Cho phép truy cập phải là bất kỳ ai trên cùng mạng)
airplay-no-clock = nó không gửi đồng hồ (tường lửa có thể đang chặn cổng UDP 319 và 320)
airplay-clock-ports = đồng hồ của nó đi qua cổng UDP 319 và 320, đang bị ứng dụng khác dùng (ứng dụng AirPlay khác, hoặc dịch vụ PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = đồng hồ của nó đi qua cổng UDP 319 và 320, Linux dành cho root (cho phép bằng "sudo sysctl net.ipv4.ip_unprivileged_port_start=319", hoặc cấp cho ứng dụng CAP_NET_BIND_SERVICE), hoặc ứng dụng khác đang dùng
airplay-failed = có gì đó không ổn
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Mất loa AirPlay
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = không bắt đầu phát (nếu loa nằm trong cặp stereo hoặc nhóm, hãy chọn nhóm đó)
cast-unreachable = không thể kết nối tới máy tính này (tường lửa có thể đang chặn)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Đã mất kết nối loa Chromecast
