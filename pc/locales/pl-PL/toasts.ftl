### The short notices at the bottom of the window.

# After unliking several songs at once; Undo sits beside it.
likes-removed = { $count ->
    [one] Cofnięto { $count } polubienie
    [few] Cofnięto { $count } polubienia
    [many] Cofnięto { $count } polubień
   *[other] Cofnięto { $count } polubienia
}

# An AirPlay or Chromecast speaker picked as the output device wouldn't play; the music
# stays on this computer. { $reason } is one of the airplay- or cast- lines below,
# starting in lower case.
airplay-couldnt-play = Nie można odtworzyć na { $name }: { $reason }
airplay-unreachable = nie można było go osiągnąć
airplay-busy = jest zajęty odtwarzaniem z innego urządzenia
airplay-needs-pairing = chce hasła albo parowania, a tego jeszcze nie obsługujemy
airplay-pairing-refused = nie chciał się sparować (w Apple TV ustawienia › AirPlay i HomeKit › Pozwól na dostęp muszą być ustawione na każdego w tej samej sieci)
airplay-no-clock = nie wysłał swojego zegara (zapora może blokować porty UDP 319 i 320)
airplay-clock-ports = jego zegar idzie portami UDP 319 i 320, których używa inna aplikacja (inna aplikacja AirPlay albo usługa PTP)
# "sysctl …" and "CAP_NET_BIND_SERVICE" are a command and a Linux name: keep them as they are.
airplay-clock-ports-linux = jego zegar idzie portami UDP 319 i 320, które Linux zostawia rootowi (zezwól przez "sudo sysctl net.ipv4.ip_unprivileged_port_start=319" albo nadaj aplikacji CAP_NET_BIND_SERVICE), albo używa ich inna aplikacja
airplay-failed = coś poszło nie tak
# The AirPlay speaker playing hung up (turned off, or another device took it over).
airplay-lost = Utracono głośnik AirPlay
# Why a Chromecast (Google Cast) speaker wouldn't play, as the airplay- lines above.
cast-refused = nie rozpoczyna odtwarzania (jeśli należy do pary stereo lub grupy, wybierz ją zamiast tego)
cast-unreachable = nie udało się połączyć z tym komputerem (zapora może blokować połączenie)
# The Chromecast speaker playing hung up (turned off, or another device took it over).
cast-lost = Utracono połączenie z głośnikiem Chromecast
