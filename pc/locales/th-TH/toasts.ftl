### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = นำการกดถูกใจออก { $count } รายการ

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = เล่นบน { $name } ไม่ได้: { $reason }
airplay-unreachable = ติดต่อไม่ได้
airplay-busy = กำลังเล่นจากอุปกรณ์อื่นอยู่
airplay-needs-pairing = ต้องการรหัสผ่านหรือการจับคู่ ซึ่งยังไม่รองรับ
airplay-pairing-refused = ไม่ยอมจับคู่ (บน Apple TV ต้องตั้ง การตั้งค่า › AirPlay และ HomeKit › อนุญาตการเข้าถึง เป็นทุกคนในเครือข่ายเดียวกัน)
airplay-no-clock = ไม่ได้ส่งนาฬิกา (ไฟร์วอลล์อาจบล็อกพอร์ต UDP 319 และ 320)
airplay-clock-ports = นาฬิกามาทางพอร์ต UDP 319 และ 320 ซึ่งแอปอื่นใช้อยู่ (แอป AirPlay อื่น หรือบริการ PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = นาฬิกามาทางพอร์ต UDP 319 และ 320 ซึ่ง Linux สงวนไว้ให้ root (อนุญาตด้วย "sudo sysctl net.ipv4.ip_unprivileged_port_start=319" หรือให้แอปมี CAP_NET_BIND_SERVICE) หรือมีแอปอื่นใช้อยู่
airplay-failed = มีบางอย่างผิดพลาด
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = ลำโพง AirPlay หลุด
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = ไม่เริ่มเล่น (หากอยู่ในคู่สเตอริโอหรือกลุ่ม ให้เลือกกลุ่มนั้นแทน)
cast-unreachable = ไม่สามารถติดต่อคอมพิวเตอร์เครื่องนี้ได้ (ไฟร์วอลล์อาจบล็อกอยู่)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = ขาดการเชื่อมต่อกับลำโพง Chromecast
