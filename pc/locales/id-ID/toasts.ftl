### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
   *[other] Suka dihapus dari { $count } lagu
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Tidak dapat diputar di { $name }: { $reason }
airplay-unreachable = tidak bisa dihubungi
airplay-busy = sedang sibuk memutar dari perangkat lain
airplay-needs-pairing = memerlukan kata sandi atau penautan yang saat ini belum didukung
airplay-pairing-refused = penautan ditolak (pada Apple TV, Pengaturan › AirPlay dan HomeKit › Izinkan Akses harus disetel ke siapa saja di jaringan yang sama)
airplay-no-clock = tidak mengirim sinyal pewaktu (firewall mungkin memblokir port UDP 319 dan 320)
airplay-clock-ports = sinyal pewaktu menggunakan port UDP 319 dan 320 yang sedang digunakan aplikasi lain (aplikasi AirPlay lain atau layanan PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = sinyal pewaktu menggunakan port UDP 319 dan 320 yang dialokasikan Linux untuk root (izinkan dengan "sudo sysctl net.ipv4.ip_unprivileged_port_start=319", atau beri aplikasi CAP_NET_BIND_SERVICE), atau aplikasi lain sedang menggunakannya
airplay-failed = terjadi kesalahan
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Speaker AirPlay terputus
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = tidak mau mulai memutar (jika berada dalam pasangan stereo atau grup, pilih itu saja)
cast-unreachable = tidak dapat menjangkau komputer ini (mungkin diblokir oleh firewall)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Koneksi ke speaker Chromecast terputus
