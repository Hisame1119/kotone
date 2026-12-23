### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count } beğeni kaldırıldı

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = { $name } üzerinde çalınamadı: { $reason }
airplay-unreachable = ona ulaşılamadı
airplay-busy = başka bir cihazdan çalmakla meşgul
airplay-needs-pairing = bir parola ya da eşleştirme istiyor; bunlar henüz desteklenmiyor
airplay-pairing-refused = eşleşmek istemedi (bir Apple TV’de Ayarlar › AirPlay ve HomeKit › Erişime İzin Ver, aynı ağdaki herkes olmalıdır)
airplay-no-clock = saatini göndermedi (bir güvenlik duvarı UDP 319 ve 320 bağlantı noktalarını engelliyor olabilir)
airplay-clock-ports = saati UDP 319 ve 320 bağlantı noktalarından gelir; bunları başka bir uygulama kullanıyor (başka bir AirPlay uygulaması veya bir PTP hizmeti)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = saati UDP 319 ve 320 bağlantı noktalarından gelir; Linux bunları root için ayırır ("sudo sysctl net.ipv4.ip_unprivileged_port_start=319" ile açın veya uygulamaya CAP_NET_BIND_SERVICE verin) ya da başka bir uygulama kullanıyordur
airplay-failed = bir şeyler ters gitti
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = AirPlay hoparlörü kayboldu
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = oynatmayı başlatmıyor (stereo çiftinde veya gruptaysa bunun yerine onu seçin)
cast-unreachable = bu bilgisayara ulaşamadı (bir güvenlik duvarı engelliyor olabilir)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Chromecast hoparlörüyle bağlantı kesildi
